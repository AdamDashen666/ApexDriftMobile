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

# 中远树和近景外圈走不透明队列，保留远处叶冠的覆盖率。
const TREE_CUT := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
float mip_alpha(float a, vec2 coord, float gain) {
	vec2 dx = dFdx(coord);
	return a * (1.0 + gain * 0.5 * log2(max(1.0, dot(dx, dx))));
}
"""

# 近景和灌木用 MSAA 覆盖率。先在 float 上求导，避开 Mobile 对 half 求 fwidth 的无效指令。
# 保留深度写入及投影，阴影图仍按覆盖率门槛裁剪。
const TREE_AA := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled, alpha_to_coverage, depth_prepass_alpha, depth_draw_always;
float edge_alpha(float a, vec2 coord, float threshold) {
	vec2 dx = dFdx(coord);
	vec2 dy = dFdy(coord);
	float mip = 0.5 * log2(max(1.0, max(dot(dx, dx), dot(dy, dy))));
	float coverage = a * (1.0 + 0.25 * mip);
	return clamp((coverage - threshold) / max(fwidth(coverage), 0.0001) + 0.5, 0.0, 1.0);
}
"""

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
const LIGHT_MAP := """
uniform sampler2D light_map : filter_linear_mipmap, repeat_disable;
uniform bool baked = false;
vec2 light_uv(vec2 xz) {
	return vec2(0.5) + xz * (0.5 / vec2(textureSize(light_map, 0)));
}
"""
const BAKED := LIGHT_MAP + """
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
		light += lamp * lamp * (0.31 + 0.54 * noise) * water * fade;
	}
	return light * power;
}
"""

# 接触阴影和雨天近处车影共用车底的一个平面。沿反射射线找车侧或前后端，
# 查 scripts/bake_car_reflections.py 烘好的遮罩。地面干燥时只画原来的小平面。
const CONTACT := """
shader_type spatial;
render_mode unshaded, depth_draw_never, shadows_disabled, blend_mix;
uniform vec4 axles;
uniform vec4 bounds;   // 车头、车尾、半宽、图集行号
uniform vec3 shine;    // 地面反射率、前灯、尾灯
uniform vec3 paint : source_color;
uniform float opacity = 1.0;
// 每辆车一行，只采原级，避免远级串到相邻车型，以及非整次幂图集的 ASTC 解压对齐错误。
uniform sampler2D masks : filter_linear, repeat_disable;
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
varying vec2 pos;
varying vec2 ground;
varying flat vec3 eye;
void vertex() {
	if (shine.x > 0.0) {
		vec3 delta = CAMERA_POSITION_WORLD - MODEL_MATRIX[3].xyz;
		mat3 basis = mat3(MODEL_MATRIX);
		vec3 scale_sq = vec3(dot(basis[0], basis[0]), dot(basis[1], basis[1]), dot(basis[2], basis[2]));
		eye = (delta * basis) / max(scale_sq, vec3(0.0001));
		vec2 extend = max(abs(eye.xz) - abs(VERTEX.xz), vec2(0.0)) * (2.1 / (max(eye.y, 0.1) + 2.1));
		VERTEX.xz += step(vec2(0.0), eye.xz * VERTEX.xz) * sign(eye.xz) * min(extend, vec2(5.0));
		ground = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	}
	pos = VERTEX.xz;
}
void fragment() {
	vec2 wheel = pos.x > 0.0 ? axles.xy : axles.zw;
	float body = length(max(abs(pos) - vec2(1.64, bounds.z * 0.68), vec2(0.0)) / vec2(1.12, 0.86));
	float tire = length((abs(pos) - wheel) / vec2(0.52, 0.31));
	float shadow = 0.79 * (1.0 - smoothstep(0.0, 1.0, body)) + 0.34 * (1.0 - smoothstep(0.05, 1.0, tire));
	vec3 color = vec3(0.0);
	float alpha = min(1.0, shadow);
	if (shine.x > 0.0 && eye.y > 0.12) {
		vec2 half_size = vec2(eye.x > 0.0 ? bounds.x : -bounds.y, bounds.z);
		vec2 slope = (eye.xz - pos) / eye.y;
		vec2 plane = (pos * sign(eye.xz) - half_size) / max(vec2(0.001), slope * sign(eye.xz));
		float height = max(plane.x, plane.y);
		vec3 grit = textureLod(detail, ground * 0.23, 0.0).rgb - 0.5;
		height += grit.g * 0.09;
		vec2 hit = pos - slope * height;
		bool end = plane.x > plane.y;
		float center = end ? (eye.x > 0.0 ? 0.875 : 0.625) : 0.25;
		float extent = end ? 0.12 : 0.245;
		float offset = (end ? hit.y : hit.x) / 11.2 + 0.004 * grit.b;
		float x = center + clamp(offset, -extent, extent);
		float row = bounds.w + clamp(height / 2.8, 0.01, 0.99);
		vec2 uv = vec2(x, row * 128.0 / float(textureSize(masks, 0).y));
		vec4 mask = textureLod(masks, uv, 0.0);
		float cover = smoothstep(0.0, 0.12, height) * (1.0 - smoothstep(1.2, 2.6, height));
		cover *= 1.0 - smoothstep(extent - 0.01, extent, abs(offset));
		float wet = clamp(0.62 + grit.r * 4.5, 0.1, 1.0) * shine.x;
		float strength = mask.a * cover * wet;
		vec3 lamps = hit.x < 0.0 ? vec3(1.0, 0.012, 0.008) * shine.z : vec3(0.9, 0.95, 1.0) * shine.y;
		color = (vec3(mask.r * 0.067) + paint * mask.g * 0.13 + lamps * mask.b * 0.32) * strength;
		alpha = mix(alpha, 1.0, strength * 0.78);
	}
	ALBEDO = color / max(alpha, 0.001);
	ALPHA = alpha * opacity;
}
"""

# 车灯的光斑来自实际发光三角形。四角的微小偏移用于在 GLB 里保留面，展开时先还原中心。
const LAMP_GLOW := """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
uniform vec2 lamps;
varying vec2 disc;
varying flat vec3 tint;
void vertex() {
	disc = COLOR.rg * 2.0 - 1.0;
	vec3 p = VERTEX;
	p.yz -= disc.yx * 0.006;
	vec3 eye = MODELVIEW_MATRIX[3].xyz + mat3(MODELVIEW_MATRIX) * p;
	float dist = length(eye);
	vec3 axis = MODELVIEW_MATRIX[0].xyz;
	float toward = -sign(p.x) * dot(eye, axis) / max(dist * length(axis), 0.0001);
	float facing = smoothstep(0.03, 0.68, toward);
	float fade = smoothstep(0.45, 1.6, dist) * (1.0 - smoothstep(14.0, 26.0, dist));
	float radius = 0.146 * min(1.6, length(MODELVIEW_MATRIX[2].xyz));
	float power = max(0.0, p.x < 0.0 ? 0.15 * (lamps.x - 1.28) : 0.086 * (lamps.y - 0.8));
	eye.xy += disc * radius * step(0.0001, facing * fade * power);
	eye.z += radius * 0.43;
	POSITION = PROJECTION_MATRIX * vec4(eye, 1.0);
	vec3 front = mix(vec3(0.84, 0.93, 1.0), vec3(1.0, 0.37, 0.03), COLOR.b);
	vec3 rear = vec3(1.0, 0.024, 0.008);
	tint = COLOR.a * facing * fade * power * (p.x < 0.0 ? rear : front);
}
void fragment() {
	float d = dot(disc, disc);
	float halo = (1.0 - smoothstep(0.0, 1.0, d)) / (1.0 + 13.0 * d);
	ALBEDO = tint * halo;
	ALPHA = 1.0;
}
"""

const ROAD := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
""" + CLOUD + WET_LIGHT + """
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform sampler2D surface_map : filter_linear_mipmap, repeat_enable;
uniform float wet = 0.0;
uniform bool center_dash = true;
uniform bool yellow = false;
uniform bool winter = false;
uniform bool bridge = false;
uniform float road_gain = 1.0;
uniform vec3 line_col = vec3(0.62, 0.62, 0.60);
uniform float ice = 0.0;     // 随机效果“冰面”：路面泛蓝白、变亮滑（0 = 平时）
// v2.14 新图（规格14 §5 / MAPS_v2.14_plan §6.6）：路灯光斑烘成俯视照度图（星汐湾 spots.png），夜里按天气的 spots 加到路面上；别的图 spots = 0
uniform sampler2D spot_tex : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform vec4 spot_box = vec4(0.0);    // 光斑图铺的范围：x0, z0, 1/宽, 1/高（Godot x / z，米）
uniform float spots = 0.0;
// 两段高架按原图的 13 个采样点一盏灯，左右交替，桥头各取第一盏的里程。
vec2 deck_lamp(float s, bool bridge_span) {
	float start = bridge_span ? 3489.68 : 1596.31;
	float k = clamp(round((s - start) / 39.0073), 0.0, 36.0);
	float side = (1.0 - 2.0 * mod(k, 2.0)) * (bridge_span ? 1.0 : -1.0);
	return vec2(side * 6.85, start + k * 39.0073);
}
varying vec3 wp;
varying float cs;
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	cs = cloud_shade(wp);
	COLOR.r = pow(COLOR.r, 2.2);
}
void fragment() {
	float lat = (UV.x - 0.5) * 15.0;
	float s = UV.y * 15.0;
	float al = abs(lat);
	// 细节图（规格14 G6）：R = 沥青细节，G / B = 路面法线的 X / Y（同一次采样，采样器数量不变）
	vec4 dt = texture(detail, UV * 3.0);
	float d = dt.r;
	// 遮蔽在顶点解码。scripts/bake_road.py 把修补、车辙和积水地形烘到原有大尺度采样里。
	float ao = COLOR.r;
	vec4 surface = texture(surface_map, vec2(UV.x, s / 72.0));
	float grain = clamp((d - 0.5) * 4.10 + 1.0, 0.28, 1.85);
	vec3 c = vec3(0.175, 0.169, 0.163) * (grain * road_gain * mix(0.65, surface.r, 0.78));
	float w = fwidth(lat) + 0.012;
	float edge = 1.0 - smoothstep(0.085, 0.085 + w, abs(al - 6.75));
	float center = 1.0 - smoothstep(0.07, 0.07 + w, abs(al - (winter ? 0.16 : 0.0)));
	float dash = center_dash ? step(fract(s / 10.0), 0.5) * center : 0.0;
	float yel = yellow ? center : 0.0;
	float wear = clamp(0.90 + (d - 0.5) * 1.7, 0.0, 1.0);
	c = mix(c, line_col, max(edge, dash) * wear);
	c = mix(c, vec3(0.70, 0.46, 0.07), yel * wear);
	float paint = max(max(edge, dash), yel) * wear;
	// 星汐湾海底隧道里 AO 低于 0.3，进洞时积水和反射一起褪去。
	float moisture = wet * (spots > 0.0 ? smoothstep(0.24, 0.78, ao) : 1.0);
	float pud = smoothstep(0.77, 0.86, surface.a + moisture * 0.35) * min(moisture * 2.0, 1.0);
	float ww = min(1.0, moisture * 0.58 + pud);
	float rough = mix(0.82, 0.92, d) - 0.52 * surface.g;
	rough = mix(rough, 0.55, paint) * (1.0 - 0.67 * moisture);
	if (winter) {
		float snow = clamp(surface.b * (grain * 1.7 - 1.16), 0.0, 1.0);
		c = mix(c, vec3(0.42, 0.43, 0.45), snow);
		rough = mix(max(rough - 0.12, 0.22), 0.67, snow);
		ww *= 1.0 - snow;
		pud = 0.0;
	}
	ALBEDO = c * (1.0 - 0.59 * ww) * ao;
	ROUGHNESS = mix(rough, 0.035, pud);
	SPECULAR = mix(0.265, 0.48, ww) * mix(0.28, 1.0, ao) * (1.0 - spots * 0.43);
	NORMAL_MAP = vec3(dt.g, dt.b, 1.0);
	NORMAL_MAP_DEPTH = mix(0.9 - 0.42 * moisture, 0.11, max(paint, pud)) * (1.0 - 0.85 * ice);
	ALBEDO = mix(ALBEDO, vec3(0.58, 0.70, 0.82) * (0.75 + d * 0.5), ice * 0.65);
	ROUGHNESS = mix(ROUGHNESS, 0.08, ice);
	SPECULAR = mix(SPECULAR, 0.65, ice);
	ALBEDO *= cloud_mul(cs);
	// 赤岬红白护栏沿样条每 9 m 换色。在路面切线空间求倒影与高 1.05 m 的侧壁交点。
	if (bridge && al > 3.5 && wet > 0.0) {
		float side = -dot(VIEW, TANGENT) * sign(lat);
		float travel = (7.9 - al) / max(side, 0.001);
		float h = travel * dot(VIEW, NORMAL);
		float stripe = fract((s + travel * dot(VIEW, BINORMAL) + (d - 0.5) * 0.75) / 18.0);
		vec3 rail = mix(vec3(0.94, 0.11, 0.025), vec3(0.91, 0.91, 0.82), step(0.5, stripe));
		float coverage = (1.0 - smoothstep(0.94, 1.16, h + (d - 0.5) * 0.5)) * step(0.0, side);
		float weight = coverage * (0.44 * wet + 0.47 * pud);
		ALBEDO = mix(ALBEDO, rail * 0.58, weight);
		SPECULAR *= 1.0 - weight;
	}
	if (baked) {
		vec4 local = texture(light_map, light_uv(wp.xz));
		ALBEDO *= sky_access(local.a, length(VERTEX));
		// 高架、引桥和海底隧道下方还有街道，反射不能把另一层的路灯投进来。
		float same_level = spots > 0.0 ? 1.0 - smoothstep(0.12, 0.80, abs(wp.y - 3.0)) : 1.0;
		if (same_level > 0.0) {
			EMISSION += street_light(wp, CAMERA_POSITION_WORLD, local.rgb, ww * (0.14 + 0.86 * pud), d) * same_level;
		}
		// 地堑壁灯约在路面上方 3.35 m。沿反射光线查照度图，隧道内部的 AO 低于 0.3。
		if (spots > 0.0 && ao > 0.30 && ao < 0.99 && wp.y < 3.0) {
			vec3 eye = CAMERA_POSITION_WORLD;
			float t = 3.35 / max(0.8, dot(VIEW, NORMAL) * length(VERTEX));
			vec2 hit = wp.xz + (wp.xz - eye.xz) * (t + (d - 0.5) * 0.18);
			float lamp = textureLod(light_map, light_uv(hit), 1.15).r;
			float trench = smoothstep(0.30, 0.72, ao) * (1.0 - smoothstep(0.80, 0.99, ao));
			float wall = smoothstep(1.0, 6.5, al);
			EMISSION += vec3(1.0, 0.92, 0.80) * trench * (0.023 + 1.2 * local.r + (0.040 * wall + 13.0 * lamp * lamp) * ww);
		}
		if (winter) {
			EMISSION += local.rgb * vec3(0.85, 0.74, 0.62) * smoothstep(0.35, 1.35, lights_on);
		}
	}
	if (spots > 0.0) {
		// 光斑图存的是（照度 / 参考照度）^(1/2.2)：平方近似回到照度，当作灯照在路面上的漫反射（反照率 × 照度）
		vec3 lx = texture(spot_tex, (wp.xz - spot_box.xy) * spot_box.zw).rgb;
		EMISSION += ALBEDO * vec3(1.0, 0.86, 0.70) * (lx * lx * 7.0 * spots * ao) * (1.0 - smoothstep(0.12, 0.80, abs(wp.y - 3.0)));
		// 斜拉桥和高架的光源高于市区照度图。路面切线空间里的反射射线与灯头平面相交。
		float deck = smoothstep(0.12, 0.8, wp.y - 3.0);
		if (deck > 0.0 && ((s > 1576.0 && s < 3045.0) || (s > 3469.0 && s < 4950.0))) {
			bool span = s > 3300.0;
			vec2 road = vec2(lat, s);
			vec2 direct = road - deck_lamp(s, span);
			float pool = max(0.0, 1.0 - dot(direct, direct) / 245.0);
			ALBEDO *= 1.0 - 0.52 * deck;
			EMISSION += vec3(0.85, 0.92, 1.0) * ALBEDO * (1.56 * pool * pool * deck * spots);
			ROUGHNESS = max(ROUGHNESS, deck * 0.31);
			SPECULAR *= 1.0 - deck * 0.47;
			if (moisture > 0.42) {
				vec2 ray = vec2(-dot(VIEW, TANGENT), dot(VIEW, BINORMAL));
				float nv = max(dot(VIEW, NORMAL), 0.04);
				vec2 hit = road + ray * (6.8 / nv);
				vec2 offset = hit - deck_lamp(hit.y, span);
				vec2 blur = offset - ray * dot(offset, ray) * (1.0 - nv * 0.50);
				blur = blur * (nv * 1.06) + (dt.gb - 0.5) * 1.45 + (d - 0.5) * 1.38;
				float r2 = dot(blur, blur);
				float strength = (1.0 - smoothstep(0.01, 0.64, r2)) / (1.0 + 19.0 * r2);
				EMISSION += vec3(0.85, 0.92, 1.0) * (strength * deck * smoothstep(0.13, 0.41, nv) * smoothstep(0.42, 0.9, moisture) * (1.0 + pud));
			}
		}
		// 隧道里的顶灯沿行车方向照亮路面和两条边线。
		float strip = 1.0 - smoothstep(0.12, 2.2, abs(al - 4.3));
		EMISSION += vec3(0.062, 0.053, 0.043) * (0.52 + 0.72 * d + 0.48 * strip + 1.8 * edge) * (1.0 - smoothstep(0.23, 0.56, ao));
	}
}
"""

const SHOULDER := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
""" + CLOUD + """
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform vec3 tint : source_color = vec3(0.44, 0.55, 0.22);
uniform bool curbs = false;
varying float cs;
void vertex() {
	cs = cloud_shade((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz);
	COLOR.rgb = pow(COLOR.rgb, vec3(2.2));
}
void fragment() {
	float al = abs((UV.x - 0.5) * 15.0);
	float d = texture(detail, UV * 5.0).r;
	vec3 conc = vec3(0.24, 0.225, 0.205) * max(0.14, 1.0 + (d - 0.5) * 5.4);
	vec3 grav = vec3(0.17, 0.15, 0.13) * max(0.18, 1.0 + (d - 0.5) * 4.2);
	vec3 gr = tint * (0.45 + d * 1.1);
	vec3 c = mix(conc, grav, smoothstep(8.3, 8.7, al));
	c = mix(c, gr, smoothstep(9.2, 10.2, al + (d - 0.5) * 1.6));
	if (curbs) {
		// 黑潮路肩沿用路面采样。G 标出有红白路缘的弯，B 是相对标准宽度的加宽量。
		float edge = 8.05 * (1.0 + 0.14 * COLOR.b);
		float lat = abs(al - edge);
		float px = max(0.01, fwidth(al));
		float span = UV.y * (15.0 / 4.0);
		float aa = min(0.25, fwidth(span) + 0.005);
		float white = smoothstep(0.25 - aa, 0.25 + aa, abs(fract(span) - 0.5));
		vec3 stripe = mix(vec3(0.64, 0.025, 0.018), vec3(0.84, 0.82, 0.76), white);
		float weight = smoothstep(0.22, 0.78, COLOR.g) * (1.0 - smoothstep(0.43, 0.46 + px, lat));
		c = mix(c, stripe * (0.68 + 0.64 * d), weight);
	}
	ALBEDO = c * COLOR.r * cloud_mul(cs);   // G3 顶点 AO（树冠下、护栏脚）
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
uniform bool winter = false;
varying float cliff;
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
	// 雪地和岩面复用一次采样。把高差投到纹理坐标，避免陡壁拉成竖条。
	cliff = winter ? 1.0 - smoothstep(0.52, 0.84, NORMAL.y) : 0.0;
	UV2 = winter ? (wp.xz + wp.y * vec2(0.52, 0.81)) / 7.5 : wp.xz * 0.23;
	UV = (p - gbox.xy) * gbox.zw;
	if (hole) {
		VERTEX = vec3(uintBitsToFloat(uint(2143289344)));
	}
}
void fragment() {
	vec3 g = texture(ground, UV).rgb;
	vec3 grain = texture(detail, UV2).rgb;
	float d = grain.r;
	float f = clamp(1.0 - length(VERTEX) / 140.0, 0.0, 1.0);
	ALBEDO = g * gain * max(0.2, 1.0 + (d - 0.5) * (f * 4.0 + 0.35) * detail_k) * cloud_mul(cs);
	if (winter) {
		float stone = clamp(grain.g * 0.73 + (grain.b - 0.5) * 0.43, 0.09, 0.62);
		float rock = smoothstep(0.09, 0.95, cliff + grain.g * 0.85 - 0.43);
		ALBEDO *= mix(0.88, stone, rock);
	}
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

# 合掌造、町家和茶屋共用图集。A 是纸窗与提灯亮度，不参与透明混合。
const MINKA := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
""" + CLOUD + """
uniform sampler2D atlas : source_color, filter_linear_mipmap, repeat_disable;
uniform float lights_on = 0.35;
varying float cs;
void vertex() { cs = cloud_shade((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz); }
void fragment() {
	vec4 wall = texture(atlas, UV);
	ALBEDO = wall.rgb * cloud_mul(cs);
	ROUGHNESS = 0.82;
	SPECULAR = 0.22;
	EMISSION = mix(vec3(1.5, 0.86, 0.35), wall.rgb * 1.36, smoothstep(0.48, 0.8, wall.a)) * wall.a * lights_on;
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
uniform bool fuji = false;
uniform vec3 haze_col : source_color = vec3(0.62, 0.72, 0.84);
varying vec3 wp;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	// 远山上的云影最显眼（UE 云影淡出距离也放到 10 km）。远景环的顶点稀，这里逐像素算（几公里外一个像素约 10 m，和 2 级 mip 的格子差不多大，不闪）
	vec3 far_tint = pow(COLOR.rgb, vec3(2.2));
	if (fuji) {
		// 静止的山纹和移动的云影共用一张噪声图。雪线和林线按海拔分层。
		vec2 slope_uv = vec2(dot(wp.xz, vec2(0.799, 0.602)), dot(wp.xz, vec2(-0.602, 0.799)));
		float detail = textureLod(cloud_tex, fract(slope_uv * 0.00069), 1.0).r - 0.5;
		float tree = 1.0 - smoothstep(1090.0, 1470.0, wp.y + detail * 320.0);
		vec3 woodland = mix(vec3(0.050, 0.096, 0.047), far_tint, 0.57) * 1.21;
		float snow_cap = smoothstep(1670.0, 2170.0, wp.y + detail * 325.0);
		vec3 top = mix(vec3(0.205, 0.16, 0.14), vec3(0.83, 0.86, 0.92) * 0.9, snow_cap);
		far_tint = mix(top, woodland, tree) * clamp(1.0 + 1.1 * detail, 0.14, 2.2);
		EMISSION = far_tint * 0.078 + vec3(0.019, 0.020, 0.015) * tree + haze_col * (1.0 - smoothstep(0.0, 480.0, wp.y)) * 0.23;
	}
	ALBEDO = far_tint * cloud_mul(cloud_shade(wp));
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
uniform float spots = 0.0;
uniform float floor_value = 0.058;
varying vec3 wp;
void vertex() { wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() {
	ALBEDO = max(pow(COLOR.rgb, vec3(2.2)), vec3(floor_value)) * (0.62 + texture(detail, wp.xz * 0.25).r * 0.75);
	EMISSION = ALBEDO * (0.30 * spots);
	ROUGHNESS = 0.9;
}
"""

# 赤岬的海面在世界高度 0。沿反射射线把远山和风机压到水面上方的浅层，
# 用原网格和顶点光照保留视差，桥面和护栏仍可按深度遮挡它们。
const SEA_REFLECTION := """
shader_type spatial;
render_mode cull_front, vertex_lighting, diffuse_lambert, specular_disabled, shadows_disabled;
uniform sampler2D waves : filter_linear_mipmap, repeat_enable;
varying vec2 sea;
void vertex() {
	vec3 eye = CAMERA_POSITION_WORLD;
	float coast = smoothstep(530.0, 680.0, distance(eye.xz, VERTEX.xz));
	float h = max(0.0, VERTEX.y) * (1.0 - 0.10 * coast);
	float height = max(0.1, eye.y);
	float depth = min(0.35, height * 0.08) * height / (height + h);
	float t = (height - depth) / (height + h);
	VERTEX.xz = mix(eye.xz, VERTEX.xz, t);
	VERTEX.y = depth;
	sea = VERTEX.xz;
	COLOR.rgb = mix(COLOR.rgb, vec3(0.23, 0.29, 0.37), mix(0.38, 0.69, coast));
	NORMAL = mix(NORMAL, vec3(0.0, 1.0, 0.0), 0.8 * coast);
}
void fragment() {
	float noise = texture(waves, sea * vec2(0.077, 0.105) + TIME * vec2(0.012, 0.009)).r;
	ALBEDO = COLOR.rgb * (0.92 + (noise - 0.5) * 1.80);
}
"""

# 星汐湾城区的街道、步道同高。把原楼体和招牌沿镜面射线压到 3 m 街面与标线之间，
# 用微小的高度差让近楼遮住远楼。原网格的 UV 按投影比例校正，避免窗户斜拉变形。
const CITY_REFLECTION := """
shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;
uniform sampler2D signs : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform sampler2D macro_t : filter_linear_mipmap, repeat_enable;
uniform bool board = false;
uniform float wet = 0.0;
varying vec3 ground;
varying vec3 coord;
void vertex() {
	vec3 eye = CAMERA_POSITION_WORLD;
	float dist = distance(eye.xz, VERTEX.xz);
	float height = max(0.1, eye.y - 3.0);
	float h = max(0.0, VERTEX.y - 3.0);
	float offset = 0.002 + 0.016 * height / (height + h);
	float t = (height - offset) / (height + h);
	float fade = (1.0 - smoothstep(48.0, 88.0, dist)) * (1.0 - smoothstep(5.0, 11.0, height));
	coord = vec3(UV, 1.0) * t;
	VERTEX.xz = mix(eye.xz, VERTEX.xz, t);
	VERTEX.y = 3.0 + offset;
	ground = vec3(VERTEX.xz, fade);
	// 只在反光已经完全淡出的远街区收拢顶点，始终留在街面，避免跨过镜头近裁剪面。
	float active = (1.0 - smoothstep(112.0, 170.0, dist)) * step(3.10, eye.y) * step(eye.y, 14.0);
	VERTEX.xz = mix(eye.xz, VERTEX.xz, active);
}
void fragment() {
	vec3 d = texture(detail, ground.xy * 0.19).rgb - 0.5;
	float m = texture(macro_t, ground.xy * 0.027).r;
	vec2 uv = coord.xy / max(0.001, coord.z);
	float cover = smoothstep(0.60, 0.70, m + 0.21 * wet + d.r * 0.11);
	float w = cover * ground.z * smoothstep(0.52, 0.93, wet);
	if (!board) { w *= smoothstep(3.5, 8.6, uv.y); }
	if (w < 0.24) { discard; }
	vec3 c;
	if (board) {
		c = textureLod(signs, uv + d.gb * 0.002, 1.6).rgb * 0.72;
	} else {
		vec2 cell = vec2(uv.x / mix(2.4, 3.6, fract(COLOR.a * 7.13)), (uv.y - 4.2) / 3.5) + d.gb * 0.042;
		vec2 pane = 1.0 - smoothstep(vec2(0.20), vec2(0.37), abs(fract(cell) - 0.5));
		float rnd = fract(sin(dot(vec3(floor(cell.yx), COLOR.a * 97.0), vec3(12.9898, 78.233, 37.719))) * 43758.5453);
		float lit = step(rnd, mix(0.22, 0.62, fract(COLOR.a * 3.71)));
		float light = pane.x * pane.y * lit * 0.32;
		c = vec3(0.003, 0.004, 0.005) + vec3(1.0, 0.87, 0.72) * light;
	}
	ALBEDO = mix(vec3(0.026, 0.025, 0.024), c, w * 0.94) * (1.0 + d.r);
}
"""

# 路灯头在灯杆的局部 (2.15, 6.8, 0)。平面的前两段是灯杆和横臂，最后一段为灯头高光。
const LAMP_REFLECTION := """
shader_type spatial;
render_mode unshaded, world_vertex_coords, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
uniform sampler2D detail : filter_linear_mipmap, repeat_enable;
uniform float wet = 0.0;
varying vec2 ground;
varying flat float power;
void vertex() {
	vec3 lamp = (MODEL_MATRIX * vec4(2.15, 6.8, 0.0, 1.0)).xyz;
	vec3 eye = CAMERA_POSITION_WORLD;
	vec2 ray = lamp.xz - eye.xz;
	float dist = length(ray);
	float height = max(0.0, eye.y - 3.0);
	power = (1.0 - smoothstep(42.0, 82.0, dist)) * (1.0 - smoothstep(5.0, 11.0, height)) * smoothstep(0.1, 0.65, height);
	ground = lamp.xz;
	if (power > 0.0) {
		float t = height / (height + lamp.y - 3.0);
		vec2 axis = ray / max(dist, 0.01);
		vec2 side = vec2(-axis.y, axis.x);
		float span = UV.x * 2.0 - 1.0;
		if (UV.y < 0.6) {
			vec2 pole = UV.y < 0.4 ? MODEL_MATRIX[3].xz : lamp.xz;
			float tilt = UV.y < 0.1 ? 1.0 : t;
			ground = mix(eye.xz, pole + side * 0.12 * span, tilt);
		} else {
			ground = eye.xz + ray * t + t * (axis * (UV.y * 8.0 - 7.0) * (1.9 + dist * 0.33) + side * span * 2.0);
		}
	}
	VERTEX = vec3(ground.x, 3.022, ground.y);
}
void fragment() {
	vec3 grit = texture(detail, ground * 0.19).rgb - 0.5;
	vec2 d = vec2(UV.x * 2.0 - 1.0, UV.y * 8.0 - 7.0) + grit.gb * 0.75;
	float r = dot(d, d);
	float glint = 1.0 - smoothstep(0.001, 0.014, r);
	float blur = (1.0 - smoothstep(0.0, 0.94, r)) / (1.0 + 11.0 * r);
	float pole = step(UV.y, 0.5);
	ALBEDO = vec3(0.86, 0.92, 1.0) * (glint * 3.1 + blur * 0.66 + pole * 0.35);
	ALPHA = clamp(glint + (blur + 0.68 * pole) * (0.56 + grit.r * 2.9), 0.0, 1.0) * power * smoothstep(0.52, 0.95, wet);
}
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

const LEAF_BODY := CLOUD + """
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float wind = 1.0;
uniform float crown_y = 0.0;
uniform float frost = 0.0;    // 积雪（银岭峠，map.json frost）：朝上的叶面盖雪
void vertex() {
	vec3 tint = INSTANCE_CUSTOM.r > 0.0 ? INSTANCE_CUSTOM.rgb : vec3(1.0);
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// 叶片顶点色已烘入冠层深浅。把染色和云影并到顶点色，省掉两组插值。
	COLOR.rgb = max(vec3(0.44), COLOR.rgb * 1.43 - 0.22) * tint * cloud_mul(cloud_shade(w));
	float s = sin(TIME * 1.7 + w.x * 0.35 + w.z * 0.27) + 0.5 * sin(TIME * 3.1 + w.z * 0.8);
	VERTEX.xz += vec2(s, s * 0.6) * 0.055 * COLOR.a * wind;
	COLOR.a = 1.0;
	if (crown_y > 0.0) {
		// 四角叶卡保留自身法线。掠视时淡出，避免大块色条，再用冠层法线受光。
		vec3 dir = normalize((CAMERA_POSITION_WORLD - w) * mat3(MODEL_MATRIX));
		COLOR.a = smoothstep(0.17, 0.53, abs(dot(dir, NORMAL)));
		NORMAL = normalize(VERTEX - vec3(0.0, crown_y, 0.0));
	}
}
void fragment() {
	float quad = step(0.01, crown_y);
	vec4 t = texture(tex, UV, -0.32 * quad);
	t.a *= COLOR.a;
	ALBEDO = t.rgb * COLOR.rgb;
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ROUGHNESS = 1.0;
	BACKLIGHT = ALBEDO * 0.31;
	if (frost > 0.0) {
		float up = clamp((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y * 0.8 + 0.35, 0.0, 1.0);
		float cover = smoothstep(0.123, 0.226, t.g + 0.022 * up) * (0.47 + 0.46 * up);
		ALBEDO = mix(ALBEDO * vec3(0.58, 0.64, 0.76), vec3(0.80, 0.84, 0.90), cover * frost);
		BACKLIGHT *= 1.0 - frost * up * 0.7;
	}
"""

const LEAF := TREE_AA + LEAF_BODY + """
	vec2 coord = UV * vec2(textureSize(tex, 0)) * (1.0 - 0.70 * quad);
	ALPHA = edge_alpha(t.a, coord, 0.42);
	if (ALPHA < 0.01) discard;
}
"""

const LEAF_SCISSOR := TREE_CUT + LEAF_BODY + """
	ALPHA = mip_alpha(t.a, UV * vec2(textureSize(tex, 0)), 0.22);
	ALPHA_SCISSOR_THRESHOLD = 0.42;
}
"""

# 两级共用一个着色器。远格传入 far_r，中格传入 near_c 和 near_r。
const IMPOSTOR_BODY := CLOUD + """
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float gain = 1.18;
uniform float frost = 0.0;
uniform vec3 near_c = vec3(1e9);
uniform float near_r = 0.0;
uniform float far_r = 0.0;
uniform float mid_r = 0.0;
uniform float mid_cell = 256.0;
uniform float mid_y = 0.0;
varying vec3 cl;
void vertex() {
	vec3 eye = MAIN_CAM_INV_VIEW_MATRIX[3].xyz;
	vec3 base = MODEL_MATRIX[3].xyz;
	float width = 1.04;
	if (IN_SHADOW_PASS) {
		// 阳光越接近直射，竖直轮廓的投影越窄。按太阳仰角补偿树冠厚度。
		VERTEX.y *= 1.0 + 0.42 * INV_VIEW_MATRIX[2].y * INV_VIEW_MATRIX[2].y;
	} else if (far_r > 0.0) {
		// 中格可见时把树交给中格。远格最后 16% 逐棵缩到树根。
		vec2 cell = (floor(base.xz / mid_cell) + 0.5) * mid_cell;
		if (distance(vec3(cell.x, mid_y, cell.y), eye) <= mid_r) VERTEX = vec3(0.0);
		VERTEX *= 1.0 - smoothstep(far_r * 0.84, far_r, distance(base, eye));
		width = 1.14;
	} else if (distance(base + vec3(0.0, 0.05, 0.0), near_c) < near_r) {
		VERTEX = vec3(0.0);
	}
	// 根据相机位置展开单片。原地转动相机时，树林不跟着旋转。
	vec2 to_eye = IN_SHADOW_PASS ? INV_VIEW_MATRIX[2].xz : eye.xz - base.xz;
	vec2 side = vec2(to_eye.y, -to_eye.x);
	vec2 axis = vec2(dot(side, MODEL_MATRIX[0].xz), dot(side, MODEL_MATRIX[2].xz));
	VERTEX.xz = axis * inversesqrt(max(dot(axis, axis), 0.000001)) * VERTEX.x * width;
	vec4 r = INSTANCE_CUSTOM;
	// 沿用每棵树离线的随机朝向选择图集的左右两面。
	float view_id = step(0.0, MODEL_MATRIX[0].x);
	UV = r.xy + vec2((UV.x + view_id) * 0.5 * r.z, UV.y * r.w);
	cl = IN_SHADOW_PASS ? vec3(1.0) : cloud_mul(cloud_shade((MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz));
}
void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO = t.rgb * gain * COLOR.rgb;
	if (frost > 0.0) {
		float snow = smoothstep(0.013, 0.072, t.g);
		ALBEDO = mix(ALBEDO * vec3(0.74, 0.87, 1.2), vec3(0.78, 0.82, 0.88), snow * frost * 0.77);
	}
	ALBEDO *= cl;
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ROUGHNESS = 1.0;
"""

const IMPOSTOR := TREE_CUT + IMPOSTOR_BODY + """
	ALPHA = IN_SHADOW_PASS ? t.a : mip_alpha(t.a, UV * vec2(textureSize(tex, 0)), 0.25);
	ALPHA_SCISSOR_THRESHOLD = 0.38;
}
"""

# perf_test 的 r_imp_a2c 对照复用同一套分级和着色。
const IMPOSTOR_AA := TREE_AA + IMPOSTOR_BODY + """
	ALPHA = edge_alpha(t.a, UV * vec2(textureSize(tex, 0)), 0.38);
	if (ALPHA < 0.01) discard;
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
	COLOR.rgb = mix(base, tip, h);
}
void fragment() {
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALBEDO = COLOR.rgb * cl;
	ROUGHNESS = 1.0;
}
"""

# 银穗、叶片合并烘入同一张图，沿用不透明通道和草丛的风动、岩浆缩放。
const SUSUKI := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
""" + CLOUD + """
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
global uniform float lava;
varying vec3 light;
void vertex() {
	vec3 o = MODEL_MATRIX[3].xyz;
	light = cloud_mul(cloud_shade(o));
	float wind = 0.046 * sin(2.1 * TIME + 0.8 * o.x + 0.6 * o.z);
	VERTEX.xz += vec2(wind) * VERTEX.y;
	VERTEX *= 1.0 - clamp(lava, 0.0, 1.0);
	UV.x = (UV.x + UV2.x) * 0.5;
}
void fragment() {
	vec4 stem = texture(tex, UV);
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALBEDO = stem.rgb * light * 1.32;
	ROUGHNESS = 1.0;
	ALPHA = stem.a;
	ALPHA_SCISSOR_THRESHOLD = 0.17;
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
varying vec3 cl;
void vertex() {
	vec3 o = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float vshade = 0.72 + 0.55 * fract(sin(dot(o.xz, vec2(12.9898, 78.233))) * 43758.5453);
	cl = cloud_mul(cloud_shade(o)) * vshade;
	float k = 1.0 - smoothstep(fade_end - 8.0, fade_end, distance(o, CAMERA_POSITION_WORLD));
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float h = COLOR.r;
	VERTEX.xz += vec2(sin(TIME * 2.1 + w.x * 0.8 + w.z * 0.6)) * 0.07 * h * h;
	VERTEX *= k * (1.0 - clamp(lava, 0.0, 1.0));
	NORMAL = vec3(0.0, 1.0, 0.0);
}
void fragment() {
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALBEDO = mix(base, tip, COLOR.r) * cl;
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

# R1d 暗角、Mac 胶片颗粒和夕照逆光共用 HUD 下的一次混合。预乘色控制光晕，1 - alpha 控制画面亮度。
const VIGNETTE := """
shader_type canvas_item;
render_mode blend_premul_alpha, unshaded;
uniform float k = 0.25;
uniform float aspect = 1.7778;
uniform float grain = 0.0;
uniform vec3 sunset = vec3(0.0);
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
	float veil = 0.0;
	if (sunset.z > 0.0) {
		vec2 dx = p - sunset.xy;
		veil = sunset.z / (1.0 + 10.0 * dot(dx, dx));
		float axis = p.x - sunset.x * (0.88 - 0.56 * p.y);
		float beam = 1.20 / (1.0 + 64.0 * axis * axis + 0.60 * p.y * p.y);
		veil += beam * sunset.z * (1.0 - smoothstep(0.26, 0.88, abs(sunset.x)));
	}
	COLOR = vec4(vec3(1.0, 0.78, 0.47) * (veil * v), 1.0 - v * (1.0 - veil * 0.85));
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
	float pud = smoothstep(0.72, 0.775, m + 0.21 * wet) * min(wet * 2.0, 1.0);
	float ww = min(1.0, wet * 0.58 + pud);
	float grain = max(0.16, 1.0 + (d - 0.5) * 3.2);
	float city = min(1.0, spots * 2.0);
	ALBEDO = c * (1.0 - 0.72 * ww) * ao * grain * (1.0 - city * (0.33 + 0.15 * wet));
	ROUGHNESS = mix(rough * (1.0 - 0.56 * wet), 0.04, pud);
	SPECULAR = mix(0.3, 0.42 + 0.1 * pud, ww) * (1.0 - 0.53 * city * wet);
	NORMAL_MAP = vec3(dt.g, dt.b, 1.0);
	NORMAL_MAP_DEPTH = (0.64 - 0.26 * wet) * (1.0 - pud * 0.95) * (1.0 - 0.85 * ice);
	ALBEDO = mix(ALBEDO, vec3(0.58, 0.70, 0.82) * (0.75 + d * 0.5), ice * 0.65);
	ROUGHNESS = mix(ROUGHNESS, 0.08, ice);
	if (baked) {
		vec4 local = texture(light_map, light_uv(wp.xz));
		ALBEDO *= sky_access(local.a, length(VERTEX));
		EMISSION += street_light(wp, CAMERA_POSITION_WORLD, local.rgb, ww * (0.38 + 0.62 * pud), d) * (1.0 - city * 0.68);
	}
	if (spots > 0.0) {
		vec3 lx = texture(spot_tex, (wp.xz - spot_box.xy) * spot_box.zw).rgb;
		vec3 tone = mix(vec3(0.35, 0.62, 1.0), vec3(1.0, 0.86, 0.70), smoothstep(0.45, 0.95, spots));
		EMISSION += ALBEDO * tone * (lx * lx * 12.0 * spots);
		ALBEDO *= mix(vec3(0.70, 0.85, 1.14), vec3(1.0), smoothstep(0.45, 0.95, spots));
	}
}
"""

# 海底隧道口的壁灯。复用地面照度图，墙体上的光晕随高度衰减。
const TRENCH := """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
""" + LIGHT_MAP + """
uniform bool parapet = false;
varying float stripe;
varying vec3 wp;
void vertex() {
	wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// 两段短墙分别沿进出口方向投影，5 m 模板，墙顶高 3.85 m。
	bool exit_side = wp.z < -500.0;
	float along = exit_side ? dot(wp.xz - vec2(-218.2, -783.2), vec2(0.142, -0.990))
			: dot(wp.xz - vec2(-452.3, -292.0), vec2(-0.724, 0.690));
	UV = vec2(along, 3.85 - wp.y);
}
void fragment() {
	ALBEDO = pow(COLOR.rgb, vec3(2.2));
	if (parapet) {
		ALBEDO = COLOR.rgb * 0.41;
	} else if (baked) {
		float lamp = textureLod(light_map, light_uv(wp.xz), 0.6).r;
		float dy = wp.y + 0.22 - UV.x * 0.07;
		float wall = smoothstep(0.25, 0.29, COLOR.r);
		float w = max(fwidth(UV.x), 0.014);
		float edge = abs(fract(UV.x / 5.0 + 0.5) - 0.5) * 5.0;
		float seam = (1.0 - smoothstep(0.0, w * 1.5, edge)) * 0.014 / w;
		float streak = fract(sin(floor(UV.x * 12.0) * 9.456) * 893.17);
		float run = (1.0 - smoothstep(0.0, 0.16, w)) * (1.0 - smoothstep(0.0, 3.2 + streak, UV.y));
		float tone = (1.0 - 0.55 * seam) * (1.0 - run * streak * 0.33);
		ALBEDO = COLOR.rgb * (0.44 * tone);
		EMISSION = tone * wall * (vec3(0.024, 0.026, 0.033) + vec3(1.0, 0.84, 0.62) * 31.0 * lamp * lamp / (0.75 + dy * dy * 0.32));
	}
	float road_height = wp.y + 4.52 - UV.x * 0.06;
	stripe = parapet ? smoothstep(0.37, 0.42, COLOR.r) : 1.0 - smoothstep(0.46, 1.36, road_height);
	ROUGHNESS = 0.87;
}
// 复用本车前灯已有的距离、方向与光锥衰减。桥栏和地堑下缘的湿水泥反光较强。
void light() {
	float k = max(dot(NORMAL, LIGHT), 0.0);
	if (!LIGHT_IS_DIRECTIONAL) {
		k *= 1.0 + (parapet ? 4.5 : 12.0) * stripe;
	}
	DIFFUSE_LIGHT += LIGHT_COLOR * (k * ATTENUATION / PI);
}
"""

# 不受光的顶点色（隧道、防雪棚里面：手机的太阳阴影只到 46 m，隧道里不能被太阳照亮）
const UNLIT := """
shader_type spatial;
render_mode unshaded, shadows_disabled;
void fragment() { ALBEDO = pow(COLOR.rgb, vec3(1.45)); }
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

# 星汐湾起点门两面的灯条共用一组顶点，在横梁上画分格金属板和五盏起跑灯。
const GANTRY := """
shader_type spatial;
render_mode unshaded, shadows_disabled;
uniform vec3 center;
varying vec2 panel;
void vertex() {
	vec2 tangent = vec2(-NORMAL.z, NORMAL.x);
	panel = vec2(dot(VERTEX.xz - center.xz, tangent), (VERTEX.y - center.y) * 3.2 - 0.22);
	VERTEX.y = center.y + panel.y;
}
void fragment() {
	float x = panel.x;
	float seam = smoothstep(0.02, 0.12, abs(fract(x / 1.4) - 0.5));
	vec3 metal = vec3(0.053, 0.078, 0.11) * (0.10 + seam * 0.90);
	float led = step(abs(x), 1.68) * step(abs(fract(x / 0.76 + 0.5) - 0.5), 0.21);
	if (panel.y < -0.85) {
		if (led == 0.0) { discard; }
		metal = vec3(2.4, 0.17, 0.07);
	}
	ALBEDO = metal;
}
"""

# 星汐湾树上的灯串是 10 段细带，沿带的切向分成灯珠。远处按屏幕覆盖率收光。
const FAIRY := """
shader_type spatial;
render_mode unshaded, cull_disabled, shadows_disabled;
uniform float lights_on = 0.35;
varying float phase;
void vertex() {
	vec2 axis = NORMAL.xz * 0.81 + vec2(-NORMAL.z, NORMAL.x) * 0.59;
	phase = dot(VERTEX.xz, axis) * 3.4;
}
void fragment() {
	float px = min(0.5, fwidth(phase) * 0.5);
	float disk = 1.0 - smoothstep(0.04, 0.10 + px * 0.6, abs(fract(phase) - 0.5));
	float power = smoothstep(0.35, 2.2, lights_on);
	ALBEDO = vec3(1.0, 0.94, 0.82) * (1.65 * power);
	ALPHA = disk * (1.0 - px) * power;
	ALPHA_SCISSOR_THRESHOLD = 0.25;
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
	float shop = band(y, 0.55, 3.6, px + 0.01) * (1.0 - roof);
	float display = band(cf.x, 0.05, 0.95, aa) * shop * step(0.44, fract(h * 3.45));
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
	EMISSION = (win * lit * winE * 1.2 + display * warm * (0.18 + 0.27 * h)) * night;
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
uniform float city = 0.0;
// 原树冠图集仅用于换天时的辐射度计算，车漆和玻璃仍采同一张环境图。
uniform sampler2D trees : source_color, filter_linear_mipmap, repeat_disable;
uniform vec4 tree_rect;
uniform vec3 leaves;
uniform float grove = 0.0;
vec4 canopy(vec2 coord) {
	float tree = floor(coord.x);
	float height = 0.76 + 0.24 * cos(tree * 1.88495559);
	vec2 uv = vec2(fract(coord.x) * 0.5, 1.0 - clamp(coord.y / height, 0.0, 1.0));
	vec4 leaf = textureLod(trees, tree_rect.xy + uv * tree_rect.zw, 1.3);
	leaf.a *= smoothstep(-0.025, 0.02, coord.y) * (1.0 - smoothstep(height * 0.93, height, coord.y));
	return leaf;
}
uniform vec3 sky_tint = vec3(1.0);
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
		vec3 reflection = lo_at(vec2(fract(u + 0.25), v)) * gain * sky_tint;
		// 车漆和玻璃的环境光。仅换天空时计算一次，路面、车身均复用原来的辐射度图。
		reflection *= 0.19 + 0.81 * smoothstep(-0.24, 0.12, EYEDIR.y);
		if (grove > 0.0 && EYEDIR.y > -0.25 && EYEDIR.y < 0.90) {
			vec4 p = canopy(vec2(az * (10.0 / 6.2831853), (EYEDIR.y + 0.22) * 1.04));
			vec4 q = canopy(vec2(az * (17.0 / 6.2831853) + 0.5, (EYEDIR.y + 0.08) * 1.56));
			float weight = max(p.a, q.a);
			vec3 tint = mix(q.rgb * 0.88, p.rgb, p.a) * leaves;
			reflection = mix(reflection, tint, weight * grove);
		}
		if (city > 0.0) {
			float angle = az * (48.0 / 6.2831853);
			float height = EYEDIR.y;
			float block = 0.20 + 0.36 * fract(sin(floor(angle) * 7.73) * 190.51);
			float facade = smoothstep(-0.05, 0.02, height) * (1.0 - smoothstep(block, block + 0.02, height));
			vec2 uv = vec2(angle * 4.0, height * 27.0);
			vec2 pane = smoothstep(vec2(0.20, 0.25), vec2(0.34, 0.36), abs(fract(uv) - 0.5));
			float seed = fract(sin(dot(floor(uv), vec2(5.62, 13.51))) * 417.0);
			float windows = step(0.61, seed) * (1.0 - pane.x) * (1.0 - pane.y);
			vec3 tint = mix(vec3(0.58, 0.76, 1.0), vec3(1.0, 0.83, 0.55), seed);
			reflection += (vec3(0.055, 0.068, 0.090) + tint * windows * 0.63) * facade * city;
			float lamp = smoothstep(0.86, 0.96, cos(az * 12.0)) * (1.0 - smoothstep(0.012, 0.036, abs(height - 0.58)));
			reflection += lamp * vec3(1.6, 1.9, 2.3) * city;
			reflection += vec3(0.205, 0.23, 0.29) * sqrt(city) * smoothstep(-0.78, 0.36, height);
			reflection += vec3(0.020, 0.021, 0.026) * (1.0 - smoothstep(-0.42, 0.16, height));
		}
		// 让漆面与水面反射的地平线也带有天空里的雾色和夕照。
		float belt = 1.0 - smoothstep(0.0, 0.19, abs(EYEDIR.y));
		float sunset = warm * pow(max(0.0, cos(az - sun_az)), 4.0);
		COLOR = mix(reflection, horizon, belt * haze_k * 0.17) + vec3(0.45, 0.20, 0.06) * belt * sunset;
	} else {
		vec3 c = textureLod(hi, vec2(u, min(v / 0.56, 0.995)), 0.0).rgb;
		c = pow(c, vec3(2.2)) * k * gain * sky_tint * (1.0 - 0.38 * smoothstep(0.5, 1.0, city));
		float g = 0.5 + 0.5 * cos(az - sun_az);
		g = g * g * (1.0 - smoothstep(0.0, 0.62, EYEDIR.y));
		float l = max(dot(c, vec3(0.3, 0.6, 0.1)), 0.30);
		c = mix(c, vec3(1.55, 0.86, 0.44) * l, g * warm * 0.48);
		float h = 1.0 - smoothstep(-0.02, haze, EYEDIR.y);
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

static func tail_energy(braking: bool, lit: bool) -> float:
	return 4.0 if braking else (2.05 if lit else 1.28)

static func car_mats(paint: int, car_id: String) -> Dictionary:
	var pt: Array = GameData.PAINTS[paint]
	var d := {}
	d["Paint"] = std(pt[1], pt[2], pt[3], 0.6)
	if Gfx.on:
		coat(d["Paint"], pt[3])
	d["Accent"] = std(Color(0.018, 0.018, 0.020), 0.1, 0.3, 0.5)
	d["Dark"] = std(Color(0.016, 0.016, 0.017), 0.0, 0.65, 0.3)
	d["Carbon"] = std(Color(0.010, 0.010, 0.011), 0.1, 0.36, 0.36)
	d["Metal"] = std(Color(0.32, 0.33, 0.35), 0.94, 0.36, 0.48)
	if car_id == "Goblin":
		d["Rim"] = std(Color(0.040, 0.040, 0.045), 0.90, 0.28, 0.5)
	else:
		d["Rim"] = std(Color(0.20, 0.205, 0.215), 0.95, 0.27, 0.5)
	d.Rim.set_meta(&"stock_color", d.Rim.albedo_color)
	d["Glass"] = car_window(car_id, false)
	d["Tire"] = std(Color(0.016, 0.016, 0.0165), 0.0, 0.81, 0.27)
	if car_id == "HeroCar":
		d["Caliper"] = std(Color(0.62, 0.32, 0.015), 0.0, 0.28, 0.8)
	elif car_id == "Goblin":
		d["Caliper"] = std(Color(0.60, 0.42, 0.04), 0.1, 0.25, 0.5)
	else:
		d["Caliper"] = std(Color(0.55, 0.03, 0.02), 0.2, 0.4, 0.5)
	d["Plate"] = std(Color(0.72, 0.72, 0.70), 0.0, 0.5, 0.4)
	var h := std(Color(0.85, 0.88, 0.92), 0.0, 0.2, 0.5)
	h.emission_enabled = true
	h.emission = Color(1.0, 0.97, 0.9)
	h.emission_energy_multiplier = 0.8
	d["Head"] = h
	var t := std(Color(0.35, 0.01, 0.01), 0.0, 0.25, 0.5)
	t.emission_enabled = true
	t.emission = Color(1.0, 0.19, 0.13)
	t.emission_energy_multiplier = tail_energy(false, false)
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

# 只有确实装上了座舱的车才启用透光车窗。M4 的玻璃和灯罩由整车材质单独定义。
static func car_window(car_id: String, cabin: bool) -> StandardMaterial3D:
	if cabin:
		return car_glass(Color(0.017, 0.023, 0.027), 0.33 if car_id == "HeroCar" else 0.72)
	return std(Color(0.006, 0.008, 0.010), 0.0, 0.05, 0.70)

static func car_glass(tint: Color, opacity: float) -> StandardMaterial3D:
	var glass := std(tint, 0.0, 0.025, 0.65)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.albedo_color.a = opacity
	glass.set_meta(&"base_opacity", opacity)
	return glass

# 清漆反射天空、树冠和城市灯窗，掠射角补一层轮廓光。
static func coat(m: StandardMaterial3D, rough: float) -> void:
	m.clearcoat_enabled = true
	m.clearcoat = 1.0
	m.clearcoat_roughness = 0.16
	m.roughness = clampf(rough + 0.06, 0.26, 0.42)
	m.rim_enabled = true
	m.rim = 0.08
	m.rim_tint = 0.55

static func std(c: Color, metal: float, rough: float, spec: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c.linear_to_srgb()
	m.metallic = metal
	m.roughness = rough
	m.metallic_specular = spec
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = false
	return m
