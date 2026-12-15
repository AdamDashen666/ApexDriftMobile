class_name ItemFx
extends Node3D
# 道具的画面（规格13 §1.2；“每个新道具在别人画面里也要看得出来”），Items 的子节点。
# 节点和材质全部在 _ready 里预先建池：比赛中不新建节点 / 材质，每帧只改变换、可见性和着色器参数（要各自不同参数的材质建池时各复制一份）；
# 池里没空闲的就不画（逻辑照常）。世界里的东西只画自己附近的（visibility_range_end = 300 米）。
# 全屏盖层（烟幕里的灰雾、墨汁、时光倒流、断电、超级氮气的速度线、万雷白闪）在 HUD 下面一层，没有效果时整个隐藏。
# 墨汁画面 ink_splat() 也给下一阶段的随机效果 ink 用（同一个画面，墨块数 / 覆盖率 / 时长 / 淡出时间作参数）。

const VIS_FAR := 300.0
const SPARK_N := 256
const MAX_SLOTS := 8
const INK_N := 10
const STAR_SPARK_DT := 0.03     # 无敌星 / 爆胎的火花间隔

# 发光球（护盾 / 闪光 / 电磁脉冲 / 冰冻弹 / 时光弹 / 无敌星的彩虹壳 / 保龄球）：边缘亮的加色，里外两面都画（镜头在球里也看得见）
const GLOW2_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform vec3 col : source_color = vec3(0.4, 0.8, 1.0);
uniform float a = 1.0;
uniform float core = 0.15;
uniform float rainbow = 0.0;
uniform float bands = 0.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
vec3 hsv(float h) { return clamp(abs(mod(h * 6.0 + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0, 0.0, 1.0); }
void fragment() {
	float f = pow(1.0 - abs(dot(NORMAL, VIEW)), 2.0);
	vec3 c = mix(col, hsv(fract(lp.y * 0.6 + lp.x * 0.25 + TIME * 0.9)), rainbow);
	float b = mix(1.0, 0.55 + 0.45 * sin(UV.y * 40.0 - TIME * 8.0), bands);
	ALBEDO = c * (f * 1.3 + core) * b * a;
}
"""

# 加色的条带（牵引光束 / 闪电 / 小旋风 / 弹簧 / 火焰拖尾）：mode 0 实心、1 沿长度流动的光带、2 旋涡、3 螺旋条纹、4 闪电（中间亮）
const ADD_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform vec3 col : source_color = vec3(1.0);
uniform float a = 1.0;
uniform int mode = 0;
void fragment() {
	float k = 1.0;
	if (mode == 1) {
		float edge = 1.0 - abs(UV.x * 2.0 - 1.0);
		float pulse = 0.5 + 0.5 * sin(UV.y * 31.4 + TIME * 13.0);
		float ends = smoothstep(0.0, 0.10, min(UV.y, 1.0 - UV.y));
		k = edge * edge * (0.35 + 0.55 * pulse) * ends * smoothstep(0.6, 2.8, -VERTEX.z);
	} else if (mode == 2) {
		float s = sin(UV.x * 18.85 + UV.y * 9.0 - TIME * 7.0);
		k = (0.25 + 0.75 * smoothstep(0.1, 1.0, s)) * (1.0 - UV.y * 0.5);
	} else if (mode == 3) {
		k = smoothstep(0.3, 0.1, abs(fract(UV.y * 7.0 + UV.x) - 0.5));
	} else if (mode == 4) {
		k = 0.6 + 0.4 * sin(TIME * 60.0 + UV.y * 30.0);
	}
	ALBEDO = col * k * a;
}
"""

# 胶水：绿色黏液（形状同油渍，按半径 rad 画，边缘会蠕动）
const GOO_SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;
uniform vec3 col : source_color = vec3(0.3, 0.85, 0.18);
uniform float rad = 4.5;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float r = length(lp.xz) / rad;
	float ang = atan(lp.z, lp.x);
	float wob = 0.07 * sin(ang * 6.0 + TIME * 0.7) + 0.04 * sin(ang * 11.0 - TIME * 1.1);
	float m = smoothstep(1.0 + wob, 0.86 + wob, r);
	ALBEDO = col * (0.55 + 0.25 * sin(r * 14.0 - TIME * 2.0));
	ROUGHNESS = 0.12;
	SPECULAR = 0.7;
	EMISSION = col * 0.35;
	ALPHA = m * 0.86;
}
"""

# 钉刺带：深色金属条，横向一排排亮的尖头，两头黄黑警示纹（网格 X = 深度方向、Z = 横跨路面）
const SPIKES_SHADER := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	vec2 g = vec2(lp.x / 0.3, lp.z / 0.3);
	vec2 f = fract(g) - 0.5;
	float tip = smoothstep(0.24, 0.06, length(f));
	float stripe = step(0.5, fract((lp.x + lp.z) * 1.5));
	float rim = smoothstep(0.85, 0.95, abs(lp.z) / 4.5);
	vec3 base = mix(vec3(0.07), mix(vec3(0.02), vec3(1.0, 0.78, 0.05), stripe), rim);
	ALBEDO = mix(base, vec3(0.85, 0.88, 0.95), tip * (1.0 - rim));
	METALLIC = 0.8;
	ROUGHNESS = 0.3;
	EMISSION = vec3(1.0, 0.45, 0.1) * tip * (0.5 + 0.3 * sin(TIME * 6.0));
}
"""

# 路障墙：橙白斜条纹、上下边发亮、闪（网格 X = 厚度、Y = 高、Z = 宽）
const BARRIER_SHADER := """
shader_type spatial;
render_mode unshaded, cull_back, shadows_disabled;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float s = step(0.5, fract((lp.z + lp.y) * 0.9));
	vec3 c = mix(vec3(1.0, 0.42, 0.04), vec3(1.0, 0.96, 0.92), s);
	float edge = smoothstep(0.38, 0.46, abs(lp.y) / 1.4);
	ALBEDO = c * (0.85 + 0.7 * edge) * (0.78 + 0.22 * sin(TIME * 7.0));
}
"""

# 烟幕：灰色大烟团（正对镜头的地方厚、边缘薄，慢慢翻滚）
const SMOKE_CLOUD_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_mix;
uniform float a = 1.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float f = abs(dot(NORMAL, VIEW));
	float n = 0.5 + 0.5 * sin(lp.x * 5.0 + TIME * 0.5) * sin(lp.y * 6.0 - TIME * 0.4) * sin(lp.z * 4.5 + TIME * 0.45);
	ALBEDO = vec3(0.56, 0.57, 0.59) * (0.85 + 0.25 * n);
	ALPHA = clamp(pow(f, 1.4) * (0.6 + 0.4 * n), 0.0, 1.0) * 0.82 * a;
}
"""

# 每个喷口一张面片，实例的 +X 指向喷射方向。沿喷口轴观察时也给焰心留出宽度。
const BOOST_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, blend_add;
uniform vec3 tint : source_color = vec3(0.20, 0.58, 1.0);
uniform float mega = 0.0;
varying float phase;
varying float intensity;
void vertex() {
	vec3 nozzle = MODELVIEW_MATRIX[3].xyz;
	vec3 axis = MODELVIEW_MATRIX[0].xyz;
	vec3 eye = -nozzle / max(length(nozzle), 0.001);
	vec3 side = cross(eye, axis);
	float span = length(side);
	side = span > 0.0001 ? side / span : vec3(0.0, 1.0, 0.0);
	phase = TIME * 29.0 + float(INSTANCE_ID) * 2.4;
	float reach = (0.84 + 0.55 * mega) * (1.0 + 0.065 * sin(phase) + 0.04 * sin(phase * 1.7));
	float radius = (0.105 + 0.038 * mega) * length(MODELVIEW_MATRIX[1].xyz);
	float head_on = 1.0 - smoothstep(0.0, 0.28, span / max(length(axis), 0.001));
	vec3 along = axis * reach + cross(side, eye) * radius * head_on;
	vec3 p = nozzle + along * (UV.x - 0.07) + side * (VERTEX.y * 2.0 * radius);
	intensity = smoothstep(0.65, 2.25, -p.z) * (1.0 - 0.35 * head_on);
	POSITION = PROJECTION_MATRIX * vec4(p, 1.0);
}
void fragment() {
	float u = UV.x;
	float ripple = sin(19.0 * u - phase) * u;
	float r = abs(UV.y * 2.0 - 1.0 + ripple * 0.12);
	float tail = 1.0 - smoothstep(0.05, 1.0, u);
	float envelope = smoothstep(0.0, 0.11, u) * tail;
	float halo = 1.0 - smoothstep(0.0, 0.95 - u * 0.42, r);
	float core = 1.0 - smoothstep(0.0, 0.48 - u * 0.37, r);
	vec3 flame = tint * (halo * 0.68 + core * (0.60 + 0.26 * ripple));
	flame += vec3(0.50, 0.57, 0.65) * core * core * (1.0 - smoothstep(0.1, 0.47, u));
	ALBEDO = flame * envelope * intensity;
}
"""

# 火花 / 星光 / 碎片：朝向镜头的小光点（MultiMesh，实例颜色 = 颜色和亮度，INSTANCE_CUSTOM.x = 大小）
const SPARK_SHADER := """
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
	float k = smoothstep(1.0, 0.0, d);
	ALBEDO = COLOR.rgb * k * k * COLOR.a * 1.6;
}
"""

# 全屏盖层（canvas_item，HUD 下面一层）：烟幕灰雾、墨汁、时光倒流（紫色暗角 + 扫描线）、断电（蓝色边缘闪）、速度线、白闪
const OVERLAY_SHADER := """
shader_type canvas_item;
render_mode unshaded;
uniform float smoke = 0.0;
uniform float flash = 0.0;
uniform float rewind = 0.0;
uniform float emp = 0.0;
uniform float speed = 0.0;
uniform float ink_a = 0.0;
uniform float ink_t = 0.0;
uniform vec4 ink0 = vec4(0.0);
uniform vec4 ink1 = vec4(0.0);
uniform vec4 ink2 = vec4(0.0);
uniform vec4 ink3 = vec4(0.0);
uniform vec4 ink4 = vec4(0.0);
uniform vec4 ink5 = vec4(0.0);
uniform vec4 ink6 = vec4(0.0);
uniform vec4 ink7 = vec4(0.0);
uniform vec4 ink8 = vec4(0.0);
uniform vec4 ink9 = vec4(0.0);
float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
// 一个墨块：中心 (x, y)（屏幕 0–1，y 向下）、半径 r（占屏幕高）、种子 w。几个圆叠成不规则形状，下面挂几道往下流的墨
float blob(vec2 p, vec4 b, float asp) {
	if (b.z <= 0.0) {
		return 0.0;
	}
	float r = b.z;
	vec2 c = vec2(b.x * asp, b.y + ink_t * 0.010 * (0.5 + fract(b.w * 7.13)));
	vec2 d = p - c;
	float m = length(d) / r;
	vec2 o1 = vec2(cos(b.w * 6.283), sin(b.w * 6.283)) * r * 0.6;
	vec2 o2 = vec2(cos(b.w * 9.1 + 2.0), sin(b.w * 9.1 + 2.0)) * r * 0.55;
	vec2 o3 = vec2(cos(b.w * 4.3 + 4.0), sin(b.w * 4.3 + 4.0)) * r * 0.7;
	m = min(m, length(d - o1) / (r * 0.55));
	m = min(m, length(d - o2) / (r * 0.45));
	m = min(m, length(d - o3) / (r * 0.3));
	float body = smoothstep(1.03, 0.96, m);
	float drip = 0.0;
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		float dx = abs(d.x - r * (fract(b.w * (3.7 + fi * 1.9)) - 0.5) * 1.4);
		float len = r * (0.5 + 1.1 * fract(b.w * (5.3 + fi * 2.3))) + ink_t * 0.02;
		drip = max(drip, step(0.0, d.y) * step(d.y, len) * smoothstep(r * 0.07, r * 0.04, dx));
	}
	return max(body, drip);
}
void fragment() {
	vec2 res = 1.0 / SCREEN_PIXEL_SIZE;
	float asp = res.x / res.y;
	vec2 uv = SCREEN_UV;
	vec2 p = vec2(uv.x * asp, uv.y);
	vec2 q = (uv - 0.5) * vec2(asp, 1.0);
	vec3 c = vec3(0.0);
	float a = 0.0;
	if (smoke > 0.0) {
		float n = 0.5 + 0.5 * sin(p.x * 7.0 + TIME * 0.8) * sin(p.y * 9.0 - TIME * 0.6);
		float la = clamp(smoke * (0.84 + 0.16 * n), 0.0, 1.0);
		c = c * (1.0 - la) + vec3(0.58, 0.59, 0.61) * la;
		a = la + a * (1.0 - la);
	}
	if (ink_a > 0.0) {
		float m = blob(p, ink0, asp);
		m = max(m, blob(p, ink1, asp));
		m = max(m, blob(p, ink2, asp));
		m = max(m, blob(p, ink3, asp));
		m = max(m, blob(p, ink4, asp));
		m = max(m, blob(p, ink5, asp));
		m = max(m, blob(p, ink6, asp));
		m = max(m, blob(p, ink7, asp));
		m = max(m, blob(p, ink8, asp));
		m = max(m, blob(p, ink9, asp));
		float la = m * ink_a;
		vec3 ic = vec3(0.05, 0.025, 0.08) + vec3(0.04, 0.02, 0.06) * hash(floor(uv * 180.0));
		c = c * (1.0 - la) + ic * la;
		a = la + a * (1.0 - la);
	}
	if (rewind > 0.0) {
		float vig = smoothstep(0.3, 0.95, length(q));
		float scan = 0.5 + 0.5 * sin(uv.y * res.y * 0.45 + TIME * 40.0);
		float la = clamp(rewind * (0.18 + 0.55 * vig) * (0.7 + 0.3 * scan), 0.0, 1.0);
		c = c * (1.0 - la) + vec3(0.62, 0.22, 1.0) * la;
		a = la + a * (1.0 - la);
	}
	if (emp > 0.0) {
		float edge = smoothstep(0.42, 0.95, length(q));
		float fl = 0.4 + 0.6 * step(0.5, fract(TIME * 9.0));
		float la = clamp(emp * edge * fl * 0.8, 0.0, 1.0);
		c = c * (1.0 - la) + vec3(0.3, 0.6, 1.0) * la;
		a = la + a * (1.0 - la);
	}
	if (speed > 0.0) {
		float r = length(q);
		float ang = atan(q.y, q.x);
		float sector = (ang + 3.1416) / 6.2832 * 128.0;
		float h = hash(vec2(floor(sector), 1.7));
		float mv = fract(r * 2.5 - TIME * 3.5 + h * 7.0);
		float line = 1.0 - smoothstep(0.0, 0.12, abs(fract(sector) - 0.5));
		float trail = smoothstep(0.0, 0.30, mv) * (1.0 - smoothstep(0.30, 0.52, mv));
		float la = speed * step(0.60, h) * smoothstep(0.32, 0.69, r) * line * trail * 0.44;
		c = c * (1.0 - la) + vec3(0.78, 0.65, 1.0) * la;
		a = la + a * (1.0 - la);
	}
	if (flash > 0.0) {
		float la = clamp(flash, 0.0, 1.0);
		c = c * (1.0 - la) + vec3(1.0) * la;
		a = la + a * (1.0 - la);
	}
	COLOR = vec4(a > 0.0001 ? c / a : vec3(0.0), a);
}
"""

var items: Items
var _pools := {}                  # 类型 -> [节点…]（meta "busy"）
var _fx: Array = []               # 一次性的东西：{k, n, t0, life, ...}
var _sets: Array = []             # 每个槽一套车身特效（护盾、氮气火焰、超级氮气火焰、无敌星壳、弹簧、光束、冰块）
var _vict := {}                   # 槽 -> {ice0, ice1, sq0, sq1, sh0, sh1}：别人中了冰冻 / 铁砧 / 万雷，按本地时刻画（别人那边自己判）
var _ink_until := 0.0
var _ink_dur := 1.0
var _ink_fade := 1.0
var _ink_t0 := 0.0
var _rewind_until := 0.0
var _flash := 0.0
var _speed := 0.0
var _smoke_a := 0.0
var _over_on := false
var _emp_was := false
var _head_keep := false
var _fov_add := 0.0
var _star_t := 0.0
var _hit_t := 0.0
# 火花
var _sp: MultiMesh
var _sp_pos := PackedVector3Array()
var _sp_vel := PackedVector3Array()
var _sp_age := PackedFloat32Array()
var _sp_life := PackedFloat32Array()
var _sp_size := PackedFloat32Array()
var _sp_col := PackedColorArray()
var _sp_head := 0
var _rng := RandomNumberGenerator.new()
# 网格 / 材质（共用的）
var _layer: CanvasLayer
var _over: ColorRect
var _omat: ShaderMaterial
var _m_glow: ShaderMaterial       # 护盾（v2.12 的 item_glow）
var _flame_colors: Array[ShaderMaterial] = []
var _exhausts: Dictionary = {}
var _m_mega: ShaderMaterial
var _m_star: ShaderMaterial
var _m_spring: ShaderMaterial
var _m_ice: ShaderMaterial
var _m_beam: ShaderMaterial
var _sphere: SphereMesh
var _cyl: CylinderMesh

func _ready() -> void:
	_rng.randomize()
	_build()

# ------------------------------------------------------------------ 建池
func _mi(mesh: Mesh, mat: Material) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.visibility_range_end = VIS_FAR
	return m

func _add_pool(kind: String, n: int, make: Callable) -> void:
	var arr: Array = []
	for i in n:
		var nd: Node3D = make.call()
		nd.top_level = true
		nd.visible = false
		nd.set_meta("busy", false)
		add_child(nd)
		arr.append(nd)
	_pools[kind] = arr

func _take(kind: String) -> Node3D:
	if not _pools.has(kind):
		return null
	for nd in _pools[kind]:
		var n: Node3D = nd
		if not bool(n.get_meta("busy")):
			n.set_meta("busy", true)
			return n
	return null

func release(nd: Variant) -> void:
	if nd == null or not is_instance_valid(nd):
		return
	var n := nd as Node3D
	if n == null:
		return
	n.visible = false
	n.set_meta("busy", false)

# 每款车只建一份喷口布局，所有玩家共用。无排气车型从车尾中央喷射。
func _build_exhausts() -> void:
	var quad := QuadMesh.new()
	for info in GameData.cars:
		var ports: Array = info.get("exhaust", [])
		var layout := MultiMesh.new()
		layout.transform_format = MultiMesh.TRANSFORM_3D
		layout.mesh = quad
		layout.instance_count = maxi(1, ports.size())
		for i in layout.instance_count:
			var pos := Vector3(-float(info.get("length", 4.5)) * 0.5, 0.35, 0.0)
			if not ports.is_empty():
				var port: Array = ports[i]
				pos = Vector3(port[0], port[1], port[2])
			var yaw := -signf(pos.z) * PI * 0.5 if pos.x > -0.6 else PI
			layout.set_instance_transform(i, Transform3D(Basis(Vector3.UP, yaw), pos))
		_exhausts[info.id] = layout

func _build() -> void:
	_sphere = SphereMesh.new()
	_sphere.radius = 1.0
	_sphere.height = 2.0
	_sphere.radial_segments = 24
	_sphere.rings = 12
	_cyl = CylinderMesh.new()
	_cyl.top_radius = 1.0
	_cyl.bottom_radius = 1.0
	_cyl.height = 1.0
	_cyl.radial_segments = 10
	_cyl.rings = 1
	_cyl.cap_top = false
	_cyl.cap_bottom = false
	# ---- 地上的东西
	var oil_mesh := CylinderMesh.new()
	oil_mesh.top_radius = Items.OIL_R
	oil_mesh.bottom_radius = Items.OIL_R
	oil_mesh.height = 0.02
	oil_mesh.radial_segments = 40
	oil_mesh.rings = 1
	var oil_mat := Mats.make("item_oil", Items.OIL_SHADER)
	_add_pool("oil", 12, func(): return _mi(oil_mesh, oil_mat))
	var mine_mesh := CylinderMesh.new()
	mine_mesh.top_radius = 0.34
	mine_mesh.bottom_radius = 0.46
	mine_mesh.height = 0.22
	mine_mesh.radial_segments = 20
	var mine_mat := Mats.make("item_mine", Items.MINE_SHADER)
	_add_pool("mine", 12, func(): return _mi(mine_mesh, mine_mat.duplicate() as ShaderMaterial))
	var sp: Dictionary = Items.prm("spikes")
	var spk_mesh := BoxMesh.new()
	spk_mesh.size = Vector3(float(sp["depth"]), 0.12, float(sp["width"]))
	var spk_mat := Mats.make("item_spikes", SPIKES_SHADER)
	_add_pool("spikes", 12, func(): return _mi(spk_mesh, spk_mat))
	var glue_r := Items.pf("glue", "radius", 4.5)
	var glue_mesh := CylinderMesh.new()
	glue_mesh.top_radius = glue_r
	glue_mesh.bottom_radius = glue_r
	glue_mesh.height = 0.02
	glue_mesh.radial_segments = 40
	glue_mesh.rings = 1
	var glue_mat := Mats.make("item_goo", GOO_SHADER, {"rad": glue_r})
	_add_pool("glue", 12, func(): return _mi(glue_mesh, glue_mat))
	var fbox_mesh := BoxMesh.new()
	fbox_mesh.size = Vector3(1.1, 1.1, 1.1)
	var fbox_mat := Mats.make("item_box", Items.BOX_SHADER).duplicate() as ShaderMaterial
	fbox_mat.set_shader_parameter("fake", 1.0)
	_add_pool("fake_box", 12, func(): return _mi(fbox_mesh, fbox_mat))
	var bp: Dictionary = Items.prm("barrier")
	var bar_mesh := BoxMesh.new()
	bar_mesh.size = Vector3(0.3, float(bp["height"]), float(bp["width"]))
	var bar_mat := Mats.make("item_barrier", BARRIER_SHADER)
	_add_pool("barrier", 12, func(): return _mi(bar_mesh, bar_mat))
	var smk_mat := Mats.make("item_smoke", SMOKE_CLOUD_SHADER)
	_add_pool("smoke", 6, func():
		var root := Node3D.new()
		var m := smk_mat.duplicate() as ShaderMaterial
		for i in 3:
			var s := _mi(_sphere, m)
			root.add_child(s)
		return root)
	# ---- 一次性 / 飞行中的
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.92
	ring_mesh.outer_radius = 1.0
	ring_mesh.rings = 48
	ring_mesh.ring_segments = 6
	var ring_mat := Mats.make("item_ring", Items.RING_SHADER)
	_add_pool("ring", 6, func(): return _mi(ring_mesh, ring_mat.duplicate() as ShaderMaterial))
	var glow2 := Mats.make("item_glow2", GLOW2_SHADER)
	_add_pool("flash", 16, func(): return _mi(_sphere, glow2.duplicate() as ShaderMaterial))
	_add_pool("emp", 4, func(): return _mi(_sphere, glow2.duplicate() as ShaderMaterial))
	_add_pool("orb", 8, func(): return _mi(_sphere, glow2.duplicate() as ShaderMaterial))
	var bowl_mat := glow2.duplicate() as ShaderMaterial
	bowl_mat.set_shader_parameter("col", Items.COLORS["bowling"])
	bowl_mat.set_shader_parameter("core", 0.55)
	bowl_mat.set_shader_parameter("bands", 1.0)
	var br := Items.pf("bowling", "radius", 1.6)
	_add_pool("bowling", 6, func():
		var b := _mi(_sphere, bowl_mat)
		b.scale = Vector3.ONE * br
		return b)
	var add_mat := Mats.make("item_add", ADD_SHADER)
	var tw_mesh := CylinderMesh.new()
	tw_mesh.top_radius = 3.2
	tw_mesh.bottom_radius = 0.7
	tw_mesh.height = 12.0
	tw_mesh.radial_segments = 16
	tw_mesh.rings = 4
	tw_mesh.cap_top = false
	tw_mesh.cap_bottom = false
	var tw_in := CylinderMesh.new()
	tw_in.top_radius = 1.6
	tw_in.bottom_radius = 0.3
	tw_in.height = 11.0
	tw_in.radial_segments = 12
	tw_in.rings = 2
	tw_in.cap_top = false
	tw_in.cap_bottom = false
	var dust := TorusMesh.new()
	dust.inner_radius = 1.8
	dust.outer_radius = 3.6
	dust.rings = 24
	dust.ring_segments = 6
	_add_pool("twister", 6, func():
		var root := Node3D.new()
		var m := add_mat.duplicate() as ShaderMaterial
		m.set_shader_parameter("col", Color(0.62, 0.56, 0.45))
		m.set_shader_parameter("mode", 2)
		var o := _mi(tw_mesh, m)
		o.position = Vector3(0, 6.0, 0)
		root.add_child(o)
		var m2 := m.duplicate() as ShaderMaterial
		m2.set_shader_parameter("col", Color(0.85, 0.8, 0.7))
		var i2 := _mi(tw_in, m2)
		i2.position = Vector3(0, 5.5, 0)
		root.add_child(i2)
		var m3 := add_mat.duplicate() as ShaderMaterial
		m3.set_shader_parameter("col", Color(0.45, 0.38, 0.28))
		var d := _mi(dust, m3)
		d.scale = Vector3(1.0, 0.25, 1.0)
		d.position = Vector3(0, 0.3, 0)
		root.add_child(d)
		root.set_meta("mats", [m, m2, m3])
		return root)
	var bolt_mesh := _bolt_mesh()
	_add_pool("bolt", 10, func():
		var m := add_mat.duplicate() as ShaderMaterial
		m.set_shader_parameter("col", Color(0.85, 0.9, 1.0))
		m.set_shader_parameter("mode", 4)
		return _mi(bolt_mesh, m))
	var ms_body := CapsuleMesh.new()
	ms_body.radius = 0.17
	ms_body.height = 1.4
	ms_body.radial_segments = 10
	ms_body.rings = 2
	var ms_mat := StandardMaterial3D.new()
	ms_mat.albedo_color = Color(0.92, 0.92, 0.95)
	ms_mat.emission_enabled = true
	ms_mat.emission = Color(1.0, 0.25, 0.15)
	ms_mat.emission_energy_multiplier = 1.5
	var ms_fl := CylinderMesh.new()
	ms_fl.top_radius = 0.0
	ms_fl.bottom_radius = 0.2
	ms_fl.height = 1.0
	ms_fl.radial_segments = 8
	ms_fl.rings = 1
	var ms_fl_mat := add_mat.duplicate() as ShaderMaterial
	ms_fl_mat.set_shader_parameter("col", Color(1.0, 0.6, 0.2))
	_add_pool("missile", 8, func():
		var root := Node3D.new()
		root.add_child(_mi(ms_body, ms_mat))
		var f := _mi(ms_fl, ms_fl_mat)
		f.position = Vector3(0, -1.1, 0)
		f.rotation.z = PI
		root.add_child(f)
		return root)
	var anv_mat := StandardMaterial3D.new()
	anv_mat.albedo_color = Color(0.16, 0.16, 0.18)
	anv_mat.metallic = 0.85
	anv_mat.roughness = 0.35
	var anv_a := BoxMesh.new()
	anv_a.size = Vector3(1.0, 0.7, 0.75)
	var anv_b := BoxMesh.new()
	anv_b.size = Vector3(2.0, 0.35, 0.9)
	var anv_c := CylinderMesh.new()
	anv_c.top_radius = 0.0
	anv_c.bottom_radius = 0.3
	anv_c.height = 0.8
	anv_c.radial_segments = 8
	_add_pool("anvil", 6, func():
		var root := Node3D.new()
		root.add_child(_mi(anv_a, anv_mat))
		var t := _mi(anv_b, anv_mat)
		t.position = Vector3(0, 0.52, 0)
		root.add_child(t)
		var h := _mi(anv_c, anv_mat)
		h.position = Vector3(1.35, 0.52, 0)
		h.rotation.z = -PI * 0.5
		root.add_child(h)
		return root)
	# ---- 每个槽一套车身特效
	_m_glow = Mats.make("item_glow", Items.GLOW_SHADER)
	_build_exhausts()
	_flame_colors = [Mats.make("item_boost", BOOST_SHADER)]
	for i in range(1, 4):
		_flame_colors.append(Mats.make("item_boost", BOOST_SHADER, {"tint": Car.KIT_COLORS[i]}))
	_m_mega = Mats.make("item_boost", BOOST_SHADER, {"tint": Color(0.59, 0.29, 1.0), "mega": 1.0})
	_m_star = glow2.duplicate() as ShaderMaterial
	_m_star.set_shader_parameter("rainbow", 1.0)
	_m_star.set_shader_parameter("core", 0.22)
	_m_spring = add_mat.duplicate() as ShaderMaterial
	_m_spring.set_shader_parameter("col", Color(1.0, 0.85, 0.3))
	_m_spring.set_shader_parameter("mode", 3)
	_m_beam = add_mat.duplicate() as ShaderMaterial
	_m_beam.set_shader_parameter("col", Items.COLORS["tow"])
	_m_beam.set_shader_parameter("mode", 1)
	_m_ice = Mats.make("chaos_ice", Chaos.ICE_SHADER)
	var beam_mesh := QuadMesh.new()
	var box1 := BoxMesh.new()
	box1.size = Vector3.ONE
	for s in MAX_SLOTS:
		var root := Node3D.new()
		root.top_level = true
		root.visible = false
		add_child(root)
		var sh := _mi(_sphere, _m_glow)
		sh.scale = Vector3(2.85, 1.25, 1.55)
		sh.position = Vector3(0, 0.75, 0)
		root.add_child(sh)
		var star := _mi(_sphere, _m_star)
		star.scale = Vector3(3.0, 1.35, 1.7)
		star.position = Vector3(0, 0.75, 0)
		root.add_child(star)
		var boost := MultiMeshInstance3D.new()
		boost.multimesh = _exhausts[GameData.cars[0].id]
		boost.material_override = _flame_colors[0]
		boost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		boost.visibility_range_end = VIS_FAR
		boost.custom_aabb = AABB(Vector3(-4.5, -0.3, -2.7), Vector3(5.0, 1.6, 5.4))
		root.add_child(boost)
		var spr := _mi(_cyl, _m_spring)
		spr.visible = false
		root.add_child(spr)
		var beam := _mi(beam_mesh, _m_beam)
		beam.top_level = true
		beam.visible = false
		add_child(beam)
		var ice := _mi(box1, _m_ice)
		ice.top_level = true
		ice.visible = false
		add_child(ice)
		_sets.append({"root": root, "shield": sh, "star": star, "boost": boost, "spring": spr, "spring_t": -1.0,
			"beam": beam, "ice": ice, "puff": 0.0})
	# ---- 火花（MultiMesh，环形缓冲）
	_sp = MultiMesh.new()
	_sp.transform_format = MultiMesh.TRANSFORM_3D
	_sp.use_colors = true
	_sp.use_custom_data = true
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	q.material = Mats.make("item_spark", SPARK_SHADER)
	_sp.mesh = q
	_sp.instance_count = SPARK_N
	_sp.visible_instance_count = 0
	var spi := MultiMeshInstance3D.new()
	spi.multimesh = _sp
	spi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	spi.custom_aabb = AABB(Vector3(-6000, -300, -6000), Vector3(12000, 1500, 12000))
	add_child(spi)
	_sp_pos.resize(SPARK_N)
	_sp_vel.resize(SPARK_N)
	_sp_age.resize(SPARK_N)
	_sp_life.resize(SPARK_N)
	_sp_size.resize(SPARK_N)
	_sp_col.resize(SPARK_N)
	for i in SPARK_N:
		_sp_age[i] = 99.0
		_sp_life[i] = 1.0
	# ---- 全屏盖层
	_layer = CanvasLayer.new()
	_layer.layer = -1                 # 在 HUD 下面（同随机效果的盖层）
	add_child(_layer)
	_over = ColorRect.new()
	_over.set_anchors_preset(Control.PRESET_FULL_RECT)
	_over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_omat = ShaderMaterial.new()
	_omat.shader = Mats._shader("item_overlay", OVERLAY_SHADER)
	_over.material = _omat
	_over.visible = false
	_layer.add_child(_over)

# 闪电：竖直的锯齿带（两条互相垂直的带子，从哪个方向看都看得见），高 1（按高度缩放），底在原点
func _bolt_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r := RandomNumberGenerator.new()
	r.seed = 77
	var pts: Array = []
	var x := 0.0
	var z := 0.0
	for i in 13:
		var y := float(i) / 12.0
		pts.append(Vector3(x, y, z))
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

var _warmup_box: MeshInstance3D

# 预热（Items.start，载入时）：每种画面在镜头前很小地画 2 帧，让着色器在载入时编好
func warmup(box_mesh: Mesh, box_mat: Material) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var at: Vector3 = cam.global_transform * Vector3(0.0, -0.4, -3.0)
	var tiny := Basis.from_scale(Vector3.ONE * 0.02)
	var used: Array = []
	for k in _pools:
		var n := _take(String(k))
		if n != null:
			n.global_transform = Transform3D(tiny, at)
			n.visible = true
			used.append(n)
	for st in _sets:
		var root: Node3D = st["root"]
		root.global_transform = Transform3D(tiny, at)
		root.visible = true
		for c in root.get_children():
			(c as Node3D).visible = true
		for k2 in ["beam", "ice"]:
			var n2: Node3D = st[k2]
			n2.global_transform = Transform3D(tiny, at)
			n2.visible = true
	var bx := MeshInstance3D.new()
	_warmup_box = bx
	bx.mesh = box_mesh
	bx.material_override = box_mat
	bx.top_level = true
	add_child(bx)
	bx.global_transform = Transform3D(tiny, at)
	_over.visible = true
	_omat.set_shader_parameter(&"smoke", 0.002)
	spark(at, Vector3.ZERO, Color(0.01, 0.01, 0.01), 0.01, 0.1)
	for _f in 2:
		await get_tree().process_frame
		# 快速退房重进时，上一局的协程不能释放新一局借用的特效。
		if _warmup_box != bx:
			return
	_warmup_box = null
	for n in used:
		release(n)
	for st in _sets:
		_set_off(st)
	bx.queue_free()
	_omat.set_shader_parameter(&"smoke", 0.0)
	_over_on = false
	_over.visible = false

func clear() -> void:
	if is_instance_valid(_warmup_box):
		_warmup_box.queue_free()
	_warmup_box = null
	for k in _pools:
		for nd in _pools[k]:
			release(nd)
	_fx.clear()
	_vict.clear()
	for st in _sets:
		_set_off(st)
		st["spring_t"] = -1.0
	for i in SPARK_N:
		_sp_age[i] = 99.0
	_sp.visible_instance_count = 0
	_ink_until = 0.0
	_rewind_until = 0.0
	_flash = 0.0
	_speed = 0.0
	_smoke_a = 0.0
	_fov_add = 0.0
	var cam := _cam()
	if cam != null:
		cam.item_fov_add = 0.0
	_over_apply(true)

func _set_off(st: Dictionary) -> void:
	(st["root"] as Node3D).visible = false
	(st["boost"] as Node3D).visible = false
	(st["beam"] as Node3D).visible = false
	(st["ice"] as Node3D).visible = false

func _cam() -> Cam:
	var m: Node = items.main if items != null else null
	var c: Variant = m.get("cam") if m != null else null
	return c as Cam if c is Cam else null

# ------------------------------------------------------------------ 地上的东西
func hazard_node(kind: String, pos: Vector3, d: Vector3) -> Node3D:
	var n := _take(kind)
	if n == null:
		return null
	var up := Vector3.UP
	var r := Vector3(-d.z, 0.0, d.x)
	match kind:
		"oil":
			n.global_transform = Transform3D(Basis(Vector3.UP, _rng.randf() * TAU), pos + Vector3(0, 0.035, 0))
		"mine":
			n.global_transform = Transform3D(Basis(Vector3.UP, _rng.randf() * TAU), pos + Vector3(0, 0.11, 0))
			((n as MeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("armed", 0.0)
		"spikes":
			n.global_transform = Transform3D(Basis(d, up, r), pos + Vector3(0, 0.06, 0))
		"glue":
			n.global_transform = Transform3D(Basis(Vector3.UP, _rng.randf() * TAU), pos + Vector3(0, 0.03, 0))
		"fake_box":
			n.global_transform = Transform3D(Basis.IDENTITY, pos + Vector3(0, 1.0, 0))
		"barrier":
			var h := Items.pf("barrier", "height", 1.4)
			n.global_transform = Transform3D(Basis(d, up, r), pos + Vector3(0, h * 0.5, 0))
		"smoke":
			var sp: Dictionary = Items.prm("smoke")
			var rad := float(sp["radius"])
			var hh := float(sp["height"])
			n.global_transform = Transform3D(Basis.IDENTITY, pos)
			var ch := n.get_children()
			var sc := [Vector3(rad * 0.85, hh * 0.55, rad * 0.85), Vector3(rad * 0.6, hh * 0.45, rad * 0.6), Vector3(rad * 0.55, hh * 0.4, rad * 0.55)]
			var of := [Vector3(0, hh * 0.45, 0), Vector3(rad * 0.35, hh * 0.35, rad * 0.2), Vector3(-rad * 0.3, hh * 0.3, -rad * 0.25)]
			for i in mini(3, ch.size()):
				var c3 := ch[i] as Node3D
				c3.scale = sc[i]
				c3.position = of[i]
			_smoke_alpha(n, 0.0)
	n.visible = true
	return n

func _smoke_alpha(n: Node3D, a: float) -> void:
	var ch := n.get_child(0) as MeshInstance3D
	if ch != null:
		(ch.material_override as ShaderMaterial).set_shader_parameter("a", a)

# 地上的东西每帧（Items._process）：雷的待发灯、假道具箱转 / 浮、烟幕淡入淡出
func hazard_tick(h: Dictionary, _dt: float) -> void:
	var n: Variant = h["node"]
	if n == null or not is_instance_valid(n):
		return
	var nd := n as Node3D
	var age := float(h["age"])
	match String(h["kind"]):
		"mine":
			((nd as MeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("armed", 1.0 if age >= Items.MINE_ARM else 0.0)
		"fake_box":
			var p: Vector3 = h["pos"]
			nd.rotation = Vector3(0.35, age * 1.6, 0.25)
			nd.global_position = p + Vector3(0, 1.0 + 0.12 * sin(age * 3.0 + p.x), 0)
		"smoke":
			var ttl := float(h["ttl"])
			var fade := Items.pf("smoke", "fade", 3.0)
			_smoke_alpha(nd, clampf(age / 0.6, 0.0, 1.0) * clampf((ttl - age) / maxf(fade, 0.1), 0.0, 1.0))

# ------------------------------------------------------------------ 一次性的东西
func flash(pos: Vector3, col: Color, size: float, life: float) -> void:
	var n := _take("flash")
	if n == null:
		return
	var m := (n as MeshInstance3D).material_override as ShaderMaterial
	m.set_shader_parameter("col", col)
	m.set_shader_parameter("core", 0.6)
	m.set_shader_parameter("a", 1.0)
	n.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * size * 0.3), pos)
	n.visible = true
	_fx.append({"k": "flash", "n": n, "t0": Net.now(), "life": life, "size": size})
	sparks_burst(pos, 10, col)

func pulse_ring(pos: Vector3, col: Color, r: float) -> void:
	var n := _take("ring")
	if n == null:
		return
	((n as MeshInstance3D).material_override as ShaderMaterial).set_shader_parameter("col", col)
	n.global_transform = Transform3D(Basis.from_scale(Vector3(2.0, 6.0, 2.0)), pos + Vector3(0, 0.6, 0))
	n.visible = true
	_fx.append({"k": "ring", "n": n, "t0": Net.now(), "life": 0.5, "size": r})

func emp_at(pos: Vector3, r: float, expand: float) -> void:
	var n := _take("emp")
	if n == null:
		return
	var m := (n as MeshInstance3D).material_override as ShaderMaterial
	m.set_shader_parameter("col", Items.COLORS["emp"])
	m.set_shader_parameter("core", 0.08)
	m.set_shader_parameter("bands", 1.0)
	n.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * 0.5), pos + Vector3(0, 0.8, 0))
	n.visible = true
	_fx.append({"k": "emp", "n": n, "t0": Net.now(), "life": expand + 0.7, "size": r, "grow": maxf(expand, 0.05)})
	pulse_ring(pos, Items.COLORS["emp"], r)

func explode(pos: Vector3, col: Color) -> void:
	flash(pos, Color(1.0, 0.55, 0.2), 6.0, 0.45)
	sparks_burst(pos, 24, col)
	_puffs(pos, 6)

func debris(pos: Vector3, d: Vector3, col: Color) -> void:
	for i in 26:
		var v := d * _rng.randf_range(4.0, 12.0) + Vector3(_rng.randf_range(-5, 5), _rng.randf_range(2, 8), _rng.randf_range(-5, 5))
		spark(pos + Vector3(_rng.randf_range(-3, 3), _rng.randf_range(-0.5, 0.5), _rng.randf_range(-3, 3)), v, col if i % 2 == 0 else Color(1, 0.95, 0.9), 0.35, 0.9)
	flash(pos, col, 4.0, 0.3)

func _puffs(pos: Vector3, n: int) -> void:
	var m: Node = items.main if items != null else null
	var f: Variant = m.get("fx") if m != null else null
	if f is Fx:
		for i in n:
			(f as Fx).puff(pos + Vector3(_rng.randf_range(-1, 1), _rng.randf_range(0, 1), _rng.randf_range(-1, 1)), Vector3(_rng.randf_range(-2, 2), _rng.randf_range(1, 3), _rng.randf_range(-2, 2)), 1.2, 1.2, 0.5)

func spark(pos: Vector3, vel: Vector3, col: Color, size: float, life: float) -> void:
	var i := _sp_head
	_sp_head = (_sp_head + 1) % SPARK_N
	_sp_pos[i] = pos
	_sp_vel[i] = vel
	_sp_age[i] = 0.0
	_sp_life[i] = life
	_sp_size[i] = size
	_sp_col[i] = col

func sparks_burst(pos: Vector3, n: int, col: Color) -> void:
	for i in n:
		spark(pos, Vector3(_rng.randf_range(-6, 6), _rng.randf_range(1, 7), _rng.randf_range(-6, 6)), col, _rng.randf_range(0.18, 0.4), _rng.randf_range(0.3, 0.7))

func ink_splat(n: int, cover: float, dur: float, fade_s: float, sd: int) -> void:
	# n 个墨块（最多 10）合计覆盖约 cover：每块半径 ≈ sqrt(cover / n × 宽高比 / π)（占屏幕高），位置用自己的随机数
	var r := RandomNumberGenerator.new()
	r.seed = sd
	var vp := get_viewport()
	var asp := 16.0 / 9.0
	if vp != null:
		var sz := vp.get_visible_rect().size
		if sz.y > 0.0:
			asp = sz.x / sz.y
	n = clampi(n, 1, 10)
	var rad := sqrt(cover / float(n) * asp / PI) * 0.9
	for i in 10:
		var v := Vector4.ZERO
		if i < n:
			v = Vector4(r.randf_range(0.12, 0.88), r.randf_range(0.12, 0.8), rad * r.randf_range(0.8, 1.2), r.randf())
		_omat.set_shader_parameter(StringName("ink%d" % i), v)
	_ink_t0 = Net.now()
	_ink_dur = dur
	_ink_fade = maxf(fade_s, 0.1)
	_ink_until = _ink_t0 + dur

func ink_active() -> bool:
	return Net.now() < _ink_until

# 墨汁马上去掉（随机效果 ink 结束 / clear_all）
func ink_clear() -> void:
	_ink_until = 0.0
	_over_apply(false)

func rewind_hud(sec: float) -> void:
	_rewind_until = Net.now() + sec

func flash_screen(a: float) -> void:
	_flash = maxf(_flash, a)

func overlay_state() -> Dictionary:
	return {"smoke": _smoke_a, "ink": ink_active(), "rewind": Net.now() < _rewind_until, "flash": _flash, "speed": _speed, "on": _over_on}

# 弹簧（自己用 / 别人用的 use）：车底一根弹簧 0.6 秒伸出再缩回
func spring_at(slot: int) -> void:
	if slot < 0 or slot >= _sets.size():
		return
	_sets[slot]["spring_t"] = 0.0

# ------------------------------------------------------------------ 打人的：画飞向目标的导弹 / 弹 / 铁砧 / 闪电 / 墨汁
func target_shot(kind: String, owner: int, p0: Vector3, d0: Vector3, to_slot: int, fl: float) -> void:
	var e := {"k": kind, "t0": Net.now(), "fl": fl, "p0": p0 + Vector3(0, 0.9, 0), "d0": d0, "to": to_slot, "owner": owner, "n": null, "trail": 0.0}
	match kind:
		"missile":
			e["n"] = _take("missile")
		"ice_shot", "rewind":
			var n := _take("orb")
			if n != null:
				var m := (n as MeshInstance3D).material_override as ShaderMaterial
				m.set_shader_parameter("col", Items.COLORS[kind])
				m.set_shader_parameter("core", 1.0)
				m.set_shader_parameter("a", 1.0)
				n.scale = Vector3.ONE * 0.5
			e["n"] = n
		"anvil":
			e["n"] = _take("anvil")
	if e["n"] != null:
		(e["n"] as Node3D).visible = false
	_fx.append(e)

func target_miss(kind: String, owner: int, p0: Vector3, d0: Vector3) -> void:
	match kind:
		"missile", "ice_shot", "rewind":
			target_shot(kind, owner, p0, d0, -1, 2.0 if kind == "missile" else 1.0)
		"thunder":
			var e := {"k": "thunder", "t0": Net.now(), "fl": Items.pf("thunder", "delay", 0.3), "p0": p0 + d0 * 20.0, "d0": d0, "to": -1, "owner": owner, "n": null, "trail": 0.0}
			_fx.append(e)

# 某个槽的车现在的位置（Godot）：自己的车 / 傀儡；看不到返回 INF
func _car_pos(slot: int) -> Vector3:
	if items == null or items.car == null:
		return Vector3.INF
	if slot == items.my_slot():
		return items.car.visual_xf().origin
	var pz := _pup(slot)
	if pz != null and pz.visible:
		return pz.global_position
	return Vector3.INF

func _pup(slot: int) -> Puppet:
	if items == null:
		return null
	var pups := items.puppets()
	return pups[slot] as Puppet if pups.has(slot) else null

# 飞到了（画面）：别人中招的样子按本地时刻画（护盾 / 无敌星 / 幽灵位亮着就画成挡下了）
func _impact(e: Dictionary, at: Vector3) -> void:
	var kind := String(e["k"])
	var to := int(e["to"])
	var guarded := false
	if to >= 0 and to != items.my_slot():
		var pz := _pup(to)
		if pz != null and (pz.fx & (2 | 16 | 32)) != 0:
			guarded = true
	match kind:
		"missile":
			explode(at, Items.COLORS["missile"])
		"ice_shot":
			flash(at, Items.COLORS["ice_shot"], 3.5, 0.4)
		"rewind":
			flash(at, Items.COLORS["rewind"], 4.0, 0.5)
		"anvil":
			flash(at, Color(0.9, 0.9, 0.95), 3.0, 0.3)
			sparks_burst(at, 16, Color(1.0, 0.8, 0.4))
			_puffs(at, 4)
		"thunder":
			var b := _take("bolt")
			if b != null:
				b.global_transform = Transform3D(Basis.from_scale(Vector3(8.0, 60.0, 8.0)), at - Vector3(0, 0.8, 0))
				b.visible = true
				_fx.append({"k": "bolt", "n": b, "t0": Net.now(), "life": 0.3, "size": 0.0})
			flash(at, Color(0.85, 0.9, 1.0), 5.0, 0.35)
			flash_screen(0.75)              # 所有人屏幕白闪一下
		"ink_bomb":
			if to >= 0 and to != items.my_slot():
				for i in 14:
					spark(at, Vector3(_rng.randf_range(-4, 4), _rng.randf_range(1, 5), _rng.randf_range(-4, 4)), Color(0.35, 0.2, 0.5), 0.5, 0.7)
	if guarded:
		flash(at, Items.COLORS["shield"], 3.2, 0.4)
		return
	if to < 0 or to == items.my_slot():
		return
	var v: Dictionary = _vict.get(to, {})
	var t := Net.now()
	match kind:
		"ice_shot":
			v["ice1"] = t + 0.2 + Items.pf("ice_shot", "freeze", 2.0)
		"anvil":
			v["sq1"] = t + Items.pf("anvil", "squash_s", 2.5)
		"thunder":
			v["sh1"] = t + Items.pf("thunder", "dur", 5.0)
	_vict[to] = v

# ------------------------------------------------------------------ 沿赛道跑的
func track_node(kind: String) -> Node3D:
	var n := _take(kind)
	if n != null:
		n.visible = false
	return n

func track_move(n: Node3D, kind: String, pos: Vector3, age: float) -> void:
	if n == null:
		return
	n.visible = true
	if kind == "bowling":
		var r := Items.pf("bowling", "radius", 1.6)
		n.global_transform = Transform3D(Basis(Vector3.UP, age * 3.0).scaled(Vector3.ONE * r), pos + Vector3(0, r, 0))
		if _rng.randf() < 0.5:
			spark(pos + Vector3(0, 0.2, 0), Vector3(_rng.randf_range(-2, 2), _rng.randf_range(0.5, 2), _rng.randf_range(-2, 2)), Items.COLORS["bowling"], 0.3, 0.4)
	else:
		var mt := Items.pf("twister", "max_s", 6.0)
		var k := clampf(age / 0.4, 0.0, 1.0) * clampf((mt - age) / 0.5, 0.0, 1.0)
		n.global_transform = Transform3D(Basis(Vector3.UP, -age * 6.0), pos)
		for mm in n.get_meta("mats"):
			(mm as ShaderMaterial).set_shader_parameter("a", k)
		if _rng.randf() < 0.6:
			var a := _rng.randf() * TAU
			spark(pos + Vector3(cos(a) * 2.5, _rng.randf_range(0.3, 9.0), sin(a) * 2.5), Vector3(-sin(a) * 6.0, 2.5, cos(a) * 6.0), Color(0.75, 0.65, 0.5), 0.3, 0.5)

# ------------------------------------------------------------------ 每帧
func _process(dt: float) -> void:
	var t := Net.now()
	_fx_tick(t, dt)
	_sparks_tick(dt)

func _fx_tick(t: float, dt: float) -> void:
	for i in range(_fx.size() - 1, -1, -1):
		var e: Dictionary = _fx[i]
		var k := String(e["k"])
		var age := t - float(e["t0"])
		match k:
			"flash", "ring", "emp", "bolt":
				var life := float(e["life"])
				var n: Node3D = e["n"]
				if age >= life:
					release(n)
					_fx.remove_at(i)
					continue
				var u := age / life
				var m := (n as MeshInstance3D).material_override as ShaderMaterial
				match k:
					"flash":
						var s := float(e["size"]) * (0.3 + 0.7 * sqrt(u))
						n.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * s), n.global_position)
						m.set_shader_parameter("a", (1.0 - u) * (1.0 - u))
					"ring":
						var s2 := lerpf(2.0, float(e["size"]), u)
						n.global_transform = Transform3D(Basis.from_scale(Vector3(s2, 6.0, s2)), n.global_position)
						m.set_shader_parameter("a", (1.0 - u) * (1.0 - u))
					"emp":
						var g := clampf(age / float(e["grow"]), 0.0, 1.0)
						var s3 := maxf(0.5, float(e["size"]) * sqrt(g))
						n.global_transform = Transform3D(Basis.from_scale(Vector3.ONE * s3), n.global_position)
						m.set_shader_parameter("a", 0.9 * clampf((life - age) / 0.4, 0.0, 1.0))
					"bolt":
						m.set_shader_parameter("a", 1.0 - u)
			_:
				_shot_tick(e, i, age, t)

# 飞行中的：导弹沿弯的路线追着目标飞、带烟尾；冰冻弹 / 时光弹直一点；铁砧从目标头顶落下；万雷 / 墨汁到时间劈 / 溅
func _shot_tick(e: Dictionary, i: int, age: float, t: float) -> void:
	var k := String(e["k"])
	var fl := float(e["fl"])
	var to := int(e["to"])
	var n: Variant = e["n"]
	var tgt := _car_pos(to) if to >= 0 else Vector3.INF
	var p0: Vector3 = e["p0"]
	var d0: Vector3 = e["d0"]
	var u := clampf(age / maxf(fl, 0.01), 0.0, 1.0)
	var done := age >= fl
	var pos := p0
	match k:
		"missile":
			if to < 0:
				pos = p0 + d0 * 60.0 * age + Vector3(0, 0.5 * sin(age * 9.0), 0)
			else:
				if tgt == Vector3.INF:
					tgt = p0 + d0 * 40.0
				var c := p0 + d0 * 18.0 + Vector3(0, 7.0, 0)
				var b := tgt + Vector3(0, 0.7, 0)
				pos = p0 * (1.0 - u) * (1.0 - u) + c * 2.0 * u * (1.0 - u) + b * u * u
		"ice_shot", "rewind":
			if to < 0:
				pos = p0 + d0 * 50.0 * age
			else:
				if tgt == Vector3.INF:
					tgt = p0 + d0 * 30.0
				pos = p0.lerp(tgt + Vector3(0, 0.7, 0), u) + Vector3(0, 2.5 * sin(PI * u), 0)
		"anvil":
			if tgt == Vector3.INF:
				tgt = p0
			var h := Items.pf("anvil", "height", 30.0)
			pos = tgt + Vector3(0, 1.0 + h * (1.0 - u * u), 0)
		_:
			if tgt == Vector3.INF:
				tgt = p0
			pos = tgt + Vector3(0, 0.8, 0)
	if n != null and is_instance_valid(n):
		var nd := n as Node3D
		nd.visible = not done
		if not done:
			var prev := nd.global_position
			if k == "missile":
				var dv := pos - prev
				var up := dv.normalized() if dv.length() > 0.01 else d0
				var x := up.cross(Vector3.UP)
				x = x.normalized() if x.length() > 0.01 else Vector3.RIGHT
				nd.global_transform = Transform3D(Basis(x, up, x.cross(up).normalized()), pos)
				e["trail"] = float(e["trail"]) + 1.0
				if int(e["trail"]) % 3 == 0:
					spark(pos - up * 0.8, -up * 4.0, Color(1.0, 0.6, 0.25), 0.4, 0.35)
				if int(e["trail"]) % 4 == 0:
					_puffs_one(pos - up * 1.0)
			else:
				nd.global_position = pos
				if k != "anvil" and int(t * 60.0) % 2 == 0:
					spark(pos, Vector3.ZERO, Items.COLORS[k], 0.35, 0.3)
	if done:
		if n != null:
			release(n)
		_fx.remove_at(i)
		_impact(e, pos if to < 0 else (tgt + Vector3(0, 0.6, 0)))

func _puffs_one(p: Vector3) -> void:
	var m: Node = items.main if items != null else null
	var f: Variant = m.get("fx") if m != null else null
	if f is Fx:
		(f as Fx).puff(p, Vector3(0, 0.6, 0), 0.6, 0.9, 0.45)

func _sparks_tick(dt: float) -> void:
	var n := 0
	for i in SPARK_N:
		var ag := _sp_age[i] + dt
		if ag >= _sp_life[i]:
			_sp_age[i] = 99.0
			continue
		_sp_age[i] = ag
		var v := _sp_vel[i]
		v.y -= 6.0 * dt
		v *= exp(-1.2 * dt)
		_sp_vel[i] = v
		var p := _sp_pos[i] + v * dt
		_sp_pos[i] = p
		var c := _sp_col[i]
		var u := ag / _sp_life[i]
		_sp.set_instance_transform(n, Transform3D(Basis.IDENTITY, p))
		_sp.set_instance_color(n, Color(c.r, c.g, c.b, (1.0 - u)))
		_sp.set_instance_custom_data(n, Color(_sp_size[i], 0.0, 0.0, 0.0))
		n += 1
	_sp.visible_instance_count = n

# ------------------------------------------------------------------ 车身上的（自己的车 + 别人的傀儡），Items._process 每帧调
var preview_nitro := 0.0

func cars_tick(dt: float) -> void:
	preview_nitro = maxf(0.0, preview_nitro - dt)
	var car := items.car
	var me := items.my_slot()
	var t := Net.now()
	var pups := items.puppets()
	var m: Node = items.main
	_star_t += dt
	_hit_t += dt
	var emit := _star_t > STAR_SPARK_DT
	if emit:
		_star_t = 0.0
	var puff := _hit_t > 0.08
	if puff:
		_hit_t = 0.0
	for s in MAX_SLOTS:
		var st: Dictionary = _sets[s]
		var xf := Transform3D.IDENTITY
		var bits := 0
		var kit := 0
		var body: MeshInstance3D
		var car_id := ""
		var rear := 2.25
		var ok := false
		var ice_on := false
		var ice_sz := Vector3(5.0, 1.7, 2.5)
		if s == me:
			xf = car.visual_xf()
			bits = car.fx_bits()
			kit = car.kit
			body = car.body_mesh
			car_id = car.info.get("id", "")
			ok = true
			ice_on = car.ice_t > 0.0
			rear = float(car.info.get("length", 4.5)) * 0.5
			ice_sz = Vector3(float(car.info.get("length", 4.5)) + 0.55, float(car.info.get("height", 1.15)) + 0.55, float(car.info.get("width", 2.0)) + 0.55)
		elif pups.has(s):
			var pz: Puppet = pups[s]
			if pz.visible:
				xf = pz.global_transform
				bits = pz.fx
				kit = pz.kit
				body = pz.body_mesh
				car_id = pz.info.get("id", "")
				ok = true
				var sc := Vector3.ONE
				if _vict.has(s):
					var v: Dictionary = _vict[s]
					ice_on = t < float(v.get("ice1", 0.0))
					if t < float(v.get("sh1", 0.0)):
						sc *= Items.pf("thunder", "shrink", 0.5)
					if t < float(v.get("sq1", 0.0)):
						sc.y *= Items.pf("anvil", "squash", 0.35)
				pz.it_scale = sc
				pz.it_alpha = 1.0 - Items.pf("ghost", "alpha", 0.35) if (bits & 32) != 0 else 0.0
				if not pz.info.is_empty():
					rear = float(pz.info.get("length", 4.5)) * 0.5
					ice_sz = Vector3(float(pz.info.get("length", 4.5)) + 0.55, float(pz.info.get("height", 1.15)) + 0.55, float(pz.info.get("width", 2.0)) + 0.55)
		var root: Node3D = st["root"]
		var spr: Node3D = st["spring"]
		var sp_t := float(st["spring_t"])
		var spring_on := ok and sp_t >= 0.0
		if sp_t >= 0.0:
			sp_t += dt
			st["spring_t"] = sp_t if sp_t < 0.6 else -1.0
		var tow_to := -1
		var mega := false
		if ok and (bits & 8) != 0:
			if s == me:
				mega = car.mega_t > 0.0
				if not mega:
					tow_to = items.tow_target()
			else:
				var towing := (bits & Car.FX_TOW) != 0
				if items.tow_by.has(s):
					var tow: Dictionary = items.tow_by[s]
					if towing:
						tow.require_bit = true
					# 旧版用事件区分共同的加速位，新版在叠加期间以车帧为准。
					if t < float(tow.until) and (towing or not tow.require_bit):
						towing = true
						tow_to = int(tow.target)
				mega = not towing
		var boost: MultiMeshInstance3D = st["boost"]
		var boosting := mega or (bits & 1) != 0 or (s == me and preview_nitro > 0.0)
		boost.visible = boosting and body != null and body.is_visible_in_tree() and _exhausts.has(car_id)
		var any := ok and ((bits & (2 | 16)) != 0 or spring_on or boost.visible)
		root.visible = any
		if any:
			root.global_transform = xf
			(st["shield"] as Node3D).visible = (bits & 2) != 0
			(st["star"] as Node3D).visible = (bits & 16) != 0
			if boost.visible:
				var layout: MultiMesh = _exhausts[car_id]
				if boost.multimesh != layout:
					boost.multimesh = layout
				var flame := _m_mega if mega else _flame_colors[(kit >> 6) & 3]
				if boost.material_override != flame:
					boost.material_override = flame
				boost.global_transform = body.global_transform
			spr.visible = spring_on
			if spring_on:
				var hh := sin(clampf(sp_t / 0.6, 0.0, 1.0) * PI) * 1.4
				spr.scale = Vector3(0.32, maxf(hh, 0.02), 0.32)
				spr.position = Vector3(0, -hh * 0.5 + 0.25, 0)
			if (bits & 16) != 0 and emit:
				spark(xf * Vector3(-rear, 0.6, _rng.randf_range(-0.8, 0.8)), Vector3(0, _rng.randf_range(0.5, 2.0), 0), Color.from_hsv(_rng.randf(), 0.5, 1.0), 0.35, 0.6)
		# 牵引光束：连到前车
		var beam: Node3D = st["beam"]
		var bt := _car_pos(tow_to) if tow_to >= 0 else Vector3.INF
		beam.visible = ok and bt != Vector3.INF
		if beam.visible:
			_beam(beam, xf.origin + Vector3(0, 1.0, 0), bt + Vector3(0, 1.0, 0))
		# 冰冻弹的冰块
		var ice: Node3D = st["ice"]
		ice.visible = ok and ice_on
		if ice.visible:
			ice.global_transform = Transform3D(xf.basis * Basis.from_scale(ice_sz), xf * Vector3(0.0, ice_sz.y * 0.5 - 0.05, 0.0))
		# 被打中（bit2）冒烟；自己爆胎时轮子冒火花
		if ok and (bits & 4) != 0 and puff:
			var f: Variant = m.get("fx") if m != null else null
			if f is Fx:
				(f as Fx).burst(xf.origin + Vector3(0, 0.4, 0), 2.0)
		if ok and s == me and car.spike_t > 0.0 and car.speed > 3.0 and emit:
			for w in 2:
				spark(xf * Vector3(-1.4 if w == 0 else 1.4, 0.15, -0.8 if w == 0 else 0.8), Vector3(_rng.randf_range(-2, 2), _rng.randf_range(1, 3), _rng.randf_range(-2, 2)), Color(1.0, 0.7, 0.25), 0.25, 0.3)
	_self_tick(dt)


func _beam(n: Node3D, a: Vector3, b: Vector3) -> void:
	var d := b - a
	var l := d.length()
	var cam := get_viewport().get_camera_3d()
	if l < 0.1 or cam == null:
		n.visible = false
		return
	var y := d / l
	var x := y.cross(cam.global_position - a)
	if x.length_squared() < 0.0001:
		n.visible = false
		return
	x = x.normalized()
	n.global_transform = Transform3D(Basis(x * 0.20, y * l, x.cross(y)), (a + b) * 0.5)

# 自己的车：幽灵半透明、超级氮气的视野和速度线、断电车灯、烟幕 / 墨汁 / 时光倒流 / 白闪的全屏盖层
func _self_tick(dt: float) -> void:
	var car := items.car
	car.it_alpha(1.0 - Items.pf("ghost", "alpha", 0.35) if car.ghost_t > 0.0 else 0.0)
	var cam := _cam()
	var want := Items.pf("mega_nitro", "fov", 12.0) if car.mega_t > 0.0 else 0.0
	_fov_add = move_toward(_fov_add, want, dt * 40.0)
	if cam != null:
		cam.item_fov_add = _fov_add
	_speed = move_toward(_speed, 1.0 if car.mega_t > 0.0 else 0.0, dt * 4.0)
	# 断电：车灯灭（结束后回到断电前的样子）
	var emp := car.emp_t > 0.0
	if emp != _emp_was and car.head_l != null:
		if emp:
			_head_keep = car.head_l.visible
			car.head_l.visible = false
		else:
			car.head_l.visible = _head_keep
		if car.mats.has("Head"):
			(car.mats["Head"] as StandardMaterial3D).emission_energy_multiplier = 0.15 if emp else (3.5 if _head_keep else 0.8)
	_emp_was = emp
	# 烟幕：镜头在烟里，越靠中心越浓，最后 fade 秒变淡
	var sm := 0.0
	var cam3 := get_viewport().get_camera_3d()
	if cam3 != null:
		var cp := cam3.global_position
		var sp: Dictionary = Items.prm("smoke")
		var rad := float(sp["radius"])
		var hh := float(sp["height"])
		var fade := float(sp["fade"])
		for h in items.hazards:
			if String(h["kind"]) != "smoke":
				continue
			var hp: Vector3 = h["pos"]
			var dd := Vector2(cp.x - hp.x, cp.z - hp.z).length()
			if dd >= rad or cp.y < hp.y - 1.0 or cp.y > hp.y + hh:
				continue
			var k := clampf((1.0 - dd / rad) * 1.6, 0.0, 1.0)
			var age := float(h["age"])
			k *= clampf(age / 0.6, 0.0, 1.0) * clampf((float(h["ttl"]) - age) / maxf(fade, 0.1), 0.0, 1.0)
			sm = maxf(sm, k * float(sp["opacity"]))
	_smoke_a = move_toward(_smoke_a, sm, dt * 3.0)
	_flash = maxf(0.0, _flash - dt * 2.5)
	_over_apply(false)

func _over_apply(force: bool) -> void:
	var t := Net.now()
	var ink := 0.0
	if t < _ink_until:
		ink = clampf((_ink_until - t) / _ink_fade, 0.0, 1.0)
	var rw := clampf((_rewind_until - t) / 0.4, 0.0, 1.0) if t < _rewind_until else 0.0
	var emp := 0.0
	if items != null and items.car != null and items.car.emp_t > 0.0:
		emp = 1.0
	var on := _smoke_a > 0.001 or ink > 0.0 or rw > 0.0 or emp > 0.0 or _speed > 0.001 or _flash > 0.001
	if on:
		_omat.set_shader_parameter(&"smoke", _smoke_a)
		_omat.set_shader_parameter(&"ink_a", ink)
		_omat.set_shader_parameter(&"ink_t", t - _ink_t0)
		_omat.set_shader_parameter(&"rewind", rw)
		_omat.set_shader_parameter(&"emp", emp)
		_omat.set_shader_parameter(&"speed", _speed)
		_omat.set_shader_parameter(&"flash", _flash)
	if on != _over_on or force:
		_over_on = on
		_over.visible = on
