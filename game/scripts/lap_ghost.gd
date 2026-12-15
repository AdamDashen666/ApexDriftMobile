extends RefCounted

# 每 100 ms 记录一次。车模按时间回放，追时按当前路线米数插值。
const STRIDE := 9
const MAX_SAMPLES := 9000
enum Trace { CLEAN, RESET, INCOMPLETE }
var model: Node3D
var reference := PackedFloat32Array()
var recording := PackedFloat32Array()
var candidate := PackedFloat32Array()
var pending_laps := {}
var splits: Array[Dictionary] = []
var _timed_model := ""
var _slot := 0
var _assist := 0
var _manual := false
var _points := []
var teleports := 0
var cursor := 0
var has_delta := false
var delta := 0.0
var map_id := ""
var _previous_m := -1.0
var _trace := Trace.CLEAN
var _saved_duration := INF
var _model_info := {}
var _parts := {}
var _model_kit := 0
var _candidate_kit := 0
var _spline_m := 0.0

func _rewind() -> void:
	cursor = 0
	has_delta = false
	delta = 0.0
	_previous_m = -1.0
	if is_instance_valid(model):
		model.hide()

func clear() -> void:
	_rewind()
	if is_instance_valid(model):
		model.queue_free()
	model = null
	reference = PackedFloat32Array()
	recording = PackedFloat32Array()
	candidate = PackedFloat32Array()
	pending_laps.clear()
	splits.clear()
	_timed_model = ""
	_trace = Trace.CLEAN
	_saved_duration = INF
	_model_info = {}
	_parts.clear()
	_model_kit = 0
	_candidate_kit = 0
	_spline_m = 0.0
	map_id = ""

func begin(game) -> void:
	clear()
	map_id = game.world.map_id
	teleports = game.car.teleports
	var track: Track = game.world.track
	if track == null or track.cp == null or track.cp.k < 2:
		return
	_begin_timed_lap(game.car)
	_spline_m = track.length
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
	if absf(data[-STRIDE+1] - track.cp.route_m) > 1.0:
		return
	var saved_length: Variant = entry.get("spline_m", 0.0)
	if not (saved_length is float or saved_length is int) or not is_finite(saved_length):
		return
	if saved_length != 0.0 and absf(saved_length - _spline_m) > 1.0:
		return
	if not Referee.record_ok(key, data[-STRIDE], entry):
		return
	for info in GameData.cars:
		if info.id == entry.car:
			if saved_length == 0.0:
				data = _reindex_legacy(track, data)
				track.query(game.car.global_position, game.car.hint)
			_saved_duration = data[-STRIDE]
			var kit: Variant = entry.get("kit", 0)
			_set_reference(game, info, data, kit if kit is int and kit >= 0 and kit <= 1023 else 0)
			break

# 弯道上到下个门的直线距离可能增大。追时沿样条计量，发车线两侧以实际过门为准。
static func lap_meters(cp: Checkpoints, s: float, first_sector: bool) -> float:
	var u := cp.u_of(s)
	if (first_sector and u > (cp.L + cp.gu[1]) * 0.5) or (not first_sector and u < cp.gu[1] * 0.5):
		return 0.0
	return cp.s_to_prog(s, 1)

# 旧轨迹保留了世界坐标，读取时重建内存中的里程列，原存档仍可直接读取。
static func _reindex_legacy(track: Track, source: PackedFloat32Array) -> PackedFloat32Array:
	var out := source.duplicate()
	var hint := -1
	var previous := 0.0
	for i in range(0, out.size() - STRIDE, STRIDE):
		track.query(Vector3(out[i+2], out[i+3], out[i+4]), hint)
		hint = track.q_i
		var meters := lap_meters(track.cp, track.q_s, source[i+1] < track.cp.R[1])
		previous = maxf(previous, meters)
		out[i+1] = previous
	out[-STRIDE+1] = track.cp.route_m
	return out

func _set_reference(parent: Node, info: Dictionary, data: PackedFloat32Array, kit: int) -> void:
	reference = data
	if is_instance_valid(model):
		if _model_info.id == info.id and _model_kit == kit:
			return
		model.hide()
		model.queue_free()
	_model_info = info
	_model_kit = kit
	model = Node3D.new()
	model.hide()
	parent.add_child(model)
	var glass := StandardMaterial3D.new()
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.albedo_color = Color(0.2, 0.8, 1.0, 0.32)
	glass.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_parts = Car.build_vis(model, info, {"Dark": glass}, false)
	Car.style_wing(_parts.body, info.id, kit, {"Dark": glass})
	_parts.body.position.y = Car.KIT_LIFT[(kit >> 4) & 3]
	for mesh in model.find_children("*", "MeshInstance3D", true, false):
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func save_candidate(car_id: String) -> bool:
	if candidate.size() < STRIDE or not valid(candidate, candidate[-STRIDE]):
		return false
	if _saved_duration <= candidate[-STRIDE]:
		return false
	var key := GameData.rec_key(Save.map, GameData.LAP_KEY)
	if not Referee.record_ok(key, candidate[-STRIDE], {"car": car_id}):
		return false
	# _saved_duration 只代表开局读到的旧档，写盘失败后仍能提交本局轨迹。
	Save.ghosts[map_id] = {"car": car_id, "samples": candidate, "spline_m": _spline_m, "kit": _candidate_kit}
	return true

static func valid(data: PackedFloat32Array, duration: float) -> bool:
	if data.size() < STRIDE * 2 or data.size() % STRIDE != 0 or data.size() > STRIDE * MAX_SAMPLES:
		return false
	if duration <= 15.0 or not is_equal_approx(data[-STRIDE], duration) or data[0] < 0.0 or data[1] < 0.0 or data[-STRIDE+1] <= data[1]:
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

# 只有一整圈使用了同一套驾驶设置才能比较。上一圈的有效成绩保留到结算。
func _begin_timed_lap(car: Car) -> void:
	_timed_model = car.info.id
	_slot = Save.tuning_slot(_timed_model)
	_assist = car.assist
	_manual = car.manual
	_points = Save.tune_for(car.info, _slot)

func _same_setup(car: Car) -> bool:
	return _timed_model == car.info.id and _slot == Save.tuning_slot(_timed_model) and _assist == car.assist and _manual == car.manual

func _record_tuning_lap(car: Car, sec: float) -> void:
	var key := Save.tuning_lap_key(map_id, _timed_model, _slot)
	var best := Save.tuning_lap_for(map_id, car.info, _slot)
	if pending_laps.has(key) and pending_laps[key].points == _points:
		best = pending_laps[key].seconds
	if best <= 0.0 or sec < best:
		pending_laps[key] = {"points": _points, "seconds": sec}

func lap(car: Car, sec: float, length: float, more_laps: bool) -> void:
	if car.teleports != teleports:
		_trace = Trace.RESET
	var changed := not _same_setup(car) or _assist != Save.assist or _manual != Save.manual or _points != Save.tune_for(car.info, _slot)
	if _trace == Trace.CLEAN and recording.size() < 2 * STRIDE:
		_trace = Trace.INCOMPLETE
	if _trace == Trace.CLEAN:
		sample(car, sec, length)
		var key := GameData.rec_key(Save.map, GameData.LAP_KEY)
		if not valid(recording, sec) or absf(recording[-STRIDE+1] - length) > 1.0 or not Referee.record_ok(key, sec, {"car": car.info.id}):
			_trace = Trace.INCOMPLETE
	splits.append({"seconds": sec, "slot": _slot, "trace": _trace, "changed": changed, "gap_cs": -1})
	if _trace == Trace.CLEAN:
		if not changed:
			_record_tuning_lap(car, sec)
		if candidate.is_empty() or sec < candidate[-STRIDE]:
			candidate = recording
			_candidate_kit = car.kit
			# 当局完整快圈立即可追，落盘仍走结算原有的成绩校验。
			if more_laps and sec < _saved_duration:
				_set_reference(car.get_parent(), car.info, candidate, _candidate_kit)
	recording = PackedFloat32Array()
	if more_laps:
		_begin_timed_lap(car)
		sample(car, 0.0, 0.0)
	teleports = car.teleports
	_trace = Trace.CLEAN
	_rewind()

# 交给结算页保留，回放结束仍能查看。按屏幕所示的百分秒相减，避免差一位。
func take_splits() -> Array[Dictionary]:
	var results := splits
	splits = []
	var best := INF
	for entry in results:
		if entry.trace == Trace.CLEAN and not entry.changed:
			best = minf(best, entry.seconds)
	for entry in results:
		if entry.trace == Trace.CLEAN and not entry.changed:
			entry.gap_cs = floori(entry.seconds * 100.0) - floori(best * 100.0)
	return results

# 距离允许出现平台。恰好落在平台取首次到达，离开平台后使用最后一次离开的时间。
static func time_at(data: PackedFloat32Array, meters: float) -> float:
	if data.size() < 2 * STRIDE or not is_finite(meters) or meters < data[1] or meters > data[-STRIDE+1]:
		return -1.0
	var lo := 0
	var hi := floori(float(data.size()) / STRIDE) - 1
	while lo < hi:
		var mid := (lo + hi) >> 1
		if data[mid * STRIDE + 1] < meters:
			lo = mid + 1
		else:
			hi = mid
	var after := lo * STRIDE
	if after == 0 or data[after+1] == meters:
		return data[after]
	var before := after - STRIDE
	return lerpf(data[before], data[after], inverse_lerp(data[before+1], data[after+1], meters))

func tick(car: Car, sec: float, meters: float, started := true, on_route := true) -> void:
	if not _same_setup(car):
		_timed_model = ""
	if car.teleports != teleports:
		teleports = car.teleports
		_trace = Trace.RESET
		recording.clear()
		_rewind()
		_previous_m = meters
		return
	if _trace == Trace.CLEAN and (recording.is_empty() or sec >= recording[-STRIDE] + 0.1):
		# 为冲线保留最后一个样本，长时间停车导致超限时丢弃这一圈。
		if recording.size() >= STRIDE * (MAX_SAMPLES - 1):
			_trace = Trace.INCOMPLETE
			recording.clear()
		else:
			sample(car, sec, meters)
	if reference.is_empty():
		return
	var moving_back := meters < _previous_m - 0.001
	var advancing := _previous_m < 0.0 or meters > _previous_m
	_previous_m = meters
	if not started or not on_route or sec <= 0.0 or meters <= 0.0 or moving_back or (not has_delta and not advancing):
		has_delta = false
		delta = 0.0
		if is_instance_valid(model):
			model.hide()
		return
	var target := time_at(reference, meters)
	has_delta = target >= 0.0
	delta = sec - target if has_delta else 0.0
	if not is_instance_valid(model):
		return
	var end := reference.size() - STRIDE
	if not has_delta or sec > reference[end]:
		model.hide()
		return
	while cursor + STRIDE < end and reference[cursor+STRIDE] <= sec:
		cursor += STRIDE
	var ratio := clampf(inverse_lerp(reference[cursor], reference[cursor+STRIDE], sec), 0, 1)
	var i := cursor + 2
	var p := Vector3(reference[i], reference[i+1], reference[i+2])
	i += STRIDE
	p = p.lerp(Vector3(reference[i], reference[i+1], reference[i+2]), ratio)
	model.global_transform = Transform3D(Basis(rotation(reference, cursor).slerp(rotation(reference, cursor+STRIDE), ratio)), p)
	model.visible = p.distance_squared_to(car.global_position) > 6.25
	if model.visible:
		var travel := lerpf(reference[cursor+1], reference[cursor+STRIDE+1], ratio)
		Car.pose_playback_wheels(_parts, _model_info, travel, 0.0)
