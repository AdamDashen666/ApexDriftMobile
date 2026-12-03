class_name Mats
extends RefCounted
# 全部材质。少纹理、少采样：一条路面 2 次采样、地形 2 次采样、其余基本是顶点色

static var cache: Dictionary = {}

static func reset() -> void:
	cache.clear()

# 全局着色器参数（不写进 project.godot：native 号不变，运行时注册）。现在只有 lava：随机效果“地板是岩浆”（规格14 §8.7 82），
# 0 平时、1 全是岩浆，Chaos214B.lava_view 按 fade_s 过渡设；地形和远景环变岩浆，路边的草和地表散布缩没
#（路面、路肩、游乐场平台、Solid_ 按规格14 §1.8 算路面，水也不算，都不变）。
# 运行时引擎不让列出 / 读取全局参数（global_shader_parameter_get_list 只在编辑器里能用，别处报错），重复 add 也报错，
# 所以整个进程只在这里加一次：编读它的着色器之前（_shader）和 Chaos214B 设值之前都调这个
static var _globals_ok := false

static func ensure_globals() -> void:
	if _globals_ok:
		return
	_globals_ok = true
	RenderingServer.global_shader_parameter_add(&"lava", RenderingServer.GLOBAL_VAR_TYPE_FLOAT, 0.0)

static func _shader(name: String, code: String) -> Shader:
	if not cache.has("sh_" + name):
		if code.contains("global uniform"):
			ensure_globals()
		var s := Shader.new()
		s.code = code
		cache["sh_" + name] = s
	return cache["sh_" + name]

static func tex(name: String) -> Texture2D:
	return load("res://assets/tex/" + name)

const ROAD := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform sampler2D macro_t : filter_linear_mipmap, repeat_enable;
uniform float wet = 0.0;
uniform float center_dash = 1.0;
uniform vec3 line_col = vec3(0.62, 0.62, 0.60);
uniform float ice = 0.0;     // 随机效果“冰面”：路面泛蓝白、变亮滑（0 = 平时）
void fragment() {
	float lat = (UV.x - 0.5) * 15.0;
	float s = UV.y * 15.0;
	float al = abs(lat);
	// 细节图（规格14 G6）：R = 沥青细节，G / B = 路面法线的 X / Y（同一次采样，采样器数量不变）
	vec4 dt = texture(detail, UV * vec2(2.6, 2.6));
	float d = dt.r;
	// G3：顶点色是烘焙的 AO（树冠下、护栏脚；glTF 顶点色导入后是 sRGB 编码，先还原成线性）
	float ao = pow(COLOR.r, 2.2);
	float m = texture(macro_t, UV * vec2(0.31, 0.43)).r;
	vec3 c = vec3(0.082, 0.083, 0.088) * (0.30 + d * 1.4) * (0.62 + m * 0.76);
	float rut = exp(-pow((al - 1.9) / 0.6, 2.0)) + exp(-pow((al - 4.6) / 0.6, 2.0));
	c *= 1.0 - rut * 0.10;
	c *= mix(1.0, 0.86, smoothstep(5.8, 7.4, al));
	float w = fwidth(lat) + 0.012;
	float edge = smoothstep(0.085 + w, 0.085, abs(al - 6.75));
	float dash = step(fract(s / 10.0), 0.5) * smoothstep(0.07 + w, 0.07, al) * center_dash;
	float yel = smoothstep(0.07 + w, 0.07, al) * (1.0 - center_dash);
	float wear = clamp(0.35 + d * 1.1, 0.0, 1.0);
	c = mix(c, line_col, clamp(edge + dash, 0.0, 1.0) * wear * 0.92);
	c = mix(c, vec3(0.62, 0.36, 0.05), yel * wear * 0.9);
	float pud = smoothstep(0.50, 0.62, m) * wet;
	float ww = clamp(wet * 0.55 + pud, 0.0, 1.0);
	ALBEDO = c * mix(1.0, 0.5, ww) * ao;
	ROUGHNESS = mix(mix(0.82, 0.92, d), 0.10, pud);
	ROUGHNESS = mix(ROUGHNESS, ROUGHNESS * 0.6, wet);
	SPECULAR = mix(0.32, 0.5, ww) * mix(0.4, 1.0, ao);
	// 路面法线：标线（漆把纹理填平）、积水、冰面处更平
	float paint = clamp(edge + dash + yel, 0.0, 1.0) * wear;
	NORMAL_MAP = vec3(dt.g, dt.b, 1.0);
	NORMAL_MAP_DEPTH = mix(0.85, 0.2, clamp(paint + pud, 0.0, 1.0)) * (1.0 - 0.85 * ice);
	ALBEDO = mix(ALBEDO, vec3(0.58, 0.70, 0.82) * (0.75 + d * 0.5), ice * 0.65);
	ROUGHNESS = mix(ROUGHNESS, 0.08, ice);
	SPECULAR = mix(SPECULAR, 0.65, ice);
}
"""

const SHOULDER := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform vec3 tint : source_color = vec3(0.44, 0.55, 0.22);
void fragment() {
	float al = abs((UV.x - 0.5) * 15.0);
	float d = texture(detail, UV * 5.0).r;
	vec3 conc = vec3(0.30, 0.295, 0.285) * (0.55 + d * 0.9);
	vec3 grav = vec3(0.23, 0.215, 0.185) * (0.45 + d * 1.1);
	vec3 gr = tint * (0.45 + d * 1.1);
	vec3 c = mix(conc, grav, smoothstep(8.3, 8.7, al));
	c = mix(c, gr, smoothstep(9.2, 10.2, al + (d - 0.5) * 1.6));
	ALBEDO = c * pow(COLOR.r, 2.2);   // G3 顶点 AO（树冠下、护栏脚）
	ROUGHNESS = 1.0;
}
"""

# 规格14 §2.7：按相机分块的地形（world.gd 的 _terrain）。网格是每一级共用的平面格子，顶点高度在这里从高度图取
# （texelFetch，不过滤；5 m 那一级就是 height5.bin，和地形碰撞同一套高度、同一种三角化）；法线用相邻格点的高度差。
# 块边的裙边顶点（网格里 y < -0.5）往下拉 skirt 米，盖住相邻两级之间的缝。块在数据边外的顶点收到边上（退化三角形，不画）
const TERRAIN := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform sampler2D ground : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform sampler2D hmap : filter_nearest, repeat_disable;
uniform vec2 org = vec2(0.0);        // 高度网格原点（Godot x, z = UE x0, y0）
uniform float cell = 5.0;            // 这一级的格距（米）
uniform float fstep = 1.0;           // 这一级一格合几个 5 m 格
uniform vec2 csize = vec2(2.0);      // 这一级高度图的格点数
uniform vec2 fmax = vec2(1.0);       // 5 m 网格的最大下标（nx - 1, ny - 1）
uniform float skirt = 2.0;
uniform vec4 gbox = vec4(0.0, 0.0, 1.0, 1.0);   // ground.jpg 铺的范围：x0, z0, 1/宽, 1/高
uniform float gain = 1.0;
global uniform float lava;           // 随机效果“地板是岩浆”：0 平时、1 全是岩浆（见 Mats.ensure_globals）
varying vec3 wp;
float hat(ivec2 c) { return texelFetch(hmap, clamp(c, ivec2(0), ivec2(csize) - ivec2(1)), 0).r; }
// 岩浆的裂纹：Voronoi 最近两点的距离差（F2 − F1），越小越靠近裂纹。哈希不用 sin（手机上大坐标的 sin 精度差，会出条纹）
vec2 lava_h2(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}
float lava_edge(vec2 x) {
	vec2 n = floor(x);
	vec2 f = fract(x);
	float d1 = 8.0;
	float d2 = 8.0;
	for (int j = -1; j <= 1; j++) {
		for (int i = -1; i <= 1; i++) {
			vec2 g = vec2(float(i), float(j));
			vec2 r = g + lava_h2(n + g) - f;
			float q = dot(r, r);
			if (q < d1) {
				d2 = d1;
				d1 = q;
			} else if (q < d2) {
				d2 = q;
			}
		}
	}
	return sqrt(d2) - sqrt(d1);
}
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX.x, 0.0, VERTEX.z, 1.0)).xyz;
	vec2 cf = clamp(round((w.xz - org) / cell), vec2(0.0), csize - vec2(1.0));
	ivec2 c = ivec2(cf);
	vec2 p = org + min(cf * fstep, fmax) * 5.0;
	float h = hat(c);
	NORMAL = normalize(vec3(hat(c - ivec2(1, 0)) - hat(c + ivec2(1, 0)), 2.0 * cell, hat(c - ivec2(0, 1)) - hat(c + ivec2(0, 1))));
	VERTEX.x += p.x - w.x;
	VERTEX.z += p.y - w.z;
	VERTEX.y = h - (VERTEX.y < -0.5 ? skirt : 0.0);
	wp = vec3(p.x, VERTEX.y, p.y);
	UV = (p - gbox.xy) * gbox.zw;
}
void fragment() {
	vec3 g = texture(ground, UV).rgb;
	float d = texture(detail, wp.xz * 0.23).r;
	float f = clamp(1.0 - length(VERTEX) / 140.0, 0.0, 1.0);
	ALBEDO = g * gain * mix(1.0, 0.25 + d * 1.5, f * 0.85 + 0.1);
	ROUGHNESS = 1.0;
	if (lava > 0.0) {
		// 地板是岩浆（规格14 §8.7 82）：越野地面先变成暗色的冷却壳，再从裂纹里透出橙红的光（约 3.6 m 一块，慢慢明暗起伏）。
		// 只在效果期间算（全局参数，整屏走同一个分支，不多采样）；远处裂纹按像素宽度加宽，不闪
		float e = lava_edge(wp.xz * 0.28);
		float crack = 1.0 - smoothstep(0.02, 0.10 + fwidth(e) * 1.5, e);
		float pulse = 0.78 + 0.22 * sin(TIME * 1.7 + dot(wp.xz, vec2(0.043, 0.061)));
		vec3 hot = mix(vec3(0.9, 0.16, 0.02), vec3(1.0, 0.6, 0.12), crack * crack);
		vec3 crust = vec3(0.05, 0.032, 0.026) * (0.55 + d * 0.9);
		ALBEDO = mix(ALBEDO, crust, smoothstep(0.0, 0.7, lava));
		EMISSION = hot * (crack * 1.7 + 0.05) * pulse * smoothstep(0.2, 1.0, lava);
	}
}
"""

const PAD := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform sampler2D macro_t : filter_linear_mipmap, repeat_enable;
uniform float ice = 0.0;     // 随机效果“冰面”
void fragment() {
	// UV = 世界坐标 / 10
	float d = texture(detail, UV * 1.9).r;
	float m = texture(macro_t, UV * 0.27).r;
	float b = texture(macro_t, UV.yx * 0.061).r;
	vec3 c = vec3(0.128, 0.130, 0.136) * (0.34 + d * 1.32) * (0.68 + m * 0.64) * (0.72 + b * 0.56);
	vec2 q = (0.5 - abs(fract(UV) - 0.5)) * 10.0;
	float px = fwidth(UV.x) * 10.0 + fwidth(UV.y) * 10.0;
	float seam = clamp(1.3 - min(q.x, q.y) / (0.012 + px * 0.6), 0.0, 1.0) * clamp(0.03 / max(px, 0.03), 0.0, 1.0);
	ALBEDO = c * (1.0 - 0.45 * seam);
	ROUGHNESS = 0.86;
	SPECULAR = 0.3;
	ALBEDO = mix(ALBEDO, vec3(0.58, 0.70, 0.82) * (0.75 + d * 0.5), ice * 0.65);
	ROUGHNESS = mix(ROUGHNESS, 0.08, ice);
	SPECULAR = mix(SPECULAR, 0.65, ice);
}
"""

const VCOL := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
uniform float rough = 0.7;
uniform float spec = 0.35;
uniform float emit = 0.0;
uniform float raw = 0.0;
void fragment() {
	// glTF 顶点色导入时被编码成 sRGB，这里解回线性；代码里建的网格 raw=1
	vec3 c = mix(pow(COLOR.rgb, vec3(2.2)), COLOR.rgb, raw);
	ALBEDO = c;
	ROUGHNESS = rough;
	SPECULAR = spec;
	EMISSION = c * (1.0 - COLOR.a) * emit;
}
"""

# 远景环（Far_，近景地形外面的远山 / 海岸，只看不撞）。地板是岩浆时也变暗壳 + 均匀的暗红光（远处看不清裂纹，按地形裂纹的平均亮度），
# 车开到比赛区域边上时近处的岩浆地形和远景接得上
const VCOL_FLAT := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
global uniform float lava;
void fragment() {
	ALBEDO = pow(COLOR.rgb, vec3(2.2));
	ROUGHNESS = 1.0;
	if (lava > 0.0) {
		ALBEDO = mix(ALBEDO, vec3(0.05, 0.032, 0.026), smoothstep(0.0, 0.7, lava));
		EMISSION = vec3(0.9, 0.2, 0.03) * 0.3 * smoothstep(0.2, 1.0, lava);
	}
}
"""

const RAIL := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx, cull_disabled;
void fragment() { ALBEDO = pow(COLOR.rgb, vec3(2.2)); METALLIC = 0.35; ROUGHNESS = 0.45; SPECULAR = 0.4; }
"""

const MARKS := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
varying vec3 wp;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() { ALBEDO = max(pow(COLOR.rgb, vec3(2.2)), vec3(0.058)) * (0.62 + texture(detail, wp.xz * 0.25).r * 0.75); ROUGHNESS = 0.9; }
"""

const WATER := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
uniform vec3 deep = vec3(0.012, 0.055, 0.085);
varying vec3 wp;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	float dist = length(VERTEX);
	float f = 1.0 / (1.0 + dist * 0.012);
	vec2 q = wp.xz;
	vec2 g = vec2(0.0);
	g += vec2(0.8, 0.6) * cos(dot(q, vec2(0.8, 0.6)) * 0.55 + TIME * 1.1) * 0.35;
	g += vec2(-0.5, 0.86) * cos(dot(q, vec2(-0.5, 0.86)) * 1.1 + TIME * 1.6) * 0.35;
	g += vec2(0.95, -0.3) * cos(dot(q, vec2(0.95, -0.3)) * 2.3 - TIME * 2.3) * 0.30;
	vec3 n = normalize(vec3(-g.x * 0.16 * f, 1.0, -g.y * 0.16 * f));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	ALBEDO = deep;
	ROUGHNESS = mix(0.06, 0.22, clamp(dist / 900.0, 0.0, 1.0));
	SPECULAR = 0.6;
}
"""

# 树叶 / 远景 impostor：alpha-to-coverage（规格14 §4.2 G5）。开着 MSAA 时叶子边缘按覆盖率抗锯齿，远处树冠不闪。
# 引擎先按 mip 级把 alpha 放大（远处叶子不变稀），再以 scissor + edge（树叶 0.12 + 0.30 = 0.42、impostor 0.12 + 0.26 = 0.38，
# 和 v2.13 的 alpha scissor 门槛一样）为 50% 覆盖；没开 MSAA 时等同同一门槛的 alpha scissor。
# 用了 alpha-to-coverage 的材质引擎放进 alpha 队列（在不透明物体之后、照样写深度、照样投影）
const LEAF := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled, alpha_to_coverage;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float wind = 1.0;
varying vec3 tint;
void vertex() {
	tint = INSTANCE_CUSTOM.r > 0.0 ? INSTANCE_CUSTOM.rgb : vec3(1.0);
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float s = sin(TIME * 1.7 + w.x * 0.35 + w.z * 0.27) + 0.5 * sin(TIME * 3.1 + w.z * 0.8);
	VERTEX.xz += vec2(s, s * 0.6) * 0.055 * COLOR.a * wind;
}
void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO = t.rgb * tint * COLOR.rgb;
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALPHA = t.a;
	ALPHA_SCISSOR_THRESHOLD = 0.12;
	ALPHA_ANTIALIASING_EDGE = 0.30;
	ALPHA_TEXTURE_COORDINATE = UV * vec2(textureSize(tex, 0));
	ROUGHNESS = 1.0;
	BACKLIGHT = t.rgb * tint * 0.25;
}
"""

const IMPOSTOR := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled, alpha_to_coverage;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float gain = 1.18;
void vertex() {
	vec4 r = INSTANCE_CUSTOM;
	UV = r.xy + vec2((UV.x * 0.5 + UV2.x * 0.5) * r.z, UV.y * r.w);
}
void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO = t.rgb * gain * COLOR.rgb;
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALPHA = t.a;
	ALPHA_SCISSOR_THRESHOLD = 0.12;
	ALPHA_ANTIALIASING_EDGE = 0.26;
	ALPHA_TEXTURE_COORDINATE = UV * vec2(textureSize(tex, 0));
	ROUGHNESS = 1.0;
}
"""

const GRASS := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
uniform vec3 base : source_color = vec3(0.30, 0.42, 0.14);
uniform vec3 tip : source_color = vec3(0.55, 0.68, 0.28);
global uniform float lava;     // 地板是岩浆：草跟着缩进地里，lava = 1 时整丛缩没（见 Mats.ensure_globals）
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = COLOR.r;
	VERTEX.xz += vec2(sin(TIME * 2.1 + w.x * 0.8 + w.z * 0.6)) * 0.07 * h * h;
	VERTEX *= 1.0 - clamp(lava, 0.0, 1.0);
	NORMAL = vec3(0.0, 1.0, 0.0);
}
void fragment() {
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALBEDO = mix(base, tip, COLOR.r);
	ROUGHNESS = 1.0;
}
"""

# 地表散布（规格14 §2.5，scatter.gd）：和路边草同一种草丛，外加按实例的明暗变化；离相机 fade_end 前 8 m 内从 0 长到原大小
# （块在散布半径边上整块出现时不会“冒”出来）。全是不透明的三角形，不投影
const SCATTER_GRASS := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
uniform vec3 base : source_color = vec3(0.30, 0.42, 0.14);
uniform vec3 tip : source_color = vec3(0.55, 0.68, 0.28);
uniform float fade_end = 50.0;
global uniform float lava;     // 地板是岩浆：散布跟着缩没（见 Mats.ensure_globals）
varying float vshade;
void vertex() {
	vec3 o = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vshade = 0.84 + 0.30 * fract(sin(dot(o.xz, vec2(12.9898, 78.233))) * 43758.5453);
	float k = 1.0 - smoothstep(fade_end - 8.0, fade_end, distance(o, CAMERA_POSITION_WORLD));
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = COLOR.r;
	VERTEX.xz += vec2(sin(TIME * 2.1 + w.x * 0.8 + w.z * 0.6)) * 0.07 * h * h;
	VERTEX *= k * (1.0 - clamp(lava, 0.0, 1.0));
	NORMAL = vec3(0.0, 1.0, 0.0);
}
void fragment() {
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALBEDO = mix(base, tip, COLOR.r) * vshade;
	ROUGHNESS = 1.0;
}
"""

# 散布的花和碎石：顶点色（代码建的网格，线性）；COLOR.a = 1 的部分（花瓣、石头）再乘实例颜色（INSTANCE_CUSTOM）。sway：花 1、石头 0
const SCATTER := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
uniform float sway = 1.0;
uniform float fade_end = 50.0;
global uniform float lava;     // 地板是岩浆：花和碎石跟着缩没（见 Mats.ensure_globals）
varying vec3 tint;
void vertex() {
	tint = INSTANCE_CUSTOM.rgb;
	vec3 o = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float k = 1.0 - smoothstep(fade_end - 8.0, fade_end, distance(o, CAMERA_POSITION_WORLD));
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = clamp(VERTEX.y * 2.5, 0.0, 1.0);
	VERTEX.xz += vec2(sin(TIME * 2.1 + w.x * 0.8 + w.z * 0.6)) * 0.06 * h * h * sway;
	VERTEX *= k * (1.0 - clamp(lava, 0.0, 1.0));
}
void fragment() {
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALBEDO = COLOR.rgb * mix(vec3(1.0), tint, COLOR.a);
	ROUGHNESS = 1.0;
}
"""

const SMOKE := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_mix;
uniform sampler2D tex : filter_linear_mipmap, repeat_disable;
uniform vec3 lit : source_color = vec3(0.86, 0.88, 0.92);
varying float fade;
void vertex() {
	// 实例自定义：图格号, 透明度, 旋转, 大小
	vec4 c = INSTANCE_CUSTOM;
	float cell = floor(c.x);
	UV = (UV + vec2(mod(cell, 4.0), floor(cell / 4.0))) * 0.25;
	float a = c.z;
	vec2 q = VERTEX.xy * c.w;
	q = vec2(q.x * cos(a) - q.y * sin(a), q.x * sin(a) + q.y * cos(a));
	vec3 ctr = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec3 v = (VIEW_MATRIX * vec4(ctr, 1.0)).xyz + vec3(q, 0.0);
	POSITION = PROJECTION_MATRIX * vec4(v, 1.0);
	// 深度往镜头方向挪，插进路面的那半截不会切出硬边
	vec4 nearer = PROJECTION_MATRIX * vec4(v.xy, min(v.z + c.w * 0.9, -0.3), 1.0);
	POSITION.z = nearer.z / nearer.w * POSITION.w;
	fade = c.y;
}
void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO = lit * (0.62 + 0.5 * t.r);
	ALPHA = t.a * fade;
}
"""

const SKID := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_mix;
void fragment() {
	float e = smoothstep(0.0, 0.18, UV.x) * smoothstep(1.0, 0.82, UV.x);
	float tread = 0.8 + 0.2 * step(0.5, fract(UV.x * 5.0));
	ALBEDO = vec3(0.012);
	ALPHA = COLOR.a * e * tread;
}
"""

const SKY := """
shader_type sky;
uniform sampler2D hi : filter_linear, repeat_enable;
// 反射 / 辐射度的源（规格14 G2）：1024×512 HDR，RGBE 编码存在 PNG 里（无损导入）。RGBE 不能让硬件插值（指数不同的两点插出来是错的），
// 这里取最近点、自己解码再双线性；只有算辐射度的立方图那一遍用（每次换天气算一次）
uniform sampler2D lo : filter_nearest, repeat_enable;
uniform float k = 1.0;
uniform float gain = 1.0;
uniform float sun_az = 0.0;
uniform vec3 horizon : source_color = vec3(0.6, 0.75, 0.95);
uniform float haze = 0.10;
uniform float haze_k = 0.75;
uniform float warm = 0.0;
vec3 rgbe(ivec2 p) {
	vec4 t = texelFetch(lo, p, 0);
	return (t.rgb * 255.0 + 0.5) * exp2(t.a * 255.0 - 136.0);
}
vec3 lo_at(vec2 uv) {
	ivec2 s = textureSize(lo, 0);
	vec2 q = uv * vec2(s) - 0.5;
	vec2 f = fract(q);
	ivec2 i = ivec2(floor(q));
	int x0 = i.x < 0 ? s.x - 1 : min(i.x, s.x - 1);
	int x1 = x0 + 1 >= s.x ? 0 : x0 + 1;
	int y0 = clamp(i.y, 0, s.y - 1);
	int y1 = clamp(i.y + 1, 0, s.y - 1);
	return mix(mix(rgbe(ivec2(x0, y0)), rgbe(ivec2(x1, y0)), f.x), mix(rgbe(ivec2(x0, y1)), rgbe(ivec2(x1, y1)), f.x), f.y);
}
void sky() {
	float az = atan(EYEDIR.z, EYEDIR.x);
	float u = fract(0.5 + (az - sun_az) / 6.2831853);
	float v = acos(clamp(EYEDIR.y, -1.0, 1.0)) / 3.14159265;
	if (AT_CUBEMAP_PASS) {
		COLOR = lo_at(vec2(fract(u + 0.25), v)) * gain;
	} else {
		vec3 c = textureLod(hi, vec2(u, min(v / 0.56, 0.995)), 0.0).rgb;
		c = pow(c, vec3(2.2)) * k * gain;
		float g = (0.5 + 0.5 * cos(az - sun_az));
		g = g * g * smoothstep(0.62, 0.0, EYEDIR.y) + 0.35 * smoothstep(0.25, 0.0, EYEDIR.y);
		float l = max(dot(c, vec3(0.3, 0.6, 0.1)), 0.30);
		c = mix(c, vec3(1.55, 0.78, 0.36) * l, clamp(g * warm, 0.0, 0.85));
		float h = smoothstep(haze, -0.02, EYEDIR.y);
		COLOR = mix(c, horizon, h * haze_k);
	}
}
"""

# 同一个着色器的各向异性过滤版（只给 Mac 的 Apple GPU 用，见 Desk.aniso 和 important.md）
static func aniso(code: String) -> String:
	return code.replace("filter_linear_mipmap,", "filter_linear_mipmap_anisotropic,")

static func make(name: String, code: String, params: Dictionary = {}) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shader(name, code)
	for key in params:
		m.set_shader_parameter(key, params[key])
	return m

static func car_mats(paint: int, car_id: String) -> Dictionary:
	var pt: Array = GameData.PAINTS[paint]
	var d := {}
	d["Paint"] = std(pt[1], pt[2], pt[3], 0.6)
	if Gfx.on:
		coat(d["Paint"], pt[3])
	d["Accent"] = std(Color(0.018, 0.018, 0.020), 0.1, 0.3, 0.5)
	d["Dark"] = std(Color(0.016, 0.016, 0.017), 0.0, 0.65, 0.3)
	d["Carbon"] = std(Color(0.010, 0.010, 0.011), 0.1, 0.28, 0.5)
	d["Metal"] = std(Color(0.55, 0.55, 0.57), 1.0, 0.28, 0.5)
	d["Rim"] = std(Color(0.16, 0.165, 0.175), 0.9, 0.32, 0.5)
	d["Glass"] = std(Color(0.006, 0.008, 0.010), 0.0, 0.04, 0.7)
	d["Tire"] = std(Color(0.012, 0.012, 0.012), 0.0, 0.88, 0.25)
	d["Caliper"] = std(Color(0.55, 0.03, 0.02), 0.2, 0.4, 0.5)
	d["Plate"] = std(Color(0.72, 0.72, 0.70), 0.0, 0.5, 0.4)
	var h := std(Color(0.85, 0.88, 0.92), 0.0, 0.2, 0.5)
	h.emission_enabled = true
	h.emission = Color(1.0, 0.97, 0.9)
	h.emission_energy_multiplier = 0.8
	d["Head"] = h
	var t := std(Color(0.35, 0.01, 0.01), 0.0, 0.25, 0.5)
	t.emission_enabled = true
	t.emission = Color(1.0, 0.05, 0.03)
	t.emission_energy_multiplier = 0.5
	d["Tail"] = t
	for s in ["bake", "notbake", "chassis", "motor", "top", "wheels", "trim", "mech", "detail", "wheel"]:   # 车模 manifest 里 Tex_xxx 槽的贴图（build_misc.py 导出）
		var f := "res://assets/tex/car_%s_%s.jpg" % [car_id.to_lower(), s]
		if ResourceLoader.exists(f):
			var m := std(Color(1, 1, 1), 0.25, 0.5, 0.5)
			m.albedo_texture = load(f)
			d["Tex_" + s] = m
	if d.has("Tex_top"):
		var m2: StandardMaterial3D = d["Tex_top"].duplicate()
		var c: Color = pt[1]
		m2.albedo_color = Color(minf(1.0, c.r * 1.5 + 0.10), minf(1.0, c.g * 1.5 + 0.10), minf(1.0, c.b * 1.5 + 0.10))
		if Gfx.on:
			coat(m2, m2.roughness)
		d["Tex_toppaint"] = m2
	return d

# 车漆清漆（规格14 §4.2 G2）：清漆层很光滑（引擎把 clearcoat_roughness 0–1 映射到实际粗糙度 0.001–0.1，0.35 ≈ 0.036），
# 清楚地反射天空辐射度图；底层粗糙度提到 0.35–0.45（金属漆的颗粒感），亮面交给清漆。只多一点车身像素上的计算，不加采样器
static func coat(m: StandardMaterial3D, rough: float) -> void:
	m.clearcoat_enabled = true
	m.clearcoat = 1.0
	m.clearcoat_roughness = 0.35
	m.roughness = clampf(rough + 0.13, 0.35, 0.45)

static func std(c: Color, metal: float, rough: float, spec: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c.linear_to_srgb()
	m.metallic = metal
	m.roughness = rough
	m.metallic_specular = spec
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	return m
