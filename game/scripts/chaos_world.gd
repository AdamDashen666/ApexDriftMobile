class_name ChaosWorld
extends Node3D
# 随机效果 51–80（v2.13，规格13 §2 = tools/SPEC_v2.13.md；数值全从 ChaosTable 读）里摆在世界里的东西、它们的判定，
# 和要画在别人车上的部分（所有人都看得到的：警车、UFO、炸弹、连体绳、悬浮的蓝焰、地狱火、分身、跳伞的伞……）。Chaos 的子节点，
# Chaos 在效果生效 / 结束时调 begin / end，每个物理帧调 tick（判定），每帧调 frame（画）。
# - 只判自己的车（规格13 §0“各端只判自己的车”）：别人身上的东西按他的傀儡位置画，判不判别人不影响自己。中招一律
#   Car.hit_guard（护盾 / 无敌星 / 幽灵 / inferno / hover 的免疫）→ Car.strike / item_hit（规格13 §1.1）。
# - 赛道上的摆法所有人一样：EFFECT 的 seed + 三端一样的整数随机数 Lcg（规格13 §2.1，取数顺序见 oil_layout / traffic_layout）；
#   每个人自己的随机（流星、风向、分身的摆动）用 seed + 自己的槽号。位置只看“生效后过了多久”（真实时间），所以各端一致。
# - 节点、材质、网格全在 _ready 里预先建好；车模（路人车、警车、分身）按车型第一次用到时建、之后一直复用。比赛中每帧只改变换、
#   可见性和着色器参数。只画自己车附近的（沿赛道 ±400 米 / 400 米以内），同类的东西用 MultiMesh 一次画完。
# - 瞬间效果的余波（人间大炮的空中制导、道具雨的箱子、爆炸）在效果结束后还会继续一会儿；新效果生效 / clear_all 时全部停掉。

const FAR := 400.0
const PAD_N := 8
const OIL_N := 16
const SEG := 10.0                # 栅栏 / 发光条每段 10 米
const FENCE_SEGS := 52           # 每边最多几段（±250 米）
const TRAIL_PTS := 40            # 光轮尾迹每辆车最多几个点（trail_s / sample）
const FIRE_N := 20
const METEOR_N := 4
const RAIN_N := 10
const SNOW_N := 1400
const SLOTS := 8
const PAINTS3 := [Color(0.42, 0.43, 0.45), Color(0.86, 0.87, 0.88), Color(0.025, 0.025, 0.028)]   # 路人车：灰 / 白 / 黑

# ---- 着色器（局部坐标 lp 算图案，不依赖网格 UV）
# 加速带 / 跳台的地面：三道往前流的 V 形箭头（jump = 1 时更宽、更慢）+ 发亮的边框，会闪
const PAD_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform vec3 col : source_color = vec3(0.15, 1.0, 0.7);
uniform float jump = 0.0;
uniform float a = 1.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float u = lp.x + 0.5;
	float v = lp.z + 0.5;
	float rim = 1.0 - smoothstep(0.0, 0.06, min(min(u, 1.0 - u), min(v, 1.0 - v)));
	float lane = fract(v * 3.0) - 0.5;
	float ch = fract(u * 2.0 - abs(lane) * (1.4 + jump) - TIME * (2.4 - jump * 1.2));
	float arrow = smoothstep(0.30, 0.40, ch) * smoothstep(0.70, 0.60, ch);
	float blink = 0.55 + 0.45 * step(0.5, fract(TIME * 3.0));
	ALBEDO = col * (0.10 + arrow * 1.5 * blink + rim * 0.9) * a;
}
"""
# 跳台的光柱：竖直的发光板，往上流的条纹，越高越淡（QuadMesh：lp.y = 高度方向）
const COLUMN_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform vec3 col : source_color = vec3(1.0, 0.65, 0.12);
uniform float a = 1.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float h = clamp(lp.y + 0.5, 0.0, 1.0);
	float st = 0.6 + 0.4 * sin(lp.x * 40.0 + TIME * 5.0);
	float up = fract(h * 3.0 - TIME * 1.5);
	ALBEDO = col * (1.0 - h) * (0.35 + 0.65 * st) * (0.45 + 0.55 * smoothstep(0.55, 1.0, up)) * a;
}
"""
# 激光栅栏（赛道收窄）/ 护墙发光条（弹球护墙）：三道亮线 + 一层淡光（QuadMesh：lp.x 沿路、lp.y 高度）
const LASER_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform vec3 col : source_color = vec3(1.0, 0.1, 0.08);
uniform float a = 1.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float h = lp.y + 0.5;
	float l = max(max(exp(-abs(h - 0.18) * 55.0), exp(-abs(h - 0.52) * 55.0)), exp(-abs(h - 0.86) * 55.0));
	float fl = 0.85 + 0.15 * sin(TIME * 31.0 + lp.x * 3.0);
	ALBEDO = col * (l * 1.7 + 0.10) * fl * a;
}
"""
# 光轮尾迹（MultiMesh，每段一个竖直的面）：颜色 = 车漆（实例颜色），INSTANCE_CUSTOM.x = 这一段出生的时刻，越老越淡
const TRAIL_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform float now = 0.0;
uniform float life = 2.0;
varying float age;
varying vec3 lp;
void vertex() {
	lp = VERTEX;
	age = now - INSTANCE_CUSTOM.x;
}
void fragment() {
	float k = clamp(1.0 - age / life, 0.0, 1.0);
	float h = lp.y + 0.5;
	float edge = 0.35 + 0.65 * max(smoothstep(0.78, 1.0, h), smoothstep(0.22, 0.0, h));
	ALBEDO = COLOR.rgb * (0.25 + edge * 1.4) * k;
}
"""
# 龙卷风的漏斗：灰褐色、旋转的条带，边缘浓、上下两头淡（CylinderMesh，h0 / hl = 网格的底和高）
const FUNNEL_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_mix;
uniform vec3 col : source_color = vec3(0.45, 0.40, 0.33);
uniform float a = 1.0;
uniform float h0 = -15.0;
uniform float hl = 30.0;
uniform float spd = 7.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float h = clamp((lp.y - h0) / hl, 0.0, 1.0);
	float ang = atan(lp.z, lp.x);
	float sw = 0.5 + 0.5 * sin(ang * 5.0 + h * 14.0 - TIME * spd);
	float sw2 = 0.5 + 0.5 * sin(ang * 9.0 - h * 22.0 - TIME * spd * 1.6);
	float f = 1.0 - abs(dot(NORMAL, VIEW));
	ALBEDO = col * (0.75 + 0.35 * sw);
	ALPHA = clamp((0.22 + 0.55 * sw * sw2 + 0.35 * f) * smoothstep(0.0, 0.08, h) * smoothstep(1.0, 0.86, h), 0.0, 1.0) * a;
}
"""
# 黑洞的吸积环 / 龙卷风的地面尘环：绕中心转的亮带（TorusMesh，局部 xz 平面）
const SWIRL_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform vec3 col : source_color = vec3(0.75, 0.45, 1.0);
uniform float a = 1.0;
uniform float spd = 4.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float ang = atan(lp.z, lp.x);
	float r = length(lp.xz);
	float b = 0.5 + 0.5 * sin(ang * 6.0 - TIME * spd + r * 3.0);
	vec3 c = mix(col, vec3(1.0), 0.45 * b);
	ALBEDO = c * (0.45 + 1.1 * b) * a;
}
"""
# 黑洞本体：纯黑，边上一圈很淡的紫
const HOLE_SHADER := """
shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled;
void fragment() {
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 6.0);
	ALBEDO = vec3(0.22, 0.08, 0.38) * f;
}
"""
# UFO 的光柱：绿色半透明的锥，往下流的光圈（CylinderMesh 高 1）
const BEAM_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform vec3 col : source_color = vec3(0.3, 1.0, 0.45);
uniform float a = 1.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float h = lp.y + 0.5;
	float f = pow(1.0 - abs(dot(NORMAL, VIEW)), 1.5);
	float rings = 0.6 + 0.4 * sin(h * 40.0 + TIME * 6.0);
	ALBEDO = col * (0.10 + 0.55 * f) * rings * a;
}
"""
# 跳伞的伞面：8 瓣红 / 黄 / 蓝（半球）
const CANOPY_SHADER := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float sec = floor((atan(lp.z, lp.x) / 6.2832 + 0.5) * 8.0);
	vec3 c = mod(sec, 2.0) < 0.5 ? vec3(1.0, 0.25, 0.15) : vec3(1.0, 0.9, 0.3);
	if (mod(sec, 4.0) > 2.5) {
		c = vec3(0.2, 0.55, 1.0);
	}
	ALBEDO = c;
	ROUGHNESS = 0.75;
}
"""
# 火：十字交叉的两个面上的火苗（QuadMesh：lp.y 高度、lp.x 横向），越往上越红越淡
const FIRE_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform float a = 1.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float h = clamp(lp.y + 0.5, 0.0, 1.0);
	float w = abs(lp.x) * 2.0;
	float n = sin(lp.x * 13.0 + TIME * 17.0) * 0.12 + sin(lp.x * 7.0 - TIME * 11.0 + lp.y * 9.0) * 0.1;
	float shape = smoothstep(1.0, 0.0, w / max(1.0 - h + n, 0.05));
	vec3 c = mix(vec3(1.0, 0.85, 0.35), vec3(1.0, 0.22, 0.04), h);
	ALBEDO = c * shape * (1.0 - h * 0.8) * 1.6 * a;
}
"""
# 发光圆盘（悬浮的车底蓝光）：PlaneMesh 1×1，中心亮
const DISC_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform vec3 col : source_color = vec3(0.25, 0.6, 1.0);
uniform float a = 1.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float r = length(lp.xz) * 2.0;
	ALBEDO = col * smoothstep(1.0, 0.0, r) * (0.75 + 0.25 * sin(TIME * 9.0)) * a;
}
"""
# 暴风雪的雪花（MultiMesh，CPU 不动它）：每片雪的基准位置在一个盒子里，顶点着色器按风和时间平移、绕镜头取模，再朝向镜头
const SNOW_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_mix;
uniform vec3 center = vec3(0.0);
uniform vec3 wind = vec3(4.0, -2.5, 1.0);
uniform vec3 box = vec3(60.0, 30.0, 60.0);
uniform float a = 1.0;
void vertex() {
	vec3 base = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 p = mod(base + wind * TIME - center + box * 0.5, box) - box * 0.5 + center;
	p.x += sin(TIME * 1.7 + base.y) * 0.4;
	vec3 v = (VIEW_MATRIX * vec4(p, 1.0)).xyz + vec3(VERTEX.xy * 0.11, 0.0);
	POSITION = PROJECTION_MATRIX * vec4(v, 1.0);
}
void fragment() {
	float d = length(UV - 0.5) * 2.0;
	ALBEDO = vec3(0.97, 0.98, 1.0);
	ALPHA = smoothstep(1.0, 0.3, d) * 0.9 * a;
}
"""

# 三端一样的整数随机数（规格13 §2.1）：x0 = 种子 mod 2^31（负数先取正模）；每次 x = (x·1103515245 + 12345) mod 2^31，返回 x / 2^31
class Lcg:
	var x := 0
	func _init(s: int) -> void:
		x = posmod(s, 2147483648)
	func next() -> float:
		x = (x * 1103515245 + 12345) % 2147483648
		return float(x) / 2147483648.0

var ch                           # Chaos（不写类型：两个脚本互相引用）
var id := ""                     # 当前效果（"" = 没有）
var p: Dictionary = {}
var ev: Dictionary = {}
var mine := false
var tgt := -1                    # 一人 / 第一名 / 最后一名类的那个人
var t0 := 0.0                    # 生效时刻（Net.now()，真实时间）
var seed_ := 1
var rng: Lcg = null              # 自己的随机（seed + 自己的槽号）
var stat := {}                   # 测试看（每次 clear 清零）
# ---- 赛道上的摆法
var pads := PackedFloat64Array()        # 加速带 / 跳台的 s
var oil_s := PackedFloat64Array()       # 油田：每一滩的 s / 横向
var oil_lat := PackedFloat64Array()
var oil_cd := {}                        # 滩号 -> 上次中招的时刻
var tf: Array = []                      # 路人车 [{s, lat, model, paint, vis, knock, kt, kv, kspin}]
var _pad_cd := 0.0
var _cd := 0.0                          # 通用冷却（下次能中招的时刻）
var _cache := {}                        # 摆在赛道上的东西的变换（编号 -> Transform3D，第一次画时打射线算）
# ---- 移动的东西
var _tw_s := 0.0                        # 龙卷风 / 黑洞 / 警车的起点（比赛进度，米）
var _tw_phi := 0.0
var _hole := Vector3.INF
var _pol_lat := 0.0
var _pol_p := 0.0                       # 警车的比赛进度（不超过目标的）
var _pol_gone := false
var _pol_flash := 0.0                   # 被逮住的车身红蓝闪到这个时刻
var _pol_end := 0.0                     # 逮住自己后效果在这个时刻结束（和闪烁分开记：_police_frame 闪完会把 _pol_flash 清零，渲染帧先跑到时效果就一直不结束）
var _pol_hit := -1
var _ufo_y0 := 0.0
var _bomb := -1                         # 炸弹在谁车上（-1 = 没有）
var _bomb_end := 0.0                    # 本地倒计时到这个时刻（只是显示，爆不爆听房主的 bomb_boom）
var _bomb_linger := 0.0                 # 效果到时后炸弹画面再留到这个时刻（等房主的 bomb_boom）
var _met: Array = []                    # 流星 [{on, t, land, done, node, warn}]
var _met_next := 0.0
var _trail_t := 0.0
var _tr_pos: Array = []                 # 槽 -> PackedVector3Array（环形，TRAIL_PTS 个）
var _tr_time: Array = []                # 槽 -> PackedFloat64Array（出生时刻，相对 t0）
var _tr_head: PackedInt32Array = PackedInt32Array()
var _tr_n: PackedInt32Array = PackedInt32Array()
var _fire_pos := PackedVector3Array()
var _fire_t := PackedFloat64Array()
var _fire_head := 0
var _fire_next := 0.0
var _chute := 0                         # 跳伞：0 还没开 1 开着 2 落地了（伞飞走）
var _chute_t := 0.0
var _chute_pos := Vector3.ZERO
var _pup_chute := {}                    # 槽 -> 0/1/2（别人的伞按他的车辆记录判）
var _gust_next := 0.0
var _decoy: Array = []                  # 分身术的 4 辆假车（车模池里取的）
var _decoy_per := PackedFloat32Array()
var _decoy_ph := PackedFloat32Array()
# ---- 余波（效果结束后还会继续一会儿）
var _cannon_until := 0.0
var _cannon_air := false
var _rain_until := 0.0
var _rain_box: Array = []               # [{node, from, to, t0, fall}]
# ---- 节点（_ready 里建好）
var _pad_boost: Array = []
var _pad_jump: Array = []
var _oil: Array = []
var _fence: MultiMesh
var _fence_mi: MultiMeshInstance3D
var _fence_mat: ShaderMaterial
var _trail: MultiMesh
var _trail_mi: MultiMeshInstance3D
var _trail_mat: ShaderMaterial
var _tw: Node3D
var _tw_mats: Array = []
var _hole_n: Node3D
var _hole_ring: MeshInstance3D
var _hole_ring2: MeshInstance3D
var _ufo: Node3D
var _ufo_beam: MeshInstance3D
var _ufo_ring: MeshInstance3D
var _bomb_n: Node3D
var _bomb_glow: ShaderMaterial
var _rope: MeshInstance3D
var _fires: Array = []
var _body_fire: Node3D
var _body_light: OmniLight3D
var _hov: Array = []                    # 槽 -> 悬浮的一套（车底蓝光 + 四角蓝焰）
var _canopy: Node3D
var _pup_canopy: Array = []             # 别人的伞（每个槽一顶）
var _snow: MultiMeshInstance3D
var _snow_mat: ShaderMaterial
var _rain_nodes: Array = []
var _pol: Dictionary = {}               # 警车（车模池里取的）+ 灯条 + 两盏灯
var _pol_bar: Array = []
var _pol_light: Array = []
var _met_nodes: Array = []
var _warn_nodes: Array = []
var _cv := {}                           # 车型 id -> [{root, mats, body, pivots, wheels, busy, info}]（路人车 / 警车 / 分身）

func _ready() -> void:
	_build()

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

# 竞速图的赛道（自由驾驶 / 没有赛道返回 null）
func _track() -> Track:
	var w := _world()
	if w == null or w.track == null or w.track.length <= 0.0:
		return null
	if bool(ch.main.free_map()):
		return null
	return w.track

# 路面半宽（规格14 §1.1：原来的“护墙半宽”，三端统一 8.95，只给摆放用）
func _hw() -> float:
	return Track.ROAD_HW

# 自己在竞速模式（有门）里：进度是路线米（规格14 §1.5），按 Checkpoints 换算样条位置；否则 null
func _race() -> RaceGates:
	var m: Node = ch.main
	var sc: Score = m.get("score") if m != null else null
	return sc.race if sc != null and sc.race.on else null

# 进度（米）→ 本端样条位置（规格14 §1.11）：竞速（有门）按门换算；否则照旧按样条长取模
func _prog_s(prog: float) -> float:
	var tr := _track()
	if tr == null:
		return prog
	if _race() != null and tr.cp != null:
		return tr.cp.prog_to_s(prog)
	return fposmod(prog, tr.length)

# 自己沿赛道的位置（“只画沿赛道 ±400 m 内的”用）：车在路附近（离中线 20 m 内）用离车最近的样条点；竞速里开到路外（抄近路，
# 最近样条点会在路段间跳）按自己的进度换算的样条位置（规格14 §1.11）。门少、段长时进度换算的位置和车实际在哪差得远，在路上时用最近点更准（只影响画什么）
func _my_s(tr: Track) -> float:
	tr.query(_car().global_position, _car().hint)
	if absf(tr.q_lat) <= RaceGates.NEAR_ROAD_M or _race() == null or tr.cp == null:
		return tr.q_s
	return tr.cp.prog_to_s(_prog(_me()))

# 赛道机关的摆放点落进 no_place 区间就顺延到区间末端 + 5 m（规格14 §1.11；本端样条米）
func _placed(ss: float) -> float:
	var tr := _track()
	return tr.cp.place_s(ss) if tr != null and tr.cp != null else ss

func _now() -> float:
	return Net.now()

func _age() -> float:
	return Net.now() - t0

func _f(k: String, d := 0.0) -> float:
	return float(p.get(k, d))

# 往下打射线找地面（打不到返回 p.y）
func _gy(pos: Vector3, above := 6.0, below := 30.0) -> float:
	var q := PhysicsRayQueryParameters3D.create(pos + Vector3(0, above, 0), pos - Vector3(0, below, 0), 1)
	var h := get_world_3d().direct_space_state.intersect_ray(q)
	return (h["position"] as Vector3).y if not h.is_empty() else pos.y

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

# 某个槽的比赛进度（米，含圈数）：自己按 Score，别人按最近一条车辆记录（没有返回 -INF）
func _prog(s: int) -> float:
	if s == _me():
		var sc: Score = ch.main.get("score")
		var tr := _track()
		return sc.progress_m(tr) if sc != null and tr != null else 0.0
	var r: Dictionary = ch._last_rec(s)
	if r.is_empty():
		return -INF
	return float(r.get("dist", 0.0))

# 赛道切线（水平单位向量）
static func _tan(tr: Track, s: float) -> Vector3:
	var d := tr.point(s + 2.0, 0.0) - tr.point(s - 2.0, 0.0)
	d.y = 0.0
	return d.normalized() if d.length() > 0.01 else Vector3.RIGHT

# 两个赛道位置的差（a − b，按圈取最近的那个方向）
static func _ds(a: float, b: float, L: float) -> float:
	return fposmod(a - b + L * 0.5, L) - L * 0.5

func _all_slots() -> Array:
	var out: Array = [_me()]
	for s in _pups():
		if int(s) != _me():
			out.append(int(s))
	return out

func _paint_of(s: int) -> Color:
	var idx := -1
	if s == _me():
		idx = _car().paint_i
	else:
		var pups := _pups()
		if pups.has(s):
			idx = (pups[s] as Puppet).paint
	if idx < 0 or idx >= GameData.PAINTS.size():
		return Color(0.2, 1.0, 1.0)
	var pc: Color = GameData.PAINTS[idx][1]
	return pc.linear_to_srgb() if pc.get_luminance() > 0.02 else Color(0.2, 1.0, 1.0)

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

func _st(k: String, add := 1) -> void:
	stat[k] = int(stat.get(k, 0)) + add

func _stf(k: String, v: float) -> void:
	stat[k] = maxf(float(stat.get(k, -1e9)), v)

# ------------------------------------------------------------------ 赛道上的摆法（三端一样，规格13 §2.1；Python 参考端 apex_lan_peer.py 的 layout 同一个算法）
# 加速带：从 s0 = seed mod spacing 起每 spacing 米一条，整圈都有
static func boost_layout(sd: int, L: float, pp: Dictionary) -> PackedFloat64Array:
	var sp := float(pp["spacing"])
	var s0 := fposmod(float(sd), sp)
	var out := PackedFloat64Array()
	var k := 0
	while s0 + float(k) * sp < L:
		out.append(s0 + float(k) * sp)
		k += 1
	return out

# 跳台：候选 s = (seed mod spacing) + offset + k·spacing，只留后面 straight_len 米内弯道半径都 > straight_r 的（按赛道采样点的曲率）
static func jump_layout(sd: int, tr: Track, pp: Dictionary) -> PackedFloat64Array:
	var sp := float(pp["spacing"])
	var base := fposmod(float(sd), sp) + float(pp["offset"])
	var kmax := 1.0 / float(pp["straight_r"])
	var sl := float(pp["straight_len"])
	var out := PackedFloat64Array()
	var k := 0
	while base + float(k) * sp < tr.length:
		var s := base + float(k) * sp
		if _straight_ok(tr, s, sl, kmax):
			out.append(s)
		k += 1
	return out

static func _straight_ok(tr: Track, s: float, sl: float, kmax: float) -> bool:
	var i := _sample_at(tr, s)
	var walked := 0.0
	var n := 0
	while walked <= sl and n < tr.n:
		if absf(tr.k[i]) >= kmax:
			return false
		var j := (i + 1) % tr.n
		var d := tr.s[j] - tr.s[i]
		if d < 0.0:
			d += tr.length
		walked += d
		i = j
		n += 1
	return true

# 第一个 s ≥ 给定值的采样点（超过最后一个就回到 0）
static func _sample_at(tr: Track, s: float) -> int:
	if s > tr.s[tr.n - 1]:
		return 0
	var lo := 0
	var hi := tr.n - 1
	while lo < hi:
		var mid := (lo + hi) >> 1
		if tr.s[mid] < s:
			lo = mid + 1
		else:
			hi = mid
	return lo

# 油田：第 k 排在 s = (seed mod spacing) + k·spacing（整圈），横向 = (r·2 − 1) × (hw − edge)，r 按排号从 rng(seed) 依次取（每排一个数）。
# 每 double_every 排里最后一排（k mod double_every = double_every − 1）放两滩：第二滩横向 = −第一滩；两者差 < 5 米时，
# 第二滩改成“第一滩往中线方向挪 5 米”（第一滩 ≥ 0 往负方向，< 0 往正方向），收在 ±(hw − edge) 内，不再取数。返回 [[s, 第一滩, (第二滩)], ...]
static func oil_layout(sd: int, L: float, hw: float, pp: Dictionary) -> Array:
	var sp := float(pp["spacing"])
	var de := int(pp["double_every"])
	var lim := hw - float(pp["edge"])
	var r := Lcg.new(sd)
	var s0 := fposmod(float(sd), sp)
	var rows: Array = []
	var k := 0
	while s0 + float(k) * sp < L:
		var a := (r.next() * 2.0 - 1.0) * lim
		var row: Array = [s0 + float(k) * sp, a]
		if de > 0 and k % de == de - 1:
			var b := -a
			if absf(b - a) < 5.0:
				b = clampf(a + (-5.0 if a >= 0.0 else 5.0), -lim, lim)
			row.append(b)
		rows.append(row)
		k += 1
	return rows

# 早高峰：n = clamp(round(赛道长 / per_m), min, max)（round = 四舍五入，.5 进位）；第 i 辆依次从 rng(seed) 取 4 个数：
# 起点抖动 j、车道 floor(r·3)（3 按 2）、车模 floor(r·7)（GameData.cars 的顺序）、漆色 floor(r·3)（灰 / 白 / 黑）；
# s_i = (seed mod 1000) + i·赛道长 / n + (j − 0.5)·40，横向 = lanes[车道] × hw
static func traffic_layout(sd: int, L: float, hw: float, pp: Dictionary) -> Array:
	var n := clampi(roundi(L / float(pp["per_m"])), int(pp["min"]), int(pp["max"]))
	var lanes: Array = pp["lanes"]
	var r := Lcg.new(sd)
	var out: Array = []
	for i in n:
		var j := r.next()
		var ln := mini(floori(r.next() * 3.0), 2)
		var md := mini(floori(r.next() * 7.0), 6)
		var pt := mini(floori(r.next() * 3.0), 2)
		var s := fposmod(float(sd), 1000.0) + float(i) * L / float(n) + (j - 0.5) * 40.0
		out.append({"s": s, "lat": float(lanes[ln]) * hw, "lane": ln, "model": md, "paint": pt})
	return out

# 龙卷风的 φ：rng(seed) 的第一个数 × 2π
static func tornado_phi(sd: int) -> float:
	return Lcg.new(sd).next() * TAU

# ------------------------------------------------------------------ 生效 / 结束
func begin(eid: String, e: Dictionary) -> void:
	_stop_all()
	id = eid
	ev = e
	p = ch.cur_p
	mine = bool(ch.mine)
	var tov: Array = ch.to
	tgt = int(tov[0]) if not tov.is_empty() else -1
	t0 = _now()
	seed_ = int(e.get("seed", 1))
	rng = Lcg.new(seed_ + _me())
	_cache.clear()
	_cd = 0.0
	_pad_cd = 0.0
	var car := _car()
	var tr := _track()
	match id:
		"boost_pads":
			if tr != null:
				pads = boost_layout(seed_, tr.length, p)
				for i in pads.size():
					pads[i] = _placed(pads[i])
		"jump_pads":
			if tr != null:
				pads = jump_layout(seed_, tr, p)
				for i in pads.size():
					pads[i] = _placed(pads[i])
		"oil_field":
			oil_s.clear()
			oil_lat.clear()
			oil_cd.clear()
			if tr != null:
				for row in oil_layout(seed_, tr.length, _hw(), p):
					var rw: Array = row
					for j in range(1, rw.size()):
						oil_s.append(_placed(float(rw[0])))
						oil_lat.append(float(rw[j]))
		"traffic":
			tf.clear()
			if tr != null:
				for c in traffic_layout(seed_, tr.length, _hw(), p):
					var d: Dictionary = c
					d["s"] = _placed(float(d["s"]))
					d["vis"] = {}
					d["knock"] = false
					d["kt"] = 0.0
					d["kv"] = Vector3.ZERO
					d["kspin"] = 0.0
					d["kp"] = Vector3.ZERO
					tf.append(d)
				# 车模池：每种车型先建 3 辆（同时最多看到五六辆），之后复用
				for m in GameData.cars.size():
					_cv_prewarm(String(GameData.cars[m]["id"]), 3)
		"narrow":
			if mine and tr != null:
				car.cx_fence = maxf(_f("min_half", 3.5), _f("half", 0.45) * _hw())
				tr.query(car.global_position, car.hint)
				car.cx_fence_in = absf(tr.q_lat) <= car.cx_fence
				stat["fence0"] = car.cx_fence_hits
		"pinball":
			if mine:
				car.cx_pinball = _f("restitution", 0.9)
				stat["bounce0"] = car.cx_bounces
		"tornado":
			# EFFECT 的 s = 第一名进度 + ahead（规格14 §1.11：路线米，换算到本端样条上），之后沿样条跑
			_tw_s = _placed(_prog_s(float(e.get("s", _prog(_me()) + _f("ahead", 320.0)))))
			_tw_phi = tornado_phi(seed_)
		"black_hole":
			_tw_s = _placed(_prog_s(float(e.get("s", _prog(_me()) + _f("ahead", 260.0)))))
			_hole = Vector3.INF
			if tr != null:
				var hp := tr.point(fposmod(_tw_s, tr.length), 0.0)
				hp.y = _gy(hp, 8.0, 40.0) + _f("height", 3.5)
				_hole = hp
		"meteor":
			_met_next = t0 + _f("first", 0.5)
		"light_trails":
			_trail_reset()
		"police":
			_tw_s = float(e.get("s", _prog(tgt) - _f("behind", 220.0)))
			_pol_p = _tw_s
			_pol_gone = false
			_pol_flash = 0.0
			_pol_end = 0.0
			_pol_hit = -1
			_pol_lat = 0.0                   # 起始横向 0（规格13 §2.2 #61）
			_pol = _cv_take("HeroCar")
			_pol_paint(_pol)
		"ufo":
			# 飞碟高度从生效时车下的地面量
			var ux := _xf(tgt)
			_ufo_y0 = _gy(ux.origin, 2.0, 30.0) if ux.origin.is_finite() else 0.0
			if mine:
				car.cx_no_input = true
				car.cx_hdecay = 8.0
		"bomb":
			_bomb = tgt
			_bomb_end = t0 + float(ch.cur_dur)
		"cannon":
			_cannon_fire()
		"parachute":
			_chute = 0
			_chute_t = 0.0
			_pup_chute.clear()
			if mine:
				_chute_jump()
		"sideways":
			if mine:
				car.cx_side = _f("angle", 40.0)
				car.cx_side_range = _f("range", 15.0)
				car.cx_side_kmh = _f("min_kmh", 45.0)
		"hover":
			if mine:
				car.cx_grip_lat = _f("grip_lat", 0.45)
				car.cx_top = _f("top", 1.2)
				car.cx_acc = _f("acc", 1.2)
				car.cx_ground_immune = bool(p.get("ground_immune", true))
		"monster":
			if mine:
				car.cx_top = _f("top", 1.1)
		"decoys":
			_decoys_begin()
		"inferno":
			_fire_head = 0
			_fire_pos.resize(FIRE_N)
			_fire_t.resize(FIRE_N)
			for i in FIRE_N:
				_fire_t[i] = -1e9
			_fire_next = t0
			if mine:
				car.cx_top = _f("top", 1.3)
				car.cx_acc = _f("acc", 1.6)
				car.cx_immune = bool(p.get("immune", true))
		"item_rain":
			_rain_start()
		"blizzard":
			_gust_next = t0 + lerpf(_f("gust_every_min", 2.0), _f("gust_every_max", 3.0), rng.next())

# 当前效果结束（到时 / 被新效果顶掉）：节点收起；余波（人间大炮的制导、道具雨的箱子）接着走完
func end() -> void:
	if id == "":
		return
	# 炸弹：本地 20 秒到了还没收到 bomb_boom，画面再留 1.5 秒等它（爆不爆听房主的）
	var keep := _bomb if id == "bomb" else -1
	_hide_effect()
	if keep >= 0:
		_bomb = keep
		_bomb_linger = _now() + 1.5
	id = ""
	ev = {}
	tgt = -1

# 全部停掉（clear_all、新效果生效）：连余波一起
func clear() -> void:
	end()
	_stop_all()
	stat.clear()

func _stop_all() -> void:
	_cannon_until = 0.0
	_cannon_air = false
	_bomb_linger = 0.0
	_bomb = -1
	_bomb_n.visible = false
	_rain_until = 0.0
	for b in _rain_box:
		(b["node"] as Node3D).visible = false
	_rain_box.clear()
	if id != "":
		_hide_effect()

# 这一个效果的节点全部收起、借来的车模还回去
func _hide_effect() -> void:
	for n in _pad_boost:
		(n as Node3D).visible = false
	for n in _pad_jump:
		(n as Node3D).visible = false
	for n in _oil:
		(n as Node3D).visible = false
	_fence_mi.visible = false
	_trail_mi.visible = false
	_tw.visible = false
	_hole_n.visible = false
	_ufo.visible = false
	_bomb_n.visible = false
	_rope.visible = false
	for n in _fires:
		(n as Node3D).visible = false
	_body_fire.visible = false
	_body_light.visible = false
	for st in _hov:
		(st as Node3D).visible = false
	_canopy.visible = false
	for c in _pup_canopy:
		(c as Node3D).visible = false
	_snow.visible = false
	for m in _met:
		(m["node"] as Node3D).visible = false
		(m["warn"] as Node3D).visible = false
	_met.clear()
	for c in tf:
		var v: Dictionary = c["vis"]
		if not v.is_empty():
			_cv_release(v)
	tf.clear()
	if not _pol.is_empty():
		_cv_release(_pol)
		_pol = {}
	for l in _pol_light:
		(l as OmniLight3D).visible = false
	for b in _pol_bar:
		(b as Node3D).visible = false
	for d in _decoy:
		_cv_release(d)
	_decoy.clear()
	_bomb = -1
	pads = PackedFloat64Array()
	oil_s.clear()
	oil_lat.clear()
	_chute = 0

# 内部效果（房主发的，规格13 §2.2 #63）：bomb_pass 换持有者（to 空 = 没人可传、拆除），bomb_boom 炸。
# 不改“当前效果”的倒计时和横幅，只更新持有者；客户端只在收到 bomb_boom 时才爆（本地倒计时只是显示）
func internal(e: Dictionary) -> void:
	var eid := String(e.get("id", ""))
	var tov: Array = []
	for x in e.get("to", []):
		if x is float or x is int:
			tov.append(int(x))
	var who := int(tov[0]) if not tov.is_empty() else -1
	if eid == "bomb_pass":
		_st("pass")
		if who < 0:
			_bomb = -1
			ch._note("炸弹拆除了")
			if id == "bomb":
				ch.cur_end = Time.get_ticks_msec()
			return
		_bomb = who
		_bomb_end = _now() + maxf(0.0, float(e.get("dur", 0.0)))
		if id != "bomb":
			return
		if who == _me():
			ch._note("炸弹传到你车上了！")
		else:
			ch._note("炸弹传给了 %s" % ch._who(who))
	elif eid == "bomb_boom":
		_st("boom")
		var bp := ChaosTable.find("bomb_boom")["p"] as Dictionary
		var x := _xf(who)
		if x.origin.is_finite():
			var fxn := _fx()
			if fxn != null:
				fxn.explode(x.origin + Vector3(0, 1.2, 0), Color(1.0, 0.5, 0.1))
				fxn.flash(x.origin + Vector3(0, 1.0, 0), Color(1.0, 0.6, 0.2), 9.0, 0.6)
			ch._ring_at(x.origin, 18.0, Color(1.0, 0.55, 0.15))
			for i in 8:
				_puff(x.origin + Vector3(randf_range(-2, 2), randf_range(0.5, 2.5), randf_range(-2, 2)), Vector3(randf_range(-3, 3), randf_range(2, 5), randf_range(-3, 3)), 2.2, 1.8, 0.6)
			_sfx("SFX_Impact_Heavy", 0.0, 0.6)
			_sfx("SFX_Exhaust_Pop_02", -2.0, 0.5)
		_bomb = -1
		_bomb_linger = 0.0
		_bomb_n.visible = false
		if who == _me():
			# 持有者：先速度 × speed_mul，再竖直设 vy，加一个随机水平方向 side m/s，横摆 yaw，no_throttle 秒，bit2。护盾挡不住
			var car := _car()
			var a := randf() * TAU
			car.strike(float(bp["speed_mul"]), float(bp["vy"]), float(bp["yaw"]), float(bp["no_throttle"]), Vector3(cos(a), 0.0, sin(a)) * float(bp["side"]))
			ch._note("炸弹爆炸了！")
			var cam: Variant = ch.cam
			if cam is Cam:
				(cam as Cam).kick(1.0)

# ------------------------------------------------------------------ 每个物理帧：判定（只判自己的车）
func tick(dt: float) -> void:
	var car := _car()
	if car == null:
		return
	var now := _now()
	_cannon_tick(now, dt)
	if id == "":
		return
	var tr := _track()
	var lock: bool = car.locked
	match id:
		"boost_pads", "jump_pads":
			if mine and tr != null and not lock and car.grounded >= 2 and now >= _pad_cd and not pads.is_empty():
				tr.query(car.global_position, car.hint)
				if absf(tr.q_lat) < _hw():
					var half := _f("pad_len", 6.0) * 0.5
					for s in pads:
						if absf(_ds(tr.q_s, s, tr.length)) < half:
							_pad_hit(tr)
							break
		"oil_field":
			if mine and not lock and tr != null:
				_oil_tick(tr, now)
		"traffic":
			if mine and not lock and tr != null:
				_traffic_tick(tr, now)
		"narrow":
			if mine and car.cx_fence_hits != int(stat.get("fence0", 0)):
				_st("fence", car.cx_fence_hits - int(stat.get("fence0", 0)))
				stat["fence0"] = car.cx_fence_hits
				var fxn := _fx()
				if fxn != null:
					fxn.sparks_burst(car.global_position + Vector3(0, 0.5, 0), 22, Color(1.0, 0.3, 0.2))
				_sfx("SFX_Impact_Graze", -4.0, 1.35)
		"pinball":
			if mine and car.cx_bounces != int(stat.get("bounce0", 0)):
				_st("bounce", car.cx_bounces - int(stat.get("bounce0", 0)))
				stat["bounce0"] = car.cx_bounces
				var fxn2 := _fx()
				if fxn2 != null:
					fxn2.sparks_burst(car.cx_bounce_at + Vector3(0, 0.6, 0), 26, Color(1.0, 0.35, 0.85))
				_sfx("SFX_Impact_Graze", -2.0, 1.8)
		"tornado":
			if mine and tr != null:
				_tornado_tick(tr, now)
		"black_hole":
			if mine and _hole.is_finite():
				_hole_tick(now)
		"meteor":
			if mine:
				_meteor_tick(now)
		"light_trails":
			_trail_tick(now)
		"police":
			if tr != null:
				_police_tick(tr, now, dt)
		"ufo":
			if mine:
				_ufo_tick(now)
		"tether":
			if mine and tr != null:
				_tether_tick(tr)
		"monster":
			if not mine and not lock and now >= _cd:
				_monster_tick(now)
		"inferno":
			_inferno_tick(now)
		"parachute":
			if mine:
				_chute_tick(now, dt)
		"sideways":
			if mine:
				_stf("beta_max", absf(car.beta) if car.kmh > _f("min_kmh", 45.0) and car.grounded >= 2 else 0.0)
		"hover":
			if mine:
				_stf("beta_max", absf(car.beta) if car.kmh > 10.0 else 0.0)
		"blizzard":
			if mine and now >= _gust_next and not lock:
				_gust_next = now + lerpf(_f("gust_every_min", 2.0), _f("gust_every_max", 3.0), rng.next())
				var ga := rng.next() * TAU
				car.chaos_kick(Vector3(cos(ga), 0.0, sin(ga)) * _f("gust_v", 3.0))
				_st("gust")
				var cam: Variant = ch.cam
				if cam is Cam:
					(cam as Cam).kick(0.45)

# 加速带：沿赛道切线加 boost m/s，水平车速最高到极速 × cap_top（本来就更快的不减）；跳台：竖直速度设成至少 vy，水平不变
func _pad_hit(tr: Track) -> void:
	var car := _car()
	var v := car.linear_velocity
	if id == "boost_pads":
		_pad_cd = _now() + _f("cooldown", 1.0)
		var t := Vector3(tr.q_dir.x, 0.0, tr.q_dir.y).normalized()
		var h := Vector3(v.x, 0.0, v.z)
		var cap := maxf(float(car.info.get("top", 360.0)) * _f("cap_top", 1.45) / 3.6, h.length())
		var h2 := h + t * _f("boost", 16.0)
		if h2.length() > cap:
			h2 = h2.normalized() * cap
		car.chaos_set_vel(Vector3(h2.x, v.y, h2.z))
		_st("boost")
		_sfx("SFX_Turbo_BOV_01", -2.0, 1.7)
		ch.flame_burst(_me(), 0.6)
		ch.fov_kick(14.0)
	else:
		_pad_cd = _now() + _f("cooldown", 1.5)
		car.chaos_set_vel(Vector3(v.x, maxf(v.y, _f("vy", 9.0)), v.z))
		_st("jump")
		_sfx("SFX_UI_ComboUp", -3.0, 0.55)

# 油田：每滩和道具油渍一样（半径、外观、中招 item_hit oil），不会被吃掉；同一滩对同一个人 cooldown 秒一次
func _oil_tick(tr: Track, now: float) -> void:
	var car := _car()
	var cp := car.global_position
	tr.query(cp, car.hint)
	var r := _f("radius", 2.6)
	for i in oil_s.size():
		if absf(_ds(tr.q_s, oil_s[i], tr.length)) > r + 3.0:
			continue
		var op := _oil_pos(i, tr)
		var dv := Vector3(cp.x - op.x, 0.0, cp.z - op.z)
		if dv.length() >= r or absf(cp.y - op.y) > 2.5:
			continue
		if now - float(oil_cd.get(i, -1e9)) < _f("cooldown", 2.0):
			continue
		oil_cd[i] = now
		var right := car.global_transform.basis.z
		var side := 1.0 if dv.dot(Vector3(right.x, 0.0, right.z)) >= 0.0 else -1.0
		if car.item_hit(String(p.get("item_hit", "oil")), side):
			_st("oil")
			ch._note("压上了油！")
		else:
			_st("oil_block")
			ch._note("护盾挡下了油" if car.last_guard == Car.GUARD_SHIELD else "免疫：油田无效")

func _oil_pos(i: int, tr: Track) -> Vector3:
	var key := 1000 + i
	if _cache.has(key):
		return (_cache[key] as Transform3D).origin
	var pt := tr.point(oil_s[i], oil_lat[i])
	pt.y = _gy(pt, 4.0, 12.0)
	_cache[key] = Transform3D(Basis(Vector3.UP, float(i) * 2.3), pt)
	return pt

# 路人车：位置只看生效后过了多久；追尾 = 在路人车的坐标系里纵向差 < hit_long、横向差 < hit_lat、接近速度 > close_v
func _traffic_tick(tr: Track, now: float) -> void:
	var car := _car()
	tr.query(car.global_position, car.hint)
	var L := tr.length
	var age := now - t0
	var spd := _f("speed", 20.0)
	var t3 := Vector3(tr.q_dir.x, 0.0, tr.q_dir.y).normalized()
	var v_along := car.linear_velocity.dot(t3)
	for c in tf:
		if bool(c["knock"]):
			continue
		var si := fposmod(float(c["s"]) + spd * age, L)
		var dl := _ds(tr.q_s, si, L)
		if absf(dl) >= _f("hit_long", 3.2) or absf(tr.q_lat - float(c["lat"])) >= _f("hit_lat", 1.5):
			continue
		var closing := -signf(dl) * (v_along - spd)
		if closing <= _f("close_v", 3.0) or now < _cd:
			continue
		_cd = now + _f("cooldown", 1.0)
		# 撞的人自己的画面里路人车被撞飞、打转、淡出（别人那边照常开）
		c["knock"] = true
		c["kt"] = now
		c["kp"] = tr.point(si, float(c["lat"]))
		var hv := Vector3(car.linear_velocity.x, 0.0, car.linear_velocity.z)
		c["kv"] = hv * 0.8 + Vector3(0, 7.0, 0) + t3 * 4.0
		c["kspin"] = randf_range(-6.0, 6.0)
		if car.bag_t > 0.0:
			# v2.14 安全气囊（规格14 §8.2 35）：追尾不中招，只被弹开（朝路人车的那部分速度按气囊的 0.35 反弹）
			car.chaos_kick(t3 * (signf(dl) * closing * (1.0 + car.bag_rest)))
			_st("traffic_bag")
		elif car.hit_guard(false) == Car.GUARD_HIT:
			car.strike(_f("speed_mul", 0.35), _f("vy", 3.0), 0.0, _f("no_throttle", 0.8))
			_st("traffic")
			ch._note("追尾了路人车！")
		else:
			_st("traffic_block")
			ch._note("护盾挡下了追尾" if car.last_guard == Car.GUARD_SHIELD else "免疫：撞车无效")
		_sfx("SFX_Impact_Heavy", -2.0, 1.0)
		break

# 龙卷风：离漏斗轴水平 d < pull_r：往轴心加速 pull·(1 − d/pull_r)、车身逆时针转 spin·(1 − d/pull_r)；
# d < core_r：竖直速度设成 vy，水平速度 = 绕轴切向 swirl m/s + 原速度 × speed_mul（cooldown 秒一次）
func _tornado_pos(tr: Track, now: float) -> Vector3:
	var age := now - t0
	var s := _tw_s + _f("speed", -16.0) * age
	var lat := _f("sway", 0.5) * _hw() * sin(TAU * age / maxf(_f("period", 6.0), 0.1) + _tw_phi)
	return tr.point(fposmod(s, tr.length), lat)

func _tornado_tick(tr: Track, now: float) -> void:
	var car := _car()
	var ax := _tornado_pos(tr, now)
	var rel := car.global_position - ax
	rel.y = 0.0
	var d := rel.length()
	var pr := _f("pull_r", 26.0)
	if d < pr and not car.locked:
		var k := 1.0 - d / pr
		car.cx_acc_v = -rel.normalized() * _f("pull", 9.0) * k if d > 0.5 else Vector3.ZERO
		car.cx_spin_add = _f("spin", 1.2) * k
		_stf("pull_max", _f("pull", 9.0) * k)
	else:
		car.cx_acc_v = Vector3.ZERO
		car.cx_spin_add = 0.0
	if d < _f("core_r", 7.0) and now >= _cd and not car.locked:
		_cd = now + _f("cooldown", 2.5)
		var tg := Vector3(rel.z, 0.0, -rel.x).normalized() if d > 0.3 else car.global_transform.basis.z
		var v := car.linear_velocity
		var h := Vector3(v.x, 0.0, v.z) * _f("speed_mul", 0.5) + tg * _f("swirl", 10.0)
		car.chaos_set_vel(Vector3(h.x, _f("vy", 13.0), h.z))
		_st("lift")
		ch._note("被龙卷风卷起来了！")

# 黑洞：d < pull_r 往它加速 pull·(1 − d/pull_r)；d < eat_r：白闪，沿赛道往回 back 米（保持横向偏移），速度留 keep_speed（cooldown 秒一次）
func _hole_tick(now: float) -> void:
	var car := _car()
	var rel := _hole - car.global_position
	rel.y = 0.0
	var d := rel.length()
	var pr := _f("pull_r", 70.0)
	if d < pr and d > 0.5 and not car.locked:
		car.cx_acc_v = rel.normalized() * _f("pull", 12.0) * (1.0 - d / pr)
		_stf("pull_max", _f("pull", 12.0) * (1.0 - d / pr))
	else:
		car.cx_acc_v = Vector3.ZERO
	if d < _f("eat_r", 6.0) and now >= _cd and not car.locked:
		_cd = now + _f("cooldown", 3.0)
		car.cx_acc_v = Vector3.ZERO
		ch.flash(1.0)
		ch.tp_back_keep_lat(_f("back", 120.0), _f("keep_speed", 0.4))
		_st("eat")
		ch._note("被黑洞吞了，倒回 %d 米" % int(_f("back", 120.0)))

# 流星雨：生效后 first 秒起每 every 秒一颗，只生成、只判自己的；落点 = 自己的位置 + 水平速度 × lead_s + 随机偏移（≤ scatter）
func _meteor_tick(now: float) -> void:
	var car := _car()
	if now >= _met_next and not car.locked:
		_met_next += _f("every", 1.1)
		var slot := -1
		for i in _met.size():
			if not bool(_met[i]["on"]):
				slot = i
		if slot < 0 and _met.size() < METEOR_N:
			_met.append({"on": false, "t": 0.0, "land": Vector3.ZERO, "done": false, "node": _met_nodes[_met.size()], "warn": _warn_nodes[_met.size()], "puff": 0.0})
			slot = _met.size() - 1
		if slot >= 0:
			var v := car.linear_velocity
			var a := rng.next() * TAU
			var rr := sqrt(rng.next()) * _f("scatter", 9.0)
			var lp := car.global_position + Vector3(v.x, 0.0, v.z) * _f("lead_s", 1.6) + Vector3(cos(a), 0.0, sin(a)) * rr
			lp.y = _gy(lp, 20.0, 60.0)
			var m: Dictionary = _met[slot]
			m["on"] = true
			m["t"] = now
			m["land"] = lp
			m["done"] = false
			_st("meteor")
	for m in _met:
		if not bool(m["on"]) or bool(m["done"]):
			continue
		if now - float(m["t"]) < _f("fall_s", 1.6):
			continue
		m["done"] = true
		m["on"] = false
		(m["node"] as Node3D).visible = false
		(m["warn"] as Node3D).visible = false
		var lp2: Vector3 = m["land"]
		var fxn := _fx()
		if fxn != null:
			fxn.explode(lp2 + Vector3(0, 0.8, 0), Color(1.0, 0.45, 0.1))
		ch._ring_at(lp2, _f("hit_r", 5.5) * 1.8, Color(1.0, 0.45, 0.1))
		_sfx("SFX_Impact_Heavy", -3.0, 0.7)
		var cam: Variant = ch.cam
		if cam is Cam:
			(cam as Cam).kick(0.6)
		var rel := car.global_position - lp2
		if Vector2(rel.x, rel.z).length() < _f("hit_r", 5.5) and absf(rel.y) < 6.0 and not car.locked:
			if car.hit_guard(false) == Car.GUARD_HIT:
				car.strike(_f("speed_mul", 0.55), _f("vy", 9.0), _f("yaw", 1.6), 0.0)
				car.hit_t = maxf(car.hit_t, _f("hit_s", 1.0))
				_st("meteor_hit")
				ch._note("被流星砸中！")
			else:
				_st("meteor_block")

# 光轮尾迹：每辆在赛的车身后拖一道墙（最近 trail_s 秒的位置，每 sample 秒一个点）；自己车中心离别人尾迹的某一段水平 < hit_r、
# 高差 < 2 米、那一段已经存在 ≥ min_age 秒 → 中招（speed_mul、yaw 像油渍那样衰减、no_throttle），cooldown 秒一次；自己的不伤自己
func _trail_reset() -> void:
	_trail_t = 0.0
	for s in SLOTS:
		_tr_n[s] = 0
		_tr_head[s] = 0

func _trail_tick(now: float) -> void:
	var age := now - t0
	if age >= _trail_t:
		_trail_t = age + _f("sample", 0.05)
		for s in _all_slots():
			if s < 0 or s >= SLOTS:
				continue
			var x := _xf(s)
			if not x.origin.is_finite():
				continue
			var pos: PackedVector3Array = _tr_pos[s]
			var tt: PackedFloat64Array = _tr_time[s]
			var h := _tr_head[s]
			pos[h] = x.origin
			tt[h] = age
			_tr_pos[s] = pos
			_tr_time[s] = tt
			_tr_head[s] = (h + 1) % TRAIL_PTS
			_tr_n[s] = mini(_tr_n[s] + 1, TRAIL_PTS)
			_trail_seg(s, h)
	if not mine or now < _cd:
		return
	var car := _car()
	if car.locked:
		return
	var cp := car.global_position
	var hr := _f("hit_r", 0.9)
	var gap := _f("gap_m", 15.0)
	var min_age := _f("min_age", 0.25)
	var life := _f("trail_s", 2.0)
	for s in SLOTS:
		if s == _me() or _tr_n[s] < 2:
			continue
		var pos2: PackedVector3Array = _tr_pos[s]
		var tt2: PackedFloat64Array = _tr_time[s]
		var n := _tr_n[s]
		var head := _tr_head[s]
		for k in range(1, n):
			var i := posmod(head - k, TRAIL_PTS)
			var j := posmod(head - k - 1, TRAIL_PTS)
			var a := pos2[i]
			var b := pos2[j]
			var seg_age := age - tt2[i]
			if seg_age < min_age or age - tt2[j] > life:
				continue
			var ab := Vector2(b.x - a.x, b.z - a.z)
			var ll := ab.length()
			if ll > gap or ll < 0.01:
				continue
			var ap := Vector2(cp.x - a.x, cp.z - a.z)
			var u := clampf(ap.dot(ab) / (ll * ll), 0.0, 1.0)
			if (ap - ab * u).length() >= hr or absf(cp.y - lerpf(a.y, b.y, u)) >= 2.0:
				continue
			_cd = now + _f("cooldown", 1.0)
			if car.hit_guard(false) == Car.GUARD_HIT:
				var right := car.global_transform.basis.z
				var side := 1.0 if Vector2(right.x, right.z).dot(Vector2(-ab.y, ab.x)) >= 0.0 else -1.0
				car.strike(_f("speed_mul", 0.6), 0.0, 0.0, _f("no_throttle", 0.7))
				car.chaos_slide(rad_to_deg(_f("yaw", 2.2)) * side, 1.3)
				_st("trail_hit")
				ch._note("撞上了 %s 的光轮尾迹！" % ch._who(s))
			else:
				_st("trail_block")
			return

# MultiMesh 里槽 s 的第 h 段：从上一个点到这个点的一面墙（隔太远 = 复位 / 传送，断开）
func _trail_seg(s: int, h: int) -> void:
	var idx := s * TRAIL_PTS + h
	var pos: PackedVector3Array = _tr_pos[s]
	var tt: PackedFloat64Array = _tr_time[s]
	if _tr_n[s] < 2:
		_trail.set_instance_transform(idx, Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), Vector3(0, -9000, 0)))
		return
	var a := pos[posmod(h - 1, TRAIL_PTS)]
	var b := pos[h]
	var d := b - a
	var l := Vector2(d.x, d.z).length()
	if l > _f("gap_m", 15.0) or l < 0.01:
		_trail.set_instance_transform(idx, Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), Vector3(0, -9000, 0)))
		return
	var hh := _f("height", 1.1)
	var nrm := Vector3(d.z, 0.0, -d.x).normalized()
	_trail.set_instance_transform(idx, Transform3D(Basis(d, Vector3.UP * hh, nrm * 0.02), (a + b) * 0.5 + Vector3(0, hh * 0.5 + 0.05, 0)))
	_trail.set_instance_color(idx, _paint_of(s))
	_trail.set_instance_custom_data(idx, Color(float(tt[h]), 0.0, 0.0, 0.0))

# 警车：起点 = EFFECT 的 s（目标后方 behind 米），沿赛道 speed m/s 追，横向以最多 lat_rate m/s 跟向目标；
# 纵向差 < catch_long 且横向差 < catch_lat = 逮住（目标自己判；别人算出追上傀儡就让警车消失）
func _police_tick(tr: Track, now: float, dt: float) -> void:
	if _pol_gone:
		if _pol_hit == _me() and _pol_end > 0.0 and now >= _pol_end:
			ch.cur_end = Time.get_ticks_msec()
		return
	var x := _xf(tgt)
	if not x.origin.is_finite():
		return
	if tgt != _me():
		var rec: Dictionary = ch._last_rec(tgt)
		if bool(rec.get("fin", false)):
			_pol_gone = true                 # 目标冲线：警车消失
			return
	tr.query(x.origin, -1)
	var tlat := tr.q_lat
	_pol_lat = move_toward(_pol_lat, tlat, _f("lat_rate", 6.0) * dt)
	# 沿赛道 speed m/s 追，进度不超过目标（追上了横向还没对齐就跟在他身后，对齐了才逮住）
	var tp := _prog(tgt)
	_pol_p = minf(_tw_s + _f("speed", 80.0) * (now - t0), tp) if tp > -INF else _tw_s + _f("speed", 80.0) * (now - t0)
	var dl := tp - _pol_p
	if absf(dl) < _f("catch_long", 4.0) and absf(tlat - _pol_lat) < _f("catch_lat", 2.5):
		_pol_gone = true
		_pol_hit = tgt
		_pol_flash = now + 2.0
		_pol_end = now + 2.0
		_st("caught")
		if tgt == _me():
			var car := _car()
			car.strike(_f("speed_mul", 0.1), 0.0, 0.0, _f("no_throttle", 2.0))
			ch.banner_now("被警车逮住")
			_sfx("SFX_UI_ComboLost", 0.0, 0.8)

# UFO：前 stop_s 秒水平速度指数衰减到 0，接着 rise_s 秒以 rise_v m/s 往上升（慢慢转），再悬停 hold_s 秒，然后放开；全程输入无效
func _ufo_tick(now: float) -> void:
	var car := _car()
	var age := now - t0
	var s1 := _f("stop_s", 0.6)
	var s2 := s1 + _f("rise_s", 3.0)
	var s3 := s2 + _f("hold_s", 1.0)
	if age < s1:
		car.cx_hold = 0
		car.cx_hdecay = 8.0
	elif age < s2:
		car.cx_hdecay = 0.0
		car.cx_hold = 2
		car.cx_hold_v = _f("rise_v", 3.5)
		car.cx_hold_spin = _f("spin", 1.0)
	elif age < s3:
		car.cx_hold = 3
	else:
		car.cx_hold = 0
	_stf("ufo_h", car.global_position.y - _ufo_y0)

# 连体绳：Δ = 对方进度 − 自己进度；|Δ| > slack 时沿赛道切线朝对方加速 min(max_acc, k·(|Δ| − slack))；后面的人最高到极速 × cap_top
func _tether_tick(tr: Track) -> void:
	var car := _car()
	var a := int(ev.get("a", -1))
	var b := int(ev.get("b", -1))
	var other := b if a == _me() else a
	var po := _prog(other)
	if po == -INF or car.locked:
		car.cx_acc_v = Vector3.ZERO
		return
	var dl := po - _prog(_me())
	var sl := _f("slack", 25.0)
	if absf(dl) <= sl:
		car.cx_acc_v = Vector3.ZERO
		return
	tr.query(car.global_position, car.hint)
	var t3 := Vector3(tr.q_dir.x, 0.0, tr.q_dir.y).normalized() * signf(dl)
	var acc := minf(_f("max_acc", 9.0), _f("k", 0.12) * (absf(dl) - sl))
	var hs := Vector2(car.linear_velocity.x, car.linear_velocity.z).length()
	if dl > 0.0 and hs >= float(car.info.get("top", 360.0)) * _f("cap_top", 1.25) / 3.6:
		acc = 0.0
	car.cx_acc_v = t3 * acc
	_stf("tether_acc", acc * signf(dl))

# 大脚怪碾压（受害者自己判）：别人的车中心离大脚车傀儡水平 < crush_r、高差 < crush_dy → 中招，自己的车外观压扁（高度 × 0.4）1.5 秒
func _monster_tick(now: float) -> void:
	var x := _xf(tgt)
	if not x.origin.is_finite():
		return
	var car := _car()
	var rel := car.global_position - x.origin
	if Vector2(rel.x, rel.z).length() >= _f("crush_r", 4.0) or absf(rel.y) >= _f("crush_dy", 3.0):
		return
	_cd = now + _f("cooldown", 1.5)
	if car.hit_guard(false) == Car.GUARD_HIT:
		car.strike(_f("speed_mul", 0.5), _f("vy", 6.0), _f("yaw", 1.5), _f("no_throttle", 0.8))
		car.squash(0.4, 1.5)
		_st("crush")
		ch._note("被 %s 的大脚车碾过去了！" % ch._who(tgt))
	else:
		_st("crush_block")

# 地狱火：目标每 drop_every 秒在身后路面留一团火（各端按他的傀儡位置自己生成）；别人开进火里（受害者自己判）中招，cooldown 秒一次
func _inferno_tick(now: float) -> void:
	var x := _xf(tgt)
	if now >= _fire_next and x.origin.is_finite():
		_fire_next = now + _f("drop_every", 0.15)
		var back := x * Vector3(-2.4, 0.0, 0.0)
		back.y = _gy(back, 3.0, 8.0)
		_fire_pos[_fire_head] = back
		_fire_t[_fire_head] = now
		_fire_head = (_fire_head + 1) % FIRE_N
	if mine or now < _cd:
		return
	var car := _car()
	if car.locked:
		return
	var cp := car.global_position
	var ttl := _f("fire_ttl", 2.5)
	var fr := _f("fire_r", 1.6)
	for i in FIRE_N:
		if now - _fire_t[i] > ttl:
			continue
		var fp := _fire_pos[i]
		if Vector2(cp.x - fp.x, cp.z - fp.z).length() >= fr or absf(cp.y - fp.y) > 2.5:
			continue
		_cd = now + _f("cooldown", 1.0)
		if car.hit_guard(true) == Car.GUARD_HIT:
			car.strike(_f("speed_mul", 0.75), 0.0, 0.0, _f("no_throttle", 0.5))
			_st("fire_hit")
			ch._note("开进了地狱火！")
		else:
			_st("fire_block")
		return

# 人间大炮：水平速度沿赛道切线（自由驾驶沿车头）、大小 max(当前车速, min_v) 且 ≤ 极速 × cap_top，竖直 vy；之后 guide_s 秒在空中时制导
func _cannon_fire() -> void:
	var x := _xf(tgt)
	if x.origin.is_finite():
		var fxn := _fx()
		if fxn != null:
			fxn.flash(x * Vector3(-2.6, 0.6, 0.0), Color(1.0, 0.6, 0.2), 6.0, 0.4)
		ch._ring_at(x.origin, 9.0, Color(0.85, 0.85, 0.85))
		for i in 6:
			_puff(x * Vector3(-2.4, 0.5, 0.0), Vector3(randf_range(-3, 3), randf_range(1, 3), randf_range(-3, 3)), 1.6, 1.2, 0.5)
		_sfx("SFX_Exhaust_Pop_01", 0.0, 0.5)
		ch.flame_burst(tgt, _f("guide_s", 3.5))
	if not mine:
		return
	var car := _car()
	var dir := car.global_transform.basis.x
	var tr := _track()
	if tr != null:
		dir = _aim_dir(tr)
	dir.y = 0.0
	dir = dir.normalized() if dir.length() > 0.01 else Vector3.RIGHT
	var cap := float(car.info.get("top", 360.0)) * _f("cap_top", 1.3) / 3.6
	var mag := minf(maxf(car.speed, _f("min_v", 40.0)), cap)
	car.chaos_set_vel(dir * mag + Vector3.UP * _f("vy", 16.0))
	_cannon_until = _now() + _f("guide_s", 3.5)
	_cannon_air = false
	_st("cannon")

# 制导：在空中时水平速度方向以最多 guide_deg_s 度/秒转向当前位置的赛道切线，横向偏移往中线收（每秒收 30%）；落地就停
func _cannon_tick(now: float, dt: float) -> void:
	if _cannon_until <= 0.0:
		return
	var car := _car()
	if now >= _cannon_until or car.locked:
		_cannon_until = 0.0
		return
	if car.grounded >= 2:
		if _cannon_air:
			_cannon_until = 0.0
		return
	_cannon_air = true
	var tr := _track()
	if tr == null:
		return
	var cpv := ChaosTable.find("cannon")["p"] as Dictionary
	var t3 := _aim_dir(tr)
	# 每帧只改水平速度（竖直照物理算，不然每一步的重力都被抵掉，见 Car.chaos_set_hvel）
	car.chaos_set_hvel(_guided(car.linear_velocity, t3, float(cpv.get("guide_deg_s", 60.0)), _aim_lat(tr, 0.0), -1.0, dt))

# 人间大炮 / 跳伞空中修正的方向（规格14 §1.11）：竞速（有门）时朝“车 → 下一个门中心”；否则沿离车最近的样条点的切线（往中线收，见 _aim_lat）
var _aim_gate := false
func _aim_dir(tr: Track) -> Vector3:
	var car := _car()
	var rg := _race()
	_aim_gate = false
	if rg != null:
		var c := rg.next_pos()
		var d := Vector3(c.x - car.global_position.x, 0.0, c.z - car.global_position.z)
		if d.length() > 1.0:
			_aim_gate = true
			return d.normalized()
	tr.query(car.global_position, car.hint)
	return Vector3(tr.q_dir.x, 0.0, tr.q_dir.y).normalized()

# 横向速度：朝门修正时只留方向键的 steer（m/s）；沿赛道修正时再往中线收（每秒收 30%，q_lat 是 _aim_dir 刚查的）
func _aim_lat(tr: Track, steer: float) -> float:
	return steer if _aim_gate else steer - 0.3 * tr.q_lat

# 水平速度方向转向 t3（水平单位向量，每步最多 deg_s·dt），横向分量换成 lat_v（m/s）；want > 0 时水平车速向它靠（3 m/s²）
func _guided(v: Vector3, t3: Vector3, deg_s: float, lat_v: float, want: float, dt: float) -> Vector3:
	var r3 := Vector3(-t3.z, 0.0, t3.x)
	var h := Vector3(v.x, 0.0, v.z)
	var sp := h.length()
	if want > 0.0:
		sp = move_toward(sp, want, 3.0 * dt)
	var cur := atan2(h.z, h.x) if sp > 0.5 else atan2(t3.z, t3.x)
	var goal := atan2(t3.z, t3.x)
	var mx := deg_to_rad(deg_s) * dt
	var ang := cur + clampf(wrapf(goal - cur, -PI, PI), -mx, mx)
	var nh := Vector3(cos(ang), 0.0, sin(ang)) * sp
	nh = nh - r3 * nh.dot(r3) + r3 * lat_v
	return Vector3(nh.x, v.y, nh.z)

# 跳伞：竖直速度 vy，水平至少 min_fwd 并沿赛道切线（自由驾驶沿车头）
func _chute_jump() -> void:
	var car := _car()
	var dir := car.global_transform.basis.x
	var tr := _track()
	if tr != null:
		dir = _aim_dir(tr)
	dir.y = 0.0
	dir = dir.normalized() if dir.length() > 0.01 else Vector3.RIGHT
	var v := car.linear_velocity
	var h := Vector3(v.x, 0.0, v.z)
	var along := h.dot(dir)
	if along < _f("min_fwd", 15.0):
		h += dir * (_f("min_fwd", 15.0) - along)
	car.chaos_set_vel(h + Vector3.UP * _f("vy", 24.0))
	_chute = 0
	_stf("chute_air0", 0.0)

# 竖直速度 ≤ 0 时开伞：重力 × gravity、下沉最快 max_sink，水平速度向 glide_v 靠、方向往赛道切线收（同人间大炮，横向每秒往中线收 30%），
# 方向键 ±steer_v 横向漂移；上升段也制导（方向往切线收、往中线收）。落地伞脱落
func _chute_tick(now: float, dt: float) -> void:
	var car := _car()
	var age := now - t0
	if car.grounded < 2:
		_stf("chute_air", age)
	var tr := _track()
	if _chute == 0:
		if age > 0.3 and car.linear_velocity.y <= 0.0 and car.grounded < 2:
			_chute = 1
			_chute_t = now
			car.gravity_scale = car.room_gravity * _f("gravity", 0.12)
			car.cx_sink = _f("max_sink", 3.0)
			_st("chute")
		elif car.grounded < 2 and tr != null and not car.locked:
			# 每帧只改水平速度（竖直照物理算，不然每一步的重力都被抵掉、伞永远开不了，见 Car.chaos_set_hvel）
			var t3 := _aim_dir(tr)
			car.chaos_set_hvel(_guided(car.linear_velocity, t3, _f("guide_deg_s", 45.0), _aim_lat(tr, 0.0), -1.0, dt))
		return
	if _chute != 1:
		return
	if car.grounded >= 2 and now - _chute_t > 0.3:
		_chute = 2
		_chute_t = now
		_chute_pos = car.visual_xf().origin
		car.gravity_scale = car.room_gravity
		car.cx_sink = 0.0
		return
	# 下沉最快 max_sink 在 Car 的物理步里限（cx_sink）；这里每帧只改水平速度
	var v := car.linear_velocity
	var steer := clampf(car.in_steer, -1.0, 1.0) * _f("steer_v", 6.0)
	if tr != null:
		var t3b := _aim_dir(tr)
		car.chaos_set_hvel(_guided(v, t3b, _f("guide_deg_s", 45.0), _aim_lat(tr, steer), _f("glide_v", 18.0), dt))
	else:
		var h := Vector3(v.x, 0.0, v.z)
		var sp := move_toward(h.length(), _f("glide_v", 18.0), 3.0 * dt)
		var f := h.normalized() if h.length() > 0.5 else car.global_transform.basis.x
		var rr := car.global_transform.basis.z
		car.chaos_set_hvel(f * sp + Vector3(rr.x, 0.0, rr.z) * steer)

# ------------------------------------------------------------------ 道具雨：自己车周围掉下一阵道具箱，只画 2 秒（发道具是房主的事）
func _rain_start() -> void:
	ch.banner_now("道具雨！")
	_rain_until = _now() + 2.0
	_rain_box.clear()
	var x := _xf(_me())
	if not x.origin.is_finite():
		return
	for i in RAIN_N:
		var a := rng.next() * TAU
		var r := 5.0 + rng.next() * 13.0
		var to_p := x.origin + Vector3(cos(a), 0.0, sin(a)) * r
		to_p.y = _gy(to_p, 8.0, 20.0) + 1.0
		var n: Node3D = _rain_nodes[i]
		n.visible = true
		_rain_box.append({"node": n, "from": to_p + Vector3(0, 18.0 + rng.next() * 12.0, 0), "to": to_p, "t0": _now() + rng.next() * 0.4, "fall": 1.0 + rng.next() * 0.5})
	_st("rain")

# ------------------------------------------------------------------ 分身术：目标周围 4 辆同车模、同漆色的假车（只有外观）
func _decoys_begin() -> void:
	var model := ""
	var paint := 0
	if tgt == _me():
		model = String(_car().info.get("id", "HeroCar"))
		paint = _car().paint_i
	else:
		var pups := _pups()
		if pups.has(tgt):
			model = (pups[tgt] as Puppet).car_id
			paint = (pups[tgt] as Puppet).paint
	if model == "":
		return
	var r := Lcg.new(seed_)
	_decoy_per.resize(4)
	_decoy_ph.resize(4)
	for i in 4:
		var d := _cv_take(model)
		if d.is_empty():
			continue
		var pc: Color = GameData.PAINTS[clampi(paint, 0, GameData.PAINTS.size() - 1)][1]
		var mats: Dictionary = d["mats"]
		if mats.has("Paint"):
			(mats["Paint"] as StandardMaterial3D).albedo_color = pc.linear_to_srgb()
		_decoy.append(d)
		_decoy_per[i] = 2.0 + r.next()
		_decoy_ph[i] = r.next() * TAU

# ------------------------------------------------------------------ 每帧：画
func frame(dt: float) -> void:
	var now := _now()
	_rain_frame(now)
	if _bomb_linger > 0.0:
		if now >= _bomb_linger or id != "":
			_bomb_linger = 0.0
			if id != "bomb":
				_bomb = -1
				_bomb_n.visible = false
		else:
			_bomb_frame(now)
	if id == "":
		return
	var car := _car()
	var tr := _track()
	var cam: Camera3D = ch.cam
	var cpos := cam.global_position if cam != null else car.global_position
	var my_s := 0.0
	if tr != null:
		my_s = _my_s(tr)
	match id:
		"boost_pads", "jump_pads":
			if tr != null:
				_pads_frame(tr, my_s)
		"oil_field":
			if tr != null:
				_oil_frame(tr, my_s)
		"traffic":
			if tr != null:
				_traffic_frame(tr, my_s, now, dt)
		"narrow":
			if tr != null:
				var hf := maxf(_f("min_half", 3.5), _f("half", 0.45) * _hw())
				_strips(tr, my_s, hf, _f("draw_m", 250.0), Color(1.0, 0.12, 0.08), clampf((now - t0) / 1.0, 0.0, 1.0), 1.25)
		"pinball":
			if tr != null:
				_strips(tr, my_s, _hw() - 0.15, 200.0, Color(1.0, 0.3, 0.95), clampf((now - t0) / 0.6, 0.0, 1.0), 0.8)
		"tornado":
			if tr != null:
				_tornado_frame(tr, now, cpos)
		"black_hole":
			_hole_frame(now, cpos)
		"meteor":
			_meteor_frame(now)
		"light_trails":
			_trail_frame(now)
		"police":
			if tr != null:
				_police_frame(tr, now, cpos)
		"ufo":
			_ufo_frame(now)
		"bomb":
			_bomb_frame(now)
		"tether":
			_rope_frame()
		"hover":
			_hover_frame()
		"inferno":
			_inferno_frame(now)
		"parachute":
			_chute_frame(now, dt)
		"decoys":
			_decoys_frame(tr)
		"blizzard":
			_snow.visible = true
			_snow_mat.set_shader_parameter(&"center", cpos)
			_snow_mat.set_shader_parameter(&"a", clampf((now - t0) / 1.0, 0.0, 1.0) * clampf((float(ch.cur_end - Time.get_ticks_msec()) / 1000.0) / 1.0, 0.0, 1.0))

func _pads_frame(tr: Track, my_s: float) -> void:
	var pool: Array = _pad_boost if id == "boost_pads" else _pad_jump
	var used := 0
	var w := maxf(_hw() - 0.5, 1.0) * 2.0
	var pl := _f("pad_len", 6.0)
	for i in pads.size():
		if absf(_ds(pads[i], my_s, tr.length)) > FAR or used >= pool.size():
			continue
		var n: Node3D = pool[used]
		used += 1
		if not _cache.has(i):
			var s := pads[i]
			var c := tr.point(s, 0.0)
			var y := _gy(c, 4.0, 12.0)
			var t3 := _tan(tr, s)
			var rv := tr.point(s, 1.0) - tr.point(s, -1.0)
			rv = rv.normalized() if rv.length() > 0.01 else Vector3(-t3.z, 0.0, t3.x)
			var up := rv.cross(t3).normalized()
			_cache[i] = Transform3D(Basis(t3 * pl, up, rv * w), Vector3(c.x, y + 0.07, c.z))
		n.global_transform = _cache[i]
		n.visible = true
	for k in range(used, pool.size()):
		(pool[k] as Node3D).visible = false

func _oil_frame(tr: Track, my_s: float) -> void:
	var used := 0
	for i in oil_s.size():
		if absf(_ds(oil_s[i], my_s, tr.length)) > FAR or used >= _oil.size():
			continue
		_oil_pos(i, tr)
		var n: Node3D = _oil[used]
		used += 1
		var xf: Transform3D = _cache[1000 + i]
		n.global_transform = Transform3D(xf.basis, xf.origin + Vector3(0, 0.035, 0))
		n.visible = true
	for k in range(used, _oil.size()):
		(_oil[k] as Node3D).visible = false

func _traffic_frame(tr: Track, my_s: float, now: float, dt: float) -> void:
	var L := tr.length
	var age := now - t0
	var spd := _f("speed", 20.0)
	var blink := fmod(now, 0.8) < 0.4
	for c in tf:
		var si := fposmod(float(c["s"]) + spd * age, L)
		var near := absf(_ds(si, my_s, L)) < FAR
		var kn := bool(c["knock"])
		var kage := now - float(c["kt"])
		if kn and kage > 2.5:
			near = false
		var v: Dictionary = c["vis"]
		if not near:
			if not v.is_empty():
				_cv_release(v)
				c["vis"] = {}
			continue
		if v.is_empty():
			v = _cv_take(String(GameData.cars[clampi(int(c["model"]), 0, GameData.cars.size() - 1)]["id"]))
			if v.is_empty():
				continue
			c["vis"] = v
			var mats0: Dictionary = v["mats"]
			if mats0.has("Paint"):
				(mats0["Paint"] as StandardMaterial3D).albedo_color = PAINTS3[clampi(int(c["paint"]), 0, 2)]
			_cv_alpha(v, 0.0)
		var root: Node3D = v["root"]
		root.visible = true
		if kn:
			# 被撞飞：按撞的那一下的速度飞出去、打转、淡出
			var kv: Vector3 = c["kv"]
			kv.y -= 9.8 * dt
			c["kv"] = kv
			c["kp"] = (c["kp"] as Vector3) + kv * dt
			var kxf := root.global_transform
			kxf.basis = Basis(Vector3.UP, float(c["kspin"]) * dt) * Basis(kxf.basis.x.normalized(), float(c["kspin"]) * 0.5 * dt) * kxf.basis
			kxf.origin = c["kp"]
			root.global_transform = kxf.orthonormalized()
			_cv_alpha(v, clampf(kage / 2.5, 0.0, 1.0))
		else:
			var pt := tr.point(si, float(c["lat"]))
			pt.y = _gy(pt, 3.0, 10.0)
			var t3 := _tan(tr, si)
			root.global_transform = Transform3D(Basis(t3, Vector3.UP, t3.cross(Vector3.UP)), pt)
			_cv_wheels(v, spd, dt)
		var mats: Dictionary = v["mats"]
		if mats.has("Tail"):
			(mats["Tail"] as StandardMaterial3D).emission_energy_multiplier = 3.0 if blink else 0.3
		if mats.has("Head"):
			(mats["Head"] as StandardMaterial3D).emission = Color(1.0, 0.62, 0.1) if blink else Color(1.0, 0.97, 0.9)

# 两条沿赛道的发光带（赛道收窄的激光栅栏 / 弹球护墙的发光条）：横向 ±lat，自己前后 range_m 米，每段 SEG 米
func _strips(tr: Track, my_s: float, lat: float, range_m: float, col: Color, a: float, hh: float) -> void:
	_fence_mi.visible = true
	_fence_mat.set_shader_parameter(&"col", col)
	_fence_mat.set_shader_parameter(&"a", a)
	var n := mini(int(range_m * 2.0 / SEG), FENCE_SEGS)
	var s0 := floorf((my_s - range_m) / SEG) * SEG
	var k := 0
	for side in [-1.0, 1.0]:
		for i in n:
			var sa := s0 + float(i) * SEG
			var pa := tr.point(fposmod(sa, tr.length), lat * float(side))
			var pb := tr.point(fposmod(sa + SEG, tr.length), lat * float(side))
			var d := pb - pa
			var nrm := Vector3(d.z, 0.0, -d.x).normalized()
			_fence.set_instance_transform(k, Transform3D(Basis(d, Vector3.UP * hh, nrm * 0.02), (pa + pb) * 0.5 + Vector3(0, hh * 0.5 + 0.1, 0)))
			k += 1
	_fence.visible_instance_count = k

func _tornado_frame(tr: Track, now: float, cpos: Vector3) -> void:
	var ax := _tornado_pos(tr, now)
	if ax.distance_to(cpos) > FAR + 100.0:
		_tw.visible = false
		return
	ax.y = _gy(ax, 10.0, 40.0)
	var fade := clampf((now - t0) / 1.0, 0.0, 1.0) * clampf(float(ch.cur_end - Time.get_ticks_msec()) / 800.0, 0.0, 1.0)
	_tw.visible = true
	_tw.global_transform = Transform3D(Basis(Vector3.UP, -(now - t0) * 2.2), ax)
	for m in _tw_mats:
		(m as ShaderMaterial).set_shader_parameter(&"a", fade)
	var fxn := _fx()
	if fxn != null and randf() < 0.7:
		var a := randf() * TAU
		var h := randf_range(0.5, 20.0)
		var r := lerpf(4.0, 14.0, h / 30.0)
		fxn.spark(ax + Vector3(cos(a) * r, h, sin(a) * r), Vector3(-sin(a) * 9.0, 3.0, cos(a) * 9.0), Color(0.6, 0.5, 0.38), 0.5, 0.6)
	if randf() < 0.25:
		var a2 := randf() * TAU
		_puff(ax + Vector3(cos(a2) * 5.0, 0.4, sin(a2) * 5.0), Vector3(-sin(a2) * 6.0, 1.5, cos(a2) * 6.0), 2.0, 1.4, 0.4)

func _hole_frame(now: float, cpos: Vector3) -> void:
	if not _hole.is_finite() or _hole.distance_to(cpos) > FAR + 100.0:
		_hole_n.visible = false
		return
	_hole_n.visible = true
	var g := clampf((now - t0) / 0.8, 0.0, 1.0)
	_hole_n.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * g), _hole)
	_hole_ring.rotation.y = -(now - t0) * 1.6
	_hole_ring2.rotation.y = -(now - t0) * 2.7
	var fxn := _fx()
	if fxn != null and randf() < 0.8:
		var a := randf() * TAU
		var r := randf_range(10.0, 22.0)
		var sp := Vector3(cos(a) * r, randf_range(-1.5, 1.5), sin(a) * r)
		var vin := -sp.normalized() * 14.0 + Vector3(-sin(a), 0.0, cos(a)) * 9.0 + Vector3(0, 4.0, 0)
		fxn.spark(_hole + sp, vin, Color(0.8, 0.55, 1.0), 0.45, 0.9)
	# 自己离它 40 米内视野脉动
	var d := _car().global_position.distance_to(_hole)
	if d < 40.0:
		ch.fov_kick(8.0 * (1.0 - d / 40.0) * (0.5 + 0.5 * sin(now * 9.0)))

func _meteor_frame(now: float) -> void:
	var fall := _f("fall_s", 1.6)
	for m in _met:
		var n: Node3D = m["node"]
		var w: Node3D = m["warn"]
		if not bool(m["on"]):
			n.visible = false
			w.visible = false
			continue
		var lp: Vector3 = m["land"]
		var u := clampf((now - float(m["t"])) / fall, 0.0, 1.0)
		var pos := lp + Vector3(0, 80.0 * (1.0 - u), 0) + Vector3(18.0, 0.0, 10.0) * (1.0 - u)
		n.visible = true
		n.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * 2.2), pos)
		w.visible = true
		var rr := _f("hit_r", 5.5)
		w.global_transform = Transform3D(Basis.from_scale(Vector3(rr, 1.0, rr)), lp + Vector3(0, 0.15, 0))
		((w as MeshInstance3D).material_override as ShaderMaterial).set_shader_parameter(&"a", 1.0 if fmod(now * (3.0 + u * 6.0), 1.0) >= 0.5 else 0.35)
		m["puff"] = float(m["puff"]) - 1.0
		if float(m["puff"]) <= 0.0:
			m["puff"] = 2.0
			_puff(pos + Vector3(0, 1.5, 0), Vector3(0, 2.0, 0), 2.2, 1.0, 0.55)
			var fxn := _fx()
			if fxn != null:
				fxn.spark(pos, Vector3(randf_range(-2, 2), 6.0, randf_range(-2, 2)), Color(1.0, 0.55, 0.15), 0.6, 0.4)

func _trail_frame(now: float) -> void:
	_trail_mi.visible = true
	_trail_mat.set_shader_parameter(&"now", now - t0)
	_trail_mat.set_shader_parameter(&"life", _f("trail_s", 2.0))

func _police_frame(tr: Track, now: float, _cpos: Vector3) -> void:
	if _pol_hit >= 0 and now < _pol_flash:
		var c := Color(1.0, 0.1, 0.1) if fmod(now, 0.3) < 0.15 else Color(0.15, 0.3, 1.0)
		if _pol_hit == _me():
			_car().cx_paint(c)
		else:
			var pups := _pups()
			if pups.has(_pol_hit):
				(pups[_pol_hit] as Puppet).cx_paint(c)
	elif _pol_hit >= 0 and _pol_flash > 0.0:
		_pol_flash = 0.0
		if _pol_hit == _me():
			_car().cx_paint_reset()
		else:
			var pups2 := _pups()
			if pups2.has(_pol_hit):
				(pups2[_pol_hit] as Puppet).cx_paint_reset()
	if _pol.is_empty():
		return
	var root: Node3D = _pol["root"]
	# 警车在进度上追（路线米，规格14 §1.11），画在换算出的样条位置上；只画自己沿赛道 ±400 m 内的
	var s := _prog_s(_pol_p)
	if _pol_gone or absf(_ds(s, _my_s(tr), tr.length)) > FAR:
		root.visible = false
		for l in _pol_light:
			(l as OmniLight3D).visible = false
		for b in _pol_bar:
			(b as Node3D).visible = false
		return
	var pt := tr.point(s, _pol_lat)
	pt.y = _gy(pt, 3.0, 10.0)
	var t3 := _tan(tr, s)
	var xf := Transform3D(Basis(t3, Vector3.UP, t3.cross(Vector3.UP)), pt)
	root.visible = true
	root.global_transform = xf
	_cv_wheels(_pol, _f("speed", 80.0), 1.0 / 60.0)
	var red := fmod(now, 0.5) < 0.25
	var hh := float((_pol["info"] as Dictionary).get("height", 1.15))
	for i in 2:
		var b: MeshInstance3D = _pol_bar[i]
		b.visible = true
		b.global_transform = Transform3D(xf.basis, xf * Vector3(-0.2, hh + 0.08, -0.35 if i == 0 else 0.35))
		var on := red if i == 0 else not red
		(b.material_override as StandardMaterial3D).emission_energy_multiplier = 6.0 if on else 0.3
		var l: OmniLight3D = _pol_light[i]
		l.visible = true
		l.global_position = xf * Vector3(-0.2, hh + 0.6, -0.5 if i == 0 else 0.5)
		l.light_energy = 5.0 if on else 0.2

func _ufo_frame(now: float) -> void:
	var x := _xf(tgt)
	if not x.origin.is_finite():
		_ufo.visible = false
		return
	var age := now - t0
	var rel_t := _f("stop_s", 0.6) + _f("rise_s", 3.0) + _f("hold_s", 1.0)
	var up := maxf(0.0, age - rel_t) * 9.0
	var g := clampf(age / 0.6, 0.0, 1.0)
	var top := Vector3(x.origin.x, _ufo_y0 + _f("height", 22.0) + up, x.origin.z)
	_ufo.visible = true
	_ufo.global_transform = Transform3D(Basis(Vector3.UP, age * 1.4).scaled(Vector3.ONE * g), top)
	var beam_on := age < rel_t
	_ufo_beam.visible = beam_on
	if beam_on:
		var bh := top.y - _ufo_y0
		_ufo_beam.global_transform = Transform3D(Basis.from_scale(Vector3(1.0, bh, 1.0)), Vector3(top.x, _ufo_y0 + bh * 0.5, top.z))
	_ufo_ring.rotation.y = age * 3.0

func _bomb_frame(now: float) -> void:
	var x := _xf(_bomb)
	if not x.origin.is_finite():
		_bomb_n.visible = false
		return
	var left := maxf(0.0, _bomb_end - now)
	var hh := 1.25
	if _bomb == _me():
		hh = float(_car().info.get("height", 1.15))
	else:
		var pups := _pups()
		if pups.has(_bomb):
			hh = float((pups[_bomb] as Puppet).info.get("height", 1.15))
	_bomb_n.visible = true
	_bomb_n.global_transform = Transform3D(x.basis.orthonormalized(), x * Vector3(-0.1, hh + 0.65, 0.0))
	var hz := lerpf(9.0, 1.2, clampf(left / 20.0, 0.0, 1.0))
	_bomb_glow.set_shader_parameter(&"a", 1.0 if fmod(now * hz, 1.0) >= 0.5 else 0.25)
	var fxn := _fx()
	if fxn != null and randf() < 0.6:
		fxn.spark(x * Vector3(-0.1, hh + 1.45, 0.0), Vector3(randf_range(-1.5, 1.5), randf_range(1.0, 3.0), randf_range(-1.5, 1.5)), Color(1.0, 0.55, 0.15), 0.25, 0.35)

# 炸弹的倒计时数字给 HUD 画（世界坐标、文字）；没有炸弹返回空字符串
func bomb_label() -> Array:
	if (id != "bomb" and _bomb_linger <= 0.0) or _bomb < 0:
		return []
	var x := _xf(_bomb)
	if not x.origin.is_finite():
		return []
	return [x.origin + Vector3(0, 3.6, 0), "%d" % ceili(maxf(0.0, _bomb_end - _now()))]

func bomb_holder() -> int:
	return _bomb if (id == "bomb" or _bomb_linger > 0.0) else -1

func _rope_frame() -> void:
	var a := _xf(int(ev.get("a", -1)))
	var b := _xf(int(ev.get("b", -1)))
	if not a.origin.is_finite() or not b.origin.is_finite():
		_rope.visible = false
		return
	var pa := a.origin + Vector3(0, 0.9, 0)
	var pb := b.origin + Vector3(0, 0.9, 0)
	var d := pb - pa
	var l := d.length()
	if l < 0.2:
		_rope.visible = false
		return
	var y := d / l
	var xa := y.cross(Vector3.UP)
	xa = xa.normalized() if xa.length() > 0.01 else Vector3.RIGHT
	var z := xa.cross(y).normalized()
	_rope.visible = true
	_rope.global_transform = Transform3D(Basis(xa * 0.16, y * l, z * 0.16), (pa + pb) * 0.5)

func _hover_frame() -> void:
	var tov: Array = ch.to
	for s in SLOTS:
		var st: Node3D = _hov[s]
		var x := _xf(s) if tov.has(s) else Transform3D(Basis.IDENTITY, Vector3.INF)
		if not x.origin.is_finite():
			st.visible = false
			continue
		st.visible = true
		st.global_transform = Transform3D(x.basis.orthonormalized(), x.origin)
		for j in range(1, 5):
			var jet: Node3D = st.get_child(j)
			var k := 0.8 + 0.3 * sin(Time.get_ticks_msec() * 0.04 + float(j) * 1.7)
			jet.scale = Vector3(1.0, k, 1.0)

func _inferno_frame(now: float) -> void:
	var ttl := _f("fire_ttl", 2.5)
	var fr := _f("fire_r", 1.6)
	for i in FIRE_N:
		var n: Node3D = _fires[i]
		var age := now - _fire_t[i]
		if age > ttl:
			n.visible = false
			continue
		n.visible = true
		var k := clampf(age / 0.2, 0.0, 1.0) * clampf((ttl - age) / 0.6, 0.0, 1.0)
		n.global_transform = Transform3D(Basis(Vector3.UP, float(i) * 1.3).scaled(Vector3(fr * 1.2, fr * 1.5 * (0.4 + 0.6 * k), fr * 1.2)), _fire_pos[i] + Vector3(0, fr * 0.7 * (0.4 + 0.6 * k), 0))
	var x := _xf(tgt)
	if not x.origin.is_finite():
		_body_fire.visible = false
		_body_light.visible = false
		return
	_body_fire.visible = true
	_body_fire.global_transform = Transform3D(x.basis.orthonormalized(), x.origin)
	for j in _body_fire.get_child_count():
		var fl: Node3D = _body_fire.get_child(j)
		var kk := 0.75 + 0.35 * sin(Time.get_ticks_msec() * 0.03 + float(j) * 2.1)
		fl.scale = Vector3(1.0, kk, 1.0)
	_body_light.visible = true
	_body_light.global_position = x.origin + Vector3(0, 1.6, 0)
	_body_light.light_energy = 3.0 + 1.5 * sin(Time.get_ticks_msec() * 0.05)

func _chute_frame(now: float, dt: float) -> void:
	# 自己：按 _chute；别人：车辆记录里竖直速度 ≤ 0、没着地就画伞，落地后伞飞走
	if tgt == _me():
		_canopy_at(_canopy, _chute, _chute_t, _xf(_me()), now, dt)
		return
	var st := int(_pup_chute.get(tgt, 0))
	var rec: Dictionary = ch._last_rec(tgt)
	var x := _xf(tgt)
	if not rec.is_empty():
		var vel: Vector3 = rec.get("vel", Vector3.ZERO)
		var fl := int(rec.get("flags", 0))
		var grounded := (fl & Net.F_GROUNDED) != 0 if rec.has("flags") else false
		if st == 0 and now - t0 > 1.0 and vel.y <= 0.5 and not grounded:
			st = 1
			_pup_chute[str(tgt) + "t"] = now
		elif st == 1 and grounded:
			st = 2
			_pup_chute[str(tgt) + "t"] = now
	_pup_chute[tgt] = st
	_canopy_at(_canopy, st, float(_pup_chute.get(str(tgt) + "t", now)), x, now, dt)

func _canopy_at(n: Node3D, st: int, t_st: float, x: Transform3D, now: float, _dt: float) -> void:
	if st == 0 or not x.origin.is_finite():
		n.visible = false
		return
	if st == 1:
		var k := clampf((now - t_st) / 0.4, 0.05, 1.0)
		n.visible = true
		n.global_transform = Transform3D(Basis(Vector3.UP, atan2(-x.basis.x.z, x.basis.x.x)).scaled(Vector3(k, k, k)), x.origin + Vector3(0, 5.0, 0))
		_chute_pos = n.global_position
		return
	# 落地：伞脱落飞走（1.5 秒）
	var u := (now - t_st) / 1.5
	if u >= 1.0:
		n.visible = false
		return
	n.visible = true
	n.global_transform = Transform3D(Basis(Vector3.RIGHT, u * 1.2), _chute_pos + Vector3(-6.0, 9.0, 4.0) * u)

func _decoys_frame(tr: Track) -> void:
	var x := _xf(tgt)
	if not x.origin.is_finite():
		for d in _decoy:
			(d["root"] as Node3D).visible = false
		return
	var offs: Array = p.get("offsets", [])
	var wob := _f("wobble", 1.5)
	var age := _age()
	var b := x.basis.orthonormalized()
	var spd := 0.0
	if tgt == _me():
		spd = _car().speed
	else:
		var pups := _pups()
		if pups.has(tgt):
			spd = (pups[tgt] as Puppet).vel.length()
	# 分身收在路面上（路面半宽 − 1.2）：只在本尊自己在路上时收（规格14 起能开出路面，本尊在越野地上时分身跟着在地上）
	var on_road := false
	if tr != null:
		tr.query(x.origin, -1)
		on_road = absf(tr.q_lat) <= _hw()
	for i in _decoy.size():
		var d: Dictionary = _decoy[i]
		var o: Array = offs[i] if i < offs.size() else [0.0, 0.0]
		var lat := float(o[1]) + wob * sin(TAU * age / maxf(_decoy_per[i], 0.5) + _decoy_ph[i])
		var pt := x.origin + b.x * float(o[0]) + b.z * lat
		if tr != null and on_road:
			tr.query(pt, -1)
			var lim := _hw() - 1.2
			if absf(tr.q_lat) > lim:
				var rv := Vector3(-tr.q_dir.y, 0.0, tr.q_dir.x)
				pt -= rv * (tr.q_lat - signf(tr.q_lat) * lim)
		pt.y = _gy(pt, 3.0, 8.0)
		var root: Node3D = d["root"]
		root.visible = true
		root.global_transform = Transform3D(b, pt)
		_cv_wheels(d, spd, 1.0 / 60.0)

func _rain_frame(now: float) -> void:
	if _rain_box.is_empty():
		return
	if now >= _rain_until:
		for b in _rain_box:
			(b["node"] as Node3D).visible = false
		_rain_box.clear()
		return
	for b in _rain_box:
		var n: Node3D = b["node"]
		var u := clampf((now - float(b["t0"])) / float(b["fall"]), 0.0, 1.0)
		var pos := (b["from"] as Vector3).lerp(b["to"], u * u)
		n.global_transform = Transform3D(Basis(Vector3.UP, now * 2.0 + float(b["fall"]) * 5.0).rotated(Vector3.RIGHT, 0.35), pos)
		n.visible = now >= float(b["t0"])

# ------------------------------------------------------------------ 车模池（路人车、警车、分身）：车型第一次用到时建，之后复用
func _cv_prewarm(model: String, n: int) -> void:
	var arr: Array = _cv.get(model, [])
	while arr.size() < n:
		arr.append(_cv_build(model))
	_cv[model] = arr

func _cv_take(model: String) -> Dictionary:
	var arr: Array = _cv.get(model, [])
	for v in arr:
		if not bool(v["busy"]):
			v["busy"] = true
			return v
	var nv := _cv_build(model)
	if nv.is_empty():
		return nv
	nv["busy"] = true
	arr.append(nv)
	_cv[model] = arr
	return nv

func _cv_build(model: String) -> Dictionary:
	var info: Dictionary = {}
	for c in GameData.cars:
		if String(c["id"]) == model:
			info = c
	if info.is_empty():
		return {}
	var mats := Mats.car_mats(0, model)
	var root := Node3D.new()
	root.top_level = true
	root.visible = false
	add_child(root)
	var v := Car.build_vis(root, info, mats)
	var meshes: Array = []
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var m3 := mi as MeshInstance3D
		m3.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m3.visibility_range_end = FAR + 50.0
		meshes.append(m3)
	return {"root": root, "mats": mats, "body": v["body"], "pivots": v["pivots"], "wheels": v["wheels"], "busy": false, "info": info, "meshes": meshes, "rot": 0.0, "alpha": 0.0}

func _cv_release(v: Dictionary) -> void:
	if v.is_empty():
		return
	v["busy"] = false
	(v["root"] as Node3D).visible = false
	_cv_alpha(v, 0.0)
	var mats: Dictionary = v["mats"]
	var pt: Array = GameData.PAINTS[0]
	if mats.has("Paint"):
		(mats["Paint"] as StandardMaterial3D).albedo_color = (pt[1] as Color).linear_to_srgb()
	if mats.has("Tail"):
		(mats["Tail"] as StandardMaterial3D).emission_energy_multiplier = 0.5
	if mats.has("Head"):
		(mats["Head"] as StandardMaterial3D).emission = Color(1.0, 0.97, 0.9)

func _cv_alpha(v: Dictionary, a: float) -> void:
	if absf(float(v.get("alpha", 0.0)) - a) < 0.01:
		return
	v["alpha"] = a
	for m in v["meshes"]:
		(m as MeshInstance3D).transparency = a

func _cv_wheels(v: Dictionary, spd: float, dt: float) -> void:
	var info: Dictionary = v["info"]
	var r := float(info.get("rf", 0.33))
	var rot := fmod(float(v["rot"]) + spd / maxf(r, 0.1) * dt, TAU)
	v["rot"] = rot
	for w in v["wheels"]:
		(w as Node3D).rotation.z = -rot

# 警车：主角车模型，白车身、黑色饰件（Accent 本来就是黑的）
func _pol_paint(v: Dictionary) -> void:
	if v.is_empty():
		return
	var mats: Dictionary = v["mats"]
	if mats.has("Paint"):
		(mats["Paint"] as StandardMaterial3D).albedo_color = Color(0.92, 0.93, 0.95)
	if mats.has("Tex_toppaint"):
		(mats["Tex_toppaint"] as StandardMaterial3D).albedo_color = Color(0.03, 0.03, 0.035)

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

func _build() -> void:
	# 加速带 / 跳台：地面一块 1×1 的板（按路宽、板长缩放）+ 跳台的光柱
	var plane := PlaneMesh.new()
	plane.size = Vector2(1.0, 1.0)
	var quad := QuadMesh.new()
	quad.size = Vector2(1.0, 1.0)
	var m_boost := Mats.make("cx_pad", PAD_SHADER, {"col": Color(0.15, 1.0, 0.7), "jump": 0.0})
	var m_jump := Mats.make("cx_pad", PAD_SHADER, {"col": Color(1.0, 0.62, 0.1), "jump": 1.0})
	var m_col := Mats.make("cx_column", COLUMN_SHADER)
	for i in PAD_N:
		var b := _top(Node3D.new())
		b.add_child(_mi(plane, m_boost))
		_pad_boost.append(b)
		var j := _top(Node3D.new())
		j.add_child(_mi(plane, m_jump))
		var col := _mi(quad, m_col)
		# QuadMesh 在 xy 面上：绕 y 转 90° → 面对前方、横跨路面；高 6 米（父节点的 y 不缩放）
		col.transform = Transform3D(Basis(Vector3.UP, PI * 0.5).scaled(Vector3(1.0, 6.0, 1.0)), Vector3(0, 3.0, 0))
		j.add_child(col)
		_pad_jump.append(j)
	# 油田：和道具油渍同一个网格 / 着色器
	var oil_mesh := CylinderMesh.new()
	oil_mesh.top_radius = Items.OIL_R
	oil_mesh.bottom_radius = Items.OIL_R
	oil_mesh.height = 0.02
	oil_mesh.radial_segments = 40
	oil_mesh.rings = 1
	var oil_mat := Mats.make("item_oil", Items.OIL_SHADER)
	for i in OIL_N:
		_oil.append(_top(_mi(oil_mesh, oil_mat)))
	# 栅栏 / 发光条：MultiMesh，每段一个竖直的面
	_fence = MultiMesh.new()
	_fence.transform_format = MultiMesh.TRANSFORM_3D
	_fence.mesh = quad
	_fence.instance_count = FENCE_SEGS * 2
	_fence.visible_instance_count = 0
	_fence_mat = Mats.make("cx_laser", LASER_SHADER)
	_fence_mi = MultiMeshInstance3D.new()
	_fence_mi.multimesh = _fence
	_fence_mi.material_override = _fence_mat
	_fence_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_fence_mi.custom_aabb = AABB(Vector3(-6000, -300, -6000), Vector3(12000, 1500, 12000))
	_top(_fence_mi)
	# 光轮尾迹：每个槽 TRAIL_PTS 段
	_trail = MultiMesh.new()
	_trail.transform_format = MultiMesh.TRANSFORM_3D
	_trail.use_colors = true
	_trail.use_custom_data = true
	_trail.mesh = quad
	_trail.instance_count = SLOTS * TRAIL_PTS
	for i in SLOTS * TRAIL_PTS:
		_trail.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), Vector3(0, -9000, 0)))
		_trail.set_instance_custom_data(i, Color(-100.0, 0.0, 0.0, 0.0))
	_trail_mat = Mats.make("cx_trail", TRAIL_SHADER)
	_trail_mi = MultiMeshInstance3D.new()
	_trail_mi.multimesh = _trail
	_trail_mi.material_override = _trail_mat
	_trail_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_trail_mi.custom_aabb = AABB(Vector3(-6000, -300, -6000), Vector3(12000, 1500, 12000))
	_top(_trail_mi)
	for s in SLOTS:
		var pa := PackedVector3Array()
		pa.resize(TRAIL_PTS)
		var ta := PackedFloat64Array()
		ta.resize(TRAIL_PTS)
		_tr_pos.append(pa)
		_tr_time.append(ta)
	_tr_head.resize(SLOTS)
	_tr_n.resize(SLOTS)
	# 龙卷风：外漏斗（下 4 上 14、高 30）+ 反着转的内漏斗 + 地面尘环
	_tw = _top(Node3D.new())
	var fo := CylinderMesh.new()
	fo.top_radius = 14.0
	fo.bottom_radius = 4.0
	fo.height = 30.0
	fo.radial_segments = 28
	fo.rings = 8
	fo.cap_top = false
	fo.cap_bottom = false
	var fi := CylinderMesh.new()
	fi.top_radius = 8.0
	fi.bottom_radius = 2.0
	fi.height = 26.0
	fi.radial_segments = 20
	fi.rings = 6
	fi.cap_top = false
	fi.cap_bottom = false
	var m_fo := Mats.make("cx_funnel", FUNNEL_SHADER, {"h0": -15.0, "hl": 30.0, "spd": 7.0})
	var m_fi := Mats.make("cx_funnel", FUNNEL_SHADER, {"h0": -13.0, "hl": 26.0, "spd": -10.0, "col": Color(0.58, 0.52, 0.42)})
	var mo := _mi(fo, m_fo)
	mo.position = Vector3(0, 15.0, 0)
	_tw.add_child(mo)
	var mi2 := _mi(fi, m_fi)
	mi2.position = Vector3(0, 13.5, 0)
	_tw.add_child(mi2)
	var dust := TorusMesh.new()
	dust.inner_radius = 4.0
	dust.outer_radius = 10.0
	dust.rings = 32
	dust.ring_segments = 8
	var m_dust := Mats.make("cx_swirl", SWIRL_SHADER, {"col": Color(0.42, 0.36, 0.28), "spd": 6.0})
	var md := _mi(dust, m_dust)
	md.scale = Vector3(1.0, 0.18, 1.0)
	md.position = Vector3(0, 0.6, 0)
	_tw.add_child(md)
	_tw_mats = [m_fo, m_fi, m_dust]
	# 黑洞：黑球（半径 radius）+ 倾斜 20° 的紫白吸积环（两层，转速不同）
	var hr := float((ChaosTable.find("black_hole")["p"] as Dictionary).get("radius", 4.0))
	_hole_n = _top(Node3D.new())
	var sph := SphereMesh.new()
	sph.radius = 1.0
	sph.height = 2.0
	sph.radial_segments = 32
	sph.rings = 16
	var core := _mi(sph, Mats.make("cx_hole", HOLE_SHADER))
	core.scale = Vector3.ONE * hr
	_hole_n.add_child(core)
	var tilt := Node3D.new()
	tilt.rotation.x = deg_to_rad(20.0)
	_hole_n.add_child(tilt)
	var ring := TorusMesh.new()
	ring.inner_radius = hr * 1.25
	ring.outer_radius = hr * 2.4
	ring.rings = 48
	ring.ring_segments = 6
	_hole_ring = _mi(ring, Mats.make("cx_swirl", SWIRL_SHADER, {"col": Color(0.75, 0.45, 1.0), "spd": 4.0}))
	_hole_ring.scale = Vector3(1.0, 0.08, 1.0)
	tilt.add_child(_hole_ring)
	var ring2 := TorusMesh.new()
	ring2.inner_radius = hr * 2.4
	ring2.outer_radius = hr * 3.6
	ring2.rings = 48
	ring2.ring_segments = 6
	_hole_ring2 = _mi(ring2, Mats.make("cx_swirl", SWIRL_SHADER, {"col": Color(0.45, 0.25, 0.85), "spd": 6.5, "a": 0.55}))
	_hole_ring2.scale = Vector3(1.0, 0.05, 1.0)
	tilt.add_child(_hole_ring2)
	# UFO：扁圆的盘（半径约 6）+ 顶上的发光罩 + 底下一圈转的彩灯 + 绿色光柱
	_ufo = _top(Node3D.new())
	var disc := SphereMesh.new()
	disc.radius = 1.0
	disc.height = 2.0
	disc.radial_segments = 32
	disc.rings = 12
	var m_disc := StandardMaterial3D.new()
	m_disc.albedo_color = Color(0.62, 0.64, 0.7)
	m_disc.metallic = 0.85
	m_disc.roughness = 0.25
	var dn := _mi(disc, m_disc)
	dn.scale = Vector3(6.0, 1.1, 6.0)
	_ufo.add_child(dn)
	var glow2 := Mats.make("item_glow2", ItemFx.GLOW2_SHADER)
	var dome_m := glow2.duplicate() as ShaderMaterial
	dome_m.set_shader_parameter("col", Color(0.4, 1.0, 0.6))
	dome_m.set_shader_parameter("core", 0.5)
	var dome := _mi(sph, dome_m)
	dome.scale = Vector3(2.4, 1.6, 2.4)
	dome.position = Vector3(0, 0.9, 0)
	_ufo.add_child(dome)
	var lights := TorusMesh.new()
	lights.inner_radius = 4.6
	lights.outer_radius = 5.4
	lights.rings = 32
	lights.ring_segments = 6
	var lr_m := glow2.duplicate() as ShaderMaterial
	lr_m.set_shader_parameter("rainbow", 1.0)
	lr_m.set_shader_parameter("core", 0.9)
	_ufo_ring = _mi(lights, lr_m)
	_ufo_ring.position = Vector3(0, -0.6, 0)
	_ufo.add_child(_ufo_ring)
	var cone := CylinderMesh.new()
	cone.top_radius = 2.2
	cone.bottom_radius = 4.0
	cone.height = 1.0
	cone.radial_segments = 20
	cone.rings = 1
	cone.cap_top = false
	cone.cap_bottom = false
	_ufo_beam = _mi(cone, Mats.make("cx_beam", BEAM_SHADER))
	_ufo_beam.top_level = true
	_ufo.add_child(_ufo_beam)
	# 炸弹：黑球 + 发红光的外壳（闪）+ 引信
	_bomb_n = _top(Node3D.new())
	var m_bomb := StandardMaterial3D.new()
	m_bomb.albedo_color = Color(0.03, 0.03, 0.035)
	m_bomb.metallic = 0.4
	m_bomb.roughness = 0.25
	var bb := _mi(sph, m_bomb)
	bb.scale = Vector3.ONE * 0.75
	_bomb_n.add_child(bb)
	_bomb_glow = glow2.duplicate() as ShaderMaterial
	_bomb_glow.set_shader_parameter("col", Color(1.0, 0.12, 0.05))
	_bomb_glow.set_shader_parameter("core", 0.6)
	var bg := _mi(sph, _bomb_glow)
	bg.scale = Vector3.ONE * 1.05
	_bomb_n.add_child(bg)
	var fuse := CylinderMesh.new()
	fuse.top_radius = 0.06
	fuse.bottom_radius = 0.1
	fuse.height = 0.5
	fuse.radial_segments = 6
	var fz := _mi(fuse, m_bomb)
	fz.position = Vector3(0, 0.85, 0)
	_bomb_n.add_child(fz)
	# 连体绳：一根发光的黄色圆柱（按两车拉长）
	var add_m := Mats.make("item_add", ItemFx.ADD_SHADER)
	var rope_m := add_m.duplicate() as ShaderMaterial
	rope_m.set_shader_parameter("col", Color(1.0, 0.85, 0.2))
	rope_m.set_shader_parameter("mode", 1)
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.0
	cyl.bottom_radius = 1.0
	cyl.height = 1.0
	cyl.radial_segments = 8
	cyl.rings = 1
	cyl.cap_top = false
	cyl.cap_bottom = false
	_rope = _top(_mi(cyl, rope_m))
	# 地狱火：火团（十字交叉的两个面）+ 车身上的火 + 一盏橙色灯
	var m_fire := Mats.make("cx_fire", FIRE_SHADER)
	for i in FIRE_N:
		var f := _top(Node3D.new())
		f.add_child(_mi(quad, m_fire))
		var f2 := _mi(quad, m_fire)
		f2.rotation.y = PI * 0.5
		f.add_child(f2)
		_fires.append(f)
	_body_fire = _top(Node3D.new())
	for k in 4:
		var fl := Node3D.new()
		fl.position = Vector3(-1.4 + float(k) * 0.95, 1.3, 0.0)
		var q1 := _mi(quad, m_fire)
		q1.scale = Vector3(1.6, 2.6, 1.0)
		fl.add_child(q1)
		var q2 := _mi(quad, m_fire)
		q2.scale = Vector3(1.6, 2.6, 1.0)
		q2.rotation.y = PI * 0.5
		fl.add_child(q2)
		_body_fire.add_child(fl)
	_body_light = OmniLight3D.new()
	_body_light.light_color = Color(1.0, 0.45, 0.12)
	_body_light.omni_range = 9.0
	_body_light.shadow_enabled = false
	_top(_body_light)
	# 反重力悬浮：每个槽一套（车底蓝光 + 四角往下喷的蓝焰）
	var m_disc2 := Mats.make("cx_disc", DISC_SHADER)
	var m_jet := Mats.make("item_flame", Items.FLAME_SHADER).duplicate() as ShaderMaterial
	m_jet.set_shader_parameter("tint", Color(0.2, 0.55, 1.0))
	var jet_mesh := CylinderMesh.new()
	jet_mesh.top_radius = 0.0
	jet_mesh.bottom_radius = 0.22
	jet_mesh.height = 1.2
	jet_mesh.radial_segments = 10
	jet_mesh.rings = 1
	for s in SLOTS:
		var st := _top(Node3D.new())
		var gd := _mi(plane, m_disc2)
		gd.scale = Vector3(6.0, 1.0, 3.6)
		gd.position = Vector3(0, 0.08, 0)
		st.add_child(gd)
		for c in [Vector2(1.5, -0.8), Vector2(1.5, 0.8), Vector2(-1.5, -0.8), Vector2(-1.5, 0.8)]:
			var jt := Node3D.new()
			jt.position = Vector3(c.x, 0.9, c.y)
			var jm := _mi(jet_mesh, m_jet)
			jm.rotation.z = PI                 # 圆柱轴 +Y 转到 −Y：粗的一头贴着车底、往下喷
			jm.position = Vector3(0, -0.6, 0)
			jt.add_child(jm)
			st.add_child(jt)
		_hov.append(st)
	# 跳伞：半球伞面（约 7 米宽）+ 四根伞绳
	_canopy = _top(_make_canopy())
	# 暴风雪：雪花（MultiMesh，顶点着色器绕镜头取模）
	var sm := MultiMesh.new()
	sm.transform_format = MultiMesh.TRANSFORM_3D
	sm.mesh = quad
	sm.instance_count = SNOW_N
	var sr := RandomNumberGenerator.new()
	sr.seed = 4242
	for i in SNOW_N:
		sm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(sr.randf() * 60.0, sr.randf() * 30.0, sr.randf() * 60.0)))
	_snow_mat = Mats.make("cx_snow", SNOW_SHADER)
	_snow = MultiMeshInstance3D.new()
	_snow.multimesh = sm
	_snow.material_override = _snow_mat
	_snow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_snow.custom_aabb = AABB(Vector3(-20000, -2000, -20000), Vector3(40000, 4000, 40000))
	_top(_snow)
	# 道具雨的箱子：和道具箱同一个网格 / 着色器
	var box := BoxMesh.new()
	box.size = Vector3(1.1, 1.1, 1.1)
	var box_m := Mats.make("item_box", Items.BOX_SHADER)
	for i in RAIN_N:
		_rain_nodes.append(_top(_mi(box, box_m)))
	# 警车的灯条（红 / 蓝）和两盏灯
	for i in 2:
		var lm := StandardMaterial3D.new()
		lm.albedo_color = Color(0.9, 0.1, 0.1) if i == 0 else Color(0.15, 0.3, 1.0)
		lm.emission_enabled = true
		lm.emission = lm.albedo_color
		var bx := BoxMesh.new()
		bx.size = Vector3(0.35, 0.16, 0.6)
		_pol_bar.append(_top(_mi(bx, lm)))
		var ol := OmniLight3D.new()
		ol.light_color = lm.albedo_color
		ol.omni_range = 14.0
		ol.shadow_enabled = false
		_pol_light.append(_top(ol))
	# 流星：火球 + 落点的红色警告圈
	var met_m := glow2.duplicate() as ShaderMaterial
	met_m.set_shader_parameter("col", Color(1.0, 0.45, 0.1))
	met_m.set_shader_parameter("core", 1.0)
	var warn_mesh := TorusMesh.new()
	warn_mesh.inner_radius = 0.9
	warn_mesh.outer_radius = 1.0
	warn_mesh.rings = 40
	warn_mesh.ring_segments = 4
	for i in METEOR_N:
		_met_nodes.append(_top(_mi(sph, met_m)))
		var wm := Mats.make("item_ring", Items.RING_SHADER).duplicate() as ShaderMaterial
		wm.set_shader_parameter("col", Color(1.0, 0.1, 0.05))
		_warn_nodes.append(_top(_mi(warn_mesh, wm)))

func _make_canopy() -> Node3D:
	var root := Node3D.new()
	var dome := SphereMesh.new()
	dome.radius = 3.5
	dome.height = 3.0
	dome.is_hemisphere = true
	dome.radial_segments = 24
	dome.rings = 8
	var cm := _mi(dome, Mats.make("cx_canopy", CANOPY_SHADER))
	cm.scale = Vector3(1.0, 0.55, 1.0)
	root.add_child(cm)
	var line_m := StandardMaterial3D.new()
	line_m.albedo_color = Color(0.85, 0.85, 0.85)
	var line := CylinderMesh.new()
	line.top_radius = 0.025
	line.bottom_radius = 0.025
	line.height = 1.0
	line.radial_segments = 4
	line.rings = 1
	for c in [Vector2(3.0, 1.6), Vector2(3.0, -1.6), Vector2(-3.0, 1.6), Vector2(-3.0, -1.6)]:
		var a := Vector3(c.x * 0.95, 0.0, c.y * 1.9)
		var b := Vector3(c.x * 0.35, -4.2, c.y * 0.45)
		var d := b - a
		var y := d.normalized()
		var x := y.cross(Vector3.FORWARD).normalized()
		var z := x.cross(y).normalized()
		var ln := _mi(line, line_m)
		ln.transform = Transform3D(Basis(x, y * d.length(), z), (a + b) * 0.5)
		root.add_child(ln)
	return root

# 预热（Chaos._warm_on，载入后几帧）：每种材质在镜头前很小地画几帧，第一次出效果时不编着色器
func warm(on: bool, at: Vector3) -> void:
	var tiny := Basis.from_scale(Vector3.ONE * 0.02)
	var nodes: Array = [_pad_boost[0], _pad_jump[0], _oil[0], _tw, _hole_n, _ufo, _bomb_n, _rope, _fires[0], _body_fire, _hov[0], _canopy, _rain_nodes[0], _met_nodes[0], _warn_nodes[0], _pol_bar[0]]
	for n in nodes:
		var nd: Node3D = n
		nd.visible = on
		if on:
			nd.global_transform = Transform3D(tiny, at)
	_fence_mi.visible = on
	_trail_mi.visible = on
	_snow.visible = on
	if on:
		_fence.set_instance_transform(0, Transform3D(tiny, at))
		_fence.visible_instance_count = 1
		_trail.set_instance_transform(0, Transform3D(tiny, at))
		_snow_mat.set_shader_parameter(&"a", 0.0)
	else:
		_fence.visible_instance_count = 0
		_trail.set_instance_transform(0, Transform3D(Basis.from_scale(Vector3.ONE * 0.0001), Vector3(0, -9000, 0)))

# 测试：所有节点都收起来了（strict：余波也停了，clear_all 之后；不 strict：效果到时后，人间大炮的制导、道具雨的箱子、
# 等 bomb_boom 的炸弹还可以在走）
func idle(strict := true) -> String:
	var bad: Array = []
	if id != "":
		bad.append("还有效果 " + id)
	if strict and (_cannon_until > 0.0 or not _rain_box.is_empty() or _bomb_linger > 0.0):
		bad.append("余波没停")
	var nodes: Array = [_tw, _hole_n, _ufo, _rope, _body_fire, _canopy, _fence_mi, _trail_mi, _snow]
	if strict:
		nodes.append(_bomb_n)
	for n in nodes:
		if (n as Node3D).visible:
			bad.append("%s 还开着" % String((n as Node3D).name))
	var pools: Array = [_pad_boost, _pad_jump, _oil, _fires, _hov, _met_nodes, _pol_bar]
	if strict:
		pools.append(_rain_nodes)
	for arr in pools:
		for n in arr:
			if (n as Node3D).visible:
				bad.append("池里有节点没收")
				break
	for m in _cv:
		for v in _cv[m]:
			if bool(v["busy"]) or (v["root"] as Node3D).visible:
				bad.append("车模 %s 没还" % String(m))
				break
	return ", ".join(bad)
