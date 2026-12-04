class_name PerfTest
extends RefCounted
# 规格14 §0 跑分没达标的排查（v214-perf）：--perfbench（CI 的 Metal 虚拟显卡，同一进程）。
# 每张图白天、自动漂移、追车镜头（不开运镜：每段画面一样）。载入后先打一份场景清单（各类节点、实例、三角形、内存），
# 再把 v2.14 新增 / 改过的东西逐项关掉各量一遍，和全开比，看多出来的帧时间落在哪几项：
#   每项两轮（正序、倒序，抵消机器随时间的漂移），每轮在自动漂移的两个固定时刻 seek 过去，先跑 WARM 帧再量 SEG_US。
# 最后同一张图上运镜开 / 关交替各量两段 6 秒（和 --bench 一样从发车后开始），看 v2.14 的运镜机位本身让画面重了多少。
# 帧时间按引擎信号分三段（bench_probe.gd）：脚本 / 渲染（含等 GPU）/ 物理等；虚拟显卡量不到 GPU 时间。
# 可选参数：--perfmaps=0,2（只跑这几张图）、--perfitems=all,terrain（只跑这几项，all 总会跑）

const BenchProbe := preload("res://scripts/bench_probe.gd")
const SEEK := [4.0, 12.0]
const SEG_US := 1500000
const WARM := 20
# all = 全开；其余每项 = 只关这一样；v_ 开头的是候选改法（只开这一样）
const ITEMS := ["all", "hud", "hud_batch", "tree_near", "tree_mid", "tree_far", "a2c", "v_imp_scissor", "v_lod45", "terrain", "props", "scatter",
	"env", "shadow", "lava", "scripts", "car"]
const NOTE := {
	"terrain": "地形 HLOD（250 m 小块 / 500 m 中块 / 1000 m 大块，顶点着色器取高度）",
	"tree_near": "树的近处低模（60 m 内，按镜头重选）",
	"tree_mid": "树的中格 impostor（256 m 格，全部树，格中心 500 m 内）",
	"tree_far": "树的远格 impostor（512 m 格，44% 的树，到 1500 m）",
	"glb_far": "map.glb 的远景环 Far_ / 远处城市 FarCity_",
	"glb_rest": "map.glb 的其余网格（路面、路肩、护栏、桥、新图的楼和设施……）",
	"props": "map.json 的道具 / 弯道牌 / 集装箱（MultiMesh）",
	"obs_vis": "obs_vis 补画的障碍（长方体 / 圆柱 / 石头）",
	"clutter": "路边草、花、灌木（*.bin 的 MultiMesh）",
	"scatter": "G 地表散布（scatter.gd）",
	"env": "G1 空气透视 / 太阳散射 / 高度雾 + G4 调色（AgX、色彩调整）+ G10 泛光（关 = v2.13 的雾和 ACES）",
	"shadow": "太阳阴影（整个阴影 pass，v2.13 也有，作参照）",
	"lava": "岩浆的全局参数（地形 / 远景环 / 草 / 散布 / 冰面着色器里的分支，换成去掉分支的着色器）",
	"a2c": "G5 树叶 / impostor 的 alpha-to-coverage（换成 v2.13 的 alpha scissor）",
	"road": "G6 路面法线贴图 + 新图的路灯光斑（换成不带法线的路面着色器）",
	"car": "自己的车（车模、清漆车漆）",
	"hud": "界面 HUD（含小地图、检查点 HUD）",
	"hud_batch": "HUD 形状合批（canvas_batch.gd；关 = 原来每个弧 / 圆 / 多边形各一个 draw call）",
	"v_imp_scissor": "候选：树的中格 / 远格 impostor 改回 alpha scissor（近处低模的树叶照旧 alpha-to-coverage）",
	"v_lod45": "候选：树的近处低模 60 m → 45 m（G8 掉帧减负的距离）",
	"scripts": "随机效果 / 道具 / 特效节点的 _process（chaos、items、fx）",
	"obst": "可撞障碍的碰撞池（obstacle_pool.gd，物理）",
}

static var _orig := {}      # ShaderMaterial -> 原来的 Shader（lava / a2c / road 换着色器用）
static var _alt := {}       # "项|原 Shader 的 id" -> 换上去的 Shader
static var _mats_cache: Array = []

static func _arg_list(key: String) -> PackedStringArray:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(key):
			return a.substr(key.length()).split(",", false)
	return PackedStringArray()

static func bench(m) -> void:
	m.external = true
	m.sfx.enabled = false
	Save.sound = false
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var ws: Vector2i = DisplayServer.window_get_size()
	# 3D 像素数对齐 iPhone 均衡档（约 1731x800），和 --bench 一样
	m.perf.fixed_scale = clampf(sqrt(1385000.0 / float(ws.x * ws.y)), 0.5, 2.0)
	m.perf.apply()
	var vrid: RID = m.get_viewport().get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vrid, true)
	var probe: Node = BenchProbe.new()
	m.add_child(probe)
	var maps := _arg_list("--perfmaps=")
	var only := _arg_list("--perfitems=")
	var items: Array = []
	for it in ITEMS:
		if only.is_empty() or it == "all" or only.has(String(it)):
			items.append(it)
	print("[PERF] 开始：窗口 %s 3D 比例 %.2f MSAA %d 画质 %d 车 %d | %s | %s" % [str(ws), float(m.perf.fixed_scale), int(m.get_viewport().msaa_3d),
		Save.quality, Save.car, RenderingServer.get_video_adapter_name(), BenchProbe.mem_line()])
	var table: Array = []
	for mi in GameData.MAPS.size():
		if not maps.is_empty() and not maps.has(str(mi)):
			continue
		var id := String(GameData.MAPS[mi]["id"])
		Save.weather[mi] = 0
		var t_load := Time.get_ticks_msec()
		m.load_map(mi)
		var w: World = m.world
		print("[PERF] %s 载入 %d ms" % [id, Time.get_ticks_msec() - t_load])
		_start(m)
		for i in 30:
			await m.get_tree().process_frame
		_census(m, w)
		_orig.clear()
		_alt.clear()
		_mats_cache = _shader_mats(w)
		var acc := {}
		for it in items:
			acc[it] = []
		for rep in 2:
			var list: Array = items.duplicate()
			if rep == 1:
				list.reverse()
			for it in list:
				var item := String(it)
				for t0 in SEEK:
					_seek(m, float(t0))
					_toggle(m, w, item, true)
					for i in WARM:
						await m.get_tree().process_frame
					# 刚建出来的节点（近处低模按镜头重选时会新建）也关上
					_toggle(m, w, item, true)
					probe.call("begin", vrid)
					var ts := Time.get_ticks_usec()
					while Time.get_ticks_usec() - ts < SEG_US:
						await m.get_tree().process_frame
					probe.call("stop")
					var r: Dictionary = probe.call("result")
					(acc[item] as Array).append(r)
					print("[PERF] %s %-9s 第 %d 轮 t=%.0f %.2fms 脚本 %.2f 渲染 %.2f 物理等 %.2f 渲染CPU %.2f draws %.0f 三角 %.0fk 物体 %.0f" % [id, item, rep + 1, float(t0),
						float(r["ms"]), float(r["proc"]), float(r["rend"]), float(r["other"]), float(r["rcpu"]), float(r["draws"]), float(r["prims"]) / 1000.0, float(r["objs"])])
				_toggle(m, w, item, false)
		# 汇总：每项四段平均，和全开（all）比
		var base := _avg(acc["all"] as Array)
		var row := "%s 全开 %.2fms" % [id, float(base["ms"])]
		for it in items:
			var a := _avg(acc[it] as Array)
			var d := float(a["ms"]) - float(base["ms"])
			var spread := _spread(acc[it] as Array)
			print("[PERFSUM] %s %-9s %.2fms Δ %+.2fms（%+.1f%%，四段差 %.2f）| 脚本 %.2f 渲染 %.2f 物理等 %.2f 渲染CPU %.2f | draws %.0f 三角 %.0fk 物体 %.0f | %s" % [id, String(it),
				float(a["ms"]), d, 100.0 * d / maxf(0.01, float(base["ms"])), spread, float(a["proc"]), float(a["rend"]), float(a["other"]), float(a["rcpu"]),
				float(a["draws"]), float(a["prims"]) / 1000.0, float(a["objs"]), String(NOTE.get(String(it), "全开"))])
			if String(it) != "all":
				row += " %s %+.1f%%" % [String(it), 100.0 * d / maxf(0.01, float(base["ms"]))]
		table.append(row)
		await _director_ab(m, probe, vrid, id)
		_restore_all(m, w)
		if m.car.auto != null:
			m.car.stop_auto(false)
	for r in table:
		print("[PERFTAB] ", r)
	print("[PERF] 结束 | %s" % BenchProbe.mem_line())
	m.get_tree().quit(0)

# 和 --bench 一样进入自动漂移（不开运镜：追车镜头，每段画面一样）
static func _start(m) -> void:
	m.goto_menu()
	m.st = 3                     # St.PLAY
	m.ui.screen = "play"
	m.cam.orbit = false
	m.car.locked = false
	m.ui.count = 0.0
	m.begin_auto()
	m.cam.director = false

static func _seek(m, t0: float) -> void:
	if m.car.auto == null:
		m.begin_auto()
		m.cam.director = false
	m.car.auto.seek(t0)
	_reset_cam(m)

# 运镜状态清零（自动漂移的运镜按时间和 360 切机位：每段从同一个状态开始，画面才一样）
static func _reset_cam(m) -> void:
	var c: Cam = m.cam
	c._cine = 0
	c._cine_t = 0.0
	c._cine_dur = 3.0
	c._cine_seq = 0
	c.snap()

# 运镜开 / 关（开关关）：从 1.5 秒处各跑 6 秒，同 --bench 的开法（--bench 用存档的运镜设置，默认开）
static func _director_ab(m, probe: Node, vrid: RID, id: String) -> void:
	var res := {true: [], false: []}
	for on in [true, false, false, true]:
		_seek(m, 1.5)
		m.cam.director = on
		for i in WARM:
			await m.get_tree().process_frame
		probe.call("begin", vrid)
		var ts := Time.get_ticks_usec()
		while Time.get_ticks_usec() - ts < 4000000:
			await m.get_tree().process_frame
		probe.call("stop")
		var r: Dictionary = probe.call("result")
		(res[on] as Array).append(r)
	m.cam.director = false
	for on in [true, false]:
		var a := _avg(res[on] as Array)
		print("[PERFDIR] %s 运镜%s %.2fms | 脚本 %.2f 渲染 %.2f 物理等 %.2f 渲染CPU %.2f | draws %.0f 三角 %.0fk 物体 %.0f" % [id, "开" if on else "关",
			float(a["ms"]), float(a["proc"]), float(a["rend"]), float(a["other"]), float(a["rcpu"]), float(a["draws"]), float(a["prims"]) / 1000.0, float(a["objs"])])

static func _avg(rs: Array) -> Dictionary:
	var o := {}
	for k in ["ms", "proc", "rend", "other", "rcpu", "draws", "prims", "objs"]:
		var s := 0.0
		for r in rs:
			s += float((r as Dictionary)[k])
		o[k] = s / maxf(1.0, float(rs.size()))
	return o

static func _spread(rs: Array) -> float:
	var lo := 1.0e9
	var hi := -1.0e9
	for r in rs:
		var v := float((r as Dictionary)["ms"])
		lo = minf(lo, v)
		hi = maxf(hi, v)
	return hi - lo if rs.size() > 0 else 0.0

# ---------------------------------------------------------------- 开关
static func _toggle(m, w: World, item: String, off: bool) -> void:
	var on := not off
	match item:
		"terrain":
			if w.terrain_root != null:
				w.terrain_root.visible = on
		"tree_near":
			for k in w.tree_near:
				(w.tree_near[k] as Node3D).visible = on
		"tree_mid", "tree_far":
			var want: Material = w.imp_mid if item == "tree_mid" else w.imp_far
			if w.tree_root != null:
				for c in w.tree_root.get_children():
					var mmi := c as MultiMeshInstance3D
					if mmi != null and mmi.material_override == want:
						mmi.visible = on
		"glb_far", "glb_rest":
			for c in w.get_children():
				var mi := c as MeshInstance3D
				if mi == null:
					continue
				if String(mi.name).begins_with("Far") == (item == "glb_far"):
					mi.visible = on
		"props", "obs_vis", "clutter":
			for n in w.get_tree().get_nodes_in_group(StringName("w_" + item)):
				(n as Node3D).visible = on
		"scatter":
			if w.scatter != null:
				w.scatter.visible = on
				w.scatter.set_process(on)
		"env":
			if off:
				var e := w.env
				e.fog_aerial_perspective = 0.0
				e.fog_sun_scatter = 0.0
				e.fog_height_density = 0.0
				e.glow_enabled = false
				e.adjustment_enabled = false
				e.tonemap_mode = Environment.TONE_MAPPER_ACES
				e.tonemap_exposure = 0.80 * float(w.wx["exposure"])
				e.fog_light_color = w.wx["fog"]
			else:
				w.refresh_look()
		"shadow":
			w.sun.shadow_enabled = on
		"lava", "a2c", "road":
			_swap(item, off)
		"v_imp_scissor":
			_swap("a2c", off, [w.imp_mid, w.imp_far])
		"v_lod45":
			w.set_tree_lod(45.0 if off else 60.0 * w.dist_mul)
		"car":
			if m.car.vis != null:
				m.car.vis.visible = on
		"hud":
			m.ui.visible = on
		"hud_batch":
			CanvasBatch.enabled = on
			m.ui.queue_redraw()
		"scripts":
			var pm := Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
			for n in [m.chaos, m.items, m.fx]:
				if n != null:
					(n as Node).process_mode = pm
			m.fx.visible = on
		"obst":
			if m.obstacles != null:
				m.obstacles.set_enabled(on)

static func _restore_all(m, w: World) -> void:
	for it in ITEMS:
		_toggle(m, w, String(it), false)

# 世界里所有几何体用到的 ShaderMaterial（material_override、表面覆盖材质、网格 / MultiMesh 网格的表面材质）
static func _shader_mats(w: World) -> Array:
	var seen := {}
	for g in w.find_children("*", "GeometryInstance3D", true, false):
		var gi := g as GeometryInstance3D
		_add_mat(seen, gi.material_override)
		var mesh: Mesh = null
		var mi := gi as MeshInstance3D
		if mi != null:
			mesh = mi.mesh
			if mesh != null:
				for s in mesh.get_surface_count():
					_add_mat(seen, mi.get_surface_override_material(s))
		var mmi := gi as MultiMeshInstance3D
		if mmi != null and mmi.multimesh != null:
			mesh = mmi.multimesh.mesh
		if mesh != null:
			for s in mesh.get_surface_count():
				_add_mat(seen, mesh.surface_get_material(s))
	for k in w.mats:
		_add_mat(seen, w.mats[k])
	return seen.values()

static func _add_mat(seen: Dictionary, mat: Variant) -> void:
	var sm := mat as ShaderMaterial
	if sm != null and sm.shader != null:
		seen[sm.get_instance_id()] = sm

# 换着色器：off 时换成去掉那一样的版本（同名 uniform 的值留在材质上），否则换回原来的
static func _swap(kind: String, off: bool, only: Array = []) -> void:
	for x in (only if not only.is_empty() else _mats_cache):
		var mat := x as ShaderMaterial
		if mat == null:
			continue
		if not off:
			if _orig.has(mat):
				mat.shader = _orig[mat]
				_orig.erase(mat)
			continue
		if _orig.has(mat):
			continue
		var src: Shader = mat.shader
		var code := _alt_code(kind, src.code)
		if code == src.code:
			continue
		var key := "%s|%d" % [kind, src.get_instance_id()]
		if not _alt.has(key):
			var s := Shader.new()
			s.code = code
			_alt[key] = s
		_orig[mat] = src
		mat.shader = _alt[key]

static func _alt_code(kind: String, code: String) -> String:
	match kind:
		"lava":
			if not code.contains("global uniform float lava"):
				return code
			return code.replace("lava > 0.0", "false").replace("clamp(lava, 0.0, 1.0)", "0.0")
		"a2c":
			if not code.contains("alpha_to_coverage"):
				return code
			var c := code.replace(", alpha_to_coverage", "").replace("ALPHA_SCISSOR_THRESHOLD = 0.12;", "ALPHA_SCISSOR_THRESHOLD = 0.4;")
			var re := RegEx.new()
			re.compile("ALPHA_(ANTIALIASING_EDGE|TEXTURE_COORDINATE) = [^;]+;")
			return re.sub(c, "", true)
		"road":
			if not code.contains("NORMAL_MAP = vec3(dt.g, dt.b, 1.0);"):
				return code
			var re2 := RegEx.new()
			re2.compile("NORMAL_MAP(_DEPTH)? = [^;]+;")
			return re2.sub(code, "", true).replace("spots > 0.0", "false")
	return code

# ---------------------------------------------------------------- 场景清单
static func _tris(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var t := 0
	var am := mesh as ArrayMesh
	for s in mesh.get_surface_count():
		if am != null:
			var il := am.surface_get_array_index_len(s)
			t += (il if il > 0 else am.surface_get_array_len(s)) / 3
		else:
			# BoxMesh / CylinderMesh 这类 PrimitiveMesh 没有 surface_get_array_len：取数组数
			var arr := mesh.surface_get_arrays(s)
			if arr[Mesh.ARRAY_INDEX] is PackedInt32Array:
				var pi: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
				if pi.size() > 0:
					t += pi.size() / 3
					continue
			if arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
				var pv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				t += pv.size() / 3
	return t

static func _census(m, w: World) -> void:
	var id := w.map_id
	# map.glb 的网格按名字前缀
	var glb := {}
	for c in w.get_children():
		var mi := c as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var pre := String(mi.name).get_slice("_", 0)
		var a: Array = glb.get(pre, [0, 0])
		glb[pre] = [int(a[0]) + 1, int(a[1]) + _tris(mi.mesh)]
	var gs := ""
	for k in glb:
		gs += " %s %d 个 %.1fk" % [String(k), int((glb[k] as Array)[0]), int((glb[k] as Array)[1]) / 1000.0]
	print("[PERFCENSUS] %s map.glb：%s" % [id, gs])
	# 地形各级
	if w.terrain_root != null:
		var lv := {}
		for c in w.terrain_root.get_children():
			var mi := c as MeshInstance3D
			var key := "%d 三角/块" % _tris(mi.mesh)
			lv[key] = int(lv.get(key, 0)) + 1
		print("[PERFCENSUS] %s 地形块 %d：%s" % [id, w.terrain_root.get_child_count(), str(lv)])
	# 树
	var nt := w.tree_data.size() / 8
	var near_n := 0
	var near_vis := 0
	var near_tri := 0
	for k in w.tree_near:
		var mmi: MultiMeshInstance3D = w.tree_near[k]
		near_n += 1
		near_vis += mmi.multimesh.visible_instance_count
		near_tri += mmi.multimesh.visible_instance_count * _tris(mmi.multimesh.mesh)
	var cells := {"mid": [0, 0], "far": [0, 0]}
	if w.tree_root != null:
		for c in w.tree_root.get_children():
			var mmi := c as MultiMeshInstance3D
			if mmi == null:
				continue
			var tier := "mid" if mmi.material_override == w.imp_mid else ("far" if mmi.material_override == w.imp_far else "")
			if tier != "":
				var a: Array = cells[tier]
				cells[tier] = [int(a[0]) + 1, int(a[1]) + mmi.multimesh.instance_count]
	print("[PERFCENSUS] %s 树 %d 棵：近处低模 %d 个 MultiMesh、%d 棵在画（%.1fk 三角）| 中格 %d 格 %d 棵 | 远格 %d 格 %d 棵（impostor 每棵 4 三角）" % [id, nt, near_n, near_vis,
		near_tri / 1000.0, int((cells["mid"] as Array)[0]), int((cells["mid"] as Array)[1]), int((cells["far"] as Array)[0]), int((cells["far"] as Array)[1])])
	# 道具 / 障碍补画 / 路边草花
	for g in ["props", "obs_vis", "clutter"]:
		var nn := 0
		var inst := 0
		var tri := 0
		for n in w.get_tree().get_nodes_in_group(StringName("w_" + g)):
			var mmi := n as MultiMeshInstance3D
			if mmi == null or mmi.multimesh == null:
				continue
			nn += 1
			inst += mmi.multimesh.instance_count
			tri += mmi.multimesh.instance_count * _tris(mmi.multimesh.mesh)
		print("[PERFCENSUS] %s %s：%d 个 MultiMesh、%d 个实例、%.1fk 三角（全部）" % [id, g, nn, inst, tri / 1000.0])
	if w.scatter != null:
		print("[PERFCENSUS] %s 地表散布 %s" % [id, str(w.scatter.instance_count())])
	print("[PERFCENSUS] %s 灯 %d 盏 | 画面 draws %d 三角 %d 物体 %d | %s" % [id, w.lamps.size(), int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)), int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)), BenchProbe.mem_line()])
