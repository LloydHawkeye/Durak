## Une partie (« salon ») : un code à 5 caractères, 2 à 6 places, des bots pour compléter, reconnexion
## transparente et pilote automatique quand un joueur est déconnecté depuis trop longtemps.
##
## Le Durak se joue en temps réel : plusieurs places peuvent agir pendant un pli. Les bots (et le pilote
## automatique) jouent un coup à la fois, avec une pause pour laisser voir chaque carte.
## Les commandes renvoient "" si tout va bien, sinon le message d'erreur à montrer au joueur.
extends RefCounted

const E = preload("res://scripts/host/engine.gd")
const Bot = preload("res://scripts/host/bot.gd")

const BOT_NAMES := ["Ivan", "Olga", "Boris", "Natacha", "Igor", "Svetlana", "Dmitri", "Tatiana", "Sacha", "Ludmila", "Vassili", "Irina"]
const MAX_CHAT := 200
const CHAT_HISTORY := 60
const MIN_SEATS := 2
const MAX_SEATS := 6

var mgr
var code := ""
var host_id := ""
var members: Array = [] # identifiants des joueurs présents dans le salon (assis ou spectateurs)
var seats: Array = [] # null | {kind: "human", clientId, name} | {kind: "bot", name, level}
var options := {}
var status := "lobby" # lobby | playing | finished
var game = null
var chat: Array = []
var disconnected_at := {} # identifiant → instant de la coupure
var idle_since := -1
var fools: Array = [] # nombre de fois durak, par place
var last_fool := -1
var last_dealer := -1
var games_played := 0
## Minuterie (lue par rooms.gd) : instant (ms, -1 : aucune) et fonction à appeler.
var timer_at := -1
var timer_fn := Callable()


func _init(manager, room_code: String, host: String) -> void:
	mgr = manager
	code = room_code
	host_id = host
	seats = [null, null, null, null]
	options = E.normalize_options({}, 4)
	fools = [0, 0, 0, 0]


func client(id: String):
	return mgr.clients.get(id)


func is_connected_id(id: String) -> bool:
	var c = client(id)
	return c != null and c.conn != null


func seat_of(id: String) -> int:
	for i in seats.size():
		var st = seats[i]
		if st != null and st.kind == "human" and st.clientId == id:
			return i
	return -1


## Hôte effectif : si l'hôte est absent, n'importe quel membre connecté peut reprendre la main.
func can_host(id: String) -> bool:
	return id == host_id or (not is_connected_id(host_id) and is_connected_id(id))


func _require_host(c) -> String:
	if not can_host(c.id):
		return "Seule la personne qui a créé la partie (l'hôte) peut faire ça."
	host_id = c.id
	return ""


func _seat_index(v) -> int:
	if v == null or not (v is int or v is float):
		return -1
	var s := int(v)
	return s if s >= 0 and s < seats.size() and float(s) == float(v) else -1


func bot_name() -> String:
	var used := {}
	for st in seats:
		if st != null:
			used[st.name] = true
	for n in BOT_NAMES:
		if not used.has(n):
			return n
	return "Bot %d" % (used.size() + 1)


func name_of(seat: int) -> String:
	if seat >= 0 and seat < seats.size() and seats[seat] != null:
		return str(seats[seat].name)
	return "Place %d" % (seat + 1)


func _new_bot() -> Dictionary:
	return {"kind": "bot", "name": bot_name(), "level": "normal"}


# ---------------------------------------------------------------- membres
func join(c) -> void:
	if not members.has(c.id):
		members.append(c.id)
	c.room_code = code
	disconnected_at.erase(c.id)
	if host_id == "" or not members.has(host_id):
		host_id = c.id
	var seat := seat_of(c.id)
	if seat >= 0:
		seats[seat].name = c.name
	elif status != "playing":
		var free := seats.find(null)
		if free >= 0:
			seats[free] = {"kind": "human", "clientId": c.id, "name": c.name}
	mgr.send(c.conn, {"t": "chat_history", "messages": chat})
	system_chat("%s a rejoint la table." % c.name)
	update()


func reconnected(c) -> void:
	disconnected_at.erase(c.id)
	mgr.send(c.conn, {"t": "chat_history", "messages": chat})
	update()


func disconnected(c) -> void:
	disconnected_at[c.id] = mgr.now()
	update()


func renamed(c) -> void:
	var seat := seat_of(c.id)
	if seat >= 0:
		seats[seat].name = c.name
	update()


func leave(c, notify: bool) -> void:
	var seat := seat_of(c.id)
	if seat >= 0:
		if status != "playing":
			seats[seat] = null
		else:
			seats[seat] = _new_bot()
			system_chat("%s a quitté la partie : %s (bot) prend sa place." % [c.name, seats[seat].name])
	members.erase(c.id)
	disconnected_at.erase(c.id)
	c.room_code = null
	if notify:
		mgr.send(c.conn, {"t": "left"})
	if members.is_empty():
		destroy()
		return
	if host_id == c.id:
		host_id = members[0]
		for id in members:
			if is_connected_id(id):
				host_id = id
				break
	if seat < 0 or status != "playing":
		system_chat("%s a quitté la table." % c.name)
	update()


func destroy() -> void:
	timer_at = -1
	timer_fn = Callable()
	for id in members:
		var c = client(id)
		if c != null and c.room_code == code:
			c.room_code = null
	members.clear()
	mgr.rooms.erase(code)


# ---------------------------------------------------------------- commandes
func handle(c, msg: Dictionary) -> String:
	match str(msg.get("t", "")):
		"sit":
			return sit(c, msg.get("seat"))
		"add_bot":
			return add_bot(c, msg.get("seat"))
		"bot_level":
			return set_bot_level(c, msg.get("seat"), msg.get("level"))
		"clear_seat":
			return clear_seat(c, msg.get("seat"))
		"options":
			return set_options(c, msg.get("options"))
		"start":
			return start(c)
		"to_lobby":
			return to_lobby(c)
		"act":
			return act(c, msg.get("key"))
		"chat":
			say(c, msg.get("text"))
			return ""
	return "Commande inconnue : %s" % str(msg.get("t", ""))


func sit(c, seat_v) -> String:
	var seat := _seat_index(seat_v)
	if seat < 0:
		return "Place invalide."
	var cur := seat_of(c.id)
	if cur == seat:
		return ""
	var target = seats[seat]
	if status != "playing":
		if target != null and target.kind == "human":
			return "Cette place est déjà prise."
		if cur >= 0:
			seats[cur] = null
		seats[seat] = {"kind": "human", "clientId": c.id, "name": c.name}
	else:
		if cur >= 0:
			return "Tu as déjà une place dans cette partie."
		if target == null or target.kind != "bot":
			return "En cours de partie, on ne peut prendre que la place d'un bot."
		seats[seat] = {"kind": "human", "clientId": c.id, "name": c.name}
		system_chat("%s prend la place de %s." % [c.name, target.name])
	update()
	return ""


func add_bot(c, seat_v) -> String:
	var err := _require_host(c)
	if err == "" and status == "playing":
		err = "Impossible pendant une partie."
	if err != "":
		return err
	var seat := _seat_index(seat_v)
	if seat < 0:
		return "Place invalide."
	if seats[seat] != null:
		return "Cette place est déjà prise."
	seats[seat] = _new_bot()
	update()
	return ""


func set_bot_level(c, seat_v, level) -> String:
	var err := _require_host(c)
	if err != "":
		return err
	var seat := _seat_index(seat_v)
	if seat < 0:
		return "Place invalide."
	var st = seats[seat]
	if st == null or st.kind != "bot":
		return "Cette place n'est pas un bot."
	if not Bot.LEVELS.has(str(level)):
		return "Niveau inconnu."
	st.level = str(level)
	update()
	return ""


func clear_seat(c, seat_v) -> String:
	var err := _require_host(c)
	if err == "" and status == "playing":
		err = "Impossible pendant une partie."
	if err != "":
		return err
	var seat := _seat_index(seat_v)
	if seat < 0:
		return "Place invalide."
	var st = seats[seat]
	if st == null:
		return ""
	if st.kind == "human" and st.clientId == c.id:
		return "Utilise « Quitter » pour libérer ta propre place."
	seats[seat] = null
	update()
	return ""


## Change le nombre de places (2 à 6) en gardant les joueurs assis. Renvoie "" ou l'erreur.
func resize(count) -> String:
	var n := clampi(roundi(float(count)) if (count is int or count is float) else 4, MIN_SEATS, MAX_SEATS)
	if n == seats.size():
		return ""
	var humans := seats.filter(func(s): return s != null and s.kind == "human")
	if humans.size() > n:
		return "Il y a %d joueurs assis : impossible de passer à %d places." % [humans.size(), n]
	var kept := seats.slice(0, n)
	# Les humains des places supprimées reprennent une place libre (ou celle d'un bot).
	for h in seats.slice(n):
		if h == null or h.kind != "human":
			continue
		var i := kept.find(null)
		if i < 0:
			for k in kept.size():
				if kept[k].kind == "bot":
					i = k
					break
		kept[i] = h
	while kept.size() < n:
		kept.append(null)
	seats = kept
	fools = []
	fools.resize(n)
	fools.fill(0)
	last_fool = -1
	last_dealer = -1
	return ""


func apply_options(o: Dictionary) -> String:
	if o.has("players"):
		var err := resize(o.players)
		if err != "":
			return err
	var merged := options.duplicate()
	merged.merge(o, true)
	options = E.normalize_options(merged, seats.size())
	return ""


func set_options(c, o) -> String:
	var err := _require_host(c)
	if err == "" and status == "playing":
		err = "Impossible pendant une partie."
	if err != "":
		return err
	err = apply_options(o if o is Dictionary else {})
	update()
	return err


func start(c) -> String:
	var err := _require_host(c)
	if err != "":
		return err
	if status == "playing":
		return "La partie est déjà commencée."
	for s in seats.size():
		if seats[s] == null:
			seats[s] = _new_bot()
	var n := seats.size()
	# Le durak distribue la partie suivante ; à la première, le donneur est tiré au sort.
	var dealer := last_fool if last_fool >= 0 else (last_dealer if last_dealer >= 0 else randi() % n)
	game = E.create_game(n, options, dealer, last_fool)
	last_dealer = dealer
	status = "playing"
	system_chat("Nouvelle partie ! Le durak distribue." if games_played > 0 else "La partie commence ! Bonne chance.")
	update()
	return ""


func to_lobby(c) -> String:
	var err := _require_host(c)
	if err != "":
		return err
	if status == "playing":
		return "La partie n'est pas terminée."
	status = "lobby"
	game = null
	update()
	return ""


func act(c, key) -> String:
	var seat := seat_of(c.id)
	if seat < 0 or game == null:
		return "Tu n'as pas de place dans cette partie."
	if status != "playing":
		return "La partie est terminée."
	if E.apply_action(game, seat, str(key)).is_empty():
		return E.last_error
	game_changed()
	return ""


func say(c, text) -> void:
	var t := ("" if text == null else str(text))
	var clean := ""
	for ch in t:
		clean += " " if ch.unicode_at(0) < 32 or ch.unicode_at(0) == 127 else ch
	clean = clean.strip_edges().substr(0, MAX_CHAT)
	if clean == "":
		return
	var seat := seat_of(c.id)
	_push_chat({"from": c.name, "seat": seat if seat >= 0 else null, "text": clean, "ts": int(Time.get_unix_time_from_system() * 1000)})


func system_chat(text: String) -> void:
	_push_chat({"from": null, "seat": null, "text": text, "ts": int(Time.get_unix_time_from_system() * 1000), "system": true})


func _push_chat(message: Dictionary) -> void:
	chat.append(message)
	if chat.size() > CHAT_HISTORY:
		chat.pop_front()
	for id in members:
		var c = client(id)
		if c != null:
			mgr.send(c.conn, {"t": "chat", "message": message})


# ---------------------------------------------------------------- état et diffusion
func game_changed() -> void:
	var g = game
	if g != null and g.phase == "over" and status == "playing":
		status = "finished"
		games_played += 1
		if g.draw:
			system_chat("Égalité : personne ne perd cette fois.")
		else:
			fools[g.loser] += 1
			last_fool = g.loser
			system_chat("%s est le durak !" % name_of(g.loser))
	update()


func update() -> void:
	if not mgr.rooms.has(code):
		return
	if _sync_confirm():
		game_changed()
		return
	broadcast()
	_schedule()


func _fmt(text: String) -> String:
	var out := text
	for s in seats.size():
		out = out.replace("{p%d}" % s, name_of(s))
	return out


func _public_game() -> Dictionary:
	var pub := E.public_state(game)
	var log := []
	for l in pub.log:
		log.append({"seat": l.seat, "text": _fmt(l.text)})
	pub.log = log
	return pub


func _me_view(seat: int) -> Dictionary:
	var p := E.private_state(game, seat)
	for a in p.actions:
		a.label = _fmt(a.label)
	return p


func room_view(client_id: String, seat: int) -> Dictionary:
	var t: int = mgr.now()
	var views := []
	for i in seats.size():
		var st = seats[i]
		var f: int = fools[i] if i < fools.size() else 0
		if st == null:
			views.append({"kind": "empty", "name": "", "connected": false, "fools": f})
		elif st.kind == "bot":
			views.append({"kind": "bot", "name": st.name, "level": st.level, "connected": true, "fools": f})
		else:
			var connected := is_connected_id(st.clientId)
			var since = disconnected_at.get(st.clientId)
			views.append({
				"kind": "human",
				"name": st.name,
				"connected": connected,
				"isYou": st.clientId == client_id,
				"isHost": st.clientId == host_id,
				"autopilot": not connected and status == "playing" and since != null and t - int(since) >= mgr.grace_ms,
				"fools": f,
			})
	var spect := []
	for id in members:
		if seat_of(id) < 0:
			var c = client(id)
			spect.append(c.name if c != null else "?")
	var o := options.duplicate()
	o["players"] = seats.size()
	return {
		"code": code,
		"status": status,
		"options": o,
		"youAreHost": can_host(client_id),
		"yourSeat": seat if seat >= 0 else null,
		"gamesPlayed": games_played,
		"seats": views,
		"spectators": spect,
	}


func broadcast() -> void:
	var pub = _public_game() if game != null else null
	for id in members:
		var c = client(id)
		if c == null or c.conn == null:
			continue
		var seat := seat_of(id)
		mgr.send(c.conn, {
			"t": "state",
			"room": room_view(id, seat),
			"game": pub,
			"me": _me_view(seat) if game != null and seat >= 0 and seat < game.n else null,
		})


# ---------------------------------------------------------------- bots, délais et pilote automatique
## Instant à partir duquel la place est jouée automatiquement (-1 : humain présent, jamais).
func _auto_at(seat: int, t: int) -> int:
	var st = seats[seat]
	if st == null or st.kind == "bot":
		return t
	if is_connected_id(st.clientId):
		return -1
	return int(disconnected_at.get(st.clientId, t)) + mgr.grace_ms


func _level_of(seat: int) -> String:
	var st = seats[seat]
	return str(st.get("level", "normal")) if st != null and st.kind == "bot" else "hard"


## Les humains valident toujours la fin de leur attaque (« J'ai fini ») : le jeu ne termine jamais un pli à leur
## place, même s'ils n'ont plus rien à rajouter. Un humain déconnecté est joué par le pilote automatique.
func _sync_confirm() -> bool:
	var g = game
	if g == null or g.phase != "play":
		return false
	var humans := []
	for s in g.n:
		if seats[s] != null and seats[s].kind == "human":
			humans.append(s)
	var cur := []
	for s in g.n:
		if g.mustConfirm[s]:
			cur.append(s)
	if humans != cur:
		E.set_confirm_seats(g, humans)
		return g.phase == "over"
	return false


## Prochaine place jouée automatiquement qui veut agir, avec son coup ({} : aucune).
func _next_auto_move(t: int) -> Dictionary:
	var g = game
	var order := []
	for s in E.pending_seats(g):
		order.append(s)
	for s in E.throwers(g):
		if not order.has(s):
			order.append(s)
	for s in order:
		var at := _auto_at(s, t)
		if at < 0 or at > t:
			continue
		var key := Bot.bot_action(g, s, _level_of(s))
		if key != "":
			return {"seat": s, "key": key}
	return {}


func _set_timer(delay_ms: int, fn: Callable) -> void:
	timer_at = mgr.now() + delay_ms
	timer_fn = fn


func _schedule() -> void:
	timer_at = -1
	timer_fn = Callable()
	var g = game
	if g == null or g.phase != "play" or status != "playing":
		return
	var t: int = mgr.now()
	var move := _next_auto_move(t)
	if move.is_empty():
		# Peut-être un joueur déconnecté dont le délai de grâce n'est pas fini.
		var wait := -1
		for s in E.pending_seats(g):
			var at := _auto_at(s, t)
			if at > t and (wait < 0 or at - t < wait):
				wait = at - t
		if wait >= 0:
			_set_timer(wait + 20, update)
		return
	var new_bout: bool = g.table.is_empty() and g.events.any(func(e): return ["discard", "take", "deal"].has(str(e.type)))
	var delay: int = mgr.pass_delay if move.key == "pass" else mgr.bot_delay
	if new_bout:
		delay = maxi(delay, mgr.new_bout_delay)
	var version: int = g.version
	_set_timer(delay, func(): _run_bot(version))


func _run_bot(version: int) -> void:
	var g = game
	if g == null or g.phase != "play" or status != "playing":
		return
	if g.version != version:
		_schedule()
		return
	var move := _next_auto_move(mgr.now())
	if move.is_empty():
		_schedule()
		return
	if E.apply_action(g, move.seat, move.key).is_empty():
		printerr("Erreur du bot : ", E.last_error, " ", move)
		return
	game_changed()
