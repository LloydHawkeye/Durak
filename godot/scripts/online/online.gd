## Jeu en ligne par Epic Online Services (autoload « Online »), gratuit et sans serveur à héberger :
##   - connexion anonyme à Epic (un identifiant d'appareil, sans compte ni mot de passe) ;
##   - annonce des parties : un salon EOS par partie hébergée, publique (dans la liste) ou privée (trouvée
##     par son code seulement) ;
##   - messages du jeu entre les joueurs en P2P, par le relais d'Epic quand la connexion directe est impossible.
## L'hôte garde ses parties dans le jeu (host/rooms.gd) : chaque joueur venu par Internet y devient une connexion
## comme une autre (PeerConn). Côté joueur, net.gd passe par client_open / client_send.
## Un paquet EOS fait au plus 1170 octets : les messages (du JSON) sont découpés en morceaux, remis bout à bout
## à l'arrivée (les paquets fiables arrivent dans l'ordre).
## Sans l'extension EOSG ou sans identifiants, state vaut « off » : on peut jouer contre des bots, sans invités.
##
## Arguments utiles (après « -- ») : --eos-cache=nom (dossier de cache EOS à part, pour deux jeux sur un PC).
extends Node

signal changed ## connexion à Epic, hébergement ou annonce modifiés
signal games_listed(games: Array) ## nouvelle liste des parties publiques (voir _to_games)
signal client_connected
signal client_disconnected
signal client_message(text: String)

const Journal = preload("res://scripts/journal.gd")
const BACKEND_PATH := "res://scripts/online/eos_backend.gd"
const CREDS_PATH := "res://scripts/online/eos_credentials.gd"
## Version du jeu en ligne : les parties d'une autre version ne sont pas listées (messages différents).
const VERSION := 1
## Octets de message par paquet : EOS en accepte 1170, l'extension en prend 6, et 1 sert au découpage.
const CHUNK := 1100
const MAX_MESSAGE := 4 * 1024 * 1024
const AD_EVERY_MS := 2500
const CONNECT_TIMEOUT_MS := 25000
## Contrôle de présence : chaque joueur envoie « ping » à l'hôte, qui répond « pong ». Plus aucun message pendant
## SILENCE_MS : la connexion est tenue pour perdue (Epic met bien plus longtemps à signaler une coupure, ou ne la
## signale qu'à l'un des deux). Le joueur se reconnecte ; chez l'hôte, son délai de retour commence.
const PING_EVERY_MS := 2500
const SILENCE_MS := 10000
## Connexion à Epic (une heure) : temps laissé au renouvellement de l'extension, puis entre nos essais.
const RENEW_CHECK_MS := 15000
## Jeu figé (PC en veille, fenêtre bloquée) plus longtemps que ça : ce temps ne compte pas comme un silence de l'autre.
const FRAME_GAP_MS := 1500
## Nom donné à Epic à la connexion (obligatoire) : pas celui du joueur, qui ne passe que par la partie.
const LOGIN_NAME := "Durak"

## off (indisponible) | idle (pas encore connecté) | starting | ready | failed
var state := "off"
var error := ""
var product_user_id := ""
var backend = null
var games: Array = [] ## dernière liste des parties publiques
var listing := false

# ------------------------------------------------------------------ hôte
var host_peer: MultiplayerPeer = null
var _host_mgr = null # serveur de Host relié à la porte P2P (relancé : la porte se ferme)
var host_conns := {} # numéro du pair → PeerConn
var ad_code := "" # code de la partie annoncée ("" : aucune)
var ad_public := false
var ad_lobby = null # salon EOS (HLobby) de l'annonce
var ad_attrs := {}
var _ad_busy := false
var _ad_next := 0
var _ad_fails := 0

# ------------------------------------------------------------------ joueur
var client_peer: MultiplayerPeer = null
var client_host := "" # identifiant Epic de l'hôte
var _client_up := false
var _client_since := 0
var _client_buf := PackedByteArray()
var _client_seen := 0 # dernier message de l'hôte
var _client_ping_at := 0
var _last_frame := 0
var _login_at := 0 # dernière connexion à Epic réussie
var _renew_at := 0 # prochain essai de renouvellement (0 : rien à faire)
var _renewing := false
var _watching := false
var _connect_fails := 0 # connexions P2P à l'hôte ratées de suite
var debug_mute_until := 0 # tests : rien n'est ni lu ni envoyé jusque-là (connexion muette)

var _platform_ok := false
## Pairs P2P fermés, gardés jusqu'à la sortie du jeu : l'extension garde un simple pointeur vers chaque pair jusqu'à
## ses derniers rappels (fermeture des connexions), qui arrivent après. Libéré plus tôt, le jeu planterait.
var _retired: Array = []
var _cache_dir := "user://eosg-cache"
## Identifiant d'appareil à part : un autre Durak est déjà ouvert sur ce PC (ou test à deux jeux). Epic donne le même
## identifiant à tous les jeux d'un PC ; avec le même, un joueur ne pourrait ni trouver ni rejoindre la partie de l'autre.
var own_device := false
var _quitting := false


## Un joueur connecté en P2P, vu par rooms.gd comme une connexion ordinaire.
class PeerConn:
	extends RefCounted
	var client = null # joueur associé (rooms.gd)
	## Venu par Internet : il peut rejoindre la partie de l'hôte, pas en créer chez lui.
	var guest := true
	var peer_id := 0
	var puid := "" # identifiant Epic du joueur
	var seen := 0 # dernier paquet reçu
	var pings := false # ce joueur envoie des « ping » (jeu 1.2.0 ou plus récent) : son silence veut dire qu'il est coupé
	var online: Node
	var open := true
	var buf := PackedByteArray()

	func is_open() -> bool:
		return open

	func send_text(text: String) -> void:
		if open and not online.send_chunks(online.host_peer, peer_id, text):
			# Un message perdu laisserait ce joueur avec un état dépassé : on coupe, il se reconnecte et reçoit tout.
			Journal.add("hôte : envoi impossible à un joueur")
			online.drop_peer_later(peer_id)

	## Ferme un peu plus tard : le dernier message (une erreur, souvent) a le temps de partir, et rooms.gd
	## n'est pas rappelé pendant qu'il traite le message qui a demandé la fermeture.
	func close(_code := 1000, _reason := "") -> void:
		if not open:
			return
		open = false
		online.close_peer_later(peer_id)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--eos-cache="):
			_cache_dir = "user://eosg-cache-" + a.substr(12).validate_filename()
			own_device = true
	if not ClassDB.class_exists("EOSGMultiplayerPeer") or get_node_or_null("/root/HPlatform") == null \
			or get_node_or_null("/root/HAuth") == null or get_node_or_null("/root/HLobbies") == null:
		error = "Cette version du jeu n'a pas le jeu en ligne (extension Epic Online Services absente)."
		return
	if not ResourceLoader.exists(CREDS_PATH):
		error = "Cette version du jeu n'a pas le jeu en ligne (identifiants Epic Online Services absents)."
		return
	backend = load(BACKEND_PATH).new()
	state = "idle"
	# Fermeture de la fenêtre : l'annonce est retirée avant de quitter (voir quit_game).
	get_tree().auto_accept_quit = false


func available() -> bool:
	return state != "off"


func is_ready() -> bool:
	return state == "ready"


func is_hosting() -> bool:
	return host_peer != null


# ------------------------------------------------------------------ connexion à Epic
## Lance la connexion à Epic si besoin (sans attendre).
func start() -> void:
	if state == "idle" or state == "failed":
		_start_async()


## Attend la connexion à Epic, en la lançant si besoin. Renvoie true si on est connecté.
func ensure_ready_async() -> bool:
	start()
	while state == "starting":
		await changed
	return state == "ready"


func _start_async() -> void:
	state = "starting"
	error = ""
	changed.emit()
	if not _platform_ok:
		# EOS refuse une version vide (InvalidParameters).
		var version := str(ProjectSettings.get_setting("application/config/version", ""))
		_platform_ok = await backend.setup_async(version if version != "" else "1.0", ProjectSettings.globalize_path(_cache_dir))
		if not _platform_ok:
			# La plateforme ne se recrée pas : il faudrait relancer le jeu.
			_fail(backend.error)
			return
	var puid: String = await backend.login_async(LOGIN_NAME, own_device)
	own_device = false # une seule fois : les renouvellements gardent ce nouvel identifiant
	if puid == "":
		_fail("Connexion à Epic Online Services impossible : vérifie ta connexion Internet.")
		return
	product_user_id = puid
	state = "ready"
	_login_at = Time.get_ticks_msec()
	if not _watching:
		_watching = true
		backend.watch_login(_on_login_expiring, _on_logged_out, _on_logged_in)
	print("[en ligne] connecté à Epic Online Services")
	Journal.add("connecté à Epic Online Services")
	changed.emit()


## Epic prévient que la connexion va expirer. L'extension la renouvelle ; on vérifie un peu plus tard.
func _on_login_expiring(_data: Dictionary) -> void:
	Journal.add("connexion à Epic bientôt expirée : renouvellement")
	print("[en ligne] connexion à Epic bientôt expirée : renouvellement")
	_renew_at = Time.get_ticks_msec() + RENEW_CHECK_MS


func _on_logged_out() -> void:
	Journal.add("connexion à Epic perdue")
	print("[en ligne] connexion à Epic perdue")
	if _renew_at == 0:
		_renew_at = Time.get_ticks_msec() + 1000


func _on_logged_in() -> void:
	_login_at = Time.get_ticks_msec()
	_renew_at = 0
	Journal.add("connexion à Epic établie ou renouvelée")
	_check_identity.call_deferred()
	var changed_id: bool = backend.current_user() != product_user_id
	print("[en ligne] connexion à Epic établie ou renouvelée, identifiant %s" % ("CHANGÉ" if changed_id else "inchangé"))


## Renouvelle la connexion à Epic jusqu'à ce que ça marche : sans elle, plus aucun message ne passe.
func _renew_async() -> void:
	_renewing = true
	_renew_at = Time.get_ticks_msec() + RENEW_CHECK_MS
	var puid: String = await backend.relogin_async()
	_renewing = false
	if puid == "":
		Journal.add("renouvellement de la connexion à Epic raté : nouvel essai bientôt")
		return
	_renew_at = 0
	_connect_fails = 0
	_check_identity()


## Un autre Durak lancé sur ce PC remplace l'identifiant d'appareil : au renouvellement, Epic nous donne alors un autre
## identifiant, et l'ancien ne vaut plus rien au bout de l'heure. L'hôte rouvre sa porte et son annonce sous le nouveau (les
## joueurs le retrouvent par le code de la partie) ; un joueur se reconnecte à son hôte.
func _check_identity() -> void:
	var puid: String = backend.current_user()
	if puid == "" or puid == product_user_id:
		return
	Journal.add("identifiant Epic changé : reconnexion")
	print("[en ligne] identifiant Epic changé : reconnexion")
	product_user_id = puid
	if host_peer != null:
		var code := ad_code
		host_stop()
		ad_lobby = null # l'annonce de l'ancien identifiant ne peut plus être ni changée ni retirée
		ad_attrs = {}
		if host_start() and code != "":
			advertise(code, ad_public)
	elif client_peer != null:
		_client_lost()


func _fail(why: String) -> void:
	state = "failed"
	error = why.strip_edges()
	printerr("[en ligne] ", error)
	Journal.add("échec en ligne : " + error)
	changed.emit()


# ------------------------------------------------------------------ messages découpés
## Envoie un texte à un pair (1 : l'hôte), en morceaux. Renvoie false si la connexion ne permet pas d'envoyer.
func send_chunks(peer: MultiplayerPeer, target: int, text: String) -> bool:
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return false
	var data := text.to_utf8_buffer()
	peer.set_target_peer(target)
	peer.set_transfer_mode(MultiplayerPeer.TRANSFER_MODE_RELIABLE)
	peer.set_transfer_channel(0)
	var n := data.size()
	var pos := 0
	while true:
		var end := mini(pos + CHUNK, n)
		var pkt := PackedByteArray([1 if end >= n else 0]) # 1 : dernier morceau du message
		pkt.append_array(data.slice(pos, end))
		if peer.put_packet(pkt) != OK:
			return false
		pos = end
		if pos >= n:
			return true
	return true


## Ajoute un morceau reçu ; renvoie le message complet quand c'était le dernier, sinon null.
## `holder` garde les morceaux déjà reçus (PeerConn, ou ce nœud pour le joueur).
static func _join_chunk(holder: Object, pkt: PackedByteArray):
	if pkt.is_empty():
		return null
	var buf: PackedByteArray = holder.get("buf") if holder is PeerConn else holder.get("_client_buf")
	buf.append_array(pkt.slice(1))
	var last := (pkt[0] & 1) == 1
	var text = null
	if last:
		text = buf.get_string_from_utf8()
		buf = PackedByteArray()
	elif buf.size() > MAX_MESSAGE:
		buf = PackedByteArray() # message démesuré : ignoré
	holder.set("buf" if holder is PeerConn else "_client_buf", buf)
	return text


# ------------------------------------------------------------------ hôte
## Ouvre la porte P2P de l'hôte : les joueurs venus par Internet arrivent dans le serveur de Host (rooms.gd).
func host_start() -> bool:
	if host_peer != null:
		return true
	if state != "ready" or not Host.is_running():
		return false
	var p: MultiplayerPeer = backend.new_peer()
	var err = p.call("create_server", backend.SOCKET)
	if err != OK:
		_release_socket() # canal encore tenu par un ancien pair : on le libère et on réessaie une fois
		p = backend.new_peer()
		err = p.call("create_server", backend.SOCKET)
	if err != OK:
		error = "Impossible d'ouvrir la partie aux joueurs en ligne."
		printerr("[en ligne] create_server : ", err)
		return false
	p.peer_connected.connect(_on_host_peer_connected)
	p.peer_disconnected.connect(_on_host_peer_disconnected)
	host_peer = p
	_host_mgr = Host.mgr
	changed.emit()
	return true


func host_stop() -> void:
	advertise_stop()
	if host_peer == null:
		return
	var p := host_peer
	host_peer = null
	for id in host_conns.keys():
		var c: PeerConn = host_conns[id]
		c.open = false
		if Host.mgr != null:
			Host.mgr.on_close(c)
	host_conns.clear()
	_retire(p)
	if not _quitting:
		changed.emit()


func _on_host_peer_connected(id: int) -> void:
	var c := PeerConn.new()
	c.peer_id = id
	c.online = self
	c.seen = Time.get_ticks_msec()
	Journal.add("hôte : un joueur arrive en P2P (%d connecté(s))" % (host_conns.size() + 1))
	c.puid = str(host_peer.call("get_peer_user_id", id))
	# Même joueur revenu avant qu'on ait su sa coupure : l'ancienne connexion est oubliée sans la fermer chez Epic, qui
	# ne connaît qu'une connexion par joueur (la fermer couperait aussi la nouvelle).
	for old_id in host_conns.keys():
		var old: PeerConn = host_conns[old_id]
		if old_id != id and c.puid != "" and old.puid == c.puid:
			host_conns.erase(old_id)
			old.open = false
			Journal.add("hôte : même joueur revenu avant la fin de son ancienne connexion")
			if Host.mgr != null:
				Host.mgr.on_close(old)
	host_conns[id] = c
	if Host.mgr != null:
		Host.mgr.on_open(c)


func _on_host_peer_disconnected(id: int) -> void:
	var c: PeerConn = host_conns.get(id)
	if c == null:
		return
	host_conns.erase(id)
	c.open = false
	Journal.add("hôte : connexion P2P d'un joueur terminée (%d restant(s))" % host_conns.size())
	if Host.mgr != null:
		Host.mgr.on_close(c)


func close_peer_later(id: int) -> void:
	get_tree().create_timer(0.5).timeout.connect(func(): _drop_peer(id))


func drop_peer_later(id: int) -> void:
	_drop_peer.call_deferred(id) # pas pendant l'envoi ou le rappel de l'extension


## Coupe un joueur : il peut revenir (son délai de retour commence, voir room.gd).
func _drop_peer(id: int) -> void:
	var c: PeerConn = host_conns.get(id)
	if c == null:
		return
	_on_host_peer_disconnected(id)
	if host_peer == null or host_peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	for other in host_conns.values():
		if c.puid != "" and other.puid == c.puid:
			return # déjà revenu : fermer l'ancienne connexion couperait la nouvelle
	if bool(host_peer.call("has_peer", id)):
		host_peer.disconnect_peer(id)


func _poll_host() -> void:
	Engine.set_meta("wd", "Online._poll_host")
	host_peer.poll()
	while host_peer != null and host_peer.get_available_packet_count() > 0:
		var from := host_peer.get_packet_peer()
		var pkt := host_peer.get_packet()
		var c: PeerConn = host_conns.get(from)
		if c == null or not c.open:
			continue
		c.seen = Time.get_ticks_msec()
		var text = _join_chunk(c, pkt)
		if text != null and Host.mgr != null:
			if not c.pings and str(text).contains("\"t\":\"ping\""):
				c.pings = true
			Host.mgr.on_message(c, text)
	var now := Time.get_ticks_msec()
	for id in host_conns.keys():
		var c2: PeerConn = host_conns[id]
		if c2.pings and now - c2.seen > SILENCE_MS:
			print("[en ligne] joueur muet depuis %d s : connexion coupée" % (SILENCE_MS / 1000))
			Journal.add("hôte : joueur muet depuis %d s, connexion coupée" % (SILENCE_MS / 1000))
			_drop_peer(id)


# ------------------------------------------------------------------ annonce de la partie
## Annonce la partie `code` hébergée ici : publique (dans la liste des parties) ou privée (trouvée par son
## code seulement). L'annonce suit la partie (joueurs, partie lancée…) et disparaît avec elle.
func advertise(code: String, public: bool) -> void:
	ad_code = code
	ad_public = public
	_ad_next = 0
	changed.emit()


func set_public(public: bool) -> void:
	if ad_public != public:
		ad_public = public
		_ad_next = 0
		changed.emit()


func advertise_stop() -> void:
	ad_code = ""
	_ad_next = 0


## Ce que l'annonce doit dire maintenant ({} : plus rien à annoncer).
func _ad_info() -> Dictionary:
	if ad_code == "" or host_peer == null or Host.mgr == null or state != "ready":
		return {}
	var room = Host.mgr.rooms.get(ad_code)
	if room == null:
		return {}
	var humans := 0
	for st in room.seats:
		if st != null and str(st.get("kind", "")) == "human":
			humans += 1
	var hc = Host.mgr.clients.get(room.host_id)
	return {
		"VER": VERSION,
		"CODE": ad_code,
		"PUB": 1 if ad_public else 0, # nombres, pas de booléens : EOS les rend en nombres
		"HOST": hc.name if hc != null else "",
		"PLAYERS": humans,
		"SEATS": room.seats.size(),
		"STATUS": str(room.status),
		"DECK": int(room.options.get("deck", 52)),
		"TRANSFER": 1 if bool(room.options.get("transfer", true)) else 0,
	}


func _poll_ad() -> void:
	if _ad_busy or Time.get_ticks_msec() < _ad_next:
		return
	if ad_code != "" and (Host.mgr == null or not Host.mgr.rooms.has(ad_code)):
		ad_code = "" # partie finie : plus rien à annoncer
		changed.emit()
	_ad_next = Time.get_ticks_msec() + AD_EVERY_MS
	var want := _ad_info()
	if want.is_empty():
		if ad_lobby != null:
			_ad_busy = true
			var l = ad_lobby
			ad_lobby = null
			ad_attrs = {}
			await backend.destroy_lobby_async(l)
			_ad_busy = false
			changed.emit()
		return
	if ad_lobby == null:
		_ad_busy = true
		var l = await backend.create_lobby_async(want)
		_ad_busy = false
		if l == null:
			error = backend.error
			_ad_next = Time.get_ticks_msec() + 15000 # nouvel essai un peu plus tard
		else:
			ad_lobby = l
			ad_attrs = want
			error = ""
			print("[en ligne] partie %s annoncée (%s)" % [ad_code, "publique" if ad_public else "privée"])
		changed.emit()
	elif want != ad_attrs:
		var diff := {}
		for k in want:
			if ad_attrs.get(k) != want[k]:
				diff[k] = want[k]
		_ad_busy = true
		var ok: bool = await backend.update_lobby_async(ad_lobby, diff)
		_ad_busy = false
		if ok:
			ad_attrs = want
			_ad_fails = 0
		else:
			_ad_next = Time.get_ticks_msec() + 10000
			_ad_fails += 1
			if _ad_fails >= 3:
				# Annonce disparue chez Epic (connexion perdue un moment) : on en refait une.
				Journal.add("annonce perdue : nouvelle annonce")
				_ad_fails = 0
				ad_lobby = null
				ad_attrs = {}


## L'annonce est en ligne (la partie peut être trouvée).
func is_advertised() -> bool:
	return ad_lobby != null and ad_code != "" and str(ad_attrs.get("CODE", "")) == ad_code


# ------------------------------------------------------------------ recherche des parties
## Liste des parties publiques (signal games_listed). Sans effet si une recherche est déjà en cours.
func list_public_async() -> void:
	if listing or state == "off":
		return
	listing = true
	changed.emit()
	if await ensure_ready_async():
		var found = await backend.search_async({"PUB": 1, "VER": VERSION})
		if found != null:
			games = _to_games(found)
		else:
			error = backend.error
	listing = false
	changed.emit()
	games_listed.emit(games)


## Cherche la partie en ligne qui porte ce code. Renvoie la partie (voir _to_games) ou {"error": "…", "retry": …}
## (retry : la chercher encore peut marcher, une partie qui vient d'être créée met quelques secondes à apparaître).
func find_code_async(code: String) -> Dictionary:
	if not await ensure_ready_async():
		return {"error": error if error != "" else "Pas de connexion à Epic Online Services.", "retry": false}
	var found = await backend.search_async({"CODE": code})
	if found == null:
		return {"error": backend.error, "retry": true}
	var other := false
	for g in _to_games(found, true):
		if g["code"] != code:
			continue
		if int(g["version"]) != VERSION:
			other = true
			continue
		return g
	if other:
		return {"error": "Cette partie est hébergée par une autre version du jeu : il faut la même version pour jouer ensemble.", "retry": false}
	return {"error": "Aucune partie en ligne ne porte le code « %s » (ou elle n'est plus hébergée)." % code, "retry": true}


## Annonces → parties : {code, host, players, seats, status, deck, transfer, public, owner, version}. Sans les miennes.
func _to_games(found: Array, any_version := false) -> Array:
	var out := []
	for l in found:
		var a: Dictionary = l["attrs"]
		if str(l["owner"]) == product_user_id or str(a.get("CODE", "")) == "":
			continue
		if not any_version and int(a.get("VER", 0)) != VERSION:
			continue
		out.append({
			"code": str(a.get("CODE", "")),
			"host": str(a.get("HOST", "")),
			"players": int(a.get("PLAYERS", 0)),
			"seats": int(a.get("SEATS", 4)),
			"status": str(a.get("STATUS", "lobby")),
			"deck": int(a.get("DECK", 52)),
			"transfer": int(a.get("TRANSFER", 1)) == 1,
			"public": int(a.get("PUB", 0)) == 1,
			"version": int(a.get("VER", 0)),
			"owner": str(l["owner"]),
		})
	out.sort_custom(func(x, y): return [x["status"] != "lobby", -x["players"], x["host"]] < [y["status"] != "lobby", -y["players"], y["host"]])
	return out


# ------------------------------------------------------------------ joueur
## Se connecte en P2P à l'hôte `host_puid` (résultat : client_connected ou client_disconnected).
func client_open(host_puid: String) -> bool:
	client_close()
	if state != "ready" or host_puid == "" or host_puid == product_user_id:
		return false
	var p: MultiplayerPeer = backend.new_peer()
	var err = p.call("create_client", backend.SOCKET, host_puid)
	if err != OK:
		_release_socket() # canal encore tenu par un ancien pair : on le libère et on réessaie une fois
		p = backend.new_peer()
		err = p.call("create_client", backend.SOCKET, host_puid)
	if err != OK:
		printerr("[en ligne] create_client : ", err)
		return false
	# Numéro de l'objet, pas l'objet : une fonction qui garderait le pair formerait une boucle (jamais libérée).
	p.peer_connected.connect(_on_client_peer_connected.bind(p.get_instance_id()))
	p.peer_disconnected.connect(_on_client_peer_disconnected.bind(p.get_instance_id()))
	client_peer = p
	client_host = host_puid
	_client_up = false
	_client_since = Time.get_ticks_msec()
	_client_buf = PackedByteArray()
	return true


func _on_client_peer_connected(id: int, pid: int) -> void:
	if id == 1 and client_peer != null and client_peer.get_instance_id() == pid and not _client_up:
		_client_up = true
		_client_seen = Time.get_ticks_msec()
		_client_ping_at = 0
		_connect_fails = 0
		client_connected.emit()


func _on_client_peer_disconnected(id: int, pid: int) -> void:
	if id == 1 and client_peer != null and client_peer.get_instance_id() == pid:
		_client_lost_later.call_deferred(pid) # pas pendant le rappel de l'extension, qui utilise encore le pair


func _client_lost_later(pid: int) -> void:
	if client_peer != null and client_peer.get_instance_id() == pid:
		_client_lost()


func client_close() -> void:
	if client_peer == null:
		return
	var p := client_peer
	client_peer = null
	_client_up = false
	_retire(p)


## Ferme un pair P2P et le garde en vie (voir _retired).
## Toujours fermé, quel que soit l'état affiché : l'extension ne libère le canal (SOCKET) qu'à la fermeture d'un pair
## encore actif, et un pair peut se dire « déconnecté » en restant actif (après un renouvellement de la connexion à
## Epic). Non fermé, il garderait le canal : plus aucun pair ne pourrait s'ouvrir (« already been registered »).
## Fermer un pair déjà fermé ne fait rien.
func _retire(p: MultiplayerPeer) -> void:
	if p == null:
		return
	p.close()
	_retired.append(p)


## Referme les anciens pairs : l'un d'eux tient peut-être encore le canal du jeu.
func _release_socket() -> void:
	for r in _retired:
		if is_instance_valid(r):
			r.close()


func client_is_open() -> bool:
	return client_peer != null and _client_up


func client_send(text: String) -> bool:
	if not client_is_open():
		return false
	if Time.get_ticks_msec() < debug_mute_until:
		return true
	if send_chunks(client_peer, 1, text):
		return true
	_client_lost_later.call_deferred(client_peer.get_instance_id()) # message perdu : on se reconnecte
	return false


func _client_lost() -> void:
	if client_peer == null:
		return
	if not _client_up:
		_connect_fails += 1
		if _connect_fails >= 3 and _renew_at == 0 and Time.get_ticks_msec() - _login_at > 60000:
			_renew_at = Time.get_ticks_msec() # la connexion à Epic est peut-être en cause
	Journal.add("P2P avec l'hôte %s" % ("perdu" if _client_up else "impossible"))
	client_close()
	client_disconnected.emit()


func _poll_client() -> void:
	Engine.set_meta("wd", "Online._poll_client : poll")
	client_peer.poll()
	Engine.set_meta("wd", "Online._poll_client : paquets")
	if client_peer == null:
		return
	if client_peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED \
			or (not _client_up and Time.get_ticks_msec() - _client_since > CONNECT_TIMEOUT_MS):
		_client_lost()
		return
	while client_peer != null and client_peer.get_available_packet_count() > 0:
		var pkt := client_peer.get_packet()
		_client_seen = Time.get_ticks_msec()
		var text = _join_chunk(self, pkt)
		if text != null:
			Engine.set_meta("wd", "Online : message de l'hôte (%d octets)" % str(text).length())
			client_message.emit(text)
			Engine.set_meta("wd", "Online._poll_client : paquets")
	if not _client_up or client_peer == null:
		return
	var now := Time.get_ticks_msec()
	if now - _client_seen > SILENCE_MS:
		print("[en ligne] hôte muet depuis %d s : reconnexion" % (SILENCE_MS / 1000))
		Journal.add("hôte muet depuis %d s : reconnexion" % (SILENCE_MS / 1000))
		_client_lost()
	elif now >= _client_ping_at:
		_client_ping_at = now + PING_EVERY_MS
		client_send("{\"t\":\"ping\",\"ts\":%d}" % now)


# ------------------------------------------------------------------ boucle et fermeture
func _process(_delta: float) -> void:
	if backend == null:
		return
	var now := Time.get_ticks_msec()
	if _last_frame > 0 and now - _last_frame > FRAME_GAP_MS:
		# Ce jeu était figé : les messages de l'autre attendent peut-être d'être lus, son silence repart de zéro.
		Journal.add("jeu figé %d ms" % (now - _last_frame))
		_client_seen = now
		for c in host_conns.values():
			c.seen = now
	_last_frame = now
	if now < debug_mute_until:
		return
	if host_peer != null:
		if not Host.is_running() or Host.mgr != _host_mgr:
			host_stop()
		else:
			_poll_host()
	if client_peer != null:
		_poll_client()
	if state == "ready":
		if _renew_at > 0 and now >= _renew_at and not _renewing:
			_renew_async()
		Engine.set_meta("wd", "Online._poll_ad")
		_poll_ad()
	Engine.set_meta("wd", "fin de Online._process")


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		quit_game()


## Quitte le jeu en retirant d'abord l'annonce de la partie (sinon elle resterait un moment dans la liste).
func quit_game(exit_code := 0) -> void:
	if _quitting:
		return
	_quitting = true
	var t_stop := Time.get_ticks_msec()
	# Les joueurs encore connectés sont prévenus (leur jeu revient à l'accueil) avant que tout s'arrête.
	var notified := 0
	if Host.is_running() and Host.mgr != null:
		notified = Host.mgr.notify_closed("L'hôte a fermé le jeu.")
	var t_quit := Time.get_ticks_msec()
	if backend != null and ad_lobby != null:
		var l = ad_lobby
		ad_lobby = null
		ad_code = ""
		var done := [false]
		var destroy := func():
			await backend.destroy_lobby_async(l)
			done[0] = true
		destroy.call()
		var t0 := Time.get_ticks_msec()
		while not done[0] and Time.get_ticks_msec() - t0 < 2000:
			await get_tree().process_frame
	while notified > 0 and Time.get_ticks_msec() - t_quit < 800:
		await get_tree().process_frame # le temps que le message parte
	while Time.get_ticks_msec() - t_stop < 60:
		await get_tree().process_frame # le temps que l'audio arrête ses lectures
	host_stop()
	client_close()
	get_tree().quit(exit_code)


## Sortie du jeu (fenêtre fermée ou get_tree().quit()) : pairs P2P fermés, puis EOS arrêté. Sans cet arrêt,
## le jeu resterait bloqué en quittant.
func _exit_tree() -> void:
	_quitting = true
	if backend != null:
		if _watching:
			_watching = false
			backend.unwatch_login(_on_login_expiring, _on_logged_out, _on_logged_in)
		client_close()
		_retire(host_peer)
		host_peer = null
		if _platform_ok:
			_platform_ok = false
			backend.shutdown()
