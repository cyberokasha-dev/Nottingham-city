extends Node3D
## Lightweight visible autonomous robot; economic work is resolved by the simulation.
var robot_id := ""
var faction_id := ""
var job := "idle"
var simulation: Node
var home := Vector3.ZERO
var worksite := Vector3.ZERO
var target := Vector3.ZERO
var phase := 0
var speed := 2.6
var visual: Node3D

func configure(record: Dictionary, owner_simulation: Node, base_position: Vector3, deposit_position: Vector3) -> void:
	robot_id = str(record.get("id", "robot"))
	faction_id = str(record.get("faction", "system"))
	job = str(record.get("job", "idle"))
	simulation = owner_simulation
	home = base_position
	worksite = deposit_position
	global_position = base_position + Vector3(float(hash(robot_id) % 5) - 2.0, 0, 2.5)
	target = worksite if job == "collector" else home
	var packed := load("res://town/vbot.glb") as PackedScene
	if packed != null:
		visual = packed.instantiate() as Node3D
		visual.scale = Vector3.ONE * 0.95
		visual.rotation.y = PI
		add_child(visual)

func _process(delta: float) -> void:
	if phase == 0 and job == "collector" and global_position.distance_to(worksite) < 3.0:
		phase = 1
		target = home
	elif phase == 1 and global_position.distance_to(home) < 3.0:
		phase = 0
		target = worksite
	var direction := target - global_position
	direction.y = 0
	if direction.length() > 0.8:
		global_position += direction.normalized() * speed * delta
		if visual != null:
			visual.rotation.y = atan2(-direction.x, -direction.z)
