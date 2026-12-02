class_name Save
extends RefCounted
# 存档：user://apex.cfg

static var map := 0
static var car := 0
static var paints: Array = [0, 5, 6, 3, 2, 4, 7]
static var weather: Array = [0, 0, 0, 0]
static var mode := 0
static var assist := 0
static var steer_mode := 0       # 0 滑动 1 按键 2 重力感应
static var steer_sens := 1.0
static var auto_throttle := false
static var quality := 1
static var show_fps := true
static var sound := true
static var haptics := true
static var director := true
static var fullscreen := true    # 只有桌面版用
static var best: Dictionary = {}
static var net_name := ""       # 局域网联机显示的名字（第一次进联机时自动起一个）
static var recent_hosts: Array = []   # 最近成功加入过的房主 IP（最多 8 个，新的在前；找房间时也发 DISCOVER）
static var salt := ""           # 设备盐（第一次运行随机生成）：纪录签名 HMAC(SECRET, 盐 + 纪录) 用，见 Guard.sign_best
static var path := "user://apex.cfg"
static var persist := true

static func load_cfg() -> void:
	var c := ConfigFile.new()
	if c.load(path) != OK:
		return
	map = clampi(c.get_value("g", "map", map), 0, GameData.MAPS.size() - 1)
	car = clampi(c.get_value("g", "car", car), 0, GameData.cars.size() - 1)
	var p: Array = c.get_value("g", "paints", paints)
	if p.size() == GameData.cars.size():
		paints = p
	var w: Array = c.get_value("g", "weather", weather)
	if w.size() == GameData.MAPS.size():
		weather = w
	mode = clampi(c.get_value("g", "mode", mode), 0, 1)
	assist = clampi(c.get_value("s", "assist", assist), 0, 2)
	steer_mode = clampi(c.get_value("s", "steer_mode", steer_mode), 0, 2)
	steer_sens = clampf(c.get_value("s", "steer_sens", steer_sens), 0.5, 2.0)
	auto_throttle = c.get_value("s", "auto_throttle", auto_throttle)
	quality = clampi(c.get_value("s", "quality", quality), 0, 2)
	show_fps = c.get_value("s", "show_fps", show_fps)
	sound = c.get_value("s", "sound", sound)
	haptics = c.get_value("s", "haptics", haptics)
	director = c.get_value("s", "director", director)
	fullscreen = c.get_value("s", "fullscreen", fullscreen)
	var bv: Variant = c.get_value("g", "best", best)
	best = bv if bv is Dictionary else {}
	net_name = String(c.get_value("n", "name", net_name)).substr(0, 16)
	var rh: Variant = c.get_value("n", "recent", [])
	recent_hosts = []
	if rh is Array:
		for ip in rh:
			if String(ip).is_valid_ip_address() and recent_hosts.size() < 8:
				recent_hosts.append(String(ip))
	# 纪录签名：有盐（新版写过）却对不上 = 存档被改 → 清掉纪录、界面提示一次。没有盐的旧存档照收，下次保存时补签
	salt = String(c.get_value("g", "salt", ""))
	if salt != "" and not best.is_empty() and String(c.get_value("g", "best_sig", "")) != Guard.sign_best(salt, best):
		best = {}
		Guard.save_reset = true
		print("[GUARD] ", Guard.SAVE_RESET_TEXT)

static func store() -> void:
	if not persist:
		return
	var c := ConfigFile.new()
	c.set_value("g", "map", map)
	c.set_value("g", "car", car)
	c.set_value("g", "paints", paints)
	c.set_value("g", "weather", weather)
	c.set_value("g", "mode", mode)
	c.set_value("s", "assist", assist)
	c.set_value("s", "steer_mode", steer_mode)
	c.set_value("s", "steer_sens", steer_sens)
	c.set_value("s", "auto_throttle", auto_throttle)
	c.set_value("s", "quality", quality)
	c.set_value("s", "show_fps", show_fps)
	c.set_value("s", "sound", sound)
	c.set_value("s", "haptics", haptics)
	c.set_value("s", "director", director)
	c.set_value("s", "fullscreen", fullscreen)
	c.set_value("g", "best", best)
	if salt == "":
		salt = Guard.new_salt()
	c.set_value("g", "salt", salt)
	c.set_value("g", "best_sig", Guard.sign_best(salt, best))
	c.set_value("n", "name", net_name)
	c.set_value("n", "recent", recent_hosts)
	c.save(path)

# 加入房间成功：记下房主地址（最多 8 个，新的在前）
static func add_recent_host(ip: String) -> void:
	if not ip.is_valid_ip_address() or ip.begins_with("127."):
		return
	recent_hosts.erase(ip)
	recent_hosts.push_front(ip)
	while recent_hosts.size() > 8:
		recent_hosts.pop_back()
	store()

static func record(key: String, v: float, lower_better := false) -> bool:
	var old: float = best.get(key, 0.0)
	# 本机自检发现修改（或房主自查发现自己的车数据异常）：本次运行不写纪录
	if v <= 0.0 or Guard.records_off:
		return false
	if old <= 0.0 or (v < old if lower_better else v > old):
		best[key] = v
		store()
		return true
	return false
