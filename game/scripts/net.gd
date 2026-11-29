class_name Net
extends Node
# 局域网联机：和 Windows / Mac 版（UE）互通。协议见 UE 工程 Tools/net/LAN_PROTOCOL.md，
# 行为和 UE 的 Net/ApexNetSession.cpp 一一对应（找房间、开房、加入、房间状态机、车辆记录收发和外推）。
# 坐标：协议用 UE 世界坐标（米，Z 向上）；Godot 里点和方向都按 (x, z, y) 互换，和地图导出一致。

const PROTO := 1
const BASE_PORT := 47820
const NUM_PORTS := 8
const MAX_PLAYERS := 8
const REC := 60
const CONTENT := "2.11"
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

var role: int = Role.NONE
var sock: PacketPeerUDP = null
var port := 0
var slot := -1
var token := 0
var local := {"name": "车手", "car": "HeroCar", "paint": 0, "plat": "", "ready": false, "loaded": "", "finish_ms": -1, "best_ms": -1, "drift": 0}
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

# 房主
var peers := {}                # 槽 -> {ip, port, token, heard, car, car_t}
var dirty := false
var last_state := 0.0
var last_cars := 0.0
var phase_t := 0.0
var first_fin := 0.0
# 客户端
var host_ip := ""
var host_port := 0
var join_t := 0.0
var last_join := 0.0
var last_heard := 0.0
var last_player := 0.0
var last_ping := 0.0
var player_dirty := false
var go_known := false
var seen_self := false
# 本地车
var last_car_send := 0.0
var car_seq := 0
var host_car := {}             # 房主自己的最新记录
# 找房间
var bcast: Array = []          # [ip, port]
var sweep: Array = []
var manual: Array = []
var sweep_i := 0
var sweep_t := -100.0          # 这一轮扫描开始的时刻
var sweep_last := 0.0
var sweep_acc := 0.0
const SWEEP_RATE := 32.0       # 每秒最多扫多少个地址（见 _tick_browse）
var last_bcast := -100.0
var last_targets := -100.0
# 远端车
var tracks := {}
var _clock0 := 0.0

func _init() -> void:
	_clock0 = now()
	local["plat"] = plat()

static func now() -> float:
	return Time.get_ticks_usec() / 1000000.0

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

# ------------------------------------------------------------------ 端口
func _open(host_port_wanted: bool) -> bool:
	_close()
	var tries := NUM_PORTS if host_port_wanted else 1
	for i in tries:
		var s := PacketPeerUDP.new()
		s.set_broadcast_enabled(true)
		var err := s.bind(BASE_PORT + i if host_port_wanted else 0, "0.0.0.0", 512 * 1024)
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

func _send(ip: String, p: int, type: int, payload: PackedByteArray) -> void:
	if sock == null or ip == "":
		return
	var b := PackedByteArray([65, 80, 88, 68, PROTO, type, 0, 0])
	b.append_array(payload)
	sock.set_dest_address(ip, p)
	sock.put_packet(b)

func _send_json(ip: String, p: int, type: int, d: Dictionary) -> void:
	_send(ip, p, type, JSON.stringify(d).to_utf8_buffer())

# ------------------------------------------------------------------ 每帧
func _process(_dt: float) -> void:
	var t := now()
	if sock == null and (browsing or role != Role.NONE):
		if not _open(role == Role.HOST) and role != Role.NONE:
			_end("无法打开网络端口")
	_receive()
	if browsing:
		_tick_browse(t)
	if role == Role.HOST:
		_host_tick(t)
	elif role == Role.CLIENT:
		_client_tick(t)

func _receive() -> void:
	var guard := 0
	while sock != null and sock.get_available_packet_count() > 0 and guard < 1024:
		guard += 1
		var pkt := sock.get_packet()
		var ip := sock.get_packet_ip()
		var p := sock.get_packet_port()
		if pkt.size() < 8 or pkt[0] != 65 or pkt[1] != 80 or pkt[2] != 88 or pkt[3] != 68 or pkt[4] != PROTO:
			continue
		_handle(pkt[5], pkt.slice(8), ip, p)

func _json(b: PackedByteArray) -> Dictionary:
	var v = JSON.parse_string(b.get_string_from_utf8())
	return v if v is Dictionary else {}

func _handle(type: int, pl: PackedByteArray, ip: String, p: int) -> void:
	var t := now()
	var from_host := role == Role.CLIENT and ip == host_ip and p == host_port
	if from_host:
		last_heard = t
	match type:
		DISCOVER:
			if role == Role.HOST:
				_send_json(ip, p, ROOM, _summary())
		ROOM:
			if browsing:
				_on_room(_json(pl), ip, p)
		JOIN:
			if role == Role.HOST:
				_host_join(_json(pl), ip, p)
		JOIN_RESULT:
			if from_host:
				_client_join_result(_json(pl))
		PLAYER:
			if role == Role.HOST:
				_host_player(_json(pl), ip, p)
		ROOM_STATE:
			if from_host and slot >= 0:
				_client_state(_json(pl))
		LEAVE:
			if role == Role.HOST:
				_host_leave(_json(pl), ip, p)
			elif from_host:
				var j := _json(pl)
				if j.get("closed", false):
					_end("房主关闭了房间")
				elif j.get("kick", false):
					_end(String(j.get("reason", "你已被移出房间")))
		PING:
			if role == Role.HOST and pl.size() >= 4:
				var b := StreamPeerBuffer.new()
				b.big_endian = false
				b.put_data(pl.slice(0, 4))
				b.put_u32(ms())
				_send(ip, p, PONG, b.data_array)
				var s := _peer_by_addr(ip, p)
				if s >= 0:
					peers[s]["heard"] = t
		PONG:
			if from_host and pl.size() >= 8:
				var b := StreamPeerBuffer.new()
				b.big_endian = false
				b.data_array = pl
				var sent := b.get_u32() / 1000.0 + _clock0
				var r := clampf((t - sent) * 1000.0, 0.0, 5000.0)
				rtt_ms = r if rtt_ms <= 0.0 else lerpf(rtt_ms, r, 0.25)
		CAR:
			if role == Role.HOST and pl.size() >= REC:
				_host_car(pl, ip, p)
		CARS:
			if from_host and slot >= 0 and pl.size() >= 1:
				var n: int = pl[0]
				for i in n:
					if pl.size() < 1 + (i + 1) * REC:
						break
					var r := read_rec(pl.slice(1 + i * REC, 1 + (i + 1) * REC))
					if r.is_empty() or int(r["slot"]) == slot:
						continue
					_add_remote(r, t)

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
	b.put_u8(0)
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
	if int(r["slot"]) >= MAX_PLAYERS or f.length_squared() < 0.25 or u.length_squared() < 0.25:
		return {}
	var pv: Vector3 = r["pos"]
	var vv: Vector3 = r["vel"]
	if not (is_finite(pv.x) and is_finite(pv.y) and is_finite(pv.z) and is_finite(vv.x) and is_finite(vv.y) and is_finite(vv.z) and is_finite(float(r["yaw"]))):
		return {}
	r["fwd"] = f.normalized()
	r["up"] = u.normalized()
	return r

# UE 坐标（米）<-> Godot
static func to_g(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, v.y)

static func to_ue(v: Vector3) -> Vector3:
	return Vector3(v.x, v.z, v.y)

# ------------------------------------------------------------------ 找房间
func start_browse() -> void:
	browsing = true
	rooms.clear()
	last_targets = -100.0
	last_bcast = -100.0
	sweep_t = -100.0
	sweep_last = now()
	sweep_acc = 0.0
	if sock == null:
		_open(role == Role.HOST)

func stop_browse() -> void:
	browsing = false
	if role == Role.NONE:
		_close()

static func _private(ip: String) -> bool:
	var p := ip.split(".")
	if p.size() != 4:
		return false
	var a := int(p[0])
	var b := int(p[1])
	return a == 10 or (a == 172 and b >= 16 and b <= 31) or (a == 192 and b == 168)

static func local_ipv4() -> Array:
	var out := []
	for ip in IP.get_local_addresses():
		if _private(ip) and not out.has(ip):
			out.append(ip)
	# 家用路由多是 192.168.x，其次 10.x；172.16–31 常是 Docker / WSL 之类的虚拟网卡，放最后
	out.sort_custom(func(a, b): return _ip_rank(a) < _ip_rank(b))
	return out

static func _ip_rank(ip: String) -> int:
	if ip.begins_with("192.168."):
		return 0
	if ip.begins_with("10."):
		return 1
	return 2

func local_address() -> String:
	var l := local_ipv4()
	var s: String = l[0] if l.size() > 0 else "127.0.0.1"
	if role == Role.HOST and port != BASE_PORT and port > 0:
		s += ":%d" % port
	return s

func _build_targets() -> void:
	bcast.clear()
	sweep.clear()
	var mine := local_ipv4()
	for k in NUM_PORTS:
		var pp := BASE_PORT + k
		bcast.append(["255.255.255.255", pp])
		bcast.append(["127.0.0.1", pp])
		for ip in mine:
			var q: PackedStringArray = ip.split(".")
			bcast.append(["%s.%s.%s.255" % [q[0], q[1], q[2]], pp])
	for k in mini(1, mine.size()):
		var q: PackedStringArray = mine[k].split(".")
		for h in range(1, 255):
			var ip := "%s.%s.%s.%d" % [q[0], q[1], q[2], h]
			if ip != mine[k]:
				sweep.append([ip, BASE_PORT])
	last_targets = now()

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
	if t - last_targets > 10.0:
		_build_targets()
	var pl := JSON.stringify({"c": CONTENT}).to_utf8_buffer()
	if t - last_bcast >= 1.5:
		last_bcast = t
		for a in bcast + manual:
			_send(a[0], a[1], DISCOVER, pl)
	# /24 单播扫描（iOS 没有多播权限，收发不了广播，只能靠它找到别人 / 被别人找到）：只扫主网段，每秒最多 SWEEP_RATE 个，
	# 一轮约 8 秒。不能快：发给不存在的地址时，包要在系统里等约 3 秒 ARP 超时才释放、一直占着套接字发送缓冲；
	# 缓冲满了 Godot 的 put_packet 会原地空转等（CI 实测整个游戏每 3 秒卡 2.7 秒，安卓同样是 Linux 内核）
	if sweep_i >= sweep.size() and t - sweep_t >= 8.0:
		sweep_i = 0
		sweep_t = t
	sweep_acc = minf(sweep_acc + (t - sweep_last) * SWEEP_RATE, 4.0)
	sweep_last = t
	while sweep_acc >= 1.0 and sweep_i < sweep.size():
		_send(sweep[sweep_i][0], sweep[sweep_i][1], DISCOVER, pl)
		sweep_i += 1
		sweep_acc -= 1.0
	rooms = rooms.filter(func(r): return t - float(r["seen"]) <= 3.5)

func _on_room(j: Dictionary, ip: String, p: int) -> void:
	var id := int(j.get("room", 0))
	if id == 0 or (role == Role.HOST and id == int(room.get("room", -1))):
		return
	var r = null
	for x in rooms:
		if int(x["room"]) == id:
			r = x
	if r == null:
		r = {"room": id}
		rooms.append(r)
	if not r.has("ip") or not ip.begins_with("127."):
		r["ip"] = ip
		r["port"] = p
	for k in ["name", "host_name", "map", "mode", "phase", "plat", "c"]:
		r[k] = String(j.get(k, ""))
	r["players"] = int(j.get("players", 0))
	r["max"] = int(j.get("max", 8))
	r["seen"] = now()

# ------------------------------------------------------------------ 房主
func host(room_name: String, map_id: String, mode: String, weather: int) -> bool:
	leave()
	role = Role.HOST
	if not _open(true):
		role = Role.NONE
		end_reason = "无法打开网络端口 47820–47827"
		return false
	var t := now()
	var free := mode == "free" or map_id == "TrainingPark"
	room = {"room": (randi() & 0x7FFFFFFF) | 1, "rev": 1, "race": 0, "name": room_name if room_name != "" else "%s 的房间" % local["name"],
		"map": map_id, "mode": "free" if free else "race", "laps": 3, "weather": clampi(weather, 0, 2), "phase": "lobby", "go_ms": 0, "end_ms": -1, "max": MAX_PLAYERS, "players": []}
	browsing = false
	race_id = 0
	slot = 0
	token = randi() | 1
	peers.clear()
	tracks.clear()
	host_car = {}
	phase_t = t
	dirty = true
	_host_sync_self()
	log_line("host room map=%s mode=%s port=%d" % [map_id, room["mode"], port])
	return true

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
		me = {"slot": 0, "ping": 0, "rank": 0, "dnf": false}
		room["players"].append(me)
	var ch := false
	for k in ["name", "car", "paint", "plat", "ready", "loaded", "finish_ms", "best_ms", "drift"]:
		if me.get(k) != local[k]:
			me[k] = local[k]
			ch = true
	if ch:
		_touch()

func host_config(map_id: String, mode: String, weather: int) -> void:
	if role != Role.HOST or phase() != "lobby":
		return
	room["map"] = map_id
	room["mode"] = "free" if (mode == "free" or map_id == "TrainingPark") else "race"
	room["weather"] = clampi(weather, 0, 2)
	_touch()

func host_start() -> bool:
	if role != Role.HOST or phase() != "lobby":
		return false
	race_id += 1
	room["race"] = race_id
	for p in room["players"]:
		p["loaded"] = ""
		p["finish_ms"] = -1
		p["best_ms"] = -1
		p["drift"] = 0
		p["rank"] = 0
		p["dnf"] = false
	for s in peers:
		peers[s]["car"] = {}
	local["loaded"] = ""
	clear_result()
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
		"lobby", "loading":
			go_time = 0.0
			end_time = 0.0
			first_fin = 0.0
	_touch()

func _car_of(s: int) -> Dictionary:
	if s == 0:
		return host_car
	return peers[s]["car"] if peers.has(s) else {}

func _ranks() -> void:
	var arr: Array = room["players"].duplicate()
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

func _host_tick(t: float) -> void:
	_host_sync_self()
	for s in peers.keys():
		var p := _player(s)
		var ld: bool = phase() == "loading" or (phase() != "lobby" and String(p.get("loaded", "")) != String(room["map"]))
		if t - float(peers[s]["heard"]) > (30.0 if ld else 8.0):
			log_line("timeout slot=%d" % s)
			_remove(s)
	match phase():
		"loading":
			var all := true
			for p in room["players"]:
				all = all and String(p["loaded"]) == String(room["map"])
			if all:
				_set_phase("countdown" if room["mode"] == "race" else "free")
			elif t - phase_t > 40.0:
				for p in room["players"].duplicate():
					if int(p["slot"]) != 0 and String(p["loaded"]) != String(room["map"]):
						_kick(int(p["slot"]), "加载地图超时")
		"countdown":
			if t >= go_time:
				_set_phase("race")
		"race":
			var done := 0
			for p in room["players"]:
				if int(p["finish_ms"]) >= 0:
					done += 1
			if done > 0 and first_fin <= 0.0:
				first_fin = t
				end_time = t + 60.0
				_touch()
			_ranks()
			if done == room["players"].size() or (end_time > 0.0 and t >= end_time):
				_set_phase("results")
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
	return d

func _host_send_state(t: float) -> void:
	var raw := JSON.stringify(_state_json(t)).to_utf8_buffer()
	for s in peers:
		_send(peers[s]["ip"], peers[s]["port"], ROOM_STATE, raw)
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
		_send(peers[s]["ip"], peers[s]["port"], CARS, pl)

func _peer_by_addr(ip: String, p: int) -> int:
	for s in peers:
		if peers[s]["ip"] == ip and int(peers[s]["port"]) == p:
			return s
	return -1

func _remove(s: int) -> void:
	peers.erase(s)
	tracks.erase(s)
	var arr: Array = room["players"]
	for i in range(arr.size() - 1, -1, -1):
		if int(arr[i]["slot"]) == s:
			arr.remove_at(i)
	_touch()

func _kick(s: int, why: String) -> void:
	if peers.has(s):
		for _k in 2:
			_send_json(peers[s]["ip"], peers[s]["port"], LEAVE, {"kick": true, "reason": why})
	log_line("kick slot=%d %s" % [s, why])
	_remove(s)

func _summary() -> Dictionary:
	return {"room": room["room"], "name": room["name"], "host_name": local["name"], "map": room["map"], "mode": room["mode"], "laps": 3,
		"phase": phase(), "players": room["players"].size(), "max": MAX_PLAYERS, "c": CONTENT, "port": port, "plat": local["plat"]}

func _host_join(j: Dictionary, ip: String, p: int) -> void:
	if j.is_empty():
		return
	var t := now()
	var tok := int(j.get("token", 0))
	for s in peers:
		if int(peers[s]["token"]) == tok:
			peers[s]["ip"] = ip
			peers[s]["port"] = p
			peers[s]["heard"] = t
			_send_json(ip, p, JOIN_RESULT, {"ok": true, "slot": s, "token": tok})
			return
	var why := ""
	if String(j.get("c", "")) != CONTENT:
		why = "version"
	elif phase() != "lobby" and phase() != "free":
		why = "racing"
	elif room["players"].size() >= MAX_PLAYERS:
		why = "full"
	if why != "":
		_send_json(ip, p, JOIN_RESULT, {"ok": false, "reason": why, "token": tok})
		log_line("reject %s:%d %s" % [ip, p, why])
		return
	var s := 1
	while not _player(s).is_empty():
		s += 1
	peers[s] = {"ip": ip, "port": p, "token": tok, "heard": t, "car": {}, "car_t": 0.0}
	room["players"].append({"slot": s, "name": _clean(String(j.get("name", ""))), "car": String(j.get("car", "HeroCar")), "paint": int(j.get("paint", 0)),
		"plat": String(j.get("plat", "")), "ready": false, "loaded": "", "ping": 0, "finish_ms": -1, "best_ms": -1, "drift": 0, "rank": 0, "dnf": false})
	room["players"].sort_custom(func(a, b): return int(a["slot"]) < int(b["slot"]))
	_send_json(ip, p, JOIN_RESULT, {"ok": true, "slot": s, "token": tok})
	log_line("join slot=%d from %s:%d" % [s, ip, p])
	_touch()

func _host_player(j: Dictionary, ip: String, p: int) -> void:
	if j.is_empty():
		return
	var tok := int(j.get("token", 0))
	var s := -1
	for k in peers:
		if int(peers[k]["token"]) == tok:
			s = k
	if s < 0:
		return
	peers[s]["heard"] = now()
	peers[s]["ip"] = ip
	peers[s]["port"] = p
	var pl := _player(s)
	pl["ping"] = int(j.get("ping", pl.get("ping", 0)))
	var ch := false
	for k in ["name", "car", "paint", "ready"]:
		if j.has(k):
			var v = _clean(String(j[k])) if k == "name" else j[k]
			if k == "paint":
				v = int(v)
			if pl.get(k) != v:
				pl[k] = v
				ch = true
	if int(j.get("race", -1)) == race_id and phase() != "lobby":
		var ld := String(j.get("loaded", ""))
		if ld != pl["loaded"]:
			pl["loaded"] = ld
			ch = true
		if phase() == "race":
			for k in ["finish_ms", "best_ms", "drift"]:
				var v := int(j.get(k, pl[k]))
				if v != int(pl[k]):
					pl[k] = v
					ch = true
	if ch:
		_touch()

func _host_car(pl: PackedByteArray, ip: String, p: int) -> void:
	var s := _peer_by_addr(ip, p)
	if s < 0:
		return
	var r := read_rec(pl.slice(0, REC))
	if r.is_empty():
		return
	r["slot"] = s
	var t := now()
	peers[s]["heard"] = t
	var old: Dictionary = peers[s]["car"]
	if not old.is_empty() and _seq_newer(int(r["seq"]), int(old["seq"])) == false:
		return
	peers[s]["car"] = r
	peers[s]["car_t"] = t
	_add_remote(r, t)

func _host_leave(j: Dictionary, ip: String, p: int) -> void:
	var tok := int(j.get("token", 0))
	for s in peers.keys():
		if int(peers[s]["token"]) == tok or (peers[s]["ip"] == ip and int(peers[s]["port"]) == p):
			log_line("leave slot=%d" % s)
			_remove(s)
			return

static func _clean(s: String) -> String:
	var n := s.strip_edges().replace("\"", "")
	if n.length() > 16:
		n = n.substr(0, 16)
	return n if n != "" else "玩家"

static func _seq_newer(a: int, b: int) -> bool:
	var d := (a - b) & 0xFFFF
	return d != 0 and d < 0x8000

# ------------------------------------------------------------------ 客户端
func join(r: Dictionary) -> void:
	leave()
	role = Role.CLIENT
	slot = -1
	token = randi() | 1
	host_ip = String(r["ip"])
	host_port = int(r["port"])
	if sock == null and not _open(false):
		_end("无法打开网络端口")
		return
	var t := now()
	join_t = t
	last_join = -100.0
	last_heard = t
	rtt_ms = 0.0
	seen_self = false
	room = {"name": r.get("name", ""), "map": r.get("map", "FujiSakura"), "mode": r.get("mode", "race"), "phase": "lobby", "players": []}
	tracks.clear()
	browsing = false
	log_line("join -> %s:%d" % [host_ip, host_port])

func _player_json() -> Dictionary:
	return {"slot": slot, "token": token, "race": race_id, "name": local["name"], "car": local["car"], "paint": local["paint"], "plat": local["plat"],
		"ready": local["ready"], "loaded": local["loaded"], "ping": roundi(rtt_ms), "finish_ms": local["finish_ms"], "best_ms": local["best_ms"], "drift": local["drift"]}

func _client_tick(t: float) -> void:
	if slot < 0:
		if t - last_join >= 0.3:
			last_join = t
			_send_json(host_ip, host_port, JOIN, {"token": token, "name": local["name"], "car": local["car"], "paint": local["paint"], "plat": local["plat"], "c": CONTENT})
		if t - join_t > 5.0:
			_end("连接房间超时：确认在同一个局域网，并允许了“查找本地网络设备”")
		return
	var limit := 30.0 if phase() == "loading" else 8.0
	if t - last_heard > limit:
		_end("和房主的连接断开了")
		return
	if player_dirty or t - last_player >= 0.5:
		_send_json(host_ip, host_port, PLAYER, _player_json())
		last_player = t
		player_dirty = false
	if t - last_ping >= 1.0:
		last_ping = t
		var b := StreamPeerBuffer.new()
		b.big_endian = false
		b.put_u32(ms())
		_send(host_ip, host_port, PING, b.data_array)

func _client_join_result(j: Dictionary) -> void:
	if j.is_empty() or slot >= 0 or int(j.get("token", 0)) != token:
		return
	if j.get("ok", false):
		slot = int(j.get("slot", -1))
		last_heard = now()
		player_dirty = true
		log_line("joined slot=%d" % slot)
		return
	match String(j.get("reason", "")):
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
	seen_self = true
	var nr := int(j.get("race", race_id))
	if nr != race_id:
		race_id = nr
		player_dirty = true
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
	var keep := {}
	for p in j.get("players", []):
		keep[int(p["slot"])] = true
	for s in tracks.keys():
		if not keep.has(s):
			tracks.erase(s)
	room = j

# ------------------------------------------------------------------ 本地玩家
func set_profile(n: String, car_id: String, paint: int) -> void:
	var c := _clean(n)
	if c != local["name"] or car_id != local["car"] or paint != int(local["paint"]):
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

func clear_result() -> void:
	local["finish_ms"] = -1
	local["best_ms"] = -1
	local["drift"] = 0
	player_dirty = true

# 本地车状态（Godot 坐标；内部换成协议坐标）。房主每帧更新，客户端 30Hz 发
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
		"rpm": int(info.get("rpm", 0)), "gear": int(info.get("gear", 1)), "lap": int(info.get("lap", 0)), "dist": float(info.get("dist", 0.0)), "skid": float(info.get("skid", 0.0))}
	if role == Role.HOST:
		r["_t"] = t
		host_car = r
	else:
		_send(host_ip, host_port, CAR, write_rec(r))

# ------------------------------------------------------------------ 离开 / 结束
func leave() -> void:
	if role == Role.NONE:
		return
	if role == Role.HOST:
		for _k in 3:
			for s in peers:
				_send_json(peers[s]["ip"], peers[s]["port"], LEAVE, {"closed": true})
	elif host_ip != "":
		for _k in 3:
			_send_json(host_ip, host_port, LEAVE, {"slot": slot, "token": token})
	_end("")

func _end(reason: String) -> void:
	log_line("end session: " + reason)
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
	local["ready"] = false
	local["loaded"] = ""
	clear_result()
	end_reason = reason
	if not browsing:
		_close()

# ------------------------------------------------------------------ 远端车：时钟对齐 + 插值 / 外推（Godot 坐标）
func _add_remote(r: Dictionary, recv_t: float) -> void:
	recv_count += 1
	var s := int(r["slot"])
	if not tracks.has(s):
		tracks[s] = {"snaps": [], "off_min": 1e18, "off_prev": 1e18, "win": 0.0, "seq": 0, "has": false, "tele": -1.0}
	var tr: Dictionary = tracks[s]
	if tr["has"] and not _seq_newer(int(r["seq"]), int(tr["seq"])):
		return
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
