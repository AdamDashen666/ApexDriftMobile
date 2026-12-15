class_name GfxTest
extends RefCounted
# 画质 A/B（CI；main.gd 按命令行参数调）。v2.15 起默认比 v2.14 / v2.15（规格15：A = Gfx.real = false，B = 写实化，都用 AgX）；
# 加 --gfxab=v213 还是规格14 §4.2 的 v2.13 / 新画面（AgX、调过的 ACES）三张：
#   --gfxshots=<目录>  同一机位出三张：v2.13（Gfx.on = false）、新画面 + AgX、新画面 + 调过的 ACES（G4 给用户选）。
#                      每张图 4 个机位（追车、远景、路外草地、菜单看车）× 3 种天气 × 4 张图；顺带查地表散布（GFXTEST 行）。
#   --gfxbench         同一进程里 v2.13 / 新画面交替跑分（ABBAAB），抵消 CI 机器的波动；每段重新载图、自动漂移同一段路。
# 这两个模式都给地图临时建一份地形碰撞（Terrain_* 网格，第 16 层、"terrain" 组，车不和它碰）：
# assets-godot 的地形碰撞 / height5.bin 合进来之前，散布只能靠它找到地面。合并后 map.glb 没有 Terrain_* 网格，这一步什么都不建，
# 机位找地面改用 world.terrain_height（_ground）。

# v2.13 的树叶 / impostor 着色器（alpha scissor，没有 alpha-to-coverage）：Gfx.on = false 时塞进 Mats 的着色器缓存
const LEAF_V213 := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float wind = 1.0;
varying vec3 tint;
void vertex() {
	tint = INSTANCE_CUSTOM.r > 0.0 ? INSTANCE_CUSTOM.rgb : vec3(1.0);
	vec3 w = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float s = sin(TIME * 1.7 + w.x * 0.35 + w.z * 0.27) + 0.5 * sin(TIME * 3.1 + w.z * 0.8);
	VERTEX.xz += vec2(s, s * 0.6) * 0.055 * COLOR.a * wind;
}
void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO = t.rgb * tint * COLOR.rgb;
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALPHA = t.a * (1.0 + max(0.0, 0.5 * log2(max(dot(dFdx(UV) * vec2(textureSize(tex, 0)), dFdx(UV) * vec2(textureSize(tex, 0))), 0.0001))) * 0.22);
	ALPHA_SCISSOR_THRESHOLD = 0.42;
	ROUGHNESS = 1.0;
	BACKLIGHT = t.rgb * tint * 0.25;
}
"""

const IMPOSTOR_V213 := """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert_wrap, specular_disabled;
uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float gain = 1.18;
void vertex() {
	vec4 r = INSTANCE_CUSTOM;
	UV = r.xy + vec2((UV.x * 0.5 + UV2.x * 0.5) * r.z, UV.y * r.w);
}
void fragment() {
	vec4 t = texture(tex, UV);
	ALBEDO = t.rgb * gain * COLOR.rgb;
	if (!FRONT_FACING) NORMAL = -NORMAL;
	ALPHA = t.a * (1.0 + max(0.0, 0.5 * log2(max(dot(dFdx(UV) * vec2(textureSize(tex, 0)), dFdx(UV) * vec2(textureSize(tex, 0))), 0.0001))) * 0.25);
	ALPHA_SCISSOR_THRESHOLD = 0.38;
	ROUGHNESS = 1.0;
}
"""

const CHASE := [9.0, 8.0, 12.0, 3.0, 10.0, 10.0, 9.0]     # 各图追车机位：自动漂移第几秒（和 --shots 的第一张一样）
# v2.15 --gfxlite（CI 软件 Vulkan）每张图只拍一种天气：挑有写实化内容的（星汐湾拍雨夜：雨丝、湿路水花、楼窗室内）
const LITE_W := [0, 0, 0, 0, 0, 1, 0]
static var fails := 0
static var ab_v214 := not OS.get_cmdline_user_args().has("--gfxab=v213")

static func _ck(ok: bool, msg: String) -> void:
	print(("[GFXTEST]   ok   " if ok else "[GFXTEST]   FAIL ") + msg)
	if not ok:
		fails += 1

# 切 A / B：v2.15 默认 v2.14（Gfx.real = false）/ 写实化；--gfxab=v213 时切 v2.13 / 新画面：开关 + 树叶着色器（Mats 缓存里按名字换；之后重新载图才生效）
static func set_mode(on: bool) -> void:
	Mats.ensure_globals()     # 现在的树叶 / impostor 着色器里有全局 uniform（规格15 云影）：直接塞进缓存编之前要先注册
	Gfx.real = on
	if ab_v214:
		Gfx.on = true
		return
	Gfx.on = on
	for p in [["leaf", Mats.LEAF, LEAF_V213], ["imp", Mats.IMPOSTOR, IMPOSTOR_V213]]:
		var s := Shader.new()
		s.code = p[1] if on else p[2]
		Mats.cache["sh_" + String(p[0])] = s

# 临时地形碰撞（Terrain_* 网格的三角面，第 16 层，"terrain" 组）
static func terrain(w: World) -> StaticBody3D:
	var faces := PackedVector3Array()
	for c in w.get_children():
		var mi := c as MeshInstance3D
		if mi != null and String(mi.name).begins_with("Terrain"):
			var f := mi.mesh.get_faces()
			faces.append_array(mi.transform * f)
	if faces.is_empty():
		return null
	var body := StaticBody3D.new()
	body.name = "GfxTestTerrain"
	body.collision_layer = Scatter.TEST_LAYER
	body.collision_mask = 0
	body.add_to_group(Scatter.TERRAIN_GROUP)
	var cs := CollisionShape3D.new()
	var sh := ConcavePolygonShape3D.new()
	sh.backface_collision = true
	sh.set_faces(faces)
	cs.shape = sh
	body.add_child(cs)
	w.add_child(body)
	return body

static func _ground(w: World, x: float, z: float) -> float:
	# 合并后（v214-int）：map.glb 里不再有 Terrain_* 网格（临时碰撞建不出来），地面高度用 world 的高度表（assets-godot，和地形碰撞同一套数据）；
	# 不在高度网格里时才打临时碰撞
	var th := w.terrain_height(x, z)
	if not is_nan(th):
		return th
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, 900.0, z), Vector3(x, -400.0, z), Scatter.TEST_LAYER)
	var hit := w.get_world_3d().direct_space_state.intersect_ray(q)
	return (hit["position"] as Vector3).y if not hit.is_empty() else NAN

# 散布能放东西的地面：从上往下打射线，什么都没打到、打到地形、或者打到的东西比地面低 1 m 以上（和 scatter.gd 的判法一样）
static func _bare(w: World, p: Vector3, h: float) -> bool:
	var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, h + 60.0, p.z), Vector3(p.x, h - 5.0, p.z), Scatter.RAY_MASK)
	var hit := w.get_world_3d().direct_space_state.intersect_ray(q)
	return hit.is_empty() or Scatter._is_ground(hit) or (hit["position"] as Vector3).y < h - 1.0

# 远景机位：沿赛道每 60 m 看两侧 150 m 处比路面低多少，挑最低的（山谷、湖、海），从路边抬高 6 m 往那边看
static func _vista(w: World) -> Array:
	var tr := w.track
	var wat: Variant = w.meta.get("water", null)
	var best := -1.0e9
	var res: Array = []
	var s := 30.0
	while s < tr.length:
		var p := tr.point(s, 0.0)
		for side in [-1.0, 1.0]:
			var q := tr.point(s, side * 150.0)
			var h := _ground(w, q.x, q.z)
			if wat != null:
				h = maxf(h, float(wat)) if not is_nan(h) else float(wat)
			if is_nan(h):
				continue
			var drop := p.y - h
			if drop > best:
				best = drop
				var c := tr.point(s, side * 12.0) + Vector3(0, 6.0, 0)
				res = [c, Vector3(q.x, h + drop * 0.35, q.z), s]
		s += 60.0
	return res

# 路外草地机位：离中线 46 m、地面比较平的地方，离地 1.3 m，看前面 25 m 的路
static func _field(w: World) -> Array:
	var tr := w.track
	if w.map_id == "AkaneWind":
		# 海上桥没有草地，从桥外看护栏、车道与海面。
		return [tr.point(180.0, 22.0) + Vector3.UP * 5.0, tr.point(204.0, 0.0), 204.0]
	var wat: Variant = w.meta.get("water", null)
	var best := 1.0e9
	var res: Array = []
	# 游乐场：赛道在大平台里面，路外草地在平台四边外面（离平台边 45 m，看平台边往里 20 m）
	var bd: Array = w.meta.get("bounds", [])
	if w.meta.get("free", false) and bd.size() == 4:
		var x0 := float(bd[0])
		var x1 := float(bd[1])
		var z0 := float(bd[2])
		var z1 := float(bd[3])
		for f in [0.3, 0.5, 0.7]:
			var xm := lerpf(x0, x1, f)
			var zm := lerpf(z0, z1, f)
			for c in [[Vector2(x0 - 45.0, zm), Vector2(x0 - 60.0, zm), Vector2(x0 + 20.0, zm + 30.0)],
					[Vector2(x1 + 45.0, zm), Vector2(x1 + 60.0, zm), Vector2(x1 - 20.0, zm + 30.0)],
					[Vector2(xm, z0 - 45.0), Vector2(xm, z0 - 60.0), Vector2(xm + 30.0, z0 + 20.0)],
					[Vector2(xm, z1 + 45.0), Vector2(xm, z1 + 60.0), Vector2(xm + 30.0, z1 - 20.0)]]:
				var a: Vector2 = c[0]
				var b: Vector2 = c[1]
				var t: Vector2 = c[2]
				var ha := _ground(w, a.x, a.y)
				var hb := _ground(w, b.x, b.y)
				if is_nan(ha) or is_nan(hb) or absf(ha - hb) > 3.0 or (wat != null and ha < float(wat) + 1.0):
					continue
				var score := absf(ha) + absf(ha - hb) * 2.0
				if score < best:
					best = score
					res = [Vector3(a.x, ha + 1.3, a.y), Vector3(t.x, 0.8, t.y), 0.0]
		return res
	var s := 40.0
	while s < tr.length:
		var p := tr.point(s, 0.0)
		for side in [1.0, -1.0]:
			var a := tr.point(s, side * 46.0)
			var b := tr.point(s, side * 60.0)
			var ha := _ground(w, a.x, a.z)
			var hb := _ground(w, b.x, b.z)
			if is_nan(ha) or is_nan(hb) or absf(ha - hb) > 3.0 or (wat != null and ha < float(wat) + 1.0):
				continue
			var score := absf(ha - p.y) + absf(ha - hb) * 2.0
			# 铺了地面的地方（星汐湾摩天轮下的广场、房子）散布本来就不放，CI 47498317603 选到广场上只有 5 丛草：尽量挑长草的地
			if not (_bare(w, a, ha) and _bare(w, b, hb)):
				score += 1000.0
			if score < best:
				best = score
				var t := tr.point(s + 25.0, side * 6.0)
				res = [Vector3(a.x, ha + 1.3, a.z), t + Vector3(0, 0.8, 0), s + 25.0]
		s += 80.0
	return res

static func _load(m, mi: int, on: bool) -> World:
	set_mode(on)
	Save.car = [0, 5, 4, 1, 7, 8, 11][mi]
	m.loaded_map = -1
	m.load_map(mi)
	m.car.set_car(Save.car, int(Save.paints[Save.car]))
	var w: World = m.world
	terrain(w)
	for i in 3:
		await m.get_tree().physics_frame
	return w

static func _chase(m, mi: int) -> void:
	m.goto_menu()
	m.st = 3                     # St.PLAY
	m.ui.screen = "play"
	m.cam.orbit = false
	m.car.locked = false
	m.ui.count = 0.0
	m.begin_auto()
	m.cam.director = false
	m.car.auto.seek(float(CHASE[mi]))
	m.cam.snap()
	m.cam.make_current()

# 固定机位；车停在机位旁边的路上（v[2] = 赛道上的位置，米），画面里的雾顶等按车算的东西和正常开车时一样
static func _fixed(m, cam: Camera3D, v: Array) -> void:
	if m.car.auto != null:
		m.car.stop_auto(false)
	m.goto_menu()
	var tr: Track = m.world.track
	var p := tr.point(float(v[2]), 0.0)
	tr.query(p, -1)
	m.car.teleport(p + Vector3(0, 0.06, 0), atan2(tr.q_dir.y, tr.q_dir.x))
	cam.global_position = v[0]
	cam.look_at(v[1], Vector3.UP)
	cam.make_current()

static func _menu(m) -> void:
	if m.car.auto != null:
		m.car.stop_auto(false)
	m.goto_menu()
	m.cam.orbit_yaw = 2.4
	m.cam.make_current()

static func shots(m, dir: String) -> void:
	Referee.ratio_on = false     # --fixed-fps 跑：不比物理步数和真实时间（和 --shots 一样）
	m.external = true
	m.sfx.enabled = false
	Save.sound = false
	# v2.15 --gfxq=3：按这个画质档拍（极致档；配 --rendering-method forward_plus 就是 Forward+ 的样子，规格15 §7）
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--gfxq="):
			Save.quality = clampi(int(a.substr(7)), 0, 3)
			m.perf.setup(Save.quality)
			print("[GFX] 画质档 %d（%s）" % [Save.quality, RenderingServer.get_current_rendering_method()])
	m.perf.fixed_scale = 1.0
	m.perf.apply()
	m.ui.visible = false
	var cam := Camera3D.new()
	cam.near = 0.15
	cam.far = 22000.0
	cam.fov = 62.0
	m.add_child(cam)
	await m.get_tree().process_frame
	_unit()
	var tone0 := Gfx.tone
	# --gfxlite（CI 的软件 Vulkan，慢）：只出第一种天气的追车和路外草地两个机位
	var lite := OS.get_cmdline_user_args().has("--gfxlite")
	var names := ["fuji", "momiji", "kuro", "park", "ginrei", "hoshi", "akane"]
	# --gfxmaps=0,4,5：只拍这几张图（默认七张；--gfxab=v213 默认四张老图：两张新图没有 v2.13 的图可比）
	# 三元式里的数组字面量是无类型 Array，赋给 Array[int] 会在运行时报错，所以分开写
	var sel: Array[int] = [0, 1, 2, 3, 4, 5, 6]
	if not ab_v214:
		sel = [0, 1, 2, 3]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--gfxmaps="):
			sel = []
			for t in a.substr(10).split(",", false):
				sel.append(int(t))
	for mi in sel:
		if mi >= GameData.MAPS.size():
			continue
		var views := {}
		for on in [false, true]:
			var t0 := Time.get_ticks_msec()
			var w: World = await _load(m, mi, on)
			print("[GFX] load %s %s %dms" % [GameData.MAPS[mi]["id"], ("v215" if on else "v214") if ab_v214 else ("new" if on else "v213"), Time.get_ticks_msec() - t0])
			if not on:
				views["vista"] = _vista(w)
				views["field"] = _field(w)
				_ck(not (views["vista"] as Array).is_empty() and not (views["field"] as Array).is_empty(), "%s 找到远景和路外草地机位 %s / %s" % [w.map_id, str(views["vista"]), str(views["field"])])
			for wk in (1 if lite else 3):
				var wi: int = (LITE_W[mi] if ab_v214 else 0) if lite else wk
				Save.weather[mi] = wi
				w.set_weather(wi)
				m._light_fx()
				for vn in (["chase", "field"] if lite else ["chase", "vista", "field", "car"]):
					if vn == "chase":
						_chase(m, mi)
					elif vn == "car":
						_menu(m)
					elif (views[vn] as Array).is_empty():
						continue
					else:
						_fixed(m, cam, views[vn])
					if on and w.scatter != null:
						await m.get_tree().process_frame
						w.scatter.fill_now()
					# 镜头先就位两帧，然后暂停场景树再拍：车、烟、镜头都停在同一个状态，几张图只差画质设置
					# （暂停时照样出画面；雾顶等按相机算的东西在暂停前已经跟好）
					await m.get_tree().process_frame
					await m.get_tree().process_frame
					m.get_tree().paused = true
					var base := "%s_w%d_%s" % [names[mi], wi, vn]
					if ab_v214:
						Gfx.tone = Gfx.TONE_AGX
						w.refresh_look()
						await m._cap(dir, base + ("_b_v215" if on else "_a_v214"), 8)
					elif not on:
						Gfx.tone = Gfx.TONE_V213
						await m._cap(dir, base + "_a_v213", 8)
					else:
						Gfx.tone = Gfx.TONE_AGX
						w.refresh_look()
						await m._cap(dir, base + "_b_agx", 8)
						Gfx.tone = Gfx.TONE_ACES
						w.refresh_look()
						await m._cap(dir, base + "_c_aces", 6)
					m.get_tree().paused = false
					if on and wi == 0 and vn == "field":
						_check_scatter(w)
					if on and vn == "chase":
						_check_env(m, w, mi, wi)
						if w.map_id == "HoshishioBay" and wi == 1:
							_check_rain_night(m.get_viewport().get_texture().get_image())
					if ab_v214 and vn == "chase":
						_check_real(m, w, mi, wi, on)
			if m.car.auto != null:
				m.car.stop_auto(false)
	Gfx.tone = tone0
	set_mode(true)
	m.cam.make_current()
	m.ui.visible = true
	print("GFXTEST %s fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	m.get_tree().quit(0)

# v2.15 写实化开没开对（RealFx、Fx、BodyLean 的状态；不看画面）
static func _check_real(m, w: World, mi: int, wi: int, on: bool) -> void:
	var rf := w.real_fx
	var rl := Gfx.real_look(w.map_id, wi, w.wx)
	var cloud_want := on and float(rl["cloud"]) > 0.0 and w.quality >= 1
	var rain_want := on and float(rl["rain"]) > 0.0
	var road: ShaderMaterial = w.mats["Road"]
	var ok := rf != null and rf._cloud_on == cloud_want
	ok = ok and road.get_shader_parameter("light_map") is Texture2D
	ok = ok and bool(road.get_shader_parameter("baked")) == (on and w.quality >= 1)
	ok = ok and ((rf.rain != null and rf.rain.visible) == rain_want)
	ok = ok and ((rf._vig != null and rf._vig.visible) == on)
	ok = ok and ((m.fx.spray_k > 0.0) == on)
	_ck(ok, "%s 天气 %d %s：云影 %s 雨丝 %s 暗角 %s 水花倍数 %.2f 车身侧倾 %.2f° / %.2f°" % [GameData.MAPS[mi]["id"], wi, "v2.15" if on else "v2.14",
		rf._cloud_on if rf != null else "-", (rf.rain != null and rf.rain.visible) if rf != null else "-", (rf._vig != null and rf._vig.visible) if rf != null else "-",
		m.fx.spray_k, rad_to_deg(m.car.lean.rx), rad_to_deg(m.car.lean.rz)])

# 不依赖画面的小检查
static func _unit() -> void:
	# v2.15：按天气的写实化参数（同 UE 的 ApexWeatherV215.cpp）和车身侧倾的弹簧阻尼
	var r0 := Gfx.real
	Gfx.real = true
	var hr := Gfx.real_look("HoshishioBay", 1, {"night": true})
	var tp := Gfx.real_look("TrainingPark", 2, {"night": true})
	var fj := Gfx.real_look("FujiSakura", 0)
	var gs := Gfx.real_look("GinreiPass", 2)
	_ck(float(hr["rain"]) == 1.0 and float(hr["cloud"]) == 0.0 and is_equal_approx(float(hr["vig"]), 0.32) and float(tp["cloud"]) == 0.0
		and is_equal_approx(float(fj["cloud"]), 0.45) and is_equal_approx(float(fj["scale"]), 1100.0) and float(gs["cloud"]) == 0.0 and is_equal_approx(float(fj["vig"]), 0.25),
		"R1/R2 按天气：星汐湾雨夜下雨、训练场夜间无云影、富士晴天云影 0.45 / 1100 m、银岭飘雪无云影、暗角白天 0.25 夜里 0.32")
	Gfx.real = false
	var off := Gfx.real_look("HoshishioBay", 1, {"night": true})
	_ck(float(off["rain"]) == 0.0 and float(off["vig"]) == 0.0 and float(Gfx.real_look("FujiSakura", 0)["cloud"]) == 0.0, "Gfx.real = false：写实化全关（v2.14 的画面）")
	Gfx.real = r0
	var bl := BodyLean.new()
	for i in 240:
		bl.step(0.0, 9.81, 1.0 / 120.0)
	var xf := bl.xform(1.45, -1.45, 0.8, 0.0)
	_ck(absf(rad_to_deg(bl.rx) + 3.0) < 0.15 and absf(bl.rz) < 0.001 and xf.origin.length() < 0.06, "R9 车身侧倾：1 g 右转 2 秒后车身往左倒 %.2f°（目标 3°），绕外侧车轮转（车身原点只挪 %.3f m）" % [rad_to_deg(-bl.rx), xf.origin.length()])
	var pk := 0.0
	bl.reset()
	for i in 240:
		bl.step(0.0, 9.81, 1.0 / 120.0)
		pk = maxf(pk, -rad_to_deg(bl.rx))
	_ck(pk > 3.05 and pk < 3.6, "R9 车身侧倾：阻尼比 0.55 有一点过冲（峰值 %.2f°）" % pk)
	_ck(Gfx.apple_gen("Apple A14 GPU") == 14 and Gfx.apple_gen("Apple A17 Pro GPU") == 17 and Gfx.apple_gen("Apple A12 GPU") == 12
		and Gfx.apple_gen("Apple M2 GPU") == 99 and Gfx.apple_gen("Apple Paravirtual device") == 0, "G7 认芯片代数：A14 / A17 Pro / A12 / M2 / 虚拟显卡")
	_ck(not Gfx.metalfx_ok() or OS.get_name() == "iOS", "G7 不是 iOS 时不提供 MetalFX 设置（%s）" % OS.get_name())
	var wx := GameData.weather("FujiSakura", 0)
	var f := Gfx.fog_base(wx, 0.5)
	var r: Color = Gfx.SKY_AVG["FujiClear"]
	var back := Color(0.5 * f.r + 0.5 * r.r, 0.5 * f.g + 0.5 * r.g, 0.5 * f.b + 0.5 * r.b)
	_ck(back.is_equal_approx(wx["fog"]), "G1 空气透视的雾色补偿：各方向平均回到天气雾色 %s" % str(back))
	# 每张图每种天气的数据（v2.14 两张新图的 A/B 截图不跑：没有 v2.13 可比，画面看 --shots）：天空图在 sky.json 和 SKY_AVG 里、
	# 雾色补偿不被压到 0（天气雾色 ≥ ap × 地平线平均色）、泛光规则（星汐湾两档夜里开、蓝调黄昏不开；银岭峠不开）、只有银岭峠飘雪阴天下雪
	var bad: Array = []
	for mi in GameData.MAPS.size():
		var id := String(GameData.MAPS[mi]["id"])
		for wi in 3:
			var w := GameData.weather(id, wi)
			var lk := Gfx.look(id, wi, w)
			var sky := String(w["sky"])
			var fb := Gfx.fog_base(w, float(lk["ap"]))
			if not GameData.sky_info.has(sky) or not Gfx.SKY_AVG.has(sky) or minf(fb.r, minf(fb.g, fb.b)) < 0.005:
				bad.append("%s/%d 天空 %s 雾色 %s" % [id, wi, sky, str(fb)])
			var glow: bool = w["night"] and w.get("glow", true)
			var want_glow: bool = (id in ["KuroshioCircuit", "AkaneWind"] and wi == 1) or (id == "TrainingPark" and wi == 2) or (id == "HoshishioBay" and wi < 2)
			var want_snow := 1.0 if id == "GinreiPass" and wi == 2 else 0.0
			if glow != want_glow or not is_equal_approx(float(w["snow"]), want_snow) or float(lk["hf"]) > 0.0 and (id == "GinreiPass" or id == "HoshishioBay"):
				bad.append("%s/%d 泛光 %s 降雪 %.1f 高度雾 %.3f" % [id, wi, glow, float(w["snow"]), float(lk["hf"])])
	_ck(bad.is_empty(), "%d 张图 × 3 种天气的天空 / 雾色补偿 / 泛光 / 降雪数据：%s" % [GameData.MAPS.size(), "都对" if bad.is_empty() else str(bad)])

# 检查画面中下方的车和路，避开天空。体积雾贴图创建失败时，环境参数仍能通过检查。
static func _check_rain_night(frame: Image) -> void:
	frame.resize(10, 10, Image.INTERPOLATE_LANCZOS)
	var lit := 0
	for y in range(5, 9):
		for x in range(2, 8):
			if frame.get_pixel(x, y).v > 0.07:
				lit += 1
	_ck(lit >= 6, "星汐湾雨夜：车身和路面可见，亮区 %d/24" % lit)

# 雾、调色、泛光在新画面里的设定（每张图每种天气的追车机位后查一次）
static func _check_env(m, w: World, mi: int, wi: int) -> void:
	var e := w.env
	var night: bool = w.wx["night"] and w.wx.get("glow", true)     # 同 World._post：夜里天气写了 glow = false 的不开泛光
	var ok := e.fog_aerial_perspective > 0.0 and absf(e.fog_density - float(w.wx["fog_d"])) < 0.000001 and e.fog_sky_affect == 0.0
	ok = ok and e.adjustment_enabled == w.adjust_base() and (e.glow_enabled == (night or Gfx.hq(w.quality)))
	# v2.15 极致档 + Forward+：屏幕空间遮蔽 / 反射、太阳软阴影开着；别的档、Mobile 渲染器、v2.14 画面（Gfx.on = false）都关
	var fpx := w.fplus_fx() and w.fp_load < 2
	ok = ok and e.ssao_enabled == fpx and e.ssr_enabled == fpx and (w.sun.light_angular_distance > 0.0) == w.fplus_fx()
	var hf := e.fog_height_density > 0.0
	if GameData.MAPS[mi]["id"] == "MomijiTouge" and wi == 1:
		var c: Camera3D = m.get_viewport().get_camera_3d()
		var y0 := c.global_position.y
		if not is_nan(w._car_y):
			y0 = minf(y0, w._car_y + 3.0)
		ok = ok and hf and absf(e.fog_height - (y0 - 14.0)) < 1.0
	_ck(ok, "%s 天气 %d：空气透视 %.2f 太阳散射 %.2f 高度雾 %.3f@%.1f 雾密度 %.5f（天气原值）调色 %s 泛光 %s 遮蔽 %s 反射 %s 间接光 %s 体积雾 %s" % [GameData.MAPS[mi]["id"], wi,
		e.fog_aerial_perspective, e.fog_sun_scatter, e.fog_height_density, e.fog_height, e.fog_density, e.adjustment_enabled, e.glow_enabled,
		e.ssao_enabled, e.ssr_enabled, e.ssil_enabled, e.volumetric_fog_enabled])

# 地表散布：有东西、离路够远、不在水下 / 平台上、重新生成结果一样
static func _check_scatter(w: World) -> void:
	var sc := w.scatter
	if w.map_id == "AkaneWind":
		_ck(sc == null or sc.instance_count()[0] == 0, "海上赛道不铺草")
		return
	if sc == null:
		_ck(false, "%s 没有建散布" % w.map_id)
		return
	var n := sc.instance_count()
	var near_g := 1.0e9
	var near_d := 1.0e9
	var low := 0
	var pad := 0
	var wat: Variant = w.meta.get("water", null)
	var pts: Array = []
	for k in 3:
		var ps := sc.sample_positions(k, 100000)
		for p in ps:
			w.track.query(p, -1)
			if k == 0:
				near_g = minf(near_g, w.track.q_dist)
			else:
				near_d = minf(near_d, w.track.q_dist)
			if wat != null and p.y < float(wat) - 0.3:
				low += 1
			if sc._pad.size.x > 0.0 and sc._pad.has_point(Vector2(p.x, p.z)):
				pad += 1
			pts.append(p)
	# 全部回收、在同一个相机位置重新生成：位置集合要一模一样（确定性）
	sc.clear()
	sc.fill_now()
	var pts2: Array = []
	for k in 3:
		for p in sc.sample_positions(k, 100000):
			pts2.append(p)
	var same := pts.size() == pts2.size()
	if same:
		var a := pts.map(func(v: Vector3) -> String: return "%.2f,%.2f,%.2f" % [v.x, v.y, v.z])
		var b := pts2.map(func(v: Vector3) -> String: return "%.2f,%.2f,%.2f" % [v.x, v.y, v.z])
		a.sort()
		b.sort()
		same = a == b
	var per_cell := float(sc.st_us) / maxf(1.0, float(sc.st_cells)) / 1000.0
	# v2.15：散布按实际位置挡掉起放距离以内的（scatter.gd _gen；以前只看 5 m 采样点上插值的概率，发夹弯里会靠里几米）。
	# 起放距离：草 _inner（有路边草带的图从草带外缘 19 m 起，没有的 12.5 m）、花和碎石 _inner2（12.5 m），都在路面半宽 8.95 m + 路肩以外；
	# 散布量的是到中线点（3 m 一个）的距离，比到中线的实际距离远不到 0.1 m
	var min_g := maxf(sc._inner, 12.5) - 0.2
	var min_d := maxf(sc._inner2, 12.5) - 0.2
	_ck(n[0] > 40 and near_g >= min_g and near_d >= min_d and low == 0 and pad == 0 and same,
		"%s 散布：草 %d 花 %d 碎石 %d，块 %d（池 %d），离中线最近 草 %.1f m（≥ %.1f）/ 花石 %.1f m（≥ %.1f），水下 %d，平台上 %d，重新生成一样 %s，平均每格 %.2f ms，单帧最多 %.2f ms，高度来源 %s" % [
			w.map_id, n[0], n[1], n[2], sc.active_blocks(), sc.slot_count(), near_g, min_g, near_d, min_d, low, pad, same, per_cell,
			sc.st_max_us / 1000.0, "高度表" if sc._has_h else "射线"])
	if not sc._has_h:
		_check_h5(w)

# height5.bin 的路子（assets-godot 的数据还没有）：在相机周围 ±100 m 用临时地形碰撞造一张 5 m 的 float16 高度表塞给散布，
# 重新生成，看实例的高度和地面对得上（只埋进去一点）、离路和水的规则照样生效；查完换回射线
static func _check_h5(w: World) -> void:
	var sc := w.scatter
	var cp: Vector3 = w.get_viewport().get_camera_3d().global_position
	var n := 41
	var x0 := snappedf(cp.x, 5.0) - 100.0
	var z0 := snappedf(cp.z, 5.0) - 100.0
	var bytes := PackedByteArray()
	bytes.resize(n * n * 2)
	for j in n:
		for i in n:
			var h := _ground(w, x0 + 5.0 * i, z0 + 5.0 * j)
			bytes.encode_half((j * n + i) * 2, h if not is_nan(h) else -500.0)
	sc._h5 = bytes
	sc._hf = PackedFloat32Array()
	sc._has_h = true
	sc._hx0 = x0
	sc._hz0 = z0
	sc._hdx = 5.0
	sc._hnx = n
	sc._hnz = n
	sc.clear()
	sc.fill_now()
	var cnt := 0
	var sum := 0.0
	var worst := 0.0
	var near := 1.0e9
	for k in 3:
		for p in sc.sample_positions(k, 100000):
			var g := _ground(w, p.x, p.z)
			if is_nan(g):
				continue
			var d := g - p.y
			sum += d
			worst = maxf(worst, absf(d - 0.1))
			cnt += 1
			w.track.query(p, -1)
			near = minf(near, w.track.q_dist)
	var mean := sum / maxf(1.0, float(cnt))
	_ck(cnt > 40 and mean > -0.1 and mean < 0.35 and worst < 0.9 and near >= 10.5,
		"%s height5 路子：%d 个实例，比地面平均低 %.2f m、最差偏 %.2f m，离中线最近 %.1f m" % [w.map_id, cnt, mean, worst, near])
	sc._h5 = PackedByteArray()
	sc._has_h = false
	sc.clear()
	sc.fill_now()

# ---------------------------------------------------------------- 跑分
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
	# v2.13 对比：每张图白天；红枫晨雾（高度雾）、黑潮夜里（泛光）。v2.15 对比：富士雨后（云影最重）、红枫晴天、银岭晴天、星汐湾雨夜（雨丝、水花、楼窗室内）和星夜、黑潮晴天
	var plan := [[0, 2], [1, 0], [4, 0], [5, 1], [5, 0], [2, 2]] if ab_v214 else [[0, 0], [1, 0], [2, 0], [3, 0], [1, 1], [2, 1]]
	var order := [false, true, true, false, false, true]           # ABBAAB：抵消机器随时间的漂移
	var summary: Array = []
	for pl in plan:
		var mi: int = pl[0]
		var wi: int = pl[1]
		var acc := {false: [], true: []}
		for rep in order.size():
			var on: bool = order[rep]
			Save.weather[mi] = wi
			var w: World = await _load(m, mi, on)      # 载图时按 Save.weather 设天气
			m._light_fx()
			m.goto_menu()
			m.st = 3
			m.ui.screen = "play"
			m.cam.orbit = false
			m.car.locked = false
			m.ui.count = 0.0
			m.begin_auto()
			m.cam.director = false
			m.cam.make_current()
			for i in 60:
				await m.get_tree().process_frame
			if w.scatter != null:
				w.scatter.st_us = 0
			var dts: Array[float] = []
			var rc := 0.0
			var dr := 0.0
			var pr := 0.0
			var t0 := Time.get_ticks_usec()
			var last := t0
			while Time.get_ticks_usec() - t0 < 6000000:
				await m.get_tree().process_frame
				var now := Time.get_ticks_usec()
				dts.append((now - last) / 1000.0)
				last = now
				rc += RenderingServer.viewport_get_measured_render_time_cpu(vrid) + RenderingServer.get_frame_setup_time_cpu()
				dr += Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME)
				pr += Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)
			var n := dts.size()
			var sum := 0.0
			for d in dts:
				sum += d
			dts.sort()
			var fps := 1000.0 * n / sum
			(acc[on] as Array).append(fps)
			var sc_ms := 0.0
			if w.scatter != null:
				sc_ms = w.scatter.st_us / 1000.0 / maxf(1.0, float(n))
			print("[GFXBENCH] %s 天气 %d %s 第 %d 段 帧数 %d 平均 %.2fms(%.0ffps) 中位 %.2f 99%% %.2f | 渲染CPU %.2f 散布CPU %.2f | draws %.0f 三角 %.0fk | 3D 比例 %.2f" % [
				GameData.MAPS[mi]["id"], wi, ("v2.15" if on else "v2.14") if ab_v214 else ("新" if on else "v2.13"), rep + 1, n, sum / n, fps, dts[n / 2], dts[int(n * 0.99)], rc / n, sc_ms, dr / n, pr / n / 1000.0, m.perf.fixed_scale])
			m.car.stop_auto(false)
		var a: Array = acc[false]
		var b: Array = acc[true]
		var fa: float = (float(a[0]) + float(a[1]) + float(a[2])) / 3.0
		var fb: float = (float(b[0]) + float(b[1]) + float(b[2])) / 3.0
		summary.append("%s 天气 %d：%s %.0f fps，%s %.0f fps（%.0f%%）" % [GameData.MAPS[mi]["id"], wi, "v2.14" if ab_v214 else "v2.13", fa, "v2.15" if ab_v214 else "新", fb, 100.0 * fb / fa])
	for s in summary:
		print("[GFXBENCH] 汇总 ", s)
	set_mode(true)
	m.get_tree().quit(0)
