class_name GateMarks
extends Node3D
# 检查点的三维标记（规格14 §1.13）：下一个门两端各一根柱子 + 往上的高光柱（远处也看得见、不受雾影响），下下个门淡显；没有碰撞。
# hidden 的点区（折返点）不画；不 hidden 的点区画在中心一根高光柱。main 换图时 setup(cp)，每帧 show_for(score.race)（不在比赛里传 null）。
# 节点、网格、材质预先建好（两套：下一个门 / 下下个门），比赛中只改变换和可见性。

const BEAM_H := 160.0
const PILLAR_H := 7.0
const COL := Color(1.0, 0.78, 0.28)
const BEAM_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add, fog_disabled;
uniform vec3 col : source_color = vec3(1.0, 0.78, 0.28);
uniform float a = 1.0;
uniform float hh = 80.0;
varying float hy;
void vertex() { hy = VERTEX.y; }
void fragment() {
	float u = clamp((hy + hh) / (2.0 * hh), 0.0, 1.0);
	float f = (1.0 - u) * (1.0 - u);
	ALBEDO = col * a * (0.25 + 1.4 * f);
}
"""

var cp: Checkpoints = null
var _sets: Array = []            # [{"pil": [MeshInstance3D, ...], "beam": [...], "mb": ShaderMaterial, "mp": StandardMaterial3D}]
var _base := {}                  # 门号 -> [左柱脚, 右柱脚]（贴地，第一次画时打射线）

func setup(c: Checkpoints) -> void:
	cp = c
	_base.clear()
	if _sets.is_empty():
		_build()
	_hide_all()

func _build() -> void:
	var pm := CylinderMesh.new()
	pm.top_radius = 0.32
	pm.bottom_radius = 0.38
	pm.height = PILLAR_H
	pm.radial_segments = 10
	pm.rings = 1
	var bm := CylinderMesh.new()
	bm.top_radius = 1.1
	bm.bottom_radius = 1.1
	bm.height = BEAM_H
	bm.radial_segments = 12
	bm.rings = 1
	bm.cap_top = false
	bm.cap_bottom = false
	for si in 2:
		var mp := StandardMaterial3D.new()
		mp.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mp.albedo_color = COL
		var mb := ShaderMaterial.new()
		var sh := Shader.new()
		sh.code = BEAM_SHADER
		mb.shader = sh
		mb.set_shader_parameter(&"hh", BEAM_H * 0.5)
		var st := {"pil": [], "beam": [], "mb": mb, "mp": mp}
		for j in 2:
			var p := MeshInstance3D.new()
			p.mesh = pm
			p.material_override = mp
			p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			p.visible = false
			add_child(p)
			(st["pil"] as Array).append(p)
			var b := MeshInstance3D.new()
			b.mesh = bm
			b.material_override = mb
			b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			b.extra_cull_margin = 50.0
			b.visible = false
			add_child(b)
			(st["beam"] as Array).append(b)
		_sets.append(st)

func _hide_all() -> void:
	for st in _sets:
		_hide_set(st)

func _hide_set(st: Dictionary) -> void:
	for n in st["pil"]:
		(n as Node3D).visible = false
	for n in st["beam"]:
		(n as Node3D).visible = false

# 每帧：rg = 比赛中的检查点状态（不在比赛里 null）
func show_for(rg: RaceGates) -> void:
	if rg == null or not rg.on or cp == null or rg.cp != cp or cp.k < 2:
		_hide_all()
		return
	_put(_sets[0], rg.next, 1.0)
	_put(_sets[1], (rg.next + 1) % cp.k, 0.3)

func _put(st: Dictionary, g: int, a: float) -> void:
	if cp.ghide[g] == 1:
		_hide_set(st)
		return
	var feet := _feet(g)
	(st["mb"] as ShaderMaterial).set_shader_parameter(&"a", a)
	(st["mp"] as StandardMaterial3D).albedo_color = Color(COL.r * a + 0.15 * (1.0 - a), COL.g * a + 0.15 * (1.0 - a), COL.b * a + 0.15 * (1.0 - a))
	var pil: Array = st["pil"]
	var beam: Array = st["beam"]
	for j in 2:
		var on := j < feet.size()
		var pn: MeshInstance3D = pil[j]
		var bn: MeshInstance3D = beam[j]
		pn.visible = on and cp.gzone[g] == 0
		bn.visible = on
		if on:
			var f: Vector3 = feet[j]
			pn.global_position = f + Vector3(0.0, PILLAR_H * 0.5, 0.0)
			bn.global_position = f + Vector3(0.0, BEAM_H * 0.5, 0.0)

# 柱脚：线门在门线段两端（p ± l·hw），点区在中心；往下打射线贴地（打不到就用门的高度）
func _feet(g: int) -> Array:
	if _base.has(g):
		return _base[g]
	var c := cp.gp[g]
	var pts: Array = []
	if cp.gzone[g] == 1:
		pts.append(c)
	else:
		var l := Vector3(cp.gl[g].x, 0.0, cp.gl[g].y) * cp.ghw[g]
		pts.append(c - l)
		pts.append(c + l)
	var out: Array = []
	var space: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state if is_inside_tree() else null
	for q in pts:
		var p: Vector3 = q
		if space != null:
			var rq := PhysicsRayQueryParameters3D.create(p + Vector3(0.0, 10.0, 0.0), p - Vector3(0.0, 30.0, 0.0), 1)
			var h := space.intersect_ray(rq)
			if not h.is_empty():
				p.y = (h["position"] as Vector3).y
		out.append(p)
	_base[g] = out
	return out
