/**
 * Bots du Durak. Un bot ne voit que sa main, la table, l'atout et le nombre de
 * cartes de chacun : jamais les mains des autres ni l'ordre du talon.
 *
 * `botAction(g, seat, level)` renvoie la clé du coup à jouer, ou null s'il n'a rien
 * à faire pour l'instant (il attend que le défenseur couvre, par exemple).
 */
import { legalActions, beats, cardValue, rankOf, suitOf, unbeaten, pendingSeats } from './engine.js';

export const BOT_LEVELS = ['easy', 'normal', 'hard'];

/** Coût d'une carte : ce qu'on perd à s'en séparer (les atouts valent plus). */
function cost(g, c) {
  return cardValue(c) + (suitOf(c) === g.trumpSuit ? 13 : 0);
}

/** Meilleure façon de couvrir toutes les cartes non couvertes (glouton), ou null. */
export function coverPlan(g, hand) {
  const open = g.table.map((p, i) => ({ ...p, i })).filter((p) => !p.d);
  // Les cartes les plus difficiles d'abord : atouts, puis rangs élevés.
  open.sort((x, y) => cost(g, y.a) - cost(g, x.a));
  const left = hand.slice();
  const plan = [];
  for (const p of open) {
    let best = null;
    for (const c of left) if (beats(p.a, c, g.trumpSuit) && (best === null || cost(g, c) < cost(g, best))) best = c;
    if (!best) return null;
    left.splice(left.indexOf(best), 1);
    plan.push({ index: p.i, card: best });
  }
  return plan;
}

export function botAction(g, seat, level = 'normal', rng = Math.random) {
  const acts = legalActions(g, seat);
  if (!acts.length) return null;
  const byType = (t) => acts.filter((a) => a.type === t);
  const hand = g.hands[seat];
  const talon = g.talon.length;
  const sloppy = level === 'easy' ? 0.3 : level === 'normal' ? 0.08 : 0;

  // Échange du 6 d'atout : toujours bon à prendre.
  const swap = byType('swap_trump')[0];
  if (swap) return swap.key;

  // ---------------------------------------------------------------- défense
  if (seat === g.defender && g.table.length > 0 && !g.taking && unbeaten(g) > 0) {
    const show = byType('show')[0];
    if (show) return show.key; // ne coûte rien
    const plan = coverPlan(g, hand);
    const transfers = byType('transfer').sort((a, b) => cost(g, a.card) - cost(g, b.card));
    const planCost = plan ? plan.reduce((s, p) => s + cost(g, p.card), 0) : Infinity;
    const usesBigTrump = plan?.some((p) => suitOf(p.card) === g.trumpSuit && cardValue(p.card) >= 10);
    if (transfers.length) {
      const t = transfers[0];
      const cheap = suitOf(t.card) !== g.trumpSuit;
      if (!plan || (cheap && (usesBigTrump || planCost > cost(g, t.card) + 6))) return t.key;
    }
    if (!plan) return 'take';
    // Garder ses gros atouts en début de partie quand l'attaque est faible.
    if (level !== 'easy' && usesBigTrump && talon > 8 && g.table.length <= 2) {
      const weak = g.table.every((p) => suitOf(p.a) !== g.trumpSuit && cardValue(p.a) <= 8);
      if (weak) return 'take';
    }
    if (level === 'easy' && rng() < 0.15) return 'take';
    const step = plan[0];
    return `beat|${step.index}|${step.card}`;
  }

  // ---------------------------------------------------------------- attaque
  const attacks = byType('attack');
  if (g.table.length === 0) {
    if (!attacks.length) return null;
    // Entame : la plus petite carte hors atout, de préférence d'un rang qu'on a en double.
    const counts = {};
    for (const c of hand) counts[rankOf(c)] = (counts[rankOf(c)] || 0) + 1;
    const score = (c) => cost(g, c) - (counts[rankOf(c)] > 1 && suitOf(c) !== g.trumpSuit ? 2.5 : 0);
    const sorted = attacks.slice().sort((a, b) => score(a.card) - score(b.card));
    if (sloppy && rng() < sloppy) return sorted[Math.floor(rng() * sorted.length)].key;
    return sorted[0].key;
  }

  // Rajouts : seulement quand c'est à nous d'agir (tout est couvert ou le défenseur prend),
  // ou pour charger le défenseur pendant qu'il réfléchit.
  if (!attacks.length) return byType('pass')[0]?.key ?? null;
  const pending = pendingSeats(g);
  const mustDecide = pending.includes(seat) && (g.taking || unbeaten(g) === 0);
  const endgame = talon === 0;
  const good = attacks
    .filter((a) => {
      const trump = suitOf(a.card) === g.trumpSuit;
      if (endgame) return !trump || hand.length <= 2 || g.taking === false;
      if (g.taking) return !trump && cardValue(a.card) <= 8; // donner ses petites cartes
      return !trump && cardValue(a.card) <= (level === 'hard' ? 9 : 8);
    })
    .sort((a, b) => cost(g, a.card) - cost(g, b.card));
  if (good.length) return good[0].key;
  if (mustDecide) return byType('pass')[0]?.key ?? null;
  return null;
}
