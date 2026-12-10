import { test } from 'node:test';
import assert from 'node:assert/strict';
import WebSocket from 'ws';
import { createDurakServer } from '../src/server.js';

const quiet = { error() {}, log() {} };

function client(port, name) {
  const ws = new WebSocket(`ws://localhost:${port}/ws`);
  // `inbox` garde les messages pas encore attendus : plusieurs peuvent arriver d'un coup.
  const c = { ws, name, inbox: [], waiters: [] };
  ws.on('message', (data) => {
    const msg = JSON.parse(data.toString());
    const w = c.waiters.find((x) => x.pred(msg));
    if (w) {
      c.waiters.splice(c.waiters.indexOf(w), 1);
      w.resolve(msg);
    } else c.inbox.push(msg);
  });
  c.send = (m) => ws.send(JSON.stringify(m));
  c.wait = (pred, ms = 5000) => {
    const i = c.inbox.findIndex(pred);
    if (i >= 0) return Promise.resolve(c.inbox.splice(0, i + 1).pop());
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error(`attente trop longue (${name})`)), ms);
      c.waiters.push({
        pred,
        resolve: (m) => {
          clearTimeout(timer);
          c.inbox.length = 0;
          resolve(m);
        },
      });
    });
  };
  c.open = new Promise((r) => ws.on('open', r));
  return c;
}

test('salon : créer, rejoindre, options, lancer, jouer jusqu’au bout', async () => {
  const app = createDurakServer({ botDelay: 5, passDelay: 5, newBoutDelay: 5, logger: quiet });
  const port = await app.listen(0, '127.0.0.1');
  try {
    const a = client(port, 'Anna');
    const b = client(port, 'Boris');
    await Promise.all([a.open, b.open]);
    a.send({ t: 'hello', name: 'Anna' });
    await a.wait((m) => m.t === 'welcome');
    a.send({ t: 'create', name: 'Anna', options: { players: 3 } });
    const st = await a.wait((m) => m.t === 'state');
    const code = st.room.code;
    assert.match(code, /^[A-Z0-9]{5}$/);
    assert.equal(st.room.seats.length, 3);

    b.send({ t: 'hello', name: 'Boris' });
    await b.wait((m) => m.t === 'welcome');
    b.send({ t: 'join', code: code.toLowerCase(), name: 'Boris' });
    const sb = await b.wait((m) => m.t === 'state' && m.room.yourSeat !== null);
    assert.equal(sb.room.seats.filter((s) => s.kind === 'human').length, 2);

    // Seul l'hôte change les options.
    b.send({ t: 'options', options: { transfer: false } });
    await b.wait((m) => m.t === 'error');
    a.send({ t: 'options', options: { transfer: false, players: 4 } });
    await a.wait((m) => m.t === 'state' && m.room.options.transfer === false && m.room.seats.length === 4);

    a.send({ t: 'start' });
    await a.wait((m) => m.t === 'state' && m.game);

    // Les deux humains jouent comme des bots simples : défendre si possible, sinon prendre ; passer.
    const play = (c) => {
      c.ws.on('message', (data) => {
        const msg = JSON.parse(data.toString());
        if (msg.t !== 'state' || !msg.me || msg.game.phase !== 'play') return;
        const acts = msg.me.actions;
        const pick =
          acts.find((x) => x.type === 'beat') ||
          acts.find((x) => x.type === 'take') ||
          (msg.game.table.length === 0 ? acts.find((x) => x.type === 'attack') : null) ||
          acts.find((x) => x.type === 'pass');
        if (pick) setTimeout(() => c.send({ t: 'act', key: pick.key }), 2);
      });
    };
    play(a);
    play(b);
    const over = await a.wait((m) => m.t === 'state' && m.room.status === 'finished', 20000);
    assert.equal(over.game.phase, 'over');
    const fools = over.room.seats.reduce((s, x) => s + x.fools, 0);
    assert.equal(fools, over.game.draw ? 0 : 1);

    // Revanche : le durak distribue.
    a.send({ t: 'start' });
    const again = await a.wait((m) => m.t === 'state' && m.room.status === 'playing');
    if (!over.game.draw) assert.equal(again.game.dealer, over.game.loser);
    a.ws.close();
    b.ws.close();
  } finally {
    await app.close();
  }
});

test('reconnexion : le même clientId retrouve sa place', async () => {
  const app = createDurakServer({ logger: quiet });
  const port = await app.listen(0, '127.0.0.1');
  try {
    const a = client(port, 'Anna');
    await a.open;
    a.send({ t: 'hello', name: 'Anna' });
    const w = await a.wait((m) => m.t === 'welcome');
    a.send({ t: 'create', name: 'Anna' });
    const st = await a.wait((m) => m.t === 'state');
    a.ws.close();
    const a2 = client(port, 'Anna');
    await a2.open;
    a2.send({ t: 'hello', clientId: w.clientId });
    const back = await a2.wait((m) => m.t === 'welcome');
    assert.equal(back.roomCode, st.room.code);
    const st2 = await a2.wait((m) => m.t === 'state');
    assert.equal(st2.room.yourSeat, 0);
    a2.ws.close();
  } finally {
    await app.close();
  }
});

test('jouer en ligne : seul ce PC ouvre le tunnel, et le lien arrive dans le salon', async () => {
  // Faux cloudflared : affiche une adresse comme le vrai, puis reste ouvert.
  const fake = "console.error('INF |  https://essai-durak-test.trycloudflare.com  |'); setInterval(() => {}, 1000);";
  const app = createDurakServer({ logger: quiet, tunnelCommand: { bin: process.execPath, args: ['-e', fake] } });
  const port = await app.listen(0, '127.0.0.1');
  try {
    // Une connexion qui passe par le tunnel (en-têtes de Cloudflare) n'a pas le droit.
    const far = new WebSocket(`ws://localhost:${port}/ws`, { headers: { 'cf-ray': 'test' } });
    const farMsgs = [];
    far.on('message', (d) => farMsgs.push(JSON.parse(d.toString())));
    await new Promise((r) => far.on('open', r));
    far.send(JSON.stringify({ t: 'hello', name: 'Loin' }));
    far.send(JSON.stringify({ t: 'go_online' }));
    await new Promise((r) => setTimeout(r, 300));
    assert.ok(farMsgs.some((m) => m.t === 'error' && /héberge/.test(m.message)));
    far.close();

    const a = client(port, 'Anna');
    await a.open;
    a.send({ t: 'hello', name: 'Anna' });
    await a.wait((m) => m.t === 'welcome');
    a.send({ t: 'create', name: 'Anna' });
    await a.wait((m) => m.t === 'state');
    a.send({ t: 'go_online' });
    const st = await a.wait((m) => m.t === 'state' && m.room.tunnel?.state === 'on');
    assert.equal(st.room.publicUrl, 'https://essai-durak-test.trycloudflare.com');
    a.ws.close();
  } finally {
    await app.close();
  }
});
