/**
 * Jouer par Internet sans hébergement : lance le serveur ET un tunnel Cloudflare (cloudflared).
 *
 *   npm run online
 *
 * Affiche le lien à envoyer aux joueurs (navigateur, ou champ « Serveur » du jeu Godot).
 * L'adresse change à chaque lancement (tunnel « rapide » gratuit, sans compte).
 */
import { pathToFileURL } from 'node:url';
import { createDurakServer } from './server.js';
import { openBrowser } from './net-utils.js';

export { tunnelFailureReason, extractTunnelUrl } from './tunnel.js';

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

  app.goOnline();

  const stop = () => {
    app.close().then(() => process.exit(0));
  };
  process.on('SIGINT', stop);
  process.on('SIGTERM', stop);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) main();
