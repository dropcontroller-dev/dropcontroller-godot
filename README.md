# DropController SDK for Godot

Godot 4.x host SDK for **DropController** — turn any phone into a game
controller via QR code. No app install on the phone.

Local-first WebRTC data channels with a transparent TURN-relay fallback, so the
same code works on a LAN, across NATs, or over cellular.

This repository is itself a runnable Godot project: clone it, open it in
Godot 4, set your credentials (below) and press play.

## Requirements

| | |
|---|---|
| **Godot** | 4.2+ (developed and tested against 4.4) |
| **WebRTC** | `webrtc-native` GDExtension — **required on desktop**, see below |
| **Server wire protocol** | v1 (JSON over the data channel, JSON signaling envelope) |

### The WebRTC extension is not optional on desktop

Godot ships `WebRTCPeerConnection` in core as an **interface only**. There is no
desktop implementation until you install the
[webrtc-native](https://github.com/godotengine/webrtc-native/releases)
GDExtension. Without it you get:

```
WARNING: No default WebRTC extension configured.
ERROR: Required virtual method WebRTCPeerConnectionExtension::_initialize must
       be overridden before calling.
```

…every peer fails to negotiate, and because the SDK falls back to the relay
path when the data channel is not open, **it half-works** — inputs still
arrive, via the server, which is exactly the case that is hardest to attribute.

Install it by downloading the release archive and unpacking it so you have
`addons/webrtc/` (alongside `addons/dropcontroller/`) in your project. Web
exports need nothing: the browser is the implementation.

Check it at startup rather than letting the first phone to join discover it:

```gdscript
if not DropController.webrtc_available():
    push_error("Install the webrtc-native GDExtension — players will be relayed")
```

`host()` also pushes a warning of its own when the implementation is missing.

## Install

Copy `addons/dropcontroller/` into your project's `addons/` folder:

```
your-game/
└── addons/
    ├── dropcontroller/     ← this SDK
    └── webrtc/             ← the webrtc-native GDExtension (desktop)
```

The scripts auto-register via Godot 4's `class_name` globals, so
`DropController`, `DropControllerRoom`, `DropControllerQR`,
`DropControllerJoinCard` and `DropControllerAvatar` are available anywhere in
your project. A `plugin.cfg` is included for Asset Library installs; you do not
need to enable the plugin for the SDK to work.

## Credentials

Grab an `app_id` + `api_key` from the [dashboard](https://usedropcontroller.dev/app).

**Do not paste them into a script you commit.** `host()` reads
`DROPCONTROLLER_APP_ID`, `DROPCONTROLLER_HOST_TOKEN` and
`DROPCONTROLLER_API_KEY` from the environment when they are not passed
explicitly, and `DropController.credentials()` will also read a gitignored
`ConfigFile`:

```gdscript
# user:// resolves outside your project, so this can never be committed.
# [dropcontroller]
# app_id="app_xxxxxxxxxxxx"
# api_key="bk_xxxxxxxxxxxx"
var opts := DropController.credentials()   # env first, then user://dropcontroller.cfg
opts["controller_template"] = "gamepad"
var room := await DropController.host(opts)
```

> ### ⚠️ Never ship an `api_key` in a distributed build
>
> Other SDKs can tell you to "keep the key server-side", but in Godot **the SDK
> is the host** — a credential has to be wherever the host runs. A `bk_` key
> never expires and can create unlimited rooms, so a build containing one hands
> that power to anyone who has the binary.
>
> Use an `api_key` for local development and for hosts you control (an arcade
> cabinet, an installation, a machine you run yourself). For anything you hand
> to strangers, ship **nothing**, and fetch a short-lived host token at runtime
> — see below.

## Shipping a build: short-lived host tokens

A host token (`ht_…`) is the credential you *can* ship, because you don't ship
it — the game fetches one when it wants to host. Your server keeps the `bk_`
secret; the token it hands back expires and can only open a bounded number of
rooms.

```
your server (holds bk_)            your game (holds nothing)
        │                                    │
        │  ◄──────── "I want to host" ───────┤
        │                                    │
        ├─ POST /api/host-tokens ─► DropController
        │  Authorization: Bearer bk_…        │
        │  ◄──── { hostToken: "ht_…" } ──────┤
        │                                    │
        ├──────────── ht_… ─────────────────►│
        │                                    ├─ DropController.host({host_token})
```

Mint one from your backend:

```bash
curl -X POST https://usedropcontroller.dev/api/host-tokens   -H "Authorization: Bearer $DROPCONTROLLER_API_KEY"   -H "content-type: application/json"   -d '{"appId":"app_xxxxxxxxxxxx","ttlSeconds":7200,"maxRooms":1}'
```

```json
{ "hostToken": "ht_…", "tokenId": "htk_…", "expiresAt": 1750000000000, "maxRooms": 1 }
```

Then in the game:

```gdscript
var room := await DropController.host({
    "app_id": "app_xxxxxxxxxxxx",   # not a secret — safe to embed
    "host_token": token_from_your_server,
    "controller_template": "gamepad",
})
```

| | `api_key` (`bk_`) | host token (`ht_`) |
|---|---|---|
| Expires | never | `ttlSeconds`, default 2h, max 24h |
| Rooms | unlimited | `maxRooms`, default 1, max 100 |
| Can mint tokens | yes | **no** |
| Reaches other rooms | any room of its app | only the rooms it opened |
| Revocable | delete the key | `DELETE /api/host-tokens/:tokenId` |
| Safe to ship | **no** | yes |

`app_id` is an identifier, not a secret — embedding it is fine.

**The token must outlive the session.** Expiry is checked whenever the token is
used, including when the host socket re-attaches, so a token that dies mid-game
cannot reconnect. Size `ttlSeconds` to your longest expected session.

**No backend?** Then there is nowhere to keep the `bk_` secret, and this
exchange cannot help you — a credential embedded in a binary you hand out is
extractable no matter what shape it takes. Either run a minimal token endpoint
(it is a dozen lines in any language), or restrict yourself to hosts you
control.

## Quickstart

```gdscript
extends Node

var room: DropControllerRoom

func _ready() -> void:
    var opts := DropController.credentials()
    opts["controller_template"] = "gamepad"

    room = await DropController.host(opts)
    if room == null:
        push_error("DropController.host failed — see the editor log")
        return
    add_child(room)   # required: the room polls its sockets in _process

    # Show a QR the phone can scan, plus the code and a live status line.
    var card := DropControllerJoinCard.new()
    add_child(card)
    card.show_room(room)

    room.player_joined.connect(_on_player_joined)
    room.controller_input.connect(_on_controller_input)

func _on_player_joined(player: Dictionary) -> void:
    print("%s joined" % player.name)

func _on_controller_input(player: Dictionary, input: Dictionary) -> void:
    match input.type:
        "stick":
            if input.stick == "left":
                _move(player.id, Vector2(input.x, input.y))
        "button":
            if input.pressed:
                _press(player.id, input.button)
```

Calling `host()` from `_ready()` is supported — the SDK defers its own scene-tree
work so you do not have to await a frame first.

A complete, runnable version of this — including a log of every payload a phone
sends — is in [`examples/quickstart/`](examples/quickstart/quickstart.gd).

## Rendering the QR

`room.qr_url` is the URL to encode. The SDK ships a QR encoder so you do not
need an addon:

```gdscript
# Simplest: the whole join panel — QR, code, and connection status.
var card := DropControllerJoinCard.new()
add_child(card)
card.show_room(room)

# Or just the texture, to place yourself.
$TextureRect.texture = DropControllerQR.encode_to_texture(room.qr_url)

# Or the raw module grid, to draw it your own way.
var qr := DropControllerQR.encode(room.qr_url)   # { ok, size, modules, ... }
```

`DropControllerQR` implements ISO/IEC 18004 byte mode, versions 1–10, all four
error-correction levels. It is verified against an independent encoder
module-for-module and round-tripped through a decoder — see
[`tests/verify_qr.py`](tests/verify_qr.py).

If you render the grid yourself, keep the 4-module light quiet zone and use
nearest-neighbour filtering; a smoothed QR scans noticeably worse.

## Reading inputs

`controller_input` fires for every event from any connected phone. Payload
shapes are template-specific.

📋 **[`docs/PAYLOADS.md`](docs/PAYLOADS.md) is the authoritative reference for
the `gamepad` template** — it is generated from the controller template's own
source, not written by hand, so it cannot drift.

The three that most often catch people out:

- **The d-pad is not a button.** It has `type: "dpad"` and a `direction`
  (`"up"`/`"right"`/`"down"`/`"left"`/`"none"`), not `type: "button"` with
  `button: "up"`. There are no diagonals. When `direction` is `"none"` there is
  **no `pressed` key at all**, so read it with `input.get("pressed", false)`.
- **The shoulders are `type: "trigger"`, not `type: "button"`.** `lb` and `rb`
  arrive alongside `lt`/`rt`, distinguished by `button`.
- **Triggers are digital.** There is no `value` and no `trigger` key — only
  `button`, `side` and a boolean `pressed`.

```gdscript
func _on_controller_input(player: Dictionary, input: Dictionary) -> void:
    match input.type:
        "button":
            # a / b / x / y — and the stick clicks ls / rs, which fire on
            # every stick grab. Expect a flood if you log unmapped buttons.
            if input.pressed:
                _press(player.id, input.button)
        "stick":
            # stick: "left" / "right"; x, y are floats in [-1, 1], y down-positive.
            _move(player.id, Vector2(input.x, input.y))
        "dpad":
            # "none" carries no `pressed` key — hence the default.
            _dpad(player.id, input.direction, input.get("pressed", false))
        "trigger":
            # Both shoulders (lb/rb) and triggers (lt/rt). Digital.
            _trigger(player.id, input.button, input.pressed)
        "system":
            # id: "select" / "start"
            pass
        "pause":
            # Emitted in addition to the `system` event, on START press only.
            _toggle_pause()
        _:
            push_warning("unhandled payload: %s" % JSON.stringify(input))
```

Keeping that final `_:` branch while you build is the cheapest way to notice a
payload you have not mapped.

## Connection quality: direct vs relay

Every player **starts on the relay**. That is not a failure — the room really
does carry their input through the server until their WebRTC connection is up,
and the phone only reports its transport once its ICE candidate pair is
nominated. Reading `player.transport` right after `player_joined` will always
say `"relay"`.

```gdscript
# Local ground truth from this process's own data channel. Cannot be stale.
if room.is_direct(player.id):
    ...

room.direct_players()   # ids currently on a direct peer-to-peer channel

# The server's view, which the phone updates when its ICE settles.
room.transport_changed.connect(func(player: Dictionary, transport: String) -> void:
    print("%s → %s" % [player.name, transport]))
```

The upgrade normally lands within a couple of seconds of joining. If it never
arrives, the connection has settled on relay for real — usually a symmetric NAT,
or no WebRTC implementation in the build (see Requirements above).

## Broadcasting game state to phones

Phones render whatever state the host pushes. State is shallow-merged on the
phone side, so send only the keys that changed.

```gdscript
room.set_game_state({ "score": score, "round": round_index })
room.set_game_state({ "paused": true })   # phones grey out their controls

room.broadcast({ "type": "round_start", "timer": 30 })
room.send_to(player.id, { "type": "secret_tip", "text": "press Y" })
```

## Swapping the controller layout mid-session

```gdscript
room.set_template("trivia-buzzer")
room.set_template("gamepad")
```

## Rendering player avatars

`DropControllerAvatar` produces the same SVG as the web and Unity SDKs, so the
avatar a player sees on their phone matches the one your game draws. Godot 4
rasterises SVG in core — no addon needed:

```gdscript
func _on_player_joined(player: Dictionary) -> void:
    var img := Image.new()
    img.load_svg_from_string(DropControllerAvatar.render_player_svg(player), 4.0)
    $Avatar.texture = ImageTexture.create_from_image(img)
```

The `scale` argument (`4.0`) is the rasterisation factor — the source SVGs are
100×100, so that yields a 400×400 texture. `render_player_svg` handles the
"guest joined without a profile" fallback for you.

## Cleaning up

The room closes itself when the game quits or the node is freed, so a
force-quit does not leave rooms open server-side. Call `close()` yourself to end
a session early — it is idempotent:

```gdscript
room.close()
```

Closing is deliberately *not* tied to leaving the scene tree: reparenting or a
scene swap should not invalidate a live join code.

## API reference

### `DropController`

| Member | Notes |
|---|---|
| `host(options) -> DropControllerRoom` | Async (`await`). Returns `null` on failure and logs the specific reason |
| `credentials(path := CREDENTIALS_PATH) -> Dictionary` | Reads `app_id`/`api_key` from env, then a `ConfigFile` |
| `webrtc_available() -> bool` | False on desktop without the webrtc-native GDExtension |

`host()` options:

| Option | Required | Default | Notes |
|---|---|---|---|
| `app_id` | yes | `$DROPCONTROLLER_APP_ID` | From the dashboard. Not a secret |
| `host_token` | one of | `$DROPCONTROLLER_HOST_TOKEN` | Short-lived `ht_`. **Use this in anything you distribute** |
| `api_key` | one of | `$DROPCONTROLLER_API_KEY` | `bk_`. Dev and self-hosted only — never ship it |
| `controller_template` | no | app default | Overrides the dashboard default |
| `transport` | no | `"auto"` | `"auto"` / `"local-only"` / `"relay-only"` |
| `api_url` | no | prod | Override origin for self-host / testing |

### `DropControllerRoom`

| Field | Type | Notes |
|---|---|---|
| `code` | `String` | 4-char join code (display this) |
| `qr_url` | `String` | URL to encode into the QR |
| `controller_template` | `String` | Currently active template |
| `players` | `Dictionary` | Snapshot, keyed by player id |

| Signal | Fires when |
|---|---|
| `player_joined(player)` | A phone joins. `player.transport` is `"relay"` at this point |
| `player_left(player, reason)` | `reason` ∈ `"left"` / `"disconnected"` / `"kicked"` |
| `controller_input(player, input)` | Every input event — see `docs/PAYLOADS.md` |
| `transport_changed(player, transport)` | The phone reported a new transport |
| `host_connection_changed(state)` | Signaling WS state changed |

| Method | Notes |
|---|---|
| `is_direct(player_id) -> bool` | Data channel open — local truth, never stale |
| `direct_players() -> Array` | Ids currently on a direct channel |
| `broadcast(payload)` | Send to every connected phone |
| `send_to(player_id, payload)` | Send to a single phone |
| `set_template(template_id)` | Swap the controller layout mid-session |
| `set_game_state(state)` | Partial state merge on the phone side |
| `kick(player_id)` | Force-disconnect a player |
| `close()` | End the session. Idempotent; also runs automatically on quit |

### `DropControllerQR`

| Member | Notes |
|---|---|
| `encode(text, ec_level := "M") -> Dictionary` | `{ ok, error, version, size, mask, modules }` |
| `encode_to_image(text, ec_level, module_px, quiet_zone, dark, light) -> Image` | |
| `encode_to_texture(...) -> ImageTexture` | Same arguments as `encode_to_image` |

### `DropControllerJoinCard`

A `PanelContainer` showing the QR, the code and a status line. `show_room(room)`
to point it at a room; `module_px`, `ec_level` and `auto_hide_when_joined` are
exported.

### `DropControllerAvatar`

- `render_svg(style, seed, display_name) -> String`
- `render_data_url(style, seed, display_name) -> String`
- `render_player_svg(player: Dictionary) -> String`
- `render_player_data_url(player: Dictionary) -> String`

The `player_*` variants take the dictionary from `player_joined` directly and
handle the guest fallback.

## Tests

```bash
godot --headless --path . --script res://tests/payload_test.gd   # input contract
godot --headless --path . --script res://tests/qr_test.gd > /tmp/qr.txt
python3 tests/verify_qr.py /tmp/qr.txt                           # QR correctness
```

`tests/gen_payload_fixtures.ts` regenerates the input fixtures and
`docs/PAYLOADS.md` from the controller template's own source. It runs in the
monorepo, where that source lives.

## Not yet implemented

The JS SDK shape is the authoritative API target; a few pieces aren't ported:

- `room.ask(target, question, opts)` / `room.on_answer(...)` — the Q&A flow
- `room.get_player_data` / `set_player_data` / `delete_player_data` — per-player storage
- Host-side auto-reconnect on WS drop (the server-side 60s grace still applies;
  the client just doesn't re-attach yet)

If one of these is blocking your game, please
[open an issue](https://github.com/dropcontroller-dev/dropcontroller-godot/issues).

## Learn more

- [Full DropController docs](https://usedropcontroller.dev/docs)
- [Dashboard](https://usedropcontroller.dev/app) — apps, API keys, layout customizer
- [Pricing & limits](https://usedropcontroller.dev/docs#pricing)
- [Other SDKs](https://github.com/dropcontroller-dev) — JS / Phaser / Bevy / LÖVE / Unity

## License

Apache-2.0 — see [LICENSE](./LICENSE).
