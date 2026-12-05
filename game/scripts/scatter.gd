class_name Scatter
extends Node3D
# 规格14 §2.5 移动版运行时地表散布：以相机为中心，按 16 m 格子确定性地放草丛、野花、碎石（种子 = 格子坐标 + 地图），
# 半径按画质档（Gfx.scatter_radius：手机 流畅 不放 / 均衡 36 m / 精致 50 m，Mac 36 / 50 / 60），离相机远了回收。
# 只是画面：没有碰撞，不投影，不影响玩法。
#
# 怎么放：
# - 高度：优先 assets-godot 导出的 height5.bin（map.json 的 hgrid，规格14 §2.1：小端 float16、5 m 网格），采样点对齐它的网格；
#   没有就向下打射线，只认 "terrain" 组的碰撞体（碰撞体本身或它的 CollisionShape3D 在组里）；再没有就不放。
# - 避开：离赛道中线不到路面 + 路肩（地图已有路边草带时从草带外缘起）；射线打到地形组以外的碰撞体（路、平台、桥、房子）
#   且高于地面的地方；水面以下；游乐场的大平台。用 5 m 采样点上的“能放的概率”做双线性插值。
# - 种类和疏密：坡缓的地方草多、陡坡碎石多，草丛按 9 m 尺度的噪声成片、野花按 15 m 尺度的噪声成簇；颜色按地图。
# 性能：32 m 一块、每块每种一个 MultiMesh（池子，按需新建、之后反复用）；生成按时间片在 _process 里做，
# 每帧最多约 0.5 ms，一个 16 m 格子分十来步；块生成完才整块交给 MultiMesh（一次上传）。离开半径的块马上回收。
# 着色器里离相机 fade_end 前 8 m 从 0 长到原大小，块整块出现时不会“冒”出来。

const CELL := 16.0                   # 确定性的格子
const BLOCK := 32.0                  # 画的单位（2×2 个格子）
const SAMP := 5.0                    # 采样点间距
const NS := 6                        # 每个格子 6×6 个采样点（盖住格子再往外一点，双线性插值用）
const GRID := [8, 5, 6]              # 每个格子每种的候选点：草 8×8、花 5×5、碎石 6×6（jitter 网格，按概率留下）
const STRIDE := [12, 16, 16]         # MultiMesh 每个实例几个数：草只有变换；花和碎石带颜色（INSTANCE_CUSTOM）
const NVAR := 16                     # 每种 16 个“转角 + 大小”
const TERRAIN_GROUP := &"terrain"
const TEST_LAYER := 1 << 15          # 第 16 层：测试里临时建的地形碰撞（gfx_test.gd，车不和它碰）
const RAY_MASK := 1 | TEST_LAYER
const BUDGET_US := 500
const MAX_SLOTS := 64
const TB := 64.0                     # 赛道中线点分桶的边长

class Slot:
	var key := Vector2i.ZERO
	var mmi: Array[MultiMeshInstance3D] = []

var world: World
var radius := 0.0
var _base_r := 0.0
var _trim := 1.0
var _dens := -1.0
var _dk := PackedFloat32Array([0.85, 0.5, 0.25])   # 地图的三种密度
var _inner := 12.5                   # 草：离中线多远开始（往外 6 m 渐密）
var _inner2 := 12.5                  # 花和碎石
var _water := -1.0e9
var _pad := Rect2()
var _seed := 0
var _h5 := PackedByteArray()        # 自己读的 height5.bin（float16）
var _hf := PackedFloat32Array()      # 或者 world 已经解好的高度（assets-godot 的 world.hdata，Godot y）
var _has_h := false                  # 有高度表（_hf 或 _h5）
var _hx0 := 0.0
var _hz0 := 0.0
var _hdx := 5.0
var _hnx := 0
var _hnz := 0
var _tb := {}                        # 64 m 桶 → 里面的赛道中线点（Array of Vector2）
var _reach := 30.0                   # 离中线多远以外就不用算距离了（草的起点 + 渐变 + 1 m）
var _mesh: Array = []
var _mat: Array = []
var _vv := PackedFloat32Array()      # 变换的基：种类 k、变体 v 在 (k·NVAR + v)·9 起的 9 个数（按 MultiMesh 缓冲的行序）
var _cap := PackedInt32Array([0, 0, 0])
var _reg := PackedInt32Array([0, 0, 0])
var _bb := PackedFloat32Array()      # 正在生成的那一块的三种缓冲（一个大数组分三段；同时只生成一块）
var _cnt := PackedInt32Array([0, 0, 0])
var _pal_f := PackedColorArray()     # 花瓣颜色
var _pal_p := Color(0.54, 0.52, 0.49)
var _gb := Color(0.30, 0.42, 0.14)   # 草根、草尖（和路边草一样）
var _gt := Color(0.56, 0.68, 0.30)
# 池
var _slots: Array = []               # 全部 Slot
var _free: Array = []
var _active := {}                    # Vector2i → Slot
var _want: Array = []                # 还没生成的块（近的在前）
var _ref_pos := Vector3(1.0e9, 0.0, 0.0)
var _dirty := true
var _cam_y := 0.0
var _space: PhysicsDirectSpaceState3D
var _ray := PhysicsRayQueryParameters3D.new()
# 正在生成的块 / 格子
var _cur: Slot = null
var _bx0 := 0.0
var _bz0 := 0.0
var _lo := 0.0
var _hi := 0.0
var _ci := 0
var _step := 0
var _cx0 := 0.0
var _cz0 := 0.0
var _cseed := 0
var _sx := 0.0
var _sz := 0.0
var _bucket: Array = []
var _sh := PackedFloat32Array()      # 采样点：高度（NAN = 没有）
var _sok := PackedFloat32Array()     # 1 能放 / 0 不能
var _sd := PackedFloat32Array()      # 离赛道中线（米）
var _n1 := PackedFloat32Array()      # 草丛疏密的噪声
var _n2 := PackedFloat32Array()      # 野花成簇的噪声
var _sl := PackedFloat32Array()      # 坡度（高差 / 水平距离）
var _pg := PackedFloat32Array()      # 三种“能放的概率”
var _pf := PackedFloat32Array()
var _pp := PackedFloat32Array()
# 统计（测试打印）
var st_cells := 0
var st_blocks := 0
var st_us := 0
var st_max_us := 0

func setup(w: World, dir: String) -> void:
	world = w
	_seed = w.map_id.hash() & 0x7fffffff
	_space = get_world_3d().direct_space_state
	_ray.collision_mask = RAY_MASK
	_ray.hit_back_faces = true
	var n := NS * NS
	_sh.resize(n)
	_sok.resize(n)
	_sd.resize(n)
	_n1.resize(n)
	_n2.resize(n)
	_sl.resize(n)
	_pg.resize(n)
	_pf.resize(n)
	_pp.resize(n)
	# 已有路边草带（UE 导出的 SM_Grass_Clump，离中线 9–22 m）的图：草从草带外缘起，接得上不叠成两倍
	_inner = 19.0 if FileAccess.file_exists(dir + "SM_Grass_Clump.bin") else 12.5
	_inner2 = 12.5
	var wz: Variant = w.meta.get("water", null)
	_water = float(wz) if wz != null else -1.0e9
	if w.meta.get("free", false):
		var b: Array = w.meta.get("bounds", [])
		if b.size() == 4:
			_pad = Rect2(float(b[0]) - 2.0, float(b[2]) - 2.0, float(b[1]) - float(b[0]) + 4.0, float(b[3]) - float(b[2]) + 4.0)
	# 高度表（规格14 §2.1）：UE (x0 + dx·i, y0 + dx·j) = Godot (x, z)，第 j 行第 i 列。
	# world 已经把 height5.bin 解成 float 了（assets-godot 的 hdata / hg_nx / hg_ny / hg_x0 / hg_z0，按名字读）就直接用，不再读一遍文件
	var hg: Variant = w.meta.get("hgrid", null)
	var hd: Variant = w.get(&"hdata")
	if hd is PackedFloat32Array and hd.size() > 0:
		_hf = hd
		_hnx = int(w.get(&"hg_nx"))
		_hnz = int(w.get(&"hg_ny"))
		_hx0 = float(w.get(&"hg_x0"))
		_hz0 = float(w.get(&"hg_z0"))
		_hdx = float(hg.get("dx", 5.0)) if hg is Dictionary else 5.0
		if _hnx < 2 or _hnz < 2 or _hf.size() < _hnx * _hnz:
			_hf = PackedFloat32Array()
	if _hf.is_empty() and hg is Dictionary:
		var f := dir + String(hg.get("file", "height5.bin"))
		if FileAccess.file_exists(f):
			_hnx = int(hg.get("nx", 0))
			_hnz = int(hg.get("ny", 0))
			_hx0 = float(hg.get("x0", 0.0))
			_hz0 = float(hg.get("y0", 0.0))
			_hdx = float(hg.get("dx", 5.0))
			_h5 = FileAccess.get_file_as_bytes(f)
			if _hnx < 2 or _hnz < 2 or _hdx <= 0.0 or _h5.size() < _hnx * _hnz * 2:
				push_warning("散布：高度表大小不对，改用射线")
				_h5 = PackedByteArray()
	_has_h = not _hf.is_empty() or not _h5.is_empty()
	# 赛道中线点（3 m 一个）按 64 m 分桶；生成每个格子时再挑出够得着的（_begin_cell）
	var tr: Track = w.track
	for i in tr.n:
		var p := tr.p[i]
		var key := Vector2i(floori(p.x / TB), floori(p.z / TB))
		if not _tb.has(key):
			_tb[key] = []
		_tb[key].append(Vector2(p.x, p.z))
	_reach = maxf(_inner + 6.0, _inner2 + 4.0) + 1.0
	_palette(w.map_id)
	_build()
	set_quality(w.quality)

func _palette(id: String) -> void:
	match id:
		"MomijiTouge":
			_gb = Color(0.42, 0.36, 0.14)
			_gt = Color(0.78, 0.66, 0.34)
			_pal_f = PackedColorArray([Color(0.92, 0.90, 0.86), Color(0.95, 0.82, 0.35), Color(0.62, 0.50, 0.85), Color(0.80, 0.22, 0.12)])
			_pal_p = Color(0.50, 0.45, 0.38)
			_dk = PackedFloat32Array([0.85, 0.22, 0.40])
		"KuroshioCircuit":
			_pal_f = PackedColorArray([Color(0.98, 0.86, 0.28), Color(0.94, 0.94, 0.90), Color(0.72, 0.62, 0.92), Color(0.98, 0.86, 0.28)])
			_pal_p = Color(0.60, 0.58, 0.54)
			_dk = PackedFloat32Array([0.60, 0.30, 0.50])
		"GinreiPass":
			# 雪山（UE 交接 notes_v214_snow：雪地只放少量枯草 / 碎石，不放花草）：稀疏的枯黄草、没有野花、深灰的岩屑
			_gb = Color(0.34, 0.29, 0.18)
			_gt = Color(0.70, 0.62, 0.42)
			_pal_f = PackedColorArray([Color(0.92, 0.92, 0.90), Color(0.92, 0.92, 0.90), Color(0.92, 0.92, 0.90), Color(0.92, 0.92, 0.90)])   # 野花密度 0，不会用到
			_pal_p = Color(0.40, 0.40, 0.42)
			_dk = PackedFloat32Array([0.30, 0.0, 0.45])
		"HoshishioBay":
			# 港湾城市（公园、山坡、岬角）：草照常，野花少（修剪过的草地），碎石偏灰
			_pal_f = PackedColorArray([Color(0.95, 0.95, 0.92), Color(0.95, 0.60, 0.72), Color(0.98, 0.84, 0.25), Color(0.95, 0.95, 0.92)])
			_pal_p = Color(0.52, 0.52, 0.52)
			_dk = PackedFloat32Array([0.70, 0.12, 0.25])
		_:
			_pal_f = PackedColorArray([Color(0.95, 0.95, 0.92), Color(0.95, 0.60, 0.72), Color(0.98, 0.84, 0.25), Color(0.74, 0.62, 0.94)])
			_pal_p = Color(0.54, 0.52, 0.49)
			_dk = PackedFloat32Array([0.85, 0.50, 0.25])

func _build() -> void:
	var grass := World._tuft(9, 0.34, 0.34)
	var gm := Mats.make("scatter_grass", Mats.SCATTER_GRASS, {"base": _gb, "tip": _gt})
	grass.surface_set_material(0, gm)
	var fl := _flower_mesh()
	var fm := Mats.make("scatter", Mats.SCATTER, {"sway": 1.0})
	fl.surface_set_material(0, fm)
	var pb := _pebble_mesh()
	var pm := Mats.make("scatter", Mats.SCATTER, {"sway": 0.0})
	pb.surface_set_material(0, pm)
	_mesh = [grass, fl, pb]
	_mat = [gm, fm, pm]
	# 每种 16 个变体：转角均匀铺开，大小按种类（草和路边草一样 1.3–2.2；碎石小的多、偶尔大的）
	_vv.resize(3 * NVAR * 9)
	for k in 3:
		for v in NVAR:
			var t := (float(v) + 0.5) / NVAR
			var s := 1.0
			match k:
				0:
					s = lerpf(1.3, 2.2, fposmod(t * 7.0, 1.0))
				1:
					s = lerpf(0.8, 1.3, fposmod(t * 5.0, 1.0))
				_:
					var u := fposmod(t * 11.0, 1.0)
					s = 0.5 + 1.6 * u * u
			var b := Basis(Vector3.UP, TAU * t + 0.37 * k).scaled(Vector3(s, s * (0.8 if k == 2 else 1.0), s))
			var o := (k * NVAR + v) * 9
			_vv[o] = b.x.x
			_vv[o + 1] = b.y.x
			_vv[o + 2] = b.z.x
			_vv[o + 3] = b.x.y
			_vv[o + 4] = b.y.y
			_vv[o + 5] = b.z.y
			_vv[o + 6] = b.x.z
			_vv[o + 7] = b.y.z
			_vv[o + 8] = b.z.z
	var at := 0
	for k in 3:
		var g: int = GRID[k]
		_cap[k] = 4 * g * g
		_reg[k] = at
		at += _cap[k] * int(STRIDE[k])
	_bb.resize(at)

# ---------------------------------------------------------------- 画质 / 掉帧兜底
func set_quality(q: int) -> void:
	_base_r = Gfx.scatter_radius(q)
	var d := Gfx.scatter_density(q)
	if d != _dens:
		_dens = d
		clear()
	_apply_radius()

func set_trim(k: float) -> void:
	_trim = k
	_apply_radius()

func _apply_radius() -> void:
	radius = _base_r * _trim
	for m in _mat:
		m.set_shader_parameter(&"fade_end", maxf(radius, 1.0))
	_dirty = true
	if radius <= 0.0:
		clear()

# 全部回收（换画质密度时重新生成）
func clear() -> void:
	for key in _active:
		_park(_active[key])
	_active.clear()
	if _cur != null:
		_park(_cur)
		_cur = null
	_want.clear()
	_dirty = true

func _park(s: Slot) -> void:
	for m in s.mmi:
		m.visible = false
	_free.append(s)

# ---------------------------------------------------------------- 每帧
func _process(_dt: float) -> void:
	if radius <= 0.0 or not is_inside_tree():
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var cp := cam.global_position
	_cam_y = cp.y
	if _dirty or Vector2(cp.x - _ref_pos.x, cp.z - _ref_pos.z).length_squared() > 36.0:
		_refresh(cp)
	var t0 := Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < BUDGET_US:
		if not _work():
			break
	var us := Time.get_ticks_usec() - t0
	st_us += us
	st_max_us = maxi(st_max_us, us)

# 测试用：马上把半径里的块全部生成完（截图前）
func fill_now() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or radius <= 0.0:
		return
	_cam_y = cam.global_position.y
	_refresh(cam.global_position)
	while _work():
		pass

# 半径（+8 m）碰得到的块：多出来的回收，缺的排队（近的先）。相机每走 6 m 或半径变了做一次
func _refresh(cp: Vector3) -> void:
	_ref_pos = cp
	_dirty = false
	var r := radius + 8.0
	var need := {}
	for bz in range(floori((cp.z - r) / BLOCK), floori((cp.z + r) / BLOCK) + 1):
		for bx in range(floori((cp.x - r) / BLOCK), floori((cp.x + r) / BLOCK) + 1):
			var dx := maxf(0.0, maxf(bx * BLOCK - cp.x, cp.x - (bx + 1) * BLOCK))
			var dz := maxf(0.0, maxf(bz * BLOCK - cp.z, cp.z - (bz + 1) * BLOCK))
			var d2 := dx * dx + dz * dz
			if d2 <= r * r:
				need[Vector2i(bx, bz)] = d2
	for key in _active.keys():
		if not need.has(key):
			_park(_active[key])
			_active.erase(key)
	if _cur != null and not need.has(_cur.key):
		_park(_cur)
		_cur = null
	_want.clear()
	for key in need:
		if not _active.has(key) and (_cur == null or _cur.key != key):
			_want.append(key)
	_want.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return need[a] < need[b])

# 做一步；没有活了返回 false
func _work() -> bool:
	if _cur == null:
		if _want.is_empty():
			return false
		var key: Vector2i = _want.pop_front()
		if _active.has(key):
			return true
		if _free.is_empty():
			if _slots.size() >= MAX_SLOTS:
				_want.clear()
				return false
			_free.append(_new_slot())
		_cur = _free.pop_back()
		_cur.key = key
		_bx0 = key.x * BLOCK
		_bz0 = key.y * BLOCK
		_cnt[0] = 0
		_cnt[1] = 0
		_cnt[2] = 0
		_lo = 1.0e9
		_hi = -1.0e9
		_ci = 0
		_begin_cell()
		return true
	if _step < NS:
		_sample_row(_step)
	elif _step == NS:
		_probs()
	else:
		_gen(_step - NS - 1)
	_step += 1
	if _step > NS + 3:
		st_cells += 1
		_ci += 1
		if _ci < 4:
			_begin_cell()
		else:
			_finish()
	return true

func _new_slot() -> Slot:
	var s := Slot.new()
	for k in 3:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = k > 0
		mm.mesh = _mesh[k]
		mm.instance_count = _cap[k]
		mm.visible_instance_count = 0
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.visible = false
		add_child(mi)
		s.mmi.append(mi)
	_slots.append(s)
	return s

func _begin_cell() -> void:
	var cxi := _cur.key.x * 2 + (_ci % 2)
	var czi := _cur.key.y * 2 + (_ci / 2)
	_cx0 = cxi * CELL
	_cz0 = czi * CELL
	_cseed = _mix(_mix(cxi * 73856093) ^ (czi * 19349663) ^ _seed)
	_step = 0
	if _has_h:
		# 对齐高度表的格点：格点上的高度就是表里的值，双线性插值和地形网格一致
		_sx = _hx0 + _hdx * floorf((_cx0 - _hx0) / _hdx)
		_sz = _hz0 + _hdx * floorf((_cz0 - _hz0) / _hdx)
	else:
		_sx = _cx0 - 2.5
		_sz = _cz0 - 2.5
	# 采样点（_sx … _sx + 25）够得着的赛道中线点
	_bucket.clear()
	var x0 := _sx - _reach
	var x1 := _sx + SAMP * (NS - 1) + _reach
	var z0 := _sz - _reach
	var z1 := _sz + SAMP * (NS - 1) + _reach
	for bz in range(floori(z0 / TB), floori(z1 / TB) + 1):
		for bx in range(floori(x0 / TB), floori(x1 / TB) + 1):
			for p in _tb.get(Vector2i(bx, bz), []):
				if p.x >= x0 and p.x <= x1 and p.y >= z0 and p.y <= z1:
					_bucket.append(p)

static func _mix(a: int) -> int:
	var h := a & 0xFFFFFFFF
	h = ((h ^ 61) ^ (h >> 16)) & 0xFFFFFFFF
	h = (h + (h << 3)) & 0xFFFFFFFF
	h = h ^ (h >> 4)
	h = (h * 0x27d4eb2d) & 0xFFFFFFFF
	return h ^ (h >> 15)

# 值噪声（0–1），s 米一格
func _noise(x: float, z: float, s: float, sd: int) -> float:
	var fx := x / s
	var fz := z / s
	var ix := floori(fx)
	var iz := floori(fz)
	var tx := fx - ix
	var tz := fz - iz
	tx = tx * tx * (3.0 - 2.0 * tx)
	tz = tz * tz * (3.0 - 2.0 * tz)
	var a := float(_mix((ix * 73856093) ^ (iz * 19349663) ^ sd) & 0xFFFF) / 65535.0
	var b := float(_mix(((ix + 1) * 73856093) ^ (iz * 19349663) ^ sd) & 0xFFFF) / 65535.0
	var c := float(_mix((ix * 73856093) ^ ((iz + 1) * 19349663) ^ sd) & 0xFFFF) / 65535.0
	var d := float(_mix(((ix + 1) * 73856093) ^ ((iz + 1) * 19349663) ^ sd) & 0xFFFF) / 65535.0
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), tz)

# 一行采样点：高度、能不能放、离中线多远、两种噪声
func _sample_row(j: int) -> void:
	var z := _sz + j * SAMP
	for i in NS:
		var x := _sx + i * SAMP
		var q := j * NS + i
		var hy := NAN
		var ok := 1.0
		if _has_h:
			var gi := roundi((x - _hx0) / _hdx)
			var gj := roundi((z - _hz0) / _hdx)
			if gi >= 0 and gj >= 0 and gi < _hnx and gj < _hnz:
				hy = _hf[gj * _hnx + gi] if not _hf.is_empty() else _h5.decode_half((gj * _hnx + gi) * 2)
				if hy < -400.0:      # 表里没数据的格点（约定写 -500 或更低）
					hy = NAN
		# 射线：没有高度表时高度从这里来；打到地形组以外的碰撞体（路、平台、桥、房子）而且不低于地面 1 m 的不放
		_ray.from = Vector3(x, _cam_y + 120.0, z)
		_ray.to = Vector3(x, _cam_y - 220.0, z)
		var hit := _space.intersect_ray(_ray)
		if not hit.is_empty():
			var hp: Vector3 = hit["position"]
			if _is_ground(hit):
				if not _has_h:
					hy = hp.y
			elif is_nan(hy) or hp.y > hy - 1.0:
				ok = 0.0
		if is_nan(hy) or hy < _water + 0.2 or (_pad.size.x > 0.0 and _pad.has_point(Vector2(x, z))):
			ok = 0.0
		_sh[q] = hy
		_sok[q] = ok
		_sd[q] = _road_d(x, z)
		_n1[q] = _noise(x, z, 9.0, _seed)
		_n2[q] = _noise(x, z, 15.0, _seed ^ 0x5bd1e995)

# 到够得着的赛道中线点（3 m 一个）的最近距离
func _road_d(x: float, z: float) -> float:
	var d2 := 1.0e6
	for p in _bucket:
		var dx: float = p.x - x
		var dz: float = p.y - z
		d2 = minf(d2, dx * dx + dz * dz)
	return sqrt(d2)

# 射线打到的是地形（"terrain" 组的碰撞体，或者它的 CollisionShape3D 在组里）；gfx_test 挑路外草地机位也用
static func _is_ground(hit: Dictionary) -> bool:
	var co := hit.get("collider") as CollisionObject3D
	if co == null:
		return false
	if co.is_in_group(TERRAIN_GROUP):
		return true
	var sid := int(hit.get("shape", -1))
	if sid >= 0:
		var sn := co.shape_owner_get_owner(co.shape_find_owner(sid)) as Node
		if sn != null and sn.is_in_group(TERRAIN_GROUP):
			return true
	return false

# 采样点上三种的概率（坡度、离路、噪声；地图密度和画质在 _gen 里乘）
func _probs() -> void:
	for q in NS * NS:
		if _sok[q] <= 0.0:
			_pg[q] = 0.0
			_pf[q] = 0.0
			_pp[q] = 0.0
			_sl[q] = 0.0
			continue
		var i := q % NS
		var j := q / NS
		var h := _sh[q]
		var hl := _sh[q - 1] if i > 0 else NAN
		var hr := _sh[q + 1] if i < NS - 1 else NAN
		var hd := _sh[q - NS] if j > 0 else NAN
		var hu := _sh[q + NS] if j < NS - 1 else NAN
		var gx := 0.0
		var gz := 0.0
		if not is_nan(hl) and not is_nan(hr):
			gx = (hr - hl) / (2.0 * SAMP)
		elif not is_nan(hr):
			gx = (hr - h) / SAMP
		elif not is_nan(hl):
			gx = (h - hl) / SAMP
		if not is_nan(hd) and not is_nan(hu):
			gz = (hu - hd) / (2.0 * SAMP)
		elif not is_nan(hu):
			gz = (hu - h) / SAMP
		elif not is_nan(hd):
			gz = (h - hd) / SAMP
		var s := sqrt(gx * gx + gz * gz)
		_sl[q] = s
		var d := _sd[q]
		var rg := clampf((d - _inner) / 6.0, 0.0, 1.0)
		var rd := clampf((d - _inner2) / 4.0, 0.0, 1.0)
		var n1 := _n1[q]
		_pg[q] = rg * clampf(1.35 - s * 1.1, 0.2, 1.0) * (0.5 + 0.7 * n1)
		_pf[q] = rd * clampf(1.0 - s * 1.6, 0.0, 1.0) * smoothstep(0.52, 0.72, _n2[q])
		_pp[q] = rd * clampf(0.3 + s, 0.3, 1.0) * (1.15 - 0.6 * n1)

# 一种东西在当前格子里的实例：jitter 网格上每个候选点一个哈希（抖动 x / z、取舍、变体、颜色各用几位）
func _gen(k: int) -> void:
	var n: int = GRID[k]
	var sp := CELL / n
	var stride: int = STRIDE[k]
	var cap: int = _cap[k]
	var r0: int = _reg[k]
	var cnt: int = _cnt[k]
	var dens: float = _dk[k] * _dens
	var pa: PackedFloat32Array = _pg if k == 0 else (_pf if k == 1 else _pp)
	var rin: float = _inner if k == 0 else _inner2       # 离中线的起放距离
	var sink := 0.03 if k == 0 else 0.02
	var lx0 := _cx0 - _sx
	var lz0 := _cz0 - _sz
	var inv := 1.0 / SAMP
	var cs := _cseed ^ ((k + 1) * 0x45d9f3b)
	for gj in n:
		for gi in n:
			var h := (cs ^ ((gj * n + gi + 1) * 0x27d4eb2d)) & 0xFFFFFFFF
			h = ((h ^ 61) ^ (h >> 16)) & 0xFFFFFFFF
			h = (h + (h << 3)) & 0xFFFFFFFF
			h = h ^ (h >> 4)
			h = (h * 0x27d4eb2d) & 0xFFFFFFFF
			h = h ^ (h >> 15)
			var lx := (gi + float(h & 255) / 256.0) * sp
			var lz := (gj + float((h >> 8) & 255) / 256.0) * sp
			var u := (lx0 + lx) * inv
			var v := (lz0 + lz) * inv
			var si := int(u)
			var sj := int(v)
			if si < 0 or sj < 0 or si >= NS - 1 or sj >= NS - 1:
				continue
			var fu := u - si
			var fv := v - sj
			var q := sj * NS + si
			var p := lerpf(lerpf(pa[q], pa[q + 1], fu), lerpf(pa[q + NS], pa[q + NS + 1], fu), fv) * dens
			if float((h >> 16) & 255) / 256.0 >= p:
				continue
			# 游乐场的大平台：采样点上已经不放，但概率是 5 m 格子双线性插值的，平台边上几米会插进去（v2.14 CI：训练场平台上 7 个），这里按实际位置再挡一次
			if _pad.size.x > 0.0 and _pad.has_point(Vector2(_cx0 + lx, _cz0 + lz)):
				continue
			# 离中线也一样：发夹弯里两段路的距离场有折角，插值会把东西放进起放距离以内几米（v2.15 CI 47498317603：银岭草 12.2 m、
			# 碎石 9.6 m，起放 12.5 m，碎石离路面边不到 1 m）。到中线点的距离是 1-Lipschitz 的，d(x) ≥ d(角) − |x − 角|：
			# 四个角里最大的下界够了直接放，不够再按实际位置算一次（只有起放距离附近几米的候选点要算）
			var ax := fu * SAMP
			var az := fv * SAMP
			var bx := SAMP - ax
			var bz := SAMP - az
			var lb := maxf(maxf(_sd[q] - sqrt(ax * ax + az * az), _sd[q + 1] - sqrt(bx * bx + az * az)),
				maxf(_sd[q + NS] - sqrt(ax * ax + bz * bz), _sd[q + NS + 1] - sqrt(bx * bx + bz * bz)))
			if lb < rin and _road_d(_cx0 + lx, _cz0 + lz) < rin:
				continue
			var y := lerpf(lerpf(_sh[q], _sh[q + 1], fu), lerpf(_sh[q + NS], _sh[q + NS + 1], fu), fv)
			if is_nan(y) or cnt >= cap:
				continue
			y -= sink + 0.1 * minf(_sl[q], 1.5)    # 坡上多埋一点（插值和地形三角面有出入时不悬空）
			var vb := (k * NVAR + ((h >> 24) & 15)) * 9
			var o := r0 + cnt * stride
			_bb[o] = _vv[vb]
			_bb[o + 1] = _vv[vb + 1]
			_bb[o + 2] = _vv[vb + 2]
			_bb[o + 3] = _cx0 + lx - _bx0
			_bb[o + 4] = _vv[vb + 3]
			_bb[o + 5] = _vv[vb + 4]
			_bb[o + 6] = _vv[vb + 5]
			_bb[o + 7] = y
			_bb[o + 8] = _vv[vb + 6]
			_bb[o + 9] = _vv[vb + 7]
			_bb[o + 10] = _vv[vb + 8]
			_bb[o + 11] = _cz0 + lz - _bz0
			if stride == 16:
				var c: Color
				if k == 1:
					c = _pal_f[(h >> 28) & 3]
				else:
					c = _pal_p * (0.70 + 0.03 * float((h >> 28) & 15))
				_bb[o + 12] = c.r
				_bb[o + 13] = c.g
				_bb[o + 14] = c.b
				_bb[o + 15] = 1.0
			_lo = minf(_lo, y)
			_hi = maxf(_hi, y)
			cnt += 1
	_cnt[k] = cnt

# 一块生成完：三段缓冲交给各自的 MultiMesh（一次上传），设包围盒（不让引擎每次重算）
func _finish() -> void:
	var s := _cur
	_cur = null
	st_blocks += 1
	for k in 3:
		var mi := s.mmi[k]
		var mm := mi.multimesh
		var c: int = _cnt[k]
		if c > 0:
			var r0: int = _reg[k]
			mm.buffer = _bb.slice(r0, r0 + _cap[k] * int(STRIDE[k]))
			mm.custom_aabb = AABB(Vector3(-1.0, _lo - 0.5, -1.0), Vector3(BLOCK + 2.0, _hi - _lo + 2.0, BLOCK + 2.0))
		mm.visible_instance_count = c
		mi.position = Vector3(_bx0, 0.0, _bz0)
		mi.visible = c > 0
	_active[s.key] = s

# ---------------------------------------------------------------- 统计（测试）
func instance_count() -> PackedInt32Array:
	var r := PackedInt32Array([0, 0, 0])
	for key in _active:
		var s: Slot = _active[key]
		for k in 3:
			if s.mmi[k].visible:
				r[k] += s.mmi[k].multimesh.visible_instance_count
	return r

func active_blocks() -> int:
	return _active.size()

func slot_count() -> int:
	return _slots.size()

# 所有可见实例的世界坐标（测试查“离路太近 / 在水下”）；n 个最多
func sample_positions(kind: int, n: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	for key in _active:
		var s: Slot = _active[key]
		var mi := s.mmi[kind]
		if not mi.visible:
			continue
		var mm := mi.multimesh
		for i in mm.visible_instance_count:
			out.append(mi.position + mm.get_instance_transform(i).origin)
			if out.size() >= n:
				return out
	return out

# ---------------------------------------------------------------- 网格
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color, nrm: Vector3) -> void:
	for v in [a, b, c]:
		st.set_color(col)
		st.set_normal(nrm)
		st.add_vertex(v)

# 一小簇野花：4 根茎（细三角，绿色，不乘实例色），每根顶上 5 片花瓣（白色，乘实例色）围成一朵
static func _flower_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var stem := Color(0.16, 0.30, 0.08, 0.0)
	var petal := Color(1.0, 1.0, 1.0, 1.0)
	for i in 4:
		var a := rng.randf() * TAU
		var r := 0.05 + rng.randf() * 0.11
		var base := Vector3(cos(a) * r, 0.0, sin(a) * r)
		var top := base + Vector3(rng.randf_range(-0.04, 0.04), rng.randf_range(0.20, 0.40), rng.randf_range(-0.04, 0.04))
		var side := Vector3(-sin(a), 0.0, cos(a)) * 0.012
		_tri(st, base - side, base + side, top, stem, Vector3(cos(a), 0.3, sin(a)).normalized())
		var pr := rng.randf_range(0.035, 0.055)
		for k in 5:
			var a0 := TAU * k / 5.0 + a
			var a1 := a0 + TAU / 5.0 * 0.85
			_tri(st, top, top + Vector3(cos(a0) * pr, 0.012, sin(a0) * pr), top + Vector3(cos(a1) * pr, 0.012, sin(a1) * pr), petal, Vector3.UP)
	return st.commit()

# 碎石：压扁的不规则双锥（5 个腰点、上下各一个尖，10 个面），面法线；上面亮、下面暗（假的遮蔽），全部乘实例颜色
static func _pebble_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var top := Vector3(0.01, 0.075, -0.012)
	var bot := Vector3(0.0, -0.03, 0.0)
	var ring := [Vector3(0.13, 0.0, 0.0), Vector3(0.03, 0.012, 0.10), Vector3(-0.10, 0.006, 0.05), Vector3(-0.07, 0.0, -0.09), Vector3(0.07, 0.01, -0.10)]
	for i in 5:
		var a: Vector3 = ring[i]
		var b: Vector3 = ring[(i + 1) % 5]
		var n1 := (b - a).cross(top - a).normalized()
		if n1.y < 0.0:
			n1 = -n1
		_tri(st, a, b, top, Color(0.95, 0.95, 0.95, 1.0), n1)
		var n2 := (a - b).cross(bot - b).normalized()
		if n2.y > 0.0:
			n2 = -n2
		_tri(st, b, a, bot, Color(0.55, 0.55, 0.55, 1.0), n2)
	return st.commit()
