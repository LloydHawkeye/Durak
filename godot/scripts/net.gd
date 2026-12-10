## Connexion à la partie (autoload « Net »), avec reconnexion automatique :
##   local://        partie hébergée par ce jeu (Host) : messages passés directement, sans réseau ;
##   eos://<id>      partie d'un autre joueur : P2P avec son jeu par Epic Online Services (online.gd).
## Les messages sont les mêmes dans les deux cas (PROTOCOLE.md).
extends Node

signal connected
signal disconnected
signal message_received(msg: Dictionary)

const LOCAL_URL := "local://"
const EOS_SCHEME := "eos://"

var url := ""
var _want := false
var _retry_delay := 0.5
var _retry_timer := 0.0
var _attempt := 0
# partie hébergée ici
var _local = null # Host.LocalConn
var _local_announced := false
# partie en ligne
var _eos := false
var _eos_up := false
var _online_hooked := false
## Code de la partie en ligne : si l'hôte reste injoignable, on le cherche par ce code (son identifiant Epic a pu changer).
var eos_code := ""
var _eos_fails := 0


func connect_to(new_url: String) -> void:
	url = new_url.strip_edges()
	_want = true
	_retry_delay = 0.5
	_retry_timer = 0.0
	_open()


func connect_local() -> void:
	connect_to(LOCAL_URL)


func disconnect_from_server() -> void:
	_want = false
	_attempt += 1
	_retry_timer = 0.0
	_close_current()
	url = ""


## Une connexion est voulue (et se refait toute seule si elle tombe).
func is_active() -> bool:
	return _want


func is_local() -> bool:
	return url == LOCAL_URL


func is_online_guest() -> bool:
	return url.begins_with(EOS_SCHEME)


func is_open() -> bool:
	if _eos:
		return _eos_up and Online.client_is_open()
	return _local != null and _local.open and _local_announced


func send_msg(msg: Dictionary) -> bool:
	if not is_open():
		return false
	var text := JSON.stringify(msg)
	if _eos:
		return Online.client_send(text)
	if Host.mgr == null:
		return false
	Host.mgr.on_message(_local, text)
	return true


## Partie en ligne (eos://…) : identifiant Epic de l'hôte, sinon "".
static func eos_host(u: String) -> String:
	return u.substr(EOS_SCHEME.length()) if u.begins_with(EOS_SCHEME) else ""


func _close_current() -> void:
	if _local != null:
		Host.close_local(_local)
		_local = null
		_local_announced = false
	if _eos:
		_eos_up = false
		Online.client_close()
	_eos = false


func _open() -> void:
	_attempt += 1
	_close_current()
	_eos = url.begins_with(EOS_SCHEME)
	if _eos:
		_open_eos(_attempt)
	elif url == LOCAL_URL:
		_local = Host.open_local()
		_local_announced = false # « connected » au prochain passage de _process
	else:
		_want = false


func _open_eos(attempt: int) -> void:
	if not _online_hooked:
		_online_hooked = true
		Online.client_connected.connect(_on_eos_connected)
		Online.client_disconnected.connect(_on_eos_disconnected)
		Online.client_message.connect(_on_eos_message)
	var ok: bool = await Online.ensure_ready_async()
	if attempt != _attempt or not _want:
		return # autre connexion demandée entre-temps
	if ok and _eos_fails >= 2 and eos_code != "":
		_eos_fails = 0
		var g: Dictionary = await Online.find_code_async(eos_code)
		if attempt != _attempt or not _want:
			return
		if not g.has("error"):
			url = EOS_SCHEME + str(g["owner"])
	if not ok or not Online.client_open(eos_host(url)):
		_eos_fails += 1
		_schedule_retry()


func _on_eos_connected() -> void:
	if not _eos:
		return
	_eos_up = true
	_eos_fails = 0
	_retry_delay = 0.5
	connected.emit()


func _on_eos_disconnected() -> void:
	if not _eos:
		return
	var was_up := _eos_up
	_eos_up = false
	if was_up:
		disconnected.emit()
	else:
		_eos_fails += 1
	_schedule_retry()


func _on_eos_message(text: String) -> void:
	if not _eos:
		return
	var data = JSON.parse_string(text)
	if data is Dictionary:
		message_received.emit(data)


func _schedule_retry() -> void:
	if not _want:
		return
	_retry_timer = _retry_delay
	_retry_delay = minf(_retry_delay * 2.0, 8.0)


func _process(delta: float) -> void:
	Engine.set_meta("wd", "Net._process")
	if _retry_timer > 0.0:
		_retry_timer -= delta
		if _retry_timer <= 0.0 and _want:
			_open()
		return
	if _local == null:
		return # partie en ligne : Online lit les paquets et prévient par ses signaux
	if not _local.open or Host.mgr == null:
		# Hébergement arrêté : plus de partie ici.
		var was := _local_announced
		_local = null
		_local_announced = false
		if was:
			disconnected.emit()
		return
	if not _local_announced:
		_local_announced = true
		connected.emit()
	while _local != null and not _local.inbox.is_empty():
		var data = JSON.parse_string(str(_local.inbox.pop_front()))
		if data is Dictionary:
			message_received.emit(data)
