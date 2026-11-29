class_name Puppet
extends Node3D
# 联机时别人的车：外观跟着网络位置走（Net.sample 已插值 / 外推），
# 另有一个和真车一样重、不受重力、只和本地车碰撞的碰撞盒，每帧按网络位置设速度。
# 被撞了（物理步后速度和设的差很多）就 0.35 秒内当成自由的车、软弹簧拉回：撞击按两车等质量处理。
# 和 UE 的 AApexDriftVehiclePawn::ApplyPuppetFrame 同一套（见 Tools/net/LAN_PROTOCOL.md）。

signal bumped(strength: float, pos: Vector3)

const LAYER := 8                # 傀儡碰撞盒的层；本地车 mask 要包含它

var slot := 0
var car_id := ""
var paint := -1
var info: Dictionary = {}
var mats: Dictionary = {}
var body_mesh: MeshInstance3D
var pivots: Array = []
var wheels: Array = []
var box: RigidBody3D
var box_h := 0.6
var vel := Vector3.ZERO
var collide := true
var inited := false
var bump_t := 10.0
var bumps := 0
var _set_vel := Vector3.ZERO
var _set_ok := false
var _want := Transform3D.IDENTITY
var _rot := [0.0, 0.0]
var name_tag := ""

func _init() -> void:
	top_level = true
	box = RigidBody3D.new()
	box.top_level = true
	box.gravity_scale = 0.0
	box.mass = 1400.0
	box.lock_rotation = true
	box.continuous_cd = true
	box.can_sleep = false
	box.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	box.linear_damp = 0.0
	box.collision_layer = LAYER
	box.collision_mask = 4
	var pm := PhysicsMaterial.new()
	pm.friction = 0.1
	pm.bounce = 0.05
	box.physics_material_override = pm
	var cs := CollisionShape3D.new()
	cs.shape = BoxShape3D.new()
	box.add_child(cs)

func _ready() -> void:
	add_child(box)

func set_car(id: String, p: int) -> void:
	if id == car_id and p == paint:
		return
	var idx := 0
	for i in GameData.cars.size():
		if GameData.cars[i]["id"] == id:
			idx = i
	if id != car_id:
		for c in get_children():
			if c != box:
				c.queue_free()
		info = GameData.cars[idx]
		mats = Mats.car_mats(clampi(p, 0, GameData.PAINTS.size() - 1), info["id"])
		var v := Car.build_vis(self, info, mats)
		body_mesh = v["body"]
		pivots = v["pivots"]
		wheels = v["wheels"]
		var bx: BoxShape3D = (box.get_child(0) as CollisionShape3D).shape
		var L: float = info.get("length", 4.5)
		var W: float = info.get("width", 2.0)
		var H: float = info.get("height", 1.1)
		box_h = clampf(H - 0.30, 0.6, 1.4)
		bx.size = Vector3(maxf(L, 3.8) - 0.12, box_h, maxf(W, 1.7) - 0.12)
	elif p != paint:
		var nm := Mats.car_mats(clampi(p, 0, GameData.PAINTS.size() - 1), info["id"])
		for k in nm:
			if mats.has(k):
				mats[k].albedo_color = nm[k].albedo_color
				mats[k].metallic = nm[k].metallic
				mats[k].roughness = nm[k].roughness
	car_id = id
	paint = p

# 每帧（物理帧）：s = Net.sample() 的结果
func apply(s: Dictionary, dt: float, can_collide: bool) -> void:
	var rec: Dictionary = s["rec"]
	var target := Transform3D(s["basis"], s["pos"])
	vel = s["vel"]
	var jump := false
	if not inited or s["tele"] or global_position.distance_to(target.origin) > 15.0:
		global_transform = target
		inited = true
		jump = true
	else:
		var k := 1.0 - exp(-dt * 14.0)
		var pred := global_position + vel * dt
		var q := Quaternion(global_transform.basis.orthonormalized()).slerp(Quaternion(target.basis.orthonormalized()), 1.0 - exp(-dt * 18.0))
		global_transform = Transform3D(Basis(q), pred.lerp(target.origin, k))
	visible = true
	# 轮子：前轮转角、自转
	if pivots.size() == 4 and not info.is_empty():
		var vl := global_transform.basis.inverse() * vel
		var rf: float = info.get("rf", 0.32)
		var rr: float = info.get("rr", 0.34)
		_rot[0] = fmod(_rot[0] + vl.x / rf * dt, TAU)
		_rot[1] = fmod(_rot[1] + vl.x / rr * dt, TAU)
		for i in 4:
			if i < 2:
				(pivots[i] as Node3D).rotation.y = -deg_to_rad(float(rec["steer"]))
			(wheels[i] as Node3D).rotation.z = -_rot[0 if i < 2 else 1]
	# 灯
	var fl := int(rec["flags"])
	if mats.has("Tail"):
		mats["Tail"].emission_energy_multiplier = 2.6 if (fl & Net.F_BRAKE) != 0 else 0.55
	if mats.has("Head"):
		mats["Head"].emission_energy_multiplier = 3.5 if (fl & Net.F_LIGHTS) != 0 else 0.8
	# 碰撞盒
	if can_collide != collide:
		collide = can_collide
		box.collision_layer = LAYER if collide else 0
		box.collision_mask = 4 if collide else 0
		_set_ok = false
	var want := global_transform.origin + global_transform.basis.y * (0.22 + box_h * 0.5)
	var have := box.global_position
	var act := box.linear_velocity
	if _set_ok and collide and act.distance_to(_set_vel) > 1.5:
		if bump_t > 0.25:
			bumps += 1
			bumped.emit(act.distance_to(_set_vel), have)
		bump_t = 0.0
	bump_t += dt
	var v: Vector3
	if jump or want.distance_to(have) > 6.0:
		box.global_transform = Transform3D(global_transform.basis, want)
		v = vel
	else:
		box.global_transform = Transform3D(global_transform.basis, have)
		var soft := act + ((want - have) * 30.0 + (vel - act) * 4.0) * dt
		var rigid := vel + (want - have) * 12.0
		v = soft.lerp(rigid, clampf((bump_t - 0.35) / 0.25, 0.0, 1.0))
	v = v.limit_length(150.0)
	box.linear_velocity = v
	box.angular_velocity = Vector3.ZERO
	_set_vel = v
	_set_ok = true
