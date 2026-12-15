class_name GameData
extends RefCounted
# 静态数据：地图、天气、漆色、车辆

static var cars: Array = []
static var atlas: Array = []
static var sky_info: Dictionary = {}

const TREE_ORDER := ["SM_Sakura_01", "SM_Sakura_02", "SM_Sakura_03", "SM_Sakura_04", "SM_Maple_01", "SM_Maple_02", "SM_Maple_03", "SM_Cedar_01", "SM_Cedar_02", "SM_Pine_01", "SM_Pine_02", "SM_Bamboo_Clump_01", "SM_Bamboo_Clump_02"]

# 文案、难度、主题色、印章字、地区、天气说明和图标都以 UE 的 Core/ApexMapRegistry.cpp、UI/ApexUIStyle.cpp 为准（规格14 §3）；
# 全长按 UE 样条实测（规格14 §3 更正：富士 4047.5 m → 4.0、红枫 4.3、黑潮 2784.9 m → 2.8，UE 地图表的 4.1 / 2.9 是错的；银岭峠 6528.7 m → 6.5、星汐湾 6208.2 m → 6.2）
const MAPS := [
	{"id": "FujiSakura", "name": "富士樱湖", "en": "FUJI SAKURA LAKE", "region": "日本 · 富士五湖", "seal": "樱", "tag": "满开樱花大道、朱红鸟居与湖面倒映的富士山", "km": "4.0", "diff": 2, "accent": Color(1.0, 0.56, 0.69),
		"weathers": ["春日晴空", "金色黄昏", "雨后初霁"], "wdesc": ["能见度极佳，花瓣随风飘落", "低斜暖阳，富士山染成粉金", "路面水光倒影，抓地不受影响"], "wicon": ["sun", "sunset", "rain"]},
	{"id": "MomijiTouge", "name": "红枫峠", "en": "MOMIJI TOUGE", "region": "日本 · 秋之山道", "seal": "枫", "tag": "层林尽染的连续发夹弯，山谷晨雾与红叶隧道", "km": "4.3", "diff": 4, "accent": Color(1.0, 0.48, 0.18),
		"weathers": ["秋日暖阳", "山谷晨雾", "夕照红叶"], "wdesc": ["红叶透光，空气通透", "薄雾与斜射晨光", "落日把山林点燃"], "wicon": ["sun", "mist", "sunset"]},
	{"id": "KuroshioCircuit", "name": "黑潮港湾", "en": "KUROSHIO HARBOR", "region": "日本 · 太平洋海岸", "seal": "潮", "tag": "海岸环道、码头集装箱与高架连弯", "km": "2.8", "diff": 3, "accent": Color(0.25, 0.75, 1.0),
		"weathers": ["黄金日落", "午夜霓虹", "海岸晴日"], "wdesc": ["海面与路面的金色反光", "雨夜灯火，抓地不受影响", "蓝天白云与干燥路面"], "wicon": ["sunset", "moon", "sun"]},
	{"id": "TrainingPark", "name": "湖畔游乐场", "en": "LAKESIDE PLAYGROUND", "region": "日本 · 富士湖畔", "seal": "练", "tag": "六平方公里游乐场：倾角椭圆、巨型跳台、翻滚环、墙骑弯、越野区和上千个能撞飞的道具", "km": "3.5", "diff": 1, "accent": Color(0.47, 0.88, 0.35),
		"weathers": ["晴空万里", "湖畔日落", "夜间灯光"], "wdesc": ["视野开阔，能看到富士山", "低斜暖阳，场地拉出长影", "灯塔照亮全场"], "wicon": ["sun", "sunset", "moon"]},
	# v2.14 两张新图（规格14 §5，名字暂定、待用户确认）。必须排在最后、顺序和 UE ApexMapRegistry 一样：Save.map 存的是这张表的下标（老存档的下标不能变），
	# 天气序号（Save.weather、联机 ROOM 的 weather）三端按同一个下标对应同一种天气；联机协议里的地图是 id，不受顺序影响
	{"id": "GinreiPass", "name": "银岭峠", "en": "GINREI PASS", "region": "日本 · 北阿尔卑斯雪山", "seal": "嶺", "tag": "五连发夹爬上雪墙回廊，绕冰湖、穿隧道、走螺旋桥下山", "km": "6.5", "diff": 4, "accent": Color(0.62, 0.83, 1.0),
		"weathers": ["晴空雪原", "雪山黄昏", "飘雪阴天"], "wdesc": ["阿尔卑斯式晴空，雪峰通透", "粉紫晚霞把雪坡染红", "细雪纷飞，抓地不受影响"], "wicon": ["sun", "sunset", "cloud"]},
	{"id": "HoshishioBay", "name": "星汐湾", "en": "HOSHISHIO BAY", "region": "日本 · 太平洋港湾城市", "seal": "港", "tag": "霓虹街区、环形匝道上高架、跨海斜拉桥与海底隧道", "km": "6.2", "diff": 3, "accent": Color(1.0, 0.25, 0.64),
		"weathers": ["星夜霓虹", "雨夜", "蓝调黄昏"], "wdesc": ["晴夜银河与满城灯火", "湿路倒映霓虹，抓地不受影响", "天色深蓝，楼灯初上"], "wicon": ["moon", "rain", "sunset"],
		"guide": true},   # 规格15 §4：车前路面上画路线引导箭头（route_guide.gd；城市图路口多、不好认路）
	{"id": "AkaneWind", "name": "赤岬风场", "en": "AKANE WINDWAY", "region": "日本 · 西海岸", "seal": "风", "tag": "飞越海上风电场，在红白护栏之间连续折返", "km": "3.3", "diff": 3, "accent": Color(1.0, 0.4, 0.14),
		"weathers": ["金色海峡", "雨夜风塔", "海上晴日"], "wdesc": ["落日映照风塔与远山", "桥面映着夜色，抓地不受影响", "晴空下的海上长桥"], "wicon": ["sunset", "moon", "sun"]},
]

# 名称, 线性颜色, 金属感, 粗糙度, 色块
const PAINTS := [
	["富士蓝", Color(0.019, 0.094, 0.398), 0.45, 0.26, Color8(34, 92, 190)],
	["樱霞粉", Color(0.620, 0.180, 0.270), 0.30, 0.28, Color8(232, 140, 168)],
	["朱红", Color(0.520, 0.020, 0.012), 0.18, 0.28, Color8(206, 44, 34)],
	["雪顶白", Color(0.780, 0.785, 0.790), 0.05, 0.30, Color8(238, 240, 242)],
	["液态银", Color(0.565, 0.589, 0.632), 0.82, 0.28, Color8(170, 176, 186)],
	["墨玉绿", Color(0.021, 0.131, 0.095), 0.42, 0.26, Color8(22, 92, 70)],
	["暮光金", Color(0.560, 0.230, 0.035), 0.60, 0.27, Color8(214, 146, 52)],
	["夜幕黑", Color(0.014, 0.014, 0.018), 0.35, 0.22, Color8(24, 25, 30)],
]

const MODES := ["自由漂移", "三分钟挑战", "三圈竞速"]
const MODE_DESC := ["不限时，随心练习", "180 秒内冲击最高分", "跑满三圈，比圈速和得分"]
const MODE_ICON := ["mode_free", "mode_attack", "mode_circuit"]
const ASSISTS := ["均衡", "专业", "拟真"]
# 漂移辅助三档的说明（UE 设置页“操控”同文）
const ASSIST_DESC := ["点手刹触发漂移，松方向或反打马上回正，不容易打转。",
	"低速满油满舵、或打着方向点一下刹车再给油都会甩尾，角度更大、油门控角度；漂移中收油往另一边打再给油能直接换向；松方向或反打同样能收住。",
	"像地平线开着车身稳定：平时打方向、给油不会滑出去；拉手刹（手动挡也可以高转速降一挡）甩起来以后不再帮你拉回，要自己反打收车，收油反打再给油能甩到另一边接着滑，甩过 90 度会一直倒着滑，也能做 360。"]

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

static func car_index(id: String, fallback := -1) -> int:
	for i in cars.size():
		if cars[i].id == id:
			return i
	return fallback

static func map_index(id: String, fallback := 0) -> int:
	for i in MAPS.size():
		if MAPS[i]["id"] == id:
			return i
	return fallback

static func weather(map_id: String, idx: int) -> Dictionary:
	# pitch/yaw：太阳光行进方向（度）。snow：降雪量 0–1（world 的雪花；UE Petals 在银岭峠就是降雪量）；
	# spots：星汐湾路面 / 人行道里烘焙的路灯光斑亮度 0–1（素材那一路的着色器 uniform spots，world.set_weather 设）。
	# 可选（不写按缺省）：glow = false 夜里也不开泛光（G10，缺省跟 night）；emit = 道具发光强度（缺省夜里 2.2、白天 0.35）
	# 新图从 UE 的表换算（ApexWeatherGinrei.cpp、ApexWeatherManager.cpp 的 HoshishioBay 段）：pitch / yaw / 光色 = UE 的太阳，
	# 太阳光色是线性值，交给 Light3D 时转 sRGB。能量、环境光、雾和曝光按同机位校准，城市夜里用天光和烘焙照度补路灯。
	var w := {"pitch": -47.0, "yaw": -80.0, "color": Color(1, 0.955, 0.885), "energy": 1.82, "sky": "FujiClear", "sky_gain": 1.0, "ambient": 0.90, "fog": Color(0.62, 0.78, 1.0), "fog_d": 0.000026, "exposure": 1.0, "wet": 0.0, "night": false, "petals": 1.0, "sat": 1.08, "haze": 0.10, "warm": 0.0, "snow": 0.0, "spots": 0.0}
	match map_id:
		"MomijiTouge":
			match idx:
				1:
					w.merge({"pitch": -20.0, "yaw": 40.0, "color": Color(1.0, 0.79, 0.49), "energy": 1.9, "ambient": 1.0, "sky": "MomijiMist", "fog": Color(0.85, 0.77, 0.68), "fog_d": 0.00155, "exposure": 1.08, "wet": 0.35, "petals": 0.4, "haze": 0.75}, true)
				2:
					w.merge({"pitch": -14.0, "yaw": -150.0, "color": Color(1.0, 0.62, 0.34), "energy": 2.26, "sky": "MomijiSunset", "fog": Color(0.64, 0.54, 0.53), "fog_d": 0.00024, "exposure": 1.76, "ambient": 2.70, "petals": 0.8, "warm": 0.7}, true)
				_:
					w.merge({"pitch": -36.0, "yaw": 30.0, "color": Color(1.0, 0.93, 0.82), "energy": 1.80, "exposure": 1.08, "sky": "MomijiClear", "fog": Color(0.56, 0.66, 0.82), "fog_d": 0.00007, "petals": 0.7}, true)
		"KuroshioCircuit", "AkaneWind":
			match idx:
				1:
					w.merge({"pitch": -32.0, "yaw": -45.0, "color": Color(0.45, 0.62, 1.0), "energy": 0.61, "sky": "KuroNight", "sky_gain": 1.0, "ambient": 2.70, "fog": Color(0.16, 0.19, 0.24), "fog_d": 0.00072, "exposure": 1.42, "wet": 0.7, "night": true, "petals": 0.0}, true)
				2:
					w.merge({"pitch": -40.0, "yaw": -110.0, "color": Color(1.0, 0.96, 0.87), "energy": 2.28, "exposure": 1.14, "sky": "FujiClear", "fog": Color(0.50, 0.66, 0.88), "fog_d": 0.00014, "petals": 0.0}, true)
				_:
					w.merge({"pitch": -16.0, "yaw": -135.0, "color": Color(1.0, 0.82, 0.61), "energy": 2.32, "sky": "KuroSunset", "fog": Color(0.74, 0.71, 0.66), "fog_d": 0.00014, "ambient": 0.71, "exposure": 1.17, "wet": 0.54, "petals": 0.0, "warm": 0.72, "sky_gain": 1.48}, true)
		"GinreiPass":
			# 银岭峠（UE Track/ApexWeatherGinrei.cpp）：雪山黄昏用村落照度图补光，飘雪阴天下雪。
			match idx:
				1:   # UE 太阳 (-11.4, 80)、(1, .60, .44)、5.5，天光 1.25，雾 (.50, .42, .58) + 朝太阳 (1, .55, .40)，曝光 +.45，村子和隧道亮灯。
					w.merge({"pitch": -13.0, "yaw": 80.0, "color": Color(1.0, 0.61, 0.45), "energy": 1.64, "sky": "GinreiDusk", "fog": Color(0.68, 0.53, 0.63), "fog_d": 0.00037, "exposure": 1.81, "ambient": 2.14, "petals": 0.0, "sat": 1.05, "warm": 0.5, "emit": 1.6}, true)
				2:   # UE 太阳 (-42, 20)、(.90, .93, 1)、1.8，天光 1.55，雾 (.72, .76, .83) 0.0048（远处被雪雾吞掉），湿 .35，曝光 +.35，饱和 .92
					w.merge({"pitch": -42.0, "yaw": 20.0, "color": Color(1.0, 0.92, 0.82), "energy": 0.73, "sky": "GinreiSnowfall", "fog": Color(0.82, 0.80, 0.82), "fog_d": 0.00096, "exposure": 1.32, "ambient": 1.65, "emit": 1.56, "wet": 0.35, "petals": 0.0, "sat": 0.94, "haze": 0.45, "snow": 1.0}, true)
				_:   # UE 太阳 (-53.3, 35)、(1, .965, .92)、10，天光 1.05，雾 (.60, .74, .96) 0.0011
					w.merge({"pitch": -53.0, "yaw": 35.0, "color": Color(1.0, 0.94, 0.86), "energy": 1.69, "sky": "GinreiClear", "fog": Color(0.62, 0.77, 1.0), "fog_d": 0.00006, "petals": 0.0, "sat": 1.04}, true)
		"HoshishioBay":
			# 星汐湾（UE ApexWeatherManager.cpp 的 HoshishioBay 段）：0 星夜霓虹 / 1 雨夜 / 2 蓝调黄昏，UE 三档都是 bNight（车灯、路灯、楼灯亮）。
			# 泛光（G10）只给真正的夜里：蓝调黄昏 glow = false；楼灯按 UE EmissiveBoost 1.2 / 1.8 减到 emit 1.5。spots：两档夜里 1.0（雨夜湿路反光更多由着色器的 wet 管），黄昏 0.45
			match idx:
				1:   # UE 太阳 (-40, 150)、(.55, .62, .78)、0.06，天空 .35、天光 .45，雾 (.055, .06, .075) 0.0035（雨雾让远处的灯晕开），湿 .95
					w.merge({"pitch": -40.0, "yaw": 150.0, "color": Color(0.55, 0.62, 0.78), "energy": 0.28, "sky": "HoshiRain", "sky_gain": 0.8, "ambient": 2.34, "fog": Color(0.06, 0.065, 0.08), "fog_d": 0.0012, "exposure": 1.3, "wet": 0.95, "night": true, "petals": 0.0, "sat": 1.0, "haze": 0.2, "spots": 1.0}, true)
				2:   # UE 太阳 (-3, -70)（刚落山；手机的单级阴影太斜会拉出很长的影子，压到 -8）、(1, .55, .32)、0.25，天空 .7、天光 .6，雾 (.16, .22, .38) + 朝太阳 (.85, .48, .28)，湿 .15
					w.merge({"pitch": -8.0, "yaw": -70.0, "color": Color(1.0, 0.63, 0.72), "energy": 0.20, "sky": "HoshiDusk", "sky_gain": 0.61, "ambient": 1.50, "fog": Color(0.14, 0.21, 0.38), "fog_d": 0.00025, "exposure": 1.12, "wet": 0.15, "night": true, "glow": false, "emit": 1.5, "petals": 0.0, "sat": 1.05, "warm": 0.0, "spots": 0.45}, true)
				_:   # UE 太阳（月光）(-34, 0)、(.55, .68, 1)、0.25，天空 .18、天光 .35，雾 (.035, .05, .09) 0.0015，湿 .25；
					# 雾按晴夜放淡（手机的雾不随高度变薄，太浓会把远处发光的天际线吞掉），雾色不低于 0.4 × 天空地平线平均色（Gfx.fog_base 才不出负数）
					w.merge({"pitch": -34.0, "yaw": 0.0, "color": Color(0.55, 0.68, 1.0), "energy": 0.48, "sky": "HoshiNight", "sky_gain": 0.88, "ambient": 2.6, "fog": Color(0.06, 0.07, 0.10), "fog_d": 0.0005, "exposure": 1.39, "wet": 0.3, "night": true, "petals": 0.0, "sat": 1.04, "spots": 1.0}, true)
		_:
			match idx:
				1:
					w.merge({"pitch": -11.0, "yaw": 82.0, "color": Color(1.0, 0.64, 0.38), "energy": 1.76, "sky": "FujiSunset", "fog": Color(0.62, 0.52, 0.58), "fog_d": 0.000034, "ambient": 1.88, "exposure": 1.52, "petals": 0.85, "warm": 1.0}, true)
				2:
					if map_id == "TrainingPark":
						w.merge({"pitch": -60.0, "yaw": -45.0, "color": Color(0.86, 0.92, 1.0), "energy": 0.75, "sky": "KuroNight", "ambient": 1.9, "fog": Color(0.21, 0.23, 0.26), "fog_d": 0.00041, "exposure": 1.25, "night": true, "petals": 0.0}, true)
					else:
						w.merge({"pitch": -46.0, "yaw": -68.0, "color": Color(1.0, 0.95, 0.87), "energy": 1.72, "exposure": 1.13, "sky": "FujiCloudy", "fog": Color(0.62, 0.70, 0.80), "fog_d": 0.000125, "wet": 0.8, "petals": 0.45}, true)
	# 按线性空间补偿沥青和训练场标线的反照率，联机天气过渡同步插值。
	w.road_gain = 1.0
	w.floor_value = 0.058
	match map_id:
		"TrainingPark":
			w.floor_value = [0.028, 0.044, 0.019][clampi(idx, 0, 2)]
			if idx == 0:
				w.merge({"fog": Color(0.735, 0.77, 0.815), "fog_d": 0.000075}, true)
			elif idx == 1:
				w.merge({"fog": Color(0.67, 0.565, 0.48), "fog_d": 0.000078, "exposure": 1.32, "warm": 0.6}, true)
		"MomijiTouge":
			w.road_gain = [0.93, 1.13, 1.79][clampi(idx, 0, 2)]
		"GinreiPass":
			w.road_gain = [1.06, 1.33, 1.32][clampi(idx, 0, 2)]
		"HoshishioBay":
			w.road_gain = 0.72
		"KuroshioCircuit", "AkaneWind":
			w.road_gain = [0.72, 0.77, 1.06][clampi(idx, 0, 2)]
	return w
