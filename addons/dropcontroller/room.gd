class_name DropControllerRoom extends Node

## A host-side room that phones connect to. Surface events as signals;
## expose methods for broadcasting, kicking, template switching, and
## game-state updates.
##
## Must be added to the scene tree so `_process` can poll the signaling
## WebSocket and each connected peer's WebRTC connection each frame.

## A phone connected and its WebRTC channel is ready for input.
## [param player] is a Dictionary: { id, name, joinedAt, transport, profile? }.
signal player_joined(player: Dictionary)

## A phone left the room (cleanly, kicked, or past the 60s grace window).
signal player_left(player: Dictionary, reason: String)

## Every input event from any phone. Payload shape is template-specific.
signal controller_input(player: Dictionary, input: Dictionary)

## A phone's effective transport settled or flipped (eg. relay → local once
## ICE completes, or direct-wan → relay on a WiFi change).
##
## Every player starts at `"relay"`: the room genuinely does carry their input
## over the server relay until their WebRTC connection is up, and the phone
## only reports its transport once its ICE candidate pair is nominated. So a
## `"relay"` reading immediately after `player_joined` means "still
## connecting", not "gave up". If no change arrives within a few seconds the
## connection has settled on relay for real — usually a symmetric NAT, or no
## WebRTC implementation in this build (see `DropController.webrtc_available()`).
##
## For a reading that cannot be stale, use `is_direct(player_id)` instead.
signal transport_changed(player: Dictionary, transport: String)

## Host's signaling WS dropped ("disconnected") or came back ("connected").
## Not typically emitted on this side since the server-side grace lives in
## the RoomDO; reserved for future parity with the player SDK.
signal host_connection_changed(state: String)

## 4-char join code (eg. "ABCD").
var code: String

## URL to encode into the QR code — opens /play?c=CODE on the phone.
var qr_url: String

## The template phones are currently rendering.
var controller_template: String

## Snapshot of currently connected players. Keys are player ids.
var players: Dictionary = {}

var _api_url: String
var _api_key: String
var _host_ws_url: String
var _ice_servers: Array
var _transport: String
var _ws: WebSocketPeer
var _ws_opened_once: bool = false
var _peers: Dictionary = {}  # player_id -> DropControllerPeer
var _closed: bool = false

# === Lifecycle ===

func _init_with(params: Dictionary) -> void:
	_api_url = params.api_url
	_api_key = params.api_key
	code = params.code
	qr_url = params.qr_url
	_host_ws_url = params.host_ws_url
	controller_template = params.controller_template
	_ice_servers = params.ice_servers
	_transport = params.transport

	_ws = WebSocketPeer.new()
	var ws_url := _ws_scheme(_host_ws_url) + "?key=" + String(_api_key).uri_encode()
	var err := _ws.connect_to_url(ws_url)
	if err != OK:
		push_error("DropControllerRoom: WebSocket connect failed (%d) for %s" % [err, ws_url])

## The server hands back `hostWsUrl` on the http(s) origin it was configured
## with. Browsers accept that — the WHATWG WebSocket constructor normalises
## http→ws / https→wss internally — but Godot's WebSocketPeer rejects any
## scheme that isn't literally ws:// or wss://, so we normalise it ourselves.
## Anything already ws://-schemed (or unrecognised) is passed through untouched.
static func _ws_scheme(url: String) -> String:
	if url.begins_with("https://"):
		return "wss://" + url.substr(8)
	if url.begins_with("http://"):
		return "ws://" + url.substr(7)
	return url

func _notification(what: int) -> void:
	# Close the room when the game quits or this node is freed, so a
	# force-quit session doesn't leave the room open server-side. Deliberately
	# NOT done on _exit_tree: leaving the tree is reversible (a reparent, a
	# scene swap) and shouldn't invalidate the join code. close() is
	# idempotent, so calling it yourself as well is fine.
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		close()

func _process(_delta: float) -> void:
	if _closed:
		return
	_poll_ws()
	for peer in _peers.values():
		peer.poll()

func _poll_ws() -> void:
	if _ws == null:
		return
	_ws.poll()
	var state := _ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		if not _ws_opened_once:
			_ws_opened_once = true
			_send_ws({"type": "hello"})
		while _ws.get_available_packet_count() > 0:
			var packet := _ws.get_packet()
			var text := packet.get_string_from_utf8()
			var msg = JSON.parse_string(text)
			if msg is Dictionary:
				_handle_server_message(msg)
	elif state == WebSocketPeer.STATE_CLOSED:
		# Signaling WS is gone. v0 tears down; a future revision can
		# mirror the JS SDK's reconnect schedule to ride out host WS blips.
		if _ws_opened_once:
			push_warning("DropControllerRoom: signaling WS closed")
			_closed = true

# === Server message dispatch ===

func _handle_server_message(msg: Dictionary) -> void:
	var t: String = msg.get("type", "")
	match t:
		"room_ready":
			# Snapshot of players present when the host attached. Idempotent —
			# on a future reconnect this would tear down and rebuild peers.
			for p in msg.get("players", []):
				_on_player_join(p)
		"player_joined":
			_on_player_join(msg.player)
		"player_left":
			_on_player_leave(msg.playerId, msg.get("reason", "disconnected"))
		"player_disconnected":
			# Transient — player WS dropped but the server's holding their
			# slot for the grace window. Nothing to do at the SDK level.
			pass
		"player_resumed":
			# Player came back within the grace. Rebuild their peer from
			# scratch — ICE died with the network blip.
			var p: Dictionary = msg.player
			if _peers.has(p.id):
				_peers[p.id].close()
				_peers.erase(p.id)
			_on_player_join(p)
		"player_renamed":
			if players.has(msg.playerId):
				players[msg.playerId].name = msg.name
		"transport_changed":
			if players.has(msg.playerId):
				players[msg.playerId].transport = msg.transport
				transport_changed.emit(players[msg.playerId], msg.transport)
		"offer", "answer", "ice", "relay-data":
			var from_id: String = msg.get("from", "")
			if _peers.has(from_id):
				_peers[from_id].handle_signal(msg)
		"ping":
			_send_ws({"type": "pong"})
		"error":
			push_warning("DropControllerRoom: server error: %s" % msg.get("message", ""))

func _on_player_join(player: Dictionary) -> void:
	players[player.id] = player
	var peer := DropControllerPeer.new({
		"role": "host",
		"remote_id": player.id,
		"ice_servers": _ice_servers,
	})
	peer.signal_out.connect(func(out: Dictionary) -> void:
		# Peer emits { type, sdp/candidate/payload }; we wrap it in the
		# host-to-server envelope that adds the `to` player id.
		var env := out.duplicate()
		env["to"] = player.id
		_send_ws(env))
	peer.message_received.connect(func(message: Dictionary) -> void:
		if message.get("type", "") == "input":
			controller_input.emit(players.get(player.id, player), message.get("payload", {}))
	)
	_peers[player.id] = peer
	peer.create_offer()
	player_joined.emit(player)

func _on_player_leave(player_id: String, reason: String) -> void:
	var p = players.get(player_id, null)
	if _peers.has(player_id):
		_peers[player_id].close()
		_peers.erase(player_id)
	players.erase(player_id)
	if p != null:
		player_left.emit(p, reason)

func _send_ws(msg: Dictionary) -> void:
	if _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(msg))

# === Public API ===

## True when this player's WebRTC data channel is open — i.e. their input is
## travelling peer-to-peer rather than through the server relay.
##
## Prefer this over reading `player.transport`. The `transport` string is what
## the [i]server[/i] believes, reported by the phone after its ICE settles, and
## it starts at `"relay"` for every player; `is_direct()` is local ground truth
## from this process's own SCTP stack and cannot be stale.
func is_direct(player_id: String) -> bool:
	if not _peers.has(player_id):
		return false
	return _peers[player_id].channel_open()

## Ids of every player currently on a direct peer-to-peer channel.
func direct_players() -> Array:
	var out := []
	for pid in _peers:
		if _peers[pid].channel_open():
			out.append(pid)
	return out


## Send a JSON payload to every connected phone over its data channel.
func broadcast(payload: Variant) -> void:
	for peer in _peers.values():
		peer.send({"type": "host_message", "payload": payload})

## Send a payload to a single phone. Silently no-ops if the player isn't connected.
func send_to(player_id: String, payload: Variant) -> void:
	if _peers.has(player_id):
		_peers[player_id].send({"type": "host_message", "payload": payload})

## Swap the active controller template mid-session. Every phone re-renders.
func set_template(template_id: String) -> void:
	_send_ws({"type": "set_template", "templateId": template_id})
	controller_template = template_id

## Broadcast partial game state (eg. `{"paused": true}`). Phones merge the
## update into a running record, so sending just one field doesn't wipe
## others. The gamepad template mirrors `paused` in its pause button.
func set_game_state(state: Dictionary) -> void:
	for peer in _peers.values():
		peer.send({"type": "gamestate", "state": state})

## Remove a phone from the room. Fires `player_left` with reason "kicked".
func kick(player_id: String) -> void:
	_send_ws({"type": "kick", "playerId": player_id})

## End the session. Invalidates the room code and closes every connection.
## Idempotent.
func close() -> void:
	if _closed:
		return
	_closed = true
	# close() now also runs from _notification (quit / free), which can reach a
	# room that never got as far as _init_with, so don't assume a socket.
	if _ws != null:
		_send_ws({"type": "close"})
		_ws.close(1000, "closed by host")
	for peer in _peers.values():
		peer.close()
	_peers.clear()
	players.clear()
