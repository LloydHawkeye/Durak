/**
 * Moteur de règles du Durak (Podkidnoy « à rajouts » et Perevodnoy « à transfert »).
 *
 * Le serveur est l'unique arbitre : il calcule les coups légaux de chaque place
 * (`legalActions`) et les applique (`applyAction`). Plusieurs places peuvent agir
 * pendant un même pli (rajouts en temps réel) : il n'y a pas de « tour » unique.
 *
 * Cartes : rang + couleur, ex. « 10H », « QS ». Couleurs S (pique), H (cœur),
 * D (carreau), C (trèfle). Places numérotées dans le sens des aiguilles d'une montre :
 * le voisin de gauche de la place s est s + 1.
 */

export const SUITS = ['S', 'H', 'D', 'C'];
export const RANKS = ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A'];
export const SUIT_NAMES = { S: 'pique', H: 'cœur', D: 'carreau', C: 'trèfle' };
export const SUIT_SYMBOLS = { S: '♠', H: '♥', D: '♦', C: '♣' };
export const RANK_NAMES = { J: 'Valet', Q: 'Dame', K: 'Roi', A: 'As' };
export const HAND_SIZE = 6;
export const MAX_ATTACK = 6;

export const DEFAULT_OPTIONS = Object.freeze({
  deck: 52, // 24 | 36 | 52
  transfer: true, // une carte du même rang renvoie l'attaque au joueur suivant (Perevodnoy)
  showTransfer: false, // transférer en montrant l'atout du même rang, sans le poser
  throwIn: 'neighbours', // 'neighbours' (les deux voisins du défenseur) | 'all'
  firstBoutFive: false, // 5 cartes au plus au premier pli de la donne
  trumpExchange: false, // échange de la plus petite carte d'atout contre l'atout retourné
  twoTrumps: false, // un 2e atout caché sous le talon remplace le premier quand il est pioché
  teams: false, // à 4 ou 6 : équipes alternées (places paires contre impaires)
  nextStart: 'left_of_fool', // 'left_of_fool' | 'fool_attacked' | 'lowest_trump'
});

export class RuleError extends Error {}

// ------------------------------------------------------------------ cartes

export const rankOf = (c) => c.slice(0, -1);
export const suitOf = (c) => c.slice(-1);
export const rankValue = (r) => RANKS.indexOf(r);
export const cardValue = (c) => rankValue(rankOf(c));

export function cardName(c) {
  const r = rankOf(c);
  return `${RANK_NAMES[r] ?? r}${SUIT_SYMBOLS[suitOf(c)]}`;
}

export function deckRanks(size) {
  if (size === 24) return RANKS.slice(7); // 9 … As
  if (size === 52) return RANKS.slice();
  return RANKS.slice(4); // 6 … As
}

export function buildDeck(size) {
  const out = [];
  for (const s of SUITS) for (const r of deckRanks(size)) out.push(r + s);
  return out;
}

/** La carte échangeable contre l'atout retourné : la plus petite du paquet, en atout. */
export function exchangeCard(g) {
  return deckRanks(g.options.deck)[0] + g.trumpSuit;
}

/** `b` couvre-t-elle `a` ? */
export function beats(a, b, trump) {
  const sa = suitOf(a);
  const sb = suitOf(b);
  if (sa === sb) return cardValue(b) > cardValue(a);
  return sb === trump && sa !== trump;
}

export function sortHand(hand, trump) {
  return hand.slice().sort((a, b) => {
    const ta = suitOf(a) === trump ? 1 : 0;
    const tb = suitOf(b) === trump ? 1 : 0;
    if (ta !== tb) return ta - tb;
    if (suitOf(a) !== suitOf(b)) return SUITS.indexOf(suitOf(a)) - SUITS.indexOf(suitOf(b));
    return cardValue(a) - cardValue(b);
  });
}

function shuffle(arr, rng) {
  for (let i = arr.length - 1; i > 0; i--) {
    const j = Math.floor(rng() * (i + 1));
    [arr[i], arr[j]] = [arr[j], arr[i]];
  }
  return arr;
}

// ------------------------------------------------------------------ options

export function normalizeOptions(o = {}, players = 4) {
  const d = DEFAULT_OPTIONS;
  const opt = {
    deck: [24, 36, 52].includes(Number(o.deck)) ? Number(o.deck) : d.deck,
    transfer: o.transfer !== undefined ? !!o.transfer : o.mode !== undefined ? o.mode === 'perevodnoy' : d.transfer,
    showTransfer: !!o.showTransfer,
    throwIn: o.throwIn === 'all' ? 'all' : o.throwIn === 'neighbours' ? 'neighbours' : d.throwIn,
    firstBoutFive: !!o.firstBoutFive,
    trumpExchange: !!o.trumpExchange,
    twoTrumps: !!o.twoTrumps,
    teams: !!o.teams,
    nextStart: ['left_of_fool', 'fool_attacked', 'lowest_trump'].includes(o.nextStart) ? o.nextStart : d.nextStart,
  };
  // 24 cartes : pas assez pour plus de 2 joueurs (4 × 6 = 24, aucun talon ni atout retourné).
  if (opt.deck === 24 && players > 3) opt.deck = 36;
  if (opt.deck === 36 && players > 6) opt.deck = 52;
  if (players !== 4 && players !== 6) opt.teams = false;
  return opt;
}

// ------------------------------------------------------------------ partie

/**
 * Crée une partie.
 * @param {object} p
 * @param {number} p.players       2 à 6
 * @param {object} [p.options]
 * @param {number} [p.dealer]      place du donneur (au hasard par défaut)
 * @param {number|null} [p.fool]   perdant de la partie précédente (null : première partie)
 * @param {() => number} [p.rng]
 * @param {string[]} [p.deck]      paquet imposé (tests), distribué depuis le début
 */
export function createGame({ players = 4, options = {}, dealer, fool = null, rng = Math.random, deck } = {}) {
  if (!Number.isInteger(players) || players < 2 || players > 6) throw new RuleError('Il faut de 2 à 6 joueurs.');
  const opts = normalizeOptions(options, players);
  const n = players;
  const cards = deck ? deck.slice() : shuffle(buildDeck(opts.deck), rng);
  const dealerSeat = Number.isInteger(dealer) ? dealer : Math.floor(rng() * n);

  const hands = Array.from({ length: n }, () => []);
  // Distribution une à une, en commençant par le voisin de gauche du donneur.
  for (let k = 0; k < HAND_SIZE; k++)
    for (let i = 1; i <= n; i++) hands[(dealerSeat + i) % n].push(cards.shift());

  let trumpCard;
  let trumpInTalon;
  let hiddenTrump = null;
  if (cards.length > 1 && opts.twoTrumps) {
    // Variante à deux atouts (Durak Severny) : une carte cachée tout au fond du talon,
    // l'atout retourné juste au-dessus. Celui qui pioche la carte cachée la montre :
    // sa couleur devient l'atout jusqu'à la fin de la partie.
    hiddenTrump = cards.shift();
    trumpCard = cards.shift();
    cards.push(trumpCard, hiddenTrump);
    trumpInTalon = true;
  } else if (cards.length > 0) {
    // La carte suivante est retournée sous le talon : la dernière à être piochée.
    trumpCard = cards.shift();
    cards.push(trumpCard);
    trumpInTalon = true;
  } else {
    // Tout est distribué : la dernière carte du donneur, montrée à tous, donne l'atout.
    trumpCard = hands[dealerSeat][HAND_SIZE - 1];
    trumpInTalon = false;
  }

  const g = {
    n,
    options: opts,
    version: 1,
    phase: 'play',
    dealer: dealerSeat,
    talon: cards, // talon[0] est le dessus, l'atout retourné est le dernier
    trumpCard,
    trumpSuit: suitOf(trumpCard),
    trumpInTalon,
    hiddenTrump, // carte cachée de la variante à deux atouts (secrète tant qu'elle n'est pas piochée)
    firstTrumpSuit: suitOf(trumpCard),
    mustConfirm: Array(n).fill(false), // places (humaines) qui valident toujours la fin de leur attaque
    hands,
    discard: [],
    out: Array(n).fill(false),
    finishOrder: [],
    teams: opts.teams ? Array.from({ length: n }, (_, s) => s % 2) : null,
    attacker: 0,
    defender: 1,
    lead: 0, // attaquant au début du pli (ordre de la pioche)
    table: [], // [{a, d, by}]
    taking: false,
    passed: Array(n).fill(false),
    boutLimit: MAX_ATTACK,
    boutNo: 0,
    shown: [], // atouts montrés pour transférer pendant ce pli
    pickedUp: [], // cartes ramassées (ne peuvent pas servir à l'échange du 6 d'atout)
    loser: null, // place du durak
    loserTeam: null,
    draw: false,
    reveal: null, // {seat, card} : plus petit atout montré pour commencer
    events: [],
    log: [],
  };

  // Qui attaque en premier ?
  let first;
  const wantLowest = fool === null || opts.nextStart === 'lowest_trump';
  if (wantLowest) {
    let best = null;
    for (let s = 0; s < n; s++)
      for (const c of hands[s])
        if (suitOf(c) === g.trumpSuit && (best === null || cardValue(c) < cardValue(best.card))) best = { seat: s, card: c };
    if (best) {
      first = best.seat;
      g.reveal = best;
    } else first = (dealerSeat + 1) % n;
  } else if (opts.nextStart === 'fool_attacked') {
    first = (fool - 1 + n) % n; // son voisin de droite attaque le durak
    if (g.teams && g.teams[first] === g.teams[fool]) first = (fool + 1) % n;
  } else first = (fool + 1) % n; // voisin de gauche du durak (le durak a donné)

  g.events.push({ type: 'deal', dealer: dealerSeat, trump: trumpCard });
  addLog(g, null, `{p${dealerSeat}} distribue. Atout : ${SUIT_SYMBOLS[g.trumpSuit]} ${SUIT_NAMES[g.trumpSuit]} (${cardName(trumpCard)}).`);
  if (hiddenTrump) addLog(g, null, "Deux atouts : une carte cachée au fond du talon donnera le nouvel atout quand elle sera piochée.");
  if (g.reveal) addLog(g, g.reveal.seat, `{p${g.reveal.seat}} a le plus petit atout (${cardName(g.reveal.card)}) et commence.`);
  startBout(g, first);
  return g;
}

function addLog(g, seat, text) {
  g.log.push({ seat, text });
  if (g.log.length > 80) g.log.shift();
}

// ------------------------------------------------------------------ places

export const isActive = (g, s) => !g.out[s];
export const teamOf = (g, s) => (g.teams ? g.teams[s] : s);
export const sameTeam = (g, a, b) => (g.teams ? g.teams[a] === g.teams[b] : a === b);

/** Prochaine place active après `s` (dans le sens du jeu) qui vérifie `pred`. */
function nextSeat(g, s, pred = () => true) {
  for (let i = 1; i <= g.n; i++) {
    const t = (s + i) % g.n;
    if (isActive(g, t) && pred(t)) return t;
  }
  return -1;
}

function prevSeat(g, s, pred = () => true) {
  for (let i = 1; i <= g.n; i++) {
    const t = (s - i + g.n) % g.n;
    if (isActive(g, t) && pred(t)) return t;
  }
  return -1;
}

/** Défenseur attaqué par `s` : le prochain adversaire actif. */
function defenderAfter(g, s) {
  return nextSeat(g, s, (t) => !sameTeam(g, s, t));
}

function startBout(g, attacker) {
  g.attacker = attacker;
  g.lead = attacker;
  g.defender = defenderAfter(g, attacker);
  g.table = [];
  g.taking = false;
  g.passed = Array(g.n).fill(false);
  g.shown = [];
  g.boutNo += 1;
  const cap = g.options.firstBoutFive && g.boutNo === 1 ? 5 : MAX_ATTACK;
  g.boutLimit = Math.min(cap, g.hands[g.defender].length);
}

/** Places qui peuvent rajouter des cartes pendant ce pli. */
export function throwers(g) {
  if (g.phase !== 'play') return [];
  const def = g.defender;
  if (g.table.length === 0) return [g.attacker];
  let list = [];
  for (let s = 0; s < g.n; s++) {
    if (s === def || !isActive(g, s) || sameTeam(g, s, def)) continue;
    list.push(s);
  }
  if (g.options.throwIn === 'neighbours' && g.n > 2) {
    const left = nextSeat(g, def, (t) => !sameTeam(g, t, def));
    const right = prevSeat(g, def, (t) => !sameTeam(g, t, def));
    list = list.filter((s) => s === g.attacker || s === left || s === right);
  }
  // L'attaquant principal d'abord, puis dans le sens du jeu.
  return list.sort((a, b) => ((a - g.attacker + g.n) % g.n) - ((b - g.attacker + g.n) % g.n));
}

export const unbeaten = (g) => g.table.filter((p) => !p.d).length;
export const tableRanks = (g) => new Set(g.table.flatMap((p) => (p.d ? [rankOf(p.a), rankOf(p.d)] : [rankOf(p.a)])));

/** Peut-on encore poser une carte d'attaque sur la table ? */
function roomOnTable(g) {
  return g.table.length < g.boutLimit;
}

function canThrowCard(g, s, c) {
  if (g.table.length === 0) return s === g.attacker;
  return roomOnTable(g) && tableRanks(g).has(rankOf(c));
}

/** La place `s` a-t-elle une carte à rajouter ? */
export function canThrow(g, s) {
  if (!throwers(g).includes(s)) return false;
  return g.hands[s].some((c) => canThrowCard(g, s, c));
}

/** Transfert possible ? Renvoie le nouveau défenseur, ou -1. */
function transferTarget(g, extra) {
  if (!g.options.transfer || g.taking || g.table.length === 0) return -1;
  if (g.table.some((p) => p.d)) return -1;
  const r = rankOf(g.table[0].a);
  if (g.table.some((p) => rankOf(p.a) !== r)) return -1;
  const nd = defenderAfter(g, g.defender);
  if (nd < 0 || nd === g.defender) return -1;
  const total = g.table.length + extra;
  const cap = g.options.firstBoutFive && g.boutNo === 1 ? 5 : MAX_ATTACK;
  if (total > cap || total > g.hands[nd].length) return -1;
  return nd;
}

// ------------------------------------------------------------------ coups légaux

/**
 * Coups possibles pour la place `s`. Chaque coup a une clé unique (`key`) à renvoyer
 * à `applyAction`.
 *   attack|C       poser C (attaque ou rajout)
 *   beat|i|C       couvrir la carte d'attaque n° i avec C
 *   transfer|C     transférer l'attaque en posant C (Perevodnoy)
 *   show|C         transférer en montrant l'atout C
 *   take           ramasser
 *   pass           ne plus rien rajouter
 *   swap_trump     échanger le 6 d'atout contre l'atout retourné
 */
export function legalActions(g, s) {
  const acts = [];
  if (g.phase !== 'play' || !isActive(g, s)) return acts;
  const hand = g.hands[s];
  const trump = g.trumpSuit;

  if (s === g.defender && g.table.length > 0 && !g.taking) {
    g.table.forEach((p, i) => {
      if (p.d) return;
      for (const c of hand) if (beats(p.a, c, trump)) acts.push({ key: `beat|${i}|${c}`, type: 'beat', card: c, index: i });
    });
    const r = rankOf(g.table[0].a);
    if (transferTarget(g, 1) >= 0)
      for (const c of hand) if (rankOf(c) === r) acts.push({ key: `transfer|${c}`, type: 'transfer', card: c, to: transferTarget(g, 1) });
    if (g.options.showTransfer && transferTarget(g, 0) >= 0)
      for (const c of hand)
        if (rankOf(c) === r && suitOf(c) === trump && !g.shown.includes(c))
          acts.push({ key: `show|${c}`, type: 'show', card: c, to: transferTarget(g, 0) });
    acts.push({ key: 'take', type: 'take' });
  }

  if (throwers(g).includes(s) && !g.passed[s]) {
    for (const c of hand) if (canThrowCard(g, s, c)) acts.push({ key: `attack|${c}`, type: 'attack', card: c });
    if (g.table.length > 0 && (g.taking || unbeaten(g) === 0) && mustDecide(g, s)) acts.push({ key: 'pass', type: 'pass' });
  }

  if (canSwapTrump(g, s)) acts.push({ key: 'swap_trump', type: 'swap_trump', card: exchangeCard(g) });
  return acts;
}

function canSwapTrump(g, s) {
  if (!g.options.trumpExchange || !g.trumpInTalon || !g.talon.includes(g.trumpCard)) return false;
  const c = exchangeCard(g);
  return c !== g.trumpCard && g.hands[s].includes(c) && !g.pickedUp.includes(c);
}

/** Places qui doivent encore agir pour que le pli avance (pour les bots, l'affichage, les délais). */
export function pendingSeats(g) {
  if (g.phase !== 'play') return [];
  if (g.table.length === 0) return [g.attacker];
  const out = [];
  if (!g.taking && unbeaten(g) > 0) out.push(g.defender);
  if (g.taking || unbeaten(g) === 0) for (const s of throwers(g)) if (!g.passed[s] && mustDecide(g, s)) out.push(s);
  return out;
}

/**
 * Un attaquant doit-il dire « J'ai fini » ? Oui s'il peut encore poser une carte, et toujours
 * pour une place qui valide la fin de son attaque (un humain) tant qu'il a des cartes en main.
 */
function mustDecide(g, s) {
  return canThrow(g, s) || (!!g.mustConfirm?.[s] && g.hands[s].length > 0);
}

/** Les places qui valident toujours la fin de leur attaque (les humains). */
export function setConfirmSeats(g, seats) {
  g.mustConfirm = Array.from({ length: g.n }, (_, s) => seats.includes(s));
  g.version += 1;
  settle(g);
}

// ------------------------------------------------------------------ appliquer un coup

export function applyAction(g, s, key) {
  if (g.phase !== 'play') throw new RuleError('La partie est terminée.');
  const act = legalActions(g, s).find((a) => a.key === key);
  if (!act) throw new RuleError("Ce coup n'est pas possible maintenant.");
  g.events = [];
  const hand = g.hands[s];
  const removeCard = (c) => hand.splice(hand.indexOf(c), 1);

  switch (act.type) {
    case 'attack': {
      removeCard(act.card);
      g.table.push({ a: act.card, d: null, by: s });
      g.passed.fill(false);
      g.events.push({ type: 'attack', seat: s, card: act.card });
      const first = g.table.length === 1;
      addLog(g, s, first ? `{p${s}} attaque {p${g.defender}} : ${cardName(act.card)}.` : `{p${s}} rajoute ${cardName(act.card)}.`);
      break;
    }
    case 'beat': {
      removeCard(act.card);
      g.table[act.index].d = act.card;
      g.passed.fill(false);
      g.events.push({ type: 'beat', seat: s, card: act.card, index: act.index });
      addLog(g, s, `{p${s}} couvre ${cardName(g.table[act.index].a)} avec ${cardName(act.card)}.`);
      break;
    }
    case 'transfer':
    case 'show': {
      const to = act.to;
      if (act.type === 'transfer') {
        removeCard(act.card);
        g.table.push({ a: act.card, d: null, by: s });
      } else g.shown.push(act.card);
      g.attacker = s;
      g.defender = to;
      g.boutLimit = Math.min(g.options.firstBoutFive && g.boutNo === 1 ? 5 : MAX_ATTACK, g.hands[to].length);
      g.passed.fill(false);
      g.events.push({ type: act.type, seat: s, card: act.card, to });
      addLog(
        g,
        s,
        act.type === 'transfer'
          ? `{p${s}} transfère l'attaque à {p${to}} avec ${cardName(act.card)}.`
          : `{p${s}} montre ${cardName(act.card)} et transfère l'attaque à {p${to}}.`,
      );
      break;
    }
    case 'take':
      g.taking = true;
      g.passed.fill(false);
      g.events.push({ type: 'taking', seat: s });
      addLog(g, s, `{p${s}} prend.`);
      break;
    case 'pass':
      g.passed[s] = true;
      g.events.push({ type: 'pass', seat: s });
      break;
    case 'swap_trump': {
      const low = act.card;
      hand[hand.indexOf(low)] = g.trumpCard;
      g.talon[g.talon.indexOf(g.trumpCard)] = low;
      g.events.push({ type: 'swap_trump', seat: s, card: low, got: g.trumpCard });
      addLog(g, s, `{p${s}} échange ${cardName(low)} contre l'atout retourné (${cardName(g.trumpCard)}).`);
      g.trumpCard = low;
      break;
    }
    default:
      throw new RuleError('Coup inconnu.');
  }
  g.version += 1;
  settle(g);
  return act;
}

/** Fin du pli si plus personne ne doit agir. */
function settle(g) {
  if (g.phase !== 'play' || g.table.length === 0) return;
  if (!g.taking && unbeaten(g) > 0) return;
  if (pendingSeats(g).length > 0) return;
  endBout(g);
}

function endBout(g) {
  const def = g.defender;
  const cards = g.table.flatMap((p) => (p.d ? [p.a, p.d] : [p.a]));
  const taken = g.taking;
  if (taken) {
    g.hands[def].push(...cards);
    g.pickedUp.push(...cards);
    g.events.push({ type: 'take', seat: def, count: cards.length });
    addLog(g, def, `{p${def}} ramasse ${cards.length} carte${cards.length > 1 ? 's' : ''}.`);
  } else {
    g.discard.push(...cards);
    g.events.push({ type: 'discard', count: cards.length, seat: def });
    addLog(g, def, `{p${def}} a tout couvert : ${cards.length} cartes à la défausse.`);
  }
  g.table = [];
  g.taking = false;
  g.shown = [];

  // Pioche : l'attaquant du pli, puis dans le sens du jeu, le défenseur en dernier.
  const order = [];
  for (let i = 0; i < g.n; i++) {
    const s = (g.lead + i) % g.n;
    if (s !== def && isActive(g, s)) order.push(s);
  }
  if (isActive(g, def)) order.push(def);
  for (const s of order) {
    let k = 0;
    while (g.hands[s].length < HAND_SIZE && g.talon.length > 0) {
      const c = g.talon.shift();
      g.hands[s].push(c);
      k++;
      if (c === g.trumpCard) g.trumpInTalon = false;
      if (c === g.hiddenTrump) revealSecondTrump(g, s, c);
    }
    if (g.talon.length === 0) g.trumpInTalon = false;
    if (k) g.events.push({ type: 'draw', seat: s, count: k });
  }

  // Sorties : talon vide et main vide.
  if (g.talon.length === 0) {
    for (let s = 0; s < g.n; s++) {
      if (!g.out[s] && g.hands[s].length === 0) {
        g.out[s] = true;
        g.finishOrder.push(s);
        g.events.push({ type: 'out', seat: s });
        addLog(g, s, `{p${s}} n'a plus de carte : il sort du jeu.`);
      }
    }
  }

  if (checkOver(g)) return;

  // Pli suivant.
  let next;
  if (taken) next = nextSeat(g, def, (t) => !sameTeam(g, t, def));
  else if (isActive(g, def)) next = def;
  else next = g.teams ? nextSeat(g, def, (t) => sameTeam(g, t, def)) : nextSeat(g, def);
  if (next < 0) next = nextSeat(g, def);
  startBout(g, next);
}

function revealSecondTrump(g, s, c) {
  g.hiddenTrump = null;
  g.trumpCard = c;
  g.trumpSuit = suitOf(c);
  g.trumpInTalon = false;
  g.events.push({ type: 'trump_change', seat: s, card: c });
  addLog(g, s, `{p${s}} pioche la carte cachée : ${cardName(c)}. Nouvel atout : ${SUIT_SYMBOLS[g.trumpSuit]} ${SUIT_NAMES[g.trumpSuit]} !`);
}

function checkOver(g) {
  const active = [];
  for (let s = 0; s < g.n; s++) if (!g.out[s]) active.push(s);
  if (g.teams) {
    const teamsLeft = new Set(active.map((s) => g.teams[s]));
    const teamsOut = [0, 1].filter((t) => !teamsLeft.has(t));
    if (teamsOut.length === 0) return false;
    g.phase = 'over';
    if (teamsLeft.size === 0) {
      g.draw = true;
      addLog(g, null, 'Égalité : les deux équipes ont fini en même temps. Personne ne perd.');
    } else {
      g.loserTeam = [...teamsLeft][0];
      g.loser = active[0];
      addLog(g, null, `L'équipe de {p${active[0]}} garde des cartes : elle perd !`);
    }
  } else {
    if (active.length > 1) return false;
    g.phase = 'over';
    if (active.length === 0) {
      g.draw = true;
      addLog(g, null, 'Égalité : les dernières mains se sont vidées ensemble. Personne ne perd.');
    } else {
      g.loser = active[0];
      addLog(g, active[0], `{p${active[0]}} est le durak !`);
    }
  }
  g.events.push({ type: 'over', loser: g.loser, loserTeam: g.loserTeam, draw: g.draw });
  return true;
}

// ------------------------------------------------------------------ vues

/** État public (identique pour tous). */
export function publicState(g) {
  return {
    version: g.version,
    phase: g.phase,
    players: g.n,
    options: { ...g.options },
    dealer: g.dealer,
    attacker: g.attacker,
    defender: g.defender,
    lead: g.lead,
    trump: {
      card: g.trumpCard,
      suit: g.trumpSuit,
      inTalon: g.trumpInTalon,
      hiddenPending: !!g.hiddenTrump, // un 2e atout attend, caché au fond du talon
      firstSuit: g.firstTrumpSuit,
    },
    talonCount: g.talon.length,
    discardCount: g.discard.length,
    handCounts: g.hands.map((h) => h.length),
    out: g.out.slice(),
    finishOrder: g.finishOrder.slice(),
    teams: g.teams ? g.teams.slice() : null,
    table: g.table.map((p) => ({ a: p.a, d: p.d, by: p.by })),
    taking: g.taking,
    passed: g.passed.slice(),
    throwers: throwers(g),
    pending: pendingSeats(g),
    limit: g.boutLimit,
    boutNo: g.boutNo,
    shown: g.shown.slice(),
    reveal: g.reveal,
    loser: g.loser,
    loserTeam: g.loserTeam,
    draw: g.draw,
    events: g.events.slice(),
    log: g.log.slice(-40),
  };
}

/** Ce que voit le joueur de la place `s`. */
export function privateState(g, s) {
  return {
    seat: s,
    hand: sortHand(g.hands[s], g.trumpSuit),
    actions: legalActions(g, s).map((a) => ({ ...a, label: actionLabel(g, a) })),
  };
}

export function actionLabel(g, a) {
  switch (a.type) {
    case 'attack':
      return g.table.length === 0 ? `Attaquer avec ${cardName(a.card)}` : `Rajouter ${cardName(a.card)}`;
    case 'beat':
      return `Couvrir ${cardName(g.table[a.index].a)} avec ${cardName(a.card)}`;
    case 'transfer':
      return `Transférer à {p${a.to}} avec ${cardName(a.card)}`;
    case 'show':
      return `Montrer ${cardName(a.card)} : transférer à {p${a.to}}`;
    case 'take':
      return 'Je prends';
    case 'pass':
      return g.taking ? "J'ai fini de donner" : "J'ai fini d'attaquer";
    case 'swap_trump':
      return `Échanger ${cardName(a.card)} contre ${cardName(g.trumpCard)}`;
    default:
      return a.key;
  }
}
