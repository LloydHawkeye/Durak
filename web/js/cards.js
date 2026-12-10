/** Cartes : notation « rang + couleur » (ex. 10H, QS), images dans assets/cards/. */
export const SUIT_SYMBOLS = { S: '♠', H: '♥', D: '♦', C: '♣' };
export const SUIT_NAMES = { S: 'pique', H: 'cœur', D: 'carreau', C: 'trèfle' };
const RANK_NAMES = { J: 'Valet', Q: 'Dame', K: 'Roi', A: 'As' };

export const rankOf = (c) => c.slice(0, -1);
export const suitOf = (c) => c.slice(-1);
export const isRed = (s) => s === 'H' || s === 'D';

export function cardName(c) {
  const r = rankOf(c);
  return `${RANK_NAMES[r] ?? r}${SUIT_SYMBOLS[suitOf(c)]}`;
}

export function cardUrl(c) {
  return `assets/cards/${c ?? 'back'}.png`;
}

/** Crée l'élément d'une carte (face visible, ou dos si `c` est null). */
export function cardEl(c, extra = '') {
  const el = document.createElement('div');
  el.className = `card ${extra}`.trim();
  el.style.backgroundImage = `url(${cardUrl(c)})`;
  if (c) {
    el.dataset.card = c;
    el.title = cardName(c);
  }
  return el;
}

/** Précharge toutes les images (évite le clignotement à la première apparition). */
export function preloadCards() {
  const ranks = ['2', '3', '4', '5', '6', '7', '8', '9', '10', 'J', 'Q', 'K', 'A'];
  for (const s of 'SHDC') for (const r of ranks) new Image().src = cardUrl(r + s);
  new Image().src = cardUrl(null);
}
