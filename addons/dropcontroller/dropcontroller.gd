class_name DropController extends RefCounted

## Host SDK entry point. `DropController.host()` creates a new room on the server
## and returns a [DropControllerRoom] node ready to be added to your scene tree.
##
## Example:
## [codeblock]
## extends Node
##
## func _ready() -> void:
##     var room := await DropController.host({
##         "app_id": "app_xxxxxxxxxxxx",
##         "api_key": "bk_xxxxxxxxxxxx",
##         "controller_template": "gamepad",
##     })
##     if room == null:
##         push_error("DropController.host failed")
##         return
##     add_child(room)  # needed for polling
##     print("Room code: ", room.code)
##
##     room.player_joined.connect(func(p: Dictionary):
##         print("%s joined" % p.name))
##
##     room.controller_input.connect(func(p: Dictionary, input: Dictionary):
##         if input.type == "button" and input.pressed:
##             print("%s pressed %s" % [p.name, input.button]))
## [/codeblock]

const _DEFAULT_API_URL := "https://beacon-web-35a.pages.dev"

## Create a new room and open the host signaling WebSocket. Returns a
## [DropControllerRoom] (or null on error — see the editor log for details).
##
## `options` keys:
##   - app_id (required): your `app_xxx` from the dashboard
##   - api_key (required): your `bk_xxx` scoped to that app
##   - controller_template (optional): override the app's default template
##   - transport (optional): "auto" | "local-only" | "relay-only"; default "auto"
##   - api_url (optional): override the API origin (self-host / testing)
static func host(options: Dictionary) -> DropControllerRoom:
	if not options.has("app_id") or not options.has("api_key"):
		push_error("DropController.host: options.app_id and options.api_key are required")
		return null

	var api_url: String = options.get("api_url", _DEFAULT_API_URL)
	var controller_template: String = options.get("controller_template", "")
	var transport: String = options.get("transport", "auto")

	# 1. Allocate a room on the server.
	var create_body := {"appId": options.app_id}
	if controller_template != "":
		create_body["controllerTemplate"] = controller_template

	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Authorization: Bearer " + String(options.api_key),
	])
	var create_res := await _http_json(
		api_url + "/api/rooms",
		HTTPClient.METHOD_POST,
		headers,
		JSON.stringify(create_body)
	)
	if create_res.status != 201:
		push_error("DropController.host: room creation failed (%d): %s" % [create_res.status, create_res.body])
		return null

	var created = JSON.parse_string(create_res.body)
	if not (created is Dictionary):
		push_error("DropController.host: unparseable create response")
		return null

	# 2. Get TURN credentials. Skipped entirely when local-only — no need to
	#    ask the server for credentials we'd only throw away.
	var ice_servers: Array = []
	if transport != "local-only":
		ice_servers = await _fetch_ice_servers(api_url, created.code)

	# 3. Build the Room node. Caller adds it to the scene tree.
	var room := DropControllerRoom.new()
	room.name = "DropControllerRoom"
	room._init_with({
		"api_url": api_url,
		"api_key": options.api_key,
		"code": created.code,
		"qr_url": created.qrUrl,
		"host_ws_url": created.hostWsUrl,
		"controller_template": created.controllerTemplate,
		"ice_servers": ice_servers,
		"transport": transport,
	})
	return room

static func _fetch_ice_servers(api_url: String, code: String) -> Array:
	var res := await _http_json(
		api_url + "/api/rooms/" + code + "/turn-credentials",
		HTTPClient.METHOD_GET,
		PackedStringArray(),
		""
	)
	if res.status != 200:
		# Non-fatal — direct P2P still works without TURN on well-behaved networks.
		return []
	var body = JSON.parse_string(res.body)
	if body is Dictionary and body.has("iceServers"):
		return body.iceServers
	return []

# === HTTP helper ===
# Temporary HTTPRequest node attached to the scene tree for one request
# then freed. Keeps DropController.host() usable as a static entry point without
# requiring the caller to manage Node lifecycle.
static func _http_json(
	url: String,
	method: int,
	headers: PackedStringArray,
	body: String
) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		push_error("DropController: no active SceneTree — call DropController.host from a node-scope context")
		return {"status": 0, "body": ""}
	var req := HTTPRequest.new()
	tree.root.add_child(req)
	var err := req.request(url, headers, method, body)
	if err != OK:
		req.queue_free()
		return {"status": 0, "body": ""}
	var result: Array = await req.request_completed
	req.queue_free()
	# result: [result, response_code, headers, body]
	var response_body_bytes: PackedByteArray = result[3]
	return {
		"status": int(result[1]),
		"body": response_body_bytes.get_string_from_utf8(),
	}
