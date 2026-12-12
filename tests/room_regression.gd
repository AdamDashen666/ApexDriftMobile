extends SceneTree

# godot --headless --path game --script ../tests/room_regression.gd
const MAP := "KuroshioCircuit"
var game
var failures := 0

func _initialize() -> void:
	call_deferred("run")

func check(condition: bool, message: String) -> void:
	if not condition:
		failures += 1
		push_error(message)

func run() -> void:
	Save.path = "user://room-regression-%d.cfg" % OS.get_process_id()
	game = load("res://main.tscn").instantiate()
	root.add_child(game)
	for frame in 18:
		await process_frame
	Save.persist = true
	Save.map = GameData.map_index(MAP)
	Save.weather[Save.map] = 0
	Save.mode = 2
	game.load_map(Save.map)
	check_ghosts()
	check_weather()
	await check_loading()
	await check_warmup()
	game.queue_free()
	for frame in 5:
		await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Save.path))
	print("ROOM PASS" if failures == 0 else "ROOM FAIL %d" % failures)
	quit(0 if failures == 0 else 1)

func check_ghosts() -> void:
	var key := GameData.rec_key(Save.map, GameData.LAP_KEY)
	for seconds in [151.0, 140.0, 145.0, 149.0]:
		Save.car = 0 if seconds in [151.0, 149.0] else 1
		game.car.set_car(Save.car, 0)
		game.start_race(false)
		var ghost = game.lap_ghost
		if seconds != 151.0:
			check(ghost.model != null, "换车或复位后应能回放旧轨迹")
		for i in 200:
			ghost.tick(game.car, i * 0.5, i * 4.0)
		if seconds == 140.0:
			game.reset_car()
		game._on_race_lap(seconds, 1)
		game._commit_records(true)
		game.goto_menu()
		Save.ghosts = {}
		Save.load_cfg()
		var trace: Dictionary = Save.ghosts[MAP]
		var original: bool = seconds in [151.0, 140.0]
		check(trace.car == GameData.cars[0 if original else 1].id, "幽灵车型应跟随完整轨迹")
		check(ghost.valid(trace.samples, 151.0 if original else 145.0), "保留最快完整轨迹")
		check(Save.best[key] == (151.0 if seconds == 151.0 else 140.0), "最快成绩单独保存")
		if seconds == 151.0:
			# 模拟只有采样数组的旧存档，下一局换车并用复位圈刷新成绩。
			Save.ghosts[MAP] = trace.samples
			Save.store()
			Save.load_cfg()

func open_room(map_id: String) -> void:
	var net: Net = game.net
	net.role = Net.Role.HOST
	net._host_init("test", map_id, "free", 0, false, false)
	check(net.host_change_rule(7, -1) == "", "开启动态天气")
	check(net.host_change_rule(4, 1) == "", "开启双倍重力")
	check(net.host_change_rule(5, -1) == "", "指定最后一个车型")
	check(net.host_start(), "启动房间")
	game._tick_net(0.016)

func check_lights(seconds: float, night: bool, enabled: bool) -> void:
	var net: Net = game.net
	net.go_time = Net.now() - seconds
	game._tick_net(0.016)
	check(game.world.wx.night == night, "天气档位错误 %s" % seconds)
	check(game.lights_on == enabled and game.car.head_l.visible == enabled, "车灯状态错误 %s" % seconds)
	check(bool(net.host_car.flags & Net.F_LIGHTS) == enabled, "上报灯光错误 %s" % seconds)

func check_weather() -> void:
	open_room(MAP)
	check(game.car.info.id == GameData.cars[-1].id and game.car.gravity_scale == 2.0, "加载中应用房间规则")
	game.net._set_phase("free")
	check_lights(0, false, false)
	check_lights(46, true, true)
	game._on_action("lights")
	check_lights(50, true, false)
	game._on_action("lights")
	check_lights(96, false, false)
	check_lights(181, true, true)
	game.net_leave()
	check(game.world.weather_i == 0 and not game.car.head_l.visible, "退房恢复天气和车灯")
	check(game.car.info.id == GameData.cars[Save.car].id and game.car.gravity_scale == 1.0, "退房恢复车型和重力")
	open_room(MAP)
	game.net.leave()
	game._tick_net(0.016)
	check(game.ui.screen == "lan" and not game.net_placed, "加载期间断线返回房间列表")
	check(game.car.info.id == GameData.cars[Save.car].id and game.car.gravity_scale == 1.0, "断线恢复车型和重力")

func check_loading() -> void:
	open_room("MissingMap")
	check(not game.net.active() and game.world.map_id == MAP, "未知地图应退出房间")
	open_room("AkaneWind")
	check(game.net_loading, "进入异步加载")
	game.net_leave()
	for frame in 3:
		await process_frame
	check(not game.net_loading and game.world.map_id == MAP and Save.map == GameData.map_index(MAP), "退房后旧加载任务应失效")

func check_warmup() -> void:
	var items: Items = game.items
	items.start(game.world.track)
	await process_frame
	items.stop()
	items.start(game.world.track)
	var beam: Node3D = items.x.fx._pools["beam"][0]
	await process_frame
	check(beam.get_meta("busy"), "上一局的预热提前释放了下一局的特效")
	await process_frame
	check(items.x.fx.idle() == "", "预热结束后回收特效")
	items.stop()
