extends Node3D

const CarTune = preload("res://scripts/car_tune.gd")
# 主流程

enum St { BOOT, MENU, COUNT, PLAY, PAUSE, RESULT }

var st: int = St.BOOT
var world: World
var car: Car
var cam: Cam
var fx: Fx
var sfx: Sfx
var ui: Ui
var perf: Perf
var items: Items
var upd: Update
var score := Score.new()
var count := 0.0
var last_count := 0
var auto_pending := false
var last_reset := -10.0
var drift_prev := false
var loaded_map := -1
var auto_cache: Dictionary = {}
var testing := false
var external := false        # 测试脚本直接控车
var referee: Referee         # 本机裁判 + 游戏时间完整性（referee.gd，规格13 §3.1 / §3.2）
var back_t := -10000         # 主菜单上次按返回键的时间（毫秒），2 秒内再按才退出
var cur_mode := 0            # 这一局的模式（0 自由漂移 1 三分钟挑战 2 三圈竞速）：自动漂移固定自由漂移开局，联机竞速按 2 显示
var auto_session := false    # 这一局有自动漂移参与：接管后整局不写纪录（同 UE bAutoSession）；自动跑完回起点后清掉
var auto_neutral := false    # 自动漂移中松开过所有驾驶键（之后再按任何驾驶键才算接管，同 UE PollDrivingInput）
var auto_stuck := 0.0        # 自动漂移卡住计时：开跑 4 秒后车速 < 3 m/s 持续 2.5 秒就中断回起点（同 UE ApexAutoRun）
var lights_on := false       # 车灯：夜间天气默认开，键盘 H / 手柄十字键 ↑ 手动开关（ui_parity A11）
var replay := preload("res://scripts/race_replay.gd").new()
var lap_ghost := preload("res://scripts/lap_ghost.gd").new()
var training := preload("res://scripts/training_run.gd").new()
var race_best := 0.0         # 这一局三圈竞速拿到的最快圈（秒，race-godot 的 Score.race_lap 信号；合并前没有这个信号时用 score.best_lap）
const REC_SCORE := 1         # 一局刷新了哪些纪录（同 UE ApexRecordFlags）
const REC_SINGLE := 2
const REC_LAP := 4
const REC_SAVE_FAILED := 8

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	GameData.load_all()
	testing = args.size() > 0
	Save.persist = not testing
	Save.paints = GameData.default_paints()
	Save.fit_weather()      # 测试不读档：天气表也要按地图数（v2.14 起 6 张）
	if not testing:
		Save.load_cfg()
	Keys.load_saved(Save.keys)
	# 安卓返回键由 go_back() 处理，不让引擎直接退出（project.godot 里也关了）
	get_tree().quit_on_go_back = false
	Droid.init()
	Desk.init(args)
	# 测试：联网房间连本机起的中转服务器（明文 ws 只在测试里用；正式版是 wss://8.148.152.154/apexdrift/ws）。
	# 随机效果的测试参数（间隔 / 轮盘 / 顺序 / 目标）只在测试模式下读：正式版里房主不能自己排效果
	var test_mode := false
	for a in args:
		if a == "--autotest" or a == "--desktest" or a == "--chaostest" or a == "--itemtest" or a == "--bench" or a == "--relaysmoke" or a.begins_with("--lantest=") or a.begins_with("--shots=") or a.begins_with("--uishots=") \
				or a.begins_with("--guardtest=") or a == "--cartest" or a == "--racetest" or a.begins_with("--gfxshots=") or a == "--gfxbench" or a == "--perfbench":
			test_mode = true
		# 这些测试在 CI 里用 --fixed-fps 跑（每帧固定步长，和真实时间对不上）：不比物理步数和真实时间（规格13 §3.2，测试模式本来就不写纪录）
		if a == "--autotest" or a == "--desktest" or a.begins_with("--shots=") or a.begins_with("--uishots=") or a.begins_with("--guardtest=") or a == "--cartest" or a == "--racetest" \
				or a.begins_with("--gfxshots="):
			Referee.ratio_on = false
	for a in args:
		if a.begins_with("--relay-url="):
			RelayLink.url_override = a.substr(12)
		elif not test_mode:
			continue
		elif a.begins_with("--chaos-every="):
			Net.chaos_every = float(a.substr(14))
		elif a.begins_with("--chaos-delay="):
			Net.chaos_delay_ms = int(a.substr(14))
		elif a.begins_with("--chaos-seq="):
			Net.chaos_seq = Array(a.substr(12).split(",", false))
		elif a.begins_with("--chaos-to="):
			Net.chaos_to = int(a.substr(11))
		elif a.begins_with("--item-seq="):
			# 测试（规格13 §1.5）：房主按这个顺序发道具（正式版里房主不能自己指定）
			Items.seq = Array(a.substr(11).split(",", false))
	if not testing:
		Desk.set_fullscreen(Save.fullscreen)
	print("[APEX] method=%s driver=%s adapter=%s refresh=%.1f max_fps=%d size=%s" % [
		RenderingServer.get_current_rendering_method(), RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_name(),
		DisplayServer.screen_get_refresh_rate(), Engine.max_fps, str(DisplayServer.window_get_size())])
	perf = Perf.new()
	add_child(perf)
	# G7：iOS MetalFX 空间超分（Gfx 在 gfx-godot 的分支里，合并前没有就跳过），要在第一次 perf.apply 之前设好
	Ui.set_metalfx(Save.metalfx and Ui.metalfx_ok())
	perf.setup(Save.quality)
	perf.step_changed.connect(_perf_step)
	car = Car.new()
	car.collision_mask |= Puppet.LAYER    # 联机时和别人的车（碰撞盒）相撞
	add_child(car)
	net = Net.new()
	add_child(net)
	cam = Cam.new()
	cam.car = car
	cam.near = 0.15
	cam.far = 22000.0
	add_child(cam)
	fx = Fx.new()
	fx.car = car
	add_child(fx)
	sfx = Sfx.new()
	sfx.car = car
	add_child(sfx)
	apply_audio()
	cam.fov_off = Save.fov_off
	car.manual = Save.manual
	var layer := CanvasLayer.new()
	add_child(layer)
	ui = Ui.new()
	ui.main = self
	layer.add_child(ui)
	ui.action.connect(_on_action)
	items = Items.new()
	items.main = self
	items.net = net
	items.car = car
	add_child(items)
	items.message.connect(func(s: String, k: int): ui.item_msg(s, k))
	# 竞速最快圈纪录：race-godot 的检查点计圈每拿到一圈发 Score.race_lap(秒, 第几圈)（合并前没有这个信号）
	if score.has_signal("race_lap"):
		score.connect("race_lap", _on_race_lap)
	referee = Referee.new()
	referee.name = "Referee"
	referee.main = self
	add_child(referee)
	# 随机效果（chaos.gd）：car / cam / net 建好之后
	chaos = Chaos.new()
	chaos.name = "Chaos"
	add_child(chaos)
	chaos.setup(self)
	upd = Update.new()
	add_child(upd)
	upd.changed.connect(func(): ui.queue_redraw())
	car.impact.connect(_on_impact)
	car.spin_done.connect(_on_spin)
	car.wall_penalty.connect(_on_wall_penalty)
	car.drift_boost.connect(_on_drift_boost)
	score.callout.connect(func(s: String, k: int): ui.show_callout(s, k))
	score.cue.connect(func(n: String): sfx.play(n, -6.0))
	car.set_car(Save.car, int(Save.paints[Save.car]))
	get_tree().root.size_changed.connect(func():
		ui._safe()
		# 桌面版窗口大小会变（进出全屏、拖窗口）：起步分辨率按当前高度重算
		if Desk.active:
			perf.setup(Save.quality))
	for a in args:
		# 规格14 §4.2 画质 A/B（gfx_test.gd）：同一机位 v2.13 / 新画面截图；同一进程里交替跑分
		if a.begins_with("--gfxshots="):
			GfxTest.shots(self, a.substr(11))
			return
		if a == "--gfxbench":
			GfxTest.bench(self)
			return
		# 跑分排查（perf_test.gd）：v2.14 新增的东西逐项关掉各量一遍
		if a == "--perfbench":
			PerfTest.bench(self)
			return
		if a == "--autotest":
			_autotest()
			return
		if a == "--desktest":
			_desktest()
			return
		if a == "--bench":
			_bench()
			return
		if a.begins_with("--shots="):
			_shots(a.substr(8))
			return
		if a.begins_with("--uishots="):
			_uishots(a.substr(10))
			return
		if a.begins_with("--lantest="):
			_lantest(a.substr(10), args)
			return
		if a == "--chaostest":
			_chaostest()
			return
		if a == "--itemtest":
			_itemtest()
			return
		if a == "--relaysmoke":
			_relaysmoke()
			return
		if a.begins_with("--guardtest="):
			_guardtest(a.substr(12))
			return
		if a == "--cartest":
			_cartest()
			return
		if a == "--racetest":
			_racetest()
			return
	await get_tree().process_frame
	await get_tree().process_frame
	load_map(Save.map)
	goto_menu()
	Save.store()
	print("[APEX] 进入主菜单（%s）" % upd.version_text())
	# 更新包（如果挂了）能正常进主菜单：清掉 boot.gd 的失败计数；然后联网查一次新版本
	Update.mark_booted()
	upd.check()
	Droid.request_max_refresh(true)
	# 第一次画主菜单要编译着色器，设备上可能要十几秒；CI 的安卓模拟器等这一行再截图
	await RenderingServer.frame_post_draw
	print("[APEX] 主菜单首帧已画出")
	_render_check()

# v2.15 极致档的 Forward+（gfx.gd）：下次启动用的渲染器跟存档的画质对齐；Forward+ 上进主菜单跑稳 15 秒（或正常切到后台、关窗口）
# 清掉 boot.gd 的防闪退次数；boot.gd 刚因为连续没跑稳把覆盖文件删掉时提示一次
var _menu_seen := false

func _render_check() -> void:
	_menu_seen = true
	if not Save.persist:
		return
	if Save.quality < 3 and FileAccess.file_exists(Gfx.RENDER_CFG):
		Gfx.want_fplus(false)
	if Gfx.fplus():
		get_tree().create_timer(15.0).timeout.connect(func(): Gfx.fplus_confirm())
	if FileAccess.file_exists(Gfx.RENDER_FAIL) and FileAccess.get_file_as_string(Gfx.RENDER_FAIL).strip_edges() == "new":
		var f := FileAccess.open(Gfx.RENDER_FAIL, FileAccess.WRITE)
		if f != null:
			f.store_string("shown")
		ui.show_toast("这台设备上 Forward+ 渲染没能跑稳，下次启动回到默认渲染")

func _on_spin() -> void:
	score.spin()
	spins_seen += 1

var boosts_seen := 0
var wall_lost_max := 0.0

# 撞墙掉速 / 漂移加速：车速表上方的浮字（同 UE PaintBoost，不走屏幕中间的事件提示）
func _on_wall_penalty(lost: float) -> void:
	wall_lost_max = maxf(wall_lost_max, lost)
	if st == St.PLAY:
		ui.wall_toast(lost)

func _on_drift_boost(lv: int) -> void:
	boosts_seen += 1
	if st == St.PLAY:
		ui.boost_toast(lv)
		sfx.play("SFX_UI_ComboUp", -8.0)

func _perf_step() -> void:
	if world != null:
		world.sun.shadow_enabled = perf.step < 3
		world.cheap_shadows(perf.cheap)
		fx.amount = 0.50 if perf.step > 0 else (0.75 if perf.trim > 0 else 1.0)
		# 规格14 §4.2 G8：掉帧先减负（树的低模距离、散布半径、手机夜里的泛光；MSAA 在 perf.apply 里），分辨率不动
		world.lod_trim(perf.trim)
		car.set_details(Gfx.real and world.quality >= 2 and perf.trim == 0 and perf.step == 0 and not perf.cheap)
		# v2.15 极致档 Forward+：减负先关 SSIL / 体积雾，兜底档再关反射 / 遮蔽
		world.fplus_load(2 if perf.step >= 1 else (1 if perf.trim > 0 else 0))

func free_map() -> bool:
	return world != null and world.meta.get("free", false)

# 单机三圈竞速进行中（不含游乐场，同 UE ApexReferee：自由图 TrackLenM = 0）。本机裁判的竞速检查由 race-godot 按 score.race.on 判，这里只给测试用
func solo_race() -> bool:
	return cur_mode == 2 and not free_map() and not net_on() and car.auto == null and (st == St.PLAY or st == St.COUNT)

# 声音四个滑条 → Sfx（主音量 0 = 静音，旧的“声音 关”）
func apply_audio() -> void:
	Save.sound = Save.vol_master > 0.001
	sfx.enabled = Save.sound
	sfx.master = Save.vol_master
	sfx.eng_vol = Save.vol_engine
	sfx.tire_vol = Save.vol_tire
	sfx.sfx_vol = Save.vol_sfx
	if st == St.PLAY or st == St.COUNT:
		sfx.set_engine(Save.sound)

func load_map(i: int) -> void:
	if world != null and loaded_map == i:
		world.set_weather(int(Save.weather[i]))
		_light_fx()
		return
	if world != null:
		world.queue_free()
		remove_child(world)
		world = null
	Save.map = i
	world = World.new()
	world.quality = Save.quality
	add_child(world)
	world.load_map(GameData.MAPS[i]["id"])
	world.set_weather(int(Save.weather[i]))
	world.set_quality(Save.quality)
	loaded_map = i
	score.map_id = String(GameData.MAPS[i]["id"])
	lights_on = bool(world.wx["night"])
	cam.world = world
	car.track = world.track
	car.reflection_world = world
	# 规格14 §1.1：去掉空气墙，竞速图 wall_lat = 0、游乐场 bounds 清空（car._walls 不再夹车）；出界 / 落水 / 掉落按检查点数据判（§1.7，_area_tick）
	car.wall_lat = 0.0
	car.free_roam = free_map()
	car.bounds = Rect2()
	car.in_water = false
	# 检查点 / 比赛区域（规格14 §1.2，res://assets/data/checkpoints.json）：门对到本端样条上，挂到 Track.cp
	world.track.cp = Checkpoints.for_map(world.map_id, world.track)
	area.clear_return_point()
	_race_world_setup()
	ui.set_map(world.track, world.meta)
	ui.accent = GameData.MAPS[i]["accent"]
	_light_fx()
	_perf_step()
	fx.clear()
	place_at_start()

func _light_fx() -> void:
	perf.enter_map(world.map_id, world.weather_i)
	var n: bool = world.wx["night"]
	fx.set_light(Color(0.40, 0.42, 0.48) if n else Color(0.90, 0.91, 0.94).lerp(world.wx["color"], 0.4))
	# v2.15 R5b 水花 / 雪粉 / 扬尘（fx.gd）：天气湿度、这张图的地面、画质档（Gfx.real = false 不喷）
	fx.wet = float(world.wx.get("wet", 0.0))
	var mid := world.map_id
	fx.map_kind = 1 if mid == "GinreiPass" else (2 if mid == "KuroshioCircuit" else (3 if mid == "HoshishioBay" else 0))
	var sk: float = 1.0 if Desk.active else float([0.5, 0.75, 1.0][clampi(world.quality, 0, 2)])
	fx.spray_k = sk if Gfx.real else 0.0
	fx.set_real(Gfx.real)
	_apply_lights()

# 车灯开关（夜里强、白天弱，同 UE SetHeadlightsEnabled）
func _apply_lights() -> void:
	var n: bool = world.wx["night"]
	if car.head_l:
		car.head_l.visible = lights_on
		car.head_l.light_energy = 16.0 if n else 6.0
		car.peer_light.light_energy = 3.1 if n else 1.5
	if car.mats.has("Head"):
		car.mats["Head"].emission_energy_multiplier = (3.5 if n else 2.2) if lights_on else 0.8
		car.update_lamp_glow()

func place_at_start() -> void:
	if car.auto != null:
		car.stop_auto(false)
	var s: Array = world.meta["start"]
	car.teleport(Vector3(s[0], float(s[1]) + 0.06, s[2]), float(world.meta["start_yaw"]))
	cam.snap()
	# 放回发车位（开局、重开、回菜单）：断了的树全部长回来（规格15 §5，同 UE PlaceVehicleAtStartGrid）
	if trees != null:
		trees.restore_all()

func goto_menu() -> void:
	training.clear()
	replay.close(self)
	replay.reset()
	lap_ghost.clear()
	ui.result = {}
	st = St.MENU
	ui.screen = "menu"
	car.locked = true
	place_at_start()
	score.reset()
	referee.new_session()
	if world.dyn_bodies.size() > 0:
		_reset_props()
	fx.clear()
	cam.orbit = true
	sfx.set_engine(false)
	Engine.time_scale = 1.0
	get_tree().paused = false

func start_race(auto: bool) -> void:
	replay.close(self)
	replay.reset()
	ui.result = {}
	# 一局中途重开 / 换成自动漂移：先把这一局的纪录写了（同 UE StartRaceSession → CommitSessionRecord）
	if (st == St.COUNT or st == St.PLAY or st == St.PAUSE) and not net_on():
		score.bank()
		_commit_records(false)
	st = St.COUNT
	# 自动漂移固定从自由漂移开局（ui_parity A3：以前用当前选的模式开局，三分钟挑战里接管后会把含自动漂移的分写进纪录）
	cur_mode = 0 if auto else Save.mode
	auto_session = auto
	auto_neutral = false
	auto_stuck = 0.0
	ui.screen = "play"
	cam.orbit = false
	cam.director = false
	cam.look_back = false
	Engine.time_scale = 1.0
	place_at_start()
	if world.dyn_bodies.size() > 0:
		_reset_props()
	fx.clear()
	score.reset()
	score.laps_total = 3 if cur_mode == 2 else 0
	race_best = 0.0
	car.assist = Save.assist
	car.manual = Save.manual
	lap_ghost.clear()
	if solo_race():
		lap_ghost.begin(self)
	# 新的一局：本机裁判的分、“本次成绩无效”清零
	referee.new_session()
	training.clear()
	if free_map() and not auto and not net_on():
		training.begin(car)
	car.locked = true
	auto_pending = auto
	# 倒计时 3.2 秒：先“准备”0.2 秒，再 3 / 2 / 1（同 UE）
	count = 3.2
	last_count = 4
	ui.touches.clear()
	ui.hint_t = 0.0
	# 手机前两局开局给 8 秒触屏按钮说明
	ui.touch_tip = not Desk.active and not auto and Save.touch_tips < 2
	if ui.touch_tip:
		Save.touch_tips += 1
		Save.store()
	sfx.set_engine(Save.sound)
	if auto:
		_plan_auto()

func _plan_auto() -> AutoRun:
	var key := "%d_%d" % [Save.map, Save.car]
	var a := AutoRun.new()
	var s: Array = world.meta["start"]
	a.space = get_world_3d().direct_space_state
	if auto_cache.has(key):
		var o: AutoRun = auto_cache[key]
		for f in ["track", "n", "total", "line", "kap", "vplan", "psi_base", "tt", "spins", "lap_time", "drift_frac", "vmax"]:
			a.set(f, o.get(f))
		a._rp.collision_mask = 1
		a._y = a.line[0].y
		a._place(0.0)
	else:
		a.prepare(world.track, car.performance, Vector3(s[0], s[1], s[2]), 4.4)
		auto_cache[key] = a
	a.spin_started.connect(func(): score.spin())
	return a

func begin_auto() -> void:
	var a := _plan_auto()
	car.start_auto(a)
	cam.director = Save.director
	cam.look_back = false
	cam.snap()

func _physics_process(dt: float) -> void:
	if world == null:
		return
	# 可撞障碍：自己的车 60 m 内的变成静态碰撞体（规格14 §2.2；这张图没有 obstacles.json 时什么都不做）
	if obstacles != null:
		obstacles.tick(car.global_position)
	# 撞断树（规格15 §5）：预测车身下一步碰到能断的树就当场撤掉它的碰撞体（所以在碰撞池挑完之后、这一步物理之前）
	if trees != null:
		trees.check(dt)
	# 随机效果：每个物理帧调一次（不管什么状态；轮盘到点生效、到时结束、周期效果）
	if chaos != null:
		chaos.tick(dt)
	if net != null:
		_tick_net(dt)
	match st:
		St.COUNT:
			count -= dt
			if auto_pending and not ui.any_drive_input():
				auto_neutral = true
			var n := int(ceil(count))
			if n != last_count and n >= 1 and n <= 3:
				last_count = n
				sfx.play("SFX_UI_Countdown", -6.0)
			if count <= 0.0:
				count = 0.0
				st = St.PLAY
				ui.go_t = 0.0
				sfx.play("SFX_UI_Go", -4.0)
				car.locked = false
				if auto_pending:
					auto_pending = false
					begin_auto()
		St.PLAY:
			if training.active:
				if net_on() or auto_session or car.auto != null or not free_map():
					training.clear()
				else:
					training.tick(dt, car)
			if not external:
				_drive_input()
			score.update(dt, car, world.track, free_map())
			if not net_done or not net_on():
				replay.record(car, dt, int(net._player(net.slot).get("rank", 0)) if net_on() else 0)
			if solo_race() and score.race.on and not score.finished:
				var meters := lap_ghost.lap_meters(score.race.cp, score.last_s, score.race.last == 0) if score.race.started else 0.0
				lap_ghost.tick(car, score.lap_t, meters, score.race.started, not score.wrong and not score.race.miss)
			if car.auto != null:
				# 卡住（开跑 4 秒后车速 < 3 m/s 持续 2.5 秒）：中断回起点（同 UE ApexAutoRun）
				auto_stuck = auto_stuck + dt if (car.auto.t > 4.0 and car.speed < 3.0) else 0.0
				if auto_stuck > 2.5:
					_auto_end(false)
			if car.auto != null and car.auto.done:
				_auto_finished()
			if net_on():
				if score.finished and not net_done:
					_net_finish()
			elif cur_mode == 1 and car.auto == null and score.time >= 180.0 and not testing:
				_finish()
			elif cur_mode == 2 and car.auto == null and score.finished:
				_finish()
			if car.flip_t > 2.2 and not external:
				reset_car()
			_area_tick(dt)
			_drift_haptic()
	if ui:
		ui.count = count if st == St.COUNT else 0.0
	# 本机裁判（单机：PLAY、不在联机、不是自动漂移才查）
	referee.tick(dt, st == St.PLAY and not net_on() and car.auto == null, st == St.PAUSE)

func _drive_input() -> void:
	if car.auto != null:
		# 自动漂移中：松开过一次所有驾驶键之后，再按任何驾驶键就接管（同 UE PollDrivingInput）
		if not ui.any_drive_input():
			auto_neutral = true
		elif auto_neutral:
			_auto_takeover()
		return
	car.in_throttle = ui.thr_out
	car.in_brake = ui.brk_out
	car.in_steer = ui.steer_out
	car.in_hand = ui.hand_out

func _drift_haptic() -> void:
	if car.drift_on and not drift_prev and Save.haptics and not testing:
		Input.vibrate_handheld(18)
	drift_prev = car.drift_on

func _auto_finished() -> void:
	_auto_end(true)

# 自动漂移被接管（按驾驶键 / 再按一次自动漂移键）：交还控制，得分清零，整局不写纪录（auto_session 留着，同 UE CancelAutoRun）
func _auto_takeover() -> void:
	auto_pending = false
	if car.auto != null:
		car.stop_auto(true)
	cam.director = false
	score.reset()
	score.laps_total = 0
	ui.show_callout("MANUAL 已接管 · 本局不计成绩", 0, 2.4)

# 自动漂移跑完一圈（done）或卡住中断：回发车格、交还控制、得分清零；接下来是玩家自己的一局（同 UE TickAutoRun）
func _auto_end(done: bool) -> void:
	var lap := car.auto.t
	var pts := score.total + int(score.current)
	car.stop_auto(false)
	cam.director = false
	place_at_start()
	if world.dyn_bodies.size() > 0:
		_reset_props()
	score.reset()
	auto_session = false
	auto_neutral = false
	auto_stuck = 0.0
	referee.new_session()
	if done:
		ui.show_callout("AUTO LAP 一圈完成 %d:%05.2f · %d 分" % [int(lap) / 60, fmod(lap, 60.0), pts], 1, 5.0)
	else:
		ui.show_callout("AUTO STOP 自动中断，已回到起点", 2, 5.0)

# 一局的纪录（同 UE CommitSessionRecord）：离开、重开、结算时都写。自动漂移参与过、联机、本机裁判判无效、本机自检发现修改都不写。
# 自由漂移按总分；三分钟挑战只在跑满 180 秒时按总分；三圈竞速的最快圈（新键，规格14 §1.12）；全局最佳单漂 / 最大角度 / 最高倍率。返回 REC_* 位
func _commit_records(finished: bool) -> int:
	if auto_session or car.auto != null or net_on() or Guard.records_off or Guard.tampered != "" or Referee.session_void != "":
		return 0
	if not score.verify():
		return 0
	# 每次只替换相应字典项，浅拷贝即可在写盘失败时还原旧纪录和轨迹。
	var previous_best := Save.best.duplicate()
	var previous_meta := Save.best_meta.duplicate()
	var previous_ghosts := Save.ghosts.duplicate()
	var flags := 0
	var mi := Save.map
	if cur_mode == 0 and score.total > 0 and Save.record(GameData.rec_key(mi, "0"), float(score.total), false, false):
		flags |= REC_SCORE
	elif cur_mode == 1 and finished and score.total > 0 and Save.record(GameData.rec_key(mi, "1"), float(score.total), false, false):
		flags |= REC_SCORE
	if score.best > 0 and Save.record("single", float(score.best), false, false):
		flags |= REC_SINGLE
	if score.peak > 0.0:
		Save.record("peak", score.peak, false, false)
	if score.max_mult > 1.0:
		Save.record("combo", score.max_mult, false, false)
	var lap := best_race_lap()
	if cur_mode == 2 and lap > 0.1 and Save.record(GameData.rec_key(mi, GameData.LAP_KEY), lap, true, false):
		flags |= REC_LAP
	# 复位圈可能比可回放的圈更快，按完整轨迹单独比较并保存。
	var local_lap: bool = cur_mode == 2 and not net_placed and lap_ghost.map_id == world.map_id and world.map_id == GameData.MAPS[mi].id
	var new_ghost := local_lap and lap_ghost.save_candidate(car.info.id)
	var laps := lap_ghost.pending_laps if local_lap else {}
	if new_ghost or flags != 0 or score.peak > 0.0 or score.max_mult > 1.0 or training.changed or not laps.is_empty():
		if not Save.store_with_tuning_laps(laps):
			Save.best = previous_best
			Save.best_meta = previous_meta
			Save.ghosts = previous_ghosts
			if not finished:
				ui.show_toast("本局成绩保存失败，请检查存储空间")
			return REC_SAVE_FAILED
	return flags

# 这一局竞速的最快圈：有 Score.race_lap 信号（race-godot 的检查点计圈）就用它报的圈，没有就用 score.best_lap
func best_race_lap() -> float:
	return race_best if score.has_signal("race_lap") else score.best_lap

func _on_race_lap(sec: float, lap_no: int) -> void:
	if solo_race():
		lap_ghost.lap(car, sec, score.route_len(world.track), lap_no < score.laps_total)
	if sec > 0.0 and (race_best <= 0.0 or sec < race_best):
		race_best = sec

func _finish() -> void:
	score.bank()
	score.verify()
	st = St.RESULT
	cam.look_back = false
	var flags := _commit_records(true)
	training.clear()
	var splits := lap_ghost.take_splits()
	lap_ghost.clear()
	# 本机裁判判了无效 / 本机自检发现修改：这一局不写纪录，结算界面写上原因（规格13 §3.1）
	var why := Referee.session_void
	if why == "" and Guard.tampered != "":
		why = Referee.tamper_reason()
	ui.result = {"total": score.total, "best": score.best, "peak": score.peak, "combo": score.max_mult, "time": score.time, "lap": best_race_lap(),
		"laps": score.laps_total, "splits": splits, "mode": cur_mode, "map": Save.map, "flags": flags,
		"record": (flags & (REC_SCORE | REC_SINGLE | REC_LAP)) != 0, "void": why}
	ui.result_t = 0.0
	ui.screen = "result"
	car.locked = true
	sfx.set_engine(false)

# 车可能正压在道具上：先复位一次，等车真正挪走（两个物理帧）再复位一次
func _reset_props() -> void:
	var w := world
	w.reset_props()
	await get_tree().physics_frame
	await get_tree().physics_frame
	if is_instance_valid(w) and w == world:
		w.reset_props()

func _can_manually_reset() -> bool:
	return not car.it_zip and not (net_on() and net.local_zipline_exit_pending)

func _safe_return_s() -> float:
	if area.return_s < 0 or (score.race.on and score.race.miss):
		return -1.0
	var occupied: Array[Vector3] = []
	for other in puppets.values():
		if is_instance_valid(other) and other.visible:
			occupied.append(other.global_position)
	return area.safe_road(occupied)

func reset_car() -> void:
	var now := Time.get_ticks_msec() * 0.001
	if car.auto != null:
		car.stop_auto(false)
		cam.director = false
	score.bank()
	if net_on():
		ghost_until = Net.now() + 3.0
	if free_map():
		if now - last_reset < 1.2:
			last_reset = -10.0
			if net_on():
				_net_place(net.slot)
			else:
				place_at_start()
			_reset_props()
			return
		last_reset = now
		var p := car.global_position
		var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 2.5, 0), p - Vector3(0, 200, 0), 1)
		var h := get_world_3d().direct_space_state.intersect_ray(q)
		var y: float = h.position.y if not h.is_empty() else p.y
		car.teleport(Vector3(p.x, y + 0.1, p.z), car.heading())
	elif score.race.on:
		_race_reset(_safe_return_s())
	elif area.return_s >= 0:
		_place_on_road(_safe_return_s())
	else:
		_track_point_place()
	area.reset()
	cam.snap()

# 非竞速模式：放回最近的赛道点（中线附近、朝向沿赛道；最近点按规格14 §1.11 带高度找）
func _place_on_road(s: float) -> void:
	var tr := world.track
	car.teleport(tr.point(s, 0.0) + Vector3.UP * 0.1, tr.yaw_s(s))
	car.hint = tr.nearest(car.global_position, -1)

func _track_point_place() -> void:
	world.track.query(car.global_position, car.hint)
	var tr := world.track
	var pt := tr.point(tr.q_s, clampf(tr.q_lat, -4.0, 4.0))
	car.teleport(pt + Vector3(0, 0.1, 0), atan2(tr.q_dir.y, tr.q_dir.x))

# ------------------------------------------------------------------ 规格14：检查点、复位、出界 / 落水 / 掉落
var area := RaceArea.new()       # 出界倒计时、落水计时、复位提示（race_area.gd）
var area_force := false          # 测试：脚本直接控车（external）时也按 §1.7 自动复位
var gate_marks: GateMarks        # 下一个门的三维标记（gate_marks.gd，没有碰撞）
var route_guide: RouteGuide      # 路线引导箭头（route_guide.gd，规格15 §4；只在标了 guide 的图上画）
var obstacles: ObstaclePool      # 可撞障碍的碰撞池（obstacle_pool.gd，规格14 §2.2）
var trees: TreeBreak             # 撞断树（tree_break.gd，规格15 §5）

# 换图后：门标、碰撞池按新地图建
func _race_world_setup() -> void:
	if gate_marks == null:
		gate_marks = GateMarks.new()
		gate_marks.name = "GateMarks"
		add_child(gate_marks)
	gate_marks.setup(world.track.cp)
	if route_guide == null:
		route_guide = RouteGuide.new()
		route_guide.name = "RouteGuide"
		add_child(route_guide)
	route_guide.setup(world.track, bool(GameData.MAPS[GameData.map_index(world.map_id)].get("guide", false)))
	# §1.8 路面判断：素材那一路的 world.gd 把路面 / 游乐场平台 / Solid_ 放在 world.road_body（地形是 terrain_body，meta offroad），
	# 整个 body 标成路面（Car.is_road_hit 先看碰撞体的 road 元数据，再看形状的）；没有这个属性（老 world.gd）时形状上已经标了
	var rb: Variant = world.get("road_body")
	if rb is Node:
		(rb as Node).set_meta("road", true)
	if obstacles == null:
		obstacles = ObstaclePool.new()
		obstacles.name = "ObstaclePool"
		add_child(obstacles)
	obstacles.setup(world.map_id)
	if trees == null:
		trees = TreeBreak.new()
		trees.name = "TreeBreak"
		add_child(trees)
	trees.setup(car, sfx, cam, world, obstacles)

# 竞速中复位（R、暂停菜单、翻车 / 出界 / 落水 / 掉落都走这里）。还没出发：放回发车位（规格14 §1.6）。
# 出发后（规格15 §3，v2.15）：放回离车最近的赛道点（原来回最后过的门：只有两个门的图前半圈一按就回起点）。
# 锚 = 最后一次“在路附近”时的样条位置（score.road_s）：最近点比锚往前超过 60 m、往后超过 250 m（跨弯 / 穿楼 / 越野开到了别的路段）时
# 改放回锚——复位不能拿来抄近路，在城里走错路也是放回走错的那个路口。横向收到中线 ±4 m，朝样条切线，车速 0；
# 进度不变（race.keep，同挪车 §1.5 反推 b_ref），冲线后门状态不动。错过了检查点：放回那道门前 30 m（最近点在门后面，放那儿补不了门）
const RESET_AHEAD_M := 60.0
const RESET_BACK_M := 250.0
const MISS_BACK_M := 30.0
# 放下的地方（沿赛道）离下一个门不到 GATE_GUARD_M 或已经过了门：也改放那道门前 30 m。例：滑索从起终点直道上方经过把锚记在终点线后面，
# 之后飞出赛道自动复位放到了线后 3 m——门没过，这圈要多开一整圈；进度按到下一个门的距离算、b_ref 只剩几米，下一圈开到线前几米进度一下涨几百米，
# 房主 / 客户端查房主 / 本机裁判都判“进度异常”（电脑版 v2.15 RC4 联机冒烟房间被关）
const GATE_GUARD_M := 5.0
var reset_s := -1.0               # 最近一次竞速复位放到的样条位置（测试看）

func _race_reset(preferred_s := -1.0) -> void:
	var rg := score.race
	if not rg.started and preferred_s < 0.0:
		if net_on():
			_net_place(net.slot)
		else:
			place_at_start()
		rg.put(0, false, car.global_position, car.teleports)
		return
	var lp := rg.progress(1)
	var tr := world.track
	tr.query(car.global_position, car.hint)
	var ss := tr.q_s
	var lat := clampf(tr.q_lat, -4.0, 4.0)
	if preferred_s >= 0.0:
		ss = preferred_s
		lat = 0.0
	elif rg.miss and rg.next < rg.cp.gs.size():
		ss = _gate_back_s(rg, tr, rg.next)
		lat = 0.0
	else:
		if score.road_s >= 0.0:
			var d := tr.ds(ss, score.road_s)
			if d > RESET_AHEAD_M or d < -RESET_BACK_M:
				ss = score.road_s
				lat = 0.0
	if not score.finished and rg.next < rg.cp.gs.size() and rg.near_or_past_next(ss, GATE_GUARD_M):
		ss = _gate_back_s(rg, tr, rg.next)
		lat = 0.0
	var pt := tr.point(ss, lat)
	car.teleport(pt + Vector3(0, 0.1, 0), tr.yaw_s(ss))
	tr.query(pt, -1)
	car.hint = tr.q_i
	reset_s = ss
	if not score.finished:
		rg.keep(lp, car.global_position, car.teleports)

# 门 g 前 MISS_BACK_M（沿赛道）；点区（折返点）门前 30 m 可能还在圈里（一放下就算碰到），沿赛道再往回退到圈外 10 m
func _gate_back_s(rg: RaceGates, tr: Track, g: int) -> float:
	var ss := fposmod(rg.cp.gs[g] - MISS_BACK_M, rg.cp.L)
	if rg.cp.gzone[g] == 1:
		var zc: Vector3 = rg.cp.gp[g]
		for i in 40:
			var zp := tr.point(ss, 0.0)
			if Vector2(zp.x - zc.x, zp.z - zc.z).length() >= rg.cp.gr[g] + 10.0:
				break
			ss = fposmod(ss - 5.0, rg.cp.L)
	return ss

# 测试：临时关掉 / 打开可撞障碍的碰撞池（规格14 §2.2）。自动一圈、贴墙过弯测的是走线和撞墙结算，障碍数据压在路上的问题另查（race_test._obst_on_road）
func _obstacles_on(on: bool) -> void:
	if obstacles != null:
		obstacles.set_enabled(on)

# 测试：临时关掉 / 打开真实的护栏碰撞带（规格14 §2.3；素材那一路的 world.set_walls_enabled，老 world.gd 没有这个方法时什么都不做）。
# 立虚拟护墙测贴墙 / 拿墙当刹车 / 弹球护墙时关掉，免得车先撞上危险路段的真实碰撞带
func _real_walls(on: bool) -> void:
	if world != null and world.has_method("set_walls_enabled"):
		world.call("set_walls_enabled", on)

# 往下打射线找地面（打不到返回 p.y）
func _ground_y(p: Vector3, above: float, below: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, above, 0), p - Vector3(0, below, 0), 1)
	var h := get_world_3d().direct_space_state.intersect_ray(q)
	return (h["position"] as Vector3).y if not h.is_empty() else p.y

# 规格14 §1.7（所有模式都判）：出界 5 秒倒计时 / 越出 hard_m 立即、落水（低于水面 0.5 m 连续 1 秒）、掉落（低于 floor_z 或脚下地形 5 m）→ 复位。
# 水的阻力一直加（car.in_water）；测试脚本直接控车（external）时不自动复位（测试自己摆车），除非打开 area_force
func _area_tick(dt: float) -> void:
	var why: String = area.tick(dt, car, world, net_on() and bool(net.room.get("boundary_lock", false)), free_map(), float(net.rules().limit) if net_on() else 10.0)
	if why != "" and (not external or area_force):
		_auto_reset(why)

func _auto_reset(why: String) -> void:
	area.done(why)
	if car.auto != null:
		car.stop_auto(false)
		cam.director = false
	score.bank()
	if net_on():
		ghost_until = Net.now() + 3.0
	if area.return_ground.is_finite():
		car.teleport(area.return_ground, area.return_heading)
	elif area.return_s >= 0.0:
		if score.race.on:
			_race_reset(_safe_return_s())
		else:
			_place_on_road(_safe_return_s())
	elif free_map():
		# 没有可用的落脚点时回发车位。
		if net_on():
			_net_place(net.slot)
		else:
			place_at_start()
	elif score.race.on:
		_race_reset()
	else:
		_track_point_place()
	cam.snap()
	ui.show_callout(area.note, 2)

# 赛道长（规格14 §1.5 / §1.12）：有门的竞速图 L_route / L_min，没有检查点数据时退回样条长
func route_m() -> float:
	var cp: Checkpoints = world.track.cp if world != null and world.track != null else null
	if cp != null and cp.k >= 2:
		return cp.route_m
	return world.track.length if world != null and world.track != null else 0.0

func route_min() -> float:
	var cp: Checkpoints = world.track.cp if world != null and world.track != null else null
	if cp != null and cp.k >= 2:
		return cp.min_m
	return route_m()

func _on_impact(strength: float, pos: Vector3, is_prop: bool) -> void:
	impacts_seen += 1
	if is_prop:
		sfx.play("SFX_Impact_Graze", clampf(-16.0 + strength * 6.0, -18.0, -4.0), randf_range(0.9, 1.15))
		score.prop_hit()
		if Save.haptics and strength > 0.6 and not testing:
			Input.vibrate_handheld(12)
		return
	car.record_impact(pos, strength)
	score.wall(strength)
	sfx.play("SFX_Impact_Heavy" if strength > 6.0 else "SFX_Impact_Graze", clampf(-14.0 + strength * 1.4, -14.0, 0.0))
	fx.burst(pos, strength)
	cam.kick(clampf(strength * 0.08, 0.0, 0.8))
	if Save.haptics and strength > 1.5 and not testing:
		Input.vibrate_handheld(int(clampf(15.0 + strength * 5.0, 15.0, 70.0)))

func _process(_dt: float) -> void:
	perf.racing = st == St.PLAY
	if world != null and car != null:
		world.follow(car.visual_xf().origin)
		if car.peer_light != null:
			car.peer_light.visible = not puppets.is_empty()
		# 下一个门的三维标记（竞速中才有，规格14 §1.13）
		if gate_marks != null:
			gate_marks.show_for(score.race if (st == St.PLAY or st == St.COUNT or st == St.PAUSE) else null)
		if route_guide != null:
			var live := (st == St.PLAY or st == St.COUNT or st == St.PAUSE) and not free_map() and not score.finished and car.auto == null
			route_guide.tick(_dt, car, live, st == St.PLAY)

func _set_paused(p: bool) -> void:
	replay.close(self)
	if net_on():
		# 联机不能停世界：只开菜单，车锁住（随机效果“油门刹车互换”之类的输入变换也不会让它自己开走），计时照走，这期间算幽灵。
		# 车辆记录照常发（锁住的车只是停着），房主那边按正常记录判
		if p:
			st = St.PAUSE
			ui.screen = "pause"
			car.in_throttle = 0.0
			car.in_steer = 0.0
			car.in_hand = false
			car.in_brake = 1.0
			car.locked = true
		else:
			car.in_brake = 0.0
			st = St.COUNT if count > 0.0 else St.PLAY
			if st == St.PLAY:
				car.locked = false
			ui.screen = "play"
			ui.touches.clear()
		return
	if p:
		st = St.PAUSE
		ui.screen = "pause"
		ui.pause_t = 0.0
		cam.look_back = false
		Engine.time_scale = 0.0
		sfx.set_engine(false)
	else:
		Engine.time_scale = 1.0
		st = St.COUNT if count > 0.0 else St.PLAY
		ui.screen = "play"
		ui.touches.clear()
		sfx.set_engine(Save.sound)

func _notification(what: int) -> void:
	if (what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_WM_CLOSE_REQUEST) and _menu_seen and Save.persist and Gfx.fplus():
		Gfx.fplus_confirm()
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if ui != null and not testing and (st == St.PLAY or st == St.COUNT):
			_set_paused(true)
	elif what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		# 安卓回到前台时渲染 Surface 可能是新建的，刷新率申请要重新投；刘海位置也可能变了
		Droid.request_max_refresh(true)
		if perf != null:
			perf.reset_samples()
		if ui != null:
			ui._safe()
	elif what == NOTIFICATION_WM_GO_BACK_REQUEST:
		go_back()

func _unhandled_input(ev: InputEvent) -> void:
	if ui == null:
		return
	var k := ev as InputEventKey
	var j := ev as InputEventJoypadButton
	var code := 0
	if k != null:
		code = k.physical_keycode if k.physical_keycode != 0 else k.keycode
	# 全屏：F11 / ⌃⌘F（D1：F 让给自动漂移）
	if k != null and k.pressed and not k.echo and Desk.active and (code == KEY_F11 or (code == KEY_F and k.ctrl_pressed and k.meta_pressed)):
		_on_action("set_full:%d" % int(not Save.fullscreen))
		return
	# 桌面上 Esc 等同安卓返回键
	if k != null and k.pressed and not k.echo and (k.keycode == KEY_ESCAPE or code == KEY_ESCAPE):
		go_back()
		return
	var playing := ui.screen == "play" and (st == St.PLAY or st == St.COUNT)
	# 按住：向后看（键盘 B / 手柄右摇杆按下）
	if k != null and not k.echo and Keys.is_key(k, "look_back"):
		cam.look_back = k.pressed and playing
	if j != null and j.button_index == JOY_BUTTON_RIGHT_STICK:
		cam.look_back = j.pressed and playing
	# 游戏中的键（键位见 keys.gd，Mac 能改；手机接键盘时也生效）
	if k != null and k.pressed and not k.echo:
		if playing:
			for a in [["item", "item"], ["reset", "reset"], ["camera", "cam"], ["lights", "lights"], ["auto", "auto_toggle"], ["director", "director"],
					["shift_up", "shift_up"], ["shift_down", "shift_down"]]:
				if Keys.is_key(k, a[0]):
					_on_action(a[1])
					return
		match code:
			KEY_P:
				if ui.screen == "play" or ui.screen == "pause":
					go_back()
			KEY_ENTER, KEY_KP_ENTER:
				match ui.screen:
					"menu":
						# “退出游戏？”开着时回车只给框里的焦点按钮用（ui.gd 的导航），不在框后面开局
						if not ui.quit_modal:
							_on_action("start")
					"pause": _on_action("resume")
					"result": _on_action("restart")
	# 手柄（D2，照 UE；手机接手柄时同样生效）：A / X 手刹、RT 油门、LT 刹车、左摇杆转向（ui._read_controls）；
	# RB / LB 升降挡、Y 视角、View 复位、B 道具、十字键 ↑ 车灯 ↓ 自动漂移 → 运镜、Menu 暂停。菜单里的导航在 ui.gd
	if j != null and j.pressed:
		match j.button_index:
			JOY_BUTTON_START:
				if ui.screen == "play" or ui.screen == "pause":
					go_back()
				elif ui.screen == "menu" and not ui.quit_modal:
					_on_action("start")
			JOY_BUTTON_BACK:
				if playing:
					_on_action("reset")
			JOY_BUTTON_Y:
				if playing:
					_on_action("cam")
			JOY_BUTTON_B:
				if playing:
					_on_action("item")
			JOY_BUTTON_RIGHT_SHOULDER:
				if playing:
					_on_action("shift_up")
			JOY_BUTTON_LEFT_SHOULDER:
				if playing:
					_on_action("shift_down")
			JOY_BUTTON_DPAD_UP:
				if playing:
					_on_action("lights")
			JOY_BUTTON_DPAD_DOWN:
				if playing:
					_on_action("auto_toggle")
			JOY_BUTTON_DPAD_RIGHT:
				if playing:
					_on_action("director")

# 安卓返回键（含手势返回）/ 桌面 Esc：游戏中打开暂停菜单，各级菜单返回上一级；
# 主菜单上：Mac 弹“退出游戏？”确认框（同 UE），手机只提示，2 秒内再按一次才退出（iOS 不允许应用自己退出，没有返回键）
func go_back() -> void:
	if ui == null:
		return
	print("[APEX] 返回键：", ui.screen)
	if ui.key_capture != "":
		ui.cancel_capture()
		return
	match ui.screen:
		"replay": replay.close(self)
		"play":
			if st == St.PLAY or st == St.COUNT:
				sfx.play("SFX_UI_Click", -10.0)
				_set_paused(true)
		"pause":
			_on_action("resume")
		"tuning":
			_on_action("tune_back")
		"tune_help":
			_on_action("tune_resume")
		"settings", "help":
			_on_action("back")
		"credits":
			_on_action("back2")
		"result":
			_on_action("menu")
		"lan":
			_on_action("lan_back")
		"menu":
			if ui.quit_modal:
				ui.quit_modal = false
				return
			if Desk.active:
				ui.quit_modal = true
				return
			var now := Time.get_ticks_msec()
			if now - back_t < 2000:
				get_tree().quit()
			else:
				back_t = now
				ui.show_toast("再按一次返回键退出")

func _preview_tuning(part := -1) -> void:
	var kit: int = ui.tune_drafts[ui.tune_slot].kit
	if car.kit != kit:
		car.apply_kit(kit)
	items.fx.preview_nitro = 2.5 if part == 3 else 0.0
	fx.clear_smoke()
	if part >= 0:
		cam.tuning_view(part)
	if part == 4:
		fx.preview_smoke()

func _on_action(id: String) -> void:
	if ui.screen == "tune_help" and id != "tune_resume":
		return
	if id == "replay" and ui.screen in ["pause", "result"]:
		replay.open(self)
		return
	if ui.screen == "replay":
		replay.action(self,id)
		return
	if id == "item":
		# 跳跳车期间道具键归跳跃
		if chaos != null and st == St.PLAY and chaos.jump_key():
			return
		if st == St.PLAY and items.on and items.held != "":
			items.use()
			if Save.haptics and not testing:
				Input.vibrate_handheld(20)
		return
	var p := id.split(":")
	var v := int(p[1]) if p.size() > 1 else 0
	# 游戏中的按键动作不出点击声
	if not (p[0] in ["cam", "lights", "shift_up", "shift_down", "reset", "auto_toggle", "director"]):
		sfx.play("SFX_UI_Click", -10.0)
	match p[0]:
		"start": start_race(false)
		"auto": start_race(true)
		"auto_toggle":
			# 键盘 F / 手柄十字键 ↓（同 UE OnToggleAuto）：自动漂移中 = 接管；比赛中 = 回发车格开一局自动漂移。联机时没有
			if net_on():
				return
			if car.auto != null or auto_pending:
				_auto_takeover()
			elif st == St.PLAY or st == St.COUNT:
				start_race(true)
		"map_step":
			# 主菜单 Q / E、手柄 LB / RB 换赛道（手机点卡就载入，菜单键也一样直接载入）
			_on_action("map:%d" % posmod(Save.map + v, GameData.MAPS.size()))
		"map":
			if v != Save.map or loaded_map != v:
				Save.map = v
				ui.begin_loading(v)
				await get_tree().process_frame
				await get_tree().process_frame
				load_map(v)
				goto_menu()
				Save.store()
		"weather":
			Save.weather[Save.map] = v
			world.set_weather(v)
			lights_on = bool(world.wx["night"])
			_light_fx()
			Save.store()
		"mode":
			Save.mode = v
			Save.store()
		"assist", "set_assist":
			Save.assist = v
			car.assist = v
			Save.store()
		"set_man":
			Save.manual = v == 1
			car.manual = Save.manual
			Save.store()
		"set_mapdir":
			Save.map_heading = v == 1
			Save.store()
		"set_tab":
			ui.cancel_capture()
			ui.set_tab = v
		"set_def":
			_restore_defaults(ui.set_tab)
		"set_key":
			ui.start_capture(String(p[1]) if p.size() > 1 else "")
		"help_tab":
			ui.help_tab = v
		"pause_reset":
			# 暂停菜单“复位到赛道”：复位后继续（同 UE）
			if _can_manually_reset():
				_set_paused(false)
				if st == St.PLAY:
					reset_car()
		"res_map":
			# 结算“换赛道”：回主菜单，焦点放在赛道卡片上
			goto_menu()
			ui.nav_focus("map:%d" % Save.map)
		"quit":
			ui.quit_modal = true
		"quit_yes":
			Save.store()
			get_tree().quit()
		"quit_no":
			ui.quit_modal = false
		"lights":
			lights_on = not lights_on
			_apply_lights()
		"shift_up":
			car.shift_up()
		"shift_down":
			car.shift_down()
		"car":
			if net.joining() or net_loading or (ui.screen == "lan" and ui.lan_modal != ""):
				return
			if net.active() and (ui.screen != "lan" or net.phase() != "lobby" or net.rules().car != ""):
				return
			Save.car = posmod(Save.car + v, GameData.cars.size())
			car.set_car(Save.car, int(Save.paints[Save.car]))
			_light_fx()
			Save.store()
		"tuning":
			ui.open_tuning()
			cam.tuning_view()
		"tune_help":
			ui.screen = "tune_help"
			ui.nav_focus("tune_resume")
		"tune_resume":
			ui.screen = "tuning"
			ui.nav_focus("tune_help")
		"tune_back", "tune_save":
			if p[0] == "tune_save":
				if not ui.save_tuning(car.info):
					_preview_tuning()
					return
				car.performance = CarTune.new(car.info, Save.tune_for(car.info))
				auto_cache.clear()
			items.fx.preview_nitro = 0.0
			fx.clear_smoke()
			cam.end_tuning()
			car.apply_kit(Save.kit_for(car.info.id))
			ui.screen = "menu"
			ui.nav_focus("tuning")
		"tune_minus", "tune_plus", "tune_kit", "tune_compare", "tune_stock", "tune_undo", "tune_slot", "tune_preset", "tune_map":
			ui.edit_tuning(p[0], v)
			if p[0] in ["tune_kit", "tune_stock", "tune_undo", "tune_slot"]:
				_preview_tuning(v if p[0] == "tune_kit" else -1)
		"paint":
			Save.paints[Save.car] = v
			car.set_paint(v)
			Save.store()
		"settings":
			ui.back_to = ui.screen
			ui.screen = "settings"
		"help":
			ui.back_to = ui.screen
			ui.screen = "help"
			ui.help_tab = 0
		"back":
			ui.cancel_capture()
			ui.screen = ui.back_to
		"credits": ui.screen = "credits"
		"back2": ui.screen = "settings"
		"pause": _set_paused(true)
		"resume": _set_paused(false)
		"restart":
			if not net_on():
				start_race(false)
			elif net.is_host():
				net.host_return_lobby()
		"menu":
			if net_on():
				net_leave()
			else:
				# 一局中途回主菜单：先写纪录（同 UE ReturnToMainMenu → CommitSessionRecord）
				if st == St.PLAY or st == St.PAUSE or st == St.COUNT:
					score.bank()
					_commit_records(false)
				goto_menu()
		"reset":
			if st == St.PLAY and _can_manually_reset():
				reset_car()
		"cam": cam.cycle()
		"director":
			# 运镜开关（HUD 按钮 / V / 手柄十字键 →）：只在自动漂移中有用，状态存档
			if car.auto == null:
				return
			cam.director = not cam.director
			Save.director = cam.director
			Save.store()
		"set_steer":
			Save.steer_mode = v
			Save.store()
		"set_full":
			Save.fullscreen = v == 1
			Desk.set_fullscreen(Save.fullscreen)
			Save.store()
		"set_gas":
			Save.auto_throttle = v == 1
			Save.store()
		"set_q":
			Save.quality = v
			world.set_quality(v)
			_light_fx()
			world._petals()
			perf.setup(v)
			Save.store()
			# v2.15 极致档：能换 Forward+ 的设备写 / 删下次启动读的覆盖文件，重启生效（gfx.gd）
			if Save.persist and (Gfx.fplus_ok() or Gfx.fplus() or FileAccess.file_exists(Gfx.RENDER_CFG)):
				if Gfx.want_fplus(v >= 3 and Gfx.fplus_ok()):
					ui.show_toast("重启游戏后换成 Forward+ 渲染：反射、环境光遮蔽、软阴影" if v >= 3 else "重启游戏后回到默认渲染")
		"set_fps":
			Save.show_fps = v == 1
			Save.store()
		"set_mfx":
			# G7：iOS MetalFX 空间超分（这一行只在 Gfx.metalfx_ok() 时显示）
			Save.metalfx = v == 1 and Ui.metalfx_ok()
			Ui.set_metalfx(Save.metalfx)
			perf.apply()
			Save.store()
		"set_snd":
			# 旧的声音开关 = 主音量 0 / 100
			Save.vol_master = 1.0 if v == 1 else 0.0
			apply_audio()
			Save.store()
		"watch_prev", "watch_next":
			_watch(-1 if id == "watch_prev" else 1)
		"watch_camera":
			cam.watch_mode = (cam.watch_mode + 1) % 3
			cam.snap()
		"watch_auto":
			watch_auto = not watch_auto
		"lan_rules":
			ui.rule_page = v
		"lan_tune":
			if p.size() == 3:
				_select_room_tune(v, int(p[2]))
		"rule_more", "rule_less":
			ui.lan_show(net.host_change_rule(v, 1 if p[0] == "rule_more" else -1))
		"lan", "lan_back", "lan_join", "lan_create", "lan_c_ok", "lan_c_cancel", "lan_c_mode", "lan_c_map", "lan_c_weather", "lan_c_items", "lan_name", "lan_ip", "lan_text_ok", "lan_text_cancel", "lan_msg_ok", "lan_start", "lan_leave", "lan_map", "lan_mode", "lan_weather", "lan_items", "lan_return", "lan_join_cancel", "lan_tab", "lan_code", "lan_c_priv", "lan_c_chaos", "lan_chaos", "lan_boundary", "lan_join_approve", "lan_join_refuse":
			_lan_action(p[0], v)
		"set_hap":
			Save.haptics = v == 1
			Save.store()
		# 联网更新（主菜单横幅、设置页）
		"upd_check":
			upd.check(true)
		"upd_go":
			upd.start()
		"upd_restart":
			if upd.can_restart():
				upd.restart()
			else:
				ui.show_toast("请完全关闭游戏（从后台划掉）再打开，新版本就生效了")
		"upd_full":
			var u := upd.full_url()
			if u != "" and OS.get_name() != "iOS":
				OS.shell_open(u)
			else:
				ui.show_toast("新版本要重新安装：请用电脑下载新的 IPA 重新签名安装")

# 设置“恢复本页默认”（同 UE RestoreDefaults）：0 画面 1 操控 2 声音 3 按键
func _restore_defaults(tab: int) -> void:
	match tab:
		0:
			if Save.quality != 1:
				_on_action("set_q:1")
			Save.show_fps = false
			Save.map_heading = false
			if Save.metalfx:
				_on_action("set_mfx:0")
			if Desk.active and not Save.fullscreen:
				_on_action("set_full:1")
		1:
			Save.assist = 0
			car.assist = 0
			Save.manual = false
			car.manual = false
			Save.fov_off = 0.0
			cam.fov_off = 0.0
			Save.auto_throttle = false
			if not Desk.active:
				Save.steer_mode = 0
				Save.steer_sens = 1.0
				Save.haptics = true
		2:
			Save.vol_master = 1.0
			Save.vol_engine = 1.0
			Save.vol_tire = 1.0
			Save.vol_sfx = 1.0
			apply_audio()
		3:
			ui.cancel_capture()
			Keys.reset_all()
			Save.keys = {}
			ui.show_toast("已恢复默认键位", 2.5)
	Save.store()

# ------------------------------------------------------------------ 局域网联机（协议见 UE 工程 Tools/net/LAN_PROTOCOL.md，和 Windows / Mac 互通）
var net: Net
var watch_slot := -1
var watch_auto := true
var watch_switch_at := 0.0
var watch_ranks := {}

func _stop_watch() -> void:
	if cam != null:
		if is_instance_valid(cam.spectator):
			cam.snap()
		cam.spectator = null
		cam.watch_mode = 0
	watch_slot = -1
	watch_auto = true
	watch_switch_at = 0.0
	watch_ranks.clear()

func _watch(direction := 0) -> void:
	var slots: Array[int] = []
	var action := -1
	for player in net.room.get("players", []):
		var slot := int(player["slot"])
		var other: Puppet = puppets.get(slot)
		if not is_instance_valid(other) or not other.visible or player.get("spectator", false) or int(player.get("finish_ms", -1)) >= 0:
			continue
		slots.append(slot)
		var rank := int(player.get("rank", 0))
		if (rank > 0 and int(watch_ranks.get(slot, 0)) > rank) or (other.fx & (4 | Car.FX_COLLISION)) != 0:
			action = slot
		watch_ranks[slot] = rank
	if slots.is_empty():
		_stop_watch()
		return
	slots.sort()
	var current := slots.find(watch_slot)
	var target := slots[0] if current == -1 else watch_slot
	if direction != 0 and current != -1:
		watch_auto = false
		target = slots[posmod(current + direction, slots.size())]
	elif watch_auto and Net.now() >= watch_switch_at and action >= 0:
		target = action
	if cam.spectator != puppets[target]:
		watch_switch_at = Net.now() + 3.0
		cam.spectator = puppets[target]
		cam.snap()
	watch_slot = target

func watch_title() -> String:
	var other: Puppet = puppets.get(watch_slot)
	if not is_instance_valid(other):
		return "等待车手画面"
	var status := ""
	var effects := ["氮气", "护盾", "受击", "加速", "无敌星", "幽灵", "碰撞"]
	for i in effects.size():
		if (other.fx & (1 << i)) != 0:
			status += "  " + effects[i]
	return "%s   第 %d 名   %.0f km/h%s" % [other.name_tag, int(watch_ranks.get(watch_slot, 0)), other.vel.length() * 3.6, status]

var puppets := {}
var net_was := false
var net_placed := false
var net_ready_frame := 0
var net_run := false
var net_done := false
var net_race := -1
var net_seen := ""
var net_loading := false
var ghost_until := 0.0
# 随机效果（联机，房主决定一切，见 tools/net/CHAOS_EFFECTS.md）。Chaos 节点（chaos.gd）在 _ready 里建好：announce(e) / clear_all() / tick(dt) / hud_state() / jump_key()。
# e = Net 收到的 EFFECT（房主本机也走同一条路）加上 "at"（本地生效时刻，Net.now() 时钟）；tick 在 _physics_process 里每帧调；
# 结算 / 回大厅 / 换局加载（_tick_net）、自己冲线（_net_finish）、离开房间（_net_cleanup）时 clear_all
var chaos = null
var chaos_log: Array = []      # 收到的效果（测试看）

func _chaos_announce(e: Dictionary) -> void:
	chaos_log.append(e)
	print("[CHAOS] n=%d %s to=%s dur=%s %.2f 秒后生效" % [int(e.get("n", -1)), String(e.get("id", "")), str(e.get("to", [])), str(e.get("dur", 0)),
		float(e.get("at", 0.0)) - Net.now()])
	if chaos != null:
		chaos.announce(e)

func _chaos_clear() -> void:
	if chaos != null:
		chaos.clear_all()

# --chaostest：50 个效果逐个加到本机车上量（chaos.gd 末尾的 run_test）；--chaosshots=目录 另存每个画面效果的截图
func _chaostest() -> void:
	await get_tree().process_frame
	await Chaos.run_test(self)
	get_tree().quit(0 if Chaos.test_fails == 0 else 1)

# --itemtest：25 个道具逐个离线测（item_test.gd 的 run，规格13 §1.5）
func _itemtest() -> void:
	await get_tree().process_frame
	await ItemTest.run(self)
	get_tree().quit(0 if ItemTest.fails == 0 else 1)

# 单机一局进行中（测试脚本看）
func playing() -> bool:
	return st == St.PLAY

# --guardtest=ref_speed|ref_tp|ref_lap|dilation|shadow|record：本机裁判 / 游戏时间完整性 / 加密影子 / 纪录（guard_test.gd，规格13 §3.6）
func _guardtest(case: String) -> void:
	await get_tree().process_frame
	await GuardTest.run(self, case)
	get_tree().quit(0 if GuardTest.fails == 0 else 1)

# --cartest：逐车直线测试（car_test.gd，规格13 §5）：0-100、0-200、末速打印成表
func _cartest() -> void:
	await get_tree().process_frame
	await CarTest.run(self)
	get_tree().quit(0 if CarTest.fails == 0 else 1)

# --racetest：规格14 §1.15 的检查点 / 计圈 / 进度 / 复位 / 出界 / 落水 / 越野 / 挪车 / 反作弊测试（race_test.gd），最后一行 RACETEST PASS|FAIL
func _racetest() -> void:
	await get_tree().process_frame
	await RaceTest.run(self)
	get_tree().quit(0 if RaceTest.fails == 0 else 1)

# --relaysmoke：连线上中转（wss://8.148.152.154/apexdrift/ws，正常校验证书、用 Godot 自带的 CA），只做 HELLO → WELCOME 就断开，
# 不建房、不开 UDP。看 Godot 自带的 CA 认不认这张 Let's Encrypt 的 IP 证书（短期证书可能挂在新的根证书下）。最后一行 RELAYSMOKE PASS|FAIL
func _relaysmoke() -> void:
	await get_tree().process_frame
	RelayLink.url_override = ""
	var l := RelayLink.new()
	l.use_udp = false
	l.start("smoke", "ci", Net.PROTO, Net.CONTENT)
	var t0 := Time.get_ticks_msec()
	var ok := false
	while Time.get_ticks_msec() - t0 < 20000:
		await get_tree().process_frame
		l.poll()
		if l.is_ready():
			ok = true
			break
		if l.state == "dead":
			break
	var why := ""
	if ok:
		why = "%s：WELCOME 收到（证书校验通过），用时 %d ms，max_data %d，max_udp %d" % [l.url, Time.get_ticks_msec() - t0, l.max_data, l.max_udp]
	else:
		why = "%s：没连上（状态 %s，连接失败 %d 次）：证书校验没过（Godot 自带的 CA 不认）或网络不通" % [l.url, l.state, int(l.stats.get("connect_fail", 0))]
	l.close()
	for _i in 60:
		await get_tree().process_frame
		l.poll()
		if l.state == "dead":
			break
	print("RELAYSMOKE %s %s" % ["PASS" if ok else "FAIL", why])
	get_tree().quit(0 if ok else 1)

func net_on() -> bool:
	return net != null and net.active()

func _net_profile(index := -1) -> void:
	if Save.net_name == "":
		Save.net_name = "车手%03d" % randi_range(100, 999)
		Save.store()
	if index < 0:
		index = Save.car
	var id := String(GameData.cars[index].id)
	net.set_profile(Save.net_name, id, int(Save.paints[index]), Save.kit_for(id), Save.tune_for(GameData.cars[index]))

func _lan_action(id: String, v: int) -> void:
	match id:
		"lan":
			_net_profile()
			if not net.active() and not net.joining():
				if ui.lan_tab == 1:
					net.relay_browse()
				else:
					net.start_browse()
			ui.lan_modal = ""
			ui.screen = "lan"
		"lan_tab":
			# 局域网 / 联网房间（经服务器中转）：只在列表界面切换
			if not net.active() and not net.joining() and v != ui.lan_tab:
				ui.lan_tab = v
				ui.lan_pending = ""
				if v == 1:
					net.relay_browse()
				else:
					net.start_browse()
		"lan_back":
			if ui.lan_modal != "":
				ui.lan_close_modal()
			elif net.joining():
				net.leave()
				net.browse_again()
			elif net.active():
				net_leave()
			else:
				net.stop_browse()
				net.relay_stop_browse()
				ui.screen = "menu"
		"lan_join":
			if ui.lan_tab == 1:
				if v >= 0 and v < net.relay_rooms.size():
					var rr: Dictionary = net.relay_rooms[v]
					if int(rr.get("players", 0)) >= int(rr.get("max", 8)):
						ui.lan_show("房间已满（最多 8 人）")
					elif bool(rr.get("lock", false)):
						ui.lan_show("房间正在比赛，等这一局结束再加入")
					else:
						_net_profile()
						net.relay_join(String(rr.get("code", "")), rr)
			elif v >= 0 and v < net.rooms.size():
				var r: Dictionary = net.rooms[v]
				if String(r.get("c", "")) != Net.CONTENT:
					ui.lan_show("对方的游戏版本不同，不能一起玩（两边更新到同一版本）")
				elif int(r.get("players", 0)) >= int(r.get("max", 8)):
					ui.lan_show("房间已满（最多 8 人）")
				elif bool(r.get("lock", false)):
					ui.lan_show("房间正在比赛，等这一局结束再加入")
				else:
					_net_profile()
					net.join(r)
		"lan_join_cancel":
			net.leave()
			net.browse_again()
		"lan_create":
			# 本机自检发现修改：不能建房 / 加入（Net.host / join 也会拒绝）
			if Guard.tampered != "":
				ui.lan_show(Guard.TAMPER_TEXT)
				return
			ui.lan_c = {"map": Save.map, "free": GameData.MAPS[Save.map]["id"] == "TrainingPark", "weather": int(Save.weather[Save.map]), "items": true,
				"private": false, "chaos": false}
			ui.lan_modal = "create"
		"lan_c_items":
			ui.lan_c["items"] = v == 1
		"lan_c_priv":
			ui.lan_c["private"] = v == 1
		"lan_c_chaos":
			ui.lan_c["chaos"] = v == 1
		"lan_code":
			ui.lan_text("code", "")
		"lan_c_mode":
			ui.lan_c["free"] = v == 1
			if v == 0 and GameData.MAPS[int(ui.lan_c["map"])]["id"] == "TrainingPark":
				ui.lan_c["map"] = 0
		"lan_c_map":
			ui.lan_c["map"] = v
			if GameData.MAPS[v]["id"] == "TrainingPark":
				ui.lan_c["free"] = true
		"lan_c_weather":
			ui.lan_c["weather"] = v
		"lan_c_cancel":
			ui.lan_modal = ""
		"lan_c_ok":
			ui.lan_modal = ""
			_net_profile()
			var c_map := String(GameData.MAPS[int(ui.lan_c["map"])]["id"])
			var c_mode := "free" if ui.lan_c["free"] else "race"
			var c_ok := false
			var c_chaos := bool(ui.lan_c.get("chaos", false))
			if ui.lan_tab == 1:
				c_ok = net.relay_host("", c_map, c_mode, int(ui.lan_c["weather"]), bool(ui.lan_c.get("items", true)), bool(ui.lan_c.get("private", false)), c_chaos)
			else:
				c_ok = net.host("", c_map, c_mode, int(ui.lan_c["weather"]), bool(ui.lan_c.get("items", true)), c_chaos)
			if not c_ok:
				ui.lan_show(net.take_end_reason())
		"lan_name":
			ui.lan_text("name", Save.net_name)
		"lan_ip":
			ui.lan_text("ip", "")
		"lan_text_cancel":
			ui.lan_close_modal()
		"lan_text_ok":
			var txt := ui.lan_text_value().strip_edges()
			var kind := ui.lan_text_kind
			ui.lan_close_modal()
			if kind == "name":
				if txt != "":
					Save.net_name = txt.substr(0, 16)
					Save.store()
					_net_profile()
			elif kind == "code":
				# 联网房间号：4 位，不分大小写（私密房间不在列表里，只能这样进）
				var code := RelayLink.clean_code(txt)
				if code == "":
					if txt != "":
						ui.lan_show("房间号是 4 位字母或数字，例如 K7QX（房主的房间界面上有显示）")
				else:
					_net_profile()
					net.relay_join(code)
			elif txt != "":
				if not net.add_manual(txt):
					ui.lan_show("地址格式不对：例如 192.168.1.23")
				else:
					ui.lan_pending = txt.get_slice(":", 0)
					ui.lan_pending_t = Net.now()
		"lan_msg_ok":
			ui.lan_modal = ""
		"lan_start":
			if net.is_host():
				net.host_start()
			else:
				net.set_ready(not bool(net.local["ready"]))
		"lan_leave":
			net_leave()
		"lan_map", "lan_mode", "lan_weather":
			if net.is_host():
				var free: bool = net.room["mode"] == "free"
				var mi := GameData.map_index(String(net.room["map"]))
				var w := int(net.room["weather"])
				if id == "lan_mode":
					free = not free
				elif id == "lan_weather":
					w = v
				else:
					for _k in GameData.MAPS.size():
						mi = posmod(mi + (1 if v >= 0 else -1), GameData.MAPS.size())
						if free or GameData.MAPS[mi]["id"] != "TrainingPark":
							break
				if not free and GameData.MAPS[mi]["id"] == "TrainingPark":
					mi = 0
				net.host_config(String(GameData.MAPS[mi]["id"]), "free" if free else "race", w)
		"lan_items":
			if net.is_host():
				net.host_config(String(net.room["map"]), String(net.room["mode"]), int(net.room["weather"]), 0 if bool(net.room.get("items", false)) else 1)
		"lan_chaos":
			if net.is_host():
				net.host_config(String(net.room["map"]), String(net.room["mode"]), int(net.room["weather"]), -1, 0 if bool(net.room.get("chaos", false)) else 1)
		"lan_boundary":
			net.set_boundary_lock(not bool(net.room.get("boundary_lock", false)))
		"lan_join_approve", "lan_join_refuse":
			net.resolve_join(id == "lan_join_approve")
		"lan_return":
			if net.is_host():
				net.host_return_lobby()

# 离开房间（房主 = 关房），回联机列表（局域网 / 联网房间，哪来回哪）
func net_leave() -> void:
	net.leave()
	_net_cleanup()
	goto_menu()
	net.browse_again()
	ui.screen = "lan"

# 随机车型要等开赛才知道，届时读取对应车辆已启用的方案。
func lobby_car() -> int:
	if not net.active() or net.phase() != "lobby":
		return -1
	var rule := String(net.rules().car)
	return Save.car if rule.is_empty() else GameData.car_index(rule)

func _select_room_tune(index: int, slot: int) -> void:
	if ui.screen != "lan" or ui.lan_modal != "" or net_loading:
		return
	# 房主可能在触摸按下和松开之间更改车型。只操作按下时显示的那辆车。
	if index < 0 or index != lobby_car() or slot < 0 or slot >= CarTune.SLOTS.size():
		return
	var factory: Dictionary = GameData.cars[index]
	if Save.tuning_slot(factory.id) == slot:
		return
	if not Save.save_tuning_set(factory, Save.tuning_set_for(factory), slot):
		ui.lan_show("方案切换失败，请检查存储空间后重试")
		return
	auto_cache.clear()
	_apply_car_setup(index)
	_net_profile()

# 展示车和参赛车共用车库的外观、性能。个人资料只在实际参赛时上报分配的车型。
func _apply_car_setup(index: int) -> void:
	var info: Dictionary = GameData.cars[index]
	var paint := int(Save.paints[index])
	if car.info.get("id") != info.id:
		car.set_car(index, paint)
	else:
		if car.paint_i != paint:
			car.set_paint(paint)
		var kit := Save.kit_for(info.id)
		if car.kit != kit:
			car.apply_kit(kit)
		car.performance = CarTune.new(info, Save.tune_for(info))
	_apply_lights()

func _restore_room_car() -> void:
	if world != null and loaded_map >= 0 and loaded_map < Save.weather.size() and (world.blend_sample >= 0 or world.weather_i != int(Save.weather[loaded_map])):
		world.set_weather(int(Save.weather[loaded_map]))
		lights_on = bool(world.wx.night)
		_light_fx()
	if car == null:
		return
	car.room_gravity = 1.0
	car.gravity_scale = 1.0
	var display := lobby_car()
	_apply_car_setup(Save.car if display < 0 else display)
	_net_profile()

func _net_cleanup() -> void:
	replay.close(self)
	_stop_watch()
	if cam != null:
		cam.car = car
	for s in puppets:
		puppets[s].queue_free()
	puppets.clear()
	items.stop()
	net_was = false
	net_placed = false
	net_run = false
	net_done = false
	net_race = -1
	net_seen = ""
	Engine.time_scale = 1.0
	Guard.lap_reset()
	_chaos_clear()
	_restore_room_car()

var _guard_told := false

func _tick_net(dt: float) -> void:
	# 本机自检的提示（主菜单上提示一次；联机界面底部一直显示，见 ui.lan_banners）
	if ui.screen == "menu" and ui.toast_t > maxf(2.0, ui.toast_dur):
		if Guard.save_reset:
			Guard.save_reset = false
			ui.show_toast(Guard.SAVE_RESET_TEXT)
		elif Guard.tampered != "" and not _guard_told:
			_guard_told = true
			ui.show_toast(Guard.TAMPER_TEXT)
	# 反作弊踢人等通知：比赛中在 HUD 上提示，房间 / 等待界面上显示一条横幅
	while not net.notices.is_empty():
		var nt := String(net.notices.pop_front())
		if ui.screen == "play":
			ui.hud_notice(nt)
		else:
			ui.lan_notice_show(nt)
	var why := net.take_end_reason()
	if why != "":
		_net_cleanup()
		goto_menu()
		if net.end_to_menu:
			# 房主自查发现异常、关了房间（规格13 §4.1）：回主菜单提示
			net.end_to_menu = false
			net.stop_browse()
			net.relay_stop_browse()
			ui.show_toast(why, 6.0)
			print("[LAN] ", why)
			return
		ui.screen = "lan"
		ui.lan_show(why)
		net.browse_again()
		return
	if not net.active():
		if net_was or puppets.size() > 0:
			_net_cleanup()
			goto_menu()
			ui.screen = "lan"
		return
	if not net_was:
		net_was = true
		net_seen = ""
		net_race = -1
	var ph := net.phase()
	var room: Dictionary = net.room
	if watch_slot >= 0 and (ph in ["results", "lobby", "loading"] or not (net.spectating_round() or net_done)):
		_stop_watch()
	while not net.effects_in.is_empty():
		_chaos_announce(net.effects_in.pop_front())
	# 结算 / 回大厅 / 换局加载：所有效果立刻结束
	if chaos != null and ph != net_seen and (ph == "results" or ph == "lobby" or ph == "loading"):
		chaos.clear_all()
	if ph != "lobby" and net.race_id != net_race:
		net_race = net.race_id
		net_placed = false
		net_run = false
		net_done = false
		net.clear_result()
		net.set_loaded("")
	if ph == "lobby":
		if net_seen != "lobby" and net_seen != "":
			_net_enter_room()
		else:
			var display := lobby_car()
			if display < 0:
				display = Save.car
			if car.info.id != GameData.cars[display].id:
				_apply_car_setup(display)
			_net_profile()
	elif not net_loading:
		var mi := GameData.map_index(String(room.get("map", "")), -1)
		if mi < 0:
			net_leave()
			ui.lan_show("当前版本没有房间所用的地图，请更新游戏")
			return
		if mi != loaded_map:
			_net_load(mi)
			net_seen = ph
			return
		var w := clampi(int(room.get("weather", 0)), 0, 2)
		if ph != "results":
			var cycle: bool = net.rules().sky == 2 and ph in ["race", "free"]
			var elapsed := maxf(0.0, Net.now() - net.go_time) if cycle else 0.0
			var previous := world.weather_i
			if world.room_weather(w, elapsed):
				# 渐变结束也会刷新特效，只有切换天气档位时才重设手动车灯。
				if previous != world.weather_i:
					lights_on = bool(world.wx.night)
				_light_fx()
			fx.wet = world.wx.wet
		if not net_placed:
			var config := net.rules()
			var index := Save.car
			if config.car != "" and not net.spectating_round():
				var me := net._player(net.slot)
				if me.is_empty():
					return
				index = GameData.car_index(me.car, Save.car)
			goto_menu()
			_apply_car_setup(index)
			_net_profile(index)
			car.room_gravity = Net.Rules.GRAVITY[config.gravity]
			car.gravity_scale = car.room_gravity
			_net_place(net.slot)
			net_placed = true
			# 首次绘制赛道、道具及对手时可能编译管线。先让渲染线程处理两帧，再通知房主。
			net_ready_frame = Engine.get_process_frames() + 2
			ui.screen = "lanwait"
		if net.local.loaded == "" and (ph != "loading" or Engine.get_process_frames() >= net_ready_frame):
			net.set_loaded(String(room["map"]))
		if net.spectating_round():
			car.locked = true
			ui.screen = "lanwait"
			net_seen = ph
			_update_puppets(dt, true, true)
			if ph == "race" and net.items_on():
				items.consume_net(true)
			if ph != "results":
				_watch()
			return
		match ph:
			"countdown", "race":
				if not net_run:
					_net_begin(true)
				if (st == St.COUNT or st == St.PAUSE) and count > 0.0:
					count = maxf(0.0, net.go_time - Net.now())
			"free":
				if not net_run:
					_net_begin(false)
			"results":
				if net_run and not net_done:
					replay.close(self)
					net_done = true
					st = St.RESULT
					car.locked = true
					ui.screen = "lanwait"
	net_seen = ph
	# 反作弊要的赛道长（竞速、地图加载好了才给；自由驾驶 0 = 不查进度 / 成绩）：进度检查 L_route、成绩下限 L_min（规格14 §1.12）；
	# 房主核对 pick 要的 12 个道具箱位置
	var race_mode: bool = String(room.get("mode", "")) == "race"
	net.track_len = route_m() if (net_placed and race_mode and not free_map() and world.track != null) else 0.0
	net.track_min = route_min() if net.track_len > 0.0 else 0.0
	if net.is_host() and net.items_on() and net_placed and net.item_boxes.is_empty() and (ph == "countdown" or ph == "race"):
		net.set_item_boxes(Items.box_points(world.track))
	# 本地车上报
	var ghost := st == St.COUNT or st == St.PAUSE or st == St.MENU or Net.now() < ghost_until or net_done
	# 道具：竞速且房主开了道具时，加载时预热，倒计时到冲线期间更新
	var want_items := net.items_on() and net_placed and not net_done and ph in ["loading", "countdown", "race"]
	if want_items and not items.on:
		items.start(world.track)
	elif not want_items and items.on:
		items.stop(net_done and ph == "race")
	if items.on and ph != "loading":
		items.tick(dt, ghost or st != St.PLAY)
	elif net_done and ph == "race" and net.items_on():
		items.consume_net(true)
	if net_placed and ph != "lobby":
		var fl := 0
		if ghost:
			fl |= Net.F_GHOST
		if car.head_l != null and car.head_l.visible:
			fl |= Net.F_LIGHTS
		if car.in_brake > 0.1 or car.in_hand:
			fl |= Net.F_BRAKE
		if car.in_hand:
			fl |= Net.F_HAND
		if car.skid > 0.25 and car.kmh > 12.0:
			fl |= Net.F_SMOKE
		if car.reverse:
			fl |= Net.F_REVERSE
		if net_done:
			fl |= Net.F_FINISHED
		if car.grounded >= 2:
			fl |= Net.F_GROUNDED
		var racing: bool = race_mode and net_run
		# 圈数的内存核对（只会 +1 或回到 1）；比赛进度（规格14 §1.5 路线米，倒计时里就按检查点算）冲线后固定为 圈数 × L_route：
		# 房主按“报冲线时进度不到 3 圈 − 300 米”会判成绩不可能
		var dist := 0.0
		if racing:
			Guard.check_lap(score.lap)
			score.race_check(world.track, car, free_map())
			dist = score.progress_m(world.track)
			if score.finished or net_done:
				dist = maxf(dist, float(maxi(score.laps_total, 1)) * score.route_len(world.track))
		else:
			Guard.lap_reset()
		net.submit_car(car.global_position, car.global_transform.basis, car.visual_vel(), car.angular_velocity.y, {"flags": fl, "steer": rad_to_deg(car.steer_vis),
			"thr": car.in_throttle, "rpm": car.rpm, "gear": -1 if car.reverse else car.gear, "lap": score.lap if racing else 0,
			"dist": dist, "skid": car.skid, "fx": car.fx_bits()})
	# 幽灵道具（第 59 字节 bit5）期间、瞬移 / 时光弹刚换了位置：本机不和任何人的车碰撞（不发联机幽灵位）
	_update_puppets(dt, ph != "lobby" and net_placed, ghost or car.ghost_t > 0.0 or Net.now() < items.no_bump_until)
	if net_done and ph == "race":
		_watch()

func _net_load(mi: int) -> void:
	net_loading = true
	var room_id := int(net.room.get("room", -1))
	var race_id := net.race_id
	net.set_loaded("")
	for s in puppets:
		puppets[s].queue_free()
	puppets.clear()
	ui.begin_loading(mi)
	await get_tree().process_frame
	await get_tree().process_frame
	net_loading = false
	if not net.active() or net.phase() == "lobby" or net.race_id != race_id or int(net.room.get("room", -1)) != room_id:
		return
	Save.map = mi
	load_map(mi)

func _net_enter_room() -> void:
	# 一局结束（房主返回房间）：车回展示位，界面回房间
	for s in puppets:
		puppets[s].queue_free()
	puppets.clear()
	items.stop()
	_restore_room_car()
	net_placed = false
	net_run = false
	net_done = false
	goto_menu()
	net.set_ready(false)
	net.set_loaded("")
	ui.screen = "lan"

# 发车位（和 UE 的 NetGridTransform 同一规则，见协议“发车位”）
func _net_place(slot_i: int) -> void:
	area.clear_return_point()
	slot_i = clampi(slot_i, 0, Net.MAX_PLAYERS - 1)
	var s: Array = world.meta["start"]
	var start := Vector3(s[0], s[1], s[2])
	var yaw := float(world.meta["start_yaw"])
	var pos: Vector3
	if not free_map():
		var tr := world.track
		tr.query(start, -1)
		var row := slot_i / 2
		var side := -1.0 if slot_i % 2 == 0 else 1.0
		var back := 6.0 + row * 8.0 + (slot_i % 2) * 4.0
		var ss := fposmod(tr.q_s - back, tr.length)
		pos = tr.point(ss, side * 2.4)
		tr.query(pos, -1)
		yaw = atan2(tr.q_dir.y, tr.q_dir.x)
	else:
		var fwd := Vector3(cos(yaw), 0, sin(yaw))
		var right := Vector3(-sin(yaw), 0, cos(yaw))
		pos = start + right * ((slot_i % 4) - 1.5) * 5.0 - fwd * (slot_i / 4) * 9.0
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3(0, 30, 0), pos - Vector3(0, 60, 0), 1)
	var h := get_world_3d().direct_space_state.intersect_ray(q)
	if not h.is_empty():
		pos.y = h.position.y
	car.teleport(pos + Vector3(0, 0.06, 0), yaw)
	cam.snap()
	ghost_until = Net.now() + 3.0

func _net_begin(race: bool) -> void:
	training.clear()
	replay.close(self)
	replay.reset()
	net_run = true
	net_done = false
	ui.screen = "play"
	cam.orbit = false
	cam.director = false
	Engine.time_scale = 1.0
	if world.dyn_bodies.size() > 0:
		_reset_props()
	fx.clear()
	if trees != null:
		trees.restore_all()
	score.reset()
	score.laps_total = int(net.room.get("laps", 3)) if race else 0
	# HUD 按模式显示（联机竞速 = 三圈竞速，自由驾驶 = 自由漂移，同 UE）
	cur_mode = 2 if race else 0
	auto_session = false
	cam.look_back = false
	car.assist = Save.assist
	car.manual = Save.manual
	ui.touches.clear()
	ui.hint_t = 0.0
	sfx.set_engine(Save.sound)
	var c := maxf(0.0, net.go_time - Net.now()) if race else 0.0
	if c > 0.0:
		st = St.COUNT
		count = c
		last_count = 4
		car.locked = true
	else:
		st = St.PLAY
		count = 0.0
		car.locked = false
		ghost_until = Net.now() + 3.0

func _net_finish() -> void:
	replay.close(self)
	net_done = true
	# 自己冲线：身上的效果立刻结束
	_chaos_clear()
	score.bank()
	st = St.RESULT
	car.locked = true
	# 名次按真实经过的时间（暂停也算在内）
	net.set_finish(maxi(0, roundi((Net.now() - net.go_time) * 1000.0)), roundi(score.best_lap * 1000.0) if score.best_lap > 0.0 else -1, score.total)
	ui.screen = "lanwait"

func _update_puppets(dt: float, show: bool, local_ghost: bool) -> void:
	var want := {}
	if show:
		for p in net.room.get("players", []):
			if not p.get("spectator", false) and int(p["slot"]) != net.slot and String(p.get("loaded", "")) == String(net.room.get("map", "")):
				want[int(p["slot"])] = p
	for s in puppets.keys():
		if not want.has(s):
			puppets[s].queue_free()
			puppets.erase(s)
	var t := Net.now()
	for s in want:
		var smp := net.sample(s, t)
		if smp.is_empty():
			if puppets.has(s):
				puppets[s].visible = false
			continue
		if not puppets.has(s):
			var pp := Puppet.new()
			pp.slot = s
			add_child(pp)
			pp.bumped.connect(_on_bump)
			puppets[s] = pp
		var pz: Puppet = puppets[s]
		pz.set_car(String(want[s].get("car", "HeroCar")), int(want[s].get("paint", 0)), int(want[s].get("kit", 0)))
		pz.name_tag = String(want[s].get("name", ""))
		# 对方带联机幽灵位（第 1 字节 bit0）或幽灵道具位（第 59 字节 bit5）：关掉和他的碰撞
		var rec: Dictionary = smp["rec"]
		pz.apply(smp, dt, net.rules().solid and not local_ghost and (int(rec["flags"]) & Net.F_GHOST) == 0 and (int(rec.get("fx", 0)) & 32) == 0)
		pz.update_contact(world, cam, int(rec.flags))

		pz.smoke_wait -= dt
		if (int(rec.flags) & Net.F_SMOKE) and pz.smoke_wait <= 0.0 and fx.amount > 0.0:
			var dist_sq := cam.global_position.distance_squared_to(pz.global_position)
			if dist_sq > 160.0 * 160.0 or cam.is_position_behind(pz.global_position):
				pz.smoke_wait = 0.2
				continue
			pz.smoke_wait = (0.15 if dist_sq > 50.0 * 50.0 else 0.07) / fx.amount
			fx.puff(pz.global_transform * Vector3(-1.5, 0.12, 0), pz.vel * 0.15, 0.85, 1.2, 0.36, Car.KIT_COLORS[pz.kit >> 8])

func _on_bump(strength: float, pos: Vector3) -> void:
	car.record_impact(pos, strength)
	car.bump_launch(strength, pos)     # 高速互撞起飞（规格 §3）
	sfx.play("SFX_Impact_Heavy" if strength > 6.0 else "SFX_Impact_Graze", clampf(-14.0 + strength, -14.0, 0.0))
	if strength > 4.0:
		fx.burst(pos, strength * 0.5)
		cam.kick(clampf(strength * 0.05, 0.0, 0.6))
	if Save.haptics and strength > 2.0 and not testing:
		Input.vibrate_handheld(int(clampf(15.0 + strength * 4.0, 15.0, 60.0)))

# ------------------------------------------------------------------ 自动测试（CI，无界面）
var fails := 0

func _ck(ok: bool, msg: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + msg)
	if not ok:
		fails += 1

func ticks(n: int) -> void:
	for i in n:
		await get_tree().physics_frame

func hold(sec: float, th: float, br: float, steer: float, hand: bool) -> void:
	car.in_throttle = th
	car.in_brake = br
	car.in_steer = steer
	car.in_hand = hand
	await ticks(int(sec * 120.0))

# 测试用：全油门沿赛道开 sec 秒（对着赛道方向、往中线拉，和 physics_tests 的正常线同一套转向）
func _drive_track(sec: float) -> void:
	var tr: Track = world.track
	var hint := -1
	for i in int(sec * 120.0):
		tr.query(car.global_position, hint)
		hint = tr.q_i
		var e := wrapf(atan2(tr.q_dir.y, tr.q_dir.x) - car.heading(), -PI, PI)
		car.in_steer = clampf(rad_to_deg(e) / 10.0 - tr.q_lat * 0.25, -1.0, 1.0)
		car.in_throttle = 1.0
		car.in_brake = 0.0
		car.in_hand = false
		await get_tree().physics_frame
	car.in_steer = 0.0

# 测试用：这一帧沿赛道定速开（转向同 _drive_track；移动版给油没有风阻，按目标车速给油 / 收油 / 刹车），每帧调一次
func _cruise_track(v: float) -> void:
	var tr: Track = world.track
	tr.query(car.global_position, -1)
	var e := wrapf(atan2(tr.q_dir.y, tr.q_dir.x) - car.heading(), -PI, PI)
	car.in_steer = clampf(rad_to_deg(e) / 10.0 - tr.q_lat * 0.25, -1.0, 1.0)
	var sp := car.linear_velocity.length()
	car.in_throttle = 1.0 if sp < v - 1.0 else (0.3 if sp < v + 1.0 else 0.0)
	car.in_brake = 1.0 if sp > v + 3.0 else 0.0
	car.in_hand = false

func _moved_report(tag: String) -> void:
	for i in world.dyn_bodies.size():
		var d := world.dyn_bodies[i].global_position.distance_to(world.dyn_home[i].origin)
		if d > 1.0:
			print("  [道具] %s 第 %d 个 原位 %s 现在 %s 车在 %s" % [tag, i, str(world.dyn_home[i].origin), str(world.dyn_bodies[i].global_position), str(car.global_position)])

# ---- 拟真档测试工具：按住一组输入跑若干帧，记录侧滑、车头相对行进方向的累计转角、离地高度
var _mxb := 0.0
var _pa := 0.0
var _pp := 0.0
var _pk := 0.0
var _pabs := 0.0
var _ymax := -1e9
var _upmin := 1.0
var spins_seen := 0
var impacts_seen := 0
var sim_p0 := Vector3(-290, 0.1, -345)    # 训练场平地，朝 +X 前方几百米没有坡道

func _trk_reset() -> void:
	_mxb = 0.0
	_pa = 0.0
	_pp = -car.beta
	_pk = 0.0
	_pabs = 0.0
	_ymax = -1e9
	_upmin = 1.0

func _run(sec: float, th: float, br: float, steer: float, hand: bool, cruise := 0.0) -> void:
	for i in maxi(1, int(round(sec * 120.0))):
		car.in_throttle = clampf((cruise - car.kmh) / 8.0, 0.0, th) if cruise > 0.0 else th
		car.in_brake = br
		car.in_steer = steer
		car.in_hand = hand
		await get_tree().physics_frame
		if car.kmh > 15.0:
			_mxb = maxf(_mxb, absf(car.beta))
		var p := -car.beta
		var d := wrapf(p - _pp, -180.0, 180.0)
		_pa += d
		_pabs += absf(d)
		_pp = p
		_pk = maxf(_pk, absf(_pa))
		_ymax = maxf(_ymax, car.global_position.y)
		_upmin = minf(_upmin, car.global_transform.basis.y.y)

# ---- v2.12 玩法测试：撞墙惩罚、漂移加速、道具效果（离线）
# 撞墙：最直的一段、车头往右偏 18°、144km/h 全油门冲向护墙：要明显掉速、失速、出提示。
# 规格14 §1.1 起游戏里没有护墙：调用方先立好测试用的虚拟护墙（car.wall_lat = Track.ROAD_HW）
func _wall_test() -> void:
	var tr := world.track
	# 找最直的一段（90 m 内曲率和最小），免得弯道把车带离护墙
	var best := 0
	var bk := 1e9
	for i in range(0, tr.n, 5):
		var acc := 0.0
		for j in 30:
			acc += absf(tr.k[(i + j) % tr.n])
		if acc < bk:
			bk = acc
			best = i
	var p := tr.point(tr.s[best] + 6.0, 0.0)
	tr.query(p, -1)
	var yaw := atan2(tr.q_dir.y, tr.q_dir.x) + deg_to_rad(18.0)
	car.assist = 0
	car.teleport(p + Vector3(0, 0.1, 0), yaw, Vector3(cos(yaw), 0, sin(yaw)) * 40.0)
	wall_lost_max = 0.0
	var vmin := 99.0
	var stun := 0.0
	var v_pre := 0.0
	for i in 200:
		car.in_throttle = 1.0
		car.in_brake = 0.0
		car.in_steer = 0.0
		car.in_hand = false
		await get_tree().physics_frame
		if car.stun_t <= 0.0 and stun <= 0.0:
			v_pre = car.speed
		stun = maxf(stun, car.stun_t)
		if stun > 0.0:
			vmin = minf(vmin, car.speed)
	_ck(stun > 0.3 and wall_lost_max >= 15.0 and vmin < v_pre * 0.8, "撞墙惩罚：撞前 %.0fkm/h → 最低 %.0fkm/h，掉速提示 %.0fkm/h，失速 %.2fs" % [v_pre * 3.6, vmin * 3.6, wall_lost_max, stun])

# 漂移加速：训练场平地 122km/h 手刹起漂、往弯里打 2 秒，松方向回正 → 要给 Lv1 以上加速，比不漂直接松油门跑得快
func _boost_test() -> void:
	car.set_car(0, 0)
	car.assist = 0
	car.teleport(sim_p0, 0.0, Vector3(34, 0, 0))
	await hold(0.2, 1, 0, 0, false)
	await hold(0.35, 1, 0, -1, true)
	var b0 := boosts_seen
	var mxc := 0.0
	for i in 240:
		car.in_steer = -0.8
		car.in_throttle = 1.0
		car.in_hand = false
		await get_tree().physics_frame
		mxc = maxf(mxc, car.drift_charge)
	var got := false
	var bt := 0.0
	for i in 360:
		car.in_steer = 0.0
		car.in_throttle = 1.0
		await get_tree().physics_frame
		if boosts_seen > b0 and not got:
			got = true
			bt = car.boost_t
		if got and car.boost_t <= 0.0:
			break
	_ck(got and bt > 0.7 and mxc >= 0.6, "漂移加速：攒了 %.2fs，出弯给加速 %s（时长 %.1fs），漂移结束车速 %.0fkm/h" % [mxc, got, bt, car.kmh])
	# 漂移车速：全油门稳住的速度（v2.12 约 170，以前约 150）。v2.16 起侧滑角越大搓掉的速度越多（满舵约 90，急弯转得过来），
	# 按 Windows 版 -ApexBenchWall 同样的 0.55 舵量、量第 9.5–11 秒的平均（Windows 版第 9.4–14.4 秒平均 154 km/h；
	# 越接近稳住加速越慢，4.5 秒时才 143）。半径约 100 m 的一整圈，训练场这一片是平地、没东西可撞
	car.teleport(sim_p0, 0.0, Vector3(34, 0, 0))
	await hold(0.2, 1, 0, 0, false)
	await hold(0.35, 1, 0, -1, true)
	var vs := 0.0
	var vn := 0
	for i in 1320:
		car.in_steer = -0.55
		car.in_throttle = 1.0
		car.in_hand = false
		await get_tree().physics_frame
		if i >= 1140:
			vs += car.kmh
			vn += 1
	_ck(car.drift_on and vs / vn > 150.0, "漂移中全油门（0.55 舵量）：第 9.5–11 秒平均 %.0fkm/h（仍在漂=%s；Windows 版 154，v2.11 以前稳在 150 以下）" % [vs / vn, car.drift_on])

# 道具（离线，不连网）：捡箱子、氮气、护盾、油渍打滑、震荡雷、冲击波的效果
func _item_tests() -> void:
	car.set_car(0, 0)
	car.assist = 0
	items.start(world.track, car.wall_lat)
	_ck(items.boxes.size() == 12, "道具箱：每圈 3 排 × 4 个 = %d" % items.boxes.size())
	var b: Dictionary = items.boxes[0]
	var bp: Vector3 = b["pos"]
	car.teleport(bp - Vector3(0, 0.9, 0), 0.0)
	for i in 6:
		await get_tree().physics_frame
		items.tick(1.0 / 120.0, false)
	_ck(items.held != "" and float(b["t"]) > 0.0, "开过道具箱拿到：%s，箱子 %.1f 秒后重生" % [items.held, float(b["t"])])
	items.held = ""
	# 氮气：100km/h 松油门 1.2 秒，开氮气的要快得多
	car.teleport(sim_p0, 0.0, Vector3(28, 0, 0))
	await hold(0.3, 0, 0, 0, false)
	var v0 := car.speed
	await hold(1.2, 0, 0, 0, false)
	var coast := car.speed - v0
	car.teleport(sim_p0, 0.0, Vector3(28, 0, 0))
	await hold(0.3, 0, 0, 0, false)
	items.held = "nitro"
	items.use()
	var v1 := car.speed
	var bits := car.fx_bits()
	await hold(1.2, 0, 0, 0, false)
	_ck((bits & 1) != 0 and car.speed - v1 > coast + 8.0, "氮气：1.2 秒 %+.1f m/s（不开 %+.1f），效果位 %d" % [car.speed - v1, coast, bits])
	# 油渍：100km/h 直行压上去，打滑甩头、掉速，之后自己恢复
	car.teleport(sim_p0, 0.0, Vector3(28, 0, 0))
	await hold(0.3, 1, 0, 0, false)
	var h0 := car.heading()
	var vs := car.speed
	_ck(car.item_hit("oil", 1.0), "油渍打中（没护盾）")
	var turn := 0.0
	for i in 72:
		car.in_throttle = 1.0
		await get_tree().physics_frame
		turn = maxf(turn, absf(rad_to_deg(wrapf(car.heading() - h0, -PI, PI))))
	var v_after := car.speed
	var bit4 := car.fx_bits() & 4
	await hold(3.0, 1, 0, 0, false)
	# hit_t 按真实时间到期，--fixed-fps 120 的模拟比真实时间快：再等它真到期（最多 3 秒真实时间）
	var hit_ms := Time.get_ticks_msec()
	while car.hit_t > 0.0 and Time.get_ticks_msec() - hit_ms < 3000:
		await get_tree().physics_frame
	_ck(turn > 50.0 and v_after < vs * 0.8 and bit4 != 0 and car.hit_t <= 0.0 and absf(car.beta) < 10.0, "油渍：车头甩过 %.0f°、%.0f→%.0fkm/h，3 秒后恢复（侧滑 %.1f°）" % [turn, vs * 3.6, v_after * 3.6, car.beta])
	# 护盾挡掉震荡雷
	car.use_shield()
	var took := car.item_hit("mine", 1.0)
	_ck(not took and car.shield_t <= 0.0, "护盾挡下震荡雷，护盾消失")
	# 震荡雷：被弹起、掉速
	car.teleport(sim_p0, 0.0, Vector3(28, 0, 0))
	await hold(0.3, 1, 0, 0, false)
	vs = car.speed
	car.item_hit("mine", -1.0)
	await ticks(2)
	var vy := car.linear_velocity.y
	await ticks(10)
	_ck(vy > 2.5 and car.speed < vs * 0.6, "震荡雷：向上 %.1f m/s，%.0f→%.0fkm/h" % [vy, vs * 3.6, car.speed * 3.6])
	await hold(1.5, 0, 1, 0, false)
	items.stop()
	_ck(car.shield_t <= 0.0 and car.nitro_t <= 0.0 and items.boxes.is_empty(), "道具结束：清掉箱子和效果")

# 联网更新的验签：用发布私钥签好的测试清单要能验过，改一个字节就要验不过；本机版本信息能读到
func _update_tests() -> void:
	var good := "{\"data\": \"eyJwbGF0IjoidGVzdCIsImJ1aWxkIjo3LCJuYXRpdmUiOiJ4In0=\", \"sig\": \"fnQbq12lneMmSWXhRPDseH75JwHPnx4yYPnNkIwpf5K5sNZuR5nMN9dvgk8Wj4JaxEaLhJCRuUWsRBRbYRTeppZkxlOQzGIkAhR4ryULUuAVJgsT6ljGKPd8EzQfGeXqLHxV5jzA0iqyw/urMVO1xpKwhab7s/ewH7Lczn3zoa0wFckmbxOwjlAC4liiEGdz+pb+IJYemXEgLMf05EDpV8Sz3NZzSn6H8R8HhzRwGNeoAy9IrU8aQj2z53CQ5xhsyo85/r5NlXq8GAuiTc6JA027s8kbOT5HJ4OCORx4rAk+97ILBfQf54x8bY+qFTTF1psuCU0uvK2DqjSCZTX0yA==\"}"
	var m := Update.verify(good)
	_ck(String(m.get("plat", "")) == "test" and int(m.get("build", 0)) == 7, "更新清单验签：正确的签名验过 %s" % str(m))
	var bad := good.replace("eyJwbGF0IjoidGVzdCIsImJ1aWxkIjo3", "eyJwbGF0IjoidGVzdCIsImJ1aWxkIjo4")
	_ck(Update.verify(bad).is_empty(), "更新清单验签：改过内容的验不过")
	_ck(Update.verify("{\"data\":\"\",\"sig\":\"\"}").is_empty() and Update.verify("not json").is_empty(), "更新清单验签：空的、坏的验不过")
	_ck(String(upd.info.get("content", "")) == Net.CONTENT and String(upd.info.get("native", "")) != "", "本机版本信息：%s（%s）" % [upd.version_text(), str(upd.info)])

# 测试一直在平地上：没撞上坡道、没翻
func _flat() -> bool:
	return _ymax < 0.6 and _upmin > 0.9

func _sim_at(kmh: float) -> void:
	car.teleport(sim_p0, 0.0, Vector3(kmh / 3.6, 0, 0))
	await hold(0.3, 1.0 if kmh > 0.0 else 0.0, 0, 0, false)
	_trk_reset()

# 拟真档（v2.5 的做法 + v2.10 的倒着滑）：对照 Windows 版 -ApexBenchSim / -ApexBenchGrip 的场景
# 手动挡（ui_parity A8，照 UE：顶到红线不升挡车速就上不去、转速低没劲、HUD 换挡提示；不改 car.info）
func _manual_test() -> void:
	car.set_car(0, 0)
	car.assist = 0
	car.manual = true
	car.teleport(Vector3(-290, 0.1, -345), 0.0)
	await ticks(30)
	await hold(4.0, 1, 0, 0, false)
	var v1 := car.kmh
	var red := float(car.info["top"]) * float(Car.GEAR_RATIOS[1])
	_ck(car.gear == 1 and v1 > red * 0.75 and v1 < red * 1.05 and car.shift_hint() == 1, "手动挡 1 挡全油门 4 秒：%.0f km/h（1 挡红线约 %.0f）转速 %.0f，HUD 提示升挡 %d" % [v1, red, car.rpm, car.shift_hint()])
	car.shift_up()
	car.shift_up()
	_ck(car.gear == 3, "升两挡 → %d 挡" % car.gear)
	await hold(3.0, 1, 0, 0, false)
	_ck(car.kmh > v1 + 15.0, "升挡后接着加速：%.0f km/h" % car.kmh)
	car.shift_down()
	_ck(car.gear == 2, "降一挡 → %d 挡" % car.gear)
	car.manual = false
	await hold(1.0, 1, 0, 0, false)
	_ck(car.gear >= 3 and car.shift_hint() == 0, "关掉手动挡：自动换到 %d 挡，没有换挡提示" % car.gear)
	await hold(1.5, 0, 1, 0, false)

func _sim_tests() -> void:
	car.set_car(0, 0)
	car.assist = 2
	# 直线全油门起步：不侧滑
	await _sim_at(0.0)
	var t100 := -1.0
	for i in 600:
		await _run(1.0 / 120.0, 1, 0, 0, false)
		if t100 < 0.0 and car.kmh >= 100.0:
			t100 = (i + 1) / 120.0
	_ck(t100 > 0.0 and t100 < 5.0 and _mxb < 2.0 and _flat(), "拟真 直线全油门：0-100 %.2fs 最大侧滑 %.1f° 5 秒 %.0fkm/h" % [t100, _mxb, car.kmh])
	# 平时打方向（Windows 版 S60 / S120 / S180 小舵量场景）：侧滑 <5°（Windows v2.10 ≤2°）
	# S60 定速 60km/h（全油门会在 5 秒里冲到 250km/h，跑出平地）；S120 / S180 全油门
	var hit0 := impacts_seen
	await _sim_at(60.0)
	await _run(0.25, 1, 0, 1, false, 60.0)
	await _run(2.0, 1, 0, 0, false, 60.0)
	await _run(1.0, 1, 0, 0.4, false, 60.0)
	await _run(2.0, 1, 0, 0, false, 60.0)
	var s60 := _mxb
	var f60 := _flat()
	await _sim_at(120.0)
	await _run(1.0, 0.6, 0, 1, false)
	await _run(2.0, 1, 0, 0, false)
	var s120 := _mxb
	var f120 := _flat()
	await _sim_at(180.0)
	await _run(0.25, 1, 0, 1, false)
	await _run(0.25, 1, 0, -1, false)
	await _run(2.0, 1, 0, 0, false)
	await _run(1.5, 1, 0, 1, false)
	await _run(2.5, 1, 0, 0, false)
	_ck(s60 < 5.0 and s120 < 5.0 and _mxb < 5.0 and f60 and f120 and _flat(), "拟真 平时打方向最大侧滑 S60 %.1f° S120 %.1f° S180 %.1f°（结束 %.0fkm/h，平地 %s/%s/%s，撞到东西 %d 次）" % [s60, s120, _mxb, car.kmh, f60, f120, _flat(), impacts_seen - hit0])
	# 出弯给油：低速全油门满舵，车身稳定不让车滑出去
	await _sim_at(55.0)
	await _run(2.0, 1, 0, 1, false)
	_ck(_mxb < 6.0 and not car.sim_free and _flat(), "拟真 55km/h 全油门满舵 2 秒：最大侧滑 %.1f°（不滑出去）" % _mxb)
	# 直线全刹：不甩
	await _sim_at(150.0)
	var tstop := -1.0
	for i in 720:
		await _run(1.0 / 120.0, 0, 1, 0, false)
		if car.kmh < 3.0:
			tstop = (i + 1) / 120.0
			break
	_ck(tstop > 0.0 and tstop < 5.5 and _mxb < 2.0, "拟真 150km/h 全刹：%.2fs 停住 最大侧滑 %.1f°" % [tstop, _mxb])
	# 手刹轻甩到 40° 就全松：没甩过 90°，自己转回车头朝前（v2.5 原样）
	await _sim_at(100.0)
	var tf := 0.0
	while absf(car.beta) < 40.0 and tf < 2.0:
		await _run(1.0 / 120.0, 0.5, 0, 1, true)
		tf += 1.0 / 120.0
	var a40 := absf(car.beta)
	_trk_reset()
	await _run(3.0, 0, 0, 0, false)
	_ck(a40 >= 40.0 and _mxb < 90.0 and absf(car.beta) < 5.0 and not car.sim_free and _flat(), "拟真 100km/h 手刹甩到 %.0f° 全松 3 秒：最大 %.0f°，结束 ψ %.1f°（转回朝前）%.0fkm/h" % [a40, _mxb, absf(car.beta), car.kmh])
	# 手刹甩到 140° 再全松：车尾朝前稳定，一直倒着滑（Windows v2.10：倒着滑满 4 秒）
	await _sim_at(110.0)
	tf = 0.0
	while absf(car.beta) < 140.0 and tf < 3.0:
		await _run(1.0 / 120.0, 0.3, 0, 1, true)
		tf += 1.0 / 120.0
	var a140 := absf(car.beta)
	var rev_t := 0.0
	for i in 480:
		await _run(1.0 / 120.0, 0, 0, 0, false)
		if absf(car.beta) > 140.0:
			rev_t += 1.0 / 120.0
	_ck(a140 >= 140.0 and rev_t > 3.5 and absf(car.beta) > 140.0 and _flat(), "拟真 110km/h 手刹甩到 %.0f°（%.2fs）后全松 4 秒：倒着滑（|ψ|>140°）%.2fs，结束 ψ %.0f° %.0fkm/h" % [a140, tf, rev_t, absf(car.beta), car.kmh])
	# 甩起来以后只给油门 + 往弯里打：维持角度，不会自己转圈（Windows：最多维持约 50°，360 要按住手刹）
	await _sim_at(70.0)
	await _run(0.4, 0.5, 0, 1, true)
	_trk_reset()
	await _run(3.0, 1, 0, 1, false)
	_ck(_mxb > 20.0 and _mxb < 100.0 and _pabs < 270.0 and _flat(), "拟真 70km/h 手刹一甩再全油门满舵 3 秒：最大 %.0f° 累计转过 %.0f°（维持角度，不转圈）结束 %.0fkm/h" % [_mxb, _pabs, car.kmh])
	# 按住手刹满舵：一直转，能 360
	await _sim_at(90.0)
	var sp0 := spins_seen
	await _run(2.5, 0.5, 0, 1, true)
	var rot := _pabs
	await _run(3.0, 0, 0, 0, false)
	_ck(rot > 330.0 and spins_seen > sp0 and _flat(), "拟真 90km/h 按住手刹满舵 2.5 秒：车头累计转过 %.0f°，记 360 %d 次" % [rot, spins_seen - sp0])
	# 空中惯性（Windows v2.11）：离地后左右转动保留，俯仰 / 侧倾被压住
	car.teleport(sim_p0 + Vector3(0, 3.2, 0), 0.0, Vector3(25, 0, 0))
	await ticks(2)
	car.angular_velocity = Vector3(deg_to_rad(40.0), deg_to_rad(-70.0), deg_to_rad(40.0))
	await ticks(1)
	var aw := car.angular_velocity
	var a_yaw0 := absf(aw.dot(car.global_transform.basis.y))
	var a_pr0 := (aw - car.global_transform.basis.y * aw.dot(car.global_transform.basis.y)).length()
	await ticks(48)
	var air_ok := car.grounded < 2
	aw = car.angular_velocity
	var a_yaw := absf(aw.dot(car.global_transform.basis.y))
	var a_pr := (aw - car.global_transform.basis.y * aw.dot(car.global_transform.basis.y)).length()
	await hold(2.5, 0, 0.5, 0, false)
	_ck(air_ok and a_yaw > 0.85 * a_yaw0 and a_pr < 0.45 * a_pr0 and car.global_transform.basis.y.y > 0.9, "空中 0.4 秒：偏航 %.0f→%.0f°/s（保留） 俯仰侧倾 %.0f→%.0f°/s（压住），落地竖直 %.2f" % [rad_to_deg(a_yaw0), rad_to_deg(a_yaw), rad_to_deg(a_pr0), rad_to_deg(a_pr), car.global_transform.basis.y.y])
	# 拟真自由滑动带着角度起跳：空中不结束滑动、车头照原来的转速转，落地接着滑
	await _sim_at(100.0)
	tf = 0.0
	while absf(car.beta) < 45.0 and tf < 2.0:
		await _run(1.0 / 120.0, 0.5, 0, 1, true)
		tf += 1.0 / 120.0
	var yr0 := absf(rad_to_deg(car.angular_velocity.y))
	car.linear_velocity += Vector3(0, 6.0, 0)
	var fly := 0.0
	var free_air := true
	var yr_air := 0.0
	for i in 480:
		await _run(1.0 / 120.0, 0.5, 0, 1, true)
		if car.grounded < 2:
			fly += 1.0 / 120.0
			free_air = free_air and car.sim_free
			yr_air = absf(rad_to_deg(car.angular_velocity.y))
		elif fly > 0.3:
			break
	var free_land := car.sim_free
	await ticks(30)
	var free_after := car.sim_free
	await _run(3.0, 0, 0.6, 0, false)
	_ck(fly > 0.8 and free_air and free_land and free_after and yr_air > 0.6 * yr0 and car.global_transform.basis.y.y > 0.9, "拟真 手刹甩到 45° 起跳：腾空 %.2fs 滑动一直没断=%s 落地 0.25 秒后仍在滑=%s，横摆 起跳 %.0f°/s 空中 %.0f°/s，最后竖直 %.2f" % [fly, free_air and free_land, free_after, yr0, yr_air, car.global_transform.basis.y.y])
	# 倒车：停住按住刹车挂倒挡，再按油门前进
	await _sim_at(0.0)
	await _run(2.0, 0, 1, 0, false)
	var rv := car.linear_velocity.x
	_ck(car.reverse and rv < -2.0, "拟真 停车按住刹车：倒车 %.1f m/s" % rv)
	await _run(2.0, 1, 0, 0, false)
	_ck(car.linear_velocity.x > 1.0 and not car.reverse, "拟真 倒车后给油前进 %.1f m/s" % car.linear_velocity.x)
	# 规格15 §6（FH6 的换向，Windows 版 -ApexBenchKeys 的 I 段）：手刹甩起来以后收油 0.2 秒 + 一直反打 + 再给油 → 甩到另一边接着滑；
	# 全松以后自己转回朝前收住（不拉回）
	await _sim_at(100.0)
	await _run(0.35, 1, 0, 1, true)
	await _run(0.8, 1, 0, 1, false)
	var fa := -car.beta
	await _run(0.2, 0, 0, -1, false)
	await _run(1.0, 1, 0, -1, false)
	var fb := -car.beta
	var f_free := car.sim_free
	await _run(3.0, 0, 0, 0, false)
	_ck(fa > 25.0 and f_free and fb < -15.0 and not car.sim_free and absf(car.beta) < 5.0 and _flat(), "拟真 收油换向：右滑 %.0f° → 收油 0.2 秒 + 左打 + 给油 → 甩到左边 %.0f°（仍在自由滑=%s）；全松 3 秒后 ψ %.1f° 自由滑=%s" % [fa, fb, f_free, -car.beta, car.sim_free])
	# 对照：一直按着油门反打 = 在正前方收住，不甩到另一边
	await _sim_at(100.0)
	await _run(0.35, 1, 0, 1, true)
	await _run(0.8, 1, 0, 1, false)
	var ca := -car.beta
	var c_min := 0.0
	for i in 144:
		await _run(1.0 / 120.0, 1, 0, -1, false)
		c_min = minf(c_min, -car.beta)
	await _run(2.0, 1, 0, 0, false)
	_ck(ca > 25.0 and c_min > -15.0 and not car.sim_free and absf(car.beta) < 5.0 and _flat(), "拟真 按住油门反打：右滑 %.0f° → 反打 1.2 秒最多到另一边 %.0f°（收住、不换向），松方向后 ψ %.1f°" % [ca, c_min, -car.beta])
	# 离合踢（FH6，手动挡，Windows 版 -ApexBenchKeys 的 J 段）：120km/h 4 挡打着方向给油不滑，高转速降一挡 → 甩起来；全松收住
	car.manual = true
	await _sim_at(120.0)
	car.gear = 4
	await _run(0.3, 1, 0, 1, false)
	var k_pre := car.sim_free
	var k_rp := car.rpm
	car.shift_down()
	await _run(1.0, 1, 0, 1, false)
	var k_b := -car.beta
	var k_free := car.sim_free
	await _run(3.0, 0, 0, 0, false)
	car.manual = false
	_ck(not k_pre and k_rp > 0.55 * Car.RPM_MAX and k_free and k_b > 25.0 and not car.sim_free and absf(car.beta) < 5.0 and _flat(), "拟真 离合踢（手动挡）：120km/h 4 挡打方向给油不滑（自由滑=%s，转速 %.0f），降一挡 → 自由滑=%s ψ %.0f°；全松 3 秒后 自由滑=%s ψ %.1f°" % [k_pre, k_rp, k_free, k_b, car.sim_free, -car.beta])
	# 复位不能把设置换回默认（Windows 版 v2.6 修的问题）：甩起来后按复位，手感保持、滑动状态清零，重新起步正常
	await _sim_at(90.0)
	await _run(0.45, 1, 0, 1, true)
	var was_free := car.sim_free
	st = St.PLAY
	last_reset = -10.0
	reset_car()
	await ticks(3)
	var keep_ok := car.assist == 2 and not car.sim_free and car.speed < 1.0
	_trk_reset()
	await _run(2.0, 1, 0, 0, false)
	_ck(was_free and keep_ok and _mxb < 3.0 and car.kmh > 40.0 and _flat(), "拟真 甩起来时复位：手感=%d 滑动状态清零=%s，重新起步 2 秒 %.0fkm/h 最大侧滑 %.1f°" % [car.assist, keep_ok, car.kmh, _mxb])

# 规格15 §6（参考 FH6，Windows 版 -ApexBenchKeys 的 H / I 段）：专业档打着方向点刹再给油 = 甩尾；收油 + 往另一边打 + 再给油 = 不拉手刹换向；
# 一直按着油门反打照旧是收车（不换向），松方向能拉直（均衡 / 专业必须收得住）
func _pro_tests() -> void:
	car.set_car(0, 0)
	car.assist = 1
	# 对照：120km/h 只打方向给油（高于“低速满油满舵”的 105km/h），不甩尾
	await _sim_at(120.0)
	await _run(1.4, 1, 0, 1, false)
	var plain := car.drift_on
	# 点刹入弯：打着方向点 0.2 秒刹车（油门一直按着，像键盘），再给油
	await _sim_at(120.0)
	await _run(0.2, 1, 1, 1, false)
	await _run(1.2, 1, 0, 1, false)
	var tap_on := car.drift_on and car.drift_dir > 0.0
	var tap_b := -car.beta
	_ck(not plain and tap_on and tap_b > 8.0, "专业 点刹入弯：120km/h 打着方向点刹 0.2 秒再给油 → 漂移=%s 侧滑 %.0f°（只打方向给油不甩尾：漂移=%s）" % [tap_on, tap_b, plain])
	# 收油换向：收油 0.2 秒同时往左打，再给油 → 甩到左边接着漂；松方向拉直
	await _run(0.2, 0, 0, -1, false)
	await _run(1.0, 1, 0, -1, false)
	var sw_on := car.drift_on and car.drift_dir < 0.0
	var sw_b := car.beta
	await _run(2.5, 1, 0, 0, false)
	_ck(sw_on and sw_b > 8.0 and not car.drift_on and absf(car.beta) < 5.0 and _flat(), "专业 收油换向：收油 0.2 秒 + 左打 + 给油 → 左漂=%s 侧滑 %.0f°；松方向 2.5 秒后 漂移=%s 侧滑 %.1f°" % [sw_on, sw_b, car.drift_on, car.beta])
	# 对照：一直按着油门反打 = 收车，不换向（键盘玩家的习惯）
	await _sim_at(110.0)
	await _run(0.35, 1, 0, 1, true)
	await _run(1.0, 1, 0, 1, false)
	var was := car.drift_on
	await _run(1.0, 1, 0, -1, false)
	var kept := car.drift_on and car.drift_dir < 0.0
	await _run(2.5, 1, 0, 0, false)
	_ck(was and not kept and not car.drift_on and absf(car.beta) < 5.0 and _flat(), "专业 按住油门反打：没有换向（左漂=%s），松方向后 漂移=%s 侧滑 %.1f°" % [kept, car.drift_on, car.beta])
	# 离合踢（FH6，手动挡）：120km/h 4 挡打着方向给油不甩，高转速降一挡 → 甩尾；松方向拉直
	car.manual = true
	await _sim_at(120.0)
	car.gear = 4
	await _run(0.3, 1, 0, 1, false)
	var pre := car.drift_on
	var rp := car.rpm
	car.shift_down()
	await _run(1.0, 1, 0, 1, false)
	var ck_on := car.drift_on
	await _run(2.5, 1, 0, 0, false)
	car.manual = false
	_ck(not pre and rp > 0.55 * Car.RPM_MAX and ck_on and not car.drift_on and absf(car.beta) < 5.0 and _flat(), "专业 离合踢（手动挡）：120km/h 4 挡打方向给油不甩（漂移=%s，转速 %.0f），降一挡 → 漂移=%s；松方向后 漂移=%s 侧滑 %.1f°" % [pre, rp, ck_on, car.drift_on, car.beta])
	car.assist = 0

# v2.16 转弯（对照 Windows 版 -ApexBenchTurn 的 TM_HbW / TM_GripCruise）：漂移满舵全油门要转得急、车速稳住，
# 不然大角度弯越漂越快、半径越拉越大撞外墙。hb = 90 km/h 手刹 + 满舵 + 全油 0.35 秒甩起来，再满舵全油门；
# 否则满舵、油门稳在起始车速（抓地过弯）。量速度方向转过 20°→160° 这段的平均向心加速度（车速 × 转向角速度）、
# 转过 90° 时往前（入口方向）走了多远、转到 180° 时往弯内走了多远（U 形弯的宽度）和车速，量法同 Windows 版。
# 匀速圆周时“前”= R、“宽”= 2R：银岭峠发夹贴外侧走的弧线半径约 35 m，“前”要在 35–45 m 才不撞外墙
func _turn_case(kmh: float, hb: bool) -> Dictionary:
	# 入口车速同 Windows 版：放下后定速 0.3 秒落稳（_sim_at 全油门 0.3 秒，90 会变成约 100）
	car.teleport(sim_p0, 0.0, Vector3(kmh / 3.6, 0, 0))
	await _run(0.3, 1, 0, 0, false, kmh)
	_trk_reset()
	var dt := 1.0 / 120.0
	var v := car.linear_velocity
	var hp := atan2(v.z, v.x)
	var p0 := car.global_position
	var turned := 0.0
	var lat_sum := 0.0
	var lat_t := 0.0
	var r := {"x90": -1.0, "y180": -1.0, "v180": -1.0, "xmax": 0.0, "vmin": 999.0, "vmax": 0.0}
	var t := 0.0
	while t < 8.0:
		if hb:
			await _run(dt, 1, 0, 1, t < 0.35)
		else:
			await _run(dt, 1, 0, 1, false, kmh)
		t += dt
		v = car.linear_velocity
		var h := atan2(v.z, v.x)
		var dh := wrapf(h - hp, -PI, PI)
		hp = h
		turned += dh
		var x := car.global_position.x - p0.x
		var y := car.global_position.z - p0.z
		var deg := rad_to_deg(turned)
		if deg > 20.0 and deg < 160.0:
			lat_sum += Vector2(v.x, v.z).length() * dh
			lat_t += dt
			r["vmin"] = minf(r["vmin"], car.kmh)
			r["vmax"] = maxf(r["vmax"], car.kmh)
		r["xmax"] = maxf(r["xmax"], x)
		if deg >= 90.0 and r["x90"] < 0.0:
			r["x90"] = x
		if deg >= 180.0:
			r["v180"] = car.kmh
			r["y180"] = y
			break
	r["lat"] = lat_sum / maxf(lat_t, dt)
	return r

func _turn_tests() -> void:
	car.set_car(0, 0)
	_obstacles_on(false)    # 游乐场上能撞飞的道具别挡在 U 形弯里
	# Windows 版实测（90 km/h 起）：专业 侧向 19.5 m/s2、88–95 km/h，往前 41 m、往弯内 70.5 m（以前 60 / 164 m）；
	# 拟真 16.6、85–87 km/h，往前 45 m、往弯内 70 m。移动版 v2.15：专业往前 55 m、往弯内 129 m（越漂越快，转到 180° 时 153 km/h），
	# 拟真往前 84 m、往弯内 106 m
	for c in [[1, 16.0, 112.0, 50.0], [0, 15.0, 112.0, 50.0], [2, 13.5, 108.0, 55.0]]:
		car.assist = c[0]
		var r: Dictionary = await _turn_case(90.0, true)
		var tag: String = GameData.ASSISTS[c[0]]
		_ck(r["v180"] > 0.0 and r["lat"] >= c[1] and r["vmax"] < c[2] and r["xmax"] < c[3] and r["y180"] < 80.0 and _flat(), "%s 手刹甩起来满舵全油门（90km/h 起）：侧向 %.1f m/s2，转到 90° 时往前 %.1f m，转到 180° 时往弯内 %.1f m、%.0f km/h（中段 %.0f–%.0f），最远往前 %.1f m" % [tag, r["lat"], r["x90"], r["y180"], r["v180"], r["vmin"], r["vmax"], r["xmax"]])
	# 拟真抓地：满舵定速 90，转向够（Windows v2.16 约 11 m/s2，转到 90° 时往前约 63 m；移动版抓地态侧向 = 侧向能力，约 14.6）
	car.assist = 2
	var g: Dictionary = await _turn_case(90.0, false)
	_ck(g["v180"] > 0.0 and g["lat"] >= 11.0 and g["x90"] < 65.0 and absf(car.beta) < 6.0 and not car.sim_free and _flat(), "拟真 满舵定速 90：侧向 %.1f m/s2，转到 90° 时往前 %.1f m，转到 180° 时往弯内 %.1f m、%.0f km/h，侧滑 %.1f°" % [g["lat"], g["x90"], g["y180"], g["v180"], car.beta])
	await hold(1.5, 0, 1, 0, false)
	_obstacles_on(true)
	car.assist = 0

# 按界面上的按钮（真实触摸事件，和手指点一样走 Ui._input）
func _tap(id: String) -> void:
	# 换界面后按钮要等下一次重画（60Hz）才有：最多等 30 帧
	var found := false
	var r := Rect2()
	for k in 30:
		await get_tree().process_frame
		for b in ui.btns:
			if b[0] == id:
				r = b[1]
				found = true
		if found:
			break
	if not found:
		_ck(false, "界面 %s 上找不到按钮 %s" % [ui.screen, id])
		return
	var e := InputEventScreenTouch.new()
	e.index = 7
	e.pressed = true
	e.position = r.get_center()
	ui._input(e)
	await get_tree().process_frame
	var e2 := InputEventScreenTouch.new()
	e2.index = 7
	e2.pressed = false
	e2.position = r.get_center()
	ui._input(e2)

# 在同一段训练场平地上分别跑原厂和调校方案，读实际物理速度。
func _test_tune_drive() -> void:
	car.set_car(0, 0)
	car.assist = 0
	car.manual = false
	var speeds: Array[float] = []
	for points in [CarTune.STOCK, [-10, 6, 0, 0, 0, 4]]:
		car.performance = CarTune.new(car.info, points)
		await _sim_at(0.0)
		await hold(2.0, 1, 0, 0, false)
		speeds.append(car.kmh)
		car.teleport(sim_p0, 0.0, Vector3(40, 0, 0))
		await hold(0.25, 0, 0, 0, false)
		await hold(1.0, 0, 1, 0, false)
		speeds.append(car.kmh)
	_ck(speeds[2] > speeds[0] + 2.0 and speeds[3] < speeds[1] - 2.0,
		"调校实测：全油门 2 秒 %.1f → %.1f km/h，制动 1 秒后 %.1f → %.1f km/h" % speeds)
	car.set_car(0, 0)

func _test_training() -> void:
	# 用匀加速解析解核对非整帧跨越 100 km/h。制动首尾都只占半帧。
	var check := preload("res://scripts/training_run.gd").new()
	for i in 18:
		check.sample(0.1, i * 6.0, 1.0, 0.0, true)
	_ck(absf(check.last_accel - 100.0 / 60.0) < 0.001, "零百插值 %.4f 秒" % check.last_accel)
	for i in range(1, 27):
		check.sample(0.1, 102.0 - i * 4.0, 0.0, 1.0, true)
	_ck(absf(check.last_brake - 100.0 * 2.5 / 7.2) < 0.001, "百零插值 %.4f 米" % check.last_brake)
	check.clear()
	for i in 18:
		check.sample(0.1, i * 6.0, 1.0, 0.0, i != 8)
	for i in range(1, 27):
		check.sample(0.1, 102.0 - i * 4.0, 0.0, 0.0 if i == 8 else 1.0, true)
	_ck(check.best == Vector2.ZERO, "腾空和松刹车中断实测")
	var factory: Dictionary = GameData.cars[0]
	var drafts := Save.tuning_set_for(factory)
	var original := drafts.duplicate(true)
	var previous := Save.tuning_slot(factory.id)
	var saved_training := Save.training.duplicate(true)
	drafts[1].points = [-10, 6, 0, 0, 0, 4]
	var results: Array[Vector2] = []
	for slot in 2:
		Save.save_tuning_set(factory, drafts, slot)
		car.set_car(0, 0)
		training.begin(car)
		await _sim_at(0.0)
		await hold(1.0, 1, 0, 0, false)
		_ck(training.phase == training.ACCEL, "实车静止起步进入计时")
		await _sim_at(0.0)
		_ck(training.phase == training.READY and training.last_accel == 0.0, "复位放弃未完成计时")
		await hold(3.0, 1, 0, 0, false)
		await hold(3.2, 0, 1, 0, false)
		results.append(training.best)
		_ck(training.best.x > 1.0 and training.best.y > 10.0 and Save.training_for(factory, slot, 0, false) == training.best,
			"游乐场 %s 零百 %.3f 秒，百零 %.2f 米" % [CarTune.SLOTS[slot], training.best.x, training.best.y])
	_ck(results[1].x < results[0].x and results[1].y < results[0].y, "实测反映加速和制动配点")
	_ck(Save.training_for(factory, 1, 1, false) == Vector2.ZERO and Save.training_for(factory, 1, 0, true) == Vector2.ZERO,
		"不同辅助与变速箱的成绩独立")
	car.set_car(1, 0)
	await ticks(3)
	_ck(training.best == Vector2.ZERO and training.last_brake == 0.0, "换车后不沿用上辆车的成绩")
	Save.save_tuning_set(factory, original, previous)
	_ck(Save.training_for(factory, 1, 0, false) == Vector2.ZERO, "改动配点后旧成绩失效")
	Save.training = saved_training
	training.clear()
	car.set_car(0, 0)
	await _sim_at(0.0)

func _test_tune_menu() -> void:
	var factory: Dictionary = GameData.cars[Save.car]
	var base_top := float(factory.top)
	var presets_ok := true
	var limits_ok := true
	for model in GameData.cars:
		for style in CarTune.PRESETS.size():
			var points := CarTune.preset(style, model.top)
			presets_ok = presets_ok and CarTune.valid(points, model.top) and points == CarTune.PRESETS[style]
		for stat in CarTune.COUNT:
			var points := CarTune.STOCK.duplicate()
			var other := (stat + 1) % CarTune.COUNT
			for n in -CarTune.minimum(stat, model.top):
				limits_ok = limits_ok and CarTune.adjust(points, stat, -1, model.top) and CarTune.adjust(points, other, 1, model.top)
			var half := float(model.top) * 0.5 if stat == CarTune.SPEED else 50.0
			limits_ok = limits_ok and CarTune.valid(points, model.top) and CarTune.value(points, stat, model.top) == half
			limits_ok = limits_ok and not CarTune.adjust(points, stat, -1, model.top)
			points[stat] -= 1
			points[other] += 1
			limits_ok = limits_ok and not CarTune.valid(points, model.top)
	_ck(presets_ok, "全车型三种预设均点数平衡，直线方案增加 6 km/h")
	_ck(limits_ok, "全车型六项均可降到原厂的 50%，再减一点无效")
	_ck(not CarTune.valid([0, 1], base_top) and not CarTune.valid([0, 1, 0, 0, 0, 0], base_top)
		and not CarTune.valid([-1, 1.0, 0, 0, 0, 0], base_top), "调校拒绝缺项、透支和非整数点数")
	var top_points := [184, -50, -50, -34, -25, -25]
	var fastest := CarTune.new(factory, top_points)
	_ck(CarTune.from_network(JSON.parse_string(JSON.stringify(top_points)), factory.id) == top_points
		and CarTune.from_network([185, -51, -50, -34, -25, -25], factory.id) == CarTune.STOCK
		and CarTune.from_network([0.5, -0.5, 0, 0, 0, 0], factory.id) == CarTune.STOCK
		and CarTune.from_network([-179, 179, 0, 0, 0, 0], "Falco") == CarTune.STOCK,
		"联机调校整点往返，拒绝低于本车型下限的配点和小数")
	_ck(fastest.top == base_top + 184.0 and fastest.brake == 0.5 and is_equal_approx(fastest.drift, float(factory.drift) * 0.5),
		"其余五项降到一半，极速增加 184 km/h")
	await _tap("tuning")
	await _tap("tune_plus:1")
	_ck(ui.tune_drafts[0].points == CarTune.STOCK, "原厂不可直接加点")
	await _tap("tune_minus:0")
	await _tap("tune_slot:1")
	await _tap("tune_preset:1")
	await _tap("tune_kit:0")
	_ck(car.kit == 1 and Save.kit_for(factory.id) == 0 and car.performance.top == base_top, "外观即时预览，性能与存档等待保存")
	await _tap("tune_help")
	await ticks(4)
	_ck(ui.screen == "tune_help" and not ui._has_btn("tune_save"), "属性说明独占输入")
	go_back()
	_ck(ui.screen == "tuning" and ui.tune_slot == 1 and car.kit == 1, "返回调校保留当前草稿")
	await _tap("tune_save")
	_ck(ui.screen == "tuning" and ui.tune_slot == 0 and car.performance.top == base_top
		and car.kit == 0 and ui.tune_drafts[0].points[0] == -1 and Save.tune_for(factory, 1) == CarTune.STOCK,
		"保存定位余点未分完的组，保留草稿和当前实车参数")
	await _tap("tune_plus:1")
	await _tap("tune_kit:1")
	await _tap("tune_compare")
	_ck(ui.tune_factory, "可切换原厂对比")
	await _tap("tune_save")
	_ck(ui.screen == "menu" and car.performance.top == base_top - 1.0 and car.kit == 4
		and is_equal_approx(car.performance.accel, float(factory.accel) * 1.01) and factory.top == base_top,
		"调校保存，性能与外观一同生效，保留车型表")
	await _tap("car:1")
	_ck(car.performance.top == float(car.info.top) and car.kit == 0, "换车使用自己的调校")
	await _tap("car:-1")
	await _tap("tuning")
	await _tap("tune_stock")
	await _tap("tune_undo")
	_ck(ui.tune_drafts[0].points[0] == -1 and ui.tune_drafts[0].kit == 4, "撤销恢复已保存的方案")
	await _tap("tune_stock")
	await _tap("tune_slot:1")
	await _tap("tune_preset:2")
	go_back()
	_ck(car.performance.top == base_top - 1.0 and car.kit == 4 and Save.tune_for(factory, 1) == CarTune.PRESETS[1],
		"返回同时取消多组修改，保留启用项")
	await _tap("tuning")
	await _tap("tune_slot:2")
	await _tap("tune_preset:2")
	await _tap("tune_kit:2")
	await _tap("tune_slot:1")
	await _tap("tune_stock")
	await _tap("tune_undo")
	await _tap("tune_save")
	_ck(Save.tuning_slot(factory.id) == 1 and is_equal_approx(car.performance.grip, float(factory.grip) * 1.05)
		and car.kit == 1 and Save.tune_for(factory, 2) == CarTune.PRESETS[2], "撤销仅影响本组，启用 B 的抓地与轮毂")
	await _tap("car:1")
	_ck(car.performance.top == float(car.info.top) and Save.tuning_slot(car.info.id) == 0 and car.kit == 0, "各车启用项独立")
	await _tap("car:-1")
	await _tap("tuning")
	_ck(ui.tune_slot == 1 and car.kit == 1, "换回原车恢复 B")
	await _tap("tune_slot:2")
	await _tap("tune_save")
	_ck(is_equal_approx(car.performance.drift, float(factory.drift) * 1.09) and car.kit == 16, "启用 C 的漂移与车高")
	await _tap("tuning")
	await _tap("tune_stock")
	await _tap("tune_slot:1")
	await _tap("tune_stock")
	await _tap("tune_slot:0")
	await _tap("tune_stock")
	await _tap("tune_save")
	_ck(car.performance.top == base_top and car.kit == 0, "确认恢复原厂")

# 桌面包使用键盘输入，手机包模拟油门触点和第二根手指滑动。
func _test_drive_input(pressed: bool, steer := false) -> void:
	if Desk.active:
		_key(KEY_UP, pressed)
		if steer:
			_key(KEY_RIGHT, pressed)
		return
	var gas := InputEventScreenTouch.new()
	gas.index = 0
	gas.pressed = pressed
	gas.position = ui._rects()["gas"][0]
	ui._input(gas)
	if not steer:
		return
	var touch := InputEventScreenTouch.new()
	touch.index = 1
	touch.pressed = pressed
	touch.position = Vector2(200, 400)
	ui._input(touch)
	if pressed:
		var drag := InputEventScreenDrag.new()
		drag.index = 1
		drag.position = Vector2(280, 400)
		ui._input(drag)

func _autotest() -> void:
	external = true
	Save.sound = false
	sfx.enabled = false
	await ticks(3)
	for mi in GameData.MAPS.size():
		var t0 := Time.get_ticks_msec()
		load_map(mi)
		print("== ", GameData.MAPS[mi]["id"], " 载入 ", Time.get_ticks_msec() - t0, "ms 节点 ", world.get_child_count())
		st = St.PLAY
		car.locked = true
		place_at_start()
		await ticks(150)
		world.track.query(car.global_position, -1)
		_ck(car.grounded == 4 and absf(car.global_position.y - world.track.q_y) < 0.25 and car.speed < 0.3, "静置：着地 %d 高差 %.3f 车速 %.2f" % [car.grounded, car.global_position.y - world.track.q_y, car.speed])
		car.locked = false
		# 自动漂移整圈（运动学走线，往下打射线贴地）：可撞障碍先关掉——黑潮发夹弯有两只集装箱压在路上（场景数据的问题，
		# race_test._obst_on_road 报成 warning），走线会被抬上集装箱顶；这一项只测走线和贴地
		_obstacles_on(false)
		var ta := Time.get_ticks_msec()
		score.reset()
		begin_auto()
		var plan_ms := Time.get_ticks_msec() - ta
		var a := car.auto
		var maxlat := 0.0
		var bad := false
		var ymin := 1e9
		var gap := 0.0
		# 最多等 200 秒（老图自动一圈 57–90 秒）；v2.14 的两张新图 6.2–6.5 km、发夹 R≈26 m，按平均 25 m/s 放宽（银岭峠约 261 秒）
		var cap_s := maxf(200.0, world.track.length / 25.0)
		for i in int(120.0 * cap_s):
			await get_tree().physics_frame
			if car.auto == null or a.done:
				break
			if i % 4 == 0:
				world.track.query(a.xf.origin, -1 if i % 40 == 0 else car.hint)
				maxlat = maxf(maxlat, absf(world.track.q_lat))
				gap = maxf(gap, absf(a.xf.origin.y - world.track.q_y))
				if not a.xf.origin.is_finite() or not a.xf.basis.is_finite():
					bad = true
		_obstacles_on(true)
		_ck(not bad and a.done and maxlat < 6.5 and gap < 0.6, "自动一圈：完成=%s 用时 %.1fs 最高 %.0fkm/h 漂移占比 %d%% 360=%d/%d 最大横偏 %.1fm 高差 %.2f 规划 %dms 得分 %d" % [a.done, a.t, a.vmax * 3.6, int(a.drift_frac * 100), a.spins_done, a.spins.size(), maxlat, gap, plan_ms, score.total + int(score.current)])
		_ck(a.spins.size() >= 2, "自动 360 次数 %d" % a.spins.size())
		await ticks(30)
		_ck(car.auto == null and car.speed < 1.0, "自动跑完复位：车速 %.2f" % car.speed)
		# 起步加速：竞速图沿赛道打方向全油门 3 秒。Fuji / Kuroshio 的起点就在弯口，不打方向直冲约 45 米（2.7 秒）会撞上外侧护墙，
		# v2.12 的撞击扣速 / 失速把车速压到 70 左右——那是撞墙惩罚该有的效果，不是加速慢（v2.11 虚拟墙只扣 hit·1%，所以以前直冲也能过）。
		# 游乐场没有护墙，照旧直线（后面“乱开”的起始状态和以前一样）
		place_at_start()
		await ticks(30)
		var imp0 := car.wall_impacts
		if free_map():
			await hold(3.0, 1, 0, 0, false)
		else:
			await _drive_track(3.0)
		_ck(car.kmh > 85.0, "3 秒加速到 %.0f（%s，撞墙 %d 次，失速剩 %.2fs）" % [car.kmh, "直线" if free_map() else "沿赛道打方向", car.wall_impacts - imp0, car.stun_t])
		# 撞墙：满舵开 6 秒，不出护墙、不翻、不 NaN。规格14 §1.1 起游戏里没有护墙：竞速图这一段测试自己立一道虚拟护墙（car.wall_lat，同以前的护墙），
		# 真实的护栏碰撞带（§2.3，只在危险路段）临时关掉，免得车先撞上它（撞真实碰撞带的结算在 --racetest 里单独测），测完拆掉 / 打开
		if not free_map():
			car.wall_lat = Track.ROAD_HW
			_real_walls(false)
		await hold(6.0, 1, 0, 1, false)
		world.track.query(car.global_position, -1)
		# 游乐场满舵乱开会开上倾角椭圆（坡面最陡约 60°），只要求没翻
		_ck(car.global_position.is_finite() and (free_map() or absf(world.track.q_lat) < 9.2) and car.global_transform.basis.y.y > (0.2 if free_map() else 0.5), "乱开：横偏 %.1f 竖直 %.2f 车速 %.0f" % [world.track.q_lat, car.global_transform.basis.y.y, car.kmh])
		if not free_map():
			await _wall_test()
		car.wall_lat = 0.0
		_real_walls(true)
	# 后面的操控 / 坡道 / 游乐场 / 撞箱墙都在训练场上测：v2.14 起地图表里训练场后面还有两张新图（顺序同 UE），上面的循环最后载的不再是训练场
	load_map(GameData.map_index("TrainingPark"))
	st = St.PLAY
	car.locked = false
	place_at_start()
	await ticks(30)
	# ---- 操控（训练场平地）
	for asst in 3:
		for ci in [0, 2, 6]:
			car.set_car(ci, 0)
			car.assist = asst
			var tag := "%s/%s" % [GameData.ASSISTS[asst], car.info["name"]]
			car.teleport(Vector3(-290, 0.1, -345), 0.0, Vector3(30, 0, 0))
			await hold(0.3, 1, 0, 0, false)
			var mx := 0.0
			for i in 120:
				car.in_steer = -0.3
				car.in_throttle = 0.8
				await get_tree().physics_frame
				mx = maxf(mx, absf(car.beta))
			_ck(mx < 5.0, "%s 小舵量最大侧滑 %.1f°" % [tag, mx])
			await hold(0.8, 1, 0, 0, false)
			_ck(absf(car.beta) < 2.0, "%s 松方向后侧滑 %.1f°" % [tag, car.beta])
			car.teleport(Vector3(-290, 0.1, -345), 0.0, Vector3(34, 0, 0))
			await hold(0.2, 1, 0, 0, false)
			if asst < 2:
				await hold(0.35, 1, 0, -1, true)
				var mxd := 0.0
				for i in 240:
					car.in_steer = -0.8
					car.in_throttle = 1.0
					car.in_hand = false
					await get_tree().physics_frame
					mxd = maxf(mxd, car.slip_deg)
				var on := car.drift_on
				var tz := 0.0
				while tz < 3.0:
					car.in_steer = 0.0
					await get_tree().physics_frame
					tz += 1.0 / 120.0
					if absf(car.beta) < 3.0 and not car.drift_on:
						break
				_ck(on and mxd > 22.0 and mxd < 70.0 and tz < 1.6, "%s 漂移角 %.0f° 保持=%s 松方向 %.2fs 回正 车速 %.0f" % [tag, mxd, on, tz, car.kmh])
			else:
				# 拟真：手刹+满舵 0.9s 甩过 90°，松手后不拉回，车尾朝前稳住一直倒着滑（Windows v2.10）
				_trk_reset()
				await _run(0.9, 1, 0, 1, true)
				var rot := _pabs
				await _run(3.0, 0, 0, 0, false)
				var ap := absf(car.beta)
				var yr := absf(rad_to_deg(car.angular_velocity.y))
				_ck(rot > 100.0 and ap > 165.0 and yr < 15.0 and car.sim_free and _flat(), "%s 手刹+满舵 0.9s 车头甩过 %.0f°，松手 3 秒后 ψ %.0f° 横摆 %.0f°/s %.0fkm/h（倒着滑）" % [tag, rot, ap, yr, car.kmh])
	await _test_tune_drive()
	await _test_training()
	await _manual_test()
	await _sim_tests()
	await _pro_tests()
	await _turn_tests()
	await _boost_test()
	await _item_tests()
	# 物理回归（physics_tests.gd）：贴墙过弯更慢、游乐场翻滚环 / 半管 / 碗池不当成墙
	await PhysicsTests.run(self)
	_net_v2_tests()
	_update_tests()
	car.set_car(0, 0)
	car.assist = 0
	# 倒车
	car.teleport(Vector3(-300, 0.1, 20), 0.0)
	await ticks(60)
	await hold(1.5, 0, 1, 0, false)
	_ck(car.reverse and car.linear_velocity.x < -2.0, "倒车 %.1f m/s" % car.linear_velocity.x)
	await hold(1.2, 1, 0, 0, false)
	_ck(car.linear_velocity.x > 1.0, "倒车后前进 %.1f m/s" % car.linear_velocity.x)
	# 坡道
	for r in [["08 度", -190.0, 330.0, 0.0, 160.0, 5.0], ["20 度", -190.0, 270.0, 0.0, 150.0, 6.0], ["28 度", -190.0, 240.0, 0.0, 140.0, 6.5], ["断桥", -190.0, 180.0, 0.0, 110.0, 5.5], ["波浪", -190.0, 150.0, 0.0, 100.0, 6.0], ["超级跳台", -260.0, -265.0, 0.0, 190.0, 8.0], ["金字塔", -112.0, -170.0, 90.0, 90.0, 5.0], ["立交桥", 78.0, -110.0, 90.0, 100.0, 6.0]]:
		var yaw := deg_to_rad(r[3])
		var v := Vector3(cos(yaw), 0, sin(yaw)) * float(r[4]) / 3.6
		car.teleport(Vector3(r[1], 0.1, r[2]), yaw, v)
		var air := 0.0
		var top := 0.0
		var minup := 1.0
		# 诊断（只打印）：这一遍里算作撞击 / 起飞 / 有墙接触的次数和最长失速——坡面、坡顶边沿被当成墙时这里不为 0
		var imp0 := car.wall_impacts
		var lau0 := car.launches
		var ws0 := car.wall_steps
		var stun := 0.0
		for i in int(float(r[5]) * 120.0):
			car.in_throttle = 1.0 if car.kmh < float(r[4]) else 0.3
			car.in_steer = clampf(wrapf(yaw - car.heading(), -PI, PI) * 3.0, -0.5, 0.5)
			await get_tree().physics_frame
			if car.grounded < 2:
				air += 1.0 / 120.0
			top = maxf(top, car.global_position.y)
			minup = minf(minup, car.global_transform.basis.y.y)
			stun = maxf(stun, car.stun_t)
		_ck(minup > 0.35 and car.global_transform.basis.y.y > 0.8 and car.global_position.y > -0.6, "坡道 %s：腾空 %.2fs 最高 %.1fm 最小竖直 %.2f 结束竖直 %.2f 车速 %.0f（撞击 %d 次、起飞 %d 次、墙接触 %d 步、最长失速 %.2fs）" % [r[0], air, top, minup, car.global_transform.basis.y.y, car.kmh,
			car.wall_impacts - imp0, car.launches - lau0, car.wall_steps - ws0, stun])
	# 游乐场扩建（Windows v2.11 -ApexBenchRamps 新增的 8 项，起点、方向、车速、时长照抄）
	# 种类：j 跳（全程不许歪过竖直 0.35）、s 陡面（半管 / 碗池，只看最后没翻）、l 翻滚环（要转过顶）、w 墙骑弯（绕圆心 (260,960) 半径 70m 开）
	for r in [["翻滚环", -18.5, 1127.0, 9.8, 120.0, 7.0, "l"], ["巨跳12", 560.0, -1250.0, 0.0, 160.0, 16.0, "j"], ["巨跳34", 560.0, -890.0, 0.0, 200.0, 18.0, "j"], ["高台42", 520.0, 1300.0, 0.0, 180.0, 16.0, "j"], ["长半管", -450.0, 1290.0, 0.0, 100.0, 6.0, "s"], ["墙骑弯", 308.0, 901.0, 63.0, 110.0, 8.0, "w"], ["大碗池", 1200.0, 760.0, 90.0, 90.0, 13.0, "s"], ["越野环", -400.0, -650.0, 83.0, 90.0, 8.0, "j"]]:
		var yaw := deg_to_rad(r[3])
		var tgt := float(r[4])
		# 放到地面上：越野环起点的土地高 2.1m，按 UE 的 0.45m 放会在土地网格底下开（UE 的单面碰撞直接穿出去，移动版是双面碰撞会被土地底面卡住）
		var gq := PhysicsRayQueryParameters3D.create(Vector3(r[1], 8.0, r[2]), Vector3(r[1], -1.0, r[2]), 1)
		var gh: Dictionary = car.get_world_3d().direct_space_state.intersect_ray(gq)
		var y0: float = (maxf(0.0, (gh["position"] as Vector3).y) if not gh.is_empty() else 0.0) + 0.45
		car.teleport(Vector3(r[1], y0, r[2]), yaw, Vector3(cos(yaw), 0, sin(yaw)) * tgt / 3.6 * 0.85)
		var air := 0.0
		var top := -1e9
		var minup := 1.0
		var t := 0.0
		for i in int(float(r[5]) * 120.0):
			t += 1.0 / 120.0
			# 定速开：移动版给油时不算风阻，UE 那样“到速后 0.25 油门”会一路加速（大碗池 13 秒从 90 加到 153km/h，冲出碗沿飞到 82m），
			# 和 Windows 测试里的车速（到速后稳在目标附近）对不上
			car.in_throttle = clampf((tgt - car.kmh) / 8.0, 0.0, 1.0)
			if r[6] == "w" and t > 1.2:
				var d := Vector2(car.global_position.x - 260.0, car.global_position.z - 960.0)
				var tn := Vector2(-d.y, d.x).normalized()
				var want := atan2(tn.y, tn.x) + deg_to_rad(clampf((d.length() - 70.0) * 4.0, -25.0, 25.0))
				car.in_steer = clampf(rad_to_deg(wrapf(want - car.heading(), -PI, PI)) / 12.0 + 0.25, -1.0, 1.0)
			elif car.global_transform.basis.y.y > 0.7:
				car.in_steer = clampf(wrapf(yaw - car.heading(), -PI, PI) * 3.0, -0.5, 0.5)
			else:
				car.in_steer = 0.0    # 在环里 / 陡面上不按水平航向打方向
			await get_tree().physics_frame
			if t > 0.4:
				if car.grounded < 2:
					air += 1.0 / 120.0
				minup = minf(minup, car.global_transform.basis.y.y)
			top = maxf(top, car.global_position.y)
		var v_end := car.kmh
		# 时间到了还在空中（巨跳、高台、冲出碗沿）：松开油门方向，等落地稳住 0.5 秒再看有没有翻
		car.in_throttle = 0.0
		car.in_steer = 0.0
		var extra := 0.0
		var settle := 0.0
		while extra < 12.0 and settle < 0.5:
			await get_tree().physics_frame
			extra += 1.0 / 120.0
			settle = settle + 1.0 / 120.0 if car.grounded >= 2 else 0.0
			if car.grounded < 2:
				air += 1.0 / 120.0
			minup = minf(minup, car.global_transform.basis.y.y)
			top = maxf(top, car.global_position.y)
		var upn := car.global_transform.basis.y.y
		var ok: bool = car.global_position.is_finite() and car.global_position.y > -0.6 and settle >= 0.5
		# 陡面（半管 / 碗池）可能停在墙上沿着碗沿骑（Windows 同场景结束时竖直 0.39、71km/h），只要轮子着地；其余要摆正
		if r[6] != "s":
			ok = ok and upn > 0.8
		if r[6] == "j":
			ok = ok and minup > 0.35
		elif r[6] == "l":
			ok = ok and minup < -0.5
		_ck(ok, "游乐场 %s：腾空 %.2fs 最高 %.1fm 最小竖直 %.2f 到时车速 %.0f，落地稳住（多等 %.1fs）竖直 %.2f 位置 (%.0f, %.0f)" % [r[0], air, top, minup, v_end, extra, upn, car.global_position.x, car.global_position.z])
	# 撞道具（先把车停到起点，别让它带着油门撞进新布局里的道具）
	place_at_start()
	await hold(1.0, 0, 1, 0, false)
	world.reset_props()
	await ticks(60)
	var still := world.moved_props()
	_moved_report("静置")
	car.teleport(Vector3(60, 0.1, -10), 0.0, Vector3(38, 0, 0))
	await hold(3.0, 1, 0, 0, false)
	var mv := world.moved_props()
	_ck(still == 0 and mv >= 6 and car.global_transform.basis.y.y > 0.8, "撞箱墙：静置移动 %d，撞动 %d，车速 %.0f 竖直 %.2f" % [still, mv, car.kmh, car.global_transform.basis.y.y])
	# 车还压在箱堆里，走真实的“连按两次复位”
	car.teleport(Vector3(125, 0.1, -10), 0.0)
	car.in_throttle = 0.0
	car.in_brake = 1.0
	await ticks(30)
	st = St.PLAY
	_on_action("reset")
	await ticks(4)
	_on_action("reset")
	await ticks(60)
	_moved_report("复位后")
	_ck(world.moved_props() == 0, "连按两次复位：道具复原 %d" % world.moved_props())
	car.in_brake = 0.0
	_ck(car.global_position.distance_to(Vector3(125, 0.1, -10)) > 20.0, "连按两次复位：回到起点 %s" % str(car.global_position))
	# 动态分辨率与兜底档（规格14 §4.2 G8：掉帧先减负——4 倍 MSAA 降 2 倍、树的低模距离和散布半径缩短——分辨率不动；
	# 还掉帧才降分辨率，到底再关抗锯齿、再降分辨率、关阴影）
	var vp3 := get_viewport()
	perf.fixed_scale = 0.0
	perf.setup(2)
	perf.native = 120.0
	perf.target = 120.0
	perf.lo = 0.5
	perf.hi = 0.9
	perf.scale = 0.9
	perf._cap = 0.9
	for q in 4:
		perf.fps = 85.0
		perf.low_fps = 60.0
		perf._decide()
	_ck(perf.trim == 1 and is_equal_approx(perf.scale, 0.9) and vp3.msaa_3d == Viewport.MSAA_2X and world.lod_k < 0.9,
		"掉帧先减负：减负 %d、比例 %.2f（不动）、MSAA %d（4 倍降 2 倍）、树的低模距离 ×%.2f" % [perf.trim, perf.scale, vp3.msaa_3d, world.lod_k])
	for q in 116:
		perf.fps = 85.0
		perf.low_fps = 60.0
		perf._decide()
	_ck(perf.scale < 0.45 and perf.step == 3 and not world.sun.shadow_enabled, "掉帧兜底：比例 %.2f 档 %d" % [perf.scale, perf.step])
	# 减负的还原：分辨率回满、稳了 8 秒（离减负 20 秒以上）才把 MSAA、树的距离还回去；还回去马上又掉帧 → 再减负，60 秒内不再试
	perf.setup(2)
	perf.native = 120.0
	perf.target = 120.0
	perf.lo = 0.5
	perf.hi = 0.9
	perf.scale = 0.9
	perf._cap = 0.9
	for q in 4:
		perf.fps = 100.0
		perf.low_fps = 80.0
		perf._decide()
	var tr1 := perf.trim
	var back_q := -1
	for q in 80:
		perf.fps = 125.0
		perf.low_fps = 110.0
		perf._slow = 0
		perf._decide()
		if perf.trim == 0:
			back_q = q
			break
	_ck(tr1 == 1 and perf.trim == 0 and back_q >= 39 and vp3.msaa_3d == Viewport.MSAA_4X and is_equal_approx(world.lod_k, 1.0) and is_equal_approx(perf.scale, 0.9),
		"减负还原：第 %d 次判断（%.1f 秒）还回去，MSAA %d、树的距离 ×%.2f、比例 %.2f" % [back_q, back_q * 0.5, vp3.msaa_3d, world.lod_k, perf.scale])
	for q in 4:
		perf.fps = 100.0
		perf.low_fps = 80.0
		perf._decide()
	for q in 60:
		perf.fps = 125.0
		perf.low_fps = 110.0
		perf._slow = 0
		perf._decide()
	_ck(perf.trim == 1 and perf._trim_hold > 0.0 and is_equal_approx(perf.scale, 0.9), "还原后马上又掉帧：再减负，还要 %.0f 秒才再试，比例 %.2f 不动" % [perf._trim_hold, perf.scale])
	perf.setup(1)
	perf.native = 120.0
	perf.target = 120.0
	perf.lo = 0.5
	perf.hi = 0.9
	perf.scale = 0.9
	for q in 60:
		perf.fps = 60.0
		perf.low_fps = 58.0
		perf._decide()
	_ck(perf.target == 60.0 and perf.step == 0 and world.sun.shadow_enabled, "低电量 60Hz：目标 %.0f 档 %d" % [perf.target, perf.step])
	for q in 30:
		perf.fps = 60.0
		perf._decide()
	var sc60 := perf.scale
	perf.fps = 118.0
	perf._decide()
	_ck(perf.target == 120.0 and sc60 > 0.6, "恢复高刷：目标 %.0f 比例 %.2f" % [perf.target, sc60])
	# 极致档跟随刷新率。手机和 Mac 分别检查各自的散布距离、档位说明和精致档阴影。
	# 测试跑的是无头 / Mobile 渲染器：不提供 Forward+、不开它的效果；覆盖文件的写 / 删用测试路径（不碰真正的 user://apex_render.cfg）
	var q_keep := Save.quality
	var tier_label := "极致 · 两级阴影" if Desk.active else "极致 · 跟随刷新率"
	var fine_shadow := DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if Desk.active else DirectionalLight3D.SHADOW_ORTHOGONAL
	_on_action("set_q:3")
	var q3 := [Save.quality == 3, world.quality == 3, perf.quality == 3, Engine.max_fps == 0, perf.target == perf.native,
		world.sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, world.env.glow_enabled, perf.msaa() == Viewport.MSAA_4X,
		Gfx.scatter_radius(3) == (72.0 if Desk.active else 64.0), not world.env.ssao_enabled, not world.env.ssr_enabled, not Gfx.fplus_ok(), Ui._q_desc().begins_with(tier_label)]
	_on_action("set_q:2")
	var q2 := [Engine.max_fps == 0, world.sun.directional_shadow_mode == fine_shadow, is_equal_approx(world.sun.directional_shadow_max_distance, 180.0 if Desk.active else 70.0),
		perf.msaa() == Viewport.MSAA_4X]
	_ck(not q3.has(false) and not q2.has(false), "极致画质（%s）：%s；换回精致 %s" % ["Mac" if Desk.active else "手机", str(q3), str(q2)])
	# 模拟 120 Hz 设备长时间过载，再恢复。检查渲染状态和实际视口，不只看比例。
	perf.setup(3)
	perf.native = 120.0
	perf.target = 120.0
	perf.lo = 0.55
	perf.hi = 1.0
	for i in 80:
		perf.fps = 42.0
		perf.low_fps = 31.0
		perf._decide()
	_ck(perf.step == 3 and perf.cheap and not world.sun.shadow_enabled, "持续过载进入最后兜底档")
	for i in 240:
		perf.fps = 120.0
		perf.low_fps = 119.0
		perf._decide()
	_ck(perf.step == 0 and not perf.cheap and perf.trim == 0 and is_equal_approx(perf.scale, 1.0)
		and is_equal_approx(perf.lo, 0.55) and world.sun.shadow_enabled and vp3.msaa_3d == Viewport.MSAA_4X,
		"极致恢复原下限、满分辨率、阴影和 4 倍抗锯齿")
	perf.gpu_ms = 3.0
	perf.cpu_ms = 12.0
	perf.fps = 77.0
	for i in 40:
		perf._decide()
	_ck(perf.trim == 1 and perf.cheap and perf.step == 0 and perf.scale == 1.0, "CPU 瓶颈保留分辨率")
	perf.hot = true
	perf.fps = 120.0
	for i in 60:
		perf._decide()
	_ck(perf.cheap and perf.trim == 1, "过热期间暂缓回升")
	perf.hot = false
	perf.fps = 60.0
	perf._observe_refresh(60.0)
	var at_60 := perf.target == 60.0
	perf._observe_refresh(120.0)
	_ck(at_60 and perf.target == 120.0 and Engine.max_fps == 0, "系统从 60 Hz 切回 120 Hz 时立即恢复预算")
	var tp := "user://t_render.cfg"
	Gfx.want_fplus(true, tp)
	var rc := ConfigFile.new()
	var fp_w := rc.load(tp) == OK and String(rc.get_value("rendering", "renderer/rendering_method", "")) == "forward_plus" \
		and String(rc.get_value("rendering", "renderer/rendering_method.mobile", "")) == "forward_plus"
	Gfx.want_fplus(false, tp)
	var ov := String(ProjectSettings.get_setting("application/config/project_settings_override", ""))
	_ck(fp_w and not FileAccess.file_exists(tp) and ov == Gfx.RENDER_CFG and not FileAccess.file_exists(Gfx.RENDER_CFG),
		"Forward+ 覆盖文件：写出来能读回 forward_plus %s、删掉 %s；工程指向 %s" % [fp_w, not FileAccess.file_exists(tp), ov])
	_on_action("set_q:%d" % q_keep)
	perf.setup(Save.quality)
	# 存档写读一遍（平时测试不落盘）
	var keep := [Save.map, Save.car, Save.paints.duplicate(), Save.weather.duplicate(), Save.best.duplicate(), Save.steer_sens]
	Save.persist = true
	Save.path = "user://apex_test.cfg"
	Save.map = 2
	Save.car = 3
	Save.paints[3] = 6
	Save.weather[2] = 1
	Save.steer_sens = 1.35
	Save.best = {"FujiSakura_0": 12345.0}
	Save.store()
	Save.map = 0
	Save.car = 0
	Save.paints = []
	for i in GameData.cars.size():
		Save.paints.append(0)
	Save.weather = []
	Save.fit_weather()
	Save.best = {}
	Save.steer_sens = 1.0
	Save.load_cfg()
	_ck(Save.map == 2 and Save.car == 3 and int(Save.paints[3]) == 6 and int(Save.weather[2]) == 1 and is_equal_approx(Save.steer_sens, 1.35) and is_equal_approx(float(Save.best.get("FujiSakura_0", 0.0)), 12345.0), "存档写读")
	var tuned_factory: Dictionary = GameData.cars[Save.car]
	Save.save_tune(tuned_factory, [-1, 1, 0, 0, 0, 0], 4)
	Save.tunes = {}
	Save.kits = {}
	Save.active_tunes = {}
	Save.load_cfg()
	_ck(Save.tune_for(tuned_factory)[0] == -1 and Save.kit_for(tuned_factory.id) == 4, "调校按车型写盘重读")
	var drafts := Save.tuning_set_for(tuned_factory)
	drafts[1] = {"points": [184, -50, -50, -34, -25, -25], "kit": 341}
	drafts[2] = {"points": [-10, 50, -10, -10, -10, -10], "kit": 682}
	_ck(Save.save_tuning_set(tuned_factory, drafts, 2), "三套调校一起写入")
	Save.set_training(tuned_factory, 2, 0, false, Vector2(2.5, 32.75))
	Save.store()
	Save.training = {}
	Save.tunes = {}
	Save.kits = {}
	Save.active_tunes = {}
	Save.load_cfg()
	_ck(Save.tuning_set_for(tuned_factory) == drafts and Save.tuning_slot(tuned_factory.id) == 2
		and Save.kit_for(tuned_factory.id) == 682, "三组与启用项重读，保留超过 10 点的配点")
	_ck(Save.training_for(tuned_factory, 2, 0, false) == Vector2(2.5, 32.75), "游乐场实测写盘重读")
	var invalid := drafts.duplicate(true)
	invalid[1].points[1] = 12
	_ck(not Save.save_tuning_set(tuned_factory, invalid, 0) and not Save.save_tuning_set(tuned_factory, drafts, 3)
		and Save.tuning_set_for(tuned_factory) == drafts, "拒绝损坏的草稿或越界的启用项")
	var pending := Save.path + ".tmp"
	var blocked := DirAccess.make_dir_absolute(pending) == OK
	var failed := blocked and not Save.save_tune(tuned_factory, CarTune.STOCK, 0)
	if blocked:
		DirAccess.remove_absolute(pending)
	_ck(failed and Save.tuning_set_for(tuned_factory) == drafts and Save.tuning_slot(tuned_factory.id) == 2, "写盘失败恢复全部方案")
	Save.load_cfg()
	_ck(Save.tuning_set_for(tuned_factory) == drafts and Save.tuning_slot(tuned_factory.id) == 2, "失败后旧档仍可读取")
	# 老存档（v2.13 只有 7 辆车的漆色）：前 7 辆保留，后面的车按 cars.json 的默认漆补齐，选到哪辆都不越界
	var old_cfg := ConfigFile.new()
	old_cfg.load(Save.path)
	old_cfg.erase_section_key("g", "active_tunes")
	old_cfg.erase_section_key("g", "training")
	old_cfg.erase_section_key("g", "tuning_laps")
	old_cfg.set_value("g", "tunes", {tuned_factory.id: drafts[0].points})
	old_cfg.set_value("g", "kits", {tuned_factory.id: 4})
	old_cfg.save(Save.path)
	Save.tuning_laps = {"stale": 0.0}
	Save.load_cfg()
	_ck(Save.tuning_laps.is_empty(), "旧档无方案圈速，不从全图纪录推断")
	_ck(Save.tuning_slot(tuned_factory.id) == 0 and Save.tune_for(tuned_factory) == drafts[0].points
		and Save.kit_for(tuned_factory.id) == 4 and Save.tune_for(tuned_factory, 1) == CarTune.STOCK, "旧单组存档自动归入 A")
	Save.active_tunes[tuned_factory.id] = 9
	Save.tunes[tuned_factory.id] = [42]
	Save.kits[tuned_factory.id] = "bad"
	_ck(Save.tuning_slot(tuned_factory.id) == 0 and Save.tune_for(tuned_factory) == CarTune.STOCK
		and Save.kit_for(tuned_factory.id) == 0, "损坏的选中项和参数回退到原厂")
	old_cfg.erase_section_key("g", "tunes")
	old_cfg.erase_section_key("g", "kits")
	old_cfg.set_value("g", "paints", [1, 1, 1, 1, 1, 1, 1])
	old_cfg.save(Save.path)
	Save.load_cfg()
	_ck(Save.tune_for(tuned_factory) == CarTune.STOCK, "老存档默认原厂调校")
	var dp := GameData.default_paints()
	_ck(Save.paints.size() == GameData.cars.size() and int(Save.paints[6]) == 1 and (GameData.cars.size() <= 7 or int(Save.paints[GameData.cars.size() - 1]) == int(dp[GameData.cars.size() - 1])),
		"老存档 7 辆的漆色补到 %d 辆：%s" % [Save.paints.size(), str(Save.paints)])
	# 老存档（v2.13 只有 4 张图的天气）：前 4 张照收，新图补 0；两张新图排在最后，存的地图下标（这里 3 = 游乐场）不变
	old_cfg.set_value("g", "weather", [2, 1, 0, 1])
	old_cfg.set_value("g", "map", 3)
	old_cfg.save(Save.path)
	Save.load_cfg()
	_ck(Save.weather.size() == GameData.MAPS.size() and Save.weather.slice(0, 4) == [2, 1, 0, 1] and int(Save.weather[GameData.MAPS.size() - 1]) == 0 and Save.map == 3 and String(GameData.MAPS[Save.map]["id"]) == "TrainingPark",
		"老存档 4 张图的天气补到 %d 张：%s，选的图还是 %s" % [Save.weather.size(), str(Save.weather), String(GameData.MAPS[Save.map]["id"])])
	Save.persist = false
	Save.map = keep[0]
	Save.car = keep[1]
	Save.paints = keep[2]
	Save.weather = keep[3]
	Save.best = keep[4]
	Save.steer_sens = keep[5]
	# 界面：所有按钮走一遍
	external = false
	for sid in ["help", "back", "settings", "credits", "back2", "set_steer:1", "set_steer:2", "set_steer:0", "set_gas:1", "set_gas:0", "set_q:0", "set_q:2", "set_q:1", "set_fps:0", "set_fps:1", "set_hap:0", "set_hap:1", "back", "car:1", "car:-1", "paint:3", "mode:1", "mode:0", "assist:2", "assist:0", "weather:1", "weather:2", "weather:0"]:
		_on_action(sid)
		await ticks(2)
	goto_menu()
	await _test_tune_menu()
	# 主菜单地图卡片：用真实触摸逐张点（Windows 版 v2.6 修过第 4 张卡片点不了；v2.14 六张卡挤在同一行，最后一张也要点得到），点开始确认进的是训练场
	goto_menu()
	for mi in [0, GameData.MAPS.size() - 1, GameData.map_index("TrainingPark")]:
		await _tap("map:%d" % mi)
		await ticks(20)
		_ck(st == St.MENU and loaded_map == mi and Save.map == mi and ui.screen == "menu", "点地图卡 %d：载入 %d" % [mi + 1, loaded_map])
	await _tap("start")
	await ticks(120 * 4)
	_ck(st == St.PLAY and free_map() and not car.locked, "训练场卡片 → 开始：进的是 %s" % GameData.MAPS[loaded_map]["id"])
	_on_action("menu")
	await ticks(4)
	await _tap("map:0")
	await ticks(20)
	_ck(st == St.MENU and loaded_map == 0, "菜单换图 %d" % loaded_map)
	_on_action("start")
	await ticks(120 * 4)
	_ck(st == St.PLAY and not car.locked, "开赛倒计时")
	_on_action("pause")
	await get_tree().process_frame
	_ck(st == St.PAUSE, "暂停")
	_on_action("resume")
	await ticks(10)
	_ck(st == St.PLAY, "继续")
	# 安卓返回键：游戏中 → 暂停；设置 → 回暂停；暂停 → 继续
	go_back()
	await get_tree().process_frame
	_ck(st == St.PAUSE and ui.screen == "pause", "返回键：游戏中打开暂停")
	_on_action("settings")
	go_back()
	await get_tree().process_frame
	_ck(ui.screen == "pause", "返回键：设置回到暂停")
	go_back()
	await ticks(10)
	_ck(st == St.PLAY and ui.screen == "play", "返回键：暂停里继续")
	_test_drive_input(true, true)
	await ticks(60)
	_ck(ui.thr_out > 0.9 and ui.steer_out > 0.6 and car.in_throttle > 0.9, "%s：油门 %.1f 方向 %.2f" % ["键盘" if Desk.active else "触控", ui.thr_out, ui.steer_out])
	_test_drive_input(false, true)
	await ticks(4)
	_ck(ui.thr_out < 0.1 and absf(ui.steer_out) < 0.05, "松手归零")
	_on_action("auto")
	await ticks(120 * 3 + 200)
	_ck(car.auto != null, "菜单启动自动漂移")
	_test_drive_input(true)
	await ticks(10)
	_ck(car.auto == null, "碰油门接管")
	_test_drive_input(false)
	_on_action("menu")
	await ticks(5)
	# 返回键：帮助 → 菜单；主菜单上桌面版弹确认框，手机提示再按一次。
	_on_action("help")
	go_back()
	await ticks(2)
	_ck(ui.screen == "menu", "返回键：帮助回菜单")
	go_back()
	await ticks(2)
	if Desk.active:
		_ck(st == St.MENU and ui.quit_modal, "主菜单返回键打开退出确认框")
		go_back()
		_ck(st == St.MENU and not ui.quit_modal, "再次返回取消退出")
	else:
		_ck(st == St.MENU and ui.toast != "" and not get_tree().quit_on_go_back, "返回键：主菜单只提示不退出")
	await _v214_ui_tests()
	# 本机裁判（规格13 §3.6）：整个 autotest 里单机 PLAY 的部分裁判都在查（四张图静置 / 加速 / 乱开 / 撞墙、操控、拟真、
	# 坡道和游乐场跳台、撞道具、复位、菜单开赛……；摆车都走 teleport，算复位），裁判分最高要 < 10，没判过无效；本机自检没有误报
	_ck(Referee.peak_all < 10.0 and Referee.voids == 0 and Guard.tampered == "", "本机裁判：autotest 全程裁判分最高 %.1f（< 10），判无效 %d 次，本机自检 %s"
		% [Referee.peak_all, Referee.voids, "没有误报" if Guard.tampered == "" else Guard.tampered + " " + Guard.tamper_what])
	print("AUTOTEST %s fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	get_tree().quit(0 if fails == 0 else 1)

# v2.14 界面和功能同步（ui_parity A–I）的逻辑测试
func _v214_ui_tests() -> void:
	external = true
	goto_menu()
	var keep_best: Dictionary = Save.best.duplicate()
	var keep_meta: Dictionary = Save.best_meta.duplicate()
	Save.best = {}
	Save.best_meta = {}
	# 默认漆色 = 车表（A15）、模式 3 项（A1）、衔接 2.4 秒（A4）
	_ck(GameData.default_paints().size() == GameData.cars.size() and GameData.default_paints().slice(0, 7) == [0, 5, 3, 2, 3, 6, 0] and GameData.MODES.size() == 3 and is_equal_approx(Score.GRACE, 2.4),
		"默认漆色 %s、模式 %d 项、衔接 %.1f 秒" % [str(GameData.default_paints()), GameData.MODES.size(), Score.GRACE])
	# 计分规则（规格14 §3，同 UE）：≥ 8.5 断连击、1.8–6.8 擦墙 +500 × 倍率、撞道具不加分
	# 用 main 的 score（影子是全局按名字存的，另建一个 Score 会让两边的影子打架）
	var sc := score
	sc.reset()
	sc.wall_cd = 0.0          # reset() 不清擦墙冷却：前面开局时若刚擦过墙，这里的 +500 会被冷却挡掉
	sc.drifting = true
	sc.current = 1000.0
	sc.mult = 2.0
	sc.wall(7.0)
	var c7 := sc.current
	sc.wall(2.0)
	var c2 := sc.current
	sc.wall(9.0)
	var t0 := sc.total
	sc.prop_hit()
	_ck(is_equal_approx(c7, 1000.0) and is_equal_approx(c2, 2000.0) and not sc.drifting and sc.current == 0.0 and sc.total == t0, "撞墙：7 m/s 不算擦墙、2 m/s 擦墙 +500×2、9 m/s 断连击；撞道具不加分")
	sc.reset()
	# 贴弯点（A6）：每个漂移区一个，在弯心那侧离中线约 4.6 m（黑潮外侧 4.2 m）
	for mi in [0, 2]:
		load_map(mi)
		var cps := Score.clip_points(world.track, mi == 2)
		var ok := cps.size() == world.track.zones.size() and cps.size() > 0
		for cp in cps:
			world.track.query(Vector3(cp[0].x, 0.0, cp[0].y), -1)
			ok = ok and absf(absf(world.track.q_lat) - (4.2 if mi == 2 else 4.6)) < 1.0
		_ck(ok, "%s 贴弯点 %d 个（漂移区 %d 个），都在离中线约 %.1f m 处" % [GameData.MAPS[mi]["id"], cps.size(), world.track.zones.size(), 4.2 if mi == 2 else 4.6])
	goto_menu()
	# 单机三圈竞速（A1）：开局 3 圈、冲线 → 结算；纪录（A2）：最快圈新键、最佳单漂、最大角度、最高倍率（带车型 / build）
	Save.mode = 2
	start_race(false)
	await ticks(120 * 4)
	_ck(st == St.PLAY and cur_mode == 2 and score.laps_total == 3 and solo_race(), "三圈竞速开局：%d 圈" % score.laps_total)
	score.total = 4321
	score.best = 2100
	score.peak = 47.0
	score.max_mult = 3.5
	score.best_lap = 150.0
	_on_race_lap(150.0, 1)     # 合并 race-godot 以后纪录读 Score.race_lap 报的圈
	score.time = 455.0
	score.finished = true
	await ticks(2)
	var lk := GameData.rec_key(Save.map, GameData.LAP_KEY)
	_ck(st == St.RESULT and ui.screen == "result" and (int(ui.result.get("flags", 0)) & (REC_SINGLE | REC_LAP)) == (REC_SINGLE | REC_LAP), "冲线 → 结算：%s" % str(ui.result))
	_ck(is_equal_approx(float(Save.best.get(lk, 0.0)), 150.0) and is_equal_approx(float(Save.best.get("single", 0.0)), 2100.0) and is_equal_approx(float(Save.best.get("combo", 0.0)), 3.5)
		and String(Save.best_meta.get(lk, {}).get("car", "")) == String(car.info["id"]), "纪录：最快圈（%s）%s、最佳单漂 %s、最高倍率 %s" % [lk, str(Save.best.get(lk)), str(Save.best.get("single")), str(Save.best.get("combo"))])
	_ck(not Referee.record_ok(lk, 5.0, {"car": "HeroCar"}) and Referee.record_ok(lk, 150.0, {"car": "HeroCar"}) and not Referee.record_ok("combo", 6.0) and not Referee.record_ok("peak", 200.0),
		"纪录的上下限：最快圈按 L_min 和车型查下限，倍率 ≤ 5、角度 ≤ 180")
	_ck(ui._grade(ui.result) in ["S", "A", "B", "C"], "评级 %s" % ui._grade(ui.result))
	# 自由漂移：离开时写总分（同 UE CommitSessionRecord）
	Save.mode = 0
	start_race(false)
	await ticks(120 * 4)
	score.total = 5555
	_on_action("menu")
	await ticks(2)
	_ck(is_equal_approx(float(Save.best.get(GameData.rec_key(Save.map, "0"), 0.0)), 5555.0), "自由漂移回主菜单写纪录：%s" % str(Save.best.get(GameData.rec_key(Save.map, "0"))))
	# 自动漂移（A3）：固定自由漂移开局；碰驾驶键接管 → 清分、整局不写纪录
	Save.mode = 1
	external = false
	_on_action("auto")
	await ticks(120 * 3 + 120)
	_ck(car.auto != null and cur_mode == 0 and auto_session, "三分钟挑战里开自动漂移：按自由漂移开局（模式 %d）" % cur_mode)
	_test_drive_input(true)
	await ticks(6)
	_test_drive_input(false)
	_ck(car.auto == null and score.total == 0 and ui.callout.contains("已接管"), "接管：自动取消、得分清零（%s）" % ui.callout)
	score.total = 99999
	_on_action("menu")
	await ticks(2)
	_ck(float(Save.best.get(GameData.rec_key(Save.map, "0"), 0.0)) < 99999.0, "接管过的这一局不写纪录")
	Save.mode = 0
	external = true
	# 镜头（A9）：4 个机位轮换；自动漂移开着运镜时按视角键先退出运镜
	cam.mode = 0
	for i in Cam.MODES:
		cam.cycle()
	_ck(cam.mode == 0, "视角键轮换 %d 个机位" % Cam.MODES)
	Save.director = true
	start_race(true)
	await ticks(120 * 3 + 60)
	_ck(car.auto != null and cam.director, "自动漂移开着运镜")
	for i in 600:
		await get_tree().physics_frame
		if cam._cine != 0:
			break
	var shot: int = cam._cine
	cam.cycle()
	_ck(not cam.director and cam.mode == 0, "运镜中按视角键：退出运镜（运镜切到过机位 %d）" % shot)
	_on_action("menu")
	await ticks(2)
	# 车灯（A11）
	var l0 := lights_on
	_on_action("lights")
	_ck(lights_on != l0 and car.head_l != null and car.head_l.visible == lights_on, "车灯开关")
	_on_action("lights")
	# 改键表（C2）：老存档里视角改到 G、复位改到 T → 新动作“道具”默认 G 被占，换成空着的 Y；手改出重复键整套退回默认
	Keys.load_saved({"camera": KEY_G, "reset": KEY_T})
	var uniq := {}
	for a in Keys.ACTIONS:
		uniq[Keys.key(String(a[0]))] = true
	_ck(Keys.key("camera") == KEY_G and Keys.key("reset") == KEY_T and Keys.key("item") == KEY_Y and uniq.size() == Keys.ACTIONS.size(), "改键：保留玩家的键，新动作换空键（道具 = %s）" % Keys.name("item"))
	Keys.load_saved({"camera": KEY_K, "reset": KEY_K})
	_ck(Keys.is_default(), "存档里两个动作同一个键：整套退回默认")
	Keys.load_saved({})
	# 设置页签、恢复本页默认
	for sid in ["settings", "set_tab:1", "set_man:1", "set_assist:2", "set_def", "set_tab:2", "set_tab:0", "set_mapdir:1", "set_mapdir:0", "back", "help", "help_tab:1", "help_tab:2", "help_tab:0", "back"]:
		_on_action(sid)
		await ticks(2)
	_ck(not Save.manual and Save.assist == 0 and ui.screen == "menu", "设置：操控页恢复默认（手动挡 %s、漂移辅助 %d）" % [Save.manual, Save.assist])
	Save.best = keep_best
	Save.best_meta = keep_meta
	external = false

# ------------------------------------------------------------------ 桌面版操作测试（CI）：--desktest
func _key(code: Key, down: bool) -> void:
	var e := InputEventKey.new()
	e.physical_keycode = code
	e.keycode = code
	e.pressed = down
	Input.parse_input_event(e)
	Input.flush_buffered_events()

func _press(code: Key) -> void:
	_key(code, true)
	await get_tree().process_frame
	_key(code, false)
	await get_tree().process_frame

func _desktest() -> void:
	external = false
	Save.sound = false
	sfx.enabled = false
	load_map(0)
	goto_menu()
	await ticks(30)
	_ck(Desk.active, "桌面模式已打开")
	_on_action("tuning")
	await _press(KEY_Q)
	_ck(ui.tune_slot == 2, "Q 从方案 A 切到 C")
	await _press(KEY_E)
	_ck(ui.tune_slot == 0, "E 从方案 C 切回 A")
	await _tap("tune_help")
	await _press(KEY_E)
	_ck(ui.screen == "tune_help" and ui.tune_slot == 0, "说明页屏蔽方案快捷键")
	await _press(KEY_ESCAPE)
	_ck(ui.screen == "tuning", "Esc 从属性说明回到调校")
	await _press(KEY_ESCAPE)
	ui.nav_on = false
	# Mac 画质（均衡档）：两级阴影、泛光 / 色彩调整、更远的可见距离、更高的起步分辨率
	_ck(world.dist_mul > 1.2 and world.sun.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS and world.env.glow_enabled and world.env.adjustment_enabled,
		"Mac 画质：可见距离 ×%.2f、阴影 %d、泛光 %s、超分 %s、起步分辨率 %.2f" % [world.dist_mul, world.sun.directional_shadow_mode, world.env.glow_enabled, Desk.upscaler_name(), perf.hi])
	await _press(KEY_ENTER)
	await ticks(120 * 4)
	_ck(st == St.PLAY and not car.locked, "回车开始")
	_key(KEY_W, true)
	await ticks(240)
	_ck(ui.thr_out > 0.9 and car.in_throttle > 0.9 and car.kmh > 40.0, "W 油门：车速 %.0f" % car.kmh)
	_key(KEY_A, true)
	await ticks(20)
	_ck(ui.steer_out < -0.9 and car.in_steer < -0.9, "A 左转 %.1f" % ui.steer_out)
	_key(KEY_A, false)
	_key(KEY_RIGHT, true)
	_key(KEY_SPACE, true)
	await ticks(20)
	_ck(ui.steer_out > 0.9 and car.in_hand, "→ 右转 + 空格手刹")
	_key(KEY_RIGHT, false)
	_key(KEY_SPACE, false)
	_key(KEY_W, false)
	await ticks(10)
	_ck(ui.thr_out < 0.1 and absf(ui.steer_out) < 0.05 and not car.in_hand, "松键归零")
	# 鼠标在游戏画面里按住拖动不能变成触屏方向盘 / 踏板
	for p in [Vector2(200, 400), ui._rects()["gas"][0]]:
		var t := InputEventScreenTouch.new()
		t.index = 0
		t.pressed = true
		t.position = p
		ui._input(t)
		var d := InputEventScreenDrag.new()
		d.index = 0
		d.position = p + Vector2(90, 0)
		ui._input(d)
		await ticks(20)
		_ck(ui.thr_out < 0.1 and absf(ui.steer_out) < 0.05, "游戏中鼠标拖动不驾驶（%.0f, %.0f）" % [p.x, p.y])
		t.pressed = false
		ui._input(t)
	var m0: int = cam.mode
	await _press(KEY_C)
	_ck(cam.mode == (m0 + 1) % Cam.MODES, "C 换视角（%d 个机位）" % Cam.MODES)
	# D1：H 车灯、B 按住后视、E / Q 手动挡升降挡
	var l0 := lights_on
	await _press(KEY_H)
	_ck(lights_on != l0 and car.head_l != null and car.head_l.visible == lights_on, "H 开关车灯：%s" % lights_on)
	_key(KEY_B, true)
	await ticks(2)
	_ck(cam.look_back, "按住 B 向后看")
	_key(KEY_B, false)
	await ticks(2)
	_ck(not cam.look_back, "松开 B 回到前看")
	car.manual = true
	var g0 := car.gear
	await _press(KEY_E)
	_ck(car.gear == mini(g0 + 1, 6), "E 升挡：%d → %d" % [g0, car.gear])
	await _press(KEY_Q)
	_ck(car.gear == g0, "Q 降挡：回到 %d" % car.gear)
	car.manual = Save.manual
	await _press(KEY_R)
	await ticks(30)
	_ck(car.speed < 3.0, "R 复位：车速 %.1f" % car.speed)
	await _press(KEY_ESCAPE)
	_ck(st == St.PAUSE, "Esc 暂停")
	await _press(KEY_ENTER)
	await ticks(10)
	_ck(st == St.PLAY, "回车继续")
	await _press(KEY_P)
	_ck(st == St.PAUSE, "P 暂停")
	await _tap("settings")
	await get_tree().process_frame
	var f0: bool = Save.fullscreen
	await _press(KEY_F11)
	_ck(Save.fullscreen != f0, "F11 切换全屏设置（F 让给自动漂移）")
	await _tap("set_full:1")
	_ck(Save.fullscreen, "设置页点全屏")
	await _tap("set_q:2")
	_ck(Save.quality == 2, "设置页点精致画质")
	await _tap("set_q:3")
	await get_tree().process_frame
	var mfar := 240.0 * (0.6 if world.cheap else 1.0)
	_ck(Save.quality == 3 and Engine.max_fps == 0 and is_equal_approx(world.sun.directional_shadow_max_distance, mfar) and Ui._q_desc().begins_with("极致 · "),
		"设置页点极致画质（Mac 不锁帧、阴影 %.0f 米）：%s" % [world.sun.directional_shadow_max_distance, Ui._q_desc()])
	await _tap("set_q:1")
	await _tap("back")
	await get_tree().process_frame
	_ck(ui.screen == "pause", "设置返回暂停")
	await _tap("menu")
	await ticks(5)
	_ck(st == St.MENU, "回主菜单")
	# B4：键盘导航。方向键先出焦点框（默认在“开始比赛”），再按一次移开；Z / C 换车；Esc 弹“退出游戏？”，再按 Esc 收起
	await ticks(3)
	await _press(KEY_RIGHT)
	_ck(ui.nav_on and ui.nav_id == "start", "方向键：焦点框出现在开始比赛（%s）" % ui.nav_id)
	await ticks(2)
	await _press(KEY_UP)
	_ck(ui.nav_id != "start" and ui.nav_id != "", "↑ 焦点移到 %s" % ui.nav_id)
	var c0 := Save.car
	await _press(KEY_C)
	_ck(Save.car == posmod(c0 + 1, GameData.cars.size()), "C 换下一辆车：%d → %d" % [c0, Save.car])
	await _press(KEY_Z)
	_ck(Save.car == c0, "Z 换回上一辆")
	await _press(KEY_ESCAPE)
	_ck(ui.quit_modal, "主菜单 Esc：退出确认框")
	await _press(KEY_ESCAPE)
	_ck(not ui.quit_modal and st == St.MENU, "再按 Esc 收起确认框")
	# C2：改键（设置“按键”页）：点“油门”再按 T → 油门换成 T；再改成 D（被“右转”占着）→ 两个互换；Esc 取消；方向键不能绑；恢复默认
	_on_action("settings")
	_on_action("set_tab:3")
	await ticks(3)
	await _tap("set_key:throttle")
	_ck(ui.key_capture == "throttle", "按键页：等新键")
	await _press(KEY_T)
	_ck(Keys.key("throttle") == KEY_T and ui.key_capture == "" and int(Save.keys.get("throttle", 0)) == KEY_T, "油门改成 T")
	await _tap("set_key:throttle")
	await _press(KEY_D)
	_ck(Keys.key("throttle") == KEY_D and Keys.key("right") == KEY_T, "改成 D：和右转互换（右转 = %s）" % Keys.name("right"))
	await _tap("set_key:hand")
	await _press(KEY_ESCAPE)
	_ck(ui.key_capture == "" and Keys.key("hand") == KEY_SPACE and ui.screen == "settings", "Esc 取消改键，还在设置页")
	await _tap("set_key:hand")
	await _press(KEY_UP)
	_ck(ui.key_capture == "hand" and Keys.key("hand") == KEY_SPACE, "方向键不能绑，继续等新键")
	ui.cancel_capture()
	_on_action("set_def")
	_ck(Keys.is_default() and Save.keys.is_empty(), "按键页恢复默认")
	_on_action("back")
	print("DESKTEST %s fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	get_tree().quit(0 if fails == 0 else 1)

# ------------------------------------------------------------------ 局域网联机测试（CI）：对面是 tools/net/apex_lan_peer.py
# --lantest=host：本机当房主开竞速，Python 加入、准备、跑完；--lantest=join：Python 当房主开游乐场自由驾驶，本机找到房间加入。
# --peer=<apex_lan_peer.py 的路径>；--lanshots=<目录>：沿途截图（软件 Vulkan 下跑，检查结果只看不算）
var lan_peer_pid := -1

func _lan_arg(args: PackedStringArray, k: String) -> String:
	for a in args:
		if a.begins_with(k + "="):
			return a.substr(k.length() + 1)
	return ""

# Python 参考端（tools/net/apex_lan_peer.py）。内容版本按本机 Net.CONTENT 跑：参考端归 UE 那一路改（v2.14 的参考端还没并进来时它还是 2.13，
# 版本不同就进不了房间）。只在测试进程里把它的 CONTENT 换掉，协议本身（PROTO 2、60 字节车辆记录）两边一样；参考端已经是这个版本时什么都不换
const LAN_PY_BOOT := """import re, sys
p = sys.argv[1]
src = open(p, encoding="utf-8").read()
src = re.sub(r'^CONTENT = "[^"]*"', 'CONTENT = "%s"', src, count=1, flags=re.M)
sys.argv = sys.argv[1:]
exec(compile(src, p, "exec"), {"__name__": "__main__", "__file__": p})
"""

# v2.14 的 Python 参考端不给 --track-len 时按房间地图的 L_route / L_min 查进度和成绩（规格14 §1.12）：测试里比赛只跑几十秒、本机提前冲线的，
# Python 房主加 --track-len=-1（同 v2.13：不查），本机当房主提前冲线时 Python 客户端加 --no-host-finish-check
func _lan_py(peer: String, extra: Array) -> void:
	var argv := PackedStringArray([peer])
	if not FileAccess.get_file_as_string(peer).contains('CONTENT = "%s"' % Net.CONTENT):
		argv = PackedStringArray(["-c", LAN_PY_BOOT % Net.CONTENT, peer])
	for e in extra:
		argv.append(String(e))
	lan_peer_pid = OS.create_process("python" if OS.get_name() == "Windows" else "python3", argv)
	print("[LAN] python 对端 pid=%d（内容版本按 %s）%s" % [lan_peer_pid, Net.CONTENT, " ".join(argv.slice(2))])

func _lan_until(cond: Callable, sec: float, what: String) -> bool:
	var t0 := Net.now()
	while not cond.call():
		if Net.now() - t0 > sec:
			_ck(false, "等待超时（%.0f 秒）：%s" % [sec, what])
			return false
		await get_tree().process_frame
	print("  ...  %s（%.1f 秒）" % [what, Net.now() - t0])
	return true

# Python 对端的日志：每种事件留最后一条；"_n" = 每种事件出现了几次
func _lan_events(path: String) -> Dictionary:
	var out := {}
	var cnt := {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line == "":
			continue
		var j = JSON.parse_string(line)
		if j is Dictionary:
			var k := String(j.get("ev", ""))
			out[k] = j
			cnt[k] = int(cnt.get(k, 0)) + 1
	out["_n"] = cnt
	return out

# 往下打射线放到地面上（测试里摆车 / 算油渍位置）
func _lan_ground(p: Vector3) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 8, 0), p - Vector3(0, 30, 0), 1)
	var h := get_world_3d().direct_space_state.intersect_ray(q)
	return h.position if not h.is_empty() else p

# 本机地上某人放的某种道具（没有返回空字典）
func _lan_hazard(who: int, kind: String) -> Dictionary:
	for h in items.hazards:
		if int(h["owner"]) == who and String(h["kind"]) == kind:
			return h
	return {}

func _lan_wait_sec(sec: float) -> void:
	var t0 := Net.now()
	while Net.now() - t0 < sec:
		await get_tree().process_frame

var _lp_f := 0
var _lp_p := 0
var _lp_t := 0.0
var _lp_t0 := 0.0
var _lp_worst := 0.0
var _lp_last := 0.0

func _lan_probe_frame() -> void:
	_lp_f += 1
	var t := Net.now()
	if _lp_last > 0.0:
		_lp_worst = maxf(_lp_worst, t - _lp_last)
	_lp_last = t
	if t - _lp_t >= 1.0:
		print("  [帧] %5.1fs 画面 %d 帧 物理 %d 步 最长一帧 %.0fms 处理 %.1fms 物理 %.1fms 阶段 %s 傀儡 %d" % [t - _lp_t0, _lp_f, _lp_p, _lp_worst * 1000.0,
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0, Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0, net.phase(), puppets.size()])
		_lp_f = 0
		_lp_p = 0
		_lp_worst = 0.0
		_lp_t = t

func _lantest(role: String, args: PackedStringArray) -> void:
	external = true
	_lp_t0 = Net.now()
	_lp_t = _lp_t0
	get_tree().process_frame.connect(_lan_probe_frame)
	get_tree().physics_frame.connect(func(): _lp_p += 1)
	Save.sound = false
	sfx.enabled = false
	var peer := _lan_arg(args, "--peer")
	var shots := _lan_arg(args, "--lanshots")
	var plog := OS.get_user_data_dir() + "/lan_peer_%s.jsonl" % role
	if FileAccess.file_exists(plog):
		DirAccess.remove_absolute(plog)
	if shots != "":
		perf.fixed_scale = 1.0
		perf.apply()
	net.log_on = true
	await ticks(3)
	match role:
		"host":
			await _lantest_host(peer, plog, shots)
		"cheat":
			await _lantest_cheat(peer, plog)
		"relay_host":
			await _lantest_relay_host(peer, plog)
		"relay_client":
			await _lantest_relay_client(peer, plog)
		"relay_bg":
			await _lantest_relay_bg(peer, plog)
		"chaos_host":
			await _lantest_chaos_host(peer, plog)
		"chaos_client":
			await _lantest_chaos_client(peer, plog)
		"chaos_bomb":
			await _lantest_chaos_bomb(peer, plog)
		"items_host":
			await _lantest_items_host(peer, plog)
		"items_client":
			await _lantest_items_client(peer, plog)
		"hostcheat_client":
			await _lantest_hostcheat_client(peer, plog)
		"host_selfclose":
			await _lantest_host_selfclose(peer, plog)
		"relay_report":
			await _lantest_relay_report(peer, plog)
		"hostfx_client":
			await _lantest_hostfx_client(peer, plog)
		"v214_items_client":
			await _lantest_v214_items_client(peer, plog)
		"v214_chaos_client":
			await _lantest_v214_chaos_client(peer, plog)
		_:
			await _lantest_join(peer, plog)
	if lan_peer_pid > 0 and OS.is_process_running(lan_peer_pid):
		OS.kill(lan_peer_pid)
	_ck(Guard.tampered == "", "本机自检没有误报（%s %s）" % [Guard.tampered, Guard.tamper_what])
	net.leave()
	print("LANTEST %s %s fails=%d" % [role, "PASS" if fails == 0 else "FAIL", fails])
	get_tree().quit(0 if fails == 0 else 1)

# 撞车：前方停一辆别人的车（傀儡碰撞盒）。60 km/h 滑行撞上去：两车等质量，不该把车撞飞；
# 190 km/h 撞上去：v2.12 起要飞起来（规格 §3：互撞强度 ≥ 14 m/s 起飞）。
# 两次都放在正前方 30 m：黑潮起点在半径约 80 m 的弯上，沿车头直线约 44 m 处就到护墙（半宽 8.95 m），
# 放 60 m 的话对方车在墙外，车先擦墙减速、被墙弹起一点，根本撞不到它（CI 第一、二轮就是这样）。
func _lantest_bump() -> void:
	await _lantest_bump_at(16.7, 30.0, false)
	await _lantest_bump_at(52.8, 30.0, true)

func _lantest_bump_at(v_in: float, dist: float, expect_fly: bool) -> void:
	st = St.PLAY
	ui.screen = "play"
	car.locked = false
	var b := car.global_transform.basis
	var p0 := car.global_position
	var pz := Puppet.new()
	add_child(pz)
	pz.bumped.connect(_on_bump)
	pz.set_car(String(GameData.cars[2]["id"]), 1)
	var at := p0 + b.x * dist
	var smp := {"pos": at, "basis": b, "vel": Vector3.ZERO, "rec": {"steer": 0.0, "flags": 0}, "tele": false}
	pz.apply(smp, 1.0 / 120.0, true)
	var l0 := car.launches
	car.teleport(p0 + Vector3(0, 0.06, 0), atan2(b.x.z, b.x.x), b.x * v_in)
	car.in_throttle = 0.0
	car.in_brake = 0.0
	car.in_steer = 0.0
	car.in_hand = false
	var v0 := 0.0
	var vmin := 99.0
	var vy := 0.0
	var lift := 0.0
	for i in 420:
		await get_tree().physics_frame
		pz.apply(smp, 1.0 / 120.0, true)
		var v := car.linear_velocity.length()
		if i == 30:
			v0 = v
		if i > 30:
			vmin = minf(vmin, v)
			vy = maxf(vy, absf(car.linear_velocity.y))
			lift = maxf(lift, car.global_position.y - p0.y)
	var back := pz.box.global_position.distance_to(at + b.y * (0.22 + pz.box_h * 0.5))
	var tag := "%.0fkm/h 追尾" % (v_in * 3.6)
	_ck(pz.bumps >= 1, "%s：检测到 %d 次碰撞" % [tag, pz.bumps])
	_ck(v0 > v_in * 0.7 and vmin < v0 * 0.75, "%s：撞后减速 %.1f → %.1f m/s" % [tag, v0, vmin])
	if expect_fly:
		_ck((vy > 3.0 or lift > 1.0) and car.launches > l0, "%s：撞飞起来，最大竖直速度 %.2f m/s，最高抬起 %.2f m（起飞 %d 次）" % [tag, vy, lift, car.launches - l0])
	else:
		_ck(vy < 4.0 and lift < 1.2, "%s：没被撞飞，最大竖直速度 %.2f m/s，最高抬起 %.2f m" % [tag, vy, lift])
		_ck(back < 0.6, "%s：别人的车被撞开后拉回网络位置，差 %.2f m" % [tag, back])
	pz.queue_free()
	car.in_brake = 1.0
	await ticks(240)
	car.in_brake = 0.0
	car.teleport(p0 + Vector3(0, 0.06, 0), atan2(b.x.z, b.x.x))
	await ticks(30)

# --lantest=host 的道具流程（每条规则都走真实网络）：Python 停在 0 号箱上，房主按 force_next 依次发油渍、油渍、护盾；
# 本机压上它的油渍、自己捡 3 号箱拿冲击波用掉；Python 不持有的冲击波被拒、吃自己的油渍被收下。b0 / b3 = 0 / 3 号箱（地面），dg = 赛道方向
func _lantest_host_items(b0: Vector3, b3: Vector3, dg: Vector3, oil_g: Vector3) -> bool:
	var ok := false
	# 1) Python 停在 0 号箱上发 pick → 房主核对（离箱子 < 12 m、没幽灵位、手里空、4.5 秒内没捡过这个箱子）→ 按 force_next 发 give（油渍）
	#    → Python 收到才算拿到，再合法地放下（房主核对手里确实是油渍、位置离车 < 15 m）
	ok = await _lan_until(func(): return not _lan_hazard(1, "oil").is_empty(), 6.0, "Python 合法拿到油渍并放下")
	if not ok:
		return false
	items.force_next = "oil"            # Python 第二次捡箱子（开跑 10 秒）也给油渍
	var hz: Dictionary = _lan_hazard(1, "oil")
	var hzp: Vector3 = hz["pos"]
	_ck(hzp.distance_to(oil_g) < 1.0 and String(net.held_by.get(1, "?")) == "" and net.hazards.size() == 1, "Python 的油渍在约定位置（差 %.2f m），房主账上它手里已经空了" % hzp.distance_to(oil_g))
	# 2) Python 发一个手里没有的冲击波 → 房主拒绝：不处理、不转发，违规分 +4（ROOM_STATE 里它的 flag）
	var rx0 := int(items.stats["pulse_rx"])
	ok = await _lan_until(func(): return net.item_bad >= 1, 6.0, "Python 不持有的冲击波被房主拒绝")
	if not ok:
		return false
	await ticks(2)
	_ck(net.ac.get_score(1) >= 3.0 and int(net._player(1).get("flag", 0)) >= 3 and int(items.stats["pulse_rx"]) == rx0, "拒绝后违规分 %.1f（flag %d），本机没收到这个冲击波" % [net.ac.get_score(1), int(net._player(1).get("flag", 0))])
	# 3) 本机开过去压上 Python 的油渍：先摆到油渍左边 7 m（复位一样带 3 秒幽灵位，房主自查不算瞬移），车头朝右，幽灵结束后全油门。
	#    横着开：油渍在箱子那排前 10 m、和 2 号箱同一条横向线上，顺着赛道开压上去会打着滑冲进那排、捡到 2 号箱（CI 第三轮），
	#    手里有了道具，第 4 步自己捡 3 号箱就会被“手里不空”拒掉
	var hit0 := int(items.stats["hit"])
	var rg := Vector3(-dg.z, 0, dg.x)
	ghost_until = Net.now() + 3.0
	car.teleport(_lan_ground(oil_g - rg * 7.0) + Vector3(0, 0.06, 0), atan2(rg.z, rg.x))
	await _lan_wait_sec(3.3)
	car.in_brake = 0.0
	car.in_throttle = 1.0
	ok = await _lan_until(func(): return int(items.stats["hit"]) > hit0, 5.0, "本机压上 Python 的油渍（发 hit，房主核对后转发给 Python）")
	car.in_throttle = 0.0
	car.in_brake = 1.0
	if not ok:
		return false
	await ticks(3)
	_ck(_lan_hazard(1, "oil").is_empty() and car.hit_t > 0.0, "油渍被吃掉、本机打滑中（%.2f 秒）" % car.hit_t)
	# 4) 房主自己捡箱子走同一套核对和抽取：摆到 3 号箱后 12 m（幽灵 3 秒），等 Python 第二滩油放下、幽灵结束后让 force_next 给冲击波，开过去捡
	await _lan_wait_sec(0.8)
	_ck(items.held == "", "打滑停下后手里没有道具（%s）：第 4 步要空手去捡 3 号箱" % items.held)
	ghost_until = Net.now() + 3.0
	car.teleport(_lan_ground(b3 - dg * 12.0) + Vector3(0, 0.06, 0), atan2(dg.z, dg.x))
	ok = await _lan_until(func(): return net.hazards.size() >= 2, 14.0, "Python 第二次合法拿到油渍并放下")
	if not ok:
		return false
	# 抽给谁按槽定：Python 第三次捡箱子（开跑 16 秒）给护盾、本机捡 3 号箱给冲击波，两边谁先捡都拿对自己的那件
	#（v2.14 CI 第一轮：本机幽灵结束时正赶上 Python 第三次捡箱子，按 force_next 的冲击波被它拿走）
	items.force_for[1] = "shield"
	ok = await _lan_until(func(): return Net.now() > ghost_until + 0.4, 5.0, "本机幽灵结束")
	if not ok:
		return false
	items.force_for[0] = "pulse"
	car.in_brake = 0.0
	car.in_throttle = 1.0
	ok = await _lan_until(func(): return items.held == "pulse", 5.0, "本机开过 3 号箱：房主自己的 pick 核对通过，抽到冲击波")
	car.in_throttle = 0.0
	car.in_brake = 1.0
	if not ok:
		return false
	_on_action("item")
	_ck(items.held == "" and int(items.stats["used"]) >= 1 and String(net.held_by.get(0, "?")) == "", "本机用冲击波（房主先核对自己的事件，再发给 Python）")
	# 5) Python 报自己吃掉了自己的第二滩油（开跑 12.5 秒）→ 房主核对后本机删掉
	ok = await _lan_until(func(): return _lan_hazard(1, "oil").is_empty(), 6.0, "Python 吃掉自己的油渍（hit 核对通过）→ 本机删掉")
	# 6) Python 合法拿到护盾、用掉：车辆记录第 59 字节带护盾位，房主不算违规
	ok = await _lan_until(func(): return puppets.has(1) and (int(puppets[1].fx) & 2) != 0, 10.0, "Python 的车带护盾效果位（合法 use 之后）")
	_ck(net.item_bad == 1 and not net.peers.is_empty(), "只有那个冲击波被拒（核对不过 %d 次），Python 没被踢" % net.item_bad)
	return true

func _lantest_host(peer: String, plog: String, shots: String) -> void:
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	Save.car = 0
	car.set_car(Save.car, int(Save.paints[Save.car]))
	load_map(mi)
	goto_menu()
	await ticks(30)
	await _lantest_bump()
	# 道具（v2：拿到什么由房主发、用道具要房主核对）：Python 的假车倒计时和开跑后 18 秒都停在 0 号道具箱上（捡箱子、放油渍），
	# 车头 = 那里的赛道方向，开起来后沿 60 m 的圆往右转。0 号箱在赛道左侧（横向 −4.5）
	_net_place(0)
	await ticks(6)
	var bpts := Items.box_points(world.track, car.wall_lat)
	var b0 := _lan_ground(bpts[0])
	var b3 := _lan_ground(bpts[3])
	world.track.query(b0, -1)
	var dg := Vector3(world.track.q_dir.x, 0, world.track.q_dir.y).normalized()     # 赛道前进方向（Godot）
	var rg := Vector3(-dg.z, 0, dg.x)                                               # 向右
	var d_ue := Net.to_ue(dg)
	var a0 := atan2(-d_ue.x, d_ue.y)                     # 假车在圆上的起点角度：切线 (−sin a, cos a) = 赛道方向
	var c := Net.to_ue(b0) - Vector3(cos(a0), sin(a0), 0.0) * 60.0
	var tgt := b0
	# Python 拿到的第一个油渍放在 0 号箱后 10 m、往右 6 m（赛道横向 +1.5，离它的车 11.7 m < 15 m），本机之后开过去压上
	var oil_g := _lan_ground(b0 - dg * 10.0 + rg * 6.0)
	var oil_ue := Net.to_ue(oil_g)
	goto_menu()
	await ticks(10)
	if shots != "":
		await _cap(shots, "lan_menu", 8)
	_on_action("lan")
	_ck(ui.screen == "lan" and net.browsing, "进联机列表并开始找房间")
	_on_action("lan_name")
	_ck(ui.lan_modal == "text" and ui.lan_edit != null, "改车手名的输入框")
	if ui.lan_edit != null:
		ui.lan_edit.text = "测试车手"
	_on_action("lan_text_ok")
	_ck(Save.net_name == "测试车手" and String(net.local["name"]) == "测试车手" and ui.lan_edit == null, "车手名改好：%s" % String(net.local["name"]))
	await ticks(20)
	if shots != "":
		await _cap(shots, "lan_browse", 4)
	_on_action("lan_create")
	_on_action("lan_c_map:%d" % GameData.map_index("TrainingPark"))
	_ck(bool(ui.lan_c["free"]), "选游乐场自动换成自由驾驶")
	_on_action("lan_c_map:%d" % mi)
	_on_action("lan_c_mode:0")
	if shots != "":
		await _cap(shots, "lan_create", 4)
	_on_action("lan_c_ok")
	_ck(net.is_host() and net.active() and String(net.room["map"]) == "KuroshioCircuit" and String(net.room["mode"]) == "race" and not net.browsing, "创建竞速房间（房主不再找房间，改为在房间界面广播 ROOM）")
	# 测试比赛只跑二十几秒，“成绩不可能”一条在 --lantest=cheat 里单独测
	net.ac.skip_finish = true
	await ticks(4)
	# Python：开跑 1 / 10 / 16 秒在 0 号箱上发 pick（房主依次给油渍、油渍、护盾），拿到 0.4 秒后用掉；
	# 3 秒发一个手里没有的冲击波（应被拒）；12.5 秒报自己吃掉了自己的第二滩油；18 秒后才开车
	_lan_py(peer, ["join", "auto", "--name", "PyBot", "--car", String(GameData.cars[1]["id"]), "--ready", "--finish-after", "30", "--leave-after-results", "--no-host-finish-check",
		"--center=%.3f,%.3f,%.3f" % [c.x, c.y, c.z], "--phase=%.5f" % a0, "--park-until", "18", "--pick-box", "0", "--pick-at", "1,10,16",
		"--use-delay", "0.4", "--oil-at=%.3f,%.3f,%.3f" % [oil_ue.x, oil_ue.y, oil_ue.z], "--fake-pulse-at", "3", "--hit-own-at", "12.5",
		"--log", plog, "--quit-after", "170", "--find-timeout", "40"])
	var ok: bool = await _lan_until(func(): return net.room["players"].size() == 2, 40.0, "Python 加入房间")
	if not ok:
		return
	var py: Dictionary = net.room["players"][1]
	_ck(String(py.get("plat", "")) == "py" and String(py.get("name", "")) == "PyBot", "房间里是 Python 客户端：%s" % str(py))
	ok = await _lan_until(func(): return bool(net.room["players"][1].get("ready", false)), 10.0, "Python 准备好")
	if not ok:
		return
	_on_action("car:1")
	await ticks(4)
	_ck(String(net.local["car"]) == String(GameData.cars[Save.car]["id"]), "房间里换车同步：%s" % String(net.local["car"]))
	if shots != "":
		await _cap(shots, "lan_room", 6)
	_on_action("lan_start")
	_ck(net.phase() == "loading", "开始比赛 → 加载")
	items.force_next = "oil"            # 房主抽给任何人的下一个道具：Python 开跑 1 秒的 pick 拿到油渍
	ok = await _lan_until(func(): return net.phase() == "countdown", 40.0, "两边加载完 → 倒计时")
	if not ok:
		return
	var t_cd0 := Net.now()
	await ticks(2)
	_ck(ui.screen == "play" and st == St.COUNT and count > 1.0, "倒计时：screen=%s st=%d count=%.1f" % [ui.screen, st, count])
	ok = await _lan_until(func(): return puppets.has(1) and puppets[1].visible, 3.0, "看到 Python 的车")
	if not ok:
		return
	var pz: Puppet = puppets[1]
	await ticks(20)
	_ck(pz.global_position.distance_to(tgt) < 0.6, "Python 的车停在约定位置：差 %.2f m" % pz.global_position.distance_to(tgt))
	_ck(pz.name_tag == "PyBot" and pz.car_id == String(GameData.cars[1]["id"]), "名牌 %s、车型 %s" % [pz.name_tag, pz.car_id])
	if shots != "":
		await _cap(shots, "lan_countdown", 6)
	ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 6.0, "GO")
	if not ok:
		return
	var t_go := Net.now()
	var t_cd := t_cd0
	car.in_throttle = 0.0
	car.in_brake = 1.0
	_ck(net.items_on() and items.on and items.boxes.size() == 12 and net.item_boxes.size() == 12, "竞速道具开着：道具箱 %d 个，房主核对 pick 用 %d 个" % [items.boxes.size(), net.item_boxes.size()])
	if shots == "":
		var items_ok: bool = await _lantest_host_items(b0, b3, dg, oil_g)
		if not items_ok:
			return
	else:
		# 截图那一遍（软件 Vulkan 约 4 帧/秒，物理跟不上真实时间）：不跑道具流程，摆到 Python 的车后面拍一张比赛画面
		ghost_until = Net.now() + 3.0
		car.teleport(_lan_ground(b0 - dg * 12.0 + rg * 3.0) + Vector3(0, 0.06, 0), atan2(dg.z, dg.x))
		await _lan_wait_sec(1.0)
		await _cap(shots, "lan_race", 4)
	# Python 开跑 18 秒后才开车，起步按 24 m/s² 加速到 30 m/s，绕 60 m 的圆
	ok = await _lan_until(func(): return Net.now() - t_go > 20.5, 20.0, "Python 开起来并到速")
	if not ok:
		return
	if not puppets.has(1):
		_ck(false, "Python 的车还在（傀儡 %s）" % str(puppets.keys()))
		return
	pz = puppets[1]
	var p1 := pz.global_position
	var t1 := Net.now()
	await _lan_wait_sec(1.0)
	var el := Net.now() - t1
	var spd := 120.0 * asin(clampf(pz.global_position.distance_to(p1) / 120.0, 0.0, 1.0)) / el
	var cg := Net.to_g(c)
	var rad := Vector2(pz.global_position.x - cg.x, pz.global_position.z - cg.z).length()
	_ck(spd > 26.0 and spd < 34.0, "Python 的车在跑：%.1f m/s（应约 30，量了 %.2f 秒）" % [spd, el])
	_ck(absf(rad - 60.0) < 2.5, "Python 的车在 60 m 的圆上：半径 %.1f m（坐标换算对）" % rad)
	var me: Dictionary = net._player(0)
	_ck(int(me.get("rank", 0)) > 0, "有名次：%d" % int(me.get("rank", 0)))
	_on_action("pause")
	_ck(st == St.PAUSE and ui.screen == "pause" and net.phase() == "race", "联机暂停：只开菜单，比赛不停")
	if shots != "":
		await _cap(shots, "lan_pause", 3)
	_on_action("resume")
	_ck(st == St.PLAY and ui.screen == "play", "继续")
	await _lan_wait_sec(0.5)
	_ck(net.ac.get_score(0) < 6.0 and not net.self_flagged and net.peers.has(1) and net.ac.get_score(1) < 6.0, "房主自查和对 Python 的判定都没有误报（违规分 %.1f / %.1f）" % [net.ac.get_score(0), net.ac.get_score(1)])
	car.in_throttle = 0.0
	car.in_brake = 1.0
	_net_finish()
	await ticks(3)
	_ck(not items.on, "冲线后道具收起")
	_ck(ui.screen == "lanwait" and int(net.local["finish_ms"]) > 2500, "本机冲线（%d ms）→ 等其他人" % int(net.local["finish_ms"]))
	await ticks(10)
	if shots != "":
		await _cap(shots, "lan_finish_wait", 4)
	ok = await _lan_until(func(): return net.phase() == "results", 25.0, "Python 冲线 → 结算")
	if not ok:
		return
	await ticks(10)
	var r0: Dictionary = net._player(0)
	var r1: Dictionary = net._player(1)
	_ck(int(r0.get("rank", 0)) == 1 and int(r1.get("rank", 0)) == 2 and int(r1.get("finish_ms", -1)) > int(r0.get("finish_ms", -1)), "名次：本机 %d（%d ms），Python %d（%d ms）" % [int(r0.get("rank", 0)), int(r0.get("finish_ms", -1)), int(r1.get("rank", 0)), int(r1.get("finish_ms", -1))])
	_ck(ui.screen == "lanwait", "结算界面")
	if shots != "":
		await _cap(shots, "lan_results", 4)
	_on_action("lan_return")
	ok = await _lan_until(func(): return net.phase() == "lobby" and ui.screen == "lan", 3.0, "房主返回房间")
	if not ok:
		return
	_ck(puppets.is_empty() and st == St.MENU, "回房间后清掉别人的车")
	ok = await _lan_until(func(): return net.room["players"].size() == 1, 12.0, "Python 结算后离开")
	var span := Net.now() - t_cd
	if shots != "":
		await _cap(shots, "lan_room_after", 4)
	_on_action("lan_leave")
	_ck(not net.active() and ui.screen == "lan" and net.browsing, "关房间回联机列表")
	await _lan_wait_sec(1.0)
	var ev := _lan_events(plog)
	var q: Dictionary = ev.get("quit", {})
	var rc: Dictionary = q.get("remote_cars", {})
	_ck(ev.has("joined") and ev.has("results") and ev.has("finish"), "Python 那边走完流程：%s" % str(ev.keys()))
	_ck(shots != "" or (ev.has("item_rx_hit") and ev.has("item_rx_pulse")), "Python 收到本机的道具事件：吃掉油渍 hit=%s、冲击波 pulse=%s" % [ev.has("item_rx_hit"), ev.has("item_rx_pulse")])
	var evn: Dictionary = ev.get("_n", {})
	_ck(shots != "" or (int(evn.get("give", 0)) == 3 and int(evn.get("use", 0)) == 3 and int(evn.get("fake_pulse", 0)) == 1 and int(evn.get("hit_own", 0)) == 1), "Python 收到房主的 give %d 个（油渍、油渍、护盾）、用掉 %d 个" % [int(evn.get("give", 0)), int(evn.get("use", 0))])
	_ck((shots != "" or ev.has("flag")) and not ev.has("kicked") and int(q.get("mac_bad", -1)) == 0, "Python 在 ROOM_STATE 里看到自己的违规分（flag），没被踢，收到的包 MAC 全对")
	_ck(shots != "" or int(rc.get("0", 0)) / span > 15.0, "Python 收到本机的车：%d 条 / %.1f 秒（每秒 %.1f，房主每秒发 30）" % [int(rc.get("0", 0)), span, int(rc.get("0", 0)) / span])
	if shots == "":
		_lan_py_clean(ev, "Python 客户端对本机的车")
	_on_action("lan_back")
	_ck(ui.screen == "menu" and not net.browsing, "返回主菜单并停止找房间")

func _lantest_join(peer: String, plog: String) -> void:
	Save.map = 0
	load_map(0)
	goto_menu()
	await ticks(10)
	_lan_py(peer, ["host", "--name", "PyHost", "--room", "Py 的游乐场", "--map", "TrainingPark", "--mode", "free", "--autostart", "2", "--free-secs", "14",
		"--rounds", "1", "--center=0,0,0", "--log", plog, "--quit-after", "150"])
	_on_action("lan")
	var ok: bool = await _lan_until(func(): return net.rooms.size() > 0, 20.0, "找到 Python 的房间")
	if not ok:
		return
	var r: Dictionary = net.rooms[0]
	_ck(String(r.get("name", "")) == "Py 的游乐场" and String(r.get("map", "")) == "TrainingPark" and String(r.get("mode", "")) == "free" and String(r.get("plat", "")) == "py" and String(r.get("c", "")) == Net.CONTENT, "房间信息：%s" % str(r))
	await _lan_wait_sec(2.0)     # 广播回包都到齐，房间地址不再变
	# 手动输入地址：找到这个地址上的房间就自动加入
	var ip := String(r.get("ip", ""))
	_on_action("lan_ip")
	_ck(ui.lan_modal == "text" and ui.lan_edit != null, "输入地址的输入框")
	if ui.lan_edit != null:
		ui.lan_edit.text = ip
	_on_action("lan_text_ok")
	_ck(ui.lan_pending == ip, "等这个地址的房间：%s" % ip)
	ok = await _lan_until(func(): return net.active(), 10.0, "按地址自动加入")
	if not ok:
		return
	_ck(net.slot == 1 and ui.lan_pending == "" and not net.browsing, "加入房间：槽 %d，停止扫描" % net.slot)
	ok = await _lan_until(func(): return net.phase() == "free" and ui.screen == "play" and st == St.PLAY, 50.0, "房主开始 → 加载游乐场 → 自由驾驶")
	if not ok:
		return
	_ck(free_map() and String(GameData.MAPS[loaded_map]["id"]) == "TrainingPark", "载入的是游乐场")
	_ck(not items.on and not net.items_on(), "自由驾驶没有道具")
	ok = await _lan_until(func(): return puppets.has(0) and puppets[0].visible, 3.0, "看到房主的车")
	if not ok:
		return
	var pz: Puppet = puppets[0]
	car.in_throttle = 0.4
	var t_free := Net.now()
	await _lan_wait_sec(2.0)          # Python 的假车起步按 24 m/s² 加速（瞬间到速会被判“加速异常”），1.25 秒到 30 m/s
	var p1 := pz.global_position
	var t1 := Net.now()
	await _lan_wait_sec(1.0)
	var el := Net.now() - t1
	var spd := 120.0 * asin(clampf(pz.global_position.distance_to(p1) / 120.0, 0.0, 1.0)) / el
	var rad := Vector2(pz.global_position.x, pz.global_position.z).length()
	_ck(spd > 26.0 and spd < 34.0 and absf(rad - 60.0) < 2.5, "房主的车在跑：%.1f m/s（量了 %.2f 秒），半径 %.1f m" % [spd, el, rad])
	_ck(pz.name_tag == "PyHost", "名牌 %s" % pz.name_tag)
	_ck(not net.flagged(0) and net.cac.get_score(0) < 1.0 and net.mac_bad == 0, "本机检查房主的车没有误报（%.1f 分），收到的包 MAC 全对" % net.cac.get_score(0))
	_on_action("reset")
	_ck(Net.now() < ghost_until, "复位后 3 秒幽灵")
	car.in_throttle = 0.0
	ok = await _lan_until(func(): return net.phase() == "lobby" and ui.screen == "lan", 25.0, "房主结束自由驾驶 → 回房间")
	if not ok:
		return
	_ck(puppets.is_empty(), "回房间后清掉别人的车")
	ok = await _lan_until(func(): return not net.active() and ui.screen == "lan" and ui.lan_modal == "msg", 15.0, "房主关房间 → 提示")
	print("  提示：", ui.lan_msg)
	_ck(ui.lan_msg == "房主关闭了房间", "是房主关了房间，不是本机被踢 / 掉线：%s" % ui.lan_msg)
	await _lan_wait_sec(1.0)
	var ev := _lan_events(plog)
	var q: Dictionary = ev.get("quit", {})
	var rc: Dictionary = q.get("remote_cars", {})
	_ck(ev.has("join") and ev.has("loaded"), "Python 房主那边看到加入和加载：%s" % str(ev.keys()))
	_ck(int(rc.get("1", 0)) > 60, "Python 房主收到本机的车：%d 条（自由驾驶开始后 %.0f 秒）" % [int(rc.get("1", 0)), Net.now() - t_free])
	_lan_py_clean(ev, "Python 房主对本机")

# Python 那边的日志里不能有违规 / 踢人（故意作弊的那几轮除外）：房主记的 violation / kick / self_violation，客户端本机检查的 local_flag、被踢 kicked
func _lan_py_clean(ev: Dictionary, who: String) -> void:
	var n: Dictionary = ev.get("_n", {})
	var bad: Array = []
	for k in ["violation", "kick", "self_violation", "local_flag", "kicked", "item_bad", "room_changed", "relay_too_big"]:
		if int(n.get(k, 0)) > 0:
			bad.append("%s×%d %s" % [k, int(n[k]), str(ev.get(k, {}))])
	_ck(bad.is_empty(), "%s：没有违规 / 踢人 %s" % [who, str(bad)])

# ------------------------------------------------------------------ 联网房间（经服务器中转）测试：CI 本机起 tools/net/relay/apex_relay.py（明文 ws + UDP），
# --relay-url=ws://127.0.0.1:4340/ws 让游戏和 Python 都连它。relay_host：本机建联网房间（UDP 加速），Python 按房间号加入、带道具跑完一局；
# relay_client：Python 建房，本机在列表里看到、输入房间号（小写）加入，比赛中本机断一次 WebSocket 再续上
func _relay_py_args() -> Array:
	return ["--relay", RelayLink.url_override if RelayLink.url_override != "" else RelayLink.URL]

func _lantest_relay_host(peer: String, plog: String) -> void:
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	Save.car = 0
	car.set_car(Save.car, int(Save.paints[Save.car]))
	load_map(mi)
	goto_menu()
	await ticks(20)
	# Python 的假车停在 0 号道具箱上（同 --lantest=host）：开跑 1 秒 pick，房主给油渍，它放下
	_net_place(0)
	await ticks(6)
	var bpts := Items.box_points(world.track, car.wall_lat)
	var b0 := _lan_ground(bpts[0])
	world.track.query(b0, -1)
	var dg := Vector3(world.track.q_dir.x, 0, world.track.q_dir.y).normalized()
	var d_ue := Net.to_ue(dg)
	var a0 := atan2(-d_ue.x, d_ue.y)
	var c := Net.to_ue(b0) - Vector3(cos(a0), sin(a0), 0.0) * 60.0
	goto_menu()
	await ticks(10)
	_on_action("lan")
	_on_action("lan_tab:1")
	_ck(ui.screen == "lan" and ui.lan_tab == 1 and net.relay_browsing and not net.browsing, "联机界面切到“联网房间”页签（不找局域网房间）")
	var ok: bool = await _lan_until(func(): return net.relay != null and net.relay.is_ready(), 15.0, "连上中转服务器（WELCOME）")
	if not ok:
		return
	_ck(net.relay.max_data == 16000 and net.relay.max_udp == 1200, "WELCOME 的上限：WebSocket 16000、UDP 1200（%d / %d）" % [net.relay.max_data, net.relay.max_udp])
	await _lan_wait_sec(2.5)
	_ck(net.relay_rooms.is_empty(), "列表是空的（本机起的中转没有别的房间）：%d" % net.relay_rooms.size())
	_on_action("lan_create")
	_on_action("lan_c_map:%d" % mi)
	_on_action("lan_c_mode:0")
	_on_action("lan_c_priv:0")
	_on_action("lan_c_ok")
	_ck(net.is_host() and net.via_relay and net.sock == null and String(net.room["mode"]) == "race" and bool(net.room.get("items", false)), "建联网竞速房间（带道具；不开局域网端口）")
	ok = await _lan_until(func(): return net.relay_code.length() == 4, 10.0, "拿到房间号")
	if not ok:
		return
	var code := net.relay_code
	print("  房间号 ", code)
	net.ac.skip_finish = true
	ok = await _lan_until(func(): return net.relay.udp_state == "ok", 6.0, "UDP 加速握手成功")
	_lan_py(peer, ["join", code] + _relay_py_args() + ["--relay-udp", "--name", "PyNet", "--car", String(GameData.cars[1]["id"]), "--ready", "--no-host-finish-check",
		"--finish-after", "30", "--leave-after-results", "--center=%.3f,%.3f,%.3f" % [c.x, c.y, c.z], "--phase=%.5f" % a0, "--park-until", "14",
		"--pick-box", "0", "--pick-at", "1", "--use-delay", "0.4", "--log", plog, "--quit-after", "170"])
	ok = await _lan_until(func(): return net.room["players"].size() == 2, 30.0, "Python 按房间号加入")
	if not ok:
		return
	var py: Dictionary = net.room["players"][1]
	_ck(String(py.get("name", "")) == "PyNet" and String(net.peers[1]["ip"]) == Net.RELAY_IP and int(net.peers[1]["port"]) == 1, "房间里是经中转来的 Python（peer 1）：%s" % str(py))
	ok = await _lan_until(func(): return bool(net._player(1).get("ready", false)), 10.0, "Python 准备好")
	if not ok:
		return
	# ROOM_STATE 撑到 1300 字节左右（模拟 5–6 人的房间；在 UDP 上限 1200 和以前的 1400 之间）：超过 1200 的要走 WebSocket，Python 照样收得到
	var base := JSON.stringify(net._state_json(Net.now())).to_utf8_buffer().size()
	Net.pad_state = maxi(0, 1300 - 16 - base - 10)
	var padded := JSON.stringify(net._state_json(Net.now())).to_utf8_buffer().size() + 16
	_ck(padded > 1250 and padded < 1350, "撑大以后 ROOM_STATE 一个包 %d 字节（1200–1400 之间）" % padded)
	_on_action("lan_start")
	items.force_next = "oil"
	ok = await _lan_until(func(): return net.phase() == "countdown", 40.0, "两边加载完 → 倒计时")
	if not ok:
		return
	var race_advert: Dictionary = JSON.parse_string(net._relay_sent)
	_ck(String(race_advert.get("phase", "")) == "countdown" and not bool(race_advert.get("lock", true)),
		"倒计时房间仍接收加入申请，由房主决定：%s" % net._relay_sent)
	ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 6.0, "GO")
	if not ok:
		return
	car.in_throttle = 0.0
	car.in_brake = 1.0
	ok = await _lan_until(func(): return not _lan_hazard(1, "oil").is_empty(), 8.0, "Python 经中转 pick → 房主核对发 give → 它放下油渍（房主核对后本机也有）")
	await _lan_wait_sec(8.0)
	ok = await _lan_until(func(): return puppets.has(1) and puppets[1].visible, 3.0, "看到 Python 的车")
	_ck(net.ac.get_score(1) < 6.0 and net.mac_bad == 0, "对 Python 的判定没有误报（%.1f 分），MAC 全对" % net.ac.get_score(1))
	_net_finish()
	ok = await _lan_until(func(): return net.phase() == "results", 40.0, "Python 冲线 → 结算")
	if not ok:
		return
	_on_action("lan_return")
	ok = await _lan_until(func(): return net.phase() == "lobby" and ui.screen == "lan", 3.0, "房主返回房间")
	_ck(net._relay_sent.contains("\"lock\":false"), "回大厅后仍可加入：%s" % net._relay_sent)
	ok = await _lan_until(func(): return net.room["players"].size() == 1, 12.0, "Python 结算后离开（中转 PEER 离开立刻释放槽）")
	var rs: Dictionary = net.relay.stats
	_ck(int(rs.get("tx_udp", 0)) > 200 and int(rs.get("too_big", 0)) == 0, "房主的数据走 UDP 加速：UDP 发 %d、WebSocket 发 %d、超长 %d" % [int(rs.get("tx_udp", 0)), int(rs.get("tx_ws", 0)), int(rs.get("too_big", 0))])
	_ck(int(rs.get("tx_big", 0)) > 5, "撑大的 ROOM_STATE（1300 字节左右，> UDP 上限 1200）走 WebSocket 发了 %d 个，Python 照样跟着走完一局" % int(rs.get("tx_big", 0)))
	Net.pad_state = 0
	_on_action("lan_leave")
	_ck(not net.active() and ui.screen == "lan" and net.relay_browsing and ui.lan_tab == 1, "关房间回联网房间列表")
	await _lan_wait_sec(1.5)
	var ev := _lan_events(plog)
	var q: Dictionary = ev.get("quit", {})
	var qr: Dictionary = q.get("relay", {})
	var evn: Dictionary = ev.get("_n", {})
	_ck(ev.has("relay_joined") and ev.has("joined") and ev.has("results") and ev.has("relay_udp_ok"), "Python 那边：按房间号加入、UDP 加速、看到结算：%s" % str(ev.keys()))
	_ck(int(evn.get("give", 0)) >= 1 and int(evn.get("use", 0)) >= 1 and int(q.get("mac_bad", -1)) == 0, "Python 收到 give %d 个、用掉 %d 个，收到的包 MAC 全对" % [int(evn.get("give", 0)), int(evn.get("use", 0))])
	_ck(int(qr.get("tx_udp", 0)) > 200 and int(q.get("remote_cars", {}).get("0", 0)) > 300, "Python 经 UDP 发 %d 帧，收到本机的车 %d 条" % [int(qr.get("tx_udp", 0)), int(q.get("remote_cars", {}).get("0", 0))])
	_lan_py_clean(ev, "Python 客户端（联网房间）")
	_on_action("lan_back")
	_ck(ui.screen == "menu" and not net.relay_browsing, "返回主菜单")
	await _lan_wait_sec(0.5)
	_ck(net.relay == null, "不在列表、不在房间：中转连接关掉")

func _lantest_relay_client(peer: String, plog: String) -> void:
	Save.map = 0
	load_map(0)
	goto_menu()
	await ticks(10)
	# Python 房主只跑 24 秒就报冲线：本机查房主不查“成绩”（规格13 §4.2，这一条在 --lantest=hostcheat_client 里单独测）
	net.watch.skip_finish = true
	# --pad-state：Python 房主的 ROOM_STATE 撑到 3 KB 多（模拟 5–8 人的房间），经中转要走 WebSocket，本机照样收
	_lan_py(peer, ["host"] + _relay_py_args() + ["--name", "PyNetHost", "--room", "Py 联网房", "--map", "FujiSakura", "--mode", "race", "--autostart", "2", "--track-len=-1",
		"--finish-after", "24", "--rounds", "1", "--no-items", "--center=0,0,0", "--pad-state", "3000", "--log", plog, "--quit-after", "150"])
	_on_action("lan")
	_on_action("lan_tab:1")
	var ok: bool = await _lan_until(func(): return net.relay_rooms.size() > 0, 20.0, "联网房间列表里出现 Python 的房间")
	if not ok:
		return
	var r: Dictionary = net.relay_rooms[0]
	var code := String(r.get("code", ""))
	_ck(String(r.get("name", "")) == "Py 联网房" and String(r.get("map", "")) == "FujiSakura" and String(r.get("mode", "")) == "race" and int(r.get("players", 0)) == 1 and not bool(r.get("lock", true)) and code.length() == 4
		and r.has("chaos") and not bool(r["chaos"]), "房间信息（中转的列表也带 chaos）：%s" % str(r))
	# 输入房间号（小写也行）
	_on_action("lan_code")
	_ck(ui.lan_modal == "text" and ui.lan_edit != null and ui.lan_edit.max_length == 4, "输入房间号的输入框（最多 4 位）")
	if ui.lan_edit != null:
		ui.lan_edit.text = code.to_lower()
	_on_action("lan_text_ok")
	_ck(net.via_relay and net.joining(), "按房间号加入：%s" % code)
	ok = await _lan_until(func(): return net.active(), 15.0, "加入联网房间（JOINED → LAN JOIN → JOIN_RESULT）")
	if not ok:
		return
	var hev := _lan_events(plog)
	var hroom := int(hev.get("host", {}).get("room", -1))
	_ck(net.slot == 1 and net.relay_code == code and net.join_room == hroom and net.sock == null, "槽 %d，房间号 %s，会话 key 用 JOIN_RESULT 里的房间号 %d（Python 房主 %d），不开局域网端口" % [net.slot, net.relay_code, net.join_room, hroom])
	_on_action("lan_start")
	_ck(bool(net.local["ready"]), "准备")
	ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 50.0, "房主开始 → 加载 → 倒计时 → 开跑")
	if not ok:
		return
	car.in_throttle = 0.0
	car.in_brake = 1.0
	ok = await _lan_until(func(): return puppets.has(0) and puppets[0].visible, 3.0, "看到房主的车")
	ok = await _lan_until(func(): return net.relay.udp_state == "ok", 5.0, "本机 UDP 加速（服务器开放了 UDP）")
	await _lan_wait_sec(3.0)
	# 断一次 WebSocket（模拟手机切网络）：15 秒内自动续上，房间和槽都在
	var res0 := net.relay.resumed
	net.relay.debug_drop()
	_ck(net.relay.state == "lost", "WebSocket 断开 → 等续上")
	ok = await _lan_until(func(): return net.relay != null and net.relay.resumed > res0 and net.relay.is_ready(), 8.0, "续上（resume）")
	if not ok:
		return
	await _lan_wait_sec(2.0)
	_ck(net.active() and net.phase() == "race" and net.slot == 1, "续上后还在比赛里（槽 %d）" % net.slot)
	var rc0 := int(puppets[0].visible) if puppets.has(0) else 0
	_ck(rc0 == 1 and net.cac.get_score(0) < 6.0 and net.mac_bad == 0, "续上后照常收到房主的车，没有误报，MAC 全对")
	# 只丢下行 UDP 一会儿（模拟手机换网络）：1.5 秒收不到 UDP 包 → 在 WebSocket 上发 UDP_OFF（服务器全改走 WebSocket）、
	# 自己 DATA 也改走 WebSocket、重新握手，恢复后再走 UDP；这期间照样收得到房主的车
	ok = await _lan_until(func(): return net.relay.udp_state == "ok", 5.0, "续上后 UDP 重新握手")
	var stale0 := int(net.relay.stats.get("udp_stale", 0))
	var off0 := int(net.relay.stats.get("udp_off", 0))
	var tx_ws0 := int(net.relay.stats.get("tx_ws", 0))
	var rx_ws0 := int(net.relay.stats.get("rx_ws", 0))
	net.relay.debug_udp_blackhole(3.5)
	ok = await _lan_until(func(): return int(net.relay.stats.get("udp_stale", 0)) > stale0, 3.0, "UDP 1.5 秒没收到包 → 改走 WebSocket、重新握手")
	_ck(int(net.relay.stats.get("udp_off", 0)) > off0, "在 WebSocket 上发了 UDP_OFF（服务器马上全改走 WebSocket）")
	await _lan_wait_sec(1.5)
	_ck(int(net.relay.stats.get("rx_ws", 0)) - rx_ws0 > 20 and puppets.has(0) and puppets[0].visible, "下行 UDP 不通的时候房主的数据从 WebSocket 来（%d 帧），照样看得到房主的车" % (int(net.relay.stats.get("rx_ws", 0)) - rx_ws0))
	_ck(int(net.relay.stats.get("tx_ws", 0)) - tx_ws0 > 5, "UDP 不通的时候 DATA 改走 WebSocket（%d 帧）" % (int(net.relay.stats.get("tx_ws", 0)) - tx_ws0))
	ok = await _lan_until(func(): return net.relay.udp_state == "ok" and Net.now() - net.relay.udp_rx < 1.0, 8.0, "UDP 恢复")
	_ck(net.active() and net.phase() == "race" and net.slot == 1, "UDP 断了又好，比赛照常")
	_net_finish()
	ok = await _lan_until(func(): return net.phase() == "results", 30.0, "Python 冲线 → 结算")
	ok = await _lan_until(func(): return not net.active() and ui.screen == "lan" and ui.lan_modal == "msg", 25.0, "房主结束后关房 → 提示")
	print("  提示：", ui.lan_msg)
	_ck(net.relay_browsing and ui.lan_tab == 1, "回到联网房间列表")
	await _lan_wait_sec(1.0)
	var ev := _lan_events(plog)
	var q: Dictionary = ev.get("quit", {})
	_ck(ev.has("relay_open") and ev.has("relay_peer_in") and ev.has("join") and ev.has("remote_finish"), "Python 房主那边：建房、中转报有人进来、LAN 加入、收到冲线：%s" % str(ev.keys()))
	_ck(int(q.get("remote_cars", {}).get("1", 0)) > 300 and int(q.get("mac_bad", -1)) == 0, "Python 房主收到本机的车 %d 条（断线续上期间也接得上），MAC 全对" % int(q.get("remote_cars", {}).get("1", 0)))
	var qr2: Dictionary = q.get("relay", {})
	_ck(int(qr2.get("tx_big", 0)) > 5 and int(qr2.get("too_big", 0)) == 0, "Python 房主撑大的 ROOM_STATE 走 WebSocket 发了 %d 个，本机照样跟着走完一局" % int(qr2.get("tx_big", 0)))
	_lan_py_clean(ev, "Python 房主（联网房间）对本机")
	_ck(ui.lan_msg == "房主关闭了房间", "是房主关了房间，不是本机被踢 / 掉线：%s" % ui.lan_msg)

# --lantest=relay_bg：切后台超过 8 秒再回来（iOS 上必现的“幽灵成员”）。Python 在中转上建房（--no-timeout-kick：像老版本房主，
# 8 秒超时移除时不让中转踢人），本机按房间号加入；然后模拟切后台：WebSocket 直接断掉（iOS 后台会断套接字）+ 主循环停 9 秒。
# 回来以后：本机按 8 秒没收到房主判掉线、离开房间（这时连接正在重连，LEAVE 发不出去）；续上后服务器还当我们在房间里 → 补发 LEAVE；
# 然后马上能建新的联网房间（中转那边不留幽灵成员，也不会报错）
func _lantest_relay_bg(peer: String, plog: String) -> void:
	Save.map = 0
	load_map(0)
	goto_menu()
	await ticks(10)
	_lan_py(peer, ["host"] + _relay_py_args() + ["--name", "PyBgHost", "--room", "Py 切后台", "--map", "FujiSakura", "--mode", "race", "--autostart", "9",
		"--no-items", "--no-timeout-kick", "--log", plog, "--quit-after", "80"])
	_on_action("lan")
	_on_action("lan_tab:1")
	if net.relay != null:
		net.relay.use_udp = false          # 只走 WebSocket：切后台时攒在 UDP 套接字里的包不会让本机以为房主还在
	var ok: bool = await _lan_until(func(): return net.relay_rooms.size() > 0, 20.0, "联网房间列表里出现 Python 的房间")
	if not ok:
		return
	var code := String(net.relay_rooms[0].get("code", ""))
	_on_action("lan_code")
	if ui.lan_edit != null:
		ui.lan_edit.text = code
	_on_action("lan_text_ok")
	ok = await _lan_until(func(): return net.active() and net.slot >= 1, 15.0, "按房间号 %s 加入" % code)
	if not ok:
		return
	await _lan_wait_sec(2.0)
	var link: RelayLink = net.relay
	var res0 := link.resumed
	# 切后台：套接字被系统断掉，主循环停 9 秒（超过 8 秒的掉线判定）
	link.debug_drop()
	OS.delay_msec(9000)
	ok = await _lan_until(func(): return not net.active(), 5.0, "回来后按 8 秒没收到房主判掉线、离开房间（这时连接还在重连）")
	ok = await _lan_until(func(): return net.relay != null and net.relay.resumed > res0 and net.relay.is_ready(), 12.0, "连接续上（resume）")
	if not ok:
		return
	ok = await _lan_until(func(): return int(net.relay.stats.get("leave_late", 0)) >= 1 and net.relay.code == "", 5.0,
		"续上后服务器还当我们在房间里 → 补发 LEAVE（不留幽灵成员）")
	await _lan_wait_sec(1.0)
	var ev := _lan_events(plog)
	_ck(ev.has("relay_peer_out"), "Python 房主那边：中转报本机离开了房间：%s" % str(ev.get("relay_peer_out", {})))
	# 马上建一个新的联网房间：不报错、拿到房间号
	_on_action("lan_create")
	_on_action("lan_c_mode:0")
	_on_action("lan_c_priv:0")
	_on_action("lan_c_ok")
	ok = await _lan_until(func(): return net.is_host() and net.via_relay and net.relay_code.length() == 4, 10.0, "切后台回来以后马上能建新的联网房间")
	_ck(net.relay_error == "" and net.relay_code != code, "建房没有报错（%s），新房间号 %s（原来的 %s）" % [net.relay_error, net.relay_code, code])
	_on_action("lan_leave")
	await _lan_wait_sec(1.0)
	_lan_py_clean(ev, "Python 房主（切后台）")

# ------------------------------------------------------------------ 随机效果（联机部分）测试：间隔缩到 3.5–4 秒、轮盘 1 秒、按顺序出效果（--chaos-seq；"-" = 这一格不出），
# “一人 / 第一名 / 最后一名”都选槽 1（--chaos-to），乾坤大挪移 / 连体绳是两人（房主和槽 1）。效果由本机的 Chaos 节点真的加上（chaos_log 另记一份给测试看）。
# chaos_host：本机当房主（开道具），出 冰冻、龙卷风、警车、连体绳、乾坤大挪移、加速带、道具雨：Python 客户端收到每个效果（龙卷风 / 警车带 s），
#   冰冻 / 乾坤大挪移在它的车辆记录里看得到，道具雨两个人都拿到道具（房主按账本发 give），反作弊（含房主自查）不误判；
# chaos_client：Python 当房主（开道具），出 冰冻、道具雨、龙卷风、警车、烫手山芋：本机按 n 去重收到、生效时刻间隔对、道具雨拿到道具、
#   被警车逮住、20 秒后收到 bomb_boom 被炸飞，Python 房主对本机不误判；
# chaos_bomb：三个人（本机房主 + 两个挨在一起的 Python 客户端），烫手山芋在两个 Python 之间来回传，20 秒到了炸，违规分都是 0
const CHAOS_SEQ := ["freeze", "tornado", "police", "tether", "swap", "boost_pads", "item_rain"]
const CHAOS_SEQ_PY := ["freeze", "item_rain", "tornado", "police", "bomb", "-", "-", "-", "-", "-", "-", "-"]

# JSON 里的数字是 float：比较槽号列表前先转成 int
static func _int_arr(a: Variant) -> Array:
	var out: Array = []
	if a is Array:
		for x in a:
			out.append(int(x))
	return out

func _chaos_test_on() -> void:
	Net.chaos_every = 4.0
	Net.chaos_delay_ms = 1000
	Net.chaos_seq = CHAOS_SEQ.duplicate()
	Net.chaos_to = 1
	chaos_log.clear()

# 收到的效果里去掉内部效果（bomb_pass / bomb_boom）
func _chaos_main_log() -> Array:
	var out: Array = []
	for e in chaos_log:
		if not ChaosTable.internal(String((e as Dictionary).get("id", ""))):
			out.append(e)
	return out

# 收到的某个效果（第一个；没有返回空字典）
func _chaos_entry(id: String) -> Dictionary:
	for e in chaos_log:
		if String((e as Dictionary).get("id", "")) == id:
			return e
	return {}

func _lantest_chaos_host(peer: String, plog: String) -> void:
	_chaos_test_on()
	# 间隔 3.5 秒：第 5 个（乾坤大挪移）在 GO 后 17.5 秒。Python 参考端按开跑时间每 20 秒算一圈，20 秒时它报第 2 圈，
	# 和本机圈数不同，本机按规则会取消交换（chaos.gd _swap）；本机也要开起来离开起终点线（40 米内同样取消），见下面的巡航
	Net.chaos_every = 3.5
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	# 两车极速不同：本机 Falco（v2.13 起 305 km/h，车速上限 84.7 × 1.12 + 8 = 102.9 m/s），Python 开 Agunta（360 km/h，上限 120 m/s）、车速 112 m/s。
	# 乾坤大挪移把 112 m/s 换给本机：房主自查要按表里 swap 的“速度 ×1.4、5 秒”放宽（不放宽就判车速异常），也不能判加速异常
	# （以前 100 m/s：新 FALCO 的上限 102.9 比它高，测不到“要放宽才不误判”，规格13 §5）
	var py_speed := 112.0
	Save.car = 4
	car.set_car(4, int(Save.paints[4]))
	load_map(mi)
	goto_menu()
	await ticks(10)
	_on_action("lan")
	_on_action("lan_create")
	_on_action("lan_c_map:%d" % mi)
	_on_action("lan_c_mode:0")
	_on_action("lan_c_items:1")
	_on_action("lan_c_chaos:1")
	_on_action("lan_c_ok")
	_ck(net.is_host() and bool(net.room.get("chaos", false)) and bool(net.room.get("items", false)) and net._summary().get("chaos", false) == true, "建房时打开随机效果和道具：房间设置和 ROOM 摘要都带 chaos")
	net.ac.skip_finish = true
	items.test_no_pick = true            # 本机开过道具箱也不捡：道具雨要发给手里空着的人
	# 假车绕远处转圈：本机要沿赛道开，黑潮 s≈180 m 处离原点只有 1.6 m，绕原点（默认圆心）转会撞上。拿到道具不用（--use-delay 1000）
	_lan_py(peer, ["join", "auto", "--name", "PyChaos", "--car", String(GameData.cars[2]["id"]), "--speed", "%.0f" % py_speed, "--ready", "--center=5000,5000,0",
		"--use-delay", "1000", "--log", plog, "--quit-after", "90", "--find-timeout", "40"])
	var ok: bool = await _lan_until(func(): return net.room["players"].size() == 2 and bool(net._player(1).get("ready", false)), 40.0, "Python 加入、准备")
	if not ok:
		return
	_on_action("lan_start")
	ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 50.0, "加载 → 倒计时 → 开跑")
	if not ok:
		return
	car.in_throttle = 0.0
	car.in_brake = 1.0
	var t_go := net.go_time
	await ticks(2)
	_ck(absf(net.chaos_next_in() - Net.chaos_every) < 0.3 and int(net._state_json(Net.now()).get("chaos_next", -1)) > 3000, "开跑时“下个效果”倒计时约 %.1f 秒（%.2f），ROOM_STATE 的 chaos_next 对" % [Net.chaos_every, net.chaos_next_in()])
	# 每个效果生效后 3.5 秒内，在 Python 的车辆记录里找它的样子（UE 坐标：z 向上）：冰冻（车速到 0）、乾坤大挪移（换到房主的位置）
	var seen := {}
	var host_hist: Array = []          # [时刻, 房主自己的位置, 水平车速, 比赛进度]：乾坤大挪移两边同时换，对方换到的是房主换之前的位置
	var pdist := {}                     # 效果 id -> 房主发它的时候（收进 chaos_log 那一帧）Python 的比赛进度和本机的
	var host_dist := {}
	while Net.now() - t_go < 27.0:
		await get_tree().process_frame
		_cruise_track(25.0)                # 沿赛道 25 m/s（前 700 m 最急弯半径 81 m，侧向 7.7 m/s²），到交换时离起终点线约 400 m
		var t := Net.now()
		if not net.host_car.is_empty():
			var hv: Vector3 = net.host_car["vel"]
			host_hist.append([t, net.host_car["pos"], Vector2(hv.x, hv.y).length(), score.progress_m(world.track)])
			if host_hist.size() > 8000:      # 整段都要留：交换前的进度从这里找
				host_hist.pop_front()
		var rec: Dictionary = net._car_of(1)
		if rec.is_empty():
			continue
		for e in chaos_log:
			var k := String(e["id"])
			if not pdist.has(k):
				pdist[k] = float(rec["dist"])
				host_dist[k] = score.progress_m(world.track)
			var at := float(e["at"])
			if seen.has(k) or t < at or t > at + 3.5:
				continue
			var v: Vector3 = rec["vel"]
			var hs := Vector2(v.x, v.y).length()
			var hit := false
			match k:
				"freeze":
					hit = t > at + 0.2 and hs < 0.5
				"swap":
					# 水平距离（Python 的假车高度一直是 0，赛道有高度）；比房主换之前的位置。Python 在收到 EFFECT 时记下对方最近一条记录
					#（生效前 delay 秒），本机这时 25 m/s 巡航，到生效又开出去约 25 m：在收到到生效这段里找最近的
					var pp: Vector3 = rec["pos"]
					var best_d := INF
					for hh in host_hist:
						var th := float(hh[0])
						if th >= at - float(Net.chaos_delay_ms) / 1000.0 - 0.3 and th <= at:
							var hp: Vector3 = hh[1]
							best_d = minf(best_d, Vector2(pp.x - hp.x, pp.y - hp.y).length())
					hit = best_d < 15.0
			if hit:
				seen[k] = snappedf(t - at, 0.01)
	car.in_throttle = 0.0
	car.in_brake = 1.0
	car.in_steer = 0.0
	var ids: Array = []
	for e in chaos_log:
		ids.append(String(e["id"]))
	_ck(ids.slice(0, CHAOS_SEQ.size()) == CHAOS_SEQ, "房主按顺序出效果（本机也按同一条处理）：%s" % str(ids))
	var tos: Array = []
	for e in chaos_log.slice(0, CHAOS_SEQ.size()):
		tos.append(_int_arr(e["to"]))
	_ck(tos.size() == 7 and tos[0] == [1] and tos[1] == [0, 1] and tos[2] == [1] and (tos[3] as Array).size() == 2 and chaos_log[3].has("a") and (tos[4] as Array).size() == 2
		and chaos_log[4].has("b") and tos[6] == [0, 1], "作用对象：%s" % str(tos))
	var gap_ok := chaos_log.size() >= CHAOS_SEQ.size()
	for i in range(1, mini(chaos_log.size(), CHAOS_SEQ.size())):
		gap_ok = gap_ok and absf(float(chaos_log[i]["at"]) - float(chaos_log[i - 1]["at"]) - Net.chaos_every) < 0.05
	_ck(gap_ok and absf(float(chaos_log[0]["at"]) - t_go - Net.chaos_every) < 0.05 if chaos_log.size() > 0 else false, "生效时刻：GO 后 %.1f 秒起每 %.1f 秒一个" % [Net.chaos_every, Net.chaos_every])
	_ck(seen.has("freeze") and seen.has("swap"), "在 Python 的车辆记录里看到冰冻、乾坤大挪移（生效后几秒）：%s" % str(seen))
	# EFFECT 的 s（规格13 §2.1）：龙卷风 = 第一名（Python）进度 + ahead，警车 = 目标（Python）进度 − behind
	var tw := _chaos_entry("tornado")
	var pol := _chaos_entry("police")
	var tw_s := float(tw.get("s", -1e9))
	var pol_s := float(pol.get("s", -1e9))
	var tw_want := float(pdist.get("tornado", 0.0)) + float((ChaosTable.find("tornado")["p"] as Dictionary)["ahead"])
	var pol_want := float(pdist.get("police", 0.0)) - float((ChaosTable.find("police")["p"] as Dictionary)["behind"])
	_ck(tw.has("s") and pol.has("s") and absf(tw_s - tw_want) < 60.0 and absf(pol_s - pol_want) < 60.0 and float(pdist.get("tornado", 0.0)) > float(host_dist.get("tornado", 0.0)),
		"EFFECT 带 s：龙卷风 %.1f（第一名 Python 进度 %.0f + 320 = %.0f），警车 %.1f（目标进度 %.0f − 220 = %.0f）" % [tw_s, float(pdist.get("tornado", 0.0)), tw_want, pol_s, float(pdist.get("police", 0.0)), pol_want])
	var sw_at := -1.0
	for e in chaos_log:
		if String(e["id"]) == "swap":
			sw_at = float(e["at"])
	# 本机一直在开，所以看比赛进度：换之前约 400 m，换到 Python 的进度（它的假车 17.5 秒时约 1.4 km）
	var g0 := _prog_before(host_hist, sw_at - 0.05)
	var g1 := _prog_before(host_hist, sw_at + 1.0)
	var dprog := g1 - g0 if sw_at > 0.0 and g0 > -1e8 and g1 > -1e8 else 0.0
	var ln: int = int(chaos.last_n) if chaos != null else -1
	var n_cancel: int = int(chaos.stat.get("swap_cancel", 0)) if chaos != null else -1
	_ck(ln >= 6 and n_cancel == 0 and absf(dprog) > 200.0, "本机的 Chaos 节点处理了每个效果（last_n=%d），乾坤大挪移把房主自己也换走了（比赛进度 %.0f → %.0f m，取消 %d 次）" % [ln, g0, g1, n_cancel])
	var my_top := float(GameData.cars[4]["top"]) / 3.6
	var hs_max := 0.0
	for e in host_hist:
		if sw_at > 0.0 and float(e[0]) >= sw_at and float(e[0]) <= sw_at + 2.0:
			hs_max = maxf(hs_max, float(e[2]))
	_ck(hs_max > my_top, "换到了更快的车：乾坤大挪移后本机车速 %.0f m/s，超过本机极速 %.0f m/s（下面的反作弊要按放宽判）" % [hs_max, my_top])
	# 道具雨（规格13 §2.2 #66）：房主给每个在赛、手里空着的人按名次抽一个道具，发 give（box −1）、记进账本
	# Python 拿到“机器人马上用”的（反弹镜、安全气囊、全地形、遥控器、粘弹，规格14 §8.1）会当场用掉、账上马上空：看房主发了什么
	_ck(String(net.rain_gave.get(1, "")) != "" and String(net.rain_gave.get(0, "")) != "" and items.held == String(net.rain_gave.get(0, "")),
		"道具雨：房主发给 Python %s（账上现在 %s）、发给自己 %s（本机手里 %s）" % [String(net.rain_gave.get(1, "")), String(net.held_by.get(1, "")), String(net.rain_gave.get(0, "")), items.held])
	_ck(net.ac.get_score(1) < 0.5 and net.peers.has(1) and net.ac.get_score(0) < 0.5 and net.viol_count == 0, "反作弊按放宽窗口判，没有误判（违规分 %.1f / 房主自查 %.1f，记过 %d 条）" % [net.ac.get_score(1), net.ac.get_score(0), net.viol_count])
	_on_action("lan_return")
	ok = await _lan_until(func(): return net.phase() == "lobby" and ui.screen == "lan", 5.0, "房主回房间（效果全部结束）")
	_ck(net.chaos_next_in() < 0.0 and net._effect_out.is_empty() and net.effects_in.is_empty(), "回房间后不再出效果")
	_on_action("lan_leave")
	await _lan_wait_sec(1.5)
	var ev := _lan_events(plog)
	var n: Dictionary = ev.get("_n", {})
	_ck(int(n.get("effect_rx", 0)) == chaos_log.size() and int(n.get("effect_apply", 0)) >= CHAOS_SEQ.size(), "Python 每个效果只收一次（%d / 房主发 %d 个）、到时间加到自己车上（%d）" % [int(n.get("effect_rx", 0)), chaos_log.size(), int(n.get("effect_apply", 0))])
	var evs := _lan_ev_list(plog)
	var rx_s := _lan_ev_field(evs, "effect_rx", "s")
	var rx_ids := _lan_ev_field(evs, "effect_rx", "id")
	var s_ok := false
	for i in rx_ids.size():
		if String(rx_ids[i]) == "tornado" and rx_s[i] != null and absf(float(rx_s[i]) - tw_s) < 0.02:
			s_ok = true
	_ck(s_ok, "Python 收到的龙卷风也带同一个 s（%s）" % str(rx_s))
	_ck(_lan_ev_field(evs, "give", "box").has(-1.0), "Python 收到道具雨的 give（box −1）：%s" % str(_lan_ev_field(evs, "give", "item")))
	_lan_py_clean(ev, "Python 客户端（随机效果）")

# [[时刻, 位置], ...] 里 t 时刻（含）之前最后一个位置；没有返回 INF
static func _pos_before(h: Array, t: float) -> Vector3:
	var out := Vector3.INF
	for e in h:
		if float(e[0]) > t:
			break
		out = e[1]
	return out

# [[时刻, 位置, 车速, 比赛进度], ...] 里 t 时刻（含）之前最后一个比赛进度；没有返回 -1e9
static func _prog_before(h: Array, t: float) -> float:
	var out := -1e9
	for e in h:
		if float(e[0]) > t:
			break
		out = float(e[3])
	return out

# 局域网房间列表里按名字找（本机上可能还有别的测试在开房）
func _lan_room_index(nm: String) -> int:
	for i in net.rooms.size():
		if String(net.rooms[i].get("name", "")) == nm:
			return i
	return -1

# 原地停着等 sec 秒（每帧 _park_step）
func _park_wait(sec: float) -> void:
	var t0 := Net.now()
	while Net.now() - t0 < sec:
		await get_tree().process_frame
		_park_step()

func _lantest_chaos_client(peer: String, plog: String) -> void:
	_chaos_test_on()
	Save.map = 0
	load_map(0)
	goto_menu()
	await ticks(10)
	# Python 房主只跑 47 秒就报冲线：本机查房主不查“成绩”（规格13 §4.2，这一条在 --lantest=hostcheat_client 里单独测）
	net.watch.skip_finish = true
	# Python 房主开道具（道具雨要发 give），拿到的道具不用；假车绕远处转（不会碰到本机，炸弹传不走）
	_lan_py(peer, ["host", "--name", "PyChaosHost", "--room", "Py 随机效果", "--map", "FujiSakura", "--mode", "race", "--autostart", "2", "--track-len=-1",
		"--chaos", "--chaos-every", "4", "--chaos-delay", "1000", "--chaos-seq", ",".join(CHAOS_SEQ_PY), "--chaos-to", "1", "--finish-after", "47",
		"--use-delay", "1000", "--rounds", "1", "--center=5000,5000,0", "--log", plog, "--quit-after", "150"])
	_on_action("lan")
	var ok: bool = await _lan_until(func(): return _lan_room_index("Py 随机效果") >= 0, 20.0, "找到 Python 的房间")
	if not ok:
		return
	_ck(bool(net.rooms[_lan_room_index("Py 随机效果")].get("chaos", false)), "房间列表上看到“随机效果”（ROOM 摘要的 chaos）")
	await _lan_wait_sec(1.5)
	_on_action("lan_join:%d" % _lan_room_index("Py 随机效果"))
	ok = await _lan_until(func(): return net.active(), 10.0, "加入")
	if not ok:
		return
	items.test_no_pick = true
	_on_action("lan_start")
	ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 50.0, "房主开始 → 开跑")
	if not ok:
		return
	var t_go := net.go_time
	await _park_wait(1.0)
	_ck(bool(net.room.get("chaos", false)) and net.chaos_next_in() > 1.5 and net.chaos_next_in() < 3.5, "ROOM_STATE 带 chaos，“下个效果”倒计时 %.2f 秒" % net.chaos_next_in())
	var t_w := Net.now()
	while _chaos_main_log().size() < 5 and Net.now() - t_w < 26.0:
		await get_tree().process_frame
		_park_step()
	var ml := _chaos_main_log()
	_ck(ml.size() >= 5, "收到 5 个效果（%d 个）" % ml.size())
	await _park_wait(1.5)
	var ns: Array = []
	var ids: Array = []
	for e in ml:
		ns.append(int(e["n"]))
		ids.append(String(e["id"]))
	var want_ids := CHAOS_SEQ_PY.slice(0, 5)
	_ck(ns.slice(0, 5) == [0, 1, 2, 3, 4] and ids.slice(0, 5) == want_ids, "每个效果只收一次（连发 3 次按 n 去重）、按顺序：%s %s" % [str(ns), str(ids)])
	var gap_ok := ml.size() >= 5
	for i in range(1, mini(ml.size(), 5)):
		gap_ok = gap_ok and absf(float(ml[i]["at"]) - float(ml[i - 1]["at"]) - 4.0) < 0.3
	_ck(gap_ok and absf(float(ml[0]["at"]) - t_go - 4.0) < 0.4 if ml.size() > 0 else false, "本地生效时刻（收到 + delay）：GO 后约 4 秒起每 4 秒一个")
	_ck(ml.size() >= 5 and _int_arr(ml[0]["to"]) == [1] and _int_arr(ml[1]["to"]) == [0, 1] and _int_arr(ml[3]["to"]) == [1] and _int_arr(ml[4]["to"]) == [1]
		and int(ml[0]["race"]) == net.race_id, "作用对象：冰冻 / 警车 / 炸弹是本机（槽 1），道具雨是所有人；局号对")
	_ck(ml.size() >= 5 and (ml[2] as Dictionary).has("s") and (ml[3] as Dictionary).has("s"), "Python 房主发的龙卷风、警车带 s（%s / %s）" % [str((ml[2] as Dictionary).get("s")), str((ml[3] as Dictionary).get("s"))])
	_ck(items.held != "" and int(items.stats["picked"]) >= 1, "道具雨：Python 房主发来没请求过的 give（box −1），本机手里空着就收下：%s" % items.held)
	var caught: int = int(chaos._cw.stat.get("caught", 0)) if chaos != null else 0
	_ck(caught >= 1, "停着的本机被警车逮住（%d 次）" % caught)
	_ck(net.relax_w.has(1), "本机也记下放宽窗口（检查别人的车时用）")
	var ln: int = int(chaos.last_n) if chaos != null else -1
	_ck(ln >= 4, "本机的 Chaos 节点把每个效果加到了自己车上（last_n=%d）" % ln)
	# 烫手山芋：本机拿着（Python 的车在 5 公里外，传不走），20 秒后 Python 房主发 bomb_boom，本机只在收到时才爆
	var bomb_at := float(ml[4]["at"]) if ml.size() >= 5 else Net.now()
	var holder_ok: bool = chaos != null and chaos._cw.bomb_holder() == 1
	var vy_max := -99.0
	var t_b := Net.now()
	while _chaos_entry("bomb_boom").is_empty() and Net.now() - t_b < 26.0:
		await get_tree().process_frame
		_park_step()
	var boom := _chaos_entry("bomb_boom")
	var t_b2 := Net.now()
	while Net.now() - t_b2 < 1.5:
		await get_tree().process_frame
		_park_step()
		vy_max = maxf(vy_max, car.linear_velocity.y)
	var boom_dt := float(boom.get("at", 0.0)) - bomb_at
	_ck(holder_ok and not boom.is_empty() and _int_arr(boom.get("to", [])) == [1] and absf(boom_dt - 20.0) < 0.8 and vy_max > 8.0,
		"烫手山芋在本机：生效后 %.2f 秒收到 bomb_boom（to %s），被炸飞（竖直速度最高 %.1f m/s）" % [boom_dt, str(boom.get("to", [])), vy_max])
	_ck(net.cac.get_score(0) < 0.5 and net.cviol_count == 0, "本机检查房主的车没记过分（%d）" % net.cviol_count)
	_net_finish()
	ok = await _lan_until(func(): return net.phase() == "results", 30.0, "Python 冲线 → 结算")
	ok = await _lan_until(func(): return not net.active() and ui.screen == "lan" and ui.lan_modal == "msg", 25.0, "房主关房间")
	await _lan_wait_sec(1.0)
	var ev := _lan_events(plog)
	var n: Dictionary = ev.get("_n", {})
	_ck(int(n.get("effect_tx", 0)) >= 5 and int(n.get("bomb_boom_tx", 0)) == 1 and int(n.get("item_rain_give", 0)) >= 2, "Python 房主发了 %d 个效果、%d 个 bomb_boom、道具雨 %d 个 give" % [int(n.get("effect_tx", 0)), int(n.get("bomb_boom_tx", 0)), int(n.get("item_rain_give", 0))])
	_ck(int(n.get("chaos_seen", 0)) >= 1, "Python 房主在本机的车辆记录里看到效果（%s）" % str(ev.get("chaos_seen", {})))
	_lan_py_clean(ev, "Python 房主（随机效果）对本机")

# --lantest=v214_chaos_client（规格14 §8.6–§8.8：v2.14 新效果，Python 参考端 v2.14 当房主）：Python 房主开新车 TSUBAME、本机开新车（车表倒数第二辆），
# 房主按 --chaos-seq 每 4 秒发一个新效果（停着的车不会被挪走的 10 个），本机停在发车格：每个只收一次、按顺序、加到了自己车上，双方违规分都是 0
const CHAOS_SEQ214 := ["tilt", "lava_floor", "underwater", "red_light", "ducks", "copter", "backwards", "tv_cam", "pixel", "dolly_zoom"]

func _lantest_v214_chaos_client(peer: String, plog: String) -> void:
	chaos_log.clear()
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	var ci := GameData.cars.size() - 2
	Save.car = ci
	car.set_car(ci, int(Save.paints[ci]))
	load_map(mi)
	goto_menu()
	await ticks(10)
	# Python 房主 60 秒就报冲线：本机查房主不查“成绩”（这一条在 --lantest=hostcheat_client 里单独测）
	net.watch.skip_finish = true
	_lan_py(peer, ["host", "--name", "PyV214Chaos", "--room", "Py 新效果", "--map", "KuroshioCircuit", "--mode", "race", "--autostart", "2", "--car", "Tsubame", "--track-len=-1",
		"--no-items", "--chaos", "--chaos-every", "4", "--chaos-delay", "1000", "--chaos-seq", ",".join(PackedStringArray(CHAOS_SEQ214)), "--chaos-to", "1",
		"--finish-after", "60", "--rounds", "1", "--center=5000,5000,0", "--log", plog, "--quit-after", "150"])
	_on_action("lan")
	var ok: bool = await _lan_until(func(): return _lan_room_index("Py 新效果") >= 0, 20.0, "找到 Python 的房间")
	if not ok:
		return
	await _lan_wait_sec(1.5)
	_on_action("lan_join:%d" % _lan_room_index("Py 新效果"))
	ok = await _lan_until(func(): return net.active(), 10.0, "加入")
	if not ok:
		return
	_on_action("lan_start")
	ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 50.0, "房主开始 → 开跑")
	if not ok:
		return
	var my_id := String(GameData.cars[ci]["id"])
	_ck(String(net._player(net.slot).get("car", "")) == my_id and String(net._player(0).get("car", "")) == "Tsubame" and String(car.info.get("id", "")) == my_id,
		"v2.14 新车：本机 %s、Python 房主 %s" % [String(net._player(net.slot).get("car", "")), String(net._player(0).get("car", ""))])
	var n_want := CHAOS_SEQ214.size()
	var seen := {}
	var flag_max := 0
	var t_w := Net.now()
	while Net.now() - t_w < 4.0 * n_want + 10.0:
		await get_tree().process_frame
		_park_step()
		if chaos != null and String(chaos.cur_id) != "":
			seen[String(chaos.cur_id)] = true
		flag_max = maxi(flag_max, int(net._player(net.slot).get("flag", 0)))
		var ml0 := _chaos_main_log()
		if ml0.size() >= n_want and Net.now() - float((ml0[n_want - 1] as Dictionary).get("at", 0.0)) > 1.0:
			break
	var ml := _chaos_main_log()
	var ns: Array = []
	var ids: Array = []
	for e in ml:
		ns.append(int(e["n"]))
		ids.append(String(e["id"]))
	_ck(ids.slice(0, n_want) == CHAOS_SEQ214 and ns.slice(0, n_want) == range(n_want), "收到 v2.14 新效果，每个只收一次、按顺序：%s %s" % [str(ids), str(ns)])
	var miss: Array = []
	for id in CHAOS_SEQ214:
		if not seen.has(id):
			miss.append(id)
	var ln: int = int(chaos.last_n) if chaos != null else -1
	_ck(miss.is_empty() and ln >= n_want - 1, "每个都加到了本机车上（没生效的：%s，last_n=%d）" % [str(miss), ln])
	_ck(net.cviol_count == 0 and flag_max == 0, "本机检查房主的车没记过分（%d 条），房主给本机的违规分一直是 0（最高 %d）" % [net.cviol_count, flag_max])
	_net_finish()
	ok = await _lan_until(func(): return net.phase() == "results", 30.0, "Python 冲线 → 结算")
	ok = await _lan_until(func(): return not net.active() and ui.screen == "lan" and ui.lan_modal == "msg", 25.0, "房主关房间")
	await _lan_wait_sec(1.0)
	var ev := _lan_events(plog)
	var n: Dictionary = ev.get("_n", {})
	_ck(int(n.get("effect_tx", 0)) >= n_want, "Python 房主发了 %d 个效果（要 ≥ %d）" % [int(n.get("effect_tx", 0)), n_want])
	_lan_py_clean(ev, "Python 房主（v2.14 新效果）对本机")

# 烫手山芋三人测试（规格13 §2.3）：本机房主 + 两个 Python 客户端。两辆假车在同一个圆上、相位差 0.05 弧度（半径 60 米 → 相距约 3 米，
# 一直在 pass_r 5.5 米以内），车速一样。炸弹先给槽 1，房主每 0.1 秒查一次：马上传给槽 2，之后新持有者 1 秒内不能传回，
# 所以大约每秒来回传一次；20 秒到了发 bomb_boom 给当时的持有者，他的假车被炸飞（车辆记录竖直速度）。三方的违规分都是 0
func _lantest_chaos_bomb(peer: String, plog: String) -> void:
	Net.chaos_every = 4.0
	Net.chaos_delay_ms = 1000
	Net.chaos_seq = ["bomb", "-", "-", "-", "-", "-", "-", "-"]
	Net.chaos_to = 1
	chaos_log.clear()
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	Save.car = 0
	car.set_car(0, int(Save.paints[0]))
	load_map(mi)
	goto_menu()
	await ticks(10)
	_on_action("lan")
	_on_action("lan_create")
	_on_action("lan_c_map:%d" % mi)
	_on_action("lan_c_mode:0")
	_on_action("lan_c_items:0")
	_on_action("lan_c_chaos:1")
	_on_action("lan_c_ok")
	_ck(net.is_host() and bool(net.room.get("chaos", false)), "建竞速房（随机效果开）")
	net.ac.skip_finish = true
	var plog2 := plog.replace(".jsonl", "_b.jsonl")
	if FileAccess.file_exists(plog2):
		DirAccess.remove_absolute(plog2)
	_lan_py(peer, ["join", "auto", "--name", "PyBombA", "--no-host-finish-check", "--car", "Goblin", "--speed", "30", "--ready", "--center=5000,5000,0", "--phase", "0",
		"--finish-after", "32", "--log", plog, "--quit-after", "100", "--find-timeout", "40"])
	var pid_a := lan_peer_pid
	await _lan_wait_sec(0.7)
	_lan_py(peer, ["join", "auto", "--name", "PyBombB", "--no-host-finish-check", "--car", "Goblin", "--speed", "30", "--ready", "--center=5000,5000,0", "--phase", "0.05",
		"--finish-after", "32", "--log", plog2, "--quit-after", "100", "--find-timeout", "40"])
	var pid_b := lan_peer_pid
	lan_peer_pid = pid_a                 # _lantest 结束时杀 lan_peer_pid，B 在这里自己收拾
	var ok: bool = await _lan_until(func(): return net.room["players"].size() == 3 and bool(net._player(1).get("ready", false)) and bool(net._player(2).get("ready", false)), 40.0, "两个 Python 加入、准备")
	if ok:
		_on_action("lan_start")
		ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 50.0, "加载 → 倒计时 → 开跑")
	if not ok:
		if OS.is_process_running(pid_b):
			OS.kill(pid_b)
		return
	var t_go := net.go_time
	var boom_t := -1.0
	var vz_after := {}
	var holders := {}
	while Net.now() - t_go < 30.0:
		await get_tree().process_frame
		_park_step()
		var hb: int = chaos._cw.bomb_holder() if chaos != null else -1
		if hb >= 0:
			holders[hb] = int(holders.get(hb, 0)) + 1
		if boom_t < 0.0:
			for x in net.bomb_log:
				if String(x[0]) == "bomb_boom":
					boom_t = float(x[2])
		elif Net.now() - boom_t < 2.0:
			for s in [1, 2]:
				var r: Dictionary = net._car_of(s)
				if not r.is_empty():
					vz_after[s] = maxf(float(vz_after.get(s, -99.0)), float((r["vel"] as Vector3).z))
		else:
			break
	var bomb_e := _chaos_entry("bomb")
	var passes: Array = []
	var booms: Array = []
	for x in net.bomb_log:
		if String(x[0]) == "bomb_pass":
			passes.append(x)
		elif String(x[0]) == "bomb_boom":
			booms.append(x)
	_ck(not bomb_e.is_empty() and _int_arr(bomb_e.get("to", [])) == [1], "烫手山芋给了槽 1（%s）" % str(bomb_e.get("to", [])))
	var seq: Array = []
	var gaps_ok := true
	var alt_ok := true
	for i in passes.size():
		var to_s := int((passes[i][1] as Array)[0]) if not (passes[i][1] as Array).is_empty() else -1
		seq.append(to_s)
		if i == 0:
			alt_ok = alt_ok and to_s == 2
		else:
			alt_ok = alt_ok and to_s == (1 if int(seq[i - 1]) == 2 else 2)
			gaps_ok = gaps_ok and float(passes[i][2]) - float(passes[i - 1][2]) >= 0.98
	var first_dt := float(passes[0][2]) - float(bomb_e.get("at", 0.0)) if not passes.is_empty() else -1.0
	_ck(passes.size() >= 3 and alt_ok and gaps_ok and first_dt >= 0.0 and first_dt < 0.3, "传递 %d 次（%s）：生效后 %.2f 秒先传给挨着的槽 2，之后每次都等满 1 秒才传回去 %s" % [passes.size(), str(seq), first_dt, gaps_ok])
	var last_h := int(seq[-1]) if not seq.is_empty() else 1
	var boom_dt := float(booms[0][2]) - float(bomb_e.get("at", 0.0)) if not booms.is_empty() else -1.0
	_ck(booms.size() == 1 and _int_arr(booms[0][1]) == [last_h] and absf(boom_dt - 20.0) < 0.15, "生效后 %.2f 秒对最后的持有者（槽 %d）发 bomb_boom：%s" % [boom_dt, last_h, str(booms)])
	_ck(float(vz_after.get(last_h, -99.0)) > 4.0, "持有者的车被炸飞：车辆记录里竖直速度最高 %.1f m/s（另一辆 %.1f）" % [float(vz_after.get(last_h, -99.0)), float(vz_after.get(3 - last_h, -99.0))])
	var cs: Dictionary = chaos._cw.stat if chaos != null else {}
	_ck(int(cs.get("pass", 0)) == passes.size() and int(cs.get("boom", 0)) == 1 and holders.has(1) and holders.has(2), "本机的 Chaos 也跟着换持有者（%d 次）、画爆炸（%d），看到过的持有者 %s" % [int(cs.get("pass", 0)), int(cs.get("boom", 0)), str(holders.keys())])
	_ck(net.ac.get_score(1) < 0.5 and net.ac.get_score(2) < 0.5 and net.ac.get_score(0) < 0.5 and net.viol_count == 0 and net.peers.has(1) and net.peers.has(2),
		"违规分都是 0（%.1f / %.1f / 房主自查 %.1f，记过 %d 条）" % [net.ac.get_score(1), net.ac.get_score(2), net.ac.get_score(0), net.viol_count])
	_net_finish()
	ok = await _lan_until(func(): return net.phase() == "results", 20.0, "两个 Python 冲线 → 结算")
	_on_action("lan_leave")
	await _lan_wait_sec(1.5)
	for k in 2:
		var pl := plog if k == 0 else plog2
		var nm := "Python A（槽 1）" if k == 0 else "Python B（槽 2）"
		var ev := _lan_events(pl)
		var n: Dictionary = ev.get("_n", {})
		var me_s := 1 if k == 0 else 2
		_ck(int(n.get("bomb_pass_rx", 0)) == passes.size() and int(n.get("bomb_boom_rx", 0)) == 1 and int(n.get("bomb_hit", 0)) == (1 if me_s == last_h else 0),
			"%s 收到 %d 次 bomb_pass、%d 次 bomb_boom，被炸 %d 次" % [nm, int(n.get("bomb_pass_rx", 0)), int(n.get("bomb_boom_rx", 0)), int(n.get("bomb_hit", 0))])
		_lan_py_clean(ev, nm)
	if OS.is_process_running(pid_b):
		OS.kill(pid_b)

# ------------------------------------------------------------------ 道具联机测试（规格13 §1.5，v2.13）：房主按 --item-seq 依次发 20 个新道具，对方拿到就用掉。
# items_host：本机当房主（Items.seq），Python 客户端停在 0 号箱上每 1.5 秒捡一次（0–3 号箱轮流，都在 12 m 内）、拿到 0.3 秒后用掉；
#   本机停在它前面 20 m、同一条横向线上，名次第一（Python 报的比赛进度少 150 m），是打人的道具的目标。
# items_client：Python 当房主（--item-seq），本机加入后停在 0 号箱那排，直接发 pick 依次拿、用；Python 的车停在本机前面，名次第一（报的进度多 120 m）。
# 两项都查：对方看到每个道具的效果、被打的人中招、违规分一直是 0（房主记过的违规、客户端的本机检查都没有）。
# 顺序有讲究：电磁脉冲、保龄球在时光弹之前（受害者还在使用者前面 20 多米）；小旋风往后跑，放在时光弹之后，正好打中被倒回去 80 m 的人
# （Python 用 --item-seed 0，路线固定）；牵引光束要 300 m 内有前车（名次）；瞬移放最后（Python 的假车瞬移后离箱子超过 12 m，房主不再给 pick）
const ITEM_SEQ20 := ["missile", "ice_shot", "anvil", "thunder", "ink_bomb", "emp", "bowling", "rewind", "twister", "spikes", "glue", "fake_box",
	"barrier", "smoke", "spring", "ghost", "star", "tow", "mega_nitro", "warp"]

# Python 对端日志里的全部事件（按顺序）
func _lan_ev_list(path: String) -> Array:
	var out: Array = []
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line == "":
			continue
		var j = JSON.parse_string(line)
		if j is Dictionary:
			out.append(j)
	return out

# 日志里某种事件的字段 k，按出现顺序；filt = 其他整数字段要等于的值（JSON 的数都是 float，按 int 比）
static func _lan_ev_field(evs: Array, ev: String, k: String, filt := {}) -> Array:
	var out: Array = []
	for e in evs:
		if String(e.get("ev", "")) != ev:
			continue
		var keep := true
		for fk in filt:
			var v: Variant = e.get(fk)
			if not ((v is float or v is int) and int(v) == int(filt[fk])):
				keep = false
		if keep:
			out.append(e.get(k))
	return out

# 测试里原地停着：车往前动才刹车，快停住了就松开。不能一直按着刹车：停住后再按刹车会挂倒挡往后开（倒车最快 13 m/s），
# CI 第三轮本机就这样倒了 200 多米，保龄球 / 小旋风 / 电磁脉冲都没打到，名次也掉到 Python 后面。不给油也不刹车时车会自己停稳
func _park_step() -> void:
	var vf := car.linear_velocity.dot(car.global_transform.basis.x)
	car.in_throttle = 0.0
	car.in_steer = 0.0
	car.in_hand = false
	car.in_brake = 1.0 if vf > 1.0 else 0.0

# 每帧记一下：owner 放在地上的 / 沿赛道跑的道具种类，本机车上出现过的道具效果，最大竖直速度
func _items_seen(sn: Dictionary, owner: int) -> void:
	for h in items.hazards:
		if int(h["owner"]) == owner:
			sn["drop_" + String(h["kind"])] = true
	for sh in items.shots:
		if int(sh["owner"]) == owner:
			sn["shot_" + String(sh["kind"])] = true
	var ef := {"mega": car.mega_t, "tow": car.tow_t, "star": car.star_t, "ghost": car.ghost_t, "ice": car.ice_t, "emp": car.emp_t,
		"thunder": car.thunder_t, "squash": car.squash_t}
	for k in ef:
		if float(ef[k]) > 0.0:
			sn[k] = true
	if items.fx.ink_active():
		sn["ink"] = true
	sn["vy"] = maxf(float(sn.get("vy", 0.0)), car.linear_velocity.y)

static func _seen_keys(sn: Dictionary, pre: String) -> Array:
	var out: Array = []
	for k in sn:
		if String(k).begins_with(pre):
			out.append(String(k).substr(pre.length()))
	out.sort()
	return out

func _lantest_items_host(peer: String, plog: String) -> void:
	if Items.seq.is_empty():
		Items.seq = ITEM_SEQ20.duplicate()
	_ck(Items.seq == ITEM_SEQ20, "--item-seq：房主按 20 个新道具的顺序发（%s）" % str(Items.seq))
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	Save.car = 0
	car.set_car(0, int(Save.paints[0]))
	load_map(mi)
	goto_menu()
	await ticks(10)
	# 摆位：Python 的假车停在 0 号箱上（车头 = 赛道方向，开起来后沿 60 m 的圆转，但这里一直停着），本机停在它前面 20 m、同一条横向线上
	var tr: Track = world.track
	var L := tr.length
	var b0 := _lan_ground(Items.box_points(tr, car.wall_lat)[0])
	tr.query(b0, -1)
	var s_b := tr.q_s
	var lat_b := tr.q_lat
	var d_ue := Net.to_ue(Vector3(tr.q_dir.x, 0, tr.q_dir.y).normalized())
	var a0 := atan2(-d_ue.x, d_ue.y)
	var c := Net.to_ue(b0) - Vector3(cos(a0), sin(a0), 0.0) * 60.0
	var me_p := _lan_ground(tr.point(fposmod(s_b + 20.0, L), lat_b))
	tr.query(me_p, -1)
	var me_yaw := atan2(tr.q_dir.y, tr.q_dir.x)
	_on_action("lan")
	_on_action("lan_create")
	_on_action("lan_c_map:%d" % mi)
	_on_action("lan_c_mode:0")
	_on_action("lan_c_items:1")
	_on_action("lan_c_ok")
	_ck(net.is_host() and String(net.room["mode"]) == "race" and bool(net.room.get("items", false)), "建竞速房（带道具）")
	net.ac.skip_finish = true
	var picks := PackedStringArray()
	var pboxes := PackedStringArray()
	for i in ITEM_SEQ20.size():
		picks.append("%.1f" % (5.0 + 1.5 * i))
		pboxes.append(str(i % 4))
	# Python 报的比赛进度比本机（停在 0 号箱前 20 m）少 150 m：牵引光束要找到本机当前车。进度是路线米（规格14 §1.5），按本机的检查点换算
	var me_prog := tr.cp.s_to_prog(fposmod(s_b + 20.0, L), 1) if tr.cp != null and tr.cp.k >= 2 else s_b + 20.0
	_lan_py(peer, ["join", "auto", "--name", "PyItems", "--car", String(GameData.cars[1]["id"]), "--ready",
		"--center=%.3f,%.3f,%.3f" % [c.x, c.y, c.z], "--phase=%.5f" % a0, "--park-until", "999",
		"--pick-box", ",".join(pboxes), "--pick-at", ",".join(picks), "--use-delay", "0.3",
		"--dist0=%.1f" % (me_prog - 170.0), "--track-at=%.2f,%.2f" % [s_b, lat_b], "--track-len=%.1f" % L, "--item-seed", "0",
		"--log", plog, "--quit-after", "150", "--find-timeout", "40"])
	var ok: bool = await _lan_until(func(): return net.room["players"].size() == 2 and bool(net._player(1).get("ready", false)), 40.0, "Python 加入、准备")
	if not ok:
		return
	items.test_no_pick = true
	_on_action("lan_start")
	ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 50.0, "加载 → 倒计时 → 开跑")
	if not ok:
		return
	var t_go := net.go_time
	# 本机摆到 Python 前面 20 m（带 3 秒幽灵：房主自查和 Python 的本机检查都不算瞬移 / 进度跳）；检查点状态当作沿赛道开到这里（规格14）
	ghost_until = Net.now() + 3.0
	car.teleport(me_p + Vector3(0, 0.06, 0), me_yaw)
	Chaos._race_sync(self, s_b + 20.0)
	_park_step()
	await ticks(2)
	_ck(net.items_on() and items.on and net.item_boxes.size() == 12, "竞速道具开着，房主核对 pick 用 12 个箱子")
	# Python 开跑 5 秒起每 1.5 秒捡一个（第 20 个在 33.5 秒）：每帧看本机这边的效果，瞬移（最后一个）到了再等 2 秒
	var sn := {}
	var fx_seen := 0
	var pup_rise := 0.0
	var pup_far := 0.0
	var tow_to := -1
	var ac_max := 0.0
	var warp_t := -1.0
	while Net.now() - t_go < 44.0:
		await get_tree().process_frame
		_park_step()
		_items_seen(sn, 1)
		if puppets.has(1):
			var pz: Puppet = puppets[1]
			fx_seen |= pz.fx
			pup_rise = maxf(pup_rise, pz.global_position.y - b0.y)
			pup_far = maxf(pup_far, Vector2(pz.global_position.x - b0.x, pz.global_position.z - b0.z).length())
		if items.tow_by.has(1):
			tow_to = int(items.tow_by[1].target)
		ac_max = maxf(ac_max, maxf(net.ac.get_score(0), net.ac.get_score(1)))
		if warp_t < 0.0 and int(items.stats.get("use_rx_warp", 0)) >= 1:
			warp_t = Net.now()
		if warp_t > 0.0 and Net.now() - warp_t > 2.0:
			break
	print("  [道具] 本机看到：%s 效果位 0x%02x 统计 %s" % [str(sn), fx_seen, str(items.stats)])
	# 对面（本机）看到 Python 用的每个道具
	var rx := {}
	for it in ["spring", "ghost", "star", "tow", "mega_nitro", "warp"]:
		rx[it] = int(items.stats.get("use_rx_" + it, 0))
	_ck(rx.values().count(1) == 6 and int(items.stats["use_rx"]) == 6, "Python 的 6 个自用道具，房主核对后本机各收到一次 use：%s" % str(rx))
	_ck((fx_seen & 56) == 56, "Python 的车带过加速中 / 无敌星 / 幽灵道具位（第 59 字节见过 0x%02x）" % fx_seen)
	_ck(pup_rise > 3.0, "弹簧：Python 的车跳起 %.1f m" % pup_rise)
	_ck(pup_far > 40.0, "瞬移：Python 的车离开 0 号箱 %.0f m" % pup_far)
	_ck(tow_to == 0, "牵引光束：本机画出 Python → 本机的光束（目标槽 %d）" % tow_to)
	_ck(_seen_keys(sn, "drop_") == ["barrier", "fake_box", "glue", "smoke", "spikes"], "Python 放下的 5 种道具本机都看到：%s" % str(_seen_keys(sn, "drop_")))
	_ck(_seen_keys(sn, "shot_") == ["bowling", "twister"], "沿赛道跑的保龄球、小旋风本机都看到：%s" % str(_seen_keys(sn, "shot_")))
	_ck(int(items.stats["target_rx"]) == 6 and int(items.stats["miss"]) == 0, "打人的 6 个本机都收到、都带 to（收到 %d，打空 %d）" % [int(items.stats["target_rx"]), int(items.stats["miss"])])
	# 被打的人（本机）中招：打人的 6 个、电磁脉冲、保龄球（本机在它前面同一条线上）、小旋风（时光弹把本机倒到它的路上）
	var hits := {}
	for k in ["missile", "ice_shot", "anvil", "thunder", "ink_bomb", "emp", "bowling", "rewind", "twister"]:
		hits[k] = int(items.stats.get("hit_" + k, 0))
	_ck(hits.values().count(1) == hits.size() and int(items.stats["hit"]) == hits.size() and int(items.stats["blocked"]) == 0, "本机每个都中招一次：%s" % str(hits))
	var eff_ok := sn.has("ice") and sn.has("squash") and sn.has("thunder") and sn.has("ink") and sn.has("emp") and float(sn.get("vy", 0.0)) > 6.0
	_ck(eff_ok, "中招的效果加到了本机车上（冻住、压扁、缩小、墨汁、断电、被抛起 %.1f m/s）" % float(sn.get("vy", 0.0)))
	tr.query(car.global_position, -1)
	var ds := wrapf(tr.q_s - (s_b - 60.0), -L * 0.5, L * 0.5)
	_ck(absf(ds) < 8.0, "时光弹把本机往回挪了 80 m（离 0 号箱后 60 m 处 %.1f m）" % ds)
	_ck(net.item_bad == 0 and net.viol_count == 0 and not net.self_flagged and ac_max < 0.01, "房主核对全过、违规分一直是 0（核对不过 %d，违规 %d 条，最高 %.1f 分）" % [net.item_bad, net.viol_count, ac_max])
	_ck(String(net.held_by.get(1, "")) == "", "账本上 Python 手里空了")
	_on_action("lan_return")
	ok = await _lan_until(func(): return net.phase() == "lobby" and ui.screen == "lan", 5.0, "房主回房间")
	_on_action("lan_leave")
	await _lan_wait_sec(1.5)
	var evs := _lan_ev_list(plog)
	var gv := _lan_ev_field(evs, "give", "item")
	var us := _lan_ev_field(evs, "use", "item")
	_ck(gv == ITEM_SEQ20, "Python 按顺序收到 20 个 give：%s" % str(gv))
	_ck(us == ITEM_SEQ20, "Python 依次用掉 20 个：%s" % str(us))
	var echo := _lan_ev_field(evs, "item_echo", "to")
	var echo_ok := echo.size() == 6
	for x in echo:
		echo_ok = echo_ok and _int_arr(x) == [0]
	_ck(echo_ok, "打人的 6 个房主填好 to 回发给 Python：%s" % str(echo))
	var ev := _lan_events(plog)
	var n: Dictionary = ev.get("_n", {})
	_ck(int(n.get("pick_skip", 0)) == 0 and int(n.get("tow_no_target", 0)) == 0, "Python 没有跳过的 pick（%d）、牵引光束都找到了前车（%d）" % [int(n.get("pick_skip", 0)), int(n.get("tow_no_target", 0))])
	_lan_py_clean(ev, "Python 客户端（道具）对本机的车")

func _lantest_items_client(peer: String, plog: String) -> void:
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	load_map(mi)
	goto_menu()
	await ticks(10)
	# 摆位：本机停在 0 号箱那排后 5 m、横向 −1.5；Python 房主的假车停在本机前面 25 m、横向 +4.5，报的比赛进度比本机多 125 m（名次第一；
	# 被时光弹倒回 80 m 后还在本机前面，牵引光束有前车）
	var tr: Track = world.track
	var L := tr.length
	var b0 := _lan_ground(Items.box_points(tr, car.wall_lat)[0])
	tr.query(b0, -1)
	var s_b := tr.q_s
	var me_p := _lan_ground(tr.point(fposmod(s_b - 5.0, L), -1.5))
	tr.query(me_p, -1)
	var me_yaw := atan2(tr.q_dir.y, tr.q_dir.x)
	var py_p := _lan_ground(tr.point(fposmod(s_b + 20.0, L), 4.5))
	tr.query(py_p, -1)
	var d_ue := Net.to_ue(Vector3(tr.q_dir.x, 0, tr.q_dir.y).normalized())
	var a0 := atan2(-d_ue.x, d_ue.y)
	var c := Net.to_ue(py_p) - Vector3(cos(a0), sin(a0), 0.0) * 60.0
	# Python 报的比赛进度比本机（0 号箱后 5 m）多 125 m（名次第一；本机的牵引光束要找到它）。进度是路线米（规格14 §1.5），按本机的检查点换算
	var me_prog := tr.cp.s_to_prog(fposmod(s_b - 5.0, L), 1) if tr.cp != null and tr.cp.k >= 2 else s_b - 5.0
	_lan_py(peer, ["host", "--name", "PyItemHost", "--room", "Py 道具", "--map", "KuroshioCircuit", "--mode", "race", "--autostart", "2",
		"--item-seq", ",".join(PackedStringArray(ITEM_SEQ20)), "--center=%.3f,%.3f,%.3f" % [c.x, c.y, c.z], "--phase=%.5f" % a0,
		"--park-until", "999", "--dist0=%.1f" % (me_prog + 125.0), "--track-len=%.1f" % L, "--rounds", "1", "--log", plog, "--quit-after", "150"])
	_on_action("lan")
	var ok: bool = await _lan_until(func(): return _lan_room_index("Py 道具") >= 0, 20.0, "找到 Python 的房间")
	if not ok:
		return
	await _lan_wait_sec(1.5)
	_on_action("lan_join:%d" % _lan_room_index("Py 道具"))
	ok = await _lan_until(func(): return net.active(), 10.0, "加入")
	if not ok:
		return
	items.test_no_pick = true
	_on_action("lan_start")
	ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 50.0, "房主开始 → 开跑")
	if not ok:
		return
	ghost_until = Net.now() + 3.0
	car.teleport(me_p + Vector3(0, 0.06, 0), me_yaw)
	Chaos._race_sync(self, s_b - 5.0)
	_park_step()
	await ticks(2)
	_ck(net.items_on() and items.on and net.slot == 1, "竞速道具开着，本机槽 %d" % net.slot)
	# 幽灵结束、房主手里那条车辆记录也不带幽灵位了再捡（带着会判“幽灵状态”，不给道具）
	await _lan_wait_sec(3.6)
	var sn := {}
	var got: Array = []
	var flag_max := 0
	var warp_d := 0.0
	for i in ITEM_SEQ20.size():
		var it := String(ITEM_SEQ20[i])
		var t0 := Net.now()
		items._pick(i % 4)
		ok = await _lan_until(func(): return items.held != "", 3.0, "第 %d 次 pick（%d 号箱）→ 房主发来 %s" % [i + 1, i % 4, it])
		if not ok:
			break
		got.append(items.held)
		await _lan_wait_sec(0.3)
		var p0 := Chaos._race_s(self)
		_on_action("item")
		if it == "warp":
			# 瞬移当场换位置：从自己的进度换成的样条位置沿赛道往前 70 m（规格14 §1.11）
			tr.query(car.global_position, -1)
			warp_d = tr.ds(tr.q_s, p0)
		if items.held != "":
			_ck(false, "用不掉 %s" % items.held)
			break
		# 牵引光束 / 超级氮气用完再拿下一个：两个叠在一起（+11 和 +14 m/s²）会顶过刹车把车开走
		while Net.now() - t0 < 1.7 or car.tow_t > 0.0 or car.mega_t > 0.0:
			await get_tree().process_frame
			_park_step()
			_items_seen(sn, net.slot)
			flag_max = maxi(flag_max, int(net._player(net.slot).get("flag", 0)))
	await _lan_wait_sec(2.0)
	print("  [道具] 本机：%s 统计 %s" % [str(sn), str(items.stats)])
	_ck(got == ITEM_SEQ20, "房主按 --item-seq 的顺序发：%s" % str(got))
	_ck(int(items.stats["picked"]) == 20 and int(items.stats["used"]) == 20 and items.held == "", "捡到 %d 个、用掉 %d 个" % [int(items.stats["picked"]), int(items.stats["used"])])
	_ck(int(items.stats["echo"]) == 6 and int(items.stats["target_rx"]) == 6 and int(items.stats["miss"]) == 0, "打人的 6 个房主都填好 to 回发给本机（回发 %d，打空 %d）" % [int(items.stats["echo"]), int(items.stats["miss"])])
	_ck(_seen_keys(sn, "drop_") == ["barrier", "fake_box", "glue", "smoke", "spikes"] and _seen_keys(sn, "shot_") == ["bowling", "twister"], "本机放下的 / 沿赛道跑的都在：%s %s" % [str(_seen_keys(sn, "drop_")), str(_seen_keys(sn, "shot_"))])
	_ck(sn.has("mega") and sn.has("tow") and sn.has("star") and sn.has("ghost") and float(sn.get("vy", 0.0)) > 6.0 and absf(warp_d - 70.0) < 6.0,
		"自用道具加到本机车上：超级氮气、牵引光束、无敌星、幽灵，弹簧跳起 %.1f m/s，瞬移往前 %.1f m" % [float(sn.get("vy", 0.0)), warp_d])
	_ck(net.cviol_count == 0 and not net.flagged(0) and flag_max == 0, "本机检查房主的车没有记过违规（%d 条），房主给本机的违规分一直是 0（ROOM_STATE 最高 %d）" % [net.cviol_count, flag_max])
	_on_action("lan_leave")
	await _lan_wait_sec(1.5)
	var evs := _lan_ev_list(plog)
	var gv := _lan_ev_field(evs, "give_tx", "item", {"to": 1})
	_ck(gv == ITEM_SEQ20, "Python 房主按顺序发了 20 个 give：%s" % str(gv))
	_ck(_lan_ev_field(evs, "item_ok", "kind", {"slot": 1}).size() == 40, "Python 房主核对通过 40 个事件（20 个 pick + 20 个使用）")
	var tos := _lan_ev_field(evs, "item_to", "kind", {"slot": 1})
	var to_ok := tos == ["missile", "ice_shot", "anvil", "thunder", "ink_bomb", "rewind"]
	for x in _lan_ev_field(evs, "item_to", "to", {"slot": 1}):
		to_ok = to_ok and _int_arr(x) == [0]
	_ck(to_ok, "打人的 6 个 Python 房主按名次填 to = [0]：%s" % str(tos))
	var vh := _lan_ev_field(evs, "item_hit", "item", {"by": 1})
	_ck(vh == ["missile", "ice_shot", "anvil", "thunder", "ink_bomb", "emp", "rewind"], "被打的人（Python 房主）依次中招：%s" % str(vh))
	var rx := {}
	for e in evs:
		if String(e.get("ev", "")) == "item_rx" and int(e.get("slot", -1)) == 1:
			var k := String(e.get("item", ""))
			rx[String(e.get("got", "")) if k == "use" else k] = true
	var miss: Array = []
	for it in ITEM_SEQ20:
		if not rx.has(it):
			miss.append(it)
	_ck(miss.is_empty(), "Python 房主那边每个道具都处理了（没看到的：%s）" % str(miss))
	var fxu := 0
	for x in _lan_ev_field(evs, "remote_fx", "fx", {"slot": 1}):
		fxu |= int(x)
	_ck((fxu & 56) == 56, "Python 房主看到本机的加速中 / 无敌星 / 幽灵道具位（0x%02x）" % fxu)
	_lan_py_clean(_lan_events(plog), "Python 房主（道具）对本机")

# --lantest=v214_items_client（规格14 §8：v2.14 新道具，Python 参考端 v2.14 当房主）：Python 房主开新车 TYPHON，本机开新车（车表最后一辆），
# 摆位同 items_client；房主按 --item-seq 依次发 20 个新道具里停着就能用的 17 个（子弹头 / 滑索 / 鱼叉会把车带走，在 --itemtest 里测），
# 本机依次捡、用掉（粘弹回发后道具格变成“引爆”，按一下引爆）：房主账本核对全部通过（17 个 pick + 17 个使用都是 item_ok、没有 item_bad），双方违规分都是 0。
# 牛群往后 25 米放：房主按 max(15, back + 5) 米核对（三端同一条；之前 Python 按 15 米判“离车太远”）
const ITEM_SEQ214 := ["laser", "boomerang", "glove", "sticky", "sentry", "reflector", "undo", "cleanse", "airbag", "allterrain", "dash", "fan",
	"bumper", "cows", "remote", "steal", "prank"]

func _lantest_v214_items_client(peer: String, plog: String) -> void:
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	var ci := GameData.cars.size() - 1
	Save.car = ci
	car.set_car(ci, int(Save.paints[ci]))
	load_map(mi)
	goto_menu()
	await ticks(10)
	var tr: Track = world.track
	var L := tr.length
	var b0 := _lan_ground(Items.box_points(tr, car.wall_lat)[0])
	tr.query(b0, -1)
	var s_b := tr.q_s
	var me_p := _lan_ground(tr.point(fposmod(s_b - 5.0, L), -1.5))
	tr.query(me_p, -1)
	var me_yaw := atan2(tr.q_dir.y, tr.q_dir.x)
	var py_p := _lan_ground(tr.point(fposmod(s_b + 20.0, L), 4.5))
	tr.query(py_p, -1)
	var d_ue := Net.to_ue(Vector3(tr.q_dir.x, 0, tr.q_dir.y).normalized())
	var a0 := atan2(-d_ue.x, d_ue.y)
	var c := Net.to_ue(py_p) - Vector3(cos(a0), sin(a0), 0.0) * 60.0
	var me_prog := tr.cp.s_to_prog(fposmod(s_b - 5.0, L), 1) if tr.cp != null and tr.cp.k >= 2 else s_b - 5.0
	_lan_py(peer, ["host", "--name", "PyV214Host", "--room", "Py 新道具", "--map", "KuroshioCircuit", "--mode", "race", "--autostart", "2", "--car", "Typhon",
		"--item-seq", ",".join(PackedStringArray(ITEM_SEQ214)), "--center=%.3f,%.3f,%.3f" % [c.x, c.y, c.z], "--phase=%.5f" % a0,
		"--park-until", "999", "--dist0=%.1f" % (me_prog + 125.0), "--track-len=%.1f" % L, "--rounds", "1", "--log", plog, "--quit-after", "150"])
	_on_action("lan")
	var ok: bool = await _lan_until(func(): return _lan_room_index("Py 新道具") >= 0, 20.0, "找到 Python 的房间")
	if not ok:
		return
	await _lan_wait_sec(1.5)
	_on_action("lan_join:%d" % _lan_room_index("Py 新道具"))
	ok = await _lan_until(func(): return net.active(), 10.0, "加入")
	if not ok:
		return
	items.test_no_pick = true
	_on_action("lan_start")
	ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 50.0, "房主开始 → 开跑")
	if not ok:
		return
	var my_id := String(GameData.cars[ci]["id"])
	_ck(String(net._player(net.slot).get("car", "")) == my_id and String(net._player(0).get("car", "")) == "Typhon" and String(car.info.get("id", "")) == my_id,
		"v2.14 新车：本机 %s（车上 %s）、Python 房主 %s" % [String(net._player(net.slot).get("car", "")), String(car.info.get("id", "")), String(net._player(0).get("car", ""))])
	ghost_until = Net.now() + 3.0
	car.teleport(me_p + Vector3(0, 0.06, 0), me_yaw)
	Chaos._race_sync(self, s_b - 5.0)
	_park_step()
	await ticks(2)
	_ck(net.items_on() and items.on and net.slot == 1, "竞速道具开着，本机槽 %d" % net.slot)
	# 幽灵结束、房主手里那条车辆记录也不带幽灵位了再捡（带着会判“幽灵状态”，不给道具）
	await _lan_wait_sec(3.6)
	var got: Array = []
	var flag_max := 0
	var dets := 0
	for i in ITEM_SEQ214.size():
		var it := String(ITEM_SEQ214[i])
		var t0 := Net.now()
		items._pick(i % 4)
		ok = await _lan_until(func(): return items.held != "", 3.0, "第 %d 次 pick（%d 号箱）→ 房主发来 %s" % [i + 1, i % 4, it])
		if not ok:
			break
		got.append(items.held)
		await _lan_wait_sec(0.3)
		_on_action("item")
		if items.held != "":
			_ck(false, "用不掉 %s（还拿着 %s）" % [it, items.held])
			break
		while Net.now() - t0 < 1.8:
			await get_tree().process_frame
			_park_step()
			flag_max = maxi(flag_max, int(net._player(net.slot).get("flag", 0)))
		# 粘弹：房主回发那份到了以后道具格变成“引爆”（拿着它不捡箱子）→ 按一下引爆
		if items.held == "det":
			_on_action("item")
			dets += 1
			await _park_wait(0.5)
		if items.held != "":
			_ck(false, "%s 用完手里还有 %s" % [it, items.held])
			break
	await _park_wait(2.0)
	print("  [道具] 本机 v2.14：统计 %s" % str(items.stats))
	_ck(got == ITEM_SEQ214, "房主按 --item-seq 的顺序发 v2.14 新道具：%s" % str(got))
	_ck(int(items.stats["picked"]) == ITEM_SEQ214.size() and int(items.stats["used"]) >= ITEM_SEQ214.size() and items.held == "" and dets == 1,
		"捡到 %d 个、用掉 %d 个，粘弹引爆 %d 次" % [int(items.stats["picked"]), int(items.stats["used"]), dets])
	_ck(net.cviol_count == 0 and not net.flagged(0) and flag_max == 0, "本机检查房主的车没有记过违规（%d 条），房主给本机的违规分一直是 0（ROOM_STATE 最高 %d）" % [net.cviol_count, flag_max])
	_on_action("lan_leave")
	await _lan_wait_sec(1.5)
	var evs := _lan_ev_list(plog)
	var gv := _lan_ev_field(evs, "give_tx", "item", {"to": 1})
	_ck(gv == ITEM_SEQ214, "Python 房主按顺序发了 %d 个 give：%s" % [gv.size(), str(gv)])
	var oks := _lan_ev_field(evs, "item_ok", "kind", {"slot": 1})
	var n_pick := oks.count("pick")
	var n_det := oks.count("det")
	var n_use := oks.size() - n_pick - n_det
	_ck(n_pick == ITEM_SEQ214.size() and n_use == ITEM_SEQ214.size() and n_det == 1, "Python 房主核对通过 %d 个 pick、%d 个使用、%d 个引爆" % [n_pick, n_use, n_det])
	_lan_py_clean(_lan_events(plog), "Python 房主（v2.14 新道具）对本机")

# --lantest=cheat：本机开竞速房（不带道具），依次让带 --cheat 的 Python 加入，房主判定后踢掉、原因对；
# 再让一个不发 DISCOVER 的 Python 靠房主在房间界面的 ROOM 广播 / 反向扫描找到房间加入，它另发的签错的包必须全被丢掉；最后 tamper
func _lantest_cheat(peer: String, plog: String) -> void:
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	load_map(mi)
	goto_menu()
	await ticks(10)
	_on_action("lan")
	_on_action("lan_create")
	_on_action("lan_c_map:%d" % mi)
	_on_action("lan_c_mode:0")
	_on_action("lan_c_items:0")
	_on_action("lan_c_ok")
	_ck(net.is_host() and String(net.room["mode"]) == "race" and not bool(net.room.get("items", true)), "创建竞速房间（不带道具）")
	# 1) 车速：记录里报 1.5 倍极速
	await _lan_cheat_round(peer, plog, 1, ["--cheat", "speed"], "车速异常", true)
	# 2) 时钟快 10%（变速齿轮）：30 秒以上的窗口、连续 3 次判定才计分（约 40 秒踢掉）
	await _lan_cheat_round(peer, plog, 2, ["--cheat", "clock"], "游戏速度被修改", true)
	# 3) 成绩：开跑 6 秒就报冲线（本机知道赛道长）
	await _lan_cheat_round(peer, plog, 3, ["--finish-after", "6"], "成绩不可能", true)
	# 4) PLAYER 带 tamper：房间里直接踢
	await _lan_cheat_round(peer, plog, 4, ["--cheat", "tamper"], "客户端被修改（memory）", false)
	# 5) 不发 DISCOVER：靠房主在 lobby 阶段的 ROOM 广播 / 反向扫描找到房间；同时另发签错的包（离开、改名、乱飞的车、冲击波）
	var log5 := plog.replace(".jsonl", "_5.jsonl")
	var bad0 := net.mac_bad
	net.last_kick = {}
	_lan_py(peer, ["join", "auto", "--name", "NoDisc", "--no-discover", "--cheat", "badmac", "--log", log5, "--quit-after", "9", "--find-timeout", "30"])
	var ok: bool = await _lan_until(func(): return net.room["players"].size() == 2, 30.0, "不发 DISCOVER 的 Python 找到房间并加入")
	if ok:
		await _lan_wait_sec(3.0)
		_ck(net.mac_bad - bad0 >= 10 and net.room["players"].size() == 2 and String(net._player(1).get("name", "")) == "NoDisc" and net.last_kick.is_empty(),
			"签错的包全丢掉（%d 个），它还在房间里、名字没被改（%s）" % [net.mac_bad - bad0, String(net._player(1).get("name", ""))])
		ok = await _lan_until(func(): return net.room["players"].size() == 1, 12.0, "它自己正常离开（签对的 LEAVE）")
		var ev5 := _lan_events(log5)
		var n5: Dictionary = ev5.get("_n", {})
		_ck(ev5.has("room") and ev5.has("joined") and int(n5.get("forged", 0)) >= 5 and not ev5.has("kicked"), "Python 那边：没发 DISCOVER（%s）也收到 ROOM、加入，发了 %d 轮签错的包" % [str(ev5.get("client", {}).get("no_discover", "?")), int(n5.get("forged", 0))])

# 一轮作弊测试：带 extra 参数的 Python 加入、准备；race = 要开一局（否则在房间里就该被踢）。踢人原因、房间通知、Python 看到的原因都要对
func _lan_cheat_round(peer: String, plog: String, n: int, extra: Array, reason: String, race: bool) -> void:
	var logn := plog.replace(".jsonl", "_%d.jsonl" % n)
	var argv: Array = ["join", "auto", "--name", "Cheat%d" % n, "--ready", "--log", logn, "--quit-after", "120", "--find-timeout", "30"]
	argv.append_array(extra)
	net.last_kick = {}
	_lan_py(peer, argv)
	var ok: bool = await _lan_until(func(): return net.room["players"].size() == 2 or not net.last_kick.is_empty(), 30.0, "第 %d 个 Python 加入" % n)
	if not ok:
		return
	if race:
		ok = await _lan_until(func(): return net.room["players"].size() == 2 and bool(net._player(1).get("ready", false)), 10.0, "它准备好")
		if not ok:
			return
		_on_action("lan_start")
	ok = await _lan_until(func(): return not net.last_kick.is_empty(), 80.0, "房主判定后踢掉（%s）" % reason)
	if ok:
		var want := "反作弊：" + reason
		var nt: Dictionary = net.room.get("notice", {})
		_ck(String(net.last_kick.get("reason", "")) == want and net.room["players"].size() == 1, "踢人原因：%s" % String(net.last_kick.get("reason", "")))
		_ck(String(nt.get("text", "")) == "Cheat%d 因反作弊检测被移出（%s）" % [n, reason], "房间通知：%s" % String(nt.get("text", "")))
		await _lan_wait_sec(1.0)
		var ev := _lan_events(logn)
		_ck(String(ev.get("kicked", {}).get("reason", "")) == want, "Python 那边看到被踢的原因：%s" % str(ev.get("kicked", {})))
	# 只剩房主一个人比赛不会自己结束：回房间
	if net.phase() != "lobby":
		_on_action("lan_return")
		await _lan_until(func(): return net.phase() == "lobby" and ui.screen == "lan", 10.0, "回房间")
	if lan_peer_pid > 0 and OS.is_process_running(lan_peer_pid):
		OS.kill(lan_peer_pid)
	await _lan_wait_sec(0.5)

# ------------------------------------------------------------------ 房主开挂（规格13 §4）联机测试：Python 当房主，本机当客户端
# 加入局域网里名字是 room 的房间、等开跑（Python 房主 --autostart 2）
func _hc_join(room: String) -> bool:
	var ok: bool = await _lan_until(func(): return _lan_room_index(room) >= 0, 20.0, "找到房间 %s" % room)
	if not ok:
		return false
	await _lan_wait_sec(1.5)
	_on_action("lan_join:%d" % _lan_room_index(room))
	ok = await _lan_until(func(): return net.active(), 10.0, "加入 %s" % room)
	if not ok:
		return false
	ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 50.0, "房主开始 → 加载 → 倒计时 → 开跑")
	car.in_throttle = 0.0
	car.in_brake = 0.0
	car.in_steer = 0.0
	return ok

func _hc_kill() -> void:
	if lan_peer_pid > 0 and OS.is_process_running(lan_peer_pid):
		OS.kill(lan_peer_pid)
	await _lan_wait_sec(0.8)

# 被移出或主动离开后，仍可通过列表重新发起申请。批准与否由房主决定。
func _hc_rejoin(room: String) -> void:
	var ok: bool = await _lan_until(func(): return _lan_room_index(room) >= 0, 12.0, "列表里还看得到 %s" % room)
	if not ok:
		return
	ui.lan_close_modal()
	_on_action("lan_join:%d" % _lan_room_index(room))
	_ck(net.joining() and ui.lan_modal == "", "可以立即向同一房主重新申请加入")
	_on_action("lan_join_cancel")

# 一轮：Python 房主带 extra（作弊 / 测试开关）开竞速房（不带道具），本机加入、开跑，等本机离开（want_msg = 提示的开头）
func _hc_round(peer: String, plog: String, n: int, extra: Array, want_msg: String, sec := 30.0) -> String:
	var logn := plog.replace(".jsonl", "_%d.jsonl" % n)
	var room := "Py 房主 %d" % n
	var argv: Array = ["host", "--name", "PyHost%d" % n, "--room", room, "--map", "KuroshioCircuit", "--mode", "race", "--autostart", "2", "--no-items",
		"--center=5000,5000,0", "--rounds", "1", "--log", logn, "--quit-after", "70"]
	argv.append_array(extra)
	_lan_py(peer, argv)
	var joined: bool = await _hc_join(room)
	if not joined:
		return ""
	var ok: bool = await _lan_until(func(): return not net.active() and ui.lan_modal == "msg", sec, "本机离开房间：%s" % want_msg)
	if not ok:
		return logn
	print("  提示：", ui.lan_msg)
	_ck(ui.lan_msg.begins_with(want_msg), "提示：%s" % ui.lan_msg)
	return logn

# --lantest=hostcheat_client（规格13 §4.2 / §4.6）：Python 当作弊房主（--no-self-check：改过游戏、去掉了自查的房主），本机当客户端查房主，
# host_flag 到 20 自动离开、原因对、可以重新申请加入：
# 1) --cheat speed（报 1.5 倍极速）→ 车速异常；2) --cheat teleport（每 1.5 秒平移 60 米）→ 瞬移；3) --finish-after 6（不可能的成绩）→ 成绩不可能；
# 4) 正常的 Python 房主（自己捡箱子用掉超级氮气、无敌星、幽灵、氮气、护盾：转发来的 use 给效果位核对）跑完一局：host_flag 最高 < 10、不离开
func _lantest_hostcheat_client(peer: String, plog: String) -> void:
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	load_map(mi)
	goto_menu()
	await ticks(10)
	_on_action("lan")
	for c in [[1, ["--cheat", "speed", "--no-self-check"], "车速异常"], [2, ["--cheat", "teleport", "--no-self-check"], "瞬移"],
			[3, ["--finish-after", "6", "--no-self-check"], "成绩不可能"]]:
		var why := String(c[2])
		var logn: String = await _hc_round(peer, plog, int(c[0]), c[1], "房主被检测到作弊（%s），已自动离开" % why)
		if logn == "":
			return
		_ck(net.watch.reason == why and net.watch.peak >= HostWatch.LEAVE_AT, "host_flag 到 %.0f 自动离开，原因 %s" % [net.watch.peak, net.watch.reason])
		# 待确认（同 UE：期间 host_flag 照常每秒 −1）：车速 / 瞬移要先待确认 2 秒仍 ≥ 20 才离开；“成绩不可能”一次记满 20，当场离开、不走待确认
		if why == "成绩不可能":
			_ck(net.watch.pend_n == 0, "成绩不可能：当场离开，没有走待确认（待确认 %d 次）" % net.watch.pend_n)
		else:
			_ck(net.watch.pend_n >= 1, "%s：先待确认 2 秒仍 ≥ 20 才离开（待确认 %d 次、取消 %d 次）" % [why, net.watch.pend_n, net.watch.cancel_n])
		await _hc_rejoin("Py 房主 %d" % int(c[0]))
		await _lan_wait_sec(1.0)
		var ev := _lan_events(logn)
		_ck(ev.has("leave") and not ev.has("host_cheat_close"), "Python 房主那边：本机正常离开（leave），它自己没有自查关房（--no-self-check）")
		await _hc_kill()
	# 4) 正常的房主：带道具（它自己捡箱子、用掉）跑完一局，本机查房主不误报。比赛只跑三十秒，房主报的“成绩”不查（上面第 3 轮单独测）
	net.watch.skip_finish = true
	var log4 := plog.replace(".jsonl", "_4.jsonl")
	_lan_py(peer, ["host", "--name", "PyHost4", "--room", "Py 房主 4", "--map", "KuroshioCircuit", "--mode", "race", "--autostart", "2", "--track-len=-1",
		"--item-seq", "mega_nitro,star,ghost,nitro,shield", "--pick-at", "2,7,12,17,22", "--use-delay", "0.3", "--finish-after", "30",
		"--center=5000,5000,0", "--rounds", "1", "--log", log4, "--quit-after", "120"])
	var joined: bool = await _hc_join("Py 房主 4")
	if not joined:
		return
	var seen := {"fx": 0}              # lambda 里改外面的局部变量不生效，用字典
	var cond := func() -> bool:
		if puppets.has(0):
			seen["fx"] = int(seen["fx"]) | int(puppets[0].fx)
		return int(net._player(0).get("finish_ms", -1)) >= 0 or not net.active()
	var ok: bool = await _lan_until(cond, 45.0, "正常房主跑完、报冲线（30 秒）")
	var fx_seen := int(seen["fx"])
	_ck(net.active() and net.watch.reason == "" and net.watch.peak < 10.0, "正常房主：host_flag 最高 %.1f（< 10），没有自动离开" % net.watch.peak)
	_ck((fx_seen & 56) == 56 and net.watch.uses.size() >= 5, "房主用了超级氮气 / 无敌星 / 幽灵（效果位见过 0x%02x），转发来的 use 都记上了：%s" % [fx_seen, str(net.watch.uses.keys())])
	_ck(not net.flagged(0), "名单上房主没有标“数据异常”")
	if net.active() and not net_done:
		_net_finish()
	ok = await _lan_until(func(): return not net.active() and ui.lan_modal == "msg", 30.0, "本机也冲线 → 结算 → 房主结束后关房 → 提示")
	_ck(ui.lan_msg == "房主关闭了房间", "是房主正常关房：%s" % ui.lan_msg)
	await _lan_wait_sec(1.0)
	var ev4 := _lan_events(log4)
	var n4: Dictionary = ev4.get("_n", {})
	_ck(int(n4.get("use", 0)) >= 5 and not ev4.has("self_violation") and not ev4.has("host_cheat_close"), "Python 房主用掉 %d 个道具，自查没有违规" % int(n4.get("use", 0)))
	_lan_py_clean(ev4, "Python 房主（正常）对本机")
	await _hc_kill()

# --lantest=host_selfclose（规格13 §4.1 / §4.5）：Python 当房主，本机当客户端
# 1) --cheat speed（房主自查开着）：房主对自己的车检查到 20 → 关房，LEAVE 带 reason host_cheat、why 车速异常 → 本机提示“房主被反作弊检测到（车速异常）”
#    （这一轮本机不查房主，免得本机先查到、抢先离开）；2) --self-tamper 3：模拟房主本机自检发现 tamper → 关房（数值被修改）；
# 3) --false-kick 3：房主以“反作弊：车速异常”踢掉本机，本机自检干净 → 提示可以换个房间，可以重新申请加入
func _lantest_host_selfclose(peer: String, plog: String) -> void:
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	load_map(mi)
	goto_menu()
	await ticks(10)
	_on_action("lan")
	net.watch.test_off = true
	var log1: String = await _hc_round(peer, plog, 1, ["--cheat", "speed"], "房主被反作弊检测到（车速异常），房间已关闭")
	net.watch.test_off = false
	await _lan_wait_sec(1.0)
	var ev1 := _lan_events(log1)
	_ck(String(ev1.get("host_cheat_close", {}).get("why", "")) == "车速异常" and not bool(ev1.get("host_cheat_close", {}).get("tamper", true)),
		"Python 房主自查到 20 关房：%s" % str(ev1.get("host_cheat_close", {})))
	await _hc_kill()
	var log2: String = await _hc_round(peer, plog, 2, ["--self-tamper", "3"], "房主被反作弊检测到（数值被修改），房间已关闭")
	await _lan_wait_sec(1.0)
	var ev2 := _lan_events(log2)
	_ck(bool(ev2.get("host_cheat_close", {}).get("tamper", false)) and net.watch.peak < 10.0, "Python 房主本机自检发现 tamper 关房（%s），本机查房主没有误报（%.1f）"
		% [str(ev2.get("host_cheat_close", {})), net.watch.peak])
	await _hc_kill()
	await _hc_round(peer, plog, 3, ["--false-kick", "3"], "被房主以‘车速异常’踢出。本机自检没有发现问题；如果怀疑房主作弊，可以换个房间。")
	_ck(Guard.tampered == "" and net.watch.sac.get_score(1) < HostWatch.CLEAN_BELOW, "本机自检干净（没有 tamper，自己对自己的车检查分 %.1f < 10）" % net.watch.sac.get_score(1))
	await _hc_rejoin("Py 房主 3")
	await _hc_kill()
	# 同一进程内关房、立刻重建，检查后续单机纪录资格。
	_ck(net.host("自查", "KuroshioCircuit", "race", 0), "可以创建房间")
	net._self_flag("车速异常")
	_ck(not net.active() and net.take_end_reason().contains("房间已关闭"), "车辆异常仍会关闭当前房间")
	net.end_to_menu = false
	_ck(net.host("重新创建", "KuroshioCircuit", "race", 0) and net.is_host(), "关房后可以立即重新建房")
	_ck(not net.self_flagged and not Guard.records_off, "新房间状态和后续纪录正常")
	net.leave()

# --lantest=hostfx_client（规格13 §4.2 放宽信息兜底）：Python 房主每 5 秒给自己放一个火箭（极速 × 6，放宽 × 6.6），
# 但 --drop-effect 一份 EFFECT 都不发，本机只能靠 ROOM_STATE 的 fx 放宽。本机当客户端查房主：
# 1) fx 正常（火箭生效前窗口就到了）：host_flag 最高 < 10，没有待确认；
# 2) --fx-late 2（窗口晚 2 秒才写进 fx，像带着它的 ROOM_STATE 一直丢）：host_flag 先到 20 进入待确认，fx 到了按原因退分、取消，不离开、不举报
func _lantest_hostfx_client(peer: String, plog: String) -> void:
	# 单元：fx 编码（拆出传送那段、去掉已结束的、按 t1 排、最多 16 项）、解码、按原因退分
	var t := Net.now()
	var rw := {0: [[t - 0.2, t + 33.0, 6.6, false, t + 2.0, 1]], 1: [[t - 0.2, t + 3.0, 1.0, false, t + 1.8, 0]], 2: [[t - 5.0, t - 1.0, 1.5, true, -1.0, 0]]}
	var enc := HostWatch.fx_encode(rw, t)
	_ck(str(enc) == str([[1, -200, 1800, 100, 2], [0, -200, 2000, 100, 2], [0, -200, 33000, 660, 4]]), "fx 编码：%s" % str(enc))
	var many := {}
	for i in 20:
		many[i % 8] = (many.get(i % 8, []) as Array) + [[t, t + 1.0 + i, 1.2, false, -1.0, 0]]
	var enc2 := HostWatch.fx_encode(many, t)
	_ck(enc2.size() == 16 and int(enc2[0][2]) == 1000 and int(enc2[15][2]) == 16000, "fx 最多 16 项、按 t1 由近到远（%d 项，%d … %d）" % [enc2.size(), int(enc2[0][2]), int(enc2[-1][2])])
	var dec := HostWatch.fx_decode(JSON.parse_string(JSON.stringify(enc)), t + 0.05)
	var w0: Array = dec.get(0, [[0, 0, 0, false, 0, 0]])[-1]
	_ck(dec.size() == 2 and absf(float(w0[0]) - (t - 0.15 - HostWatch.FX_PAD)) < 0.01 and is_equal_approx(float(w0[2]), 6.6) and int(w0[5]) != 0 and float(w0[4]) < 0.0,
		"fx 解码：换成本地时刻、两头放宽 %.2f 秒、k / 效果位对（%s）" % [HostWatch.FX_PAD, str(w0)])
	_ck(HostWatch.fx_decode([[9, 0, 1000, 100, 2], [0, 500, 100, 100, 2], ["x", 0, 1, 100, 0], [0, 0, 99999, 100, 2]], t).is_empty(), "fx 解码：槽不对 / t1 < t0 / 不是数 / 超过 60 秒的项跳过")
	var a8 := AntiCheat.new()
	a8.add(0, 2.0, "车速异常", t + 1.0)
	a8.add(0, 3.0, "加速异常", t + 1.1)
	a8.add(0, 6.0, "瞬移", t + 1.2)
	a8.add(0, 12.0, "游戏速度被修改", t + 1.3)
	a8.add(0, 6.0, "瞬移", t + 2.6)
	var back := a8.forgive(0, rw[0], t + 3.0)
	_ck(is_equal_approx(back, 11.0) and is_equal_approx(a8.get_score(0), 18.0) and a8.top_reason(0, t + 3.0) == "游戏速度被修改",
		"按原因退分：窗口里的车速 / 加速 / 瞬移（传送 2 秒内）退回 %.0f，时钟和窗口外的瞬移不退（剩 %.0f）" % [back, a8.get_score(0)])
	# 联机：Python 房主（局域网）
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	load_map(mi)
	goto_menu()
	await ticks(10)
	_on_action("lan")
	net.watch.skip_finish = true
	for c in [[1, [], false], [2, ["--fx-late", "2"], true]]:
		var n := int(c[0])
		var late := bool(c[2])
		var logn := plog.replace(".jsonl", "_fx%d.jsonl" % n)
		var room := "Py 兜底 %d" % n
		var argv: Array = ["host", "--name", "PyFx%d" % n, "--room", room, "--map", "KuroshioCircuit", "--mode", "race", "--autostart", "2", "--no-items",
			"--chaos", "--chaos-every", "5", "--chaos-delay", "1000", "--chaos-seq", "rocket", "--chaos-to", "0", "--drop-effect", "--speed", "40",
			"--center=5000,5000,0", "--rounds", "1", "--log", logn, "--quit-after", "80"]
		argv.append_array(c[1])
		_lan_py(peer, argv)
		var joined: bool = await _hc_join(room)
		if not joined:
			return
		# 开跑后 18 秒：火箭在 5 / 10 / 15 秒生效；记下房主的车最快多少（看效果确实让他超过了平时的上限）
		var t0 := Net.now()
		var vmax := 0.0
		while Net.now() - t0 < 18.0 and net.active():
			await get_tree().process_frame
			var st0: Dictionary = net.cac.st.get(0, {})
			var pr: Dictionary = st0.get("prev", {})
			if pr.has("vel"):
				var v: Vector3 = pr["vel"]
				vmax = maxf(vmax, Vector2(v.x, v.y).length())
		var cap := net._top_ms(0) * 1.12 + 8.0
		print("  [兜底] 第 %d 轮：host_flag 最高 %.1f，待确认 %d 次、取消 %d 次，退分 %.0f，房主车速最高 %.0f m/s（平时上限 %.0f）" % [n, net.watch.peak, net.watch.pend_n, net.watch.cancel_n, net.watch.refunded, vmax, cap])
		_ck(net.active() and not net.watch.done, "本机没有离开房间（%s）" % ("还在" if net.active() else ui.lan_msg))
		_ck(net._effect_seen.is_empty() and not (net.fx_w.get(0, []) as Array).is_empty(), "EFFECT 一份都没收到（房主 --drop-effect），放宽窗口是从 ROOM_STATE 的 fx 拿到的")
		_ck(vmax > cap, "房主的车确实超过了平时的车速上限：最高 %.0f m/s（上限 %.0f）" % [vmax, cap])
		if late:
			_ck(net.watch.pend_n >= 1 and net.watch.cancel_n >= 1 and net.watch.refunded >= HostWatch.LEAVE_AT, "fx 晚到：host_flag 到 20 先待确认（%d 次），fx 到了退回 %.0f 分、取消（%d 次）"
				% [net.watch.pend_n, net.watch.refunded, net.watch.cancel_n])
		else:
			_ck(net.watch.peak < 10.0 and net.watch.pend_n == 0, "fx 先到：host_flag 最高 %.1f（< 10），没有待确认" % net.watch.peak)
		_ck(net.watch.host_flag() < 10.0 and not net.flagged(0), "现在 host_flag %.1f，名单上房主没有标“数据异常”" % net.watch.host_flag())
		net_leave()
		await _lan_wait_sec(1.0)
		var ev := _lan_events(logn)
		_ck(ev.has("effect_dropped") and int((ev.get("_n", {}) as Dictionary).get("effect_apply", 0)) >= 3 and not ev.has("self_violation"),
			"Python 房主：EFFECT 一份都没发，自己的车用了 %d 个火箭，自查没有违规" % int((ev.get("_n", {}) as Dictionary).get("effect_apply", 0)))
		await _hc_kill()

# --lantest=relay_report（规格13 §4.4 / §4.6）：联网房间。Python 作弊房主（--cheat speed --no-self-check）+ 本机 + Python 客户端，
# 两个客户端都查到房主作弊、都举报 → 中转关房，两边都收到 CLOSED host_cheat（房主也收到），房间从列表里消失
func _lantest_relay_report(peer: String, plog: String) -> void:
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	load_map(mi)
	goto_menu()
	await ticks(10)
	_lan_py(peer, ["host"] + _relay_py_args() + ["--name", "PyCheatNet", "--room", "Py 作弊联网房", "--map", "KuroshioCircuit", "--mode", "race",
		"--autostart", "3", "--no-items", "--cheat", "speed", "--no-self-check", "--center=5000,5000,0", "--log", plog, "--quit-after", "90"])
	var host_pid := lan_peer_pid
	_on_action("lan")
	_on_action("lan_tab:1")
	var ok: bool = await _lan_until(func(): return _relay_room_index("Py 作弊联网房") >= 0, 20.0, "联网房间列表里出现 Python 作弊房主的房间")
	if not ok:
		return
	var rr: Dictionary = net.relay_rooms[_relay_room_index("Py 作弊联网房")]
	var code := String(rr.get("code", ""))
	_on_action("lan_join:%d" % _relay_room_index("Py 作弊联网房"))
	ok = await _lan_until(func(): return net.active(), 15.0, "本机按列表加入联网房间 %s" % code)
	if not ok:
		return
	var plog2 := plog.replace(".jsonl", "_witness.jsonl")
	_lan_py(peer, ["join", code] + _relay_py_args() + ["--name", "PyWitness", "--log", plog2, "--quit-after", "80"])
	var py2_pid := lan_peer_pid
	ok = await _lan_until(func(): return net.phase() == "race" and st == St.PLAY, 50.0, "3 个人到齐 → 房主开始 → 开跑")
	if not ok:
		return
	car.in_throttle = 0.0
	car.in_brake = 0.0
	ok = await _lan_until(func(): return not net.active() and net.last_relay_closed != "", 20.0, "查到房主作弊、举报 → 中转关房")
	await _lan_wait_sec(1.0)
	print("  提示：", ui.lan_msg, "；中转 CLOSED ", net.last_relay_closed, "；本机举报 ", int(net.relay.stats.get("report", 0)) if net.relay != null else -1)
	_ck(net.last_relay_closed == "host_cheat", "本机收到中转的 CLOSED host_cheat（%s）" % net.last_relay_closed)
	_ck(ui.lan_msg.begins_with("房主被检测到作弊（车速异常）") or ui.lan_msg == "房主被多数玩家举报作弊，房间已关闭", "本机提示：%s" % ui.lan_msg)
	ok = await _lan_until(func(): return _relay_room_index("Py 作弊联网房") < 0, 6.0, "关掉的房间不在联网房间列表里")
	await _lan_wait_sec(2.0)
	var ev := _lan_events(plog)
	var ev2 := _lan_events(plog2)
	_ck(String(ev.get("relay_closed", {}).get("why", "")) == "host_cheat", "Python 作弊房主收到 CLOSED host_cheat：%s" % str(ev.get("relay_closed", {})))
	_ck(String(ev2.get("relay_closed", {}).get("why", "")) == "host_cheat", "Python 客户端收到 CLOSED host_cheat：%s" % str(ev2.get("relay_closed", {})))
	var reported := int(net.relay.stats.get("report", 0)) if net.relay != null else 0
	_ck(reported + int(ev2.get("_n", {}).get("report_tx", 0)) >= 1, "至少一个客户端发了 REPORT（本机 %d，Python %d）" % [reported, int(ev2.get("_n", {}).get("report_tx", 0))])
	for pid in [host_pid, py2_pid]:
		if pid > 0 and OS.is_process_running(pid):
			OS.kill(pid)

# 联网房间列表里按名字找
func _relay_room_index(nm: String) -> int:
	for i in net.relay_rooms.size():
		if String(net.relay_rooms[i].get("name", "")) == nm:
			return i
	return -1

# ------------------------------------------------------------------ 联机 v2 离线单元测试（--autotest 里调用）
# MAC 和 Python 参考实现逐字节一致、反作弊判定（伪造的车辆记录序列）、存档纪录签名、本机自检（内存影子、时钟）
# flags 默认带着地位（规格14 §1.12：车在空中 / 落地 0.5 秒内不查加速，测试里的车默认在地上）
func _ac_rec(t_send: float, pos: Vector3, vel: Vector3, flags := Net.F_GROUNDED, dist := 0.0, fx := 0) -> Dictionary:
	return {"slot": 1, "flags": flags, "seq": 0, "time": int(round(t_send * 1000.0)) & 0xFFFFFFFF, "pos": pos, "vel": vel, "dist": dist, "fx": fx}

# 喂一串记录（recs[i] 在 recv[i] 时刻收到），返回 {原因: 次数}
func _ac_feed(ac: AntiCheat, recs: Array, recv: Array, track_len: float, others: Array, uses: Dictionary, check_fx: bool) -> Dictionary:
	var out := {}
	for i in recs.size():
		for v in ac.check(1, recs[i], float(recv[i]), 368.0 / 3.6, track_len, true, others, uses, check_fx, true):
			out[String(v[0])] = int(out.get(String(v[0]), 0)) + 1
	return out

# 匀速直线（UE 坐标 +X），30Hz，收到时刻带 0–40ms 抖动；k = 发送方时钟快多少倍；vrep = 记录里报的车速（默认照实）
func _ac_line(secs: float, v: float, k := 1.0, vrep := -1.0) -> Array:
	var recs: Array = []
	var recv: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var n := int(secs * 30.0)
	for i in n:
		var t := i / 30.0
		var rv := v if vrep < 0.0 else vrep
		recs.append(_ac_rec(100.0 + t * k, Vector3(t * v, 0, 0), Vector3(rv, 0, 0), Net.F_GROUNDED, t * v))
		recv.append(50.0 + t + rng.randf() * 0.04)
	return [recs, recv]

func _net_v2_tests() -> void:
	# ---- MAC：固定输入的已知结果（Python apex_lan_peer.py 算出来写死在这里）
	var k0h := Guard.k0().slice(0, 8).hex_encode()
	_ck(k0h == "039ac11d32ed9a9e", "K0 和 Python 一致：%s" % k0h)
	var ks := Guard.session_key(123456789, "0123456789abcdef", "fedcba9876543210")
	_ck(ks.slice(0, 8).hex_encode() == "b4ae10993dd032a8", "会话 key 和 Python 一致：%s" % ks.slice(0, 8).hex_encode())
	var pk := Net.packet(Net.PLAYER, "{\"a\":1}".to_utf8_buffer(), ks)
	_ck(pk.hex_encode() == "41505844020500007b2261223a317d77e7a87748b80b2a", "PLAYER 包（含包尾 MAC）和 Python 逐字节一致：%s" % pk.hex_encode())
	var pj := Net.packet(Net.JOIN, "{\"token\":7}".to_utf8_buffer(), Guard.k0())
	_ck(pj.slice(pj.size() - 8).hex_encode() == "898615c4d0fb4d06", "JOIN 的 MAC（K0）和 Python 一致")
	_ck(Net.packet(Net.DISCOVER, "{}".to_utf8_buffer(), PackedByteArray()).size() == 10 and Guard.rand_hex64().length() == 16, "DISCOVER / ROOM 不带 MAC；cn / hn 是 16 位十六进制")
	# ---- 反作弊判定：伪造的车辆记录序列（极速 368 km/h = 102 m/s，超速线 122.5 m/s）
	var ln := _ac_line(20.0, 25.0)
	var r := _ac_feed(AntiCheat.new(), ln[0], ln[1], 3000.0, [], {}, true)
	_ck(r.is_empty(), "反作弊：正常车 20 秒（25 m/s、收包抖动 40ms）没有任何违规：%s" % str(r))
	ln = _ac_line(3.0, 25.0, 1.0, 150.0)
	r = _ac_feed(AntiCheat.new(), ln[0], ln[1], 0.0, [], {}, false)
	_ck(int(r.get("车速异常", 0)) >= 80, "反作弊：报 150 m/s 每条都算超速（%s）" % str(r))
	ln = _ac_line(50.0, 25.0, 1.10)
	r = _ac_feed(AntiCheat.new(), ln[0], ln[1], 3000.0, [], {}, false)
	_ck(int(r.get("游戏速度被修改", 0)) >= 2 and r.size() == 1, "反作弊：发送方时钟快 10%%（变速齿轮）：30 秒窗口、连续 3 次后每次都判，50 秒判两次以上，别的项不误报（%s）" % str(r))
	ln = _ac_line(50.0, 25.0, 1.04)
	r = _ac_feed(AntiCheat.new(), ln[0], ln[1], 3000.0, [], {}, false)
	_ck(r.is_empty(), "反作弊：时钟差 4%% 在容差（±5%%）内（%s）" % str(r))
	# 瞬移：第 5 秒往前跳 40 m 不带幽灵位算一次；同样的跳带幽灵位（复位后 3 秒）不算
	for ghost_jump in [false, true]:
		ln = _ac_line(8.0, 25.0)
		var recs: Array = ln[0]
		for i in range(150, recs.size()):
			var rc: Dictionary = recs[i]
			rc["pos"] = (rc["pos"] as Vector3) + Vector3(40, 0, 0)
			if ghost_jump and i < 240:
				rc["flags"] = Net.F_GHOST
		r = _ac_feed(AntiCheat.new(), recs, ln[1], 0.0, [], {}, false)
		_ck(int(r.get("瞬移", 0)) == (0 if ghost_jump else 1), "反作弊：跳 40 m %s → 瞬移 %d 次" % ["带幽灵位（复位）" if ghost_jump else "不带幽灵位", int(r.get("瞬移", 0))])
	# 手机休眠 3 秒：单调时钟停走（发送方时钟没走、收到时刻走了 3 秒），不该判时钟
	ln = _ac_line(60.0, 25.0)
	var rs: Array = ln[0]
	var rv: Array = ln[1]
	var keep_r: Array = []
	var keep_v: Array = []
	for i in rs.size():
		if i >= 240 and i < 330:
			continue                    # 8–11 秒没有包
		var rc2: Dictionary = rs[i]
		if i >= 330:
			rc2["time"] = (int(rc2["time"]) - 3000) & 0xFFFFFFFF
			rc2["pos"] = (rc2["pos"] as Vector3) - Vector3(75, 0, 0)
			rc2["dist"] = float(rc2["dist"]) - 75.0
		keep_r.append(rc2)
		keep_v.append(rv[i])
	r = _ac_feed(AntiCheat.new(), keep_r, keep_v, 3000.0, [], {}, false)
	_ck(r.is_empty(), "反作弊：对方休眠 3 秒（单调时钟停走）后恢复不误报（%s）" % str(r))
	# 加速：0.1 秒里从 20 跳到 60 m/s 算一次；同样的事旁边 8 米内有车（被撞）不算
	for near in [false, true]:
		var recs2: Array = []
		var recv2: Array = []
		var x := 0.0
		for i in 60:
			var vv := 20.0 if i < 30 else 60.0
			x += vv / 30.0
			recs2.append(_ac_rec(10.0 + i / 30.0, Vector3(x, 0, 0), Vector3(vv, 0, 0)))
			recv2.append(20.0 + i / 30.0)
		# 别的车：near = 停在跳变处旁边 3 米（x = 22），否则在 500 米外
		r = _ac_feed(AntiCheat.new(), recs2, recv2, 0.0, [Vector3(22.0, 3.0, 0.0)] if near else [Vector3(500.0, 3.0, 0.0)], {}, false)
		_ck(int(r.get("加速异常", 0)) == (0 if near else 1), "反作弊：车速突然 +40 m/s %s → 加速异常 %d 次" % ["（旁边有车）" if near else "", int(r.get("加速异常", 0))])
	# 进度：比赛中 dist 一下多 500 m 算一次
	ln = _ac_line(4.0, 25.0)
	var rs3: Array = ln[0]
	for i in range(60, rs3.size()):
		var rc3: Dictionary = rs3[i]
		rc3["dist"] = float(rc3["dist"]) + 500.0
	r = _ac_feed(AntiCheat.new(), rs3, ln[1], 3000.0, [], {}, false)
	_ck(int(r.get("进度异常", 0)) == 1, "反作弊：进度一下多 500 m 算一次（%s）" % str(r))
	# 道具效果：每一段异常只记一次。没有合法 use 一直带氮气位 6 秒：1 秒后记一次（+6），之后不再记；
	# 有合法 use 的 3 秒不算；没 use 的短暂 0.8 秒（卡顿后效果位多亮一会儿）不算
	for cs in ["none", "legal", "short"]:
		ln = _ac_line(6.0 if cs == "none" else 3.0, 25.0)
		var rs4: Array = ln[0]
		for i4 in rs4.size():
			if cs != "short" or i4 < 24:
				rs4[i4]["fx"] = 1
		var u4: Dictionary = {"nitro": float(ln[1][0])} if cs == "legal" else {}
		r = _ac_feed(AntiCheat.new(), rs4, ln[1], 0.0, [], u4, true)
		var want4 := 1 if cs == "none" else 0
		_ck(int(r.get("道具异常", 0)) == want4 and r.size() == (1 if want4 > 0 else 0), "反作弊：氮气位（%s）→ 道具异常 %d 次（应 %d）" % [cs, int(r.get("道具异常", 0)), want4])
	# 时钟大多数车同时偏（房主自己的问题）：两辆车都快 10% 不判；只有一辆快 10% 照判
	for both in [true, false]:
		var acx := AntiCheat.new()
		var l1 := _ac_line(50.0, 25.0, 1.10)
		var l2 := _ac_line(50.0, 25.0, 1.10 if both else 1.0)
		var hits := {1: 0, 2: 0}
		for i5 in (l1[0] as Array).size():
			for sl in [1, 2]:
				var lx: Array = l1 if sl == 1 else l2
				var rc5: Dictionary = (lx[0][i5] as Dictionary).duplicate()
				rc5["slot"] = sl
				for v5 in acx.check(sl, rc5, float(lx[1][i5]), 368.0 / 3.6, 3000.0, true, [], {}, false, true):
					if String(v5[0]) == "游戏速度被修改":
						hits[sl] = int(hits[sl]) + 1
		var ok5: bool = (int(hits[1]) == 0 and int(hits[2]) == 0) if both else (int(hits[1]) >= 2 and int(hits[2]) == 0)
		_ck(ok5, "反作弊：%s → 时钟判定 %s" % ["两辆车都快 10%（房主这边的问题）不判" if both else "只有一辆快 10% 照判", str(hits)])
	# 车辆记录的数值检查（read_rec）：不合格整条丢掉
	var rec_ok := {"slot": 1, "flags": 0, "seq": 1, "time": 1000, "pos": Vector3(10, 20, 3), "fwd": Vector3(1, 0, 0), "up": Vector3(0, 0, 1), "vel": Vector3(30, 0, 0),
		"yaw": 0.1, "steer": 0.0, "thr": 1.0, "rpm": 5000, "gear": 3, "lap": 1, "dist": 100.0, "skid": 0.0, "fx": 0}
	_ck(not Net.read_rec(Net.write_rec(rec_ok)).is_empty(), "车辆记录：正常的收下")
	var bad_recs := {"位置 1e6 米": {"pos": Vector3(1e6, 0, 0)}, "速度 1500 m/s": {"vel": Vector3(1500, 0, 0)}, "速度 NaN": {"vel": Vector3(NAN, 0, 0)},
		"dist 无穷": {"dist": INF}, "朝向和上方向平行": {"up": Vector3(1, 0, 0)}, "朝向是零向量": {"fwd": Vector3.ZERO}}
	for k6 in bad_recs:
		var rb: Dictionary = rec_ok.duplicate()
		rb.merge(bad_recs[k6], true)
		_ck(Net.read_rec(Net.write_rec(rb)).is_empty(), "车辆记录：%s → 整条丢掉" % k6)
	var fast := rec_ok.duplicate()
	fast["vel"] = Vector3(0, 900, 0)
	_ck(not Net.read_rec(Net.write_rec(fast)).is_empty(), "车辆记录：900 m/s（随机效果火箭引擎会到 600+）照收，交给反作弊判")
	# 房主补记 use：效果位先到、账本里他正拿着氮气 → 补记、不算违规；之后晚到的 use 也不算违规
	var nt := Net.new()
	nt.held_by[1] = "nitro"
	nt._fx_backfill(1, {"fx": 1}, 10.0)
	_ck(String(nt.held_by[1]) == "" and float(nt.uses[1]["nitro"]) == 10.0 and nt.backfilled.has(1), "补记 use：效果位先到，账本清空、记下使用时刻")
	nt.free()
	# 氮气雨期间手里拿着氮气：效果位来自随机效果（放宽覆盖），不能拿来补记 use（不然他之后真用的时候判“手里没有这个道具”）；
	# 放宽窗口外的效果位照常补记
	var nt2 := Net.new()
	var t2 := Net.now()
	nt2.held_by[1] = "nitro"
	nt2._relax_add([1], ChaosTable.find("nitro_rain"), t2)
	nt2._fx_backfill(1, {"fx": 1}, t2 + 1.0)
	var kept := String(nt2.held_by[1]) == "nitro" and not nt2.backfilled.has(1)
	nt2.relax_w.clear()
	nt2._fx_backfill(1, {"fx": 1}, t2 + 1.0)
	_ck(kept and String(nt2.held_by[1]) == "" and nt2.backfilled.has(1), "氮气雨期间效果位不补记手里的氮气（放宽窗口外照常补记）")
	nt2.free()
	# 随机效果的放宽（Net._relax_for 给的）：火箭（速度×6.6、火焰占氮气位）时报 250 m/s、带氮气位不算违规；
	# 传送（tp_fwd / swap）时一下跳 60 米不算瞬移 / 进度；不放宽时同样的数据要判
	for rx7 in [true, false]:
		ln = _ac_line(3.0, 25.0, 1.0, 250.0)
		var rs7: Array = ln[0]
		for i7 in rs7.size():
			rs7[i7]["fx"] = 1
			if i7 >= 45:
				rs7[i7]["pos"] = (rs7[i7]["pos"] as Vector3) + Vector3(60, 0, 0)
				rs7[i7]["dist"] = float(rs7[i7]["dist"]) + 60.0
		var acr := AntiCheat.new()
		var rr := {}
		for i7 in rs7.size():
			var rl7: Dictionary = {"speed": 6.6, "fx": 1, "teleport": i7 >= 40 and i7 < 100} if rx7 else {}
			for v7 in acr.check(1, rs7[i7], float(ln[1][i7]), 368.0 / 3.6, 3000.0, true, [], {}, true, true, rl7):
				rr[String(v7[0])] = int(rr.get(String(v7[0]), 0)) + 1
		if rx7:
			_ck(rr.is_empty(), "随机效果放宽：火箭 250 m/s + 火焰的氮气位、传送 60 米，都不算违规（%s）" % str(rr))
		else:
			_ck(rr.has("车速异常") and rr.has("道具异常") and rr.has("进度异常"), "不放宽时同样的数据要判（%s）" % str(rr))
	# 乾坤大挪移连车速一起换：传送放宽（生效后 2 秒）里水平速度一下从 25 涨到 55 m/s 不算加速异常；不放宽要判
	for rx8 in [true, false]:
		ln = _ac_line(3.0, 25.0)
		var rs8: Array = ln[0]
		for i8 in range(45, rs8.size()):
			rs8[i8]["vel"] = Vector3(55, 0, 0)
		var ac8 := AntiCheat.new()
		var r8 := {}
		for i8 in rs8.size():
			var rl8: Dictionary = {"teleport": i8 >= 40 and i8 < 100} if rx8 else {}
			for v8 in ac8.check(1, rs8[i8], float(ln[1][i8]), 368.0 / 3.6, 3000.0, true, [], {}, true, true, rl8):
				r8[String(v8[0])] = int(r8.get(String(v8[0]), 0)) + 1
		_ck((not r8.has("加速异常")) if rx8 else r8.has("加速异常"), "乾坤大挪移换车速：传送放宽里不判加速、不放宽要判（%s）" % str(r8))
	# 违规分：每秒减 1，原因取最近 10 秒分数最多的
	var a2 := AntiCheat.new()
	a2.add(3, 3.0, "加速异常", 1.0)
	a2.add(3, 2.0, "车速异常", 1.1)
	a2.add(3, 2.0, "车速异常", 1.2)
	a2.decay(2.0)
	_ck(is_equal_approx(a2.get_score(3), 5.0) and a2.top_reason(3, 1.3) == "车速异常", "违规分每秒减 1、原因取分数最多的（%.1f %s）" % [a2.get_score(3), a2.top_reason(3, 1.3)])
	# 按名次抽道具的权重（items.json，规格13 §1.1）：第一名抽不到权重为 0 的无敌星 / 牵引光束 / 铁砧 / 万雷 / 子弹头 / 哑炮；
	# 值和 Python 参考端（tools/net/apex_lan_peer.py roll_item，v2.14 的 45 个道具 + dud）算的一样
	var never := true
	for ui in 1000:
		if Items.roll_item(1, 8, ui / 1000.0) in ["star", "tow", "anvil", "thunder", "bullet", "dud"]:
			never = false
	_ck(Items.roll_item(1, 1, 0.0) == "nitro" and Items.roll_item(8, 8, 0.999) == "prank" and Items.roll_item(1, 8, 0.2) == "shield" and Items.roll_item(1, 8, 0.5) == "missile" and Items.roll_item(8, 8, 0.5) == "thunder" and never,
		"按名次抽道具的权重表（%s %s %s %s %s，第一名抽不到权重 0 的 %s）" % [Items.roll_item(1, 1, 0.0), Items.roll_item(8, 8, 0.999), Items.roll_item(1, 8, 0.2), Items.roll_item(1, 8, 0.5), Items.roll_item(8, 8, 0.5), never])
	# ---- 存档纪录签名：被改能发现、对得上照收、旧存档（没签名）照收
	var keep_best: Dictionary = Save.best.duplicate()
	var keep_path := Save.path
	var keep_salt := Save.salt
	Save.persist = true
	Save.path = "user://apex_guard_test.cfg"
	Save.salt = ""
	Save.best = {"FujiSakura_0": 4321.0}
	Save.store()
	Save.best = {}
	Save.load_cfg()
	_ck(is_equal_approx(float(Save.best.get("FujiSakura_0", 0.0)), 4321.0) and not Guard.save_reset and Save.salt != "", "存档纪录签名对得上：照收")
	var cf := ConfigFile.new()
	cf.load(Save.path)
	cf.set_value("g", "best", {"FujiSakura_0": 999999.0})
	cf.save(Save.path)
	Save.load_cfg()
	_ck(Save.best.is_empty() and Guard.save_reset, "存档纪录被改（签名对不上）：发现并清掉")
	Guard.save_reset = false
	cf.erase_section_key("g", "salt")
	cf.erase_section_key("g", "best_sig")
	cf.save(Save.path)
	Save.salt = ""
	Save.load_cfg()
	_ck(is_equal_approx(float(Save.best.get("FujiSakura_0", 0.0)), 999999.0) and not Guard.save_reset, "没有签名的旧存档照收（下次保存补签）")
	DirAccess.remove_absolute(OS.get_user_data_dir() + "/apex_guard_test.cfg")
	Save.persist = false
	Save.path = keep_path
	Save.salt = keep_salt
	Save.best = keep_best
	Guard.save_reset = false
	# ---- 本机自检：内存影子、手里道具的影子、时钟
	_ck(Guard.check_memory() == "", "内存影子：没改时都对得上")
	var top0: Variant = GameData.cars[0]["top"]
	GameData.cars[0]["top"] = float(top0) + 50.0
	var bad_k := Guard.check_memory()
	GameData.cars[0]["top"] = top0
	_ck(bad_k == "car/%s/top" % String(GameData.cars[0]["id"]) and Guard.check_memory() == "", "内存影子：改了车的极速能发现（%s），改回去又对得上" % bad_k)
	# 越野系数（规格14 §1.8，cars.json 的 off_grip / off_drag）也在影子里：改了能发现（车表里没写这个字段时加上也算改）
	var c0: Dictionary = GameData.cars[0]
	var had_og := c0.has("off_grip")
	var og0: Variant = c0.get("off_grip", Car.OFF_GRIP)
	c0["off_grip"] = float(og0) + 0.2
	var bad_og := Guard.check_memory()
	if had_og:
		c0["off_grip"] = og0
	else:
		c0.erase("off_grip")
	_ck(bad_og == "car/%s/off_grip" % String(c0["id"]) and Guard.check_memory() == "", "内存影子：改了车的越野抓地能发现（%s），改回去又对得上" % bad_og)
	items.held = "oil"
	_ck(items.held == "oil" and Guard.tampered == "", "手里道具的影子跟着正常修改走")
	items._held_x ^= 0x5A5A
	var _h := items.held
	_ck(Guard.tampered == "memory", "手里道具在内存里被直接改（影子对不上）能发现")
	Guard.test_reset()
	items.held = ""
	var stc := {}
	var hit := false
	for i in 1800:
		hit = Guard.clock_feed(stc, 100.0 + i / 60.0, 5000.0 + i / 60.0) or hit
	_ck(not hit, "时钟：正常走 30 秒不报")
	stc = {}
	hit = false
	for i in 1800:
		hit = Guard.clock_feed(stc, 100.0 + i / 60.0 * 1.1, 5000.0 + i / 60.0) or hit
	_ck(hit, "时钟：单调时钟比系统时间快 10%（变速齿轮）连续两个 10 秒窗口 → 报")
	stc = {}
	hit = false
	var mono := 100.0
	var sysc := 5000.0
	for i in 6000:
		mono += 1.0 / 60.0
		sysc += 1.0 / 60.0
		if i % 1500 == 1499:
			sysc += 20.0               # 手机休眠 / 切后台：系统时间走了、单调时钟停着
		if i == 3000:
			sysc += 7200.0             # 系统时间被手动调了 2 小时
		if i % 1100 == 1099:
			mono += 2.5                # 卡了一下（加载）
			sysc += 2.5
		hit = Guard.clock_feed(stc, mono, sysc) or hit
	_ck(not hit, "时钟：100 秒里休眠 / 切后台、手动调系统时间、卡顿都不报")
	_ck(Guard.tampered == "" and not Guard.records_off, "本机自检测试后状态清干净")

# ------------------------------------------------------------------ 截图（CI，软件 Vulkan）
func _cap(dir: String, name: String, frames := 6) -> void:
	for i in frames:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_jpg("%s/%s.jpg" % [dir, name], 0.9)
	print("[APEX] shot ", name, " draws=", Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), " prims=", Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME), " objs=", Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME), " t=%.1f" % (Time.get_ticks_msec() / 1000.0))

# 实时跑分（CI 的 macOS，Metal + Mobile 渲染器，关垂直同步）：看每帧 CPU / GPU 耗时。
# 另用 bench_probe.gd 把每帧分成脚本 / 渲染 / 物理等三段、记每帧平均 draws / 三角形和内存（[BENCHX] 行），最后量随机效果车模池的内存（[BENCHMEM]）；
# CI 的 A/B 把 bench_probe.gd 和这几行原样插进 v2.13 基线（scripts/bench_base_patch.py），两边量同一套东西
const BenchProbe := preload("res://scripts/bench_probe.gd")

func _bench() -> void:
	external = true
	sfx.enabled = false
	Save.sound = false
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	# 3D 像素数对齐 iPhone 均衡档（约 1731x800）
	var ws := DisplayServer.window_get_size()
	perf.fixed_scale = clampf(sqrt(1385000.0 / float(ws.x * ws.y)), 0.5, 2.0)
	perf.apply()
	var rid := get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var probe := BenchProbe.new()
	add_child(probe)
	# 全部地图（规格14 §0：新图的帧数不低于老图平均，两张新图也要跑）
	for mi in GameData.MAPS.size():
		if probe.skip_map(mi):
			continue
		load_map(mi)
		goto_menu()
		st = St.PLAY
		ui.screen = "play"
		cam.orbit = false
		car.locked = false
		ui.count = 0.0
		begin_auto()
		for i in 90:
			await get_tree().process_frame
		await probe.settle()
		probe.begin(rid)
		var dts: Array[float] = []
		var rc := 0.0
		var rg := 0.0
		var t0 := Time.get_ticks_usec()
		var last := t0
		while Time.get_ticks_usec() - t0 < 15000000:
			await get_tree().process_frame
			var now := Time.get_ticks_usec()
			dts.append((now - last) / 1000.0)
			last = now
			rc += RenderingServer.viewport_get_measured_render_time_cpu(rid) + RenderingServer.get_frame_setup_time_cpu()
			rg += RenderingServer.viewport_get_measured_render_time_gpu(rid)
		var px := probe.finish(String(GameData.MAPS[mi]["id"]))
		var n := dts.size()
		var sum := 0.0
		for d in dts:
			sum += d
		dts.sort()
		print("[BENCH] %s 帧数 %d 平均 %.2fms(%.0ffps) 中位 %.2f 99%% %.2f 最差 %.1f | 渲染CPU %.2f GPU %.2f | 窗口 %s 3D 比例 %.2f draws %d 三角形 %d" % [GameData.MAPS[mi]["id"], n, sum / n, 1000.0 * n / sum, dts[n / 2], dts[int(n * 0.99)], dts[n - 1], rc / n, rg / n, str(DisplayServer.window_get_size()), perf.fixed_scale, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)), int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))])
		print(px)
		if probe.full_run():
			print(await probe.hud_ab(self, rid, String(GameData.MAPS[mi]["id"])))
		car.stop_auto(false)
	if probe.full_run():
		await probe.car_pool_mem(self)
	get_tree().quit(0)

# 规格14 §2.6 / §2.7：离路的地方各拍几张（地形按相机分块、全区域的树、地形碰撞）。车放到离路几十到两百米的地形上，
# 测试里临时不夹路面护墙 / 游乐场矩形边界，停稳后截图，并打出车和地形的高差（车停在地形碰撞上 ≈ 离地高度）
# 停在指定样条位置的路中线上（朝前、拉手刹），追车镜头截一张 spot<图>_<名>.jpg
func _shots_spots(dir: String, mi: int, spots: Array) -> void:
	var tr: Track = world.track
	for sp in spots:
		var ss := float(sp[0])
		var p := tr.point(ss, 0.0)
		var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 4, 0), p - Vector3(0, 12, 0), 1)
		var h := get_world_3d().direct_space_state.intersect_ray(q)
		var y := (h["position"] as Vector3).y if not h.is_empty() else p.y
		car.teleport(Vector3(p.x, y + 0.1, p.z), tr.yaw_s(ss))
		cam.snap()
		for i in 20:
			car.in_throttle = 0.0
			car.in_brake = 0.0
			car.in_hand = true
			await get_tree().physics_frame
		await _cap(dir, "spot%d_%s" % [mi, String(sp[1])], 8)
	car.in_hand = false

func _shots_offroad(dir: String, mi: int) -> void:
	if world.hdata.is_empty():
		return
	var wl := car.wall_lat
	var bd := car.bounds
	var st0 := st
	st = St.MENU      # 不跑比赛里的掉落 / 翻车复位（山谷里离最近赛道点低 40 m 以上会被放回赛道）
	car.wall_lat = 0.0
	car.bounds = Rect2()
	var wz = world.meta.get("water")
	var water: float = float(wz) if wz != null else -1e9
	var tr := world.track
	var cands: Array = []
	if free_map():
		var b: Array = world.meta.get("bounds", [0.0, 0.0, 0.0, 0.0])
		cands = [[float(b[1]) + 140.0, (float(b[2]) + float(b[3])) * 0.5, PI], [(float(b[0]) + float(b[1])) * 0.5, float(b[2]) - 180.0, PI * 0.5], [float(b[0]) - 120.0, float(b[3]) - 300.0, 0.0]]
	else:
		for q in [[0.2, 80.0], [0.5, -150.0], [0.8, 220.0]]:
			for sg in [1.0, -1.0]:
				var ss := tr.length * float(q[0])
				var p := tr.point(ss, float(q[1]) * sg)
				var h := world.terrain_height(p.x, p.z)
				if not is_nan(h) and h > water + 0.6:
					var d := tr.dir_at(int(ss / tr.length * tr.n))
					cands.append([p.x, p.z, atan2(d.y, d.x)])
					break
	var k := 0
	for c in cands:
		var h := world.terrain_height(float(c[0]), float(c[1]))
		if is_nan(h) or h < water + 0.6:
			continue
		car.teleport(Vector3(float(c[0]), h + 0.8, float(c[1])), float(c[2]))
		cam.snap()
		await _cap(dir, "off%d_%d" % [mi, k], 45)
		var g := car.global_position
		print("[APEX] offroad %s %d 地形 %.2f 车 %.2f 高差 %.2f 着地 %d" % [GameData.MAPS[mi]["id"], k, world.terrain_height(g.x, g.z), g.y, g.y - world.terrain_height(g.x, g.z), car.grounded])
		k += 1
	car.wall_lat = wl
	car.bounds = bd
	st = st0

# v2.14 界面截图：加载、主菜单（三种模式）、焦点框、退出确认（Mac）、设置各页、操作说明各页、HUD（三圈 / 三分钟 / 自由漂移 / 逆行 / 手动挡）、
# 倒计时、暂停、结算（三圈 / 三分钟）。手机 1334x616 跑一遍，Mac 加 --desktop 用 1280x800 再跑一遍
func _uishots(dir: String) -> void:
	external = true
	sfx.enabled = false
	Save.sound = false
	perf.fixed_scale = 1.0
	perf.apply()
	await get_tree().process_frame
	# 需要实车跑完加速和制动，单独运行以免常规软件渲染截图等待数百帧。
	if "--training-shots" in OS.get_cmdline_user_args():
		await _training_shots(dir)
		get_tree().quit(0)
		return
	if "--ghost-shots" in OS.get_cmdline_user_args():
		var passed := await _ghost_shots(dir)
		get_tree().quit(0 if passed else 1)
		return
	ui.begin_loading(1)
	await _cap(dir, "ui_loading", 4)
	load_map(0)
	goto_menu()
	cam.orbit_yaw = 2.4
	Save.best = {GameData.rec_key(0, "0"): 54321.0, GameData.rec_key(0, "1"): 123456.0, GameData.rec_key(0, GameData.LAP_KEY): 101.25, GameData.rec_key(2, "1"): 88888.0}
	for md in 3:
		Save.mode = md
		await _cap(dir, "ui_menu_mode%d" % md, 6)
	Save.mode = 0
	ui.nav_on = true
	ui.nav_id = "start"
	await _cap(dir, "ui_menu_nav", 3)
	ui.nav_on = false
	_on_action("tuning")
	_on_action("tune_stock")
	for i in 6:
		_on_action("tune_minus:0")
		_on_action("tune_plus:1" if i < 4 else "tune_plus:5")
	_on_action("tune_kit:1")
	await _cap(dir, "ui_tuning", 3)
	_on_action("tune_help")
	await _cap(dir, "ui_tuning_help", 3)
	_on_action("tune_resume")
	_on_action("tune_slot:1")
	_on_action("tune_preset:1")
	_on_action("tune_kit:0")
	await _cap(dir, "ui_tuning_slots", 3)
	_on_action("tune_back")
	if Desk.active:
		ui.quit_modal = true
		await _cap(dir, "ui_menu_quit", 3)
		ui.quit_modal = false
	ui.back_to = "menu"
	ui.screen = "settings"
	for tb in (4 if Desk.active else 3):
		ui.set_tab = tb
		await _cap(dir, "ui_settings_%d" % tb, 3)
	ui.set_tab = 0
	ui.screen = "help"
	for tb in 3:
		ui.help_tab = tb
		await _cap(dir, "ui_help_%d" % tb, 3)
	# 倒计时：准备 / 3
	Save.mode = 2
	start_race(false)
	await _cap(dir, "ui_count_ready", 2)
	count = 2.6
	await _cap(dir, "ui_count_3", 2)
	# HUD：自动漂移跑到弯里再交还控制（摆拍；计分的数值手填）
	for md in [2, 1, 0]:
		Save.mode = md
		start_race(false)
		count = 0.0
		st = St.PLAY
		car.locked = false
		begin_auto()
		cam.director = false
		car.auto.seek(24.0 if md != 1 else 40.0)
		car.stop_auto(true)
		cam.snap()
		score.lap = 2
		score.lap_t = 34.56
		score.best_lap = 101.25
		score.time = 135.0
		score.total = 24680
		score.best = 8800
		score.drifting = true
		score.current = 3456.0
		score.mult = 2.5
		score.angle = 38.0
		if md == 0:
			ui.show_callout("CLIPPING ZONE! 完美贴弯", 1)
			ui.zone_main = "鸟居发夹"
			ui.zone_sub = "DRIFT ZONE"
			ui.zone_key = score.zone
			ui.zone_t = 0.6
			ui.wall_toast(23.0)
		for q in 6:
			car.in_throttle = 0.8
			car.in_steer = -0.4
			await get_tree().physics_frame
		await _cap(dir, ["ui_hud_free", "ui_hud_attack", "ui_hud_race"][md], 3)
	# 逆行
	world.track.query(car.global_position, -1)
	var back := Vector3(-world.track.q_dir.x, 0.0, -world.track.q_dir.y)
	car.teleport(world.track.point(world.track.q_s, 0.0) + Vector3(0, 0.2, 0), atan2(back.z, back.x), back * 18.0)
	cam.snap()
	for q in 40:
		car.in_throttle = 0.5
		car.in_steer = 0.0
		await get_tree().physics_frame
	await _cap(dir, "ui_hud_wrong", 3)
	# 三圈竞速里逆行，同时又有检查点横幅：横幅挪到“方向错误”下面，两条不叠（race_hud.gd）
	Save.mode = 2
	start_race(false)
	count = 0.0
	st = St.PLAY
	car.locked = false
	begin_auto()
	cam.director = false
	car.auto.seek(24.0)
	car.stop_auto(true)
	world.track.query(car.global_position, -1)
	back = Vector3(-world.track.q_dir.x, 0.0, -world.track.q_dir.y)
	car.teleport(world.track.point(world.track.q_s, 0.0) + Vector3(0, 0.2, 0), atan2(back.z, back.x), back * 18.0)
	cam.snap()
	for q in 40:
		car.in_throttle = 0.5
		car.in_steer = 0.0
		await get_tree().physics_frame
	score.race.early_ms = Time.get_ticks_msec()
	await _cap(dir, "ui_hud_wrong_banner", 3)
	Save.mode = 0
	# 手动挡：1 挡顶到红线（换挡提示）；手机前两局的触屏说明
	Save.manual = true
	car.manual = true
	start_race(false)
	count = 0.0
	st = St.PLAY
	car.locked = false
	ui.touch_tip = true
	ui.hint_t = 1.0
	world.track.query(car.global_position, -1)
	var fw := Vector3(world.track.q_dir.x, 0.0, world.track.q_dir.y)
	car.teleport(car.global_position, atan2(fw.z, fw.x), fw * 20.0)
	for q in 30:
		car.in_throttle = 1.0
		car.in_steer = 0.0
		await get_tree().physics_frame
	await _cap(dir, "ui_hud_manual", 3)
	Save.manual = false
	car.manual = false
	ui.touch_tip = false
	# 暂停（本局卡片）
	_set_paused(true)
	ui.pause_t = 2.0
	await _cap(dir, "ui_pause", 3)
	_set_paused(false)
	# 结算：三圈竞速（新纪录）/ 三分钟挑战（成绩无效的样子）
	for md in [2, 1]:
		st = St.PLAY
		cur_mode = md
		Save.best = {}
		score.total = 186000 if md == 2 else 95000
		score.best = 12345
		score.peak = 63.0
		score.max_mult = 4.5
		score.best_lap = 98.76
		score.time = 312.4
		_finish()
		if md == 1:
			ui.result["void"] = "车速异常"
			ui.result["flags"] = 0
		ui.result_t = 3.0
		await _cap(dir, "ui_result_%s" % ("race" if md == 2 else "attack"), 3)
	# OGRE（车高 2.443 m）的追车镜头：看 cam.gd 高车抬高 / 拉远合不合适（前方 20 m 的路面要露出车顶皮划艇的上沿）；动态追车、近追车各一张。
	# 放在最后，只在手机那遍跑：Mac（--desktop，1280×800 桌面画质）那遍在软件 Vulkan 上约 2 秒一帧，到这里已经 630 秒，OGRE 段要再 250 秒（run 47269195891）
	if Desk.active:
		get_tree().quit(0)
		return
	print("[APEX] OGRE 段开始 t=%.1f" % (Time.get_ticks_msec() / 1000.0))
	var car0 := Save.car
	for i in GameData.cars.size():
		if String(GameData.cars[i]["id"]) == "Ogre":
			Save.car = i
	car.set_car(Save.car, int(Save.paints[Save.car]))
	print("[APEX] OGRE 换好车 t=%.1f" % (Time.get_ticks_msec() / 1000.0))
	# 展厅看 OGRE 的车头 / 车尾、车顶装备（v214-cars 返工：车尾收进共用碰撞体）
	goto_menu()
	for k in 2:
		cam.orbit_yaw = 2.4 + PI * k
		await _cap(dir, "ui_menu_ogre" if k == 0 else "ui_menu_ogre_back", 6)
	for cm in 2:
		start_race(false)
		count = 0.0
		st = St.PLAY
		car.locked = false
		cam.mode = cm
		world.track.query(car.global_position, -1)
		fw = Vector3(world.track.q_dir.x, 0.0, world.track.q_dir.y)
		car.teleport(car.global_position, atan2(fw.z, fw.x), fw * 20.0)
		cam.snap()
		print("[APEX] OGRE 开局（镜头 %d）t=%.1f" % [cm, Time.get_ticks_msec() / 1000.0])
		for q in 40:
			car.in_throttle = 0.7
			car.in_steer = 0.0
			await get_tree().physics_frame
		await _cap(dir, "ui_hud_ogre" if cm == 0 else "ui_hud_ogre_close", 3)
	cam.mode = 0
	Save.car = car0
	car.set_car(Save.car, int(Save.paints[Save.car]))
	get_tree().quit(0)

# 记录真实的起步路段并补一个测试终点，随后用两种起步时间重跑同一路段。
func _ghost_shots(dir: String) -> bool:
	load_map(GameData.map_index("KuroshioCircuit"))
	goto_menu()
	Save.mode = 2
	for delay in [0.8, 0.0, 1.6]:
		start_race(false)
		st = St.PLAY
		count = 0.0
		car.locked = false
		await hold(delay, 0, 0, 0, false)
		await _drive_track(6.5 if delay == 0.8 else 5.0)
		if delay == 0.8:
			lap_ghost.lap(car, 150.0, score.route_len(world.track), false)
			if not lap_ghost.save_candidate(car.info.id):
				return false
		else:
			ui.zone_main = "鸟居发夹"
			ui.zone_sub = "DRIFT ZONE"
			ui.zone_key = score.zone
			ui.zone_t = 0.6
			await _cap(dir, "ui_ghost_ahead" if delay == 0.0 else "ui_ghost_behind", 3)
			var meters := lap_ghost.lap_meters(score.race.cp, score.last_s, score.race.last == 0)
			print("[GHOST] ", meters, " m, ", lap_ghost.delta, " s")
			if not lap_ghost.has_delta or absf(lap_ghost.delta - (delay - 0.8)) > 0.05:
				return false
		goto_menu()
	return true

func _training_shots(dir: String) -> void:
	load_map(GameData.map_index("TrainingPark"))
	goto_menu()
	Save.mode = 0
	var drafts := Save.tuning_set_for(car.info)
	drafts[1].points = [-10, 6, 0, 0, 0, 4]
	for slot in 2:
		Save.save_tuning_set(car.info, drafts, slot)
		car.set_car(Save.car, int(Save.paints[Save.car]))
		start_race(false)
		st = St.PLAY
		count = 0.0
		car.locked = false
		await _sim_at(0.0)
		cam.snap()
		await hold(3.0, 1, 0, 0, false)
		await hold(1.0, 0, 1, 0, false)
		if slot == 1:
			await _cap(dir, "ui_training_brake", 3)
		for step in 360:
			if training.last_brake > 0.0:
				break
			await get_tree().physics_frame
		await hold(0.12, 0, 0, 0, false)
		if slot == 1:
			await _cap(dir, "ui_training_result", 3)
		_on_action("menu")
	_on_action("tuning")
	await _cap(dir, "ui_tuning_results", 3)

func _shots(dir: String) -> void:
	external = true
	sfx.enabled = false
	Save.sound = false
	perf.fixed_scale = 1.0
	perf.apply()
	await get_tree().process_frame
	# v2.14 两张新图（下标 4 银岭峠、5 星汐湾）接在后面：自动漂移的机位秒数是估的（发夹、隧道、高架各一张），出来不好看再调
	var plan := [[0, 0, [9.0, 22.0, 40.0]], [1, 0, [8.0, 30.0]], [2, 0, [12.0, 34.0]], [3, 0, [3.0, 20.0]], [4, 0, [10.0, 45.0, 110.0]], [5, 0, [10.0, 50.0, 120.0]]]
	for pl in plan:
		var mi: int = pl[0]
		if mi >= GameData.MAPS.size():
			continue
		var t0 := Time.get_ticks_msec()
		Save.car = [0, 5, 4, 1, 7, 8][mi]
		car.set_car(Save.car, int(Save.paints[Save.car]))
		load_map(mi)
		print("[APEX] load ", GameData.MAPS[mi]["id"], " ", Time.get_ticks_msec() - t0, "ms")
		goto_menu()
		cam.orbit_yaw = 2.4
		await _cap(dir, "menu_%d" % mi, 8)
		st = St.PLAY
		ui.screen = "play"
		cam.orbit = false
		car.locked = false
		ui.count = 0.0
		begin_auto()
		cam.director = false
		var k := 0
		for sec in pl[2]:
			car.auto.seek(sec)
			cam.snap()
			score.drifting = true
			score.current = 18650.0
			score.mult = 3.5
			await _cap(dir, "map%d_%d" % [mi, k], 26)
			k += 1
		car.stop_auto(false)
		await _shots_offroad(dir, mi)
		if String(GameData.MAPS[mi]["id"]) == "HoshishioBay":
			# 星汐湾收尾（UE city cdc5e10）要看的：海滨大道 / 霓虹店面、斜拉桥拉索（灰色钢 + 小灯珠）、人工岛、海底隧道洞名牌（隧道 s 4963 起）
			await _shots_spots(dir, mi, [[300.0, "boulevard"], [1000.0, "neon"], [4285.0, "bridge"], [4850.0, "island"], [4935.0, "tunnel"]])
		var park := String(GameData.MAPS[mi]["id"]) == "TrainingPark"
		if park:
			# 坡道与道具
			car.assist = 2
			for c in [[-100.0, 270.0, 0.0, 40.0], [-110.0, -265.0, 0.0, 45.0], [125.0, -10.0, 0.0, 34.0], [-60.0, 402.0, 0.0, 10.0]]:
				car.teleport(Vector3(c[0], 0.1, c[1]), c[2], Vector3(c[3], 0, 0))
				cam.snap()
				car.in_throttle = 1.0
				car.in_steer = 0.0
				await _cap(dir, "train_%d" % int(c[0] + 500), 30)
			# 手动漂移 + 触控 HUD
			car.assist = 0
			car.teleport(Vector3(-290, 0.1, -345), 0.0, Vector3(33, 0, 0))
			cam.snap()
			ui.thr_out = 1.0
			ui.steer_out = -0.8
			for q in 70:
				car.in_throttle = 1.0
				car.in_steer = -1.0 if q < 14 else -0.8
				car.in_hand = q < 14
				ui.touches[0] = {"pos": ui._rects()["gas"][0], "start": ui._rects()["gas"][0], "role": "gas"}
				ui.touches[1] = {"pos": Vector2(150, 470), "start": Vector2(220, 470), "role": "steer"}
				await get_tree().physics_frame
			await _cap(dir, "hud_drift", 2)
			ui.touches.clear()
			# 联机道具（离线摆拍）：道具箱、地上的油渍和震荡雷、右上道具格、护盾和氮气效果、漂移加速条
			items.start(world.track, car.wall_lat)
			var bx: Dictionary = items.boxes[1]
			var bp: Vector3 = bx["pos"]
			world.track.query(bp, -1)
			var fy := atan2(world.track.q_dir.y, world.track.q_dir.x)
			var fdir := Vector3(cos(fy), 0.0, sin(fy))
			car.teleport(bp - fdir * 26.0 - Vector3(0, 0.9, 0), fy, fdir * 6.0)
			items._add_hazard(1, 900, "oil", bp - fdir * 12.0 - Vector3(0, 1.0, 0) + Vector3(fdir.z, 0, -fdir.x) * 2.5)
			items._add_hazard(1, 901, "mine", bp - fdir * 9.0 - Vector3(0, 1.0, 0) - Vector3(fdir.z, 0, -fdir.x) * 2.0)
			items.held = "pulse"
			items.held_t = 2.0
			car.use_shield()
			car.use_nitro()
			car.drift_charge = 1.8
			cam.snap()
			for q in 20:
				car.in_throttle = 0.3
				car.in_steer = 0.0
				car.in_hand = false
				await get_tree().physics_frame
			car.drift_charge = 1.8
			await _cap(dir, "hud_items", 2)
			items.stop()
		if not park:
			for wi in [1, 2]:
				Save.weather[mi] = wi
				world.set_weather(wi)
				_light_fx()
				begin_auto()
				cam.director = false
				car.auto.seek(10.0)
				cam.snap()
				await _cap(dir, "map%d_w%d" % [mi, wi], 22)
				car.stop_auto(false)
		else:
			for wi in [1, 2]:
				Save.weather[mi] = wi
				world.set_weather(wi)
				_light_fx()
				car.teleport(Vector3(-100, 0.1, 285), 0.0, Vector3(20, 0, 0))
				cam.snap()
				await _cap(dir, "map%d_w%d" % [mi, wi], 22)
	ui.back_to = "menu"
	ui.screen = "settings"
	await _cap(dir, "ui_settings", 3)
	ui.screen = "help"
	await _cap(dir, "ui_help", 3)
	ui.screen = "credits"
	await _cap(dir, "ui_credits", 3)
	ui.screen = "pause"
	await _cap(dir, "ui_pause", 3)
	get_tree().quit(0)
