class_name DropControllerJoinCard extends PanelContainer

## Drop-in "scan to join" panel: the QR, the room code, and a live status line.
##
## This is the whole join flow in one node. Add it to your scene, hand it a
## room, and players can join:
## [codeblock]
## var card := DropControllerJoinCard.new()
## add_child(card)
## card.show_room(room)
## [/codeblock]
##
## Set [member auto_hide_when_joined] to have the card disappear once the first
## player is connected, which is what most games want on a lobby screen.

## Pixel size of one QR module. The QR is rendered at module resolution and
## scaled with nearest-neighbour filtering, so it stays crisp at any size.
@export var module_px: int = 6

## Error-correction level for the QR. "M" is a good default; raise it only if
## your card is rendered small or over a busy background.
@export_enum("L", "M", "Q", "H") var ec_level: String = "M"

## Hide the whole card once at least one player has joined.
@export var auto_hide_when_joined: bool = false

## Emitted when the card has rendered a room and is ready to be scanned.
signal ready_to_scan(qr_url: String)

var _room: DropControllerRoom
var _qr: TextureRect
var _code_label: Label
var _status: Label
var _url_label: Label

func _init() -> void:
	custom_minimum_size = Vector2(280, 380)
	var margin := MarginContainer.new()
	for side in ["left", "top", "right", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	add_child(margin)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	margin.add_child(col)

	var title := Label.new()
	title.text = "Scan to join"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 20)
	col.add_child(title)

	_qr = TextureRect.new()
	_qr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_qr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	# Nearest-neighbour keeps module edges hard; a smoothed QR scans worse.
	_qr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_qr.custom_minimum_size = Vector2(240, 240)
	_qr.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.add_child(_qr)

	_code_label = Label.new()
	_code_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_code_label.add_theme_font_size_override("font_size", 32)
	col.add_child(_code_label)

	_url_label = Label.new()
	_url_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_url_label.add_theme_font_size_override("font_size", 11)
	_url_label.modulate = Color(1, 1, 1, 0.6)
	_url_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_url_label)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.add_theme_font_size_override("font_size", 13)
	col.add_child(_status)

## Point the card at a room. Renders the QR, shows the code, and tracks
## players joining and leaving in the status line.
func show_room(room: DropControllerRoom) -> void:
	_room = room
	if room == null:
		_status.text = "No room"
		return

	var tex := DropControllerQR.encode_to_texture(room.qr_url, ec_level, module_px)
	if tex == null:
		# encode_to_texture already pushed the reason.
		_status.text = "Could not render QR — join with the code above"
	else:
		_qr.texture = tex
	_code_label.text = room.code
	_url_label.text = room.qr_url
	_update_status()

	room.player_joined.connect(func(_p: Dictionary) -> void: _update_status())
	room.player_left.connect(func(_p: Dictionary, _r: String) -> void: _update_status())
	ready_to_scan.emit(room.qr_url)

func _update_status() -> void:
	if _room == null:
		return
	var n := _room.players.size()
	if n == 0:
		_status.text = "Waiting for players…"
	else:
		var direct := _room.direct_players().size()
		_status.text = "%d player%s connected (%d direct)" % [n, "" if n == 1 else "s", direct]
		if auto_hide_when_joined:
			visible = false
