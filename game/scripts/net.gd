class_name Net
extends Node
# 局域网联机（协议 v2）：和 Windows / Mac 版（UE）、Python 参考实现互通。协议见 tools/net/LAN_PROTOCOL.md（UE 工程 Tools/net/ 的副本），
# 行为和 UE 的 Net/ApexNetSession.cpp、Python 的 tools/net/apex_lan_peer.py 一一对应：
#   找房间（双向：客户端绑 47830–47837 发 DISCOVER + 单播扫描；房主在 lobby / free 阶段广播 ROOM + 反向扫描，都限速每秒约 32 个）、
#   开房、加入（JOIN 带 cn、JOIN_RESULT 回 hn）、包尾 MAC（JOIN / JOIN_RESULT 用 K0，其余用会话 key Ks，MAC 不对的包直接丢）、
#   房间状态机、车辆记录收发和外推、道具事件（房主核对后才转发；pick / use 只给房主，give 只给本人）、
#   房主判定的反作弊（AntiCheat：违规分每秒减 1、到 20 踢人，ROOM_STATE 里每人带 flag，最近一次踢人写进 notice；PLAYER 带 tamper 直接踢）。
# 联网房间（不在同一个局域网）：经服务器中转（RelayLink，协议 tools/net/relay/RELAY_PROTOCOL.md）。传输换成中转，peer 号当“地址”
#   （ip = RELAY_IP、端口 = peer 号），上面这一整套 v2 不变；找房间改成 LIST，房间号 4 位。via_relay = 当前会话走中转。
# 坐标：协议用 UE 世界坐标（米，Z 向上）；Godot 里点和方向都按 (x, z, y) 互换，和地图导出一致。

const CarTune = preload("res://scripts/car_tune.gd")
const PROTO := 2
const BASE_PORT := 47820         # 房主：47820–47827
const CLIENT_PORT := 47830       # 找房间 / 加入的人：47830–47837（都占用才用随机端口）
const NUM_PORTS := 8
const MAX_PLAYERS := 8
const REC := 60
const REC_MAX_POS := 100000.0    # 车辆记录的数值上限（read_rec）：位置 < 1e5 米、速度 < 1000 m/s
const REC_MAX_VEL := 1000.0
const ITEM_RESEND := [0.0, 0.15, 0.35, 0.6, 1.0]   # 道具事件 1 秒内发 5 次（收的人按 id 去重）
const REGIVE_S := 6.0             # 账本里还拿着道具又来捡同一个箱子：这么多秒内重发原来的 give，之后（或换了箱子）清账重抽
const MAX_ROOMS := 32            # 局域网房间列表最多记多少个
const CONTENT := "2.23"          # 车表和调校规则与 Windows ApexVersion 同步。
const DISCOVER := 1
const ROOM := 2
const JOIN := 3
const JOIN_RESULT := 4
const PLAYER := 5
const ROOM_STATE := 6
const LEAVE := 7
const PING := 8
const PONG := 9
const CAR := 0x10
const CARS := 0x11
const ITEM := 0x12
const EFFECT := 0x13             # 随机效果（房主 → 每个客户端，见 tools/net/CHAOS_EFFECTS.md）
const F_GHOST := 1
const F_LIGHTS := 2
const F_BRAKE := 4
const F_HAND := 8
const F_SMOKE := 16
const F_REVERSE := 32
const F_FINISHED := 64
const F_GROUNDED := 128
enum Role { NONE, HOST, CLIENT }
const PHASES := ["lobby", "loading", "countdown", "race", "results", "free"]
# 名字像虚拟网卡 / VPN 的排最后（协议“找房间 / 网卡顺序”，不分大小写）
const VIRTUAL_NIC := ["vethernet", "vmware", "virtualbox", "vboxnet", "hyper-v", "docker", "wsl", "npcap", "loopback", "tap", "tun", "utun",
	"ppp", "ipsec", "zerotier", "tailscale", "clash", "meta", "mihomo", "awdl", "llw", "bridge", "vmnet"]
# 蜂窝数据网卡（iOS pdp_ip、安卓 rmnet / ccmni、电脑 wwan）：不扫、不广播、也不当“本机地址”显示（运营商内网，扫了没用还费流量）
const CELL_NIC := ["pdp_ip", "rmnet", "ccmni", "wwan"]

var role: int = Role.NONE
var sock: PacketPeerUDP = null
var port := 0
var slot := -1
var token := 0
var local := {"name": "车手", "car": "HeroCar", "paint": 0, "kit": 0, "tune": CarTune.STOCK, "plat": "", "ready": false, "loaded": "", "finish_ms": -1, "best_ms": -1, "drift": 0}
var room := {}                 # 和 ROOM_STATE 同结构，players 是数组
var race_id := 0
var go_time := 0.0             # 本地时钟上 GO 的时刻
var end_time := 0.0
var end_reason := ""           # 会话结束原因（取走一次）
var rtt_ms := 0.0
var browsing := false
var rooms: Array = []          # 找到的房间
var log_on := false
var log_lines := PackedStringArray()
var recv_count := 0
var guard: Guard               # 本机自检（子节点）

# 安全 / 反作弊
var ac := AntiCheat.new()      # 房主：判定每个客户端（槽 0 = 自查自己的车）
var cac := AntiCheat.new()     # 客户端：检查收到的每辆车，只在名单 / 名牌上标记
var track_len := 0.0           # 赛道长 L_route（main 设，规格14 §1.12；自由驾驶 / 没加载完 = 0 → 不查进度和成绩）
var track_min := 0.0           # 最短合法路线 L_min（main 设；只给成绩下限用，0 = 按 track_len）
var mac_bad := 0               # MAC 不对丢掉的包（测试看）
var item_bad := 0              # 核对不过丢掉的道具事件（测试看）
var rain_gave := {}            # 槽 -> 道具雨最近一次发给他的（测试看：拿到马上用的道具账上会马上清空）
var viol_count := 0            # 房主：记过的违规条数（测试看：违规分每秒减 1，只看分数看不出中间有没有记过）
var cviol_count := 0           # 客户端：本机检查别人的车记过的违规条数（测试看）
var last_kick := {}            # 房主最近一次踢人 {slot, name, reason}
var notices: Array = []        # 要在界面上提示的文字（反作弊踢人等），main 取走
var notice_rev := 0            # 房主：notice 的版本号
var notice_seen := -1          # 客户端：提示过的 notice 版本号（刚加入时把已有的记为看过）
var self_flagged := false      # 房主自查发现自己的车数据异常（本局不计，关房间，规格13 §4.1）
const Rules = preload("res://scripts/room_rules.gd")
var roll_fn: Callable          # 房主抽道具：Items.draw_item（带测试用的 force_next）
# 房主开挂（规格13 §4）：房主自查 → 关房（_host_cheat_close）；客户端查房主 / 被踢在 HostWatch（host_watch.gd）
var watch: HostWatch           # 客户端查房主（§4.2）、被房主以反作弊原因踢出（§4.5）
var end_to_menu := false       # 这次会话结束后回主菜单（房主自查发现异常关了房间），main 取走
var last_relay_closed := ""    # 最近一次中转 CLOSED 的原因（测试看：举报关房 host_cheat）

# 房主
var peers := {}                # 槽 -> {ip, port, token, heard, car, car_t, cn, hn, key}
var dirty := false
var last_state := 0.0
var last_cars := 0.0
var phase_t := 0.0
var first_fin := 0.0
# 房主的道具账本（协议“道具”：拿到什么由房主决定，用道具要报给房主核对）
var held_by := {}              # 槽 -> 房主发给他、他还没用掉的道具（"" 没有）
var last_pick := {}            # "槽/箱" -> 房主收下这次捡箱子的时刻（同一个人 4.5 秒内不能再捡同一个箱子）
var uses := {}                 # 槽 -> {"nitro": t, "shield": t} 最近一次合法使用的时刻（核对第 59 字节）
var hazards := {}              # "owner/id" -> UE 位置：本局放下过的油渍 / 雷（核对 hit）
var last_give := {}            # 槽 -> [最近发给他的 give, 时刻]（他 REGIVE_S 秒内又来捡同一个箱子 = give 丢了，重发）
var backfilled := {}           # 槽 -> [道具, 时刻]：效果位先到时补记的 use（之后晚到的 use 不算违规）
var item_boxes: Array = []     # 本局 12 个道具箱的位置（UE 坐标，main 开跑时给）；空 = 不查“离箱子 < 12 米”
var n214: NetItems214          # v2.14 道具的房主账本和核对（顺手牵羊 / 恶作剧的宽限、反弹镜代发、粘弹引爆、活体道具箱），net_items214.gd
var _self_chk_t := 0.0
# 客户端
var host_ip := ""
var host_port := 0
var join_t := 0.0
var approval_until := 0.0
var join_requests: Dictionary = {}
var zipline_uses: Dictionary = {}
var zipline_exits: Dictionary = {}
var local_zipline_exit_pending := false
var last_join := 0.0
var last_heard := 0.0
var last_player := 0.0
var last_ping := 0.0
var player_dirty := false
var go_known := false
var seen_self := false
var cn := ""                   # 本次加入的随机数（16 位十六进制），和房主的 hn 一起算会话 key
var join_room := 0             # 要加入的房间号（会话 key 用）
var ses_key := PackedByteArray()
var my_pos := Vector3.ZERO     # 自己的车（UE 坐标；“加速”一项看附近有没有车用）
# 本地车
var last_car_send := 0.0
var car_seq := 0
var host_car := {}             # 房主自己的最新记录
# 找房间（客户端）/ 被找到（房主）：每 1.5 秒一轮广播 + 限速单播扫描
var bcast: Array = []          # [ip, port]
var sweep: Array = []          # 要逐个扫的地址（各网卡交错）
var sweep_port := 0            # 扫描发到哪个端口（客户端 47820，房主反向扫描 47830）
var manual: Array = []
var sweep_i := 0
var sweep_t := -100.0          # 上一轮扫完的时刻（隔 2 秒再从头扫）
var sweep_last := 0.0
var sweep_acc := 0.0
const SWEEP_RATE := 32.0       # 每秒最多扫多少个地址（见 _tick_targets）
var last_bcast := -100.0
var last_targets := -100.0
# 远端车
var tracks := {}
var _clock0 := 0.0
var _last_t := 0.0
# 道具事件（协议“道具 / ITEM 包”）：收到的去重后放进 item_in，由 Items 取走；发出的每个重发 3 次
var item_in: Array = []
var _item_seen := {}
var _item_out: Array = []       # [到期时刻, 原始负载, 发给谁（房主：≥1 = 只发这个槽、-1 = 所有客户端；客户端：房主）, 跳过的槽]
var _item_seq := 0
# 联网房间（经服务器中转）
const RELAY_IP := "relay"       # 中转模式下的“地址”：(RELAY_IP, peer 号)。peer 不是槽号，槽照旧由房主在 JOIN_RESULT 里分
var relay: RelayLink = null     # 到中转服务器的连接（列表界面 / 联网房间里才有）
var via_relay := false          # 当前会话（房主 / 客户端）走中转
var last_relay := false         # 最近一次会话 / 列表是联网房间（会话结束后回哪个列表）
var relay_browsing := false     # 在“联网房间”列表界面：每 2 秒 LIST
var relay_rooms: Array = []     # 列表：[{code, name, host, map, mode, laps, items, players, max, phase, lock}]
var relay_code := ""            # 当前房间号（房主建好 / 客户端加入后）
var relay_private := false      # 房主：私密房间（不出现在列表里）
var relay_error := ""           # 最近一次中转出错的提示（列表界面显示）
var _relay_list_t := -100.0
var _relay_want := ""           # 连上（WELCOME）后要做的事：open / join:房间号
var _relay_sent := ""           # 房主最近一次发给中转的 ROOM 摘要（JSON）
var _relay_idle_t := 0.0
var _relay_closing: Array = []  # 关闭中的旧连接：接着 poll 到 LEAVE / 关闭帧发完
# 随机效果（房间设置 chaos；房主决定什么时候、哪个效果、作用到谁，客户端只把作用到自己的加到自己车上 —— 那部分是 Chaos 节点）
static var chaos_every := 0.0   # 测试：--chaos-every=秒（0 = ChaosTable.EVERY）
static var chaos_delay_ms := -1 # 测试：--chaos-delay=毫秒（轮盘时间，-1 = ChaosTable.ROULETTE）
static var chaos_seq: Array = []  # 测试：--chaos-seq=id,...（按这个顺序出效果）
static var chaos_to := -1       # 测试：--chaos-to=槽（“一人 / 第一名 / 最后一名”都选他）
static var pad_state := 0        # 测试：ROOM_STATE 多带这么多字节的 _pad（relay_host 测试里设，看大包走 WebSocket）
var effects_in: Array = []      # 收到的效果（房主：自己抽的），main 取走交给 Chaos；多一个 "at" = 本地生效时刻
var _effect_seen := {}          # 客户端：按 n 去重
var _effect_out: Array = []     # 房主：[到期时刻, EFFECT, 生效时刻]（连发 3 次，间隔 100ms，delay 每次按剩余时间算）
var _chaos_n := 0
var _chaos_next_t := 0.0        # 房主：下次生效的时刻（本地时钟）；客户端：按 ROOM_STATE 的 chaos_next 换算
var _chaos_fired := 0.0         # 房主：已经抽好、发出去的那次的生效时刻
var _chaos_recent: Array = []   # 房主：最近抽过的（NO_REPEAT 个不再抽）
var _chaos_seq_i := 0
var relax_w := {}               # 槽 -> [[开始, 结束, 速度倍率, 空中, 传送到期, 允许的效果位], ...]（反作弊放宽窗口）
var fx_w := {}                  # 客户端：房主在 ROOM_STATE 的 fx 里给的放宽窗口（同上格式，规格13 §4.2 放宽信息兜底，HostWatch.on_fx）
# v2.13（规格13 §2.2）房主：烫手山芋的状态（每 check_s 秒查一次传递，到时发 bomb_boom）、道具雨发道具的时刻
var bomb := {}                  # {holder, prev, prev_until, act, end, next, hdist, cancel}；空 = 没有炸弹
var bomb_log: Array = []        # 发过的内部效果 [id, to, 时刻]（测试看）
var _rain_at := 0.0

func _init() -> void:
	_clock0 = now()
	local["plat"] = plat()
	watch = HostWatch.new(self)
	n214 = NetItems214.new(self)

func _ready() -> void:
	guard = Guard.new()
	guard.name = "Guard"
	add_child(guard)

static func now() -> float:
	return Time.get_ticks_usec() / 1000000.0

# 内容版本 a ≤ b（"2.13" ≤ "2.14"，按点分的整数逐段比）
static func version_le(a: String, b: String) -> bool:
	var pa := a.split(".")
	var pb := b.split(".")
	for i in maxi(pa.size(), pb.size()):
		var x := int(pa[i]) if i < pa.size() else 0
		var y := int(pb[i]) if i < pb.size() else 0
		if x != y:
			return x < y
	return true

static func plat() -> String:
	match OS.get_name():
		"iOS":
			return "ios"
		"Android":
			return "android"
		"macOS":
			return "mac"
		"Windows":
			return "win"
	return OS.get_name().to_lower()

func ms() -> int:
	return int((now() - _clock0) * 1000.0) & 0xFFFFFFFF

func active() -> bool:
	return role == Role.HOST or (role == Role.CLIENT and slot >= 0)

func joining() -> bool:
	return role == Role.CLIENT and slot < 0

func is_host() -> bool:
	return role == Role.HOST

func phase() -> String:
	return String(room.get("phase", "lobby"))

func take_end_reason() -> String:
	var r := end_reason
	end_reason = ""
	return r

func log_line(s: String) -> void:
	if log_on:
		var l := "%.3f %s" % [now() - _clock0, s]
		log_lines.append(l)
		print("[NET] " + s)

# ------------------------------------------------------------------ 端口 / 收发
func _open(host_port_wanted: bool) -> bool:
	_close()
	var base := BASE_PORT if host_port_wanted else CLIENT_PORT
	var tries := NUM_PORTS if host_port_wanted else NUM_PORTS + 1
	for i in tries:
		var s := PacketPeerUDP.new()
		s.set_broadcast_enabled(true)
		var want := base + i if i < NUM_PORTS else 0       # 客户端端口都占用：随机端口
		var err := s.bind(want, "0.0.0.0", 512 * 1024)
		if err == OK:
			sock = s
			port = s.get_local_port()
			log_line("socket bound port=%d host=%d" % [port, int(host_port_wanted)])
			return true
		s.close()
	return false

func _close() -> void:
	if sock != null:
		sock.close()
		sock = null
		port = 0

# 包头 8 字节 + 负载 + 8 字节 MAC（DISCOVER / ROOM 不带 MAC）
static func packet(type: int, payload: PackedByteArray, key: PackedByteArray) -> PackedByteArray:
	var b := PackedByteArray([65, 80, 88, 68, PROTO, type, 0, 0])
	b.append_array(payload)
	if type != DISCOVER and type != ROOM:
		b.append_array(Guard.mac8(key, b))
	return b

func _send(ip: String, p: int, type: int, payload: PackedByteArray, key := PackedByteArray()) -> void:
	if ip == RELAY_IP:
		# 联网房间：经中转发给 peer p。LEAVE 走 WebSocket，和后面的 KICK / 离开房间保持先后顺序
		if relay != null:
			if not relay.send_data(p, packet(type, payload, key), type == LEAVE) and payload.size() + 16 > relay.max_data:
				log_line("包太大，中转不收：type=%d %d 字节（上限 %d）" % [type, payload.size() + 16, relay.max_data])
		return
	if sock == null or ip == "":
		return
	sock.set_dest_address(ip, p)
	sock.put_packet(packet(type, payload, key))

func _send_json(ip: String, p: int, type: int, d: Dictionary, key := PackedByteArray()) -> void:
	_send(ip, p, type, JSON.stringify(d).to_utf8_buffer(), key)

# 房主 → 某个客户端（按他的会话 key 签；发给多个人的包每人各签一次）
func _send_peer(s: int, type: int, payload: PackedByteArray) -> void:
	if peers.has(s):
		var pe: Dictionary = peers[s]
		_send(String(pe["ip"]), int(pe["port"]), type, payload, pe["key"])

# 客户端 → 房主
func _send_host(type: int, payload: PackedByteArray) -> void:
	_send(host_ip, host_port, type, payload, ses_key)

# ------------------------------------------------------------------ 每帧
func _process(_dt: float) -> void:
	var t := now()
	var dt := clampf(t - _last_t, 0.0, 1.0) if _last_t > 0.0 else 0.0
	_last_t = t
	# 局域网会话 / 找局域网房间才开 UDP 端口（联网房间走中转）
	if sock == null and (browsing or (role != Role.NONE and not via_relay)):
		if not _open(role == Role.HOST) and role != Role.NONE:
			_end("无法打开网络端口")
	# 本机自检发现修改：房主关房（规格13 §4.1：LEAVE 带 reason host_cheat，客户端提示原因；客户端照常，PLAYER 带 tamper，房主会踢）
	if role == Role.HOST and Guard.tampered != "":
		_host_cheat_close(Referee.tamper_reason(), true)
		return
	_relay_tick(t)
	_receive()
	_pump_items(t)
	_pump_effects(t)
	if browsing:
		_tick_browse(t)
	if role == Role.HOST:
		_host_tick(t, dt)
	elif role == Role.CLIENT:
		_client_tick(t, dt)

func _receive() -> void:
	# 联网房间：中转转来的包，来源 = (RELAY_IP, peer 号)
	if relay != null:
		for d in relay.take_data():
			if via_relay:
				_on_packet(d[1], RELAY_IP, int(d[0]))
	# 局域网：每帧最多 1024 个，同一个来源最多 48 个（有人狂发也挤不掉别人的包；正常每人每帧 1–2 个）
	var n_rx := 0
	var per := {}
	while sock != null and sock.get_available_packet_count() > 0 and n_rx < 1024:
		n_rx += 1
		var pkt := sock.get_packet()
		var ip := sock.get_packet_ip()
		var p := sock.get_packet_port()
		var k := "%s:%d" % [ip, p]
		var c := int(per.get(k, 0)) + 1
		per[k] = c
		if c <= 48:
			_on_packet(pkt, ip, p)

func _on_packet(pkt: PackedByteArray, ip: String, p: int) -> void:
	if pkt.size() < 8 or pkt[0] != 65 or pkt[1] != 80 or pkt[2] != 88 or pkt[3] != 68 or pkt[4] != PROTO:
		return
	var type: int = pkt[5]
	if type == DISCOVER or type == ROOM:
		if ip != RELAY_IP:            # 中转里没有找房间这一步
			_handle(type, pkt.slice(8), ip, p, -1)
	elif pkt.size() >= 16:
		_verify(type, pkt, ip, p)

# 带 MAC 的包：找到该用的 key（JOIN / JOIN_RESULT 用 K0；房主按发送方找客户端的 Ks；客户端用自己的 Ks），对不上直接丢
func _verify(type: int, pkt: PackedByteArray, ip: String, p: int) -> void:
	var n := pkt.size()
	var pl := pkt.slice(8, n - 8)
	var key := PackedByteArray()
	var who := -1
	if type == JOIN or type == JOIN_RESULT:
		key = Guard.k0()
	elif role == Role.HOST:
		who = _peer_by_addr(ip, p)
		if who < 0 and (type == PLAYER or type == LEAVE):
			who = _peer_by_token(int(_json(pl).get("token", 0)))
		if who < 0:
			return                    # 不认识的发送方（比如已经离开的人多发的 LEAVE）：没有会话 key，直接丢
		key = peers[who]["key"]
	elif role == Role.CLIENT and ip == host_ip and p == host_port and not ses_key.is_empty():
		key = ses_key
	else:
		return
	if Guard.mac8(key, pkt.slice(0, n - 8)) != pkt.slice(n - 8):
		mac_bad += 1
		log_line("MAC 不对，丢掉 type=%d from %s:%d" % [type, ip, p])
		return
	# MAC 对了才算“收到了对方的包”
	if who >= 0:
		peers[who]["heard"] = now()
	elif role == Role.CLIENT and ip == host_ip and p == host_port:
		last_heard = now()
	_handle(type, pl, ip, p, who)

func _json(b: PackedByteArray) -> Dictionary:
	var v = JSON.parse_string(b.get_string_from_utf8())
	return v if v is Dictionary else {}

func _handle(type: int, pl: PackedByteArray, ip: String, p: int, who: int) -> void:
	var t := now()
	var from_host := role == Role.CLIENT and ip == host_ip and p == host_port
	match type:
		DISCOVER:
			if role == Role.HOST and _discover_ok(ip, p, t):
				_send_json(ip, p, ROOM, _summary())
		ROOM:
			if browsing:
				_on_room(_json(pl), ip, p)
		JOIN:
			if role == Role.HOST:
				_host_join(_json(pl), ip, p)
		JOIN_RESULT:
			# 房主有多块网卡时，回包的源地址由它的路由决定，不一定是我们发 JOIN 的那个地址（同一网段的有线 + 无线、docker 等虚拟网卡；
			# 协议“加入”）：还没加入时端口对就交给 _client_join_result，token、房间号都对上才认，并改用回包的地址
			if from_host or (role == Role.CLIENT and slot < 0 and not via_relay and host_ip != "" and p == host_port):
				_client_join_result(_json(pl), ip)
		PLAYER:
			if role == Role.HOST and who >= 0:
				_host_player(_json(pl), ip, p, who)
		ROOM_STATE:
			if from_host and slot >= 0:
				_client_state(_json(pl))
		LEAVE:
			if role == Role.HOST and who >= 0:
				log_line("leave slot=%d" % who)
				_remove(who)
			elif from_host:
				var j := _json(pl)
				if j.get("closed", false):
					# 房主自查发现异常关的房（规格13 §4.1）：带原因
					if String(j.get("reason", "")) == "zipline_speed":
						_end("检测到异常（速度异常），房间已关闭")
					elif String(j.get("reason", "")) == "host_cheat":
						_end("房主被反作弊检测到（%s），房间已关闭" % _clean_why(j.get("why", "")))
					else:
						_end("房主关闭了房间")
				elif j.get("kick", false):
					# 被房主以反作弊原因踢出、本机自检干净：提示可以换个房间（§4.5）
					_end(watch.kick_text(String(j.get("reason", "你已被移出房间"))))
		PING:
			if role == Role.HOST and who >= 0 and pl.size() >= 4:
				var b := StreamPeerBuffer.new()
				b.big_endian = false
				b.put_data(pl.slice(0, 4))
				b.put_u32(ms())
				_send_peer(who, PONG, b.data_array)
		PONG:
			if from_host and pl.size() >= 8:
				var b := StreamPeerBuffer.new()
				b.big_endian = false
				b.data_array = pl
				var sent := b.get_u32() / 1000.0 + _clock0
				var r := clampf((t - sent) * 1000.0, 0.0, 5000.0)
				rtt_ms = r if rtt_ms <= 0.0 else lerpf(rtt_ms, r, 0.25)
		ITEM:
			if role == Role.HOST and who >= 0:
				var j := _json(pl)
				if int(j.get("race", -1)) == race_id and (String(j.get("kind", "")) == "zip_eject" or _item_first(j)):
					_host_item(who, j, pl)
			elif from_host and slot >= 0:
				var j2 := _json(pl)
				if int(j2.get("race", -1)) == race_id and _item_first(j2):
					if String(j2.get("kind", "")) != "give" or int(j2.get("to", -1)) == slot:
						item_in.append(j2)
						_item_relax_rx(j2, t)
					watch.on_item(j2, t)
		EFFECT:
			if from_host and slot >= 0:
				_effect_rx(_json(pl), t)
		CAR:
			if role == Role.HOST and who >= 0 and pl.size() >= REC:
				_host_car(pl, who)
		CARS:
			if from_host and slot >= 0 and pl.size() >= 1:
				var n: int = pl[0]
				for i in n:
					if pl.size() < 1 + (i + 1) * REC:
						break
					var r := read_rec(pl.slice(1 + i * REC, 1 + (i + 1) * REC))
					if r.is_empty() or int(r["slot"]) == slot:
						continue
					if _add_remote(r, t):
						_client_check(r, t)

# ------------------------------------------------------------------ 车辆记录
static func write_rec(r: Dictionary) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.big_endian = false
	b.put_u8(int(r["slot"]))
	b.put_u8(int(r["flags"]))
	b.put_u16(int(r["seq"]) & 0xFFFF)
	b.put_u32(int(r["time"]) & 0xFFFFFFFF)
	var p: Vector3 = r["pos"]
	var f: Vector3 = r["fwd"]
	var u: Vector3 = r["up"]
	var v: Vector3 = r["vel"]
	for x in [p.x, p.y, p.z]:
		b.put_float(x)
	for x in [f.x, f.y, f.z, u.x, u.y, u.z]:
		b.put_16(clampi(roundi(x * 32767.0), -32767, 32767))
	for x in [v.x, v.y, v.z]:
		b.put_float(x)
	b.put_float(float(r["yaw"]))
	b.put_8(clampi(roundi(float(r["steer"]) * 2.0), -127, 127))
	b.put_u8(clampi(roundi(float(r["thr"]) * 255.0), 0, 255))
	b.put_u16(clampi(int(r["rpm"]), 0, 65535))
	b.put_8(clampi(int(r["gear"]), -127, 127))
	b.put_u8(clampi(int(r["lap"]), 0, 255))
	b.put_float(float(r["dist"]))
	b.put_u8(clampi(roundi(float(r["skid"]) * 255.0), 0, 255))
	b.put_u8(clampi(int(r.get("fx", 0)), 0, 255))
	return b.data_array

static func read_rec(d: PackedByteArray) -> Dictionary:
	if d.size() < REC:
		return {}
	var b := StreamPeerBuffer.new()
	b.big_endian = false
	b.data_array = d
	var r := {}
	r["slot"] = b.get_u8()
	r["flags"] = b.get_u8()
	r["seq"] = b.get_u16()
	r["time"] = b.get_u32()
	r["pos"] = Vector3(b.get_float(), b.get_float(), b.get_float())
	var f := Vector3(b.get_16(), b.get_16(), b.get_16()) / 32767.0
	var u := Vector3(b.get_16(), b.get_16(), b.get_16()) / 32767.0
	r["vel"] = Vector3(b.get_float(), b.get_float(), b.get_float())
	r["yaw"] = b.get_float()
	r["steer"] = b.get_8() * 0.5
	r["thr"] = b.get_u8() / 255.0
	r["rpm"] = b.get_u16()
	r["gear"] = b.get_8()
	r["lap"] = b.get_u8()
	r["dist"] = b.get_float()
	r["skid"] = b.get_u8() / 255.0
	r["fx"] = b.get_u8()
	# 数值检查（协议“车辆记录”）：不合格整条丢掉——不存、不转发、不判定。每个数有限；|pos| < 1e5 米；|v| < 1000 m/s
	# （随机效果“火箭引擎”是 ×6 极速，不能卡 300）；fwd、up 都不是零向量，且 |fwd·up| < 0.5
	if int(r["slot"]) >= MAX_PLAYERS or f.length_squared() < 0.25 or u.length_squared() < 0.25:
		return {}
	var pv: Vector3 = r["pos"]
	var vv: Vector3 = r["vel"]
	if not (pv.is_finite() and vv.is_finite() and is_finite(float(r["yaw"])) and is_finite(float(r["dist"]))):
		return {}
	if pv.length() >= REC_MAX_POS or vv.length() >= REC_MAX_VEL:
		return {}
	var fn := f.normalized()
	var un := u.normalized()
	if absf(fn.dot(un)) >= 0.5:
		return {}
	r["fwd"] = fn
	r["up"] = un
	return r

# UE 坐标（米）<-> Godot
static func to_g(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, v.y)

static func to_ue(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, v.y)

# ------------------------------------------------------------------ 网卡（协议“找房间 / 网卡顺序”）
static func _private(ip: String) -> bool:
	var p := ip.split(".")
	if p.size() != 4:
		return false
	var a := int(p[0])
	var b := int(p[1])
	return a == 10 or (a == 172 and b >= 16 and b <= 31) or (a == 192 and b == 168)

static func _ip_rank(ip: String) -> int:
	if ip.begins_with("192.168."):
		return 0
	if ip.begins_with("10."):
		return 1
	return 2

static func _virtual(nm: String) -> bool:
	var l := nm.to_lower()
	for k in VIRTUAL_NIC:
		if l.contains(String(k)):
			return true
	return false

static func _cellular(nm: String) -> bool:
	var l := nm.to_lower()
	for k in CELL_NIC:
		if l.contains(String(k)):
			return true
	return false

# [[IPv4, 网卡名], ...]：只要私有地址；蜂窝数据网卡不要；虚拟网卡 / VPN 排最后，其余按 192.168 → 10 → 172.16。
# 拿不到网卡列表（不是“都被过滤掉了”）才退回按地址排
static func nic_list() -> Array:
	var out: Array = []
	var seen := {}
	var itfs := IP.get_local_interfaces()
	for itf in itfs:
		var d: Dictionary = itf
		var nm := "%s %s" % [String(d.get("name", "")), String(d.get("friendly", ""))]
		if _cellular(nm):
			continue
		for a in d.get("addresses", []):
			var ip := String(a)
			if _private(ip) and not seen.has(ip):
				seen[ip] = true
				out.append([ip, nm, (10 if _virtual(nm) else 0) + _ip_rank(ip)])
	if itfs.is_empty():
		for a in IP.get_local_addresses():
			var ip2 := String(a)
			if _private(ip2) and not seen.has(ip2):
				seen[ip2] = true
				out.append([ip2, "", _ip_rank(ip2)])
	out.sort_custom(func(x, y): return int(x[2]) < int(y[2]))
	return out

static func local_ipv4() -> Array:
	var out: Array = []
	for n in nic_list():
		out.append(String(n[0]))
	return out

func local_address() -> String:
	var l := local_ipv4()
	var s: String = l[0] if l.size() > 0 else "127.0.0.1"
	if role == Role.HOST and port != BASE_PORT and port > 0:
		s += ":%d" % port
	return s

static func _interleave(lists: Array) -> Array:
	var out: Array = []
	var i := 0
	var more := true
	while more:
		more = false
		for l in lists:
			var a: Array = l
			if i < a.size():
				out.append(a[i])
				more = true
		i += 1
	return out

# 广播目标 + 扫描列表。客户端：DISCOVER 发到房主端口 47820–47827（+ 最近加入过的房主的 47820），扫描发到 47820；
# 房主：ROOM 发到客户端端口 47830–47837，反向扫描发到 47830。拿不到掩码按 /24
func _build_targets(host_mode: bool) -> void:
	var np := CLIENT_PORT if host_mode else BASE_PORT
	if np != sweep_port:
		sweep_port = np
		sweep_i = 0
		sweep_t = -100.0
	bcast.clear()
	var nics := nic_list()
	var seen := {}
	for k in NUM_PORTS:
		var pp := np + k
		# 127.0.0.1：同一台电脑开两个游戏（房主也发一份，同一台机器上不发 DISCOVER 的客户端才找得到）
		bcast.append(["255.255.255.255", pp])
		bcast.append(["127.0.0.1", pp])
		for n in nics:
			var q: PackedStringArray = String(n[0]).split(".")
			var bc := "%s.%s.%s.255" % [q[0], q[1], q[2]]
			if not seen.has("%s:%d" % [bc, pp]):
				seen["%s:%d" % [bc, pp]] = true
				bcast.append([bc, pp])
	if not host_mode:
		for ip in Save.recent_hosts:
			bcast.append([String(ip), BASE_PORT])
	var lists: Array = []
	var nets := {}
	for n in nics:
		var q2: PackedStringArray = String(n[0]).split(".")
		var pre := "%s.%s.%s." % [q2[0], q2[1], q2[2]]
		if nets.has(pre):
			continue
		nets[pre] = true
		var l: Array = []
		for h in range(1, 255):
			var ip3 := pre + str(h)
			if ip3 != String(n[0]):
				l.append(ip3)
		lists.append(l)
	sweep = _interleave(lists)
	sweep_i = mini(sweep_i, sweep.size())
	last_targets = now()

# 每 1.5 秒发一轮广播；另按每秒 SWEEP_RATE 个逐个单播扫描，扫完一轮隔 2 秒再从头。
# 不能快：发给不存在的地址时，包要在系统里等约 3 秒 ARP 超时才释放、一直占着套接字发送缓冲；
# 缓冲满了 Godot 的 put_packet 会原地空转等（CI 实测整个游戏每 3 秒卡 2.7 秒，安卓同样是 Linux 内核）
func _tick_targets(t: float, type: int, pl: PackedByteArray, extra: Array) -> void:
	if t - last_bcast >= 1.5:
		last_bcast = t
		for a in bcast + extra:
			_send(String(a[0]), int(a[1]), type, pl)
	if sweep_i >= sweep.size() and t - sweep_t >= 2.0 and not sweep.is_empty():
		sweep_i = 0
	sweep_acc = minf(sweep_acc + (t - sweep_last) * SWEEP_RATE, 4.0)
	sweep_last = t
	while sweep_acc >= 1.0 and sweep_i < sweep.size():
		_send(String(sweep[sweep_i]), sweep_port, type, pl)
		sweep_i += 1
		sweep_acc -= 1.0
		if sweep_i >= sweep.size():
			sweep_t = t

# ------------------------------------------------------------------ 找房间（客户端）
func start_browse() -> void:
	if relay_browsing:
		relay_stop_browse()
	last_relay = false
	browsing = true
	rooms.clear()
	last_targets = -100.0
	last_bcast = -100.0
	sweep_t = -100.0
	sweep_i = 0
	sweep_last = now()
	sweep_acc = 0.0
	if sock == null:
		_open(role == Role.HOST)

func stop_browse() -> void:
	browsing = false
	if role == Role.NONE:
		_close()

func add_manual(addr: String) -> bool:
	var a := addr.strip_edges()
	var ip := a
	var pp := BASE_PORT
	if a.contains(":"):
		ip = a.get_slice(":", 0)
		pp = int(a.get_slice(":", 1))
		if pp <= 0 or pp > 65535:
			return false
	if not ip.is_valid_ip_address() or ip.contains(":"):
		return false
	for m in manual:
		if m[0] == ip and m[1] == pp:
			return true
	manual.append([ip, pp])
	if not browsing:
		start_browse()
	last_bcast = -100.0
	return true

func _tick_browse(t: float) -> void:
	if sock == null:
		return
	if t - last_targets > 10.0 or sweep_port != BASE_PORT:
		_build_targets(false)
	_tick_targets(t, DISCOVER, JSON.stringify({"c": CONTENT}).to_utf8_buffer(), manual)
	# 不管是回 DISCOVER 的还是房主主动广播的 ROOM 都一样：6 秒没再收到就从列表里去掉
	rooms = rooms.filter(func(r): return t - float(r["seen"]) <= 6.0)

func _on_room(j: Dictionary, ip: String, p: int) -> void:
	var id := int(j.get("room", 0))
	if id == 0 or (role == Role.HOST and id == int(room.get("room", -1))):
		return
	var r = null
	for x in rooms:
		if int(x["room"]) == id:
			r = x
	if r == null:
		if rooms.size() >= MAX_ROOMS:
			return                    # 列表有上限（有人伪造一堆 ROOM 也撑不爆）
		r = {"room": id}
		rooms.append(r)
	if not r.has("ip") or not ip.begins_with("127."):
		r["ip"] = ip
		r["port"] = p
	for k in ["name", "host_name", "map", "mode", "phase", "plat", "c"]:
		r[k] = String(j.get(k, ""))
	r["items"] = bool(j.get("items", false))
	r["chaos"] = bool(j.get("chaos", false))
	r["players"] = int(j.get("players", 0))
	r["max"] = int(j.get("max", 8))
	r["seen"] = now()

# 房主回 DISCOVER 限速：同一个来源 0.5 秒一次，总共每秒最多 16 个。
# 伪造源地址的 DISCOVER 会让房主往不存在的地址发包，太多会卡在 ARP 上（put_packet 原地空转，见 _tick_targets）
var _disc_t := {}
var _disc_tokens := 16.0
var _disc_last := 0.0

func _discover_ok(ip: String, p: int, t: float) -> bool:
	_disc_tokens = minf(16.0, _disc_tokens + maxf(0.0, t - _disc_last) * 16.0)
	_disc_last = t
	var k := "%s:%d" % [ip, p]
	if _disc_tokens < 1.0 or t - float(_disc_t.get(k, -10.0)) < 0.5:
		return false
	_disc_tokens -= 1.0
	if _disc_t.size() > 256:
		_disc_t.clear()
	_disc_t[k] = t
	return true

# ------------------------------------------------------------------ 联网房间（经服务器中转，RelayLink）
var _relay_retry_t := 0.0
var _relay_closed_t := 0.0      # 客户端收到中转 CLOSED 的时刻：等 0.5 秒（带原因的 LAN LEAVE 可能走 UDP，稍晚到）再结束
var _relay_closed_why := ""

func _relay_link() -> RelayLink:
	if relay == null or relay.state == "dead" or relay.state == "closing":
		if relay != null:
			_relay_drop_link()
		relay = RelayLink.new()
		relay.start(String(local["name"]), String(local["plat"]), PROTO, CONTENT)
		_relay_idle_t = 0.0
		_relay_retry_t = now()
		log_line("relay connect %s" % relay.url)
	return relay

func _relay_drop_link() -> void:
	if relay != null:
		relay.close()
		if relay.state == "closing":
			_relay_closing.append(relay)
		relay = null
	relay_rooms = []

# 进“联网房间”列表：连服务器，每 2 秒 LIST 一次（不找局域网房间）
func relay_browse() -> void:
	stop_browse()
	relay_browsing = true
	last_relay = true
	relay_rooms = []
	_relay_list_t = -100.0
	_relay_link()

func relay_stop_browse() -> void:
	relay_browsing = false
	relay_rooms = []
	if not via_relay:
		_relay_drop_link()

# 会话结束后回到对应的列表（局域网 / 联网房间）
func browse_again() -> void:
	if last_relay:
		relay_browse()
	else:
		start_browse()

func relay_status_text() -> String:
	if relay == null:
		return relay_error if relay_error != "" else "没连上联网服务器"
	return relay.status_text()

func relay_rtt() -> float:
	return relay.rtt_ms if relay != null else 0.0

func _relay_tick(t: float) -> void:
	# 关闭中的旧连接：接着 poll 到 LEAVE / 关闭帧发完
	for i in range(_relay_closing.size() - 1, -1, -1):
		var c: RelayLink = _relay_closing[i]
		c.poll()
		if c.state == "dead":
			_relay_closing.remove_at(i)
	if relay == null:
		# 列表界面上断了：每 5 秒重连一次
		if relay_browsing and t - _relay_retry_t > 5.0:
			_relay_link()
		return
	relay.poll()
	for e in relay.take_events():
		_relay_event(String(e[0]), e[1], t)
		if relay == null:
			return
	if _relay_closed_t > 0.0 and t - _relay_closed_t > 0.5:
		var why := _relay_closed_why
		_relay_closed_t = 0.0
		if via_relay and role == Role.CLIENT:
			match why:
				"kicked":
					_end("你已被移出房间")
				"host_left":
					_end("房主关闭了房间")
				"host_timeout":
					_end("房主掉线了，房间已关闭")
				_:
					_end("房间已关闭")
	if relay == null:
		return
	# 列表界面：每 2 秒刷新一次
	if relay_browsing and relay.is_ready() and t - _relay_list_t >= 2.0:
		_relay_list_t = t
		relay.list_rooms()
	# 没人用的连接（不在列表界面、也不在联网房间里）5 秒后关掉
	if relay_browsing or (via_relay and role != Role.NONE):
		_relay_idle_t = 0.0
	elif _relay_idle_t <= 0.0:
		_relay_idle_t = t
	elif t - _relay_idle_t > 5.0:
		_relay_drop_link()

func _relay_event(k: String, d: Dictionary, t: float) -> void:
	match k:
		"welcome":
			relay_error = ""
			_relay_list_t = -100.0
			log_line("relay welcome udp=%d" % relay.udp_port)
			_relay_do_want()
		"resumed":
			log_line("relay resumed code=%s peer=%d" % [relay.code, relay.peer])
			_relay_reconcile(t)
			_relay_do_want()
		"dropped":
			log_line("relay dropped, resuming")
		"udp_ok":
			log_line("relay udp ok port=%d" % relay.udp_port)
		"gone":
			# 15 秒没续上 / 服务器重启：服务器已当你离开了房间
			log_line("relay session gone")
			if via_relay and role == Role.HOST and relay_code == "":
				_relay_want = "open"           # 建房的请求可能随断线丢了：新会话里重新发
			elif via_relay and role == Role.CLIENT and slot < 0:
				host_ip = ""                   # 加入还没完成：新会话里重新 JOIN 这个房间号
				join_t = t
				_relay_want = "join:" + relay_code
			elif via_relay and role != Role.NONE:
				_end("和联网服务器断开太久，已离开房间")
			_relay_do_want()
		"lost":
			log_line("relay lost")
			relay_error = "连不上联网服务器（检查网络后再试）"
			relay = null
			relay_rooms = []
			_relay_retry_t = t
			if via_relay and role != Role.NONE:
				_end(relay_error)
		"opened":
			if via_relay and role == Role.HOST:
				_relay_opened(String(d.get("code", "")))
			else:
				# 迟到的 OPENED（已经不在建房了：取消 / 离开 / 会话结束）：服务器那边我们是房主，离开（关掉这个房间）
				log_line("relay opened code=%s 但已经不建房了，离开" % String(d.get("code", "")))
				relay.leave_room()
		"joined":
			if via_relay and role == Role.CLIENT and slot < 0:
				_relay_joined(String(d.get("code", relay_code)), t)
			elif not (via_relay and role == Role.CLIENT):
				# 迟到的 JOINED（已经不加入了）：离开，免得在别人房间里留个“幽灵成员”
				log_line("relay joined code=%s 但已经不加入了，离开" % String(d.get("code", "")))
				relay.leave_room()
		"rooms":
			var out: Array = []
			var rs: Variant = d.get("rooms", [])
			if rs is Array:
				for r in rs:
					if r is Dictionary:
						out.append(r)
			relay_rooms = out
		"peer":
			# 有人离开（离开 / 超时 / 被踢）：立刻释放他的槽，不用等 8 秒
			if via_relay and role == Role.HOST and not bool(d.get("in", false)):
				var s := _peer_by_addr(RELAY_IP, RelayLink._int(d.get("peer"), -1))
				if s > 0:
					log_line("relay peer out slot=%d %s" % [s, String(d.get("why", ""))])
					_remove(s)
		"closed":
			var cwhy := String(d.get("why", ""))
			last_relay_closed = cwhy
			log_line("relay closed why=%s" % cwhy)
			# 同一连接复用时，OPENED / JOINED 之前的 CLOSED 属于上一间房。
			# 客机的 relay_code 是申请时填写的，收到 JOINED 才有 host_ip。
			if (role == Role.CLIENT and host_ip.is_empty()) or (role == Role.HOST and relay_code.is_empty()):
				return
			if via_relay and cwhy == "host_cheat" and role != Role.NONE:
				# 中转按多数玩家的举报关了房间（规格13 §4.4）
				if role == Role.CLIENT:
					_end("房主被多数玩家举报作弊，房间已关闭")
				else:
					_end("你被房间里的多数玩家举报作弊，房间已关闭")
			elif via_relay and role == Role.CLIENT:
				_relay_closed_why = cwhy
				_relay_closed_t = t
		"error":
			var e := String(d.get("e", ""))
			var op := RelayLink._int(d.get("op"), 0)
			log_line("relay error %s op=%d" % [e, op])
			if op == RelayLink.OPEN or op == RelayLink.JOIN:
				relay_error = RelayLink.error_text(e)
				if via_relay and role != Role.NONE:
					_end(relay_error)

func _relay_opened(code: String) -> void:
	relay_code = code
	_relay_sent = ""
	log_line("relay opened code=%s" % relay_code)
	_relay_room_sync()

func _relay_joined(code: String, t: float) -> void:
	_relay_closed_t = 0.0
	relay_code = code
	host_ip = RELAY_IP
	host_port = 0
	join_t = t
	approval_until = 0.0
	last_join = -100.0
	last_heard = t
	log_line("relay joined code=%s peer=%d" % [relay_code, relay.peer])

# 续上以后，核对服务器眼里我们在哪个房间（WELCOME 带的 code / peer）和本机想在哪：
# - 本机已经不在房间里（离开时连接正断着，LEAVE 没发出去 / 发了没到），服务器还当我们在 → 补发 LEAVE，不留“幽灵成员”；
# - 建房 / 加入的回包（OPENED / JOINED）随断线丢了，但服务器已经办了 → 照收到处理；
# - 本机以为还在、服务器说不在了 → 服务器会补发 CLOSED / PEER，照那个处理
func _relay_reconcile(t: float) -> void:
	var sc := relay.code
	if sc == "":
		return
	if via_relay and role == Role.HOST:
		if relay_code == "" and relay.peer == 0:
			_relay_want = ""
			_relay_opened(sc)
			return
		if relay_code == sc:
			return
	elif via_relay and role == Role.CLIENT and relay_code == sc:
		if slot < 0 and host_ip == "":
			_relay_want = ""
			_relay_joined(sc, t)
		return
	relay._count("leave_late")
	log_line("relay 服务器还当我们在房间 %s（离开时连接断着，LEAVE 没发出去），补发 LEAVE" % sc)
	relay.leave_room()

func _relay_do_want() -> void:
	if relay == null or not relay.is_ready():
		return
	var w := _relay_want
	_relay_want = ""
	if w == "open" and via_relay and role == Role.HOST:
		relay.open_room(_relay_info(true))
	elif w.begins_with("join:") and via_relay and role == Role.CLIENT:
		relay.join_room(w.substr(5))

# 中转列表里的摘要。竞速从加载到结算都锁上（中转拒绝新加入），回大厅解锁；自由驾驶不锁
func _relay_info(full: bool) -> Dictionary:
	var ph := phase()
	var d := {"phase": ph, "lock": false, "map": String(room.get("map", "")), "mode": String(room.get("mode", "")),
		"items": bool(room.get("items", false)), "chaos": bool(room.get("chaos", false))}
	d["laps"] = int(room.get("laps", 3))
	if full:
		d["name"] = String(room.get("name", ""))
		d["max"] = MAX_PLAYERS
		d["private"] = relay_private
	return d

func _relay_room_sync() -> void:
	if relay == null or relay_code == "" or not relay.is_ready():
		return
	var d := _relay_info(false)
	var s := JSON.stringify(d)
	if s != _relay_sent:
		_relay_sent = s
		relay.room_info(d)
		log_line("relay room %s" % s)

# ------------------------------------------------------------------ 房主
func host(room_name: String, map_id: String, mode: String, weather: int, items := true, chaos := false) -> bool:
	leave()
	if Guard.tampered != "":
		end_reason = Guard.TAMPER_TEXT
		return false
	_relay_drop_link()
	role = Role.HOST
	if not _open(true):
		role = Role.NONE
		end_reason = "无法打开网络端口 47820–47827"
		return false
	last_relay = false
	_host_init(room_name, map_id, mode, weather, items, chaos)
	log_line("host room map=%s mode=%s port=%d chaos=%s" % [map_id, room["mode"], port, str(chaos)])
	return true

# 建联网房间：房间状态和局域网一样，连上中转后 OPEN，拿到房间号（relay_code）别人才能加入
func relay_host(room_name: String, map_id: String, mode: String, weather: int, items := true, priv := false, chaos := false) -> bool:
	leave()
	if Guard.tampered != "":
		end_reason = Guard.TAMPER_TEXT
		return false
	stop_browse()
	role = Role.HOST
	via_relay = true
	last_relay = true
	relay_private = priv
	relay_code = ""
	relay_error = ""
	_relay_sent = ""
	_host_init(room_name, map_id, mode, weather, items, chaos)
	var l := _relay_link()
	_relay_want = "open"
	if l.is_ready():
		_relay_do_want()
	log_line("relay host map=%s mode=%s private=%s" % [map_id, room["mode"], str(priv)])
	return true

func _host_init(room_name: String, map_id: String, mode: String, weather: int, items: bool, chaos: bool) -> void:
	var t := now()
	var free := mode == "free" or map_id == "TrainingPark"
	room = {"room": (randi() & 0x7FFFFFFF) | 1, "rev": 1, "race": 0, "name": room_name if room_name != "" else "%s 的房间" % local["name"],
		"map": map_id, "mode": "free" if free else "race", "laps": 3, "weather": clampi(weather, 0, 2), "items": items, "chaos": chaos, "boundary_lock": false, "zipline_glitch": true, "phase": "lobby", "go_ms": 0, "end_ms": -1, "max": MAX_PLAYERS, "players": []}
	_item_seen.clear()
	_item_out.clear()
	item_in.clear()
	browsing = false
	race_id = 0
	slot = 0
	token = randi() | 1
	peers.clear()
	tracks.clear()
	host_car = {}
	var sf := ac.skip_finish
	ac = AntiCheat.new()
	ac.skip_finish = sf
	_reset_item_book()
	notice_rev = 0
	self_flagged = false
	last_kick = {}
	last_targets = -100.0
	last_bcast = -100.0
	phase_t = t
	dirty = true
	_host_sync_self()

func _touch() -> void:
	room["rev"] = int(room.get("rev", 0)) + 1
	dirty = true

func _player(s: int) -> Dictionary:
	for p in room.get("players", []):
		if int(p["slot"]) == s:
			return p
	return {}

func _host_sync_self() -> void:
	var me := _player(0)
	if me.is_empty():
		me = {"slot": 0, "ping": 0, "rank": 0, "dnf": false, "flag": 0}
		room["players"].append(me)
	var ch := false
	for k in ["name", "car", "paint", "kit", "plat", "ready", "loaded", "finish_ms", "best_ms", "drift"]:
		if k == "car" and phase() != "lobby" and rules().car != "":
			continue
		if me.get(k) != local[k]:
			me[k] = local[k]
			ch = true
	var tune: Array = local.tune if me.car == local.car else CarTune.STOCK
	if me.get("tune", CarTune.STOCK) != tune:
		me.tune = tune
		ch = true
	if ch:
		_touch()

func host_config(map_id: String, mode: String, weather: int, items := -1, chaos := -1) -> void:
	if role != Role.HOST or phase() != "lobby":
		return
	room["map"] = map_id
	room["mode"] = "free" if (mode == "free" or map_id == "TrainingPark") else "race"
	room["weather"] = clampi(weather, 0, 2)
	if items >= 0:
		room["items"] = items == 1
	if chaos >= 0:
		room["chaos"] = chaos == 1
	_touch()

# 这一局有没有道具：竞速且房主开了道具
func items_on() -> bool:
	return active() and String(room.get("mode", "")) == "race" and bool(room.get("items", false))

func _racing() -> bool:
	return String(room.get("mode", "")) == "race" and phase() == "race"

func rules() -> Dictionary:
	return room.get("rules", Rules.DEFAULT)

func host_change_rule(index: int, step: int) -> String:
	if not is_host() or phase() != "lobby" or abs(step) != 1:
		return "只能由房主在大厅设置"
	for peer in peers.values():
		if index == Rules.PRANK_PRESET and not peer.get("prank_v1", false):
			return "有车手需要更新游戏才能使用整蛊赛"
		if not peer.get("rules_v1", false):
			return "有车手需要更新游戏才能使用高级规则"
	var error := Rules.change(room, index, step)
	if error.is_empty():
		_touch()
	return error

func host_start() -> bool:
	if role != Role.HOST or phase() != "lobby":
		return false
	race_id += 1
	room["race"] = race_id
	var config := rules()
	if config.sky == 1:
		room.weather = randi_range(0, 2)
	for p in room["players"]:
		if config.car != "":
			p.car = Rules.assign_car(config.car)
			p.erase("tune")
		p["finish_ms"] = -1
		p["best_ms"] = -1
		p["drift"] = 0
		p["rank"] = 0
		p["dnf"] = false
	for s in peers:
		peers[s]["car"] = {}
	clear_result()
	_item_seen.clear()
	item_in.clear()
	_item_out.clear()
	_reset_item_book()
	ac.reset_checks()
	_chaos_reset()
	_set_phase("loading")
	return true

func host_return_lobby() -> void:
	if role == Role.HOST and phase() != "lobby":
		_set_phase("lobby")

func _set_phase(ph: String) -> void:
	var t := now()
	log_line("phase %s -> %s" % [phase(), ph])
	room["phase"] = ph
	phase_t = t
	match ph:
		"countdown":
			go_time = t + 4.0
		"free":
			go_time = t
		"results":
			_ranks()
			end_time = 0.0
			_chaos_next_t = 0.0          # 结算时效果全部结束（各人的 Chaos 节点看到阶段变化自己清），不再出新的
			_effect_out.clear()
		"lobby", "loading":
			for p in room["players"]:
				p.erase("spectator")
				p["loaded"] = ""
			local["loaded"] = ""
			zipline_uses.clear()
			go_time = 0.0
			end_time = 0.0
			first_fin = 0.0
			ac.reset_checks()
			last_targets = -100.0
			_chaos_reset()
	_touch()

func _car_of(s: int) -> Dictionary:
	if s == 0:
		return host_car
	return peers[s]["car"] if peers.has(s) else {}

func _ranks() -> void:
	var arr: Array = room["players"].filter(func(p): return not bool(p.get("spectator", false)))
	arr.sort_custom(func(a, b):
		var fa: bool = int(a["finish_ms"]) >= 0
		var fb: bool = int(b["finish_ms"]) >= 0
		if fa != fb:
			return fa
		if fa:
			return int(a["finish_ms"]) < int(b["finish_ms"])
		var ca := _car_of(int(a["slot"]))
		var cb := _car_of(int(b["slot"]))
		return float(ca.get("dist", -1e9)) > float(cb.get("dist", -1e9)))
	for i in arr.size():
		arr[i]["rank"] = i + 1
		arr[i]["dnf"] = phase() == "results" and int(arr[i]["finish_ms"]) < 0

func _host_tick(t: float, dt: float) -> void:
	if _tick_zipline_exits(t):
		return
	for key in join_requests.keys():
		if t - float(join_requests[key]["heard"]) > 4.0:
			join_requests.erase(key)
	_host_sync_self()
	_chaos_tick(t)
	# 违规分每秒减 1；ROOM_STATE 里每人的 flag 跟着变
	ac.decay(dt)
	for p in room["players"]:
		var fl := int(ac.get_score(int(p["slot"])))
		if int(p.get("flag", 0)) != fl:
			p["flag"] = fl
			_touch()
	for s in peers.keys():
		var p := _player(s)
		var ld: bool = phase() == "loading" or (phase() != "lobby" and String(p.get("loaded", "")) != String(room["map"]))
		if t - float(peers[s]["heard"]) > (30.0 if ld else 8.0):
			log_line("timeout slot=%d" % s)
			# 联网房间：也让中转把他从房间里去掉（不封），不然中转那边还挂着这个人（切后台的人回来后成了“幽灵成员”）
			if relay != null and String(peers[s]["ip"]) == RELAY_IP:
				relay.kick(int(peers[s]["port"]))
			_remove(s)
	match phase():
		"loading":
			var all := true
			for p in room["players"]:
				all = all and (bool(p.get("spectator", false)) or String(p["loaded"]) == String(room["map"]))
			if all:
				_set_phase("countdown" if room["mode"] == "race" else "free")
			elif t - phase_t > 40.0:
				for p in room["players"].duplicate():
					if int(p["slot"]) != 0 and not bool(p.get("spectator", false)) and String(p["loaded"]) != String(room["map"]):
						_kick(int(p["slot"]), "加载地图超时")
		"countdown":
			if t >= go_time:
				_set_phase("race")
		"race":
			var done := 0
			for p in room["players"]:
				if not bool(p.get("spectator", false)) and int(p["finish_ms"]) >= 0:
					done += 1
			if done > 0 and first_fin <= 0.0:
				first_fin = t
				end_time = t + 60.0
				_touch()
			_ranks()
			if done == active_racers() or (end_time > 0.0 and t >= end_time):
				_set_phase("results")
	# 房间在 lobby / free 时主动广播 ROOM + 反向扫描（其余阶段不扫，比赛中不占带宽）；联网房间改为更新中转列表里的摘要
	var ph := phase()
	if via_relay:
		_relay_room_sync()
	elif (ph == "lobby" or ph == "free") and sock != null:
		if t - last_targets > 10.0 or sweep_port != CLIENT_PORT:
			_build_targets(true)
		_tick_targets(t, ROOM, JSON.stringify(_summary()).to_utf8_buffer(), [])
	if dirty or t - last_state >= 0.5:
		_host_send_state(t)
	if t - last_cars >= 1.0 / 30.0:
		_host_send_cars(t)

func _state_json(t: float) -> Dictionary:
	var d := room.duplicate(true)
	var ph := phase()
	var g := 0
	if ph == "countdown":
		g = maxi(0, roundi((go_time - t) * 1000.0))
	elif ph == "race" or ph == "free":
		g = -roundi((t - go_time) * 1000.0)
	d["go_ms"] = g
	d["end_ms"] = maxi(0, roundi((end_time - t) * 1000.0)) if end_time > 0.0 else -1
	d["chaos_next"] = roundi((_chaos_next_t - t) * 1000.0) if _chaos_next_t > 0.0 and _chaos_next_t >= t else -1
	# 还没结束的放宽窗口（随机效果的、道具的，含房主自己和每个客户端）：客户端 EFFECT / use 全丢了也能按它放宽、退分（规格13 §4.2）
	d["fx"] = HostWatch.fx_encode(relax_w, t)
	if pad_state > 0:
		d["_pad"] = "x".repeat(pad_state)    # 测试：撑大 ROOM_STATE（模拟 5–8 人房间；经中转 > 1200 字节要走 WebSocket），收的人忽略这个键
	return d

func _host_send_state(t: float) -> void:
	var raw := JSON.stringify(_state_json(t)).to_utf8_buffer()
	for s in peers:
		_send_peer(s, ROOM_STATE, raw)
	last_state = t
	dirty = false

func _host_send_cars(t: float) -> void:
	last_cars = t
	var body := PackedByteArray()
	var n := 0
	if not host_car.is_empty() and t - float(host_car.get("_t", 0.0)) < 2.0:
		body.append_array(write_rec(host_car))
		n += 1
	for s in peers:
		var c: Dictionary = peers[s]["car"]
		if not c.is_empty() and t - float(peers[s]["car_t"]) < 2.0:
			body.append_array(write_rec(c))
			n += 1
	if n == 0:
		return
	var pl := PackedByteArray([n])
	pl.append_array(body)
	for s in peers:
		_send_peer(s, CARS, pl)

func _peer_by_addr(ip: String, p: int) -> int:
	for s in peers:
		if peers[s]["ip"] == ip and int(peers[s]["port"]) == p:
			return s
	return -1

func _peer_by_token(tok: int) -> int:
	for s in peers:
		if int(peers[s]["token"]) == tok:
			return s
	return -1

func _remove(s: int) -> void:
	zipline_uses.erase(s)
	zipline_exits.erase(s)
	peers.erase(s)
	tracks.erase(s)
	ac.drop(s)
	held_by.erase(s)
	uses.erase(s)
	last_give.erase(s)
	backfilled.erase(s)
	var arr: Array = room["players"]
	for i in range(arr.size() - 1, -1, -1):
		if int(arr[i]["slot"]) == s:
			arr.remove_at(i)
	_touch()

func _kick(s: int, why: String, anti := false, disconnect_relay := true) -> void:
	var nm := String(_player(s).get("name", "玩家"))
	if peers.has(s):
		for _k in 3:
			_send_peer(s, LEAVE, JSON.stringify({"kick": true, "reason": why}).to_utf8_buffer())
		# 联网房间：LEAVE 走 WebSocket 先到，再让中转把他断开
		if disconnect_relay and relay != null and String(peers[s]["ip"]) == RELAY_IP:
			relay.kick(int(peers[s]["port"]))
	log_line("kick slot=%d %s" % [s, why])
	last_kick = {"slot": s, "name": nm, "reason": why}
	_remove(s)
	if anti:
		_notice("%s 因反作弊检测被移出（%s）" % [nm, why.trim_prefix("反作弊：")])

# 房主：写进 ROOM_STATE 的 notice（客户端按 rev 只提示一次），本机也提示
func _notice(text: String) -> void:
	notice_rev += 1
	room["notice"] = {"text": text, "rev": notice_rev}
	notices.append(text)
	_touch()

func _summary() -> Dictionary:
	return {"room": room["room"], "name": room["name"], "host_name": local["name"], "map": room["map"], "mode": room["mode"], "laps": int(room.get("laps", 3)),
		"phase": phase(), "players": room["players"].size(), "max": MAX_PLAYERS, "c": CONTENT, "port": port, "plat": local["plat"], "items": bool(room.get("items", false)), "chaos": bool(room.get("chaos", false))}

func active_racers() -> int:
	var players: Array = room.get("players", [])
	return players.filter(func(p): return not bool(p.get("spectator", false))).size()

func spectating_round() -> bool:
	return active() and bool(_player(slot).get("spectator", false))

func set_boundary_lock(on: bool) -> void:
	if is_host() and phase() == "lobby":
		room["boundary_lock"] = on
		_touch()

func pending_join() -> String:
	if not is_host():
		return ""
	for entry in join_requests.values():
		if not bool(entry.get("refused", false)) and now() - float(entry["heard"]) <= 4.0:
			return _clean(String(entry["j"].get("name", "")))
	return ""

func resolve_join(accept: bool) -> void:
	if not is_host():
		return
	for key in join_requests.keys():
		var req: Dictionary = join_requests[key]
		if bool(req.get("refused", false)) or now() - float(req["heard"]) > 4.0:
			continue
		if accept:
			join_requests.erase(key)
		else:
			req["refused"] = true
		_host_join(req["j"], req["ip"], req["port"], accept)
		return

func _host_join(j: Dictionary, ip: String, p: int, approved := false) -> void:
	if j.is_empty():
		return
	var t := now()
	var tok := int(j.get("token", 0))
	var cv: Variant = j.get("cn", "")
	var c := String(cv) if cv is String else ""
	if c == "" or c.length() > 64:
		return                       # 没有 cn 算不出会话 key（v1 客户端 / 坏包）
	# 重复 JOIN（JOIN_RESULT 丢了在重发）：token 和 cn 都对上才回同一个槽、同一个 hn（只对上 token 的不认：别人照抄不走他的槽）
	for s in peers:
		if int(peers[s]["token"]) == tok:
			if String(peers[s]["cn"]) != c:
				log_line("JOIN token 对上但 cn 不对，不理 %s:%d" % [ip, p])
				return
			peers[s]["ip"] = ip
			peers[s]["port"] = p
			peers[s]["heard"] = t
			_send_json(ip, p, JOIN_RESULT, {"ok": true, "slot": s, "token": tok, "hn": peers[s]["hn"], "room": room["room"]}, Guard.k0())
			return
	var why := ""
	if String(j.get("c", "")) != CONTENT:
		why = "version"
	elif room["players"].size() >= MAX_PLAYERS:
		why = "full"
	elif rules().prank and not bool(j.get("prank_v1", false)):
		why = "rules"
	elif (int(room.laps) != 3 or room.has("rules")) and not bool(j.get("rules_v1", false)):
		why = "rules"
	elif bool(room.get("boundary_lock", false)) and not bool(j.get("boundary_lock_v1", false)):
		why = "boundary_lock"
	var request_key := "%d/%s/%s/%d" % [tok, c, ip, p]
	if why == "" and bool(join_requests.get(request_key, {}).get("refused", false)):
		why = "approval_refused"
	if why == "" and not approved and (join_requests.has(request_key) or phase() != "lobby"):
		if not bool(j.get("join_approval_v1", false)):
			why = "racing"
		elif join_requests.size() >= MAX_PLAYERS and not join_requests.has(request_key):
			why = "approval_busy"
		else:
			join_requests[request_key] = {"j": j, "ip": ip, "port": p, "heard": t}
			_send_json(ip, p, JOIN_RESULT, {"ok": false, "reason": "approval_pending", "token": tok}, Guard.k0())
			return
	if why != "":
		_send_json(ip, p, JOIN_RESULT, {"ok": false, "reason": why, "token": tok}, Guard.k0())
		log_line("reject %s:%d %s" % [ip, p, why])
		return
	var s := 1
	while not _player(s).is_empty():
		s += 1
	var hn := Guard.rand_hex64()
	peers[s] = {"ip": ip, "port": p, "token": tok, "heard": t, "car": {}, "car_t": 0.0, "cn": c, "hn": hn, "key": Guard.session_key(int(room["room"]), c, hn)}
	peers[s]["prank_v1"] = bool(j.get("prank_v1", false))
	peers[s]["rules_v1"] = bool(j.get("rules_v1", false))
	var car_id := String(j.get("car", "HeroCar"))
	var spectator: bool = room["mode"] == "race" and phase() != "lobby"
	if not spectator and phase() != "lobby" and rules().car != "":
		car_id = Rules.assign_car(rules().car)
	room["players"].append({"slot": s, "name": _clean(String(j.get("name", ""))), "car": car_id, "paint": int(j.get("paint", 0)), "kit": clampi(int(j.get("kit", 0)), 0, 1023),
		"plat": String(j.get("plat", "")), "ready": false, "loaded": "", "ping": 0, "finish_ms": -1, "best_ms": -1, "drift": 0, "rank": 0, "dnf": false, "flag": 0,
		"spectator": spectator})
	if car_id == j.get("car") and j.has("tune"):
		room.players[-1].tune = CarTune.from_network(j.tune, car_id)
	room["players"].sort_custom(func(a, b): return int(a["slot"]) < int(b["slot"]))
	# room：客户端核对（局域网：和 ROOM 摘要的房间号对不上 = 这个地址上换了一个房间）；中转模式没有 ROOM 摘要，客户端直接用它
	_send_json(ip, p, JOIN_RESULT, {"ok": true, "slot": s, "token": tok, "hn": hn, "room": room["room"]}, Guard.k0())
	log_line("join slot=%d from %s:%d" % [s, ip, p])
	_touch()

func _host_player(j: Dictionary, ip: String, p: int, s: int) -> void:
	if j.is_empty() or not peers.has(s):
		return
	peers[s]["ip"] = ip
	peers[s]["port"] = p
	# 客户端自检发现被修改：直接踢
	var tp := String(j.get("tamper", ""))
	if tp != "":
		_kick(s, "反作弊：客户端被修改（%s）" % tp.substr(0, 24), true)
		return
	var pl := _player(s)
	pl["ping"] = int(j.get("ping", pl.get("ping", 0)))
	var ch := false
	var can_set_car: bool = phase() == "lobby" or (pl.loaded == "" and int(j.get("race", -1)) == race_id and j.get("loaded") == room.map)
	for k in ["name", "car", "paint", "kit", "ready"]:
		if k == "car" and (not can_set_car or (phase() != "lobby" and rules().car != "")):
			continue
		if j.has(k):
			var v = _clean(String(j[k])) if k == "name" else j[k]
			if k == "paint":
				v = int(v)
			elif k == "kit":
				v = clampi(int(v), 0, 1023)
			if pl.get(k) != v:
				pl[k] = v
				ch = true
	if can_set_car:
		var tune := CarTune.from_network(j.get("tune"), pl.car) if j.get("car") == pl.car else CarTune.STOCK
		if pl.get("tune", CarTune.STOCK) != tune:
			pl.tune = tune
			ch = true
	if int(j.get("race", -1)) == race_id and phase() != "lobby":
		var ld := String(j.get("loaded", ""))
		if ld != pl["loaded"]:
			pl["loaded"] = ld
			ch = true
		if phase() == "race" and not bool(pl.get("spectator", false)):
			var fin := int(j.get("finish_ms", pl["finish_ms"]))
			if fin >= 0 and int(pl["finish_ms"]) < 0 and _finish_bad(s, fin):
				_kick(s, "反作弊：成绩不可能", true)
				return
			for k in ["finish_ms", "best_ms", "drift"]:
				var v := int(j.get(k, pl[k]))
				if v != int(pl[k]):
					pl[k] = v
					ch = true
	if ch:
		_touch()

# 成绩：物理上不可能（完成时间 < 圈数 × L_min ÷ (极速 × 1.12)，规格14 §1.12），或报冲线时他最近的进度不到 3 圈 × L_route − 300 米。不知道赛道长时不查
func _finish_bad(s: int, fin: int) -> bool:
	if track_len <= 0.0 or ac.skip_finish:
		return false
	var lmin := track_min if track_min > 0.0 else track_len
	var laps := float(room.get("laps", 3))
	return fin < laps * lmin / (_top_ms(s) * 1.12) * 1000.0 or ac.recent_dist(s, now()) < laps * track_len - 300.0

func _host_car(pl: PackedByteArray, s: int) -> void:
	if bool(_player(s).get("spectator", false)):
		return
	var r := read_rec(pl.slice(0, REC))
	if r.is_empty():
		return
	r["slot"] = s
	var t := now()
	var old: Dictionary = peers[s]["car"]
	if not old.is_empty() and not _seq_newer(int(r["seq"]), int(old["seq"])):
		return
	peers[s]["car"] = r
	peers[s]["car_t"] = t
	_add_remote(r, t)
	_check_car(s, r, t)

# 车型极速（m/s）：按这人的车型查车表，查不到按 400 km/h
func _top_ms(s: int) -> float:
	var driver := _player(s)
	var index := GameData.car_index(String(driver.get("car", "")))
	if index >= 0:
		return CarTune.value(driver.get("tune", CarTune.STOCK), CarTune.SPEED, GameData.cars[index].top) / 3.6
	return 400.0 / 3.6

# 房主：检查一条车辆记录（槽 0 = 自查自己的车，不查时钟），违规记分、到 20 踢人
func _check_car(s: int, r: Dictionary, t: float) -> void:
	n214.log_pos(s, r["pos"], t)                  # 后悔药的 q 核对用（规格14 §8.3）
	var others: Array = []
	if s != 0 and not host_car.is_empty():
		others.append(host_car["pos"])
	for k in peers:
		var c: Dictionary = peers[k]["car"]
		if k != s and not c.is_empty():
			others.append(c["pos"])
	_fx_backfill(s, r, t)
	var u: Dictionary = uses.get(s, {})
	for v in ac.check(s, r, t, _top_ms(s), track_len, _racing(), others, u, true, s != 0, _relax_for(s, t)):
		_violation(s, float(v[1]), String(v[0]))
		if s != 0 and not peers.has(s):
			return

# 房主：车辆记录带某个道具的效果位（氮气 / 护盾 / 超级氮气·牵引 / 无敌星 / 幽灵），而账本里他正拿着这个道具 → 他的 use 全丢了
# （突发丢包），补记一次 use（放宽窗口一起开），不算违规。之后才到的那个 use 不再算“手里没有这个道具”（见 _item_check）。
# 随机效果放宽覆盖的效果位（氮气雨、带火焰的火箭、全员护盾期间）来自效果本身，不能拿来补记：先去掉
func _fx_backfill(s: int, r: Dictionary, t: float) -> void:
	var have := String(held_by.get(s, ""))
	if have == "":
		return
	var bit := AntiCheat.item_bit(have)
	var fx := int(r.get("fx", 0)) & ~int(_relax_for(s, t).get("fx", 0))
	if bit == 0 or (fx & bit) == 0:
		return
	held_by[s] = ""
	if not uses.has(s):
		uses[s] = {}
	uses[s][have] = t
	backfilled[s] = [have, t]
	_item_relax_user(s, have, t)
	log_line("补记 use slot=%d %s（效果位先到，use 丢了）" % [s, have])

# 客户端：对收到的每辆车（含房主）跑同样的车辆检查，只记分（名单 / 名牌上标“⚠ 数据异常”），不处理
func _client_check(r: Dictionary, t: float) -> void:
	var s := int(r["slot"])
	var others: Array = [my_pos]
	for k in tracks:
		if int(k) == s:
			continue
		var sn: Array = tracks[k]["snaps"]
		if not sn.is_empty():
			var last: Dictionary = sn[-1]
			others.append(to_ue(last["pos"]))
	# 房主的车：整套检查（含效果位、时钟只在本机时钟正常时计分），记 host_flag，到 20 自动离开（规格13 §4.2，HostWatch）
	if s == 0:
		watch.check_host(r, t, others)
		return
	for v in cac.check(s, r, t, _top_ms(s), track_len, _racing(), others, {}, false, true, _relax_for(s, t)):
		cac.add(s, float(v[1]), String(v[0]), t)
		cviol_count += 1
		log_line("client flag slot=%d %s +%d" % [s, String(v[0]), int(v[1])])

func _violation(s: int, pts: float, reason: String) -> void:
	var t := now()
	var sc := ac.add(s, pts, reason, t)
	viol_count += 1
	log_line("violation slot=%d %s +%d -> %.0f" % [s, reason, int(pts), sc])
	if s == 0:
		if sc >= AntiCheat.KICK_AT:
			_self_flag(ac.top_reason(0, t))
		return
	if sc >= AntiCheat.KICK_AT and peers.has(s):
		_kick(s, "反作弊：" + ac.top_reason(s, t), true)

# 房主自查发现自己的车数据异常（违规分到 20 / 成绩不可能）：本局不计、关房间（规格13 §4.1）
func _self_flag(reason: String) -> void:
	if self_flagged:
		return
	self_flagged = true
	_host_cheat_close(reason, false)

# 房主自查发现异常 → 自动关房（规格13 §4.1）：对每个客户端发 LEAVE {"closed":true,"reason":"host_cheat","why":原因} 3 次，
# 联网房间同时离开中转的房间（中转关房）；房主自己提示“检测到异常（原因），房间已关闭”、回主菜单（end_to_menu）。
func _host_cheat_close(why: String, tamper: bool) -> void:
	if role != Role.HOST:
		return
	log_line("host_cheat close why=%s tamper=%s" % [why, str(tamper)])
	var pl := JSON.stringify({"closed": true, "reason": "host_cheat", "why": why}).to_utf8_buffer()
	for _k in 3:
		for s in peers:
			_send_peer(s, LEAVE, pl)
	if via_relay and relay != null:
		relay.leave_room()
	_end("检测到异常（%s），房间已关闭" % why)
	end_to_menu = true

# 名单 / 名牌上要不要标“⚠ 数据异常”
func flagged(s: int) -> bool:
	if role == Role.HOST:
		return ac.get_score(s) >= AntiCheat.FLAG_SHOW
	return cac.get_score(s) >= AntiCheat.FLAG_SHOW or int(_player(s).get("flag", 0)) >= int(AntiCheat.FLAG_SHOW)

static func _clean(s: String) -> String:
	var n := s.strip_edges().replace("\"", "")
	if n.length() > 16:
		n = n.substr(0, 16)
	return n if n != "" else "玩家"

# 房主发来的原因文字（关房的 why）：只要字符串，最多 24 个字
static func _clean_why(v: Variant) -> String:
	var s := String(v).strip_edges() if v is String else ""
	return s.substr(0, 24) if s != "" else "数据异常"

static func _seq_newer(a: int, b: int) -> bool:
	var d := (a - b) & 0xFFFF
	return d != 0 and d < 0x8000

# ------------------------------------------------------------------ 道具事件（协议“道具 / ITEM 包”）
func _reset_item_book() -> void:
	held_by.clear()
	last_pick.clear()
	uses.clear()
	hazards.clear()
	last_give.clear()
	backfilled.clear()
	item_boxes = []
	if n214 != null:
		n214.reset()

# main 开跑时给本局 12 个道具箱的位置（Godot 坐标，Items.box_points）
func set_item_boxes(pts: Array) -> void:
	item_boxes = []
	for p in pts:
		item_boxes.append(to_ue(p))

static func _vec(a) -> Vector3:
	if a is Array and a.size() >= 3:
		var v := Vector3(float(a[0]), float(a[1]), float(a[2]))
		if v.is_finite():
			return v
	return Vector3(INF, INF, INF)

# 发一个道具事件：自动填局号、槽、id。客户端发给房主（1 秒内发 5 次，ITEM_RESEND）；房主先按同一套规则核对自己的事件，
# 过了再发给客户端（pick / use 不发，give 只发给 to）。核对不过返回空字典
func send_item(kind: String, fields: Dictionary) -> Dictionary:
	if not active():
		return {}
	_item_seq += 1
	var me := maxi(0, slot)
	var j := {"race": race_id, "slot": me, "id": me * 16777216 + _item_seq, "kind": kind}
	j.merge(fields, true)
	# 打人的事件房主会填上 to 再回发给使用者一份（规格13 §1.1）：客户端不把自己发的记成“收到过”，回发的才收得下
	if not (role == Role.CLIENT and kind in Items.TARGET):
		_item_first(j)
	var raw := JSON.stringify(j).to_utf8_buffer()
	if role == Role.HOST:
		if not _host_item(0, j, raw):
			return {}
	else:
		_queue_item(raw, 0, -1)
		# 自己用的道具的放宽窗口也给自己开一份（本机自查自己的车用，规格13 §4.5；房主那边核对通过才开它自己的）
		_item_relax_user(me, String(j.get("item", "")) if kind == "use" else kind, now())
	if kind == "zip_eject":
		local_zipline_exit_pending = true
	log_line("item tx %s id=%d" % [kind, int(j["id"])])
	return j

func _queue_item(raw: PackedByteArray, to: int, skip: int) -> void:
	var t := now()
	for d in ITEM_RESEND:
		_item_out.append([t + float(d), raw, to, skip])
	_pump_items(t)

func _pump_items(t: float) -> void:
	if _item_out.is_empty():
		return
	var keep: Array = []
	for e in _item_out:
		if float(e[0]) > t:
			keep.append(e)
			continue
		var raw: PackedByteArray = e[1]
		if role == Role.HOST:
			var to := int(e[2])
			if to >= 1:
				_send_peer(to, ITEM, raw)
			else:
				for s in peers:
					if int(s) != int(e[3]):
						_send_peer(s, ITEM, raw)
		elif role == Role.CLIENT and slot >= 0:
			_send_host(ITEM, raw)
	_item_out = keep

func _item_first(j: Dictionary) -> bool:
	var key := "%d/%d/%d/%s" % [int(j.get("race", -1)), int(j.get("slot", -1)), int(j.get("id", 0)), String(j.get("kind", ""))]
	if _item_seen.has(key):
		return false
	_item_seen[key] = true
	return true

# 房主核对一个道具事件（v2.12 的规则 + 规格13 §1.3）：返回 "" = 通过，"skip" = 不处理也不算违规（不在比赛中 / 不认识的类型），
# 其他 = 核对不过的原因。事件的 kind 必须等于他手里的道具（账本）；p 三个数都有限、离他最新车辆记录水平 < 15 米；
# 要方向的 d 有限、水平长度 ≥ 0.1；沿赛道跑的另要 0 ≤ s < 1e6、|lat| ≤ 30、seed 是整数；use 要手里确实是这个自用道具（warp 另要在比赛中、没冲线）；
# hit 要这个油渍 / 雷 / 假道具箱 / 路障墙本局确实放过、吃它的人离它水平 < 20 米
func _item_check(s: int, j: Dictionary) -> String:
	var kind := String(j.get("kind", ""))
	n214.graced = ""
	if not (items_on() and phase() == "race"):
		return "skip"
	var known := kind in ["pick", "use", "hit", "give", "det", "reflect"] or (ItemTable.find(kind).has("id") and not (kind in Items.SELF))
	if not known:
		return "skip"
	if int(j.get("slot", -1)) != s:
		return "槽号不对"
	if kind == "give":
		return "客户端不能发 give"
	if kind == "det" or kind == "reflect":
		return n214.check_special(s, j)          # 规格14 §8.3：粘弹引爆、反弹镜
	var rec := _car_of(s)
	var have := String(held_by.get(s, ""))
	match kind:
		"pick":
			var bv: Variant = j.get("box")
			if not (bv is float or bv is int):
				return "箱子编号不对"
			var box := int(bv)
			if box < 0 or box > 11:
				return "箱子编号不对"
			if rec.is_empty():
				return "还没有车辆记录"
			# 账本里他还拿着上次发的道具，他却又来捡：那个 give 丢了（5 份全丢）。同一个箱子、离上次发 give 不到 REGIVE_S 秒 →
			# 重发同一个 give（同一个 id，收到过的会去重），不重新抽、不算违规；换了箱子（或同一个箱子已过 REGIVE_S 秒）→ 清账重抽：
			# 这次 pick 照下面几条正常核对，过了就重新抽、覆盖账本（_host_item），不算违规
			if have != "":
				var lg: Array = last_give.get(s, [])
				if not lg.is_empty() and int((lg[0] as Dictionary).get("box", -1)) == box and now() - float(lg[1]) <= REGIVE_S:
					return "regive"
			if (int(rec["flags"]) & F_GHOST) != 0:
				return "幽灵状态"
			if box < item_boxes.size():
				var bp: Vector3 = item_boxes[box]
				var rp: Vector3 = rec["pos"]
				if Vector2(rp.x - bp.x, rp.y - bp.y).length() >= 12.0:
					return "离箱子太远"
			if now() - float(last_pick.get("%d/%d" % [s, box], -1e9)) < 4.5 / float(Rules.REFRESH[rules().refresh]):
				return "这个箱子刚捡过"
			return ""
		"use":
			var it := String(j.get("item", ""))
			if not (it in Items.SELF):
				return "不能用 use 发这个道具"
			if have != it:
				# 效果位先到、已经补记过这次 use（_fx_backfill）：补记后 2 秒内晚到的 use 照收
				if backfilled.has(s) and String(backfilled[s][0]) == it and now() - float(backfilled[s][1]) <= 2.0:
					backfilled.erase(s)
				# 顺手牵羊 / 恶作剧的宽限（规格14 §8.1）：他是在收到偷 / 换之前就用掉了；恶作剧的竞态（4 秒内，三端一起修，见 NetItems214.prank_race_ok）
				elif not n214.grace_ok(s, it) and not n214.prank_race_ok(s, it, have):
					return "手里没有这个道具"
			# 按宽限 / 竞态照收的也照常核对：已冲线、后悔药的落点、滑索的终点（三端一致）
			if (it == "warp" or it in NetItems214.RACE_USE) and (int(_player(s).get("finish_ms", -1)) >= 0 or (not rec.is_empty() and (int(rec["flags"]) & F_FINISHED) != 0)):
				return "已经冲线"
			return n214.check_use(s, it, j, rec)          # 规格14 §8.3：后悔药的 q、滑索的终点
		"hit":
			# 这个油渍 / 雷 / 假道具箱 / 路障墙本局确实放下过（两个人同时吃掉同一个也照收），吃它的人离它不远
			var hk := "%d/%d" % [int(j.get("owner", -1)), int(j.get("target", 0))]
			if not hazards.has(hk):
				return "没有这个道具"
			var hp: Vector3 = hazards[hk]
			if rec.is_empty():
				return "还没有车辆记录"
			var rp2: Vector3 = rec["pos"]
			if Vector2(rp2.x - hp.x, rp2.y - hp.y).length() >= 20.0:
				return "离道具太远"
			return ""
	# 放在地上的 / 打人的 / 范围的 / 沿赛道跑的（顺手牵羊 / 恶作剧的宽限里的原道具照收，规格14 §8.1）
	if have != kind and not n214.grace_ok(s, kind) and not n214.prank_race_ok(s, kind, have):
		return "手里没有这个道具"
	var pp := _vec(j.get("p"))
	if not pp.is_finite():
		return "位置不对"
	if rec.is_empty():
		return "离车太远"
	var rp3: Vector3 = rec["pos"]
	# 15 米按规格；地上的（drop）按 max(15, back + 5) 米：牛群往后 25 米放（规格14 §8.2 42），别的 drop back ≤ 10 仍是 15 米
	#（LAN_PROTOCOL.md“v2.14 道具”，三端同一条：UE HostCheckItemEvent、Python 房主）
	var lim := 15.0
	if kind in Items.DROP:
		lim = maxf(lim, Items.pf(kind, "back", 0.0) + 5.0)
	if Vector2(pp.x - rp3.x, pp.y - rp3.y).length() >= lim:
		return "离车太远"
	if kind in Items.DIR_KINDS:
		var dd := _vec(j.get("d"))
		if not dd.is_finite() or Vector2(dd.x, dd.y).length() < 0.1:
			return "方向不对"
	if kind in Items.TRACK:
		var sv: Variant = j.get("s")
		var lv: Variant = j.get("lat")
		var dv: Variant = j.get("seed")
		if not ((sv is float or sv is int) and is_finite(float(sv)) and float(sv) >= 0.0 and float(sv) < 1e6):
			return "赛道位置不对"
		if not ((lv is float or lv is int) and is_finite(float(lv)) and absf(float(lv)) <= 30.0):
			return "横向位置不对"
		if not (dv is int or (dv is float and is_finite(float(dv)) and float(dv) == floorf(float(dv)))):
			return "种子不对"
	return n214.check_fields(kind, j)            # 规格14 §8.3：glove / fan 的 side、boomerang 的 v、cows 的 seed

# 房主处理槽 s 的道具事件（已去重、本局；s = 0 是房主自己的）：核对通过就记账 / 发道具 / 本机处理 / 转发，核对不过丢掉并记违规。
# 转发（规格13 §1.1）：use 发给使用者以外的所有人；打人的事件填上 to（按房主的实时名次），发给所有客户端（含使用者）、房主本机也按它处理；
# 其余（放在地上的 / 范围的 / 沿赛道跑的 / hit）发给发送者以外的所有人。pick 只给房主、give 只给本人
func _tick_zipline_exits(t: float) -> bool:
	for s in zipline_exits.keys():
		if t < float(zipline_exits[s]):
			continue
		zipline_exits.erase(s)
		if s == 0:
			var body := JSON.stringify({"closed": true, "reason": "zipline_speed"}).to_utf8_buffer()
			for peer in peers:
				for _attempt in 3:
					_send_peer(peer, LEAVE, body)
			_end("检测到异常（速度异常），房间已关闭")
			return true
		_kick(s, "反作弊：速度异常", false, false)
	return false

func _host_item(s: int, j: Dictionary, raw: PackedByteArray) -> bool:
	if bool(_player(s).get("spectator", false)):
		return false
	var kind := String(j.get("kind", ""))
	if kind == "zip_eject":
		var ref := int(j.get("ref", 0))
		if int(j.get("slot", -1)) == s and ref > 0 and ref == int(zipline_uses.get(s, 0)):
			zipline_uses.erase(s)
			if not zipline_exits.has(s):
				var delay := randf_range(10.0, 12.0)
				zipline_exits[s] = now() + delay
				log_line("zipline ejection slot=%d delay=%.2f" % [s, delay])
			return true
		return false
	var why := _item_check(s, j)
	if why == "skip":
		return false
	if why == "regive":
		var g0: Dictionary = last_give[s][0]
		log_line("regive slot=%d box=%d %s（give 可能丢了）" % [s, int(g0.get("box", -1)), String(g0.get("item", ""))])
		if s == 0:
			item_in.append(g0)
		else:
			_queue_item(JSON.stringify(g0).to_utf8_buffer(), s, -1)
		return true
	if why != "":
		item_bad += 1
		log_line("item bad slot=%d %s: %s" % [s, kind, why])
		_violation(s, 4.0, "道具异常")
		return false
	var t := now()
	if kind == "det":
		return n214.host_det(s, j, raw)
	if kind == "reflect":
		return n214.host_reflect(s, j, t)
	match kind:
		"pick":
			var box := int(j.get("box", 0))
			var n := active_racers()
			var rk := clampi(int(_player(s).get("rank", 1)), 1, maxi(1, n))
			var item := ""
			if roll_fn.is_valid():
				item = String(roll_fn.call(rk, n, s, box))
			else:
				item = Items.roll_item(rk, n, randf(), box, rules().weights)
			var old := String(held_by.get(s, ""))
			if old != "":
				log_line("reroll slot=%d 账本里的 %s 作废（give 丢了），换箱子 / 超过 %d 秒重抽 box=%d" % [s, old, int(REGIVE_S), box])
			held_by[s] = item
			last_pick["%d/%d" % [s, box]] = t
			_item_seq += 1
			var g := {"race": race_id, "slot": 0, "id": _item_seq, "kind": "give", "to": s, "box": box, "item": item}
			_item_first(g)
			last_give[s] = [g, t]
			log_line("give slot=%d box=%d %s" % [s, box, item])
			if s == 0:
				item_in.append(g)
			else:
				_queue_item(JSON.stringify(g).to_utf8_buffer(), s, -1)
			return true
		"use":
			var it := String(j.get("item", ""))
			if it == "zipline":
				zipline_uses[s] = int(j.get("id", 0)) if int(j.get("seed", 0)) == 1 else 0
			n214.held_clear(s, it)
			if not uses.has(s):
				uses[s] = {}
			uses[s][it] = t
			n214.on_use(s, it, t)
			_item_relax_user(s, it, t)
			log_line("use ok slot=%d %s" % [s, it])
			# v2.13：核对通过的 use 也转发给使用者以外的所有人（瞬移的闪光、弹簧、牵引光束要画；客户端按它开放宽窗口）
			if s != 0:
				item_in.append(j)
			_queue_item(raw, -1, s)
			return true
	if kind in Items.TARGET:
		n214.held_clear(s, kind)
		var to := _item_targets(s, String(ItemTable.find(kind).get("target", "")))
		var j2 := j.duplicate()
		if kind == "steal" or kind == "prank":
			to = n214.host_take(s, kind, to, j2, t)   # 规格14 §8.2 44 / 45：房主当场改账本
		j2["to"] = to
		_item_relax_user(s, kind, t)                 # 规格14 §8.3：打人分支也给使用者开 relax（鱼叉的弹射）
		_item_relax_victims(kind, to, t)
		n214.log_fwd(j2, t)
		log_line("item %s slot=%d to=%s" % [kind, s, str(to)])
		item_in.append(j2)
		_queue_item(JSON.stringify(j2).to_utf8_buffer(), -1, -1)
		return true
	# 放在地上的 / 范围的 / 沿赛道跑的 / hit：本机处理（房主自己的已经在 Items 里处理过），再转发给除发送者以外的所有客户端
	if kind != "hit":
		n214.held_clear(s, kind)
		_item_relax_user(s, kind, t)
	if kind in Items.HIT_KINDS:
		hazards["%d/%d" % [s, int(j.get("id", 0))]] = _vec(j.get("p"))
	if s != 0:
		item_in.append(j)
	_queue_item(raw, -1, s)
	return true

# 打人的事件的 to（规格13 §1.1）：房主按自己的实时名次（_ranks 每帧更新），只算还在比赛、没冲线的人。
# ahead1 = 名次刚好比使用者好一位的人；leader = 第一名（使用者自己就是第一名时为空）；ahead_all = 所有名次比使用者好的人；others = 除使用者外所有人
func _item_targets(s: int, mode: String) -> Array:
	var racers: Array = []
	for p in room.get("players", []):
		var sl := int(p["slot"])
		if bool(p.get("spectator", false)) or int(p.get("finish_ms", -1)) >= 0:
			continue
		var rec := _car_of(sl)
		if not rec.is_empty() and (int(rec["flags"]) & F_FINISHED) != 0:
			continue
		racers.append(sl)
	racers.sort_custom(func(a, b): return _rank_of(int(a)) < _rank_of(int(b)))
	var out: Array = []
	var i := racers.find(s)
	if i < 0:
		return out
	match mode:
		"ahead1":
			if i > 0:
				out.append(int(racers[i - 1]))
		"leader":
			if i > 0:
				out.append(int(racers[0]))
		"ahead_all":
			for k in i:
				out.append(int(racers[k]))
		"others":
			for x in racers:
				if int(x) != s:
					out.append(int(x))
		"ahead_item":
			# 顺手牵羊（规格14 §8.1）：名次比使用者好、离他最近、账本里拿着道具并且是 hold_s 秒以前发给他的那个人
			var hold := Items.pf("steal", "hold_s", 1.5)
			for k in range(i - 1, -1, -1):
				var c := int(racers[k])
				if String(held_by.get(c, "")) != "" and n214.held_old(c, hold):
					out.append(c)
					break
	return out

# 反作弊放宽（规格13 §1.4）：核对通过的 use / 事件带 relax 的，给使用者开 [现在 − 0.2 秒, 现在 + window_s]；
# 带 victim_relax 的（时光弹）给 to 里每个人开 [现在 − 0.2, 现在 + flight + window_s]，“传送”的 2 秒宽限从生效（现在 + flight）起算。
# 客户端收到房主转发的 use / 事件时也一样开（_item_relax_rx），检查别人的车时用
func _item_relax(slots: Array, rl: Dictionary, t0: float, t1: float, tp_until: float) -> void:
	var w := [t0, t1, float(rl.get("speed", 1.0)), bool(rl.get("air", false)), tp_until, 0]
	var now_t := now()
	for s in slots:
		var arr: Array = relax_w.get(int(s), [])
		arr = arr.filter(func(x): return float(x[1]) >= now_t - 1.0)
		arr.append(w)
		relax_w[int(s)] = arr

func _item_relax_user(s: int, it: String, t: float) -> void:
	var d := ItemTable.find(it)
	var rl: Dictionary = d.get("relax", {})
	if rl.is_empty():
		return
	var ws := float(rl.get("window_s", 0.0))
	var tp := t + ChaosTable.TELEPORT_GRACE if bool(rl.get("teleport", false)) else -1.0
	_item_relax([s], rl, t - 0.2, t + ws, tp)

func _item_relax_victims(kind: String, to: Array, t: float) -> void:
	var d := ItemTable.find(kind)
	var rl: Dictionary = d.get("victim_relax", {})
	if rl.is_empty() or to.is_empty():
		return
	var fl := float((d["p"] as Dictionary).get("flight", 0.0))
	var ws := float(rl.get("window_s", 0.0))
	var tp := t + fl + ChaosTable.TELEPORT_GRACE if bool(rl.get("teleport", false)) else -1.0
	_item_relax(to, rl, t - 0.2, t + fl + ws, tp)

# 客户端：收到房主转发的 use / 事件，按同样的规则开放宽窗口（检查别人的车时用）
func _item_relax_rx(j: Dictionary, t: float) -> void:
	var kind := String(j.get("kind", ""))
	if kind == "use":
		_item_relax_user(int(j.get("slot", -1)), String(j.get("item", "")), t)
	elif ItemTable.find(kind).has("id"):
		_item_relax_user(int(j.get("slot", -1)), kind, t)
		_item_relax_victims(kind, _effect_slots(j), t)

# ------------------------------------------------------------------ 随机效果（联机部分，tools/net/CHAOS_EFFECTS.md）
# 节奏：竞速从 GO 起、自由驾驶从进入自由驾驶起，每 EVERY 秒生效一次；房主在生效前 ROULETTE 秒抽好、发 EFFECT（连发 3 次、间隔 100ms），
# 大家先看轮盘再生效。房主自己也是玩家：本机直接按同一条处理（effects_in）。反作弊按效果表的“放宽”在窗口里调整检查（_relax_for）
func chaos_on() -> bool:
	return active() and bool(room.get("chaos", false))

# 离下次生效还有几秒（不在比赛中 / 没开 = -1）：HUD“下个效果 12”
func chaos_next_in() -> float:
	if not chaos_on() or _chaos_next_t <= 0.0:
		return -1.0
	return maxf(0.0, _chaos_next_t - now())

func _chaos_reset() -> void:
	_chaos_next_t = 0.0
	_chaos_fired = 0.0
	_chaos_n = 0
	_chaos_seq_i = 0
	_chaos_recent.clear()
	_effect_out.clear()
	_effect_seen.clear()
	effects_in.clear()
	relax_w.clear()
	fx_w.clear()
	bomb = {}
	_rain_at = 0.0
	if n214 != null:
		n214.box = {}

func _chaos_tick(t: float) -> void:
	var ph := phase()
	if not bool(room.get("chaos", false)) or not (ph == "race" or ph == "free") or go_time <= 0.0:
		_chaos_next_t = 0.0
		bomb = {}
		_rain_at = 0.0
		n214.box = {}
		return
	if _rain_at > 0.0 and t >= _rain_at:
		_rain_at = 0.0
		_item_rain(t)
	_bomb_tick(t)
	n214.box_tick(t)                              # 活体道具箱（规格14 §8.7 98）
	var every := chaos_every if chaos_every > 0.0 else float(rules().every)
	var lead := chaos_delay_ms / 1000.0 if chaos_delay_ms >= 0 else ChaosTable.ROULETTE
	if _chaos_next_t <= 0.0:
		_chaos_next_t = go_time + every
	if t >= _chaos_next_t - lead and _chaos_fired != _chaos_next_t:
		_chaos_fired = _chaos_next_t
		_chaos_fire(_chaos_next_t, t)
	if t >= _chaos_next_t:
		# 卡了好几个间隔也只补这一个，下次排到将来的格子上
		while _chaos_next_t <= t:
			_chaos_next_t += every
		_touch()

# 在赛的人（竞速：还没冲线的；自由驾驶：所有人）
func _chaos_racers() -> Array:
	var out: Array = []
	var race_mode := String(room.get("mode", "")) == "race"
	for p in room.get("players", []):
		if not p.get("spectator", false) and (not race_mode or int(p.get("finish_ms", -1)) < 0):
			out.append(int(p["slot"]))
	return out

func _rank_of(s: int) -> int:
	var rk := int(_player(s).get("rank", 0))
	return rk if rk > 0 else 99 + s

# 测试 --chaos-to 指定的人在赛就选他，否则随机
func _chaos_pref(racers: Array) -> int:
	if chaos_to >= 0 and racers.has(chaos_to):
		return chaos_to
	return int(racers[randi() % racers.size()])

# 这个效果现在能不能用（看目标）：一人 / 所有人 ≥ 1 人；第一名 / 最后一名 / 中心 ≥ 2 人；两人 = 同一圈有两个人。
# 自由驾驶不出“位置”类（沿赛道传送）。v2.13（规格13 §2.1）：internal（房主内部发的后续效果）不参加抽取；
# race_only（要赛道样条）自由驾驶不出；items_only 只在这局开了道具时出（也只在竞速）；至少 min_players 个在赛的人
func _chaos_usable(e: Dictionary, racers: Array, by_lap: Dictionary, free_mode: bool) -> bool:
	if bool(e.get("internal", false)):
		return false
	if rules().prank:
		if e.cat != "prank" and e.id not in ["paper", "magnet", "tp_fwd", "car_swap"]:
			return false
	elif e.cat == "prank":
		return false
	if free_mode and (String(e.get("cat", "")) == "position" or bool(e.get("race_only", false))):
		return false
	if bool(e.get("items_only", false)) and not items_on():
		return false
	if racers.size() < int(e.get("min_players", 0)):
		return false
	match String(e.get("target", "")):
		"one", "all":
			return racers.size() >= 1
		"leader", "last", "center":
			return racers.size() >= 2
		"two":
			for k in by_lap:
				if (by_lap[k] as Array).size() >= 2:
					return true
	return false

# 目标：{"to": [槽…]}，中心类多 "c"，两人多 "a"、"b"；选不出来返回空
func _chaos_targets(e: Dictionary, racers: Array, by_lap: Dictionary) -> Dictionary:
	match String(e.get("target", "")):
		"one":
			return {"to": [_chaos_pref(racers)]}
		"all":
			return {"to": racers.duplicate()}
		"leader", "last":
			if racers.size() < 2:
				return {}
			if chaos_to >= 0 and racers.has(chaos_to):
				return {"to": [chaos_to]}
			var arr := racers.duplicate()
			arr.sort_custom(func(a, b): return _rank_of(int(a)) < _rank_of(int(b)))
			return {"to": [int(arr[0] if String(e["target"]) == "leader" else arr[-1])]}
		"center":
			if racers.size() < 2:
				return {}
			var c := int(racers[randi() % racers.size()])
			var to: Array = []
			for s in racers:
				if int(s) != c:
					to.append(int(s))
			return {"to": to, "c": c}
		"two":
			var groups: Array = []
			for k in by_lap:
				if (by_lap[k] as Array).size() >= 2:
					groups.append(by_lap[k])
			var g: Array = []
			if not groups.is_empty():
				g = groups[randi() % groups.size()]
			elif not chaos_seq.is_empty():
				g = racers           # 测试按顺序出效果时，不在同一圈也换
			if g.size() < 2:
				return {}
			var pool := g.duplicate()
			pool.shuffle()
			var a := int(pool[0])
			var b := int(pool[1])
			return {"to": [a, b], "a": a, "b": b}
	return {}

func _chaos_fire(act: float, t: float) -> void:
	var racers := _chaos_racers()
	if racers.is_empty():
		return
	# 房主卡顿过（主循环停了，这次发晚了）：生效时刻已经过了就改成现在 + 0.3 秒，放宽窗口也按新的生效时刻算
	# （不然客户端收到就立刻生效，放宽窗口却按过去的时刻算，传送的 2 秒宽限可能已经过了）
	if t > act:
		log_line("effect 发晚了 %.2f 秒（房主卡顿），生效时刻改成 0.3 秒后" % (t - act))
		act = t + 0.3
	var free_mode := String(room.get("mode", "")) == "free"
	var by_lap := {}
	for s in racers:
		var lp := int(_car_of(int(s)).get("lap", 0))
		if not by_lap.has(lp):
			by_lap[lp] = []
		(by_lap[lp] as Array).append(int(s))
	var e: Dictionary = {}
	if not chaos_seq.is_empty():
		e = ChaosTable.find(String(chaos_seq[_chaos_seq_i % chaos_seq.size()]))
		_chaos_seq_i += 1
	else:
		var cands: Array = []
		for x in ChaosTable.EFFECTS:
			var xe: Dictionary = x
			if not _chaos_recent.has(xe["id"]) and _chaos_usable(xe, racers, by_lap, free_mode):
				cands.append(xe)
		if not cands.is_empty():
			e = cands[randi() % cands.size()]
	if e.is_empty():
		return
	var tg := _chaos_targets(e, racers, by_lap)
	if tg.is_empty():
		log_line("effect %s 没有能用的目标，这次不出" % String(e["id"]))
		return
	_chaos_recent.append(e["id"])
	while _chaos_recent.size() > (3 if rules().prank else ChaosTable.NO_REPEAT):
		_chaos_recent.pop_front()
	var j := {"n": _chaos_n, "race": race_id, "id": e["id"], "to": tg["to"], "dur": e["dur"], "delay": maxi(0, roundi((act - t) * 1000.0)),
		"seed": randi() & 0x7FFFFFFF}
	for k in ["c", "a", "b"]:
		if tg.has(k):
			j[k] = tg[k]
	# v2.13（规格13 §2.1）EFFECT 的 s = 比赛进度（米，含圈数，和车辆记录第 54 字节同一个量）：龙卷风 / 黑洞 = 第一名进度 + ahead，
	# 警车 = 目标进度 − behind。房主不用知道赛道长，客户端按自己的赛道长取正模
	var eid := String(e["id"])
	var ep: Dictionary = e.get("p", {})
	if eid == "tornado" or eid == "black_hole":
		var order := racers.duplicate()
		order.sort_custom(func(x, y): return _rank_of(int(x)) < _rank_of(int(y)))
		j["s"] = snappedf(_dist_of(int(order[0])) + float(ep.get("ahead", 0.0)), 0.01)
	elif eid == "police":
		var tl: Array = tg["to"]
		j["s"] = snappedf(_dist_of(int(tl[0])) - float(ep.get("behind", 0.0)), 0.01)
	elif eid == "tsunami":
		# 规格14 §8.6：在赛的人里进度最小的那个的进度 − behind（路线米）
		var mn := INF
		for r in racers:
			mn = minf(mn, _dist_of(int(r)))
		if is_finite(mn):
			j["s"] = snappedf(mn - float(ep.get("behind", 150.0)), 0.01)
	# 烫手山芋：房主记下持有者，生效后每 check_s 秒查一次传递；下一个效果生效时还没爆的就作废（不爆）
	if not bomb.is_empty():
		bomb["cancel"] = act
	if not n214.box.is_empty():
		n214.box["cancel"] = act
	if eid == "box_leader":
		n214.box_start(int((tg["to"] as Array)[0]), act, float(e["dur"]))
	if eid == "bomb":
		var bl: Array = tg["to"]
		bomb = {"holder": int(bl[0]), "prev": -1, "prev_until": 0.0, "act": act, "end": act + float(e["dur"]), "next": act, "hdist": _dist_of(int(bl[0]))}
	elif eid == "item_rain":
		_rain_at = act
	_chaos_n += 1
	log_line("effect tx n=%d %s to=%s 生效 %.2f 秒后" % [int(j["n"]), String(j["id"]), str(j["to"]), act - t])
	for d in [0.0, 0.1, 0.2]:
		_effect_out.append([t + d, j, act])
	_pump_effects(t)
	var mine := j.duplicate()
	mine["at"] = act
	effects_in.append(mine)
	_relax_add(_effect_slots(j), e, act)

# 某个槽最近一条车辆记录里的比赛进度（米）；没有记录 = 0
func _dist_of(s: int) -> float:
	return float(_car_of(s).get("dist", 0.0))

# 还在比赛里（在房间里、没冲线）
func _in_race(s: int) -> bool:
	var pl := _player(s)
	if pl.is_empty() or pl.get("spectator", false) or int(pl.get("finish_ms", -1)) >= 0:
		return false
	var rec := _car_of(s)
	return rec.is_empty() or (int(rec["flags"]) & F_FINISHED) == 0

# 房主：发一个内部效果（bomb_pass / bomb_boom，规格13 §2.2 #63）：delay 0，同样连发 3 次、按 n 去重；不进“最近抽过”。
# 房主本机也按同一条处理；表里的放宽（bomb_boom：空中）照常给 to 开窗口
func _send_internal(id: String, to: Array, extra: Dictionary, t: float) -> void:
	var e := ChaosTable.find(id)
	var j := {"n": _chaos_n, "race": race_id, "id": id, "to": to, "dur": 0, "delay": 0, "seed": randi() & 0x7FFFFFFF}
	j.merge(extra, true)
	_chaos_n += 1
	for d in [0.0, 0.1, 0.2]:
		_effect_out.append([t + d, j, t])
	_pump_effects(t)
	var mine := j.duplicate()
	mine["at"] = t
	effects_in.append(mine)
	_relax_add(_effect_slots(j), e, t)
	bomb_log.append([id, to.duplicate(), t])
	log_line("effect tx n=%d %s to=%s %s" % [int(j["n"]), id, str(to), str(extra)])

# 房主：烫手山芋。每 check_s 秒用最新车辆记录查：持有者离另一个在赛、没冲线、不是幽灵（第 1 字节 bit0、第 59 字节 bit5 都不算）
# 的人水平 < pass_r、高差 < pass_dy，就传给最近的那个（新持有者 pass_back_s 秒内不能传回上一个人）；到时发 bomb_boom。
# 持有者冲线或掉线：传给比赛进度离他最近的在赛的人，没有人可传就拆除（bomb_pass 的 to 为空），效果结束、不爆
func _bomb_tick(t: float) -> void:
	if bomb.is_empty():
		return
	if bomb.has("cancel") and t >= float(bomb["cancel"]):
		log_line("bomb：被下一个效果顶掉，不爆")
		bomb = {}
		return
	if t < float(bomb["act"]):
		return
	var bp: Dictionary = ChaosTable.find("bomb")["p"]
	var holder := int(bomb["holder"])
	if not _in_race(holder):
		var hd := float(bomb.get("hdist", 0.0))
		var best := -1
		var bd := INF
		for p in room.get("players", []):
			var s := int(p["slot"])
			if s == holder or not _in_race(s):
				continue
			var dd := absf(_dist_of(s) - hd)
			if dd < bd:
				bd = dd
				best = s
		if best < 0:
			_send_internal("bomb_pass", [], {"from": holder, "dur": 0}, t)
			log_line("bomb：持有者槽 %d 冲线 / 掉线，没有人可传，拆除" % holder)
			bomb = {}
			return
		_bomb_pass(best, holder, t)
		return
	bomb["hdist"] = _dist_of(holder)
	if t >= float(bomb["end"]):
		_send_internal("bomb_boom", [holder], {}, t)
		bomb = {}
		return
	if t < float(bomb["next"]):
		return
	bomb["next"] = t + float(bp.get("check_s", 0.1))
	var hr := _car_of(holder)
	if hr.is_empty():
		return
	var hp: Vector3 = hr["pos"]
	var best2 := -1
	var bd2 := INF
	for p in room.get("players", []):
		var s := int(p["slot"])
		if s == holder or not _in_race(s):
			continue
		if s == int(bomb["prev"]) and t < float(bomb["prev_until"]):
			continue
		var r := _car_of(s)
		if r.is_empty() or (int(r["flags"]) & F_GHOST) != 0 or (int(r.get("fx", 0)) & 32) != 0:
			continue
		var rp: Vector3 = r["pos"]
		var dh := Vector2(rp.x - hp.x, rp.y - hp.y).length()
		if dh < float(bp.get("pass_r", 5.5)) and absf(rp.z - hp.z) < float(bp.get("pass_dy", 3.0)) and dh < bd2:
			bd2 = dh
			best2 = s
	if best2 >= 0:
		_bomb_pass(best2, holder, t)

func _bomb_pass(to_s: int, from_s: int, t: float) -> void:
	var bp: Dictionary = ChaosTable.find("bomb")["p"]
	bomb["prev"] = from_s
	bomb["prev_until"] = t + float(bp.get("pass_back_s", 1.0))
	bomb["holder"] = to_s
	bomb["hdist"] = _dist_of(to_s)
	_send_internal("bomb_pass", [to_s], {"from": from_s, "dur": snappedf(maxf(0.0, float(bomb["end"]) - t), 0.01)}, t)

# 房主：道具雨（规格13 §2.2 #66）。给每个在赛、手里空着（账本）的人按他的名次照常抽一个道具，发 give（box −1）、记进账本；
# 手里有道具的人不给。走和捡箱子同一套发放（roll_fn = Items.draw_item，测试的 --item-seq 也认）
func _item_rain(t: float) -> void:
	if not items_on() or phase() != "race":
		log_line("item_rain：这局没开道具 / 不在比赛中，不发")
		return
	var n := active_racers()
	for p in room["players"]:
		var s := int(p["slot"])
		if not _in_race(s) or String(held_by.get(s, "")) != "":
			continue
		var rk := clampi(int(p.get("rank", 1)), 1, maxi(1, n))
		var item := String(roll_fn.call(rk, n, s)) if roll_fn.is_valid() else Items.roll_item(rk, n, randf(), -1, rules().weights)
		held_by[s] = item
		rain_gave[s] = item
		_item_seq += 1
		var g := {"race": race_id, "slot": 0, "id": _item_seq, "kind": "give", "to": s, "box": -1, "item": item}
		_item_first(g)
		last_give[s] = [g, t]
		log_line("item_rain give slot=%d %s" % [s, item])
		if s == 0:
			item_in.append(g)
		else:
			_queue_item(JSON.stringify(g).to_utf8_buffer(), s, -1)

# 房主：EFFECT 到期就发给每个客户端（delay 按发的时候离生效还剩多久算，三份指向同一个生效时刻）
func _pump_effects(t: float) -> void:
	if _effect_out.is_empty():
		return
	if role != Role.HOST:
		_effect_out.clear()
		return
	var keep: Array = []
	for e in _effect_out:
		if float(e[0]) > t:
			keep.append(e)
			continue
		var j: Dictionary = (e[1] as Dictionary).duplicate()
		j["delay"] = maxi(0, roundi((float(e[2]) - t) * 1000.0))
		var raw := JSON.stringify(j).to_utf8_buffer()
		for s in peers:
			_send_peer(s, EFFECT, raw)
	_effect_out = keep

# 客户端收到 EFFECT：按 n 去重、局号不对丢掉；本地生效时刻 = 收到时刻 + delay
func _effect_rx(j: Dictionary, t: float) -> void:
	if j.is_empty() or int(j.get("race", -1)) != race_id:
		return
	var nv: Variant = j.get("n")
	if not (nv is float or nv is int) or int(nv) < 0 or _effect_seen.has(int(nv)):
		return
	_effect_seen[int(nv)] = true
	var e := ChaosTable.find(String(j.get("id", "")))
	if e.is_empty():
		log_line("effect 不认识的效果：%s" % String(j.get("id", "")))
		return
	var d := j.duplicate()
	d["at"] = t + clampf(float(j.get("delay", 0)) / 1000.0, 0.0, 10.0)
	effects_in.append(d)
	_relax_add(_effect_slots(j), e, float(d["at"]))
	log_line("effect rx n=%d %s to=%s" % [int(nv), String(j.get("id", "")), str(j.get("to", []))])

func _effect_slots(j: Dictionary) -> Array:
	var out: Array = []
	var to: Variant = j.get("to", [])
	if to is Array:
		for s in to:
			if s is float or s is int:
				out.append(int(s))
	return out

# 反作弊放宽窗口（效果表“放宽”一栏）：[生效 − 0.2 秒, 生效 + 时长 + RELAX_PAD]（有 window_s 的取大的）。
# 速度×k：车速上限 × k，加速一项不查（效果本身就是突然加速）；空中：加速一项不查（竖直 / 水平速度互相转换）；
# 传送：生效后 TELEPORT_GRACE 秒内不查瞬移、进度和加速（乾坤大挪移连车速一起换）；氮气、火焰（rocket 复用氮气火焰）、护盾（shield_all）：对应的效果位不算道具异常
func _relax_add(slots: Array, e: Dictionary, act: float) -> void:
	var rl: Dictionary = e.get("relax", {})
	var p: Dictionary = e.get("p", {})
	var t1 := act + maxf(float(e.get("dur", 0)) + ChaosTable.RELAX_PAD, float(rl.get("window_s", 0.0)))
	var fx := (1 if (bool(rl.get("nitro", false)) or bool(p.get("flame", false))) else 0) | (2 if p.has("shield") else 0)
	# 传送：瞬间效果生效后 TELEPORT_GRACE 秒；持续效果里随时可能触发的传送（黑洞吞噬）整个窗口都算（规格13 §2.1）
	var tp := -1.0
	if bool(rl.get("teleport", false)):
		tp = t1 if float(e.get("dur", 0)) > 0.0 else act + ChaosTable.TELEPORT_GRACE
	var w := [act - 0.2, t1, float(rl.get("speed", 1.0)), bool(rl.get("air", false)), tp, fx]
	var now_t := now()
	for s in slots:
		var arr: Array = relax_w.get(s, [])
		arr = arr.filter(func(x): return float(x[1]) >= now_t - 1.0)
		arr.append(w)
		relax_w[s] = arr

# 本机开的（EFFECT / 道具事件）和房主在 ROOM_STATE 的 fx 里给的（客户端，规格13 §4.2）一起算
func _relax_for(s: int, t: float) -> Dictionary:
	var out := {}
	var driver := _player(s)
	if driver.has("tune"):
		var index := GameData.car_index(String(driver.car))
		if index >= 0:
			var model: Dictionary = GameData.cars[index]
			out.accel = float(model.accel) * CarTune.value(driver.tune, CarTune.ACCEL, model.top) / 100.0
	for src in [relax_w, fx_w]:
		for w in (src as Dictionary).get(s, []):
			if t < float(w[0]) or t > float(w[1]):
				continue
			out["speed"] = maxf(float(out.get("speed", 1.0)), float(w[2]))
			if bool(w[3]):
				out["air"] = true
			if t <= float(w[4]):
				out["teleport"] = true
			out["fx"] = int(out.get("fx", 0)) | int(w[5])
	return out

# ------------------------------------------------------------------ 客户端
func join(r: Dictionary) -> void:
	leave()
	if Guard.tampered != "":
		end_reason = Guard.TAMPER_TEXT
		return
	_relay_drop_link()
	role = Role.CLIENT
	last_relay = false
	slot = -1
	token = randi() | 1
	cn = Guard.rand_hex64()
	join_room = int(r.get("room", 0))
	ses_key = PackedByteArray()
	host_ip = String(r["ip"])
	host_port = int(r["port"])
	if sock == null and not _open(false):
		_end("无法打开网络端口")
		return
	_join_init(r)
	log_line("join -> %s:%d" % [host_ip, host_port])

# 按房间号加入联网房间：连上中转后 JOIN，JOINED 之后照常每 300ms 发 LAN JOIN 给 peer 0（房主），房间号从 JOIN_RESULT 拿
func relay_join(code: String, r := {}) -> void:
	leave()
	if Guard.tampered != "":
		end_reason = Guard.TAMPER_TEXT
		return
	stop_browse()
	role = Role.CLIENT
	via_relay = true
	last_relay = true
	relay_error = ""
	slot = -1
	token = randi() | 1
	cn = Guard.rand_hex64()
	join_room = 0
	ses_key = PackedByteArray()
	host_ip = ""                 # JOINED 之后才是 (RELAY_IP, 0)
	host_port = 0
	relay_code = code
	_join_init(r)
	var l := _relay_link()
	_relay_want = "join:" + code
	if l.is_ready():
		_relay_do_want()
	log_line("relay join -> %s" % code)

func _join_init(r: Dictionary) -> void:
	self_flagged = false
	watch.reset()
	var t := now()
	join_t = t
	approval_until = 0.0
	last_join = -100.0
	last_heard = t
	rtt_ms = 0.0
	seen_self = false
	notice_seen = -1
	cac = AntiCheat.new()
	room = {"name": r.get("name", ""), "map": r.get("map", "FujiSakura"), "mode": r.get("mode", "race"), "phase": "lobby", "players": []}
	tracks.clear()
	browsing = false

func _player_json() -> Dictionary:
	var d := {"slot": slot, "token": token, "race": race_id, "name": local["name"], "car": local["car"], "paint": local["paint"], "kit": local.kit, "plat": local["plat"],
		"ready": local["ready"], "loaded": local["loaded"], "ping": roundi(rtt_ms), "finish_ms": local["finish_ms"], "best_ms": local["best_ms"], "drift": local["drift"]}
	if local.tune != CarTune.STOCK:
		d.tune = local.tune
	# 本机自检发现被修改：带上原因（房主会踢）
	if Guard.tampered != "":
		d["tamper"] = Guard.tampered
	return d

func _client_tick(t: float, dt: float) -> void:
	if slot < 0:
		if via_relay and host_ip == "":
			# 联网房间：等中转 JOINED（连服务器、TLS 握手）；服务器的错误由 _relay_tick 处理
			if t - join_t > 20.0:
				_end("连不上联网服务器（检查网络后再试）")
			return
		if t - last_join >= 0.3:
			last_join = t
			_send_json(host_ip, host_port, JOIN, {"token": token, "name": local["name"], "car": local["car"], "paint": local["paint"], "kit": local.kit, "tune": local.tune, "plat": local["plat"], "c": CONTENT, "cn": cn, "join_approval_v1": true, "boundary_lock_v1": true, "rules_v1": true, "prank_v1": true}, Guard.k0())
		if approval_until > 0.0:
			if t >= approval_until:
				_end("等待房主同意超时，可以重新申请")
		elif t - join_t > 8.0:
			_end("连接房间超时（房主没有回应）" if via_relay else "连接房间超时：确认在同一个局域网，并允许了“查找本地网络设备”")
		return
	# 违规分（含房主的 host_flag）每秒 −1；查房主“待确认”的 2 秒里也照常减（同 UE，规格13 §4.2）
	cac.decay(dt)
	watch.decay(dt)
	# host_flag 到 20 待确认 2 秒仍 ≥ 20 / 房主的成绩不可能：房主被检测到作弊，自动离开（规格13 §4.2）
	watch.tick(t)
	if role != Role.CLIENT:
		return
	var limit := 30.0 if phase() == "loading" else 8.0
	if t - last_heard > limit:
		_end("和房主的连接断开了")
		return
	if player_dirty or t - last_player >= 0.5:
		_send_host(PLAYER, JSON.stringify(_player_json()).to_utf8_buffer())
		last_player = t
		player_dirty = false
	if t - last_ping >= 1.0:
		last_ping = t
		var b := StreamPeerBuffer.new()
		b.big_endian = false
		b.put_u32(ms())
		_send_host(PING, b.data_array)

func _client_join_result(j: Dictionary, from_ip := "") -> void:
	if j.is_empty() or slot >= 0 or int(j.get("token", 0)) != token:
		return
	var moved := from_ip != "" and from_ip != host_ip
	if moved and not j.get("ok", false):
		return                             # 拒绝不带房间号，核对不了：换了地址的只认成功的（协议“加入”）
	if j.get("ok", false):
		var hn := String(j.get("hn", ""))
		if hn == "":
			return
		# JOIN_RESULT 带房间号：局域网核对（老版本房主不带就不查）；中转模式没有 ROOM 摘要，直接用它算会话 key
		var rv: Variant = j.get("room")
		var rid := int(rv) if (rv is float or rv is int) else -1
		if via_relay:
			if rid <= 0:
				_end("房间信息不对，请重新加入")
				return
			join_room = rid
		elif rv != null and rid != join_room:
			log_line("JOIN_RESULT room=%s, 列表里是 %d" % [str(rv), join_room])
			_end("房间已变化，请重新加入")
			return
		if moved:
			if rv == null:
				return                     # 换地址必须能核对房间号（老版本房主不带房间号：只认原地址）
			log_line("房主从 %s 回包（加入时连的是 %s），之后都用这个地址" % [from_ip, host_ip])
			host_ip = from_ip
		approval_until = 0.0
		slot = int(j.get("slot", -1))
		ses_key = Guard.session_key(join_room, cn, hn)
		last_heard = now()
		player_dirty = true
		if not via_relay:
			Save.add_recent_host(host_ip)
		log_line("joined slot=%d room=%d" % [slot, join_room])
		return
	match String(j.get("reason", "")):
		"approval_pending":
			if approval_until <= 0.0:
				approval_until = now() + 30.0
		"approval_refused":
			_end("房主拒绝了你的加入申请")
		"approval_busy":
			_end("房主正在处理其他申请，请稍后再试")
		"rules":
			_end("房主使用了高级规则，请更新游戏后再加入")
		"boundary_lock":
			_end("房主开启了禁止出图，请更新游戏后再加入")
		"full":
			_end("房间已满（最多 8 人）")
		"version":
			_end("游戏版本不同，不能一起玩（都更新到同一版本）")
		"racing":
			_end("房间正在比赛，结束后再加入")
		_:
			_end("房间已关闭")

func _client_state(j: Dictionary) -> void:
	if j.is_empty():
		return
	var t := now()
	var me := false
	for p in j.get("players", []):
		if int(p.get("slot", -1)) == slot:
			me = true
	if not me:
		if seen_self:
			_end("你已被移出房间")
		return
	# 踢人通知：按 rev 只提示一次；刚加入时房间里已有的那条记为看过
	var nt: Variant = j.get("notice")
	if nt is Dictionary:
		var nrev := int(nt.get("rev", 0))
		if not seen_self:
			notice_seen = nrev
		elif nrev > notice_seen:
			notice_seen = nrev
			notices.append(String(nt.get("text", "")))
	seen_self = true
	var nr := int(j.get("race", race_id))
	if nr != race_id:
		race_id = nr
		player_dirty = true
		_item_seen.clear()
		item_in.clear()
		_item_out.clear()
		cac.reset_checks()
		_effect_seen.clear()
		relax_w.clear()
		fx_w.clear()
		watch.new_race()
	# 房主报了冲线：查他的成绩（规格13 §4.2）
	watch.on_state(j, t)
	# 房主给的放宽窗口：合进放宽表，已经记了的分落在窗口里的退回（规格13 §4.2 放宽信息兜底）
	watch.on_fx(j.get("fx"), t)
	var cn_ms := int(j.get("chaos_next", -1))
	_chaos_next_t = t + cn_ms / 1000.0 if cn_ms >= 0 else 0.0
	var ph := String(j.get("phase", "lobby"))
	var g := int(j.get("go_ms", 0))
	if ph == "countdown" or ph == "race" or ph == "free":
		var cand := t + g / 1000.0 - rtt_ms / 2000.0
		if not go_known or absf(cand - go_time) > 0.05:
			if not go_known or ph == "countdown" or absf(cand - go_time) > 0.5:
				go_time = cand
			go_known = true
	else:
		go_known = false
		go_time = 0.0
	var e := int(j.get("end_ms", -1))
	end_time = t + e / 1000.0 if e >= 0 else 0.0
	if ph != phase():
		log_line("phase %s -> %s" % [phase(), ph])
		if ph == "lobby" or ph == "loading":
			cac.reset_checks()
	var keep := {}
	for p in j.get("players", []):
		keep[int(p["slot"])] = true
		if p.has("tune"):
			p.tune = CarTune.from_network(p.tune, String(p.get("car", "")))
	for s in tracks.keys():
		if not keep.has(s):
			tracks.erase(s)
	j["laps"] = clampi(int(j.get("laps", 3)), 1, 10)
	if j.has("rules"):
		j.rules = Rules.decode(j.rules)
	room = j

# ------------------------------------------------------------------ 本地玩家
func set_profile(n: String, car_id: String, paint: int, kit := 0, tune: Array = CarTune.STOCK) -> void:
	var c := _clean(n)
	if c != local["name"] or car_id != local["car"] or paint != int(local["paint"]) or kit != local.kit or tune != local.tune:
		local.tune = tune.duplicate()
		local.kit = clampi(kit, 0, 1023)
		local["name"] = c
		local["car"] = car_id
		local["paint"] = paint
		player_dirty = true

func set_ready(r: bool) -> void:
	if local["ready"] != r:
		local["ready"] = r
		player_dirty = true

func set_loaded(map_id: String) -> void:
	if local["loaded"] != map_id:
		local["loaded"] = map_id
		player_dirty = true
		log_line("loaded=%s" % map_id)

func set_finish(fin_ms: int, best: int, drift: int) -> void:
	local["finish_ms"] = fin_ms
	local["best_ms"] = best
	local["drift"] = drift
	player_dirty = true
	log_line("finish %d ms" % fin_ms)
	# 房主自查自己的成绩
	if role == Role.HOST and fin_ms >= 0 and _finish_bad(0, fin_ms):
		_self_flag("成绩不可能")

func clear_result() -> void:
	local["finish_ms"] = -1
	local["best_ms"] = -1
	local["drift"] = 0
	player_dirty = true

# 本地车状态（Godot 坐标；内部换成协议坐标）。房主每帧更新（自查最多每秒 30 次），客户端 30Hz 发
func submit_car(pos_g: Vector3, basis_g: Basis, vel_g: Vector3, yaw_rate_g: float, info: Dictionary) -> void:
	if not active():
		return
	var t := now()
	if role != Role.HOST and t - last_car_send < 1.0 / 30.0:
		return
	last_car_send = t
	car_seq = (car_seq + 1) & 0xFFFF
	var r := {"slot": maxi(0, slot), "flags": int(info.get("flags", 0)), "seq": car_seq, "time": ms(), "pos": to_ue(pos_g), "fwd": to_ue(basis_g.x.normalized()),
		"up": to_ue(basis_g.y.normalized()), "vel": to_ue(vel_g), "yaw": -yaw_rate_g, "steer": float(info.get("steer", 0.0)), "thr": float(info.get("thr", 0.0)),
		"rpm": int(info.get("rpm", 0)), "gear": int(info.get("gear", 1)), "lap": int(info.get("lap", 0)), "dist": float(info.get("dist", 0.0)), "skid": float(info.get("skid", 0.0)),
		"fx": int(info.get("fx", 0))}
	my_pos = r["pos"]
	if role == Role.HOST:
		r["_t"] = t
		host_car = r
		if t - _self_chk_t >= 1.0 / 30.0:
			_self_chk_t = t
			_check_car(0, r, t)
	else:
		_send_host(CAR, write_rec(r))
		# 自己对自己的车也查一遍（只用来判断被房主以反作弊原因踢出时本机是不是干净，规格13 §4.5）
		var others: Array = []
		for k in tracks:
			var sn: Array = tracks[k]["snaps"]
			if not sn.is_empty():
				var last: Dictionary = sn[-1]
				others.append(to_ue(last["pos"]))
		watch.self_check(r, t, others)

# ------------------------------------------------------------------ 离开 / 结束
func leave() -> void:
	if role == Role.NONE:
		return
	if role == Role.HOST:
		for _k in 3:
			for s in peers:
				_send_peer(s, LEAVE, JSON.stringify({"closed": true}).to_utf8_buffer())
	elif host_ip != "" and slot >= 0:
		for _k in 3:
			_send_host(LEAVE, JSON.stringify({"slot": slot, "token": token}).to_utf8_buffer())
	# 联网房间：再离开中转的房间（房主 = 关房，其他人收到 CLOSED）。LAN 的 LEAVE 都走 WebSocket，先到
	if via_relay and relay != null:
		relay.leave_room()
	_end("")

func _end(reason: String) -> void:
	log_line("end session: " + reason)
	if via_relay:
		via_relay = false
		relay_code = ""
		_relay_want = ""
		_relay_sent = ""
		if relay != null:
			relay.leave_room()
	_relay_closed_t = 0.0
	approval_until = 0.0
	join_requests.clear()
	zipline_uses.clear()
	zipline_exits.clear()
	local_zipline_exit_pending = false
	role = Role.NONE
	slot = -1
	room = {}
	peers.clear()
	tracks.clear()
	host_ip = ""
	go_time = 0.0
	end_time = 0.0
	go_known = false
	host_car = {}
	ses_key = PackedByteArray()
	local["ready"] = false
	local["loaded"] = ""
	clear_result()
	item_in.clear()
	_item_seen.clear()
	_item_out.clear()
	_reset_item_book()
	_chaos_reset()
	notices.clear()
	end_reason = reason
	if not browsing:
		_close()

# ------------------------------------------------------------------ 远端车：时钟对齐 + 插值 / 外推（Godot 坐标）
# 返回 true = 收下了（比已有的新）
func _add_remote(r: Dictionary, recv_t: float) -> bool:
	recv_count += 1
	var s := int(r["slot"])
	if not tracks.has(s):
		tracks[s] = {"snaps": [], "off_min": 1e18, "off_prev": 1e18, "win": 0.0, "seq": 0, "has": false, "tele": -1.0}
	var tr: Dictionary = tracks[s]
	if tr["has"] and not _seq_newer(int(r["seq"]), int(tr["seq"])):
		return false
	var st := int(r["time"]) / 1000.0
	var off := recv_t - st
	if tr["has"] and absf(off - minf(tr["off_min"], tr["off_prev"])) > 10.0:
		tr["snaps"] = []
		tr["off_min"] = 1e18
		tr["off_prev"] = 1e18
	tr["has"] = true
	tr["seq"] = int(r["seq"])
	if recv_t - float(tr["win"]) > 2.0:
		tr["off_prev"] = tr["off_min"]
		tr["off_min"] = off
		tr["win"] = recv_t
	else:
		tr["off_min"] = minf(tr["off_min"], off)
	var g := {"t": st, "pos": to_g(r["pos"]), "fwd": to_g(r["fwd"]), "up": to_g(r["up"]), "vel": to_g(r["vel"]), "yaw": float(r["yaw"]), "rec": r}
	var sn: Array = tr["snaps"]
	if sn.size() > 0:
		var pv: Dictionary = sn[-1]
		if (g["pos"] as Vector3).distance_to(pv["pos"]) > 8.0 + (pv["vel"] as Vector3).length() * (st - float(pv["t"])) * 1.5:
			sn.clear()
			tr["tele"] = st
	sn.append(g)
	if sn.size() > 40:
		sn.pop_front()
	return true

static func _basis(f: Vector3, u: Vector3) -> Basis:
	var z := f.cross(u).normalized()
	var y := z.cross(f).normalized()
	return Basis(f.normalized(), y, z)

# 返回 {pos, basis, vel, rec, age, tele}（Godot 坐标），没有数据返回空字典
func sample(s: int, at: float) -> Dictionary:
	if not tracks.has(s):
		return {}
	var tr: Dictionary = tracks[s]
	var sn: Array = tr["snaps"]
	if sn.is_empty():
		return {}
	var off := minf(tr["off_min"], tr["off_prev"])
	var rs := at - off
	var last: Dictionary = sn[-1]
	var out := {"rec": last["rec"], "age": at - (float(last["t"]) + off), "tele": float(tr["tele"]) >= 0.0 and rs - float(tr["tele"]) < 0.3 and rs - float(tr["tele"]) > -1.0}
	if rs >= float(last["t"]):
		var dt := minf(rs - float(last["t"]), 0.25)
		var up: Vector3 = last["up"]
		var w := -float(last["yaw"])            # 协议里向右转为正；Godot 绕 +Y 正方向是向左转
		var v: Vector3 = last["vel"]
		out["pos"] = (last["pos"] as Vector3) + v.rotated(up, w * dt * 0.5) * dt
		var b := _basis(last["fwd"], up)
		out["basis"] = Basis(up, w * dt) * b
		out["vel"] = v.rotated(up, w * dt)
	elif rs <= float(sn[0]["t"]):
		var f: Dictionary = sn[0]
		out["pos"] = f["pos"]
		out["basis"] = _basis(f["fwd"], f["up"])
		out["vel"] = f["vel"]
	else:
		var i := sn.size() - 2
		while i > 0 and float(sn[i]["t"]) > rs:
			i -= 1
		var a: Dictionary = sn[i]
		var b2: Dictionary = sn[i + 1]
		var span := maxf(1e-4, float(b2["t"]) - float(a["t"]))
		var k := clampf((rs - float(a["t"])) / span, 0.0, 1.0)
		var k2 := k * k
		var k3 := k2 * k
		out["pos"] = (a["pos"] as Vector3) * (2 * k3 - 3 * k2 + 1) + (a["vel"] as Vector3) * span * (k3 - 2 * k2 + k) + (b2["pos"] as Vector3) * (-2 * k3 + 3 * k2) + (b2["vel"] as Vector3) * span * (k3 - k2)
		var qa := Quaternion(_basis(a["fwd"], a["up"]))
		var qb := Quaternion(_basis(b2["fwd"], b2["up"]))
		out["basis"] = Basis(qa.slerp(qb, k))
		out["vel"] = (a["vel"] as Vector3).lerp(b2["vel"], k)
	if float(out["age"]) >= 3.0:
		return {}
	return out
