class_name TreeBreak
extends Node3D
# 规格15 §5 撞断树（v2.15，参考 FH6；和 UE ApexObstacleTrees.cpp 同一套规则和数值）。
# 碰撞池（obstacle_pool.gd）里的圆柱对上 world.tree_data 里的树：障碍表 kinds 写了网格名的按名字分（鸟居、柱子、灯塔不是树），
# 没写的（银岭、星汐湾）只认像树干的圆柱（r ≤ 0.9 m、h ≥ 4r、h ≥ 2 m）；离树的原点 ≤ max(1.5, r + 0.8) 米、高差 < 4 米，
# 知道网格名时只找这个树种的。表里说是树、却对不上树的：当硬的树（撤了碰撞会穿过一棵还看得见的树）。樱花不断（FH6 把樱花做成撞不断的）。
# 车速 ≥ 15 km/h、预测车身（水平的长方形，下一步扫过的位置）会碰到能断的树：碰撞体当场关掉（这一步的物理碰不到），
# 车只按粗细掉 2.5 %–10 % 的水平车速（树干半径 0.12 → 0.5 m，最多 14 km/h；擦边 × 0.4–1），偏心撞时车头往树那边偏（最多 18°/s）；
# 树藏起来（近处低模不画、中格 impostor 缩成 0），换成一棵会倒的树（绕树根倒下、树根滑一段、落地弹一下、5 秒后沉进地里），
# 叶片 / 木屑 / 细枝 / 雪团（银岭）碎屑、断裂声、镜头抖一下。断了的树离车 150 米以外、20 秒后长回来；放回发车位（开局、重开、回菜单）时全部长回来。

const BREAK_KMH := 15.0
const LOSS_MIN := 0.025
const LOSS_MAX := 0.10
const LOSS_MAX_KMH := 14.0
const YAW_KICK := 0.314               # 18°/s
const RESPAWN_M := 150.0
const RESPAWN_S := 20.0
const FALL_N := 6
const BITS_N := 160
const STRIDE := 16                    # 缓冲里每个实例的 float 数：变换 12 + 自定义 4（颜色 rgb、形状）
const HALF := Vector3(2.05, 0.31, 0.89)   # 车身碰撞盒半长（car.gd：4.1 × 0.62 × 1.78，中心在车身坐标 y 0.62）
const CTR := Vector3(0.0, 0.62, 0.0)
const MARGIN := 0.12
const THETA_MAX := 1.45

const DEBRIS := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
varying vec4 cd;
void vertex() {
	cd = INSTANCE_CUSTOM;
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	vec3 col = cd.rgb;
	float sh = cd.a;
	if (sh < 0.5) {
		// 叶片：两头尖的叶形 + 叶柄，中间的叶脉暗一点，透光
		float w = 0.62 * pow(max(1.0 - p.y * p.y, 0.0), 0.75) * (1.0 - 0.18 * p.y);
		bool stem = abs(p.x) < 0.05 && p.y > 0.7;
		if (abs(p.x) > w && !stem) discard;
		float e = abs(p.x) / max(w, 0.01);
		col *= mix(1.12, 0.86, e) * (1.0 - 0.22 * smoothstep(0.05, 0.0, abs(p.x)));
		BACKLIGHT = col * 0.55;
		ROUGHNESS = 0.75;
	} else if (sh < 1.5) {
		// 木屑 / 细枝：边缘参差的长条，顺着长的方向有木纹
		float ex = 0.80 + 0.16 * sin(p.y * 7.0 + cd.r * 40.0) * cos(p.x * 5.0);
		if (abs(p.x) > ex || abs(p.y) > 0.90 + 0.08 * sin(p.x * 9.0 + cd.g * 20.0)) discard;
		col *= 0.82 + 0.18 * sin(p.x * 21.0 + p.y * 2.0);
		ROUGHNESS = 0.9;
	} else {
		// 雪团：不规则的小团
		float a = atan(p.y, p.x);
		float rr = 0.70 + 0.14 * sin(a * 5.0 + cd.r * 30.0) + 0.08 * sin(a * 9.0 + 1.3);
		float l = length(p);
		if (l > rr) discard;
		col *= 0.90 + 0.10 * (1.0 - l / rr);
		BACKLIGHT = col * 0.2;
		ROUGHNESS = 0.6;
	}
	ALBEDO = col;
	if (!FRONT_FACING) NORMAL = -NORMAL;
}
"""

var car: Car
var sfx: Sfx
var cam: Cam
var world: World
var obst: ObstaclePool
var enabled := true                   # 测试临时关掉
var cls := PackedByteArray()          # 每个圆柱：0 还没分 / 1 不是树 / 2 不能断的树 / 3 能断
var tree_of := PackedInt32Array()     # 每个圆柱对上的 tree_data 序号（−1 = 没对上）
var broken_at := {}                   # 断了的圆柱 -> 断的时刻（本节点的秒）
var broken_n := 0                     # 测试：一共撞断几棵
var last_loss_kmh := 0.0              # 测试：最近一次撞断扣掉的 km/h
var last_ci := -1                     # 测试：最近撞断的圆柱
var _now := 0.0
var _resp_t := 0.0
var _snd_t := -9.0
var _snow := false
var _amt := 1.0                       # 碎屑多少（手机按画质 0.5 / 0.75 / 1，Mac 1）
var _falls: Array = []                # 每个 Dictionary：mi on ci t th om slide sv len axis dir b0 p0
var _mm: MultiMesh
var _buf := PackedFloat32Array()
var _bp := PackedVector3Array()
var _bv := PackedVector3Array()
var _bax := PackedVector3Array()
var _bang := PackedFloat32Array()
var _bspin := PackedFloat32Array()
var _blife := PackedFloat32Array()
var _bage := PackedFloat32Array()
var _bsize := PackedFloat32Array()
var _bdrag := PackedFloat32Array()
var _bcol := PackedColorArray()
var _bshape := PackedFloat32Array()
var _bh := 0
var _alive := 0
var _shown := 0
var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_custom_data = true
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	_mm.mesh = q
	_mm.instance_count = BITS_N
	_mm.visible_instance_count = 0
	var mi := MultiMeshInstance3D.new()
	mi.name = "TreeDebris"
	mi.multimesh = _mm
	mi.material_override = Mats.make("tree_debris", DEBRIS)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-6000, -300, -6000), Vector3(12000, 1500, 12000))
	add_child(mi)
	_buf.resize(BITS_N * STRIDE)
	_buf.fill(0.0)
	_bp.resize(BITS_N)
	_bv.resize(BITS_N)
	_bax.resize(BITS_N)
	_bang.resize(BITS_N)
	_bspin.resize(BITS_N)
	_blife.resize(BITS_N)
	_bage.resize(BITS_N)
	_bsize.resize(BITS_N)
	_bdrag.resize(BITS_N)
	_bcol.resize(BITS_N)
	_bshape.resize(BITS_N)
	_blife.fill(1.0)
	_bage.fill(99.0)
	for k in FALL_N:
		var fm := MultiMesh.new()
		fm.transform_format = MultiMesh.TRANSFORM_3D
		fm.use_custom_data = true
		fm.instance_count = 1
		var fi := MultiMeshInstance3D.new()
		fi.name = "FallingTree%d" % k
		fi.multimesh = fm
		fi.visible = false
		add_child(fi)
		_falls.append({"mi": fi, "on": false, "ci": -1, "t": 0.0, "th": 0.0, "om": 0.0, "slide": 0.0, "sv": 0.0, "len": 10.0,
			"axis": Vector3.RIGHT, "dir": Vector3.FORWARD, "b0": Basis.IDENTITY, "p0": Vector3.ZERO})

# 换图后（main._race_world_setup，碰撞池已按新地图装好）
func setup(c: Car, s: Sfx, k: Cam, w: World, o: ObstaclePool) -> void:
	car = c
	sfx = s
	cam = k
	world = w
	obst = o
	_reset_data()

func _reset_data() -> void:
	var n := obst.cyl.size() / 6 if obst != null else 0
	cls = PackedByteArray()
	cls.resize(n)
	cls.fill(0)
	tree_of = PackedInt32Array()
	tree_of.resize(n)
	tree_of.fill(-1)
	broken_at.clear()
	_snow = world != null and float(world.meta.get("frost", 0.0)) > 0.0
	_amt = 1.0 if Desk.active or world == null else float([0.5, 0.75, 1.0][clampi(world.quality, 0, 2)])
	_stop_fx()

# 断了的树全部长回来、倒着的树和碎屑收掉（放回发车位时：开局、重开、回菜单）
func restore_all() -> void:
	if obst != null and cls.size() != obst.cyl.size() / 6:
		_reset_data()
	var any := false
	for i in broken_at.keys():
		_restore(int(i), false)
		any = true
	if any and world != null and world.tree_c.is_finite():
		world._tree_update(world.tree_c, true)
	_stop_fx()

func _stop_fx() -> void:
	for fl in _falls:
		fl["on"] = false
		(fl["mi"] as MultiMeshInstance3D).visible = false
	_bage.fill(99.0)
	_alive = 0
	_shown = 0
	if _mm != null:
		_mm.visible_instance_count = 0

func _restore(i: int, refresh := true) -> void:
	broken_at.erase(i)
	obst.restore_cyl(i)
	if i < tree_of.size() and tree_of[i] >= 0 and world != null:
		world.hide_tree(tree_of[i], false, refresh)
	for fl in _falls:
		if fl["on"] and int(fl["ci"]) == i:
			fl["on"] = false
			(fl["mi"] as MultiMeshInstance3D).visible = false

# ------------------------------------------------------------------ 分类
# 网格名 → 1 不是树 / 2 不能断的树（樱花）/ 3 能断（同 UE ApexTrees::Classify，区分大小写）
static func kind_class(nm: String) -> int:
	for x in ["Falling", "Fallen", "Impostor", "Grass", "Hedge"]:
		if nm.contains(x):
			return 1
	if nm.contains("Sakura"):
		return 2
	for x in ["Maple", "Bamboo", "Cedar", "Pine", "Spruce", "Larch", "Bush", "Shrub", "Tree", "island_tree", "Palm", "Birch", "Oak"]:
		if nm.contains(x):
			return 3
	if nm.contains("Fir") and not nm.contains("Fire"):
		return 3
	return 1

func classify(i: int) -> int:
	if obst == null or i < 0 or i >= cls.size():
		return 1
	if cls[i] != 0:
		return cls[i]
	var o := i * 6
	var r := obst.cyl[o + 3]
	var h := obst.cyl[o + 4]
	var kn := obst.cyl_kind(i)
	var want := -1
	if kn != "":
		var kc := kind_class(kn)
		want = GameData.TREE_ORDER.find(kn)
		if kc == 1 or want < 0:
			# 不是树；或是树但移动版没有这个树种（对不上树的实例）：当硬的
			cls[i] = 1 if kc == 1 else 2
			return cls[i]
	elif r > 0.9 or h < 4.0 * r or h < 2.0:
		cls[i] = 1
		return 1
	var t := _nearest_tree(obst.cyl[o], obst.cyl[o + 1], obst.cyl[o + 2], maxf(1.5, r + 0.8), want)
	if t < 0:
		cls[i] = 2 if kn != "" else 1
		return cls[i]
	tree_of[i] = t
	var sp: String = GameData.TREE_ORDER[int(world.tree_data[t * 8 + 5])]
	cls[i] = 2 if sp.contains("Sakura") else 3
	return cls[i]

func _nearest_tree(x: float, z: float, y: float, maxd: float, want: int) -> int:
	if world == null or world.tree_data.is_empty():
		return -1
	var best := maxd * maxd
	var hit := -1
	var td := world.tree_data
	for cx in range(floori((x - maxd) / World.TREE_IDX), floori((x + maxd) / World.TREE_IDX) + 1):
		for cz in range(floori((z - maxd) / World.TREE_IDX), floori((z + maxd) / World.TREE_IDX) + 1):
			var l: Variant = world.tree_idx.get(Vector2i(cx, cz))
			if l == null:
				continue
			for tt in l:
				var b: int = int(tt) * 8
				if want >= 0 and int(td[b + 5]) != want:
					continue
				var dx := td[b] - x
				var dz := td[b + 1] - z
				var d2 := dx * dx + dz * dz
				if d2 < best and absf(td[b + 2] - y) < 4.0:
					best = d2
					hit = int(tt)
	return hit

# ------------------------------------------------------------------ 每个物理帧（main._physics_process，碰撞池 tick 之后）
func check(dt: float) -> void:
	_now += dt
	if not broken_at.is_empty() and _now - _resp_t > 0.5:
		_resp_t = _now
		_respawn()
	if not enabled or obst == null or not obst.ok or not obst.enabled or car == null or car.auto != null:
		return
	if cls.size() != obst.cyl.size() / 6:
		_reset_data()
	var v := car.linear_velocity
	var vh := Vector3(v.x, 0.0, v.z)
	var sp := vh.length()
	if sp * 3.6 < BREAK_KMH:
		return
	var xf := car.global_transform
	var c0 := xf * CTR
	var f := Vector3(xf.basis.x.x, 0.0, xf.basis.x.z)
	if f.length_squared() < 1e-6:
		return
	f = f.normalized()
	var rt := Vector3(-f.z, 0.0, f.x)
	var step := dt * 1.6 + 0.02
	var reach := sp * step + HALF.x + MARGIN + 0.3
	var hits: Array = []
	var cy := obst.cyl
	for ii in obst.slot_cyls():
		var i: int = ii
		var o := i * 6
		var px := cy[o]
		var pz := cy[o + 1]
		var r := cy[o + 3]
		var dx := px - c0.x
		var dz := pz - c0.z
		if dx * dx + dz * dz > (reach + r) * (reach + r):
			continue
		if c0.y + HALF.y + 0.3 < cy[o + 2] - r or c0.y - HALF.y - 0.3 > cy[o + 2] + cy[o + 4] + r:
			continue
		if classify(i) != 3:
			continue
		var rr := (r + MARGIN) * (r + MARGIN)
		for k in 3:
			var cx := c0.x + vh.x * step * 0.5 * k
			var cz := c0.z + vh.z * step * 0.5 * k
			var lx := (px - cx) * f.x + (pz - cz) * f.z
			var lz := (px - cx) * rt.x + (pz - cz) * rt.z
			var qx := clampf(lx, -HALF.x, HALF.x)
			var qz := clampf(lz, -HALF.z, HALF.z)
			if (lx - qx) * (lx - qx) + (lz - qz) * (lz - qz) < rr:
				hits.append(i)
				break
	for i in hits:
		_break(int(i), vh, c0, f, rt)

func _respawn() -> void:
	var cp := car.global_position if car != null else Vector3.ZERO
	var any := false
	for ii in broken_at.keys():
		var i: int = ii
		if _now - float(broken_at[i]) < RESPAWN_S:
			continue
		var dx := obst.cyl[i * 6] - cp.x
		var dz := obst.cyl[i * 6 + 1] - cp.z
		if dx * dx + dz * dz > RESPAWN_M * RESPAWN_M:
			_restore(i, false)
			any = true
	if any and world.tree_c.is_finite():
		world._tree_update(world.tree_c, true)

func _break(i: int, vh: Vector3, c0: Vector3, f: Vector3, rt: Vector3) -> void:
	obst.break_cyl(i)
	broken_at[i] = _now
	broken_n += 1
	last_ci = i
	var o := i * 6
	var r := obst.cyl[o + 3]
	var base := Vector3(obst.cyl[o], obst.cyl[o + 2], obst.cyl[o + 1])
	var size_n := clampf((r - 0.12) / 0.38, 0.0, 1.0)
	var sp := vh.length()
	var vn := vh / maxf(sp, 0.001)
	# 擦边（树在车身扫过的那条带子的边上）掉得少：垂直于行进方向，树离车身中线多远 / 车身在这个方向上的半宽
	var d := Vector3(base.x - c0.x, 0.0, base.z - c0.z)
	var perp := absf(vn.x * d.z - vn.z * d.x)
	var cosa := absf(vn.dot(f))
	var wp := HALF.x * sqrt(maxf(0.0, 1.0 - cosa * cosa)) + HALF.z * cosa
	var glance := lerpf(1.0, 0.4, clampf((perp - wp + 0.5) / (0.5 + r), 0.0, 1.0))
	# 偏心撞（树在车头一侧）：车头往树那边偏
	var side := 0.0
	var dc := base - car.global_position
	if dc.x * f.x + dc.z * f.z > 0.0:
		side = clampf((dc.x * rt.x + dc.z * rt.z) / 1.2, -1.0, 1.0)
	last_loss_kmh = car.tree_hit(lerpf(LOSS_MIN, LOSS_MAX, size_n) * glance, LOSS_MAX_KMH, size_n, side, YAW_KICK)
	if sfx != null and _now - _snd_t > 0.08:
		_snd_t = _now
		sfx.play("SFX_Tree_Break_%02d" % (1 + (i + broken_n) % 3), lerpf(-9.0, -1.0, clampf(sp * 3.6 / 120.0, 0.0, 1.0)), lerpf(1.08, 0.9, size_n))
	if cam != null:
		cam.kick(0.22 + 0.33 * size_n)
	var t := tree_of[i]
	var spn := ""
	if t >= 0:
		world.hide_tree(t, true)
		_fall(i, t, vh)
		spn = GameData.TREE_ORDER[int(world.tree_data[t * 8 + 5])]
	else:
		spn = obst.cyl_kind(i)
	_debris(i, base, r, obst.cyl[o + 4], vh, spn)

# ------------------------------------------------------------------ 倒下的树
func _fall(i: int, t: int, vh: Vector3) -> void:
	var slot := -1
	var oldest := -1.0
	for k in _falls.size():
		if not _falls[k]["on"]:
			slot = k
			break
		if float(_falls[k]["t"]) > oldest:
			oldest = float(_falls[k]["t"])
			slot = k
	if slot < 0:
		return
	var fl: Dictionary = _falls[slot]
	var td := world.tree_data
	var b := t * 8
	var spi := int(td[b + 5])
	var mesh: Mesh = world._tree_mesh(GameData.TREE_ORDER[spi])
	var mi: MultiMeshInstance3D = fl["mi"]
	mi.multimesh.mesh = mesh
	mi.multimesh.set_instance_custom_data(0, World._tint(spi, int(td[b + 6]), fposmod(td[b] * 0.37 + td[b + 1] * 0.71, 1.0)))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if world._tree_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var sc := td[b + 4]
	var p0 := Vector3(td[b], td[b + 2], td[b + 1])
	# 斜着往前、往车身外侧倒（让开车走的路，不压在车头上）；树根被车头顶出去一段
	var sp := vh.length()
	var dir := vh / sp if sp > 0.01 else Vector3(car.global_transform.basis.x.x, 0.0, car.global_transform.basis.x.z).normalized()
	var rel := p0 - car.global_position
	rel.y = 0.0
	var sd := rel - dir * rel.dot(dir)
	sd.y = 0.0
	if sd.length() < 0.01:
		sd = Vector3.UP.cross(dir) * (1.0 if (i & 1) == 1 else -1.0)
	dir = (dir * 0.75 + sd.normalized() * 0.65).normalized()
	fl["on"] = true
	fl["ci"] = i
	fl["t"] = 0.0
	fl["b0"] = Basis(Vector3.UP, -td[b + 3]).scaled(Vector3(sc, sc, sc))
	fl["p0"] = p0
	fl["dir"] = dir
	fl["axis"] = Vector3.UP.cross(dir).normalized()      # 绕这根轴转正角 = 树梢往 dir 倒
	fl["len"] = maxf(3.0, mesh.get_aabb().end.y * sc)
	fl["th"] = 0.03
	fl["om"] = clampf(0.30 * sp / float(fl["len"]), 0.35, 2.0)
	fl["slide"] = 0.0
	fl["sv"] = minf(0.5 * sp, 15.0)
	_fall_xf(fl)
	mi.visible = true

func _fall_xf(fl: Dictionary) -> void:
	var tt: float = fl["t"]
	var sink := (tt - 5.0) * 0.9 if tt > 5.0 else 0.0
	var p: Vector3 = (fl["p0"] as Vector3) + (fl["dir"] as Vector3) * float(fl["slide"]) - Vector3(0.0, sink, 0.0)
	var bs: Basis = Basis(fl["axis"] as Vector3, float(fl["th"])) * (fl["b0"] as Basis)
	(fl["mi"] as MultiMeshInstance3D).multimesh.set_instance_transform(0, Transform3D(bs, p))

# ------------------------------------------------------------------ 碎屑
func _leaf_col(spn: String) -> Color:
	var k := _rng.randf_range(0.75, 1.25)
	var c := Color(0.08, 0.16, 0.04)
	if spn.contains("Maple"):
		c = Color(0.55, 0.05, 0.02).lerp(Color(0.62, 0.32, 0.03), _rng.randf())
	elif spn.contains("Bamboo"):
		c = Color(0.13, 0.21, 0.045)
	elif spn.contains("Sakura"):
		c = Color(0.85, 0.50, 0.58)
	elif spn.contains("Cedar") or spn.contains("Pine") or spn.contains("Fir") or spn.contains("Spruce"):
		c = Color(0.05, 0.10, 0.03)
	return Color(c.r * k, c.g * k, c.b * k)

func _unit() -> Vector3:
	var z := _rng.randf_range(-1.0, 1.0)
	var a := _rng.randf() * TAU
	var s := sqrt(1.0 - z * z)
	return Vector3(s * cos(a), z, s * sin(a))

func _add(shape: float, p: Vector3, v: Vector3, size: float, life: float, drag: float, c: Color) -> void:
	var k := _bh
	_bh = (_bh + 1) % BITS_N          # 太多：挤掉最早的
	_bp[k] = p
	_bv[k] = v
	_bax[k] = _unit()
	_bang[k] = _rng.randf() * TAU
	_bspin[k] = _rng.randf_range(-9.0, 9.0)
	_blife[k] = life
	_bage[k] = 0.0
	_bsize[k] = size
	_bdrag[k] = drag
	_bcol[k] = c
	_bshape[k] = shape

func _debris(i: int, base: Vector3, r: float, h0: float, vh: Vector3, spn: String) -> void:
	_rng.seed = i * 7919 + broken_n * 31
	var sp := vh.length()
	var dir := vh / maxf(sp, 0.001)
	var h := maxf(h0, 3.0)
	# 叶片 / 针叶：从树冠高度散开，跟着车往前带一点，飘着落
	for k in int(40 * _amt):
		var p := base + Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.0, 1.0)) * (r + 1.3) + Vector3(0.0, h * _rng.randf_range(0.25, 0.85), 0.0)
		var v := dir * sp * _rng.randf_range(0.12, 0.45) + _unit() * _rng.randf_range(1.5, 4.5) + Vector3(0.0, _rng.randf_range(0.6, 3.2), 0.0)
		_add(0.0, p, v, _rng.randf_range(0.09, 0.17), _rng.randf_range(1.8, 3.2), 2.2, _leaf_col(spn))
	# 木屑：从撞的高度（车身）崩出来，快、落得快
	for k in int(8 * maxf(_amt, 0.75)):
		var p := base + Vector3(0.0, _rng.randf_range(0.3, 1.0), 0.0) + _unit() * r
		var v := dir * sp * _rng.randf_range(0.25, 0.65) + _unit() * _rng.randf_range(1.5, 3.8) + Vector3(0.0, _rng.randf_range(1.5, 4.8), 0.0)
		var kc := _rng.randf_range(0.7, 1.2)
		_add(1.0, p, v, _rng.randf_range(0.06, 0.12), _rng.randf_range(0.9, 1.5), 0.35, Color(0.42 * kc, 0.29 * kc, 0.16 * kc))
	# 细枝：树冠下半截折断的小枝，长条、翻着飞
	for k in int(6 * maxf(_amt, 0.75)):
		var p := base + Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.0, 1.0)) * (r + 0.6) + Vector3(0.0, _rng.randf_range(0.8, minf(h * 0.5, 4.0)), 0.0)
		var v := dir * sp * _rng.randf_range(0.20, 0.55) + _unit() * _rng.randf_range(1.2, 3.2) + Vector3(0.0, _rng.randf_range(1.2, 3.8), 0.0)
		var kc := _rng.randf_range(0.8, 1.2)
		_add(1.2, p, v, _rng.randf_range(0.28, 0.6), _rng.randf_range(1.2, 2.0), 0.5, Color(0.20 * kc, 0.13 * kc, 0.07 * kc))
	# 雪块：银岭的树枝上抖下来的雪（不规则的小团，一阵一阵落）
	if _snow:
		for k in int(24 * _amt):
			var p := base + Vector3(_rng.randf_range(-1.0, 1.0), 0.0, _rng.randf_range(-1.0, 1.0)) * (r + 1.6) + Vector3(0.0, h * _rng.randf_range(0.35, 0.9), 0.0)
			var v := dir * sp * _rng.randf_range(0.08, 0.25) + _unit() * _rng.randf_range(0.8, 2.6) + Vector3(0.0, _rng.randf_range(0.0, 1.6), 0.0)
			_add(2.0, p, v, _rng.randf_range(0.06, 0.15), _rng.randf_range(1.0, 1.8), 1.6, Color(0.90, 0.92, 0.96))
	_alive = BITS_N

# ------------------------------------------------------------------ 画面（每帧）
func _process(dt: float) -> void:
	for fl in _falls:
		if not fl["on"]:
			continue
		fl["t"] = float(fl["t"]) + dt
		var ln: float = fl["len"]
		var om: float = float(fl["om"]) + 1.5 * 9.8 / ln * sin(float(fl["th"])) * dt
		var th: float = float(fl["th"]) + om * dt
		if th >= THETA_MAX:
			th = THETA_MAX
			om = -0.22 * om if om > 0.6 else 0.0
		fl["om"] = om
		fl["th"] = th
		fl["slide"] = float(fl["slide"]) + float(fl["sv"]) * dt
		fl["sv"] = maxf(0.0, float(fl["sv"]) - 24.0 * dt)
		if float(fl["t"]) > 7.5:
			fl["on"] = false
			(fl["mi"] as MultiMeshInstance3D).visible = false
			continue
		_fall_xf(fl)
	if _alive == 0 and _shown == 0:
		return
	# 碎屑：叶片飘（重力小、阻力大、左右晃），木屑落得快，雪团慢慢散；最后 0.3 秒缩小消失
	var n := 0
	for k in BITS_N:
		var age := _bage[k] + dt
		if age >= _blife[k]:
			_bage[k] = 99.0
			continue
		_bage[k] = age
		var shp := _bshape[k]
		var g := 0.30 if shp < 0.5 else (1.0 if shp < 1.5 else 0.55)
		var v := _bv[k]
		v.y -= 9.8 * g * dt
		v *= exp(-_bdrag[k] * dt)
		if shp < 0.5:
			v += Vector3(sin(age * 7.0 + _bang[k]) * 1.6, 0.0, cos(age * 6.1 + _bang[k]) * 1.6) * dt
		_bv[k] = v
		var p := _bp[k] + v * dt
		_bp[k] = p
		_bang[k] += _bspin[k] * dt
		var s := _bsize[k] * clampf((_blife[k] - age) / 0.3, 0.0, 1.0)
		var asp := (0.12 if shp > 1.1 else 0.45) if (shp > 0.5 and shp < 1.5) else 1.0
		var bs := Basis(_bax[k], _bang[k])
		var bx := bs.x * s
		var by := bs.y * (s * asp)
		var bz := bs.z * s
		var o := n * STRIDE
		_buf[o] = bx.x
		_buf[o + 1] = by.x
		_buf[o + 2] = bz.x
		_buf[o + 3] = p.x
		_buf[o + 4] = bx.y
		_buf[o + 5] = by.y
		_buf[o + 6] = bz.y
		_buf[o + 7] = p.y
		_buf[o + 8] = bx.z
		_buf[o + 9] = by.z
		_buf[o + 10] = bz.z
		_buf[o + 11] = p.z
		var c := _bcol[k]
		_buf[o + 12] = c.r
		_buf[o + 13] = c.g
		_buf[o + 14] = c.b
		_buf[o + 15] = shp
		n += 1
	if n > 0:
		RenderingServer.multimesh_set_buffer(_mm.get_rid(), _buf)
	_mm.visible_instance_count = n
	_alive = n
	_shown = n

# 测试：现在倒着的树 / 碎屑有几个
func falling_now() -> int:
	var n := 0
	for fl in _falls:
		if fl["on"]:
			n += 1
	return n

func debris_now() -> int:
	return _alive
