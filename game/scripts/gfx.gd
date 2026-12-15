class_name Gfx
extends RefCounted
# v2.14 移动版画质的开关和按天气的参数（规格14 §4.2：G1 雾、G2 车漆、G4 调色、G5 树叶、G7 MetalFX、G8 掉帧、G10 夜里泛光；§2.5 地表散布）
# 只影响画面，不影响玩法、联机和判定。world.gd（环境 / 雾 / 后期）、mats.gd（车漆 / 树叶）、perf.gd、scatter.gd 读这里。
# A/B 测试（gfx_test.gd 的 --gfxshots / --gfxbench）把 on 切成 false = v2.13 的画面，同一个进程里前后对比；正式版 on 永远是 true。

static var on := true

# G4 调色（AgX 还是调过的 ACES：合并后统一测试时出前后截图给用户选，见 notes_v214_gfx.md）。
# 三版都在，随时能切：代码里改这个默认值，或者命令行 --gfxtone=v213|agx|aces（统一测试时整套截图换着出）；
# --gfxshots 一次出 v2.13 / AgX / 调过的 ACES 三张
const TONE_V213 := 0     # v2.13：ACES、white 6，手机不做色彩调整
const TONE_AGX := 1      # AgX（用它自带的对比度参数）+ 按天气的饱和度
const TONE_ACES := 2     # ACES + 按天气的饱和度 / 对比度
static var tone := _arg_tone(TONE_AGX)

static func _arg_tone(dflt: int) -> int:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--gfxtone="):
			var v := a.substr(10)
			if v == "v213":
				return TONE_V213
			if v == "agx":
				return TONE_AGX
			if v == "aces":
				return TONE_ACES
	return dflt

# G7 iOS MetalFX 空间超分：设置项，默认关。存档和设置页那一行归界面（Save 存、设置页只在 metalfx_ok() 为真时显示），
# 切换后调 perf.apply()。CI 的 macOS 虚拟显卡跑不到，只能用户真机试
static var metalfx := false
static var _mfx := -1    # -1 还没查；0 不支持；1 支持

# ---------------------------------------------------------------- G7
# A14 及以后（含 M 系列 iPad）、Metal 驱动、引擎报告支持 MetalFX 空间超分（MTLFXSpatialScalerDescriptor.supportsDevice）才算
static func metalfx_ok() -> bool:
	if _mfx < 0:
		_mfx = 0
		if OS.get_name() == "iOS" and RenderingServer.get_current_rendering_driver_name() == "metal" and apple_gen() >= 14:
			var rd := RenderingServer.get_rendering_device()
			if rd != null and rd.has_feature(RenderingDevice.SUPPORTS_METALFX_SPATIAL):
				_mfx = 1
	return _mfx == 1

static func metalfx_on() -> bool:
	return on and metalfx and metalfx_ok()

# 苹果 GPU 的芯片代数：“Apple A14 GPU” → 14，“Apple A17 Pro GPU” → 17；M 系列算 99；认不出（含 CI 的虚拟显卡）0
static func apple_gen(adapter := "") -> int:
	var n := (adapter if adapter != "" else RenderingServer.get_video_adapter_name()).to_lower()
	var i := n.find("apple a")
	if i >= 0:
		var s := n.substr(i + 7)
		var k := 0
		while k < s.length() and s.unicode_at(k) >= 48 and s.unicode_at(k) <= 57:
			k += 1
		return s.substr(0, k).to_int() if k > 0 else 0
	if n.find("apple m") >= 0:
		return 99
	return 0

# ---------------------------------------------------------------- G1 / G4 / G10：按天气的参数
# ap 空气透视；sun 太阳散射；hf 高度雾密度（0 = 不开）：hf_h 雾顶的绝对高度（Godot y），hf_cam > 0 时雾顶 = 相机高度 − hf_cam（每帧跟）；
# sat / con：ACES 方案的饱和度 / 对比度；agx_sat / agx_con：AgX 方案的饱和度和 AgX 对比度参数（引擎默认 1.25）
# Godot 的高度雾只看像素的世界高度、不看距离：雾顶以下的东西不管多近都一样雾。所以红枫晨雾的雾顶跟着相机（总在路面以下十来米，
# 往下看山谷是一层雾，脚下的路和路边不雾）；富士湖面的薄雾用绝对高度，只盖住湖面和湖岸，雾顶低于湖边的路
static func look(map_id: String, idx: int, wx: Dictionary = {}) -> Dictionary:
	var l := {"ap": 0.5, "sun": 0.0, "hf": 0.0, "hf_h": 0.0, "hf_cam": 0.0, "sat": 1.06, "con": 1.03, "agx_sat": 1.14, "agx_con": 1.33}
	match map_id:
		"MomijiTouge":
			match idx:
				1:   # 山谷晨雾：雾本来就浓，空气透视少一点（浓雾里透出天空不好看），朝太阳的雾发亮，山谷里一层雾
					l.merge({"ap": 0.35, "sun": 0.30, "hf": 0.025, "hf_cam": 14.0, "sat": 0.97, "con": 1.0, "agx_sat": 1.03, "agx_con": 1.25}, true)
				2:   # 夕照红叶
					l.merge({"ap": 0.55, "sun": 0.25, "sat": 1.05, "con": 1.05, "agx_sat": 1.12, "agx_con": 1.37}, true)
				_:
					l.merge({"sat": 1.07, "agx_sat": 1.15, "agx_con": 1.35}, true)
		"KuroshioCircuit":
			match idx:
				1:   # 午夜霓虹（夜里开泛光，_post）
					l.merge({"ap": 0.4, "sat": 1.10, "con": 1.06, "agx_sat": 1.20, "agx_con": 1.40}, true)
				2:
					l.merge({"sat": 1.07, "agx_sat": 1.15}, true)
				_:   # 黄金日落
					l.merge({"sun": 0.25, "sat": 1.05, "con": 1.05, "agx_sat": 1.12, "agx_con": 1.35}, true)
		"TrainingPark":
			match idx:
				1:   # 湖畔日落
					l.merge({"ap": 0.55, "sun": 0.22, "sat": 1.05, "con": 1.05, "agx_sat": 1.12, "agx_con": 1.37}, true)
				2:   # 夜间灯光
					l.merge({"ap": 0.4, "sat": 1.06, "con": 1.04, "agx_sat": 1.15, "agx_con": 1.37}, true)
				_:
					l.merge({"sat": 1.08, "agx_sat": 1.16}, true)
		"FujiSakura":
			match idx:
				1:   # 金色黄昏：朝太阳的雾发暖，湖面一层薄雾
					l.merge({"ap": 0.55, "sun": 0.22, "hf": 0.12, "hf_h": 1.0, "sat": 1.05, "con": 1.05, "agx_sat": 1.12, "agx_con": 1.37}, true)
				2:   # 雨后初霁：湖面的雾更明显
					l.merge({"sun": 0.06, "hf": 0.16, "hf_h": 1.4, "sat": 1.0, "con": 1.04, "agx_sat": 1.06, "agx_con": 1.31}, true)
				_:
					l.merge({"sat": 1.08, "agx_sat": 1.16}, true)
		# 两张新图都不开高度雾：银岭峠有隧道、冰湖盆地，星汐湾有海底隧道和贴着海面的路，高度雾只看高度，雾顶以下（隧道里）不管多近都一样雾
		"GinreiPass":
			match idx:
				1:   # 雪山黄昏：朝太阳的雾发暖（粉紫晚霞）
					l.merge({"ap": 0.55, "sun": 0.22, "sat": 1.05, "con": 1.05, "agx_sat": 1.12, "agx_con": 1.37}, true)
				2:   # 飘雪阴天：雪雾本来就浓，空气透视少一点、不加太阳散射；低饱和低对比（UE 0.92 / 0.98）
					l.merge({"ap": 0.35, "sat": 0.95, "con": 0.99, "agx_sat": 1.0, "agx_con": 1.25}, true)
				_:   # 晴空雪原：满眼白雪，饱和度比别的晴天低一点（UE 1.04），不然雪发蓝
					l.merge({"sat": 1.04, "agx_sat": 1.10}, true)
		"AkaneWind":
			# 海上大桥的低太阳和远处风机，保留海天线的冷暖反差。
			match idx:
				0:
					l.merge({"ap": 0.58, "sun": 0.29, "agx_sat": 1.12, "agx_con": 1.36}, true)
				1:
					l.merge({"ap": 0.38, "agx_sat": 1.10, "agx_con": 1.32}, true)
				2:
					l.merge({"ap": 0.54, "sun": 0.12, "agx_sat": 1.11}, true)
		"HoshishioBay":
			match idx:
				1:   # 雨夜（夜里开泛光，_post）：雨雾浓，空气透视少一点
					l.merge({"ap": 0.35, "sat": 1.06, "con": 1.04, "agx_sat": 1.15, "agx_con": 1.38}, true)
				2:   # 蓝调黄昏（灯亮了，不开泛光）：朝落日方向的雾发暖
					l.merge({"ap": 0.55, "sun": 0.18, "sat": 1.05, "con": 1.04, "agx_sat": 1.12, "agx_con": 1.37}, true)
				_:   # 星夜霓虹（夜里开泛光）：同黑潮的午夜霓虹
					l.merge({"ap": 0.4, "sat": 1.10, "con": 1.06, "agx_sat": 1.20, "agx_con": 1.40}, true)
		_:   # 表里没写的图（新图）：不开高度雾（不知道哪里是水、雾顶会不会盖到路）；按天气的夜里 / 暖色调一个大概，新图定稿后照上面加一段
			if wx.get("night", false):
				l.merge({"ap": 0.4, "sat": 1.08, "con": 1.05, "agx_sat": 1.18, "agx_con": 1.40}, true)
			elif float(wx.get("warm", 0.0)) > 0.3:
				l.merge({"ap": 0.55, "sun": 0.22, "sat": 1.05, "con": 1.05, "agx_sat": 1.12, "agx_con": 1.37}, true)
	return l

# 天空辐射度图在水平方向（最模糊几层）的平均色，sky_gain = 1 时。scripts/gfx_sky_ap.py 从 assets/sky/<天空>_rad.png
# （assets-godot 的 1024×512 RGBE；旧的 256×128 .hdr 算出来差 1% 以内）算出；换天空图、加新图的天空后重跑替换
const SKY_AVG := {
	"FujiClear": Color(0.384, 0.454, 0.603),
	"FujiCloudy": Color(0.370, 0.397, 0.416),
	"FujiSunset": Color(0.438, 0.351, 0.389),
	"GinreiClear": Color(0.594, 0.736, 0.963),
	"GinreiDusk": Color(0.437, 0.349, 0.443),
	"GinreiSnowfall": Color(0.449, 0.453, 0.450),
	"HoshiDusk": Color(0.233, 0.264, 0.337),
	"HoshiNight": Color(0.095, 0.108, 0.106),
	"HoshiRain": Color(0.076, 0.081, 0.090),
	"KuroNight": Color(0.082, 0.099, 0.126),
	"KuroSunset": Color(0.383, 0.439, 0.470),
	"MomijiClear": Color(0.453, 0.477, 0.445),
	"MomijiMist": Color(0.440, 0.436, 0.442),
	"MomijiSunset": Color(0.342, 0.354, 0.399),
}

# 打开空气透视后的雾色：辐射度图地平线以下是照片里的地面，平均比可见的地平线暗一半；不补偿的话远山整体变暗、按方向忽明忽暗。
# 雾色' = (天气雾色 − ap × 平均色) / (1 − ap)：各方向平均起来还是原来的雾色，只留下方向差（朝太阳暖、背太阳冷）
static func fog_base(wx: Dictionary, ap: float) -> Color:
	var f: Color = wx["fog"]
	if ap <= 0.0:
		return f
	# 表里没有的天空（新图）：按现有几张的典型比例（平均色约为雾色的 0.6）估；新天空应该用脚本算好加进表
	var r: Color = SKY_AVG.get(String(wx.get("sky", "")), f * 0.6)
	var g := float(wx.get("sky_gain", 1.0))
	var k := 1.0 / (1.0 - ap)
	return Color(clampf((f.r - ap * r.r * g) * k, 0.0, 1.8), clampf((f.g - ap * r.g * g) * k, 0.0, 1.8), clampf((f.b - ap * r.b * g) * k, 0.0, 1.8))

# ---------------------------------------------------------------- 规格15 写实化（v2.15，RealFx 读）
# real = false：v2.14 的画面（gfx_test 的 A/B 截图用；正式版永远 true）
static var real := true

# 按天气：cloud 云影强度（0 = 不开）、cover 云量、scale 一块云图多少米、wind 云影漂移（m/s，Godot x / z）；
# rain 雨丝量（0–1）、rain_wind 雨的水平风（m/s）；vig 暗角、grain 胶片颗粒（只给 Mac）。数值同 UE 的 ApexWeatherV215.cpp（训练场：夜间借黑潮午夜，其余借富士同序号）
static func real_look(map_id: String, idx: int, wx: Dictionary = {}) -> Dictionary:
	var l := {"cloud": 0.0, "cover": 0.35, "scale": 1100.0, "wind": Vector2.ZERO, "rain": 0.0, "rain_wind": Vector2.ZERO, "vig": 0.0, "grain": 0.0}
	if not real:
		return l
	var night: bool = wx.get("night", false)
	l["vig"] = 0.32 if night else 0.25
	l["grain"] = 0.06 if night else 0.035    # 只有 Mac 用（RealFx）
	var m := map_id
	var i := idx
	if m == "TrainingPark":
		m = "KuroshioCircuit" if i == 2 else "FujiSakura"
		i = 1 if i == 2 else i
	var c := []    # 强度, 云量, 尺度, 风 x, 风 z
	match m:
		"FujiSakura":
			c = [[0.45, 0.32, 1100.0, 7.0, 3.0], [0.30, 0.35, 1300.0, 5.0, 2.0], [0.55, 0.48, 900.0, 9.0, 3.0]][clampi(i, 0, 2)]
		"MomijiTouge":
			c = [[0.45, 0.33, 1000.0, 6.0, -2.0], [0.20, 0.40, 900.0, 3.0, 1.0], [0.30, 0.35, 1300.0, 5.0, 2.0]][clampi(i, 0, 2)]
		"GinreiPass":
			if i != 2:    # 飘雪阴天没有直射光
				c = [[0.50, 0.28, 1500.0, 10.0, 4.0], [0.25, 0.35, 1300.0, 5.0, 2.0]][clampi(i, 0, 1)]
		"KuroshioCircuit":
			if i != 1:    # 午夜霓虹没有云影
				c = [[0.30, 0.35, 1300.0, 6.0, 2.0], [], [0.45, 0.30, 1100.0, 8.0, 3.0]][clampi(i, 0, 2)]
		"AkaneWind":
			if i != 1:
				c = [0.38, 0.36, 850.0, 14.0, -5.0]
		"HoshishioBay":
			if i == 1:    # 雨夜
				l["rain"] = 1.0
				l["rain_wind"] = Vector2(1.5, 0.6)
	if c.size() == 5:
		l.merge({"cloud": c[0], "cover": c[1], "scale": c[2], "wind": Vector2(c[3], c[4])}, true)
	return l

# ---------------------------------------------------------------- §2.5 地表散布
# 半径（米，按画质档）：手机 流畅 不放 / 均衡 36 / 精致 50 / 极致 64；Mac 36 / 50 / 60 / 72
static func scatter_radius(q: int) -> float:
	if Desk.active:
		return [36.0, 50.0, 60.0, 72.0][clampi(q, 0, 3)]
	return [0.0, 36.0, 50.0, 64.0][clampi(q, 0, 3)]

# 密度倍数（按画质档）
static func scatter_density(q: int) -> float:
	return [0.6, 0.85, 1.0, 1.0][clampi(q, 0, 3)]

# ---------------------------------------------------------------- v2.15 极致档（规格15 §7）
# 好画质档：两级阴影 + 4096 阴影图、全天泛光和色彩调整、清楚的天空反射。Mac 均衡起就是（Desk.hq）；手机只有极致档
static func hq(q: int) -> bool:
	return Desk.hq(q) or q >= 3

# 极致档在 M 系列 Mac / iPad、A15 及以后的 iPhone 上换 Forward+ 渲染器（屏幕空间反射、环境光遮蔽、间接光、体积雾、软阴影；Mobile 渲染器都没有）。
# 渲染器只能在启动时定：project.godot 的 application/config/project_settings_override 指向 RENDER_CFG，这个文件存在时引擎启动就读它
# （里面把 rendering_method 和 rendering_method.mobile 改成 forward_plus）；选极致时写、换回别的档时删，重启生效。
# 联网更新只换脚本和素材，老安装包的 project.godot 没有这一项：读不到就不提供（要装 v2.15 的完整包）。
# 防闪退：boot.gd 每次用 Forward+ 启动先把 RENDER_TRY 的次数加一，main 跑稳 12 秒后删掉；连续两次没跑稳 boot.gd 就删掉 RENDER_CFG 换回 Mobile，
# 并写 RENDER_FAIL（以后不再提供，设置页提示一次）。boot.gd 在更新包挂上之前运行、不能引用这里，路径在那边另写一份
const RENDER_CFG := "user://apex_render.cfg"
const RENDER_TRY := "user://apex_render_try.txt"
const RENDER_FAIL := "user://apex_render_fail.txt"

# 当前是不是 Forward+ 在渲染
static func fplus() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus"

# 这台设备的极致档能不能换 Forward+（测试用 --fpok 强制能）
static func fplus_ok() -> bool:
	if OS.get_cmdline_user_args().has("--fpok"):
		return true
	if String(ProjectSettings.get_setting("application/config/project_settings_override", "")) != RENDER_CFG:
		return false
	if FileAccess.file_exists(RENDER_FAIL) or DisplayServer.get_name() == "headless":
		return false
	var g := apple_gen()
	if OS.get_name() == "macOS":
		return g == 99
	if OS.get_name() == "iOS":
		return g >= 15 and RenderingServer.get_current_rendering_driver_name() == "metal"
	return false

# 贵的那几样（间接光 SSIL、体积雾）：iPhone 上不开，M 系列（Mac / iPad）和电脑上开
static func fplus_heavy() -> bool:
	return not (OS.get_name() == "iOS" and apple_gen() < 99) and not OS.has_feature("android")

# Godot 4.7 的体积雾在没有图像原子操作时使用存储缓冲区。部分 Metal 设备报告支持
# 图像原子操作，却不支持雾贴图的 R32_UINT 格式，创建失败会让雨夜的路面和车身全黑。
static func volumetric_fog_supported() -> bool:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return false
	if not rd.has_feature(RenderingDevice.SUPPORTS_IMAGE_ATOMIC_32_BIT):
		return true
	const USAGE := RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_ATOMIC_BIT
	return rd.texture_is_format_supported_for_usage(RenderingDevice.DATA_FORMAT_R32_UINT, USAGE)

# 下次启动用不用 Forward+：写 / 删 RENDER_CFG。返回“要重启才生效”（想要的和现在跑的不一样）。path 给测试用
static func want_fplus(on: bool, path := RENDER_CFG) -> bool:
	if on:
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f != null:
			f.store_string("; APEX DRIFT v2.15 极致档：下次启动用 Forward+ 渲染（设置页换回别的画质档时删掉，见 gfx.gd）\n[rendering]\n\nrenderer/rendering_method=\"forward_plus\"\nrenderer/rendering_method.mobile=\"forward_plus\"\n")
			f.close()
	elif FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
		if path == RENDER_CFG and FileAccess.file_exists(RENDER_TRY):
			DirAccess.remove_absolute(RENDER_TRY)
	return on != fplus()

# Forward+ 跑稳了（main 进游戏 12 秒后调）：清掉防闪退的次数
static func fplus_confirm() -> void:
	if FileAccess.file_exists(RENDER_TRY):
		DirAccess.remove_absolute(RENDER_TRY)
