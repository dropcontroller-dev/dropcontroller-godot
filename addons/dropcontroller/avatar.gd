class_name DropControllerAvatar extends RefCounted

## Deterministic SVG avatar generator. Mirrors the phone's rendering
## so your game can draw the same avatar next to a player's score.
##
## Given the same (style, seed) pair across JS / Godot / any future SDK,
## the SVG output is visually identical — FNV-1a hash + Mulberry32 PRNG
## produce the same stream of bytes in every language.
##
## The SDK returns SVG strings, not textures, so the caller decides how
## to render. A simple path is to feed the SVG to a third-party
## SVG-to-texture addon; for pixel/rings/shards styles you could also
## render to an Image directly in GDScript, but for v0 the SVG output
## matches parity with other SDKs.

const STYLES := ["initials", "pixels", "rings", "shards"]

static func is_valid_style(s: String) -> bool:
	return STYLES.has(s)

## Render an avatar as an SVG string. `display_name` is only read by
## the "initials" style.
static func render_svg(style: String, seed: String, display_name: String = "") -> String:
	match style:
		"pixels":
			return _avatar_pixels(seed)
		"rings":
			return _avatar_rings(seed)
		"shards":
			return _avatar_shards(seed)
		_:
			return _avatar_initials(seed, display_name)

## Convenience for HTML / texture-loader usage: a data URL that any
## SVG-consuming context can accept.
static func render_data_url(style: String, seed: String, display_name: String = "") -> String:
	return "data:image/svg+xml;utf8," + render_svg(style, seed, display_name).uri_encode()

## Render the avatar for a Player dictionary (as supplied to
## `player_joined`), falling back to a deterministic "initials" avatar
## seeded by the session id for guests who joined without a profile.
## Game UI code never needs to branch on profile presence.
static func render_player_svg(player: Dictionary) -> String:
	var profile = player.get("profile", null)
	if profile is Dictionary:
		return render_svg(
			String(profile.get("avatarStyle", "initials")),
			String(profile.get("avatarSeed", "")),
			String(profile.get("displayName", ""))
		)
	return render_svg("initials", String(player.get("id", "")), String(player.get("name", "")))

static func render_player_data_url(player: Dictionary) -> String:
	return "data:image/svg+xml;utf8," + render_player_svg(player).uri_encode()

# === Style renderers ===

static func _avatar_initials(seed: String, display_name: String) -> String:
	var prng := _prng(_hash32(seed))
	var hue := int(prng.call() * 360.0)
	var bg := "hsl(%d 70%% 45%%)" % hue
	var accent := "hsl(%d 70%% 60%%)" % ((hue + 30) % 360)
	var letters := _initials_of(display_name)
	if letters == "":
		letters = "?"
	var font_size := 42 if letters.length() > 1 else 56
	var inner := '<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1">'
	inner += '<stop offset="0%%" stop-color="%s" />' % bg
	inner += '<stop offset="100%%" stop-color="%s" />' % accent
	inner += '</linearGradient></defs>'
	inner += '<rect width="100" height="100" fill="url(#g)" />'
	inner += '<text x="50" y="50" dy="0.35em" text-anchor="middle" fill="white" '
	inner += 'font-family="system-ui, -apple-system, sans-serif" font-weight="700" '
	inner += 'font-size="%d">%s</text>' % [font_size, _escape_xml(letters)]
	return _svg_wrap(inner)

static func _avatar_pixels(seed: String) -> String:
	var prng := _prng(_hash32(seed))
	var hue := int(prng.call() * 360.0)
	var bg := "hsl(%d 30%% 18%%)" % hue
	var fg := "hsl(%d 70%% 60%%)" % ((hue + 180) % 360)
	var inner := '<rect width="100" height="100" fill="%s" />' % bg
	# 5×5 grid, left-3-cols mirrored to the right to feel face-like.
	for y in 5:
		for x in 3:
			if prng.call() > 0.5:
				var size := 20
				inner += '<rect x="%d" y="%d" width="%d" height="%d" fill="%s" />' % [x * size, y * size, size, size, fg]
				if x < 2:
					inner += '<rect x="%d" y="%d" width="%d" height="%d" fill="%s" />' % [(4 - x) * size, y * size, size, size, fg]
	return _svg_wrap(inner)

static func _avatar_rings(seed: String) -> String:
	var prng := _prng(_hash32(seed))
	var base_hue := int(prng.call() * 360.0)
	var bg := "hsl(%d 35%% 20%%)" % base_hue
	var c1 := "hsl(%d 70%% 55%%)" % base_hue
	var c2 := "hsl(%d 70%% 60%%)" % ((base_hue + 40) % 360)
	var c3 := "hsl(%d 70%% 65%%)" % ((base_hue + 80) % 360)
	var r1 := 44
	var r2: float = 30.0 + prng.call() * 8.0
	var r3: float = 14.0 + prng.call() * 8.0
	var inner := '<rect width="100" height="100" fill="%s" />' % bg
	inner += '<circle cx="50" cy="50" r="%d" fill="%s" />' % [r1, c1]
	inner += '<circle cx="50" cy="50" r="%.2f" fill="%s" />' % [r2, c2]
	inner += '<circle cx="50" cy="50" r="%.2f" fill="%s" />' % [r3, c3]
	return _svg_wrap(inner)

static func _avatar_shards(seed: String) -> String:
	var prng := _prng(_hash32(seed))
	var base_hue := int(prng.call() * 360.0)
	var bg := "hsl(%d 30%% 22%%)" % base_hue
	var inner := '<rect width="100" height="100" fill="%s" />' % bg
	inner += _triangle("0,0 100,0 50,50", base_hue + 0)
	inner += _triangle("100,0 100,100 50,50", base_hue + 60)
	inner += _triangle("100,100 0,100 50,50", base_hue + 120)
	inner += _triangle("0,100 0,0 50,50", base_hue + 180)
	return _svg_wrap(inner)

static func _triangle(points: String, hue: int) -> String:
	return '<polygon points="%s" fill="hsl(%d 70%% 55%%)" />' % [points, hue % 360]

# === Internals ===

static func _svg_wrap(inner: String) -> String:
	return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="100" height="100">' + inner + '</svg>'

static func _initials_of(name: String) -> String:
	var parts := name.strip_edges().split(" ", false)
	if parts.size() == 0:
		return ""
	if parts.size() == 1:
		return parts[0].substr(0, 2).to_upper()
	var first := parts[0].substr(0, 1) if parts[0].length() > 0 else ""
	var last := parts[parts.size() - 1].substr(0, 1) if parts[parts.size() - 1].length() > 0 else ""
	return (first + last).to_upper()

static func _escape_xml(s: String) -> String:
	var out := s
	out = out.replace("&", "&amp;")
	out = out.replace("<", "&lt;")
	out = out.replace(">", "&gt;")
	out = out.replace('"', "&quot;")
	out = out.replace("'", "&apos;")
	return out

# FNV-1a over the UTF-8 bytes. Matches the JS SDK byte-for-byte so the
# same seed produces identical visuals across engines.
static func _hash32(s: String) -> int:
	var h := 2166136261
	var bytes := s.to_utf8_buffer()
	for b in bytes:
		h = (h ^ b) & 0xffffffff
		h = (h * 16777619) & 0xffffffff
	return h

# Mulberry32 PRNG. Returns a Callable that yields floats in [0, 1).
# Faithful port of the JS implementation — same sequence for same seed.
static func _prng(seed: int) -> Callable:
	var state := [seed & 0xffffffff]
	return func() -> float:
		state[0] = (state[0] + 0x6d2b79f5) & 0xffffffff
		var a: int = state[0]
		var t0: int = ((a ^ (a >> 15)) * (1 | a)) & 0xffffffff
		var t1: int = (((t0 + (((t0 ^ (t0 >> 7)) * (61 | t0)) & 0xffffffff)) & 0xffffffff) ^ t0) & 0xffffffff
		return float((t1 ^ (t1 >> 14)) & 0xffffffff) / 4294967296.0
