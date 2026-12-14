class_name Items
extends Node3D
# 联机竞速道具（v2.13：25 个。规则见 tools/net/LAN_PROTOCOL.md“道具”和 tools/SPEC_v2.13.md §1（代码里的“规格13 §1”），
# 数值的唯一来源是 tools/net/items.json → 生成的 ItemTable；和 Windows 版（UE）、Python 参考端 apex_lan_peer.py 同一套）。
# 每个客户端只管自己的车：自己判断有没有被打中、施加效果；拿到什么道具由房主决定（防止改包刷道具）：
# 开过箱子发 pick 给房主，等房主回 give（1.5 秒没等到就当没捡到）才算拿到；用道具一律报给房主核对（自己用的发 use）。
# 房主（Net._host_item）核对后转发：use 发给使用者以外的所有人（画瞬移 / 弹簧 / 牵引光束）；打人的事件房主按自己的实时名次填 to，
# 连使用者自己也发一份（他用它画导弹飞向谁）；其余发给发送者以外的所有人。别人只通过 ITEM 事件和车辆记录第 59 字节
# （bit0 氮气 bit1 护盾 bit2 被打中 bit3 加速中 bit4 无敌星 bit5 幽灵道具）知道。
# 中招一律“各端只判自己的车”：Car.hit_guard（护盾 / 无敌星 / 幽灵 / 随机效果的免疫）→ Car.strike 等公用函数。
# 画面全在 ItemFx（子节点 fx，节点和材质都在 _ready 里预先建池，比赛中不新建）。
# v2.14（规格14 §8）：道具 26–45 在子节点 x（items214.gd，画面在它的子节点 ItemFx214）；这里只在几处转过去
#（use / on_event / tick / give 的宽限 / 打人的道具生效前的反弹镜 / 地上的新道具建节点）。

signal message(text: String, kind: int)      # HUD 提示：0 普通 1 好事 2 坏事

const KINDS := ItemTable.IDS
# 名字 / 说明：表里的 + 粘弹的“引爆”（det 不是道具，只是使用者道具格里的状态，名字带倒计时，Items214 每帧改）
static var NAMES: Dictionary = _ext(ItemTable.NAMES, "引爆")
static var HINTS: Dictionary = _ext(ItemTable.DESCS, "再按一次道具键引爆粘弹")
const COLORS := {"nitro": Color(0.35, 0.75, 1.0), "oil": Color(0.55, 0.35, 0.95), "mine": Color(1.0, 0.32, 0.22),
	"pulse": Color(0.3, 1.0, 0.85), "shield": Color(0.45, 0.85, 1.0), "mega_nitro": Color(0.62, 0.45, 1.0), "spring": Color(1.0, 0.86, 0.25),
	"ghost": Color(0.8, 0.9, 1.0), "star": Color(1.0, 0.9, 0.3), "warp": Color(0.3, 0.95, 1.0), "tow": Color(0.25, 1.0, 0.95),
	"spikes": Color(0.85, 0.85, 0.9), "glue": Color(0.45, 0.95, 0.3), "fake_box": Color(1.0, 0.35, 0.3), "barrier": Color(1.0, 0.55, 0.15),
	"smoke": Color(0.75, 0.76, 0.8), "missile": Color(1.0, 0.4, 0.3), "ice_shot": Color(0.5, 0.85, 1.0), "rewind": Color(0.75, 0.45, 1.0),
	"anvil": Color(0.7, 0.72, 0.78), "thunder": Color(1.0, 0.95, 0.5), "ink_bomb": Color(0.55, 0.4, 0.75), "emp": Color(0.35, 0.65, 1.0),
	"bowling": Color(1.0, 0.4, 0.85), "twister": Color(0.8, 0.72, 0.55),
	# v2.14（规格14 §8）
	"laser": Color(1.0, 0.18, 0.12), "boomerang": Color(1.0, 0.6, 0.15), "glove": Color(0.95, 0.15, 0.12), "sticky": Color(0.9, 0.25, 0.2),
	"harpoon": Color(0.7, 0.75, 0.82), "sentry": Color(0.95, 0.45, 0.2), "reflector": Color(0.85, 0.92, 1.0), "undo": Color(0.7, 0.45, 1.0),
	"cleanse": Color(1.0, 0.92, 0.6), "airbag": Color(0.96, 0.96, 0.94), "bullet": Color(0.45, 0.45, 0.5), "zipline": Color(0.55, 0.9, 1.0),
	"allterrain": Color(0.65, 0.5, 0.3), "dash": Color(0.3, 0.95, 1.0), "fan": Color(0.6, 0.85, 1.0), "bumper": Color(1.0, 0.35, 0.65),
	"cows": Color(0.95, 0.95, 0.9), "remote": Color(0.75, 0.35, 1.0), "steal": Color(1.0, 0.85, 0.3), "prank": Color(1.0, 0.5, 0.9),
	"dud": Color(0.7, 0.7, 0.7), "det": Color(1.0, 0.2, 0.1)}
# 分类（规格13 §1.1）。cls 以 ItemTable 为准，这几张表只是查起来方便（--itemtest 核对过和表一致）
const SELF := ["nitro", "shield", "mega_nitro", "spring", "ghost", "star", "warp", "tow",
	"reflector", "undo", "airbag", "bullet", "zipline", "allterrain", "dash", "dud"]
const DROP := ["oil", "mine", "spikes", "glue", "fake_box", "barrier", "smoke", "sentry", "fan", "bumper", "cows"]
const TARGET := ["missile", "ice_shot", "rewind", "anvil", "thunder", "ink_bomb", "sticky", "harpoon", "remote", "steal", "prank"]
const AREA := ["pulse", "emp", "laser", "boomerang", "glove", "cleanse"]
const TRACK := ["bowling", "twister"]
# 要方向 d 的（规格13 §1.3 + 规格14 §8.3）
const DIR_KINDS := ["pulse", "spikes", "barrier", "missile", "ice_shot", "rewind", "anvil", "thunder", "bowling", "twister",
	"laser", "boomerang", "glove", "sticky", "harpoon", "remote", "sentry", "fan", "bumper", "cows"]
const HIT_KINDS := ["oil", "mine", "fake_box", "barrier", "sentry"]   # 被吃掉 / 撞碎时吃的人发 hit，所有人删掉
const GROUND := ["oil", "mine", "spikes", "glue"]            # “地上的东西”（随机效果 hover 只免疫这些）
const BOX_ROWS := [0.20, 0.50, 0.80]
const BOX_LATS := [-4.5, -1.5, 1.5, 4.5]
const BOX_R := 2.4
const BOX_RESPAWN := 5.0
const OIL_R := 2.6
const OIL_TTL := 25.0
const OIL_BACK := 6.0
const MINE_R := 1.8
const MINE_TTL := 30.0
const MINE_ARM := 0.6
const MINE_BACK := 5.5
const SELF_SAFE := 1.5
const PER_OWNER := 3

# 着色器（ItemFx / 随机效果也用）
const BOX_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform float hue = 0.0;
uniform float fake = 0.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
vec3 hsv(float h) { return clamp(abs(mod(h * 6.0 + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0, 0.0, 1.0); }
void fragment() {
	vec3 a = abs(lp) / 0.55;
	float e1 = max(max(min(a.x, a.y), min(a.y, a.z)), min(a.x, a.z));
	float edge = smoothstep(0.78, 0.97, e1);
	vec2 q = fract(UV * 2.0) - 0.5;
	float mark = smoothstep(0.26, 0.22, length(q)) * smoothstep(0.12, 0.16, length(q));
	vec3 c = hsv(fract(hue + TIME * 0.22 + lp.y * 0.35));
	vec3 red = vec3(1.0, 0.16, 0.08) * (0.55 + 0.45 * step(0.5, fract(TIME * 2.7)));
	c = mix(c, red, fake * 0.72);
	ALBEDO = c * (0.10 + edge * 1.7 + mark * 0.55);
}
"""

const OIL_SHADER := """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, specular_schlick_ggx;
uniform float a = 1.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
vec3 hsv(float h) { return clamp(abs(mod(h * 6.0 + vec3(0.0, 4.0, 2.0), 6.0) - 3.0) - 1.0, 0.0, 1.0); }
void fragment() {
	float r = length(lp.xz) / 2.6;
	float wob = 0.06 * sin(atan(lp.z, lp.x) * 5.0) + 0.04 * sin(atan(lp.z, lp.x) * 9.0 + 1.3);
	float m = smoothstep(1.0 + wob, 0.82 + wob, r);
	ALBEDO = vec3(0.012, 0.010, 0.016) + hsv(fract(r * 1.7 + lp.x * 0.15)) * 0.035;
	METALLIC = 0.4;
	ROUGHNESS = 0.06;
	SPECULAR = 0.8;
	ALPHA = m * 0.92 * a;
}
"""

const MINE_SHADER := """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
uniform float armed = 1.0;
varying vec3 lp;
void vertex() { lp = VERTEX; }
void fragment() {
	float top = step(0.07, lp.y) * smoothstep(0.22, 0.12, length(lp.xz));
	float blink = armed * (0.35 + 0.65 * step(0.5, fract(TIME * 2.6)));
	ALBEDO = mix(vec3(0.05, 0.05, 0.055), vec3(0.6, 0.05, 0.02), top);
	METALLIC = 0.6;
	ROUGHNESS = 0.35;
	EMISSION = vec3(1.0, 0.12, 0.04) * top * blink * 4.0;
}
"""

const GLOW_SHADER := """
shader_type spatial;
render_mode unshaded, cull_back, depth_draw_never, shadows_disabled, blend_add;
uniform vec3 col : source_color = vec3(0.35, 0.75, 1.0);
uniform float a = 1.0;
void fragment() {
	float f = pow(1.0 - abs(dot(NORMAL, VIEW)), 2.2);
	float bands = 0.65 + 0.35 * sin(UV.y * 70.0 - TIME * 5.0);
	ALBEDO = col * (f * 1.25 + 0.04) * bands * a;
}
"""

const FLAME_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform float a = 1.0;
uniform vec3 tint = vec3(0.15, 0.45, 1.0);
varying float h;
void vertex() { h = clamp(0.5 + VERTEX.y / 1.2, 0.0, 1.0); }
void fragment() {
	vec3 c = mix(vec3(1.0, 0.95, 0.9), tint, h);
	ALBEDO = c * (1.0 - h * 0.85) * 1.6 * a * (0.8 + 0.2 * sin(TIME * 47.0));
}
"""

const RING_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform float a = 1.0;
uniform vec3 col : source_color = vec3(0.25, 1.0, 0.85);
void fragment() { ALBEDO = col * 1.4 * a; }
"""

static var seq: Array = []        # 测试 --item-seq=id,...：房主按这个顺序发道具（循环；只在测试模式下认，见 main._ready）

var main: Node
var net: Net
var car: Car
var fx: ItemFx
var x: Items214                    # v2.14 的道具 26–45（items214.gd）
var track: Track
var on := false
var auto_tick := false            # 测试（--itemtest）：不联机时没人每帧调 tick，自己在 _physics_process 里调
var test_no_pick := false         # 测试：开过箱子也不捡（联机测试里本机要从箱子中间开过去，不能把房主的 --item-seq 抽走）
var test_recs := {}               # 测试：槽 -> {"dist", "pos"(Godot), "fin"}，代替别人的车辆记录（牵引光束找前车）
var test_prog := INF              # 测试：自己的比赛进度（INF = 按 Score 算）
var test_pups := {}               # 测试：槽 -> Puppet，非空时代替 main.puppets（无敌星撞人、画面里别人的车）
# 手里的道具：带内存影子（改它的地方同步，读的时候核对，对不上 = 内存被改，见 Guard）
var held := "":
	set(v):
		held = v
		_held_x = Guard.mix(v)
	get:
		if Guard.mix(held) != _held_x:
			Guard.report("memory", "items.held")
		return held
var _held_x := 0
var held_t := 0.0
var wait_t := 0.0                 # 捡了箱子、正在等房主发道具（1.5 秒没等到就当没捡到）
var clear_t := 0.0                # 幽灵状态结束了多久（刚结束 0.25 秒内不捡：房主那边的车辆记录可能还带幽灵位）
var boxes: Array = []             # {pos, t, node}
var hazards: Array = []           # 地上的东西 {owner, id, kind, pos, dir, age, ttl, node, done, state}
var shots: Array = []             # 沿赛道跑的（保龄球 / 小旋风）{kind, owner, id, t0, s0, lat0, phi, hit, node, pos}
var pend: Array = []              # 自己要中招的（打人的道具飞到了）[真实时刻, kind, 使用者槽]
var dead := {}                    # 已经被吃掉的地上道具 "owner/id"（对方的放置事件晚到也不再生成）
var tow_by := {}                  # 使用者槽 -> 牵引目标、过期时间和车帧标志要求
var no_bump_until := 0.0          # 瞬移 / 时光弹刚换了位置：这之前本机车不和别人的车碰撞（只影响本机，不发幽灵位）
var stats := {"picked": 0, "used": 0, "hit": 0, "blocked": 0, "immune": 0, "pulse_rx": 0, "use_rx": 0, "target_rx": 0, "echo": 0, "miss": 0}
var last_hit := ""                # 最近一次中招的道具（测试看）
var rng := RandomNumberGenerator.new()
var force_next := ""              # 测试：房主抽给任何人（含自己）的下一个道具固定给这个
var force_for := {}               # 测试：按槽固定下一个道具（{槽: 道具}，用一次就删，先于 force_next；谁先来捡都拿对自己的那件）
var seq_i := 0
var _box_mesh: BoxMesh
var _box_mat: ShaderMaterial
var _net_ghost := false           # 这一帧本机是联机幽灵（倒计时 / 复位后 3 秒 / 暂停 / 冲线后）：不中招、不触发地上的道具
var _prev_pos := Vector3.INF      # 上一帧车中心（钉刺带 / 路障墙判“穿过”）
var _tow_tgt := -1
var _star_cd := {}                # 无敌星槽 -> 上次被它撞的时刻
var _local_id := 0                # 不联机（测试）时自己放的东西的编号
var _spark_t := 0.0

func _init() -> void:
	_held_x = Guard.mix("")

static func _ext(d: Dictionary, det: String) -> Dictionary:
	var out := d.duplicate()
	out["det"] = det
	return out

func _ready() -> void:
	rng.randomize()
	_box_mesh = BoxMesh.new()
	_box_mesh.size = Vector3(1.1, 1.1, 1.1)
	_box_mat = Mats.make("item_box", BOX_SHADER)
	fx = ItemFx.new()
	fx.name = "ItemFx"
	fx.items = self
	add_child(fx)
	x = Items214.new()
	x.name = "Items214"
	x.it = self
	add_child(x)
	# 房主抽道具用这里的 draw_item（带 force_next / --item-seq）
	if net != null:
		net.roll_fn = draw_item

func _physics_process(dt: float) -> void:
	if auto_tick and on:
		tick(dt, false)

# ------------------------------------------------------------------ 表
static func def(id: String) -> Dictionary:
	return ItemTable.find(id)

static func prm(id: String) -> Dictionary:
	var d := ItemTable.find(id)
	return d["p"] if d.has("p") else {}

static func pf(id: String, k: String, dflt := 0.0) -> float:
	return float(prm(id).get(k, dflt))

static func cls(id: String) -> String:
	return String(ItemTable.find(id).get("cls", ""))

# 别人的车（傀儡）：main.puppets；测试时用 test_pups
func puppets() -> Dictionary:
	if not test_pups.is_empty() or main == null:
		return test_pups
	var p: Variant = main.get("puppets")
	return p if p is Dictionary else test_pups

func my_slot() -> int:
	if net != null and net.active():
		return net.slot
	return 0

# ------------------------------------------------------------------ 一局开始 / 结束
# 本局 12 个道具箱的位置（Godot 坐标，赛道面上，没加 1 米）：每圈 3 排，每排横向 −4.5 −1.5 +1.5 +4.5（超过“路面半宽 − 1.5 米”的收到这个值）。
# 排的位置（规格14 §1.11）：检查点数据有 item_gates 时放在那三个门的样条位置上；没有（v2.14 正式数据只有终点门）照 v2.13 放在样条 20% / 50% / 80% 处。
# 编号 box = 排 × 4 + 列。房主也拿它核对 pick（离箱子 < 12 米）。第二个参数没用了（以前是护墙半宽），留着兼容
static func box_points(tr: Track, _hw := 0.0) -> Array:
	var out: Array = []
	if tr == null or tr.length <= 0.0:
		return out
	var lim := Track.ROAD_HW - 1.5
	var rows: Array = []
	var cp := tr.cp
	if cp != null and cp.k >= 2 and cp.item_gates.size() >= BOX_ROWS.size():
		for i in BOX_ROWS.size():
			rows.append(cp.gs[int(cp.item_gates[i])])
	else:
		for row in BOX_ROWS:
			rows.append(tr.length * float(row))
	for rs in rows:
		var s: float = rs
		for lat in BOX_LATS:
			out.append(tr.point(s, clampf(float(lat), -lim, lim)))
	return out

func start(tr: Track, _hw := 0.0) -> void:
	stop()
	if tr == null:
		return
	on = true
	track = tr
	seq_i = 0
	var space := get_world_3d().direct_space_state
	for bp in box_points(tr):
		var p: Vector3 = bp
		var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 4, 0), p - Vector3(0, 12, 0), 1)
		var h := space.intersect_ray(q)
		if not h.is_empty():
			p.y = h.position.y
		p.y += 1.0
		var mi := MeshInstance3D.new()
		mi.mesh = _box_mesh
		mi.material_override = _box_mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = p
		add_child(mi)
		boxes.append({"pos": p, "t": 0.0, "node": mi})
	# 预热：比赛中第一次出现才编着色器的话手机上会卡一下，倒计时里每种画面各画 2 帧
	fx.warmup(_box_mesh, _box_mat)
	x.start()

func stop(keep_tows := false) -> void:
	on = false
	held = ""
	wait_t = 0.0
	clear_t = 0.0
	for b in boxes:
		(b["node"] as Node).queue_free()
	boxes.clear()
	for h in hazards:
		fx.release(h["node"])
	hazards.clear()
	for s in shots:
		fx.release(s["node"])
	shots.clear()
	pend.clear()
	dead.clear()
	if not keep_tows:
		tow_by.clear()
	_star_cd.clear()
	_tow_tgt = -1
	_prev_pos = Vector3.INF
	if fx != null:
		fx.clear()
	if x != null:
		x.stop()
	if car != null:
		car.clear_items()

# ------------------------------------------------------------------ 每个物理帧（比赛中）
func tick(dt: float, ghost: bool) -> void:
	if not on or car == null:
		return
	_net_ghost = ghost
	held_t += dt
	clear_t = 0.0 if ghost else clear_t + dt
	if wait_t > 0.0:
		wait_t = maxf(0.0, wait_t - dt)
	consume_net()
	for i in range(hazards.size() - 1, -1, -1):
		var h: Dictionary = hazards[i]
		h["age"] = float(h["age"]) + dt
		if float(h["age"]) > float(h["ttl"]):
			_remove_hazard(i)
	var t := Net.now()
	# 打人的道具飞到了：自己中招（受害者这一侧）
	for i in range(pend.size() - 1, -1, -1):
		var pe: Array = pend[i]
		if t >= float(pe[0]):
			pend.remove_at(i)
			_victim(String(pe[1]), int(pe[2]), int(pe[3]))
	if ghost:
		car.glue_in = false
	else:
		_check_hazards()
		_star_ram(t)
	_shots_tick(t)
	_tow_tick()
	x.tick(dt, t)
	var p := car.global_position
	var online := net != null and net.items_on()
	for i in boxes.size():
		var b: Dictionary = boxes[i]
		if float(b["t"]) > 0.0:
			b["t"] = float(b["t"]) - dt
			continue
		# 身上有道具、正在等房主发道具、联机幽灵 / 幽灵道具时不捡：直接穿过，箱子也不消失。
		# 联机时幽灵刚结束 0.25 秒内也不捡：车辆记录 30Hz 发，房主手里那条可能还带幽灵位，pick 会被判“幽灵状态”
		if ghost or car.ghost_t > 0.0 or (online and clear_t < 0.25) or held != "" or wait_t > 0.0 or test_no_pick:
			continue
		var bp: Vector3 = b["pos"]
		if Vector2(p.x - bp.x, p.z - bp.z).length() < BOX_R and absf(p.y - (bp.y - 1.0)) < 3.0:
			b["t"] = BOX_RESPAWN / float(Net.Rules.REFRESH[net.rules().refresh]) if net != null else BOX_RESPAWN
			_pick(i)
	_prev_pos = p

# 捡到第 i 个箱子：联机时发 pick 给房主、等 give（房主自己捡也走同一套核对和抽取）；离线（测试）直接本机抽
func _pick(i: int) -> void:
	if net != null and net.items_on():
		wait_t = 1.5
		x.pick_t = Net.now()
		net.send_item("pick", {"box": i})
		return
	_got(draw_item(1, 1))

func _got(it: String) -> void:
	held = it
	held_t = 0.0
	wait_t = 0.0
	stats["picked"] += 1
	message.emit("获得道具：%s" % String(NAMES.get(it, it)), 1)

# 房主抽道具（Net 回调）：测试用的 force_next、--item-seq 优先，否则按名次权重
func draw_item(rank: int, n: int, slot := -1, box := -1) -> String:
	if slot >= 0 and force_for.has(slot):
		var kf := String(force_for[slot])
		force_for.erase(slot)
		return kf
	if force_next != "":
		var k := force_next
		force_next = ""
		return k
	if not seq.is_empty():
		var s := String(seq[seq_i % seq.size()])
		seq_i += 1
		if ItemTable.find(s).has("id"):
			return s
	return roll_item(rank, n, rng.randf(), box, net.rules().weights if net != null else {})

# 按名次 r（共 n 人）抽（规格13 §1.1）：f = (r − 1) / max(1, n − 1)，0 = 第一、1 = 最后；权重 = a + b·f（负数按 0）；u 是 [0, 1) 的随机数
static func roll_item(rank: int, n: int, u: float, box := -1, weights := {}) -> String:
	var first_row := box >= 0 and box < 4
	if first_row:
		var factor := float(weights.get("zipline", 1.0))
		var chance := factor / (3.0 + factor)
		if u < chance:
			return "zipline"
		u = (u - chance) / (1.0 - chance)
	var f := float(rank - 1) / maxf(1.0, float(n - 1))
	var tot := 0.0
	for e in ItemTable.ITEMS:
		if first_row and e["id"] == "zipline":
			continue
		var w: Array = e["w"]
		tot += maxf(0.0, float(w[0]) + float(w[1]) * f) * float(weights.get(e.id, 1.0))
	var r := u * tot
	for e in ItemTable.ITEMS:
		if first_row and e["id"] == "zipline":
			continue
		var w2: Array = e["w"]
		var x := maxf(0.0, float(w2[0]) + float(w2[1]) * f) * float(weights.get(e.id, 1.0))
		if x <= 0.0:
			continue
		r -= x
		if r <= 0.0:
			return String(e["id"])
	return String(KINDS[0])

# ------------------------------------------------------------------ 使用
func use() -> bool:
	if not on or held == "" or car == null:
		return false
	var k := held
	if Items214.OWN.has(k):
		return x.use(k)                 # v2.14 的道具 26–45、粘弹的“引爆”
	var xf := car.global_transform
	var f := xf.basis.x
	f.y = 0.0
	f = f.normalized() if f.length() > 0.01 else Vector3.RIGHT
	var online := net != null and net.active()
	var p: Dictionary = prm(k)
	# 牵引光束：前面没有车就不能用，道具留在手里
	if k == "tow":
		var tg := _tow_find()
		if tg < 0:
			message.emit("前方没有车", 0)
			return false
		_tow_tgt = tg
		car.use_tow(float(p["max_s"]), float(p["cap_top"]))
		held = ""
		stats["used"] += 1
		var tow := {"to": [tg]}
		if car.mega_t > 0.0:
			tow["after_mega"] = true
		_send_use(k, tow)
		message.emit("牵引光束 → %s" % _who(tg), 1)
		return true
	held = ""
	stats["used"] += 1
	match k:
		"nitro":
			car.use_nitro(float(p.get("dur", 1.8)))
			message.emit("氮气！", 1)
			_send_use(k, {})
		"shield":
			car.use_shield()
			message.emit("护盾 %d 秒" % int(p.get("dur", 8)), 1)
			_send_use(k, {})
		"mega_nitro":
			car.use_mega(float(p["dur"]), float(p["acc"]), float(p["cap_top"]))
			message.emit("超级氮气！", 1)
			_send_use(k, {})
		"spring":
			car.use_spring(float(p["vy"]))
			fx.spring_at(my_slot())
			_sfx("SFX_UI_ComboUp", -4.0, 0.55)
			message.emit("弹簧跳！", 1)
			_send_use(k, {})
		"ghost":
			car.use_ghost(float(p["dur"]))
			message.emit("幽灵 %d 秒" % int(p["dur"]), 1)
			_send_use(k, {})
		"star":
			car.use_star(float(p["dur"]), float(p["top"]), float(p["acc"]))
			message.emit("无敌星！", 1)
			_send_use(k, {})
		"warp":
			var p0 := car.global_position
			if _warp(float(p["dist"]), float(p["finish_margin"])):
				var q0 := car.global_position
				fx.flash(p0, COLORS["warp"], 3.5, 0.5)
				fx.flash(q0, COLORS["warp"], 3.5, 0.5)
				_send_use(k, {"p": _arr(Net.to_ue(p0)), "q": _arr(Net.to_ue(q0))})
				message.emit("瞬移！", 1)
		"oil", "mine", "spikes", "glue", "fake_box", "barrier", "smoke":
			var gp := _ground(xf.origin - f * float(p.get("back", 6.0)), xf.origin.y)
			var fields := {"p": _arr(Net.to_ue(gp)), "d": _arr(Net.to_ue(f))}
			if online:
				var j := net.send_item(k, fields)
				if not j.is_empty():
					_add_hazard(int(j["slot"]), int(j["id"]), k, gp, f)
			else:
				_local_id += 1
				_add_hazard(0, _local_id, k, gp, f)
			message.emit("放下%s" % String(NAMES[k]), 0)
		"pulse":
			if online:
				net.send_item("pulse", {"p": _arr(Net.to_ue(xf.origin)), "d": _arr(Net.to_ue(f))})
			fx.pulse_ring(xf.origin, COLORS["pulse"], 34.0)
			message.emit("冲击波！", 0)
		"emp":
			if online:
				net.send_item("emp", {"p": _arr(Net.to_ue(xf.origin)), "d": _arr(Net.to_ue(f))})
			fx.emp_at(xf.origin, float(p["radius"]), float(p["expand"]))
			message.emit("电磁脉冲！", 0)
		"missile", "ice_shot", "rewind", "anvil", "thunder", "ink_bomb":
			# 打人的：房主按名次填 to，再回发一份给自己（Items 收到回发才画飞向谁）
			if online:
				net.send_item(k, {"p": _arr(Net.to_ue(xf.origin)), "d": _arr(Net.to_ue(f))})
			else:
				_local_id += 1
				on_event({"kind": k, "slot": 0, "id": _local_id, "p": _arr(Net.to_ue(xf.origin)), "d": _arr(Net.to_ue(f)), "to": []})
			message.emit("%s！" % String(NAMES[k]), 0)
		"bowling", "twister":
			var s0 := 0.0
			var lat0 := 0.0
			if track != null and track.length > 0.0:
				track.query(xf.origin, car.hint)
				s0 = fposmod(track.q_s, track.length)
				lat0 = clampf(track.q_lat, -30.0, 30.0)
			var sd := rng.randi() & 0x7FFFFFFF
			var j2 := {"kind": k, "slot": my_slot(), "id": 0, "p": _arr(Net.to_ue(xf.origin)), "d": _arr(Net.to_ue(f)),
				"s": snappedf(s0, 0.01), "lat": snappedf(lat0, 0.01), "seed": sd}
			if online:
				var js := net.send_item(k, {"p": j2["p"], "d": j2["d"], "s": j2["s"], "lat": j2["lat"], "seed": sd})
				if js.is_empty():
					return true
				j2["id"] = int(js["id"])
			else:
				_local_id += 1
				j2["id"] = _local_id
			_spawn_track(j2)
			message.emit("%s！" % String(NAMES[k]), 0)
	return true

# 自己用的道具报给房主（第 59 字节的效果位要有合法的 use 在前；v2.13 起房主核对后也转发给别人）
func _send_use(k: String, extra: Dictionary) -> Dictionary:
	if net != null and net.active():
		var f := {"item": k}
		f.merge(extra, true)
		return net.send_item("use", f)
	return {}

func _sfx(n: String, vol: float, pitch: float) -> void:
	if main != null and main.get("sfx") != null:
		(main.get("sfx") as Sfx).play(n, vol, pitch)

func _ground(p: Vector3, fallback_y: float) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 4, 0), p - Vector3(0, 14, 0), 1)
	var h := get_world_3d().direct_space_state.intersect_ray(q)
	return h.position if not h.is_empty() else Vector3(p.x, fallback_y, p.z)

static func _arr(v: Vector3) -> Array:
	return [snappedf(v.x, 0.001), snappedf(v.y, 0.001), snappedf(v.z, 0.001)]

static func _vec(a) -> Vector3:
	if a is Array and a.size() >= 3:
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return Vector3.ZERO

static func _slots(a) -> Array:
	var out: Array = []
	if a is Array:
		for x in a:
			if x is float or x is int:
				out.append(int(x))
	return out

# ------------------------------------------------------------------ 收到的事件
func consume_net(watching := false) -> void:
	if net == null:
		return
	while not net.item_in.is_empty():
		var j: Dictionary = net.item_in.pop_front()
		# 观战只更新远端车的牵引目标，不执行本车的拾取、受击等逻辑。
		if watching and (j.get("kind") != "use" or j.get("item") not in ["tow", "mega_nitro"]):
			continue
		on_event(j)

# 一个道具事件（房主转发来的 / 房主本机的；测试直接调）：画出来，作用到自己的车就中招
func on_event(j: Dictionary) -> void:
	var kind := String(j.get("kind", ""))
	var owner := int(j.get("slot", -1))
	match kind:
		"oil", "mine", "spikes", "glue", "fake_box", "barrier", "smoke":
			var dv := Net.to_g(_vec(j.get("d")))
			dv.y = 0.0
			_add_hazard(owner, int(j.get("id", 0)), kind, _reground(Net.to_g(_vec(j.get("p")))), dv.normalized() if dv.length() > 0.1 else Vector3.RIGHT)
		"pulse":
			_on_pulse(j)
		"emp":
			_on_emp(j)
		"missile", "ice_shot", "rewind", "anvil", "thunder", "ink_bomb":
			_on_target(j)
		"bowling", "twister":
			if owner != my_slot() or not (net != null and net.active()):
				_spawn_track(j)
		"use":
			_on_use(j)
		"hit":
			var key := "%d/%d" % [int(j.get("owner", -1)), int(j.get("target", 0))]
			dead[key] = true
			for i in range(hazards.size() - 1, -1, -1):
				if "%d/%d" % [int(hazards[i]["owner"]), int(hazards[i]["id"])] == key:
					_hazard_gone(hazards[i])
					_remove_hazard(i)
		"give":
			# 房主发来的道具：收到才算拿到。等了 1.5 秒后才到的也收（手里空着就收下，免得房主记着他有、他自己却没有）。
			# v2.14：顺手牵羊 / 恶作剧的宽限里收到的先过 x.give_filter（丢掉被偷的、换成哑炮）；拿着粘弹的“引爆”时先放着，引爆后进手里
			var it := String(j.get("item", ""))
			if net != null and int(j.get("to", -1)) == net.slot and KINDS.has(it):
				it = x.give_filter(it, int(j.get("box", 0)))
				if it != "" and held == "":
					_got(it)
				elif it != "" and held == "det":
					x.det_next = it
		_:
			x.on_event(j)                 # v2.14 的道具 26–45 和 det

# 别人用了自己用的道具（房主核对后转发）：一次性的画面（瞬移的两团闪光、弹簧、牵引光束连到谁）
func _on_use(j: Dictionary) -> void:
	var it := String(j.get("item", ""))
	var owner := int(j.get("slot", -1))
	stats["use_rx"] += 1
	stats["use_rx_" + it] = int(stats.get("use_rx_" + it, 0)) + 1
	match it:
		"warp":
			var p0 := Net.to_g(_vec(j.get("p")))
			var q0 := Net.to_g(_vec(j.get("q")))
			if p0 != Vector3.ZERO:
				fx.flash(p0 + Vector3(0, 0.8, 0), COLORS["warp"], 3.5, 0.5)
			if q0 != Vector3.ZERO:
				fx.flash(q0 + Vector3(0, 0.8, 0), COLORS["warp"], 3.5, 0.5)
		"spring":
			fx.spring_at(owner)
		"mega_nitro":
			# 牵引可能比超级氮气更晚结束。保留目标，等独立牵引位再出现。
			if tow_by.has(owner):
				tow_by[owner].require_bit = true
		"tow":
			var to := _slots(j.get("to"))
			tow_by[owner] = {
				"target": int(to[0]) if not to.is_empty() else -1,
				"until": Net.now() + pf("tow", "max_s", 4.0) + 0.5,
				"require_bit": j.get("after_mega", false) == true,
			}
		_:
			x.on_use(j)                   # v2.14：反弹镜、安全气囊、侧闪、哑炮

# ------------------------------------------------------------------ 打人的（受害者这一侧：按本地收到时刻 + 飞行时间生效）
func _on_target(j: Dictionary) -> void:
	var kind := String(j.get("kind", ""))
	var owner := int(j.get("slot", -1))
	var to := _slots(j.get("to"))
	var me := my_slot()
	var t := Net.now()
	var p0 := Net.to_g(_vec(j.get("p")))
	var d0 := Net.to_g(_vec(j.get("d")))
	d0.y = 0.0
	d0 = d0.normalized() if d0.length() > 0.1 else Vector3.RIGHT
	var fl := _flight(kind)
	stats["target_rx"] += 1
	if owner == me:
		stats["echo"] += 1
	if to.is_empty():
		stats["miss"] += 1
		fx.target_miss(kind, owner, p0, d0)
		return
	for s in to:
		fx.target_shot(kind, owner, p0, d0, int(s), fl)
		if int(s) == me and owner != me:
			pend.append([t + fl, kind, owner, int(j.get("id", 0))])

static func _flight(kind: String) -> float:
	match kind:
		"missile", "ice_shot", "rewind":
			return pf(kind, "flight", 0.6)
		"anvil":
			return pf(kind, "fall", 0.8)
		"thunder", "ink_bomb":
			return pf(kind, "delay", 0.2)
	return 0.5

# 自己被 owner 的 kind 打中（飞到了，eid = 那个事件的 id）：先看免疫 / 反弹镜 / 护盾，再按表施加。
# 反弹镜（规格14 §8.2 32）：免疫的根本不中、镜子不消耗；护盾和镜子都在时先镜子、护盾留着
func _victim(kind: String, owner: int, eid := 0) -> void:
	if car == null or _net_ghost:
		return
	if x.mirror_ready() and not x.immune():
		x.reflect(kind, owner, eid)
		return
	var p: Dictionary = prm(kind)
	var g := car.hit_guard(false)
	if g != Car.GUARD_HIT:
		_guarded(kind, g)
		return
	match kind:
		"missile":
			car.strike(float(p["speed_mul"]), float(p["vy"]), float(p["yaw"]), float(p["no_throttle"]))
		"ice_shot":
			car.hit_ice(float(p["freeze"]))
		"rewind":
			_rewind(float(p["back"]), float(p["keep_speed"]))
		"anvil":
			car.hit_anvil(float(p["speed_mul"]), float(p["no_throttle"]), float(p["squash"]), float(p["squash_s"]))
		"thunder":
			car.hit_thunder(float(p["speed_mul"]), float(p["no_throttle"]), float(p["dur"]), float(p["top"]), float(p["acc"]), float(p["shrink"]))
		"ink_bomb":
			fx.ink_splat(rng.randi_range(3, 4), float(p["cover"]), float(p["dur"]), minf(1.5, float(p["dur"]) * 0.3), rng.randi())
	_took(kind, owner)

func _took(kind: String, owner: int) -> void:
	stats["hit"] += 1
	stats["hit_" + kind] = int(stats.get("hit_" + kind, 0)) + 1
	last_hit = kind
	if owner >= 0 and owner != my_slot():
		message.emit("被 %s 的 %s 打中" % [_who(owner), String(NAMES.get(kind, kind))], 2)
	else:
		message.emit("中了%s！" % String(NAMES.get(kind, kind)), 2)

func _guarded(kind: String, g: int) -> void:
	if g == Car.GUARD_SHIELD:
		stats["blocked"] += 1
		stats["blocked_" + kind] = int(stats.get("blocked_" + kind, 0)) + 1
		fx.flash(car.global_position + Vector3(0, 0.8, 0), COLORS["shield"], 3.2, 0.45)
		message.emit("护盾挡下了%s" % String(NAMES.get(kind, kind)), 1)
	else:
		stats["immune"] += 1
		stats["immune_" + kind] = int(stats.get("immune_" + kind, 0)) + 1

func _who(s: int) -> String:
	if s == my_slot():
		return "你"
	if net != null:
		for pl in net.room.get("players", []):
			if int(pl.get("slot", -1)) == s:
				var nm := String(pl.get("name", ""))
				if nm != "":
					return nm
	return "玩家%d" % (s + 1)

# ------------------------------------------------------------------ 范围的
func _on_pulse(j: Dictionary) -> void:
	stats["pulse_rx"] += 1
	var p0 := Net.to_g(_vec(j.get("p")))
	var d := Net.to_g(_vec(j.get("d")))
	d.y = 0.0
	if d.length() < 0.1:
		return
	d = d.normalized()
	fx.pulse_ring(p0, COLORS["pulse"], 34.0)
	if _net_ghost or car == null or int(j.get("slot", -1)) == my_slot():
		return
	var pp: Dictionary = prm("pulse")
	var rel := car.global_position - p0
	var a := Vector2(rel.x, rel.z).dot(Vector2(d.x, d.z))
	var lat := (Vector2(rel.x, rel.z) - Vector2(d.x, d.z) * a).length()
	if a < -float(pp["near"]) and a > -float(pp["far"]) and lat < float(pp["lat0"]) + float(pp["lat_k"]) * absf(a) and absf(rel.y) < float(pp["dy"]):
		if car.item_hit("pulse", 1.0):
			_took("pulse", int(j.get("slot", -1)))
		else:
			_guarded("pulse", car.last_guard)

# 电磁脉冲：所有人画蓝色光球；收到时自己的车离 p 水平 < radius、高差 < dy（不含使用者本人）就断电
func _on_emp(j: Dictionary) -> void:
	var p: Dictionary = prm("emp")
	var p0 := Net.to_g(_vec(j.get("p")))
	fx.emp_at(p0, float(p["radius"]), float(p["expand"]))
	var owner := int(j.get("slot", -1))
	if _net_ghost or car == null or owner == my_slot():
		return
	var rel := car.global_position - p0
	if Vector2(rel.x, rel.z).length() >= float(p["radius"]) or absf(rel.y) >= float(p["dy"]):
		return
	var g := car.hit_guard(false)
	if g != Car.GUARD_HIT:
		_guarded("emp", g)
		return
	car.hit_emp(float(p["power_off"]), float(p["speed_mul"]))
	_took("emp", owner)

# ------------------------------------------------------------------ 沿赛道跑的（保龄球 / 小旋风）：各端按本地收到时刻起算位置
func _spawn_track(j: Dictionary) -> void:
	var kind := String(j.get("kind", ""))
	var sd := int(j.get("seed", 0))
	var sh := {"kind": kind, "owner": int(j.get("slot", -1)), "id": int(j.get("id", 0)), "t0": Net.now(),
		"s0": float(j.get("s", 0.0)), "lat0": float(j.get("lat", 0.0)), "phi": float(posmod(sd, 1000)) / 1000.0 * TAU,
		"hit": false, "node": fx.track_node(kind), "pos": Vector3.INF}
	shots.append(sh)

# 位置：保龄球从 (s, lat) 以 speed 往前滚、横向以 center_v 往中线靠（碰到护墙沿墙滚）；
# 小旋风以 speed 沿赛道移动（负数 = 往后），横向 = lat + sway × 半宽 × sin(2π·t / period + φ)
func track_pos(kind: String, s0: float, lat0: float, phi: float, t: float) -> Vector3:
	if track == null or track.length <= 0.0:
		return Vector3.INF
	var p: Dictionary = prm(kind)
	var s := s0 + float(p["speed"]) * t
	var lat := 0.0
	var lim := maxf(0.5, Track.ROAD_HW - 1.0)
	if kind == "bowling":
		lat = signf(lat0) * maxf(0.0, absf(lat0) - float(p["center_v"]) * t)
		lim = maxf(0.5, Track.ROAD_HW - float(p["radius"]))
	else:
		lat = lat0 + float(p["sway"]) * Track.ROAD_HW * sin(TAU * t / float(p["period"]) + phi)
	lat = clampf(lat, -lim, lim)
	return track.point(fposmod(s, track.length), lat)

func _shots_tick(t: float) -> void:
	var me := my_slot()
	for i in range(shots.size() - 1, -1, -1):
		var sh: Dictionary = shots[i]
		var kind := String(sh["kind"])
		var age := t - float(sh["t0"])
		if age > pf(kind, "max_s", 5.0):
			fx.release(sh["node"])
			shots.remove_at(i)
			continue
		var pos := track_pos(kind, float(sh["s0"]), float(sh["lat0"]), float(sh["phi"]), age)
		if pos == Vector3.INF:
			continue
		sh["pos"] = pos
		fx.track_move(sh["node"], kind, pos, age)
		# 中招：车中心离它水平 < hit_r；每个对每个人只算一次；发射者免疫
		if bool(sh["hit"]) or int(sh["owner"]) == me or _net_ghost or car == null:
			continue
		var rel := car.global_position - pos
		if Vector2(rel.x, rel.z).length() >= pf(kind, "hit_r", 3.0) or absf(rel.y) > 4.0:
			continue
		sh["hit"] = true
		var g := car.hit_guard(false)
		if g != Car.GUARD_HIT:
			_guarded(kind, g)
			continue
		var p: Dictionary = prm(kind)
		car.strike(float(p["speed_mul"]), float(p["vy"]), float(p["yaw"]), float(p["no_throttle"]))
		fx.flash(pos, COLORS[kind], 3.0, 0.4)
		_took(kind, int(sh["owner"]))

# ------------------------------------------------------------------ 地上的东西
func _add_hazard(owner: int, id: int, kind: String, pos: Vector3, dir := Vector3.RIGHT, extra := {}) -> void:
	if dead.has("%d/%d" % [owner, id]):
		return
	for h in hazards:
		if int(h["owner"]) == owner and int(h["id"]) == id:
			return
	# 每个人地上合计最多 3 个（含油渍 / 雷），再放就删掉他最早的那个（各端自己删）
	var mine_cnt := 0
	for h in hazards:
		if int(h["owner"]) == owner:
			mine_cnt += 1
	if mine_cnt >= PER_OWNER:
		for i in hazards.size():
			if int(hazards[i]["owner"]) == owner:
				_remove_hazard(i)
				break
	var ttl := OIL_TTL if kind == "oil" else (MINE_TTL if kind == "mine" else pf(kind, "ttl", 20.0))
	var d := Vector3(dir.x, 0.0, dir.z)
	d = d.normalized() if d.length() > 0.01 else Vector3.RIGHT
	# v2.14 的哨戒炮 / 大风扇 / 弹力蘑菇 / 牛群：节点和各自的状态由 Items214 建（extra 里补上）
	var node: Node3D = x.hazard_node(kind, pos, d, extra) if Items214.DROPS.has(kind) else fx.hazard_node(kind, pos, d)
	var hz := {"owner": owner, "id": id, "kind": kind, "pos": pos, "dir": d, "age": 0.0, "ttl": ttl, "node": node, "done": false, "state": 0}
	hz.merge(extra)
	hazards.append(hz)

# 收到的地面点按本地地面再贴一次（±0.5 米以内才贴）
func _reground(p: Vector3) -> Vector3:
	if not is_inside_tree():
		return p
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 0.6, 0), p - Vector3(0, 0.6, 0), 1)
	var h := get_world_3d().direct_space_state.intersect_ray(q)
	return h.position if not h.is_empty() else p

func _remove_hazard(i: int) -> void:
	fx.release(hazards[i]["node"])
	hazards.remove_at(i)

# 被吃掉 / 撞碎的那一下（所有人画）：假道具箱爆炸、路障墙碎片
func _hazard_gone(h: Dictionary) -> void:
	var hp: Vector3 = h["pos"]
	match String(h["kind"]):
		"fake_box":
			fx.explode(hp + Vector3(0, 1.0, 0), COLORS["fake_box"])
		"barrier":
			fx.debris(hp + Vector3(0, 0.7, 0), h["dir"], COLORS["barrier"])
		"sentry":
			fx.debris(hp + Vector3(0, 1.2, 0), h["dir"], COLORS["sentry"])

# 自己的车碰到地上的东西（自己放的 1.5 秒内对自己无效）。幽灵道具：地上的东西全当没有（不触发、不吃掉）；
# 无敌星 / inferno / hover：照样触发（油渍、雷、假道具箱、路障墙被吃掉 / 撞碎），只是不中招
func _check_hazards() -> void:
	var p := car.global_position
	var pp := _prev_pos if _prev_pos.is_finite() else p
	var right := car.global_transform.basis.z
	var me := my_slot()
	var in_glue := false
	var ghost_item := car.ghost_t > 0.0
	for i in range(hazards.size() - 1, -1, -1):
		if i >= hazards.size():
			continue
		var h: Dictionary = hazards[i]
		var kind := String(h["kind"])
		var age := float(h["age"])
		if kind == "smoke" or ghost_item:
			continue
		if kind == "mine" and age < MINE_ARM:
			continue
		if int(h["owner"]) == me and age < SELF_SAFE:
			continue
		var hp: Vector3 = h["pos"]
		var hd: Vector3 = h["dir"]
		var dv := Vector3(p.x - hp.x, 0.0, p.z - hp.z)
		var dy := p.y - hp.y
		var pr: Dictionary = prm(kind)
		match kind:
			"oil", "mine":
				if dv.length() > (OIL_R if kind == "oil" else MINE_R) or absf(dy) > 2.5:
					continue
				var side := 1.0 if dv.dot(Vector3(right.x, 0.0, right.z)) >= 0.0 else -1.0
				var took := car.item_hit(kind, side)
				_eat(i, h)
				if took:
					_took(kind, int(h["owner"]))
				else:
					_guarded(kind, car.last_guard)
			"spikes":
				# 垂直于 d 横在路上的长方形（宽 width、深 depth），车中心进去（高差 < 2 米）就爆胎；
				# 一步能走 0.8 米以上，按上一帧到这一帧的连线判“穿过”。同一条对同一个人只算一次
				if bool(h["done"]) or absf(dy) > 2.0:
					continue
				if not _crossed(pp, p, hp, hd, float(pr["depth"]) * 0.5, float(pr["width"]) * 0.5):
					continue
				h["done"] = true
				var g := car.hit_guard(true)
				if g != Car.GUARD_HIT:
					_guarded(kind, g)
					continue
				car.hit_spikes(float(pr["speed_mul"]), float(pr["dur"]), float(pr["top"]), float(pr["acc"]), float(pr["shake"]))
				fx.sparks_burst(p + Vector3(0, 0.3, 0), 18, Color(1.0, 0.7, 0.25))
				_took(kind, int(h["owner"]))
			"glue":
				# 进去那一下判护盾 / 免疫：挡下了这次进去就不算（出来再进去重新判）
				var inside := dv.length() < float(pr["radius"]) and absf(dy) < 2.5
				if not inside:
					h["state"] = 0
					continue
				if int(h["state"]) == 0:
					var g2 := car.hit_guard(true)
					h["state"] = 1 if g2 == Car.GUARD_HIT else 2
					if g2 != Car.GUARD_HIT:
						_guarded(kind, g2)
					else:
						_took(kind, int(h["owner"]))
				if int(h["state"]) == 1:
					in_glue = true
					car.glue_cap = float(pr["cap_v"])
					car.glue_t = float(pr["linger"])
			"fake_box":
				if dv.length() >= float(pr["radius"]) or absf(dy - 1.0) > 3.0:
					continue
				var g3 := car.hit_guard(false)
				_eat(i, h)
				if g3 != Car.GUARD_HIT:
					_guarded(kind, g3)
					continue
				car.strike(float(pr["speed_mul"]), float(pr["vy"]), float(pr["yaw"]), float(pr["no_throttle"]))
				_took(kind, int(h["owner"]))
			"barrier":
				# 车中心穿过墙线（离墙线 < 1 米、在宽度内）= 正面撞墙；有护盾 / 无敌的直接冲碎、没有惩罚
				if absf(dy) > 2.5 or not _crossed(pp, p, hp, hd, 1.0, float(pr["width"]) * 0.5):
					continue
				if car.bag_t > 0.0:
					_eat(i, h)                # 安全气囊（规格14 §8.2 35）：路障墙直接撞碎、不罚，气囊不消失
					continue
				var g4 := car.hit_guard(false)
				var vn := absf(car.linear_velocity.dot(hd))
				var away := hd * (-1.0 if (pp - hp).dot(hd) < 0.0 else 1.0)
				_eat(i, h)
				if g4 != Car.GUARD_HIT:
					_guarded(kind, g4)
					continue
				car.hit_barrier(vn * float(pr["hit_k"]), away)
				_took(kind, int(h["owner"]))
	car.glue_in = in_glue

# 上一帧 a → 这一帧 b 的车中心有没有进到 / 穿过以 c 为中心、法线 n（水平单位向量）的长方形：沿 n 半深 half_d、横向半宽 half_w
static func _crossed(a: Vector3, b: Vector3, c: Vector3, n: Vector3, half_d: float, half_w: float) -> bool:
	var r := Vector3(-n.z, 0.0, n.x)
	var ua := Vector3(a.x - c.x, 0.0, a.z - c.z).dot(n)
	var ub := Vector3(b.x - c.x, 0.0, b.z - c.z).dot(n)
	var wb := Vector3(b.x - c.x, 0.0, b.z - c.z).dot(r)
	if absf(ub) <= half_d and absf(wb) <= half_w:
		return true
	if (ua < -half_d and ub > half_d) or (ua > half_d and ub < -half_d):
		# 一步跨过去了：看跨的那一点在不在宽度内
		var k := (0.0 - ua) / (ub - ua)
		var wa := Vector3(a.x - c.x, 0.0, a.z - c.z).dot(r)
		return absf(lerpf(wa, wb, k)) <= half_w
	return false

# 吃掉 / 撞碎地上的东西：发 hit（房主核对后转发，所有人删掉），本机先删
func _eat(i: int, h: Dictionary) -> void:
	if net != null and net.active():
		net.send_item("hit", {"target": int(h["id"]), "owner": int(h["owner"])})
	dead["%d/%d" % [int(h["owner"]), int(h["id"])]] = true
	_hazard_gone(h)
	_remove_hazard(i)

# 无敌星撞飞（被撞的人自己判）：别人的无敌星离自己水平 < hit_r、高差 < hit_dy，同一辆对同一个人 cooldown 秒一次
func _star_ram(t: float) -> void:
	if car.ghost_t > 0.0:
		return
	var pups := puppets()
	var sp: Dictionary = prm("star")
	var p := car.global_position
	for s in pups:
		var pz: Puppet = pups[s]
		if not pz.visible or (pz.fx & 16) == 0:
			continue
		var rel := p - pz.global_position
		if Vector2(rel.x, rel.z).length() >= float(sp["hit_r"]) or absf(rel.y) >= float(sp["hit_dy"]):
			continue
		if t - float(_star_cd.get(s, -1e9)) < float(sp["cooldown"]):
			continue
		_star_cd[s] = t
		var g := car.hit_guard(false)
		if g != Car.GUARD_HIT:
			_guarded("star", g)
			continue
		var aw := Vector3(rel.x, 0.0, rel.z)
		aw = aw.normalized() if aw.length() > 0.1 else car.global_transform.basis.z
		car.strike(float(sp["victim_speed"]), float(sp["victim_vy"]), float(sp["victim_yaw"]), float(sp["victim_no_throttle"]), aw * float(sp["victim_side"]))
		fx.flash(p + Vector3(0, 0.8, 0), COLORS["star"], 3.0, 0.35)
		_took("star", int(s))

# ------------------------------------------------------------------ 牵引光束（用的人自己）
# 前车：按本地看到的比赛进度，在自己前面、差距 ≤ max_gap 米里最近的一辆（没冲线的）
func _tow_find() -> int:
	var my := _my_prog()
	if my == -INF:
		return -1
	var best := -1
	var gap_best := pf("tow", "max_gap", 300.0) + 0.001
	var recs := _others()
	for s in recs:
		var r: Dictionary = recs[s]
		if bool(r.get("fin", false)):
			continue
		var gap := float(r["dist"]) - my
		if gap > 0.0 and gap < gap_best:
			gap_best = gap
			best = int(s)
	return best

# 别人最近一条车辆记录（槽 -> {dist, pos(Godot), fin}）；测试用 test_recs
func _others() -> Dictionary:
	if not test_recs.is_empty():
		return test_recs
	var out := {}
	if net == null or not net.active():
		return out
	for s in net.tracks:
		var sn: Array = net.tracks[s]["snaps"]
		if sn.is_empty():
			continue
		var last: Dictionary = sn[-1]
		var rec: Dictionary = last.get("rec", {})
		out[int(s)] = {"dist": float(rec.get("dist", 0.0)), "pos": last["pos"], "fin": (int(rec.get("flags", 0)) & Net.F_FINISHED) != 0}
	return out

func _my_prog() -> float:
	if test_prog != INF:
		return test_prog
	var sc: Variant = main.get("score") if main != null else null
	if sc is Score and track != null:
		return (sc as Score).progress_m(track)
	return -INF

# 牵引中：每个物理帧按赛道切线给加速度，离前车 < stop_gap 米（或前车不见了）就结束
func _tow_tick() -> void:
	if car.tow_t <= 0.0:
		if _tow_tgt >= 0:
			_tow_tgt = -1
			car.tow_v = Vector3.ZERO
		return
	var recs := _others()
	if _tow_tgt < 0 or not recs.has(_tow_tgt) or track == null:
		car.tow_end()
		_tow_tgt = -1
		return
	var gap := float(recs[_tow_tgt]["dist"]) - _my_prog()
	if gap < pf("tow", "stop_gap", 10.0):
		car.tow_end()
		_tow_tgt = -1
		return
	track.query(car.global_position, car.hint)
	car.tow_v = Vector3(track.q_dir.x, 0.0, track.q_dir.y).normalized() * pf("tow", "acc", 11.0)

func tow_target() -> int:
	return _tow_tgt if car != null and car.tow_t > 0.0 else -1

# ------------------------------------------------------------------ 沿赛道挪车（瞬移 / 时光弹）：保持横向偏移（收在路面半宽 − 1.5 内），车头沿赛道。
# 竞速（有门，规格14 §1.11）：从自己的进度换成的样条位置加减距离，不跨门 0（往前最远门 0 前 30 m，往后最远门 0 后 30 m），
# 放好后按新位置重算门的状态、b_ref 重新取（RaceGates.warp_s / warp_done）。非竞速照旧：按离车最近的样条点，Score 的 half_passed / last_s 按新位置改。
# 不发联机幽灵位：房主按放宽的“传送”窗口不查这一下（规格13 §1.4）；本机 0.6 秒内不和别人的车碰撞，免得正好落在别人车里
func _warp(dist: float, margin: float) -> bool:
	if track == null or track.length <= 0.0:
		return false
	var sc := _score()
	track.query(car.global_position, car.hint)
	var lat := track.q_lat
	if sc != null and sc.race.on:
		_place_s(sc.race.warp_s(dist), lat, car.speed)
		return true
	var d := _lap_d()
	var goal := d + dist
	if sc != null and sc.laps_total > 0 and sc.lap >= sc.laps_total:
		goal = maxf(minf(goal, track.length - margin), d)       # 最后一圈：最远到终点线前 margin 米
	_place_track(goal, lat, car.speed)
	return true

func _rewind(back: float, keep: float) -> void:
	if track == null or track.length <= 0.0:
		return
	var p0 := car.global_position
	var sc := _score()
	track.query(car.global_position, car.hint)
	var lat := track.q_lat
	if sc != null and sc.race.on:
		_place_s(sc.race.warp_s(-back), lat, car.speed * keep)
	else:
		_place_track(_lap_d() - back, lat, car.speed * keep)
	car.hit_t = maxf(car.hit_t, 0.8)
	fx.flash(p0 + Vector3(0, 0.8, 0), COLORS["rewind"], 4.0, 0.5)
	fx.flash(car.global_position + Vector3(0, 0.8, 0), COLORS["rewind"], 4.0, 0.6)
	fx.rewind_hud(1.2)

# 自己在这一圈里的位置（米），和 Score.progress_m 同一规则：还没过半圈时，起点线后面算负数
func _lap_d() -> float:
	var sc: Variant = main.get("score") if main != null else null
	track.query(car.global_position, car.hint)
	var s := track.q_s
	if sc is Score and not (sc as Score).half_passed and s > track.length * 0.75:
		return s - track.length
	return s

func _score() -> Score:
	var sc: Variant = main.get("score") if main != null else null
	return (sc as Score) if sc is Score else null

# 竞速：放到样条 ss 米处、横向 lat，按新位置重算门的状态（规格14 §1.11）
func _place_s(ss: float, lat: float, spd: float) -> void:
	var lim := maxf(0.0, Track.ROAD_HW - 1.5)
	var la := clampf(lat, -lim, lim)
	var p := track.point(ss, la)
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 4, 0), p - Vector3(0, 12, 0), 1)
	var hh := get_world_3d().direct_space_state.intersect_ray(q)
	if not hh.is_empty():
		p.y = (hh["position"] as Vector3).y
	car.teleport(p + Vector3(0, 0.1, 0), track.yaw_s(ss), Chaos.dir3(track, ss, la) * spd)
	var sc := _score()
	if sc != null:
		sc.bank()
		sc.race.warp_done(ss, car.global_position, car.teleports)
	var cm: Variant = main.get("cam") if main != null else null
	if cm is Cam:
		(cm as Cam).snap()
	no_bump_until = Net.now() + 0.6
	_prev_pos = Vector3.INF

# 非竞速：放到这一圈 goal 米处、横向 lat（可以为负 = 起点线后面；≥ 赛道长 = 往前跨过起点线，下一帧照常记一圈）
func _place_track(goal: float, lat: float, spd: float) -> void:
	var L := track.length
	goal = clampf(goal, -L * 0.24, L * 1.2)
	var s := fposmod(goal, L)
	var lim := maxf(0.0, Track.ROAD_HW - 1.5)
	var la := clampf(lat, -lim, lim)
	var p := track.point(s, la)
	track.query(p, -1)
	var yaw := atan2(track.q_dir.y, track.q_dir.x)
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0, 4, 0), p - Vector3(0, 12, 0), 1)
	var hh := get_world_3d().direct_space_state.intersect_ray(q)
	if not hh.is_empty():
		p.y = (hh["position"] as Vector3).y
	# 速度沿赛道带坡度（只给水平速度，下坡路段车会先飞出去一段）
	car.teleport(p + Vector3(0, 0.1, 0), yaw, Chaos.dir3(track, s, la) * spd)
	var sc: Variant = main.get("score") if main != null else null
	if sc is Score:
		var scr := sc as Score
		scr.bank()
		if goal >= L:
			scr.half_passed = true            # last_s 留着上一帧的（> 0.75 圈），下一帧 Score.update 照常记一圈
		else:
			scr.half_passed = goal >= L * 0.4
			scr.last_s = s
	var cm: Variant = main.get("cam") if main != null else null
	if cm is Cam:
		(cm as Cam).snap()
	no_bump_until = Net.now() + 0.6
	_prev_pos = Vector3.INF

# ------------------------------------------------------------------ 画面（每帧）
func _process(dt: float) -> void:
	for b in boxes:
		var n: Node3D = b["node"]
		var up := float(b["t"]) <= 0.0
		n.visible = up
		if up:
			n.rotation = Vector3(0.35, n.rotation.y + dt * 1.6, 0.25)
			n.position.y = float(b["pos"].y) + 0.12 * sin(Time.get_ticks_msec() * 0.003 + float(b["pos"].x))
	for h in hazards:
		fx.hazard_tick(h, dt)
	if car == null:
		return
	# 自己的车：护盾 / 氮气 / 超级氮气 / 无敌星 / 幽灵 / 牵引光束 / 被打中冒烟；别人的车按车辆记录第 59 字节
	fx.cars_tick(dt)
