extends Node3D
## A real interaction point that transfers faction electricity into the controlled robot battery.
var game: Node
var simulation: Node

func _ready() -> void:
	add_to_group("city_activities")
	var dark := _material(Color("283940"), 0.4)
	var glow := _material(Color("58c8b2"), 0.25, true)
	var base := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 1.5
	cylinder.bottom_radius = 2.0
	cylinder.height = 0.45
	base.mesh = cylinder
	base.position.y = 0.22
	base.material_override = dark
	add_child(base)
	var column := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.75, 2.5, 0.75)
	column.mesh = box
	column.position.y = 1.65
	column.material_override = glow
	add_child(column)
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 1.8
	torus.outer_radius = 2.05
	ring.mesh = torus
	ring.position.y = 0.55
	ring.material_override = glow
	add_child(ring)
	var label := Label3D.new()
	label.text = "ROBOT CHARGING\nE  RECHARGE"
	label.position = Vector3(0, 3.8, 0)
	label.font_size = 27
	label.pixel_size = 0.012
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	add_child(label)

func _material(color: Color, metallic: float, emission := false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.6
	material.metallic = metallic
	if emission:
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = 1.1
	return material

func nearest(person: Node3D) -> Dictionary:
	if person.global_position.distance_to(global_position) > 7.0:
		return {}
	return {"title": "recharge the controlled robot"}

func use(person: Node3D) -> void:
	if nearest(person).is_empty() or not is_instance_valid(simulation):
		return
	if simulation.charge_robot("player-robot-001", 35.0):
		person._notify("Robot battery recharged using faction energy.")
	else:
		person._notify(str(simulation.last_error))
