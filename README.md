# DropController SDK for Godot

Godot 4.x host SDK for **DropController** — turn any phone into a game
controller via QR code. No app install on the phone, no native plugin in
your project (Godot ships WebRTC + WebSocket in core).

Local-first WebRTC data channels with a transparent TURN-relay fallback,
so the same code works on a LAN, across NATs, or over cellular.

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
`class_name` globals. `DropController`, `DropControllerRoom`,
`DropControllerPeer`, and `DropControllerAvatar` are all available
anywhere in your project once the files are in the tree.

A Godot Asset Library listing is on the way; for now the drop-in install
above is the canonical path.

## Quickstart

Grab an `app_id` + `api_key` from the [dashboard](https://usedropcontroller.dev/app),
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

That's the whole loop: `host()` returns a node, you `add_child` it, and
the room emits signals for every player + input until you `close()` it.

## Basic usage

The patterns below cover the common cases. The [full
docs](https://usedropcontroller.dev/docs) cover everything else
(controller-template catalog, input payload shapes, persistent player
profiles, the connectivity model).

### Reading inputs

`controller_input` fires for every event coming off any connected phone.
The `input` dictionary mirrors the JS SDK's wire shape — branch on
`input.type` to handle each kind:

```gdscript
func _on_controller_input(player: Dictionary, input: Dictionary) -> void:
    match input.type:
        "button":
            # input.button: "a" / "b" / "x" / "y" / "up" / "down" / ...
            # input.pressed: true on down, false on release
            if input.pressed:
                _handle_press(player.id, input.button)
        "stick":
            # input.stick: "left" / "right"
            # input.x, input.y: floats in [-1, 1]
            _move_player(player.id, Vector2(input.x, input.y))
        "trigger":
            # input.trigger: "lt" / "rt"; input.value: float [0, 1]
            pass
```

### Broadcasting game state to phones

Phones render whatever state the host pushes via `set_game_state` — score
counters, "your turn" markers, screen flashes, etc. State is shallow-merged
on the phone side, so you only need to send the keys that changed.

```gdscript
room.set_game_state({ "score": score, "round": round_index })
# Pause: phones grey out their controls until you unpause.
room.set_game_state({ "paused": true })
```

For game-specific custom messages, use `broadcast` (to everyone) or
`send_to` (a single phone):

```gdscript
room.broadcast({ "type": "round_start", "timer": 30 })
room.send_to(player.id, { "type": "secret_tip", "text": "press Y" })
```

### Swapping the controller layout mid-session

Each app has a default controller template configured in the dashboard,
but the host can switch templates at runtime — useful for menus vs.
gameplay, or party-game minigame transitions.

```gdscript
room.set_template("trivia-buzzer")
# … later …
room.set_template("gamepad")
```

### Rendering player avatars

`DropControllerAvatar` produces the same SVG byte-for-byte as the web and
Unity SDKs, so the avatar a player sees on their phone matches the one
your game renders for them.

```gdscript
func _on_player_joined(player: Dictionary) -> void:
    var svg := DropControllerAvatar.render_player_svg(player)
    # Load the SVG with your preferred SVG-to-texture addon, or use the
    # data URL form with a web-view / HTML rich-text node.
    var data_url := DropControllerAvatar.render_player_data_url(player)
```

### Cleaning up

The room owns its WebSocket + every per-player WebRTC peer. Close it on
quit or scene change so the server frees the room and the phones see a
clean disconnect:

```gdscript
func _exit_tree() -> void:
    if room and is_instance_valid(room):
        room.close()
```

## API reference

### `DropController.host(options) -> DropControllerRoom`

Async (returns via `await`). Creates a room on the server and returns a
`DropControllerRoom` you add to your scene tree. Returns `null` and logs
to the editor on failure (bad credentials, network down, etc.).

| Option | Required | Default | Notes |
|---|---|---|---|
| `app_id` | yes | — | From `https://usedropcontroller.dev/app` |
| `api_key` | yes | — | Keep server-side in production builds |
| `controller_template` | no | app default | Overrides the dashboard default |
| `transport` | no | `"auto"` | `"auto"` / `"local-only"` / `"relay-only"` |
| `api_url` | no | prod | Override origin for self-host / testing |

### `DropControllerRoom` — fields

| Field | Type | Notes |
|---|---|---|
| `code` | `String` | 4-char join code (display this) |
| `qr_url` | `String` | Encode this into the QR you render |
| `controller_template` | `String` | Currently active template |
| `players` | `Dictionary` | Snapshot, keyed by player id |

### `DropControllerRoom` — signals

| Signal | Fires when |
|---|---|
| `player_joined(player)` | A phone successfully joins |
| `player_left(player, reason)` | `reason` ∈ `"left"` / `"disconnected"` / `"kicked"` |
| `controller_input(player, input)` | Every input event from any phone |
| `transport_changed(player, transport)` | Effective transport flipped (LAN ↔ relay) |
| `host_connection_changed(state)` | Signaling WS state changed |

### `DropControllerRoom` — methods

| Method | Notes |
|---|---|
| `broadcast(payload)` | Send `payload` to every connected phone |
| `send_to(player_id, payload)` | Send to a single phone |
| `set_template(template_id)` | Swap the controller layout mid-session |
| `set_game_state(state)` | Partial state merge on the phone side |
| `kick(player_id)` | Force-disconnect a single player |
| `close()` | End the session, free server resources |

### `DropControllerAvatar`

Static helpers. Outputs are SVG strings; load them with your preferred
SVG-to-texture addon, or use the data-URL form with a web-view.

- `DropControllerAvatar.render_svg(style, seed, display_name) -> String`
- `DropControllerAvatar.render_data_url(style, seed, display_name) -> String`
- `DropControllerAvatar.render_player_svg(player: Dictionary) -> String`
- `DropControllerAvatar.render_player_data_url(player: Dictionary) -> String`

The `player_*` variants accept the dictionary supplied by
`player_joined` directly and handle the "guest — no profile" fallback.

## Compatibility

- **Godot:** 4.2+. Requires `WebRTCPeerConnection` + `WebSocketPeer` in core.
- **Server wire protocol:** v1 (JSON over the data channel, JSON signaling envelope).
- **Platforms:** anywhere Godot runs — desktop, mobile, web exports.
  WebRTC behaviour on web exports is bounded by browser capabilities.

## Not yet implemented

The JS SDK shape is the authoritative API target; a few pieces aren't
ported yet:

- `room.ask(target, question, opts)` / `room.on_answer(...)` — the Q&A flow
- `room.get_player_data` / `room.set_player_data` / `room.delete_player_data` — per-player persistent storage
- Host-side auto-reconnect on WS drop (the server-side 60s grace still
  applies; the client just doesn't try to re-attach yet)

If one of these is blocking your game, please [open an issue](https://github.com/dropcontroller-dev/dropcontroller-godot/issues).

## Learn more

- [Full DropController docs](https://usedropcontroller.dev/docs) —
  concepts, controller templates, profiles, connectivity model
- [Dashboard](https://usedropcontroller.dev/app) — apps, API keys,
  controller layout customizer
- [Pricing & limits](https://usedropcontroller.dev/docs#pricing)
- [Other SDKs](https://github.com/dropcontroller-dev) — JS / Phaser /
  Bevy / LÖVE / Unity, all sharing the same wire protocol

## License

Apache-2.0 — see [LICENSE](./LICENSE).
