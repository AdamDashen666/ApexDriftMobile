class_name RouteGuide
extends Node3D
# 规格15 §4 路线引导（v2.15，用户反馈“城市地图根本不会走”；同 UE AApexRouteGuide）：车前方路面上一串顺着赛道方向的发光 V 形箭头，
# 车前 8–150 m、每 4 m 一个 4 m 长的箭头，连成一条带中线的导向带（钉在赛道位置上，车开过去不游动；贴地的箭头在追尾视角下被压扁，所以要长、要密），
# 一道亮光沿行进方向往前流（约 45 m/s）；离中线 30 m 以外淡出。
# 只在 GameData.MAPS 里标了 "guide": true 的图（星汐湾）上画。一个 MultiMesh（38 个实例、一次绘制），实例颜色的 a = 透明度。
# 顺带量“偏离路线”：离中线 60 m 以上持续多久（off_t，race_hud 的“偏离赛道”横幅用）。main 换图时 setup()，每帧 tick()

const MAX_N := 38
const STEP := 4.0
const COL := Color(0.35, 0.9, 1.0)
const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_add, fog_disabled;
void fragment() {
	float y = abs(UV.y - 0.5) * 2.0;
	float front = 0.90 - y * 0.55;
	float c = UV.x - front;
	float th = 0.34;
	float aa = max(fwidth(c), 1e-4) * 1.2;
	float m = clamp((c + th) / aa + 0.5, 0.0, 1.0) * clamp(-c / aa + 0.5, 0.0, 1.0);
	m *= clamp((0.96 - y) / max(fwidth(y), 1e-4) * 0.8, 0.0, 1.0);
	float core = clamp(1.0 - abs(c + th * 0.5) / (th * 0.5), 0.0, 1.0);
	float mid = clamp((0.06 - y) / max(fwidth(y), 1e-4) + 0.5, 0.0, 1.0) * 0.22;
	ALBEDO = COLOR.rgb * (max(m * mix(0.55, 1.0, core), mid) * COLOR.a * 3.2);
}
"""

var on := false                  # 这张图要不要画
var off_t := 0.0                 # 离中线 60 m 以上已经多久（秒）
var shown := 0                   # 测试：上一帧画了几个箭头
var _track: Track = null
var _mm: MultiMesh
var _mi: MultiMeshInstance3D
var _alpha := 0.0
var _t := 0.0
var _slot_xf: Dictionary = {}     # 箭头槽号 -> Transform3D（贴路面、顺赛道方向；第一次用到时打射线）

func setup(tr: Track, want: bool) -> void:
	_track = tr
	on = want
	off_t = 0.0
	_alpha = 0.0
	_slot_xf.clear()
	if _mi == null:
		var pm := PlaneMesh.new()
		pm.size = Vector2(4.0, 2.6)       # x = 沿行进方向（UV.x 往前），z = 横向
		var sh := Shader.new()
		sh.code = SHADER
		var mat := ShaderMaterial.new()
		mat.shader = sh
		pm.material = mat
		_mm = MultiMesh.new()
		_mm.transform_format = MultiMesh.TRANSFORM_3D
		_mm.use_colors = true
		_mm.mesh = pm
		_mm.instance_count = MAX_N
		_mm.visible_instance_count = 0
		_mi = MultiMeshInstance3D.new()
		_mi.name = "RouteChevrons"
		_mi.multimesh = _mm
		_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_mi.top_level = true
		add_child(_mi)
	_mm.visible_instance_count = 0
	shown = 0

# live = 游戏中（倒计时 / 进行 / 暂停）、不是自由场地、没冲线、不是自动漂移；playing = 正在跑（偏离计时只在这时算）
func tick(dt: float, car: Car, live: bool, playing: bool) -> void:
	_t = fmod(_t + dt, 1000.0)
	var n := 0
	var tr := _track
	var near := false
	var lat := 0.0
	var s0 := 0.0
	if on and live and tr != null and tr.length > STEP * 4.0 and car != null:
		# track 的 query 结果是共用的（车、镜头、测试都读），查完原样放回
		var b_i := tr.q_i
		var b_s := tr.q_s
		var b_lat := tr.q_lat
		var b_dir := tr.q_dir
		var b_y := tr.q_y
		var b_dist := tr.q_dist
		tr.query(car.global_position, car.hint)
		near = true
		lat = tr.q_lat
		s0 = tr.q_s
		tr.q_i = b_i
		tr.q_s = b_s
		tr.q_lat = b_lat
		tr.q_dir = b_dir
		tr.q_y = b_y
		tr.q_dist = b_dist
	off_t = off_t + dt if (near and playing and absf(lat) > 60.0) else 0.0
	_alpha = move_toward(_alpha, 1.0 if (near and absf(lat) < 30.0) else 0.0, dt * 2.5)
	if near and _alpha > 0.002:
		var first := int(ceil((s0 + 8.0) / STEP))
		for i in MAX_N:
			var k := first + i
			var dm := float(k) * STEP - s0
			if dm > 150.0:
				break
			var fade := smoothstep(8.0, 14.0, dm) * (1.0 - smoothstep(110.0, 150.0, dm))
			var pulse := 0.5 + 0.5 * sin(float(k) * 0.275 - _t * 3.1)
			var a := _alpha * fade * (0.45 + 0.55 * pulse * pulse)
			if a <= 0.002:
				continue
			_mm.set_instance_transform(n, _slot(k))
			_mm.set_instance_color(n, Color(COL.r, COL.g, COL.b, a))
			n += 1
	_mm.visible_instance_count = n
	shown = n

func _slot(k: int) -> Transform3D:
	var tr := _track
	var cnt := maxi(1, int(ceil(tr.length / STEP)))
	var idx := posmod(k, cnt)
	if _slot_xf.has(idx):
		return _slot_xf[idx]
	var ss := fposmod(float(idx) * STEP, tr.length)
	var p := tr.point(ss, 0.0)
	var yaw := tr.yaw_s(ss)
	var fwd := Vector3(cos(yaw), 0.0, sin(yaw))
	var up := Vector3.UP
	var pos := p + Vector3(0.0, 0.08, 0.0)
	# 往下打射线贴到路面上（上方 3 m 到下方 6 m，桥下、隧道里不会打到上一层），抬 6 cm；路面太斜就用竖直
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0.0, 3.0, 0.0), p - Vector3(0.0, 6.0, 0.0), 1)
	var h := get_world_3d().direct_space_state.intersect_ray(q)
	if not h.is_empty():
		var nrm: Vector3 = h["normal"]
		if nrm.y >= 0.9:
			up = nrm
		pos = (h["position"] as Vector3) + up * 0.06
	var x := (fwd - up * fwd.dot(up)).normalized()
	var z := x.cross(up)
	var xf := Transform3D(Basis(x, up, z), pos)
	_slot_xf[idx] = xf
	return xf
