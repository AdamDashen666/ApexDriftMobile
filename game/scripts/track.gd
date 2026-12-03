class_name Track
extends RefCounted
# 赛道中心线：3m 一个采样。x 北、y 上、z 东；行进方向右侧为 +lat

# 路面半宽（规格14 §1.1：原来叫“护墙半宽”，去掉空气墙后只给摆放用——道具箱、赛道机关、挪车的横向收口，三端统一 8.95）
const ROAD_HW := 8.95

var n := 0
var length := 0.0
var p := PackedVector3Array()
var r2 := PackedVector2Array()     # 右方向（x,z）
var bank := PackedFloat32Array()
var k := PackedFloat32Array()      # 曲率 1/m，右弯为正
var s := PackedFloat32Array()
var zones: Array = []
var cp: Checkpoints = null         # 这张图的检查点 / 比赛区域（规格14 §1.2，main.load_map 挂上；没有数据为 null）
var _full_pos := Vector3.INF       # nearest() 上一次整表扫描时的位置 / 结果（车在离路很远的地方时不用每帧都整表扫）
var _full_i := 0

# query() 的结果
var q_i := 0
var q_s := 0.0
var q_lat := 0.0
var q_dir := Vector2.RIGHT
var q_y := 0.0
var q_dist := 0.0

func setup(d: Dictionary) -> void:
	n = int(d["n"])
	length = float(d["len"])
	var pp: Array = d["p"]
	var rr: Array = d["r"]
	p.resize(n)
	r2.resize(n)
	bank.resize(n)
	k.resize(n)
	s.resize(n)
	var acc := 0.0
	for i in n:
		p[i] = Vector3(pp[i * 3], pp[i * 3 + 1], pp[i * 3 + 2])
		r2[i] = Vector2(rr[i * 2], rr[i * 2 + 1])
		bank[i] = d["bank"][i]
		k[i] = d["k"][i]
		s[i] = acc
		acc += p[i].distance_to(Vector3(pp[((i + 1) % n) * 3], pp[((i + 1) % n) * 3 + 1], pp[((i + 1) % n) * 3 + 2]))
	length = acc
	zones = d.get("zones", [])

func dir_at(i: int) -> Vector2:
	var r := r2[posmod(i, n)]
	return Vector2(r.y, -r.x)    # 右=(−t.y, t.x) 的逆

# 离 pos 最近的采样点（规格14 §1.11）：距离 = 水平距离² + 4 × 高差²，先在上一次的位置（hint）前后 ±24 个采样（±72 m）里找，
# 那里最近的不到 30 m 就用它；否则整表扫（隔一个采样）再在结果附近细找。螺旋桥、匝道、高架跨街这种上下重叠的路不串层。
# 车开到离路很远的地方时每帧都会整表扫：离上一次整表扫的位置 3 m 以内直接从上次的结果附近找
func nearest(pos: Vector3, hint: int) -> int:
	var best := -1
	var bd := 1e18
	if hint >= 0:
		best = _near_window(pos, hint, 24)
		bd = dist2(best, pos)
		if bd < 900.0:
			return best
	if _full_pos.is_finite() and _full_pos.distance_squared_to(pos) < 9.0 and _full_i < n:
		return _near_window(pos, _full_i, 3)
	bd = 1e18
	for i in range(0, n, 2):
		var d := dist2(i, pos)
		if d < bd:
			bd = d
			best = i
	best = _near_window(pos, best, 2)
	_full_pos = pos
	_full_i = best
	return best

func dist2(i: int, pos: Vector3) -> float:
	var q := p[i]
	var dx := q.x - pos.x
	var dz := q.z - pos.z
	var dy := q.y - pos.y
	return dx * dx + dz * dz + 4.0 * dy * dy

func _near_window(pos: Vector3, c: int, w: int) -> int:
	var best := posmod(c, n)
	var bd := 1e18
	for o in range(-w, w + 1):
		var i := posmod(c + o, n)
		var d := dist2(i, pos)
		if d < bd:
			bd = d
			best = i
	return best

func query(pos: Vector3, hint: int) -> void:
	var i := nearest(pos, hint)
	var a := p[i]
	var d := dir_at(i)
	var along := (pos.x - a.x) * d.x + (pos.z - a.z) * d.y
	var j := posmod(i + 1, n) if along >= 0.0 else posmod(i - 1, n)
	var b := p[j]
	var seg := Vector2(b.x - a.x, b.z - a.z)
	var l2 := maxf(seg.length_squared(), 1e-4)
	var t := clampf(((pos.x - a.x) * seg.x + (pos.z - a.z) * seg.y) / l2, 0.0, 1.0)
	var r := r2[i].lerp(r2[j], t).normalized()
	var cx := a.x + seg.x * t
	var cz := a.z + seg.y * t
	q_i = i
	q_lat = (pos.x - cx) * r.x + (pos.z - cz) * r.y
	q_dir = Vector2(r.y, -r.x)
	var bk := lerpf(bank[i], bank[j], t)
	q_y = lerpf(a.y, b.y, t) - sin(bk) * q_lat
	var ds := sqrt(l2) * t
	q_s = fposmod(s[i] + (ds if along >= 0.0 else -ds), length)
	q_dist = Vector2(pos.x - cx, pos.z - cz).length()

# 沿线 s 米处、横偏 lat 的世界点
func point(ss: float, lat: float) -> Vector3:
	var f := fposmod(ss, length) / length * n
	var i := int(f) % n
	# s 基本等距，线性取样足够
	var j := (i + 1) % n
	var t := f - floorf(f)
	var r := r2[i].lerp(r2[j], t).normalized()
	var c := p[i].lerp(p[j], t)
	var bk := lerpf(bank[i], bank[j], t)
	return Vector3(c.x + r.x * lat, c.y - sin(bk) * lat, c.z + r.y * lat)

# 两个样条位置的差 a − b（按圈取最近的那个方向）
func ds(a: float, b: float) -> float:
	return fposmod(a - b + length * 0.5, length) - length * 0.5

# 沿线 s 米处的行进方向（水平航向，0 朝 +X，同 Car.heading）
func yaw_s(ss: float) -> float:
	var d := point(ss + 2.0, 0.0) - point(ss - 2.0, 0.0)
	return atan2(d.z, d.x) if Vector2(d.x, d.z).length() > 0.01 else 0.0

func zone_at(ss: float) -> Dictionary:
	for z in zones:
		var a: float = z["a"]
		var b: float = z["b"]
		if (a <= b and ss >= a and ss <= b) or (a > b and (ss >= a or ss <= b)):
			return z
	return {}
