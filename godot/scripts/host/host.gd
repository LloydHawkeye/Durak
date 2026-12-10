## Hébergement d'une partie par le jeu lui-même (autoload « Host ») : parties et bots en GDScript (rooms.gd,
## room.gd, engine.gd, bot.gd). Le joueur de ce jeu y est relié directement (LocalConn, sans réseau) ; les autres
## joueurs arrivent par Epic Online Services, en P2P (online/online.gd).
##
## Arguments utiles (après « -- ») : --bot-delay=1000 --grace-ms=30000 (réglages, tests).
extends Node

signal changed ## hébergement démarré ou arrêté

const Rooms = preload("res://scripts/host/rooms.gd")

var mgr = null
var _settings := {}


## Connexion du joueur de ce jeu à sa propre partie : les messages de l'hôte attendent dans `inbox`, lus par net.gd.
class LocalConn:
	extends RefCounted
	var client = null # joueur associé (rooms.gd)
	var guest := false # le joueur de ce jeu peut créer une partie
	var open := true
	var inbox: Array = []

	func is_open() -> bool:
		return open

	func send_text(text: String) -> void:
		if open:
			inbox.append(text)

	func close(_code := 1000, _reason := "") -> void:
		open = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--bot-delay="):
			var d := int(a.substr(12))
			_settings["bot_delay"] = d
			_settings["pass_delay"] = mini(d, 600)
			_settings["new_bout_delay"] = maxi(d, 400)
		elif a.begins_with("--grace-ms="):
			_settings["grace_ms"] = int(a.substr(11))


func is_running() -> bool:
	return mgr != null


## Démarre l'hébergement (sans effet s'il tourne déjà).
func start() -> void:
	if mgr != null:
		return
	mgr = Rooms.new()
	for k in _settings:
		mgr.set(k, _settings[k])
	changed.emit()


## Nouvelle connexion du joueur de ce jeu à l'hôte (démarré si besoin).
func open_local() -> LocalConn:
	start()
	var c := LocalConn.new()
	mgr.on_open(c)
	return c


func close_local(c: LocalConn) -> void:
	if c == null:
		return
	c.open = false
	if mgr != null:
		mgr.on_close(c)


## Joueurs venus par Internet encore connectés (sans le joueur de ce jeu).
func guests_connected(my_client_id: String) -> int:
	return mgr.connected_count(my_client_id) if mgr != null else 0


func stop() -> void:
	if mgr == null:
		return
	mgr.close()
	mgr = null
	changed.emit()


func _process(_delta: float) -> void:
	if mgr != null:
		mgr.poll()


func _exit_tree() -> void:
	if mgr != null:
		mgr.close()
		mgr = null
