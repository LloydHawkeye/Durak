## Bots du Durak. Un bot ne voit que sa main, la table, l'atout et le nombre de cartes de chacun : jamais les
## mains des autres ni l'ordre du talon.
##
## bot_action(g, seat, level) renvoie la clé du coup à jouer, ou "" s'il n'a rien à faire pour l'instant
## (il attend que le défenseur couvre, par exemple).
extends RefCounted

const E = preload("res://scripts/host/engine.gd")
const LEVELS := ["easy", "normal", "hard"]


## Coût d'une carte : ce qu'on perd à s'en séparer (les atouts valent plus).
static func cost(g: Dictionary, c: String) -> int:
	return E.card_value(c) + (13 if E.suit_of(c) == g.trumpSuit else 0)


## Meilleure façon de couvrir toutes les cartes non couvertes (glouton), ou null.
static func cover_plan(g: Dictionary, hand: Array):
	var open := []
	for i in g.table.size():
		if g.table[i].d == null:
			open.append({"a": g.table[i].a, "i": i})
	# Les cartes les plus difficiles d'abord : atouts, puis rangs élevés.
	open.sort_custom(func(x, y): return cost(g, x.a) > cost(g, y.a))
	var left := hand.duplicate()
	var plan := []
	for p in open:
		var best := ""
		for c in left:
			if E.beats(p.a, c, g.trumpSuit) and (best == "" or cost(g, c) < cost(g, best)):
				best = c
		if best == "":
			return null
		left.erase(best)
		plan.append({"index": p.i, "card": best})
	return plan


static func _by_type(acts: Array, t: String) -> Array:
	return acts.filter(func(a): return a.type == t)


static func _first_key(acts: Array, t: String) -> String:
	var l := _by_type(acts, t)
	return str(l[0].key) if not l.is_empty() else ""


static func bot_action(g: Dictionary, seat: int, level := "normal", rng: RandomNumberGenerator = null) -> String:
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.randomize()
	var acts := E.legal_actions(g, seat)
	if acts.is_empty():
		return ""
	var hand: Array = g.hands[seat]
	var talon: int = g.talon.size()
	var sloppy := 0.3 if level == "easy" else (0.08 if level == "normal" else 0.0)

	# ---------------------------------------------------------------- défense
	if seat == g.defender and not g.table.is_empty() and not g.taking and E.unbeaten(g) > 0:
		var plan = cover_plan(g, hand)
		var transfers := _by_type(acts, "transfer")
		transfers.sort_custom(func(a, b): return cost(g, a.card) < cost(g, b.card))
		var plan_cost := 1 << 30
		var uses_big_trump := false
		if plan != null:
			plan_cost = 0
			for p in plan:
				plan_cost += cost(g, p.card)
				if E.suit_of(p.card) == g.trumpSuit and E.card_value(p.card) >= 10:
					uses_big_trump = true
		if not transfers.is_empty():
			var t: Dictionary = transfers[0]
			var cheap: bool = E.suit_of(t.card) != g.trumpSuit
			if plan == null or (cheap and (uses_big_trump or plan_cost > cost(g, t.card) + 6)):
				return str(t.key)
		if plan == null:
			return "take"
		# Garder ses gros atouts en début de partie quand l'attaque est faible.
		if level != "easy" and uses_big_trump and talon > 8 and g.table.size() <= 2:
			var weak := true
			for p in g.table:
				if E.suit_of(p.a) == g.trumpSuit or E.card_value(p.a) > 8:
					weak = false
			if weak:
				return "take"
		if level == "easy" and rng.randf() < 0.15:
			return "take"
		var step: Dictionary = plan[0]
		return "beat|%d|%s" % [step.index, step.card]

	# ---------------------------------------------------------------- attaque
	var attacks := _by_type(acts, "attack")
	if g.table.is_empty():
		if attacks.is_empty():
			return ""
		# Entame : la plus petite carte hors atout, de préférence d'un rang qu'on a en double.
		var counts := {}
		for c in hand:
			counts[E.rank_of(c)] = int(counts.get(E.rank_of(c), 0)) + 1
		var score := func(c: String) -> float:
			return cost(g, c) - (2.5 if int(counts[E.rank_of(c)]) > 1 and E.suit_of(c) != g.trumpSuit else 0.0)
		var sorted := attacks.duplicate()
		sorted.sort_custom(func(a, b): return score.call(a.card) < score.call(b.card))
		if sloppy > 0.0 and rng.randf() < sloppy:
			return str(sorted[rng.randi_range(0, sorted.size() - 1)].key)
		return str(sorted[0].key)

	# Rajouts : seulement quand c'est à nous d'agir (tout est couvert ou le défenseur prend), ou pour charger le
	# défenseur pendant qu'il réfléchit.
	if attacks.is_empty():
		return _first_key(acts, "pass")
	var must_decide: bool = E.pending_seats(g).has(seat) and (g.taking or E.unbeaten(g) == 0)
	var endgame := talon == 0
	var good := attacks.filter(func(a):
		var trump: bool = E.suit_of(a.card) == g.trumpSuit
		if endgame:
			return not trump or hand.size() <= 2 or not g.taking
		if g.taking:
			return not trump and E.card_value(a.card) <= 8 # donner ses petites cartes
		return not trump and E.card_value(a.card) <= (9 if level == "hard" else 8))
	good.sort_custom(func(a, b): return cost(g, a.card) < cost(g, b.card))
	if not good.is_empty():
		return str(good[0].key)
	if must_decide:
		return _first_key(acts, "pass")
	return ""
