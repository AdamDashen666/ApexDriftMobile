class_name ItemFx214
extends Node3D
# v2.14 新道具的画面（规格14 §8.2、§8.9），Items214 的子节点 fx。和 ItemFx 一样：节点、材质在 _ready 里预先建池，比赛中不新建节点 / 材质，
# 每帧只改变换、可见性和着色器参数（池里没空闲的就不画，逻辑照常）；世界里的东西只画 300 米以内（visibility_range_end）。
# 同类很多的（牛、安全气囊的白球）各用一个 MultiMesh。着色器沿用 ItemFx 的加色条带 / 发光球；一次性的闪光、火花、爆炸借 ItemFx 的。
# 自己身上的状态（被遥控、炸弹粘在车上、反弹镜、安全气囊、侧闪无敌）在自己的一层 HUD 上写一两行（不改 ui.gd）。

const VIS_FAR := 300.0
const SLOTS := 8
const HERDS := 6                  # 同时最多几群牛（每群 6 头，多了不画，判定照常）
const COWS := 6
const BALLS := 8                  # 每辆车的气囊白球

var x: Items214
var _warmup_generation := 0
var _pools := {}                  # 类型 -> [节点…]（meta "busy"）
var _fx: Array = []               # 一次性的：{k, n, t0, life, ...}
var _sets: Array = []             # 每个槽：{mirror, mmat, ant, alight}
var _rng := RandomNumberGenerator.new()
var _cyl: CylinderMesh
var _sphere: SphereMesh
var _m_add: ShaderMaterial
var _m_glow: ShaderMaterial
var _cow_mm: MultiMesh
var _bag_mm: MultiMesh
var _layer: CanvasLayer
var _hud: Hud
var _bag_seen := 0
var _bag_pop := 0.0
var _hud_text := ""
var _wind_t := 0.0
var _herd_on: Array = []          # 每群牛这一帧画了没有（没画的把 6 个实例缩成 0）

# 自己身上状态的那几行字（在 HUD 上面一层，屏幕上方居中）
class Hud extends Control:
	var lines := PackedStringArray()
	var font: Font
	func _draw() -> void:
		if font == null:
			return
		var y := size.y * 0.21
		for l in lines:
			var w := font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x
			var p := Vector2((size.x - w) * 0.5, y)
			draw_string_outline(font, p, l, HORIZONTAL_ALIGNMENT_LEFT, -1, 26, 6, Color(0, 0, 0, 0.7))
			draw_string(font, p, l, HORIZONTAL_ALIGNMENT_LEFT, -1, 26, Color(1.0, 0.86, 0.5))
			y += 32.0

func _ready() -> void:
	_rng.randomize()
	_build()

# ------------------------------------------------------------------ 建池
func _mi(mesh: Mesh, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.visibility_range_end = VIS_FAR
	return m

func _add_pool(kind: String, n: int, make: Callable) -> void:
	var arr: Array = []
	for i in n:
		var nd: Node3D = make.call()
		nd.top_level = true
		nd.visible = false
		nd.set_meta("busy", false)
		nd.set_meta("kind", kind)
		add_child(nd)
		arr.append(nd)
	_pools[kind] = arr

func take(kind: String) -> Node3D:
	if not _pools.has(kind):
		return null
	for nd in _pools[kind]:
		var n: Node3D = nd
		if not bool(n.get_meta("busy")):
			n.set_meta("busy", true)
			n.set_meta("t0", Net.now())
			n.visible = false
			return n
	return null

func release(nd: Variant) -> void:
	if nd == null or not is_instance_valid(nd):
		return
	var n := nd as Node3D
	if n == null:
		return
	n.visible = false
	n.set_meta("busy", false)

func _add_mat(col: Color, mode: int) -> ShaderMaterial:
	var m := _m_add.duplicate() as ShaderMaterial
	m.set_shader_parameter("col", col)
	m.set_shader_parameter("mode", mode)
	return m

func _glow_mat(col: Color, core: float) -> ShaderMaterial:
	var m := _m_glow.duplicate() as ShaderMaterial
	m.set_shader_parameter("col", col)
	m.set_shader_parameter("core", core)
	return m

static func _std(col: Color, metal: float, rough: float, emit := Color(0, 0, 0)) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.metallic = metal
	m.roughness = rough
	if emit != Color(0, 0, 0):
		m.emission_enabled = true
		m.emission = emit
		m.emission_energy_multiplier = 1.6
	return m

func _build() -> void:
	_cyl = CylinderMesh.new()
	_cyl.top_radius = 1.0
	_cyl.bottom_radius = 1.0
	_cyl.height = 1.0
	_cyl.radial_segments = 10
	_cyl.rings = 1
	_cyl.cap_top = false
	_cyl.cap_bottom = false
	_sphere = SphereMesh.new()
	_sphere.radius = 1.0
	_sphere.height = 2.0
	_sphere.radial_segments = 16
	_sphere.rings = 8
	_m_add = Mats.make("item_add", ItemFx.ADD_SHADER)
	_m_glow = Mats.make("item_glow2", ItemFx.GLOW2_SHADER)
	var cyl_solid := CylinderMesh.new()
	cyl_solid.top_radius = 1.0
	cyl_solid.bottom_radius = 1.0
	cyl_solid.height = 1.0
	cyl_solid.radial_segments = 12
	cyl_solid.rings = 1
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	# ---- 激光：白芯 + 外层红光 + 车头一团红光 + 蓄力时的细瞄准线（每道光束自己的材质，按阶段调亮度）
	_add_pool("beam", 6, func():
		var root := Node3D.new()
		var core := _mi(_cyl, _add_mat(Color(1.0, 0.95, 0.95), 1))
		var outer := _mi(_cyl, _add_mat(Color(1.0, 0.12, 0.08), 0))
		var aim := _mi(_cyl, _add_mat(Color(1.0, 0.2, 0.15), 0))
		var nose := _mi(_sphere, _glow_mat(Items.COLORS["laser"], 0.9))
		for c in [core, outer, aim, nose]:
			(c as Node3D).top_level = true
			root.add_child(c)
		root.set_meta("parts", [core, outer, aim, nose])
		return root)
	# ---- 回旋镖：发光的 V（两块板），飞转
	var boom_m := _std(Color(1.0, 0.55, 0.15), 0.2, 0.4, Color(1.0, 0.45, 0.1))
	_add_pool("boom", 6, func():
		var root := Node3D.new()
		for sd in [-1.0, 1.0]:
			var arm := _mi(box, boom_m)
			arm.scale = Vector3(1.7, 0.16, 0.42)
			arm.rotation.y = float(sd) * 0.55
			arm.position = Vector3(-0.55, 0.0, float(sd) * 0.42)
			root.add_child(arm)
		return root)
	# ---- 拳击手套：红拳套 + 白护腕 + 弹簧（拳套和弹簧都是独立摆的）
	var glove_m := _std(Color(0.85, 0.06, 0.05), 0.0, 0.35, Color(0.4, 0.02, 0.01))
	var cuff_m := _std(Color(0.95, 0.95, 0.92), 0.0, 0.5)
	_add_pool("glove", 4, func():
		var root := Node3D.new()
		var fist := Node3D.new()
		fist.top_level = true
		root.add_child(fist)
		var ball := _mi(_sphere, glove_m)
		ball.scale = Vector3(1.25, 1.05, 1.1)
		fist.add_child(ball)
		var thumb := _mi(_sphere, glove_m)
		thumb.scale = Vector3(0.45, 0.4, 0.4)
		thumb.position = Vector3(0.45, 0.35, 0.0)
		fist.add_child(thumb)
		var cuff := _mi(cyl_solid, cuff_m)
		cuff.scale = Vector3(0.75, 0.55, 0.75)
		cuff.position = Vector3(0.0, -1.05, 0.0)
		fist.add_child(cuff)
		var spring := _mi(_cyl, _add_mat(Color(1.0, 0.85, 0.3), 3))
		spring.top_level = true
		root.add_child(spring)
		root.set_meta("parts", [fist, spring])
		return root)
	# ---- 粘弹：黑色黏糊炸弹 + 闪红灯（每颗自己的材质，越闪越快）
	var bomb_m := _std(Color(0.05, 0.05, 0.06), 0.3, 0.25)
	_add_pool("sticky", 10, func():
		var root := Node3D.new()
		var b := _mi(_sphere, bomb_m)
		b.scale = Vector3.ONE * 0.42
		root.add_child(b)
		var l := _mi(_sphere, _glow_mat(Color(1.0, 0.12, 0.05), 1.0))
		l.scale = Vector3.ONE * 0.2
		l.position = Vector3(0.0, 0.42, 0.0)
		root.add_child(l)
		root.set_meta("parts", [b, l])
		return root)
	# ---- 鱼叉：铁链（条纹光带）+ 叉头
	var head_m := _std(Color(0.6, 0.62, 0.66), 0.9, 0.3)
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.22
	cone.height = 0.9
	cone.radial_segments = 8
	cone.rings = 1
	_add_pool("harpoon", 6, func():
		var root := Node3D.new()
		var chain := _mi(_cyl, _add_mat(Color(0.75, 0.78, 0.85), 3))
		chain.top_level = true
		root.add_child(chain)
		var head := _mi(cone, head_m)
		head.top_level = true
		root.add_child(head)
		root.set_meta("parts", [chain, head])
		return root)
	# ---- 遥控器：信号虚线 + 受害者车顶的天线和红灯
	var ant_m := _std(Color(0.2, 0.2, 0.22), 0.8, 0.3)
	_add_pool("remote", 6, func():
		var root := Node3D.new()
		var line := _mi(_cyl, _add_mat(Items.COLORS["remote"], 1))
		line.top_level = true
		root.add_child(line)
		var ant := _mi(cyl_solid, ant_m)
		ant.top_level = true
		root.add_child(ant)
		var light := _mi(_sphere, _glow_mat(Color(1.0, 0.1, 0.05), 1.0))
		light.top_level = true
		root.add_child(light)
		root.set_meta("parts", [line, ant, light])
		return root)
	# ---- 哨戒炮的子弹（黄色曳光）
	var bullet_m := _add_mat(Color(1.0, 0.85, 0.35), 0)
	_add_pool("bullet", Items214.BULLET_N, func():
		return _mi(_cyl, bullet_m))
	# ---- 哨戒炮：三脚架 + 会转的炮塔（炮管、红眼）
	var metal := _std(Color(0.32, 0.34, 0.37), 0.8, 0.35)
	var dark := _std(Color(0.12, 0.12, 0.13), 0.5, 0.5)
	_add_pool("sentry", 12, func():
		var root := Node3D.new()
		for k in 3:
			var a := TAU * float(k) / 3.0
			var leg := _mi(cyl_solid, metal)
			leg.scale = Vector3(0.07, 1.5, 0.07)
			leg.position = Vector3(cos(a) * 0.45, 0.68, sin(a) * 0.45)
			leg.rotation = Vector3(sin(a) * 0.35, 0.0, -cos(a) * 0.35)
			root.add_child(leg)
		var turret := Node3D.new()
		turret.position = Vector3(0.0, 1.55, 0.0)
		root.add_child(turret)
		var head := _mi(box, dark)
		head.scale = Vector3(0.9, 0.5, 0.7)
		turret.add_child(head)
		var barrel := _mi(cyl_solid, metal)
		barrel.scale = Vector3(0.1, 1.2, 0.1)
		barrel.rotation.z = -PI * 0.5
		barrel.position = Vector3(0.85, 0.05, 0.0)
		turret.add_child(barrel)
		var eye := _mi(_sphere, _glow_mat(Color(1.0, 0.15, 0.08), 1.0))
		eye.scale = Vector3.ONE * 0.13
		eye.position = Vector3(0.46, 0.12, 0.18)
		turret.add_child(eye)
		root.set_meta("parts", [turret, eye])
		return root)
	# ---- 大风扇：立柱 + 转子（外圈、轮毂、三片叶片），立在上风那一边，直径 6 米
	var fan_m := _std(Color(0.55, 0.58, 0.62), 0.6, 0.4)
	var blade_m := _std(Color(0.85, 0.86, 0.88), 0.2, 0.45)
	var ring := TorusMesh.new()
	ring.inner_radius = 2.85
	ring.outer_radius = 3.1
	ring.rings = 32
	ring.ring_segments = 6
	_add_pool("fan", 12, func():
		var root := Node3D.new()
		var stand := _mi(cyl_solid, fan_m)
		stand.scale = Vector3(0.2, 3.3, 0.2)
		stand.position = Vector3(0.0, 1.65, 0.0)
		root.add_child(stand)
		var rotor := Node3D.new()
		rotor.position = Vector3(0.0, 3.4, 0.0)
		root.add_child(rotor)
		var rg := _mi(ring, fan_m)
		rg.rotation.z = PI * 0.5
		rotor.add_child(rg)
		var spin := Node3D.new()
		rotor.add_child(spin)
		var hub := _mi(_sphere, fan_m)
		hub.scale = Vector3.ONE * 0.45
		spin.add_child(hub)
		for k in 3:
			var bl := _mi(box, blade_m)
			bl.scale = Vector3(0.12, 2.5, 0.75)
			bl.position = Vector3(0.0, 1.3, 0.0)
			var holder := Node3D.new()
			holder.rotation.x = TAU * float(k) / 3.0
			holder.add_child(bl)
			bl.rotation.y = 0.35
			spin.add_child(holder)
		root.set_meta("parts", [spin])
		return root)
	# ---- 弹力蘑菇：弹球台蘑菇头（粉白柱子 + 圆顶）+ 顶上一圈灯（撞上时爆闪）
	var mush_m := _std(Color(1.0, 0.35, 0.65), 0.1, 0.35, Color(0.3, 0.05, 0.15))
	var cap_m := _std(Color(0.98, 0.95, 0.97), 0.0, 0.3)
	var lamp := TorusMesh.new()
	lamp.inner_radius = 2.05
	lamp.outer_radius = 2.35
	lamp.rings = 32
	lamp.ring_segments = 6
	_add_pool("bumper", 12, func():
		var root := Node3D.new()
		var pil := _mi(cyl_solid, mush_m)
		pil.scale = Vector3(2.2, 1.6, 2.2)
		pil.position = Vector3(0.0, 0.8, 0.0)
		root.add_child(pil)
		var cap := _mi(_sphere, cap_m)
		cap.scale = Vector3(2.25, 0.45, 2.25)
		cap.position = Vector3(0.0, 1.6, 0.0)
		root.add_child(cap)
		var lm := _add_mat(Color(1.0, 0.85, 0.3), 1)
		var lt := _mi(lamp, lm)
		lt.position = Vector3(0.0, 1.62, 0.0)
		root.add_child(lt)
		root.set_meta("parts", [pil, lm])
		return root)
	# ---- 牛群：每群一个空的标记节点（meta herd），牛本身在一个 MultiMesh 里
	_add_pool("cows", HERDS, func():
		return Node3D.new())
	var hi := 0
	for nd in _pools["cows"]:
		(nd as Node3D).set_meta("herd", hi)
		hi += 1
	_cow_mm = MultiMesh.new()
	_cow_mm.transform_format = MultiMesh.TRANSFORM_3D
	_cow_mm.mesh = _cow_mesh()
	_cow_mm.instance_count = HERDS * COWS
	_cow_mm.visible_instance_count = 0
	var cmi := MultiMeshInstance3D.new()
	cmi.multimesh = _cow_mm
	var cow_mat := StandardMaterial3D.new()
	cow_mat.vertex_color_use_as_albedo = true
	cow_mat.roughness = 0.8
	cmi.material_override = cow_mat
	cmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	cmi.custom_aabb = AABB(Vector3(-6000, -300, -6000), Vector3(12000, 1500, 12000))
	add_child(cmi)
	# ---- 侧闪的残影（车身大小的发光盒子，每个自己的材质渐隐）
	_add_pool("ghost", 9, func():
		var g := _mi(box, _add_mat(Items.COLORS["dash"], 0))
		return g)
	# ---- 顺手牵羊的“手”、恶作剧的彩带球
	_add_pool("hand", 6, func():
		return _mi(_sphere, _glow_mat(Items.COLORS["steal"], 0.9)))
	# ---- 拳击手套打中的“POW”
	_add_pool("pow", 4, func():
		var l := Label3D.new()
		l.text = "POW!"
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.font_size = 120
		l.outline_size = 24
		l.modulate = Color(1.0, 0.9, 0.2)
		l.outline_modulate = Color(0.6, 0.05, 0.0)
		l.no_depth_test = true
		l.pixel_size = 0.012
		l.visibility_range_end = VIS_FAR
		return l)
	# ---- 每个槽一套：反弹镜（旋转的六边形银色镜面）
	var hexm := CylinderMesh.new()
	hexm.top_radius = 1.0
	hexm.bottom_radius = 1.0
	hexm.height = 1.0
	hexm.radial_segments = 6
	hexm.rings = 1
	hexm.cap_top = false
	hexm.cap_bottom = false
	for s in SLOTS:
		var mm := _glow_mat(Color(0.85, 0.92, 1.0), 0.18)
		mm.set_shader_parameter("bands", 1.0)
		var mir := _mi(hexm, mm)
		mir.top_level = true
		mir.visible = false
		add_child(mir)
		_sets.append({"mirror": mir})
	# ---- 安全气囊的白球（所有车一个 MultiMesh）
	_bag_mm = MultiMesh.new()
	_bag_mm.transform_format = MultiMesh.TRANSFORM_3D
	var ball := SphereMesh.new()
	ball.radius = 0.5
	ball.height = 1.0
	ball.radial_segments = 12
	ball.rings = 6
	_bag_mm.mesh = ball
	_bag_mm.instance_count = SLOTS * BALLS
	_bag_mm.visible_instance_count = 0
	var bmi := MultiMeshInstance3D.new()
	bmi.multimesh = _bag_mm
	bmi.material_override = _std(Color(0.96, 0.96, 0.94), 0.0, 0.55)
	bmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bmi.custom_aabb = AABB(Vector3(-6000, -300, -6000), Vector3(12000, 1500, 12000))
	add_child(bmi)
	# ---- HUD：自己身上的状态
	_layer = CanvasLayer.new()
	_layer.layer = 2
	add_child(_layer)
	_hud = Hud.new()
	_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.font = load("res://assets/fonts/SmileySans-Oblique.ttf")
	_hud.visible = false
	_layer.add_child(_hud)

# 牛（约 140 个三角形，顶点色：白身黑斑、粉鼻子、黑腿、白角），车头 +X，脚底在原点
func _cow_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := Color(0.93, 0.92, 0.88)
	var k := Color(0.05, 0.05, 0.05)
	_box(st, Vector3(0.0, 1.25, 0.0), Vector3(1.9, 0.95, 0.85), w)
	_box(st, Vector3(0.35, 1.35, 0.0), Vector3(0.7, 0.6, 0.87), k)
	_box(st, Vector3(-0.55, 1.15, 0.0), Vector3(0.45, 0.5, 0.87), k)
	_box(st, Vector3(1.15, 1.55, 0.0), Vector3(0.6, 0.5, 0.48), w)
	_box(st, Vector3(1.47, 1.45, 0.0), Vector3(0.12, 0.28, 0.4), Color(0.95, 0.6, 0.62))
	_box(st, Vector3(1.05, 1.86, 0.17), Vector3(0.08, 0.16, 0.08), w)
	_box(st, Vector3(1.05, 1.86, -0.17), Vector3(0.08, 0.16, 0.08), w)
	for lx in [-0.7, 0.7]:
		for lz in [-0.28, 0.28]:
			_box(st, Vector3(float(lx), 0.42, float(lz)), Vector3(0.2, 0.84, 0.2), k)
	_box(st, Vector3(-1.0, 1.25, 0.0), Vector3(0.08, 0.6, 0.08), k)
	return st.commit()

# 一个长方体（中心 c、边长 s、颜色 col）：每个面两个三角形，按 Godot 的正面顺时针排
static func _box(st: SurfaceTool, c: Vector3, s: Vector3, col: Color) -> void:
	var h := s * 0.5
	var axes := [[Vector3.RIGHT, Vector3.UP, Vector3.BACK], [Vector3.LEFT, Vector3.BACK, Vector3.UP], [Vector3.UP, Vector3.BACK, Vector3.RIGHT],
		[Vector3.DOWN, Vector3.RIGHT, Vector3.BACK], [Vector3.BACK, Vector3.RIGHT, Vector3.UP], [Vector3.FORWARD, Vector3.UP, Vector3.RIGHT]]
	for ax in axes:
		var n: Vector3 = ax[0]
		var u: Vector3 = ax[1]
		var v: Vector3 = ax[2]
		var o := c + n * absf(n.dot(h))
		var hu := u * absf(u.dot(h))
		var hv := v * absf(v.dot(h))
		var p00 := o - hu - hv
		var p10 := o + hu - hv
		var p11 := o + hu + hv
		var p01 := o - hu + hv
		for q in [p00, p01, p11, p00, p11, p10]:
			st.set_color(col)
			st.set_normal(n)
			st.add_vertex(q)

# 预热（Items.start → Items214.start）：每种画面在镜头前很小地画 2 帧，第一次出现时不编着色器
func warmup() -> void:
	var generation := _warmup_generation
	var vp := get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	if cam == null:
		return
	var at: Vector3 = cam.global_transform * Vector3(0.0, -0.4, -3.0)
	var tiny := Basis.from_scale(Vector3.ONE * 0.02)
	var used: Array = []
	for k in _pools:
		var n := take(String(k))
		if n != null:
			n.global_transform = Transform3D(tiny, at)
			n.visible = true
			if n.has_meta("parts"):
				for c in n.get_meta("parts"):
					if c is Node3D:
						(c as Node3D).global_transform = Transform3D(tiny, at)
						(c as Node3D).visible = true
			used.append(n)
	for st in _sets:
		var mir: Node3D = st["mirror"]
		mir.global_transform = Transform3D(tiny, at)
		mir.visible = true
	_cow_mm.set_instance_transform(0, Transform3D(tiny, at))
	_cow_mm.visible_instance_count = 1
	_bag_mm.set_instance_transform(0, Transform3D(tiny, at))
	_bag_mm.visible_instance_count = 1
	for _f in 2:
		await get_tree().process_frame
		# 快速换局后，这批节点可能已由下一局重新借出。
		if generation != _warmup_generation:
			return
	for n in used:
		release(n)
	for st in _sets:
		(st["mirror"] as Node3D).visible = false
	_cow_mm.visible_instance_count = 0
	_bag_mm.visible_instance_count = 0

func clear() -> void:
	_warmup_generation += 1
	for k in _pools:
		for nd in _pools[k]:
			release(nd)
	for e in _fx:
		release((e as Dictionary).get("n"))
	_fx.clear()
	for st in _sets:
		(st["mirror"] as Node3D).visible = false
	_cow_mm.visible_instance_count = 0
	_bag_mm.visible_instance_count = 0
	_hud_text = ""
	_hud.lines = PackedStringArray()
	_hud.visible = false

# 测试：池子都放回去了（"" = 是）
func idle() -> String:
	for k in _pools:
		for nd in _pools[k]:
			if bool((nd as Node3D).get_meta("busy")) or (nd as Node3D).visible:
				return "池子 %s 没放回" % String(k)
	if not _fx.is_empty():
		return "一次性画面没收"
	return ""

# 某个槽的车画面上的变换（自己的车按插值后的、别人的傀儡）；看不到时 origin 是 INF
func _vis_xf(s: int) -> Transform3D:
	if x == null or x.it == null or x.it.car == null:
		return Transform3D(Basis.IDENTITY, Vector3.INF)
	if s == x.it.my_slot():
		return x.it.car.visual_xf()
	var pz := x._pup(s)
	if pz != null and pz.visible:
		return pz.global_transform
	return Transform3D(Basis.IDENTITY, Vector3.INF)

func _car_h(s: int) -> float:
	var inf: Dictionary = x.it.car.info if s == x.it.my_slot() else {}
	if s != x.it.my_slot():
		var pz := x._pup(s)
		if pz != null:
			inf = pz.info
	return float(inf.get("height", 1.15))

# 圆柱（高 1、半径 1）摆成从 a 到 b、半径 r 的一段
static func _seg(n: Node3D, a: Vector3, b: Vector3, r: float) -> void:
	var d := b - a
	var l := d.length()
	if l < 0.01:
		n.visible = false
		return
	var y := d / l
	var xx := y.cross(Vector3.UP)
	if xx.length() < 0.01:
		xx = y.cross(Vector3.RIGHT)
	xx = xx.normalized()
	var z := xx.cross(y).normalized()
	n.global_transform = Transform3D(Basis(xx * r, y * l, z * r), (a + b) * 0.5)
	n.visible = true

# ------------------------------------------------------------------ 一次性的（Items214 调）
func _ifx() -> ItemFx:
	return x.it.fx

func burn(slot: int) -> void:
	var xf := _vis_xf(slot)
	if xf.origin.is_finite():
		_ifx().flash(xf.origin + Vector3(0, 0.8, 0), Color(1.0, 0.2, 0.1), 3.6, 0.5)
		_ifx()._puffs(xf.origin + Vector3(0, 0.6, 0), 3)

func pow_at(pos: Vector3) -> void:
	var n := take("pow")
	if n != null:
		n.global_position = pos
		n.visible = true
		_fx.append({"k": "pow", "n": n, "t0": Net.now(), "life": 0.7, "p": pos})
	for i in 12:
		var a := _rng.randf() * TAU
		_ifx().spark(pos, Vector3(cos(a) * 5.0, _rng.randf_range(1.0, 5.0), sin(a) * 5.0), Color(1.0, 0.95, 0.4), 0.45, 0.6)
	x.it._sfx("SFX_Impact_Heavy", -3.0, 1.3)

func catch_flash(pos: Vector3) -> void:
	_ifx().flash(pos + Vector3(0, 1.0, 0), Items.COLORS["boomerang"], 3.0, 0.35)

func burst_at(pos: Vector3, kind: String) -> void:
	_ifx().flash(pos, Items.COLORS.get(kind, Color(1, 1, 1)), 3.0, 0.4)

func explode_at(pos: Vector3) -> void:
	_ifx().explode(pos, Color(1.0, 0.35, 0.1))
	x.it._sfx("SFX_Impact_Heavy", 0.0, 0.7)

func cleanse_ring(p: Vector3, rad: float, _expand: float) -> void:
	_ifx().pulse_ring(p, Color(1.0, 0.92, 0.6), rad)
	_ifx().flash(p + Vector3(0, 1.0, 0), Color(1.0, 0.95, 0.75), 5.0, 0.4)

func poof(p: Vector3) -> void:
	_ifx().sparks_burst(p + Vector3(0, 0.5, 0), 8, Color(1.0, 0.95, 0.75))

func muzzle(p: Vector3) -> void:
	_ifx().spark(p, Vector3.ZERO, Color(1.0, 0.85, 0.4), 0.7, 0.08)

func spark_hit(p: Vector3) -> void:
	_ifx().sparks_burst(p, 8, Color(1.0, 0.8, 0.3))

func bump_fx(p: Vector3) -> void:
	_ifx().sparks_burst(p + Vector3(0, 1.6, 0), 14, Color(1.0, 0.6, 0.9))
	x.it._sfx("SFX_Impact_Graze", -2.0, 1.7)

func moo(p: Vector3) -> void:
	_ifx().sparks_burst(p + Vector3(0, 1.2, 0), 10, Color(1.0, 1.0, 1.0))
	x.it._sfx("SFX_Impact_Heavy", -5.0, 0.45)

func reflect_flash(me: int, _owner: int) -> void:
	var xf := _vis_xf(me)
	if xf.origin.is_finite():
		_ifx().flash(xf.origin + Vector3(0, 0.9, 0), Color(0.85, 0.92, 1.0), 4.5, 0.4)
	x.it._sfx("SFX_Impact_Graze", -3.0, 2.0)

# 彩带（哑炮、被恶作剧换掉）：车顶喷一把五颜六色的火花
func confetti(slot: int) -> void:
	var xf := _vis_xf(slot)
	if not xf.origin.is_finite():
		return
	var p := xf.origin + xf.basis.y * (_car_h(slot) + 0.2)
	for i in 28:
		var a := _rng.randf() * TAU
		_ifx().spark(p, Vector3(cos(a) * _rng.randf_range(1.0, 4.0), _rng.randf_range(4.0, 9.0), sin(a) * _rng.randf_range(1.0, 4.0)),
			Color.from_hsv(_rng.randf(), 0.8, 1.0), 0.32, _rng.randf_range(0.7, 1.2))
	x.it._sfx("SFX_Exhaust_Pop_02", -6.0, 1.6)

# 侧闪的残影：原地留 3 个渐隐的车身轮廓（往闪的方向错开）
func afterimage(slot: int, dir: Vector3) -> void:
	var xf := _vis_xf(slot)
	if not xf.origin.is_finite():
		return
	var inf: Dictionary = x.it.car.info if slot == x.it.my_slot() else {}
	var pz := x._pup(slot)
	if pz != null and slot != x.it.my_slot():
		inf = pz.info
	var sz := Vector3(float(inf.get("length", 4.5)), float(inf.get("height", 1.15)), float(inf.get("width", 2.0)))
	for i in 3:
		var n := take("ghost")
		if n == null:
			break
		var p := xf.origin + dir * (1.4 * float(i)) + xf.basis.y * (sz.y * 0.5)
		n.global_transform = Transform3D(xf.basis.orthonormalized() * Basis.from_scale(sz), p)
		n.visible = true
		_fx.append({"k": "ghost", "n": n, "t0": Net.now() + 0.06 * float(i), "life": 0.6})
	x.it._sfx("SFX_Turbo_BOV_01", -4.0, 1.9)

# 顺手牵羊：一只发光的手从使用者飞到受害者再抓着道具飞回来（flight 秒）；恶作剧：受害者车上一把彩带
func take_fx(kind: String, owner: int, victim: int) -> void:
	if kind == "prank":
		confetti(victim)
		return
	var n := take("hand")
	if n == null:
		return
	_fx.append({"k": "hand", "n": n, "t0": Net.now(), "life": maxf(x._pf("steal", "flight", 0.6), 0.2), "from": owner, "to": victim})

# 打人的道具 to 为空（落空）：粘弹往前飞 2 秒落地炸掉；鱼叉 / 遥控器往前飞一段就没了
func miss(kind: String, p0: Vector3, d0: Vector3) -> void:
	if kind == "sticky":
		var n := take("sticky")
		if n != null:
			_fx.append({"k": "flybomb", "n": n, "t0": Net.now(), "life": 2.0, "p": p0 + Vector3(0, 1.0, 0), "d": d0})
	else:
		_ifx().flash(p0 + d0 * 12.0 + Vector3(0, 1.0, 0), Items.COLORS.get(kind, Color(1, 1, 1)), 2.5, 0.4)

# 地上的新道具建节点（Items._add_hazard → Items214.hazard_node）
func hazard_node(kind: String, pos: Vector3, d: Vector3, extra: Dictionary) -> Node3D:
	var n := take(kind)
	if n == null:
		return null
	var r := Vector3(-d.z, 0.0, d.x)
	match kind:
		"sentry":
			n.global_transform = Transform3D(Basis(d, Vector3.UP, d.cross(Vector3.UP)), pos)
		"fan":
			# 风扇本体立在上风那一边，朝风吹的方向（转子的轴 = 风向）
			var w := r * float(extra.get("side", 1.0))
			var base := pos - w * (x._pf("fan", "width", 14.0) * 0.5 + 1.5)
			n.global_transform = Transform3D(Basis(w, Vector3.UP, w.cross(Vector3.UP)), base)
		"bumper":
			n.global_transform = Transform3D(Basis.IDENTITY, pos)
		"cows":
			n.global_transform = Transform3D(Basis.IDENTITY, pos)
	n.visible = true
	return n

# ------------------------------------------------------------------ 每帧
func _process(dt: float) -> void:
	if x == null or x.it == null or x.it.car == null:
		return
	var t := Net.now()
	_draw_beams(t)
	_draw_booms(t)
	_draw_gloves(t)
	_draw_targets(t)
	_draw_bullets()
	_draw_hazards(t, dt)
	_draw_slots(t, dt)
	_fx_tick(t)
	_hud_tick(t)

func _draw_beams(t: float) -> void:
	var charge := x._pf("laser", "charge", 0.25)
	var dur := x._pf("laser", "dur", 1.6)
	for b in x.beams:
		var n: Node3D = b["node"]
		if n == null:
			continue
		var xf := _vis_xf(int(b["owner"]))
		if not xf.origin.is_finite() or float(b["len"]) <= 0.0:
			n.visible = false
			for c in n.get_meta("parts"):
				(c as Node3D).visible = false
			continue
		n.visible = true
		var parts: Array = n.get_meta("parts")
		var f := xf.basis.x.normalized()
		var a := xf.origin + f * x._pf("laser", "nose", 2.5) + xf.basis.y.normalized() * x._pf("laser", "height", 0.8)
		var e := a + f * float(b["len"])
		var age := t - float(b["t0"])
		var on := age >= charge
		var fade := clampf((charge + dur - age) / 0.15, 0.0, 1.0)
		var flick := 0.85 + 0.15 * sin(t * 60.0)
		var core: Node3D = parts[0]
		var outer: Node3D = parts[1]
		var aim: Node3D = parts[2]
		var nose: Node3D = parts[3]
		if on:
			_seg(core, a, e, 0.3)
			_seg(outer, a, e, 1.2)
			((core as MeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("a", fade * flick)
			((outer as MeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("a", 0.45 * fade * flick)
			aim.visible = false
			# 光束扫过的地方（末端）冒火星
			if _rng.randf() < 0.5:
				_ifx().spark(e, Vector3(_rng.randf_range(-3, 3), _rng.randf_range(1, 4), _rng.randf_range(-3, 3)), Color(1.0, 0.5, 0.2), 0.4, 0.4)
		else:
			core.visible = false
			outer.visible = false
			_seg(aim, a, e, 0.05)
			((aim as MeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("a", 0.6)
		var ns := 0.35 + 0.5 * clampf(age / maxf(charge, 0.01), 0.0, 1.0)
		nose.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * maxf(ns * fade, 0.01)), a)
		nose.visible = true

func _draw_booms(t: float) -> void:
	for b in x.booms:
		var n: Node3D = b["node"]
		if n == null:
			continue
		var p: Vector3 = b["pos"]
		n.global_transform = Transform3D(Basis(Vector3.UP, t * 25.0).scaled(Vector3.ONE * 1.3), p)
		n.visible = true
		if _rng.randf() < 0.6:
			_ifx().spark(p, Vector3.ZERO, Items.COLORS["boomerang"], 0.4, 0.3)

func _draw_gloves(t: float) -> void:
	var reach := x._pf("glove", "reach", 14.0)
	for g in x.gloves:
		var n: Node3D = g["node"]
		if n == null:
			continue
		var xf := _vis_xf(int(g["owner"]))
		var parts: Array = n.get_meta("parts")
		var fist: Node3D = parts[0]
		var spring: Node3D = parts[1]
		if not xf.origin.is_finite():
			n.visible = false
			fist.visible = false
			spring.visible = false
			continue
		var age := t - float(g["t0"])
		var k := clampf(age / 0.25, 0.0, 1.0) if age < 0.25 else clampf(1.0 - (age - 0.25) / 0.25, 0.0, 1.0)
		var f := Items214._flat(xf.basis.x)
		var u := Vector3(-f.z, 0.0, f.x) * float(g["side"])
		var a := xf.origin + u * 1.2 + Vector3(0, 0.9, 0)
		var e := xf.origin + u * (1.2 + (reach - 1.2) * k) + Vector3(0, 0.9, 0)
		n.visible = true
		fist.visible = k > 0.02
		# 拳套的局部 +Y 朝出拳方向（护腕在 −Y，靠车这边），局部 +X 朝上（大拇指）
		fist.global_transform = Transform3D(Basis(Vector3.UP, u, Vector3.UP.cross(u)) * Basis.from_scale(Vector3.ONE * 1.1), e)
		_seg(spring, a, e, 0.28)
		spring.visible = k > 0.02

# 粘弹 / 鱼叉 / 遥控器：飞的时候从使用者飞向目标；粘弹粘上后在目标车顶闪红灯（越闪越快）；鱼叉的铁链拽着；遥控器的天线和信号线
func _draw_targets(t: float) -> void:
	var fuse := x._pf("sticky", "fuse", 6.0)
	for e in x.bombs:
		var n: Node3D = e["node"]
		if n == null:
			continue
		var v := int(e["victim"])
		var vx := _vis_xf(v)
		if not vx.origin.is_finite():
			n.visible = false
			continue
		var parts: Array = n.get_meta("parts")
		var lm := (parts[1] as MeshInstance3D).material_override as ShaderMaterial
		var roof := vx.origin + vx.basis.y * (_car_h(v) + 0.15)
		var st := int(e["state"])
		if st == 0:
			var u := clampf((t - float(e["t0"])) / maxf(float(e["ta"]) - float(e["t0"]), 0.01), 0.0, 1.0)
			var p0: Vector3 = e["p0"]
			n.global_position = p0.lerp(roof, u) + Vector3(0, 3.0 * sin(PI * u), 0)
			lm.set_shader_parameter("a", 1.0)
		else:
			n.global_position = roof
			var age := t - float(e["ts"])
			var hz := 2.0 + 10.0 * clampf(age / fuse, 0.0, 1.0)
			lm.set_shader_parameter("a", 1.0 if fmod(age * hz, 1.0) < 0.5 else 0.15)
		n.visible = true
	for e in x.hooks:
		var n2: Node3D = e["node"]
		if n2 == null:
			continue
		var ox := _vis_xf(int(e["owner"]))
		var vx2 := _vis_xf(int(e["victim"]))
		var parts2: Array = n2.get_meta("parts")
		var chain: Node3D = parts2[0]
		var head: Node3D = parts2[1]
		if not ox.origin.is_finite() or not vx2.origin.is_finite():
			n2.visible = false
			chain.visible = false
			head.visible = false
			continue
		n2.visible = true
		var a := ox.origin + Items214._flat(ox.basis.x) * 2.2 + Vector3(0, 0.8, 0)
		var b := vx2.origin + Vector3(0, 0.8, 0)
		if int(e["state"]) == 0:
			var u2 := clampf((t - float(e["t0"])) / maxf(float(e["ta"]) - float(e["t0"]), 0.01), 0.0, 1.0)
			b = a.lerp(b, u2)
		elif _rng.randf() < 0.5:
			_ifx().spark(vx2.origin + Vector3(0, 0.3, 0) - Items214._flat(vx2.basis.x) * 2.0, Vector3(_rng.randf_range(-2, 2), _rng.randf_range(1, 3), _rng.randf_range(-2, 2)), Color(1.0, 0.75, 0.3), 0.3, 0.3)
		_seg(chain, a, b, 0.08)
		var hd := (b - a).normalized() if (b - a).length() > 0.01 else Vector3.UP
		_seg(head, b - hd * 0.9, b, 1.0)
	for e in x.waves:
		var n3: Node3D = e["node"]
		if n3 == null:
			continue
		var ox3 := _vis_xf(int(e["owner"]))
		var vx3 := _vis_xf(int(e["victim"]))
		var parts3: Array = n3.get_meta("parts")
		var line: Node3D = parts3[0]
		var ant: Node3D = parts3[1]
		var light: Node3D = parts3[2]
		if not ox3.origin.is_finite() or not vx3.origin.is_finite():
			n3.visible = false
			line.visible = false
			ant.visible = false
			light.visible = false
			continue
		n3.visible = true
		var a3 := ox3.origin + Vector3(0, 1.4, 0)
		var b3 := vx3.origin + vx3.basis.y * (_car_h(int(e["victim"])) + 0.9)
		if int(e["state"]) == 0:
			var u3 := clampf((t - float(e["t0"])) / maxf(float(e["ta"]) - float(e["t0"]), 0.01), 0.0, 1.0)
			_seg(line, a3, a3.lerp(b3, u3), 0.12)
			ant.visible = false
			light.visible = false
		else:
			_seg(line, a3, b3, 0.06)
			var top := vx3.origin + vx3.basis.y * (_car_h(int(e["victim"])) + 0.05)
			_seg(ant, top, top + vx3.basis.y * 0.9, 0.025)
			light.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * 0.14), top + vx3.basis.y * 0.95)
			light.visible = fmod(t * 4.0, 1.0) < 0.6

func _draw_bullets() -> void:
	for b in x.bullets:
		var n: Node3D = b["node"]
		if n == null:
			continue
		var p: Vector3 = b["pos"]
		var v: Vector3 = b["vel"]
		_seg(n, p - v.normalized() * 1.4, p, 0.07)

func _draw_hazards(t: float, dt: float) -> void:
	var used := 0
	if _herd_on.size() != HERDS:
		_herd_on.resize(HERDS)
		_herd_on.fill(false)
	var drawn: Array = []
	var cam := get_viewport().get_camera_3d()
	var cp := cam.global_position if cam != null else x.it.car.global_position
	_wind_t += dt
	var wind := _wind_t > 0.05
	if wind:
		_wind_t = 0.0
	for h in x.it.hazards:
		var kind := String(h["kind"])
		var n: Node3D = h["node"] if h["node"] is Node3D else null
		if n == null:
			continue
		var age := float(h["age"])
		var hp: Vector3 = h["pos"]
		match kind:
			"sentry":
				var parts: Array = n.get_meta("parts")
				var tur: Node3D = parts[0]
				var aim: Vector3 = h["aim"]
				if aim.is_finite():
					var dv := aim - (hp + Vector3(0, 1.6, 0))
					var want := atan2(-dv.z, dv.x)
					tur.global_rotation = Vector3(0.0, lerp_angle(tur.global_rotation.y, want, 1.0 - exp(-10.0 * dt)), 0.0)
				tur.position.y = 1.55 * clampf(age / maxf(x._pf("sentry", "arm", 0.8), 0.01), 0.4, 1.0)
				(parts[1] as Node3D).visible = fmod(t * 3.0, 1.0) < 0.6
			"fan":
				var spin: Node3D = (n.get_meta("parts") as Array)[0]
				spin.rotation.x = fmod(spin.rotation.x + dt * 14.0, TAU)
				# 风线、落叶横着飞（只在镜头附近）
				if wind and cp.distance_to(hp) < 150.0:
					var d: Vector3 = h["dir"]
					var r := Vector3(-d.z, 0.0, d.x) * float(h["side"])
					var a2 := (_rng.randf() - 0.5) * x._pf("fan", "len", 40.0)
					var s0 := hp + d * a2 - r * x._pf("fan", "width", 14.0) * 0.5 + Vector3(0, _rng.randf_range(0.3, 3.0), 0)
					_ifx().spark(s0, r * 24.0 + Vector3(0, 3.0, 0), Color(0.85, 0.95, 1.0), 0.25, 0.6)
			"bumper":
				var lm := (n.get_meta("parts") as Array)[1] as ShaderMaterial
				var fl := t - float(h["flash"])
				lm.set_shader_parameter("a", 2.5 if fl < 0.4 and fmod(fl * 12.0, 1.0) < 0.5 else 0.8)
				n.scale = Vector3.ONE * (1.0 + 0.12 * exp(-fl * 8.0) * sin(fl * 40.0)) if fl < 1.0 else Vector3.ONE
			"cows":
				used = maxi(used, _draw_herd(h, n, t))
				drawn.append(int(n.get_meta("herd")))
	# 这一帧没画的牛群（放回池子了）：之前画过就把它的 6 个实例缩成 0，免得留在原地
	for hh in HERDS:
		var on := drawn.has(hh)
		if bool(_herd_on[hh]) and not on:
			for k in COWS:
				_cow_mm.set_instance_transform(hh * COWS + k, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
		_herd_on[hh] = on
	_cow_mm.visible_instance_count = used

# 一群牛：按 Items214.cow_pos 走（三角波），朝走的方向，身体一起一伏；被自己撞飞的那头在自己画面里翻滚飞走、1.5 秒后消失
func _draw_herd(h: Dictionary, n: Node3D, t: float) -> int:
	var herd := int(n.get_meta("herd"))
	var base := herd * COWS
	var cows: Array = h["cows"]
	var age := float(h["age"])
	var d: Vector3 = h["dir"]
	var r := Vector3(-d.z, 0.0, d.x)
	var w := Items214.ROAD_HW + x._pf("cows", "edge", 6.0)
	var wv := x._pf("cows", "walk_v", 2.5)
	var ttl := float(h["ttl"])
	var fade := clampf((ttl - age) / 0.6, 0.0, 1.0) * clampf(age / 0.4, 0.0, 1.0)
	for k in mini(cows.size(), COWS):
		var c: Dictionary = cows[k]
		var xf := Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO)
		if bool(c["knock"]):
			var kt := t - float(c["kt"])
			if kt < 1.5:
				var kv: Vector3 = c["kv"]
				var p: Vector3 = (c["kp"] as Vector3) + kv * kt + Vector3(0, -6.0 * kt * kt, 0)
				var sp := 1.0 - kt / 1.5
				xf = Transform3D(Basis(Vector3(1, 0, 1).normalized(), kt * 9.0).scaled(Vector3.ONE * sp), p)
		else:
			var q := x.cow_pos(h, k, age)
			# 走的方向：三角波的斜率
			var l0 := Items214.cow_lat(float(c["s0"]), float(c["ph"]), age, w, wv)
			var l1 := Items214.cow_lat(float(c["s0"]), float(c["ph"]), age + 0.05, w, wv)
			var fw := r * signf(l1 - l0) if absf(l1 - l0) > 1e-5 else r
			var bob := 0.06 * sin(t * 6.0 + float(k) * 1.7)
			xf = Transform3D(Basis(fw, Vector3.UP, fw.cross(Vector3.UP)).scaled(Vector3.ONE * fade), q + Vector3(0, bob, 0))
		_cow_mm.set_instance_transform(base + k, xf)
	return base + COWS

# 每个槽：反弹镜的镜面、安全气囊的白球（自己按自己的状态，别人按转发的 use）
func _draw_slots(t: float, dt: float) -> void:
	var me := x.it.my_slot()
	var car := x.it.car
	var nb := 0
	if car.bag_hits != _bag_seen:
		_bag_seen = car.bag_hits
		_bag_pop = 0.15
		x.it._sfx("SFX_Impact_Graze", -6.0, 0.6)
	_bag_pop = maxf(0.0, _bag_pop - dt)
	for s in SLOTS:
		var st: Dictionary = _sets[s]
		var mir: MeshInstance3D = st["mirror"]
		var xf := _vis_xf(s)
		var ok := xf.origin.is_finite()
		var mirror := false
		var bag := false
		if s == me:
			mirror = x.mirror_ready()
			bag = car.bag_t > 0.0
		else:
			mirror = x.refl_by.has(s) and t < float(x.refl_by[s])
			bag = x.bag_by.has(s) and t < float(x.bag_by[s])
		var inf: Dictionary = car.info if s == me else {}
		if s != me:
			var pz := x._pup(s)
			if pz != null:
				inf = pz.info
		var L := float(inf.get("length", 4.5))
		var W := float(inf.get("width", 2.0))
		var H := float(inf.get("height", 1.15))
		mir.visible = ok and mirror
		if mir.visible:
			var b := xf.basis.orthonormalized() * Basis(Vector3.UP, t * 1.6) * Basis.from_scale(Vector3(L * 0.5 + 0.7, H + 0.5, L * 0.5 + 0.7))
			mir.global_transform = Transform3D(b, xf.origin + xf.basis.y * (H * 0.5 + 0.2))
		if ok and bag and nb + BALLS <= SLOTS * BALLS:
			var pop := 1.0 - 0.3 * (_bag_pop / 0.15) if s == me else 1.0
			for i in BALLS:
				var a := TAU * float(i) / float(BALLS)
				var lp := Vector3(cos(a) * (L * 0.5 + 0.25), H * 0.45, sin(a) * (W * 0.5 + 0.3))
				var sc := Vector3(1.0, pop, 1.0) * (1.0 if absf(cos(a)) > 0.7 else 0.8)
				_bag_mm.set_instance_transform(nb, Transform3D(xf.basis.orthonormalized() * Basis.from_scale(sc), xf * lp))
				nb += 1
	_bag_mm.visible_instance_count = nb

func _fx_tick(t: float) -> void:
	for i in range(_fx.size() - 1, -1, -1):
		var e: Dictionary = _fx[i]
		var age := t - float(e["t0"])
		var life := float(e["life"])
		var n: Node3D = e["n"] if e["n"] is Node3D else null
		if age >= life or n == null:
			if String(e["k"]) == "flybomb" and n != null:
				explode_at(n.global_position)
			release(n)
			_fx.remove_at(i)
			continue
		var u := clampf(age / life, 0.0, 1.0)
		match String(e["k"]):
			"pow":
				(n as Label3D).modulate.a = 1.0 - u * u
				n.global_position = (e["p"] as Vector3) + Vector3(0, u * 1.5, 0)
			"ghost":
				if age < 0.0:
					n.visible = false
				else:
					n.visible = true
					((n as MeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("a", 0.55 * (1.0 - u))
			"hand":
				var a := _vis_xf(int(e["from"])).origin
				var b := _vis_xf(int(e["to"])).origin
				if not a.is_finite() or not b.is_finite():
					n.visible = false
					continue
				var k := u * 2.0 if u < 0.5 else 2.0 - u * 2.0
				n.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * 0.6), a.lerp(b, k) + Vector3(0, 1.6 + 2.0 * sin(PI * k), 0))
				n.visible = true
			"flybomb":
				var p0: Vector3 = e["p"]
				var d0: Vector3 = e["d"]
				var p := p0 + d0 * 30.0 * age + Vector3(0, 4.0 * age - 4.9 * age * age * 0.5, 0)
				n.global_position = p
				n.visible = true

# 自己身上的状态（规格14 §8.1 HUD）：被遥控 / 正在遥控、炸弹粘在车上、反弹镜、安全气囊、侧闪无敌
func _hud_tick(t: float) -> void:
	var lines := PackedStringArray()
	var me := x.it.my_slot()
	var car := x.it.car
	if x.remote_from >= 0:
		lines.append("被 %s 遥控 %.1f" % [x.it._who(x.remote_from), maxf(0.0, x.remote_until - t)])
	if x.remote_to >= 0:
		lines.append("正在遥控 %s" % x.it._who(x.remote_to))
	for e in x.bombs:
		if int(e["victim"]) == me and int(e["state"]) == 1:
			lines.append("炸弹粘在你车上！")
			break
	if x.mirror_ready():
		lines.append("反弹镜 %.1f" % maxf(0.0, x.refl_until - t))
	if car.bag_t > 0.0:
		lines.append("安全气囊 %.1f" % car.bag_t)
	if car.iframe_t > 0.0:
		lines.append("侧闪无敌")
	var txt := "\n".join(lines)
	if txt == _hud_text:
		return
	_hud_text = txt
	_hud.lines = lines
	_hud.visible = not lines.is_empty()
	_hud.queue_redraw()
