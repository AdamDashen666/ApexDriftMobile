class_name GuardTest
extends RefCounted
# --guardtest=ref_speed|ref_tp|ref_lap|dilation|shadow|record（规格13 §3.6，无窗口；CI 用 --fixed-fps 120 跑，每个用例一个进程）
#   ref_speed：测试专用的额外推力让车超过极速 × 1.3 → 本机裁判判本次成绩无效“车速异常”，结算不写纪录、写上原因
#   ref_tp：不走 teleport 直接挪车（像改内存）每 0.3 秒 50 米 → “瞬移”
#   ref_lap：伪造一个过短的圈（摆过半圈、停 16 秒、摆过起终点线）→ “圈速不可能”
#   dilation：Engine.time_scale = 0.8 → tamper memory，这一局“游戏速度被修改”；另用假数据测“物理步数对真实时间”的比值检查
#   shadow：绕过影子直接改漂移总分的原值 → tamper memory，这一局“数值被修改”
#   record：存一个不可能的纪录再读档 → 只清掉这一项、主菜单提示一次；纪录带车型 / build / 写入时间并签进去
# 每个用例开头先正常开一会儿：裁判分 < 1、没有误报。最后一行 GUARDTEST <用例> PASS|FAIL fails=N

static var fails := 0
static var m: Node

static func _ck(ok: bool, msg: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + msg)
	if not ok:
		fails += 1

static func _frames(n: int) -> void:
	for i in n:
		await m.get_tree().physics_frame

# 按住油门 sec 秒（物理时间）
static func _hold(sec: float, thr: float) -> void:
	var car: Car = m.car
	for i in int(sec * 120.0):
		car.in_throttle = thr
		car.in_brake = 0.0
		car.in_steer = 0.0
		car.in_hand = false
		await m.get_tree().physics_frame

# 开一局单机（菜单“开始”同一条路：start_race），等倒计时完
static func _start(map_i: int, mode := 0) -> bool:
	m.load_map(map_i)
	m.goto_menu()
	Save.mode = mode
	await _frames(5)
	m.start_race(false)
	var n := 0
	while not m.playing() and n < 120 * 6:
		await m.get_tree().physics_frame
		n += 1
	var ref: Referee = m.referee
	_ck(Referee.session_void == "" and ref.score() < 0.01, "开一局（%s）：倒计时完开始，裁判分 %.1f" % [GameData.MAPS[map_i]["id"], ref.score()])
	return true

# 游乐场上空的平直测试路面（同 --cartest），不碰地图里的任何东西
static func _to_strip(v: float) -> void:
	var car: Car = m.car
	CarTest.strip(m)
	car.bounds = Rect2()
	car.teleport(CarTest.START, 0.0, Vector3(v, 0, 0))

static func run(main: Node, case: String) -> void:
	m = main
	fails = 0
	m.external = true
	Save.sound = false
	(m.sfx as Sfx).enabled = false
	(m.referee as Referee).log_on = true
	await _frames(3)
	match case:
		"ref_speed":
			await _ref_speed()
		"ref_tp":
			await _ref_tp()
		"ref_lap":
			await _ref_lap()
		"dilation":
			await _dilation()
		"shadow":
			await _shadow()
		"record":
			await _record()
		_:
			_ck(false, "不认识的用例：%s" % case)
	print("GUARDTEST %s %s fails=%d（本次运行裁判分最高 %.1f）" % [case, "PASS" if fails == 0 else "FAIL", fails, Referee.peak_all])

# 结算（三分钟挑战到时间）：不写纪录、结算界面写上原因、HUD 上方提示过
static func _check_finish(want: String) -> void:
	var ui: Ui = m.ui
	var ref: Referee = m.referee
	var note := ref.note()
	Save.mode = 1
	m._finish()
	_ck(not bool(ui.result.get("record", true)) and String(ui.result.get("void", "")) == want and ui.screen == "result",
		"结算：不写纪录（record=%s），结算界面写“本次成绩不计入纪录：%s”" % [str(ui.result.get("record")), String(ui.result.get("void", ""))])
	_ck(note == "本次成绩不计入纪录：" + want, "HUD 上方提示：%s" % note)

static func _ref_speed() -> void:
	await _start(GameData.map_index("TrainingPark"))
	var car: Car = m.car
	var ref: Referee = m.referee
	_to_strip(25.0)
	await _hold(3.0, 1.0)
	_ck(ref.score() < 1.0 and Referee.session_void == "", "正常开 3 秒（%.0f km/h）：裁判分 %.1f，成绩有效" % [car.kmh, ref.score()])
	# 测试专用的额外推力：每个物理帧沿车头加 40 m/s² 的速度，直到超过极速 × 1.32（裁判的上限是极速 × 1.12 + 8 m/s）
	var top := Referee.top_ms(car)
	var vmax := 0.0
	var t := 0.0
	while t < 8.0 and (Referee.session_void == "" or vmax < top * 1.31):
		car.in_throttle = 1.0
		car.in_brake = 0.0
		car.in_steer = 0.0
		if car.linear_velocity.length() < top * 1.32:
			var f := car.global_transform.basis.x
			car.linear_velocity += Vector3(f.x, 0.0, f.z).normalized() * 40.0 / 120.0
		await m.get_tree().physics_frame
		t += 1.0 / 120.0
		vmax = maxf(vmax, car.speed)
	_ck(Referee.session_void == "车速异常" and vmax > top * 1.3, "额外推力到 %.0f m/s（极速 %.0f × 1.3 = %.0f）：本次成绩无效“%s”（%.2f 秒，裁判分 %.1f）"
		% [vmax, top, top * 1.3, Referee.session_void, t, ref.score()])
	await _check_finish("车速异常")

static func _ref_tp() -> void:
	await _start(GameData.map_index("TrainingPark"))
	var car: Car = m.car
	var ref: Referee = m.referee
	_to_strip(20.0)
	# 摆车（teleport）后 2 秒内不查瞬移：等过了再开始
	await _hold(3.0, 0.3)
	_ck(ref.score() < 1.0 and Referee.session_void == "", "摆到测试路面上开 3 秒：裁判分 %.1f（摆车本身不算瞬移）" % ref.score())
	# 不走 teleport（像改内存一样）直接把车往前挪 50 米，每 0.3 秒一次
	var n := 0
	while n < 8 and Referee.session_void == "":
		car.global_position += Vector3(50.0, 0.0, 0.0)
		n += 1
		await _hold(0.3, 0.3)
	_ck(Referee.session_void == "瞬移" and n <= 5, "直接挪车 50 米 %d 次：本次成绩无效“%s”（裁判分 %.1f）" % [n, Referee.session_void, ref.score()])
	await _check_finish("瞬移")

static func _ref_lap() -> void:
	# 规格14 §1.12：竞速模式里按顺序过检查点计的圈（Score.race_lap），比 L_min ÷ (极速 m/s × 1.12 + 8) 快 = 圈速不可能。
	# 这一圈至少 15 秒才算（Score 的保护），所以挑圈速下限最长的竞速图（L_min 最长）；下限不到 15.4 秒伪造不出来时直接发 race_lap 测接线
	var top := float(GameData.cars[Save.car]["top"])
	var mi := -1
	var lim := 0.0
	for i in GameData.MAPS.size():
		var cp0 := Checkpoints.for_map(String(GameData.MAPS[i]["id"]), null)
		if cp0 == null or cp0.k < 2:
			continue
		var l0 := Referee.lap_min(cp0.min_m, top)
		if l0 > lim:
			lim = l0
			mi = i
	_ck(mi >= 0, "有带检查点的竞速图（圈速下限最长 %.1f 秒）" % lim)
	if mi < 0:
		return
	await _start(mi)
	var car: Car = m.car
	var w: World = m.world
	var tr := w.track
	var sc: Score = m.score
	sc.laps_total = 3
	await _frames(3)
	var rg := sc.race
	_ck(rg.on and not rg.started, "竞速模式：检查点开着、还没出发（%s，%d 个门，L_min %.0f 米）" % [String(GameData.MAPS[mi]["id"]), rg.cp.k if rg.cp != null else 0, rg.cp.min_m if rg.cp != null else 0.0])
	if lim > 15.4:
		# 开过门 0（出发）→ 碰到其余的门 → 停在门 0 后面等这一圈到 lim − 0.6 秒 → 开过门 0：一圈比下限快
		var t_lap := minf(lim - 0.6, 15.0 + (lim - 15.0) * 0.5)
		await _cross(tr, rg, 0)
		for g in range(1, rg.cp.k):
			await _cross(tr, rg, g)
		_ck(rg.started and rg.next == 0 and Referee.session_void == "", "出发、过完门 1…K−1：下一个门是门 0，成绩还有效")
		_put_before(tr, rg, 0, 6.0, 0.0)
		car.in_throttle = 0.0
		car.in_brake = 0.0
		car.in_steer = 0.0
		var n := 0
		while sc.lap_t < t_lap - 0.45 and n < 120 * 30:
			await m.get_tree().physics_frame
			n += 1
		var lap_t := sc.lap_t
		await _cross(tr, rg, 0)
		_ck(Referee.session_void == "圈速不可能" and sc.best_lap > 0.0 and sc.best_lap < lim and sc.lap == 2, "伪造一圈 %.1f 秒（%s L_min %.0f 米，最少 %.1f 秒）：本次成绩无效“%s”，圈数 %d"
			% [lap_t, String(GameData.MAPS[mi]["id"]), rg.cp.min_m, lim, Referee.session_void, sc.lap])
	else:
		sc.race_lap.emit(lim * 0.8, 1)
		await _frames(2)
		_ck(Referee.session_void == "圈速不可能", "下限 %.1f 秒不到 15 秒（伪造不出来）：直接报一圈 %.1f 秒 → 本次成绩无效“%s”" % [lim, lim * 0.8, Referee.session_void])
	# 正常的圈（比下限慢）不判：下限对每辆车、每张图都算得出来
	_ck(Referee.lap_min(4100.0, 368.0) > 30.0 and Referee.lap_min(2800.0) > 20.0, "圈速下限公式：4.1 km APEX GT %.1f 秒，2.8 km 按 400 km/h %.1f 秒"
		% [Referee.lap_min(4100.0, 368.0), Referee.lap_min(2800.0)])
	await _check_finish("圈速不可能")

# 摆到门 g 前 back 米（线门沿 d 往回；点区在 r 外），车头朝门、车速 v，贴地
static func _put_before(_tr: Track, rg: RaceGates, g: int, back: float, v: float) -> void:
	var car: Car = m.car
	var cp := rg.cp
	var d := Vector3(cp.gd[g].x, 0.0, cp.gd[g].y)
	var p := cp.gp[g] - d * ((cp.gr[g] if cp.is_zone(g) else 0.0) + back)
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 8, 0), p - Vector3(0, 30, 0), 1)
	var h: Dictionary = car.get_world_3d().direct_space_state.intersect_ray(q)
	if not h.is_empty():
		p = h["position"]
	car.teleport(p + Vector3(0, 0.1, 0), atan2(d.z, d.x), d * v)

# 开过门 g：摆到门前 6 米、12 m/s 开过去，等到过门（最多 2 秒）
static func _cross(_tr: Track, rg: RaceGates, g: int) -> void:
	var car: Car = m.car
	var e0 := rg.events
	_put_before(_tr, rg, g, 6.0, 12.0)
	for i in 240:
		car.in_throttle = 0.3
		car.in_brake = 0.0
		car.in_steer = 0.0
		car.in_hand = false
		await m.get_tree().physics_frame
		if rg.events > e0:
			break
	car.in_throttle = 0.0

static func _place(tr: Track, s: float) -> void:
	var car: Car = m.car
	var p := tr.point(fposmod(s, tr.length), 0.0)
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 6, 0), p - Vector3(0, 20, 0), 1)
	var h: Dictionary = car.get_world_3d().direct_space_state.intersect_ray(q)
	if not h.is_empty():
		p = h["position"]
	tr.query(p, -1)
	car.teleport(p + Vector3(0, 0.1, 0), atan2(tr.q_dir.y, tr.q_dir.x))

static func _dilation() -> void:
	await _start(0)
	await _hold(2.0, 0.5)
	_ck(Guard.tampered == "" and Referee.session_void == "", "正常开 2 秒：本机自检没有误报")
	# 游戏速度被改成 0.8（单机暂停是 0、平时是 1，别的值都不对）：每秒核对，连续两次 → tamper memory
	Engine.time_scale = 0.8
	var t0 := Time.get_ticks_msec()
	while Guard.tampered == "" and Time.get_ticks_msec() - t0 < 6000:
		await m.get_tree().process_frame
	var took := (Time.get_ticks_msec() - t0) / 1000.0
	await _frames(3)
	Engine.time_scale = 1.0
	_ck(Guard.tampered == "memory" and Guard.tamper_what.begins_with("time_scale"), "time_scale 0.8：%.1f 秒后本机自检报 %s（%s）" % [took, Guard.tampered, Guard.tamper_what])
	_ck(Referee.session_void == "游戏速度被修改", "这一局作废：%s" % Referee.session_void)
	await _check_finish("游戏速度被修改")
	# 物理步数 × 1/120 对真实时间（Referee.ratio_feed，假数据）：正常帧（120Hz 每帧 1 步 / 60Hz 每帧 2 步，带抖动、偶尔卡一帧）不报；
	# 物理只走 90%（--fixed-fps 跑得比真实时间慢那种）连续两个 10 秒窗口报；超过 0.05 秒的帧、步数顶到上限的帧不算
	var rng := RandomNumberGenerator.new()
	rng.seed = 13
	var st := {}
	var hit := false
	for i in 120 * 60:
		var fdt := 1.0 / 120.0 + rng.randf_range(-0.0015, 0.0015)
		if i % 997 == 0:
			hit = Referee.ratio_feed(st, 8, 0.0667, 8) or hit       # 卡了一帧（步数顶到上限）：不算
		hit = Referee.ratio_feed(st, 1, fdt, 8) or hit
	var st2 := {}
	var hit2 := false
	for i in 60 * 60:
		hit2 = Referee.ratio_feed(st2, 2, 1.0 / 60.0 + rng.randf_range(-0.002, 0.002), 8) or hit2
		if i % 600 == 0:
			hit2 = Referee.ratio_feed(st2, 4, 0.2, 8) or hit2          # 切后台回来那一帧（0.2 秒）：不算
	_ck(not hit and not hit2, "物理步数对真实时间：120Hz / 60Hz 正常走 60 秒（带抖动、卡顿帧）不报（比值 %.3f / %.3f）" % [float(st.get("k", 0.0)), float(st2.get("k", 0.0))])
	var st3 := {}
	var n3 := 0
	var when := -1.0
	for i in 120 * 30:
		n3 += 1
		var s3 := 1 if i % 10 != 0 else 0                              # 每 10 帧少走一步：物理时间只有真实时间的 90%
		if Referee.ratio_feed(st3, s3, 1.0 / 120.0, 8) and when < 0.0:
			when = n3 / 120.0
	_ck(when > 19.0 and when < 21.0, "物理时间只走 90%%：连续两个 10 秒窗口后报（%.1f 秒，比值 %.3f）" % [when, float(st3.get("k", 0.0))])

static func _shadow() -> void:
	await _start(0)
	var sc: Score = m.score
	await _hold(2.0, 0.6)
	# 正常修改的地方都同步写影子：360、撞道具、入账、擦墙，脚本从外面直接赋值（测试 / 摆拍那样）也经过 setter，都不误报
	sc.spin()
	sc.prop_hit()
	sc.drifting = true
	sc.current = 0.0
	sc.wall(3.0)
	sc.bank()
	sc.lap = maxi(sc.lap, 1)
	await _frames(10)
	_ck(Guard.tampered == "" and Referee.session_void == "" and sc.total > 0 and sc.verify(), "正常修改（360 / 撞道具 / 擦墙 / 入账 / 外部赋值）影子跟着写：没有误报（总分 %d）" % sc.total)
	# 绕过脚本直接改原值（像 Cheat Engine 改内存）：脚本里赋值一定经过 setter，这里改完把影子写回旧值，
	# 结果和内存被直接改一样（原值 +1000，影子还是旧的）。下一帧更新前核对 → memory
	var old := sc.total
	sc.total = old + 1000
	Guard.shadow_set("total", old)
	await _frames(2)
	_ck(Guard.tampered == "memory" and Guard.tamper_what == "shadow total", "直接改漂移总分（+1000）：本机自检报 %s（%s）" % [Guard.tampered, Guard.tamper_what])
	await _frames(2)
	_ck(Referee.session_void == "数值被修改", "这一局作废：%s" % Referee.session_void)
	await _check_finish("数值被修改")

static func _record() -> void:
	m.load_map(0)
	m.goto_menu()
	await _frames(3)
	var keep_path := Save.path
	Save.persist = true
	Save.path = "user://apex_guardtest.cfg"
	Save.salt = ""
	Save.best = {}
	Save.best_meta = {}
	Save.car = 2
	# 1) 正常写一条纪录：带车型、build、写入时间，一起签进去
	var ok := Save.record("FujiSakura_1", 250000.0)
	var meta: Dictionary = Save.best_meta.get("FujiSakura_1", {})
	_ck(ok and String(meta.get("car", "")) == String(GameData.cars[2]["id"]) and int(meta.get("build", -1)) == Referee.build_no() and int(meta.get("t", 0)) > 1700000000,
		"写纪录（三分钟挑战 25 万分）：带车型 %s、build %s、写入时间 %s" % [str(meta.get("car")), str(meta.get("build")), str(meta.get("t"))])
	# 2) 读回来照收
	Save.best = {}
	Save.best_meta = {}
	Save.load_cfg()
	_ck(is_equal_approx(float(Save.best.get("FujiSakura_1", 0.0)), 250000.0) and Save.best_meta.has("FujiSakura_1") and not Guard.save_reset, "读档：签名（含车型 / build / 时间）对得上，照收")
	# 3) 写入前查上下限：不可能的分不写
	_ck(not Save.record("FujiSakura_1", 9.9e7) and is_equal_approx(float(Save.best["FujiSakura_1"]), 250000.0), "写入前查上限：三分钟 9900 万分（上限 %.0f）不写" % (Referee.SCORE_RATE * Referee.CHALLENGE_S))
	# 4) 存一个不可能的纪录（签名是对的）再读档：只清掉这一项，主菜单提示一次
	Save.best["MomijiTouge_1"] = 99999999.0
	Save.best_meta["MomijiTouge_1"] = {"car": "HeroCar", "build": 1, "t": 1800000000}
	Save.store()
	Save.best = {}
	Save.best_meta = {}
	Save.load_cfg()
	_ck(not Save.best.has("MomijiTouge_1") and not Save.best_meta.has("MomijiTouge_1") and is_equal_approx(float(Save.best.get("FujiSakura_1", 0.0)), 250000.0) and Guard.save_reset,
		"读档发现不可能的纪录（9999 万分）：只清掉这一项（另一条还在），要提示")
	var ui: Ui = m.ui
	ui.toast = ""
	ui.toast_t = 9.0
	ui.screen = "menu"
	for i in 20:
		await m.get_tree().physics_frame
		if ui.toast != "":
			break
	_ck(ui.toast == Guard.SAVE_RESET_TEXT and not Guard.save_reset, "主菜单提示一次：%s" % ui.toast)
	# 5) 改了纪录的车型（证明对不上）：签名不对，整个纪录清掉
	Save.store()
	var cf := ConfigFile.new()
	cf.load(Save.path)
	var bm: Dictionary = cf.get_value("g", "best_meta", {})
	var bm1: Dictionary = bm.get("FujiSakura_1", {})
	bm1["car"] = "Goblin"
	bm["FujiSakura_1"] = bm1
	cf.set_value("g", "best_meta", bm)
	cf.save(Save.path)
	Save.load_cfg()
	_ck(Save.best.is_empty() and Guard.save_reset, "改了纪录的车型：签名对不上，清掉")
	Guard.save_reset = false
	# 6) v2.12 的旧存档（没有 best_meta、旧算法的签名）照收
	var old := ConfigFile.new()
	old.set_value("g", "best", {"FujiSakura_1": 200000.0})
	old.set_value("g", "salt", "abc123")
	old.set_value("g", "best_sig", Guard.sign_best("abc123", {"FujiSakura_1": 200000.0}))
	old.save(Save.path)
	Save.best = {}
	Save.best_meta = {}
	Save.load_cfg()
	_ck(is_equal_approx(float(Save.best.get("FujiSakura_1", 0.0)), 200000.0) and Save.best_meta.is_empty() and not Guard.save_reset, "v2.12 的旧存档（没有车型 / build）照收")
	DirAccess.remove_absolute(OS.get_user_data_dir() + "/apex_guardtest.cfg")
	Save.persist = false
	Save.path = keep_path
	Save.best = {}
	Save.best_meta = {}
