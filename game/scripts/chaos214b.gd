class_name Chaos214B
extends Node3D
# v2.14 随机效果 B 段（规格14 §8.7 82 / 84 / 87）：地板是岩浆、大海啸、小黄鸭。Chaos214 的子节点 b，
# begin / end / tick / frame / idle / warm 从 Chaos214 转过来（工具函数用 Chaos214 的）。只判自己的车，别人的按网络位置画。
# 用到 v2.14 的比赛逻辑：每个车轮在不在路面上（Car.lava_wheels，规格14 §1.8）、水面支撑（Car.water_top_cx，和道具全地形同一套）、
# 进度 ↔ 样条位置（ChaosWorld._prog_s / _my_s，规格14 §1.11）。
# 岩浆的地面变色读全局着色器参数 lava（不改 project.godot：native 号不变，启动时由 ensure_globals 在运行时加；mats.gd 的地形着色器读它变岩浆，
# 路边的草、地表散布的着色器读它缩没）；
# 这里另画火星、车上的火、暖色的雾。

const SLOTS := 8
const ROAD_HW := 8.95          # 路面半宽（规格14 §1.1：只给摆放 / 判定范围用）
const FAR := 400.0             # 只画自己沿样条 ±400 米内的
const EMBER_N := 64
const FOAM_N := 3
const LAVA_FOG := Color(0.62, 0.2, 0.06)
const WAVE_SHADER := """
shader_type spatial;
render_mode blend_mix, cull_disabled, depth_draw_opaque, specular_schlick_ggx;
uniform vec3 deep : source_color = vec3(0.05, 0.30, 0.42);
uniform vec3 foam : source_color = vec3(0.92, 0.97, 1.0);
uniform float hgt = 7.0;
varying float vy;
varying float vx;
void vertex() {
	float w = sin(VERTEX.z * 0.35 + TIME * 2.2) * 0.35 + sin(VERTEX.z * 0.9 - TIME * 3.1) * 0.15;
	VERTEX.y += w * smoothstep(-20.0, 0.0, VERTEX.x) * step(0.3, VERTEX.y);
	VERTEX.x += w * 0.6 * smoothstep(0.4, 1.0, VERTEX.y / hgt);
	vy = VERTEX.y / hgt;
	vx = VERTEX.x;
}
void fragment() {
	float f = smoothstep(0.78, 0.98, vy) + 0.35 * smoothstep(0.0, 2.5, vx);
	float n = 0.5 + 0.5 * sin(vx * 1.7 + TIME * 4.0) * sin(UV.x * 90.0 - TIME * 2.0);
	vec3 c = mix(deep, foam, clamp(f * (0.7 + 0.3 * n), 0.0, 1.0));
	ALBEDO = c;
	ROUGHNESS = 0.15;
	METALLIC = 0.0;
	ALPHA = mix(0.78, 0.95, vy);
}
"""

var c2                             # Chaos214（不写类型：互相引用）
var id := ""
var stat := {}
# ---- 82 地板是岩浆
var _lv_on_t := 0.0                # ≥ 2 个轮子在岩浆上连续多久
var _lv_burn := false              # 着火了（之后只要还有 ≥ 2 个轮子在岩浆上，每 tick_s 秒烧一下）
var _lv_next := 0.0
var _lv_fire := 0.0                # 火焰还要画多久（离开岩浆再烧 1 秒，只是样子）
var _lv_k := 0.0                   # 画面过渡（Chaos214 的 _view_frame 按 fade_s 给）
# ---- 84 大海啸
var _ts_s0 := 0.0                  # 生效时浪在本端样条上的位置
var _ts_prev := INF                # 上一个物理帧“自己 − 浪”的样条距离（> 0 = 自己在浪前面）
var _ts_done := false              # 这次效果已经被卷过（每人每次最多一次）
var _ts_until := 0.0               # 卷入到什么时候
var _ts_splash := 0.0              # 屏幕被水糊（2 秒淡出）
var _ts_d := 0.0                   # 自己离浪多远（HUD）
# ---- 画面
var _ember_mm: MultiMesh
var _ember_p := PackedVector3Array()
var _ember_v := PackedVector3Array()
var _ember_age := PackedFloat32Array()
var _ember_life := PackedFloat32Array()
var _ember_head := 0
var _ember_acc := 0.0
var _fire: MeshInstance3D          # 自己车上的火
var _wave: MeshInstance3D
var _wave_mat: ShaderMaterial
var _duck_mm: MultiMesh
var _spray_t := 0.0

# 全局着色器参数 lava（规格14 §8.9）：启动时在运行时加（Chaos 在 main._ready 里建，早于加载地图，所以地图的着色器编的时候已经有了）。
# 注册统一在 Mats.ensure_globals（整个进程只加一次；Mats 编读它的着色器前也会调）。
# 不用 global_shader_parameter_get_list 判断有没有：那个函数只在编辑器里能用，正式版 / CI 里一调就报错
static func ensure_globals() -> void:
	Mats.ensure_globals()

func _ready() -> void:
	ensure_globals()
	_build()

func _f(k: String, d := 0.0) -> float:
	return float(c2.p.get(k, d))

func _st(k: String, add := 1) -> void:
	stat[k] = int(stat.get(k, 0)) + add

# ------------------------------------------------------------------ 生效 / 结束（Chaos214.begin / end 调）
func begin(eid: String, e: Dictionary) -> void:
	id = eid
	stat.clear()
	var car: Car = c2._car()
	match id:
		"lava_floor":
			_lv_on_t = 0.0
			_lv_burn = false
			_lv_next = 0.0
			_lv_fire = 0.0
		"tsunami":
			# EFFECT 的 s = 在赛的人里进度最小的那个的进度 − behind（路线米，房主算）；各端换成本端样条位置（规格14 §1.11）
			var cw = c2.ch._cw
			var s := float(e.get("s", float(cw._prog(c2._me())) - _f("behind", 150.0)))
			_ts_s0 = float(cw._prog_s(s))
			_ts_prev = INF
			_ts_done = false
			_ts_until = 0.0
			stat["s0"] = _ts_s0
		"ducks":
			if bool(c2.mine) and car != null:
				car.water_top_cx = _f("water_top", 0.6)

func end() -> void:
	var car: Car = c2._car()
	if id == "ducks" and car != null:
		car.water_top_cx = 0.0
	id = ""
	_lv_burn = false
	_lv_fire = 0.0
	_ts_until = 0.0
	_hide()

func _hide() -> void:
	_ember_mm.visible_instance_count = 0
	for i in EMBER_N:
		_ember_age[i] = 99.0
	_fire.visible = false
	_wave.visible = false
	_duck_mm.visible_instance_count = 0

# 全部还原（clear_all）
func clear() -> void:
	end()
	_ts_splash = 0.0
	lava_view(0.0)

# 测试：都还原了没有
func idle() -> String:
	var bad: Array = []
	if id != "":
		bad.append("B 段效果还在 " + id)
	if _wave.visible or _fire.visible or _duck_mm.visible_instance_count > 0 or _ember_mm.visible_instance_count > 0:
		bad.append("浪 / 火 / 鸭子 / 火星没收")
	var car: Car = c2._car()
	if car != null and car.water_top_cx > 0.0:
		bad.append("小黄鸭的水面支撑没关")
	if _lv_k > 0.0:
		bad.append("岩浆的画面没褪")
	return ", ".join(bad)

# ------------------------------------------------------------------ 每个物理帧（只判自己的车）
# 82：每个着地的轮子在岩浆（越野地面，水不算）上：极速 × (1 − top_loss × 轮子数)；≥ 2 个轮子连续 ignite_s 秒 → 着火，
# 之后只要还有 ≥ 2 个轮子在岩浆上，每 tick_s 秒水平速度 × tick_mul、bit2 亮 bit_s 秒。护盾挡不住；无敌星 / 幽灵 / 地狱火 / 子弹头不着火，
# 子弹头的极速倍率也不算；全地形完全不受影响
func lava_tick(dt: float) -> void:
	var car: Car = c2._car()
	var now := Net.now()
	var n := car.lava_wheels if car.grounded > 0 else 0
	if car.at_on or car.it_auto == 1:
		n = 0
	car.cx_top = 1.0 - _f("top_loss", 0.12) * float(n)
	stat["wheels"] = n
	var safe := car.star_t > 0.0 or car.ghost_t > 0.0 or car.cx_immune or car.at_on
	if n >= 2:
		_lv_on_t += dt
	else:
		_lv_on_t = 0.0
		_lv_burn = false
	if not _lv_burn and not safe and _lv_on_t >= _f("ignite_s", 0.6):
		_lv_burn = true
		_lv_next = now
		_st("ignite")
	if _lv_burn and safe:
		_lv_burn = false
	if _lv_burn:
		_lv_fire = 1.0
		if now >= _lv_next:
			_lv_next = now + _f("tick_s", 0.5)
			car.chaos_hmul(_f("tick_mul", 0.9))
			car.hit_t = maxf(car.hit_t, _f("bit_s", 0.6))
			_st("burn")

# 84：浪在本端样条 s_w(t) = s_w0 + speed × t（t = 本地生效后秒数）。自己的样条位置从浪前变到浪后（浪追上了）、横向 |lat| < 8.95 + side_m、
# 离地 < height → carry_s 秒内沿当地样条切线的水平速度至少 carry_v（不够就补到），横向速度每秒衰减 lat_damp。滑索、子弹头期间不卷
func ts_tick(dt: float) -> void:
	var car: Car = c2._car()
	var tr: Track = c2._track()
	if tr == null:
		return
	var now := Net.now()
	var sw := wave_s()
	var my_s := float(c2.ch._cw._my_s(tr))
	var d := tr.ds(my_s, sw)
	_ts_d = d
	if _ts_until > 0.0:
		if now >= _ts_until:
			_ts_until = 0.0
		else:
			_carry(car, tr, my_s, dt)
	elif not _ts_done and car.it_auto == 0 and _ts_prev > 0.0 and d <= 0.0 and _ts_prev - d < 60.0:
		tr.query(car.global_position, car.hint)
		if absf(tr.q_lat) < ROAD_HW + _f("side_m", 30.0) and float(c2._height_above(car.global_position)) < _f("height", 7.0):
			_ts_done = true
			_ts_until = now + _f("carry_s", 1.5)
			_ts_splash = 1.0
			_st("carry")
			stat["carry_at"] = now
			_carry(car, tr, my_s, dt)
			c2._sfx("SFX_Wind_Rush", 0.0, 0.6)
	_ts_prev = d

func wave_s() -> float:
	var tr: Track = c2._track()
	if tr == null:
		return 0.0
	return fposmod(_ts_s0 + _f("speed", 70.0) * float(c2._age()), tr.length)

func _carry(car: Car, tr: Track, my_s: float, dt: float) -> void:
	var tn := ChaosWorld._tan(tr, my_s)
	var v := car.linear_velocity
	var hv := Vector3(v.x, 0.0, v.z)
	var along := hv.dot(tn)
	var lat_v := hv - tn * along
	var want := tn * maxf(along, _f("carry_v", 66.0)) + lat_v * pow(clampf(1.0 - _f("lat_damp", 0.5), 0.0, 1.0), dt)
	car.chaos_kick(want - hv)

# ------------------------------------------------------------------ 每帧（画）
func frame(dt: float) -> void:
	_ts_splash = maxf(0.0, _ts_splash - dt * 0.5)
	if id == "" or c2._car() == null:
		return
	match id:
		"lava_floor":
			_lava_frame(dt)
		"tsunami":
			_wave_frame(dt)
		"ducks":
			_duck_frame(dt)

# 屏幕被水糊的程度（Chaos214 的全屏叠加层，和水下世界共用 water）
func splash() -> float:
	return _ts_splash

# 岩浆的画面过渡（Chaos214._view_frame 按 fade_s 给 k；0 = 还原）：全局着色器参数 lava + 暖色的雾
func lava_view(k: float) -> void:
	if absf(k - _lv_k) < 0.0005 and not (k <= 0.0 and _lv_k > 0.0):
		return
	_lv_k = k
	ensure_globals()
	var w: World = c2._world()
	# 平时地形等用去掉岩浆分支的着色器（v214-perf，World.set_lava_shaders）：开始前换回带岩浆的原版，褪完再换回去
	if w != null and k > 0.0 and not w.lava_want:
		w.set_lava_shaders(true)
	RenderingServer.global_shader_parameter_set(&"lava", k)
	if w != null:
		if k > 0.0:
			w.chaos_view(420.0, 0.35 * k, lerpf(1.0, 0.9, k), 0.0, LAVA_FOG)
		else:
			w.chaos_view(0.0, 0.0, 1.0, 0.0)      # 褪完：雾的颜色也回到平时（同水下世界的还原）
			if w.lava_want:
				w.set_lava_shaders(false)

func _lava_frame(dt: float) -> void:
	var cam: Camera3D = c2.ch.cam
	var car: Car = c2._car()
	# 镜头附近飘火星（从地面附近往上飘，1.5–3 秒）
	if cam != null:
		_ember_acc += dt * 30.0 * _lv_k
		var cp := cam.global_position
		while _ember_acc >= 1.0:
			_ember_acc -= 1.0
			var i := _ember_head
			_ember_head = (_ember_head + 1) % EMBER_N
			var off := Vector3(randf_range(-22.0, 22.0), randf_range(-6.0, -1.0), randf_range(-22.0, 22.0))
			_ember_p[i] = cp + off
			_ember_v[i] = Vector3(randf_range(-0.6, 0.6), randf_range(1.0, 3.0), randf_range(-0.6, 0.6))
			_ember_age[i] = 0.0
			_ember_life[i] = randf_range(1.5, 3.0)
	var n := 0
	for i in EMBER_N:
		if _ember_age[i] >= _ember_life[i]:
			continue
		_ember_age[i] += dt
		_ember_p[i] += _ember_v[i] * dt
		var k := 1.0 - _ember_age[i] / _ember_life[i]
		_ember_mm.set_instance_transform(n, Transform3D(Basis.from_scale(Vector3.ONE * (0.05 + 0.05 * k)), _ember_p[i]))
		n += 1
	_ember_mm.visible_instance_count = n
	# 自己车上的火（着火时，离开岩浆再烧 1 秒）
	_lv_fire = maxf(0.0, _lv_fire - (dt if not _lv_burn else 0.0))
	if _lv_fire > 0.0 and car != null:
		var xf := car.visual_xf()
		_fire.global_transform = Transform3D(Basis.from_scale(Vector3(1.6, 1.4 + 0.4 * randf(), 1.6)), xf.origin + Vector3(0, float(c2._car_h(c2._me())) + 0.5, 0))
		_fire.visible = true
		_spray_t += dt
		if _spray_t > 0.06:
			_spray_t = 0.0
			var fxi: ItemFx = c2._fx()
			if fxi != null:
				fxi.spark(xf.origin + Vector3(randf_range(-1, 1), 1.0, randf_range(-1, 1)), Vector3(0, randf_range(2, 5), 0), Color(1.0, 0.45, 0.1), 0.25, 0.5)
	elif _fire.visible:
		_fire.visible = false

# 浪墙：画自己沿样条 ±400 米内的；前沿冒水花。HUD 的“海啸在你身后 X 米”见 hint
func _wave_frame(dt: float) -> void:
	var tr: Track = c2._track()
	if tr == null:
		return
	var sw := wave_s()
	var my_s := float(c2.ch._cw._my_s(tr))
	if absf(tr.ds(my_s, sw)) > FAR:
		_wave.visible = false
		return
	var pt := tr.point(sw, 0.0)
	var tn := ChaosWorld._tan(tr, sw)
	var rt := Vector3(-tn.z, 0.0, tn.x)
	_wave.global_transform = Transform3D(Basis(tn, Vector3.UP, rt), pt + Vector3(0, -0.3, 0))
	_wave.visible = true
	_spray_t += dt
	var cam: Camera3D = c2.ch.cam
	if _spray_t > 0.05 and cam != null and cam.global_position.distance_to(pt) < 160.0:
		_spray_t = 0.0
		var fxi: ItemFx = c2._fx()
		if fxi != null:
			var hw: float = ROAD_HW + _f("side_m", 30.0)
			for i in FOAM_N:
				var q := pt + rt * randf_range(-hw, hw) + Vector3(0, _f("height", 7.0) * randf_range(0.6, 1.0), 0) + tn * 1.0
				fxi.spark(q, tn * randf_range(8.0, 16.0) + Vector3(0, randf_range(2.0, 6.0), 0), Color(0.9, 0.97, 1.0), 0.45, 0.6)

# HUD（Chaos214.hint_text）
func hint() -> String:
	if id != "tsunami" or not bool(c2.mine):
		return ""
	if _ts_until > 0.0:
		return "被海啸卷走了！"
	if _ts_d >= 0.0:
		return "海啸在你身后 %d 米" % roundi(_ts_d)
	return "海啸在你前面 %d 米" % roundi(-_ts_d)

# 87：所有车（含傀儡）外观换成大号橡皮鸭（车模藏起来，名牌照旧），按 bob_hz 上下晃 bob 米；在水上的身后一道水波
func _duck_frame(dt: float) -> void:
	var t := Net.now()
	var n := 0
	var me := int(c2._me())
	var bob := _f("bob", 0.15)
	var hz := _f("bob_hz", 1.5)
	var slots: Array = [me]
	var pups: Dictionary = c2._pups()
	for s in pups:
		slots.append(int(s))
	_spray_t += dt
	var spray := _spray_t > 0.07
	if spray:
		_spray_t = 0.0
	var fxi: ItemFx = c2._fx()
	var tr: Track = c2._track()
	var wy := INF
	if tr != null and tr.cp != null and tr.cp.has_water:
		wy = tr.cp.water_y
	for s in slots:
		var sl := int(s)
		var xf: Transform3D = c2._xf(sl)
		var vis: Node3D = c2._vis_of(sl)
		if not xf.origin.is_finite() or n >= SLOTS:
			continue
		if vis != null and vis.visible:
			vis.visible = false
		var up := xf.basis.y.normalized()
		var dy := bob * sin(TAU * hz * t + float(sl) * 1.7)
		_duck_mm.set_instance_transform(n, Transform3D(xf.basis.orthonormalized(), xf.origin + up * (dy + 0.05)))
		n += 1
		if spray and fxi != null and is_finite(wy) and absf(xf.origin.y - wy) < 1.0:
			var v: Vector3 = c2._vel(sl)
			if Vector2(v.x, v.z).length() > 3.0:
				var back := xf.origin - xf.basis.x.normalized() * 2.4 + Vector3(0, 0.3, 0)
				fxi.spark(back, -v * 0.1 + Vector3(randf_range(-1.5, 1.5), randf_range(1.0, 2.5), randf_range(-1.5, 1.5)), Color(0.8, 0.92, 1.0), 0.3, 0.6)
	_duck_mm.visible_instance_count = n

# 预热：材质在镜头前很小地画几帧
func warm(on: bool, at: Vector3) -> void:
	# 带岩浆分支的原版着色器也在预热的几帧里画一下（lava = 0，画面一样），第一次“地板是岩浆”时不现编管线
	var w: World = c2._world()
	if w != null and _lv_k <= 0.0:
		w.set_lava_shaders(on)
	var tiny := Transform3D(Basis.from_scale(Vector3.ONE * 0.02), at)
	for nd in [_fire, _wave]:
		(nd as Node3D).visible = on
		if on:
			(nd as Node3D).global_transform = tiny
	for mm in [_ember_mm, _duck_mm]:
		var m3: MultiMesh = mm
		if on:
			m3.set_instance_transform(0, tiny)
			m3.visible_instance_count = 1
		else:
			m3.visible_instance_count = 0

# ------------------------------------------------------------------ 建（_ready 里一次）
func _build() -> void:
	var em := SphereMesh.new()
	em.radius = 1.0
	em.height = 2.0
	em.radial_segments = 6
	em.rings = 3
	var m_ember := Mats.make("chaos_ember", ItemFx.GLOW2_SHADER, {"col": Color(1.0, 0.42, 0.08), "core": 1.0})
	_ember_mm = MultiMesh.new()
	_ember_mm.transform_format = MultiMesh.TRANSFORM_3D
	_ember_mm.mesh = em
	_ember_mm.instance_count = EMBER_N
	_ember_mm.visible_instance_count = 0
	var emi := MultiMeshInstance3D.new()
	emi.multimesh = _ember_mm
	emi.material_override = m_ember
	emi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	emi.custom_aabb = AABB(Vector3(-6000, -300, -6000), Vector3(12000, 1500, 12000))
	add_child(emi)
	_ember_p.resize(EMBER_N)
	_ember_v.resize(EMBER_N)
	_ember_age.resize(EMBER_N)
	_ember_life.resize(EMBER_N)
	for i in EMBER_N:
		_ember_age[i] = 99.0
		_ember_life[i] = 1.0
	var fm := CylinderMesh.new()
	fm.top_radius = 0.0
	fm.bottom_radius = 1.0
	fm.height = 1.6
	fm.radial_segments = 10
	fm.cap_top = false
	fm.cap_bottom = false
	_fire = MeshInstance3D.new()
	_fire.mesh = fm
	_fire.material_override = Mats.make("chaos_fire", ItemFx.ADD_SHADER, {"col": Color(1.0, 0.42, 0.08), "mode": 1})
	_fire.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_fire.visible = false
	add_child(_fire)
	_wave_mat = Mats.make("chaos_wave", WAVE_SHADER)
	_wave = MeshInstance3D.new()
	_wave.mesh = _wave_mesh(ROAD_HW + float((ChaosTable.find("tsunami").get("p", {}) as Dictionary).get("side_m", 30.0)),
		float((ChaosTable.find("tsunami").get("p", {}) as Dictionary).get("height", 7.0)))
	_wave_mat.set_shader_parameter("hgt", float((ChaosTable.find("tsunami").get("p", {}) as Dictionary).get("height", 7.0)))
	_wave.material_override = _wave_mat
	_wave.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_wave.visibility_range_end = 450.0
	_wave.visible = false
	add_child(_wave)
	var dm := StandardMaterial3D.new()
	dm.vertex_color_use_as_albedo = true
	dm.roughness = 0.35
	_duck_mm = MultiMesh.new()
	_duck_mm.transform_format = MultiMesh.TRANSFORM_3D
	_duck_mm.mesh = _duck_mesh()
	_duck_mm.instance_count = SLOTS
	_duck_mm.visible_instance_count = 0
	var dmi := MultiMeshInstance3D.new()
	dmi.multimesh = _duck_mm
	dmi.material_override = dm
	dmi.custom_aabb = AABB(Vector3(-6000, -300, -6000), Vector3(12000, 1500, 12000))
	add_child(dmi)

# 浪墙（本地：+X 浪往前走的方向、+Z 横跨、+Y 上）：后面一片缓坡积水、前沿 0–3 米陡下、浪尖高 hgt；横跨 ±hw
static func _wave_mesh(hw: float, hgt: float) -> ArrayMesh:
	var prof := [Vector2(-60.0, 0.15), Vector2(-30.0, 0.6), Vector2(-14.0, 1.8), Vector2(-6.0, 3.8), Vector2(-2.0, 5.8),
		Vector2(0.0, hgt), Vector2(1.6, hgt * 0.92), Vector2(2.6, hgt * 0.6), Vector2(3.0, 0.0)]
	var nz := 24
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in prof.size() - 1:
		var a: Vector2 = prof[i]
		var b: Vector2 = prof[i + 1]
		for j in nz:
			var z0 := -hw + 2.0 * hw * float(j) / float(nz)
			var z1 := -hw + 2.0 * hw * float(j + 1) / float(nz)
			var p00 := Vector3(a.x, a.y, z0)
			var p01 := Vector3(a.x, a.y, z1)
			var p10 := Vector3(b.x, b.y, z0)
			var p11 := Vector3(b.x, b.y, z1)
			for q in [p00, p10, p11, p00, p11, p01]:
				var v: Vector3 = q
				st.set_uv(Vector2((v.z + hw) / (2.0 * hw), v.y / maxf(hgt, 0.1)))
				st.add_vertex(v)
	st.generate_normals()
	return st.commit()

# 橡皮鸭（本地：+X 车头、+Y 上、+Z 右；长约 4.6 米，底贴地）：黄身、翅膀、尾巴、头、橙嘴、黑眼睛，顶点色
static func _duck_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var yel := Color(1.0, 0.84, 0.12)
	var yel2 := Color(0.97, 0.74, 0.08)
	_ellip(st, Vector3(-0.2, 0.9, 0.0), Vector3(1.9, 0.85, 1.15), yel, 18, 10)
	_ellip(st, Vector3(-1.95, 1.3, 0.0), Vector3(0.55, 0.45, 0.6), yel, 10, 6)
	_ellip(st, Vector3(-0.3, 1.15, 1.02), Vector3(0.95, 0.42, 0.24), yel2, 10, 6)
	_ellip(st, Vector3(-0.3, 1.15, -1.02), Vector3(0.95, 0.42, 0.24), yel2, 10, 6)
	_ellip(st, Vector3(1.25, 2.05, 0.0), Vector3(0.72, 0.7, 0.72), yel, 14, 8)
	_ellip(st, Vector3(2.0, 1.92, 0.0), Vector3(0.5, 0.14, 0.4), Color(1.0, 0.45, 0.08), 10, 6)
	_ellip(st, Vector3(1.78, 2.3, 0.34), Vector3(0.12, 0.13, 0.12), Color(0.03, 0.03, 0.03), 8, 5)
	_ellip(st, Vector3(1.78, 2.3, -0.34), Vector3(0.12, 0.13, 0.12), Color(0.03, 0.03, 0.03), 8, 5)
	return st.commit()

# 椭球（Godot 正面是顺时针：从外面看 a → d → c、a → c → b）
static func _ellip(st: SurfaceTool, c: Vector3, r: Vector3, col: Color, seg: int, rings: int) -> void:
	for j in rings:
		var v0 := PI * float(j) / float(rings)
		var v1 := PI * float(j + 1) / float(rings)
		for i in seg:
			var u0 := TAU * float(i) / float(seg)
			var u1 := TAU * float(i + 1) / float(seg)
			var a := Vector3(sin(v0) * cos(u0), cos(v0), sin(v0) * sin(u0))
			var b := Vector3(sin(v0) * cos(u1), cos(v0), sin(v0) * sin(u1))
			var cc := Vector3(sin(v1) * cos(u1), cos(v1), sin(v1) * sin(u1))
			var d := Vector3(sin(v1) * cos(u0), cos(v1), sin(v1) * sin(u0))
			for q in [a, d, cc, a, cc, b]:
				var u: Vector3 = q
				st.set_color(col)
				st.set_normal((u / r).normalized())
				st.add_vertex(c + u * r)
