extends RefCounted

# 与 Windows 版 FApexTuning 同序。极速按 km/h 计，其余按本车原厂的百分比计。
enum { SPEED, ACCEL, GRIP, DRIFT, STEERING, BRAKE, COUNT }
const LABELS := ["极速", "加速", "抓地", "漂移", "转向", "制动"]
const STEPS := [1.0, 1.0, 1.0, 1.5, 2.0, 2.0]
const STOCK := [0, 0, 0, 0, 0, 0]
const SLOTS := ["A", "B", "C"]
const PRESET_NAMES := ["直线", "弯道", "漂移"]
const PRESETS := [
	[6, 4, -2, -4, -2, -2],
	[-5, -2, 5, -4, 3, 3],
	[-4, 2, -5, 6, 3, -2],
]

var top: float
var accel: float
var grip: float
var drift: float
var agility: float
var brake: float

static func minimum(stat: int, factory_top: float) -> int:
	# 奇数极速与漂移的最后一步只扣到原厂的一半，存档仍使用整数点。
	var stock := factory_top if stat == SPEED else 100.0
	return -ceili(stock * 0.5 / float(STEPS[stat]))

static func limit(stat: int, factory_top: float) -> int:
	var total := 0
	for i in COUNT:
		if i != stat:
			total -= minimum(i, factory_top)
	return total

static func preset(style: int, factory_top: float) -> Array:
	if style < 0 or style >= PRESETS.size() or not valid(PRESETS[style], factory_top):
		return STOCK.duplicate()
	return PRESETS[style].duplicate()

static func available(points: Array) -> int:
	var left := 0
	for p in points:
		left -= int(p)
	return left

static func valid(points: Variant, factory_top: float) -> bool:
	if not points is Array or points.size() != STOCK.size():
		return false
	for i in STOCK.size():
		if not points[i] is int or points[i] < minimum(i, factory_top) or points[i] > limit(i, factory_top):
			return false
	return available(points) == 0

# JSON 数字可能解码成浮点数。只接收整点并按本局的实际车型校验。
static func from_network(raw: Variant, car_id: String) -> Array:
	if not raw is Array or raw.size() != COUNT:
		return STOCK
	var index := GameData.car_index(car_id)
	if index < 0:
		return STOCK
	var points := []
	for p in raw:
		if not (p is float or p is int) or not is_finite(p) or p != int(p):
			return STOCK
		points.append(int(p))
	return points if valid(points, GameData.cars[index].top) else STOCK

static func adjust(points: Array, stat: int, step: int, factory_top: float) -> bool:
	if stat < 0 or stat >= STOCK.size() or absi(step) != 1:
		return false
	var next := int(points[stat]) + step
	if next < minimum(stat, factory_top) or (step > 0 and available(points) <= 0):
		return false
	points[stat] = next
	return true

static func value(points: Array, stat: int, factory_top: float) -> float:
	var stock := factory_top if stat == SPEED else 100.0
	return maxf(stock * 0.5, stock + float(points[stat]) * float(STEPS[stat]))

static func number(points: Array, stat: int, factory_top: float) -> String:
	var v := value(points, stat, factory_top)
	if stat == SPEED:
		return speed_text(v)
	return "%.1f%%" % v

static func speed_text(kmh: float) -> String:
	return "%.0f km/h" % kmh if kmh == floorf(kmh) else "%.1f km/h" % kmh

func _init(factory: Dictionary = {}, points: Array = STOCK) -> void:
	var base_top := float(factory.get("top", 360.0))
	if not valid(points, base_top):
		points = STOCK
	top = value(points, SPEED, base_top)
	accel = float(factory.get("accel", 1.0)) * (value(points, ACCEL, base_top) / 100.0)
	grip = float(factory.get("grip", 1.0)) * (value(points, GRIP, base_top) / 100.0)
	drift = float(factory.get("drift", 1.0)) * (value(points, DRIFT, base_top) / 100.0)
	agility = float(factory.get("agility", 1.0)) * (value(points, STEERING, base_top) / 100.0)
	brake = value(points, BRAKE, base_top) / 100.0
