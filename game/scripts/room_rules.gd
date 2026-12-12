extends RefCounted

# ROOM_STATE.rules 只传相对默认值的道具修正。车型和道具跨端按 ID 匹配。
const REFRESH := [0.5, 1.0, 2.0, 5.0]
const GRAVITY := [0.16, 0.5, 1.0, 2.0]
const LIMIT := [3, 5, 10, 15]
const FACTORS := [0.0, 0.5, 1.0, 2.0, 5.0]
const PRANK_PRESET := 100
const DEFAULT := {"prank": false, "refresh": 1, "gravity": 2, "every": 30, "solid": true, "car": "", "limit": 10, "sky": 0, "weights": {}}

static func cars() -> Array:
	GameData.load_all()
	var ids := ["", "random"]
	for entry in GameData.cars:
		ids.append(entry["id"])
	return ids

static func assign_car(rule: String) -> String:
	GameData.load_all()
	return String(GameData.cars.pick_random()["id"]) if rule == "random" else rule

static func decode(raw: Variant) -> Dictionary:
	var r := DEFAULT.duplicate(true)
	if not raw is Dictionary:
		return r
	for key in ["refresh", "gravity", "every", "limit", "sky"]:
		var value: Variant = raw.get(key)
		if value is int or value is float:
			r[key] = int(value)
	r["refresh"] = clampi(r.refresh, 0, REFRESH.size() - 1)
	r["gravity"] = clampi(r.gravity, 0, GRAVITY.size() - 1)
	r["every"] = clampi(r.every, 5, 120)
	r["sky"] = clampi(r.sky, 0, 2)
	if not r.limit in LIMIT:
		r.limit = 10
	if raw.get("car") in cars():
		r.car = raw.car
	if raw.get("prank") is bool:
		r.prank = raw.prank
	if raw.get("solid") is bool:
		r.solid = raw.solid
	if raw.get("weights") is Dictionary:
		for id in ItemTable.IDS:
			var factor: Variant = raw.weights.get(id)
			if (factor is float or factor is int) and float(factor) in FACTORS and float(factor) != 1.0 and id != "dud":
				r.weights[id] = float(factor)
	return r

static func change(room: Dictionary, index: int, step: int) -> String:
	var r := decode(room.get("rules"))
	match index:
		0: room.laps = wrapi(int(room.laps) + step, 1, 11)
		1: r.refresh = wrapi(int(r.refresh) + step, 0, REFRESH.size())
		2: r.every = wrapi(int(r.every) + step, 5, 121)
		3: r.solid = not r.solid
		4: r.gravity = wrapi(int(r.gravity) + step, 0, GRAVITY.size())
		5:
			var ids := cars()
			r.car = ids[wrapi(ids.find(r.car) + step, 0, ids.size())]
		6: r.limit = LIMIT[wrapi(LIMIT.find(r.limit) + step, 0, LIMIT.size())]
		7: r.sky = wrapi(int(r.sky) + step, 0, 3)
		8, 9, 10, PRANK_PRESET:
			if room.map == "TrainingPark":
				return "请先选择竞速地图"
			room.mode = "race"
			room.laps = 3
			room.items = index != 8
			room.chaos = index == 10 or index == PRANK_PRESET
			r = DEFAULT.duplicate(true)
			if room.items:
				r.refresh = 2
			if index == PRANK_PRESET:
				r.prank = true
				r.every = 9
			elif room.chaos:
				r.every = 10
				r.gravity = 1
				r.sky = 2
		_:
			if index < 11 or index >= 11 + ItemTable.IDS.size() - 1:
				return "道具不可选"
			var id: String = ItemTable.IDS[index - 11]
			var current := FACTORS.find(float(r.weights.get(id, 1.0)))
			var factor: float = FACTORS[wrapi(current + step, 0, FACTORS.size())]
			if factor == 1.0:
				r.weights.erase(id)
			else:
				r.weights[id] = factor
			if factor == 0.0 and not ItemTable.ITEMS.any(func(d):
				return d.id != "zipline" and d.w[0] > 0 and d.w[0] + d.w[1] > 0 and r.weights.get(d.id, 1.0) > 0):
				return "请保留至少一种所有名次都能抽到的普通道具"
	if r == DEFAULT:
		room.erase("rules")
	else:
		room.rules = r
	return ""
