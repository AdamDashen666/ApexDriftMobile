extends Node3D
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
var back_t := -10000         # 主菜单上次按返回键的时间（毫秒），2 秒内再按才退出

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	GameData.load_all()
	testing = args.size() > 0
	Save.persist = not testing
	if not testing:
		Save.load_cfg()
	# 安卓返回键由 go_back() 处理，不让引擎直接退出（project.godot 里也关了）
	get_tree().quit_on_go_back = false
	Droid.init()
	Desk.init(args)
	if not testing:
		Desk.set_fullscreen(Save.fullscreen)
	print("[APEX] method=%s driver=%s adapter=%s refresh=%.1f max_fps=%d size=%s" % [
		RenderingServer.get_current_rendering_method(), RenderingServer.get_current_rendering_driver_name(), RenderingServer.get_video_adapter_name(),
		DisplayServer.screen_get_refresh_rate(), Engine.max_fps, str(DisplayServer.window_get_size())])
	perf = Perf.new()
	add_child(perf)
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
	sfx.enabled = Save.sound
	add_child(sfx)
	var layer := CanvasLayer.new()
	add_child(layer)
	ui = Ui.new()
	ui.main = self
	layer.add_child(ui)
	ui.action.connect(_on_action)
	car.impact.connect(_on_impact)
	car.spin_done.connect(_on_spin)
	score.callout.connect(func(s: String, k: int): ui.show_callout(s, k))
	score.cue.connect(func(n: String): sfx.play(n, -6.0))
	car.set_car(Save.car, int(Save.paints[Save.car]))
	get_tree().root.size_changed.connect(func():
		ui._safe()
		# 桌面版窗口大小会变（进出全屏、拖窗口）：起步分辨率按当前高度重算
		if Desk.active:
			perf.setup(Save.quality))
	for a in args:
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
		if a.begins_with("--lantest="):
			_lantest(a.substr(10), args)
			return
	await get_tree().process_frame
	await get_tree().process_frame
	load_map(Save.map)
	goto_menu()
	Save.store()
	print("[APEX] 进入主菜单")
	Droid.request_max_refresh(true)
	# 第一次画主菜单要编译着色器，设备上可能要十几秒；CI 的安卓模拟器等这一行再截图
	await RenderingServer.frame_post_draw
	print("[APEX] 主菜单首帧已画出")

func _on_spin() -> void:
	score.spin()
	spins_seen += 1

func _perf_step() -> void:
	if world != null:
		world.sun.shadow_enabled = perf.step < 3

func free_map() -> bool:
	return world != null and world.meta.get("free", false)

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
	_perf_step()
	loaded_map = i
	car.track = world.track
	car.wall_lat = float(world.meta.get("wall", 0.0))
	car.free_roam = free_map()
	# 游乐场边界：水泥墩在边界内 12m，车中心再往里 4m
	var bd: Array = world.meta.get("bounds", [-500.0, 500.0, -500.0, 500.0])
	car.bounds = Rect2(float(bd[0]) + 16.0, float(bd[2]) + 16.0, float(bd[1]) - float(bd[0]) - 32.0, float(bd[3]) - float(bd[2]) - 32.0) if free_map() else Rect2()
	ui.set_map(world.track, world.meta)
	ui.accent = GameData.MAPS[i]["accent"]
	_light_fx()
	fx.clear()
	place_at_start()

func _light_fx() -> void:
	var n: bool = world.wx["night"]
	fx.set_light(Color(0.40, 0.42, 0.48) if n else Color(0.90, 0.91, 0.94).lerp(world.wx["color"], 0.4))
	if car.head_l:
		car.head_l.visible = n
	if car.mats.has("Head"):
		car.mats["Head"].emission_energy_multiplier = 3.5 if n else 0.8

func place_at_start() -> void:
	if car.auto != null:
		car.stop_auto(false)
	var s: Array = world.meta["start"]
	car.teleport(Vector3(s[0], float(s[1]) + 0.06, s[2]), float(world.meta["start_yaw"]))
	cam.snap()

func goto_menu() -> void:
	st = St.MENU
	ui.screen = "menu"
	car.locked = true
	place_at_start()
	score.reset()
	if world.dyn_bodies.size() > 0:
		_reset_props()
	fx.clear()
	cam.orbit = true
	sfx.set_engine(false)
	Engine.time_scale = 1.0
	get_tree().paused = false

func start_race(auto: bool) -> void:
	st = St.COUNT
	ui.screen = "play"
	cam.orbit = false
	cam.director = false
	Engine.time_scale = 1.0
	place_at_start()
	if world.dyn_bodies.size() > 0:
		_reset_props()
	fx.clear()
	score.reset()
	car.assist = Save.assist
	car.locked = true
	auto_pending = auto
	count = 3.0
	last_count = 4
	ui.touches.clear()
	ui.hint_t = 0.0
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
		a.prepare(world.track, car.info, Vector3(s[0], s[1], s[2]), 4.4)
		auto_cache[key] = a
	a.spin_started.connect(func(): score.spin())
	return a

func begin_auto() -> void:
	var a := _plan_auto()
	car.start_auto(a)
	cam.director = Save.director
	cam.snap()

func _physics_process(dt: float) -> void:
	if world == null:
		return
	if net != null:
		_tick_net(dt)
	match st:
		St.COUNT:
			count -= dt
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
			if not external:
				_drive_input()
			score.update(dt, car, world.track, free_map())
			if car.auto != null and car.auto.done:
				_auto_finished()
			if net_on():
				if score.finished and not net_done:
					_net_finish()
			elif Save.mode == 1 and car.auto == null and score.time >= 180.0 and not testing:
				_finish()
			if car.flip_t > 2.2 and not external:
				reset_car()
			if car.global_position.y < world.track.q_y - 40.0 or car.global_position.y < -60.0 and free_map():
				place_at_start()
			_drift_haptic()
	if ui:
		ui.count = count if st == St.COUNT else 0.0

func _drive_input() -> void:
	if car.auto != null:
		if ui.any_drive_input() and car.auto.t > 0.6:
			car.stop_auto(true)
			cam.director = false
			ui.show_callout("已接管，自动漂移取消", 0)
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
	var lap := car.auto.t
	var sp := car.auto.spins_done
	car.stop_auto(false)
	cam.director = false
	place_at_start()
	if world.dyn_bodies.size() > 0:
		_reset_props()
	score.reset()
	ui.show_callout("自动漂移完成 %s · 360° x%d" % [Score.fmt_time(lap), sp], 1)

func _finish() -> void:
	score.bank()
	st = St.RESULT
	var key := "%s_%d" % [GameData.MAPS[Save.map]["id"], Save.mode]
	var rec := Save.record(key, float(score.total))
	ui.result = {"total": score.total, "best": score.best, "peak": score.peak, "record": rec}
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
	else:
		world.track.query(car.global_position, car.hint)
		var tr := world.track
		var pt := tr.point(tr.q_s, clampf(tr.q_lat, -4.0, 4.0))
		car.teleport(pt + Vector3(0, 0.1, 0), atan2(tr.q_dir.y, tr.q_dir.x))
	cam.snap()

func _on_impact(strength: float, pos: Vector3, is_prop: bool) -> void:
	impacts_seen += 1
	if is_prop:
		sfx.play("SFX_Impact_Graze", clampf(-16.0 + strength * 6.0, -18.0, -4.0), randf_range(0.9, 1.15))
		score.prop_hit()
		if Save.haptics and strength > 0.6 and not testing:
			Input.vibrate_handheld(12)
		return
	score.wall(strength)
	sfx.play("SFX_Impact_Heavy" if strength > 6.0 else "SFX_Impact_Graze", clampf(-14.0 + strength * 1.4, -14.0, 0.0))
	fx.burst(pos, strength)
	cam.kick(clampf(strength * 0.08, 0.0, 0.8))
	if Save.haptics and strength > 1.5 and not testing:
		Input.vibrate_handheld(int(clampf(15.0 + strength * 5.0, 15.0, 70.0)))

func _process(_dt: float) -> void:
	if world != null and car != null:
		world.follow(car.visual_xf().origin)

func _set_paused(p: bool) -> void:
	if net_on():
		# 联机不能停世界：只开菜单，车松油门踩刹车（计时照走），这期间算幽灵
		if p:
			st = St.PAUSE
			ui.screen = "pause"
			car.in_throttle = 0.0
			car.in_steer = 0.0
			car.in_hand = false
			car.in_brake = 1.0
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
		Engine.time_scale = 0.0
		sfx.set_engine(false)
	else:
		Engine.time_scale = 1.0
		st = St.COUNT if count > 0.0 else St.PLAY
		ui.screen = "play"
		ui.touches.clear()
		sfx.set_engine(Save.sound)

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		if ui != null and not testing and (st == St.PLAY or st == St.COUNT):
			_set_paused(true)
	elif what == NOTIFICATION_APPLICATION_RESUMED or what == NOTIFICATION_APPLICATION_FOCUS_IN:
		# 安卓回到前台时渲染 Surface 可能是新建的，刷新率申请要重新投；刘海位置也可能变了
		Droid.request_max_refresh(true)
		if ui != null:
			ui._safe()
	elif what == NOTIFICATION_WM_GO_BACK_REQUEST:
		go_back()

func _unhandled_input(ev: InputEvent) -> void:
	# 桌面上 Esc 等同安卓返回键
	var k := ev as InputEventKey
	if k != null and k.pressed and not k.echo and k.keycode == KEY_ESCAPE:
		go_back()
		return
	if not Desk.active or ui == null:
		return
	# 桌面版快捷键（驾驶键在 Ui._read_controls）
	if k != null and k.pressed and not k.echo:
		var code := k.physical_keycode if k.physical_keycode != 0 else k.keycode
		match code:
			KEY_R:
				if ui.screen == "play":
					_on_action("reset")
			KEY_C:
				if ui.screen == "play":
					_on_action("cam")
			KEY_P:
				if ui.screen == "play" or ui.screen == "pause":
					go_back()
			KEY_F, KEY_F11:
				_on_action("set_full:%d" % int(not Save.fullscreen))
			KEY_ENTER, KEY_KP_ENTER:
				match ui.screen:
					"menu": _on_action("start")
					"pause": _on_action("resume")
					"result": _on_action("restart")
	var j := ev as InputEventJoypadButton
	if j != null and j.pressed:
		match j.button_index:
			JOY_BUTTON_START:
				if ui.screen == "play" or ui.screen == "pause":
					go_back()
				elif ui.screen == "menu":
					_on_action("start")
			JOY_BUTTON_Y:
				if ui.screen == "play":
					_on_action("reset")
			JOY_BUTTON_X:
				if ui.screen == "play":
					_on_action("cam")

# 安卓返回键（含手势返回）：游戏中打开暂停菜单，各级菜单返回上一级；主菜单上只提示，2 秒内再按一次才退出
func go_back() -> void:
	if ui == null:
		return
	print("[APEX] 返回键：", ui.screen)
	match ui.screen:
		"play":
			if st == St.PLAY or st == St.COUNT:
				sfx.play("SFX_UI_Click", -10.0)
				_set_paused(true)
		"pause":
			_on_action("resume")
		"settings", "help":
			_on_action("back")
		"credits":
			_on_action("back2")
		"result":
			_on_action("menu")
		"lan":
			_on_action("lan_back")
		"menu":
			var now := Time.get_ticks_msec()
			if now - back_t < 2000:
				get_tree().quit()
			else:
				back_t = now
				ui.show_toast("再按一次返回键退出")

func _on_action(id: String) -> void:
	sfx.play("SFX_UI_Click", -10.0)
	var p := id.split(":")
	var v := int(p[1]) if p.size() > 1 else 0
	match p[0]:
		"start": start_race(false)
		"auto": start_race(true)
		"map":
			if v != Save.map or loaded_map != v:
				Save.map = v
				ui.accent = GameData.MAPS[v]["accent"]
				ui.msg = "正在载入 " + String(GameData.MAPS[v]["name"])
				ui.screen = "loading"
				await get_tree().process_frame
				await get_tree().process_frame
				load_map(v)
				goto_menu()
				Save.store()
		"weather":
			Save.weather[Save.map] = v
			world.set_weather(v)
			_light_fx()
			Save.store()
		"mode":
			Save.mode = v
			Save.store()
		"assist":
			Save.assist = v
			Save.store()
		"car":
			Save.car = posmod(Save.car + v, GameData.cars.size())
			car.set_car(Save.car, int(Save.paints[Save.car]))
			_light_fx()
			Save.store()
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
		"back": ui.screen = ui.back_to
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
				goto_menu()
		"reset":
			if st == St.PLAY:
				reset_car()
		"cam": cam.mode = (cam.mode + 1) % 3
		"director":
			Save.director = not Save.director
			cam.director = Save.director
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
			world._petals()
			perf.setup(v)
			Save.store()
		"set_fps":
			Save.show_fps = v == 1
			Save.store()
		"set_snd":
			Save.sound = v == 1
			sfx.enabled = Save.sound
			if st == St.PLAY or st == St.COUNT:
				sfx.set_engine(Save.sound)
			Save.store()
		"lan", "lan_back", "lan_join", "lan_create", "lan_c_ok", "lan_c_cancel", "lan_c_mode", "lan_c_map", "lan_c_weather", "lan_name", "lan_ip", "lan_text_ok", "lan_text_cancel", "lan_msg_ok", "lan_start", "lan_leave", "lan_map", "lan_mode", "lan_weather", "lan_return", "lan_join_cancel":
			_lan_action(p[0], v)
		"set_hap":
			Save.haptics = v == 1
			Save.store()

# ------------------------------------------------------------------ 局域网联机（协议见 UE 工程 Tools/net/LAN_PROTOCOL.md，和 Windows / Mac 互通）
var net: Net
var puppets := {}
var net_was := false
var net_placed := false
var net_run := false
var net_done := false
var net_race := -1
var net_seen := ""
var net_loading := false
var ghost_until := 0.0

func net_on() -> bool:
	return net != null and net.active()

func _net_profile() -> void:
	if Save.net_name == "":
		Save.net_name = "车手%03d" % randi_range(100, 999)
		Save.store()
	net.set_profile(Save.net_name, String(GameData.cars[Save.car]["id"]), int(Save.paints[Save.car]))

func _lan_action(id: String, v: int) -> void:
	match id:
		"lan":
			_net_profile()
			if not net.active():
				net.start_browse()
			ui.lan_modal = ""
			ui.screen = "lan"
		"lan_back":
			if ui.lan_modal != "":
				ui.lan_close_modal()
			elif net.joining():
				net.leave()
				net.start_browse()
			elif net.active():
				net_leave()
			else:
				net.stop_browse()
				ui.screen = "menu"
		"lan_join":
			if v >= 0 and v < net.rooms.size():
				var r: Dictionary = net.rooms[v]
				if String(r.get("c", "")) != Net.CONTENT:
					ui.lan_show("对方的游戏版本不同，不能一起玩（两边更新到同一版本）")
				elif int(r.get("players", 0)) >= int(r.get("max", 8)):
					ui.lan_show("房间已满（最多 8 人）")
				elif String(r.get("phase", "")) != "lobby" and String(r.get("phase", "")) != "free":
					ui.lan_show("房间正在比赛，等这一局结束再加入")
				else:
					_net_profile()
					net.join(r)
		"lan_join_cancel":
			net.leave()
			net.start_browse()
		"lan_create":
			ui.lan_c = {"map": Save.map, "free": GameData.MAPS[Save.map]["id"] == "TrainingPark", "weather": int(Save.weather[Save.map])}
			ui.lan_modal = "create"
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
			if not net.host("", String(GameData.MAPS[int(ui.lan_c["map"])]["id"]), "free" if ui.lan_c["free"] else "race", int(ui.lan_c["weather"])):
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
		"lan_return":
			if net.is_host():
				net.host_return_lobby()

# 离开房间（房主 = 关房），回联机列表
func net_leave() -> void:
	net.leave()
	_net_cleanup()
	goto_menu()
	net.start_browse()
	ui.screen = "lan"

func _net_cleanup() -> void:
	for s in puppets:
		puppets[s].queue_free()
	puppets.clear()
	net_was = false
	net_placed = false
	net_run = false
	net_done = false
	net_race = -1
	net_seen = ""
	Engine.time_scale = 1.0

func _tick_net(dt: float) -> void:
	var why := net.take_end_reason()
	if why != "":
		_net_cleanup()
		goto_menu()
		ui.screen = "lan"
		ui.lan_show(why)
		net.start_browse()
		return
	if not net.active():
		if puppets.size() > 0:
			_net_cleanup()
		return
	if not net_was:
		net_was = true
		net_seen = ""
		net_race = -1
	_net_profile()
	var ph := net.phase()
	var room: Dictionary = net.room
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
	elif not net_loading:
		var mi := GameData.map_index(String(room["map"]))
		if mi != loaded_map or String(GameData.MAPS[mi]["id"]) != String(room["map"]):
			_net_load(mi)
			net_seen = ph
			return
		if not net_placed:
			var w := clampi(int(room.get("weather", 0)), 0, 2)
			if int(Save.weather[mi]) != w:
				Save.weather[mi] = w
				world.set_weather(w)
				_light_fx()
			goto_menu()
			_net_place(net.slot)
			net_placed = true
			net.set_loaded(String(room["map"]))
			ui.screen = "lanwait"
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
					net_done = true
					st = St.RESULT
					car.locked = true
					ui.screen = "lanwait"
	net_seen = ph
	# 本地车上报
	var ghost := st == St.COUNT or st == St.PAUSE or st == St.MENU or Net.now() < ghost_until or net_done
	if net_placed and ph != "lobby":
		var fl := 0
		if ghost:
			fl |= Net.F_GHOST
		if world.wx["night"]:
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
		var racing: bool = String(room.get("mode", "")) == "race" and net_run
		net.submit_car(car.global_position, car.global_transform.basis, car.visual_vel(), car.angular_velocity.y, {"flags": fl, "steer": rad_to_deg(car.steer_vis),
			"thr": car.in_throttle, "rpm": car.rpm, "gear": -1 if car.reverse else car.gear, "lap": score.lap if racing else 0,
			"dist": score.progress_m(world.track) if racing else 0.0, "skid": car.skid})
	_update_puppets(dt, ph != "lobby" and net_placed, ghost)

func _net_load(mi: int) -> void:
	net_loading = true
	net.set_loaded("")
	for s in puppets:
		puppets[s].queue_free()
	puppets.clear()
	ui.accent = GameData.MAPS[mi]["accent"]
	ui.msg = "正在载入 " + String(GameData.MAPS[mi]["name"])
	ui.screen = "loading"
	await get_tree().process_frame
	await get_tree().process_frame
	Save.map = mi
	load_map(mi)
	net_loading = false

func _net_enter_room() -> void:
	# 一局结束（房主返回房间）：车回展示位，界面回房间
	for s in puppets:
		puppets[s].queue_free()
	puppets.clear()
	net_placed = false
	net_run = false
	net_done = false
	goto_menu()
	net.set_ready(false)
	net.set_loaded("")
	ui.screen = "lan"

# 发车位（和 UE 的 NetGridTransform 同一规则，见协议“发车位”）
func _net_place(slot_i: int) -> void:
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
	net_run = true
	net_done = false
	ui.screen = "play"
	cam.orbit = false
	cam.director = false
	Engine.time_scale = 1.0
	if world.dyn_bodies.size() > 0:
		_reset_props()
	fx.clear()
	score.reset()
	score.laps_total = 3 if race else 0
	car.assist = Save.assist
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
	net_done = true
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
			if int(p["slot"]) != net.slot and String(p.get("loaded", "")) == String(net.room.get("map", "")):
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
		pz.set_car(String(want[s].get("car", "HeroCar")), int(want[s].get("paint", 0)))
		pz.name_tag = String(want[s].get("name", ""))
		pz.apply(smp, dt, not local_ghost and (int(smp["rec"]["flags"]) & Net.F_GHOST) == 0)

func _on_bump(strength: float, pos: Vector3) -> void:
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

# 测试一直在平地上：没撞上坡道、没翻
func _flat() -> bool:
	return _ymax < 0.6 and _upmin > 0.9

func _sim_at(kmh: float) -> void:
	car.teleport(sim_p0, 0.0, Vector3(kmh / 3.6, 0, 0))
	await hold(0.3, 1.0 if kmh > 0.0 else 0.0, 0, 0, false)
	_trk_reset()

# 拟真档（v2.5 的做法 + v2.10 的倒着滑）：对照 Windows 版 -ApexBenchSim / -ApexBenchGrip 的场景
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
		# 自动漂移整圈
		var ta := Time.get_ticks_msec()
		score.reset()
		begin_auto()
		var plan_ms := Time.get_ticks_msec() - ta
		var a := car.auto
		var maxlat := 0.0
		var bad := false
		var ymin := 1e9
		var gap := 0.0
		for i in 120 * 200:
			await get_tree().physics_frame
			if car.auto == null or a.done:
				break
			if i % 4 == 0:
				world.track.query(a.xf.origin, -1 if i % 40 == 0 else car.hint)
				maxlat = maxf(maxlat, absf(world.track.q_lat))
				gap = maxf(gap, absf(a.xf.origin.y - world.track.q_y))
				if not a.xf.origin.is_finite() or not a.xf.basis.is_finite():
					bad = true
		_ck(not bad and a.done and maxlat < 6.5 and gap < 0.6, "自动一圈：完成=%s 用时 %.1fs 最高 %.0fkm/h 漂移占比 %d%% 360=%d/%d 最大横偏 %.1fm 高差 %.2f 规划 %dms 得分 %d" % [a.done, a.t, a.vmax * 3.6, int(a.drift_frac * 100), a.spins_done, a.spins.size(), maxlat, gap, plan_ms, score.total + int(score.current)])
		_ck(a.spins.size() >= 2, "自动 360 次数 %d" % a.spins.size())
		await ticks(30)
		_ck(car.auto == null and car.speed < 1.0, "自动跑完复位：车速 %.2f" % car.speed)
		# 起步直线
		place_at_start()
		await ticks(30)
		await hold(3.0, 1, 0, 0, false)
		_ck(car.kmh > 85.0, "3 秒加速到 %.0f" % car.kmh)
		# 撞墙：满舵开 6 秒，不出护墙、不翻、不 NaN
		await hold(6.0, 1, 0, 1, false)
		world.track.query(car.global_position, -1)
		# 游乐场满舵乱开会开上倾角椭圆（坡面最陡约 60°），只要求没翻
		_ck(car.global_position.is_finite() and (free_map() or absf(world.track.q_lat) < 9.2) and car.global_transform.basis.y.y > (0.2 if free_map() else 0.5), "乱开：横偏 %.1f 竖直 %.2f 车速 %.0f" % [world.track.q_lat, car.global_transform.basis.y.y, car.kmh])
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
	await _sim_tests()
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
		for i in int(float(r[5]) * 120.0):
			car.in_throttle = 1.0 if car.kmh < float(r[4]) else 0.3
			car.in_steer = clampf(wrapf(yaw - car.heading(), -PI, PI) * 3.0, -0.5, 0.5)
			await get_tree().physics_frame
			if car.grounded < 2:
				air += 1.0 / 120.0
			top = maxf(top, car.global_position.y)
			minup = minf(minup, car.global_transform.basis.y.y)
		_ck(minup > 0.35 and car.global_transform.basis.y.y > 0.8 and car.global_position.y > -0.6, "坡道 %s：腾空 %.2fs 最高 %.1fm 最小竖直 %.2f 结束竖直 %.2f 车速 %.0f" % [r[0], air, top, minup, car.global_transform.basis.y.y, car.kmh])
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
	# 动态分辨率与兜底档
	perf.fixed_scale = 0.0
	perf.setup(1)
	perf.native = 120.0
	perf.target = 120.0
	perf.lo = 0.5
	perf.hi = 0.9
	perf.scale = 0.9
	for q in 120:
		perf.fps = 85.0
		perf.low_fps = 60.0
		perf._decide()
	_ck(perf.scale < 0.45 and perf.step == 3 and not world.sun.shadow_enabled, "掉帧兜底：比例 %.2f 档 %d" % [perf.scale, perf.step])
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
	Save.paints = [0, 0, 0, 0, 0, 0, 0]
	Save.weather = [0, 0, 0, 0]
	Save.best = {}
	Save.steer_sens = 1.0
	Save.load_cfg()
	_ck(Save.map == 2 and Save.car == 3 and int(Save.paints[3]) == 6 and int(Save.weather[2]) == 1 and is_equal_approx(Save.steer_sens, 1.35) and is_equal_approx(float(Save.best.get("FujiSakura_0", 0.0)), 12345.0), "存档写读")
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
	# 主菜单地图卡片：用真实触摸逐张点（Windows 版 v2.6 修过第 4 张卡片点不了），点开始确认进的是训练场
	goto_menu()
	for mi in [0, 3]:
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
	# 触控：按油门 + 左滑
	var e := InputEventScreenTouch.new()
	e.index = 0
	e.pressed = true
	e.position = ui._rects()["gas"][0]
	ui._input(e)
	var e2 := InputEventScreenTouch.new()
	e2.index = 1
	e2.pressed = true
	e2.position = Vector2(200, 400)
	ui._input(e2)
	var d := InputEventScreenDrag.new()
	d.index = 1
	d.position = Vector2(280, 400)
	ui._input(d)
	await ticks(60)
	_ck(ui.thr_out > 0.9 and ui.steer_out > 0.6 and car.in_throttle > 0.9, "触控：油门 %.1f 方向 %.2f" % [ui.thr_out, ui.steer_out])
	e.pressed = false
	ui._input(e)
	e2.pressed = false
	ui._input(e2)
	await ticks(4)
	_ck(ui.thr_out < 0.1 and absf(ui.steer_out) < 0.05, "松手归零")
	_on_action("auto")
	await ticks(120 * 3 + 200)
	_ck(car.auto != null, "菜单启动自动漂移")
	e.pressed = true
	ui._input(e)
	await ticks(10)
	_ck(car.auto == null, "碰油门接管")
	e.pressed = false
	ui._input(e)
	_on_action("menu")
	await ticks(5)
	# 返回键：帮助 → 菜单；主菜单只提示不退出
	_on_action("help")
	go_back()
	await ticks(2)
	_ck(ui.screen == "menu", "返回键：帮助回菜单")
	go_back()
	await ticks(2)
	_ck(st == St.MENU and ui.toast != "" and not get_tree().quit_on_go_back, "返回键：主菜单只提示不退出")
	print("AUTOTEST %s fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	get_tree().quit(0 if fails == 0 else 1)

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
	_ck(cam.mode == (m0 + 1) % 3, "C 换视角")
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
	await _press(KEY_F)
	_ck(Save.fullscreen != f0, "F 切换全屏设置")
	await _tap("set_full:1")
	_ck(Save.fullscreen, "设置页点全屏")
	await _tap("set_q:2")
	_ck(Save.quality == 2, "设置页点精致画质")
	await _tap("set_q:1")
	await _tap("back")
	await get_tree().process_frame
	_ck(ui.screen == "pause", "设置返回暂停")
	await _tap("menu")
	await ticks(5)
	_ck(st == St.MENU, "回主菜单")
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

func _lan_py(peer: String, extra: Array) -> void:
	var argv := PackedStringArray([peer])
	for e in extra:
		argv.append(String(e))
	lan_peer_pid = OS.create_process("python" if OS.get_name() == "Windows" else "python3", argv)
	print("[LAN] python 对端 pid=%d %s" % [lan_peer_pid, " ".join(argv)])

func _lan_until(cond: Callable, sec: float, what: String) -> bool:
	var t0 := Net.now()
	while not cond.call():
		if Net.now() - t0 > sec:
			_ck(false, "等待超时（%.0f 秒）：%s" % [sec, what])
			return false
		await get_tree().process_frame
	print("  ...  %s（%.1f 秒）" % [what, Net.now() - t0])
	return true

func _lan_events(path: String) -> Dictionary:
	var out := {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line == "":
			continue
		var j = JSON.parse_string(line)
		if j is Dictionary:
			out[String(j.get("ev", ""))] = j
	return out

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
	await ticks(3)
	if role == "host":
		await _lantest_host(peer, plog, shots)
	else:
		await _lantest_join(peer, plog)
	if lan_peer_pid > 0 and OS.is_process_running(lan_peer_pid):
		OS.kill(lan_peer_pid)
	net.leave()
	print("LANTEST %s %s fails=%d" % [role, "PASS" if fails == 0 else "FAIL", fails])
	get_tree().quit(0 if fails == 0 else 1)

# 撞车：前方 30 m 停一辆别人的车（傀儡碰撞盒），60 km/h 滑行撞上去：两车等质量，不该把车撞飞
func _lantest_bump() -> void:
	st = St.PLAY
	ui.screen = "play"
	car.locked = false
	var b := car.global_transform.basis
	var p0 := car.global_position
	var pz := Puppet.new()
	add_child(pz)
	pz.set_car(String(GameData.cars[2]["id"]), 1)
	var at := p0 + b.x * 30.0
	var smp := {"pos": at, "basis": b, "vel": Vector3.ZERO, "rec": {"steer": 0.0, "flags": 0}, "tele": false}
	pz.apply(smp, 1.0 / 120.0, true)
	car.teleport(p0 + Vector3(0, 0.06, 0), atan2(b.x.z, b.x.x), b.x * 16.7)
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
	_ck(pz.bumps >= 1, "撞上别人的车：检测到 %d 次碰撞" % pz.bumps)
	_ck(v0 > 12.0 and vmin < v0 * 0.75, "撞后减速：%.1f → %.1f m/s" % [v0, vmin])
	_ck(vy < 4.0 and lift < 1.2, "没被撞飞：最大竖直速度 %.2f m/s，最高抬起 %.2f m" % [vy, lift])
	_ck(back < 0.6, "别人的车被撞开后拉回网络位置：差 %.2f m" % back)
	pz.queue_free()
	car.in_brake = 1.0
	await ticks(60)
	car.in_brake = 0.0

func _lantest_host(peer: String, plog: String, shots: String) -> void:
	var mi := GameData.map_index("KuroshioCircuit")
	Save.map = mi
	Save.car = 0
	car.set_car(Save.car, int(Save.paints[Save.car]))
	load_map(mi)
	goto_menu()
	await ticks(30)
	await _lantest_bump()
	# 先算好自己的发车位：Python 的假车倒计时时停在本机前方 16 m、偏右 3 m（拍名牌），开跑后绕 60 m 的圆
	_net_place(0)
	await ticks(6)
	var b := car.global_transform.basis
	var tgt := car.global_position + b.x * 16.0 + b.z * 3.0
	var c := Net.to_ue(tgt) + Vector3(60, 0, 0)     # Python 客户端的假车从圆上 180° 处出发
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
	_ck(net.is_host() and net.active() and String(net.room["map"]) == "KuroshioCircuit" and String(net.room["mode"]) == "race" and not net.browsing, "创建竞速房间（房主不再扫描）")
	await ticks(4)
	_lan_py(peer, ["join", "auto", "--name", "PyBot", "--car", String(GameData.cars[1]["id"]), "--ready", "--finish-after", "14", "--leave-after-results",
		"--center=%.2f,%.2f,%.2f" % [c.x, c.y, c.z], "--log", plog, "--quit-after", "150", "--find-timeout", "40"])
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
	car.in_throttle = 0.45
	var t_cd := t_cd0
	await _lan_wait_sec(1.0)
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
	if shots != "":
		await _cap(shots, "lan_race", 4)
	_on_action("pause")
	_ck(st == St.PAUSE and ui.screen == "pause" and net.phase() == "race", "联机暂停：只开菜单，比赛不停")
	if shots != "":
		await _cap(shots, "lan_pause", 3)
	_on_action("resume")
	_ck(st == St.PLAY and ui.screen == "play", "继续")
	await _lan_wait_sec(1.5)
	car.in_throttle = 0.0
	car.in_brake = 1.0
	_net_finish()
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
	_ck(shots != "" or int(rc.get("0", 0)) / span > 15.0, "Python 收到本机的车：%d 条 / %.1f 秒（每秒 %.1f，房主每秒发 30）" % [int(rc.get("0", 0)), span, int(rc.get("0", 0)) / span])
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
	ok = await _lan_until(func(): return puppets.has(0) and puppets[0].visible, 3.0, "看到房主的车")
	if not ok:
		return
	var pz: Puppet = puppets[0]
	car.in_throttle = 0.4
	var t_free := Net.now()
	await _lan_wait_sec(1.0)
	var p1 := pz.global_position
	var t1 := Net.now()
	await _lan_wait_sec(1.0)
	var el := Net.now() - t1
	var spd := 120.0 * asin(clampf(pz.global_position.distance_to(p1) / 120.0, 0.0, 1.0)) / el
	var rad := Vector2(pz.global_position.x, pz.global_position.z).length()
	_ck(spd > 26.0 and spd < 34.0 and absf(rad - 60.0) < 2.5, "房主的车在跑：%.1f m/s（量了 %.2f 秒），半径 %.1f m" % [spd, el, rad])
	_ck(pz.name_tag == "PyHost", "名牌 %s" % pz.name_tag)
	_on_action("reset")
	_ck(Net.now() < ghost_until, "复位后 3 秒幽灵")
	car.in_throttle = 0.0
	ok = await _lan_until(func(): return net.phase() == "lobby" and ui.screen == "lan", 25.0, "房主结束自由驾驶 → 回房间")
	if not ok:
		return
	_ck(puppets.is_empty(), "回房间后清掉别人的车")
	ok = await _lan_until(func(): return not net.active() and ui.screen == "lan" and ui.lan_modal == "msg", 15.0, "房主关房间 → 提示")
	print("  提示：", ui.lan_msg)
	await _lan_wait_sec(1.0)
	var ev := _lan_events(plog)
	var q: Dictionary = ev.get("quit", {})
	var rc: Dictionary = q.get("remote_cars", {})
	_ck(ev.has("join") and ev.has("loaded"), "Python 房主那边看到加入和加载：%s" % str(ev.keys()))
	_ck(int(rc.get("1", 0)) > 60, "Python 房主收到本机的车：%d 条（自由驾驶开始后 %.0f 秒）" % [int(rc.get("1", 0)), Net.now() - t_free])

# ------------------------------------------------------------------ 截图（CI，软件 Vulkan）
func _cap(dir: String, name: String, frames := 6) -> void:
	for i in frames:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_jpg("%s/%s.jpg" % [dir, name], 0.9)
	print("[APEX] shot ", name, " draws=", Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME), " prims=", Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME), " objs=", Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))

# 实时跑分（CI 的 macOS，Metal + Mobile 渲染器，关垂直同步）：看每帧 CPU / GPU 耗时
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
	for mi in 4:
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
		var n := dts.size()
		var sum := 0.0
		for d in dts:
			sum += d
		dts.sort()
		print("[BENCH] %s 帧数 %d 平均 %.2fms(%.0ffps) 中位 %.2f 99%% %.2f 最差 %.1f | 渲染CPU %.2f GPU %.2f | 窗口 %s 3D 比例 %.2f draws %d" % [GameData.MAPS[mi]["id"], n, sum / n, 1000.0 * n / sum, dts[n / 2], dts[int(n * 0.99)], dts[n - 1], rc / n, rg / n, str(DisplayServer.window_get_size()), perf.fixed_scale, int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))])
		car.stop_auto(false)
	get_tree().quit(0)

func _shots(dir: String) -> void:
	external = true
	sfx.enabled = false
	Save.sound = false
	perf.fixed_scale = 1.0
	perf.apply()
	await get_tree().process_frame
	var plan := [[0, 0, [9.0, 22.0, 40.0]], [1, 0, [8.0, 30.0]], [2, 0, [12.0, 34.0]], [3, 0, [3.0, 20.0]]]
	for pl in plan:
		var mi: int = pl[0]
		var t0 := Time.get_ticks_msec()
		Save.car = [0, 5, 4, 1][mi]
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
		if mi == 3:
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
		if mi < 3:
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
