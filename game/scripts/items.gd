class_name Items
extends Node3D
# 联机竞速道具（规则见 UE 工程 Tools/net/LAN_PROTOCOL.md “道具”，和 Windows 版同一套）。
# 每个客户端只管自己的车：自己判断有没有被打中、施加效果；拿到什么道具由房主决定（防止改包刷道具）：
# 开过箱子发 pick 给房主，等房主回 give（1.5 秒没等到就当没捡到）才算拿到；用道具一律报给房主核对（氮气 / 护盾发 use）。
# 房主本机捡箱子走同一套判定和抽取（Net._host_item），房主核对别人的道具事件也在 Net 里（手里道具、距离、冷却，不过的丢掉并记违规）。
# 别人只通过 ITEM 事件（地上放了油渍 / 雷、冲击波、谁吃掉了哪个）和车辆记录第 59 字节（氮气 / 护盾 / 被打中）知道。

signal message(text: String, kind: int)      # HUD 提示：0 普通 1 好事 2 坏事

const KINDS := ["nitro", "oil", "mine", "pulse", "shield"]
const NAMES := {"nitro": "氮气", "oil": "油渍", "mine": "震荡雷", "pulse": "冲击波", "shield": "护盾"}
const HINTS := {"nitro": "1.8 秒猛加速", "oil": "丢在身后，压上去的车打滑", "mine": "丢在身后，碰到的车被震飞减速",
	"pulse": "打身后 34 米内的车", "shield": "挡掉下一次攻击"}
const COLORS := {"nitro": Color(0.35, 0.75, 1.0), "oil": Color(0.55, 0.35, 0.95), "mine": Color(1.0, 0.32, 0.22),
	"pulse": Color(0.3, 1.0, 0.85), "shield": Color(0.45, 0.85, 1.0)}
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

const BOX_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform float hue = 0.0;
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
varying float h;
void vertex() { h = clamp(0.5 + VERTEX.y / 1.2, 0.0, 1.0); }
void fragment() {
	vec3 c = mix(vec3(1.0, 0.95, 0.9), vec3(0.15, 0.45, 1.0), h);
	ALBEDO = c * (1.0 - h * 0.85) * 1.6 * a * (0.8 + 0.2 * sin(TIME * 47.0));
}
"""

const RING_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add;
uniform float a = 1.0;
void fragment() { ALBEDO = vec3(0.25, 1.0, 0.85) * 1.4 * a; }
"""

var main: Node
var net: Net
var car: Car
var on := false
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
var hazards: Array = []           # {owner, id, kind, pos, age, node}
var pulses: Array = []            # {node, t}
var dead := {}                    # 已经被吃掉的地上道具 "owner/id"（对方的放置事件晚到也不再生成）
var stats := {"picked": 0, "used": 0, "hit": 0, "blocked": 0, "pulse_rx": 0}
var rng := RandomNumberGenerator.new()
var _box_mesh: BoxMesh
var _box_mat: ShaderMaterial
# 油渍 / 雷 / 冲击波的网格和材质在 _ready 里预建（比赛中第一次出现才建，手机上会现编着色器卡一下），start() 时各画 2 帧预热
var _oil_mesh: CylinderMesh
var _oil_mat: ShaderMaterial      # 所有油渍共用（没有每个不同的参数）
var _mine_mesh: CylinderMesh
var _mine_mat: ShaderMaterial     # 雷每个复制一份（armed 参数各自不同）
var _ring_mesh: TorusMesh
var _ring_mat: ShaderMaterial     # 冲击波每个复制一份（a 参数各自不同）
var _local_fx := {}
var _pup_fx := {}                 # 槽 -> 特效节点
var _smoke_t := 0.0
var force_next := ""              # 测试：房主抽给任何人（含自己）的下一个道具固定给这个

func _init() -> void:
	_held_x = Guard.mix("")

func _ready() -> void:
	rng.randomize()
	_box_mesh = BoxMesh.new()
	_box_mesh.size = Vector3(1.1, 1.1, 1.1)
	_box_mat = Mats.make("item_box", BOX_SHADER)
	_oil_mesh = CylinderMesh.new()
	_oil_mesh.top_radius = OIL_R
	_oil_mesh.bottom_radius = OIL_R
	_oil_mesh.height = 0.02
	_oil_mesh.radial_segments = 40
	_oil_mesh.rings = 1
	_oil_mat = Mats.make("item_oil", OIL_SHADER)
	_mine_mesh = CylinderMesh.new()
	_mine_mesh.top_radius = 0.34
	_mine_mesh.bottom_radius = 0.46
	_mine_mesh.height = 0.22
	_mine_mesh.radial_segments = 20
	_mine_mat = Mats.make("item_mine", MINE_SHADER)
	_ring_mesh = TorusMesh.new()
	_ring_mesh.inner_radius = 0.92
	_ring_mesh.outer_radius = 1.0
	_ring_mesh.rings = 48
	_ring_mesh.ring_segments = 6
	_ring_mat = Mats.make("item_ring", RING_SHADER)
	_local_fx = _make_fx()
	# 房主抽道具用这里的 draw_item（带 force_next）
	if net != null:
		net.roll_fn = draw_item

# ------------------------------------------------------------------ 一局开始 / 结束
# 本局 12 个道具箱的位置（Godot 坐标，赛道面上，没加 1 米）：每圈 3 排（s = L × 0.20 / 0.50 / 0.80），每排横向 −4.5 −1.5 +1.5 +4.5，
# 超过“护墙半宽 − 1.5 米”的收到这个值。编号 box = 排 × 4 + 列。房主也拿它核对 pick（离箱子 < 12 米）
static func box_points(track: Track, wall_lat: float) -> Array:
	var out: Array = []
	if track == null or track.length <= 0.0:
		return out
	var lim := wall_lat - 1.5 if wall_lat > 3.0 else 99.0
	for row in BOX_ROWS:
		var s: float = track.length * float(row)
		for lat in BOX_LATS:
			out.append(track.point(s, clampf(float(lat), -lim, lim)))
	return out

func start(track: Track, wall_lat: float) -> void:
	stop()
	if track == null:
		return
	on = true
	var space := get_world_3d().direct_space_state
	for bp in box_points(track, wall_lat):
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
	_warmup()

# 预热：油渍、雷、冲击波、护盾 / 氮气特效各画 2 帧（放在镜头前方很小一个，几乎看不见），让着色器在倒计时里编好，
# 不要等比赛中第一次出现时才编（手机上会卡一下）
func _warmup() -> void:
	var cam := get_viewport().get_camera_3d()
	var at: Vector3 = cam.global_transform * Vector3(0.0, -0.4, -3.0) if cam != null else (car.global_position + Vector3(0, 1, 0) if car != null else Vector3.ZERO)
	var shield: MeshInstance3D = _local_fx["shield"]
	var flame: MeshInstance3D = _local_fx["flames"][0]
	var nodes: Array = []
	for pair in [[_oil_mesh, _oil_mat], [_mine_mesh, _mine_mat], [_ring_mesh, _ring_mat], [shield.mesh, shield.material_override], [flame.mesh, flame.material_override]]:
		var mi := MeshInstance3D.new()
		mi.mesh = pair[0]
		mi.material_override = pair[1]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.top_level = true
		add_child(mi)
		mi.global_position = at
		mi.scale = Vector3.ONE * 0.02
		nodes.append(mi)
	for _f in 2:
		await get_tree().process_frame
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()

func stop() -> void:
	on = false
	held = ""
	wait_t = 0.0
	clear_t = 0.0
	for b in boxes:
		b["node"].queue_free()
	boxes.clear()
	for h in hazards:
		h["node"].queue_free()
	hazards.clear()
	for p in pulses:
		p["node"].queue_free()
	pulses.clear()
	dead.clear()
	if car != null:
		car.clear_items()

# ------------------------------------------------------------------ 每个物理帧（比赛中）
func tick(dt: float, ghost: bool) -> void:
	if not on or car == null:
		return
	held_t += dt
	clear_t = 0.0 if ghost else clear_t + dt
	if wait_t > 0.0:
		wait_t = maxf(0.0, wait_t - dt)
	_consume_net(ghost)
	for i in range(hazards.size() - 1, -1, -1):
		var h: Dictionary = hazards[i]
		h["age"] = float(h["age"]) + dt
		if float(h["age"]) > (OIL_TTL if h["kind"] == "oil" else MINE_TTL):
			_remove_hazard(i)
	if not ghost:
		_check_hazards()
	var p := car.global_position
	var online := net != null and net.items_on()
	for i in boxes.size():
		var b: Dictionary = boxes[i]
		if float(b["t"]) > 0.0:
			b["t"] = float(b["t"]) - dt
			continue
		# 身上有道具、正在等房主发道具、幽灵状态时不捡：直接穿过，箱子也不消失。
		# 联机时幽灵刚结束 0.25 秒内也不捡：车辆记录 30Hz 发，房主手里那条可能还带幽灵位，pick 会被判“幽灵状态”
		if ghost or (online and clear_t < 0.25) or held != "" or wait_t > 0.0:
			continue
		var bp: Vector3 = b["pos"]
		if Vector2(p.x - bp.x, p.z - bp.z).length() < BOX_R and absf(p.y - (bp.y - 1.0)) < 3.0:
			b["t"] = BOX_RESPAWN       # 只在本机消失 5 秒
			_pick(i)

# 捡到第 i 个箱子：联机时发 pick 给房主、等 give（房主自己捡也走同一套核对和抽取）；离线（测试）直接本机抽
func _pick(i: int) -> void:
	if net != null and net.items_on():
		wait_t = 1.5
		net.send_item("pick", {"box": i})
		return
	_got(draw_item(1, 1))

func _got(it: String) -> void:
	held = it
	held_t = 0.0
	wait_t = 0.0
	stats["picked"] += 1
	message.emit("获得道具：%s" % NAMES[it], 1)

# 房主抽道具（Net 回调）：测试用的 force_next 优先，否则按名次权重
func draw_item(rank: int, n: int) -> String:
	if force_next != "":
		var k := force_next
		force_next = ""
		return k
	return roll_item(rank, n, rng.randf())

# 按名次 r（共 n 人）抽：f = (r − 1) / max(1, n − 1)，0 = 第一、1 = 最后；u 是 [0, 1) 的随机数
static func roll_item(rank: int, n: int, u: float) -> String:
	var f := float(rank - 1) / maxf(1.0, float(n - 1))
	var w := [8.0 + 36.0 * f, 30.0 - 18.0 * f, 26.0 - 16.0 * f, 14.0 + 8.0 * f, 22.0 - 10.0 * f]
	var tot := 0.0
	for x in w:
		tot += float(x)
	var r := u * tot
	for i in w.size():
		r -= float(w[i])
		if r <= 0.0:
			return String(KINDS[i])
	return String(KINDS[0])

# ------------------------------------------------------------------ 使用
func use() -> bool:
	if not on or held == "" or car == null:
		return false
	var k := held
	held = ""
	stats["used"] += 1
	var xf := car.global_transform
	var f := xf.basis.x
	f.y = 0.0
	f = f.normalized() if f.length() > 0.01 else Vector3.RIGHT
	match k:
		"nitro", "shield":
			if k == "nitro":
				car.use_nitro()
				message.emit("氮气！", 1)
			else:
				car.use_shield()
				message.emit("护盾 8 秒", 1)
			# 报给房主核对（第 59 字节的氮气 / 护盾位要有合法的 use 在前）
			if net != null and net.active():
				net.send_item("use", {"item": k})
		"oil", "mine":
			var gp := _ground(xf.origin - f * (OIL_BACK if k == "oil" else MINE_BACK), xf.origin.y)
			var j := net.send_item(k, {"p": _arr(Net.to_ue(gp))})
			if not j.is_empty():
				_add_hazard(int(j["slot"]), int(j["id"]), k, gp)
			message.emit("丢下%s" % NAMES[k], 0)
		"pulse":
			net.send_item("pulse", {"p": _arr(Net.to_ue(xf.origin)), "d": _arr(Net.to_ue(f))})
			_spawn_pulse(xf.origin)
			message.emit("冲击波！", 0)
	return true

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

# ------------------------------------------------------------------ 收到的事件
func _consume_net(ghost: bool) -> void:
	if net == null:
		return
	while not net.item_in.is_empty():
		var j: Dictionary = net.item_in.pop_front()
		var kind := String(j.get("kind", ""))
		match kind:
			"oil", "mine":
				_add_hazard(int(j.get("slot", 0)), int(j.get("id", 0)), kind, Net.to_g(_vec(j.get("p"))))
			"pulse":
				_on_pulse(j, ghost)
			"hit":
				var key := "%d/%d" % [int(j.get("owner", -1)), int(j.get("target", 0))]
				dead[key] = true
				for i in range(hazards.size() - 1, -1, -1):
					if "%d/%d" % [int(hazards[i]["owner"]), int(hazards[i]["id"])] == key:
						_remove_hazard(i)
			"give":
				# 房主发来的道具：收到才算拿到。等了 1.5 秒后才到的也收（手里空着就收下，免得房主记着他有、他自己却没有）
				var it := String(j.get("item", ""))
				if int(j.get("to", -1)) == net.slot and held == "" and KINDS.has(it):
					_got(it)

func _on_pulse(j: Dictionary, ghost: bool) -> void:
	stats["pulse_rx"] += 1
	var p0 := Net.to_g(_vec(j.get("p")))
	var d := Net.to_g(_vec(j.get("d")))
	d.y = 0.0
	if d.length() < 0.1:
		return
	d = d.normalized()
	_spawn_pulse(p0)
	if ghost or car == null:
		return
	var rel := car.global_position - p0
	var a := Vector2(rel.x, rel.z).dot(Vector2(d.x, d.z))
	var lat := (Vector2(rel.x, rel.z) - Vector2(d.x, d.z) * a).length()
	if a < -2.0 and a > -34.0 and lat < 7.0 + 0.15 * absf(a) and absf(rel.y) < 6.0:
		if car.item_hit("pulse", 1.0):
			stats["hit"] += 1
			message.emit("被冲击波击中！", 2)
		else:
			stats["blocked"] += 1
			message.emit("护盾挡下了冲击波", 1)

func _check_hazards() -> void:
	var p := car.global_position
	var right := car.global_transform.basis.z
	for i in range(hazards.size() - 1, -1, -1):
		var h: Dictionary = hazards[i]
		var kind := String(h["kind"])
		var age := float(h["age"])
		if kind == "mine" and age < MINE_ARM:
			continue
		if net != null and int(h["owner"]) == net.slot and age < SELF_SAFE:
			continue
		var hp: Vector3 = h["pos"]
		var dv := Vector3(p.x - hp.x, 0.0, p.z - hp.z)
		if dv.length() > (OIL_R if kind == "oil" else MINE_R) or absf(p.y - hp.y) > 2.5:
			continue
		var side := 1.0 if dv.dot(Vector3(right.x, 0.0, right.z)) >= 0.0 else -1.0
		var took := car.item_hit(kind, side)
		if net != null:
			net.send_item("hit", {"target": int(h["id"]), "owner": int(h["owner"])})
		dead["%d/%d" % [int(h["owner"]), int(h["id"])]] = true
		_remove_hazard(i)
		if took:
			stats["hit"] += 1
			message.emit("压上油渍，打滑！" if kind == "oil" else "被震荡雷击中！", 2)
		else:
			stats["blocked"] += 1
			message.emit("护盾挡下了%s" % NAMES[kind], 1)

# ------------------------------------------------------------------ 地上的道具
func _add_hazard(owner: int, id: int, kind: String, pos: Vector3) -> void:
	if dead.has("%d/%d" % [owner, id]):
		return
	for h in hazards:
		if int(h["owner"]) == owner and int(h["id"]) == id:
			return
	var mine_cnt := 0
	for h in hazards:
		if int(h["owner"]) == owner:
			mine_cnt += 1
	if mine_cnt >= PER_OWNER:
		for i in hazards.size():
			if int(hazards[i]["owner"]) == owner:
				_remove_hazard(i)
				break
	var mi := MeshInstance3D.new()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if kind == "oil":
		mi.mesh = _oil_mesh
		mi.material_override = _oil_mat
		mi.position = pos + Vector3(0, 0.035, 0)
	else:
		mi.mesh = _mine_mesh
		mi.material_override = _mine_mat.duplicate()
		mi.position = pos + Vector3(0, 0.11, 0)
	mi.rotation.y = rng.randf() * TAU
	add_child(mi)
	hazards.append({"owner": owner, "id": id, "kind": kind, "pos": pos, "age": 0.0, "node": mi})

func _remove_hazard(i: int) -> void:
	hazards[i]["node"].queue_free()
	hazards.remove_at(i)

func _spawn_pulse(p: Vector3) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = _ring_mesh
	mi.material_override = _ring_mat.duplicate()
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = p + Vector3(0, 0.6, 0)
	add_child(mi)
	pulses.append({"node": mi, "t": 0.0})

# ------------------------------------------------------------------ 画面
func _make_fx() -> Dictionary:
	var root := Node3D.new()
	root.top_level = true
	root.visible = false
	add_child(root)
	var sh := MeshInstance3D.new()
	var sp := SphereMesh.new()
	sp.radius = 1.0
	sp.height = 2.0
	sp.radial_segments = 32
	sp.rings = 16
	sh.mesh = sp
	sh.material_override = Mats.make("item_glow", GLOW_SHADER)
	sh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sh.scale = Vector3(2.85, 1.25, 1.55)
	sh.position = Vector3(0, 0.75, 0)
	root.add_child(sh)
	var flames: Array = []
	for side in [-0.38, 0.38]:
		var fl := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.0
		cm.bottom_radius = 0.17
		cm.height = 1.2
		cm.radial_segments = 10
		cm.rings = 1
		fl.mesh = cm
		fl.material_override = Mats.make("item_flame", FLAME_SHADER)
		fl.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		fl.rotation.z = PI * 0.5        # 圆柱轴 +Y 转到 −X（车尾方向）：粗的一头贴着排气口，细的一头朝后
		fl.position = Vector3(-2.85, 0.42, side)
		root.add_child(fl)
		flames.append(fl)
	return {"root": root, "shield": sh, "flames": flames}

func _apply_fx(nodes: Dictionary, xf: Transform3D, bits: int, rear: float) -> void:
	var root: Node3D = nodes["root"]
	var any := (bits & 3) != 0
	root.visible = any
	if not any:
		return
	root.global_transform = xf
	(nodes["shield"] as Node3D).visible = (bits & 2) != 0
	for fl in nodes["flames"]:
		var n: Node3D = fl
		n.visible = (bits & 1) != 0
		n.position.x = -rear - 0.6
		var k := 0.8 + 0.35 * sin(Time.get_ticks_msec() * 0.05 + n.position.z * 9.0)
		n.scale = Vector3(1.0, k, 1.0)

func _process(dt: float) -> void:
	for b in boxes:
		var n: Node3D = b["node"]
		var up := float(b["t"]) <= 0.0
		n.visible = up
		if up:
			n.rotation = Vector3(0.35, n.rotation.y + dt * 1.6, 0.25)
			n.position.y = float(b["pos"].y) + 0.12 * sin(Time.get_ticks_msec() * 0.003 + float(b["pos"].x))
	for h in hazards:
		if h["kind"] == "mine":
			var m: ShaderMaterial = (h["node"] as MeshInstance3D).material_override
			m.set_shader_parameter("armed", 1.0 if float(h["age"]) >= MINE_ARM else 0.0)
	for i in range(pulses.size() - 1, -1, -1):
		var pz: Dictionary = pulses[i]
		pz["t"] = float(pz["t"]) + dt
		var u := float(pz["t"]) / 0.5
		var node: MeshInstance3D = pz["node"]
		if u >= 1.0:
			node.queue_free()
			pulses.remove_at(i)
			continue
		var s := lerpf(2.0, 34.0, u)
		node.scale = Vector3(s, 6.0, s)
		(node.material_override as ShaderMaterial).set_shader_parameter("a", (1.0 - u) * (1.0 - u))
	if car == null:
		return
	# 自己的车：护盾 / 氮气
	var rear: float = float(car.info.get("length", 4.5)) * 0.5
	_apply_fx(_local_fx, car.visual_xf(), car.fx_bits(), rear)
	# 别人的车：按车辆记录第 59 字节
	var pups: Dictionary = main.puppets if main != null else {}
	for s in _pup_fx.keys():
		if not pups.has(s):
			(_pup_fx[s]["root"] as Node3D).queue_free()
			_pup_fx.erase(s)
	_smoke_t += dt
	var puff := _smoke_t > 0.08
	if puff:
		_smoke_t = 0.0
	for s in pups:
		var pp: Node3D = pups[s]
		var bits: int = pp.fx if pp.visible else 0
		if bits == 0 and not _pup_fx.has(s):
			continue
		if not _pup_fx.has(s):
			_pup_fx[s] = _make_fx()
		var pinfo: Dictionary = pp.info
		_apply_fx(_pup_fx[s], pp.global_transform, bits, float(pinfo.get("length", 4.5)) * 0.5)
		if (bits & 4) != 0 and puff and main.fx != null:
			main.fx.burst(pp.global_position + Vector3(0, 0.4, 0), 2.0)
	if car.hit_t > 0.0 and puff and main != null and main.fx != null:
		main.fx.burst(car.global_position + Vector3(0, 0.4, 0), 2.0)
