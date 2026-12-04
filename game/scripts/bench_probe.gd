extends Node
# 跑分探针（规格14 §0 的 A/B 跑分；main._bench、PerfTest 用。CI 把这个文件原样拷进 v2.13 基线、在它的 _bench 里插同样几行，
# 两边量的是同一套东西）。只用引擎接口和两边都有的 GameData.cars / chaos._cw，不靠 class_name（按路径 load）。
# 每帧按引擎信号切三段（主线程墙钟，毫秒）：
#   proc  = process_frame → frame_pre_draw：各节点的 _process、计时器、补间、界面逻辑
#   rend  = frame_pre_draw → frame_post_draw：渲染（场景 / 画布更新、画、提交；等 GPU 和交换链也算在这里）
#   other = frame_post_draw → 下一帧 process_frame：物理步（含各 _physics_process）、输入、音频
# 另记 渲染 CPU（RenderingServer 量的视口渲染 + 场景准备）、GPU（CI 的虚拟显卡上一直是 0）、每帧平均 draws / 三角形 / 物体数

var _vrid := RID()
var _on := false
var _tp := 0          # 这一帧 process_frame 的时刻（微秒，0 = 还没有）
var _tpre := 0
var _tpost := 0
var n := 0            # 完整帧数（两次 process_frame 之间）
var s_dt := 0.0
var n_proc := 0
var s_proc := 0.0
var n_rend := 0
var s_rend := 0.0
var n_other := 0
var s_other := 0.0
var s_rcpu := 0.0
var s_rgpu := 0.0
var s_draw := 0.0
var s_prim := 0.0
var s_obj := 0.0
var dts := PackedFloat32Array()

func _enter_tree() -> void:
	get_tree().process_frame.connect(_on_proc)
	RenderingServer.frame_pre_draw.connect(_on_pre)
	RenderingServer.frame_post_draw.connect(_on_post)

func _exit_tree() -> void:
	if get_tree().process_frame.is_connected(_on_proc):
		get_tree().process_frame.disconnect(_on_proc)
	if RenderingServer.frame_pre_draw.is_connected(_on_pre):
		RenderingServer.frame_pre_draw.disconnect(_on_pre)
	if RenderingServer.frame_post_draw.is_connected(_on_post):
		RenderingServer.frame_post_draw.disconnect(_on_post)

func begin(vrid: RID) -> void:
	_vrid = vrid
	n = 0
	s_dt = 0.0
	n_proc = 0
	s_proc = 0.0
	n_rend = 0
	s_rend = 0.0
	n_other = 0
	s_other = 0.0
	s_rcpu = 0.0
	s_rgpu = 0.0
	s_draw = 0.0
	s_prim = 0.0
	s_obj = 0.0
	dts = PackedFloat32Array()
	_tp = 0
	_tpre = 0
	_tpost = 0
	_on = true

func stop() -> void:
	_on = false

func _on_proc() -> void:
	if not _on:
		return
	var now := Time.get_ticks_usec()
	if _tp > 0:
		var dt := (now - _tp) / 1000.0
		n += 1
		s_dt += dt
		dts.append(dt)
	if _tpost > 0:
		n_other += 1
		s_other += (now - _tpost) / 1000.0
	_tp = now
	_tpre = 0
	_tpost = 0

func _on_pre() -> void:
	if not _on or _tp <= 0:
		return
	var now := Time.get_ticks_usec()
	n_proc += 1
	s_proc += (now - _tp) / 1000.0
	_tpre = now

func _on_post() -> void:
	if not _on or _tpre <= 0:
		return
	var now := Time.get_ticks_usec()
	n_rend += 1
	s_rend += (now - _tpre) / 1000.0
	_tpost = now
	s_rcpu += RenderingServer.viewport_get_measured_render_time_cpu(_vrid) + RenderingServer.get_frame_setup_time_cpu()
	s_rgpu += RenderingServer.viewport_get_measured_render_time_gpu(_vrid)
	s_draw += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
	s_prim += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
	s_obj += Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME)

# 这一段的结果（每帧平均，毫秒）
func result() -> Dictionary:
	var k := float(maxi(n_rend, 1))
	var srt := dts.duplicate()
	srt.sort()
	var m := srt.size()
	return {"n": n, "ms": s_dt / maxf(1.0, float(n)), "med": srt[m / 2] if m > 0 else 0.0, "p99": srt[mini(m - 1, int(m * 0.99))] if m > 0 else 0.0,
		"proc": s_proc / maxf(1.0, float(n_proc)), "rend": s_rend / maxf(1.0, float(n_rend)), "other": s_other / maxf(1.0, float(n_other)),
		"rcpu": s_rcpu / k, "rgpu": s_rgpu / k, "draws": s_draw / k, "prims": s_prim / k, "objs": s_obj / k}

# 停下并给出一行（main._bench 每张图一行，v2.13 基线同一行格式）
func finish(tag: String) -> String:
	stop()
	var r := result()
	return "[BENCHX] %s 帧数 %d 平均 %.2fms 中位 %.2f 99%% %.2f | 脚本 %.2f 渲染 %.2f 物理等 %.2f | 渲染CPU %.2f GPU %.2f | draws %.0f 三角形 %.0f 物体 %.0f | %s" % [
		tag, int(r["n"]), float(r["ms"]), float(r["med"]), float(r["p99"]), float(r["proc"]), float(r["rend"]), float(r["other"]),
		float(r["rcpu"]), float(r["rgpu"]), float(r["draws"]), float(r["prims"]), float(r["objs"]), mem_line()]

static func _mb(v: float) -> float:
	return v / 1048576.0

static func mem() -> Dictionary:
	return {"static": _mb(Performance.get_monitor(Performance.MEMORY_STATIC)), "static_max": _mb(Performance.get_monitor(Performance.MEMORY_STATIC_MAX)),
		"video": _mb(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)), "tex": _mb(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)),
		"buf": _mb(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED)), "objs": Performance.get_monitor(Performance.OBJECT_COUNT),
		"nodes": Performance.get_monitor(Performance.OBJECT_NODE_COUNT), "res": Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)}

static func mem_line() -> String:
	var d := mem()
	return "内存 静态 %.1f MB（峰值 %.1f）显存 %.1f MB（纹理 %.1f 缓冲 %.1f）对象 %d 节点 %d 资源 %d" % [float(d["static"]), float(d["static_max"]),
		float(d["video"]), float(d["tex"]), float(d["buf"]), int(d["objs"]), int(d["nodes"]), int(d["res"])]

# --bench --benchmap=N：只跑第 N 张图（CI 的 A/B 按图交替 新 / 旧 / 旧 / 新，机器快慢的变化两边一样），不量 HUD 开关和车模池内存
static func bench_map() -> int:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--benchmap="):
			return int(a.substr(11))
	return -1

func skip_map(mi: int) -> bool:
	var b := bench_map()
	return b >= 0 and mi != b

func full_run() -> bool:
	return bench_map() < 0

# 按图交替跑（--benchmap）时，载入后先开 SETTLE_US 再量：引擎在后台编特化管线（先用通用着色器顶着），刚载入的几秒两边都偏慢、抖得厉害
#（新进程第一张图要编的最多；CI 47261819300 里银岭峠单独跑比全量跑里慢三成）。全量跑照旧（90 帧后就量），和以前的 [BENCH] 一样
const SETTLE_US := 6000000

func settle() -> void:
	if full_run():
		return
	var ts := Time.get_ticks_usec()
	while Time.get_ticks_usec() - ts < SETTLE_US:
		await get_tree().process_frame

# 界面（HUD）开 / 关：同一段自动漂移（每段 seek 回 SEEK_T 秒、追车镜头、不开运镜，两边的运镜不一样），开关开 / 关关开各量 HUD_US。
# 关掉 HUD 的那两段就是“只有 3D 和脚本”的帧时间，两边一比能分出新增的帧时间有多少在界面上
const SEEK_T := 3.0
const HUD_US := 3000000

func hud_ab(m: Node, vrid: RID, tag: String) -> String:
	var car: Node = m.get("car")
	var cam: Node = m.get("cam")
	var ui: CanvasItem = m.get("ui")
	var auto: Variant = car.get("auto") if car != null else null
	if auto == null or ui == null or cam == null:
		return "[BENCHHUD] %s 没有自动漂移 / 界面，跳过" % tag
	var dir0: Variant = cam.get("director")
	cam.set("director", false)
	var res := {true: [], false: []}
	for on in [true, false, false, true]:
		auto = car.get("auto")
		if auto == null:
			break
		auto.call("seek", SEEK_T)
		cam.call("snap")
		ui.visible = on
		for i in 20:
			await get_tree().process_frame
		begin(vrid)
		var ts := Time.get_ticks_usec()
		while Time.get_ticks_usec() - ts < HUD_US:
			await get_tree().process_frame
		stop()
		(res[on] as Array).append(result())
	ui.visible = true
	cam.set("director", dir0)
	var out := "[BENCHHUD] %s" % tag
	for on in [true, false]:
		var rs: Array = res[on]
		if rs.is_empty():
			continue
		var s := {}
		for k in ["ms", "proc", "rend", "other", "rcpu", "draws", "prims"]:
			var v := 0.0
			for r in rs:
				v += float((r as Dictionary)[k])
			s[k] = v / float(rs.size())
		out += " | HUD %s %.2fms 脚本 %.2f 渲染 %.2f 物理等 %.2f 渲染CPU %.2f draws %.0f 三角形 %.0f" % ["开" if on else "关", float(s["ms"]), float(s["proc"]),
			float(s["rend"]), float(s["other"]), float(s["rcpu"]), float(s["draws"]), float(s["prims"])]
	return out

# 随机效果的车模池（ChaosWorld._cv_prewarm，两边都有）：大换车预载（v2.14，每种车 1 辆）和路人车预热（每种车 3 辆）各多占多少内存。
# 在当前地图上量；建的车模是隐藏的，量完留在池里（跑分到此结束）
func car_pool_mem(m: Node) -> void:
	var ch: Node = m.get("chaos")
	var cw: Variant = ch.get("_cw") if ch != null else null
	if cw == null:
		print("[BENCHMEM] 没有 chaos._cw，跳过")
		return
	for i in 20:
		await get_tree().process_frame
	var a := mem()
	for c in GameData.cars:
		cw.call("_cv_prewarm", String(c["id"]), 1)
	for i in 20:
		await get_tree().process_frame
	var b := mem()
	for c in GameData.cars:
		cw.call("_cv_prewarm", String(c["id"]), 3)
	for i in 20:
		await get_tree().process_frame
	var c3 := mem()
	print("[BENCHMEM] 车型 %d 种 | 预载前 静态 %.1f MB 显存 %.1f MB | 每种 1 辆（大换车预载）+静态 %.1f MB +显存 %.1f MB | 每种 3 辆（路人车预热）+静态 %.1f MB +显存 %.1f MB | 静态峰值 %.1f MB | %s" % [
		GameData.cars.size(), float(a["static"]), float(a["video"]), float(b["static"]) - float(a["static"]), float(b["video"]) - float(a["video"]),
		float(c3["static"]) - float(a["static"]), float(c3["video"]) - float(a["video"]), float(c3["static_max"]), mem_line()])
