class_name Save
extends RefCounted

const CarTune = preload("res://scripts/car_tune.gd")
# 存档：user://apex.cfg

static var map := 0
static var car := 0
# 按车型 ID 保存。每项占两位，低位起依次为轮毂、尾翼、车高、氮气和胎烟。
static var kits := {}
static var tunes := {}
static var active_tunes := {}
static var training := {}
static var tuning_laps := {}

static func tuning_slot(id: String) -> int:
	var s: Variant = active_tunes.get(id)
	return s if s is int and s >= 0 and s < CarTune.SLOTS.size() else 0

# 方案 A 沿用原车型键，旧档没有选中项时直接读 A。
static func _tune_key(id: String, slot: int) -> String:
	if slot == -1:
		slot = tuning_slot(id)
	return id + "@" + CarTune.SLOTS[slot] if slot > 0 and slot < CarTune.SLOTS.size() else id

static func tune_for(factory: Dictionary, slot := -1) -> Array:
	var points: Variant = tunes.get(_tune_key(factory.id, slot), CarTune.STOCK)
	return points.duplicate() if CarTune.valid(points, factory.top) else CarTune.STOCK.duplicate()

static func kit_for(id: String, slot := -1) -> int:
	var value: Variant = kits.get(_tune_key(id, slot), 0)
	return clampi(int(value), 0, 1023) if value is int else 0

static func tuning_set_for(factory: Dictionary) -> Array:
	var drafts := []
	for i in CarTune.SLOTS.size():
		drafts.append({"points": tune_for(factory, i), "kit": kit_for(factory.id, i)})
	return drafts

# 同车型、同方案、同辅助和变速箱才比较实测。只改外观可以沿用纪录。
static func _training_key(id: String, slot: int, handling: int, gearbox: bool) -> String:
	return "%s/%d/%d" % [_tune_key(id, slot), handling, int(gearbox)]

static func training_for(factory: Dictionary, slot: int, handling: int, gearbox: bool) -> Vector2:
	var record: Variant = training.get(_training_key(factory.id, slot, handling, gearbox))
	if not record is Dictionary or record.get("points") != tune_for(factory, slot):
		return Vector2.ZERO
	var pair: Variant = record.get("best")
	if not pair is Vector2 or not pair.is_finite() or pair.x < 0.0 or pair.y < 0.0:
		return Vector2.ZERO
	return pair

static func set_training(factory: Dictionary, slot: int, handling: int, gearbox: bool, pair: Vector2) -> void:
	training[_training_key(factory.id, slot, handling, gearbox)] = {"points": tune_for(factory, slot), "best": pair}

static func tuning_lap_key(map_id: String, id: String, slot: int) -> String:
	return map_id + "/" + _training_key(id, slot, assist, manual)

static func tuning_lap_for(map_id: String, factory: Dictionary, slot: int) -> float:
	var lap: Variant = tuning_laps.get(tuning_lap_key(map_id, factory.id, slot))
	if not lap is Dictionary or not lap.get("points") is Array or lap.points != tune_for(factory, slot):
		return 0.0
	var seconds: Variant = lap.get("seconds")
	if not Referee.record_ok(map_id + "_" + GameData.LAP_KEY, seconds, {"car": factory.id}) or seconds <= 15.0:
		return 0.0
	return float(seconds)

static func store_with_tuning_laps(laps: Dictionary) -> bool:
	if laps.is_empty():
		return store()
	var previous := tuning_laps
	tuning_laps = tuning_laps.merged(laps, true)
	if store():
		return true
	tuning_laps = previous
	return false

static func save_tune(factory: Dictionary, points: Array, kit: int) -> bool:
	var slot := tuning_slot(factory.id)
	var drafts := tuning_set_for(factory)
	drafts[slot] = {"points": points, "kit": kit}
	return save_tuning_set(factory, drafts, slot)

static func save_tuning_set(factory: Dictionary, drafts: Array, active: int) -> bool:
	if drafts.size() != CarTune.SLOTS.size() or active < 0 or active >= drafts.size():
		return false
	for draft in drafts:
		if not draft is Dictionary or not CarTune.valid(draft.get("points"), factory.top):
			return false
		if not draft.get("kit") is int or draft.kit < 0 or draft.kit > 1023:
			return false
	var old_tunes := tunes.duplicate()
	var old_kits := kits.duplicate()
	var old_active := active_tunes.duplicate()
	for i in drafts.size():
		var key := _tune_key(factory.id, i)
		tunes[key] = drafts[i].points.duplicate()
		kits[key] = drafts[i].kit
	active_tunes[factory.id] = active
	if store():
		return true
	tunes = old_tunes
	kits = old_kits
	active_tunes = old_active
	return false

static var paints: Array = [0, 5, 3, 2, 3, 6, 0]   # 每辆车的漆色，长度 = 车数（fit_paints 按 cars.json 补齐）；默认 = 车表的默认漆（GameData.default_paints，和 UE 一致）
static var weather: Array = [0, 0, 0, 0, 0, 0, 0]   # 每张图的天气序号，按 GameData.MAPS 的下标，长度 = 地图数（fit_weather 补齐；v2.13 的存档只有 4 张图）
static var mode := 0
static var assist := 0
static var steer_mode := 0       # 0 滑动 1 按键 2 重力感应
static var steer_sens := 1.0
static var auto_throttle := false
static var quality := 1
static var show_fps := false     # 规格14 §3：两端默认关
static var metalfx := false      # G7：iOS MetalFX 空间超分（A14 及以后的 iPhone / iPad 才显示这一项），默认关
static var sound := true        # 声音总开关（= 主音量 > 0；旧存档的“声音 关”读成主音量 0）
static var haptics := true
static var director := true
static var fullscreen := true    # 只有桌面版用
static var manual := false       # 变速箱：手动（UE 设置“变速箱”）；只换挡逻辑和 HUD，不改 car.info
static var fov_off := 0.0        # 视野：相对默认的水平视野（度，−10…+15；手机横屏默认已经很宽，不套 UE 的绝对值）
static var vol_master := 1.0     # 声音四个滑条（UE 设置“声音”）：主音量、引擎、轮胎、音效
static var vol_engine := 1.0
static var vol_tire := 1.0
static var vol_sfx := 1.0
static var map_heading := false  # 小地图车头朝上（默认北朝上）
static var keys: Dictionary = {} # 改过的键（动作 id -> 物理键码，只存改过的，见 keys.gd）
static var touch_tips := 0       # 手机开局触屏按钮说明已经显示过几局（前 2 局显示）
static var ghosts := {}
static var best: Dictionary = {}
static var best_meta: Dictionary = {}   # 纪录的证明（规格13 §3.5）：键 -> {"car": 车型 id, "build": build, "t": 写入时间（Unix 秒）}，一起签进 best_sig
static var net_name := ""       # 局域网联机显示的名字（第一次进联机时自动起一个）
static var recent_hosts: Array = []   # 最近成功加入过的房主 IP（最多 8 个，新的在前；找房间时也发 DISCOVER）
static var salt := ""           # 设备盐（第一次运行随机生成）：纪录签名 HMAC(SECRET, 盐 + 纪录) 用，见 Guard.sign_best
static var path := "user://apex.cfg"
static var persist := true

# 车数变了（v2.14 起 11 辆）：短了按 cars.json 的默认漆补齐（老存档前面几辆保留），长了截掉
static func fit_paints() -> void:
	var n := GameData.cars.size()
	if n <= 0:
		return
	while paints.size() < n:
		paints.append(int((GameData.cars[paints.size()] as Dictionary).get("paint", 0)))
	if paints.size() > n:
		paints.resize(n)

# 地图数变了（v2.14 起 6 张：两张新图排在最后，老图的下标不变）：短了补 0（老存档前面几张的天气保留），长了截掉；每项夹在 0–2
static func fit_weather() -> void:
	var n := GameData.MAPS.size()
	while weather.size() < n:
		weather.append(0)
	if weather.size() > n:
		weather.resize(n)
	for i in n:
		weather[i] = clampi(int(weather[i]), 0, 2)

static func load_cfg() -> void:
	fit_paints()
	fit_weather()
	var c := ConfigFile.new()
	if c.load(path) != OK:
		return
	map = clampi(c.get_value("g", "map", map), 0, GameData.MAPS.size() - 1)
	car = clampi(c.get_value("g", "car", car), 0, GameData.cars.size() - 1)
	var saved_kits: Variant = c.get_value("g", "kits", {})
	kits = saved_kits if saved_kits is Dictionary else {}
	var saved_tunes: Variant = c.get_value("g", "tunes", {})
	tunes = saved_tunes if saved_tunes is Dictionary else {}
	var selected: Variant = c.get_value("g", "active_tunes", {})
	active_tunes = selected if selected is Dictionary else {}
	var measurements: Variant = c.get_value("g", "training", {})
	training = measurements if measurements is Dictionary else {}
	var laps: Variant = c.get_value("g", "tuning_laps", {})
	tuning_laps = laps if laps is Dictionary else {}
	var p: Variant = c.get_value("g", "paints", [])
	if p is Array and (p as Array).size() > 0 and (p as Array).size() <= GameData.cars.size():
		paints = (p as Array).duplicate()
	fit_paints()
	# 天气：老存档（4 张图）也照收，fit_weather 按地图数补齐（以前长度不对整个丢掉）
	var w: Variant = c.get_value("g", "weather", weather)
	if w is Array and not (w as Array).is_empty():
		weather = (w as Array).duplicate()
	fit_weather()
	mode = clampi(c.get_value("g", "mode", mode), 0, GameData.MODES.size() - 1)
	assist = clampi(c.get_value("s", "assist", assist), 0, 2)
	steer_mode = clampi(c.get_value("s", "steer_mode", steer_mode), 0, 2)
	steer_sens = clampf(c.get_value("s", "steer_sens", steer_sens), 0.5, 2.0)
	auto_throttle = c.get_value("s", "auto_throttle", auto_throttle)
	quality = clampi(c.get_value("s", "quality", quality), 0, 3)
	show_fps = c.get_value("s", "show_fps", show_fps)
	metalfx = bool(c.get_value("s", "metalfx", metalfx))
	sound = c.get_value("s", "sound", sound)
	vol_master = clampf(float(c.get_value("s", "vol_master", 1.0 if sound else 0.0)), 0.0, 1.0)
	vol_engine = clampf(float(c.get_value("s", "vol_engine", vol_engine)), 0.0, 1.0)
	vol_tire = clampf(float(c.get_value("s", "vol_tire", vol_tire)), 0.0, 1.0)
	vol_sfx = clampf(float(c.get_value("s", "vol_sfx", vol_sfx)), 0.0, 1.0)
	sound = vol_master > 0.001
	manual = bool(c.get_value("s", "manual", manual))
	fov_off = clampf(float(c.get_value("s", "fov_off", fov_off)), -10.0, 15.0)
	map_heading = bool(c.get_value("s", "map_heading", map_heading))
	var kv: Variant = c.get_value("s", "keys", {})
	keys = kv if kv is Dictionary else {}
	touch_tips = int(c.get_value("s", "touch_tips", touch_tips))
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
	var mv: Variant = c.get_value("g", "best_meta", {})
	best_meta = mv if mv is Dictionary else {}
	var traces: Variant = c.get_value("g", "ghosts", {})
	ghosts = traces if traces is Dictionary else {}
	# 纪录签名：有盐（新版写过）却对不上 = 存档被改 → 清掉纪录、界面提示一次。没有盐的旧存档照收，下次保存时补签。
	# v2.13 起车型、build、写入时间（best_meta）也签在里面；v2.12 的存档没有 best_meta，算法和以前一样
	salt = String(c.get_value("g", "salt", ""))
	if salt != "" and not best.is_empty() and String(c.get_value("g", "best_sig", "")) != Guard.sign_best(salt, best, best_meta):
		best = {}
		best_meta = {}
		ghosts.clear()
		tuning_laps.clear()
		Guard.save_reset = true
		print("[GUARD] ", Guard.SAVE_RESET_TEXT)
	check_records()

# 纪录的上下限（规格13 §3.5，Referee.record_ok）：读档时不合格的只清掉这一项（主菜单提示一次“存档纪录被修改，已重置”）；
# 没有对应纪录的证明也去掉
static func check_records() -> void:
	for k in best.keys():
		if not Referee.record_ok(str(k), best[k], best_meta.get(k, {})):
			print("[GUARD] 纪录不合理，清掉：%s = %s" % [str(k), str(best[k])])
			best.erase(k)
			best_meta.erase(k)
			Guard.save_reset = true
	for k in best_meta.keys():
		if not best.has(k) or not (best_meta[k] is Dictionary):
			best_meta.erase(k)

static func store() -> bool:
	if not persist:
		return true
	var c := ConfigFile.new()
	c.set_value("g", "map", map)
	c.set_value("g", "car", car)
	c.set_value("g", "paints", paints)
	c.set_value("g", "kits", kits)
	c.set_value("g", "tunes", tunes)
	c.set_value("g", "active_tunes", active_tunes)
	c.set_value("g", "training", training)
	c.set_value("g", "tuning_laps", tuning_laps)
	c.set_value("g", "weather", weather)
	c.set_value("g", "mode", mode)
	c.set_value("s", "assist", assist)
	c.set_value("s", "steer_mode", steer_mode)
	c.set_value("s", "steer_sens", steer_sens)
	c.set_value("s", "auto_throttle", auto_throttle)
	c.set_value("s", "quality", quality)
	c.set_value("s", "show_fps", show_fps)
	c.set_value("s", "metalfx", metalfx)
	c.set_value("s", "sound", sound)
	c.set_value("s", "vol_master", vol_master)
	c.set_value("s", "vol_engine", vol_engine)
	c.set_value("s", "vol_tire", vol_tire)
	c.set_value("s", "vol_sfx", vol_sfx)
	c.set_value("s", "manual", manual)
	c.set_value("s", "fov_off", fov_off)
	c.set_value("s", "map_heading", map_heading)
	c.set_value("s", "keys", keys)
	c.set_value("s", "touch_tips", touch_tips)
	c.set_value("s", "haptics", haptics)
	c.set_value("s", "director", director)
	c.set_value("s", "fullscreen", fullscreen)
	c.set_value("g", "ghosts", ghosts)
	c.set_value("g", "best", best)
	c.set_value("g", "best_meta", best_meta)
	if salt == "":
		salt = Guard.new_salt()
	c.set_value("g", "salt", salt)
	c.set_value("g", "best_sig", Guard.sign_best(salt, best, best_meta))
	c.set_value("n", "name", net_name)
	c.set_value("n", "recent", recent_hosts)
	# 同一目录写完再替换，写盘失败时保留上次可读的存档。
	var pending := path + ".tmp"
	var file := FileAccess.open(pending, FileAccess.WRITE)
	if file == null:
		return false
	var data := c.encode_to_text().to_utf8_buffer()
	var written := file.store_buffer(data)
	file.flush()
	var complete := written and file.get_error() == OK and file.get_length() == data.size()
	file.close()
	if complete and DirAccess.rename_absolute(pending, path) == OK:
		return true
	DirAccess.remove_absolute(pending)
	return false

# 加入房间成功：记下房主地址（最多 8 个，新的在前）
static func add_recent_host(ip: String) -> void:
	if not ip.is_valid_ip_address() or ip.begins_with("127."):
		return
	recent_hosts.erase(ip)
	recent_hosts.push_front(ip)
	while recent_hosts.size() > 8:
		recent_hosts.pop_back()
	store()

# 写一项纪录（比原来好才写）。save_now = false 时只改内存，调用方最后 store() 一次（一局结束时几项一起写）
static func record(key: String, v: float, lower_better := false, save_now := true) -> bool:
	var old: float = float(best.get(key, 0.0))
	# 本机自检发现修改（或房主自查发现自己的车数据异常）：本次运行不写纪录；本机裁判判这一局无效（规格13 §3.1）：这一局不写
	if v <= 0.0 or Guard.records_off or Referee.session_void != "":
		return false
	# 纪录的证明：车型 id、build、写入时间，一起签进去（store 里的 best_sig）
	var cid := String(GameData.cars[car].get("id", "")) if car >= 0 and car < GameData.cars.size() else ""
	var meta := {"car": cid, "build": Referee.build_no(), "t": int(Time.get_unix_time_from_system())}
	# 写入前也查上下限（规格13 §3.5；最快圈按这辆车的极速查下限）
	if not Referee.record_ok(key, v, meta):
		print("[GUARD] 纪录不合理，不写：%s = %s" % [key, str(v)])
		return false
	if old <= 0.0 or (v < old if lower_better else v > old):
		best[key] = v
		best_meta[key] = meta
		if save_now:
			store()
		return true
	return false
