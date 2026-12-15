extends Node3D
# Lightweight UK left-hand traffic. Ambient cars are visual only and never claim road physics.
const W=preload("res://town/world_layout.gd")
const ROAD_X = W.ROAD_X
const ROAD_Z = W.ROAD_Z
const LEVEL := -5.02
const CYCLE := 9.0
const GREEN_SECONDS := 4.0
const HALF_CYCLE := 4.5
var clock := 0.0
var cars: Array[Dictionary] = []
var signals: Array[Dictionary] = []
var lamp_materials: Array[StandardMaterial3D] = []
var last_lamp_phase := -1
var transport: Node3D
var game: Node3D
var step_accumulator := 0.0
var pedestrians: Array[Node] = []
var autonomous_nodes: Array[Node3D] = []
var crowd_refresh := 0.0
var spatial_enabled := true
var query_count := 0
var candidate_checks := 0
var index_builds := 0
var _index_frame := Vector2i(-1,-1)
var _index_sizes := Vector3i(-1,-1,-1)
var _indexed_nodes: Array[Node3D] = []
var _cells := {}
var _node_cells := {}
var _lane_groups := {}
const CELL_SIZE := 16.0

func _ready() -> void:
	physics_interpolation_mode=Node.PHYSICS_INTERPOLATION_MODE_OFF
	add_to_group("city_traffic")
	# Share the six lamp materials instead of allocating 180 materials every frame.
	for color in [Color.RED,Color("391616"),Color.YELLOW,Color("39341b"),Color.GREEN,Color("18311c")]:
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		material.emission_enabled = true
		material.emission = color
		material.emission_energy_multiplier = 1.5
		lamp_materials.append(material)
	if not (is_instance_valid(game) and bool(game.get("scrapland_mode"))):
		for x in ROAD_X:
			for z in ROAD_Z:
				if not _has_signal_at(x,z): continue
				for vertical in [true,false]:
					for direction in [-1.0,1.0]:
						var head := Node3D.new()
						head.position = Vector3(x+8.2*direction,LEVEL,z-10.0*direction) if vertical else Vector3(x-10.0*direction,LEVEL,z-8.2*direction)
						head.rotation.y = (PI if direction>0 else 0.0) if vertical else (-PI/2 if direction>0 else PI/2)
						add_child(head)
						var pole := MeshInstance3D.new()
						var mesh := CylinderMesh.new()
						mesh.top_radius = 0.09
						mesh.bottom_radius = 0.09
						mesh.height = 3.8
						mesh.radial_segments = 8
						pole.mesh = mesh
						pole.position.y = 1.9
						head.add_child(pole)
						var housing := MeshInstance3D.new()
						var box := BoxMesh.new()
						box.size = Vector3(0.48,1.2,0.4)
						housing.mesh = box
						housing.position.y = 3.4
						housing.material_override = lamp_materials[1]
						head.add_child(housing)
						var lamps: Array[MeshInstance3D] = []
						for i in range(3):
							var lamp := MeshInstance3D.new()
							var sphere := SphereMesh.new()
							sphere.radius = 0.16
							sphere.height = 0.32
							sphere.radial_segments = 8
							sphere.rings = 4
							lamp.mesh = sphere
							lamp.position = Vector3(0,3.78-i*0.38,0.25)
							head.add_child(lamp)
							lamps.append(lamp)
						signals.append({"vertical":vertical,"lamps":lamps})
	for i in range(24):
		var vertical := i%2==0
		var lane: int = int(i/4.0)%(6 if vertical else 5)
		var direction := 1.0 if i%4<2 else -1.0
		var offset := (2.8 if vertical else -2.8)*direction
		var kind: String = ["sports","suv","sports","van","cybercab","sports"][i%6]
		var color: Color = [Color("294c86"),Color("ebeee9"),Color("b9333b"),Color("30373c"),Color("b99b58"),Color("3e8067"),Color("7e5192"),Color("aaaeb6")][i%8]
		var car := preload("res://vehicles/vehicle_factory.gd").traffic_visual(kind,color)
		var collision_body := AnimatableBody3D.new()
		collision_body.sync_to_physics = false
		collision_body.collision_layer = 2
		var collider := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(1.8,1.5,4.3)
		collider.shape = shape
		collider.position.y = 0.9
		collision_body.add_child(collider)
		car.add_child(collision_body)
		car.set_meta("traffic_straight",true)
		add_child(car)
		car.add_child(preload("res://simulation/service_audio.gd").new())
		cars.append({"node":car,"vertical":vertical,"lane":lane,"direction":direction,"offset":offset,"distance":fposmod(i*23.7,310.0)-155.0,"kind":kind,"speed":7.0+float(i%5)*1.4,"service_after":360.0+float(i)*35.0,"service_interval":1800.0,"robotics_service_state":"","robotics_service_bay":-1,"robotics_service_clock":0.0,"robotics_service_index":0,"robotics_service_path":PackedVector3Array(),"robotics_outbound_path":PackedVector3Array()})
	# Reuse part of the existing fleet on outer distributors; no extra global fleet cost.
	for i in range(16,cars.size()):
		var item:Dictionary=cars[i]
		item.coordinate=([-440.0,-320.0,320.0,440.0][int((i-16)/2)%4] if item.vertical else [-440.0,-240.0,240.0,440.0][int((i-16)/2)%4])
		item.distance=fposmod((i-16)*153.7,860)-430
		item.speed=16.0+float(i%3)
		item.outer=true
	for item in cars:
		for attempt in range(100):
			var position := lane_position(item,float(item.distance))
			var clear := true
			for crossing in ((ROAD_Z if item.vertical else ROAD_X) if item.get("outer",false) else (W.CORE_Z if item.vertical else W.CORE_X)):
				if absf(float(item.distance)-float(crossing))<14: clear=false
			for other in cars:
				if other==item: break
				if position.distance_to(lane_position(other,float(other.distance)))<6.2: clear=false
			if clear: break
			item.distance = fposmod(float(item.distance)+7.0+(430.0 if item.get("outer",false) else 155.0),860.0 if item.get("outer",false) else 310.0)-(430.0 if item.get("outer",false) else 155.0)
		item.node.position = lane_position(item,float(item.distance))
	_process(0.0)

func _robotics_service_update(item:Dictionary,delta:float) -> bool:
	var state:String=str(item.get("robotics_service_state",""))
	if state=="":
		if item.get("taken",false) or simulation_time<float(item.get("service_after",INF)):
			return false
		if not is_instance_valid(game) or not is_instance_valid(game.cabs):return false
		var bay_index:int=game.cabs._free_robotics_bay()
		if bay_index<0:
			item.service_after=simulation_time+30.0
			return false
		var bay_point:Vector3=game.cabs.robotics_bays[bay_index].point
		var path:PackedVector3Array=game.cabs._robotics_path_to_bay(item.node.global_position,bay_point,item.node.global_basis.z)
		if path.is_empty():
			item.service_after=simulation_time+30.0
			return false
		if path[0].distance_to(item.node.global_position)>.05:path.insert(0,item.node.global_position)
		game.cabs.robotics_bays[bay_index]["vehicle"]=item.node
		item.robotics_service_bay=bay_index;item.taken=true
		item.robotics_service_state="robotics_service_travel";item.robotics_service_clock=0.0;item.robotics_service_index=0
		item.robotics_service_path=path;item.robotics_outbound_path=path.duplicate()
		return true
	if not is_instance_valid(game) or not is_instance_valid(game.cabs):return true
	if state=="robotics_service_charge":
		item.speed=0.0;item.robotics_service_clock=float(item.robotics_service_clock)+delta
		if float(item.robotics_service_clock)>=22.0:
			var reverse:=PackedVector3Array([item.node.global_position])
			for i in range(item.robotics_outbound_path.size()-2,-1,-1):
				if reverse[-1].distance_to(item.robotics_outbound_path[i])>.05:reverse.append(item.robotics_outbound_path[i])
			item.robotics_service_path=reverse;item.robotics_service_index=0;item.robotics_service_state="robotics_service_return"
		return true
	if state in ["robotics_service_travel","robotics_service_return"]:
		if item.robotics_service_path.is_empty() or int(item.robotics_service_index)>=item.robotics_service_path.size():
			if state=="robotics_service_travel":
				var index:int=int(item.robotics_service_bay)
				if index>=0 and index<game.cabs.robotics_bays.size() and game.cabs.robotics_bays[index].get("vehicle")==item.node:
					item.node.global_position=game.cabs.robotics_bays[index].point
					item.robotics_service_clock=0.0;item.speed=0.0;item.robotics_service_state="robotics_service_charge"
				else:
					_release_traffic_robotics_bay(item);item.taken=false;item.robotics_service_state="";item.service_after=simulation_time+35.0
			else:
				_release_traffic_robotics_bay(item);item.taken=false;item.speed=0.0;item.robotics_service_state=""
				item.robotics_service_path=PackedVector3Array();item.robotics_outbound_path=PackedVector3Array();item.robotics_service_index=0
				item.service_after=simulation_time+float(item.get("service_interval",720.0))
				item.distance=item.node.global_position.z if item.vertical else item.node.global_position.x
			return true
		var mover_state := "returning" if state == "robotics_service_return" else "moving"
		var mover: Dictionary = {"node": item.node, "path": item.robotics_service_path, "index": item.robotics_service_index, "speed": item.speed, "state": mover_state, "half_length": 2.3, "body_size": Vector3(1.8, 1.5, 4.3), "fast": false}
		game.cabs._advance_route(mover,delta)
		item.robotics_service_index=int(mover.index);item.speed=float(mover.speed)
		return true
	return true

func _release_traffic_robotics_bay(item:Dictionary) -> void:
	if not is_instance_valid(game) or not is_instance_valid(game.cabs):return
	var index:int=int(item.get("robotics_service_bay",-1))
	if index>=0 and index<game.cabs.robotics_bays.size() and game.cabs.robotics_bays[index].get("vehicle")==item.node:
		game.cabs.robotics_bays[index]["vehicle"]=null
	item.robotics_service_bay=-1

func _process(delta: float) -> void:
	simulation_time+=delta
	crowd_refresh -= delta
	if crowd_refresh<=0:
		pedestrians = get_tree().get_nodes_in_group("people")
		crowd_refresh = 0.5
	clock = fposmod(clock+delta,CYCLE)
	_update_lamps()
	_rebuild_lane_groups()
	for item in cars:
		if _robotics_service_update(item,delta):continue
		if item.get("taken",false):
			continue
		var vertical: bool = item.vertical
		var direction: float = item.direction
		var distance: float = item.distance
		var speed: float = item.speed
		var crossing: float = 10000.0
		var roads: Array = (ROAD_Z if vertical else ROAD_X) if item.get("outer",false) else (W.CORE_Z if vertical else W.CORE_X)
		for road in roads:
			var ahead: float = (float(road)-distance)*direction
			if ahead>0.0 and ahead<crossing:
				crossing = ahead
		var green := true if is_instance_valid(game) and bool(game.get("scrapland_mode")) else _green(vertical)
		var heading := Vector3(0,0,direction) if vertical else Vector3(direction,0,0)
		var motion:float=item.get("motion_speed",speed)
		var horizon:=maxf(8,motion*motion/8+2)
		var gap:=minf(_following_gap(item),allowed_travel(item.node.position,heading,horizon,2.3,item.node))
		var target:=minf(speed,sqrt(8*maxf(0,gap-.15))) if gap<horizon-.01 else speed
		motion=move_toward(motion,target,(2.8 if target>motion else 4.0)*delta)
		var travel := minf(motion*delta,allowed_travel(item.node.position,heading,motion*delta,2.3,item.node))
		# Clamp at the stop line even on a long frame. Cars already inside clear it.
		if not green and crossing>=11.99 and _has_signal_at(lane_position(item,float(item.distance)).x if vertical else float(item.distance)+crossing*direction,float(item.distance)+crossing*direction if vertical else lane_position(item,float(item.distance)).z):
			travel = minf(travel,maxf(0,crossing-12.0))
		item.motion_speed=minf(motion,travel/maxf(.001,delta)) if delta>0 else motion
		item.node.get_node("ServiceAudio").set_motion(travel/maxf(delta,0.001),"electric" if item.kind=="cybercab" else "engine")
		distance += direction*travel
		if absf(distance)>(430.0 if item.get("outer",false) else 157.0):
			distance = wrap_distance(item,distance)
		item.distance = distance
		for wheel in item.node.get_meta("wheels",[]):
			wheel.rotation.x += travel/0.42*direction
		var node: Node3D = item.node
		if vertical:
			node.position = lane_position(item,distance)
			node.rotation.y = 0.0 if direction>0 else PI
		else:
			node.position = lane_position(item,distance)
			node.rotation.y = PI/2.0 if direction>0 else -PI/2.0
		track_vehicle(node)

func _green(vertical: bool) -> bool:
	return clock<GREEN_SECONDS if vertical else (clock>=HALF_CYCLE and clock<HALF_CYCLE+GREEN_SECONDS)

func _update_lamps() -> void:
	var phase := 0
	for boundary in [4.0,4.25,4.5,8.5,8.75]:
		if clock>=boundary:
			phase += 1
	if phase == last_lamp_phase:
		return
	last_lamp_phase = phase
	for junction_signal in signals:
		var vertical: bool = junction_signal.vertical
		var green := _green(vertical)
		var amber := (clock>=4.0 and clock<4.25) if vertical else (clock>=8.5 and clock<8.75)
		var red_amber := clock>=8.75 if vertical else (clock>=4.25 and clock<4.5)
		var indices := [0 if not green and not amber else 1,2 if amber or red_amber else 3,4 if green else 5]
		for i in range(3):
			junction_signal.lamps[i].material_override = lamp_materials[indices[i]]

func _lane_key(item: Dictionary) -> Vector3i:
	return Vector3i(int(item.vertical),int(roundf(float(item.get("coordinate",W.CORE_X[int(item.lane)] if item.vertical else W.CORE_Z[int(item.lane)])))),int(item.direction))

func _rebuild_lane_groups() -> void:
	_lane_groups.clear()
	for item in cars:
		if item.get("taken",false): continue
		var key := _lane_key(item)
		if not _lane_groups.has(key): _lane_groups[key] = []
		_lane_groups[key].append(item)

func _following_gap(item: Dictionary) -> float:
	var gap := 10000.0
	for other in _lane_groups.get(_lane_key(item),cars):
		if other.get("taken",false) or other==item or other.vertical!=item.vertical or _lane_key(other)!=_lane_key(item) or other.direction!=item.direction: continue
		var ahead: float = fposmod((other.distance-item.distance)*item.direction,860.0 if item.get("outer",false) else 314.0)
		gap = minf(gap,maxf(0,ahead-6.0))
	# Routed vehicles and people are already checked by allowed_travel.
	return gap

# Shared traffic rule query for routed buses. Signal approaches and lane queues
# are checked before movement; a vehicle inside the junction is allowed to clear.
func allowed_travel(pos: Vector3, direction: Vector3, requested: float, half_length: float, ignore: Node3D, ignored_person: Node3D = null) -> float:
	var travel := requested
	var vertical := absf(direction.z)>0.95
	var horizontal := absf(direction.x)>0.95
	if vertical or horizontal:
		var axis := direction.z if vertical else direction.x
		var distance := pos.z if vertical else pos.x
		for crossing in (ROAD_Z if vertical else ROAD_X):
			var ahead: float = (float(crossing)-distance)*signf(axis)
			if ahead>=11.99:
				var junction := Vector3(pos.x if vertical else float(crossing),LEVEL,float(crossing) if vertical else pos.z)
				# Use road centres, not the offset lane coordinate.
				if vertical:
					for x in ROAD_X:
						if absf(pos.x-x)<6: junction.x=x; break
				else:
					for z in ROAD_Z:
						if absf(pos.z-z)<6: junction.z=z; break
				if not _is_junction(junction): continue
				if (not (is_instance_valid(game) and bool(game.get("scrapland_mode"))) and _has_signal_at(junction.x,junction.z) and not _green(vertical)) or _junction_busy(junction,direction,ignore):
					travel = minf(travel,maxf(0,ahead-12.0))
	var obstacles := nearby_vehicles(pos,half_length+requested+10)
	query_count+=1
	candidate_checks+=obstacles.size()
	for other in obstacles:
		if other == ignore or not other.visible:
			continue
		if absf(other.global_position.y-pos.y)>3: continue
		var offset: Vector3 = other.global_position-pos
		if offset.length()>half_length+requested+10: continue
		var other_length:float=other.get_meta("traffic_half_length",5.2 if other.is_in_group("city_buses") else 2.3)
		var other_width:float=other.get_meta("traffic_half_width",1.3 if other.is_in_group("city_buses") else 1.0)
		var forward := other.global_basis.z.normalized()
		var right := Vector3(direction.z,0,-direction.x)
		var other_right := Vector3(forward.z,0,-forward.x)
		# Swept oriented rectangles. This also sees cross traffic and turning buses.
		var entry := -INF
		var exit := INF
		for axis in [direction,right,forward,other_right]:
			var radius: float = absf(direction.dot(axis))*half_length+absf(right.dot(axis))*float(ignore.get_meta("traffic_half_width",1.0) if is_instance_valid(ignore) else 1.0)+absf(forward.dot(axis))*other_length+absf(other_right.dot(axis))*other_width+0.45
			var center: float = offset.dot(axis)
			var motion: float = direction.dot(axis)
			if absf(motion)<0.001:
				if absf(center)>radius:
					exit = -INF
					break
			else:
				var a := (center-radius)/motion
				var b := (center+radius)/motion
				entry = maxf(entry,minf(a,b))
				exit = minf(exit,maxf(a,b))
		if entry<=exit and exit>=0:
			if entry>=0:
				travel = minf(travel,maxf(0,entry-0.15))
			elif offset.dot(direction)>0.1:
				# Existing overlap: only allow the vehicle moving out, never deeper in.
				travel = 0.0
	return minf(travel,_pedestrian_gap(pos,direction,half_length+1.2,ignored_person))

func _pedestrian_gap(pos: Vector3, direction: Vector3, clearance: float, ignored_person: Node3D = null) -> float:
	var gap := 10000.0
	if not is_inside_tree():
		return gap
	for person in pedestrians:
		if not is_instance_valid(person) or person==ignored_person:
			continue
		if person.driving or person.get_meta("service_driving",false) or person.resting!="" or not person.visible:
			continue
		if is_instance_valid(person.get("riding_bus")) or is_instance_valid(person.get("riding_service")):
			continue
		var offset: Vector3 = person.global_position-pos
		var ahead := offset.dot(direction)
		if ahead>0 and (offset-direction*ahead).length()<1.6:
			gap = minf(gap,maxf(0,ahead-clearance))
	return gap

func nearest_car(person: Node3D) -> Dictionary:
	for item in cars:
		if not item.get("taken",false) and person.global_position.distance_to(item.node.global_position)<4.0:
			return item
	return {}

func claim_car(person: CharacterBody3D) -> bool:
	var game: Node3D = person.party.game
	if not bool(game.get("scrapland_mode")) and is_instance_valid(game.services):
		game.phone.open_app("rents")
		person._notify("Street vehicles are council rentals. Collect your own vehicle from the depot.")
		return false
	var item := nearest_car(person)
	if item.is_empty():
		return false
	item.taken = true
	invalidate_spatial()
	var pose: Transform3D = item.node.global_transform
	item.node.hide()
	item.node.get_node("ServiceAudio").engine.stop()
	for collider in item.node.find_children("*","CollisionShape3D",true,false):
		collider.set_deferred("disabled",true)
	var rig := preload("res://vehicles/vehicle_factory.gd").make(item.kind)
	rig.transform = pose
	rig.position.y += 0.65
	game.town.add_child(rig)
	var body: VehicleBody3D = rig.get_node("Body")
	body.park()
	game.fleet.append(body)
	await get_tree().physics_frame
	return person.try_enter()

func lane_position(item: Dictionary, distance: float) -> Vector3:
	return Vector3(float(item.get("coordinate",W.CORE_X[maxi(0,int(item.lane))]))+item.offset,LEVEL,distance) if item.vertical else Vector3(distance,LEVEL,float(item.get("coordinate",W.CORE_Z[maxi(0,int(item.lane))]))+item.offset)

func _collect_vehicle_nodes() -> Array[Node3D]:
	var nodes: Array[Node3D] = []
	for item in cars:
		if not item.get("taken",false): nodes.append(item.node)
	for node in autonomous_nodes:
		if is_instance_valid(node): nodes.append(node)
	if is_instance_valid(transport): nodes.append_array(transport.buses)
	if is_inside_tree():
		for body in get_tree().get_nodes_in_group("driveable_vehicles"):
			if is_instance_valid(body): nodes.append(body)
	return nodes

func invalidate_spatial() -> void:
	_index_frame = Vector2i(-1,-1)

func _ensure_index() -> void:
	var frame := Vector2i(Engine.get_process_frames(),Engine.get_physics_frames())
	var sizes := Vector3i(cars.size(),autonomous_nodes.size(),transport.buses.size() if is_instance_valid(transport) else 0)
	if frame==_index_frame and sizes==_index_sizes: return
	_index_frame = frame
	_index_sizes = sizes
	_indexed_nodes = _collect_vehicle_nodes()
	_cells.clear()
	_node_cells.clear()
	index_builds+=1
	for node in _indexed_nodes: _insert_cell(node)

func _insert_cell(node: Node3D) -> void:
	var point := node.global_position
	var cell := Vector2i(floori(point.x/CELL_SIZE),floori(point.z/CELL_SIZE))
	if not _cells.has(cell): _cells[cell] = []
	_cells[cell].append(node)
	_node_cells[node.get_instance_id()] = cell

func track_vehicle(node: Node3D) -> void:
	if not spatial_enabled or _index_frame.x<0: return
	var id := node.get_instance_id()
	if not _node_cells.has(id):
		invalidate_spatial()
		return
	var point := node.global_position
	var cell := Vector2i(floori(point.x/CELL_SIZE),floori(point.z/CELL_SIZE))
	var old: Vector2i = _node_cells[id]
	if cell==old: return
	_cells[old].erase(node)
	_insert_cell(node)

func vehicle_nodes() -> Array[Node3D]:
	if not spatial_enabled or not is_inside_tree(): return _collect_vehicle_nodes()
	_ensure_index()
	return _indexed_nodes

func nearby_vehicles(position: Vector3, radius: float) -> Array[Node3D]:
	if not spatial_enabled or not is_inside_tree(): return _collect_vehicle_nodes()
	_ensure_index()
	var nodes: Array[Node3D] = []
	# Padding covers an independently driven body moving during the same frame.
	var reach := radius+4.0
	var min_cell := Vector2i(floori((position.x-reach)/CELL_SIZE),floori((position.z-reach)/CELL_SIZE))
	var max_cell := Vector2i(floori((position.x+reach)/CELL_SIZE),floori((position.z+reach)/CELL_SIZE))
	for x in range(min_cell.x,max_cell.x+1):
		for z in range(min_cell.y,max_cell.y+1):
			for node in _cells.get(Vector2i(x,z),[]):
				if is_instance_valid(node): nodes.append(node)
	return nodes

func _junction_busy(center: Vector3, heading: Vector3, ignore: Node3D) -> bool:
	# A vehicle commits when its centre passes the twelve-metre stop line.
	# Keep the whole box exclusive until it clears. Right-turning buses can
	# otherwise trap an opposing car halfway through their swept turn.
	for node in nearby_vehicles(center,18):
		if node==ignore or not node.visible: continue
		if absf(node.global_position.x-center.x)<11.9 and absf(node.global_position.z-center.z)<11.9:
			# Straight queues and opposite lanes can share green; turning paths stay exclusive.
			if is_instance_valid(ignore) and ignore.get_meta("traffic_straight",false) and node.get_meta("traffic_straight",false) and absf(heading.dot(node.global_basis.z.normalized()))>0.97:
				continue
			return true
	if not is_instance_valid(ignore) or ignore.global_position.distance_to(center)>23:return false
	var key:=Vector2(center.x,center.z)
	var queue:Array=junction_queues.get(key,[])
	queue=queue.filter(func(entry):return is_instance_valid(entry.node) and entry.node.visible and entry.node.global_position.distance_to(center)<26 and simulation_time-float(entry.seen)<1.5)
	var found:=false
	for entry in queue:
		if entry.node==ignore:entry.seen=simulation_time;found=true;break
	if not found:queue.append({"node":ignore,"seen":simulation_time})
	var claim:Dictionary=junction_claims.get(key,{})
	if not claim.is_empty():
		var owner:Node3D=claim.node
		var valid:=is_instance_valid(owner) and owner.visible
		if valid:
			var offset:=owner.global_position-center
			var inside:=absf(offset.x)<12 and absf(offset.z)<12
			valid=offset.length()<24 and (inside or not _has_signal_at(center.x,center.z) or _green(absf(owner.global_basis.z.z)>.7))
			if owner.global_position.distance_to(claim.position)>.3:claim.position=owner.global_position;claim.progress=simulation_time
			valid=valid and (inside or simulation_time-float(claim.progress)<3)
		if not valid:claim={}
	if claim.is_empty() and not queue.is_empty():
		var owner:Node3D=queue.pop_front().node
		claim={"node":owner,"position":owner.global_position,"progress":simulation_time}
	junction_queues[key]=queue;junction_claims[key]=claim
	if claim.is_empty() or claim.node==ignore:return false
	# Parallel straight queues may clear together; crossing/turning approaches
	# wait for the vehicle with the earlier reservation to leave the box.
	return not (ignore.get_meta("traffic_straight",false) and claim.node.get_meta("traffic_straight",false) and absf(heading.dot(claim.node.global_basis.z))>.97)

func pavement_point(point: Vector3) -> Vector3:
	var safe := point
	for x in ROAD_X:
		if absf(point.x-x)<6.4 and W.on_road(Vector3(x,point.y,point.z)): safe.x=x+(7.7 if point.x>=x else -7.7)
	for z in ROAD_Z:
		if absf(point.z-z)<6.4 and W.on_road(Vector3(point.x,point.y,z)): safe.z=z+(7.7 if point.z>=z else -7.7)
	return safe

func pedestrian_may_enter(point: Vector3, movement: Vector3) -> bool:
	if is_instance_valid(game) and bool(game.get("scrapland_mode")):
		return true
	# People already crossing always finish; new crossings yield before the curb.
	for vertical in [true,false]:
		for road in (ROAD_X if vertical else ROAD_Z):
			var on_axis:=Vector3(float(road),point.y,point.z) if vertical else Vector3(point.x,point.y,float(road))
			if not W.on_road(on_axis): continue
			var offset: float = (point.x if vertical else point.z)-float(road)
			var across: float = movement.x if vertical else movement.z
			if absf(offset)>6.0 and absf(offset)<8.0 and offset*across<0 and absf(across)>0.35 and _green(vertical):
				return false
	return true

func in_carriageway(point: Vector3) -> bool:
	return W.on_road(point,6)

func space_clear(pos: Vector3, direction: Vector3, ignore: Node3D) -> bool:
	var right := Vector3(direction.z,0,-direction.x)
	for other in vehicle_nodes():
		if other==ignore or not other.visible or absf(other.global_position.y-pos.y)>3: continue
		var offset: Vector3 = other.global_position-pos
		if offset.length()>12: continue
		var forward := other.global_basis.z.normalized()
		var side := Vector3(forward.z,0,-forward.x)
		var length:float=other.get_meta("traffic_half_length",5.2 if other.is_in_group("city_buses") else 2.3)
		var width:float=other.get_meta("traffic_half_width",1.3 if other.is_in_group("city_buses") else 1.0)
		var separated := false
		for axis in [direction,right,forward,side]:
			var radius: float = absf(direction.dot(axis))*float(ignore.get_meta("traffic_half_length",2.3) if is_instance_valid(ignore) else 2.3)+absf(right.dot(axis))*float(ignore.get_meta("traffic_half_width",1.0) if is_instance_valid(ignore) else 1.0)+absf(forward.dot(axis))*length+absf(side.dot(axis))*width+0.3
			if absf(offset.dot(axis))>radius: separated=true; break
		if not separated: return false
	return true

func path_is_straight(path: PackedVector3Array, index: int, position: Vector3, heading: Vector3) -> bool:
	var previous := position
	var length := 0.0
	for i in range(index,path.size()):
		var offset := path[i]-previous
		if offset.length()>0.05 and heading.dot(offset.normalized())<0.97: return false
		length+=offset.length()
		previous = path[i]
		if length>=27: return true
	return true

func wrap_distance(item: Dictionary, distance: float) -> float:
	var edge:=430.0 if item.get("outer",false) else 157.0
	var wrapped := -edge if distance>edge else edge
	var heading := Vector3(0,0,item.direction) if item.vertical else Vector3(item.direction,0,0)
	# Adjacent opposing lanes are separate spaces. A radial test can trap both
	# opposite-edge cars forever while they each wait for the other's spawn point.
	return wrapped if space_clear(lane_position(item,wrapped),heading,item.node) else clampf(distance,-edge,edge)

func _has_signal_at(x: float,z: float) -> bool:
	# Nine centre distributor junctions and four major ring-road crossings.
	for center_x in [-140.0,40.0,140.0]:
		for center_z in [-120.0,16.0,140.0]:
			if absf(x-center_x)<6 and absf(z-center_z)<6: return true
	return (absf(absf(x)-320)<6 and absf(absf(z)-240)<6)

var junction_cache:Dictionary={}
var junction_claims:Dictionary={}
var junction_queues:Dictionary={}
var simulation_time:=0.0
func _is_junction(center:Vector3) -> bool:
	# The road layout is immutable for this city session. Reuse this spatial fact
	# across every vehicle instead of rechecking all road segments each frame.
	var key:=Vector2(center.x,center.z)
	if not junction_cache.has(key):
		junction_cache[key]=(W.on_road(center+Vector3.RIGHT) or W.on_road(center+Vector3.LEFT)) and (W.on_road(center+Vector3.FORWARD) or W.on_road(center+Vector3.BACK))
	return junction_cache[key]
