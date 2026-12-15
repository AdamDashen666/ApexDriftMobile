class_name Ui
extends Control

const CarTune = preload("res://scripts/car_tune.gd")
# 全部界面：自绘（HUD、触控、菜单、设置、暂停、结算、加载、操作说明、联机）。坐标按 616 高设计，宽度随屏幕。
# v2.14（规格14 §3 / ui_parity A–I）：文案、数据、布局要素以 UE 版为准（UI/ApexMenuScreens、ApexHudWidget、ApexSettingsScreen、ApexUIArt、
# ApexLoadingScreen），手机放不下的按 ui_parity 第 3 节的做法收（主菜单保留底部地图卡、设置顶部页签 + 单列、改键只在 Mac、焦点框只在用键盘 / 手柄时出现）

signal action(id: String)

var main: Node
var f_zh: Font
var f_num: Font
var f_num2: Font
var f_body: Font
var credits := PackedStringArray()
var screen := "loading"      # loading menu tuning tune_help play settings pause result help credits lan lanwait
var back_to := "menu"
var accent := Color(1, 0.5, 0.2)
var msg := "正在载入"
var load_map_i := 0          # 加载画面画哪张图
var load_tip := ""           # 加载画面的漂移贴士（每次载入随机一条）
var load_t := 0.0
var btns: Array = []         # [id, Rect2]
var press_id := ""
var press_idx := -1
var touches: Dictionary = {}
var safe_l := 20.0
var safe_r := 20.0
var safe_b := 10.0
var t := 0.0
var callout := ""            # 事件提示（中文主行）
var callout_sub := ""        # 英文副行（同 UE SplitCallout）
var callout_k := 0
var callout_t := 9.0
var callout_dur := 1.7
var count := 0.0
var go_t := 9.0
var hint_t := 99.0
var steer_out := 0.0
var thr_out := 0.0
var brk_out := 0.0
var hand_out := false
var steer_disp := 0.0
var result: Dictionary = {}
var result_t := 0.0          # 结算界面打开多久（总分滚动、评级、新纪录签的动画）
var pause_t := 0.0
var thumbs: Array = []
var map_pts := PackedVector2Array()
var map_zone := PackedByteArray()   # 小地图每个点在不在漂移区（同 UE 小地图的漂移区高亮）
var map_min := Vector2.ZERO
var map_scale := 1.0
var mm: Control
var redraw_acc := 0.0
var cb: CanvasBatch           # HUD 形状合批（canvas_batch.gd；_draw 里建）
var drag_slider := ""
var toast := ""              # 菜单类界面底部的短提示（如“再按一次返回键退出”）
var toast_t := 9.0
var toast_dur := 1.8         # 显示多久（秒；房主被反作弊关房这类长一点）
var safe_t := 0.0
var g_flip := 1.0            # 安卓重力左右修正，见 _read_controls
# v2.14
var set_tab := 0             # 设置页签：0 画面 1 操控 2 声音 3 按键（只在 Mac）
var help_tab := 0            # 操作说明页签：0 操作 1 三步学会漂移 2 比赛规则
var quit_modal := false      # Mac 主菜单“退出游戏？”
var key_capture := ""        # 设置“按键”页正在等新键的动作 id
var zone_key := ""           # 区段名滑入（3.2 秒，同 UE）
var zone_main := ""
var zone_sub := ""
var zone_t := 99.0
var wall_loss := 0.0         # 车速表上方的浮字：撞墙掉速（≥ 8 km/h 才显示）/ 漂移加速档位（同 UE PaintBoost）
var wall_loss_t := 99.0
var boost_lv := 0
var boost_lv_t := 99.0
var item_msgs: Array = []    # 道具消息（列在道具格下面，3 秒）：[文字, 种类, 时刻]
var hud_note := ""           # 联机通知（HUD 中间偏下，6 秒，同 UE PaintNet 的 notice）
var hud_note_t := 99.0
var disp_total := 0.0
var disp_score := 0.0
var disp_slip := 0.0
var mult_pop := 0.0
var last_mult := 1.0
var drift_a := 0.0
var wrong_a := 0.0
var cam_hold_t := -1.0       # 触屏：视角键按住多久（长按 = 向后看）
var nav_on := false          # 用键盘 / 手柄导航过：显示焦点框（摸屏、点鼠标就关；手机没接手柄时不出现）
var nav_id := ""
var _nav_rep := 0.0          # 手柄摇杆连发
var _nav_axis := Vector2.ZERO

# 调色板（I1：和 UE UI/ApexUIStyle.h 一样）
const INK := Color(0.051, 0.051, 0.067)          # #0D0D11
const INK_DEEP := Color(0.027, 0.027, 0.039)     # #07070A
const PAPER := Color(0.969, 0.949, 0.910)        # #F7F2E8
const GOLD := Color(1.0, 0.788, 0.302)           # #FFC94D
const RED := Color(1.0, 0.239, 0.302)            # #FF3D4D
const GREEN := Color(0.31, 0.878, 0.627)         # #4FE0A0
const ORANGE := Color(1.0, 0.604, 0.239)         # #FF9A3D
const SLANT := 0.1405                            # 8 度前倾（UE ApexUI::Slant，以中线剪切）

# 加载画面的漂移贴士（UE ApexLoadingScreen 同文；带按键的那条按当前键位 / 触屏写）
const TIPS := ["入弯前先收油再打方向，车头先指进去，后轮才好甩。", "手刹点一下就够，按太久车会停下来，而不是漂起来。", "漂起来以后眼睛看出弯点，方向盘会跟着眼睛走。",
	"角度在绿区最稳，橙区得分更高，红区容易打转。", "两段漂移间隔在 2.4 秒以内，倍率就不会断。", "贴着弯心的得分区漂过去，得分会乘以 1.65。",
	"湿地只是好看，抓地和干地一样，放心踩油门。", "轮胎尖叫声变细，说明角度在收，再补一点油门。", "反打方向要快，松方向要慢，车尾才不会甩回来。",
	"按%s换到引擎盖视角，更容易看清车头和弯心的距离。", "轻轻擦一下外墙也能加分，撞上去就全没了。"]
# 黑潮的漂移区（地图数据里是中文名）：按 UE 的中文主行 + 英文副行显示
const ZONE_EN := {"落日港湾弯": ["落日港湾大弯", "SUNSET HARBOR SWEEPER"], "海岸高架 S 弯": ["海岸高架连弯", "COASTAL VIADUCT ESSES"],
	"山道发夹": ["山道回头弯", "TOUGE SWITCHBACK HAIRPIN"], "码头漂移广场": ["码头漂移广场", "DOCKYARD DRIFT PLAZA"]}
const GRADE_SAY := ["完美掌控，这条路是你的了", "漂亮的走线，再稳一点就是 S", "节奏不错，试着把角度留得更久", "先求连贯，再求角度"]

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
	map_zone = PackedByteArray()
	var mn := Vector2(1e9, 1e9)
	var mx := -mn
	for i in range(0, tr.n, maxi(1, tr.n / 220)):
		var p := Vector2(tr.p[i].z, -tr.p[i].x)
		map_pts.append(p)
		map_zone.append(0 if tr.zone_at(tr.s[i]).is_empty() else 1)
		mn = mn.min(p)
		mx = mx.max(p)
	map_min = (mn + mx) * 0.5
	map_scale = 1.0 / maxf(mx.x - mn.x, mx.y - mn.y)
	if mm:
		mm.queue_redraw()

# 事件提示：“BEST LAP! 刷新最快圈速”这类中英混排拆成中文主行 + 英文副行（同 UE SplitCallout）；含“碰撞 / CRASH”或 k = 2 用红色
func show_callout(s: String, k: int, dur := 1.7) -> void:
	var sp := split_callout(s)
	callout = sp[0]
	callout_sub = sp[1]
	callout_k = 2 if (k == 2 or s.contains("碰撞") or s.contains("CRASH")) else k
	callout_t = 0.0
	callout_dur = dur

static func split_callout(s0: String) -> Array:
	var s := s0.strip_edges()
	if s.begins_with("CLIPPING ZONE x"):
		return ["贴弯加成 ×" + s.substr(15), "CLIPPING ZONE"]
	if s.begins_with("DRIFT BANKED"):
		var n := int(s.substr(12).replace("+", "").strip_edges())
		return ["得分入账 +" + Score.fmt_num(n), "DRIFT BANKED"]
	var first := -1
	for i in s.length():
		if s.unicode_at(i) >= 0x2E80:
			first = i
			break
	if first < 0:
		return [s, ""]
	var head := s.substr(0, first).strip_edges()
	var main_s := s.substr(first).strip_edges()
	var letter := false
	for i in head.length():
		var c := head.unicode_at(i)
		if (c >= 65 and c <= 90) or (c >= 97 and c <= 122):
			letter = true
	if not letter:
		return [s, ""]
	# 英文里带的加分数字并入主行，例如 WALL TAP +500!
	var plus := head.find("+")
	if plus >= 0:
		main_s += " " + head.substr(plus).trim_suffix("!")
		head = head.substr(0, plus).strip_edges()
	while head.length() > 0 and head[head.length() - 1] in ["!", "-", "/", "|"]:
		head = head.substr(0, head.length() - 1).strip_edges()
	return [main_s, head]

func show_toast(s: String, dur := 1.8) -> void:
	toast = s
	toast_t = 0.0
	toast_dur = dur

# 车速表上方的浮字（同 UE：撞墙掉速 ≥ 8 km/h 才显示）
func wall_toast(kmh: float) -> void:
	if kmh >= 8.0:
		wall_loss = kmh
		wall_loss_t = 0.0

func boost_toast(lv: int) -> void:
	boost_lv = lv
	boost_lv_t = 0.0

# 道具消息：列在道具格下面 3 秒（同 UE PaintItems），不占屏幕中间
func item_msg(s: String, k: int) -> void:
	item_msgs.append([s, k, t])
	while item_msgs.size() > 4:
		item_msgs.pop_front()

# 比赛中的联机通知（某人因反作弊被移出等）：HUD 中间偏下 6 秒
func hud_notice(s: String) -> void:
	hud_note = s
	hud_note_t = 0.0

# 加载画面：地图插画（缩略图铺满）、印章、地区、地名、简介、随机一条漂移贴士（同 UE ApexLoadingScreen）
func begin_loading(mi: int) -> void:
	load_map_i = clampi(mi, 0, GameData.MAPS.size() - 1)
	load_t = 0.0
	accent = GameData.MAPS[load_map_i]["accent"]
	msg = "正在载入 " + String(GameData.MAPS[load_map_i]["name"])
	var tip: String = TIPS[randi() % TIPS.size()]
	load_tip = tip.replace("%s", (" %s " % Keys.name("camera")) if Desk.active else "左上的视角键")
	screen = "loading"

var _last_us := 0
var _trig_prev := 0

func _process(dt: float) -> void:
	var now_us := Time.get_ticks_usec()
	# 暂停时 time_scale = 0、dt 一直是 0：界面自己的动画按真实时间走
	var rdt := clampf((now_us - _last_us) / 1000000.0, 0.0, 0.1) if _last_us > 0 else 0.0
	_last_us = now_us
	t += dt
	callout_t += dt
	toast_t += dt
	go_t += dt
	hint_t += dt
	zone_t += dt
	wall_loss_t += dt
	boost_lv_t += dt
	hud_note_t += dt
	pause_t += rdt
	if screen == "replay":
		main.replay.advance(rdt)
	result_t += rdt
	load_t += rdt
	# 安全区每秒重算一次：横屏 180° 翻转时窗口尺寸不变、不会触发 size_changed，
	# 但刘海换到了另一边；安卓刚启动时系统也可能还没给出安全区
	safe_t += dt
	if safe_t >= 1.0:
		safe_t = 0.0
		_safe()
	if size.x < 10.0:
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if screen == "tuning":
		_frame_tuning()
	if screen == "play":
		_read_controls(dt)
		_hud_tick(dt)
		# 触屏：视角键长按 = 向后看
		if press_id == "cam" and cam_hold_t >= 0.0:
			cam_hold_t += rdt
			if cam_hold_t > 0.35:
				main.cam.look_back = true
	if screen == "lan":
		_lan_tick()
	elif lan_edit != null or lan_modal != "":
		lan_close_modal()
	_nav_tick(rdt)
	mm.visible = screen == "play" and not Save.map_heading
	# 触控每帧读，画面 60Hz 重画就够
	redraw_acc += dt
	# 暂停时 time_scale = 0、dt 一直是 0：不能靠累加时间，每帧都重画，否则暂停里换页画面不更新
	if redraw_acc >= 0.0155 or Engine.time_scale == 0.0:
		redraw_acc = 0.0
		queue_redraw()

# HUD 的平滑显示值（同 UE SApexHudCanvas::Tick）和区段名滑入
func _hud_tick(dt: float) -> void:
	var sc: Score = main.score
	var on := sc.drifting or sc.current > 0.0
	drift_a += ((1.0 if on else 0.0) - drift_a) * (1.0 - exp(-dt * (18.0 if on else 6.0)))
	if on:
		if sc.current < disp_score:
			disp_score = sc.current
		else:
			disp_score += (sc.current - disp_score) * (1.0 - exp(-dt * 14.0))
		if sc.current - disp_score < 1.0:
			disp_score = sc.current
	if sc.mult > last_mult + 0.01:
		mult_pop = 1.0
	last_mult = sc.mult
	mult_pop = maxf(0.0, mult_pop - dt * 3.0)
	disp_total += (float(sc.total) - disp_total) * (1.0 - exp(-dt * 8.0))
	if absf(float(sc.total) - disp_total) < 1.0:
		disp_total = float(sc.total)
	var car: Car = main.car
	var slip := minf(sc.angle, 90.0) * (-signf(car.beta) if absf(car.beta) > 0.5 else 1.0)
	disp_slip += (slip - disp_slip) * (1.0 - exp(-dt * 20.0))
	wrong_a += ((1.0 if (sc.wrong and car.auto == null) else 0.0) - wrong_a) * (1.0 - exp(-dt * 10.0))
	if sc.zone != zone_key:
		zone_key = sc.zone
		if zone_key != "":
			var zz: Array = ZONE_EN.get(zone_key, [zone_key, "DRIFT ZONE"])
			zone_main = zz[0]
			zone_sub = zz[1]
			zone_t = 0.0

# ------------------------------------------------------------------ 输入
func _rects() -> Dictionary:
	var w := size.x
	var h := size.y
	var r := w - safe_r
	var d := {"gas": [Vector2(r - 84, h - 108 - safe_b), 66.0], "brake": [Vector2(r - 226, h - 76 - safe_b), 50.0], "hand": [Vector2(r - 210, h - 198 - safe_b), 50.0],
		"left": [Vector2(safe_l + 78, h - 104 - safe_b), 60.0], "right": [Vector2(safe_l + 214, h - 104 - safe_b), 60.0],
		"item": [Vector2(r - 84, h - 262 - safe_b), 44.0]}
	# 手动挡的升降挡小钮（ui_parity 第 3 节：开手动时在油门钮旁边加“＋ / －”）
	d["up"] = [Vector2(r - 30, h - 204 - safe_b), 22.0]
	d["dn"] = [Vector2(r - 134, h - 186 - safe_b), 22.0]
	return d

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
	if ev is InputEventJoypadButton or (ev is InputEventJoypadMotion and absf((ev as InputEventJoypadMotion).axis_value) > 0.5):
		_last_pad = true
	elif ev is InputEventKey:
		_last_pad = false
	# 设置“按键”页等新键（Esc 取消；保留键提示原因，继续等）
	if key_capture != "" and ev is InputEventKey and (ev as InputEventKey).pressed and not (ev as InputEventKey).echo:
		_capture_key(ev as InputEventKey)
		get_viewport().set_input_as_handled()
		return
	if _nav_input(ev):
		get_viewport().set_input_as_handled()
		return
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
			var last: Vector2 = tt["pos"]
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
			elif tt["role"] == "orbit" and screen in ["menu", "tuning"]:
				# 菜单里拖动环视赛车（手机单指拖空白处、Mac 鼠标拖）
				main.cam.orbit_drag(d.position - last)

func _down(i: int, p: Vector2) -> void:
	nav_on = false
	if key_capture != "":
		# 等新键时点了别处：只取消
		cancel_capture()
		touches[i] = {"pos": p, "start": p, "role": ""}
		return
	for k in range(btns.size() - 1, -1, -1):
		var b: Array = btns[k]
		if (b[1] as Rect2).grow(6.0).has_point(p):
			press_id = b[0]
			press_idx = i
			touches[i] = {"pos": p, "start": p, "role": "btn"}
			if press_id == "cam":
				cam_hold_t = 0.0
			if String(b[0]).begins_with("slider:"):
				touches[i]["role"] = "slider"
				drag_slider = String(b[0]).substr(7)
				_slide(p)
			return
	if (screen == "menu" and not quit_modal) or (screen == "tuning" and _tune_window().has_point(p)):
		touches[i] = {"pos": p, "start": p, "role": "orbit"}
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
		var held_back := press_id == "cam" and cam_hold_t > 0.35
		if press_id == "cam":
			cam_hold_t = -1.0
			if main != null and main.cam != null:
				main.cam.look_back = false
		if not held_back:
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
			_slider_set(drag_slider, clampf((p.x - r.position.x) / r.size.x, 0.0, 1.0))

# 滑条：sens 转向灵敏度、fov 视野（相对默认 −10…+15°）、vol_m / vol_e / vol_t / vol_s 主音量 / 引擎 / 轮胎 / 音效
func _slider_u(id: String) -> float:
	match id:
		"sens":
			return (Save.steer_sens - 0.5) / 1.5
		"fov":
			return (Save.fov_off + 10.0) / 25.0
		"vol_m":
			return Save.vol_master
		"vol_e":
			return Save.vol_engine
		"vol_t":
			return Save.vol_tire
		"vol_s":
			return Save.vol_sfx
	return 0.0

func _slider_set(id: String, u: float) -> void:
	u = clampf(u, 0.0, 1.0)
	match id:
		"sens":
			Save.steer_sens = snappedf(lerpf(0.5, 2.0, u), 0.05)
		"fov":
			Save.fov_off = snappedf(lerpf(-10.0, 15.0, u), 1.0)
			main.cam.fov_off = Save.fov_off
		"vol_m":
			Save.vol_master = snappedf(u, 0.05)
		"vol_e":
			Save.vol_engine = snappedf(u, 0.05)
		"vol_t":
			Save.vol_tire = snappedf(u, 0.05)
		"vol_s":
			Save.vol_sfx = snappedf(u, 0.05)
	if id.begins_with("vol_"):
		main.apply_audio()

# 键盘 / 手柄左右调滑条
func _slider_step(id: String, dir: float) -> void:
	var stp := 1.0 / 25.0 if id == "fov" else (0.05 / 1.5 if id == "sens" else 0.05)
	_slider_set(id, _slider_u(id) + stp * dir)
	Save.store()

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
	# 键盘（键位见 keys.gd，方向键固定）/ 手柄（D2：左摇杆转向，RT 油门，LT 刹车，A / X 手刹）
	var kx := 0.0
	if Keys.held("left") or Input.is_physical_key_pressed(KEY_LEFT): kx -= 1.0
	if Keys.held("right") or Input.is_physical_key_pressed(KEY_RIGHT): kx += 1.0
	if kx != 0.0: st = kx
	if Keys.held("throttle") or Input.is_physical_key_pressed(KEY_UP): th = 1.0
	if Keys.held("brake") or Input.is_physical_key_pressed(KEY_DOWN): br = 1.0
	if Keys.held("hand"): hd = true
	for j in Input.get_connected_joypads():
		var ax := Input.get_joy_axis(j, JOY_AXIS_LEFT_X)
		# 死区 0.16–0.98（同 UE 的轴向死区）
		if absf(ax) > 0.16: st = signf(ax) * clampf((absf(ax) - 0.16) / 0.82, 0.0, 1.0)
		th = maxf(th, Input.get_joy_axis(j, JOY_AXIS_TRIGGER_RIGHT))
		br = maxf(br, Input.get_joy_axis(j, JOY_AXIS_TRIGGER_LEFT))
		if Input.is_joy_button_pressed(j, JOY_BUTTON_A) or Input.is_joy_button_pressed(j, JOY_BUTTON_X): hd = true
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

# ------------------------------------------------------------------ 键盘 / 手柄菜单导航（B4，同 UE ApexScreen：方向键 / 十字键 / 左摇杆移动焦点，回车 / A 确认，Esc / B 返回；
# 主菜单 Q·E / LB·RB 换赛道、Z·C / LT·RT 换车）。焦点框只在用键盘 / 手柄操作过以后出现（摸屏、点鼠标就收起）
func _nav_screen() -> bool:
	return lan_edit == null and (quit_modal or screen in ["menu", "tuning", "tune_help", "settings", "pause", "result", "help", "credits", "lan", "lanwait"])

func _has_btn(id: String) -> bool:
	for b in btns:
		if b[0] == id:
			return true
	return false

func _btn_rect(id: String) -> Rect2:
	for b in btns:
		if b[0] == id:
			return b[1]
	return Rect2()

func nav_focus(id: String) -> void:
	nav_id = id

func _nav_default() -> String:
	if quit_modal:
		return "quit_no"
	if lan_modal == "msg":
		return "lan_msg_ok"
	match screen:
		"menu":
			return "start"
		"tuning":
			return "tune_minus:0"
		"tune_help":
			return "tune_resume"
		"pause":
			return "resume"
		"result":
			return "restart"
		"settings":
			return "set_tab:%d" % set_tab
		"help":
			return "back"
		"credits":
			return "back2"
		"lan":
			return "lan_start" if _has_btn("lan_start") else "lan_create"
		"lanwait":
			return "lan_return" if _has_btn("lan_return") else "lan_leave"
	return ""

func _nav_dir(dir: Vector2) -> void:
	if not nav_on or nav_id == "" or not _has_btn(nav_id):
		nav_on = true
		var d := _nav_default()
		nav_id = d if _has_btn(d) else (String(btns[0][0]) if btns.size() > 0 else "")
		return
	if nav_id.begins_with("slider:") and dir.y == 0.0:
		_slider_step(nav_id.substr(7), signf(dir.x))
		return
	var c := _btn_rect(nav_id).get_center()
	var best := ""
	var bd := 1e18
	for b in btns:
		var id: String = b[0]
		if id == nav_id:
			continue
		var d: Vector2 = (b[1] as Rect2).get_center() - c
		var along := d.dot(dir)
		if along < 6.0:
			continue
		var sc := along + absf(d.dot(Vector2(-dir.y, dir.x))) * 2.2
		if sc < bd:
			bd = sc
			best = id
	if best != "":
		nav_id = best

func _nav_activate() -> void:
	if nav_id == "" or not _has_btn(nav_id):
		nav_id = _nav_default()
	if nav_id == "" or nav_id.begins_with("slider:") or not _has_btn(nav_id):
		return
	action.emit(nav_id)

func _nav_page(dir: int) -> void:
	match screen:
		"menu":
			action.emit("map_step:%d" % dir)
		"tuning":
			action.emit("tune_slot:%d" % posmod(tune_slot + dir, CarTune.SLOTS.size()))
		"lan":
			var index: int = main.lobby_car()
			if index >= 0 and lan_modal == "":
				var slot := Save.tuning_slot(GameData.cars[index].id)
				action.emit("lan_tune:%d:%d" % [index, posmod(slot + dir, CarTune.SLOTS.size())])
		"settings":
			var n := 4 if Desk.active else 3
			action.emit("set_tab:%d" % posmod(set_tab + dir, n))
		"help":
			action.emit("help_tab:%d" % posmod(help_tab + dir, 3))

# 返回 true = 吃掉这个事件
func _nav_input(ev: InputEvent) -> bool:
	if screen == "play" or screen == "loading" or not _nav_screen():
		return false
	if ev is InputEventKey:
		var k: InputEventKey = ev
		if not k.pressed:
			return false
		var code := k.physical_keycode if k.physical_keycode != 0 else k.keycode
		match code:
			KEY_UP:
				_nav_dir(Vector2.UP)
				return true
			KEY_DOWN:
				_nav_dir(Vector2.DOWN)
				return true
			KEY_LEFT:
				_nav_dir(Vector2.LEFT)
				return true
			KEY_RIGHT:
				_nav_dir(Vector2.RIGHT)
				return true
			KEY_ENTER, KEY_KP_ENTER:
				# 没有焦点框时回车走默认（主菜单开始、暂停里继续、结算再来一次，main._unhandled_input）
				if k.echo or not nav_on or not _has_btn(nav_id):
					return false
				_nav_activate()
				return true
			KEY_Q, KEY_E:
				if screen in ["menu", "tuning", "lan"] and not quit_modal and not k.echo:
					_nav_page(-1 if code == KEY_Q else 1)
					return true
			KEY_Z, KEY_C:
				if screen == "tuning" and not k.echo:
					action.emit("tune_map:%d" % (-1 if code == KEY_Z else 1))
					return true
				if (screen == "menu" and not quit_modal or screen == "lan" and lan_modal == "") and not k.echo:
					action.emit("car:%d" % (-1 if code == KEY_Z else 1))
					return true
		return false
	if ev is InputEventJoypadButton:
		var j: InputEventJoypadButton = ev
		if not j.pressed:
			return false
		match j.button_index:
			JOY_BUTTON_DPAD_UP:
				_nav_dir(Vector2.UP)
				return true
			JOY_BUTTON_DPAD_DOWN:
				_nav_dir(Vector2.DOWN)
				return true
			JOY_BUTTON_DPAD_LEFT:
				_nav_dir(Vector2.LEFT)
				return true
			JOY_BUTTON_DPAD_RIGHT:
				_nav_dir(Vector2.RIGHT)
				return true
			JOY_BUTTON_A:
				nav_on = true
				_nav_activate()
				return true
			JOY_BUTTON_B:
				nav_on = true
				main.go_back()
				return true
			JOY_BUTTON_LEFT_SHOULDER:
				_nav_page(-1)
				return true
			JOY_BUTTON_RIGHT_SHOULDER:
				_nav_page(1)
				return true
	return false

# 手柄左摇杆移动焦点（按住连发）、LT / RT 换车
func _nav_tick(rdt: float) -> void:
	if screen == "play" or screen == "loading" or not _nav_screen():
		_nav_axis = Vector2.ZERO
		return
	var ax := Vector2.ZERO
	var trig := 0.0
	for j in Input.get_connected_joypads():
		var v := Vector2(Input.get_joy_axis(j, JOY_AXIS_LEFT_X), Input.get_joy_axis(j, JOY_AXIS_LEFT_Y))
		if v.length() > ax.length():
			ax = v
		var tg := Input.get_joy_axis(j, JOY_AXIS_TRIGGER_RIGHT) - Input.get_joy_axis(j, JOY_AXIS_TRIGGER_LEFT)
		if absf(tg) > absf(trig):
			trig = tg
	var dir := Vector2.ZERO
	if ax.length() > 0.6:
		dir = Vector2(signf(ax.x), 0.0) if absf(ax.x) > absf(ax.y) else Vector2(0.0, signf(ax.y))
	if dir == Vector2.ZERO:
		_nav_axis = Vector2.ZERO
	elif dir != _nav_axis:
		_nav_axis = dir
		_nav_rep = 0.38
		_nav_dir(dir)
	else:
		_nav_rep -= rdt
		if _nav_rep <= 0.0:
			_nav_rep = 0.14
			_nav_dir(dir)
	var tgi := 1 if trig > 0.6 else (-1 if trig < -0.6 else 0)
	if tgi != _trig_prev and tgi != 0 and (screen in ["menu", "tuning"] or (screen == "lan" and lan_modal == "")) and not quit_modal:
		nav_on = true
		action.emit(("tune_map:%d" if screen == "tuning" else "car:%d") % tgi)
	_trig_prev = tgi

# ---- 改键（只在 Mac 的设置“按键”页）
func start_capture(id: String) -> void:
	if not Desk.active or id == "":
		return
	key_capture = id

func cancel_capture() -> void:
	if key_capture != "":
		key_capture = ""
		show_toast("已取消改键", 1.6)

func _capture_key(k: InputEventKey) -> void:
	var code := k.physical_keycode if k.physical_keycode != 0 else k.keycode
	if code == KEY_ESCAPE:
		cancel_capture()
		return
	var why := Keys.can_bind(code)
	if why != "":
		show_toast(why, 2.2)
		return
	var id := key_capture
	key_capture = ""
	var other := Keys.set_key(id, code)
	if other == "-":
		return
	Save.keys = Keys.saved()
	Save.store()
	if other != "":
		show_toast("%s 和 %s 的键互换了" % [String(Keys.info(id)[1]), String(Keys.info(other)[1])], 2.6)

# ------------------------------------------------------------------ 画（共用的小件）
func _b(id: String, r: Rect2) -> bool:
	btns.append([id, r])
	return press_id == id

func _txt(f: Font, s: String, p: Vector2, sz: int, c: Color, al := HORIZONTAL_ALIGNMENT_LEFT, w := -1.0) -> void:
	if cb != null:
		cb.flush()
	var x := p.x
	var ol := Color(0, 0, 0, 0.55 * c.a) if (screen == "play" or screen == "menu") and c.v > 0.4 and sz >= 16 else Color(0, 0, 0, 0)
	if w < 0.0 and al != HORIZONTAL_ALIGNMENT_LEFT:
		var tw := f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		x = p.x - (tw if al == HORIZONTAL_ALIGNMENT_RIGHT else tw * 0.5)
	if ol.a > 0.0:
		draw_string_outline(f, Vector2(x, p.y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, clampi(int(sz * 0.17), 2, 6), ol)
	draw_string(f, Vector2(x, p.y), s, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, c)

# 超宽时自动缩小字号（最小 9）
func _txt_fit(f: Font, s: String, p: Vector2, sz: int, maxw: float, c: Color, al := HORIZONTAL_ALIGNMENT_LEFT) -> void:
	var fs := sz
	while fs > 9 and f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > maxw:
		fs -= 1
	_txt(f, s, p, fs, c, al)

func _tw(f: Font, s: String, sz: int) -> float:
	return f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x

# 自动换行的正文：返回占的高度
func _wrap(s: String, p: Vector2, w: float, sz: int, c: Color, max_lines := -1) -> float:
	cb.flush()
	draw_multiline_string(f_body, p, s, HORIZONTAL_ALIGNMENT_LEFT, w, sz, max_lines, c)
	return f_body.get_multiline_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, w, sz, max_lines).y

# 前倾平行四边形：以中线剪切（同 UE FApexPainter::Skew，默认 8 度 = 0.1405）
func _skew(r: Rect2, c: Color, k := SLANT) -> void:
	var d := r.size.y * k * 0.5
	cb.cpoly(PackedVector2Array([r.position + Vector2(d, 0), Vector2(r.end.x + d, r.position.y), Vector2(r.end.x - d, r.end.y), Vector2(r.position.x - d, r.end.y)]), c)

func _skew_line(r: Rect2, c: Color, w := 1.5, k := SLANT) -> void:
	var d := r.size.y * k * 0.5
	cb.polyline(PackedVector2Array([r.position + Vector2(d, 0), Vector2(r.end.x + d, r.position.y), Vector2(r.end.x - d, r.end.y), Vector2(r.position.x - d, r.end.y), r.position + Vector2(d, 0)]), c, w, true)

static func _ease_out(x: float) -> float:
	var k := 1.0 - clampf(x, 0.0, 1.0)
	return 1.0 - k * k * k

static func _ease_back(x: float) -> float:
	var u := clampf(x, 0.0, 1.0) - 1.0
	return 1.0 + 2.70158 * u * u * u + 1.70158 * u * u

static func _angle_col(deg: float) -> Color:
	if deg >= 55.0:
		return RED
	if deg >= 35.0:
		return ORANGE
	if deg >= 12.5:
		return GREEN
	return Color(PAPER, 0.65)

# 印章字（樱 / 枫 / 潮 / 练）
func _seal(r: Rect2, ch: String, col := Color(-1, 0, 0)) -> void:
	var c := accent if col.r < 0.0 else col
	_skew(r, c, 0.12)
	_txt(f_zh, ch, r.get_center() + Vector2(0, r.size.y * 0.3), int(r.size.y * 0.78), INK, HORIZONTAL_ALIGNMENT_CENTER)

# 分区标题：“02 比赛模式 MODE”（I2）。返回宽度
func _section(x: float, y: float, num: String, zh: String, en: String, sz := 17) -> float:
	var cx := x
	if num != "":
		_txt(f_num, num, Vector2(cx, y), sz, accent)
		cx += _tw(f_num, num, sz) + 6.0
	_txt(f_zh, zh, Vector2(cx, y), sz, PAPER)
	cx += _tw(f_zh, zh, sz) + 8.0
	if en != "":
		_txt(f_num2, en, Vector2(cx, y), int(sz * 0.72), Color(accent, 0.95))
		cx += _tw(f_num2, en, int(sz * 0.72)) + 6.0
	return cx - x

# 大标题 + 英文小标题（同 UE ScreenTitle）
func _title(x: float, y: float, zh: String, en: String, sz := 38) -> void:
	_skew(Rect2(x, y - sz * 0.72, 7, sz * 0.8), accent, 0.34)
	_txt(f_zh, zh, Vector2(x + 18, y), sz, PAPER)
	_txt(f_num2, en, Vector2(x + 30 + _tw(f_zh, zh, sz), y - 2), int(sz * 0.42), Color(accent, 0.95))

# 地图缩略图：按框的宽高比居中裁切铺满
func _thumb(i: int, r: Rect2, mod := Color(1, 1, 1)) -> void:
	if i < 0 or i >= thumbs.size() or thumbs[i] == null:
		cb.rect(r, Color(GameData.MAPS[clampi(i, 0, GameData.MAPS.size() - 1)]["accent"], 0.4 * mod.a))
		return
	var tx: Texture2D = thumbs[i]
	var ts := tx.get_size()
	var ar := r.size.x / maxf(r.size.y, 1.0)
	var src := Rect2((ts.x - ts.y * ar) * 0.5, 0, ts.y * ar, ts.y) if ts.x / ts.y > ar else Rect2(0, (ts.y - ts.x / ar) * 0.5, ts.x, ts.x / ar)
	cb.flush()
	draw_texture_rect_region(tx, r, src, mod)

# 难度点（4 格）
func _diff(p: Vector2, n: int, col: Color) -> void:
	for i in 4:
		_skew(Rect2(p.x + i * 9.0, p.y - 10.0, 6.0, 11.0), col if i < n else Color(PAPER, 0.2), 0.3)

# 按钮：主按钮（主题色、流光、箭头，同 UE PrimaryButton）
func _primary_btn(id: String, zh: String, sub: String, r: Rect2, fs := 34) -> void:
	var dn := _b(id, r)
	_skew(r, accent.lightened(0.25) if dn else accent)
	var ph := fmod(t * 0.38, 1.0)
	var sx := r.position.x + (r.size.x + 120.0) * ph - 90.0
	var x0 := maxf(r.position.x, sx)
	var x1 := minf(r.end.x, sx + 60.0)
	if x1 - x0 > 2.0:
		_skew(Rect2(x0, r.position.y, x1 - x0, r.size.y), Color(PAPER, 0.16))
	var has_sub := sub != ""
	_txt(f_zh, zh, Vector2(r.position.x + 26, r.get_center().y + fs * 0.36 - (r.size.y * 0.13 if has_sub else 0.0)), fs, INK)
	if has_sub:
		_txt_fit(f_body, sub, Vector2(r.position.x + 24, r.get_center().y + r.size.y * 0.33), 13, r.size.x - 110.0, Color(INK, 0.72))
	for i in 3:
		var p2 := fmod(t * 1.2 - i * 0.22, 1.0)
		var a := 0.30 + 0.70 * clampf(1.0 - p2 * 1.6, 0.0, 1.0)
		var ax := r.end.x - 62.0 + i * 15.0
		var cy := r.get_center().y
		cb.polyline(PackedVector2Array([Vector2(ax, cy - 10), Vector2(ax + 10, cy), Vector2(ax, cy + 10)]), Color(INK, a), 3.5, true)

# 次要按钮（同 UE GhostButton）
func _ghost_btn(id: String, zh: String, r: Rect2, icon := "", fs := 22) -> void:
	var dn := _b(id, r)
	_skew(r, Color(PAPER, 0.92) if dn else Color(PAPER, 0.10))
	_skew_line(r, Color(PAPER, 0.85 if dn else 0.24), 1.4)
	var col := INK if dn else PAPER
	if icon == "":
		_txt(f_zh, zh, r.get_center() + Vector2(0, fs * 0.36), fs, col, HORIZONTAL_ALIGNMENT_CENTER)
		return
	var tw := _tw(f_zh, zh, fs)
	var total := fs + 10.0 + tw
	_icon(icon, Vector2(r.get_center().x - total * 0.5 + fs * 0.5, r.get_center().y), col, fs * 0.85)
	_txt(f_zh, zh, Vector2(r.get_center().x - total * 0.5 + fs + 10.0, r.get_center().y + fs * 0.36), fs, col)

# 焦点框（键盘 / 手柄导航，同 UE FocusRing）
func _focus_ring(r: Rect2) -> void:
	var a := 0.65 + 0.35 * sin(Time.get_ticks_msec() * 0.008)
	_skew_line(r.grow(5.0), Color(accent.lightened(0.35), a), 3.0)

# 底部按键提示条（键盘 / 手柄，同 UE HintBar）：items = [[键盘键, 手柄键, 说明], ...]（键用 | 分开）
func _hint_bar(x: float, y: float, items: Array) -> void:
	var pad := Input.get_connected_joypads().size() > 0 and not Desk.active or (Desk.active and _last_pad)
	var cx := x
	for it in items:
		var keys: PackedStringArray = String(it[1] if pad else it[0]).split("|")
		for k in keys:
			var kw := maxf(22.0, _tw(f_body, k, 11) + 12.0)
			cb.rect(Rect2(cx, y - 15, kw, 20), Color(PAPER, 0.9))
			_txt(f_body, k, Vector2(cx + kw * 0.5, y), 11, INK, HORIZONTAL_ALIGNMENT_CENTER)
			cx += kw + 3.0
		_txt(f_body, String(it[2]), Vector2(cx + 3, y), 12, Color(PAPER, 0.8))
		cx += _tw(f_body, String(it[2]), 12) + 18.0

var _last_pad := false        # 最后一次输入是不是手柄（提示条显示手柄键）

# 每次重画：比赛画面（HUD）的形状合批（canvas_batch.gd：攒成三角形一次画，画面不变），别的画面原样直接画
func _draw() -> void:
	if cb == null:
		cb = CanvasBatch.new(self)
	cb.begin(screen == "play")
	_draw_all()
	cb.flush()

func _draw_all() -> void:
	btns.clear()
	match screen:
		"loading": _draw_loading()
		"menu": _draw_menu()
		"tuning": _draw_tuning()
		"tune_help": _draw_tune_help()
		"play": _draw_hud()
		"settings": _draw_settings()
		"pause": _draw_pause()
		"replay": _draw_replay()
		"result": _draw_result()
		"help": _draw_help()
		"credits": _draw_credits()
		"lan": _draw_lan()
		"lanwait": _draw_lan_wait()
	if screen in ["play", "pause", "lan", "lanwait"] and main != null and main.net != null and lan_modal == "":
		var applicant: String = main.net.pending_join()
		if not applicant.is_empty():
			var left := size.x * 0.5 - 230.0
			var top := 24.0 + safe_t if screen == "play" else size.y - safe_b - 72.0
			cb.rect(Rect2(left, top, 460, 56), Color(INK, 0.92))
			_txt_fit(f_zh, applicant + " 申请加入", Vector2(left + 14, top + 34), 17, 222.0, PAPER)
			_btn("lan_join_approve", "同意", Rect2(left + 246, top + 6, 100, 44), true, 17)
			_btn("lan_join_refuse", "拒绝", Rect2(left + 352, top + 6, 98, 44), false, 17)
	if quit_modal and screen == "menu":
		_draw_quit()
	if toast != "" and toast_t < toast_dur and screen != "play":
		var a := clampf((toast_dur - toast_t) / 0.3, 0.0, 1.0)
		var tw := f_zh.get_string_size(toast, HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x
		var r := Rect2(size.x * 0.5 - tw * 0.5 - 28, size.y - 112 - safe_b, tw + 56, 46)
		_skew(r, Color(INK, 0.9 * a))
		_txt(f_zh, toast, r.get_center() + Vector2(4, 9), 24, Color(PAPER, a), HORIZONTAL_ALIGNMENT_CENTER)
	if nav_on and nav_id != "" and screen != "play" and screen != "loading":
		var fr := _btn_rect(nav_id)
		if fr.size.x > 0.0:
			_focus_ring(fr)

# ------------------------------------------------------------------ 加载画面（E3，同 UE ApexLoadingScreen；手机上地图插画直接铺缩略图）
func _draw_loading() -> void:
	var w := size.x
	var h := size.y
	cb.rect(Rect2(Vector2.ZERO, size), INK_DEEP)
	var m: Dictionary = GameData.MAPS[load_map_i]
	var acc: Color = m["accent"]
	var zoom := 1.03 + 0.05 * minf(1.0, load_t / 12.0)
	var iw := maxf(w, h * 16.0 / 9.0) * zoom
	var ih := iw * 9.0 / 16.0
	_thumb(load_map_i, Rect2((w - iw) * 0.5, (h - ih) * 0.5, iw, ih), Color(1, 1, 1, 0.95))
	cb.poly(PackedVector2Array([Vector2(0, h * 0.40), Vector2(w, h * 0.40), Vector2(w, h), Vector2(0, h)]), PackedColorArray([Color(INK_DEEP, 0.0), Color(INK_DEEP, 0.0), Color(INK_DEEP, 0.94), Color(INK_DEEP, 0.94)]))
	cb.poly(PackedVector2Array([Vector2(0, 0), Vector2(w * 0.56, 0), Vector2(w * 0.56, h), Vector2(0, h)]), PackedColorArray([Color(INK_DEEP, 0.6), Color(INK_DEEP, 0.0), Color(INK_DEEP, 0.0), Color(INK_DEEP, 0.6)]))
	var x := maxf(safe_l + 24, 56.0)
	var y := h - 56.0 - safe_b
	var e := _ease_out(load_t / 0.5)
	var dx := -24.0 * (1.0 - e)
	_seal(Rect2(x + dx, y - 236, 40, 40), String(m["seal"]), acc)
	_txt(f_body, String(m["region"]), Vector2(x + 54 + dx, y - 208), 17, Color(PAPER, e))
	_txt(f_zh, String(m["name"]), Vector2(x - 4 + dx, y - 120), 84, Color(PAPER, e))
	_txt(f_num2, String(m["en"]), Vector2(x + 2 + dx, y - 92), 22, Color(acc, e))
	_txt_fit(f_body, String(m["tag"]), Vector2(x + 2 + dx, y - 62), 16, w - x * 2.0, Color(PAPER, 0.88 * e))
	var tr := Rect2(x + 4, y - 36, 72, 22)
	_skew(tr, Color(PAPER, 0.94 * e))
	_txt(f_body, "漂移贴士", tr.get_center() + Vector2(0, 5), 13, INK, HORIZONTAL_ALIGNMENT_CENTER)
	_txt_fit(f_body, load_tip, Vector2(x + 90, y - 19), 15, w - x - 300.0, Color(PAPER, 0.92 * e))
	# 细进度动画
	var by := h - 22.0 - safe_b
	var bw := w - x * 2.0
	cb.rect(Rect2(x, by, bw, 2), Color(PAPER, 0.2))
	var ph := fmod(load_t * 0.55, 1.0)
	var sw := bw * 0.26
	var sx := x - sw + (bw + sw) * ph
	var a0 := maxf(x, sx)
	var a1 := minf(x + bw, sx + sw)
	if a1 > a0 + 1.0:
		cb.rect(Rect2(a0, by - 1.5, a1 - a0, 5), acc)
	# 右下：正在加载 + 转动的轮圈
	var c := Vector2(w - safe_r - 40, y - 26)
	cb.arc(c, 18, 0, TAU, 32, Color(PAPER, 0.9), 3.0, true)
	for i in 5:
		var ang := load_t * 4.2 + i * TAU / 5.0
		cb.line(c + Vector2(cos(ang), sin(ang)) * 4.0, c + Vector2(cos(ang), sin(ang)) * 16.0, Color(PAPER, 0.85), 3.0, true)
	cb.circle(c, 4, acc)
	_txt(f_zh, "正在加载", c + Vector2(-34, 8), 24, PAPER, HORIZONTAL_ALIGNMENT_RIGHT)
	_txt(f_body, "首次启动要编译画面着色器，可能要等十几秒，之后会很快", Vector2(w - safe_r - 20, 28), 12, Color(PAPER, 0.5), HORIZONTAL_ALIGNMENT_RIGHT)

# Mac 主菜单“退出游戏？”（B3，同 UE；iOS 不允许应用自己退出，安卓用连按两次返回键）
func _draw_quit() -> void:
	btns.clear()
	var w := size.x
	var h := size.y
	cb.rect(Rect2(Vector2.ZERO, size), Color(INK, 0.7))
	var b := Rect2(w * 0.5 - 260, h * 0.5 - 118, 520, 236)
	_skew(b, Color(INK, 0.94), SLANT * 0.5)
	_skew_line(b, Color(PAPER, 0.2), 1.2, SLANT * 0.5)
	_skew(Rect2(b.position.x + 12, b.position.y, 180, 4), accent, 0.4)
	_txt(f_zh, "退出游戏？", Vector2(b.get_center().x, b.position.y + 76), 40, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_body, "设置和成绩已自动保存", Vector2(b.get_center().x, b.position.y + 116), 15, Color(PAPER, 0.76), HORIZONTAL_ALIGNMENT_CENTER)
	_ghost_btn("quit_no", "继续游戏", Rect2(b.position.x + 40, b.end.y - 78, 200, 50))
	_ghost_btn("quit_yes", "退出到桌面", Rect2(b.end.x - 240, b.end.y - 78, 200, 50))

# ------------------------------------------------------------------ HUD（F1–F3：内容以 UE ApexHudWidget 为准；手机按 ui_parity 第 3 节保留中下小表盘、右上小地图）
var touch_tip := false        # 手机前两局开局显示触屏按钮说明（8 秒）
var _boost_max := 0.0
var _nitro_max := 0.0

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
	var auto_on: bool = car.auto != null
	var net_on: bool = main.net_on()
	var net_race: bool = net_on and main.net.room.get("mode", "") == "race"
	# 左上：模式信息（同 UE PaintInfo：三分钟剩余时间 + 时间条 / 三圈“1/3”+ 本圈用时 + 圈数条 / 自由漂移总分；下面一行两项）
	var zy := _hud_mode(bx + 10, auto_on, net_on, net_race)
	# 顶部中间：漂移得分、角度、倍率、衔接
	if drift_a > 0.01:
		_hud_drift(w, sc)
	_hud_callout(w)
	# 本机裁判判这一局无效：HUD 上方提示（6 秒，规格13 §3.1）
	var rn: String = main.referee.note() if main.referee != null else ""
	if rn != "":
		var rw := f_zh.get_string_size(rn, HORIZONTAL_ALIGNMENT_LEFT, -1, 22).x
		var rr := Rect2(w * 0.5 - rw * 0.5 - 30, 98, rw + 60, 38)
		_skew(rr, Color(INK_DEEP, 0.85))
		lan_warn_mark(Vector2(rr.position.x + 18, rr.get_center().y), 18)
		_txt(f_zh, rn, rr.get_center() + Vector2(6, 8), 22, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	# 本机自检发现修改：比赛中顶部一行红字（同 UE PaintGuard）
	if Guard.tampered != "":
		_txt(f_body, Guard.TAMPER_TEXT, Vector2(w * 0.5, 10 + 12), 13, Color(1.0, 0.36, 0.30), HORIZONTAL_ALIGNMENT_CENTER)
	# 区段名从左侧滑入（3.2 秒，中文主行 + 英文副行）
	_hud_zone(safe_l + 6, zy)
	if main.training.active and count <= 0.0 and not net_on and not auto_on:
		_hud_training(zy + (58.0 if zone_main != "" and zone_t < 3.2 else 0.0))
	_hud_wrong()
	# 随机效果：轮盘 / 生效横幅 / 上方一行 / 短提示（chaos.gd 的 hud_state，只读）
	if main.chaos != null:
		_draw_chaos(main.chaos.hud_state(), w, h)
	# 联机道具格和当前显示的状态、消息共用同一个避让区。
	var it: Items = main.items
	var item_area := Rect2()
	if it != null and it.on:
		var slot := Rect2(rx - 376, 14, 196, 70)
		var bottom := _draw_item_slot(slot, it, car)
		var left := slot.position.x - slot.size.y * SLANT
		item_area = Rect2(left, 0, w - left, bottom)
	var touch := _rects() if not auto_on and not Desk.active else {}
	if not auto_on and race_hud() != null:
		var controls := Rect2()
		if not touch.is_empty() and item_area.has_area():
			# 道具键在最上方，刹车键在最左。避让整个按键组，避免文字移到手刹上。
			var button: Array = touch["item"]
			var brake: Array = touch["brake"]
			var corner := Vector2(brake[0].x - brake[1], button[0].y - button[1])
			controls = Rect2(corner, size - corner)
		cb.flush()
		race_hud().call("draw", self, main, w, h, item_area, controls)
	# 漂移加速 / 撞墙失速（车速表上方）
	_draw_boost(Vector2(w * 0.5, h - 168 - safe_b), car)
	# 小地图
	_minimap(Vector2(rx - 64, 78), 58.0, car)
	# 随机效果：下个效果倒计时（小地图下面；ROOM_STATE 的 chaos_next）
	var ry := 150.0
	var cn: float = main.net.chaos_next_in() if net_on else -1.0
	if cn >= 0.0:
		_txt(f_zh, "下个效果 %d" % ceili(cn), Vector2(rx - 8, ry + 8), 18, GOLD, HORIZONTAL_ALIGNMENT_RIGHT)
		ry += 28.0
	if Save.show_fps:
		var p: Perf = main.perf
		var fc := GREEN if p.fps > p.target * 0.95 else (GOLD if p.fps > 55 else RED)
		# 联机道具格在的时候帧率挪到小地图下面（原来的位置和道具格叠在一起）
		var fp := Vector2(rx - 8, ry + 16) if (it != null and it.on) else Vector2(rx - 150, 34)
		_txt(f_num, "%d" % int(round(p.fps)), fp, 28, fc, HORIZONTAL_ALIGNMENT_RIGHT)
		_txt(f_num2, "FPS  %d%%" % int(p.scale * 100.0 + 0.5), fp + Vector2(4, 21), 16, Color(PAPER, 0.85), HORIZONTAL_ALIGNMENT_RIGHT)
	# 车速
	_speedo(Vector2(w * 0.5, h - 74 - safe_b), car)
	# 触控（桌面版不画触屏按钮，开局给 8 秒按键提示）
	if not auto_on:
		if not Desk.active:
			_draw_touch(touch)
			if touch_tip and hint_t < 8.0:
				_draw_touch_tips(clampf((8.0 - hint_t) / 1.2, 0.0, 1.0))
		elif hint_t < 8.0 or count > 0.0:
			_draw_key_hints(clampf((8.0 - (0.5 if count > 0.0 else hint_t)) / 1.2, 0.0, 1.0), it != null and it.on)
	else:
		_hud_auto(w, h, car)
	# 游乐场提示（9 秒，同 UE PaintTrainHint）
	if main.free_map() and not main.training.active and hint_t < 9.0 and not auto_on and count <= 0.0:
		var a2 := clampf(hint_t / 0.4, 0.0, 1.0) * clampf(9.0 - hint_t, 0.0, 1.0)
		var tw2 := _tw(f_body, "随便开 · 按一次复位原地扶正 · 连按两次回起点并复原道具", 15)
		var pr := Rect2(w * 0.5 - (tw2 + 120) * 0.5, h - 236 - safe_b, tw2 + 120, 40)
		_skew(pr, Color(INK, 0.66 * a2))
		_skew(Rect2(pr.position.x, pr.position.y, 6, pr.size.y), Color(accent, a2))
		_txt(f_zh, "游乐场", Vector2(pr.position.x + 22, pr.get_center().y + 8), 21, Color(PAPER, a2))
		_txt(f_body, "随便开 · 按一次复位原地扶正 · 连按两次回起点并复原道具", Vector2(pr.end.x - 16, pr.get_center().y + 6), 15, Color(PAPER, 0.86 * a2), HORIZONTAL_ALIGNMENT_RIGHT)
	# 联机通知（某人因反作弊被移出等，6 秒）
	if hud_note != "" and hud_note_t < 6.0:
		var na := clampf((6.0 - hud_note_t) / 0.6, 0.0, 1.0) * clampf(hud_note_t / 0.2, 0.0, 1.0)
		var nw := _tw(f_zh, hud_note, 20)
		var nr := Rect2(w * 0.5 - nw * 0.5 - 44, 300, nw + 78, 40)
		_skew(nr, Color(INK_DEEP, 0.72 * na))
		lan_warn_mark(Vector2(nr.position.x + 24, nr.get_center().y), 18)
		_txt(f_zh, hud_note, Vector2(nr.get_center().x + 12, nr.get_center().y + 7), 20, Color(PAPER, na), HORIZONTAL_ALIGNMENT_CENTER)
	_hud_count(w, h)

# 模式信息块；返回区段名横幅的 y
func _hud_mode(x: float, auto_on: bool, net_on: bool, net_race: bool) -> float:
	var sc: Score = main.score
	var mode: int = clampi(int(main.cur_mode), 0, 2)
	var mname: String = "自动漂移" if auto_on else String(GameData.MODES[mode])
	_skew(Rect2(x, 18, 5, 20), accent, 0.3)
	_txt(f_zh, mname, Vector2(x + 14, 35), 19, PAPER)
	var tot := Score.fmt_num(int(round(disp_total)))
	var big := tot
	var big_col := PAPER
	var la := "当前圈"
	var va := Score.fmt_lap(sc.lap_t)
	var lb := "最佳单漂"
	var vb := Score.fmt_num(sc.best)
	var race := mode == 2 and not auto_on
	if mode == 1 and not auto_on and not net_on:
		var left := maxf(0.0, 180.0 - sc.time)
		var secs := ceili(left)
		big = "%d:%02d" % [secs / 60, secs % 60]
		if secs <= 15:
			big_col = Color(RED, 0.65 + 0.35 * absf(sin(t * 5.0)))
		la = "总分"
		va = tot
		var k := clampf(left / 180.0, 0.0, 1.0)
		_skew(Rect2(x + 4, 102, 190, 3), Color(PAPER, 0.2), 0.5)
		if k > 0.0:
			_skew(Rect2(x + 4, 102, 190 * k, 3), RED if left < 15.0 else accent, 0.5)
	elif race:
		var n := sc.laps_total if sc.laps_total > 0 else 3
		big = "%d/%d" % [mini(sc.lap, n), n]
		la = "总分"
		va = tot
		lb = "最快圈"
		vb = Score.fmt_lap(sc.best_lap)
		for i in n:
			var col := accent if i + 1 < sc.lap or sc.finished else (Color(PAPER, 0.85) if i + 1 == sc.lap else Color(PAPER, 0.22))
			_skew(Rect2(x + 4 + i * 64, 102, 58, 3), col, 0.5)
	_txt(f_num, big, Vector2(x + 8, 74), 40, big_col)
	if race:
		var bw := _tw(f_num, big, 40)
		_txt(f_body, "本圈用时", Vector2(x + 24 + bw, 50), 11, Color(PAPER, 0.72))
		_txt(f_num2, Score.fmt_lap(sc.lap_t), Vector2(x + 22 + bw, 73), 24, accent)
	var y := 94.0
	_txt(f_body, la, Vector2(x + 4, y), 11, Color(PAPER, 0.72))
	var law := _tw(f_body, la, 11)
	_txt(f_num2, va, Vector2(x + 10 + law, y + 1), 16, PAPER)
	var x2 := maxf(x + 118.0, x + 22 + law + _tw(f_num2, va, 16) + 12.0)
	_txt(f_body, lb, Vector2(x2, y), 11, Color(PAPER, 0.72))
	_txt(f_num2, vb, Vector2(x2 + 6 + _tw(f_body, lb, 11), y + 1), 16, PAPER)
	var zy := 116.0
	if race and not net_on and main.lap_ghost.has_delta:
		var cs := roundi(main.lap_ghost.delta * 100.0)
		var col := GREEN if cs < 0 else (Color(1, 0.55, 0.4) if cs > 0 else PAPER)
		var label := "领先幽灵" if cs < 0 else ("落后幽灵" if cs > 0 else "追平幽灵")
		var gap := Rect2(x + 6, zy - 4, 207, 34)
		_skew(gap, Color(INK_DEEP, 0.78))
		_txt(f_body, label, Vector2(gap.position.x + 12, zy + 19), 17, col)
		_txt(f_num, "%.2f s" % (absi(cs) * 0.01), Vector2(gap.end.x - 12, zy + 20), 21, col, HORIZONTAL_ALIGNMENT_RIGHT)
		zy += 43.0
	# 联机竞速：名次（同 UE：在模式信息下面）
	if net_race:
		var rk: Array = net_rank_text()
		if rk[0] > 0 and rk[1] > 1:
			var rs := "第 %d 名" % rk[0]
			_txt(f_zh, rs, Vector2(x + 4, 140), 30, GOLD if rk[0] == 1 else PAPER)
			_txt(f_num2, "/ %d" % rk[1], Vector2(x + 12 + _tw(f_zh, rs, 30), 140), 20, Color(PAPER, 0.75))
			zy = 152.0
	return zy

# 漂移计分（同 UE PaintDrift：细刻度弧 ±70° 绿 / 橙 / 红、角度上色、倍率块弹跳、衔接条 + “衔接 x.x 秒”、贴弯标记）
func _hud_drift(w: float, sc: Score) -> void:
	var a := clampf(drift_a, 0.0, 1.0)
	var c := Vector2(w * 0.5, 66)
	var gc := Vector2(w * 0.5, 150)
	var gr := 108.0
	cb.arc(gc, gr, _gang(-12.5), _gang(12.5), 10, Color(PAPER, 0.26 * a), 3.0, true)
	_gauge_band(gc, gr, 12.5, 35.0, Color(GREEN, 0.5 * a))
	_gauge_band(gc, gr, 35.0, 55.0, Color(ORANGE, 0.55 * a))
	_gauge_band(gc, gr, 55.0, 70.0, Color(RED, 0.65 * a))
	var slip := clampf(disp_slip, -70.0, 70.0)
	var acol := _angle_col(absf(slip))
	if absf(slip) > 0.5:
		cb.arc_now(gc, gr, minf(_gang(0.0), _gang(slip)), maxf(_gang(0.0), _gang(slip)), 16, Color(acol, 0.9 * a), 5.0, true)
	var ang := _gang(slip)
	var dv := Vector2(cos(ang), sin(ang))
	var tv := Vector2(-dv.y, dv.x)
	cb.cpoly(PackedVector2Array([gc + dv * (gr + 5.0), gc + dv * (gr + 17.0) + tv * 6.0, gc + dv * (gr + 17.0) - tv * 6.0]), Color(acol, a))
	_txt(f_num, Score.fmt_num(int(disp_score)), c + Vector2(0, 18), 54, Color(PAPER, a), HORIZONTAL_ALIGNMENT_CENTER)
	var grow := 6.0 * mult_pop
	var mr := Rect2(c.x - 34 - grow, c.y + 26 - grow * 0.5, 68 + grow * 2.0, 24 + grow)
	_skew(mr, Color(accent.lerp(PAPER, 0.6 * mult_pop), a))
	_txt(f_num, "×%.1f" % sc.mult, mr.get_center() + Vector2(2, 8 + 2.0 * mult_pop), int(22.0 * (1.0 + 0.25 * mult_pop)), Color(INK, a), HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_num2, "%d°" % int(absf(disp_slip)), Vector2(mr.position.x - 12, c.y + 45), 22, Color(acol, a), HORIZONTAL_ALIGNMENT_RIGHT)
	if sc.clip:
		var pulse := 0.75 + 0.25 * sin(t * 9.0)
		var cr := Rect2(mr.end.x + 12, c.y + 27, 82, 22)
		_skew(cr, Color(GOLD, pulse * a))
		_txt(f_body, "贴弯 x1.65", cr.get_center() + Vector2(0, 5), 13, Color(INK, a), HORIZONTAL_ALIGNMENT_CENTER)
	# 衔接条：漂移断了以后 2.4 秒内接上倍率不断
	var g := 1.0 - sc.grace / Score.GRACE if (sc.drifting and sc.grace > 0.0) else (1.0 if sc.drifting else 0.0)
	var counting := g > 0.0 and g < 0.995
	var br := Rect2(c.x - 90, c.y + 58, 180, 4)
	cb.rect(br, Color(PAPER, 0.18 * a))
	var bc := (ORANGE if g > 0.4 else RED) if counting else Color(PAPER, 0.75)
	cb.rect(Rect2(br.get_center().x - br.size.x * g * 0.5, br.position.y, br.size.x * g, br.size.y), Color(bc, bc.a * a))
	if counting:
		var d10 := ceili(g * 24.0)
		_txt(f_body, "衔接 %d.%d 秒" % [d10 / 10, d10 % 10], c + Vector2(0, 78), 13, Color(bc, a), HORIZONTAL_ALIGNMENT_CENTER)

func _gauge_band(gc: Vector2, gr: float, d0: float, d1: float, col: Color) -> void:
	cb.arc(gc, gr, _gang(d0) + 0.006, _gang(d1) - 0.006, 12, col, 3.0, true)
	cb.arc(gc, gr, _gang(-d1) + 0.006, _gang(-d0) - 0.006, 12, col, 3.0, true)

static func _gang(deg: float) -> float:
	return -PI * 0.5 + clampf(deg, -70.0, 70.0) / 70.0 * 1.0821

# 事件提示：中文主行 + 英文副行，撞车红色（同 UE PaintCallout）
func _hud_callout(w: float) -> void:
	if callout == "" or callout_t > callout_dur:
		return
	var a := clampf((callout_dur - callout_t) / 0.4, 0.0, 1.0) * clampf(callout_t / 0.08, 0.0, 1.0)
	var e := _ease_out(callout_t / 0.22)
	var y := 172.0 if drift_a > 0.3 else 152.0
	var x := w * 0.5 + 34.0 * (1.0 - e)
	var col := RED if callout_k == 2 else GOLD
	var mw := maxf(_tw(f_zh, callout, 30), _tw(f_num2, callout_sub, 15)) + 110.0
	cb.poly(PackedVector2Array([Vector2(x - mw * 0.5, y - 30), Vector2(x, y - 30), Vector2(x, y + 28), Vector2(x - mw * 0.5, y + 28)]),
		PackedColorArray([Color(INK_DEEP, 0.0), Color(INK_DEEP, 0.62 * a * e), Color(INK_DEEP, 0.62 * a * e), Color(INK_DEEP, 0.0)]))
	cb.poly(PackedVector2Array([Vector2(x, y - 30), Vector2(x + mw * 0.5, y - 30), Vector2(x + mw * 0.5, y + 28), Vector2(x, y + 28)]),
		PackedColorArray([Color(INK_DEEP, 0.62 * a * e), Color(INK_DEEP, 0.0), Color(INK_DEEP, 0.0), Color(INK_DEEP, 0.62 * a * e)]))
	var k := 1.0 + 0.2 * exp(-callout_t * 9.0)
	_txt(f_zh, callout, Vector2(x, y + 6), int(30 * k), Color(col, a * e), HORIZONTAL_ALIGNMENT_CENTER)
	if callout_sub != "":
		_txt(f_num2, callout_sub, Vector2(x, y + 25), 15, Color(PAPER, 0.82 * a * e), HORIZONTAL_ALIGNMENT_CENTER)

func _hud_training(y: float) -> void:
	var run = main.training
	var x := safe_l + 8
	var r := Rect2(x, y, 292, 103)
	cb.rect(r, Color(INK_DEEP, 0.72))
	cb.rect(Rect2(x, y, 4, 103), accent)
	_txt(f_zh, "方案 %s" % CarTune.SLOTS[run.slot], Vector2(x + 14, y + 22), 17, accent)
	_txt(f_body, run.hint(), Vector2(r.end.x - 12, y + 21), 15, PAPER, HORIZONTAL_ALIGNMENT_RIGHT)
	_txt(f_body, "km/h", Vector2(x + 14, y + 43), 13, Color(PAPER, 0.68))
	_txt(f_body, "本次", Vector2(x + 175, y + 43), 13, Color(PAPER, 0.68), HORIZONTAL_ALIGNMENT_RIGHT)
	_txt(f_body, "最佳", Vector2(r.end.x - 12, y + 43), 13, Color(PAPER, 0.68), HORIZONTAL_ALIGNMENT_RIGHT)
	for i in 2:
		var cy := y + 68 + i * 25
		var live: bool = run.phase == (run.ACCEL if i == 0 else run.BRAKE)
		var value: float = run.last_accel if i == 0 else run.last_brake
		if live:
			value = run.elapsed if i == 0 else run.distance
		var fmt := "%.2f s" if i == 0 else "%.1f m"
		_txt(f_num2, "0 - 100" if i == 0 else "100 - 0", Vector2(x + 14, cy), 19, PAPER)
		_txt(f_num, fmt % value if value > 0.0 else "--", Vector2(x + 175, cy), 21, accent if live else PAPER, HORIZONTAL_ALIGNMENT_RIGHT)
		_txt(f_num2, fmt % run.best[i] if run.best[i] > 0.0 else "--", Vector2(r.end.x - 12, cy), 19, GREEN, HORIZONTAL_ALIGNMENT_RIGHT)
	if hint_t < 9.0:
		var fade := clampf(9.0 - hint_t, 0.0, 1.0)
		cb.rect(Rect2(x, r.end.y, r.size.x, 32), Color(INK_DEEP, 0.66 * fade))
		_txt(f_body, "复位一次扶正，连按两次回起点并复原道具", Vector2(x + 12, r.end.y + 21), 14, Color(PAPER, 0.86 * fade))

func _hud_zone(x0: float, y: float) -> void:
	if zone_main == "" or zone_t > 3.2:
		return
	var e := _ease_out(zone_t / 0.3)
	var a := minf(e, clampf((3.2 - zone_t) / 0.4, 0.0, 1.0))
	var zw := maxf(200.0, maxf(_tw(f_zh, zone_main, 24), _tw(f_num2, zone_sub, 12)) + 64.0)
	var r := Rect2(x0 - 40.0 * (1.0 - e), y, zw, 52)
	cb.poly(PackedVector2Array([r.position + Vector2(4, 0), Vector2(r.end.x + 4, r.position.y), Vector2(r.end.x - 4, r.end.y), Vector2(r.position.x - 4, r.end.y)]),
		PackedColorArray([Color(INK, 0.80 * a), Color(INK, 0.40 * a), Color(INK, 0.40 * a), Color(INK, 0.80 * a)]))
	_skew(Rect2(r.position.x, r.position.y, 6, r.size.y), Color(accent, a))
	_txt(f_zh, zone_main, r.position + Vector2(24, 26), 24, Color(PAPER, a))
	_txt(f_num2, zone_sub, r.position + Vector2(22, 44), 12, Color(accent, a))

# 逆行：红框“方向错误”+“请掉头，或按 R 复位到赛道”（同 UE PaintWrong；手机写点复位键）
func wrong_banner_rect() -> Rect2:
	return Rect2(size.x * 0.5 - 180, 226, 360, 64) if wrong_a >= 0.02 else Rect2()

func _hud_wrong() -> void:
	var r := wrong_banner_rect()
	if not r.has_area():
		return
	var f := 0.93 + 0.07 * sin(t * 10.0)
	_skew(r, Color(0.847, 0.118, 0.208, 0.94 * wrong_a * f))
	for i in 2:
		var dir := 1.0 if i == 0 else -1.0
		var bx2 := r.position.x + 34.0 if i == 0 else r.end.x - 34.0
		for k in 2:
			var xx := bx2 + dir * k * 15.0
			cb.polyline(PackedVector2Array([Vector2(xx + dir * 8.0, r.get_center().y - 13), Vector2(xx - dir * 6.0, r.get_center().y), Vector2(xx + dir * 8.0, r.get_center().y + 13)]),
				Color(PAPER, wrong_a * (0.55 + 0.45 * sin(t * 8.0 - k * 1.2))), 4.0, true)
	_txt(f_zh, "方向错误", r.get_center() + Vector2(0, 4), 30, Color(PAPER, wrong_a), HORIZONTAL_ALIGNMENT_CENTER)
	var sub := ("请掉头，或按 %s 复位到赛道" % Keys.name("reset")) if Desk.active else "请掉头，或点左上的复位键回到赛道"
	_txt(f_body, sub, r.get_center() + Vector2(0, 24), 13, Color(PAPER, 0.85 * wrong_a), HORIZONTAL_ALIGNMENT_CENTER)

# 自动漂移标识 + 进度（同 UE PaintAuto）；手机另有右上“运镜”按钮
func _hud_auto(w: float, h: float, car: Car) -> void:
	var r2 := Rect2(safe_l, h - 70 - safe_b, 420, 48)
	_skew(r2, Color(INK, 0.70))
	_skew(Rect2(r2.position.x, r2.position.y, 7, r2.size.y), accent)
	cb.circle(Vector2(r2.position.x + 26, r2.position.y + 18), 5, Color(RED, 0.55 + 0.45 * sin(t * 5.0)))
	_txt(f_zh, "自动漂移", Vector2(r2.position.x + 38, r2.position.y + 26), 21, PAPER)
	var dr: bool = main.cam.director
	var tip := ("任意驾驶键接管 · %s %s运镜 · 跑完复位" % [Keys.name("director"), "关" if dr else "开"]) if Desk.active else "碰任意驾驶键接管 · 跑完复位"
	_txt_fit(f_body, tip, Vector2(r2.end.x - 14, r2.position.y + 24), 13, r2.size.x - 140.0, Color(PAPER, 0.82), HORIZONTAL_ALIGNMENT_RIGHT)
	var bar := Rect2(r2.position.x + 24, r2.end.y - 13, r2.size.x - 50, 4)
	cb.rect(bar, Color(PAPER, 0.18))
	cb.rect(Rect2(bar.position, Vector2(maxf(4.0, bar.size.x * clampf(car.auto.s / maxf(car.auto.total, 1.0), 0.0, 1.0)), bar.size.y)), accent)
	if not Desk.active:
		_draw_touch(_rects(), 0.35)
		var rd := Rect2(w - safe_r - 330, 14, 96, 36)
		_skew(rd, Color(accent, 0.9) if dr else Color(INK, 0.6))
		_txt(f_zh, "运镜", rd.get_center() + Vector2(4, 8), 20, INK if dr else PAPER, HORIZONTAL_ALIGNMENT_CENTER)
		_b("director", rd)

# 倒计时 3.2 秒：“准备”→ 3 / 2 / 1（带圆环）→ GO!（扩散环）（A14，同 UE PaintCountdown）
func _hud_count(w: float, h: float) -> void:
	var c := Vector2(w * 0.5, h * 0.42)
	if count > 0.0:
		var stp := ceili(count)
		if stp > 3:
			_txt(f_zh, "准备", c + Vector2(0, 26), 76, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
			return
		var f := 1.0 - (count - floorf(count))
		var k := 1.0 + 0.7 * (1.0 - _ease_out(f / 0.28))
		var a := minf(_ease_out(f / 0.10), clampf((1.02 - f) / 0.22, 0.0, 1.0))
		cb.circle(c, 122, Color(INK_DEEP, 0.28))
		cb.arc(c, 100, 0, TAU, 64, Color(PAPER, 0.18), 4.0, true)
		cb.arc_now(c, 100, -PI * 0.5, -PI * 0.5 + TAU * (1.0 - f), 64, accent, 6.0, true)
		var rt := _ease_out(f / 0.55)
		cb.arc_now(c, 100.0 + 80.0 * rt, 0, TAU, 64, Color(accent, 0.55 * (1.0 - rt)), 3.0, true)
		var sz := int(130.0 * k)
		_txt(f_num, str(maxi(1, stp)), c + Vector2(0, sz * 0.36), sz, Color(ORANGE if stp == 1 else PAPER, a), HORIZONTAL_ALIGNMENT_CENTER)
	elif go_t < 1.1:
		var k2 := 0.7 + 0.3 * _ease_back(go_t / 0.25) + 0.25 * maxf(0.0, go_t - 0.6)
		var a2 := clampf((1.1 - go_t) / 0.45, 0.0, 1.0)
		var rt2 := _ease_out(go_t / 0.7)
		cb.arc_now(c, 90.0 + 280.0 * rt2, 0, TAU, 72, Color(accent, 0.6 * (1.0 - rt2)), 6.0, true)
		var sz2 := int(140.0 * k2)
		_txt(f_num, "GO!", c + Vector2(0, sz2 * 0.36), sz2, Color(accent.lerp(PAPER, 0.35), a2), HORIZONTAL_ALIGNMENT_CENTER)

# Mac 开局 8 秒的按键提示（跟改键走，同 UE PaintHint；表盘在中下，提示放左下角两列）
func _draw_key_hints(a: float, items_on: bool) -> void:
	if a <= 0.01:
		return
	var rows := [[Keys.name("throttle"), "油门"], [Keys.name("left") + " " + Keys.name("right"), "转向"], [Keys.name("hand"), "手刹起漂"], [Keys.name("brake"), "刹车"],
		[Keys.name("camera"), "视角"], [Keys.name("reset"), "复位"], [Keys.name("auto"), "自动漂移"], ["Esc", "暂停"]]
	if items_on:
		rows.append([Keys.name("item"), "道具"])
	if Save.manual:
		rows.append([Keys.name("shift_up") + " " + Keys.name("shift_down"), "升 / 降挡"])
	var per := 4 if rows.size() <= 8 else 5
	var x0 := safe_l + 4.0
	var y0 := size.y - 22.0 - safe_b - per * 30.0
	_skew(Rect2(x0 - 10, y0 - 12, 360, per * 30.0 + 14), Color(INK, 0.6 * a))
	for i in rows.size():
		var col := i / per
		var row := i % per
		var px := x0 + col * 176.0
		var py := y0 + row * 30.0 + 10.0
		var kw := maxf(28.0, _tw(f_body, String(rows[i][0]), 12) + 14.0)
		cb.rect(Rect2(px, py - 11, kw, 22), Color(PAPER, 0.94 * a))
		_txt(f_body, String(rows[i][0]), Vector2(px + kw * 0.5, py + 5), 12, Color(INK, a), HORIZONTAL_ALIGNMENT_CENTER)
		_txt(f_body, String(rows[i][1]), Vector2(px + kw + 8, py + 5), 14, Color(PAPER, 0.92 * a))

# 手机前两局开局 8 秒：触屏按钮旁边的说明（ui_parity 第 3 节：开局按键提示条手机不照搬，改成第一次进游戏时的触屏说明）
func _draw_touch_tips(a: float) -> void:
	if a <= 0.01:
		return
	var rc := _rects()
	var tips := [[Vector2(safe_l + 150, size.y - 200 - safe_b), "左半屏按住左右拖：转向", HORIZONTAL_ALIGNMENT_CENTER],
		[(rc["gas"][0] as Vector2) + Vector2(0, -80), "油门", HORIZONTAL_ALIGNMENT_CENTER],
		[(rc["hand"][0] as Vector2) + Vector2(-60, -10), "点一下手刹起漂", HORIZONTAL_ALIGNMENT_RIGHT],
		[(rc["brake"][0] as Vector2) + Vector2(-60, 6), "刹车（停住再按是倒车）", HORIZONTAL_ALIGNMENT_RIGHT],
		[Vector2(safe_l + 4, 82), "暂停 · 复位 · 视角（长按看车后）", HORIZONTAL_ALIGNMENT_LEFT]]
	if Save.manual:
		tips.append([(rc["dn"][0] as Vector2) + Vector2(-30, -26), "－ 降挡 / ＋ 升挡", HORIZONTAL_ALIGNMENT_RIGHT])
	for tp in tips:
		var p: Vector2 = tp[0]
		var s: String = tp[1]
		var al: int = tp[2]
		var tw := _tw(f_body, s, 13)
		var x := p.x - (tw if al == HORIZONTAL_ALIGNMENT_RIGHT else (tw * 0.5 if al == HORIZONTAL_ALIGNMENT_CENTER else 0.0))
		cb.rect(Rect2(x - 8, p.y - 16, tw + 16, 22), Color(INK, 0.72 * a))
		_txt(f_body, s, Vector2(x, p.y), 13, Color(GOLD, a))

func _icon(k: String, c: Vector2, col: Color, sz := 18.0) -> void:
	var s := sz / 18.0
	match k:
		"pause":
			cb.rect(Rect2(c.x - 8 * s, c.y - 9 * s, 5 * s, 18 * s), col)
			cb.rect(Rect2(c.x + 3 * s, c.y - 9 * s, 5 * s, 18 * s), col)
		"reset":
			cb.arc(c, 9 * s, 0.6, TAU - 0.5, 22, col, 2.6 * s, true)
			cb.cpoly(PackedVector2Array([c + Vector2(13, -9) * s, c + Vector2(13, 2) * s, c + Vector2(3, -2) * s]), col)
		"restart":
			cb.arc(c, 9 * s, -PI + 0.5, PI - 0.6, 22, col, 2.6 * s, true)
			cb.cpoly(PackedVector2Array([c + Vector2(-13, -9) * s, c + Vector2(-13, 2) * s, c + Vector2(-3, -2) * s]), col)
		"cam":
			cb.rect(Rect2(c.x - 11 * s, c.y - 7 * s, 15 * s, 14 * s), col)
			cb.cpoly(PackedVector2Array([c + Vector2(5, 0) * s, c + Vector2(12, -7) * s, c + Vector2(12, 7) * s]), col)
		"play":
			cb.cpoly(PackedVector2Array([c + Vector2(-6, -9) * s, c + Vector2(9, 0) * s, c + Vector2(-6, 9) * s]), col)
		"gear":
			cb.arc(c, 6.5 * s, 0, TAU, 20, col, 3.0 * s, true)
			for i in 8:
				var ang := i * TAU / 8.0
				cb.line(c + Vector2(cos(ang), sin(ang)) * 7.5 * s, c + Vector2(cos(ang), sin(ang)) * 10.5 * s, col, 3.2 * s)
		"pad":
			cb.arc(c + Vector2(-5, 2) * s, 5.5 * s, PI * 0.5, PI * 1.5, 10, col, 3.0 * s, true)
			cb.arc(c + Vector2(5, 2) * s, 5.5 * s, -PI * 0.5, PI * 0.5, 10, col, 3.0 * s, true)
			cb.line(c + Vector2(-5, -3.5) * s, c + Vector2(5, -3.5) * s, col, 3.0 * s)
			cb.line(c + Vector2(-5, 7.5) * s, c + Vector2(5, 7.5) * s, col, 3.0 * s)
			cb.line(c + Vector2(-7, 2) * s, c + Vector2(-3, 2) * s, col, 1.6 * s)
			cb.circle(c + Vector2(5, 2) * s, 1.4 * s, col)
		"home":
			cb.cpoly(PackedVector2Array([c + Vector2(0, -10) * s, c + Vector2(10, -1) * s, c + Vector2(-10, -1) * s]), col)
			cb.rect(Rect2(c.x - 6.5 * s, c.y - 1 * s, 13 * s, 10 * s), col)
		"exit":
			cb.polyline(PackedVector2Array([c + Vector2(2, -9) * s, c + Vector2(-8, -9) * s, c + Vector2(-8, 9) * s, c + Vector2(2, 9) * s]), col, 2.4 * s, true)
			cb.line(c + Vector2(-2, 0) * s, c + Vector2(10, 0) * s, col, 2.4 * s)
			cb.cpoly(PackedVector2Array([c + Vector2(11, 0) * s, c + Vector2(5, -5) * s, c + Vector2(5, 5) * s]), col)
		"map":
			cb.polyline(PackedVector2Array([c + Vector2(-10, -7) * s, c + Vector2(-3, -9) * s, c + Vector2(3, -7) * s, c + Vector2(10, -9) * s, c + Vector2(10, 7) * s, c + Vector2(3, 9) * s, c + Vector2(-3, 7) * s, c + Vector2(-10, 9) * s, c + Vector2(-10, -7) * s]), col, 2.2 * s, true)
			cb.line(c + Vector2(-3, -9) * s, c + Vector2(-3, 7) * s, col, 1.6 * s)
			cb.line(c + Vector2(3, -7) * s, c + Vector2(3, 9) * s, col, 1.6 * s)
		"check":
			cb.polyline(PackedVector2Array([c + Vector2(-8, 0) * s, c + Vector2(-2, 6) * s, c + Vector2(9, -6) * s]), col, 3.0 * s, true)
		"arrow_l":
			cb.polyline(PackedVector2Array([c + Vector2(4, -8) * s, c + Vector2(-4, 0) * s, c + Vector2(4, 8) * s]), col, 3.0 * s, true)
		"arrow_r":
			cb.polyline(PackedVector2Array([c + Vector2(-4, -8) * s, c + Vector2(4, 0) * s, c + Vector2(-4, 8) * s]), col, 3.0 * s, true)
		"crown":
			cb.cpoly(PackedVector2Array([c + Vector2(-11, 7) * s, c + Vector2(-11, -6) * s, c + Vector2(-5, 0) * s, c + Vector2(0, -9) * s, c + Vector2(5, 0) * s, c + Vector2(11, -6) * s, c + Vector2(11, 7) * s]), col)
		"sun":
			cb.circle(c, 5 * s, col)
			for i in 8:
				var ang := i * TAU / 8.0
				cb.line(c + Vector2(cos(ang), sin(ang)) * 8 * s, c + Vector2(cos(ang), sin(ang)) * 11 * s, col, 2.0 * s)
		"sunset":
			cb.arc(c + Vector2(0, 4) * s, 6 * s, PI, TAU, 12, col, 3.0 * s, true)
			cb.line(c + Vector2(-11, 5) * s, c + Vector2(11, 5) * s, col, 2.0 * s)
			for i in 5:
				var ang := PI + (i + 0.5) * PI / 5.0
				cb.line(c + Vector2(0, 4) * s + Vector2(cos(ang), sin(ang)) * 9 * s, c + Vector2(0, 4) * s + Vector2(cos(ang), sin(ang)) * 12 * s, col, 1.8 * s)
		"rain":
			cb.circle(c + Vector2(-4, -3) * s, 5 * s, col)
			cb.circle(c + Vector2(3, -4) * s, 6 * s, col)
			cb.rect(Rect2(c.x - 9 * s, c.y - 3 * s, 17 * s, 4 * s), col)
			for i in 3:
				cb.line(c + Vector2(-6 + i * 5, 4) * s, c + Vector2(-8 + i * 5, 9) * s, col, 1.8 * s)
		"cloud":
			# 阴天（UE ApexUIArt 的 Cloud：银岭峠“飘雪阴天”）：和“雨”同一朵云，不带雨丝，往下挪到正中
			cb.circle(c + Vector2(-4, 0) * s, 5 * s, col)
			cb.circle(c + Vector2(3, -1) * s, 6.5 * s, col)
			cb.rect(Rect2(c.x - 9.5 * s, c.y, 18 * s, 5 * s), col)
		"moon":
			cb.arc(c, 8 * s, PI * 0.35, PI * 1.65, 18, col, 3.2 * s, true)
			cb.arc(c + Vector2(3, -1) * s, 6 * s, PI * 0.45, PI * 1.55, 14, col, 1.2 * s, true)
		"mist":
			for i in 3:
				var yy := (-6 + i * 6) * s
				cb.polyline(PackedVector2Array([c + Vector2(-10 * s, yy), c + Vector2(-5 * s, yy - 2 * s), c + Vector2(0, yy), c + Vector2(5 * s, yy - 2 * s), c + Vector2(10 * s, yy)]), col, 2.0 * s, true)
		"mode_free":
			cb.arc(c + Vector2(-5, 0) * s, 5 * s, 0, TAU, 16, col, 2.6 * s, true)
			cb.arc(c + Vector2(5, 0) * s, 5 * s, 0, TAU, 16, col, 2.6 * s, true)
		"mode_attack":
			cb.arc(c + Vector2(0, 2) * s, 8 * s, 0, TAU, 20, col, 2.6 * s, true)
			cb.line(c + Vector2(0, 2) * s, c + Vector2(0, -3) * s, col, 2.2 * s)
			cb.line(c + Vector2(0, 2) * s, c + Vector2(4, 4) * s, col, 2.2 * s)
			cb.rect(Rect2(c.x - 3 * s, c.y - 10 * s, 6 * s, 3 * s), col)
		"mode_circuit":
			cb.line(c + Vector2(-8, -10) * s, c + Vector2(-8, 10) * s, col, 2.2 * s)
			for i in 3:
				for j in 2:
					if (i + j) % 2 == 0:
						cb.rect(Rect2(c.x + (-7 + i * 5) * s, c.y + (-9 + j * 5) * s, 5 * s, 5 * s), col)
			cb.rect(Rect2(c.x - 7 * s, c.y - 9 * s, 15 * s, 10 * s), col, false, 1.2 * s)
		"display":
			cb.rect(Rect2(c.x - 10 * s, c.y - 8 * s, 20 * s, 13 * s), col, false, 2.2 * s)
			cb.line(c + Vector2(0, 5) * s, c + Vector2(0, 9) * s, col, 2.2 * s)
			cb.line(c + Vector2(-5, 9) * s, c + Vector2(5, 9) * s, col, 2.2 * s)
		"wheel":
			cb.arc(c, 9 * s, 0, TAU, 22, col, 2.6 * s, true)
			cb.circle(c, 2.5 * s, col)
			cb.line(c + Vector2(-9, 0) * s, c + Vector2(9, 0) * s, col, 2.2 * s)
			cb.line(c, c + Vector2(0, 9) * s, col, 2.2 * s)
		"speaker":
			cb.cpoly(PackedVector2Array([c + Vector2(-10, -4) * s, c + Vector2(-5, -4) * s, c + Vector2(1, -9) * s, c + Vector2(1, 9) * s, c + Vector2(-5, 4) * s, c + Vector2(-10, 4) * s]), col)
			cb.arc(c + Vector2(2, 0) * s, 5 * s, -0.9, 0.9, 8, col, 2.0 * s, true)
			cb.arc(c + Vector2(2, 0) * s, 9 * s, -0.9, 0.9, 10, col, 2.0 * s, true)
		"keyboard":
			cb.rect(Rect2(c.x - 11 * s, c.y - 7 * s, 22 * s, 14 * s), col, false, 2.0 * s)
			for i in 4:
				cb.rect(Rect2(c.x + (-8 + i * 4.5) * s, c.y - 4 * s, 2.5 * s, 2.5 * s), col)
			cb.rect(Rect2(c.x - 6 * s, c.y + 2 * s, 12 * s, 2.5 * s), col)
		"globe":
			cb.arc(c, 9 * s, 0, TAU, 22, col, 2.0 * s, true)
			cb.line(c + Vector2(-9, 0) * s, c + Vector2(9, 0) * s, col, 1.6 * s)
			cb.arc(c, 4.5 * s, -PI * 0.5, PI * 0.5, 10, col, 1.6 * s, true)
			cb.arc(c, 4.5 * s, PI * 0.5, PI * 1.5, 10, col, 1.6 * s, true)
		"warn":
			lan_warn_mark(c, 18.0 * s)

# 随机效果 HUD。hs = main.chaos.hud_state()（每次同一个字典，只读别改）：
# line 上方一行（自己身上 / 全体：“火箭引擎 18s”，作用到别人：“巨无霸 → 小明 18s”）；rolling 生效前屏幕中间的轮盘（roll_name 滚动中的名字、
# roll_stop 停在选中的 pick 上、roll_left 离生效几秒）；banner 生效后 2.5 秒的横幅；note 短提示（换成新的才弹一次 callout）
var _chaos_note := ""

func _draw_prank(hs: Dictionary, w: float, h: float) -> void:
	var t := float(hs.dur) - float(hs.left)
	var x := w * 0.5
	var y := h * 0.34
	var gold := Color(1, 0.8, 0.3)
	match hs.id:
		"false_finish":
			_skew(Rect2(x-190, y-35, 380, 70), Color(INK, 0.88))
			for i in 38:
				cb.rect(Rect2(x-190+10*i, y-45+10*(i%2), 10, 10), PAPER)
			_txt(f_zh, "FINISH" if t < 2.0 else "假终点！继续冲刺", Vector2(x, y+12), 32, gold, HORIZONTAL_ALIGNMENT_CENTER)
		"fake_hang":
			cb.rect(Rect2(0, 0, w, h), Color(INK, 0.52))
			_skew(Rect2(x-165, y-38, 330, 76), Color(INK, 0.94))
			_txt(f_zh, "APEX DRIFT   未响应" if t < 2.4 else "恢复成功！", Vector2(x, y+4), 22, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
			cb.rect(Rect2(x-140, y+20, 168 if t < 2.4 else 280, 4), gold)
		"sneeze":
			var pulse := maxf(0.0, 1.0 - absf(fmod(t, 1.5)-0.85)*5.0)
			var lid := h * 0.44 * pulse
			cb.rect(Rect2(0, 0, w, lid), Color(INK, 0.96))
			cb.rect(Rect2(0, h-lid, w, lid), Color(INK, 0.96))
			_txt(f_zh, "阿嚏！" if pulse > 0.0 else "啊……", Vector2(x+pulse*25, y), 26+int(20*pulse), gold, HORIZONTAL_ALIGNMENT_CENTER)

func _draw_chaos(hs: Dictionary, w: float, h: float) -> void:
	if hs.get("self", false):
		_draw_prank(hs, w, h)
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
		if bn != "" and hs.id not in ["fake_hang", "false_finish", "sneeze"]:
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

func _circle_btn(c: Vector2, r: float, label: String, on: bool, col: Color, al: float, fs := 24) -> void:
	cb.circle(c, r, Color(INK, (0.42 if not on else 0.15) * al))
	if on:
		cb.circle(c, r, Color(col, 0.72 * al))
	cb.arc(c, r, 0, TAU, 48, Color(PAPER if not on else col, 0.75 * al), 2.2, true)
	_txt(f_zh, label, c + Vector2(0, fs * 0.375), fs, Color(INK if on else PAPER, (1.0 if on else 0.92) * al), HORIZONTAL_ALIGNMENT_CENTER)

func _draw_touch(rc: Dictionary, al := 1.0) -> void:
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
	# 手动挡：油门钮旁边的“＋ / －”（A8 手机做法）
	if Save.manual:
		for k in [["up", "＋", "shift_up"], ["dn", "－", "shift_down"]]:
			var c: Vector2 = rc[k[0]][0]
			var r: float = rc[k[0]][1]
			var dn := _b(k[2], Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0))
			_circle_btn(c, r, k[1], dn, PAPER, al, 22)
	if Save.steer_mode == 1:
		for k in ["left", "right"]:
			var c: Vector2 = rc[k][0]
			var on := (steer_out < -0.5) if k == "left" else (steer_out > 0.5)
			var r: float = rc[k][1]
			cb.circle(c, r, Color(accent, 0.7 * al) if on else Color(INK, 0.42 * al))
			cb.arc(c, r, 0, TAU, 48, Color(PAPER, 0.75 * al), 2.2, true)
			var s := -1.0 if k == "left" else 1.0
			cb.cpoly(PackedVector2Array([c + Vector2(s * 24, 0), c + Vector2(-s * 14, -24), c + Vector2(-s * 14, 24)]), Color(INK if on else PAPER, 0.95 * al))
	elif Save.steer_mode == 0:
		var c2 := Vector2(safe_l + 150, size.y - 104 - safe_b)
		for i in touches:
			if touches[i]["role"] == "steer":
				c2 = touches[i]["start"]
		cb.arc(c2, 78, PI * 1.12, PI * 1.88, 40, Color(PAPER, 0.5 * al), 3.0, true)
		cb.arc(c2, 78, PI * 0.12, PI * 0.88, 40, Color(PAPER, 0.2 * al), 2.0, true)
		var kx := c2 + Vector2(steer_disp * 70.0, 0)
		cb.circle(kx, 34, Color(accent, 0.75 * al) if absf(steer_disp) > 0.03 else Color(INK, 0.45 * al))
		cb.arc(kx, 34, 0, TAU, 40, Color(PAPER, 0.8 * al), 2.2, true)
		_txt(f_zh, "方向", kx + Vector2(0, 7), 18, Color(PAPER, 0.95 * al), HORIZONTAL_ALIGNMENT_CENTER)
	else:
		var c3 := Vector2(safe_l + 120, size.y - 70 - safe_b)
		cb.rect(Rect2(c3.x - 90, c3.y - 4, 180, 8), Color(INK, 0.5 * al))
		cb.rect(Rect2(c3.x, c3.y - 4, steer_disp * 90.0, 8) if steer_disp > 0.0 else Rect2(c3.x + steer_disp * 90.0, c3.y - 4, -steer_disp * 90.0, 8), Color(accent, al))
		_txt(f_zh, "左右倾斜手机转向", c3 + Vector2(0, -16), 17, Color(PAPER, 0.7 * al), HORIZONTAL_ALIGNMENT_CENTER)

# 联机道具格：拿着什么（名字 + 说明，规格13 §1.1）、怎么用；等房主发道具时写“等房主发道具…”；
# 下面一行行列出身上的道具效果（剩余秒，名字同 UE），再下面是道具消息（3 秒，同 UE PaintItems）
func _draw_item_slot(r: Rect2, it: Items, car: Car) -> float:
	var has := it.held != ""
	var col: Color = Items.COLORS.get(it.held, PAPER) if has else Color(PAPER, 0.4)
	var pop := (1.0 + 0.2 * exp(-it.held_t * 8.0)) if has else 1.0
	_skew(r, Color(INK, 0.62))
	_skew_line(r, Color(col, 0.9 if has else 0.35), 2.0)
	var how := ("道具 · %s / 手柄 B" % Keys.name("item")) if Desk.active else ("道具 · 手柄 B" if Input.get_connected_joypads().size() > 0 else "道具")
	_txt(f_body, how, r.position + Vector2(16, 20), 12, Color(PAPER, 0.7))
	if has:
		_txt(f_zh, String(Items.NAMES.get(it.held, it.held)), r.position + Vector2(16, 49), int(26 * pop), col)
		_txt_fit(f_body, String(Items.HINTS.get(it.held, "")), r.position + Vector2(16, 64), 11, r.size.x - 28.0, Color(PAPER, 0.75))
	elif it.wait_t > 0.0:
		_txt(f_zh, "等房主发道具…", r.position + Vector2(16, 49), 17, Color(PAPER, 0.65))
	else:
		_txt(f_zh, "—  开过道具箱拿", r.position + Vector2(16, 49), 17, Color(PAPER, 0.45))
	var x := r.position.x + 16.0
	var y := r.end.y + 22.0
	if car.shield_t > 0.0:
		y = _fx_line("护盾 %.1f 秒" % car.shield_t, Items.COLORS["shield"], x, y)
	if car.nitro_t > 0.0:
		y = _fx_line("氮气中", Items.COLORS["nitro"], x, y)
	if car.mega_t > 0.0:
		y = _fx_line("超级氮气 %.1f 秒" % car.mega_t, Items.COLORS["mega_nitro"], x, y)
	if car.star_t > 0.0:
		y = _fx_line("无敌星 %.1f 秒" % car.star_t, Color.from_hsv(fmod(t * 0.8, 1.0), 0.5, 1.0), x, y)
	if car.ghost_t > 0.0:
		y = _fx_line("幽灵 %.1f 秒" % car.ghost_t, Items.COLORS["ghost"], x, y)
	if car.tow_t > 0.0:
		y = _fx_line("牵引光束 %.1f 秒" % car.tow_t, Items.COLORS["tow"], x, y)
	if car.spike_t > 0.0:
		y = _fx_line("爆胎 %.1f 秒" % car.spike_t, Color(1, 0.42, 0.35), x, y)
	if car.glue_in or car.glue_t > 0.0:
		y = _fx_line("被胶水黏住", Items.COLORS["glue"], x, y)
	if car.thunder_t > 0.0:
		y = _fx_line("被雷劈小 %.1f 秒" % car.thunder_t, Color(1, 0.42, 0.35), x, y)
	if car.emp_t > 0.0:
		y = _fx_line("断电 %.1f 秒" % car.emp_t, Items.COLORS["emp"], x, y)
	if car.ice_t > 0.0:
		y = _fx_line("冻住 %.1f 秒" % car.ice_t, Items.COLORS["ice_shot"], x, y)
	for m in item_msgs:
		var age := t - float(m[2])
		if age < 0.0 or age > 3.0:
			continue
		var a := clampf((3.0 - age) / 0.5, 0.0, 1.0) * clampf(age / 0.12, 0.0, 1.0)
		var mc := RED if int(m[1]) == 2 else (GOLD if int(m[1]) == 1 else PAPER)
		_txt(f_zh, String(m[0]), Vector2(x, y + 4), 19, Color(mc, a))
		y += 26.0
	return y

func _fx_line(text: String, col: Color, x: float, y: float) -> float:
	_txt(f_zh, text, Vector2(x, y), 17, col)
	return y + 21.0

# 车速表上方：漂移攒的加速（三档刻度）、加速中（带剩余条）、撞墙失速；再上面是撞墙掉速 / 漂移加速的浮字（同 UE PaintBoost）
func _draw_boost(c: Vector2, car: Car) -> void:
	var ty := c.y - 46.0
	if wall_loss_t < 1.6:
		var a := clampf((1.6 - wall_loss_t) / 0.4, 0.0, 1.0)
		_txt(f_zh, "撞墙 −%d km/h" % roundi(wall_loss), Vector2(c.x, ty), 22, Color(RED, a), HORIZONTAL_ALIGNMENT_CENTER)
		ty -= 28.0
	if boost_lv_t < 1.6 and boost_lv > 0:
		var a2 := clampf((1.6 - boost_lv_t) / 0.4, 0.0, 1.0)
		var k := 1.0 + 0.25 * maxf(0.0, 1.0 - boost_lv_t / 0.25)
		_txt(f_zh, "漂移加速 Lv%d" % boost_lv, Vector2(c.x, ty), int(26.0 * k), Color(GOLD, a2), HORIZONTAL_ALIGNMENT_CENTER)
	# 道具：断电（电磁脉冲）/ 冻住（冰冻弹）时 HUD 闪
	if car.emp_t > 0.0:
		_txt(f_zh, "断电", c + Vector2(0, -4), 24, Color(0.4, 0.7, 1.0, 1.0 if fmod(t * 6.0, 1.0) >= 0.5 else 0.45), HORIZONTAL_ALIGNMENT_CENTER)
		return
	if car.ice_t > 0.0:
		_txt(f_zh, "冻住了", c + Vector2(0, -4), 24, Color(0.6, 0.9, 1.0, 0.7 + 0.3 * sin(t * 10.0)), HORIZONTAL_ALIGNMENT_CENTER)
		return
	if car.stun_t > 0.0 and car.stun_mul > 0.05:
		_txt(f_zh, "撞墙失速", c + Vector2(0, -4), 22, Color(RED, 0.6 + 0.4 * sin(t * 14.0)), HORIZONTAL_ALIGNMENT_CENTER)
		return
	if car.boost_t > 0.0 or car.nitro_t > 0.0 or car.mega_t > 0.0 or car.tow_t > 0.0:
		var blue := Color(0.45, 0.85, 1.0)
		_txt(f_zh, "加速中", c + Vector2(0, -8), 24, Color(blue, 0.7 + 0.3 * sin(t * 20.0)), HORIZONTAL_ALIGNMENT_CENTER)
		# 剩余条（漂移加速按这一次给的时长，氮气按 1.8 秒）
		_boost_max = maxf(_boost_max, car.boost_t) if car.boost_t > 0.0 else 0.0
		_nitro_max = maxf(_nitro_max, car.nitro_t) if car.nitro_t > 0.0 else 0.0
		var kb := car.boost_t / _boost_max if _boost_max > 0.0 else 0.0
		var kk := clampf(maxf(kb, car.nitro_t / maxf(_nitro_max, 1.8)), 0.0, 1.0)
		var br := Rect2(c.x - 90, c.y + 2, 180, 5)
		cb.rect(br, Color(INK_DEEP, 0.55))
		cb.rect(Rect2(br.position, Vector2(br.size.x * kk, br.size.y)), blue)
		return
	_boost_max = 0.0
	_nitro_max = 0.0
	var ch := car.drift_charge
	if ch < 0.05:
		return
	var bw := 180.0
	var u := clampf(ch / 3.0, 0.0, 1.0)
	var r := Rect2(c.x - bw * 0.5, c.y - 10.0, bw, 8.0)
	cb.rect(r, Color(INK, 0.55))
	var lv := 0 if ch < 0.6 else (1 if ch < 1.4 else (2 if ch < 2.4 else 3))
	var cols := [Color(PAPER, 0.5), Color(0.45, 0.85, 1.0), Color(0.6, 0.6, 1.0), Color(1.0, 0.55, 0.95)]
	var col: Color = cols[lv]
	cb.rect(Rect2(r.position, Vector2(bw * u, 8.0)), col)
	for th in [0.6, 1.4, 2.4]:
		var x := r.position.x + bw * float(th) / 3.0
		cb.line(Vector2(x, r.position.y - 2.0), Vector2(x, r.end.y + 2.0), Color(PAPER, 0.75), 1.5)
	if lv > 0:
		_txt(f_zh, "漂移加速 Lv%d" % lv, c + Vector2(0, -16), 16, col, HORIZONTAL_ALIGNMENT_CENTER)

# 车速表（中下小表盘，ui_parity 第 3 节：只加自动 / 手动、手刹灯、换挡提示；踏板弧和增压弧不做）
func _speedo(c: Vector2, car: Car) -> void:
	cb.circle(c, 74, Color(INK, 0.42))
	var a0 := PI * 0.80
	var a1 := PI * 2.20
	var red0 := 0.86
	cb.arc(c, 66, a0, lerpf(a0, a1, red0), 40, Color(PAPER, 0.18), 6.0, true)
	cb.arc(c, 66, lerpf(a0, a1, red0 + 0.006), a1, 10, Color(RED, 0.5), 6.0, true)
	var u := clampf((car.rpm - 900.0) / 7200.0, 0.0, 1.0)
	var redl := u > red0
	cb.arc_now(c, 66, a0, lerpf(a0, a1, minf(u, red0)), 48, accent, 6.0, true)
	if redl:
		cb.arc_now(c, 66, lerpf(a0, a1, red0), lerpf(a0, a1, u), 12, RED, 8.0, true)
	_txt(f_num, "%d" % int(car.kmh), c + Vector2(0, 14), 52, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_num2, "km/h", c + Vector2(0, 33), 16, Color(PAPER, 0.7), HORIZONTAL_ALIGNMENT_CENTER)
	var g := "R" if car.gear < 0 else str(car.gear)
	var r := Rect2(c.x - 18, c.y + 38, 32, 30)
	_skew(r, RED if redl else PAPER)
	_txt(f_num, g, r.get_center() + Vector2(3, 10), 28, PAPER if redl else INK, HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_body, "手动" if car.manual_on() else "自动", Vector2(r.end.x + 8, r.get_center().y + 6), 12, Color(PAPER, 0.76))
	if car.in_hand and car.auto == null:
		var hr := Rect2(c.x - 64, c.y + 42, 34, 20)
		_skew(hr, RED)
		_txt(f_body, "手刹", hr.get_center() + Vector2(0, 5), 12, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	# 手动挡换挡提示（同 UE ShiftHint：顶到 90% 转速升挡、转速低还踩油门降挡），放在表盘左边
	var hint := car.shift_hint()
	if hint != 0:
		var pulse := 0.65 + 0.35 * sin(t * 16.0)
		var key := (Keys.name("shift_up") if hint > 0 else Keys.name("shift_down")) if Desk.active else ("＋" if hint > 0 else "－")
		var hs := ("升挡  " if hint > 0 else "降挡  ") + key
		var hw := _tw(f_zh, hs, 18) + 26.0
		var sr := Rect2(c.x - 86 - hw, c.y - 20, hw, 30)
		_skew(sr, Color(RED if hint > 0 else accent, pulse))
		_txt(f_zh, hs, sr.get_center() + Vector2(0, 7), 18, PAPER, HORIZONTAL_ALIGNMENT_CENTER)

# ---- 小地图（右上；补漂移区高亮、起终点、车头箭头；可选车头朝上）
# 地图坐标 = (世界 z, −世界 x)（北朝上），_mm_pt 把世界坐标换成小地图上相对中心的像素（车头朝上时再转）
var _mm_rot := 0.0
var _mm_zoom := 1.0           # 规格14 §1.13：车开出赛道包围盒时整张小地图缩小，车点留在圈里（_minimap 每帧按车的位置算）

func _mm_k() -> float:
	return 58.0 * 1.62 * map_scale * _mm_zoom

func _mm_pt(p: Vector3) -> Vector2:
	var q := (Vector2(p.z, -p.x) - map_min) * _mm_k()
	return q.rotated(_mm_rot) if _mm_rot != 0.0 else q

func _draw_mm() -> void:
	mm.draw_circle(Vector2.ZERO, 62.0, Color(INK, 0.5))
	if map_pts.is_empty():
		return
	var k := _mm_k()
	var pts := PackedVector2Array()
	for p in map_pts:
		pts.append((p - map_min) * k)
	pts.append(pts[0])
	mm.draw_polyline(pts, Color(INK_DEEP, 0.85), 4.6, true)
	mm.draw_polyline(pts, Color(PAPER, 0.75), 2.4, true)
	_mm_zones(mm, pts)
	_mm_start(mm, pts)

func _mm_zones(ci: CanvasItem, pts: PackedVector2Array) -> void:
	var seg := PackedVector2Array()
	for i in map_zone.size():
		if map_zone[i] == 1:
			seg.append(pts[i])
			if i + 1 < pts.size():
				seg.append(pts[i + 1])
		elif seg.size() > 0:
			if seg.size() >= 2:
				ci.draw_polyline(seg, accent, 2.6, true)
			seg = PackedVector2Array()
	if seg.size() >= 2:
		ci.draw_polyline(seg, accent, 2.6, true)

# 起终点：横在赛道上的黑白格（同 UE 小地图）
func _mm_start(ci: CanvasItem, pts: PackedVector2Array) -> void:
	if pts.size() < 3:
		return
	var tv := (pts[1] - pts[0]).normalized()
	var nv := Vector2(-tv.y, tv.x)
	for i in range(-2, 2):
		ci.draw_line(pts[0] + nv * (i * 2.4), pts[0] + nv * (i * 2.4 + 2.4), PAPER if (i & 1) == 0 else INK_DEEP, 3.0)

func _minimap(c: Vector2, r: float, car: Car) -> void:
	if mm.position != c:
		mm.position = c
	if map_pts.is_empty():
		return
	var xf := car.visual_xf()
	var cpos := car.global_position
	var zw := minf(1.0, (r - 7.0) / maxf(((Vector2(cpos.z, -cpos.x) - map_min) * 58.0 * 1.62 * map_scale).length(), 1.0))
	if absf(zw - _mm_zoom) > 0.004:
		_mm_zoom = zw
		mm.queue_redraw()
	_mm_rot = 0.0
	if Save.map_heading:
		var fw := xf.basis.x
		_mm_rot = -PI * 0.5 - Vector2(fw.z, -fw.x).angle()
		cb.circle(c, 62.0, Color(INK, 0.5))
		var k := _mm_k()
		var pts := PackedVector2Array()
		for p in map_pts:
			pts.append(c + ((p - map_min) * k).rotated(_mm_rot))
		pts.append(pts[0])
		cb.polyline(pts, Color(INK_DEEP, 0.85), 4.6, true)
		cb.polyline(pts, Color(PAPER, 0.75), 2.4, true)
		cb.flush()
		_mm_zones(self, pts)
		_mm_start(self, pts)
	if main.net_on():
		for s in main.puppets:
			var pp: Node3D = main.puppets[s]
			if pp.visible:
				var mp := c + _mm_pt(pp.global_position)
				if mp.distance_to(c) < r + 6.0:
					cb.circle(mp, 4.4, INK)
					cb.circle(mp, 3.2, ORANGE)
	# 检查点的门（RaceHud.minimap_gates 按北朝上画；车头朝上时用画布变换绕圆心转同样的角度）
	var rh := race_hud()
	if rh != null:
		if _mm_rot != 0.0:
			cb.flush()
			draw_set_transform(c, _mm_rot, Vector2.ONE)
			cb.flush()
			rh.call("minimap_gates", self, main, Vector2.ZERO, _mm_k(), map_min)
			cb.flush()
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		else:
			cb.flush()
			rh.call("minimap_gates", self, main, c, _mm_k(), map_min)
	var m := c + _mm_pt(cpos)
	if m.distance_to(c) < r + 6.0:
		# 车头箭头
		var f := xf.basis.x
		var hd := Vector2(f.z, -f.x).normalized().rotated(_mm_rot)
		var sd := Vector2(-hd.y, hd.x)
		var arrow := PackedVector2Array([m + hd * 7.0, m - hd * 5.0 + sd * 5.0, m - hd * 2.5, m - hd * 5.0 - sd * 5.0])
		cb.cpoly(arrow, accent)
		arrow.append(arrow[0])
		cb.polyline(arrow, INK_DEEP, 1.4, true)

# ------------------------------------------------------------------ 主菜单（B1–B4：内容同 UE ApexMenuScreens；布局按 ui_parity 第 3 节保留手机的底部地图卡 + 选项条，点卡就载入）
func _panel(r: Rect2, al := 0.62) -> void:
	cb.rect(r, Color(INK, al))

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

# 带图标（和一行说明）的分段：模式 3 块、天气 3 块（同 UE 主菜单的模式 / 天气块）
func _icon_seg(id: String, names: Array, icons: Array, descs: Array, sel: int, r: Rect2) -> void:
	var n := names.size()
	var gap := 8.0
	var w := (r.size.x - gap * (n - 1)) / n
	var roomy := w > 108.0
	for i in n:
		var q := Rect2(r.position.x + i * (w + gap), r.position.y, w, r.size.y)
		var dn := _b("%s:%d" % [id, i], q)
		var on := i == sel
		_skew(q, PAPER if on else Color(1, 1, 1, 0.22 if dn else 0.09))
		if on:
			_skew(Rect2(q.position.x, q.position.y, 6, q.size.y), accent)
		var col := INK if on else PAPER
		var tx := q.position.x + 12.0
		if roomy:
			_icon(String(icons[i]), Vector2(q.position.x + 24, q.get_center().y), col, 17.0)
			tx = q.position.x + 42.0
		var desc := String(descs[i]) if i < descs.size() else ""
		var sub := desc != "" and roomy
		_txt_fit(f_zh, String(names[i]), Vector2(tx, q.get_center().y + (0.0 if sub else 7.0)), 18, q.end.x - tx - 6.0, col)
		if sub:
			_txt_fit(f_body, desc, Vector2(tx, q.get_center().y + 17.0), 10, q.end.x - tx - 6.0, Color(INK, 0.7) if on else Color(PAPER, 0.55))

# 调校草稿实时预览外观，保存后启用性能。
var tune_saved := []
var tune_drafts := []
var tune_results: Array[Vector2] = []
var tune_map := 0
var tune_laps: Array[float] = []
var tune_slot := 0
var tune_active := 0
var tune_factory := false
var tune_error := ""

func open_tuning() -> void:
	var factory: Dictionary = GameData.cars[Save.car]
	tune_saved = Save.tuning_set_for(factory)
	tune_drafts = tune_saved.duplicate(true)
	_load_tuning_results(Save.map)
	tune_active = Save.tuning_slot(factory.id)
	tune_slot = tune_active
	tune_factory = false
	tune_error = ""
	screen = "tuning"
	_frame_tuning()
	nav_focus("tune_minus:0")

func _load_tuning_results(map_index: int) -> void:
	tune_map = posmod(map_index, GameData.MAPS.size())
	var factory: Dictionary = GameData.cars[Save.car]
	var map_id: String = GameData.MAPS[tune_map].id
	tune_results.clear()
	tune_laps.clear()
	for i in CarTune.SLOTS.size():
		if map_id == "TrainingPark":
			tune_results.append(Save.training_for(factory, i, Save.assist, Save.manual))
		tune_laps.append(0.0 if map_id == "TrainingPark" else Save.tuning_lap_for(map_id, factory, i))

func edit_tuning(cmd: String, index: int) -> void:
	if cmd == "tune_map":
		_load_tuning_results(tune_map + index)
		return
	tune_error = ""
	var draft: Dictionary = tune_drafts[tune_slot]
	match cmd:
		"tune_slot":
			if index >= 0 and index < tune_drafts.size():
				tune_slot = index
		"tune_preset":
			draft.points = CarTune.preset(index, GameData.cars[Save.car].top)
		"tune_undo":
			tune_drafts[tune_slot] = tune_saved[tune_slot].duplicate(true)
		"tune_stock":
			draft.points = CarTune.STOCK.duplicate()
			draft.kit = 0
		"tune_compare":
			tune_factory = not tune_factory
		"tune_kit":
			var shift := index * 2
			var style := ((int(draft.kit) >> shift) + 1) % 4
			draft.kit = (int(draft.kit) & ~(3 << shift)) | (style << shift)
		"tune_minus", "tune_plus":
			var step := 1 if cmd == "tune_plus" else -1
			if not CarTune.adjust(draft.points, index, step, GameData.cars[Save.car].top):
				tune_error = "这项已降至原厂的 50%" if step < 0 else "先降低另一项，再加点"

func save_tuning(factory: Dictionary) -> bool:
	for i in tune_drafts.size():
		var left := CarTune.available(tune_drafts[i].points)
		if left != 0:
			tune_slot = i
			tune_error = "方案 %s 还有 %d 点待分配，分配完或撤销本组后再保存" % [CarTune.SLOTS[i], left]
			return false
	if not Save.save_tuning_set(factory, tune_drafts, tune_slot):
		tune_error = "保存失败，请重试"
		return false
	return true

func _draw_tuning_results(x: float, y: float, width: float) -> void:
	var track: Dictionary = GameData.MAPS[tune_map]
	var park: bool = track.id == "TrainingPark"
	var title := "游乐场 · 零百加速 / 百零制动" if park else String(track.name) + " · 最快圈"
	var label_width := width * 0.31
	_btn("tune_map:-1", "‹", Rect2(x, y - 18, 44, 36), false, 24)
	_btn("tune_map:1", "›", Rect2(x + label_width - 44, y - 18, 44, 36), false, 24)
	_txt_fit(f_body, title, Vector2(x + label_width * 0.5, y + 6), 16, label_width - 102, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var best_cs := 0
	for i in CarTune.SLOTS.size():
		if tune_laps[i] <= 0.0 or tune_saved[i].points != tune_drafts[i].points:
			continue
		var cs := floori(tune_laps[i] * 100.0)
		if best_cs == 0 or cs < best_cs:
			best_cs = cs
	for i in CarTune.SLOTS.size():
		var value := "未实测"
		if tune_saved[i].points != tune_drafts[i].points:
			value = "配点已改"
		elif park:
			var pair := tune_results[i]
			var accel := "%.2f s" % pair.x if pair.x > 0.0 else "--"
			var brake := "%.1f m" % pair.y if pair.y > 0.0 else "--"
			value = accel + "   /   " + brake
		elif tune_laps[i] > 0.0:
			var gap := floori(tune_laps[i] * 100.0) - best_cs
			value = Score.fmt_lap(tune_laps[i]) + ("   最快" if gap == 0 else "   +%.2f s" % (gap * 0.01))
		var result := "%s    %s" % [CarTune.SLOTS[i], value]
		_txt_fit(f_body, result, Vector2(x + width * (0.33 + 0.225 * i), y + 7), 17, width * 0.218, accent if tune_slot == i else PAPER)

func _tune_page() -> Rect2:
	var width := minf(1230.0, size.x - safe_l - safe_r - 32.0)
	return Rect2(safe_l + (size.x - safe_l - safe_r - width) * 0.5, (size.y - safe_b - 574.0) * 0.5, width, 574)

func _tune_window() -> Rect2:
	var page := _tune_page()
	var width := minf(page.size.x * 0.414, page.size.x - 604.0)
	return Rect2(page.position + Vector2(0, 63), Vector2(width, 270))

func _frame_tuning() -> void:
	var view := _tune_window()
	main.cam.tuning_window = Rect2(view.position / size, view.size / size)

func _draw_tune_help() -> void:
	const HELP := [
		"提高直道上的最高车速。长直道更容易发挥优势。",
		"增加驱动力，起步和出弯提速更快。",
		"增强轮胎的侧向抓地，过弯更稳，车尾更难滑出。",
		"增大漂移时的甩尾角度，手动控制时更容易甩动车尾。",
		"加快打方向和回正的速度，连续变向更灵敏。",
		"增强脚刹的减速力度，入弯前可以更晚刹车。",
	]
	var page := _tune_page()
	var x := page.position.x
	var y := page.position.y
	var width := page.size.x
	var faded := Color(PAPER, 0.75)
	cb.rect(Rect2(Vector2.ZERO, size), Color(INK_DEEP, 0.97))
	_title(x, y + 40, "属性说明", GameData.cars[Save.car].name)
	_btn("tune_resume", "返回调校", Rect2(page.end.x - 165, y + 2, 165, 50), true, 21)
	_txt_fit(f_body, "每项最低为原厂的 50%，最后一步减到下限为止。将点数分配完即可保存。", Vector2(x, y + 89), 20, width, faded)
	for i in CarTune.LABELS.size():
		var cy := y + 147 + i * 67
		cb.rect(Rect2(x, cy - 34, width, 1), Color(PAPER, 0.14))
		_txt(f_zh, CarTune.LABELS[i], Vector2(x + 6, cy + 8), 24, PAPER)
		var change := "+1 km/h" if i == CarTune.SPEED else "+%s%%" % str(CarTune.STEPS[i])
		_txt(f_body, "每点 " + change, Vector2(x + 104, cy + 7), 19, accent)
		_txt_fit(f_body, HELP[i], Vector2(x + 270, cy + 7), 20, width - 276, PAPER)
	_txt_fit(f_body, "百分比以原厂为 100%。上条显示对比值，下条显示调校后数值，白线标记原厂。", Vector2(x, y + 563), 18, width, faded)

func _draw_tuning() -> void:
	var factory: Dictionary = GameData.cars[Save.car]
	var before: Array = CarTune.STOCK if tune_factory else tune_saved[tune_active].points
	var tune_draft: Array = tune_drafts[tune_slot].points
	var tune_kit: int = tune_drafts[tune_slot].kit
	var left := CarTune.available(tune_draft)
	var page := _tune_page()
	var x := page.position.x
	var y := page.position.y
	var width := page.size.x
	var edge := page.end.x
	var view := _tune_window()
	var stats := view.end.x + 29
	var faded := Color(PAPER, 0.75)
	var bg := Color(INK_DEEP, 0.95)
	cb.rect(Rect2(0, 0, size.x, view.position.y), bg)
	cb.rect(Rect2(0, view.end.y, size.x, size.y - view.end.y), bg)
	cb.rect(Rect2(0, view.position.y, x, view.size.y), bg)
	cb.rect(Rect2(view.end.x, view.position.y, size.x - view.end.x, view.size.y), bg)
	cb.rect(Rect2(x, view.end.y - 31, 125, 31), Color(INK_DEEP, 0.76))
	_txt(f_body, "拖动旋转视角", Vector2(x + 12, view.end.y - 10), 16, PAPER)
	_title(x, y + 36, "车辆调校", factory.name, 34)
	var ready_to_save := true
	var slot_step := minf(120, width * 0.105)
	for i in CarTune.SLOTS.size():
		var label := ("当前 " if i == tune_active else "方案 ") + String(CarTune.SLOTS[i])
		if tune_saved[i] != tune_drafts[i]:
			label += " *"
		if CarTune.available(tune_drafts[i].points) != 0:
			ready_to_save = false
		_btn("tune_slot:%d" % i, label, Rect2(x + width * 0.35 + slot_step * i, y + 2, slot_step - 12, 44), i == tune_slot, 18)
	_txt(f_zh, "可用点数   %d" % left, Vector2(edge - 154, y + 33), 23, accent, HORIZONTAL_ALIGNMENT_RIGHT)
	_btn("tune_help", "属性说明", Rect2(edge - 119, y + 2, 119, 44), false, 18)
	var tip := "每项最低为原厂的 50%，减点可转给其他项。"
	if _last_pad or Desk.active:
		tip = ("LB / RB 切方案，LT / RT 查赛道" if _last_pad else "Q / E 切方案，Z / C 查赛道") + "   ·   " + tip
	_txt_fit(f_body, tip if tune_error == "" else tune_error, Vector2(stats, y + 78), 16, edge - stats, faded if tune_error == "" else Color(1, 0.55, 0.4))
	_txt(f_zh, "性能", Vector2(stats, y + 111), 19, PAPER)
	_txt(f_zh, "原厂" if tune_factory else "调校前 %s" % CarTune.SLOTS[tune_active], Vector2(edge - 362, y + 111), 17, faded, HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_zh, "调校后 %s" % CarTune.SLOTS[tune_slot], Vector2(edge - 240, y + 111), 17, accent, HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_zh, "点数", Vector2(edge - 85, y + 111), 17, faded, HORIZONTAL_ALIGNMENT_CENTER)
	for i in CarTune.LABELS.size():
		var cy := y + 150 + i * 58
		var diff := int(tune_draft[i]) - int(before[i])
		var col := accent
		if diff != 0:
			col = Color(0.36, 1, 0.73) if diff > 0 else Color(1, 0.52, 0.39)
		cb.rect(Rect2(stats, cy - 28, edge - stats, 1), Color(PAPER, 0.14))
		_txt(f_zh, CarTune.LABELS[i], Vector2(stats, cy + 7), 21, PAPER)
		var bar_x := stats + 59
		var bar_w := edge - 430 - bar_x
		# 灰色上条是基准，下条显示草稿，白线固定在原厂位置。
		var stock := float(factory.top) if i == CarTune.SPEED else 100.0
		var span := stock * 0.5 + CarTune.limit(i, factory.top) * float(CarTune.STEPS[i])
		var stock_mark := 0.05 + 0.95 * stock * 0.5 / span
		for row in 2:
			var value := CarTune.value(before if row == 0 else tune_draft, i, factory.top)
			var fraction := 0.05 + 0.95 * (value - stock * 0.5) / span
			var bar_y := cy - 11 + row * 14
			cb.rect(Rect2(bar_x, bar_y, bar_w, 8), Color(PAPER, 0.11))
			cb.rect(Rect2(bar_x, bar_y, bar_w * fraction, 8), Color(PAPER, 0.50) if row == 0 else col)
		cb.rect(Rect2(bar_x + bar_w * stock_mark - 1, cy - 14, 2, 28), faded)
		_txt(f_num2, CarTune.number(before, i, factory.top), Vector2(edge - 362, cy + 7), 21, faded, HORIZONTAL_ALIGNMENT_CENTER)
		_icon("arrow_r", Vector2(edge - 301, cy), faded, 13.0)
		_txt(f_num, CarTune.number(tune_draft, i, factory.top), Vector2(edge - 240, cy + 8), 22, col, HORIZONTAL_ALIGNMENT_CENTER)
		_btn("tune_minus:%d" % i, "-", Rect2(edge - 170, cy - 23, 50, 46), false, 26)
		var points := "0" if tune_draft[i] == 0 else "%+d" % int(tune_draft[i])
		_txt(f_num2, points, Vector2(edge - 85, cy + 8), 23, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
		_btn("tune_plus:%d" % i, "+", Rect2(edge - 50, cy - 23, 50, 46), false, 26)
	var col_w := (view.size.x + 14) / 3.0
	var font_size := mini(18, int((col_w - 25.0) / 6.5))
	for i in Car.KIT_LABELS.size():
		var style := (tune_kit >> (i * 2)) & 3
		var label := "%s  %s" % [Car.KIT_LABELS[i], Car.KIT_OPTIONS[i][style]]
		var r := Rect2(x + (i % 3) * col_w, y + (347 if i < 3 else 407), col_w - 14, 46)
		_btn("tune_kit:%d" % i, label, r, false, font_size)
		if i >= 3:
			var tint: Color = Color(0.28, 0.67, 1) if i == 3 and style == 0 else Car.KIT_COLORS[style]
			_skew(Rect2(r.position, Vector2(6, r.size.y)), tint)
	_btn("tune_compare", "对比当前方案" if tune_factory else "对比原厂", Rect2(x + 2 * col_w, y + 407, col_w - 14, 46), false, font_size)
	_draw_tuning_results(x, y + 490, width)
	var save_w := minf(300.0, width * 0.26)
	var preset_end := edge - save_w - 38.0
	var step := (preset_end - x - 90.0) / 6.0
	var fs := mini(20, int((step - 18) / 4.0))
	_btn("tune_back", "取消返回", Rect2(x, y + 516, step - 12, 50), false, fs)
	_btn("tune_undo", "撤销本组", Rect2(x + step, y + 516, step - 12, 50), false, fs)
	_btn("tune_stock", "恢复原厂", Rect2(x + 2 * step, y + 516, step - 12, 50), false, fs)
	_txt(f_body, "快速配点", Vector2(x + 3 * step + 41, y + 547), 17, faded, HORIZONTAL_ALIGNMENT_CENTER)
	for i in CarTune.PRESET_NAMES.size():
		_btn("tune_preset:%d" % i, CarTune.PRESET_NAMES[i], Rect2(preset_end - step * (3 - i) + 12, y + 516, step - 12, 50), false, 20)
	_btn("tune_save", "全部保存 · 启用 %s" % CarTune.SLOTS[tune_slot], Rect2(edge - save_w, y + 512, save_w, 58), ready_to_save, 23)

func _draw_menu() -> void:
	var w := size.x
	var h := size.y
	var m: Dictionary = GameData.MAPS[Save.map]
	var hints := Desk.active or Input.get_connected_joypads().size() > 0
	# 压暗
	cb.poly(PackedVector2Array([Vector2(0, 0), Vector2(w * 0.5, 0), Vector2(w * 0.34, h), Vector2(0, h)]), PackedColorArray([Color(INK, 0.78), Color(INK, 0.0), Color(INK, 0.0), Color(INK, 0.78)]))
	cb.poly(PackedVector2Array([Vector2(0, h - 300), Vector2(w, h - 300), Vector2(w, h), Vector2(0, h)]), PackedColorArray([Color(INK, 0.0), Color(INK, 0.0), Color(INK, 0.92), Color(INK, 0.92)]))
	cb.poly(PackedVector2Array([Vector2(w - 560, 0), Vector2(w - 310, 0), Vector2(w - 310, h), Vector2(w - 520, h)]), PackedColorArray([Color(INK, 0.0), Color(INK, 0.80), Color(INK, 0.80), Color(INK, 0.0)]))
	cb.rect(Rect2(w - 310, 0, 310, h), Color(INK, 0.80))
	var x := safe_l + 6
	var rx := w - safe_r
	# ---- 顶栏：字标 + “日本漂移之旅”；右边 联机对战 / 设置 / 操作说明 /（Mac）退出（B1、B3）
	for k in 3:
		_skew(Rect2(x + k * 11, 20, 6, 32), Color(accent, 1.0 - 0.3 * k), 0.34)
	_txt(f_num, "APEX DRIFT", Vector2(x + 44, 50), 40, PAPER)
	var lw := _tw(f_num, "APEX DRIFT", 40)
	var bxr := rx
	var top := [["help", "操作说明", "pad", 132.0], ["settings", "设置", "gear", 100.0]]
	if Desk.active:
		top.push_front(["quit", "退出", "exit", 100.0])
	for b in top:
		bxr -= float(b[3])
		var r := Rect2(bxr, 16, float(b[3]), 40)
		var dn := _b(String(b[0]), r)
		_skew(r, Color(PAPER, 0.92) if dn else Color(1, 1, 1, 0.12))
		var col := INK if dn else PAPER
		var tw := _tw(f_zh, String(b[1]), 20)
		_icon(String(b[2]), Vector2(r.get_center().x - (tw + 26) * 0.5 + 9, r.get_center().y), col, 17.0)
		_txt(f_zh, String(b[1]), Vector2(r.get_center().x - (tw + 26) * 0.5 + 26, r.get_center().y + 7), 20, col)
		bxr -= 10.0
	var rl := Rect2(bxr - 136, 16, 136, 40)
	var ldn := _b("lan", rl)
	_skew(rl, accent if ldn else Color(accent, 0.30))
	_skew_line(rl, accent, 1.5)
	_icon("globe", Vector2(rl.position.x + 26, rl.get_center().y), PAPER, 16.0)
	_txt(f_zh, "联机对战", Vector2(rl.position.x + 44, rl.get_center().y + 7), 20, PAPER)
	if x + 64 + lw + 150 < rl.position.x - 12:
		_skew(Rect2(x + 60 + lw, 26, 2, 26), Color(PAPER, 0.35), 0.34)
		_txt(f_zh, "日本漂移之旅", Vector2(x + 74 + lw, 46), 18, Color(PAPER, 0.75))
	# ---- 地图标题区：印章、地区、地名、英文名、简介、三项数据（赛道全长 / 挑战最高分 / 最快单圈）
	var y0 := 72.0
	_seal(Rect2(x, y0, 32, 32), String(m["seal"]))
	_txt(f_body, String(m["region"]), Vector2(x + 44, y0 + 22), 15, PAPER)
	_txt(f_zh, String(m["name"]), Vector2(x - 2, y0 + 84), 56, PAPER)
	_txt(f_num2, String(m["en"]), Vector2(x + 2, y0 + 108), 20, accent)
	_txt_fit(f_body, String(m["tag"]), Vector2(x + 2, y0 + 134), 15, rx - 320.0 - x, Color(PAPER, 0.9))
	var atk: float = float(Save.best.get(GameData.rec_key(Save.map, "1"), 0.0))
	var lap: float = float(Save.best.get(GameData.rec_key(Save.map, GameData.LAP_KEY), 0.0))
	var stats := [["赛道全长", "%s km" % m["km"]], ["挑战最高分", Score.fmt_num(int(atk)) if atk > 0.0 else "--"], ["最快单圈", Score.fmt_lap(lap)]]
	var sx := x + 4.0
	var sy := y0 + 168.0
	for s in stats:
		_skew(Rect2(sx, sy - 18, 3, 40), Color(accent, 0.9))
		_txt(f_body, String(s[0]), Vector2(sx + 12, sy - 4), 12, Color(PAPER, 0.72))
		_txt(f_num, String(s[1]), Vector2(sx + 11, sy + 20), 24, PAPER)
		sx += maxf(maxf(_tw(f_body, String(s[0]), 12), _tw(f_num, String(s[1]), 24)) + 36.0, 104.0)
	# ---- 右侧车库：选择车辆 GARAGE、n / 车数（v2.14 起 11 辆）、车名、类别色块、简介、5 条性能条（极速条旁写 km/h）、序号点、上一辆 / 下一辆、漆色和名字
	var c: Dictionary = GameData.cars[Save.car]
	var px := rx - 300
	var cy0 := 70.0
	_section(px, cy0 + 14, "", "选择车辆", "GARAGE", 18)
	_txt(f_num2, "%d / %d" % [Save.car + 1, GameData.cars.size()], Vector2(rx - 8, cy0 + 14), 16, Color(PAPER, 0.76), HORIZONTAL_ALIGNMENT_RIGHT)
	_txt_fit(f_num, String(c["name"]), Vector2(px, cy0 + 56), 40, 290.0, PAPER)
	var ctw := _tw(f_zh, String(c["cls"]), 16)
	var tagr := Rect2(px + 4, cy0 + 64, ctw + 22, 24)
	_skew(tagr, accent)
	_txt(f_zh, String(c["cls"]), tagr.get_center() + Vector2(0, 6), 16, INK, HORIZONTAL_ALIGNMENT_CENTER)
	_txt_fit(f_body, String(c["tag"]), Vector2(px + 2, cy0 + 108), 13, 292.0, Color(PAPER, 0.86))
	# 性能条（规格13 §5）：原来四条公式不变，加一条“操控” = clamp((agility − 0.80) / 0.45, 0, 1)；五条最长的是五辆不同的车
	var perf: CarTune = main.car.performance
	var st5 := [["极速", (perf.top - 250.0) / 135.0], ["加速", (perf.accel - 0.70) / 0.50], ["抓地", (perf.grip - 0.65) / 0.48], ["漂移", (perf.drift - 0.68) / 0.54],
		["操控", clampf((perf.agility - 0.80) / 0.45, 0.0, 1.0)]]
	for i in st5.size():
		var yy := cy0 + 128.0 + i * 17.0
		_txt(f_body, String(st5[i][0]), Vector2(px + 2, yy + 5), 12, Color(PAPER, 0.72))
		var bw := 176.0 if i == 0 else 250.0
		cb.rect(Rect2(px + 40, yy - 3, bw, 7), Color(1, 1, 1, 0.14))
		cb.rect(Rect2(px + 40, yy - 3, bw * clampf(float(st5[i][1]), 0.1 if i < 4 else 0.0, 1.0), 7), accent)
		if i == 0:
			_txt(f_num2, CarTune.speed_text(perf.top), Vector2(rx - 8, yy + 6), 16, PAPER, HORIZONTAL_ALIGNMENT_RIGHT)
	var nc := GameData.cars.size()
	var dw := (290.0 - (nc - 1) * 5.0) / nc
	for i in nc:
		_skew(Rect2(px + i * (dw + 5.0), cy0 + 214, dw, 4), accent if i == Save.car else Color(PAPER, 0.22), 0.34)
	_btn("car:-1", "‹ 上一辆", Rect2(px, cy0 + 224, 82, 42), false, 16)
	_btn("tuning", "车辆调校", Rect2(px + 92, cy0 + 224, 106, 42), true, 18)
	_btn("car:1", "下一辆 ›", Rect2(px + 208, cy0 + 224, 82, 42), false, 16)
	var pw := _section(px, cy0 + 286, "04", "车身漆色", "", 16)
	var pai := clampi(int(Save.paints[Save.car]), 0, GameData.PAINTS.size() - 1)
	_txt(f_body, String(GameData.PAINTS[pai][0]), Vector2(px + pw + 4, cy0 + 286), 14, Color(PAPER, 0.76))
	for i in GameData.PAINTS.size():
		var pc := Vector2(px + 14 + i * 35.0, cy0 + 310)
		cb.circle(pc, 14.5, Color(1, 1, 1, 0.45))
		cb.circle(pc, 13, GameData.PAINTS[i][4])
		if pai == i:
			cb.arc(pc, 17, 0, TAU, 32, PAPER, 2.5, true)
		_b("paint:%d" % i, Rect2(pc.x - 17, pc.y - 20, 34, 40))
	# ---- 底部：选项条（02 比赛模式 / 03 时段天气）+ 地图卡（01 选择赛道）
	var hint_h := 24.0 if hints else 0.0
	var card_h := 112.0 - hint_h * 0.5
	# 地图卡一行排下全部地图（v2.14 起 6 张；同 UE 菜单：这一行的宽度不变、按张数均分，右边留给车库和开始按钮）。
	# 上面的选项条（比赛模式 / 时段天气）宽度照旧按 4 张卡算，不跟着卡变窄；4 张图时和以前一模一样
	var nmap := GameData.MAPS.size()
	var row_w := w - safe_l - safe_r - 330.0
	var cw := minf(178.0, (row_w - 12.0 * (nmap - 1)) / nmap)
	var cy := h - 16.0 - safe_b - hint_h - card_h
	for i in nmap:
		_map_card(i, Rect2(x + i * (cw + 12), cy, cw, card_h))
	var ow := minf(4.0 * 178.0 + 36.0, row_w)
	var oy := cy - 82
	cb.rect(Rect2(x - 12, oy - 32, ow + 30, cy - oy + 32), Color(INK, 0.45))
	var mw := ow * 0.54
	_section(x, oy - 10, "02", "比赛模式", "MODE", 16)
	_icon_seg("mode", GameData.MODES, GameData.MODE_ICON, GameData.MODE_DESC, Save.mode, Rect2(x, oy, mw, 48))
	var wx0 := x + mw + 16
	var wsw := _section(wx0, oy - 10, "03", "时段天气", "TIME & WEATHER" if ow - mw > 330.0 else "", 16)
	var wi := clampi(int(Save.weather[Save.map]), 0, 2)
	_txt_fit(f_body, String(m["wdesc"][wi]), Vector2(x + ow, oy - 10), 12, maxf(40.0, ow - mw - 16 - wsw - 6), Color(PAPER, 0.7), HORIZONTAL_ALIGNMENT_RIGHT)
	_icon_seg("weather", m["weathers"], m["wicon"], [], wi, Rect2(wx0, oy, ow - mw - 16, 48))
	_section(x, cy - 7, "01", "选择赛道", "TRACK", 13)
	# ---- 开始比赛（副标题 地图 · 模式）、自动漂移
	var sr := Rect2(rx - 300, h - 128 - safe_b - hint_h, 278, 72)
	_primary_btn("start", "开始比赛", "%s · %s" % [m["name"], GameData.MODES[Save.mode]], sr)
	var ar2 := Rect2(rx - 300, sr.position.y - 56, 278, 46)
	var ad := _b("auto", ar2)
	_skew(ar2, Color(PAPER, 0.95) if ad else Color(accent, 0.30))
	_skew_line(ar2, accent, 1.4)
	_icon("play", Vector2(ar2.get_center().x - 58, ar2.get_center().y), INK if ad else PAPER, 16.0)
	_txt(f_zh, "自动漂移", ar2.get_center() + Vector2(10, 9), 24, INK if ad else PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_body, "在画面空白处按住鼠标左键拖动，可环视赛车" if Desk.active else "单指拖动画面空白处，可环视赛车", Vector2(x + 2, sy + 52), 11, Color(PAPER, 0.5))
	# 版本号放右下角（B2，同 UE；刷新率挪到设置页）
	if main.upd != null:
		_txt(f_num2, main.upd.version_text(), Vector2(rx - 6, h - 6 - safe_b), 14, Color(PAPER, 0.6), HORIZONTAL_ALIGNMENT_RIGHT)
	if hints:
		_hint_bar(x, h - 8 - safe_b, [["↑|↓|←|→", "左摇杆", "移动"], ["Enter", "A", "确认"], ["Q|E", "LB|RB", "切换赛道"], ["Z|C", "LT|RT", "切换车辆"], ["Esc", "B", "退出"]])
	_draw_update_banner(Rect2(w * 0.5 - 230, 16, 460, 44))
	# 本机自检发现修改：主菜单上也一直显示横幅（放在选项条上面，不挡地图卡）
	lan_banners(oy - 80)

# 地图卡：缩略图、中文名、全长、难度点、按所选模式的最佳成绩 / 最快圈、选中打勾（B1，同 UE PaintCard）
func _map_card(i: int, r: Rect2) -> void:
	var mi: Dictionary = GameData.MAPS[i]
	var sel := i == Save.map
	var dn := _b("map:%d" % i, r)
	_thumb(i, r, Color(1, 1, 1) if sel else Color(0.62, 0.62, 0.62))
	cb.poly(PackedVector2Array([r.position + Vector2(0, r.size.y * 0.32), Vector2(r.end.x, r.position.y + r.size.y * 0.32), r.end, Vector2(r.position.x, r.end.y)]), PackedColorArray([Color(INK, 0), Color(INK, 0), Color(INK, 0.92), Color(INK, 0.92)]))
	_txt_fit(f_zh, String(mi["name"]), Vector2(r.position.x + 9, r.end.y - 27), 20, r.size.x - 18.0, PAPER)
	var km := "%s km" % mi["km"]
	_txt(f_num2, km, Vector2(r.position.x + 9, r.end.y - 8), 14, Color(PAPER, 0.88))
	var dx := r.position.x + 15 + _tw(f_num2, km, 14)
	_diff(Vector2(dx, r.end.y - 8), int(mi["diff"]), mi["accent"])
	var bx0 := dx + 42.0
	var mode := Save.mode
	var best := ""
	if mode == 2:
		var lp := float(Save.best.get(GameData.rec_key(i, GameData.LAP_KEY), 0.0))
		best = Score.fmt_lap(lp) if lp > 0.1 else "暂无"
	else:
		var v := float(Save.best.get(GameData.rec_key(i, str(mode)), 0.0))
		best = Score.fmt_num(int(v)) if v > 0.0 else "暂无"
	if r.end.x - 8.0 - bx0 > _tw(f_num2, best, 14):
		_txt(f_num2 if best != "暂无" else f_body, best, Vector2(r.end.x - 8, r.end.y - 8), 14 if best != "暂无" else 11, Color(PAPER, 0.9), HORIZONTAL_ALIGNMENT_RIGHT)
	cb.rect(r, mi["accent"] if sel else Color(1, 1, 1, 0.35 if dn else 0.16), false, 3.5 if sel else 1.5)
	if sel:
		var cc := Vector2(r.end.x - 16, r.position.y + 16)
		cb.circle(cc, 11, mi["accent"])
		_icon("check", cc, INK, 12.0)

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
			txt = "%s · 下载差异更新" % u.msg if u.offers_delta() else "%s · 下载更新 %.0f MB" % [u.msg, u.size_mb()]
			if u._patch_url() != "":
				txt = u.msg + " · " + u.download_text()
			id = "upd_go"
			hot = true
		Update.S.NEED_FULL:
			txt = u.msg + ("（点此下载安装包）" if OS.get_name() != "iOS" else "（用电脑重新签名安装）")
			id = "upd_full"
		Update.S.DOWNLOADING:
			txt = u.msg if not u.msg.is_empty() else u.download_text()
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
		cb.rect(Rect2(r.position.x + 12, r.end.y - 6, (r.size.x - 24) * u.progress, 3), PAPER)
	var fs := 19
	while fs > 12 and f_zh.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > r.size.x - 28.0:
		fs -= 1
	_txt(f_zh, txt, r.get_center() + Vector2(4, fs * 0.36), fs, INK if (hot or dn) else PAPER, HORIZONTAL_ALIGNMENT_CENTER)

# ------------------------------------------------------------------ 设置（C1 / C2，同 UE ApexSettingsScreen：分页、每项说明、恢复本页默认、改动自动保存；
# 手机 616 高放不下三栏：顶部页签 + 单列，说明放在行里名字下面；按键页只在 Mac）
const SET_TABS := [["画面", "GRAPHICS", "display"], ["操控", "DRIVING", "wheel"], ["声音", "AUDIO", "speaker"], ["按键", "CONTROLS", "keyboard"]]

# 画质说明里的放大方式：Desk.upscaler_name() 是 "MetalFX"（Apple 芯片的空间超分）或 "双线性"
# 画质那一行的说明。v2.15 极致档：手机跟随系统刷新率；能换 Forward+ 的设备说明重启后换 / 已经在用（gfx.gd）
static func _q_desc() -> String:
	if Save.quality >= 3:
		var fp := "Forward+：反射、遮蔽、软阴影" if Gfx.fplus() else ("重启后换 Forward+ 渲染" if Gfx.fplus_ok() else "两级阴影、全天泛光、看得更远")
		return ("极致 · " + fp) if Desk.active else ("极致 · 跟随刷新率 · " + fp)
	return ("均衡起 %s、4 倍抗锯齿；掉帧自动降分辨率" % _upscale_text()) if Desk.active else "流畅最省电；动态分辨率会自动保住帧率"

static func _upscale_text() -> String:
	return "MetalFX 超分" if Desk.upscaler_name() == "MetalFX" else "双线性放大"

func _tabs(id: String, tabs: Array, sel: int, x: float, y: float, tw := 150.0) -> void:
	for i in tabs.size():
		var r := Rect2(x + i * (tw + 10.0), y, tw, 38)
		var dn := _b("%s:%d" % [id, i], r)
		var on := i == sel
		_skew(r, PAPER if on else Color(1, 1, 1, 0.20 if dn else 0.08))
		if on:
			_skew(Rect2(r.position.x, r.position.y, 6, r.size.y), accent)
		var col := INK if on else PAPER
		_icon(String(tabs[i][2]), Vector2(r.position.x + 24, r.get_center().y), col, 16.0)
		_txt(f_zh, String(tabs[i][0]), Vector2(r.position.x + 42, r.get_center().y + 7), 20, col)
		# 英文小标题放得下才画
		if 42.0 + _tw(f_zh, String(tabs[i][0]), 20) + _tw(f_num2, String(tabs[i][1]), 11) + 22.0 <= tw:
			_txt(f_num2, String(tabs[i][1]), Vector2(r.end.x - 10, r.get_center().y + 5), 11, Color(INK, 0.6) if on else Color(accent, 0.9), HORIZONTAL_ALIGNMENT_RIGHT)

func _set_row(x: float, y: float, w: float, title: String, desc: String, hgt := 54.0) -> void:
	_skew(Rect2(x, y, w, hgt - 6.0), Color(PAPER, 0.05))
	_txt(f_zh, title, Vector2(x + 18, y + 24), 21, PAPER)
	_txt_fit(f_body, desc, Vector2(x + 18, y + 42), 12, w * 0.40 - 22.0, Color(PAPER, 0.56))

func _slider(id: String, r: Rect2, val: String) -> void:
	_b("slider:" + id, r)
	var u := clampf(_slider_u(id), 0.0, 1.0)
	var cy := r.get_center().y
	cb.rect(Rect2(r.position.x, cy - 3, r.size.x, 6), Color(1, 1, 1, 0.18))
	cb.rect(Rect2(r.position.x, cy - 3, r.size.x * u, 6), accent)
	cb.circle(Vector2(r.position.x + r.size.x * u, cy), 13, PAPER)
	_txt(f_num2, val, Vector2(r.end.x + 18, cy + 7), 20, PAPER)

func _draw_settings() -> void:
	var w := size.x
	cb.rect(Rect2(Vector2.ZERO, size), Color(INK_DEEP, 0.9))
	var x := maxf(safe_l + 20, w * 0.5 - 540)
	var ww := minf(w - x - safe_r - 20, 1080.0)
	_title(x, 50, "设置", "SETTINGS")
	_txt(f_body, "改动自动保存", Vector2(x + ww, 46), 12, Color(PAPER, 0.5), HORIZONTAL_ALIGNMENT_RIGHT)
	var nt := 4 if Desk.active else 3
	if set_tab >= nt:
		set_tab = 0
	_tabs("set_tab", SET_TABS.slice(0, nt), set_tab, x, 66, minf(150.0, (ww - 30.0) / nt))
	var y := 118.0
	var cx := x + ww * 0.42
	var cw := minf(ww * 0.58 - 90.0, 470.0)
	match set_tab:
		0:
			_set_page_gfx(x, y, ww, cx, cw)
		1:
			_set_page_drive(x, y, ww, cx, cw)
		2:
			_set_page_audio(x, y, ww, cx, cw)
		3:
			_set_page_keys(x, y, ww)
	_draw_settings_foot(x, ww)

# 别的工作路新加的类（合并前这个分支里没有）：按类名动态找，找不到就跳过对应的功能
#   Gfx（gfx-godot，G7 iOS MetalFX 空间超分：metalfx_ok() / 静态变量 metalfx）
#   RaceHud（race-godot，检查点 HUD 和小地图上的门：draw() / minimap_gates()）
static var _gfx_script: Script = null
static var _gfx_looked := false
static var _race_hud_script: Script = null
static var _race_hud_looked := false

static func _global_script(cls: String) -> Script:
	for c in ProjectSettings.get_global_class_list():
		if String(c.get("class", "")) == cls:
			return load(String(c.get("path", ""))) as Script
	return null

static func gfx_cls() -> Script:
	if not _gfx_looked:
		_gfx_looked = true
		_gfx_script = _global_script("Gfx")
	return _gfx_script

static func race_hud() -> Script:
	if not _race_hud_looked:
		_race_hud_looked = true
		_race_hud_script = _global_script("RaceHud")
	return _race_hud_script

static func metalfx_ok() -> bool:
	var g := gfx_cls()
	return g != null and bool(g.call("metalfx_ok"))

static func set_metalfx(on: bool) -> void:
	var g := gfx_cls()
	if g != null:
		g.set("metalfx", on)

func _set_page_gfx(x: float, y: float, ww: float, cx: float, cw: float) -> void:
	_set_row(x, y, ww, "画质", _q_desc())
	_seg("set_q", ["流畅", "均衡", "精致", "极致"], Save.quality, Rect2(cx, y + 7, cw, 36))
	y += 54.0
	_set_row(x, y, ww, "显示帧率", "驾驶时在右上角显示实时帧率和渲染分辨率")
	_seg("set_fps", ["关", "开"], int(Save.show_fps), Rect2(cx, y + 7, cw * 0.6, 36))
	y += 54.0
	_set_row(x, y, ww, "小地图", "车头朝上时地图跟着车转")
	_seg("set_mapdir", ["北朝上", "车头朝上"], int(Save.map_heading), Rect2(cx, y + 7, cw * 0.6, 36))
	y += 54.0
	if metalfx_ok():
		_set_row(x, y, ww, "MetalFX 超分", "低于原生分辨率时用苹果的空间超分放大，画面更清楚")
		_seg("set_mfx", ["关", "开"], int(Save.metalfx), Rect2(cx, y + 7, cw * 0.6, 36))
		y += 54.0
	if Desk.active:
		_set_row(x, y, ww, "全屏", "F11 或 Control + Command + F 随时切换")
		_seg("set_full", ["关", "开"], int(Save.fullscreen), Rect2(cx, y + 7, cw * 0.6, 36))

func _set_page_drive(x: float, y: float, ww: float, cx: float, cw: float) -> void:
	# 漂移辅助：三档各有一段说明（同 UE），写在控件下面
	_set_row(x, y, ww, "漂移辅助", "决定车子多容易甩尾、会不会帮你反打", 84.0)
	_seg("set_assist", GameData.ASSISTS, Save.assist, Rect2(cx, y + 7, cw, 34))
	_wrap(String(GameData.ASSIST_DESC[clampi(Save.assist, 0, 2)]), Vector2(cx, y + 58), cw + 70.0, 11, Color(PAPER, 0.72), 2)
	y += 84.0
	var tdesc := ("手动模式用 %s / %s（手柄 RB / LB）升降挡" % [Keys.name("shift_up"), Keys.name("shift_down")]) if Desk.active else "手动时油门旁有＋ / －换挡键（手柄 RB / LB）"
	_set_row(x, y, ww, "变速箱", tdesc)
	_seg("set_man", ["自动", "手动"], int(Save.manual), Rect2(cx, y + 7, cw * 0.6, 36))
	_txt_fit(f_body, "顶到红线不升挡，车速就上不去" if Save.manual else "专注方向和油门", Vector2(cx + cw * 0.6 + 14, y + 30), 11, cw * 0.4 + 60.0, Color(PAPER, 0.55))
	y += 54.0
	_set_row(x, y, ww, "视野", "数值越大看得越宽，速度感也越强（相对默认）")
	var hf := Chaos.h_fov(62.0, size.x / maxf(size.y, 1.0)) + Save.fov_off
	_slider("fov", Rect2(cx, y + 9, cw - 120.0, 32), "%+d°  水平 %d°" % [int(Save.fov_off), roundi(hf)])
	y += 54.0
	_set_row(x, y, ww, "自动油门", "一直给油，只管方向、刹车和手刹")
	_seg("set_gas", ["关", "开"], int(Save.auto_throttle), Rect2(cx, y + 7, cw * 0.6, 36))
	y += 54.0
	if not Desk.active:
		_set_row(x, y, ww, "转向方式", "滑动：左半屏按住左右拖；重力：倾斜手机")
		_seg("set_steer", ["滑动", "按键", "重力"], Save.steer_mode, Rect2(cx, y + 7, cw, 36))
		y += 54.0
		_set_row(x, y, ww, "转向灵敏度", "滑动和重力转向的灵敏程度")
		_slider("sens", Rect2(cx, y + 9, cw - 80.0, 32), "%.2f" % Save.steer_sens)
		y += 54.0
		_set_row(x, y, ww, "震动", "撞击和漂移时震动")
		_seg("set_hap", ["关", "开"], int(Save.haptics), Rect2(cx, y + 7, cw * 0.6, 36))

func _set_page_audio(x: float, y: float, ww: float, cx: float, cw: float) -> void:
	for v in [["vol_m", "主音量", "整体音量，拉到 0 就是静音"], ["vol_e", "引擎", "发动机、涡轮与排气"], ["vol_t", "轮胎", "胎噪与漂移尖叫，是判断抓地的重要线索"], ["vol_s", "音效", "界面、得分、碰撞与环境"]]:
		_set_row(x, y, ww, String(v[1]), String(v[2]))
		_slider(String(v[0]), Rect2(cx, y + 9, cw - 80.0, 32), "%d" % roundi(_slider_u(String(v[0])) * 100.0))
		y += 54.0

# 按键（只在 Mac，C2）：14 项两列，点一项再按新键；冲突时两个键互换；方向键、Esc / P、回车、Tab 固定，手柄键位固定
func _set_page_keys(x: float, y: float, ww: float) -> void:
	var colw := (ww - 16.0) * 0.5
	for i in Keys.ACTIONS.size():
		var a: Array = Keys.ACTIONS[i]
		var rx0 := x + (i / 7) * (colw + 16.0)
		var ry := y + (i % 7) * 54.0
		_skew(Rect2(rx0, ry, colw, 48), Color(PAPER, 0.05))
		_txt(f_zh, String(a[1]), Vector2(rx0 + 16, ry + 22), 19, PAPER)
		_txt_fit(f_body, "%s · %s" % [String(a[3]), String(a[4])], Vector2(rx0 + 16, ry + 40), 11, colw - 150.0, Color(PAPER, 0.55))
		var kr := Rect2(rx0 + colw - 124, ry + 8, 108, 32)
		var cap := key_capture == String(a[0])
		var dn := _b("set_key:%s" % String(a[0]), kr)
		cb.rect(kr, Color(GOLD, 0.65 + 0.35 * sin(t * 8.0)) if cap else (accent if dn else Color(PAPER, 0.94)))
		_txt_fit(f_body, "按新键…" if cap else Keys.name(String(a[0])), kr.get_center() + Vector2(0, 6), 15, kr.size.x - 12.0, INK, HORIZONTAL_ALIGNMENT_CENTER)
	_txt_fit(f_body, "点一项再按新键（Esc 取消），和别的动作冲突时两个键互换；方向键、Esc / P、回车、Tab 固定，手柄键位固定", Vector2(x, y + 7 * 54.0 + 14), 11, ww, Color(PAPER, 0.5))

func _draw_settings_foot(x: float, ww: float) -> void:
	var h := size.y
	var bw := clampf((ww - 380.0) / 4.0, 108.0, 150.0)
	var y := h - 62 - safe_b
	_ghost_btn("back", "返回", Rect2(x, y, bw, 46), "arrow_l")
	_ghost_btn("set_def", "恢复本页默认", Rect2(x + (bw + 12.0), y, bw, 46), "", 17)
	_ghost_btn("credits", "素材署名", Rect2(x + 2.0 * (bw + 12.0), y, bw, 46), "", 18)
	_ghost_btn("upd_check", "检查更新", Rect2(x + 3.0 * (bw + 12.0), y, bw, 46), "", 18)
	var tx := x + 4.0 * (bw + 12.0) + 8.0
	var maxw := maxf(60.0, x + ww - tx)
	var u: Update = main.upd
	if u != null:
		var vt := u.version_text() + ((" · " + u.msg) if u.msg != "" else "")
		_txt_fit(f_body, vt, Vector2(x + ww, h - 42 - safe_b), 12, maxw, Color(PAPER, 0.6), HORIZONTAL_ALIGNMENT_RIGHT)
	var p: Perf = main.perf
	var up := (" · %s" % _upscale_text()) if Desk.active and p.scale < 0.98 else ""
	_txt_fit(f_body, "屏幕刷新率 %d Hz · 不限制帧率 · 当前渲染分辨率 %d%%%s" % [int(p.target), int(p.scale * 100.0 + 0.5), up], Vector2(x + ww, h - 24 - safe_b), 12, maxw, Color(PAPER, 0.6), HORIZONTAL_ALIGNMENT_RIGHT)

func _big(id: String, label: String, r: Rect2, hot := false) -> void:
	var dn := _b(id, r)
	_skew(r, accent if (hot or dn) else Color(1, 1, 1, 0.14))
	_txt(f_zh, label, r.get_center() + Vector2(4, 10), 27, INK if (hot or dn) else PAPER, HORIZONTAL_ALIGNMENT_CENTER)

# ------------------------------------------------------------------ 暂停（E1，同 UE SApexPauseMenu：继续驾驶 / 复位到赛道 / 重新开始 / 设置 / 操作说明 / 返回主菜单 + 右侧本局卡片；
# “自动漂移”项保留（UE 也加上）；联机时房主是“结束本局，回房间”、别人显示“联机中不能重开”，最后一项是“离开房间”）
func _draw_replay() -> void:
	var r = main.replay
	var left := safe_l + 24.0
	var width := size.x - left - safe_r - 24.0
	var y := size.y - safe_b - 96.0
	var span: float = r.times[r.index(r.count-1)] - r.times[r.head]
	cb.rect(Rect2(0,y-50,size.x,160),Color(INK,0.72))
	_txt(f_zh, "精彩回放    %.1f / %.1f s     %s" % [r.time-r.times[r.head],span,r.event_text()], Vector2(left,y-18),20,PAPER)
	cb.rect(Rect2(left,y,width,4),Color(PAPER,0.35))
	cb.rect(Rect2(left,y,width*(r.time-r.times[r.head])/span,4),accent)
	for i in r.count:
		if r.marks[r.index(i)] != 0:
			cb.circle(Vector2(left+width*(r.times[r.index(i)]-r.times[r.head])/span,y+2),5,GOLD)
	var labels := ["暂停中" if r.speed == 0 else "%.2f×" % r.speed, "下一事件", "左转", "右转", "升降", "远近", "退出回放"]
	var actions := ["speed","next","left","right","height","zoom","exit"]
	var step := width / actions.size()
	for i in actions.size():
		_btn("replay_"+actions[i], labels[i], Rect2(left+i*step,y+23,step-10,50), i == 0, 18)

func _draw_pause() -> void:
	var w := size.x
	var h := size.y
	cb.rect(Rect2(Vector2.ZERO, size), Color(INK_DEEP, 0.70))
	cb.poly(PackedVector2Array([Vector2(0, 0), Vector2(w * 0.62, 0), Vector2(w * 0.62, h), Vector2(0, h)]), PackedColorArray([Color(INK_DEEP, 0.6), Color(INK_DEEP, 0.0), Color(INK_DEEP, 0.0), Color(INK_DEEP, 0.6)]))
	var x0 := maxf(safe_l + 24, w * 0.5 - 600)
	_txt(f_num2, "PAUSED", Vector2(x0 + 2, 46), 18, accent)
	_txt(f_zh, "暂停", Vector2(x0 - 4, 108), 64, PAPER)
	var net: bool = main.net_on()
	var host: bool = net and main.net.is_host()
	var items := [["resume", "继续驾驶", "play"], ["pause_reset", "复位到赛道", "reset"],
		["restart", ("结束本局，回房间" if host else "") if net else "重新开始", "restart"]]
	if not net:
		items.append(["auto", "自动漂移", "mode_free"])
	if main.replay.count >= 2:
		items.append(["replay", "精彩回放", "play"])
	items.append(["settings", "设置", "gear"])
	items.append(["help", "操作说明", "pad"])
	items.append(["menu", "离开房间" if net else "返回主菜单", "home"])
	var step := minf(56.0 if items.size() > 6 else 62.0, (h-safe_b-170)/items.size())
	for i in items.size():
		var e := _ease_out((pause_t - 0.03 * i) / 0.32)
		var r := Rect2(x0 - 24.0 * (1.0 - e), 128 + i * step, 320, step - 8.0)
		var locked: bool = items[i][0] == "pause_reset" and not main._can_manually_reset()
		if locked or String(items[i][1]) == "":
			_skew(r, Color(1, 1, 1, 0.05))
			_icon(String(items[i][2]), Vector2(r.position.x + 30, r.get_center().y), Color(PAPER, 0.4), 20.0)
			_txt(f_zh, "滑索 · 复位已锁定" if locked else "联机中不能重开", Vector2(r.position.x + 58, r.get_center().y + 9), 24, Color(PAPER, 0.4))
			continue
		var dn := _b(String(items[i][0]), r)
		var first := i == 0
		_skew(r, accent if (first or dn) else Color(PAPER, 0.08))
		var col := INK if (first or dn) else PAPER
		_icon(String(items[i][2]), Vector2(r.position.x + 30, r.get_center().y), col, 20.0)
		_txt(f_zh, String(items[i][1]), Vector2(r.position.x + 58, r.get_center().y + 9), 26, col)
	_session_card(Rect2(w - safe_r - 24 - minf(430.0, w * 0.40), 64, minf(430.0, w * 0.40), 0))
	if net:
		_txt(f_body, "联机时比赛不会停：车原地刹住，这时别人能穿过你", Vector2(x0, h - 14 - safe_b), 13, Color(PAPER, 0.7))
	elif Desk.active or Input.get_connected_joypads().size() > 0:
		_hint_bar(x0, h - 12 - safe_b, [["↑|↓", "左摇杆", "选择"], ["Enter", "A", "确认"], ["Esc", "B", "继续驾驶"]])

# 本局卡片：地图插画、印章、地名、模式、本局得分、剩余时间 / 当前圈、最佳单漂 / 最大角度 / 最高倍率 / 最快圈
func _session_card(r0: Rect2) -> void:
	var sc: Score = main.score
	sc.verify()
	var mi: int = Save.map
	var m: Dictionary = GameData.MAPS[mi]
	var cx := r0.position.x
	var cy := r0.position.y
	var cw := r0.size.x
	var art := Rect2(cx, cy, cw, 150)
	_thumb(mi, art)
	cb.poly(PackedVector2Array([Vector2(cx, cy + 50), Vector2(cx + cw, cy + 50), Vector2(cx + cw, cy + 150), Vector2(cx, cy + 150)]), PackedColorArray([Color(INK, 0.0), Color(INK, 0.0), Color(INK, 0.86), Color(INK, 0.86)]))
	_seal(Rect2(cx + 16, cy + 14, 30, 30), String(m["seal"]))
	_txt(f_zh, String(m["name"]), Vector2(cx + 16, cy + 138), 34, PAPER)
	var mode: int = clampi(int(main.cur_mode), 0, 2)
	_txt(f_zh, "自动漂移" if main.car.auto != null else String(GameData.MODES[mode]), Vector2(cx + cw - 16, cy + 134), 19, accent, HORIZONTAL_ALIGNMENT_RIGHT)
	cb.rect(Rect2(cx, cy + 150, cw, 196), Color(INK, 0.86))
	var by := cy + 150.0 + 36.0
	_txt(f_body, "本局得分", Vector2(cx + 18, by - 12), 12, Color(PAPER, 0.55))
	_txt(f_num, Score.fmt_num(sc.total), Vector2(cx + 16, by + 30), 40, PAPER)
	var three: bool = mode == 1 and main.car.auto == null and not main.net_on()
	_txt(f_body, "剩余时间" if three else "当前圈", Vector2(cx + cw - 18, by - 12), 12, Color(PAPER, 0.55), HORIZONTAL_ALIGNMENT_RIGHT)
	_txt(f_num2, Score.fmt_lap(maxf(0.0, 180.0 - sc.time)) if three else Score.fmt_lap(sc.lap_t), Vector2(cx + cw - 18, by + 26), 30, accent, HORIZONTAL_ALIGNMENT_RIGHT)
	cb.rect(Rect2(cx + 18, by + 46, cw - 36, 1), Color(PAPER, 0.14))
	var st := [["最佳单漂", Score.fmt_num(sc.best)], ["最大角度", "%d°" % roundi(sc.peak)], ["最高倍率", "×%.1f" % sc.max_mult], ["最快圈", Score.fmt_lap(sc.best_lap)]]
	var qw := (cw - 36.0) * 0.25
	for i in 4:
		var qx := cx + 18 + qw * i
		_txt(f_body, String(st[i][0]), Vector2(qx, by + 76), 11, Color(PAPER, 0.55))
		_txt_fit(f_num2, String(st[i][1]), Vector2(qx, by + 104), 22, qw - 6.0, PAPER)

# ------------------------------------------------------------------ 结算（E2，同 UE SApexFinish：本局结束 FINISH、地图 · 模式、总分滚动、S/A/B/C 评级和评语、
# 统计格（最佳单漂 / 最大角度 / 最高倍率 /（三圈）总用时 / 最快圈）、新纪录标签、成绩无效原因；再来一次 / 换赛道 / 返回主菜单）
func _grade(r: Dictionary) -> String:
	var mode := int(r.get("mode", 1))
	var mi := clampi(int(r.get("map", Save.map)), 0, GameData.MAPS.size() - 1)
	var race := mode == 2
	var km := maxf(1.0, float(GameData.MAPS[mi]["km"]) * maxi(1, int(r.get("laps", 3)))) if race else 4.5
	var per := float(r.get("total", 0)) / km
	var k := 0.6 if race else 1.0
	if per >= 24000.0 * k:
		return "S"
	if per >= 12000.0 * k:
		return "A"
	if per >= 4800.0 * k:
		return "B"
	return "C"

func _draw_splits(splits: Array, x: float, width: float) -> void:
	var col := (width - 24.0) / 3.0
	var fade := _ease_out((result_t - 0.9) / 0.4)
	for i in mini(splits.size(), 3):
		var lap: Dictionary = splits[i]
		var rect := Rect2(x + i * (col + 12.0), 394.0, col, 72.0)
		var status := "轨迹无效"
		var tint := Color(1, 0.68, 0.53)
		if lap.gap_cs >= 0:
			status = "实测最快" if lap.gap_cs == 0 else "+%.2f 秒" % (lap.gap_cs * 0.01)
			tint = Color(0.62, 0.89, 0.76) if lap.gap_cs == 0 else PAPER
		elif lap.trace == main.lap_ghost.Trace.RESET:
			status = "复位 · 改设置" if lap.changed else "已复位"
		elif lap.changed:
			status = "设置变更"
		_skew(rect, Color(PAPER, 0.06 * fade))
		_txt(f_body, "第 %d 圈 · 方案 %s" % [i + 1, CarTune.SLOTS[lap.slot]], rect.position + Vector2(20, 24), 15, Color(PAPER, 0.78 * fade))
		_txt_fit(f_num, Score.fmt_lap(lap.seconds), rect.position + Vector2(16, 58), 32, col * 0.48, Color(PAPER, fade))
		_txt_fit(f_zh, status, rect.position + Vector2(col - 20, 56), 19, col * 0.52 - 40, Color(tint, fade), HORIZONTAL_ALIGNMENT_RIGHT)

func _draw_result() -> void:
	var w := size.x
	var h := size.y
	cb.rect(Rect2(Vector2.ZERO, size), Color(INK_DEEP, 0.80))
	var r := result
	var mi := clampi(int(r.get("map", Save.map)), 0, GameData.MAPS.size() - 1)
	var mode := clampi(int(r.get("mode", 1)), 0, 2)
	var m: Dictionary = GameData.MAPS[mi]
	var acc: Color = m["accent"]
	var flags := int(r.get("flags", 0))
	var x0 := maxf(safe_l + 24, w * 0.5 - 600)
	# 右侧评级
	var g := _grade(r)
	var gc := GOLD if g == "S" else (acc if g == "A" else (Color(0.62, 0.89, 0.76) if g == "B" else Color(PAPER, 0.9)))
	var gx := w - safe_r - minf(170.0, w * 0.15)
	for i in 6:
		_skew(Rect2(gx - 150 + i * 52, 70, 18, 420), Color(gc, 0.05 + 0.012 * i), 0.34)
	var gt := (result_t - 1.55) / 0.45
	if gt > 0.0:
		var kk := clampf(gt, 0.0, 1.0)
		cb.circle(Vector2(gx, 280), 150, Color(gc, 0.10 * kk))
		var dy := 30.0 * (1.0 - _ease_back(gt))
		var gs := int(minf(260.0, w * 0.2))
		_txt(f_num, g, Vector2(gx, 360 - dy), gs, Color(gc, kk), HORIZONTAL_ALIGNMENT_CENTER)
		_txt(f_zh, "评级", Vector2(gx - 64, 128), 24, Color(PAPER, kk))
		_txt(f_num2, "RANK", Vector2(gx - 10, 128), 18, Color(gc, kk))
		var say: String = GRADE_SAY[0 if g == "S" else (1 if g == "A" else (2 if g == "B" else 3))]
		_txt_fit(f_body, say, Vector2(gx, 400), 15, minf(320.0, (w - gx - safe_r) * 2.0), Color(PAPER, 0.76 * kk), HORIZONTAL_ALIGNMENT_CENTER)
	# 左侧
	_seal(Rect2(x0, 28, 30, 30), String(m["seal"]), acc)
	_txt(f_zh, "%s · %s" % [String(m["name"]), String(GameData.MODES[mode])], Vector2(x0 + 42, 51), 20, PAPER)
	_txt(f_zh, "本局结束", Vector2(x0 - 2, 118), 60, PAPER)
	_txt(f_num2, "FINISH", Vector2(x0 + 8 + _tw(f_zh, "本局结束", 60), 116), 24, acc)
	var why := String(r.get("void", ""))
	if why != "":
		_txt(f_zh, "本次成绩不计入纪录：" + why, Vector2(x0 + 2, 146), 18, Color(1, 0.45, 0.32))
	elif flags & main.REC_SAVE_FAILED:
		_txt(f_zh, "本局成绩保存失败，请检查存储空间", Vector2(x0 + 2, 146), 18, Color(1, 0.45, 0.32))
	_txt(f_body, "总得分", Vector2(x0 + 2, 174), 14, Color(PAPER, 0.75))
	var shown := float(r.get("total", 0)) * _ease_out((result_t - 0.45) / 1.5)
	var ss := Score.fmt_num(int(shown))
	_txt(f_num, ss, Vector2(x0 - 2, 262), 96, PAPER)
	if (flags & 1) != 0 and result_t > 2.0:
		var kb := _ease_back((result_t - 2.0) / 0.4)
		var nb := Rect2(x0 + _tw(f_num, Score.fmt_num(int(r.get("total", 0))), 96) + 22 - 8.0 * (1.0 - kb), 212, 150, 46)
		_skew(nb, GOLD)
		_icon("crown", Vector2(nb.position.x + 30, nb.get_center().y), INK, 22.0)
		_txt(f_zh, "新纪录", Vector2(nb.position.x + 50, nb.get_center().y + 9), 26, INK)
	# 统计格
	var st := [["最佳单漂", Score.fmt_num(int(r.get("best", 0))), (flags & 2) != 0], ["最大角度", "%d°" % roundi(float(r.get("peak", 0.0))), false],
		["最高倍率", "×%.1f" % float(r.get("combo", 1.0)), false]]
	if mode == 2:
		st.append(["总用时", Score.fmt_lap(float(r.get("time", 0.0))), false])
	st.append(["最快圈", Score.fmt_lap(float(r.get("lap", 0.0))), (flags & 4) != 0])
	var avail := gx - 190.0 - x0
	var cw := clampf((avail - (st.size() - 1) * 12.0) / st.size(), 96.0, 172.0)
	for i in st.size():
		var e := _ease_out((result_t - 0.5 - i * 0.08) / 0.4)
		var c := Rect2(x0 + 8 + i * (cw + 12.0), 290 + 12.0 * (1.0 - e), cw, 86)
		var rec := bool(st[i][2])
		_skew(c, Color(PAPER, 0.08 * e))
		_skew(Rect2(c.position.x, c.position.y, 5, c.size.y), Color(GOLD if rec else acc, e))
		_txt(f_body, String(st[i][0]), Vector2(c.position.x + 22, c.position.y + 28), 14, Color(PAPER, 0.76 * e))
		_txt_fit(f_num, String(st[i][1]), Vector2(c.position.x + 18, c.position.y + 68), 34, cw - 30.0, Color(GOLD if rec else PAPER, e))
		if rec and result_t > 2.0:
			var tg := Rect2(c.end.x - 70, c.position.y - 12, 64, 24)
			_skew(tg, GOLD)
			_txt(f_zh, "新纪录", tg.get_center() + Vector2(0, 6), 15, INK, HORIZONTAL_ALIGNMENT_CENTER)
	if mode == 2:
		_draw_splits(r.get("splits", []), x0 + 8, cw * 5 + 48)
	var by := h - 104 - safe_b
	if main.replay.count >= 2:
		_btn("replay", "精彩回放", Rect2(w-safe_r-185, 28, 160, 44), false, 20)
	_primary_btn("restart", "再来一次", "", Rect2(x0 + 6, by, 250, 64), 32)
	_ghost_btn("res_map", "换赛道", Rect2(x0 + 280, by + 8, 170, 50), "map")
	_ghost_btn("menu", "返回主菜单", Rect2(x0 + 470, by + 8, 200, 50), "home")
	if Desk.active or Input.get_connected_joypads().size() > 0:
		_hint_bar(x0, h - 12 - safe_b, [["←|→", "左摇杆", "选择"], ["Enter", "A", "确认"], ["Esc", "B", "返回主菜单"]])

func _draw_credits() -> void:
	cb.rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.02, 0.03, 0.95))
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

# ------------------------------------------------------------------ 操作说明（C3，同 UE ControlsPage 的内容：键盘图（标签跟改键走）、手柄图、“三步学会漂移”；
# 手机画触屏布局（ui_parity 第 3 节），接了手柄再加手柄图；另加“比赛规则”页：检查点、越野（规格14 §1.4、§1.8）、计分、模式、道具）
const HELP_TABS := [["操作", "CONTROLS", "pad"], ["三步学会漂移", "HOW TO DRIFT", "mode_free"], ["比赛规则", "RULES", "mode_circuit"]]

func _draw_help() -> void:
	var w := size.x
	var h := size.y
	cb.rect(Rect2(Vector2.ZERO, size), Color(INK_DEEP, 0.92))
	var x := maxf(safe_l + 20, w * 0.5 - 560)
	var ww := minf(w - x - safe_r - 20, 1120.0)
	_title(x, 50, "操作说明", "CONTROLS")
	help_tab = clampi(help_tab, 0, 2)
	_tabs("help_tab", HELP_TABS, help_tab, x, 66, minf(200.0, (ww - 20.0) / 3.0))
	var area := Rect2(x, 120, ww, h - 120 - 78 - safe_b)
	match help_tab:
		0:
			_help_controls(area)
		1:
			_help_drift(area)
		2:
			_help_rules(area)
	_ghost_btn("back", "返回", Rect2(x, h - 62 - safe_b, 160, 46), "arrow_l")

func _help_controls(a: Rect2) -> void:
	var pad := Input.get_connected_joypads().size() > 0
	if Desk.active:
		var kw := minf(a.size.x * 0.60, 600.0)
		_section(a.position.x, a.position.y + 6, "", "键盘", "KEYBOARD", 18)
		_draw_keyboard(Rect2(a.position.x, a.position.y + 22, kw, a.size.y - 22))
		var gx := a.position.x + kw + 24.0
		cb.rect(Rect2(gx - 12, a.position.y, 1, a.size.y), Color(PAPER, 0.12))
		_section(gx, a.position.y + 6, "", "手柄", "GAMEPAD", 18)
		_draw_gamepad(Rect2(gx, a.position.y + 22, a.end.x - gx, a.size.y - 22))
		return
	var tw := a.size.x * (0.60 if pad else 1.0)
	_section(a.position.x, a.position.y + 6, "", "触屏", "TOUCH", 18)
	_draw_touch_map(Rect2(a.position.x, a.position.y + 22, tw, a.size.y - 22))
	if pad:
		var gx2 := a.position.x + tw + 24.0
		cb.rect(Rect2(gx2 - 12, a.position.y, 1, a.size.y), Color(PAPER, 0.12))
		_section(gx2, a.position.y + 6, "", "手柄", "GAMEPAD", 18)
		_draw_gamepad(Rect2(gx2, a.position.y + 22, a.end.x - gx2, a.size.y - 22))

# 键盘图：标签跟改键走（Esc / P 固定暂停），驾驶键高亮；绑在图上没画出的键写在下面
func _draw_keyboard(r: Rect2) -> void:
	var rows := [[0.0, [KEY_ESCAPE]], [0.0, [KEY_Q, KEY_W, KEY_E, KEY_R, KEY_T, KEY_Y, KEY_U, KEY_I, KEY_O, KEY_P]],
		[0.35, [KEY_A, KEY_S, KEY_D, KEY_F, KEY_G, KEY_H, KEY_J, KEY_K, KEY_L]], [0.8, [KEY_Z, KEY_X, KEY_C, KEY_V, KEY_B, KEY_N, KEY_M]]]
	var u := clampf((r.size.x - 3.0 * 10.0 - 30.0) / 13.0 - 4.0, 24.0, 40.0)
	var g := 4.0
	var drawn := {}
	for ri in rows.size():
		var cx: float = r.position.x + float(rows[ri][0]) * u
		for code in rows[ri][1]:
			drawn[int(code)] = true
			_key_cap(Rect2(cx, r.position.y + ri * (u + g), u, u), int(code))
			cx += u + g
	# 空格
	drawn[KEY_SPACE] = true
	_key_cap(Rect2(r.position.x + 2.0 * (u + g) + 8.0, r.position.y + 4.0 * (u + g), 4.0 * u + 3.0 * g, u), KEY_SPACE)
	# 方向键
	var ax := r.position.x + 10.0 * (u + g) + 14.0
	var ay := r.position.y + 2.0 * (u + g)
	for k in [[1, 0, "油门", Vector2(0, -1)], [0, 1, "左转", Vector2(-1, 0)], [1, 1, "刹车", Vector2(0, 1)], [2, 1, "右转", Vector2(1, 0)]]:
		var kr := Rect2(ax + int(k[0]) * (u + g), ay + int(k[1]) * (u + g), u, u)
		cb.rect(kr, accent)
		var dv: Vector2 = k[3]
		var cc := Vector2(kr.get_center().x, kr.position.y + u * 0.36)
		cb.cpoly(PackedVector2Array([cc + dv * 7.0, cc - dv * 3.0 + Vector2(-dv.y, dv.x) * 6.0, cc - dv * 3.0 - Vector2(-dv.y, dv.x) * 6.0]), INK)
		_txt(f_body, String(k[2]), Vector2(kr.get_center().x, kr.end.y - 4), 10, Color(INK, 0.8), HORIZONTAL_ALIGNMENT_CENTER)
	var ks := PackedStringArray([Keys.name("throttle"), Keys.name("left"), Keys.name("brake"), Keys.name("right")])
	var short := ks[0].length() == 1 and ks[1].length() == 1 and ks[2].length() == 1 and ks[3].length() == 1
	_txt_fit(f_body, "方向键与 %s 等效" % ("".join(ks) if short else " / ".join(ks)), Vector2(ax + 1.5 * u + g, ay + 2.0 * (u + g) + 16), 11, 3.0 * u + 30.0, Color(PAPER, 0.55), HORIZONTAL_ALIGNMENT_CENTER)
	var extra := PackedStringArray()
	for act in Keys.ACTIONS:
		var code := Keys.key(String(act[0]))
		if not drawn.has(code):
			extra.append("%s %s" % [Keys.key_name(code), String(act[2])])
	var ey := r.position.y + 5.0 * (u + g) + 16.0
	if not extra.is_empty():
		_txt_fit(f_body, "其他：" + "  ·  ".join(extra), Vector2(r.position.x, ey), 13, r.size.x, Color(PAPER, 0.76))
		ey += 22.0
	_txt_fit(f_body, "F11 或 Control + Command + F 全屏 · 回车开始 / 继续 · 按键可在“设置 → 按键”里改", Vector2(r.position.x, ey), 12, r.size.x, Color(PAPER, 0.55))

func _key_cap(r: Rect2, code: int) -> void:
	var act := Keys.find(code)
	var lab := ""
	if code == KEY_ESCAPE or code == KEY_P:
		lab = "暂停"
	elif act != "":
		lab = String(Keys.info(act)[2])
		if act == "hand" and code == KEY_SPACE:
			lab = "手刹（起漂）"
	var drive := act in ["throttle", "brake", "left", "right", "hand"]
	cb.rect(Rect2(r.position + Vector2(0, 3), r.size), Color(INK_DEEP, 0.65))
	cb.rect(r, accent if drive else (Color(PAPER, 0.92) if lab != "" else Color(PAPER, 0.10)))
	var col := INK if (drive or lab != "") else Color(PAPER, 0.5)
	_txt_fit(f_body, "空格 Space" if code == KEY_SPACE else Keys.key_name(code), Vector2(r.position.x + 5, r.position.y + 14), 11, r.size.x - 8.0, col)
	if lab != "":
		_txt_fit(f_body, lab, Vector2(r.get_center().x, r.end.y - 5), 10, r.size.x - 4.0, Color(INK, 0.85), HORIZONTAL_ALIGNMENT_CENTER)

# 手柄图（键位固定，D2）：手柄外形 + 两侧标注
func _draw_gamepad(r: Rect2) -> void:
	var c := Vector2(r.get_center().x, r.position.y + minf(r.size.y * 0.36, 110.0))
	var s := clampf(r.size.x / 520.0, 0.45, 0.8)
	var body := Color(0.17, 0.17, 0.19)
	cb.circle(c + Vector2(-120, 30) * s, 62 * s, body)
	cb.circle(c + Vector2(120, 30) * s, 62 * s, body)
	cb.rect(Rect2(c + Vector2(-120, -32) * s, Vector2(240, 100) * s), body)
	cb.rect(Rect2(c + Vector2(-160, -62) * s, Vector2(70, 18) * s), accent)
	cb.rect(Rect2(c + Vector2(90, -62) * s, Vector2(70, 18) * s), accent)
	_txt(f_body, "LT", c + Vector2(-125, -48) * s, 11, INK, HORIZONTAL_ALIGNMENT_CENTER)
	_txt(f_body, "RT", c + Vector2(125, -48) * s, 11, INK, HORIZONTAL_ALIGNMENT_CENTER)
	cb.circle(c + Vector2(-112, -4) * s, 24 * s, INK_DEEP)
	cb.arc(c + Vector2(-112, -4) * s, 20 * s, 0, TAU, 24, accent, 2.5, true)
	cb.rect(Rect2(c + Vector2(-72, 30) * s, Vector2(12, 34) * s), INK_DEEP)
	cb.rect(Rect2(c + Vector2(-83, 41) * s, Vector2(34, 12) * s), INK_DEEP)
	cb.circle(c + Vector2(55, 46) * s, 20 * s, INK_DEEP)
	for b in [[118, 10, "A", true], [148, -16, "B", false], [88, -16, "X", true], [118, -42, "Y", true]]:
		var bc := c + Vector2(float(b[0]), float(b[1])) * s
		cb.circle(bc, 12 * s, accent if bool(b[3]) else INK_DEEP)
		_txt(f_body, String(b[2]), bc + Vector2(0, 5), 11, INK if bool(b[3]) else Color(PAPER, 0.6), HORIZONTAL_ALIGNMENT_CENTER)
	var left := ["LT 刹车 / 倒车", "LB 降挡", "左摇杆 转向", "十字键 ↑ 车灯", "十字键 ↓ 自动漂移", "十字键 → 运镜", "View 复位到赛道"]
	var right := ["RT 油门", "RB 升挡", "A / X 手刹", "Y 切换视角", "B 道具", "右摇杆按下 后视", "Menu 暂停"]
	var ly := c.y + 110.0 * s
	for i in left.size():
		_txt_fit(f_body, left[i], Vector2(r.position.x + 4, ly + i * 20.0), 13, r.size.x * 0.5 - 8.0, PAPER)
		_txt_fit(f_body, right[i], Vector2(r.get_center().x + 6, ly + i * 20.0), 13, r.size.x * 0.5 - 8.0, PAPER)

# 触屏布局（手机）：把真的按钮位置缩小画进一块屏幕，两边标注
func _draw_touch_map(r: Rect2) -> void:
	var sw := size.x
	var sh := size.y
	var k := minf((r.size.x - 340.0) / sw, (r.size.y - 30.0) / sh)
	k = maxf(k, 0.2)
	var o := Vector2(r.position.x + 170.0, r.position.y + 6.0)
	var scr := Rect2(o, Vector2(sw, sh) * k)
	cb.rect(scr, Color(0.11, 0.12, 0.15))
	cb.rect(scr, Color(PAPER, 0.4), false, 1.5)
	cb.rect(Rect2(o, Vector2(sw * 0.47, sh) * k), Color(accent, 0.10))
	var rc := _rects()
	var pt := {}
	for key in rc:
		pt[key] = o + (rc[key][0] as Vector2) * k
	for key in ["gas", "brake", "hand", "item"]:
		cb.circle(pt[key], float(rc[key][1]) * k, Color(PAPER, 0.25))
		cb.arc(pt[key], float(rc[key][1]) * k, 0, TAU, 24, Color(PAPER, 0.8), 1.5, true)
	if Save.manual:
		for key in ["up", "dn"]:
			cb.arc(pt[key], float(rc[key][1]) * k, 0, TAU, 16, Color(GOLD, 0.9), 1.5, true)
	for i in 3:
		cb.rect(Rect2(o + Vector2(safe_l + i * 68, 14) * k, Vector2(54, 46) * k), Color(PAPER, 0.3))
	var steer := o + Vector2(safe_l + 150, sh - 104) * k
	cb.circle(steer, 34 * k, Color(accent, 0.5))
	var lx := scr.position.x - 8.0
	var rx2 := scr.end.x + 8.0
	_lead(o + Vector2(safe_l + 90, 37) * k, Vector2(lx, scr.position.y + 10), "暂停 · 复位 · 视角", false)
	_lead(o + Vector2(safe_l + 90, 37) * k + Vector2(0, 4), Vector2(lx, scr.position.y + 30), "（视角键长按 = 向后看）", false)
	_lead(steer, Vector2(lx, steer.y - 12), "左半屏：转向", false)
	_lead(steer + Vector2(0, 6), Vector2(lx, steer.y + 8), "（滑动 / 按键 / 重力，设置里改）", false)
	var pi_: Vector2 = pt["item"]
	var ph: Vector2 = pt["hand"]
	var pg: Vector2 = pt["gas"]
	var pb: Vector2 = pt["brake"]
	_lead(pi_, Vector2(rx2, pi_.y), "道具 / 跳（联机）", true)
	_lead(ph, Vector2(rx2, ph.y - 6), "手刹：点一下起漂", true)
	_lead(pg, Vector2(rx2, pg.y + 10), "油门（自动油门时写“自动”）", true)
	_lead(pb, Vector2(rx2, scr.end.y - 4), "刹车（停住后再按是倒车）", true)
	if Save.manual:
		_lead(pt["up"], Vector2(rx2, scr.position.y + 16), "＋ 升挡 / － 降挡（手动挡）", true)
	var ny := scr.end.y + 22.0
	_txt_fit(f_body, "游乐场：复位键原地扶正，1.2 秒内连按两次回起点并复原所有道具 · 接蓝牙手柄 / 键盘也能玩（键位同电脑版）", Vector2(r.position.x, minf(ny, r.end.y)), 12, r.size.x, Color(PAPER, 0.6))

func _lead(from: Vector2, to: Vector2, text: String, right_side: bool) -> void:
	cb.line(from, to, Color(PAPER, 0.42), 1.2, true)
	cb.circle(from, 3, accent)
	_txt(f_body, text, to + Vector2(6 if right_side else -6, 4), 12, PAPER, HORIZONTAL_ALIGNMENT_LEFT if right_side else HORIZONTAL_ALIGNMENT_RIGHT)

# 三步学会漂移（同 UE DriftStep：小动画 + 编号 + 标题 + 说明）
func _help_drift(a: Rect2) -> void:
	var gap := 16.0
	var cw := (a.size.x - gap * 2.0) / 3.0
	var hand := ("短按%s（手柄 A）约半秒，后轮锁死，车尾就会甩出去。别一直按住。" % Keys.name("hand")) if Desk.active else "点一下手刹钮约半秒，后轮锁死，车尾就会甩出去。别一直按住。"
	var titles := ["入弯前先打方向", "点一下手刹", "油门稳住，方向控角"]
	var bodies := ["车速 70 以上，提前收一点油门，把方向打向弯心，让车头先指进去。", hand,
		"踩住油门、方向继续打向弯心就能一直漂；松方向或反打马上回正。连漂：反方向打，再点一下手刹。"]
	for i in 3:
		var r := Rect2(a.position.x + i * (cw + gap), a.position.y, cw, minf(a.size.y - 46.0, 300.0))
		cb.rect(r, Color(PAPER, 0.06))
		var pic := Rect2(r.position.x + 12, r.position.y + 12, r.size.x - 24, 118)
		cb.rect(pic, Color(0.106, 0.11, 0.13))
		_drift_pic(pic, i)
		_txt(f_num, str(i + 1), Vector2(r.position.x + 14, pic.end.y + 40), 40, accent)
		_txt_fit(f_zh, titles[i], Vector2(r.position.x + 44, pic.end.y + 36), 22, r.size.x - 56.0, PAPER)
		_wrap(bodies[i], Vector2(r.position.x + 14, pic.end.y + 66), r.size.x - 28.0, 13, Color(PAPER, 0.76), 5)
	var ny := a.position.y + minf(a.size.y - 46.0, 300.0) + 22.0
	_wrap("漂移加速：漂得越久，出弯加速越猛（Lv1–3）；撞墙会大幅掉速并失速一会儿，贴墙直冲反而慢。拟真手感：平时打方向、给油不会滑出去；拉手刹甩起来以后要自己反打收车，收油反打再给油能甩到另一边，甩过 90 度会一直倒着滑，也能做 360。",
		Vector2(a.position.x, ny), a.size.x, 12, Color(PAPER, 0.6), 3)

# 小插画：弯道从左下进右上出，车的姿态和提示按步骤画（动画按真实时间）
func _drift_pic(p: Rect2, stp: int) -> void:
	var tm := Time.get_ticks_msec() * 0.001
	var piv := Vector2(p.end.x - 30, p.end.y - 8)
	var rm := minf(p.size.y - 20.0, p.size.x * 0.55)
	cb.arc(piv, rm, PI * 0.98, PI * 1.56, 24, Color(0.23, 0.23, 0.26), 46.0)
	cb.arc(piv, rm - 23.0, PI * 0.98, PI * 1.56, 24, accent, 2.0, true)
	cb.arc(piv, rm + 23.0, PI * 0.98, PI * 1.56, 24, Color(PAPER, 0.8), 2.0, true)
	var pulse := 0.5 + 0.5 * sin(tm * 4.0)
	var angs := [PI * 1.10, PI * 1.22, PI * 1.34]
	var yaw_add := [0.06, 0.50, 0.72]
	var ang: float = angs[stp]
	var pos := piv + Vector2(cos(ang), sin(ang)) * (rm + 4.0)
	var heading := ang - PI * 0.5 + float(yaw_add[stp])
	if stp >= 1:
		cb.arc(piv, rm + 12.0, PI * 1.02, ang - 0.12, 12, Color(INK_DEEP, 0.85), 3.0)
		cb.arc(piv, rm - 4.0, PI * 1.02, ang - 0.10, 12, Color(INK_DEEP, 0.85), 3.0)
	if stp == 2:
		for i in 5:
			var ft := fmod(tm * 0.7 + i * 0.2, 1.0)
			var sa := ang - 0.24 - ft * 0.34
			cb.circle(piv + Vector2(cos(sa), sin(sa)) * (rm + 14.0 + ft * 12.0), 4.0 + ft * 9.0, Color(PAPER, 0.22 * (1.0 - ft)))
	var fw := Vector2(cos(heading), sin(heading))
	var sd := Vector2(-fw.y, fw.x)
	cb.cpoly(PackedVector2Array([pos + fw * 12 + sd * 6, pos + fw * 12 - sd * 6, pos - fw * 12 - sd * 6, pos - fw * 12 + sd * 6]), PAPER)
	cb.cpoly(PackedVector2Array([pos + fw * 12 + sd * 6, pos + fw * 12 - sd * 6, pos + fw * 6 - sd * 6, pos + fw * 6 + sd * 6]), accent)
	var tag := ""
	if stp == 0:
		cb.arc(pos + Vector2(26, -8), 18, -PI * 0.95, -PI * 0.25, 12, Color(accent, 0.6 + 0.4 * pulse), 3.0, true)
	elif stp == 1:
		tag = Keys.name("hand") if Desk.active else "手刹"
	else:
		tag = ("油门 " + Keys.name("throttle")) if Desk.active else "油门"
	if tag != "":
		var tr := Rect2(p.position.x + 10, p.position.y + 10, maxf(64.0, _tw(f_body, tag, 13) + 16.0), 24)
		cb.rect(tr, Color(accent, 0.55 + 0.45 * pulse) if stp == 1 else Color(PAPER, 0.92))
		_txt(f_body, tag, tr.get_center() + Vector2(0, 5), 13, INK, HORIZONTAL_ALIGNMENT_CENTER)

# 比赛规则：检查点（规格14 §1.2–§1.4、§1.6、§1.13）、越野（§1.7、§1.8）、漂移计分（§3：衔接 2.4 秒、贴弯 ×1.65…）、模式、道具和随机效果
func _help_rules(a: Rect2) -> void:
	var blocks := [
		["检查点（竞速）", "竞速只有一道终点门（起点拱门处），路线完全自由，抄近路也算。每一圈要先开到“折返点”——赛道上离终点最远的那一段（不画门，小地图上有标记，屏幕边上有箭头和距离），再冲过终点门才算一圈（每圈至少 15 秒）；还没到折返点就过终点线，这圈不算。复位（复位键、暂停菜单“复位到赛道”、翻车、出界、落水）放回离车最近的赛道上，进度不变；开到别的路段时放回离开路面的地方。"],
		["越野", "离开路面就是越野（草地、雪地、沙地、冰面都算）：越野的车轮抓地降到约七成，阻力加大，平地极速只有路面的七成左右。至少两个车轮在路上才累计漂移分；四个车轮都越野超过 1 秒，正在攒的这串漂移照常入账。漂移区、贴弯加成只在路上（离中线 12 米内）。悬崖、水边留着的护栏照样能撞。出了比赛区域有 5 秒倒计时，掉进深水或掉出地图立即复位。"],
		["漂移计分", "角度越大、车速越快得分越高，连着漂倍率最高到 ×5；两段漂移间隔 2.4 秒以内连击不断。漂移区得分 ×1.25，贴着弯心的贴弯点 ×1.65；漂移中擦墙 +500 × 倍率，重撞会断掉这串连击；逆行不计分。"],
		["模式", "自由漂移不限时；三分钟挑战 180 秒冲最高分；三圈竞速跑满三圈，比圈速和得分（最快圈存纪录）。自动漂移每个弯都漂、带 360°，按任意驾驶键接管（这一局不计成绩），跑完一圈回到起点。"],
		["联机道具和随机效果", "联机竞速开过道具箱拿到道具，点“道具”键用（键盘 %s、手柄 B）：45 种，导弹、无敌星、瞬移、路障墙……房主还可以开随机效果，每 30 秒一个。" % Keys.name("item")],
	]
	var colw := (a.size.x - 24.0) * 0.5
	var y := [a.position.y, a.position.y]
	for i in blocks.size():
		var col := 0 if y[0] <= y[1] else 1
		var bx := a.position.x + col * (colw + 24.0)
		var by: float = y[col]
		_skew(Rect2(bx, by, 5, 22), accent, 0.3)
		_txt(f_zh, String(blocks[i][0]), Vector2(bx + 14, by + 18), 20, PAPER)
		var hh := _wrap(String(blocks[i][1]), Vector2(bx + 2, by + 42), colw - 4.0, 12, Color(PAPER, 0.78), 7)
		y[col] = by + 30.0 + hh + 16.0

# ------------------------------------------------------------------ 局域网联机界面（和 Windows / Mac 版同一套流程）
var lan_modal := ""             # "" create msg text
var rule_page := -1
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
	cb.cpoly(PackedVector2Array([c + Vector2(0, -hh), c + Vector2(hh * 1.1, hh * 0.8), c + Vector2(-hh * 1.1, hh * 0.8)]), Color(1.0, 0.78, 0.15))
	cb.rect(Rect2(c.x - sz * 0.06, c.y - hh * 0.45, sz * 0.12, hh * 0.75), INK)
	cb.rect(Rect2(c.x - sz * 0.06, c.y + hh * 0.42, sz * 0.12, sz * 0.12), INK)

# 联机界面的横幅：本机自检发现修改（底部一直显示）、最近的踢人通知（顶部 6 秒，同 UE notice）。y0 ≥ 0：自检横幅的位置（主菜单上往上放）
func lan_banners(y0 := -1.0) -> void:
	var y := y0 if y0 >= 0.0 else size.y - 46 - safe_b
	if Guard.tampered != "":
		var r := Rect2(safe_l, y, size.x - safe_l - safe_r, 36)
		cb.rect(r, Color(0.55, 0.06, 0.05, 0.92))
		var tw0 := f_zh.get_string_size(Guard.TAMPER_TEXT, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
		lan_warn_mark(r.get_center() + Vector2(-tw0 * 0.5 - 18, 0), 20)
		_txt(f_zh, Guard.TAMPER_TEXT, r.get_center() + Vector2(0, 7), 20, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	if lan_notice != "" and t - lan_notice_t < 6.0:
		var a := clampf((6.0 - (t - lan_notice_t)) / 0.5, 0.0, 1.0)
		var tw := f_zh.get_string_size(lan_notice, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
		var r2 := Rect2(size.x * 0.5 - tw * 0.5 - 40, 8, tw + 72, 38)
		_skew(r2, Color(INK_DEEP, 0.9 * a))
		lan_warn_mark(Vector2(r2.position.x + 22, r2.get_center().y), 18)
		_txt(f_zh, lan_notice, r2.get_center() + Vector2(10, 7), 20, Color(PAPER, a), HORIZONTAL_ALIGNMENT_CENTER)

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
	var index := GameData.car_index(id)
	return String(GameData.cars[index].name) if index >= 0 else id

static func _ms(v: int) -> String:
	if v < 0:
		return "—"
	var cs := v / 10
	return "%d:%02d.%02d" % [cs / 6000, (cs / 100) % 60, cs % 100]

func _btn(id: String, label: String, r: Rect2, hot := false, sz := 22) -> void:
	var dn := _b(id, r)
	_skew(r, accent if (hot or dn) else Color(1, 1, 1, 0.14))
	_txt(f_zh, label, r.get_center() + Vector2(4, sz * 0.36), sz, INK if (hot or dn) else PAPER, HORIZONTAL_ALIGNMENT_CENTER)

const RULES_PER_PAGE := 12

func _draw_room_rules(x: float, width: float) -> void:
	var net: Net = main.net
	var r := net.rules()
	var pages := 1 + ceili(float(ItemTable.IDS.size() - 1) / RULES_PER_PAGE)
	var title := "房间规则" if rule_page == 0 else "道具权重"
	_btn("lan_rules:%d" % wrapi(rule_page - 1, 0, pages), "‹", Rect2(x, 104, 46, 38), false, 24)
	_btn("lan_rules:%d" % wrapi(rule_page + 1, 0, pages), "›", Rect2(x + width - 46, 104, 46, 38), false, 24)
	_btn("lan_rules:-1", "车手列表", Rect2(x + 55, 104, 100, 38), false, 16)
	_txt(f_zh, "%s   %d / %d" % [title, rule_page + 1, pages], Vector2(x + width * 0.5 + 44, 130), 18, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var labels := []
	var offset := 0
	if rule_page == 0:
		var model := "不限" if r.car == "" else ("随机" if r.car == "random" else _car_name(r.car))
		labels = ["竞速   %d 圈" % int(net.room.get("laps", 3)), "箱子刷新   %s×" % str(Net.Rules.REFRESH[r.refresh]),
			("整蛊赛   %d 秒" if r.prank else "随机效果   %d 秒") % r.every, "车辆碰撞   " + ("开" if r.solid else "关"),
			"重力   " + ["月球", "低", "正常", "超重力"][r.gravity], "车型   " + model,
			"出界时限   %d 秒" % r.limit, "天气   " + ["固定", "随机", "动态"][r.sky]]
		if net.is_host():
			labels.append_array(["预设 · 正常竞速", "预设 · 道具大战", "预设 · 混乱模式", "预设 · 整蛊赛"])
	else:
		var first := (rule_page - 1) * RULES_PER_PAGE
		offset = 11 + first
		for k in range(first, mini(first + RULES_PER_PAGE, ItemTable.IDS.size() - 1)):
			var id: String = ItemTable.IDS[k]
			labels.append("%s   %s×" % [ItemTable.NAMES[id], str(r.weights.get(id, 1.0))])
	var half := (width + 12.0) * 0.5
	for i in labels.size():
		var cell := Rect2(x + i % 2 * half, 155 + floori(i / 2.0) * 63, half - 12, 51)
		if rule_page == 0 and i >= 8:
			_btn("rule_more:%d" % (Net.Rules.PRANK_PRESET if i == 11 else i), labels[i], cell, false, 17)
			continue
		cb.rect(cell, Color(1, 1, 1, 0.06))
		if net.is_host():
			_btn("rule_less:%d" % (offset + i), "‹", Rect2(cell.position, Vector2(40, 51)), false, 25)
			_btn("rule_more:%d" % (offset + i), "›", Rect2(cell.end.x - 40, cell.position.y, 40, 51), false, 25)
		_txt_fit(f_zh, labels[i], Vector2(cell.position.x + 47, cell.position.y + 31), 16, cell.size.x - 94, PAPER)

func _draw_lan() -> void:
	var net: Net = main.net
	var w := size.x
	var h := size.y
	cb.rect(Rect2(Vector2.ZERO, size), Color(INK, 0.82))
	var x := safe_l + 6
	var room_view := net.active() and net.phase() == "lobby"
	if not room_view:
		rule_page = -1
	# 联网房间（经服务器中转）：在会话里看会话走的是哪条路，否则看选的是哪个页签
	var online: bool = net.via_relay if (room_view or net.joining()) else lan_tab == 1
	if room_view:
		_title(x, 58, String(net.room.get("name", "")), "ROOM")
	else:
		# 标题同 UE（局域网联机 LAN PLAY / 联网房间 ONLINE），切换用页签（规格14 §3：两端都用页签）
		_title(x, 58, "联网房间" if online else "局域网联机", "ONLINE" if online else "LAN PLAY")
		var tx0 := x + 60 + _tw(f_zh, "联网房间" if online else "局域网联机", 38) + _tw(f_num2, "ONLINE" if online else "LAN PLAY", 15)
		_seg("lan_tab", ["局域网", "联网房间"], lan_tab, Rect2(tx0, 22, 260, 42))
	var sub := ""
	if room_view and online:
		sub = "你是房主 · 把右上角的房间号告诉朋友，在“联网房间”里输入就能加入" if net.is_host() else ("已加入联网房间 · 延迟 %dms · 等房主开始" % int(net.rtt_ms))
	elif room_view:
		sub = ("你是房主 · 别人找不到房间时，让对方输入：%s" % lan_addr) if net.is_host() else ("已加入 · 延迟 %dms · 等房主开始" % int(net.rtt_ms))
	elif online:
		sub = "不在同一个网络也能一起玩（经服务器）· " + net.relay_status_text()
	else:
		sub = "同一个 Wi-Fi / 路由器下的房间会自动出现，电脑、Mac、iPhone 可以同房间"
	_txt(f_body, sub, Vector2(x + 22, 86), 14, Color(PAPER, 0.75))
	var lw := w - safe_l - safe_r - 330.0
	var rx := w - safe_r - 300.0
	if room_view:
		if rule_page >= 0:
			_draw_room_rules(x, lw)
		else:
			_btn("lan_rules:0", "高级规则", Rect2(x, 104, lw, 38), false, 18)
			_draw_lan_players(Rect2(x, 148, lw, 0), false)
		_draw_lan_room_side(rx)
		if online:
			_draw_room_code(Rect2(rx, 12, 288, 84))
	elif online:
		_draw_relay_rooms(Rect2(x, 104, lw, 0))
		_primary_btn("lan_create", "创建房间", "当房主：选地图和模式", Rect2(rx, 104, 288, 62), 28)
		_btn("lan_code", "输入房间号", Rect2(rx, 176, 288, 46))
		_btn("lan_name", "车手名：%s" % Save.net_name, Rect2(rx, 232, 288, 46), false, 20)
		_btn("lan_back", "返回主菜单", Rect2(rx, 288, 288, 46))
		_lan_car_row(rx, 344)
		var conn_ok := net.relay != null and net.relay.is_ready()
		_txt(f_body, net.relay_status_text(), Vector2(rx + 4, 416), 14, Color(0.5, 0.95, 0.6, 0.9) if conn_ok else Color(1, 0.75, 0.4, 0.9))
		_txt(f_body, "私密房间不在列表里，输入房间号加入", Vector2(rx + 4, 440), 13, Color(PAPER, 0.55))
	else:
		_draw_lan_rooms(Rect2(x, 104, lw, 0))
		_primary_btn("lan_create", "创建房间", "当房主：选地图和模式", Rect2(rx, 104, 288, 62), 28)
		_btn("lan_ip", "输入 IP 加入", Rect2(rx, 176, 288, 46))
		_btn("lan_name", "车手名：%s" % Save.net_name, Rect2(rx, 232, 288, 46), false, 20)
		_btn("lan_back", "返回主菜单", Rect2(rx, 288, 288, 46))
		_lan_car_row(rx, 344)
		_txt(f_body, ("本机地址：" + lan_addr) if lan_addr != "" else "本机地址：没连 Wi-Fi", Vector2(rx + 4, 416), 14, Color(PAPER, 0.65))
		_txt(f_body, "第一次会问“查找本地网络设备”，请选允许", Vector2(rx + 4, 440), 13, Color(PAPER, 0.55))
	if net.joining():
		btns.clear()
		cb.rect(Rect2(Vector2.ZERO, size), Color(INK, 0.6))
		var jt := "正在连接联网服务器" if (net.via_relay and net.host_ip == "") else "正在加入房间"
		if net.approval_until > 0.0:
			jt = "等待房主同意"
		if net.via_relay and net.relay_code != "":
			jt += " " + net.relay_code
		_txt(f_zh, jt + ".".repeat(1 + int(t * 2.0) % 3), size * 0.5 + Vector2(0, -10), 34, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
		_btn("lan_join_cancel", "取消", Rect2(w * 0.5 - 110, h * 0.5 + 30, 220, 48))
	lan_banners()
	_draw_lan_modal()

# 联网房间的房间号（房主 / 客户端的房间界面右上角，大字）+ 到服务器的延迟
func _draw_room_code(r: Rect2) -> void:
	var net: Net = main.net
	cb.rect(r, Color(1, 1, 1, 0.08))
	cb.rect(Rect2(r.position, Vector2(6, r.size.y)), accent)
	if net.relay_code == "":
		_txt(f_zh, "申请中" + ".".repeat(1 + int(t * 2.0) % 3), r.position + Vector2(22, r.size.y * 0.5 + 9), 22, PAPER)
		return
	_txt(f_body, "房间号", r.position + Vector2(22, 26), 14, Color(PAPER, 0.75))
	# 房间号字间留空、金色（同 UE）
	_txt(f_num, " ".join(net.relay_code.split("")), r.position + Vector2(22, r.size.y - 14), 46, GOLD)
	var conn_ok := net.relay != null and net.relay.is_ready()
	var udp: bool = conn_ok and String(net.relay.udp_state) == "ok"
	var st := ("服务器 %dms%s" % [roundi(net.relay_rtt()), " · UDP" if udp else ""]) if conn_ok else "重连中…"
	_txt(f_body, st, Vector2(r.end.x - 12, r.position.y + 26), 13, Color(PAPER, 0.7) if conn_ok else Color(1, 0.75, 0.4), HORIZONTAL_ALIGNMENT_RIGHT)
	if net.relay_private and net.is_host():
		_txt(f_zh, "私密", Vector2(r.end.x - 12, r.end.y - 16), 16, Color(1, 0.8, 0.3), HORIZONTAL_ALIGNMENT_RIGHT)

# 联网房间列表（中转服务器 LIST，每 2 秒刷新）
func _draw_relay_rooms(r: Rect2) -> void:
	var net: Net = main.net
	if net.relay_rooms.is_empty():
		var box := Rect2(r.position.x, r.position.y, r.size.x, 250)
		cb.rect(box, Color(1, 1, 1, 0.05))
		var conn_ok := net.relay != null and net.relay.is_ready()
		var head := "还没有公开的联网房间" if conn_ok else ("正在连接服务器" + ".".repeat(1 + int(t * 2.0) % 3))
		_txt(f_zh, head, box.position + Vector2(28, 50), 28, PAPER if conn_ok else Color(1, 0.8, 0.5))
		var lines := ["点“创建房间”开一个，把 4 位房间号告诉朋友", "朋友在这里点“输入房间号”就能进（私密房间不在列表里，只能这样进）", "列表每 2 秒刷新；比赛中的房间锁着，结束后再进", "同一个 Wi-Fi 下的朋友用上面“局域网”页签更快"]
		for i in lines.size():
			_txt(f_body, lines[i], box.position + Vector2(28, 96 + i * 32), 15, Color(PAPER, 0.75))
		return
	for i in mini(net.relay_rooms.size(), 7):
		var rm: Dictionary = net.relay_rooms[i]
		var q := Rect2(r.position.x, r.position.y + i * 64.0, r.size.x, 56)
		var dn := _b("lan_join:%d" % i, q)
		cb.rect(q, Color(1, 1, 1, 0.16 if dn else 0.07))
		var mi := GameData.map_index(String(rm.get("map", "")))
		# 房间行带地图缩略图（G1，同 UE）
		_thumb(mi, Rect2(q.position.x + 6, q.position.y + 4, 72, 48))
		cb.rect(Rect2(q.position, Vector2(6, q.size.y)), GameData.MAPS[mi]["accent"])
		_txt(f_zh, String(rm.get("name", "")), q.position + Vector2(92, 26), 22, PAPER)
		var mode := "自由驾驶" if rm.get("mode", "") == "free" else ("竞速 %d 圈" % int(rm.get("laps", 3)) + (" · 道具" if rm.get("items", false) else ""))
		if rm.get("chaos", false):
			mode += " · 随机效果"
		_txt_fit(f_body, "房主 %s · 房间号 %s · %s · %s" % [String(rm.get("host", "")), String(rm.get("code", "")), GameData.MAPS[mi]["name"], mode], q.position + Vector2(92, 47), 13, q.size.x - 260.0, Color(PAPER, 0.7))
		var ph := String(rm.get("phase", ""))
		var busy := bool(rm.get("lock", false)) or (ph != "lobby" and ph != "free")
		var badge := "比赛中" if busy else ("自由驾驶中" if ph == "free" else "等待中")
		_txt(f_zh, badge, Vector2(q.end.x - 96, q.position.y + 34), 18, Color(1, 0.6, 0.25) if busy else Color(0.4, 0.9, 0.6), HORIZONTAL_ALIGNMENT_RIGHT)
		_txt(f_num, "%d/%d" % [int(rm.get("players", 0)), int(rm.get("max", 8))], Vector2(q.end.x - 16, q.position.y + 38), 30, PAPER, HORIZONTAL_ALIGNMENT_RIGHT)

func _draw_lan_rooms(r: Rect2) -> void:
	var net: Net = main.net
	if net.rooms.is_empty():
		var box := Rect2(r.position.x, r.position.y, r.size.x, 250)
		cb.rect(box, Color(1, 1, 1, 0.05))
		_txt(f_zh, "正在搜索房间" + ".".repeat(1 + int(t * 2.0) % 3), box.position + Vector2(28, 50), 28, PAPER)
		var lines := ["没有房间就自己点“创建房间”，让朋友在他那边加入", "Windows 第一次会弹防火墙提示：勾选“专用网络”并允许", "iPhone 第一次会问“查找本地网络上的设备”：选允许", "找不到？用右边“输入 IP 加入”，房主的房间界面上有地址"]
		for i in lines.size():
			_txt(f_body, lines[i], box.position + Vector2(28, 96 + i * 32), 15, Color(PAPER, 0.75))
		return
	for i in mini(net.rooms.size(), 7):
		var rm: Dictionary = net.rooms[i]
		var q := Rect2(r.position.x, r.position.y + i * 64.0, r.size.x, 56)
		var dn := _b("lan_join:%d" % i, q)
		cb.rect(q, Color(1, 1, 1, 0.16 if dn else 0.07))
		var mi := GameData.map_index(String(rm.get("map", "")))
		_thumb(mi, Rect2(q.position.x + 6, q.position.y + 4, 72, 48))
		cb.rect(Rect2(q.position, Vector2(6, q.size.y)), GameData.MAPS[mi]["accent"])
		_txt(f_zh, String(rm.get("name", "")), q.position + Vector2(92, 26), 22, PAPER)
		var mode := "自由驾驶" if rm.get("mode", "") == "free" else ("竞速 %d 圈" % int(rm.get("laps", 3)) + (" · 道具" if rm.get("items", false) else ""))
		if rm.get("chaos", false):
			mode += " · 随机效果"
		_txt_fit(f_body, "%s · %s · %s · %s" % [rm.get("host_name", ""), _plat_name(String(rm.get("plat", ""))), GameData.MAPS[mi]["name"], mode], q.position + Vector2(92, 47), 13, q.size.x - 260.0, Color(PAPER, 0.7))
		var ph := String(rm.get("phase", ""))
		var bad := String(rm.get("c", "")) != Net.CONTENT
		var badge := "版本不同" if bad else ("等待中" if ph == "lobby" else ("自由驾驶中" if ph == "free" else "比赛中"))
		var bc := Color(1, 0.3, 0.3) if bad else (Color(0.4, 0.9, 0.6) if ph == "lobby" or ph == "free" else Color(1, 0.6, 0.25))
		_txt(f_zh, badge, Vector2(q.end.x - 96, q.position.y + 34), 18, bc, HORIZONTAL_ALIGNMENT_RIGHT)
		_txt(f_num, "%d/%d" % [int(rm.get("players", 0)), int(rm.get("max", 8))], Vector2(q.end.x - 16, q.position.y + 38), 30, PAPER, HORIZONTAL_ALIGNMENT_RIGHT)

func _draw_lan_players(r: Rect2, results: bool) -> void:
	var net: Net = main.net
	var list: Array = net.room.get("players", []).duplicate()
	if results:
		list.sort_custom(func(a, b): return (int(a.get("rank", 0)) if int(a.get("rank", 0)) > 0 else 99) < (int(b.get("rank", 0)) if int(b.get("rank", 0)) > 0 else 99))
	var rh := 40.0 if results else 44.0
	var n := Net.MAX_PLAYERS if not results else list.size()
	for i in n:
		var q := Rect2(r.position.x, r.position.y + i * (rh + 6.0), r.size.x, rh)
		if i >= list.size():
			cb.rect(q, Color(1, 1, 1, 0.025))
			_txt(f_body, "空位", q.position + Vector2(20, 30), 14, Color(PAPER, 0.4))
			continue
		var p: Dictionary = list[i]
		var me := int(p["slot"]) == net.slot
		cb.rect(q, Color(accent, 0.30) if me else Color(1, 1, 1, 0.07))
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
		var model := _car_name(String(p.get("car", "")))
		if not results and net.rules().car != "":
			model = "开赛随机分车" if net.rules().car == "random" else _car_name(net.rules().car)
		_txt(f_body, "%s · %s" % [model, tag], Vector2(xx, q.position.y + (34 if results else 41)), 12, Color(PAPER, 0.7))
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
	_thumb(mi, tr)
	cb.rect(Rect2(tr.position.x, tr.end.y - 40, tr.size.x, 40), Color(INK, 0.80))
	_txt_fit(f_zh, m["name"], Vector2(rx + 144, tr.end.y - 12), 22, 172, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var mode_free: bool = room.get("mode", "") == "free"
	var items_on: bool = room.get("items", false) and not mode_free
	var chaos_on: bool = room.get("chaos", false)
	var wi := clampi(int(room.get("weather", 0)), 0, 2)
	if net.is_host():
		_btn("lan_map:-1", "‹", Rect2(rx, 174, 52, 40), false, 26)
		_btn("lan_map:1", "›", Rect2(rx + 236, 174, 52, 40), false, 26)
		_btn("lan_mode", "模式：%s" % ("自由驾驶" if mode_free else "竞速 %d 圈" % int(room.get("laps", 3))), Rect2(rx, 222, 176, 36), false, 17)
		if mode_free:
			_skew(Rect2(rx + 184, 222, 104, 36), Color(1, 1, 1, 0.05))
			_txt(f_zh, "无道具", Rect2(rx + 184, 222, 104, 36).get_center() + Vector2(4, 6), 15, Color(PAPER, 0.4), HORIZONTAL_ALIGNMENT_CENTER)
		else:
			_btn("lan_items", "道具 %s" % ("开" if items_on else "关"), Rect2(rx + 184, 222, 104, 36), items_on, 16)
		_btn("lan_chaos", "随机效果 " + ("开" if chaos_on else "关"), Rect2(rx, 264, 140, 34), chaos_on, 15)
		var boundary: bool = room.get("boundary_lock", false)
		_btn("lan_boundary", "禁止出图 " + ("开" if boundary else "关"), Rect2(rx + 148, 264, 140, 34), boundary, 15)
		_seg("lan_weather", m["weathers"], wi, Rect2(rx, 304, 288, 34))
	else:
		_txt(f_zh, "模式：%s" % ("自由驾驶" if mode_free else "竞速 %d 圈" % int(room.get("laps", 3))), Vector2(rx + 4, 236), 18, PAPER)
		_txt(f_zh, "天气：%s" % m["weathers"][wi], Vector2(rx + 4, 260), 18, PAPER)
		var itx := ("道具开启 · 共 %d 种" % (ItemTable.IDS.size() - 1) if items_on else "道具：关") if not mode_free else "自由驾驶无道具"
		_txt(f_zh, itx, Vector2(rx + 4, 284), 17, PAPER)
		_txt(f_zh, ("随机效果：开（每 %d 秒一个）" % int(net.rules().every)) if chaos_on else "随机效果：关", Vector2(rx + 4, 308), 17, GOLD if chaos_on else PAPER)
		_txt(f_body, "禁止出图：" + ("开（%d 秒后复位）" % int(net.rules().limit) if room.get("boundary_lock", false) else "关"), Vector2(rx + 4, 332), 14, Color(PAPER, 0.8))
	var index: int = main.lobby_car()
	if index >= 0:
		var factory: Dictionary = GameData.cars[index]
		if net.rules().car == "":
			_btn("car:-1", "‹", Rect2(rx, 344, 52, 34), false, 24)
			_btn("car:1", "›", Rect2(rx + 236, 344, 52, 34), false, 24)
			_txt(f_num, factory.name, Vector2(rx + 144, 369), 22, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
		else:
			_txt(f_zh, "房主指定 · " + factory.name, Vector2(rx + 144, 369), 19, GOLD, HORIZONTAL_ALIGNMENT_CENTER)
		_seg("lan_tune:%d" % index, ["方案 A", "方案 B", "方案 C"], Save.tuning_slot(factory.id), Rect2(rx, 384, 288, 36))
	else:
		_txt(f_zh, "开赛随机分车", Vector2(rx + 144, 370), 20, GOLD, HORIZONTAL_ALIGNMENT_CENTER)
		_txt(f_body, "自动套用该车当前方案", Vector2(rx + 144, 402), 15, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	var label := ("开始自由驾驶" if mode_free else "开始比赛") if net.is_host() else ("取消准备" if net.local["ready"] else "准备")
	_btn("lan_start", label, Rect2(rx, 426, 288, 50), net.is_host() or not net.local["ready"], 27)
	var sub := ("%d 人 · %s" % [net.room.get("players", []).size(), m["name"]]) if net.is_host() else "准备好了告诉房主"
	_txt(f_body, sub, Vector2(rx + 144, 490), 12, Color(PAPER, 0.6), HORIZONTAL_ALIGNMENT_CENTER)
	_btn("lan_leave", "关闭房间" if net.is_host() else "离开房间", Rect2(rx, 498, 288, 40))

func _draw_lan_modal() -> void:
	var w := size.x
	var h := size.y
	if lan_modal != "":
		btns.clear()
	match lan_modal:
		"msg":
			cb.rect(Rect2(Vector2.ZERO, size), Color(INK, 0.7))
			var pr := Rect2(w * 0.5 - 330, h * 0.5 - 120, 660, 230)
			cb.rect(pr, Color(0.06, 0.06, 0.075, 0.97))
			_txt(f_zh, "提示", pr.position + Vector2(30, 44), 28, accent)
			cb.flush()
			draw_multiline_string(f_body, pr.position + Vector2(30, 84), lan_msg, HORIZONTAL_ALIGNMENT_LEFT, pr.size.x - 60, 17, 4, PAPER)
			_btn("lan_msg_ok", "知道了", Rect2(w * 0.5 - 100, pr.end.y - 62, 200, 46), true)
		"text":
			cb.rect(Rect2(Vector2.ZERO, size), Color(INK, 0.7))
			var pr2 := Rect2(w * 0.5 - 300, h * 0.5 - 140, 600, 250)
			cb.rect(pr2, Color(0.06, 0.06, 0.075, 0.97))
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
			cb.rect(Rect2(Vector2.ZERO, size), Color(INK, 0.75))
			var pr3 := Rect2(w * 0.5 - 450, h * 0.5 - 250, 900, 500)
			cb.rect(pr3, Color(0.06, 0.06, 0.075, 0.97))
			var x0 := pr3.position.x + 30
			_title(x0 - 4, pr3.position.y + 50, "创建房间", "NEW ROOM", 32)
			_txt(f_body, "模式", Vector2(x0, pr3.position.y + 86), 14, Color(PAPER, 0.75))
			_seg("lan_c_mode", ["竞速 3 圈", "自由驾驶"], 1 if lan_c["free"] else 0, Rect2(x0, pr3.position.y + 96, 420, 42))
			if not lan_c["free"]:
				_txt(f_body, "竞速道具 · 共 %d 种" % (ItemTable.IDS.size() - 1), Vector2(x0 + 450, pr3.position.y + 86), 14, Color(PAPER, 0.75))
				_seg("lan_c_items", ["关", "开"], 1 if lan_c.get("items", true) else 0, Rect2(x0 + 450, pr3.position.y + 96, 220, 42))
			else:
				_txt(f_body, "道具（自由驾驶没有）", Vector2(x0 + 450, pr3.position.y + 86), 14, Color(PAPER, 0.45))
				_skew(Rect2(x0 + 450, pr3.position.y + 96, 220, 42), Color(1, 1, 1, 0.05), 0.16)
			_txt(f_body, "地图（游乐场只能自由驾驶）", Vector2(x0, pr3.position.y + 168), 14, Color(PAPER, 0.75))
			# 一行排下全部地图（v2.14 起 6 张，卡按张数变窄）
			var nmap := GameData.MAPS.size()
			var cw := (840.0 - 12.0 * (nmap - 1)) / nmap
			for i in nmap:
				var q := Rect2(x0 + i * (cw + 12), pr3.position.y + 178, cw, 120)
				var ok: bool = lan_c["free"] or GameData.MAPS[i]["id"] != "TrainingPark"
				var dn := _b("lan_c_map:%d" % i, q)
				_thumb(i, q, Color(1, 1, 1, 1.0 if ok else 0.35))
				cb.rect(Rect2(q.position.x, q.end.y - 36, q.size.x, 36), Color(INK, 0.8))
				_txt_fit(f_zh, GameData.MAPS[i]["name"], Vector2(q.position.x + 10, q.end.y - 10), 20, q.size.x - 16.0, Color(PAPER, 1.0 if ok else 0.5))
				var sel := int(lan_c["map"]) == i
				cb.rect(q, GameData.MAPS[i]["accent"] if sel else Color(1, 1, 1, 0.3 if dn else 0.12), false, 3.5 if sel else 1.5)
			_txt(f_body, "天气", Vector2(x0, pr3.position.y + 330), 14, Color(PAPER, 0.75))
			_seg("lan_c_weather", GameData.MAPS[int(lan_c["map"])]["weathers"], int(lan_c["weather"]), Rect2(x0, pr3.position.y + 340, 520, 42))
			# 联网房间：私密（不出现在列表里，只能输房间号进）
			if lan_tab == 1:
				_txt(f_body, "联网房间", Vector2(x0 + 560, pr3.position.y + 330), 14, Color(PAPER, 0.75))
				_seg("lan_c_priv", ["公开（在列表里）", "私密（只能输号进）"], 1 if lan_c.get("private", false) else 0, Rect2(x0 + 560, pr3.position.y + 340, 280, 42))
			# 随机效果模式：每 30 秒房主抽一个效果（规则见 tools/net/CHAOS_EFFECTS.md）
			_txt(f_body, "随机效果（每 %d 秒一个）" % int(ChaosTable.EVERY), Vector2(x0, pr3.position.y + 404), 14, Color(PAPER, 0.75))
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
	if (net.spectating_round() or main.net_done) and ph != "results":
		var panel := Rect2(w * 0.5 - 350, safe_t + 16, 700, 78)
		cb.rect(panel, Color(INK, 0.8))
		_txt_fit(f_zh, main.watch_title(), panel.position + Vector2(22, 32), 22, 656, PAPER)
		_txt(f_zh, "观战中 · 下一局可以参赛" if net.spectating_round() else "已冲线 · 等待结算", panel.position + Vector2(22, 61), 16, Color(PAPER, 0.76))
		var y := h - safe_b - 66
		var x := safe_l + 20.0
		var step := minf(172, (w - safe_l - safe_r - 40) / 5.0)
		var labels := ["离开房间", "上一辆", "下一辆", ["追车", "引擎盖", "环绕"][main.cam.watch_mode], "自动跟拍 " + ("开" if main.watch_auto else "关")]
		var actions := ["lan_leave", "watch_prev", "watch_next", "watch_camera", "watch_auto"]
		for i in actions.size():
			_btn(actions[i], labels[i], Rect2(x + step * i, y, step - 10, 48), i == 4 and main.watch_auto, 17)
		lan_banners()
		return
	if ph == "loading":
		var box := Rect2(w * 0.5 - 380, h - 160 - safe_b, 760, 120)
		cb.rect(box, Color(INK, 0.8))
		var n_ready := 0
		for p in net.room.get("players", []):
			if String(p.get("loaded", "")) == String(net.room.get("map", "")):
				n_ready += 1
		_txt(f_zh, "等待其他玩家加载地图", box.position + Vector2(28, 46), 28, PAPER)
		var wm: Dictionary = GameData.MAPS[GameData.map_index(String(net.room.get("map", "")))]
		_txt(f_body, "%d / %d 已就位 · %s · %s" % [n_ready, net.room.get("players", []).size(), wm["name"], "自由驾驶" if net.room.get("mode", "") == "free" else "竞速 %d 圈" % int(net.room.get("laps", 3))], box.position + Vector2(28, 80), 15, Color(PAPER, 0.75))
		_btn("lan_leave", "离开房间", Rect2(box.end.x - 200, box.position.y + 36, 180, 46))
		lan_banners()
		return
	cb.rect(Rect2(Vector2.ZERO, size), Color(INK, 0.55))
	var pr := Rect2(w * 0.5 - 470, 40, 940, h - 80)
	cb.rect(pr, Color(0.05, 0.05, 0.065, 0.92))
	var results := ph == "results"
	_title(pr.position.x + 24, pr.position.y + 52, "比赛结果" if results else "完成！等其他车手冲线", "RESULTS" if results else "FINISHED", 32)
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
		# 对方是幽灵（复位后 / 幽灵道具）时名牌变淡（同 UE）
		var a := clampf(1.0 - (d - 170.0) / 110.0, 0.2, 1.0) * (0.55 if pp.net_ghost else 1.0)
		var sz := int(lerpf(20.0, 13.0, clampf(d / 200.0, 0.0, 1.0)))
		var label := pp.name_tag
		var tw := f_zh.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
		var bg := Rect2(sp.x - tw * 0.5 - 12, sp.y - sz, tw + 24, sz * 1.4)
		_skew(bg, Color(INK_DEEP, 0.62 * a), 0.2)
		_txt(f_zh, label, sp + Vector2(0, sz * 0.25), sz, Color(PAPER, a), HORIZONTAL_ALIGNMENT_CENTER)
		# 反作弊：这辆车数据异常（房主记的违规分高，或本机检查发现）→ 名牌下面另起一行“数据异常”（同 UE）
		if net.flagged(int(s)):
			var ws := int(sz * 0.8)
			var tw2 := f_zh.get_string_size("数据异常", HORIZONTAL_ALIGNMENT_LEFT, -1, ws).x
			var y2 := sp.y + sz * 1.1
			_skew(Rect2(sp.x - tw2 * 0.5 - ws - 12, y2 - ws * 0.8, tw2 + ws + 30, ws * 1.5), Color(INK_DEEP, 0.62 * a), 0.2)
			lan_warn_mark(Vector2(sp.x - tw2 * 0.5 - ws * 0.35, y2 - ws * 0.05), float(ws))
			_txt(f_zh, "数据异常", Vector2(sp.x + ws * 0.3, y2 + ws * 0.32), ws, Color(ORANGE, a), HORIZONTAL_ALIGNMENT_CENTER)

# 联机列表页的车辆行：在列表页就能换车（G1，同 UE“车辆：X（Z / C 换车）”）
func _lan_car_row(rx: float, y: float) -> void:
	_btn("car:-1", "‹", Rect2(rx, y, 44, 34), false, 24)
	_btn("car:1", "›", Rect2(rx + 244, y, 44, 34), false, 24)
	_txt_fit(f_zh, "车辆：%s" % GameData.cars[Save.car]["name"], Vector2(rx + 144, y + 24), 19, 180.0, PAPER, HORIZONTAL_ALIGNMENT_CENTER)
	if Desk.active:
		_txt(f_body, "Z / C 换车", Vector2(rx + 144, y + 50), 11, Color(PAPER, 0.5), HORIZONTAL_ALIGNMENT_CENTER)

