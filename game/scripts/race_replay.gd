extends RefCounted

# 固定 20 Hz 的本车轨迹。存绝对时间，低帧率下也能按真实间隔插值。
const LIMIT := 401
const LABELS := ["漂移", "超车", "碰撞", "滑索"]
var frames: Array[Transform3D] = []
var times := PackedFloat64Array()
var marks := PackedByteArray()
var travel := PackedFloat64Array()
var steering := PackedFloat32Array()
var resets := PackedInt64Array()
var parts := {}
var info := {}
var head := 0
var count := 0
var clock := 0.0
var previous := 0
var pending := 0
var rank := 0
var cursor := 0
var time := 0.0
var speed := 1.0
var angle := 0.0
var height := 2.4
var distance := 7.5
var model: Node3D
var camera: Camera3D
var back := ""
var hidden: Array[Node3D] = []

func _init() -> void:
	frames.resize(LIMIT)
	times.resize(LIMIT)
	marks.resize(LIMIT)
	travel.resize(LIMIT)
	steering.resize(LIMIT)
	resets.resize(LIMIT)

func reset() -> void:
	head = 0
	count = 0
	clock = 0
	previous = 0
	pending = 0
	rank = 0

func index(i: int) -> int:
	return (head + i) % LIMIT

func _continuous(i: int, j: int) -> bool:
	return resets[i] == resets[j] and frames[i].origin.distance_squared_to(frames[j].origin) < 225.0

func record(car: Car, dt: float, position: int) -> void:
	clock += dt
	var bits := int(car.drift_on) | (int(car.fx_bits() & Car.FX_COLLISION != 0) << 2) | (int(car.it_zip) << 3)
	pending |= bits & ~previous
	if position > 0 and rank > position:
		pending |= 2
	previous = bits
	rank = position
	if count > 0 and clock - times[index(count-1)] < 0.04999:
		return
	while count > 0 and (count >= LIMIT or clock - times[head] > 20.00001):
		head = index(1)
		count -= 1
	var slot := index(count)
	frames[slot] = car.visual_xf()
	steering[slot] = car.steer_vis
	resets[slot] = car.teleports
	travel[slot] = 0.0
	if count > 0:
		var last := index(count - 1)
		travel[slot] = travel[last]
		if _continuous(last, slot):
			travel[slot] += (frames[slot].origin - frames[last].origin).dot(frames[last].basis.x)
	times[slot] = clock
	marks[slot] = pending
	pending = 0
	count += 1

func open(game) -> void:
	if count < 2 or camera != null:
		return
	back = game.ui.screen
	game.ui.screen = "replay"
	model = Node3D.new()
	game.add_child(model)
	info = game.car.info
	var materials := Mats.car_mats(game.car.paint_i, info.id)
	parts = Car.build_vis(model, info, materials)
	Car.style_body(parts.body, info.id, materials, game.car.kit)
	parts.body.position.y = game.car.kit_lift
	for node in [game.car.vis, game.car.blob, game.lap_ghost.model]:
		if is_instance_valid(node) and node.visible:
			hidden.append(node)
			node.hide()
	camera = Camera3D.new()
	game.add_child(camera)
	camera.fov = 68
	camera.make_current()
	time = times[head]
	speed = 1.0
	cursor = 0
	angle = 0.0
	advance(0.0)

func close(game) -> void:
	if camera == null:
		return
	game.ui.screen = back
	game.cam.make_current()
	camera.queue_free()
	model.queue_free()
	camera = null
	model = null
	parts.clear()
	info = {}
	for node in hidden:
		if is_instance_valid(node):
			node.show()
	hidden.clear()

func action(game, id: String) -> void:
	match id:
		"replay_exit": close(game)
		"replay_speed": speed = 0.25 if speed == 1.0 else (0.0 if speed > 0.0 else 1.0)
		"replay_left": angle -= PI / 6.0
		"replay_right": angle += PI / 6.0
		"replay_height": height = 1.2 if height > 5.0 else height + 1.5
		"replay_zoom": distance = 5.0 if distance > 10.0 else distance + 2.0
		"replay_next":
			time = times[head]
			for i in range(cursor + 1, count):
				if marks[index(i)] != 0:
					time = times[index(i)]
					break
			cursor = 0
	if camera != null:
		advance(0)

func advance(dt: float) -> void:
	time += dt * speed
	if time > times[index(count-1)]:
		time = times[head]
		cursor = 0
	while cursor + 1 < count and times[index(cursor+1)] <= time:
		cursor += 1
	var i := index(cursor)
	var j := index(mini(count-1, cursor+1))
	var k := 0.0
	var pose := frames[i]
	if j != i and _continuous(i, j):
		k = clampf((time - times[i]) / (times[j] - times[i]), 0.0, 1.0)
		pose = pose.interpolate_with(frames[j], k)
	model.global_transform = pose
	Car.pose_playback_wheels(parts, info, lerpf(travel[i], travel[j], k), lerpf(steering[i], steering[j], k))
	var center := pose.origin + Vector3.UP * 0.65
	var forward := pose.basis.x.slide(Vector3.UP).normalized()
	if forward.is_zero_approx():
		forward = Vector3.RIGHT
	camera.look_at_from_position(center - forward.rotated(Vector3.UP, angle) * distance + Vector3.UP * height, center)

func event_text() -> String:
	for i in range(cursor,-1,-1):
		if time-times[index(i)] > 1.2:
			break
		var bits := marks[index(i)]
		if bits != 0:
			var labels := PackedStringArray()
			for bit in 4:
				if bits & (1 << bit):
					labels.append(LABELS[bit])
			return " · ".join(labels)
	return ""
