class_name NetItems214
extends RefCounted
# v2.14 道具的房主账本和核对（规格14 §8.1、§8.3；net.gd 的 _item_check / _host_item / _item_targets / 随机效果在几处转过来，Net.n214）：
# - 顺手牵羊 / 恶作剧：房主当场改账本（ahead_item / ahead_all，只算拿着 hold_s 秒以前发的道具的人，恶作剧不算拿着 dud 的），
#   偷来的发给使用者（give，box −2），清掉受害者的“上次发的 give”（不再 regive 旧道具），记宽限：受害者 grace 秒内发来的原道具的 use / 事件照收
#  （他是在收到偷 / 换之前就用掉了），不算可疑，也不动账本里他现在拿着的（偷完以后可能又捡了新的）；恶作剧留下的哑炮这时清掉（他手里其实是空的）。
# - 反弹镜：记每个人合法的 use reflector（dur + 1 秒内、一次 use 只反弹一次）和 ref_window 秒内转发过的打人事件；reflect 核对通过后
#   以反弹的人的名义代发一个新事件（同 id、原来的 kind，to = 原使用者，refl: 1），发给所有客户端、房主本机也按它处理。
# - 粘弹的引爆 det：只认那颗粘弹的使用者、转发后 fuse + det_late 秒内、to 不为空、没引爆过的，转发给除发送者以外的所有人。
# - 新字段：glove / fan 的 side 只能是 ±1，boomerang 的 v 有限且 0 ≤ v < 200，cows 的 seed 是整数。
# - 活体道具箱（随机效果 98，规格14 §8.7）：每 check_s 秒用最新车辆记录查谁摸到了第一名，按他的名次抽一个道具（give，box −3）、发内部效果 box_tag。
# - 后悔药 / 滑索的 use（§8.3）：后悔药的 q 要是他 0.4–5.5 秒前到过的地方（房主给每个人留最近 6 秒的车辆记录位置），
#   滑索 |q − p| ≤ max_m + 5、q 离他下一个门中心（按他最新记录的进度算）水平 ≥ stop_m − 5。

const RACE_USE := ["undo", "bullet", "zipline"]   # 另要在比赛中、没冲线（同 warp）
const POS_KEEP := 6.0
const PRANK_RACE_S := 4.0       # 恶作剧的竞态：对他发过恶作剧之后这么久内，dud / 真道具对不上照收

var net: Net
var grace := {}                # 槽 -> [[道具, 到期时刻, "steal" / "prank"], ...]
var refl := {}                 # 槽 -> [合法 use reflector 的时刻, 已反弹过]
var fwd: Array = []            # 转发过的打人事件 [{t, slot, id, kind, to, refl: {槽: true}, det}]（反弹镜、粘弹引爆的核对用）
var graced := ""               # _item_check 刚按宽限放过的 "槽/道具/种类"（_host_item 清账本时用，处理完清掉）
var box := {}                  # 活体道具箱 {target, act, end, next, cancel}；空 = 没有
var box_cd := {}               # 槽 -> 上次摸到的时刻
var events: Array = []         # 测试看：[种类, 槽, 详情]
var pos_log := {}              # 槽 -> [[时刻, 位置（UE）], ...]：最近 6 秒的车辆记录（后悔药的 q 核对用）
var prank_at := {}             # 槽 -> 房主最近一次对他发恶作剧的时刻（恶作剧的竞态，prank_race_ok）

func _init(n: Net) -> void:
	net = n

func reset() -> void:
	grace.clear()
	refl.clear()
	fwd.clear()
	graced = ""
	box = {}
	box_cd.clear()
	events.clear()
	pos_log.clear()
	prank_at.clear()

# ------------------------------------------------------------------ 核对（_item_check 调）
# 新字段：返回 "" = 没问题
func check_fields(kind: String, j: Dictionary) -> String:
	match kind:
		"glove", "fan":
			var sv: Variant = j.get("side")
			if not ((sv is int or sv is float) and (float(sv) == 1.0 or float(sv) == -1.0)):
				return "出拳 / 吹风的那一边不对"
		"boomerang":
			var vv: Variant = j.get("v")
			if not ((vv is int or vv is float) and is_finite(float(vv)) and float(vv) >= 0.0 and float(vv) < 200.0):
				return "速度不对"
		"cows":
			var dv: Variant = j.get("seed")
			if not (dv is int or (dv is float and is_finite(float(dv)) and float(dv) == floorf(float(dv)))):
				return "种子不对"
	return ""

# 房主每收到一条车辆记录（含自查自己的，_check_car）记一下位置（UE 坐标），留最近 6 秒
func log_pos(s: int, pos: Vector3, t: float) -> void:
	var arr: Array = pos_log.get(s, [])
	arr.append([t, pos])
	while not arr.is_empty() and t - float((arr[0] as Array)[0]) > POS_KEEP:
		arr.pop_front()
	pos_log[s] = arr

# 房主读得到的门表（main.world.track.cp）；读不到返回 null
func _cp() -> Checkpoints:
	var m := net.get_parent()
	if m == null:
		return null
	var w: Variant = m.get("world")
	if w is World and (w as World).track != null:
		return (w as World).track.cp
	return null

# use 的新字段（规格14 §8.3）：返回 "" = 没问题；不合格丢掉、+4、不开放宽
func check_use(s: int, it: String, j: Dictionary, rec: Dictionary) -> String:
	match it:
		"undo":
			var p := Net._vec(j.get("p"))
			var q := Net._vec(j.get("q"))
			if not (p.is_finite() and q.is_finite()):
				return "后悔药的位置不对"
			if rec.is_empty():
				return "还没有车辆记录"
			var rp: Vector3 = rec["pos"]
			var rv: Vector3 = rec.get("vel", Vector3.ZERO)
			if Vector2(p.x - rp.x, p.y - rp.y).length() >= 15.0 + 0.15 * Vector2(rv.x, rv.y).length():
				return "后悔药：离车太远"           # 容差 15 m + 0.15 × 车速（最新记录可能晚一点，三端一致）
			var tol := float((ItemTable.find("undo").get("p", {}) as Dictionary).get("host_tol", 25.0))
			var now := Net.now()
			for e in pos_log.get(s, []):
				var ea: Array = e
				var age := now - float(ea[0])
				if age >= 0.4 and age <= 5.5 and (ea[1] as Vector3).distance_to(q) < tol:
					return ""
			return "后悔药：他没到过那里"
		"zipline":
			var p2 := Net._vec(j.get("p"))
			var q2 := Net._vec(j.get("q"))
			if not (p2.is_finite() and q2.is_finite()):
				return "滑索的位置不对"
			var zp: Dictionary = ItemTable.find("zipline").get("p", {})
			if p2.distance_to(q2) > float(zp.get("max_m", 220.0)) + 5.0:
				return "滑索太长"
			var cp := _cp()
			if cp != null and cp.k >= 2 and cp.route_m > 0.0 and not rec.is_empty():
				# 他的下一个门按最新记录的进度算；还没出发（进度 < 0）时下一个门是门 0，照样查
				var dist := float(rec.get("dist", 0.0))
				var nx := 0 if dist < 0.0 else (cp.seg_of(fposmod(dist, cp.route_m)) + 1) % cp.k
				var g := Net.to_ue(cp.gp[nx])
				if Vector2(q2.x - g.x, q2.y - g.y).length() < float(zp.get("stop_m", 25.0)) - 5.0:
					return "滑索的终点离门太近"
	return ""

# 恶作剧的竞态（三端一起修）：房主最近 4 秒内对 s 发过恶作剧，而账本是真道具、他用的是 dud（他那边已经换成哑炮，账本又发了新的），
# 或者账本是 dud、他用的是真道具（他在收到恶作剧之前就用了）→ 照收，账本记成用掉了（held_clear），不记分
func prank_race_ok(s: int, it: String, have: String) -> bool:
	if Net.now() - float(prank_at.get(s, -1e9)) > PRANK_RACE_S:
		return false
	if (it == "dud" and have != "" and have != "dud") or (have == "dud" and it != "dud"):
		graced = "%d/%s/race" % [s, it]
		events.append(["prank_race", s, it])
		net.log_line("恶作剧的竞态照收 slot=%d 用了 %s（账本 %s）" % [s, it, have])
		return true
	return false

# 宽限：槽 s 账本里拿的不是 it，但 it 是 grace 秒内刚被偷走 / 换成哑炮的那件 → 照收（只放过一次）
func grace_ok(s: int, it: String) -> bool:
	var arr: Array = grace.get(s, [])
	var t := Net.now()
	for i in range(arr.size() - 1, -1, -1):
		var g: Array = arr[i]
		if t > float(g[1]):
			arr.remove_at(i)
		elif String(g[0]) == it:
			arr.remove_at(i)
			graced = "%d/%s/%s" % [s, it, String(g[2])]
			events.append(["grace", s, it])
			net.log_line("宽限照收 slot=%d %s（%s 之前就用掉了）" % [s, it, "被偷" if String(g[2]) == "steal" else "被换成哑炮"])
			return true
	return false

func _grace_add(s: int, it: String, until: float, why: String) -> void:
	var arr: Array = grace.get(s, [])
	arr.append([it, until, why])
	grace[s] = arr

# _host_item 清账本（用掉了 / 放出去了）时调：刚按宽限放过的就不清账本里他现在拿着的（恶作剧留下的哑炮除外：他手里其实是空的）
func held_clear(s: int, it: String) -> void:
	var key := "%d/%s/" % [s, it]
	if graced.begins_with(key):
		var why := graced.substr(key.length())
		graced = ""
		if why == "race" or (why == "prank" and String(net.held_by.get(s, "")) == "dud"):
			net.held_by[s] = ""             # 竞态照收的：账本记成用掉了
		return
	net.held_by[s] = ""

# 这件道具是 hold_s 秒以前发给他的（没有发放记录的按“早就有了”算）
func held_old(s: int, hold: float) -> bool:
	var lg: Array = net.last_give.get(s, [])
	return lg.is_empty() or Net.now() - float(lg[1]) >= hold

# reflect / det（规格14 §8.3）：返回 "" = 通过，否则原因
func check_special(s: int, j: Dictionary) -> String:
	var kind := String(j.get("kind", ""))
	var t := Net.now()
	if kind == "det":
		var rv: Variant = j.get("ref")
		if not (rv is int or rv is float):
			return "引爆的粘弹不对"
		var e := _fwd_find(s, int(rv), "sticky")
		if e.is_empty():
			return "没有这颗粘弹"
		if (e["to"] as Array).is_empty():
			return "粘弹没打中人"
		if bool(e["det"]):
			return "已经引爆过"
		if t - float(e["t"]) > Items.pf("sticky", "fuse", 6.0) + Items.pf("sticky", "det_late", 1.5):
			return "引爆太晚"
		return ""
	var r: Array = refl.get(s, [])
	if r.is_empty() or bool(r[1]) or t - float(r[0]) > Items.pf("reflector", "dur", 10.0) + 1.0:
		return "没有能用的反弹镜"
	var it := String(j.get("item", ""))
	if not Items214.REFLECTABLE.has(it):
		return "这个道具不能反弹"
	var fv: Variant = j.get("from")
	var rv2: Variant = j.get("ref")
	if not ((fv is int or fv is float) and (rv2 is int or rv2 is float)):
		return "反弹的事件不对"
	var e2 := _fwd_find(int(fv), int(rv2), it)
	if e2.is_empty() or t - float(e2["t"]) > Items.pf("reflector", "ref_window", 4.0):
		return "没有这个事件"
	if not (e2["to"] as Array).has(s):
		return "不是打他的"
	if (e2["refl"] as Dictionary).has(s):
		return "已经反弹过"
	if not Net._vec(j.get("p")).is_finite():
		return "位置不对"
	return ""

func _fwd_find(slot: int, id: int, kind: String) -> Dictionary:
	for e in fwd:
		if int(e["slot"]) == slot and int(e["id"]) == id and String(e["kind"]) == kind:
			return e
	return {}

# ------------------------------------------------------------------ 处理（_host_item 调）
# 房主转发的打人事件记下来（反弹镜、粘弹引爆的核对用）；能反弹的才记，留够粘弹的引爆窗口
func log_fwd(j2: Dictionary, t: float) -> void:
	var kind := String(j2.get("kind", ""))
	if not Items214.REFLECTABLE.has(kind):
		return
	var keep := maxf(Items.pf("reflector", "ref_window", 4.0), Items.pf("sticky", "fuse", 6.0) + Items.pf("sticky", "det_late", 1.5)) + 1.0
	for i in range(fwd.size() - 1, -1, -1):
		if t - float(fwd[i]["t"]) > keep:
			fwd.remove_at(i)
	fwd.append({"t": t, "slot": int(j2.get("slot", -1)), "id": int(j2.get("id", 0)), "kind": kind, "to": Items._slots(j2.get("to")), "refl": {}, "det": false})

# 合法的 use：反弹镜记下时刻（一次 use 只反弹一次）
func on_use(s: int, it: String, t: float) -> void:
	if it == "reflector":
		refl[s] = [t, false]

# 顺手牵羊 / 恶作剧：to 是按名次算的候选（steal：ahead_item 已经挑好；prank：ahead_all）。改账本、记宽限、清 regive；
# steal 把那件道具发给使用者（give，box −2），j2 里填 item。返回最终的 to
func host_take(s: int, kind: String, to: Array, j2: Dictionary, t: float) -> Array:
	var hold := Items.pf(kind, "hold_s", 1.5)
	var gr := Items.pf(kind, "grace", 3.0)
	var out: Array = []
	for v in to:
		var vs := int(v)
		var have := String(net.held_by.get(vs, ""))
		if have == "" or not held_old(vs, hold) or (kind == "prank" and have == "dud"):
			continue
		out.append(vs)
	if kind == "steal":
		if out.is_empty():
			events.append(["steal_miss", s, ""])
			return out
		var vs := int(out[0])
		var item := String(net.held_by[vs])
		net.held_by[vs] = ""
		net.last_give.erase(vs)
		_grace_add(vs, item, t + gr, "steal")
		j2["item"] = item
		events.append(["steal", s, "%d:%s" % [vs, item]])
		net.log_line("steal slot=%d 从 slot=%d 偷走 %s" % [s, vs, item])
		give(s, item, -2, t)
		return [vs]
	for v2 in out:
		var vs2 := int(v2)
		var item2 := String(net.held_by[vs2])
		net.held_by[vs2] = "dud"
		net.last_give.erase(vs2)
		_grace_add(vs2, item2, t + gr, "prank")
		prank_at[vs2] = t
		events.append(["prank", s, "%d:%s" % [vs2, item2]])
		net.log_line("prank slot=%d 把 slot=%d 的 %s 换成哑炮" % [s, vs2, item2])
	return out

# 房主发一个道具（同捡箱子 / 道具雨的发法：记账本、记“上次发的 give”；房主自己的直接放进 item_in）
func give(s: int, item: String, box_i: int, t: float) -> void:
	net.held_by[s] = item
	net._item_seq += 1
	var g := {"race": net.race_id, "slot": 0, "id": net._item_seq, "kind": "give", "to": s, "box": box_i, "item": item}
	net._item_first(g)
	net.last_give[s] = [g, t]
	net.log_line("give slot=%d box=%d %s" % [s, box_i, item])
	if s == 0:
		net.item_in.append(g)
	else:
		net._queue_item(JSON.stringify(g).to_utf8_buffer(), s, -1)

# det：记“已引爆”，转发给除发送者以外的所有人（房主自己是受害者时本机也处理）
func host_det(s: int, j: Dictionary, raw: PackedByteArray) -> bool:
	var e := _fwd_find(s, int(j.get("ref", -1)), "sticky")
	if not e.is_empty():
		e["det"] = true
	events.append(["det", s, str(int(j.get("ref", -1)))])
	net.log_line("det slot=%d ref=%d" % [s, int(j.get("ref", -1))])
	if s != 0:
		net.item_in.append(j)
	net._queue_item(raw, -1, s)
	return true

# reflect：以反弹的人的名义代发新事件 {race, slot: 反弹的人, id: reflect 的 id, kind: 原 kind, p: 反弹的人最新记录位置,
# d: 指向原使用者, to: [原使用者]（他已冲线 / 掉线：[]，飞回去落空）, refl: 1}，发给所有客户端（含原使用者），房主本机也按它处理
func host_reflect(s: int, j: Dictionary, t: float) -> bool:
	var it := String(j.get("item", ""))
	var from := int(j.get("from", -1))
	var e := _fwd_find(from, int(j.get("ref", -1)), it)
	if not e.is_empty():
		(e["refl"] as Dictionary)[s] = true
	var r: Array = refl.get(s, [])
	if not r.is_empty():
		r[1] = true
	var rec := net._car_of(s)
	var p_ue: Vector3 = rec["pos"] if not rec.is_empty() else Net._vec(j.get("p"))
	var to: Array = []
	if net._in_race(from):
		to.append(from)
	var d := Vector3(1, 0, 0)
	var fr := net._car_of(from)
	if not fr.is_empty():
		var dv: Vector3 = (fr["pos"] as Vector3) - p_ue
		dv.z = 0.0
		if dv.length() > 0.1:
			d = dv.normalized()
	var j2 := {"race": net.race_id, "slot": s, "id": int(j.get("id", 0)), "kind": it, "p": Items._arr(p_ue), "d": Items._arr(d), "to": to, "refl": 1}
	net._item_first(j2)
	net._item_relax_user(s, it, t)
	net._item_relax_victims(it, to, t)
	log_fwd(j2, t)
	events.append(["reflect", s, "%s from=%d to=%s" % [it, from, str(to)]])
	net.log_line("reflect slot=%d %s from=%d → to=%s" % [s, it, from, str(to)])
	net.item_in.append(j2)
	net._queue_item(JSON.stringify(j2).to_utf8_buffer(), -1, -1)
	return true

# ------------------------------------------------------------------ 活体道具箱（随机效果 98，房主）
func box_start(target: int, act: float, dur: float) -> void:
	box = {"target": target, "act": act, "end": act + dur, "next": act}

# 每 check_s 秒用最新车辆记录查：别的在赛、没冲线、不是幽灵（第 1 字节 bit0、第 59 字节 bit5）的人离目标水平 < tag_r、高差 < dy，
# 账本里手是空的，离他上次摸到 ≥ cd_s 秒 → 摸到：按他的名次照常抽一个道具发 give（box −3）、记进账本，再发内部效果 box_tag（to = [目标]，from = 摸到的人）。
# 目标冲线 / 掉线：效果结束（不再查）；下一个效果生效时也结束
func box_tick(t: float) -> void:
	if box.is_empty():
		return
	if box.has("cancel") and t >= float(box["cancel"]):
		box = {}
		return
	if t < float(box["act"]):
		return
	var tg := int(box["target"])
	if t >= float(box["end"]) or not net._in_race(tg):
		box = {}
		return
	if t < float(box["next"]):
		return
	var bp: Dictionary = ChaosTable.find("box_leader").get("p", {})
	box["next"] = t + float(bp.get("check_s", 0.1))
	if not net.items_on() or net.phase() != "race":
		return
	var hr := net._car_of(tg)
	if hr.is_empty():
		return
	var hp: Vector3 = hr["pos"]
	var n: int = net.room["players"].size()
	for p in net.room.get("players", []):
		var s := int(p["slot"])
		if s == tg or not net._in_race(s) or String(net.held_by.get(s, "")) != "":
			continue
		if t - float(box_cd.get(s, -1e9)) < float(bp.get("cd_s", 3.0)):
			continue
		var r := net._car_of(s)
		if r.is_empty() or (int(r["flags"]) & Net.F_GHOST) != 0 or (int(r.get("fx", 0)) & 32) != 0:
			continue
		var rp: Vector3 = r["pos"]
		if Vector2(rp.x - hp.x, rp.y - hp.y).length() >= float(bp.get("tag_r", 6.0)) or absf(rp.z - hp.z) >= float(bp.get("dy", 3.0)):
			continue
		box_cd[s] = t
		var rk := clampi(int(p.get("rank", 1)), 1, maxi(1, n))
		var item := String(net.roll_fn.call(rk, n, s)) if net.roll_fn.is_valid() else Items.roll_item(rk, n, randf())
		events.append(["box_tag", s, item])
		net.log_line("box_leader：slot=%d 摸到了 slot=%d，发 %s" % [s, tg, item])
		give(s, item, -3, t)
		net._send_internal("box_tag", [tg], {"from": s}, t)
