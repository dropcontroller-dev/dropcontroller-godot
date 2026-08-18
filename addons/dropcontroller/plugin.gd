@tool
extends EditorPlugin

## Present so the addon can be installed from the Godot Asset Library, which
## expects a plugin.cfg + script pair.
##
## The SDK itself needs nothing from the editor: DropController,
## DropControllerRoom, DropControllerQR, DropControllerJoinCard and
## DropControllerAvatar are all registered by Godot's `class_name` globals and
## are usable whether or not this plugin is enabled.
