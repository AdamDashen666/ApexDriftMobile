class_name Score
extends RefCounted
# 漂移计分：角度 x 车速，连击到 x5，断 2.4 秒入账（规则、阈值、提示文案都以 UE ApexDriftScoreComponent 为准，规格14 §3）

signal callout(text: String, kind: int)      # kind 0 普通 1 大 2 失败
signal cue(name: String)
signal lap_done(sec: float)                 # 完成一圈（本机裁判查“圈速不可能”，规格13 §3.1）

# 动态关键值带加密影子（规格13 §3.4，Guard.shadow_set / shadow_check）：圈数、这一圈用时、整局用时（3 分钟挑战的剩余时间由它算）、
# 最快圈、本次连击的分、总分、连击倍率。脚本里不管哪里改它们都经过 setter，同时写影子（和 items.held 一样，联机 / 道具 / 测试代码改了也不会误报）；
# 每帧 update 开头、入账 / 360 / 擦墙 / 撞道具、HUD、结算时核对。绕过脚本直接改内存（Cheat Engine）影子跟不上 → memory
var total := 0:
	set(v):
		total = v
		Guard.shadow_set("total", total)
var best := 0:                # 本局最佳单漂（写纪录，带影子）
	set(v):
		best = v
		Guard.shadow_set("best", best)
var current := 0.0:
	set(v):
		current = v
		Guard.shadow_set("current", current)
var mult := 1.0:
	set(v):
		mult = v
		Guard.shadow_set("mult", mult)
var chain := 0.0
var drifting := false
var grace := 0.0
var peak := 0.0:              # 本局最大角度（写纪录，带影子）
	set(v):
		peak = v
		Guard.shadow_set("peak", peak)
var max_mult := 1.0:          # 本局最高倍率（写纪录，带影子）
	set(v):
		max_mult = v
		Guard.shadow_set("max_mult", max_mult)
var angle := 0.0
var zone := ""
var clip := false             # 在贴弯区里（漂移区的弯心点 9 m 内，得分 ×1.65）
var _clips: Array = []        # 每个漂移区的贴弯点 [Vector2(x, z), 半径]（按当前赛道算一次）
var _clip_tr: Track = null
var map_id := ""              # main.load_map 设（贴弯点的算法按图分）
var time := 0.0:
	set(v):
		time = v
		Guard.shadow_set("time", time)
var lap_t := 0.0:
	set(v):
		lap_t = v
		Guard.shadow_set("lap_t", lap_t)
var best_lap := 0.0:
	set(v):
		best_lap = v
		Guard.shadow_set("best_lap", best_lap)
var half_passed := false
var last_s := 0.0
var wrong := false
var wall_cd := 0.0
var clip_told := false
var lap := 1:                 # 当前第几圈（1 起）
	set(v):
		lap = v
		Guard.shadow_set("lap", lap)
var laps_total := 0           # 联机竞速 3；0 = 不按圈数结束
var finished := false
const GRACE := 2.4
const ZONE_K := 1.25          # 漂移区
const CLIP_K := 1.65          # 漂移区里的贴弯点

# 换密钥后（每局 reset）把 10 个值重新写一遍影子
func shadow_put() -> void:
	Guard.shadow_set("best", best)
	Guard.shadow_set("peak", peak)
	Guard.shadow_set("max_mult", max_mult)
	Guard.shadow_set("lap", lap)
	Guard.shadow_set("lap_t", lap_t)
	Guard.shadow_set("time", time)
	Guard.shadow_set("best_lap", best_lap)
	Guard.shadow_set("current", current)
	Guard.shadow_set("total", total)
	Guard.shadow_set("mult", mult)

# 核对一遍：对不上返回 false（Guard 已经报 memory）
func verify() -> bool:
	return Guard.shadow_check("lap", lap) and Guard.shadow_check("lap_t", lap_t) and Guard.shadow_check("time", time) \
		and Guard.shadow_check("best_lap", best_lap) and Guard.shadow_check("current", current) and Guard.shadow_check("total", total) \
		and Guard.shadow_check("mult", mult) and Guard.shadow_check("best", best) and Guard.shadow_check("peak", peak) \
		and Guard.shadow_check("max_mult", max_mult)

func reset() -> void:
	total = 0
	best = 0
	current = 0.0
	mult = 1.0
	chain = 0.0
	drifting = false
	grace = 0.0
	peak = 0.0
	max_mult = 1.0
	clip = false
	time = 0.0
	lap_t = 0.0
	best_lap = 0.0
	half_passed = false
	wrong = false
	lap = 1
	finished = false
	# 每局换一把影子密钥
	Guard.shadow_rekey()
	shadow_put()

# 比赛进度（米）=（圈 − 1）× 赛道长 + 沿赛道距离；发车位在起点线后面时为负（联机排名用，同 UE 的 GetRaceProgressM）
func progress_m(track: Track) -> float:
	if track == null or track.length <= 0.0:
		return 0.0
	var d := last_s
	if not half_passed and d > track.length * 0.75:
		d -= track.length
	return (lap - 1) * track.length + d

func update(dt: float, car: Car, track: Track, free: bool) -> void:
	verify()
	time += dt
	lap_t += dt
	wall_cd = maxf(0.0, wall_cd - dt)
	zone = ""
	clip = false
	var vel := car.visual_vel()
	if track != null:
		track.query(car.global_position, car.hint)
		car.hint = track.q_i
		var off := free and absf(track.q_lat) > 11.5
		wrong = not free and car.kmh > 18.0 and (vel.x * track.q_dir.x + vel.z * track.q_dir.y) < -0.35 * car.speed
		var pr := track.q_s / track.length
		if off:
			half_passed = false
		elif pr > 0.4 and pr < 0.7:
			half_passed = true
		if half_passed and not off and last_s > track.length * 0.75 and track.q_s < track.length * 0.25:
			half_passed = false
			if lap_t > 15.0:
				lap_done.emit(lap_t)
				if best_lap <= 0.0 or lap_t < best_lap:
					best_lap = lap_t
					callout.emit("BEST LAP! 刷新最快圈速", 1)
				lap_t = 0.0
				if laps_total > 0 and not finished:
					if lap >= laps_total:
						finished = true
					else:
						lap += 1
		last_s = track.q_s
		if not off:
			var z := track.zone_at(track.q_s)
			if not z.is_empty():
				zone = z["name"]
				clip = _in_clip(track, z, car.global_position)
	angle = car.slip_deg
	var ok := car.grounded >= 2 and not wrong and car.kmh >= 24.0 and angle >= 12.5
	if ok:
		if not drifting:
			drifting = true
			current = 0.0
			chain = 0.0
			mult = 1.0
		grace = 0.0
		if minf(angle, 90.0) > peak:
			peak = minf(angle, 90.0)
		var af := clampf((minf(angle, 90.0) - 10.0) / 38.0, 0.25, 1.65)
		var sf := clampf(car.kmh / 85.0, 0.35, 2.1)
		var zk := 1.0 if zone == "" else (CLIP_K if clip else ZONE_K)
		var pts := 520.0 * af * sf * zk * dt
		chain += pts
		current += pts * mult
		var m := clampf(1.0 + floorf(chain / 950.0) * 0.5, 1.0, 5.0)
		if m > mult:
			mult = m
			if mult > max_mult:
				max_mult = mult
			cue.emit("SFX_UI_ComboUp")
			if mult >= 4.0:
				callout.emit("APEX MASTER! 极限连漂", 1)
			elif clip:
				callout.emit("CLIPPING ZONE! 完美贴弯", 1)
			elif angle >= 38.0:
				callout.emit("GREAT ANGLE! 大角度横滑", 0)
		elif clip and not clip_told:
			clip_told = true
			callout.emit("CLIPPING ZONE x1.65", 1)
		if not clip:
			clip_told = false
	elif drifting:
		grace += dt
		if grace >= GRACE:
			bank()

func spin() -> void:
	verify()
	if drifting:
		current += 1500.0 * mult
	else:
		total += 1500
	callout.emit("360 SPIN! 旋转漂移", 1)
	cue.emit("SFX_UI_ComboUp")

# 撞墙（strength = 法向撞击速度 m/s）：≥ 8.5 断连击（这串漂移不入账）；漂移中 1.8–6.8 擦墙 +500 × 倍率（2 秒冷却）。同 UE NotifyWallImpact
func wall(strength: float) -> void:
	if not drifting:
		return
	verify()
	if strength >= 8.5:
		if current >= 120.0:
			callout.emit("CRASH! 碰撞导致连击中断", 2)
			cue.emit("SFX_UI_ComboLost")
		drifting = false
		current = 0.0
		mult = 1.0
		chain = 0.0
		grace = 0.0
	elif strength >= 1.8 and strength < 6.8 and wall_cd <= 0.0:
		wall_cd = 2.0
		current += 500.0 * mult
		callout.emit("WALL TAP +500! 擦墙炫技", 0)
		cue.emit("SFX_UI_ComboUp")

# 撞飞道具不加分（规格14 §3：A5 去掉，和 UE 一样只出声）
func prop_hit() -> void:
	verify()

func bank() -> void:
	if not drifting:
		return
	verify()
	var b := int(round(current))
	if b >= 100:
		total += b
		if b > best:
			best = b
		callout.emit("DRIFT BANKED +%d" % b, 0)
		cue.emit("SFX_UI_DriftBank")
	drifting = false
	current = 0.0
	mult = 1.0
	chain = 0.0
	grace = 0.0

# 漂移区里的贴弯点：9 m 内（水平）。贴弯点按 UE 地图脚本的做法从漂移区算（区中点、往弯心那侧偏 4.6 m，黑潮按它自己的脚本往外侧 4.2 m、半径 9.5 m），
# 和 UE 的点差 ≤ 2.2 m（2026-12 对过四张图）；地图数据里带了 "clip"（Godot 坐标）/ "cr" 就直接用
func _in_clip(track: Track, z: Dictionary, pos: Vector3) -> bool:
	if _clip_tr != track:
		_clip_tr = track
		_clips = clip_points(track, map_id == "KuroshioCircuit")
	var i := track.zones.find(z)
	if i < 0 or i >= _clips.size():
		return false
	var c: Array = _clips[i]
	return Vector2(pos.x, pos.z).distance_to(c[0]) <= float(c[1])

static func clip_points(track: Track, kuro: bool) -> Array:
	var out: Array = []
	if track == null or track.n < 4:
		return out
	for zv in track.zones:
		var z: Dictionary = zv
		if z.has("clip"):
			var cp: Array = z["clip"]
			out.append([Vector2(float(cp[0]), float(cp[2])), float(z.get("cr", 9.0))])
			continue
		var a: float = float(z["a"])
		var b: float = float(z["b"])
		var mid := fposmod(a + fposmod(b - a, track.length) * 0.5, track.length)
		var i := int(mid / track.length * track.n) % track.n
		var sg := 1.0 if track.k[i] >= 0.0 else -1.0
		var p := track.point(mid, sg * (-4.2 if kuro else 4.6))
		out.append([Vector2(p.x, p.z), 9.5 if kuro else 9.0])
	return out

static func fmt_time(t: float) -> String:
	return "%d:%05.2f" % [int(t) / 60, fmod(t, 60.0)]

# 1:23.45（同 UE FormatTime）；≤ 0.1 秒写 --:--.--
static func fmt_lap(t: float) -> String:
	if t <= 0.1:
		return "--:--.--"
	var cs := int(floorf(maxf(t, 0.0) * 100.0))
	return "%d:%02d.%02d" % [cs / 6000, (cs / 100) % 60, cs % 100]

static func fmt_num(v: int) -> String:
	var s := str(v)
	var o := ""
	var c := 0
	for i in range(s.length() - 1, -1, -1):
		o = s[i] + o
		c += 1
		if c % 3 == 0 and i > 0:
			o = "," + o
	return o
