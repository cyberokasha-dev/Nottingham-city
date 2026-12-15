extends CanvasLayer
## Compact in-world status and construction controls; the 3D world remains the main view.
var game: Node
var root: Control
var status_label: Label
var notice_label: Label
var activity_label: Label
var clock := 0.0
var action_panel: PanelContainer

func _ready() -> void:
	layer = 25
	root = Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	var top := PanelContainer.new()
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_left = 12
	top.offset_top = 12
	top.offset_right = -12
	top.offset_bottom = 72
	root.add_child(top)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 20)
	top.add_child(row)
	status_label = Label.new()
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label.add_theme_font_size_override("font_size", 13)
	row.add_child(status_label)

	action_panel = PanelContainer.new()
	action_panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	action_panel.offset_left = -282
	action_panel.offset_top = -160
	action_panel.offset_right = -14
	action_panel.offset_bottom = -14
	root.add_child(action_panel)
	var actions := VBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	action_panel.add_child(actions)
	var title := Label.new()
	title.text = "FACTION OPERATIONS"
	title.add_theme_font_size_override("font_size", 15)
	actions.add_child(title)
	_add_action(actions, "BUILD GENERATOR", _build_generator)
	_add_action(actions, "MANUFACTURE COLLECTOR", _manufacture_collector)
	activity_label = Label.new()
	activity_label.custom_minimum_size = Vector2(240, 54)
	activity_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	activity_label.add_theme_font_size_override("font_size", 11)
	actions.add_child(activity_label)
	notice_label = Label.new()
	notice_label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	notice_label.offset_left = 16
	notice_label.offset_top = -54
	notice_label.offset_right = -300
	notice_label.offset_bottom = -16
	notice_label.add_theme_font_size_override("font_size", 15)
	root.add_child(notice_label)
	_refresh()

func _add_action(parent: VBoxContainer, label: String, callback: Callable) -> void:
	var button := Button.new()
	button.text = label
	button.custom_minimum_size = Vector2(250, 36)
	button.pressed.connect(callback)
	parent.add_child(button)

func _build_generator() -> void:
	var result: Dictionary = game.scrapland.construct_generator("player")
	_set_notice("Generator construction started." if bool(result.get("ok", false)) else str(result.get("message", "Construction unavailable.")))

func _manufacture_collector() -> void:
	var result: Dictionary = game.scrapland.manufacture_robot("player", "collector")
	_set_notice("Collector manufactured." if bool(result.get("ok", false)) else str(result.get("message", "Manufacturing unavailable.")))

func _set_notice(message: String) -> void:
	notice_label.text = message
	if is_instance_valid(game.player):
		game.player._notify(message)

func _process(delta: float) -> void:
	clock += delta
	if clock >= 0.5:
		clock = 0.0
		_refresh()

func _refresh() -> void:
	if not is_instance_valid(game) or not is_instance_valid(game.scrapland):
		return
	var overview: Dictionary = game.scrapland.get_overview("player")
	var resources: Dictionary = overview.get("resources", {})
	var player_robot: Dictionary = game.scrapland.get_robot("player-robot-001")
	status_label.text = "SCRAPLAND  •  %s  •  LV %d  •  ROBOTS %d  •  BATTERY %.0f%%  •  ENERGY %.0f/%.0f     SCRAP %d   COPPER %d   ELECTRONICS %d   STEEL %d" % [
		str(overview.get("name", "The Foundry")),
		int(overview.get("level", 1)),
		int(overview.get("robot_count", 1)),
		float(player_robot.get("energy", 0)),
		float(overview.get("energy", 0)),
		float(overview.get("energy_capacity", 0)),
		int(resources.get("scrap_metal", 0)),
		int(resources.get("copper", 0)),
		int(resources.get("electronic_components", 0)),
		int(resources.get("steel", 0))
	]
	var log: Array = game.scrapland.state.get("activity", [])
	var recent: Array[String] = []
	for index in range(maxi(0, log.size() - 2), log.size()):
		recent.append(str(log[index].get("message", "")))
	activity_label.text = "\n".join(recent)
