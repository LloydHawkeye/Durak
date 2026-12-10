/** Client web du Durak : accueil, salon, table de jeu. Le serveur arbitre tout. */
import { Net } from './net.js';
import { cardEl, cardName, preloadCards, rankOf, suitOf, isRed, SUIT_SYMBOLS, SUIT_NAMES } from './cards.js';
import * as sound from './sound.js';

const $ = (sel) => document.querySelector(sel);
const $$ = (sel) => [...document.querySelectorAll(sel)];

// ------------------------------------------------------------------ mémoire locale

function store(key, value) {
  try {
    if (value === undefined) return localStorage.getItem(key);
    localStorage.setItem(key, value);
  } catch {
    /* navigation privée : pas de mémoire */
  }
  return null;
}

const urlRoom = (new URLSearchParams(location.search).get('room') || '').toUpperCase().replace(/[^A-Z0-9]/g, '');

/** Ordre de la main : 'suit' (par couleur, ordre du serveur) ou 'rank' (par force). Atouts à droite. */
let handSort = localStorage.getItem('durak.sort') === 'rank' ? 'rank' : 'suit';
const RANK_ORDER = ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A'];
function sortedHand(hand) {
  if (handSort !== 'rank' || !S.game) return hand;
  const trump = S.game.trump.suit;
  const key = (c) => [c.slice(-1) === trump ? 1 : 0, RANK_ORDER.indexOf(c.slice(0, -1)), 'SHCD'.indexOf(c.slice(-1))];
  return hand.slice().sort((a, b) => {
    const ka = key(a);
    const kb = key(b);
    return ka[0] - kb[0] || ka[1] - kb[1] || ka[2] - kb[2];
  });
}

/** Taille des cartes (comme le jeu Godot) : la main suit le réglage, la table un peu moins. */
const CARD_SIZES = [0.85, 1, 1.2, 1.4];
let cardSize = Number(localStorage.getItem('durak.cards') ?? 1);
if (!(cardSize >= 0 && cardSize < CARD_SIZES.length)) cardSize = 1;
function applyCardSize() {
  const k = CARD_SIZES[cardSize];
  document.documentElement.style.setProperty('--card-k', String(k));
  document.documentElement.style.setProperty('--table-k', String(1 + (k - 1) * 0.6));
}
applyCardSize();

const S = {
  clientId: store('durak.clientId') || null,
  name: store('durak.name') || '',
  room: null,
  game: null,
  me: null,
  lastVersion: 0,
  selected: null, // carte choisie en défense quand plusieurs coups sont possibles
  passSince: null, // depuis quand j'ai « J'ai fini » à cliquer (rappel au bout de 20 s)
  wasActing: false,
  overShown: false,
  pendingJoin: urlRoom || null,
};

// ------------------------------------------------------------------ réseau

const wsUrl = `${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/ws`;
const net = new Net(wsUrl);

net.addEventListener('open', () => {
  $('#conn-status').textContent = 'Connecté au serveur.';
  net.send({ t: 'hello', clientId: S.clientId, name: S.name || undefined });
});
net.addEventListener('close', () => {
  $('#conn-status').textContent = 'Connexion perdue… nouvel essai.';
  toast('Connexion perdue, reconnexion…');
});
net.addEventListener('message', (ev) => onMessage(ev.detail));

function send(msg) {
  if (!net.send(msg)) toast('Pas connecté au serveur.');
}

function onMessage(msg) {
  switch (msg.t) {
    case 'welcome':
      S.clientId = msg.clientId;
      store('durak.clientId', msg.clientId);
      if (!S.name) {
        S.name = msg.name === 'Joueur' ? '' : msg.name;
        $('#name').value = S.name;
      }
      if (msg.roomCode) $('#btn-resume').classList.remove('hidden');
      else {
        $('#btn-resume').classList.add('hidden');
        if (!S.room) showScreen('home');
      }
      if (!msg.roomCode && S.pendingJoin && S.name) {
        send({ t: 'join', code: S.pendingJoin, name: S.name });
        S.pendingJoin = null;
      }
      break;
    case 'state':
      onState(msg);
      break;
    case 'chat':
      addChat(msg.message);
      break;
    case 'chat_history':
      $$('.chat-log').forEach((el) => (el.innerHTML = ''));
      for (const m of msg.messages) addChat(m, true);
      break;
    case 'error':
      sound.play('error', 0.4);
      toast(msg.message);
      break;
    case 'left':
      S.room = S.game = S.me = null;
      history.replaceState(null, '', location.pathname);
      showScreen('home');
      break;
  }
}

// ------------------------------------------------------------------ écrans

function showScreen(id) {
  for (const s of ['home', 'lobby', 'game']) $(`#${s}`).classList.toggle('hidden', s !== id);
}

let toastTimer = null;
function toast(text) {
  const t = $('#toast');
  t.textContent = text;
  t.classList.remove('hidden');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.classList.add('hidden'), 3200);
}

function onState(msg) {
  S.room = msg.room;
  S.me = msg.me;
  if (msg.room.code) history.replaceState(null, '', `?room=${msg.room.code}`);

  if (msg.room.status === 'lobby') {
    S.game = null;
    S.lastVersion = 0;
    S.overShown = false;
    $('#over').classList.add('hidden');
    showScreen('lobby');
    renderLobby();
    return;
  }
  const game = msg.game;
  // Nouvelle partie (revanche) : on repart de zéro pour les animations.
  const fresh = game.version < S.lastVersion || (game.phase === 'play' && game.version <= 2 && S.lastVersion > 2);
  if (fresh) {
    S.lastVersion = 0;
    S.overShown = false;
    $('#over').classList.add('hidden');
  }
  const prevGame = S.game;
  const isNew = game.version > S.lastVersion;
  S.game = game;
  showScreen('game');
  if (isNew) animateBefore(prevGame, game);
  renderGame();
  if (isNew) animateAfter(prevGame, game);
  S.lastVersion = game.version;
}

// ------------------------------------------------------------------ accueil

$('#name').value = S.name;
if (urlRoom) $('#join-code').value = urlRoom;

function readName() {
  const n = $('#name').value.trim().slice(0, 16);
  if (!n) {
    toast('Entre ton nom.');
    $('#name').focus();
    return null;
  }
  S.name = n;
  store('durak.name', n);
  return n;
}

$('#btn-create').addEventListener('click', () => {
  const name = readName();
  if (name) send({ t: 'create', name });
});
$('#btn-join').addEventListener('click', () => {
  const name = readName();
  const code = $('#join-code').value.trim().toUpperCase();
  if (!name) return;
  if (!code) return toast('Entre le code de la partie.');
  send({ t: 'join', code, name });
});
$('#join-code').addEventListener('keydown', (e) => e.key === 'Enter' && $('#btn-join').click());
$('#name').addEventListener('keydown', (e) => e.key === 'Enter' && (urlRoom ? $('#btn-join') : $('#btn-create')).click());
$('#btn-resume').addEventListener('click', () => net.send({ t: 'hello', clientId: S.clientId, name: S.name }));

// ------------------------------------------------------------------ salon

const OPTION_FIELDS = [
  { key: 'players', label: 'Nombre de places', type: 'select', values: [[2, '2'], [3, '3'], [4, '4'], [5, '5'], [6, '6']] },
  {
    key: 'deck',
    label: 'Paquet',
    type: 'select',
    values: [[24, '24 cartes (du 9)'], [36, '36 cartes (du 6)'], [52, '52 cartes (du 2)']],
    filter: (v, o) => v !== 24 || o.players <= 3,
  },
  {
    key: 'throwIn',
    label: 'Qui attaque le défenseur',
    type: 'select',
    values: [['neighbours', 'Ses deux voisins'], ['all', 'Tous les autres joueurs']],
    show: (o) => o.players >= 4,
    help: "Avec « ses deux voisins », le joueur à droite du défenseur ouvre l'attaque, puis celui à sa gauche peut aussi poser des cartes : ce sont les deux attaquants.",
  },
  {
    key: 'transfer',
    label: 'Transfert',
    type: 'check',
    help: "Avant d'avoir couvert quoi que ce soit, le défenseur qui a une carte du même rang que l'attaque la pose : l'attaque passe au joueur suivant, qui doit couvrir toutes les cartes (ou transférer à son tour). Décoché : on ne peut que couvrir ou prendre.",
  },
  { key: 'firstBoutFive', label: '5 cartes au plus au premier pli', type: 'check' },
  {
    key: 'twoTrumps',
    label: 'Deux atouts',
    type: 'check',
    help: "Une carte cachée est glissée sous l'atout retourné, qui est donc pioché en avant-dernier. Celui qui pioche la carte cachée (la toute dernière) la montre : sa couleur devient le nouvel atout.",
  },
  {
    key: 'nextStart',
    label: 'Parties suivantes : qui attaque',
    type: 'select',
    values: [['left_of_fool', 'Le voisin de gauche du durak'], ['fool_attacked', 'On attaque le durak'], ['lowest_trump', 'Le plus petit atout']],
  },
];

function renderOptions() {
  const o = S.room.options;
  const host = S.room.youAreHost;
  const form = $('#options');
  form.innerHTML = '';
  for (const f of OPTION_FIELDS) {
    if (f.show && !f.show(o)) continue;
    const label = document.createElement('label');
    if (f.type === 'check') {
      label.className = 'check';
      const input = document.createElement('input');
      input.type = 'checkbox';
      input.checked = !!o[f.key];
      input.disabled = !host;
      input.addEventListener('change', () => send({ t: 'options', options: { [f.key]: input.checked } }));
      label.append(input, document.createTextNode(` ${f.label}`));
    } else {
      label.append(document.createTextNode(f.label));
      const sel = document.createElement('select');
      sel.disabled = !host;
      for (const [v, text] of f.values) {
        if (f.filter && !f.filter(v, o)) continue;
        const opt = document.createElement('option');
        opt.value = String(v);
        opt.textContent = text;
        if (String(o[f.key]) === String(v)) opt.selected = true;
        sel.append(opt);
      }
      sel.addEventListener('change', () => {
        const v = typeof f.values[0][0] === 'number' ? Number(sel.value) : sel.value;
        send({ t: 'options', options: { [f.key]: v } });
      });
      label.append(sel);
    }
    form.append(label);
    if (f.help) form.append(Object.assign(document.createElement('p'), { className: 'help', textContent: f.help }));
  }
  $('#opt-host-note').textContent = host ? '' : "(choisies par l'hôte)";
}

/** Ouvert sur le PC qui héberge le serveur (adresse localhost) ? */
const onHostPc = /^(localhost|127\.0\.0\.1|\[::1\])$/.test(location.hostname);

function shareLink() {
  let base = S.room.publicUrl || location.origin;
  // « localhost » ne marche que sur ce PC : on donne l'adresse du réseau local (même Wi-Fi).
  if (!S.room.publicUrl && onHostPc && S.room.lanUrls?.length) base = S.room.lanUrls[0];
  return `${base}/?room=${S.room.code}`;
}

function renderOnline() {
  const r = S.room;
  const st = r.tunnel?.state;
  const hint = $('#online-hint');
  hint.classList.remove('error');
  if (r.publicUrl) hint.textContent = "Partie en ligne : envoie ce lien à tes amis (navigateur, ou champ « Serveur » du jeu Godot).";
  else if (st === 'starting') hint.textContent = r.tunnel.message || "Ouverture de l'accès Internet… le lien va apparaître dans quelques secondes.";
  else if (st === 'error') {
    hint.textContent = r.tunnel.message || "L'accès Internet n'a pas pu s'ouvrir.";
    hint.classList.add('error');
  } else if (onHostPc) hint.textContent = 'Ce lien ne marche que sur le même réseau (Wi-Fi de la maison). Pour des amis à distance : « Jouer en ligne ».';
  else hint.textContent = '';
  const btn = $('#btn-online');
  btn.classList.toggle('hidden', !(r.youAreHost && onHostPc && !r.publicUrl && st !== 'starting'));
  btn.textContent = st === 'error' ? "Réessayer l'accès Internet" : "Jouer en ligne : ouvrir l'accès Internet";
}
$('#btn-online').addEventListener('click', () => send({ t: 'go_online' }));

function renderLobby() {
  const r = S.room;
  $('#lobby-code').textContent = r.code;
  $('#share-link').value = S.room.tunnel?.state === 'starting' && !S.room.publicUrl ? "Ouverture de l'accès Internet…" : shareLink();
  renderOnline();
  const wsBase = (r.publicUrl || location.origin).replace(/^http/, 'ws');
  $('#godot-hint').textContent = `Jeu Godot : adresse ${wsBase}/ws et code ${r.code}.`;
  const list = $('#seat-list');
  list.innerHTML = '';
  const host = r.youAreHost;
  r.seats.forEach((st, i) => {
    const li = document.createElement('li');
    if (st.isYou) li.classList.add('you');
    const num = document.createElement('span');
    num.className = 'num';
    num.textContent = i + 1;
    const who = document.createElement('span');
    who.className = 'who';
    const btns = [];
    if (st.kind === 'empty') {
      who.innerHTML = '<span class="muted">Place libre</span>';
      btns.push(button("S'asseoir", () => send({ t: 'sit', seat: i })));
      if (host) btns.push(button('+ Bot', () => send({ t: 'add_bot', seat: i })));
    } else if (st.kind === 'bot') {
      who.innerHTML = `${esc(st.name)}<span class="tag">bot</span>`;
      if (host) {
        const sel = document.createElement('select');
        for (const [v, t] of [['easy', 'facile'], ['normal', 'moyen'], ['hard', 'fort']]) {
          const o = document.createElement('option');
          o.value = v;
          o.textContent = t;
          if (st.level === v) o.selected = true;
          sel.append(o);
        }
        sel.addEventListener('change', () => send({ t: 'bot_level', seat: i, level: sel.value }));
        btns.push(sel);
        btns.push(button('Retirer', () => send({ t: 'clear_seat', seat: i })));
      }
      btns.push(button("S'asseoir", () => send({ t: 'sit', seat: i })));
    } else {
      who.innerHTML =
        `${esc(st.name)}` +
        (st.isHost ? '<span class="tag">hôte</span>' : '') +
        (st.isYou ? '<span class="tag">toi</span>' : '') +
        (st.connected ? '' : ' <span class="off">(absent)</span>');
      if (host && !st.isYou) btns.push(button('Retirer', () => send({ t: 'clear_seat', seat: i })));
    }
    if (st.fools) who.innerHTML += ` <span class="tag">durak ×${st.fools}</span>`;
    li.append(num, who, ...btns);
    list.append(li);
  });
  $('#spectators').textContent = r.spectators.length ? `Spectateurs : ${r.spectators.join(', ')}` : '';
  $('#btn-start').disabled = !host;
  $('#btn-start').textContent = r.gamesPlayed ? 'Nouvelle partie' : 'Lancer la partie';
  $('#start-hint').textContent = host
    ? 'Les places vides seront prises par des bots.'
    : "C'est l'hôte qui lance la partie.";
  renderOptions();
}

function button(text, onClick, cls = '') {
  const b = document.createElement('button');
  b.type = 'button';
  b.textContent = text;
  if (cls) b.className = cls;
  b.addEventListener('click', onClick);
  return b;
}

function esc(s) {
  return String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
}

$('#btn-copy').addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText($('#share-link').value);
    toast('Lien copié !');
  } catch {
    $('#share-link').select();
    toast('Sélectionne le lien et copie-le (Ctrl+C).');
  }
});
$('#btn-start').addEventListener('click', () => send({ t: 'start' }));
$('#btn-leave-lobby').addEventListener('click', () => send({ t: 'leave' }));

// ------------------------------------------------------------------ discussion

for (const form of $$('[data-chat]')) {
  form.addEventListener('submit', (e) => {
    e.preventDefault();
    const input = form.querySelector('input');
    const text = input.value.trim();
    if (text) send({ t: 'chat', text });
    input.value = '';
  });
}

function addChat(m, quiet = false) {
  for (const log of $$('.chat-log')) {
    const div = document.createElement('div');
    if (m.system) {
      div.className = 'sys';
      div.textContent = m.text;
    } else div.innerHTML = `<b>${esc(m.from)} :</b> ${esc(m.text)}`;
    log.append(div);
    while (log.children.length > 80) log.firstChild.remove();
    log.scrollTop = log.scrollHeight;
  }
  if (!quiet && !m.system && m.from !== S.name) sound.play('draw', 0.25);
}

// ------------------------------------------------------------------ la table

const mySeat = () => (S.room?.yourSeat ?? null);
const viewSeat = () => mySeat() ?? 0;
const seatName = (s) => S.room.seats[s]?.name || `Place ${s + 1}`;

/**
 * Emplacement (en % du tapis, haut-centre du bloc) des adversaires, vus depuis ma place
 * (moi en bas) : le voisin de gauche à gauche, puis dans le sens des aiguilles d'une montre.
 */
const SEAT_SPOTS = {
  2: [[50, 3]],
  3: [[24, 5], [76, 5]],
  4: [[9, 14], [50, 3], [91, 14]],
  5: [[9, 12], [31, 3], [69, 3], [91, 12]],
  6: [[8, 12], [27, 3], [50, 2], [73, 3], [92, 12]],
};

function seatPos(s) {
  const n = S.game.players;
  const rel = (s - viewSeat() + n) % n;
  if (rel === 0) return { x: 50, y: 104 };
  const [x, y] = SEAT_SPOTS[n][rel - 1];
  return { x, y };
}

function roleOf(g, s) {
  if (g.phase === 'over') {
    if (g.draw) return null;
    if (g.loser === s) return ['fool', 'durak'];
    return null;
  }
  if (g.out[s]) return ['out', 'sorti'];
  if (s === g.defender) return g.taking ? ['take', 'prend'] : ['def', 'défend'];
  if (attackersOf(g).includes(s)) return g.table.length && g.passed[s] ? ['pass', 'a fini'] : ['atk', 'attaque'];
  return null;
}

/** L'attaquant principal et l'autre voisin du défenseur (ou tous, selon l'option). */
function attackersOf(g) {
  return g.attackers?.length ? g.attackers : [g.attacker];
}

/** « Nicolas et Boris attaquent Ivan » */
function attackText(g) {
  const names = attackersOf(g).map(seatName);
  const who = names.length > 1 ? `${names.slice(0, -1).join(', ')} et ${names[names.length - 1]}` : names[0];
  return `${who} ${names.length > 1 ? 'attaquent' : 'attaque'} ${seatName(g.defender)}`;
}

function renderGame() {
  const g = S.game;
  const r = S.room;
  $('#game-code').textContent = r.code;
  const parts = [`${g.options.deck} cartes`, g.options.transfer ? 'transfert' : 'sans transfert'];
  if (g.options.throwIn === 'neighbours' && g.players >= 4) parts.push('attaque par les voisins');
  if (g.options.twoTrumps) parts.push('deux atouts');
  $('#game-info').textContent = parts.join(' · ');
  renderOpponents();
  renderDeck();
  renderTable();
  renderMe();
  renderSide();
  renderOver();
}

function renderOpponents() {
  const g = S.game;
  const box = $('#opponents');
  box.innerHTML = '';
  for (let s = 0; s < g.players; s++) {
    if (s === mySeat()) continue;
    const pos = seatPos(s);
    const el = document.createElement('div');
    el.className = g.players >= 5 ? 'opp small' : 'opp';
    el.dataset.seat = s;
    el.style.left = `${pos.x}%`;
    el.style.top = `${pos.y}%`;
    const fan = document.createElement('div');
    fan.className = 'fan';
    const count = g.handCounts[s];
    const shown = Math.min(count, 8);
    for (let k = 0; k < shown; k++) {
      const c = cardEl(null);
      const t = shown > 1 ? k / (shown - 1) - 0.5 : 0;
      c.style.transform = `translateX(-50%) rotate(${t * 40}deg)`;
      fan.append(c);
    }
    if (count) {
      const badge = document.createElement('span');
      badge.className = 'count';
      badge.textContent = count;
      fan.append(badge);
    }
    el.append(fan, nameplate(s));
    box.append(el);
  }
}

function nameplate(s) {
  const g = S.game;
  const st = S.room.seats[s];
  const p = document.createElement('div');
  p.className = 'nameplate';
  if (g.pending.includes(s) && g.phase === 'play') p.classList.add('acting');
  p.append(document.createTextNode(seatName(s)));
  if (st?.kind === 'bot') {
    const b = document.createElement('span');
    b.className = 'off';
    b.style.color = '#cfc3a8';
    b.textContent = 'bot';
    p.append(b);
  } else if (st && !st.connected) {
    const b = document.createElement('span');
    b.className = 'off';
    b.textContent = st.autopilot ? 'absent · pilote auto' : 'absent';
    p.append(b);
  }
  const role = roleOf(g, s);
  if (role) {
    const b = document.createElement('span');
    b.className = `role ${role[0]}`;
    b.textContent = role[1];
    p.append(b);
  }
  return p;
}

function renderDeck() {
  const g = S.game;
  // La rangée du centre (talon, table, défausse) commence à droite de la zone de l'atout.
  requestAnimationFrame(() => $('#felt').style.setProperty('--tz-w', `${$('#trump-zone').offsetWidth}px`));
  // L'atout a sa propre zone, à part du talon.
  const zone = $('#trump-zone');
  zone.innerHTML = '';
  const sym = SUIT_SYMBOLS[g.trump.suit];
  const head = document.createElement('div');
  head.className = 'trump-head';
  head.innerHTML = `Atout <b class="${isRed(g.trump.suit) ? 'red' : ''}">${sym}</b> ${SUIT_NAMES[g.trump.suit]}`;
  zone.append(head);
  const tc = cardEl(g.trump.card);
  if (!g.trump.inTalon && !g.trump.hiddenPending) tc.classList.add('drawn');
  zone.append(tc);
  const note = document.createElement('div');
  note.className = 'trump-note';
  if (g.trump.hiddenPending) note.textContent = g.trump.inTalon ? '2e atout caché au fond du talon' : 'Le 2e atout est la dernière carte du talon';
  else if (g.trump.firstSuit && g.trump.firstSuit !== g.trump.suit) note.textContent = `Ancien atout : ${SUIT_SYMBOLS[g.trump.firstSuit]}`;
  else note.textContent = g.trump.inTalon ? 'Dernière carte du talon' : 'Déjà piochée';
  zone.append(note);

  const talon = $('#talon');
  talon.innerHTML = '';
  const backs = Math.min(g.talonCount, 6);
  for (let k = 0; k < backs; k++) {
    const c = cardEl(null);
    c.style.transform = `translate(${-k * 1.5}px, ${-k * 1.5}px)`;
    talon.append(c);
  }
  if (!backs) talon.append(Object.assign(document.createElement('div'), { className: 'empty-pile', textContent: 'vide' }));
  $('#talon-count').textContent = g.talonCount ? `Talon : ${g.talonCount}` : 'Talon vide';
  const disc = $('#discard');
  disc.innerHTML = '';
  const n = Math.min(Math.ceil(g.discardCount / 4), 6);
  for (let k = 0; k < n; k++) {
    const c = cardEl(null);
    c.style.transform = `rotate(${((k * 47) % 30) - 15}deg)`;
    disc.append(c);
  }
  $('#discard-count').textContent = g.discardCount ? `Défausse : ${g.discardCount}` : '';
}

function myActions() {
  return S.me?.actions ?? [];
}

function renderTable() {
  const g = S.game;
  const box = $('#table-cards');
  box.innerHTML = '';
  const acts = myActions();
  const sel = S.selected;
  const targets = sel ? acts.filter((a) => a.card === sel && a.type === 'beat').map((a) => a.index) : [];
  g.table.forEach((p, i) => {
    const pair = document.createElement('div');
    pair.className = 'pair';
    pair.dataset.index = i;
    pair.append(cardEl(p.a, 'a'));
    if (p.d) pair.append(cardEl(p.d, 'd'));
    if (targets.includes(i)) {
      pair.classList.add('target');
      pair.addEventListener('click', () => doAct(`beat|${i}|${sel}`));
    }
    box.append(pair);
  });
  if (sel) {
    const tr = acts.find((a) => a.card === sel && a.type === 'transfer');
    if (tr) {
      const slot = document.createElement('div');
      slot.className = 'slot';
      slot.textContent = `Transférer à ${seatName(tr.to)}`;
      slot.addEventListener('click', () => doAct(tr.key));
      box.append(slot);
    }
  }
  if (!g.table.length && g.phase === 'play') {
    const empty = document.createElement('div');
    empty.className = 'table-empty';
    empty.textContent = attackText(g);
    box.append(empty);
  }
  if (g.table.length && g.phase === 'play') {
    const lim = document.createElement('div');
    lim.className = 'limit';
    lim.textContent = `${g.table.length} / ${g.limit} cartes`;
    box.append(lim);
  }
}

function cardActions(c) {
  return myActions().filter((a) => a.card === c && ['attack', 'beat', 'transfer'].includes(a.type));
}

function renderMe() {
  const g = S.game;
  const me = S.me;
  const hand = $('#hand');
  const prevCards = new Set([...hand.querySelectorAll('.card')].map((e) => e.dataset.card));
  hand.innerHTML = '';
  const s = mySeat();
  $('#me-name').innerHTML = '';
  if (s !== null) $('#me-name').append(nameplate(s));
  if (!me) {
    $('#hint').textContent = s === null ? 'Tu regardes la partie.' : '';
    $('#action-buttons').innerHTML = '';
    return;
  }
  const acts = myActions();
  const anyCardAct = acts.some((a) => ['attack', 'beat', 'transfer'].includes(a.type));
  if (S.selected && !me.hand.includes(S.selected)) S.selected = null;
  if (S.selected && !cardActions(S.selected).length) S.selected = null;
  const myHand = sortedHand(me.hand);
  const n = myHand.length;
  const width = hand.clientWidth || 800;
  // Grosse main : deux rangées de cartes plus petites qui se chevauchent (les coins restent lisibles).
  const twoRows = n > 14;
  hand.classList.toggle('two-rows', twoRows);
  const cwBase = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--cw-base')) || 92;
  const cw = cwBase * CARD_SIZES[cardSize] * (twoRows ? 0.8 : 1);
  const half = Math.ceil(n / 2);
  const rows = twoRows ? [myHand.slice(0, half), myHand.slice(half)] : [myHand];
  const rowEls = rows.map((row) => {
    const r = document.createElement('div');
    r.className = 'hand-row';
    r.dataset.overlap = row.length > 1 ? Math.min(6, (width - 30 - cw) / (row.length - 1) - cw) : 0;
    hand.append(r);
    return r;
  });
  myHand.forEach((c, i) => {
    const el = cardEl(c);
    const rowEl = rowEls[twoRows && i >= half ? 1 : 0];
    if (rowEl.children.length) el.style.marginLeft = `${rowEl.dataset.overlap}px`;
    const ca = cardActions(c);
    if (ca.length) el.classList.add('playable');
    else if (anyCardAct) el.classList.add('dim');
    if (S.selected === c) el.classList.add('selected');
    if (prevCards.size && !prevCards.has(c)) el.classList.add('new');
    el.addEventListener('click', () => onCardClick(c));
    el.addEventListener('mouseenter', () => previewTargets(c, true));
    el.addEventListener('mouseleave', () => previewTargets(c, false));
    rowEl.append(el);
  });
  renderButtons();
  renderHint();
}

function previewTargets(c, on) {
  if (S.selected) return;
  const idx = myActions().filter((a) => a.card === c && a.type === 'beat').map((a) => a.index);
  for (const p of $$('#table-cards .pair')) p.classList.toggle('preview', on && idx.includes(Number(p.dataset.index)));
}

function onCardClick(c) {
  const ca = cardActions(c);
  if (!ca.length) return;
  if (S.selected === c) {
    S.selected = null;
    return renderGame();
  }
  if (ca.length === 1) return doAct(ca[0].key);
  S.selected = c;
  renderGame();
}

document.addEventListener('keydown', (e) => {
  if (e.key !== 'Escape') return;
  const open = [...$$('#rules, #credits, #options-overlay')].filter((o) => !o.classList.contains('hidden'));
  if (open.length) for (const o of open) o.classList.add('hidden');
  else if (S.selected) {
    S.selected = null;
    renderGame();
  }
});

function doAct(key) {
  S.selected = null;
  send({ t: 'act', key });
}

function renderButtons() {
  const box = $('#action-buttons');
  box.innerHTML = '';
  for (const a of myActions()) {
    if (a.type === 'take') box.append(button('Je prends', () => doAct(a.key), 'take'));
    if (a.type === 'pass') {
      const b = button(a.label, () => doAct(a.key), 'pass');
      b.title = 'Je ne rajoute plus rien : le pli peut se terminer';
      box.append(b);
    }
  }
  // Rappel discret si le pli attend ma validation depuis longtemps (jamais de validation à ma place).
  const waiting = myActions().some((a) => a.type === 'pass');
  if (!waiting) S.passSince = null;
  else if (!S.passSince) S.passSince = Date.now();
}

setInterval(() => {
  if (S.passSince && Date.now() - S.passSince > 20000) {
    S.passSince = Date.now() + 10000; // prochain rappel 30 s plus tard
    sound.play('turn', 0.4);
    $('#action-buttons button.pass')?.classList.add('nudge');
  }
}, 1000);

function renderHint() {
  const g = S.game;
  const s = mySeat();
  const hint = $('#hint');
  hint.classList.remove('urgent');
  const acts = myActions();
  let text = '';
  if (g.phase === 'over') text = 'Partie terminée.';
  else if (g.out[s]) text = "Tu n'as plus de cartes : tu es sorti du jeu !";
  else if (s === g.defender && g.table.length && !g.taking) {
    const open = g.table.filter((p) => !p.d).length;
    if (open) {
      text = S.selected
        ? `Clique la carte à couvrir avec ${cardName(S.selected)}${acts.some((a) => a.type === 'transfer' && a.card === S.selected) ? ', ou « Transférer »' : ''}.`
        : `À toi de défendre : couvre ${open > 1 ? `les ${open} cartes` : 'la carte'}${acts.some((a) => a.type === 'transfer') ? ', transfère' : ''} ou prends.`;
      hint.classList.add('urgent');
    } else text = 'Tout est couvert. Les autres peuvent encore rajouter…';
  } else if (s === g.defender && g.taking) text = 'Tu prends. Les autres peuvent encore te donner des cartes.';
  else if (s === g.attacker && !g.table.length) {
    text = `À toi d'attaquer ${seatName(g.defender)} : pose une carte.`;
    hint.classList.add('urgent');
  } else if (!g.table.length && attackersOf(g).includes(s)) {
    text = `Tu attaques aussi ${seatName(g.defender)} : tu pourras rajouter dès que ${seatName(g.attacker)} aura posé.`;
  } else if (acts.some((a) => a.type === 'attack')) {
    const ranks = [...new Set(acts.filter((a) => a.type === 'attack').map((a) => rankOf(a.card)))];
    text = g.taking
      ? `${seatName(g.defender)} prend : tu peux lui donner des ${ranks.join(', ')}.`
      : `Tu peux rajouter : ${ranks.join(', ')}.`;
    if (acts.some((a) => a.type === 'pass')) {
      text += ' Sinon, valide la fin de ton attaque.';
      hint.classList.add('urgent');
    }
  } else if (acts.some((a) => a.type === 'pass')) {
    text = g.taking
      ? `${seatName(g.defender)} prend. Tu n'as rien à lui donner : valide.`
      : 'Tout est couvert. Tu n’as rien à rajouter : valide la fin de ton attaque.';
    hint.classList.add('urgent');
  } else if (g.table.length && !g.taking && g.table.some((p) => !p.d)) text = `${seatName(g.defender)} défend…`;
  else if (g.table.length) text = g.taking ? `${seatName(g.defender)} prend…` : 'On attend les derniers rajouts…';
  else text = `${attackText(g)}…`;
  hint.textContent = text;
}

function renderSide() {
  const g = S.game;
  const list = $('#score-list');
  list.innerHTML = '';
  for (let s = 0; s < g.players; s++) {
    const li = document.createElement('li');
    const st = S.room.seats[s];
    if (s === mySeat()) li.classList.add('me');
    if (g.phase === 'play' && g.pending.includes(s)) li.classList.add('acting');
    const role = roleOf(g, s);
    li.innerHTML =
      `<span class="who">${esc(seatName(s))}${s === mySeat() ? ' (toi)' : ''}</span>` +
      (role ? `<span class="role ${role[0]}">${role[1]}</span>` : '') +
      (st?.fools ? `<span class="fools" title="Parties perdues">durak ×${st.fools}</span>` : '') +
      `<span class="count">${g.out[s] ? '—' : g.handCounts[s]}</span>`;
    list.append(li);
  }
  // Déroulement : cartes en gras (rouges pour cœur et carreau), mes coups marqués d'un trait doré,
  // un petit espace avant chaque nouveau pli.
  const log = $('#log');
  log.innerHTML = '';
  const entries = g.log.slice(-30);
  entries.forEach((e, i) => {
    const d = document.createElement('div');
    d.className = 'entry';
    if (e.seat === null || e.seat === undefined) d.classList.add('sys');
    else if (e.seat === mySeat()) d.classList.add('mine');
    if (i > 0 && ((/ attaque /.test(e.text) && / : /.test(e.text)) || / distribue/.test(e.text))) d.classList.add('new-bout');
    d.innerHTML = esc(e.text).replace(/(10|[2-9]|Valet|Dame|Roi|As)([♠♣♥♦])/g, (m, r, su) => `<span class="c${su === '♥' || su === '♦' ? ' red' : ''}">${r}${su}</span>`);
    log.append(d);
  });
  log.scrollTop = log.scrollHeight;
}

function renderOver() {
  const g = S.game;
  const r = S.room;
  if (g.phase !== 'over' || r.status !== 'finished') {
    $('#over').classList.add('hidden');
    return;
  }
  if (S.overShown === 'closed') return;
  const s = mySeat();
  let title;
  let text = '';
  if (g.draw) {
    title = 'Égalité !';
    text = 'Les dernières mains se sont vidées ensemble : personne ne perd.';
  } else {
    title = g.loser === s ? 'Tu es le durak !' : `${seatName(g.loser)} est le durak !`;
    if (s !== null && g.loser !== s) text = 'Bien joué, tu t’en es sorti.';
  }
  $('#over-title').textContent = title;
  $('#over-text').textContent = text;
  const sc = $('#over-scores');
  sc.innerHTML = '';
  r.seats.forEach((st, i) => {
    const li = document.createElement('li');
    li.innerHTML = `<span>${esc(st.name || `Place ${i + 1}`)}</span><span class="fools">durak ×${st.fools || 0}</span>`;
    sc.append(li);
  });
  const btns = $('#over-buttons');
  btns.innerHTML = '';
  if (r.youAreHost) {
    btns.append(button('Revanche', () => send({ t: 'start' }), 'primary'));
    btns.append(button('Retour au salon', () => send({ t: 'to_lobby' })));
  } else btns.append(Object.assign(document.createElement('p'), { className: 'small muted', textContent: "L'hôte peut lancer la revanche." }));
  btns.append(button('Voir la table', () => {
    S.overShown = 'closed';
    $('#over').classList.add('hidden');
  }));
  if (!S.overShown) {
    S.overShown = true;
    setTimeout(() => {
      if (S.overShown === true && S.game?.phase === 'over') $('#over').classList.remove('hidden');
    }, 900);
    const lost = !g.draw && g.loser === s;
    setTimeout(() => sound.play(lost ? 'lose' : 'win', 0.6), 600);
  } else if (S.overShown === true) $('#over').classList.remove('hidden');
}

// ------------------------------------------------------------------ animations

/** Centre d'un élément, en px relatifs au tapis. */
function centerIn(el) {
  const f = $('#felt').getBoundingClientRect();
  const r = el.getBoundingClientRect();
  return { x: r.left + r.width / 2 - f.left, y: r.top + r.height / 2 - f.top };
}

function seatPoint(s) {
  const felt = $('#felt');
  if (s === mySeat()) return { x: felt.clientWidth / 2, y: felt.clientHeight + 60 };
  const el = document.querySelector(`.opp[data-seat="${s}"]`);
  if (el) return centerIn(el);
  const p = seatPos(s);
  return { x: (p.x / 100) * felt.clientWidth, y: (p.y / 100) * felt.clientHeight };
}

/** Avant de redessiner : les cartes qui quittent la table s'envolent (défausse ou ramassage). */
function animateBefore(prev, g) {
  if (!prev) return;
  const ev = g.events || [];
  const end = ev.find((e) => e.type === 'discard' || e.type === 'take');
  if (!end) return;
  const fx = $('#fx');
  const dest = end.type === 'discard' ? centerIn($('#discard-area')) : seatPoint(end.seat);
  for (const card of $$('#table-cards .card')) {
    const from = centerIn(card);
    const ghost = cardEl(card.dataset.card);
    ghost.style.left = `${from.x - card.offsetWidth / 2}px`;
    ghost.style.top = `${from.y - card.offsetHeight / 2}px`;
    fx.append(ghost);
    const to = `translate(${dest.x - from.x}px, ${dest.y - from.y}px) scale(0.6) rotate(${end.type === 'discard' ? 40 : 0}deg)`;
    ghost.animate([{ transform: 'none', opacity: 1 }, { transform: to, opacity: 0 }], {
      duration: 550,
      easing: 'cubic-bezier(.3,.7,.3,1)',
      fill: 'forwards',
    });
    setTimeout(() => ghost.remove(), 600);
  }
  sound.play(end.type === 'discard' ? 'discard' : 'take', 0.6);
}

/** Après avoir redessiné : les nouvelles cartes arrivent de la place qui les a jouées. */
function animateAfter(prev, g) {
  const ev = g.events || [];
  for (const e of ev) {
    if (e.type === 'attack' || e.type === 'beat' || e.type === 'transfer') {
      const el = document.querySelector(`#table-cards .card[data-card="${e.card}"]`);
      if (el) {
        const from = seatPoint(e.seat);
        const to = centerIn(el);
        const base = getComputedStyle(el).transform;
        const end = base === 'none' ? 'none' : base;
        el.animate([{ transform: `translate(${from.x - to.x}px, ${from.y - to.y}px) ${end === 'none' ? '' : end}` }, { transform: end }], {
          duration: 400,
          easing: 'cubic-bezier(.3,.7,.3,1)',
        });
      }
      sound.play('place', 0.7);
    }
    if (e.type === 'transfer') banner(`${seatName(e.seat)} transfère l'attaque à ${seatName(e.to)} !`);
    if (e.type === 'taking') banner(`${seatName(e.seat)} prend !`);
    if (e.type === 'trump_change') {
      const suit = `${SUIT_SYMBOLS[suitOf(e.card)]} ${SUIT_NAMES[suitOf(e.card)]}`;
      banner(`${seatName(e.seat)} pioche la carte cachée : ${e.same ? `l'atout reste ${suit}` : `nouvel atout ${suit} !`}`);
      sound.play('shuffle', 0.5);
    }
    if (e.type === 'out' && e.seat !== mySeat()) banner(`${seatName(e.seat)} n'a plus de cartes !`);
    if (e.type === 'draw' && e.seat === mySeat()) setTimeout(() => sound.play('draw', 0.5), 300);
    if (e.type === 'deal') {
      sound.play('shuffle', 0.6);
      const sym = SUIT_SYMBOLS[suitOf(e.trump)];
      const who = g.reveal ? ` · ${seatName(g.reveal.seat)} a le plus petit atout (${cardName(g.reveal.card)})` : '';
      banner(`Nouvelle donne · atout ${sym} ${SUIT_NAMES[suitOf(e.trump)]}${who}`);
    }
  }
  // C'est à moi : un petit son (défendre ou attaquer seulement, pas à chaque rajout possible).
  const s = mySeat();
  const acting = g.phase === 'play' && s !== null && ((s === g.defender && g.table.some((p) => !p.d) && !g.taking) || (s === g.attacker && !g.table.length));
  if (acting && !S.wasActing) {
    sound.play('turn', 0.5);
    if (document.hidden) document.title = '★ À toi ! – Durak';
  }
  S.wasActing = acting;
}

document.addEventListener('visibilitychange', () => {
  if (!document.hidden) document.title = 'Durak entre amis';
});

function banner(text) {
  const b = $('#banner');
  b.textContent = text;
  b.classList.remove('hidden');
  b.style.animation = 'none';
  void b.offsetWidth;
  b.style.animation = '';
  clearTimeout(banner.timer);
  banner.timer = setTimeout(() => b.classList.add('hidden'), 2600);
}

// ------------------------------------------------------------------ boutons généraux

$('#btn-quit').addEventListener('click', () => {
  if (S.game?.phase === 'play' && mySeat() !== null && !confirm('Quitter la partie ? Un bot prendra ta place.')) return;
  send({ t: 'leave' });
});
// ---- Options (mêmes réglages que le jeu Godot)
function openOptions() {
  $('#opt-volume').value = Math.round(sound.getVolume() * 100);
  $('#opt-volume-val').textContent = `${Math.round(sound.getVolume() * 100)} %`;
  $('#opt-mute').checked = sound.isMuted();
  $('#opt-cards').value = String(cardSize);
  $('#opt-sort').value = handSort;
  $('#opt-full').checked = !!document.fullscreenElement;
  $('#options-overlay').classList.remove('hidden');
}
for (const a of $$('[data-open="options"]'))
  a.addEventListener('click', (e) => {
    e.preventDefault();
    openOptions();
  });
$('#opt-volume').addEventListener('input', (e) => {
  sound.setVolume(Number(e.target.value) / 100);
  $('#opt-volume-val').textContent = `${e.target.value} %`;
  if (sound.isMuted() && Number(e.target.value) > 0) {
    sound.setMuted(false);
    $('#opt-mute').checked = false;
  }
});
$('#opt-volume').addEventListener('change', () => sound.play('place', 0.7));
$('#opt-mute').addEventListener('change', (e) => sound.setMuted(e.target.checked));
$('#opt-cards').addEventListener('change', (e) => {
  cardSize = Number(e.target.value);
  localStorage.setItem('durak.cards', String(cardSize));
  applyCardSize();
  if (S.game) renderGame();
});
$('#opt-sort').addEventListener('change', (e) => {
  handSort = e.target.value === 'rank' ? 'rank' : 'suit';
  localStorage.setItem('durak.sort', handSort);
  if (S.game) renderGame();
});
$('#opt-full').addEventListener('change', (e) => {
  if (e.target.checked) document.documentElement.requestFullscreen?.().catch(() => (e.target.checked = false));
  else if (document.fullscreenElement) document.exitFullscreen?.();
});
$('#btn-side').addEventListener('click', () => $('#side').classList.toggle('open'));
for (const a of $$('[data-open="rules"]'))
  a.addEventListener('click', (e) => {
    e.preventDefault();
    $('#rules').classList.remove('hidden');
  });
for (const c of $$('[data-close]')) c.addEventListener('click', () => c.closest('.overlay').classList.add('hidden'));
for (const id of ['rules', 'credits', 'options-overlay']) $(`#${id}`).addEventListener('click', (e) => e.target.id === id && $(`#${id}`).classList.add('hidden'));
for (const a of $$('[data-open="credits"]'))
  a.addEventListener('click', (e) => {
    e.preventDefault();
    $('#credits').classList.remove('hidden');
  });
window.addEventListener('resize', () => S.game && renderMe());

preloadCards();
net.connect();
