class_name Ui
extends Control
# 全部界面：自绘（HUD、触控、菜单、设置、暂停、结算）。坐标按 616 高设计，宽度随屏幕

signal action(id: String)

var main: Node
var f_zh: Font
var f_num: Font
var f_num2: Font
var f_body: Font
var credits := PackedStringArray()
var screen := "loading"      # loading menu play settings pause result help lan lanwait
var back_to := "menu"
var accent := Color(1, 0.5, 0.2)
var msg := "正在载入"
var btns: Array = []         # [id, Rect2]
var press_id := ""
var press_idx := -1
var touches: Dictionary = {}
var safe_l := 20.0
var safe_r := 20.0
var safe_b := 10.0
var t := 0.0
var callout := ""
var callout_k := 0
var callout_t := 9.0
var count := 0.0
var go_t := 9.0
var hint_t := 99.0
var steer_out := 0.0
var thr_out := 0.0
var brk_out := 0.0
var hand_out := false
var steer_disp := 0.0
var result: Dictionary = {}
var thumbs: Array = []
var map_pts := PackedVector2Array()
var map_min := Vector2.ZERO
var map_scale := 1.0
var mm_zoom := 1.0           # 规格14 §1.13：车开出赛道包围盒时小地图跟着缩小（车点不再出圈隐藏），_minimap 每帧按车的位置算
var mm: Control
var redraw_acc := 0.0
var drag_slider := ""
var toast := ""              # 菜单类界面底部的短提示（如“再按一次返回键退出”）
var toast_t := 9.0
var toast_dur := 1.8         # 显示多久（秒；房主被反作弊关房这类长一点）
var safe_t := 0.0
var g_flip := 1.0            # 安卓重力左右修正，见 _read_controls

const INK := Color(0.04, 0.04, 0.055)
const PAPER := Color(0.97, 0.95, 0.91)

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	mm = Control.new()
	mm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mm.draw.connect(_draw_mm)
	add_child(mm)
	f_zh = load("res://assets/fonts/SmileySans-Oblique.ttf")
	f_num = load("res://assets/fonts/BarlowCondensed-ExtraBoldItalic.ttf")
	f_num2 = load("res://assets/fonts/BarlowCondensed-SemiBoldItalic.ttf")
	f_body = load("res://assets/fonts/NotoSansSC-Bold-Subset.otf")
	for m in GameData.MAPS:
		var p := "res://assets/ui/%s.jpg" % m["id"]
		thumbs.append(load(p) if ResourceLoader.exists(p) else null)
	_safe()

func _safe() -> void:
	if Desk.active:
		safe_l = 20.0
		safe_r = 20.0
		safe_b = 10.0
		return
	var win := DisplayServer.window_get_size()
	var sa := DisplayServer.get_display_safe_area()
	if win.x <= 0 or sa.size.x <= 0 or size.x <= 0.0:
		return
	var k := size.x / float(win.x)
	var wp := DisplayServer.window_get_position()
	safe_l = maxf(18.0, (sa.position.x - wp.x) * k + 6.0)
	safe_r = maxf(18.0, (win.x - (sa.position.x - wp.x + sa.size.x)) * k + 6.0)
	if safe_l > size.x * 0.2 or safe_r > size.x * 0.2:
		safe_l = 20.0
		safe_r = 20.0
	safe_b = clampf((win.y - (sa.position.y - wp.y + sa.size.y)) * k, 6.0, 30.0)

func set_map(tr: Track, _meta: Dictionary) -> void:
	map_pts = PackedVector2Array()
	var mn := Vector2(1e9, 1e9)
	var mx := -mn
	for i in range(0, tr.n, maxi(1, tr.n / 220)):
		var p := Vector2(tr.p[i].z, -tr.p[i].x)
		map_pts.append(p)
		mn = mn.min(p)
		mx = mx.max(p)
	map_min = (mn + mx) * 0.5
	map_scale = 1.0 / maxf(mx.x - mn.x, mx.y - mn.y)
	if mm:
		mm.queue_redraw()

func show_callout(s: String, k: int) -> void:
	callout = s
	callout_k = k
	callout_t = 0.0

func show_toast(s: String, dur := 1.8) -> void:
	toast = s
	toast_t = 0.0
	toast_dur = dur

func _process(dt: float) -> void:
	t += dt
	callout_t += dt
	toast_t += dt
	go_t += dt
	hint_t += dt
	# 安全区每秒重算一次：横屏 180° 翻转时窗口尺寸不变、不会触发 size_changed，
	# 但刘海换到了另一边；安卓刚启动时系统也可能还没给出安全区
	safe_t += dt
	if safe_t >= 1.0:
		safe_t = 0.0
		_safe()
	if size.x < 10.0:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if screen == "play":
		_read_controls(dt)
	if screen == "lan":
		_lan_tick()
	elif lan_edit != null or lan_modal != "":
		lan_close_modal()
	mm.visible = screen == "play"
	# 触控每帧读，画面 60Hz 重画就够
	redraw_acc += dt
	# 暂停时 time_scale = 0、dt 一直是 0：不能靠累加时间，每帧都重画，否则暂停里换页画面不更新
	if redraw_acc >= 0.0155 or Engine.time_scale == 0.0:
		redraw_acc = 0.0
		queue_redraw()

# ------------------------------------------------------------------ 输入
func _rects() -> Dictionary:
	var w := size.x
	var h := size.y
	var r := w - safe_r
	return {"gas": [Vector2(r - 84, h - 108 - safe_b), 66.0], "brake": [Vector2(r - 226, h - 76 - safe_b), 50.0], "hand": [Vector2(r - 210, h - 198 - safe_b), 50.0],
		"left": [Vector2(safe_l + 78, h - 104 - safe_b), 60.0], "right": [Vector2(safe_l + 214, h - 104 - safe_b), 60.0],
		"item": [Vector2(r - 84, h - 262 - safe_b), 44.0]}

func _pedal_at(p: Vector2) -> String:
	var rc := _rects()
	var best := ""
	var bd := 1e9
	for k in ["gas", "brake", "hand"]:
		var c: Array = rc[k]
		var d: float = p.distance_to(c[0]) - float(c[1])
		if d < 34.0 and d < bd:
			bd = d
			best = k
	return best

func _input(ev: InputEvent) -> void:
	if ev is InputEventScreenTouch:
		var e: InputEventScreenTouch = ev
		if e.pressed:
			_down(e.index, e.position)
		else:
			_up(e.index, e.position)
	elif ev is InputEventScreenDrag:
		var d: InputEventScreenDrag = ev
		if touches.has(d.index):
			var tt: Dictionary = touches[d.index]
			tt["pos"] = d.position
			if tt["role"] in ["gas", "brake", "hand"]:
				var k := _pedal_at(d.position)
				if k != "":
					tt["role"] = k
			elif tt["role"] == "left" or tt["role"] == "right":
				var rc := _rects()
				var mid: float = (rc["left"][0].x + rc["right"][0].x) * 0.5
				tt["role"] = "left" if d.position.x < mid else "right"
			elif tt["role"] == "slider":
				_slide(d.position)

func _down(i: int, p: Vector2) -> void:
	for k in range(btns.size() - 1, -1, -1):
		var b: Array = btns[k]
		if (b[1] as Rect2).grow(6.0).has_point(p):
			press_id = b[0]
			press_idx = i
			touches[i] = {"pos": p, "start": p, "role": "btn"}
			if String(b[0]).begins_with("slider:"):
				touches[i]["role"] = "slider"
				drag_slider = String(b[0]).substr(7)
				_slide(p)
			return
	# 桌面版游戏中鼠标只点按钮，不当触屏方向盘 / 踏板
	if screen != "play" or Desk.active:
		touches[i] = {"pos": p, "start": p, "role": ""}
		return
	var ped := _pedal_at(p)
	if ped != "":
		touches[i] = {"pos": p, "start": p, "role": ped}
		return
	if p.x < size.x * 0.47:
		if Save.steer_mode == 1:
			var rc := _rects()
			var mid: float = (rc["left"][0].x + rc["right"][0].x) * 0.5
			touches[i] = {"pos": p, "start": p, "role": "left" if p.x < mid else "right"}
		else:
			touches[i] = {"pos": p, "start": p, "role": "steer"}
	else:
		touches[i] = {"pos": p, "start": p, "role": ""}

func _up(i: int, p: Vector2) -> void:
	if press_idx == i and press_id != "":
		for b in btns:
			if b[0] == press_id and (b[1] as Rect2).grow(14.0).has_point(p) and not String(press_id).begins_with("slider:"):
				action.emit(press_id)
				break
		press_id = ""
		press_idx = -1
	if drag_slider != "" and touches.has(i) and touches[i]["role"] == "slider":
		drag_slider = ""
		Save.store()
	touches.erase(i)

func _slide(p: Vector2) -> void:
	for b in btns:
		if b[0] == "slider:" + drag_slider:
			var r: Rect2 = b[1]
			var u := clampf((p.x - r.position.x) / r.size.x, 0.0, 1.0)
			if drag_slider == "sens":
				Save.steer_sens = snappedf(lerpf(0.5, 2.0, u), 0.05)

func _read_controls(dt: float) -> void:
	var st := 0.0
	var th := 0.0
	var br := 0.0
	var hd := false
	for i in touches:
		var tt: Dictionary = touches[i]
		match tt["role"]:
			"gas": th = 1.0
			"brake": br = 1.0
			"hand": hd = true
			"left": st -= 1.0
			"right": st += 1.0
			"steer":
				if Save.steer_mode == 0:
					var dx: float = (tt["pos"].x - tt["start"].x) / (96.0 / Save.steer_sens)
					# 起点跟着手指走，反打更快
					if absf(dx) > 1.15:
						tt["start"].x = tt["pos"].x - signf(dx) * 1.15 * 96.0 / Save.steer_sens
					dx = clampf(dx, -1.0, 1.0)
					st = signf(dx) * pow(maxf(0.0, absf(dx) - 0.05) / 0.95, 1.15)
	if Save.steer_mode == 2 and not Desk.active:
		var g := Input.get_gravity()
		if g.length() < 1.0:
			g = Input.get_accelerometer()
		if g.length() > 1.0:
			# 安卓：横屏 180° 翻转时引擎缓存的屏幕方向不一定更新（窗口尺寸没变就收不到配置变化），
			# 传感器坐标会整体反过来。正常拿手机时重力指向屏幕下方（y < 0），指向上方说明反了。
			if Droid.active:
				if g.y > 2.5:
					g_flip = -1.0
				elif g.y < -2.5:
					g_flip = 1.0
				g.x *= g_flip
			var v := clampf(g.x / 9.8 * 2.3 * Save.steer_sens, -1.0, 1.0)
			st = signf(v) * maxf(0.0, absf(v) - 0.04) / 0.96
	# 键盘 / 手柄
	var kx := 0.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT): kx -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT): kx += 1.0
	if kx != 0.0: st = kx
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP): th = 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN): br = 1.0
	if Input.is_physical_key_pressed(KEY_SPACE): hd = true
	for j in Input.get_connected_joypads():
		var ax := Input.get_joy_axis(j, JOY_AXIS_LEFT_X)
		if absf(ax) > 0.12: st = ax
		th = maxf(th, Input.get_joy_axis(j, JOY_AXIS_TRIGGER_RIGHT))
		br = maxf(br, Input.get_joy_axis(j, JOY_AXIS_TRIGGER_LEFT))
		if Input.is_joy_button_pressed(j, JOY_BUTTON_A) or Input.is_joy_button_pressed(j, JOY_BUTTON_RIGHT_SHOULDER): hd = true
	if Save.auto_throttle and br < 0.1:
		th = 1.0
	steer_out = clampf(st, -1.0, 1.0)
	thr_out = th
	brk_out = br
	hand_out = hd
	steer_disp = lerpf(steer_disp, steer_out, 1.0 - exp(-25.0 * dt))

func any_drive_input() -> bool:
	for i in touches:
		if touches[i]["role"] in ["gas", "brake", "hand", "left", "right", "steer"]:
			return true
	return absf(steer_out) > 0.3 and Save.steer_mode != 2 or brk_out > 0.2 or hand_out or (thr_out > 0.2 and not Save.auto_throttle)

# ------------------------------------------------------------------ 画
func _b(id: String, r: Rect2) -> bool:
	btns.append([id, r])
	return press_id == id

func _txt(f: Font, s: String, p: Vector2, sz: int, c: Color, al := HORIZONTAL_ALIGNMENT_LEFT, w := -1.0) -> void:
	var x := p.x
	var ol := Color(0, 0, 0, 0.55 * c.a) if (screen == "play" or screen == "menu") and c.v > 0.4 and sz >= 16 else Color(0, 0, 0, 0)
	if w < 0.0 and al != HORIZONTAL_ALIGNMENT_LEFT:
		var tw := f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		x = p.x - (tw if al == HORIZONTAL_ALIGNMENT_RIGHT else tw * 0.5)
	if ol.a > 0.0:
		draw_string_outline(f, Vector2(x, p.y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, clampi(int(sz * 0.17), 2, 6), ol)
	draw_string(f, Vector2(x, p.y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, c)

func _skew(r: Rect2, c: Color, k := 0.18) -> void:
	var d := r.size.y * k
	draw_colored_polygon(PackedVector2Array([r.position + Vector2(d, 0), Vector2(r.end.x + d, r.position.y), Vector2(r.end.x - d * 0.0, r.end.y), Vector2(r.position.x, r.end.y)]), c)

func _skew_line(r: Rect2, c: Color, w := 1.5, k := 0.18) -> void:
	var d := r.size.y * k
	draw_polyline(PackedVector2Array([r.position + Vector2(d, 0), Vector2(r.end.x + d, r.position.y), r.end, Vector2(r.position.x, r.end.y), r.position + Vector2(d, 0)]), c, w, true)

func _draw() -> void:
	btns.clear()
	match screen:
		"loading": _draw_loading()
		"menu": _draw_menu()
		"play": _draw_hud()
		"settings": _draw_settings()
		"pause": _draw_pause()
		"result": _draw_result()
		"help": _draw_help()
		"credits": _draw_credits()
		"lan": _draw_lan()
		"lanwait": _draw_lan_wait()
	if toast != "" and toast_t < toast_dur and screen != "play":
		var a := clampf((toast_dur - toast_t) / 0.3, 0.0, 1.0)
		var tw := f_zh.get_string_size(toast, HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x
		var r := Rect2(size.x * 0.5 - tw * 0.5 - 28, size.y - 112 - safe_b, tw + 56, 46)
		_skew(r, Color(INK, 0.9 * a))
		_txt(f_zh, toast, r.get_center() + Vector2(4, 9), 24, Color(PAPER, a), HORIZONTAL_ALIGNMENT_CENTER)

func _draw_loading() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.03, 0.03, 0.04))
	var c := size * 0.5
	for k in 3:
		_skew(Rect2(c.x - 250 + k * 20, c.y - 46, 10, 52), Color(accent, 1.0 - 0.3 * k), 0.34)
	_txt(f_num, "APEX DRIFT", c + Vector2(-180, 4), 72, PAPER)
	_txt(f_zh, msg + "…", c + Vector2(0, 60), 24, Color(PAPER, 0.75), HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_body, "首次启动要编译画面着色器，可能要等十几秒，之后会很快", c + Vector2(0, 96), 15, Color(PAPER, 0.5), HORIZONTAL_ALIGNMENT_CENTER)

func _draw_hud() -> void:
	var w := size.x
	var h := size.y
	var car: Car = main.car
	var sc: Score = main.score
	# 读的时候核对加密影子（规格13 §3.4：HUD 也算读）
	sc.verify()
	var rx := w - safe_r
	_draw_net_tags()
	# 顶部按钮
	var bx := safe_l
	for b in [["pause", "pause"], ["reset", "reset"], ["cam", "cam"]]:
		var r := Rect2(bx, 14, 54, 46)
		var dn := _b(b[0], r)
		_skew(r, Color(INK, 0.62) if not dn else Color(accent, 0.9), 0.2)
		_icon(b[1], r.get_center() + Vector2(4, 0), PAPER)
		bx += 68
	# 模式与总分
	var auto_on: bool = car.auto != null
	var net_on: bool = main.net_on()
	var net_race: bool = net_on and main.net.room.get("mode", "") == "race"
	var label: String = "自动漂移" if auto_on else GameData.MODES[Save.mode]
	if net_on:
		label = ("联机竞速 · 第 %d / 3 圈" % clampi(sc.lap, 1, 3)) if net_race else "联机 · 自由驾驶"
	_txt(f_zh, label, Vector2(bx + 14, 32), 18, Color(PAPER, 0.8))
	_txt(f_num, Score.fmt_num(sc.total), Vector2(bx + 14, 64), 34, PAPER)
	if net_race:
		var rk: Array = net_rank_text()
		if rk[0] > 0 and rk[1] > 1:
			var rs := "第 %d 名" % rk[0]
			_txt(f_zh, rs, Vector2(bx + 190, 64), 32, Color(1, 0.8, 0.3) if rk[0] == 1 else PAPER)
			_txt(f_num2, "/ %d" % rk[1], Vector2(bx + 198 + f_zh.get_string_size(rs, HORIZONTAL_ALIGNMENT_LEFT, -1, 32).x, 64), 22, Color(PAPER, 0.75))
	elif Save.mode == 1 and not auto_on and not net_on:
		var left := maxf(0.0, 180.0 - sc.time)
		_txt(f_num, "%d:%02d" % [int(left) / 60, int(left) % 60], Vector2(bx + 190, 64), 34, Color(1, 0.4, 0.3) if left < 15.0 else PAPER)
	# 当前漂移
	if sc.drifting:
		var c := Vector2(w * 0.5, 66)
		_txt(f_num, Score.fmt_num(int(sc.current)), c + Vector2(0, 18), 58, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
		var mr := Rect2(c.x - 34, c.y + 26, 62, 24)
		_skew(mr, accent)
		_txt(f_num, "x%.1f" % sc.mult, mr.get_center() + Vector2(4, 8), 22, INK, HORIZONTAL_ALIGNMENT_CENTER)
		_txt(f_num2, "%d°" % int(minf(sc.angle, 180.0)), c + Vector2(64, 44), 22, Color(PAPER, 0.85))
		if sc.grace > 0.05:
			var u := 1.0 - sc.grace / Score.GRACE
			draw_rect(Rect2(c.x - 80, c.y + 56, 160 * u, 4), Color(1, 0.6, 0.2))
	if callout_t < 1.7 and callout != "":
		var a := clampf((1.7 - callout_t) / 0.4, 0.0, 1.0)
		var k := 1.0 + 0.25 * exp(-callout_t * 9.0)
		var col: Color = [Color(1, 0.8, 0.35), Color(1, 0.62, 0.2), Color(1, 0.35, 0.3)][callout_k]
		_txt(f_zh, callout, Vector2(w * 0.5, 152), int(30 * k), Color(col, a), HORIZONTAL_ALIGNMENT_CENTER)
	# 本机裁判判这一局无效：HUD 上方提示一次（5 秒，规格13 §3.1）
	var rn: String = main.referee.note() if main.referee != null else ""
	if rn != "":
		var rw := f_zh.get_string_size(rn, HORIZONTAL_ALIGNMENT_LEFT, -1, 22).x
		var rr := Rect2(w * 0.5 - rw * 0.5 - 30, 98, rw + 60, 38)
		draw_rect(rr, Color(0.50, 0.06, 0.05, 0.9))
		lan_warn_mark(Vector2(rr.position.x + 18, rr.get_center().y), 18)
		_txt(f_zh, rn, rr.get_center() + Vector2(6, 8), 22, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	if sc.zone != "":
		var zw := f_zh.get_string_size(sc.zone, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
		_skew(Rect2(safe_l, 72, zw + 30, 34), Color(INK, 0.6))
		_txt(f_zh, sc.zone, Vector2(safe_l + 18, 96), 20, accent.lightened(0.25))
	if sc.wrong and not auto_on:
		_txt(f_zh, "逆行", Vector2(w * 0.5, 200), 40, Color(1, 0.3, 0.25, 0.6 + 0.4 * sin(t * 8.0)), HORIZONTAL_ALIGNMENT_CENTER)
	# 检查点（规格14 §1.13）：下一个门的箭头和距离、错过门、没碰折返点就过终点、出界倒计时（race_hud.gd）
	if not auto_on:
		RaceHud.draw(self, main, w, h)
	# 随机效果：轮盘 / 生效横幅 / 上方一行 / 短提示（chaos.gd 的 hud_state，只读）
	if main.chaos != null:
		_draw_chaos(main.chaos.hud_state(), w, h)
	# 联机道具格（右上，小地图左边）
	var it: Items = main.items
	if it != null and it.on:
		_draw_item_slot(Rect2(rx - 376, 14, 196, 70), it, car)
	# 漂移加速 / 撞墙失速（车速表上方）
	_draw_boost(Vector2(w * 0.5, h - 168 - safe_b), car)
	# 小地图
	_minimap(Vector2(rx - 64, 78), 58.0, car)
	# 随机效果：下个效果倒计时（小地图下面；ROOM_STATE 的 chaos_next）
	var ry := 150.0
	var cn: float = main.net.chaos_next_in() if net_on else -1.0
	if cn >= 0.0:
		_txt(f_zh, "下个效果 %d" % ceili(cn), Vector2(rx - 8, ry + 8), 18, Color(1, 0.85, 0.4), HORIZONTAL_ALIGNMENT_RIGHT)
		ry += 28.0
	if Save.show_fps:
		var p: Perf = main.perf
		var fc := Color(0.5, 0.95, 0.5) if p.fps > p.target * 0.95 else (Color(1, 0.8, 0.3) if p.fps > 55 else Color(1, 0.35, 0.3))
		# 联机道具格在的时候帧率挪到小地图下面（原来的位置和道具格叠在一起）
		var fp := Vector2(rx - 8, ry + 16) if (it != null and it.on) else Vector2(rx - 150, 34)
		_txt(f_num, "%d" % int(round(p.fps)), fp, 28, fc, HORIZONTAL_ALIGNMENT_RIGHT)
		_txt(f_num2, "FPS  %d%%" % int(p.scale * 100.0 + 0.5), fp + Vector2(4, 21), 16, Color(PAPER, 0.85), HORIZONTAL_ALIGNMENT_RIGHT)
	# 车速
	_speedo(Vector2(w * 0.5, h - 74 - safe_b), car)
	# 触控（桌面版不画触屏按钮，开局给几秒按键提示）
	if not auto_on:
		if not Desk.active:
			_draw_touch()
		elif hint_t < 9.0:
			var ka := clampf(9.0 - hint_t, 0.0, 1.0)
			var kr := Rect2(safe_l, h - 52 - safe_b, 600 if (it != null and it.on) else 520, 34)
			_skew(kr, Color(INK, 0.55 * ka))
			_txt(f_zh, "WASD / 方向键驾驶 · 空格手刹 · R 复位 · C 视角 · Esc 暂停" + (" · E 道具" if (it != null and it.on) else ""), kr.get_center() + Vector2(4, 7), 18, Color(PAPER, ka), HORIZONTAL_ALIGNMENT_CENTER)
	else:
		var r2 := Rect2(safe_l, h - 64 - safe_b, 372, 36)
		_skew(r2, Color(INK, 0.6))
		_txt(f_zh, "自动漂移中 · 碰任意驾驶键接管 · 跑完复位", r2.get_center() + Vector2(4, 8), 18, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
		draw_rect(Rect2(r2.position.x, r2.end.y + 5, 366.0 * clampf(car.auto.s / maxf(car.auto.total, 1.0), 0.0, 1.0), 3), accent)
		if not Desk.active:
			_draw_touch(0.35)
		var rd := Rect2(rx - 330, 14, 96, 36)
		_skew(rd, Color(accent, 0.9) if Save.director else Color(INK, 0.6))
		_txt(f_zh, "运镜", rd.get_center() + Vector2(4, 8), 20, INK if Save.director else PAPER, HORIZONTAL_ALIGNMENT_CENTER)
		_b("director", rd)
	if main.free_map() and hint_t < 8.0 and not auto_on:
		var a2 := clampf((8.0 - hint_t), 0.0, 1.0)
		_txt(f_zh, "随便开 · 复位键原地扶正 · 连按两次回起点并复原道具", Vector2(w * 0.5, h - 190), 19, Color(PAPER, a2 * 0.9), HORIZONTAL_ALIGNMENT_CENTER)
	if count > 0.0:
		var n := int(ceil(count))
		var fr := 1.0 - (count - floorf(count))
		var sz := int(150 * (1.0 + 0.5 * exp(-fr * 8.0)))
		_txt(f_num, str(n), Vector2(w * 0.5, h * 0.5 + 40), sz, Color(PAPER, clampf(1.2 - fr, 0.0, 1.0)), HORIZONTAL_ALIGNMENT_CENTER)
	elif go_t < 0.9:
		_txt(f_num, "GO!", Vector2(w * 0.5, h * 0.5 + 40), int(150 + go_t * 40), Color(accent, 1.0 - go_t / 0.9), HORIZONTAL_ALIGNMENT_CENTER)

# 随机效果 HUD。hs = main.chaos.hud_state()（每次同一个字典，只读别改）：
# line 上方一行（自己身上 / 全体：“火箭引擎 18s”，作用到别人：“巨无霸 → 小明 18s”）；rolling 生效前屏幕中间的轮盘（roll_name 滚动中的名字、
# roll_stop 停在选中的 pick 上、roll_left 离生效几秒）；banner 生效后 2.5 秒的横幅；note 短提示（换成新的才弹一次 callout）
var _chaos_note := ""

func _draw_chaos(hs: Dictionary, w: float, h: float) -> void:
	var line := String(hs.get("line", ""))
	if line != "":
		var lc := Color(1, 0.62, 0.2) if bool(hs.get("self", false)) else Color(PAPER, 0.92)
		var lw := f_zh.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
		var lr := Rect2(w * 0.5 - lw * 0.5 - 20, 12, lw + 40, 32)
		_skew(lr, Color(INK, 0.55))
		_txt(f_zh, line, lr.get_center() + Vector2(4, 7), 20, lc, HORIZONTAL_ALIGNMENT_CENTER)
	var cy := h * 0.34
	if bool(hs.get("rolling", false)):
		var stop := bool(hs.get("roll_stop", false))
		var nm := String(hs.get("pick", "")) if stop else String(hs.get("roll_name", ""))
		var r := Rect2(w * 0.5 - 190, cy - 44, 380, 88)
		_skew(r, Color(INK, 0.78))
		_skew_line(r, Color(accent, 0.9), 2.0)
		_txt(f_zh, "随机效果 · %.1f 秒后生效" % float(hs.get("roll_left", 0.0)), Vector2(w * 0.5, cy - 14), 16, Color(PAPER, 0.7), HORIZONTAL_ALIGNMENT_CENTER)
		_txt(f_zh, nm, Vector2(w * 0.5, cy + 28), 34, Color(1, 0.8, 0.3) if stop else PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	else:
		var bn := String(hs.get("banner", ""))
		if bn != "":
			var a := clampf(float(hs.get("banner_left", 0.0)) / 0.4, 0.0, 1.0)
			var bw := f_zh.get_string_size(bn, HORIZONTAL_ALIGNMENT_LEFT, -1, 34).x
			var br := Rect2(w * 0.5 - bw * 0.5 - 34, cy - 30, bw + 68, 60)
			_skew(br, Color(accent, 0.88 * a))
			_txt(f_zh, bn, br.get_center() + Vector2(4, 12), 34, Color(INK, a), HORIZONTAL_ALIGNMENT_CENTER)
	var nt := String(hs.get("note", ""))
	if nt != "" and nt != _chaos_note:
		show_callout(nt, 1)
	_chaos_note = nt
	# v2.13：炸弹在自己车上等的提示（红条，闪）；持有者头上的大号倒计时（世界坐标投到屏幕上，所有人都看得到）
	var hint := String(hs.get("hint", ""))
	if hint != "":
		var hw2 := f_zh.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 22).x
		var hr := Rect2(w * 0.5 - hw2 * 0.5 - 24, 50, hw2 + 48, 36)
		_skew(hr, Color(0.75, 0.08, 0.05, 0.6 + 0.3 * sin(t * 10.0)))
		_txt(f_zh, hint, hr.get_center() + Vector2(4, 8), 22, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var lab := String(hs.get("label", ""))
	if lab != "":
		var cam3: Camera3D = get_viewport().get_camera_3d()
		var wp: Vector3 = hs.get("label_pos", Vector3.ZERO)
		if cam3 != null and not cam3.is_position_behind(wp):
			var sp := cam3.unproject_position(wp)
			if bool(hs.get("mirror", false)):
				sp.x = size.x - sp.x
			var dd := cam3.global_position.distance_to(wp)
			var fs := int(clampf(96.0 - dd * 0.8, 30.0, 96.0))
			_txt(f_num, lab, sp + Vector2(0, fs * 0.35), fs, Color(1, 0.3, 0.2), HORIZONTAL_ALIGNMENT_CENTER)

func _icon(k: String, c: Vector2, col: Color) -> void:
	match k:
		"pause":
			draw_rect(Rect2(c.x - 8, c.y - 9, 5, 18), col)
			draw_rect(Rect2(c.x + 3, c.y - 9, 5, 18), col)
		"reset":
			draw_arc(c, 9, 0.6, TAU - 0.5, 22, col, 2.6, true)
			draw_colored_polygon(PackedVector2Array([c + Vector2(13, -9), c + Vector2(13, 2), c + Vector2(3, -2)]), col)
		"cam":
			draw_rect(Rect2(c.x - 11, c.y - 7, 15, 14), col)
			draw_colored_polygon(PackedVector2Array([c + Vector2(5, 0), c + Vector2(12, -7), c + Vector2(12, 7)]), col)

func _circle_btn(c: Vector2, r: float, label: String, on: bool, col: Color, al: float, fs := 24) -> void:
	draw_circle(c, r, Color(INK, (0.42 if not on else 0.15) * al))
	if on:
		draw_circle(c, r, Color(col, 0.72 * al))
	draw_arc(c, r, 0, TAU, 48, Color(PAPER if not on else col, 0.75 * al), 2.2, true)
	_txt(f_zh, label, c + Vector2(0, fs * 0.375), fs, Color(INK if on else PAPER, (1.0 if on else 0.92) * al), HORIZONTAL_ALIGNMENT_CENTER)

func _draw_touch(al := 1.0) -> void:
	var rc := _rects()
	_circle_btn(rc["gas"][0], rc["gas"][1], "自动" if Save.auto_throttle else "油门", thr_out > 0.5, Color(0.5, 0.95, 0.45), al)
	_circle_btn(rc["brake"][0], rc["brake"][1], "刹车", brk_out > 0.5, Color(1, 0.4, 0.32), al)
	_circle_btn(rc["hand"][0], rc["hand"][1], "手刹", hand_out, accent, al)
	var it: Items = main.items
	# 随机效果“跳跳车”期间道具键 = 跳（不管有没有道具、这局开没开道具都能按；能跳时亮）
	var hs: Dictionary = main.chaos.hud_state() if main.chaos != null else {}
	var jump := bool(hs.get("jump", false))
	if (jump or (it != null and it.on)) and main.car.auto == null:
		var ic: Vector2 = rc["item"][0]
		var ir: float = rc["item"][1]
		if jump:
			var rdy := bool(hs.get("jump_ready", false))
			_circle_btn(ic, ir, "跳", rdy, Color(0.45, 0.85, 1.0), al if rdy else al * 0.55)
			_b("item", Rect2(ic - Vector2(ir, ir), Vector2(ir, ir) * 2.0))
		else:
			var has := it.held != ""
			var lb := String(Items.NAMES.get(it.held, "道具")) if has else "道具"
			_circle_btn(ic, ir, lb, has, Items.COLORS.get(it.held, accent) if has else accent, al if has else al * 0.55, 24 if lb.length() <= 3 else 17)
			if has:
				_b("item", Rect2(ic - Vector2(ir, ir), Vector2(ir, ir) * 2.0))
	if main.car.auto != null:
		return
	if Save.steer_mode == 1:
		for k in ["left", "right"]:
			var c: Vector2 = rc[k][0]
			var on := (steer_out < -0.5) if k == "left" else (steer_out > 0.5)
			var r: float = rc[k][1]
			draw_circle(c, r, Color(accent, 0.7 * al) if on else Color(INK, 0.42 * al))
			draw_arc(c, r, 0, TAU, 48, Color(PAPER, 0.75 * al), 2.2, true)
			var s := -1.0 if k == "left" else 1.0
			draw_colored_polygon(PackedVector2Array([c + Vector2(s * 24, 0), c + Vector2(-s * 14, -24), c + Vector2(-s * 14, 24)]), Color(INK if on else PAPER, 0.95 * al))
	elif Save.steer_mode == 0:
		var c2 := Vector2(safe_l + 150, size.y - 104 - safe_b)
		for i in touches:
			if touches[i]["role"] == "steer":
				c2 = touches[i]["start"]
		draw_arc(c2, 78, PI * 1.12, PI * 1.88, 40, Color(PAPER, 0.5 * al), 3.0, true)
		draw_arc(c2, 78, PI * 0.12, PI * 0.88, 40, Color(PAPER, 0.2 * al), 2.0, true)
		var kx := c2 + Vector2(steer_disp * 70.0, 0)
		draw_circle(kx, 34, Color(accent, 0.75 * al) if absf(steer_disp) > 0.03 else Color(INK, 0.45 * al))
		draw_arc(kx, 34, 0, TAU, 40, Color(PAPER, 0.8 * al), 2.2, true)
		_txt(f_zh, "方向", kx + Vector2(0, 7), 18, Color(PAPER, 0.95 * al), HORIZONTAL_ALIGNMENT_CENTER)
	else:
		var c3 := Vector2(safe_l + 120, size.y - 70 - safe_b)
		draw_rect(Rect2(c3.x - 90, c3.y - 4, 180, 8), Color(INK, 0.5 * al))
		draw_rect(Rect2(c3.x, c3.y - 4, steer_disp * 90.0, 8) if steer_disp > 0.0 else Rect2(c3.x + steer_disp * 90.0, c3.y - 4, -steer_disp * 90.0, 8), Color(accent, al))
		_txt(f_zh, "左右倾斜手机转向", c3 + Vector2(0, -16), 17, Color(PAPER, 0.7 * al), HORIZONTAL_ALIGNMENT_CENTER)

# 联机道具格：拿着什么（名字 + 说明，规格13 §1.1）、怎么用；下面一行行列出身上的道具效果（好的蓝绿、坏的红）
func _draw_item_slot(r: Rect2, it: Items, car: Car) -> void:
	var has := it.held != ""
	var col: Color = Items.COLORS.get(it.held, PAPER) if has else Color(PAPER, 0.4)
	var pop := (1.0 + 0.2 * exp(-it.held_t * 8.0)) if has else 1.0
	_skew(r, Color(INK, 0.62))
	_skew_line(r, Color(col, 0.9 if has else 0.35), 2.0)
	_txt(f_body, "道具 · E / LB" if Desk.active else "道具", r.position + Vector2(16, 20), 13, Color(PAPER, 0.7))
	if has:
		_txt(f_zh, String(Items.NAMES.get(it.held, it.held)), r.position + Vector2(16, 49), int(26 * pop), col)
		_txt(f_body, String(Items.HINTS.get(it.held, "")), r.position + Vector2(16, 64), 11, Color(PAPER, 0.75))
	else:
		_txt(f_zh, "—  开过道具箱拿", r.position + Vector2(16, 49), 17, Color(PAPER, 0.45))
	# 身上的道具效果（好的蓝绿、坏的红），一行一个
	var x := r.position.x + 16.0
	var y := r.end.y + 22.0
	if car.shield_t > 0.0:
		y = _fx_line("护盾 %.1f 秒" % car.shield_t, Items.COLORS["shield"], x, y)
	if car.nitro_t > 0.0:
		y = _fx_line("氮气中", Items.COLORS["nitro"], x, y)
	if car.mega_t > 0.0:
		y = _fx_line("超级氮气 %.1f" % car.mega_t, Items.COLORS["mega_nitro"], x, y)
	if car.tow_t > 0.0:
		y = _fx_line("牵引中", Items.COLORS["tow"], x, y)
	if car.star_t > 0.0:
		y = _fx_line("无敌星 %.1f" % car.star_t, Color.from_hsv(fmod(t * 0.8, 1.0), 0.5, 1.0), x, y)
	if car.ghost_t > 0.0:
		y = _fx_line("幽灵 %.1f" % car.ghost_t, Items.COLORS["ghost"], x, y)
	if car.emp_t > 0.0:
		y = _fx_line("断电 %.1f" % car.emp_t, Items.COLORS["emp"], x, y)
	if car.ice_t > 0.0:
		y = _fx_line("冻住 %.1f" % car.ice_t, Items.COLORS["ice_shot"], x, y)
	if car.spike_t > 0.0:
		y = _fx_line("爆胎 %.1f" % car.spike_t, Color(1, 0.42, 0.35), x, y)
	if car.glue_in or car.glue_t > 0.0:
		y = _fx_line("被黏住", Items.COLORS["glue"], x, y)
	if car.thunder_t > 0.0:
		y = _fx_line("缩小 %.1f" % car.thunder_t, Color(1, 0.42, 0.35), x, y)

func _fx_line(text: String, col: Color, x: float, y: float) -> float:
	_txt(f_zh, text, Vector2(x, y), 17, col)
	return y + 21.0

# 车速表上方：漂移攒的加速（三档刻度）、加速中、撞墙失速
func _draw_boost(c: Vector2, car: Car) -> void:
	# 道具：断电（电磁脉冲）/ 冻住（冰冻弹）时 HUD 闪
	if car.emp_t > 0.0:
		_txt(f_zh, "断电", c + Vector2(0, -4), 24, Color(0.4, 0.7, 1.0, 1.0 if fmod(t * 6.0, 1.0) >= 0.5 else 0.45), HORIZONTAL_ALIGNMENT_CENTER)
		return
	if car.ice_t > 0.0:
		_txt(f_zh, "冻住了", c + Vector2(0, -4), 24, Color(0.6, 0.9, 1.0, 0.7 + 0.3 * sin(t * 10.0)), HORIZONTAL_ALIGNMENT_CENTER)
		return
	if car.stun_t > 0.0 and car.stun_mul > 0.05:
		_txt(f_zh, "撞墙失速", c + Vector2(0, -4), 22, Color(1, 0.35, 0.3, 0.6 + 0.4 * sin(t * 14.0)), HORIZONTAL_ALIGNMENT_CENTER)
		return
	if car.boost_t > 0.0 or car.nitro_t > 0.0 or car.mega_t > 0.0 or car.tow_t > 0.0:
		_txt(f_zh, "加速中", c + Vector2(0, -4), 24, Color(0.45, 0.85, 1.0, 0.7 + 0.3 * sin(t * 20.0)), HORIZONTAL_ALIGNMENT_CENTER)
		return
	var ch := car.drift_charge
	if ch < 0.05:
		return
	var bw := 180.0
	var u := clampf(ch / 3.0, 0.0, 1.0)
	var r := Rect2(c.x - bw * 0.5, c.y - 10.0, bw, 8.0)
	draw_rect(r, Color(INK, 0.55))
	var lv := 0 if ch < 0.6 else (1 if ch < 1.4 else (2 if ch < 2.4 else 3))
	var cols := [Color(PAPER, 0.5), Color(0.45, 0.85, 1.0), Color(0.6, 0.6, 1.0), Color(1.0, 0.55, 0.95)]
	var col: Color = cols[lv]
	draw_rect(Rect2(r.position, Vector2(bw * u, 8.0)), col)
	for th in [0.6, 1.4, 2.4]:
		var x := r.position.x + bw * float(th) / 3.0
		draw_line(Vector2(x, r.position.y - 2.0), Vector2(x, r.end.y + 2.0), Color(PAPER, 0.75), 1.5)
	if lv > 0:
		_txt(f_zh, "漂移加速 Lv%d" % lv, c + Vector2(0, -16), 16, col, HORIZONTAL_ALIGNMENT_CENTER)

func _speedo(c: Vector2, car: Car) -> void:
	draw_circle(c, 74, Color(INK, 0.42))
	var a0 := PI * 0.80
	var a1 := PI * 2.20
	draw_arc(c, 66, a0, a1, 48, Color(PAPER, 0.18), 6.0, true)
	var u := clampf((car.rpm - 900.0) / 7200.0, 0.0, 1.0)
	draw_arc(c, 66, a0, lerpf(a0, a1, u), 48, accent if u < 0.93 else Color(1, 0.3, 0.25), 6.0, true)
	_txt(f_num, "%d" % int(car.kmh), c + Vector2(0, 14), 52, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_num2, "km/h", c + Vector2(0, 33), 16, Color(PAPER, 0.7), HORIZONTAL_ALIGNMENT_CENTER)
	var g := "R" if car.gear < 0 else str(car.gear)
	var r := Rect2(c.x - 18, c.y + 38, 32, 30)
	_skew(r, PAPER)
	_txt(f_num, g, r.get_center() + Vector2(3, 10), 28, INK, HORIZONTAL_ALIGNMENT_CENTER)

func _draw_mm() -> void:
	mm.draw_circle(Vector2.ZERO, 62.0, Color(INK, 0.5))
	if map_pts.is_empty():
		return
	var pts := PackedVector2Array()
	for p in map_pts:
		pts.append((p - map_min) * 58.0 * 1.62 * map_scale * mm_zoom)
	pts.append(pts[0])
	mm.draw_polyline(pts, Color(PAPER, 0.75), 2.4, true)

func _minimap(c: Vector2, r: float, car: Car) -> void:
	if mm.position != c:
		mm.position = c
	if map_pts.is_empty():
		return
	# 车开出赛道包围盒：整张小地图缩小到车点留在圈里（规格14 §1.13，以前车点出圈就不画）
	var cpos: Vector3 = car.global_position
	var k0 := r * 1.62 * map_scale
	var zw := minf(1.0, (r - 7.0) / maxf(((Vector2(cpos.z, -cpos.x) - map_min) * k0).length(), 1.0))
	if absf(zw - mm_zoom) > 0.004:
		mm_zoom = zw
		mm.queue_redraw()
	var k := k0 * mm_zoom
	if main.net_on():
		for s in main.puppets:
			var pp: Node3D = main.puppets[s]
			if pp.visible:
				var q := pp.global_position
				var mp := c + (Vector2(q.z, -q.x) - map_min) * k
				if mp.distance_to(c) < r + 6.0:
					draw_circle(mp, 4.4, INK)
					draw_circle(mp, 3.2, PAPER)
	RaceHud.minimap_gates(self, main, c, k, map_min)
	var m := c + (Vector2(cpos.z, -cpos.x) - map_min) * k
	draw_circle(m, 5.0, INK)
	draw_circle(m, 3.8, accent)

# ------------------------------------------------------------------ 菜单
func _panel(r: Rect2, al := 0.62) -> void:
	draw_rect(r, Color(INK, al))

func _seg(id: String, items: Array, sel: int, r: Rect2, gap := 8.0) -> void:
	var n := items.size()
	var w := (r.size.x - gap * (n - 1)) / n
	for i in n:
		var q := Rect2(r.position.x + i * (w + gap), r.position.y, w, r.size.y)
		var dn := _b("%s:%d" % [id, i], q)
		_skew(q, PAPER if i == sel else Color(1, 1, 1, 0.22 if dn else 0.10), 0.16)
		var fs := 19
		while fs > 12 and f_zh.get_string_size(items[i], HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > w - 12.0:
			fs -= 1
		_txt(f_zh, items[i], q.get_center() + Vector2(3, 7), fs, INK if i == sel else PAPER, HORIZONTAL_ALIGNMENT_CENTER)

func _draw_menu() -> void:
	var w := size.x
	var h := size.y
	var m: Dictionary = GameData.MAPS[Save.map]
	# 压暗
	draw_polygon(PackedVector2Array([Vector2(0, 0), Vector2(w * 0.5, 0), Vector2(w * 0.34, h), Vector2(0, h)]), PackedColorArray([Color(INK, 0.78), Color(INK, 0.0), Color(INK, 0.0), Color(INK, 0.78)]))
	draw_polygon(PackedVector2Array([Vector2(0, h - 290), Vector2(w, h - 290), Vector2(w, h), Vector2(0, h)]), PackedColorArray([Color(INK, 0.0), Color(INK, 0.0), Color(INK, 0.92), Color(INK, 0.92)]))
	draw_polygon(PackedVector2Array([Vector2(w - 560, 0), Vector2(w - 310, 0), Vector2(w - 310, h), Vector2(w - 520, h)]), PackedColorArray([Color(INK, 0.0), Color(INK, 0.80), Color(INK, 0.80), Color(INK, 0.0)]))
	draw_rect(Rect2(w - 310, 0, 310, h), Color(INK, 0.80))
	var x := safe_l + 6
	for k in 3:
		_skew(Rect2(x + k * 11, 20, 6, 32), Color(accent, 1.0 - 0.3 * k), 0.34)
	_txt(f_num, "APEX DRIFT", Vector2(x + 48, 50), 40, PAPER)
	_txt(f_zh, "Mac 版" if Desk.active else "移动特供版", Vector2(x + 238, 47), 18, Color(PAPER, 0.7))
	# 地图标题
	_txt(f_zh, m["name"], Vector2(x, 128), 58, PAPER)
	_txt(f_num2, m["en"], Vector2(x + 4, 156), 22, accent)
	_txt(f_body, m["tag"], Vector2(x + 2, 186), 16, Color(PAPER, 0.85))
	var bk := "%s_%d" % [m["id"], Save.mode]
	var bs: float = Save.best.get(bk, 0.0)
	_txt(f_body, "全长 %s km   最佳 %s" % [m["km"], Score.fmt_num(int(bs)) if bs > 0 else "暂无"], Vector2(x + 2, 212), 15, Color(PAPER, 0.65))
	# 右上
	var rx := w - safe_r
	var rs := Rect2(rx - 108, 16, 96, 40)
	_skew(rs, Color(1, 1, 1, 0.28 if _b("settings", rs) else 0.12))
	_txt(f_zh, "设置", rs.get_center() + Vector2(4, 8), 21, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var rh := Rect2(rx - 222, 16, 96, 40)
	_skew(rh, Color(1, 1, 1, 0.28 if _b("help", rh) else 0.12))
	_txt(f_zh, "操作", rh.get_center() + Vector2(4, 8), 21, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var rl := Rect2(rx - 360, 16, 124, 40)
	_skew(rl, accent if _b("lan", rl) else Color(accent, 0.30))
	_skew_line(rl, accent, 1.5)
	_txt(f_zh, "联机对战", rl.get_center() + Vector2(4, 8), 21, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	# 车
	var c: Dictionary = GameData.cars[Save.car]
	var px := rx - 300
	_txt(f_num, c["name"], Vector2(px, 112), 44, PAPER)
	_txt(f_zh, c["cls"], Vector2(px + 2, 136), 19, accent)
	_txt(f_body, c["tag"], Vector2(px + 2, 160), 14, Color(PAPER, 0.8))
	# 性能条（规格13 §5）：原来四条公式不变，加一条“操控” = clamp((agility − 0.80) / 0.45, 0, 1)；五条最长的是五辆不同的车
	var stats := [["极速", (float(c["top"]) - 250.0) / 135.0], ["加速", (float(c["accel"]) - 0.70) / 0.50], ["抓地", (float(c["grip"]) - 0.65) / 0.48], ["漂移", (float(c["drift"]) - 0.68) / 0.54],
		["操控", clampf((float(c.get("agility", 1.0)) - 0.80) / 0.45, 0.0, 1.0)]]
	for i in stats.size():
		var y := 182.0 + i * 18.0
		_txt(f_body, stats[i][0], Vector2(px + 2, y + 6), 14, Color(PAPER, 0.7))
		draw_rect(Rect2(px + 46, y - 4, 230, 8), Color(1, 1, 1, 0.14))
		draw_rect(Rect2(px + 46, y - 4, 230.0 * clampf(stats[i][1], 0.1, 1.0), 8), accent)
	for k in 2:
		var q := Rect2(px + k * 146, 274, 136, 42)
		var dn := _b("car:%d" % (-1 if k == 0 else 1), q)
		_skew(q, Color(1, 1, 1, 0.3 if dn else 0.12))
		_txt(f_zh, "‹ 上一辆" if k == 0 else "下一辆 ›", q.get_center() + Vector2(4, 8), 20, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var np := GameData.PAINTS.size()
	for i in np:
		var pc := Vector2(px + 14 + i * 35.0, 344)
		draw_circle(pc, 14.5, Color(1, 1, 1, 0.45))
		draw_circle(pc, 13, GameData.PAINTS[i][4])
		if int(Save.paints[Save.car]) == i:
			draw_arc(pc, 17, 0, TAU, 32, PAPER, 2.5, true)
		_b("paint:%d" % i, Rect2(pc.x - 17, pc.y - 20, 34, 40))
	# 底部：地图卡
	var cw := minf(178.0, (w - safe_l - safe_r - 330.0 - 36.0) / 4.0)
	var cy := h - 128.0 - safe_b
	for i in GameData.MAPS.size():
		var r := Rect2(x + i * (cw + 12), cy, cw, 112)
		var sel := i == Save.map
		var dn := _b("map:%d" % i, r)
		if thumbs[i]:
			var tx: Texture2D = thumbs[i]
			var ar := r.size.x / r.size.y
			var ts := tx.get_size()
			var sw := ts.y * ar
			draw_texture_rect_region(tx, r, Rect2((ts.x - sw) * 0.5, 0, sw, ts.y), Color(1, 1, 1) if sel else Color(0.62, 0.62, 0.62))
		else:
			draw_rect(r, Color(GameData.MAPS[i]["accent"], 0.4))
		draw_polygon(PackedVector2Array([r.position + Vector2(0, 50), Vector2(r.end.x, r.position.y + 50), r.end, Vector2(r.position.x, r.end.y)]), PackedColorArray([Color(INK, 0), Color(INK, 0), Color(INK, 0.9), Color(INK, 0.9)]))
		_txt(f_zh, GameData.MAPS[i]["name"], Vector2(r.position.x + 10, r.end.y - 12), 23, PAPER)
		draw_rect(r, GameData.MAPS[i]["accent"] if sel else Color(1, 1, 1, 0.35 if dn else 0.16), false, 3.5 if sel else 1.5)
	# 选项
	var ow := 4 * cw + 36
	var oy := cy - 56
	draw_rect(Rect2(x - 12, oy - 26, ow + 30, 74), Color(INK, 0.45))
	_seg("weather", m["weathers"], Save.weather[Save.map], Rect2(x, oy, ow * 0.42, 40))
	_seg("mode", GameData.MODES, Save.mode, Rect2(x + ow * 0.445, oy, ow * 0.29, 40))
	_seg("assist", GameData.ASSISTS, Save.assist, Rect2(x + ow * 0.76, oy, ow * 0.24, 40))
	_txt(f_body, "天气", Vector2(x, oy - 8), 14, Color(PAPER, 0.9))
	_txt(f_body, "模式", Vector2(x + ow * 0.445, oy - 8), 14, Color(PAPER, 0.9))
	_txt(f_body, "操控手感", Vector2(x + ow * 0.76, oy - 8), 14, Color(PAPER, 0.9))
	# 开始
	var sr := Rect2(rx - 300, h - 128 - safe_b, 278, 72)
	var sd := _b("start", sr)
	_skew(sr, accent.lightened(0.25) if sd else accent)
	_txt(f_zh, "开始", sr.get_center() + Vector2(6, 14), 40, INK, HORIZONTAL_ALIGNMENT_CENTER)
	var ar2 := Rect2(rx - 300, h - 186 - safe_b, 278, 46)
	var ad := _b("auto", ar2)
	_skew(ar2, Color(PAPER, 0.95) if ad else Color(1, 1, 1, 0.16))
	_txt(f_zh, "自动漂移一圈", ar2.get_center() + Vector2(4, 9), 24, INK if ad else PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_num2, "%d Hz" % int(main.perf.target), Vector2(rx - 22, h - 14 - safe_b), 15, Color(PAPER, 0.5), HORIZONTAL_ALIGNMENT_RIGHT)
	_draw_update_banner(Rect2(w * 0.5 - 230, 16, 460, 44))
	# 本机自检发现修改：主菜单上也一直显示横幅（放在选项条上面，不挡地图卡）
	lan_banners(oy - 72)

# 主菜单顶部：联网更新（有新版本、下载进度、下好了重开、要重新安装、失败重试）
func _draw_update_banner(r: Rect2) -> void:
	var u: Update = main.upd
	if u == null:
		return
	var txt := ""
	var id := ""
	var hot := false
	match u.state:
		Update.S.AVAILABLE:
			txt = "%s · 下载更新 %.0f MB" % [u.msg, u.size_mb()]
			id = "upd_go"
			hot = true
		Update.S.NEED_FULL:
			txt = u.msg + ("（点此下载安装包）" if OS.get_name() != "iOS" else "（用电脑重新签名安装）")
			id = "upd_full"
		Update.S.DOWNLOADING:
			txt = "正在下载更新 %d%%" % int(u.progress * 100.0)
		Update.S.VERIFYING:
			txt = "正在校验更新…"
		Update.S.READY:
			txt = "更新已下好 · 点此重启生效" if u.can_restart() else "更新已下好 · 完全关闭游戏再打开就生效"
			id = "upd_restart"
			hot = true
		Update.S.ERROR:
			txt = "更新失败：%s · 点此重试" % u.msg
			id = "upd_check"
		_:
			return
	var dn := _b(id, r) if id != "" else false
	_skew(r, Color(accent, 0.95) if (hot or dn) else Color(INK, 0.82))
	_skew_line(r, accent, 1.5)
	if u.state == Update.S.DOWNLOADING:
		draw_rect(Rect2(r.position.x + 12, r.end.y - 6, (r.size.x - 24) * u.progress, 3), PAPER)
	var fs := 19
	while fs > 12 and f_zh.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > r.size.x - 28.0:
		fs -= 1
	_txt(f_zh, txt, r.get_center() + Vector2(4, fs * 0.36), fs, INK if (hot or dn) else PAPER, HORIZONTAL_ALIGNMENT_CENTER)

func _row(y: float, title: String, desc: String, x: float) -> void:
	_txt(f_zh, title, Vector2(x, y + 22), 24, PAPER)
	# 说明只能占左边一栏（右边 320 处起是按钮）：太长就缩小字号，最小 10
	var fs := 13
	while fs > 10 and f_body.get_string_size(desc, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > 300.0:
		fs -= 1
	_txt(f_body, desc, Vector2(x, y + 44), fs, Color(PAPER, 0.55))

func _draw_settings() -> void:
	var w := size.x
	var h := size.y
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.02, 0.03, 0.88))
	var x := maxf(safe_l + 20, w * 0.5 - 520)
	_txt(f_zh, "设置", Vector2(x, 62), 44, PAPER)
	_skew(Rect2(x, 74, 120, 4), accent, 0.5)
	var cx := x + 320
	var cw := 480.0
	var y := 96.0
	if Desk.active:
		_draw_settings_desk(x, cx, cw, y)
		_draw_settings_foot(x)
		return
	_row(y, "转向方式", "滑动：左半屏按住左右拖；重力：倾斜手机", x)
	_seg("set_steer", ["滑动", "按键", "重力"], Save.steer_mode, Rect2(cx, y, cw, 42))
	y += 62
	_row(y, "转向灵敏度", "%.2f" % Save.steer_sens, x)
	var sr := Rect2(cx, y + 6, cw, 30)
	_b("slider:sens", sr)
	draw_rect(Rect2(sr.position.x, sr.position.y + 12, sr.size.x, 6), Color(1, 1, 1, 0.18))
	var u := (Save.steer_sens - 0.5) / 1.5
	draw_rect(Rect2(sr.position.x, sr.position.y + 12, sr.size.x * u, 6), accent)
	draw_circle(Vector2(sr.position.x + sr.size.x * u, sr.position.y + 15), 14, PAPER)
	y += 62
	_row(y, "自动油门", "一直给油，只管方向、刹车和手刹", x)
	_seg("set_gas", ["关", "开"], int(Save.auto_throttle), Rect2(cx, y, cw * 0.6, 42))
	y += 62
	_row(y, "画质", "流畅最省电；动态分辨率会自动保住帧率", x)
	_seg("set_q", ["流畅", "均衡", "精致"], Save.quality, Rect2(cx, y, cw, 42))
	y += 62
	_row(y, "显示帧率", "右上角显示实时帧率和渲染分辨率", x)
	_seg("set_fps", ["关", "开"], int(Save.show_fps), Rect2(cx, y, cw * 0.6, 42))
	y += 62
	_row(y, "声音", "发动机、轮胎和提示音", x)
	_seg("set_snd", ["关", "开"], int(Save.sound), Rect2(cx, y, cw * 0.6, 42))
	y += 62
	_row(y, "震动", "撞击和漂移时震动", x)
	_seg("set_hap", ["关", "开"], int(Save.haptics), Rect2(cx, y, cw * 0.6, 42))
	_draw_settings_foot(x)

# 画质说明里的放大方式：Desk.upscaler_name() 是 "MetalFX"（Apple 芯片的空间超分）或 "双线性"
static func _upscale_text() -> String:
	return "MetalFX 超分" if Desk.upscaler_name() == "MetalFX" else "双线性放大"

# 桌面版设置：没有触屏转向和震动，多一个全屏
func _draw_settings_desk(x: float, cx: float, cw: float, y: float) -> void:
	_row(y, "全屏", "F 键随时切换", x)
	_seg("set_full", ["关", "开"], int(Save.fullscreen), Rect2(cx, y, cw * 0.6, 42))
	y += 62
	_row(y, "自动油门", "一直给油，只管方向、刹车和手刹", x)
	_seg("set_gas", ["关", "开"], int(Save.auto_throttle), Rect2(cx, y, cw * 0.6, 42))
	y += 62
	_row(y, "画质", "均衡起 %s、4 倍抗锯齿；掉帧自动降分辨率" % _upscale_text(), x)
	_seg("set_q", ["流畅", "均衡", "精致"], Save.quality, Rect2(cx, y, cw, 42))
	y += 62
	_row(y, "显示帧率", "右上角显示实时帧率和渲染分辨率", x)
	_seg("set_fps", ["关", "开"], int(Save.show_fps), Rect2(cx, y, cw * 0.6, 42))
	y += 62
	_row(y, "声音", "发动机、轮胎和提示音", x)
	_seg("set_snd", ["关", "开"], int(Save.sound), Rect2(cx, y, cw * 0.6, 42))

func _draw_settings_foot(x: float) -> void:
	var w := size.x
	var h := size.y
	var br := Rect2(x, h - 62 - safe_b, 160, 46)
	_skew(br, accent if _b("back", br) else PAPER)
	_txt(f_zh, "返回", br.get_center() + Vector2(4, 9), 24, INK, HORIZONTAL_ALIGNMENT_CENTER)
	var kr := Rect2(x + 190, h - 62 - safe_b, 160, 46)
	_skew(kr, Color(1, 1, 1, 0.3 if _b("credits", kr) else 0.14))
	_txt(f_zh, "素材署名", kr.get_center() + Vector2(4, 9), 22, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var ur := Rect2(x + 380, h - 62 - safe_b, 160, 46)
	_skew(ur, Color(1, 1, 1, 0.3 if _b("upd_check", ur) else 0.14))
	_txt(f_zh, "检查更新", ur.get_center() + Vector2(4, 9), 22, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var u: Update = main.upd
	if u != null:
		var vt := u.version_text() + ((" · " + u.msg) if u.msg != "" else "")
		_txt(f_body, vt, Vector2(w - safe_r - 20, h - 54 - safe_b), 14, Color(PAPER, 0.6), HORIZONTAL_ALIGNMENT_RIGHT)
	var p: Perf = main.perf
	var up := (" · %s" % _upscale_text()) if Desk.active and p.scale < 0.98 else ""
	_txt(f_body, "屏幕刷新率 %d Hz · 不限制帧率 · 当前渲染分辨率 %d%%%s" % [int(p.target), int(p.scale * 100.0 + 0.5), up], Vector2(w - safe_r - 20, h - 34 - safe_b), 14, Color(PAPER, 0.6), HORIZONTAL_ALIGNMENT_RIGHT)

func _big(id: String, label: String, r: Rect2, hot := false) -> void:
	var dn := _b(id, r)
	_skew(r, accent if (hot or dn) else Color(1, 1, 1, 0.14))
	_txt(f_zh, label, r.get_center() + Vector2(4, 10), 27, INK if (hot or dn) else PAPER, HORIZONTAL_ALIGNMENT_CENTER)

func _draw_pause() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.02, 0.03, 0.72))
	var c := size * 0.5
	_txt(f_zh, "暂停", c + Vector2(0, -170), 64, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var ids := [["resume", "继续"], ["restart", "重新开始"], ["auto", "自动漂移一圈"], ["settings", "设置"], ["menu", "返回菜单"]]
	if main.net_on():
		ids = [["resume", "继续"], ["restart", "结束本局，回房间" if main.net.is_host() else ""], ["settings", "设置"], ["menu", "离开房间"]]
		_txt(f_body, "联机时比赛不会停：车原地刹住，这时别人能穿过你", c + Vector2(0, 150), 15, Color(PAPER, 0.7), HORIZONTAL_ALIGNMENT_CENTER)
	for i in ids.size():
		var r := Rect2(c.x - 170, c.y - 130 + i * 62, 330, 52)
		if ids[i][1] == "":
			_skew(r, Color(1, 1, 1, 0.05))
			_txt(f_zh, "联机中不能重开", r.get_center() + Vector2(4, 10), 25, Color(PAPER, 0.4), HORIZONTAL_ALIGNMENT_CENTER)
			continue
		_big(ids[i][0], ids[i][1], r, i == 0)

func _draw_result() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.02, 0.03, 0.78))
	var c := size * 0.5
	_txt(f_zh, "挑战结束", c + Vector2(0, -190), 46, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_num, Score.fmt_num(int(result.get("total", 0))), c + Vector2(0, -80), 110, accent, HORIZONTAL_ALIGNMENT_CENTER)
	if result.get("record", false):
		_txt(f_zh, "新纪录", c + Vector2(0, -40), 28, Color(1, 0.85, 0.3), HORIZONTAL_ALIGNMENT_CENTER)
	elif String(result.get("void", "")) != "":
		_txt(f_zh, "本次成绩不计入纪录：" + String(result["void"]), c + Vector2(0, -40), 24, Color(1, 0.45, 0.35), HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_body, "最佳单次 %s    最大角度 %d°" % [Score.fmt_num(int(result.get("best", 0))), int(result.get("peak", 0))], c + Vector2(0, 6), 20, Color(PAPER, 0.85), HORIZONTAL_ALIGNMENT_CENTER)
	_big("restart", "再来一次", Rect2(c.x - 300, c.y + 60, 280, 60), true)
	_big("menu", "返回菜单", Rect2(c.x + 20, c.y + 60, 280, 60))

func _draw_credits() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.02, 0.03, 0.95))
	var x := maxf(safe_l + 20, 40.0)
	_txt(f_zh, "素材署名与许可", Vector2(x, 46), 32, PAPER)
	if credits.is_empty():
		var f := FileAccess.open("res://CREDITS.txt", FileAccess.READ)
		credits = f.get_as_text().split("\n") if f else PackedStringArray(["缺少 CREDITS.txt"])
	var y := 78.0
	for i in range(1, credits.size()):
		var s := credits[i].strip_edges()
		if s == "":
			y += 5.0
			continue
		var fs := 14
		while fs > 9 and f_body.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > size.x - x - safe_r - 16.0:
			fs -= 1
		_txt(f_body, s, Vector2(x, y), fs, Color(PAPER, 0.88))
		y += 18.0
	var br := Rect2(size.x - safe_r - 190, 14, 160, 42)
	_skew(br, accent if _b("back2", br) else PAPER)
	_txt(f_zh, "返回", br.get_center() + Vector2(4, 9), 24, INK, HORIZONTAL_ALIGNMENT_CENTER)

func _draw_help() -> void:
	var h := size.y
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.02, 0.03, 0.9))
	var x := maxf(safe_l + 20, size.x * 0.5 - 520)
	_txt(f_zh, "操作", Vector2(x, 62), 44, PAPER)
	_skew(Rect2(x, 74, 120, 4), accent, 0.5)
	# 拟真档说明与 Windows 版 v2.10 同文；太长，分两行（第二行以空格开头，不画色条）
	var lines := ["左半屏：转向（滑动 / 按键 / 重力，可在设置里改）", "右半屏：油门、刹车（停住后再按是倒车）、手刹",
		"起漂：车速 30 以上，打方向 + 点一下手刹，然后踩住油门、方向继续往弯里打", "收漂：松开方向或反打，马上回正；连漂：反方向 + 再点手刹",
		"拟真手感：像地平线开着车身稳定：平时打方向、给油不会滑出去；",
		"  拉手刹甩起来以后不再帮你拉回，要自己反打收车，甩过 90 度会一直倒着滑，也能做 360。",
		"自动漂移：每个弯都漂、带 360°，碰任意驾驶键接管，跑完一圈复位",
		"训练场：复位键原地扶正，1 秒内连按两次回起点并复原所有道具", "支持蓝牙手柄：左摇杆转向，RT 油门，LT 刹车，A 手刹",
		"漂移加速：漂得越久，出弯加速越猛（Lv1–3）；撞墙会大幅掉速并失速一会儿，贴墙直冲反而慢",
		"联机竞速道具：开过道具箱拿到道具，点“道具”键用（键盘 E、手柄 LB）：氮气、油渍、震荡雷、冲击波、护盾",
		RaceHud.HELP_LINE]
	if Desk.active:
		lines[0] = "键盘：W / ↑ 油门，S / ↓ 刹车（停住后再按是倒车），A D / ← → 转向，空格 手刹"
		lines[1] = "R 复位，C 换视角，Esc / P 暂停，回车开始 / 继续，F 全屏，E 用道具"
		lines[8] = "手柄：左摇杆转向，RT 油门，LT 刹车，A / RB 手刹，Y 复位，X 换视角，LB 道具，Start 暂停"
	for i in lines.size():
		if not lines[i].begins_with(" "):
			_skew(Rect2(x, 104 + i * 38, 8, 22), accent, 0.3)
		_txt(f_body, lines[i], Vector2(x + 24, 122 + i * 38), 18, PAPER)
	var br := Rect2(x, h - 62 - safe_b, 160, 46)
	_skew(br, accent if _b("back", br) else PAPER)
	_txt(f_zh, "返回", br.get_center() + Vector2(4, 9), 24, INK, HORIZONTAL_ALIGNMENT_CENTER)

# ------------------------------------------------------------------ 局域网联机界面（和 Windows / Mac 版同一套流程）
var lan_modal := ""             # "" create msg text
var lan_msg := ""
var lan_tab := 0                # 0 = 局域网，1 = 联网房间（经服务器中转）
var lan_c := {"map": 0, "free": false, "weather": 0, "items": true, "private": false, "chaos": false}
var lan_text_kind := ""
var lan_edit: LineEdit = null
var lan_pending := ""           # 手动输入的地址：找到这个地址的房间就自动加入
var lan_pending_t := 0.0
var lan_addr := ""             # 本机地址（每 2 秒刷新一次，不要每帧查网卡）
var lan_addr_t := -9.0
var lan_notice := ""           # 反作弊踢人等通知：房间 / 等待界面底部横幅显示 6 秒（比赛中走 show_callout）
var lan_notice_t := -99.0

func lan_notice_show(s: String) -> void:
	if s == "":
		return
	lan_notice = s
	lan_notice_t = t

# 警告标记（字体里没有 ⚠，自己画一个黄色三角 + 叹号），c = 三角形中心
func lan_warn_mark(c: Vector2, sz: float) -> void:
	var hh := sz * 0.5
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -hh), c + Vector2(hh * 1.1, hh * 0.8), c + Vector2(-hh * 1.1, hh * 0.8)]), Color(1.0, 0.78, 0.15))
	draw_rect(Rect2(c.x - sz * 0.06, c.y - hh * 0.45, sz * 0.12, hh * 0.75), INK)
	draw_rect(Rect2(c.x - sz * 0.06, c.y + hh * 0.42, sz * 0.12, sz * 0.12), INK)

# 联机界面底部的横幅：本机自检发现修改（一直显示）、最近的踢人通知（6 秒）。y0 ≥ 0：第一条横幅的位置（主菜单上往上放）
func lan_banners(y0 := -1.0) -> void:
	var y := y0 if y0 >= 0.0 else size.y - 46 - safe_b
	if Guard.tampered != "":
		var r := Rect2(safe_l, y, size.x - safe_l - safe_r, 36)
		draw_rect(r, Color(0.55, 0.06, 0.05, 0.92))
		var tw0 := f_zh.get_string_size(Guard.TAMPER_TEXT, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
		lan_warn_mark(r.get_center() + Vector2(-tw0 * 0.5 - 18, 0), 20)
		_txt(f_zh, Guard.TAMPER_TEXT, r.get_center() + Vector2(0, 7), 20, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
		y -= 42
	if lan_notice != "" and t - lan_notice_t < 6.0:
		var a := clampf((6.0 - (t - lan_notice_t)) / 0.5, 0.0, 1.0)
		var tw := f_zh.get_string_size(lan_notice, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
		var r2 := Rect2(size.x * 0.5 - tw * 0.5 - 24, y, tw + 48, 36)
		draw_rect(r2, Color(0.30, 0.05, 0.04, 0.9 * a))
		_txt(f_zh, lan_notice, r2.get_center() + Vector2(0, 7), 20, Color(1, 0.85, 0.8, a), HORIZONTAL_ALIGNMENT_CENTER)

func lan_show(s: String) -> void:
	if s == "":
		return
	lan_close_modal()
	lan_msg = s
	lan_modal = "msg"

func lan_close_modal() -> void:
	lan_modal = ""
	if lan_edit != null:
		lan_edit.queue_free()
		lan_edit = null
		DisplayServer.virtual_keyboard_hide()

func lan_text(kind: String, init: String) -> void:
	lan_close_modal()
	lan_text_kind = kind
	lan_modal = "text"
	lan_edit = LineEdit.new()
	lan_edit.text = init
	lan_edit.max_length = 21 if kind == "ip" else (4 if kind == "code" else 16)
	lan_edit.placeholder_text = "例如 192.168.1.23" if kind == "ip" else ("例如 K7QX" if kind == "code" else "车手名")
	lan_edit.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER_DECIMAL if kind == "ip" else LineEdit.KEYBOARD_TYPE_DEFAULT
	lan_edit.add_theme_font_override("font", f_zh)
	lan_edit.add_theme_font_size_override("font_size", 28)
	lan_edit.size = Vector2(520, 54)
	lan_edit.position = Vector2(size.x * 0.5 - 260, size.y * 0.5 - 70)
	lan_edit.text_submitted.connect(func(_t): action.emit("lan_text_ok"))
	add_child(lan_edit)
	lan_edit.grab_focus()
	lan_edit.caret_column = lan_edit.text.length()

func lan_text_value() -> String:
	return lan_edit.text if lan_edit != null else ""

func _lan_tick() -> void:
	var net: Net = main.net
	if net == null:
		return
	if t - lan_addr_t > 2.0:
		lan_addr_t = t
		var ips := Net.local_ipv4()
		lan_addr = net.local_address() if net.active() else (String(ips[0]) if ips.size() > 0 else "")
	if lan_pending != "" and not net.active() and not net.joining():
		for i in net.rooms.size():
			if String(net.rooms[i].get("ip", "")) == lan_pending:
				lan_pending = ""
				action.emit("lan_join:%d" % i)
				return
		if Net.now() - lan_pending_t > 6.0:
			lan_pending = ""
			lan_show("这个地址上没找到房间：确认房主已经创建房间、两边在同一个 Wi-Fi，并允许了“查找本地网络设备”")

static func _plat_name(p: String) -> String:
	match p:
		"win":
			return "Windows"
		"mac":
			return "Mac"
		"ios":
			return "iPhone"
		"android":
			return "安卓"
		"linux":
			return "Linux"
		"py":
			return "测试程序"
	return p

static func _car_name(id: String) -> String:
	for c in GameData.cars:
		if c["id"] == id:
			return String(c["name"])
	return id

static func _ms(v: int) -> String:
	if v < 0:
		return "—"
	var cs := v / 10
	return "%d:%02d.%02d" % [cs / 6000, (cs / 100) % 60, cs % 100]

func _btn(id: String, label: String, r: Rect2, hot := false, sz := 22) -> void:
	var dn := _b(id, r)
	_skew(r, accent if (hot or dn) else Color(1, 1, 1, 0.14))
	_txt(f_zh, label, r.get_center() + Vector2(4, sz * 0.36), sz, INK if (hot or dn) else PAPER, HORIZONTAL_ALIGNMENT_CENTER)

func _draw_lan() -> void:
	var net: Net = main.net
	var w := size.x
	var h := size.y
	draw_rect(Rect2(Vector2.ZERO, size), Color(INK, 0.82))
	var x := safe_l + 6
	var room_view := net.active() and net.phase() == "lobby"
	# 联网房间（经服务器中转）：在会话里看会话走的是哪条路，否则看选的是哪个页签
	var online: bool = net.via_relay if (room_view or net.joining()) else lan_tab == 1
	_skew(Rect2(x, 26, 7, 34), accent, 0.34)
	if room_view:
		_txt(f_zh, String(net.room.get("name", "")), Vector2(x + 22, 58), 38, PAPER)
	else:
		_txt(f_zh, "联机", Vector2(x + 22, 58), 38, PAPER)
		_seg("lan_tab", ["局域网", "联网房间"], lan_tab, Rect2(x + 112, 22, 300, 42))
	var sub := ""
	if room_view and online:
		sub = "你是房主 · 把右上角的房间号告诉朋友，在“联网房间”里输入就能加入" if net.is_host() else ("已加入联网房间 · 延迟 %dms · 等房主开始" % int(net.rtt_ms))
	elif room_view:
		sub = ("你是房主 · 别人找不到房间时，让对方输入：%s" % lan_addr) if net.is_host() else ("已加入 · 延迟 %dms · 等房主开始" % int(net.rtt_ms))
	elif online:
		sub = "不在同一个 Wi-Fi 也能一起玩：经服务器中转，手机流量也行，电脑、Mac、iPhone 可以同房间"
	else:
		sub = "同一个 Wi-Fi 下的房间会自动出现，电脑、Mac、iPhone 可以同房间"
	_txt(f_body, sub, Vector2(x + 22, 86), 14, Color(PAPER, 0.75))
	var lw := w - safe_l - safe_r - 330.0
	var rx := w - safe_r - 300.0
	if room_view:
		_draw_lan_players(Rect2(x, 104, lw, 0), false)
		_draw_lan_room_side(rx)
		if online:
			_draw_room_code(Rect2(rx, 12, 288, 84))
	elif online:
		_draw_relay_rooms(Rect2(x, 104, lw, 0))
		_btn("lan_create", "创建联网房间", Rect2(rx, 104, 288, 60), true, 28)
		_btn("lan_code", "输入房间号加入", Rect2(rx, 176, 288, 46))
		_btn("lan_name", "车手名：%s" % Save.net_name, Rect2(rx, 232, 288, 46), false, 20)
		_btn("lan_back", "返回", Rect2(rx, 288, 288, 46))
		_txt(f_zh, "车辆：%s" % GameData.cars[Save.car]["name"], Vector2(rx + 4, 376), 20, PAPER)
		var conn_ok := net.relay != null and net.relay.is_ready()
		_txt(f_body, net.relay_status_text(), Vector2(rx + 4, 404), 14, Color(0.5, 0.95, 0.6, 0.9) if conn_ok else Color(1, 0.75, 0.4, 0.9))
		_txt(f_body, "私密房间不在列表里，输入房间号加入", Vector2(rx + 4, 428), 13, Color(PAPER, 0.55))
	else:
		_draw_lan_rooms(Rect2(x, 104, lw, 0))
		_btn("lan_create", "创建房间", Rect2(rx, 104, 288, 60), true, 28)
		_btn("lan_ip", "输入 IP 加入", Rect2(rx, 176, 288, 46))
		_btn("lan_name", "车手名：%s" % Save.net_name, Rect2(rx, 232, 288, 46), false, 20)
		_btn("lan_back", "返回", Rect2(rx, 288, 288, 46))
		_txt(f_zh, "车辆：%s" % GameData.cars[Save.car]["name"], Vector2(rx + 4, 376), 20, PAPER)
		_txt(f_body, ("本机地址：" + lan_addr) if lan_addr != "" else "本机地址：没连 Wi-Fi", Vector2(rx + 4, 404), 14, Color(PAPER, 0.65))
		_txt(f_body, "第一次会问“查找本地网络设备”，请选允许", Vector2(rx + 4, 428), 13, Color(PAPER, 0.55))
	if net.joining():
		btns.clear()
		draw_rect(Rect2(Vector2.ZERO, size), Color(INK, 0.6))
		var jt := "正在连接联网服务器" if (net.via_relay and net.host_ip == "") else "正在加入房间"
		if net.via_relay and net.relay_code != "":
			jt += " " + net.relay_code
		_txt(f_zh, jt + ".".repeat(1 + int(t * 2.0) % 3), size * 0.5 + Vector2(0, -10), 34, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
		_btn("lan_join_cancel", "取消", Rect2(w * 0.5 - 110, h * 0.5 + 30, 220, 48))
	lan_banners()
	_draw_lan_modal()

# 联网房间的房间号（房主 / 客户端的房间界面右上角，大字）+ 到服务器的延迟
func _draw_room_code(r: Rect2) -> void:
	var net: Net = main.net
	draw_rect(r, Color(1, 1, 1, 0.08))
	draw_rect(Rect2(r.position, Vector2(6, r.size.y)), accent)
	if net.relay_code == "":
		_txt(f_zh, "正在连接服务器" + ".".repeat(1 + int(t * 2.0) % 3), r.position + Vector2(22, r.size.y * 0.5 + 9), 22, PAPER)
		return
	_txt(f_body, "房间号", r.position + Vector2(22, 26), 14, Color(PAPER, 0.75))
	_txt(f_num, net.relay_code, r.position + Vector2(22, r.size.y - 14), 46, accent)
	var conn_ok := net.relay != null and net.relay.is_ready()
	var st := ("延迟 %d ms" % roundi(net.relay_rtt())) if conn_ok else "重连中…"
	_txt(f_body, st, Vector2(r.end.x - 12, r.position.y + 26), 13, Color(PAPER, 0.7) if conn_ok else Color(1, 0.75, 0.4), HORIZONTAL_ALIGNMENT_RIGHT)
	if net.relay_private and net.is_host():
		_txt(f_zh, "私密", Vector2(r.end.x - 12, r.end.y - 16), 16, Color(1, 0.8, 0.3), HORIZONTAL_ALIGNMENT_RIGHT)

# 联网房间列表（中转服务器 LIST，每 2 秒刷新）
func _draw_relay_rooms(r: Rect2) -> void:
	var net: Net = main.net
	if net.relay_rooms.is_empty():
		var box := Rect2(r.position.x, r.position.y, r.size.x, 250)
		draw_rect(box, Color(1, 1, 1, 0.05))
		var conn_ok := net.relay != null and net.relay.is_ready()
		var head := "暂时没有公开的房间" if conn_ok else net.relay_status_text()
		_txt(f_zh, head, box.position + Vector2(28, 50), 28, PAPER if conn_ok else Color(1, 0.8, 0.5))
		var lines := ["点“创建联网房间”，把房间号告诉朋友", "朋友点“输入房间号加入”，或者在这个列表里点你的房间", "不在同一个 Wi-Fi 也行：手机流量、不同城市都能一起玩", "需要能上网；网络断了 15 秒内会自动重连"]
		for i in lines.size():
			_txt(f_body, lines[i], box.position + Vector2(28, 96 + i * 32), 15, Color(PAPER, 0.75))
		return
	for i in mini(net.relay_rooms.size(), 7):
		var rm: Dictionary = net.relay_rooms[i]
		var q := Rect2(r.position.x, r.position.y + i * 64.0, r.size.x, 56)
		var dn := _b("lan_join:%d" % i, q)
		draw_rect(q, Color(1, 1, 1, 0.16 if dn else 0.07))
		var mi := GameData.map_index(String(rm.get("map", "")))
		draw_rect(Rect2(q.position, Vector2(6, q.size.y)), GameData.MAPS[mi]["accent"])
		_txt(f_zh, String(rm.get("name", "")), q.position + Vector2(20, 26), 22, PAPER)
		var mode := "自由驾驶" if rm.get("mode", "") == "free" else ("竞速 3 圈 · 道具" if rm.get("items", false) else "竞速 3 圈")
		if rm.get("chaos", false):
			mode += " · 随机效果"
		_txt(f_body, "%s · %s · %s · 房间号 %s" % [String(rm.get("host", "")), GameData.MAPS[mi]["name"], mode, String(rm.get("code", ""))], q.position + Vector2(20, 47), 13, Color(PAPER, 0.7))
		var ph := String(rm.get("phase", ""))
		var busy := bool(rm.get("lock", false)) or (ph != "lobby" and ph != "free")
		var badge := "比赛中" if busy else ("自由驾驶中" if ph == "free" else "等待中")
		# 本机屏蔽表里的房主（刚被检测到作弊，30 分钟，规格13 §4.2）
		if HostWatch.is_blocked_relay(rm):
			_room_blocked_badge(q)
		else:
			_txt(f_zh, badge, Vector2(q.end.x - 96, q.position.y + 34), 18, Color(1, 0.6, 0.25) if busy else Color(0.4, 0.9, 0.6), HORIZONTAL_ALIGNMENT_RIGHT)
		_txt(f_num, "%d/%d" % [int(rm.get("players", 0)), int(rm.get("max", 8))], Vector2(q.end.x - 16, q.position.y + 38), 30, PAPER, HORIZONTAL_ALIGNMENT_RIGHT)

# 房间列表上被屏蔽的房主：“⚠ 房主刚被检测到作弊”（字体里没有 ⚠，画黄色三角）
func _room_blocked_badge(q: Rect2) -> void:
	var txt := HostWatch.BLOCKED_TEXT.trim_prefix("⚠ ")
	var tw := f_zh.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
	var x1 := q.end.x - 96
	lan_warn_mark(Vector2(x1 - tw - 14, q.position.y + 28), 16)
	_txt(f_zh, txt, Vector2(x1, q.position.y + 34), 16, Color(1, 0.55, 0.35), HORIZONTAL_ALIGNMENT_RIGHT)

func _draw_lan_rooms(r: Rect2) -> void:
	var net: Net = main.net
	if net.rooms.is_empty():
		var box := Rect2(r.position.x, r.position.y, r.size.x, 250)
		draw_rect(box, Color(1, 1, 1, 0.05))
		_txt(f_zh, "正在搜索房间" + ".".repeat(1 + int(t * 2.0) % 3), box.position + Vector2(28, 50), 28, PAPER)
		var lines := ["没有房间就点“创建房间”，让朋友在他那边加入", "iPhone 第一次会问“查找本地网络设备”：选允许", "电脑上第一次会弹防火墙提示：勾选“专用网络”并允许", "找不到？用右边“输入 IP 加入”，房主的房间界面上有地址"]
		for i in lines.size():
			_txt(f_body, lines[i], box.position + Vector2(28, 96 + i * 32), 15, Color(PAPER, 0.75))
		return
	for i in mini(net.rooms.size(), 7):
		var rm: Dictionary = net.rooms[i]
		var q := Rect2(r.position.x, r.position.y + i * 64.0, r.size.x, 56)
		var dn := _b("lan_join:%d" % i, q)
		draw_rect(q, Color(1, 1, 1, 0.16 if dn else 0.07))
		var mi := GameData.map_index(String(rm.get("map", "")))
		draw_rect(Rect2(q.position, Vector2(6, q.size.y)), GameData.MAPS[mi]["accent"])
		_txt(f_zh, String(rm.get("name", "")), q.position + Vector2(20, 26), 22, PAPER)
		var mode := "自由驾驶" if rm.get("mode", "") == "free" else ("竞速 3 圈 · 道具" if rm.get("items", false) else "竞速 3 圈")
		if rm.get("chaos", false):
			mode += " · 随机效果"
		_txt(f_body, "%s · %s · %s · %s" % [rm.get("host_name", ""), _plat_name(String(rm.get("plat", ""))), GameData.MAPS[mi]["name"], mode], q.position + Vector2(20, 47), 13, Color(PAPER, 0.7))
		var ph := String(rm.get("phase", ""))
		var bad := String(rm.get("c", "")) != Net.CONTENT
		var badge := "版本不同" if bad else ("等待中" if ph == "lobby" else ("自由驾驶中" if ph == "free" else "比赛中"))
		var bc := Color(1, 0.3, 0.3) if bad else (Color(0.4, 0.9, 0.6) if ph == "lobby" or ph == "free" else Color(1, 0.6, 0.25))
		if HostWatch.is_blocked_lan(rm):
			_room_blocked_badge(q)
		else:
			_txt(f_zh, badge, Vector2(q.end.x - 96, q.position.y + 34), 18, bc, HORIZONTAL_ALIGNMENT_RIGHT)
		_txt(f_num, "%d/%d" % [int(rm.get("players", 0)), int(rm.get("max", 8))], Vector2(q.end.x - 16, q.position.y + 38), 30, PAPER, HORIZONTAL_ALIGNMENT_RIGHT)

func _draw_lan_players(r: Rect2, results: bool) -> void:
	var net: Net = main.net
	var list: Array = net.room.get("players", []).duplicate()
	if results:
		list.sort_custom(func(a, b): return (int(a.get("rank", 0)) if int(a.get("rank", 0)) > 0 else 99) < (int(b.get("rank", 0)) if int(b.get("rank", 0)) > 0 else 99))
	var rh := 40.0 if results else 50.0
	var n := Net.MAX_PLAYERS if not results else list.size()
	for i in n:
		var q := Rect2(r.position.x, r.position.y + i * (rh + 6.0), r.size.x, rh)
		if i >= list.size():
			draw_rect(q, Color(1, 1, 1, 0.025))
			_txt(f_body, "空位", q.position + Vector2(20, 30), 14, Color(PAPER, 0.4))
			continue
		var p: Dictionary = list[i]
		var me := int(p["slot"]) == net.slot
		draw_rect(q, Color(accent, 0.30) if me else Color(1, 1, 1, 0.07))
		var xx := q.position.x + 16
		if results:
			var rk := int(p.get("rank", 0))
			_txt(f_num, str(rk) if rk > 0 else "—", Vector2(xx + 12, q.position.y + 30), 28, Color(1, 0.8, 0.3) if rk == 1 else PAPER, HORIZONTAL_ALIGNMENT_CENTER)
			xx += 46
		var nm := String(p.get("name", ""))
		var nsz := 19 if results else 21
		_txt(f_zh, nm, Vector2(xx, q.position.y + (18 if results else 22)), nsz, PAPER)
		# 反作弊：房主记的违规分高、或本机检查这辆车的数据异常 → 名字后面标“数据异常”
		if net.flagged(int(p["slot"])):
			var nx := xx + f_zh.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, nsz).x + 16
			lan_warn_mark(Vector2(nx, q.position.y + (12 if results else 15)), 16)
			_txt(f_zh, "数据异常", Vector2(nx + 12, q.position.y + (18 if results else 22)), 16, Color(1, 0.78, 0.2))
		var tag := _plat_name(String(p.get("plat", "")))
		if int(p["slot"]) == 0:
			tag += " · 房主"
		if me:
			tag += " · 你"
		_txt(f_body, "%s · %s" % [_car_name(String(p.get("car", ""))), tag], Vector2(xx, q.position.y + (34 if results else 41)), 12, Color(PAPER, 0.7))
		if results:
			var fin := int(p.get("finish_ms", -1))
			var txt := _ms(fin) if fin >= 0 else ("未完成" if net.phase() == "results" else "比赛中")
			_txt(f_num if fin >= 0 else f_zh, txt, Vector2(q.end.x - 150, q.position.y + 29), 24 if fin >= 0 else 19, PAPER if fin >= 0 else Color(PAPER, 0.6), HORIZONTAL_ALIGNMENT_RIGHT)
			_txt(f_body, "最快圈 %s" % _ms(int(p.get("best_ms", -1))), Vector2(q.end.x - 12, q.position.y + 17), 12, Color(PAPER, 0.7), HORIZONTAL_ALIGNMENT_RIGHT)
			_txt(f_body, "漂移 %d" % int(p.get("drift", 0)), Vector2(q.end.x - 12, q.position.y + 33), 12, Color(PAPER, 0.7), HORIZONTAL_ALIGNMENT_RIGHT)
		else:
			var stt := "房主" if int(p["slot"]) == 0 else ("已准备" if p.get("ready", false) else "未准备")
			_txt(f_zh, stt, Vector2(q.end.x - 84, q.position.y + 32), 18, Color(0.4, 0.9, 0.6) if (int(p["slot"]) == 0 or p.get("ready", false)) else Color(PAPER, 0.6), HORIZONTAL_ALIGNMENT_RIGHT)
			if int(p["slot"]) != 0:
				_txt(f_num2, "%dms" % int(p.get("ping", 0)), Vector2(q.end.x - 12, q.position.y + 32), 17, Color(PAPER, 0.6), HORIZONTAL_ALIGNMENT_RIGHT)

func _draw_lan_room_side(rx: float) -> void:
	var net: Net = main.net
	var room: Dictionary = net.room
	var mi := GameData.map_index(String(room.get("map", "")))
	var m: Dictionary = GameData.MAPS[mi]
	var tr := Rect2(rx, 104, 288, 110)
	if thumbs[mi]:
		var tx: Texture2D = thumbs[mi]
		var ts := tx.get_size()
		var sw := ts.y * tr.size.x / tr.size.y
		draw_texture_rect_region(tx, tr, Rect2((ts.x - sw) * 0.5, 0, sw, ts.y))
	draw_rect(Rect2(tr.position.x, tr.end.y - 40, tr.size.x, 40), Color(INK, 0.75))
	_txt(f_zh, m["name"], Vector2(tr.position.x + 12, tr.end.y - 12), 24, PAPER)
	var mode_free: bool = room.get("mode", "") == "free"
	var items_on: bool = room.get("items", false) and not mode_free
	var chaos_on: bool = room.get("chaos", false)
	var wi := clampi(int(room.get("weather", 0)), 0, 2)
	if net.is_host():
		_btn("lan_map:-1", "‹", Rect2(rx, 222, 52, 40), false, 26)
		_btn("lan_map:1", "›", Rect2(rx + 236, 222, 52, 40), false, 26)
		_txt(f_body, "换地图", Vector2(rx + 144, 248), 14, Color(PAPER, 0.75), HORIZONTAL_ALIGNMENT_CENTER)
		_btn("lan_mode", "自由驾驶" if mode_free else "竞速 3 圈", Rect2(rx, 270, 136, 40), false, 18)
		if mode_free:
			_skew(Rect2(rx + 144, 270, 68, 40), Color(1, 1, 1, 0.05))
			_txt(f_zh, "无道具", Rect2(rx + 144, 270, 68, 40).get_center() + Vector2(4, 6), 15, Color(PAPER, 0.4), HORIZONTAL_ALIGNMENT_CENTER)
		else:
			_btn("lan_items", "道具%s" % ("开" if items_on else "关"), Rect2(rx + 144, 270, 68, 40), items_on, 16)
		_btn("lan_chaos", "效果%s" % ("开" if chaos_on else "关"), Rect2(rx + 220, 270, 68, 40), chaos_on, 16)
		_seg("lan_weather", m["weathers"], wi, Rect2(rx, 318, 288, 38))
	else:
		_txt(f_zh, "模式：%s" % ("自由驾驶" if mode_free else ("竞速 3 圈 · 道具开" if items_on else "竞速 3 圈 · 无道具")), Vector2(rx + 4, 250), 20, PAPER)
		_txt(f_zh, "天气：%s" % m["weathers"][wi], Vector2(rx + 4, 280), 20, PAPER)
		_txt(f_zh, "随机效果：%s" % ("开（每 %d 秒）" % int(ChaosTable.EVERY) if chaos_on else "关"), Vector2(rx + 4, 308), 18, Color(1, 0.85, 0.4) if chaos_on else PAPER)
		_txt(f_body, "地图和模式由房主选", Vector2(rx + 4, 334), 13, Color(PAPER, 0.6))
	_btn("car:-1", "‹", Rect2(rx, 368, 52, 40), false, 26)
	_btn("car:1", "›", Rect2(rx + 236, 368, 52, 40), false, 26)
	_txt(f_num, GameData.cars[Save.car]["name"], Vector2(rx + 144, 396), 26, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var label := ("开始自由驾驶" if mode_free else "开始比赛") if net.is_host() else ("取消准备" if net.local["ready"] else "准备")
	_btn("lan_start", label, Rect2(rx, 420, 288, 58), net.is_host() or not net.local["ready"], 28)
	_btn("lan_leave", "关闭房间" if net.is_host() else "离开房间", Rect2(rx, 488, 288, 44))

func _draw_lan_modal() -> void:
	var w := size.x
	var h := size.y
	if lan_modal != "":
		btns.clear()
	match lan_modal:
		"msg":
			draw_rect(Rect2(Vector2.ZERO, size), Color(INK, 0.7))
			var pr := Rect2(w * 0.5 - 330, h * 0.5 - 120, 660, 230)
			draw_rect(pr, Color(0.06, 0.06, 0.075, 0.97))
			_txt(f_zh, "提示", pr.position + Vector2(30, 44), 28, accent)
			draw_multiline_string(f_body, pr.position + Vector2(30, 84), lan_msg, HORIZONTAL_ALIGNMENT_LEFT, pr.size.x - 60, 17, 4, PAPER)
			_btn("lan_msg_ok", "知道了", Rect2(w * 0.5 - 100, pr.end.y - 62, 200, 46), true)
		"text":
			draw_rect(Rect2(Vector2.ZERO, size), Color(INK, 0.7))
			var pr2 := Rect2(w * 0.5 - 300, h * 0.5 - 140, 600, 250)
			draw_rect(pr2, Color(0.06, 0.06, 0.075, 0.97))
			var tt := "修改车手名"
			var th := "最多 16 个字"
			var tb := "确定"
			if lan_text_kind == "ip":
				tt = "输入房主地址"
				th = "房主的房间界面上有显示，例如 192.168.1.23"
				tb = "连接"
			elif lan_text_kind == "code":
				tt = "输入房间号"
				th = "4 位字母或数字（不分大小写），房主的房间界面右上角有显示"
				tb = "加入"
			_txt(f_zh, tt, pr2.position + Vector2(30, 44), 28, PAPER)
			_txt(f_body, th, pr2.position + Vector2(30, 150), 14, Color(PAPER, 0.65))
			_btn("lan_text_cancel", "取消", Rect2(w * 0.5 - 230, pr2.end.y - 62, 200, 46))
			_btn("lan_text_ok", tb, Rect2(w * 0.5 + 30, pr2.end.y - 62, 200, 46), true)
		"create":
			draw_rect(Rect2(Vector2.ZERO, size), Color(INK, 0.75))
			var pr3 := Rect2(w * 0.5 - 450, h * 0.5 - 250, 900, 500)
			draw_rect(pr3, Color(0.06, 0.06, 0.075, 0.97))
			var x0 := pr3.position.x + 30
			_txt(f_zh, "创建联网房间" if lan_tab == 1 else "创建房间", Vector2(x0, pr3.position.y + 50), 32, PAPER)
			_txt(f_body, "模式", Vector2(x0, pr3.position.y + 86), 14, Color(PAPER, 0.75))
			_seg("lan_c_mode", ["竞速 3 圈", "自由驾驶"], 1 if lan_c["free"] else 0, Rect2(x0, pr3.position.y + 96, 420, 42))
			if not lan_c["free"]:
				_txt(f_body, "竞速道具（道具箱：氮气、油渍、震荡雷、冲击波、护盾）", Vector2(x0 + 450, pr3.position.y + 86), 14, Color(PAPER, 0.75))
				_seg("lan_c_items", ["关", "开"], 1 if lan_c.get("items", true) else 0, Rect2(x0 + 450, pr3.position.y + 96, 220, 42))
			_txt(f_body, "地图（游乐场只能自由驾驶）", Vector2(x0, pr3.position.y + 168), 14, Color(PAPER, 0.75))
			var cw := (840.0 - 36.0) / 4.0
			for i in GameData.MAPS.size():
				var q := Rect2(x0 + i * (cw + 12), pr3.position.y + 178, cw, 120)
				var ok: bool = lan_c["free"] or GameData.MAPS[i]["id"] != "TrainingPark"
				var dn := _b("lan_c_map:%d" % i, q)
				if thumbs[i]:
					var tx: Texture2D = thumbs[i]
					var ts := tx.get_size()
					var sw := ts.y * q.size.x / q.size.y
					draw_texture_rect_region(tx, q, Rect2((ts.x - sw) * 0.5, 0, sw, ts.y), Color(1, 1, 1, 1.0 if ok else 0.35))
				draw_rect(Rect2(q.position.x, q.end.y - 36, q.size.x, 36), Color(INK, 0.8))
				_txt(f_zh, GameData.MAPS[i]["name"], Vector2(q.position.x + 10, q.end.y - 10), 20, Color(PAPER, 1.0 if ok else 0.5))
				var sel := int(lan_c["map"]) == i
				draw_rect(q, GameData.MAPS[i]["accent"] if sel else Color(1, 1, 1, 0.3 if dn else 0.12), false, 3.5 if sel else 1.5)
			_txt(f_body, "天气", Vector2(x0, pr3.position.y + 330), 14, Color(PAPER, 0.75))
			_seg("lan_c_weather", GameData.MAPS[int(lan_c["map"])]["weathers"], int(lan_c["weather"]), Rect2(x0, pr3.position.y + 340, 520, 42))
			# 联网房间：私密（不出现在列表里，只能输房间号进）
			if lan_tab == 1:
				_txt(f_body, "谁能看到", Vector2(x0 + 560, pr3.position.y + 330), 14, Color(PAPER, 0.75))
				_seg("lan_c_priv", ["公开", "私密"], 1 if lan_c.get("private", false) else 0, Rect2(x0 + 560, pr3.position.y + 340, 280, 42))
			# 随机效果模式：每 30 秒房主抽一个效果（规则见 tools/net/CHAOS_EFFECTS.md）
			_txt(f_body, "随机效果（每 %d 秒）" % int(ChaosTable.EVERY), Vector2(x0, pr3.position.y + 404), 14, Color(PAPER, 0.75))
			_seg("lan_c_chaos", ["关", "开"], 1 if lan_c.get("chaos", false) else 0, Rect2(x0, pr3.position.y + 414, 220, 42))
			_btn("lan_c_cancel", "取消", Rect2(pr3.end.x - 470, pr3.end.y - 70, 200, 50))
			_btn("lan_c_ok", "创建", Rect2(pr3.end.x - 250, pr3.end.y - 70, 220, 50), true, 26)

# 比赛中：等其他人加载 / 冲线后等其他人 / 结算
func _draw_lan_wait() -> void:
	var net: Net = main.net
	if net == null or not net.active():
		return
	var w := size.x
	var h := size.y
	var ph := net.phase()
	if ph == "loading":
		var box := Rect2(w * 0.5 - 380, h - 160 - safe_b, 760, 120)
		draw_rect(box, Color(INK, 0.8))
		var n_ready := 0
		for p in net.room.get("players", []):
			if String(p.get("loaded", "")) == String(net.room.get("map", "")):
				n_ready += 1
		_txt(f_zh, "等待其他玩家加载地图", box.position + Vector2(28, 46), 28, PAPER)
		_txt(f_body, "%d / %d 已就位" % [n_ready, net.room.get("players", []).size()], box.position + Vector2(28, 80), 15, Color(PAPER, 0.75))
		_btn("lan_leave", "离开房间", Rect2(box.end.x - 200, box.position.y + 36, 180, 46))
		lan_banners()
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(INK, 0.55))
	var pr := Rect2(w * 0.5 - 470, 40, 940, h - 80)
	draw_rect(pr, Color(0.05, 0.05, 0.065, 0.92))
	var results := ph == "results"
	_txt(f_zh, "比赛结果" if results else "完成！等其他车手冲线", pr.position + Vector2(30, 52), 32, PAPER)
	if not results and net.end_time > 0.0:
		_txt(f_body, "%d 秒后结算" % maxi(0, ceili(net.end_time - Net.now())), Vector2(pr.end.x - 30, pr.position.y + 48), 16, Color(PAPER, 0.75), HORIZONTAL_ALIGNMENT_RIGHT)
	elif results and not net.is_host():
		_txt(f_body, "等房主返回房间", Vector2(pr.end.x - 30, pr.position.y + 48), 16, Color(PAPER, 0.75), HORIZONTAL_ALIGNMENT_RIGHT)
	_draw_lan_players(Rect2(pr.position.x + 24, pr.position.y + 76, pr.size.x - 48, 0), true)
	if results and net.is_host():
		_btn("lan_return", "返回房间", Rect2(pr.end.x - 250, pr.end.y - 66, 226, 50), true, 26)
	_btn("lan_leave", "离开房间", Rect2(pr.position.x + 24, pr.end.y - 62, 190, 46))
	lan_banners()

# HUD：联机竞速名次（画在总分右边，原来限时模式倒计时的位置）
func net_rank_text() -> Array:
	var net: Net = main.net
	var me := {}
	for p in net.room.get("players", []):
		if int(p["slot"]) == net.slot:
			me = p
	return [int(me.get("rank", 0)), net.room.get("players", []).size()]

# 别人车顶的名牌：最先画，HUD 盖在上面
func _draw_net_tags() -> void:
	var net: Net = main.net
	if net == null or not net.active() or main.puppets.is_empty():
		return
	var cam: Camera3D = get_viewport().get_camera_3d()
	if cam == null:
		return
	# 随机效果“镜像世界”：画面左右翻了，名牌跟着翻（HUD 不翻）
	var mirror: bool = main.chaos != null and bool(main.chaos.hud_state().get("mirror", false))
	for s in main.puppets:
		var pp: Puppet = main.puppets[s]
		# 随机效果“分身术”：他的名牌藏起来，别人分不出真假
		if not pp.visible or pp.name_tag == "" or pp.cx_hide_tag:
			continue
		var wp := pp.global_position + Vector3(0, 1.75, 0)
		if cam.is_position_behind(wp):
			continue
		var d := cam.global_position.distance_to(wp)
		if d > 260.0 or d < 2.0:
			continue
		var sp := cam.unproject_position(wp)
		if mirror:
			sp.x = size.x - sp.x
		var a := clampf(1.0 - (d - 160.0) / 100.0, 0.25, 1.0)
		var sz := int(lerpf(20.0, 13.0, clampf(d / 200.0, 0.0, 1.0)))
		# 反作弊：这辆车数据异常（房主记的违规分高，或本机检查发现）→ 名牌后面带“数据异常”
		var label := pp.name_tag + ("  数据异常" if net.flagged(int(s)) else "")
		var tw := f_zh.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		var bg := Rect2(sp.x - tw * 0.5 - 10, sp.y - sz, tw + 20, sz * 1.4)
		draw_rect(bg, Color(INK, 0.6 * a))
		if net.flagged(int(s)):
			lan_warn_mark(Vector2(bg.position.x - sz * 0.6, bg.get_center().y), float(sz))
		_txt(f_zh, label, sp + Vector2(0, sz * 0.25), sz, Color(PAPER, a) if not net.flagged(int(s)) else Color(1, 0.8, 0.35, a), HORIZONTAL_ALIGNMENT_CENTER)
