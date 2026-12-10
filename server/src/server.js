/**
 * Serveur du Durak : sert le client web (dossier ../../web) et la passerelle WebSocket /ws
 * utilisée à la fois par le client web et par le client Godot.
 *
 *   npm start              → http://localhost:3000
 *   PORT=8080 npm start    → autre port
 */
import http from 'node:http';
import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { WebSocketServer } from 'ws';
import { RoomManager } from './rooms.js';
import { lanAddresses, openBrowser } from './net-utils.js';
import { openTunnel } from './tunnel.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const DEFAULT_WEB_ROOT = path.resolve(process.env.WEB_ROOT || path.join(__dirname, '..', '..', 'web'));
const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.png': 'image/png',
  '.ogg': 'audio/ogg',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.txt': 'text/plain; charset=utf-8',
  '.md': 'text/markdown; charset=utf-8',
  '.woff2': 'font/woff2',
};

async function serveStatic(req, res, webRoot) {
  const url = new URL(req.url, 'http://localhost');
  const headers = { 'Access-Control-Allow-Origin': '*' };

  if (url.pathname === '/health') {
    res.writeHead(200, { ...headers, 'Content-Type': 'text/plain' });
    return res.end('ok');
  }
  let rel;
  try {
    rel = decodeURIComponent(url.pathname);
  } catch {
    res.writeHead(400);
    return res.end();
  }
  let file = path.normalize(path.join(webRoot, rel));
  if (file !== webRoot && !file.startsWith(webRoot + path.sep)) {
    res.writeHead(403);
    return res.end();
  }
  try {
    let st = await fs.stat(file);
    if (st.isDirectory()) {
      file = path.join(file, 'index.html');
      st = await fs.stat(file);
    }
    const ext = path.extname(file).toLowerCase();
    const body = await fs.readFile(file);
    res.writeHead(200, {
      ...headers,
      'Content-Type': MIME[ext] || 'application/octet-stream',
      'Cache-Control': ext === '.html' || ext === '.js' || ext === '.css' ? 'no-cache' : 'public, max-age=3600',
    });
    res.end(req.method === 'HEAD' ? undefined : body);
  } catch {
    res.writeHead(404, { ...headers, 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Introuvable');
  }
}

export function createDurakServer({ webRoot = DEFAULT_WEB_ROOT, tunnelCommand = null, ...managerOptions } = {}) {
  const manager = new RoomManager(managerOptions);
  let boundPort = null; // port d'écoute réel (connu après listen)
  let tunnel = null;
  /** Ouvre l'accès Internet (tunnel Cloudflare) à la demande d'un joueur assis devant ce PC. */
  manager.onGoOnline = () => {
    if (boundPort === null) return;
    const st = manager.tunnel?.state;
    if (tunnel && (st === 'starting' || st === 'on')) return;
    tunnel?.stop();
    tunnel = openTunnel({ port: boundPort, manager, log: managerOptions.logger || console, ...(tunnelCommand || {}) });
  };
  const server = http.createServer((req, res) => {
    serveStatic(req, res, webRoot).catch(() => {
      res.writeHead(500);
      res.end();
    });
  });
  const wss = new WebSocketServer({ server, path: '/ws', maxPayload: 64 * 1024 });
  // ws réémet ici les erreurs du serveur HTTP (port occupé…) : elles sont traitées par listen().
  wss.on('error', () => {});
  wss.on('connection', (ws, req) => {
    ws.isAlive = true;
    // Connexion directe depuis ce PC (pas par le tunnel, qui arrive aussi de localhost mais avec
    // les en-têtes de Cloudflare) : seule autorisée à ouvrir l'accès Internet.
    const addr = req.socket.remoteAddress || '';
    ws.isLocal = /^(::1|127\.|::ffff:127\.)/.test(addr) && !req.headers['cf-connecting-ip'] && !req.headers['cf-ray'];
    ws.on('pong', () => (ws.isAlive = true));
    manager.connect(ws);
  });
  // Détecte les connexions mortes (wifi coupé, onglet tué…).
  const heartbeat = setInterval(() => {
    for (const ws of wss.clients) {
      if (!ws.isAlive) {
        ws.terminate();
        continue;
      }
      ws.isAlive = false;
      ws.ping();
    }
  }, 25_000);
  heartbeat.unref?.();

  return {
    server,
    wss,
    manager,
    /** Sans hôte précisé, Node écoute en IPv6 + IPv4 (« localhost » peut se résoudre en ::1). */
    listen(port = 3000, host = process.env.HOST) {
      return new Promise((resolve, reject) => {
        const fail = (err) => reject(err);
        server.once('error', fail);
        const done = () => {
          server.off('error', fail);
          const p = server.address().port;
          boundPort = p;
          manager.lanUrls = lanAddresses().map((ip) => `http://${ip}:${p}`);
          resolve(p);
        };
        if (host) server.listen(port, host, done);
        else server.listen(port, done);
      });
    },
    goOnline() {
      manager.onGoOnline();
    },
    close() {
      clearInterval(heartbeat);
      tunnel?.stop();
      manager.close();
      for (const ws of wss.clients) ws.terminate();
      wss.close();
      return new Promise((resolve) => server.close(() => resolve()));
    },
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const port = Number(process.env.PORT) || 3000;
  const app = createDurakServer();
  app.listen(port).then(
    (p) => {
      console.log(`Durak prêt : http://localhost:${p}  (WebSocket : ws://localhost:${p}/ws)`);
      for (const url of app.manager.lanUrls) console.log(`Même Wi-Fi : ${url}   (Godot : ${url.replace(/^http/, 'ws')}/ws)`);
      if (process.argv.includes('--open')) openBrowser(`http://localhost:${p}`);
    },
    (err) => {
      if (err.code === 'EADDRINUSE') console.error(`Le port ${port} est déjà utilisé : le serveur tourne peut-être déjà.`);
      else console.error(err);
      process.exit(1);
    },
  );
}
