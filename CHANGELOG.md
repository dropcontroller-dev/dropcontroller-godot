# Changelog

All notable changes to the Godot host SDK are tracked here. Versions
follow [semver](https://semver.org/). Wire-protocol compatibility is
called out in the `## Compatibility` section of the main [README](./README.md).

## 0.1.0 — Unreleased

Initial scaffold. Not yet published to the Asset Library.

- `DropController.host(options)` returns a `DropControllerRoom` node
- `DropControllerRoom` exposes `player_joined` / `player_left` / `controller_input` /
  `transport_changed` signals and `broadcast` / `send_to` / `set_template` /
  `set_game_state` / `kick` / `close` methods
- `DropControllerPeer` wraps `WebRTCPeerConnection` + data channel; negotiated
  channel id=1 matches the JS SDK
- `DropControllerAvatar` static helpers render the four deterministic avatar styles
  (`initials`, `pixels`, `rings`, `shards`) — byte-for-byte match with the
  JS SDK via shared FNV-1a + Mulberry32 implementations
- JSON wire on the data channel (matches the JS SDK)
- Local-only transport opts out of the TURN credentials fetch entirely

Known gaps — see the "Not yet implemented" section of the README.
