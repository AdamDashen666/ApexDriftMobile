class_name Items214
extends Node3D
# v2.14 的道具 26–45（规格14 §8.1–§8.3；数值的唯一来源是 tools/net/items.json → 生成的 ItemTable）。Items 的子节点 x，Items 在几处转过来：
#   use()（新道具 + 粘弹的“引爆”）、on_event()（新的 kind、det）、on_use()（别人的新自用道具）、tick()（每个物理帧，判定）、
#   give 的宽限（give_filter：顺手牵羊 / 恶作剧）、打人的道具生效前的反弹镜（mirror_ready / reflect）。
#   放在地上的新道具（哨戒炮 / 大风扇 / 弹力蘑菇 / 牛群）和老的一起放在 Items.hazards 里（每人合计最多 3 个、清障波一起清），判定在这里。
# 各端只判自己的车，别人的车只画（ItemFx214，子节点 fx）。中招一律走 Car.strike（bit2）；挡不挡：免疫（无敌星 / 幽灵道具 / 地狱火 / 侧闪的无敌）
#   → 反弹镜（只管指定目标的）→ 护盾（Car.hit_guard）。
# B 段（后悔药、子弹头、滑索、全地形，要 v2.14 的比赛逻辑：门的状态、进度换算、水面）在 items214b.gd（Items214B，子节点 b）。

const OWN := ["laser", "boomerang", "glove", "sticky", "harpoon", "sentry", "reflector", "undo", "cleanse", "airbag", "bullet", "zipline",
	"allterrain", "dash", "fan", "bumper", "cows", "remote", "steal", "prank", "dud", "det"]
# 反弹镜能弹回的（规格14 §8.2 32：to 里有自己的指定目标道具）
const REFLECTABLE := ["missile", "ice_shot", "rewind", "anvil", "thunder", "ink_bomb", "sticky", "harpoon", "remote"]
const DROPS := ["sentry", "fan", "bumper", "cows"]
const ROAD_HW := 8.95              # 路面半宽（规格14 §1.1，只给摆放用：牛群来回走的范围）
const BULLET_N := 24

var it: Items
var fx: ItemFx214
var b: Items214B                   # B 段：后悔药、子弹头、滑索、全地形
var P := {}                        # 道具 id -> 表里的 p（ItemTable，开局前就固定）
# ---- 飞着的 / 正在起作用的（每个都带画面节点 node，池子在 fx 里）
var beams: Array = []              # 激光 {owner, id, t0, a, b, len, n, last, node}
var booms: Array = []              # 回旋镖 {owner, id, t0, pos, dir, vout, spd, phase, past, gy, hit0, hit1, node}
var gloves: Array = []             # 拳击手套 {owner, id, t0, side, done, node}
var bombs: Array = []              # 粘弹 {kind, owner, id, victim, t0, ta, state, ts, det, node}；state 0 飞着 1 粘上 2 没了
var hooks: Array = []              # 鱼叉 {同上, until}
var waves: Array = []              # 遥控器的信号 {同上, until}
var bullets: Array = []            # 哨戒炮的子弹 {pos, vel, left, real, owner, id, node}
# ---- 别人的自用道具（按房主转发的 use 画）
var refl_by := {}                  # 槽 -> 反弹镜到期时刻
var refl_seen := {}                # 槽 -> 最近一次收到他的 use reflector 的时刻（鱼叉的弹射要看）
var bag_by := {}                   # 槽 -> 安全气囊到期时刻
# ---- 自己的
var refl_until := 0.0              # 反弹镜
var refl_used := false
var det_ref := -1                  # 能引爆的粘弹 id（-1 = 没有）
var det_until := 0.0
var det_next := ""                 # 拿着“引爆”时房主又发来的道具：引爆 / 过期后放进手里
var yank_from := -1                # 被鱼叉拽：使用者槽、到什么时候
var yank_until := 0.0
var remote_from := -1              # 被遥控：使用者槽、到什么时候
var remote_until := 0.0
var remote_to := -1                # 自己在遥控谁（HUD）
var remote_to_until := 0.0
var stolen: Array = []             # 顺手牵羊的宽限 [道具, 到期时刻, 收到的时刻]：这期间收到这件的 give 丢掉
var prank_until := 0.0             # 恶作剧的宽限（被换时手里空着）：这期间收到的 give 换成哑炮
var prank_t := -1e9
var pick_t := -1e9                 # 最近一次发 pick 的时刻（宽限只管在它之前发的 pick 的 give，见 give_filter）
var stats := {}                    # 测试看

func _ready() -> void:
	for id in OWN:
		if ItemTable.find(String(id)).has("id"):
			P[String(id)] = Items.prm(String(id))
	fx = ItemFx214.new()
	fx.name = "ItemFx214"
	fx.x = self
	add_child(fx)
	b = Items214B.new()
	b.name = "Items214B"
	b.x = self
	b.it = it
	add_child(b)

# ------------------------------------------------------------------ 小工具
func _pf(id: String, k: String, d := 0.0) -> float:
	return float((P.get(id, {}) as Dictionary).get(k, d))

func _online() -> bool:
	return it.net != null and it.net.active()

func _me() -> int:
	return it.my_slot()

func _st(k: String, add := 1) -> void:
	stats[k] = int(stats.get(k, 0)) + add

static func _flat(v: Vector3) -> Vector3:
	var f := Vector3(v.x, 0.0, v.z)
	return f.normalized() if f.length() > 0.01 else Vector3.RIGHT

static func _ue(v: Vector3) -> Array:
	return Items._arr(Net.to_ue(v))

func _pup(s: int) -> Puppet:
	var pups := it.puppets()
	return pups[s] as Puppet if pups.has(s) else null

# 某个槽的车现在的变换（判定用：自己按物理位置，别人按傀儡）；看不到时 origin 是 INF
func xf_of(s: int) -> Transform3D:
	if s == _me():
		return it.car.global_transform
	var pz := _pup(s)
	if pz != null and pz.visible:
		return pz.global_transform
	return Transform3D(Basis.IDENTITY, Vector3.INF)

func _speed_of(s: int) -> float:
	if s == _me():
		return it.car.speed
	var pz := _pup(s)
	return Vector2(pz.vel.x, pz.vel.z).length() if pz != null else 0.0

# 别人最近一条车辆记录（效果位、标志、横摆 rad/s 右正、多旧）：测试用 it.test_recs[槽] = {fx, flags, yaw, age}
func rec_info(s: int) -> Dictionary:
	if it.test_recs.has(s):
		var r: Dictionary = it.test_recs[s]
		return {"ok": true, "fx": int(r.get("fx", 0)), "flags": int(r.get("flags", 0)), "yaw": float(r.get("yaw", 0.0)), "age": float(r.get("age", 0.0))}
	if not _online() or not it.net.tracks.has(s):
		return {"ok": false}
	var smp := it.net.sample(s, Net.now())
	if smp.is_empty():
		return {"ok": false}
	var rec: Dictionary = smp["rec"]
	return {"ok": true, "fx": int(rec.get("fx", 0)), "flags": int(rec.get("flags", 0)), "yaw": float(rec.get("yaw", 0.0)), "age": float(smp["age"])}

# 这个人还在“能用 / 能被打”的状态：自己 = 不是联机幽灵；别人 = 傀儡看得到、记录不带联机幽灵位 / 冲线位
func _alive(s: int) -> bool:
	if s == _me():
		return not it._net_ghost
	var pz := _pup(s)
	if pz == null or not pz.visible:
		return false
	var ri := rec_info(s)
	return not bool(ri.get("ok", false)) or (int(ri["flags"]) & (Net.F_GHOST | Net.F_FINISHED)) == 0

# 免疫一切中招（自己不消失）：无敌星、幽灵道具、地狱火、侧闪的无敌（规格14 §8.1“谁挡得住”）。不碰护盾
func immune() -> bool:
	var c := it.car
	return c.star_t > 0.0 or c.ghost_t > 0.0 or c.cx_immune or c.iframe_t > 0.0

# 往下打射线找地面（打不到返回 p.y）
func _gy(p: Vector3, above: float, below: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, above, 0), p - Vector3(0, below, 0), 1)
	var h := get_world_3d().direct_space_state.intersect_ray(q)
	return (h["position"] as Vector3).y if not h.is_empty() else p.y

# a → b 的射线（地形 / 静态障碍，层 1）打到的第一点；没打到返回 INF
func _ray(a: Vector3, b: Vector3) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(a, b, 1)
	var h := get_world_3d().direct_space_state.intersect_ray(q)
	return h["position"] as Vector3 if not h.is_empty() else Vector3.INF

# 点 c 到线段 a–b 的距离
static func seg_dist(c: Vector3, a: Vector3, b: Vector3) -> float:
	var ab := b - a
	var l2 := ab.length_squared()
	var u := clampf((c - a).dot(ab) / l2, 0.0, 1.0) if l2 > 1e-6 else 0.0
	return c.distance_to(a + ab * u)

func _strike_hit(kind: String, owner: int, sm: float, vy: float, yaw: float, nt: float, side := Vector3.ZERO, ys := 0.0) -> bool:
	var g := it.car.hit_guard(false)
	if g != Car.GUARD_HIT:
		it._guarded(kind, g)
		return false
	it.car.strike(sm, vy, yaw, nt, side, ys)
	it._took(kind, owner)
	return true

# ------------------------------------------------------------------ 一局开始 / 结束
func start() -> void:
	stop()
	fx.warmup()

func stop() -> void:
	for arr in [beams, booms, gloves, bombs, hooks, waves, bullets]:
		for e in arr:
			fx.release((e as Dictionary).get("node"))
		(arr as Array).clear()
	refl_by.clear()
	refl_seen.clear()
	bag_by.clear()
	stolen.clear()
	refl_until = 0.0
	refl_used = false
	det_ref = -1
	det_until = 0.0
	det_next = ""
	yank_from = -1
	yank_until = 0.0
	remote_from = -1
	remote_until = 0.0
	remote_to = -1
	remote_to_until = 0.0
	prank_until = 0.0
	prank_t = -1e9
	pick_t = -1e9
	Items.NAMES["det"] = "引爆"
	if fx != null:
		fx.clear()
	if b != null:
		b.stop()
	if it != null and it.car != null:
		it.car.it_steer_lock = false
		it.car.it_yaw_deg = 0.0
		it.car.it_acc_v = Vector3.ZERO

# 测试：都清干净了（"" = 是）
func idle() -> String:
	var bad: Array = []
	for nm in ["beams", "booms", "gloves", "bombs", "hooks", "waves", "bullets"]:
		if not (get(nm) as Array).is_empty():
			bad.append(nm)
	if remote_from >= 0 or yank_from >= 0 or det_ref >= 0 or refl_until > 0.0:
		bad.append("自己身上的效果")
	var c := it.car
	if c.it_steer_lock or c.it_acc_v != Vector3.ZERO or c.bag_t > 0.0 or c.iframe_t > 0.0:
		bad.append("车上的 v2.14 道具状态")
	var fe := fx.idle()
	if fe != "":
		bad.append(fe)
	var be := b.idle()
	if be != "":
		bad.append(be)
	return ", ".join(bad)

# ------------------------------------------------------------------ 使用（Items.use 转过来；k = 手里的，或 "det"）
func use(k: String) -> bool:
	if k == "det":
		return _detonate()
	if Items214B.KINDS.has(k):
		return b.use(k)                   # 后悔药 / 子弹头 / 滑索 / 全地形：条件不满足时道具留在手里
	var car := it.car
	var xf := car.global_transform
	var f := _flat(xf.basis.x)
	var r := Vector3(-f.z, 0.0, f.x)
	var pos := xf.origin
	var me := _me()
	var t := Net.now()
	it.held = ""
	it.stats["used"] = int(it.stats["used"]) + 1
	match k:
		"laser":
			var j := _send(k, {"p": _ue(pos), "d": _ue(f)})
			laser_add(me, int(j.get("id", 0)))
			it.message.emit("激光！打方向扫过去", 1)
		"boomerang":
			var v := maxf(0.0, Vector3(car.linear_velocity.x, 0.0, car.linear_velocity.z).dot(f))
			var j2 := _send(k, {"p": _ue(pos), "d": _ue(f), "v": snappedf(v, 0.01)})
			boom_add(me, int(j2.get("id", 0)), pos, f, v)
			it.message.emit("回旋镖！", 1)
		"glove":
			var side := _glove_side(f, r)
			var j3 := _send(k, {"p": _ue(pos), "d": _ue(r * side), "side": int(side)})
			glove_add(me, int(j3.get("id", 0)), side)
			it.message.emit("拳击手套！", 1)
		"cleanse":
			_send(k, {"p": _ue(pos)})
			cleanse_at(pos, me)
		"sticky", "harpoon", "remote", "steal", "prank":
			var fl := {"p": _ue(pos), "d": _ue(f)}
			if k == "prank":
				fl.erase("d")
			if _online():
				it.net.send_item(k, fl)
				if k == "steal":
					it.wait_t = maxf(it.wait_t, 1.5)          # 等房主发偷来的道具（give，box −2）：这期间不捡道具箱
			else:
				# 不联机（测试）：没人可打，只播落空
				it._local_id += 1
				var jl := {"kind": k, "slot": me, "id": it._local_id, "to": []}
				jl.merge(fl)
				on_event(jl)
			it.message.emit("%s！" % String(Items.NAMES.get(k, k)), 0)
		"sentry", "fan", "bumper", "cows":
			var gp := it._ground(pos - f * _pf(k, "back", 6.0), pos.y)
			var fields := {"p": _ue(gp), "d": _ue(f)}
			var extra := {}
			if k == "fan":
				var sd := _fan_side(car)
				fields["side"] = int(sd)
				extra["side"] = sd
			elif k == "cows":
				var sd3 := it.rng.randi() & 0x7FFFFFFF
				fields["seed"] = sd3
				extra["seed"] = sd3
			if _online():
				var j4 := it.net.send_item(k, fields)
				if not j4.is_empty():
					it._add_hazard(int(j4["slot"]), int(j4["id"]), k, gp, f, extra)
			else:
				it._local_id += 1
				it._add_hazard(0, it._local_id, k, gp, f, extra)
			it.message.emit("放下%s" % String(Items.NAMES.get(k, k)), 0)
		"reflector":
			refl_until = t + _pf(k, "dur", 10.0)
			refl_used = false
			it._send_use(k, {})
			it.message.emit("反弹镜 %d 秒" % int(_pf(k, "dur", 10.0)), 1)
		"airbag":
			car.bag_t = _pf(k, "dur", 10.0)
			car.bag_rest = _pf(k, "rest", 0.35)
			car.bag_fric = _pf(k, "fric", 0.3)
			it._send_use(k, {})
			it.message.emit("安全气囊 %d 秒" % int(_pf(k, "dur", 10.0)), 1)
		"dash":
			var sd2 := _dash_side(r)
			var dir := r * sd2
			car.chaos_kick(dir * _pf(k, "side_v", 13.0))
			car.chaos_forward(_pf(k, "fwd", 4.0), float(car.info.get("top", 360.0)) / 3.6 * _pf(k, "cap_top", 1.05))
			car.iframe_t = _pf(k, "iframe", 0.5)
			fx.afterimage(me, dir)
			it._send_use(k, {"d": _ue(dir)})
			it.message.emit("侧闪！", 1)
		"dud":
			fx.confetti(me)
			it._send_use(k, {})
			it.message.emit("噗——只是一把彩带", 0)
	return true

# 发事件：联机发给房主（返回带 id 的事件），不联机（测试）给一个本机编号
func _send(kind: String, fields: Dictionary) -> Dictionary:
	if _online():
		return it.net.send_item(kind, fields)
	it._local_id += 1
	return {"slot": _me(), "id": it._local_id}

# 拳击手套选边（规格14 §8.2 28）：自己左右两侧 reach 米内、前后 ±width 米内最近的那辆车在哪边就打哪边；
# 两边都没有车就按方向输入（|输入| ≥ 0.2）那边；再没有就右边
func _glove_side(f: Vector3, r: Vector3) -> float:
	var p := it.car.global_position
	var reach := _pf("glove", "reach", 14.0)
	var width := _pf("glove", "width", 4.0)
	var best := INF
	var side := 0.0
	var pups := it.puppets()
	for s in pups:
		var pz: Puppet = pups[s]
		if not pz.visible:
			continue
		var rel := pz.global_position - p
		var a := rel.x * r.x + rel.z * r.z
		var b := rel.x * f.x + rel.z * f.z
		if absf(a) < reach and absf(b) < width and absf(rel.y) < _pf("glove", "dy", 3.0):
			var d := Vector2(rel.x, rel.z).length()
			if d < best:
				best = d
				side = 1.0 if a >= 0.0 else -1.0
	if side == 0.0 and absf(it.car.in_steer) >= 0.2:
		side = signf(it.car.in_steer)
	return side if side != 0.0 else 1.0

# 侧闪的方向（规格14 §8.2 39）：方向输入 |x| ≥ steer_min 就往那边；否则往离自己 near_m 米内最近那辆车的反方向；再没有就往右
func _dash_side(r: Vector3) -> float:
	var car := it.car
	if absf(car.in_steer) >= _pf("dash", "steer_min", 0.2):
		return signf(car.in_steer)
	var p := car.global_position
	var best := _pf("dash", "near_m", 20.0)
	var side := 1.0
	var pups := it.puppets()
	for s in pups:
		var pz: Puppet = pups[s]
		if not pz.visible:
			continue
		var rel := pz.global_position - p
		var d := Vector2(rel.x, rel.z).length()
		if d < best:
			best = d
			side = -1.0 if rel.x * r.x + rel.z * r.z >= 0.0 else 1.0
	return side

# 大风扇往哪边吹（规格14 §8.2 40）：使用者在样条上横向偏移的符号（> 0.5 米往右、< −0.5 往左、中间往右）；没有样条按方向输入
func _fan_side(car: Car) -> float:
	var tr := it.track
	if tr != null and tr.length > 0.0:
		tr.query(car.global_position, car.hint)
		if tr.q_lat < -0.5:
			return -1.0
		return 1.0
	return -1.0 if car.in_steer < -0.2 else 1.0

# ------------------------------------------------------------------ 收到的事件（Items.on_event 转过来）
func on_event(j: Dictionary) -> void:
	var kind := String(j.get("kind", ""))
	var owner := int(j.get("slot", -1))
	var id := int(j.get("id", 0))
	var p0 := Net.to_g(Items._vec(j.get("p")))
	var d0 := _flat(Net.to_g(Items._vec(j.get("d"))))
	match kind:
		"laser":
			laser_add(owner, id)
		"boomerang":
			boom_add(owner, id, p0, d0, clampf(float(j.get("v", 0.0)), 0.0, 200.0))
		"glove":
			glove_add(owner, id, 1.0 if float(j.get("side", 1)) >= 0.0 else -1.0)
		"cleanse":
			cleanse_at(p0, owner)
		"sticky", "harpoon", "remote", "steal", "prank":
			_on_target(j)
		"det":
			_on_det(owner, int(j.get("ref", -1)))
		"sentry", "fan", "bumper", "cows":
			var extra := {}
			if kind == "fan":
				extra["side"] = 1.0 if float(j.get("side", 1)) >= 0.0 else -1.0
			elif kind == "cows":
				extra["seed"] = int(j.get("seed", 0))
			it._add_hazard(owner, id, kind, it._reground(p0), d0, extra)

# 别人用了新的自用道具（房主核对后转发的 use）：画出来；反弹镜记下时刻（鱼叉的使用者要看）
func on_use(j: Dictionary) -> void:
	var k := String(j.get("item", ""))
	var owner := int(j.get("slot", -1))
	var t := Net.now()
	match k:
		"reflector":
			refl_by[owner] = t + _pf(k, "dur", 10.0)
			refl_seen[owner] = t
		"airbag":
			bag_by[owner] = t + _pf(k, "dur", 10.0)
		"dash":
			fx.afterimage(owner, _flat(Net.to_g(Items._vec(j.get("d")))))
		"dud":
			fx.confetti(owner)
		"undo", "bullet", "zipline", "allterrain":
			b.on_use(j)

# ------------------------------------------------------------------ 每个物理帧（Items.tick 末尾调）
func tick(dt: float, t: float) -> void:
	var car := it.car
	if car == null:
		return
	var ghost := it._net_ghost
	_tick_det(t)
	_tick_beams(t, ghost)
	_tick_booms(dt, t, ghost)
	_tick_gloves(t, ghost)
	_tick_targets(t, ghost)
	var acc := _tick_yank(t)
	_tick_remote(t)
	acc += _tick_drops(dt, t, ghost)
	_tick_bullets(dt, t, ghost)
	car.it_acc_v = Vector3.ZERO if (ghost or car.it_auto != 0) else acc    # 滑索、子弹头期间风扇 / 鱼叉拽都不作用（规格14 §8.1）
	b.tick(dt, t)
	for s in refl_by.keys():
		if t > float(refl_by[s]):
			refl_by.erase(s)
	for s in bag_by.keys():
		if t > float(bag_by[s]):
			bag_by.erase(s)
	if refl_until > 0.0 and t > refl_until:
		refl_until = 0.0
	if remote_to >= 0 and t > remote_to_until:
		remote_to = -1

# 反弹镜（规格14 §8.2 32）：开着、这次 use 还没反弹过
func mirror_ready() -> bool:
	return Net.now() < refl_until and not refl_used

# 打人的道具本该在自己身上生效的那一刻、镜子还在：不生效，镜子用掉，发 reflect（房主核对后以自己的名义代发一个打回原使用者的事件）
func reflect(kind: String, owner: int, eid: int) -> void:
	refl_used = true
	it.stats["reflect_tx"] = int(it.stats.get("reflect_tx", 0)) + 1
	it.stats["reflect_" + kind] = int(it.stats.get("reflect_" + kind, 0)) + 1
	var p := it.car.global_position
	if _online():
		it.net.send_item("reflect", {"ref": eid, "from": owner, "item": kind, "p": _ue(p)})
	fx.reflect_flash(_me(), owner)
	it.message.emit("反弹镜弹回了 %s" % String(Items.NAMES.get(kind, kind)), 1)

# ------------------------------------------------------------------ 激光（规格14 §8.2 26）
func laser_add(owner: int, id: int) -> void:
	for b in beams:
		if int(b["owner"]) == owner and int(b["id"]) == id:
			return
	beams.append({"owner": owner, "id": id, "t0": Net.now(), "a": Vector3.INF, "b": Vector3.INF, "len": 0.0, "n": 0, "last": -1e9, "node": fx.take("beam")})

# 光束：起点 = 使用者车头前 nose 米、离车中心高 height 米，方向 = 使用者当前车头的三维方向，长 len 米，碰到地形 / 静态障碍截断。
# 先蓄力 charge 秒，再满功率 dur 秒；满功率时自己车中心到光束线段水平 < hit_r、竖直 < dy → 中招，同一道最多打 max_hits 下、至少隔 rehit 秒
func _tick_beams(t: float, ghost: bool) -> void:
	var charge := _pf("laser", "charge", 0.25)
	var dur := _pf("laser", "dur", 1.6)
	var me := _me()
	for i in range(beams.size() - 1, -1, -1):
		var b: Dictionary = beams[i]
		var owner := int(b["owner"])
		var age := t - float(b["t0"])
		if age > charge + dur or not _alive(owner):
			fx.release(b["node"])
			beams.remove_at(i)
			continue
		var xf := xf_of(owner)
		if not xf.origin.is_finite():
			continue
		var f := xf.basis.x.normalized()
		var a := xf.origin + f * _pf("laser", "nose", 2.5) + xf.basis.y.normalized() * _pf("laser", "height", 0.8)
		var e := a + f * _pf("laser", "len", 110.0)
		var hit := _ray(a, e)
		if hit.is_finite():
			e = hit
		b["a"] = a
		b["b"] = e
		b["len"] = a.distance_to(e)
		if owner == me or ghost or age < charge:
			continue
		if int(b["n"]) >= int(_pf("laser", "max_hits", 2.0)) or t - float(b["last"]) < _pf("laser", "rehit", 0.6):
			continue
		var c := it.car.global_position + Vector3(0, 0.5, 0)
		var ab := Vector2(e.x - a.x, e.z - a.z)
		var l2 := ab.length_squared()
		var u := clampf(Vector2(c.x - a.x, c.z - a.z).dot(ab) / l2, 0.0, 1.0) if l2 > 1e-4 else 0.0
		var q := a.lerp(e, u)
		if Vector2(c.x - q.x, c.z - q.z).length() >= _pf("laser", "hit_r", 1.8) or absf(c.y - q.y) >= _pf("laser", "dy", 3.0):
			continue
		b["n"] = int(b["n"]) + 1
		b["last"] = t
		# 护盾挡一下（第二下照打）；免疫的不中
		if _strike_hit("laser", owner, _pf("laser", "speed_mul", 0.65), 0.0, _pf("laser", "yaw", 0.6), _pf("laser", "no_throttle", 0.6)):
			fx.burn(me)

# ------------------------------------------------------------------ 回旋镖（规格14 §8.2 27）
func boom_add(owner: int, id: int, p: Vector3, d: Vector3, v: float) -> void:
	for b in booms:
		if int(b["owner"]) == owner and int(b["id"]) == id:
			return
	var vout := maxf(_pf("boomerang", "out_min", 60.0), v + _pf("boomerang", "out_add", 45.0))
	var start := p + d * 2.5
	booms.append({"owner": owner, "id": id, "t0": Net.now(), "pos": start + Vector3(0, _pf("boomerang", "height", 1.2), 0), "dir": d, "vout": vout, "spd": vout,
		"phase": 0, "past": 0.0, "gy": p.y, "hit0": false, "hit1": false, "node": fx.take("boom")})

# 去程：沿 d 直线飞 out_s 秒（地速 max(out_min, v + out_add)）；回程：追使用者现在的位置（max(back_v, 使用者车速 + back_add)），
# 到他 catch_r 米内后按那一刻的方向再直飞 past_m 米消失；全程最多 max_s 秒；高度 = 下面地面以上 height 米。
# 判定：自己车中心离它水平 < hit_r、高差 < dy → 中招；去程、回程各自对同一个人最多一次；使用者不中
func _tick_booms(dt: float, t: float, ghost: bool) -> void:
	var me := _me()
	var car := it.car
	for i in range(booms.size() - 1, -1, -1):
		var b: Dictionary = booms[i]
		var owner := int(b["owner"])
		var age := t - float(b["t0"])
		if age > _pf("boomerang", "max_s", 3.0):
			fx.release(b["node"])
			booms.remove_at(i)
			continue
		var pos: Vector3 = b["pos"]
		var dir: Vector3 = b["dir"]
		var spd := float(b["spd"])
		var ph := int(b["phase"])
		if ph == 0:
			spd = float(b["vout"])
			pos += dir * spd * dt
			if age >= _pf("boomerang", "out_s", 0.9):
				b["phase"] = 1
		elif ph == 1:
			var op := xf_of(owner).origin
			if not op.is_finite():
				b["phase"] = 2
				b["past"] = _pf("boomerang", "past_m", 40.0)
			else:
				var to := Vector3(op.x - pos.x, 0.0, op.z - pos.z)
				var dl := to.length()
				spd = maxf(_pf("boomerang", "back_v", 90.0), _speed_of(owner) + _pf("boomerang", "back_add", 25.0))
				if dl < _pf("boomerang", "catch_r", 3.0):
					b["phase"] = 2
					b["past"] = _pf("boomerang", "past_m", 40.0)
					fx.catch_flash(op)
				else:
					dir = to / dl
					pos += dir * minf(spd * dt, dl)
		else:
			var step := spd * dt
			pos += dir * step
			b["past"] = float(b["past"]) - step
			if float(b["past"]) <= 0.0:
				fx.release(b["node"])
				booms.remove_at(i)
				continue
		var gy := _gy(Vector3(pos.x, float(b["gy"]) + 2.0, pos.z), 6.0, 40.0)
		b["gy"] = gy
		pos.y = gy + _pf("boomerang", "height", 1.2)
		b["pos"] = pos
		b["dir"] = dir
		b["spd"] = spd
		if owner == me or ghost:
			continue
		var key := "hit0" if int(b["phase"]) == 0 else "hit1"
		if bool(b[key]):
			continue
		var rel := car.global_position + Vector3(0, 0.5, 0) - pos
		if Vector2(rel.x, rel.z).length() < _pf("boomerang", "hit_r", 2.4) and absf(rel.y) < _pf("boomerang", "dy", 2.5):
			b[key] = true
			_strike_hit("boomerang", owner, _pf("boomerang", "speed_mul", 0.55), _pf("boomerang", "vy", 6.0), _pf("boomerang", "yaw", 2.0), _pf("boomerang", "no_throttle", 0.8))

# ------------------------------------------------------------------ 拳击手套（规格14 §8.2 28）
func glove_add(owner: int, id: int, side: float) -> void:
	for g in gloves:
		if int(g["owner"]) == owner and int(g["id"]) == id:
			return
	gloves.append({"owner": owner, "id": id, "t0": Net.now(), "side": side, "done": false, "node": fx.take("glove")})

# 受害者自己判：本地收到后 delay 秒，用使用者那一刻的位置 S、车头 f、右方 r，u = r × side；自己车中心相对 S 的水平向量 x 满足
# min_a < x·u < reach、|x·f| < width、高差 < dy → 中招，另加水平速度 u × push、往离开的方向转
func _tick_gloves(t: float, ghost: bool) -> void:
	var me := _me()
	var car := it.car
	for i in range(gloves.size() - 1, -1, -1):
		var g: Dictionary = gloves[i]
		var age := t - float(g["t0"])
		if age > 0.6:
			fx.release(g["node"])
			gloves.remove_at(i)
			continue
		if bool(g["done"]) or age < _pf("glove", "delay", 0.15):
			continue
		g["done"] = true
		var owner := int(g["owner"])
		if owner == me or ghost:
			continue
		var xf := xf_of(owner)
		if not xf.origin.is_finite():
			continue
		var f := _flat(xf.basis.x)
		var u := Vector3(-f.z, 0.0, f.x) * float(g["side"])
		var rel := car.global_position - xf.origin
		var a := rel.x * u.x + rel.z * u.z
		var b := rel.x * f.x + rel.z * f.z
		if a <= _pf("glove", "min_a", 1.2) or a >= _pf("glove", "reach", 14.0) or absf(b) >= _pf("glove", "width", 4.0) or absf(rel.y) >= _pf("glove", "dy", 3.0):
			continue
		# 往离开的方向转：被往自己右边打就右转（Godot 绕 +Y 负 = 右转）
		var mr := car.global_transform.basis.z
		var ys := -1.0 if u.x * mr.x + u.z * mr.z > 0.0 else 1.0
		if _strike_hit("glove", owner, _pf("glove", "speed_mul", 0.9), _pf("glove", "vy", 4.0), _pf("glove", "yaw", 1.2), _pf("glove", "no_throttle", 0.5), u * _pf("glove", "push", 17.0), ys):
			fx.pow_at(car.global_position + Vector3(0, 1.6, 0))

# ------------------------------------------------------------------ 指定目标的（粘弹 / 鱼叉 / 遥控器 / 顺手牵羊 / 恶作剧）：房主填好 to 转发给所有人（含使用者）
func _on_target(j: Dictionary) -> void:
	var kind := String(j.get("kind", ""))
	var owner := int(j.get("slot", -1))
	var id := int(j.get("id", 0))
	var to := Items._slots(j.get("to"))
	var me := _me()
	var t := Net.now()
	it.stats["target_rx"] = int(it.stats["target_rx"]) + 1
	if owner == me:
		it.stats["echo"] = int(it.stats["echo"]) + 1
	var p0 := Net.to_g(Items._vec(j.get("p")))
	var d0 := _flat(Net.to_g(Items._vec(j.get("d"))))
	if kind == "steal" or kind == "prank":
		_on_take(kind, owner, to, String(j.get("item", "")), t)
		return
	if to.is_empty():
		it.stats["miss"] = int(it.stats["miss"]) + 1
		fx.miss(kind, p0, d0)
		return
	var fl := _pf(kind, "flight", 0.5)
	for v in to:
		var e := {"kind": kind, "owner": owner, "id": id, "victim": int(v), "t0": t, "ta": t + fl, "state": 0, "ts": 0.0, "until": 0.0, "det": false,
			"p0": p0 + Vector3(0, 0.9, 0), "node": fx.take(kind)}
		match kind:
			"sticky":
				bombs.append(e)
			"harpoon":
				hooks.append(e)
			"remote":
				waves.append(e)
	if owner == me:
		if kind == "sticky":
			# 使用者收到房主回发的那份：道具格变成“引爆”，最多 fuse 秒（拿着“引爆”时本机不捡道具箱，房主账本里他的手是空的）
			det_ref = id
			det_until = t + fl + _pf("sticky", "fuse", 6.0)
			if it.held == "":
				it.held = "det"
				it.held_t = 0.0
		elif kind == "remote":
			remote_to = int(to[0])
			remote_to_until = t + fl + _pf("remote", "dur", 3.0)

# 飞到了：受害者自己判免疫 / 反弹镜 / 护盾；别人那边按本地看到的画（目标带护盾 / 无敌星 / 幽灵位、或反弹镜开着，就当挡掉了）
func _tick_targets(t: float, ghost: bool) -> void:
	var me := _me()
	for arr in [bombs, hooks, waves]:
		var a: Array = arr
		for i in range(a.size() - 1, -1, -1):
			var e: Dictionary = a[i]
			var st := int(e["state"])
			var v := int(e["victim"])
			if st == 0 and t >= float(e["ta"]):
				_arrive(e, t, ghost)
				st = int(e["state"])
			# 粘弹：粘上 fuse 秒还没收到 det 就自己爆（之后到的 det 不理）
			if st == 1 and String(e["kind"]) == "sticky" and t >= float(e["ts"]) + _pf("sticky", "fuse", 6.0):
				_bomb_blow(e)
				st = 2
			if st == 1 and String(e["kind"]) != "sticky" and t >= float(e["until"]):
				e["state"] = 2
				st = 2
			# 目标冲线 / 掉线 / 变成联机幽灵：拿掉（不爆）
			if st == 1 and v != me and not _alive(v):
				e["state"] = 2
				st = 2
			if st == 2:
				fx.release(e["node"])
				a.remove_at(i)

func _arrive(e: Dictionary, t: float, ghost: bool) -> void:
	var kind := String(e["kind"])
	var owner := int(e["owner"])
	var v := int(e["victim"])
	var me := _me()
	var car := it.car
	if v == me and owner != me:
		if ghost:
			e["state"] = 2
			return
		if immune():
			# 免疫：弹开（粘弹在空中炸掉），镜子不消耗
			e["state"] = 2
			it._guarded(kind, Car.GUARD_IMMUNE)
			fx.burst_at(car.global_position + Vector3(0, 1.2, 0), kind)
			return
		if mirror_ready():
			e["state"] = 2
			reflect(kind, owner, int(e["id"]))
			return
		var g := car.hit_guard(false)
		if g != Car.GUARD_HIT:
			e["state"] = 2
			it._guarded(kind, g)
			return
		e["state"] = 1
		e["ts"] = t
		match kind:
			"sticky":
				it.message.emit("炸弹粘在你车上！", 2)
				if bool(e["det"]):
					_bomb_blow(e)
			"harpoon":
				e["until"] = t + _pf("harpoon", "yank_s", 0.6)
				yank_from = owner
				yank_until = float(e["until"])
				car.strike(1.0, 0.0, 0.0, _pf("harpoon", "no_throttle", 0.6))
			"remote":
				e["until"] = t + _pf("remote", "dur", 3.0)
				remote_from = owner
				remote_until = float(e["until"])
				car.it_steer_lock = true
				car.drift_on = false
				car.sim_free = false
				it.message.emit("被 %s 遥控了！" % it._who(owner), 2)
		it._took(kind, owner)
		return
	# 别人那边（含使用者）
	if _looks_guarded(v):
		e["state"] = 2
		var vx := xf_of(v).origin
		if vx.is_finite():
			fx.burst_at(vx + Vector3(0, 1.2, 0), kind)
	else:
		e["state"] = 1
		e["ts"] = t
		e["until"] = t + (_pf("harpoon", "yank_s", 0.6) if kind == "harpoon" else _pf("remote", "dur", 3.0))
		if kind == "sticky" and bool(e["det"]):
			_bomb_blow(e)
	if owner == me and kind == "harpoon":
		_sling(v)

# 看起来挡掉了：目标带护盾 / 无敌星 / 幽灵道具位，或开着反弹镜（按转发的 use）
func _looks_guarded(v: int) -> bool:
	if v == _me():
		return false
	var ri := rec_info(v)
	if bool(ri.get("ok", false)) and (int(ri["fx"]) & (2 | 16 | 32)) != 0:
		return true
	var pz := _pup(v)
	if pz != null and (pz.fx & (2 | 16 | 32)) != 0:
		return true
	return refl_by.has(v) and Net.now() < float(refl_by[v])

# 鱼叉的使用者（各端只判自己的车）：本地收到房主回发的那份 + flight 时，看目标最新车辆记录：没有护盾位、无敌星位、幽灵道具位，
# 也没在 10 秒内收到他的 use reflector，就顺着铁链弹一下：沿车头 +sling m/s，最高极速 × cap_top
func _sling(v: int) -> void:
	var ri := rec_info(v)
	var bits := int(ri.get("fx", 0)) if bool(ri.get("ok", false)) else 0
	var pz := _pup(v)
	if pz != null:
		bits |= pz.fx
	if (bits & (2 | 16 | 32)) != 0:
		return
	if refl_seen.has(v) and Net.now() - float(refl_seen[v]) < 10.0:
		return
	var car := it.car
	car.chaos_forward(_pf("harpoon", "sling", 8.0), float(car.info.get("top", 360.0)) / 3.6 * _pf("harpoon", "cap_top", 1.1))
	_st("sling")

# ------------------------------------------------------------------ 粘弹（规格14 §8.2 29）
# 收到房主转发的 det：使用者引爆。受害者是自己就马上爆（护盾挡不住、免疫的照样免疫）；别人那边画爆炸。还在飞的先记下，粘上就爆
func _on_det(owner: int, ref: int) -> void:
	for e in bombs:
		if int(e["owner"]) != owner or int(e["id"]) != ref:
			continue
		var st := int(e["state"])
		if st == 0:
			e["det"] = true
		elif st == 1:
			_bomb_blow(e)

# 爆炸：受害者 = 自己 → 中招（speed_mul → vy → 随机水平方向 side → yaw、no_throttle），护盾挡不住、免疫的照样免疫；所有人看到爆炸
func _bomb_blow(e: Dictionary) -> void:
	e["state"] = 2
	var v := int(e["victim"])
	var at := xf_of(v).origin
	if at.is_finite():
		fx.explode_at(at + Vector3(0, 1.3, 0))
	_st("sticky_boom")
	if v != _me() or it._net_ghost:
		return
	if immune():
		it._guarded("sticky", Car.GUARD_IMMUNE)
		return
	var a := it.rng.randf() * TAU
	it.car.strike(_pf("sticky", "speed_mul", 0.4), _pf("sticky", "vy", 10.0), _pf("sticky", "yaw", 2.5), _pf("sticky", "no_throttle", 1.2),
		Vector3(cos(a), 0.0, sin(a)) * _pf("sticky", "side", 5.0))
	it.stats["hit"] = int(it.stats["hit"]) + 1
	it.stats["hit_sticky_boom"] = int(it.stats.get("hit_sticky_boom", 0)) + 1
	it.message.emit("粘弹爆炸了！", 2)

# 使用者按道具键：发 det（房主转发给除自己以外的所有人），自己这边先画爆炸。不联机（测试）直接按收到 det 处理
func _detonate() -> bool:
	var t := Net.now()
	if det_ref < 0 or t > det_until:
		_det_clear()
		return false
	var me := _me()
	if _online():
		it.net.send_item("det", {"ref": det_ref})
		for e in bombs:
			if int(e["owner"]) == me and int(e["id"]) == det_ref:
				if int(e["state"]) == 1:
					_bomb_blow(e)
				elif int(e["state"]) == 0:
					e["det"] = true
	else:
		_on_det(me, det_ref)
	_st("det_tx")
	it.message.emit("引爆！", 1)
	_det_clear()
	return true

func _det_clear() -> void:
	det_ref = -1
	det_until = 0.0
	if it.held == "det":
		it.held = det_next
		it.held_t = 0.0
	det_next = ""

func _tick_det(t: float) -> void:
	if det_ref < 0:
		return
	if t > det_until:
		_det_clear()
		return
	Items.NAMES["det"] = "引爆 %.1f" % maxf(0.0, det_until - t)

# ------------------------------------------------------------------ 鱼叉（规格14 §8.2 30）：yank_s 秒内每个物理步给自己水平加速度 pull，
# 方向 = 指向使用者现在的位置；这个方向和自己速度方向的点积 > 0（会帮自己往前）时去掉沿速度方向的那部分（只拽慢、只拽偏，永远不帮着加速）
func _tick_yank(t: float) -> Vector3:
	if yank_from < 0:
		return Vector3.ZERO
	if t >= yank_until or it._net_ghost:
		yank_from = -1
		return Vector3.ZERO
	var car := it.car
	var src := xf_of(yank_from).origin
	if not src.is_finite():
		return Vector3.ZERO
	var dv := Vector3(src.x - car.global_position.x, 0.0, src.z - car.global_position.z)
	if dv.length() < 0.5:
		return Vector3.ZERO
	var a := dv.normalized() * _pf("harpoon", "pull", 30.0)
	var hv := Vector3(car.linear_velocity.x, 0.0, car.linear_velocity.z)
	if hv.length() > 0.5:
		var u := hv.normalized()
		var along := a.dot(u)
		if along > 0.0:
			a -= u * along
	return a

# ------------------------------------------------------------------ 遥控器（规格14 §8.2 43）：dur 秒内自己的方向输入整个不用、手刹不能起漂；
# 横摆往“使用者最新车辆记录的横摆角速度 × gain”靠，限 ±max_deg 度/秒；记录超过 stale_s 秒没更新按 0，超过 lost_s 秒或他冲线 / 掉线提前结束
func _tick_remote(t: float) -> void:
	if remote_from < 0:
		return
	var ri := rec_info(remote_from)
	var lost := not bool(ri.get("ok", false)) or float(ri.get("age", 99.0)) > _pf("remote", "lost_s", 1.0) or (int(ri.get("flags", 0)) & Net.F_FINISHED) != 0
	if t >= remote_until or lost or it._net_ghost:
		_remote_end()
		return
	var yd := 0.0
	if float(ri["age"]) <= _pf("remote", "stale_s", 0.4):
		yd = rad_to_deg(float(ri["yaw"])) * _pf("remote", "gain", 1.0)
	var mx := _pf("remote", "max_deg", 110.0)
	it.car.it_steer_lock = true
	it.car.it_yaw_deg = clampf(yd, -mx, mx)

func _remote_end() -> void:
	remote_from = -1
	remote_until = 0.0
	it.car.it_steer_lock = false
	it.car.it_yaw_deg = 0.0

# ------------------------------------------------------------------ 顺手牵羊 / 恶作剧（规格14 §8.2 44 / 45）：账本房主当场改好，这里是受害者本机和画面
func _on_take(kind: String, owner: int, to: Array, item: String, t: float) -> void:
	var me := _me()
	if to.is_empty():
		it.stats["miss"] = int(it.stats["miss"]) + 1
		if owner == me:
			it.message.emit("前面没有人拿着道具" if kind == "steal" else "前面没有人拿着道具，恶作剧落空", 0)
		return
	for v in to:
		fx.take_fx(kind, owner, int(v))
	if owner == me:
		if kind == "steal":
			it.message.emit("顺走了 %s 的 %s" % [it._who(int(to[0])), String(Items.NAMES.get(item, item))], 1)
		return
	if not to.has(me):
		return
	var who := it._who(owner)
	var held := it.held
	if kind == "steal":
		if item != "" and held == item:
			it.held = ""
			it.message.emit("你的 %s 被 %s 顺走了" % [String(Items.NAMES.get(item, item)), who], 2)
		elif item != "" and det_next == item:
			det_next = ""
		else:
			# 手里不是（还没收到那个 give，或刚用掉）：记下，grace 秒内再收到这件的 give 直接丢掉
			stolen.append([item, t + _pf("steal", "grace", 3.0), t])
		_st("stolen")
	else:
		if held != "" and held != "dud" and held != "det":
			it.held = "dud"
			it.held_t = 0.0
			fx.confetti(me)
			it.message.emit("你的 %s 被 %s 换成了哑炮" % [String(Items.NAMES.get(held, held)), who], 2)
		elif held == "det" and det_next != "" and det_next != "dud":
			det_next = "dud"
		else:
			prank_until = t + _pf("prank", "grace", 3.0)
			prank_t = t
		_st("pranked")

# 房主发来的 give 收不收、收成什么（Items 的 give 分支调；"" = 丢掉）。
# 宽限只管“在被偷 / 被换之前发的 pick 的 give”（box ≥ 0、发 pick 的时刻早于收到偷 / 换的时刻）：之后自己又捡的箱子、道具雨（box −1）、
# 偷来的（−2）、活体道具箱（−3）都是房主账本里新记的，照收不动（不然本机和账本对不上，用的时候会被记“道具异常”）
func give_filter(item: String, box: int) -> String:
	var t := Net.now()
	for i in range(stolen.size() - 1, -1, -1):
		var s: Array = stolen[i]
		if t > float(s[1]):
			stolen.remove_at(i)
		elif String(s[0]) == item and box >= 0 and pick_t <= float(s[2]):
			stolen.remove_at(i)
			_st("give_dropped")
			return ""
	if t < prank_until and box >= 0 and pick_t <= prank_t and item != "dud":
		_st("give_dud")
		return "dud"
	return item

# ------------------------------------------------------------------ 清障波（规格14 §8.2 34）：所有人在 p 画光环；删掉中心离 p 水平 < radius、高差 < dy 的
# 所有地上道具（不分谁放的）和这一刻在范围里飞着的保龄球、小旋风、回旋镖；不发 hit（各端自己删）。使用者本机另清掉自己身上道具造成的负面
func cleanse_at(p: Vector3, owner: int) -> void:
	var rad := _pf("cleanse", "radius", 40.0)
	var dy := _pf("cleanse", "dy", 10.0)
	fx.cleanse_ring(p, rad, _pf("cleanse", "expand", 0.4))
	var n := 0
	for i in range(it.hazards.size() - 1, -1, -1):
		var h: Dictionary = it.hazards[i]
		var hp: Vector3 = h["pos"]
		if Vector2(hp.x - p.x, hp.z - p.z).length() < rad and absf(hp.y - p.y) < dy:
			fx.poof(hp)
			it._remove_hazard(i)
			n += 1
	for i in range(it.shots.size() - 1, -1, -1):
		var sh: Dictionary = it.shots[i]
		var sp: Vector3 = sh["pos"]
		if sp.is_finite() and Vector2(sp.x - p.x, sp.z - p.z).length() < rad and absf(sp.y - p.y) < dy:
			fx.poof(sp)
			it.fx.release(sh["node"])
			it.shots.remove_at(i)
			n += 1
	for i in range(booms.size() - 1, -1, -1):
		var bp: Vector3 = booms[i]["pos"]
		if Vector2(bp.x - p.x, bp.z - p.z).length() < rad and absf(bp.y - p.y) < dy:
			fx.poof(bp)
			fx.release(booms[i]["node"])
			booms.remove_at(i)
			n += 1
	_st("cleansed", n)
	if owner != _me():
		return
	# 自己身上的：钉刺带、胶水、万雷缩小、铁砧压扁、断电、中招的不能给油 / bit2（Car.cleanse_bad）；墨汁（道具的，随机效果“墨汁”不清）、遥控、粘弹、鱼叉拽
	it.car.cleanse_bad()
	var ch: Variant = it.main.get("chaos") if it.main != null else null
	if ch == null or String(ch.get("cur_id")) != "ink":
		it.fx.ink_clear()
	if remote_from >= 0:
		_remote_end()
	yank_from = -1
	for e in bombs:
		if int(e["victim"]) == _me() and int(e["state"]) <= 1:
			e["state"] = 2
	it.message.emit("清障波！清掉了 %d 个道具和身上的负面效果" % n, 1)

# ------------------------------------------------------------------ 地上的新道具：Items._add_hazard 建节点时调（extra 里补上各自的状态）
func hazard_node(kind: String, pos: Vector3, d: Vector3, extra: Dictionary) -> Node3D:
	match kind:
		"sentry":
			extra["next"] = 0.0
			extra["hits"] = 0
			extra["aim"] = Vector3.INF
		"fan":
			if not extra.has("side"):
				extra["side"] = 1.0
			extra["dv"] = 0.0
		"bumper":
			extra["cd"] = -1e9
			extra["flash"] = -1e9
		"cows":
			extra["cows"] = cow_layout(int(extra.get("seed", 0)), int(_pf("cows", "n", 6.0)), _pf("cows", "spread", 12.0))
	return fx.hazard_node(kind, pos, d, extra)

# 牛群的摆法（规格14 §8.2 42，三端一样）：r = rng(seed)（规格13 §2.1 的整数生成器），第 i 头依次取 3 个数：
# 沿 d 的偏移 (r − 0.5) × 2 × spread；从哪边出发（r < 0.5 左 = −1，否则右 = +1）；相位 r（0–1，一个来回里的位置）
static func cow_layout(sd: int, n: int, spread: float) -> Array:
	var r := ChaosWorld.Lcg.new(sd)
	var out: Array = []
	for i in n:
		var off := (r.next() - 0.5) * 2.0 * spread
		var s0 := -1.0 if r.next() < 0.5 else 1.0
		var ph := r.next()
		out.append({"off": off, "s0": s0, "ph": ph, "knock": false, "kt": 0.0, "kp": Vector3.ZERO, "kv": Vector3.ZERO, "gy": INF, "gy_t": -1e9})
	return out

# 第 k 头牛的横向位置（以 p 为原点、d 的右方为正）：在 ±W（W = 路面半宽 + edge）之间以 walk_v 来回走（三角波），一个来回 T = 4W / walk_v；
# u = 相位 + 本地收到后的秒数 / T，横向 = s0 × W × (4·|frac(u) − 0.5| − 1)（u = 0 在出发那一边，u = 0.5 在对边）
static func cow_lat(s0: float, ph: float, age: float, w: float, walk_v: float) -> float:
	var period := 4.0 * w / maxf(walk_v, 0.01)
	return s0 * w * (4.0 * absf(fposmod(ph + age / period, 1.0) - 0.5) - 1.0)

func cow_pos(h: Dictionary, k: int, age: float) -> Vector3:
	var c: Dictionary = (h["cows"] as Array)[k]
	var hp: Vector3 = h["pos"]
	var d: Vector3 = h["dir"]
	var r := Vector3(-d.z, 0.0, d.x)
	var lat := cow_lat(float(c["s0"]), float(c["ph"]), age, ROAD_HW + _pf("cows", "edge", 6.0), _pf("cows", "walk_v", 2.5))
	var q := hp + d * float(c["off"]) + r * lat
	# 地面高度隔一会儿打一次射线（牛横穿路面，路肩外可能高低不平）
	var t := Net.now()
	if t - float(c["gy_t"]) > 0.2 or not is_finite(float(c["gy"])):
		c["gy"] = _gy(Vector3(q.x, hp.y + 3.0, q.z), 6.0, 30.0)
		c["gy_t"] = t
	q.y = float(c["gy"])
	return q

# 地上的新道具的判定（自己的车；自己放的 1.5 秒内对自己无效；幽灵道具全当没有）。返回这一步大风扇的加速度
func _tick_drops(dt: float, t: float, ghost: bool) -> Vector3:
	var acc := Vector3.ZERO
	var car := it.car
	var me := _me()
	var off := ghost or car.ghost_t > 0.0
	for i in range(it.hazards.size() - 1, -1, -1):
		if i >= it.hazards.size():
			continue
		var h: Dictionary = it.hazards[i]
		var kind := String(h["kind"])
		if not DROPS.has(kind):
			continue
		var own := int(h["owner"]) == me
		var safe := own and float(h["age"]) < Items.SELF_SAFE
		match kind:
			"sentry":
				_sentry(h, i, t, off, own, safe)
			"fan":
				if not off and not safe:
					acc += _fan(h, dt)
			"bumper":
				if not off and not safe:
					_bumper(h, t)
			"cows":
				if not off and not safe:
					_cows(h, t)
	return acc

# 哨戒炮（规格14 §8.2 31）：放下 arm 秒后开始工作。自己的车（不是主人）离炮台水平 < range、高差 < dy、炮口到车中心没被挡住时，
# 每 every 秒一发：瞄准“车中心 + 车速 × lead × 预计飞行时间”，shot_v m/s 直线飞，最多 shot_s 秒；同一座最多打中同一个人 max_hits 次。
# 对射程里的别人按同样节奏只画子弹、不判；永远不打主人。撞炮台（离炮台 < body_r）= 撞墙：hit = 朝炮台的速度 × hit_k，炮台被撞毁（发 hit）
func _sentry(h: Dictionary, i: int, t: float, off: bool, own: bool, safe: bool) -> void:
	var car := it.car
	var hp: Vector3 = h["pos"]
	var p := car.global_position
	var rel := p - hp
	var dh := Vector2(rel.x, rel.z).length()
	if not off and not safe and dh < _pf("sentry", "body_r", 2.4) and absf(rel.y) < 2.5:
		var n := Vector3(rel.x, 0.0, rel.z) / maxf(dh, 0.01)
		ram(i, h, -car.linear_velocity.dot(n) * _pf("sentry", "hit_k", 0.6), n)
		return
	var age := float(h["age"])
	if age < _pf("sentry", "arm", 0.8):
		return
	var muzzle := hp + Vector3(0, 1.6, 0)
	var rng_m := _pf("sentry", "range", 55.0)
	var tgt := Vector3.INF
	var vel := Vector3.ZERO
	var real := false
	var c := p + Vector3(0, 0.6, 0)
	if not off and not own and dh < rng_m and absf(rel.y) < _pf("sentry", "dy", 8.0) and not _ray(muzzle, c).is_finite():
		tgt = c
		vel = car.linear_velocity
		real = int(h["hits"]) < int(_pf("sentry", "max_hits", 3.0))
	else:
		# 别人：射程里最近的一个（不是主人）只画
		var best := rng_m
		var pups := it.puppets()
		for s in pups:
			var pz: Puppet = pups[s]
			if not pz.visible or int(s) == int(h["owner"]):
				continue
			var d2 := Vector2(pz.global_position.x - hp.x, pz.global_position.z - hp.z).length()
			if d2 < best and absf(pz.global_position.y - hp.y) < _pf("sentry", "dy", 8.0):
				best = d2
				tgt = pz.global_position + Vector3(0, 0.6, 0)
				vel = pz.vel
	h["aim"] = tgt
	if not tgt.is_finite() or age < float(h["next"]):
		return
	h["next"] = age + _pf("sentry", "every", 0.7)
	var sv := _pf("sentry", "shot_v", 90.0)
	var aim := tgt + vel * _pf("sentry", "lead", 0.5) * (muzzle.distance_to(tgt) / sv)
	var dirv := (aim - muzzle).normalized()
	if bullets.size() >= BULLET_N:
		fx.release(bullets[0]["node"])
		bullets.remove_at(0)
	bullets.append({"pos": muzzle + dirv * 1.2, "vel": dirv * sv, "left": _pf("sentry", "shot_s", 1.0), "real": real, "owner": int(h["owner"]), "id": int(h["id"]), "node": fx.take("bullet")})
	fx.muzzle(muzzle + dirv * 1.2)

# 子弹：这一帧走过的线段离自己车中心 < hit_r = 打中（护盾挡一发、免疫的不中）
func _tick_bullets(dt: float, _t: float, ghost: bool) -> void:
	var car := it.car
	var c := car.global_position + Vector3(0, 0.6, 0)
	var off := ghost or car.ghost_t > 0.0
	for i in range(bullets.size() - 1, -1, -1):
		var b: Dictionary = bullets[i]
		var a: Vector3 = b["pos"]
		var e := a + (b["vel"] as Vector3) * dt
		b["pos"] = e
		b["left"] = float(b["left"]) - dt
		var gone := float(b["left"]) <= 0.0
		if bool(b["real"]) and not off and seg_dist(c, a, e) < _pf("sentry", "hit_r", 1.6):
			gone = true
			for h in it.hazards:
				if String(h["kind"]) == "sentry" and int(h["owner"]) == int(b["owner"]) and int(h["id"]) == int(b["id"]):
					h["hits"] = int(h["hits"]) + 1
			_strike_hit("sentry", int(b["owner"]), _pf("sentry", "speed_mul", 0.8), _pf("sentry", "vy", 2.0), _pf("sentry", "yaw", 0.8), _pf("sentry", "no_throttle", 0.3))
			fx.spark_hit(e)
		if gone:
			fx.release(b["node"])
			bullets.remove_at(i)

# 撞碎哨戒炮：安全气囊直接撞碎、不罚（气囊不消失）；护盾直接撞碎、不罚（护盾消失）；无敌的撞碎、不中招；否则按 v2.12 撞墙公式（Car.hit_barrier）
func ram(i: int, h: Dictionary, hit: float, away: Vector3) -> void:
	var car := it.car
	var kind := String(h["kind"])
	if car.bag_t > 0.0:
		it._eat(i, h)
		_st("bag_smash")
		return
	var g := car.hit_guard(false)
	it._eat(i, h)
	if g != Car.GUARD_HIT:
		it._guarded(kind, g)
		return
	car.hit_barrier(maxf(hit, 0.0), away)
	it._took(kind, int(h["owner"]))

# 大风扇（规格14 §8.2 40）：风区 = 以 p 为中心、沿 d 长 len、横向宽 width 的长方形，风向 = d 的右方 × side；车中心在里面（高差 < dy）时
# 每个物理步顺风加 push m/s²，同一台风扇给同一个人加的横向速度累计最多 max_dv（出去再进来不重新算）。
# 不是中招：护盾挡不住；无敌星、地狱火不受影响（幽灵道具前面已经整个跳过）；侧闪的无敌照样吹
func _fan(h: Dictionary, dt: float) -> Vector3:
	var car := it.car
	if car.star_t > 0.0 or car.cx_immune or car.it_auto != 0:
		return Vector3.ZERO
	var hp: Vector3 = h["pos"]
	var d: Vector3 = h["dir"]
	var r := Vector3(-d.z, 0.0, d.x)
	var rel := car.global_position - hp
	if absf(rel.x * d.x + rel.z * d.z) > _pf("fan", "len", 40.0) * 0.5 or absf(rel.x * r.x + rel.z * r.z) > _pf("fan", "width", 14.0) * 0.5 \
			or absf(rel.y) > _pf("fan", "dy", 4.0):
		return Vector3.ZERO
	var left := _pf("fan", "max_dv", 14.0) - float(h["dv"])
	if left <= 0.0:
		return Vector3.ZERO
	var a := minf(_pf("fan", "push", 22.0), left / maxf(dt, 1e-4))
	h["dv"] = float(h["dv"]) + a * dt
	h["blow"] = Net.now()
	return r * float(h["side"]) * a

# 弹力蘑菇（规格14 §8.2 41）：自己车中心离柱心水平 < hit_r、高差 < dy、朝柱心的速度 > min_close：新的法向速度 = min(rest × |vn|, max_v) 往外，
# 切向不变；另加 vy、yaw、no_throttle（bit2）。同一根对同一个人 cooldown 秒一次。护盾挡一次（穿过去）；免疫的穿过去；安全气囊只按 0.35 弹开、不中招
func _bumper(h: Dictionary, t: float) -> void:
	var car := it.car
	var hp: Vector3 = h["pos"]
	var rel := car.global_position - hp
	var dh := Vector2(rel.x, rel.z).length()
	if dh >= _pf("bumper", "hit_r", 3.4) or dh < 0.01 or absf(rel.y) >= _pf("bumper", "dy", 2.5):
		return
	var n := Vector3(rel.x, 0.0, rel.z) / dh
	var vn := car.linear_velocity.x * n.x + car.linear_velocity.z * n.z
	if vn > -_pf("bumper", "min_close", 2.0) or t - float(h["cd"]) < _pf("bumper", "cooldown", 1.0):
		return
	h["cd"] = t
	h["flash"] = t
	fx.bump_fx(hp)
	if immune():
		it._guarded("bumper", Car.GUARD_IMMUNE)
		return
	if car.bag_t > 0.0:
		car.chaos_kick(n * ((1.0 + car.bag_rest) * -vn))
		_st("bag_bump")
		return
	var out := minf(_pf("bumper", "rest", 1.25) * -vn, _pf("bumper", "max_v", 28.0))
	_strike_hit("bumper", int(h["owner"]), 1.0, _pf("bumper", "vy", 4.0), _pf("bumper", "yaw", 1.5), _pf("bumper", "no_throttle", 0.4), n * (out - vn))

# 牛群（规格14 §8.2 42）：自己车中心离某头牛水平 < hit_r、高差 < dy → 中招；这头牛在自己画面里被撞飞（别人那边照常走）。
# 护盾挡一次（牛照样飞）；免疫的把牛撞飞、自己没事；安全气囊：不中招、车速 × 0.9
func _cows(h: Dictionary, t: float) -> void:
	var car := it.car
	var p := car.global_position
	var cows: Array = h["cows"]
	var age := float(h["age"])
	var hp: Vector3 = h["pos"]
	# 牛群离车很远就不逐头算（横向最多 ±15 米、纵向 ±spread）
	if Vector2(p.x - hp.x, p.z - hp.z).length() > ROAD_HW + _pf("cows", "edge", 6.0) + _pf("cows", "spread", 12.0) + 10.0:
		return
	for k in cows.size():
		var c: Dictionary = cows[k]
		if bool(c["knock"]):
			continue
		var q := cow_pos(h, k, age)
		var rel := p - q
		if Vector2(rel.x, rel.z).length() >= _pf("cows", "hit_r", 2.3) or absf(rel.y) >= _pf("cows", "dy", 2.5):
			continue
		c["knock"] = true
		c["kt"] = t
		c["kp"] = q
		c["kv"] = Vector3(car.linear_velocity.x, 0.0, car.linear_velocity.z) * 0.8 + Vector3(0, 7.0, 0)
		_st("cow_knock")
		fx.moo(q)
		if immune():
			it._guarded("cows", Car.GUARD_IMMUNE)
			continue
		if car.bag_t > 0.0:
			car.chaos_hmul(0.9)
			_st("bag_cow")
			continue
		_strike_hit("cows", int(h["owner"]), _pf("cows", "speed_mul", 0.6), _pf("cows", "vy", 3.0), _pf("cows", "yaw", 1.6), _pf("cows", "no_throttle", 0.6))
