class_name Cam
extends Camera3D
# 动态追车 / 近追车 / 引擎盖 / 保险杠（UE EApexCameraMode 的 4 个机位）/ 按住后视 / 菜单环绕 / 自动运镜（UE UpdateDirector 的 5 个机位）

var car: Car
var spectator: Puppet
var watch_mode := 0
var mode := 0                # 0 动态追车 1 近追车 2 引擎盖 3 保险杠
var orbit := false
var orbit_yaw := 2.5
var orbit_h := 1.25          # 菜单环绕的镜头高度（拖动可调）
var tuning_window := Rect2() # 相对整个视口的预览区域
var _menu_angle := Vector2.ZERO
var director := false
var look_back := false       # 按住“向后看”（键盘 B / 手柄右摇杆按下 / 触屏长按视角键）
var fov_off := 0.0           # 设置“视野”：相对默认的水平视野（度）。手机横屏默认水平视野已经很宽，只做相对调整（important.md 第 31 条）
const MODES := 4
var _yaw := 0.0
var _init_done := false
var _fov := 62.0
var _pos := Vector3.ZERO
var _look := Vector3.ZERO
var _dir_t := 0.0
var _shot := 0
var _shake := 0.0
var _y := 0.0
var _base_fov := 62.0
var _ls := 1.0               # 追车镜头距离 / 高度的倍数：随机效果“巨无霸”把车模放大时跟着拉远（max(look_scale, 1)，平滑过渡）
var item_fov_add := 0.0      # 道具“超级氮气”加的水平视野（度，ItemFx 平滑设）；按画面宽高比换成竖直的加到追车 / 引擎盖镜头上
var world: Node = null       # 当前地图（main 载图时设）：有 terrain_height(x, z) 就把机位抬到地形以上
const GROUND_CLEAR := 0.6    # 机位离地形至少这么高（米）

# 追车 / 后视 / 运镜 / 菜单环绕的机位不钻进山体（例：游乐场 45° 坡上车头朝下坡，追车机位在坡上）。
# 地形高度接口 world.terrain_height(x, z)（地形范围外返回 NAN）是 assets-godot 加的，合并前没有就不处理。
# 车自己在地形下面（隧道里、桥下）时不抬：那里查到的是山顶 / 地面的高度，不是镜头该在的地方
func _above_ground(p: Vector3) -> Vector3:
	if car == null or world == null or not is_instance_valid(world) or not world.has_method("terrain_height"):
		return p
	var cp := spectator.global_position if is_instance_valid(spectator) else car.global_position
	var tc := float(world.call("terrain_height", cp.x, cp.z))
	if not is_finite(tc) or cp.y < tc - 1.5:
		return p
	var th := float(world.call("terrain_height", p.x, p.z))
	if is_finite(th) and p.y < th + GROUND_CLEAR:
		p.y = th + GROUND_CLEAR
	return p

# 车比普通车高出多少米：max(车高 − 1.25, 0)（同 UE 的 Geo.Height − 125 cm；目前只有 OGRE 明显大于 0）
func _tall() -> float:
	var info := spectator.info if is_instance_valid(spectator) else car.info
	return maxf(float(info.get("height", 1.1)) - 1.25, 0.0)

func snap() -> void:
	_init_done = false
	_cine_reset = true

# 视角键（同 UE CycleCameraMode）：自动漂移开着运镜时先退出运镜，停在当前追车视角；否则下一个机位
func cycle() -> void:
	if director and car != null and car.auto != null:
		director = false
		_set_cine(0, 0.0)
		snap()
		return
	mode = (mode + 1) % MODES
	snap()

# 菜单里拖动环视（手机：中间空白处单指拖；Mac：鼠标拖）
func orbit_drag(d: Vector2) -> void:
	orbit_yaw += d.x * 0.008
	orbit_h = clampf(orbit_h + d.y * 0.012, 0.35, 3.4)

func tuning_view(part := -1) -> void:
	if part == -1:
		_menu_angle = Vector2(orbit_yaw, orbit_h)
	var forward := car.visual_xf().basis.x
	orbit_yaw = atan2(forward.z, forward.x) + (1.72 if part in [0, 2] else 2.39)
	orbit_h = 0.62 if part in [0, 2] else 1.32

func end_tuning() -> void:
	tuning_window = Rect2()
	orbit_yaw = _menu_angle.x
	orbit_h = _menu_angle.y
	set_perspective(46.0, near, far)

func kick(s: float) -> void:
	_shake = minf(1.0, _shake + s)

func _process(dt: float) -> void:
	if car == null:
		return
	var watching := is_instance_valid(spectator)
	var xf := spectator.global_transform if watching else car.visual_xf()
	var vel := spectator.vel if watching else car.visual_vel()
	var pos := xf.origin
	if orbit and not watching:
		if not tuning_window.has_area():
			orbit_yaw += dt * 0.16
		# 高车（OGRE）环绕半径和看的高度跟着加（同 UE 展厅弹簧臂：臂长 +1.2 ×、支点 +0.3 × 高出的米数）
		var r := 6.4 + 1.2 * _tall()
		var c := pos + Vector3(0, 0.62 + 0.3 * _tall(), 0)
		global_position = _above_ground(c + Vector3(cos(orbit_yaw) * r, orbit_h, sin(orbit_yaw) * r))
		var target := c + Vector3(0, 0.15, 0)
		if tuning_window.has_area():
			target.y = pos.y + float(car.info.height) * 0.44
		look_at(target, Vector3.UP)
		h_offset = 0.0
		if tuning_window.has_area():
			# 用非对称视锥把同一辆车投到预览窗，横屏手机和平板共用取景。
			var aspect := Chaos.view_aspect(self)
			var span := maxf(float(car.info.length) * 1.32, 5.9)
			var projected_height := float(car.info.height) + absf(global_basis.z.y) * float(car.info.length) + 0.6
			var height := maxf(span / (aspect * tuning_window.size.x), projected_height / tuning_window.size.y)
			var plane := height * near / global_position.distance_to(target)
			var shift := (Vector2(0.5, 0.5) - tuning_window.get_center()) * Vector2(aspect, -1.0)
			set_frustum(plane, shift * plane, near, far)
		else:
			fov = 46.0
		_init_done = false
		return
	h_offset = 0.0
	var f := xf.basis.x
	var hy := atan2(f.z, f.x)
	var sp := Vector2(vel.x, vel.z).length()
	var vy := atan2(vel.z, vel.x) if sp > 3.0 else hy
	# 镜头朝向：以行进方向为主，混一点车头；漂移时能看到车侧
	var rev := f.dot(vel) < -1.5 and absf(wrapf(vy - hy, -PI, PI)) > 2.6 and not watching and car.reverse
	var tgt := hy
	if not rev:
		var d := wrapf(hy - vy, -PI, PI)
		var k := clampf(sp / 9.0, 0.0, 1.0)
		var mixv := 0.30
		if absf(d) > 1.2:
			mixv = 0.0
		tgt = lerp_angle(hy, vy + d * mixv, k)
	var ls_want := 1.0 if watching else maxf(car.look_scale, 1.0)
	if not _init_done:
		_init_done = true
		_yaw = tgt
		_fov = _base_fov
		_y = pos.y
		_ls = ls_want
	_yaw = lerp_angle(_yaw, tgt, 1.0 - exp(-(6.5 + sp * 0.05) * dt))
	_y = lerpf(_y, pos.y, 1.0 - exp(-14.0 * dt))
	_ls = lerpf(_ls, ls_want, 1.0 - exp(-4.0 * dt))
	var spd := clampf(sp / 75.0, 0.0, 1.0)
	var back := Vector3(-cos(_yaw), 0, -sin(_yaw))
	var dist := 5.1 + 1.0 * spd
	var height := 1.72 + 0.20 * spd
	var look_h := 0.95
	if mode == 1 and not watching:
		# 近追车（UE CloseChase：臂长 440 cm，比动态追车近约 1.2 米、低一点）
		dist = 3.9 + 0.8 * spd
		height = 1.48 + 0.14 * spd
		look_h = 0.85
	# 高车（OGRE 2.443 m，FALCO 1.62 m 只多一点）按 car.info 的 height 抬高、拉远，标准是能看到前方 20 m 的路面露出车顶皮划艇的上沿
	# （notes_v214_cars.md 的建议值；UE 按 Geo.Height 抬，OGRE 的镜头约 3.4 m 高：这里动态追车 1.78 + 1.4 × 1.19 ≈ 3.45 m）。
	# 原来按 UE 弹簧臂换算的高度 +0.64 × 在 uishots 里车顶货物顶到地平线、近追车时机位比车顶还低
	var tall := _tall()
	dist += 0.6 * tall
	height += 1.4 * tall
	look_h += 0.4 * tall
	# 巨无霸（车模约 11 × 2.7 米）：镜头距离、高度、看的高度一起放大，不然会被车挡住或钻进车里；效果结束 _ls 平滑回到 1
	dist *= _ls
	height *= _ls
	look_h *= _ls
	var base := Vector3(pos.x, _y, pos.z)
	if watching and watch_mode == 1:
		var hd: Array = spectator.info["hood"]
		var mount := Vector3(float(hd[0]) - 0.9, float(hd[1]) + 0.12, 0.0)
		global_transform = Transform3D(xf.basis * Basis(Vector3.UP, -PI * 0.5), xf * mount)
		fov = _with_add(lerpf(66.0, 82.0, spd))
		return
	if watching and watch_mode == 2:
		var angle := _yaw + Time.get_ticks_msec() * 0.00043
		global_position = _above_ground(base - Vector3(cos(angle), 0, sin(angle)) * 10.5 + Vector3.UP * 4.45)
		look_at(base + Vector3.UP * 0.95, Vector3.UP)
		fov = 42.0
		return
	if not watching and look_back and not (director and car.auto != null):
		# 按住后视：不管哪个机位，镜头放到车前面朝后看（UE 是追车臂转 180°）
		var fwd := Vector3(cos(hy), 0, sin(hy))
		global_position = _above_ground(base + fwd * (dist * 0.92) + Vector3(0, height * 0.9, 0))
		look_at(base + Vector3(0, look_h, 0) - fwd * 3.0, Vector3.UP)
		fov = _with_add(_base_fov + 6.0)
		_init_done = false
		return
	if not watching and (mode == 2 or mode == 3) and car.auto == null:
		# 引擎盖 / 保险杠视角：车模缩放（巨无霸 / 迷你车）时机位跟着车模走，不钻进放大的车身里
		var cp: Vector3
		if mode == 2:
			var hd: Array = car.info["hood"]
			cp = Vector3(float(hd[0]) - 0.9, float(hd[1]) + 0.12, 0.0) * car.look_scale
		else:
			cp = Vector3(float(car.info.get("length", 4.5)) * 0.5 - 0.12, 0.46, 0.0) * car.look_scale
		global_transform = Transform3D(xf.basis * Basis(Vector3.UP, -PI * 0.5), xf * cp)
		fov = _with_add(lerpf(66.0, 82.0, spd) if mode == 2 else lerpf(70.0, 86.0, spd))
		return
	if not watching and director and car.auto != null:
		if _director(dt, base, vel, sp):
			return
	elif _cine != 0 or _cine_t != 0.0:
		# 运镜关了 / 自动漂移结束：回到“追车至少看 3 秒”的初始状态（同 UE UpdateDirector 关掉时）
		_cine = 0
		_cine_t = 0.0
		_cine_dur = 3.0
		_cine_seq = 0
	var want := base + back * dist + Vector3(0, height, 0)
	var look := base + Vector3(0, look_h, 0) - back * (2.2 + 2.5 * spd)
	_shake = maxf(0.0, _shake - dt * 2.5)
	if _shake > 0.0:
		var t := Time.get_ticks_msec() * 0.001
		want += Vector3(sin(t * 47.0), sin(t * 61.0), sin(t * 53.0)) * 0.06 * _shake
	global_position = _above_ground(want)
	look_at(look, Vector3.UP)
	_fov = lerpf(_fov, _base_fov + 20.0 * spd, 1.0 - exp(-4.0 * dt))
	fov = _with_add(_fov)

# 竖直 fov 加上道具的水平视野增量和设置里的视野偏移（UE 的视野角是水平的，见 important.md）
func _with_add(v: float) -> float:
	var add := maxf(item_fov_add, 0.0) + fov_off
	if absf(add) < 0.01:
		return v
	var asp := Chaos.view_aspect(self)
	return Chaos.v_fov(Chaos.h_fov(v, asp) + add, asp)

# ---- 自动漂移的运镜（同 UE UpdateDirector）：以追车为主（至少看 3 秒），马上要 360 或正在漂移时切到
# 1 前方低机位（车冲着镜头滑过来）、2 弯外侧贴地平移、3 航拍、4 贴地后方、5 环绕；到时间且不在 360 中回追车。返回 false = 这一帧用追车
var _cine := 0
var _cine_t := 0.0
var _cine_dur := 3.0
var _cine_seq := 0
var _cine_side := 1.0
var _cine_ang := 0.0
var _cine_y := 0.0
var _cine_reset := true
var _cine_hint := -1
var _cine_rq := PhysicsRayQueryParameters3D.new()
const SPIN_SHOTS := [3, 1, 5, 4]
const SLIDE_SHOTS := [2, 1, 5, 4, 3]

func _set_cine(shot: int, dur: float) -> void:
	_cine_t = 0.0
	_cine_dur = dur
	if shot == _cine:
		return
	_cine = shot
	_cine_reset = true
	_cine_ang = 0.0
	var k := 0.0
	if car != null and car.track != null:
		car.track.query(car.global_position, _cine_hint)
		_cine_hint = car.track.q_i
		k = car.track.k[car.track.q_i]
	_cine_side = signf(k) if absf(k) > 1e-4 else (1.0 if _cine_seq % 2 == 1 else -1.0)

static func _next_spin(a: AutoRun) -> float:
	for sp in a.spins:
		var st: float = float((sp as Array)[0])
		if st > a.t:
			return st - a.t
	return 999.0

func _director(dt: float, base: Vector3, _vel: Vector3, sp: float) -> bool:
	var a := car.auto
	var tr := car.track
	if tr == null:
		return false
	_cine_t += dt
	var spinning := absf(a.psi_spin) > 1.0
	var sliding := absf(a.psi) > 16.0
	if _cine == 0:
		var soon := _next_spin(a) < 0.35
		if _cine_t > _cine_dur and not spinning and (soon or sliding):
			var shot: int = SPIN_SHOTS[_cine_seq % 4] if soon else SLIDE_SHOTS[_cine_seq % 5]
			_cine_seq += 1
			_set_cine(shot, 2.1 if soon else 2.5)
	elif _cine_t > _cine_dur and not spinning:
		_set_cine(0, 2.6)
	if _cine == 0:
		return false
	tr.query(base, _cine_hint)
	_cine_hint = tr.q_i
	var s0 := tr.q_s
	var lat0 := tr.q_lat
	var ahead := 0.0
	var lat := lat0
	var h := 0.8
	var hfov := 62.0
	var look_ahead := 0.0
	match _cine:
		1:
			ahead = 9.2
			lat = lat0 + _cine_side * 1.8
			h = 0.66
			hfov = 56.0
		2:
			ahead = 2.6
			lat = lat0 - _cine_side * 5.6
			h = 0.78
			hfov = 76.0
		3:
			ahead = -8.6
			h = 4.5
			hfov = 64.0
			look_ahead = 1.0
		4:
			ahead = -5.6
			lat = lat0 - _cine_side * 1.4
			h = 0.52
			hfov = 80.0
			look_ahead = 1.5
		_:
			_cine_ang += 62.0 * dt * _cine_side
			var ang := deg_to_rad(_cine_ang + 40.0 * _cine_side)
			ahead = -7.6 * cos(ang)
			lat = lat0 + 6.0 * sin(ang)
			h = 1.65
			hfov = 66.0
	lat = clampf(lat, -7.2, 7.2)
	var p := tr.point(s0 + ahead, lat)
	var want_y := p.y + h
	if _cine_reset:
		_cine_y = want_y
		_cine_reset = false
	_cine_y = lerpf(_cine_y, want_y, 1.0 - exp(-12.0 * dt))
	var cam_p := Vector3(p.x, _cine_y, p.z)
	var c0 := base + Vector3(0, 0.55, 0)
	# 隧道、拱门下别穿顶
	var space: PhysicsDirectSpaceState3D = null
	if is_inside_tree():
		space = get_world_3d().direct_space_state
	if space != null:
		_cine_rq.from = c0 + Vector3(0, 0.6, 0)
		_cine_rq.to = cam_p
		_cine_rq.collision_mask = 1
		_cine_rq.exclude = [car.get_rid()]
		var hit := space.intersect_ray(_cine_rq)
		if not hit.is_empty():
			cam_p = c0.lerp(hit["position"], 0.9)
	var look := c0
	if look_ahead > 0.0:
		var lp := tr.point(s0 + look_ahead, lat0)
		look = Vector3(lp.x, c0.y, lp.z)
	look.y += sin(Time.get_ticks_msec() * 0.007) * 0.035 * clampf(sp / 72.0, 0.0, 1.0)
	cam_p = _above_ground(cam_p)
	global_position = cam_p
	if cam_p.distance_squared_to(look) > 0.01:
		look_at(look, Vector3.UP)
	fov = Chaos.v_fov(hfov, Chaos.view_aspect(self))
	_init_done = false       # 回到追车时镜头朝向直接对准（同 UE bCameraYawValid = false）
	return true
