extends SceneTree
var failures: Array[String] = []

func _initialize() -> void:
	OS.set_environment("SCRAPLAND_TEST", "1")
	call_deferred("_run")

func _check(label: String, condition: bool) -> void:
	if condition:
		return
	failures.append(label)
	push_error("SCRAPLAND_TEST_FAIL: " + label)

func _run() -> void:
	var packed := load("res://town/free_roam.tscn") as PackedScene
	_check("main scene loads", packed != null)
	if packed == null:
		quit(1)
		return
	var game: Variant = packed.instantiate()
	root.add_child(game)
	for index in range(20):
		await process_frame
	var simulation: Variant = game.get("scrapland")
	_check("SCRAPLAND mode is enabled", bool(game.get("scrapland_mode")))
	_check("one player-controlled robot starts the game", game.party.members.size() == 1 and bool(game.player.profile.get("robot", false)))
	_check("player robot uses the V-Bot avatar adapter", game.player.visual is Node3D and game.player.visual.has_method("mount") and game.player.visual.has_method("dismount"))
	_check("player starts at Robotics Plaza", Vector2(game.player.global_position.x + 15.0, game.player.global_position.z + 338.0).length() < 2.0)
	_check("residential houses are not generated", game.city.houses.is_empty())
	_check("human resident population is disabled", game.population.residents.is_empty())
	_check("bus network is disabled", game.city.transport.buses.is_empty())
	_check("legacy taxi fleet is disabled", game.cabs.cars.is_empty())
	_check("legacy rental jobs are not restored", game.services.spawned.is_empty() and game.services.operators.is_empty())
	_check("legacy rental and work ledgers start empty", game.economy.data.vehicle_rentals.is_empty() and game.economy.data.transport_work.is_empty())
	_check("traffic lights are not generated", game.city.traffic.signals.is_empty())
	_check("rail system remains active", game.rail.trains.size() > 0)
	_check("helicopter system remains loaded", is_instance_valid(game.helicopters))
	_check("only Robotics Plaza remains as a city facility", game.city.places.sites.size() == 1 and game.city.places.sites[0].kind == "robotics")
	_check("five finite resource sites are created", game.scrapland_world.resource_nodes.size() == 5)
	_check("both factions are initialized", simulation.state.factions.has("player") and simulation.state.factions.has("system"))
	_check("initial robot population is individual and separate", simulation.get_robots("player").size() == 1 and simulation.get_robots("system").size() == 2)

	var controller_remote: Variant = null
	for child in game.get_children():
		var child_script: Script = child.get_script()
		if child_script != null and child_script.resource_path == "res://phone/phone_link.gd":
			controller_remote = child.get("remote")
			break
	_check("game initialises the paired controller bridge", controller_remote != null and controller_remote.has_method("state"))
	if controller_remote != null and controller_remote.has_method("state"):
		var controller_state: Dictionary = controller_remote.state()
		_check("controller identifies the SCRAPLAND game mode", bool(controller_state.get("scrapland", false)))
		_check("controller exposes the live player robot position", controller_state.get("position", []).size() == 2)
		_check("controller exposes the player's battery", float(controller_state.get("battery", 0.0)) > 0.0)
		_check("controller exposes the player faction robot population", int(controller_state.get("robot_count", 0)) == 1)
		controller_remote.command({"action": "phone"})
		controller_remote.command({"action": "characters"})
		_check("legacy City phone cannot open in SCRAPLAND", not game.phone.panel.visible)
		_check("human character wheel cannot open in SCRAPLAND", not game.party.wheel.visible)

	var system_scrap_before: int = simulation.get_resource("system", "scrap_metal")
	var player_scrap_before: int = simulation.get_resource("player", "scrap_metal")
	var collection: Dictionary = simulation.collect_resources("player", "player_scrap", 20)
	_check("resource collection succeeds", bool(collection.get("ok", false)) and int(collection.get("amount", 0)) == 20)
	_check("collected material updates player inventory", simulation.get_resource("player", "scrap_metal") == player_scrap_before + 20)
	_check("player collection cannot alter system inventory", simulation.get_resource("system", "scrap_metal") == system_scrap_before)

	var before_invalid_spend: int = simulation.get_resource("player", "scrap_metal")
	var invalid_spend: bool = simulation.try_spend("player", {"scrap_metal": 999999}, "test")
	_check("overspending is rejected", not invalid_spend and simulation.get_resource("player", "scrap_metal") == before_invalid_spend)

	var manufactured: Dictionary = simulation.manufacture_robot("player", "collector")
	_check("basic robot manufacturing succeeds", bool(manufactured.get("ok", false)))
	var manufactured_id := str(manufactured.get("robot_id", ""))
	_check("manufactured robot has a unique identity", manufactured_id == "player-robot-002")
	_check("new robot can receive an occupation", simulation.assign_robot(manufactured_id, "collector", "player_copper"))

	var robot: Dictionary = simulation.get_robot("player-robot-001")
	robot.energy = 50.0
	simulation.state.robots[0].energy = 50.0
	var energy_before := float(simulation.get_overview("player").energy)
	_check("robot charging succeeds", simulation.charge_robot("player-robot-001", 30.0))
	_check("charging transfers faction energy into the robot", float(simulation.get_robot("player-robot-001").energy) == 80.0 and float(simulation.get_overview("player").energy) == energy_before - 30.0)

	var generator: Dictionary = simulation.construct_generator("player")
	_check("generator construction spends resources and completes", bool(generator.get("ok", false)))
	_check("generator increases energy capacity", float(simulation.get_overview("player").energy_capacity) == 1500.0)

	var system_territory_before: int = simulation.get_overview("system").territory_count
	simulation.evaluate_system_faction()
	_check("System Faction makes its own expansion decision", simulation.get_overview("system").territory_count > system_territory_before)

	simulation.state.last_processed_unix = int(Time.get_unix_time_from_system()) - 600
	var deposit_before := int(simulation.get_deposit("system_scrap").quantity)
	simulation.process_offline_progress()
	var deposit_after := int(simulation.get_deposit("system_scrap").quantity)
	_check("offline catch-up processes autonomous collection", deposit_after < deposit_before)
	simulation.process_offline_progress()
	_check("repeated offline catch-up does not duplicate a processed interval", int(simulation.get_deposit("system_scrap").quantity) == deposit_after)

	simulation.save_game()
	var saved_scrap: int = simulation.get_resource("player", "scrap_metal")
	simulation.state.factions.player.resources.scrap_metal = 0
	simulation.load_game()
	_check("save and load restore faction inventory", simulation.get_resource("player", "scrap_metal") == saved_scrap)

	if failures.is_empty():
		print("SCRAPLAND_FOUNDATION_OK")
	else:
		print("SCRAPLAND_FOUNDATION_FAILED: " + ", ".join(failures))
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
