class_name ChaosTest214
extends RefCounted
# --chaostest 的 v2.14 部分（规格14 §8.8，Chaos.run_test 调）：
# - layout：seed 123456 的风车阵（黑潮，UE 样条长 2784.923）和倾斜世界的起始方向 / 自由驾驶方向，和规格里给的对照逐项比；
#   Python 参考端（apex_lan_peer.py layout --json）打出这两样时也比（现在还没有：items-ue 那一路补，没有就跳过、不算错）；
# - 81–100 每个效果：放车、加效果（和联机同一个入口 apply_now）、量（规格14 §8.8 列的那些），到时 / clear_all 后还原由 Chaos._restore 查；
#   要两辆车的用 Chaos 的假傀儡（槽 1）和假车辆记录（test_recs）；B 段的三个（岩浆、海啸、小黄鸭）在 _case3（测试板、临时水面）；
# - box_internal：活体道具箱的内部效果 box_tag（不改当前效果；第一名是自己时车速 × tag_mul）。

const SEED := 123456
const UE_L := 2784.923
# 规格14 §8.7 85 的对照（seed 123456，黑潮 UE 样条 2784.923 米）
const REF_SWEEP_S := [296.0, 576.0, 856.0, 1136.0, 1416.0, 1696.0, 1976.0, 2256.0, 2536.0]
const REF_SWEEP_W := [1.0173, 0.7752, 1.1466, 1.0201, 0.7253, -0.8228]
const REF_SWEEP_PHI := [0.1841, 1.1213, 6.1952, 4.2808, 0.9061]
# 规格14 §8.7 81 的对照（seed 123456）
const REF_TILT_SIGN := -1.0
const REF_TILT_PHI := 1.729637

static func _p(id: String) -> Dictionary:
	return ChaosTable.find(id)["p"]

static func _msg(t: String) -> void:
	Chaos._msg = t

# ------------------------------------------------------------------ 摆法（seed 123456）
static func layout() -> String:
	var bad: Array = []
	var lay := Chaos214.sweep_layout(SEED, UE_L, _p("sweepers"))
	var ss: Array = []
	var ws: Array = []
	var phs: Array = []
	var skip := 0
	for row in lay:
		var rw: Array = row
		ss.append(snappedf(float(rw[0]), 0.001))
		ws.append(snappedf(float(rw[1]), 0.0001))
		phs.append(snappedf(float(rw[2]), 0.0001))
		if not bool(rw[3]):
			skip += 1
	var ti := Chaos214.tilt_init(SEED)
	print("[CHAOS] layout seed=%d 风车阵（KuroshioCircuit，UE 样条长 %.3f）%d 根：s %s；ω %s；φ %s；离门 0 太近跳过 %d 根" % [SEED, UE_L, lay.size(), str(ss), str(ws), str(phs), skip])
	print("[CHAOS] layout seed=%d 倾斜世界：起始 %+.0f（%s），自由驾驶方向 φ = %.6f" % [SEED, float(ti[0]), "往右" if float(ti[0]) > 0.0 else "往左", float(ti[1])])
	if lay.size() != REF_SWEEP_S.size():
		bad.append("风车根数 %d≠%d" % [lay.size(), REF_SWEEP_S.size()])
	for i in mini(lay.size(), REF_SWEEP_S.size()):
		if absf(float((lay[i] as Array)[0]) - float(REF_SWEEP_S[i])) > 0.001:
			bad.append("风车 s[%d]" % i)
	for i in mini(lay.size(), REF_SWEEP_W.size()):
		if absf(float((lay[i] as Array)[1]) - float(REF_SWEEP_W[i])) > 0.00006:
			bad.append("风车 ω[%d] %.5f≠%.4f" % [i, float((lay[i] as Array)[1]), float(REF_SWEEP_W[i])])
	for i in mini(lay.size(), REF_SWEEP_PHI.size()):
		if absf(float((lay[i] as Array)[2]) - float(REF_SWEEP_PHI[i])) > 0.00006:
			bad.append("风车 φ[%d] %.5f≠%.4f" % [i, float((lay[i] as Array)[2]), float(REF_SWEEP_PHI[i])])
	if skip != 0:
		bad.append("规格说都不跳过，跳过了 %d 根" % skip)
	if float(ti[0]) != REF_TILT_SIGN or absf(float(ti[1]) - REF_TILT_PHI) > 2e-6:
		bad.append("倾斜世界 %+.0f / %.6f≠%+.0f / %.6f" % [float(ti[0]), float(ti[1]), REF_TILT_SIGN, REF_TILT_PHI])
	var py := _python_cmp(lay, ti)
	_msg("seed %d：风车阵 9 根的 s、前 5 根 ω / φ、第 6 根 ω，倾斜世界起始方向和自由驾驶方向，和规格14 §8.7 的对照%s；%s" % [
		SEED, "逐项一样" if bad.is_empty() else "有不一样的", py])
	return "; ".join(bad)

# Python 参考端打出风车阵 / 倾斜世界时也比一遍（键 sweepers: [[s, ω, φ, 摆不摆], ...]、tilt: [起始, φ]）；还没有就跳过
static func _python_cmp(lay: Array, ti: Array) -> String:
	var peer := ProjectSettings.globalize_path("res://").path_join("../tools/net/apex_lan_peer.py").simplify_path()
	var out: Array = []
	var pyx := "python" if OS.get_name() == "Windows" else "python3"
	var code := OS.execute(pyx, [peer, "layout", "--seed", str(SEED), "--track-len", "%.6f" % UE_L, "--hw", "8.95", "--json"], out, true)
	if code != 0 or out.is_empty():
		return "Python 参考端没跑起来（退出码 %d），跳过" % code
	for line in String(out[0]).split("\n"):
		var t := line.strip_edges()
		if not t.begins_with("{"):
			continue
		var v: Variant = JSON.parse_string(t)
		if not (v is Dictionary):
			continue
		var d: Dictionary = v
		if not d.has("sweepers") and not d.has("tilt"):
			return "Python 参考端还没有风车阵 / 倾斜世界（items-ue 补），跳过"
		var nb := 0
		var ps: Array = d.get("sweepers", [])
		for i in mini(ps.size(), lay.size()):
			var a: Array = ps[i]
			var b: Array = lay[i]
			for q in 3:
				if q < a.size() and absf(float(a[q]) - float(b[q])) > 0.0006:
					nb += 1
		var pt: Array = d.get("tilt", [])
		if pt.size() >= 2 and (absf(float(pt[0]) - float(ti[0])) > 1e-9 or absf(float(pt[1]) - float(ti[1])) > 2e-6):
			nb += 1
		return "Python 参考端 %s" % ("逐项一样" if nb == 0 and ps.size() == lay.size() else "有 %d 项不一样（风车 %d / %d 根）" % [nb, ps.size(), lay.size()])
	return "Python 参考端没打出 JSON，跳过"

# ------------------------------------------------------------------ 截图那一遍（只放车、加效果、等一会儿截图，不量）
static func _shot_only(m, c: Chaos, id: String, shots: String) -> String:
	var parked := ["orbit_cam", "box_leader", "copter"]
	await Chaos._place(m, c, 0.0 if parked.has(id) else 60.0, 30.0)
	Chaos._fake_near(m)
	var who: Array = [0, 1]
	if id == "box_leader":
		who = [1]
	var ex := {"seed": SEED}
	if id == "tsunami":
		ex["s"] = snappedf(float((m.score as Score).progress_m(m.world.track)) - 25.0, 0.01)   # 浪从车后 25 米起，截图里看得到
	Chaos._apply(c, id, who, ex)
	for i in 48:
		Chaos._inputs(m.car, 0.0 if parked.has(id) else 0.3, 0.0, 0.0, id == "copter")
		await m.get_tree().physics_frame
	await Chaos._shot(m, shots, id)
	return ""

# 镜头防穿的验证截图（规格14 §8 第 9 条）：富士樱花路段的环绕镜头 2 张（从车后转过 58° / 90°，原来 58° 那张钻进了树冠），
# 银岭峠隧道（s≈4260）、雪棚（s≈4480）里环绕镜头和转播镜头各 1 张。只在截图那一遍（--chaosshots）跑，只出图、不量
static func cam_shots(m, c: Chaos, shots: String) -> void:
	var car: Car = m.car
	var c2: Chaos214 = c._c2
	for deg in [58.0, 90.0]:
		await Chaos._place(m, c, 0.0, 30.0)
		Chaos._apply(c, "orbit_cam", [0])
		await _orbit_to(m, c2, deg)
		await _cap_frozen(m, c2, shots, "cam_fuji_orbit_%d" % int(deg), deg)
		print("[CHAOS] 截图 cam_fuji_orbit_%d：半径 %.1f m，探测碰到 %d 次" % [int(deg), float(c2.stat.get("orbit_r", 0.0)), int(c2.stat.get("orbit_hit", 0))])
	c.clear_all()
	var gi := GameData.map_index("GinreiPass")
	if gi < 0:
		return
	m.load_map(gi)
	m.start_race(false)
	m.ui.touch_tip = false                 # 手机前两局的触屏说明别盖在截图上
	await Chaos._sec(m, 3.5)
	car.locked = false
	for spot in [["tunnel", 4260.0], ["shed", 4480.0]]:
		for id in ["orbit_cam", "tv_cam"]:
			c.clear_all()
			await _put_s(m, float(spot[1]))
			Chaos._apply(c, id, [0])
			if id == "orbit_cam":
				await _orbit_to(m, c2, 90.0)
			else:
				await Chaos._sec(m, 1.2)
			var nm := "cam_ginrei_%s_%s" % [spot[0], "orbit" if id == "orbit_cam" else "tv"]
			await _cap_frozen(m, c2, shots, nm, 90.0 if id == "orbit_cam" else -1.0)
			print("[CHAOS] 截图 %s：镜头 %s，车 %s，环绕半径 %.1f m、探测碰到 %d 次，转播切了 %d 次" % [nm, str((m.cam as Camera3D).global_position.snapped(Vector3.ONE * 0.1)),
				str(car.global_position.snapped(Vector3.ONE * 0.1)), float(c2.stat.get("orbit_r", 0.0)), int(c2.stat.get("orbit_hit", 0)), int(c2.stat.get("tv_cut", 0))])
	c.clear_all()

# 截图时把时间停住（Engine.time_scale = 0，同游戏暂停的做法）：软件渲染一帧要零点几秒，不停的话截下来那一刻环绕镜头又多转了几十度
# （上一轮 58° / 90° 两张几乎一样）。deg ≥ 0 时把环绕角度摆到正好从车后转过 deg 度
static func _cap_frozen(m, c2: Chaos214, shots: String, nm: String, deg := -1.0) -> void:
	# 本机裁判按“单机暂停中”看待 time_scale = 0（不然 2 秒后判“游戏速度被修改”，截图上冒提示）；referee.tick 在物理帧里，停住时不会改回去
	var rf: Referee = m.referee
	if rf != null:
		rf._paused = true
	Engine.time_scale = 0.0
	if deg >= 0.0:
		c2._vt = deg_to_rad(deg) / TAU * maxf(c2._f("rev_s", 5.0), 0.5)
	await m._cap(shots, nm, 4)
	Engine.time_scale = 1.0

# 环绕镜头从车后转过 deg 度（最多等 6 秒），车拉着手刹停着
static func _orbit_to(m, c2: Chaos214, deg: float) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 6000:
		Chaos._inputs(m.car, 0.0, 0.0, 0.0, true)        # 手刹停着（按住刹车停住后会挂倒挡往后开）
		await m.get_tree().physics_frame
		if c2.stat.has("orbit_a") and float(c2.stat["orbit_a"]) - c2._orb_a0 >= deg_to_rad(deg):
			break

# 车停到样条 s 处的路中线上（朝行进方向），镜头跟过去
static func _put_s(m, ss: float) -> void:
	var car: Car = m.car
	var tr: Track = m.world.track
	var p := tr.point(ss, 0.0)
	car.teleport(Vector3(p.x, Chaos._gy(car, p) + 0.1, p.z), tr.yaw_s(ss))
	Chaos._race_sync(m, ss)
	var cm: Variant = m.cam
	if cm is Cam:
		(cm as Cam).snap()
	await Chaos._frames(m, 3)

# 车表里这辆车的数值
static func _def(cid: String) -> Dictionary:
	return Chaos214.car_def(cid)

# 车头的水平方向 / 右方
static func _fwd(car: Car) -> Vector3:
	var f := car.global_transform.basis.x
	f.y = 0.0
	return f.normalized() if f.length() > 0.01 else Vector3.RIGHT

static func _right(car: Car) -> Vector3:
	var f := _fwd(car)
	return Vector3(-f.z, 0.0, f.x)

# 假傀儡摆到车旁：沿车头 ds 米、往右 lat 米，朝向同车，速度 vel
static func _fake_at(car: Car, ds: float, lat: float, vel: Vector3) -> void:
	var fk := Chaos._fake
	fk.global_transform = Transform3D(car.global_transform.basis, car.global_position + _fwd(car) * ds + _right(car) * lat)
	fk.vel = vel
	fk.fx = 0
	fk.visible = true

# ------------------------------------------------------------------ 81–100
static func case(m, c: Chaos, id: String, shots: String) -> String:
	var car: Car = m.car
	var tr: Track = m.world.track
	var w: World = m.world
	var c2: Chaos214 = c._c2
	_msg("")
	if shots != "":
		return await _shot_only(m, c, id, shots)
	match id:
		"tilt":
			# seed 123456：起始往左（−1）。从路面另一边（横向 +4）起步、不打方向开 3 秒，看往推力那边横移了多少
			var ti := Chaos214.tilt_init(SEED)
			var s0 := float(ti[0])
			await Chaos._place(m, c, 60.0, 30.0, -4.0 * s0)
			Chaos._apply(c, id, [0], {"seed": SEED})
			var r: Dictionary = await Chaos._run(m, 3.0, 0.25, 0.0, 0.0)
			var moved := (float(r["lat1"]) - float(r["lat0"])) * s0
			var a := c2._tilt_sign(4.8)
			var b := c2._tilt_sign(5.3)
			var d := c2._tilt_sign(5.8)
			var roll_deg := rad_to_deg(asin(clampf(float(r["roll"]), 0.0, 1.0)))
			_msg("起始 %+.0f，3 秒不打方向往推力那边横移 %.1f m（要 ≥ 3）；5 秒换边：4.8 秒 %+.2f、5.3 秒 %+.2f（过渡中）、5.8 秒 %+.2f；镜头横滚最大 %.1f°（%.0f°）" % [
				s0, moved, a, b, d, roll_deg, float(_p(id)["cam_deg"])])
			if not (moved >= 3.0 and absf(a - s0) < 0.01 and absf(d + s0) < 0.01 and absf(b) < 0.99 and roll_deg > float(_p(id)["cam_deg"]) * 0.6):
				return "倾斜世界不对"
		"underwater":
			await Chaos._place(m, c, 0.0)
			var base: float = await Chaos._hop(m)
			await Chaos._place(m, c, 0.0)
			Chaos._apply(c, id, [0])
			await Chaos._sec(m, 0.6)
			var air: float = await Chaos._hop(m)
			var fogd := w.env.fog_density
			var fog_ok := absf(fogd - log(10.0) / float(_p(id)["fog_m"])) < 0.004
			var bub := c2._bub_mm.visible_instance_count
			_msg("向上 6 m/s 滞空 %.2f 秒（平时 %.2f，要 ≥ 1.5 倍），重力 ×%.2f、下沉最快 %.0f m/s、极速 ×%.2f、加速 ×%.2f，雾密度 %.4f（%.0f 米），水下色调 %.2f，气泡 %d 个" % [
				air, base, car.gravity_scale, car.cx_sink, car.cx_top, car.cx_acc, fogd, float(_p(id)["fog_m"]), c2._water, bub])
			if not (air >= base * 1.5 and car.cx_top <= 0.78 and absf(car.gravity_scale - float(_p(id)["gravity"])) < 0.001 and car.cx_sink > 0.0 and fog_ok and c2._water > 0.9 and c2._over.visible and bub > 0):
				return "水下世界不对"
		"sweepers":
			# seed 选成有一根正好落在测试路段（起点后 120 米左右），把那一根定住（ω = 0）分别摆成横跨路面 / 和路平行
			var L := tr.length
			var off := clampf(Chaos._slen * 0.5, 40.0, 120.0)
			var sd := posmod(int(Chaos._s0 + off) - 40, 280)
			var g0 := tr.cp.gs[0] if (tr.cp != null and tr.cp.k > 0) else 0.0
			var lay := Chaos214.sweep_rows(sd, tr, _p(id), g0)      # 和效果里同一个摆法（门 0 的样条位置、no_place）
			var bi := -1
			for i in lay.size():
				var row: Array = lay[i]
				var dd := fposmod(float(row[0]) - Chaos._s0, L)
				if bool(row[3]) and dd > 25.0 and dd < Chaos._slen - 10.0:
					bi = i
					break
			if bi < 0:
				return "测试路段上没有风车（seed %d）" % sd
			var dsb := fposmod(float((lay[bi] as Array)[0]) - Chaos._s0, L)
			# 1) 横杆横跨路面：横向 4 米开过去 → 中招
			await Chaos._place(m, c, 60.0, dsb - 22.0, 4.0)
			Chaos._apply(c, id, [0], {"seed": sd})
			c2._sw_w[bi] = 0.0
			c2._sw_ph[bi] = PI * 0.5
			var r1: Dictionary = await Chaos._run(m, 2.0, 0.3, 0.0, 0.0)
			var hit1 := int(c2.stat.get("bar", 0))
			var drawn := false
			for e in c2._bars:
				drawn = drawn or ((e as Dictionary)["root"] as Node3D).visible
			# 2) 横杆和路平行：同样开过去 → 不中
			await Chaos._place(m, c, 60.0, dsb - 22.0, 4.0)
			Chaos._apply(c, id, [0], {"seed": sd})
			c2._sw_w[bi] = 0.0
			c2._sw_ph[bi] = 0.0
			await Chaos._run(m, 2.0, 0.3, 0.0, 0.0)
			var hit2 := int(c2.stat.get("bar", 0))
			# 3) 正对立柱开过去：立柱只是画面、不碰撞（三端一致），车从柱子那里穿过去（横杆照样扫一下）
			await Chaos._place(m, c, 60.0, dsb - 22.0, 0.0)
			Chaos._apply(c, id, [0], {"seed": sd})
			c2._sw_w[bi] = 0.0
			c2._sw_ph[bi] = PI * 0.5
			var s_post := float((lay[bi] as Array)[0])
			for i in 240:
				Chaos._inputs(car, 0.3, 0.0, 0.0, false)
				await m.get_tree().physics_frame
			tr.query(car.global_position, car.hint)
			var past := tr.ds(tr.q_s, s_post)
			_msg("seed %d 第 %d 根（测试路段起点后 %.0f 米）：横跨路面时开过去中招 %d 次、离地 %.1f m，和路平行时中招 %d 次，正对立柱开过去 2 秒后在柱子前方 %.1f m（穿过去了），画出来 %s" % [
				sd, bi, dsb, hit1, float(r1["hmax"]), hit2, past, drawn])
			if not (hit1 == 1 and float(r1["hmax"]) > 0.5 and hit2 == 0 and past > 3.0 and drawn):
				return "风车阵不对"
		"red_light":
			# 绿 4 + 黄 1 秒滑行；红灯亮了 0.8 秒还松着油门（不抓）；之后踩油门 → 被抓（车速 × 0.35、不能给油）
			await Chaos._place(m, c, 60.0, 20.0)
			Chaos._apply(c, id, [0])
			var gy := float(_p(id)["green_s"]) + float(_p(id)["yellow_s"])
			var v_pre := 0.0
			var caught_at := -1.0
			var stun0 := 0.0
			var holo := false
			while c2._age() < gy + 1.6:
				var ag := c2._age()
				var th := 1.0 if ag > gy + 0.8 else 0.0
				Chaos._inputs(car, th, 0.0, Chaos._steer_to_track(m), false)
				if caught_at < 0.0:
					v_pre = car.kmh
				await m.get_tree().physics_frame
				holo = holo or c2._light.visible
				if caught_at < 0.0 and int(c2.stat.get("caught", 0)) > 0:
					caught_at = float(c2.stat.get("caught_at", ag))
					stun0 = car.stun_t          # 被抓那一刻的“不能给油”（no_throttle 秒；循环结束时已经过了 0.8 秒）
			await Chaos._frames(m, 3)
			var v_post := car.kmh
			var no_thr := float(_p(id)["no_throttle"])
			_msg("红灯亮了以后滑行没被抓、亮了 0.8 秒后踩油门在 %.2f 秒被抓（红灯从 %.0f 秒起），%.0f → %.0f km/h（× %.2f），被抓时不能给油 %.2f 秒（要 %.1f）、现在还剩 %.2f 秒，红绿灯全息 %s，抓到 %d 次" % [
				caught_at, gy, v_pre, v_post, float(_p(id)["speed_mul"]), stun0, no_thr, car.stun_t, holo, int(c2.stat.get("caught", 0))])
			if not (caught_at >= gy + 0.8 and caught_at < gy + 1.4 and v_post < v_pre * 0.5 and stun0 > no_thr - 0.25 and car.stun_t > 0.0 and holo and int(c2.stat.get("caught", 0)) == 1):
				return "一二三木头人不对"
		"copter":
			# 停着按住手刹 3 秒 → 升到 8–10 米悬停；接着空中全油门 2 秒 → 水平速度 +≥ 10 m/s
			await Chaos._place(m, c, 0.0, 30.0)
			Chaos._apply(c, id, [0])
			for i in 360:
				Chaos._inputs(car, 0.0, 0.0, 0.0, true)
				await m.get_tree().physics_frame
			var h3 := c2._cp_h
			var v0 := Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
			var rotor: bool = (c2._rotors[0] as Node3D).visible
			for i in 240:
				Chaos._inputs(car, 1.0, 0.0, 0.0, true)
				await m.get_tree().physics_frame
			var v2 := Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
			_msg("按住手刹 3 秒离地 %.1f m（要 8–10，最高 %.1f），空中全油门 2 秒水平速度 %.1f → %.1f m/s（要 +≥ 10），竹蜻蜓 %s，漂移键 %s" % [
				h3, float(c2.stat.get("h_max", 0.0)), v0, v2, rotor, "不起漂移" if car.cx_no_drift else "还能漂"])
			await Chaos._land(m, 4.0)
			if not (h3 >= 8.0 and h3 <= 10.5 and v2 - v0 >= 10.0 and rotor and car.cx_no_drift):
				return "竹蜻蜓不对"
	return await _case2(m, c, id)

static func _case2(m, c: Chaos, id: String) -> String:
	var car: Car = m.car
	var tr: Track = m.world.track
	var c2: Chaos214 = c._c2
	var fk := Chaos._fake
	match id:
		"backwards":
			await Chaos._place(m, c, 40.0)
			Chaos._fake_near(m)
			Chaos._apply(c, id, [0, 1])
			await Chaos._frames(m, 3)
			var dotv := car.vis.global_transform.basis.x.normalized().dot(car.visual_xf().basis.x.normalized())
			var fy := fk.vis.rotation.y
			_msg("自己的车外观车头 · 车身车头 = %.2f（要 −1），傀儡外观转了 %.0f°，碰撞盒不变 %s" % [dotv, rad_to_deg(fy), Chaos._car_box_ok(car)])
			if not (dotv < -0.95 and absf(absf(fy) - PI) < 0.01 and Chaos._car_box_ok(car)):
				return "没掉头"
		"bumper_cars":
			# 30 km/h 开向停在车头前 4.2 米的傀儡（圈的接触距离 4.6）：弹回来、往上一点
			await Chaos._place(m, c, 30.0, 30.0)
			_fake_at(car, 4.2, 0.0, Vector3.ZERO)
			Chaos._apply(c, id, [0, 1])
			var f := _fwd(car)
			var vf_min := 1e9
			var vy := 0.0
			var rings := 0
			for i in 60:
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				await m.get_tree().physics_frame
				vf_min = minf(vf_min, car.linear_velocity.dot(f))
				vy = maxf(vy, car.linear_velocity.y)
				rings = maxi(rings, c2._ring_mm.visible_instance_count)
			var nb := int(c2.stat.get("bounce", 0))
			Chaos._fake_near(m)
			_msg("8.3 m/s 碰上傀儡：弹开 %d 次，沿车头的速度最低 %.1f m/s（被弹回去）、向上 %.1f m/s，橡胶圈 %d 个" % [nb, vf_min, vy, rings])
			if not (nb == 1 and vf_min < -2.0 and vy > 1.5 and rings == 2):
				return "没弹开"
		"car_swap":
			await Chaos._place(m, c, 40.0)
			Chaos._fake_near(m)
			var own := String(car.info["id"])
			var other := fk.car_id
			c2.test_cars = {0: own, 1: other}
			Chaos._apply(c, id, [0, 1])
			await Chaos._frames(m, 3)
			var mp: Dictionary = c2._swap_map.duplicate()
			var nc := _def(other)
			var oc: Dictionary = car.info
			var perf_ok := absf(car.cx_top - float(nc["top"]) / float(oc["top"])) < 0.001 and absf(car.cx_acc - float(nc["accel"]) / float(oc["accel"])) < 0.001 \
				and absf(car.cx_grip_lat - float(nc["grip"]) / float(oc["grip"])) < 0.001 and absf(car.cx_steer - float(nc["agility"]) / float(oc["agility"])) < 0.001 \
				and absf(car.cx_dcharge - float(nc["drift"]) / float(oc["drift"])) < 0.001
			var vis_ok: bool = not car.vis.visible and not fk.vis.visible and c2._swap_cv.size() == 2
			if vis_ok:
				var v0: Dictionary = c2._swap_cv[0]
				vis_ok = (v0["root"] as Node3D).visible and String((v0["info"] as Dictionary)["id"]) == other
			# 同车型的规则：三个人里槽 0、1 开同一辆 → 槽 0 拿到的是车表里排在后面、第一辆不一样的
			var m3 := Chaos214.swap_map([2, 0, 1], {0: own, 1: own, 2: other})
			var nx := Chaos214.next_car(own, own)
			var rule_ok := String(m3.get(0, "")) == nx and String(m3.get(1, "")) == other and String(m3.get(2, "")) == own and nx != own
			c2.test_cars = {}
			_msg("对应关系 %s（自己 %s、傀儡 %s），本车性能按 %s 换算（极速 ×%.3f 加速 ×%.3f 抓地 ×%.3f 灵活 ×%.3f 漂移 ×%.3f）%s，外观换成别人的车模 %s；三人两辆同车：%s %s" % [
				str(mp), own, other, other, car.cx_top, car.cx_acc, car.cx_grip_lat, car.cx_steer, car.cx_dcharge, perf_ok, vis_ok, str(m3), rule_ok])
			if not (String(mp.get(0, "")) == other and String(mp.get(1, "")) == own and perf_ok and vis_ok and rule_ok):
				return "大换车不对"
		"tv_cam":
			await Chaos._place(m, c, 60.0, 20.0)
			Chaos._apply(c, id, [0])
			await Chaos._run(m, 1.5, 0.3, 0.0, 0.0, false, true)
			var cm: Camera3D = m.cam
			var cp := cm.global_position
			tr.query(cp, -1)
			var lat := absf(tr.q_lat)
			var hgt := cp.y - Chaos._gy(car, cp)
			if hgt < 0.5:
				hgt = cp.y - tr.q_y              # 路边没有碰撞体（射线打不到地面）：机位按样条高度摆的，按样条高度量
			var vo := car.visual_xf().origin
			var dd := cp.distance_to(vo + Vector3(0, 0.8, 0))
			var hf := Chaos._hdeg(cm, cm.fov)
			var want := clampf(rad_to_deg(2.0 * atan(float(_p(id)["frame_m"]) / dd)), float(_p(id)["fov_min"]), float(_p(id)["fov_max"]))
			var look := -cm.global_transform.basis.z
			var aim := (vo + Vector3(0, 0.8, 0) - cp).normalized()
			var lat_want := Chaos214.ROAD_HW + float(_p(id)["side"])
			_msg("机位在路边 %.1f m（要 %.2f）、离地 %.1f m（要 %.0f）、离车 %.0f m，水平视野 %.1f°（按距离要 %.1f°），一直看着车 %.3f，切了 %d 次，LIVE %s" % [
				lat, lat_want, hgt, float(_p(id)["height"]), dd, hf, want, look.dot(aim), int(c2.stat.get("tv_cut", 0)), c2._hud.visible])
			# 防穿（规格14 §8 第 9 条，UE 6d43ef9）：只要求探测起点（机位对应的样条中线点，同高）到机位不被挡；车和机位之间被灯架之类挡住属正常。
			# 探测碰到墙 / 地形时机位收到碰撞点前 0.5 m，那就只要不超出、还在地面以上
			var tv_hit := int(c2.stat.get("tv_hit", 0))
			var mid := tr.point(c2._tv_s, 0.0)
			var rq := PhysicsRayQueryParameters3D.create(Vector3(mid.x, c2._tv_pos.y, mid.z), c2._tv_pos, 1)
			# 碰撞池（车 60 m 内的障碍）切机位之后跟着车变：切的时候机位在池外、扫不到的树干 / 杆子（规格认可），这里也只查地图本身的静态碰撞
			var pool: ObstaclePool = m.obstacles
			if pool != null and pool._body != null:
				rq.exclude = [pool._body.get_rid()]
			var clear := car.get_world_3d().direct_space_state.intersect_ray(rq).is_empty()
			_msg(Chaos._msg + "，中线 → 机位%s" % ("没被挡" if clear else "被挡了") + ("（探测碰到 %d 次，机位收进来了）" % tv_hit if tv_hit > 0 else ""))
			var pos_ok := (absf(lat - lat_want) < 1.5 and absf(hgt - float(_p(id)["height"])) < 1.5) or (tv_hit > 0 and lat < lat_want and hgt > 0.5)
			if not (pos_ok and clear and absf(hf - want) < 2.0 and look.dot(aim) > 0.98 and c2._hud.visible):
				return "转播镜头不对"
		"orbit_cam":
			await Chaos._place(m, c, 0.0, 20.0)
			Chaos._apply(c, id, [0])
			await Chaos._sec(m, 1.0)
			var a1 := float(c2.stat.get("orbit_a", 0.0))
			var ms1 := Time.get_ticks_msec()
			await Chaos._sec(m, 1.25)
			var a2 := float(c2.stat.get("orbit_a", 0.0))
			var el := float(Time.get_ticks_msec() - ms1) / 1000.0
			var cm2: Camera3D = m.cam
			var vo2 := car.visual_xf().origin
			var rel := cm2.global_position - vo2
			var hd := Vector2(rel.x, rel.z).length()
			var look2 := -cm2.global_transform.basis.z
			var aim2 := (vo2 + Vector3(0, 0.8, 0) - cm2.global_position).normalized()
			var rate := (a2 - a1) / maxf(el, 0.1)
			var want_rate := TAU / float(_p(id)["rev_s"])
			_msg("镜头离车水平 %.1f m（%.0f）、高 %.1f m（%.0f），一直看着车 %.3f，转速 %.2f rad/s（%.0f 秒一圈 = %.2f）" % [
				hd, float(_p(id)["dist"]), rel.y, float(_p(id)["height"]), look2.dot(aim2), rate, float(_p(id)["rev_s"]), want_rate])
			if not (absf(hd - float(_p(id)["dist"])) < 1.0 and absf(rel.y - float(_p(id)["height"])) < 0.8 and look2.dot(aim2) > 0.98 and absf(rate - want_rate) < 0.35):
				return "环绕镜头不对"
			# 防穿（规格14 §8 第 9 条，UE 6d43ef9）：机位离样条中线 ≤ 路面半宽 8.95 m，最小 4 m；半径收小立即生效、放大按 0.3 秒平滑。
			# 车靠左 4 m 停着转一圈：半径最小收到 8.95 − 4 = 4.95 m（碰不到 4 m 下限），目标机位和实际机位都不出 8.95 m（收小不平滑，所以不越界）；
			# 车靠左 8 m：半径收到下限 4 m；车在路外（横向 +10）：半径就是 4 m（生效第一帧直接取目标值）
			var orb := []
			for lat_car in [-4.0, -8.0]:
				await Chaos._place(m, c, 0.0, 20.0, lat_car)
				Chaos._apply(c, id, [0])
				var lat_max := 0.0
				var r_min := 99.0
				var t0o := Time.get_ticks_msec()
				while Time.get_ticks_msec() - t0o < int(float(_p(id)["rev_s"]) * 1000.0) + 800:
					Chaos._inputs(car, 0.0, 0.0, 0.0, true)
					await m.get_tree().physics_frame
					if c2._vk >= 0.999:
						tr.query(cm2.global_position, -1)
						lat_max = maxf(lat_max, absf(tr.q_lat))
						r_min = minf(r_min, float(c2.stat.get("orbit_r", 99.0)))
				orb.append([lat_max, float(c2.stat.get("orbit_lat_w", 0.0)), r_min])
			await Chaos._place(m, c, 0.0, 20.0, 10.0)
			Chaos._apply(c, id, [0])
			await Chaos._sec(m, 1.0)
			var r_off := float(c2.stat.get("orbit_r", 0.0))
			var vo3 := car.visual_xf().origin
			var hd_off := Vector2(cm2.global_position.x - vo3.x, cm2.global_position.z - vo3.z).length()
			_msg("%s；车靠左 4 m 转一圈：目标机位离中线最远 %.2f m、实际机位最远 %.2f m（≤ %.2f），半径最小 %.2f m（4.95）；车靠左 8 m：半径最小 %.2f m（4）；车在路外（横向 +10）：半径 %.1f m、离车水平 %.1f m（探测碰到 %d 次）" % [
				Chaos._msg, orb[0][1], orb[0][0], Chaos214.ROAD_HW, orb[0][2], orb[1][2], r_off, hd_off, int(c2.stat.get("orbit_hit", 0))])
			if not (orb[0][1] <= Chaos214.ROAD_HW + 0.01 and orb[0][1] > Chaos214.ROAD_HW - 0.1 and orb[0][0] <= Chaos214.ROAD_HW + 0.25 and absf(orb[0][2] - 4.95) < 0.3 and absf(orb[1][2] - Chaos214.ORB_MIN_R) < 0.05 and absf(r_off - Chaos214.ORB_MIN_R) < 0.01 and hd_off < Chaos214.ORB_MIN_R + 0.6):
				return "环绕镜头防穿不对"
		"pixel":
			await Chaos._place(m, c, 60.0)
			Chaos._apply(c, id, [0])
			await Chaos._sec(m, 0.7)
			var k := float(c2._pmat.get_shader_parameter("k"))
			var rows := float(c2._pmat.get_shader_parameter("rows"))
			var lv := float(c2._pmat.get_shader_parameter("levels"))
			_msg("像素着色器开着 %s，过渡 %.2f，竖直 %.0f 个像素、每个通道 %.0f 级" % [c2._pix.visible, k, rows, lv])
			if not (c2._pix.visible and k > 0.99 and absf(rows - float(_p(id)["rows"])) < 0.01 and absf(lv - float(_p(id)["levels"])) < 0.01):
				return "像素世界不对"
		"dolly_zoom":
			await Chaos._place(m, c, 60.0)
			Chaos._apply(c, id, [0])
			await Chaos._sec(m, 0.5)
			var fmin := 999.0
			var fmax := 0.0
			var cmin := 1e9
			var cmax := 0.0
			var cm3: Camera3D = m.cam
			for i in 380:
				Chaos._inputs(car, 0.3, 0.0, Chaos._steer_to_track(m), false)
				await m.get_tree().physics_frame
				var hf2 := Chaos._hdeg(cm3, cm3.fov)
				fmin = minf(fmin, hf2)
				fmax = maxf(fmax, hf2)
				var dzd := float(c2.stat.get("dz_d", 0.0))
				if dzd > 0.0 and dzd < float(_p(id)["max_dist"]) - 1.0:
					var cc := float(c2.stat.get("dz_c", 0.0))
					cmin = minf(cmin, cc)
					cmax = maxf(cmax, cc)
			_msg("水平视野在 %.0f°–%.0f° 之间来回（%.0f°–%.0f°），镜头距离 × tan(视野/2) 在 %.2f–%.2f（车在画面里一样大）" % [
				fmin, fmax, float(_p(id)["fov_min"]), float(_p(id)["fov_max"]), cmin, cmax])
			if not (fmin < float(_p(id)["fov_min"]) + 4.0 and fmax > float(_p(id)["fov_max"]) - 5.0 and cmax <= cmin * 1.25 and cmax > 0.0):
				return "眩晕变焦不对"
		"slipstream":
			# 基准：没有效果、松油门沿赛道 1 秒；有效果：傀儡一直在车头前 15 米、以 25 m/s 往前开（在它的尾流里）
			await Chaos._place(m, c, 70.0, 20.0)
			var a0: Dictionary = await Chaos._run(m, 1.0, 0.0, 0.0, 0.0, false, true)
			await Chaos._place(m, c, 70.0, 20.0)
			Chaos._apply(c, id, [0, 1])
			var n_in := 0
			var band := false
			for i in 120:
				_fake_at(car, 15.0, 0.0, _fwd(car) * 25.0)
				Chaos._inputs(car, 0.0, 0.0, Chaos._steer_to_track(m), false)
				await m.get_tree().physics_frame
				if c2._slip_in:
					n_in += 1
				band = band or (c2._bands[1] as Node3D).visible
			var v1 := car.kmh
			var top_k := car.cx_top
			fk.vel = Vector3.ZERO
			Chaos._fake_near(m)
			_msg("前车 15 米、25 m/s：在尾流里 %d / 120 帧，松油门 1 秒 %.0f km/h（平时 %.0f），极速 ×%.2f，风带画出来 %s，风线 %.2f" % [
				n_in, v1, float(a0["vend"]), top_k, band, c2._wind])
			if not (n_in > 100 and v1 > float(a0["vend"]) + 15.0 and absf(top_k - float(_p(id)["top"])) < 0.001 and band and c2._wind > 0.3):
				return "尾流不对"
		"static_shock":
			# 傀儡一直在右边 6 米：进范围立刻电一下，之后每 tick_s 秒一下；再开护盾挡一下
			await Chaos._place(m, c, 50.0, 20.0)
			_fake_at(car, 0.0, 6.0, Vector3.ZERO)
			Chaos._apply(c, id, [0, 1])
			var v0 := car.kmh
			var bit := false
			var arc := false
			for i in 160:
				_fake_at(car, 0.0, 6.0, Vector3.ZERO)
				Chaos._inputs(car, 0.0, 0.0, Chaos._steer_to_track(m), false)
				await m.get_tree().physics_frame
				bit = bit or (car.fx_bits() & 4) != 0
				arc = arc or (c2._arcs[0] as Node3D).visible
			var zaps := int(c2.stat.get("zap", 0))
			var v1 := car.kmh
			car.use_shield()
			for i in 90:
				_fake_at(car, 0.0, 6.0, Vector3.ZERO)
				Chaos._inputs(car, 0.0, 0.0, Chaos._steer_to_track(m), false)
				await m.get_tree().physics_frame
			var guarded := int(c2.stat.get("zap_guard", 0))
			var shield_gone := car.shield_t <= 0.0
			Chaos._fake_near(m)
			_msg("右边 6 米的车：1.33 秒电了 %d 次（每 %.1f 秒），%.0f → %.0f km/h，bit2 亮过 %s，电弧 %s；开护盾后挡下 %d 次、护盾用掉 %s" % [
				zaps, float(_p(id)["tick_s"]), v0, v1, bit, arc, guarded, shield_gone])
			if not (zaps >= 2 and zaps <= 4 and v1 < v0 * 0.9 and bit and arc and guarded >= 1 and shield_gone):
				return "静电不对"
		"box_leader":
			# 别人（槽 1）是第一名：他身上罩一个大道具箱；房主发 box_tag（我摸到了）→ 道具图标从他飞到我
			await Chaos._place(m, c, 50.0, 20.0)
			Chaos._fake_near(m)
			Chaos._apply(c, id, [1])
			await Chaos._frames(m, 3)
			var box_on: bool = c2._box.visible and c2._box.global_position.distance_to(fk.global_position) < 3.0
			c.apply_now({"id": "box_tag", "to": [1], "from": 0})
			await Chaos._frames(m, 2)
			var icon_on := not c2._icons.is_empty()
			var tag1 := int(c2.stat.get("tag", 0))
			var same := c.cur_id == "box_leader"
			# 自己是第一名：被摸一下车速 × tag_mul，提示“被 某某 摸走一个道具”
			await Chaos._place(m, c, 80.0, 20.0)
			Chaos._apply(c, id, [0])
			await Chaos._frames(m, 3)
			var hint := String(c.hud_state()["hint"])
			var v0 := Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
			c.apply_now({"id": "box_tag", "to": [0], "from": 1})
			await Chaos._frames(m, 2)
			var v1 := Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
			var nt := c.note
			_msg("第一名（傀儡）罩着道具箱 %s，box_tag 之后图标飞出 %s（%d 次），当前效果不变 %s；自己是第一名时提示“%s”，被摸一下 %.1f → %.1f m/s（× %.2f），提示“%s”" % [
				box_on, icon_on, tag1, same, hint, v0, v1, float(_p(id)["tag_mul"]), nt])
			if not (box_on and icon_on and tag1 == 1 and same and hint != "" and v1 < v0 * 0.95 and v1 > v0 * 0.85 and nt.contains("摸走")):
				return "活体道具箱不对"
		"leader_ghost":
			# 第一名（傀儡）以 20 m/s 沿中线从自己车后 40 米开过自己（2 秒时经过）；影子是它 3 秒前的样子 → 5 秒时影子碰到停着的自己，+10 m/s
			await Chaos._place(m, c, 0.0, 60.0)
			c2.test_leader = 1
			Chaos._apply(c, id, [0, 1])
			var t_st := c2._age()
			var v_max := 0.0
			var seen := false
			var txt := ""
			while c2._age() - t_st < 5.8:
				var ag := c2._age() - t_st
				var sf := Chaos._s0 + 20.0 + 20.0 * ag
				var pf := tr.point(sf, 0.0)
				tr.query(pf, -1)
				var yaw := atan2(tr.q_dir.y, tr.q_dir.x)
				fk.global_transform = Transform3D(Basis(Vector3.UP, -yaw), Vector3(pf.x, Chaos._gy(car, pf), pf.z))
				fk.vel = Vector3(cos(yaw), 0.0, sin(yaw)) * 20.0
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				await m.get_tree().physics_frame
				v_max = maxf(v_max, car.kmh)
				if not c2._gh_cv.is_empty() and ((c2._gh_cv as Dictionary)["root"] as Node3D).visible:
					seen = true
				if txt == "" and c2._gh_pos.is_finite():
					txt = c2._ghost_text()
			var boosts := int(c2.stat.get("ghost_boost", 0))
			c2.test_leader = -1
			fk.vel = Vector3.ZERO
			Chaos._fake_near(m)
			_msg("影子（第一名 3 秒前）画出来 %s、HUD“%s”，碰到影子加速 %d 次、最高 %.0f km/h（+%.0f m/s）" % [seen, txt, boosts, v_max, float(_p(id)["add"])])
			if not (seen and boosts >= 1 and v_max > 25.0 and txt != ""):
				return "追影不对"
		"overtake":
			# 傀儡一直在右边 6 米；它的进度先比自己多 5 米（在前面）→ 改成少 5 米（被自己超了）→ +10；3 秒冷却后再改回去（被它超）→ × 0.82
			await Chaos._place(m, c, 60.0, 20.0)
			var rec := {"pos": car.global_position, "vel": Vector3.ZERO, "fwd": Vector3.RIGHT, "dist": 0.0, "lap": 1, "fin": false}
			c.test_recs = {1: rec}
			Chaos._apply(c, id, [0, 1])
			var off := 5.0
			var v_before := 0.0
			var v_gain := 0.0
			var v_loss0 := 0.0
			var v_loss := 0.0
			var halo := 0
			for i in 520:
				if i == 20:
					off = -5.0
					v_before = car.kmh
				if i == 30:
					v_gain = car.kmh
				if i == 420:
					off = 5.0
					v_loss0 = car.kmh
				if i == 430:
					v_loss = car.kmh
				_fake_at(car, 0.0, 6.0, Vector3.ZERO)
				rec["dist"] = float(m.score.progress_m(tr)) + off
				Chaos._inputs(car, 0.3, 0.0, Chaos._steer_to_track(m), false)
				await m.get_tree().physics_frame
				halo = maxi(halo, c2._halo_mm.visible_instance_count)
			var ng := int(c2.stat.get("gain", 0))
			var nl := int(c2.stat.get("loss", 0))
			c.test_recs = {}
			Chaos._fake_near(m)
			_msg("超了旁边的车：+%d 次，%.0f → %.0f km/h（+%.0f m/s）；冷却后被它超：%d 次，%.0f → %.0f km/h（× %.2f）；紫色光晕 %d 个" % [
				ng, v_before, v_gain, float(_p(id)["gain"]), nl, v_loss0, v_loss, float(_p(id)["loss_mul"]), halo])
			if not (ng == 1 and nl == 1 and v_gain > v_before + 25.0 and v_loss < v_loss0 * 0.9 and halo == 2):
				return "超车抢速不对"
		"lava_floor", "tsunami", "ducks":
			return await _case3(m, c, id)
	return ""

# ------------------------------------------------------------------ B 段（规格14 §8.8）：地板是岩浆、大海啸、小黄鸭
static func _case3(m, c: Chaos, id: String) -> String:
	var car: Car = m.car
	var tr: Track = m.world.track
	var c2: Chaos214 = c._c2
	var b2: Chaos214B = c2.b
	match id:
		"lava_floor":
			# 路面板 / 越野板（游乐场那种测试板，远在地图上空）上各全油门开 3 秒：越野板上 ≤ 路面板的 60%，着火后一下一下烧（bit2）
			var road := ItemTest214._plate(m, Vector3(3000.0, 499.0, 0.0), Vector3(9000.0, 2.0, 60.0), true)
			var off := ItemTest214._plate(m, Vector3(3000.0, 799.0, 0.0), Vector3(9000.0, 2.0, 60.0), false)
			await Chaos._frames(m, 2)
			Chaos._apply(c, id, [0])
			var vs: Array = []
			var bit2 := false
			var wmax := 0
			for k in 2:
				car.teleport(Vector3(-1200.0, 500.1 if k == 0 else 800.1, 0.0), 0.0, Vector3(28.0, 0.0, 0.0))
				await Chaos._frames(m, 2)
				for i in 360:
					Chaos._inputs(car, 1.0, 0.0, 0.0, false)
					await m.get_tree().physics_frame
					if k == 1:
						bit2 = bit2 or (car.fx_bits() & 4) != 0
						wmax = maxi(wmax, car.lava_wheels)
				vs.append(car.speed)
			var lk := b2._lv_k                 # 岩浆画面的过渡（全局着色器参数 lava 就是它；无窗口时渲染服务器读不回来，不读）
			var ign := int(b2.stat.get("ignite", 0))
			var burns := int(b2.stat.get("burn", 0))
			var top_k := car.cx_top
			road.queue_free()
			off.queue_free()
			_msg("路面板 3 秒 %.1f m/s，越野板（岩浆，%d 个轮子）%.1f m/s（要 ≤ 60%%），极速 ×%.2f，着火 %d 次、烧了 %d 下、bit2 亮过 %s，画面过渡 %.2f" % [
				float(vs[0]), wmax, float(vs[1]), top_k, ign, burns, bit2, lk])
			if not (float(vs[1]) <= float(vs[0]) * 0.6 and wmax == 4 and absf(top_k - (1.0 - 4.0 * float(_p(id)["top_loss"]))) < 0.01 and ign >= 1 and burns >= 3 and bit2 and lk > 0.9):
				return "地板是岩浆不对"
		"tsunami":
			# 车停着、浪从车后 30 米（路线米）起：浪过时 0.3 秒内车速 ≥ 60 m/s；以 80 m/s 跑的车永远不被卷
			await Chaos._place(m, c, 0.0, 60.0)
			var sc: Score = m.score
			Chaos._apply(c, id, [0], {"s": snappedf(sc.progress_m(tr) - 30.0, 0.01)})
			var t_c := -1.0
			var v3 := 0.0
			for i in 360:
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				await m.get_tree().physics_frame
				if t_c < 0.0 and int(b2.stat.get("carry", 0)) > 0:
					t_c = Net.now()
				if t_c > 0.0 and Net.now() - t_c >= 0.3:
					v3 = Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
					break
			var hint := String(c.hud_state()["hint"])
			var drawn := b2._wave.visible
			# 80 m/s 往前跑（每帧把车速摆成沿赛道 80 m/s），浪同样从后面 30 米起：2 秒都不被卷
			await Chaos._place(m, c, 0.0, 30.0)
			Chaos._apply(c, id, [0], {"s": snappedf(sc.progress_m(tr) - 30.0, 0.01)})
			for i in 240:
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				tr.query(car.global_position, car.hint)
				car.linear_velocity = Chaos.dir3(tr, tr.q_s, tr.q_lat) * 80.0
				await m.get_tree().physics_frame
			var fast := int(b2.stat.get("carry", 0))
			_msg("停着的车：浪过后 0.3 秒 %.1f m/s（要 ≥ 60），HUD“%s”，浪画出来 %s；80 m/s 跑 2 秒被卷 %d 次" % [v3, hint, drawn, fast])
			if not (t_c > 0.0 and v3 >= 60.0 and drawn and hint != "" and fast == 0):
				return "大海啸不对"
		"ducks":
			# 远在地图上空的板当湖底，临时水面在它上面 2 米：从水面上方放下去全油门开 5 秒——浮着、不算落水、车速 ≤ 0.6 × 极速；车模换成鸭子
			var cp := tr.cp
			if cp == null:
				return "这张图没有检查点数据（没有水面）"
			var bed := ItemTest214._plate(m, Vector3(3000.0, 599.0, 0.0), Vector3(9000.0, 2.0, 60.0), false)
			var hw0 := cp.has_water
			var wy0 := cp.water_y
			cp.has_water = true
			cp.water_y = 602.0
			await Chaos._frames(m, 2)
			Chaos._apply(c, id, [0])
			car.teleport(Vector3(-1200.0, 603.0, 0.0), 0.0, Vector3(8.0, 0.0, 0.0))
			var ymin := 1e9
			var dry := true
			var n_w := 0
			for i in 600:
				Chaos._inputs(car, 1.0, 0.0, 0.0, false)
				await m.get_tree().physics_frame
				if i > 60:
					ymin = minf(ymin, car.global_position.y)
					dry = dry and not car.in_water
					if car.water_wheels > 0:
						n_w += 1
			var v5 := car.speed
			var top := float(car.info["top"]) / 3.6
			var sink := float(m.area.sink_t)
			var ducks := b2._duck_mm.visible_instance_count
			var hidden := not car.vis.visible
			cp.has_water = hw0
			cp.water_y = wy0
			bed.queue_free()
			_msg("湖里开 5 秒：最低 %.2f m（水面 602）、轮子压着水 %d / 540 帧、不算落水 %s、落水计时 %.2f，车速 %.1f m/s（极速 %.1f × 0.6 = %.1f），鸭子 %d 只、车模藏起来 %s" % [
				ymin, n_w, dry, sink, v5, top, top * 0.6, ducks, hidden])
			if not (ymin > 601.6 and n_w > 500 and dry and sink <= 0.0 and v5 <= top * float(_p(id)["water_top"]) * 1.08 + 1.0 and ducks >= 1 and hidden):
				return "小黄鸭不对"
	return ""

# ------------------------------------------------------------------ 活体道具箱的内部效果 box_tag（规格14 §8.6、§8.7 98）
static func box_internal(m, c: Chaos) -> String:
	var car: Car = m.car
	await Chaos._place(m, c, 70.0, 40.0)
	Chaos._fake_near(m)
	Chaos._apply(c, "box_leader", [0])
	await Chaos._frames(m, 2)
	var end0 := c.cur_end
	var banner0 := c.banner
	var v0 := Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
	c.announce({"n": 77, "race": 0, "id": "box_tag", "to": [0], "from": 1, "dur": 0, "delay": 0, "seed": 5})
	await Chaos._frames(m, 2)
	var v1 := Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
	var same := c.cur_id == "box_leader" and c.cur_end == end0 and c.banner == banner0
	var ln := c.last_n
	# 效果已经结束了才到的 box_tag：照样画、照样减速，不出错
	c.clear_all()
	await Chaos._frames(m, 2)
	c.apply_now({"id": "box_tag", "to": [1], "from": 0})
	await Chaos._frames(m, 2)
	var late_ok := c.cur_id == "" and int(c._c2.stat.get("tag", 0)) == 1
	_msg("box_tag：第一名是自己 %.1f → %.1f m/s（× %.2f），当前效果的倒计时 / 横幅不变 %s、不算“最近一个 n”（%d）；效果结束后才到的照样处理 %s" % [
		v0, v1, float(_p("box_leader")["tag_mul"]), same, ln, late_ok])
	if not (v1 < v0 * 0.95 and v1 > v0 * 0.85 and same and ln != 77 and late_ok):
		return "box_tag 不对"
	return ""
