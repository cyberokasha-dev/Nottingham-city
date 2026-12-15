extends Node3D
## Compatibility adapter: robots use status messages rather than human dialogue.
var actor: Node
var voice_set := ""
var ambient_enabled := false

func event(_event_name: String) -> void:
	pass

func stop() -> void:
	pass
