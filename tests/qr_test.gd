extends SceneTree

## Dumps QR matrices so they can be diffed against an independent encoder.
## Run:  godot --headless --path . --script res://tests/qr_test.gd
##
## Two corpora:
##  - exact-fill strings, one per (version, EC level), chosen so the bit stream
##    ends exactly on a codeword boundary. These pin down every stage of the
##    encoder with no padding ambiguity, so they must match another encoder
##    module-for-module.
##  - real join URLs, the shape this SDK actually emits.
##
## Output per symbol:
##   BEGIN <ec_level> <version> <size> <mask> <text>
##   <row of 0/1> x size
##   END

const REAL_CASES := [
	"https://usedropcontroller.dev/play?c=ABCD",
	"https://www.usedropcontroller.dev/play?c=ZZ99",
	"http://localhost:8787/play?c=TEST",
	"A",
	"0123456789",
	"https://usedropcontroller.dev/play?c=ABCD&extra=padding-to-push-into-a-larger-version",
]

func _initialize() -> void:
	# Exact-fill: 4 mode bits + count indicator + 8n data bits + 4 terminator
	# == capacity, so no pad codewords are emitted.
	for version in range(1, 11):
		for level in DropControllerQR.EC_LEVELS:
			var capacity: int = DropControllerQR._data_capacity(version, level)
			var count_bits := 8 if version < 10 else 16
			var n := capacity - (4 + count_bits + 4) / 8
			var text := "A".repeat(n)
			_dump(text, level)
	for text in REAL_CASES:
		for level in DropControllerQR.EC_LEVELS:
			_dump(text, level)
	quit()

func _dump(text: String, level: String) -> void:
	var qr := DropControllerQR.encode(text, level)
	if not qr.ok:
		print("SKIP %s %s" % [level, qr.error])
		return
	print("BEGIN %s %d %d %d %s" % [level, qr.version, qr.size, qr.mask, text])
	for row in qr.modules:
		var s := ""
		for cell in row:
			s += "1" if cell else "0"
		print(s)
	print("END")
