extends Node3D
## Robot visual adapter exposing the same interface as the previous human avatar.
var animator: AnimationPlayer
var model: Node3D
var base_scale := Vector3.ONE
var mounted := false
var clip := ""

func setup(_variant := 0, _female := false, _identity := "robot") -> void:
	var scene := load("res://town/vbot.glb") as PackedScene
	if scene == null:
		push_error("SCRAPLAND robot model is missing: res://town/vbot.glb")
		return
	model = scene.instantiate() as Node3D
	model.name = "RobotModel"
	model.rotation.y = PI
	add_child(model)
	base_scale = Vector3.ONE * 1.15
	model.scale = base_scale
	animator = AnimationPlayer.new()
	animator.name = "AnimationPlayer"
	add_child(animator)
	var library := AnimationLibrary.new()
	for animation_name in ["idle", "walk", "run", "jump_air", "jump_start", "land", "seated", "sit", "talk", "death", "fold_arms", "heavy_punch"]:
		var animation := Animation.new()
		animation.length = 1.0
		if animation_name in ["idle", "walk", "run", "seated", "sit", "talk", "fold_arms"]:
			animation.loop_mode = Animation.LOOP_LINEAR
		library.add_animation(animation_name, animation)
	animator.add_animation_library("", library)
	play("idle")

func play(animation: String, _blend := 0.16) -> void:
	clip = animation
	if is_instance_valid(animator) and animator.has_animation(animation):
		animator.play(animation)

func mount(cabin: Node3D, anchor: Vector3, facing := PI, compact := false) -> void:
	if get_parent() != cabin:
		reparent(cabin, false)
	mounted = true
	position = anchor
	rotation = Vector3(0, facing, 0)
	if is_instance_valid(model):
		model.scale = base_scale * (0.9 if compact else 1.0)
	play("seated", 0.0)

func dismount(actor: Node3D) -> void:
	if get_parent() != actor:
		reparent(actor, false)
	mounted = false
	position = Vector3.ZERO
	rotation = Vector3.ZERO
	if is_instance_valid(model):
		model.scale = base_scale
	play("idle", 0.0)

func impact() -> void:
	# Visual impact effects can be added without changing the player controller.
	pass
