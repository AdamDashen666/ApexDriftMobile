class_name RelayLink
extends RefCounted
# 联网房间：经服务器中转（协议见 tools/net/relay/RELAY_PROTOCOL.md，服务器 apex_relay.py，Python 参考端 tools/net/apex_lan_peer.py 的 RelayConn）。
# 中转只转发、不懂游戏：房间里跑的仍是局域网协议 v2 的包。Net 把 peer 号当“地址”（ip = Net.RELAY_IP、端口 = peer 号），上层逻辑不变。
# WebSocket（必须）：wss 只用正常的证书校验（Godot 自带的 CA），校验不过就报连不上，不退回不校验；
#   断了立刻带 resume 重连，15 秒内续上（同一个房间、同一个 peer）。续上后服务器在 WELCOME 里说我们在哪个房间（code / peer），Net 拿它核对。
#   WebSocket 半断（切后台回来、换网络时 TCP 没收到断开通知）：10 秒没在 WebSocket 上收到任何帧就重连；主循环停过（载图卡顿、切后台）
#   先把收到的包读完、发一个 PING 探一下，5 秒没回才重连（不把正常的连接断掉，没读的 PEER / CLOSED 也不会丢）。
# UDP 加速（可选）：WELCOME 的 udp > 0 时做挑战 / 应答，之后不超过 max_udp（1200）的 DATA / PING 走 UDP；
#   1.5 秒收不到任何 UDP 包（只丢下行也算）：在 WebSocket 上发 UDP_OFF（服务器立刻全改走 WebSocket），自己也改走 WebSocket，再重新握手。

const URL := "wss://8.148.152.154/apexdrift/ws"
# 证书根（可选）：Godot 自带的 CA 不认中转的 Let's Encrypt IP 证书时（CI 的 --relaysmoke 会报出来），把 Let's Encrypt 的根证书
# （ISRG Root X1 / X2 / YE / YR，PEM 拼在一个文件里）放到这里，就只拿它们校验；文件不存在就用 Godot 自带的 CA
const ROOTS := "res://certs/relay_roots.crt"
const VER := 1
const HELLO := 0x01
const OPEN := 0x02
const LIST := 0x03
const JOIN := 0x04
const DATA := 0x05
const LEAVE := 0x06
const PING := 0x07
const ROOM := 0x08
const KICK := 0x09
const UDP_HELLO := 0x0A
const UDP_ACK := 0x0B
const UDP_OFF := 0x0C            # 只走 WebSocket：服务器忘掉我们的 UDP 地址（之后可以重新握手）
const REPORT := 0x0D             # 只走 WebSocket：举报自己所在房间的房主作弊（规格13 §4.4），{"reason"}；服务器不回应
const WELCOME := 0x81
const OPENED := 0x82
const ROOMS := 0x83
const JOINED := 0x84
const S_DATA := 0x85
const PEER := 0x86
const PONG := 0x87
const CLOSED := 0x88
const ERROR := 0x89
const UDP_CHAL := 0x8A
const UDP_OK := 0x8B
const MAX_DATA := 1400           # DATA 负载（LAN 包）上限：WELCOME 没给 max_data（老服务器）时按它
const MAX_UDP := 1200            # DATA 负载走 UDP 的上限：WELCOME 没给 max_udp 时按它（手机网络常丢 IP 分片，宁小勿大）
const MAX_WS := 16000            # WebSocket 一帧 ≤ 16384 字节：DATA 负载最多 16000（WELCOME 的 max_data 再大也不超过它，超了服务器会断开）
const UDP_STALE := 1.5           # 这么久没收到任何 UDP 包 → UDP_OFF、改走 WebSocket、重新握手
const WS_STALE := 10.0           # 这么久没在 WebSocket 上收到任何帧 → 当作半断，带 resume 重连
const RESUME := 15.0             # 断线后多久内能续上
const CONNECT_TIMEOUT := 8.0
const CODE_CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
const ERR_TEXT := {
	"no_room": "没有这个房间号（检查一下输入，或者房间已经关了）",
	"full": "房间已满（最多 8 人）",
	"locked": "房间正在比赛，结束后再加入",
	"version": "游戏版本不同，不能一起玩（都更新到同一版本）",
	"banned": "你已被这个房间移出，不能再加入",
	"limit": "服务器忙，稍后再试",
	"relay_version": "联网服务器版本不同，请更新游戏",
	"cooldown": "你的房间刚被多数玩家举报作弊而关闭，10 分钟内不能再建联网房间",
}

static var url_override := ""    # 测试：--relay-url=ws://127.0.0.1:端口/ws

var state := "off"               # off / connecting（WebSocket 握手）/ hello（等 WELCOME）/ ready / lost（断了，等续上）/ closing / dead
var ws: WebSocketPeer = null
var url := ""
var secure := false
var host := ""
var proto := 2
var content := ""
var nm := ""
var plat := ""
var tok := ""
var sid := 0
var code := ""                   # 所在房间的房间号（不在房间里 = ""）
var peer := -1
var resuming := false
var resumed := 0                 # 续上过几次（测试看）
var opened := false              # 这次连接 WebSocket 握手成功过
var conn_t := 0.0
var lost_t := 0.0
var retry_t := 0.0
var ping_t := 0.0
var close_t := 0.0
var rtt_ms := 0.0
var use_udp := true
var udp: PacketPeerUDP = null
var udp_ip := ""
var udp_port := 0
var udp_state := "off"           # off / hello / ok
var udp_tries := 0
var udp_t := 0.0
var udp_rx := -100.0
var udp_retry_t := 0.0           # UDP 握手失败后多久再试（> 0 = 在等）
var udp_fail_n := 0              # UDP 握手连续失败几轮（再试的间隔 5 → 15 → 30 秒；握上清零）
var udp_err := 0                 # UDP 连续发送失败次数（3 次就换一个新套接字：手机换网络后旧的可能不能用了）
var ws_rx_t := 0.0               # WebSocket 上最近一次收到帧的时刻（判断 WebSocket 半断：切后台回来、换网络）
var ws_ping_t := 0.0             # UDP 加速时也每 4 秒在 WebSocket 上发一个 PING，确认它还活着
var ws_probe_until := 0.0        # 主循环停过以后的探测期限：这之前不按“WebSocket 半断”重连（等 PING 的回包）
var events: Array = []           # [[名字, Dictionary]]：welcome resumed dropped gone lost opened rooms joined peer closed error udp_ok udp_fail
var data: Array = []             # [[来自哪个 peer, LAN 包]]
var stats := {}
var max_data := MAX_DATA         # DATA 负载上限（WELCOME 的 max_data，WebSocket；现在的服务器 16000；没带 = 1400）
var max_udp := MAX_UDP           # 走 UDP 的 DATA 负载上限（WELCOME 的 max_udp，现在 1200；没带 = 1200）：更大的走 WebSocket
var _clock0 := 0.0
var _poll_t := 0.0               # 上次 poll 的单调时刻 / 系统时间：两次 poll 隔了很久 = 切后台回来或锁屏醒来（iOS 锁屏时单调时钟也停，所以两个都看）
var _poll_wall := 0.0

static func now() -> float:
	return Time.get_ticks_usec() / 1000000.0

func _ms() -> int:
	return int((now() - _clock0) * 1000.0) & 0xFFFFFFFF

static func frame(op: int, body := PackedByteArray()) -> PackedByteArray:
	var f := PackedByteArray([0xE7, 0x41, 0x52, VER, op])
	f.append_array(body)
	return f

static func jframe(op: int, d: Dictionary) -> PackedByteArray:
	return frame(op, JSON.stringify(d).to_utf8_buffer())

static func error_text(e: String) -> String:
	if ERR_TEXT.has(e):
		return String(ERR_TEXT[e])
	return "联网服务器出错（%s）" % e

# 房间号：4 位，不分大小写；不对返回 ""
static func clean_code(s: String) -> String:
	var c := s.strip_edges().to_upper()
	if c.length() != 4:
		return ""
	for ch in c:
		if not CODE_CHARS.contains(ch):
			return ""
	return c

static func _int(v: Variant, def := 0) -> int:
	if v is float or v is int:
		return int(v)
	return def

func _count(k: String) -> void:
	stats[k] = int(stats.get(k, 0)) + 1

# ------------------------------------------------------------------ 连接
func start(player_name: String, platform: String, proto_v: int, content_v: String) -> void:
	_clock0 = now()
	nm = player_name
	plat = platform
	proto = proto_v
	content = content_v
	url = url_override if url_override != "" else URL
	secure = url.begins_with("wss://")
	var rest := url.substr(url.find("://") + 3)
	host = rest.get_slice("/", 0).get_slice(":", 0)
	_connect()

func _connect() -> void:
	_drop_ws()
	ws = WebSocketPeer.new()
	ws.inbound_buffer_size = 256 * 1024
	ws.outbound_buffer_size = 256 * 1024
	ws.max_queued_packets = 4096
	var tls: TLSOptions = _tls() if secure else null      # 正常校验，不退回不校验
	opened = false
	conn_t = now()
	ws_rx_t = conn_t
	ws_ping_t = conn_t
	ws_probe_until = 0.0
	state = "connecting"
	if ws.connect_to_url(url, tls) != OK:
		ws = null                  # poll 里按“没连上”处理

# wss 的校验：有内置的根证书（ROOTS）就用它们，否则用 Godot 自带的 CA；都是正常校验
static func _tls() -> TLSOptions:
	if FileAccess.file_exists(ROOTS):
		var c := X509Certificate.new()
		if c.load(ROOTS) == OK:
			return TLSOptions.client(c)
	return TLSOptions.client()

func _drop_ws() -> void:
	if ws != null:
		if ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
			ws.close()
		ws = null

func _drop_udp() -> void:
	if udp != null:
		udp.close()
		udp = null
	udp_state = "off"

# WebSocket 断了 / 没连上
func _on_closed() -> void:
	var t := now()
	var was_open := opened
	_drop_ws()
	match state:
		"ready":
			if tok != "":
				# 刚断：立刻重连，15 秒窗口从这里算（UDP 加速着的话先接着用 UDP，服务器那边房间还在）
				state = "lost"
				lost_t = t
				retry_t = t
				events.append(["dropped", {}])
			else:
				state = "dead"
				events.append(["lost", {}])
		"connecting", "hello":
			if not was_open:
				_count("connect_fail")   # 连不上 / TLS 握手或证书校验没过（不退回不校验）
			if resuming:
				state = "lost"           # 这次续上没成：1 秒后再试，窗口不重算
				retry_t = t + 1.0
			else:
				state = "dead"
				_drop_udp()
				events.append(["lost", {}])
		"lost":
			pass
		_:
			state = "dead"
			_drop_udp()

func poll() -> void:
	var t := now()
	var wall := Time.get_unix_time_from_system()
	var gap := maxf(t - _poll_t, wall - _poll_wall) if _poll_t > 0.0 else 0.0
	_poll_t = t
	_poll_wall = wall
	if ws != null:
		ws.poll()
		var st := ws.get_ready_state()
		if st == WebSocketPeer.STATE_OPEN:
			if state == "connecting":
				opened = true
				state = "hello"
				var h := {"v": 1, "proto": proto, "c": content, "name": nm, "plat": plat}
				if resuming and tok != "":
					h["resume"] = tok
				_ws_send(jframe(HELLO, h))
			while ws != null and ws.get_available_packet_count() > 0:
				_dispatch(ws.get_packet(), false)
		elif st == WebSocketPeer.STATE_CLOSED:
			_on_closed()
	elif state == "connecting" or state == "hello":
		_on_closed()
	if (state == "connecting" or state == "hello") and t - conn_t > CONNECT_TIMEOUT:
		_on_closed()
	if state == "closing" and (ws == null or t - close_t > 3.0):
		_drop_ws()
		state = "dead"
	while udp != null and udp.get_available_packet_count() > 0:
		var b := udp.get_packet()
		if t < _udp_block_until:
			continue                 # 测试：模拟 UDP 断了一会儿（debug_udp_blackhole）
		if udp.get_packet_ip() == udp_ip and udp.get_packet_port() == udp_port:
			_dispatch(b, true)
	# 主循环停过（切后台回来、锁屏醒来、同步载图卡顿）：攒下的包上面已经读完了，这里只发个 PING 探一下（_on_wake）
	if gap > 2.0:
		_on_wake(gap, t)
	if state == "lost":
		if t - lost_t > RESUME:
			state = "dead"
			_drop_udp()
			events.append(["lost", {}])
		elif t >= retry_t:
			retry_t = t + 1.0
			resuming = true
			_connect()
	if state != "ready":
		return
	# WebSocket 半断（切后台回来、换网络时 TCP 没收到断开通知）：10 秒没在 WebSocket 上收到任何帧（PING 的回包：只走 WebSocket 时每 2 秒、
	# UDP 加速时每 4 秒一个）→ 带 resume 重连。主循环刚停过的话，先等探测 PING 的回包（ws_probe_until）
	if t - ws_rx_t > WS_STALE and t > ws_probe_until:
		_count("ws_stale")
		_drop_ws()
		_on_closed()
		return
	# 保活 + 量延迟：只走 WebSocket 时每 2 秒一个 PING；UDP 加速时每 0.5 秒一个、走 UDP（服务器 2 秒内收到过我们的 UDP 包才用 UDP 发过来，
	# 我们 1.5 秒收不到 UDP 包就当下行断了，所以要勤一点），另外每 4 秒在 WebSocket 上也发一个（PONG 从同一条路回），确认 WebSocket 还活着
	var pb := PackedByteArray()
	if t - ping_t >= (0.5 if udp_state == "ok" else 2.0):
		ping_t = t
		pb.resize(4)
		pb.encode_u32(0, maxi(1, _ms()))
		_send_frame(frame(PING, pb), true)
	if udp_state == "ok" and t - ws_ping_t >= 4.0:
		ws_ping_t = t
		pb.resize(4)
		pb.encode_u32(0, maxi(1, _ms()))
		_ws_send(frame(PING, pb))
	# UDP 1.5 秒没收到任何包（只丢下行、换了网络 / IP、NAT 映射过期、切后台回来）：在 WebSocket 上发 UDP_OFF（服务器马上全改走 WebSocket，
	# 不再往收不到的 UDP 地址发），自己发 DATA 也改走 WebSocket（_send_frame），然后重新握手（服务器按新地址发挑战）
	if udp_state == "ok" and t - udp_rx > UDP_STALE:
		_count("udp_stale")
		if _ws_send(jframe(UDP_OFF, {})):
			_count("udp_off")
		udp_state = "hello"
		udp_tries = 0
		udp_t = -100.0
	# 握手：前 5 次每 0.3 秒一个，之后每秒一个，共 15 次（UDP 断一会儿又好了也能接上）；都没握上就先只用 WebSocket，
	# 5 / 15 / 30 秒后换一个新套接字再试
	if udp_state == "hello" and t - udp_t >= (0.3 if udp_tries < 5 else 1.0):
		if udp_tries >= 15:
			udp_fail_n += 1
			_drop_udp()
			udp_retry_t = t + [5.0, 15.0, 30.0][mini(udp_fail_n, 3) - 1]
			events.append(["udp_fail", {}])
		else:
			udp_tries += 1
			udp_t = t
			_udp_put(jframe(UDP_HELLO, {"tok": tok, "pad": "x".repeat(96)}))
	if udp_state == "off" and udp_retry_t > 0.0 and t >= udp_retry_t:
		udp_retry_t = 0.0
		_udp_start()

# 主循环停了 gap 秒（切后台回来 / 锁屏醒来 / 同步载图卡顿），攒下的包 poll 里已经读完了。WebSocket 可能已经半断（TCP 没收到断开通知），
# 也可能好好的：发一个 PING 探一下，5 秒内还没收到任何帧（WS_STALE 判断）才重连，不把正常的连接断掉。
# UDP 交给 1.5 秒的判断（发 UDP_OFF、重新握手；套接字坏了发不出去会换新的）
func _on_wake(_gap: float, t: float) -> void:
	_count("wake")
	if state != "ready":
		return
	ws_probe_until = t + 5.0
	ws_ping_t = t
	var pb := PackedByteArray()
	pb.resize(4)
	pb.encode_u32(0, maxi(1, _ms()))
	_ws_send(frame(PING, pb))

func _dispatch(b: PackedByteArray, via_udp: bool) -> void:
	if b.size() < 5 or b[0] != 0xE7 or b[1] != 0x41 or b[2] != 0x52 or b[3] != VER:
		_count("bad")
		return
	var op: int = b[4]
	_count("rx_udp" if via_udp else "rx_ws")
	if via_udp:
		udp_rx = now()
	else:
		ws_rx_t = now()
	if op == S_DATA:
		if b.size() >= 6:
			data.append([int(b[5]), b.slice(6)])
		return
	if op == PONG:
		if b.size() >= 9:
			var r := (_ms() - int(b.decode_u32(5))) & 0xFFFFFFFF
			if r < 10000:
				rtt_ms = float(r) if rtt_ms <= 0.0 else lerpf(rtt_ms, float(r), 0.25)
		return
	var j: Dictionary = {}
	if b.size() > 5:
		var v: Variant = JSON.parse_string(b.slice(5).get_string_from_utf8())
		if v is Dictionary:
			j = v
	match op:
		UDP_CHAL:
			if udp != null and tok != "":
				_udp_put(jframe(UDP_ACK, {"tok": tok, "n": String(j.get("n", ""))}))
		UDP_OK:
			if udp_state != "ok":
				udp_state = "ok"
				udp_fail_n = 0
				udp_rx = now()
				events.append(["udp_ok", {"port": udp_port}])
		WELCOME:
			tok = String(j.get("tok", ""))
			sid = _int(j.get("sid"))
			udp_port = _int(j.get("udp"))
			max_data = clampi(_int(j.get("max_data"), MAX_DATA), MAX_DATA, MAX_WS)
			var mu := _int(j.get("max_udp"), MAX_UDP)
			max_udp = mu if mu > 0 and mu <= 1494 else MAX_UDP
			state = "ready"
			if resuming:
				resuming = false
				if bool(j.get("resumed", false)):
					resumed += 1
					# 服务器眼里我们在哪个房间（不在房间里就没有 code）：Net 拿它和本机想在哪核对（Net._relay_reconcile）
					code = String(j.get("code", ""))
					peer = _int(j.get("peer"), -1) if code != "" else -1
					events.append(["resumed", j])
				else:
					# 会话已经没了（超过 15 秒 / 服务器重启）：不在房间里了
					code = ""
					peer = -1
					events.append(["gone", j])
			else:
				events.append(["welcome", j])
			_udp_start()
		OPENED, JOINED:
			code = String(j.get("code", ""))
			peer = _int(j.get("peer"), 0)
			events.append(["opened" if op == OPENED else "joined", j])
		CLOSED:
			code = ""
			peer = -1
			events.append(["closed", j])
		ROOMS:
			events.append(["rooms", j])
		PEER:
			events.append(["peer", j])
		ERROR:
			events.append(["error", j])

# ------------------------------------------------------------------ UDP 加速
func _udp_start() -> void:
	if not use_udp or udp_port <= 0:
		return
	if udp == null:
		var ip := host if host.is_valid_ip_address() else IP.resolve_hostname(host, IP.TYPE_IPV4)
		if ip == "" or ip.contains(":"):
			return
		udp = PacketPeerUDP.new()
		if udp.bind(0, "0.0.0.0") != OK:
			udp = null
			return
		udp_ip = ip
	udp.set_dest_address(udp_ip, udp_port)
	udp_state = "hello"
	udp_tries = 0
	udp_t = -100.0
	udp_retry_t = 0.0

func _udp_put(f: PackedByteArray) -> bool:
	if udp == null:
		return false
	if udp.put_packet(f) == OK:
		udp_err = 0
		return true
	udp_err += 1
	_count("udp_err")
	if udp_err >= 3:
		# 连着发不出去（手机换了网络，旧套接字不能用了）：换一个新套接字重新握手
		udp_err = 0
		_drop_udp()
		_udp_start()
	return false

# ------------------------------------------------------------------ 发
func _send_frame(f: PackedByteArray, rt := false) -> bool:
	if rt and udp_state == "ok" and now() - udp_rx < UDP_STALE and _udp_put(f):
		_count("tx_udp")
		return true
	return _ws_send(f, rt)

func _ws_send(f: PackedByteArray, rt := false) -> bool:
	if ws == null or ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	if rt and ws.get_current_outbound_buffered_amount() > 64 * 1024:
		_count("drop_slow")          # 网络卡住了：实时数据旧了也没用，不往里堆
		return false
	if ws.send(f, WebSocketPeer.WRITE_MODE_BINARY) != OK:
		_count("tx_fail")
		return false
	_count("tx_ws")
	return true

func is_ready() -> bool:
	return state == "ready"

# 一个 LAN 包发给 peer（客户端只能发给 0 = 房主；房主发给 1–7）。ws_only = 必须走 WebSocket（LEAVE：要和后面的 KICK / LEAVE 保持先后）
# 超过 max_udp（1200）的包（5–8 人房间的 ROOM_STATE）走 WebSocket；超过 max_data（16000，老服务器 1400）的发不了（计数）
func send_data(to: int, pkt: PackedByteArray, ws_only := false) -> bool:
	if pkt.size() > max_data:
		_count("too_big")
		return false
	var big := pkt.size() > max_udp
	if big:
		_count("tx_big")
	var f := frame(DATA, PackedByteArray([to & 0xFF]))
	f.append_array(pkt)
	return _send_frame(f, not ws_only and not big)

func list_rooms() -> void:
	_ws_send(jframe(LIST, {}))

func open_room(info: Dictionary) -> void:
	_ws_send(jframe(OPEN, info))

func join_room(c: String) -> void:
	_ws_send(jframe(JOIN, {"code": c}))

func room_info(info: Dictionary) -> void:
	_ws_send(jframe(ROOM, info))

func kick(p: int, ban: bool) -> void:
	_ws_send(jframe(KICK, {"peer": p, "ban": ban}))

# 举报所在房间的房主（客户端查房主到 20 分时，在 LEAVE 之前发，规格13 §4.4）。原因最多 60 个字
func report(reason: String) -> void:
	if code == "":
		return
	_count("report")
	_ws_send(jframe(REPORT, {"reason": reason.substr(0, 60)}))

# 离开房间（房主 = 关房），连接留着（回列表、再建 / 再加入）
func leave_room() -> void:
	if code != "":
		_ws_send(jframe(LEAVE, {}))
	code = ""
	peer = -1

# 关掉连接：发完 LEAVE 和关闭帧（Net 接着 poll 到关完或 3 秒）
func close() -> void:
	if state == "dead" or state == "closing":
		return
	if ws != null and ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		if code != "":
			_ws_send(jframe(LEAVE, {}))
		ws.close(1000, "")
		state = "closing"
		close_t = now()
	else:
		_drop_ws()
		state = "dead"
	_drop_udp()
	code = ""
	peer = -1

# 测试：模拟断网（不发关闭帧直接断开），之后自动续上
func debug_drop() -> void:
	if ws == null or state != "ready":
		return
	_drop_ws()
	_on_closed()

# 测试：这么多秒里收到的 UDP 包全丢掉（模拟只丢下行 / 手机换网络）：1.5 秒后发 UDP_OFF、DATA 改走 WebSocket、重新握手，恢复后再走 UDP
var _udp_block_until := 0.0

func debug_udp_blackhole(sec: float) -> void:
	_udp_block_until = now() + sec

func take_events() -> Array:
	var e := events
	events = []
	return e

func take_data() -> Array:
	var d := data
	data = []
	return d

func status_text() -> String:
	match state:
		"connecting", "hello":
			return "正在连接联网服务器…"
		"ready":
			return "已连接服务器 · 延迟 %d ms%s" % [roundi(rtt_ms), " · UDP 加速" if udp_state == "ok" else ""]
		"lost":
			return "网络断了，正在重连…"
	return "没连上联网服务器"
