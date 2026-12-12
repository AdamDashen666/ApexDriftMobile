extends RefCounted

# 每 100 ms 记录一次，按时间插值播放，按路线距离对比分段。
const STRIDE := 9
const MAX_SAMPLES := 9000
var model: Node3D
var reference := PackedFloat32Array()
var recording := PackedFloat32Array()
var candidate := PackedFloat32Array()
var teleports := 0
var cursor := 0
var split := 0
var delta := 0.0
var map_id := ""

func clear() -> void:
	if is_instance_valid(model):
		model.queue_free()
	model = null
	reference = PackedFloat32Array()
	recording = PackedFloat32Array()
	candidate = PackedFloat32Array()
	split = 0
	cursor = 0
	map_id = ""

func begin(game) -> void:
	clear()
	map_id = game.world.map_id
	teleports = game.car.teleports
	var key := GameData.rec_key(Save.map, GameData.LAP_KEY)
	var entry: Variant = Save.ghosts.get(map_id)
	# 旧存档只写了采样数组，在本局成绩更新前记下它对应的车型。
	if entry is PackedFloat32Array and valid(entry, float(Save.best.get(key, 0.0))):
		entry = {"car": Save.best_meta.get(key, {}).get("car", ""), "samples": entry}
		Save.ghosts[map_id] = entry
	if not entry is Dictionary or not entry.get("car") is String:
		return
	var data: Variant = entry.get("samples")
	if not data is PackedFloat32Array or data.size() < STRIDE or not valid(data, data[-STRIDE]):
		return
	if not Referee.record_ok(key, data[-STRIDE], entry):
		return
	var car_id: String = entry.car
	for info in GameData.cars:
		if info.id != car_id:
			continue
		reference = data
		model = Node3D.new()
		game.add_child(model)
		var glass := StandardMaterial3D.new()
		glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		glass.albedo_color = Color(0.2, 0.8, 1.0, 0.32)
		glass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		Car.build_vis(model, info, {"Dark": glass})
		for mesh in model.find_children("*", "MeshInstance3D", true, false):
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		model.hide()
		break

func save_candidate(car_id: String) -> bool:
	if candidate.size() < STRIDE or not valid(candidate, candidate[-STRIDE]):
		return false
	if not reference.is_empty() and reference[-STRIDE] <= candidate[-STRIDE]:
		return false
	var key := GameData.rec_key(Save.map, GameData.LAP_KEY)
	if not Referee.record_ok(key, candidate[-STRIDE], {"car": car_id}):
		return false
	Save.ghosts[map_id] = {"car": car_id, "samples": candidate}
	reference = candidate
	return true

static func valid(data: PackedFloat32Array, duration: float) -> bool:
	if data.size() < STRIDE * 2 or data.size() % STRIDE != 0 or data.size() > STRIDE * MAX_SAMPLES:
		return false
	if duration <= 15.0 or not is_equal_approx(data[-STRIDE], duration):
		return false
	for i in range(0, data.size(), STRIDE):
		for k in STRIDE:
			if not is_finite(data[i+k]) or absf(data[i+k]) > 100000.0:
				return false
		if i and (data[i] <= data[i-STRIDE] or data[i+1] < data[i+1-STRIDE]):
			return false
		if not is_equal_approx(rotation(data, i).length_squared(), 1.0):
			return false
	return true

static func rotation(data: PackedFloat32Array, i: int) -> Quaternion:
	return Quaternion(data[i+5], data[i+6], data[i+7], data[i+8])

func sample(car: Car, sec: float, meters: float) -> void:
	var p := car.global_position
	var q := car.global_basis.get_rotation_quaternion()
	var d := maxf(0.0 if recording.is_empty() else recording[-STRIDE+1], meters)
	recording.append_array(PackedFloat32Array([sec,d,p.x,p.y,p.z,q.x,q.y,q.z,q.w]))

func lap(car: Car, sec: float, length: float) -> void:
	if car.teleports == teleports and recording.size() >= 2 * STRIDE and (candidate.is_empty() or sec < candidate[-STRIDE]):
		sample(car, sec, length)
		if valid(recording, sec):
			candidate = recording
	recording = PackedFloat32Array()
	teleports = car.teleports
	cursor = 0
	split = 0

func tick(car: Car, sec: float, meters: float) -> void:
	if car.teleports == teleports and recording.size() < STRIDE * MAX_SAMPLES and (recording.is_empty() or sec >= recording[-STRIDE] + 0.1):
		sample(car, sec, meters)
	if model == null:
		return
	var end := reference.size() - STRIDE
	while cursor + STRIDE < end and reference[cursor+STRIDE] <= sec:
		cursor += STRIDE
	var ratio := clampf(inverse_lerp(reference[cursor], reference[cursor+STRIDE], sec), 0, 1)
	var i := cursor + 2
	var p := Vector3(reference[i], reference[i+1], reference[i+2])
	i += STRIDE
	p = p.lerp(Vector3(reference[i], reference[i+1], reference[i+2]), ratio)
	model.global_transform = Transform3D(Basis(rotation(reference, cursor).slerp(rotation(reference, cursor+STRIDE), ratio)), p)
	model.visible = sec <= reference[end] and p.distance_squared_to(car.global_position) > 6.25
	var section := floori(meters / 250.0)
	if section > split and meters <= reference[end+1]:
		split = section
		var j := STRIDE
		while j < end and reference[j+1] < meters:
			j += STRIDE
		var from := j - STRIDE
		var span := maxf(0.001, reference[j+1] - reference[from+1])
		delta = sec - lerpf(reference[from], reference[j], clampf((meters-reference[from+1])/span, 0, 1))
