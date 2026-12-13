class_name Perf
extends Node
# 动态分辨率：盯着屏幕刷新率，掉帧先减负（G8：MSAA 4→2、树的低模距离、散布半径），再降 3D 分辨率，稳定一段时间再试着升回来。
# 不设帧率上限：Engine.max_fps = 0，iOS 由 CADisplayLink 按屏幕最高刷新率驱动；
# 安卓由 Droid 向系统申请最高刷新率（见 droid.gd），这里每 2 秒核对一次系统实际给的刷新率。

var target := 120.0
var scale := 1.0
var lo := 0.45
var hi := 1.0
var fixed_scale := 0.0       # >0 表示手动
var fps := 0.0
var low_fps := 0.0
var p95_ms := 0.0
var p99_ms := 0.0
var gpu_ms := 0.0
var cpu_ms := 0.0
var hot := false
var racing := false
var _frames := PackedFloat32Array()
var _rid := RID()
var _gpu_samples := PackedFloat32Array()
var _cpu_samples := PackedFloat32Array()
var _warmup := 0.0
var _last_us := 0
var _base_lo := 0.0
var _map_id := ""
var _weather := -1
var _profiles := {}          # 本次运行内，按图、天气、档位和刷新率记住稳定的起步参数
var _acc := 0.0
var _slow := 0
var _good := 0.0
var _cool := 2.0
var _cap := 1.0
var _cap_t := 0.0
var quality := 1
var native := 120.0         # 屏幕最高刷新率
var _lock := 0.0
var step := 0                # 兜底档：1 关抗锯齿 2 再降分辨率 3 关阴影
var cheap := false          # 单级短距阴影
var trim := 0               # 先减轻远景、粒子和采样，再调 3D 分辨率
var _trim_t := 100.0         # 离上次改 trim 多少秒
var _trim_hold := 0.0        # 还剩多少秒不许还回去
var _stuck := 0.0
var _hz_t := 0.0
var _observed_hz := 0.0
var _retry_hold := 0.0
var _since_restore := 100.0
signal step_changed

func setup(q: int) -> void:
	quality = q
	_observed_hz = DisplayServer.screen_get_refresh_rate()
	var r := _observed_hz
	# 安卓：启动时系统可能还停在 60Hz（Android 15 起游戏默认 60），按屏幕支持的最高刷新率算
	r = maxf(r, Droid.max_hz)
	if OS.get_name() == "iOS":
		r = maxf(r, OS.get_environment("APEX_IOS_HZ").to_float())
	target = r if r > 20.0 and r < 500.0 else 60.0
	native = target
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	var h := float(DisplayServer.window_get_size().y)
	# 起步分辨率：按画质给目标行数（Mac 版更高，见 desk.gd）
	var rows: float = Desk.rows(q) if Desk.active else [640.0, 800.0, 1080.0, 1280.0][clampi(q, 0, 3)]
	var low_rows: float = Desk.min_rows(q) if Desk.active else [430.0, 520.0, 640.0, 760.0][clampi(q, 0, 3)]
	hi = clampf(rows / maxf(h, 1.0), 0.40, 1.0)
	lo = clampf(low_rows / maxf(h, 1.0), 0.30, hi)
	_base_lo = lo
	if not _rid.is_valid() and DisplayServer.get_name() != "headless" and RenderingServer.get_current_rendering_method() != "gl_compatibility":
		_rid = get_viewport().get_viewport_rid()
		RenderingServer.viewport_set_measure_render_time(_rid, true)
	_reset_quality()
	step_changed.emit()
	apply()

func _reset_quality() -> void:
	lo = _base_lo
	scale = hi
	_cap = hi
	_cap_t = 0.0
	step = 0
	cheap = false
	trim = 0
	_trim_t = 100.0
	_retry_hold = 0.0
	_since_restore = 100.0
	_trim_hold = 0.0
	reset_samples()

func reset_samples() -> void:
	_last_us = 0
	_warmup = 1.5
	_frames.clear()
	_gpu_samples.clear()
	_cpu_samples.clear()
	_acc = 0.0
	_slow = 0
	_stuck = 0.0
	_lock = 0.0
	_good = 0.0
	_cool = 2.0
	_hz_t = 0.0
	p95_ms = 0.0
	p99_ms = 0.0
	gpu_ms = 0.0
	cpu_ms = 0.0

func _key() -> String:
	return "%s/%d/%d/%d" % [_map_id, _weather, quality, roundi(target)]

func enter_map(id: String, weather: int) -> void:
	if fixed_scale > 0.0:
		return
	if _map_id == id:
		# 联机天气轮换时继续使用当前负载，避免每 45 秒重建一次阴影图。
		if _weather != weather:
			_weather = weather
			reset_samples()
		return
	_map_id = id
	_weather = weather
	_reset_quality()
	var profile: Array = _profiles.get(_key(), [])
	if not profile.is_empty():
		scale = clampf(profile[0], lo, hi)
		trim = profile[1]
		cheap = profile[2]
	_changed()

func _changed() -> void:
	_good = 0.0
	_cool = 1.0
	step_changed.emit()
	apply()

func apply() -> void:
	var vp := get_viewport()
	var s := fixed_scale if fixed_scale > 0.0 else scale
	var mode := Viewport.SCALING_3D_MODE_BILINEAR
	# Mac 的 Apple 芯片：低于原生分辨率时用 MetalFX 空间超分，比双线性清楚得多（Mobile 渲染器没有 FSR，见 desk.gd）
	# iOS（规格14 §4.2 G7）：设置里打开、A14 及以后才用（Gfx.metalfx_on），默认双线性
	if s < 0.98:
		if Desk.active:
			mode = Desk.upscaler() as Viewport.Scaling3DMode
		elif Gfx.metalfx_on() or (Gfx.fplus() and Gfx.metalfx_ok()):
			mode = Viewport.SCALING_3D_MODE_METALFX_SPATIAL
		# Forward+（极致档）有 FSR 1.0：不是苹果的超分时用它，比双线性清楚
		if mode == Viewport.SCALING_3D_MODE_BILINEAR and Gfx.fplus():
			mode = Viewport.SCALING_3D_MODE_FSR
	vp.scaling_3d_mode = mode
	vp.scaling_3d_scale = s
	vp.msaa_3d = msaa()
	# v2.15 极致档：自动 LOD 换得更晚（细模多留一会儿）、去色带（Mobile 渲染器的 10 位缓冲天空有色带）
	vp.mesh_lod_threshold = 1.0 if quality >= 3 else 2.0
	vp.use_debanding = quality >= 3

# 当前该用的 MSAA：兜底档 ≥ 1 关掉；减负（trim）时 4 倍降到 2 倍
func msaa() -> Viewport.MSAA:
	var aa: Array = [Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_4X, Viewport.MSAA_4X] if Desk.active else [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X, Viewport.MSAA_4X]
	var m: Viewport.MSAA = aa[clampi(quality, 0, 3)]
	if step >= 1:
		return Viewport.MSAA_DISABLED
	if trim > 0 and m == Viewport.MSAA_4X:
		return Viewport.MSAA_2X
	return m

func _process(dt: float) -> void:
	if fixed_scale > 0.0:
		return
	var now := Time.get_ticks_usec()
	var elapsed := (now - _last_us) * 0.000001
	_last_us = now
	if _warmup > 0.0:
		_warmup -= dt
		return
	if elapsed <= 0.0:
		return
	_frames.append(elapsed * 1000.0)
	_acc += elapsed
	if elapsed > 1.35 / target:
		_slow += 1
	# 取窗口内多次计时的中位数，避免恰好读到一次尖峰或空帧。
	if _rid.is_valid() and _frames.size() % 4 == 1:
		var gpu := RenderingServer.viewport_get_measured_render_time_gpu(_rid)
		if gpu > 0.0 and is_finite(gpu):
			_gpu_samples.append(gpu)
			_cpu_samples.append(RenderingServer.viewport_get_measured_render_time_cpu(_rid))
	if _acc < 0.5:
		return
	_frames.sort()
	var n := _frames.size()
	p95_ms = _frames[ceili(0.95 * n) - 1]
	p99_ms = _frames[ceili(0.99 * n) - 1]
	low_fps = 1000.0 / _frames[-1]
	# 不让单次编译 / 读盘的尖峰触发降档，分位数仍按原始帧间隔记录。
	var outlier := maxf(0.0, _frames[-1] - 2.0 * p95_ms) if n >= 20 else 0.0
	fps = n / (_acc - outlier * 0.001)
	gpu_ms = _median(_gpu_samples)
	cpu_ms = _median(_cpu_samples)
	_poll_display()
	_decide()
	_acc = 0.0
	_slow = 0
	_frames.clear()

func _median(samples: PackedFloat32Array) -> float:
	if samples.is_empty():
		return 0.0
	samples.sort()
	var ms := samples[samples.size() >> 1]
	samples.clear()
	return ms

func _decide() -> void:
	if fixed_scale > 0.0:
		return
	# 刷新率 API 有时只给最高值。持续贴着 60 且 GPU 有余量，按系统节奏调画质。
	var budget := 1000.0 / target
	var steady60 := target > 61.0 and absf(fps - 60.0) < 1.5 and low_fps > 48.0
	if steady60 and (scale <= lo + 0.01 or (gpu_ms > 0.0 and gpu_ms < budget * 0.8)):
		_lock += 0.5
		if _lock >= 3.0:
			target = 60.0
			_cap_t = 0.0
			_lock = 0.0
		return
	_lock = 0.0
	if target < native and fps > target * 1.08:
		target = native
		_good = 0.0
		return
	_retry_hold = maxf(0.0, _retry_hold - 0.5)
	_since_restore += 0.5
	_cool -= 0.5
	_cap_t = maxf(0.0, _cap_t - 0.5)
	if _cap_t <= 0.0:
		_cap = hi
	_trim_t += 0.5
	_trim_hold = maxf(0.0, _trim_hold - 0.5)
	if _cool > 0.0:
		return
	var late := fps < target * 0.93 or (p95_ms > budget * 1.35 and _slow >= 3)
	if late or (hot and trim == 0 and Gfx.on):
		_good = 0.0
		if _since_restore < 10.0:
			_retry_hold = 45.0
		# 只有 GPU 计时有效且明显空闲才判 CPU 受限，避免盲目把画面降糊。
		var cpu_bound := gpu_ms > 0.0 and gpu_ms < budget * 0.70 and cpu_ms > gpu_ms
		if trim == 0 and Gfx.on:
			if _trim_t < 10.0:
				_trim_hold = 60.0
			trim = 1
			_trim_t = 0.0
			_changed()
		elif not cheap and Gfx.hq(quality):
			cheap = true
			_changed()
		elif cpu_bound:
			return
		elif scale > lo + 0.01:
			_cap = maxf(lo, scale - 0.02)
			_cap_t = 25.0
			scale = maxf(lo, scale - (0.10 if fps < target * 0.75 else 0.05))
			_cool = 1.0
			apply()
		else:
			_stuck += 0.5
			if _stuck >= 3.0 and step < 3:
				_stuck = 0.0
				step += 1
				if step == 2:
					_base_lo = lo
					lo *= 0.8
				_changed()
		return
	_stuck = 0.0
	if hot or fps < target * 0.975 or _slow > 1 or p95_ms > budget * 1.25:
		_good = 0.0
		return
	_good += 0.5
	if _good == 4.0 and racing and step == 0 and not _map_id.is_empty():
		_profiles[_key()] = [scale, trim, cheap]
	if _good < 4.0:
		return
	# 各级可逆。先恢复基础清晰度和车影，最后尝试昂贵的远景与采样。
	var ceiling := _cap if step == 0 else minf(_cap, _base_lo)
	if scale < ceiling - 0.001:
		scale = minf(ceiling, scale + 0.04)
		_good = 0.0
		_cool = 1.0
		apply()
	elif step > 0 and scale >= _base_lo - 0.001 and _good >= 6.0 and _retry_hold <= 0.0:
		_since_restore = 0.0
		step -= 1
		if step < 2:
			lo = _base_lo
		_changed()
	elif step == 0 and scale >= hi - 0.001 and _good >= 8.0:
		if cheap and _retry_hold <= 0.0:
			_since_restore = 0.0
			cheap = false
			_changed()
		elif not cheap and trim > 0 and _trim_t >= 20.0 and _trim_hold <= 0.0:
			trim = 0
			_trim_t = 0.0
			_changed()

func _poll_display() -> void:
	_hz_t += 0.5
	if _hz_t < 2.0:
		return
	_hz_t = 0.0
	var cur := DisplayServer.screen_get_refresh_rate()
	if Droid.active:
		hot = Droid.thermal_status() >= 3
	elif OS.get_name() == "iOS":
		hot = OS.get_environment("APEX_IOS_HOT") == "1"
		var peak := OS.get_environment("APEX_IOS_HZ").to_float()
		if peak > native and peak < 500.0:
			native = peak
			target = peak
		# 低电量状态只用于判断实际给到的帧节奏，不写入引擎帧率上限。
		if OS.get_environment("APEX_IOS_LOW_POWER") == "1" and absf(fps - 60.0) < 1.5:
			cur = minf(native, 60.0)
	_observe_refresh(cur)

func _observe_refresh(cur: float) -> void:
	if not is_finite(cur) or cur < 20.0 or cur > 500.0:
		return
	# 系统确实换到了更高的模式时，立即重新争取帧预算，即使旧画质只能跑到 60。
	var raised := cur > _observed_hz + 3.0
	_observed_hz = cur
	native = maxf(native, cur)
	if cur < native - 3.0 and Droid.active and not hot:
		Droid.request_max_refresh()
	if raised or (cur < target - 3.0 and fps < cur * 1.1) or (cur > target + 3.0 and fps > target * 1.03):
		target = cur
		_good = 0.0
		_stuck = 0.0
		_lock = 0.0
