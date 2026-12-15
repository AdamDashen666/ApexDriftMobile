class_name RealFx
extends Node3D
# 规格15 写实化（v2.15）在手机 / Mac 上的部分，World 的子节点（换图时跟着释放）：
#   R1b 云影：全局着色器参数（Mats.CLOUD；地形、路、路肩、草、树、道具、远山都读），这里按天气设强度 / 云量 / 尺度，每帧推风吹的偏移；
#   R2  雨丝：星汐湾雨夜。一个网格、一次绘制，位置全在顶点着色器里算（绕镜头的盒子里循环，按“雨速 − 镜头速度”拉长），进隧道（干区）淡出；
#   R1d 暗角（Mac 再加胶片颗粒）：HUD 下面一层乘法叠加（瓦片 GPU 上混合在片上做，几乎不费带宽）；
#   R7  楼窗室内：Mats.FACADE 的 interior 开关。
# 只影响画面。World.set_weather / set_quality 调 apply()。Gfx.real = false（v2.14 的画面，A/B 截图）时 Gfx.real_look 全是 0，这里全关。
# 云影和室内只在均衡档以上开（流畅档的手机本来就弱；UE 的极速档也不开）

const RAIN_N := [900, 1600, 2400, 3200]      # 雨丝条数（按画质档；Mac 再多一些，见 _rain_count）
const RAIN_BOX := Vector3(24.0, 12.0, 24.0)

var world: World
var rl: Dictionary = {}
var _cloud_on := false
var _cloud_o := Vector2.ZERO
var _cloud_v := Vector2.ZERO     # 云影偏移速度（贴图 UV / 秒）
var rain: MeshInstance3D
var _rain_mat: ShaderMaterial
var _rain_n := 0
var _rain_k := 0.0               # 现在的雨量（0–1，进隧道淡出）
var _rain_want := 0.0
var _rain_t := 0.0
var _cam_prev := Vector3.INF
var _cam_vel := Vector3.ZERO
var _vig: CanvasLayer
var _vig_mat: ShaderMaterial
var _aspect := 0.0
var _sunset := Vector3.ZERO

static var _rain_meshes: Dictionary = {}    # 条数 -> ArrayMesh（整个进程共用）

func apply(w: World) -> void:
	world = w
	Mats.ensure_globals()
	rl = Gfx.real_look(w.map_id, w.weather_i, w.wx)
	var q := w.quality
	var cloud := float(rl["cloud"]) if q >= 1 else 0.0
	_cloud_on = cloud > 0.0
	var sc := maxf(float(rl["scale"]), 50.0)
	var wv: Vector2 = rl["wind"]
	_cloud_v = wv / sc
	RenderingServer.global_shader_parameter_set(&"cloud_a", Vector4(cloud, float(rl["cover"]), 0.10, 1.0 / sc))
	RenderingServer.global_shader_parameter_set(&"cloud_o", _cloud_o)
	w._mat_param(&"interior", 1.0 if Gfx.real and q >= 1 else 0.0)
	_rain_setup(float(rl["rain"]), rl["rain_wind"], q)
	_vig_setup(float(rl["vig"]), float(rl["grain"]) if Desk.active else 0.0)

func _exit_tree() -> void:
	# 下一张图的天气设好之前不留上一张图的云影
	if _cloud_on:
		RenderingServer.global_shader_parameter_set(&"cloud_a", Vector4.ZERO)

func _process(dt: float) -> void:
	if _cloud_on:
		# 两层噪声的周期 1 和 31/100（细节层还多走 0.6 倍）：偏移按 31 取模两层都无缝
		_cloud_o = Vector2(fposmod(_cloud_o.x + _cloud_v.x * dt, 31.0), fposmod(_cloud_o.y + _cloud_v.y * dt, 31.0))
		RenderingServer.global_shader_parameter_set(&"cloud_o", _cloud_o)
	if rain != null and rain.visible:
		_rain_follow(dt)
	if _vig != null and _vig.visible:
		var sz := get_viewport().get_visible_rect().size
		var a := sz.x / maxf(sz.y, 1.0)
		if absf(a - _aspect) > 0.001:
			_aspect = a
			_vig_mat.set_shader_parameter(&"aspect", a)
		var spot := _sun_position(sz)
		if not spot.is_equal_approx(_sunset):
			_sunset = spot
			_vig_mat.set_shader_parameter(&"sunset", spot)

# 将平行光源投到现有暗角层。只算日落朝阳的机位，雾、黑夜和隧道里淡出。
func _sun_position(size: Vector2) -> Vector3:
	var warm := float(world.wx.warm) * world.cx_light * (1.0 - world.cx_fog_k)
	if warm <= 0.0 or world.quality == 0 or world.lod_k < 1.0 or world.cheap or not Gfx.real:
		return Vector3.ZERO
	var cam := get_viewport().get_camera_3d()
	if cam == null or size.y <= 0.0:
		return Vector3.ZERO
	var dir := world.sun.global_basis.z
	var facing := -cam.global_basis.z.dot(dir)
	if facing < 0.3 or (world.track.cp != null and world.track.cp.in_dry(cam.global_position)):
		return Vector3.ZERO
	var center := (cam.unproject_position(cam.global_position + dir * 100.0) - 0.5 * size) / size.y
	# 天空贴图在联机天气过渡的中点切换。强度只跟随插值过的 warm。
	var power := 0.52 if world.map_id == "KuroshioCircuit" or world.map_id == "AkaneWind" else 0.22
	if world.map_id == "MomijiTouge":
		power = 0.062
	var fade := 1.0 - smoothstep(0.78, 1.40, absf(center.y))
	return Vector3(center.x, center.y, power * warm * fade * smoothstep(0.3, 0.86, facing))

# ------------------------------------------------------------------ R2 雨丝
func _rain_count(q: int) -> int:
	var n: int = RAIN_N[clampi(q, 0, 3)]
	if Desk.active:
		n = int(n * 1.25)
	return n

func blend_rain(a: Dictionary, b: Dictionary, t: float) -> void:
	_rain_setup(lerpf(a.rain, b.rain, t), a.rain_wind.lerp(b.rain_wind, t), world.quality)

func _rain_setup(amount: float, wind: Vector2, q: int) -> void:
	_rain_want = clampf(amount, 0.0, 1.0)
	if _rain_want <= 0.0:
		if rain != null:
			rain.visible = false
		_rain_k = 0.0
		return
	var n := _rain_count(q)
	if rain == null:
		_rain_mat = Mats.make("real_rain", Mats.RAIN)
		rain = MeshInstance3D.new()
		rain.name = "Rain"
		rain.material_override = _rain_mat
		rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		rain.top_level = true
		# 节点每帧放在镜头上；顶点在着色器里绕镜头折返、按相对速度拉长，最多伸出盒子 2.6 m
		rain.custom_aabb = AABB(-RAIN_BOX * 0.5 - Vector3.ONE * 3.0, RAIN_BOX + Vector3.ONE * 6.0)
		add_child(rain)
		_rain_k = _rain_want
	if n != _rain_n:
		_rain_n = n
		rain.mesh = _rain_mesh(n)
	rain.visible = true
	_rain_mat.set_shader_parameter(&"vel", Vector3(wind.x, -9.0, wind.y))
	_cam_prev = Vector3.INF

func _rain_follow(dt: float) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var cp := cam.global_position
	if _cam_prev.is_finite() and dt > 0.0 and cp.distance_to(_cam_prev) < 30.0:
		_cam_vel = _cam_vel.lerp((cp - _cam_prev) / dt, 1.0 - exp(-dt / 0.08))
	elif dt > 0.0:
		_cam_vel = Vector3.ZERO
	_cam_prev = cp
	rain.global_position = cp
	var dry: bool = world != null and world.track.cp != null and world.track.cp.in_dry(cp)
	_rain_k = move_toward(_rain_k, 0.0 if dry else _rain_want, dt * 2.5)
	_rain_t = fmod(_rain_t + dt, 600.0)    # 别让“雨速 × 时间”越积越大丢精度（每 10 分钟雨丝整体换一次位置，雨里看不出来）
	_rain_mat.set_shader_parameter(&"t0", _rain_t)
	_rain_mat.set_shader_parameter(&"cam_vel", _cam_vel)
	_rain_mat.set_shader_parameter(&"amount", _rain_k)

# 每条雨丝 4 个顶点：同一个锚点（盒子里的米）、UV 四个角；颜色 r 亮度随机、g 速度随机、b 出现门槛（amount 以下的画）
static func _rain_mesh(n: int) -> ArrayMesh:
	if _rain_meshes.has(n):
		return _rain_meshes[n]
	var rng := RandomNumberGenerator.new()
	rng.seed = 9157
	var v := PackedVector3Array()
	var uv := PackedVector2Array()
	var col := PackedColorArray()
	var idx := PackedInt32Array()
	v.resize(n * 4)
	uv.resize(n * 4)
	col.resize(n * 4)
	idx.resize(n * 6)
	var corners := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
	for i in n:
		var a := Vector3((rng.randf() - 0.5) * RAIN_BOX.x, (rng.randf() - 0.5) * RAIN_BOX.y, (rng.randf() - 0.5) * RAIN_BOX.z)
		var c := Color(rng.randf(), rng.randf(), rng.randf(), 1.0)
		for k in 4:
			v[i * 4 + k] = a
			uv[i * 4 + k] = corners[k]
			col[i * 4 + k] = c
		var b := i * 4
		idx[i * 6 + 0] = b
		idx[i * 6 + 1] = b + 1
		idx[i * 6 + 2] = b + 2
		idx[i * 6 + 3] = b
		idx[i * 6 + 4] = b + 2
		idx[i * 6 + 5] = b + 3
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_rain_meshes[n] = m
	return m

# ------------------------------------------------------------------ R1d 暗角
func _vig_setup(k: float, grain: float) -> void:
	if k <= 0.0:
		if _vig != null:
			_vig.visible = false
		return
	if _vig == null:
		_vig = CanvasLayer.new()
		_vig.name = "Vignette"
		_vig.layer = -2               # HUD（layer 1）和随机效果 / 道具的盖层（-1）下面
		var r := ColorRect.new()
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		r.set_anchors_preset(Control.PRESET_FULL_RECT)
		_vig_mat = Mats.make("real_vignette", Mats.VIGNETTE)
		r.material = _vig_mat
		_vig.add_child(r)
		add_child(_vig)
		_aspect = 0.0
	_vig.visible = true
	_vig_mat.set_shader_parameter(&"k", k)
	_vig_mat.set_shader_parameter(&"grain", grain)
