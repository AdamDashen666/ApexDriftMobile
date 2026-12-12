class_name Chaos214
extends Node3D
# v2.14 的随机效果 81–100（规格14 §8.6–§8.8；数值都从 ChaosTable 读）。Chaos（chaos.gd）的子节点：
# Chaos._start 把这 20 个交给 begin，到时 / 被顶掉 end、clear_all 时 clear；每个物理帧 tick（只判自己的车），
# 每帧 frame（Chaos._process 里调：排在 Cam / Car 的 _process 之后，所以能在追车镜头算好以后改镜头、在车的外观摆好以后再转 / 藏）。
# - 世界里的东西（风车、红绿灯、竹蜻蜓、橡胶圈、光晕、尾流风带、电弧、道具箱罩子、气泡）在 _ready 建好池子，比赛中不新建；只画自己附近（400 米）。
# - 车模（大换车、追影）借 ChaosWorld 的车模池（_cv_take / _cv_release），效果结束全部还回去；联机随机效果房间开跑时每种车预载一辆。
# - 镜头 / 画面类（倾斜世界的横滚、水下、转播、环绕、像素、变焦）自己管 0.4 秒过渡；Chaos._activate / clear_all 会叫 view_reset 立刻复原。
# - B 段（依赖 v2.14 比赛逻辑，race-godot 那一路做完再接）：lava_floor、tsunami、ducks 现在只出横幅，不起作用。
# 车上只用 car.gd 现有的倍率 / 开关（cx_*、gravity_scale、cx_acc_v、cx_spin_add、chaos_kick / forward / hmul / set_hvel、strike、yaw_kick、hit_barrier）。

const IDS := ["tilt", "lava_floor", "underwater", "tsunami", "sweepers", "red_light", "ducks", "copter", "backwards", "bumper_cars",
	"car_swap", "tv_cam", "orbit_cam", "pixel", "dolly_zoom", "slipstream", "static_shock", "box_leader", "leader_ghost", "overtake"]
const HUD_IDS := ["red_light", "tilt", "tv_cam", "slipstream", "box_leader", "leader_ghost", "overtake"]
const FAR := 400.0
const SLOTS := 8
const RAMP := 0.4
const ORB_MIN_R := 4.0           # 环绕镜头防穿（规格14 §8 第 9 条）：半径最小 4 m
const ORB_SMOOTH_S := 0.3        # 半径放大的平滑时间常数（收小立即生效）
const ORB_NEAR_M := 2.5          # 探测碰到东西时离车最近 2.5 m
const CAM_PROBE_R := 0.3         # 镜头防穿的球形探测半径
const CAM_BACK_M := 0.5          # 放在碰撞点前 0.5 m
const ROAD_HW := 8.95          # 路面半宽（规格14 §1.1：只给摆放用，统一 8.95）
const SWEEP_N := 8
const BUB_N := 96
const ARC_N := 12
const ICON_N := 4
const GHOST_N := 80            # 追影的轨迹缓存（0.05 秒一份，留 4 秒）
const WATER_FOG := Color(0.08, 0.36, 0.42)

# 像素世界：读屏幕，按竖直 rows 个方块取色、每个通道量化成 levels 级、4×4 有序抖动（k = 过渡 0..1）
const PIXEL_SHADER := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D scr : hint_screen_texture, filter_nearest, repeat_disable;
uniform float k = 0.0;
uniform float rows = 90.0;
uniform float levels = 5.0;
uniform float dither = 0.5;
float b2(float x, float y) { return 2.0 * abs(x - y) + y; }
void fragment() {
	vec2 res = 1.0 / SCREEN_PIXEL_SIZE;
	float bs = max(res.y / max(rows, 1.0), 1.0);
	vec2 cell = floor(SCREEN_UV * res / bs);
	vec2 uv = clamp((cell + 0.5) * bs / res, vec2(0.0), vec2(1.0));
	vec3 c = textureLod(scr, uv, 0.0).rgb;
	float bx = mod(cell.x, 4.0);
	float by = mod(cell.y, 4.0);
	float th = (4.0 * b2(mod(bx, 2.0), mod(by, 2.0)) + b2(floor(bx * 0.5), floor(by * 0.5)) + 0.5) / 16.0 - 0.5;
	float n = max(levels - 1.0, 1.0);
	vec3 q = clamp(floor(c * n + 0.5 + th * dither) / n, 0.0, 1.0);
	vec3 o = textureLod(scr, SCREEN_UV, 0.0).rgb;
	COLOR = vec4(mix(o, q, k), 1.0);
}
"""

# 盖在画面上（不读屏幕）：水下（蓝绿色调 + 晃动的焦散 + 往上冒的气泡）、尾流（屏幕两边的风线）、静电（蓝白一闪）
const OVER_SHADER := """
shader_type canvas_item;
render_mode unshaded;
uniform float water = 0.0;
uniform float wind = 0.0;
uniform float zap = 0.0;
float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
void fragment() {
	vec2 res = 1.0 / SCREEN_PIXEL_SIZE;
	vec2 uv = SCREEN_UV;
	vec2 q = (uv - 0.5) * vec2(res.x / res.y, 1.0);
	vec4 o = vec4(0.0);
	if (water > 0.0) {
		vec2 p = q * 7.0;
		float t = TIME * 0.8;
		float c1 = sin(p.x * 1.7 + t + sin(p.y * 1.3 - t * 0.7) * 1.5);
		float c2 = sin(p.y * 1.9 - t * 1.1 + sin(p.x * 1.1 + t * 0.6) * 1.5);
		float caus = pow(clamp(1.0 - abs(c1 + c2) * 0.5, 0.0, 1.0), 6.0);
		vec3 col = vec3(0.04, 0.30, 0.36) + vec3(0.35, 0.6, 0.55) * caus * 0.35;
		float a = 0.30 + 0.14 * smoothstep(0.2, 0.9, length(q));
		vec2 g = vec2(uv.x * 26.0, uv.y * 14.0 + TIME * 1.6);
		vec2 cell = floor(g);
		float hs = hash(cell);
		vec2 f = fract(g) - vec2(0.5 + (hs - 0.5) * 0.5, 0.5);
		float r = 0.12 + 0.18 * hash(cell + 3.1);
		float ring = smoothstep(r, r - 0.05, length(f)) * smoothstep(r - 0.12, r - 0.06, length(f));
		float bub = ring * step(0.82, hs);
		col = mix(col, vec3(0.85, 0.97, 1.0), bub);
		a = max(a, bub * 0.7);
		o = vec4(col, a * water);
	}
	if (wind > 0.0) {
		float side = smoothstep(0.25, 0.48, abs(uv.x - 0.5));
		float lane = floor(uv.y * 60.0);
		float h = hash(vec2(lane, 2.3));
		float mv = fract(uv.x * 2.0 * sign(uv.x - 0.5) + TIME * 2.6 + h * 7.0);
		float ln = step(0.7, h) * smoothstep(0.0, 0.2, mv) * smoothstep(0.6, 0.2, mv);
		float la = clamp(wind * side * ln * 0.55, 0.0, 1.0);
		o = vec4(mix(o.rgb, vec3(0.85, 0.95, 1.0), la / max(o.a + la - o.a * la, 0.001)), o.a + la - o.a * la);
	}
	if (zap > 0.0) {
		float e = smoothstep(0.2, 0.9, length(q));
		float la = clamp(zap * (0.3 + 0.6 * e), 0.0, 1.0);
		o = vec4(mix(o.rgb, vec3(0.75, 0.88, 1.0), la / max(o.a + la - o.a * la, 0.001)), o.a + la - o.a * la);
	}
	COLOR = o;
}
"""

# 碰碰车的橡胶圈（MultiMesh 实例颜色 = 车漆）
const RING_SHADER := """
shader_type spatial;
render_mode cull_back, shadows_disabled;
void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 0.25;
	SPECULAR = 0.6;
	EMISSION = COLOR.rgb * 0.25;
}
"""

# 超车抢速的紫色光晕（加色，实例颜色）
const HALO_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
void fragment() { ALBEDO = COLOR.rgb * (0.7 + 0.3 * sin(TIME * 6.0)); }
"""

# 风车阵的横杆：红白条纹、发光（网格 X = 杆长方向，单位米）
const BAR_SHADER := """
shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float s = step(0.5, fract(lp.x * 0.5));
	vec3 c = mix(vec3(1.0, 0.12, 0.08), vec3(1.0, 0.95, 0.92), s);
	ALBEDO = c * (0.9 + 0.3 * sin(TIME * 5.0));
}
"""

# 发光件（红绿灯的灯、风车杆头的灯、全息外壳）：加色，边缘亮
const LAMP_SHADER := """
shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, shadows_disabled, blend_add;
uniform vec3 col : source_color = vec3(1.0);
uniform float a = 1.0;
void fragment() {
	float f = pow(1.0 - abs(dot(NORMAL, VIEW)), 1.5);
	ALBEDO = col * a * (0.55 + f * 0.9);
}
"""

# 竹蜻蜓转起来的模糊圆盘（半径 1.7 米）
const ROTOR_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float r = length(lp.xz) / 1.7;
	float an = atan(lp.z, lp.x);
	float blade = 0.5 + 0.5 * sin(an * 2.0 - TIME * 60.0);
	float m = smoothstep(1.0, 0.9, r) * smoothstep(0.0, 0.15, r) * (0.25 + 0.5 * blade);
	ALBEDO = vec3(0.95, 0.75, 0.35) * m * 0.8;
}
"""

# 尾流风带（开口圆锥，螺旋条纹往后流）
const BAND_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform float a = 0.4;
void fragment() {
	float k = smoothstep(0.35, 0.05, abs(fract(UV.y * 6.0 + UV.x * 2.0 - TIME * 2.5) - 0.5));
	ALBEDO = vec3(0.6, 0.9, 1.0) * k * a * sin(UV.y * 3.14159);
}
"""

# 静电的电弧（竖直锯齿带，中间亮、闪）
const ARC_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform float a = 1.0;
void fragment() { ALBEDO = vec3(0.55, 0.8, 1.0) * (0.6 + 0.4 * sin(TIME * 60.0 + UV.y * 30.0)) * a; }
"""

# 气泡（朝向镜头的小圆圈，MultiMesh：INSTANCE_CUSTOM.x = 大小，实例颜色 a = 淡出）
const BUBBLE_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
void vertex() {
	float sz = INSTANCE_CUSTOM.x;
	vec3 ctr = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 v = (VIEW_MATRIX * vec4(ctr, 1.0)).xyz + vec3(VERTEX.xy * sz, 0.0);
	POSITION = PROJECTION_MATRIX * vec4(v, 1.0);
}
void fragment() {
	float d = length(UV - 0.5) * 2.0;
	float ring = smoothstep(1.0, 0.85, d) * smoothstep(0.55, 0.85, d);
	float hl = smoothstep(0.25, 0.0, length(UV - vec2(0.35, 0.3)));
	ALBEDO = vec3(0.75, 0.95, 1.0) * (ring * 0.8 + hl * 0.9) * COLOR.a;
}
"""

# HUD（红绿灯、LIVE、倾斜箭头、追影距离、尾流、活体道具箱的箭头、超车 +10），在主 HUD 上面一层，不动 ui.gd
class Hud extends Control:
	var c2
	func _draw() -> void:
		if c2 != null:
			c2._hud_draw(self)

var ch                            # Chaos（不写类型：两个脚本互相引用）
var b: Chaos214B                  # B 段：地板是岩浆、大海啸、小黄鸭（chaos214b.gd）
var id := ""                      # 当前效果（"" = 没有）
var p: Dictionary = {}            # 表里的数值（效果结束后留着，淡出时还要用）
var ev: Dictionary = {}
var mine := false
var to: Array = []
var t0 := 0.0                     # 生效时刻（Net.now()，真实时间）
var seed_ := 1
var stat := {}                    # 测试看（每个效果生效时清零）
# ---- 测试
var test_leader := -1             # 测试：第一名的槽（-1 = 按 ROOM_STATE 的名次）
var test_cars := {}               # 测试：槽 -> 车型 id（大换车；空 = 按 ROOM_STATE / 本机车 / 傀儡）
# ---- 镜头 / 画面（自己管过渡；被顶掉 / clear_all 时 view_reset 立刻复原）
var _vid := ""
var _von := false
var _vk := 0.0
var _vt := 0.0
var _water := 0.0
var _wind := 0.0
var _zap := 0.0
var _roll := 0.0                  # 倾斜世界：镜头横滚（弧度，测试看）
# ---- 倾斜世界
var _tilt_s0 := 1.0
var _tilt_dir := Vector3.RIGHT
var _tilt_push := Vector3.ZERO    # 现在往哪边推（水平单位向量 × 符号；镜头、灰尘、HUD 箭头用）
var _dust_t := 0.0
# ---- 风车阵
var _sw_s := PackedFloat64Array()
var _sw_w := PackedFloat64Array()
var _sw_ph := PackedFloat64Array()
var _sw_on := PackedByteArray()
var _sw_cd := PackedFloat64Array()
var _sw_geo := {}                 # 编号 -> [中心（地面上）, 切线（水平单位）]
# ---- 一二三木头人
var _rl_caught := -1              # 已经抓过的那次红灯（第几个周期）
var _rl_phase := -1
var _rl_flash := 0.0
var _rl_ft := 0.0
var _rl_blue := false
# ---- 竹蜻蜓
var _cp_h := 0.0
# ---- 碰碰车 / 静电 / 超车抢速：每一对的冷却 / 计时 / 先后
var _pair_t := {}
var _zap_next := {}
var _ot_sign := {}
var _wob := PackedFloat32Array()
var _gain_pop := 0.0
var _spk_t := 0.0
# ---- 大换车
var _swap_map := {}               # 槽 -> 开谁的车（车型 id）
var _swap_cv := {}                # 槽 -> ChaosWorld 借来的车模
# ---- 转播 / 环绕
var _tv_pos := Vector3.INF
var _tv_s := 0.0
var _tv_side := -1.0
var _tv_heli := Vector3.INF
var _orb_a0 := 0.0
var _orb_r := -1.0                # 环绕镜头的半径（0.3 秒平滑；< 0 = 生效第一帧，直接取目标值）
var _sq: PhysicsShapeQueryParameters3D = null      # 镜头防穿的球形探测（共用一个查询对象，不每帧分配）
# ---- 尾流
var _slip_in := false
var _slip_hot := -1
# ---- 活体道具箱
var _icons: Array = []            # [{n, a, b, t0}]：摸到时道具图标从 a 飞到 b
var _conf_t := 0.0
# ---- 追影
var _gh_slot := -1
var _gh_since := 0.0
var _gh_next := 0.0
var _gh_t := PackedFloat64Array()
var _gh_p := PackedVector3Array()
var _gh_f := PackedVector3Array()
var _gh_u := PackedVector3Array()
var _gh_head := 0
var _gh_n := 0
var _gh_cv: Dictionary = {}
var _gh_model := ""
var _gh_cd := 0.0
var _gh_pos := Vector3.INF
var _gh_fwd := Vector3.RIGHT
var _gh_up := Vector3.UP
var _gh_hint := -1
var _gh_trail := 0.0
# ---- 车模预载
var _prewarmed := false
# ---- 槽号（每帧重填，不分配）
var _sl := PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0])
var _nsl := 0
# ---- 节点
var _rq := PhysicsRayQueryParameters3D.new()
var _layer: CanvasLayer
var _pix: ColorRect
var _pmat: ShaderMaterial
var _over: ColorRect
var _omat: ShaderMaterial
var _hud_layer: CanvasLayer
var _hud: Control
var _font: Font
var _ring_mm: MultiMesh
var _ring_mi: MultiMeshInstance3D
var _halo_mm: MultiMesh
var _halo_mi: MultiMeshInstance3D
var _bars: Array = []             # 风车：{root, piv}
var _light: Node3D                # 红绿灯全息
var _lamp_mats: Array = []
var _rotors: Array = []           # 每个槽一副竹蜻蜓
var _bands: Array = []            # 每个槽一条尾流风带
var _band_mats: Array = []
var _arcs: Array = []             # 电弧
var _box: MeshInstance3D          # 活体道具箱的罩子
var _icon_nodes: Array = []
var _bub_mm: MultiMesh
var _bub_mi: MultiMeshInstance3D
var _bub_pos := PackedVector3Array()
var _bub_vel := PackedVector3Array()
var _bub_age := PackedFloat32Array()
var _bub_life := PackedFloat32Array()
var _bub_size := PackedFloat32Array()
var _bub_head := 0
var _bub_t := 0.0

func _ready() -> void:
	_build()
	b = Chaos214B.new()
	b.name = "Chaos214B"
	b.c2 = self
	add_child(b)

# ------------------------------------------------------------------ 小工具
func _car() -> Car:
	return ch.car

func _me() -> int:
	return int(ch._slot())

func _pups() -> Dictionary:
	return ch._pups()

func _world() -> World:
	var m: Node = ch.main
	return m.get("world") if m != null else null

func _net() -> Net:
	var m: Node = ch.main
	var n: Variant = m.get("net") if m != null else null
	return n as Net if n is Net else null

# 竞速图的赛道（自由驾驶 / 没有赛道返回 null）
func _track() -> Track:
	var w := _world()
	if w == null or w.track == null or w.track.length <= 0.0:
		return null
	if bool(ch.main.free_map()):
		return null
	return w.track

func _now() -> float:
	return Net.now()

func _age() -> float:
	return Net.now() - t0

func _f(k: String, d := 0.0) -> float:
	return float(p.get(k, d))

func _st(k: String, add := 1) -> void:
	stat[k] = int(stat.get(k, 0)) + add

func _stf(k: String, v: float) -> void:
	stat[k] = maxf(float(stat.get(k, -1e9)), v)

func _top_ms() -> float:
	return float(_car().info.get("top", 360.0)) / 3.6

# 往下打射线找地面（打不到返回 pos.y），共用一个查询对象，不每帧分配
func _gy(pos: Vector3, above := 6.0, below := 30.0) -> float:
	_rq.from = pos + Vector3(0, above, 0)
	_rq.to = pos - Vector3(0, below, 0)
	_rq.collision_mask = 1
	var h := get_world_3d().direct_space_state.intersect_ray(_rq)
	return (h["position"] as Vector3).y if not h.is_empty() else pos.y

# 离脚下地面多高（60 米内打不到地面算 60）
func _height_above(pos: Vector3) -> float:
	_rq.from = pos + Vector3(0, 0.5, 0)
	_rq.to = pos - Vector3(0, 60.0, 0)
	_rq.collision_mask = 1
	var h := get_world_3d().direct_space_state.intersect_ray(_rq)
	return pos.y - (h["position"] as Vector3).y if not h.is_empty() else 60.0

# 某个槽的车现在的变换：自己（画面插值后的）/ 别人的傀儡；看不到时 origin 是 INF
func _xf(s: int) -> Transform3D:
	if s < 0:
		return Transform3D(Basis.IDENTITY, Vector3.INF)
	if s == _me():
		return _car().visual_xf()
	var pups := _pups()
	if pups.has(s):
		var pz: Puppet = pups[s]
		if pz.visible:
			return pz.global_transform
	return Transform3D(Basis.IDENTITY, Vector3.INF)

func _vel(s: int) -> Vector3:
	if s == _me():
		return _car().visual_vel()
	var pups := _pups()
	if pups.has(s):
		return (pups[s] as Puppet).vel
	return Vector3.ZERO

func _vis_of(s: int) -> Node3D:
	if s == _me():
		return _car().vis
	var pups := _pups()
	if pups.has(s):
		return (pups[s] as Puppet).vis
	return null

func _car_h(s: int) -> float:
	if s == _me():
		return float(_car().info.get("height", 1.15))
	var pups := _pups()
	if pups.has(s):
		var pz: Puppet = pups[s]
		if not pz.info.is_empty():
			return float(pz.info.get("height", 1.15))
	return 1.15

# 漆色（线性，GameData.PAINTS 里存的）；太黑的给一个亮色（橡胶圈要看得见）
func _paint_lin(s: int) -> Color:
	var idx := -1
	if s == _me():
		idx = _car().paint_i
	else:
		var pups := _pups()
		if pups.has(s):
			idx = (pups[s] as Puppet).paint
	if idx < 0 or idx >= GameData.PAINTS.size():
		return Color(0.15, 0.6, 1.0)
	var c: Color = GameData.PAINTS[idx][1]
	return c if c.get_luminance() > 0.02 else Color(0.15, 0.6, 1.0)

# 别人的车带联机幽灵位（第 1 字节 bit0：复位后 / 暂停 / 冲线后）
func _net_ghost(s: int) -> bool:
	var n := _net()
	if n == null or not n.tracks.has(s):
		return false
	var sn: Array = n.tracks[s]["snaps"]
	if sn.is_empty():
		return false
	var rec: Dictionary = (sn[-1] as Dictionary).get("rec", {})
	return (int(rec.get("flags", 0)) & Net.F_GHOST) != 0

# 别人的车能不能和自己互动：看得见、没冲线；contact 另要不是幽灵（幽灵道具 / 子弹头 bit5、联机幽灵位都不接触）
func _other_ok(s: int, pz: Puppet, contact: bool) -> bool:
	if not pz.visible:
		return false
	if contact and ((pz.fx & 32) != 0 or _net_ghost(s)):
		return false
	var r: Dictionary = ch._last_rec(s)
	return not bool(r.get("fin", false))

# 这一帧所有的车（自己 + 傀儡）的槽号，填进 _sl / _nsl（不分配）
func _gather() -> void:
	var me := _me()
	_nsl = 0
	_sl[0] = me
	_nsl = 1
	for s in _pups():
		var v := int(s)
		if v != me and _nsl < _sl.size():
			_sl[_nsl] = v
			_nsl += 1

func _fx() -> ItemFx:
	var it: Variant = ch.main.get("items") if ch.main != null else null
	return (it as Items).fx if it is Items else null

func _sfx(n: String, vol: float, pitch: float) -> void:
	var s: Variant = ch.main.get("sfx") if ch.main != null else null
	if s is Sfx:
		(s as Sfx).play(n, vol, pitch)

func _puff(pos: Vector3, vel: Vector3, size: float, life: float, a: float) -> void:
	var f: Variant = ch.main.get("fx") if ch.main != null else null
	if f is Fx:
		(f as Fx).puff(pos, vel, size, life, a)

# 某个槽现在开的车型：测试指定的 / ROOM_STATE 里的 / 本机车 / 傀儡
func _car_id_of(s: int) -> String:
	if test_cars.has(s):
		return String(test_cars[s])
	var n := _net()
	if n != null and n.active():
		for pl in n.room.get("players", []):
			if int(pl.get("slot", -1)) == s:
				return String(pl.get("car", ""))
	if s == _me():
		return String(_car().info.get("id", ""))
	var pups := _pups()
	if pups.has(s):
		return (pups[s] as Puppet).car_id
	return ""

static func car_def(cid: String) -> Dictionary:
	for c in GameData.cars:
		if String(c["id"]) == cid:
			return c
	return {}

# 当前第一名（追影记谁）：按最近的 ROOM_STATE 名次，没冲线的里名次最好的；不联机 / 没有名次 = 自己
func _leader() -> int:
	if test_leader >= 0:
		return test_leader
	var n := _net()
	if n == null or not n.active():
		return _me()
	var best := -1
	var br := 1 << 30
	for pl in n.room.get("players", []):
		var rk := int(pl.get("rank", 0))
		if rk > 0 and rk < br and int(pl.get("finish_ms", -1)) < 0:
			br = rk
			best = int(pl.get("slot", -1))
	return best if best >= 0 else _me()

# ------------------------------------------------------------------ 三端一样的摆法 / 随机数（规格14 §8.6）
# 风车阵：s_k = (seed mod spacing) + offset + k·spacing（< 样条长）；每根依次从 rng(seed) 取 3 个数：
# |ω| = w_min + r·(w_max − w_min)、转向 r < 0.5 俯视逆时针（+）否则顺时针（−）、φ = r·2π；
# 离门 0（这一阶段 = 起终点线 s = gate0）前后 gate0_m 米内的不摆（照样取数）。返回 [[s, ω, φ, 摆不摆], ...]
static func sweep_layout(sd: int, L: float, pp: Dictionary, gate0 := 0.0) -> Array:
	var sp := float(pp["spacing"])
	var base := fposmod(float(sd), sp) + float(pp["offset"])
	var r := ChaosWorld.Lcg.new(sd)
	var w0 := float(pp["w_min"])
	var w1 := float(pp["w_max"])
	var g := float(pp["gate0_m"])
	var out: Array = []
	var k := 0
	while base + float(k) * sp < L:
		var s := base + float(k) * sp
		var w := w0 + r.next() * (w1 - w0)
		if r.next() >= 0.5:
			w = -w
		var ph := r.next() * TAU
		var dg := absf(fposmod(s - gate0 + L * 0.5, L) - L * 0.5)
		out.append([s, w, ph, dg >= g])
		k += 1
	return out

# 本端真正摆的风车阵（规格14 §1.11 / §8.7 85）：sweep_layout 的每一根先按 no_place 顺延（落进不许摆的区间就挪到区间末端 + 5 m），
# 再看离门 0（本端样条位置 g0）前后 gate0_m 米内的不摆；顺延后和前一根摆了的相距不到 spacing / 2 的也不摆（长区间把几根挤到一处）。
# 取数顺序不变（每根照样取 3 个数），所以 ω / φ 和对照表一样
static func sweep_rows(sd: int, tr: Track, pp: Dictionary, g0: float) -> Array:
	var L := tr.length
	var rows := sweep_layout(sd, L, pp, g0)
	if tr.cp == null or tr.cp.no_place.is_empty():
		return rows
	var g := float(pp["gate0_m"])
	var sp := float(pp["spacing"])
	var last := -INF
	for row in rows:
		var rw: Array = row
		var s0 := float(rw[0])
		var s1 := fposmod(tr.cp.place_s(s0), L)
		if not is_equal_approx(s1, s0):
			rw[0] = s1
			var dg := absf(fposmod(s1 - g0 + L * 0.5, L) - L * 0.5)
			rw[3] = dg >= g and (not is_finite(last) or absf(fposmod(s1 - last + L * 0.5, L) - L * 0.5) >= sp * 0.5)
		if bool(rw[3]):
			last = float(rw[0])
	return rows

# 倾斜世界：rng(seed) 第 1 个数定起始方向（< 0.5 往右 +1，否则往左 −1），第 2 个数 × 2π = 自由驾驶时的固定方向 φ
static func tilt_init(sd: int) -> Array:
	var r := ChaosWorld.Lcg.new(sd)
	var a := r.next()
	var b := r.next()
	return [1.0 if a < 0.5 else -1.0, b * TAU]

# 大换车（规格14 §8.7 91）：to 按槽号从小到大排成 R，R[i] 开 R[(i+1) mod n] 的车（车型 = 生效时那人的车）；
# 和自己的一样就改用车表里排在那辆后面、第一辆和自己不一样的车。返回 槽 -> 车型 id
static func swap_map(slots: Array, cars: Dictionary) -> Dictionary:
	var r: Array = []
	for x in slots:
		r.append(int(x))
	r.sort()
	var out := {}
	var n := r.size()
	if n < 2:
		return out
	for i in n:
		var own := String(cars.get(int(r[i]), ""))
		var want := String(cars.get(int(r[(i + 1) % n]), ""))
		if want == own:
			want = next_car(want, own)
		out[int(r[i])] = want
	return out

static func next_car(after: String, own: String) -> String:
	var ids: Array = []
	for c in GameData.cars:
		ids.append(String(c["id"]))
	if ids.is_empty():
		return after
	var i := maxi(ids.find(after), 0)
	for k in range(1, ids.size() + 1):
		var cand := String(ids[(i + k) % ids.size()])
		if cand != own:
			return cand
	return after

# ------------------------------------------------------------------ 接口（Chaos 调）
func begin(eid: String, e: Dictionary) -> void:
	if id != "":
		_hide_effect()
	id = eid
	ev = e
	p = ch.cur_p
	mine = bool(ch.mine)
	to.clear()
	for x in ch.to:
		to.append(int(x))
	t0 = _now()
	seed_ = int(e.get("seed", 1))
	stat.clear()
	_pair_t.clear()
	_zap_next.clear()
	_ot_sign.clear()
	var car := _car()
	match id:
		"tilt":
			var ti := tilt_init(seed_)
			_tilt_s0 = float(ti[0])
			var ph := float(ti[1])
			_tilt_dir = Vector3(cos(ph), 0.0, sin(ph))
			_tilt_push = Vector3.ZERO
			if mine:
				_view_begin(id)
		"underwater":
			if mine:
				car.gravity_scale = car.room_gravity * _f("gravity", 0.5)   # 只改这辆车自己的重力倍率
				car.cx_sink = _f("max_sink", 5.0)
				car.cx_top = _f("top", 0.75)
				car.cx_acc = _f("acc", 0.8)
				_view_begin(id)
		"sweepers":
			_sweep_begin()
		"red_light":
			_rl_caught = -1
			_rl_phase = -1
			_rl_flash = 0.0
		"copter":
			if mine:
				car.cx_no_drift = true            # 手刹改成升力，不起漂移
				car.drift_on = false
				car.sim_free = false
				_cp_h = 0.0
		"car_swap":
			_swap_begin()
		"tv_cam", "orbit_cam", "dolly_zoom", "pixel":
			if mine:
				_view_begin(id)
		"slipstream":
			_slip_in = false
			_slip_hot = -1
		"leader_ghost":
			_ghost_reset(-1)
			_gh_cd = 0.0
		"lava_floor", "tsunami", "ducks":
			b.begin(id, e)                       # B 段（chaos214b.gd）
			if id == "lava_floor" and mine:
				_view_begin(id)                  # 岩浆的画面按 fade_s 渐变（全局着色器参数 lava + 暖色的雾）

# 当前效果结束（到时 / 被新效果顶掉）。immediate：画面马上复原；否则镜头 / 画面按 0.4 秒淡出
func end(immediate: bool) -> void:
	if id == "":
		return
	_hide_effect()
	id = ""
	ev = {}
	if _vid != "":
		if immediate:
			view_reset()
		else:
			_von = false

# 全部停掉（clear_all）
func clear() -> void:
	end(true)
	# 先结束海啸水花，再根据水花强度刷新全屏叠层。
	b.clear()
	view_reset()
	for e in _icons:
		var nd: Node3D = (e as Dictionary)["n"]
		nd.visible = false
		nd.set_meta("busy", false)
	_icons.clear()
	stat.clear()

# 镜头 / 画面全部复位（新效果生效、clear_all、淡出结束）
func view_reset() -> void:
	var was := _vid
	_vid = ""
	_von = false
	_vk = 0.0
	_water = 0.0
	_roll = 0.0
	_tv_pos = Vector3.INF
	_tv_heli = Vector3.INF
	if _pix != null:
		_pix.visible = false
		_pmat.set_shader_parameter(&"k", 0.0)
	_over_apply()
	if was == "underwater":
		var w := _world()
		if w != null:
			w.chaos_view(0.0, 0.0, 1.0, 0.0)
	elif was == "lava_floor":
		b.lava_view(0.0)

# 每个物理帧（Chaos.tick）：只判自己的车
func tick(dt: float) -> void:
	var car := _car()
	if car == null:
		return
	_prewarm_tick()
	if id == "":
		return
	var now := _now()
	var lock: bool = car.locked
	var auto := car.it_auto != 0              # 滑索、子弹头期间倾斜世界 / 尾流 / 碰碰车 / 海啸 / 静电都不作用到本车（规格14 §8.1）
	match id:
		"tilt":
			if mine:
				_tilt_tick(lock or auto)
		"lava_floor":
			if mine and not lock:
				b.lava_tick(dt)
		"tsunami":
			if mine and not lock:
				b.ts_tick(dt)
		"sweepers":
			if mine and not lock:
				_sweep_tick(now)
		"red_light":
			if mine and not lock:
				_red_tick(now)
		"copter":
			if mine:
				_copter_tick(lock)
		"bumper_cars":
			if mine and not lock and not auto:
				_bump_tick(now)
		"slipstream":
			if mine:
				_slip_tick(lock or auto)
		"static_shock":
			if mine and not lock and not auto:
				_static_tick(now)
		"leader_ghost":
			_ghost_record(now)
			if mine and not lock:
				_ghost_tick(now)
		"overtake":
			if mine and not lock:
				_ot_tick(now)

# 每帧（Chaos._process，排在 Cam / Car 之后）：画
func frame(dt: float) -> void:
	var now := _now()
	_view_frame(dt)
	b.frame(dt)
	_icons_frame(now)
	var wt := 1.0 if (id == "slipstream" and _slip_in) else 0.0
	_wind = move_toward(_wind, wt, dt * 3.0)
	_zap = maxf(0.0, _zap - dt * 3.5)
	_gain_pop = maxf(0.0, _gain_pop - dt)
	_over_apply()
	_hud_tick()
	if id == "" or _car() == null:
		return
	match id:
		"tilt":
			_tilt_frame(dt)
		"underwater":
			_bub_frame(dt)
		"sweepers":
			_sweep_frame()
		"red_light":
			_red_frame(dt)
		"copter":
			_copter_frame(dt)
		"backwards":
			_back_frame()
		"bumper_cars":
			_rings_frame(dt, false)
		"car_swap":
			_swap_frame(dt)
		"slipstream":
			_slip_frame()
		"static_shock":
			_static_frame(dt)
		"box_leader":
			_box_frame(dt)
		"leader_ghost":
			_ghost_frame(dt)
		"overtake":
			_rings_frame(dt, true)

# 内部效果 box_tag（房主发的活体道具箱后续，规格14 §8.7 98）：{to: [第一名], from: 摸到的人}。
# 所有人：第一名那里一团彩带、一个道具图标飞向 from；第一名是自己：水平速度 × tag_mul，提示“被 某某 摸走一个道具”。护盾不管
func internal(e: Dictionary) -> void:
	var tov: Array = []
	for x in e.get("to", []):
		if x is float or x is int:
			tov.append(int(x))
	var lead := int(tov[0]) if not tov.is_empty() else -1
	var from := int(e.get("from", -1))
	_st("tag")
	var xl := _xf(lead)
	var fxi := _fx()
	if xl.origin.is_finite() and fxi != null:
		for i in 26:
			fxi.spark(xl.origin + Vector3(0, 1.6, 0), Vector3(randf_range(-6, 6), randf_range(2, 8), randf_range(-6, 6)), Color.from_hsv(randf(), 0.8, 1.0), 0.3, 0.9)
		_icon_fly(lead, from)
	_sfx("SFX_UI_ComboUp", -4.0, 1.3)
	var bp: Dictionary = ChaosTable.find("box_leader").get("p", {})
	if lead == _me() and lead >= 0:
		_car().chaos_hmul(float(bp.get("tag_mul", 0.92)))
		ch._note("被 %s 摸走一个道具" % String(ch._who(from)))
	elif from == _me() and from >= 0:
		ch._note("摸到了 %s，拿到一个道具" % String(ch._who(lead)))

# HUD 上方那条红色提示（Chaos.hud_state 的 hint）
func hint_text() -> String:
	if id == "red_light" and mine and _rl_ph(_age()) == 2:
		return "红灯！松开油门"
	if id == "box_leader" and mine and not to.is_empty() and int(to[0]) == _me():
		return "你是活体道具箱！别被追上"
	return b.hint()

# 预热（Chaos._warm_on）：池子里每种材质在镜头前很小地画几帧，第一次出效果时不编着色器
func warm(on: bool, at: Vector3) -> void:
	var tiny := Basis.from_scale(Vector3.ONE * 0.02)
	var nodes: Array = [_light, _box, (_bars[0] as Dictionary)["root"], _rotors[0], _bands[0], _arcs[0], _icon_nodes[0]]
	for n in nodes:
		var nd: Node3D = n
		nd.visible = on
		if on:
			nd.global_transform = Transform3D(tiny, at)
	for mm in [_ring_mm, _halo_mm, _bub_mm]:
		var m3: MultiMesh = mm
		if on:
			m3.set_instance_transform(0, Transform3D(tiny, at))
			m3.set_instance_color(0, Color(0.0, 0.0, 0.0, 0.0))
			m3.visible_instance_count = 1
		else:
			m3.visible_instance_count = 0
	_pmat.set_shader_parameter(&"k", 0.0)
	_pix.visible = on
	b.warm(on, at)
	if on:
		_omat.set_shader_parameter(&"water", 0.0)
		_omat.set_shader_parameter(&"wind", 0.0)
		_omat.set_shader_parameter(&"zap", 0.0)
		_over.visible = true
	else:
		_over_apply()

# 测试：都还原了没有（strict = clear_all 之后；不 strict = 到时后，镜头 / 画面还可以在淡出）
func idle(strict := true) -> String:
	var bad: Array = []
	if id != "":
		bad.append("v2.14 效果还在 " + id)
	if _vid != "" and (strict or _von):
		bad.append("画面效果 %s 没复位" % _vid)
	if strict and (_pix.visible or _over.visible):
		bad.append("v2.14 全屏着色器还开着")
	if _light.visible or _box.visible:
		bad.append("红绿灯 / 道具箱罩子还开着")
	for e in _bars:
		if ((e as Dictionary)["root"] as Node3D).visible:
			bad.append("风车没收")
			break
	for arr in [_rotors, _bands, _arcs]:
		for n in arr:
			if (n as Node3D).visible:
				bad.append("竹蜻蜓 / 风带 / 电弧没收")
				break
	if _ring_mm.visible_instance_count > 0 or _halo_mm.visible_instance_count > 0 or _bub_mm.visible_instance_count > 0:
		bad.append("橡胶圈 / 光晕 / 气泡没收")
	if not _swap_cv.is_empty() or not _gh_cv.is_empty():
		bad.append("借的车模没还")
	var car := _car()
	if car != null and car.vis != null:
		if not car.vis.visible:
			bad.append("车的外观还藏着")
		if car.vis.global_transform.basis.x.normalized().dot(car.visual_xf().basis.x.normalized()) < 0.5:
			bad.append("车的外观还掉着头")
	var pups := _pups()
	for s in pups:
		var pz: Puppet = pups[s]
		if not pz.vis.visible or absf(pz.vis.rotation.y) > 0.01:
			bad.append("傀儡的 v2.14 外观没还原")
			break
	if _hud.visible:
		bad.append("v2.14 HUD 还开着")
	var be := b.idle()
	if be != "":
		bad.append(be)
	return ", ".join(bad)

# 这一个效果的节点全部收起、借来的车模还回去、车 / 傀儡的外观还原（倍率由 Chaos 的 car.chaos_clear 还原）
func _hide_effect() -> void:
	_light.visible = false
	_box.visible = false
	for e in _bars:
		((e as Dictionary)["root"] as Node3D).visible = false
	for n in _rotors:
		(n as Node3D).visible = false
	for n in _bands:
		(n as Node3D).visible = false
	for n in _arcs:
		(n as Node3D).visible = false
	_ring_mm.visible_instance_count = 0
	_halo_mm.visible_instance_count = 0
	_bub_clear()
	_swap_release()
	_ghost_release()
	_restore_vis()
	_sw_s.clear()
	_sw_w.clear()
	_sw_ph.clear()
	_sw_on.clear()
	_sw_cd.clear()
	_sw_geo.clear()
	_slip_in = false
	_slip_hot = -1
	_gain_pop = 0.0
	_rl_flash = 0.0
	_wind = 0.0
	_zap = 0.0
	_over_apply()
	if _hud != null:
		_hud.visible = false
	if b != null:
		b.end()

func _restore_vis() -> void:
	var car := _car()
	if car != null and car.vis != null:
		car.vis.visible = true
	var pups := _pups()
	for s in pups:
		var pz: Puppet = pups[s]
		pz.vis.visible = true
		pz.vis.rotation.y = 0.0

# 联机随机效果房间开跑时每种车预载一辆（大换车 / 追影第一次出时不卡；ChaosWorld 的车模池，之后复用）
func _prewarm_tick() -> void:
	if _prewarmed:
		return
	var n := _net()
	if n == null or not n.chaos_on():
		return
	var ph := n.phase()
	if ph != "countdown" and ph != "race" and ph != "free":
		return
	_prewarmed = true
	for c in GameData.cars:
		ch._cw._cv_prewarm(String(c["id"]), 1)

# ------------------------------------------------------------------ 镜头 / 画面（只作用到自己的画面）
func _view_begin(vid: String) -> void:
	_vid = vid
	_von = true
	_vk = 0.0
	_vt = 0.0
	match vid:
		"pixel":
			_pmat.set_shader_parameter(&"rows", _f("rows", 90.0))
			_pmat.set_shader_parameter(&"levels", _f("levels", 5.0))
			_pmat.set_shader_parameter(&"dither", _f("dither", 0.5))
			_pmat.set_shader_parameter(&"k", 0.0)
			_pix.visible = true
		"orbit_cam":
			_orb_a0 = _car().heading() + PI     # 从车后开始
			_orb_r = -1.0
		"tv_cam":
			_tv_pos = Vector3.INF
			_tv_heli = Vector3.INF
			_tv_side = -1.0                     # 第一个机位在右边，之后左右轮流

func _view_frame(dt: float) -> void:
	if _vid == "":
		return
	var rp := RAMP
	if _vid == "orbit_cam":
		rp = _f("ramp_s", RAMP)
	elif _vid == "lava_floor":
		rp = float(ChaosTable.find("lava_floor").get("p", {}).get("fade_s", 1.5))   # 岩浆按 fade_s 渐变（效果结束后 p 换了也按它褪）
	_vk = move_toward(_vk, 1.0 if _von else 0.0, dt / maxf(rp, 0.05))
	_vt += dt
	var k := _vk * _vk * (3.0 - 2.0 * _vk)
	match _vid:
		"tilt":
			_tilt_cam(k)
		"underwater":
			if absf(k - _water) > 0.0005 or (k > 0.0 and _water <= 0.0):
				var w := _world()
				if w != null:
					w.chaos_view(_f("fog_m", 120.0), k, lerpf(1.0, 0.8, k), 0.0, WATER_FOG)
			_water = k
		"pixel":
			_pmat.set_shader_parameter(&"k", k)
		"tv_cam":
			_tv_frame(k, dt)
		"orbit_cam":
			_orbit_frame(k, dt)
		"dolly_zoom":
			_dolly_frame(k)
		"lava_floor":
			b.lava_view(k)
	if _vk <= 0.0 and not _von:
		view_reset()

# 改镜头的 fov（水平视野 h_deg，按过渡 k 插值）：先记下 Cam 这一帧自己算的，下一帧 Cam 算之前 Chaos._pre_cam 还原
func _fov_set(h_deg: float, k: float) -> void:
	var cam: Camera3D = ch.cam
	if cam == null:
		return
	if not bool(ch._fov_mod):
		ch._fov_in = cam.fov
		ch._fov_mod = true
	cam.fov = lerpf(cam.fov, float(ch._hv(h_deg)), k)

func _over_apply() -> void:
	if _over == null:
		return
	var wv := maxf(_water, b.splash() if b != null else 0.0)    # 海啸卷入时屏幕被水糊一下（和水下世界共用）
	var on := wv > 0.001 or _wind > 0.001 or _zap > 0.001
	if _over.visible != on:
		_over.visible = on
	if on:
		_omat.set_shader_parameter(&"water", wv)
		_omat.set_shader_parameter(&"wind", _wind)
		_omat.set_shader_parameter(&"zap", _zap)

# 倾斜世界的镜头（规格14 §8.7 81）：往“低”的那边歪 cam_deg 度（地平线在下坡那一侧低下去），跟着推力平滑换边
func _tilt_cam(k: float) -> void:
	var cam: Camera3D = ch.cam
	if cam == null:
		return
	var xf := cam.global_transform
	var cr := xf.basis.x
	cr.y = 0.0
	var side := cr.normalized().dot(_tilt_push) if cr.length() > 0.01 else 0.0
	_roll = deg_to_rad(_f("cam_deg", 16.0)) * side * k
	xf.basis = xf.basis * Basis(Vector3.BACK, _roll)
	cam.global_transform = xf
	_stf("roll_max", absf(_roll))

# 转播镜头（规格14 §8.7 92）：样条前方 ahead 米、路边 ±(路面半宽 + side) 米（左右轮流）、离地 height 米的固定机位盯着车拍；
# 车开过机位 pass_m 米或离机位超过 far_m 米就直接切到下一个；越野（离中线 > off_m）/ 自由驾驶用直升机机位（车后 heli_back、上方 heli_h）
func _tv_frame(k: float, dt: float) -> void:
	var cam: Camera3D = ch.cam
	var car := _car()
	if cam == null or car == null:
		return
	var cx := car.visual_xf().origin
	var focus := cx + Vector3(0, 0.8, 0)
	var tr := _track()
	var heli := tr == null
	var my_s := 0.0
	if tr != null:
		tr.query(cx, car.hint)
		my_s = tr.q_s
		heli = tr.q_dist > _f("off_m", 40.0)
	var pos := Vector3.ZERO
	if heli:
		var v := car.visual_vel()
		var f := Vector3(v.x, 0.0, v.z)
		if f.length() < 3.0:
			f = car.global_transform.basis.x
			f.y = 0.0
		f = f.normalized() if f.length() > 0.01 else Vector3.RIGHT
		var want := cx - f * _f("heli_back", 30.0) + Vector3(0, _f("heli_h", 30.0), 0)
		_tv_heli = want if not _tv_heli.is_finite() else _tv_heli.lerp(want, 1.0 - exp(-2.5 * dt))
		pos = _tv_heli
		_tv_pos = Vector3.INF
	else:
		_tv_heli = Vector3.INF
		var d := _tv_pos.distance_to(cx) if _tv_pos.is_finite() else INF
		var passed := _tv_pos.is_finite() and ChaosWorld._ds(my_s, _tv_s, tr.length) > _f("pass_m", 15.0)
		if not _tv_pos.is_finite() or passed or d > _f("far_m", 140.0):
			_tv_cut(tr, my_s)
		pos = _tv_pos
	var dist := maxf(pos.distance_to(focus), 0.5)
	var hf := clampf(rad_to_deg(2.0 * atan(_f("frame_m", 9.0) / dist)), _f("fov_min", 12.0), _f("fov_max", 70.0))
	var tgt := Transform3D(Basis.looking_at(focus - pos, Vector3.UP), pos)
	cam.global_transform = cam.global_transform.interpolate_with(tgt, k)
	_fov_set(hf, k)
	stat["tv_fov"] = hf

func _tv_cut(tr: Track, my_s: float) -> void:
	_tv_side = -_tv_side
	_tv_s = fposmod(my_s + _f("ahead", 70.0), tr.length)
	var pt := tr.point(_tv_s, (ROAD_HW + _f("side", 6.0)) * _tv_side)
	var mid := tr.point(_tv_s, 0.0)
	var y := _gy(pt, 30.0, 80.0) + _f("height", 4.0)
	# 隧道 / 雪棚（检查点数据的干区）：从上面往下打射线会落到山顶上，机位高度按路面算
	if tr.cp != null and tr.cp.in_dry(mid + Vector3(0, 1.0, 0)):
		y = mid.y + _f("height", 4.0)
	var want := Vector3(pt.x, y, pt.z)
	# 防穿（规格14 §8 第 9 条）：从机位对应的样条中线点（同高）向机位做球形探测，碰到就放在碰撞点前 0.5 m
	_tv_pos = _cam_cast(Vector3(mid.x, y, mid.z), want, 0.0)
	if _tv_pos != want:
		_st("tv_hit")
	_st("tv_cut")

# 环绕镜头（规格14 §8.7 93）：半径 dist、高 height、rev_s 秒一圈绕车转，一直看着车；从车后开始。
# 防穿（规格14 §8 第 9 条，UE 6d43ef9）：半径按角度收，机位离样条中线的横向距离 ≤ 路面半宽 8.95 m（最小 4 m；车已在路外时就按 4 m），
# 半径收小立即生效、放大按 0.3 秒平滑（生效第一帧直接取目标值；收小也平滑的话机位会越界 0.5–1.5 m）；
# 再从车顶上方 1.2 m 向机位做 0.3 m 球形探测（只查地图 / 障碍），碰到就把机位放在碰撞点前 0.5 m（离车最近 2.5 m）。
# 树冠没有碰撞，靠半径留在路面上空躲开
func _orbit_frame(k: float, dt: float) -> void:
	var cam: Camera3D = ch.cam
	var car := _car()
	if cam == null or car == null:
		return
	var o := car.visual_xf().origin
	var c := o + Vector3(0, 0.8, 0)
	var a := _orb_a0 + TAU * _vt / maxf(_f("rev_s", 5.0), 0.5)
	var dir := Vector3(cos(a), 0.0, sin(a))
	var r_want := _f("dist", 9.0)
	var tr := _track()
	if tr != null:
		tr.query(o, car.hint)
		var lat := tr.q_lat
		if absf(lat) > ROAD_HW:
			r_want = ORB_MIN_R
		else:
			var dl := dir.dot(Vector3(-tr.q_dir.y, 0.0, tr.q_dir.x))     # 半径每米带来的横向变化（q_lat 为正的一边为正）
			var lim := ROAD_HW
			if dl > 0.001:
				r_want = minf(r_want, (lim - lat) / dl)
			elif dl < -0.001:
				r_want = minf(r_want, (-lim - lat) / dl)
			r_want = maxf(r_want, ORB_MIN_R)
			if r_want > ORB_MIN_R:
				# 测试看：目标机位（平滑前、没碰到 4 m 下限时）离中线最远多少
				stat["orbit_lat_w"] = maxf(float(stat.get("orbit_lat_w", 0.0)), absf(lat + dl * r_want))
	if _orb_r < 0.0 or r_want < _orb_r:
		_orb_r = r_want
	else:
		_orb_r = lerpf(_orb_r, r_want, 1.0 - exp(-dt / ORB_SMOOTH_S))
	var pos := c + dir * _orb_r + Vector3(0, _f("height", 3.0) - 0.8, 0)
	var top := o + Vector3(0, float(_car_h(_me())) + 1.2, 0)
	var hit := _cam_cast(top, pos, ORB_NEAR_M)
	stat["orbit_hit"] = int(stat.get("orbit_hit", 0)) + (1 if hit != pos else 0)
	pos = hit
	var tgt := Transform3D(Basis.looking_at(c - pos, Vector3.UP), pos)
	cam.global_transform = cam.global_transform.interpolate_with(tgt, k)
	stat["orbit_a"] = a
	stat["orbit_r"] = _orb_r

# 镜头防穿（规格14 §8 第 9 条）：从 a 向 b 做半径 0.3 m 的球形探测，只查地图 / 障碍（碰撞层 1，车不在这一层）。
# 碰到就返回碰撞点前 0.5 m 的位置（但离 a 至少 near 米，不超过 b），没碰到原样返回 b
func _cam_cast(a: Vector3, b: Vector3, near: float) -> Vector3:
	var d := b - a
	var l := d.length()
	if l < 0.01 or not is_inside_tree():
		return b
	if _sq == null:
		_sq = PhysicsShapeQueryParameters3D.new()
		var sh := SphereShape3D.new()
		sh.radius = CAM_PROBE_R
		_sq.shape = sh
		_sq.collision_mask = 1
	_sq.transform = Transform3D(Basis.IDENTITY, a)
	_sq.motion = d
	var r := get_world_3d().direct_space_state.cast_motion(_sq)
	if r.size() < 1 or float(r[0]) >= 1.0:
		return b
	var t := clampf(float(r[0]) * l - CAM_BACK_M, minf(near, l), l)
	return a + d / l * t

# 眩晕变焦（规格14 §8.7 95）：水平视野在 fov_min–fov_max 之间 period 秒一个来回（对 tan(视野/2) 取对数后做正弦），
# 追车镜头距离 = 原距离 × tan(原视野/2) / tan(当前视野/2)，最多 max_dist 米：车在画面里一样大，背景忽远忽近
func _dolly_frame(k: float) -> void:
	var cam: Camera3D = ch.cam
	var car := _car()
	if cam == null or car == null:
		return
	var asp := Chaos.view_aspect(cam)
	var base_h := cam.fov if cam.keep_aspect == Camera3D.KEEP_WIDTH else Chaos.h_fov(cam.fov, asp)
	var u := 0.5 - 0.5 * cos(TAU * _vt / maxf(_f("period", 3.0), 0.2))
	var l0 := log(tan(deg_to_rad(_f("fov_min", 18.0)) * 0.5))
	var l1 := log(tan(deg_to_rad(_f("fov_max", 115.0)) * 0.5))
	var hf := rad_to_deg(2.0 * atan(exp(lerpf(l0, l1, u))))
	var focus := car.visual_xf().origin + Vector3(0, 0.9, 0)
	var away := cam.global_position - focus
	var d0 := away.length()
	if d0 < 0.1:
		return
	var d := minf(d0 * tan(deg_to_rad(base_h) * 0.5) / tan(deg_to_rad(hf) * 0.5), _f("max_dist", 45.0))
	var pos := focus + away / d0 * d
	var tgt := Transform3D(Basis.looking_at(focus - pos, Vector3.UP), pos)
	cam.global_transform = cam.global_transform.interpolate_with(tgt, k)
	_fov_set(hf, k)
	stat["dz_fov"] = hf
	stat["dz_d"] = d
	stat["dz_c"] = d * tan(deg_to_rad(hf) * 0.5)

# ------------------------------------------------------------------ 81 倾斜世界（规格14 §8.7 81）
# 推力方向 = 横向单位向量 × 符号：竞速按自己所在的样条右方，自由驾驶按世界里的固定方向（φ 来自 rng(seed)）；
# 符号从起始方向起每 flip_s 秒换边，换边在 ramp_s 秒内余弦过渡（生效那一刻也从 0 过渡上来），时间从本地生效时刻算
func _tilt_sign(age: float) -> float:
	var fl := maxf(_f("flip_s", 5.0), 0.1)
	var rp := maxf(_f("ramp_s", 0.6), 0.01)
	var kk := floorf(age / fl)
	var cur := _tilt_s0 * (1.0 if int(kk) % 2 == 0 else -1.0)
	var u := (age - kk * fl) / rp
	if u >= 1.0:
		return cur
	var prev := -cur if kk >= 1.0 else 0.0
	return lerpf(prev, cur, 0.5 - 0.5 * cos(PI * clampf(u, 0.0, 1.0)))

func _tilt_lat() -> Vector3:
	var tr := _track()
	if tr != null:
		var car := _car()
		tr.query(car.global_position, car.hint)
		return Vector3(-tr.q_dir.y, 0.0, tr.q_dir.x).normalized()
	return _tilt_dir

func _tilt_tick(lock: bool) -> void:
	var car := _car()
	_tilt_push = _tilt_lat() * _tilt_sign(_age())
	if lock or car.cx_frozen or car.cx_hold >= 2 or car.ice_t > 0.0:
		car.cx_acc_v = Vector3.ZERO
		return
	car.cx_acc_v = _tilt_push * _f("g_side", 3.4)

# 灰尘、落叶一直往低的一边飘
func _tilt_frame(dt: float) -> void:
	if not mine or _tilt_push.length() < 0.01:
		return
	_dust_t += dt
	if _dust_t < 0.07:
		return
	_dust_t = 0.0
	var fxi := _fx()
	var cam: Camera3D = ch.cam
	if fxi == null or cam == null:
		return
	var cp := cam.global_transform * Vector3(randf_range(-8.0, 8.0), randf_range(-1.5, 2.5), randf_range(-14.0, -4.0))
	var col := Color(0.75, 0.62, 0.35) if randf() < 0.6 else Color(0.45, 0.7, 0.25)
	fxi.spark(cp, _tilt_push * randf_range(5.0, 9.0) + Vector3(0, randf_range(0.5, 2.0), 0), col, randf_range(0.12, 0.25), randf_range(0.8, 1.4))

# ------------------------------------------------------------------ 83 水下世界：气泡（所有人的排气管和轮子）
func _bub_emit(pos: Vector3) -> void:
	var k := _bub_head
	_bub_head = (_bub_head + 1) % BUB_N
	_bub_pos[k] = pos + Vector3(randf_range(-0.3, 0.3), randf_range(0.0, 0.3), randf_range(-0.3, 0.3))
	_bub_vel[k] = Vector3(randf_range(-0.4, 0.4), randf_range(1.6, 3.0), randf_range(-0.4, 0.4))
	_bub_age[k] = 0.0
	_bub_life[k] = randf_range(1.0, 1.8)
	_bub_size[k] = randf_range(0.14, 0.34)

func _bub_frame(dt: float) -> void:
	_bub_t += dt
	if _bub_t > 0.06:
		_bub_t = 0.0
		for i in SLOTS:
			if not to.has(i):
				continue
			var xf := _xf(i)
			if not xf.origin.is_finite():
				continue
			_bub_emit(xf * Vector3(-2.2, 0.45, randf_range(-0.3, 0.3)))
			_bub_emit(xf * Vector3(randf_range(-1.4, 1.4), 0.2, 0.85 if randf() < 0.5 else -0.85))
	var n := 0
	for k in BUB_N:
		var ag := _bub_age[k] + dt
		if ag >= _bub_life[k]:
			_bub_age[k] = 99.0
			continue
		_bub_age[k] = ag
		var v := _bub_vel[k]
		v.x += sin(ag * 7.0 + float(k)) * 0.6 * dt
		_bub_vel[k] = v
		var bp := _bub_pos[k] + v * dt
		_bub_pos[k] = bp
		_bub_mm.set_instance_transform(n, Transform3D(Basis.IDENTITY, bp))
		_bub_mm.set_instance_color(n, Color(1.0, 1.0, 1.0, 1.0 - ag / _bub_life[k]))
		_bub_mm.set_instance_custom_data(n, Color(_bub_size[k], 0.0, 0.0, 0.0))
		n += 1
	_bub_mm.visible_instance_count = n

func _bub_clear() -> void:
	for k in BUB_N:
		_bub_age[k] = 99.0
	_bub_mm.visible_instance_count = 0

# ------------------------------------------------------------------ 85 风车阵（规格14 §8.7 85；按本端样条、门 0 的样条位置、no_place 摆，见 sweep_rows）
func _sweep_begin() -> void:
	_sw_s.clear()
	_sw_w.clear()
	_sw_ph.clear()
	_sw_on.clear()
	_sw_cd.clear()
	_sw_geo.clear()
	var tr := _track()
	if tr == null:
		return
	var g0 := tr.cp.gs[0] if (tr.cp != null and tr.cp.k > 0) else 0.0
	for row in sweep_rows(seed_, tr, p, g0):
		var rw: Array = row
		_sw_s.append(float(rw[0]))
		_sw_w.append(float(rw[1]))
		_sw_ph.append(float(rw[2]))
		_sw_on.append(1 if bool(rw[3]) else 0)
		_sw_cd.append(-1e9)
	stat["bars"] = _sw_s.size()

# 第 i 根的柱心（地面上）和那里的赛道切线（水平单位），第一次用时打射线算
func _sweep_g(i: int, tr: Track) -> Array:
	if not _sw_geo.has(i):
		var s := _sw_s[i]
		var c := tr.point(s, 0.0)
		c.y = _gy(c, 6.0, 30.0)
		_sw_geo[i] = [c, ChaosWorld._tan(tr, s)]
	return _sw_geo[i]

# 横杆方向：θ = φ + ω·t（t = 本地生效后秒数），相对柱子处的赛道切线、俯视逆时针为正（θ = 0 时杆和路平行）
func _bar_dir(i: int, tan3: Vector3, age: float) -> Vector3:
	return tan3.rotated(Vector3.UP, _sw_ph[i] + _sw_w[i] * age)

func _sweep_tick(now: float) -> void:
	var tr := _track()
	if tr == null or _sw_s.is_empty():
		return
	var car := _car()
	var cp := car.global_position
	tr.query(cp, car.hint)
	var my_s := tr.q_s
	var arm := ROAD_HW + _f("arm_extra", 1.5)
	var age := _age()
	for i in _sw_s.size():
		if _sw_on[i] == 0:
			continue
		if absf(ChaosWorld._ds(_sw_s[i], my_s, tr.length)) > arm + 8.0:
			continue
		var g := _sweep_g(i, tr)
		var c: Vector3 = g[0]
		var h := cp.y - c.y
		var rel := Vector3(cp.x - c.x, 0.0, cp.z - c.z)
		# 立柱只是画面、不碰撞（三端一致：车能从立柱处穿过去），只有横杆扫人
		# 横杆：车中心到横杆线段的水平距离 < hit_w、车中心离地 < car_hi
		if h >= _f("car_hi", 2.2) or h < -2.0:
			continue
		var b := _bar_dir(i, g[1], age)
		var along := rel.dot(b)
		if absf(along) > arm:
			continue
		if (rel - b * along).length() >= _f("hit_w", 1.6) or now - _sw_cd[i] < _f("cooldown", 1.5):
			continue
		if car.star_t > 0.0 or car.ghost_t > 0.0 or car.cx_immune or car.iframe_t > 0.0:
			# 免疫的穿过去（规格14 §8.1 的免疫表：子弹头 = bit5 / 幽灵道具、无敌星、地狱火、侧闪的无敌）：不被杆子打、不推、不算冷却
			_st("bar_immune")
			continue
		_sw_cd[i] = now
		_bar_hit(b, along, _sw_w[i])

# 被横杆扫到：中招，另加水平速度 = 横杆在接触点的线速度（ω × 到柱心的距离，垂直于杆、顺着转）+ 同方向 push；
# 护盾挡一次、免疫的穿过去、安全气囊不中招只被推开
func _bar_hit(b: Vector3, along: float, w: float) -> void:
	var car := _car()
	var bp := b.rotated(Vector3.UP, PI * 0.5)
	var vb := bp * (w * along)
	var dir := vb.normalized() if vb.length() > 0.1 else bp * (1.0 if w * along >= 0.0 else -1.0)
	var side := vb + dir * _f("push", 6.0)
	var fxi := _fx()
	if fxi != null:
		fxi.sparks_burst(car.global_position + Vector3(0, 0.8, 0), 18, Color(1.0, 0.3, 0.2))
	_sfx("SFX_Impact_Heavy", -4.0, 1.2)
	if car.bag_t > 0.0:
		car.chaos_kick(side)
		_st("bar_bag")
		return
	var gd := car.hit_guard(false)
	if gd != Car.GUARD_HIT:
		_st("bar_guard")
		if gd == Car.GUARD_SHIELD and fxi != null:
			fxi.flash(car.global_position + Vector3(0, 0.8, 0), Items.COLORS["shield"], 3.2, 0.45)
		return
	car.strike(_f("speed_mul", 0.6), _f("vy", 5.0), _f("yaw", 2.0), _f("no_throttle", 0.6), side)
	_st("bar")

func _sweep_frame() -> void:
	var tr := _track()
	var used := 0
	if tr != null and not _sw_s.is_empty():
		var car := _car()
		tr.query(car.global_position, car.hint)
		var my_s := tr.q_s
		var age := _age()
		for i in _sw_s.size():
			if _sw_on[i] == 0 or used >= _bars.size():
				continue
			if absf(ChaosWorld._ds(_sw_s[i], my_s, tr.length)) > FAR:
				continue
			var g := _sweep_g(i, tr)
			var b := _bar_dir(i, g[1], age)
			var e: Dictionary = _bars[used]
			used += 1
			var root: Node3D = e["root"]
			var piv: Node3D = e["piv"]
			var c: Vector3 = g[0]
			root.global_transform = Transform3D(Basis.IDENTITY, c)
			piv.rotation = Vector3(0.0, atan2(-b.z, b.x), 0.0)
			root.visible = true
	for k in range(used, _bars.size()):
		((_bars[k] as Dictionary)["root"] as Node3D).visible = false

# ------------------------------------------------------------------ 86 一二三木头人（规格14 §8.7 86）：绿 → 黄 → 红循环（从本地生效时刻算）
func _rl_per() -> float:
	return _f("green_s", 4.0) + _f("yellow_s", 1.0) + _f("red_s", 2.0)

# 0 绿 1 黄 2 红
func _rl_ph(age: float) -> int:
	var g := _f("green_s", 4.0)
	var u := fposmod(age, _rl_per())
	if u < g:
		return 0
	return 1 if u < g + _f("yellow_s", 1.0) else 2

# 这一盏灯还亮多久
func _rl_left(age: float) -> float:
	var g := _f("green_s", 4.0)
	var y := _f("yellow_s", 1.0)
	var u := fposmod(age, _rl_per())
	if u < g:
		return g - u
	if u < g + y:
		return g + y - u
	return _rl_per() - u

# 红灯亮了 grace 秒以后，玩家原始的油门（物理帧开头，随机效果改输入之前）> thr_max → 被抓：水平速度 × speed_mul、no_throttle 秒、bit2。
# 每次红灯最多抓一次；护盾挡不住（规则罚）；冻住 / UFO 期间不算（不是自己在开）
func _red_tick(now: float) -> void:
	var age := _age()
	if _rl_ph(age) != 2:
		return
	var cyc := int(floorf(age / _rl_per()))
	if _f("red_s", 2.0) - _rl_left(age) < _f("grace", 0.35) or cyc == _rl_caught:
		return
	var car := _car()
	if car.cx_frozen or car.cx_hold >= 2 or car.cx_no_input or car.ice_t > 0.0:
		return
	if car.in_throttle <= _f("thr_max", 0.15):
		return
	_rl_caught = cyc
	car.strike(_f("speed_mul", 0.35), 0.0, 0.0, _f("no_throttle", 1.5))
	_rl_flash = now + 1.5
	_rl_ft = 0.0
	_st("caught")
	stat["caught_at"] = age
	ch.banner_now("红灯踩油门，抓到了！")
	_sfx("SFX_Impact_Heavy", -6.0, 1.6)

# 自己车前方 light_m 米空中的红绿灯全息（只画在自己的画面里，朝着镜头）；被抓后车身红蓝闪 1.5 秒
func _red_frame(dt: float) -> void:
	var now := _now()
	var ph := _rl_ph(_age())
	if ph != _rl_phase:
		if _rl_phase >= 0 and mine:
			_sfx("SFX_UI_Countdown", -4.0, 0.8 if ph == 2 else 1.25)
		_rl_phase = ph
	var car := _car()
	var cam: Camera3D = ch.cam
	if mine and cam != null:
		var xf := car.visual_xf()
		var f := xf.basis.x
		f.y = 0.0
		f = f.normalized() if f.length() > 0.01 else Vector3.RIGHT
		var pos := xf.origin + f * _f("light_m", 25.0) + Vector3(0, 6.0, 0)
		var tc := cam.global_position - pos
		_light.global_transform = Transform3D(Basis(Vector3.UP, atan2(tc.x, tc.z)), pos)
		var lit := 2 - ph
		for i in _lamp_mats.size():
			(_lamp_mats[i] as ShaderMaterial).set_shader_parameter(&"a", 1.0 if i == lit else 0.12)
		_light.visible = true
	else:
		_light.visible = false
	if now < _rl_flash:
		_rl_ft += dt
		if _rl_ft > 0.2:
			_rl_ft = 0.0
			_rl_blue = not _rl_blue
			var fxi := _fx()
			if fxi != null:
				fxi.flash(car.visual_xf().origin + Vector3(0, 1.0, 0), Color(0.2, 0.35, 1.0) if _rl_blue else Color(1.0, 0.15, 0.1), 4.0, 0.18)

# ------------------------------------------------------------------ 88 竹蜻蜓（规格14 §8.7 88）
# 按住手刹（原始输入）= 升力：按“想要的上升速度”算——离地 ceil − fade_m 以下要 max_up，往上线性收到 ceil 处为 0
# （竖直加速度 = 重力 + (想要的 − 现在的竖直速度) × 4，限在 0..lift），所以 ceil 附近正好抵消重力、悬停约 10 米，不会冲过头再弹回来。
# 四轮离地时：油门 = 沿车头水平推力 air_acc（水平车速 ≤ 极速 × air_top），方向 = 车身横摆 ±air_yaw 度/秒，水平阻力每秒 drag
func _copter_tick(lock: bool) -> void:
	var car := _car()
	if lock or car.cx_frozen or car.cx_hold >= 2 or car.ice_t > 0.0:
		car.cx_acc_v = Vector3.ZERO
		car.cx_spin_add = 0.0
		return
	var v := car.linear_velocity
	var g := 9.8 * car.gravity_scale
	_cp_h = _height_above(car.global_position)
	var acc := Vector3.ZERO
	if car.in_hand:
		var ceil_h := _f("ceil", 10.0)
		var fade := maxf(_f("fade_m", 3.0), 0.1)
		var up_max := _f("max_up", 6.0)
		var want := up_max * clampf((ceil_h - _cp_h) / fade, -0.35, 1.0)
		acc.y = clampf(g + (want - v.y) * 4.0, 0.0, _f("lift", 13.0))
		_stf("h_max", _cp_h)
	if car.grounded == 0:
		var f := car.global_transform.basis.x
		f.y = 0.0
		f = f.normalized() if f.length() > 0.01 else Vector3.RIGHT
		var hv := Vector3(v.x, 0.0, v.z)
		if car.in_throttle > 0.05 and hv.length() < _top_ms() * _f("air_top", 0.8):
			acc += f * (_f("air_acc", 6.0) * car.in_throttle)
		acc -= hv * _f("drag", 0.15)
		car.cx_spin_add = -deg_to_rad(_f("air_yaw", 70.0)) * car.in_steer
	else:
		car.cx_spin_add = 0.0
	car.cx_acc_v = acc

# 所有车车顶一副竹蜻蜓（转起来是模糊圆盘）；自己离地 < 6 米时下面扬灰
func _copter_frame(dt: float) -> void:
	for i in _rotors.size():
		var r: Node3D = _rotors[i]
		var xf := _xf(i) if to.has(i) else Transform3D(Basis.IDENTITY, Vector3.INF)
		if not xf.origin.is_finite():
			r.visible = false
			continue
		var b := xf.basis.orthonormalized()
		r.global_transform = Transform3D(b, xf.origin + b.y * (_car_h(i) + 0.05))
		r.visible = true
	var car := _car()
	if mine and car.grounded == 0 and _cp_h < 6.0:
		_dust_t += dt
		if _dust_t > 0.06:
			_dust_t = 0.0
			var g := car.global_position - Vector3(0, _cp_h, 0)
			_puff(g + Vector3(randf_range(-1.5, 1.5), 0.2, randf_range(-1.5, 1.5)), Vector3(randf_range(-3, 3), 0.6, randf_range(-3, 3)), 1.4, 1.0, 0.45)

# ------------------------------------------------------------------ 89 倒着开：可视车身绕竖轴转 yaw_deg（碰撞、镜头、操控不变）
func _back_frame() -> void:
	var yd := deg_to_rad(_f("yaw_deg", 180.0))
	var car := _car()
	if to.has(_me()) and car.vis != null:
		var vx := car.vis.global_transform
		car.vis.global_transform = Transform3D(vx.basis * Basis(Vector3.UP, yd), vx.origin)
	var pups := _pups()
	for s in pups:
		var pz: Puppet = pups[s]
		pz.vis.rotation.y = yd if to.has(int(s)) else 0.0

# ------------------------------------------------------------------ 90 碰碰车（规格14 §8.7 90）：自己对每辆傀儡判，两边各判自己 = 对称弹开
# 两车中心水平 < contact_r、高差 < dy、接近速度 > min_close、这一对 cooldown 内没弹过 → 本车加水平冲量 n × (k × 接近速度 + kick)，
# vy、横摆 ±yaw；之后水平车速最高极速 × cap_top（原本更快的不减）。不是中招（不亮 bit2）。无敌星 / 地狱火不被弹，幽灵 / 子弹头不接触，安全气囊冲量减半
func _bump_tick(now: float) -> void:
	var car := _car()
	if car.ghost_t > 0.0 or car.star_t > 0.0 or car.cx_immune:
		return
	var me := car.global_position
	var vme := car.linear_velocity
	var pups := _pups()
	for s in pups:
		var sl := int(s)
		var pz: Puppet = pups[s]
		if not _other_ok(sl, pz, true):
			continue
		var rel := me - pz.global_position
		var dh := Vector2(rel.x, rel.z).length()
		if dh >= _f("contact_r", 4.6) or absf(rel.y) >= _f("dy", 2.0) or dh < 0.01:
			continue
		var n := Vector3(rel.x, 0.0, rel.z) / dh
		var vrel := vme - pz.vel
		var close := -Vector3(vrel.x, 0.0, vrel.z).dot(n)
		if close <= _f("min_close", 1.0) or now - float(_pair_t.get(sl, -1e9)) < _f("cooldown", 0.5):
			continue
		_pair_t[sl] = now
		var imp := _f("k", 1.1) * close + _f("kick", 5.0)
		if car.bag_t > 0.0:
			imp *= 0.5
		var h0 := Vector3(vme.x, 0.0, vme.z)
		var hv := h0 + n * imp
		var cap := maxf(_top_ms() * _f("cap_top", 1.15), h0.length())
		if hv.length() > cap:
			hv = hv.normalized() * cap
		car.chaos_set_hvel(hv)
		car.chaos_kick(Vector3.UP * _f("vy", 2.5))
		car.yaw_kick(_f("yaw", 1.2) * (1.0 if randf() < 0.5 else -1.0))
		_st("bounce")
		var mi := _me()
		if mi >= 0 and mi < SLOTS:
			_wob[mi] = 1.0
		if sl >= 0 and sl < SLOTS:
			_wob[sl] = 1.0
		_sfx("SFX_Impact_Graze", -3.0, 1.9)

# 碰碰车的橡胶圈（halo = false，颜色 = 车漆）/ 超车抢速的紫色光晕（halo = true）：所有 to 里的车，MultiMesh 一次画完
func _rings_frame(dt: float, halo: bool) -> void:
	var mm := _halo_mm if halo else _ring_mm
	var n := 0
	var t := _now()
	for i in SLOTS:
		_wob[i] = maxf(0.0, _wob[i] - dt * 2.5)
		if not to.has(i):
			continue
		var xf := _xf(i)
		if not xf.origin.is_finite():
			continue
		var b := xf.basis.orthonormalized()
		var k := 1.0 + 0.18 * _wob[i] * sin(t * 40.0)
		mm.set_instance_transform(n, Transform3D(b * Basis.from_scale(Vector3(k, 1.0, k)), xf.origin + b.y * (0.3 if halo else 0.6)))
		mm.set_instance_color(n, Color(0.75, 0.3, 1.0) if halo else _paint_lin(i))
		n += 1
	mm.visible_instance_count = n

# ------------------------------------------------------------------ 91 大换车（规格14 §8.7 91）
func _swap_begin() -> void:
	_swap_release()
	var cars := {}
	for s in to:
		cars[int(s)] = _car_id_of(int(s))
	_swap_map = swap_map(to, cars)
	stat["map"] = str(_swap_map)
	var n := _net()
	if n != null:
		n.log_line("car_swap 对应关系 %s（生效时的车 %s）" % [str(_swap_map), str(cars)])
	var me := _me()
	if not (mine and _swap_map.has(me)):
		return
	# 性能（本车）：都是随机效果倍率，车表常数不动（本机自检不受影响）
	var car := _car()
	var nc := car_def(String(_swap_map[me]))
	if nc.is_empty():
		return
	var oc: Dictionary = car.info
	car.cx_top = float(nc.get("top", 360.0)) / maxf(float(oc.get("top", 360.0)), 1.0)
	car.cx_acc = float(nc.get("accel", 1.0)) / maxf(float(oc.get("accel", 1.0)), 0.01)
	var gk := float(nc.get("grip", 1.0)) / maxf(float(oc.get("grip", 1.0)), 0.01)
	car.cx_grip_lat = gk
	car.cx_grip_long = gk
	car.cx_steer = float(nc.get("agility", 1.0)) / maxf(float(oc.get("agility", 1.0)), 0.01)
	car.cx_dcharge = float(nc.get("drift", 1.0)) / maxf(float(oc.get("drift", 1.0)), 0.01)

# 所有车（含傀儡）照对应关系换成别人的车模，漆色还是自己的，名牌不变：借 ChaosWorld 的车模放在车的位置，原来的车身藏起来
func _swap_frame(dt: float) -> void:
	var cw = ch._cw
	for s in _swap_map:
		var sl := int(s)
		var xf := _xf(sl)
		var vis := _vis_of(sl)
		if not xf.origin.is_finite():
			if _swap_cv.has(sl):
				((_swap_cv[sl] as Dictionary)["root"] as Node3D).visible = false
			continue
		if not _swap_cv.has(sl):
			var v: Dictionary = cw._cv_take(String(_swap_map[s]))
			if v.is_empty():
				continue
			_paint_cv(v, _paint_lin(sl))
			_swap_cv[sl] = v
		var vv: Dictionary = _swap_cv[sl]
		var root: Node3D = vv["root"]
		root.global_transform = xf
		root.visible = true
		cw._cv_wheels(vv, _vel(sl).length(), dt)
		if vis != null:
			vis.visible = false

func _swap_release() -> void:
	if not _swap_cv.is_empty():
		var cw = ch._cw
		for s in _swap_cv:
			cw._cv_release(_swap_cv[s])
		_swap_cv.clear()
	_swap_map.clear()

func _paint_cv(v: Dictionary, c: Color) -> void:
	var mats: Dictionary = v["mats"]
	if mats.has("Paint"):
		(mats["Paint"] as StandardMaterial3D).albedo_color = c.linear_to_srgb()
	if mats.has("Tex_toppaint"):
		(mats["Tex_toppaint"] as StandardMaterial3D).albedo_color = Color(minf(1.0, c.r * 1.5 + 0.10), minf(1.0, c.g * 1.5 + 0.10), minf(1.0, c.b * 1.5 + 0.10))

# ------------------------------------------------------------------ 96 尾流（规格14 §8.7 96）
# 对每辆傀儡（不是幽灵、没冲线、车速 > min_v）：a = (它 − 自己)·它的速度方向 在 near..len 之间、横向 < w0 + w_k·a、高差 < dy → 在尾流里：
# 沿自己车头额外加速 acc（水平车速到极速 × top 为止），极速 × top（几辆取一次）
func _slip_tick(lock: bool) -> void:
	var car := _car()
	var me := car.global_position
	var hot := -1
	var pups := _pups()
	for s in pups:
		var sl := int(s)
		var pz: Puppet = pups[s]
		if not _other_ok(sl, pz, true):
			continue
		var v := Vector3(pz.vel.x, 0.0, pz.vel.z)
		var sp := v.length()
		if sp <= _f("min_v", 10.0):
			continue
		var vh := v / sp
		var rel := pz.global_position - me
		var rh := Vector3(rel.x, 0.0, rel.z)
		var a := rh.dot(vh)
		if a < _f("near", 3.0) or a > _f("len", 45.0) or absf(rel.y) >= _f("dy", 3.0):
			continue
		if (rh - vh * a).length() < _f("w0", 1.5) + _f("w_k", 0.05) * a:
			hot = sl
			break
	_slip_hot = hot
	_slip_in = hot >= 0
	if not _slip_in or lock or car.cx_frozen or car.cx_hold >= 2:
		car.cx_acc_v = Vector3.ZERO
		car.cx_top = 1.0
		return
	_st("slip_steps")
	car.cx_top = _f("top", 1.2)
	var f := car.global_transform.basis.x
	f.y = 0.0
	f = f.normalized() if f.length() > 0.01 else Vector3.RIGHT
	var hv := car.linear_velocity
	if Vector2(hv.x, hv.z).length() < _top_ms() * _f("top", 1.2):
		car.cx_acc_v = f * _f("acc", 9.0)
	else:
		car.cx_acc_v = Vector3.ZERO

# 每辆车速 > min_v 的车身后一条螺旋风带（长 len，越往后越宽）；自己在谁的尾流里那条变亮
func _slip_frame() -> void:
	var L := _f("len", 45.0)
	for i in _bands.size():
		var b: Node3D = _bands[i]
		if not to.has(i):
			b.visible = false
			continue
		var xf := _xf(i)
		var v := _vel(i)
		var hv := Vector3(v.x, 0.0, v.z)
		var sp := hv.length()
		if not xf.origin.is_finite() or sp <= _f("min_v", 10.0):
			b.visible = false
			continue
		var d := hv / sp
		b.global_transform = Transform3D(Basis(Vector3(-d.z, 0.0, d.x), -d * L, Vector3.DOWN), xf.origin - d * (L * 0.5 + 1.5) + Vector3(0, 0.7, 0))
		(_band_mats[i] as ShaderMaterial).set_shader_parameter(&"a", 1.0 if (i == _slip_hot and mine) else 0.35)
		b.visible = true

# ------------------------------------------------------------------ 97 静电（规格14 §8.7 97）
# 每辆傀儡离自己水平 < arc_r、高差 < dy：每一对单独计时，进入范围立刻来一下，之后每 tick_s 秒放一次电：
# 水平速度 × speed_mul、横摆 ±yaw（方向随机），bit2 亮 bit_s 秒，屏幕蓝白一闪。护盾挡一下；无敌星 / 幽灵 / 地狱火 / 侧闪免疫（hit_guard）
func _static_tick(now: float) -> void:
	var car := _car()
	var me := car.global_position
	var pups := _pups()
	for s in pups:
		var sl := int(s)
		var pz: Puppet = pups[s]
		var rel := pz.global_position - me
		var inr := _other_ok(sl, pz, true) and Vector2(rel.x, rel.z).length() < _f("arc_r", 15.0) and absf(rel.y) < _f("dy", 4.0)
		if not inr:
			_zap_next.erase(sl)
			continue
		if now < float(_zap_next.get(sl, -1e9)):
			continue
		_zap_next[sl] = now + _f("tick_s", 0.6)
		var gd := car.hit_guard(false)
		if gd != Car.GUARD_HIT:
			_st("zap_guard")
			continue
		car.chaos_hmul(_f("speed_mul", 0.9))
		car.yaw_kick(_f("yaw", 0.5) * (1.0 if randf() < 0.5 else -1.0))
		car.hit_t = maxf(car.hit_t, _f("bit_s", 0.4))
		_zap = 1.0
		_st("zap")
		_sfx("SFX_Impact_Graze", -6.0, 2.2)

# 所有车身上的蓝色电火花；离得近的每一对之间一道闪电（所有人都画）
func _static_frame(dt: float) -> void:
	_gather()
	var used := 0
	var ar := _f("arc_r", 15.0)
	for a in _nsl:
		for b in range(a + 1, _nsl):
			var sa := _sl[a]
			var sb := _sl[b]
			if used >= _arcs.size() or not (to.has(sa) and to.has(sb)):
				continue
			var xa := _xf(sa)
			var xb := _xf(sb)
			if not (xa.origin.is_finite() and xb.origin.is_finite()):
				continue
			var rel := xb.origin - xa.origin
			if Vector2(rel.x, rel.z).length() >= ar or absf(rel.y) >= _f("dy", 4.0):
				continue
			_arc_place(_arcs[used], xa.origin + Vector3(0, 0.9, 0), xb.origin + Vector3(0, 0.9, 0))
			used += 1
	for k in range(used, _arcs.size()):
		(_arcs[k] as Node3D).visible = false
	_spk_t += dt
	if _spk_t < 0.08:
		return
	_spk_t = 0.0
	var fxi := _fx()
	if fxi == null:
		return
	for i in _nsl:
		var sl := _sl[i]
		if not to.has(sl):
			continue
		var xf := _xf(sl)
		if xf.origin.is_finite():
			fxi.spark(xf * Vector3(randf_range(-2.0, 2.0), randf_range(0.3, 1.3), randf_range(-0.9, 0.9)), Vector3(randf_range(-2, 2), randf_range(0.5, 2.5), randf_range(-2, 2)), Color(0.5, 0.75, 1.0), 0.22, 0.25)

func _arc_place(nd: Variant, a: Vector3, b: Vector3) -> void:
	var n: Node3D = nd
	var d := b - a
	var l := d.length()
	if l < 0.1:
		n.visible = false
		return
	var y := d / l
	var x := y.cross(Vector3.UP)
	x = x.normalized() if x.length() > 0.01 else Vector3.RIGHT
	x = x.rotated(y, randf() * TAU)
	var z := x.cross(y).normalized()
	n.global_transform = Transform3D(Basis(x * 6.0, y * l, z * 6.0), a)
	n.visible = true

# ------------------------------------------------------------------ 98 活体道具箱（规格14 §8.7 98，客户端这一侧；查谁摸到、发 give / box_tag 是房主的事）
func _box_frame(dt: float) -> void:
	var tgt := int(to[0]) if not to.is_empty() else -1
	var xf := _xf(tgt)
	var gone := not xf.origin.is_finite()
	if not gone and tgt != _me():
		var r: Dictionary = ch._last_rec(tgt)
		gone = bool(r.get("fin", false))
	if gone:
		_box.visible = false
		return
	var sc := _f("box_m", 3.2) / 1.1
	_box.global_transform = Transform3D(Basis(Vector3.UP, _now() * 1.4) * Basis.from_scale(Vector3.ONE * sc), xf.origin + xf.basis.y.normalized() * 1.0)
	_box.visible = true
	_conf_t += dt
	if _conf_t > 0.12:
		_conf_t = 0.0
		var fxi := _fx()
		if fxi != null:
			fxi.spark(xf.origin + Vector3(randf_range(-1.5, 1.5), 2.6, randf_range(-1.5, 1.5)), Vector3(randf_range(-2, 2), randf_range(2, 4), randf_range(-2, 2)), Color.from_hsv(randf(), 0.8, 1.0), 0.25, 0.7)

# 一个道具图标从 a 飞到 b（0.8 秒）
func _icon_fly(a: int, b: int) -> void:
	if b < 0:
		return
	for nd in _icon_nodes:
		var n: Node3D = nd
		if not bool(n.get_meta("busy")):
			n.set_meta("busy", true)
			_icons.append({"n": n, "a": a, "b": b, "t0": _now()})
			return

func _icons_frame(now: float) -> void:
	for i in range(_icons.size() - 1, -1, -1):
		var e: Dictionary = _icons[i]
		var u := (now - float(e["t0"])) / 0.8
		var nd: Node3D = e["n"]
		var xa := _xf(int(e["a"]))
		var xb := _xf(int(e["b"]))
		if u >= 1.0 or not xa.origin.is_finite() or not xb.origin.is_finite():
			nd.visible = false
			nd.set_meta("busy", false)
			_icons.remove_at(i)
			continue
		var pos := (xa.origin + Vector3(0, 2.0, 0)).lerp(xb.origin + Vector3(0, 1.2, 0), u) + Vector3(0, 3.0 * sin(PI * u), 0)
		nd.global_transform = Transform3D(Basis(Vector3.UP, now * 6.0) * Basis.from_scale(Vector3.ONE * 0.6), pos)
		nd.visible = true

# ------------------------------------------------------------------ 99 追影（规格14 §8.7 99）
# 每端记当前第一名（ROOM_STATE 名次；自己是第一名就记自己）每 sample 秒一份；影子 = 他 delay_s 秒前的样子（半透明发青光的同款车 + 光尾）。
# 第一名换人就重新记，delay_s 秒后影子重新出现。自己（不是第一名）碰到影子：沿车头 +add（最高极速 × cap_top），cooldown 秒一次
func _ghost_reset(slot: int) -> void:
	_gh_slot = slot
	_gh_since = _now()
	_gh_next = 0.0
	_gh_head = 0
	_gh_n = 0
	_gh_pos = Vector3.INF
	if _gh_t.size() != GHOST_N:
		_gh_t.resize(GHOST_N)
		_gh_p.resize(GHOST_N)
		_gh_f.resize(GHOST_N)
		_gh_u.resize(GHOST_N)

func _ghost_record(now: float) -> void:
	var lead := _leader()
	if lead != _gh_slot:
		_ghost_reset(lead)
		_st("lead_change")
	if lead >= 0 and now >= _gh_next:
		_gh_next = now + _f("sample", 0.05)
		var xf := _xf(lead)
		if xf.origin.is_finite():
			_gh_t[_gh_head] = now
			_gh_p[_gh_head] = xf.origin
			_gh_f[_gh_head] = xf.basis.x
			_gh_u[_gh_head] = xf.basis.y
			_gh_head = (_gh_head + 1) % GHOST_N
			_gh_n = mini(_gh_n + 1, GHOST_N)
	var dl := _f("delay_s", 3.0)
	if lead < 0 or now - _gh_since < dl or not _ghost_at(now - dl):
		_gh_pos = Vector3.INF

# 缓存里 when 那一刻的样子（前后两份插值）；没有那么早的记录返回 false
func _ghost_at(when: float) -> bool:
	if _gh_n < 2:
		return false
	for k in range(1, _gh_n):
		var i := posmod(_gh_head - 1 - k, GHOST_N)
		if _gh_t[i] <= when:
			var j := posmod(i + 1, GHOST_N)
			var u := clampf((when - _gh_t[i]) / maxf(_gh_t[j] - _gh_t[i], 1e-4), 0.0, 1.0)
			_gh_pos = _gh_p[i].lerp(_gh_p[j], u)
			_gh_fwd = _gh_f[i].lerp(_gh_f[j], u).normalized()
			_gh_up = _gh_u[i].lerp(_gh_u[j], u).normalized()
			return true
	return false

func _ghost_tick(now: float) -> void:
	if _gh_slot == _me() or not _gh_pos.is_finite() or now < _gh_cd:
		return
	var car := _car()
	var rel := car.global_position - _gh_pos
	if Vector2(rel.x, rel.z).length() >= _f("touch_r", 3.2) or absf(rel.y) >= _f("dy", 2.5):
		return
	_gh_cd = now + _f("cooldown", 2.5)
	car.chaos_forward(_f("add", 10.0), _top_ms() * _f("cap_top", 1.2))
	_st("ghost_boost")
	_sfx("SFX_UI_ComboUp", -3.0, 1.8)
	var fxi := _fx()
	if fxi != null:
		fxi.sparks_burst(car.global_position + Vector3(0, 0.8, 0), 14, Color(0.3, 1.0, 1.0))

func _ghost_frame(dt: float) -> void:
	if not _gh_pos.is_finite() or _gh_slot < 0:
		if not _gh_cv.is_empty():
			(_gh_cv["root"] as Node3D).visible = false
		return
	var cw = ch._cw
	var model := _car_id_of(_gh_slot)
	if not _gh_cv.is_empty() and model != _gh_model:
		cw._cv_release(_gh_cv)
		_gh_cv = {}
	if _gh_cv.is_empty():
		var v: Dictionary = cw._cv_take(model)
		if v.is_empty():
			return
		_gh_cv = v
		_gh_model = model
		_paint_cv(v, Color(0.12, 0.8, 1.0))
		cw._cv_alpha(v, 1.0 - _f("alpha", 0.35))
	var root: Node3D = _gh_cv["root"]
	root.global_transform = Transform3D(Net._basis(_gh_fwd, _gh_up), _gh_pos)
	root.visible = true
	_gh_trail += dt
	if _gh_trail > 0.04:
		_gh_trail = 0.0
		var fxi := _fx()
		if fxi != null:
			fxi.spark(_gh_pos + _gh_up * 0.6 - _gh_fwd * 2.2, -_gh_fwd * 3.0, Color(0.3, 1.0, 1.0), 0.35, 0.5)

func _ghost_release() -> void:
	if not _gh_cv.is_empty():
		ch._cw._cv_release(_gh_cv)
		_gh_cv = {}
	_gh_model = ""
	_gh_pos = Vector3.INF
	_gh_slot = -1

# HUD：“影子在前方 X 米”（所有人；赛道上按样条距离，否则直线距离）
func _ghost_text() -> String:
	if _gh_slot < 0:
		return ""
	if not _gh_pos.is_finite():
		return "影子 %d 秒后出现" % ceili(maxf(0.0, _f("delay_s", 3.0) - (_now() - _gh_since)))
	var car := _car()
	var tr := _track()
	var d := 0.0
	if tr != null:
		tr.query(car.global_position, car.hint)
		var a := tr.q_s
		tr.query(_gh_pos, _gh_hint)
		_gh_hint = tr.q_i
		d = ChaosWorld._ds(tr.q_s, a, tr.length)
	else:
		d = car.global_position.distance_to(_gh_pos)
	return ("影子在前方 %d 米" if d >= 0.0 else "影子在后方 %d 米") % absi(roundi(d))

# ------------------------------------------------------------------ 100 超车抢速（规格14 §8.7 100）
# 对每辆在赛、没冲线的傀儡记“自己进度 − 他的进度”的符号；|进度差| < max_dp 时符号翻转、两车水平距离 < close_m：
# 自己超了他 → 沿车头 +gain（最高极速 × cap_top）；被超 → 水平速度 × loss_mul。同一对 cooldown 秒一次
func _ot_tick(now: float) -> void:
	var car := _car()
	var cw = ch._cw
	var my: float = cw._prog(_me())
	var pups := _pups()
	for s in pups:
		var sl := int(s)
		var pz: Puppet = pups[s]
		var his: float = cw._prog(sl)
		if his == -INF or not _other_ok(sl, pz, false):
			_ot_sign.erase(sl)
			continue
		var d := my - his
		var sg := 1 if d >= 0.0 else -1
		var old := int(_ot_sign.get(sl, 0))
		_ot_sign[sl] = sg
		if old == 0 or old == sg:
			continue
		var rel := car.global_position - pz.global_position
		if absf(d) >= _f("max_dp", 60.0) or Vector2(rel.x, rel.z).length() >= _f("close_m", 18.0):
			continue
		if now - float(_pair_t.get(sl, -1e9)) < _f("cooldown", 3.0):
			continue
		_pair_t[sl] = now
		var fxi := _fx()
		if sg > 0:
			car.chaos_forward(_f("gain", 10.0), _top_ms() * _f("cap_top", 1.2))
			_gain_pop = 1.2
			_st("gain")
			_sfx("SFX_Turbo_BOV_01", -3.0, 1.5)
			if fxi != null:
				var a3 := pz.global_position + Vector3(0, 1.0, 0)
				var b3 := car.global_position + Vector3(0, 1.0, 0)
				for k in 12:
					fxi.spark(a3.lerp(b3, float(k) / 12.0), (b3 - a3).normalized() * 6.0, Color(0.8, 0.35, 1.0), 0.4, 0.45)
		else:
			car.chaos_hmul(_f("loss_mul", 0.82))
			_st("loss")
			if fxi != null:
				fxi.sparks_burst(car.global_position + Vector3(0, 0.8, 0), 16, Color(0.8, 0.35, 1.0))

# ------------------------------------------------------------------ HUD（Hud._draw 调；只在有东西要画时开着）
func _hud_tick() -> void:
	var want := id != "" and HUD_IDS.has(id)
	if _hud.visible != want:
		_hud.visible = want
	if want:
		_hud.queue_redraw()

func _txt(c: Control, t: String, ctr: Vector2, sz: int, col: Color) -> void:
	var tw := _font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, sz).x
	c.draw_string(_font, Vector2(ctr.x - tw * 0.5, ctr.y), t, HORIZONTAL_ALIGNMENT_LEFT, -1, sz, col)

func _hud_draw(c: Control) -> void:
	if _font == null or id == "":
		return
	var w := c.size.x
	var h := c.size.y
	var y := 104.0
	var now := _now()
	match id:
		"red_light":
			if mine:
				var age := _age()
				var ph := _rl_ph(age)
				c.draw_rect(Rect2(w * 0.5 - 96.0, y - 6.0, 192.0, 54.0), Color(0.02, 0.02, 0.03, 0.72))
				var cols := [Color(1.0, 0.15, 0.1), Color(1.0, 0.8, 0.1), Color(0.2, 1.0, 0.35)]
				var lit := 2 - ph
				for i in 3:
					var col: Color = cols[i]
					c.draw_circle(Vector2(w * 0.5 - 62.0 + 40.0 * i, y + 21.0), 15.0, col if i == lit else Color(col.r * 0.2, col.g * 0.2, col.b * 0.2, 0.9))
				_txt(c, "%.1f" % _rl_left(age), Vector2(w * 0.5 + 64.0, y + 30.0), 22, Color(1, 1, 1, 0.95))
		"tilt":
			var cam: Camera3D = ch.cam
			if mine and cam != null and _tilt_push.length() > 0.01:
				var cr := cam.global_transform.basis.x
				cr.y = 0.0
				var sd := signf(cr.normalized().dot(_tilt_push)) if cr.length() > 0.01 else 0.0
				if sd != 0.0:
					var cx := w * 0.5
					var col2 := Color(1.0, 0.8, 0.3, 0.9)
					c.draw_rect(Rect2(cx - 40.0, y + 12.0, 80.0, 12.0), col2)
					c.draw_colored_polygon(PackedVector2Array([Vector2(cx + sd * 64.0, y + 18.0), Vector2(cx + sd * 38.0, y + 2.0), Vector2(cx + sd * 38.0, y + 34.0)]), col2)
					_txt(c, "倾斜", Vector2(cx, y + 58.0), 20, col2)
		"tv_cam":
			if _vid == "tv_cam":
				c.draw_circle(Vector2(38.0, 132.0), 9.0, Color(1.0, 0.1, 0.1, 0.6 + 0.4 * sin(now * 6.0)))
				c.draw_string(_font, Vector2(54.0, 140.0), "LIVE", HORIZONTAL_ALIGNMENT_LEFT, -1, 24, Color(1, 1, 1))
				c.draw_rect(Rect2(28.0, 150.0, 230.0, 30.0), Color(0.05, 0.05, 0.08, 0.7))
				c.draw_rect(Rect2(28.0, 150.0, 6.0, 30.0), Color(1.0, 0.2, 0.15))
				c.draw_string(_font, Vector2(42.0, 172.0), "APEX DRIFT 实况转播", HORIZONTAL_ALIGNMENT_LEFT, -1, 19, Color(1, 1, 1, 0.92))
		"slipstream":
			if _slip_in:
				_txt(c, "尾流", Vector2(w * 0.5, y + 24.0), 28, Color(0.7, 0.95, 1.0))
		"leader_ghost":
			var tx := _ghost_text()
			if tx != "":
				_txt(c, tx, Vector2(w * 0.5, y + 24.0), 22, Color(0.45, 1.0, 1.0))
		"overtake":
			if _gain_pop > 0.0:
				_txt(c, "+%d" % int(_f("gain", 10.0)), Vector2(w * 0.5, h * 0.6), 46, Color(0.85, 0.5, 1.0, clampf(_gain_pop, 0.0, 1.0)))
		"box_leader":
			_hud_arrow(c, int(to[0]) if not to.is_empty() else -1)

# 活体道具箱：给所有人一个箭头指向他（在画面里就画在他头上，不在就画在屏幕边上）
func _hud_arrow(c: Control, tgt: int) -> void:
	var cam: Camera3D = ch.cam
	if tgt < 0 or tgt == _me() or cam == null:
		return
	var xl := _xf(tgt)
	if not xl.origin.is_finite():
		return
	var col := Color.from_hsv(fmod(_now() * 0.5, 1.0), 0.7, 1.0)
	var wp := xl.origin + Vector3(0, 4.4, 0)
	var sz := c.size
	if not cam.is_position_behind(wp):
		var sp := cam.unproject_position(wp)
		if Rect2(Vector2(20, 20), sz - Vector2(40, 40)).has_point(sp):
			c.draw_colored_polygon(PackedVector2Array([sp + Vector2(0, 18), sp + Vector2(-16, -8), sp + Vector2(16, -8)]), col)
			return
	var lp := cam.global_transform.affine_inverse() * wp
	var d2 := Vector2(lp.x, -lp.y)
	d2 = d2.normalized() if d2.length() > 0.01 else Vector2(0, -1)
	var ctr := sz * 0.5
	var e := ctr + d2 * (minf(ctr.x, ctr.y) * 0.85)
	var nrm := Vector2(-d2.y, d2.x)
	c.draw_colored_polygon(PackedVector2Array([e + d2 * 22.0, e - d2 * 8.0 + nrm * 16.0, e - d2 * 8.0 - nrm * 16.0]), col)

# ------------------------------------------------------------------ 建节点（_ready）
func _mi(mesh: Mesh, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.visibility_range_end = FAR + 150.0
	return m

func _top(n: Node3D) -> Node3D:
	n.top_level = true
	n.visible = false
	add_child(n)
	return n

func _mm(mesh: Mesh, n: int, custom: bool) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = custom
	mm.mesh = mesh
	mm.instance_count = n
	mm.visible_instance_count = 0
	return mm

func _mmi(mm: MultiMesh, mat: Material) -> MultiMeshInstance3D:
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-6000, -300, -6000), Vector3(12000, 1500, 12000))
	add_child(mi)
	return mi

func _build() -> void:
	_wob.resize(SLOTS)
	# ---- 全屏（HUD 下面一层，同 Chaos 的盖层）：像素世界（读屏幕）、水下 / 尾流 / 静电（不读屏幕）
	_layer = CanvasLayer.new()
	_layer.layer = -1
	add_child(_layer)
	_pix = ColorRect.new()
	_pix.set_anchors_preset(Control.PRESET_FULL_RECT)
	_pix.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pmat = ShaderMaterial.new()
	_pmat.shader = Mats._shader("cx_pixel", PIXEL_SHADER)
	_pix.material = _pmat
	_pix.visible = false
	_layer.add_child(_pix)
	_over = ColorRect.new()
	_over.set_anchors_preset(Control.PRESET_FULL_RECT)
	_over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_omat = ShaderMaterial.new()
	_omat.shader = Mats._shader("cx_over214", OVER_SHADER)
	_over.material = _omat
	_over.visible = false
	_layer.add_child(_over)
	# ---- HUD（主 HUD 上面一层）
	_hud_layer = CanvasLayer.new()
	_hud_layer.layer = 2
	add_child(_hud_layer)
	var hc := Hud.new()
	hc.c2 = self
	hc.set_anchors_preset(Control.PRESET_FULL_RECT)
	hc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hc.visible = false
	_hud_layer.add_child(hc)
	_hud = hc
	_font = load("res://assets/fonts/SmileySans-Oblique.ttf")
	# ---- 碰碰车的橡胶圈 / 超车抢速的光晕（MultiMesh，每辆车一个实例）
	var rr := float((ChaosTable.find("bumper_cars").get("p", {}) as Dictionary).get("ring_r", 2.3))
	var tor := TorusMesh.new()
	tor.inner_radius = rr - 0.3
	tor.outer_radius = rr + 0.3
	tor.rings = 32
	tor.ring_segments = 8
	_ring_mm = _mm(tor, SLOTS, false)
	_ring_mi = _mmi(_ring_mm, Mats.make("cx_ring214", RING_SHADER))
	var tor2 := TorusMesh.new()
	tor2.inner_radius = 2.45
	tor2.outer_radius = 2.75
	tor2.rings = 32
	tor2.ring_segments = 6
	_halo_mm = _mm(tor2, SLOTS, false)
	_halo_mi = _mmi(_halo_mm, Mats.make("cx_halo214", HALO_SHADER))
	# ---- 风车阵：立柱 + 横杆（两头各一盏转灯），横杆挂在 piv 下绕柱子转
	var sp: Dictionary = ChaosTable.find("sweepers").get("p", {})
	var arm := ROAD_HW + float(sp.get("arm_extra", 1.5))
	var lo := float(sp.get("bar_lo", 0.4))
	var hi := float(sp.get("bar_hi", 1.6))
	var bar := BoxMesh.new()
	bar.size = Vector3(arm * 2.0, hi - lo, 0.45)
	var post := CylinderMesh.new()
	post.top_radius = float(sp.get("post_r", 0.8))
	post.bottom_radius = float(sp.get("post_r", 0.8))
	post.height = 3.2
	post.radial_segments = 14
	post.rings = 1
	var m_bar := Mats.make("cx_sweep", BAR_SHADER)
	var m_post := StandardMaterial3D.new()
	m_post.albedo_color = Color(0.2, 0.2, 0.22)
	m_post.metallic = 0.7
	m_post.roughness = 0.35
	var tip := SphereMesh.new()
	tip.radius = 0.35
	tip.height = 0.7
	tip.radial_segments = 10
	tip.rings = 5
	var m_tip := Mats.make("cx_lamp214", LAMP_SHADER, {"col": Color(1.0, 0.55, 0.1), "a": 1.0})
	for i in SWEEP_N:
		var root := _top(Node3D.new())
		var pm := _mi(post, m_post)
		pm.position = Vector3(0, 1.6, 0)
		root.add_child(pm)
		var piv := Node3D.new()
		root.add_child(piv)
		var bm := _mi(bar, m_bar)
		bm.position = Vector3(0, (lo + hi) * 0.5, 0)
		piv.add_child(bm)
		for sd in [-1.0, 1.0]:
			var t := _mi(tip, m_tip)
			t.position = Vector3(arm * float(sd), hi + 0.2, 0)
			piv.add_child(t)
		_bars.append({"root": root, "piv": piv})
	# ---- 一二三木头人的红绿灯全息（外壳 + 红黄绿三盏）
	_light = _top(Node3D.new())
	var house := BoxMesh.new()
	house.size = Vector3(1.6, 4.0, 0.5)
	_light.add_child(_mi(house, Mats.make("cx_lamp214", LAMP_SHADER, {"col": Color(0.25, 0.3, 0.35), "a": 0.35})))
	var lamp := SphereMesh.new()
	lamp.radius = 0.55
	lamp.height = 1.1
	lamp.radial_segments = 16
	lamp.rings = 8
	var lc := [Color(1.0, 0.12, 0.08), Color(1.0, 0.75, 0.1), Color(0.2, 1.0, 0.35)]
	for i in 3:
		var mt := Mats.make("cx_lamp214", LAMP_SHADER, {"col": lc[i], "a": 0.15})
		var lm := _mi(lamp, mt)
		lm.position = Vector3(0, 1.25 - 1.25 * float(i), 0.3)
		_light.add_child(lm)
		_lamp_mats.append(mt)
	# ---- 竹蜻蜓（每个槽一副：竹竿 + 转起来的模糊圆盘）
	var stick := CylinderMesh.new()
	stick.top_radius = 0.05
	stick.bottom_radius = 0.05
	stick.height = 0.7
	stick.radial_segments = 6
	stick.rings = 1
	var m_stick := StandardMaterial3D.new()
	m_stick.albedo_color = Color(0.75, 0.6, 0.3)
	var disc := CylinderMesh.new()
	disc.top_radius = 1.7
	disc.bottom_radius = 1.7
	disc.height = 0.02
	disc.radial_segments = 32
	disc.rings = 1
	var m_disc := Mats.make("cx_rotor", ROTOR_SHADER)
	for s in SLOTS:
		var r := _top(Node3D.new())
		var st := _mi(stick, m_stick)
		st.position = Vector3(0, 0.35, 0)
		r.add_child(st)
		var dm := _mi(disc, m_disc)
		dm.position = Vector3(0, 0.72, 0)
		r.add_child(dm)
		_rotors.append(r)
	# ---- 尾流风带（每个槽一条开口圆锥，宽的一头在后面）
	var cone := CylinderMesh.new()
	cone.top_radius = 2.4
	cone.bottom_radius = 0.35
	cone.height = 1.0
	cone.radial_segments = 14
	cone.rings = 3
	cone.cap_top = false
	cone.cap_bottom = false
	for s in SLOTS:
		var mt2 := Mats.make("cx_band", BAND_SHADER, {"a": 0.4})
		_bands.append(_top(_mi(cone, mt2)))
		_band_mats.append(mt2)
	# ---- 静电的电弧
	var bolt := _bolt_mesh()
	var m_arc := Mats.make("cx_arc", ARC_SHADER, {"a": 1.0})
	for i in ARC_N:
		_arcs.append(_top(_mi(bolt, m_arc)))
	# ---- 活体道具箱的罩子、摸到时飞出去的道具图标（和道具箱同一个着色器）
	var bx := BoxMesh.new()
	bx.size = Vector3(1.1, 1.1, 1.1)
	var m_box := Mats.make("item_box", Items.BOX_SHADER)
	_box = _top(_mi(bx, m_box)) as MeshInstance3D
	for i in ICON_N:
		var ic := _top(_mi(bx, m_box))
		ic.set_meta("busy", false)
		_icon_nodes.append(ic)
	# ---- 气泡
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	_bub_mm = _mm(q, BUB_N, true)
	_bub_mi = _mmi(_bub_mm, Mats.make("cx_bubble", BUBBLE_SHADER))
	_bub_pos.resize(BUB_N)
	_bub_vel.resize(BUB_N)
	_bub_age.resize(BUB_N)
	_bub_life.resize(BUB_N)
	_bub_size.resize(BUB_N)
	for k in BUB_N:
		_bub_age[k] = 99.0
		_bub_life[k] = 1.0
	_ghost_reset(-1)

# 电弧：竖直的锯齿带（两条互相垂直的带子），高 1（按两车距离缩放），底在原点
func _bolt_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r := RandomNumberGenerator.new()
	r.seed = 214
	var pts: Array = []
	var x := 0.0
	var z := 0.0
	for i in 13:
		pts.append(Vector3(x, float(i) / 12.0, z))
		x = clampf(x + r.randf_range(-0.04, 0.04), -0.08, 0.08)
		z = clampf(z + r.randf_range(-0.04, 0.04), -0.08, 0.08)
	for axis in [Vector3(1, 0, 0), Vector3(0, 0, 1)]:
		var w: Vector3 = axis * 0.012
		for i in 12:
			var a: Vector3 = pts[i]
			var b: Vector3 = pts[i + 1]
			var va := float(i) / 12.0
			var vb := float(i + 1) / 12.0
			st.set_uv(Vector2(0, va))
			st.add_vertex(a - w)
			st.set_uv(Vector2(1, va))
			st.add_vertex(a + w)
			st.set_uv(Vector2(1, vb))
			st.add_vertex(b + w)
			st.set_uv(Vector2(0, va))
			st.add_vertex(a - w)
			st.set_uv(Vector2(1, vb))
			st.add_vertex(b + w)
			st.set_uv(Vector2(0, vb))
			st.add_vertex(b - w)
	return st.commit()
