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

const _DEFAULT_API_URL := "https://usedropcontroller.dev"

## Environment variables read as a fallback for `app_id` / `api_key`, so
## credentials need not be committed to source control. See `credentials()`.
const ENV_APP_ID := "DROPCONTROLLER_APP_ID"
const ENV_API_KEY := "DROPCONTROLLER_API_KEY"

## Environment variable read as a fallback for `host_token`. Set this on a
## machine you control (an arcade cabinet, a kiosk) to keep even the token out
## of the build.
const ENV_HOST_TOKEN := "DROPCONTROLLER_HOST_TOKEN"

## Default path for a gitignored credentials file. Godot resolves `user://` to
## a per-user application data directory, so nothing here can be committed.
const CREDENTIALS_PATH := "user://dropcontroller.cfg"

# Upper bound on frames we'll wait for a deferred add_child to land. The insert
# happens on the very next idle flush in practice; this only exists so a broken
# tree surfaces as an error instead of an infinite await.
const _ADD_CHILD_MAX_FRAMES := 120

## True when this build can actually open a WebRTC peer connection.
##
## [b]`WebRTCPeerConnection` is an interface only.[/b] Godot ships the class in
## core but no desktop implementation: without the
## [url=https://github.com/godotengine/webrtc-native]webrtc-native[/url]
## GDExtension installed, every peer fails to negotiate and all traffic falls
## back to the server relay. Web exports need nothing — the browser is the
## implementation.
##
## Check this at startup and tell your player, rather than letting the first
## phone to join discover it:
## [codeblock]
## if not DropController.webrtc_available():
##     push_error("Install the webrtc-native GDExtension into addons/")
## [/codeblock]
static func webrtc_available() -> bool:
	if OS.has_feature("web"):
		return true
	return ClassDB.class_exists("WebRTCLibPeerConnection")

## Create a new room and open the host signaling WebSocket. Returns a
## [DropControllerRoom] (or null on error — see the editor log for details).
##
## `options` keys:
##   - app_id (required): your `app_xxx` from the dashboard
##   - host_token: a short-lived `ht_xxx` from your own server. Prefer this in
##     anything you distribute — see "Shipping a build" in the README.
##   - api_key: your `bk_xxx`. Convenient for local development and for hosts
##     you control, but it never expires, so shipping it in a build hands the
##     key to anyone who has the binary.
##   - controller_template (optional): override the app's default template
##   - transport (optional): "auto" | "local-only" | "relay-only"; default "auto"
##   - api_url (optional): override the API origin (self-host / testing)
static func host(options: Dictionary) -> DropControllerRoom:
	# Credentials may come from the options dict or, so they need not be
	# committed to source control, from the environment. See `credentials()`.
	var app_id := String(options.get("app_id", OS.get_environment(ENV_APP_ID)))
	# A short-lived host token is the credential you can safely ship — see
	# `host_token` in the docs above. It is presented exactly like an api_key,
	# so everything downstream is identical; only where it came from differs.
	var host_token := String(options.get("host_token", OS.get_environment(ENV_HOST_TOKEN)))
	var api_key := String(options.get("api_key", OS.get_environment(ENV_API_KEY)))
	var credential := host_token if host_token != "" else api_key

	if app_id == "" or credential == "":
		push_error(
			"DropController.host: app_id plus either host_token or api_key are required — "
			+ "pass them in options, or set the %s / %s / %s environment variables"
			% [ENV_APP_ID, ENV_HOST_TOKEN, ENV_API_KEY]
		)
		return null

	var api_url: String = options.get("api_url", _DEFAULT_API_URL)
	var controller_template: String = options.get("controller_template", "")
	var transport: String = options.get("transport", "auto")

	# Warn once, up front, rather than letting the first phone to join be the
	# thing that discovers there is no WebRTC implementation in this build.
	if transport != "relay-only" and not webrtc_available():
		push_warning(
			"DropController: no WebRTC implementation in this build — every player will "
			+ "fall back to the server relay. Install the webrtc-native GDExtension: "
			+ "https://github.com/godotengine/webrtc-native/releases"
		)

	# 1. Allocate a room on the server.
	var create_body := {"appId": app_id}
	if controller_template != "":
		create_body["controllerTemplate"] = controller_template

	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Authorization: Bearer " + credential,
	])
	var create_res := await _http_json(
		api_url + "/api/rooms",
		HTTPClient.METHOD_POST,
		headers,
		JSON.stringify(create_body)
	)
	if create_res.error != "":
		push_error("DropController.host: could not create room [%s] — %s" % [create_res.error, create_res.message])
		return null
	if create_res.status != 201:
		var hint := ""
		if create_res.status == 401 or create_res.status == 403:
			hint = " (check your api_key is valid and scoped to this app_id)"
		elif create_res.status == 404:
			hint = " (check your app_id and api_url)"
		push_error("DropController.host: room creation failed (HTTP %d)%s: %s" % [create_res.status, hint, create_res.body])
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
		"api_key": credential,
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

## Load `app_id` / `api_key` from outside your source tree, so a public repo
## or a shipped binary need not carry them inline.
##
## Resolution order: the `DROPCONTROLLER_APP_ID` / `DROPCONTROLLER_API_KEY`
## environment variables first, then a
## `ConfigFile` at [param path] shaped like:
## [codeblock lang=text]
## [dropcontroller]
## app_id="app_xxxxxxxxxxxx"
## api_key="bk_xxxxxxxxxxxx"
## [/codeblock]
##
## Returns a Dictionary suitable for splatting into `host()`; keys are absent
## when nothing supplied them, and `host()` reports the missing one.
##
## [b]This does not make an api_key safe to ship.[/b] The Godot SDK is the
## host, so the key must be present wherever the host runs — see the security
## note in the README before distributing a build.
static func credentials(path: String = CREDENTIALS_PATH) -> Dictionary:
	var out := {}
	var env_app := OS.get_environment(ENV_APP_ID)
	var env_token := OS.get_environment(ENV_HOST_TOKEN)
	var env_key := OS.get_environment(ENV_API_KEY)
	if env_app != "":
		out["app_id"] = env_app
	if env_token != "":
		out["host_token"] = env_token
	if env_key != "":
		out["api_key"] = env_key
	if out.has("app_id") and (out.has("host_token") or out.has("api_key")):
		return out

	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return out
	if not out.has("app_id"):
		var a := String(cfg.get_value("dropcontroller", "app_id", ""))
		if a != "":
			out["app_id"] = a
	if not out.has("host_token"):
		var t := String(cfg.get_value("dropcontroller", "host_token", ""))
		if t != "":
			out["host_token"] = t
	if not out.has("api_key"):
		var k := String(cfg.get_value("dropcontroller", "api_key", ""))
		if k != "":
			out["api_key"] = k
	return out

# === HTTP helper ===
# Temporary HTTPRequest node attached to the scene tree for one request
# then freed. Keeps DropController.host() usable as a static entry point without
# requiring the caller to manage Node lifecycle.
#
# Returns { status: int, body: String, error: String }. `error` is "" on a
# completed HTTP exchange (even a 4xx/5xx one) and otherwise names the specific
# failure so callers can tell "couldn't send" from "server said no".
static func _http_json(
	url: String,
	method: int,
	headers: PackedStringArray,
	body: String
) -> Dictionary:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return _http_err("no_scene_tree", "no active SceneTree — call DropController.host() from a node in the tree")

	var req := HTTPRequest.new()
	req.name = "DropControllerHTTPRequest"

	# Parenting MUST be deferred. `host()` is documented to be callable from
	# `_ready()`, and during scene construction the root is still busy adding
	# children — a direct add_child() is refused outright with "Parent node is
	# busy setting up children". Deferring lands the node on the next idle
	# flush, by which point the tree is settled.
	tree.root.add_child.call_deferred(req)
	var frames := 0
	while not req.is_inside_tree():
		if frames >= _ADD_CHILD_MAX_FRAMES:
			req.queue_free()
			return _http_err("add_child_timeout", "HTTPRequest never entered the scene tree (waited %d frames)" % frames)
		frames += 1
		await tree.process_frame

	var err := req.request(url, headers, method, body)
	if err != OK:
		req.queue_free()
		return _http_err("request_failed", "HTTPRequest.request() returned error %d for %s" % [err, url])

	var result: Array = await req.request_completed
	req.queue_free()
	# result: [result, response_code, headers, body]
	var http_result := int(result[0])
	var response_body_bytes: PackedByteArray = result[3]
	if http_result != HTTPRequest.RESULT_SUCCESS:
		return _http_err(
			"transport_error",
			"could not reach %s (HTTPRequest result %d — DNS, TLS or connection failure)" % [url, http_result]
		)
	return {
		"status": int(result[1]),
		"body": response_body_bytes.get_string_from_utf8(),
		"error": "",
	}

static func _http_err(code: String, message: String) -> Dictionary:
	return {"status": 0, "body": "", "error": code, "message": message}
