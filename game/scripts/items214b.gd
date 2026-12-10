class_name Items214B
extends Node3D
# v2.14 道具 B 段（规格14 §8.2 33 / 36 / 37 / 38）：后悔药、子弹头、滑索、全地形。Items214 的子节点 b，
# use / on_use / tick / stop / idle 从 Items214 转过来，画面（_process）也在这里（节点在 _ready 里建好，比赛中只改变换 / 可见性）。
# 各端只判自己的车；别人的按房主转发的 use 画（子弹头另看第 59 字节 bit5）。用到 v2.14 的比赛逻辑：门的状态（Score.race）、
# 进度 ↔ 样条位置（Checkpoints）、比赛区域、水面（Car 的水面支撑 water_top_it）。
# 不能用的时候（条件不满足）道具留在手里、提示原因。

const KINDS := ["undo", "bullet", "zipline", "allterrain"]
const SNAP_KEEP := 5.6            # 后悔药的存档最多留多久（max_s 5 秒 + 余量）
const BUL_SEEN := 7.0             # 别人：收到 use bullet 后这么久内带 bit5 就画成子弹（规格14 §8.1）
const SLOTS := 8
const TRAILS := 4
const UNDO_COL := Color(0.72, 0.35, 1.0)

var x: Items214
var it: Items
# ---- 后悔药（规格14 §8.2 33）
var _sn: Array = []               # 存档（旧 → 新）：{t, pos, yaw, vel, w, ok, started, lap, prog, tp}
var _sn_next := 0.0
var last_undo := {}               # 测试看：最近一次回去用的那份存档
var _rw_t := -1e9                 # 自己屏幕倒带特效的开始时刻
# ---- 子弹头（§8.2 36）
var bul_until := 0.0              # dur 到期时刻（0 = 不在子弹头里）
var bul_exit := 0.0               # 交还操控（exit_s）到期时刻
var bul_t0 := 0.0
var bul_v0 := 0.0
var bul_v := 0.0
var bul_dir := Vector3.RIGHT
# ---- 滑索（§8.2 37）
var zip_on := false
var zip_c := Vector3.ZERO         # 用的时候的车中心
var zip_a := Vector3.ZERO         # 钢索起点（车中心上方 hang 米）
var zip_b := Vector3.ZERO         # 终点 T
var zip_t0 := 0.0
var zip_v := 0.0
var zip_glitch_id := 0
var zip_end := false              # 到了终点：下一个物理帧松开
var zip_tp := 0                   # 用的时候的 car.teleports（中途复位 / 被挪车 = 脱钩）
var zip_release := Vector3.INF    # 测试看：最近一次松开的位置
# ---- 全地形（§8.2 38）
var at_until := 0.0
var at_warned := false
# ---- 别人的（按房主转发的 use 画）
var bul_by := {}                  # 槽 -> 收到 use bullet 的时刻
var zip_by := {}                  # 槽 -> [钢索起点, 终点, 到期]
var at_by := {}                   # 槽 -> 到期
var stats := {}
# ---- 画面
var _bul_nodes: Array = []        # 每个槽一颗子弹（root，子节点：弹身、弹头、两只红眼睛、尾焰）
var _bul_hid := {}                # 被画成子弹、藏起来的傀儡（槽 -> true），结束时还原
var _zip_nodes: Array = []        # 每个槽一套：{cable, post_a, post_b, pulley}
var _trails: Array = []           # 倒带光迹 {n, mat, t0}
var _at_pz := {}                  # 轮子放大了的傀儡（槽 -> true）
var _layer: CanvasLayer
var _rewind: ColorRect
var _spray_t := 0.0
var _own_hidden := false          # 自己的车模被子弹藏起来了

func _ready() -> void:
	_build()

func _pf(id: String, k: String, d := 0.0) -> float:
	return x._pf(id, k, d)

func _st(k: String, add := 1) -> void:
	stats[k] = int(stats.get(k, 0)) + add

# 不能用：提示原因，道具留在手里
func _no(why: String) -> bool:
	_st("refused")
	stats["why"] = why
	it.message.emit(why, 0)
	return false

func _used(k: String) -> void:
	it.held = ""
	it.stats["used"] = int(it.stats["used"]) + 1
	_st("used_" + k)

# 自己沿赛道的位置：在路附近用离车最近的样条点（考虑高度），开到路外按自己的进度换算（规格14 §1.11，同 ChaosWorld._my_s）
func _race_s() -> float:
	var tr := it.track
	var car := it.car
	tr.query(car.global_position, car.hint)
	var sc := it._score()
	if absf(tr.q_lat) <= RaceGates.NEAR_ROAD_M or sc == null or not sc.race.on:
		return tr.q_s
	return sc.race.cp.prog_to_s(sc.progress_m(tr))

# 后悔药 / 子弹头 / 滑索都只在竞速、出发后、冲线前能用（同瞬移，规格14 §8.2）
func _race_ok(nm: String) -> String:
	var sc := it._score()
	if sc == null or not sc.race.on or sc.race.cp == null:
		return "不在竞速里，不能用%s" % nm
	if not sc.race.started:
		return "还没出发，不能用%s" % nm
	if sc.finished:
		return "已经冲线了"
	return ""

# ------------------------------------------------------------------ 一局开始 / 结束
func stop() -> void:
	var car := it.car if it != null else null
	if car != null:
		if car.it_auto != 0 or car.it_lock_v > 0.0 or car.it_zip:
			car.it_auto = 0
			car.it_lock_v = 0.0
			car.it_zip = false
			car.it_zip_v = Vector3.ZERO
		car.at_on = false
		car.water_top_it = 0.0
		car.it_wheel_k = 1.0
		if _own_hidden and car.vis != null:
			car.vis.visible = true
	_own_hidden = false
	_sn.clear()
	_sn_next = 0.0
	last_undo = {}
	_rw_t = -1e9
	bul_until = 0.0
	bul_exit = 0.0
	zip_on = false
	zip_end = false
	at_until = 0.0
	at_warned = false
	bul_by.clear()
	zip_by.clear()
	at_by.clear()
	_unhide_all()
	for k in _at_pz:
		var pz := x._pup(int(k))
		if pz != null:
			pz.it_wheels(1.0)
	_at_pz.clear()
	for n in _bul_nodes:
		(n as Node3D).visible = false
	for z in _zip_nodes:
		for k2 in ["cable", "post_a", "post_b", "pulley"]:
			((z as Dictionary)[k2] as Node3D).visible = false
	for tr in _trails:
		((tr as Dictionary)["n"] as Node3D).visible = false
		(tr as Dictionary)["t0"] = -1e9
	if _rewind != null:
		_rewind.visible = false

# 测试：都清干净了（"" = 是）
func idle() -> String:
	var bad: Array = []
	if bul_until > 0.0 or bul_exit > 0.0 or zip_on or at_until > 0.0:
		bad.append("B 段道具还在起作用")
	var c := it.car
	if c.it_auto != 0 or c.it_lock_v > 0.0 or c.it_zip or c.at_on or c.water_top_it > 0.0 or c.it_wheel_k != 1.0:
		bad.append("车上的 B 段道具状态")
	if _own_hidden:
		bad.append("车模还藏着")
	for n in _bul_nodes:
		if (n as Node3D).visible:
			bad.append("子弹没收")
			break
	for z in _zip_nodes:
		if ((z as Dictionary)["cable"] as Node3D).visible:
			bad.append("钢索没收")
			break
	if not _bul_hid.is_empty() or not _at_pz.is_empty():
		bad.append("傀儡的外观没还原")
	return ", ".join(bad)

# ------------------------------------------------------------------ 使用（Items214.use 转过来；条件不满足返回 false、道具留着）
func use(k: String) -> bool:
	match k:
		"undo":
			return _undo()
		"bullet":
			return _bullet()
		"zipline":
			return _zipline()
		"allterrain":
			return _allterrain()
	return false

# 别人的 use（房主转发）
func on_use(j: Dictionary) -> void:
	var k := String(j.get("item", ""))
	var owner := int(j.get("slot", -1))
	var t := Net.now()
	match k:
		"undo":
			var p := Net.to_g(Items._vec(j.get("p")))
			var q := Net.to_g(Items._vec(j.get("q")))
			if p.is_finite() and q.is_finite():
				_undo_fx(p, q, false)
		"bullet":
			bul_by[owner] = t
		"zipline":
			var p2 := Net.to_g(Items._vec(j.get("p")))
			var q2 := Net.to_g(Items._vec(j.get("q")))
			if p2.is_finite() and q2.is_finite():
				var a2 := p2 + Vector3(0, _pf("zipline", "hang", 4.0), 0)
				var pz := x._pup(owner)
				var top := float(pz.info.get("top", 300.0)) / 3.6 if pz != null else 80.0
				var ride := _pf("zipline", "lift_s", 0.3) + a2.distance_to(q2) / maxf(top * _pf("zipline", "speed_k", 0.85), 10.0)
				zip_by[owner] = [a2, q2, t + ride + 0.6]
		"allterrain":
			at_by[owner] = t + _pf("allterrain", "dur", 12.0)

# ------------------------------------------------------------------ 每个物理帧（Items214.tick 调）
func tick(dt: float, t: float) -> void:
	var car := it.car
	if car == null:
		return
	_snap(t)
	var sc := it._score()
	if sc != null and sc.finished and (bul_until > 0.0 or bul_exit > 0.0 or zip_on or at_until > 0.0):
		# 冲线：身上的道具效果立刻结束（规格14 §8.1）
		_bullet_end(t, true)
		if zip_on:
			_zip_stop(false)
		_at_end()
	_tick_bullet(t)
	_tick_zip(dt, t)
	_tick_at(t)
	for s in bul_by.keys():
		if t - float(bul_by[s]) > BUL_SEEN:
			bul_by.erase(s)
	for s in zip_by.keys():
		if t > float((zip_by[s] as Array)[2]):
			zip_by.erase(s)
	for s in at_by.keys():
		if t > float(at_by[s]):
			at_by.erase(s)

# ------------------------------------------------------------------ 33 后悔药
# 每 sample 秒存一份（留最近 max_s 秒）：位置、朝向、速度、角速度、能不能回去（着地、不在水里、在区域内）、门的状态（出发没有、第几圈、进度）、
# car.teleports（复位 / 摆车 / 挪车都走 teleport：变了就说明这之后挪过车）
func _snap(t: float) -> void:
	if t < _sn_next:
		return
	var sc := it._score()
	var car := it.car
	if sc == null or not sc.race.on or sc.race.cp == null:
		if not _sn.is_empty():
			_sn.clear()
		return
	_sn_next = t + maxf(_pf("undo", "sample", 0.1), 0.02)
	var pos := car.global_position
	var cp := sc.race.cp
	var ok := car.grounded >= 2 and not car.in_water and car.water_wheels == 0 and cp.out_m(pos) <= 0.0 and not car.it_zip
	_sn.append({"t": t, "pos": pos, "yaw": car.heading(), "vel": car.linear_velocity, "w": car.angular_velocity, "ok": ok,
		"started": sc.race.started, "lap": sc.lap, "prog": sc.progress_m(it.track), "tp": car.teleports})
	while not _sn.is_empty() and t - float((_sn[0] as Dictionary)["t"]) > SNAP_KEEP:
		_sn.pop_front()

# 这一份能不能回去：①在最近一次过门 0 之后（已出发、圈数没变），②之后没复位 / 挪过车（teleports 没变），③着地、不在水里，④在区域内
static func _snap_ok(s: Dictionary, lap: int, tp: int) -> bool:
	return bool(s["ok"]) and bool(s["started"]) and int(s["lap"]) == lap and int(s["tp"]) == tp

# 选哪一份：先取“至少 back_s 秒前的最新一份”；不合格就往更近的找（最近到 min_s 秒前），还不行再往更早的找（最早到 max_s 秒前）
func undo_pick() -> Dictionary:
	var now := Net.now()
	var sc := it._score()
	if sc == null:
		return {}
	var back := _pf("undo", "back_s", 3.0)
	var lo := _pf("undo", "min_s", 0.5)
	var hi := _pf("undo", "max_s", 5.0)
	var lap := sc.lap
	var tp := it.car.teleports
	var i0 := -1
	for i in range(_sn.size() - 1, -1, -1):
		if now - float((_sn[i] as Dictionary)["t"]) >= back - 0.001:
			i0 = i
			break
	if i0 >= 0 and now - float((_sn[i0] as Dictionary)["t"]) <= hi + 0.001 and _snap_ok(_sn[i0], lap, tp):
		return _sn[i0]
	for i in range(i0 + 1, _sn.size()):
		var sn: Dictionary = _sn[i]
		if now - float(sn["t"]) < lo - 0.001:
			break
		if _snap_ok(sn, lap, tp):
			return sn
	for i in range(i0 - 1, -1, -1):
		var sn2: Dictionary = _sn[i]
		if now - float(sn2["t"]) > hi + 0.001:
			break
		if _snap_ok(sn2, lap, tp):
			return sn2
	return {}

func _undo() -> bool:
	var why := _race_ok("后悔药")
	if why != "":
		return _no(why)
	var car := it.car
	if car.locked or car.cx_frozen or car.cx_no_input or car.cx_hold > 0 or car.ice_t > 0.0:
		return _no("冻住了，不能用后悔药")
	var s := undo_pick()
	if s.is_empty():
		return _no("没有可以回去的地方")
	var sc := it._score()
	var p0 := car.global_position
	var q: Vector3 = s["pos"]
	var vel: Vector3 = s["vel"]
	var w: Vector3 = s["w"]
	# 位置、朝向、速度（× keep_speed）、角速度照那一份；teleport 顺带清掉“一下子的”中招状态（不能给油、打滑、bit2 计时），
	# 持续的负面（钉刺带、缩小、压扁、断电、墨汁、胶水、遥控、粘弹）和随机效果都不动
	car.teleport(q, float(s["yaw"]), vel * _pf("undo", "keep_speed", 1.0), w)
	sc.bank()
	# 门状态、圈数、进度用那一份存的（圈数相同是条件①），b_ref 按回去的位置重新取，回去那一刻进度正好是存的进度（规格14 §1.5 / §1.11）
	var cp := sc.race.cp
	sc.race._put_prog(float(s["prog"]) - float(sc.lap - 1) * cp.route_m, car.global_position, car.teleports)
	it.no_bump_until = Net.now() + 0.6
	it._prev_pos = Vector3.INF
	var cm: Variant = it.main.get("cam") if it.main != null else null
	if cm is Cam:
		(cm as Cam).snap()
	var back := Net.now() - float(s["t"])
	last_undo = s
	_sn.clear()
	_used("undo")
	it._send_use("undo", {"p": Items214._ue(p0), "q": Items214._ue(q)})
	_undo_fx(p0, q, true)
	it.message.emit("后悔药：回到 %.1f 秒前" % back, 1)
	return true

# ------------------------------------------------------------------ 36 子弹头
func _bullet() -> bool:
	var why := _race_ok("子弹头")
	if why != "":
		return _no(why)
	var car := it.car
	if car.it_zip:
		return _no("挂在钢索上")
	var tr := it.track
	tr.query(car.global_position, car.hint)
	if absf(tr.q_lat) > _pf("bullet", "max_off", 40.0):
		return _no("离赛道太远")
	var t := Net.now()
	var dur := _pf("bullet", "dur", 4.0)
	bul_t0 = t
	bul_until = t + dur
	bul_exit = 0.0
	bul_v0 = Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
	# bit5（和幽灵道具同一位、同一个语义，规格14 §8.1）：不和任何车碰撞、免疫一切中招、不捡道具箱。
	# 多给 0.25 秒、到期时 _bullet_end 灭掉：幽灵计时和 bul_until 各按各的时钟，不多给的话最后一帧 bit5 会比子弹头先灭
	car.ghost_t = maxf(car.ghost_t, dur + 0.25)
	car.it_auto = 1
	_used("bullet")
	it._send_use("bullet", {})
	it.message.emit("子弹头！", 1)
	return true

# 自动驾驶：水平车速 ramp_s 秒内升到极速 × speed_k，方向和车头每个物理步直接锁过去（Car._lock_step），竖直照物理。
# 在路附近：方向 = 本车样条位置的切线 + 往中线收的横向速度（最多 lat_v，离中线 0.5 秒收完的那个速度封顶）；
# 不直接瞄“前方 look 米的点”：弯里沿弦走会切进去 R(1 − cos(look / R))（R 100 米切 6 米），规格14 §8.5 的“4 秒内离样条横向 < 2 米”做不到（同 UE）。
# 路外（进度换算的样条位置）：瞄准样条前方 look 米的点、横向偏移以 lat_v 往中线收，把车带回路上。
# 到 dur、或最后一圈离终点线（按进度）< finish_margin 就交还
func _tick_bullet(t: float) -> void:
	var car := it.car
	if bul_until > 0.0:
		var sc := it._score()
		var end := t >= bul_until or sc == null or not sc.race.on
		if not end and sc.laps_total > 0 and sc.lap >= sc.laps_total:
			end = float(sc.laps_total) * sc.route_len(it.track) - sc.progress_m(it.track) < _pf("bullet", "finish_margin", 30.0)
		if end:
			_bullet_end(t, false)
		else:
			var tr := it.track
			tr.query(car.global_position, car.hint)
			var top := float(car.info.get("top", 360.0)) / 3.6 * _pf("bullet", "speed_k", 1.25)
			var k := clampf((t - bul_t0) / maxf(_pf("bullet", "ramp_s", 0.6), 0.05), 0.0, 1.0)
			var v := lerpf(bul_v0, top, k)
			var look := _pf("bullet", "look", 35.0)
			var lat_v := _pf("bullet", "lat_v", 6.0)
			# 在路附近（同 UE ApexCp::NearRoad / Score 的 near：离中线 12 m 内，两个车轮压着路面时 20 m）用最近样条点，路外用进度换算的样条位置
			var near := absf(tr.q_lat) <= RaceGates.NEAR_M or (car.road_wheels >= 2 and absf(tr.q_lat) <= RaceGates.NEAR_ROAD_M)
			if near:
				# 切线 + 横向速度 vlat（q_lat 为正在切线右边，右 = (−dir.z, dir.x)）
				var tg := Vector3(tr.q_dir.x, 0.0, tr.q_dir.y)
				var vlat := clampf(-tr.q_lat / 0.5, -lat_v, lat_v)
				var dv := tg * sqrt(maxf(v * v - vlat * vlat, 0.0)) + Vector3(-tg.z, 0.0, tg.x) * vlat
				car.it_lock_dir = dv.normalized() if dv.length() > 0.01 else Items214._flat(car.global_transform.basis.x)
			else:
				var s_me := sc.race.cp.prog_to_s(sc.progress_m(tr))
				var lat2 := move_toward(tr.q_lat, 0.0, lat_v * look / maxf(v, 5.0))
				var aim := tr.point(s_me + look, lat2)
				var d := Vector3(aim.x - car.global_position.x, 0.0, aim.z - car.global_position.z)
				car.it_lock_dir = d.normalized() if d.length() > 0.5 else Items214._flat(car.global_transform.basis.x)
			car.it_lock_v = v
			stats["bul_v"] = v
			return
	if bul_exit > 0.0:
		if t >= bul_exit:
			bul_exit = 0.0
			car.it_lock_v = 0.0
			if car.it_auto == 1:
				car.it_auto = 0
			car.cx_bleed = true            # 比极速快的按“加速类效果结束”的规则慢慢收回
		else:
			car.it_lock_v = bul_v
			car.it_lock_dir = bul_dir

# 子弹头结束：bit5 灭，之后 exit_s 秒保持车速和方向（不读输入）再交还；now = 冲线时立刻交还
func _bullet_end(t: float, now: bool) -> void:
	if bul_until <= 0.0 and bul_exit <= 0.0:
		return
	var car := it.car
	if bul_until > 0.0:
		bul_v = Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
		bul_dir = Items214._flat(car.global_transform.basis.x)
		car.ghost_t = 0.0
	bul_until = 0.0
	bul_exit = t + _pf("bullet", "exit_s", 0.5)
	_st("bul_end")
	if now:
		bul_exit = 0.0
		car.it_lock_v = 0.0
		if car.it_auto == 1:
			car.it_auto = 0
		car.cx_bleed = true

# ------------------------------------------------------------------ 37 滑索
# 终点 T：车中心上方 hang 米的起点 A 往“下一个该过的门”的门中心 G（高度取 G 的路面 + hang）连直线，T 在线上离 G 水平还有 stop_m 米处，
# 但离 A 最多 max_m 米。|CT| < min_m、沿线挡住、出了比赛区域、落点在深水里都不能用
func zip_plan() -> Dictionary:
	var sc := it._score()
	var car := it.car
	var cp := sc.race.cp
	var c := car.global_position
	var g := cp.gp[sc.race.next]
	var hang := _pf("zipline", "hang", 4.0)
	var a := c + Vector3(0, hang, 0)
	var gb := Vector3(g.x, x._gy(g, 8.0, 60.0) + hang, g.z)
	var hd := Vector2(gb.x - a.x, gb.z - a.z).length()
	var stop := _pf("zipline", "stop_m", 25.0)
	if hd <= stop + 0.5:
		return {"why": "下一个检查点太近了"}
	var tp := a.lerp(gb, (hd - stop) / hd)
	var mx := _pf("zipline", "max_m", 220.0)
	if a.distance_to(tp) > mx:
		tp = a + (tp - a).normalized() * mx
	if c.distance_to(tp) < _pf("zipline", "min_m", 40.0):
		return {"why": "下一个检查点太近了"}
	var why := _zip_clear(c, a, tp, cp)
	if why != "":
		return {"why": why}
	return {"why": "", "c": c, "a": a, "b": tp, "g": g}

func _zip_clear(c: Vector3, a: Vector3, b: Vector3, cp: Checkpoints) -> String:
	if x._ray(c + Vector3(0, 0.6, 0), a).is_finite():
		return "上面有东西挡着"
	var step := maxf(_pf("zipline", "check_step", 10.0), 2.0)
	var clear := _pf("zipline", "clear", 1.5)
	var n := maxi(1, ceili(a.distance_to(b) / step))
	var prev := a
	for i in n + 1:
		var q := a.lerp(b, float(i) / float(n))
		if cp.out_m(q) > 0.0:
			return "钢索出了比赛区域"
		if i > 0 and x._ray(prev, q).is_finite():
			return "前面有山挡着"
		if x._ray(q, q - Vector3(0, clear, 0)).is_finite():
			return "前面有山挡着"
		prev = q
	# 落点：终点正下方的地面不在深水里（干区里不算水）
	var gy := x._gy(b, 1.0, 80.0)
	if cp.has_water and gy < cp.water_y - 0.5 and not cp.in_dry(Vector3(b.x, gy + 0.5, b.z)):
		return "落点在水里"
	return ""

func _zipline() -> bool:
	var why := _race_ok("滑索")
	if why != "":
		return _no(why)
	var car := it.car
	if car.locked or car.cx_frozen or car.cx_hold > 0 or car.ice_t > 0.0:
		return _no("冻住了，不能用滑索")
	if bul_until > 0.0:
		return _no("子弹头还没结束")
	var pl := zip_plan()
	if String(pl["why"]) != "":
		return _no(String(pl["why"]))
	zip_c = pl["c"]
	zip_a = pl["a"]
	zip_b = pl["b"]
	zip_t0 = Net.now()
	zip_v = maxf(Vector2(car.linear_velocity.x, car.linear_velocity.z).length(), float(car.info.get("top", 360.0)) / 3.6 * _pf("zipline", "speed_k", 0.85))
	zip_on = true
	zip_end = false
	zip_tp = car.teleports
	car.it_zip = true
	car.it_zip_v = Vector3.ZERO
	car.it_zip_roll = 0.0
	car.it_zip_pitch = 0.0
	car.it_zip_yaw = 0.0
	car.it_auto = 2
	_used("zipline")
	var fields := {"p": Items214._ue(zip_c), "q": Items214._ue(zip_b)}
	var net: Net = it.net
	if net != null and net.active() and bool(net.room.get("zipline_glitch", false)):
		fields["seed"] = randi_range(0, 1)
		if OS.is_debug_build() and "--zipline-glitch" in OS.get_cmdline_user_args():
			fields["seed"] = 1
	var event: Dictionary = it._send_use("zipline", fields)
	zip_glitch_id = int(event.get("id", 0)) if int(fields.get("seed", 0)) == 1 else 0
	it.message.emit("滑索！", 1)
	return true

# 每个物理帧：lift_s 秒把车从 C 提到钢索起点 A，然后沿 A→T 以 zip_v 匀速滑（Car._zip_step：不受重力、不读输入）。
# 速度按“下一个物理步结束时该在哪”算，误差下一步就补回来。到 T 松开：速度 = zip_v × 钢索的水平方向、竖直 0，自己掉下去
func _tick_zip(dt: float, t: float) -> void:
	if not zip_on:
		return
	var car := it.car
	if not car.it_zip or car.teleports != zip_tp:
		_zip_stop(false)                  # 中招脱钩（Car 在中招时清 it_zip）、中途复位 / 被挪车
		return
	if zip_end:
		_zip_stop(true)
		return
	var lift := maxf(_pf("zipline", "lift_s", 0.3), 0.05)
	var age := t - zip_t0 + dt
	var want: Vector3
	var L := zip_a.distance_to(zip_b)
	if age < lift:
		want = zip_c.lerp(zip_a, age / lift)
	else:
		var glide_age := age - lift
		var d := glide_age * zip_v
		if zip_glitch_id > 0:
			if d >= L * 0.75:
				var ref := zip_glitch_id
				var hd := Items214._flat(zip_b - zip_a)
				var side := hd.cross(Vector3.UP)
				_zip_stop(false)
				car.linear_velocity = (hd * 0.32 + side * 0.60) * zip_v + Vector3.UP * 26.5
				car.angular_velocity = hd * 10.0 + side * 3.0
				if it.net != null:
					it.net.send_item("zip_eject", {"ref": ref})
				return
			car.it_zip_roll = sin(glide_age * 83.0) * deg_to_rad(100.0)
			car.it_zip_pitch = sin(glide_age * 57.0 + 1.0) * deg_to_rad(43.0)
			car.it_zip_yaw = sin(glide_age * 41.0) * deg_to_rad(35.0)
		if d >= L:
			want = zip_b
			zip_end = true
		else:
			want = zip_a + (zip_b - zip_a) * (d / maxf(L, 0.01))
	var v := (want - car.global_position) / maxf(dt, 0.001)
	car.it_zip_v = v.limit_length(maxf(zip_v * 2.0, 30.0))
	if randf() < 0.5 and it.fx != null:
		var top := car.visual_xf().origin + Vector3(0, x.fx._car_h(x._me()) + 0.5, 0)
		it.fx.spark(top, Vector3(randf_range(-2, 2), randf_range(0, 2), randf_range(-2, 2)) - Items214._flat(zip_b - zip_a) * 6.0, Color(1.0, 0.75, 0.3), 0.18, 0.35)

func _zip_stop(arrived: bool) -> void:
	zip_on = false
	zip_end = false
	zip_glitch_id = 0
	var car := it.car
	car.it_zip_roll = 0.0
	car.it_zip_pitch = 0.0
	car.it_zip_yaw = 0.0
	car.it_zip = false
	car.it_zip_v = Vector3.ZERO
	if car.it_auto == 2:
		car.it_auto = 0
	if arrived:
		zip_release = car.global_position
		car.linear_velocity = Items214._flat(zip_b - zip_a) * zip_v
		_st("zip_land")
	else:
		_st("zip_drop")
		it.message.emit("脱钩了！", 2)

# ------------------------------------------------------------------ 38 全地形
func _allterrain() -> bool:
	var car := it.car
	at_until = Net.now() + _pf("allterrain", "dur", 12.0)
	at_warned = false
	car.at_on = true
	car.at_grip = _pf("allterrain", "grip", 1.1)
	car.water_top_it = _pf("allterrain", "water_top", 0.9)
	car.it_wheel_k = _pf("allterrain", "wheel", 1.35)
	_used("allterrain")
	it._send_use("allterrain", {})
	it.message.emit("全地形 %d 秒：越野不减速，还能在水上开" % int(_pf("allterrain", "dur", 12.0)), 1)
	return true

func _tick_at(t: float) -> void:
	if at_until <= 0.0:
		return
	if t >= at_until:
		_at_end()
		return
	if not at_warned and at_until - t <= _pf("allterrain", "warn_s", 3.0) and it.car.water_wheels > 0:
		at_warned = true
		it.message.emit("全地形快没了，赶紧上岸", 2)

# 结束：在水里就照规格14 §1.7 落水（Car 的水面支撑关掉，RaceArea 照常判）
func _at_end() -> void:
	if at_until <= 0.0:
		return
	at_until = 0.0
	var car := it.car
	car.at_on = false
	car.water_top_it = 0.0
	car.it_wheel_k = 1.0
	_st("at_end")

# ------------------------------------------------------------------ 画面
func _build() -> void:
	var f := x.fx
	var body_mesh := CylinderMesh.new()
	body_mesh.top_radius = 0.85
	body_mesh.bottom_radius = 0.85
	body_mesh.height = 3.0
	body_mesh.radial_segments = 16
	var nose_mesh := CylinderMesh.new()
	nose_mesh.top_radius = 0.0
	nose_mesh.bottom_radius = 0.85
	nose_mesh.height = 1.4
	nose_mesh.radial_segments = 16
	var flame_mesh := CylinderMesh.new()
	flame_mesh.top_radius = 0.6
	flame_mesh.bottom_radius = 0.0
	flame_mesh.height = 2.2
	flame_mesh.radial_segments = 10
	flame_mesh.cap_top = false
	flame_mesh.cap_bottom = false
	var m_body := ItemFx214._std(Color(0.05, 0.05, 0.06), 0.9, 0.22)
	var m_eye := f._glow_mat(Color(1.0, 0.08, 0.04), 1.2)
	var m_flame := f._add_mat(Color(1.0, 0.45, 0.12), 1)
	var along := Basis(Vector3.BACK, -PI * 0.5)    # 圆柱的 +Y 转到车头 +X
	for i in SLOTS:
		var root := Node3D.new()
		root.visible = false
		add_child(root)
		var b := f._mi(body_mesh, m_body)
		b.transform = Transform3D(along, Vector3.ZERO)
		root.add_child(b)
		var nz := f._mi(nose_mesh, m_body)
		nz.transform = Transform3D(along, Vector3(2.2, 0.0, 0.0))
		root.add_child(nz)
		for sd in [-1.0, 1.0]:
			var e := f._mi(f._sphere, m_eye)
			e.transform = Transform3D(Basis.from_scale(Vector3.ONE * 0.17), Vector3(1.45, 0.42, 0.38 * sd))
			root.add_child(e)
		var fl := f._mi(flame_mesh, m_flame)
		fl.transform = Transform3D(along, Vector3(-2.6, 0.0, 0.0))
		fl.name = "Flame"
		root.add_child(fl)
		_bul_nodes.append(root)
	var m_cable := ItemFx214._std(Color(0.16, 0.16, 0.18), 0.8, 0.35)
	var m_post := ItemFx214._std(Color(0.55, 0.42, 0.2), 0.1, 0.8)
	var m_pul := ItemFx214._std(Color(0.7, 0.7, 0.75), 0.9, 0.3)
	for i in SLOTS:
		var cab := f._mi(f._cyl, m_cable)
		var pa := f._mi(f._cyl, m_post)
		var pb := f._mi(f._cyl, m_post)
		var pu := f._mi(f._cyl, m_pul)
		for n in [cab, pa, pb, pu]:
			(n as Node3D).visible = false
			add_child(n)
		_zip_nodes.append({"cable": cab, "post_a": pa, "post_b": pb, "pulley": pu})
	for i in TRAILS:
		var mt := f._add_mat(UNDO_COL, 1)
		var n2 := f._mi(f._cyl, mt)
		n2.visible = false
		add_child(n2)
		_trails.append({"n": n2, "mat": mt, "t0": -1e9})
	_layer = CanvasLayer.new()
	_layer.layer = 3
	add_child(_layer)
	_rewind = ColorRect.new()
	_rewind.color = Color(UNDO_COL.r, UNDO_COL.g, UNDO_COL.b, 0.0)
	_rewind.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_rewind.set_anchors_preset(Control.PRESET_FULL_RECT)
	_rewind.visible = false
	_layer.add_child(_rewind)

# 后悔药：两处各一团紫色闪光，中间一条倒带光迹；自己的屏幕倒带 0.4 秒
func _undo_fx(p: Vector3, q: Vector3, own: bool) -> void:
	var ifx := it.fx
	if ifx != null:
		ifx.flash(p + Vector3(0, 0.8, 0), UNDO_COL, 4.0, 0.6)
		ifx.flash(q + Vector3(0, 0.8, 0), UNDO_COL, 4.0, 0.6)
	for tr in _trails:
		var td: Dictionary = tr
		if not (td["n"] as Node3D).visible:
			ItemFx214._seg(td["n"], p + Vector3(0, 0.8, 0), q + Vector3(0, 0.8, 0), 0.25)
			td["t0"] = Net.now()
			break
	if own:
		_rw_t = Net.now()
	it._sfx("SFX_UI_ComboUp", -4.0, 0.55)

func _process(dt: float) -> void:
	if x == null or it == null or it.car == null:
		return
	var t := Net.now()
	_bullets_frame()
	_zips_frame()
	_at_frame(dt)
	for tr in _trails:
		var td: Dictionary = tr
		var n: Node3D = td["n"]
		if n.visible:
			var a := 1.0 - (t - float(td["t0"])) / 0.6
			if a <= 0.0:
				n.visible = false
			else:
				(td["mat"] as ShaderMaterial).set_shader_parameter("a", a)
	var rk := 1.0 - (t - _rw_t) / 0.4
	if rk > 0.0:
		_rewind.visible = true
		_rewind.color = Color(UNDO_COL.r, UNDO_COL.g, UNDO_COL.b, 0.35 * rk)
	elif _rewind.visible:
		_rewind.visible = false

# 子弹：自己在子弹头里（dur + 交还的 0.5 秒）、别人收到 use bullet 7 秒内带 bit5；车模藏起来
func _bullets_frame() -> void:
	var me := x._me()
	var used := {}
	var car := it.car
	if bul_until > 0.0 or bul_exit > 0.0:
		used[me] = car.visual_xf()
		if car.vis != null and car.vis.visible:
			car.vis.visible = false
	for s in bul_by:
		var sl := int(s)
		if sl == me:
			continue
		var pz := x._pup(sl)
		if pz == null or not pz.visible:
			continue
		var ri := x.rec_info(sl)
		if bool(ri.get("ok", false)) and (int(ri["fx"]) & 32) == 0:
			continue
		used[sl] = pz.global_transform
		if pz.vis.visible:
			pz.vis.visible = false
		_bul_hid[sl] = true
	for s in _bul_hid.keys():
		if not used.has(s):
			var pz2 := x._pup(int(s))
			if pz2 != null:
				pz2.vis.visible = true
			_bul_hid.erase(s)
	for i in SLOTS:
		var n: Node3D = _bul_nodes[i]
		if used.has(i):
			var xf: Transform3D = used[i]
			var h := x.fx._car_h(i)
			n.global_transform = Transform3D(xf.basis.orthonormalized(), xf.origin + xf.basis.y.normalized() * (h * 0.5 + 0.1))
			n.visible = true
			var fl := n.get_node_or_null("Flame") as Node3D
			if fl != null:
				fl.scale = Vector3.ONE * (0.8 + 0.4 * randf())
		elif n.visible:
			n.visible = false
	if used.has(me):
		_own_hidden = true
	elif _own_hidden:
		_own_hidden = false
		if car.vis != null:
			car.vis.visible = true

# 画成子弹、藏起来的傀儡全部还原（stop）
func _unhide_all() -> void:
	for s in _bul_hid.keys():
		var pz := x._pup(int(s))
		if pz != null and pz.vis != null:
			pz.vis.visible = true
	_bul_hid.clear()

# 钢索：自己的从起点到终点（两头各一根小桩），滑轮挂在车顶；别人的按转发的 use 画到到期
func _zips_frame() -> void:
	var me := x._me()
	var cables := {}
	if zip_on:
		cables[me] = [zip_a, zip_b]
	for s in zip_by:
		if int(s) != me:
			var z: Array = zip_by[s]
			cables[int(s)] = [z[0], z[1]]
	for i in SLOTS:
		var zn: Dictionary = _zip_nodes[i]
		if not cables.has(i):
			if (zn["cable"] as Node3D).visible:
				for k in ["cable", "post_a", "post_b", "pulley"]:
					(zn[k] as Node3D).visible = false
			continue
		var ab: Array = cables[i]
		var a: Vector3 = ab[0]
		var b: Vector3 = ab[1]
		ItemFx214._seg(zn["cable"], a, b, 0.05)
		var ga := x._gy(a, 0.0, 20.0)
		var gb := x._gy(b, 0.0, 40.0)
		ItemFx214._seg(zn["post_a"], Vector3(a.x, ga, a.z), a + Vector3(0, 0.6, 0), 0.12)
		ItemFx214._seg(zn["post_b"], Vector3(b.x, minf(gb, b.y - 0.5), b.z), b + Vector3(0, 0.6, 0), 0.12)
		var xf := x.fx._vis_xf(i)
		if xf.origin.is_finite():
			var top := xf.origin + Vector3(0, x.fx._car_h(i) + 0.4, 0)
			var dir := Items214._flat(b - a)
			ItemFx214._seg(zn["pulley"], top - Vector3(dir.z, 0, -dir.x) * 0.08, top + Vector3(dir.z, 0, -dir.x) * 0.08, 0.28)
		else:
			(zn["pulley"] as Node3D).visible = false

# 全地形：别人的轮子放大（自己的 Car.it_wheel_k）；越野甩泥、水上甩水
func _at_frame(dt: float) -> void:
	var me := x._me()
	var t := Net.now()
	for s in at_by:
		var sl := int(s)
		if sl == me:
			continue
		var pz := x._pup(sl)
		if pz != null:
			pz.it_wheels(_pf("allterrain", "wheel", 1.35))
			_at_pz[sl] = true
	for s in _at_pz.keys():
		if not at_by.has(s):
			var pz2 := x._pup(int(s))
			if pz2 != null:
				pz2.it_wheels(1.0)
			_at_pz.erase(s)
	_spray_t += dt
	if _spray_t < 0.05:
		return
	_spray_t = 0.0
	var ifx := it.fx
	if ifx == null:
		return
	var cp: Checkpoints = it.track.cp if it.track != null else null
	if at_until > t:
		var car := it.car
		if car.speed > 4.0 and car.grounded > 0:
			var col := Color(0.75, 0.88, 1.0) if car.water_wheels > 0 else Color(0.32, 0.22, 0.12)
			_spray(ifx, car.visual_xf(), car.linear_velocity, col)
	for s in _at_pz:
		var pz3 := x._pup(int(s))
		if pz3 == null or Vector2(pz3.vel.x, pz3.vel.z).length() < 6.0:
			continue
		var wet := cp != null and cp.has_water and absf(pz3.global_position.y - cp.water_y) < 1.0
		_spray(ifx, pz3.global_transform, pz3.vel, Color(0.75, 0.88, 1.0) if wet else Color(0.32, 0.22, 0.12))

func _spray(ifx: ItemFx, xf: Transform3D, vel: Vector3, col: Color) -> void:
	var back := xf.origin - xf.basis.x.normalized() * 1.8 + Vector3(0, 0.3, 0)
	for sd in [-1.0, 1.0]:
		var p := back + xf.basis.z.normalized() * (0.9 * float(sd))
		ifx.spark(p, -vel * 0.15 + Vector3(randf_range(-1.5, 1.5), randf_range(2.0, 4.5), randf_range(-1.5, 1.5)), col, 0.22, 0.5)
