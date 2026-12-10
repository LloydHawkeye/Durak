/**
 * Tunnel Cloudflare « rapide » (cloudflared, gratuit, sans compte) : donne une adresse
 * https://xxx.trycloudflare.com qui mène au serveur local. Utilisé par `online.js`
 * (jouer-en-ligne.bat) et par le bouton « Jouer en ligne » du jeu Godot.
 */
import { spawn } from 'node:child_process';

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

/**
 * Ouvre le tunnel vers `http://localhost:port`. L'état est publié par `manager.setTunnel`
 * ({state: 'starting' | 'on' | 'error', message}) et l'adresse par `manager.setPublicUrl`.
 * Renvoie { stop() }.
 */
export function openTunnel({
  port,
  manager,
  log = console,
  bin = process.env.CLOUDFLARED || 'cloudflared',
  args = ['tunnel', '--no-autoupdate', '--url', `http://localhost:${port}`], // remplaçables pour les tests
}) {
  let tunnel = null;
  let retryTimer = null;
  let stopping = false;
  const set = (state, message = null) => manager.setTunnel({ state, message });

  const start = (attempt) => {
    let output = '';
    let shown = false;
    let failed = false;
    set('starting', attempt ? `Nouvel essai (${attempt + 1})…` : null);
    tunnel = spawn(bin, args, {
      stdio: ['ignore', 'pipe', 'pipe'],
      windowsHide: true,
    });
    const onData = (buf) => {
      output = (output + buf).slice(-20000);
      const url = extractTunnelUrl(buf);
      if (!url || shown) return;
      shown = true;
      manager.setPublicUrl(url);
      set('on');
      log.log('\n==============================================================');
      log.log('  Partie en ligne prête !');
      log.log(`  Lien à envoyer : ${url}`);
      log.log('  (navigateur, ou champ « Serveur » du jeu Godot ; le salon donne ce lien avec le code)');
      log.log('==============================================================\n');
    };
    tunnel.stdout.on('data', onData);
    tunnel.stderr.on('data', onData);
    tunnel.on('error', (err) => {
      failed = true;
      const text =
        err.code === 'ENOENT'
          ? 'cloudflared est introuvable. Installe-le avec : winget install --id Cloudflare.cloudflared'
          : `Erreur cloudflared : ${err.message}`;
      log.error(text);
      set('error', text);
    });
    tunnel.on('exit', (code) => {
      if (stopping || failed || code === null) return;
      if (shown) {
        manager.setPublicUrl(null);
        set('error', "Le tunnel s'est arrêté : l'adresse Internet ne marche plus.");
        log.error("Le tunnel cloudflared s'est arrêté : l'adresse Internet ne marche plus.");
        return;
      }
      const why = tunnelFailureReason(output);
      const delay = RETRY_DELAYS[attempt];
      if (why.transient && delay) {
        log.error(`${why.text} Nouvel essai dans ${delay} s…`);
        set('starting', `${why.text} Nouvel essai dans ${delay} s…`);
        retryTimer = setTimeout(() => start(attempt + 1), delay * 1000);
      } else {
        const text = `${why.text}${why.transient ? ' Réessaie dans quelques minutes.' : ''}`;
        log.error(text);
        set('error', text);
      }
    });
  };
  start(0);

  return {
    stop() {
      stopping = true;
      clearTimeout(retryTimer);
      tunnel?.kill();
    },
  };
}
