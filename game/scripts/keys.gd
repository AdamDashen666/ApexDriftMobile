class_name Keys
extends RefCounted
# 键盘键位（ui_parity C2 / D1，照 UE Core/ApexKeyBindings.cpp）：14 个动作，默认键和 UE 一样；只在 Mac 的设置“按键”页能改，
# 手机接蓝牙键盘时也按这张表。方向键、手柄、Esc / P、回车、Tab 固定不能改。冲突时两个动作互换；存档只存改过的（Save.keys：动作 id -> 物理键码），
# 以后调整默认键位时没改过的玩家自动跟上。手柄键位固定（D2）：A / X 手刹、RT 油门、LT 刹车、左摇杆转向、RB / LB 升降挡、Y 视角、
# 右摇杆按下后视、View 复位、十字键 ↑ 车灯 / ↓ 自动漂移 / → 运镜、Menu 暂停、B 道具。

# [id, 设置页名字, 简称（HUD / 键盘图）, 说明, 手柄, 默认键]
const ACTIONS := [
	["throttle", "油门", "油门", "加速", "方向键 ↑ · 手柄 RT", KEY_W],
	["brake", "刹车 / 倒车", "刹车", "减速，停住后按住倒车", "方向键 ↓ · 手柄 LT", KEY_S],
	["left", "左转", "左转", "方向往左打", "方向键 ← · 手柄左摇杆", KEY_A],
	["right", "右转", "右转", "方向往右打", "方向键 → · 手柄左摇杆", KEY_D],
	["hand", "手刹", "手刹", "点一下起漂，别一直按住", "手柄 A / X", KEY_SPACE],
	["shift_up", "升挡", "升挡", "手动挡时升一挡", "手柄 RB", KEY_E],
	["shift_down", "降挡", "降挡", "手动挡时降一挡", "手柄 LB", KEY_Q],
	["camera", "切换视角", "视角", "几个机位轮流切换", "手柄 Y", KEY_C],
	["look_back", "向后看", "后视", "按住看车后", "手柄右摇杆按下", KEY_B],
	["reset", "复位", "复位", "回到赛道；游乐场连按两次回起点", "手柄 View", KEY_R],
	["lights", "车灯", "车灯", "开关前大灯", "手柄十字键 ↑", KEY_H],
	["auto", "自动漂移", "自动", "自动漂一圈，按驾驶键接管", "手柄十字键 ↓", KEY_F],
	["director", "自动运镜", "运镜", "自动漂移时开关电影运镜", "手柄十字键 →", KEY_V],
	["item", "使用道具", "道具", "联机竞速时用掉手里的道具", "手柄 B", KEY_G],
]
# 新加的动作的默认键被玩家改给了别的动作时，从这里挑一个空着的键（同 UE）
const SPARE := [KEY_G, KEY_T, KEY_Y, KEY_U, KEY_I, KEY_O, KEY_J, KEY_K, KEY_L, KEY_N, KEY_M, KEY_Z, KEY_X, KEY_1, KEY_2, KEY_3, KEY_4, KEY_5]

static var bound := {}           # 动作 id -> 物理键码
static var version := 1          # 改键后 +1（界面上带键名的文字跟着刷新）

static func _index(id: String) -> int:
	for i in ACTIONS.size():
		if ACTIONS[i][0] == id:
			return i
	return -1

static func default_key(id: String) -> int:
	var i := _index(id)
	return int(ACTIONS[i][5]) if i >= 0 else 0

static func info(id: String) -> Array:
	var i := _index(id)
	return ACTIONS[i] if i >= 0 else ["", "", "", "", "", 0]

# 读存档里改过的键：不合法的忽略；新动作默认键被占了就换空键；手改出重复键整套退回默认
static func load_saved(saved: Dictionary) -> void:
	bound.clear()
	for a in ACTIONS:
		bound[a[0]] = int(a[5])
	var from_save := {}
	for a in ACTIONS:
		var id: String = a[0]
		if saved.has(id):
			var k := int(saved[id])
			if can_bind(k) == "":
				bound[id] = k
				from_save[id] = true
	for a in ACTIONS:
		var id: String = a[0]
		if from_save.has(id):
			continue
		var taken := false
		for b in ACTIONS:
			if b[0] != id and int(bound[b[0]]) == int(bound[id]):
				taken = true
		if not taken:
			continue
		for k in SPARE:
			var used := can_bind(k) != ""
			for b in ACTIONS:
				used = used or int(bound[b[0]]) == k
			if not used:
				bound[id] = k
				break
	var seen := {}
	for a in ACTIONS:
		var k := int(bound[a[0]])
		if seen.has(k):
			reset_all()
			return
		seen[k] = true
	version += 1

static func key(id: String) -> int:
	if bound.is_empty():
		load_saved({})
	return int(bound.get(id, default_key(id)))

# 当前按住（物理键）
static func held(id: String) -> bool:
	var k := key(id)
	return k != 0 and Input.is_physical_key_pressed(k)

# 这个按键事件是不是这个动作（按物理键比）
static func is_key(ev: InputEventKey, id: String) -> bool:
	var code := ev.physical_keycode if ev.physical_keycode != 0 else ev.keycode
	return code == key(id)

static func find(code: int) -> String:
	for a in ACTIONS:
		if key(a[0]) == code:
			return a[0]
	return ""

# 能不能绑：不能的返回原因（同 UE CanBind 的文案）
static func can_bind(code: int) -> String:
	if code == 0 or code == KEY_UNKNOWN:
		return "无效的按键"
	if code == KEY_ESCAPE or code == KEY_P:
		return "Esc 和 P 固定用来暂停"
	if code == KEY_ENTER or code == KEY_KP_ENTER or code == KEY_TAB:
		return "回车和 Tab 留给菜单使用"
	if code == KEY_UP or code == KEY_DOWN or code == KEY_LEFT or code == KEY_RIGHT:
		return "方向键固定用于驾驶"
	if code == KEY_F11:
		return "F11 固定用来切换全屏"
	return ""

# 改键：被别的动作占着就互换。返回被换走的动作 id（没有冲突返回 ""）；不合法 / 没变化返回 "-"
static func set_key(id: String, code: int) -> String:
	if _index(id) < 0 or can_bind(code) != "" or key(id) == code:
		return "-"
	var other := find(code)
	if other != "":
		bound[other] = key(id)
	bound[id] = code
	version += 1
	return other

static func reset_all() -> void:
	bound.clear()
	for a in ACTIONS:
		bound[a[0]] = int(a[5])
	version += 1

# 存档用：只存改过的
static func saved() -> Dictionary:
	var out := {}
	for a in ACTIONS:
		if key(a[0]) != int(a[5]):
			out[a[0]] = key(a[0])
	return out

static func is_default() -> bool:
	return saved().is_empty()

static func key_name(code: int) -> String:
	match code:
		0:
			return "—"
		KEY_SPACE:
			return "空格"
		KEY_SHIFT:
			return "Shift"
		KEY_CTRL:
			return "Control" if OS.get_name() == "macOS" else "Ctrl"
		KEY_ALT:
			return "Option" if OS.get_name() == "macOS" else "Alt"
		KEY_META:
			return "Command" if OS.get_name() == "macOS" else "Win"
		KEY_BACKSPACE:
			return "退格"
		KEY_CAPSLOCK:
			return "Caps"
		KEY_ESCAPE:
			return "Esc"
	var s := OS.get_keycode_string(code)
	return s if s != "" else "?"

static func name(id: String) -> String:
	return key_name(key(id))
