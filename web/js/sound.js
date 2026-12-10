/** Petits sons du jeu (Kenney, CC0). Le volume (70 % par défaut) et « son coupé » sont retenus. */
const FILES = ['place1', 'place2', 'place3', 'draw', 'shuffle', 'take', 'discard', 'turn', 'error', 'win', 'lose'];
const cache = {};
let muted = false;
let volume = 0.7;
try {
  muted = localStorage.getItem('durak.muted') === '1';
  const v = parseFloat(localStorage.getItem('durak.volume'));
  if (Number.isFinite(v)) volume = Math.min(1, Math.max(0, v));
} catch {
  /* stockage indisponible */
}

for (const f of FILES) {
  const a = new Audio(`assets/sounds/${f}.ogg`);
  a.preload = 'auto';
  cache[f] = a;
}

function save(key, value) {
  try {
    localStorage.setItem(key, value);
  } catch {
    /* ignoré */
  }
}

export function play(name, level = 0.7) {
  if (muted || volume <= 0) return;
  if (name === 'place') name = `place${1 + Math.floor(Math.random() * 3)}`;
  const base = cache[name];
  if (!base) return;
  const a = base.cloneNode();
  a.volume = Math.min(1, level * volume);
  a.play().catch(() => {});
}

export function isMuted() {
  return muted;
}

export function setMuted(on) {
  muted = !!on;
  save('durak.muted', muted ? '1' : '0');
}

export function getVolume() {
  return volume;
}

export function setVolume(v) {
  volume = Math.min(1, Math.max(0, v));
  save('durak.volume', String(volume));
}
