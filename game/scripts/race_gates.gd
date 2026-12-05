class_name RaceGates
extends RefCounted
# 自己这辆车的检查点状态（规格14 §1.3–§1.6、§1.9、§1.11、§1.13；各端只判自己的车）。Score 持有一份（score.race）：
# 竞速模式（score.laps_total > 0）、不是游乐场、这张图有门（Track.cp，K ≥ 2）时 on。每个物理帧 Score.update 调 step()；
# 复位（main.reset_car / 自动复位）：还没出发调 put()，出发后放到最近的赛道点再调 keep()（规格15 §3：进度不变）。挪车（瞬移、时光弹、tp_fwd / tp_back、黑洞……）先 warp_s() 算位置、
# 放好车后 warp_done()，swap 放好车后 take_over()：进度接着算（§1.5，按目标进度 p* 反推 b_ref，挪完那一刻进度正好是 p*）。
# 车中心 = 车辆记录里的位置（Godot car.global_position，车底中心）。门的个数、位置全看数据（K 个门，线门 / 点区都支持）。

const NONE := 0
const START := 1        # 第一次过门 0：出发
const GATE := 2         # 过了门 1 … K−1
const LAP := 3          # 过完门 1 … K−1 后再过门 0：完成一圈
const EARLY := 4        # 门 0 还不是下一个门就过了终点线（没碰到折返点 / 漏了门）：这圈不算，HUD 提示
const SHORT := 5        # 这一圈不到 15 秒：不算（保留原来的保护），门 0 还是下一个门
const NEAR_M := 12.0          # §1.9 / §1.10：离中线 12 m 以内算在路上
const NEAR_ROAD_M := 20.0     # 车轮压在路面上时放宽到 20 m（黑潮的样条在发夹里最多偏离路面中线 8 m：8 + 路面半宽 11.6）
const WRONG_DEG := 120.0      # §1.9 越野：速度方向和“车 → 下一个门中心”夹角 > 120°
const WRONG_HOLD := 1.0       # 连续 1 秒以上才显示
const WRONG_KMH := 18.0       # 逆行的车速阈值（两端统一成 UE 的 18 km/h）
const MISS_M := 60.0          # §1.13：样条位置已经超过下一个门 60 m 以上、门还没过 = 错过
const EDGE_M := 30.0          # §1.11：挪车不跨门 0：往前最远门 0 前 30 m，往后最远门 0 后 30 m
const SWAP_LINE_M := 40.0     # §1.11：swap 离门 0（进度按圈取模）40 m 内取消
const START_AHEAD_M := 60.0   # 开始时车已经在门 0 前面（数据不对，门 0 应该在所有发车格前面）：60 m 内、门宽以内当作已经出发
# 挪车 / swap 之后进度接着算（规格14 §1.5，三端一样）：目标进度 p*（挪车 = 新样条位置换算的进度，swap = 对方的进度）定最后过的门 k，
# b_ref = b / (1 − (p* − 圈偏移 − R_k) / seg_k)，分母小于 KEEP_MIN_DEN 按它算（b_ref 至少 1 m）。复位回门照旧 R_k。
# false = 规格最初的写法（b_ref 取新位置的 b，进度掉回 R_k；门少、段长时名次掉一大截），只留着对照
const WARP_KEEP_PROGRESS := true
const KEEP_MIN_DEN := 0.05

var cp: Checkpoints = null
var on := false
var started := false
var last := 0                 # k：最后过的门
var next := 0                 # n：下一个门（门 K 就是门 0）
var b_ref := 1.0
var pos := Vector3.INF        # 车中心（上一个物理步；进度按它算，也是过门判定的 P0）
var _tp := -1                 # 上一步的 car.teleports：复位 / 挪车 / 摆车之后，那一步的位移不算过门
var wrong_t := 0.0
var miss := false             # 错过门（HUD）
var events := 0               # 过门次数（测试看）
var early_ms := -1000000      # 最近一次“门 0 还不是下一个门就过了终点线”的时刻（Time.get_ticks_msec，HUD 提示用）

# 一局开始（Score.race_check）：还没出发，下一个门是门 0
func begin(c: Checkpoints, p: Vector3, teleports: int) -> void:
	cp = c
	on = c != null and c.k >= 2
	started = false
	last = 0
	next = 0
	pos = p
	_tp = teleports
	b_ref = 1.0
	wrong_t = 0.0
	miss = false
	early_ms = -1000000
	if on and cp.gzone[0] == 0:
		var a := cp.along(0, p)
		if a >= 0.0 and a <= START_AHEAD_M and absf(cp.lateral(0, p)) <= cp.ghw[0]:
			_set_gate(0, true, p)

func _set_gate(g: int, st: bool, p: Vector3) -> void:
	started = st
	last = g if st else 0
	next = (g + 1) % cp.k if st else 0
	pos = p
	b_ref = maxf(cp.gap(next, p), 1.0)

# 每个物理步（Score.update）：p = 车中心，teleports = car.teleports，lap_ok = 这一圈已经超过 15 秒。返回事件（NONE / START / GATE / LAP / EARLY / SHORT）
func step(p: Vector3, teleports: int, lap_ok: bool) -> int:
	if not on:
		return NONE
	if teleports != _tp or not pos.is_finite():
		_tp = teleports
		pos = p
		return NONE
	var p0 := pos
	pos = p
	if cp.passed(next, p0, p):
		if not started:
			_set_gate(0, true, p)
			events += 1
			return START
		if next == 0:
			if not lap_ok:
				return SHORT
			_set_gate(0, true, p)
			events += 1
			return LAP
		_set_gate(next, true, p)
		events += 1
		return GATE
	if started and next != 0 and cp.gzone[0] == 0 and cp.passed(0, p0, p):
		early_ms = Time.get_ticks_msec()
		return EARLY
	return NONE

# 比赛进度（§1.5，路线米）。还没出发：−（到门 0 的水平距离）；出发后 (圈 − 1) × L_route + R_k + seg_k × clamp(1 − b / b_ref, 0, 1)
func progress(lap: int) -> float:
	if not on or not pos.is_finite():
		return 0.0
	if not started:
		return -cp.gap(0, pos)
	var b := cp.gap(next, pos)
	var f := clampf(1.0 - b / maxf(b_ref, 1.0), 0.0, 1.0)
	return float(lap - 1) * cp.route_m + cp.R[last] + cp.seg[last] * f

# 复位 / 摆车之后：最后过的门是 g（st = 已出发），车中心 p，b_ref 按这里重新取
func put(g: int, st: bool, p: Vector3, teleports: int) -> void:
	if not on:
		return
	_set_gate(clampi(g, 0, cp.k - 1), st, p)
	_tp = teleports
	wrong_t = 0.0
	miss = false

# 挪车（§1.11）：从自己的进度换成的样条位置往前（dist > 0）/ 往后挪 dist 米（本端样条米），不跨门 0。返回新的样条位置
func warp_s(dist: float) -> float:
	var s_cur := cp.prog_to_s(progress(1))
	var u := cp.u_of(s_cur)
	var lo := minf(u, EDGE_M)               # 往后最远门 0 后 30 m（已经在那之内就不再往后）
	var hi := maxf(u, cp.L - EDGE_M)        # 往前最远门 0 前 30 m
	if not started:
		u -= cp.L                           # 还没出发：在门 0 后面
		lo = minf(u, -cp.L + EDGE_M)
		hi = maxf(u, -EDGE_M)
	return fposmod(cp.gs[0] + clampf(u + dist, lo, hi), cp.L)

# 挪车放好之后：按新位置重算门的状态（往前越过的门记为已过，往后退到哪个门之前就从那个门重新算）；
# 进度接着算（§1.5）：目标进度 p* = 新样条位置换算的进度（这一圈里的路线米），按它反推 b_ref
func warp_done(s_new: float, p: Vector3, teleports: int) -> void:
	if not on:
		return
	if not started:
		put(0, false, p, teleports)
		return
	if WARP_KEEP_PROGRESS:
		_put_prog(cp.s_to_prog(s_new, 1), p, teleports)
	else:
		put(cp.gate_at_u(cp.u_of(s_new)), true, p, teleports)

# 已出发、这一圈里的目标进度是 lp（路线米，不含圈偏移）：按 lp 定最后过的门 k（R_k ≤ lp 的最后一个门），
# 反推 b_ref = b / (1 − (lp − R_k) / seg_k)（分母小于 KEEP_MIN_DEN 按它算，b_ref 至少 1 m），这一刻的进度正好是 lp（§1.5）
func _put_prog(lp: float, p: Vector3, teleports: int) -> void:
	var l := clampf(lp, 0.0, cp.route_m)
	var g := cp.seg_of(l)
	put(g, true, p, teleports)
	var den := maxf(1.0 - (l - cp.R[g]) / cp.seg[g], KEEP_MIN_DEN)
	b_ref = maxf(cp.gap(next, p) / den, 1.0)

# 竞速复位之后（规格15 §3，v2.15）：车已经放到最近的赛道点；进度不变——lp = 复位前这一圈里的进度（progress(1)），
# 按它定最后过的门、反推 b_ref（同挪车 §1.5），复位不会跨门、进度也不跳
func keep(lp: float, p: Vector3, teleports: int) -> void:
	if not on or not started:
		return
	_put_prog(lp, p, teleports)

# swap（§1.11）：车已经放到对方的位置；接过对方的比赛状态（他车辆记录里的圈数和进度，按 R_k 算出他最后过的门），
# 进度接着对方的进度算（§1.5：p* = 对方的进度）
func take_over(o_prog: float, o_lap: int, p: Vector3, teleports: int) -> void:
	if not on:
		return
	var lp := o_prog - float(maxi(o_lap, 1) - 1) * cp.route_m
	if lp < 0.0:
		put(0, false, p, teleports)
		return
	if WARP_KEEP_PROGRESS:
		_put_prog(lp, p, teleports)
	else:
		put(cp.seg_of(minf(lp, cp.route_m)), true, p, teleports)

# swap 的取消条件：进度按圈取模离门 0 不到 40 m
func near_line(prog: float) -> bool:
	if cp == null or cp.route_m <= 0.0:
		return false
	var x := fposmod(prog, cp.route_m)
	return x < SWAP_LINE_M or x > cp.route_m - SWAP_LINE_M

# 测试 / 联机测试摆车用：车放在 p（样条位置 ss）时，当作沿赛道正常开到这里（已出发、过了这之前的门），进度 = ss 换算的进度
func sync_at(ss: float, p: Vector3, teleports: int) -> void:
	if not on:
		return
	_put_prog(cp.s_to_prog(ss, 1), p, teleports)

# §1.9 逆行（竞速模式）：在路附近按样条切线判（tan_wrong）；越野时速度方向和“车 → 下一个门中心”夹角 > 120°，连续 1 秒以上才算
func wrong_way(dt: float, near: bool, tan_wrong: bool, p: Vector3, vel: Vector3, kmh: float) -> bool:
	if near or not on:
		wrong_t = 0.0
		return tan_wrong
	var c := cp.gp[next]
	var to := Vector2(c.x - p.x, c.z - p.z)
	var v := Vector2(vel.x, vel.z)
	var bad := kmh > WRONG_KMH and to.length() > 1.0 and v.length() > 0.5 and absf(v.angle_to(to)) > deg_to_rad(WRONG_DEG)
	wrong_t = wrong_t + dt if bad else 0.0
	return wrong_t > WRONG_HOLD

# §1.13 错过门：车的样条位置（最近样条点）沿样条已经过了下一个门 60 m 以上而门还没过。只在路附近判（抄近路时最近样条点会在路段间跳）。
# 按“最后过的门 → 下一个门”这一段算：车在这段之后、离下一个门不到剩下那段弧的一半才算错过（再往后是倒着开回了最后过的门后面，归逆行）。
# 规格原文是“进度换算的样条位置”，但进度在过门前封顶在下一个门上，按它永远到不了门后 60 m，所以用最近样条点
func check_miss(q_s: float, near: bool) -> void:
	if not on or not near or cp.L <= 0.0:
		miss = false
		return
	var u := cp.u_of(q_s)
	if not started:
		# 还没出发：车在门 0 后面；沿样条过了门 0 位置 60 m 以上（半圈以内）还没过门 0 = 错过
		miss = wrapf(u, -cp.L * 0.5, cp.L * 0.5) > MISS_M
		return
	var u0 := cp.gu[last]
	var seg_u := (cp.gu[next] if next != 0 else cp.L) - u0
	var past := fposmod(u - u0, cp.L) - seg_u
	miss = past > MISS_M and past < (cp.L - seg_u) * 0.5

# 竞速复位用（规格15 §3，v2.15 第二版）：样条位置 q_s 沿样条从最后过的门量，已经到了下一个门前 guard_m 以内或过了它（不到剩下那段弧的一半）。
# 复位放到这种地方：门没过、这圈要多开一整圈；进度按到下一个门的距离算、b_ref 只剩几米，下一圈开到门前几米进度一下涨几百米，被判“进度异常”
func near_or_past_next(q_s: float, guard_m: float) -> bool:
	if not on or not started or cp.L <= 0.0:
		return false
	var u0 := cp.gu[last]
	var seg_u := (cp.gu[next] if next != 0 else cp.L) - u0
	var past := fposmod(cp.u_of(q_s) - u0, cp.L) - seg_u
	return past > -guard_m and past < (cp.L - seg_u) * 0.5

# HUD：下一个门的中心、离它多远（到门线段 / 点区边的水平距离）
func next_pos() -> Vector3:
	return cp.gp[next] if on else Vector3.INF

func next_gap() -> float:
	return cp.gap(next, pos) if on and pos.is_finite() else 0.0
