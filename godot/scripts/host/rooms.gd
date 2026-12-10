## Gestion des parties quand le jeu héberge : connexions, codes de partie, reconnexion, nettoyage.
## Les connexions (host.gd pour le joueur de ce jeu, online/online.gd pour les joueurs venus par Epic) appellent
## on_open / on_message / on_close ; poll() fait tourner les minuteries (bots, pilote automatique).
## Une connexion a : client (le joueur associé), is_open(), send_text(texte), close().
extends RefCounted

const E = preload("res://scripts/host/engine.gd")
const Room = preload("res://scripts/host/room.gd")

const CODE_CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const CODE_LEN := 5
const MAX_NAME := 16
const CLEANUP_EVERY_MS := 60000


## Un joueur, reconnu par son identifiant même s'il change de connexion.
class Client:
	extends RefCounted
	var id := ""
	var name := "Joueur"
	var conn = null # connexion ouverte, null si déconnecté
	var room_code = null
	var last_seen := 0


var rooms := {}
var clients := {}
var bot_delay := 1000 # pause avant qu'un bot pose une carte
var pass_delay := 600 # pause avant qu'un bot passe
var new_bout_delay := 1400 # pause après la fin d'un pli (on voit les cartes partir)
var grace_ms := 30000 # délai pour revenir avant que le pilote automatique joue à la place d'un joueur déconnecté
var room_ttl_ms := 30 * 60 * 1000

var _next_cleanup := 0
var _id_re := RegEx.new()
var _bad_chars := RegEx.new()
var _spaces := RegEx.new()


func _init() -> void:
	_id_re.compile("^[A-Za-z0-9_-]{8,64}$")
	_bad_chars.compile("[\\x{00}-\\x{1f}\\x{7f}<>]")
	_spaces.compile("\\s+")
	_next_cleanup = now() + CLEANUP_EVERY_MS


func now() -> int:
	return Time.get_ticks_msec()


func clean_name(n) -> String:
	if n == null:
		return ""
	var s := _bad_chars.sub(str(n), "", true)
	s = _spaces.sub(s, " ", true).strip_edges()
	return s.substr(0, MAX_NAME)


func send(conn, msg: Dictionary) -> void:
	if conn != null and conn.is_open():
		conn.send_text(JSON.stringify(msg, "", false))


## L'hébergement s'arrête : prévient les joueurs encore connectés (message en français, traduit par leur jeu), qui
## reviennent à l'accueil sans essayer de se reconnecter. Renvoie le nombre de joueurs prévenus.
func notify_closed(message: String) -> int:
	var n := 0
	for c in clients.values():
		if c.conn != null and c.conn.is_open():
			send(c.conn, {"t": "closed", "message": message})
			n += 1
	return n


## Joueurs connectés en ce moment, sauf `except_id` (en général, le joueur de ce jeu).
func connected_count(except_id := "") -> int:
	var n := 0
	for c in clients.values():
		if c.id != except_id and c.conn != null and c.conn.is_open():
			n += 1
	return n


# ------------------------------------------------------------------ connexions
func on_open(_conn) -> void:
	pass


func on_message(conn, text: String) -> void:
	var msg = JSON.parse_string(text)
	if not (msg is Dictionary):
		send(conn, {"t": "error", "message": "Message illisible."})
		return
	var err := handle(conn, msg)
	if err != "":
		send(conn, {"t": "error", "message": err})


func on_close(conn) -> void:
	var c = conn.client
	if c == null or c.conn != conn:
		return
	c.conn = null
	c.last_seen = now()
	var room = _room_of(c)
	if room != null:
		room.disconnected(c)


func _room_of(c):
	if c == null or c.room_code == null:
		return null
	return rooms.get(c.room_code)


## Traite un message ; renvoie le message d'erreur à afficher au joueur ("" si tout va bien).
func handle(conn, msg: Dictionary) -> String:
	var t = msg.get("t")
	if not (t is String):
		return ""
	if t == "hello":
		hello(conn, msg)
		return ""
	if t == "ping":
		send(conn, {"t": "pong", "ts": msg.get("ts")})
		return ""
	var c = conn.client
	if c == null:
		return "Connexion non initialisée (hello manquant)."
	var room = _room_of(c)
	match t:
		"create":
			# Joueur venu par Internet (online.gd) : il rejoint les parties de l'hôte, il n'en crée pas chez lui.
			if conn.get("guest") == true:
				return "Pour créer ta propre partie, retourne à l'accueil et choisis « Créer une partie »."
			create_room(c, msg)
			return ""
		"join":
			return join_room(c, msg)
		"leave":
			if room != null:
				room.leave(c, true)
			else:
				send(c.conn, {"t": "left"})
			return ""
		"rename":
			var n := clean_name(msg.get("name"))
			if n == "":
				return "Nom invalide."
			c.name = n
			if room != null:
				room.renamed(c)
			return ""
	if room == null:
		return "Tu n'es dans aucune partie."
	return room.handle(c, msg)


func hello(conn, msg: Dictionary) -> void:
	var cid = msg.get("clientId")
	var id: String = cid if cid is String and _id_re.search(cid) != null else _uuid()
	var c = clients.get(id)
	if c == null:
		c = Client.new()
		c.id = id
		c.last_seen = now()
		clients[id] = c
	if c.conn != null and c.conn != conn:
		send(c.conn, {"t": "error", "message": "Cette session a été ouverte ailleurs."})
		c.conn.close(4000, "replaced")
	if conn.client != null and conn.client != c and conn.client.conn == conn:
		conn.client.conn = null
	c.conn = conn
	c.last_seen = now()
	conn.client = c
	var n := clean_name(msg.get("name"))
	if n != "":
		c.name = n
	var room = _room_of(c)
	if c.room_code != null and room == null:
		c.room_code = null
	send(conn, {"t": "welcome", "clientId": id, "name": c.name, "roomCode": c.room_code})
	if room != null:
		room.reconnected(c)


# ------------------------------------------------------------------ parties
func new_code() -> String:
	while true:
		var code := ""
		for k in CODE_LEN:
			code += CODE_CHARS[randi() % CODE_CHARS.length()]
		if not rooms.has(code):
			return code
	return ""


func create_room(c, msg: Dictionary):
	var n := clean_name(msg.get("name"))
	if n != "":
		c.name = n
	leave_current(c)
	var room = Room.new(self, new_code(), c.id)
	if msg.get("options") is Dictionary:
		room.apply_options(msg["options"])
	rooms[room.code] = room
	room.join(c)
	return room


func join_room(c, msg: Dictionary) -> String:
	var raw = msg.get("code")
	var up := ("" if raw == null else str(raw)).to_upper()
	var code := ""
	for ch in up:
		if (ch >= "A" and ch <= "Z") or (ch >= "0" and ch <= "9"):
			code += ch
	var room = rooms.get(code)
	if room == null:
		return "Aucune partie ne porte le code « %s »." % (code if code != "" else "?")
	var n := clean_name(msg.get("name"))
	if n != "":
		c.name = n
	if c.room_code != null and c.room_code != code:
		leave_current(c)
	room.join(c)
	return ""


func leave_current(c) -> void:
	var r = _room_of(c)
	if r != null:
		r.leave(c, false)
	c.room_code = null


# ------------------------------------------------------------------ minuteries et nettoyage
## À appeler à chaque image : déclenche les coups des bots et le pilote automatique.
func poll() -> void:
	var t := now()
	for room in rooms.values():
		if room.timer_at >= 0 and t >= room.timer_at:
			room.timer_at = -1
			var fn: Callable = room.timer_fn
			room.timer_fn = Callable()
			if fn.is_valid():
				fn.call()
	if t >= _next_cleanup:
		_next_cleanup = t + CLEANUP_EVERY_MS
		cleanup()


func cleanup() -> void:
	var t := now()
	for room in rooms.values():
		var anyone := false
		for id in room.members:
			var c = clients.get(id)
			if c != null and c.conn != null:
				anyone = true
				break
		if anyone:
			room.idle_since = -1
		elif room.idle_since < 0:
			room.idle_since = t
		elif t - room.idle_since > room_ttl_ms:
			room.destroy()
	for id in clients.keys():
		var c = clients[id]
		if c.conn == null and c.room_code == null and t - c.last_seen > 2 * 3600 * 1000:
			clients.erase(id)


func close() -> void:
	for room in rooms.values():
		room.destroy()
	rooms.clear()
	for c in clients.values():
		c.conn = null
	clients.clear()


func _uuid() -> String:
	var b := Crypto.new().generate_random_bytes(16)
	b[6] = (b[6] & 0x0F) | 0x40
	b[8] = (b[8] & 0x3F) | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20, 12)]
