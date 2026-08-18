class_name DropControllerPeer extends RefCounted

## WebRTC peer for a single phone. Handles SDP/ICE negotiation and the
## data channel on which inputs actually travel.
##
## The wrapper emits `signal_out` when it needs the owning Room to forward
## a signaling message through the WebSocket; Room handles the envelope
## (adding the `to` player id) before sending.

## Signaling message the Room should forward through the signaling WS.
## Shape: { type: "offer"|"answer"|"ice"|"relay-data", ... }
signal signal_out(envelope: Dictionary)

## A DataMessage just arrived over the data channel (or the relay path).
## Shape mirrors packages/sdk-js/src/protocol.ts DataMessage:
##   { type: "input", payload: ... }
##   { type: "answer", questionId, value }
signal message_received(message: Dictionary)

var _pc: WebRTCPeerConnection
var _dc: WebRTCDataChannel
var _role: String  # "host" in this v0 — Godot is host-side only
var _remote_id: String

func _init(opts: Dictionary) -> void:
	_role = opts.get("role", "host")
	_remote_id = opts.remote_id
	_pc = WebRTCPeerConnection.new()
	_pc.initialize({"iceServers": opts.get("ice_servers", [])})
	_pc.session_description_created.connect(_on_sdp)
	_pc.ice_candidate_created.connect(_on_ice)
	_pc.data_channel_received.connect(_on_dc_received)
	# Host is the offerer and owns the data channel. This MUST be an in-band
	# (DCEP-negotiated) channel: the phone never calls createDataChannel, it
	# only listens on `ondatachannel`, and that event never fires for a
	# pre-negotiated channel. A `negotiated: true` channel here opens locally
	# as soon as SCTP is up — so it *looks* healthy — while the phone never
	# sees a channel at all and every byte silently falls back to the relay.
	# Label + options match packages/sdk-js/src/peer.ts.
	if _role == "host":
		_dc = _pc.create_data_channel("beacon", {"ordered": true})
		if _dc == null:
			push_error("DropControllerPeer: create_data_channel failed — is the WebRTC extension installed? See DropController.webrtc_available()")

## Kick off SDP negotiation from the host side.
func create_offer() -> void:
	_pc.create_offer()

## Must be called each frame by the owning Room's `_process`.
func poll() -> void:
	_pc.poll()
	if _dc != null:
		_dc.poll()
		while _dc.get_available_packet_count() > 0:
			var bytes := _dc.get_packet()
			_dispatch_bytes(bytes)

## Send a DataMessage to this peer. Uses the data channel when it's open,
## falls back to the relay path (base64-wrapped JSON) during the handshake
## window so host code can send messages without waiting for DC open.
func send(message: Dictionary) -> void:
	var bytes := JSON.stringify(message).to_utf8_buffer()
	if _dc != null and _dc.get_ready_state() == WebRTCDataChannel.STATE_OPEN:
		_dc.put_packet(bytes)
	else:
		signal_out.emit({
			"type": "relay-data",
			"payload": Marshalls.raw_to_base64(bytes),
		})

## Feed an inbound signaling message from the Room.
## Message shape mirrors ServerToHost in packages/sdk-js/src/protocol.ts.
func handle_signal(msg: Dictionary) -> void:
	match msg.get("type", ""):
		"offer":
			_pc.set_remote_description("offer", msg.sdp)
			# Answer is created asynchronously once the remote description is set.
			_pc.create_answer()
		"answer":
			_pc.set_remote_description("answer", msg.sdp)
		"ice":
			var c: Dictionary = msg.candidate
			_pc.add_ice_candidate(
				c.get("sdpMid", ""),
				int(c.get("sdpMLineIndex", 0)),
				String(c.get("candidate", ""))
			)
		"relay-data":
			var bytes := Marshalls.base64_to_raw(msg.payload)
			_dispatch_bytes(bytes)

## True when the WebRTC data channel to this phone is actually open, i.e.
## traffic is flowing peer-to-peer rather than through the server relay.
## This is local ground truth from the SCTP stack — unlike the server's
## `transport` string it can never be stale.
func channel_open() -> bool:
	return _dc != null and _dc.get_ready_state() == WebRTCDataChannel.STATE_OPEN

func close() -> void:
	if _dc != null:
		_dc.close()
	if _pc != null:
		_pc.close()

# === Internals ===

func _dispatch_bytes(bytes: PackedByteArray) -> void:
	var text := bytes.get_string_from_utf8()
	var parsed = JSON.parse_string(text)
	if parsed is Dictionary:
		message_received.emit(parsed)

func _on_sdp(type: String, sdp: String) -> void:
	# Godot fires session_description_created with the local SDP after
	# create_offer / create_answer. We set it as the local description
	# and forward the SDP upstream so the server can route it to the phone.
	_pc.set_local_description(type, sdp)
	signal_out.emit({"type": type, "sdp": sdp})

func _on_ice(media: String, index: int, candidate_name: String) -> void:
	signal_out.emit({
		"type": "ice",
		"candidate": {
			"sdpMid": media,
			"sdpMLineIndex": index,
			"candidate": candidate_name,
		},
	})

func _on_dc_received(channel: WebRTCDataChannel) -> void:
	# Player side receives the DC via this callback; Host creates it up
	# front so this branch shouldn't fire in v0 — defensive for future
	# symmetric peer roles.
	_dc = channel
