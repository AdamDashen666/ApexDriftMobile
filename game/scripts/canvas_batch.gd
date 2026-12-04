class_name CanvasBatch
extends RefCounted
# 界面画形状合批（v214-perf：规格14 §0 跑分。CI 的 Metal 虚拟显卡上 HUD 一帧一百三十多个 draw call，关掉 HUD 每帧快 1–2 ms）。
# Godot 的 draw_arc / draw_polyline / draw_circle / draw_colored_polygon 每调一次就新建一个多边形命令：每次重画都新建 GPU 顶点缓冲，
# 画的时候各占一个 draw call（多边形不进 2D 合批）；抗锯齿的弧 / 折线另有左右两条羽化带，一条弧就是 3 个 draw call。
# 这里用和 Godot 4.7 一样的算法（RendererCanvasCull 的 canvas_item_add_polyline / ellipse / rect / polygon）把形状算成三角形
# （顶点位置、颜色一样），攒在一起，在画文字 / 贴图 / 变换之前和这一次重画结束时一次提交（canvas_item_add_triangle_array，一个 draw call）。
# 先后顺序不变，画面不变。不变的形状（按钮圈、表盘底、量规色带、图标）按“形状参数 → 以中心为原点的三角形”缓存，画的时候平移；
# 每次重画新算的顶点有上限（BUDGET），超出的那几个照原样直接画（每帧都变的弧——转速弧、漂移角——调用处直接用 CanvasItem 的 draw_arc）。
# on = false（不在比赛画面、或 enabled 关掉）时每个调用原样转给 CanvasItem.draw_*。

const FEATHER := 1.25       # RendererCanvasCull 的 FEATHER_SIZE
const SEG := 64             # 圆 / 椭圆的分段（同 Godot）
const BUDGET := 6000        # 每次重画最多新算多少个顶点（几何 + 上色），超出的直接画
const GEO_MAX := 500
const COL_MAX := 1000

static var enabled := true  # 总开关（PerfTest 的 hud_batch 开关；出问题时改成 false 就是原来的画法）
static var _geo := {}       # 几何缓存：键 -> [三角形表（以形状中心为原点）, 实 / 透明标记（PackedByteArray，1 = 颜色、0 = 同色透明）]
static var _col := {}       # 上色缓存：[几何键, 颜色] -> PackedColorArray
static var _disc := PackedVector2Array()    # 单位圆（64 段扇形）的三角形表

var ci: CanvasItem
var on := false
var _p := PackedVector2Array()
var _c := PackedColorArray()
var _budget := 0

func _init(target: CanvasItem) -> void:
	ci = target

# 每次重画开始（Ui._draw）：batch = 这一画面要不要合批
func begin(batch: bool) -> void:
	on = batch and enabled
	_p = PackedVector2Array()
	_c = PackedColorArray()
	_budget = BUDGET

# 攒着的三角形一次画出去（文字 / 贴图 / 变换 / 别的脚本直接画之前、重画结束时都要调）
func flush() -> void:
	if _p.is_empty():
		return
	RenderingServer.canvas_item_add_triangle_array(ci.get_canvas_item(), PackedInt32Array(), _p, _c)
	_p = PackedVector2Array()
	_c = PackedColorArray()

# ---------------------------------------------------------------- 和 CanvasItem.draw_* 同样的参数
func rect(r: Rect2, col: Color, filled := true, width := -1.0, aa := false) -> void:
	if not on or not filled or aa:
		flush()
		ci.draw_rect(r, col, filled, width, aa)
		return
	var q := r.abs()
	var a := q.position
	var b := Vector2(q.end.x, q.position.y)
	var d := Vector2(q.position.x, q.end.y)
	_p.append_array(PackedVector2Array([a, b, q.end, a, q.end, d]))
	_c.append_array(_fill(col, 6))

func cpoly(pts: PackedVector2Array, col: Color) -> void:
	if not on:
		ci.draw_colored_polygon(pts, col)
		return
	var idx := Geometry2D.triangulate_polygon(pts)
	if idx.is_empty():
		return          # Godot 也画不出来（三角化失败只报错）
	for k in idx:
		_p.append(pts[k])
	_c.append_array(_fill(col, idx.size()))

func poly(pts: PackedVector2Array, cols: PackedColorArray) -> void:
	if not on:
		ci.draw_polygon(pts, cols)
		return
	var idx := Geometry2D.triangulate_polygon(pts)
	if idx.is_empty():
		return
	var one := cols.size() == 1
	for k in idx:
		_p.append(pts[k])
		_c.append(cols[0] if one else cols[k])

func circle(pos: Vector2, r: float, col: Color, filled := true, width := -1.0, aa := false) -> void:
	if not on or not filled:
		flush()
		ci.draw_circle(pos, r, col, filled, width, aa)
		return
	if not aa:
		if _disc.is_empty():
			_build_disc()
		_p.append_array(Transform2D(0.0, Vector2(r, r), 0.0, pos) * _disc)
		_c.append_array(_fill(col, _disc.size()))
		return
	var key := ["circle_aa", r]
	var g := _geo_get(key)
	if g.is_empty():
		g = _put_geo(key, _circle_aa_geo(r))
	if not _emit(key, g, pos, col):
		flush()
		ci.draw_circle(pos, r, col, filled, width, aa)

func arc(center: Vector2, r: float, a0: float, a1: float, n: int, col: Color, width := -1.0, aa := false) -> void:
	if not on or width <= 0.0 or n < 2:
		flush()
		ci.draw_arc(center, r, a0, a1, n, col, width, aa)
		return
	var key := ["arc", r, a0, a1, n, width, aa]
	var g := _geo_get(key)
	if g.is_empty() and _budget > 0:
		var pts := PackedVector2Array()
		pts.resize(n)
		var da := clampf(a1 - a0, -TAU, TAU)
		for i in n:
			var th := (i / (n - 1.0)) * da + a0
			pts[i] = Vector2(r * cos(th), r * sin(th))
		g = _put_geo(key, _polyline_geo(pts, width, aa))
	if g.is_empty() or not _emit(key, g, center, col):
		flush()
		ci.draw_arc(center, r, a0, a1, n, col, width, aa)

# 每次重画都变的弧（转速弧、漂移角、倒计时的环）：缓存只会白白占预算，先把攒着的画出去再原样直接画
func arc_now(center: Vector2, r: float, a0: float, a1: float, n: int, col: Color, width := -1.0, aa := false) -> void:
	flush()
	ci.draw_arc(center, r, a0, a1, n, col, width, aa)

func polyline(pts: PackedVector2Array, col: Color, width := -1.0, aa := false) -> void:
	# 点多的（车头朝上时整条赛道的小地图，每帧都转）照原样画：脚本里算一遍比引擎慢得多，也缓存不住
	if not on or width <= 0.0 or pts.size() < 2 or pts.size() > 32:
		flush()
		ci.draw_polyline(pts, col, width, aa)
		return
	# 以第一个点为原点缓存（图标、逆行箭头这类位置不变的会命中）
	var o := pts[0]
	var loc := Transform2D(0.0, -o) * pts
	var key := ["pl", loc, width, aa]
	var g := _geo_get(key)
	if g.is_empty() and _budget > 0:
		g = _put_geo(key, _polyline_geo(loc, width, aa))
	if g.is_empty() or not _emit(key, g, o, col):
		flush()
		ci.draw_polyline(pts, col, width, aa)

func line(a: Vector2, b: Vector2, col: Color, width := -1.0, aa := false) -> void:
	if not on or width < 0.0 or aa:
		flush()
		ci.draw_line(a, b, col, width, aa)
		return
	# 同 canvas_item_add_line（不抗锯齿）：四点图元按 (0,1,2)(0,2,3) 两个三角形画
	var t := (a - b).orthogonal().normalized() * width * 0.5
	var bl := a + t
	var br := a - t
	var el := b + t
	var er := b - t
	_p.append_array(PackedVector2Array([bl, br, er, bl, er, el]))
	_c.append_array(_fill(col, 6))

# ---------------------------------------------------------------- 内部
static func _fill(col: Color, n: int) -> PackedColorArray:
	var c := PackedColorArray()
	c.resize(n)
	c.fill(col)
	return c

static func _build_disc() -> void:
	# 同 canvas_item_add_ellipse：圆周 SEG + 1 个点（角度 i·TAU/SEG），三角形 (中心, i, i + 1)
	var u := PackedVector2Array()
	for i in SEG + 1:
		var ang := i * TAU / SEG
		u.append(Vector2(cos(ang), sin(ang)))
	var d := PackedVector2Array()
	for i in SEG:
		d.append(Vector2.ZERO)
		d.append(u[i])
		d.append(u[i + 1])
	_disc = d

func _geo_get(key: Array) -> Array:
	var g: Variant = _geo.get(key)
	return g if g != null else []

func _put_geo(key: Array, g: Array) -> Array:
	if _geo.size() >= GEO_MAX:
		_geo.clear()
		_col.clear()
	_geo[key] = g
	var gp: PackedVector2Array = g[0]
	_budget -= gp.size()
	return g

# 缓存的几何平移到 at、按 col 上色，加进批里；上色超出这次的预算时返回 false（调用处照原样直接画）
func _emit(key: Array, g: Array, at: Vector2, col: Color) -> bool:
	var tp: PackedVector2Array = g[0]
	var ck := [key, col]
	var cc: Variant = _col.get(ck)
	if cc == null:
		if _budget <= 0:
			return false
		var m: PackedByteArray = g[1]
		var t := Color(col.r, col.g, col.b, 0.0)
		var out := PackedColorArray()
		out.resize(m.size())
		for i in m.size():
			out[i] = col if m[i] == 1 else t
		if _col.size() >= COL_MAX:
			_col.clear()
		_col[ck] = out
		_budget -= m.size()
		cc = out
	_p.append_array(Transform2D(0.0, at) * tp)
	_c.append_array(cc)
	return true

# 抗锯齿时的线宽补偿（RendererCanvasCull::canvas_item_get_compensated_antialiasing_width）
static func _aa_w(w: float) -> float:
	if w <= 0.0:
		return w
	if w <= FEATHER * 2.0 + 0.00001:
		return w * 0.5
	if w <= FEATHER * 4.0 + 0.00001:
		return remap(w, FEATHER * 2.0, FEATHER * 4.0, w * 0.5, w - FEATHER * 0.5)
	return w - FEATHER * 0.5

static func _seg_dir(pts: PackedVector2Array, i: int, prev: Vector2) -> Vector2:
	if i == pts.size() - 1:
		return prev
	var d := (pts[i + 1] - pts[i]).normalized()
	return prev if d.is_zero_approx() else d

static func _edge_off(seg: Vector2, prev: Vector2) -> Vector2:
	var length := 1.0
	var bis := (prev * seg.length() - seg * prev.length()).normalized()
	var ang := atan2(bis.cross(prev), bis.dot(prev))
	var sa := sin(ang)
	if not is_zero_approx(sa) and not seg.is_equal_approx(prev):
		length = clampf(1.0 / sa, -3.0, 3.0)
	else:
		bis = seg.orthogonal()
	if bis.is_zero_approx():
		bis = seg.orthogonal()
	return bis * length

# 三角形带展开成三角形表（第 k 个三角形 = 带的第 k、k+1、k+2 个顶点，同 GPU 画三角形带的顺序）
static func _strip(sp: PackedVector2Array, sm: PackedByteArray) -> Array:
	var tp := PackedVector2Array()
	var tm := PackedByteArray()
	for k in sp.size() - 2:
		tp.append(sp[k])
		tp.append(sp[k + 1])
		tp.append(sp[k + 2])
		tm.append(sm[k])
		tm.append(sm[k + 1])
		tm.append(sm[k + 2])
	return [tp, tm]

# 宽度 > 0 的折线（canvas_item_add_polyline 的同一算法）→ [三角形表, 实 / 透明标记]。
# 不抗锯齿：一条三角形带；抗锯齿：中间带（首尾各加一对透明顶点）+ 左右两条羽化带，先后顺序同 Godot
static func _polyline_geo(pts: PackedVector2Array, width: float, aa: bool) -> Array:
	var n := pts.size()
	var w := _aa_w(width) if aa else width
	var loop := pts[0].is_equal_approx(pts[n - 1])
	var first_dir := Vector2.ZERO
	for i in range(1, n):
		first_dir = (pts[i] - pts[i - 1]).normalized()
		if not first_dir.is_zero_approx():
			break
	var last_dir := Vector2.ZERO
	for i in range(n - 1, 0, -1):
		last_dir = (pts[i] - pts[i - 1]).normalized()
		if not last_dir.is_zero_approx():
			break
	var cnt := n * 2
	var caps := aa and not loop
	var mp := PackedVector2Array()
	var mm := PackedByteArray()
	mp.resize(cnt + (4 if caps else 0))
	mm.resize(mp.size())
	mm.fill(1)
	var lp := PackedVector2Array()
	var lm := PackedByteArray()
	var rp := PackedVector2Array()
	var rm := PackedByteArray()
	var border := FEATHER
	if aa:
		if w < 1.0:
			border *= w
		lp.resize(cnt + (0 if loop else 5))
		lm.resize(lp.size())
		rp.resize(lp.size())
		rm.resize(lp.size())
	var prev := Vector2.ZERO
	for i in n:
		var is_first := i == 0
		var is_last := i == n - 1
		var seg := _seg_dir(pts, i, prev)
		if is_first and loop:
			prev = last_dir
		elif is_last and loop:
			prev = first_dir
		var base: Vector2
		if is_first and not loop:
			base = first_dir.orthogonal()
		elif is_last and not loop:
			base = last_dir.orthogonal()
		else:
			base = _edge_off(seg, prev)
		var eo := base * (w * 0.5)
		var pos := pts[i]
		if not aa:
			mp[i * 2] = pos + eo
			mp[i * 2 + 1] = pos - eo
		else:
			var bo := base * border
			var j := i * 2 + (0 if loop else 2)
			mp[j] = pos + eo
			mp[j + 1] = pos - eo
			lp[j] = pos + eo
			lp[j + 1] = pos + eo + bo
			lm[j] = 1
			lm[j + 1] = 0
			rp[j] = pos - eo
			rp[j + 1] = pos - eo - bo
			rm[j] = 1
			rm[j + 1] = 0
			if is_first and not loop:
				var bb := -seg * border
				mp[0] = pos + eo + bb
				mp[1] = pos - eo + bb
				mm[0] = 0
				mm[1] = 0
				lp[0] = pos + eo + bb
				lp[1] = pos + eo + bb + bo
				lm[0] = 0
				lm[1] = 0
				rp[0] = pos - eo + bb
				rp[1] = pos - eo + bb - bo
				rm[0] = 0
				rm[1] = 0
			if is_last and not loop:
				var eb := prev * border
				var e := cnt + 2
				mp[e] = pos + eo + eb
				mp[e + 1] = pos - eo + eb
				mm[e] = 0
				mm[e + 1] = 0
				lp[e] = pos + eo
				lp[e + 1] = pos + eo + eb + bo
				lp[e + 2] = pos + eo + eb
				lm[e] = 1
				lm[e + 1] = 0
				lm[e + 2] = 0
				rp[e] = pos - eo
				rp[e + 1] = pos - eo + eb - bo
				rp[e + 2] = pos - eo + eb
				rm[e] = 1
				rm[e + 1] = 0
				rm[e + 2] = 0
		prev = seg
	var res := _strip(mp, mm)
	var tp: PackedVector2Array = res[0]
	var tm: PackedByteArray = res[1]
	if aa:
		for s in [[lp, lm], [rp, rm]]:
			var r2 := _strip(s[0], s[1])
			tp.append_array(r2[0])
			tm.append_array(r2[1])
	return [tp, tm]

# 抗锯齿的实心圆（canvas_item_add_ellipse，antialiased）：半径缩 FEATHER/4 的扇形 + 一圈 FEATHER 宽的羽化带（三角形带）
static func _circle_aa_geo(r: float) -> Array:
	var rr := maxf(0.0, r - FEATHER * 0.25)
	var tp := PackedVector2Array()
	var tm := PackedByteArray()
	var u := PackedVector2Array()
	for i in SEG + 1:
		var ang := i * TAU / SEG
		u.append(Vector2(cos(ang), sin(ang)))
	for i in SEG:
		tp.append(Vector2.ZERO)
		tp.append(u[i] * rr)
		tp.append(u[i + 1] * rr)
	tm.resize(tp.size())
	tm.fill(1)
	var border := FEATHER
	if rr * 2.0 < 1.0:
		border *= rr
	var sp := PackedVector2Array()
	var sm := PackedByteArray()
	for i in SEG + 1:
		sp.append(u[i] * rr)
		sp.append(u[i] * (rr + border))
		sm.append(1)
		sm.append(0)
	var res := _strip(sp, sm)
	tp.append_array(res[0])
	tm.append_array(res[1])
	return [tp, tm]
