## Moteur de règles du Durak (rajouts par les voisins ou par tous, transfert, deux atouts).
##
## L'hôte est l'unique arbitre : il calcule les coups légaux de chaque place (legal_actions) et les applique
## (apply_action). Plusieurs places peuvent agir pendant un même pli (rajouts en temps réel) : il n'y a pas
## de « tour » unique.
##
## Cartes : rang + couleur, ex. « 10H », « QS ». Couleurs S (pique), H (cœur), D (carreau), C (trèfle).
## Places numérotées dans le sens des aiguilles d'une montre : le voisin de gauche de la place s est s + 1.
## Une partie est un Dictionary (voir create_game) : tout est envoyé en JSON aux joueurs.
extends RefCounted

const SUITS := ["S", "H", "D", "C"]
const RANKS := ["2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K", "A"]
const SUIT_NAMES := {"S": "pique", "H": "cœur", "D": "carreau", "C": "trèfle"}
const SUIT_SYMBOLS := {"S": "♠", "H": "♥", "D": "♦", "C": "♣"}
const RANK_NAMES := {"J": "Valet", "Q": "Dame", "K": "Roi", "A": "As"}
const HAND_SIZE := 6
const MAX_ATTACK := 6
const NEXT_STARTS := ["left_of_fool", "fool_attacked", "lowest_trump"]

const DEFAULT_OPTIONS := {
	"deck": 52, # 24 | 36 | 52
	"transfer": true, # tant que rien n'est couvert, poser une carte du même rang renvoie l'attaque au joueur suivant
	"throwIn": "neighbours", # "neighbours" (les deux voisins du défenseur) | "all"
	"firstBoutFive": false, # 5 cartes au plus au premier pli de la donne
	"twoTrumps": true, # un 2e atout caché sous le talon remplace le premier quand il est pioché
	"nextStart": "left_of_fool", # "left_of_fool" | "fool_attacked" | "lowest_trump"
}

## Dernière erreur de règle (apply_action renvoie {} et la remplit) : texte à montrer au joueur.
static var last_error := ""


# ------------------------------------------------------------------ cartes
static func rank_of(c: String) -> String:
	return c.substr(0, c.length() - 1)


static func suit_of(c: String) -> String:
	return c.substr(c.length() - 1)


static func rank_value(r: String) -> int:
	return RANKS.find(r)


static func card_value(c: String) -> int:
	return rank_value(rank_of(c))


static func card_name(c: String) -> String:
	var r := rank_of(c)
	return "%s%s" % [RANK_NAMES.get(r, r), SUIT_SYMBOLS[suit_of(c)]]


static func deck_ranks(size: int) -> Array:
	if size == 24:
		return RANKS.slice(7) # 9 … As
	if size == 52:
		return RANKS.duplicate()
	return RANKS.slice(4) # 6 … As


static func build_deck(size: int) -> Array:
	var out := []
	for s in SUITS:
		for r in deck_ranks(size):
			out.append(r + s)
	return out


## `b` couvre-t-elle `a` ?
static func beats(a: String, b: String, trump: String) -> bool:
	var sa := suit_of(a)
	var sb := suit_of(b)
	if sa == sb:
		return card_value(b) > card_value(a)
	return sb == trump and sa != trump


static func sort_hand(hand: Array, trump: String) -> Array:
	var h := hand.duplicate()
	h.sort_custom(func(a, b):
		var ta := 1 if suit_of(a) == trump else 0
		var tb := 1 if suit_of(b) == trump else 0
		if ta != tb:
			return ta < tb
		if suit_of(a) != suit_of(b):
			return SUITS.find(suit_of(a)) < SUITS.find(suit_of(b))
		return card_value(a) < card_value(b))
	return h


static func _shuffle(arr: Array, rng: RandomNumberGenerator) -> Array:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t = arr[i]
		arr[i] = arr[j]
		arr[j] = t
	return arr


# ------------------------------------------------------------------ options
static func _truthy(v) -> bool:
	if v is bool:
		return v
	if v is int or v is float:
		return v != 0
	if v is String:
		return v != "" and v != "false" and v != "0"
	return v != null


static func normalize_options(o: Dictionary = {}, players := 4) -> Dictionary:
	var d := DEFAULT_OPTIONS
	var deck := int(o.get("deck", d.deck)) if (o.get("deck") is int or o.get("deck") is float or (o.get("deck") is String and str(o.get("deck")).is_valid_int())) else int(d.deck)
	if not [24, 36, 52].has(deck):
		deck = d.deck
	var transfer: bool = d.transfer
	if o.has("transfer"):
		transfer = _truthy(o.transfer)
	elif o.has("mode"):
		transfer = str(o.mode) == "perevodnoy"
	var opt := {
		"deck": deck,
		"transfer": transfer,
		"throwIn": "all" if str(o.get("throwIn", "")) == "all" else ("neighbours" if str(o.get("throwIn", "")) == "neighbours" else d.throwIn),
		"firstBoutFive": _truthy(o.get("firstBoutFive", false)),
		"twoTrumps": _truthy(o.twoTrumps) if o.has("twoTrumps") else d.twoTrumps,
		"nextStart": str(o.nextStart) if NEXT_STARTS.has(str(o.get("nextStart", ""))) else d.nextStart,
	}
	# 24 cartes : pas assez pour plus de 3 joueurs (4 × 6 = 24, aucun talon ni atout retourné).
	if opt.deck == 24 and players > 3:
		opt.deck = 36
	if opt.deck == 36 and players > 6:
		opt.deck = 52
	return opt


# ------------------------------------------------------------------ partie
## Crée une partie.
##   players  2 à 6 ;  options ;  dealer  place du donneur (-1 : au hasard) ;
##   fool  perdant de la partie précédente (-1 : première partie) ;  deck  paquet imposé (tests), distribué depuis le début.
static func create_game(players := 4, options: Dictionary = {}, dealer := -1, fool := -1, rng: RandomNumberGenerator = null, deck: Array = []) -> Dictionary:
	if rng == null:
		rng = RandomNumberGenerator.new()
		rng.randomize()
	var n := clampi(players, 2, 6)
	var opts := normalize_options(options, n)
	var cards: Array = deck.duplicate() if not deck.is_empty() else _shuffle(build_deck(opts.deck), rng)
	var dealer_seat := dealer if dealer >= 0 and dealer < n else rng.randi_range(0, n - 1)

	var hands := []
	for i in n:
		hands.append([])
	# Distribution une à une, en commençant par le voisin de gauche du donneur.
	for k in HAND_SIZE:
		for i in range(1, n + 1):
			hands[(dealer_seat + i) % n].append(cards.pop_front())

	var trump_card := ""
	var trump_in_talon := false
	var hidden_trump = null
	if cards.size() > 1 and opts.twoTrumps:
		# Variante à deux atouts (Durak Severny) : une carte cachée tout au fond du talon, l'atout retourné juste
		# au-dessus. Celui qui pioche la carte cachée la montre : sa couleur devient l'atout jusqu'à la fin.
		hidden_trump = cards.pop_front()
		trump_card = cards.pop_front()
		cards.append(trump_card)
		cards.append(hidden_trump)
		trump_in_talon = true
	elif cards.size() > 0:
		# La carte suivante est retournée sous le talon : la dernière à être piochée.
		trump_card = cards.pop_front()
		cards.append(trump_card)
		trump_in_talon = true
	else:
		# Tout est distribué : la dernière carte du donneur, montrée à tous, donne l'atout.
		trump_card = hands[dealer_seat][HAND_SIZE - 1]
		trump_in_talon = false

	var g := {
		"n": n,
		"options": opts,
		"version": 1,
		"phase": "play",
		"dealer": dealer_seat,
		"talon": cards, # talon[0] est le dessus, l'atout retourné est le dernier
		"trumpCard": trump_card,
		"trumpSuit": suit_of(trump_card),
		"trumpInTalon": trump_in_talon,
		"hiddenTrump": hidden_trump, # carte cachée de la variante à deux atouts (secrète tant qu'elle n'est pas piochée)
		"firstTrumpSuit": suit_of(trump_card),
		"mustConfirm": _fill(n, false), # places (humaines) qui valident toujours la fin de leur attaque
		"hands": hands,
		"discard": [],
		"out": _fill(n, false),
		"finishOrder": [],
		"attacker": 0,
		"defender": 1,
		"lead": 0, # attaquant au début du pli (ordre de la pioche)
		"table": [], # [{a, d, by}]
		"taking": false,
		"passed": _fill(n, false),
		"boutLimit": MAX_ATTACK,
		"boutNo": 0,
		"loser": null, # place du durak
		"draw": false,
		"reveal": null, # {seat, card} : plus petit atout montré pour commencer
		"events": [],
		"log": [],
	}

	# Qui attaque en premier ?
	var first := -1
	var want_lowest: bool = fool < 0 or opts.nextStart == "lowest_trump"
	if want_lowest:
		var best = null
		for s in n:
			for c in hands[s]:
				if suit_of(c) == g.trumpSuit and (best == null or card_value(c) < card_value(best.card)):
					best = {"seat": s, "card": c}
		if best != null:
			first = best.seat
			g.reveal = best
		else:
			first = (dealer_seat + 1) % n
	elif opts.nextStart == "fool_attacked":
		first = (fool - 1 + n) % n # son voisin de droite attaque le durak
	else:
		first = (fool + 1) % n # voisin de gauche du durak (le durak a donné)

	g.events.append({"type": "deal", "dealer": dealer_seat, "trump": trump_card})
	_log(g, null, "{p%d} distribue. Atout : %s %s (%s)." % [dealer_seat, SUIT_SYMBOLS[g.trumpSuit], SUIT_NAMES[g.trumpSuit], card_name(trump_card)])
	if hidden_trump != null:
		_log(g, null, "Deux atouts : une carte cachée au fond du talon donnera le nouvel atout quand elle sera piochée.")
	if g.reveal != null:
		_log(g, g.reveal.seat, "{p%d} a le plus petit atout (%s) et commence." % [g.reveal.seat, card_name(g.reveal.card)])
	_start_bout(g, first)
	return g


static func _fill(n: int, v) -> Array:
	var a := []
	a.resize(n)
	a.fill(v)
	return a


static func _log(g: Dictionary, seat, text: String) -> void:
	g.log.append({"seat": seat, "text": text})
	if g.log.size() > 80:
		g.log.pop_front()


# ------------------------------------------------------------------ places
static func is_active(g: Dictionary, s: int) -> bool:
	return not g.out[s]


## Prochaine place active après `s` (dans le sens du jeu), différente de `skip` (-1 : aucune).
static func _next_seat(g: Dictionary, s: int, skip := -1) -> int:
	for i in range(1, g.n + 1):
		var t: int = (s + i) % g.n
		if is_active(g, t) and t != skip:
			return t
	return -1


static func _prev_seat(g: Dictionary, s: int, skip := -1) -> int:
	for i in range(1, g.n + 1):
		var t: int = (s - i + g.n) % g.n
		if is_active(g, t) and t != skip:
			return t
	return -1


## Défenseur attaqué par `s` : le prochain joueur actif.
static func _defender_after(g: Dictionary, s: int) -> int:
	return _next_seat(g, s, s)


static func _cap(g: Dictionary) -> int:
	return 5 if g.options.firstBoutFive and g.boutNo == 1 else MAX_ATTACK


static func _start_bout(g: Dictionary, attacker: int) -> void:
	g.attacker = attacker
	g.lead = attacker
	g.defender = _defender_after(g, attacker)
	g.table = []
	g.taking = false
	g.passed = _fill(g.n, false)
	g.boutNo += 1
	g.boutLimit = mini(_cap(g), g.hands[g.defender].size())


## Les attaquants du pli : l'attaquant principal (voisin de droite du défenseur) et l'autre voisin du
## défenseur, ou tous les autres joueurs avec l'option « tous ». L'attaquant principal d'abord, puis dans le sens du jeu.
static func attackers(g: Dictionary) -> Array:
	if g.phase != "play":
		return []
	var def: int = g.defender
	var list := []
	for s in g.n:
		if s != def and is_active(g, s):
			list.append(s)
	if g.options.throwIn == "neighbours":
		var left := _next_seat(g, def, def)
		var right := _prev_seat(g, def, def)
		list = list.filter(func(s): return s == g.attacker or s == left or s == right)
	list.sort_custom(func(a, b): return (a - g.attacker + g.n) % g.n < (b - g.attacker + g.n) % g.n)
	return list


## Places qui peuvent poser des cartes maintenant : l'attaquant principal ouvre, puis tous les attaquants.
static func throwers(g: Dictionary) -> Array:
	if g.phase != "play":
		return []
	if g.table.is_empty():
		return [g.attacker]
	return attackers(g)


static func unbeaten(g: Dictionary) -> int:
	var k := 0
	for p in g.table:
		if p.d == null:
			k += 1
	return k


static func table_ranks(g: Dictionary) -> Dictionary:
	var out := {}
	for p in g.table:
		out[rank_of(p.a)] = true
		if p.d != null:
			out[rank_of(p.d)] = true
	return out


static func _can_throw_card(g: Dictionary, s: int, c: String) -> bool:
	if g.table.is_empty():
		return s == g.attacker
	return g.table.size() < g.boutLimit and table_ranks(g).has(rank_of(c))


## La place `s` a-t-elle une carte à rajouter ?
static func can_throw(g: Dictionary, s: int) -> bool:
	if not throwers(g).has(s):
		return false
	for c in g.hands[s]:
		if _can_throw_card(g, s, c):
			return true
	return false


## Transfert possible ? Renvoie le nouveau défenseur, ou -1.
static func _transfer_target(g: Dictionary, extra: int) -> int:
	if not g.options.transfer or g.taking or g.table.is_empty():
		return -1
	var r := rank_of(g.table[0].a)
	for p in g.table:
		if p.d != null or rank_of(p.a) != r:
			return -1
	var nd := _defender_after(g, g.defender)
	if nd < 0 or nd == g.defender:
		return -1
	var total: int = g.table.size() + extra
	if total > _cap(g) or total > g.hands[nd].size():
		return -1
	return nd


# ------------------------------------------------------------------ coups légaux
## Coups possibles pour la place `s`. Chaque coup a une clé unique (key) à renvoyer à apply_action.
##   attack|C       poser C (attaque ou rajout)
##   beat|i|C       couvrir la carte d'attaque n° i avec C
##   transfer|C     transférer l'attaque en posant C (même rang, rien n'est encore couvert)
##   take           ramasser
##   pass           ne plus rien rajouter
static func legal_actions(g: Dictionary, s: int) -> Array:
	var acts := []
	if g.phase != "play" or s < 0 or s >= g.n or not is_active(g, s):
		return acts
	var hand: Array = g.hands[s]
	var trump: String = g.trumpSuit

	if s == g.defender and not g.table.is_empty() and not g.taking:
		for i in g.table.size():
			var p: Dictionary = g.table[i]
			if p.d != null:
				continue
			for c in hand:
				if beats(p.a, c, trump):
					acts.append({"key": "beat|%d|%s" % [i, c], "type": "beat", "card": c, "index": i})
		var r := rank_of(g.table[0].a)
		var to := _transfer_target(g, 1)
		if to >= 0:
			for c in hand:
				if rank_of(c) == r:
					acts.append({"key": "transfer|" + c, "type": "transfer", "card": c, "to": to})
		acts.append({"key": "take", "type": "take"})

	if throwers(g).has(s) and not g.passed[s]:
		for c in hand:
			if _can_throw_card(g, s, c):
				acts.append({"key": "attack|" + c, "type": "attack", "card": c})
		if not g.table.is_empty() and (g.taking or unbeaten(g) == 0) and _must_decide(g, s):
			acts.append({"key": "pass", "type": "pass"})
	return acts


## Places qui doivent encore agir pour que le pli avance (pour les bots, l'affichage, les délais).
static func pending_seats(g: Dictionary) -> Array:
	if g.phase != "play":
		return []
	if g.table.is_empty():
		return [g.attacker]
	var out := []
	if not g.taking and unbeaten(g) > 0:
		out.append(g.defender)
	if g.taking or unbeaten(g) == 0:
		for s in throwers(g):
			if not g.passed[s] and _must_decide(g, s):
				out.append(s)
	return out


## Un attaquant doit-il dire « J'ai fini » ? Oui s'il peut encore poser une carte, et toujours pour une place
## qui valide la fin de son attaque (un humain) tant qu'il a des cartes en main.
static func _must_decide(g: Dictionary, s: int) -> bool:
	return can_throw(g, s) or (bool(g.mustConfirm[s]) and g.hands[s].size() > 0)


## Les places qui valident toujours la fin de leur attaque (les humains).
static func set_confirm_seats(g: Dictionary, seats: Array) -> void:
	var m := []
	for s in g.n:
		m.append(seats.has(s))
	g.mustConfirm = m
	g.version += 1
	_settle(g)


# ------------------------------------------------------------------ appliquer un coup
## Applique le coup `key` de la place `s`. Renvoie le coup, ou {} s'il est impossible (last_error dit pourquoi).
static func apply_action(g: Dictionary, s: int, key: String) -> Dictionary:
	if g.phase != "play":
		last_error = "La partie est terminée."
		return {}
	var act := {}
	for a in legal_actions(g, s):
		if a.key == key:
			act = a
			break
	if act.is_empty():
		last_error = "Ce coup n'est pas possible maintenant."
		return {}
	g.events = []
	var hand: Array = g.hands[s]
	match str(act.type):
		"attack":
			hand.erase(act.card)
			g.table.append({"a": act.card, "d": null, "by": s})
			g.passed.fill(false)
			g.events.append({"type": "attack", "seat": s, "card": act.card})
			if g.table.size() == 1:
				_log(g, s, "{p%d} attaque {p%d} : %s." % [s, g.defender, card_name(act.card)])
			else:
				_log(g, s, "{p%d} rajoute %s." % [s, card_name(act.card)])
		"beat":
			hand.erase(act.card)
			g.table[act.index].d = act.card
			g.passed.fill(false)
			g.events.append({"type": "beat", "seat": s, "card": act.card, "index": act.index})
			_log(g, s, "{p%d} couvre %s avec %s." % [s, card_name(g.table[act.index].a), card_name(act.card)])
		"transfer":
			var to: int = act.to
			hand.erase(act.card)
			g.table.append({"a": act.card, "d": null, "by": s})
			g.attacker = s
			g.defender = to
			g.boutLimit = mini(_cap(g), g.hands[to].size())
			g.passed.fill(false)
			g.events.append({"type": "transfer", "seat": s, "card": act.card, "to": to})
			_log(g, s, "{p%d} transfère l'attaque à {p%d} avec %s." % [s, to, card_name(act.card)])
		"take":
			g.taking = true
			g.passed.fill(false)
			g.events.append({"type": "taking", "seat": s})
			_log(g, s, "{p%d} prend." % s)
		"pass":
			g.passed[s] = true
			g.events.append({"type": "pass", "seat": s})
	g.version += 1
	_settle(g)
	last_error = ""
	return act


## Fin du pli si plus personne ne doit agir.
static func _settle(g: Dictionary) -> void:
	if g.phase != "play" or g.table.is_empty():
		return
	if not g.taking and unbeaten(g) > 0:
		return
	if not pending_seats(g).is_empty():
		return
	_end_bout(g)


static func _end_bout(g: Dictionary) -> void:
	var def: int = g.defender
	var cards := []
	for p in g.table:
		cards.append(p.a)
		if p.d != null:
			cards.append(p.d)
	var taken: bool = g.taking
	if taken:
		g.hands[def].append_array(cards)
		g.events.append({"type": "take", "seat": def, "count": cards.size()})
		_log(g, def, "{p%d} ramasse %d carte%s." % [def, cards.size(), "s" if cards.size() > 1 else ""])
	else:
		g.discard.append_array(cards)
		g.events.append({"type": "discard", "count": cards.size(), "seat": def})
		_log(g, def, "{p%d} a tout couvert : %d cartes à la défausse." % [def, cards.size()])
	g.table = []
	g.taking = false

	# Pioche : l'attaquant du pli, puis dans le sens du jeu, le défenseur en dernier.
	var order := []
	for i in g.n:
		var s: int = (g.lead + i) % g.n
		if s != def and is_active(g, s):
			order.append(s)
	if is_active(g, def):
		order.append(def)
	for s in order:
		var k := 0
		while g.hands[s].size() < HAND_SIZE and not g.talon.is_empty():
			var c: String = g.talon.pop_front()
			g.hands[s].append(c)
			k += 1
			if c == g.trumpCard:
				g.trumpInTalon = false
			if g.hiddenTrump != null and c == g.hiddenTrump:
				_reveal_second_trump(g, s, c)
		if g.talon.is_empty():
			g.trumpInTalon = false
		if k > 0:
			g.events.append({"type": "draw", "seat": s, "count": k})

	# Sorties : talon vide et main vide.
	if g.talon.is_empty():
		for s in g.n:
			if not g.out[s] and g.hands[s].is_empty():
				g.out[s] = true
				g.finishOrder.append(s)
				g.events.append({"type": "out", "seat": s})
				_log(g, s, "{p%d} n'a plus de carte : il sort du jeu." % s)

	if _check_over(g):
		return

	# Pli suivant. Défense réussie : le défenseur attaque. Il a pris : son voisin de gauche attaque.
	var nxt := -1
	if not taken and is_active(g, def):
		nxt = def
	else:
		nxt = _next_seat(g, def, def)
	if nxt < 0:
		nxt = _next_seat(g, def)
	_start_bout(g, nxt)


static func _reveal_second_trump(g: Dictionary, s: int, c: String) -> void:
	var same: bool = suit_of(c) == g.trumpSuit
	g.hiddenTrump = null
	g.trumpCard = c
	g.trumpSuit = suit_of(c)
	g.trumpInTalon = false
	g.events.append({"type": "trump_change", "seat": s, "card": c, "same": same})
	var suit := "%s %s" % [SUIT_SYMBOLS[g.trumpSuit], SUIT_NAMES[g.trumpSuit]]
	if same:
		_log(g, s, "{p%d} pioche la carte cachée : %s. L'atout reste %s." % [s, card_name(c), suit])
	else:
		_log(g, s, "{p%d} pioche la carte cachée : %s. Nouvel atout : %s !" % [s, card_name(c), suit])


static func _check_over(g: Dictionary) -> bool:
	var active := []
	for s in g.n:
		if not g.out[s]:
			active.append(s)
	if active.size() > 1:
		return false
	g.phase = "over"
	if active.is_empty():
		g.draw = true
		_log(g, null, "Égalité : les dernières mains se sont vidées ensemble. Personne ne perd.")
	else:
		g.loser = active[0]
		_log(g, active[0], "{p%d} est le durak !" % active[0])
	g.events.append({"type": "over", "loser": g.loser, "draw": g.draw})
	return true


# ------------------------------------------------------------------ vues
## État public (identique pour tous). Les mains et l'ordre du talon n'y sont pas.
static func public_state(g: Dictionary) -> Dictionary:
	var counts := []
	for h in g.hands:
		counts.append(h.size())
	var table := []
	for p in g.table:
		table.append({"a": p.a, "d": p.d, "by": p.by})
	return {
		"version": g.version,
		"phase": g.phase,
		"players": g.n,
		"options": g.options.duplicate(),
		"dealer": g.dealer,
		"attacker": g.attacker,
		"defender": g.defender,
		"lead": g.lead,
		"trump": {
			"card": g.trumpCard,
			"suit": g.trumpSuit,
			"inTalon": g.trumpInTalon,
			"hiddenPending": g.hiddenTrump != null, # un 2e atout attend, caché au fond du talon
			"firstSuit": g.firstTrumpSuit,
		},
		"talonCount": g.talon.size(),
		"discardCount": g.discard.size(),
		"handCounts": counts,
		"out": g.out.duplicate(),
		"finishOrder": g.finishOrder.duplicate(),
		"table": table,
		"taking": g.taking,
		"passed": g.passed.duplicate(),
		"attackers": attackers(g), # l'attaquant principal et l'autre voisin du défenseur
		"throwers": throwers(g),
		"pending": pending_seats(g),
		"limit": g.boutLimit,
		"boutNo": g.boutNo,
		"reveal": g.reveal,
		"loser": g.loser,
		"draw": g.draw,
		"events": g.events.duplicate(true),
		"log": g.log.slice(-40),
	}


## Ce que voit le joueur de la place `s`.
static func private_state(g: Dictionary, s: int) -> Dictionary:
	var acts := []
	for a in legal_actions(g, s):
		var b: Dictionary = a.duplicate()
		b["label"] = action_label(g, a)
		acts.append(b)
	return {"seat": s, "hand": sort_hand(g.hands[s], g.trumpSuit), "actions": acts}


static func action_label(g: Dictionary, a: Dictionary) -> String:
	match str(a.type):
		"attack":
			return ("Attaquer avec %s" if g.table.is_empty() else "Rajouter %s") % card_name(a.card)
		"beat":
			return "Couvrir %s avec %s" % [card_name(g.table[a.index].a), card_name(a.card)]
		"transfer":
			return "Transférer à {p%d} avec %s" % [a.to, card_name(a.card)]
		"take":
			return "Je prends"
		"pass":
			return "J'ai fini de donner" if g.taking else "J'ai fini d'attaquer"
	return str(a.key)
