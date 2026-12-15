class_name Puppet
extends Node3D
# 联机时别人的车：外观跟着网络位置走（Net.sample 已插值 / 外推），
# 另有一个和真车一样重、不受重力、只和本地车碰撞的碰撞盒，每帧按网络位置设速度。
# 被撞了（物理步后速度和设的差很多）就 0.35 秒内当成自由的车、软弹簧拉回：撞击按两车等质量处理。
# 和 UE 的 AApexDriftVehiclePawn::ApplyPuppetFrame 同一套（见 Tools/net/LAN_PROTOCOL.md）。
# 车的外观（车身 + 轮子）放在子节点 vis 下：随机效果（chaos.gd）的缩放 / 隐身 / 半透明 / 彩虹漆只动它，碰撞盒和名牌不变。

signal bumped(strength: float, pos: Vector3)

const LAYER := 8                # 傀儡碰撞盒的层；本地车 mask 要包含它

var slot := 0
var car_id := ""
var paint := -1
var info: Dictionary = {}
var mats: Dictionary = {}
var body_mesh: MeshInstance3D
var contact: Car.Contact
var _floor_ray := PhysicsRayQueryParameters3D.new()
var _floor_pos := Vector3.INF
var _floor := Plane()
var _on_road := false
var _lamp_flags := -1
var lean := BodyLean.new()    # v2.15 R9 车身侧倾 / 俯仰（lean.gd）：加速度从网络给的速度差出来
var _lean_v := Vector3.ZERO
var _lean_a := Vector3.ZERO
var _lean_ok := false
var _body_lift := 0.0         # 大脚怪只抬车身（cx_shape 记下，侧倾的变换里带上）
var pivots: Array = []
var wheels: Array = []
var vis: Node3D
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
var fx := 0                     # 车辆记录第 59 字节：bit0 氮气 bit1 护盾 bit2 被道具打中 bit3 加速中 bit4 无敌星 bit5 幽灵道具（ItemFx 画特效）
# ---- 随机效果（chaos.gd 设）
var cx_gen := -1                # 已经套用的外观效果版本（-1 = 要重新套，比如刚换了车模）
var cx_ghost := false           # 幽灵车：不和本地车碰撞
var net_ghost := false          # 对方是幽灵（联机幽灵位 / 幽灵道具）：名牌变淡（同 UE）
var cx_lights := false          # 黑夜：车灯常亮
var cx_painted := false         # 彩虹车改过漆色
var _cx_sc := 1.0               # 随机效果的外观缩放 / 半透明（cx_look 设）
var _cx_alpha := 0.0
var _cx_v := Vector3.ONE        # v2.13 随机效果：按轴缩放（纸片车 z = width），cx_shape 设
var cx_hide_tag := false        # 分身术：名牌藏起来（ui.gd 不画），别人分不出真假
var cx_dark := false            # 大脚怪：车漆调深了（cx_paint_reset 还原）
var _piv_y: Array = []          # 四个轮子的原始高度（大脚怪放大轮子时轮心跟着抬）
# ---- 道具（ItemFx 每帧设，只在变了的时候改节点）：别人中了铁砧（压扁 y）/ 万雷（缩小）、带幽灵道具位（bit5，半透明）
var it_wheel_k := 1.0            # 道具全地形的粗齿胎（it_wheels 设）
var _cx_wk := 1.0                # 随机效果给的轮子放大（cx_shape 记下）
var it_scale := Vector3.ONE:
	set(v):
		if v != it_scale:
			it_scale = v
			vis.scale = Vector3.ONE * _cx_sc * it_scale * _cx_v
var it_alpha := 0.0:
	set(v):
		if v != it_alpha:
			it_alpha = v
			_alpha_apply()

func _init() -> void:
	top_level = true
	_floor_ray.collision_mask = 1
	vis = Node3D.new()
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
	add_child(vis)
	add_child(box)

var kit := 0
var kit_lift := 0.0
var smoke_wait := 0.0

func set_car(id: String, p: int, code := 0) -> void:
	code = clampi(code, 0, 1023)
	if id == car_id and p == paint and code == kit and not info.is_empty():
		return
	var idx := 0
	for i in GameData.cars.size():
		if GameData.cars[i]["id"] == id:
			idx = i
	if id != car_id or info.is_empty():
		for c in vis.get_children():
			c.queue_free()
		info = GameData.cars[idx]
		mats = Mats.car_mats(clampi(p, 0, GameData.PAINTS.size() - 1), info["id"])
		_lamp_flags = -1
		var v := Car.build_vis(vis, info, mats)
		body_mesh = v["body"]
		pivots = v["pivots"]
		wheels = v["wheels"]
		_piv_y.clear()
		for pv in pivots:
			_piv_y.append((pv as Node3D).position.y)
		var bx: BoxShape3D = (box.get_child(0) as CollisionShape3D).shape
		var L: float = info.get("length", 4.5)
		var W: float = info.get("width", 2.0)
		var H: float = info.get("height", 1.1)
		box_h = clampf(H - 0.30, 0.6, 1.4)
		bx.size = Vector3(maxf(L, 3.8) - 0.12, box_h, maxf(W, 1.7) - 0.12)
		cx_gen = -1
		cx_painted = false
	elif p != paint:
		var nm := Mats.car_mats(clampi(p, 0, GameData.PAINTS.size() - 1), info["id"])
		for k in nm:
			if mats.has(k):
				mats[k].albedo_color = nm[k].albedo_color
				mats[k].metallic = nm[k].metallic
				mats[k].roughness = nm[k].roughness
		cx_gen = -1
		cx_painted = false
	car_id = id
	paint = p
	kit = code
	kit_lift = Car.KIT_LIFT[(kit >> 4) & 3]
	Car.style_body(body_mesh, info.id, mats, kit)
	for part in vis.find_children("*", "MeshInstance3D", true, false):
		part.layers = Car.PEER_LAYER
	if contact == null:
		contact = Car.Contact.new()
		add_child(contact)
	contact.configure(idx, mats.Paint.albedo_color)
	body_mesh.position.y = _body_lift + kit_lift
	if _cx_alpha > 0.0 or it_alpha > 0.0:
		_alpha_apply()

# 只给镜头附近、已经落地的对手画贴地阴影和湿地倒影。网络只带着地标志，
# 每走 2 米重新采样一次坡面，防止车底的平面在跳台或高架处浮空。
func update_contact(world: World, camera: Camera3D, flags: int) -> void:
	var pos := global_position
	if not Gfx.real or world.quality < 2 or world.cheap or world.lod_k < 1.0 \
			or (flags & Net.F_GROUNDED) == 0 or not vis.visible or vis.position.y != 0.0 \
			or camera.global_position.distance_squared_to(pos) >= 36.0 * 36.0 or camera.is_position_behind(pos):
		contact.visible = false
		_floor_pos = Vector3.INF
		return
	if pos.distance_squared_to(_floor_pos) >= 4.0:
		var up := global_basis.y
		_floor_ray.from = pos + up * 0.6
		_floor_ray.to = pos - up * 0.8
		var hit := get_world_3d().direct_space_state.intersect_ray(_floor_ray)
		_floor_pos = pos
		_on_road = Car.is_road_hit(hit)
		if _on_road:
			_floor = Plane(hit.normal, hit.position)
	if not _on_road or absf(_floor.distance_to(pos)) > 0.45:
		contact.visible = false
		return
	contact.place(_floor.project(pos), _floor.normal, global_basis.x, vis.scale, world.car_reflection(pos), mats)

# 每帧（物理帧）：s = Net.sample() 的结果
func apply(s: Dictionary, dt: float, can_collide: bool) -> void:
	can_collide = can_collide and not cx_ghost
	var rec: Dictionary = s["rec"]
	fx = int(rec.get("fx", 0))
	net_ghost = (int(rec.get("flags", 0)) & Net.F_GHOST) != 0 or (fx & 32) != 0
	var target := Transform3D(s["basis"], s["pos"])
	vel = s["vel"]
	var jump := false
	if not inited or s["tele"] or global_position.distance_to(target.origin) > 15.0:
		global_transform = target
		_floor_pos = Vector3.INF
		inited = true
		jump = true
	else:
		var k := 1.0 - exp(-dt * 14.0)
		var pred := global_position + vel * dt
		var q := Quaternion(global_transform.basis.orthonormalized()).slerp(Quaternion(target.basis.orthonormalized()), 1.0 - exp(-dt * 18.0))
		global_transform = Transform3D(Basis(q), pred.lerp(target.origin, k))
	visible = true
	# v2.15 R9 车身侧倾 / 俯仰：速度差 / dt 平滑 60 ms 当加速度；瞬移、速度跳变超过 25 m/s 时重来
	if Gfx.real and body_mesh != null and pivots.size() == 4 and dt > 0.0:
		if jump or not _lean_ok or vel.distance_to(_lean_v) > 25.0:
			_lean_a = Vector3.ZERO
			lean.reset()
			_lean_ok = true
		else:
			_lean_a = _lean_a.lerp((vel - _lean_v) / dt, 1.0 - exp(-dt / 0.06))
		_lean_v = vel
		var lb := global_transform.basis
		lean.step(_lean_a.dot(lb.x), _lean_a.dot(lb.z), dt)
		var w0 := (pivots[0] as Node3D).position
		var w2 := (pivots[2] as Node3D).position
		body_mesh.transform = lean.xform(w0.x, w2.x, absf(w0.z), _body_lift + kit_lift)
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
	# 刹车或开关灯时才更新材质。换车会新建材质，需要重新应用一次。
	var lamps := int(rec["flags"]) & (Net.F_LIGHTS | Net.F_BRAKE)
	if cx_lights:
		lamps |= Net.F_LIGHTS
	if lamps != _lamp_flags:
		_lamp_flags = lamps
		var lit := (lamps & Net.F_LIGHTS) != 0
		mats.Tail.emission_energy_multiplier = Mats.tail_energy((lamps & Net.F_BRAKE) != 0, lit)
		mats.Head.emission_energy_multiplier = 3.5 if lit else 0.8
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

# ---- 随机效果的外观（chaos.gd 调；效果开始 / 结束时各一次，不是每帧）
# sc 外观缩放（巨无霸 / 迷你车，碰撞盒不变），gone 隐身（名牌照常，Items 的护盾 / 氮气特效也照常），alpha 半透明度（0 = 不透明）
func cx_look(sc: float, gone: bool, alpha: float) -> void:
	_cx_sc = sc
	_cx_alpha = alpha
	vis.scale = Vector3.ONE * sc * it_scale * _cx_v
	vis.visible = not gone
	_alpha_apply()

# v2.13 随机效果的外观（效果开始 / 结束时各一次）：lift 整个外观抬高（反重力悬浮）、body_lift 只抬车身（大脚怪）、
# wheel_k 轮子放大（轮心跟着抬，轮底贴地）、flat 轮子横过来（悬浮）、look_v 按轴缩放（纸片车）。碰撞盒、名牌不变
func cx_shape(lift: float, body_lift: float, wheel_k: float, flat: bool, look_v: Vector3) -> void:
	_cx_v = look_v
	_cx_wk = wheel_k
	vis.position = Vector3(0.0, lift, 0.0)
	vis.scale = Vector3.ONE * _cx_sc * it_scale * _cx_v
	_body_lift = body_lift
	if body_mesh != null:
		body_mesh.position.y = body_lift + kit_lift
	var rf: float = info.get("rf", 0.32)
	var rr: float = info.get("rr", 0.34)
	for i in pivots.size():
		var pv := pivots[i] as Node3D
		var y0: float = _piv_y[i] if i < _piv_y.size() else pv.position.y
		var wk := wheel_k * it_wheel_k
		pv.position.y = y0 + (wk - 1.0) * (rf if i < 2 else rr)
		pv.scale = Vector3.ONE * wk
		pv.rotation.x = PI * 0.5 if flat else 0.0

# 道具全地形（规格14 §8.2 38）：轮子外观再 × k（乘在随机效果的 wheel_k 上，轮心跟着抬、轮底贴地）。ItemFx 在他 use allterrain 时设、到时还原
func it_wheels(k: float) -> void:
	if k == it_wheel_k:
		return
	it_wheel_k = k
	var rf: float = info.get("rf", 0.32)
	var rr: float = info.get("rr", 0.34)
	for i in pivots.size():
		var pv := pivots[i] as Node3D
		var y0: float = _piv_y[i] if i < _piv_y.size() else pv.position.y
		var wk := _cx_wk * k
		pv.position.y = y0 + (wk - 1.0) * (rf if i < 2 else rr)
		pv.scale = Vector3.ONE * wk

# 半透明：随机效果的和道具幽灵的取大的
func _alpha_apply() -> void:
	var fade := maxf(_cx_alpha, it_alpha)
	Car.fade_visuals(vis.find_children("*", "MeshInstance3D", true, false), mats, fade)
	if contact != null:
		contact.mat.set_shader_parameter("opacity", 1.0 - fade)

# 彩虹车：直接改这辆车的车漆材质颜色；cx_paint_reset 按它的漆色还原
func cx_paint(c: Color) -> void:
	Car.tint_body(mats, c, c)
	if contact != null:
		contact.mat.set_shader_parameter("paint", mats.Paint.albedo_color)
	cx_painted = true

func cx_paint_reset() -> void:
	cx_painted = false
	cx_dark = false
	Car.restore_body_color(mats, paint)
	if contact != null:
		contact.mat.set_shader_parameter("paint", mats.Paint.albedo_color)
