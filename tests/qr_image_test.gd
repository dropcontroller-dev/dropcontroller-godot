extends SceneTree
## Renders through the public encode_to_image() path and writes a PNG, so the
## image/texture helpers are covered too, not just the module grid.
func _initialize() -> void:
	var url := "https://usedropcontroller.dev/play?c=ABCD"
	var img := DropControllerQR.encode_to_image(url, "M", 8, 4)
	if img == null:
		printerr("encode_to_image returned null")
		quit(1)
		return
	var out := "user://qr_image_test.png"
	img.save_png(out)
	print("wrote %s (%dx%d) for %s" % [ProjectSettings.globalize_path(out), img.get_width(), img.get_height(), url])
	quit(0)
