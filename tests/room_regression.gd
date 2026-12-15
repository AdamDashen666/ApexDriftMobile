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
	# 无界面用例在同一帧连续触发按钮，不向虚拟音频驱动排队播放点击声。
	game.sfx.enabled = false
	Save.persist = true
	Save.map = GameData.map_index(MAP)
	Save.weather[Save.map] = 0
	Save.mode = 2
	game.load_map(Save.map)
	check_ghosts()
	check_ghost_tracks()
	check_tuning_laps()
	check_race_results()
	check_ghost_visuals()
	check_delayed_close()
	check_room_garage()
	check_weather()
	await check_loading()
	await check_warmup()
	check_boost()
	game.queue_free()
	for frame in 5:
		await process_frame
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Save.path))
	print("ROOM PASS" if failures == 0 else "ROOM FAIL %d" % failures)
	quit(0 if failures == 0 else 1)

func check_delayed_close() -> void:
	# 新请求已发出，旧房间的 CLOSED 仍在中转队列里。
	var n := Net.new()
	n.relay = RelayLink.new()
	n.via_relay = true
	n.role = Net.Role.CLIENT
	n.relay_code = "ABCD"
	n.slot = -1
	n._relay_event("closed", {"why": "kicked"}, 1.0)
	n._relay_event("joined", {"code": "ABCD"}, 1.1)
	n._relay_tick(1.8)
	check(n.joining() and n.end_reason.is_empty(), "旧房间的迟到通知不能移出重新加入的客机")
	n._relay_event("closed", {"why": "kicked"}, 2.0)
	n._relay_tick(2.6)
	check(not n.joining() and n.end_reason.contains("移出"), "当前房间的移出通知依然生效")
	n.take_end_reason()
	n.via_relay = true
	n.role = Net.Role.HOST
	n._relay_event("closed", {"why": "host_cheat"}, 3.0)
	check(n.is_host() and n.end_reason.is_empty(), "申请建房时忽略上局迟到的关房通知")
	n.relay_code = "BCDE"
	n._relay_event("closed", {"why": "host_cheat"}, 3.2)
	check(not n.is_host() and n.end_reason.contains("举报"), "房间建立后当前关房通知生效")
	n.free()

func check_ghosts() -> void:
	var key := GameData.rec_key(Save.map, GameData.LAP_KEY)
	var ghost = game.lap_ghost
	var series := PackedFloat32Array()
	for pair in [[0,0], [2,10], [5,10], [9,30], [40,100]]:
		series.append_array(PackedFloat32Array([pair[0], pair[1], 0,0,0, 0,0,0,1]))
	check(ghost.valid(series, 40.0) and ghost.time_at(series, 10.0) == 2.0 and ghost.time_at(series, 20.0) == 7.0,
		"重复距离首次到达和离开后的插值")
	check(ghost.time_at(series, 0.0) == 0.0 and ghost.time_at(series, 100.0) == 40.0
		and ghost.time_at(series, -1.0) < 0.0 and ghost.time_at(series, 101.0) < 0.0, "轨迹两端和越界")
	series[10] = -1.0
	check(not ghost.valid(series, 40.0), "距离倒退的轨迹应丢弃")
	for seconds in [151.0, 140.0, 145.0, 149.0]:
		Save.car = 0 if seconds in [151.0, 149.0] else 1
		game.car.set_car(Save.car, 0)
		game.start_race(false)
		game.score.race_check(game.world.track, game.car, false)
		check(not ghost.has_delta, "发车前不显示差值")
		if seconds != 151.0:
			check(ghost.model != null, "换车或复位后应能回放旧轨迹")
		else:
			check(ghost.reference.is_empty() and ghost.model == null, "无轨迹不生成幽灵车")
		for i in 200:
			ghost.tick(game.car, i * 0.5, i * 4.0)
		if seconds == 140.0:
			game.reset_car()
			ghost.tick(game.car, 100.0, 320.0)
			check(not ghost.has_delta and ghost.recording.is_empty(), "复位立刻撤下差值并放弃本圈录制")
			ghost.tick(game.car, 100.5, 320.0)
			check(not ghost.has_delta, "复位后停车等待时保持隐藏")
			ghost.tick(game.car, 101.0, 325.0)
			check(ghost.has_delta and ghost.recording.is_empty(), "复位后可重新对照，但本圈不能替换幽灵")
		game._on_race_lap(seconds, 1)
		check(not ghost.has_delta and ghost.cursor == 0, "跨圈撤下旧差值和播放游标")
		if seconds == 151.0:
			check(not ghost.reference.is_empty(), "第一圈完成即可追时")
			check(ghost.recording.size() == ghost.STRIDE and ghost.recording[0] == 0 and ghost.recording[1] == 0, "跨圈从零时刻重新录制")
			ghost.tick(game.car, 0.5, -1.0, false)
			check(not ghost.has_delta, "尚未过发车门")
			ghost.tick(game.car, 2.0, 20.0)
			check(ghost.has_delta and is_equal_approx(ghost.delta, -0.5), "前 250 米内即可显示领先")
			ghost.tick(game.car, 3.5, 24.0)
			check(ghost.has_delta and is_equal_approx(ghost.delta, 0.5), "同一区段差值实时更新")
			ghost.tick(game.car, 4.0, 20.0)
			check(not ghost.has_delta, "倒退时隐藏差值")
			ghost.tick(game.car, 5.0, 25.0, true, false)
			check(not ghost.has_delta, "错过检查点不显示差值")
			ghost.tick(game.car, 6.0, 30.0)
			check(ghost.has_delta and is_equal_approx(ghost.delta, 2.25), "回正后从实际位置重新插值")
			ghost.tick(game.car, 160.0, 350.0)
			check(ghost.has_delta and not ghost.model.visible, "幽灵冲线后仍能对比时间")
		game._commit_records(true)
		game.goto_menu()
		Save.ghosts = {}
		Save.tuning_laps = {}
		Save.load_cfg()
		var trace: Dictionary = Save.ghosts[MAP]
		var original: bool = seconds in [151.0, 140.0]
		check(trace.car == GameData.cars[0 if original else 1].id, "幽灵车型应跟随完整轨迹")
		check(ghost.valid(trace.samples, 151.0 if original else 145.0), "保留最快完整轨迹")
		check(Save.best[key] == (151.0 if seconds == 151.0 else 140.0), "最快成绩单独保存")
		var expected := 0.0 if seconds == 140.0 else float(seconds)
		check(Save.tuning_lap_for(MAP, GameData.cars[Save.car], 0) == expected, "仅按本车有效圈记录，复位圈排除，慢于跨车最快圈也可写入")
		if seconds == 151.0:
			# 模拟只有采样数组的旧存档，下一局换车并用复位圈刷新成绩。
			Save.ghosts[MAP] = trace.samples
			Save.store()
			Save.load_cfg()
	var saved: Dictionary = Save.ghosts[MAP].duplicate(true)
	Save.ghosts[MAP].samples[-ghost.STRIDE+1] += 50.0
	game.start_race(false)
	check(ghost.reference.is_empty() and ghost.model == null, "路线长度变化丢弃旧轨迹")
	ghost.recording.resize((ghost.MAX_SAMPLES - 1) * ghost.STRIDE)
	ghost.tick(game.car, 910.0, 300.0)
	check(ghost.recording.is_empty(), "采样超限放弃本圈")
	game._on_race_lap(920.0, 2)
	check(ghost.candidate.is_empty() and ghost.recording.size() == ghost.STRIDE, "超限后下一圈重新录制")
	ghost.tick(game.car, 30.0, 250.0)
	game._on_race_lap(160.0, 3)
	check(not ghost.candidate.is_empty() and ghost.model == null and ghost.recording.is_empty(), "末圈只更新成绩和轨迹")
	ghost.clear()
	game.goto_menu()
	Save.ghosts[MAP] = saved
	Save.ghosts[MAP].spline_m += 25.0
	game.start_race(false)
	check(ghost.reference.is_empty(), "门间距相同但赛道长度变化也丢弃旧轨迹")
	game.goto_menu()
	Save.ghosts[MAP].spline_m -= 25.0

func check_ghost_tracks() -> void:
	var ghost = game.lap_ghost
	for info in GameData.MAPS:
		var id := String(info.get("id", ""))
		var layout := Checkpoints.for_map(id, null)
		if layout == null or layout.k < 2:
			continue
		var track := Track.new()
		track.setup(GameData._json("res://assets/maps/%s/map.json" % id))
		var cp := Checkpoints.for_map(id, track)
		track.cp = cp
		var race := RaceGates.new()
		race.begin(cp, track.point(cp.gs[0] - 10.0, 0.0), 0)
		var previous := 0.0
		var old_m := 0.0
		var old := PackedFloat32Array()
		var forward := true
		for offset in range(-8, int(track.length), 4):
			var s := fposmod(cp.gs[0] + offset, track.length)
			var p := track.point(s, 0.0)
			race.step(p, 0, true)
			if offset > 0:
				var meters: float = ghost.lap_meters(cp, s, race.last == 0)
				forward = forward and meters > previous
				previous = meters
			old_m = maxf(old_m, race.progress(1))
			old.append_array(PackedFloat32Array([(offset + 8) * 0.05, old_m, p.x,p.y,p.z, 0,0,0,1]))
		check(forward, id + " 全程正向过弯时追时里程递增")
		var duration := (track.length + 8.0) * 0.05
		old.append_array(PackedFloat32Array([duration, cp.route_m, 0,0,0, 0,0,0,1]))
		var updated: PackedFloat32Array = ghost._reindex_legacy(track, old)
		var mid := cp.s_to_prog(cp.gs[0] + track.length * 0.5, 1)
		check(ghost.valid(updated, duration) and absf(ghost.time_at(updated, mid) - (duration + 0.4) * 0.5) < 0.25,
			id + " 旧档按世界坐标恢复弯道里程")

func check_tuning_laps() -> void:
	var factory: Dictionary = GameData.cars[0]
	var ghost = game.lap_ghost
	Save.car = 0
	game.car.set_car(0, 0)
	var drafts := Save.tuning_set_for(factory)
	drafts[1].points = [-4,4,0,0,0,0]
	check(Save.save_tuning_set(factory, drafts, 1), "启用方案 B")
	game.car.set_car(0, 0)
	game.start_race(false)
	game.score.race_check(game.world.track, game.car, false)
	ghost.tick(game.car, 0.0, 0.0)
	ghost.tick(game.car, 1.0, 2.0)
	game.car.manual = not Save.manual
	ghost.tick(game.car, 20.0, 250.0)
	game.car.manual = Save.manual
	game._on_race_lap(150.0, 1)
	check(ghost.pending_laps.is_empty(), "临时改变驾驶设置的圈不计入方案")
	for lap in [2, 3]:
		ghost.tick(game.car, 1.0, 2.0)
		ghost.tick(game.car, 20.0, 250.0)
		game._on_race_lap(160.0 if lap == 2 else 155.0, lap)
	var key := Save.tuning_lap_key(MAP, factory.id, 1)
	check(ghost.pending_laps.get(key, {}).get("seconds") == 155.0, "同局连续刷新方案成绩，即使首圈幽灵更快")
	game.auto_session = true
	game._commit_records(false)
	game.auto_session = false
	check(Save.tuning_lap_for(MAP, factory, 1) == 0.0, "自动驾驶不记录实测")
	game.net_placed = true
	game._commit_records(false)
	game.net_placed = false
	check(Save.tuning_lap_for(MAP, factory, 1) == 0.0, "联机退房不记录实测")
	var cfg_path := Save.path
	Save.path = "user://missing-dir/lap.cfg"
	game._commit_records(false)
	Save.path = cfg_path
	check(Save.tuning_lap_for(MAP, factory, 1) == 0.0 and game.ui.toast.contains("保存失败"), "成绩写盘失败回退和提示")
	game._commit_records(false)
	game.goto_menu()
	Save.tuning_laps.clear()
	Save.load_cfg()
	check(Save.tuning_lap_for(MAP, factory, 1) == 155.0 and Save.tuning_lap_for(MAP, factory, 0) == 149.0, "重试保存后保留两套成绩")
	check(Save.tuning_lap_for(MAP, GameData.cars[1], 1) == 0 and Save.tuning_lap_for("FujiSakura", factory, 1) == 0, "车型与赛道隔离")
	Save.manual = not Save.manual
	check(Save.tuning_lap_for(MAP, factory, 1) == 0, "变速箱隔离")
	Save.manual = not Save.manual
	Save.assist += 1
	check(Save.tuning_lap_for(MAP, factory, 1) == 0, "辅助档位隔离")
	Save.assist -= 1
	drafts[1].kit = 341
	check(Save.save_tuning_set(factory, drafts, 1) and Save.tuning_lap_for(MAP, factory, 1) == 155.0, "外观改变保留实测")
	drafts[1].points = [-5,5,0,0,0,0]
	check(Save.save_tuning_set(factory, drafts, 1) and Save.tuning_lap_for(MAP, factory, 1) == 0.0, "改配点后旧成绩不适用")
	drafts[1].points = [-4,4,0,0,0,0]
	check(Save.save_tuning_set(factory, drafts, 1) and Save.tuning_lap_for(MAP, factory, 1) == 155.0, "恢复配点可查看原成绩")
	var saved: Dictionary = Save.tuning_laps[key]
	for invalid in [NAN, 0.0, -1, 2, INF, 99999.0, "125.0", []]:
		Save.tuning_laps[key] = {"points": saved.points, "seconds": invalid}
		check(Save.tuning_lap_for(MAP, factory, 1) == 0.0, "忽略损坏圈速 %s" % [invalid])
	Save.tuning_laps[key] = saved

func check_race_results() -> void:
	var ghost = game.lap_ghost
	var factory: Dictionary = GameData.cars[0]
	var key := GameData.rec_key(Save.map, GameData.LAP_KEY)
	var previous_best: Dictionary = Save.best.duplicate()
	var previous_meta: Dictionary = Save.best_meta.duplicate()
	var previous_ghost: Dictionary = Save.ghosts[MAP]
	var previous_tune := Save.tuning_lap_for(MAP, factory, 1)
	game.start_race(false)
	game.score.race_check(game.world.track, game.car, false)
	for i in 3:
		ghost.tick(game.car, 1.0, 2.0)
		ghost.tick(game.car, 20.0, 250.0)
		if i == 1:
			game.reset_car()
		game.replay.record(game.car, 0.1, 0)
		game._on_race_lap([139.018, 130.5, 136.751][i], i + 1)
	var path := Save.path
	Save.path = "user://missing-dir/result.cfg"
	game.ui.toast = ""
	game._finish()
	Save.path = path
	var result: Dictionary = game.ui.result
	var laps: Array = result.get("splits", [])
	check(result.flags == game.REC_SAVE_FAILED and not result.record and result.lap == 130.5 and game.ui.toast.is_empty(),
		"写盘失败仍显示单局成绩，撤下新纪录，避免重复提示遮挡按钮")
	check(Save.best == previous_best and Save.best_meta == previous_meta and Save.ghosts[MAP] == previous_ghost
		and Save.tuning_lap_for(MAP, factory, 1) == previous_tune, "写盘失败时回退全部纪录和轨迹")
	check(ghost.splits.is_empty() and laps.size() == 3 and laps[0].slot == 1 and laps[0].gap_cs == 226
		and laps[1].trace == ghost.Trace.RESET and laps[1].gap_cs == -1 and laps[2].gap_cs == 0, "逐圈实测、显示精度、冲线同帧复位")
	game._on_action("replay")
	check(game.ui.screen == "replay", "从结算进入精彩回放")
	game._on_action("replay_exit")
	check(game.ui.screen == "result" and game.ui.result.splits == laps, "回放返回保留分圈和保存状态")
	game._on_action("restart")
	check(game.ui.result.is_empty() and ghost.splits.is_empty(), "再来一次清空分圈")
	game.score.race_check(game.world.track, game.car, false)
	game._on_race_lap(180.0, 1)
	game.car.manual = not Save.manual
	ghost.tick(game.car, 10.0, 180.0)
	game.car.manual = Save.manual
	game._on_race_lap(170.0, 2)
	game.reset_car()
	ghost.tick(game.car, 10.0, 150.0)
	game.car.manual = not Save.manual
	game._on_race_lap(175.0, 3)
	game.car.manual = Save.manual
	game._finish()
	laps = game.ui.result.splits
	check(laps.size() == 3 and laps[0].trace == ghost.Trace.INCOMPLETE and laps[1].changed and laps[2].changed
		and laps[2].trace == ghost.Trace.RESET and laps.all(func(lap): return lap.gap_cs == -1), "三圈均无效、设置切回、组合原因")
	game._on_action("menu")
	check(game.ui.result.is_empty() and Save.best[key] == previous_best[key], "返回菜单清空分圈，失败的成绩不会在后续写盘")
	Save.load_cfg()
	check(Save.best[key] == previous_best[key] and Save.ghosts[MAP].samples[-ghost.STRIDE] == previous_ghost.samples[-ghost.STRIDE],
		"后续存档仍可读取原始纪录")

func check_fade(root_node: Node3D, materials: Dictionary, expected: float, window_opacity := 1.0) -> void:
	var meshes := root_node.find_children("*", "MeshInstance3D", true, false)
	check(meshes.size() >= 6, "车身、轮胎和尾翼均存在")
	for part in meshes:
		check(is_equal_approx(part.transparency, expected), "车身、轮胎和尾翼透明度一致")
	if not Gfx.fplus():
		var glass := {"Glass": 0.43, "Lens": 0.16, "RearLens": 0.38} if materials.has("Lens") else {"Glass": window_opacity}
		for key in materials:
			var item: StandardMaterial3D = materials[key]
			var opacity: float = glass.get(key, 1.0) * (1.0 - expected)
			var mode := BaseMaterial3D.TRANSPARENCY_ALPHA if opacity < 1.0 else BaseMaterial3D.TRANSPARENCY_DISABLED
			check(item.transparency == mode and is_equal_approx(item.albedo_color.a, opacity), "移动材质透明度 " + str(key))

func check_wing(body: MeshInstance3D, car_id: String, code: int) -> void:
	var stock := body.get_node_or_null("GTWing") as MeshInstance3D
	var upgraded := (code & 12) != 0
	check((stock != null) == (car_id in ["HeroCar", "M4Void"]), car_id + " 原厂尾翼部件")
	if stock != null:
		check(stock.visible != upgraded and stock.mesh != null, "原厂尾翼与改装翼互斥")
		for surface in stock.mesh.get_surface_count():
			check(stock.get_surface_override_material(surface) != null, "原厂尾翼材质")
	var aero := body.get_node_or_null("Aero") as MeshInstance3D
	check((aero != null) == upgraded, car_id + " 改装尾翼跟随当前套件")
	if aero != null:
		check(aero.visible and aero.mesh.get_surface_count() == 2, "改装翼面和支架使用分离的漆面与碳纤维")
		check(aero.get_surface_override_material(0) != null and aero.get_surface_override_material(1) != null, "尾翼各材质随当前车辆")

func check_ghost_visuals() -> void:
	var car: Car = game.car
	var puppet := Puppet.new()
	game.add_child(puppet)
	var ghost = game.lap_ghost
	var replay = game.replay
	var previous: Dictionary = Save.ghosts.duplicate()
	var info: Dictionary = GameData.cars[0]
	var trace: Dictionary = previous[MAP].duplicate(true)
	for value in [null, "legacy", -1, 1024, 341]:
		trace.kit = value
		Save.ghosts[MAP] = trace
		ghost.begin(game)
		var code := 341 if value is int and value == 341 else 0
		check(is_instance_valid(ghost.model) and ghost._model_kit == code, "旧档或无效套件按原厂显示")
		ghost.clear()
	var data := PackedFloat32Array([0,0,0,0,0,0,0,0,1, 100,1000,100,0,0,0,0,0,1])
	for index in GameData.cars.size():
		info = GameData.cars[index]
		puppet.set_car(info.id, 2, 341)
		check_wing(puppet.body_mesh, info.id, 341)
		if info.id == "M4Void":
			check(info.exhaust.size() == 4 and puppet.mats.has("RearLens"), "四排气与透光灯罩")
			for w in 4:
				var part: String = ["CaliperF_L", "CaliperF_R", "CaliperR_L", "CaliperR_R"][w]
				var caliper := puppet.pivots[w].get_node_or_null(part) as MeshInstance3D
				check(caliper != null and caliper.mesh != null and caliper.get_surface_override_material(0) == puppet.mats.Caliper, "卡钳固定到各自的转向枢轴")
		var short_width: float = puppet.body_mesh.get_node("Aero").get_aabb().size.z
		puppet.it_alpha = 0.65
		puppet.cx_look(1.0, false, 0.5)
		puppet.cx_paint(Color.RED)
		puppet.cx_paint_reset()
		check_fade(puppet.vis, puppet.mats, 0.65)
		puppet.set_car(info.id, 1, 682)
		check_wing(puppet.body_mesh, info.id, 682)
		var track_width: float = puppet.body_mesh.get_node("Aero").get_aabb().size.z
		check_fade(puppet.vis, puppet.mats, 0.65)
		puppet.it_alpha = 0.0
		check_fade(puppet.vis, puppet.mats, 0.5)
		puppet.cx_look(1.0, false, 0.0)
		check_fade(puppet.vis, puppet.mats, 0.0)
		check(puppet.mats.Paint.albedo_color.is_equal_approx(GameData.PAINTS[1][1].linear_to_srgb()), "道具结束后还原漆色")
		puppet.cx_look(1.0, true, 0.0)
		puppet.set_car(info.id, 1, 12)
		check(not puppet.body_mesh.is_visible_in_tree(), "隐身期间换装")
		puppet.cx_look(1.0, false, 0.0)
		check_wing(puppet.body_mesh, info.id, 12)
		var wide_width: float = puppet.body_mesh.get_node("Aero").get_aabb().size.z
		check(1.0 < short_width and short_width < track_width and track_width < wide_width and wide_width < 2.3, info.id + " 三种翼宽和单位")
		puppet.set_car(info.id, 1, 0)
		check_wing(puppet.body_mesh, info.id, 0)
		ghost._set_reference(game, info, data, 682)
		ghost._rewind()
		ghost.teleports = car.teleports
		ghost.tick(car, 30.0, 300.0)
		var parts: Dictionary = ghost._parts
		check_wing(parts.body, info.id, 682)
		check(is_instance_valid(ghost.model) and parts.body.has_node("Aero") and is_equal_approx(parts.body.position.y, 0.03)
			and parts.wheels.size() == 4 and absf(parts.wheels[0].rotation.z) > 0.0001, "计时幽灵回放尾翼、车高和车轮滚动")
		ghost._set_reference(game, info, data, 0)
		check_wing(ghost._parts.body, info.id, 0)
		for part in ghost.model.find_children("*", "MeshInstance3D", true, false):
			check(part.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "计时幽灵尾翼不投影")
		check(not ghost._parts.body.has_node("Aero") and ghost._parts.body.position.y == 0, "同车型新纪录使用新外观")
		ghost.clear()
	puppet.queue_free()
	Save.ghosts = previous
	car.set_car(0, 2)
	var initial_details: bool = car._details_on
	car.set_details(true)
	check(car.body_mesh.has_node("Cabin") and car.body_mesh.has_node("LampGlow"), "精致档本车座舱和灯光")
	car.apply_kit(341)
	car.it_alpha(0.65)
	car.apply_kit(0)
	check_wing(car.body_mesh, car.info.id, 0)
	var stock := car.body_mesh.get_node_or_null("GTWing") as MeshInstance3D
	check(stock != null and is_equal_approx(stock.transparency, 0.65), "透明期间还原原厂翼")
	car.apply_kit(682)
	check_wing(car.body_mesh, car.info.id, 682)
	car.cx_paint(Color.GREEN)
	check_fade(car.vis, car.mats, 0.65, 0.33)
	check(not car._lamp_glow.visible, "隐身期间关闭局部光晕")
	car.set_details(false)
	check(not car._cabin.visible and not car._lamp_glow.visible, "降载时收起座舱和局部光晕")
	check_fade(car.vis, car.mats, 0.65)
	car.set_details(true)
	check_fade(car.vis, car.mats, 0.65, 0.33)
	car.cx_paint_reset()
	car.it_alpha(0.0)
	car.set_paint(0)
	check(is_equal_approx(car.mats.Glass.albedo_color.a, 0.33), "换漆保留座舱玻璃")
	car.set_paint(2)
	check_fade(car.vis, car.mats, 0.0, 0.33)
	car.set_details(initial_details)
	game.start_race(false)
	var origin := car._cur
	for frame in 430:
		car._prev = origin.translated_local(Vector3(frame, 0, 0))
		car._cur = car._prev
		car.steer_vis = 0.25
		replay.record(car, 0.05, 0)
	check(replay.head != 0 and replay.count > 390 and absf(replay.travel[replay.index(replay.count - 1)] - 429.0) < 0.01,
		"回放环形缓存满后滚动距离连续")
	car.teleports += 1
	car._prev = origin.translated_local(Vector3(431, 0, 0))
	car._cur = car._prev
	replay.record(car, 0.05, 0)
	var last: int = replay.index(replay.count - 1)
	var before: int = replay.index(replay.count - 2)
	check(replay.travel[last] == replay.travel[before], "回放短距离复位不累加虚假里程")
	replay.open(game)
	check_wing(replay.parts.body, car.info.id, car.kit)
	replay.time = replay.times[last] - 0.02
	replay.advance(0.0)
	check(replay.model.global_position.is_equal_approx(replay.frames[before].origin)
		and is_equal_approx(replay.parts.pivots[0].rotation.y, -0.25) and replay.parts.pivots[2].rotation.y == 0.0,
		"复位前不插值到新位置、前轮随方向盘转动")
	replay.close(game)
	check(replay.parts.is_empty(), "退出回放释放部件引用")
	car._prev = origin
	car._cur = origin
	car.steer_vis = 0.0
	car.set_car(0, 0)
	game.goto_menu()

func open_room(map_id: String) -> void:
	var net: Net = game.net
	net.role = Net.Role.HOST
	net._host_init("test", map_id, "free", 0, false, false)
	check(net.host_change_rule(7, -1) == "", "开启动态天气")
	check(net.host_change_rule(4, 1) == "", "开启双倍重力")
	check(net.host_change_rule(5, -1) == "", "指定最后一个车型")
	check(net.host_start(), "启动房间")
	game._tick_net(0.016)

func check_room_garage() -> void:
	var net: Net = game.net
	var own: Dictionary = GameData.cars[0]
	var assigned: Dictionary = GameData.cars[-1]
	var fixed := GameData.cars.size() - 1
	Save.car = 0
	Save.paints[0] = 3
	Save.paints[-1] = 5
	var drafts := Save.tuning_set_for(own)
	drafts[1] = {"points": [-4,4,0,0,0,0], "kit": 341}
	check(Save.save_tuning_set(own, drafts, 1), "保存个人车 B")
	drafts = Save.tuning_set_for(assigned)
	drafts[2] = {"points": [-5,0,5,0,0,0], "kit": 682}
	check(Save.save_tuning_set(assigned, drafts, 2), "保存指定车 C")
	game.car.set_car(0, 3)
	open_room(MAP)
	net._host_sync_self()
	var me := net._player(0)
	check(game.car.info.id == assigned.id and game.car.paint_i == 5 and game.car.kit == 682, "指定车型加载自己的漆色和 C 套件")
	check(is_equal_approx(game.car.performance.grip, assigned.grip * 1.05), "指定车型使用 C 性能")
	check(me.car == assigned.id and me.paint == 5 and me.kit == 682, "房间资料同步实际参赛车辆")
	check(Save.car == 0 and Save.tuning_slot(own.id) == 1 and Save.paints[0] == 3, "临时车型保留个人车库选择")
	net.set_loaded(MAP)
	net.room.players.append({"slot": 1, "loaded": MAP, "spectator": true})
	check(net._chaos_racers() == [0] and not net._in_race(1), "观战者不进入道具雨和随机效果名单")
	net.host_return_lobby()
	check(net.local.loaded == "" and net._player(1).loaded == "" and not net._player(1).get("spectator", false), "回大厅清空双方加载标记和观战身份")
	net.room.players.pop_back()
	game._tick_net(0.016)
	net._host_sync_self()
	check(me.car == own.id and me.paint == 3 and me.kit == 341, "大厅恢复个人资料")
	check(game.car.info.id == assigned.id and game.car.paint_i == 5 and game.car.kit == 682, "指定车大厅显示指定车 C 和车漆")
	game._on_action("car:1")
	game._on_action("lan_tune:0:0")
	check(Save.tuning_slot(own.id) == 1 and Save.tuning_slot(assigned.id) == 2, "按下后更换车型，丢弃旧车的点击")
	game._on_action("lan_tune:%d:0" % fixed)
	check(Save.car == 0 and game.car.kit == 0 and net.local.kit == 341 and Save.tuning_slot(assigned.id) == 0, "指定车型只切换该车的方案")
	game._on_action("lan_tune:%d:2" % fixed)
	check(net.host_change_rule(5, 1) == "" and net.host_change_rule(5, 1) == "", "切换随机车型")
	game._tick_net(0.016)
	game._on_action("lan_tune:%d:0" % fixed)
	game._on_action("car:1")
	check(game.lobby_car() == -1 and Save.car == 0 and Save.tuning_slot(own.id) == 1 and Save.tuning_slot(assigned.id) == 2, "随机分车忽略切换快捷键")
	check(game.car.info.id == own.id and game.car.paint_i == 3 and game.car.kit == 341
		and is_equal_approx(game.car.performance.accel, own.accel * 1.04), "取消指定车型恢复个人 B 和车漆")
	check(net.host_change_rule(5, -1) == "", "解除车型限制")
	var cfg_path := Save.path
	Save.path = "user://missing-dir/invalid.cfg"
	game._on_action("lan_tune:0:0")
	check(game.ui.lan_modal == "msg" and game.car.kit == 341 and Save.tuning_slot(own.id) == 1, "写入失败提示并保留原方案")
	Save.path = cfg_path
	game._on_action("lan_tune:0:0")
	check(Save.tuning_slot(own.id) == 1, "存储失败弹窗打开时禁止切换")
	game._on_action("lan_msg_ok")
	game._on_action("lan_tune:0:0")
	check(game.car.kit == 0 and net.local.kit == 0 and is_equal_approx(game.car.performance.accel, own.accel), "自选车方案立即应用并同步")
	game._on_action("lan_tune:0:1")
	check(game.car.kit == 341 and net.local.kit == 341, "切回 B")
	check(net.host_change_rule(5, -1) == "", "重新指定固定车型")
	game._tick_net(0.016)
	check(game.car.info.id == assigned.id and game.car.kit == 682, "切回固定车型展示已保存的 C")
	check(net.host_change_rule(5, 1) == "" and net.host_start(), "解除固定的同一帧开赛")
	game._tick_net(0.016)
	game._on_action("lan_tune:0:0")
	check(game.car.info.id == own.id and game.car.kit == 341, "下一局自由选车使用原车")
	game.car.set_paint(1)
	game.car.apply_kit(0)
	game.net_leave()
	check(game.car.paint_i == 3 and game.car.kit == 341, "同车型退房也还原改装和漆色")
	net.role = Net.Role.HOST
	net._host_init("test", MAP, "free", 0, false, false)
	check(net.host_change_rule(5, -1) == "", "新大厅指定车型")
	game._tick_net(0.016)
	check(game.car.info.id == assigned.id and net.local.car == own.id, "重进大厅的展示车和个人资料独立")
	net.leave()
	game._tick_net(0.016)
	check(game.car.info.id == own.id and game.car.kit == 341 and game.lobby_car() == -1, "开赛前断线也恢复个人车型")
	Save.load_cfg()
	check(Save.car == 0 and Save.kit_for(own.id) == 341 and Save.kit_for(assigned.id) == 682, "重读存档车辆及两车方案独立")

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

func check_boost() -> void:
	var items: Items = game.items
	var car := items.car
	var fx := items.fx
	var local: MultiMeshInstance3D = fx._sets[items.my_slot()].boost
	car.use_tow(4.0, 1.1)
	var tow_bits := car.item_fx_bits()
	check(tow_bits == (8 | Car.FX_TOW), "牵引帧包含兼容加速位与独立牵引位")
	fx.cars_tick(0.016)
	check(not local.is_visible_in_tree(), "牵引丢失目标时误画超级氮气")
	car.clear_items()
	car.use_nitro()
	car.use_mega(4.0, 14.0, 1.25)
	fx.cars_tick(0.016)
	check(local.is_visible_in_tree() and local.material_override == fx._m_mega, "同时加速时使用超级氮气喷焰")
	car.clear_items()
	var peer := Puppet.new()
	game.add_child(peer)
	peer.global_position = car.visual_xf().origin + Vector3(8, 0, 3)
	items.test_pups[1] = peer
	var remote: MultiMeshInstance3D = fx._sets[1].boost
	peer.fx = 1
	for info in GameData.cars:
		peer.set_car(info.id, 2, 160)
		fx.cars_tick(0.016)
		check(remote.is_visible_in_tree() and remote.material_override == fx._flame_colors[2], "远端氮气配色 " + info.id)
		check(remote.global_transform.is_equal_approx(peer.body_mesh.global_transform), "喷口随车高 " + info.id)
		check(remote.multimesh.instance_count == maxi(1, info.exhaust.size()), "排气数量 " + info.id)
	peer.fx = tow_bits | Car.FX_COLLISION
	fx.cars_tick(0.016)
	check(not remote.is_visible_in_tree() and not fx._sets[1].beam.visible, "中途加入仅收到牵引车帧时不喷焰")
	peer.fx = 8  # 旧版车帧靠道具事件区分
	items.on_event({"kind": "use", "item": "tow", "slot": 1, "to": []})
	fx.cars_tick(0.016)
	check(not remote.is_visible_in_tree() and not fx._sets[1].beam.visible, "远端无目标时收起光束和喷焰")
	items.net.item_in.append({"kind": "give", "item": "nitro", "to": items.net.slot})
	items.net.item_in.append({"kind": "use", "item": "tow", "slot": 1, "to": [items.my_slot()]})
	items.consume_net(true)
	check(items.net.item_in.is_empty() and items.held.is_empty(), "观战只消费画面信息，不能获得道具")
	items.stop(true)
	fx.cars_tick(0.016)
	check(not remote.is_visible_in_tree() and fx._sets[1].beam.visible, "冲线转观战保留远端牵引光束")
	items.net.item_in.append({"kind": "use", "item": "mega_nitro", "slot": 1})
	items.consume_net(true)
	fx.cars_tick(0.016)
	check(remote.is_visible_in_tree() and remote.material_override == fx._m_mega and not fx._sets[1].beam.visible, "切超级氮气后收起旧光束")
	items.on_event({"kind": "use", "item": "tow", "slot": 1, "to": [items.my_slot()], "after_mega": true})
	fx.cars_tick(0.016)
	check(remote.is_visible_in_tree() and remote.material_override == fx._m_mega and not fx._sets[1].beam.visible, "超级氮气中接牵引保持超级喷焰")
	peer.fx = tow_bits
	fx.cars_tick(0.016)
	check(not remote.is_visible_in_tree() and fx._sets[1].beam.visible, "超级氮气结束恢复未到期的牵引")
	peer.fx = 8
	fx.cars_tick(0.016)
	check(remote.is_visible_in_tree() and not fx._sets[1].beam.visible, "再次超级加速以车帧为准")
	peer.body_mesh.hide()
	fx.cars_tick(0.016)
	check(not remote.is_visible_in_tree(), "车身隐藏时收起喷焰")
	peer.body_mesh.show()
	peer.fx = 1
	fx.cars_tick(0.016)
	check(remote.is_visible_in_tree() and remote.material_override == fx._flame_colors[2], "超级氮气到期后恢复普通氮气配色")
	peer.fx = 0
	fx.cars_tick(0.016)
	check(not remote.is_visible_in_tree() and not local.is_visible_in_tree(), "加速结束收回全部喷焰")
	items.test_pups.clear()
	peer.queue_free()
	items.stop()
