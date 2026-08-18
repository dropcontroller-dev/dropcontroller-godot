extends Control

## Runnable DropController quickstart.
##
## Press play. It hosts a room, draws the QR, and logs every payload a phone
## sends — including ones the SDK does not recognise, which is the fastest way
## to answer "is it me or is it the SDK?".
##
## Credentials: do NOT paste them below if this file is in source control.
## Prefer either
##   - environment variables:
##       DROPCONTROLLER_APP_ID=app_xxx DROPCONTROLLER_API_KEY=bk_xxx godot .
##   - or a gitignored ConfigFile; see DropController.credentials().
## The exported fields are here only so the example runs from the editor.

@export var app_id: String = ""
@export var api_key: String = ""
@export var controller_template: String = "gamepad"

var room: DropControllerRoom
var _card: DropControllerJoinCard
var _log: RichTextLabel
var _seen_types: Dictionary = {}

func _ready() -> void:
	_build_ui()

	# Checked before hosting: on desktop WebRTCPeerConnection is an interface
	# with no implementation until the webrtc-native GDExtension is installed,
	# and without it every player silently falls back to the server relay.
	if not DropController.webrtc_available():
		_warn("No WebRTC implementation — players will fall back to the relay.")
		_warn("Install: https://github.com/godotengine/webrtc-native/releases")

	# host() is called straight from _ready() on purpose: that is what the
	# README tells you to do, so the example has to prove it works.
	var opts := DropController.credentials()
	if app_id != "":
		opts["app_id"] = app_id
	if api_key != "":
		opts["api_key"] = api_key
	opts["controller_template"] = controller_template

	if not opts.has("app_id") or not opts.has("api_key"):
		_warn("No credentials. Set DROPCONTROLLER_APP_ID and DROPCONTROLLER_API_KEY,")
		_warn("or fill in the app_id / api_key fields on this node in the inspector.")
		return

	_info("Creating room…")
	room = await DropController.host(opts)
	if room == null:
		_warn("host() failed — see the errors above for the specific reason.")
		return
	add_child(room)

	_info("Room %s — %s" % [room.code, room.qr_url])
	_card.show_room(room)

	room.player_joined.connect(_on_player_joined)
	room.player_left.connect(_on_player_left)
	room.transport_changed.connect(_on_transport_changed)
	room.controller_input.connect(_on_controller_input)

func _on_player_joined(player: Dictionary) -> void:
	# `transport` is "relay" for everyone at this moment — the phone has not
	# finished negotiating yet. Watch transport_changed / is_direct() instead
	# of reading anything into this value.
	_info("%s joined (server transport=%s, direct=%s)" % [
		player.name, player.get("transport", "?"), room.is_direct(player.id)])

func _on_player_left(player: Dictionary, reason: String) -> void:
	_info("%s left (%s)" % [player.name, reason])

func _on_transport_changed(player: Dictionary, transport: String) -> void:
	_info("%s transport → %s (data channel open: %s)" % [
		player.name, transport, room.is_direct(player.id)])

## Logs EVERY payload verbatim, then routes the ones we understand. The
## verbatim log is the point: an unrecognised payload shows up here instead of
## being a control that silently does nothing.
func _on_controller_input(player: Dictionary, input: Dictionary) -> void:
	var t := String(input.get("type", "<missing>"))
	if not _seen_types.has(t):
		_seen_types[t] = true
		_info("first %s payload: %s" % [t, JSON.stringify(input)])

	match t:
		"button":
			# Face buttons a/b/x/y — and the stick clicks ls/rs, which fire on
			# every stick grab.
			_input_line("button %s %s" % [input.button, "down" if input.pressed else "up"])
		"stick":
			# stick: "left"/"right"; x/y are floats in [-1, 1], y down-positive.
			_input_line("stick %s (%.2f, %.2f)" % [input.stick, input.x, input.y])
		"dpad":
			# Its own type, NOT a button. "none" carries no `pressed` key, so
			# it must be read with a default.
			_input_line("dpad %s %s" % [input.direction, input.get("pressed", false)])
		"trigger":
			# Both the shoulders (lb/rb) and the triggers (lt/rt). Digital —
			# there is no analog `value`.
			_input_line("trigger %s (%s) %s" % [input.button, input.side, input.pressed])
		"system":
			_input_line("system %s %s" % [input.id, input.pressed])
		"pause":
			_input_line("pause")
		_:
			_warn("UNRECOGNISED payload from %s: %s" % [player.name, JSON.stringify(input)])

# === UI ===

func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var row := HBoxContainer.new()
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	row.add_theme_constant_override("separation", 16)
	add_child(row)

	_card = DropControllerJoinCard.new()
	_card.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_card)

	_log = RichTextLabel.new()
	_log.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_log.scroll_following = true
	_log.bbcode_enabled = true
	row.add_child(_log)

func _info(msg: String) -> void:
	print(msg)
	_log.append_text(msg + "\n")

func _warn(msg: String) -> void:
	push_warning(msg)
	_log.append_text("[color=yellow]" + msg + "[/color]\n")

func _input_line(msg: String) -> void:
	_log.append_text("[color=gray]" + msg + "[/color]\n")
