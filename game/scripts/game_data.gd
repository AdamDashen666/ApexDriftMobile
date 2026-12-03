class_name GameData
extends RefCounted
# 静态数据：地图、天气、漆色、车辆

static var cars: Array = []
static var atlas: Array = []
static var sky_info: Dictionary = {}

const TREE_ORDER := ["SM_Sakura_01", "SM_Sakura_02", "SM_Sakura_03", "SM_Sakura_04", "SM_Maple_01", "SM_Maple_02", "SM_Maple_03", "SM_Cedar_01", "SM_Cedar_02", "SM_Pine_01", "SM_Pine_02", "SM_Bamboo_Clump_01", "SM_Bamboo_Clump_02"]

# 文案、难度、主题色、印章字、地区、天气说明和图标都以 UE 的 Core/ApexMapRegistry.cpp、UI/ApexUIStyle.cpp 为准（规格14 §3）；
# 全长按 UE 样条实测（规格14 §3 更正：富士 4047.5 m → 4.0、红枫 4.3、黑潮 2784.9 m → 2.8，UE 地图表的 4.1 / 2.9 是错的）
const MAPS := [
	{"id": "FujiSakura", "name": "富士樱湖", "en": "FUJI SAKURA LAKE", "region": "日本 · 富士五湖", "seal": "樱", "tag": "满开樱花大道、朱红鸟居与湖面倒映的富士山", "km": "4.0", "diff": 2, "accent": Color(1.0, 0.56, 0.69),
		"weathers": ["春日晴空", "金色黄昏", "雨后初霁"], "wdesc": ["能见度极佳，花瓣随风飘落", "低斜暖阳，富士山染成粉金", "路面水光倒影，抓地不受影响"], "wicon": ["sun", "sunset", "rain"]},
	{"id": "MomijiTouge", "name": "红枫峠", "en": "MOMIJI TOUGE", "region": "日本 · 秋之山道", "seal": "枫", "tag": "层林尽染的连续发夹弯，山谷晨雾与红叶隧道", "km": "4.3", "diff": 4, "accent": Color(1.0, 0.48, 0.18),
		"weathers": ["秋日暖阳", "山谷晨雾", "夕照红叶"], "wdesc": ["红叶透光，空气通透", "薄雾与斜射晨光", "落日把山林点燃"], "wicon": ["sun", "mist", "sunset"]},
	{"id": "KuroshioCircuit", "name": "黑潮港湾", "en": "KUROSHIO HARBOR", "region": "日本 · 太平洋海岸", "seal": "潮", "tag": "海岸环道、码头集装箱与高架连弯", "km": "2.8", "diff": 3, "accent": Color(0.25, 0.75, 1.0),
		"weathers": ["黄金日落", "午夜霓虹", "海岸晴日"], "wdesc": ["海面与路面的金色反光", "雨夜灯火，抓地不受影响", "蓝天白云与干燥路面"], "wicon": ["sunset", "moon", "sun"]},
	{"id": "TrainingPark", "name": "湖畔游乐场", "en": "LAKESIDE PLAYGROUND", "region": "日本 · 富士湖畔", "seal": "练", "tag": "六平方公里游乐场：倾角椭圆、巨型跳台、翻滚环、墙骑弯、越野区和上千个能撞飞的道具", "km": "3.5", "diff": 1, "accent": Color(0.47, 0.88, 0.35),
		"weathers": ["晴空万里", "湖畔日落", "夜间灯光"], "wdesc": ["视野开阔，能看到富士山", "低斜暖阳，场地拉出长影", "灯塔照亮全场"], "wicon": ["sun", "sunset", "moon"]},
]

# 名称, 线性颜色, 金属感, 粗糙度, 色块
const PAINTS := [
	["富士蓝", Color(0.014, 0.085, 0.380), 0.45, 0.26, Color8(34, 92, 190)],
	["樱霞粉", Color(0.620, 0.180, 0.270), 0.30, 0.28, Color8(232, 140, 168)],
	["朱红", Color(0.520, 0.020, 0.012), 0.18, 0.28, Color8(206, 44, 34)],
	["雪顶白", Color(0.780, 0.785, 0.790), 0.05, 0.30, Color8(238, 240, 242)],
	["液态银", Color(0.480, 0.500, 0.540), 0.75, 0.28, Color8(170, 176, 186)],
	["墨玉绿", Color(0.008, 0.080, 0.052), 0.42, 0.26, Color8(22, 92, 70)],
	["暮光金", Color(0.560, 0.230, 0.035), 0.60, 0.27, Color8(214, 146, 52)],
	["夜幕黑", Color(0.008, 0.008, 0.010), 0.35, 0.22, Color8(24, 25, 30)],
]

const MODES := ["自由漂移", "三分钟挑战", "三圈竞速"]
const MODE_DESC := ["不限时，随心练习", "180 秒内冲击最高分", "跑满三圈，比圈速和得分"]
const MODE_ICON := ["mode_free", "mode_attack", "mode_circuit"]
const ASSISTS := ["均衡", "专业", "拟真"]
# 漂移辅助三档的说明（UE 设置页“操控”同文）
const ASSIST_DESC := ["点手刹触发漂移，松方向或反打马上回正，不容易打转。",
	"低速满油满舵也会甩尾，可用角度更大；松方向或反打同样能收住。",
	"像地平线开着车身稳定：平时打方向、给油不会滑出去；拉手刹甩起来以后不再帮你拉回，要自己反打收车，甩过 90 度会一直倒着滑，也能做 360。"]

# ---- 纪录的键（Save.best，全部签进 best_sig；上下限见 Referee.record_ok）
# "<图>_0" 自由漂移最高分、"<图>_1" 三分钟挑战最高分（和 v2.13 的键同名，不用迁移）、"<图>_lap14" 三圈竞速最快圈（规格14 §1.12：
# 竞速改成按顺序过检查点以后旧的圈速不可比，换成新键；移动版以前没有圈速纪录）、全局 "single" 最佳单漂 / "peak" 最大角度 / "combo" 最高倍率
const LAP_KEY := "lap14"

static func rec_key(map_i: int, what: String) -> String:
	return "%s_%s" % [MAPS[clampi(map_i, 0, MAPS.size() - 1)]["id"], what]

# 检查点表（规格14 §1.2，res://assets/data/checkpoints.json，检查点那一路导出）里这张图的 L_min（按顺序过门的最短闭合折线长，米）；
# 还没有这份表时按 UE 存档校验的做法：全长 × 0.9
static var _min_m := {}

static func lap_len_min(map_id: String) -> float:
	if _min_m.is_empty():
		_min_m["_"] = true
		var p := "res://assets/data/checkpoints.json"
		if FileAccess.file_exists(p):
			var j: Variant = _json(p)
			if j is Dictionary and (j as Dictionary).get("maps") is Dictionary:
				var ms: Dictionary = (j as Dictionary)["maps"]
				for k in ms:
					if ms[k] is Dictionary and float((ms[k] as Dictionary).get("min_m", 0.0)) > 0.0:
						_min_m[str(k)] = float((ms[k] as Dictionary)["min_m"])
	if _min_m.has(map_id):
		return float(_min_m[map_id])
	for m in MAPS:
		if m["id"] == map_id:
			return float(m["km"]) * 1000.0 * 0.9
	return 0.0

# 车表里的默认漆色（规格14 §3 / ui_parity A15：和 UE ApexCarRegistry 的“默认漆”一致）
static func default_paints() -> Array:
	var out: Array = []
	for c in cars:
		out.append(int((c as Dictionary).get("paint", 0)))
	return out

static func _json(path: String) -> Variant:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("缺文件 " + path)
		return null
	return JSON.parse_string(f.get_as_text())

static func load_all() -> void:
	if not cars.is_empty():
		return
	cars = _json("res://assets/cars/cars.json")
	atlas = _json("res://assets/flora/atlas.json")
	sky_info = _json("res://assets/sky/sky.json")

static func map_index(id: String) -> int:
	for i in MAPS.size():
		if MAPS[i]["id"] == id:
			return i
	return 0

static func weather(map_id: String, idx: int) -> Dictionary:
	# pitch/yaw：太阳光行进方向（度）
	var w := {"pitch": -47.0, "yaw": -80.0, "color": Color(1, 0.955, 0.885), "energy": 1.55, "sky": "FujiClear", "sky_gain": 1.0, "ambient": 1.0, "fog": Color(0.62, 0.78, 1.0), "fog_d": 0.00006, "exposure": 1.0, "wet": 0.0, "night": false, "petals": 1.0, "sat": 1.08, "haze": 0.10, "warm": 0.0}
	match map_id:
		"MomijiTouge":
			match idx:
				1:
					w.merge({"pitch": -20.0, "yaw": 40.0, "color": Color(1.0, 0.86, 0.68), "energy": 1.15, "sky": "MomijiMist", "fog": Color(0.80, 0.84, 0.90), "fog_d": 0.0030, "exposure": 1.0, "wet": 0.35, "petals": 0.4, "haze": 0.75}, true)
				2:
					w.merge({"pitch": -14.0, "yaw": -150.0, "color": Color(1.0, 0.62, 0.34), "energy": 1.5, "sky": "MomijiSunset", "fog": Color(0.62, 0.50, 0.46), "fog_d": 0.00010, "exposure": 1.15, "ambient": 1.15, "petals": 0.8, "warm": 0.7}, true)
				_:
					w.merge({"pitch": -36.0, "yaw": 30.0, "color": Color(1.0, 0.93, 0.82), "energy": 1.6, "sky": "MomijiClear", "fog": Color(0.56, 0.66, 0.82), "fog_d": 0.00007, "petals": 0.7}, true)
		"KuroshioCircuit":
			match idx:
				1:
					w.merge({"pitch": -32.0, "yaw": -45.0, "color": Color(0.45, 0.62, 1.0), "energy": 0.32, "sky": "KuroNight", "sky_gain": 1.0, "ambient": 2.2, "fog": Color(0.05, 0.09, 0.18), "fog_d": 0.0007, "exposure": 1.35, "wet": 0.7, "night": true, "petals": 0.0}, true)
				2:
					w.merge({"pitch": -40.0, "yaw": -110.0, "color": Color(1.0, 0.96, 0.90), "energy": 1.6, "sky": "FujiClear", "fog": Color(0.50, 0.66, 0.88), "fog_d": 0.00008, "petals": 0.0}, true)
				_:
					w.merge({"pitch": -16.0, "yaw": -135.0, "color": Color(1.0, 0.76, 0.50), "energy": 1.5, "sky": "KuroSunset", "fog": Color(0.66, 0.56, 0.54), "fog_d": 0.00009, "ambient": 1.15, "wet": 0.5, "petals": 0.0, "warm": 1.0, "sky_gain": 0.85}, true)
		_:
			match idx:
				1:
					w.merge({"pitch": -11.0, "yaw": 82.0, "color": Color(1.0, 0.64, 0.38), "energy": 1.45, "sky": "FujiSunset", "fog": Color(0.62, 0.52, 0.58), "fog_d": 0.00009, "ambient": 1.15, "exposure": 1.1, "petals": 0.85, "warm": 0.6}, true)
				2:
					if map_id == "TrainingPark":
						w.merge({"pitch": -60.0, "yaw": -45.0, "color": Color(0.86, 0.92, 1.0), "energy": 0.75, "sky": "KuroNight", "ambient": 1.9, "fog": Color(0.05, 0.08, 0.16), "fog_d": 0.0009, "exposure": 1.25, "night": true, "petals": 0.0}, true)
					else:
						w.merge({"pitch": -46.0, "yaw": -68.0, "color": Color(1.0, 0.95, 0.87), "energy": 1.15, "sky": "FujiCloudy", "fog": Color(0.62, 0.70, 0.80), "fog_d": 0.00016, "wet": 0.8, "petals": 0.45}, true)
	return w
