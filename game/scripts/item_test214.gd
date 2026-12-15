class_name ItemTest214
extends RefCounted
# --itemtest 的 v2.14 部分（规格14 §8.5，ItemTest.run 调）：道具 26–45 + dud 逐个离线量（同 ItemTest 的做法：单人在最直的一段路上，
# 打人的把自己当受害者、用假傀儡（槽 1）当使用者，直接调 Items.on_event），护盾 / 无敌逐个挡一遍，
# 再用一个不联网的房主 Net（没有端口，_send 什么都不发）测房主账本：顺手牵羊 / 恶作剧的宽限和 regive 清理、反弹镜代发和来回打、粘弹引爆、活体道具箱。
# B 段（后悔药、子弹头、滑索、全地形）按规格14 §8.5 量（要竞速：测试图有门，ItemTest.run 把 laps_total 设成 3）。
# 小工具都用 ItemTest 的（_place / _run / _ev / _fake_at …）

const COW_REF := [[3.232, -1.0, 0.0293], [-8.389, -1.0, 0.1785], [9.435, -1.0, 0.9860], [3.363, -1.0, 0.6813], [-10.784, -1.0, 0.1442], [-6.104, 1.0, 0.5128]]

static func _msg(t: String) -> void:
	ItemTest._msg = t

static func _hit(items: Items, k: String) -> int:
	return int(items.stats.get("hit_" + k, 0))

static func _blk(items: Items, k: String) -> int:
	return int(items.stats.get("blocked_" + k, 0))

# 假使用者（槽 1）放到车前 ds、横向 lat，车头朝 back = true 时反过来（朝自己）
static func _fake(m, ds: float, lat: float, back := false) -> Vector3:
	ItemTest._fake_at(m, ds, lat, 0)
	var car: Car = m.car
	if back:
		ItemTest._fake.global_transform = Transform3D(Basis(Vector3.UP, PI) * car.global_transform.basis, ItemTest._fake.global_position)
	return ItemTest._fake.global_position

static func _ev_at(kind: String, p: Vector3, d: Vector3, extra := {}) -> Dictionary:
	var e := {"p": ItemTest._ue(p), "d": ItemTest._ue(d)}
	e.merge(extra, true)
	return ItemTest._ev(kind, e)

# 等 sec 秒，记最大竖直速度
static func _vy_max(m, sec: float) -> float:
	var car: Car = m.car
	var vy := -1e9
	for i in maxi(1, int(round(sec * 120.0))):
		ItemTest._inputs(car, 0.0, 0.0, 0.0, false)
		await m.get_tree().physics_frame
		vy = maxf(vy, car.linear_velocity.y)
	return vy

# 测试用的墙（静态碰撞体，层 1）：测试路段 ds 处、横向 lat、沿赛道长 length 米、高 3 米、厚 1 米（v2.14 去掉了护墙，测试自己立墙）
static func _wall(m, ds: float, lat: float, length: float) -> StaticBody3D:
	var tr: Track = m.world.track
	var p := tr.point(ItemTest._s0 + ds, lat)
	tr.query(p, -1)
	var yaw := atan2(tr.q_dir.y, tr.q_dir.x)
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(length, 3.0, 1.0)
	cs.shape = bx
	body.add_child(cs)
	m.add_child(body)
	body.global_transform = Transform3D(Basis(Vector3.UP, -yaw), Vector3(p.x, ItemTest._gy(m.car, p) + 1.5, p.z))
	return body

# ------------------------------------------------------------------ 每个道具（ItemTest.run 对 26–45 + dud 调）
static func case(m, id: String) -> String:
	_msg("")
	match id:
		"laser":
			return await _laser(m)
		"boomerang":
			return await _boomerang(m)
		"glove":
			return await _glove(m)
		"sticky":
			return await _sticky(m)
		"harpoon":
			return await _harpoon(m)
		"sentry":
			return await _sentry(m)
		"reflector":
			return await _reflector(m)
		"cleanse":
			return await _cleanse(m)
		"airbag":
			return await _airbag(m)
		"dash":
			return await _dash(m)
		"fan":
			return await _fan(m)
		"bumper":
			return await _bumper(m)
		"cows":
			return await _cows(m)
		"remote":
			return await _remote(m)
		"steal":
			return await _steal(m)
		"prank":
			return await _prank(m)
		"dud":
			return await _dud(m)
		"undo":
			return await _undo(m)
		"bullet":
			return await _bullet(m)
		"zipline":
			return await _zipline(m)
		"allterrain":
			return await _allterrain(m)
	return "没有这个道具的测试"

# 激光：假使用者在车后 30 米对准自己，蓄力 0.25 秒后车速 × 0.65，至少 0.6 秒后第二下；护盾只挡第一下
static func _laser(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	var res := []
	for shield in [false, true]:
		await ItemTest._place(m, 60.0, 40.0, 0.0)
		var fp := _fake(m, -30.0, 0.0)
		if shield:
			car.use_shield()
		var h0 := _hit(items, "laser")
		var b0 := _blk(items, "laser")
		items.on_event(_ev_at("laser", fp, ItemTest._fwd(m)))
		var t0 := Net.now()
		var t1 := -1.0
		var t2 := -1.0
		var v0 := 0.0
		var v1 := 0.0
		var n_prev := 0
		while Net.now() - t0 < 2.0:
			ItemTest._inputs(car, 0.0, 0.0, 0.0, false)
			var vb := car.speed
			await m.get_tree().physics_frame
			var n := _hit(items, "laser") - h0 + _blk(items, "laser") - b0
			if n > n_prev:
				if n_prev == 0:
					t1 = Net.now() - t0
					v0 = vb
				else:
					t2 = Net.now() - t0
				n_prev = n
			if t1 > 0.0 and v1 == 0.0 and Net.now() - t0 > t1 + 0.06:
				v1 = car.speed
		res.append({"n": n_prev, "t1": t1, "t2": t2, "k": v1 / maxf(v0, 0.01), "hit": _hit(items, "laser") - h0, "blk": _blk(items, "laser") - b0, "sh": car.shield_t > 0.0})
		await ItemTest._restore(m)
	var a: Dictionary = res[0]
	var b: Dictionary = res[1]
	_msg("车后 30 米的激光：%.2f 秒第一下（蓄力 0.25）、车速 × %.2f（0.65），%.2f 秒第二下，共 %d 下；开护盾：挡下 %d 下、中 %d 下、护盾还在 %s" % [
		float(a["t1"]), float(a["k"]), float(a["t2"]), int(a["n"]), int(b["blk"]), int(b["hit"]), b["sh"]])
	if not (int(a["n"]) == 2 and float(a["t1"]) > 0.22 and float(a["t1"]) < 0.45 and float(a["t2"]) - float(a["t1"]) > 0.58 and float(a["k"]) > 0.55 and float(a["k"]) < 0.75):
		return "激光不对"
	if not (int(b["blk"]) == 1 and int(b["hit"]) == 1 and not bool(b["sh"])):
		return "护盾不是只挡第一下"
	return ""

# 回旋镖：假使用者在前方 50 米、车头朝自己：去程、回程各中一次
static func _boomerang(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	await ItemTest._place(m, 0.0, 40.0, 0.0)
	var fp := _fake(m, 50.0, 0.0, true)
	var h0 := _hit(items, "boomerang")
	items.on_event(_ev_at("boomerang", fp, -ItemTest._fwd(m), {"v": 0.0}))
	var first := -1.0
	var second := -1.0
	var t0 := Net.now()
	var n_prev := 0
	while Net.now() - t0 < 3.2:
		ItemTest._inputs(car, 0.0, 0.0, 0.0, false)
		await m.get_tree().physics_frame
		var n := _hit(items, "boomerang") - h0
		if n > n_prev:
			if n_prev == 0:
				first = Net.now() - t0
			else:
				second = Net.now() - t0
			n_prev = n
	var gone := items.x.booms.is_empty()
	_msg("前方 50 米朝自己扔：%.2f 秒去程中一次、%.2f 秒回程中一次，共 %d 次；最后飞走 %s" % [first, second, n_prev, gone])
	if not (n_prev == 2 and first > 0.6 and first < 1.0 and second > first and gone):
		return "回旋镖不对"
	return ""

# 拳击手套：假使用者在左边 6 米：0.15 秒后横向速度 ≥ 15 m/s，1 秒内横移 > 6 米
static func _glove(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	await ItemTest._place(m, 0.0, 40.0, 0.0)
	var fp := _fake(m, 0.0, -6.0)
	var r := car.global_transform.basis.z
	r = Vector3(r.x, 0.0, r.z).normalized()
	var p0 := car.global_position
	var h0 := _hit(items, "glove")
	var t0 := Net.now()
	items.on_event(_ev_at("glove", fp, r, {"side": 1}))
	# 出拳延迟按真实时间算，慢帧时固定数量的物理步可能已越过命中时刻。
	var first := -1.0
	while Net.now() - t0 < 0.22:
		await m.get_tree().physics_frame
		if first < 0.0 and _hit(items, "glove") > h0:
			first = Net.now() - t0
	var lv := car.linear_velocity.dot(r)
	await ItemTest._sec(m, 0.85)
	var dx := (car.global_position - p0).dot(r)
	_msg("左边 6 米出拳：%.3f 秒首次命中，横向速度 %.1f m/s（要 ≥ 15），1 秒横移 %.1f 米（要 > 6）" % [first, lv, dx])
	if not (first >= Items.pf("glove", "delay", 0.15) and _hit(items, "glove") - h0 == 1 and lv >= 15.0 and dx > 6.0):
		return "拳击手套不对"
	return ""

# 粘弹：粘上；收到 det 后竖直速度 ≥ 9；不发 det 则 fuse（6）秒自己爆；清障波能拆
static func _sticky(m) -> String:
	var items: Items = m.items
	var x: Items214 = items.x
	var car: Car = m.car
	var fuse := Items.pf("sticky", "fuse", 6.0)
	# 1) 粘上 → 使用者引爆
	await ItemTest._place(m, 40.0, 40.0, 0.0)
	var fp := _fake(m, -20.0, 0.0)
	var e := _ev_at("sticky", fp, ItemTest._fwd(m), {"to": [0]})
	items.on_event(e)
	await ItemTest._sec(m, Items.pf("sticky", "flight", 0.5) + 0.1)
	var stuck := x.bombs.size() == 1 and int(x.bombs[0]["state"]) == 1
	var b0 := int(items.stats.get("hit_sticky_boom", 0))
	items.on_event(ItemTest._ev("det", {"ref": int(e["id"])}))
	var vy1: float = await _vy_max(m, 0.4)
	var blew1 := int(items.stats.get("hit_sticky_boom", 0)) - b0
	await ItemTest._restore(m)
	# 2) 不发 det：fuse 秒后自己爆
	await ItemTest._place(m, 20.0, 40.0, 0.0)
	fp = _fake(m, -20.0, 0.0)
	items.on_event(_ev_at("sticky", fp, ItemTest._fwd(m), {"to": [0]}))
	await ItemTest._sec(m, Items.pf("sticky", "flight", 0.5) + fuse - 0.4)
	var early := int(items.stats.get("hit_sticky_boom", 0)) - b0 - blew1
	var vy2: float = await _vy_max(m, 0.8)
	var blew2 := int(items.stats.get("hit_sticky_boom", 0)) - b0 - blew1
	await ItemTest._restore(m)
	# 3) 粘上后自己用清障波：拆掉，不爆
	await ItemTest._place(m, 20.0, 40.0, 0.0)
	fp = _fake(m, -20.0, 0.0)
	items.on_event(_ev_at("sticky", fp, ItemTest._fwd(m), {"to": [0]}))
	await ItemTest._sec(m, Items.pf("sticky", "flight", 0.5) + 0.2)
	var stuck3 := x.bombs.size() == 1
	ItemTest._give(items, "cleanse")
	items.use()
	var b3 := int(items.stats.get("hit_sticky_boom", 0))
	await ItemTest._sec(m, fuse + 0.3)
	var blew3 := int(items.stats.get("hit_sticky_boom", 0)) - b3
	_msg("粘上 %s，收到 det 爆 %d 次、向上 %.1f m/s；不发 det：%.0f 秒前没爆（%d）、到时自己爆 %d 次、向上 %.1f m/s；清障波拆掉：粘着 %s、之后不爆（%d）" % [
		stuck, blew1, vy1, fuse, early, blew2, vy2, stuck3, blew3])
	if not (stuck and blew1 == 1 and vy1 >= 9.0):
		return "引爆不对"
	if not (early == 0 and blew2 == 1 and vy2 >= 9.0):
		return "不会自己爆"
	if not (stuck3 and blew3 == 0):
		return "清障波拆不掉"
	return ""

# 鱼叉：0.6 秒内车速掉 ≥ 15 m/s；把假使用者放到前面也从不变快
static func _harpoon(m) -> String:
	var items: Items = m.items
	var x: Items214 = items.x
	var car: Car = m.car
	await ItemTest._place(m, 100.0, 30.0, 0.0)
	var fp := _fake(m, -30.0, 0.0)
	items.on_event(_ev_at("harpoon", fp, ItemTest._fwd(m), {"to": [0]}))
	var t0 := Net.now()
	while x.yank_from < 0 and Net.now() - t0 < 1.5:
		ItemTest._inputs(car, 0.0, 0.0, 0.0, false)
		await m.get_tree().physics_frame
	var hooked := x.yank_from >= 0
	var v0 := car.speed
	await ItemTest._sec(m, Items.pf("harpoon", "yank_s", 0.6))
	var drop := v0 - car.speed
	await ItemTest._restore(m)
	# 使用者在前面：拽的方向会帮自己往前，那部分去掉，只会变慢
	await ItemTest._place(m, 100.0, 30.0, 0.0)
	fp = _fake(m, 40.0, 0.0)
	var vs := car.speed
	var vmax := 0.0
	items.on_event(_ev_at("harpoon", fp, -ItemTest._fwd(m), {"to": [0]}))
	for i in 150:
		ItemTest._inputs(car, 0.0, 0.0, 0.0, false)
		await m.get_tree().physics_frame
		vmax = maxf(vmax, car.speed)
	_msg("钩住了 %s，0.6 秒车速掉 %.1f m/s（要 ≥ 15）；使用者在前面：最高 %.1f m/s（开始 %.1f，不能变快）" % [hooked, drop, vmax, vs])
	if not (hooked and drop >= 15.0):
		return "拽得不够"
	if vmax > vs + 0.3:
		return "被拽得变快了"
	return ""

# 哨戒炮：停在炮台前 25 米，3 发里至少中 1 发；以 30 m/s 正对炮台开过去：撞上扣速、炮台消失（记“已吃掉”，联机时发 hit）
static func _sentry(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	ItemTest._clear_hazards(items)
	await ItemTest._place(m, 0.0, 30.0, 0.0)
	var h0 := _hit(items, "sentry")
	ItemTest._drop_ahead(m, "sentry", 25.0, 0.0)
	await ItemTest._sec(m, Items.pf("sentry", "arm", 0.8) + Items.pf("sentry", "every", 0.7) * 2.0 + 0.4)
	var shot := _hit(items, "sentry") - h0
	ItemTest._clear_hazards(items)
	for b in items.x.bullets:
		items.x.fx.release(b["node"])
	items.x.bullets.clear()
	await ItemTest._place(m, 108.0, 30.0, 0.0)
	ItemTest._drop_ahead(m, "sentry", 20.0, 0.0)
	var key := ""
	for h in items.hazards:
		if String(h["kind"]) == "sentry":
			key = "%d/%d" % [int(h["owner"]), int(h["id"])]
	var v0 := car.kmh
	var h1 := _hit(items, "sentry")
	var vmin := 1e9
	for i in 120:
		ItemTest._inputs(car, 0.3, 0.0, 0.0, false)
		await m.get_tree().physics_frame
		vmin = minf(vmin, car.kmh)
	var rammed := _hit(items, "sentry") - h1
	var gone := true
	for h in items.hazards:
		if String(h["kind"]) == "sentry":
			gone = false
	_msg("停在 25 米外：3 发中 %d 发；30 m/s 撞上：中招 %d、车速 %.0f → 最低 %.0f km/h、炮台没了 %s、记成已吃掉 %s" % [shot, rammed, v0, vmin, gone, items.dead.has(key)])
	if not (shot >= 1 and shot <= 3):
		return "炮台没打中"
	if not (rammed == 1 and gone and items.dead.has(key) and vmin < v0 * 0.9):
		return "撞炮台不对"
	return ""

# 反弹镜：开着收一发导弹 → 不中招、发出 reflect、镜子用掉；第二发照常中。护盾和镜子都在：先镜子、护盾留着
static func _reflector(m) -> String:
	var items: Items = m.items
	var x: Items214 = items.x
	var car: Car = m.car
	await ItemTest._place(m, 60.0, 40.0, 0.0)
	ItemTest._give(items, "reflector")
	items.use()
	car.use_shield()
	var ready := x.mirror_ready()
	var r0 := int(items.stats.get("reflect_tx", 0))
	var h0 := _hit(items, "missile")
	items.on_event(_ev_at("missile", ItemTest._ahead(m, -30.0, 0.0), ItemTest._fwd(m), {"to": [0]}))
	await ItemTest._sec(m, Items._flight("missile") + 0.2)
	var refl := int(items.stats.get("reflect_tx", 0)) - r0
	var hit1 := _hit(items, "missile") - h0
	var used := not x.mirror_ready()
	var sh := car.shield_t > 0.0
	car.shield_t = 0.0
	items.on_event(_ev_at("missile", ItemTest._ahead(m, -30.0, 0.0), ItemTest._fwd(m), {"to": [0]}))
	await ItemTest._sec(m, Items._flight("missile") + 0.2)
	var hit2 := _hit(items, "missile") - h0
	_msg("镜子开着 %s：第一发导弹弹回 %d 次、中招 %d、镜子用掉 %s、护盾还在 %s；第二发中招 %d" % [ready, refl, hit1, used, sh, hit2])
	if not (ready and refl == 1 and hit1 == 0 and used and sh and hit2 == 1):
		return "反弹镜不对"
	return ""

# 清障波：在 10 / 30 / 50 米各放一滩油 → 只剩 50 米那滩；身上的钉刺带、缩小、墨汁都清掉
static func _cleanse(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	ItemTest._clear_hazards(items)
	await ItemTest._place(m, 0.0, 30.0, 0.0)
	for ds in [10.0, 30.0, 50.0]:
		ItemTest._drop_ahead(m, "oil", float(ds), 0.0)
	car.hit_spikes(0.95, 5.0, 0.7, 0.7, 0.3)
	car.hit_thunder(1.0, 0.0, 5.0, 0.7, 0.7, 0.5)
	items.fx.ink_splat(3, 0.3, 5.0, 1.0, 7)
	await ItemTest._frames(m, 3)
	var before := items.hazards.size()
	ItemTest._give(items, "cleanse")
	items.use()
	await ItemTest._frames(m, 3)
	var left := items.hazards.size()
	var far := false
	if left == 1:
		var hp: Vector3 = items.hazards[0]["pos"]
		far = Vector2(hp.x - car.global_position.x, hp.z - car.global_position.z).length() > 45.0
	_msg("放了 %d 滩油，清完剩 %d 滩（50 米那滩 %s）；钉刺带 %.1f、缩小 %.1f、墨汁 %s" % [before, left, far, car.spike_t, car.thunder_t, items.fx.ink_active()])
	if not (before == 3 and left == 1 and far):
		return "清的范围不对"
	if car.spike_t > 0.0 or car.thunder_t > 0.0 or items.fx.ink_active():
		return "身上的负面没清掉"
	return ""

# 安全气囊：120 km/h、30° 撞墙（测试自己立的墙）：不按公式扣速、失速 0、不起飞；路障墙不扣速、撞碎
static func _airbag(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	var tr: Track = m.world.track
	var wall := _wall(m, 70.0, 6.0, 80.0)
	await ItemTest._place(m, 0.0, 40.0, -2.0)
	ItemTest._give(items, "airbag")
	items.use()
	# 车头往右偏 30°、120 km/h
	var p := tr.point(ItemTest._s0 + 40.0, -2.0)
	tr.query(p, -1)
	var yaw := atan2(tr.q_dir.y, tr.q_dir.x) + deg_to_rad(30.0)
	var v := 120.0 / 3.6
	car.teleport(Vector3(p.x, ItemTest._gy(car, p) + 0.1, p.z), yaw, Vector3(cos(yaw), 0.0, sin(yaw)) * v)
	await ItemTest._frames(m, 2)
	var l0 := car.launches
	var bh0 := car.bag_hits
	var stun := 0.0
	var vmin := 1e9
	for i in 120:
		ItemTest._inputs(car, 0.0, 0.0, 0.0, false)
		await m.get_tree().physics_frame
		stun = maxf(stun, car.stun_t)
		vmin = minf(vmin, car.speed)
	var bounced := car.bag_hits - bh0
	var launched := car.launches - l0
	wall.queue_free()
	# 路障墙：100 km/h 冲过去，车速不掉、墙碎了
	await ItemTest._place(m, 100.0, 30.0, 0.0)
	car.bag_t = Items.pf("airbag", "dur", 10.0)
	ItemTest._drop_ahead(m, "barrier", 20.0, 0.0)
	var vb := car.kmh
	var vbmin := 1e9
	for i in 120:
		ItemTest._inputs(car, 0.3, 0.0, 0.0, false)
		await m.get_tree().physics_frame
		vbmin = minf(vbmin, car.kmh)
	var bar_left := false
	for h in items.hazards:
		if String(h["kind"]) == "barrier":
			bar_left = true
	_msg("气囊撞墙（120 km/h、30°）：弹开 %d 次、最低 %.1f m/s（撞前 %.1f）、失速 %.2f 秒、起飞 %d 次；冲路障墙：%.0f → 最低 %.0f km/h、墙还在 %s" % [
		bounced, vmin, v, stun, launched, vb, vbmin, bar_left])
	if not (bounced >= 1 and stun == 0.0 and launched == 0 and vmin > v * 0.55):
		return "气囊撞墙不对"
	if bar_left or vbmin < vb * 0.95:
		return "气囊冲路障墙不对"
	return ""

# 侧闪：0.5 秒内横移 ≥ 4 米；这 0.5 秒里压油渍不中招（侧闪的无敌）
static func _dash(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	var tr: Track = m.world.track
	ItemTest._clear_hazards(items)
	await ItemTest._place(m, 60.0, 40.0, -3.0)
	tr.query(car.global_position, -1)
	var lat0 := tr.q_lat
	ItemTest._give(items, "dash")
	items.use()
	var ifr := car.iframe_t > 0.0
	ItemTest._drop_ahead(m, "oil", 2.5, 1.0)
	var ho := _hit(items, "oil")
	var io := int(items.stats.get("immune_oil", 0))
	await ItemTest._sec(m, 0.5)
	tr.query(car.global_position, -1)
	var dlat := tr.q_lat - lat0
	var dodge := int(items.stats.get("immune_oil", 0)) - io
	_msg("侧闪（往右）：无敌 %s，0.5 秒横移 %.1f 米（要 ≥ 4）；压上油渍没中招（免疫 %d、中招 %d）" % [ifr, dlat, dodge, _hit(items, "oil") - ho])
	if not (ifr and dlat >= 4.0 and dodge == 1 and _hit(items, "oil") == ho):
		return "侧闪不对"
	return ""

# 大风扇：50 m/s 穿过风区，横移 ≥ 5 米
static func _fan(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	var tr: Track = m.world.track
	ItemTest._clear_hazards(items)
	await ItemTest._place(m, 180.0, 10.0, -6.0)
	var p := ItemTest._ahead(m, 60.0, 6.0)
	tr.query(p, -1)
	var d := Vector3(tr.q_dir.x, 0.0, tr.q_dir.y).normalized()
	items.on_event(_ev_at("fan", p, d, {"side": 1}))
	tr.query(car.global_position, -1)
	var lat0 := tr.q_lat
	for i in 216:
		ItemTest._inputs(car, 1.0, 0.0, 0.0, false)
		await m.get_tree().physics_frame
	tr.query(car.global_position, -1)
	var dl := tr.q_lat - lat0
	_msg("50 m/s 穿过风区（往右吹）：横移 %.1f 米（要 ≥ 5）" % dl)
	if dl < 5.0:
		return "风不够大"
	return ""

# 弹力蘑菇：30 m/s 正面撞 → 沿原方向的速度 ≤ −20 m/s
static func _bumper(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	ItemTest._clear_hazards(items)
	await ItemTest._place(m, 108.0, 20.0, 0.0)
	ItemTest._drop_ahead(m, "bumper", 25.0, 0.0)
	var f := ItemTest._fwd(m)
	var h0 := _hit(items, "bumper")
	var vmin := 1e9
	for i in 150:
		ItemTest._inputs(car, 0.0, 0.0, 0.0, false)
		await m.get_tree().physics_frame
		vmin = minf(vmin, car.linear_velocity.dot(f))
	_msg("30 m/s 正面撞弹力蘑菇：沿原方向最低 %.1f m/s（要 ≤ −20），中招 %d" % [vmin, _hit(items, "bumper") - h0])
	if not (vmin <= -20.0 and _hit(items, "bumper") - h0 == 1):
		return "没被弹回去"
	return ""

# 牛群里挑一头 dt 秒后离路中线最近的（横向按规格14 §8.2 42 的三角波算）
static func _cow_pick(h: Dictionary, dt: float) -> int:
	var best := 0
	var bl := 1e9
	for k in (h["cows"] as Array).size():
		var lat := absf(_cow_lat_now(h, k, dt))
		if lat < bl:
			bl = lat
			best = k
	return best

static func _cow_lat_now(h: Dictionary, k: int, dt: float) -> float:
	var c: Dictionary = (h["cows"] as Array)[k]
	return Items214.cow_lat(float(c["s0"]), float(c["ph"]), float(h["age"]) + dt, Items214.ROAD_HW + Items.pf("cows", "edge", 6.0), Items.pf("cows", "walk_v", 2.5))

# 牛群：seed 123456 的摆法和规格的对照一样；撞牛后车速 × 0.6
static func _cows(m) -> String:
	var items: Items = m.items
	var x: Items214 = items.x
	var car: Car = m.car
	var tr: Track = m.world.track
	var lay := Items214.cow_layout(123456, int(Items.pf("cows", "n", 6.0)), Items.pf("cows", "spread", 12.0))
	var lay_bad: Array = []
	var txt := PackedStringArray()
	for i in lay.size():
		var c: Dictionary = lay[i]
		txt.append("%+.3f %s %.4f" % [float(c["off"]), "左" if float(c["s0"]) < 0.0 else "右", float(c["ph"])])
		var ref: Array = COW_REF[i] if i < COW_REF.size() else [0.0, 0.0, 0.0]
		if absf(float(c["off"]) - float(ref[0])) > 0.001 or float(c["s0"]) != float(ref[1]) or absf(float(c["ph"]) - float(ref[2])) > 0.0001:
			lay_bad.append(i)
	print("[ITEM] layout 牛群 seed=123456 n=%d spread=%.0f：%s" % [lay.size(), Items.pf("cows", "spread", 12.0), " | ".join(txt)])
	ItemTest._clear_hazards(items)
	await ItemTest._place(m, 0.0, 20.0, 0.0)
	var p := ItemTest._ahead(m, 40.0, 0.0)
	tr.query(p, -1)
	var d := Vector3(tr.q_dir.x, 0.0, tr.q_dir.y).normalized()
	items.on_event(_ev_at("cows", p, d, {"seed": 123456}))
	await ItemTest._frames(m, 2)
	var h: Dictionary = items.hazards[items.hazards.size() - 1]
	# 挑一头 0.4 秒后走在路上的牛（路肩外有护栏碰撞带 / 树，车开不过去；UE 的测试同样挑路上的那头）：
	# 车放到它后面 15 × 0.4 米、沿赛道 15 m/s 开过去
	var ci := _cow_pick(h, 0.4)
	var ci_lat := _cow_lat_now(h, ci, 0.4)
	var q := x.cow_pos(h, ci, float(h["age"]) + 0.4)
	var yaw := atan2(d.z, d.x)
	var cp := q - d * (15.0 * 0.4)
	car.teleport(Vector3(cp.x, ItemTest._gy(car, cp) + 0.1, cp.z), yaw, d * 15.0)
	var h0 := _hit(items, "cows")
	var vb := 0.0
	var va := 0.0
	var hit_at := -1
	for i in 90:
		ItemTest._inputs(car, 0.0, 0.0, 0.0, false)
		var v_before := Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
		await m.get_tree().physics_frame
		if hit_at < 0 and _hit(items, "cows") > h0:
			hit_at = i
			vb = v_before
		if hit_at >= 0 and i == hit_at + 3:
			va = Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
	var knocked := bool(((h["cows"] as Array)[ci] as Dictionary)["knock"])
	var k := va / maxf(vb, 0.01)
	_msg("seed 123456 摆法和规格对照 %s；撞上 %d 号牛（横向 %+.1f m）：中招 %d、牛飞了 %s、车速 × %.2f（0.6）" % ["一样" if lay_bad.is_empty() else "不一样 %s" % str(lay_bad), ci, ci_lat, _hit(items, "cows") - h0, knocked, k])
	if not lay_bad.is_empty():
		return "牛群摆法和规格对照不一样"
	if not (_hit(items, "cows") - h0 == 1 and knocked and k > 0.5 and k < 0.7):
		return "撞牛不对"
	return ""

# 遥控器：假使用者的记录给方波横摆 ±0.5 rad/s，自己的横摆跟上（误差 < 0.1 rad/s）、方向输入无效；3 秒后恢复
static func _remote(m) -> String:
	var items: Items = m.items
	var x: Items214 = items.x
	var car: Car = m.car
	await ItemTest._place(m, 40.0, 40.0, -4.0)
	var fp := _fake(m, -20.0, 0.0)
	items.test_recs = {1: {"yaw": 0.5, "age": 0.0, "fx": 0, "flags": 0, "dist": 0.0, "pos": fp, "fin": false}}
	items.on_event(_ev_at("remote", fp, ItemTest._fwd(m), {"to": [0]}))
	await ItemTest._sec(m, Items.pf("remote", "flight", 0.3) + 0.05)
	var locked := car.it_steer_lock
	var errs := []
	for want in [0.5, -0.5]:
		(items.test_recs[1] as Dictionary)["yaw"] = want
		var e := 0.0
		for i in 96:
			# 方向打满反方向（要无效）
			ItemTest._inputs(car, 0.25, 0.0, -signf(float(want)), false)
			await m.get_tree().physics_frame
			if i >= 60:
				e = maxf(e, absf(-car.angular_velocity.y - float(want)))
		errs.append(e)
	await ItemTest._sec(m, maxf(0.1, Items.pf("remote", "dur", 3.0) - 1.6 + 0.2))
	var released := not car.it_steer_lock and x.remote_from < 0
	ItemTest._inputs(car, 0.2, 0.0, 1.0, false)
	await ItemTest._frames(m, 24)
	var steer_ok := car.steer > 0.3
	items.test_recs = {}
	_msg("遥控上 %s：跟 +0.5 rad/s 误差 %.3f、跟 −0.5 误差 %.3f（要 < 0.1，方向打满反方向无效）；3 秒后放开 %s、方向恢复 %s" % [locked, float(errs[0]), float(errs[1]), released, steer_ok])
	if not (locked and float(errs[0]) < 0.1 and float(errs[1]) < 0.1):
		return "横摆没跟上"
	if not (released and steer_ok):
		return "没恢复"
	return ""

# 顺手牵羊（受害者本机）：手里正是这件 → 清掉；手里不是（give 还在路上）→ 宽限内收到这件的 give 丢掉；偷之后自己又捡的箱子发的照收
static func _steal(m) -> String:
	var items: Items = m.items
	var x: Items214 = items.x
	var to_me: int = m.net.slot if m.net != null else -1
	ItemTest._give(items, "nitro")
	items.on_event(ItemTest._ev("steal", {"to": [0], "item": "nitro"}))
	var a := items.held == ""
	items.held = ""
	x.pick_t = Net.now() - 1.0
	items.on_event(ItemTest._ev("steal", {"to": [0], "item": "missile"}))
	items.on_event(ItemTest._ev("give", {"to": to_me, "box": 3, "item": "missile"}))
	var b := items.held == ""
	items.on_event(ItemTest._ev("steal", {"to": [0], "item": "oil"}))
	x.pick_t = Net.now() + 0.001
	items.on_event(ItemTest._ev("give", {"to": to_me, "box": 2, "item": "oil"}))
	var c := items.held == "oil"
	items.held = ""
	# 使用者：落空（没人拿着道具）
	var m0 := int(items.stats["miss"])
	ItemTest._give(items, "steal")
	items.use()
	var d := int(items.stats["miss"]) == m0 + 1 and items.held == ""
	_msg("手里正是被偷的那件 → 清掉 %s；give 还在路上 → 宽限内丢掉 %s；偷之后又捡的箱子 → 照收 %s；不联机用 → 落空 %s" % [a, b, c, d])
	if not (a and b and c and d):
		return "顺手牵羊不对"
	return ""

# 恶作剧（受害者本机）：手里有道具 → 换成哑炮；手里空着 → 宽限内收到之前捡的箱子的 give 也换成哑炮，道具雨（box −1）照收
static func _prank(m) -> String:
	var items: Items = m.items
	var x: Items214 = items.x
	var to_me: int = m.net.slot if m.net != null else -1
	ItemTest._give(items, "oil")
	items.on_event(ItemTest._ev("prank", {"to": [0]}))
	var a := items.held == "dud"
	items.held = ""
	x.pick_t = Net.now() - 1.0
	items.on_event(ItemTest._ev("prank", {"to": [0]}))
	items.on_event(ItemTest._ev("give", {"to": to_me, "box": 2, "item": "spikes"}))
	var b := items.held == "dud"
	items.held = ""
	items.on_event(ItemTest._ev("give", {"to": to_me, "box": -1, "item": "glue"}))
	var c := items.held == "glue"
	items.held = ""
	_msg("手里有油渍 → 换成哑炮 %s；手里空着、之前捡的箱子的 give → 哑炮 %s；道具雨的 give 照收 %s" % [a, b, c])
	if not (a and b and c):
		return "恶作剧不对"
	return ""

# 哑炮：用了只喷彩带（车上什么效果都没有）
static func _dud(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	await ItemTest._place(m, 60.0, 40.0, 0.0)
	var v0 := car.kmh
	var u0 := int(items.stats["used"])
	ItemTest._give(items, "dud")
	var ok := items.use()
	await ItemTest._frames(m, 6)
	_msg("用了 %s、手里空了 %s、车速 %.0f → %.0f km/h、效果位 %d" % [ok, items.held == "", v0, car.kmh, car.fx_bits()])
	if not (ok and items.held == "" and int(items.stats["used"]) == u0 + 1 and car.item_fx_bits() == 0 and absf(car.kmh - v0) < 3.0):
		return "哑炮不对"
	return ""

# ------------------------------------------------------------------ B 段（规格14 §8.5）
# 把车摆到样条 ss 处（横偏 lat、车速 kmh、沿赛道），门的状态按“沿赛道正常开到这里”同步
static func _put_s(m, ss: float, lat: float, kmh: float) -> void:
	var car: Car = m.car
	var tr: Track = m.world.track
	var q := tr.point(ss, lat)
	var yaw := tr.yaw_s(ss)
	ItemTest._inputs(car, 0.0, 0.0, 0.0, false)
	car.teleport(Vector3(q.x, ItemTest._gy(car, q) + 0.1, q.z), yaw, Chaos.dir3(tr, ss, lat) * (kmh / 3.6))
	Chaos._race_sync(m, ss)
	await ItemTest._frames(m, 3)

# 测试用的板（静态碰撞体，层 1；road = 带路面元数据），返回节点（测完 queue_free）
static func _plate(m, center: Vector3, size: Vector3, road: bool) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = size
	cs.shape = bx
	if road:
		cs.set_meta("road", true)
	body.add_child(cs)
	m.add_child(body)
	body.global_position = center
	return body

# 33 后悔药：直道开 3 秒后用 → 位置和 3 秒前那份差 < 1 米、车速差 < 1 m/s、门状态 = 那时的；过门 0 后 0.3 秒内用 → 不能用、道具留着
static func _undo(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	var sc: Score = m.score
	var bb := items.x.b
	if not sc.race.on:
		return "不在竞速里（测试图没有门？）"
	await ItemTest._place(m, 80.0, 20.0, 1.5)
	await ItemTest._run(m, 3.3, 0.5, 0.0, true)
	var want := bb.undo_pick()
	if want.is_empty():
		return "开了 3 秒还没有能回去的存档"
	var age := Net.now() - float(want["t"])
	ItemTest._give(items, "undo")
	var used := items.use()
	await ItemTest._frames(m, 1)
	var wp: Vector3 = want["pos"]
	var wv: Vector3 = want["vel"]
	var dpos := car.global_position.distance_to(wp)
	var dv := absf(car.linear_velocity.length() - wv.length())
	var lp := float(want["prog"]) - float(sc.lap - 1) * sc.race.cp.route_m
	var gate_ok := sc.race.started and sc.race.last == sc.race.cp.seg_of(lp) and absf(sc.progress_m(m.world.track) - float(want["prog"])) < 3.0
	var held_ok := items.held == ""
	# 过门 0：这一圈按满 15 秒算（lap_t），开过门 0 后 0.3 秒内用 → 之前的存档都在上一圈，没有能回去的
	var g0 := sc.race.cp.gs[0]
	sc.lap_t = 20.0
	await _put_s(m, g0 - 25.0, 0.0, 90.0)
	var lap0 := sc.lap
	var crossed := -1.0
	for i in 240:
		ItemTest._inputs(car, 0.6, 0.0, ItemTest._steer(m), false)
		await m.get_tree().physics_frame
		if sc.lap != lap0:
			crossed = Net.now()
			break
	await ItemTest._frames(m, 12)
	ItemTest._give(items, "undo")
	var used2 := items.use()
	var kept := items.held == "undo"
	var why := String(bb.stats.get("why", ""))
	items.held = ""
	sc.lap = lap0
	sc.lap_t = 0.0
	_msg("开 3 秒后用：回到 %.2f 秒前那份，位置差 %.2f m、车速差 %.2f m/s，门 / 进度对 %s；过门 0（第 %d 圈 → 第 %d 圈）后 0.1 秒用：能用 %s、道具留着 %s（%s）" % [
		age, dpos, dv, gate_ok, lap0, lap0 + 1, used2, kept, why])
	if not (used and held_ok and age >= 2.95 and age < 3.2 and dpos < 1.0 and dv < 1.0 and gate_ok and crossed > 0.0 and not used2 and kept):
		return "后悔药不对"
	return ""

# 36 子弹头：1 秒内车速 ≥ 极速 × 1.2；离样条横向收到 < 2 米；中招全免（bit5）；最后一圈离终点 30 米交还
static func _bullet(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	var sc: Score = m.score
	var tr: Track = m.world.track
	var bb := items.x.b
	if not sc.race.on:
		return "不在竞速里（测试图没有门？）"
	await ItemTest._place(m, 80.0, 20.0, 3.0)
	ItemTest._give(items, "bullet")
	var used := items.use()
	var top := float(car.info["top"]) / 3.6
	var v1 := 0.0
	var lat_max := 0.0
	var bit5 := true
	var guard := true
	for i in 500:
		ItemTest._inputs(car, 0.0, 1.0, -1.0, true)          # 乱按：子弹头不读输入
		await m.get_tree().physics_frame
		if i == 119:
			v1 = car.speed
		tr.query(car.global_position, car.hint)
		if i >= 240 and bb.bul_until > 0.0:
			lat_max = maxf(lat_max, absf(tr.q_lat))
		if bb.bul_until > 0.0:
			bit5 = bit5 and (car.fx_bits() & 32) != 0
			guard = guard and items.x.immune()
	var ended := bb.bul_until <= 0.0
	await ItemTest._frames(m, 90)
	var back := car.it_auto == 0 and car.it_lock_v <= 0.0 and (car.fx_bits() & 32) == 0
	# 最后一圈离终点（门 0）还有 80 米时用：离终点 < 30 米就交还（之后马上挪走，不真的冲线）
	sc.lap_t = 0.0
	var g0 := sc.race.cp.gs[0]
	await _put_s(m, g0 - 80.0, 0.0, 100.0)
	var lap0 := sc.lap
	sc.lap = sc.laps_total
	ItemTest._give(items, "bullet")
	var used2 := items.use()
	var rem := -1.0
	for i in 240:
		await m.get_tree().physics_frame
		if bb.bul_until <= 0.0:
			rem = float(sc.laps_total) * sc.route_len(tr) - sc.progress_m(tr)
			break
	await ItemTest._place(m, 0.0, 20.0, 0.0)
	sc.lap = lap0
	sc.finished = false
	items.x.b.stop()
	_msg("1 秒后 %.1f m/s（极速 %.1f × 1.2 = %.1f），2–4 秒离样条最远 %.2f m，bit5 一直亮 %s、免疫 %s，4 秒到期交还 %s / 之后操控还回来 %s；最后一圈离终点 80 米用、离终点 %.1f 米时交还" % [
		v1, top, top * 1.2, lat_max, bit5, guard, ended, back, rem])
	if not (used and v1 >= top * 1.2 and lat_max < 2.0 and bit5 and guard and ended and back and used2 and rem > 0.0 and rem <= 30.0):
		return "子弹头不对"
	return ""

# 37 滑索：在下一个门前 25 ± 3 米松开；离门 < 40 米不能用；立一堵高墙挡住 → 不能用
static func _zipline(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	var sc: Score = m.score
	var bb := items.x.b
	if not sc.race.on:
		return "不在竞速里（测试图没有门？）"
	var cp := sc.race.cp
	# 找一处能用的：下一个门前 150 / 120 / 100 / 80 米（直线不被地形挡住）
	var gi := 1
	var gs := cp.gs[gi]
	var pick := -1.0
	var why := ""
	for back in [150.0, 120.0, 100.0, 80.0]:
		await _put_s(m, gs - float(back), 0.0, 60.0)
		gi = sc.race.next
		var pl := bb.zip_plan()
		why = String(pl["why"])
		if why == "":
			pick = float(back)
			break
	if pick < 0.0:
		return "门前 80–150 米都用不了滑索（%s）" % why
	gs = cp.gs[gi]
	await _put_s(m, gs - pick, 0.0, 60.0)
	ItemTest._give(items, "zipline")
	var used := items.use()
	var t0 := Net.now()
	var hmax := -1e9
	for i in 720:
		ItemTest._inputs(car, 1.0, 0.0, 0.5, false)           # 乱按：滑索不读输入
		await m.get_tree().physics_frame
		hmax = maxf(hmax, car.global_position.y - ItemTest._gy(car, car.global_position))
		if not bb.zip_on:
			break
	var ride := Net.now() - t0
	var g := cp.gp[gi]
	var rel: Vector3 = bb.zip_release
	var dg := Vector2(rel.x - g.x, rel.z - g.z).length() if rel.is_finite() else -1.0
	var landed := int(bb.stats.get("zip_land", 0)) >= 1
	# 离门 50 米：|CT| = 25 < 40 → 不能用、道具留着
	await _put_s(m, gs - 50.0, 0.0, 40.0)
	ItemTest._give(items, "zipline")
	var used2 := items.use()
	var kept2 := items.held == "zipline"
	var why2 := String(bb.stats.get("why", ""))
	items.held = ""
	# 立一堵高墙（20 m 高）横在钢索中间 → 挡住、不能用
	await _put_s(m, gs - pick, 0.0, 40.0)
	var pl3 := bb.zip_plan()
	var wall: StaticBody3D = null
	var used3 := true
	var kept3 := false
	var why3 := ""
	if String(pl3["why"]) == "":
		var a: Vector3 = pl3["a"]
		var b: Vector3 = pl3["b"]
		var mid := (a + b) * 0.5
		var d := Items214._flat(b - a)
		wall = _plate(m, Vector3(mid.x, mid.y, mid.z), Vector3(2.0, 40.0, 30.0), false)
		wall.global_transform = Transform3D(Basis(Vector3.UP, -atan2(d.z, d.x)), mid)
		await ItemTest._frames(m, 2)
		ItemTest._give(items, "zipline")
		used3 = items.use()
		kept3 = items.held == "zipline"
		why3 = String(bb.stats.get("why", ""))
		items.held = ""
		wall.queue_free()
	_msg("门前 %.0f 米用：滑了 %.2f 秒、离地最高 %.1f m，松开处离门中心 %.1f m（要 25 ± 3）；离门 50 米：能用 %s、道具留着 %s（%s）；高墙挡住：能用 %s、道具留着 %s（%s）" % [
		pick, ride, hmax, dg, used2, kept2, why2, used3, kept3, why3])
	if not (used and landed and absf(dg - 25.0) <= 3.0 and hmax > 2.5 and not used2 and kept2 and why2.contains("太近") and not used3 and kept3 and why3.contains("挡")):
		return "滑索不对"
	return ""

# 38 全地形：越野板上全油门 6 秒车速 ≥ 路面板同样测试的 95%；开到水上 3 秒不复位（浮在水面上）
static func _allterrain(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	var tr: Track = m.world.track
	var bb := items.x.b
	var road := _plate(m, Vector3(3000.0, 499.0, 0.0), Vector3(9000.0, 2.0, 60.0), true)
	var off := _plate(m, Vector3(3000.0, 799.0, 0.0), Vector3(9000.0, 2.0, 60.0), false)
	await ItemTest._frames(m, 2)
	var res: Array = []
	for k in 3:
		var y := 500.1 if k == 0 else 800.1
		car.teleport(Vector3(-1200.0, y, 0.0), 0.0, Vector3(60.0 / 3.6, 0.0, 0.0))
		await ItemTest._frames(m, 2)
		if k == 2:
			ItemTest._give(items, "allterrain")
			items.use()
		for i in 720:
			ItemTest._inputs(car, 1.0, 0.0, 0.0, false)
			await m.get_tree().physics_frame
		res.append(car.speed)
		if k == 2:
			res.append(car.off_wheels)
		bb.stop()
	road.queue_free()
	off.queue_free()
	var v_road := float(res[0])
	var v_off := float(res[1])
	var v_at := float(res[2])
	# 水：测试路段上把水面临时抬到路面上方 2 米，从水面上方 1 米放下去开 3 秒（RaceArea 按 area_force 照常判）
	var cp := tr.cp
	var resets := 0
	var float_ok := false
	var wet := true
	var sink := 0.0
	if cp != null:
		var hw0 := cp.has_water
		var wy0 := cp.water_y
		var p := tr.point(ItemTest._s0 + 30.0, 0.0)
		var gy := ItemTest._gy(car, p)
		cp.has_water = true
		cp.water_y = gy + 2.0
		m.area_force = true
		var n0: int = int(m.area.resets.get("water", 0))
		ItemTest._give(items, "allterrain")
		items.use()
		car.teleport(Vector3(p.x, gy + 3.0, p.z), tr.yaw_s(ItemTest._s0 + 30.0), Chaos.dir3(tr, ItemTest._s0 + 30.0, 0.0) * 8.0)
		var ymin := 1e9
		var n_wet := 0
		for i in 360:
			ItemTest._inputs(car, 0.3, 0.0, ItemTest._steer(m), false)
			await m.get_tree().physics_frame
			if i > 60:
				ymin = minf(ymin, car.global_position.y)
				if car.water_wheels > 0:
					n_wet += 1
		wet = n_wet >= 240                       # 开出去的路要是往上坡（路面高过临时水面），后面一段会压回路面
		resets = int(m.area.resets.get("water", 0)) - n0
		sink = float(m.area.sink_t)
		float_ok = ymin > gy + 1.6
		m.area_force = false
		bb.stop()
		cp.has_water = hw0
		cp.water_y = wy0
	_msg("越野板全油门 6 秒：%.1f m/s（不开全地形 %.1f，路面板 %.1f，要 ≥ 95%%），越野车轮 %d；水上开 3 秒：浮在水面上 %s、轮子压着水 %s、落水计时 %.2f、复位 %d 次" % [
		v_at, v_off, v_road, int(res[3]), float_ok, wet, sink, resets])
	if not (v_at >= v_road * 0.95 and v_off < v_road * 0.9 and int(res[3]) == 0 and cp != null and float_ok and wet and resets == 0):
		return "全地形不对"
	return ""

# ------------------------------------------------------------------ 护盾挡一次（规格14 §8.1“谁挡得住”）：新的“中招”逐个挡一遍
static func shield_case(m, k: String) -> String:
	var items: Items = m.items
	var car: Car = m.car
	await ItemTest._place(m, 0.0 if k in ["boomerang", "glove", "cows"] else 60.0, 40.0, 0.0)
	car.use_shield()
	var b0 := _blk(items, k)
	var h0 := _hit(items, k)
	await _trigger(m, k)
	var blocked := _blk(items, k) - b0
	if blocked != 1:
		return "没挡下（%d）" % blocked
	if car.shield_t > 0.0:
		return "挡下后护盾没消失"
	if _hit(items, k) > h0 or car.it_steer_lock or items.x.yank_from >= 0:
		return "挡下了还有效果"
	return ""

# 无敌星：免疫，自己不消失
static func immune_case(m, k: String) -> String:
	var items: Items = m.items
	var car: Car = m.car
	await ItemTest._place(m, 0.0 if k in ["boomerang", "glove", "cows"] else 60.0, 40.0, 0.0)
	car.use_star(6.0, 1.15, 1.3)
	var h0 := _hit(items, k)
	await _trigger(m, k)
	if _hit(items, k) > h0:
		return "中招了"
	if car.star_t <= 0.0:
		return "无敌一次就没了"
	return ""

# 让自己中 k 一下（到中招的那一刻为止）
static func _trigger(m, k: String) -> void:
	var items: Items = m.items
	var x: Items214 = items.x
	var car: Car = m.car
	var tr: Track = m.world.track
	match k:
		"laser":
			var fp := _fake(m, -30.0, 0.0)
			items.on_event(_ev_at(k, fp, ItemTest._fwd(m)))
			await ItemTest._sec(m, Items.pf(k, "charge", 0.25) + 0.15)
		"boomerang":
			var fp2 := _fake(m, 50.0, 0.0, true)
			var blocked := _blk(items, k)
			var hits := _hit(items, k)
			items.on_event(_ev_at(k, fp2, -ItemTest._fwd(m), {"v": 0.0}))
			# 护盾只挡去程。第一下结算就检查，回程另由 _boomerang 测试。
			var deadline := Net.now() + Items.pf(k, "out_s", 0.9)
			while Net.now() < deadline and _blk(items, k) == blocked and _hit(items, k) == hits:
				await m.get_tree().physics_frame
		"glove":
			var fp3 := _fake(m, 0.0, -6.0)
			var r := car.global_transform.basis.z
			items.on_event(_ev_at(k, fp3, Vector3(r.x, 0.0, r.z).normalized(), {"side": 1}))
			await ItemTest._sec(m, 0.3)
		"sticky", "harpoon", "remote":
			var fp4 := _fake(m, -20.0, 0.0)
			items.on_event(_ev_at(k, fp4, ItemTest._fwd(m), {"to": [0]}))
			await ItemTest._sec(m, Items.pf(k, "flight", 0.5) + 0.15)
		"bumper":
			ItemTest._clear_hazards(items)
			car.linear_velocity = ItemTest._fwd(m) * 30.0
			ItemTest._drop_ahead(m, "bumper", 12.0, 0.0)
			await ItemTest._sec(m, 0.5)
		"cows":
			ItemTest._clear_hazards(items)
			var p := ItemTest._ahead(m, 30.0, 0.0)
			tr.query(p, -1)
			var d := Vector3(tr.q_dir.x, 0.0, tr.q_dir.y).normalized()
			items.on_event(_ev_at(k, p, d, {"seed": 123456}))
			await ItemTest._frames(m, 2)
			var h: Dictionary = items.hazards[items.hazards.size() - 1]
			var q := x.cow_pos(h, _cow_pick(h, 0.4), float(h["age"]) + 0.4)
			var cp := q - d * 6.0
			car.teleport(Vector3(cp.x, ItemTest._gy(car, cp) + 0.1, cp.z), atan2(d.z, d.x), d * 15.0)
			await ItemTest._sec(m, 0.6)

# ------------------------------------------------------------------ 房主账本（规格14 §8.1、§8.3、§8.5：顺手牵羊 / 恶作剧 / 反弹镜 / 粘弹引爆的竞态）
# 一个不联网的房主 Net（role = HOST，没有端口：_send 什么都不发，排队的包看 _item_out），三个人：0 房主（名次 3）、1（名次 2）、2（名次 1）
static func _host_net() -> Net:
	var n := Net.new()
	n.role = Net.Role.HOST
	n.slot = 0
	n.race_id = 7
	n.room = {"mode": "race", "items": true, "chaos": true, "phase": "race", "laps": 3, "map": "FujiSakura", "players": [
		{"slot": 0, "rank": 3, "finish_ms": -1, "name": "房主"}, {"slot": 1, "rank": 2, "finish_ms": -1, "name": "一号"}, {"slot": 2, "rank": 1, "finish_ms": -1, "name": "二号"}]}
	var t := Net.now()
	n.host_car = _rec(0, Vector3(0, 0, 0), 100.0)
	for s in [1, 2]:
		n.peers[s] = {"ip": "", "port": 0, "token": 1, "heard": t, "key": PackedByteArray(), "car": _rec(int(s), Vector3(30.0 * float(s), 0, 0), 100.0 + 30.0 * float(s)), "car_t": t}
	n.roll_fn = func(_rk: int, _nn: int, _s := -1, _box := -1) -> String: return "oil"
	return n

static func _rec(s: int, pos: Vector3, dist: float) -> Dictionary:
	return {"slot": s, "flags": Net.F_GROUNDED, "seq": 1, "time": 0, "pos": pos, "fwd": Vector3(1, 0, 0), "up": Vector3(0, 0, 1), "vel": Vector3.ZERO,
		"yaw": 0.0, "steer": 0.0, "thr": 0.0, "rpm": 900, "gear": 1, "lap": 1, "dist": dist, "skid": 0.0, "fx": 0}

static var _hid := 0

# 槽 s 发一个道具事件给房主（核对 + 处理），返回 _host_item 的结果
static func _send(n: Net, s: int, kind: String, extra := {}) -> bool:
	_hid += 1
	var rec := n._car_of(s)
	var p: Vector3 = rec.get("pos", Vector3.ZERO)
	var j := {"race": n.race_id, "slot": s, "id": s * 16777216 + 5000 + _hid, "kind": kind, "p": Items._arr(p), "d": [1.0, 0.0, 0.0]}
	j.merge(extra, true)
	if not n._item_first(j):
		return false
	return n._host_item(s, j, JSON.stringify(j).to_utf8_buffer())

static func _hold(n: Net, s: int, item: String, ago: float) -> void:
	n.held_by[s] = item
	n.last_give[s] = [{"race": n.race_id, "slot": 0, "id": 900 + s, "kind": "give", "to": s, "box": 0, "item": item}, Net.now() - ago]

# 房主转发 / 本机处理的事件里最近一个 kind
static func _last_in(n: Net, kind: String) -> Dictionary:
	for i in range(n.item_in.size() - 1, -1, -1):
		var j: Dictionary = n.item_in[i]
		if String(j.get("kind", "")) == kind:
			return j
	return {}

# 房主排队要发出去的包（_item_out：[到期时刻, 原始负载, 发给谁, 跳过的槽]；第一份马上发掉了，后面重发的还在）里最近一个 kind
static func _last_out(n: Net, kind: String) -> Dictionary:
	for i in range(n._item_out.size() - 1, -1, -1):
		var raw: PackedByteArray = n._item_out[i][1]
		var j: Variant = JSON.parse_string(raw.get_string_from_utf8())
		if j is Dictionary and String((j as Dictionary).get("kind", "")) == kind:
			return j
	return {}

static func host(_m) -> String:
	var bad: Array = []
	var notes := PackedStringArray()
	# ---- 顺手牵羊：1 号拿着 1.5 秒以前发的导弹，房主（名次 3）偷 → ahead_item 选 1 号（2 号的道具才发了 0.5 秒，不算）
	var n := _host_net()
	_hold(n, 0, "steal", 5.0)
	_hold(n, 1, "missile", 3.0)
	_hold(n, 2, "spikes", 0.5)
	var ok := _send(n, 0, "steal")
	var ev := _last_in(n, "steal")
	var gv := _last_in(n, "give")
	if not (ok and Items._slots(ev.get("to")) == [1] and String(ev.get("item", "")) == "missile" and String(n.held_by.get(0, "")) == "missile" and String(n.held_by.get(1, "?")) == "" \
			and int(gv.get("box", 0)) == -2 and String(gv.get("item", "")) == "missile" and not n.last_give.has(1)):
		bad.append("偷：账本 / give / 转发不对（to=%s item=%s 账本 %s）" % [str(ev.get("to")), String(ev.get("item", "")), str(n.held_by)])
	# 1 号在收到之前就把导弹用掉了（宽限里的原道具照收、转发，不算可疑；账本里他后来捡的不动）
	_hold(n, 1, "oil", 0.2)
	var ok2 := _send(n, 1, "missile")
	var fw := _last_in(n, "missile")
	if not (ok2 and int(fw.get("slot", -1)) == 1 and Items._slots(fw.get("to")) == [2] and String(n.held_by.get(1, "")) == "oil"):
		bad.append("偷的宽限：1 号晚到的导弹没照收（%s，账本 %s）" % [str(ok2), str(n.held_by)])
	# 宽限只放过一次：再发一次导弹 → 核对不过（+4）
	var bad0 := n.item_bad
	_send(n, 1, "missile")
	if n.item_bad != bad0 + 1:
		bad.append("宽限放过了两次")
	n.item_bad = 0
	n.ac = AntiCheat.new()
	n.viol_count = 0
	# 2 号的道具才发了 0.5 秒：1 号偷 → 没有目标（to: []），道具照样用掉
	_hold(n, 1, "steal", 5.0)
	_send(n, 1, "steal")
	var ev2 := _last_in(n, "steal")
	if not (Items._slots(ev2.get("to")).is_empty() and String(n.held_by.get(1, "?")) == "" and String(n.held_by.get(2, "")) == "spikes"):
		bad.append("偷刚发的道具：应该落空（to=%s）" % str(ev2.get("to")))
	notes.append("偷 %s" % ("对" if bad.is_empty() else "错"))
	# ---- 恶作剧：房主换前面所有拿着 1.5 秒以前发的、不是 dud 的；1 号的油渍 → 哑炮，2 号刚发的钉刺带不动
	var n2 := _host_net()
	_hold(n2, 0, "prank", 5.0)
	_hold(n2, 1, "oil", 3.0)
	_hold(n2, 2, "spikes", 0.5)
	_send(n2, 0, "prank")
	var pv := _last_in(n2, "prank")
	if not (Items._slots(pv.get("to")) == [1] and String(n2.held_by.get(1, "")) == "dud" and String(n2.held_by.get(2, "")) == "spikes" and not n2.last_give.has(1)):
		bad.append("恶作剧：账本不对（to=%s 账本 %s）" % [str(pv.get("to")), str(n2.held_by)])
	# 1 号在收到之前就把油渍放了：照收，账本里留下的哑炮清掉（他手里其实是空的）
	var ok3 := _send(n2, 1, "oil")
	if not (ok3 and String(n2.held_by.get(1, "?")) == "" and n2.item_bad == 0):
		bad.append("恶作剧的宽限：晚到的油渍没照收或哑炮没清（账本 %s）" % str(n2.held_by))
	# 另一种：1 号收到了，用哑炮
	_hold(n2, 0, "prank", 5.0)
	_hold(n2, 1, "glue", 3.0)
	_send(n2, 0, "prank")
	var ok4 := _send(n2, 1, "use", {"item": "dud"})
	if not (ok4 and String(n2.held_by.get(1, "?")) == "" and n2.item_bad == 0):
		bad.append("用哑炮没照收")
	# 同一个箱子：被换以后 6 秒内又来捡同一个箱子，不能 regive 旧道具（last_give 清了），按正常 pick 重抽
	n2.item_boxes = []
	_hold(n2, 1, "mine", 3.0)
	n2.last_give[1] = [{"race": n2.race_id, "slot": 0, "id": 950, "kind": "give", "to": 1, "box": 4, "item": "mine"}, Net.now() - 3.0]
	_hold(n2, 0, "prank", 5.0)
	_send(n2, 0, "prank")
	_send(n2, 1, "use", {"item": "dud"})
	_send(n2, 1, "pick", {"box": 4})
	var gp := _last_out(n2, "give")
	if not (int(gp.get("to", -1)) == 1 and int(gp.get("id", 950)) != 950 and String(n2.held_by.get(1, "")) == "oil"):
		bad.append("被换以后同一个箱子：regive 了旧道具或没重抽（%s）" % str(gp))
	if n2.viol_count != 0:
		bad.append("恶作剧的竞态记了违规 %d 条" % n2.viol_count)
	notes.append("恶作剧 %s" % ("对" if bad.is_empty() else "错"))
	# ---- 反弹镜：1 号开镜子，房主的导弹打 1 号 → 1 号 reflect → 房主以 1 号的名义代发（to = 房主）；房主也开镜子再弹回去；1 号同一面镜子不能再弹
	var n3 := _host_net()
	_hold(n3, 1, "reflector", 3.0)
	_send(n3, 1, "use", {"item": "reflector"})
	_hold(n3, 0, "missile", 3.0)
	_send(n3, 0, "missile")
	var mis := _last_in(n3, "missile")
	var ok5 := _send(n3, 1, "reflect", {"ref": int(mis.get("id", 0)), "from": 0, "item": "missile"})
	var back := _last_in(n3, "missile")
	if not (ok5 and int(back.get("slot", -1)) == 1 and Items._slots(back.get("to")) == [0] and int(back.get("refl", 0)) == 1):
		bad.append("反弹：没代发打回房主的导弹（%s）" % str(back))
	_hold(n3, 0, "reflector", 3.0)
	_send(n3, 0, "use", {"item": "reflector"})
	var ok6 := _send(n3, 0, "reflect", {"ref": int(back.get("id", 0)), "from": 1, "item": "missile"})
	var back2 := _last_in(n3, "missile")
	if not (ok6 and int(back2.get("slot", -1)) == 0 and Items._slots(back2.get("to")) == [1]):
		bad.append("镜子对镜子：房主弹不回去（%s）" % str(back2))
	var b1 := n3.item_bad
	_send(n3, 1, "reflect", {"ref": int(back2.get("id", 0)), "from": 0, "item": "missile"})
	if n3.item_bad != b1 + 1:
		bad.append("同一面镜子弹了两次")
	# 不能反弹的（地上的）、没开镜子的 → 核对不过
	var b2 := n3.item_bad
	_send(n3, 2, "reflect", {"ref": int(mis.get("id", 0)), "from": 0, "item": "missile"})
	if n3.item_bad != b2 + 1:
		bad.append("没开镜子也能 reflect")
	notes.append("反弹镜 %s" % ("对" if bad.is_empty() else "错"))
	# ---- 粘弹引爆：只认使用者、一次
	var n4 := _host_net()
	_hold(n4, 0, "sticky", 3.0)
	_send(n4, 0, "sticky")
	var st := _last_in(n4, "sticky")
	var ok7 := _send(n4, 0, "det", {"ref": int(st.get("id", 0))})
	var q0 := n4._item_out.size()
	var b3 := n4.item_bad
	_send(n4, 0, "det", {"ref": int(st.get("id", 0))})
	_send(n4, 2, "det", {"ref": int(st.get("id", 0))})
	if not (ok7 and n4.item_bad == b3 + 2 and n4._item_out.size() == q0):
		bad.append("引爆：重复的 / 别人发的 det 没拦住")
	notes.append("粘弹引爆 %s" % ("对" if bad.is_empty() else "错"))
	# ---- 活体道具箱：2 号是第一名，1 号开到他 5 米内、手里空着 → 发 give（box −3）和 box_tag
	var n5 := _host_net()
	n5.peers[1]["car"] = _rec(1, Vector3(64.0, 3.0, 0.0), 150.0)
	n5.peers[2]["car"] = _rec(2, Vector3(60.0, 0.0, 0.0), 160.0)
	var t := Net.now()
	n5.n214.box_start(2, t - 0.1, 20.0)
	n5.n214.box_tick(t)
	var bg := _last_out(n5, "give")
	var tag := false
	for e in n5.effects_in:
		if String((e as Dictionary).get("id", "")) == "box_tag" and Items._slots((e as Dictionary).get("to")) == [2] and int((e as Dictionary).get("from", -1)) == 1:
			tag = true
	n5.n214.box_tick(t + 0.2)
	var again := 0
	for e2 in n5.effects_in:
		if String((e2 as Dictionary).get("id", "")) == "box_tag":
			again += 1
	if not (int(bg.get("to", -1)) == 1 and int(bg.get("box", 0)) == -3 and String(n5.held_by.get(1, "")) == "oil" and tag and again == 1):
		bad.append("活体道具箱：give / box_tag 不对（give %s，box_tag %s，次数 %d）" % [str(bg), tag, again])
	notes.append("活体道具箱 %s" % ("对" if bad.is_empty() else "错"))
	# ---- 后悔药的 q、滑索的长度（规格14 §8.3）：房主记着 1 号最近 6 秒的位置（这 6 秒往 +x 开到 x = 30）；
	# q 在他 0.4–5.5 秒前到过的地方附近 → 收；q 是没去过的地方 → 丢掉、+4。滑索 |q − p| ≤ max_m + 5（这里读不到门表，不查离门多远）
	var n6 := _host_net()
	var t6 := Net.now()
	for k in 30:
		n6.n214.log_pos(1, Vector3(30.0 - 2.0 * float(k), 0.0, 0.0), t6 - 0.2 * float(k))
	_hold(n6, 1, "undo", 3.0)
	var u_ok := _send(n6, 1, "use", {"item": "undo", "p": [30.0, 0.0, 0.0], "q": [12.0, 0.0, 0.0]})
	_hold(n6, 1, "undo", 3.0)
	var sc0 := n6.ac.get_score(1)
	var u_bad := _send(n6, 1, "use", {"item": "undo", "p": [30.0, 0.0, 0.0], "q": [300.0, 0.0, 0.0]})
	var u_pts := n6.ac.get_score(1) - sc0
	_hold(n6, 1, "zipline", 3.0)
	var z_ok := _send(n6, 1, "use", {"item": "zipline", "p": [30.0, 0.0, 0.0], "q": [230.0, 0.0, 0.0]})
	_hold(n6, 1, "zipline", 3.0)
	var z_bad := _send(n6, 1, "use", {"item": "zipline", "p": [30.0, 0.0, 0.0], "q": [300.0, 0.0, 0.0]})
	if not (u_ok and not u_bad and u_pts >= 3.9 and z_ok and not z_bad):
		bad.append("后悔药 / 滑索的 use 核对不对（后悔药 去过的 %s / 没去过的 %s +%.0f，滑索 200 米 %s / 270 米 %s）" % [u_ok, u_bad, u_pts, z_ok, z_bad])
	notes.append("后悔药 / 滑索核对 %s" % ("对" if bad.is_empty() else "错"))
	# ---- 恶作剧的竞态（三端一起修）：房主对 1 号发恶作剧（账本：油渍 → dud）之后——
	# a) 账本又成了真道具（他捡了新箱子、房主发了氮气），他那边先换成哑炮、用了 dud → 4 秒内照收，账本记成用掉了，不记分；
	# b) 账本是 dud，他用了一个真道具（护盾，不是被换掉的那件油渍，宽限管不到）→ 4 秒内同样照收；
	# c) 过了 4 秒再这样 → 丢掉、+4
	var n7 := _host_net()
	_hold(n7, 0, "prank", 5.0)
	_hold(n7, 1, "oil", 3.0)
	_hold(n7, 2, "spikes", 0.5)
	var pk := _send(n7, 0, "prank")
	var dud1 := String(n7.held_by.get(1, "")) == "dud"
	var s7 := n7.ac.get_score(1)
	_hold(n7, 1, "nitro", 0.2)
	var ra := _send(n7, 1, "use", {"item": "dud"})
	var ra_led := String(n7.held_by.get(1, "x")) == ""
	n7.held_by[1] = "dud"
	var rb := _send(n7, 1, "use", {"item": "shield"})
	var rb_led := String(n7.held_by.get(1, "x")) == ""
	var pts7 := n7.ac.get_score(1) - s7
	n7.n214.prank_at[1] = Net.now() - 5.0
	_hold(n7, 1, "nitro", 0.2)
	var s7b := n7.ac.get_score(1)
	var rc := _send(n7, 1, "use", {"item": "dud"})
	var pts7b := n7.ac.get_score(1) - s7b
	if not (pk and dud1 and ra and ra_led and rb and rb_led and pts7 < 0.1 and not rc and pts7b >= 3.9):
		bad.append("恶作剧的竞态不对（恶作剧 %s / 账本 dud %s；账本真道具用 dud：收 %s 清账 %s；账本 dud 用真道具：收 %s 清账 %s；记分 %.0f；4 秒后：收 %s +%.0f）" % [
			pk, dud1, ra, ra_led, rb, rb_led, pts7, rc, pts7b])
	notes.append("恶作剧的竞态 %s" % ("对" if bad.is_empty() else "错"))
	for nn in [n, n2, n3, n4, n5, n6, n7]:
		(nn as Net).free()
	_msg("房主账本：%s" % "，".join(notes))
	return "；".join(bad)
