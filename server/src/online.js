/**
 * Jouer par Internet sans hébergement : lance le serveur ET un tunnel Cloudflare (cloudflared).
 *
 *   npm run online
 *
 * Affiche le lien à envoyer aux joueurs web et l'adresse à mettre dans le client Godot.
 * L'adresse change à chaque lancement (tunnel « rapide » gratuit, sans compte).
 */
import { spawn } from 'node:child_process';
import { pathToFileURL } from 'node:url';
import { createDurakServer } from './server.js';
import { openBrowser } from './net-utils.js';

const RETRY_DELAYS = [30, 60]; // secondes avant chaque nouvel essai automatique

/**
 * Explique en français pourquoi cloudflared n'a pas donné d'adresse. `transient` : ça peut marcher
 * en réessayant un peu plus tard (service gratuit saturé, Internet coupé un instant…).
 */
export function tunnelFailureReason(text) {
  const t = String(text).toLowerCase();
  if (/no such host|dial tcp|connectex|network is unreachable/.test(t))
    return { text: "cloudflared n'arrive pas à joindre Cloudflare : vérifie ta connexion Internet.", transient: true };
  if (/failed to request quick tunnel|failed to unmarshal quick tunnel|context deadline exceeded|timeout|429|too many requests|1015/.test(t))
    return { text: 'Le service gratuit de Cloudflare (trycloudflare.com) est saturé ou refuse les demandes en ce moment.', transient: true };
  if (!t.trim()) return { text: "cloudflared s'est arrêté sans rien afficher.", transient: false };
  const line = String(text)
    .split('\n')
    .map((l) => l.trim())
    .reverse()
    .find((l) => / ERR |error|failed|Incorrect/.test(l));
  if (line) return { text: `cloudflared : ${line.replace(/^.*? ERR /, '').slice(0, 180)}`, transient: false };
  return { text: "Le service gratuit de Cloudflare (trycloudflare.com) n'a pas donné d'adresse.", transient: true };
}

/** Extrait l'adresse publique du tunnel d'une ligne de journal de cloudflared. */
export function extractTunnelUrl(text) {
  // « api.trycloudflare.com » apparaît dans les messages d'erreur : ce n'est pas l'adresse du tunnel.
  const m = String(text).match(/https:\/\/(?!api\.)[a-z0-9-]+\.trycloudflare\.com/i);
  return m ? m[0] : null;
}

async function main() {
  const port = Number(process.env.PORT) || 3000;
  const app = createDurakServer();
  try {
    await app.listen(port);
  } catch (err) {
    if (err.code === 'EADDRINUSE') {
      console.error(`Le port ${port} est déjà utilisé (le serveur tourne peut-être déjà).`);
      console.error(`Arrête-le, ou ouvre seulement le tunnel : cloudflared tunnel --url http://localhost:${port}`);
    } else console.error(err);
    process.exit(1);
  }
  console.log(`Serveur Durak lancé : http://localhost:${port}`);
  console.log('Ouverture du tunnel Cloudflare… (quelques secondes)');
  if (process.argv.includes('--open')) openBrowser(`http://localhost:${port}`);

  const bin = process.env.CLOUDFLARED || 'cloudflared';
  let tunnel = null;
  let retryTimer = null;
  let stopping = false;
  // Le service gratuit de Cloudflare refuse parfois les demandes (saturé, trop de demandes) : on réessaie.
  const startTunnel = (attempt) => {
    let output = '';
    let shown = false;
    tunnel = spawn(bin, ['tunnel', '--no-autoupdate', '--url', `http://localhost:${port}`], {
      stdio: ['ignore', 'pipe', 'pipe'],
    });
    const onData = (buf) => {
      output = (output + buf).slice(-20000);
      const url = extractTunnelUrl(buf);
      if (!url || shown) return;
      shown = true;
      app.manager.setPublicUrl(url);
      console.log('\n==============================================================');
      console.log('  Partie en ligne prête !');
      console.log(`  Joueurs web  : ${url}`);
      console.log(`  Client Godot : ${url.replace(/^https:/, 'wss:')}/ws   (« Rejoindre une partie »)`);
      console.log('  Dans le salon web, « Copier » donne ce lien avec le code de la partie.');
      console.log('  Ferme cette fenêtre pour arrêter le serveur et le tunnel.');
      console.log('==============================================================\n');
    };
    tunnel.stdout.on('data', onData);
    tunnel.stderr.on('data', onData);
    tunnel.on('error', (err) => {
      if (err.code === 'ENOENT') {
        console.error('cloudflared est introuvable. Installe-le avec : winget install --id Cloudflare.cloudflared');
        console.error(`Le serveur reste disponible en local sur http://localhost:${port}`);
      } else console.error('Erreur cloudflared :', err.message);
    });
    tunnel.on('exit', (code) => {
      if (stopping || code === null) return;
      if (shown) {
        app.manager.setPublicUrl(null);
        console.error("Le tunnel cloudflared s'est arrêté : l'adresse Internet ne marche plus.");
        return;
      }
      const why = tunnelFailureReason(output);
      const detail = output.split('\n').reverse().find((l) => /failed| ERR |error/.test(l));
      if (detail) console.error(`cloudflared : ${detail.trim().replace(/^.*? ERR /, '').slice(0, 240)}`);
      const delay = RETRY_DELAYS[attempt];
      if (why.transient && delay) {
        console.error(`${why.text} Nouvel essai dans ${delay} s…`);
        retryTimer = setTimeout(() => startTunnel(attempt + 1), delay * 1000);
      } else {
        console.error(`${why.text}${why.transient ? ' Réessaie dans quelques minutes.' : ''}`);
        console.error(`Le serveur reste disponible en local sur http://localhost:${port}`);
      }
    });
  };
  startTunnel(0);

  const stop = () => {
    stopping = true;
    clearTimeout(retryTimer);
    tunnel?.kill();
    app.close().then(() => process.exit(0));
  };
  process.on('SIGINT', stop);
  process.on('SIGTERM', stop);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
