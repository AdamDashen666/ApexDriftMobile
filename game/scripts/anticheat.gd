class_name AntiCheat
extends RefCounted
# 房主判定的反作弊（协议“反作弊”）：车辆记录检查 + 违规分（每秒减 1，到 20 踢人）+ 踢人原因。
# 和 Python 参考实现 apex_lan_peer.py 的 CarCheck / Scores 一一对应。
# 房主用它检查每个客户端（和自查自己的车），客户端也用同一套检查收到的每辆车（只在名单 / 名牌上标“⚠ 数据异常”，不处理）。
# 记录是 Net.read_rec 的格式（UE 坐标：x、y 水平，z 向上）；dt 一律用发送方时钟（记录里的毫秒），不受网络抖动影响。

const KICK_AT := 20.0
const FLAG_SHOW := 10.0          # 名单 / 名牌上标“⚠ 数据异常”的分数
# 时钟（变速齿轮）：发送方时钟走过的时间 ÷ 收到的时间，在 ≥ 30 秒的窗口里超出 0.95–1.05，连续 3 次判定起每次计分（第 4 次就踢）。
# 大多数同向偏：最近 5 秒内有读数的车至少 2 辆、超过一半往同一方向偏 2.5% 以上 → 房主这边的问题，这次不判、连续次数清零
const CLOCK_WIN := 30.0
const CLOCK_TOL := 0.05
const CLOCK_RUN := 3
const CLOCK_HOST_TOL := 0.025
const CLOCK_HOST_WIN := 5.0
# 道具效果位（房主）：合法 use 之后多久内带效果位都算正常（氮气 1.8 秒 / 护盾 8 秒，按真实时间留足余量：手机切后台、卡顿时
# 效果会比预期久）；异常要持续 FX_GRACE 秒才算，每一段异常只记一次。
# v2.13（规格13 §1.4）：每一位的窗口和用哪些道具点亮都按 items.json 的 bit / bit_window_s（fx_ok() / fx_items()）：
# bit0 氮气 4.5、bit1 护盾 11.5、bit3 超级氮气 / 牵引光束 7、bit4 无敌星 9.5、bit5 幽灵道具 8
const FX_OK := {1: 4.5, 2: 11.5}
const FX_GRACE := 1.0
const FX_PTS := 6.0
static var _fx_ok := {}          # 位掩码 -> 合法 use 之后多久内算正常（秒）
static var _fx_items := {}       # 位掩码 -> [道具 id, ...]
# 加速：被道具打中（第 59 字节 bit2）的记录、以及这个位灭掉后这么多秒内（发送方时钟）不查
const HIT_GRACE := 0.5
# 加速：车在空中（第 1 字节没有着地位 bit7）的记录、以及落地后这么多秒内（发送方时钟）不查（规格14 §1.12：飞坡、从坡上冲下来落地）
const LAND_GRACE := 0.5

var st := {}                     # 槽 -> 检查状态
var score := {}                  # 槽 -> 违规分
var hist := {}                   # 槽 -> [[时刻, 原因, 分], ...]（最近 10 秒，选踢人原因用）
var skip_finish := false         # 测试：比赛只跑十几秒时不查“成绩”（联机测试里单独测这一条）

# items.json 里带 bit 的道具：位掩码 -> 窗口秒数 / 道具 id 列表（第一次用时建）
static func _fx_build() -> void:
	if not _fx_ok.is_empty():
		return
	for e in ItemTable.ITEMS:
		var d: Dictionary = e
		if not d.has("bit"):
			continue
		var b := 1 << int(d["bit"])
		_fx_ok[b] = maxf(float(_fx_ok.get(b, 0.0)), float(d.get("bit_window_s", 0.0)))
		if not _fx_items.has(b):
			_fx_items[b] = []
		(_fx_items[b] as Array).append(String(d["id"]))

static func fx_ok() -> Dictionary:
	_fx_build()
	return _fx_ok

static func fx_items() -> Dictionary:
	_fx_build()
	return _fx_items

# 道具 id 点亮的效果位掩码（没有 = 0）
static func item_bit(id: String) -> int:
	var d := ItemTable.find(id)
	return (1 << int(d["bit"])) if d.has("bit") else 0

func reset_checks(slot := -1) -> void:
	if slot < 0:
		st.clear()
	else:
		st.erase(slot)

func drop(slot: int) -> void:
	st.erase(slot)
	score.erase(slot)
	hist.erase(slot)

# 每秒 −1（客户端查房主“待确认”的 2 秒里 host_flag 也照常减，同 UE，规格13 §4.2）
func decay(dt: float) -> void:
	for s in score.keys():
		score[s] = maxf(0.0, float(score[s]) - dt)

# 放宽信息兜底（规格13 §4.2）：已经记了的分落在放宽窗口里、正好是这个窗口放宽的那一项（车速 / 加速 / 瞬移 / 进度 / 道具效果位），
# 按原因退回，最多追溯 10 秒。wins = [[开始, 结束, 速度倍率, 空中, 传送到期, 允许的效果位], ...]（本地时刻，同 Net.relax_w）。返回退了多少分
func forgive(slot: int, wins: Array, t: float) -> float:
	if wins.is_empty() or not hist.has(slot):
		return 0.0
	var back := 0.0
	var keep: Array = []
	for e in hist[slot]:
		var et := float(e[0])
		if t - et <= 10.0 and relaxed(String(e[1]), et, wins):
			back += float(e[2])
		else:
			keep.append(e)
	if back > 0.0:
		hist[slot] = keep
		score[slot] = maxf(0.0, float(score.get(slot, 0.0)) - back)
	return back

# 这一项违规（原因、时刻）在不在某个放宽窗口里、正好被它放宽（和 check() 里各项不查 / 放宽的条件一致）
static func relaxed(reason: String, et: float, wins: Array) -> bool:
	for w in wins:
		if et < float(w[0]) or et > float(w[1]):
			continue
		var fast := float(w[2]) > 1.0
		var tp := et <= float(w[4])
		match reason:
			"车速异常":
				if fast:
					return true
			"加速异常":
				if fast or bool(w[3]) or tp:
					return true
			"瞬移":
				if tp:
					return true
			"进度异常":
				if fast or tp:
					return true
			"道具异常":
				if int(w[5]) != 0:
					return true
	return false

func add(slot: int, pts: float, reason: String, t: float) -> float:
	score[slot] = float(score.get(slot, 0.0)) + pts
	if not hist.has(slot):
		hist[slot] = []
	var h: Array = hist[slot]
	h.append([t, reason, pts])
	while h.size() > 0 and t - float(h[0][0]) > 10.0:
		h.pop_front()
	return float(score[slot])

func get_score(slot: int) -> float:
	return float(score.get(slot, 0.0))

# 踢人原因：最近 10 秒里分数最多的那一项
func top_reason(slot: int, t: float) -> String:
	var tot := {}
	for e in hist.get(slot, []):
		if t - float(e[0]) <= 10.0:
			tot[String(e[1])] = float(tot.get(String(e[1]), 0.0)) + float(e[2])
	var best := ""
	var bv := -1.0
	for k in tot:
		if float(tot[k]) > bv:
			bv = float(tot[k])
			best = String(k)
	return best

# 时钟“大多数同向偏”：最近 5 秒内有读数的车（含这辆）至少 2 辆，并且超过一半往同一方向偏 2.5% 以上
# → 是房主这边的问题（房主卡顿 / 时钟不准），这一次不判
func _clock_host_side(slot: int, dir: int, t: float) -> bool:
	var n := 1
	var same := 1
	for k in st:
		if int(k) == slot:
			continue
		var o: Dictionary = st[k]
		if t - float(o.get("ck_rt", -1e9)) > CLOCK_HOST_WIN:
			continue
		n += 1
		var r := float(o.get("ck_ratio", 1.0))
		if (dir > 0 and r > 1.0 + CLOCK_HOST_TOL) or (dir < 0 and r < 1.0 - CLOCK_HOST_TOL):
			same += 1
	return n >= 2 and same * 2 > n

# 最近 3 秒收到的最大比赛进度（判“报冲线时进度不够 3 圈”用）
func recent_dist(slot: int, t: float) -> float:
	if not st.has(slot):
		return -1e9
	var m := -1e9
	for e in st[slot]["dists"]:
		if t - float(e[0]) <= 3.0:
			m = maxf(m, float(e[1]))
	return m

# 一条车辆记录 → 违规 [[原因, 分], ...]。记录先经过 Net.read_rec 的数值检查（有限、范围内、方向向量合理），不合格的整条丢掉，到不了这里。
# top_ms 该车极速（m/s）；track_len 赛道长（不知道填 0 → 不查进度）；racing 竞速比赛中；others 别的车的位置（UE 坐标）；
# uses / check_fx 房主记的这人最近合法 use nitro / shield 的时刻（只有房主知道，客户端不查道具效果）；clock 查不查时钟（房主自查自己的车不查）；
# relax 随机效果的放宽（Net._relax_for）：speed = 车速上限倍率（> 1 时加速一项不查）、air = 加速一项不查、teleport = 不查瞬移、进度和加速、
# fx = 这些效果位不算道具异常（nitro_rain / rocket 的火焰、shield_all 的护盾）
func check(slot: int, r: Dictionary, recv_t: float, top_ms: float, track_len: float, racing: bool, others: Array, uses: Dictionary, check_fx: bool, clock: bool, relax := {}) -> Array:
	var out: Array = []
	if not st.has(slot):
		st[slot] = {"prev": {}, "ut": 0.0, "win": [], "near": -1e9, "ck": [], "ck_t0": recv_t, "ck_next": 0.0, "ck_bad": 0, "ck_ratio": 1.0, "ck_rt": -1e9,
			"last_recv": recv_t, "fxs": {}, "fxc": {}, "dists": [], "hit_ut": -1e9, "air_ut": -1e9}
	var s: Dictionary = st[slot]
	var prev: Dictionary = s["prev"]
	var rk := float(relax.get("speed", 1.0))
	var r_air := bool(relax.get("air", false))
	var r_tp := bool(relax.get("teleport", false))
	var r_fx := int(relax.get("fx", 0))
	# 发送方时钟（u32 毫秒，会回绕）展开成秒
	var ut := 0.0
	if not prev.is_empty():
		var d := (int(r["time"]) - int(prev["time"])) & 0xFFFFFFFF
		if d >= 0x80000000:
			d -= 0x100000000
		ut = float(s["ut"]) + d / 1000.0
	var pos: Vector3 = r["pos"]
	var vel: Vector3 = r["vel"]
	var ghost := (int(r["flags"]) & 1) != 0
	var hs := Vector2(vel.x, vel.y).length()
	# 车速：水平速度 > 该车极速 × 1.12（× 随机效果的放宽倍率）+ 8 m/s，每条 +2
	if hs > top_ms * 1.12 * rk + 8.0:
		out.append(["车速异常", 2.0])
	# 加速：水平速度在 ≥ 0.25 秒的窗口里平均增加率超过本车加速上限，且窗口里 8 米内没有别的车（被撞），每次 +3。
	# 只看增加：减速不算（撞墙一下扣掉 85% 车速，一帧里的减速度能上千 m/s²）。
	# 只在竞速比赛中查：游乐场的翻滚环 / 半管 / 碗池壁上竖直和水平速度互相转换，水平速度零点几秒能涨几十 m/s，会误报（赛道上没有这种地形）。
	# 随机效果放宽速度 / 空中 / 传送的窗口里也不查（效果本身就是突然加速 / 弹起；乾坤大挪移连车速一起换成对方的）；
	# 被道具打中（第 59 字节 bit2：油渍 / 震荡雷 / 冲击波）的记录、以及这个位灭掉后 HIT_GRACE 秒内也不查（中招会被抛起，落地一弹水平速度会突然涨）。
	# 规格14 §1.12：任何时候车在空中（第 1 字节没有着地位）和落地后 LAND_GRACE 秒内也不查（去掉空气墙后飞坡、从坡上冲下来落地）。
	# 不查的时候窗口从头算：之后不拿不查那段的车速来比
	for o in others:
		var op: Vector3 = o
		if op.distance_to(pos) < 8.0:
			s["near"] = ut
	if (int(r.get("fx", 0)) & 4) != 0:
		s["hit_ut"] = ut
	if (int(r["flags"]) & 128) == 0:
		s["air_ut"] = ut
	if not racing or rk > 1.0 or r_air or r_tp or ut - float(s["hit_ut"]) < HIT_GRACE or ut - float(s["air_ut"]) < LAND_GRACE:
		s["win"] = [[ut, hs]]
	else:
		var win: Array = s["win"]
		win.append([ut, hs])
		while win.size() > 2 and ut - float(win[0][0]) > 1.5:
			win.pop_front()
		var i := win.size() - 2
		while i >= 0:
			var t0 := float(win[i][0])
			if ut - t0 >= 0.25:
				# 与 Windows 一致，覆盖高加速调校的起步峰值与坡度余量。
				var accel_limit := maxf(32.0, 12.0 * float(relax.get("accel", 1.0)) + 4.0)
				if (hs - float(win[i][1])) / (ut - t0) > accel_limit and float(s["near"]) < t0:
					out.append(["加速异常", 3.0])
					s["win"] = [[ut, hs]]
				break
			i -= 1
	if not prev.is_empty() and not r_tp:
		var dt := ut - float(s["ut"])
		var pv: Vector3 = prev["pos"]
		var vv: Vector3 = prev["vel"]
		# 瞬移：两条记录位置差 > |v|·dt × 1.5 + 6 米，且新记录没有幽灵位（复位 / 生成后 3 秒带幽灵位），+6
		var v := maxf(vel.length(), vv.length())
		if not ghost and pos.distance_to(pv) > v * maxf(dt, 0.0) * 1.5 + 6.0:
			out.append(["瞬移", 6.0])
		# 进度（竞速、知道赛道长）：dist 增长 > 极速 × 1.15 × dt + 10 米（有幽灵位的记录不算），+4
		if racing and track_len > 0.0 and not ghost and dt >= 0.02 and float(r["dist"]) - float(prev["dist"]) > top_ms * 1.15 * rk * dt + 10.0:
			out.append(["进度异常", 4.0])
	# 时钟：发送方时钟走过的时间 ÷ 收到的时间，在 ≥ 30 秒的窗口里超出 0.95–1.05（变速齿轮），连续 3 次判定才计分，每次 +12。
	# 抗抖动 / 拥塞：按 0.5 秒分格记延迟最小的那条，拿 33.5–31.5 秒前和最近 1.5 秒里延迟最小的两条比；每 2.5 秒判一次。
	# 大多数车同时朝同一方向偏（房主自己卡了 / 时钟有问题）：不判。
	# 中间断了 1 秒以上（对方休眠 / 切后台 / 卡住：手机休眠时单调时钟会停走）就从头量
	if clock:
		if not prev.is_empty() and recv_t - float(s["last_recv"]) > 1.0:
			s["ck"] = []
			s["ck_t0"] = recv_t
			s["ck_bad"] = 0
		var off := recv_t - ut
		var b := int(floor(recv_t / 0.5))
		var ck: Array = s["ck"]
		if ck.size() > 0 and int(ck[-1][0]) == b:
			if off < float(ck[-1][3]):
				ck[-1] = [b, recv_t, ut, off]
		else:
			ck.append([b, recv_t, ut, off])
		while ck.size() > 0 and recv_t - float(ck[0][1]) > CLOCK_WIN + 4.0:
			ck.pop_front()
		if recv_t - float(s["ck_t0"]) >= CLOCK_WIN + 3.5 and recv_t >= float(s["ck_next"]):
			s["ck_next"] = recv_t + 2.5
			var ca: Array = []
			var cb: Array = []
			for c in ck:
				var ct := float(c[1])
				if ct >= recv_t - CLOCK_WIN - 3.5 and ct <= recv_t - CLOCK_WIN - 1.5 and (ca.is_empty() or float(c[3]) < float(ca[3])):
					ca = c
				if ct >= recv_t - 1.5 and (cb.is_empty() or float(c[3]) < float(cb[3])):
					cb = c
			if not ca.is_empty() and not cb.is_empty() and float(cb[1]) - float(ca[1]) >= CLOCK_WIN:
				var ratio := (float(cb[2]) - float(ca[2])) / (float(cb[1]) - float(ca[1]))
				s["ck_ratio"] = ratio
				s["ck_rt"] = recv_t
				var dir := 1 if ratio > 1.0 + CLOCK_TOL else (-1 if ratio < 1.0 - CLOCK_TOL else 0)
				if dir == 0 or _clock_host_side(slot, dir, recv_t):
					s["ck_bad"] = 0
				else:
					s["ck_bad"] = int(s["ck_bad"]) + 1
					if int(s["ck_bad"]) >= CLOCK_RUN:
						out.append(["游戏速度被修改", 12.0])
	# 道具效果（房主）：效果位在最近一次合法 use（点亮这一位的任一道具）之后 bit_window_s 秒以外出现 = 异常
	# （氮气 4.5、护盾 11.5、超级氮气 / 牵引 7、无敌星 9.5、幽灵 8，见 fx_ok()）。
	# 异常持续 1 秒才算（use 可能比车辆记录晚到），每一段异常只记一次（+6），不按记录条数算。
	# 房主看到效果位而账本里他正拿着这个道具（use 全丢了）时，Net 先补记一次 use，不会走到这里；随机效果放宽的位不查
	if check_fx:
		var fx := int(r.get("fx", 0)) & ~r_fx
		var oks := fx_ok()
		var its := fx_items()
		var fxs: Dictionary = s["fxs"]
		var fxc: Dictionary = s["fxc"]
		for bit in oks:
			var used := -1e9
			for id in its[bit]:
				used = maxf(used, float(uses.get(id, -1e9)))
			if (fx & int(bit)) == 0 or recv_t - used <= float(oks[bit]):
				fxs[bit] = -1.0            # 这一段结束
				fxc[bit] = false
				continue
			if float(fxs.get(bit, -1.0)) < 0.0:
				fxs[bit] = recv_t          # 一段异常开始
			elif recv_t - float(fxs[bit]) >= FX_GRACE and not bool(fxc.get(bit, false)):
				fxc[bit] = true
				out.append(["道具异常", FX_PTS])
	s["prev"] = r
	s["ut"] = ut
	s["last_recv"] = recv_t
	var dl: Array = s["dists"]
	dl.append([recv_t, float(r.get("dist", 0.0))])
	while dl.size() > 0 and recv_t - float(dl[0][0]) > 3.0:
		dl.pop_front()
	return out
