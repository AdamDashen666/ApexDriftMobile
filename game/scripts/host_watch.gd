class_name HostWatch
extends RefCounted
# 客户端查房主（规格13 §4.2）、被房主以反作弊原因踢出（§4.5）、本机屏蔽表（30 分钟）。Net 建一个，客户端会话里用。
#
# §4.2：每个客户端对房主的车（CARS 里槽 0 的那条）跑和房主查别人一样的整套检查（AntiCheat.check：车速、加速、瞬移、进度、时钟、效果位），
#   放宽按收到的 EFFECT 和房主转发来的道具事件 / use 一样开（Net._relax_for）；效果位按房主转发来的他自己的 use 核对（uses）。
#   时钟一项：客户端只有房主这一个对象，“大多数同向偏”的排除不够用，改成本机自检的时钟检查也正常（Guard.clock_ok）时才计分。
#   成绩：房主报的自己的 finish_ms 物理上不可能，或者他冲线时最近 3 秒的最大进度 < 3 × 赛道长 − 300，直接记满 20。
#   分数就是 Net.cac 里槽 0 的分（host_flag：同样的分值，每秒 −1；≥ 10 名单上照样标“数据异常”）。
#   到 20：本局不计（提示里写“房主数据异常，本局不计”）、联网房间先发中转的 REPORT（§4.4）、LEAVE 3 次回房间列表、
#   提示“房主被检测到作弊（<原因>），已自动离开”、把这个房主记进本机屏蔽表 30 分钟（局域网按房主 IP + 名字，联网房间按房间号 + 房主名字），
#   屏蔽期间列表上他的房间标“⚠ 房主刚被检测到作弊”，点加入时提示、不让加入。
#   放宽信息兜底（防误判）：房主在 ROOM_STATE 里带 "fx"（还没结束的放宽窗口，fx_encode），客户端换成本地时刻合进放宽表（Net.fx_w），
#   已经记了的分落在窗口里的按原因退回（AntiCheat.forgive，最多追溯 10 秒；查别的车也一样）。host_flag 到 20 先“待确认”2 秒，
#   这期间照常收 ROOM_STATE、照常退分，host_flag 也照常每秒 −1（和 UE 一样，误报更少）；2 秒后仍 ≥ 20 才离开，中途掉到 20 以下就取消。
#   唯一例外是“成绩不可能”（一次记满 20）：当场判定、离开，不走两步确认（照常衰减的话一次记满 20 的永远确认不了）。
# §4.3（房主把自己的 pick / give 也发出来，客户端给房主记账核对）这次没做：on_item 是留好的入口（现在只记房主合法 use 的时刻给效果位用）。
# §4.5：被房主以反作弊原因踢出，而本机自检干净（没有 tamper、自己对自己的车检查分 < 10）：提示可以换个房间，并把这个房主记进屏蔽表。

const LEAVE_AT := 20.0            # = AntiCheat.KICK_AT
const CONFIRM_S := 2.0            # 到 20 以后待确认多久（§4.2 放宽信息兜底）
const FX_MAX := 16                # ROOM_STATE 的 fx 最多几项
const FX_PAD := 0.25              # fx 换成本地时刻时两头各放宽一点（网络抖动；CARS 和 ROOM_STATE 的延迟不完全一样）
const CLEAN_BELOW := 10.0         # 自己对自己的车检查分低于这个算干净（§4.5）
const BLOCK_MS := 30 * 60 * 1000  # 屏蔽表：30 分钟
const BLOCKED_TEXT := "⚠ 房主刚被检测到作弊"
const BLOCKED_JOIN := "这个房间的房主刚被检测到作弊，30 分钟内不能加入他的房间，换个房间吧"

static var blocked := {}          # 键（"lan|IP|名字" / "relay|房间号|名字"）-> 到期（毫秒时钟）

var net: Net
var uses := {}                    # 房主合法使用自用道具的时刻（Net.now()）：道具 id -> 时刻（效果位核对用）
var sac := AntiCheat.new()        # 自己对自己的车的检查（§4.5 的“本机自检干净”）
var done := false                 # 这个房间已经因为房主作弊离开了
var fin_checked := false          # 这一局房主的冲线成绩查过了
var skip_finish := false          # 测试：Python 房主只跑二十几秒就报冲线时不查成绩（单独在 --lantest=hostcheat_client 里测）
var test_off := false             # 测试：本机不查房主（--lantest=host_selfclose 看房主自查关房，不让本机抢先离开）
var peak := 0.0                   # 这个会话里 host_flag 最高（测试看）
var reason := ""                  # 离开的原因（测试看）
var join_info := {}               # 加入时的房间信息：局域网 {"ip", "host_name"}；联网房间 {"code", "host"}
var pend_t := -1.0                # host_flag 到 20、开始待确认的时刻（-1 = 没在待确认）
var pend_n := 0                   # 测试看：这个会话里进过几次待确认
var cancel_n := 0                 # 测试看：待确认取消过几次
var refunded := 0.0               # 测试看：放宽信息兜底退回的分（所有槽）
var instant := ""                 # 当场判定、不走待确认的原因（“成绩不可能”）：收包时记下，下一次 tick 就离开（收包循环里不能 leave）

func _init(n: Net) -> void:
	net = n

# 新的会话（加入一个房间）
func reset(info := {}) -> void:
	uses.clear()
	sac = AntiCheat.new()
	done = false
	fin_checked = false
	peak = 0.0
	reason = ""
	join_info = info.duplicate()
	pend_t = -1.0
	pend_n = 0
	cancel_n = 0
	refunded = 0.0
	instant = ""

# 新的一局（局号变了）：账、成绩查过的标记清零（分数照常按时间减）
func new_race() -> void:
	uses.clear()
	fin_checked = false
	sac.reset_checks()

func host_flag() -> float:
	return net.cac.get_score(0)

# 本机自检的时钟现在正常（Guard 节点）
func _clock_ok() -> bool:
	return net.guard != null and net.guard.clock_ok() and Guard.tampered == ""

# CARS 里房主的车（已经过 read_rec 的数值检查、序号比上一条新）。others = 别的车的位置（UE 坐标，含自己）
func check_host(r: Dictionary, t: float, others: Array) -> void:
	if test_off:
		return
	for v in net.cac.check(0, r, t, net._top_ms(0), net.track_len, net._racing(), others, uses, true, true, net._relax_for(0, t)):
		var why := String(v[0])
		if why == "游戏速度被修改" and not _clock_ok():
			net.log_line("host clock 偏了，但本机时钟检查也不正常：不计分")
			continue
		var sc := net.cac.add(0, float(v[1]), why, t)
		net.cviol_count += 1
		net.log_line("client flag slot=0 %s +%d -> %.1f（host_flag）" % [why, int(v[1]), sc])
	peak = maxf(peak, host_flag())
	_arm(t)

# 房主转发来的道具事件（已去重、本局）。现在只记房主自己合法 use 的时刻（效果位核对用）。
# §4.3 留的入口：房主把自己的 pick / give（to = 0）也发出来以后，在这里给房主记账（pick 离箱子 < 12 米、同一个箱子 4.5 秒、手里空；
# use / 放道具 / 打人的事件要他手里确实是这个道具），不合法 +4（net.cac.add(0, 4.0, "道具异常", t)）
func on_item(j: Dictionary, t: float) -> void:
	if int(j.get("slot", -1)) != 0:
		return
	if String(j.get("kind", "")) == "use":
		uses[String(j.get("item", ""))] = t

# ROOM_STATE（客户端收到、换成 room 之前）：房主报了冲线就查成绩
func on_state(j: Dictionary, t: float) -> void:
	if done or fin_checked or skip_finish or test_off or net.track_len <= 0.0 or String(j.get("phase", "")) != "race":
		return
	for p in j.get("players", []):
		if not (p is Dictionary) or int(p.get("slot", -1)) != 0:
			continue
		var fin := int(p.get("finish_ms", -1))
		if fin < 0:
			return
		fin_checked = true
		# 规格14 §1.12：时间下限按 L_min（最短合法路线），进度按 L_route
		var L := net.track_len
		var lmin := net.track_min if net.track_min > 0.0 else L
		var laps := float(clampi(int(j.get("laps", 3)), 1, 10))
		var too_fast := fin < laps * lmin / (net._top_ms(0) * 1.12) * 1000.0
		var too_short := net.cac.recent_dist(0, t) < laps * L - 300.0
		if too_fast or too_short:
			net.cac.add(0, LEAVE_AT, "成绩不可能", t)
			net.cviol_count += 1
			net.log_line("client flag slot=0 成绩不可能（%d ms，最近进度 %.0f m）：当场判定，不走待确认" % [fin, net.cac.recent_dist(0, t)])
			peak = maxf(peak, host_flag())
			# 一次记满 20：不走两步确认（host_flag 照常衰减，正好 20 的待确认一下就会被减到 20 以下取消）。
			# 这里在收包循环里，不能 leave：记下原因，同一帧收包之后的 tick 就离开
			instant = "成绩不可能"
		return

# 每帧（客户端会话里，Net._client_tick 先按时间减分再调这里）：“成绩不可能”当场离开；
# 其余 host_flag 到 20 先待确认 CONFIRM_S 秒（这期间照常收 ROOM_STATE 的 fx 退分、照常每秒 −1），仍 ≥ 20 才离开；中途掉到 20 以下就取消
func tick(t: float) -> void:
	if done or net.slot < 0:
		return
	if instant != "":
		trigger(instant)
		return
	var f := host_flag()
	if f < LEAVE_AT:
		if pend_t >= 0.0:
			pend_t = -1.0
			cancel_n += 1
			net.log_line("host_flag 待确认取消：%.1f（退了分 / 按时间减到 20 以下）" % f)
		return
	if pend_t < 0.0:
		_arm(t)
		return
	if t - pend_t >= CONFIRM_S:
		trigger(net.cac.top_reason(0, t))

# 到 20 就开始待确认（同 UE：收到房主的车辆记录、记完分马上看一次，每帧 tick 再看）。这里只开始待确认、不离开（收包循环里不能 leave）。
# 当场判定的（instant，“成绩不可能”）不走待确认：同一帧里房主的车辆记录排在 ROOM_STATE 后面到达时，这里会把正好 20 分记成待确认，tick 就不会当场离开
func _arm(t: float) -> void:
	if done or instant != "" or pend_t >= 0.0 or net.slot < 0 or host_flag() < LEAVE_AT:
		return
	pend_t = t
	pend_n += 1
	net.log_line("host_flag %.1f 到 20：待确认 %.0f 秒（%s）" % [host_flag(), CONFIRM_S, net.cac.top_reason(0, t)])

# ROOM_STATE 的 "fx"（客户端，§4.2 放宽信息兜底）：合进 Net.fx_w，已经记了的分（每个槽，含房主）落在窗口里的退回
func on_fx(v: Variant, t: float) -> void:
	net.fx_w = fx_merge(net.fx_w, fx_decode(v, t), t)
	for s in net.fx_w:
		var back := net.cac.forgive(int(s), net.fx_w[s], t)
		if back > 0.0:
			refunded += back
			net.log_line("fx 退分 slot=%d -%.0f -> %.1f" % [int(s), back, net.cac.get_score(int(s))])

# 房主：ROOM_STATE 的 "fx" —— 还没结束的放宽窗口，每项 [槽, t0, t1, k, f]：t0 / t1 相对现在的毫秒（t0 可以为负），
# k = 车速上限倍率 × 100（没有车速放宽 = 100），f：1 空中、2 传送、4 效果位不算异常；最多 FX_MAX 项，按 t1 由近到远。
# wins = Net.relax_w（槽 -> [[开始, 结束, 速度倍率, 空中, 传送到期, 允许的效果位], ...]）。传送只管开头一段（TELEPORT_GRACE）的单独成一项
static func fx_encode(wins: Dictionary, t: float) -> Array:
	var out: Array = []
	for s in wins:
		for w in wins[s]:
			var a := float(w[0])
			var b := float(w[1])
			if b < t:
				continue
			var tp := float(w[4])
			var k := roundi(float(w[2]) * 100.0)
			var f := (1 if bool(w[3]) else 0) | (4 if int(w[5]) != 0 else 0) | (2 if tp >= b else 0)
			if k != 100 or f != 0:
				out.append([int(s), roundi((a - t) * 1000.0), roundi((b - t) * 1000.0), k, f])
			if tp >= t and tp < b:
				out.append([int(s), roundi((a - t) * 1000.0), roundi((tp - t) * 1000.0), 100, 2])
	out.sort_custom(func(x, y): return int(x[2]) < int(y[2]))
	if out.size() > FX_MAX:
		out.resize(FX_MAX)
	return out

# 客户端：收到的 "fx" 换成本地窗口（收到时刻 + t，两头各放宽 FX_PAD），格式同 Net.relax_w：槽 -> [[开始, 结束, 速度倍率, 空中, 传送到期, 效果位], ...]。
# 不合格的项跳过；k 限制在 1–10 倍，t 在 ±60 秒内
static func fx_decode(v: Variant, t: float) -> Dictionary:
	var out := {}
	if not (v is Array):
		return out
	var n := 0
	for e in v:
		if n >= FX_MAX:
			break
		if not (e is Array):
			continue
		var a: Array = e
		if a.size() < 5 or not (_num(a[0]) and _num(a[1]) and _num(a[2]) and _num(a[3]) and _num(a[4])):
			continue
		var s := int(a[0])
		var t0 := float(a[1]) / 1000.0
		var t1 := float(a[2]) / 1000.0
		if s < 0 or s > 7 or t1 < t0 or t0 < -60.0 or t1 > 60.0:
			continue
		var f := int(a[4])
		var b := t + t1 + FX_PAD
		if not out.has(s):
			out[s] = []
		(out[s] as Array).append([t + t0 - FX_PAD, b, clampf(float(a[3]) / 100.0, 1.0, 10.0), (f & 1) != 0, b if (f & 2) != 0 else -1.0, 0xFF if (f & 4) != 0 else 0])
		n += 1
	return out

static func _num(x: Variant) -> bool:
	return (x is int or x is float) and is_finite(float(x))

# 新收到的换掉旧的（房主每 500ms 发一次全部还没结束的）；旧的里面本地刚结束（2 秒内）的留着：晚到的车辆记录还要用
static func fx_merge(old: Dictionary, nw: Dictionary, t: float) -> Dictionary:
	for s in old:
		for w in old[s]:
			if float(w[1]) < t and float(w[1]) >= t - 2.0:
				if not nw.has(s):
					nw[s] = []
				(nw[s] as Array).append(w)
	return nw

func trigger(why: String) -> void:
	if done:
		return
	done = true
	reason = why
	net.log_line("host_cheat leave：host_flag %.1f，原因 %s" % [host_flag(), why])
	block_current()
	# 联网房间：先在中转上举报房主（多数人举报中转就关房，§4.4），再离开
	if net.via_relay and net.relay != null:
		net.relay.report(why)
	net.leave()
	net.end_reason = "房主被检测到作弊（%s），已自动离开。房主数据异常，本局不计" % why

# 自己对自己的车（客户端 30Hz 发 CAR 时）：只为 §4.5 判断“本机自检干净”
func self_check(r: Dictionary, t: float, others: Array) -> void:
	var me := net.slot
	if me < 0:
		return
	for v in sac.check(me, r, t, net._top_ms(me), net.track_len, net._racing(), others, {}, false, false, net._relax_for(me, t)):
		sac.add(me, float(v[1]), String(v[0]), t)

func decay(dt: float) -> void:
	sac.decay(dt)

func self_clean() -> bool:
	return Guard.tampered == "" and sac.get_score(maxi(net.slot, 0)) < CLEAN_BELOW

# 被房主踢出（LEAVE kick）：反作弊原因而本机自检干净 → 提示可以换个房间，并把这个房主记进屏蔽表（§4.5）
func kick_text(why: String) -> String:
	if why.begins_with("反作弊：") and self_clean():
		block_current()
		return "被房主以‘%s’踢出。本机自检没有发现问题；如果怀疑房主作弊，可以换个房间。" % why.trim_prefix("反作弊：")
	return why

# ------------------------------------------------------------------ 屏蔽表（本次运行里，30 分钟）
static func _now_ms() -> int:
	return Time.get_ticks_msec()

static func block(key: String) -> void:
	blocked[key] = _now_ms() + BLOCK_MS

static func is_blocked(key: String) -> bool:
	if not blocked.has(key):
		return false
	if _now_ms() > int(blocked[key]):
		blocked.erase(key)
		return false
	return true

static func lan_key(ip: String, host_name: String) -> String:
	return "lan|%s|%s" % [ip, host_name]

static func relay_key(code: String, host_name: String) -> String:
	return "relay|%s|%s" % [code.to_upper(), host_name]

# 局域网房间列表的一项（Net.rooms）
static func is_blocked_lan(r: Dictionary) -> bool:
	return is_blocked(lan_key(String(r.get("ip", "")), String(r.get("host_name", ""))))

# 联网房间列表的一项（Net.relay_rooms）
static func is_blocked_relay(r: Dictionary) -> bool:
	return is_blocked(relay_key(String(r.get("code", "")), String(r.get("host", ""))))

# 按房间号加入（私密房间、手动输入）：不知道房主名字，这个房间号有任何一条屏蔽就算
static func is_blocked_code(code: String) -> bool:
	var pre := "relay|%s|" % code.to_upper()
	for k in blocked.keys():
		if String(k).begins_with(pre) and is_blocked(String(k)):
			return true
	return false

# 把现在这个房间的房主记进屏蔽表：局域网按加入时的地址和现在的房主地址（多网卡时回包地址会变）各记一条
func block_current() -> void:
	var hn := String(net._player(0).get("name", ""))
	if net.via_relay:
		var code := String(join_info.get("code", net.relay_code))
		if code == "":
			code = net.relay_code
		for nm in [String(join_info.get("host", "")), hn]:
			if nm != "" and code != "":
				block(relay_key(code, nm))
	else:
		var nm2 := String(join_info.get("host_name", ""))
		if nm2 == "":
			nm2 = hn
		for ip in [String(join_info.get("ip", "")), net.host_ip]:
			if ip != "" and nm2 != "":
				block(lan_key(ip, nm2))
	net.log_line("屏蔽房主 30 分钟：%s" % str(blocked.keys()))
