extends Node3D
## A finite, interactable material deposit in the open world.
var game: Node
var simulation: Node
var deposit_id := ""
var marker: Label3D
var refresh_clock := 0.0

func _ready() -> void:
	add_to_group("city_activities")
	var pedestal := MeshInstance3D.new()
	var pad := CylinderMesh.new()
	pad.top_radius = 3.8
	pad.bottom_radius = 4.2
	pad.height = 0.28
	pedestal.mesh = pad
	pedestal.position.y = 0.12
	pedestal.material_override = _material(Color("303a40"))
	add_child(pedestal)
	var pile := MeshInstance3D.new()
	var heap := SphereMesh.new()
	heap.radius = 2.4
	heap.height = 2.1
	heap.radial_segments = 9
	heap.rings = 5
	pile.mesh = heap
	pile.position = Vector3(0, 1.35, 0)
	pile.material_override = _material(_deposit_color())
	add_child(pile)
	marker = Label3D.new()
	marker.position = Vector3(0, 4.0, 0)
	marker.font_size = 28
	marker.pixel_size = 0.012
	marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	marker.modulate = Color("e8eee9")
	add_child(marker)
	_refresh_label()

func _material(color: Color) -> StandardMaterial3D:
	var result := StandardMaterial3D.new()
	result.albedo_color = color
	result.roughness = 0.94
	return result

func _deposit_color() -> Color:
	if not is_instance_valid(simulation):
		return Color("89908c")
	var record: Dictionary = simulation.get_deposit(deposit_id)
	match str(record.get("resource", "")):
		"copper": return Color("b87840")
		"electronic_components": return Color("668c98")
		"steel": return Color("9da5a8")
		_: return Color("686b68")

func _refresh_label() -> void:
	if not is_instance_valid(simulation):
		return
	var record: Dictionary = simulation.get_deposit(deposit_id)
	var title := str(record.get("name", "RESOURCE SITE"))
	marker.text = "%s\nE  COLLECT  •  %s LEFT" % [title.to_upper(), str(record.get("quantity", 0))]

func nearest(person: Node3D) -> Dictionary:
	if person.global_position.distance_to(global_position) > 6.5:
		return {}
	return {"title": "collect materials from " + deposit_id.replace("_", " ")}

func use(person: Node3D) -> void:
	if not nearest(person).is_empty() and is_instance_valid(simulation):
		var result: Dictionary = simulation.collect_resources("player", deposit_id, 12)
		if bool(result.get("ok", false)):
			person._notify("Collected %d %s." % [int(result.get("amount", 0)), str(result.get("resource", "")).replace("_", " ")])
		else:
			person._notify(str(result.get("message", "No materials available here.")))
		_refresh_label()

func _process(delta: float) -> void:
	refresh_clock += delta
	if refresh_clock >= 2.0:
		refresh_clock = 0.0
		_refresh_label()
