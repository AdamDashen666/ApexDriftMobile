class_name Checkpoints
extends RefCounted
# 检查点表（规格14 §1.2）：res://assets/data/checkpoints.json = UE 工程 Tools/net/checkpoints.json 的副本（三端同一份数据，改一处两处一起改）。
# 坐标 UE (x, y, z) → Godot (x, z, y)，方向 d 同样换算。门的位置、个数一律从数据来，代码里不写死（K 个门，线门 / 点区都支持）。
# 门有两种（§1.2）：线门（kind 省略或 "line"：p 中心、d 行进方向、hw 半宽）和点区（kind "zone"：p 中心、r 水平半径，hidden 不画门）。
# zlo / zhi 是相对 p 高度的竖直范围。v2.14 正式数据每张竞速图只有门 0 终点门 + 门 1 不画门的折返点；游乐场没有门（K = 0），只有区域 / 水面 / 掉落高度。
# main.load_map 时 for_map(地图 id, 本端样条) 建一份挂到 Track.cp：把门对到本端样条上（s_k，§1.11）、算 R_k / seg_k。

const PATH := "res://assets/data/checkpoints.json"
const MATCH_M := 60.0           # §1.11：在 s × 本端样条长 / UE 样条长 附近 ±60 m 找最近的样条点
const PLACE_GAP := 5.0          # §1.11：赛道机关落进 no_place 区间就顺延到区间末端 + 5 m

static var _data: Dictionary = {}
static var _read := false

var map_id := ""
var k := 0                          # 门数 K（0 = 没有门：游乐场 / 数据里没有这张图的门）
var gp := PackedVector3Array()      # 门中心 p（Godot）
var gd := PackedVector2Array()      # 行进方向 d（Godot x, z）；点区按本端样条切线补一个（复位朝向用）
var gl := PackedVector2Array()      # 横向 l = d 的右边
var ghw := PackedFloat32Array()     # 线门半宽 hw
var gr := PackedFloat32Array()      # 点区半径 r（线门 0）
var gzone := PackedByteArray()      # 1 = 点区
var ghide := PackedByteArray()      # 1 = 不画三维门标（hidden 的点区）
var gzlo := PackedFloat32Array()
var gzhi := PackedFloat32Array()
var gs_ue := PackedFloat32Array()   # 门在 UE 样条上的距离（米）
var gs := PackedFloat32Array()      # 对到本端样条上的位置 s_k
var gu := PackedFloat32Array()      # 从门 0 沿本端样条往前量到门 k 的距离 u_k（u_0 = 0，往后不减）
var R := PackedFloat32Array()       # R_k：门中心折线从门 0 到门 k 的长度（水平）
var seg := PackedFloat32Array()     # seg_k：门 k → 门 k+1 的水平直线距离（门 K 就是门 0）
var route_m := 0.0                  # L_route（赛道长一律用它：进度、反作弊进度检查、冲线进度）
var min_m := 0.0                    # L_min（只给成绩下限用）
var spline_ue := 0.0                # UE 样条长（§1.11 换算）
var item_gates: Array = []          # 道具箱放在哪三个门的样条位置上（没有 = 照 v2.13 放在样条 20 / 50 / 80%）
var area := PackedVector2Array()    # 比赛区域（Godot x, z）
var hard_m := 40.0
var has_water := false
var water_y := 0.0
var floor_y := -1.0e9
var dry: Array = []                 # 干区 [{"poly": PackedVector2Array, "lo": y, "hi": y}]（绝对高度，Godot y = UE z）
var no_place: Array = []            # 不许摆赛道机关的区间 [Vector2(s0, s1)]：本端样条米（已按“本端样条长 / UE 样条长”换算）
var L := 0.0                        # 本端样条长

static func raw() -> Dictionary:
	if not _read:
		_read = true
		var f := FileAccess.open(PATH, FileAccess.READ)
		if f != null:
			var j: Variant = JSON.parse_string(f.get_as_text())
			if j is Dictionary:
				_data = j
		if _data.is_empty():
			push_warning("缺检查点数据 " + PATH)
	return _data

# 这张图的检查点（数据里没有这张图返回 null）
static func for_map(id: String, tr: Track) -> Checkpoints:
	var maps: Variant = raw().get("maps", {})
	if not (maps is Dictionary) or not (maps as Dictionary).has(id):
		return null
	var m: Variant = (maps as Dictionary)[id]
	if not (m is Dictionary):
		return null
	return from_dict(id, m, tr)

# 按一张图的数据建（同 checkpoints.json 里 maps.<图> 的格式；测试也用它造门）
static func from_dict(id: String, m: Dictionary, tr: Track) -> Checkpoints:
	var c := Checkpoints.new()
	c._setup(id, m, tr)
	return c

static func _num(v: Variant, d: float) -> float:
	return float(v) if (v is float or v is int) else d

# UE [x, y, z] → Godot (x, z, y)
static func _v3(a: Variant) -> Vector3:
	if a is Array and (a as Array).size() >= 3:
		var aa: Array = a
		return Vector3(_num(aa[0], 0.0), _num(aa[2], 0.0), _num(aa[1], 0.0))
	return Vector3.ZERO

static func _poly(a: Variant) -> PackedVector2Array:
	var out := PackedVector2Array()
	if a is Array:
		for q in a:
			if q is Array and (q as Array).size() >= 2:
				var qq: Array = q
				out.append(Vector2(_num(qq[0], 0.0), _num(qq[1], 0.0)))
	return out

func _setup(id: String, m: Dictionary, tr: Track) -> void:
	map_id = id
	L = tr.length if tr != null else 0.0
	spline_ue = _num(m.get("spline_m"), L)
	if spline_ue <= 0.0:
		spline_ue = L
	var gates: Variant = m.get("gates", [])
	if gates is Array:
		for g in gates:
			if not (g is Dictionary):
				continue
			var gg: Dictionary = g
			var zone := String(gg.get("kind", "line")) == "zone"
			gp.append(_v3(gg.get("p")))
			var d2 := Vector2.ZERO
			var dd: Variant = gg.get("d")
			if dd is Array and (dd as Array).size() >= 2:
				var da: Array = dd
				d2 = Vector2(_num(da[0], 0.0), _num(da[1], 0.0))
			d2 = d2.normalized() if d2.length() > 0.001 else Vector2.ZERO
			gd.append(d2)
			gl.append(Vector2(-d2.y, d2.x))
			ghw.append(_num(gg.get("hw"), 12.0))
			gr.append(_num(gg.get("r"), 30.0) if zone else 0.0)
			gzone.append(1 if zone else 0)
			ghide.append(1 if (zone and bool(gg.get("hidden", false))) else 0)
			gzlo.append(_num(gg.get("zlo"), -4.0))
			gzhi.append(_num(gg.get("zhi"), 60.0))
			gs_ue.append(_num(gg.get("s"), 0.0))
	k = gp.size()
	if k < 2:
		k = 0          # 一个门没法计圈：当没有门
	var acc := 0.0
	for i in k:
		R.append(acc)
		var a := gp[i]
		var b := gp[(i + 1) % k]
		var sgl := Vector2(b.x - a.x, b.z - a.z).length()
		seg.append(maxf(sgl, 0.001))
		acc += sgl
	route_m = _num(m.get("route_m"), 0.0)
	if route_m <= 0.0:
		route_m = acc
	min_m = _num(m.get("min_m"), 0.0)
	if min_m <= 0.0:
		min_m = route_m
	var ig: Variant = m.get("item_gates", [])
	if ig is Array and k > 0:
		for x in ig:
			if x is float or x is int:
				item_gates.append(clampi(int(x), 0, k - 1))
	area = _poly(m.get("area", []))
	hard_m = _num(m.get("hard_m"), 40.0)
	var wz: Variant = m.get("water_z")
	has_water = wz is float or wz is int
	water_y = float(wz) if has_water else 0.0
	floor_y = _num(m.get("floor_z"), -1.0e9)
	var dr: Variant = m.get("dry", [])
	if dr is Array:
		for d in dr:
			if d is Dictionary:
				var dd2: Dictionary = d
				dry.append({"poly": _poly(dd2.get("poly", [])), "lo": _num(dd2.get("zlo"), -1.0e9), "hi": _num(dd2.get("zhi"), 1.0e9)})
	var ratio := L / spline_ue if spline_ue > 0.0 else 1.0
	var np: Variant = m.get("no_place", [])
	if np is Array:
		for x in np:
			if x is Array and (x as Array).size() >= 2:
				var xa: Array = x
				no_place.append(Vector2(_num(xa[0], 0.0) * ratio, _num(xa[1], 0.0) * ratio))
	_match(tr)

# 把门对到本端样条上（§1.11）：在 s × 本端样条长 / UE 样条长 附近 ±60 m 找离门中心最近的采样点（水平² + 4 × 高差²），再投影到相邻的两段上
func _match(tr: Track) -> void:
	gs.resize(k)
	gu.resize(k)
	var ratio := L / spline_ue if spline_ue > 0.0 else 1.0
	for i in k:
		var guess := gs_ue[i] * ratio
		if tr == null or tr.n < 3 or L <= 0.0:
			gs[i] = guess
			continue
		var best := -1
		var bd := 1e18
		for j in tr.n:
			if absf(tr.ds(tr.s[j], guess)) > MATCH_M:
				continue
			var d := tr.dist2(j, gp[i])
			if d < bd:
				bd = d
				best = j
		if best < 0:
			best = tr.nearest(gp[i], -1)
		gs[i] = _project(tr, best, gp[i])
		# 点区 / 没给方向的门：朝向按本端样条的切线（复位朝向、箭头用）
		if gd[i] == Vector2.ZERO:
			var y := tr.yaw_s(gs[i])
			gd[i] = Vector2(cos(y), sin(y))
			gl[i] = Vector2(-gd[i].y, gd[i].x)
	for i in k:
		var u := 0.0
		if i > 0 and L > 0.0:
			u = fposmod(gs[i] - gs[0], L)
			if u < gu[i - 1]:
				u = gu[i - 1]        # 数据里门要按样条顺序排；排乱了收成不减，别让换算倒着走
		gu[i] = u

# pos 投影到采样点 i 前后两段上，返回样条位置
static func _project(tr: Track, i: int, pos: Vector3) -> float:
	var best_s := tr.s[i]
	var bd := 1e18
	for o in 2:
		var j0 := posmod(i - 1 + o, tr.n)
		var j1 := (j0 + 1) % tr.n
		var a := tr.p[j0]
		var b := tr.p[j1]
		var sv := Vector2(b.x - a.x, b.z - a.z)
		var l2 := maxf(sv.length_squared(), 1e-6)
		var t := clampf(((pos.x - a.x) * sv.x + (pos.z - a.z) * sv.y) / l2, 0.0, 1.0)
		var c := a.lerp(b, t)
		var d := Vector2(pos.x - c.x, pos.z - c.z).length_squared() + 4.0 * (pos.y - c.y) * (pos.y - c.y)
		if d < bd:
			bd = d
			best_s = fposmod(tr.s[j0] + sqrt(l2) * t, tr.length)
	return best_s

# ------------------------------------------------------------------ 过门（§1.3）、到门的距离（§1.5）
func is_zone(i: int) -> bool:
	return gzone[i] == 1

# b：车到门 i 的水平距离。线门 = 到门线段（p ± l·hw）的距离；点区 = max(0, 到 p 的距离 − r)
func gap(i: int, pos: Vector3) -> float:
	var c := gp[i]
	var r := Vector2(pos.x - c.x, pos.z - c.z)
	if gzone[i] == 1:
		return maxf(0.0, r.length() - gr[i])
	var t := clampf(r.dot(gl[i]), -ghw[i], ghw[i])
	return (r - gl[i] * t).length()

# 车中心这一步 a → b 有没有过门 i。线门：沿 d 的有符号距离从负到非负、交点横向 ≤ hw、高度在 zlo…zhi；
# 点区：线段到 p 的水平最近距离 ≤ r（用线段，高速一步跨过去也算）、那一点的高度在范围内，方向不限
func passed(i: int, a: Vector3, b: Vector3) -> bool:
	var c := gp[i]
	if gzone[i] == 1:
		var ab := Vector2(b.x - a.x, b.z - a.z)
		var ac := Vector2(c.x - a.x, c.z - a.z)
		var l2 := ab.length_squared()
		var t := clampf(ac.dot(ab) / l2, 0.0, 1.0) if l2 > 1e-9 else 0.0
		var q := a.lerp(b, t)
		if Vector2(q.x - c.x, q.z - c.z).length() > gr[i]:
			return false
		var dz := q.y - c.y
		return dz >= gzlo[i] and dz <= gzhi[i]
	var d := gd[i]
	var s0 := (a.x - c.x) * d.x + (a.z - c.z) * d.y
	var s1 := (b.x - c.x) * d.x + (b.z - c.z) * d.y
	if not (s0 < 0.0 and s1 >= 0.0):
		return false
	var x := a.lerp(b, -s0 / (s1 - s0))
	if absf((x.x - c.x) * gl[i].x + (x.z - c.z) * gl[i].y) > ghw[i]:
		return false
	var dy := x.y - c.y
	return dy >= gzlo[i] and dy <= gzhi[i]

# 沿门 i 的行进方向，pos 在门前（负）还是门后（正）多少米；横向偏移
func along(i: int, pos: Vector3) -> float:
	return (pos.x - gp[i].x) * gd[i].x + (pos.z - gp[i].z) * gd[i].y

func lateral(i: int, pos: Vector3) -> float:
	return (pos.x - gp[i].x) * gl[i].x + (pos.z - gp[i].z) * gl[i].y

# 门 i 的复位朝向（航向角，0 朝 +X，同 Car.heading）
func gate_yaw(i: int) -> float:
	return atan2(gd[i].y, gd[i].x)

# ------------------------------------------------------------------ 进度 ↔ 样条位置（§1.11）
# 门 i → 门 i+1 沿本端样条的长度
func span(i: int) -> float:
	var b := gu[i + 1] if i + 1 < k else L
	return maxf(b - gu[i], 0.001)

# 这一圈里的路线米（0 … route_m）落在第几段：R_k ≤ lp 的最后一个门
func seg_of(lp: float) -> int:
	var i := k - 1
	while i > 0 and R[i] > lp:
		i -= 1
	return i

# 从门 0 往前量的样条距离 u 落在第几段：u_k ≤ u 的最后一个门
func gate_at_u(u: float) -> int:
	var i := k - 1
	while i > 0 and gu[i] > u:
		i -= 1
	return i

# 样条位置 → 从门 0 沿本端样条往前量的距离（0 … L）
func u_of(ss: float) -> float:
	return fposmod(ss - gs[0], L) if (L > 0.0 and k > 0) else 0.0

# 进度（路线米，含圈数）→ 本端样条位置。进度 p 在第 k 段：s_k + (p − 圈偏移 − R_k) / seg_k × (s_{k+1} − s_k)，跨过终点取模。
# 还没出发时进度是负的：按圈取模落在最后一段末尾（门 0 后面）
func prog_to_s(prog: float) -> float:
	if k < 2 or L <= 0.0 or route_m <= 0.0:
		return 0.0
	var lp := fposmod(prog, route_m)
	var i := seg_of(lp)
	var f := clampf((lp - R[i]) / seg[i], 0.0, 1.0)
	return fposmod(gs[0] + gu[i] + f * span(i), L)

# 本端样条位置 → 进度（第 lap 圈）
func s_to_prog(ss: float, lap: int) -> float:
	if k < 2 or L <= 0.0:
		return 0.0
	var u := u_of(ss)
	var i := gate_at_u(u)
	var f := clampf((u - gu[i]) / span(i), 0.0, 1.0)
	return float(lap - 1) * route_m + R[i] + f * seg[i]

# ------------------------------------------------------------------ 比赛区域、干区、不许摆的区间（§1.7、§1.11）
# 越出比赛区域多少米（在区域里 0；没有区域数据 0）
func out_m(pos: Vector3) -> float:
	if area.size() < 3:
		return 0.0
	var q := Vector2(pos.x, pos.z)
	if Geometry2D.is_point_in_polygon(q, area):
		return 0.0
	var best := 1e18
	for i in area.size():
		var c: Vector2 = Geometry2D.get_closest_point_to_segment(q, area[i], area[(i + 1) % area.size()])
		best = minf(best, q.distance_to(c))
	return best

# 车在干区（隧道、海底隧道、山体下的路段）里：不判落水、不判“低于脚下地形”
func in_dry(pos: Vector3) -> bool:
	for d in dry:
		var dd: Dictionary = d
		if pos.y >= float(dd["lo"]) and pos.y <= float(dd["hi"]) and Geometry2D.is_point_in_polygon(Vector2(pos.x, pos.z), dd["poly"]):
			return true
	return false

static func _in_iv(x: float, v: Vector2) -> bool:
	return (x >= v.x and x <= v.y) if v.x <= v.y else (x >= v.x or x <= v.y)

# 赛道机关的摆放点（本端样条米，可以 ≥ L）：落进 no_place 区间就顺延到区间末端 + 5 m，又落进下一个区间就继续顺延
func place_s(ss: float) -> float:
	if no_place.is_empty() or L <= 0.0:
		return ss
	var x := fposmod(ss, L)
	var add := 0.0
	for _n in no_place.size() + 1:
		var hit := false
		for iv in no_place:
			var v: Vector2 = iv
			if _in_iv(x, v):
				var step := fposmod(v.y - x, L) + PLACE_GAP
				add += step
				x = fposmod(x + step, L)
				hit = true
		if not hit:
			break
	return ss + add
