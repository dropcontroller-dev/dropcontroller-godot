<!-- GENERATED FILE -- do not edit by hand.
     Regenerate with:
       node --experimental-strip-types packages/sdk-godot/tests/gen_payload_fixtures.ts
     Source of truth: apps/web/src/lib/gamepad.ts (gamepadInputToWire). -->

# `gamepad` controller template — wire payload reference

Every payload the `gamepad` template can put on the wire, produced by
calling the template's own `gamepadInputToWire()`. These arrive in Godot as
the `input` dictionary of `room.controller_input(player, input)`.

Branch on `input.type` first. **Not every control is a `"button"`** — the
d-pad, the shoulders and the triggers are not.

## Payload shapes

| `type` | Other keys | Notes |
|---|---|---|
| `"button"` | `button`, `pressed` | Face buttons `a` `b` `x` `y`, **and the stick clicks** `ls` `rs` |
| `"stick"` | `stick`, `x`, `y` | `stick` is `"left"`/`"right"`; `x`/`y` are floats in [-1, 1], `y` positive downwards |
| `"dpad"` | `direction`, `pressed` (absent when `direction` is `"none"`) | `"up"`/`"right"`/`"down"`/`"left"`/`"none"` |
| `"trigger"` | `button`, `side`, `pressed` | Covers **both** shoulders (`lb`/`rb`) and triggers (`lt`/`rt`). Digital only |
| `"system"` | `id`, `pressed` | `id` is `"select"` or `"start"` |
| `"pause"` | — | Emitted *in addition to* the `system` event, on START press only |

## Things that surprise people

- **The d-pad is not a button.** It has its own `type: "dpad"` with a
  `direction`, not `type: "button"` with `button: "up"`.
- **There are no diagonals.** The pad renders four discrete hit zones
  (`up`/`right`/`down`/`left`) in all three dpad styles, and no zone emits a
  combined direction. A diagonal is only reachable as two concurrent direction
  events from two fingers — there is no `"upleft"`, `"up-left"` or `"up_left"`.
- **`direction: "none"` carries no `pressed` key.** Read it with
  `input.get("pressed", false)`, not `input.pressed`, or you will index a
  missing key.
- **`"none"` fires on every direction release, not when the pad centres.**
  Releasing one direction emits `{"direction": "<that one>", "pressed": false}`
  *and* `{"direction": "none"}` — even if another direction is still held. If
  you track pad state, key it on the individual directions, not on `"none"`.
- **Shoulders arrive as `type: "trigger"`, not `type: "button"`.** `lb` and
  `rb` come through alongside `lt`/`rt`, distinguished by `button`.
- **Triggers are digital.** There is no `value` key and no `trigger` key —
  only `button`, `side` and a boolean `pressed`. Reading
  `input.get("value", 0.0)` yields `0.0` forever.
- **Touch sticks emit clicks constantly.** Grabbing `ls`/`rs` emits
  `{"type": "button", "button": "ls", "pressed": true}` on every grab and a
  matching release. If you log unmapped buttons, expect a flood.

## Every interaction

| Interaction | Payload(s), in order |
|---|---|
| lt press | `{"type":"trigger","side":"left","button":"lt","pressed":true}` |
| lt release | `{"type":"trigger","side":"left","button":"lt","pressed":false}` |
| lb press | `{"type":"trigger","side":"left","button":"lb","pressed":true}` |
| lb release | `{"type":"trigger","side":"left","button":"lb","pressed":false}` |
| rt press | `{"type":"trigger","side":"right","button":"rt","pressed":true}` |
| rt release | `{"type":"trigger","side":"right","button":"rt","pressed":false}` |
| rb press | `{"type":"trigger","side":"right","button":"rb","pressed":true}` |
| rb release | `{"type":"trigger","side":"right","button":"rb","pressed":false}` |
| ls grab (stick click) | `{"type":"button","button":"ls","pressed":true}` |
| ls move | `{"type":"stick","stick":"left","x":-0.5,"y":0.25}` |
| ls recentre | `{"type":"stick","stick":"left","x":0,"y":0}` |
| ls release | `{"type":"button","button":"ls","pressed":false}` |
| dpad up press | `{"type":"dpad","direction":"up","pressed":true}` |
| dpad up release | `{"type":"dpad","direction":"up","pressed":false}`<br>`{"type":"dpad","direction":"none"}` |
| dpad right press | `{"type":"dpad","direction":"right","pressed":true}` |
| dpad right release | `{"type":"dpad","direction":"right","pressed":false}`<br>`{"type":"dpad","direction":"none"}` |
| dpad down press | `{"type":"dpad","direction":"down","pressed":true}` |
| dpad down release | `{"type":"dpad","direction":"down","pressed":false}`<br>`{"type":"dpad","direction":"none"}` |
| dpad left press | `{"type":"dpad","direction":"left","pressed":true}` |
| dpad left release | `{"type":"dpad","direction":"left","pressed":false}`<br>`{"type":"dpad","direction":"none"}` |
| rs grab (stick click) | `{"type":"button","button":"rs","pressed":true}` |
| rs move | `{"type":"stick","stick":"right","x":-0.5,"y":0.25}` |
| rs recentre | `{"type":"stick","stick":"right","x":0,"y":0}` |
| rs release | `{"type":"button","button":"rs","pressed":false}` |
| y press | `{"type":"button","button":"y","pressed":true}` |
| y release | `{"type":"button","button":"y","pressed":false}` |
| x press | `{"type":"button","button":"x","pressed":true}` |
| x release | `{"type":"button","button":"x","pressed":false}` |
| b press | `{"type":"button","button":"b","pressed":true}` |
| b release | `{"type":"button","button":"b","pressed":false}` |
| a press | `{"type":"button","button":"a","pressed":true}` |
| a release | `{"type":"button","button":"a","pressed":false}` |
| select press | `{"type":"system","id":"select","pressed":true}` |
| select release | `{"type":"system","id":"select","pressed":false}` |
| start press | `{"type":"system","id":"start","pressed":true}`<br>`{"type":"pause"}` |
| start release | `{"type":"system","id":"start","pressed":false}` |
