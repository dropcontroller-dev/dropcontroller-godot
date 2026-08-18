extends SceneTree
## A room that never reached _init_with must survive being freed.
func _initialize() -> void:
	var r := DropControllerRoom.new()
	r.close()          # must not crash on a null socket
	r.close()          # idempotent
	r.free()           # PREDELETE -> close() again
	print("lifecycle: OK")
	quit(0)
