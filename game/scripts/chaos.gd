class_name Chaos
extends Node
# 联机“随机效果模式”的 100 个效果本身（规则、数值见 tools/net/CHAOS_EFFECTS.md、tools/SPEC_v2.13.md §2、SPEC_v2.14.md §8 和 ChaosTable，表是唯一来源）。
# v2.14 的 81–100 和内部效果 box_tag 在子节点 Chaos214（chaos214.gd）。
# v2.13 的 51–80：摆在世界里的东西、它们的判定、画在别人车上的部分在子节点 ChaosWorld（chaos_world.gd）；镜头 / 画面类
# （横版过关、倒视镜头、望远镜、晕船、墨汁、信号干扰、暴风雪）和外观类（悬浮、大脚怪、纸片车、分身的名牌）在这里。
# 内部效果 bomb_pass / bomb_boom（房主发的烫手山芋后续）不走轮盘、不改当前效果的倒计时和横幅，直接交给 ChaosWorld.internal。
# 什么时候、哪个效果、作用到谁都由房主定：net 收到 EFFECT 包（房主本机也一样）调 announce。这里只负责把效果加上去：
#   作用到自己的 → 自己的车（car.gd 的 cx_* 倍率 / 开关和排队的速度变化）、镜头、画面（world.gd 的环境叠加、两个全屏 ColorRect）；
#   外观类 → 作用到的那些车（自己的车、别人的傀儡 puppet.gd 的 vis）。
# - 同一时间只有一个效果：新效果生效前，上一个效果全部结束；clear_all 把倍率、开关、镜头、画面、傀儡外观全部还原。
# - 时长、轮盘按真实时间（毫秒时钟）算（v2.12 §4：切后台 / 卡顿时物理时间变慢，按物理步算会比房主预期的久）；周期效果按物理步。
# - 每帧不分配：画面效果只改环境参数、镜头参数和着色器参数；冰块、火焰、圆环、全屏着色器在 setup 时建好，
#   有地图和镜头以后各画几帧预热（第一次出效果时不编译着色器）。
# - 反作弊：不改 GameData.cars / car.info（内存影子校验）、Engine.time_scale、ProjectSettings 的重力。
# 接口（main / net / ui 用）：setup(main)、announce(e)、apply_now(e)、clear_all()、tick(dt)、hud_state()、jump_key()；
# 测试：static run_test(main)（--chaostest，见文件末尾）。

const RAMP := 0.4                 # 画面效果开 / 关的过渡（秒）
const BANNER_MS := 2500           # 生效后横幅“效果名 → 作用对象”显示多久
const NOTE_MS := 2500
const NONE := -99
const WARM_FRAMES := 4
const SWAP_LINE_M := 40.0         # 乾坤大挪移：任何一方离起终点线不到这么远就取消（两边各自判，线附近靠这段缓冲判得一致）
# 加速类：结束时比极速快就收回来（房主的反作弊在效果结束后只再放宽 3 秒）。v2.13：表里放宽“速度×k”的新效果都算
const SPEEDY := ["rocket", "turbo_all", "last_boost", "random_speed", "drift_king", "magnet",
	"boost_pads", "tornado", "black_hole", "tether", "monster", "sideways", "hover", "inferno",
	"tsunami", "bumper_cars", "car_swap", "slipstream", "leader_ghost", "overtake"]       # v2.14（规格14 §8.6）
# v2.13 新加的 30 个（51–80）
const NEW_IDS := ["boost_pads", "jump_pads", "oil_field", "traffic", "narrow", "pinball", "tornado", "black_hole", "meteor", "light_trails",
	"police", "ufo", "bomb", "tether", "monster", "item_rain", "cannon", "parachute", "sideways", "hover", "decoys", "inferno",
	"sidecam", "rearview", "telephoto", "seasick", "ink", "glitch", "blizzard", "paper"]

# 信号干扰：读屏幕，横条错位、RGB 分离、雪花噪点（amt = 干扰那一下），平时轻微扫描线和色差（base）。只在“信号干扰”开着时画
const GLITCH_SHADER := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D scr : hint_screen_texture, filter_linear, repeat_disable;
uniform float base = 0.0;
uniform float amt = 0.0;
uniform float seed = 0.0;
float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
void fragment() {
	vec2 uv = SCREEN_UV;
	float t = floor(TIME * 30.0);
	float band = floor(uv.y * 24.0);
	float hb = hash(vec2(band, t + seed));
	float shift = (hb - 0.5) * 0.14 * amt * step(0.5, hash(vec2(band * 1.3, t * 0.7 + seed)));
	uv.x = fract(uv.x + shift);
	float ca = 0.0025 * base + 0.014 * amt;
	vec3 c;
	c.r = textureLod(scr, uv + vec2(ca, 0.0), 0.0).r;
	c.g = textureLod(scr, uv, 0.0).g;
	c.b = textureLod(scr, uv - vec2(ca, 0.0), 0.0).b;
	float scan = 1.0 - (0.07 * base + 0.12 * amt) * (0.5 + 0.5 * sin(SCREEN_UV.y / SCREEN_PIXEL_SIZE.y * 1.6));
	c *= scan;
	float sn = hash(floor(SCREEN_UV / SCREEN_PIXEL_SIZE * 0.5) + vec2(t * 13.0, t * 7.0));
	c = mix(c, vec3(sn), 0.4 * amt * step(0.55, hash(vec2(band, t * 1.7))));
	COLOR = vec4(c, 1.0);
}
"""

# 左右镜像：读屏幕（只在“镜像世界”开着时画，HUD 在上面一层不受影响）
const MIRROR_SHADER := """
shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform sampler2D scr : hint_screen_texture, filter_linear, repeat_disable;
uniform float flip_x = 0.0;
void fragment() {
	vec2 uv = SCREEN_UV;
	uv.x = mix(uv.x, 1.0 - uv.x, flip_x);
	COLOR = vec4(textureLod(scr, uv, 0.0).rgb, 1.0);
}
"""

# 盖在画面上（不读屏幕）：管中窥豹的圆、黑白电影的颗粒 + 暗角、雷击白闪；
# v2.13：望远镜的重暗角（vig）、晕船的绿色（tint）、暴风雪的屏幕四周结霜（frost）
const OVERLAY_SHADER := """
shader_type canvas_item;
render_mode unshaded;
uniform float tunnel = 0.0;
uniform float grain = 0.0;
uniform float flash = 0.0;
uniform float vig = 0.0;
uniform vec4 tint = vec4(0.0);
uniform float frost = 0.0;
float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
void fragment() {
	vec2 res = 1.0 / SCREEN_PIXEL_SIZE;
	vec2 px = SCREEN_UV * res;
	vec2 q = (SCREEN_UV - 0.5) * vec2(res.x / res.y, 1.0);
	vec4 o = vec4(0.0);
	if (tunnel > 0.0) {
		float d = length(px - res * 0.5);
		float r = tunnel * res.y;
		o = vec4(0.0, 0.0, 0.0, smoothstep(r - 4.0, r + 4.0, d));
	}
	if (grain > 0.0) {
		float f = floor(TIME * 24.0);
		float n = hash(floor(px * 0.5) + vec2(f * 7.0, f * 3.0));
		float vg = smoothstep(0.45, 1.05, length(q) * 1.25);
		o = vec4(vec3(n) * (1.0 - vg), clamp(grain * (0.6 + n) + vg * 0.55, 0.0, 1.0));
	}
	if (vig > 0.0) {
		float va = clamp(smoothstep(0.25, 0.95, length(q)) * vig, 0.0, 1.0);
		o = vec4(o.rgb * o.a / max(o.a + va - o.a * va, 0.001), o.a + va - o.a * va);
	}
	if (tint.a > 0.0) {
		float ta = tint.a * (0.8 + 0.2 * sin(TIME * 1.7));
		o = vec4(mix(o.rgb, tint.rgb, ta / max(o.a + ta - o.a * ta, 0.001)), o.a + ta - o.a * ta);
	}
	if (frost > 0.0) {
		float e = smoothstep(0.32, 0.9, length(q) + 0.08 * hash(floor(px * 0.25)));
		float n2 = hash(floor(px / 3.0));
		float fa = clamp(e * frost * (0.55 + 0.45 * n2), 0.0, 0.92);
		o = vec4(mix(o.rgb, vec3(0.86, 0.93, 1.0), fa / max(o.a + fa - o.a * fa, 0.001)), o.a + fa - o.a * fa);
	}
	if (flash > 0.0) {
		o = vec4(vec3(1.0), max(o.a, flash));
	}
	COLOR = o;
}
"""

# 冰冻：车外一层半透明冰块（单位立方体，按车的长宽高缩放）
const ICE_SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, diffuse_lambert, specular_schlick_ggx;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float f = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.0);
	vec3 a = abs(lp) * 2.0;
	float edge = smoothstep(0.86, 0.98, max(max(min(a.x, a.y), min(a.y, a.z)), min(a.x, a.z)));
	float crack = smoothstep(0.035, 0.0, abs(fract(lp.x * 3.1 + lp.z * 2.3 + sin(lp.y * 9.0) * 0.15) - 0.5));
	ALBEDO = vec3(0.62, 0.85, 1.0);
	ROUGHNESS = 0.06;
	SPECULAR = 0.9;
	EMISSION = vec3(0.12, 0.26, 0.38) * (0.35 + f + edge * 0.8 + crack * 0.4);
	ALPHA = clamp(0.28 + 0.45 * f + 0.35 * edge + 0.2 * crack, 0.0, 0.92);
}
"""

var main: Node
var car: Car
var cam: Camera3D
var auto_tick := false            # 测试：没人每个物理帧调 tick 时自己调
var ticks := 0                    # tick 被调过几次（测试看 main 有没有接好）

# ---- 当前效果
var cur_id := ""                  # 正在生效的效果 id（"" = 没有）
var cur_name := ""
var cur_p: Dictionary = {}        # 表里的数值 p
var cur_e: Dictionary = {}        # EFFECT 包
var cur_tgt := ""                 # 表里的目标类型：one / all / leader / last / two / center
var cur_dur := 0.0
var cur_end := 0                  # 到时的时刻（Time.get_ticks_msec）；瞬间效果 = 生效后 1 毫秒
var to: Array[int] = []           # 作用到的槽号
var mine := false                 # 作用到自己
var last_n := -1
var last_race := -999999
# ---- 轮盘
var pend: Dictionary = {}
var pend_start := 0
var pend_end := 0                 # 轮盘停、效果生效的时刻（毫秒时钟）；0 = 没有
var pend_idx := 0
# ---- 横幅 / 短提示
var banner := ""
var banner_end := 0
var note := ""
var note_end := 0
var _line_who := ""
# ---- 周期效果（物理时间）
var _rng := RandomNumberGenerator.new()
var _per_t := 0.0
var _jump_cd := 0.0
var stat := {"nitro": 0, "kick": 0, "bounce": 0, "quake": 0, "jump": 0, "swap_cancel": 0}   # 测试看
# ---- 镜头 / 画面
var _view_id := ""
var _view_on := false
var _vk := 0.0                    # 过渡 0..1
var _vk_set := -1.0               # 上次套到环境 / 着色器上的过渡值
var _vt := 0.0
var _vf1 := 0.0
var _vf2 := 0.0
var _vf3 := 0.0
var _fov_in := 0.0                # 鱼眼 / 俯视改 fov 之前、Cam 这一帧自己算的 fov（下一帧 Cam 算之前还原，见 _pre_cam）
var _fov_mod := false
var _td_yaw := 0.0
var _o_tunnel := 0.0
var _o_grain := 0.0
var _flash := 0.0
# ---- 外观
var _look_id := ""
var _look_gen := 0
var _self_alpha := 0.0
var _fx_slot := NONE              # 冰块 / 火焰跟着谁（自己的槽号 = 自己的车）
var _fx_rear := 2.25
var _ice_size := Vector3(5.0, 1.7, 2.5)
var _fl_t := 0.0
var _rain_t := 0.0
var _rain_h := 0.0
var _ring_t := 0.0
var _ring_r := 25.0
var _warm := 0
# ---- 节点（setup 时建好）
var _layer: CanvasLayer
var _mirror: ColorRect
var _mmat: ShaderMaterial
var _over: ColorRect
var _omat: ShaderMaterial
var _ice: MeshInstance3D
var _flames: Node3D
var _flame_nodes: Array[Node3D] = []
var _ring: MeshInstance3D
var _rmat: ShaderMaterial
# ---- v2.13（51–80）
var _cw: ChaosWorld                # 摆在世界里的东西和它们的判定（chaos_world.gd）
var _c2: Chaos214                  # v2.14 的 81–100（chaos214.gd，规格14 §8.6–§8.8）
var _glitch: ColorRect
var _gmat: ShaderMaterial
var _g_next := 0.0                 # 信号干扰：下一次干扰的时刻 / 这一次干扰到什么时候（Net.now()）
var _g_until := 0.0
var _o_vig := 0.0
var _o_tint := 0.0
var _o_frost := 0.0
var _side_r := Vector3.ZERO        # 横版过关：镜头在车的哪一边（按赛道切线算、平滑）
var _flame_until := 0              # 车尾喷火到这个时刻（加速带 0.6 秒、人间大炮的飞行；毫秒时钟）
var _flame_slot := NONE
var _fovk := 0.0                   # 视野猛推一下（加速带、黑洞附近；水平度数，自己衰减）
var _fovk_want := 0.0
static var _names: Array = []      # 轮盘里滚动的名字（不含内部效果）
static var _name_ids: Array = []
# ---- 测试
var test_pups := {}               # 槽 -> Puppet：非空时代替 main.puppets
var test_recs := {}               # 槽 -> {pos, vel, fwd, dist}：代替 net 里别人最近一条车辆记录
var _hud := {"rolling": false, "roll_name": "", "roll_left": 0.0, "roll_stop": false, "pick": "",
	"banner": "", "banner_left": 0.0, "id": "", "name": "", "left": 0.0, "dur": 0.0, "mine": false, "all": false,
	"line": "", "self": false, "jump": false, "jump_ready": false, "mirror": false, "note": "", "note_left": 0.0,
	"hint": "", "label": "", "label_pos": Vector3.ZERO}
var _hud_sec := -1
var _hud_id := "~"

# ------------------------------------------------------------------ 接口
func _ready() -> void:
	# 每帧所有节点的 _process 之前（Cam 算镜头之前）先把上一帧改过的 fov 还回去，见 _pre_cam
	get_tree().process_frame.connect(_pre_cam)

# main 建好 car / cam / net 之后调一次
func setup(m: Node) -> void:
	main = m
	car = m.get("car")
	cam = m.get("cam")
	process_priority = 100          # _process 排在 Cam（0）之后：镜头先算好，这里再改
	_rng.randomize()
	_build()
	_warm = WARM_FRAMES

# 收到 EFFECT 包（e：n race id to dur delay seed，中心类带 c，乾坤大挪移带 a b；net 另加的 at = 本地生效时刻，Net.now() 时钟）：
# 先转轮盘（到 at；没有 at 就按 delay 毫秒）再生效。同一局同一个 n 只认一次
func announce(e: Dictionary) -> void:
	var id := String(e.get("id", ""))
	var d := ChaosTable.find(id)
	if d.is_empty():
		return
	# 内部效果（bomb_pass / bomb_boom / v2.14 box_tag）：房主发的 delay 0，收到马上处理；不改当前效果的倒计时、横幅，不算“最近一个 n”
	if bool(d.get("internal", false)):
		_internal(id, e)
		return
	var n := int(e.get("n", -1))
	var race := int(e.get("race", 0))
	if n >= 0 and n == last_n and race == last_race:
		return
	last_n = n
	last_race = race
	var delay := maxi(0, int(e.get("delay", 0)))
	if e.has("at"):
		delay = clampi(roundi((float(e["at"]) - Net.now()) * 1000.0), 0, 10000)
	if delay <= 0:
		pend = {}
		pend_end = 0
		_activate(e)
		return
	pend = e.duplicate()
	pend_start = Time.get_ticks_msec()
	pend_end = pend_start + delay
	pend_idx = _index_of(id)

# 跳过轮盘直接生效（测试）；缺的字段：to = [自己]、dur = 表里的、seed = 1。内部效果直接交给 ChaosWorld
func apply_now(e: Dictionary) -> void:
	var d := ChaosTable.find(String(e.get("id", "")))
	if d.is_empty():
		return
	if bool(d.get("internal", false)):
		_internal(String(e.get("id", "")), e)
		return
	var x := e.duplicate()
	if not x.has("to"):
		x["to"] = [_slot()]
	if not x.has("dur"):
		x["dur"] = d["dur"]
	if not x.has("seed"):
		x["seed"] = 1
	pend = {}
	pend_end = 0
	_activate(x)

# 内部效果交给谁：box_tag（活体道具箱，v2.14）→ Chaos214，bomb_pass / bomb_boom → ChaosWorld
func _internal(id: String, e: Dictionary) -> void:
	if id == "box_tag":
		if _c2 != null:
			_c2.internal(e)
	elif _cw != null:
		_cw.internal(e)

# 所有效果立刻结束：倍率回 1、开关全关，镜头 / 画面 / 傀儡外观全部复原（结算、回大厅、离开房间、换局时调）
func clear_all() -> void:
	pend = {}
	pend_end = 0
	banner = ""
	banner_end = 0
	note = ""
	note_end = 0
	last_n = -1
	last_race = -999999
	_end_effect(true)
	if _view_id != "":
		_view_reset()
	_look_end()
	_flash = 0.0
	_ring_t = 0.0
	if _ring != null:
		_ring.visible = false
	if _cw != null:
		_cw.clear()
	if _c2 != null:
		_c2.clear()
	_flame_until = 0
	_flame_slot = NONE
	_fovk = 0.0
	_fovk_want = 0.0
	if car != null:
		car.chaos_clear(true)
	_over_apply()

# 每个物理帧调一次（不管什么状态）：轮盘到点生效、到时结束、周期效果
func tick(dt: float) -> void:
	ticks += 1
	if car == null:
		if main == null:
			return
		car = main.get("car")
		if car == null:
			return
	var now := Time.get_ticks_msec()
	if pend_end > 0 and now >= pend_end:
		var e := pend
		pend = {}
		pend_end = 0
		_activate(e)
	if _cw != null:
		_cw.tick(dt)
	if _c2 != null:
		_c2.tick(dt)
	if cur_id == "":
		return
	if now >= cur_end:
		_end_effect(false)
		return
	_jump_cd = maxf(0.0, _jump_cd - dt)
	if mine:
		_periodic(dt)

# 道具键（E / 手柄 LB 或 B / 触屏道具键）：跳跳车期间变成跳跃（向上 7 m/s，冷却 1.5 秒，着地才跳）。
# 返回 true = 这次按键归跳跃，调用方不要再用道具
func jump_key() -> bool:
	if cur_id != "jump" or not mine or car == null:
		return false
	if _jump_cd <= 0.0 and car.grounded >= 2 and not car.locked and not car.cx_frozen:
		_jump_cd = float(cur_p.get("cooldown", 1.5))
		car.chaos_kick(Vector3.UP * float(cur_p.get("jump_vy", 7.0)))
		stat["jump"] = int(stat["jump"]) + 1
	return true

# 给 HUD：每次返回同一个字典（不分配，HUD 别改它）。
# rolling 轮盘在转 / roll_name 滚动中显示的效果名 / roll_left 离生效几秒 / roll_stop 已停在选中的效果上 / pick 选中的效果名；
# banner 生效后 2.5 秒的横幅“火箭引擎 → 小明”（否则 ""）/ banner_left；
# id / name / left（剩余秒，瞬间效果 0）/ dur / mine 作用到自己 / all 全体效果；
# line 屏幕上方那行（自己身上或全体：“火箭引擎 18s”，作用到别人：“巨无霸 → 小明 18s”，没有：""）/ self line 是不是自己身上的；
# jump 跳跳车期间道具键 = 跳 / jump_ready 现在能跳；mirror 镜像世界开着（名牌的 x 要跟着镜像）；note 短提示 / note_left
func hud_state() -> Dictionary:
	var now := Time.get_ticks_msec()
	var rolling := pend_end > 0 and now < pend_end
	_hud["rolling"] = rolling
	if rolling:
		var tot := float(maxi(1, pend_end - pend_start))
		var u := clampf(float(now - pend_start) / (tot * 0.85), 0.0, 1.0)
		var steps := 26
		var k := int((1.0 - pow(1.0 - u, 3.0)) * float(steps))
		_names_build()
		var i := posmod(pend_idx + (k - steps) * 7, _names.size())
		_hud["roll_name"] = _names[i]
		_hud["roll_left"] = float(pend_end - now) * 0.001
		_hud["roll_stop"] = u >= 1.0
		_hud["pick"] = _names[clampi(pend_idx, 0, _names.size() - 1)]
	else:
		_hud["roll_left"] = 0.0
		_hud["roll_stop"] = false
	var bl := banner_end - now
	_hud["banner"] = banner if bl > 0 else ""
	_hud["banner_left"] = maxf(0.0, float(bl) * 0.001)
	var nl := note_end - now
	_hud["note"] = note if nl > 0 else ""
	_hud["note_left"] = maxf(0.0, float(nl) * 0.001)
	var timed := cur_id != "" and cur_dur > 0.0
	var left := maxf(0.0, float(cur_end - now) * 0.001) if timed else 0.0
	_hud["id"] = cur_id
	_hud["name"] = cur_name
	_hud["left"] = left
	_hud["dur"] = cur_dur
	_hud["mine"] = mine
	_hud["all"] = cur_tgt == "all"
	_hud["self"] = timed and mine
	var sec := int(ceil(left))
	if sec != _hud_sec or cur_id != _hud_id:
		_hud_sec = sec
		_hud_id = cur_id
		if not timed:
			_hud["line"] = ""
		elif mine:
			_hud["line"] = "%s %ds" % [cur_name, sec]
		else:
			_hud["line"] = "%s → %s %ds" % [cur_name, _line_who, sec]
	var jp := cur_id == "jump" and mine
	_hud["jump"] = jp
	_hud["jump_ready"] = jp and _jump_cd <= 0.0 and car != null and car.grounded >= 2
	_hud["mirror"] = _view_id == "mirror"
	# v2.13：炸弹在自己车上的提示、持有者头上的倒计时数字（HUD 按世界坐标投到屏幕上，所有人都看得到）
	var hint := ""
	var label := ""
	if _cw != null:
		if _cw.bomb_holder() >= 0 and _cw.bomb_holder() == _slot():
			hint = "炸弹在你车上！碰到别人就传出去"
		var lb: Array = _cw.bomb_label()
		if lb.size() == 2:
			label = String(lb[1])
			_hud["label_pos"] = lb[0]
		if cur_id == "police" and mine:
			hint = "警车在追你！"
	if hint == "" and _c2 != null:
		hint = _c2.hint_text()                  # v2.14：红灯、自己是活体道具箱
	_hud["hint"] = hint
	_hud["label"] = label
	return _hud

# ------------------------------------------------------------------ 生效 / 结束
func _activate(e: Dictionary) -> void:
	_end_effect(true)
	# 上一个画面效果自然到期后还在 0.4 秒淡出（cur_id 已经空了，_end_effect 不管它）：先全部复位，免得环境参数留下来
	if _view_id != "":
		_view_reset()
	if _c2 != null:
		_c2.view_reset()                       # v2.14 的镜头 / 画面效果同样马上复位
	var id := String(e.get("id", ""))
	var d := ChaosTable.find(id)
	if d.is_empty() or car == null:
		return
	if _warm > 0:
		_warm_on(false)
		_warm = 0
	var now := Time.get_ticks_msec()
	cur_e = e
	cur_id = id
	cur_name = String(d["name"])
	cur_p = d["p"]
	cur_tgt = String(d["target"])
	cur_dur = maxf(0.0, minf(float(e.get("dur", d["dur"])), float(d["dur"])))     # 包里的时长不能超过表里的
	cur_end = now + (int(cur_dur * 1000.0) if cur_dur > 0.0 else 1)
	to.clear()
	for x in e.get("to", []):
		to.append(int(x))
	var me := _slot()
	mine = to.has(me)
	_rng.seed = int(e.get("seed", 1)) + me
	_per_t = 0.0
	_jump_cd = 0.0
	_line_who = _target_text(e)
	banner = "%s → %s" % [cur_name, _line_who]
	banner_end = now + BANNER_MS
	_hud_id = "~"
	_start(id, e)

# 结束当前效果。immediate：画面马上复原（新效果要生效 / clear_all）；否则画面效果按 0.4 秒过渡关掉
func _end_effect(immediate: bool) -> void:
	if cur_id == "":
		return
	var id := cur_id
	var was_mine := mine
	cur_id = ""
	cur_name = ""
	cur_dur = 0.0
	cur_end = 0
	mine = false
	if car != null:
		car.chaos_clear(false)
		if was_mine and SPEEDY.has(id):
			car.cx_bleed = true
	if _cw != null:
		_cw.end()
	if _c2 != null:
		_c2.end(immediate)
	if _view_id != "":
		if immediate:
			_view_reset()
		else:
			_view_on = false
	_look_end()

# 各效果开始（数值全从表里读）
func _start(id: String, e: Dictionary) -> void:
	var p := cur_p
	var m := mine
	match id:
		"slow50", "turbo_all", "leader_slow", "last_boost":
			if m:
				car.cx_top = float(p.get("top", 1.0))
				car.cx_acc = float(p.get("acc", 1.0))
		"rocket":
			if m:
				car.cx_top = float(p["top"])
				car.cx_acc = float(p["acc"])
				car.continuous_cd = true          # 本来就开着；火箭 ×6 极速必须连续碰撞检测
			_fx_target(to[0] if not to.is_empty() else NONE)
			_look_begin(id)
		"shield_all":
			if m:
				car.use_shield()
		"random_speed", "nitro_rain":
			_per_t = 0.0
		"wobble":
			_per_t = float(p["every"])
		"pogo":
			_per_t = 0.0
		"stall":
			if m:
				car.cx_no_thr = true
		"stuck_throttle":
			if m:
				car.cx_full_thr = true
		"no_brake":
			if m:
				car.cx_no_brake = true
		"pedal_swap":
			if m:
				car.cx_swap = true
		"reverse_steer":
			if m:
				car.cx_invert = true
		"heavy_steer", "twitchy":
			if m:
				car.cx_steer = float(p["steer"])
		"ice":
			if m:
				car.cx_grip_lat = float(p["grip_lat"])
				car.cx_grip_long = float(p["grip_long"])
				_view_start("ice")
		"glue":
			if m:
				car.cx_grip_lat = float(p["grip_lat"])
				car.cx_no_drift = true
				car.drift_on = false
				car.sim_free = false
		"drift_king":
			if m:
				car.cx_dcharge = float(p["drift_charge"])
				car.cx_dpush = float(p["drift_push"])
		"drunk":
			if m:
				car.cx_wave = float(p["steer_wave"])
				car.cx_wave_per = float(p["period"])
				car.cx_wave_t = _rng.randf() * car.cx_wave_per
				_view_start("drunk")
		"spin":
			if m:
				var sd := 1.0 if _rng.randf() < 0.5 else -1.0
				car.chaos_spin(float(p["spin_deg"]) * sd, cur_dur)
				car.chaos_hmul(float(p["speed"]))
		"lightning":
			if m:
				_flash = 0.9
				_over_apply()
				if car.item_hit(String(p.get("item_hit", "pulse")), 1.0):
					_note("被雷劈中！")
				else:
					_note("护盾挡下了雷击" if car.last_guard == Car.GUARD_SHIELD else "无敌：雷击无效")
		"launch":
			if m and not car.locked:
				car.chaos_kick(Vector3.UP * float(p["vy"]))
				car.chaos_roll(float(p["roll"]) * (1.0 if _rng.randf() < 0.5 else -1.0))
		"launch_all":
			if m and not car.locked:
				car.chaos_kick(Vector3.UP * float(p["vy"]))
		"freeze":
			if m:
				car.chaos_freeze(true)
			_fx_target(to[0] if not to.is_empty() else NONE)
			_look_begin(id)
		"ghost_all", "invisible", "giant", "tiny", "rainbow":
			_look_begin(id)
		"moon", "heavy":
			if m:
				car.gravity_scale = car.room_gravity * float(p["gravity"])   # 只改这辆车自己的重力倍率，不动全局重力
		"jump":
			_jump_cd = 0.0
		"stop":
			if m:
				car.chaos_hmul(float(p["speed"]))
				car.drift_on = false
				car.sim_free = false
		"kick":
			if m:
				car.chaos_forward(float(p["add_speed"]), float(car.info.get("top", 360.0)) / 3.6 * float(p["cap_top"]))
				car.cx_bleed = true
				car.cx_bleed_wait = 2.0           # 弹射：2 秒后还比极速快就收回来（房主对弹射放宽 5 秒）
		"shockwave":
			var cp := _center_pos(e)
			if cp.is_finite():
				_ring_at(cp, float(p["radius"]))
				if m:
					var dv := car.global_position - cp
					dv.y = 0.0
					var l := dv.length()
					if l < float(p["radius"]):
						var dir := dv / l if l > 0.1 else car.global_transform.basis.z
						car.chaos_kick(dir * float(p["push"]) + Vector3.UP * float(p["vy"]))
		"magnet":
			pass                                  # 每个物理帧在 _periodic 里按中心那辆车的位置算
		"tp_back", "tp_fwd":
			if m:
				_tp(float(p["dist"]), float(p["keep_speed"]), float(p.get("finish_margin", 0.0)))
		"swap":
			if m:
				_swap(e)
		"flip", "mirror", "fog", "tunnel", "fisheye", "topdown", "gray":
			if m:
				_view_start(id)
		"night":
			if m:
				_view_start(id)
			_look_begin(id)
		"quake":
			_per_t = float(p["every"])
			if m:
				_view_start(id)
		# ---- v2.13（51–80）：摆在世界里的、判定都在 ChaosWorld（match 的模式不能换行写，分两条）
		"boost_pads", "jump_pads", "oil_field", "traffic", "narrow", "pinball", "tornado", "black_hole", "meteor", "light_trails":
			_cw.begin(id, e)
		"ufo", "bomb", "tether", "item_rain", "cannon", "parachute", "sideways", "inferno":
			_cw.begin(id, e)
		"loose_wheels":
			_look_begin(id)
		"police", "hover", "monster", "paper", "decoys":
			_cw.begin(id, e)
			_look_begin(id)
		"sidecam", "rearview", "telephoto", "seasick", "ink", "glitch":
			if m:
				_view_start(id)
		"blizzard":
			_cw.begin(id, e)
			if m:
				_view_start(id)
		# ---- v2.14（81–100，规格14 §8.7）：全在 Chaos214（match 的模式不能换行写，分两条）
		"tilt", "lava_floor", "underwater", "tsunami", "sweepers", "red_light", "ducks", "copter", "backwards", "bumper_cars":
			_c2.begin(id, e)
		"car_swap", "tv_cam", "orbit_cam", "pixel", "dolly_zoom", "slipstream", "static_shock", "box_leader", "leader_ghost", "overtake":
			_c2.begin(id, e)

# ------------------------------------------------------------------ v2.13 给 ChaosWorld 用的
# 车尾喷火 sec 秒（加速带 0.6 秒、人间大炮的飞行）：和火箭引擎同一套尾焰，跟着那个槽的车
func flame_burst(slot: int, sec: float) -> void:
	if slot < 0 or _flames == null:
		return
	_fx_target(slot)
	_flame_slot = slot
	_flame_until = Time.get_ticks_msec() + int(sec * 1000.0)

# 视野猛推一下（水平度数，自己衰减）
func fov_kick(deg: float) -> void:
	_fovk = maxf(_fovk, deg)

# 全屏白闪（黑洞吞噬）
func flash(a: float) -> void:
	_flash = maxf(_flash, a)
	_over_apply()

# 换一条横幅（被警车逮住、道具雨……），不改效果本身
func banner_now(t: String) -> void:
	banner = t
	banner_end = Time.get_ticks_msec() + BANNER_MS

# 沿赛道往回 back 米、保持横向偏移（收在路面半宽 − 1.5 内），速度留 keep（黑洞吞噬）；游乐场沿车头往回挪。
# 竞速（有门）按规格14 §1.11：从自己的进度换成的样条位置往回挪，不跨门 0，按新位置重算门的状态
func tp_back_keep_lat(back: float, keep: float) -> void:
	var w: World = main.get("world")
	var spd := car.speed * keep
	if bool(main.free_map()) or w == null or w.track == null or w.track.length <= 0.0:
		_tp_free(-back, spd)
		return
	w.track.query(car.global_position, car.hint)
	var lat := w.track.q_lat
	var sc: Score = main.get("score")
	if sc != null and sc.race.on:
		_place_s(sc.race.warp_s(-back), spd, lat)
		return
	_place_track(_lap_d() - back, spd, lat)

# 横版过关：镜头在车的右边（按赛道切线算的右方向；游乐场按行进方向）
func _side_target() -> Vector3:
	var w: World = main.get("world")
	if not bool(main.free_map()) and w != null and w.track != null and w.track.length > 0.0:
		w.track.query(car.global_position, car.hint)
		return Vector3(-w.track.q_dir.y, 0.0, w.track.q_dir.x).normalized()
	var v := car.visual_vel()
	var f := Vector3(v.x, 0.0, v.z)
	if f.length() < 3.0:
		f = car.global_transform.basis.x
		f.y = 0.0
	f = f.normalized() if f.length() > 0.01 else Vector3.RIGHT
	return Vector3(-f.z, 0.0, f.x)

# 水平视野（度）换成这台镜头的 fov（Godot 默认按竖直）
func _hv(h_deg: float) -> float:
	if cam.keep_aspect == Camera3D.KEEP_WIDTH:
		return h_deg
	return v_fov(h_deg, view_aspect(cam))

func _ifx() -> ItemFx:
	var it: Variant = main.get("items") if main != null else null
	return (it as Items).fx if it is Items else null

# 周期效果（只在作用到自己时，物理帧）
func _periodic(dt: float) -> void:
	match cur_id:
		"random_speed":
			_per_t -= dt
			if _per_t <= 0.0:
				_per_t += float(cur_p["every"])
				car.cx_top = _rng.randf_range(float(cur_p["min"]), float(cur_p["max"]))
		"nitro_rain":
			_per_t -= dt
			if _per_t <= 0.0:
				_per_t += float(cur_p["every"])
				car.use_nitro(float(cur_p["nitro"]))
				stat["nitro"] = int(stat["nitro"]) + 1
		"wobble":
			_per_t -= dt
			if _per_t <= 0.0:
				_per_t += float(cur_p["every"])
				var r := car.global_transform.basis.z
				r.y = 0.0
				if r.length() > 0.01:
					car.chaos_kick(r.normalized() * float(cur_p["side_kick"]) * (1.0 if _rng.randf() < 0.5 else -1.0))
				stat["kick"] = int(stat["kick"]) + 1
		"pogo":
			_per_t -= dt
			if _per_t <= 0.0 and car.grounded >= 2 and not car.locked:
				_per_t = float(cur_p["every"])
				car.chaos_kick(Vector3.UP * float(cur_p["vy"]))
				stat["bounce"] = int(stat["bounce"]) + 1
		"quake":
			_per_t -= dt
			if _per_t <= 0.0:
				_per_t += float(cur_p["every"])
				if car.grounded >= 2 and not car.locked:
					car.chaos_kick(Vector3.UP * float(cur_p["vy"]))
					stat["quake"] = int(stat["quake"]) + 1
		"magnet":
			var cp := _center_pos(cur_e)
			var acc := Vector3.ZERO
			if cp.is_finite():
				var dv := cp - car.global_position
				dv.y = 0.0
				var l := dv.length()
				if l < float(cur_p["radius"]) and l > 2.0:
					acc = dv * (float(cur_p["pull"]) / l)
			car.cx_acc_v = acc

# ------------------------------------------------------------------ 位置类（时光倒流 / 传送门 / 乾坤大挪移）
# 和复位回赛道一样放到赛道中线、朝向沿赛道、复位后 3 秒幽灵；圈数不变（圈数只会 +1 或回到 1，见 Guard.check_lap）。
# 竞速（有门，规格14 §1.11）：从自己的进度换成的样条位置加减距离、不跨门 0（往前最远门 0 前 30 m，往后最远门 0 后 30 m），
# 按新位置重算门的状态、b_ref 重新取。非竞速照旧：score 的进度状态（half_passed / last_s）按新位置改
func _tp(dist: float, keep: float, margin: float) -> void:
	var w: World = main.get("world")
	var spd := car.speed * keep
	if bool(main.free_map()) or w == null or w.track == null or w.track.length <= 0.0:
		_tp_free(dist, spd)
		return
	var tr := w.track
	var sc: Score = main.get("score")
	if sc != null and sc.race.on:
		_place_s(sc.race.warp_s(dist), spd)
		return
	var d := _lap_d()
	var goal := d + dist
	if dist > 0.0 and sc != null and sc.laps_total > 0 and sc.lap >= sc.laps_total:
		goal = maxf(minf(goal, tr.length - margin), d)       # 最后一圈：最远到终点线前 margin 米，不往回挪
	_place_track(goal, spd)

# 自己在这一圈里的位置（米），和 Score.progress_m 同一规则：还没过半圈时，起点线后面算负数
func _lap_d() -> float:
	var tr: Track = (main.get("world") as World).track
	var sc: Score = main.get("score")
	tr.query(car.global_position, car.hint)
	var s := tr.q_s
	if sc != null and not sc.half_passed and s > tr.length * 0.75:
		return s - tr.length
	return s

# 竞速：放到样条 ss 米处（横向 lat，收在路面半宽 − 1.5 内），按新位置重算门的状态（规格14 §1.11）
func _place_s(ss: float, spd: float, lat := 0.0) -> void:
	var tr: Track = (main.get("world") as World).track
	var lim := maxf(0.0, Track.ROAD_HW - 1.5)
	var la := clampf(lat, -lim, lim)
	var p := tr.point(ss, la)
	p.y = _ground_y(p, 4.0, 12.0)
	car.teleport(p + Vector3(0, 0.1, 0), tr.yaw_s(ss), dir3(tr, ss, la) * spd)
	var sc: Score = main.get("score")
	if sc != null:
		sc.bank()
		sc.race.warp_done(ss, car.global_position, car.teleports)
	_after_tp()

# 非竞速：放到这一圈 goal 米处（可以为负 = 起点线后面；≥ 赛道长 = 往前跨过起点线，下一帧照常记一圈）
func _place_track(goal: float, spd: float, lat := 0.0) -> void:
	var tr: Track = (main.get("world") as World).track
	var L := tr.length
	goal = clampf(goal, -L * 0.24, L * 1.2)
	var s := fposmod(goal, L)
	var lim := maxf(0.0, Track.ROAD_HW - 1.5)
	var la := clampf(lat, -lim, lim)
	var p := tr.point(s, la)
	tr.query(p, -1)
	var yaw := atan2(tr.q_dir.y, tr.q_dir.x)
	p.y = _ground_y(p, 4.0, 12.0)
	# 速度沿赛道带坡度：只给水平速度，高速瞬移到下坡路段时车会先飞出去一段
	car.teleport(p + Vector3(0, 0.1, 0), yaw, dir3(tr, s, la) * spd)
	var sc: Score = main.get("score")
	if sc != null:
		sc.bank()
		if goal >= L:
			sc.half_passed = true            # last_s 留着上一帧的（> 0.75 圈），下一帧 Score.update 照常记一圈
		else:
			sc.half_passed = goal >= L * 0.4
			sc.last_s = s
	_after_tp()

# 游乐场（自由场地，没有赛道）：沿车头挪，限制在场地范围里，向下打射线放到地面上
func _tp_free(dist: float, spd: float) -> void:
	var f := car.global_transform.basis.x
	f = Vector3(f.x, 0.0, f.z)
	f = f.normalized() if f.length() > 0.01 else Vector3.RIGHT
	var p := car.global_position + f * dist
	var b := car.bounds
	if b.size.x > 0.0:
		p.x = clampf(p.x, b.position.x, b.end.x)
		p.z = clampf(p.z, b.position.y, b.end.y)
	p.y = _ground_y(p, 40.0, 200.0)
	car.teleport(p + Vector3(0, 0.1, 0), car.heading(), f * spd)
	_after_tp()

# 乾坤大挪移：复位到对方最近一条车辆记录对应的赛道位置（竞速按记录里的比赛进度，自由驾驶按位置），车速换成对方的
func _swap(e: Dictionary) -> void:
	var me := _slot()
	var a := int(e.get("a", -1))
	var b := int(e.get("b", -1))
	var other := b if a == me else a
	var r := _last_rec(other)
	if r.is_empty():
		_note("乾坤大挪移：没有对方的位置")
		return
	var pos: Vector3 = r["pos"]
	var vel: Vector3 = r["vel"]
	var spd := Vector2(vel.x, vel.z).length()
	var w: World = main.get("world")
	if bool(main.free_map()) or w == null or w.track == null or w.track.length <= 0.0:
		var f := Vector3(vel.x, 0.0, vel.z)
		if spd < 3.0:
			var rf: Vector3 = r.get("fwd", Vector3.RIGHT)
			f = Vector3(rf.x, 0.0, rf.z)
		f = f.normalized() if f.length() > 0.01 else Vector3.RIGHT
		var p := Vector3(pos.x, _ground_y(pos, 4.0, 12.0), pos.z)
		car.teleport(p + Vector3(0, 0.1, 0), atan2(f.z, f.x), f * spd)
		_after_tp()
		_swap_bleed(spd)
		return
	var tr := w.track
	var sc: Score = main.get("score")
	var goal := 0.0
	if sc != null and sc.race.on and r.has("dist"):
		# 竞速（有门，规格14 §1.11）：两辆车交换实际位置、朝向、速度，同时接过对方的比赛状态（他车辆记录里的圈数和进度，按 R_k 算出他最后过的门）。
		# 圈数不同、任何一方已冲线、或任何一方的进度按圈取模离门 0 不到 40 m 就取消（双方各自按同一条规则判）
		var od := float(r["dist"])
		var olap := int(r.get("lap", sc.lap))
		var cancel2 := olap != sc.lap or bool(r.get("fin", false)) or sc.finished or _net_done()
		cancel2 = cancel2 or sc.race.near_line(od) or sc.race.near_line(sc.progress_m(tr))
		if cancel2:
			banner = "%s：交换取消" % cur_name
			banner_end = Time.get_ticks_msec() + BANNER_MS
			stat["swap_cancel"] = int(stat.get("swap_cancel", 0)) + 1
			return
		var fw := Vector3(vel.x, 0.0, vel.z)
		var rf2: Vector3 = r.get("fwd", Vector3.RIGHT)
		var hd := Vector3(rf2.x, 0.0, rf2.z)
		if hd.length() < 0.01:
			hd = fw if fw.length() > 0.01 else Vector3.RIGHT
		hd = hd.normalized()
		var p2 := Vector3(pos.x, _ground_y(pos, 4.0, 12.0), pos.z)
		car.teleport(p2 + Vector3(0, 0.1, 0), atan2(hd.z, hd.x), vel)
		sc.bank()
		sc.race.take_over(od, olap, car.global_position, car.teleports)
		_after_tp()
		_swap_bleed(spd)
		return
	if sc != null and sc.laps_total > 0 and r.has("dist"):
		# 竞速：发包时房主要求两人同一圈，但轮盘那 3 秒里可能有人过线 / 冲线（冲线后进度补成 3 圈）。生效时再判一次：
		# 圈数不同、任何一方已冲线、或任何一方离起终点线不到 SWAP_LINE_M 米，就取消（横幅“交换取消”）。
		# 双方各自按同一条规则判；线附近两边看到的对方状态差一个网络延迟，有这段缓冲两边都会取消，不会一个换一个不换地丢圈 / 白送冲线
		var L := tr.length
		var od := float(r["dist"])
		var cancel := int(r.get("lap", sc.lap)) != sc.lap or bool(r.get("fin", false)) or sc.finished or _net_done()
		cancel = cancel or _near_line(od, L) or _near_line(sc.progress_m(tr), L)
		if cancel:
			banner = "%s：交换取消" % cur_name
			banner_end = Time.get_ticks_msec() + BANNER_MS
			stat["swap_cancel"] = int(stat.get("swap_cancel", 0)) + 1
			return
		goal = od - float(sc.lap - 1) * L
	else:
		tr.query(pos, -1)
		goal = tr.q_s
	_place_track(goal, spd)
	_swap_bleed(spd)

# 换到对方的车速后比自己车的极速还快：照加速类效果结束那样收回到极速 × 1.08（房主那边乾坤大挪移放宽车速 1.4 倍 5 秒）
func _swap_bleed(spd: float) -> void:
	if spd > float(car.info.get("top", 360.0)) * car.cx_top / 3.6:
		car.cx_bleed = true

# 离起终点线（进度按圈取模）不到 SWAP_LINE_M 米
static func _near_line(d: float, L: float) -> bool:
	if L <= 0.0:
		return false
	var s := fposmod(d, L)
	return s < SWAP_LINE_M or s > L - SWAP_LINE_M

func _net_done() -> bool:
	var v: Variant = main.get("net_done") if main != null else null
	return v is bool and bool(v)

# 别人最近一条车辆记录（Godot 坐标）：net.tracks[槽]["snaps"] 的最后一条
func _last_rec(s: int) -> Dictionary:
	if test_recs.has(s):
		return test_recs[s]
	var n: Net = main.get("net")
	if n == null or not n.tracks.has(s):
		return {}
	var sn: Array = n.tracks[s]["snaps"]
	if sn.is_empty():
		return {}
	var last: Dictionary = sn[-1]
	var rec: Dictionary = last.get("rec", {})
	return {"pos": last["pos"], "vel": last["vel"], "fwd": last.get("fwd", Vector3.RIGHT), "dist": float(rec.get("dist", 0.0)),
		"lap": int(rec.get("lap", 0)), "fin": (int(rec.get("flags", 0)) & Net.F_FINISHED) != 0}

func _ground_y(p: Vector3, above: float, below: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, above, 0), p - Vector3(0, below, 0), 1)
	var h := car.get_world_3d().direct_space_state.intersect_ray(q)
	return (h["position"] as Vector3).y if not h.is_empty() else p.y

# 和复位一样：镜头跟过去，联机时 3 秒幽灵（不和别人相撞，房主那边不查这次瞬移）
func _after_tp() -> void:
	if cam is Cam:
		(cam as Cam).snap()
	if main.has_method("net_on") and bool(main.net_on()):
		main.set("ghost_until", Net.now() + 3.0)

# 中心类（冲击波 / 磁铁）：各人按自己画面里中心那辆车的位置算。找不到返回 INF
func _center_pos(e: Dictionary) -> Vector3:
	var c := int(e.get("c", -1))
	if c < 0:
		return Vector3.INF
	if c == _slot():
		return car.global_position
	var pups := _pups()
	if pups.has(c):
		return (pups[c] as Node3D).global_position
	return Vector3.INF

# ------------------------------------------------------------------ 镜头 / 画面（只作用到自己的画面）
func _view_start(id: String) -> void:
	_view_id = id
	_view_on = true
	_vk = 0.0
	_vk_set = -1.0
	_vt = _rng.randf() * 10.0
	match id:
		"sidecam":
			_vf1 = float(cur_p.get("dist", 22.0))
			_vf2 = float(cur_p.get("height", 2.5))
			_vf3 = float(cur_p.get("fov", 35.0))
			_side_r = _side_target()
		"rearview":
			_vf1 = float(cur_p.get("ahead", 9.0))
			_vf2 = float(cur_p.get("height", 3.0))
			_td_yaw = car.heading()
		"telephoto":
			_vf1 = float(cur_p.get("fov", 24.0))
			_vf2 = float(cur_p.get("dist", 30.0))
		"seasick":
			_vt = 0.0
		"ink":
			# 墨汁：和道具墨汁弹同一个画面（ItemFx.ink_splat），墨块数 / 位置用自己的随机数
			var fxi := _ifx()
			if fxi != null:
				var lo := int(cur_p.get("blobs_min", 6))
				var hi := int(cur_p.get("blobs_max", 9))
				fxi.ink_splat(lo + _rng.randi() % maxi(1, hi - lo + 1), float(cur_p.get("cover", 0.45)), cur_dur, float(cur_p.get("fade_s", 4.0)), int(cur_e.get("seed", 1)) + _slot())
		"glitch":
			var now := Net.now()
			_g_next = now + _rng.randf_range(float(cur_p.get("every_min", 0.7)), float(cur_p.get("every_max", 1.6)))
			_g_until = 0.0
		"blizzard":
			_vf1 = float(cur_p.get("fog_m", 70.0))
		"fog":
			_vf1 = float(cur_p["fog_m"])
		"night":
			_vf1 = float(cur_p["light"])
		"tunnel":
			_vf1 = float(cur_p["radius"])
		"fisheye":
			_vf1 = float(cur_p.get("add_deg", 35.0))
			_vf2 = float(cur_p.get("max_h", 150.0))
		"topdown":
			_vf1 = float(cur_p["height"])
			_td_yaw = car.heading()
		"quake":
			_vf1 = float(cur_p["shake_m"])
			_vf2 = deg_to_rad(float(cur_p["shake_deg"]))
			_vf3 = float(cur_p["hz"])
		"drunk":
			_vf1 = float(cur_p["period"])
		"mirror":
			_mmat.set_shader_parameter(&"flip_x", 1.0)
			_mirror.visible = true

func _view_frame(dt: float) -> void:
	if _view_id == "":
		return
	_vk = move_toward(_vk, 1.0 if _view_on else 0.0, dt / RAMP)
	_vt += dt
	var k := _vk * _vk * (3.0 - 2.0 * _vk)
	var changed := absf(_vk - _vk_set) > 0.0001
	match _view_id:
		"fog":
			if changed:
				_world_view(_vf1, k, 1.0, 0.0)
		"night":
			if changed:
				_world_view(0.0, 0.0, lerpf(1.0, _vf1, k), 0.0)
		"gray":
			if changed:
				_world_view(0.0, 0.0, 1.0, k)
				_o_grain = 0.14 * k
				_over_apply()
		"ice":
			if changed:
				var w: World = main.get("world")
				if w != null:
					w.chaos_ice(k)
		"tunnel":
			if changed:
				_o_tunnel = lerpf(1.3, _vf1, k)
				_over_apply()
		"mirror", "ink":
			pass
		"telephoto":
			if changed:
				_o_vig = 0.7 * k
				_over_apply()
			_cam_frame(k, dt)
		"seasick":
			if changed:
				_o_tint = 0.14 * k
				_over_apply()
			_cam_frame(k, dt)
		"glitch":
			_glitch_frame(k)
		"blizzard":
			if changed:
				_world_view(_vf1, k, 1.0, 0.0, Color(0.93, 0.95, 0.98))
				var wb: World = main.get("world")
				if wb != null:
					wb.chaos_ice(0.55 * k)
				_o_frost = k
				_over_apply()
		_:
			_cam_frame(k, dt)
	_vk_set = _vk
	if _vk <= 0.0 and not _view_on:
		_view_reset()

# 镜头类：Cam._process 每帧重新算镜头，这里（process_priority 更大，排在它后面）在上面改
func _cam_frame(k: float, dt: float) -> void:
	if cam == null or car == null:
		return
	var xf := cam.global_transform
	match _view_id:
		"flip":
			xf.basis = xf.basis * Basis(Vector3.BACK, PI * k)
		"fisheye":
			# 当前基础 = Cam 这一帧按车速算好的 fov（随车速变）；水平视野在它上面加 add_deg，最多 max_h
			_fov_in = cam.fov
			_fov_mod = true
			cam.fov = lerpf(_fov_in, fisheye_fov(cam, _fov_in, _vf1, _vf2), k)
		"topdown":
			var c := car.visual_xf()
			var hf := c.basis.x
			_td_yaw = lerp_angle(_td_yaw, atan2(hf.z, hf.x), 1.0 - exp(-5.0 * dt))
			var fw := Vector3(cos(_td_yaw), 0.0, sin(_td_yaw))
			var top := Transform3D(Basis.looking_at(Vector3.DOWN, fw), c.origin + Vector3(0.0, _vf1, 0.0))
			xf = xf.interpolate_with(top, k)
			_fov_in = cam.fov
			_fov_mod = true
			cam.fov = lerpf(_fov_in, 62.0, k)
		"quake":
			var t := _vt * TAU * _vf3
			var o := Vector3(sin(t), sin(t * 1.13 + 1.7), sin(t * 0.91 + 0.6)) * (_vf1 * k)
			xf.origin += xf.basis * o
			var r := _vf2 * k
			xf.basis = xf.basis * Basis.from_euler(Vector3(sin(t * 1.07 + 0.3) * r, sin(t * 0.97 + 2.1) * r, sin(t * 1.21 + 4.0) * r))
		"drunk":
			var ph := TAU * _vt / maxf(_vf1, 0.1)
			xf.origin += xf.basis.x * (0.35 * sin(ph) * k)
			xf.basis = xf.basis * Basis(Vector3.BACK, 0.08 * sin(ph + 0.6) * k)
		"sidecam":
			# 横版过关：镜头在车右侧（按赛道切线算，不跟着车头甩）水平 dist 米、高 height 米，看着车；水平视野 fov 度
			var cs := car.visual_xf()
			var wr := _side_target()
			_side_r = (_side_r.lerp(wr, 1.0 - exp(-3.0 * dt))).normalized() if _side_r.length() > 0.5 else wr
			var sp := cs.origin + _side_r * _vf1 + Vector3.UP * _vf2
			var aim := cs.origin + Vector3(0, 0.7, 0) - sp
			xf = xf.interpolate_with(Transform3D(Basis.looking_at(aim, Vector3.UP), sp), k)
			_fov_in = cam.fov
			_fov_mod = true
			cam.fov = lerpf(_fov_in, _hv(_vf3), k)
		"rearview":
			# 倒视镜头：车头前方 ahead 米、高 height 米，朝后看车，看到的是身后的路
			var c2 := car.visual_xf()
			var hf2 := c2.basis.x
			_td_yaw = lerp_angle(_td_yaw, atan2(hf2.z, hf2.x), 1.0 - exp(-6.0 * dt))
			var fw2 := Vector3(cos(_td_yaw), 0.0, sin(_td_yaw))
			var rp := c2.origin + fw2 * _vf1 + Vector3.UP * _vf2
			var look2 := c2.origin + Vector3(0, 0.6, 0) - fw2 * 8.0
			xf = xf.interpolate_with(Transform3D(Basis.looking_at(look2 - rp, Vector3.UP), rp), k)
		"telephoto":
			# 望远镜：水平视野压到 fov 度，追车镜头沿原来的方向拉远到 dist 米、看着车
			var c3 := car.visual_xf().origin + Vector3(0, 0.9, 0)
			var away := xf.origin - c3
			var dl := away.length()
			if dl > 0.1:
				var tp := c3 + away / dl * _vf2
				xf = xf.interpolate_with(Transform3D(Basis.looking_at(c3 - tp, Vector3.UP), tp), k)
			_fov_in = cam.fov
			_fov_mod = true
			cam.fov = lerpf(_fov_in, _hv(_vf1), k)
		"seasick":
			# 晕船：横滚 ±roll_deg（周期 roll_period）、俯仰 ±pitch_deg（周期 pitch_period）
			var rr := deg_to_rad(float(cur_p.get("roll_deg", 32.0))) * sin(TAU * _vt / maxf(float(cur_p.get("roll_period", 3.5)), 0.1)) * k
			var pp := deg_to_rad(float(cur_p.get("pitch_deg", 6.0))) * sin(TAU * _vt / maxf(float(cur_p.get("pitch_period", 2.3)), 0.1)) * k
			xf.basis = xf.basis * Basis(Vector3.BACK, rr) * Basis(Vector3.RIGHT, pp)
	cam.global_transform = xf

# 信号干扰：每隔 every_min–every_max 秒（自己的随机数）一次 burst_s 秒的干扰，平时轻微扫描线和色差
func _glitch_frame(k: float) -> void:
	var now := Net.now()
	if now >= _g_next and _view_on:
		_g_until = now + float(cur_p.get("burst_s", 0.35))
		_g_next = now + _rng.randf_range(float(cur_p.get("every_min", 0.7)), float(cur_p.get("every_max", 1.6)))
		_gmat.set_shader_parameter(&"seed", _rng.randf() * 97.0)
		stat["glitch"] = int(stat.get("glitch", 0)) + 1
	_gmat.set_shader_parameter(&"base", k)
	_gmat.set_shader_parameter(&"amt", k if now < _g_until else 0.0)
	_glitch.visible = k > 0.001

# 每帧所有节点的 _process 之前（SceneTree.process_frame）：上一帧改过 cam.fov 就先还回 Cam 自己算的值。
# 追车 / 引擎盖镜头每帧从自己的状态重算 fov，导演镜头却是在当前 fov 上插值——不还原的话“在当前基础上加”会一帧帧叠上去
func _pre_cam() -> void:
	if _fov_mod and cam != null:
		cam.fov = _fov_in
	_fov_mod = false

# 鱼眼（表里 add_deg / max_h，UE 的 FOV 本来就是水平的）：水平视野 = 当前基础的水平视野 + add_deg，最多 max_h（基础已经超过就不变）。
# Godot 的 fov 默认是竖直的（keep_aspect = KEEP_HEIGHT），按当前画面宽高比来回换算：竖直 = 2·atan(tan(水平 / 2) / 宽高比)。
# 每帧重算，车速、窗口大小 / 横竖屏变了跟着变
static func fisheye_fov(c3: Camera3D, base_v: float, add_deg: float, max_h: float) -> float:
	var kw := c3.keep_aspect == Camera3D.KEEP_WIDTH
	var asp := view_aspect(c3)
	var base_h := base_v if kw else h_fov(base_v, asp)
	var want_h := minf(base_h + add_deg, maxf(max_h, base_h))
	return want_h if kw else v_fov(want_h, asp)

static func v_fov(h_deg: float, aspect: float) -> float:
	return clampf(rad_to_deg(2.0 * atan(tan(deg_to_rad(h_deg) * 0.5) / maxf(aspect, 0.1))), 1.0, 170.0)

static func h_fov(v_deg: float, aspect: float) -> float:
	return rad_to_deg(2.0 * atan(tan(deg_to_rad(v_deg) * 0.5) * aspect))

# 镜头画面的宽高比（拉伸模式 canvas_items + expand：可见区域和窗口同比例）
static func view_aspect(c3: Camera3D) -> float:
	var sz := c3.get_viewport().get_visible_rect().size
	if sz.x <= 0.0 or sz.y <= 0.0:
		return 16.0 / 9.0
	return sz.x / sz.y

# 画面效果全部复位（不分是哪个效果：雾 / 黑夜 / 黑白回到天气原值、路面冰去掉、盖层 / 镜像关掉；镜头 fov 由 _pre_cam 下一帧还原）。
# 新效果生效时、clear_all、淡出结束都走这里；淡出中途被新效果顶掉也不会留下上一个的环境参数
func _view_reset() -> void:
	var was := _view_id
	_view_id = ""
	_view_on = false
	_vk = 0.0
	_vk_set = -1.0
	var w: World = main.get("world") if main != null else null
	if w != null:
		w.chaos_view(0.0, 0.0, 1.0, 0.0)
		w.chaos_ice(0.0)
	_o_tunnel = 0.0
	_o_grain = 0.0
	_o_vig = 0.0
	_o_tint = 0.0
	_o_frost = 0.0
	_over_apply()
	if _mirror != null:
		_mirror.visible = false
	if _glitch != null:
		_glitch.visible = false
		_gmat.set_shader_parameter(&"amt", 0.0)
	if was == "ink":
		var fxi := _ifx()
		if fxi != null:
			fxi.ink_clear()

func _world_view(fog_m: float, fog_k: float, light: float, gray: float, fog_col := World.FOG_GRAY) -> void:
	var w: World = main.get("world")
	if w != null:
		w.chaos_view(fog_m, fog_k, light, gray, fog_col)

func _over_apply() -> void:
	if _over == null:
		return
	var on := _o_tunnel > 0.0 or _o_grain > 0.0 or _flash > 0.0 or _o_vig > 0.0 or _o_tint > 0.0 or _o_frost > 0.0
	_over.visible = on
	if on:
		_omat.set_shader_parameter(&"tunnel", _o_tunnel)
		_omat.set_shader_parameter(&"grain", _o_grain)
		_omat.set_shader_parameter(&"flash", _flash)
		_omat.set_shader_parameter(&"vig", _o_vig)
		_omat.set_shader_parameter(&"tint", Color(0.35, 0.85, 0.3, _o_tint))
		_omat.set_shader_parameter(&"frost", _o_frost)

# ------------------------------------------------------------------ 外观（所有人都看得到）
func _look_begin(id: String) -> void:
	_look_id = id
	var m := mine
	match id:
		"giant", "tiny":
			if m:
				car.look_scale = float(cur_p["scale"])
		"invisible":
			if m:
				_self_alpha_set(0.6)                # 自己看到自己半透明；别人画面里我的傀儡看不见
		"ghost_all":
			if m:
				_self_alpha_set(0.45)
		"rainbow":
			_rain_t = 0.0
		"night":
			if m:
				_headlights(true)
		# v2.13：反重力悬浮（整个外观抬高、轮子横过来）、大脚怪（车身抬高、轮子放大、车漆调深）、纸片车（横向压扁）。碰撞都不变
		"hover":
			if m:
				car.cx_lift = float(cur_p.get("lift", 1.4))
				car.cx_wheel_flat = true
		"monster":
			if m:
				car.cx_body_lift = float(cur_p.get("lift", 1.3))
				car.cx_wheel_k = float(cur_p.get("wheel", 2.4))
				car.cx_paint(dark_paint(car.paint_i))
		"paper":
			if m:
				car.cx_look_v = Vector3(1.0, 1.0, float(cur_p.get("width", 0.04)))
	_look_gen += 1
	_sync_puppets()

# 大脚怪的车漆：原来的漆色调深
static func dark_paint(paint: int) -> Color:
	if GameData.PAINTS.is_empty():
		return Color(0.05, 0.05, 0.05)
	var c: Color = GameData.PAINTS[clampi(paint, 0, GameData.PAINTS.size() - 1)][1]
	return Color(c.r * 0.28, c.g * 0.28, c.b * 0.28).linear_to_srgb()

# 直接从车型原始位置计算，防止重复叠加。车轮接地点仍由物理系统维护。
static func _spread_wheels(pivots: Array, info: Dictionary, spread: float) -> void:
	for i in pivots.size():
		var z: float = info.wheels[i][2]
		(pivots[i] as Node3D).position.z = z + signf(z) * spread

func _loose_wheels(spread: float) -> void:
	if car != null and (mine or spread == 0.0):
		_spread_wheels(car.wheel_pivots, car.info, spread)
	var pups := _pups()
	for slot in pups:
		if to.has(slot) or spread == 0.0:
			var puppet: Puppet = pups[slot]
			_spread_wheels(puppet.pivots, puppet.info, spread)

func _look_end() -> void:
	if _look_id == "":
		return
	var id := _look_id
	if id == "loose_wheels":
		_loose_wheels(0.0)
	_look_id = ""
	_fx_slot = NONE
	if _ice != null:
		_ice.visible = false
	if _flames != null:
		_flames.visible = false
	if car != null:
		car.look_scale = 1.0
		car.cx_lift = 0.0
		car.cx_body_lift = 0.0
		car.cx_wheel_k = 1.0
		car.cx_wheel_flat = false
		car.cx_look_v = Vector3.ONE
		if _self_alpha != 0.0:
			_self_alpha_set(0.0)
		if id == "rainbow" or id == "monster" or id == "police":
			car.cx_paint_reset()
		if id == "night":
			_headlights(false)
	_look_gen += 1
	_sync_puppets()

func _self_alpha_set(a: float) -> void:
	_self_alpha = a
	car.cx_alpha(a)

# 黑夜：车灯（前方锥形光）打开；关的时候回到天气本来的样子
func _headlights(on: bool) -> void:
	var w: World = main.get("world")
	var night := w != null and bool(w.wx.get("night", false))
	if car.head_l != null:
		car.head_l.visible = on or night
	if car.mats.has("Head"):
		(car.mats["Head"] as StandardMaterial3D).emission_energy_multiplier = 3.5 if (on or night) else 0.8

# 傀儡的外观跟着当前效果（新出现的傀儡 cx_gen = -1，也在这里补上）
func _sync_puppets() -> void:
	var pups := _pups()
	for s in pups:
		var pz: Puppet = pups[s]
		if pz.cx_gen != _look_gen:
			_puppet_look(int(s), pz)

func _puppet_look(s: int, pz: Puppet) -> void:
	var hit := to.has(s)
	var sc := 1.0
	var gone := false
	var alpha := 0.0
	var ghost := false
	var lights := false
	match _look_id:
		"giant", "tiny":
			if hit:
				sc = float(cur_p["scale"])
		"invisible":
			gone = hit
		"ghost_all":
			if hit:
				alpha = 0.5
			ghost = hit or mine
		"night":
			lights = hit
	pz.cx_look(sc, gone, alpha)
	pz.cx_ghost = ghost
	pz.cx_lights = lights
	# v2.13 的外观：悬浮 / 大脚怪 / 纸片车（cx_shape），分身术藏名牌，大脚怪调深车漆
	var lift := 0.0
	var body_lift := 0.0
	var wk := 1.0
	var flat := false
	var lv := Vector3.ONE
	match _look_id:
		"hover":
			if hit:
				lift = float(cur_p.get("lift", 1.4))
				flat = true
		"monster":
			if hit:
				body_lift = float(cur_p.get("lift", 1.3))
				wk = float(cur_p.get("wheel", 2.4))
		"paper":
			if hit:
				lv = Vector3(1.0, 1.0, float(cur_p.get("width", 0.04)))
	pz.cx_shape(lift, body_lift, wk, flat, lv)
	pz.cx_hide_tag = _look_id == "decoys" and hit and bool(cur_p.get("hide_names", true))
	if _look_id == "monster" and hit:
		pz.cx_paint(dark_paint(pz.paint))
		pz.cx_dark = true
		pz.cx_gen = _look_gen
		return
	if _look_id != "rainbow" and pz.cx_painted:
		pz.cx_paint_reset()
	pz.cx_gen = _look_gen

# 冰块 / 火焰跟着谁：按那辆车的长宽高定大小
func _fx_target(s: int) -> void:
	_fx_slot = s
	var inf: Dictionary = car.info
	if s != _slot():
		var pups := _pups()
		if pups.has(s):
			inf = (pups[s] as Puppet).info
	var L := float(inf.get("length", 4.5))
	var W := float(inf.get("width", 2.0))
	var H := float(inf.get("height", 1.15))
	_fx_rear = L * 0.5
	_ice_size = Vector3(L + 0.55, H + 0.55, W + 0.55)
	_fl_t = 0.0

func _ring_at(p: Vector3, r: float, col := Color(0.25, 1.0, 0.85)) -> void:
	if _ring == null:
		return
	_ring_r = r
	_ring_t = 0.5
	_ring.global_position = p + Vector3(0, 0.6, 0)
	_ring.scale = Vector3(2.0, 6.0, 2.0)
	_rmat.set_shader_parameter(&"a", 1.0)
	_rmat.set_shader_parameter(&"col", col)
	_ring.visible = true

# ------------------------------------------------------------------ 每帧（画面）
func _process(dt: float) -> void:
	if main == null:
		return
	if car == null:
		car = main.get("car")
		if car == null:
			return
	if cam == null:
		cam = main.get("cam")
	if _warm > 0:
		_warm_step()
	_view_frame(dt)
	if _look_id == "loose_wheels":
		var left := float(cur_end - Time.get_ticks_msec()) * 0.001
		var age := cur_dur - left
		var fade := clampf(minf(age, left) * 2.0, 0.0, 1.0)
		_loose_wheels(fade * (1.45 + 0.25 * sin(age * 5.0)))
	_sync_puppets()
	if _cw != null:
		_cw.frame(dt)
	if _c2 != null:
		_c2.frame(dt)                          # 排在 Cam / Car 之后：v2.14 的镜头、倒着开、大换车在这里改
	# 视野猛推一下（加速带 / 黑洞附近）：在这一帧镜头的 fov 上加（下一帧 Cam 算之前 _pre_cam 还原）
	if _fovk > 0.05 and cam != null:
		if not _fov_mod:
			_fov_in = cam.fov
			_fov_mod = true
		var asp := view_aspect(cam)
		cam.fov = cam.fov + _fovk if cam.keep_aspect == Camera3D.KEEP_WIDTH else v_fov(h_fov(cam.fov, asp) + _fovk, asp)
		_fovk *= exp(-4.0 * dt)
	elif _fovk > 0.0:
		_fovk = 0.0
	if _flame_until > 0 and Time.get_ticks_msec() >= _flame_until:
		_flame_until = 0
		_flame_slot = NONE
		if _look_id != "rocket" and _look_id != "freeze":
			_fx_slot = NONE
			_flames.visible = false
	if _look_id == "rainbow":
		_rainbow(dt)
	if _fx_slot != NONE:
		_follow_fx(dt)
	if _ring_t > 0.0:
		_ring_t = maxf(0.0, _ring_t - dt)
		var u := 1.0 - _ring_t / 0.5
		var s := lerpf(2.0, _ring_r, u)
		_ring.scale = Vector3(s, 6.0, s)
		_rmat.set_shader_parameter(&"a", (1.0 - u) * (1.0 - u))
		_ring.visible = _ring_t > 0.0
	if _flash > 0.0:
		_flash = maxf(0.0, _flash - dt * 2.5)
		_over_apply()

func _physics_process(dt: float) -> void:
	if auto_tick:
		tick(dt)

func _rainbow(dt: float) -> void:
	_rain_t -= dt
	if _rain_t > 0.0:
		return
	_rain_t += float(cur_p.get("every", 0.25))
	_rain_h = fposmod(_rain_h + 0.618034, 1.0)
	if mine:
		car.cx_paint(Color.from_hsv(_rain_h, 0.85, 0.95))
	var pups := _pups()
	for s in pups:
		if to.has(int(s)):
			(pups[s] as Puppet).cx_paint(Color.from_hsv(fposmod(_rain_h + float(s) * 0.13, 1.0), 0.85, 0.95))

func _follow_fx(dt: float) -> void:
	var ok := false
	var xf := Transform3D.IDENTITY
	if _fx_slot == _slot():
		xf = car.visual_xf()
		ok = true
	else:
		var pups := _pups()
		if pups.has(_fx_slot):
			var pz: Puppet = pups[_fx_slot]
			xf = pz.global_transform
			ok = pz.visible
	var ice_on := ok and _look_id == "freeze"
	var fl_on := ok and (_look_id == "rocket" or (_flame_until > 0 and _flame_slot == _fx_slot))
	_ice.visible = ice_on
	_flames.visible = fl_on
	if ice_on:
		_ice.global_transform = Transform3D(xf.basis * Basis.from_scale(_ice_size), xf * Vector3(0.0, _ice_size.y * 0.5 - 0.05, 0.0))
	if fl_on:
		_flames.global_transform = xf
		_fl_t += dt
		for i in _flame_nodes.size():
			var n := _flame_nodes[i]
			var sy := 1.9 * (0.8 + 0.35 * sin(_fl_t * 50.0 + float(i) * 2.1))
			n.scale = Vector3(1.9, sy, 1.9)
			n.position.x = -_fx_rear - 0.6 * sy

# ------------------------------------------------------------------ 建节点 / 预热
func _build() -> void:
	_layer = CanvasLayer.new()
	_layer.layer = -1                 # 在 HUD（main 的 CanvasLayer，layer 1）下面：镜像 / 管中窥豹 / 颗粒不盖住 HUD
	add_child(_layer)
	_mirror = ColorRect.new()
	_mirror.set_anchors_preset(Control.PRESET_FULL_RECT)
	_mirror.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mmat = ShaderMaterial.new()
	_mmat.shader = Mats._shader("chaos_mirror", MIRROR_SHADER)
	_mirror.material = _mmat
	_mirror.visible = false
	_layer.add_child(_mirror)
	# 信号干扰（读屏幕；只在“信号干扰”开着时画）
	_glitch = ColorRect.new()
	_glitch.set_anchors_preset(Control.PRESET_FULL_RECT)
	_glitch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_gmat = ShaderMaterial.new()
	_gmat.shader = Mats._shader("chaos_glitch", GLITCH_SHADER)
	_glitch.material = _gmat
	_glitch.visible = false
	_layer.add_child(_glitch)
	_over = ColorRect.new()
	_over.set_anchors_preset(Control.PRESET_FULL_RECT)
	_over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_omat = ShaderMaterial.new()
	_omat.shader = Mats._shader("chaos_overlay", OVERLAY_SHADER)
	_over.material = _omat
	_over.visible = false
	_layer.add_child(_over)
	# 冰块
	_ice = MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3.ONE
	_ice.mesh = bm
	_ice.material_override = Mats.make("chaos_ice", ICE_SHADER)
	_ice.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ice.top_level = true
	_ice.visible = false
	add_child(_ice)
	# 火箭尾焰：和道具氮气同一个火焰着色器（Items.FLAME_SHADER），放大一号
	_flames = Node3D.new()
	_flames.top_level = true
	_flames.visible = false
	add_child(_flames)
	for side in [-0.38, 0.38]:
		var fl := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.0
		cm.bottom_radius = 0.17
		cm.height = 1.2
		cm.radial_segments = 10
		cm.rings = 1
		fl.mesh = cm
		fl.material_override = Mats.make("item_flame", Items.FLAME_SHADER)
		fl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		fl.rotation.z = PI * 0.5           # 圆柱轴 +Y 转到 −X（车尾方向）
		fl.position = Vector3(-2.85, 0.42, float(side))
		_flames.add_child(fl)
		_flame_nodes.append(fl)
	# 冲击波圆环：和道具冲击波同一个着色器
	_ring = MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.92
	tm.outer_radius = 1.0
	tm.rings = 48
	tm.ring_segments = 6
	_ring.mesh = tm
	_rmat = Mats.make("item_ring", Items.RING_SHADER)
	_ring.material_override = _rmat
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_ring.top_level = true
	_ring.visible = false
	add_child(_ring)
	# v2.13：摆在世界里的东西（加速带、油田、路人车、龙卷风、黑洞、警车、UFO、炸弹……）
	_cw = ChaosWorld.new()
	_cw.name = "ChaosWorld"
	_cw.ch = self
	add_child(_cw)
	# v2.14（81–100）：风车、红绿灯、竹蜻蜓、橡胶圈、像素世界……
	_c2 = Chaos214.new()
	_c2.name = "Chaos214"
	_c2.ch = self
	add_child(_c2)

# 预热：有地图和镜头、没有效果时，把冰块 / 火焰 / 圆环（缩到看不见放在镜头前）、两个全屏着色器（不改画面的参数）、
# 自己的车半透明（0.2%）、去色调整（0.1%）各画几帧，让着色器 / 管线在载入时就编译好
func _warm_step() -> void:
	var w: World = main.get("world")
	if w == null or cam == null or not cam.is_inside_tree() or w.wx.is_empty() or cur_id != "" or _view_id != "":
		return
	if _warm == WARM_FRAMES:
		_warm_on(true)
	_warm -= 1
	if _warm == 0:
		_warm_on(false)

func _warm_on(on: bool) -> void:
	if _ice == null or cam == null:
		return
	var p := cam.global_transform * Vector3(0.0, 0.0, -3.0)
	var tiny := Basis.from_scale(Vector3(0.02, 0.02, 0.02))
	_ice.visible = on
	_flames.visible = on
	_ring.visible = on
	if on:
		_ice.global_transform = Transform3D(tiny, p)
		_flames.global_transform = Transform3D(tiny, p)
		_ring.global_transform = Transform3D(tiny, p)
	_mmat.set_shader_parameter(&"flip_x", 0.0)
	_mirror.visible = on
	_over.visible = on
	_gmat.set_shader_parameter(&"amt", 0.0)
	_gmat.set_shader_parameter(&"base", 0.0)
	_glitch.visible = on
	if _cw != null:
		_cw.warm(on, p)
	if _c2 != null:
		_c2.warm(on, p)
	if car != null:
		car.cx_alpha(0.002 if on else 0.0)
	_world_view(0.0, 0.0, 1.0, 0.001 if on else 0.0)

# ------------------------------------------------------------------ 小工具
func _slot() -> int:
	var n: Net = main.get("net") if main != null else null
	if n != null and n.active():
		return n.slot
	return 0

func _pups() -> Dictionary:
	if not test_pups.is_empty():
		return test_pups
	var p: Variant = main.get("puppets")
	return p if p is Dictionary else test_pups

func _note(t: String) -> void:
	note = t
	note_end = Time.get_ticks_msec() + NOTE_MS

func _who(s: int) -> String:
	if s < 0:
		return "？"
	if s == _slot():
		return "你"
	var n: Net = main.get("net")
	if n != null:
		for p in n.room.get("players", []):
			if int(p.get("slot", -1)) == s:
				var nm := String(p.get("name", ""))
				if nm != "":
					return nm
	return "玩家%d" % (s + 1)

func _target_text(e: Dictionary) -> String:
	var first := to[0] if not to.is_empty() else -1
	match cur_tgt:
		"all":
			return "所有人"
		"two":
			return "%s 和 %s" % [_who(int(e.get("a", -1))), _who(int(e.get("b", -1)))]
		"center":
			return "%s 周围" % _who(int(e.get("c", -1)))
		"leader":
			return "%s（第一名）" % _who(first)
		"last":
			return "%s（最后一名）" % _who(first)
	return _who(first)

# 轮盘里的名字（80 个可抽的效果，不含内部效果）里第几个
static func _index_of(id: String) -> int:
	_names_build()
	var i := _name_ids.find(id)
	return i if i >= 0 else 0

static func _names_build() -> void:
	if not _names.is_empty():
		return
	for e in ChaosTable.EFFECTS:
		if not bool((e as Dictionary).get("internal", false)):
			_names.append(String(e["name"]))
			_name_ids.append(String(e["id"]))

# ------------------------------------------------------------------ 测试（--chaostest，无窗口；加 --chaosshots=<目录> 时画面 / 外观类效果各截一张图）
# 先把生成的 ChaosTable 和 tools/net/chaos_effects.json 逐项比对、打印 seed 123456 的赛道摆放并和 UE / Python 参考端比对（chaos_test2.gd）；
# 再单人在竞速图（富士樱湖）最直的一段路上，用 apply_now（和联机同一个入口）逐个测 80 个效果（51–80 在 chaos_test2.gd）：生效了没有（关键的量物理），
# 到时（把结束时刻拨到现在，走和真到时同一条路）后、clear_all 后是不是完全还原。外观类效果用一辆假傀儡（槽 1）看别人画面里的样子，
# 冲击波 / 磁铁拿它当中心，乾坤大挪移 / 连体绳用一条假的对方车辆记录。
# 每个效果一行 “[CHAOS] id PASS|FAIL 说明”，再测烫手山芋的内部效果 / 轮盘 / 去重 / 同时只有一个效果 / 真实时间到期 / 中途 clear_all / 反作弊约束，最后一行汇总。
# 失败数在 Chaos.test_fails（main 据此定退出码）。截图那一遍是软件渲染、物理比真实时间慢：只跑下面这些画面 / 外观类效果，结果只看图不算数
const SHOT_IDS := ["false_finish", "loose_wheels", "sneeze", "fake_hang", "rocket", "ice", "drunk", "freeze", "ghost_all", "flip", "mirror", "fog", "night", "tunnel", "fisheye", "topdown", "quake", "gray", "invisible", "giant", "tiny", "rainbow",
	"boost_pads", "traffic", "narrow", "tornado", "black_hole", "meteor", "police", "ufo", "bomb", "monster", "hover", "decoys", "inferno", "sidecam", "seasick", "ink", "blizzard", "paper",
	"tilt", "underwater", "sweepers", "red_light", "copter", "backwards", "bumper_cars", "car_swap", "tv_cam", "orbit_cam", "pixel", "dolly_zoom", "slipstream", "static_shock",
	"box_leader", "leader_ghost", "overtake", "lava_floor", "tsunami", "ducks"]
static var test_fails := 0
static var _s0 := 0.0             # 测试路段（最直的一段）起点 s
static var _slen := 300.0
static var _msg := ""
static var _fake: Puppet = null
static var _sbase := -1.0         # 平时满舵 10 个物理帧后的 car.steer（方向盘生锈 / 超灵敏对比用）

static func run_test(m) -> void:
	test_fails = 0
	var c: Chaos = m.get("chaos")
	if c == null:
		c = Chaos.new()
		c.name = "Chaos"
		m.add_child(c)
		c.setup(m)
		m.set("chaos", c)
	var shots := ""
	var only := PackedStringArray()   # --chaosonly=monster,hover：只跑这几个效果（本机排查用，CI 不加）
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--chaosshots="):
			shots = a.substr(13)
		elif a.begins_with("--chaosonly="):
			only = a.substr(12).split(",", false)
	if shots != "":
		DirAccess.make_dir_recursive_absolute(shots)
	m.external = true
	m.sfx.enabled = false
	m.load_map(0)
	m.start_race(false)
	await _sec(m, 3.5)
	var car: Car = m.car
	car.set_car(0, 0)
	car.assist = 0
	car.locked = false
	m.score.laps_total = 3
	var tr: Track = m.world.track
	var sg := _straight(tr)
	_s0 = sg.x
	_slen = sg.y
	print("[CHAOS] 测试路段：%s 最直的一段 s=%.0f 起 %.0f 米" % [String(GameData.MAPS[0]["id"]), _s0, _slen])
	# main 有没有每个物理帧调 chaos.tick（接线）；没有就测试里自己调
	var t0 := c.ticks
	await _frames(m, 5)
	if c.ticks == t0:
		c.auto_tick = true
		print("[CHAOS] main 没有每个物理帧调 chaos.tick（见接线说明），测试里让 Chaos 自己调")
	# 假傀儡（槽 1）：碰撞盒先挪到地图外面
	var fake := Puppet.new()
	fake.slot = 1
	c.add_child(fake)
	fake.set_car("Goblin", 2)
	fake.name_tag = "测试傀儡"
	fake.box.global_position = Vector3(0, -3000, 0)
	_fake = fake
	c.test_pups = {1: fake}
	await _frames(m, 2)
	var npass := 0
	var ntot := 0
	if shots == "":
		# ---- 表（和 chaos_effects.json 逐项比）、赛道摆放（seed 123456，和 UE / Python 比）
		_msg = ""
		var terr := ChaosTest2.table_check()
		_extra("table", terr == "", _msg if terr == "" else terr)
		ntot += 1
		npass += 1 if terr == "" else 0
		_msg = ""
		var lerr := ChaosTest2.layout(m)
		_extra("layout", lerr == "", _msg if lerr == "" else _msg + "；" + lerr)
		ntot += 1
		npass += 1 if lerr == "" else 0
		_msg = ""
		var l2err := ChaosTest214.layout()
		_extra("layout214", l2err == "", _msg if l2err == "" else _msg + "；" + l2err)
		ntot += 1
		npass += 1 if l2err == "" else 0
	for d in ChaosTable.EFFECTS:
		var id := String(d["id"])
		if bool((d as Dictionary).get("internal", false)):
			continue
		if shots != "" and not SHOT_IDS.has(id):
			continue
		if not only.is_empty() and not only.has(id):
			continue
		_fake_near(m)
		var err := ""
		if d.cat == "prank":
			await _place(m, c, 60.0)
			_apply(c, id, [0, 1])
			await _sec(m, 0.7)
			_msg = "整蛊赛本车与远端外观"
			if c.hud_state().id != id or not c.mine:
				err = "效果未生效"
			if id == "loose_wheels" and (absf(car.wheel_pivots[0].position.z) < 1.5 or absf(_fake.pivots[0].position.z) < 1.5):
				err = "车轮没有离车"
			if shots != "":
				await m._cap(shots, id, 2)
		elif Chaos214.IDS.has(id):
			err = await ChaosTest214.case(m, c, id, shots)
		elif NEW_IDS.has(id):
			err = await ChaosTest2.case(m, c, id, shots)
		else:
			err = await _case(m, c, id, shots)
		if err == "":
			err = await _restore(m, c)
		if id == "loose_wheels" and (not is_equal_approx(car.wheel_pivots[0].position.z, car.info.wheels[0][2]) or not is_equal_approx(_fake.pivots[0].position.z, _fake.info.wheels[0][2])):
			err = "离车轮胎未还原"
		var ok := err == ""
		ntot += 1
		if ok:
			npass += 1
		else:
			test_fails += 1
		print("[CHAOS] %s %s %s%s" % [id, "PASS" if ok else "FAIL", _msg, "" if ok else "（" + err + "）"])
	if shots != "":
		c.test_pups = {}
		fake.queue_free()
		_fake = null
		c.clear_all()
		await ChaosTest214.cam_shots(m, c, shots)        # 镜头防穿的验证截图（富士樱花路段、银岭峠隧道 / 雪棚）
		_inputs(car, 0.0, 0.0, 0.0, false)
		test_fails = ntot - npass
		print("[CHAOS] 汇总（截图那一遍，只跑画面 / 外观类，不算数）：%d / %d 项通过 — CHAOSTEST %s fails=%d" % [npass, ntot, "PASS" if test_fails == 0 else "FAIL", test_fails])
		return
	# ---- 烫手山芋的内部效果 bomb_pass / bomb_boom（房主发的，不进轮盘）
	_msg = ""
	var berr: String = await ChaosTest2.bomb_internal(m, c)
	if berr == "":
		berr = await _restore(m, c)
	_extra("bomb_internal", berr == "", _msg if berr == "" else _msg + "（" + berr + "）")
	ntot += 1
	npass += 1 if berr == "" else 0
	# ---- v2.14 活体道具箱的内部效果 box_tag（房主发的，不进轮盘、不改当前效果）
	_msg = ""
	var xerr: String = await ChaosTest214.box_internal(m, c)
	if xerr == "":
		xerr = await _restore(m, c)
	_extra("box_tag_internal", xerr == "", _msg if xerr == "" else _msg + "（" + xerr + "）")
	ntot += 1
	npass += 1 if xerr == "" else 0
	# ---- 轮盘、同一个 n 只认一次、横幅 / HUD、新效果生效前上一个全部结束
	await _place(m, c, 60.0)
	c.announce({"n": 41, "race": 7, "id": "fog", "to": [0], "dur": 30, "delay": 1000, "seed": 3})
	var hs: Dictionary = c.hud_state()
	var r1: bool = bool(hs["rolling"]) and String(hs["roll_name"]) != "" and c.cur_id == ""
	c.announce({"n": 41, "race": 7, "id": "flip", "to": [0], "dur": 15, "delay": 0, "seed": 3})
	var r2: bool = c.cur_id == "" and c.pend_end > 0
	# 轮盘按真实时间（--fixed-fps 时物理帧和真实时间不同步）：按毫秒时钟等到生效
	var rm0 := Time.get_ticks_msec()
	while c.cur_id == "" and Time.get_ticks_msec() - rm0 < 3000:
		await m.get_tree().physics_frame
	var r_ms := Time.get_ticks_msec() - rm0
	await _frames(m, 2)
	hs = c.hud_state()
	# hud_state() 每次返回同一个字典，后面再调会改掉里面的字，先把要打印的抄下来
	var r3_banner := String(hs["banner"])
	var r3_line := String(hs["line"])
	var r3: bool = c.cur_id == "fog" and r_ms > 900 and r_ms < 1300 and not bool(hs["rolling"]) and r3_banner.begins_with("大雾") and r3_line.begins_with("大雾")
	await _sec(m, 0.5)
	var w: World = m.world
	var fog_on := w.env.fog_density > 0.05
	c.announce({"n": 42, "race": 7, "id": "flip", "to": [0], "dur": 15, "delay": 0, "seed": 3})
	var r4: bool = c.cur_id == "flip" and fog_on and absf(w.env.fog_density - float(w.wx["fog_d"])) < 0.000001 and w.env.fog_sky_affect == 0.0
	await _sec(m, 0.6)
	var r5: bool = (m.cam as Camera3D).global_transform.basis.y.y < -0.5
	c.clear_all()
	await _frames(m, 4)
	var e5 := _neutral(m, c)
	_extra("roulette", r1 and r2 and r3 and r4 and r5 and e5 == "", "轮盘在转 %s，同一个 n 重发丢掉 %s，%d 毫秒后生效（delay 1000）+ 横幅“%s” + 顶栏“%s” %s，下一个效果生效前大雾全部结束 %s，天旋地转生效 %s，clear_all 还原 %s" % [r1, r2, r_ms, r3_banner, r3_line, r3, r4, r5, "是" if e5 == "" else e5])
	ntot += 1
	npass += 1 if r1 and r2 and r3 and r4 and r5 and e5 == "" else 0
	# ---- 时长按真实时间：熄火 4 秒
	await _place(m, c, 60.0)
	_apply(c, "stall", [0])
	var ms0 := Time.get_ticks_msec()
	while c.cur_id != "" and Time.get_ticks_msec() - ms0 < 7000:
		await m.get_tree().physics_frame
	var el := float(Time.get_ticks_msec() - ms0) / 1000.0
	var rt_ok := c.cur_id == "" and not car.cx_no_thr and el > 3.9 and el < 4.6
	_extra("realtime", rt_ok, "熄火（4 秒）按真实时间 %.2f 秒后结束，油门恢复 %s" % [el, not car.cx_no_thr])
	ntot += 1
	npass += 1 if rt_ok else 0
	# ---- 画面效果自然到期、还在 0.4 秒淡出时（到期后 1 帧）上新的画面效果：旧效果的环境参数全部复位，换天气也不会再冒出来
	var vr_bad := ""
	var vr_fade := 0
	for vp in [["fog", "flip"], ["ice", "night"], ["gray", "fog"], ["night", "tunnel"]]:
		var a_id := String(vp[0])
		var b_id := String(vp[1])
		await _place(m, c, 60.0)
		_apply(c, a_id, [0], {"dur": 1})
		var vt0 := Time.get_ticks_msec()
		while c.cur_id != "" and Time.get_ticks_msec() - vt0 < 3000:
			await m.get_tree().physics_frame
		await _frames(m, 1)
		if c._view_id == a_id and not c._view_on:
			vr_fade += 1
		_apply(c, b_id, [0])
		await _frames(m, 2)
		w.set_weather(int(Save.weather[int(m.loaded_map)]))
		await _frames(m, 1)
		var left := _view_left(w, a_id)
		if c.cur_id != b_id or left != "":
			vr_bad += "%s→%s：%s；" % [a_id, b_id, left if left != "" else "新效果没生效"]
	c.clear_all()
	await _frames(m, 4)
	var vr_n := _neutral(m, c)
	var vr_ok := vr_bad == "" and vr_fade == 4 and vr_n == ""
	_extra("view_handover", vr_ok, "到期淡出中（%d/4 次确实在淡出）上新的画面效果：%s；clear_all 还原 %s" % [vr_fade, "旧效果全部复位、换天气也没冒出来" if vr_bad == "" else vr_bad, "是" if vr_n == "" else vr_n])
	ntot += 1
	npass += 1 if vr_ok else 0
	# ---- 包里的时长不能超过表里的
	await _place(m, c, 60.0)
	_apply(c, "fog", [0], {"dur": 999})
	var dc_tab := float(ChaosTable.find("fog")["dur"])
	var dc_ok := absf(c.cur_dur - dc_tab) < 0.001
	_extra("dur_cap", dc_ok, "包里 999 秒 → 实际 %.0f 秒（表里 %.0f）" % [c.cur_dur, dc_tab])
	c.clear_all()
	await _frames(m, 4)
	ntot += 1
	npass += 1 if dc_ok else 0
	# ---- 效果中途 clear_all（结算 / 回大厅）：全部还原
	var mid := ""
	for mid_id in ["rocket", "fog", "giant", "freeze", "reverse_steer", "rainbow", "topdown", "ghost_all"]:
		await _place(m, c, 60.0)
		_apply(c, String(mid_id), [0, 1])
		await _sec(m, 0.5)
		c.clear_all()
		await _frames(m, 4)
		var en := _neutral(m, c)
		if en != "":
			mid += "%s：%s；" % [String(mid_id), en]
	_extra("clear_all", mid == "", "8 个效果中途 clear_all 后全部还原" if mid == "" else mid)
	ntot += 1
	npass += 1 if mid == "" else 0
	# ---- 反作弊约束：车表（内存影子）、游戏速度、全局重力都没动过
	var mem := Guard.check_memory()
	var g := float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))
	var ac_ok := mem == "" and is_equal_approx(Engine.time_scale, 1.0) and is_equal_approx(g, 9.8)
	_extra("anticheat", ac_ok, "内存影子 %s，time_scale %.2f，全局重力 %.1f" % ["一致" if mem == "" else "对不上：" + mem, Engine.time_scale, g])
	ntot += 1
	npass += 1 if ac_ok else 0
	c.test_pups = {}
	c.test_recs = {}
	fake.queue_free()
	_fake = null
	c.clear_all()
	_inputs(car, 0.0, 0.0, 0.0, false)
	test_fails = ntot - npass
	print("[CHAOS] 汇总：%d / %d 项通过（表 + 赛道摆放 ×2 + 104 个效果 + 内部效果 ×2 + 6 项）— CHAOSTEST %s fails=%d" % [npass, ntot, "PASS" if test_fails == 0 else "FAIL", test_fails])

static func _extra(id: String, ok: bool, msg: String) -> void:
	print("[CHAOS] %s %s %s" % [id, "PASS" if ok else "FAIL", msg])

# 一个效果：放车、加效果、量。返回 "" = 通过，否则失败原因；说明写进 _msg
static func _case(m, c: Chaos, id: String, shots: String) -> String:
	var car: Car = m.car
	var top := float(car.info.get("top", 368.0))
	var w: World = m.world
	var tr: Track = w.track
	_msg = ""
	match id:
		"slow50":
			await _place(m, c, 60.0)
			var a: Dictionary = await _run(m, 2.0, 1.0, 0.0, 0.0, false, true)
			await _place(m, c, 60.0)
			var v0 := car.kmh
			_apply(c, id, [0])
			var b: Dictionary = await _run(m, 2.0, 1.0, 0.0, 0.0, false, true)
			await _place(m, c, top * 0.5 - 10.0)
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 3.0, 1.0, 0.0, 0.0, false, true)
			var da := float(a["vend"]) - 60.0
			var db := float(b["vend"]) - v0
			_msg = "60 km/h 起全油门 2 秒 %+.0f km/h（平时 %+.0f）；从 %.0f 全油门 3 秒最高 %.0f km/h（极速 ×0.5 = %.0f）" % [db, da, top * 0.5 - 10.0, float(r["vmax"]), top * 0.5]
			if not (db < da * 0.65 and float(r["vmax"]) < top * 0.5 * 1.08 + 2.0):
				return "速度没被压住"
		"rocket":
			await _place(m, c, top, 10.0)
			_apply(c, id, [0])
			var vmax := 0.0
			var low := 99.0
			var moves := 0
			var got_nan := false
			var air := 0.0
			var imp0 := car.wall_impacts
			for i in 480:
				_inputs(car, 1.0, 0.0, _steer_to_track(m), false)
				await m.get_tree().physics_frame
				var p := car.global_position
				if not p.is_finite() or not car.linear_velocity.is_finite():
					got_nan = true
					break
				tr.query(p, car.hint)
				low = minf(low, p.y - tr.q_y)
				vmax = maxf(vmax, car.kmh)
				if car.grounded < 2:
					air += 1.0 / 120.0
				# 直道不够长（4 秒要跑 700 多米）：快到头就挪回直道起点，车速、横偏不变（跑步机）；速度沿坡度给，不然下坡路段会飞出去
				if fposmod(tr.q_s - _s0, tr.length) > _slen - 80.0:
					var ql := clampf(tr.q_lat, -3.0, 3.0)
					var q := tr.point(_s0 + 10.0, ql)
					tr.query(q, -1)
					var yaw := atan2(tr.q_dir.y, tr.q_dir.x)
					car.teleport(Vector3(q.x, _gy(car, q) + 0.1, q.z), yaw, dir3(tr, _s0 + 10.0, ql) * car.speed)
					moves += 1
			await _frames(m, 2)
			var fl: bool = c._flames.visible
			await _shot(m, shots, id)
			_msg = "从原极速 %.0f km/h 起 4 秒最高 %.0f km/h（要 > 2 倍 %.0f；从 0 起约 6 秒），离路面最低 %.2f m，没着地 %.2f 秒，撞墙 %d 次，连续碰撞检测 %s，尾焰 %s，跑步机挪回 %d 次" % [
				top, vmax, top * 2.0, low, air, car.wall_impacts - imp0, car.continuous_cd, fl, moves]
			if got_nan:
				return "出现 NaN"
			if not (vmax > top * 2.0 and low > -0.6 and car.continuous_cd and fl):
				return "没达到"
		"turbo_all", "last_boost":
			await _place(m, c, top - 5.0)
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 2.0, 1.0, 0.0, 0.0, false, true)
			_msg = "从 %.0f 全油门 2 秒到 %.0f km/h（平时最多 %.0f）" % [top - 5.0, float(r["vend"]), top]
			if float(r["vend"]) < top + 15.0:
				return "没超过原极速"
		"shield_all":
			await _place(m, c, 60.0)
			_apply(c, id, [0])
			await _frames(m, 2)
			var s0 := car.shield_t
			var bits := car.fx_bits()
			var took := car.item_hit("pulse", 1.0)
			_msg = "护盾 %.1f 秒，效果位 %d，挡下冲击波 %s" % [s0, bits, not took]
			if not (s0 > 7.0 and (bits & 2) != 0 and not took and car.shield_t <= 0.0):
				return "护盾不对"
		"leader_slow":
			await _place(m, c, top * 0.7 - 15.0)
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 3.0, 1.0, 0.0, 0.0, false, true)
			_msg = "极速倍率 %.2f，从 %.0f 全油门 3 秒最高 %.0f km/h（极速 ×0.7 = %.0f）" % [car.cx_top, top * 0.7 - 15.0, float(r["vmax"]), top * 0.7]
			if not (absf(car.cx_top - 0.7) < 0.001 and float(r["vmax"]) < top * 0.7 * 1.08 + 2.0):
				return "速度没被压住"
		"random_speed":
			await _place(m, c, 60.0)
			_apply(c, id, [0])
			var seen: Array = []
			var in_rng := true
			for i in 4 * 120 + 40:
				_inputs(car, 0.5, 0.0, _steer_to_track(m), false)
				await m.get_tree().physics_frame
				if i < 3:
					continue
				var k := snappedf(car.cx_top, 0.0001)
				if k < 0.4999 or k > 1.8001:
					in_rng = false
				if not seen.has(k):
					seen.append(k)
			_msg = "4.3 秒里极速倍率出现过 %d 个值 %s" % [seen.size(), str(seen)]
			if not (in_rng and seen.size() >= 2):
				return "没有每 2 秒换 / 超出 0.5–1.8"
		"stall":
			await _place(m, c, 100.0)
			var v0 := car.kmh
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 1.5, 1.0, 0.0, 0.0, false, true)
			_msg = "全油门 1.5 秒：%.0f → %.0f km/h" % [v0, float(r["vend"])]
			if float(r["vend"]) > v0 - 3.0:
				return "油门还有用"
		"stuck_throttle":
			await _place(m, c, 60.0)
			var v0 := car.kmh
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 1.5, 0.0, 0.0, 0.0, false, true)
			var r2: Dictionary = await _run(m, 1.0, 0.0, 1.0, 0.0, false, true)
			_msg = "不踩油门 1.5 秒：%.0f → %.0f km/h；再踩刹车 1 秒 → %.0f" % [v0, float(r["vend"]), float(r2["vend"])]
			if not (float(r["vend"]) > v0 + 25.0 and float(r2["vend"]) < float(r["vend"]) - 20.0):
				return "油门没卡死 / 刹车不灵"
		"no_brake":
			await _place(m, c, 120.0)
			var v0 := car.kmh
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 1.5, 0.0, 1.0, 0.0, false, true)
			await _place(m, c, 0.0)
			_apply(c, id, [0])
			await _run(m, 1.5, 0.0, 1.0, 0.0)
			var rev := car.reverse or car.linear_velocity.dot(car.global_transform.basis.x) < -1.0
			_msg = "踩死刹车 1.5 秒：%.0f → %.0f km/h（平时约 30）；停着踩刹车倒车 %s" % [v0, float(r["vend"]), rev]
			if not (float(r["vend"]) > v0 - 25.0 and not rev):
				return "刹车 / 倒车还有用"
		"pedal_swap":
			await _place(m, c, 60.0)
			var v0 := car.kmh
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 1.5, 0.0, 1.0, 0.0, false, true)
			var r2: Dictionary = await _run(m, 1.0, 1.0, 0.0, 0.0, false, true)
			_msg = "踩刹车 1.5 秒：%.0f → %.0f km/h（加速）；踩油门 1 秒 → %.0f（减速）" % [v0, float(r["vend"]), float(r2["vend"])]
			if not (float(r["vend"]) > v0 + 25.0 and float(r2["vend"]) < float(r["vend"]) - 20.0):
				return "没互换"
		"nitro_rain":
			await _place(m, c, 60.0)
			var n0 := int(c.stat["nitro"])
			_apply(c, id, [0])
			await _frames(m, 3)
			var nt := car.nitro_t
			var bits := car.fx_bits()
			await _run(m, 3.3, 0.5, 0.0, 0.0, false, true)
			var n := int(c.stat["nitro"]) - n0
			_msg = "生效就来氮气 %.2f 秒（效果位 %d），3.3 秒内共 %d 次" % [nt, bits, n]
			if not (nt > 0.8 and (bits & 1) != 0 and n >= 2):
				return "氮气没按时来"
		"reverse_steer":
			await _place(m, c, 80.0)
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 0.6, 0.3, 0.0, 1.0)
			_msg = "按右满舵 0.6 秒，车头转了 %+.1f°（右为正）" % rad_to_deg(float(r["yaw"]))
			if rad_to_deg(float(r["yaw"])) > -5.0:
				return "方向没反"
		"heavy_steer", "twitchy":
			if _sbase < 0.0:
				await _place(m, c, 80.0)
				_sbase = await _probe(m)
			await _place(m, c, 80.0)
			_apply(c, id, [0])
			var s1: float = await _probe(m)
			_msg = "满舵 10 帧后方向 %.2f（平时 %.2f）" % [s1, _sbase]
			if id == "heavy_steer" and not (s1 < _sbase * 0.6):
				return "转向没变慢"
			if id == "twitchy" and not (s1 > _sbase * 1.6):
				return "转向没变快"
		"ice":
			await _place(m, c, 80.0, 20.0, -5.0)
			var a: Dictionary = await _run(m, 1.2, 1.0, 0.0, 1.0)
			await _place(m, c, 80.0, 20.0, -5.0)
			_apply(c, id, [0])
			var b: Dictionary = await _run(m, 1.2, 1.0, 0.0, 1.0)
			var iv: Variant = (w.mats["Road"] as ShaderMaterial).get_shader_parameter("ice")
			var ice_k := float(iv) if iv != null else 0.0
			await _shot(m, shots, id)
			_msg = "80 km/h 满舵 1.2 秒最大侧滑 %.1f°（平时 %.1f°），车头转过 %.0f°（平时 %.0f°），路面冰 %.2f" % [float(b["bmax"]), float(a["bmax"]), rad_to_deg(float(b["yaw"])), rad_to_deg(float(a["yaw"])), ice_k]
			if not (float(b["bmax"]) > maxf(float(a["bmax"]) * 3.0, 5.0) and ice_k > 0.9):
				return "侧滑没变大 / 路面没泛白"
		"glue":
			await _place(m, c, 100.0, 20.0, 5.0)
			await _run(m, 0.35, 1.0, 0.0, -1.0, true)
			var base_drift := car.drift_on
			await _place(m, c, 100.0, 20.0, 5.0)
			_apply(c, id, [0])
			var drift := false
			for i in 60:
				_inputs(car, 1.0, 0.0, -1.0, true)
				await m.get_tree().physics_frame
				drift = drift or car.drift_on or car.sim_free
			_msg = "100 km/h 手刹 + 满舵 0.5 秒：进漂移 %s（平时 %s），侧向抓地 ×%.1f" % [drift, base_drift, car.cx_grip_lat]
			if drift or not base_drift or absf(car.cx_grip_lat - 2.0) > 0.001:
				return "还能漂移"
		"drift_king":
			await _place(m, c, 110.0, 20.0, 6.0)
			var a: float = await _drift_charge(m)
			await _place(m, c, 110.0, 20.0, 6.0)
			_apply(c, id, [0])
			var b: float = await _drift_charge(m)
			_msg = "同样漂 0.9 秒攒的加速 %.2f 秒（平时 %.2f 秒）" % [b, a]
			if not (a > 0.05 and b > a * 1.5):
				return "集气没变快"
		"drunk":
			await _place(m, c, 80.0)
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 1.8, 0.4, 0.0, 0.0)
			await _shot(m, shots, id)
			_msg = "不打方向 1.8 秒：方向在 %.2f … %.2f 之间摆（±0.35 正弦），画面侧倾最大 %.3f" % [float(r["smin"]), float(r["smax"]), float(r["roll"])]
			if not (float(r["smax"]) > 0.2 and float(r["smin"]) < -0.2 and float(r["roll"]) > 0.03):
				return "没摆 / 画面没晃"
		"wobble":
			await _place(m, c, 80.0)
			var k0 := int(c.stat["kick"])
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 3.3, 0.4, 0.0, 0.0)
			var kicks := int(c.stat["kick"]) - k0
			_msg = "3.3 秒横推 %d 次，最大侧滑 %.1f°" % [kicks, float(r["bmax"])]
			if not (kicks >= 2 and float(r["bmax"]) > 2.0):
				return "没横推"
		"spin":
			await _place(m, c, 80.0)
			var v0 := car.kmh
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 2.4, 0.0, 0.0, 0.0)
			_msg = "2.4 秒车头转过 %.0f°，车速 %.0f → %.0f km/h" % [rad_to_deg(float(r["turn"])), v0, float(r["vend"])]
			if not (rad_to_deg(float(r["turn"])) > 360.0 and float(r["vend"]) < v0 * 0.85):
				return "没转起来"
		"lightning":
			await _place(m, c, 100.0)
			var v0 := car.speed
			_apply(c, id, [0])
			await _frames(m, 3)
			var v1 := car.speed
			var stun := car.stun_t
			var fl: float = c._flash
			await _place(m, c, 100.0)
			car.use_shield()
			var v2 := car.speed
			_apply(c, id, [0])
			await _frames(m, 3)
			var blocked := car.speed > v2 * 0.93 and car.shield_t <= 0.0
			_msg = "车速 ×%.2f，失速 %.2f 秒，白闪 %.2f；有护盾时挡下 %s" % [v1 / maxf(v0, 0.1), stun, fl, blocked]
			if not (v1 < v0 * 0.75 and stun > 0.3 and fl > 0.1 and blocked):
				return "雷击不对"
		"launch", "launch_all":
			await _place(m, c, 60.0)
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 2.0, 0.0, 0.0, 0.0)
			await _land(m, 4.0)
			var need := 5.0 if id == "launch" else 2.5
			_msg = "腾空 %.2f 秒，最高离地 %.1f m" % [float(r["air"]), float(r["hmax"])]
			if not (float(r["air"]) > 0.6 and float(r["hmax"]) > need):
				return "没飞起来"
		"freeze":
			await _place(m, c, 100.0)
			_apply(c, id, [0])
			await _frames(m, 3)
			var p0 := car.global_position
			var r: Dictionary = await _run(m, 1.0, 1.0, 0.0, 1.0)
			var moved := car.global_position.distance_to(p0)
			var ice_on: bool = c._ice.visible
			await _shot(m, shots, id + "_self")
			c.cur_end = Time.get_ticks_msec()
			await _frames(m, 3)
			var r2: Dictionary = await _run(m, 1.0, 1.0, 0.0, 0.0, false, true)
			# 冰冻别人：冰块跟着那辆傀儡
			_apply(c, id, [1])
			await _frames(m, 3)
			await _visual_frame(m)
			var on_fake: bool = c._ice.visible and c._ice.global_position.distance_to(_fake.global_position) < 2.0 and not car.cx_frozen
			await _shot(m, shots, id)
			_msg = "1 秒内（全油门满舵）挪了 %.3f m、最高 %.1f km/h，冰块 %s；到时后 1 秒开到 %.0f km/h；冰冻别人时冰块套在那辆傀儡上 %s" % [moved, float(r["vmax"]), ice_on, float(r2["vend"]), on_fake]
			if not (moved < 0.05 and float(r["vmax"]) < 1.0 and ice_on and float(r2["vend"]) > 8.0 and on_fake):
				return "没冻住 / 解冻后不能开 / 冰块不对"
		"ghost_all":
			await _place(m, c, 40.0)
			_fake_near(m)
			_apply(c, id, [0, 1])
			await _frames(m, 3)
			var smp := {"rec": {"fx": 0, "steer": 0.0, "flags": 0}, "pos": _fake.global_position, "basis": _fake.global_transform.basis, "vel": Vector3.ZERO, "tele": false}
			_fake.apply(smp, 1.0 / 120.0, true)
			var a_car := _alpha(car.vis)
			var a_fake := _alpha(_fake.vis)
			var col_off := not _fake.collide and _fake.box.collision_layer == 0
			await _shot(m, shots, id)
			c.cur_end = Time.get_ticks_msec()
			await _frames(m, 3)
			_fake.apply(smp, 1.0 / 120.0, true)
			var col_on := _fake.collide and _fake.box.collision_layer == Puppet.LAYER
			_fake.box.global_position = Vector3(0, -3000, 0)
			_msg = "自己半透明 %.2f、傀儡半透明 %.2f，傀儡碰撞盒关掉 %s；结束后碰撞恢复 %s" % [a_car, a_fake, col_off, col_on]
			if not (a_car > 0.3 and a_fake > 0.3 and col_off and col_on):
				return "不是幽灵"
		"moon", "heavy":
			await _place(m, c, 60.0)
			var a: float = await _hop(m)
			await _place(m, c, 60.0)
			_apply(c, id, [0])
			await _frames(m, 2)
			var b: float = await _hop(m)
			var gs := car.gravity_scale
			_msg = "向上 6 m/s 滞空 %.2f 秒（平时 %.2f 秒），这辆车的重力倍率 %.1f（全局重力不动）" % [b, a, gs]
			if id == "moon" and not (b > a * 2.2 and absf(gs - 0.3) < 0.001):
				return "滞空没变长"
			if id == "heavy" and not (b < a * 0.7 and absf(gs - 2.2) < 0.001):
				return "滞空没变短"
		"pogo":
			await _place(m, c, 60.0)
			var b0 := int(c.stat["bounce"])
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 2.7, 0.4, 0.0, 0.0, false, true)
			var n := int(c.stat["bounce"]) - b0
			_msg = "2.7 秒自动弹起 %d 次，最高离地 %.2f m" % [n, float(r["hmax"])]
			if not (n >= 2 and float(r["hmax"]) > 0.6):
				return "没弹"
		"jump":
			await _place(m, c, 60.0)
			var j0 := int(c.stat["jump"])
			_apply(c, id, [0])
			# 着地才跳（设计如此）：放车后车先落下、悬挂稳住，连续 3 帧四轮里至少两轮着地再按（最多等 1 秒）
			var gnd := 0
			for gi in 120:
				await m.get_tree().physics_frame
				gnd = gnd + 1 if car.grounded >= 2 else 0
				if gnd >= 3:
					break
			var k1 := c.jump_key()
			var n0 := int(c.stat["jump"]) - j0
			var r: Dictionary = await _run(m, 0.6, 0.4, 0.0, 0.0, false, true)
			var k2 := c.jump_key()
			var n1 := int(c.stat["jump"]) - j0
			await _land(m, 3.0)
			await _sec(m, 1.6)
			c.jump_key()
			var n2 := int(c.stat["jump"]) - j0
			var hs: Dictionary = c.hud_state()
			_msg = "道具键归跳跃 %s / %s，第一下就跳 %s，跳起 %.2f m，冷却中不跳（%d 次），1.5 秒后再跳（共 %d 次），HUD 道具键显示跳 %s" % [k1, k2, n0 == 1, float(r["hmax"]), n1, n2, bool(hs["jump"])]
			if not (k1 and k2 and n0 == 1 and n1 == 1 and n2 == 2 and float(r["hmax"]) > 1.2 and bool(hs["jump"])):
				return "跳不对"
		"stop":
			await _place(m, c, 120.0)
			var v0 := car.kmh
			_apply(c, id, [0])
			await _frames(m, 3)
			var v1 := car.kmh
			await _run(m, 1.0, 0.0, 0.0, 0.0)
			var upy := car.global_transform.basis.y.y
			_msg = "车速 %.0f → %.0f km/h（×0.1），1 秒后车身竖直 %.2f" % [v0, v1, upy]
			if not (v1 < v0 * 0.15 and upy > 0.9):
				return "没急刹 / 翻了"
		"kick":
			await _place(m, c, 60.0)
			var v0 := car.kmh
			_apply(c, id, [0])
			await _frames(m, 3)
			var v1 := car.kmh
			await _place(m, c, top * 1.2)
			_apply(c, id, [0])
			await _frames(m, 3)
			var v2 := car.kmh
			_msg = "%.0f → %.0f km/h（+90）；从 %.0f 弹射到 %.0f（上限原极速 ×1.3 = %.0f）" % [v0, v1, top * 1.2, v2, top * 1.3]
			if not (v1 > v0 + 70.0 and v2 < top * 1.3 + 3.0 and v2 > top * 1.3 - 15.0):
				return "弹射不对"
		"shockwave":
			await _place(m, c, 40.0)
			var rt := car.global_transform.basis.z
			rt = Vector3(rt.x, 0.0, rt.z).normalized()
			_fake.global_position = car.global_position - rt * 8.0
			var v0 := car.linear_velocity
			_apply(c, id, [0], {"c": 1})
			await _frames(m, 2)
			var dv := car.linear_velocity - v0
			await _land(m, 3.0)
			await _place(m, c, 40.0)
			rt = car.global_transform.basis.z
			rt = Vector3(rt.x, 0.0, rt.z).normalized()
			_fake.global_position = car.global_position - rt * 40.0
			var v2 := car.linear_velocity
			_apply(c, id, [0], {"c": 1})
			await _frames(m, 2)
			var far := (car.linear_velocity - v2).length()
			_msg = "中心在 8 米外：横推 %.1f m/s、向上 %.1f m/s；中心在 40 米外：%.1f m/s" % [dv.dot(rt), dv.y, far]
			if not (dv.dot(rt) > 6.0 and dv.y > 2.5 and far < 2.0):
				return "冲击波不对"
		"magnet":
			await _place(m, c, 60.0)
			var a: Dictionary = await _run(m, 1.5, 0.3, 0.0, 0.0)
			await _place(m, c, 60.0)
			var fw := car.global_transform.basis.x
			fw = Vector3(fw.x, 0.0, fw.z).normalized()
			var rt := car.global_transform.basis.z
			rt = Vector3(rt.x, 0.0, rt.z).normalized()
			_fake.global_position = car.global_position + fw * 20.0 - rt * 15.0
			_apply(c, id, [0], {"c": 1})
			var b: Dictionary = await _run(m, 1.5, 0.3, 0.0, 0.0)
			var pulled := (float(b["lat1"]) - float(b["lat0"])) - (float(a["lat1"]) - float(a["lat0"]))
			_msg = "1.5 秒被吸向中心那辆车 %.1f m（30 米内 4 m/s²）" % -pulled
			if not (pulled < -1.0):
				return "没被吸"
		"tp_back", "tp_fwd":
			# 规格14 §1.11：从自己的进度换成的样条位置沿赛道挪 dist 米（不跨门 0），按新位置重算门的状态
			var sc: Score = m.score
			await _place(m, c, 100.0, 200.0 if id == "tp_back" else 100.0)
			await _frames(m, 3)
			var s0 := _race_s(m)
			var v0 := car.kmh
			var want := -80.0 if id == "tp_back" else 60.0
			# 离门 0 不到 30 米时挪不过去（往前最远门 0 前 30 米，往后最远门 0 后 30 米）
			if sc.race.on:
				var cp0 := sc.race.cp
				var u0 := cp0.u_of(s0)
				want = clampf(u0 + want, minf(u0, 30.0), maxf(u0, cp0.L - 30.0)) - u0
			_apply(c, id, [0])
			await _frames(m, 3)
			tr.query(car.global_position, -1)
			var moved := tr.ds(tr.q_s, s0)
			var lat := tr.q_lat
			var vk := 0.5 if id == "tp_back" else 1.0
			var gate_ok := not sc.race.on or (sc.race.started and sc.race.last == sc.race.cp.gate_at_u(sc.race.cp.u_of(tr.q_s)))
			_msg = "沿赛道 %+.1f m（要 %+.0f），车速 %.0f → %.0f km/h（留 %d%%），横偏 %.1f m（放到中线），门的状态对 %s" % [moved, want, v0, car.kmh, int(vk * 100.0), lat, gate_ok]
			if not (absf(moved - want) < 6.0 and absf(car.kmh - v0 * vk) < 10.0 and absf(lat) < 1.0 and gate_ok):
				return "位置 / 车速 / 门的状态不对"
			if id == "tp_fwd" and sc.race.on:
				# 不跨门 0：车放在门 0 前 50 米，往前最远挪到门 0 前 30 米，圈数不变、下一个门还是门 0。
				# 挪车从“进度换成的样条位置”算（§1.11）；§1.5 反推 b_ref 的分母按 0.05 托底，段尾的进度最多 R_k + 0.95 × seg_k，
				# v2.14 正式数据只有两个门、最后一段很长，进度换成的位置可能在门 0 前 50 米之外（UE 的 race 测试同样按 0.95 算）
				var g0 := sc.race.cp.gs[0]
				var q := tr.point(g0 - 50.0, 0.0)
				var yaw := tr.yaw_s(g0 - 50.0)
				car.teleport(Vector3(q.x, _gy(car, q) + 0.1, q.z), yaw, Vector3(cos(yaw), 0.0, sin(yaw)) * (60.0 / 3.6))
				_race_sync(m, g0 - 50.0)
				var lap0 := sc.lap
				await _frames(m, 3)
				var s2 := _race_s(m)
				_apply(c, id, [0])
				await _frames(m, 3)
				tr.query(car.global_position, -1)
				var d2 := tr.ds(tr.q_s, s2)
				var to_g0 := tr.ds(g0, s2)
				var want2 := clampf(to_g0 - RaceGates.EDGE_M, 0.0, 60.0)
				var lap_ok := sc.lap == lap0 and sc.race.next == 0
				_msg += "；进度换成的位置离门 0 还有 %.0f 米时往前 %.1f m（要 %.1f，最远门 0 前 30 米，停在门 0 前 %.1f 米），圈数不变、下一个门还是门 0 %s" % [to_g0, d2, want2, tr.ds(g0, tr.q_s), lap_ok]
				if not (absf(d2 - want2) < 5.0 and tr.ds(g0, tr.q_s) > RaceGates.EDGE_M - 5.0 and lap_ok):
					return "过了门 0 前 30 米"
		"swap":
			# 两人都在第 1 圈、离起终点线远的地方（线前后 SWAP_LINE_M 米内会取消）
			var sc: Score = m.score
			sc.reset()
			sc.laps_total = 3
			var L := tr.length
			var s_a := L * 0.30
			var s_b := s_a + 110.0
			# 1) 同一圈、都没冲线：换到对方的实际位置（横偏 2 米）和车速（比极速慢，不用收车速），接过对方的比赛状态（规格14 §1.11）
			await _place(m, c, 80.0, s_a - _s0)
			var od := _prog_at(m, s_b, sc.lap)
			var rec_b := _rec_at(tr, s_b, 30.0, sc.lap, od, false)
			c.test_recs = {1: rec_b}
			_apply(c, id, [0, 1], {"a": 0, "b": 1})
			await _frames(m, 3)
			var p1 := sc.progress_m(tr)
			var at := car.global_position.distance_to(rec_b["pos"])
			tr.query(car.global_position, -1)
			var lat := tr.q_lat
			var v1 := car.kmh
			# 进度：有门时最后过的门 = 对方进度按 R_k 算出来的门，进度接着对方的进度（规格14 §1.5；WARP_KEEP_PROGRESS 为假时是最初的写法：R_k）
			var p_want := od
			if sc.race.on:
				var g := sc.race.cp.seg_of(od - float(sc.lap - 1) * sc.race.cp.route_m)
				p_want = od if RaceGates.WARP_KEEP_PROGRESS else float(sc.lap - 1) * sc.race.cp.route_m + sc.race.cp.R[g]
				lat = 0.0 if sc.race.last == g else 99.0
			var ok1 := absf(p1 - p_want) < 6.0 and at < 2.5 and absf(v1 - 108.0) < 10.0 and absf(lat) < 3.0 and not car.cx_bleed
			# 2) 对方已经到下一圈、3) 对方已冲线：取消，原地不动，横幅“交换取消”
			var cancels := 0
			for k2 in 2:
				await _place(m, c, 80.0, s_a - _s0)
				var p0 := sc.progress_m(tr)
				var olap := sc.lap + 1 if k2 == 0 else sc.laps_total
				var odist := _prog_at(m, s_b, olap) if k2 == 0 else float(sc.laps_total) * sc.route_len(tr)
				c.test_recs = {1: _rec_at(tr, s_b, 30.0, olap, odist, k2 == 1)}
				var n0 := int(c.stat["swap_cancel"])
				_apply(c, id, [0, 1], {"a": 0, "b": 1})
				await _frames(m, 3)
				if int(c.stat["swap_cancel"]) == n0 + 1 and absf(sc.progress_m(tr) - p0) < 10.0 and c.banner.ends_with("交换取消"):
					cancels += 1
			# 4) 对方比自己的极速还快：换过去后收车速（cx_bleed）
			await _place(m, c, 80.0, s_a - _s0)
			c.test_recs = {1: _rec_at(tr, s_b, top / 3.6 * 1.3, sc.lap, _prog_at(m, s_b, sc.lap), false)}
			_apply(c, id, [0, 1], {"a": 0, "b": 1})
			await _frames(m, 2)
			var bl := car.cx_bleed
			c.test_recs = {}
			_msg = "同一圈：换到对方位置（差 %.2f m）进度 %.1f m（要 %.1f，对方 %.1f），车速 %.0f km/h（对方 108），门的状态对 %s；对方下一圈 / 已冲线时取消 %d/2；对方比极速快时收车速 %s" % [at, p1, p_want, od, v1, lat < 3.0, cancels, bl]
			if not (ok1 and cancels == 2 and bl):
				return "没换过去 / 该取消的没取消 / 没收车速"
		"fisheye":
			# 表里：水平视野 = 当前基础（Cam 按车速算的，随车速变）+ add_deg，最多 max_h。约 60 和 200 km/h 各量一次：
			# 两次都要等于“Cam 这一帧自己的值 + add_deg（封顶）”，而且快的那次基础视野要明显更大（跟着车速走）
			var cm: Camera3D = m.cam
			var fp: Dictionary = ChaosTable.find(id)["p"]
			var add_h := float(fp.get("add_deg", 35.0))
			var max_h := float(fp.get("max_h", 150.0))
			var got: Array = []
			var fish_ok := true
			for k0 in [60.0, 200.0]:
				await _place(m, c, float(k0))
				_apply(c, id, [0])
				await _run(m, 1.2, 1.0, 0.0, 0.0, false, true)
				if float(k0) < 100.0:
					await _shot(m, shots, id)
				var b_h := _hdeg(cm, c._fov_in)
				var o_h := _hdeg(cm, cm.fov)
				var w_h := minf(b_h + add_h, maxf(max_h, b_h))
				fish_ok = fish_ok and c._fov_mod and absf(o_h - w_h) < 1.0
				got.append([car.kmh, b_h, o_h, w_h])
			var g0: Array = got[0]
			var g1: Array = got[1]
			fish_ok = fish_ok and float(g1[1]) > float(g0[1]) + 3.0
			_msg = "水平视野（宽高比 %.2f）：%.0f km/h 时平时 %.0f° → 鱼眼 %.0f°（要 %.0f°）；%.0f km/h 时平时 %.0f° → %.0f°（要 %.0f°，最多 %.0f°）" % [
				view_aspect(cm), float(g0[0]), float(g0[1]), float(g0[2]), float(g0[3]), float(g1[0]), float(g1[1]), float(g1[2]), float(g1[3]), max_h]
			if not fish_ok:
				return "视野没按当前基础加 / 没跟车速走"
		"flip", "mirror", "fog", "night", "tunnel", "topdown", "gray":
			await _place(m, c, 60.0)
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 0.7, 0.3, 0.0, 0.0, false, true)
			await _shot(m, shots, id)
			var ok := false
			match id:
				"flip":
					ok = float(r["camup"]) < -0.5
					_msg = "镜头朝上方向 y 最低 %.2f（画面上下颠倒）" % float(r["camup"])
				"mirror":
					var fx_on: bool = c._mirror.visible
					ok = fx_on and float(c._mmat.get_shader_parameter("flip_x")) > 0.5
					_msg = "左右镜像着色器开着 %s" % fx_on
				"fog":
					ok = absf(w.env.fog_density - log(10.0) / 35.0) < 0.006 and w.env.fog_sky_affect > 0.95
					_msg = "雾密度 %.4f（35 米处 90%% 是雾）、天空被雾盖住 %.2f" % [w.env.fog_density, w.env.fog_sky_affect]
				"night":
					var want := 0.92 * float(w.wx["energy"]) * 0.1
					ok = absf(w.sun.light_energy - want) < 0.01 and car.head_l != null and car.head_l.visible
					_msg = "太阳 %.3f（10%% = %.3f），环境光 %.2f，车灯 %s" % [w.sun.light_energy, want, w.env.ambient_light_energy, car.head_l.visible]
				"tunnel":
					ok = c._over.visible and absf(c._o_tunnel - 0.28) < 0.01
					_msg = "只留中间半径 %.2f × 屏幕高的圆" % c._o_tunnel
				"topdown":
					ok = float(r["camh"]) > 28.0 and (m.cam as Camera3D).global_transform.basis.z.y > 0.9
					_msg = "镜头在车上方 %.1f m、朝下看" % float(r["camh"])
				"gray":
					ok = w.env.adjustment_enabled and w.env.adjustment_saturation < 0.05 and c._over.visible and c._o_grain > 0.1
					_msg = "饱和度 %.2f，颗粒 %.2f" % [w.env.adjustment_saturation, c._o_grain]
			if not ok:
				return "画面没变"
		"quake":
			await _place(m, c, 60.0)
			var q0 := int(c.stat["quake"])
			_apply(c, id, [0])
			var r: Dictionary = await _run(m, 1.8, 0.4, 0.0, 0.0, false, true)
			await _shot(m, shots, id)
			var n := int(c.stat["quake"]) - q0
			_msg = "画面侧倾最大 %.3f，1.8 秒车身被顶起 %d 次" % [float(r["roll"]), n]
			if not (float(r["roll"]) > 0.02 and n >= 2):
				return "没震"
		"invisible":
			await _place(m, c, 40.0)
			_fake_near(m)
			_apply(c, id, [0])
			await _frames(m, 3)
			var a_self := _alpha(car.vis)
			await _shot(m, shots, id + "_self")
			_apply(c, id, [1])
			await _frames(m, 3)
			var gone := not _fake.vis.visible and _fake.visible
			await _shot(m, shots, id)
			_msg = "自己看自己半透明 %.2f；别人画面里看不见那辆车 %s（名牌照常：傀儡节点仍可见）" % [a_self, gone]
			if not (a_self > 0.5 and gone):
				return "隐身不对"
		"giant", "tiny":
			await _place(m, c, 40.0)
			_fake_near(m)
			var want := 2.5 if id == "giant" else 0.45
			_apply(c, id, [0, 1])
			await _frames(m, 3)
			await _visual_frame(m)
			var s_self := car.vis.global_transform.basis.x.length()
			var s_fake := _fake.vis.scale.x
			var box_ok := _car_box_ok(car)
			# 巨无霸作用到自己：追车镜头的距离和高度跟着 ×2.5（平滑过渡，等 1.2 秒），不被车挡住、不钻进车里
			var cam_ok := true
			var cam_d := 0.0
			var cam_h := 0.0
			if id == "giant" and int(m.cam.get("mode")) != 2:
				await _sec(m, 1.2)
				var cp: Vector3 = (m.cam as Camera3D).global_position
				var vo := car.visual_xf().origin
				cam_d = Vector2(cp.x - vo.x, cp.z - vo.z).length()
				cam_h = cp.y - vo.y
				cam_ok = cam_d > want * 5.1 * 0.9 and cam_h > want * 1.72 * 0.9
			await _shot(m, shots, id)
			_msg = "自己外观 ×%.2f、傀儡 ×%.2f（要 ×%.2f），碰撞盒不变 %s%s" % [s_self, s_fake, want, box_ok,
				"，镜头在车后 %.1f m、高 %.1f m" % [cam_d, cam_h] if id == "giant" else ""]
			if not (absf(s_self - want) < 0.05 and absf(s_fake - want) < 0.01 and box_ok and cam_ok):
				return "缩放不对 / 镜头没拉远"
		"rainbow":
			await _place(m, c, 40.0)
			_fake_near(m)
			_apply(c, id, [0, 1])
			var cols := 0
			var fcols := 0
			var pc := Color(-1, -1, -1)
			var pf := Color(-1, -1, -1)
			for i in 100:
				_inputs(car, 0.3, 0.0, _steer_to_track(m), false)
				await m.get_tree().physics_frame
				var cc: Color = (car.mats["Paint"] as StandardMaterial3D).albedo_color
				var cf: Color = (_fake.mats["Paint"] as StandardMaterial3D).albedo_color
				if not cc.is_equal_approx(pc):
					cols += 1
					pc = cc
				if not cf.is_equal_approx(pf):
					fcols += 1
					pf = cf
			await _shot(m, shots, id)
			_msg = "0.8 秒里自己的车换了 %d 种颜色、傀儡 %d 种（每 0.25 秒一换）" % [cols, fcols]
			if not (cols >= 3 and fcols >= 3):
				return "没换色"
	return ""

# 到时（把结束时刻拨到现在：和真到时走同一条路）→ 等画面过渡 → 查还原；再 clear_all → 再查
static func _restore(m, c: Chaos) -> String:
	# 画面过渡一般 RAMP 秒；岩浆按 fade_s 褪（chaos214._view_frame）
	var ramp := RAMP
	if c._c2 != null and c._c2._vid == "lava_floor":
		ramp = maxf(ramp, float(ChaosTable.find("lava_floor").get("p", {}).get("fade_s", 1.5)))
	if c.cur_id != "":
		await _park(m)
		c.cur_end = Time.get_ticks_msec()
		await _frames(m, 3)
		if c.cur_id != "":
			return "到时没有结束"
	await _sec(m, ramp + 0.25)
	# 到时后：瞬间效果的余波（人间大炮的制导和尾焰、道具雨的箱子、等 bomb_boom 的炸弹）还可以在走，其余都要还原
	var e1 := _neutral(m, c, false)
	if e1 != "":
		return "到时后没还原：" + e1
	c.clear_all()
	await _frames(m, 4)
	var e2 := _neutral(m, c)
	if e2 != "":
		return "clear_all 后没还原：" + e2
	return ""

# 一切都回到平时了没有：车的倍率 / 开关 / 重力 / 外观 / 漆色 / 车灯，环境（光、雾、色彩调整、路面），全屏着色器、冰块、火焰，镜头，傀儡外观；
# v2.13：车的新开关（栅栏、弹球、横着走、UFO、悬浮 / 大脚怪 / 纸片车的外观），ChaosWorld 的节点和余波，墨汁、信号干扰
static func _neutral(m, c: Chaos, strict := true) -> String:
	var car: Car = m.car
	var w: World = m.world
	var bad := PackedStringArray()
	var linger := not strict and c._flame_until > 0
	if c.cur_id != "" or c._view_id != "" or c._look_id != "" or (c._fx_slot != NONE and not linger):
		bad.append("还有效果 %s/%s/%s" % [c.cur_id, c._view_id, c._look_id])
	if car.cx_fence != 0.0 or car.cx_pinball != 0.0 or car.cx_side != 0.0 or car.cx_hold != 0 or car.cx_no_input or car.cx_hdecay != 0.0 or car.cx_spin_add != 0.0 or car.cx_immune or car.cx_ground_immune \
			or car.cx_sink != 0.0:
		bad.append("v2.13 的开关没关（栅栏 %.1f 弹球 %.1f 横着走 %.0f UFO %d 免疫 %s/%s）" % [car.cx_fence, car.cx_pinball, car.cx_side, car.cx_hold, car.cx_immune, car.cx_ground_immune])
	if car.cx_lift != 0.0 or car.cx_body_lift != 0.0 or car.cx_look_v != Vector3.ONE or car.cx_wheel_k != 1.0 or car.cx_wheel_flat:
		bad.append("v2.13 的外观没还原")
	# 外观相对车身沿车顶方向的偏移（车在动时 visual_xf() 的插值比例和上一次画面帧不同，水平会差一点，只看竖直）
	var vx := car.visual_xf()
	if absf((car.vis.global_position - vx.origin).dot(vx.basis.y.normalized())) > 0.3:
		bad.append("车的外观还抬着")
	if c._glitch.visible:
		bad.append("信号干扰还开着")
	var fxi := c._ifx()
	if fxi != null and fxi.ink_active():
		bad.append("墨汁还在")
	if w.cx_fog_col != World.FOG_GRAY:
		bad.append("雾的颜色没还原")
	var cwi: String = c._cw.idle(strict)
	if cwi != "":
		bad.append(cwi)
	var c2i: String = c._c2.idle(strict)
	if c2i != "":
		bad.append(c2i)
	if _fake != null and (_fake.vis.position != Vector3.ZERO or _fake.cx_hide_tag or _fake.cx_dark or _fake._cx_v != Vector3.ONE):
		bad.append("傀儡的 v2.13 外观没还原")
	if car.cx_top != 1.0 or car.cx_acc != 1.0 or car.cx_steer != 1.0 or car.cx_grip_lat != 1.0 or car.cx_grip_long != 1.0 or car.cx_dcharge != 1.0 or car.cx_dpush != 1.0:
		bad.append("倍率没回 1")
	if car.cx_no_thr or car.cx_full_thr or car.cx_no_brake or car.cx_swap or car.cx_invert or car.cx_no_drift or car.cx_wave != 0.0 or car.cx_frozen:
		bad.append("开关没关")
	if car.gravity_scale != car.room_gravity or car.cx_acc_v != Vector3.ZERO or car.look_scale != 1.0:
		bad.append("重力 %.2f / 磁铁加速度 / 外观缩放 %.2f" % [car.gravity_scale, car.look_scale])
	if _alpha(car.vis) > 0.0:
		bad.append("车还半透明")
	if absf(car.vis.global_transform.basis.x.length() - 1.0) > 0.01:
		bad.append("车的外观还缩放着")
	var pc: Color = GameData.PAINTS[car.paint_i][1]
	if car.mats.has("Paint") and not (car.mats["Paint"] as StandardMaterial3D).albedo_color.is_equal_approx(pc.linear_to_srgb()):
		bad.append("漆色没还原")
	var night := bool(w.wx["night"])
	if car.head_l != null and car.head_l.visible != night:
		bad.append("车灯没还原")
	if absf(w.sun.light_energy - 0.92 * float(w.wx["energy"])) > 0.001 or absf(w.env.ambient_light_energy - 0.78 * float(w.wx["ambient"])) > 0.001 or absf(w.env.background_energy_multiplier - 1.0) > 0.001:
		bad.append("光照没还原")
	if absf(w.env.fog_density - float(w.wx["fog_d"])) > 0.000001 or w.env.fog_sky_affect != 0.0:
		bad.append("雾没还原")
	if w.env.adjustment_enabled != w.adjust_base():    # 平时开不开色彩调整按 world（规格14 §4.2 G4 手机也调色）
		bad.append("色彩调整没还原")
	var iv: Variant = (w.mats["Road"] as ShaderMaterial).get_shader_parameter("ice")
	if iv != null and float(iv) != 0.0:
		bad.append("路面还泛白")
	if c._mirror.visible or c._over.visible or c._ice.visible or (c._flames.visible and not linger):
		bad.append("全屏着色器 / 冰块 / 火焰还开着")
	var cam: Camera3D = m.cam
	if cam.fov > 100.0 or cam.global_transform.basis.y.y < 0.3 or cam.global_position.y - car.global_position.y > 12.0:
		bad.append("镜头没还原")
	if c.jump_key():
		bad.append("道具键还归跳跃")
	if _fake != null:
		if _fake.vis.scale != Vector3.ONE or not _fake.vis.visible or _fake.cx_ghost or _fake.cx_lights or _fake.cx_painted or _fake.cx_gen != c._look_gen or _alpha(_fake.vis) > 0.0:
			bad.append("傀儡外观没还原")
	return ", ".join(bad)

# ---- 测试小工具
# 一帧可能补跑多步物理。等 _process 更新车身与特效后再读画面状态。
static func _visual_frame(m) -> void:
	await m.get_tree().process_frame
	await m.get_tree().process_frame

static func _frames(m, n: int) -> void:
	for i in n:
		await m.get_tree().physics_frame

static func _sec(m, s: float) -> void:
	await _frames(m, maxi(1, int(round(s * 120.0))))

static func _inputs(car: Car, th: float, br: float, st: float, hand: bool) -> void:
	car.in_throttle = th
	car.in_brake = br
	car.in_steer = st
	car.in_hand = hand

static func _apply(c: Chaos, id: String, who: Array, extra: Dictionary = {}) -> void:
	var e := {"n": -1, "id": id, "to": who, "seed": 12345}
	e.merge(extra, true)
	c.apply_now(e)

static func _gy(car: Car, p: Vector3) -> float:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 4, 0), p - Vector3(0, 12, 0), 1)
	var h := car.get_world_3d().direct_space_state.intersect_ray(q)
	return (h["position"] as Vector3).y if not h.is_empty() else p.y

# 放到测试路段 _s0 + ds 处（横偏 lat）、沿赛道（速度带坡度，见 dir3）、车速 kmh；先 clear_all
static func _place(m, c: Chaos, kmh: float, ds := 20.0, lat := 0.0) -> void:
	c.clear_all()
	var car: Car = m.car
	_inputs(car, 0.0, 0.0, 0.0, false)
	var tr: Track = m.world.track
	var p := tr.point(_s0 + ds, lat)
	tr.query(p, -1)
	var yaw := atan2(tr.q_dir.y, tr.q_dir.x)
	car.teleport(Vector3(p.x, _gy(car, p) + 0.1, p.z), yaw, dir3(tr, _s0 + ds, lat) * (kmh / 3.6))
	_race_sync(m, _s0 + ds)
	var cm: Variant = m.cam
	if cm is Cam:
		(cm as Cam).snap()
	await _frames(m, 3)

# 测试摆车后：竞速模式（有门）里当作沿赛道正常开到这里（已出发、过了这之前的门，进度 = 这个样条位置换算的进度，规格14）
static func _race_sync(m, ss: float) -> void:
	var car: Car = m.car
	var tr: Track = m.world.track
	var sc: Score = m.score
	sc.race_check(tr, car, bool(m.free_map()))
	sc.race.sync_at(fposmod(ss, tr.length), car.global_position, car.teleports)

# 自己的进度换成的样条位置（竞速有门时，规格14 §1.11）；否则离车最近的样条点
static func _race_s(m) -> float:
	var sc: Score = m.score
	var tr: Track = m.world.track
	if sc.race.on:
		return sc.race.cp.prog_to_s(sc.progress_m(tr))
	tr.query((m.car as Car).global_position, -1)
	return tr.q_s

# 样条位置 s（第 lap 圈）的比赛进度：竞速有门时按门换算（路线米），否则（圈 − 1）× 赛道长 + s
static func _prog_at(m, ss: float, lap: int) -> float:
	var sc: Score = m.score
	var tr: Track = m.world.track
	if sc.race.on:
		return sc.race.cp.s_to_prog(ss, lap)
	return float(lap - 1) * tr.length + ss

# 自己前面（沿样条）ds 米处的比赛进度（EFFECT 的 s 是路线米，测试要“前面 60 米”用它换）
static func _prog_ahead(m, ds: float) -> float:
	var sc: Score = m.score
	return _prog_at(m, _race_s(m) + ds, sc.lap)

# 效果还开着，把车挪回测试路段起点（慢速），等到时
static func _park(m) -> void:
	var car: Car = m.car
	_inputs(car, 0.0, 0.0, 0.0, false)
	var tr: Track = m.world.track
	var p := tr.point(_s0 + 20.0, 0.0)
	tr.query(p, -1)
	var yaw := atan2(tr.q_dir.y, tr.q_dir.x)
	car.teleport(Vector3(p.x, _gy(car, p) + 0.1, p.z), yaw, dir3(tr, _s0 + 20.0) * 11.0)
	_race_sync(m, _s0 + 20.0)
	await _frames(m, 2)

# 赛道 s 米处（横偏 lat）沿赛道、带坡度的方向。放车给速度要用它：只给水平速度的话，在下坡路段车会先“飞”出去
# （Fuji 的测试直道是 4% 下坡：100 m/s 时离开路面约 0.8 秒，这段时间没抓地，不能加速也不能刹车）
static func dir3(tr: Track, s: float, lat := 0.0) -> Vector3:
	var d := tr.point(s + 2.0, lat) - tr.point(s - 2.0, lat)
	return d.normalized() if d.length() > 0.01 else Vector3.RIGHT

# 假傀儡放到车前 14 米、左边 3.5 米（截图里看得见）
static func _fake_near(m) -> void:
	if _fake == null:
		return
	var car: Car = m.car
	var tr: Track = m.world.track
	tr.query(car.global_position, -1)
	var p := tr.point(tr.q_s + 14.0, -3.5)
	tr.query(p, -1)
	var yaw := atan2(tr.q_dir.y, tr.q_dir.x)
	_fake.global_transform = Transform3D(Basis(Vector3.UP, -yaw), Vector3(p.x, _gy(car, p), p.z))

# 沿赛道开：对着赛道方向、往中线拉
static func _steer_to_track(m) -> float:
	var car: Car = m.car
	var tr: Track = m.world.track
	tr.query(car.global_position, car.hint)
	var e := wrapf(atan2(tr.q_dir.y, tr.q_dir.x) - car.heading(), -PI, PI)
	return clampf(rad_to_deg(e) / 12.0 - tr.q_lat * 0.12, -1.0, 1.0)

# 按住一组输入开 sec 秒，记车速、侧滑、离地、转角、镜头
static func _run(m, sec: float, th: float, br: float, steer: float, hand := false, auto := false) -> Dictionary:
	var car: Car = m.car
	var cam: Camera3D = m.cam
	var tr: Track = m.world.track
	var r := {"vmax": 0.0, "vmin": 1e9, "vend": 0.0, "bmax": 0.0, "hmax": -1e9, "air": 0.0, "finite": true, "turn": 0.0, "yaw": 0.0,
		"roll": 0.0, "fov": 0.0, "camh": -1e9, "camup": 1.0, "smax": -9.0, "smin": 9.0, "lat0": 0.0, "lat1": 0.0}
	tr.query(car.global_position, -1)
	r["lat0"] = tr.q_lat
	var hp := car.heading()
	var n := maxi(1, int(round(sec * 120.0)))
	for i in n:
		_inputs(car, th, br, _steer_to_track(m) if auto else steer, hand)
		await m.get_tree().physics_frame
		var p := car.global_position
		if not p.is_finite() or not car.linear_velocity.is_finite():
			r["finite"] = false
			break
		tr.query(p, car.hint)
		r["vmax"] = maxf(float(r["vmax"]), car.kmh)
		r["vmin"] = minf(float(r["vmin"]), car.kmh)
		if car.kmh > 10.0:
			r["bmax"] = maxf(float(r["bmax"]), absf(car.beta))
		r["hmax"] = maxf(float(r["hmax"]), p.y - tr.q_y)
		if car.grounded < 2:
			r["air"] = float(r["air"]) + 1.0 / 120.0
		var hc := car.heading()
		var dh := wrapf(hc - hp, -PI, PI)
		hp = hc
		r["yaw"] = float(r["yaw"]) + dh
		r["turn"] = float(r["turn"]) + absf(dh)
		var cb := cam.global_transform.basis
		r["roll"] = maxf(float(r["roll"]), absf(cb.x.y))
		r["fov"] = maxf(float(r["fov"]), cam.fov)
		r["camh"] = maxf(float(r["camh"]), cam.global_position.y - p.y)
		r["camup"] = minf(float(r["camup"]), cb.y.y)
		r["smax"] = maxf(float(r["smax"]), car.steer)
		r["smin"] = minf(float(r["smin"]), car.steer)
	r["vend"] = car.kmh
	tr.query(car.global_position, -1)
	r["lat1"] = tr.q_lat
	return r

# 满舵 10 个物理帧后的 car.steer
static func _probe(m) -> float:
	var car: Car = m.car
	for i in 10:
		_inputs(car, 0.3, 0.0, 1.0, false)
		await m.get_tree().physics_frame
	return car.steer

# 手刹起漂 0.3 秒 + 往弯里打 0.6 秒：这段漂移攒的加速（秒）
static func _drift_charge(m) -> float:
	var car: Car = m.car
	var mx := 0.0
	for i in 108:
		_inputs(car, 1.0, 0.0, -1.0 if i < 36 else -0.8, i < 36)
		await m.get_tree().physics_frame
		mx = maxf(mx, car.drift_charge)
	return mx

# 向上 6 m/s：滞空多久
static func _hop(m) -> float:
	var car: Car = m.car
	car.chaos_kick(Vector3.UP * 6.0)
	var air := 0.0
	var ground := 0.0
	for i in 7 * 120:
		_inputs(car, 0.3, 0.0, _steer_to_track(m), false)
		await m.get_tree().physics_frame
		if car.grounded < 2:
			air += 1.0 / 120.0
			ground = 0.0
		elif air > 0.05:
			ground += 1.0 / 120.0
			if ground > 0.15:
				break
	return air

# 等落地稳住（最多 maxs 秒）
static func _land(m, maxs: float) -> void:
	var car: Car = m.car
	var g := 0.0
	for i in int(maxs * 120.0):
		_inputs(car, 0.0, 0.3, 0.0, false)
		await m.get_tree().physics_frame
		g = g + 1.0 / 120.0 if car.grounded >= 2 else 0.0
		if g > 0.25:
			break

static func _alpha(n: Node3D) -> float:
	var a := 0.0
	for x in n.find_children("*", "MeshInstance3D", true, false):
		a = maxf(a, (x as MeshInstance3D).transparency)
	return a

# 测试用的对方车辆记录：赛道 s 米处（横偏 2 米）、沿赛道 spd m/s，圈数 / 比赛进度 / 冲线标志
static func _rec_at(tr: Track, s: float, spd: float, lap: int, dist: float, fin: bool) -> Dictionary:
	var p := tr.point(s, 2.0)
	tr.query(p, -1)
	var y := atan2(tr.q_dir.y, tr.q_dir.x)
	var v := Vector3(cos(y), 0.0, sin(y)) * spd
	return {"pos": p, "vel": v, "fwd": v.normalized(), "dist": dist, "lap": lap, "fin": fin}

# 画面效果 a 被别的效果顶掉之后还留着的环境参数（测试“淡出中上新效果”用；顶上来的效果不碰 a 的那几样）
static func _view_left(w: World, a: String) -> String:
	var bad: Array = []
	match a:
		"fog":
			if w.cx_fog_k != 0.0 or absf(w.env.fog_density - float(w.wx["fog_d"])) > 0.000001 or w.env.fog_sky_affect != 0.0:
				bad.append("雾没复位（密度 %.4f）" % w.env.fog_density)
		"night":
			if w.cx_light != 1.0 or absf(w.sun.light_energy - 0.92 * float(w.wx["energy"])) > 0.001:
				bad.append("黑夜没复位（太阳 %.3f）" % w.sun.light_energy)
		"gray":
			if w.cx_gray != 0.0:
				bad.append("黑白没复位（%.2f）" % w.cx_gray)
		"ice":
			var iv: Variant = (w.mats["Road"] as ShaderMaterial).get_shader_parameter("ice")
			if w.cx_ice != 0.0 or (iv != null and float(iv) != 0.0):
				bad.append("路面冰没去掉")
	return ", ".join(bad)

# 镜头竖直 fov（度）换成水平视野（度），按画面宽高比
static func _hdeg(cm: Camera3D, v: float) -> float:
	return v if cm.keep_aspect == Camera3D.KEEP_WIDTH else h_fov(v, view_aspect(cm))

# 车的碰撞盒还是原来的大小（巨无霸 / 迷你车只缩外观）
static func _car_box_ok(car: Car) -> bool:
	for ch in car.get_children():
		if ch is CollisionShape3D:
			var bx := (ch as CollisionShape3D).shape as BoxShape3D
			if bx != null:
				return bx.size.is_equal_approx(Vector3(4.1, 0.62, 1.78))
	return false

# 最直的一段：从哪个采样开始、车头方向一直在 ±4° 以内的最长一段（s 起点, 长度）
static func _straight(tr: Track) -> Vector2:
	var best_i := 0
	var best_n := 0
	var lim := deg_to_rad(4.0)
	for i in range(0, tr.n, 3):
		var d0 := tr.dir_at(i)
		var h0 := atan2(d0.y, d0.x)
		var j := 0
		while j < tr.n:
			var d := tr.dir_at(i + j)
			if absf(wrapf(atan2(d.y, d.x) - h0, -PI, PI)) > lim:
				break
			j += 1
		if j > best_n:
			best_n = j
			best_i = i
	return Vector2(tr.s[best_i], float(best_n) * tr.length / float(tr.n))

static func _shot(m, shots: String, nm: String) -> void:
	if shots == "":
		return
	await m._cap(shots, "chaos_" + nm, 8)
