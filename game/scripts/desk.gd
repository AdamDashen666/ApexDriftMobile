class_name Desk
extends RefCounted
# 桌面（Mac）版：画质、玩法和 iOS 版完全一样，只换操作方式（键盘 / 手柄 / 鼠标）、窗口和设置项。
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
