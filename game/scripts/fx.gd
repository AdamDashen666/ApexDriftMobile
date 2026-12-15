class_name Fx
extends Node3D
# 烟雾、水花与胎痕：烟和水花共用一个 MultiMesh（CPU 端环形缓冲，每帧整块写进渲染器一次），胎痕一个 MultiMesh，不产生节点。
# v2.15 R5b（规格15）：湿路水花 / 银岭越野雪粉 / 越野扬尘，参数同 UE 的 ApexDriftVFXComponent::EmitSurfaceSpray（厘米换成米）。
# 只影响画面；Gfx.real = false（v2.14 对照）时不喷、烟也不做贴脸淡出

const SMOKE_N := 180
const SKID_N := 1400
const STRIDE := 20      # 缓冲里每个实例的 float 数：变换 12 + 颜色 4 + 自定义 4

var car: Car
var smoke := MultiMesh.new()
var skid := MultiMesh.new()
var smat: ShaderMaterial
var s_pos := PackedVector3Array()
var s_vel := PackedVector3Array()
var s_age := PackedFloat32Array()
var s_life := PackedFloat32Array()
var s_size := PackedFloat32Array()
var s_end := PackedFloat32Array()     # 寿命结束时的大小（米）
var s_rot := PackedFloat32Array()
var s_cell := PackedFloat32Array()
var s_a := PackedFloat32Array()
var s_drag := PackedFloat32Array()    # 空气阻力（1/秒）
var s_grav := PackedFloat32Array()    # 竖直加速度（m/s²；烟往上飘是正的）
var s_col := PackedColorArray()       # 颜色（烟是白的，全交给 lit；水花 / 雪粉 / 尘土各有颜色）
var s_kind := PackedByteArray()       # 0 烟（淡出慢）1 水花类（淡入快、淡出更线性）
var _buf := PackedFloat32Array()
var s_head := 0
var _active_slots := 0
var emit_acc := 0.0
var k_head := 0
var last: Array[Vector3] = [Vector3.INF, Vector3.INF, Vector3.INF, Vector3.INF]
var amount := 1.0
var rng := RandomNumberGenerator.new()
var alive := 0
# 水花（main._light_fx 换天气 / 换画质时设）
var wet := 0.0          # 天气的视觉湿润度（GameData.weather 的 wet）
var map_kind := 0       # 0 土（富士、红叶、训练场）1 雪（银岭）2 沙（黑潮）3 城市灰（星汐湾）
var spray_k := 0.0      # 喷多少的倍数：0 不喷（Gfx.real = false）；手机按画质 0.5 / 0.75 / 1，Mac 1
var _spray_acc := PackedFloat32Array([0, 0, 0, 0])

func _ready() -> void:
	rng.seed = 3
	smoke.transform_format = MultiMesh.TRANSFORM_3D
	smoke.use_colors = true
	smoke.use_custom_data = true
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	smat = Mats.make("smoke", Mats.SMOKE, {"tex": Mats.tex("smoke.png")})
	q.material = smat
	smoke.mesh = q
	smoke.instance_count = SMOKE_N
	smoke.visible_instance_count = 0
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = smoke
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-6000, -300, -6000), Vector3(12000, 1500, 12000))
	mi.sorting_offset = 10.0
	add_child(mi)
	# Packed 数组是值类型：放进数组循环 resize 改的是副本，只能一个个写
	s_age.resize(SMOKE_N)
	s_life.resize(SMOKE_N)
	s_size.resize(SMOKE_N)
	s_end.resize(SMOKE_N)
	s_rot.resize(SMOKE_N)
	s_cell.resize(SMOKE_N)
	s_a.resize(SMOKE_N)
	s_drag.resize(SMOKE_N)
	s_grav.resize(SMOKE_N)
	s_pos.resize(SMOKE_N)
	s_vel.resize(SMOKE_N)
	s_col.resize(SMOKE_N)
	s_kind.resize(SMOKE_N)
	for i in SMOKE_N:
		s_age[i] = 99.0
		s_life[i] = 1.0
	# 变换全是单位阵加位置：基向量那 9 个数先填好，每帧只写位置、颜色、自定义
	_buf.resize(SMOKE_N * STRIDE)
	_buf.fill(0.0)
	for i in SMOKE_N:
		_buf[i * STRIDE] = 1.0
		_buf[i * STRIDE + 5] = 1.0
		_buf[i * STRIDE + 10] = 1.0
	skid.transform_format = MultiMesh.TRANSFORM_3D
	skid.use_colors = true
	var pm := PlaneMesh.new()
	pm.size = Vector2(1, 1)
	pm.material = Mats.make("skid", Mats.SKID)
	skid.mesh = pm
	skid.instance_count = SKID_N
	for i in SKID_N:
		skid.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(0.0001, 0.0001, 0.0001)), Vector3(0, -500, 0)))
		skid.set_instance_color(i, Color(0, 0, 0, 0))
	var mk := MultiMeshInstance3D.new()
	mk.multimesh = skid
	mk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mk.custom_aabb = AABB(Vector3(-6000, -300, -6000), Vector3(12000, 1500, 12000))
	mk.sorting_offset = -5.0
	add_child(mk)

func clear_smoke() -> void:
	_active_slots = 0
	s_head = 0
	alive = 0
	emit_acc = 0.0
	smoke.visible_instance_count = 0
	for i in SMOKE_N:
		s_age[i] = 99.0

func clear() -> void:
	clear_smoke()
	for i in SKID_N:
		skid.set_instance_color(i, Color(0, 0, 0, 0))
	for i in 4:
		last[i] = Vector3.INF
		_spray_acc[i] = 0.0

func preview_smoke() -> void:
	var xf := car.visual_xf()
	for i in [2, 3]:
		var pos := xf * (car._wl[i] + Vector3(-0.15, 0.12, 0))
		for j in 5:
			var v := -xf.basis.x * (1.1 + 0.42 * j) + Vector3.UP * rng.randf_range(0.5, 1.25)
			puff(pos, v, 0.76, 1.6, 0.6, Car.KIT_COLORS[car.kit >> 8])

func puff(pos: Vector3, vel: Vector3, size: float, life: float, a: float, color := Color.WHITE) -> void:
	_emit(pos, vel, size, size * 4.4, life, a, 1.6, 0.35, color, 0)

func _emit(pos: Vector3, vel: Vector3, size: float, end: float, life: float, a: float, drag: float, grav: float, col: Color, kind: int) -> void:
	var i := s_head
	s_head = (s_head + 1) % SMOKE_N
	_active_slots = mini(_active_slots + 1, SMOKE_N)
	s_pos[i] = pos
	s_vel[i] = vel
	s_age[i] = 0.0
	s_life[i] = life
	s_size[i] = size
	s_end[i] = end
	s_rot[i] = rng.randf() * TAU
	s_cell[i] = rng.randi() % 16
	s_a[i] = a
	s_drag[i] = drag
	s_grav[i] = grav
	s_col[i] = col
	s_kind[i] = kind

func set_light(c: Color) -> void:
	smat.set_shader_parameter("lit", c)

# v2.15：Gfx.real 开着时烟和水花贴近镜头淡出（跟车机位常常钻进自己的烟 / 水花里：满屏半透明大片在手机上最费填充率）
func set_real(on: bool) -> void:
	smat.set_shader_parameter("near_k", 1.0 if on else 0.0)

func _process(dt: float) -> void:
	if car == null:
		return
	var vel := car.visual_vel()
	var xf := car.visual_xf()
	# ---- 生成烟
	if car.skid > 0.12 and car.grounded >= 2 and amount > 0.0:
		emit_acc += minf(dt, 0.1) * (16.0 + 44.0 * car.skid) * amount
		while emit_acc >= 1.0:
			emit_acc -= 1.0
			var side := 1.0 if rng.randf() < 0.5 else -1.0
			var wl: Vector3 = car._wl[3] if side > 0.0 else car._wl[2]
			var pos := xf * (wl + Vector3(-0.15, 0.12, 0)) + Vector3(rng.randf_range(-0.2, 0.2), 0, rng.randf_range(-0.2, 0.2))
			var v := vel * rng.randf_range(0.10, 0.30) + xf.basis.z * side * rng.randf_range(0.2, 1.4) + Vector3(0, rng.randf_range(0.4, 1.1), 0)
			puff(pos, v, rng.randf_range(0.8, 1.3), rng.randf_range(0.8, 1.6), 0.16 + 0.34 * car.skid, Car.KIT_COLORS[car.kit >> 8])
	else:
		emit_acc = 0.0
	# ---- 水花 / 雪粉 / 扬尘
	if spray_k > 0.0 and car.grounded > 0 and amount > 0.0:
		_spray(dt, vel, xf)
	# ---- 更新烟和水花，活着的挤到缓冲前面，整块交给渲染器
	var n := 0
	# 从最早可能存活的位置开始；清空后和直道上不遍历整池。
	var start := (s_head - _active_slots + SMOKE_N) % SMOKE_N
	for offset in _active_slots:
		var i := (start + offset) % SMOKE_N
		var ag := s_age[i] + dt
		if ag >= s_life[i]:
			if n == 0:
				_active_slots -= 1
			s_age[i] = 99.0
			continue
		s_age[i] = ag
		var u := ag / s_life[i]
		var v := s_vel[i] * exp(-s_drag[i] * dt)
		v.y += s_grav[i] * dt
		s_vel[i] = v
		var p := s_pos[i] + v * dt
		s_pos[i] = p
		var sz := lerpf(s_size[i], s_end[i], sqrt(u))
		var a: float
		if s_kind[i] == 0:
			a = s_a[i] * minf(1.0, u * 9.0) * (1.0 - u) * (1.0 - u)
		else:
			a = s_a[i] * minf(1.0, u * 16.0) * pow(1.0 - u, 1.2)
		var o := n * STRIDE
		_buf[o + 3] = p.x
		_buf[o + 7] = p.y
		_buf[o + 11] = p.z
		var c := s_col[i]
		_buf[o + 12] = c.r
		_buf[o + 13] = c.g
		_buf[o + 14] = c.b
		_buf[o + 15] = 1.0
		_buf[o + 16] = s_cell[i] + 0.01
		_buf[o + 17] = a
		_buf[o + 18] = s_rot[i] + u * 0.6
		_buf[o + 19] = sz
		n += 1
	alive = n
	if n > 0:
		RenderingServer.multimesh_set_buffer(smoke.get_rid(), _buf)
	smoke.visible_instance_count = n
	# ---- 胎痕
	var on := car.skid > 0.10 and car.grounded >= 2
	for w in 4:
		if not on or (w < 2 and car.skid < 0.45):
			last[w] = Vector3.INF
			continue
		var p2 := xf * Vector3(car._wl[w].x, 0.0, car._wl[w].z)
		var up := xf.basis.y
		p2 += up * 0.022
		if last[w] == Vector3.INF:
			last[w] = p2
			continue
		var d: Vector3 = p2 - last[w]
		var l := d.length()
		if l < 0.45:
			continue
		if l > 6.0:
			last[w] = p2
			continue
		var dirn := d / l
		var right := dirn.cross(up).normalized()
		var wd := 0.24 if w < 2 else 0.30
		var b := Basis(right * wd, up, dirn * -(l + 0.06))
		skid.set_instance_transform(k_head, Transform3D(b, (p2 + last[w]) * 0.5))
		skid.set_instance_color(k_head, Color(1, 1, 1, clampf(0.18 + 0.5 * car.skid, 0.0, 0.62)))
		k_head = (k_head + 1) % SKID_N
		last[w] = p2

# 每个着地的车轮：越野地面上车速 > 15 km/h 扬尘（银岭是雪粉；下过雨的土不起灰），湿路（wet > 0.35）车速 > 30 km/h 甩水花；后轮喷得多。
# 隧道 / 海底隧道（检查点数据的干区）里路是干的，不甩水花
func _spray(dt: float, vel: Vector3, xf: Transform3D) -> void:
	var kmh := absf(car.kmh)
	if kmh < 15.0:
		for w in 4:
			_spray_acc[w] = 0.0
		return
	var fwd := Vector3(xf.basis.x.x, 0.0, xf.basis.x.z)
	fwd = fwd.normalized() if fwd.length_squared() > 1e-6 else Vector3.RIGHT
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var dry: bool = wet > 0.35 and car.track != null and car.track.cp != null and car.track.cp.in_dry(xf.origin)
	for w in 4:
		if car.wheel_on[w] == 0:
			_spray_acc[w] = 0.0
			continue
		var off := car._wheel_road[w] == 0
		var rear := w >= 2
		var kind := 0
		var rate := 0.0
		if off:
			kind = 2 if map_kind == 1 else 3
			var s := clampf((kmh - 15.0) / 110.0, 0.0, 1.0)
			rate = (16.0 if kind == 2 else 12.0) * s * (1.0 if rear else 0.45)
			if kind == 3:
				rate *= clampf(1.0 - wet * 1.6, 0.0, 1.0)
		elif wet > 0.35 and kmh > 30.0 and not dry:
			kind = 1
			rate = 26.0 * clampf((kmh - 30.0) / 120.0, 0.0, 1.0) * clampf((wet - 0.35) / 0.4, 0.0, 1.0) * (1.0 if rear else 0.45)
		if kind == 0 or rate <= 0.01:
			_spray_acc[w] = 0.0
			continue
		_spray_acc[w] += rate * spray_k * amount * minf(dt, 0.1)
		var wl: Vector3 = car._wl[w]
		var cp := xf * Vector3(wl.x, 0.0, wl.z)
		var out := right * (1.0 if wl.z > 0.0 else -1.0)
		while _spray_acc[w] >= 1.0:
			_spray_acc[w] -= 1.0
			if kind == 1:
				# 轮胎后面甩起的水雾：跟着车走一段，很快被空气拖住、落下、散开
				var p := cp - fwd * rng.randf_range(0.20, 0.45) + out * rng.randf_range(-0.08, 0.14) + Vector3(0, rng.randf_range(0.08, 0.22), 0)
				var v := vel * rng.randf_range(0.45, 0.65) - fwd * rng.randf_range(2.0, 5.0) + out * rng.randf_range(0.3, 1.4) + Vector3(0, rng.randf_range(1.2, 2.6), 0)
				var c := Color(0.86, 0.88, 0.92) if map_kind == 1 else Color(0.75, 0.77, 0.80)
				_emit(p, v, rng.randf_range(0.30, 0.50), rng.randf_range(1.8, 3.0), rng.randf_range(0.45, 0.8), rng.randf_range(0.18, 0.35), 2.6, -3.0, c, 1)
			elif kind == 2:
				# 雪粉：亮、飘得久、落得慢
				var p := cp - fwd * rng.randf_range(0.10, 0.35) + out * rng.randf_range(-0.10, 0.10) + Vector3(0, rng.randf_range(0.05, 0.18), 0)
				var v := vel * rng.randf_range(0.35, 0.55) - fwd * rng.randf_range(1.0, 3.0) + out * rng.randf_range(0.4, 1.6) + Vector3(0, rng.randf_range(1.5, 3.0), 0)
				_emit(p, v, rng.randf_range(0.35, 0.50), rng.randf_range(2.2, 3.0), rng.randf_range(0.9, 1.4), 0.45, 2.2, -1.5, Color(0.95, 0.96, 1.0), 1)
			else:
				# 扬尘：慢慢胀大、往上飘一点、留在路边
				var p := cp - fwd * rng.randf_range(0.10, 0.35) + Vector3(0, rng.randf_range(0.08, 0.25), 0)
				var v := vel * rng.randf_range(0.25, 0.45) + out * rng.randf_range(0.2, 0.9) + Vector3(0, rng.randf_range(0.4, 1.1), 0)
				var c := Color(0.78, 0.70, 0.56) if map_kind == 2 else (Color(0.55, 0.54, 0.52) if map_kind == 3 else Color(0.62, 0.53, 0.40))
				_emit(p, v, rng.randf_range(0.45, 0.60), rng.randf_range(3.0, 4.0), rng.randf_range(1.2, 2.0), 0.30, 1.6, 0.2, c, 1)

func burst(pos: Vector3, strength: float) -> void:
	var c := clampi(int(strength * 1.5), 2, 10)
	for i in c:
		puff(pos + Vector3(rng.randf_range(-0.4, 0.4), 0.2, rng.randf_range(-0.4, 0.4)), Vector3(rng.randf_range(-1, 1), rng.randf_range(0.5, 1.5), rng.randf_range(-1, 1)), 0.5, 0.7, 0.35)
