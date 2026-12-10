import { test } from 'node:test';
import assert from 'node:assert/strict';
import * as E from '../src/engine.js';
import { botAction } from '../src/bot.js';

/** Générateur pseudo-aléatoire reproductible. */
function rng(seed) {
  let s = seed >>> 0 || 1;
  return () => {
    s ^= s << 13;
    s ^= s >>> 17;
    s ^= s << 5;
    return (s >>> 0) / 2 ** 32;
  };
}

const keys = (g, s) => E.legalActions(g, s).map((a) => a.key);

/** Paquet imposé : les mains sont données une carte à la fois à partir du voisin du donneur. */
function deckFor(hands, rest, dealer = hands.length - 1) {
  const n = hands.length;
  const out = [];
  for (let k = 0; k < 6; k++) for (let i = 1; i <= n; i++) out.push(hands[(dealer + i) % n][k]);
  return out.concat(rest);
}

test('couvrir : même couleur plus forte ou atout', () => {
  assert.ok(E.beats('7S', '9S', 'H'));
  assert.ok(!E.beats('9S', '7S', 'H'));
  assert.ok(E.beats('AS', '6H', 'H'));
  assert.ok(!E.beats('6H', 'AS', 'H'));
  assert.ok(E.beats('6H', '7H', 'H'));
  assert.ok(!E.beats('7S', '9D', 'H'));
});

test('distribution : 6 cartes, atout sous le talon, plus petit atout commence', () => {
  const g = E.createGame({ players: 4, rng: rng(3), options: { deck: 36 } });
  assert.equal(g.hands.every((h) => h.length === 6), true);
  assert.equal(g.talon.length, 36 - 24);
  assert.equal(g.talon[g.talon.length - 1], g.trumpCard);
  if (g.reveal) {
    assert.equal(g.attacker, g.reveal.seat);
    for (const h of g.hands) for (const c of h) if (E.suitOf(c) === g.trumpSuit) assert.ok(E.cardValue(c) >= E.cardValue(g.reveal.card));
  }
  assert.equal(g.defender, (g.attacker + 1) % 4);
});

test('à 6 joueurs avec 36 cartes, la dernière carte du donneur donne l’atout', () => {
  const g = E.createGame({ players: 6, rng: rng(5), dealer: 2, options: { deck: 36 } });
  assert.equal(g.talon.length, 0);
  assert.equal(g.trumpInTalon, false);
  assert.ok(g.hands[2].includes(g.trumpCard));
});

test('rajouts : seulement les rangs présents, défense réussie → le défenseur attaque', () => {
  // Atout : cœur (carte retournée 6H).
  const hands = [
    ['7S', '7C', '8D', 'QS', 'KC', 'AD'], // 0 attaque (plus petit atout ? non : 1 a le 7H)
    ['9S', '10C', 'JD', '7H', 'AS', 'KD'],
    ['7D', '8S', '9C', 'QD', 'KS', 'AC'],
  ];
  const rest = ['6H', '6S', '6C', '6D', '8H', '9H', '10H', 'JH', 'QH', 'KH', 'AH', '8C', '9D', '10S', 'JS', 'JC', '10D', 'QC'];
  const deck = deckFor(hands, rest, 2);
  const g = E.createGame({ players: 3, deck, dealer: 2, options: { deck: 36 } });
  assert.equal(g.trumpCard, '6H');
  assert.equal(g.attacker, 1); // 7H, plus petit atout
  assert.equal(g.defender, 2);
  const a = g.attacker;
  const d = g.defender;
  const lead = keys(g, a).find((k) => k.startsWith('attack|'));
  E.applyAction(g, a, lead);
  const cover = keys(g, d).find((k) => k.startsWith('beat|'));
  if (cover) {
    E.applyAction(g, d, cover);
    const ranks = E.tableRanks(g);
    for (const k of keys(g, a)) if (k.startsWith('attack|')) assert.ok(ranks.has(E.rankOf(k.split('|')[1])));
  }
});

test('défense ratée : le défenseur ramasse et ne rejoue pas', () => {
  const g = E.createGame({ players: 3, rng: rng(11) });
  const a = g.attacker;
  const d = g.defender;
  E.applyAction(g, a, keys(g, a).find((k) => k.startsWith('attack|')));
  E.applyAction(g, d, 'take');
  // Tout le monde passe ou ne peut rien rajouter.
  for (let guard = 0; guard < 20 && g.table.length; guard++) {
    for (const s of E.pendingSeats(g)) if (keys(g, s).includes('pass')) E.applyAction(g, s, 'pass');
  }
  assert.equal(g.table.length, 0);
  assert.ok(g.hands[d].length >= 7);
  assert.notEqual(g.attacker, d);
  assert.equal(g.attacker, (d + 1) % 3);
});

test('limite : jamais plus de cartes que le défenseur n’en a, ni plus de 6', () => {
  for (let seed = 1; seed < 200; seed++) {
    const g = E.createGame({ players: 4, rng: rng(seed) });
    let guard = 0;
    while (g.phase === 'play' && guard++ < 2000) {
      assert.ok(g.table.length <= 6);
      assert.ok(g.table.length <= g.boutLimit);
      let moved = false;
      for (const s of [...E.pendingSeats(g), ...E.throwers(g)]) {
        const k = botAction(g, s, 'normal', rng(seed + guard));
        if (k) {
          E.applyAction(g, s, k);
          moved = true;
          break;
        }
      }
      assert.ok(moved, `partie bloquée (graine ${seed})`);
    }
  }
});

test('premier pli à 5 cartes avec l’option', () => {
  const g = E.createGame({ players: 4, rng: rng(7), options: { firstBoutFive: true } });
  assert.equal(g.boutLimit, 5);
});

test('transfert (Perevodnoy) : même rang, rien de couvert, nouveau défenseur', () => {
  // On cherche une donne où le défenseur a une carte du rang de l'entame.
  for (let seed = 1; seed < 500; seed++) {
    const g = E.createGame({ players: 3, rng: rng(seed), options: { transfer: true } });
    const a = g.attacker;
    const d = g.defender;
    const lead = g.hands[a].find((c) => g.hands[d].some((x) => E.rankOf(x) === E.rankOf(c)));
    if (!lead) continue;
    E.applyAction(g, a, `attack|${lead}`);
    const t = keys(g, d).find((k) => k.startsWith('transfer|'));
    assert.ok(t);
    E.applyAction(g, d, t);
    assert.equal(g.attacker, d);
    assert.equal(g.defender, (d + 1) % 3);
    assert.equal(g.table.length, 2);
    // Plus de transfert une fois une carte couverte.
    const nd = g.defender;
    const cover = keys(g, nd).find((k) => k.startsWith('beat|'));
    if (cover) {
      E.applyAction(g, nd, cover);
      assert.ok(!keys(g, nd).some((k) => k.startsWith('transfer|')));
    }
    return;
  }
  assert.fail('aucune donne trouvée');
});

test('pas de transfert quand l’option est retirée (Podkidnoy)', () => {
  for (let seed = 1; seed < 100; seed++) {
    const g = E.createGame({ players: 3, rng: rng(seed), options: { transfer: false } });
    const a = g.attacker;
    E.applyAction(g, a, keys(g, a).find((k) => k.startsWith('attack|')));
    assert.ok(!keys(g, g.defender).some((k) => k.startsWith('transfer|')));
  }
});

test('échange du 6 d’atout', () => {
  for (let seed = 1; seed < 500; seed++) {
    const g = E.createGame({ players: 2, rng: rng(seed), options: { trumpExchange: true, deck: 36 } });
    const six = '6' + g.trumpSuit;
    const s = g.hands.findIndex((h) => h.includes(six));
    if (s < 0 || g.trumpCard === six) continue;
    const old = g.trumpCard;
    E.applyAction(g, s, 'swap_trump');
    assert.ok(g.hands[s].includes(old));
    assert.equal(g.talon[g.talon.length - 1], six);
    assert.equal(g.trumpCard, six);
    return;
  }
  assert.fail('aucune donne trouvée');
});

/** Joue une partie complète entre bots. */
function playOut(players, options, seed, level = 'normal') {
  const r = rng(seed);
  const g = E.createGame({ players, options, rng: r });
  let guard = 0;
  while (g.phase === 'play') {
    if (guard++ > 5000) throw new Error(`partie trop longue (graine ${seed})`);
    let moved = false;
    const order = [...E.pendingSeats(g), ...E.throwers(g)];
    for (const s of order) {
      const k = botAction(g, s, level, r);
      if (k) {
        E.applyAction(g, s, k);
        moved = true;
        break;
      }
    }
    if (!moved) throw new Error(`partie bloquée (graine ${seed}) : ${JSON.stringify(E.publicState(g))}`);
  }
  return g;
}

test('parties complètes entre bots, toutes options', () => {
  const configs = [
    [2, {}],
    [2, { deck: 24, transfer: false }],
    [3, {}],
    [4, {}],
    [4, { throwIn: 'all' }],
    [5, { deck: 36 }],
    [6, {}],
    [6, { deck: 36 }],
    [3, { transfer: false, throwIn: 'all' }],
    [4, { firstBoutFive: true, trumpExchange: true }],
    [5, { throwIn: 'all', twoTrumps: true }],
    [2, { trumpExchange: true, twoTrumps: true }],
    [4, { twoTrumps: true, trumpExchange: true, deck: 36 }],
  ];
  for (const [n, opts] of configs) {
    let draws = 0;
    for (let seed = 1; seed <= 150; seed++) {
      const g = playOut(n, opts, seed * 31 + n);
      assert.equal(g.phase, 'over');
      // Conservation des cartes.
      const total = g.hands.reduce((s, h) => s + h.length, 0) + g.discard.length + g.talon.length;
      assert.equal(total, g.options.deck);
      if (g.draw) draws++;
      else assert.equal(g.out.filter((o) => !o).length, 1);
    }
    assert.ok(draws < 150);
  }
});

test('état public : aucune carte cachée', () => {
  const g = E.createGame({ players: 4, rng: rng(2) });
  const pub = JSON.stringify(E.publicState(g));
  for (const h of g.hands) for (const c of h) if (c !== g.trumpCard && !(g.reveal && g.reveal.card === c)) assert.ok(!pub.includes(`"${c}"`), c);
});

test('options par défaut : 52 cartes, transfert, voisins du défenseur', () => {
  const o = E.normalizeOptions({}, 4);
  assert.equal(o.deck, 52);
  assert.equal(o.transfer, true);
  assert.equal(o.throwIn, 'neighbours');
  // Ancienne écriture acceptée.
  assert.equal(E.normalizeOptions({ mode: 'podkidnoy' }, 4).transfer, false);
});

test('voisins : à 5 joueurs, seuls les deux voisins du défenseur rajoutent', () => {
  const g = E.createGame({ players: 5, rng: rng(9) });
  const a = g.attacker;
  E.applyAction(g, a, keys(g, a).find((k) => k.startsWith('attack|')));
  const d = g.defender;
  assert.deepEqual(E.throwers(g).sort(), [(d + 4) % 5, (d + 1) % 5].sort());
});

test('les deux voisins du défenseur sont attaquants dès le début du pli', () => {
  const g = E.createGame({ players: 5, rng: rng(4) });
  const a = g.attacker;
  const d = g.defender;
  assert.deepEqual(E.attackers(g), [a, (d + 1) % 5]);
  assert.deepEqual(E.publicState(g).attackers, [a, (d + 1) % 5]);
  assert.deepEqual(E.throwers(g), [a]); // seul l'attaquant principal ouvre
});

test('transfert : on pose une carte du même rang, et seulement avant d’avoir couvert', () => {
  // Anciennes options ignorées : plus d'équipes ni de transfert en montrant l'atout.
  const o = E.normalizeOptions({ teams: true, showTransfer: true }, 4);
  assert.equal(o.teams, undefined);
  assert.equal(o.showTransfer, undefined);
  let checked = 0;
  for (let seed = 1; seed < 400 && checked < 5; seed++) {
    const g = E.createGame({ players: 3, rng: rng(seed), options: { throwIn: 'all' } });
    const a = g.attacker;
    const d = g.defender;
    const atk = g.hands[a].find((c) => g.hands[d].some((x) => x !== c && x[x.length - 1] && x.slice(0, -1) === c.slice(0, -1)));
    if (!atk) continue;
    E.applyAction(g, a, `attack|${atk}`);
    const acts = E.legalActions(g, d);
    assert.ok(acts.some((x) => x.type === 'transfer'));
    assert.ok(!acts.some((x) => x.type === 'show'));
    // Couvrir d'abord une carte : plus de transfert.
    const beat = acts.find((x) => x.type === 'beat');
    if (!beat || g.table.length !== 1) continue;
    E.applyAction(g, d, beat.key);
    if (g.defender !== d || g.table.length === 0) continue;
    // Rajouter une carte du même rang ne rouvre pas le transfert.
    const t = E.throwers(g).find((s) => E.legalActions(g, s).some((x) => x.type === 'attack'));
    if (t !== undefined) E.applyAction(g, t, E.legalActions(g, t).find((x) => x.type === 'attack').key);
    if (g.defender === d) assert.ok(!E.legalActions(g, d).some((x) => x.type === 'transfer'));
    checked++;
  }
  assert.ok(checked > 0);
});

test('un humain valide toujours la fin de son attaque, même sans carte à rajouter', () => {
  for (let seed = 1; seed < 300; seed++) {
    const g = E.createGame({ players: 2, rng: rng(seed), options: { transfer: false } });
    const a = g.attacker;
    const d = g.defender;
    E.setConfirmSeats(g, [a]);
    // L'attaquant pose une carte que le défenseur peut couvrir, sans autre carte du même rang.
    const lead = g.hands[a].find(
      (c) => g.hands[d].some((x) => E.beats(c, x, g.trumpSuit)) && g.hands[a].filter((x) => E.rankOf(x) === E.rankOf(c)).length === 1,
    );
    if (!lead) continue;
    E.applyAction(g, a, `attack|${lead}`);
    const cover = keys(g, d).find((k) => k.startsWith('beat|'));
    E.applyAction(g, d, cover);
    if (E.canThrow(g, a)) continue;
    // Rien à rajouter, mais le pli attend la validation de l'humain.
    assert.equal(g.table.length, 1);
    assert.deepEqual(E.pendingSeats(g), [a]);
    assert.ok(keys(g, a).includes('pass'));
    E.applyAction(g, a, 'pass');
    assert.equal(g.table.length, 0);
    assert.equal(g.attacker, d);
    return;
  }
  assert.fail('aucune donne trouvée');
});

test('deux atouts : la carte cachée, piochée en dernier, change l’atout', () => {
  let changed = 0;
  for (let seed = 1; seed <= 200; seed++) {
    const r = rng(seed * 7);
    const g = E.createGame({ players: 3, rng: r, options: { twoTrumps: true } });
    const hidden = g.hiddenTrump;
    assert.ok(hidden);
    assert.equal(g.talon[g.talon.length - 1], hidden);
    assert.equal(g.talon[g.talon.length - 2], g.trumpCard);
    assert.ok(!JSON.stringify(E.publicState(g)).includes(`"${hidden}"`));
    let guard = 0;
    while (g.phase === 'play' && guard++ < 5000) {
      let moved = false;
      for (const s of [...E.pendingSeats(g), ...E.throwers(g)]) {
        const k = botAction(g, s, 'normal', r);
        if (k) {
          E.applyAction(g, s, k);
          moved = true;
          break;
        }
      }
      assert.ok(moved);
      if (g.events.some((e) => e.type === 'trump_change')) {
        assert.equal(g.trumpSuit, E.suitOf(hidden));
        assert.equal(g.talon.length, 0);
        changed++;
        break;
      }
    }
  }
  assert.ok(changed > 150, `atout changé dans ${changed} parties`);
});
