## Connexion WebSocket au serveur du Durak (autoload « Net »), avec reconnexion automatique.
extends Node

signal connected
signal disconnected
signal message_received(msg: Dictionary)

var url := ""
var socket := WebSocketPeer.new()
var _state := WebSocketPeer.STATE_CLOSED
var _want := false
var _retry_delay := 0.5
var _retry_timer := 0.0


func connect_to(new_url: String) -> void:
	url = new_url.strip_edges()
	_want = true
	_retry_delay = 0.5
	_open()


func disconnect_from_server() -> void:
	_want = false
	socket.close()


func is_open() -> bool:
	return socket.get_ready_state() == WebSocketPeer.STATE_OPEN


func send_msg(msg: Dictionary) -> bool:
	if not is_open():
		return false
	socket.send_text(JSON.stringify(msg))
	return true


func _open() -> void:
	if socket.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		socket.close()
	socket = WebSocketPeer.new()
	socket.inbound_buffer_size = 1 << 20
	socket.outbound_buffer_size = 1 << 16
	_state = WebSocketPeer.STATE_CLOSED
	if socket.connect_to_url(url) != OK:
		_schedule_retry()


func _schedule_retry() -> void:
	if not _want:
		return
	_retry_timer = _retry_delay
	_retry_delay = minf(_retry_delay * 2.0, 8.0)


func _process(delta: float) -> void:
	if _retry_timer > 0.0:
		_retry_timer -= delta
		if _retry_timer <= 0.0 and _want:
			_open()
		return
	socket.poll()
	var st := socket.get_ready_state()
	if st != _state:
		var prev := _state
		_state = st
		if st == WebSocketPeer.STATE_OPEN:
			_retry_delay = 0.5
			connected.emit()
		elif st == WebSocketPeer.STATE_CLOSED:
			if prev == WebSocketPeer.STATE_OPEN:
				disconnected.emit()
			_schedule_retry()
	if st == WebSocketPeer.STATE_OPEN:
		while socket.get_available_packet_count() > 0:
			var data = JSON.parse_string(socket.get_packet().get_string_from_utf8())
			if data is Dictionary:
				message_received.emit(data)
