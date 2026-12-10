import os from 'node:os';
import { spawn } from 'node:child_process';

/** Adresses IPv4 du réseau local (Wi-Fi / Ethernet), pour jouer sans Internet. */
export function lanAddresses() {
  const out = [];
  for (const list of Object.values(os.networkInterfaces())) {
    for (const a of list || []) {
      if (a.family !== 'IPv4' || a.internal) continue;
      if (/^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(a.address)) out.push(a.address);
    }
  }
  return out;
}

/** Ouvre une adresse dans le navigateur par défaut. */
export function openBrowser(url) {
  try {
    const p =
      process.platform === 'win32'
        ? spawn('cmd', ['/c', 'start', '', url], { detached: true, stdio: 'ignore' })
        : spawn(process.platform === 'darwin' ? 'open' : 'xdg-open', [url], { detached: true, stdio: 'ignore' });
    p.on('error', () => {});
    p.unref();
  } catch {
    /* pas de navigateur : l'adresse est affichée dans la console */
  }
}
