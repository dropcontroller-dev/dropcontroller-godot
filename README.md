# DropController SDK for Godot

Godot 4.x host SDK for **DropController** — turn any phone into a game
controller via QR code. No app install on the phone, no native plugin in
your project (Godot ships WebRTC + WebSocket in core).

## Install

Drop the `addons/dropcontroller/` directory into your Godot project's
`addons/` folder:

```
your-game/
└── addons/
    └── dropcontroller/
        ├── dropcontroller.gd
        ├── room.gd
        ├── peer_channel.gd
        └── avatar.gd
```

No `plugin.cfg` needed — the scripts auto-register via Godot 4's
`class_name` globals. `DropController`, `DropControllerRoom`, `DropControllerPeer`, and
`DropControllerAvatar` are all available anywhere in your project once the
files are in the tree.

## Quickstart

Grab an `app_id` + `api_key` from the [dashboard](https://beacon-web-35a.pages.dev/app),
then:

```gdscript
extends Node

var room: DropControllerRoom

func _ready() -> void:
    room = await DropController.host({
        "app_id": "app_xxxxxxxxxxxx",
        "api_key": "bk_xxxxxxxxxxxx",   # keep server-side in prod
        "controller_template": "gamepad",
    })
    if room == null:
        push_error("DropController.host failed — see the editor log")
        return
    add_child(room)

    print("Room code: ", room.code)
    print("QR URL:    ", room.qr_url)
    # Render room.qr_url as a QR on-screen with your favourite library.

    room.player_joined.connect(_on_player_joined)
    room.player_left.connect(_on_player_left)
    room.controller_input.connect(_on_controller_input)

func _on_player_joined(player: Dictionary) -> void:
    print("%s joined — transport=%s" % [player.name, player.transport])

func _on_player_left(player: Dictionary, reason: String) -> void:
    print("%s left (%s)" % [player.name, reason])

func _on_controller_input(player: Dictionary, input: Dictionary) -> void:
    if input.type == "button" and input.pressed:
        print("%s pressed %s" % [player.name, input.button])
```

See the [full docs](https://beacon-web-35a.pages.dev/docs) for the
controller-template catalog, input payload shapes, persistent player
profiles, and the connectivity model.

## API reference

### `DropController.host(options) -> DropControllerRoom`

Async (returns via `await`). Creates a room on the server and returns
a `DropControllerRoom` you add to your scene tree.

Options:
- `app_id` (required)
- `api_key` (required)
- `controller_template` (optional — overrides the app's default)
- `transport` (optional — `"auto"` / `"local-only"` / `"relay-only"`, default `"auto"`)
- `api_url` (optional — override the API origin for self-host / testing)

### `DropControllerRoom` (extends `Node`)

Fields:
- `code: String` — 4-char join code
- `qr_url: String` — URL to encode into the QR
- `controller_template: String`
- `players: Dictionary` — snapshot of currently connected players by id

Signals:
- `player_joined(player: Dictionary)`
- `player_left(player: Dictionary, reason: String)` — reason is
  `"left"` / `"disconnected"` / `"kicked"`
- `controller_input(player: Dictionary, input: Dictionary)`
- `transport_changed(player: Dictionary, transport: String)`

Methods:
- `broadcast(payload: Variant)` — send to every phone
- `send_to(player_id: String, payload: Variant)`
- `set_template(template_id: String)`
- `set_game_state(state: Dictionary)` — partial state merge on the phone side
- `kick(player_id: String)`
- `close()` — end the session

### `DropControllerAvatar`

Static helpers for rendering player avatars. Outputs are SVG strings;
load them with your preferred SVG-to-texture addon.

- `DropControllerAvatar.render_svg(style, seed, display_name) -> String`
- `DropControllerAvatar.render_data_url(style, seed, display_name) -> String`
- `DropControllerAvatar.render_player_svg(player: Dictionary) -> String`
- `DropControllerAvatar.render_player_data_url(player: Dictionary) -> String`

The `player_*` variants take a Player dictionary (as supplied by
`player_joined`) and handle the "guest — no profile" fallback
automatically.

## Compatibility

- **Godot:** 4.2+. Requires `WebRTCPeerConnection` + `WebSocketPeer` in core.
- **Server wire protocol:** v1 (JSON over the data channel, JSON signaling envelope).
- **Platforms:** anywhere Godot runs — desktop, mobile, web exports. WebRTC
  behavior on web exports is bounded by browser capabilities.

## Not yet implemented

The JS SDK shape is the authoritative API target; a few pieces aren't
ported yet:

- `room.ask(target, question, opts)` / `room.on_answer(...)` — the Q&A flow
- `room.get_player_data` / `room.set_player_data` / `room.delete_player_data` — per-player persistent storage
- Host-side auto-reconnect on WS drop (server-side 60s grace still applies;
  the client just doesn't try to re-attach yet)

If one of these is blocking your game, file an issue on the public repo.

## License

Apache-2.0 — see [LICENSE](./LICENSE).
