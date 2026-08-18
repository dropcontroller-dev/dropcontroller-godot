extends SceneTree

## Guards the documented input contract against controller-template drift.
##
##   godot --headless --path . --script res://tests/payload_test.gd
##
## The fixtures are generated from the template's own translator (see
## tests/gen_payload_fixtures.ts), so if a template change alters a payload
## shape this test fails here rather than silently giving an integrator a
## control that does nothing.
##
## `_route` below is deliberately the same shape as the handler in the README
## and in examples/quickstart: if the docs would mishandle a payload, so does
## this, and the test goes red.

const FIXTURES := "res://tests/fixtures/gamepad_payloads.json"

var _failures: Array[String] = []
var _checked := 0

func _initialize() -> void:
	var text := FileAccess.get_file_as_string(FIXTURES)
	if text.is_empty():
		_fail("could not read %s" % FIXTURES)
		return _finish()

	var doc = JSON.parse_string(text)
	if not (doc is Dictionary) or not doc.has("fixtures"):
		_fail("%s is not a fixture document" % FIXTURES)
		return _finish()

	for fixture in doc.fixtures:
		for payload in fixture.wire:
			_checked += 1
			_route(String(fixture.action), payload)

	# Shape checks alone are not enough: a d-pad that regressed into
	# {"type": "button", "button": "up"} is a perfectly well-formed button
	# payload, and that is exactly the drift that costs an integrator a day.
	# So pin which payload type each physical control must produce.
	for fixture in doc.fixtures:
		var action := String(fixture.action)
		var expected := _expected_types(action)
		if expected.is_empty():
			_fail("no expectation registered for interaction '%s' — add one" % action)
			continue
		var actual: Array[String] = []
		for payload in fixture.wire:
			actual.append(String(payload.get("type", "")))
		if actual != expected:
			_fail("%s: expected payload types %s, got %s" % [action, expected, actual])

	_finish()

## The control-to-payload-type contract, spelled out. Keyed off the generated
## interaction names in tests/fixtures/gamepad_payloads.json.
func _expected_types(action: String) -> Array[String]:
	if action.begins_with("dpad "):
		# A press emits one event; a release emits the release *and* a
		# separate "none".
		if action.ends_with(" press"):
			var press: Array[String] = ["dpad"]
			return press
		var release: Array[String] = ["dpad", "dpad"]
		return release
	var control := action.split(" ")[0]
	if control in ["lt", "lb", "rt", "rb"]:
		var trig: Array[String] = ["trigger"]
		return trig
	if control in ["ls", "rs"]:
		# Grab/release are button clicks; move/recentre are stick vectors.
		if action.contains("move") or action.contains("recentre"):
			var stick: Array[String] = ["stick"]
			return stick
		var click: Array[String] = ["button"]
		return click
	if control in ["a", "b", "x", "y"]:
		var face: Array[String] = ["button"]
		return face
	if control == "select":
		var sel: Array[String] = ["system"]
		return sel
	if control == "start":
		# START additionally emits a legacy `pause` on press only.
		if action.ends_with(" press"):
			var with_pause: Array[String] = ["system", "pause"]
			return with_pause
		var plain: Array[String] = ["system"]
		return plain
	var none: Array[String] = []
	return none

## Mirror of the documented handler. Every branch asserts the keys the docs
## say are present; anything unrecognised is a failure, not a silent no-op.
func _route(action: String, input: Dictionary) -> void:
	match String(input.get("type", "")):
		"button":
			_require(action, input, ["button", "pressed"])
		"stick":
			_require(action, input, ["stick", "x", "y"])
			if not (String(input.stick) in ["left", "right"]):
				_fail("%s: unexpected stick id %s" % [action, input.stick])
			for axis in ["x", "y"]:
				var v: float = float(input[axis])
				if v < -1.0 or v > 1.0:
					_fail("%s: stick %s out of [-1, 1]: %f" % [action, axis, v])
		"dpad":
			_require(action, input, ["direction"])
			var dir := String(input.direction)
			if not (dir in ["up", "right", "down", "left", "none"]):
				_fail("%s: unexpected dpad direction %s" % [action, dir])
			# "none" is documented as carrying no `pressed` key; every other
			# direction must carry one. Both halves matter: the first stops
			# `input.pressed` crashing, the second stops a silent miss.
			if dir == "none":
				if input.has("pressed"):
					_fail("%s: dpad 'none' unexpectedly carries `pressed` — docs say it does not" % action)
			else:
				_require(action, input, ["pressed"])
		"trigger":
			_require(action, input, ["button", "side", "pressed"])
			if not (String(input.button) in ["lt", "lb", "rt", "rb"]):
				_fail("%s: unexpected trigger button %s" % [action, input.button])
			if not (String(input.side) in ["left", "right"]):
				_fail("%s: unexpected trigger side %s" % [action, input.side])
			if input.has("value"):
				_fail("%s: trigger carries `value` — triggers are documented as digital" % action)
		"system":
			_require(action, input, ["id", "pressed"])
			if not (String(input.id) in ["select", "start"]):
				_fail("%s: unexpected system id %s" % [action, input.id])
		"pause":
			pass  # no payload beyond the type
		_:
			_fail("%s: unrecognised payload type %s — %s" % [action, input.get("type", "<missing>"), JSON.stringify(input)])

func _require(action: String, input: Dictionary, keys: Array) -> void:
	for k in keys:
		if not input.has(k):
			_fail("%s: %s payload missing key '%s' — %s" % [action, input.get("type", "?"), k, JSON.stringify(input)])

func _fail(message: String) -> void:
	_failures.append(message)

func _finish() -> void:
	print("payload_test: checked %d payloads" % _checked)
	if _failures.is_empty():
		print("payload_test: OK")
		quit(0)
	else:
		for f in _failures:
			printerr("payload_test: FAIL " + f)
		print("payload_test: %d failure(s)" % _failures.size())
		quit(1)
