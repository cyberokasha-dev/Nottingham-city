extends Node3D
## World-space industrial landmarks and finite collection sites for SCRAPLAND.
const GROUND_Y := -5.12
const GEOMETRY = preload("res://transport/geometry.gd")
var game: Node
var simulation: Node
var resource_nodes: Array[Node3D] = []

func _ready() -> void:
	_build_scrapyard()
	_build_player_industrial_yard()
	_build_system_headquarters()
	_build_logistics_markers()
	_spawn_resource_sites()
	_spawn_existing_facilities()

func _material(color: Color, metallic := 0.0) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.86
	material.metallic = metallic
	return material

func _box(parent: Node3D, point: Vector3, dimensions: Vector3, material: Material, solid := false) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = dimensions
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.material_override = material
	instance.position = point
	parent.add_child(instance)
	if solid:
		var body := StaticBody3D.new()
		var collision := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = dimensions
		collision.shape = shape
		body.position = point
		body.add_child(collision)
		parent.add_child(body)
	return instance

func _label(parent: Node3D, value: String, point: Vector3, color := Color("e3e8e5")) -> void:
	var label := Label3D.new()
	label.text = value
	label.position = point
	label.font_size = 42
	label.pixel_size = 0.014
	label.outline_size = 8
	label.modulate = color
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	parent.add_child(label)

func _build_scrapyard() -> void:
	var centre := Vector3(-300, GROUND_Y, -350)
	var steel := _material(Color("3c4649"), 0.45)
	var rust := _material(Color("87583d"), 0.25)
	var bright := _material(Color("b37b4d"), 0.3)
	var ground := _box(self, centre + Vector3(0, 0.08, 0), Vector3(155, 0.18, 125), steel)
	ground.name = "IndustrialScrapyardGround"
	for row in range(5):
		for column in range(7):
			var x := -62.0 + float(column) * 19.0
			var z := -43.0 + float(row) * 21.0
			var height := 2.0 + float((row * 7 + column * 3) % 5) * 0.65
			var material: Material = bright if (row + column) % 4 == 0 else rust
			_box(self, centre + Vector3(x, height * 0.5, z), Vector3(7.5, height, 5.2), material)
	for index in range(12):
		var x := -52.0 + float(index % 4) * 35.0
		var z := 47.0 + float(index / 4) * 13.0
		var pile := MeshInstance3D.new()
		var mesh := SphereMesh.new()
		mesh.radius = 5.0 + float(index % 3)
		mesh.height = 4.8 + float(index % 3)
		mesh.radial_segments = 10
		mesh.rings = 6
		pile.mesh = mesh
		pile.position = centre + Vector3(x, 2.1, z)
		pile.material_override = rust if index % 2 == 0 else steel
		add_child(pile)
	_label(self, "INDUSTRIAL SCRAPYARD  /  MATERIAL RECOVERY", centre + Vector3(0, 12, -57))

func _build_player_industrial_yard() -> void:
	var origin := Vector3(-180, GROUND_Y, -350)
	var dark := _material(Color("26363d"), 0.5)
	var trim := _material(Color("65b9aa"), 0.35)
	var floor := _box(self, origin + Vector3(0, 0.07, 0), Vector3(105, 0.14, 82), dark)
	floor.name = "PlayerIndustrialYard"
	for x in [-43.0, 43.0]:
		for z in [-32.0, 32.0]:
			_box(self, origin + Vector3(x, 6.0, z), Vector3(1.8, 12.0, 1.8), trim, true)
	for z in [-32.0, 32.0]:
		_box(self, origin + Vector3(0, 1.0, z), Vector3(86, 0.35, 1.2), trim)
	_box(self, origin + Vector3(0, 7.4, -32), Vector3(88, 0.5, 2.0), trim)
	_label(self, "PLAYER FACTION  /  INDUSTRIAL EXPANSION YARD", origin + Vector3(0, 11, -42), Color("8fe0cf"))

func _build_system_headquarters() -> void:
	var origin := Vector3(365, GROUND_Y, -345)
	var dark := _material(Color("39383e"), 0.5)
	var trim := _material(Color("d09b66"), 0.4)
	_box(self, origin + Vector3(0, -0.08, 0), Vector3(100, 0.14, 82), dark)
	for x in [-42.0, 42.0]:
		for z in [-32.0, 32.0]:
			_box(self, origin + Vector3(x, 5.5, z), Vector3(2, 11, 2), trim, true)
	_box(self, origin + Vector3(0, 1.0, -32), Vector3(84, 0.35, 1.4), trim)
	_box(self, origin + Vector3(0, 1.0, 32), Vector3(84, 0.35, 1.4), trim)
	_label(self, "SYSTEM FACTION  /  AUTONOMOUS HQ", origin + Vector3(0, 12, -43), Color("e1b37e"))

func _build_logistics_markers() -> void:
	var charger := preload("res://scrapland/charging_station.gd").new()
	charger.game = game
	charger.simulation = simulation
	charger.position = Vector3(-15, GROUND_Y, -342)
	add_child(charger)
	var material := _material(Color("77878a"), 0.2)
	for point in [Vector3(-150, GROUND_Y, -350), Vector3(180, GROUND_Y, -345), Vector3(0, GROUND_Y, 180)]:
		_box(self, point + Vector3(0, 0.02, 0), Vector3(16, 0.08, 7), material)
		var arrow := GEOMETRY.label(self, "LOGISTICS ROUTE", point + Vector3(0, 0.3, -4), 18)
		arrow.modulate = Color("c5d0cb")

func _spawn_existing_facilities() -> void:
	for building in simulation.state.get("buildings", []):
		if str(building.get("kind", "")) == "generator":
			spawn_generator(building)

func spawn_generator(building: Dictionary) -> void:
	var identifier := str(building.get("id", "generator"))
	var node_name := "IndustrialGenerator_" + identifier
	if has_node(node_name):
		return
	var coordinates: Array = building.get("position", [-180, -350])
	var node := Node3D.new()
	node.name = node_name
	node.position = Vector3(float(coordinates[0]), GROUND_Y, float(coordinates[1]))
	add_child(node)
	var faction_id := str(building.get("faction", "player"))
	var dark := _material(Color("26343a"), 0.55)
	var trim := _material(Color("65b9aa") if faction_id == "player" else Color("d09b66"), 0.45)
	_box(node, Vector3(0, 0.35, 0), Vector3(10, 0.7, 10), dark, true)
	_box(node, Vector3(0, 3.4, 0), Vector3(4.8, 6.2, 4.8), trim, true)
	_box(node, Vector3(0, 6.8, 0), Vector3(6.4, 0.45, 6.4), dark)
	for side in [-1.0, 1.0]:
		_box(node, Vector3(side * 3.3, 1.4, 0), Vector3(1.3, 1.8, 1.3), trim)
	_label(node, "GENERATOR  /  " + faction_id.to_upper(), Vector3(0, 8.0, -5), Color("d9e6e0"))

func _spawn_resource_sites() -> void:
	for record in simulation.get_deposits():
		var site := preload("res://scrapland/resource_site.gd").new()
		site.name = "Deposit_" + str(record.get("id", "unknown"))
		site.deposit_id = str(record.get("id", ""))
		site.game = game
		site.simulation = simulation
		site.position = Vector3(float(record.position[0]), GROUND_Y, float(record.position[1]))
		add_child(site)
		resource_nodes.append(site)
