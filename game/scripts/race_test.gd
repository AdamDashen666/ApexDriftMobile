class_name RaceTest
extends RefCounted
# --racetest（规格14 §1.15，无窗口；CI 用 --fixed-fps 120 跑）：检查点 / 计圈 / 进度 / 挪车 / 复位 / 出界 / 落水 / 掉落 / 越野 / 逆行 / 反作弊 / 碰撞池 / 撞断树。
# 门的个数、位置一律从 res://assets/data/checkpoints.json 来（K 个门，线门 / 点区）；过门的逻辑另用一套假的门（4 个线门 + 1 个点区）测。
# 每项一行 “  ok   …” / “  FAIL …”，最后一行 “RACETEST PASS|FAIL fails=N”。

static var fails := 0
static var m: Node

static func _ck(ok: bool, msg: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + msg)
	if not ok:
		fails += 1

static func _frames(n: int) -> void:
	for i in n:
		await m.get_tree().physics_frame

static func run(main: Node) -> void:
	m = main
	fails = 0
	m.external = true
	Save.sound = false
	(m.sfx as Sfx).enabled = false
	print("[RACE] 规格14 检查点 / 自由开测试")
	_unit_gates()
	_unit_progress()
	_unit_misc()
	await _data_check()
	await _auto_laps()
	_shortcut()
	_air_accel()
	await _offroad()
	await _resets()
	await _route_guide()
	await _trees()
	await _warps()
	await _obstacles()
	await _phys_wall()
	m.area_force = false
	m.external = true
	print("RACETEST %s fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])

# ------------------------------------------------------------------ 假的门（UE 坐标）：边长约 400 m 的一圈，4 个线门 + 1 个点区
static func _fake_cp() -> Checkpoints:
	var d := {"gates": [
		{"p": [0.0, 0.0, 10.0], "d": [1.0, 0.0], "hw": 12.0, "zlo": -4.0, "zhi": 60.0, "s": 0.0},
		{"p": [400.0, 100.0, 10.0], "d": [0.0, 1.0], "hw": 12.0, "zlo": -4.0, "zhi": 60.0, "s": 400.0},
		{"kind": "zone", "p": [300.0, 400.0, 10.0], "r": 30.0, "zlo": -4.0, "zhi": 60.0, "hidden": true, "s": 800.0},
		{"p": [-100.0, 200.0, 10.0], "d": [0.0, -1.0], "hw": 12.0, "zlo": -4.0, "zhi": 60.0, "s": 1300.0}],
		"area": [[-500.0, -500.0], [900.0, -500.0], [900.0, 900.0], [-500.0, 900.0]], "hard_m": 40.0, "water_z": 0.0, "floor_z": -50.0,
		"dry": [{"poly": [[0.0, 0.0], [50.0, 0.0], [50.0, 50.0], [0.0, 50.0]], "zlo": -20.0, "zhi": 5.0}]}
	return Checkpoints.from_dict("Fake", d, null)

# Godot 坐标的点（UE x, UE y, 高度）
static func _g(x: float, y: float, h := 10.0) -> Vector3:
	return Vector3(x, h, y)

# 车中心沿折线每 step 米走一步，返回事件（不算 NONE）
static func _walk(rg: RaceGates, pts: Array, lap_ok := true, step := 2.0) -> Array:
	var ev: Array = []
	for i in range(1, pts.size()):
		var a: Vector3 = pts[i - 1]
		var b: Vector3 = pts[i]
		var n := maxi(1, ceili(a.distance_to(b) / step))
		for k in range(1, n + 1):
			var e := rg.step(a.lerp(b, float(k) / float(n)), 0, lap_ok)
			if e != RaceGates.NONE:
				ev.append(e)
	return ev

static func _fresh(cp: Checkpoints, p: Vector3) -> RaceGates:
	var rg := RaceGates.new()
	rg.begin(cp, p, 0)
	return rg

static func _unit_gates() -> void:
	var cp := _fake_cp()
	var S := RaceGates.START
	var G := RaceGates.GATE
	var LP := RaceGates.LAP
	var EA := RaceGates.EARLY
	_ck(cp.k == 4 and cp.is_zone(2) and cp.ghide[2] == 1 and not cp.is_zone(0), "假门：4 个（门 2 是不画门的点区）")
	# 正常一圈：门 0 → 门 1 → 点区 → 门 3 → 门 0
	var lap := [_g(-20, 0), _g(20, 0), _g(400, 60), _g(400, 140), _g(300, 400), _g(-100, 240), _g(-100, 160), _g(-60, 0), _g(20, 0)]
	var rg := _fresh(cp, lap[0])
	var ev := _walk(rg, lap)
	_ck(ev == [S, G, G, G, LP] and rg.next == 1 and rg.last == 0, "正常一圈：事件 %s（出发、过门 1、碰到点区、过门 3、完成一圈）" % str(ev))
	# 漏一个门（不碰点区）：再过门 0 不算一圈
	var skip := [_g(-20, 0), _g(20, 0), _g(400, 60), _g(400, 140), _g(-100, 240), _g(-100, 160), _g(-60, 0), _g(20, 0)]
	rg = _fresh(cp, skip[0])
	ev = _walk(rg, skip)
	_ck(ev == [S, G, EA] and rg.next == 2, "漏了点区：门 3 不算、再过门 0 不算一圈（事件 %s，下一个门还是 %d）" % [str(ev), rg.next])
	# 在终点线前掉头再冲过去（出发后倒着回到线后，再往前冲）：不算一圈
	var back := [_g(-20, 0), _g(20, 0), _g(60, 0), _g(-30, 0), _g(30, 0)]
	rg = _fresh(cp, back[0])
	ev = _walk(rg, back)
	_ck(ev == [S, EA] and rg.next == 1, "出发后在终点线前掉头再冲过去：不算一圈（事件 %s）" % str(ev))
	# 倒着过不算；从门外绕过去不算（从门前 80 m 开始：开始时就在门 0 前面 60 m 以内会当作已经出发）
	rg = _fresh(cp, _g(80, 0))
	ev = _walk(rg, [_g(80, 0), _g(-20, 0)])
	var ev2 := _walk(rg, [_g(-20, 20), _g(20, 20)])
	_ck(ev.is_empty() and ev2.is_empty() and not rg.started, "倒着过门 0、从门外（横向 20 m，半宽 12）绕过去：都不算（%s / %s）" % [str(ev), str(ev2)])
	# 飞过门：zhi 以内算，以上不算
	rg = _fresh(cp, _g(-20, 0, 60.0))
	ev = _walk(rg, [_g(-20, 0, 60.0), _g(20, 0, 60.0)])
	var rg2 := _fresh(cp, _g(-20, 0, 75.0))
	ev2 = _walk(rg2, [_g(-20, 0, 75.0), _g(20, 0, 75.0)])
	_ck(ev == [S] and ev2.is_empty(), "飞过门 0：高 50 m（zhi 60 以内）算 %s，高 65 m 不算 %s" % [str(ev), str(ev2)])
	# 高速一步跨过点区：这一步的线段穿过半径 30 m 的圈就算；擦边 35 m 不算
	rg = _fresh(cp, lap[0])
	_walk(rg, [_g(-20, 0), _g(20, 0), _g(400, 60), _g(400, 140)])
	var e1 := rg.step(_g(240, 400), 0, true)
	var e2 := rg.step(_g(360, 400), 0, true)
	rg2 = _fresh(cp, lap[0])
	_walk(rg2, [_g(-20, 0), _g(20, 0), _g(400, 60), _g(400, 140)])
	var f1 := rg2.step(_g(240, 435), 0, true)
	var f2 := rg2.step(_g(360, 435), 0, true)
	_ck(e1 == RaceGates.NONE and e2 == G and rg.next == 3 and f2 == RaceGates.NONE and rg2.next == 2, "高速一步 120 m 跨过点区：穿过圈 %d、擦边 35 m 不算 %d / %d" % [e2, f1, f2])
	# 这一圈不到 15 秒：不算（门 0 还是下一个门）
	rg = _fresh(cp, lap[0])
	ev = _walk(rg, lap, false)
	_ck(ev == [S, G, G, G, RaceGates.SHORT] and rg.next == 0, "不到 15 秒的一圈不算：%s，下一个门还是门 0" % str(ev))
	# 复位 / 挪车的那一步（car.teleports 变了）不算过门
	rg = _fresh(cp, _g(-20, 0))
	var t1 := rg.step(_g(30, 0), 1, true)
	_ck(t1 == RaceGates.NONE and not rg.started, "传送的那一步跨过门 0：不算")
	# 逆行（越野）：速度方向和“车 → 下一个门中心”夹角 > 120°，连续 1 秒以上才算；路附近按切线判
	rg = _fresh(cp, _g(-20, 0))
	_walk(rg, [_g(-20, 0), _g(20, 0)])
	var w := false
	var w_t := 0.0
	for i in 150:
		w = rg.wrong_way(1.0 / 120.0, false, false, _g(100, -50), Vector3(-30, 0, 0), 108.0)
		if w and w_t == 0.0:
			w_t = float(i + 1) / 120.0
	var w2 := rg.wrong_way(1.0 / 120.0, false, false, _g(100, -50), Vector3(30, 0, 0), 108.0)
	var w3 := rg.wrong_way(1.0 / 120.0, true, true, _g(100, -50), Vector3(30, 0, 0), 108.0)
	_ck(w_t > 0.99 and w_t < 1.05 and not w2 and w3, "越野逆行：背着下一个门开 %.2f 秒后才显示，朝着门开就没有；在路附近按切线判 %s" % [w_t, w3])

static func _unit_progress() -> void:
	var cp := _fake_cp()
	# 起点和 _fresh 的位置一样（-30, 0）：原来从 (-20, 0) 走，第一步把 10.5 m 的位移按 0.5 m 算，增长比成了 21 倍
	var lap := [_g(-30, 0), _g(20, 0), _g(400, 60), _g(400, 140), _g(300, 400), _g(-100, 240), _g(-100, 160), _g(-60, 0), _g(20, 0)]
	var rg := _fresh(cp, _g(-30, 0))
	_ck(absf(rg.progress(1) + 30.0) < 0.01, "还没出发：进度 = −到门 0 线段的距离（%.2f）" % rg.progress(1))
	# 沿一圈走：过门时进度连续（跳 < 1.5 m）、每一步进度增长 ≤ 1.18 × 走的水平距离（§1.2 的几何要求）
	var lapn := 1
	var prev := rg.progress(1)
	var worst := 0.0
	var jump := 0.0
	var p_prev: Vector3 = lap[0]
	for i in range(1, lap.size()):
		var a: Vector3 = lap[i - 1]
		var b: Vector3 = lap[i]
		var n := maxi(1, ceili(a.distance_to(b) / 0.5))
		for k in range(1, n + 1):
			var p := a.lerp(b, float(k) / float(n))
			var e := rg.step(p, 0, true)
			if e == RaceGates.LAP:
				lapn += 1
			var pr := rg.progress(lapn)
			var dh := Vector2(p.x - p_prev.x, p.z - p_prev.z).length()
			if e != RaceGates.NONE:
				jump = maxf(jump, absf(pr - prev))
			elif dh > 0.01:
				worst = maxf(worst, (pr - prev) / dh)
			prev = pr
			p_prev = p
	_ck(jump < 1.0 and worst <= 1.18, "进度：过门那一步（0.5 m 一步）跳 %.2f m（连续），段内增长最多 %.2f × 走的距离（≤ 1.18）" % [jump, worst])
	_ck(lapn == 2 and rg.progress(2) >= cp.route_m - 0.01 and rg.progress(2) < cp.route_m + 30.0, "一圈后进度 = L_route + 段内（%.1f，L_route %.1f）" % [rg.progress(2), cp.route_m])
	# 复位到最后过的门：b_ref 按门中心重新取，进度回到 R_k
	rg.put(1, true, cp.gp[1], 0)
	_ck(absf(rg.progress(1) - cp.R[1]) < 0.5 and rg.next == 2, "复位到门 1：进度 = R_1（%.1f / %.1f），下一个门 2" % [rg.progress(1), cp.R[1]])
	# swap：按对方的进度算出他最后过的门，进度接着对方的进度（§1.5：p* = 对方的进度，反推 b_ref）
	rg.take_over(cp.R[3] + 5.0, 1, cp.gp[3] + Vector3(0, 0, -6), 0)
	var ok1 := rg.started and rg.last == 3 and rg.next == 0
	var pr1 := rg.progress(1)
	rg.take_over(-20.0, 1, _g(-20, 0), 0)
	_ck(ok1 and absf(pr1 - (cp.R[3] + 5.0)) < 0.05 and not rg.started and rg.next == 0, "swap：接过对方的状态（对方进度 R_3 + 5 → 最后过的门 3、进度 %.2f / %.2f；对方还没出发 → 还没出发）" % [pr1, cp.R[3] + 5.0])
	# 挪车后进度接着算（§1.5）：门 1 → 门 2 段里 30% 处、目标进度 30% → 进度正好 = R_1 + 0.3 × seg_1；目标进度 99%（分母 0.01）时分母按 0.05 算 → R_1 + 0.95 × seg_1
	var q1 := cp.gp[1].lerp(cp.gp[2], 0.3)
	rg.put(0, true, cp.gp[0], 0)
	rg._put_prog(cp.R[1] + 0.3 * cp.seg[1], q1, 0)
	var pr2 := rg.progress(1)
	rg._put_prog(cp.R[1] + 0.99 * cp.seg[1], q1, 0)          # 车还在 30% 处（离点区 191 m）、目标进度 99%：分母 0.01 < 0.05
	var pr3 := rg.progress(1)
	_ck(rg.last == 1 and absf(pr2 - (cp.R[1] + 0.3 * cp.seg[1])) < 0.05 and absf(pr3 - (cp.R[1] + 0.95 * cp.seg[1])) < 0.5,
		"挪车后进度接着算：段内 30%% → %.1f（要 %.1f）；段内 99%% → %.1f（分母按 0.05，要 %.1f）" % [pr2, cp.R[1] + 0.3 * cp.seg[1], pr3, cp.R[1] + 0.95 * cp.seg[1]])

static func _unit_misc() -> void:
	var cp := _fake_cp()
	_ck(cp.out_m(_g(100, 100)) == 0.0 and absf(cp.out_m(_g(930, 100)) - 30.0) < 0.01 and absf(cp.out_m(_g(-560, -580)) - 100.0) < 0.01, "比赛区域：区域里 0，越出 30 m / 角上 (60, 80) 外 100 m")
	_ck(cp.in_dry(_g(20, 20, 0.0)) and not cp.in_dry(_g(20, 20, 8.0)) and not cp.in_dry(_g(80, 20, 0.0)), "干区：多边形里、高度范围内才算")
	cp.L = 1000.0
	cp.no_place = [Vector2(100.0, 200.0), Vector2(205.0, 260.0), Vector2(950.0, 30.0)]
	var a := cp.place_s(150.0)
	var b := cp.place_s(50.0)
	var c := cp.place_s(990.0)
	var d := cp.place_s(1150.0)
	_ck(is_equal_approx(a, 265.0) and is_equal_approx(b, 50.0) and is_equal_approx(c, 1035.0) and is_equal_approx(d, 1265.0), "no_place：150 → %.0f（顺延进下一个区间再顺延），50 不动，990 → %.0f（跨过终点的区间），1150 → %.0f" % [a, c, d])
	# 错过门（§1.13）：样条长 1700，门在 0 / 400 / 800 / 1300。按“最后过的门 → 下一个门”这一段之后、剩下那段弧的前一半判
	var cm := _fake_cp()
	cm.L = 1700.0
	cm.gs = PackedFloat32Array([0.0, 400.0, 800.0, 1300.0])
	cm.gu = PackedFloat32Array([0.0, 400.0, 800.0, 1300.0])
	var rg := RaceGates.new()
	rg.begin(cm, _g(-500, 0), 0)
	var res: Array = []
	for q in [[1, 2, 500.0], [1, 2, 900.0], [1, 2, 350.0], [3, 0, 1500.0], [3, 0, 100.0], [3, 0, 1200.0]]:
		var qa: Array = q
		rg.started = true
		rg.last = int(qa[0])
		rg.next = int(qa[1])
		rg.check_miss(float(qa[2]), true)
		res.append(rg.miss)
	rg.started = false
	rg.last = 0
	rg.next = 0
	rg.check_miss(1650.0, true)
	res.append(rg.miss)
	rg.check_miss(120.0, true)
	res.append(rg.miss)
	rg.check_miss(120.0, false)
	res.append(rg.miss)
	_ck(res == [false, true, false, false, true, false, false, true, false], "错过门：门 1→2 段里 / 过门 2 100 m / 退回门 1 后：%s；门 3→0（终点）段里 / 过终点 100 m / 退回门 3 后：%s；没出发时门 0 前 / 过门 0 120 m / 不在路附近：%s" % [str(res.slice(0, 3)), str(res.slice(3, 6)), str(res.slice(6, 9))])

# ------------------------------------------------------------------ 真实数据（各竞速图）
static func _race_maps() -> Array:
	var out: Array = []
	for i in GameData.MAPS.size():
		if not (GameData.MAPS[i] as Dictionary).has("id"):
			continue
		var cp0 := Checkpoints.for_map(String(GameData.MAPS[i]["id"]), null)
		if cp0 != null and cp0.k >= 2:
			out.append(i)
	return out

static func _data_check() -> void:
	var maps := _race_maps()
	_ck(maps.size() >= 3, "checkpoints.json：%d 张竞速图有门（preset %s）" % [maps.size(), str(Checkpoints.raw().get("preset", "?"))])
	for mi in maps:
		m.load_map(mi)
		m.goto_menu()
		await _frames(3)
		var w: World = m.world
		var tr := w.track
		var cp := tr.cp
		var id := String(GameData.MAPS[mi]["id"])
		var match_ok := true
		var near_ok := true
		for g in cp.k:
			match_ok = match_ok and absf(tr.ds(cp.gs[g], cp.gs_ue[g] * tr.length / cp.spline_ue)) <= Checkpoints.MATCH_M + 0.01
			near_ok = near_ok and sqrt(tr.dist2(tr.nearest(cp.gp[g], -1), cp.gp[g])) < 15.0
		_ck(cp.k >= 2 and not cp.is_zone(0) and cp.route_m > 0.0 and cp.min_m > 0.0 and cp.min_m <= cp.route_m + 0.01 and match_ok and near_ok,
			"%s：%d 个门、L_route %.0f、L_min %.0f、本端样条 %.0f（UE %.0f），门对到本端样条上（±60 m）、门中心在样条旁" % [id, cp.k, cp.route_m, cp.min_m, tr.length, cp.spline_ue])
		# 单机发车位、联机 8 个发车格都在门 0 后面（门宽以内）
		var bad: Array = []
		m.place_at_start()
		await _frames(1)
		if cp.along(0, (m.car as Car).global_position) >= 0.0:
			bad.append("单机")
		for sl in Net.MAX_PLAYERS:
			m._net_place(sl)
			var p: Vector3 = (m.car as Car).global_position
			if cp.along(0, p) >= 0.0:
				bad.append(sl)
		m.ghost_until = 0.0
		_ck(bad.is_empty(), "%s：单机发车位和 8 个联机发车格都在门 0 后面（在门前面的：%s）" % [id, str(bad)])
		# 进度 ↔ 样条位置：来回换一致；u 按门的顺序不减
		var rt := 0.0
		for k in 12:
			var ss := fposmod(cp.gs[0] + tr.length * (float(k) + 0.37) / 12.0, tr.length)
			rt = maxf(rt, absf(tr.ds(cp.prog_to_s(cp.s_to_prog(ss, 1)), ss)))
		var mono := true
		for g in range(1, cp.k):
			mono = mono and cp.gu[g] > cp.gu[g - 1]
		_ck(rt < 0.05 and mono, "%s：进度 ↔ 样条位置来回换差 %.3f m，门沿样条按顺序" % [id, rt])
		# 道具箱：没有 item_gates 时照 v2.13 放在样条 20 / 50 / 80%
		var bp := Items.box_points(tr)
		var bx_ok := bp.size() == 12
		if cp.item_gates.size() < 3 and bx_ok:
			tr.query(bp[0], -1)
			bx_ok = absf(tr.ds(tr.q_s, tr.length * 0.2)) < 3.0
		_ck(bx_ok, "%s：12 个道具箱（%s）" % [id, "item_gates 的门上" if cp.item_gates.size() >= 3 else "样条 20 / 50 / 80%"])
		_obst_on_road(id, tr)
	# 游乐场：没有门，有区域 / 水面 / 掉落高度；联机里只开自由驾驶
	var pk := GameData.map_index("TrainingPark")
	var cpk := Checkpoints.for_map("TrainingPark", null)
	_ck(cpk != null and cpk.k == 0 and cpk.area.size() >= 3 and cpk.has_water, "游乐场：没有门，有比赛区域（%d 点）、水面 %.1f m" % [cpk.area.size() if cpk != null else 0, cpk.water_y if cpk != null else 0.0])
	m.load_map(pk)
	m.goto_menu()
	await _frames(2)
	var pc: Car = m.car
	_ck(pc.wall_lat == 0.0 and pc.bounds.size.x <= 0.0, "去掉空气墙：竞速图 wall_lat = 0、游乐场 bounds 清空（%.2f / %s）" % [pc.wall_lat, str(pc.bounds)])

# 障碍数据（obstacles.json，三端同一份，规格14 §2.2）有没有伸进行车包络（规格14 §8 第 8 条：路宽 + 路肩、路面以上 4.5 米）：横向范围伸进离中线
# 路面半宽 8.95 m 以内、竖直方向和路面上 0.2–4.5 m 有重叠的圆柱 / 长方体（桥上 / 隧道顶上的东西不算）。这是场景数据的问题，不是移动版的：
# 打印成 CI 的 warning（::warning::），不算失败。黑潮两座龙门架的 4 条腿（离中线 8.7 m，路肩外沿）是有意留着的，会一直报
static func _obst_on_road(id: String, tr: Track) -> void:
	var pool: ObstaclePool = m.obstacles
	if pool == null or not pool.ok or pool.map_id != id or tr == null or tr.n < 3:
		return
	# 样条采样点按 32 m 的格子登记：障碍只和附近有样条的格子比（福士樱有两万多棵树）
	var cell := 32.0
	var grid := {}
	for i in tr.n:
		var key := Vector2i(floori(tr.p[i].x / cell), floori(tr.p[i].z / cell))
		if not grid.has(key):
			grid[key] = i
	var lim := Track.ROAD_HW
	var nc := pool.cyl.size() / 6
	var nb := pool.box.size() / 8
	var hits := PackedStringArray()
	for j in nc + nb:
		var x := 0.0
		var z := 0.0
		var y0 := 0.0
		var h := 0.0
		var r := 0.0
		var ax := Vector3.ZERO
		var az := Vector3.ZERO
		if j < nc:
			var o := j * 6
			x = pool.cyl[o]
			z = pool.cyl[o + 1]
			y0 = pool.cyl[o + 2]
			r = pool.cyl[o + 3]
			h = pool.cyl[o + 4]
		else:
			var o2 := (j - nc) * 8
			x = pool.box[o2]
			z = pool.box[o2 + 1]
			y0 = pool.box[o2 + 2]
			h = pool.box[o2 + 5] * 2.0
			var bs := Basis(Vector3.UP, pool.box[o2 + 6])          # 同 ObstaclePool.refresh 的变换
			ax = bs.x * pool.box[o2 + 3]
			az = bs.z * pool.box[o2 + 4]
			r = Vector2(pool.box[o2 + 3], pool.box[o2 + 4]).length()
		var c := Vector2i(floori(x / cell), floori(z / cell))
		var hint := -1
		for gx in range(c.x - 1, c.x + 2):
			for gz in range(c.y - 1, c.y + 2):
				if grid.has(Vector2i(gx, gz)):
					hint = int(grid[Vector2i(gx, gz)])
		if hint < 0:
			continue
		tr.query(Vector3(x, y0 + h * 0.5, z), hint)
		if tr.q_dist > lim + r + 2.0:
			continue
		# 竖直：和路面上 0.2–4.5 m（行车包络）有重叠
		if y0 > tr.q_y + 4.5 or y0 + h < tr.q_y + 0.2:
			continue
		# 横向范围（直路近似；r̂ = (−dir.z, dir.x)，同 Track.query 的 q_lat）
		var rv := Vector3(-tr.q_dir.y, 0.0, tr.q_dir.x)
		var lo := tr.q_lat - r
		var hi := tr.q_lat + r
		if j >= nc:
			var ex := absf(ax.dot(rv)) + absf(az.dot(rv))
			lo = tr.q_lat - ex
			hi = tr.q_lat + ex
		if hi <= -lim or lo >= lim:
			continue
		var kind := ("cyl#%d r %.2f" % [j, r]) if j < nc else ("box#%d %.1f×%.1f m" % [j - nc, pool.box[(j - nc) * 8 + 3] * 2.0, pool.box[(j - nc) * 8 + 4] * 2.0])
		hits.append("%s 样条 %.0f m、横向 %+.1f…%+.1f m、高 %.1f m（底比路面 %+.1f m）" % [kind, tr.q_s, lo, hi, h, y0 - tr.q_y])
	for k in mini(hits.size(), 12):
		print("::warning::[OBST] 数据问题：%s 障碍伸进行车包络：%s" % [id, hits[k]])
	print("[OBST] %s：障碍伸进行车包络 %d 个（离中线 %.2f m 以内、路面上 0.2–4.5 m；数据问题只报 warning）" % [id, hits.size(), lim])

# 黑潮：自动驾驶（运动学，沿规划的走线）跑 3 圈多一点：计圈对、冲线后进度 = 3 × L_route，进度连续、增长不超过车速，房主的车辆检查（30Hz）违规 0
static func _auto_laps() -> void:
	var mi := GameData.map_index("KuroshioCircuit")
	m.load_map(mi)
	m.goto_menu()
	await _frames(3)
	var car: Car = m.car
	var tr: Track = (m.world as World).track
	var sc: Score = m.score
	sc.reset()
	sc.laps_total = 3
	car.set_car(0, 0)
	var ac := AntiCheat.new()
	var top := float(car.info["top"]) / 3.6
	var viol: Array = []
	var laps_seen: Array = []
	sc.lap_done.connect(func(sec: float): laps_seen.append(sec))
	var fr := 0
	var ms := 0
	var worst := 0.0
	var prev_d := 0.0
	var prev_p := Vector3.INF
	var t_go := 0
	var finished_at := -1
	for run_i in 4:
		m.place_at_start()
		await _frames(2)
		sc.race_check(tr, car, false)
		var a: AutoRun = m._plan_auto()
		car.start_auto(a)
		ac.reset_checks()
		prev_p = Vector3.INF
		while not a.done and fr < 120 * 600:
			await m.get_tree().physics_frame
			fr += 1
			ms += 8
			sc.update(1.0 / 120.0, car, tr, false)
			var p := car.global_position
			var d := sc.progress_m(tr)
			if prev_p.is_finite():
				var dh := Vector2(p.x - prev_p.x, p.z - prev_p.z).length()
				if dh > 0.05 and not sc.finished:
					worst = maxf(worst, (d - prev_d) / dh)
			prev_p = p
			prev_d = d
			if fr % 4 == 0:
				var r := {"slot": 1, "flags": Net.F_GROUNDED, "time": ms, "pos": Net.to_ue(p), "vel": Net.to_ue(car.visual_vel()), "dist": d, "fx": 0}
				for v in ac.check(1, r, float(ms) / 1000.0, top, sc.route_len(tr), true, [], {}, false, false):
					viol.append(String(v[0]))
			if sc.finished and finished_at < 0:
				finished_at = fr
			if run_i == 3 and sc.finished:
				break
		car.stop_auto(false)
	var fin_prog := sc.progress_m(tr)
	_ck(sc.finished and laps_seen.size() == 3 and sc.lap == 3, "黑潮自动驾驶 4 段：完成 %d 圈（%s 秒），冲线 %s" % [laps_seen.size(), str(laps_seen), sc.finished])
	_ck(absf(fin_prog - 3.0 * tr.cp.route_m) < 0.01, "冲线后进度固定为 3 × L_route（%.1f / %.1f）" % [fin_prog, 3.0 * tr.cp.route_m])
	_ck(worst <= 1.18 and viol.is_empty(), "正常跑三圈：进度增长最多 %.2f × 车走的距离（≤ 1.18），房主的车辆检查违规 %s" % [worst, str(viol)])
	sc.reset()

# 抄近路（纯逻辑，按真实门位）：车中心按 60 m/s 走直线 门 0 后 → 各门中心 → 回到门 0 后再冲过去；计圈对、进度检查（30Hz 车辆记录）违规 0
static func _shortcut() -> void:
	for mi in _race_maps():
		var id := String(GameData.MAPS[mi]["id"])
		var tr := Track.new()
		tr.setup(GameData._json("res://assets/maps/%s/map.json" % id))
		var cp := Checkpoints.for_map(id, tr)
		var d0 := Vector3(cp.gd[0].x, 0.0, cp.gd[0].y)
		var pts: Array = [cp.gp[0] - d0 * 30.0, cp.gp[0] + d0 * 15.0]
		for g in range(1, cp.k):
			pts.append(cp.gp[g])
		pts.append(cp.gp[0] - d0 * 40.0)
		pts.append(cp.gp[0] + d0 * 15.0)
		var rg := RaceGates.new()
		rg.begin(cp, pts[0], 0)
		var ac := AntiCheat.new()
		var v := 60.0
		var t := 0.0
		var fr := 0
		var lap := 1
		var lap_t := 0.0
		var evs: Array = []
		var viol: Array = []
		for i in range(1, pts.size()):
			var a: Vector3 = pts[i - 1]
			var b: Vector3 = pts[i]
			var dir := (b - a).normalized()
			var n := maxi(1, ceili(a.distance_to(b) / (v / 120.0)))
			for k in range(1, n + 1):
				var p := a.lerp(b, float(k) / float(n))
				t += 1.0 / 120.0
				lap_t += 1.0 / 120.0
				fr += 1
				var e := rg.step(p, 0, lap_t > 15.0)
				if e != RaceGates.NONE:
					evs.append(e)
				if e == RaceGates.LAP:
					lap += 1
					lap_t = 0.0
				if fr % 4 == 0:
					var r := {"slot": 1, "flags": Net.F_GROUNDED, "time": int(t * 1000.0), "pos": Net.to_ue(p), "vel": Net.to_ue(dir * v), "dist": rg.progress(lap), "fx": 0}
					for x in ac.check(1, r, t, 102.0, cp.route_m, true, [], {}, false, false):
						viol.append(String(x[0]))
		var want: Array = [RaceGates.START]
		for g in range(1, cp.k):
			want.append(RaceGates.GATE)
		want.append(RaceGates.LAP)
		_ck(evs == want and viol.is_empty(), "%s 抄近路（门 0 → 各门中心 → 门 0 走直线，%.0f m，%.1f 秒）：事件 %s，进度检查违规 %s" % [id, cp.route_m, t, str(evs), str(viol)])

# 飞坡：空中（没有着地位）和落地后 0.5 秒内水平速度涨得快不算加速异常（规格14 §1.12）；一直在地上照样算
static func _air_accel() -> void:
	var ac := AntiCheat.new()
	var viol: Array = []
	var t := 0.0
	var x := 0.0
	var v := 40.0
	for i in 120:
		t += 1.0 / 30.0
		var gr := t < 1.0 or t > 2.0
		if t > 2.0 and t < 2.3:
			v += 60.0 / 30.0          # 落地后 0.3 秒里 +18 m/s（60 m/s²）
		x += v / 30.0
		var r := {"slot": 1, "flags": Net.F_GROUNDED if gr else 0, "time": int(t * 1000.0), "pos": Vector3(x, 0.0, 0.0), "vel": Vector3(v, 0.0, 0.0), "dist": x, "fx": 0}
		for e in ac.check(1, r, t, 102.0, 5000.0, true, [], {}, false, false):
			viol.append(String(e[0]))
	var ac2 := AntiCheat.new()
	var viol2: Array = []
	t = 0.0
	x = 0.0
	v = 40.0
	for i in 120:
		t += 1.0 / 30.0
		if t > 2.0 and t < 2.3:
			v += 60.0 / 30.0
		x += v / 30.0
		var r := {"slot": 1, "flags": Net.F_GROUNDED, "time": int(t * 1000.0), "pos": Vector3(x, 0.0, 0.0), "vel": Vector3(v, 0.0, 0.0), "dist": x, "fx": 0}
		for e in ac2.check(1, r, t, 102.0, 5000.0, true, [], {}, false, false):
			viol2.append(String(e[0]))
	_ck(viol.is_empty() and viol2.has("加速异常"), "飞坡落地后 0.3 秒 +18 m/s：不算（%s）；一直在地上同样的加速算加速异常（%s）" % [str(viol), str(viol2)])

# ------------------------------------------------------------------ 越野（规格14 §1.8）
# 测试地面：游乐场上空。路面板（带 road 元数据）y = 500、越野板 y = 800，各 x −2000…8000、z ±40；陡坡板 35° 往 +X 下
static func _plate(nm: String, center: Vector3, size: Vector3, road: bool, tilt := 0.0) -> StaticBody3D:
	var w: Node = m.world
	var old := w.get_node_or_null(nm)
	if old != null:
		return old as StaticBody3D
	var body := StaticBody3D.new()
	body.name = nm
	body.collision_layer = 1
	body.collision_mask = 0
	var pm := PhysicsMaterial.new()
	pm.friction = 0.15
	body.physics_material_override = pm
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = size
	cs.shape = bx
	if road:
		cs.set_meta("road", true)
	body.add_child(cs)
	body.transform = Transform3D(Basis(Vector3(0, 0, 1), -tilt), center)
	w.add_child(body)
	return body

# 测试平台顶面的高度：默认 dflt；有地形数据（素材那一路的 World.terrain_height(x, z)）时至少比这几个点（Godot x, z）的地形高 1.5 m
# （车在地形下面 5 m 以上会被判“掉落”，富士区域边上的山有 370–410 m）
static func _pad_top(dflt: float, pts: Array) -> float:
	var y := dflt
	var w: Node = m.world
	if w != null and w.has_method("terrain_height"):
		for q in pts:
			var v: Vector2 = q
			var th: float = w.call("terrain_height", v.x, v.y)
			if is_finite(th):
				y = maxf(y, th + 1.5)
	return y

# 有地形数据时：比赛区域里（离区域外接矩形的边 100 m 以上、不在干区）最深的水底（Godot 坐标，y = 地形高度）；没有地形或水不到 1.5 m 深返回 INF
static func _lake_point(cp: Checkpoints) -> Vector3:
	var w: Node = m.world
	if w == null or not w.has_method("terrain_height") or cp.area.size() < 3 or not cp.has_water:
		return Vector3.INF
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for q in cp.area:
		var v: Vector2 = q
		lo = Vector2(minf(lo.x, v.x), minf(lo.y, v.y))
		hi = Vector2(maxf(hi.x, v.x), maxf(hi.y, v.y))
	var best := Vector3.INF
	var x := lo.x + 100.0
	while x <= hi.x - 100.0:
		var z := lo.y + 100.0
		while z <= hi.y - 100.0:
			var th: float = w.call("terrain_height", x, z)
			if is_finite(th) and th < best.y and not cp.in_dry(Vector3(x, th + 0.6, z)):
				best = Vector3(x, th, z)
			z += 20.0
		x += 20.0
	return best if best.y < cp.water_y - 1.5 else Vector3.INF

static func _offroad() -> void:
	m.load_map(GameData.map_index("TrainingPark"))
	m.goto_menu()
	var car: Car = m.car
	_plate("RoadStrip", Vector3(3000.0, 499.0, 0.0), Vector3(10000.0, 2.0, 80.0), true)
	_plate("OffStrip", Vector3(3000.0, 799.0, 0.0), Vector3(10000.0, 2.0, 80.0), false)
	await _frames(3)
	print("[RACE] 越野：平地草上的极速 / 路面极速（默认 off_grip 0.72、off_drag 1.6 时要 70%–75%）")
	for i in GameData.cars.size():
		var c: Dictionary = GameData.cars[i]
		car.set_car(i, 0)
		car.assist = 0
		car.locked = false
		var top := float(c["top"]) / 3.6
		car.teleport(Vector3(-1800.0, 800.1, 0.0), 0.0, Vector3(top * 0.72, 0.0, 0.0))
		var rw := 9
		var ow := 0
		for k in int(14.0 * 120.0):
			car.in_throttle = 1.0
			car.in_brake = 0.0
			car.in_steer = 0.0
			car.in_hand = false
			await m.get_tree().physics_frame
			if k > 30:
				rw = mini(rw, car.road_wheels)
				ow = maxi(ow, car.off_wheels)
		var ratio := car.speed / top
		# 默认越野参数（cars.json 没写或写的就是 0.72 / 1.6）的车按 §1.8 查 70%–75%；单独调过的车只打印（按 §6 各车的目标）
		var dflt := is_equal_approx(float(c.get("off_grip", Car.OFF_GRIP)), Car.OFF_GRIP) and is_equal_approx(float(c.get("off_drag", Car.OFF_DRAG)), Car.OFF_DRAG)
		var msg := "%s：草上 %.0f km/h / 极速 %.0f km/h = %.1f%%（着地车轮都算越野：路面 %d、越野 %d）" % [String(c["name"]), car.kmh, float(c["top"]), ratio * 100.0, rw, ow]
		if dflt:
			_ck(ratio >= 0.70 and ratio <= 0.75 and rw == 0 and ow == 4, msg)
		else:
			print("  ...  %s（off_grip %.2f / off_drag %.2f，按 §6 各车的目标）" % [msg, float(c.get("off_grip", Car.OFF_GRIP)), float(c.get("off_drag", Car.OFF_DRAG))])
	# 路面板上同样的车：车轮都算路面，极速照旧
	car.set_car(0, 0)
	car.teleport(Vector3(-1800.0, 500.1, 0.0), 0.0, Vector3(90.0, 0.0, 0.0))
	for k in int(9.0 * 120.0):
		car.in_throttle = 1.0
		car.in_steer = 0.0
		await m.get_tree().physics_frame
	_ck(car.road_wheels == 4 and car.kmh > float(car.info["top"]) * 0.97, "路面板：4 个车轮都在路面上（%d），极速照旧 %.0f km/h" % [car.road_wheels, car.kmh])
	# 红枫最陡的坡（取 35°）全油门往下冲：越野阻力让车速检查（极速 × 1.12 + 8）不报
	var slope_len := 1800.0
	var tilt := deg_to_rad(35.0)
	var top_c := Vector3(-500.0, 1800.0, 600.0)
	_plate("Slope", top_c + Vector3(cos(tilt), -sin(tilt), 0.0) * slope_len * 0.5 + Vector3(sin(tilt), cos(tilt), 0.0) * -1.0, Vector3(slope_len, 2.0, 80.0), false, tilt)
	await _frames(2)
	car.set_car(0, 0)
	car.assist = 0
	var start := top_c + Vector3(cos(tilt), -sin(tilt), 0.0) * 30.0 + Vector3(0.0, 0.3, 0.0)
	car.teleport(start, 0.0, Vector3(cos(tilt), -sin(tilt), 0.0) * 10.0)
	await _frames(2)
	car.global_transform = Transform3D(Basis(Vector3(0, 0, 1), -tilt), start)
	var ac := AntiCheat.new()
	var top_ms := float(car.info["top"]) / 3.6
	var vmax := 0.0
	var viol: Array = []
	var ms := 0
	for k in int(16.0 * 120.0):
		car.in_throttle = 1.0
		car.in_brake = 0.0
		car.in_steer = 0.0
		car.in_hand = false
		await m.get_tree().physics_frame
		ms += 8
		var hv := Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
		vmax = maxf(vmax, hv)
		if k % 4 == 0:
			var r := {"slot": 1, "flags": Net.F_GROUNDED if car.grounded >= 2 else 0, "time": ms, "pos": Net.to_ue(car.global_position), "vel": Net.to_ue(car.linear_velocity), "dist": 0.0, "fx": 0}
			for v in ac.check(1, r, float(ms) / 1000.0, top_ms, 0.0, true, [], {}, false, false):
				viol.append(String(v[0]))
		if car.global_position.x > top_c.x + slope_len * cos(tilt) - 60.0:
			break
	_ck(vmax < top_ms * 1.12 + 8.0 and viol.is_empty(), "35° 越野陡坡全油门往下冲：水平车速最高 %.0f km/h（车速检查上限 %.0f），违规 %s" % [vmax * 3.6, (top_ms * 1.12 + 8.0) * 3.6, str(viol)])
	# 漂移计分（§1.8）：至少两个车轮在路面上才累计；路面上起漂、开进越野地，四个车轮都在越野超过 1 秒这串照常结算（入账，不算断连击）
	var sc: Score = m.score
	sc.reset()
	_plate("Mixed", Vector3(0.0, 1199.0, 0.0), Vector3(4000.0, 2.0, 400.0), true)
	var off_half := _plate("MixedOff", Vector3(2100.0, 1199.0, 0.0), Vector3(200.0, 2.0, 400.0), false)
	await _frames(2)
	car.teleport(Vector3(1940.0, 1200.1, 0.0), 0.0, Vector3(34.0, 0.0, 0.0))
	await _frames(24)
	var t_on := 0.0
	var cur_max := 0.0
	var banked_at := -1.0
	var off_at := -1.0
	var total0 := sc.total
	var lost := [false]          # 数组：GDScript 的 lambda 按值捕获局部变量，直接给 bool 赋值改不到外面
	sc.callout.connect(func(s: String, _k: int):
		if s.begins_with("撞墙"):
			lost[0] = true)
	for k in int(4.0 * 120.0):
		var tt := float(k) / 120.0
		car.in_throttle = 1.0
		car.in_steer = -1.0 if tt < 0.35 else -0.8
		car.in_hand = tt < 0.35
		await m.get_tree().physics_frame
		sc.update(1.0 / 120.0, car, null, false)
		if sc.drifting:
			t_on += 1.0 / 120.0
			cur_max = maxf(cur_max, sc.current)
		if off_at < 0.0 and car.off_wheels == 4:
			off_at = tt
		if banked_at < 0.0 and off_at >= 0.0 and not sc.drifting and sc.total > total0:
			banked_at = tt
	var gap := banked_at - off_at if banked_at >= 0.0 and off_at >= 0.0 else -1.0
	_ck(cur_max > 100.0 and off_at >= 0.0 and gap > 0.95 and gap < 1.6 and not bool(lost[0]), "路面上起漂（攒到 %.0f 分），%.2f 秒时四个车轮都开进越野地，%.2f 秒后这串结算入账（总分 +%d），没有算断连击" % [cur_max, off_at, gap, sc.total - total0])
	off_half.queue_free()
	# 全在越野地上：漂不出分
	sc.reset()
	car.teleport(Vector3(-1800.0, 800.1, 0.0), 0.0, Vector3(34.0, 0.0, 0.0))
	await _frames(24)
	var cur2 := 0.0
	var slip2 := 0.0
	for k in int(2.0 * 120.0):
		var tt := float(k) / 120.0
		car.in_throttle = 1.0
		car.in_steer = -1.0 if tt < 0.35 else -0.8
		car.in_hand = tt < 0.35
		await m.get_tree().physics_frame
		sc.update(1.0 / 120.0, car, null, false)
		cur2 = maxf(cur2, sc.current)
		slip2 = maxf(slip2, car.slip_deg)
	_ck(cur2 == 0.0 and sc.total == 0 and slip2 > 12.5, "越野地上漂移（侧滑最大 %.0f°）：不累计漂移分（%.0f）" % [slip2, cur2])
	sc.reset()
	car.in_throttle = 0.0
	car.in_steer = 0.0
	car.in_hand = false

# ------------------------------------------------------------------ 复位 / 出界 / 落水 / 掉落 / 翻车（规格14 §1.6 / §1.7），富士
static func _start_race(mi: int) -> void:
	m.load_map(mi)
	m.goto_menu()
	Save.mode = 0
	await _frames(3)
	m.start_race(false)
	var n := 0
	while not m.playing() and n < 120 * 6:
		await m.get_tree().physics_frame
		n += 1
	var sc: Score = m.score
	sc.laps_total = 3
	await _frames(3)

# 摆到门 g 前 back 米（线门沿 d 往回；点区在 r 外），车头朝门、车速 v，贴地
static func _put_before(g: int, back: float, v: float) -> void:
	var car: Car = m.car
	var sc: Score = m.score
	var cp := sc.race.cp
	var d := Vector3(cp.gd[g].x, 0.0, cp.gd[g].y)
	var p := cp.gp[g] - d * ((cp.gr[g] if cp.is_zone(g) else 0.0) + back)
	p.y = m._ground_y(p, 8.0, 30.0)
	car.teleport(p + Vector3(0, 0.1, 0), atan2(d.z, d.x), d * v)

# 开过门 g：摆到门前 6 米、12 m/s 开过去，等到过门（最多 2 秒）
static func _cross(g: int) -> bool:
	var car: Car = m.car
	var sc: Score = m.score
	var e0 := sc.race.events
	_put_before(g, 6.0, 12.0)
	for i in 240:
		car.in_throttle = 0.3
		car.in_brake = 0.0
		car.in_steer = 0.0
		car.in_hand = false
		await m.get_tree().physics_frame
		if sc.race.events > e0:
			car.in_throttle = 0.0
			return true
	car.in_throttle = 0.0
	return false

static func _stop() -> void:
	var car: Car = m.car
	for i in 60:
		var vf := car.linear_velocity.dot(car.global_transform.basis.x)
		car.in_throttle = 0.0
		car.in_steer = 0.0
		car.in_hand = false
		car.in_brake = 1.0 if vf > 1.0 else 0.0
		await m.get_tree().physics_frame
	car.in_brake = 0.0

# 竞速复位后（规格15 §3）：车在 main.reset_s 的赛道点上（横向不超过 4 m）、车头沿赛道、车速 ~0
static func _on_track() -> bool:
	var car: Car = m.car
	var tr: Track = (m.world as World).track
	if float(m.reset_s) < 0.0:
		return false
	tr.query(car.global_position, -1)
	var dy := absf(wrapf(car.heading() - tr.yaw_s(m.reset_s), -PI, PI))
	return absf(tr.ds(tr.q_s, m.reset_s)) < 1.5 and absf(tr.q_lat) < 4.3 and dy < 0.12 and car.speed < 1.5

# 路线引导（规格15 §4，route_guide.gd）：星汐湾（GameData 标了 guide）竞速里车前路面上画箭头（≥ 8 个）；
# 摆到离中线 80 m 的地方停 3.5 秒 → 偏离计时 > 3 秒（HUD“偏离赛道”横幅用）、箭头淡出；回到路上清零。富士（没标）一个都不画
static func _route_guide() -> void:
	await _start_race(GameData.map_index("HoshishioBay"))
	var car: Car = m.car
	var rgd: RouteGuide = m.route_guide
	var tr: Track = (m.world as World).track
	await _frames(90)
	var n_on := rgd.shown if rgd != null else -1
	tr.query(car.global_position, -1)
	var s0 := tr.q_s
	# 找一处离所有路段都远（最近的样条点横向 > 70 m）的地方
	var far := Vector3.INF
	for k in 24:
		for side in [1.0, -1.0]:
			var ss := fposmod(s0 + float(k) * 40.0, tr.length)
			var pt := tr.point(ss, float(side) * 80.0)
			tr.query(pt, -1)
			if absf(tr.q_lat) > 70.0:
				far = pt
				break
		if far != Vector3.INF:
			break
	var off_t := -1.0
	var n_off := -1
	if far != Vector3.INF and rgd != null:
		for i in 420:
			car.teleport(far + Vector3(0, 2.0, 0), 0.0, Vector3.ZERO)
			await m.get_tree().physics_frame
		off_t = rgd.off_t
		n_off = rgd.shown
	var p_back := tr.point(s0, 0.0)
	p_back.y = m._ground_y(p_back, 8.0, 30.0)
	car.teleport(p_back + Vector3(0, 0.1, 0), tr.yaw_s(s0))
	await _frames(5)
	var off_back := rgd.off_t if rgd != null else -1.0
	_ck(rgd != null and rgd.on and n_on >= 8 and far != Vector3.INF and off_t > 3.0 and n_off == 0 and off_back == 0.0,
		"星汐湾路线引导：车前路面上 %d 个箭头（要 ≥ 8）；离路 80 m 停 3.5 秒后偏离计时 %.2f 秒（要 > 3）、箭头 %d 个（要 0）；回到路上计时 %.2f" % [n_on, off_t, n_off, off_back])
	await _start_race(GameData.map_index("FujiSakura"))
	await _frames(90)
	_ck(rgd != null and not rgd.on and rgd.shown == 0, "富士（没标 guide）：不画路线箭头（%d 个）" % [rgd.shown if rgd != null else -1])

# ------------------------------------------------------------------ 撞断树（规格15 §5，tree_break.gd；同 UE RaceTest 的 trees 组）
# 富士竞速：先查障碍表和树的数据对得上（写了树种的圆柱抽样 ≥ 90 % 对上 trees.bin 里同种的树）；
# 赛道边找一棵能断的树，从赛道中心那边正对着开过去（起点在树前 7 m，路上平、没有墙和别的障碍）：
# 80 km/h、半油门撞上：要断（碰撞体撤掉、树藏起来、开始倒、有碎屑），车速只掉 0.5–14 km/h、0.3 秒后还有 > 50 km/h、车开到树后 > 2 m；
# 放回发车位：全部长回来；10 km/h 慢慢撞同一棵：不断、车停在树前；60 km/h 撞樱花：不断（同 FH6）、车被挡在树前
static func _trees() -> void:
	await _start_race(GameData.map_index("FujiSakura"))
	var car: Car = m.car
	var tb: TreeBreak = m.trees
	var pool: ObstaclePool = m.obstacles
	var w: World = m.world
	if tb == null or pool == null or not pool.ok:
		_ck(false, "撞断树：没有 TreeBreak 或富士的障碍表")
		return
	var nc := pool.cyl.size() / 6
	var named := 0
	var matched := 0
	for i in range(0, nc, maxi(1, nc / 3000)):
		var kn := pool.cyl_kind(i)
		if kn == "" or TreeBreak.kind_class(kn) == 1 or GameData.TREE_ORDER.find(kn) < 0:
			continue
		named += 1
		tb.classify(i)
		if tb.tree_of[i] >= 0:
			matched += 1
	_ck(named > 100 and matched >= named * 0.9, "富士障碍表写了树种的圆柱（抽样）%d 个，对上 trees.bin 里同种的树 %d 个（要 ≥ 90 %%）" % [named, matched])
	var hz := float(Engine.physics_ticks_per_second)
	var run := _tree_run(3, 7.0)
	_ck(not run.is_empty(), "富士赛道边找到能开过去撞的（能断的）树：圆柱 %d" % [int(run[0]) if not run.is_empty() else -1])
	if run.is_empty():
		return
	var ci: int = run[0]
	var dir: Vector3 = run[2]
	var base := Vector3(pool.cyl[ci * 6], pool.cyl[ci * 6 + 2], pool.cyl[ci * 6 + 1])
	var rc := pool.cyl[ci * 6 + 3]
	var b0 := tb.broken_n
	car.locked = false
	car.teleport((run[1] as Vector3) + Vector3(0, 0.1, 0), atan2(dir.z, dir.x), dir * (80.0 / 3.6))
	var loss := -1.0
	var v_before := 80.0
	var v_after := -1.0
	var k_hit := -1
	var past := -1e9
	var prev_v := 80.0
	for k in int(1.6 * hz):
		car.in_throttle = 0.5
		car.in_brake = 0.0
		car.in_steer = 0.0
		car.in_hand = false
		await m.get_tree().physics_frame
		var v := Vector2(car.linear_velocity.x, car.linear_velocity.z).length() * 3.6
		if loss < 0.0 and tb.broken_n > b0:
			loss = tb.last_loss_kmh
			v_before = prev_v
			k_hit = k
		prev_v = v
		if k_hit >= 0 and v_after < 0.0 and k - k_hit >= int(0.3 * hz):
			v_after = v
		past = maxf(past, (car.global_position - base).dot(dir))
	var t := tb.tree_of[ci]
	var hid := t >= 0 and w.tree_hidden.has(t)
	_ck(pool.broken.has(ci) and hid and tb.falling_now() >= 1 and tb.debris_now() > 0 and past > 2.0,
		"80 km/h 撞赛道边的树（圆柱 %d，粗 %.2f m，%s）：断了 %s、树藏起来 %s、倒着的树 %d 棵、碎屑 %d 片；车开到树后 %.1f m"
		% [ci, rc * 2.0, pool.cyl_kind(ci) if pool.cyl_kind(ci) != "" else "?", pool.broken.has(ci), hid, tb.falling_now(), tb.debris_now(), past])
	_ck(loss >= 0.5 and loss <= TreeBreak.LOSS_MAX_KMH + 0.01 and v_after > 50.0,
		"撞之前 %.1f km/h，撞树掉了 %.1f km/h（要 0.5–%.0f），0.3 秒后 %.1f km/h" % [v_before, loss, TreeBreak.LOSS_MAX_KMH, v_after])
	car.in_throttle = 0.0
	await _stop()
	m.place_at_start()
	await _frames(2)
	_ck(not pool.broken.has(ci) and not (t >= 0 and w.tree_hidden.has(t)) and tb.falling_now() == 0 and tb.broken_at.is_empty(),
		"放回发车位：撞断的树全部长回来、倒着的树收掉")
	# 10 km/h 慢慢撞同一棵：撞不断，车停在树前
	var at := base - dir * (3.4 + rc)
	var zy := _gy(at, base.y)
	at.y = zy if not is_nan(zy) else base.y
	car.teleport(at + Vector3(0, 0.1, 0), atan2(dir.z, dir.x), dir * (10.0 / 3.6))
	b0 = tb.broken_n
	var maxv := 0.0
	for k in int(2.0 * hz):
		var v := Vector2(car.linear_velocity.x, car.linear_velocity.z).length() * 3.6
		car.in_throttle = 0.25 if v < 9.0 else 0.0
		car.in_steer = 0.0
		await m.get_tree().physics_frame
		maxv = maxf(maxv, v)
	var past2 := (car.global_position - base).dot(dir)
	_ck(not pool.broken.has(ci) and tb.broken_n == b0 and past2 < -1.0,
		"10 km/h 撞同一棵（最高 %.1f km/h，门槛 %.0f）：没断、车停在树前 %.1f m" % [maxv, TreeBreak.BREAK_KMH, -past2])
	car.in_throttle = 0.0
	# 60 km/h 撞樱花：撞不断
	var run2 := _tree_run(2, 7.0)
	if run2.is_empty():
		print("  skip 富士赛道边没有能开过去撞的樱花")
	else:
		var cj: int = run2[0]
		var d2: Vector3 = run2[2]
		var base2 := Vector3(pool.cyl[cj * 6], pool.cyl[cj * 6 + 2], pool.cyl[cj * 6 + 1])
		b0 = tb.broken_n
		car.teleport((run2[1] as Vector3) + Vector3(0, 0.1, 0), atan2(d2.z, d2.x), d2 * (60.0 / 3.6))
		for k in int(1.6 * hz):
			car.in_throttle = 0.3
			car.in_steer = 0.0
			await m.get_tree().physics_frame
		var p3 := (car.global_position - base2).dot(d2)
		var t2 := tb.tree_of[cj]
		_ck(not pool.broken.has(cj) and not (t2 >= 0 and w.tree_hidden.has(t2)) and tb.broken_n == b0 and p3 < -1.0,
			"60 km/h 撞樱花（圆柱 %d，%s）：没断（同 FH6，樱花撞不断）、车被挡在树前 %.1f m" % [cj, GameData.TREE_ORDER[int(w.tree_data[t2 * 8 + 5])] if t2 >= 0 else "?", -p3])
	car.in_throttle = 0.0
	await _stop()
	tb.restore_all()

# 赛道边找一棵分类为 want（3 能断 / 2 不能断、要对得上树）的树，能从赛道中心那边正对着开过去（同 UE FindTreeRun）：
# 赛道每 20 m、两侧 14 m 处 9 m 内最近的；起点在树前 back 米、在比赛区域里；车后 3 m 到树后 9 m 每米量一次地面（跟两头连线差 < 0.5 m、坡 < 20 %，树干那段不量）；
# 车身高度三条横着的射线碰不到墙、护栏碰撞带这类东西；两侧 2.6 m 内没有别的障碍。返回 [圆柱, 起点, 方向]，找不到返回 []
static func _tree_run(want: int, back: float) -> Array:
	var pool: ObstaclePool = m.obstacles
	var w: World = m.world
	var tr: Track = w.track
	var cp: Checkpoints = (m.score as Score).race.cp
	var ss := 0.0
	while ss < tr.length:
		var p := tr.point(ss, 0.0)
		var yw := tr.yaw_s(ss)
		var rt := Vector3(-sin(yw), 0.0, cos(yw))
		ss += 20.0
		for side in [1.0, -1.0]:
			var ci := _cyl_near(p + rt * (14.0 * float(side)), 9.0, want)
			if ci < 0:
				continue
			var base := Vector3(pool.cyl[ci * 6], pool.cyl[ci * 6 + 2], pool.cyl[ci * 6 + 1])
			var rc := pool.cyl[ci * 6 + 3]
			var a := Vector3(base.x - p.x, 0.0, base.z - p.z)
			if a.length() < 0.5:
				continue
			a = a.normalized()
			var start := base - a * back
			if cp != null and cp.out_m(start) > 0.0:
				continue
			var from := start - a * 3.0
			var to := base + a * 9.0
			var ln := Vector2(to.x - from.x, to.z - from.z).length()
			var z0 := _gy(from, base.y)
			var z1 := _gy(to, base.y)
			if is_nan(z0) or is_nan(z1) or absf(z1 - z0) > ln * 0.2:
				continue
			var flat := true
			for di in range(1, int(ln)):
				var q := from + a * float(di)
				if Vector2(q.x - base.x, q.z - base.z).length() < rc + 0.4:
					continue
				var zq := _gy(q, base.y)
				if is_nan(zq) or absf(zq - lerpf(z0, z1, float(di) / ln)) > 0.5:
					flat = false
					break
			if not flat or absf(lerpf(z0, z1, (back + 3.0) / ln) - base.y) > 1.5:
				continue
			if pool.count_near(from, to, 2.6, ci) > 0:
				continue
			if not _clear_path(from, base, a, rc, z0, z1, ln):
				continue
			var zs := _gy(start, base.y)
			return [ci, Vector3(start.x, zs if not is_nan(zs) else base.y, start.z), a]
	return []

# 离 p 最近（水平，maxd 内）、分类 = want 的圆柱（want = 2 时还要对得上树：樱花，不是对不上实例的“硬的树”）
static func _cyl_near(p: Vector3, maxd: float, want: int) -> int:
	var tb: TreeBreak = m.trees
	var pool: ObstaclePool = m.obstacles
	var best := maxd
	var hit := -1
	for gx in range(floori((p.x - maxd) / ObstaclePool.CELL), floori((p.x + maxd) / ObstaclePool.CELL) + 1):
		for gz in range(floori((p.z - maxd) / ObstaclePool.CELL), floori((p.z + maxd) / ObstaclePool.CELL) + 1):
			var cell: Variant = pool._grid.get(Vector2i(gx, gz))
			if cell == null:
				continue
			for x in cell:
				var i: int = x
				if i < 0 or pool.broken.has(i):
					continue
				var d := Vector2(pool.cyl[i * 6] - p.x, pool.cyl[i * 6 + 1] - p.z).length()
				if d >= best or tb.classify(i) != want or (want == 2 and tb.tree_of[i] < 0):
					continue
				best = d
				hit = i
	return hit

# 往下打射线找地面（yref 上 20 m 到下 40 m；不算车；打不到返回 NAN）
static func _gy(p: Vector3, yref: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, yref + 20.0, p.z), Vector3(p.x, yref - 40.0, p.z), 1)
	q.exclude = [(m.car as Car).get_rid()]
	var h := (m.world as World).get_world_3d().direct_space_state.intersect_ray(q)
	return (h["position"] as Vector3).y if not h.is_empty() else NAN

# 车身高度（地面上 0.6 m）、车身中线和两侧 ±1 m 三条横着的射线：起点后 3 m → 树干前、树干后 → 树后 9 m 都碰不到东西（碰撞池的障碍另查，这里不算）
static func _clear_path(from: Vector3, base: Vector3, a: Vector3, rc: float, z0: float, z1: float, ln: float) -> bool:
	var space := (m.world as World).get_world_3d().direct_space_state
	var rt := Vector3(-a.z, 0.0, a.x)
	var ex: Array[RID] = [(m.car as Car).get_rid(), (m.obstacles as ObstaclePool)._body.get_rid()]
	var dt := Vector2(base.x - from.x, base.z - from.z).length()
	for off in [-1.0, 0.0, 1.0]:
		for sg in [[0.0, dt - rc - 0.05], [dt + rc + 0.3, ln]]:
			var d0: float = sg[0]
			var d1: float = sg[1]
			if d1 <= d0:
				continue
			var p0 := from + a * d0 + rt * float(off)
			var p1 := from + a * d1 + rt * float(off)
			p0.y = lerpf(z0, z1, d0 / ln) + 0.6
			p1.y = lerpf(z0, z1, d1 / ln) + 0.6
			var q := PhysicsRayQueryParameters3D.create(p0, p1, 1)
			q.exclude = ex
			if not space.intersect_ray(q).is_empty():
				return false
	return true

static func _resets() -> void:
	var mi := GameData.map_index("FujiSakura")
	await _start_race(mi)
	var car: Car = m.car
	var sc: Score = m.score
	var rg := sc.race
	var cp := rg.cp
	_ck(rg.on and not rg.started and m.playing(), "单机竞速（laps_total 3）：检查点开着、还没出发")
	# 还没出发：R 回发车位
	var p0: Vector3 = car.global_position
	car.teleport(p0 + Vector3(5, 0, 5), car.heading())
	await _frames(3)
	m._on_action("reset")
	await _frames(3)
	var s: Array = (m.world as World).meta["start"]
	_ck(not rg.started and car.global_position.distance_to(Vector3(float(s[0]), float(s[1]), float(s[2]))) < 1.0, "还没出发时按复位：回发车位")
	# 过门 0 出发；开到别处（路边 3 m）按 R：回离车最近的赛道点（规格15 §3：横向保留、朝赛道、车速 0），进度不变，最后过的门还是 0
	var ok: bool = await _cross(0)
	await _stop()
	var tr: Track = (m.world as World).track
	var mid := cp.prog_to_s(cp.R[0] + cp.seg[0] * 0.4)
	var q := tr.point(mid, 3.0)
	q.y = m._ground_y(q, 8.0, 30.0)
	car.teleport(q + Vector3(0, 0.1, 0), 0.0, Vector3(20, 0, 0))
	await _frames(5)
	var lp0 := rg.progress(1)
	m._on_action("reset")
	await _frames(4)
	_ck(ok and rg.started and rg.last == 0 and _on_track() and absf(tr.ds(m.reset_s, mid)) < 6.0 and absf(rg.progress(1) - lp0) < 1.0,
		"出发后在路边按复位：回最近的赛道点（离摆的地方 %.1f m，车速 %.1f），进度不变（%.1f → %.1f），最后过的门还是 0" % [tr.ds(m.reset_s, mid), car.speed, lp0, rg.progress(1)])
	# 错过检查点（规格15 §3）：车摆到门 1 后面 90 m 的赛道上，判出错过后按 R → 放回门 1 前 30 m（main.MISS_BACK_M），门状态和进度不变
	var s_miss := fposmod(cp.gs[1] + RaceGates.MISS_M + 30.0, cp.L)
	car.teleport(tr.point(s_miss, 0.0) + Vector3(0, 0.1, 0), tr.yaw_s(s_miss))
	await _frames(10)
	var missed := rg.miss
	lp0 = rg.progress(1)
	m._on_action("reset")
	await _frames(4)
	var back := tr.ds(cp.gs[1], m.reset_s)
	var zone_d := 99.0
	if cp.gzone[1] == 1:
		zone_d = Vector2(car.global_position.x - cp.gp[1].x, car.global_position.z - cp.gp[1].z).length() - cp.gr[1]
	_ck(missed and not rg.miss and rg.last == 0 and rg.next == 1 and _on_track() and back > 29.0 and back < 250.0 and zone_d > 5.0 and absf(rg.progress(1) - lp0) < 1.0,
		"错过门 1（摆到门后 %.0f m，判出错过 %s）按复位：放回门前 %.0f m（点区时在圈外 %.0f m），下一个门还是 1，进度不变（%.1f → %.1f）" % [RaceGates.MISS_M + 30.0, missed, back, zone_d, lp0, rg.progress(1)])
	# 碰到折返点（门 1 …）后按 R：回最近的赛道点
	var all_ok := true
	for g in range(1, cp.k):
		var okg: bool = await _cross(g)
		all_ok = all_ok and okg
	await _stop()
	lp0 = rg.progress(1)
	m._on_action("reset")
	await _frames(4)
	var lastg := cp.k - 1
	_ck(all_ok and rg.last == lastg and rg.next == 0 and _on_track() and absf(rg.progress(1) - lp0) < 1.0,
		"过了门 1…%d 后按复位：回最近的赛道点，最后过的门还是 %d（下一个门是门 0），进度不变（%.1f → %.1f）" % [lastg, lastg, lp0, rg.progress(1)])
	# 离开路面开到别的路段（路边 35 m、沿赛道往前 400 m）再按 R：最近点比锚往前超过 60 m → 放回锚（最后一次在路附近的地方，规格15 §3）
	var s_anchor: float = sc.road_s
	var s_far := fposmod(s_anchor + 400.0, tr.length)
	var placed := false
	for side in [1.0, -1.0]:
		var fp := tr.point(s_far, 35.0 * side)
		fp.y = m._ground_y(fp, 80.0, 160.0)
		if cp.out_m(fp) > 0.0 or (cp.has_water and fp.y < cp.water_y + 1.0):
			continue
		tr.query(fp, -1)
		if absf(tr.ds(tr.q_s, s_far)) > 15.0 or absf(tr.q_lat) < 25.0:
			continue
		car.teleport(fp + Vector3(0, 0.3, 0), tr.yaw_s(s_far))
		placed = true
		break
	if placed:
		await _frames(40)
		var s_a: float = sc.road_s
		lp0 = rg.progress(1)
		m._on_action("reset")
		await _frames(4)
		_ck(absf(s_a - s_anchor) < 0.5 and _on_track() and absf(tr.ds(m.reset_s, s_anchor)) < 1.0 and rg.last == lastg and absf(rg.progress(1) - lp0) < 1.0,
			"路边 35 m、往前 400 m 按复位：放回锚（样条 %.0f m，要 %.0f m），进度不变（%.1f → %.1f）" % [m.reset_s, s_anchor, lp0, rg.progress(1)])
	else:
		print("  skip 锚：往前 400 m 的路边摆不出来（出界 / 水里 / 离别的路段更近）")
	# 锚在下一个门后面（v2.15 第二版）：车停在路上、门 0（下一个门）后 6 m（摆车不算过门），锚记在那里；再摆到锚前 400 m 的路边按 R →
	# 回锚会过门，要放到门 0 前 30 m（main.MISS_BACK_M），下一个门还是 0、进度不变（电脑版 RC4 放在门后：门没过、多开一整圈，下一圈开到门前进度猛涨被判“进度异常”）
	if rg.next == 0 and cp.gzone[0] == 0:
		var s_g := fposmod(cp.gs[0] + 6.0, cp.L)
		car.teleport(tr.point(s_g, 0.0) + Vector3(0, 0.1, 0), tr.yaw_s(s_g))
		await _frames(40)
		var s_g_a: float = sc.road_s
		var anchor_ok := absf(tr.ds(s_g_a, s_g)) < 3.0 and rg.next == 0 and not rg.miss
		var s_g_far := fposmod(s_g_a + 400.0, tr.length)
		var placed_g := false
		for side in [1.0, -1.0]:
			var fp := tr.point(s_g_far, 35.0 * side)
			fp.y = m._ground_y(fp, 80.0, 160.0)
			if cp.out_m(fp) > 0.0 or (cp.has_water and fp.y < cp.water_y + 1.0):
				continue
			tr.query(fp, -1)
			if absf(tr.ds(tr.q_s, s_g_far)) > 15.0 or absf(tr.q_lat) < 25.0:
				continue
			car.teleport(fp + Vector3(0, 0.3, 0), tr.yaw_s(s_g_far))
			placed_g = true
			break
		if placed_g:
			await _frames(40)
			lp0 = rg.progress(1)
			m._on_action("reset")
			await _frames(4)
			var want := fposmod(cp.gs[0] - 30.0, cp.L)
			_ck(anchor_ok and _on_track() and absf(tr.ds(m.reset_s, want)) < 1.0 and rg.next == 0 and rg.last == lastg and absf(rg.progress(1) - lp0) < 1.0,
				"锚在门 0 后 6 m（锚 %.0f m，要 %.0f m）、路边 35 m 往前 400 m 按复位：放到门 0 前 %.0f m（样条 %.0f m，要 %.0f m），下一个门 %d，进度不变（%.1f → %.1f）" % [s_g_a, s_g, tr.ds(cp.gs[0], m.reset_s), m.reset_s, want, rg.next, lp0, rg.progress(1)])
		else:
			print("  skip 锚在门后：往前 400 m 的路边摆不出来（出界 / 水里 / 离别的路段更近）")
	else:
		print("  skip 锚在门后：下一个门不是线门 0（next %d）" % rg.next)
	# 下面的自动复位：测试脚本直接控车（external）时平时不自动复位，这里打开
	m.area_force = true
	var area: RaceArea = m.area
	# 出界：区域外 10 m 的测试平台上，5 秒倒计时到 0 复位回门；回到区域里就取消
	var a0: Vector2 = cp.area[0]
	var a1: Vector2 = cp.area[1]
	var ax := maxf(a0.x, a1.x)
	var ctr := Vector2(0.0, 0.0)
	for v in cp.area:
		ctr += v
	ctr /= float(cp.area.size())
	var oy := _pad_top(60.0, [Vector2(ax + 10.0, ctr.y), Vector2(ax - 30.0, ctr.y)])
	_plate("OutPad", Vector3(ax, oy - 1.0, ctr.y), Vector3(120.0, 2.0, 40.0), false)
	await _frames(2)
	var n_out := int(area.resets.get("out", 0))
	car.teleport(Vector3(ax + 10.0, oy + 0.1, ctr.y), 0.0)
	await _frames(int(2.0 * 120.0))
	var left2 := area.out_left()
	car.teleport(Vector3(ax - 30.0, oy + 0.1, ctr.y), 0.0)
	await _frames(int(0.5 * 120.0))
	var cancel_ok := area.out_left() < 0.0 and int(area.resets.get("out", 0)) == n_out
	car.teleport(Vector3(ax + 10.0, oy + 0.1, ctr.y), 0.0)
	var t_out := -1.0
	for k in int(7.0 * 120.0):
		await m.get_tree().physics_frame
		if int(area.resets.get("out", 0)) > n_out:
			t_out = float(k + 1) / 120.0
			break
	await _frames(3)
	_ck(left2 > 2.8 and left2 < 3.2 and cancel_ok and t_out > 4.9 and t_out < 5.2 and _on_track() and rg.last == lastg, "出界：区域外 2 秒时倒计时还剩 %.1f 秒，回到区域里取消 %s，再出去 %.2f 秒后复位回最近的赛道点（门状态不变）" % [left2, cancel_ok, t_out])
	# 越出区域超过 hard_m：立即复位
	var hy := _pad_top(60.0, [Vector2(ax + cp.hard_m + 20.0, ctr.y)])
	_plate("HardPad", Vector3(ax + cp.hard_m + 40.0, hy - 1.0, ctr.y), Vector3(60.0, 2.0, 40.0), false)
	await _frames(2)
	var n_hard := int(area.resets.get("hard", 0))
	car.teleport(Vector3(ax + cp.hard_m + 20.0, hy + 0.1, ctr.y), 0.0)
	var t_h := -1
	for k in 30:
		await m.get_tree().physics_frame
		if int(area.resets.get("hard", 0)) > n_hard:
			t_h = k + 1
			break
	await _frames(3)
	_ck(t_h > 0 and t_h <= 3 and _on_track() and rg.last == lastg, "越出区域 %.0f m（hard_m %.0f）：%d 个物理帧内复位回最近的赛道点" % [cp.hard_m + 20.0, cp.hard_m, t_h])
	# 落水：水面下 3 m 的测试平台上，车中心比水面低 0.5 m 以上连续 1 秒复位；在水里有水的阻力
	if cp.has_water:
		# 有地形（素材那一路的 World.terrain_height）时直接放在区域里最深的水底（地形就是湖底）；没有地形时用水面下 3 m 的测试平台
		var wp := _lake_point(cp)
		if not wp.is_finite():
			wp = Vector3(ctr.x, cp.water_y - 3.0, ctr.y)
			_plate("LakeBed", wp - Vector3(0, 1.0, 0), Vector3(400.0, 2.0, 60.0), false)
			wp.x -= 150.0
		await _frames(2)
		var n_w := int(area.resets.get("water", 0))
		car.teleport(wp + Vector3(0.0, 0.1, 0.0), 0.0, Vector3(30.0, 0.0, 0.0))
		await _frames(3)
		var v0 := car.speed
		await _frames(30)
		var dv := (v0 - car.speed) / 0.25
		var t_w := -1.0
		for k in int(2.0 * 120.0):
			await m.get_tree().physics_frame
			if int(area.resets.get("water", 0)) > n_w:
				t_w = float(k + 34) / 120.0
				break
		await _frames(3)
		_ck(dv > 3.0 + 0.02 * 20.0 * 20.0 and t_w > 0.95 and t_w < 1.25 and _on_track() and rg.last == lastg, "落水：水面下 3 m，水的阻力减速 %.1f m/s²（30 m/s 起），%.2f 秒后复位回最近的赛道点" % [dv, t_w])
	# 掉落：低于 floor_z 立即复位
	var n_f := int(area.resets.get("fall", 0))
	car.teleport(Vector3(ctr.x, cp.floor_y - 5.0, ctr.y), 0.0)
	await _frames(3)
	_ck(int(area.resets.get("fall", 0)) > n_f and _on_track() and rg.last == lastg, "掉落：低于 floor_z（%.1f）立即复位回最近的赛道点" % cp.floor_y)
	m.area_force = false
	# 翻车 2.2 秒：自动复位回门（main 只在玩家开车时判，这一段让 main 照常处理：external 关掉）
	var fy := _pad_top(301.0, [ctr])
	_plate("FlipPad", Vector3(ctr.x, fy - 1.0, ctr.y), Vector3(60.0, 2.0, 60.0), false)
	await _frames(2)
	car.teleport(Vector3(ctr.x, fy + 0.5, ctr.y), 0.0)
	await _frames(3)
	car.global_transform = Transform3D(Basis(Vector3(1, 0, 0), PI), Vector3(ctr.x, fy + 2.0, ctr.y))
	var tp0 := car.teleports
	m.external = false
	var t_f := -1.0
	for k in int(5.0 * 120.0):
		await m.get_tree().physics_frame
		if car.teleports > tp0:
			t_f = float(k + 1) / 120.0
			break
	await _frames(3)
	m.external = true
	_ck(t_f > 2.0 and t_f < 3.5 and _on_track() and rg.last == lastg, "翻车：车顶着地 %.2f 秒后自动复位回最近的赛道点" % t_f)
	# 跑完一圈：过门 0 = 完成一圈（这一圈超过 15 秒才算）
	var lap0 := sc.lap
	while sc.lap_t < 15.5:
		await m.get_tree().physics_frame
	var ok2: bool = await _cross(0)
	_ck(ok2 and sc.lap == lap0 + 1 and rg.next == 1, "过完门 1…%d 再过门 0：完成一圈（第 %d 圈）" % [lastg, sc.lap])
	# 小地图：车开出赛道包围盒时整张缩小（车点不出圈）
	(m.ui as Ui).screen = "play"
	car.teleport(Vector3(ax - 5.0, _pad_top(400.0, [Vector2(ax - 5.0, ctr.y)]) + 5.0, ctr.y), 0.0)
	for k in 6:
		await m.get_tree().process_frame
	_ck((m.ui as Ui)._mm_zoom < 1.0, "小地图：车在离赛道很远的地方，地图缩小到 %.2f 倍（车点不出圈）" % (m.ui as Ui)._mm_zoom)   # ui.gd 用 v214-ui 的，变量叫 _mm_zoom
	m.goto_menu()

# ------------------------------------------------------------------ 挪车（瞬移 / 时光弹 / tp_fwd / tp_back 走的 RaceGates.warp_s / warp_done，富士）
static func _warps() -> void:
	var mi := GameData.map_index("FujiSakura")
	await _start_race(mi)
	var car: Car = m.car
	var sc: Score = m.score
	var rg := sc.race
	var cp := rg.cp
	var tr: Track = (m.world as World).track
	await _cross(0)
	await _stop()
	# 已出发、在第 0 段中间（u ≈ 门 1 前 300 m）：往前 400 m 越过门 1 → 门 1 记为已过；往回 600 m 退到门 1 之前 → 从门 1 重新算
	var u1 := cp.gu[1]
	var s_a := cp.gs[0] + u1 - 300.0
	Chaos._race_sync(m, s_a)
	var s_new := rg.warp_s(400.0)
	_ck(absf(tr.ds(s_new, s_a) - 400.0) < 2.0, "往前挪：从进度换成的样条位置 +400 m（%.0f → %.0f）" % [s_a, s_new])
	var p := tr.point(s_new, 0.0)
	car.teleport(p + Vector3(0, 0.3, 0), tr.yaw_s(s_new))
	rg.warp_done(s_new, car.global_position, car.teleports)
	var fwd_ok := rg.last == 1 and rg.next == (2 % cp.k)
	var s_b := rg.warp_s(-600.0)
	p = tr.point(s_b, 0.0)
	car.teleport(p + Vector3(0, 0.3, 0), tr.yaw_s(s_b))
	rg.warp_done(s_b, car.global_position, car.teleports)
	_ck(fwd_ok and rg.last == 0 and rg.next == 1, "往前越过门 1 记为已过（%s）；往回退到门 1 之前从门 1 重新算（最后过的门 %d）" % [fwd_ok, rg.last])
	# 不跨门 0：离门 0 前 50 m 往前 200 m → 停在门 0 前 30 m；门 0 后 20 m 往回 200 m → 不动（往后最远门 0 后 30 m）
	Chaos._race_sync(m, cp.gs[0] - 50.0)
	var s_c := rg.warp_s(200.0)
	Chaos._race_sync(m, cp.gs[0] + 20.0)
	var s_d := rg.warp_s(-200.0)
	Chaos._race_sync(m, cp.gs[0] + 80.0)
	var s_e := rg.warp_s(-200.0)
	_ck(absf(tr.ds(cp.gs[0], s_c) - 30.0) < 1.0 and absf(tr.ds(s_d, cp.gs[0]) - 20.0) < 1.0 and absf(tr.ds(s_e, cp.gs[0]) - 30.0) < 1.0,
		"挪车不跨门 0：门前 50 m 往前 → 门前 %.1f m；门后 20 m 往回 → 门后 %.1f m（不动）；门后 80 m 往回 → 门后 %.1f m" % [tr.ds(cp.gs[0], s_c), tr.ds(s_d, cp.gs[0]), tr.ds(s_e, cp.gs[0])])
	# 挪车后进度接着算（§1.5）：进度 = 新样条位置换算的进度（WARP_KEEP_PROGRESS 为假时是规格最初的写法：回到 R_k）
	Chaos._race_sync(m, s_a)
	var s_f := rg.warp_s(100.0)
	p = tr.point(s_f, 0.0)
	car.teleport(p + Vector3(0, 0.3, 0), tr.yaw_s(s_f))
	rg.warp_done(s_f, car.global_position, car.teleports)
	var pr := sc.progress_m(tr)
	var want := cp.s_to_prog(s_f, sc.lap) if RaceGates.WARP_KEEP_PROGRESS else float(sc.lap - 1) * cp.route_m + cp.R[rg.last]
	_ck(absf(pr - want) < 1.0 and sc.lap == 1, "挪车后的进度 %.1f（要 %.1f），圈数不变" % [pr, want])
	# 人间大炮 / 跳伞的空中修正朝“车 → 下一个门中心”（竞速有门时）
	var cw: ChaosWorld = (m.chaos as Chaos)._cw
	var dir := cw._aim_dir(tr)
	var to := cp.gp[rg.next] - car.global_position
	to.y = 0.0
	_ck(cw._aim_gate and dir.dot(to.normalized()) > 0.999, "人间大炮 / 跳伞空中修正：朝下一个门中心（夹角 %.2f°）" % rad_to_deg(acos(clampf(dir.dot(to.normalized()), -1.0, 1.0))))
	m.goto_menu()

# ------------------------------------------------------------------ 碰撞池（规格14 §2.2）：60 m 内才有碰撞体，撞上去走撞墙结算
static func _obstacles() -> void:
	m.load_map(GameData.map_index("TrainingPark"))
	m.goto_menu()
	var car: Car = m.car
	_plate("RoadStrip", Vector3(3000.0, 499.0, 0.0), Vector3(10000.0, 2.0, 80.0), true)
	var pool := ObstaclePool.new()
	(m.world as World).add_child(pool)
	pool.map_id = "Test"
	# UE 坐标（x, y = Godot z, z0 = 底面高度）：车前 60 m 一根圆柱、再远 300 m 一个长方体
	pool.load_data({"version": 1, "cyl": [[-1700.0, 0.0, 500.0, 0.6, 3.0]], "box": [[-1400.0, 0.0, 500.0, 2.0, 2.0, 1.5, 30.0]]})
	car.set_car(0, 0)
	car.locked = false
	car.teleport(Vector3(-1760.0, 500.1, 0.0), 0.0, Vector3(20.0, 0.0, 0.0))
	await _frames(2)
	pool.refresh(car.global_position)
	var n1 := pool.active_n
	var v0 := car.speed
	var imp0 := car.wall_impacts
	var vmin := 99.0
	for k in 600:
		car.in_throttle = 0.4
		car.in_steer = 0.0
		await m.get_tree().physics_frame
		pool.tick(car.global_position)
		if car.global_position.x > -1712.0:
			vmin = minf(vmin, car.speed)
	_ck(n1 == 1 and pool.ok and car.wall_impacts > imp0 and vmin < v0 * 0.6,
		"碰撞池：60 m 内只开 1 个（%d），20 m/s 撞上圆柱被挡住（撞击 %d 次，最低 %.1f m/s，最后在 x %.0f）" % [n1, car.wall_impacts - imp0, vmin, car.global_position.x])
	pool.queue_free()

# ------------------------------------------------------------------ 碰撞体的墙走撞墙结算（规格14 §1.1 / §2.3：护栏碰撞带、陡坡、障碍）
# 路面板上立一条 1 m 高的竖直碰撞带（同素材那一路的护栏碰撞带：三角面、双面碰撞），100 km/h、车头偏 18° 冲上去；
# 再拆掉它、在同一位置换成虚拟边界（游乐场 bounds，走 _wall_response）同样冲一次：两次都要算撞击、扣速、失速，扣得差不多（一个口径）
static func _phys_wall() -> void:
	m.load_map(GameData.map_index("TrainingPark"))
	m.goto_menu()
	var car: Car = m.car
	_plate("RoadStrip", Vector3(3000.0, 499.0, 0.0), Vector3(10000.0, 2.0, 80.0), true)
	var band := StaticBody3D.new()
	band.name = "TestRail"
	band.collision_layer = 1
	band.collision_mask = 0
	var pm := PhysicsMaterial.new()
	pm.friction = 0.15
	band.physics_material_override = pm
	var cs := CollisionShape3D.new()
	var sh := ConcavePolygonShape3D.new()
	sh.backface_collision = true
	var a0 := Vector3(-1900.0, 500.0, 6.0)
	var a1 := Vector3(-1200.0, 500.0, 6.0)
	var up := Vector3(0.0, 1.0, 0.0)
	sh.set_faces(PackedVector3Array([a0, a1, a1 + up, a0, a1 + up, a0 + up]))
	cs.shape = sh
	band.add_child(cs)
	(m.world as World).add_child(band)
	await _frames(2)
	var v0 := 100.0 / 3.6
	var yaw := deg_to_rad(18.0)
	var res: Array = []
	for run in 2:
		if run == 1:
			band.queue_free()
			await _frames(2)
			# 同一位置的虚拟边界：车中心夹在 z ≤ 5（车半宽约 1 m，车身侧面正好到 z = 6）
			car.bounds = Rect2(-3000.0, -40.0, 6000.0, 45.0)
		car.set_car(0, 0)
		car.assist = 0
		car.locked = false
		car.teleport(Vector3(-1800.0, 500.1, 0.0), yaw, Vector3(cos(yaw), 0.0, sin(yaw)) * v0)
		var imp0 := car.wall_impacts
		var hit_k := -1
		var vmin := v0
		var stun := 0.0
		for k in 360:
			car.in_throttle = 0.3
			car.in_brake = 0.0
			car.in_steer = 0.0
			car.in_hand = false
			await m.get_tree().physics_frame
			if hit_k < 0 and car.wall_impacts > imp0:
				hit_k = k
			if hit_k >= 0:
				vmin = minf(vmin, car.speed)
				stun = maxf(stun, car.stun_t)
				if k - hit_k > 90:
					break
		res.append([car.wall_impacts - imp0, vmin, stun])
	car.bounds = Rect2()
	car.in_throttle = 0.0
	var ra: Array = res[0]
	var rb: Array = res[1]
	var pv := float(ra[1])
	var vv := float(rb[1])
	_ck(int(ra[0]) >= 1 and int(rb[0]) >= 1 and pv < v0 * 0.8 and vv < v0 * 0.8 and float(ra[2]) > 0.0 and absf(pv - vv) < 0.3 * vv,
		"碰撞体的墙（1 m 高护栏碰撞带）100 km/h、斜 18° 撞上：算撞击 %d 次、最低 %.0f km/h、失速 %.2f 秒；同一位置的虚拟边界：撞击 %d 次、最低 %.0f km/h、失速 %.2f 秒（扣速差不多）"
		% [int(ra[0]), pv * 3.6, float(ra[2]), int(rb[0]), vv * 3.6, float(rb[2])])
