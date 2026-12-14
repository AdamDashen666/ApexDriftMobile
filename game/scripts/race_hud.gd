class_name RaceHud
extends RefCounted
# 检查点 HUD（规格14 §1.13）：Ui._draw_hud 调 draw()，小地图 Ui._minimap 调 minimap_gates()。只读 main.score.race（RaceGates）和 main.area（RaceArea）。
# - 屏幕边上指向下一个门的箭头和距离（门在画面里时画在门上方）；hidden 的点区（折返点）没有三维门标，箭头和距离照常；
# - 错过门：“错过检查点 · 复位回到检查点前”；有路线引导的图上偏离路线 3 秒：“偏离赛道 · 复位回到赛道”（route_guide.gd）；没碰折返点就过终点线：“还没到折返点，这圈不算”；
# - 出界：“离开比赛区域”+ 5 秒倒计时（所有模式）；落水 / 掉落 / 出界复位的提示走 Ui.show_callout（main._auto_reset）；
# - 小地图：各门画成点，下一个门高亮。
# 操作说明里的“检查点”一段：HELP_LINE（Ui._draw_help 用）。

const HELP_LINE := "检查点：竞速要先碰到折返点（小地图上的点）再冲过终点线才算一圈，抄近路也算；R 回最近的赛道"
const NOTE_MS := 2500
const EDGE := 70.0
const BANNER_Y := 252.0       # 横幅文字基线（框 y −30 … +12）
const WRONG_SHIFT := 76.0     # “方向错误”亮着时往下挪到它的框（y 226–290）下面
const BANNER_STEP := 50.0     # 几条同时出现时的间距

static func draw(ui: Ui, main: Node, w: float, h: float, item_area: Rect2, controls: Rect2) -> void:
	# 横幅从 y 252 起往下排：“方向错误”（Ui._hud_wrong，y 226–290）亮着时整排挪到它下面，几条同时出现时依次往下错开，不叠
	var by := BANNER_Y + (WRONG_SHIFT if ui.wrong_a > 0.02 else 0.0)
	var area: RaceArea = main.get("area")
	if area != null:
		var left := area.out_left()
		if left >= 0.0:
			var text := "%s  %d 秒后复位" % ["偏离赛道" if area.track_countdown else "离开比赛区域", maxi(1, ceili(left))]
			var target := area.return_ground if area.return_ground.is_finite() else area.road_center
			if target.is_finite():
				var car: Car = main.get("car")
				var diff := target - car.global_position
				var angle := rad_to_deg(wrapf(atan2(diff.z, diff.x) - car.heading(), -PI, PI))
				var side := "后方" if absf(angle) > 135 else ("前方" if absf(angle) < 30 else ("右侧" if angle > 0 else "左侧"))
				text += " · 返回%s %d 米" % [side, roundi(diff.length())]
			_banner(ui, text, Vector2(w * 0.5, by), Color(1.0, 0.32, 0.25))
			by += BANNER_STEP
	var locked: bool = not main._can_manually_reset()
	if locked:
		_banner(ui, "滑索 · 手动复位已锁定", Vector2(w * 0.5, by), Color(1.0, 0.62, 0.2))
		by += BANNER_STEP
	var sc: Score = main.get("score")
	if sc == null or not sc.race.on or sc.finished:
		return
	var rg := sc.race
	var now := Time.get_ticks_msec()
	if now - rg.early_ms < NOTE_MS:
		var hidden_next := rg.next > 0 and rg.cp.ghide[rg.next] == 1
		_banner(ui, "还没到折返点，这圈不算" if hidden_next else "还有检查点没过，这圈不算", Vector2(w * 0.5, by), Color(1.0, 0.62, 0.2))
	elif rg.miss and not locked:
		_banner(ui, "错过检查点 · 复位回到检查点前", Vector2(w * 0.5, by), Color(1.0, 0.62, 0.2))
	else:
		# 规格15 §4：有路线引导的图上离中线 60 m 以上超过 3 秒
		var rgd: RouteGuide = main.get("route_guide")
		if rgd != null and rgd.off_t > 3.0 and not locked and not area.out_active:
			_banner(ui, "偏离赛道 · 复位回到赛道", Vector2(w * 0.5, by), Color(1.0, 0.62, 0.2))
	var cam: Camera3D = main.get("cam")
	if cam != null and rg.pos.is_finite():
		_arrow(ui, cam, rg.next_pos(), rg.next_gap(), w, h, item_area, controls)

static func _banner(ui: Ui, s: String, c: Vector2, col: Color) -> void:
	var tw := ui.f_zh.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, 26).x
	var r := Rect2(c.x - tw * 0.5 - 26.0, c.y - 30.0, tw + 52.0, 42.0)
	ui._skew(r, Color(Ui.INK, 0.72))
	ui._txt(ui.f_zh, s, Vector2(c.x + 4.0, c.y), 26, col, HORIZONTAL_ALIGNMENT_CENTER)

# 指向门（gp）的箭头：门在画面里就画在门上方（倒三角 + 距离），不在就贴着屏幕边、指向门的方向
static func _arrow(ui: Ui, cam: Camera3D, gp: Vector3, dist: float, w: float, h: float, item_area: Rect2, controls: Rect2) -> void:
	if not gp.is_finite():
		return
	var vs := cam.get_viewport().get_visible_rect().size
	var sk := Vector2(w / vs.x, h / vs.y) if vs.x > 1.0 and vs.y > 1.0 else Vector2.ONE
	var tgt := gp + Vector3(0.0, 4.0, 0.0)
	var behind := cam.is_position_behind(tgt)
	var sp := cam.unproject_position(tgt) * sk
	var txt := "%d m" % int(round(dist))
	var col := Color(ui.accent, 0.95)
	# 预留倒三角、距离文字与触屏道具键的间距。目标被遮住时改用方向箭头。
	var pad := maxf(48.0, ui._tw(ui.f_num2, txt, 20) * 0.5 + 8.0)
	var x_min := maxf(EDGE, ui.safe_l + pad)
	var x_max := minf(w - EDGE, w - ui.safe_r - pad)
	var upper := item_area.grow(pad) if item_area.has_area() else Rect2()
	var lower := controls.grow(pad) if controls.has_area() else Rect2()
	var warning := ui.wrong_banner_rect()
	if warning.has_area():
		warning = warning.grow_individual(pad + 34.0, 54.0, pad + 34.0, 54.0)
	var on_screen := not behind and sp.x > x_min and sp.x < x_max and sp.y > EDGE and sp.y < h - EDGE
	if on_screen and not upper.has_point(sp) and not lower.has_point(sp) and not warning.has_point(sp):
		ui.cb.cpoly(PackedVector2Array([sp + Vector2(-10.0, -18.0), sp + Vector2(10.0, -18.0), sp + Vector2(0.0, -4.0)]), col)
		ui._txt(ui.f_num2, txt, sp + Vector2(0.0, -24.0), 20, Ui.PAPER, HORIZONTAL_ALIGNMENT_CENTER)
		return
	var ctr := Vector2(w * 0.5, h * 0.5)
	var d := sp - ctr
	if behind:
		d = -d
	if d.length() < 1.0:
		d = Vector2(0.0, 1.0)
	d = d.normalized()
	var hx := x_max - ctr.x if d.x > 0.0 else ctr.x - x_min
	var hy := h * 0.5 - EDGE
	var t := minf(hx / maxf(absf(d.x), 0.0001), hy / maxf(absf(d.y), 0.0001))
	var ap := sp if on_screen else ctr + d * t
	ap = _avoid_corner(ap, ctr, d, upper)
	ap = _avoid_corner(ap, ctr, d, lower)
	# 避让后，极宽安全区下的距离文字也要避开逆行横幅。
	if warning.has_point(ap):
		ap.y = warning.position.y if ap.y < warning.get_center().y else warning.end.y
		if lower.has_point(ap):
			ap.x = lower.position.x
	if upper.has_point(ap):
		ap.x = upper.position.x
	var sd := Vector2(-d.y, d.x)
	ui.cb.cpoly(PackedVector2Array([ap + d * 20.0, ap - d * 6.0 + sd * 14.0, ap - d * 6.0 - sd * 14.0]), col)
	ui._txt(ui.f_num2, txt, ap - d * 34.0 + Vector2(0.0, 7.0), 20, Ui.PAPER, HORIZONTAL_ALIGNMENT_CENTER)

# 沿原方向向屏幕中心收回，停在道具区或触控区面向屏幕中心的边缘。
static func _avoid_corner(pos: Vector2, ctr: Vector2, d: Vector2, box: Rect2) -> Vector2:
	if not box.has_point(pos):
		return pos
	if box.has_point(ctr):
		# 极宽安全区叠加多行状态时，向左多留出距离文字的偏移。
		return Vector2(box.position.x - 34.0, pos.y)
	var at_left := (box.position.x - ctr.x) / d.x if d.x > 0.0 else 0.0
	var at_y := 0.0
	if d.y < 0.0:
		at_y = (box.end.y - ctr.y) / d.y
	elif d.y > 0.0:
		at_y = (box.position.y - ctr.y) / d.y
	# 往安全侧多收 1 像素，避免浮点取整让边缘反复判定为重叠。
	return ctr + d * maxf(0.0, maxf(at_left, at_y) - 1.0)

# 小地图上的门：c 小地图圆心、k 世界米 → 像素、mn 小地图中心对应的世界点（Ui 的 map_min）。下一个门高亮
static func minimap_gates(ui: Ui, main: Node, c: Vector2, k: float, mn: Vector2) -> void:
	var sc: Score = main.get("score")
	if sc == null or not sc.race.on:
		return
	var rg := sc.race
	var cp := rg.cp
	for i in cp.k:
		var p := cp.gp[i]
		var m := c + (Vector2(p.z, -p.x) - mn) * k
		if i == rg.next:
			ui.cb.circle(m, 5.6, Ui.INK)
			ui.cb.circle(m, 4.2, Color(1.0, 0.85, 0.3))
		elif i == 0:
			# 终点线：横在路上的一小段
			var l := Vector2(cp.gl[0].y, -cp.gl[0].x)
			ui.cb.line(m - l * 5.0, m + l * 5.0, Color(Ui.PAPER, 0.9), 2.4)
		else:
			ui.cb.circle(m, 2.8, Color(Ui.PAPER, 0.75))
