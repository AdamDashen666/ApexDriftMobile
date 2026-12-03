class_name PhysicsTests
extends RefCounted
# 物理回归测试（CI，无界面）：main 的 --autotest 里 await PhysicsTests.run(self)，结果走 main._ck（计入 fails）。跑完换回原来的地图。
# 1. 贴墙过弯（v2.12 §1 墙摩擦 1.0·Δvn、算作撞击的那一步不扣；“撞击”只算新接触或 hit ≥ 6）：每张竞速图（三张老图，WALL_MAPS）找最急的弯（60 米窗口转角最大），
#    分别以 100 km/h 和 216 km/h 入弯（MomijiTouge 是 100 / 150 km/h，理由见 ENTRY_OVERRIDE），同一起点、同一车速各跑一遍：
#    贴墙：从外侧护墙边上起步，全油门、不打方向、不刹车，让护墙把车“导”过弯（“无脑直冲”）；
#    正常线：沿中线打方向，往前看 180 米按曲率收油 / 刹车（侧向 13.5 m/s² 以内，刹车按 12 m/s² 预留）。
#    起点 = 弯前 30 米再往前加上从入弯车速刹到弯里车速要的距离（100 km/h 约 39–49 米，216 km/h 约 157–167 米，Momiji 150 约 81 米），
#    不然高速时正常线也刹不住、一样撞墙，比不出东西。起步初速度沿路面坡度给（起点在 1–7% 的下坡上，水平给速度会先飞出去，
#    腾空时刹不了车）。量到弯窗口之后 30 米（离线模型各遍用时：正常线 Fuji 4.45 / 6.88、Kuroshio 5.32 / 8.05、Momiji 4.57 / 5.76 s）：
#    贴墙的出弯车速 < 正常线 × 0.85，用时 > 正常线 × 1.05（25 秒内没开到 = 撞停 / 翻车，也算更慢）。
#    离线按 car.gd 同一套运动学公式估算（墙摩擦 1.0、撞击那步不扣、v2.12 最终撞击扣速 / 失速、hit > 12 起飞）：
#    出弯车速比 0.61–0.66，用时比 1.18 以上（最紧是 Kuroshio 216 的 1.18；Momiji 150 是 0.61 / 1.35）。
#    估算没算起飞后的翻滚和落地，真游戏里可能翻车开不到，按更慢算。
#    CI 第一轮（起点还是水平给速度）：用时比 1.32 / 1.10 / 1.34 / 1.38 / 1.30 / 1.16（Fuji、Momiji、Kuroshio 各 100 / 216）。
#    墙摩擦 0.3 时同一设定：车速比 0.81–0.98，用时比 0.77–1.11（216 km/h 时 Kuroshio / Fuji 贴墙反而快 23% / 10%）。
# 1b. 拿墙当刹车（用户核心要求“加强撞墙惩罚，阻止无脑直线加速”的回归测试）：同一起点、车速，机器人朝弯心打方向
#    （和正常线同一套转向）、全油门、从不刹车，靠撞墙过最急的弯；用时要比正常线长（> 正常线 × RIDE_T_RATIO，没开到也算更慢）。
#    离线估算（v2.12 最终撞击扣速 clamp(0.03·hit + 0.45·hit/max(sp, 8) + 0.01·max(hit − 10, 0), 0, 0.85)、
#    失速 clamp(0.2 + 0.05·hit + 0.08·max(hit − 10, 0), 0, 3) 秒、含 hit > 12 起飞）用时比正常线 1.12 / 1.35 / 1.12 / 1.07 / 1.10 / 1.12
#    （Kuroshio、Fuji 各 100 / 216 km/h，Momiji 100 / 150 km/h），比贴近抓地极限的好走线 1.12–1.40。阈值 1.0 留约 7% 给估算误差
#    （估算没算起飞后的翻滚和落地，真游戏里拿墙当刹车应该更慢）。改规格前（扣速封顶 0.75、失速最多 1.8 秒）Fuji 216 估算 0.98，会不过。
#    CI 第一轮（起点水平给速度、Momiji 还是 216）：Fuji 1.07 / 1.02，Momiji 1.09 / 0.93，Kuroshio 1.12 / 1.31。
# 2. 游乐场的翻滚环、长半管、大碗池，外加斜着开上半管管壁、碗壁的两遍：车身蹭到的是路面，不能被当成墙
#    （几乎没有墙接触 / 墙摩擦 / 撞击），翻滚环照样转过顶，斜着开的两遍要真的开到坡度 > 53° 的地方（|n.y| < 0.6）。
#    墙摩擦 1.0 时“墙摩擦共扣”就是持续贴墙那些步的法向速度变化之和：< 3 m/s ≈ 因误判最多掉 11 km/h（撞击那步不扣，另看撞击次数）。

const ENTRY_KMH := [100.0, 216.0]
# MomijiTouge 的高速那遍用 150 km/h（CI 第一轮 216 km/h 时拿墙当刹车 8.83 s 比正常线 9.54 s 还快，原因是这个场景本身刹不住）：
# 最急弯（最小半径 38 m）前面是一个先右后左的 S 弯。216 km/h 要弯前 159 米起步，起点正好落在 S 弯的右弯里，
# 起步 27 米就到它最紧处（半径约 80 m，按车的抓地极限中线最多约 136 km/h），从 216 刹到 136 要约 90 米（12 m/s²），
# 任何走线都刹不住、会撞墙（离线估算里最好的走线也撞，Δvn 约 13 m/s），比的成了“谁撞得轻”，不是“拿墙当刹车 vs 好好刹车”。
# 150 km/h 在弯前 81 米起步：起步 27 米到左弯最紧处（半径约 62 m，中线最多约 119 km/h），刹车要 27 米，来得及。
# 150 km/h 估算：好走线 5.48 s、正常线 5.76 s（都不碰墙），拿墙当刹车 6.46 s（1.12 × 正常线），贴墙 7.77 s（1.35 ×、车速比 0.61）
const ENTRY_OVERRIDE := {"MomijiTouge": [100.0, 150.0]}
const WALL_MAPS := ["FujiSakura", "MomijiTouge", "KuroshioCircuit"]   # 跑贴墙 / 拿墙当刹车的图（游乐场不是竞速图；新图见 run）
const LEAD_M := 30.0          # 弯窗口前至少 30 米起步（入弯越快越往前）
const AFTER_M := 90.0         # 量到起点之后 起步距离 + 90 米（60 米弯窗口 + 出弯 30 米）
const LOOK := 60              # 正常线往前看 60 个采样（约 180 米）
const V_RATIO := 0.85         # 贴墙出弯车速 < 正常线 × 0.85
const T_RATIO := 1.05         # 贴墙用时 > 正常线 × 1.05（CI 第一轮 Fuji 216 正好 1.10，那时正常线还被起点腾空拖慢；协调方定的阈值）
const RIDE_T_RATIO := 1.0     # 拿墙当刹车用时 > 正常线 × 1.0（比正常线慢；估算最低 1.07）
const CAP_S := 25.0           # 每遍最多开 25 秒
const NORMAL := 0             # _corner 的开法：正常线
const HUG := 1                # 贴外墙、全油门、不打方向
const RIDE := 2               # 朝弯心打方向、全油门、从不刹车（拿墙当刹车）

static func run(m) -> void:
	var car: Car = m.car
	var keep: int = m.loaded_map
	var keep_assist := car.assist
	for mi in GameData.MAPS.size():
		# 只跑三张老竞速图（阈值按它们的最急弯定的）：v2.14 两张新图的最急弯是 R≈26 m 的连续发夹 / 螺旋桥，216 km/h 的起步点会落进上一个发夹，
		# 要先像红枫那样按图定入弯车速（ENTRY_OVERRIDE）再加进来
		if not WALL_MAPS.has(String(GameData.MAPS[mi]["id"])):
			continue
		m.load_map(mi)
		await m.get_tree().physics_frame
		await wall_hug(m)
	m.load_map(GameData.map_index("TrainingPark"))
	await m.get_tree().physics_frame
	await playground_surfaces(m)
	m.load_map(keep)
	car.assist = keep_assist
	car.in_throttle = 0.0
	car.in_brake = 0.0
	car.in_steer = 0.0
	car.in_hand = false
	await m.get_tree().physics_frame

# 当前地图（竞速图）最急的弯：100 / 216 km/h 入弯，贴墙 vs 正常线。
# 规格14 §1.1 起游戏里没有护墙：测试自己立一道虚拟护墙（car.wall_lat = 路面半宽 8.95，_walls 按横偏夹车，和以前的护墙一样），测完拆掉
static func wall_hug(m) -> bool:
	var car: Car = m.car
	var w: World = m.world
	var tr: Track = w.track
	var wall := Track.ROAD_HW
	var map_name := String(GameData.MAPS[int(m.loaded_map)]["id"])
	if tr == null or tr.n < 30:
		m._ck(false, "贴墙过弯：%s 不是竞速图" % map_name)
		return false
	car.wall_lat = wall
	# 真实的护栏碰撞带（§2.3，危险路段才有）临时关掉：这组测的是虚拟护墙上的撞墙结算，车不能先撞上真实碰撞带（撞真实碰撞带在 --racetest 测）；
	# 可撞障碍也关掉（黑潮最急的发夹弯里有两只集装箱压在路上，场景数据的问题，race_test._obst_on_road 报成 warning）
	m._real_walls(false)
	m._obstacles_on(false)
	# 最急的弯：60 米（20 个采样）窗口里曲率和的绝对值最大
	var best := 0
	var bk := 0.0
	for i in tr.n:
		var acc := 0.0
		for j in 20:
			acc += tr.k[(i + j) % tr.n]
		if absf(acc) > absf(bk):
			bk = acc
			best = i
	var ds := tr.length / float(tr.n)
	var turn := absf(bk) * ds                              # 这 60 米转过的角度（rad）
	var kmax := 0.0
	for j in 20:
		kmax = maxf(kmax, absf(tr.k[(best + j) % tr.n]))
	kmax = maxf(kmax, 0.0001)
	var outer := -1.0 if bk > 0.0 else 1.0                # 曲率右弯为正：右弯外侧在左（−lat），左弯外侧在右
	car.set_car(0, 0)
	car.assist = 0
	car.locked = false
	var all_ok := true
	var speeds: Array = ENTRY_OVERRIDE.get(map_name, ENTRY_KMH)
	for e in speeds:
		var kmh0 := float(e)
		var v0 := kmh0 / 3.6
		# 正常线要来得及从入弯车速刹到弯里的车速（侧向 13.5 m/s²，按 12 m/s² 刹）
		var lead := LEAD_M + maxf(0.0, (v0 * v0 - 13.5 / kmax) / 24.0)
		var s0: float = tr.s[best] - lead
		var meas := lead + AFTER_M
		var hug: Dictionary = await _corner(m, s0, outer * (wall - 1.3), HUG, v0, meas)
		var nrm: Dictionary = await _corner(m, s0, 0.0, NORMAL, v0, meas)
		var hv := float(hug["v"])
		var nv := float(nrm["v"])
		var ht := float(hug["t"])
		var nt := float(nrm["t"])
		var vr := hv / maxf(nv, 1.0)
		var trt := ht / maxf(nt, 0.01)
		var arrived := bool(hug["arrived"])
		var ok: bool = bool(hug["finite"]) and bool(nrm["finite"]) and bool(nrm["arrived"])
		if arrived:
			ok = ok and vr < V_RATIO and trt > T_RATIO
		else:
			ok = ok and nt * T_RATIO < CAP_S
		var hug_txt := ("出弯 %.0f km/h、用时 %.2fs" % [hv, ht]) if arrived else ("%.0f 秒内没开到（撞停 / 翻车，最后车速 %.0f km/h）" % [CAP_S, hv])
		m._ck(ok, "贴墙过弯 %s（最急弯：60 米转 %.0f°、平均半径 %.0f m、最小半径 %.0f m；入弯 %.0f km/h，弯前 %.0f 米起步，量 %.0f 米）：贴外墙全油门不打方向 %s（墙摩擦共扣 %.1f m/s，算撞击 %d 次，贴墙 %d 步）vs 正常线出弯 %.0f km/h、用时 %.2fs → 车速比 %.2f（要 < %.2f），用时比 %.2f（要 > %.2f）" % [
			map_name, rad_to_deg(turn), 60.0 / maxf(turn, 0.001), 1.0 / kmax, kmh0, lead, meas, hug_txt, float(hug["fric"]), int(hug["imp"]), int(hug["steps"]), nv, nt, vr, V_RATIO, trt, T_RATIO])
		all_ok = all_ok and ok
		# 拿墙当刹车：朝弯心打方向、全油门、从不刹车
		var rd: Dictionary = await _corner(m, s0, 0.0, RIDE, v0, meas)
		var rt := float(rd["t"])
		var r_arr := bool(rd["arrived"])
		var rr := rt / maxf(nt, 0.01)
		var ok2: bool = bool(rd["finite"]) and bool(nrm["finite"]) and bool(nrm["arrived"])
		if r_arr:
			ok2 = ok2 and rr > RIDE_T_RATIO
		else:
			ok2 = ok2 and nt * RIDE_T_RATIO < CAP_S
		var rd_txt := ("出弯 %.0f km/h、用时 %.2fs" % [float(rd["v"]), rt]) if r_arr else ("%.0f 秒内没开到（翻车 / 撞停，最后车速 %.0f km/h）" % [CAP_S, float(rd["v"])])
		m._ck(ok2, "拿墙当刹车 %s（最急弯，入弯 %.0f km/h）：朝弯心打方向、全油门、从不刹车 %s（算撞击 %d 次、起飞 %d 次、最低 %.0f km/h）vs 正常线用时 %.2fs → 用时比 %.2f（要 > %.2f）" % [
			map_name, kmh0, rd_txt, int(rd["imp"]), int(rd["launch"]), float(rd["vmin"]), nt, rr, RIDE_T_RATIO])
		all_ok = all_ok and ok2
	car.wall_lat = 0.0
	m._real_walls(true)
	m._obstacles_on(true)
	return all_ok

# 从 s0（横偏 lat0）以 v0（m/s）沿赛道出发，按 mode（NORMAL / HUG / RIDE）开 meas 米（最多 CAP_S 秒），返回那时的车速、用时等
static func _corner(m, s0: float, lat0: float, mode: int, v0: float, meas: float) -> Dictionary:
	var car: Car = m.car
	var tr: Track = m.world.track
	var ds := tr.length / float(tr.n)
	var p := tr.point(s0, lat0)
	tr.query(p, -1)
	var yaw := atan2(tr.q_dir.y, tr.q_dir.x)
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 4, 0), p - Vector3(0, 12, 0), 1)
	var h := car.get_world_3d().direct_space_state.intersect_ray(q)
	if not h.is_empty():
		p.y = (h["position"] as Vector3).y
	# 初速度沿路面坡度给：这几个起点都在 1–7% 的下坡上，水平给 216 km/h 时 Fuji / Momiji 要先飞约 0.8 秒（Kuroshio 约 0.16 秒），
	# 腾空时没有刹车和抓地，正常线来不及刹（CI 第一轮 Fuji 216 正常线 8.00 s，离线模型不腾空 6.88 s；Kuroshio 各遍和模型差 < 0.2 s）
	var fwd := tr.point(s0 + 2.0, lat0) - tr.point(s0 - 2.0, lat0)
	var v3 := fwd.normalized() * v0 if fwd.length() > 0.01 else Vector3(cos(yaw), 0.0, sin(yaw)) * v0
	car.teleport(p + Vector3(0, 0.1, 0), yaw, v3)
	var f0 := car.wall_fric_sum
	var i0 := car.wall_impacts
	var w0 := car.wall_steps
	var l0 := car.launches
	var vmin := 1e9
	var dist := 0.0
	tr.query(p, -1)
	var s_prev := tr.q_s
	var hint := tr.q_i
	var arrived := false
	var t := 0.0
	var finite := true
	for _fi in int(CAP_S * 120.0):
		tr.query(car.global_position, hint)
		hint = tr.q_i
		if mode == HUG:
			car.in_throttle = 1.0
			car.in_brake = 0.0
			car.in_steer = 0.0
		else:
			# 正常线和拿墙当刹车同一套转向：对着赛道方向、往中线拉（过快冲向外侧时就是朝弯心满舵）
			var e := wrapf(atan2(tr.q_dir.y, tr.q_dir.x) - car.heading(), -PI, PI)
			car.in_steer = clampf(rad_to_deg(e) / 10.0 - tr.q_lat * 0.25, -1.0, 1.0)
			if mode == RIDE:
				car.in_throttle = 1.0
				car.in_brake = 0.0
			else:
				# 前方 180 米按曲率定目标车速：侧向 13.5 m/s² 以内，刹车按 12 m/s² 预留
				var vt := 999.0
				for d in LOOK:
					var kk := absf(tr.k[(tr.q_i + d) % tr.n])
					if kk > 0.0001:
						vt = minf(vt, sqrt(13.5 / kk + 24.0 * float(d) * ds))
				if car.speed > vt + 0.5:
					car.in_throttle = 0.0
					car.in_brake = clampf((car.speed - vt) / 4.0, 0.0, 1.0)
				else:
					car.in_throttle = clampf((vt - car.speed) / 2.0, 0.0, 1.0)
					car.in_brake = 0.0
		car.in_hand = false
		await car.get_tree().physics_frame
		t += 1.0 / 120.0
		if not car.global_position.is_finite() or not car.linear_velocity.is_finite():
			finite = false
			break
		vmin = minf(vmin, car.kmh)
		tr.query(car.global_position, hint)
		dist += wrapf(tr.q_s - s_prev, -tr.length * 0.5, tr.length * 0.5)
		s_prev = tr.q_s
		if dist >= meas:
			arrived = true
			break
	var v_at := car.kmh
	car.in_throttle = 0.0
	car.in_brake = 0.0
	car.in_steer = 0.0
	return {"finite": finite, "arrived": arrived, "v": v_at, "t": t, "fric": car.wall_fric_sum - f0, "imp": car.wall_impacts - i0, "steps": car.wall_steps - w0,
		"launch": car.launches - l0, "vmin": vmin}

# 游乐场：翻滚环 / 长半管 / 大碗池（起点、方向、车速、时长照抄 main 的游乐场测试）里车身蹭到路面不算墙。
# 阈值：墙接触 < 12 步（0.1 秒）、算撞击 ≤ 1 次、墙摩擦共扣 < 3 m/s（系数 1.0 时就是持续贴墙那些步的 ΣΔvn，约 11 km/h）
# 斜着开（种类 d，审查：长半管那一遍只在管底直开，等于没测墙判定）：
# - 半管：从管底中线朝 20° 斜着开上 +z 侧管壁。管壁是半径 9 米的圆弧（最陡约 84°，顶边 8 米高、外侧是竖直的端面），
#   运动学操控在坡上不会被重力拉偏，会一直斜着往上开，所以开到离地 6 米（坡度约 70°）就停，免得翻过顶边掉到外面；
#   要求至少开到 4 米（坡度约 56°，|n.y| < 0.6 的地方）。
# - 碗池：从圆心西边 40 米朝北开，约 48° 斜着冲上北侧碗壁（碗壁 20 米高、最陡约 72°），开到 17 米高（坡度约 62°）就停，至少要到 15.5 米
static func playground_surfaces(m) -> bool:
	var car: Car = m.car
	car.set_car(0, 0)
	car.assist = 0
	car.locked = false
	var all_ok := true
	# 名字、起点 x / z、朝向（度）、车速、最长时间、种类（l 翻滚环 / s 陡面 / d 斜着开上陡面）、斜着开至少要爬多高、爬到多高就停
	for r in [["翻滚环", -18.5, 1127.0, 9.8, 120.0, 7.0, "l", 0.0, 999.0], ["长半管", -450.0, 1290.0, 0.0, 100.0, 6.0, "s", 0.0, 999.0],
			["大碗池", 1200.0, 760.0, 90.0, 90.0, 13.0, "s", 0.0, 999.0],
			["半管斜开上管壁", -400.0, 1290.0, 20.0, 70.0, 4.0, "d", 4.0, 6.0], ["碗壁斜开", 1160.0, 980.0, 90.0, 80.0, 7.0, "d", 15.5, 17.0]]:
		var yaw := deg_to_rad(float(r[3]))
		var tgt := float(r[4])
		var x0 := float(r[1])
		var z0 := float(r[2])
		var gq := PhysicsRayQueryParameters3D.create(Vector3(x0, 8.0, z0), Vector3(x0, -1.0, z0), 1)
		var gh := car.get_world_3d().direct_space_state.intersect_ray(gq)
		var g0: float = maxf(0.0, (gh["position"] as Vector3).y) if not gh.is_empty() else 0.0
		var y0: float = g0 + 0.45
		car.teleport(Vector3(x0, y0, z0), yaw, Vector3(cos(yaw), 0, sin(yaw)) * tgt / 3.6 * 0.85)
		var f0 := car.wall_fric_sum
		var i0 := car.wall_impacts
		var w0 := car.wall_steps
		var minup := 1.0
		var rise := 0.0
		var t := 0.0
		for i in int(float(r[5]) * 120.0):
			t += 1.0 / 120.0
			car.in_throttle = clampf((tgt - car.kmh) / 8.0, 0.0, 1.0)
			car.in_brake = 0.0
			car.in_hand = false
			if car.global_transform.basis.y.y > 0.7:
				car.in_steer = clampf(wrapf(yaw - car.heading(), -PI, PI) * 3.0, -0.5, 0.5)
			else:
				car.in_steer = 0.0
			await car.get_tree().physics_frame
			if t > 0.4:
				minup = minf(minup, car.global_transform.basis.y.y)
			rise = maxf(rise, car.global_position.y - y0)
			if rise >= float(r[8]):
				break
		var fric := car.wall_fric_sum - f0
		var imps := car.wall_impacts - i0
		var steps := car.wall_steps - w0
		var ok := fric < 3.0 and imps <= 1 and steps < 12
		var kind := String(r[6])
		var extra := ""
		if kind == "l":
			ok = ok and minup < -0.5
			extra = "（要转过顶 < −0.5）"
		elif kind == "d":
			ok = ok and rise >= float(r[7]) and minup < 0.6
			extra = "，爬高 %.1f m（要 ≥ %.1f、竖直 < 0.6 = 开到了 53° 以上的陡面）" % [rise, float(r[7])]
		all_ok = all_ok and ok
		m._ck(ok, "游乐场%s 车身蹭路面不算墙：墙接触 %d 步、墙摩擦共 %.1f m/s、撞击 %d 次，最小竖直 %.2f%s" % [String(r[0]), steps, fric, imps, minup, extra])
	car.in_throttle = 0.0
	car.in_steer = 0.0
	return all_ok
