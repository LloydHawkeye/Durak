/** Petits sons du jeu (Kenney, CC0). Le choix « son coupé » est retenu. */
const FILES = ['place1', 'place2', 'place3', 'draw', 'shuffle', 'take', 'discard', 'turn', 'error', 'win', 'lose'];
const cache = {};
let muted = false;
try {
  muted = localStorage.getItem('durak.muted') === '1';
} catch {
  /* stockage indisponible */
}

for (const f of FILES) {
  const a = new Audio(`assets/sounds/${f}.ogg`);
  a.preload = 'auto';
  cache[f] = a;
}

export function play(name, volume = 0.7) {
  if (muted) return;
  if (name === 'place') name = `place${1 + Math.floor(Math.random() * 3)}`;
  const base = cache[name];
  if (!base) return;
  const a = base.cloneNode();
  a.volume = volume;
  a.play().catch(() => {});
}

export function isMuted() {
  return muted;
}

export function toggleMute() {
  muted = !muted;
  try {
    localStorage.setItem('durak.muted', muted ? '1' : '0');
  } catch {
    /* ignoré */
  }
  return muted;
}
