class_name Guard
extends Node
# 本机自检（v2.12 规格 §5 的移动版三项：存档纪录 HMAC、内存影子、时钟）+ 联机共享密钥 / HMAC（协议“安全”）。
# 只挡随手改内存 / 改存档 / 开变速齿轮的人（GDScript 改包就能删掉这些检查）。阈值宁松勿紧：正常玩家绝不能误报。
# 发现问题：本次运行停用纪录、联机界面显示“检测到修改，联机和纪录已停用”、PLAYER 带 tamper（房主会踢）、不能建房 / 加入。
# 由 Net._ready 建成节点（每秒核对影子、每帧采时钟）；静态函数（密钥、HMAC、存档签名）谁都能直接调。

const TAMPER_TEXT := "检测到修改，联机和纪录已停用"
const SAVE_RESET_TEXT := "存档纪录被修改，已重置"

# 共享密钥 32 字节：两段 + 按下标变的掩码异或存放（它不是真正的秘密：客户端都有、仓库公开，只挡改包的人）。
# 三端必须一样：UE Source/ApexDrift/Net/ApexNetSecret.h、Python Tools/net/apex_lan_peer.py、这里
const _SA := [199, 189, 120, 83, 182, 181, 74, 101, 17, 185, 148, 43, 170, 13, 225, 92, 194, 58, 224, 126, 141, 242, 157, 87, 24, 86, 155, 88, 30, 234, 245, 105]

static var tampered := ""            # "" / "memory" / "clock"
static var tamper_what := ""         # 具体哪一项（日志用）
static var records_off := false      # 本次运行不写纪录（自检发现问题、或房主自查发现自己的车数据异常）
static var save_reset := false       # 启动时发现存档纪录被改、已清掉（界面提示一次）
static var _secret := PackedByteArray()
static var _k0 := PackedByteArray()
static var _key := 0                 # 内存影子的随机密钥（第一次用时生成）
static var _shadow := {}             # 项名 -> 影子值
static var _lap_prev := -1

var _clock := {}                     # 时钟检查的状态（clock_feed）
var _mem_t := 0.0
var _ts_bad := 0                     # 联机时 Engine.time_scale 不是 1 的连续次数

const _SB := [8, 124, 69, 37, 161, 172, 138, 138, 215, 222, 220, 144, 44, 36, 213, 99, 32, 227, 64, 124, 12, 139, 206, 222, 192, 175, 99, 255, 177, 201, 57, 47]

# ------------------------------------------------------------------ 密钥 / HMAC
static func secret() -> PackedByteArray:
	if _secret.is_empty():
		var s := PackedByteArray()
		s.resize(32)
		for i in 32:
			s[i] = (int(_SA[i]) ^ int(_SB[i]) ^ ((i * 73 + 0x2D) & 0xFF)) & 0xFF
		_secret = s
	return _secret

static func hmac(key: PackedByteArray, msg: PackedByteArray) -> PackedByteArray:
	var c := HMACContext.new()
	if key.is_empty() or c.start(HashingContext.HASH_SHA256, key) != OK:
		return PackedByteArray()
	if not msg.is_empty():
		c.update(msg)
	return c.finish()

# JOIN / JOIN_RESULT 用的静态 key：K0 = HMAC-SHA256(SECRET, "apex-join-v2")
static func k0() -> PackedByteArray:
	if _k0.is_empty():
		_k0 = hmac(secret(), "apex-join-v2".to_utf8_buffer())
	return _k0

# 会话 key：Ks = HMAC-SHA256(SECRET, "apex-session-v2|" + 房间号 + "|" + cn + "|" + hn)
static func session_key(room: int, cn: String, hn: String) -> PackedByteArray:
	return hmac(secret(), ("apex-session-v2|%d|%s|%s" % [room, cn, hn]).to_utf8_buffer())

# 包尾 MAC：HMAC-SHA256(key, 包头 8 字节 + 负载) 的前 8 字节
static func mac8(key: PackedByteArray, data: PackedByteArray) -> PackedByteArray:
	var h := hmac(key, data)
	return h.slice(0, 8) if h.size() >= 8 else PackedByteArray()

static func rand_hex64() -> String:
	return Crypto.new().generate_random_bytes(8).hex_encode()

# ------------------------------------------------------------------ 发现问题
static func report(why: String, what := "") -> void:
	if tampered != "":
		return
	tampered = why
	tamper_what = what
	records_off = true
	print("[GUARD] 检测到修改：%s %s" % [why, what])

# 测试用：清掉自检状态
static func test_reset() -> void:
	tampered = ""
	tamper_what = ""
	records_off = false
	save_reset = false
	_lap_prev = -1

# 本机的时钟检查现在正常（没有发现变速，也没有一个超差的窗口在计数）：客户端查房主的时钟一项只在这时计分（规格13 §4.2）
func clock_ok() -> bool:
	return tampered != "clock" and int(_clock.get("k", 0)) == 0

# ------------------------------------------------------------------ 存档纪录签名：HMAC-SHA256(SECRET, 设备盐 + 纪录内容)
# meta（v2.13，规格13 §3.5）：每条纪录的车型 id、build、写入时间（Save.best_meta），一起签进去；没有 meta 时和 v2.12 算出来的完全一样（旧存档照收）
static func sign_best(salt: String, best: Dictionary, meta := {}) -> String:
	# 键统一成字符串再排序；值是数字按 3 位小数写，被改成别的类型也照样能算（只会对不上）
	var byk := {}
	for k in best:
		byk[str(k)] = best[k]
	var keys: Array = byk.keys()
	keys.sort()
	var s := salt + "|"
	for k in keys:
		var v: Variant = byk[k]
		s += "%s=%s;" % [String(k), ("%.3f" % float(v)) if (v is float or v is int) else str(v)]
	if not meta.is_empty():
		var mk := {}
		for k in meta:
			mk[str(k)] = meta[k]
		var mkeys: Array = mk.keys()
		mkeys.sort()
		s += "|meta|"
		for k in mkeys:
			var m: Variant = mk[k]
			if m is Dictionary:
				var md: Dictionary = m
				s += "%s:car=%s,build=%s,t=%s;" % [String(k), str(md.get("car", "")), str(md.get("build", "")), str(md.get("t", ""))]
			else:
				s += "%s:%s;" % [String(k), str(m)]
	return hmac(secret(), s.to_utf8_buffer()).hex_encode()

static func new_salt() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()

# ------------------------------------------------------------------ 内存影子
static func _k() -> int:
	if _key == 0:
		var b := Crypto.new().generate_random_bytes(4)
		_key = (int(b[0]) | (int(b[1]) << 8) | (int(b[2]) << 16) | (int(b[3]) << 24)) | 1
	return _key

# 动态值（手里的道具等）的影子：改它的地方同步，读的时候核对
static func mix(v: String) -> int:
	return hash(v) ^ _k()

static func _mixv(v: Variant) -> int:
	return hash(var_to_str(v)) ^ _k()

# 要盯住的常数：每辆车的极速 / 加速 / 抓地 / 漂移 / 灵活倍率和越野系数（off_grip / off_drag，规格14 §1.8；当前车读的就是这份字典）、
# 操控和道具规则常数（含越野的默认系数和风阻系数）、重力
static func _watch() -> Array:
	var out: Array = []
	for c in GameData.cars:
		var d: Dictionary = c
		for f in ["accel", "top", "grip", "agility", "drift", "off_grip", "off_drag"]:
			out.append(["car/%s/%s" % [String(d.get("id", "?")), f], d.get(f, 0.0)])
	out.append(["Car.OFF_GRIP", Car.OFF_GRIP])
	out.append(["Car.OFF_DRAG", Car.OFF_DRAG])
	out.append(["Car.AERO_TOP", Car.AERO_TOP])
	out.append(["Car.MASS", Car.MASS])
	out.append(["Car.K_SPRING", Car.K_SPRING])
	out.append(["Car.C_DAMP", Car.C_DAMP])
	out.append(["Car.WHEELBASE", Car.WHEELBASE])
	out.append(["Car.MAX_STEER", Car.MAX_STEER])
	out.append(["Car.SIM_BACK_ALIGN", Car.SIM_BACK_ALIGN])
	out.append(["Car.SIM_BACK_DAMP", Car.SIM_BACK_DAMP])
	out.append(["Items.BOX_R", Items.BOX_R])
	out.append(["Items.BOX_RESPAWN", Items.BOX_RESPAWN])
	out.append(["Items.OIL_R", Items.OIL_R])
	out.append(["Items.OIL_TTL", Items.OIL_TTL])
	out.append(["Items.MINE_R", Items.MINE_R])
	out.append(["Items.MINE_TTL", Items.MINE_TTL])
	out.append(["Items.MINE_ARM", Items.MINE_ARM])
	out.append(["Items.SELF_SAFE", Items.SELF_SAFE])
	out.append(["AntiCheat.KICK_AT", AntiCheat.KICK_AT])
	out.append(["gravity", ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)])
	return out

static func shadow_init() -> void:
	_shadow.clear()
	for e in _watch():
		_shadow[String(e[0])] = _mixv(e[1])

# 核对一遍影子：返回第一个对不上的项名，都对返回 ""
static func check_memory() -> String:
	if _shadow.is_empty():
		return ""
	for e in _watch():
		var k := String(e[0])
		if not _shadow.has(k) or int(_shadow[k]) != _mixv(e[1]):
			return k
	return ""

# ------------------------------------------------------------------ 动态关键值的加密影子（规格13 §3.4）
# 圈数、这一圈用时、整局用时、最快圈、漂移分（本次连击、总分、倍率）……正常修改的地方同时写一份影子：
# 值的 64 位（float 按 IEEE 位、int 原样）异或每局随机密钥，再存一个校验（另一把密钥）。读的时候核对，对不上 = tamper memory。
# score.gd 每次 update 开头核对、结尾写入；入账 / 360 / 擦墙 / 撞道具 / HUD / 结算也核对。shadow_rekey() 每局换密钥（score.reset）
static var _dyn := {}                # 名字 -> [密文, 校验]
static var _dk1 := 0
static var _dk2 := 0
static var _b8 := PackedByteArray()  # 取 float 的 64 位用（复用，不每帧分配）

static func _bits64(v: Variant) -> int:
	if v is int:
		return v
	if _b8.size() != 8:
		_b8.resize(8)
	_b8.encode_double(0, float(v))
	return _b8.decode_s64(0)

static func _rand63() -> int:
	var b := Crypto.new().generate_random_bytes(8)
	return b.decode_s64(0) & 0x7FFFFFFFFFFFFFFF

static func shadow_rekey() -> void:
	_dyn.clear()
	_dk1 = _rand63() | 1
	_dk2 = _rand63() | 1

static func shadow_set(nm: String, v: Variant) -> void:
	if _dk1 == 0:
		shadow_rekey()
	var e := _bits64(v) ^ _dk1
	var s: Variant = _dyn.get(nm)
	if s is Array:
		var sa: Array = s
		sa[0] = e
		sa[1] = hash(e ^ _dk2)
	else:
		_dyn[nm] = [e, hash(e ^ _dk2)]

# 核对：没有影子的（还没写过）照收并补写；对不上就报 memory，返回 false
static func shadow_check(nm: String, v: Variant) -> bool:
	if not _dyn.has(nm):
		shadow_set(nm, v)
		return true
	var s: Array = _dyn[nm]
	var e := int(s[0])
	if hash(e ^ _dk2) != int(s[1]) or (e ^ _dk1) != _bits64(v):
		report("memory", "shadow %s" % nm)
		return false
	return true

# 圈数（联机竞速）：只会 +1 或回到 1（新一局）。一下跳好几圈 = 内存被改。main 每个物理帧在 score.update 之前调一次
static func check_lap(lap: int) -> void:
	if _lap_prev >= 0 and lap != _lap_prev and lap != _lap_prev + 1 and lap != 1:
		report("memory", "lap %d -> %d" % [_lap_prev, lap])
	_lap_prev = lap

static func lap_reset() -> void:
	_lap_prev = -1

# ------------------------------------------------------------------ 时钟（变速齿轮）
# 每 10 秒比一次单调时钟和系统时间走过的时间，偏差 > 5% 且连续两次 = 变速。
# 两次采样之间（正常是一帧）单调时钟跳了 > 1 秒、或两者差了 > 0.5 秒（手机休眠 / 切后台时单调时钟可能停走、系统时间被调、卡顿）
# → 这一窗作废、重新量，连续计数清零。变速齿轮是持续按比例偏，不会有这种跳变。返回 true = 判定变速
static func clock_feed(st: Dictionary, mono: float, sys: float) -> bool:
	if not st.has("m0"):
		st["m0"] = mono
		st["s0"] = sys
		st["lm"] = mono
		st["ls"] = sys
		st["k"] = 0
		return false
	var dm := mono - float(st["lm"])
	var ds := sys - float(st["ls"])
	st["lm"] = mono
	st["ls"] = sys
	if dm > 1.0 or dm < 0.0 or absf(ds - dm) > 0.5:
		st["m0"] = mono
		st["s0"] = sys
		st["k"] = 0
		return false
	var wm := mono - float(st["m0"])
	if wm < 10.0:
		return false
	var ws := sys - float(st["s0"])
	st["m0"] = mono
	st["s0"] = sys
	if ws <= 0.0 or absf(ws - wm) > 60.0:
		# 系统时间被手动调（跳变 > 60 秒）的那一次不算
		st["k"] = 0
		return false
	if absf(wm / ws - 1.0) > 0.05:
		st["k"] = int(st["k"]) + 1
	else:
		st["k"] = 0
	return int(st["k"]) >= 2

# ------------------------------------------------------------------ 节点
func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	shadow_init()

func _process(_dt: float) -> void:
	var mono := Time.get_ticks_usec() / 1000000.0
	if clock_feed(_clock, mono, Time.get_unix_time_from_system()):
		report("clock", "单调时钟比系统时间快 / 慢 5% 以上（连续两个 10 秒窗口）")
	if mono - _mem_t < 1.0:
		return
	_mem_t = mono
	var bad := check_memory()
	if bad != "":
		report("memory", bad)
	# 联机时游戏速度必须是 1（联机从不暂停世界）；连续两秒不是 1 = 被改
	var net := get_parent() as Net
	if net != null and net.active() and not is_equal_approx(Engine.time_scale, 1.0):
		_ts_bad += 1
		if _ts_bad >= 2:
			report("memory", "time_scale %.2f" % Engine.time_scale)
	else:
		_ts_bad = 0
