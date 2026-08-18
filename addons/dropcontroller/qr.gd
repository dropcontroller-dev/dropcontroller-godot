class_name DropControllerQR extends RefCounted

## QR encoder for join URLs — ISO/IEC 18004, byte mode, versions 1–10.
##
## Scanning a QR is the whole point of DropController, and Godot has no QR
## encoder in core, so the SDK ships one. No dependencies, no addons.
##
## [codeblock]
## var tex := DropControllerQR.encode_to_texture(room.qr_url)
## $TextureRect.texture = tex
## [/codeblock]
##
## Versions 1–10 hold up to 271 bytes at the default "M" level — far more than
## any `qr_url` needs (they run ~45 characters), so `encode()` picks the
## smallest version that fits and never overflows in practice.

## Error-correction levels, lowest to highest redundancy. "M" is the default:
## it is what most QR generators use and survives the print/screen glare that
## a phone camera actually meets.
const EC_LEVELS := ["L", "M", "Q", "H"]

const _MAX_VERSION := 10

# Block structure per (version, EC level), from ISO/IEC 18004 Table 9.
# Format: version: { level: [ec_codewords_per_block, [[block_count, data_codewords], ...]] }
const _BLOCKS := {
	1: {"L": [7, [[1, 19]]], "M": [10, [[1, 16]]], "Q": [13, [[1, 13]]], "H": [17, [[1, 9]]]},
	2: {"L": [10, [[1, 34]]], "M": [16, [[1, 28]]], "Q": [22, [[1, 22]]], "H": [28, [[1, 16]]]},
	3: {"L": [15, [[1, 55]]], "M": [26, [[1, 44]]], "Q": [18, [[2, 17]]], "H": [22, [[2, 13]]]},
	4: {"L": [20, [[1, 80]]], "M": [18, [[2, 32]]], "Q": [26, [[2, 24]]], "H": [16, [[4, 9]]]},
	5: {"L": [26, [[1, 108]]], "M": [24, [[2, 43]]], "Q": [18, [[2, 15], [2, 16]]], "H": [22, [[2, 11], [2, 12]]]},
	6: {"L": [18, [[2, 68]]], "M": [16, [[4, 27]]], "Q": [24, [[4, 19]]], "H": [28, [[4, 15]]]},
	7: {"L": [20, [[2, 78]]], "M": [18, [[4, 31]]], "Q": [18, [[2, 14], [4, 15]]], "H": [26, [[4, 13], [1, 14]]]},
	8: {"L": [24, [[2, 97]]], "M": [22, [[2, 38], [2, 39]]], "Q": [22, [[4, 18], [2, 19]]], "H": [26, [[4, 14], [2, 15]]]},
	9: {"L": [30, [[2, 116]]], "M": [22, [[3, 36], [2, 37]]], "Q": [20, [[4, 16], [4, 17]]], "H": [24, [[4, 12], [4, 13]]]},
	10: {"L": [18, [[2, 68], [2, 69]]], "M": [26, [[4, 43], [1, 44]]], "Q": [24, [[6, 19], [2, 20]]], "H": [28, [[6, 15], [2, 16]]]},
}

# Alignment pattern centre coordinates per version (ISO/IEC 18004 Table E.1).
const _ALIGN := {
	2: [6, 18], 3: [6, 22], 4: [6, 26], 5: [6, 30], 6: [6, 34],
	7: [6, 22, 38], 8: [6, 24, 42], 9: [6, 26, 46], 10: [6, 28, 50],
}

# 18-bit BCH version information, versions 7+ (ISO/IEC 18004 Table D.1).
const _VERSION_INFO := {7: 0x07C94, 8: 0x085BC, 9: 0x09A99, 10: 0x0A4D3}

# Two-bit EC level indicator used in the format string (ISO/IEC 18004 Table 12).
const _EC_FORMAT_BITS := {"L": 1, "M": 0, "Q": 3, "H": 2}

# === Public API ===

## Encode [param text] as a QR symbol.
##
## Returns a Dictionary:
##   ok:       false if the text does not fit in versions 1–10 (see `error`)
##   error:    "" on success, otherwise a human-readable reason
##   version:  1–10
##   size:     modules per side (21 for v1, +4 per version)
##   modules:  Array of `size` rows, each an Array of `size` bools; true = dark
##
## Quiet zone is NOT included — the spec requires 4 light modules on every
## side, and `encode_to_image()` adds them for you.
static func encode(text: String, ec_level: String = "M") -> Dictionary:
	if not EC_LEVELS.has(ec_level):
		return {"ok": false, "error": "unknown ec_level %s (expected one of %s)" % [ec_level, EC_LEVELS]}

	var data := text.to_utf8_buffer()
	var version := _pick_version(data.size(), ec_level)
	if version == 0:
		return {"ok": false, "error": "text too long (%d bytes) for QR versions 1-%d at level %s" % [data.size(), _MAX_VERSION, ec_level]}

	var codewords := _build_codewords(data, version, ec_level)
	var size := version * 4 + 17

	# `reserved` marks function patterns: not maskable, not data carriers.
	var modules := []
	var reserved := []
	for r in size:
		var mrow := []
		var rrow := []
		for cc in size:
			mrow.append(false)
			rrow.append(false)
		modules.append(mrow)
		reserved.append(rrow)

	_draw_function_patterns(modules, reserved, version, size)
	_draw_codewords(modules, reserved, codewords, size)

	# Pick the mask with the lowest penalty, as required by the spec — a bad
	# mask can produce large blank areas or false finder patterns that make
	# the symbol unreadable.
	var best_mask := 0
	var best_penalty := -1
	for mask in 8:
		_apply_mask(modules, reserved, mask, size)
		_draw_format_bits(modules, reserved, ec_level, mask, size)
		var penalty := _penalty(modules, size)
		if best_penalty < 0 or penalty < best_penalty:
			best_penalty = penalty
			best_mask = mask
		_apply_mask(modules, reserved, mask, size)  # XOR is its own inverse

	_apply_mask(modules, reserved, best_mask, size)
	_draw_format_bits(modules, reserved, ec_level, best_mask, size)

	return {
		"ok": true,
		"error": "",
		"version": version,
		"size": size,
		"mask": best_mask,
		"ec_level": ec_level,
		"modules": modules,
	}

## Render [param text] to an [Image]. [param module_px] is the pixel size of one
## QR module; [param quiet_zone] is the light margin in modules (the spec
## requires 4 — scanners are unreliable without it, so don't go below).
##
## Returns null if the text does not fit; the reason is pushed as an error.
static func encode_to_image(
	text: String,
	ec_level: String = "M",
	module_px: int = 8,
	quiet_zone: int = 4,
	dark: Color = Color.BLACK,
	light: Color = Color.WHITE
) -> Image:
	var qr := encode(text, ec_level)
	if not qr.ok:
		push_error("DropControllerQR: %s" % qr.error)
		return null

	module_px = maxi(1, module_px)
	quiet_zone = maxi(0, quiet_zone)
	var size: int = qr.size
	var span := size + quiet_zone * 2
	var px := span * module_px

	var img := Image.create(px, px, false, Image.FORMAT_RGBA8)
	img.fill(light)
	var modules: Array = qr.modules
	for r in size:
		var row: Array = modules[r]
		for c in size:
			if row[c]:
				img.fill_rect(
					Rect2i((c + quiet_zone) * module_px, (r + quiet_zone) * module_px, module_px, module_px),
					dark
				)
	return img

## Convenience wrapper around `encode_to_image()` for handing straight to a
## [TextureRect] or [Sprite2D]. Uses nearest-neighbour filtering implicitly by
## rendering at module resolution — scale the node up, never the image.
static func encode_to_texture(
	text: String,
	ec_level: String = "M",
	module_px: int = 8,
	quiet_zone: int = 4,
	dark: Color = Color.BLACK,
	light: Color = Color.WHITE
) -> ImageTexture:
	var img := encode_to_image(text, ec_level, module_px, quiet_zone, dark, light)
	if img == null:
		return null
	return ImageTexture.create_from_image(img)

# === Data encoding ===

static func _data_capacity(version: int, ec_level: String) -> int:
	var spec: Array = _BLOCKS[version][ec_level]
	var total := 0
	for group in spec[1]:
		total += group[0] * group[1]
	return total

static func _pick_version(byte_len: int, ec_level: String) -> int:
	for version in range(1, _MAX_VERSION + 1):
		# Mode indicator (4 bits) + character count indicator + payload.
		var count_bits := 8 if version < 10 else 16
		var needed := 4 + count_bits + byte_len * 8
		if needed <= _data_capacity(version, ec_level) * 8:
			return version
	return 0

## Build the final interleaved codeword stream: byte-mode payload, padding,
## Reed-Solomon parity per block, then data-then-EC interleaving per §8.6.
static func _build_codewords(data: PackedByteArray, version: int, ec_level: String) -> PackedByteArray:
	var capacity := _data_capacity(version, ec_level)
	var bits := _BitWriter.new()
	bits.write(0b0100, 4)                                  # byte mode
	bits.write(data.size(), 8 if version < 10 else 16)     # character count
	for b in data:
		bits.write(b, 8)

	# Terminator: up to four 0 bits, truncated if the symbol is nearly full.
	bits.write(0, mini(4, capacity * 8 - bits.length()))
	bits.pad_to_byte()
	# Alternating pad codewords until the data capacity is exactly filled.
	var pads := [0xEC, 0x11]
	var i := 0
	while bits.length() < capacity * 8:
		bits.write(pads[i % 2], 8)
		i += 1

	var payload := bits.to_bytes()

	# Split into blocks, RS-encode each.
	var spec: Array = _BLOCKS[version][ec_level]
	var ec_per_block: int = spec[0]
	var data_blocks := []
	var ec_blocks := []
	var offset := 0
	for group in spec[1]:
		for _b in group[0]:
			var block := payload.slice(offset, offset + group[1])
			offset += group[1]
			data_blocks.append(block)
			ec_blocks.append(_rs_encode(block, ec_per_block))

	# Interleave: column-major across blocks, data first then EC (§8.6).
	var out := PackedByteArray()
	var longest := 0
	for b in data_blocks:
		longest = maxi(longest, b.size())
	for idx in longest:
		for b in data_blocks:
			if idx < b.size():
				out.append(b[idx])
	for idx in ec_per_block:
		for b in ec_blocks:
			out.append(b[idx])
	return out

# === Reed-Solomon over GF(256), primitive polynomial 0x11D ===

static func _gf_mul(a: int, b: int) -> int:
	var result := 0
	var aa := a
	var bb := b
	while bb > 0:
		if bb & 1:
			result ^= aa
		bb >>= 1
		aa <<= 1
		if aa & 0x100:
			aa ^= 0x11D
	return result

## Generator polynomial of degree [param degree]: (x - a^0)(x - a^1)…
## Returned highest-degree-coefficient first, so element 0 is the leading 1
## and elements 1..degree are what the remainder loop below divides by.
static func _rs_generator(degree: int) -> PackedByteArray:
	var poly := PackedByteArray([1])
	var root := 1
	for _i in degree:
		# Multiply poly by (x - root).
		var next := PackedByteArray()
		next.resize(poly.size() + 1)
		for j in poly.size():
			# Coefficients run highest-degree first, so multiplying by x is a
			# shift into the same index and the constant term lands one along.
			next[j] ^= poly[j]
			next[j + 1] ^= _gf_mul(poly[j], root)
		poly = next
		root = _gf_mul(root, 2)
	return poly

static func _rs_encode(data: PackedByteArray, ec_len: int) -> PackedByteArray:
	var gen := _rs_generator(ec_len)
	var rem := PackedByteArray()
	rem.resize(ec_len)
	for b in data:
		var factor := b ^ rem[0]
		for i in ec_len - 1:
			rem[i] = rem[i + 1]
		rem[ec_len - 1] = 0
		for i in ec_len:
			rem[i] ^= _gf_mul(gen[i + 1], factor)
	return rem

# === Module placement ===

static func _set_function(modules: Array, reserved: Array, row: int, col: int, dark: bool, size: int) -> void:
	if row < 0 or row >= size or col < 0 or col >= size:
		return
	modules[row][col] = dark
	reserved[row][col] = true

static func _draw_function_patterns(modules: Array, reserved: Array, version: int, size: int) -> void:
	# Timing patterns run the full width/height on row 6 and column 6.
	for i in size:
		_set_function(modules, reserved, 6, i, i % 2 == 0, size)
		_set_function(modules, reserved, i, 6, i % 2 == 0, size)

	# Finder patterns (plus their separators) at three corners.
	_draw_finder(modules, reserved, 3, 3, size)
	_draw_finder(modules, reserved, 3, size - 4, size)
	_draw_finder(modules, reserved, size - 4, 3, size)

	# Alignment patterns, skipping the three that would collide with finders.
	if _ALIGN.has(version):
		var pos: Array = _ALIGN[version]
		var last := pos.size() - 1
		for a in pos.size():
			for b in pos.size():
				var is_corner := (a == 0 and b == 0) or (a == 0 and b == last) or (a == last and b == 0)
				if not is_corner:
					_draw_alignment(modules, reserved, pos[a], pos[b], size)

	# Reserve the format-information areas; the values are written later, once
	# the mask is chosen. Index 6 is skipped in both strips: that cell belongs
	# to the timing pattern, which is already drawn and must not be blanked.
	for i in 9:
		if i == 6:
			continue
		_set_function(modules, reserved, 8, i, false, size)
		_set_function(modules, reserved, i, 8, false, size)
	for i in 8:
		_set_function(modules, reserved, 8, size - 1 - i, false, size)
		_set_function(modules, reserved, size - 1 - i, 8, false, size)
	# The dark module is fixed by the spec and never masked.
	_set_function(modules, reserved, size - 8, 8, true, size)

	# Version information blocks (versions 7+).
	if _VERSION_INFO.has(version):
		var bits: int = _VERSION_INFO[version]
		for i in 18:
			var bit := (bits >> i) & 1 == 1
			var a := size - 11 + i % 3
			var b := i / 3
			_set_function(modules, reserved, b, a, bit, size)
			_set_function(modules, reserved, a, b, bit, size)

static func _draw_finder(modules: Array, reserved: Array, row: int, col: int, size: int) -> void:
	# Chebyshev distance from the centre gives the concentric rings directly;
	# ring 2 is the light gap, ring 4 is the separator.
	for dr in range(-4, 5):
		for dc in range(-4, 5):
			var dist := maxi(absi(dr), absi(dc))
			_set_function(modules, reserved, row + dr, col + dc, dist != 2 and dist != 4, size)

static func _draw_alignment(modules: Array, reserved: Array, row: int, col: int, size: int) -> void:
	for dr in range(-2, 3):
		for dc in range(-2, 3):
			_set_function(modules, reserved, row + dr, col + dc, maxi(absi(dr), absi(dc)) != 1, size)

## Lay the codeword stream into the symbol: two-module-wide columns walked
## right to left, alternating upward and downward, skipping function modules.
static func _draw_codewords(modules: Array, reserved: Array, data: PackedByteArray, size: int) -> void:
	var bit_index := 0
	var total_bits := data.size() * 8
	var right := size - 1
	while right >= 1:
		if right == 6:
			right = 5  # the vertical timing column carries no data
		for vert in size:
			for j in 2:
				var col := right - j
				var upward := ((right + 1) & 2) == 0
				var row := (size - 1 - vert) if upward else vert
				if not reserved[row][col] and bit_index < total_bits:
					modules[row][col] = ((data[bit_index >> 3] >> (7 - (bit_index & 7))) & 1) == 1
					bit_index += 1
		right -= 2

static func _apply_mask(modules: Array, reserved: Array, mask: int, size: int) -> void:
	for r in size:
		for c in size:
			if reserved[r][c]:
				continue
			var invert := false
			match mask:
				0: invert = (r + c) % 2 == 0
				1: invert = r % 2 == 0
				2: invert = c % 3 == 0
				3: invert = (r + c) % 3 == 0
				4: invert = (r / 2 + c / 3) % 2 == 0
				5: invert = (r * c) % 2 + (r * c) % 3 == 0
				6: invert = ((r * c) % 2 + (r * c) % 3) % 2 == 0
				7: invert = ((r + c) % 2 + (r * c) % 3) % 2 == 0
			if invert:
				modules[r][c] = not modules[r][c]

static func _draw_format_bits(modules: Array, reserved: Array, ec_level: String, mask: int, size: int) -> void:
	# 5 data bits (2 EC level + 3 mask) extended to 15 by BCH(15,5), then
	# XORed with 0x5412 so an all-zero format never yields a blank region.
	var data: int = (_EC_FORMAT_BITS[ec_level] << 3) | mask
	var rem := data
	for _i in 10:
		rem = (rem << 1) ^ ((rem >> 9) * 0x537)
	var bits := ((data << 10) | rem) ^ 0x5412

	# Copy 1 — wrapped around the top-left finder.
	for i in 6:
		_set_function(modules, reserved, i, 8, _bit(bits, i), size)
	_set_function(modules, reserved, 7, 8, _bit(bits, 6), size)
	_set_function(modules, reserved, 8, 8, _bit(bits, 7), size)
	_set_function(modules, reserved, 8, 7, _bit(bits, 8), size)
	for i in range(9, 15):
		_set_function(modules, reserved, 8, 14 - i, _bit(bits, i), size)

	# Copy 2 — split between the other two finders, so a symbol survives
	# damage to any one corner.
	for i in 8:
		_set_function(modules, reserved, 8, size - 1 - i, _bit(bits, i), size)
	for i in range(8, 15):
		_set_function(modules, reserved, size - 15 + i, 8, _bit(bits, i), size)
	_set_function(modules, reserved, size - 8, 8, true, size)

static func _bit(value: int, index: int) -> bool:
	return ((value >> index) & 1) == 1

# === Mask penalty scoring (ISO/IEC 18004 §8.8.2) ===

static func _penalty(modules: Array, size: int) -> int:
	var score := 0

	# Rule 1: runs of five or more same-coloured modules in a row or column.
	for i in size:
		score += _line_penalty(modules, size, i, true)
		score += _line_penalty(modules, size, i, false)

	# Rule 2: every 2x2 block of one colour.
	for r in size - 1:
		for c in size - 1:
			var v: bool = modules[r][c]
			if v == modules[r][c + 1] and v == modules[r + 1][c] and v == modules[r + 1][c + 1]:
				score += 3

	# Rule 3: the 1:1:3:1:1 finder-lookalike pattern with four light modules
	# on either side, in either orientation.
	for r in size:
		for c in size:
			if c + 10 < size and _matches_finder_like(modules, r, c, true):
				score += 40
			if r + 10 < size and _matches_finder_like(modules, r, c, false):
				score += 40

	# Rule 4: deviation of the dark-module proportion from 50%. The penalty is
	# 10 per 5% of drift, i.e. the smallest k >= 0 with the dark ratio inside
	# 50% +/- 5(k+1). `size` is always odd, so the numerator is never zero and
	# k never goes negative.
	var dark := 0
	for r in size:
		for c in size:
			if modules[r][c]:
				dark += 1
	var total := size * size
	var k := (absi(dark * 20 - total * 10) + total - 1) / total - 1
	score += k * 10

	return score

static func _line_penalty(modules: Array, size: int, index: int, horizontal: bool) -> int:
	var score := 0
	var run := 1
	var prev: bool = modules[index][0] if horizontal else modules[0][index]
	for i in range(1, size):
		var cur: bool = modules[index][i] if horizontal else modules[i][index]
		if cur == prev:
			run += 1
		else:
			if run >= 5:
				score += 3 + (run - 5)
			run = 1
			prev = cur
	if run >= 5:
		score += 3 + (run - 5)
	return score

const _FINDER_LIKE := [true, false, true, true, true, false, true, false, false, false, false]

static func _matches_finder_like(modules: Array, row: int, col: int, horizontal: bool) -> bool:
	# The pattern is scored in both directions, so check it forwards and
	# reversed from this origin.
	var forward := true
	var backward := true
	for i in 11:
		var v: bool = modules[row][col + i] if horizontal else modules[row + i][col]
		if v != _FINDER_LIKE[i]:
			forward = false
		if v != _FINDER_LIKE[10 - i]:
			backward = false
		if not forward and not backward:
			return false
	return forward or backward

# === Bit writer ===

class _BitWriter extends RefCounted:
	var _bits: PackedByteArray = PackedByteArray()

	func write(value: int, count: int) -> void:
		for i in range(count - 1, -1, -1):
			_bits.append((value >> i) & 1)

	func length() -> int:
		return _bits.size()

	func pad_to_byte() -> void:
		while _bits.size() % 8 != 0:
			_bits.append(0)

	func to_bytes() -> PackedByteArray:
		var out := PackedByteArray()
		var i := 0
		while i < _bits.size():
			var b := 0
			for j in 8:
				b = (b << 1) | _bits[i + j]
			out.append(b)
			i += 8
		return out
