extends RefCounted

# 与 Windows 版 FApexTuning 同序。极速按 km/h 计，其余按本车原厂的百分比计。
enum { SPEED, ACCEL, GRIP, DRIFT, STEERING, BRAKE, COUNT }
const LABELS := ["极速", "加速", "抓地", "漂移", "转向", "制动"]
const STEPS := [1.0, 1.0, 1.0, 1.5, 2.0, 2.0]
const STOCK := [0, 0, 0, 0, 0, 0]
const MIN_POINTS := -10
# 可以把其余五项让出的全部点数集中在一项上。
const TRANSFERABLE := -MIN_POINTS * (COUNT - 1)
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

static func limit(stat: int, factory_top: float) -> int:
	# 最高挡红线约 376.8 km/h。
	return clampi(floori(376.0 - factory_top), 0, TRANSFERABLE) if stat == SPEED else TRANSFERABLE

static func preset(style: int, factory_top: float) -> Array:
	if style < 0 or style >= PRESETS.size():
		return STOCK.duplicate()
	var points: Array = PRESETS[style].duplicate()
	# 直线方案离红线不足 6 km/h 时，把剩下的点给加速。
	if style == 0:
		points[SPEED] = mini(points[SPEED], limit(SPEED, factory_top))
		points[ACCEL] = 10 - points[SPEED]
	return points

static func available(points: Array) -> int:
	var left := 0
	for p in points:
		left -= int(p)
	return left

static func valid(points: Variant, factory_top: float) -> bool:
	if not points is Array or points.size() != STOCK.size():
		return false
	for i in STOCK.size():
		if not points[i] is int or points[i] < MIN_POINTS or points[i] > limit(i, factory_top):
			return false
	return available(points) == 0

static func adjust(points: Array, stat: int, step: int, factory_top: float) -> bool:
	if stat < 0 or stat >= STOCK.size() or absi(step) != 1:
		return false
	var next := int(points[stat]) + step
	if next < MIN_POINTS or next > limit(stat, factory_top) or (step > 0 and available(points) <= 0):
		return false
	points[stat] = next
	return true

static func value(points: Array, stat: int, factory_top: float) -> float:
	return (factory_top if stat == SPEED else 100.0) + float(points[stat]) * float(STEPS[stat])

static func number(points: Array, stat: int, factory_top: float) -> String:
	var v := value(points, stat, factory_top)
	return "%.0f km/h" % v if stat == SPEED else "%.1f%%" % v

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
