class_name Referee
extends Node
# 本机裁判（规格13 §3.1）+ 游戏时间完整性（§3.2）+ 存档纪录的上下限（§3.5）。main._ready 建成子节点，main 每个物理帧调 tick(dt)。
#
# 本机裁判：单机模式里（移动版只有“自由漂移”“三分钟挑战”两种，没有 3 圈计时）对自己的车按 30Hz 采样，
#   用和联机房主检查同一套代码（AntiCheat.check）和阈值：
#   - 车速：水平速度 > 极速 × 1.12 + 8 m/s，每条 +2；
#   - 瞬移：两条记录位置差 > |v|·dt × 1.5 + 6 米，+6；
#   - 加速 / 进度：只在竞速模式（score.race.on：竞速、有门）查，赛道长 = L_route，进度 = 路线米（规格14 §1.5 / §1.12）；别的模式传 racing = false、赛道长 0。
#   复位（R、双击 R、掉出地图）和开局摆车都走 car.teleport：看到 car.teleports 变了就“记下复位”，之后 2 秒不查瞬移 / 进度 / 加速；
#   撞墙起飞（car.launches 变了）后 1.5 秒、空中、落地后 0.5 秒不查加速。
#   违规分每秒 −1，到 20 = 本次成绩无效：原因取最近 10 秒里分数最多的一项，这一局不写任何纪录（Save.record 看 session_void），
#   HUD 上方提示一次“本次成绩不计入纪录：<原因>”，结算界面也写上。圈速下限：竞速模式（按顺序过检查点计圈，Score.race_lap）完成一圈的用时
#   < L_min ÷ (极速 m/s × 1.12 + 8) 直接无效（规格14 §1.12：L_min = 按顺序过每个门的最短路线，抄近路合法）。非竞速模式的圈（还是按样条过半圈 + 过线，
#   去掉空气墙后能抄得很短，也不进任何纪录）不查。
#   自动漂移、联机都不跑。本机自检发现修改（Guard.tampered）时这一局也作废（游戏速度被修改 / 数值被修改）。
#   裁判的时钟 = 物理时间累加（暂停时 dt = 0 不走），和 CI 的 --fixed-fps 一致；物理时间和真实时间对不上由下面的完整性检查管。
#
# 游戏时间完整性（防“放慢游戏、成绩照算”）：
#   - 每秒核对：Engine.time_scale 只能是 1（单机暂停时是 0），physics_ticks_per_second 必须是 120，max_physics_steps_per_frame 不变；
#     连续两次不对 = tamper memory。
#   - 没暂停时，物理步数 × 1/120 和真实时间各自累加（只算帧间隔 ≤ 0.05 秒、这一帧物理步数没顶到上限的帧），每 10 秒比一次，
#     超出 [0.97, 1.03] 连续两次 = tamper memory。测试里用 --fixed-fps 跑的（autotest / desktest / shots / guardtest / cartest）
#     每帧固定步长，和真实时间本来就对不上：main 把 ratio_on 关掉（这些测试本来就不写纪录：测试模式不落盘）。

const VOID_AT := 20.0             # = AntiCheat.KICK_AT：到 20 本次成绩无效
const SAMPLE := 1.0 / 30.0        # 30Hz 采样（裁判时钟）
const RESET_GRACE := 2.0          # 复位 / 开局摆车后不查瞬移、进度、加速
const LAUNCH_GRACE := 1.5         # 撞墙起飞后不查加速
const LAND_GRACE := 0.5           # 落地后不查加速
const NOTE_MS := 6000             # HUD 上方“本次成绩不计入纪录”显示多久（毫秒，真实时间；和 UE 一样 6 秒）
# 存档纪录的上下限（§3.5）。移动版的纪录只有三分钟挑战的漂移总分（没有最快圈纪录，规格13 §5 第 6 条）：
# 下限 > 0；上限 = 180 秒 × 每秒理论最多的分。每秒最多：连击 520 × 1.65（角度）× 2.1（车速）× 1.25（漂移区）× 5（倍率）≈ 1.13 万
# + 360° 每次 1500 × 5、按每秒 3 次算 2.25 万 + 擦墙每 2 秒 500 × 5 + 撞道具每 0.06 秒 50 ≈ 3.6 万，放宽到 4 万（宁松勿紧）
const SCORE_RATE := 40000.0
const CHALLENGE_S := 180.0

static var session_void := ""     # 本局成绩无效的原因（"" = 有效）。Save.record 看它
static var ratio_on := true       # 物理步数对真实时间的比较（--fixed-fps 的测试关掉）
static var peak_all := 0.0        # 本次运行裁判分最高（测试看）
static var voids := 0             # 本次运行判过几局无效（测试看）
static var _build := -1

var main: Node
var ac := AntiCheat.new()         # 槽 0 = 自己的车
var gt := 0.0                     # 裁判时钟（物理时间累加，秒）
var peak := 0.0                   # 本局裁判分最高
var void_t := -100000             # 判无效的时刻（毫秒时钟），HUD 提示用
var log_on := false               # 测试：打印每条违规
var _last := -1e9
var _reset_until := -1e9
var _launch_t := -1e9
var _air_t := -1e9
var _tp_n := -1
var _launch_n := -1
var _active := false
var _off_by_pause := false
var _on := false                  # 上一帧 main 给的：单机一局进行中（PLAY、不在联机、不是自动漂移）
var _paused := false              # 上一帧 main 给的：单机暂停中（time_scale = 0）
# 时间完整性
var _chk_us := 0
var _ts_bad := 0
var _steps0 := 0
var _rst := {}                    # ratio_feed 的累加状态
var _pf := -1
var _us := 0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_steps0 = Engine.max_physics_steps_per_frame
	if main != null:
		(main.score as Score).race_lap.connect(_on_lap)

# ------------------------------------------------------------------ 一局开始 / 回主菜单：分数、无效状态清零
func new_session() -> void:
	session_void = ""
	ac = AntiCheat.new()
	peak = 0.0
	void_t = -100000
	_active = false
	_off_by_pause = false
	_reset_until = -1e9
	_last = -1e9

# 记下复位：之后 RESET_GRACE 秒不查瞬移 / 进度 / 加速（车的 teleports 计数变了时自动调）
func note_reset() -> void:
	_reset_until = gt + RESET_GRACE

func score() -> float:
	return ac.get_score(0)

static func top_ms(car: Car) -> float:
	return car.performance.top / 3.6

# 一圈最少要多少秒：L_min ÷ (极速 m/s × 1.12 + 8)（规格14 §1.12）；不知道车型按 400 km/h
static func lap_min(track_len: float, top_kmh := 400.0) -> float:
	return track_len / (top_kmh / 3.6 * 1.12 + 8.0)

# 本机自检的原因换成裁判的原因文字
static func tamper_reason() -> String:
	if Guard.tampered == "clock" or Guard.tamper_what.begins_with("time"):
		return "游戏速度被修改"
	return "数值被修改"

# ------------------------------------------------------------------ 每个物理帧（main._physics_process 末尾调）
# playing = 单机一局进行中（st == PLAY、不在联机、不是自动漂移）；paused = 单机暂停中（st == PAUSE）
func tick(dt: float, playing: bool, paused: bool) -> void:
	if main == null:
		return
	_on = playing
	_paused = paused
	var car: Car = main.car
	var on := playing and dt > 0.0
	if on and Guard.tampered != "" and session_void == "":
		_void(tamper_reason())
	if not on:
		if _active:
			_active = false
			_off_by_pause = paused
		elif not paused:
			_off_by_pause = false
		return
	gt += dt
	ac.decay(dt)
	if car.teleports != _tp_n:
		_tp_n = car.teleports
		note_reset()
	if car.launches != _launch_n:
		_launch_n = car.launches
		_launch_t = gt
	if car.grounded < 2:
		_air_t = gt
	if not _active:
		_active = true
		# 新的基准（开局 / 自动漂移被接管 / 从联机回来）。暂停回来接着比（暂停时裁判时钟不走，挪了车照样算瞬移）
		if not _off_by_pause:
			ac.reset_checks()
			_last = -1e9
		_off_by_pause = false
	if gt - _last < SAMPLE - 1e-6:
		return
	_last = gt
	var relax := {"accel": car.performance.accel}
	if gt < _reset_until:
		relax["teleport"] = true
	if gt - _launch_t < LAUNCH_GRACE or gt - _air_t < LAND_GRACE:
		relax["air"] = true
	# 竞速模式（按顺序过检查点，规格14）：进度检查按 L_route 和路线米的进度（和联机房主同一套）；别的模式不查进度 / 加速
	var sco: Score = main.score
	var racing := sco.race.on and not sco.finished
	var tl: float = sco.race.cp.route_m if racing else 0.0
	var dist: float = sco.progress_m(main.world.track) if racing else 0.0
	var r := {"slot": 0, "flags": Net.F_GROUNDED if car.grounded >= 2 else 0, "time": int(gt * 1000.0) & 0xFFFFFFFF, "pos": Net.to_ue(car.global_position),
		"vel": Net.to_ue(car.visual_vel()), "dist": dist, "fx": 0}
	for v in ac.check(0, r, gt, top_ms(car), tl, racing, [], {}, false, false, relax):
		var sc := ac.add(0, float(v[1]), String(v[0]), gt)
		if log_on:
			print("[REF] %s +%d -> %.1f" % [String(v[0]), int(v[1]), sc])
		if sc >= VOID_AT and session_void == "":
			_void(ac.top_reason(0, gt))
	peak = maxf(peak, ac.get_score(0))
	peak_all = maxf(peak_all, peak)

# 竞速模式完成一圈（Score.race_lap）：比圈速下限（L_min）快 = 圈速不可能
func _on_lap(sec: float, _lap_no := 0) -> void:
	if main == null or not _on:
		return
	var w: World = main.world
	if w == null or w.track == null or w.track.cp == null or w.track.cp.min_m <= 0.0:
		return
	var car: Car = main.car
	var lim := lap_min(w.track.cp.min_m, car.performance.top)
	if log_on:
		print("[REF] 一圈 %.2f 秒（下限 %.2f）" % [sec, lim])
	if sec < lim:
		_void("圈速不可能")

func _void(reason: String) -> void:
	if session_void != "":
		return
	session_void = reason
	voids += 1
	void_t = Time.get_ticks_msec()
	print("[REF] 本次成绩不计入纪录：%s（裁判分 %.1f）" % [reason, ac.get_score(0)])

# HUD 上方的提示（判无效后 NOTE_MS 毫秒内）；没有返回 ""
func note() -> String:
	if session_void == "" or Time.get_ticks_msec() - void_t > NOTE_MS:
		return ""
	return "本次成绩不计入纪录：" + session_void

# ------------------------------------------------------------------ 游戏时间完整性（每帧；暂停时 time_scale = 0）
func _process(_delta: float) -> void:
	var now_us := Time.get_ticks_usec()
	var paused := _paused
	var pf := Engine.get_physics_frames()
	if _pf >= 0 and ratio_on and not paused and Engine.time_scale > 0.0:
		if ratio_feed(_rst, pf - _pf, (now_us - _us) / 1000000.0, Engine.max_physics_steps_per_frame):
			_time_bad("time ratio %.3f" % float(_rst.get("k", 0.0)))
	_pf = pf
	_us = now_us
	if now_us - _chk_us < 1000000:
		return
	_chk_us = now_us
	var ts := Engine.time_scale
	var bad := ""
	if not (ts == 1.0 or (ts == 0.0 and paused)):
		bad = "time_scale %.2f" % ts
	elif Engine.physics_ticks_per_second != 120:
		bad = "time ticks %d" % Engine.physics_ticks_per_second
	elif Engine.max_physics_steps_per_frame != _steps0:
		bad = "time steps %d" % Engine.max_physics_steps_per_frame
	if bad == "":
		_ts_bad = 0
		return
	_ts_bad += 1
	if _ts_bad >= 2:
		_time_bad(bad)

func _time_bad(what: String) -> void:
	if Guard.tampered == "":
		Guard.report("memory", what)

# 物理步数 × 1/120 对真实时间：steps = 这一帧的物理步数，fdt = 这一帧的真实时间（秒）。只算 fdt ≤ 0.05、步数没顶到上限的帧；
# 攒够 10 秒真实时间比一次（st["k"] = 比值），超出 [0.97, 1.03] 连续两次返回 true
static func ratio_feed(st: Dictionary, steps: int, fdt: float, max_steps: int) -> bool:
	if fdt <= 0.0 or fdt > 0.05 or steps < 0 or steps >= max_steps:
		return false
	st["sim"] = float(st.get("sim", 0.0)) + steps / 120.0
	st["real"] = float(st.get("real", 0.0)) + fdt
	if float(st["real"]) < 10.0:
		return false
	var k := float(st["sim"]) / float(st["real"])
	st["k"] = k
	st["sim"] = 0.0
	st["real"] = 0.0
	if k < 0.97 or k > 1.03:
		st["bad"] = int(st.get("bad", 0)) + 1
	else:
		st["bad"] = 0
	return int(st["bad"]) >= 2

# ------------------------------------------------------------------ 存档纪录（§3.5）
# 键见 GameData（rec_key）：三分钟挑战（_1）0 < 分 ≤ 180 × SCORE_RATE；自由漂移（_0，不限时）> 0；
# 三圈竞速最快圈（_lap14，规格14 §1.12）≥ L_min ÷ (这辆车的极速 × 1.12 + 8)、≤ 一天（不认识的车 / 没有车型按 400 km/h）；
# 最佳单漂 single > 0；最大角度 peak 0–180；最高倍率 combo 1–5.01（同 UE ClampRecords）。不是有限的数一律不合格
static func record_ok(key: String, v: Variant, meta: Variant = {}) -> bool:
	if not (v is float or v is int):
		return false
	var f := float(v)
	if not is_finite(f) or f <= 0.0:
		return false
	if key.ends_with("_1"):
		return f <= SCORE_RATE * CHALLENGE_S
	if key.ends_with("_" + GameData.LAP_KEY):
		if f > 86400.0:
			return false
		var top := 400.0
		var cid := String((meta as Dictionary).get("car", "")) if meta is Dictionary else ""
		for c in GameData.cars:
			if cid != "" and String((c as Dictionary).get("id", "")) == cid:
				top = float((c as Dictionary).get("top", 400.0))
		var lmin := GameData.lap_len_min(key.trim_suffix("_" + GameData.LAP_KEY))
		return lmin <= 0.0 or f >= lap_min(lmin, top)
	if key == "peak":
		return f <= 180.0
	if key == "combo":
		return f >= 1.0 and f <= 5.01
	return true

# 这个包的 build 号（res://build.json，CI 写成运行序号；本机开发 0）：写进纪录的证明
static func build_no() -> int:
	if _build < 0:
		_build = 0
		var f := FileAccess.open("res://build.json", FileAccess.READ)
		if f != null:
			var j: Variant = JSON.parse_string(f.get_as_text())
			if j is Dictionary:
				_build = int((j as Dictionary).get("build", 0))
	return _build
