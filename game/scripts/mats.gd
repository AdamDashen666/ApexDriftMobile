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
	# 规格15 R1b 云影（见 CLOUD）：cloud_a = 强度（0 = 不开）、云量、边缘软硬、1/云块尺度（1/米）；cloud_o = 风吹的偏移（贴图 UV）。
	# RealFx（real_fx.gd）按天气设、每帧推偏移
	RenderingServer.global_shader_parameter_add(&"cloud_a", RenderingServer.GLOBAL_VAR_TYPE_VEC4, Vector4.ZERO)
	RenderingServer.global_shader_parameter_add(&"cloud_o", RenderingServer.GLOBAL_VAR_TYPE_VEC2, Vector2.ZERO)
	RenderingServer.global_shader_parameter_add(&"cloud_tex", RenderingServer.GLOBAL_VAR_TYPE_SAMPLER2D, tex("cloud.png"))

# 规格15 R1b 云影：和 UE M_CloudShadow 同一套（两层噪声：大块 + 0.31 倍的细节、细节层风速 1.6 倍；按云量取阈值），同一张图缩到 256（assets/tex/cloud.png）。
# 只在顶点里算（云块一两百米以上，顶点够密，不加片元采样）：cs = 这里被云挡掉的直射光比例。
# 手机没法给方向光加光照函数（Godot 的方向光不支持投影图），片元里 ALBEDO *= cloud_mul(cs) 近似“直射光少了、天光还在”（暗处略偏蓝）。
# 夜里 / 阴天 / 流畅档 / v2.14 对照（Gfx.real = false）cloud_a.x = 0：整个分支不走，不取样
const CLOUD := """
global uniform vec4 cloud_a;
global uniform vec2 cloud_o;
global uniform sampler2D cloud_tex;
float cloud_shade(vec3 w) {
	if (cloud_a.x <= 0.0) {
		return 0.0;
	}
	vec2 uv = w.xz * cloud_a.w + cloud_o;
	float a = textureLod(cloud_tex, fract(uv), 2.0).r;
	float b = textureLod(cloud_tex, fract((uv + cloud_o * 0.6) * 3.2258 + vec2(0.37, 0.71)), 1.0).r;
	float n = a * 0.72 + b * 0.28;
	return cloud_a.x * smoothstep(1.0 - cloud_a.y - cloud_a.z, 1.0 - cloud_a.y + cloud_a.z, n);
}
vec3 cloud_mul(float d) { return vec3(1.0) - d * vec3(0.70, 0.67, 0.60); }
"""

# LEAF / IMPOSTOR 的 alpha scissor 版（v214-perf，= v2.13 的画法）：用了 alpha-to-coverage 的材质引擎放进 alpha 队列
#（从后往前画、开混合，叠在一起的树叶层层都要算），树多的图很费。按 mip 级放大 alpha（mip_k，v2.13 树叶 0.22、impostor 0.25），
# 门槛 = 原来的 scissor + edge（树叶 0.42、impostor 0.38，和 alpha-to-coverage 的 50% 覆盖同一条边）。走不透明队列、照样投影
static func scissor_code(code: String, mip_k: float) -> String:
	var re := RegEx.new()
	re.compile("ALPHA = t\\.a;\\s*ALPHA_SCISSOR_THRESHOLD = ([0-9.]+);\\s*ALPHA_ANTIALIASING_EDGE = ([0-9.]+);\\s*ALPHA_TEXTURE_COORDINATE = [^;]+;")
	var m := re.search(code)
	if m == null or not code.contains(", alpha_to_coverage"):
		push_error("Mats.scissor_code：着色器里找不到 alpha-to-coverage 那几行")
		return code
	var th := float(m.get_string(1)) + float(m.get_string(2))
	var a := "ALPHA = t.a * (1.0 + max(0.0, 0.5 * log2(max(dot(dFdx(UV) * vec2(textureSize(tex, 0)), dFdx(UV) * vec2(textureSize(tex, 0))), 0.0001))) * %.2f);\n\tALPHA_SCISSOR_THRESHOLD = %.2f;" % [mip_k, th]
	return (code.substr(0, m.get_start()) + a + code.substr(m.get_end())).replace(", alpha_to_coverage", "")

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

# 俯视照度图（scripts/bake_light.py）。遮蔽随距离接替实时树影；湿路把观察射线
# 镜像后与灯带高度相交，再采一次照度，避免全屏抓图。隧道不接收地上霓虹。
const BAKED := """
uniform sampler2D light_map : filter_linear_mipmap, repeat_disable;
uniform bool baked = false;
vec2 light_uv(vec2 xz) {
	return vec2(0.5) + xz * (0.5 / vec2(textureSize(light_map, 0)));
}
float sky_access(float occlusion, float dist) {
	return 1.0 - occlusion * mix(0.24, 0.72, smoothstep(20.0, 70.0, dist));
}
"""

const WET_LIGHT := BAKED + """
uniform float lights_on = 0.0;
vec3 street_light(vec3 p, vec3 eye, vec3 tint, float water, float noise) {
	float power = smoothstep(0.4, 2.2, lights_on) * smoothstep(-2.0, 1.0, p.y);
	if (power <= 0.0) { return vec3(0.0); }
	vec3 light = tint * 0.032;
	if (water > 0.0) {
		vec3 ray = p - eye;
		vec2 slope = ray.xz / max(-ray.y, 0.9);
		vec2 reflected = p.xz + slope * (6.0 + 1.6 * (noise - 0.5));
		vec3 lamp = textureLod(light_map, light_uv(reflected), 0.0).rgb;
		float fade = 1.0 - smoothstep(18.0, 65.0, length(ray));
		light += lamp * lamp * (0.55 + 0.60 * noise) * water * fade;
	}
	return light * power;
}
"""

const ROAD := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
""" + CLOUD + WET_LIGHT + """
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform sampler2D macro_t : filter_linear_mipmap, repeat_enable;
uniform float wet = 0.0;
uniform float center_dash = 1.0;
uniform vec3 line_col = vec3(0.62, 0.62, 0.60);
uniform float ice = 0.0;     // 随机效果“冰面”：路面泛蓝白、变亮滑（0 = 平时）
// v2.14 新图（规格14 §5 / MAPS_v2.14_plan §6.6）：路灯光斑烘成俯视照度图（星汐湾 spots.png），夜里按天气的 spots 加到路面上；别的图 spots = 0
uniform sampler2D spot_tex : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform vec4 spot_box = vec4(0.0);    // 光斑图铺的范围：x0, z0, 1/宽, 1/高（Godot x / z，米）
uniform float spots = 0.0;
uniform vec3 spot_col : source_color = vec3(1.0, 0.90, 0.74);
varying vec3 wp;
varying float cs;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; cs = cloud_shade(wp); }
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
	ALBEDO *= cloud_mul(cs);
	if (baked) {
		vec4 local = texture(light_map, light_uv(wp.xz));
		ALBEDO *= sky_access(local.a, length(VERTEX));
		EMISSION += street_light(wp, CAMERA_POSITION_WORLD, local.rgb, ww * (0.38 + 0.62 * pud), d);
	}
	if (spots > 0.0) {
		// 光斑图存的是（照度 / 参考照度）^(1/2.2)：平方近似回到照度，当作灯照在路面上的漫反射（反照率 × 照度）
		float lx = texture(spot_tex, (wp.xz - spot_box.xy) * spot_box.zw).r;
		EMISSION += ALBEDO * spot_col * (lx * lx * 7.0 * spots);
	}
}
"""

const SHOULDER := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
""" + CLOUD + """
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform vec3 tint : source_color = vec3(0.44, 0.55, 0.22);
varying float cs;
void vertex() { cs = cloud_shade((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz); }
void fragment() {
	float al = abs((UV.x - 0.5) * 15.0);
	float d = texture(detail, UV * 5.0).r;
	vec3 conc = vec3(0.30, 0.295, 0.285) * (0.55 + d * 0.9);
	vec3 grav = vec3(0.23, 0.215, 0.185) * (0.45 + d * 1.1);
	vec3 gr = tint * (0.45 + d * 1.1);
	vec3 c = mix(conc, grav, smoothstep(8.3, 8.7, al));
	c = mix(c, gr, smoothstep(9.2, 10.2, al + (d - 0.5) * 1.6));
	ALBEDO = c * pow(COLOR.r, 2.2) * cloud_mul(cs);   // G3 顶点 AO（树冠下、护栏脚）
	ROUGHNESS = 1.0;
}
"""

# 规格14 §2.7：按相机分块的地形（world.gd 的 _terrain）。网格是每一级共用的平面格子，顶点高度在这里从高度图取
# （texelFetch，不过滤；5 m 那一级就是 height5.bin，和地形碰撞同一套高度、同一种三角化）；法线用相邻格点的高度差。
# 块边的裙边顶点（网格里 y < -0.5）往下拉 skirt 米，盖住相邻两级之间的缝。块在数据边外的顶点收到边上（退化三角形，不画）
const TERRAIN := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
""" + CLOUD + BAKED + """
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
uniform float detail_k = 0.85;    // 近处细节图（草）的强度；雪地图调低（map.json terrain_detail）
global uniform float lava;           // 随机效果“地板是岩浆”：0 平时、1 全是岩浆（见 Mats.ensure_globals）
varying vec3 wp;
varying float cs;
float hat(ivec2 c) { return texelFetch(hmap, clamp(c, ivec2(0), ivec2(csize) - ivec2(1)), 0).r; }
// 地形洞（隧道 / 地堑口）：高度图里写 -10000。算法线时洞点换成本点高度；洞点本身的位置写成 NaN，
// 连着它的三角形被光栅化之前丢掉（裁剪时 NaN 比较全为假）。用比较不用 isnan()：Metal 的快速数学会把 isnan 优化掉
float hs(ivec2 c, float h0) { float v = hat(c); return v < -9000.0 ? h0 : v; }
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
// 低频值噪声（两个通道，0–1）：给岩浆的 Voronoi 坐标做域扭曲，远处的裂纹不成规整的格子（只在效果期间调用）
vec2 lava_vn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(lava_h2(i), lava_h2(i + vec2(1.0, 0.0)), u.x), mix(lava_h2(i + vec2(0.0, 1.0)), lava_h2(i + vec2(1.0, 1.0)), u.x), u.y);
}
// 岩浆裂纹的取样坐标：约 3.6 m 一块，按两层低频噪声扭曲（约 22 m、8 m 一个起伏）
vec2 lava_uv(vec2 xz) {
	vec2 q = xz * 0.28;
	return q + (lava_vn(q * 0.16) - 0.5) * 1.7 + (lava_vn(q * 0.45 + vec2(17.0, 31.0)) - 0.5) * 0.7;
}
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX.x, 0.0, VERTEX.z, 1.0)).xyz;
	vec2 cf = clamp(round((w.xz - org) / cell), vec2(0.0), csize - vec2(1.0));
	ivec2 c = ivec2(cf);
	vec2 p = org + min(cf * fstep, fmax) * 5.0;
	float h = hat(c);
	bool hole = h < -9000.0;
	float hn = hole ? 0.0 : h;
	NORMAL = normalize(vec3(hs(c - ivec2(1, 0), hn) - hs(c + ivec2(1, 0), hn), 2.0 * cell, hs(c - ivec2(0, 1), hn) - hs(c + ivec2(0, 1), hn)));
	VERTEX.x += p.x - w.x;
	VERTEX.z += p.y - w.z;
	VERTEX.y = hn - (VERTEX.y < -0.5 ? skirt : 0.0);
	wp = vec3(p.x, VERTEX.y, p.y);
	cs = cloud_shade(wp);
	UV = (p - gbox.xy) * gbox.zw;
	if (hole) {
		VERTEX = vec3(uintBitsToFloat(uint(2143289344)));
	}
}
void fragment() {
	vec3 g = texture(ground, UV).rgb;
	float d = texture(detail, wp.xz * 0.23).r;
	float f = clamp(1.0 - length(VERTEX) / 140.0, 0.0, 1.0);
	ALBEDO = g * gain * mix(1.0, 0.25 + d * 1.5, (f * 0.85 + 0.1) * (detail_k / 0.85)) * cloud_mul(cs);
	if (baked) {
		ALBEDO *= sky_access(texture(light_map, light_uv(wp.xz)).a, length(VERTEX));
	}
	ROUGHNESS = 1.0;
	if (lava > 0.0) {
		// 地板是岩浆（规格14 §8.7 82）：越野地面先变成暗色的冷却壳，再从裂纹里透出橙红的光（约 3.6 m 一块，慢慢明暗起伏）。
		// 只在效果期间算（全局参数，整屏走同一个分支，不多采样）；远处裂纹按像素宽度加宽，不闪
		float e = lava_edge(lava_uv(wp.xz));
		// 远处（80 m 以外）裂纹逐渐淡成均匀的暗红，格子在远处不显
		float crack = (1.0 - smoothstep(0.02, 0.10 + fwidth(e) * 1.5, e)) * (1.0 - 0.65 * smoothstep(80.0, 320.0, length(VERTEX)));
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
""" + CLOUD + BAKED + """
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform sampler2D macro_t : filter_linear_mipmap, repeat_enable;
uniform float ice = 0.0;     // 随机效果“冰面”
uniform float lights_on = 0.0;
varying float cs;
void vertex() { cs = cloud_shade((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz); }
void fragment() {
	// UV = 世界坐标 / 10
	float d = texture(detail, UV * 1.9).r;
	float m = texture(macro_t, UV * 0.27).r;
	float b = texture(macro_t, UV.yx * 0.061).r;
	vec3 c = vec3(0.128, 0.130, 0.136) * (0.34 + d * 1.32) * (0.68 + m * 0.64) * (0.72 + b * 0.56);
	vec2 q = (0.5 - abs(fract(UV) - 0.5)) * 10.0;
	float px = fwidth(UV.x) * 10.0 + fwidth(UV.y) * 10.0;
	float seam = clamp(1.3 - min(q.x, q.y) / (0.012 + px * 0.6), 0.0, 1.0) * clamp(0.03 / max(px, 0.03), 0.0, 1.0);
	ALBEDO = c * (1.0 - 0.45 * seam) * cloud_mul(cs);
	if (baked) {
		vec4 local = texture(light_map, light_uv(UV * 10.0));
		ALBEDO *= sky_access(local.a, length(VERTEX));
		EMISSION = local.rgb * smoothstep(0.4, 2.2, lights_on) * 0.12;
	}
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
""" + CLOUD + """
uniform float rough = 0.7;
uniform float spec = 0.35;
uniform float emit = 0.0;
uniform float raw = 0.0;
varying float cs;
void vertex() { cs = cloud_shade((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz); }
void fragment() {
	// glTF 顶点色导入时被编码成 sRGB，这里解回线性；代码里建的网格 raw=1
	vec3 c = mix(pow(COLOR.rgb, vec3(2.2)), COLOR.rgb, raw);
	ALBEDO = c * cloud_mul(cs);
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
""" + CLOUD + """
global uniform float lava;
uniform vec3 haze_col : source_color = vec3(0.62, 0.72, 0.84);
varying vec3 wp;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	// 远山上的云影最显眼（UE 云影淡出距离也放到 10 km）。远景环的顶点稀，这里逐像素算（几公里外一个像素约 10 m，和 2 级 mip 的格子差不多大，不闪）
	ALBEDO = pow(COLOR.rgb, vec3(2.2)) * cloud_mul(cloud_shade(wp));
	// 远景环（v2.14 银岭峠）：顶点色 alpha < 1 的山脚往天气的雾色里混，下沿埋进雾里（world.set_weather 设 haze_col）；老图的远景 alpha 都是 1
	ALBEDO = mix(haze_col * 0.8, ALBEDO, COLOR.a);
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
""" + BAKED + """
uniform float lights_on = 0.0;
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
	if (baked && lights_on > 0.4) {
		vec2 projected = q + g * 2.0 + (q - CAMERA_POSITION_WORLD.xz) * (7.0 / max(CAMERA_POSITION_WORLD.y - wp.y, 1.0));
		EMISSION = textureLod(light_map, light_uv(projected), 1.0).rgb * smoothstep(0.4, 2.2, lights_on) * 0.36;
	}
	ROUGHNESS = mix(0.055, 0.18, clamp(dist / 900.0, 0.0, 1.0));
	SPECULAR = 0.6;
}
"""

# 树叶 / 远景 impostor：alpha-to-coverage（规格14 §4.2 G5）。开着 MSAA 时叶子边缘按覆盖率抗锯齿，远处树冠不闪。
# 引擎先按 mip 级把 alpha 放大（远处叶子不变稀），再以 scissor + edge（树叶 0.12 + 0.30 = 0.42、impostor 0.12 + 0.26 = 0.38，
# 和 v2.13 的 alpha scissor 门槛一样）为 50% 覆盖；没开 MSAA 时等同同一门槛的 alpha scissor。
# 用了 alpha-to-coverage 的材质引擎放进 alpha 队列（在不透明物体之后、照样写深度、照样投影）。
# v214-perf：World 建树的 impostor 时用 scissor_code 换成 v2.13 的 alpha scissor（远处的树冠层层叠叠，alpha 队列太费），近处低模的树叶照旧用这里的
const LEAF := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled, alpha_to_coverage;
""" + CLOUD + """
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float wind = 1.0;
uniform float frost = 0.0;    // 积雪（银岭峠，map.json frost）：朝上的叶面盖雪
varying vec3 tint;
varying vec3 cl;
void vertex() {
	tint = INSTANCE_CUSTOM.r > 0.0 ? INSTANCE_CUSTOM.rgb : vec3(1.0);
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	cl = cloud_mul(cloud_shade(w));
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
	if (frost > 0.0) {
		float up = clamp((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y * 0.8 + 0.35, 0.0, 1.0);
		ALBEDO = mix(ALBEDO, vec3(0.80, 0.84, 0.90), frost * up * 0.8);
		BACKLIGHT *= 1.0 - frost * up * 0.7;
	}
	ALBEDO *= cl;
	BACKLIGHT *= cl;
}
"""

const IMPOSTOR := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled, alpha_to_coverage;
""" + CLOUD + """
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float gain = 1.18;
uniform float frost = 0.0;    // 积雪（银岭峠）：远处的树整体偏白
varying vec3 cl;
void vertex() {
	vec4 r = INSTANCE_CUSTOM;
	UV = r.xy + vec2((UV.x * 0.5 + UV2.x * 0.5) * r.z, UV.y * r.w);
	cl = cloud_mul(cloud_shade((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz));
}
void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO = t.rgb * gain * COLOR.rgb;
	ALBEDO = mix(ALBEDO, vec3(0.78, 0.82, 0.88) * (0.8 + 0.3 * t.g), frost * 0.5) * cl;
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
""" + CLOUD + """
uniform vec3 base : source_color = vec3(0.30, 0.42, 0.14);
uniform vec3 tip : source_color = vec3(0.55, 0.68, 0.28);
global uniform float lava;     // 地板是岩浆：草跟着缩进地里，lava = 1 时整丛缩没（见 Mats.ensure_globals）
varying vec3 cl;
void vertex() {
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	cl = cloud_mul(cloud_shade(w));
	float h = COLOR.r;
	VERTEX.xz += vec2(sin(TIME * 2.1 + w.x * 0.8 + w.z * 0.6)) * 0.07 * h * h;
	VERTEX *= 1.0 - clamp(lava, 0.0, 1.0);
	NORMAL = vec3(0.0, 1.0, 0.0);
}
void fragment() {
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALBEDO = mix(base, tip, COLOR.r) * cl;
	ROUGHNESS = 1.0;
}
"""

# 地表散布（规格14 §2.5，scatter.gd）：和路边草同一种草丛，外加按实例的明暗变化；离相机 fade_end 前 8 m 内从 0 长到原大小
# （块在散布半径边上整块出现时不会“冒”出来）。全是不透明的三角形，不投影
const SCATTER_GRASS := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
""" + CLOUD + """
uniform vec3 base : source_color = vec3(0.30, 0.42, 0.14);
uniform vec3 tip : source_color = vec3(0.55, 0.68, 0.28);
uniform float fade_end = 50.0;
global uniform float lava;     // 地板是岩浆：散布跟着缩没（见 Mats.ensure_globals）
varying float vshade;
varying vec3 cl;
void vertex() {
	vec3 o = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vshade = 0.84 + 0.30 * fract(sin(dot(o.xz, vec2(12.9898, 78.233))) * 43758.5453);
	cl = cloud_mul(cloud_shade(o));
	float k = 1.0 - smoothstep(fade_end - 8.0, fade_end, distance(o, CAMERA_POSITION_WORLD));
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = COLOR.r;
	VERTEX.xz += vec2(sin(TIME * 2.1 + w.x * 0.8 + w.z * 0.6)) * 0.07 * h * h;
	VERTEX *= k * (1.0 - clamp(lava, 0.0, 1.0));
	NORMAL = vec3(0.0, 1.0, 0.0);
}
void fragment() {
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALBEDO = mix(base, tip, COLOR.r) * vshade * cl;
	ROUGHNESS = 1.0;
}
"""

# 散布的花和碎石：顶点色（代码建的网格，线性）；COLOR.a = 1 的部分（花瓣、石头）再乘实例颜色（INSTANCE_CUSTOM）。sway：花 1、石头 0
const SCATTER := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
""" + CLOUD + """
uniform float sway = 1.0;
uniform float fade_end = 50.0;
global uniform float lava;     // 地板是岩浆：花和碎石跟着缩没（见 Mats.ensure_globals）
varying vec3 tint;
varying vec3 cl;
void vertex() {
	tint = INSTANCE_CUSTOM.rgb;
	vec3 o = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	cl = cloud_mul(cloud_shade(o));
	float k = 1.0 - smoothstep(fade_end - 8.0, fade_end, distance(o, CAMERA_POSITION_WORLD));
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = clamp(VERTEX.y * 2.5, 0.0, 1.0);
	VERTEX.xz += vec2(sin(TIME * 2.1 + w.x * 0.8 + w.z * 0.6)) * 0.06 * h * h * sway;
	VERTEX *= k * (1.0 - clamp(lava, 0.0, 1.0));
}
void fragment() {
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALBEDO = COLOR.rgb * mix(vec3(1.0), tint, COLOR.a) * cl;
	ROUGHNESS = 1.0;
}
"""

const SMOKE := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_mix;
uniform sampler2D tex : filter_linear_mipmap, repeat_disable;
uniform vec3 lit : source_color = vec3(0.86, 0.88, 0.92);
uniform float near_k = 0.0;    // 1：中心离镜头 0.8–3 m 淡出、更近不画（v2.15 Fx.set_real）
varying float fade;
void vertex() {
	// 实例自定义：图格号, 透明度, 旋转, 大小；实例颜色（COLOR）：烟白色，水花 / 雪粉 / 尘土各自的颜色（v2.15）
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
	fade = c.y * mix(1.0, smoothstep(0.8, 3.0, -v.z), near_k);
	if (fade < 0.002) {
		POSITION = vec4(4.0, 4.0, 4.0, 1.0);
	}
}
void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO = lit * COLOR.rgb * (0.62 + 0.5 * t.r);
	ALPHA = t.a * fade;
}
"""

# 规格15 R2 雨丝（RealFx）：一个网格画全部，每条 4 个顶点同一个锚点（盒子里的随机米数），位置全在这里算：
# 锚点 + 雨速 × 时间，按盒子绕镜头折返（雨落在世界里，镜头动雨不跟着动）；按“雨速 − 镜头速度”拉长成一条（快门 1/45 秒的拖影），
# 宽度至少 1.5 个像素（远处细雨不闪），变宽多少亮度就按比例降；盒子边上、贴脸的淡出。颜色 r 亮度随机、g 雨速随机、b 出现门槛（amount 以下才画）
const RAIN := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
uniform vec3 vel = vec3(1.5, -9.0, 0.6);
uniform vec3 cam_vel = vec3(0.0);
uniform float amount = 1.0;
uniform float bright = 0.085;
uniform vec3 tint : source_color = vec3(0.75, 0.80, 0.90);
uniform float t0 = 0.0;
const vec3 BOX = vec3(24.0, 12.0, 24.0);
varying float e;
void vertex() {
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec3 v = vel * (0.8 + 0.4 * COLOR.g);
	vec3 p = VERTEX + v * t0;
	vec3 r = mod(p - cam + BOX * 0.5, BOX) - BOX * 0.5;
	p = cam + r;
	vec3 rel = v - cam_vel;
	float rl = length(rel);
	vec3 dw = rel / max(rl, 0.001);
	float len = clamp(rl * 0.022, 0.3, 2.6);
	vec3 a = (VIEW_MATRIX * vec4(p, 1.0)).xyz;
	vec3 b = (VIEW_MATRIX * vec4(p - dw * len, 1.0)).xyz;
	vec3 q = abs(r) / (BOX * 0.5);
	float k = clamp((amount - COLOR.b) * 12.0, 0.0, 1.0) * (1.0 - smoothstep(0.7, 1.0, max(q.x, max(q.y, q.z))));
	k *= smoothstep(0.5, 1.5, min(-a.z, -b.z));
	if (k <= 0.001) {
		POSITION = vec4(4.0, 4.0, 4.0, 1.0);
		e = 0.0;
	} else {
		vec3 c = mix(a, b, UV.y);
		vec2 sd = b.xy / (-b.z) - a.xy / (-a.z);
		vec2 pp = vec2(-sd.y, sd.x);
		pp = dot(pp, pp) > 1e-10 ? normalize(pp) : vec2(1.0, 0.0);
		float d = -c.z;
		float pix = 2.0 * d / (PROJECTION_MATRIX[1][1] * VIEWPORT_SIZE.y);
		float w0 = 0.006 * (1.0 + d / 9.0);
		float wid = max(w0, pix * 1.5);
		c.xy += pp * (UV.x - 0.5) * wid;
		POSITION = PROJECTION_MATRIX * vec4(c, 1.0);
		e = k * bright * (0.45 + 0.9 * COLOR.r) * (w0 / wid);
	}
}
void fragment() {
	float x = abs(UV.x - 0.5) * 2.0;
	float along = smoothstep(0.0, 0.2, UV.y) * (1.0 - smoothstep(0.45, 1.0, UV.y));
	ALBEDO = tint * (e * (1.0 - x * x) * along);
}
"""

# 规格15 R1d 暗角 + 胶片颗粒（RealFx，HUD 下面的 CanvasLayer）：乘法叠加，中间不动、四角压暗 k；
# grain > 0 时每像素每帧一个随机数往下压（只能压暗：乘法混合，帧缓冲是 0–1）。手机屏幕像素太密、颗粒看不出来，只给 Mac
const VIGNETTE := """
shader_type canvas_item;
render_mode blend_mul, unshaded;
uniform float k = 0.25;
uniform float aspect = 1.7778;
uniform float grain = 0.0;
void fragment() {
	vec2 p = (UV - 0.5) * vec2(aspect, 1.0);
	float r2 = dot(p, p) / (0.25 * (aspect * aspect + 1.0));
	float v = 1.0 - k * smoothstep(0.2, 1.0, r2);
	if (grain > 0.0) {
		vec2 q = floor(FRAGCOORD.xy) + floor(fract(TIME * 0.37) * 4096.0);
		vec3 p3 = fract(vec3(q.xyx) * 0.1031);
		p3 += dot(p3, p3.yzx + 33.33);
		v *= 1.0 - grain * fract((p3.x + p3.y) * p3.z);
	}
	COLOR = vec4(v, v, v, 1.0);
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

# ------------------------------------------------------------------ v2.14 两张新图（规格14 §5、MAPS_v2.14_plan §6.6）
# 下面几个材质只有新图的 map.glb 用（X_<键> → world.mats[键]，见 world.gd _make_mats）。按天气的 uniform 由 world.set_weather 推：
# wet 路面湿、spots 路灯光斑、lights_on = 天气的 emit（白天 0.35、黄昏 0.9–1.5、夜里 2.2：灯、窗、招牌多亮）

# 街道 / 铺砖 / 港区混凝土（UV = 世界坐标 / 10）。kind：0 沥青（没有车道线，标线是单独的 Marks_ 网格）、1 人行道和广场的铺砖、2 港区混凝土板
const PAVED := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
""" + WET_LIGHT + """
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform sampler2D macro_t : filter_linear_mipmap, repeat_enable;
uniform sampler2D spot_tex : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform vec4 spot_box = vec4(0.0);
uniform float spots = 0.0;
uniform vec3 spot_col : source_color = vec3(1.0, 0.90, 0.74);
uniform float kind = 0.0;
uniform float wet = 0.0;
uniform float ice = 0.0;
varying vec3 wp;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	vec4 dt = texture(detail, UV * 1.9);
	float d = dt.r;
	float m = texture(macro_t, UV * 0.27).r;
	float px = max(fwidth(wp.x), fwidth(wp.z));
	vec3 c;
	float rough;
	if (kind < 0.5) {
		c = vec3(0.090, 0.091, 0.096) * (0.34 + d * 1.32) * (0.68 + m * 0.64);
		rough = mix(0.80, 0.92, d);
	} else if (kind < 1.5) {
		// 铺砖：30 × 15 cm 错缝；远了砖缝淡掉（不闪）
		vec2 q = wp.xz * vec2(3.3333, 6.6667);
		q.x += mod(floor(q.y), 2.0) * 0.5;
		vec2 fq = fract(q);
		vec2 e = min(fq, 1.0 - fq) * vec2(0.30, 0.15);
		float seam = (1.0 - smoothstep(0.006, 0.006 + px, min(e.x, e.y))) * clamp(0.02 / max(px, 0.02), 0.0, 1.0);
		float tone = fract(sin(dot(floor(q), vec2(12.9898, 78.233))) * 43758.5453);
		c = mix(vec3(0.30, 0.28, 0.26), vec3(0.38, 0.36, 0.34), tone) * (0.72 + d * 0.56) * (0.8 + m * 0.4) * (1.0 - 0.45 * seam);
		rough = 0.85;
	} else {
		// 港区混凝土：5 m 一块，块缝
		vec2 q = wp.xz / 5.0;
		vec2 e = min(fract(q), 1.0 - fract(q)) * 5.0;
		float seam = (1.0 - smoothstep(0.012, 0.012 + px, min(e.x, e.y))) * clamp(0.03 / max(px, 0.03), 0.0, 1.0);
		c = vec3(0.24, 0.235, 0.225) * (0.55 + d * 0.9) * (0.75 + m * 0.5) * (1.0 - 0.4 * seam);
		rough = 0.9;
	}
	float ao = pow(COLOR.r, 2.2);
	float pud = smoothstep(0.52, 0.64, m) * wet;
	float ww = clamp(wet * 0.55 + pud, 0.0, 1.0);
	ALBEDO = c * mix(1.0, 0.55, ww) * ao;
	ROUGHNESS = mix(mix(rough, rough * 0.6, wet), 0.12, pud);
	SPECULAR = mix(0.3, 0.5, ww);
	NORMAL_MAP = vec3(dt.g, dt.b, 1.0);
	NORMAL_MAP_DEPTH = 0.6 * (1.0 - pud) * (1.0 - 0.85 * ice);
	ALBEDO = mix(ALBEDO, vec3(0.58, 0.70, 0.82) * (0.75 + d * 0.5), ice * 0.65);
	ROUGHNESS = mix(ROUGHNESS, 0.08, ice);
	if (baked) {
		vec4 local = texture(light_map, light_uv(wp.xz));
		ALBEDO *= sky_access(local.a, length(VERTEX));
		EMISSION += street_light(wp, CAMERA_POSITION_WORLD, local.rgb, ww * (0.38 + 0.62 * pud), d);
	}
	if (spots > 0.0) {
		float lx = texture(spot_tex, (wp.xz - spot_box.xy) * spot_box.zw).r;
		EMISSION += ALBEDO * spot_col * (lx * lx * 7.0 * spots);
	}
}
"""

# 不受光的顶点色（隧道、防雪棚里面：手机的太阳阴影只到 46 m，隧道里不能被太阳照亮）
const UNLIT := """
shader_type spatial;
render_mode unshaded, shadows_disabled;
void fragment() { ALBEDO = pow(COLOR.rgb, vec3(2.2)); }
"""

# 发光的顶点色：COLOR.a = 1 常亮（隧道灯、起点门灯条），< 1 只在灯亮的天气亮（路灯头、LED、航空障碍灯），白天是灯罩的暗色
const GLOW := """
shader_type spatial;
render_mode unshaded, shadows_disabled;
uniform float lights_on = 0.35;
uniform float gain = 2.6;
void fragment() {
	vec3 c = pow(COLOR.rgb, vec3(2.2));
	float k = COLOR.a > 0.99 ? 1.0 : clamp((lights_on - 0.35) / 1.85, 0.0, 1.0);
	ALBEDO = c * (0.22 + gain * k);
}
"""

# 楼（盒子）：COLOR.rgb 外墙底色，COLOR.a 每栋随机数；UV.x = 沿墙米数，UV.y = 离楼底米数。窗格程序画：层高 3.5 m，一层 4.2 m 是店面。
# 夜里一部分窗亮（每栋亮的比例、暖 / 冷色随机），远了窗子小于一个像素时换成平均值（不闪；远处天际线只剩一片灯光）。屋顶（法线朝上）不画窗
const FACADE := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
uniform float lights_on = 0.35;
uniform float wet = 0.0;
// 规格15 R7 室内（RealFx 按 Gfx.real 和画质设：均衡档以上 1）：近处的窗后按视线算出一间房（和 UE M_Hoshi_Facade 同一种 interior mapping）——
// 视线进窗格那么大的盒子（宽 = 列宽、高 = 层高、深 = 1.15 倍列宽），打到的面按房间随机上色：后墙带家具剪影和挂画、地板、天花板（中间一块灯板）、侧墙；
// 一部分窗有窗帘 / 百叶。夜里亮窗由天花板的灯照亮（离灯越远越暗），白天玻璃后面隐约看得见房间。远了（一个像素超过约 0.3 m）退回原来的平涂窗
uniform float interior = 0.0;
varying vec3 wn;
float band(float v, float a, float b, float w) { return smoothstep(a - w, a + w, v) * (1.0 - smoothstep(b - w, b + w, v)); }
float hash3(vec3 p) { return fract(sin(dot(p, vec3(12.9898, 78.233, 37.719))) * 43758.5453); }
void vertex() { wn = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz; }
void fragment() {
	vec3 base = pow(COLOR.rgb, vec3(2.2));
	float rnd = COLOR.a;
	float roof = step(0.5, wn.y);
	float night = clamp((lights_on - 0.35) / 1.85, 0.0, 1.0);
	float x = UV.x;
	float y = UV.y;
	float colw = mix(2.4, 3.6, fract(rnd * 7.13));
	float fy = (y - 4.2) / 3.5;
	vec2 cf = vec2(fract(x / colw), fract(fy));
	float px = (fwidth(x) + fwidth(y)) * 0.5;
	float aa = px / colw + 0.01;
	float upper = step(4.2, y) * (1.0 - roof);
	float win = band(cf.x, 0.16, 0.84, aa) * band(cf.y, 0.24, 0.84, px / 3.5 + 0.01) * upper;
	float far_k = smoothstep(0.35, 1.4, px);
	float frac_lit = mix(0.22, 0.62, fract(rnd * 3.71));
	float h = hash3(vec3(floor(fy), floor(x / colw), rnd * 97.0));
	float lit = mix(step(h, frac_lit), frac_lit, far_k);
	win = mix(win, 0.37 * upper, far_k);
	vec3 warm = mix(vec3(1.0, 0.76, 0.46), vec3(0.72, 0.86, 1.0), step(0.62, fract(h * 13.1 + rnd)));
	warm = mix(warm, vec3(0.92, 0.84, 0.72), far_k);
	float shop = step(0.3, y) * (1.0 - step(3.9, y)) * (1.0 - roof);
	vec3 glass = vec3(0.045, 0.055, 0.07);
	vec3 winE = warm;              // 亮窗的发光色（平涂）
	vec3 winA = glass;             // 窗玻璃的反照率
	float rk = interior * (1.0 - smoothstep(0.08, 0.3, px));
	if (rk > 0.0 && win > 0.01) {
		// 切线框架：UV 是米（U 沿墙、V 往上），从屏幕导数解出 dP/dU、dP/dV（视空间）
		vec3 dpx = dFdx(VERTEX);
		vec3 dpy = dFdy(VERTEX);
		vec2 dux = dFdx(UV);
		vec2 duy = dFdy(UV);
		float det = dux.x * duy.y - dux.y * duy.x;
		if (abs(det) > 1e-12) {
			vec3 tu = normalize((dpx * duy.y - dpy * dux.y) / det);
			vec3 tv = normalize((dpy * dux.x - dpx * duy.x) / det);
			vec3 rd = -VIEW;
			float depth = colw * 1.15;
			vec3 dd = vec3(dot(rd, tu) / colw, dot(rd, tv) / 3.5, max(dot(rd, -NORMAL), 0.04) / depth);
			dd = sign(dd + vec3(1e-9)) * max(abs(dd), vec3(1e-4));
			vec3 p0 = vec3(cf.x, cf.y, 0.0);
			vec3 tb = (step(vec3(0.0), dd) - p0) / dd;
			float t = min(min(tb.x, tb.y), tb.z);
			vec3 q = p0 + dd * t;
			vec3 wallc = mix(vec3(0.60, 0.56, 0.50), vec3(0.74, 0.74, 0.71), fract(h * 31.7)) * mix(vec3(1.0), vec3(0.93, 1.0, 1.08), step(0.7, fract(h * 5.3)));
			vec3 col = wallc * 0.86;
			float panel = 0.0;
			if (t == tb.z) {
				col = wallc;
				float fx = fract(h * 11.3);
				float sofa = step(q.y, 0.22 + 0.1 * fract(h * 3.1)) * step(abs(q.x - fx), 0.3);
				float pic = step(abs(q.x - (1.0 - fx)), 0.11) * step(abs(q.y - 0.56), 0.09) * step(0.45, fract(h * 2.3));
				col = mix(col, vec3(0.10, 0.085, 0.075), sofa);
				col = mix(col, vec3(0.32, 0.24, 0.20) + 0.22 * cos(6.2832 * (h * 3.0 + vec3(0.0, 0.33, 0.67))), pic * 0.85);
			} else if (t == tb.y) {
				if (dd.y > 0.0) {
					col = vec3(0.80);
					panel = 1.0 - smoothstep(0.30, 0.36, length((q.xz - vec2(0.5, 0.45)) * vec2(colw, depth)));
				} else {
					col = vec3(0.30, 0.22, 0.15) * (0.7 + 0.5 * fract(h * 9.1));
				}
			}
			// 夜里：天花板中间的灯，按到灯的距离衰减；白天：靠窗亮、往里暗
			vec3 lv = (q - vec3(0.5, 0.97, 0.45)) * vec3(colw, 3.5, depth);
			vec3 roomE = (col * (0.28 + 1.5 / (1.0 + dot(lv, lv) * 0.13)) + panel * 2.2) * warm;
			vec3 roomA = col * (0.25 + 0.55 * (1.0 - q.z)) * 0.32;
			// 窗帘（两边拉一半）/ 百叶（从上往下放一段）：贴在玻璃上，夜里被屋里的灯透过来照亮
			vec2 wq = vec2((cf.x - 0.16) / 0.68, (cf.y - 0.24) / 0.60);
			float ct = fract(h * 17.1);
			float cov = 0.0;
			if (ct < 0.32) {
				cov = step(wq.x, 0.14 + 0.22 * fract(h * 4.1)) + step(1.0 - wq.x, 0.14 + 0.22 * fract(h * 6.7));
			} else if (ct < 0.46) {
				cov = step(fract(wq.y * 16.0), 0.62) * step(1.0 - wq.y, 0.35 + 0.55 * fract(h * 8.8));
			}
			cov = clamp(cov, 0.0, 1.0);
			vec3 cloth = mix(vec3(0.78, 0.70, 0.58), vec3(0.62, 0.66, 0.70), step(0.5, fract(h * 23.3)));
			roomE = mix(roomE, cloth * warm * 0.95, cov);
			roomA = mix(roomA, cloth * 0.22, cov);
			winE = mix(winE, roomE, rk);
			winA = mix(winA, glass + roomA, rk);
		}
	}
	vec3 c = mix(base, winA, win);
	c = mix(c, vec3(0.05, 0.05, 0.055), shop * 0.7);
	c = mix(c, base * 0.42, roof);
	ALBEDO = c;
	ROUGHNESS = mix(mix(0.86, 0.22, win), 0.5, wet * (1.0 - roof) * 0.5);
	SPECULAR = mix(0.3, 0.55, win);
	EMISSION = (win * lit * winE * 1.5 + shop * vec3(1.0, 0.86, 0.62) * 0.8) * night;
}
"""

# 招牌 / 路牌：图集贴图（地图目录的 signs.png），夜里发光（glow_k：星汐湾的霓虹招牌亮，银岭峠的路牌只有一点反光）
const SIGN := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float lights_on = 0.35;
uniform float glow_k = 1.8;
void fragment() {
	vec3 t = texture(tex, UV).rgb * pow(COLOR.rgb, vec3(2.2));
	float night = clamp((lights_on - 0.35) / 1.85, 0.0, 1.0);
	ALBEDO = t;
	ROUGHNESS = 0.55;
	EMISSION = t * glow_k * mix(0.12, 1.0, night);
}
"""

# 大屏 / 屋顶广告：广告图集（ads.png，grid = 列, 行, 张数），每 9 秒换一张；COLOR.a = 起始张（每块屏不同步）。不受光，夜里更亮
const SCREEN := """
shader_type spatial;
render_mode unshaded, shadows_disabled;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 grid = vec3(4.0, 3.0, 12.0);
uniform float lights_on = 0.35;
void fragment() {
	float cell = mod(floor(TIME / 9.0 + COLOR.a * grid.z + 0.5), grid.z);
	vec2 off = vec2(mod(cell, grid.x), floor(cell / grid.x)) / grid.xy;
	vec3 t = texture(tex, UV + off).rgb;
	float night = clamp((lights_on - 0.35) / 1.85, 0.0, 1.0);
	ALBEDO = t * mix(0.85, 1.7, night);
}
"""

# 冰湖（银岭峠，能开 = 越野）：不透明的冰，深色透底 + 细节图等值线当裂纹 + 积雪斑。
# 冰面在碰撞上是越野（规格14 §1.8），地板是岩浆时和地形一样变岩浆（裂纹的算法和 TERRAIN 一样，改一处两处一起改）
const ICE := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
""" + CLOUD + """
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
global uniform float lava;     // 地板是岩浆（见 Mats.ensure_globals）
varying vec3 wp;
varying float cs;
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
// 低频值噪声（两个通道，0–1）：给岩浆的 Voronoi 坐标做域扭曲，远处的裂纹不成规整的格子（只在效果期间调用）
vec2 lava_vn(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(lava_h2(i), lava_h2(i + vec2(1.0, 0.0)), u.x), mix(lava_h2(i + vec2(0.0, 1.0)), lava_h2(i + vec2(1.0, 1.0)), u.x), u.y);
}
// 岩浆裂纹的取样坐标：约 3.6 m 一块，按两层低频噪声扭曲（约 22 m、8 m 一个起伏）
vec2 lava_uv(vec2 xz) {
	vec2 q = xz * 0.28;
	return q + (lava_vn(q * 0.16) - 0.5) * 1.7 + (lava_vn(q * 0.45 + vec2(17.0, 31.0)) - 0.5) * 0.7;
}
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; cs = cloud_shade(wp); }
void fragment() {
	float d = texture(detail, wp.xz * 0.045).r;
	float d2 = texture(detail, wp.xz * 0.011 + vec2(0.37, 0.71)).r;
	float px = max(fwidth(wp.x), fwidth(wp.z));
	float cr = (1.0 - smoothstep(0.0, 0.018 + px * 0.01, abs(d - 0.5))) * clamp(0.08 / max(px, 0.08), 0.0, 1.0);
	float snowp = smoothstep(0.56, 0.74, d2);
	vec3 c = mix(vec3(0.13, 0.26, 0.36), vec3(0.50, 0.64, 0.75), 0.35 + 0.45 * d);
	c *= 1.0 - 0.35 * cr * (1.0 - snowp);
	c = mix(c, vec3(0.84, 0.88, 0.93), snowp * 0.85);
	ALBEDO = c * cloud_mul(cs);
	ROUGHNESS = mix(0.07, 0.75, snowp);
	SPECULAR = 0.6;
	if (lava > 0.0) {
		float e = lava_edge(lava_uv(wp.xz));
		// 远处（80 m 以外）裂纹逐渐淡成均匀的暗红，格子在远处不显
		float crack = (1.0 - smoothstep(0.02, 0.10 + fwidth(e) * 1.5, e)) * (1.0 - 0.65 * smoothstep(80.0, 320.0, length(VERTEX)));
		float pulse = 0.78 + 0.22 * sin(TIME * 1.7 + dot(wp.xz, vec2(0.043, 0.061)));
		vec3 hot = mix(vec3(0.9, 0.16, 0.02), vec3(1.0, 0.6, 0.12), crack * crack);
		vec3 crust = vec3(0.05, 0.032, 0.026) * (0.55 + d * 0.9);
		float k = smoothstep(0.0, 0.7, lava);
		ALBEDO = mix(ALBEDO, crust, k);
		ROUGHNESS = mix(ROUGHNESS, 1.0, k);
		SPECULAR = mix(SPECULAR, 0.2, k);
		EMISSION = hot * (crack * 1.7 + 0.05) * pulse * smoothstep(0.2, 1.0, lava);
	}
}
"""

# 海面上的灯光倒影（星汐湾；Mobile 没有 SSR）：每条 4 个顶点都在灯下方的水面上（UV = (±1, 0..1)），顶点着色器把它拉成一条朝镜头的光带，
# 越远越长越宽；夜里才有，雨夜更亮。加色混合、不写深度。world.gd 给 Refl_ 节点加大包围盒（顶点都缩在根部）
const REFL := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled;
uniform float lights_on = 0.35;
uniform float wet = 0.0;
varying vec4 col;
varying float fade;
void vertex() {
	vec3 root = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 cam = INV_VIEW_MATRIX[3].xyz;
	vec2 to = cam.xz - root.xz;
	float dist = max(length(to), 0.001);
	vec2 dir = to / dist;
	vec2 side = vec2(-dir.y, dir.x);
	float slen = clamp(dist * 0.35, 4.0, 42.0);
	float wdt = clamp(dist * 0.012, 0.35, 2.2);
	vec2 p = root.xz + side * UV.x * wdt + dir * UV.y * slen;
	POSITION = PROJECTION_MATRIX * (VIEW_MATRIX * vec4(p.x, root.y, p.y, 1.0));
	col = COLOR;
	fade = 1.0 - smoothstep(900.0, 1800.0, dist);
}
void fragment() {
	float night = clamp((lights_on - 0.35) / 1.85, 0.0, 1.0);
	float a = (1.0 - abs(UV.x)) * smoothstep(0.0, 0.12, UV.y) * (1.0 - smoothstep(0.35, 1.0, UV.y));
	float flick = 0.72 + 0.28 * sin(TIME * 2.3 + UV.y * 9.0 + col.a * 31.0);
	ALBEDO = pow(col.rgb, vec3(2.2)) * a * col.a * night * flick * fade * (1.2 + 0.8 * wet);
}
"""

# 银岭峠的雪墙（压实的雪，规格14 §5 / UE M_GinreiSnowWall）：一张 snow_n.png（R 细节、GB 法线，Snow004）三平面投影 —— 雪墙顺着路弯，
# 没有好用的 UV；一个采样器、三次取样。顶点色 = 雪色（底部泥水已经烘进去），alpha = 离路面多高 / 16 m：雪层线顺着路的坡度走，远了淡掉
const SNOWWALL := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
""" + CLOUD + """
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform float wet = 0.0;
varying vec3 wp;
varying vec3 wn;
varying float cs;
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	cs = cloud_shade(wp);
	wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}
void fragment() {
	vec3 b = pow(abs(wn), vec3(4.0));
	b /= max(b.x + b.y + b.z, 0.0001);
	vec4 tx = texture(detail, wp.zy * 0.4);
	vec4 ty = texture(detail, wp.xz * 0.4 + vec2(0.31, 0.17));
	vec4 tz = texture(detail, wp.xy * 0.4 + vec2(0.67, 0.43));
	float d = tx.r * b.x + ty.r * b.y + tz.r * b.z;
	// 法线：三个投影的切线空间 XY（GB 通道）按各自的投影轴放回世界空间，按权重加到几何法线上
	vec2 gx = tx.gb * 2.0 - 1.0;
	vec2 gy = ty.gb * 2.0 - 1.0;
	vec2 gz = tz.gb * 2.0 - 1.0;
	vec3 n = normalize(wn + 0.55 * (b.x * vec3(0.0, gx.y, gx.x) + b.y * vec3(gy.x, 0.0, gy.y) + b.z * vec3(gz.x, gz.y, 0.0)));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);
	// 雪层：层厚约 0.44 m，压实层之间一道偏蓝的冰线；只在墙面上（雪檐、顶面不画）
	float hr = COLOR.a * 16.0;
	float lay = fract(hr / 0.44 + (d - 0.5) * 0.6);
	float px = fwidth(hr) * 2.0 + 0.001;
	float line = (1.0 - smoothstep(0.0, 0.06 + px, min(lay, 1.0 - lay))) * clamp(0.05 / px, 0.0, 1.0);
	float wall = 1.0 - smoothstep(0.55, 0.8, wn.y);
	vec3 c = pow(COLOR.rgb, vec3(2.2)) * (0.80 + 0.40 * d);
	c = mix(c, c * vec3(0.78, 0.86, 0.97), line * wall * 0.6);
	// 旋转除雪车切出来的竖向刀纹（很淡）
	float cut = 0.5 + 0.5 * sin((wp.x + wp.z) * 3.1 + hr * 0.7);
	c *= 1.0 - 0.05 * cut * wall * clamp(0.2 / px, 0.0, 1.0);
	ALBEDO = c * cloud_mul(cs);
	ROUGHNESS = mix(0.82, 0.5, wet);
	SPECULAR = 0.28;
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
		vec3 reflection = lo_at(vec2(fract(u + 0.25), v)) * gain;
		// 让漆面与水面反射的地平线也带有天空里的雾色和夕照。
		float belt = 1.0 - smoothstep(0.0, 0.19, abs(EYEDIR.y));
		float sunset = warm * pow(max(0.0, cos(az - sun_az)), 4.0);
		COLOR = mix(reflection, horizon, belt * haze_k * 0.28) + vec3(0.45, 0.20, 0.06) * belt * sunset;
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
	if car_id == "M4Void":
		d["Accent"] = std(Color(0.005, 0.69, 0.91), 0.26, 0.21, 0.5)
		d["Rim"] = std(Color(0.038, 0.042, 0.051), 0.74, 0.22, 0.5)
		d.Rim.set_meta(&"stock_color", d.Rim.albedo_color)
		d["Caliper"] = std(Color(0.075, 0.081, 0.10), 0.33, 0.3, 0.5)
		d["Cabin"] = std(Color(0.032, 0.03, 0.035), 0.0, 0.58, 0.4)
		d["Letter"] = d.Dark
		d["Grille"] = std(Color(0.042, 0.048, 0.057), 0.5, 0.28, 0.5)
		d["Liner"] = std(Color(0.009, 0.009, 0.01), 0.0, 0.86, 0.20)
		d.Liner.cull_mode = BaseMaterial3D.CULL_DISABLED
		d["Exhaust"] = std(Color(0.22, 0.23, 0.25), 0.91, 0.27, 0.5)
		d["Running"] = h.duplicate()
		d.Running.emission = Color(1.0, 0.70, 0.10)
		d.Running.albedo_color = d.Running.emission
		d["Ambient"] = h.duplicate()
		d.Ambient.emission = Color(0.75, 0.58, 1.0)
		d.Ambient.albedo_color = d.Ambient.emission
		d.Ambient.emission_energy_multiplier = 0.5
		d["Glass"] = car_glass(Color(0.009, 0.015, 0.025), 0.43)
		d["Lens"] = car_glass(Color(0.02, 0.022, 0.025), 0.16)
		d["RearLens"] = car_glass(Color(0.16, 0.004, 0.003), 0.38)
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

static func car_glass(tint: Color, opacity: float) -> StandardMaterial3D:
	var glass := std(tint, 0.0, 0.025, 0.65)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.albedo_color.a = opacity
	glass.set_meta(&"base_opacity", opacity)
	return glass

# 车漆清漆（规格14 §4.2 G2）：清漆层很光滑（引擎把 clearcoat_roughness 0–1 映射到实际粗糙度 0.001–0.1，0.29 ≈ 0.030），
# 清楚地反射天空辐射度图；底层粗糙度提到 0.28–0.43（金属漆的颗粒感），亮面交给清漆。只多一点车身像素上的计算，不加采样器
static func coat(m: StandardMaterial3D, rough: float) -> void:
	m.clearcoat_enabled = true
	m.clearcoat = 1.0
	m.clearcoat_roughness = 0.29
	m.roughness = clampf(rough + 0.08, 0.28, 0.43)
	m.rim_enabled = true
	m.rim = 0.22
	m.rim_tint = 0.18

static func std(c: Color, metal: float, rough: float, spec: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c.linear_to_srgb()
	m.metallic = metal
	m.roughness = rough
	m.metallic_specular = spec
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	return m
