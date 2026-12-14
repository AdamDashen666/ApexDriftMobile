class_name ItemTest
extends RefCounted
# --itemtest（规格13 §1.5、规格14 §8.5，同 --chaostest 的做法，无窗口、不联机）：单人在富士樱湖最直的一段路上逐个测 45 个道具 + dud（26–45 在 item_test214.gd）。
# 开头按 tools/net/items.json 逐项比对本端的表（ItemTable、Items 的分类表、反作弊的效果位窗口）；
# 自用的直接用；地上的先用一次看放在身后，再在车前放一个别人（槽 1）的、开过去；打人的把自己当受害者，
# 直接调受害者那一侧（Items.on_event，to = [自己]、发射者槽 1）。关键的量物理（规格13 §1.5 的数）；
# 护盾逐个挡一遍；每项之后清掉，看是不是完全还原。每项一行 “[ITEM] id PASS|FAIL 说明”，最后一行 “ITEMTEST PASS|FAIL fails=N”。

static var fails := 0
static var _msg := ""
static var _s0 := 0.0
static var _slen := 300.0
static var _id := 0
static var _fake: Puppet = null

static func run(m) -> void:
	fails = 0
	var items: Items = m.items
	m.external = true
	m.sfx.enabled = false
	m.load_map(0)
	m.start_race(false)
	await _sec(m, 3.6)
	var car: Car = m.car
	car.set_car(0, 0)
	car.assist = 0
	car.locked = false
	m.score.laps_total = 3
	var tr: Track = m.world.track
	var sg := Chaos._straight(tr)
	_s0 = sg.x
	_slen = sg.y
	print("[ITEM] 测试路段：%s 最直的一段 s=%.0f 起 %.0f 米（赛道 %.0f 米）" % [String(GameData.MAPS[0]["id"]), _s0, _slen, tr.length])
	items.start(tr, car.wall_lat)
	items.auto_tick = true
	items.test_no_pick = true
	await _frames(m, 4)
	# 假傀儡（槽 1）：无敌星撞人、别人画面里的样子；碰撞盒挪到地图外
	var fake := Puppet.new()
	fake.slot = 1
	m.add_child(fake)
	fake.set_car("Goblin", 2)
	fake.box.global_position = Vector3(0, -3000, 0)
	fake.global_position = Vector3(0, -2000, 0)
	_fake = fake
	var npass := 0
	var ntot := 0
	# ---- 表：和 items.json 逐项比对
	var terr := _table_check()
	ntot += 1
	if terr == "":
		npass += 1
	else:
		fails += 1
	print("[ITEM] table %s %s" % ["PASS" if terr == "" else "FAIL", _msg if terr == "" else terr])
	# ---- 45 个道具 + dud（v2.14 的 26–45 在 ItemTest214）
	for id in ItemTable.IDS:
		var err := ""
		if Items214.OWN.has(String(id)):
			err = await ItemTest214.case(m, String(id))
		else:
			err = await _case(m, String(id))
		# 没过也要清掉：不然这一项留下的效果 / 地上的东西会让后面几项跟着错
		var rerr: String = await _restore(m)
		if err == "":
			err = rerr
		ntot += 1
		if err == "":
			npass += 1
		else:
			fails += 1
		print("[ITEM] %s %s %s%s" % [String(id), "PASS" if err == "" else "FAIL", _msg, "" if err == "" else "（" + err + "）"])
	# ---- 护盾逐个挡一遍（规格13 §1.1“谁挡得住”）
	var bl_bad := ""
	var bl_n := 0
	for k in ["oil", "mine", "pulse", "spikes", "glue", "fake_box", "barrier", "missile", "ice_shot", "rewind", "anvil", "thunder", "ink_bomb", "emp", "bowling", "twister", "star"]:
		var e: String = await _shield_case(m, String(k))
		await _restore(m)
		bl_n += 1
		if e != "":
			bl_bad += "%s：%s；" % [k, e]
	ntot += 1
	if bl_bad == "":
		npass += 1
	else:
		fails += 1
	# v2.14 的新“中招”（规格14 §8.1）
	for k3 in ["laser", "boomerang", "glove", "sticky", "harpoon", "remote", "bumper", "cows"]:
		var e3: String = await ItemTest214.shield_case(m, String(k3))
		await _restore(m)
		bl_n += 1
		if e3 != "":
			bl_bad += "%s：%s；" % [k3, e3]
	print("[ITEM] shield %s 护盾挡下 %d 种中招、挡一次就消失、没有效果%s" % ["PASS" if bl_bad == "" else "FAIL", bl_n, "" if bl_bad == "" else "（" + bl_bad + "）"])
	# ---- 无敌星 / 幽灵免疫（不消失）：油渍、导弹、电磁脉冲
	var im_bad := ""
	for who in ["star", "ghost"]:
		for k2 in ["oil", "missile", "emp"]:
			var e2: String = await _immune_case(m, String(who), String(k2))
			await _restore(m)
			if e2 != "":
				im_bad += "%s/%s：%s；" % [who, k2, e2]
	ntot += 1
	if im_bad == "":
		npass += 1
	else:
		fails += 1
	for k4 in ["laser", "glove", "sticky", "bumper", "cows"]:
		var e4: String = await ItemTest214.immune_case(m, String(k4))
		await _restore(m)
		if e4 != "":
			im_bad += "star/%s：%s；" % [k4, e4]
	print("[ITEM] immune %s 无敌星 / 幽灵对油渍、导弹、电磁脉冲，无敌星对激光、拳击手套、粘弹、弹力蘑菇、牛群免疫，自己不消失%s" % ["PASS" if im_bad == "" else "FAIL", "" if im_bad == "" else "（" + im_bad + "）"])
	# ---- 房主账本（规格14 §8.5：顺手牵羊 / 恶作剧 / 反弹镜 / 粘弹引爆 / 活体道具箱的竞态）
	ItemTest._msg = ""
	var herr: String = ItemTest214.host(m)
	ntot += 1
	if herr == "":
		npass += 1
	else:
		fails += 1
	print("[ITEM] host_book %s %s%s" % ["PASS" if herr == "" else "FAIL", _msg, "" if herr == "" else "（" + herr + "）"])
	# ---- 反作弊约束：车表（内存影子）、游戏速度、全局重力都没动过
	var mem := Guard.check_memory()
	var g := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var ac_ok := mem == "" and is_equal_approx(Engine.time_scale, 1.0) and is_equal_approx(g, 9.8)
	ntot += 1
	if ac_ok:
		npass += 1
	else:
		fails += 1
	print("[ITEM] anticheat %s 内存影子 %s，time_scale %.2f，全局重力 %.1f" % ["PASS" if ac_ok else "FAIL", "一致" if mem == "" else "对不上：" + mem, Engine.time_scale, g])
	items.test_pups = {}
	fake.queue_free()
	_fake = null
	items.stop()
	_inputs(car, 0.0, 0.0, 0.0, false)
	fails = ntot - npass
	print("[ITEM] 汇总：%d / %d 项通过（表 + 45 个道具 + dud + 护盾 + 免疫 + 房主账本 + 反作弊）— ITEMTEST %s fails=%d" % [npass, ntot, "PASS" if fails == 0 else "FAIL", fails])

# ------------------------------------------------------------------ 表
static func _num(v: Variant) -> Variant:
	if v is int:
		return float(v)
	if v is Array:
		var out: Array = []
		for x in v:
			out.append(_num(x))
		return out
	if v is Dictionary:
		var d := {}
		for k in v:
			d[str(k)] = _num(v[k])
		return d
	return v

static func _table_check() -> String:
	var path := ProjectSettings.globalize_path("res://").path_join("../tools/net/items.json").simplify_path()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return "读不到 %s" % path
	var j: Variant = JSON.parse_string(f.get_as_text())
	if not (j is Dictionary):
		return "items.json 不是 JSON"
	var js: Array = (j as Dictionary).get("items", [])
	if js.size() != ItemTable.ITEMS.size():
		return "个数不同：json %d / 表 %d" % [js.size(), ItemTable.ITEMS.size()]
	var bad: Array = []
	for i in js.size():
		var a: Variant = _num(js[i])
		var b: Variant = _num(ItemTable.ITEMS[i])
		if var_to_str(a) != var_to_str(b):
			bad.append(String((js[i] as Dictionary).get("id", "?")))
	if not bad.is_empty():
		return "和 json 不一样：%s" % str(bad)
	# 内容版本：表 = json 的（表是从它生成的），v2.14 的表是 2.14（规格14 §0），且不晚于本机内容版本 Net.CONTENT
	if String((j as Dictionary).get("content", "")) != ItemTable.CONTENT or ItemTable.CONTENT != "2.14" or not Net.version_le(ItemTable.CONTENT, Net.CONTENT):
		return "内容版本不对：json %s / 表 %s（要 2.14）/ Net %s" % [String((j as Dictionary).get("content", "")), ItemTable.CONTENT, Net.CONTENT]
	if ItemTable.IDS.size() != 46 or String(ItemTable.IDS[45]) != "dud" or ItemTable.find("dud")["w"] != [0, 0] or String(ItemTable.find("steal").get("target", "")) != "ahead_item":
		return "v2.14 的表不对（45 个 + dud、dud 权重 [0, 0]、顺手牵羊的目标 ahead_item）"
	for e2 in ItemTable.ITEMS.slice(25):
		if not Items214.OWN.has(String(e2["id"])):
			return "%s 不在 Items214.OWN 里" % String(e2["id"])
	# 分类表和 json 的 cls 一致；要方向的、地上的“地面”类和规格一致
	var cls_bad: Array = []
	for e in ItemTable.ITEMS:
		var id := String(e["id"])
		var c := String(e["cls"])
		var want := {"self": Items.SELF, "drop": Items.DROP, "target": Items.TARGET, "area": Items.AREA, "track": Items.TRACK}
		for k in want:
			if (id in want[k]) != (c == k):
				cls_bad.append("%s/%s" % [id, k])
		if String(Items.NAMES.get(id, "")) != String(e["name"]) or String(Items.HINTS.get(id, "")) != String(e["desc"]):
			cls_bad.append(id + "/名字")
		if not Items.COLORS.has(id):
			cls_bad.append(id + "/颜色")
	if not cls_bad.is_empty():
		return "分类表不对：%s" % str(cls_bad)
	var ok_fx := AntiCheat.fx_ok()
	var want_fx := {1: 4.5, 2: 11.5, 8: 7.0, 16: 9.5, 32: 8.0}
	var fx_same := ok_fx.size() == want_fx.size()
	for bit in want_fx:
		fx_same = fx_same and ok_fx.has(bit) and absf(float(ok_fx[bit]) - float(want_fx[bit])) < 1e-6
	if not fx_same:
		return "效果位窗口不对：%s" % str(ok_fx)
	_msg = "45 个道具 + dud 和 tools/net/items.json 逐项一样（内容版本 %s，Net.CONTENT 现在 %s），分类 / 名字 / 说明 / 效果位窗口 %s 对" % [ItemTable.CONTENT, Net.CONTENT, str(ok_fx)]
	return ""

# ------------------------------------------------------------------ 每个道具
static func _case(m, id: String) -> String:
	var items: Items = m.items
	var car: Car = m.car
	var top := float(car.info.get("top", 368.0))
	var tr: Track = m.world.track
	_msg = ""
	match id:
		"nitro":
			await _place(m, 100.0)
			var a: Dictionary = await _run(m, 1.2, 0.0, 0.0, true)
			await _place(m, 100.0)
			_give(items, id)
			items.use()
			var bits := car.fx_bits()
			var b: Dictionary = await _run(m, 1.2, 0.0, 0.0, true)
			var gain := float(b["vend"]) - float(a["vend"])
			_msg = "松油门 1.2 秒：开氮气比不开快 %.0f km/h，效果位 %d" % [gain, bits]
			if not ((bits & 1) != 0 and gain > 25.0):
				return "氮气不对"
		"oil", "mine":
			var e0: String = await _drop_used(m, id)
			if e0 != "":
				return e0
			await _place(m, 100.0)
			var v0 := car.kmh
			_drop_ahead(m, id, 22.0, 0.0)
			var r: Dictionary = await _run(m, 1.6, 1.0, 0.0, true, true)
			var hit := int(items.stats.get("hit_" + id, 0)) > 0
			_msg = "100 km/h 压上去：中招 %s、车头甩过 %.0f°、离地 %.2f m、最低 %.0f km/h；吃掉后地上删掉 %s" % [hit, float(r["turn"]), float(r["hmax"]), float(r["vmin"]), items.hazards.is_empty()]
			if not (hit and items.hazards.is_empty() and float(r["vmin"]) < v0 * (0.8 if id == "oil" else 0.6)):
				return "没中招"
			if id == "oil" and float(r["turn"]) < 40.0:
				return "没打滑"
			if id == "mine" and float(r["hmax"]) < 0.3:
				return "没弹起"
		"pulse":
			await _place(m, 80.0)
			var v0 := car.kmh
			items.on_event(_ev("pulse", {"p": _ue(_ahead(m, 12.0, 0.0)), "d": _ue(_fwd(m))}))
			await _frames(m, 4)
			_msg = "身后 12 米的冲击波：%.0f → %.0f km/h（×0.65）" % [v0, car.kmh]
			if not (int(items.stats.get("hit_pulse", 0)) == 1 and car.kmh < v0 * 0.75):
				return "没中招"
		"shield":
			await _place(m, 60.0)
			_give(items, id)
			items.use()
			await _frames(m, 2)
			_msg = "护盾 %.1f 秒，效果位 %d" % [car.shield_t, car.fx_bits()]
			if not (car.shield_t > 7.0 and (car.fx_bits() & 2) != 0):
				return "护盾不对"
		"mega_nitro":
			await _place(m, top - 10.0)
			_give(items, id)
			items.use()
			var r2a: Dictionary = await _run(m, 1.0, 1.0, 0.0, true, false, true)
			var bits2 := car.fx_bits()
			var fov: float = m.cam.item_fov_add
			var r2: Dictionary = await _run(m, 2.5, 1.0, 0.0, true, false, true)
			r2["vmax"] = maxf(float(r2["vmax"]), float(r2a["vmax"]))
			_msg = "从 %.0f km/h 全油门 3.5 秒最高 %.0f km/h（要 > 极速 × 1.1 = %.0f，上限 × %.2f），效果位 %d，视野 +%.0f°" % [top - 10.0, float(r2["vmax"]), top * 1.1, Items.pf(id, "cap_top"), bits2, fov]
			if not (float(r2["vmax"]) > top * 1.1 and float(r2["vmax"]) < top * Items.pf(id, "cap_top") + 12.0 and (bits2 & 8) != 0 and fov > 6.0):
				return "没冲过极速 × 1.1"
		"spring":
			await _place(m, 60.0)
			_give(items, id)
			items.use()
			var r3: Dictionary = await _run(m, 2.0, 0.0, 0.0, true)
			await _land(m, 3.0)
			_msg = "弹起离地最高 %.1f m（要 > 3）、腾空 %.2f 秒" % [float(r3["hmax"]), float(r3["air"])]
			if not (float(r3["hmax"]) > 3.0):
				return "没弹起来"
		"ghost":
			await _place(m, 80.0)
			_give(items, id)
			items.use()
			# 半透明由 Items._process 应用。慢帧时多个物理步会挤在同一画面帧内。
			await m.get_tree().process_frame
			await m.get_tree().physics_frame
			var a1 := _alpha(car.vis)
			var bits3 := car.fx_bits()
			var ho0 := int(items.stats.get("hit_oil", 0))         # 统计是整场累计的：看这一项里加了几次
			_drop_ahead(m, "oil", 18.0, 0.0)
			var r4: Dictionary = await _run(m, 1.0, 1.0, 0.0, true, true)
			var oil_left := items.hazards.size() == 1
			var ghost_hit := int(items.stats.get("hit_oil", 0)) - ho0
			_msg = "半透明 %.2f，效果位 %d，压过油渍没中招（中招 %d 次、油渍还在 %s），最低 %.0f km/h" % [a1, bits3, ghost_hit, oil_left, float(r4["vmin"])]
			if not (a1 > 0.5 and (bits3 & 32) != 0 and (bits3 & 1) == 0 and ghost_hit == 0 and oil_left):
				return "不是幽灵"
		"star":
			await _place(m, top - 5.0)
			_give(items, id)
			items.use()
			var bits4 := car.fx_bits()
			var r5: Dictionary = await _run(m, 2.0, 1.0, 0.0, true, false, true)
			await _place(m, 100.0)
			var ho1 := int(items.stats.get("hit_oil", 0))
			_drop_ahead(m, "oil", 18.0, 0.0)
			await _run(m, 1.0, 1.0, 0.0, true, true)
			var oil_hit := int(items.stats.get("hit_oil", 0)) - ho1
			# 被别人的无敌星撞：假傀儡（槽 1）带无敌星位，停在右边 2.5 米
			var hs0: int = int(items.stats.get("hit_star", 0))
			car.star_t = 0.0
			await _place(m, 30.0)
			_fake_at(m, 0.0, 2.5, 16)
			await _frames(m, 3)
			var vy := 0.0
			for i in 60:
				await m.get_tree().physics_frame
				vy = maxf(vy, car.linear_velocity.y)
			_fake_off()
			var rammed := int(items.stats.get("hit_star", 0)) - hs0
			_msg = "效果位 %d；从 %.0f 全油门 2 秒到 %.0f km/h（极速 × 1.15）；压上油渍中招 %d 次（无敌）；被别人的无敌星撞 %d 次、向上 %.1f m/s" % [bits4, top - 5.0, float(r5["vmax"]), oil_hit, rammed, vy]
			if not ((bits4 & 16) != 0 and float(r5["vmax"]) > top + 12.0 and oil_hit == 0 and rammed == 1 and vy > 3.0):
				return "无敌星不对"
		"warp":
			# 规格14 §1.11：从自己的进度换成的样条位置沿赛道往前 70 米（保持横偏），不跨门 0，按新位置重算门的状态
			var sc: Score = m.score
			await _place(m, 100.0, 100.0, 2.5)
			await _frames(m, 3)
			var s0 := Chaos._race_s(m)
			var want := 70.0
			if sc.race.on:
				var u0 := sc.race.cp.u_of(s0)
				want = minf(u0 + want, maxf(u0, sc.race.cp.L - 30.0)) - u0
			var v0 := car.kmh
			_give(items, id)
			items.use()
			await _frames(m, 3)
			tr.query(car.global_position, -1)
			var moved := tr.ds(tr.q_s, s0)
			var lat := tr.q_lat
			var gate_ok := not sc.race.on or (sc.race.started and sc.race.last == sc.race.cp.gate_at_u(sc.race.cp.u_of(tr.q_s)))
			_msg = "沿赛道 %+.1f m（要 %+.0f ± 5），车速 %.0f → %.0f km/h，横偏 %.1f m（原来 2.5），门的状态对 %s" % [moved, want, v0, car.kmh, lat, gate_ok]
			if not (absf(moved - want) < 5.0 and absf(car.kmh - v0) < 12.0 and absf(lat - 2.5) < 1.0 and gate_ok):
				return "位置 / 车速 / 门的状态不对"
			if sc.race.on:
				# 不跨门 0：车放在门 0 前 50 米，往前最远挪到门 0 前 30 米，圈数不变、下一个门还是门 0。
				# 挪车从“进度换成的样条位置”算；§1.5 的分母按 0.05 托底，段尾进度最多 R_k + 0.95 × seg_k（两门数据最后一段很长）
				var g0 := sc.race.cp.gs[0]
				var q := tr.point(g0 - 50.0, 0.0)
				var yaw := tr.yaw_s(g0 - 50.0)
				car.teleport(Vector3(q.x, _gy(car, q) + 0.1, q.z), yaw, Vector3(cos(yaw), 0.0, sin(yaw)) * (60.0 / 3.6))
				Chaos._race_sync(m, g0 - 50.0)
				var lap0 := sc.lap
				await _frames(m, 3)
				var s2 := Chaos._race_s(m)
				_give(items, id)
				items.use()
				await _frames(m, 3)
				tr.query(car.global_position, -1)
				var d2 := tr.ds(tr.q_s, s2)
				var to_g0 := tr.ds(g0, s2)
				var want2 := clampf(to_g0 - RaceGates.EDGE_M, 0.0, 70.0)
				var lap_ok := sc.lap == lap0 and sc.race.next == 0
				_msg += "；进度换成的位置离门 0 还有 %.0f 米时往前 %.1f m（要 %.1f，最远门 0 前 30 米，停在门 0 前 %.1f 米），圈数不变、下一个门还是门 0 %s" % [to_g0, d2, want2, tr.ds(g0, tr.q_s), lap_ok]
				if not (absf(d2 - want2) < 5.0 and tr.ds(g0, tr.q_s) > RaceGates.EDGE_M - 5.0 and lap_ok):
					return "过了门 0 前 30 米"
		"tow":
			# 没有前车：不能用，道具留在手里
			items.test_recs = {}
			await _place(m, 60.0)
			_give(items, id)
			var used := items.use()
			var kept := not used and items.held == "tow"
			# 前车在 120 米外：沿赛道加速，追到 10 米内结束
			await _place(m, 60.0)
			var a2: Dictionary = await _run(m, 1.5, 0.0, 0.0, true)
			await _place(m, 60.0)
			var my: float = m.score.progress_m(tr)
			items.test_recs = {1: {"dist": my + 120.0, "pos": _ahead(m, 120.0, 0.0), "fin": false}}
			items.held = "tow"
			used = items.use()
			var bits5 := car.fx_bits()
			var b2: Dictionary = await _run(m, 1.5, 0.0, 0.0, true)
			var gain2 := float(b2["vend"]) - float(a2["vend"])
			items.test_recs = {1: {"dist": float(m.score.progress_m(tr)) + 5.0, "pos": _ahead(m, 5.0, 0.0), "fin": false}}
			await _frames(m, 3)
			var ended := car.tow_t <= 0.0
			items.test_recs = {}
			_msg = "前面没车时不能用、道具留着 %s；前车 120 米：用上 %s、效果位 %d、1.5 秒比滑行快 %.0f km/h；离前车 < 10 米结束 %s" % [kept, used, bits5, gain2, ended]
			if not (kept and used and (bits5 & 8) != 0 and gain2 > 30.0 and ended):
				return "牵引不对"
		"spikes":
			var e1: String = await _drop_used(m, id)
			if e1 != "":
				return e1
			await _place(m, 100.0)
			var v0 := car.kmh
			var hs1 := int(items.stats.get("hit_spikes", 0))
			_drop_ahead(m, id, 25.0, 1.5)
			# 松油门滑过去：给油的话压上去之前已经从 100 加到 120 多，×0.65 看不出来
			var r6: Dictionary = await _run(m, 1.2, 0.0, 0.0, true, true)
			var hit2 := int(items.stats.get("hit_spikes", 0)) - hs1
			var yr := float(r6["yawmax"])
			# 爆胎期间：拿 0.85 倍极速放上去全油门 2 秒，要被压回 0.7 倍极速附近
			var sp_t := car.spike_t
			await _place(m, top * 0.85)
			var r7: Dictionary = await _run(m, 1.5, 1.0, 0.0, true)
			_msg = "100 km/h 压过：中招 %d 次（只算一次）、最低 %.0f km/h、方向盘抖 %.2f rad/s；还剩 %.1f 秒时从 %.0f 全油门 1.5 秒到 %.0f km/h（极速 × 0.7 = %.0f）" % [hit2, float(r6["vmin"]), yr, sp_t, top * 0.85, float(r7["vend"]), top * 0.7]
			if not (hit2 == 1 and float(r6["vmin"]) < v0 * 0.72 and yr > 0.25 and float(r7["vend"]) < top * 0.7 * 1.12):
				return "爆胎不对"
		"glue":
			var e2: String = await _drop_used(m, id)
			if e2 != "":
				return e2
			await _place(m, 90.0)
			_drop_ahead(m, id, 20.0, 0.0)
			var vin := 0.0
			var bit2 := false
			for i in 150:
				_inputs(car, 1.0, 0.0, _steer(m), false)
				await m.get_tree().physics_frame
				if car.glue_in:
					var lv := car.linear_velocity
					vin = maxf(vin, Vector2(lv.x, lv.z).length())
					bit2 = bit2 or (car.fx_bits() & 4) != 0
			_msg = "90 km/h 开进胶水：里面最高 %.1f m/s（≤ 13）、bit2 %s" % [vin, bit2]
			if not (vin > 1.0 and vin <= 13.2 and bit2):
				return "没被黏住"
		"fake_box":
			var e3: String = await _drop_used(m, id)
			if e3 != "":
				return e3
			await _place(m, 80.0)
			var v0 := car.kmh
			_drop_ahead(m, id, 20.0, 0.0)
			# 松油门滑过去（同钉刺带）：给油的话撞上之前已经加到 100 多，×0.5 量不出来
			var r8: Dictionary = await _run(m, 1.5, 0.0, 0.0, true, true)
			_msg = "80 km/h 撞上：中招 %d、离地 %.1f m、最低 %.0f km/h；被吃掉删掉 %s" % [int(items.stats.get("hit_fake_box", 0)), float(r8["hmax"]), float(r8["vmin"]), items.hazards.is_empty()]
			if not (int(items.stats.get("hit_fake_box", 0)) == 1 and float(r8["hmax"]) > 1.0 and float(r8["vmin"]) < v0 * 0.6 and items.hazards.is_empty()):
				return "没炸"
		"barrier":
			var e4: String = await _drop_used(m, id)
			if e4 != "":
				return e4
			await _place(m, 100.0)
			var v0 := car.kmh
			_drop_ahead(m, id, 25.0, 0.0)
			var r9: Dictionary = await _run(m, 1.2, 0.3, 0.0, true, true)
			_msg = "100 km/h 正面撞上：中招 %d、最低 %.0f km/h（按撞墙公式扣速）、墙碎掉 %s" % [int(items.stats.get("hit_barrier", 0)), float(r9["vmin"]), items.hazards.is_empty()]
			if not (int(items.stats.get("hit_barrier", 0)) == 1 and float(r9["vmin"]) < v0 * 0.5 and items.hazards.is_empty()):
				return "没扣速"
		"smoke":
			var e5: String = await _drop_used(m, id)
			if e5 != "":
				return e5
			await _place(m, 0.0)
			items.on_event(_ev("smoke", {"p": _ue(_ahead(m, -3.0, 0.0)), "d": _ue(_fwd(m))}))
			await _sec(m, 1.0)
			var os: Dictionary = items.fx.overlay_state()
			_msg = "镜头在烟里：屏幕灰雾 %.2f（最高 %.2f）" % [float(os["smoke"]), Items.pf(id, "opacity")]
			if not (float(os["smoke"]) > 0.35 and bool(os["on"])):
				return "没有灰雾"
		"missile":
			var e6: String = await _target_used(m, id)
			if e6 != "":
				return e6
			await _place(m, 80.0)
			var v0 := car.kmh
			items.on_event(_ev(id, {"p": _ue(_ahead(m, -40.0, 0.0)), "d": _ue(_fwd(m)), "to": [0]}))
			var r10: Dictionary = await _run(m, 2.2, 0.0, 0.0, true)
			_msg = "飞 %.1f 秒后中招 %d：离地 %.1f m、最低 %.0f km/h（×0.35）" % [Items.pf(id, "flight"), int(items.stats.get("hit_missile", 0)), float(r10["hmax"]), float(r10["vmin"])]
			if not (int(items.stats.get("hit_missile", 0)) == 1 and float(r10["hmax"]) > 1.5 and float(r10["vmin"]) < v0 * 0.45):
				return "没中招"
		"ice_shot":
			var e7: String = await _target_used(m, id)
			if e7 != "":
				return e7
			await _place(m, 80.0)
			items.on_event(_ev(id, {"p": _ue(_ahead(m, -30.0, 0.0)), "d": _ue(_fwd(m)), "to": [0]}))
			await _sec(m, 0.6 + 0.35)
			var vmax := 0.0
			var moved := 0.0
			var p0 := car.global_position
			for i in 180:
				_inputs(car, 1.0, 0.0, 0.5, false)
				await m.get_tree().physics_frame
				vmax = maxf(vmax, car.kmh)
				moved = maxf(moved, car.global_position.distance_to(p0))
			var frozen := car.ice_t > 0.0
			_msg = "飞 0.6 秒后冻住：全油门打方向 1.5 秒最高 %.1f km/h、挪了 %.2f m，冰冻剩 %.1f 秒" % [vmax, moved, car.ice_t]
			if not (int(items.stats.get("hit_ice_shot", 0)) == 1 and vmax < 1.0 and moved < 0.1 and frozen):
				return "没冻住"
			await _sec(m, 0.8)
			var r11: Dictionary = await _run(m, 1.0, 1.0, 0.0, true)
			_msg += "；解冻后 1 秒开到 %.0f km/h" % float(r11["vend"])
			if float(r11["vend"]) < 10.0:
				return "解冻后不能开"
		"rewind":
			var e8: String = await _target_used(m, id)
			if e8 != "":
				return e8
			var sc2: Score = m.score
			await _place(m, 100.0, 200.0, -2.0)
			await _frames(m, 3)
			var v0 := car.kmh
			items.on_event(_ev(id, {"p": _ue(_ahead(m, -30.0, 0.0)), "d": _ue(_fwd(m)), "to": [0]}))
			var pb := Chaos._race_s(m)
			var t1 := Time.get_ticks_msec()
			while Time.get_ticks_msec() - t1 < 1200 and int(items.stats.get("hit_rewind", 0)) == 0:
				_inputs(car, 0.35, 0.0, _steer(m), false)
				pb = Chaos._race_s(m)          # 这一帧物理之前的位置（进度换成的样条位置）：时光弹在这一帧生效时就是“之前”
				await m.get_tree().physics_frame
			await _frames(m, 3)
			tr.query(car.global_position, -1)
			var moved5 := tr.ds(tr.q_s, pb)
			var want5 := -80.0
			if sc2.race.on:
				var u5 := sc2.race.cp.u_of(pb)
				want5 = maxf(u5 + want5, minf(u5, 30.0)) - u5
			_msg = "飞 0.6 秒后沿赛道 %+.1f m（要 %+.0f ± 5）、车速 %.0f → %.0f km/h（留一半）、横偏 %.1f m（原来 −2）" % [moved5, want5, v0, car.kmh, tr.q_lat]
			if not (int(items.stats.get("hit_rewind", 0)) == 1 and absf(moved5 - want5) < 5.0 and car.kmh < v0 * 0.65 and absf(tr.q_lat + 2.0) < 1.0):
				return "位置 / 车速不对"
		"anvil":
			var e9: String = await _target_used(m, id)
			if e9 != "":
				return e9
			await _place(m, 80.0)
			var v0 := car.kmh
			items.on_event(_ev(id, {"p": _ue(_ahead(m, -30.0, 0.0)), "d": _ue(_fwd(m)), "to": [0]}))
			var r12: Dictionary = await _run(m, 1.3, 0.0, 0.0, true)
			await _frames(m, 12)
			var sy := car.vis.global_transform.basis.y.length()
			_msg = "落下 %.1f 秒后：最低 %.0f km/h（×0.3）、车压扁到 %.2f 倍高" % [Items.pf(id, "fall"), float(r12["vmin"]), sy]
			if not (int(items.stats.get("hit_anvil", 0)) == 1 and float(r12["vmin"]) < v0 * 0.4 and sy < 0.6):
				return "没砸中"
		"thunder":
			var e10: String = await _target_used(m, id)
			if e10 != "":
				return e10
			await _place(m, 80.0)
			var v0 := car.kmh
			items.on_event(_ev(id, {"p": _ue(_ahead(m, -30.0, 0.0)), "d": _ue(_fwd(m)), "to": [0]}))
			await _sec(m, 0.3 + 0.1)
			var v1 := car.kmh
			await _frames(m, 12)
			var sx := car.vis.global_transform.basis.x.length()
			var fl: float = items.fx.overlay_state()["flash"]
			await _place(m, top * 0.85)
			var r13: Dictionary = await _run(m, 2.0, 1.0, 0.0, true)
			_msg = "劈中：%.0f → %.0f km/h（×0.75）、白闪 %.2f、车缩到 %.2f 倍；从 %.0f 全油门 2 秒到 %.0f km/h（极速 × 0.7 = %.0f）" % [v0, v1, fl, sx, top * 0.85, float(r13["vend"]), top * 0.7]
			if not (int(items.stats.get("hit_thunder", 0)) == 1 and v1 < v0 * 0.85 and sx < 0.7 and float(r13["vend"]) < top * 0.7 * 1.12):
				return "雷劈不对"
		"ink_bomb":
			var e11: String = await _target_used(m, id)
			if e11 != "":
				return e11
			await _place(m, 60.0)
			items.on_event(_ev(id, {"p": _ue(_ahead(m, -30.0, 0.0)), "d": _ue(_fwd(m)), "to": [0]}))
			await _sec(m, 0.2 + 0.2)
			var ink: bool = items.fx.overlay_state()["ink"]
			_msg = "0.2 秒后屏幕糊上墨汁 %s（%.0f 秒）" % [ink, Items.pf(id, "dur")]
			if not (int(items.stats.get("hit_ink_bomb", 0)) == 1 and ink):
				return "没糊上"
		"emp":
			await _place(m, 60.0)
			_give(items, id)
			items.use()
			var self_hit := int(items.stats.get("hit_emp", 0))
			await _place(m, 80.0)
			car.use_nitro(1.8)
			car.use_mega(3.5, 14.0, 1.25)
			var v0 := car.kmh
			items.on_event(_ev(id, {"p": _ue(_ahead(m, 25.0, 3.0)), "d": _ue(_fwd(m))}))
			await _frames(m, 2)
			var boosts_off := car.nitro_t <= 0.0 and car.mega_t <= 0.0
			var r14: Dictionary = await _run(m, 1.5, 1.0, 0.0, true)
			_msg = "自己放的不打自己（%d）；25 米外的电磁脉冲：断电 %s、氮气 / 超级氮气立刻结束 %s、全油门 1.5 秒 %.0f → %.0f km/h（油门无效）" % [self_hit, car.emp_t > 0.0, boosts_off, v0, float(r14["vend"])]
			if not (self_hit == 0 and int(items.stats.get("hit_emp", 0)) == 1 and boosts_off and float(r14["vmax"]) <= v0 + 1.0 and float(r14["vend"]) < v0 * 0.85):
				return "没断电"
		"bowling", "twister":
			await _place(m, 30.0)
			_give(items, id)
			items.use()
			var own := items.shots.size()
			await _sec(m, 0.5)
			var self_hit2 := int(items.stats.get("hit_" + id, 0))
			for s in items.shots:
				items.fx.release(s["node"])
			items.shots.clear()
			await _place(m, 0.0)
			tr.query(car.global_position, -1)
			var my_s := tr.q_s
			var my_lat := tr.q_lat
			# 保龄球从身后 30 米滚过来（95 m/s）；小旋风从前面 30 米迎面过来（−30 m/s），seed 0：1 秒时摆到原位
			var s0 := my_s - 30.0 if id == "bowling" else my_s + 30.0
			items.on_event(_ev(id, {"p": _ue(car.global_position), "d": _ue(_fwd(m)), "s": fposmod(s0, tr.length), "lat": my_lat, "seed": 0}))
			var r15: Dictionary = await _run(m, 2.0, 0.0, 0.0, false)
			_msg = "自己放的%d 个不打自己（%d）；从%s 30 米过来：中招 %d、离地 %.1f m" % [own, self_hit2, "身后" if id == "bowling" else "前面", int(items.stats.get("hit_" + id, 0)), float(r15["hmax"])]
			if not (own == 1 and self_hit2 == 0 and int(items.stats.get("hit_" + id, 0)) == 1 and float(r15["hmax"]) > 1.5):
				return "没中招离地"
	return ""

# 用一次地上的道具：要放在车后 back 米的地面上
static func _drop_used(m, id: String) -> String:
	var items: Items = m.items
	var car: Car = m.car
	await _place(m, 40.0)
	var p0 := car.global_position
	var f := car.global_transform.basis.x
	f = Vector3(f.x, 0.0, f.z).normalized()
	_give(items, id)
	items.use()
	if items.hazards.size() != 1:
		return "用了没放下（%d）" % items.hazards.size()
	var hp: Vector3 = items.hazards[0]["pos"]
	var back := (p0 - hp).dot(f)
	var want := Items.pf(id, "back", 6.0)
	if absf(back - want) > 1.5:
		return "放的位置不对：车后 %.1f 米（应 %.1f）" % [back, want]
	_clear_hazards(items)
	return ""

# 用一次打人的道具（不联机：没人可打，to = []）：只播放落空的特效
static func _target_used(m, id: String) -> String:
	var items: Items = m.items
	await _place(m, 40.0)
	var miss0 := int(items.stats["miss"])
	_give(items, id)
	items.use()
	if int(items.stats["miss"]) != miss0 + 1 or items.held != "":
		return "用了没有落空特效"
	await _sec(m, 0.1)
	return ""

# 护盾挡一次：中招前开护盾，挡下后护盾消失、没有效果
static func _shield_case(m, k: String) -> String:
	var items: Items = m.items
	var car: Car = m.car
	await _place(m, 70.0)
	car.use_shield()
	var b0 := int(items.stats.get("blocked_" + k, 0))
	var h0 := int(items.stats.get("hit_" + k, 0))           # 统计是整场累计的：只看这一次加了几
	var v0 := car.kmh
	await _trigger(m, k)
	var blocked := int(items.stats.get("blocked_" + k, 0)) - b0
	if blocked != 1:
		return "没挡下（%d）" % blocked
	if car.shield_t > 0.0:
		return "挡下后护盾没消失"
	if int(items.stats.get("hit_" + k, 0)) > h0 or car.ice_t > 0.0 or car.emp_t > 0.0 or car.spike_t > 0.0 or car.thunder_t > 0.0 or car.squash_t > 0.0 or car.glue_t > 0.0 or items.fx.ink_active():
		return "挡下了还有效果"
	if car.kmh < v0 * 0.7 and k != "barrier" and k != "twister":
		return "挡下了还掉速（%.0f → %.0f）" % [v0, car.kmh]
	return ""

# 无敌星 / 幽灵：中招全免疫，自己不消失
static func _immune_case(m, who: String, k: String) -> String:
	var items: Items = m.items
	var car: Car = m.car
	await _place(m, 70.0)
	if who == "star":
		car.use_star(6.0, 1.15, 1.3)
	else:
		car.use_ghost(5.0)
	var h0 := int(items.stats.get("hit_" + k, 0))
	await _trigger(m, k)
	if int(items.stats.get("hit_" + k, 0)) > h0:
		return "中招了"
	if (who == "star" and car.star_t <= 0.0) or (who == "ghost" and car.ghost_t <= 0.0):
		return "免疫一次就没了"
	return ""

# 让自己中 k 一下（地上的放在车前开过去、打人的 / 范围的直接调受害者那一侧、沿赛道跑的从身后过来、无敌星 = 旁边一辆带无敌星位的车）
static func _trigger(m, k: String) -> void:
	var items: Items = m.items
	var car: Car = m.car
	var tr: Track = m.world.track
	match k:
		"oil", "mine", "spikes", "glue", "fake_box", "barrier":
			_drop_ahead(m, k, 18.0, 0.0)
			await _run(m, 1.3, 1.0, 0.0, true, true)
		"pulse":
			items.on_event(_ev("pulse", {"p": _ue(_ahead(m, 12.0, 0.0)), "d": _ue(_fwd(m))}))
			await _frames(m, 4)
		"emp":
			items.on_event(_ev("emp", {"p": _ue(_ahead(m, 20.0, 0.0)), "d": _ue(_fwd(m))}))
			await _frames(m, 4)
		"missile", "ice_shot", "rewind", "anvil", "thunder", "ink_bomb":
			items.on_event(_ev(k, {"p": _ue(_ahead(m, -30.0, 0.0)), "d": _ue(_fwd(m)), "to": [0]}))
			await _sec(m, Items._flight(k) + 0.25)
		"bowling":
			tr.query(car.global_position, -1)
			items.on_event(_ev(k, {"p": _ue(car.global_position), "d": _ue(_fwd(m)), "s": fposmod(tr.q_s - 25.0, tr.length), "lat": tr.q_lat, "seed": 0}))
			await _sec(m, 0.8)
		"twister":
			car.linear_velocity = Vector3.ZERO
			await _frames(m, 2)
			tr.query(car.global_position, -1)
			items.on_event(_ev(k, {"p": _ue(car.global_position), "d": _ue(_fwd(m)), "s": fposmod(tr.q_s + 30.0, tr.length), "lat": tr.q_lat, "seed": 0}))
			await _sec(m, 1.4)
		"star":
			_fake_at(m, 0.0, 2.5, 16)
			await _frames(m, 6)
			_fake_off()

# 清掉、看是不是完全还原（倍率、计时、外观、画面、池子）
static func _restore(m) -> String:
	var items: Items = m.items
	var car: Car = m.car
	items.stop()
	items.start(m.world.track, car.wall_lat)
	items.test_no_pick = true
	items.test_recs = {}
	_inputs(car, 0.0, 0.0, 0.0, false)
	await _frames(m, 6)
	# 着色器预热按画面帧计时。慢帧时，6 个物理步可能挤在同一个画面帧里。
	for frame in 2:
		if items.fx._warmup_box == null:
			break
		await m.get_tree().process_frame
	var bad: Array = []
	if car.it_top != 1.0 or car.it_acc != 1.0 or car.it_look != Vector3.ONE:
		bad.append("倍率 %.2f / %.2f / %s" % [car.it_top, car.it_acc, str(car.it_look)])
	if car.mega_t > 0.0 or car.tow_t > 0.0 or car.star_t > 0.0 or car.ghost_t > 0.0 or car.spike_t > 0.0 or car.thunder_t > 0.0 or car.emp_t > 0.0 or car.ice_t > 0.0 or car.glue_t > 0.0 or car.squash_t > 0.0 or car.shield_t > 0.0 or car.nitro_t > 0.0:
		bad.append("计时没清")
	if car.item_fx_bits() != 0 or car.glue_in or car.tow_v != Vector3.ZERO:
		bad.append("效果位 %d" % car.fx_bits())
	if _alpha(car.vis) > 0.0 or absf(car.vis.global_transform.basis.y.length() - 1.0) > 0.01:
		bad.append("外观没还原")
	var cm: Variant = m.cam
	if cm is Cam and (cm as Cam).item_fov_add != 0.0:
		bad.append("视野没还原")
	var os: Dictionary = items.fx.overlay_state()
	if bool(os["on"]):
		bad.append("全屏盖层还开着")
	if not items.hazards.is_empty() or not items.shots.is_empty() or not items.pend.is_empty():
		bad.append("地上 / 飞行中的没清")
	for k in items.fx._pools:
		for nd in items.fx._pools[k]:
			if bool((nd as Node3D).get_meta("busy")) or (nd as Node3D).visible:
				bad.append("池子 %s 没放回" % String(k))
				break
	var xi := items.x.idle()
	if xi != "":
		bad.append("v2.14 道具没清：" + xi)
	return ", ".join(bad)

# ------------------------------------------------------------------ 小工具
static func _ev(kind: String, extra: Dictionary) -> Dictionary:
	_id += 1
	var e := {"race": 0, "slot": 1, "id": 16777216 + _id, "kind": kind}
	e.merge(extra, true)
	return e

static func _ue(p: Vector3) -> Array:
	return Items._arr(Net.to_ue(p))

static func _give(items: Items, id: String) -> void:
	items.held = id
	items.held_t = 0.0

static func _clear_hazards(items: Items) -> void:
	for h in items.hazards:
		items.fx.release(h["node"])
	items.hazards.clear()
	items.dead.clear()

# 车前（ds 米，负数 = 车后）赛道上横偏 lat 的地面点
static func _ahead(m, ds: float, lat: float) -> Vector3:
	var car: Car = m.car
	var tr: Track = m.world.track
	tr.query(car.global_position, -1)
	var p := tr.point(tr.q_s + ds, tr.q_lat + lat)
	return Vector3(p.x, _gy(car, p), p.z)

static func _fwd(m) -> Vector3:
	var car: Car = m.car
	var f := car.global_transform.basis.x
	return Vector3(f.x, 0.0, f.z).normalized()

# 车前 ds 米放一个别人（槽 1）的地上道具，方向沿赛道
static func _drop_ahead(m, kind: String, ds: float, lat: float) -> void:
	var items: Items = m.items
	var tr: Track = m.world.track
	var p := _ahead(m, ds, lat)
	tr.query(p, -1)
	var d := Vector3(tr.q_dir.x, 0.0, tr.q_dir.y).normalized()
	items.on_event(_ev(kind, {"p": _ue(p), "d": _ue(d)}))

# 假傀儡（槽 1）放到车旁（纵向 ds、横向 lat 米），带效果位 fx
static func _fake_at(m, ds: float, lat: float, fx: int) -> void:
	var items: Items = m.items
	var car: Car = m.car
	var p := car.global_position + car.global_transform.basis.x * ds + car.global_transform.basis.z * lat
	_fake.global_transform = Transform3D(car.global_transform.basis, p)
	_fake.fx = fx
	_fake.visible = true
	items.test_pups = {1: _fake}

static func _fake_off() -> void:
	_fake.fx = 0
	_fake.global_position = Vector3(0, -2000, 0)

static func _frames(m, n: int) -> void:
	for i in n:
		await m.get_tree().physics_frame

static func _sec(m, s: float) -> void:
	await _frames(m, maxi(1, int(round(s * 120.0))))

static func _inputs(car: Car, th: float, br: float, st: float, hand: bool) -> void:
	car.in_throttle = th
	car.in_brake = br
	car.in_steer = st
	car.in_hand = hand

static func _gy(car: Car, p: Vector3) -> float:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 4, 0), p - Vector3(0, 12, 0), 1)
	var h := car.get_world_3d().direct_space_state.intersect_ray(q)
	return (h["position"] as Vector3).y if not h.is_empty() else p.y

# 放到测试路段 _s0 + ds 处（横偏 lat）、沿赛道（速度带坡度）、车速 kmh
static func _place(m, kmh: float, ds := 20.0, lat := 0.0) -> void:
	var car: Car = m.car
	_inputs(car, 0.0, 0.0, 0.0, false)
	var tr: Track = m.world.track
	var p := tr.point(_s0 + ds, lat)
	tr.query(p, -1)
	var yaw := atan2(tr.q_dir.y, tr.q_dir.x)
	car.teleport(Vector3(p.x, _gy(car, p) + 0.1, p.z), yaw, Chaos.dir3(tr, _s0 + ds, lat) * (kmh / 3.6))
	Chaos._race_sync(m, _s0 + ds)
	var cm: Variant = m.cam
	if cm is Cam:
		(cm as Cam).snap()
	await _frames(m, 3)

# 沿赛道开：对着赛道方向、往原来的横偏拉
static func _steer(m) -> float:
	var car: Car = m.car
	var tr: Track = m.world.track
	tr.query(car.global_position, car.hint)
	var e := wrapf(atan2(tr.q_dir.y, tr.q_dir.x) - car.heading(), -PI, PI)
	return clampf(rad_to_deg(e) / 12.0 - tr.q_lat * 0.08, -1.0, 1.0)

# 按住油门 / 刹车开 sec 秒（auto = 沿赛道打方向；treadmill = 快到直道头就挪回起点、车速横偏不变），记车速 / 离地 / 转角 / 横摆
static func _run(m, sec: float, th: float, br: float, auto := false, keep_lat := false, treadmill := false) -> Dictionary:
	var car: Car = m.car
	var tr: Track = m.world.track
	var r := {"vmax": 0.0, "vmin": 1e9, "vend": 0.0, "hmax": -1e9, "air": 0.0, "turn": 0.0, "yawmax": 0.0}
	var hp := car.heading()
	for i in maxi(1, int(round(sec * 120.0))):
		_inputs(car, th, br, _steer(m) if auto else 0.0, false)
		await m.get_tree().physics_frame
		var p := car.global_position
		tr.query(p, car.hint)
		r["vmax"] = maxf(float(r["vmax"]), car.kmh)
		r["vmin"] = minf(float(r["vmin"]), car.kmh)
		r["hmax"] = maxf(float(r["hmax"]), p.y - tr.q_y)
		r["yawmax"] = maxf(float(r["yawmax"]), absf(car.angular_velocity.y))
		if car.grounded < 2:
			r["air"] = float(r["air"]) + 1.0 / 120.0
		var hc := car.heading()
		r["turn"] = float(r["turn"]) + absf(rad_to_deg(wrapf(hc - hp, -PI, PI)))
		hp = hc
		if treadmill and fposmod(tr.q_s - _s0, tr.length) > _slen - 80.0:
			var ql := clampf(tr.q_lat, -3.0, 3.0)
			var q := tr.point(_s0 + 10.0, ql)
			tr.query(q, -1)
			var yaw := atan2(tr.q_dir.y, tr.q_dir.x)
			car.teleport(Vector3(q.x, _gy(car, q) + 0.1, q.z), yaw, Chaos.dir3(tr, _s0 + 10.0, ql) * car.speed)
	r["vend"] = car.kmh
	var _k := keep_lat
	return r

# 等落地稳住（最多 maxs 秒）
static func _land(m, maxs: float) -> void:
	var car: Car = m.car
	var g := 0.0
	for i in int(maxs * 120.0):
		_inputs(car, 0.0, 0.3, 0.0, false)
		await m.get_tree().physics_frame
		g = g + 1.0 / 120.0 if car.grounded >= 2 else 0.0
		if g > 0.25:
			break

static func _alpha(n: Node3D) -> float:
	var a := 0.0
	for x in n.find_children("*", "MeshInstance3D", true, false):
		a = maxf(a, (x as MeshInstance3D).transparency)
	return a
