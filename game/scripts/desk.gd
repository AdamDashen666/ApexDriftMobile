class_name Desk
extends RefCounted
# 桌面（Mac）版：玩法和 iOS 版一样，换操作方式（键盘 / 手柄 / 鼠标）、窗口和设置项；
# 画质（2026-12，用户要“Mac 版画质更好，但不能太吃性能”）在 Mobile 渲染器里挑便宜的提升：
#   起步分辨率更高 + 超分（Apple 芯片上 MetalFX 空间超分；Mobile 渲染器没有 FSR 1.0，其他 Mac 双线性）、4 倍 MSAA、两级阴影 + 4096 阴影图、
#   树 / 草 / 道具画得更远、柔和泛光和色彩调整、天空反射更清楚、路面各向异性过滤（只在 Apple GPU 上，见 important.md）。
#   动态分辨率照旧盯着屏幕刷新率保帧。
# 由导出预设的 apex_desktop 特性打开；CI 用 --desktest / --desktop 在别的系统上强制打开。
# active 为假时全项目的行为和手机版一致。

static var active := false

static func init(args: PackedStringArray) -> void:
	active = OS.has_feature("apex_desktop") or args.has("--desktest") or args.has("--desktop")

static func set_fullscreen(on: bool) -> void:
	if not active or DisplayServer.get_name() == "headless":
		return
	if on:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		return
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	var area := DisplayServer.screen_get_usable_rect()
	var s := Vector2i(Vector2(area.size) * 0.8)
	DisplayServer.window_set_size(s)
	DisplayServer.window_set_position(area.position + (area.size - s) / 2)

# ---- 画质（q：0 流畅 1 均衡 2 精致 3 极致）
# 起步渲染行数 / 最低行数（手机版是 640/800/1080/1280 和 430/520/640/760）
static func rows(q: int) -> float:
	return [800.0, 1200.0, 1600.0, 2000.0][clampi(q, 0, 3)]

static func min_rows(q: int) -> float:
	return [520.0, 720.0, 900.0, 1080.0][clampi(q, 0, 3)]

# 植被、树、道具、护栏的可见距离倍数（载入地图时生效）。手机只有极致档加远（v2.15）
static func dist_mul(q: int) -> float:
	if active:
		return [1.0, 1.45, 1.8, 2.2][clampi(q, 0, 3)]
	return 1.35 if q >= 3 else 1.0

# 好画质档（均衡、精致）：两级阴影、泛光、色彩调整、清楚的天空反射
static func hq(q: int) -> bool:
	return active and q >= 1

# 只认 Apple 芯片（M 系列）的 GPU：CI 的 macOS 虚拟机是 “Apple Paravirtual device”（Apple5，和 A12 一样采样器槽不够、没有 MetalFX），Intel Mac 也不开
static func apple_gpu() -> bool:
	return RenderingServer.get_video_adapter_name().to_lower().begins_with("apple m")

# 路面各向异性过滤：A12 及更老的 iPhone 采样器槽不够会整块不显示（important.md），只在 Mac 的 Apple GPU 上开
static func aniso() -> bool:
	return active and apple_gpu()

# 超分：Apple 芯片上用 MetalFX 空间超分（只在 Metal 驱动下有）。FSR 1.0 只在 Forward+ 渲染器里有
# （Godot 文档：Mobile 渲染器会退回双线性），所以别的 Mac 一律双线性
static func upscaler() -> int:
	if OS.get_name() == "macOS" and apple_gpu() and ClassDB.class_has_integer_constant("Viewport", "SCALING_3D_MODE_METALFX_SPATIAL"):
		return ClassDB.class_get_integer_constant("Viewport", "SCALING_3D_MODE_METALFX_SPATIAL")
	return Viewport.SCALING_3D_MODE_BILINEAR

static func upscaler_name() -> String:
	if not active or upscaler() == Viewport.SCALING_3D_MODE_BILINEAR:
		return "双线性"
	return "MetalFX"
