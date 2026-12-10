## Tests des règles, des bots et des salons, sans fenêtre :
##   godot --headless --path godot --script res://tests/rules_check.gd
## Code de sortie 0 si tout passe, 1 sinon.
extends SceneTree

const E = preload("res://scripts/host/engine.gd")
const Bot = preload("res://scripts/host/bot.gd")
const Rooms = preload("res://scripts/host/rooms.gd")

var passed := 0
var failed := 0
var _current := ""
var _ok := true


class FakeConn:
	extends RefCounted
	var client = null
	var guest := false
	var open := true
	var inbox: Array = []

	func is_open() -> bool:
		return open

	func send_text(text: String) -> void:
		inbox.append(JSON.parse_string(text))

	func close(_c := 1000, _r := "") -> void:
		open = false

	func last(t: String) -> Dictionary:
		for i in range(inbox.size() - 1, -1, -1):
			if inbox[i] is Dictionary and inbox[i].get("t") == t:
				return inbox[i]
		return {}


func _init() -> void:
	var tests := [
		"t_beats", "t_deal", "t_six_players", "t_throw_in_ranks", "t_failed_defence", "t_limits",
		"t_first_bout_five", "t_transfer", "t_no_transfer", "t_full_games", "t_public_state",
		"t_default_options", "t_neighbours", "t_attackers_from_start", "t_transfer_only_before_cover",
		"t_human_confirms", "t_two_trumps", "t_room_flow", "t_room_rules",
	]
	for t in tests:
		_current = t
		_ok = true
		call(t)
		if _ok:
			passed += 1
			print("ok   ", t)
		else:
			failed += 1
			print("ÉCHEC ", t)
	print("\n%d réussis, %d échoués" % [passed, failed])
	quit(0 if failed == 0 else 1)


func check(cond: bool, what := "") -> void:
	if not cond:
		_ok = false
		printerr("  [%s] attendu : %s" % [_current, what])


func eq(a, b, what := "") -> void:
	check(a == b, "%s (%s == %s)" % [what, str(a), str(b)])


func rng(seed: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = seed
	return r


func keys(g: Dictionary, s: int) -> Array:
	return E.legal_actions(g, s).map(func(a): return str(a.key))


func first_key(g: Dictionary, s: int, prefix: String) -> String:
	for k in keys(g, s):
		if k.begins_with(prefix):
			return k
	return ""


## Paquet imposé : les mains sont données une carte à la fois à partir du voisin du donneur.
func deck_for(hands: Array, rest: Array, dealer: int) -> Array:
	var n := hands.size()
	var out := []
	for k in 6:
		for i in range(1, n + 1):
			out.append(hands[(dealer + i) % n][k])
	out.append_array(rest)
	return out


## Un coup de bot pour la première place qui veut agir ; false si personne ne bouge.
func bot_step(g: Dictionary, r: RandomNumberGenerator, level := "normal") -> bool:
	var order := E.pending_seats(g) + E.throwers(g)
	for s in order:
		var k := Bot.bot_action(g, s, level, r)
		if k != "":
			check(not E.apply_action(g, s, k).is_empty(), "coup du bot accepté : " + k)
			return true
	return false


func play_out(players: int, options: Dictionary, seed: int) -> Dictionary:
	var r := rng(seed)
	var g := E.create_game(players, options, -1, -1, r)
	var guard := 0
	while g.phase == "play":
		guard += 1
		if guard > 5000:
			check(false, "partie trop longue (graine %d)" % seed)
			break
		if not bot_step(g, r):
			check(false, "partie bloquée (graine %d)" % seed)
			break
	return g


# ------------------------------------------------------------------ règles
func t_beats() -> void:
	check(E.beats("7S", "9S", "H"))
	check(not E.beats("9S", "7S", "H"))
	check(E.beats("AS", "6H", "H"))
	check(not E.beats("6H", "AS", "H"))
	check(E.beats("6H", "7H", "H"))
	check(not E.beats("7S", "9D", "H"))


func t_deal() -> void:
	var g := E.create_game(4, {"deck": 36, "twoTrumps": false}, -1, -1, rng(3))
	for h in g.hands:
		eq(h.size(), 6, "6 cartes")
	eq(g.talon.size(), 36 - 24, "talon")
	eq(g.talon[-1], g.trumpCard, "atout sous le talon")
	if g.reveal != null:
		eq(g.attacker, g.reveal.seat, "plus petit atout commence")
		for h in g.hands:
			for c in h:
				if E.suit_of(c) == g.trumpSuit:
					check(E.card_value(c) >= E.card_value(g.reveal.card), "plus petit atout")
	eq(g.defender, (g.attacker + 1) % 4, "défenseur")


func t_six_players() -> void:
	var g := E.create_game(6, {"deck": 36}, 2, -1, rng(5))
	eq(g.talon.size(), 0, "talon vide")
	eq(g.trumpInTalon, false)
	check(g.hands[2].has(g.trumpCard), "atout dans la main du donneur")


func t_throw_in_ranks() -> void:
	var hands := [
		["7S", "7C", "8D", "QS", "KC", "AD"],
		["9S", "10C", "JD", "7H", "AS", "KD"],
		["7D", "8S", "9C", "QD", "KS", "AC"],
	]
	var rest := ["6H", "6S", "6C", "6D", "8H", "9H", "10H", "JH", "QH", "KH", "AH", "8C", "9D", "10S", "JS", "JC", "10D", "QC"]
	var g := E.create_game(3, {"deck": 36, "twoTrumps": false}, 2, -1, rng(1), deck_for(hands, rest, 2))
	eq(g.trumpCard, "6H")
	eq(g.attacker, 1, "7H, plus petit atout")
	eq(g.defender, 2)
	E.apply_action(g, 1, first_key(g, 1, "attack|"))
	var cover := first_key(g, 2, "beat|")
	if cover != "":
		E.apply_action(g, 2, cover)
		var ranks := E.table_ranks(g)
		for k in keys(g, 1):
			if k.begins_with("attack|"):
				check(ranks.has(E.rank_of(k.split("|")[1])), "rajout d'un rang présent")


func t_failed_defence() -> void:
	var g := E.create_game(3, {}, -1, -1, rng(11))
	var a: int = g.attacker
	var d: int = g.defender
	E.apply_action(g, a, first_key(g, a, "attack|"))
	E.apply_action(g, d, "take")
	for guard in 20:
		if g.table.is_empty():
			break
		for s in E.pending_seats(g):
			if keys(g, s).has("pass"):
				E.apply_action(g, s, "pass")
	eq(g.table.size(), 0, "pli fini")
	check(g.hands[d].size() >= 7, "le défenseur a ramassé")
	check(g.attacker != d, "il ne rejoue pas")
	eq(g.attacker, (d + 1) % 3, "son voisin attaque")


func t_limits() -> void:
	for seed in range(1, 120):
		var r := rng(seed)
		var g := E.create_game(4, {}, -1, -1, r)
		var guard := 0
		while g.phase == "play" and guard < 2000:
			guard += 1
			check(g.table.size() <= 6, "6 cartes au plus")
			check(g.table.size() <= g.boutLimit, "limite du pli")
			if not bot_step(g, r):
				check(false, "partie bloquée (graine %d)" % seed)
				break
		if not _ok:
			return


func t_first_bout_five() -> void:
	var g := E.create_game(4, {"firstBoutFive": true}, -1, -1, rng(7))
	eq(g.boutLimit, 5)


func t_transfer() -> void:
	for seed in range(1, 500):
		var g := E.create_game(3, {"transfer": true}, -1, -1, rng(seed))
		var a: int = g.attacker
		var d: int = g.defender
		var lead := ""
		for c in g.hands[a]:
			for x in g.hands[d]:
				if E.rank_of(x) == E.rank_of(c):
					lead = c
		if lead == "":
			continue
		E.apply_action(g, a, "attack|" + lead)
		var t := first_key(g, d, "transfer|")
		check(t != "", "transfert proposé")
		E.apply_action(g, d, t)
		eq(g.attacker, d)
		eq(g.defender, (d + 1) % 3)
		eq(g.table.size(), 2)
		var nd: int = g.defender
		var cover := first_key(g, nd, "beat|")
		if cover != "":
			E.apply_action(g, nd, cover)
			eq(first_key(g, nd, "transfer|"), "", "plus de transfert après avoir couvert")
		return
	check(false, "aucune donne trouvée")


func t_no_transfer() -> void:
	for seed in range(1, 100):
		var g := E.create_game(3, {"transfer": false}, -1, -1, rng(seed))
		var a: int = g.attacker
		E.apply_action(g, a, first_key(g, a, "attack|"))
		eq(first_key(g, g.defender, "transfer|"), "", "pas de transfert")


func t_full_games() -> void:
	var configs := [
		[2, {}], [2, {"deck": 24, "transfer": false}], [3, {}], [4, {}], [4, {"throwIn": "all"}],
		[5, {"deck": 36}], [6, {}], [6, {"deck": 36}], [3, {"transfer": false, "throwIn": "all"}],
		[4, {"firstBoutFive": true, "twoTrumps": false}], [5, {"throwIn": "all", "twoTrumps": true}],
		[2, {"twoTrumps": false}], [4, {"twoTrumps": false, "deck": 36}],
	]
	for cfg in configs:
		var n: int = cfg[0]
		var draws := 0
		for seed in range(1, 41):
			var g := play_out(n, cfg[1], seed * 31 + n)
			eq(g.phase, "over")
			var total: int = g.discard.size() + g.talon.size()
			for h in g.hands:
				total += h.size()
			eq(total, g.options.deck, "conservation des cartes")
			if g.draw:
				draws += 1
			else:
				eq(g.out.count(false), 1, "un seul durak")
			if not _ok:
				return
		check(draws < 40, "pas que des égalités")


func t_public_state() -> void:
	var g := E.create_game(4, {}, -1, -1, rng(2))
	var pub := JSON.stringify(E.public_state(g))
	for h in g.hands:
		for c in h:
			if c != g.trumpCard and not (g.reveal != null and g.reveal.card == c):
				check(not pub.contains("\"%s\"" % c), "carte cachée : " + c)
	check(not pub.contains("\"%s\"" % str(g.hiddenTrump)), "2e atout caché")


func t_default_options() -> void:
	var o := E.normalize_options({}, 4)
	eq(o.deck, 52)
	eq(o.transfer, true)
	eq(o.throwIn, "neighbours")
	eq(o.twoTrumps, true)
	eq(E.normalize_options({"mode": "podkidnoy"}, 4).transfer, false, "ancienne écriture")
	eq(E.normalize_options({"deck": 24.0}, 4).deck, 36, "24 cartes impossible à 4")
	eq(E.normalize_options({"deck": 36.0}, 2).deck, 36, "nombre venu du JSON")


func t_neighbours() -> void:
	var g := E.create_game(5, {}, -1, -1, rng(9))
	var a: int = g.attacker
	E.apply_action(g, a, first_key(g, a, "attack|"))
	var d: int = g.defender
	var th := E.throwers(g)
	th.sort()
	var want := [(d + 4) % 5, (d + 1) % 5]
	want.sort()
	eq(th, want, "les deux voisins rajoutent")


func t_attackers_from_start() -> void:
	var g := E.create_game(5, {}, -1, -1, rng(4))
	var a: int = g.attacker
	var d: int = g.defender
	eq(E.attackers(g), [a, (d + 1) % 5])
	eq(E.public_state(g).attackers, [a, (d + 1) % 5])
	eq(E.throwers(g), [a], "seul l'attaquant principal ouvre")


func t_transfer_only_before_cover() -> void:
	var o := E.normalize_options({"teams": true, "showTransfer": true}, 4)
	check(not o.has("teams") and not o.has("showTransfer"), "anciennes options ignorées")
	var checked := 0
	for seed in range(1, 400):
		if checked >= 5:
			break
		var g := E.create_game(3, {"throwIn": "all"}, -1, -1, rng(seed))
		var a: int = g.attacker
		var d: int = g.defender
		var atk := ""
		for c in g.hands[a]:
			for x in g.hands[d]:
				if x != c and E.rank_of(x) == E.rank_of(c):
					atk = c
		if atk == "":
			continue
		E.apply_action(g, a, "attack|" + atk)
		var acts := E.legal_actions(g, d)
		check(acts.any(func(x): return x.type == "transfer"), "transfert possible")
		var beat := ""
		for x in acts:
			if x.type == "beat":
				beat = x.key
				break
		if beat == "" or g.table.size() != 1:
			continue
		E.apply_action(g, d, beat)
		if g.defender != d or g.table.is_empty():
			continue
		for s in E.throwers(g):
			var k := first_key(g, s, "attack|")
			if k != "":
				E.apply_action(g, s, k)
				break
		if g.defender == d:
			eq(first_key(g, d, "transfer|"), "", "pas de transfert après avoir couvert")
		checked += 1
	check(checked > 0, "au moins une donne vérifiée")


func t_human_confirms() -> void:
	for seed in range(1, 300):
		var g := E.create_game(2, {"transfer": false}, -1, -1, rng(seed))
		var a: int = g.attacker
		var d: int = g.defender
		E.set_confirm_seats(g, [a])
		var lead := ""
		for c in g.hands[a]:
			var coverable: bool = g.hands[d].any(func(x): return E.beats(c, x, g.trumpSuit))
			var alone: bool = g.hands[a].filter(func(x): return E.rank_of(x) == E.rank_of(c)).size() == 1
			if coverable and alone:
				lead = c
				break
		if lead == "":
			continue
		E.apply_action(g, a, "attack|" + lead)
		E.apply_action(g, d, first_key(g, d, "beat|"))
		if E.can_throw(g, a):
			continue
		eq(g.table.size(), 1, "le pli attend")
		eq(E.pending_seats(g), [a], "l'humain doit valider")
		check(keys(g, a).has("pass"), "« J'ai fini » proposé")
		E.apply_action(g, a, "pass")
		eq(g.table.size(), 0, "pli fini")
		eq(g.attacker, d, "le défenseur attaque")
		return
	check(false, "aucune donne trouvée")


func t_two_trumps() -> void:
	var changed := 0
	for seed in range(1, 121):
		var r := rng(seed * 7)
		var g := E.create_game(3, {"twoTrumps": true}, -1, -1, r)
		var hidden = g.hiddenTrump
		check(hidden != null, "carte cachée")
		eq(g.talon[-1], hidden, "au fond du talon")
		eq(g.talon[-2], g.trumpCard, "atout juste au-dessus")
		var guard := 0
		while g.phase == "play" and guard < 5000:
			guard += 1
			if not bot_step(g, r):
				check(false, "partie bloquée")
				break
			if g.events.any(func(e): return e.type == "trump_change"):
				eq(g.trumpSuit, E.suit_of(hidden), "nouvel atout")
				eq(g.talon.size(), 0, "talon vide")
				changed += 1
				break
		if not _ok:
			return
	check(changed > 90, "atout changé dans %d parties" % changed)


# ------------------------------------------------------------------ salons
func _mgr():
	var m = Rooms.new()
	m.bot_delay = 0
	m.pass_delay = 0
	m.new_bout_delay = 0
	m.grace_ms = 0
	return m


func t_room_flow() -> void:
	var m = _mgr()
	var host := FakeConn.new()
	m.on_open(host)
	m.on_message(host, JSON.stringify({"t": "hello", "name": "Lloyd", "clientId": "testeur-hote-0001"}))
	eq(host.last("welcome").get("clientId"), "testeur-hote-0001", "accueil")
	m.on_message(host, JSON.stringify({"t": "create", "name": "Lloyd", "options": {"players": 3}}))
	var st := host.last("state")
	var code := str(st.room.code)
	eq(code.length(), 5, "code de la partie")
	eq(st.room.seats.size(), 3, "3 places")
	check(st.room.youAreHost, "hôte")
	# Un invité venu par Internet rejoint, mais ne peut pas créer chez l'hôte.
	var guest := FakeConn.new()
	guest.guest = true
	m.on_open(guest)
	m.on_message(guest, JSON.stringify({"t": "hello", "name": "Olga", "clientId": "testeur-invite-01"}))
	m.on_message(guest, JSON.stringify({"t": "create", "name": "Olga"}))
	check(str(guest.last("error").get("message", "")).contains("Créer une partie"), "un invité ne crée pas")
	m.on_message(guest, JSON.stringify({"t": "join", "code": code.to_lower(), "name": "Olga"}))
	eq(guest.last("state").room.code, code, "l'invité est dans la partie")
	m.on_message(guest, JSON.stringify({"t": "start"}))
	check(str(guest.last("error").get("message", "")).contains("hôte"), "seul l'hôte lance")
	m.on_message(host, JSON.stringify({"t": "start"}))
	check(host.last("state").game is Dictionary, "partie lancée")
	# Les deux humains s'en vont : le pilote automatique joue pour eux (délai de grâce nul), jusqu'à la fin.
	m.on_close(host)
	m.on_close(guest)
	var room = m.rooms[code]
	var t0 := Time.get_ticks_msec()
	while room.status == "playing" and Time.get_ticks_msec() - t0 < 20000:
		m.poll()
	eq(room.status, "finished", "partie finie par le pilote automatique")
	eq(room.games_played, 1)
	# Retour de l'hôte : il retrouve sa partie, puis l'arrête pour tout le monde.
	var back := FakeConn.new()
	m.on_open(back)
	m.on_message(back, JSON.stringify({"t": "hello", "name": "Lloyd", "clientId": "testeur-hote-0001"}))
	eq(back.last("welcome").get("roomCode"), code, "reconnexion à sa partie")
	eq(m.notify_closed("L'hôte a quitté la partie."), 1, "joueurs prévenus")
	eq(back.last("closed").get("message"), "L'hôte a quitté la partie.")


func t_room_rules() -> void:
	var m = _mgr()
	var host := FakeConn.new()
	m.on_open(host)
	m.on_message(host, JSON.stringify({"t": "hello", "name": "Lloyd", "clientId": "testeur-hote-0002"}))
	m.on_message(host, JSON.stringify({"t": "create", "name": "Lloyd"}))
	m.on_message(host, JSON.stringify({"t": "options", "options": {"players": 6.0, "deck": 36.0, "transfer": false}}))
	var o: Dictionary = host.last("state").room.options
	eq(int(o.players), 6)
	eq(int(o.deck), 36)
	eq(o.transfer, false)
	m.on_message(host, JSON.stringify({"t": "add_bot", "seat": 1.0}))
	eq(host.last("state").room.seats[1].kind, "bot", "bot ajouté")
	m.on_message(host, JSON.stringify({"t": "bot_level", "seat": 1.0, "level": "hard"}))
	eq(host.last("state").room.seats[1].level, "hard")
	m.on_message(host, JSON.stringify({"t": "options", "options": {"players": 2.0}}))
	eq(host.last("state").room.seats.size(), 2, "2 places")
	m.on_message(host, JSON.stringify({"t": "act", "key": "take"}))
	check(host.last("error").has("message"), "pas de coup hors partie")
	m.on_message(host, JSON.stringify({"t": "chat", "text": "Bonjour\nà tous"}))
	eq(host.last("chat").message.text, "Bonjour à tous", "discussion nettoyée")
