class_name ChaosTest2
extends RefCounted
# --chaostest 的 v2.13 部分（规格13 §2.3，Chaos.run_test 调）：
# - table：生成的 ChaosTable 和 tools/net/chaos_effects.json 逐项比对（82 项 = 80 个效果 + 2 个内部效果，常数、分类、内部效果）；
# - layout：seed 123456 的赛道摆放（规格13 §2.1 的 Lcg 和取数顺序）打印出来，和 UE 给的结果（黑潮，UE 样条长 2784.923）逐项比对，
#   再用同样的赛道长调 Python 参考端（apex_lan_peer.py layout）比对；
# - 51–80 每个效果：放车、加效果（和联机同一个入口 apply_now）、量物理（规格13 §2.3 列的那些），到时 / clear_all 后还原由 Chaos._restore 查；
# - bomb_internal：烫手山芋的内部效果（bomb_pass 换持有者、不改当前效果；bomb_boom 护盾挡不住、把持有者炸飞；to 空 = 拆除）。
# 小工具都用 Chaos 的（_place / _run / _apply / _frames …）。要两辆车的（连体绳、大脚怪碾压、光轮尾迹、地狱火的火）用 Chaos 的假傀儡（槽 1）
# 和假车辆记录（test_recs）；烫手山芋的传递 / 爆炸另在联机测试 chaos_bomb / chaos_client 里测

const SEED := 123456
# UE 的结果（协调员 2026-12-03 转来：KuroshioCircuit，UE 样条长 L = 2784.923，hw = 8.95）
const UE_L := 2784.923
const UE_HW := 8.95
const UE_RNG := [0.634674725, 0.275280326, 0.029300585, 0.150478652, 0.249984766, 0.178464507]
const UE_BOOST := [116.0, 256.0, 396.0, 536.0, 676.0]
const UE_JUMP := [106.0, 326.0, 546.0, 766.0, 986.0]
const UE_OIL := [[66.0, 1.7373], [156.0, -2.8989], [246.0, -6.0720, 6.0720], [336.0, -4.5088], [426.0, -3.2252]]
const UE_TRAFFIC := [[461.387, 0, -4.9225, 0, 0], [660.224, 0, -4.9225, 6, 0], [903.889, 1, 0.0, 1, 2], [1080.702, 0, -4.9225, 1, 0], [1324.205, 1, 0.0, 0, 2]]
const UE_TRAFFIC_N := 13
const UE_PHI := 3.987779

static func _p(id: String) -> Dictionary:
	return ChaosTable.find(id)["p"]

static func _msg(t: String) -> void:
	Chaos._msg = t

# ------------------------------------------------------------------ 表
static func table_check() -> String:
	var path := ProjectSettings.globalize_path("res://").path_join("../tools/net/chaos_effects.json").simplify_path()
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return "读不到 %s" % path
	var j: Variant = JSON.parse_string(f.get_as_text())
	if not (j is Dictionary):
		return "chaos_effects.json 不是 JSON"
	var jd: Dictionary = j
	var js: Array = jd.get("effects", [])
	if js.size() != ChaosTable.EFFECTS.size():
		return "个数不同：json %d / 表 %d" % [js.size(), ChaosTable.EFFECTS.size()]
	var bad: Array = []
	for i in js.size():
		if var_to_str(ItemTest._num(js[i])) != var_to_str(ItemTest._num(ChaosTable.EFFECTS[i])):
			bad.append(String((js[i] as Dictionary).get("id", "?")))
	if not bad.is_empty():
		return "和 json 不一样：%s" % str(bad)
	if int(jd.get("version", 0)) != ChaosTable.VERSION or absf(float(jd.get("every_s", 0)) - ChaosTable.EVERY) > 1e-9 or absf(float(jd.get("roulette_s", 0)) - ChaosTable.ROULETTE) > 1e-9 \
			or int(jd.get("no_repeat", 0)) != ChaosTable.NO_REPEAT or absf(float(jd.get("relax_pad_s", 0)) - ChaosTable.RELAX_PAD) > 1e-9 \
			or absf(float(jd.get("teleport_grace_s", 0)) - ChaosTable.TELEPORT_GRACE) > 1e-9:
		return "常数不一样"
	# 内容版本：表 = json 的（表是从它生成的），v2.14 的表是 2.14（规格14 §0），且不晚于本机内容版本 Net.CONTENT
	if String(jd.get("content", "")) != ChaosTable.CONTENT or ChaosTable.CONTENT != "2.14" or not Net.version_le(ChaosTable.CONTENT, Net.CONTENT):
		return "内容版本不对：json %s / 表 %s（要 2.14）/ Net %s" % [String(jd.get("content", "")), ChaosTable.CONTENT, Net.CONTENT]
	var internal: Array = []
	var pub: Array = []
	for e in ChaosTable.EFFECTS:
		if bool((e as Dictionary).get("internal", false)):
			internal.append(String(e["id"]))
		else:
			pub.append(String(e["id"]))
	if internal != ["bomb_pass", "bomb_boom", "box_tag"] or pub.size() != 104 or ChaosTable.INTERNAL != internal:
		return "内部效果 / 可抽的个数不对：%s / %d" % [str(internal), pub.size()]
	if pub.slice(50, 80) != Chaos.NEW_IDS:
		return "51–80 的顺序和 Chaos.NEW_IDS 不一样"
	if pub.slice(80, 100) != Chaos214.IDS:
		return "81–100 的顺序和 Chaos214.IDS 不一样"
	var keys_bad: Array = []
	for id in ["boost_pads", "jump_pads", "oil_field", "traffic", "narrow", "tornado", "black_hole", "police", "tether", "item_rain",
			"tsunami", "sweepers", "box_leader", "leader_ghost", "overtake"]:
		if not bool(ChaosTable.find(id).get("race_only", false)):
			keys_bad.append(id)
	if not bool(ChaosTable.find("item_rain").get("items_only", false)) or int(ChaosTable.find("bomb").get("min_players", 0)) != 2:
		keys_bad.append("items_only / min_players")
	if not bool(ChaosTable.find("box_leader").get("items_only", false)):
		keys_bad.append("box_leader items_only")
	for id2 in ["bumper_cars", "car_swap", "slipstream", "static_shock", "box_leader", "leader_ghost", "overtake"]:
		if int(ChaosTable.find(id2).get("min_players", 0)) != 2:
			keys_bad.append(id2 + " min_players")
	if not bool(ChaosTable.find("box_tag").get("internal", false)):
		keys_bad.append("box_tag internal")
	if not keys_bad.is_empty():
		return "新键不对：%s" % str(keys_bad)
	_msg("107 项（104 个效果 + 内部效果 bomb_pass / bomb_boom / box_tag）和 tools/net/chaos_effects.json 逐项一样（内容版本 %s，表版本 %d；Net.CONTENT 现在 %s，合并时改）；race_only 15 个、items_only item_rain / box_leader、min_players 2 共 8 个" % [
		ChaosTable.CONTENT, ChaosTable.VERSION, Net.CONTENT])
	return ""

# ------------------------------------------------------------------ 赛道摆放（seed 123456）
static func _fmt_oil(rows: Array, n: int) -> String:
	var out := PackedStringArray()
	for k in mini(n, rows.size()):
		var r: Array = rows[k]
		var t := "k=%d s=%.3f 横向 %+.4f" % [k, float(r[0]), float(r[1])]
		if r.size() > 2:
			t += " / 第二滩 %+.4f" % float(r[2])
		out.append(t)
	return " | ".join(out)

static func _fmt_traffic(cars: Array, n: int) -> String:
	var out := PackedStringArray()
	for i in mini(n, cars.size()):
		var c: Dictionary = cars[i]
		out.append("i=%d s=%.3f 车道 %d 横向 %+.4f 车模 %d（%s）漆 %d" % [i, float(c["s"]), int(c["lane"]), float(c["lat"]), int(c["model"]),
			String(GameData.cars[clampi(int(c["model"]), 0, GameData.cars.size() - 1)]["id"]), int(c["paint"])])
	return " | ".join(out)

static func _print_layout(nm: String, L: float, hw: float, tr: Track) -> void:
	print("[CHAOS] layout seed=%d %s L=%.3f hw=%.2f" % [SEED, nm, L, hw])
	var b := ChaosWorld.boost_layout(SEED, L, _p("boost_pads"))
	print("[CHAOS] layout   加速带前 5 条 s：%s（共 %d 条）" % [str(Array(b.slice(0, 5))), b.size()])
	if tr != null:
		var jp: Dictionary = _p("jump_pads")
		var cand: Array = []
		var base := fposmod(float(SEED), float(jp["spacing"])) + float(jp["offset"])
		for k in 5:
			cand.append(base + float(k) * float(jp["spacing"]))
		var kept := ChaosWorld.jump_layout(SEED, tr, jp)
		print("[CHAOS] layout   跳台候选前 5 个 s：%s；后面 %.0f 米内弯道半径都 > %.0f 米、留下的：%s" % [str(cand), float(jp["straight_len"]), float(jp["straight_r"]), str(Array(kept.slice(0, 8)))])
	var oil := ChaosWorld.oil_layout(SEED, L, hw, _p("oil_field"))
	print("[CHAOS] layout   油田前 5 排：%s（共 %d 排）" % [_fmt_oil(oil, 5), oil.size()])
	var tf := ChaosWorld.traffic_layout(SEED, L, hw, _p("traffic"))
	print("[CHAOS] layout   路人车 n=%d，前 5 辆：%s" % [tf.size(), _fmt_traffic(tf, 5)])
	print("[CHAOS] layout   龙卷风 φ=%.6f" % ChaosWorld.tornado_phi(SEED))

static func _near(a: float, b: float, tol: float) -> bool:
	return absf(a - b) <= tol

# 本端算的和一组参考值比（UE 给的 / Python 算的）：rng、加速带、跳台候选、油田前 5 排、路人车前 5 辆、φ。返回不一样的项
static func _cmp(ref: Dictionary, L: float, hw: float, tol: float) -> Array:
	var bad: Array = []
	var r := ChaosWorld.Lcg.new(SEED)
	var rr: Array = ref.get("rng", [])
	for i in rr.size():
		if not _near(r.next(), float(rr[i]), 5e-9):
			bad.append("rng[%d]" % i)
	var b := ChaosWorld.boost_layout(SEED, L, _p("boost_pads"))
	var rb: Array = ref.get("boost", [])
	for i in rb.size():
		if i >= b.size() or not _near(b[i], float(rb[i]), tol):
			bad.append("加速带[%d]" % i)
	var jp: Dictionary = _p("jump_pads")
	var rj: Array = ref.get("jump_cand", [])
	for i in rj.size():
		var cs := fposmod(float(SEED), float(jp["spacing"])) + float(jp["offset"]) + float(i) * float(jp["spacing"])
		if not _near(cs, float(rj[i]), tol):
			bad.append("跳台候选[%d]" % i)
	var oil := ChaosWorld.oil_layout(SEED, L, hw, _p("oil_field"))
	var ro: Array = ref.get("oil", [])
	for k in ro.size():
		var a: Array = ro[k]
		var o: Array = oil[k] if k < oil.size() else []
		if o.size() != a.size():
			bad.append("油田[%d] 滩数" % k)
			continue
		for q in a.size():
			if not _near(float(o[q]), float(a[q]), tol if q == 0 else 0.00006):
				bad.append("油田[%d][%d] %.5f≠%.5f" % [k, q, float(o[q]), float(a[q])])
	var tf := ChaosWorld.traffic_layout(SEED, L, hw, _p("traffic"))
	if ref.has("traffic_n") and tf.size() != int(ref["traffic_n"]):
		bad.append("路人车数 %d≠%d" % [tf.size(), int(ref["traffic_n"])])
	var rt: Array = ref.get("traffic", [])
	for i in rt.size():
		var x: Array = rt[i]
		var c: Dictionary = tf[i] if i < tf.size() else {}
		if c.is_empty() or not _near(float(c["s"]), float(x[0]), 0.0006) or int(c["lane"]) != int(x[1]) or not _near(float(c["lat"]), float(x[2]), 0.00006) \
				or int(c["model"]) != int(x[3]) or int(c["paint"]) != int(x[4]):
			bad.append("路人车[%d]" % i)
	if ref.has("phi") and not _near(ChaosWorld.tornado_phi(SEED), float(ref["phi"]), 2e-6):
		bad.append("φ")
	return bad

# Python 参考端（apex_lan_peer.py layout --json）用同一个赛道长 / 半宽算一遍。返回 {}（失败时带 "err"）
static func _python(L: float, hw: float) -> Dictionary:
	var peer := ProjectSettings.globalize_path("res://").path_join("../tools/net/apex_lan_peer.py").simplify_path()
	var out: Array = []
	var py := "python" if OS.get_name() == "Windows" else "python3"
	var code := OS.execute(py, [peer, "layout", "--seed", str(SEED), "--track-len", "%.6f" % L, "--hw", "%.6f" % hw, "--json"], out, true)
	if code != 0 or out.is_empty():
		return {"err": "Python 退出码 %d：%s" % [code, str(out).substr(0, 300)]}
	for line in String(out[0]).split("\n"):
		var t := line.strip_edges()
		if t.begins_with("{"):
			var v: Variant = JSON.parse_string(t)
			if v is Dictionary:
				var d: Dictionary = v
				var ref := {"rng": d.get("rng", []), "boost": d.get("boost", []), "jump_cand": d.get("jump_cand", []), "traffic_n": d.get("traffic_n", 0), "phi": d.get("phi", 0.0)}
				var oil: Array = []
				for row in d.get("oil", []):
					oil.append(row)
				ref["oil"] = oil
				var tf: Array = []
				for c in d.get("traffic", []):
					var cd: Dictionary = c
					tf.append([float(cd["s"]), int(cd["lane"]), float(cd["lat"]), int(cd["model"]), int(cd["paint"])])
				ref["traffic"] = tf
				return ref
	return {"err": "Python 没打出 JSON：%s" % String(out[0]).substr(0, 300)}

static func layout(m) -> String:
	var tr: Track = m.world.track
	var hw: float = Track.ROAD_HW
	var fuji := String(GameData.MAPS[0]["id"])
	_print_layout(fuji, tr.length, hw, tr)
	var kt := Track.new()
	kt.setup(GameData._json("res://assets/maps/KuroshioCircuit/map.json"))
	_print_layout("KuroshioCircuit（本端赛道长）", kt.length, UE_HW, kt)
	_print_layout("KuroshioCircuit（UE 样条长）", UE_L, UE_HW, kt)
	var bad: Array = []
	var ue := {"rng": UE_RNG, "boost": UE_BOOST, "jump_cand": UE_JUMP, "oil": UE_OIL, "traffic": UE_TRAFFIC, "traffic_n": UE_TRAFFIC_N, "phi": UE_PHI}
	var b_ue := _cmp(ue, UE_L, UE_HW, 0.0006)
	if not b_ue.is_empty():
		bad.append("和 UE 不一样：%s" % str(b_ue))
	var npy := 0
	for k in 2:
		var L := tr.length if k == 0 else UE_L
		var h := hw if k == 0 else UE_HW
		var ref := _python(L, h)
		if ref.has("err"):
			bad.append(String(ref["err"]))
			continue
		var b_py := _cmp(ref, L, h, 0.0006)
		if not b_py.is_empty():
			bad.append("和 Python 不一样（L=%.3f）：%s" % [L, str(b_py)])
		else:
			npy += 1
	_msg("seed %d：UE 给的黑潮结果（rng 前 6 个、加速带 / 跳台候选 / 油田 / 路人车前 5、φ）逐项一样 %s；Python 参考端算 %s 和黑潮（UE 长度）逐项一样 %d/2" % [
		SEED, b_ue.is_empty(), fuji, npy])
	return "; ".join(bad)

# ------------------------------------------------------------------ 51–80
static func _in_straight(s: float, lo: float, hi: float, tr: Track) -> bool:
	var d := fposmod(s - Chaos._s0, tr.length)
	return d >= lo and d <= Chaos._slen - hi

# 赛道位置 s 在测试路段起点后面多少米（按圈取模）
static func _ds(s: float, tr: Track) -> float:
	return fposmod(s - Chaos._s0, tr.length)

static func _pad_in(pads: PackedFloat64Array, tr: Track, lo: float, hi: float) -> float:
	for s in pads:
		if _in_straight(s, lo, hi, tr):
			return s
	return -1.0

# 放到测试路段 _s0 + ds、横偏 lat，车头比赛道方向往右偏 ang 弧度（速度沿车头，带坡度）
static func _place_h(m, c: Chaos, kmh: float, ds: float, lat: float, ang: float) -> void:
	c.clear_all()
	var car: Car = m.car
	Chaos._inputs(car, 0.0, 0.0, 0.0, false)
	var tr: Track = m.world.track
	var s := Chaos._s0 + ds
	var p := tr.point(s, lat)
	tr.query(p, -1)
	var yaw := atan2(tr.q_dir.y, tr.q_dir.x) + ang
	var d3 := Chaos.dir3(tr, s, lat)
	var hd := Vector3(cos(yaw), 0.0, sin(yaw)) * Vector2(d3.x, d3.z).length() + Vector3(0.0, d3.y, 0.0)
	car.teleport(Vector3(p.x, Chaos._gy(car, p) + 0.1, p.z), yaw, hd * (kmh / 3.6))
	var cm: Variant = m.cam
	if cm is Cam:
		(cm as Cam).snap()
	await Chaos._frames(m, 3)

# 斜着撞护墙：横向速度从往外变成往里（或停）那一下的前后车速、失速
static func _wall_run(m, sec: float) -> Dictionary:
	var car: Car = m.car
	var tr: Track = m.world.track
	var out := {"vb": 0.0, "va": 0.0, "stun": 0.0, "hit": false}
	var prev_out := 0.0
	for i in int(sec * 120.0):
		Chaos._inputs(car, 0.0, 0.0, 0.0, false)
		var spd := car.speed
		await m.get_tree().physics_frame
		tr.query(car.global_position, car.hint)
		var r3 := Vector3(-tr.q_dir.y, 0.0, tr.q_dir.x)
		var vo := car.linear_velocity.dot(r3) * signf(tr.q_lat)
		if prev_out > 1.0 and vo < 0.3:
			out["vb"] = spd
			await Chaos._frames(m, 3)
			out["va"] = car.speed
			out["stun"] = car.stun_t
			out["hit"] = true
			return out
		prev_out = vo
	return out

static func _stat(c: Chaos, k: String) -> int:
	return int(c._cw.stat.get(k, 0))

static func _statf(c: Chaos, k: String) -> float:
	return float(c._cw.stat.get(k, 0.0))

# 截图那一遍（软件渲染很慢）：只放车、加效果、等一会儿截图，不量
static func _shot_only(m, c: Chaos, id: String, shots: String) -> String:
	var parked := ["tornado", "black_hole", "meteor", "ufo", "bomb", "police"]
	await Chaos._place(m, c, 0.0 if parked.has(id) else 60.0, 30.0)
	Chaos._fake_near(m)
	var extra := {"seed": SEED}
	match id:
		"tornado":
			extra["s"] = Chaos._prog_ahead(m, 30.0)
		"black_hole":
			extra["s"] = Chaos._prog_ahead(m, 25.0)
		"police":
			extra["s"] = Chaos._prog_ahead(m, -25.0)
	var who: Array = [0, 1]
	if ["decoys", "monster", "ufo", "bomb", "inferno"].has(id):
		who = [1]
	Chaos._apply(c, id, who, extra)
	for i in 36:
		Chaos._inputs(m.car, 0.0 if parked.has(id) else 0.3, 0.0, 0.0, false)
		await m.get_tree().physics_frame
	await Chaos._shot(m, shots, id)
	return ""

static func case(m, c: Chaos, id: String, shots: String) -> String:
	var car: Car = m.car
	var tr: Track = m.world.track
	var w: World = m.world
	var cw: ChaosWorld = c._cw
	var top := float(car.info.get("top", 368.0))
	_msg("")
	if shots != "":
		return await _shot_only(m, c, id, shots)
	match id:
		"boost_pads":
			var ps := _pad_in(ChaosWorld.boost_layout(SEED, tr.length, _p(id)), tr, 40.0, 60.0)
			if ps < 0.0:
				return "测试路段上没有加速带"
			await Chaos._place(m, c, 100.0, _ds(ps, tr) - 25.0)
			Chaos._apply(c, id, [0], {"seed": SEED})
			var b0 := _stat(c, "boost")
			var vb := 0.0
			var va := 0.0
			for i in 200:
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				var spd := car.speed
				await m.get_tree().physics_frame
				if _stat(c, "boost") > b0:
					vb = spd
					await Chaos._frames(m, 2)
					va = car.speed
					break
			var pads_vis := 0
			for n in cw._pad_boost:
				if (n as Node3D).visible:
					pads_vis += 1
			_msg("赛道 %.0f 米处的加速带：%.0f → %.0f km/h（+%.1f m/s，表里 +%.0f），画出来 %d 条（±400 米内）" % [ps, vb * 3.6, va * 3.6, va - vb, float(_p(id)["boost"]), pads_vis])
			if not (_stat(c, "boost") == b0 + 1 and va - vb > 14.0 and pads_vis >= 2):
				return "加速带没加速"
		"jump_pads":
			var sd := SEED
			var ps2 := -1.0
			for k in 400:
				ps2 = _pad_in(ChaosWorld.jump_layout(SEED + k, tr, _p(id)), tr, 40.0, 60.0)
				if ps2 >= 0.0:
					sd = SEED + k
					break
			if ps2 < 0.0:
				return "测试路段上找不到跳台"
			# 90 km/h 从跳台前 15 米滑过去：约 0.6 秒上跳台，竖直 9 m/s 腾空约 1.8 秒
			await Chaos._place(m, c, 90.0, _ds(ps2, tr) - 15.0)
			Chaos._apply(c, id, [0], {"seed": sd})
			var j0 := _stat(c, "jump")
			var r: Dictionary = await Chaos._run(m, 2.8, 0.0, 0.0, 0.0)
			await Chaos._land(m, 3.0)
			_msg("seed %d 在 %.0f 米处的跳台：触发 %d 次，腾空 %.2f 秒、最高离地 %.1f m（竖直至少 %.0f m/s）" % [sd, ps2, _stat(c, "jump") - j0, float(r["air"]), float(r["hmax"]), float(_p(id)["vy"])])
			if not (_stat(c, "jump") == j0 + 1 and float(r["air"]) > 0.8 and float(r["hmax"]) > 2.0):
				return "跳台没把车弹起来"
		"oil_field":
			var os := -1.0
			var olat := 0.0
			for row in ChaosWorld.oil_layout(SEED, tr.length, Track.ROAD_HW, _p(id)):
				var r0: Array = row
				if _in_straight(float(r0[0]), 40.0, 40.0, tr):
					os = float(r0[0])
					olat = float(r0[1])
					break
			if os < 0.0:
				return "测试路段上没有油田"
			await Chaos._place(m, c, 80.0, _ds(os, tr) - 20.0, olat)
			Chaos._apply(c, id, [0], {"seed": SEED})
			var o0 := _stat(c, "oil")
			var v0 := car.kmh
			var spin := 0.0
			var vmin := 999.0
			for i in 150:
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				await m.get_tree().physics_frame
				spin = maxf(spin, car.spin_t)
				vmin = minf(vmin, car.kmh)
			_msg("开过 %.0f 米处横向 %+.2f 的那滩油：中招 %d 次，打滑 %.2f 秒，车速 %.0f → 最低 %.0f km/h" % [os, olat, _stat(c, "oil") - o0, spin, v0, vmin])
			if not (_stat(c, "oil") == o0 + 1 and spin > 0.5 and vmin < v0 * 0.75):
				return "没压上油"
		"traffic":
			# 路人车约每 220 米一辆：找一个有一辆落在测试路段里的 seed
			var ts := -1.0
			var tl := 0.0
			var sd3 := SEED
			for k in 400:
				for cd in ChaosWorld.traffic_layout(SEED + k, tr.length, Track.ROAD_HW, _p(id)):
					var c0: Dictionary = cd
					if _in_straight(fposmod(float(c0["s"]), tr.length), 40.0, 120.0, tr):
						ts = fposmod(float(c0["s"]), tr.length)
						tl = float(c0["lat"])
						break
				if ts >= 0.0:
					sd3 = SEED + k
					break
			if ts < 0.0:
				return "测试路段上没有路人车"
			# 放在它后面 25 米、同一条车道，120 km/h：接近速度约 13 m/s（路人车 20 m/s 往前开），约 2 秒追尾
			await Chaos._place(m, c, 120.0, _ds(ts, tr) - 25.0, tl)
			Chaos._apply(c, id, [0], {"seed": sd3})
			var t0 := _stat(c, "traffic")
			var vb2 := 0.0
			var va2 := 0.0
			var vy := 0.0
			for i in 480:
				Chaos._inputs(car, 0.4, 0.0, 0.0, false)
				var spd2 := car.speed
				await m.get_tree().physics_frame
				if _stat(c, "traffic") > t0:
					vb2 = spd2
					for k in 30:
						await m.get_tree().physics_frame
						vy = maxf(vy, car.linear_velocity.y)
						if k == 2:
							va2 = car.speed
					break
			var shown := 0
			for cd2 in cw.tf:
				if not (cd2["vis"] as Dictionary).is_empty():
					shown += 1
			_msg("追尾 %.0f 米处车道横向 %+.2f 的路人车：中招 %d 次，车速 %.0f → %.0f km/h，向上 %.1f m/s；±400 米内画出 %d 辆（共 %d 辆）" % [ts, tl, _stat(c, "traffic") - t0, vb2 * 3.6, va2 * 3.6, vy, shown, cw.tf.size()])
			if not (_stat(c, "traffic") == t0 + 1 and va2 < vb2 * 0.5 and vy > 1.5 and shown >= 1):
				return "没撞上路人车"
		"narrow":
			await _place_h(m, c, 100.0, 30.0, 0.0, 0.35)
			Chaos._apply(c, id, [0])
			var f0 := car.cx_fence_hits
			var vb3 := 0.0
			var va3 := 0.0
			for i in 150:
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				var spd3 := car.speed
				await m.get_tree().physics_frame
				if car.cx_fence_hits > f0:
					vb3 = spd3
					await Chaos._frames(m, 3)
					va3 = car.speed
					break
			tr.query(car.global_position, car.hint)
			var lat_a := tr.q_lat
			var fence := car.cx_fence
			var fvis := cw._fence_mi.visible and cw._fence.visible_instance_count > 10
			# 生效时已经在栏外的车不受罚
			await _place_h(m, c, 60.0, 30.0, 6.0, 0.12)
			Chaos._apply(c, id, [0])
			var f1 := car.cx_fence_hits
			await Chaos._run(m, 0.5, 0.0, 0.0, 0.0)
			var out_ok := car.cx_fence_hits == f1 and not car.cx_fence_in
			_msg("栅栏在 ±%.2f 米：100 km/h 斜 20° 撞上去 %.0f → %.0f km/h，被推回栏内（横向 %+.2f），激光画出来 %s；生效时在栏外的车不受罚 %s" % [fence, vb3 * 3.6, va3 * 3.6, lat_a, fvis, out_ok])
			if not (car.cx_fence_hits >= f1 and vb3 > 0.0 and va3 < vb3 * 0.85 and absf(lat_a) < fence + 0.6 and fvis and out_ok):
				return "撞栏没扣速 / 没拦住"
		"pinball":
			# 规格14 §1.1 起游戏里没有护墙：测试自己立一道虚拟护墙（car.wall_lat = 路面半宽，和以前的护墙一样），测完拆掉；
			# 真实的护栏碰撞带（§2.3，危险路段才有）这期间关掉
			car.wall_lat = Track.ROAD_HW
			m._real_walls(false)
			await _place_h(m, c, 100.0, 30.0, 5.0, 0.35)
			var a: Dictionary = await _wall_run(m, 1.2)
			await _place_h(m, c, 100.0, 30.0, 5.0, 0.35)
			Chaos._apply(c, id, [0])
			var b0p := car.cx_bounces
			var i0 := car.wall_impacts
			var b: Dictionary = await _wall_run(m, 1.2)
			car.wall_lat = 0.0
			m._real_walls(true)
			_msg("100 km/h 斜 20° 撞护墙：平时 %.0f → %.0f km/h（失速 %.2f 秒）；弹球 %.0f → %.0f km/h（失速 %.2f 秒，反弹 %d 次，算撞墙 %d 次）" % [
				float(a["vb"]) * 3.6, float(a["va"]) * 3.6, float(a["stun"]), float(b["vb"]) * 3.6, float(b["va"]) * 3.6, float(b["stun"]), car.cx_bounces - b0p, car.wall_impacts - i0])
			if not (bool(a["hit"]) and bool(b["hit"]) and car.cx_bounces > b0p and car.wall_impacts == i0 and float(b["va"]) > float(b["vb"]) * 0.9 and float(b["stun"]) <= 0.0
					and float(a["va"]) < float(a["vb"]) * 0.85):
				return "弹球护墙不对"
		"tornado":
			await Chaos._place(m, c, 0.0, 60.0, 0.0)
			var p0 := car.global_position
			# EFFECT 的 s 是路线米（规格14 §1.11）：要“前方 60 米”就把前方 60 米的样条位置换成进度
			Chaos._apply(c, id, [0], {"s": Chaos._prog_ahead(m, 60.0), "seed": SEED})
			var l0 := _stat(c, "lift")
			var hmax := 0.0
			var t_l := -1.0
			for i in 8 * 120:
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				await m.get_tree().physics_frame
				hmax = maxf(hmax, car.global_position.y - p0.y)
				if _stat(c, "lift") > l0 and t_l < 0.0:
					t_l = float(i) / 120.0
				if t_l >= 0.0 and float(i) / 120.0 > t_l + 1.2:
					break
			var moved := Vector2(car.global_position.x - p0.x, car.global_position.z - p0.z).length()
			var vis := cw._tw.visible
			_msg("龙卷风从前方 60 米迎面过来（φ=%.3f）：最大拉力 %.1f m/s²，%.1f 秒时被卷起来（%d 次），最高 %.1f m，被拖走 %.1f m，漏斗画出来 %s" % [
				ChaosWorld.tornado_phi(SEED), _statf(c, "pull_max"), t_l, _stat(c, "lift") - l0, hmax, moved, vis])
			if not (_statf(c, "pull_max") > 3.0 and _stat(c, "lift") > l0 and hmax > 3.0 and moved > 2.0):
				return "没被拉近 / 卷起"
		"black_hole":
			await Chaos._place(m, c, 60.0, 30.0, 0.0)
			Chaos._apply(c, id, [0], {"s": Chaos._prog_ahead(m, 70.0), "seed": SEED})
			var e0 := _stat(c, "eat")
			var pb := 0.0
			var pa := 0.0
			var vb4 := 0.0
			var va4 := 0.0
			for i in 7 * 120:
				Chaos._inputs(car, 0.3, 0.0, Chaos._steer_to_track(m), false)
				var pr: float = Chaos._race_s(m)
				var spd4 := car.speed
				await m.get_tree().physics_frame
				if _stat(c, "eat") > e0:
					pb = pr
					vb4 = spd4
					await Chaos._frames(m, 3)
					tr.query(car.global_position, -1)
					pa = tr.q_s
					va4 = car.speed
					break
			var vis2 := cw._hole_n.visible
			# 规格14 §1.11：从自己的进度换成的样条位置往回挪 back 米（不跨门 0）
			var want4 := -float(_p(id)["back"])
			var sc4: Score = m.score
			if sc4.race.on:
				var u4 := sc4.race.cp.u_of(pb)
				want4 = maxf(u4 + want4, minf(u4, 30.0)) - u4
			_msg("黑洞在前方 70 米：最大吸力 %.1f m/s²，吞噬后沿赛道 %+.1f m（要 %+.0f ± 10），车速 %.0f → %.0f km/h（留 %.0f%%），黑洞画出来 %s" % [
				_statf(c, "pull_max"), tr.ds(pa, pb), want4, vb4 * 3.6, va4 * 3.6, float(_p(id)["keep_speed"]) * 100.0, vis2])
			if not (_stat(c, "eat") == e0 + 1 and absf(tr.ds(pa, pb) - want4) < 10.0 and va4 < vb4 * 0.55 and _statf(c, "pull_max") > 1.0):
				return "没被吸近 / 吞噬不对"
		"meteor":
			# 自己的随机数（seed + 槽号）：第一颗流星的偏移 = sqrt(第二个数) × scatter，找一个落在 4.5 米以内的
			var sd2 := SEED
			for k in 2000:
				var rg := ChaosWorld.Lcg.new(SEED + k)
				rg.next()
				if rg.next() < 0.25:
					sd2 = SEED + k
					break
			await Chaos._place(m, c, 0.0, 60.0, 0.0)
			Chaos._apply(c, id, [0], {"seed": sd2})
			var h0 := _stat(c, "meteor_hit")
			var vy2 := 0.0
			var warn := false
			for i in 4 * 120:
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				await m.get_tree().physics_frame
				vy2 = maxf(vy2, car.linear_velocity.y)
				warn = warn or (cw._warn_nodes[0] as Node3D).visible
				if _stat(c, "meteor_hit") > h0 and i > 300:
					break
			_msg("seed %d：%d 颗流星，砸中 %d 次，被砸飞向上 %.1f m/s，落点警告圈画出来 %s" % [sd2, _stat(c, "meteor"), _stat(c, "meteor_hit") - h0, vy2, warn])
			if not (_stat(c, "meteor_hit") > h0 and vy2 > 5.0 and warn):
				return "流星没砸中"
		"light_trails":
			await Chaos._place(m, c, 30.0, 40.0, 0.0)
			Chaos._apply(c, id, [0, 1], {"seed": SEED})
			# 假傀儡（槽 1）在车前 12 米处 0.6 秒从左 −6 走到右 +6，留下一道横着的尾迹；本机 30 km/h 滑行开过去（约 1.4 秒后到，尾迹活 2 秒、满 0.25 秒才算）
			var sx := Chaos._s0 + 52.0
			var th0 := _stat(c, "trail_hit")
			var spin2 := 0.0
			for i in 72:
				var la := lerpf(-6.0, 6.0, float(i) / 71.0)
				var pp := tr.point(sx, la)
				Chaos._fake.global_position = Vector3(pp.x, Chaos._gy(car, pp), pp.z)
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				await m.get_tree().physics_frame
			for i in 240:
				Chaos._inputs(car, 0.25, 0.0, Chaos._steer_to_track(m), false)
				await m.get_tree().physics_frame
				spin2 = maxf(spin2, car.spin_t)
				if _stat(c, "trail_hit") > th0:
					break
			var tvis := cw._trail_mi.visible
			_msg("开过傀儡横着留下的光轮尾迹：中招 %d 次，打滑 %.2f 秒，尾迹画出来 %s" % [_stat(c, "trail_hit") - th0, spin2, tvis])
			Chaos._fake_near(m)
			if not (_stat(c, "trail_hit") > th0 and spin2 > 0.3 and tvis):
				return "没撞上尾迹"
		"police":
			await Chaos._place(m, c, 50.0, 40.0, 0.0)
			var prog3: float = m.score.progress_m(tr)
			Chaos._apply(c, id, [0], {"s": prog3 - 60.0, "seed": SEED})
			var c0p := _stat(c, "caught")
			var vb5 := 0.0
			var va5 := 0.0
			var hint := String(c.hud_state()["hint"])
			for i in 3 * 120:
				Chaos._inputs(car, 0.35, 0.0, Chaos._steer_to_track(m), false)
				var spd5 := car.speed
				await m.get_tree().physics_frame
				if _stat(c, "caught") > c0p:
					vb5 = spd5
					await Chaos._frames(m, 2)
					va5 = car.speed
					break
			var bn := c.banner
			var stun := car.stun_t
			var t0p := Time.get_ticks_msec()
			while c.cur_id != "" and Time.get_ticks_msec() - t0p < 3500:
				await m.get_tree().physics_frame
			var ended := float(Time.get_ticks_msec() - t0p) / 1000.0
			var cwp = c._cw
			_msg("警车从后面 60 米追：逮住 %d 次，车速 %.0f → %.0f km/h（×%.1f），不能给油 %.1f 秒，横幅“%s”，提示“%s”，%.1f 秒后效果结束（车身红蓝闪 2 秒）（内部：hit %d me %d gone %s flash 剩 %.2f 秒 cw.id %s cur_end 剩 %d ms）" % [
				_stat(c, "caught") - c0p, vb5 * 3.6, va5 * 3.6, float(_p(id)["speed_mul"]), stun, bn, hint, ended,
				int(cwp._pol_hit), int(cwp._me()), str(cwp._pol_gone), float(cwp._pol_flash) - Net.now(), String(cwp.id), c.cur_end - Time.get_ticks_msec()])
			if not (_stat(c, "caught") == c0p + 1 and va5 < vb5 * 0.2 and stun > 1.5 and bn.contains("被警车逮住") and c.cur_id == "" and ended > 1.5):
				return "警车没逮住 / 没停车"
		"ufo":
			await Chaos._place(m, c, 60.0, 40.0, 0.0)
			var y0 := Chaos._gy(car, car.global_position)
			Chaos._apply(c, id, [0])
			var hmax2 := 0.0
			var v07 := -1.0
			var t0u := Time.get_ticks_msec()
			var vis3 := false
			while Time.get_ticks_msec() - t0u < 5300:
				Chaos._inputs(car, 1.0, 0.0, 1.0, false)      # 全油门满舵：输入应该全无效
				await m.get_tree().physics_frame
				var el := Time.get_ticks_msec() - t0u
				if el > 700 and v07 < 0.0:
					v07 = Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
				hmax2 = maxf(hmax2, car.global_position.y - y0)
				vis3 = vis3 or (cw._ufo.visible and cw._ufo_beam.visible)
			_msg("被 UFO 吸上去：0.7 秒时水平车速 %.2f m/s，最高离地 %.1f m（要 > 8），飞碟和光柱画出来 %s" % [v07, hmax2, vis3])
			if not (hmax2 > 8.0 and v07 < 2.0 and vis3):
				return "UFO 没把车吸起来"
		"bomb":
			await Chaos._place(m, c, 40.0, 40.0)
			Chaos._apply(c, id, [0])
			await Chaos._frames(m, 3)
			var hs: Dictionary = c.hud_state()
			var hint2 := String(hs["hint"])
			var lab := String(hs["label"])
			var bvis := cw._bomb_n.visible
			# 本地 20 秒到了还没收到 bomb_boom：炸弹画面再留 1.5 秒等它，然后才收起
			c.cur_end = Time.get_ticks_msec()
			await Chaos._frames(m, 3)
			var linger := cw._bomb_n.visible and c.cur_id == ""
			await Chaos._sec(m, 1.7)
			var gone := not cw._bomb_n.visible
			_msg("炸弹在自己车上：画出来 %s，提示“%s”，头上倒计时 %s；到时没收到 bomb_boom 时画面再留 1.5 秒 %s、之后收起 %s" % [bvis, hint2, lab, linger, gone])
			if not (bvis and hint2.begins_with("炸弹在你车上") and lab != "" and linger and gone):
				return "炸弹画面不对"
		"tether":
			await Chaos._place(m, c, 60.0, 20.0)
			var a2: Dictionary = await Chaos._run(m, 1.0, 0.0, 0.0, 0.0)
			await Chaos._place(m, c, 60.0, 20.0)
			Chaos._fake_near(m)
			var prog4: float = m.score.progress_m(tr)
			c.test_recs = {1: {"pos": Chaos._fake.global_position, "vel": Vector3.ZERO, "fwd": Vector3.RIGHT, "dist": prog4 + 200.0, "lap": 1, "fin": false}}
			Chaos._apply(c, id, [0, 1], {"a": 0, "b": 1})
			var b2: Dictionary = await Chaos._run(m, 1.0, 0.0, 0.0, 0.0)
			var rope := cw._rope.visible
			c.test_recs = {}
			_msg("对方进度在前面 200 米：松油门 1 秒 %.0f km/h（平时 %.0f），最大拉力 %.1f m/s²（max_acc %.0f），绳子画出来 %s" % [float(b2["vend"]), float(a2["vend"]), _statf(c, "tether_acc"), float(_p(id)["max_acc"]), rope])
			if not (float(b2["vend"]) > float(a2["vend"]) + 20.0 and rope):
				return "没被往前拉"
		"monster":
			await Chaos._place(m, c, 40.0)
			Chaos._fake_near(m)
			Chaos._apply(c, id, [0])
			await Chaos._frames(m, 3)
			# 车身抬高 / 傀儡外观在 _process 里做：施加那一步很重，后面 3 个物理帧可能挤在同一次主循环里、中间一次 _process 都没跑
			#（本机 Windows 上必现，车身还是 0 m）。process_frame 在各节点的 _process 之前发出，等一个还没跑到，要等两个（车身 1.3 m）
			await m.get_tree().process_frame
			await m.get_tree().process_frame
			var top_k := car.cx_top
			var self_ok := absf(top_k - float(_p(id)["top"])) < 0.001 and car.body_mesh.position.y > 1.0 and car.cx_wheel_k > 2.0 and Chaos._car_box_ok(car)
			Chaos._apply(c, id, [1])
			await Chaos._frames(m, 2)
			await m.get_tree().process_frame
			await m.get_tree().process_frame
			var fake_ok := Chaos._fake.body_mesh.position.y > 1.0 and (Chaos._fake.pivots[0] as Node3D).scale.x > 2.0 and Chaos._fake.cx_dark
			Chaos._fake.global_position = car.global_position + car.global_transform.basis.x * 1.0
			var k0 := _stat(c, "crush")
			var vy3 := 0.0
			var sq := 0.0
			for i in 60:
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				await m.get_tree().physics_frame
				vy3 = maxf(vy3, car.linear_velocity.y)
				sq = maxf(sq, car.squash_t)
			Chaos._fake_near(m)
			_msg("自己是大脚车：极速 ×%.2f、车身抬高 %.1f m、轮子 ×%.1f、碰撞盒不变 %s；别人的傀儡变大脚车 %s；被它碾过 %d 次、向上 %.1f m/s、外观压扁 %.1f 秒" % [
				top_k, float(_p(id)["lift"]), float(_p(id)["wheel"]), self_ok, fake_ok, _stat(c, "crush") - k0, vy3, sq])
			if not (self_ok and fake_ok and _stat(c, "crush") > k0 and vy3 > 4.0 and sq > 0.5):
				return "大脚怪不对"
		"item_rain":
			await Chaos._place(m, c, 40.0)
			Chaos._apply(c, id, [0])
			await Chaos._frames(m, 3)
			var bn2 := c.banner
			var ended2 := c.cur_id == ""
			await Chaos._sec(m, 1.0)
			var still := 0
			for n in cw._rain_nodes:
				if (n as Node3D).visible:
					still += 1
			await Chaos._sec(m, 1.3)
			var left := 0
			for n in cw._rain_nodes:
				if (n as Node3D).visible:
					left += 1
			_msg("横幅“%s”，瞬间效果已经结束 %s，1 秒后还在掉的道具箱 %d 个，2.3 秒后 %d 个（独立播满 2 秒；发道具是房主的事，见联机测试）" % [bn2, ended2, still, left])
			if not (bn2.begins_with("道具雨") and ended2 and still >= 5 and left == 0):
				return "道具雨画面不对"
		"cannon":
			# 这里测非竞速的老规则（沿赛道切线制导、往中线收，落回路上）；竞速里朝下一个门的制导在 --racetest 里测（规格14 §1.11）
			var sc5: Score = m.score
			sc5.laps_total = 0
			await Chaos._place(m, c, 30.0, 20.0, 3.0)
			Chaos._apply(c, id, [0])
			var air := 0.0
			var hmax3 := -1e9
			var landed := false
			var lat_l := 99.0
			for i in 8 * 120:
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				await m.get_tree().physics_frame
				tr.query(car.global_position, car.hint)
				hmax3 = maxf(hmax3, car.global_position.y - tr.q_y)
				if car.grounded < 2:
					air += 1.0 / 120.0
				elif air > 0.5:
					landed = true
					lat_l = tr.q_lat
					break
			await Chaos._land(m, 2.0)
			sc5.laps_total = 3
			_msg("从横向 +3 m 发射：腾空 %.2f 秒、最高离地 %.1f m，落地横向 %+.2f m（路面半宽 ±%.2f）" % [air, hmax3, lat_l, Track.ROAD_HW])
			if not (hmax3 > 8.0 and air > 2.0 and landed and absf(lat_l) < Track.ROAD_HW - 1.0):
				return "大炮没打起来 / 落在赛道外"
		"parachute":
			# 同人间大炮：这里测非竞速的老规则，竞速里朝下一个门在 --racetest 里测
			var sc6: Score = m.score
			sc6.laps_total = 0
			await Chaos._place(m, c, 30.0, 10.0, 0.0)
			Chaos._apply(c, id, [0])
			var air2 := 0.0
			var canopy := false
			for i in 14 * 120:
				Chaos._inputs(car, 0.0, 0.0, 0.0, false)
				await m.get_tree().physics_frame
				if car.grounded < 2:
					air2 += 1.0 / 120.0
					canopy = canopy or cw._canopy.visible
				elif air2 > 1.0:
					break
			await Chaos._land(m, 2.0)
			sc6.laps_total = 3
			_msg("跳伞：滞空 %.2f 秒（要 > 5），开伞 %d 次、伞画出来 %s" % [air2, _stat(c, "chute"), canopy])
			if not (air2 > 5.0 and canopy and _stat(c, "chute") >= 1):
				return "滞空不够"
		"sideways":
			await Chaos._place(m, c, 100.0, 20.0, -6.0)
			Chaos._apply(c, id, [0])
			var r2: Dictionary = await Chaos._run(m, 1.0, 1.0, 0.0, 0.0)
			_msg("100 km/h 不打方向 1 秒：侧滑角最大 %.1f°（要 > 30，目标 %.0f°），漂移中 %s" % [maxf(float(r2["bmax"]), _statf(c, "beta_max")), float(_p(id)["angle"]), car.drift_on])
			if not (maxf(float(r2["bmax"]), _statf(c, "beta_max")) > 30.0):
				return "没横着走"
		"hover":
			await Chaos._place(m, c, 80.0, 20.0, -5.0)
			var a3: Dictionary = await Chaos._run(m, 1.2, 1.0, 0.0, 1.0)
			await Chaos._place(m, c, 80.0, 20.0, -5.0)
			Chaos._fake_near(m)
			Chaos._apply(c, id, [0, 1])
			var b3: Dictionary = await Chaos._run(m, 1.2, 1.0, 0.0, 1.0)
			var ya := absf(rad_to_deg(float(a3["yaw"])))
			var yb := absf(rad_to_deg(float(b3["yaw"])))
			var vx := car.visual_xf()
			var lifted := (car.vis.global_position - vx.origin).dot(vx.basis.y.normalized()) > 1.2
			var flift := Chaos._fake.vis.position.y > 1.2
			var imm := not car.item_hit("oil", 1.0) and car.last_guard == Car.GUARD_IMMUNE
			var hvis := (cw._hov[0] as Node3D).visible
			_msg("80 km/h 满舵 1.2 秒转了 %.0f°（平时 %.0f°，少 %.0f%%），侧滑最大 %.1f°（平时 %.1f°）；自己 / 傀儡外观抬高 %s / %s，车底蓝光 %s，地上的油免疫 %s" % [
				yb, ya, (1.0 - yb / maxf(ya, 0.1)) * 100.0, float(b3["bmax"]), float(a3["bmax"]), lifted, flift, hvis, imm])
			if not (yb < ya * 0.8 and lifted and flift and imm and hvis):
				return "悬浮不对"
		"decoys":
			await Chaos._place(m, c, 40.0)
			Chaos._fake_near(m)
			Chaos._apply(c, id, [1])
			await Chaos._frames(m, 4)
			var n1 := 0
			for d in cw._decoy:
				if (d["root"] as Node3D).visible and (d["root"] as Node3D).global_position.distance_to(Chaos._fake.global_position) < 16.0:
					n1 += 1
			var hid := Chaos._fake.cx_hide_tag
			Chaos._apply(c, id, [0])
			await Chaos._frames(m, 4)
			var n2 := 0
			for d in cw._decoy:
				if (d["root"] as Node3D).visible and (d["root"] as Node3D).global_position.distance_to(car.global_position) < 16.0 and String((d["info"] as Dictionary)["id"]) == String(car.info["id"]):
					n2 += 1
			_msg("傀儡周围 %d 辆假车、它的名牌藏起来 %s；自己周围 %d 辆同车模的假车" % [n1, hid, n2])
			if not (n1 == 4 and hid and n2 == 4):
				return "分身不对"
		"inferno":
			await Chaos._place(m, c, top - 5.0)
			Chaos._apply(c, id, [0])
			var r3: Dictionary = await Chaos._run(m, 2.0, 1.0, 0.0, 0.0, false, true)
			var imm2 := not car.item_hit("pulse", 1.0) and car.last_guard == Car.GUARD_IMMUNE
			var fires := 0
			for i in ChaosWorld.FIRE_N:
				if Net.now() - cw._fire_t[i] < float(_p(id)["fire_ttl"]):
					fires += 1
			var bf := cw._body_fire.visible
			# 别人着火：假傀儡停在前面 14 米，火团一直留在它车尾；本机开进去
			await Chaos._place(m, c, 30.0, 20.0, 0.0)
			var fp := tr.point(Chaos._s0 + 34.0, 0.0)
			tr.query(fp, -1)
			Chaos._fake.global_transform = Transform3D(Basis(Vector3.UP, -atan2(tr.q_dir.y, tr.q_dir.x)), Vector3(fp.x, Chaos._gy(car, fp), fp.z))
			Chaos._apply(c, id, [1])
			var fh0 := _stat(c, "fire_hit")
			for i in 3 * 120:
				Chaos._inputs(car, 0.3, 0.0, Chaos._steer_to_track(m), false)
				await m.get_tree().physics_frame
				if _stat(c, "fire_hit") > fh0:
					break
			Chaos._fake_near(m)
			_msg("从 %.0f 全油门 2 秒到 %.0f km/h（原极速 %.0f，×%.1f），免疫中招 %s，身后火团 %d 团、身上的火 %s；开进别人的火里中招 %d 次" % [
				top - 5.0, float(r3["vend"]), top, float(_p(id)["top"]), imm2, fires, bf, _stat(c, "fire_hit") - fh0])
			if not (float(r3["vend"]) > top + 15.0 and imm2 and fires >= 5 and bf and _stat(c, "fire_hit") > fh0):
				return "地狱火不对"
		"sidecam", "rearview", "telephoto", "seasick":
			await Chaos._place(m, c, 60.0)
			Chaos._apply(c, id, [0])
			var r4: Dictionary = await Chaos._run(m, 1.3, 0.3, 0.0, 0.0, false, true)
			var cm: Camera3D = m.cam
			var cp := cm.global_position
			var vo := car.visual_xf().origin
			var rel := cp - vo
			var hfov := Chaos._hdeg(cm, cm.fov)
			var ok := false
			match id:
				"sidecam":
					tr.query(vo, -1)
					var right := Vector3(-tr.q_dir.y, 0.0, tr.q_dir.x)
					var hd2 := Vector2(rel.x, rel.z).length()
					var side := Vector3(rel.x, 0.0, rel.z).normalized().dot(right)
					ok = absf(hd2 - float(_p(id)["dist"])) < 3.0 and side > 0.85 and absf(hfov - float(_p(id)["fov"])) < 2.0
					_msg("镜头在车右侧 %.1f m（要 %.0f），朝右 %.2f，水平视野 %.1f°（要 %.0f°）" % [hd2, float(_p(id)["dist"]), side, hfov, float(_p(id)["fov"])])
				"rearview":
					var fw := car.visual_xf().basis.x
					fw = Vector3(fw.x, 0.0, fw.z).normalized()
					var along := Vector3(rel.x, 0.0, rel.z).dot(fw)
					var look := -cm.global_transform.basis.z
					ok = absf(along - float(_p(id)["ahead"])) < 2.0 and absf(rel.y - float(_p(id)["height"])) < 1.2 and look.dot(fw) < -0.7
					_msg("镜头在车头前方 %.1f m、高 %.1f m，朝后看（视线 · 车头 = %.2f）" % [along, rel.y, look.dot(fw)])
				"telephoto":
					var dd := (cp - (vo + Vector3(0, 0.9, 0))).length()
					ok = absf(hfov - float(_p(id)["fov"])) < 2.0 and absf(dd - float(_p(id)["dist"])) < 3.0 and c._o_vig > 0.5
					_msg("水平视野 %.1f°（要 %.0f°），镜头离车 %.1f m（要 %.0f），暗角 %.2f" % [hfov, float(_p(id)["fov"]), dd, float(_p(id)["dist"]), c._o_vig])
				"seasick":
					ok = float(r4["roll"]) > 0.35 and c._o_tint > 0.1 and c._over.visible
					_msg("画面横滚最大 %.0f°（±%.0f°），绿色 %.2f" % [rad_to_deg(asin(clampf(float(r4["roll"]), 0.0, 1.0))), float(_p(id)["roll_deg"]), c._o_tint])
			if not ok:
				return "镜头 / 画面不对"
		"ink":
			await Chaos._place(m, c, 60.0)
			Chaos._apply(c, id, [0])
			await Chaos._frames(m, 3)
			var fxi := c._ifx()
			var nb := 0
			if fxi != null:
				for i in 10:
					var v4: Variant = fxi._omat.get_shader_parameter(StringName("ink%d" % i))
					if v4 is Vector4 and (v4 as Vector4).z > 0.0:
						nb += 1
			var act := fxi != null and fxi.ink_active()
			_msg("墨汁糊屏 %s，%d 个墨块（%d–%d 个，和道具墨汁弹同一个画面）" % [act, nb, int(_p(id)["blobs_min"]), int(_p(id)["blobs_max"])])
			if not (act and nb >= int(_p(id)["blobs_min"]) and nb <= int(_p(id)["blobs_max"])):
				return "墨汁不对"
		"glitch":
			await Chaos._place(m, c, 60.0)
			var g0 := int(c.stat.get("glitch", 0))
			Chaos._apply(c, id, [0])
			await Chaos._run(m, 3.8, 0.3, 0.0, 0.0, false, true)
			var gn := int(c.stat.get("glitch", 0)) - g0
			_msg("3.8 秒里干扰 %d 次（每 %.1f–%.1f 秒一次），屏幕着色器开着 %s" % [gn, float(_p(id)["every_min"]), float(_p(id)["every_max"]), c._glitch.visible])
			if not (gn >= 2 and c._glitch.visible):
				return "没有干扰"
		"blizzard":
			await Chaos._place(m, c, 60.0)
			Chaos._apply(c, id, [0])
			var gu0 := _stat(c, "gust")
			await Chaos._run(m, 3.4, 0.3, 0.0, 0.0, false, true)
			var iv: Variant = (w.mats["Road"] as ShaderMaterial).get_shader_parameter("ice")
			var ice_k := float(iv) if iv != null else 0.0
			var fogd := w.env.fog_density
			_msg("雾密度 %.4f（%.0f 米处 90%% 是雾）、雾色 %s，路面泛白 %.2f，屏幕结霜 %.2f，雪花 %s，3.4 秒阵风 %d 次" % [fogd, float(_p(id)["fog_m"]), str(w.cx_fog_col), ice_k, c._o_frost, cw._snow.visible, _stat(c, "gust") - gu0])
			if not (absf(fogd - log(10.0) / float(_p(id)["fog_m"])) < 0.004 and w.cx_fog_col.r > 0.9 and ice_k > 0.4 and c._o_frost > 0.9 and cw._snow.visible and _stat(c, "gust") > gu0):
				return "暴风雪不对"
		"paper":
			await Chaos._place(m, c, 40.0)
			Chaos._fake_near(m)
			Chaos._apply(c, id, [0, 1])
			await Chaos._frames(m, 3)
			# 连续物理步之间可能没有绘制。等车的 _process 至少更新一次外观。
			await m.get_tree().process_frame
			await m.get_tree().process_frame
			var zs := car.vis.global_transform.basis.z.length()
			var xs := car.vis.global_transform.basis.x.length()
			var fz := Chaos._fake.vis.scale.z
			_msg("自己的车外观横向 ×%.2f、纵向 ×%.2f，傀儡横向 ×%.2f（要 ×%.2f），碰撞盒不变 %s" % [zs, xs, fz, float(_p(id)["width"]), Chaos._car_box_ok(car)])
			if not (absf(zs - float(_p(id)["width"])) < 0.01 and absf(xs - 1.0) < 0.01 and absf(fz - float(_p(id)["width"])) < 0.01 and Chaos._car_box_ok(car)):
				return "没压扁"
	return ""

# ------------------------------------------------------------------ 烫手山芋的内部效果（规格13 §2.2 #63）
static func bomb_internal(m, c: Chaos) -> String:
	var car: Car = m.car
	await Chaos._place(m, c, 40.0, 40.0)
	Chaos._fake_near(m)
	Chaos._apply(c, "bomb", [0])
	await Chaos._frames(m, 2)
	var h0: int = c._cw.bomb_holder()
	var end0 := c.cur_end
	var banner0 := c.banner
	c.apply_now({"id": "bomb_pass", "to": [1], "from": 0, "dur": 12.0})
	await Chaos._frames(m, 2)
	var h1: int = c._cw.bomb_holder()
	var lab1 := String(c.hud_state()["label"])
	c.apply_now({"id": "bomb_pass", "to": [0], "from": 1, "dur": 11.0})
	await Chaos._frames(m, 2)
	var h2: int = c._cw.bomb_holder()
	var same := c.cur_id == "bomb" and c.cur_end == end0 and c.banner == banner0
	car.use_shield()
	var vy := 0.0
	c.apply_now({"id": "bomb_boom", "to": [0]})
	for i in 60:
		Chaos._inputs(car, 0.0, 0.0, 0.0, false)
		await m.get_tree().physics_frame
		vy = maxf(vy, car.linear_velocity.y)
	var shield_kept := car.shield_t > 0.0
	var gone: bool = c._cw.bomb_holder() == -1 and not c._cw._bomb_n.visible
	await Chaos._land(m, 3.0)
	# 拆除：持有者冲线 / 掉线又没人可传，房主发 to 为空的 bomb_pass → 收起炸弹、效果结束、不爆
	await Chaos._place(m, c, 40.0, 40.0)
	Chaos._apply(c, "bomb", [0])
	await Chaos._frames(m, 2)
	c.apply_now({"id": "bomb_pass", "to": [], "from": 0, "dur": 0})
	await Chaos._frames(m, 3)
	var defused: bool = c._cw.bomb_holder() == -1 and c.cur_id == "" and not c._cw._bomb_n.visible
	_msg("持有者 %d → bomb_pass 给槽 1 → %d（倒计时 %s）→ 传回 → %d，当前效果的倒计时 / 横幅不变 %s；bomb_boom：带着护盾照样被炸飞（向上 %.1f m/s），护盾还在 %s，炸弹收起 %s；to 为空 = 拆除 %s" % [
		h0, h1, lab1, h2, same, vy, shield_kept, gone, defused])
	if not (h0 == 0 and h1 == 1 and h2 == 0 and same and vy > 10.0 and shield_kept and gone and defused):
		return "内部效果不对"
	return ""
