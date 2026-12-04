class_name PerfTest
extends RefCounted
# 规格14 §0 跑分没达标的排查（v214-perf）：--perfbench（CI 的 Metal 虚拟显卡，同一进程）。
# 每张图 0 号天气（老图和银岭峠是白天，星汐湾是夜里、开着 G10 泛光）、自动漂移、追车镜头（不开运镜：每段画面一样）。载入后先开 SETTLE_US（引擎后台编特化管线的那几秒不量），打一份场景清单，
# 再把 v2.14 新增 / 改过的东西逐项关掉（v_ 开头的是候选改法，逐项打开），每项 seek 到自动漂移的一个时刻（两个时刻按项轮流）、先开 JUMP_US 不量，
# 再快速交替量 FAST_US：全开 / 关这项每 BLOCK 帧换一次（切换后跳过 SKIP 帧），两种状态各自平均。
# （以前是 全开 / 关 / 关 / 全开 四段各 1.3–2 秒：CI 虚拟机几秒里快慢差一倍，47261819300 / 47269296132 里不少项量出了不可能的正数。）
# 帧时间按引擎信号分三段（bench_probe.gd）：脚本 / 渲染（含等 GPU）/ 物理等；虚拟显卡量不到 GPU 时间。
# 可选参数：--perfmaps=0,2（只跑这几张图）、--perfitems=hud,lava（只跑这几项）

const BenchProbe := preload("res://scripts/bench_probe.gd")
const SEEK := [4.0, 12.0]
const FAST_US := 8000000        # 每项快速交替量这么久
const BLOCK := 8                # 每块量的帧数
const SKIP := 3                 # 每次切换后先跳过的帧数（切换那一帧的额外工作不算）
const JUMP_US := 1500000        # 换到另一个 seek 时刻后先开这么久再量（近处树重选、散布重建、新进视野的管线都在这里做完，不算进第一段）
const SETTLE_US := 8000000      # 载入后先开 8 秒再量
# all = 全开；其余每项 = 只关这一样；v_ 开头的是候选改法（只开这一样）
# glb:名字前缀 = map.glb 里这个前缀的网格（只在有的图上量）；这张图上不适用的项（白天的泛光、没有近处树……）跳过
# r_ 开头的是“撤销这一项改动”（量这一项省了多少）。CI 47277300118 跑过全部逐项（hud / 树 / 道具 / 星汐湾的各种网格 / 泛光级数 / 脚本……），
# 这一版只量改动本身和星汐湾的泛光；要逐项全量就用 --perfitems= 指定，或把 ALL_ITEMS 换回 ITEMS
const ITEMS := ["all", "hud_batch", "r_imp_a2c", "glow", "r_glow3", "p_ui", "p_cam", "p_ref", "p_sfx", "obst", "v_director"]
const ALL_ITEMS := ["all", "hud", "hud_batch", "tree_near", "tree_mid", "tree_far", "a2c", "v_leaf_ring", "terrain", "props", "clutter", "scatter", "glb_far", "road",
	"glb:Refl", "v_refl600", "glb:Bld", "glb:Sea", "glb:PolishNear", "glb:PolishFar", "glb:CableBeads", "glb:SnowWall", "glow", "v_glow2", "v_glow1", "fog_ap", "tonemap", "shadow",
	"scripts", "p_ui", "p_main", "p_car", "p_cam", "p_ref", "p_sfx", "obst", "v_director", "r_imp_a2c", "r_glow3"]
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
	"glow": "G10 泛光（手机只在夜图开：星汐湾默认天气是夜里）",
	"fog_ap": "G1 空气透视 / 太阳散射 / 高度雾（关 = v2.13 的雾色）",
	"tonemap": "G4 调色（AgX + 色彩调整；关 = v2.13 的 ACES、不调色）",
	"lava": "岩浆的全局参数（地形 / 远景环 / 草 / 散布 / 冰面着色器里的分支，换成去掉分支的着色器）",
	"a2c": "G5 树叶（近处低模、路边花和灌木）的 alpha-to-coverage（换成 v2.13 的 alpha scissor；impostor 已经是 scissor）",
	"road": "G6 路面法线贴图 + 新图的路灯光斑（换成不带法线的路面着色器）",
	"car": "自己的车（车模、清漆车漆）",
	"hud": "界面 HUD（含小地图、检查点 HUD）",
	"hud_batch": "HUD 形状合批（canvas_batch.gd；关 = 原来每个弧 / 圆 / 多边形各一个 draw call）",
	"v_imp_scissor": "候选：树的中格 / 远格 impostor 改回 alpha scissor（近处低模的树叶照旧 alpha-to-coverage）",
	"v_leaf_ring": "候选：近处低模只有 30 m 内的树叶用 alpha-to-coverage，30–70 m 的外圈用 alpha scissor（World.leaf_a2c_r）",
	"v_glow2": "候选：手机夜里的泛光只开 2、3 级（第 4 级关掉，少一遍模糊）",
	"v_glow1": "候选：手机夜里的泛光只开第 2 级（少两遍模糊）",
	"r_imp_a2c": "撤销：树的 impostor 换回 alpha-to-coverage（v214-perf 改成了 alpha scissor）",
	"r_glow3": "撤销：手机夜里的泛光换回 2–4 级（v214-perf 改成 1–2 级）",
	"glb:Refl": "星汐湾湿路面上的灯光倒影（加法混合的长条）",
	"v_refl600": "候选：灯光倒影 300–600 m 淡出（原来 900–1800 m）",
	"glb:Bld": "星汐湾的楼（窗灯自发光）",
	"glb:Sea": "星汐湾的海面",
	"glb:PolishNear": "星汐湾收尾网格的近组（店面、霓虹灯管、小卖亭；400 m 一格画到 600 m）",
	"glb:PolishFar": "星汐湾收尾网格的远组（通风塔楼、仓库细节；1000 m 一格画到 1000 m）",
	"glb:CableBeads": "星汐湾斜拉索上的灯珠（近处每颗、远处每三颗一颗）",
	"glb:SnowWall": "银岭峠的雪墙（三平面投影 + 法线）",
	"v_lod45": "候选：树的近处低模 60 m → 45 m（G8 掉帧减负的距离）",
	"scripts": "随机效果 / 道具 / 特效节点的 _process（chaos、items、fx）",
	"p_ui": "查脚本时间：界面的 _process（读操作、HUD 平滑值、60 Hz 重画请求；关 HUD 只停画，这个照跑）",
	"p_main": "查脚本时间：main 的 _process（world.follow：近处树重选、降雪跟随；检查点标记）",
	"p_car": "查脚本时间：自己车的 _process（车模 / 轮子的外观更新）",
	"p_cam": "查脚本时间：镜头的 _process（停了镜头就不动，只看脚本那一栏）",
	"p_ref": "查脚本时间：本机裁判的 _process（referee.gd）",
	"p_sfx": "查脚本时间：声音的 _process（跑分时声音关着）",
	"v_director": "参照：自动漂移的运镜打开（--bench 的 A/B 用的是运镜，--perfbench 平时用追车镜头）",
	"obst": "可撞障碍的碰撞池（obstacle_pool.gd，物理）",
}

static var _orig := {}      # ShaderMaterial -> 原来的 Shader（lava / a2c / road 换着色器用）
static var _imp_prod: Array = []   # r_imp_a2c：impostor 现在的着色器（中格、远格）
static var _imp_a2c: Array = []    # r_imp_a2c：alpha-to-coverage 的原版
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
	for it in (ITEMS if only.is_empty() else ALL_ITEMS):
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
		# 载入后先开一会儿：引擎在后台编特化管线（先用通用着色器顶着），刚载入的几秒偏慢
		await _drive(m, SETTLE_US)
		_census(m, w)
		_orig.clear()
		_alt.clear()
		_imp_prod = []
		_imp_a2c = []
		_mats_cache = _shader_mats(w)
		# 每项先打开一下（换着色器的那几项第一次要编管线），再开始量
		for it in items:
			if String(it) == "all":
				continue
			_toggle(m, w, String(it), true)
			for i in 12:
				await m.get_tree().process_frame
			_toggle(m, w, String(it), false)
		await _drive(m, 1500000)
		# 每项：seek 到一个时刻、先开一会儿，再快速交替量 全开 / 关这项
		var row := "%s" % id
		var k := 0
		for it in items:
			var item := String(it)
			if item == "all":
				continue
			if not _applies(m, w, item):
				print("[PERF] %s %-13s 跳过（这张图上没有）" % [id, item])
				continue
			var t0: float = SEEK[k % SEEK.size()]
			k += 1
			# 快速交替（v214-perf 第四版）：全开 / 关这项每 BLOCK 帧换一次，切换后先跳过 SKIP 帧，一直开 FAST_US。
			# CI 虚拟机的快慢在几秒里能差一倍，四段 2 秒的 ABBA 抵不掉；几十毫秒一换，两种状态摊到的快慢一样
			_seek(m, t0)
			await _drive(m, JUMP_US)
			var blocks := {false: [], true: []}
			var halves := [{false: [], true: []}, {false: [], true: []}]
			var ts := Time.get_ticks_usec()
			var bi := 0
			while Time.get_ticks_usec() - ts < FAST_US:
				var state := bi % 2 == 1
				bi += 1
				if m.car.auto == null:
					m.begin_auto()
					m.cam.director = false
				_toggle(m, w, item, state)
				for i in SKIP:
					await m.get_tree().process_frame
				probe.call("begin", vrid)
				for i in BLOCK:
					await m.get_tree().process_frame
				probe.call("stop")
				var r: Dictionary = probe.call("result")
				(blocks[state] as Array).append(r)
				var hv: Dictionary = halves[0 if Time.get_ticks_usec() - ts < FAST_US / 2 else 1]
				(hv[state] as Array).append(r)
			_toggle(m, w, item, false)
			var a0 := _avg(blocks[false] as Array)
			var a1 := _avg(blocks[true] as Array)
			a0["med"] = _median(blocks[false] as Array, "ms")
			a1["med"] = _median(blocks[true] as Array, "ms")
			var d := float(a1["ms"]) - float(a0["ms"])
			var h0: Dictionary = halves[0]
			var h1: Dictionary = halves[1]
			print("[PERF] %s %-13s 交替 %d 块（每块 %d 帧）| 全开 %.2fms 中位 %.2f 脚本 %.2f 渲染 %.2f draws %.0f 三角 %.0fk | 关这项 %.2fms 中位 %.2f 脚本 %.2f 渲染 %.2f draws %.0f 三角 %.0fk" % [id, item,
				bi, BLOCK, float(a0["ms"]), float(a0["med"]), float(a0["proc"]), float(a0["rend"]), float(a0["draws"]), float(a0["prims"]) / 1000.0,
				float(a1["ms"]), float(a1["med"]), float(a1["proc"]), float(a1["rend"]), float(a1["draws"]), float(a1["prims"]) / 1000.0])
			print("[PERFSUM] %s %-13s 全开 %.2fms → %.2fms Δ %+.2fms（%+.1f%%）中位 Δ %+.2f | 脚本 %+.2f 渲染 %+.2f 物理等 %+.2f 渲染CPU %+.2f | draws %+.0f 三角 %+.1fk | 段 %s | %s" % [id, item,
				float(a0["ms"]), float(a1["ms"]), d, 100.0 * d / maxf(0.01, float(a0["ms"])), float(a1["med"]) - float(a0["med"]), float(a1["proc"]) - float(a0["proc"]), float(a1["rend"]) - float(a0["rend"]),
				float(a1["other"]) - float(a0["other"]), float(a1["rcpu"]) - float(a0["rcpu"]), float(a1["draws"]) - float(a0["draws"]), (float(a1["prims"]) - float(a0["prims"])) / 1000.0,
				" ".join(PackedStringArray([str(snappedf(float(_avg(h0[false] as Array)["ms"]), 0.01)), str(snappedf(float(_avg(h0[true] as Array)["ms"]), 0.01)),
					str(snappedf(float(_avg(h1[true] as Array)["ms"]), 0.01)), str(snappedf(float(_avg(h1[false] as Array)["ms"]), 0.01))])), String(NOTE.get(item, ""))])
			row += " %s %+.1f%%" % [item, 100.0 * d / maxf(0.01, float(a0["ms"]))]
		table.append(row)
		_restore_all(m, w, items)
		if m.car.auto != null:
			m.car.stop_auto(false)
	for r in table:
		print("[PERFTAB] ", r)
	print("[PERF] 结束 | %s" % BenchProbe.mem_line())
	m.get_tree().quit(0)

# 让自动漂移照常开 us 微秒（不量）；停下了（跑完一圈等）就从头再开
static func _drive(m, us: int) -> void:
	var ts := Time.get_ticks_usec()
	while Time.get_ticks_usec() - ts < us:
		if m.car.auto == null:
			m.begin_auto()
			m.cam.director = false
		await m.get_tree().process_frame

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

static func _avg(rs: Array) -> Dictionary:
	var o := {}
	for k in ["ms", "med", "proc", "rend", "other", "rcpu", "draws", "prims", "objs"]:
		var s := 0.0
		for r in rs:
			s += float((r as Dictionary)[k])
		o[k] = s / maxf(1.0, float(rs.size()))
	return o

static func _median(rs: Array, key: String) -> float:
	var v := PackedFloat32Array()
	for r in rs:
		v.append(float((r as Dictionary)[key]))
	if v.is_empty():
		return 0.0
	v.sort()
	return v[v.size() / 2]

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
	if item.begins_with("glb:"):
		for mi in _glb_nodes(w, item.substr(4)):
			(mi as Node3D).visible = on
		return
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
		"glow":
			if off:
				w.env.glow_enabled = false
			else:
				w.refresh_look()
		"v_glow2":
			if off:
				w.env.set_glow_level(3, 0.0)
			else:
				w.refresh_look()
		"v_glow1":
			if off:
				w.env.set_glow_level(2, 0.0)
				w.env.set_glow_level(3, 0.0)
			else:
				w.refresh_look()
		"fog_ap":
			if off:
				w.env.fog_aerial_perspective = 0.0
				w.env.fog_sun_scatter = 0.0
				w.env.fog_height_density = 0.0
				w.env.fog_light_color = w.wx["fog"]
			else:
				w.refresh_look()
		"tonemap":
			if off:
				w.env.adjustment_enabled = false
				w.env.tonemap_mode = Environment.TONE_MAPPER_ACES
				w.env.tonemap_exposure = 0.80 * float(w.wx["exposure"])
			else:
				w.refresh_look()
		"lava", "a2c", "road", "v_refl600":
			_swap(item, off)
		"v_imp_scissor":
			_swap("a2c", off, [w.imp_mid, w.imp_far])
		"v_leaf_ring":
			w.leaf_a2c_r = 30.0 if off else World.LEAF_A2C_R
			if w.tree_c.is_finite():
				w._tree_update(w.tree_c, true)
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
		"r_imp_a2c":
			if w.imp_mid == null or w.imp_far == null:
				return
			if _imp_prod.is_empty():
				_imp_prod = [w.imp_mid.shader, w.imp_far.shader]
				var s0 := Shader.new()
				s0.code = World._imp_code(false)
				var s1 := Shader.new()
				s1.code = World._imp_code(true)
				_imp_a2c = [s0, s1]
			w.imp_mid.shader = _imp_a2c[0] if off else _imp_prod[0]
			w.imp_far.shader = _imp_a2c[1] if off else _imp_prod[1]
		"r_glow3":
			if off:
				for i in 7:
					w.env.set_glow_level(i, [0.0, 0.7, 0.5, 0.25, 0.0, 0.0, 0.0][i])
			else:
				w.refresh_look()
		"p_ui":
			m.ui.set_process(on)
		"p_main":
			m.set_process(on)
			w.follow(m.car.visual_xf().origin)     # seek 之后近处的树先按新机位选一次（之后这段里不再跟）
		"p_car":
			m.car.set_process(on)
		"p_cam":
			m.cam.set_process(on)
		"p_ref":
			if m.referee != null:
				(m.referee as Node).set_process(on)
		"p_sfx":
			if m.sfx != null:
				(m.sfx as Node).set_process(on)
		"v_director":
			m.cam.director = off
		"scripts":
			var pm := Node.PROCESS_MODE_INHERIT if on else Node.PROCESS_MODE_DISABLED
			for n in [m.chaos, m.items, m.fx]:
				if n != null:
					(n as Node).process_mode = pm
			m.fx.visible = on
		"obst":
			if m.obstacles != null:
				m.obstacles.set_enabled(on)

# map.glb 里名字以 prefix 开头的网格（World 的直接子节点）
static func _glb_nodes(w: World, prefix: String) -> Array:
	var out: Array = []
	for c in w.get_children():
		var mi := c as MeshInstance3D
		if mi != null and String(mi.name).begins_with(prefix):
			out.append(mi)
	return out

# 这一项在这张图上有没有可量的（没有就跳过，省时间）
static func _applies(_m, w: World, item: String) -> bool:
	if item.begins_with("glb:"):
		return not _glb_nodes(w, item.substr(4)).is_empty()
	match item:
		"glow", "v_glow2", "v_glow1", "r_glow3":
			return w.env.glow_enabled
		"r_imp_a2c":
			return w.imp_mid != null
		"v_refl600":
			return not _glb_nodes(w, "Refl").is_empty()
		"tree_near", "v_leaf_ring":
			return not w.tree_near.is_empty()
		"clutter", "props":
			return not w.get_tree().get_nodes_in_group(StringName("w_" + item)).is_empty()
	return true

static func _restore_all(m, w: World, items: Array) -> void:
	for it in items:
		if String(it) != "all":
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
		"v_refl600":
			if not code.contains("smoothstep(900.0, 1800.0, dist)"):
				return code
			return code.replace("smoothstep(900.0, 1800.0, dist)", "smoothstep(300.0, 600.0, dist)")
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
