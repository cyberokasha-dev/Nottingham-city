extends Node
## Deterministic two-faction economy, robot work, progression and local persistence.
signal state_changed
const SAVE_PATH := "user://scrapland_save.json"
const SAVE_VERSION := 1
const PLAYER := "player"
const SYSTEM := "system"
const RESOURCE_NAMES := ["scrap_metal", "copper", "electronic_components", "steel"]
const TICK_SECONDS := 5.0
const MAX_OFFLINE_SECONDS := 21600
var game: Node
var state: Dictionary = {}
var tick_accumulator := 0.0
var save_accumulator := 0.0
var ai_accumulator := 0.0
var agents: Array[Node3D] = []
var last_error := ""

func _ready() -> void:
	if OS.has_environment("SCRAPLAND_TEST"):
		initialize_game()
	else:
		load_game()
		if state.is_empty():
			initialize_game()
		else:
			process_offline_progress()
	_spawn_agents()
	_update_player_robot_position()
	state_changed.emit()

func initialize_game() -> void:
	var now := int(Time.get_unix_time_from_system())
	state = {
		"version": SAVE_VERSION,
		"created_at": now,
		"last_processed_unix": now,
		"tick_count": 0,
		"simulation_seconds": 0.0,
		"next_robot_number": 2,
		"factions": {
			PLAYER: _new_faction(PLAYER, "The Foundry", [-15, -350], {"scrap_metal": 150, "copper": 45, "electronic_components": 25, "steel": 55}, 850.0),
			SYSTEM: _new_faction(SYSTEM, "Iron Circuit", [365, -345], {"scrap_metal": 125, "copper": 40, "electronic_components": 22, "steel": 60}, 900.0)
		},
		"robots": [],
		"deposits": _initial_deposits(),
		"sectors": _initial_sectors(),
		"buildings": [
			{"id": "player_hq", "faction": PLAYER, "kind": "headquarters", "level": 1, "position": [-15, -350]},
			{"id": "system_hq", "faction": SYSTEM, "kind": "headquarters", "level": 1, "position": [365, -345]},
			{"id": "player_workshop", "faction": PLAYER, "kind": "workshop", "level": 1, "position": [-32, -350]},
			{"id": "system_workshop", "faction": SYSTEM, "kind": "workshop", "level": 1, "position": [345, -345]}
		],
		"activity": [],
		"transactions": []
	}
	state.robots.append(_new_robot("player-robot-001", "Foundry One", PLAYER, "operator", "controlled", ""))
	state.robots.append(_new_robot("system-collector-001", "IC Collector 01", SYSTEM, "collector", "collector", "system_scrap"))
	state.robots.append(_new_robot("system-engineer-001", "IC Engineer 01", SYSTEM, "engineer", "engineer", ""))
	state.factions[PLAYER].robot_count = 1
	state.factions[SYSTEM].robot_count = 2
	_log("Both factions established. Robotics Plaza is the player headquarters.")
	save_game()

func _new_faction(identifier: String, faction_name: String, headquarters: Array, resources: Dictionary, energy: float) -> Dictionary:
	return {
		"id": identifier,
		"name": faction_name,
		"headquarters": headquarters.duplicate(),
		"robot_count": 0,
		"territory": ["plaza" if identifier == PLAYER else "system_base"],
		"resources": resources.duplicate(true),
		"storage_capacity": 500,
		"energy": energy,
		"energy_capacity": 1200.0,
		"experience": 0,
		"level": 1,
		"buildings": 2,
		"production_capacity": 1,
		"technology": 0
	}

func _new_robot(identifier: String, robot_name: String, faction: String, robot_class: String, assignment: String, deposit_id: String) -> Dictionary:
	var start_position: Array = state.factions[faction].headquarters.duplicate()
	return {
		"id": identifier,
		"name": robot_name,
		"faction": faction,
		"class": robot_class,
		"job": assignment,
		"deposit_id": deposit_id,
		"location": "headquarters",
		"position": start_position,
		"energy": 100.0,
		"condition": 100.0,
		"maintenance": 0.0,
		"status": "working" if assignment != "controlled" else "controlled",
		"experience": 0,
		"created_at": int(Time.get_unix_time_from_system()),
		"collection_progress": 0.0
	}

func _initial_deposits() -> Array:
	return [
		{"id": "player_scrap", "name": "West Scrap Field", "resource": "scrap_metal", "quantity": 1800, "maximum": 1800, "position": [-270, -350], "owner": "neutral"},
		{"id": "player_copper", "name": "Copper Recovery Zone", "resource": "copper", "quantity": 620, "maximum": 620, "position": [-315, -245], "owner": "neutral"},
		{"id": "shared_electronics", "name": "Electronic Waste Yard", "resource": "electronic_components", "quantity": 480, "maximum": 480, "position": [-165, -245], "owner": "neutral"},
		{"id": "system_scrap", "name": "Eastern Scrap Reserve", "resource": "scrap_metal", "quantity": 1600, "maximum": 1600, "position": [275, -345], "owner": "neutral"},
		{"id": "system_steel", "name": "Steel Recovery Field", "resource": "steel", "quantity": 700, "maximum": 700, "position": [440, -245], "owner": "neutral"}
	]

func _initial_sectors() -> Array:
	return [
		{"id": "plaza", "name": "Robotics Plaza", "owner": PLAYER, "position": [-15, -350], "discovered": true},
		{"id": "west_scrapyard", "name": "West Scrapyard", "owner": "neutral", "position": [-270, -350], "discovered": true},
		{"id": "copper_yard", "name": "Copper Recovery", "owner": "neutral", "position": [-315, -245], "discovered": true},
		{"id": "electronics_yard", "name": "Electronic Waste Yard", "owner": "neutral", "position": [-165, -245], "discovered": true},
		{"id": "system_base", "name": "Iron Circuit Headquarters", "owner": SYSTEM, "position": [365, -345], "discovered": true},
		{"id": "eastern_scrap", "name": "Eastern Scrap Reserve", "owner": "neutral", "position": [275, -345], "discovered": true},
		{"id": "steel_field", "name": "Steel Recovery Field", "owner": "neutral", "position": [440, -245], "discovered": true}
	]

func _process(delta: float) -> void:
	tick_accumulator += delta
	save_accumulator += delta
	ai_accumulator += delta
	if tick_accumulator >= TICK_SECONDS:
		var elapsed := tick_accumulator
		tick_accumulator = 0.0
		_advance_simulation(elapsed)
	if ai_accumulator >= 30.0:
		ai_accumulator = 0.0
		evaluate_system_faction()
	if save_accumulator >= 25.0:
		save_accumulator = 0.0
		save_game()

func _advance_simulation(seconds: float) -> void:
	if seconds <= 0.0 or state.is_empty():
		return
	state.simulation_seconds = float(state.get("simulation_seconds", 0.0)) + seconds
	state.tick_count = int(state.get("tick_count", 0)) + 1
	for faction_id in [PLAYER, SYSTEM]:
		var faction: Dictionary = state.factions[faction_id]
		var generator_count := _building_count(faction_id, "generator")
		if generator_count > 0:
			faction.energy = minf(float(faction.energy_capacity), float(faction.energy) + generator_count * 5.0 * seconds / 60.0)
	_process_robot_work(seconds)
	_update_progression()
	state.last_processed_unix = int(Time.get_unix_time_from_system())
	state_changed.emit()

func _process_robot_work(seconds: float) -> void:
	var player_robot: Dictionary = _find_robot("player-robot-001")
	if not player_robot.is_empty() and is_instance_valid(game.player):
		var moving: bool = game.player.velocity.length() > 0.5 or bool(game.player.get("driving"))
		if moving:
			player_robot.energy = maxf(0.0, float(player_robot.energy) - seconds * 0.012)
	for robot in state.robots:
		if str(robot.get("job", "")) != "collector" or str(robot.get("status", "")) != "working":
			continue
		if float(robot.energy) < 8.0:
			robot.status = "needs_charge"
			continue
		var deposit_id := str(robot.get("deposit_id", ""))
		var deposit: Dictionary = _find_deposit(deposit_id)
		if deposit.is_empty() or int(deposit.quantity) <= 0:
			robot.status = "awaiting_resources"
			continue
		var faction: Dictionary = state.factions[str(robot.faction)]
		var available_space := maxi(0, int(faction.storage_capacity) - _resource_total(faction))
		if available_space <= 0:
			robot.status = "storage_full"
			continue
		robot.location = "resource_site:" + deposit_id
		robot.collection_progress = float(robot.get("collection_progress", 0.0)) + seconds / 8.0
		var amount := mini(int(floor(float(robot.collection_progress))), mini(int(deposit.quantity), available_space))
		if amount > 0:
			robot.collection_progress = float(robot.collection_progress) - amount
			deposit.quantity = int(deposit.quantity) - amount
			var resources: Dictionary = faction.resources
			resources[str(deposit.resource)] = int(resources.get(str(deposit.resource), 0)) + amount
			_transaction(str(robot.faction), str(deposit.resource), amount, "autonomous_collection", deposit_id)
			robot.experience = int(robot.experience) + amount
			_log("%s recovered %d %s." % [str(robot.name), amount, str(deposit.resource).replace("_", " ")])
		robot.energy = maxf(0.0, float(robot.energy) - seconds * 0.045)
		robot.maintenance = minf(100.0, float(robot.maintenance) + seconds * 0.008)
		robot.condition = maxf(0.0, float(robot.condition) - seconds * 0.0015)
		if float(robot.maintenance) >= 100.0 or float(robot.condition) <= 20.0:
			robot.status = "maintenance_required"

func collect_resources(faction_id: String, deposit_id: String, requested: int) -> Dictionary:
	if not [PLAYER, SYSTEM].has(faction_id) or requested <= 0:
		return {"ok": false, "message": "Invalid collection request."}
	var deposit: Dictionary = _find_deposit(deposit_id)
	if deposit.is_empty() or int(deposit.quantity) <= 0:
		return {"ok": false, "message": "This resource deposit is depleted."}
	if str(deposit.owner) not in ["neutral", faction_id]:
		return {"ok": false, "message": "This deposit belongs to another faction."}
	var faction: Dictionary = state.factions[faction_id]
	var resource := str(deposit.resource)
	var current := int(faction.resources.get(resource, 0))
	var available_space := maxi(0, int(faction.storage_capacity) - _resource_total(faction))
	var amount := mini(requested, mini(int(deposit.quantity), available_space))
	if amount <= 0:
		return {"ok": false, "message": "Storage is full. Upgrade storage before collecting more."}
	deposit.quantity = int(deposit.quantity) - amount
	faction.resources[resource] = current + amount
	_transaction(faction_id, resource, amount, "collection", deposit_id)
	_gain_experience(faction_id, amount)
	state_changed.emit()
	return {"ok": true, "amount": amount, "resource": resource}

func assign_robot(robot_id: String, assignment: String, deposit_id := "") -> bool:
	var robot := _find_robot(robot_id)
	if robot.is_empty() or not ["collector", "engineer", "builder", "transporter", "factory", "defence", "controlled"].has(assignment):
		last_error = "Robot or occupation is invalid."
		return false
	if assignment == "collector":
		var deposit: Dictionary = _find_deposit(deposit_id)
		if deposit.is_empty() or int(deposit.quantity) <= 0:
			last_error = "Select a resource deposit that still has materials."
			return false
		if str(deposit.owner) not in ["neutral", str(robot.faction)]:
			last_error = "That deposit is controlled by another faction."
			return false
		robot.deposit_id = deposit_id
		robot.location = "resource_site"
	robot.job = assignment
	robot.status = "working" if assignment != "controlled" else "controlled"
	state_changed.emit()
	_log("%s assigned to %s." % [str(robot.name), assignment])
	save_game()
	return true

func manufacture_robot(faction_id: String, robot_class := "collector") -> Dictionary:
	if not [PLAYER, SYSTEM].has(faction_id) or not ["collector", "engineer", "builder", "transporter", "factory", "defence"].has(robot_class):
		return {"ok": false, "message": "Invalid faction or robot class."}
	if _building_count(faction_id, "workshop") <= 0:
		return {"ok": false, "message": "A faction workshop is required for robot manufacturing."}
	if float(state.factions[faction_id].energy) < 15.0:
		last_error = "Not enough faction energy to operate the workshop."
		return {"ok": false, "message": last_error}
	var costs := {"scrap_metal": 45, "copper": 10, "electronic_components": 8, "steel": 15}
	if not try_spend(faction_id, costs, "robot manufacturing"):
		return {"ok": false, "message": last_error}
	state.factions[faction_id].energy = float(state.factions[faction_id].energy) - 15.0
	var faction: Dictionary = state.factions[faction_id]
	var number := int(state.next_robot_number)
	state.next_robot_number = number + 1
	var robot_id := "%s-robot-%03d" % [faction_id, number]
	var record := _new_robot(robot_id, "%s %03d" % [robot_class.capitalize(), number], faction_id, robot_class, robot_class, "")
	if robot_class == "collector":
		record.deposit_id = "player_scrap" if faction_id == PLAYER else "system_scrap"
	state.robots.append(record)
	faction.robot_count = int(faction.robot_count) + 1
	_log("%s manufactured a %s." % [str(faction.name), robot_class])
	_gain_experience(faction_id, 30)
	save_game()
	state_changed.emit()
	_spawn_agent(record)
	return {"ok": true, "robot_id": robot_id}

func try_spend(faction_id: String, costs: Dictionary, reason := "construction") -> bool:
	if not [PLAYER, SYSTEM].has(faction_id):
		last_error = "Faction not found."
		return false
	var faction: Dictionary = state.factions[faction_id]
	for resource in costs:
		var cost := int(costs[resource])
		if cost < 0:
			last_error = "Resource costs cannot be negative."
			return false
		if int(faction.resources.get(str(resource), 0)) < cost:
			last_error = "Not enough %s for %s." % [str(resource).replace("_", " "), reason]
			return false
	for resource in costs:
		faction.resources[str(resource)] = int(faction.resources.get(str(resource), 0)) - int(costs[resource])
		_transaction(faction_id, str(resource), -int(costs[resource]), "consumption", reason)
	return true

func construct_generator(faction_id := PLAYER) -> Dictionary:
	if not [PLAYER, SYSTEM].has(faction_id) or _building_count(faction_id, "workshop") <= 0:
		return {"ok": false, "message": "A faction workshop is required for construction."}
	if float(state.factions[faction_id].energy) < 20.0:
		last_error = "Not enough faction energy to construct the generator."
		return {"ok": false, "message": last_error}
	var costs := {"scrap_metal": 60, "copper": 24, "electronic_components": 8, "steel": 30}
	if not try_spend(faction_id, costs, "generator construction"):
		return {"ok": false, "message": last_error}
	state.factions[faction_id].energy = float(state.factions[faction_id].energy) - 20.0
	var number := _building_count(faction_id, "generator") + 1
	var building_id := "%s-generator-%02d" % [faction_id, number]
	var base_x := -180 if faction_id == PLAYER else 365
	var base_z := -350 if faction_id == PLAYER else -345
	var position := [base_x + ((number - 1) % 3) * 22, base_z + int((number - 1) / 3) * 18]
	var building := {"id": building_id, "faction": faction_id, "kind": "generator", "level": 1, "position": position}
	state.buildings.append(building)
	if is_instance_valid(game.get("scrapland_world")):
		game.scrapland_world.spawn_generator(building)
	state.factions[faction_id].energy_capacity = float(state.factions[faction_id].energy_capacity) + 300.0
	state.factions[faction_id].buildings = int(state.factions[faction_id].buildings) + 1
	_gain_experience(faction_id, 40)
	_log("%s completed a generator." % str(state.factions[faction_id].name))
	save_game()
	state_changed.emit()
	return {"ok": true, "building_id": building_id}

func charge_robot(robot_id: String, amount := 30.0) -> bool:
	var robot := _find_robot(robot_id)
	if robot.is_empty() or amount <= 0.0:
		return false
	var faction: Dictionary = state.factions[str(robot.faction)]
	var transfer := minf(amount, 100.0 - float(robot.energy))
	if transfer <= 0.0:
		last_error = "This robot battery is already full."
		return false
	if float(faction.energy) < transfer:
		last_error = "The faction does not have enough stored energy."
		return false
	faction.energy = float(faction.energy) - transfer
	robot.energy = minf(100.0, float(robot.energy) + transfer)
	if float(robot.energy) >= 15.0 and str(robot.status) == "needs_charge":
		robot.status = "working"
	state_changed.emit()
	return true

func repair_robot(robot_id: String) -> bool:
	var robot := _find_robot(robot_id)
	if robot.is_empty():
		last_error = "Robot not found."
		return false
	var faction_id := str(robot.faction)
	if float(state.factions[faction_id].energy) < 10.0:
		last_error = "Not enough faction energy for maintenance."
		return false
	if not try_spend(faction_id, {"scrap_metal": 12, "steel": 6}, "robot maintenance"):
		return false
	state.factions[faction_id].energy = float(state.factions[faction_id].energy) - 10.0
	robot.condition = 100.0
	robot.maintenance = 0.0
	robot.status = "working"
	_log("%s completed maintenance for %s." % [str(state.factions[faction_id].name), str(robot.name)])
	state_changed.emit()
	save_game()
	return true

func claim_sector(faction_id: String, sector_id: String) -> bool:
	if not [PLAYER, SYSTEM].has(faction_id):
		last_error = "Faction not found."
		return false
	var sector := _find_sector(sector_id)
	if sector.is_empty() or str(sector.owner) not in ["neutral", faction_id]:
		last_error = "This sector is unavailable."
		return false
	var faction: Dictionary = state.factions[faction_id]
	if not faction.territory.has(sector_id):
		faction.territory.append(sector_id)
	sector.owner = faction_id
	_gain_experience(faction_id, 20)
	_log("%s claimed %s." % [str(faction.name), str(sector.name)])
	save_game()
	state_changed.emit()
	return true

func evaluate_system_faction() -> void:
	if state.is_empty():
		return
	var faction: Dictionary = state.factions[SYSTEM]
	var working_collectors := 0
	for robot in state.robots:
		if robot.faction == SYSTEM and robot.job == "collector" and robot.status == "working":
			working_collectors += 1
	for robot in state.robots:
		if str(robot.faction) == SYSTEM and str(robot.status) == "maintenance_required":
			if repair_robot(str(robot.id)):
				return
		if str(robot.faction) == SYSTEM and str(robot.status) == "needs_charge" and float(robot.energy) < 60.0 and float(faction.energy) >= 35.0:
			var transfer := minf(40.0, 100.0 - float(robot.energy))
			faction.energy = float(faction.energy) - transfer
			robot.energy = float(robot.energy) + transfer
			robot.status = "working"
			_log("Iron Circuit recharged %s." % str(robot.name))
			return
	if working_collectors == 0 and int(faction.robot_count) < 6:
		var result := manufacture_robot(SYSTEM, "collector")
		if bool(result.get("ok", false)):
			_log("Iron Circuit expanded its autonomous collection workforce.")
			return
	if float(faction.energy) < 300.0 and _building_count(SYSTEM, "generator") == 0:
		var result := construct_generator(SYSTEM)
		if bool(result.get("ok", false)):
			_log("Iron Circuit prioritised energy infrastructure.")
			return
	var neutral := _find_sector("steel_field")
	if not neutral.is_empty() and str(neutral.owner) == "neutral" and faction.territory.size() < 3:
		claim_sector(SYSTEM, "steel_field")

func process_offline_progress() -> void:
	if state.is_empty():
		return
	var now := int(Time.get_unix_time_from_system())
	var previous := int(state.get("last_processed_unix", now))
	var elapsed := clampi(now - previous, 0, MAX_OFFLINE_SECONDS)
	if elapsed > 0:
		_advance_simulation(float(elapsed))
	state.last_processed_unix = now
	save_game()

func get_resource(faction_id: String, resource: String) -> int:
	if state.is_empty() or not state.factions.has(faction_id):
		return 0
	return int(state.factions[faction_id].resources.get(resource, 0))

func get_deposits() -> Array:
	return state.get("deposits", []).duplicate(true)

func get_deposit(deposit_id: String) -> Dictionary:
	return _find_deposit(deposit_id).duplicate(true)

func get_overview(faction_id := PLAYER) -> Dictionary:
	if state.is_empty() or not state.factions.has(faction_id):
		return {}
	var faction: Dictionary = state.factions[faction_id]
	var working := 0
	for robot in state.robots:
		if robot.faction == faction_id and robot.status in ["working", "controlled"]:
			working += 1
	return {
		"name": faction.name,
		"level": faction.level,
		"experience": faction.experience,
		"robot_count": faction.robot_count,
		"working_robots": working,
		"territory_count": faction.territory.size(),
		"resources": faction.resources.duplicate(true),
		"energy": faction.energy,
		"energy_capacity": faction.energy_capacity,
		"buildings": faction.buildings
	}

func get_robot(robot_id: String) -> Dictionary:
	return _find_robot(robot_id).duplicate(true)

func get_robots(faction_id := PLAYER) -> Array:
	var result: Array = []
	for robot in state.get("robots", []):
		if str(robot.faction) == faction_id:
			result.append(robot.duplicate(true))
	return result

func _update_progression() -> void:
	for faction_id in [PLAYER, SYSTEM]:
		var faction: Dictionary = state.factions[faction_id]
		var required := 100 + (int(faction.level) - 1) * 75
		while int(faction.experience) >= required:
			faction.experience = int(faction.experience) - required
			faction.level = int(faction.level) + 1
			faction.storage_capacity = int(faction.storage_capacity) + 100
			_log("%s reached faction level %d." % [str(faction.name), int(faction.level)])
			required = 100 + (int(faction.level) - 1) * 75

func _gain_experience(faction_id: String, amount: int) -> void:
	if amount > 0:
		state.factions[faction_id].experience = int(state.factions[faction_id].experience) + amount
		_update_progression()

func _building_count(faction_id: String, kind: String) -> int:
	var count := 0
	for building in state.buildings:
		if str(building.faction) == faction_id and str(building.kind) == kind:
			count += 1
	return count

func _resource_total(faction: Dictionary) -> int:
	var total := 0
	for resource in RESOURCE_NAMES:
		total += int(faction.resources.get(resource, 0))
	return total

func _find_deposit(identifier: String) -> Dictionary:
	for deposit in state.get("deposits", []):
		if str(deposit.id) == identifier:
			return deposit
	return {}

func _find_robot(identifier: String) -> Dictionary:
	for robot in state.get("robots", []):
		if str(robot.id) == identifier:
			return robot
	return {}

func _find_sector(identifier: String) -> Dictionary:
	for sector in state.get("sectors", []):
		if str(sector.id) == identifier:
			return sector
	return {}

func _transaction(faction_id: String, resource: String, amount: int, kind: String, detail: String) -> void:
	state.transactions.append({"faction": faction_id, "resource": resource, "amount": amount, "kind": kind, "detail": detail, "at": int(Time.get_unix_time_from_system())})
	if state.transactions.size() > 150:
		state.transactions.pop_front()

func _log(message: String) -> void:
	state.activity.append({"message": message, "at": int(Time.get_unix_time_from_system())})
	if state.activity.size() > 100:
		state.activity.pop_front()

func save_game() -> void:
	if state.is_empty():
		return
	state.last_processed_unix = int(Time.get_unix_time_from_system())
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file == null:
		push_warning("SCRAPLAND could not open its save file: %s" % error_string(FileAccess.get_open_error()))
		return
	file.store_string(JSON.stringify(state))
	file.close()

func load_game() -> void:
	var path := ProjectSettings.globalize_path(SAVE_PATH)
	if not FileAccess.file_exists(path):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Dictionary and int(parsed.get("version", 0)) == SAVE_VERSION:
		state = parsed

func _spawn_agents() -> void:
	for robot in state.get("robots", []):
		if str(robot.id) == "player-robot-001":
			continue
		_spawn_agent(robot)

func _spawn_agent(record: Dictionary) -> void:
	var base: Vector3 = _faction_base(str(record.get("faction", SYSTEM)))
	var deposit := _find_deposit(str(record.get("deposit_id", "")))
	var target := base
	if not deposit.is_empty():
		target = Vector3(float(deposit.position[0]), -5.12, float(deposit.position[1]))
	var agent := preload("res://scrapland/agent.gd").new()
	game.town.add_child(agent)
	agent.configure(record, self, base, target)
	agents.append(agent)

func _faction_base(faction_id: String) -> Vector3:
	var coordinates: Array = state.factions[faction_id].headquarters
	return Vector3(float(coordinates[0]), -5.12, float(coordinates[1]))

func _update_player_robot_position() -> void:
	if not is_instance_valid(game.player):
		return
	var player_robot := _find_robot("player-robot-001")
	if not player_robot.is_empty():
		player_robot["position"] = [game.player.global_position.x, game.player.global_position.z]
		player_robot["location"] = "world"

func _exit_tree() -> void:
	_update_player_robot_position()
	save_game()
