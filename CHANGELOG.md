# Changelog

All notable changes to the Godot host SDK are tracked here. Versions
follow [semver](https://semver.org/). Wire-protocol compatibility is
called out in the `## Compatibility` section of the main [README](./README.md).

## 0.2.0 — Unreleased

Fixes four defects found integrating the SDK into a real Godot 4.4 game, plus
one found while verifying them. The first two made the SDK unusable against the
production server; the third meant no Godot game was ever actually peer-to-peer.

### Fixed

- **Signaling WebSocket could never open.** The server returns `hostWsUrl` on
  its `https://` origin. Browsers accept that (the WHATWG `WebSocket`
  constructor normalises `http`→`ws` / `https`→`wss`), but Godot's
  `WebSocketPeer` rejects any scheme that is not literally `ws://`/`wss://`, so
  `connect_to_url` failed with "Invalid protocol", no `room_ready` ever
  arrived, and joining phones were invisible to the host. The room looked
  healthy — it had a code and a QR URL — and received nothing. Now normalised
  in `room.gd`.
- **The data channel was never established with the phone.** The host created a
  pre-negotiated channel (`negotiated: true, id: 1`), but the player SDK only
  ever listens on `ondatachannel`, and that event does not fire for a
  pre-negotiated channel. The host's channel still reported `STATE_OPEN` as
  soon as SCTP came up, so it *looked* connected while the phone saw no channel
  at all and every byte fell back to the server relay. The channel is now
  created in-band, matching `packages/sdk-js/src/peer.ts`. Godot games were
  relaying 100% of their traffic — and metering relay minutes — before this fix.
- **`host()` failed when called from `_ready()`**, which is what the README
  told you to do. The temporary `HTTPRequest` was parented with a direct
  `add_child()` while the scene tree was still building, which Godot refuses;
  the request never went out and the failure surfaced as
  `room creation failed (0):` with an empty body. Parenting is now deferred.
- **`avatar.gd` did not compile on Godot 4.4** — two `:=` inferences from a
  `Callable.call()` result were rejected, so the whole script failed to load and
  `DropControllerAvatar` was unusable.
- HTTP failures now report *which* failure. `host()` distinguishes no scene
  tree, a rejected request, a transport error and an HTTP status, and adds a
  hint for 401/403/404 instead of a bare `(0)`.

### Added

- **Short-lived host tokens.** `host()` now accepts a `host_token` (`ht_`)
  alongside `api_key`, so a distributed build need not carry a permanent
  secret: your server holds the `bk_` key and mints a token that expires and
  can open a bounded number of rooms. See "Shipping a build" in the README and
  docs/architecture/host-tokens.md. Also readable from
  `DROPCONTROLLER_HOST_TOKEN`.
- `DropControllerQR` — a dependency-free ISO/IEC 18004 QR encoder (byte mode,
  versions 1–10, all four EC levels) with `encode()`, `encode_to_image()` and
  `encode_to_texture()`. Scanning a QR is the product's core flow and Godot has
  no encoder in core, so the SDK now ships one. Verified module-for-module
  against an independent encoder and round-tripped through a decoder.
- `DropControllerJoinCard` — drop-in panel rendering the QR, the room code and a
  live connection status line.
- `DropController.webrtc_available()` — detects the missing `webrtc-native`
  GDExtension, which on desktop is a hard requirement. `host()` warns when it is
  absent instead of leaving the first phone to join to discover it.
- `room.is_direct(player_id)` and `room.direct_players()` — local data-channel
  truth, which unlike the server's `transport` string cannot be stale.
- `DropController.credentials()` plus `DROPCONTROLLER_APP_ID` /
  `DROPCONTROLLER_API_KEY` environment variables, so credentials need not be
  committed.
- A runnable demo: this repository is now a Godot project, with
  `examples/quickstart/` hosting a room, drawing the QR and logging every
  inbound payload verbatim — including unrecognised ones.
- `docs/PAYLOADS.md` — authoritative per-template payload reference, generated
  from the controller template's own source rather than written by hand.
- Tests: `tests/payload_test.gd` (input contract, pinned to generated fixtures),
  `tests/verify_qr.py` (QR correctness), `tests/lifecycle_test.gd`.
- `plugin.cfg` for Asset Library installs.

### Changed

- Rooms now close themselves on quit or when freed, so a force-quit no longer
  leaves rooms open server-side. Deliberately not tied to leaving the scene
  tree, since a reparent or scene swap should not invalidate a join code.

### Documentation

- The README claimed Godot "ships WebRTC + WebSocket in core". `WebRTCPeerConnection`
  is in core as an *interface only*; desktop needs the webrtc-native
  GDExtension. Now documented as a hard requirement with install steps.
- Corrected the input payload docs. The d-pad is `type: "dpad"` with a
  `direction` (and no diagonals; `"none"` carries no `pressed` key), not a
  button. The shoulders `lb`/`rb` arrive as `type: "trigger"`. Triggers are
  digital — the documented `input.trigger` and analog `input.value` never
  existed. Also documents the previously undocumented `system` and `pause`
  events and the `ls`/`rs` stick clicks.
- Documented that every player starts on `"relay"` during the handshake window,
  so it is not a settled state.
- The avatar docs recommended an "SVG-to-texture addon"; Godot 4 rasterises SVG
  in core via `Image.load_svg_from_string()`. Replaced with the three lines
  that work.
- Replaced the "an api_key cannot be kept secret in a distributed build"
  warning with the fix: a "Shipping a build" section covering the host-token
  exchange, and a table of exactly what a token can and cannot do. The warning
  against shipping a `bk_` key stands.

## 0.1.0 — Unreleased

Initial scaffold. Not yet published to the Asset Library.

- `DropController.host(options)` returns a `DropControllerRoom` node
- `DropControllerRoom` exposes `player_joined` / `player_left` / `controller_input` /
  `transport_changed` signals and `broadcast` / `send_to` / `set_template` /
  `set_game_state` / `kick` / `close` methods
- `DropControllerPeer` wraps `WebRTCPeerConnection` + data channel (see 0.2.0 —
  the claim that a negotiated id=1 channel matched the JS SDK was wrong)
- `DropControllerAvatar` static helpers render the four deterministic avatar styles
  (`initials`, `pixels`, `rings`, `shards`) — byte-for-byte match with the
  JS SDK via shared FNV-1a + Mulberry32 implementations
- JSON wire on the data channel (matches the JS SDK)
- Local-only transport opts out of the TURN credentials fetch entirely

Known gaps — see the "Not yet implemented" section of the README.
