/**
 * Parties privées (« rooms ») : un code à 5 caractères, 2 à 6 places, des bots
 * pour compléter, reconnexion transparente et pilote automatique quand un joueur
 * est déconnecté depuis trop longtemps.
 *
 * Le Durak se joue en temps réel : plusieurs places peuvent agir pendant un pli.
 * Les bots (et le pilote automatique) jouent un coup à la fois, avec une pause
 * pour laisser voir chaque carte.
 */
import { randomUUID, randomInt } from 'node:crypto';
import * as E from './engine.js';
import { botAction, BOT_LEVELS } from './bot.js';

const CODE_CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const CODE_LEN = 5;
const BOT_NAMES = ['Ivan', 'Olga', 'Boris', 'Natacha', 'Igor', 'Svetlana', 'Dmitri', 'Tatiana', 'Sacha', 'Ludmila', 'Vassili', 'Irina'];
const MAX_NAME = 16;
const MAX_CHAT = 200;
const CHAT_HISTORY = 60;
const MIN_SEATS = 2;
const MAX_SEATS = 6;

export class UserError extends Error {}

export function cleanName(n) {
  return String(n ?? '')
    .replace(/[\u0000-\u001f\u007f<>]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, MAX_NAME);
}

function send(ws, msg) {
  if (ws && ws.readyState === 1) ws.send(JSON.stringify(msg));
}

export class RoomManager {
  constructor({
    botDelay = 1000, // pause avant qu'un bot pose une carte
    passDelay = 600, // pause avant qu'un bot passe
    newBoutDelay = 1400, // pause après la fin d'un pli (on voit les cartes partir)
    passTimeoutMs = 12000, // un humain qui ne rajoute rien passe tout seul
    graceMs = 30000, // délai avant que le pilote automatique remplace un joueur déconnecté
    roomTtlMs = 30 * 60 * 1000,
    logger = console,
  } = {}) {
    Object.assign(this, { botDelay, passDelay, newBoutDelay, passTimeoutMs, graceMs, roomTtlMs, logger });
    this.rooms = new Map();
    this.clients = new Map();
    this.publicUrl = null;
    this.lanUrls = [];
    this.cleanupTimer = setInterval(() => this.cleanup(), 60_000);
    this.cleanupTimer.unref?.();
  }

  setPublicUrl(url) {
    this.publicUrl = url;
    for (const room of this.rooms.values()) room.broadcast();
  }

  // ---------------------------------------------------------------- connexions

  connect(ws) {
    const conn = { ws, client: null };
    ws.on('message', (data) => {
      let msg;
      try {
        msg = JSON.parse(data.toString());
      } catch {
        return send(ws, { t: 'error', message: 'Message illisible.' });
      }
      try {
        this.handle(conn, msg);
      } catch (err) {
        if (err instanceof E.RuleError || err instanceof UserError) send(ws, { t: 'error', message: err.message });
        else {
          this.logger.error(err);
          send(ws, { t: 'error', message: 'Erreur interne du serveur.' });
        }
      }
    });
    ws.on('close', () => this.disconnect(conn));
    ws.on('error', () => {});
    return conn;
  }

  handle(conn, msg) {
    if (!msg || typeof msg.t !== 'string') return;
    if (msg.t === 'hello') return this.hello(conn, msg);
    if (msg.t === 'ping') return send(conn.ws, { t: 'pong', ts: msg.ts });
    const client = conn.client;
    if (!client) throw new UserError('Connexion non initialisée (hello manquant).');
    const room = client.roomCode ? this.rooms.get(client.roomCode) : null;
    switch (msg.t) {
      case 'create':
        return this.createRoom(client, msg);
      case 'join':
        return this.joinRoom(client, msg);
      case 'leave':
        if (room) room.leave(client, true);
        else send(client.ws, { t: 'left' });
        return;
      case 'rename': {
        const name = cleanName(msg.name);
        if (!name) throw new UserError('Nom invalide.');
        client.name = name;
        if (room) room.renamed(client);
        return;
      }
      default:
        if (!room) throw new UserError("Tu n'es dans aucune partie.");
        return room.handle(client, msg);
    }
  }

  hello(conn, msg) {
    const id =
      typeof msg.clientId === 'string' && /^[A-Za-z0-9_-]{8,64}$/.test(msg.clientId) ? msg.clientId : randomUUID();
    let client = this.clients.get(id);
    if (!client) {
      client = { id, name: 'Joueur', ws: null, roomCode: null, lastSeen: Date.now() };
      this.clients.set(id, client);
    }
    if (client.ws && client.ws !== conn.ws) {
      send(client.ws, { t: 'error', message: 'Cette session a été ouverte ailleurs.' });
      try {
        client.ws.close(4000, 'replaced');
      } catch {
        /* déjà fermé */
      }
    }
    if (conn.client && conn.client !== client && conn.client.ws === conn.ws) conn.client.ws = null;
    client.ws = conn.ws;
    client.lastSeen = Date.now();
    conn.client = client;
    const name = cleanName(msg.name);
    if (name) client.name = name;
    const room = client.roomCode ? this.rooms.get(client.roomCode) : null;
    if (client.roomCode && !room) client.roomCode = null;
    send(conn.ws, { t: 'welcome', clientId: id, name: client.name, roomCode: client.roomCode, publicUrl: this.publicUrl });
    if (room) room.reconnected(client);
  }

  disconnect(conn) {
    const c = conn.client;
    if (!c || c.ws !== conn.ws) return;
    c.ws = null;
    c.lastSeen = Date.now();
    const room = c.roomCode ? this.rooms.get(c.roomCode) : null;
    if (room) room.disconnected(c);
  }

  // ---------------------------------------------------------------- rooms

  newCode() {
    for (;;) {
      let code = '';
      for (let i = 0; i < CODE_LEN; i++) code += CODE_CHARS[randomInt(CODE_CHARS.length)];
      if (!this.rooms.has(code)) return code;
    }
  }

  createRoom(client, msg) {
    const name = cleanName(msg.name);
    if (name) client.name = name;
    this.leaveCurrent(client);
    const room = new Room(this, this.newCode(), client.id);
    if (msg.options) room.applyOptions(msg.options);
    this.rooms.set(room.code, room);
    room.join(client);
    return room;
  }

  joinRoom(client, msg) {
    const code = String(msg.code ?? '')
      .toUpperCase()
      .replace(/[^A-Z0-9]/g, '');
    const room = this.rooms.get(code);
    if (!room) throw new UserError(`Aucune partie ne porte le code « ${code || '?'} ».`);
    const name = cleanName(msg.name);
    if (name) client.name = name;
    if (client.roomCode && client.roomCode !== code) this.leaveCurrent(client);
    room.join(client);
    return room;
  }

  leaveCurrent(client) {
    const r = client.roomCode ? this.rooms.get(client.roomCode) : null;
    if (r) r.leave(client, false);
    client.roomCode = null;
  }

  cleanup(now = Date.now()) {
    for (const room of this.rooms.values()) {
      const anyone = [...room.members].some((id) => this.clients.get(id)?.ws);
      if (anyone) room.idleSince = null;
      else if (!room.idleSince) room.idleSince = now;
      else if (now - room.idleSince > this.roomTtlMs) room.destroy();
    }
    for (const [id, c] of this.clients) {
      if (!c.ws && !c.roomCode && now - c.lastSeen > 2 * 3600_000) this.clients.delete(id);
    }
  }

  close() {
    this.closed = true;
    clearInterval(this.cleanupTimer);
    for (const room of this.rooms.values()) {
      clearTimeout(room.timer);
      clearTimeout(room.deadlineTimer);
    }
  }
}

export class Room {
  constructor(mgr, code, hostId) {
    this.mgr = mgr;
    this.code = code;
    this.hostId = hostId;
    this.members = new Set();
    this.seats = Array(4).fill(null); // {kind:'human', clientId, name} | {kind:'bot', name, level}
    this.options = E.normalizeOptions({}, 4);
    this.status = 'lobby'; // 'lobby' | 'playing' | 'finished'
    this.game = null;
    this.chat = [];
    this.timer = null;
    this.deadlineTimer = null;
    this.passDeadline = null; // {version, at}
    this.disconnectedAt = new Map();
    this.idleSince = null;
    this.fools = Array(4).fill(0); // nombre de fois durak, par place
    this.lastFool = null;
    this.lastDealer = null;
    this.gamesPlayed = 0;
  }

  client(id) {
    return this.mgr.clients.get(id);
  }
  isConnected(id) {
    return !!this.client(id)?.ws;
  }
  seatOf(id) {
    return this.seats.findIndex((s) => s?.kind === 'human' && s.clientId === id);
  }
  /** Hôte effectif : si l'hôte est absent, n'importe quel membre connecté peut reprendre la main. */
  canHost(clientId) {
    return clientId === this.hostId || (!this.isConnected(this.hostId) && this.isConnected(clientId));
  }
  requireHost(client) {
    if (!this.canHost(client.id)) throw new UserError("Seule la personne qui a créé la partie (l'hôte) peut faire ça.");
    this.hostId = client.id;
  }
  requireLobby() {
    if (this.status === 'playing') throw new UserError('Impossible pendant une partie.');
  }
  seatIndex(v) {
    const s = Number(v);
    if (!Number.isInteger(s) || s < 0 || s >= this.seats.length) throw new UserError('Place invalide.');
    return s;
  }
  botName() {
    const used = new Set(this.seats.filter(Boolean).map((s) => s.name));
    return BOT_NAMES.find((n) => !used.has(n)) ?? `Bot ${used.size + 1}`;
  }
  nameOf(seat) {
    return this.seats[seat]?.name ?? `Place ${seat + 1}`;
  }

  // ---------------------------------------------------------------- membres

  join(client) {
    this.members.add(client.id);
    client.roomCode = this.code;
    this.disconnectedAt.delete(client.id);
    if (!this.hostId || !this.members.has(this.hostId)) this.hostId = client.id;
    const seat = this.seatOf(client.id);
    if (seat >= 0) this.seats[seat].name = client.name;
    else if (this.status !== 'playing') {
      const free = this.seats.findIndex((s) => !s);
      if (free >= 0) this.seats[free] = { kind: 'human', clientId: client.id, name: client.name };
    }
    send(client.ws, { t: 'chat_history', messages: this.chat });
    this.systemChat(`${client.name} a rejoint la table.`);
    this.update();
  }

  reconnected(client) {
    this.disconnectedAt.delete(client.id);
    send(client.ws, { t: 'chat_history', messages: this.chat });
    this.update();
  }

  disconnected(client) {
    this.disconnectedAt.set(client.id, Date.now());
    this.update();
  }

  renamed(client) {
    const seat = this.seatOf(client.id);
    if (seat >= 0) this.seats[seat].name = client.name;
    this.update();
  }

  leave(client, notify) {
    const seat = this.seatOf(client.id);
    if (seat >= 0) {
      if (this.status !== 'playing') this.seats[seat] = null;
      else {
        this.seats[seat] = { kind: 'bot', name: this.botName(), level: 'normal' };
        this.systemChat(`${client.name} a quitté la partie : ${this.seats[seat].name} (bot) prend sa place.`);
      }
    }
    this.members.delete(client.id);
    this.disconnectedAt.delete(client.id);
    client.roomCode = null;
    if (notify) send(client.ws, { t: 'left' });
    if (this.members.size === 0) return this.destroy();
    if (this.hostId === client.id)
      this.hostId = [...this.members].find((id) => this.isConnected(id)) ?? [...this.members][0];
    if (seat < 0 || this.status !== 'playing') this.systemChat(`${client.name} a quitté la table.`);
    this.update();
  }

  destroy() {
    clearTimeout(this.timer);
    clearTimeout(this.deadlineTimer);
    this.timer = null;
    for (const id of this.members) {
      const c = this.client(id);
      if (c && c.roomCode === this.code) c.roomCode = null;
    }
    this.members.clear();
    this.mgr.rooms.delete(this.code);
  }

  // ---------------------------------------------------------------- commandes

  handle(client, msg) {
    switch (msg.t) {
      case 'sit':
        return this.sit(client, msg.seat);
      case 'add_bot':
        return this.addBot(client, msg.seat);
      case 'bot_level':
        return this.setBotLevel(client, msg.seat, msg.level);
      case 'clear_seat':
        return this.clearSeat(client, msg.seat);
      case 'options':
        return this.setOptions(client, msg.options);
      case 'start':
        return this.start(client);
      case 'to_lobby':
        return this.toLobby(client);
      case 'act':
        return this.act(client, msg.key);
      case 'chat':
        return this.say(client, msg.text);
      default:
        throw new UserError(`Commande inconnue : ${msg.t}`);
    }
  }

  sit(client, seatV) {
    const seat = this.seatIndex(seatV);
    const cur = this.seatOf(client.id);
    if (cur === seat) return;
    const target = this.seats[seat];
    if (this.status !== 'playing') {
      if (target && target.kind === 'human') throw new UserError('Cette place est déjà prise.');
      if (cur >= 0) this.seats[cur] = null;
      this.seats[seat] = { kind: 'human', clientId: client.id, name: client.name };
    } else {
      if (cur >= 0) throw new UserError('Tu as déjà une place dans cette partie.');
      if (!target || target.kind !== 'bot') throw new UserError("En cours de partie, on ne peut prendre que la place d'un bot.");
      this.seats[seat] = { kind: 'human', clientId: client.id, name: client.name };
      this.systemChat(`${client.name} prend la place de ${target.name}.`);
    }
    this.update();
  }

  addBot(client, seatV) {
    this.requireHost(client);
    this.requireLobby();
    const seat = this.seatIndex(seatV);
    if (this.seats[seat]) throw new UserError('Cette place est déjà prise.');
    this.seats[seat] = { kind: 'bot', name: this.botName(), level: 'normal' };
    this.update();
  }

  setBotLevel(client, seatV, level) {
    this.requireHost(client);
    const seat = this.seatIndex(seatV);
    const st = this.seats[seat];
    if (!st || st.kind !== 'bot') throw new UserError("Cette place n'est pas un bot.");
    if (!BOT_LEVELS.includes(level)) throw new UserError('Niveau inconnu.');
    st.level = level;
    this.update();
  }

  clearSeat(client, seatV) {
    this.requireHost(client);
    this.requireLobby();
    const seat = this.seatIndex(seatV);
    const st = this.seats[seat];
    if (!st) return;
    if (st.kind === 'human' && st.clientId === client.id) throw new UserError('Utilise « Quitter » pour libérer ta propre place.');
    this.seats[seat] = null;
    this.update();
  }

  /** Change le nombre de places (2 à 6) en gardant les joueurs assis. */
  resize(count) {
    const n = Math.max(MIN_SEATS, Math.min(MAX_SEATS, Math.round(Number(count)) || 4));
    if (n === this.seats.length) return;
    const humans = this.seats.filter((s) => s?.kind === 'human');
    if (humans.length > n) throw new UserError(`Il y a ${humans.length} joueurs assis : impossible de passer à ${n} places.`);
    const kept = this.seats.slice(0, n);
    // Les humains des places supprimées reprennent une place libre (ou celle d'un bot).
    for (const h of this.seats.slice(n)) {
      if (h?.kind !== 'human') continue;
      let i = kept.findIndex((s) => !s);
      if (i < 0) i = kept.findIndex((s) => s.kind === 'bot');
      kept[i] = h;
    }
    while (kept.length < n) kept.push(null);
    this.seats = kept;
    this.fools = Array(n).fill(0);
    this.lastFool = null;
    this.lastDealer = null;
  }

  applyOptions(options = {}) {
    if (options.players !== undefined) this.resize(options.players);
    this.options = E.normalizeOptions({ ...this.options, ...options }, this.seats.length);
  }

  setOptions(client, options) {
    this.requireHost(client);
    this.requireLobby();
    this.applyOptions(options || {});
    this.update();
  }

  start(client) {
    this.requireHost(client);
    if (this.status === 'playing') throw new UserError('La partie est déjà commencée.');
    for (let s = 0; s < this.seats.length; s++)
      if (!this.seats[s]) this.seats[s] = { kind: 'bot', name: this.botName(), level: 'normal' };
    const n = this.seats.length;
    // Le durak distribue la partie suivante ; à la première, le donneur est tiré au sort.
    const dealer = this.lastFool ?? this.lastDealer ?? randomInt(n);
    this.game = E.createGame({ players: n, options: this.options, dealer, fool: this.lastFool });
    this.lastDealer = dealer;
    this.status = 'playing';
    this.passDeadline = null;
    this.systemChat(this.gamesPlayed ? 'Nouvelle partie ! Le durak distribue.' : 'La partie commence ! Bonne chance.');
    this.update();
  }

  toLobby(client) {
    this.requireHost(client);
    if (this.status === 'playing') throw new UserError("La partie n'est pas terminée.");
    this.status = 'lobby';
    this.game = null;
    this.update();
  }

  requirePlayer(client) {
    const seat = this.seatOf(client.id);
    if (seat < 0 || !this.game) throw new UserError("Tu n'as pas de place dans cette partie.");
    return seat;
  }

  act(client, key) {
    const seat = this.requirePlayer(client);
    if (this.status !== 'playing') throw new UserError('La partie est terminée.');
    E.applyAction(this.game, seat, String(key));
    this.gameChanged();
  }

  say(client, text) {
    const t = String(text ?? '')
      .replace(/[\u0000-\u001f\u007f]/g, ' ')
      .trim()
      .slice(0, MAX_CHAT);
    if (!t) return;
    const seat = this.seatOf(client.id);
    this.pushChat({ from: client.name, seat: seat >= 0 ? seat : null, text: t, ts: Date.now() });
  }

  systemChat(text) {
    this.pushChat({ from: null, seat: null, text, ts: Date.now(), system: true });
  }

  pushChat(message) {
    this.chat.push(message);
    if (this.chat.length > CHAT_HISTORY) this.chat.shift();
    for (const id of this.members) send(this.client(id)?.ws, { t: 'chat', message });
  }

  // ---------------------------------------------------------------- état & diffusion

  gameChanged() {
    const g = this.game;
    if (g?.phase === 'over' && this.status === 'playing') {
      this.status = 'finished';
      this.gamesPlayed += 1;
      if (g.draw) this.systemChat('Égalité : personne ne perd cette fois.');
      else if (g.teams) {
        const losers = this.seats.map((_, s) => s).filter((s) => g.teams[s] === g.loserTeam);
        for (const s of losers) this.fools[s] += 1;
        this.lastFool = g.loser;
        this.systemChat(`L'équipe de ${losers.map((s) => this.nameOf(s)).join(' et ')} perd la partie !`);
      } else {
        this.fools[g.loser] += 1;
        this.lastFool = g.loser;
        this.systemChat(`${this.nameOf(g.loser)} est le durak !`);
      }
    }
    this.update();
  }

  update() {
    if (this.mgr.closed) return;
    this.refreshDeadline();
    this.broadcast();
    this.schedule();
  }

  fmt(text) {
    return String(text).replace(/\{p(\d)\}/g, (_, d) => this.nameOf(+d));
  }

  publicGame() {
    const pub = E.publicState(this.game);
    pub.log = pub.log.map((l) => ({ seat: l.seat, text: this.fmt(l.text) }));
    return pub;
  }

  meView(seat) {
    const p = E.privateState(this.game, seat);
    p.actions = p.actions.map((a) => ({ ...a, label: this.fmt(a.label) }));
    return p;
  }

  roomView(clientId, seat) {
    const now = Date.now();
    return {
      code: this.code,
      status: this.status,
      options: { ...this.options, players: this.seats.length },
      youAreHost: this.canHost(clientId),
      yourSeat: seat >= 0 ? seat : null,
      publicUrl: this.mgr.publicUrl,
      lanUrls: this.mgr.lanUrls,
      passIn: this.passDeadline ? Math.max(0, this.passDeadline.at - now) : null,
      gamesPlayed: this.gamesPlayed,
      seats: this.seats.map((st, i) => {
        const fools = this.fools[i] ?? 0;
        if (!st) return { kind: 'empty', name: '', connected: false, fools };
        if (st.kind === 'bot') return { kind: 'bot', name: st.name, level: st.level, connected: true, fools };
        const connected = this.isConnected(st.clientId);
        const since = this.disconnectedAt.get(st.clientId);
        return {
          kind: 'human',
          name: st.name,
          connected,
          isYou: st.clientId === clientId,
          isHost: st.clientId === this.hostId,
          autopilot: !connected && this.status === 'playing' && since !== undefined && now - since >= this.mgr.graceMs,
          fools,
        };
      }),
      spectators: [...this.members]
        .filter((id) => this.seatOf(id) < 0)
        .map((id) => this.client(id)?.name ?? '?'),
    };
  }

  broadcast() {
    const game = this.game ? this.publicGame() : null;
    for (const id of this.members) {
      const c = this.client(id);
      if (!c?.ws) continue;
      const seat = this.seatOf(id);
      send(c.ws, {
        t: 'state',
        room: this.roomView(id, seat),
        game,
        me: this.game && seat >= 0 && seat < this.game.n ? this.meView(seat) : null,
      });
    }
  }

  // ---------------------------------------------------------------- bots, délais & pilote automatique

  /** Instant à partir duquel la place est jouée automatiquement (Infinity : humain présent). */
  autoAt(seat, now) {
    const st = this.seats[seat];
    if (!st || st.kind === 'bot') return now;
    if (this.isConnected(st.clientId)) return Infinity;
    return (this.disconnectedAt.get(st.clientId) ?? now) + this.mgr.graceMs;
  }

  levelOf(seat) {
    const st = this.seats[seat];
    return st?.kind === 'bot' ? st.level || 'normal' : 'hard';
  }

  /**
   * Quand tout est couvert (ou que le défenseur prend), les humains qui pourraient
   * encore rajouter ont quelques secondes pour le faire, puis passent tout seuls.
   */
  refreshDeadline() {
    const g = this.game;
    clearTimeout(this.deadlineTimer);
    this.deadlineTimer = null;
    if (!g || g.phase !== 'play' || this.status !== 'playing' || g.table.length === 0) {
      this.passDeadline = null;
      return;
    }
    const waiting = g.taking || E.unbeaten(g) === 0;
    const humans = E.pendingSeats(g).filter((s) => this.autoAt(s, Date.now()) === Infinity);
    if (!waiting || humans.length === 0) {
      this.passDeadline = null;
      return;
    }
    if (!this.passDeadline || this.passDeadline.version !== g.version)
      this.passDeadline = { version: g.version, at: Date.now() + this.mgr.passTimeoutMs };
    const wait = Math.max(0, this.passDeadline.at - Date.now());
    const version = g.version;
    this.deadlineTimer = setTimeout(() => this.expireDeadline(version), wait + 10);
  }

  expireDeadline(version) {
    this.deadlineTimer = null;
    const g = this.game;
    if (!g || g.version !== version || g.phase !== 'play') return;
    const humans = E.pendingSeats(g).filter((s) => this.autoAt(s, Date.now()) === Infinity);
    for (const s of humans)
      if (g.version === version && E.legalActions(g, s).some((a) => a.key === 'pass')) E.applyAction(g, s, 'pass');
    this.gameChanged();
  }

  /** Prochaine place jouée automatiquement qui veut agir, avec son coup. */
  nextAutoMove(now) {
    const g = this.game;
    const order = [];
    const pending = E.pendingSeats(g);
    for (const s of pending) order.push(s);
    for (const s of E.throwers(g)) if (!order.includes(s)) order.push(s);
    for (let s = 0; s < g.n; s++) if (!order.includes(s)) order.push(s); // échange du 6 d'atout
    for (const s of order) {
      if (this.autoAt(s, now) > now) continue;
      const key = botAction(g, s, this.levelOf(s));
      if (key) return { seat: s, key };
    }
    return null;
  }

  schedule() {
    clearTimeout(this.timer);
    this.timer = null;
    const g = this.game;
    if (!g || g.phase !== 'play' || this.status !== 'playing') return;
    const now = Date.now();
    const move = this.nextAutoMove(now);
    if (!move) {
      // Peut-être un joueur déconnecté dont le délai de grâce n'est pas fini.
      let wait = Infinity;
      for (const s of E.pendingSeats(g)) {
        const t = this.autoAt(s, now);
        if (t !== Infinity && t > now) wait = Math.min(wait, t - now);
      }
      if (wait < Infinity) this.timer = setTimeout(() => this.update(), wait + 20);
      return;
    }
    const newBout = g.table.length === 0 && g.events.some((e) => e.type === 'discard' || e.type === 'take' || e.type === 'deal');
    let delay = move.key === 'pass' ? this.mgr.passDelay : this.mgr.botDelay;
    if (newBout) delay = Math.max(delay, this.mgr.newBoutDelay);
    const version = g.version;
    this.timer = setTimeout(() => this.runBot(version), delay);
  }

  runBot(version) {
    this.timer = null;
    const g = this.game;
    if (!g || g.phase !== 'play' || this.status !== 'playing') return;
    if (g.version !== version) return this.schedule();
    const move = this.nextAutoMove(Date.now());
    if (!move) return this.schedule();
    try {
      E.applyAction(g, move.seat, move.key);
    } catch (err) {
      this.mgr.logger.error('Erreur du bot', err);
      return;
    }
    this.gameChanged();
  }
}
