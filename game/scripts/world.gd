class_name World
extends Node3D
# 载入一张地图：网格+材质、植被 MultiMesh、碰撞、天空与光

var map_id := ""
var meta: Dictionary = {}
var track := Track.new()
var env_node: WorldEnvironment
var env: Environment
var sun: DirectionalLight3D
var wx: Dictionary = {}
var dyn_bodies: Array[RigidBody3D] = []
var dyn_home: Array[Transform3D] = []
var lamps: Array[OmniLight3D] = []
var mats: Dictionary = {}
var quality := 1            # 0 流畅 1 均衡 2 精致 3 极致（v2.15）
var cheap := false           # Mac 掉帧兜底的便宜阴影（cheap_shadows，perf.cheap 经 main._perf_step 传进来）
var petals: GPUParticles3D
var tree_lod0: Array[MultiMeshInstance3D] = []
const GRASS_CELL := 48.0
var grass_nodes: Array[MultiMeshInstance3D] = []
var _qm: Dictionary = {}
var dist_mul := 1.0          # 可见距离倍数：手机 1；Mac 按画质加大（Desk.dist_mul，载入地图时定）

# 地形（规格14 §2.1、§2.7）：height5.bin（5 m 网格，小端 float16，map.json 的 hgrid）= 地形碰撞 + 近处可见网格的高度
var road_body: StaticBody3D      # 路面、游乐场平台、Solid_ 坡道的碰撞（规格14 §1.8 的“路面”）
var terrain_body: StaticBody3D   # 地形碰撞（HeightMapShape3D，越野；带 meta "offroad" = true）
var hdata := PackedFloat32Array()   # 5 m 网格高度（Godot y），terrain_height() 用；第 j 行（Godot z）第 i 列（Godot x）
var hg_nx := 0
var hg_ny := 0
var hg_x0 := 0.0             # 网格原点（Godot x = UE x0）
var hg_z0 := 0.0             # （Godot z = UE y0）
# 地形分级距离（乘 dist_mul）：250 m 小块中心 300 m 内 5 m 网格、外面 10 m；500 m 中块中心 650 m 外换 25 m；1000 m 大块中心 1500 m 外换 50 m
const TERRAIN_LOD := [300.0, 650.0, 1500.0]

# 树（规格14 §2.7）：全区域分块。近处低模按镜头位置重建（每种树按镜头四个象限各一个 MultiMesh，镜头每走 TREE_STEP 米重选一次 tree_lod 米内的树），
# 中格（256 m）画全部树的 impostor，远格（512 m）画一部分树（导出时抽的 44%）的 impostor；两两互补（impostor 着色器里把交给别的一级画的实例收掉）。
# 距离按 v2.14 的树量定（红枫 4.4 万棵）：低模 60 m、中格 500 m、远格 1500 m，离线估算红枫沿赛道每帧 树+地形 约 23 万三角形（v2.13 约 21 万）
const TREE_IDX := 32.0
const TREE_MID := 256.0
const TREE_FAR := 512.0
const TREE_STEP := 10.0
var tree_data := PackedFloat32Array()   # trees.bin：每棵 8 个数 x, y, z（UE 米）, yaw, scale, 树种, 变体, 远处保留
var tree_idx := {}                      # Vector2i(32 m 格) -> Array[int]
var tree_near := {}                     # (树种 × 4 + 象限) × 2 + 外圈 -> MultiMeshInstance3D（近处低模；外圈 = leaf_a2c_r 以外、树叶 alpha scissor）
var tree_c := Vector3(INF, INF, INF)    # 上次选近处低模时的镜头位置
var tree_lod := 60.0                    # 低模距离（米，载入时乘 dist_mul；G8 掉帧时可以用 set_tree_lod 缩短）
const LEAF_A2C_R := 6.0
var leaf_a2c_r := LEAF_A2C_R            # v214-perf：> 0 时近处低模只有这个距离以内的树叶用 alpha-to-coverage，外圈用 alpha scissor（不透明队列，便宜）；0 = 全用
var _tree_shadow := false
var _shadow_cards: MultiMesh
var _baked_materials: Array[ShaderMaterial] = []
var _wind_farm: MeshInstance3D
var _sea_mirror: MeshInstance3D
var _city_mirrors: Node3D
var _tree_lod_used := 0.0
var _near_instances := {}  # 只保留上次近景里的静态变换和颜色，按树的序号复用
var tree_hidden := {}                   # 规格15 §5 撞断了藏起来的树（tree_data 序号 -> true；tree_break.gd 管）：近处低模不画、中格 impostor 里缩成 0
var _mid_cells := {}                    # 中格 Vector2i -> [MultiMeshInstance3D, 树的序号表]（藏树时找实例）
var ff_from := 0                        # v2.15 规格15 §7：trees.bin 里远处补种的树从第几棵起（map.json 的 trees_ff_from；没写 = 全是原来的树）
var ff_mid_keep := 1.0                  # 补种的树在中格 impostor 里画多少（按画质档，载图时定）
var ff_far := true                      # 补种的树在远格里画不画（画的话是导出时抽的 20 % 里、中格也画的那部分）
var _imp_rect: Array = []
var imp_mid: ShaderMaterial
var imp_far: ShaderMaterial
var _park_forest: Array[MultiMeshInstance3D] = []
# 地形块和树的节点各放在一个容器下面（不是 World 的直接子节点）：按子节点遍历、改可见距离的代码（掉帧兜底等）不会把分级的互补关系改乱
var terrain_root: Node3D
var tree_root: Node3D

func _init() -> void:
	env = Environment.new()
	env_node = WorldEnvironment.new()
	env_node.environment = env
	add_child(env_node)
	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 46.0
	sun.directional_shadow_fade_start = 0.75
	sun.shadow_bias = 0.04
	sun.shadow_normal_bias = 1.2
	sun.shadow_blur = 0.72
	sun.light_angular_distance = 0.0
	add_child(sun)

func load_map(id: String) -> void:
	map_id = id
	dist_mul = Desk.dist_mul(quality)
	var dir := "res://assets/maps/%s/" % id
	meta = GameData._json(dir + "map.json")
	track.setup(meta)
	_make_mats(dir)
	var scn: PackedScene = load(dir + "map.glb")
	var root := scn.instantiate()
	var road_faces := PackedVector3Array()
	var wall_faces := PackedVector3Array()
	var ice_faces := PackedVector3Array()
	var solids: Array = []
	var hl_kids: Array = []
	var hl_far := {}
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = node
		var nm := String(mi.name)
		if nm.begins_with("Col_"):
			# 规格14 §2.3：护栏 / 墙 / 水泥墩的碰撞带，只碰撞不画（画面是 Rail_ 和道具）
			wall_faces.append_array(mi.mesh.get_faces())
			continue
		for s in mi.mesh.get_surface_count():
			var m: Material = mi.mesh.surface_get_material(s)
			var key := (m.resource_name if m else "X_Prop").replace("X_", "")
			if nm.begins_with("Fairy_"):
				key = "Fairy"
			elif nm.begins_with("Trench__") and key == "Paint":
				key = "Trench"
			elif map_id == "HoshishioBay" and (nm.begins_with("Bridge_") or nm.begins_with("Elevated_")):
				key = "Parapet"
			elif nm.begins_with("StartGantry__") and key == "Glow":
				var center := mi.mesh.get_aabb().get_center()
				center.y = mi.mesh.get_aabb().end.y - 0.65
				mi.set_surface_override_material(s, Mats.make("gantry", Mats.GANTRY, {"center": center}))
				mi.extra_cull_margin = 1.0
				continue
			mi.set_surface_override_material(s, mats.get(key, mats["Prop"]))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if nm.begins_with("Bld_") and _city_mirrors != null:
			var mirror := MeshInstance3D.new()
			mirror.mesh = mi.mesh
			mirror.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mirror.extra_cull_margin = 45.0
			mirror.visibility_range_end = mi.mesh.get_aabb().size.length() * 0.5 + 108.0
			for surface in mi.mesh.get_surface_count():
				var original := mi.mesh.surface_get_material(surface)
				var board := original != null and original.resource_name == "X_Sign"
				mirror.set_surface_override_material(surface, mats["BoardReflection" if board else "CityReflection"])
			_city_mirrors.add_child(mirror)
		if map_id == "AkaneWind" and nm == "Horizon":
			_wind_farm = mi
			_sea_mirror = MeshInstance3D.new()
			_sea_mirror.mesh = mi.mesh
			_sea_mirror.material_override = Mats.make("sea_reflection", Mats.SEA_REFLECTION, {"waves": Mats.tex("macro.jpg")})
			_sea_mirror.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(_sea_mirror)
		if nm.begins_with("Road_"):
			road_faces.append_array(mi.mesh.get_faces())
		elif nm.begins_with("Ice_"):
			# v2.14 银岭峠冰湖：画 + 越野碰撞（单独一个 body，不进 terrain 组：地表散布不往冰面上撒）
			ice_faces.append_array(mi.mesh.get_faces())
		elif nm.begins_with("Refl_"):
			# 海面灯光倒影：顶点都缩在灯下方的根部，着色器才把它拉向镜头 —— 包围盒放大，免得被视锥剔掉
			mi.custom_aabb = mi.mesh.get_aabb().grow(45.0)
		elif nm.begins_with("Solid_"):
			solids.append(mi)
			# 越野土路是地面，不投影
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if nm.begins_with("Solid_Dirt") else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		elif nm.begins_with("Rail_"):
			mi.visibility_range_end = 420.0 * dist_mul
		elif nm.begins_with("Marks_"):
			mi.sorting_offset = 1.0
		if nm.contains("__c"):
			# 游乐场里切成 250m 一块的重网格：650m 外不画（Mac 更远）
			mi.visibility_range_end = 650.0 * minf(dist_mul, 1.4)
			mi.visibility_range_end_margin = 60.0
			mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED   # 渐隐要走透明管线，手机上不划算
		_name_ranges(mi, nm)
		mi.owner = null
		mi.get_parent().remove_child(mi)
		add_child(mi)
		if nm.begins_with("HF_"):
			hl_far[nm.get_slice("__", 0)] = mi
		if nm.contains("__in_"):
			hl_kids.append(mi)
	root.free()
	# HLOD：名字带 __in_HF_<键> 的近处网格挂到远处合并网格 HF_<键> 下面（visibility_parent）：远处那块因为离得近而不画时才画近处的
	for k in hl_kids:
		var kmi: MeshInstance3D = k
		var kn := String(kmi.name)
		var pk := kn.substr(kn.find("__in_") + 5).get_slice("__", 0)
		if hl_far.has(pk):
			kmi.visibility_parent = kmi.get_path_to(hl_far[pk])
	_collision(road_faces, solids)
	_walls(wall_faces)
	_ice(ice_faces)
	_terrain(dir)
	_trees(dir)
	var light_path := dir + "light.png"
	if ResourceLoader.exists(light_path):
		var light_map: Texture2D = load(light_path)
		for key in ["Road", "Pad", "Street", "Pavers", "Port", "Water"]:
			_baked_materials.append(mats[key])
		for mat in _baked_materials:
			mat.set_shader_parameter("light_map", light_map)
			mat.set_shader_parameter("baked", Gfx.real and quality >= 1)
	else:
		_baked_materials.clear()
	_clutter(dir)
	_props()
	_obs_vis()
	if meta.has("dyn"):
		_dynamic(dir)

func _make_mats(_dir: String) -> void:
	# 沥青细节图：R 细节 + GB 路面法线（规格14 G6）；平场和标线只用 R
	var det: Texture2D = Mats.tex("asphalt_n.png")
	var mac: Texture2D = Mats.tex("macro.jpg")
	var gr: Texture2D = Mats.tex("grass.jpg")
	var tint := Color(0.40, 0.50, 0.20)
	if map_id == "MomijiTouge":
		tint = Color(0.56, 0.47, 0.22)
	elif map_id == "KuroshioCircuit":
		tint = Color(0.42, 0.46, 0.24)
	# Mac（Apple GPU）路面、路肩、平场用各向异性过滤：远处路面不糊（手机不能开，见 important.md）
	var an := Desk.aniso()
	# 银岭峠是残雪覆盖的双黄线，红枫是单黄线，黑潮港湾只画边线。
	var winter := map_id == "GinreiPass"
	var yellow := winter or map_id == "MomijiTouge"
	mats["Road"] = Mats.make("road_a" if an else "road", Mats.aniso(Mats.ROAD) if an else Mats.ROAD, {
		"detail": det, "surface_map": Mats.tex("road_surface.png"), "winter": winter,
		"yellow": yellow, "center_dash": not yellow and map_id != "KuroshioCircuit", "bridge": map_id == "AkaneWind",
	})
	mats["Shoulder"] = Mats.make("shoulder_a" if an else "shoulder", Mats.aniso(Mats.SHOULDER) if an else Mats.SHOULDER, {"detail": gr, "tint": tint, "curbs": map_id == "KuroshioCircuit"})
	mats["Pad"] = Mats.make("pad_a" if an else "pad", Mats.aniso(Mats.PAD) if an else Mats.PAD, {"detail": det, "macro_t": mac})
	mats["Paint"] = Mats.make("vcol", Mats.VCOL, {"rough": 0.5, "spec": 0.45})
	mats["Marks"] = Mats.make("marks", Mats.MARKS, {"detail": det})
	mats["Prop"] = Mats.make("vcol", Mats.VCOL, {"rough": 0.8, "spec": 0.25, "emit": 0.0})
	# 赤岬护栏按线性值导出。雪景提亮背光的房顶和路肩，保留木料和岩石的明暗。
	if map_id == "AkaneWind":
		mats["Prop"].set_shader_parameter("raw", 1.0)
	elif map_id == "KuroshioCircuit":
		mats["Concrete"] = Mats.make("vcol", Mats.VCOL, {"rough": 0.86, "spec": 0.23, "raw": 1.0})
	elif winter:
		mats["Prop"].set_shader_parameter("raw", 0.75)
	mats["Far"] = Mats.make("vcolf", Mats.VCOL_FLAT, {"fuji": map_id in ["FujiSakura", "TrainingPark"]})
	mats["Rail"] = Mats.make("rail", Mats.RAIL)
	mats["Water"] = Mats.make("water", Mats.WATER)
	# ---- v2.14 两张新图（规格14 §5、MAPS_v2.14_plan §6.6）用的材质；老图的 map.glb 里没有这些键，建了也不用
	# 路灯光斑（星汐湾 spots.png，map.json spot_box）：路面、街道、铺砖、港区混凝土夜里按天气的 spots 加上去（set_weather 推 spots）
	var sp_tex: Texture2D = load(_dir + "spots.png") if ResourceLoader.exists(_dir + "spots.png") else null
	var sb: Array = meta.get("spot_box", [0.0, 0.0, 0.0, 0.0])
	var spot := {"spot_box": Vector4(float(sb[0]), float(sb[1]), float(sb[2]), float(sb[3]))}
	if sp_tex != null:
		spot["spot_tex"] = sp_tex
		for k in spot:
			mats["Road"].set_shader_parameter(k, spot[k])
	var pv := Mats.aniso(Mats.PAVED) if an else Mats.PAVED
	for kk in [["Street", 0.0], ["Pavers", 1.0], ["Port", 2.0]]:
		var prm := {"detail": det, "macro_t": mac, "kind": kk[1]}
		prm.merge(spot)
		mats[kk[0]] = Mats.make("paved_a" if an else "paved", pv, prm)
	mats["Snow"] = Mats.make("vcol", Mats.VCOL, {"rough": 0.75, "spec": 0.3, "raw": 0.78})
	mats["Unlit"] = Mats.make("unlit", Mats.UNLIT)
	mats["Glow"] = Mats.make("glow", Mats.GLOW)
	if map_id == "HoshishioBay":
		_city_mirrors = Node3D.new()
		add_child(_city_mirrors)
		mats["Fairy"] = Mats.make("fairy", Mats.FAIRY)
		mats["Trench"] = Mats.make("trench", Mats.TRENCH)
		_baked_materials.append(mats["Trench"])
		mats["Parapet"] = Mats.make("trench", Mats.TRENCH, {"parapet": true})
		mats["LampReflection"] = Mats.make("lamp_refl", Mats.LAMP_REFLECTION, {"detail": det})
		mats["LampReflection"].render_priority = -1
		for mat in ["CityReflection", "BoardReflection"]:
			mats[mat] = Mats.make("city_refl", Mats.CITY_REFLECTION, {"board": mat == "BoardReflection", "signs": load(_dir + "signs.png"), "detail": det, "macro_t": mac})
	mats["Facade"] = Mats.make("facade", Mats.FACADE)
	mats["Ice"] = Mats.make("ice", Mats.ICE, {"detail": det})
	# 银岭峠的雪墙（压实的雪）：三平面投影的雪细节 + 法线 + 顺着路坡度的雪层线（mats.gd SNOWWALL；alpha = 离路面多高 / 16 m）
	if ResourceLoader.exists("res://assets/tex/snow_n.png"):
		mats["SnowWall"] = Mats.make("snowwall", Mats.SNOWWALL, {"detail": Mats.tex("snow_n.png")})
	mats["Refl"] = Mats.make("refl", Mats.REFL)
	if ResourceLoader.exists(_dir + "signs.png"):
		mats["Sign"] = Mats.make("sign", Mats.SIGN, {"tex": load(_dir + "signs.png"), "glow_k": 1.8 if map_id == "HoshishioBay" else 0.15})
	else:
		mats.erase("Sign")
	# 星汐湾海底隧道的洞名牌（plate.png，UE Tex/T_Hoshi_TunnelPlate.png）：同一个招牌着色器，只在洞口那 4 个三角形上
	if ResourceLoader.exists(_dir + "plate.png"):
		mats["Plate"] = Mats.make("sign", Mats.SIGN, {"tex": load(_dir + "plate.png"), "glow_k": 0.25})
	else:
		mats.erase("Plate")
	if ResourceLoader.exists(_dir + "ads.png"):
		var ad: Dictionary = meta.get("ads", {})
		mats["Screen"] = Mats.make("screen", Mats.SCREEN, {"tex": load(_dir + "ads.png"), "grid": Vector3(float(ad.get("cols", 4)), float(ad.get("rows", 3)), float(ad.get("n", 12)))})
	else:
		mats.erase("Screen")

func _collision(road: PackedVector3Array, solids: Array) -> void:
	var body := StaticBody3D.new()
	body.name = "Road"
	body.collision_layer = 1
	body.collision_mask = 0
	var pm := PhysicsMaterial.new()
	pm.friction = 0.15
	body.physics_material_override = pm
	add_child(body)
	road_body = body
	if road.size() > 0:
		var cs := CollisionShape3D.new()
		var sh := ConcavePolygonShape3D.new()
		sh.set_faces(road)
		cs.shape = sh
		cs.set_meta("road", true)          # 规格14 §1.8：带 road 元数据的碰撞形状是路面，其余（地形、障碍）是越野（Car.is_road_hit）
		body.add_child(cs)
	if meta.get("free", false):
		var cs2 := CollisionShape3D.new()
		# 游乐场整片地面（v2.11 起不止中间 1km，按 map.json 的 bounds：UE 米 [x0, x1, y0, y1] = Godot x / z）
		var b: Array = meta.get("bounds", [-500.0, 500.0, -500.0, 500.0])
		var bx := BoxShape3D.new()
		bx.size = Vector3(float(b[1]) - float(b[0]) + 4.0, 4, float(b[3]) - float(b[2]) + 4.0)
		cs2.shape = bx
		cs2.position = Vector3((float(b[0]) + float(b[1])) * 0.5, -2, (float(b[2]) + float(b[3])) * 0.5)
		cs2.set_meta("road", true)         # 游乐场平台算路面（规格14 §1.8）
		body.add_child(cs2)
		for mi in solids:
			var cs3 := CollisionShape3D.new()
			var sh3 := ConcavePolygonShape3D.new()
			sh3.backface_collision = true
			sh3.set_faces(mi.mesh.get_faces())
			cs3.shape = sh3
			cs3.transform = mi.transform   # 切块的网格节点不在原点
			cs3.set_meta("road", true)     # Solid_ 坡道 / 土路算路面
			body.add_child(cs3)

# 规格14 §2.3：护栏 / 墙 / 水泥墩的碰撞带（map.glb 里 Col_ 开头的节点，场景代理和 UE 用同一份网格）。
# 单独一个 StaticBody3D（world.wall_body，meta wall），竖直面，车撞上去走 car.gd 的撞墙结算
var wall_body: StaticBody3D

func _walls(faces: PackedVector3Array) -> void:
	if faces.is_empty():
		return
	wall_body = StaticBody3D.new()
	wall_body.name = "Walls"
	wall_body.collision_layer = 1
	wall_body.collision_mask = 0
	wall_body.set_meta("wall", true)
	var pm := PhysicsMaterial.new()
	pm.friction = 0.15
	wall_body.physics_material_override = pm
	add_child(wall_body)
	var cs := CollisionShape3D.new()
	var sh := ConcavePolygonShape3D.new()
	sh.backface_collision = true
	sh.set_faces(faces)
	cs.shape = sh
	wall_body.add_child(cs)

# 测试用：临时关掉 / 打开护栏碰撞带。物理测试（贴墙过弯、拿墙当刹车）自己立虚拟护墙时，弯道上真实的碰撞带会先撞上，结果就不是在测虚拟墙了
func set_walls_enabled(on: bool) -> void:
	if wall_body != null:
		wall_body.collision_layer = 1 if on else 0

# v2.14 银岭峠冰湖（Ice_ 节点）：越野碰撞（没有 road 元数据 = 越野抓地，规格14 §1.8 / MAPS_v2.14_plan §5.3 第 8 条），不进 terrain 组
var ice_body: StaticBody3D

func _ice(faces: PackedVector3Array) -> void:
	if faces.is_empty():
		return
	ice_body = StaticBody3D.new()
	ice_body.name = "Ice"
	ice_body.collision_layer = 1
	ice_body.collision_mask = 0
	ice_body.set_meta("offroad", true)
	var pm := PhysicsMaterial.new()
	pm.friction = 0.15
	ice_body.physics_material_override = pm
	add_child(ice_body)
	var cs := CollisionShape3D.new()
	var sh := ConcavePolygonShape3D.new()
	sh.set_faces(faces)
	cs.shape = sh
	ice_body.add_child(cs)

# map.glb 节点名里的可见距离（v2.14 新图）：__v<米> = 多远以外不画，__b<米> = 多近以内不画（都乘 dist_mul，不渐隐）
func _name_ranges(mi: GeometryInstance3D, nm: String) -> void:
	var v := _name_num(nm, "__v")
	var b := _name_num(nm, "__b")
	if v <= 0.0 and b <= 0.0:
		return
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	if v > 0.0:
		mi.visibility_range_end = v * dist_mul
	if b > 0.0:
		mi.visibility_range_begin = b * dist_mul

# 名字里 tag 后面紧跟的整数（没有返回 0）
static func _name_num(nm: String, tag: String) -> float:
	var at := nm.find(tag)
	while at >= 0:
		var t := nm.substr(at + tag.length())
		var k := 0
		while k < t.length() and t.unicode_at(k) >= 48 and t.unicode_at(k) <= 57:
			k += 1
		if k > 0:
			return float(t.substr(0, k).to_int())
		at = nm.find(tag, at + 1)
	return 0.0

# ------------------------------------------------------------------ 地形（规格14 §2.1、§2.7）
# height5.bin → ① 地形碰撞（HeightMapShape3D）② CPU 一份高度（terrain_height）③ 近处 5 m 可见网格的高度图；
# terrain_lod.bin → 远处 10 / 25 / 50 m 三级的高度图（路下额外压低）。可见地形 250 m 一块（5 / 10 m 两级）+ 500 m 中块 + 1000 m 大块，
# 按块中心离镜头的距离由渲染器自己切换（visibility_range + visibility_parent，互补、margin 0，没有过渡带），每级块边带裙边
func _terrain(dir: String) -> void:
	var hg: Dictionary = meta.get("hgrid", {})
	var tm: Dictionary = meta.get("terrain", {})
	if hg.is_empty() or tm.is_empty():
		return
	hg_nx = int(hg["nx"])
	hg_ny = int(hg["ny"])
	hg_x0 = float(hg["x0"])
	hg_z0 = float(hg["y0"])
	var raw := FileAccess.get_file_as_bytes(dir + String(hg["file"]))
	if raw.size() != hg_nx * hg_ny * 2:
		push_error("地形高度文件大小不对：%s %d" % [hg["file"], raw.size()])
		return
	var img := Image.create_from_data(hg_nx, hg_ny, false, Image.FORMAT_RH, raw)
	var imf := Image.create_from_data(hg_nx, hg_ny, false, Image.FORMAT_RH, raw)
	imf.convert(Image.FORMAT_RF)
	hdata = imf.get_data().to_float32_array()
	# 地形洞（v2.14 新图的隧道 / 地堑口；hgrid.holes = 格点下标 j × nx + i，height5 里这些点是 -10000）：
	# 地形高度给 NAN，碰撞给 NaN（Godot 的 Jolt 高度场把 NaN 当洞），可见网格在着色器里按 -10000 判洞
	var holes: Array = hg.get("holes", [])
	for hk in holes:
		hdata[int(hk)] = NAN
	_terrain_collision(img, holes)
	# 各级高度图：第 0 级就是 height5；其余从 terrain_lod.bin 切
	var texs: Array = [ImageTexture.create_from_image(img)]
	var sizes: Array = [Vector2(hg_nx, hg_ny)]
	var fs: Array = [1]
	var lraw := FileAccess.get_file_as_bytes(dir + String(tm["file"]))
	for l in tm["lods"]:
		var nx := int(l["nx"])
		var ny := int(l["ny"])
		var off := int(l["off"])
		texs.append(ImageTexture.create_from_image(Image.create_from_data(nx, ny, false, Image.FORMAT_RH, lraw.slice(off, off + nx * ny * 2))))
		sizes.append(Vector2(nx, ny))
		fs.append(int(l["f"]))
	var gb: Array = meta.get("ground", [hg_x0, hg_z0, 5.0 * (hg_nx - 1)])
	var gtex: Texture2D = load(dir + "ground.jpg")
	# 近处细节图：默认草；银岭峠用雪和岩石共用的细节图
	var terrain_detail := String(meta.get("terrain_detail_tex", "grass.jpg"))
	var gr: Texture2D = Mats.tex(terrain_detail)
	var ch := int(tm["chunk"])
	var lmats: Array = []
	for k in texs.size():
		var cm := 5.0 * float(fs[k])
		lmats.append(Mats.make("terrain", Mats.TERRAIN, {"ground": gtex, "detail": gr, "winter": terrain_detail == "winter_surface.png", "hmap": texs[k], "org": Vector2(hg_x0, hg_z0), "cell": cm, "fstep": float(fs[k]),
			"csize": sizes[k], "fmax": Vector2(hg_nx - 1, hg_ny - 1), "skirt": 1.0 + 0.32 * cm,
			"gbox": Vector4(float(gb[0]), float(gb[1]), 1.0 / float(gb[2]), 1.0 / float(gb[2])), "detail_k": float(meta.get("terrain_detail", 0.85))}))
	_baked_materials.append_array(lmats)
	mats["Terrain"] = lmats[0]
	# 三层（HLOD，visibility_parent）：250 m 小块出 5 m / 10 m 两级；2×2 小块合成 500 m 的中块（25 m 网格），4×4 合成 1000 m 的大块（50 m 网格）。
	# 大块中心离镜头 ≥ 大块距离时画大块；近了画它的中块（中块中心 ≥ 中块距离时）；再近画小块。远处一块一次 draw，比全用 250 m 块少一半多
	var size := 5.0 * ch
	var g0 := _grid_mesh(ch, 5.0 * float(fs[0]))
	var g1 := _grid_mesh(ch / int(fs[1]), 5.0 * float(fs[1]))
	var gp := _grid_mesh(ch * 2 / int(fs[2]), 5.0 * float(fs[2]))
	var gq := _grid_mesh(ch * 4 / int(fs[3]), 5.0 * float(fs[3]))
	var skip := {}
	for s in tm.get("skip", []):
		skip[int(s)] = true
	var ncx := int(tm["ncx"])
	var ncz := int(tm["ncz"])
	var aabb: Array = tm["aabb"]
	var r0 := float(TERRAIN_LOD[0]) * dist_mul
	var rp := float(TERRAIN_LOD[1]) * dist_mul
	var rq := float(TERRAIN_LOD[2]) * dist_mul
	# 中块 / 大块的高度范围 = 它下面小块的合集（裙边最多往下 17 m）
	var pr := {}
	var qr := {}
	for b in ncz:
		for a in ncx:
			var ci := b * ncx + a
			if skip.has(ci):
				continue
			var hb: Array = aabb[ci]
			for d in [[pr, Vector2i(a / 2, b / 2)], [qr, Vector2i(a / 4, b / 4)]]:
				var dd: Dictionary = d[0]
				var key: Vector2i = d[1]
				var o: Vector2 = dd.get(key, Vector2(1e9, -1e9))
				dd[key] = Vector2(minf(o.x, float(hb[0]) - 18.0), maxf(o.y, float(hb[1])))
	terrain_root = Node3D.new()
	terrain_root.name = "TerrainLOD"
	add_child(terrain_root)
	var qn := {}
	for key in qr:
		qn[key] = _terrain_block(gq, lmats[3], key, size * 4.0, qr[key], rq, 0.0, null)
	var pn := {}
	for key in pr:
		pn[key] = _terrain_block(gp, lmats[2], key, size * 2.0, pr[key], rp, 0.0, qn[Vector2i(key.x / 2, key.y / 2)])
	for b in ncz:
		for a in ncx:
			var ci := b * ncx + a
			if skip.has(ci):
				continue
			var hb: Array = aabb[ci]
			var lh := Vector2(float(hb[0]) - 18.0, float(hb[1]))
			var par: MeshInstance3D = pn[Vector2i(a / 2, b / 2)]
			_terrain_block(g0, lmats[0], Vector2i(a, b), size, lh, 0.0, r0, par)
			_terrain_block(g1, lmats[1], Vector2i(a, b), size, lh, r0, 0.0, par)

# 一块地形：网格节点放在块的角上，包围盒按块的高度范围（同一块的各级包围盒相同 → 可见距离按同一个中心算，正好互补）。
# begin / end：可见距离（0 = 不限）；parent：HLOD 的上一层（它因为离得近而不画时这一块才画）
func _terrain_block(mesh: Mesh, mat: Material, key: Vector2i, size: float, lh: Vector2, begin: float, end: float, parent: MeshInstance3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = Vector3(hg_x0 + key.x * size, 0.0, hg_z0 + key.y * size)
	mi.custom_aabb = AABB(Vector3(0.0, lh.x, 0.0), Vector3(size, lh.y - lh.x, size))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	mi.visibility_range_begin = begin
	mi.visibility_range_end = end
	terrain_root.add_child(mi)
	if parent != null:
		mi.visibility_parent = mi.get_path_to(parent)
	return mi

# 一块地形的共用网格：(cells+1)² 个格点（y = 0），对角线 (i+1, j)-(i, j+1)，和 HeightMapShape3D / Jolt 的三角化一样；
# 四边另加一圈裙边（每边一排上沿 y = 0、一排下沿 y = -1，着色器把下沿往下拉），面朝块外
static func _grid_mesh(cells: int, cm: float) -> ArrayMesh:
	var n := cells + 1
	var v := PackedVector3Array()
	v.resize(n * n)
	for j in n:
		for i in n:
			v[j * n + i] = Vector3(i * cm, 0.0, j * cm)
	var idx := PackedInt32Array()
	for j in cells:
		for i in cells:
			var a := j * n + i
			idx.append_array(PackedInt32Array([a, a + 1, a + n, a + n + 1, a + n, a + 1]))
	var sides := [[Vector2i(0, 0), Vector2i(1, 0), Vector3(0, 0, -1)], [Vector2i(cells, 0), Vector2i(0, 1), Vector3(1, 0, 0)],
		[Vector2i(0, cells), Vector2i(1, 0), Vector3(0, 0, 1)], [Vector2i(0, 0), Vector2i(0, 1), Vector3(-1, 0, 0)]]
	for sd in sides:
		var st: Vector2i = sd[0]
		var dv: Vector2i = sd[1]
		var o: Vector3 = sd[2]
		var base := v.size()
		for k in n:
			var g := st + dv * k
			v.append(Vector3(g.x * cm, 0.0, g.y * cm))
			v.append(Vector3(g.x * cm, -1.0, g.y * cm))
		for k in cells:
			var p := base + k * 2
			_tri_out(idx, v, p, p + 2, p + 3, o)
			_tri_out(idx, v, p, p + 3, p + 1, o)
	var nrm := PackedVector3Array()
	nrm.resize(v.size())
	nrm.fill(Vector3.UP)
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m

# 三角形朝 o 那一面是正面（Godot：从正面看顺时针，叉积和正面法线反向）
static func _tri_out(idx: PackedInt32Array, v: PackedVector3Array, a: int, b: int, c: int, o: Vector3) -> void:
	if (v[b] - v[a]).cross(v[c] - v[a]).dot(o) < 0.0:
		idx.append_array(PackedInt32Array([a, b, c]))
	else:
		idx.append_array(PackedInt32Array([a, c, b]))

# 地形碰撞：一整张 HeightMapShape3D。Godot 4.7 的 Jolt 只要正方形（宽 = 深 ≥ 4）就建真正的高度场（不要求 2 的幂，
# 不是块大小 2 的倍数时 Jolt 自己补一排“无碰撞”的点），不是正方形就退回网格形状 —— 所以长方形的图补成正方形（补的地方远在比赛区域外）。
# 高度场的格距固定 1，靠节点缩放到 5 m：存 1/5 的高度、三个方向一起缩放 5 倍，Jolt 在形状自己的坐标里判有效边，等比缩放角度才对
func _terrain_collision(img: Image, holes: Array = []) -> void:
	terrain_body = StaticBody3D.new()
	terrain_body.name = "Terrain"
	terrain_body.collision_layer = 1
	terrain_body.collision_mask = 0
	terrain_body.set_meta("offroad", true)
	terrain_body.add_to_group(&"terrain")     # 地表散布（scatter.gd）向下打射线时只认这个组
	var pm := PhysicsMaterial.new()
	pm.friction = 0.15
	terrain_body.physics_material_override = pm
	add_child(terrain_body)
	var n := maxi(hg_nx, hg_ny)
	var sq := img
	if hg_nx != hg_ny:
		sq = Image.create_empty(n, n, false, Image.FORMAT_RH)
		sq.fill(Color(-60.0, 0.0, 0.0, 1.0))
		sq.blit_rect(img, Rect2i(0, 0, hg_nx, hg_ny), Vector2i.ZERO)
	var hs := HeightMapShape3D.new()
	hs.update_map_data_from_image(sq, 0.0, 0.2)
	if not holes.is_empty():
		var md := hs.map_data
		for hk in holes:
			var k := int(hk)
			md[(k / hg_nx) * n + (k % hg_nx)] = NAN
		hs.map_data = md
	var cs := CollisionShape3D.new()
	cs.shape = hs
	cs.scale = Vector3(5.0, 5.0, 5.0)
	cs.position = Vector3(hg_x0 + 2.5 * (n - 1), 0.0, hg_z0 + 2.5 * (n - 1))
	terrain_body.add_child(cs)

# 地形高度（Godot 坐标，米；和碰撞同一套数据、同一种三角化）。不在高度网格里返回 NAN
func terrain_height(x: float, z: float) -> float:
	if hdata.is_empty():
		return NAN
	var u := (x - hg_x0) / 5.0
	var w := (z - hg_z0) / 5.0
	if u < 0.0 or w < 0.0 or u > hg_nx - 1 or w > hg_ny - 1:
		return NAN
	var i := mini(int(u), hg_nx - 2)
	var j := mini(int(w), hg_ny - 2)
	var fu := u - i
	var fv := w - j
	var k := j * hg_nx + i
	var h10 := hdata[k + 1]
	var h01 := hdata[k + hg_nx]
	if fu + fv <= 1.0:
		var h00 := hdata[k]
		return h00 + fu * (h10 - h00) + fv * (h01 - h00)
	var h11 := hdata[k + hg_nx + 1]
	return h11 + (1.0 - fu) * (h01 - h11) + (1.0 - fv) * (h10 - h11)

# ------------------------------------------------------------------ 植被
func _bin(path: String) -> PackedFloat32Array:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return PackedFloat32Array()
	return f.get_buffer(f.get_length()).to_float32_array()

static func _tree_cards(single: bool) -> ArrayMesh:
	var v := PackedVector3Array()
	var nrm := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var idx := PackedInt32Array()
	for q in (1 if single else 2):
		var b := v.size()
		var ax := Vector3(0.5, 0, 0) if q == 0 else Vector3(0, 0, 0.5)
		for c in [[-1, 0], [1, 0], [1, 1], [-1, 1]]:
			v.append(ax * float(c[0]) + Vector3(0, float(c[1]), 0))
			var side := ax.normalized() * float(c[0]) * 0.55
			nrm.append((Vector3(0, 0.85, 0) + side).normalized())
			uv.append(Vector2(0.0 if c[0] < 0 else 1.0, 1.0 - float(c[1])))
			uv2.append(Vector2(q, 0))
		idx.append_array(PackedInt32Array([b, b + 1, b + 2, b, b + 2, b + 3]))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_TEX_UV2] = uv2
	arr[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m

static func _leaf_tex(sp: String) -> String:
	if sp.contains("Sakura"): return "leaf_sakura.png"
	if sp.contains("Maple"): return "leaf_maple.png"
	if sp.contains("Cedar"): return "leaf_cedar.png"
	if sp.contains("Pine"): return "leaf_pine.png"
	if sp.contains("Bamboo"): return "leaf_bamboo.png"
	if sp.contains("Azalea"): return "leaf_azalea.png"
	if sp.contains("Flower"): return "leaf_flower.png"
	return "leaf_bush.png"

static func _tint(sp: int, variant: int, hash_v: float) -> Color:
	var c := Color(1, 1, 1)
	var sp_name: String = GameData.TREE_ORDER[sp]
	if sp_name.contains("Sakura"):
		c = Color(1.335, 1.235, 1.08)
	elif sp_name.contains("Maple"):
		# 红叶的原图在线性空间里绿色、蓝色很低。按同一变种同步染近叶和远景。
		c = [Color(0.90, 1.12, 2.35), Color(1.06, 3.6, 3.4), Color(1.28, 10.4, 8.1)][variant]
	elif sp_name.contains("Cedar"):
		c = Color(1.77, 1.71, 1.57)
	var l := 0.88 + 0.24 * hash_v
	return Color(c.r * l, c.g * l, c.b * l)

func _tree_mesh(sp: String, scissor := false) -> Mesh:
	var key := sp + ("|s" if scissor else "")
	if _qm.has(key):
		return _qm[key]
	if scissor:
		# 外圈树叶使用不透明裁剪，和近景共用树皮。
		var m2: Mesh = _tree_mesh(sp).duplicate()
		for s in m2.get_surface_count():
			var lm := m2.surface_get_material(s) as ShaderMaterial
			if lm != null:
				var scissor_mat := lm.duplicate() as ShaderMaterial
				scissor_mat.shader = Mats._shader("leaf_s", Mats.LEAF_SCISSOR)
				m2.surface_set_material(s, scissor_mat)
		_qm[key] = m2
		return m2
	var scn: PackedScene = load("res://assets/flora/%s.glb" % sp)
	var root := scn.instantiate()
	var mi: MeshInstance3D = root.find_children("*", "MeshInstance3D", true, false)[0]
	var m: Mesh = mi.mesh.duplicate()
	root.free()
	for s in m.get_surface_count():
		var nm: String = m.surface_get_material(s).resource_name if m.surface_get_material(s) else "X_Leaf"
		if nm.contains("Bark"):
			var bk := "sakura"
			for k in ["Maple", "Cedar", "Pine", "Bamboo"]:
				if sp.contains(k):
					bk = k.to_lower()
			var sm := StandardMaterial3D.new()
			sm.albedo_texture = Mats.tex("bark_%s.jpg" % bk)
			sm.vertex_color_use_as_albedo = true
			sm.vertex_color_is_srgb = true
			sm.roughness = 1.0
			sm.metallic_specular = 0.1
			m.surface_set_material(s, sm)
		else:
			var quad := sp.contains("Maple") or sp.contains("Sakura") or sp.contains("Cedar")
			m.surface_set_material(s, Mats.make("leaf", Mats.LEAF, {
				"tex": Mats.tex(_leaf_tex(sp)), "frost": float(meta.get("frost", 0.0)),
				"crown_y": m.get_aabb().size.y * 0.37 if quad else 0.0,
			}))
	_qm[sp] = m
	return m

func _trees(dir: String) -> void:
	tree_data = _bin(dir + "trees.bin")
	var cnt := tree_data.size() / 8
	# v2.15 规格15 §7：远处补种的树按画质档定 impostor 画多少（60 m 内的低模照旧全画，能撞的树都看得见）：极致全画（中格全部、远格导出时抽的 20 %），
	# 精致中格 60 %、远格 12 %，均衡中格 35 %、远格不画，流畅中格 20 %；少画时单棵放大一点，远处靠 ground.jpg 里烘的树冠。
	# CI 47498317603 的 Metal A/B（均衡档）：全画时富士只有 v2.14 的 76 %、红枫 92 %
	var ffv: Variant = meta.get("trees_ff_from")
	ff_from = int(ffv) if ffv != null else cnt
	ff_mid_keep = [0.2, 0.35, 0.6, 1.0][clampi(quality, 0, 3)]
	ff_far = quality >= 2
	tree_lod = 60.0 * dist_mul
	var mid_r := 500.0 * dist_mul      # 中格（全部树）中心离镜头多远以内画
	var park := map_id == "TrainingPark"
	var far_r := _forest_range()
	var tm: Dictionary = meta.get("terrain", {})
	var hlo := float(tm.get("hmin", -50.0))
	var hhi := float(tm.get("hmax", 500.0))
	# 中格的包围盒中心统一放在这个高度：渲染器按包围盒中心判断中格画不画，远格的着色器用同一个点判断“这棵树归中格画”
	var mid_y := roundf((hlo + hhi) * 0.5)
	var mid_h := (hhi - hlo) * 0.5 + 90.0
	tree_root = Node3D.new()
	tree_root.name = "Trees"
	add_child(tree_root)
	var atlas: Texture2D = Mats.tex("trees_atlas.png")
	var fr := float(meta.get("frost", 0.0))    # 银岭峠：树上有雪
	# 先画房屋和近景，利用深度缓冲跳过被挡住的树冠。中、远格共用单片网格。
	var gain := 1.52 if map_id in ["FujiSakura", "MomijiTouge"] else 1.18
	imp_mid = Mats.make("tree_card", Mats.IMPOSTOR, {"tex": atlas, "frost": fr, "gain": gain})
	imp_far = Mats.make("tree_card", Mats.IMPOSTOR, {
		"tex": atlas, "mid_r": mid_r, "mid_cell": TREE_MID, "mid_y": mid_y,
		"far_r": far_r, "frost": fr * 0.55, "gain": 1.54 if park else gain,
	})
	imp_mid.render_priority = 1
	imp_far.render_priority = 2
	mats["Impostor"] = imp_mid
	var single := _tree_cards(true)
	_shadow_cards = _tree_batch(single, imp_mid, true).multimesh

	var rect: Array = []
	for a in GameData.atlas:
		rect.append([float(a["w"]), float(a["h"]), Color(a["uv"][0], a["uv"][1], a["uv"][2], a["uv"][3])])
	_imp_rect = rect
	tree_hidden.clear()
	_near_instances.clear()
	_mid_cells.clear()
	var mids := {}
	var fars := {}
	var sps := {}
	for t in cnt:
		var b := t * 8
		var x := tree_data[b]
		var y := tree_data[b + 1]
		sps[int(tree_data[b + 5])] = true
		var k1 := Vector2i(floori(x / TREE_IDX), floori(y / TREE_IDX))
		if not tree_idx.has(k1):
			tree_idx[k1] = []
		tree_idx[k1].append(t)
		var in_mid := t < ff_from or _ff_hash(t) < ff_mid_keep
		if in_mid:
			var k2 := Vector2i(floori(x / TREE_MID), floori(y / TREE_MID))
			if not mids.has(k2):
				mids[k2] = []
			mids[k2].append(t)
		# 补种的树进远格的一定也在中格里（远格着色器在中格可见时把树交给中格画，不在中格的会凭空冒出来）
		if tree_data[b + 7] > 0.5 and (t < ff_from or (ff_far and in_mid)):
			if park and _ff_hash(t) >= 0.48:
				continue
			var k3 := Vector2i(floori(x / TREE_FAR), floori(y / TREE_FAR))
			if not fars.has(k3):
				fars[k3] = []
			fars[k3].append(t)
	for k in mids:
		var mi := _imp_cell(mids[k], k, TREE_MID, false, single, rect)
		mi.custom_aabb = AABB(Vector3(-TREE_MID * 0.5, mid_y - mid_h, -TREE_MID * 0.5), Vector3(TREE_MID, 2.0 * mid_h, TREE_MID))
		mi.visibility_range_end = mid_r
		_mid_cells[k] = [mi, mids[k]]
	for k in fars:
		var mi := _imp_cell(fars[k], k, TREE_FAR, true, single, rect)
		mi.visibility_range_end = far_r + TREE_FAR * 0.75
		if park:
			_park_forest.append(mi)
	# 近处低模外圈用 alpha scissor 时（leaf_a2c_r > 0），两种树叶的网格载图时就建好：建的时候要从显存读回网格（Mesh.duplicate），比赛中第一次用到才建会卡一下
	if leaf_a2c_r > 0.0:
		for sp in sps:
			_tree_mesh(GameData.TREE_ORDER[int(sp)], true)

# 游乐场的树林主要在场外的山坡上。降载时同步缩短整格剔除和逐棵渐隐的距离。
func _forest_range() -> float:
	var base := 1500.0 * dist_mul
	if map_id == "TrainingPark" and quality >= 3 and lod_k >= 1.0 and not cheap:
		return maxf(base, 3340.0)
	return base

func _update_park_forest() -> void:
	if _park_forest.is_empty():
		return
	var radius := _forest_range()
	imp_far.set_shader_parameter("far_r", radius)
	for cell in _park_forest:
		cell.visibility_range_end = radius + TREE_FAR * 0.75

func _tree_batch(mesh: Mesh, mat: ShaderMaterial, shadow_only := false) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = not shadow_only
	mm.use_custom_data = true
	mm.mesh = mesh
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY if shadow_only else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if shadow_only:
		mi.extra_cull_margin = 12.0
	tree_root.add_child(mi)
	return mi

func _imp_cell(ids: Array, key: Vector2i, size: float, far: bool, mesh: Mesh, rect: Array) -> MultiMeshInstance3D:
	var ctr := Vector3((key.x + 0.5) * size, 0.0, (key.y + 0.5) * size)
	var mi := _tree_batch(mesh, imp_far if far else imp_mid)
	mi.position = ctr
	var mm := mi.multimesh
	mm.instance_count = ids.size()
	for q in ids.size():
		var b: int = ids[q] * 8
		var sp := int(tree_data[b + 5])
		var r: Array = rect[sp]
		mm.set_instance_transform(q, _imp_xf(ids[q], far, ctr, rect))
		mm.set_instance_color(q, _tint(sp, int(tree_data[b + 6]), fposmod(tree_data[b] * 0.37 + tree_data[b + 1] * 0.71, 1.0)))
		mm.set_instance_custom_data(q, r[2])
	return mi

# 流畅和均衡档用近景树的轮廓投影。共用图集与一批实例，重选近树时同步撞断和恢复。
func _update_shadow_cards() -> void:
	if _shadow_cards == null:
		return
	if _tree_shadow or not Gfx.real or cheap or lod_k < 1.0:
		if _shadow_cards.visible_instance_count != 0:
			_shadow_cards.visible_instance_count = 0
		return
	var count := _near_instances.size()
	if _shadow_cards.instance_count < count:
		_shadow_cards.instance_count = maxi(64, nearest_po2(count))
	var q := 0
	for t in _near_instances:
		var rect: Array = _imp_rect[int(tree_data[t * 8 + 5])]
		var xf: Transform3D = _near_instances[t][0]
		_shadow_cards.set_instance_transform(q, xf.scaled_local(Vector3(rect[0], rect[1], rect[0])))
		_shadow_cards.set_instance_custom_data(q, rect[2])
		q += 1
	_shadow_cards.visible_instance_count = count

# 第 t 棵树在 impostor 格子里的变换（格子中心 ctr）
func _imp_xf(t: int, far: bool, ctr: Vector3, rect: Array) -> Transform3D:
	var b := t * 8
	var r: Array = rect[int(tree_data[b + 5])]
	var sc := tree_data[b + 4] * (1.12 if far else 1.0)     # 远格只画一部分，单棵放大一点补密度
	if far and map_id == "TrainingPark":
		sc *= 1.18
	if t >= ff_from:
		sc *= 1.0 + 0.15 * (1.0 - ff_mid_keep)              # 补种的树按画质档少画时也放大一点（均衡 ×1.10）
	var pos := Vector3(tree_data[b], tree_data[b + 2] - 0.05, tree_data[b + 1]) - ctr
	var bs := Basis(Vector3.UP, -tree_data[b + 3]) * Basis.from_scale(Vector3(float(r[0]) * sc, float(r[1]) * sc, float(r[0]) * sc))
	return Transform3D(bs, pos)

# 补种的树按序号取一个 0–1 的固定随机数（定中格画哪些；和导出时远格的抽样无关）
static func _ff_hash(t: int) -> float:
	return fposmod(sin(float(t) * 12.9898 + 78.233) * 43758.5453, 1.0)

# 规格15 §5 撞断树：藏起 / 放回第 t 棵树。近处低模马上重选（不画藏起来的）；中格 impostor 里那个实例缩成 0 / 放回原样
# （远格 512 m 外才画，断了的树 150 m 外就长回来了，不用管）
func hide_tree(t: int, on: bool, refresh := true) -> void:
	if t < 0 or t * 8 >= tree_data.size():
		return
	if on:
		tree_hidden[t] = true
	else:
		tree_hidden.erase(t)
	var b := t * 8
	var e: Variant = _mid_cells.get(Vector2i(floori(tree_data[b] / TREE_MID), floori(tree_data[b + 1] / TREE_MID)))
	if e is Array:
		var ids: Array = (e as Array)[1]
		var q := ids.find(t)
		if q >= 0:
			var mi: MultiMeshInstance3D = (e as Array)[0]
			mi.multimesh.set_instance_transform(q, Transform3D(Basis.from_scale(Vector3(0.0001, 0.0001, 0.0001)), Vector3(0.0, -500.0, 0.0)) if on else _imp_xf(t, false, mi.position, _imp_rect))
	if refresh and tree_c.is_finite():
		_tree_update(tree_c, true)

# 近处低模：镜头离上次重选的位置超过 TREE_STEP 米（或低模距离变了）就重选 低模距离 + TREE_STEP 米内的树（保证低模距离内一直是低模），
# 每种树按相对重选位置的四个象限各一个 MultiMesh（包围盒只有四分之一圆，镜头背后的象限被视锥剔掉，离线估算少画三成多三角形），
# 容量不够才扩（2 的幂），平时只改 visible_instance_count 和实例数据。由 follow()（main 每帧调）触发，
# 用的是上一帧的镜头位置：镜头瞬移后差一帧，那一帧离新位置近的树是 impostor（低模和 impostor 用同一个中心，不会缺树）
func _tree_update(cam: Vector3, force := false) -> void:
	if tree_data.is_empty() or not cam.is_finite():
		return
	var lod := tree_lod * _lod_k()
	if not force and cam.distance_squared_to(tree_c) < TREE_STEP * TREE_STEP and is_equal_approx(lod, _tree_lod_used):
		return
	tree_c = cam
	_tree_lod_used = lod
	var r := lod + TREE_STEP
	# 树叶用 alpha-to-coverage 的内圈（leaf_a2c_r > 0 时；重选时离镜头 leaf_a2c_r + TREE_STEP 以内，所以镜头到下次重选前 leaf_a2c_r 内一直是它），外圈 alpha scissor
	var ra := leaf_a2c_r + TREE_STEP if leaf_a2c_r > 0.0 else INF
	var lists := {}
	var next_instances := {}
	var radius_sq := r * r
	var inner_sq := ra * ra
	for cx in range(floori((cam.x - r) / TREE_IDX), floori((cam.x + r) / TREE_IDX) + 1):
		for cz in range(floori((cam.z - r) / TREE_IDX), floori((cam.z + r) / TREE_IDX) + 1):
			var key := Vector2i(cx, cz)
			if not tree_idx.has(key):
				continue
			for t in tree_idx[key]:
				if tree_hidden.has(t):
					continue
				var b: int = t * 8
				var p := Vector3(tree_data[b], tree_data[b + 2], tree_data[b + 1])
				var d := p.distance_squared_to(cam)
				if d < radius_sq:
					# 键 = (树种 × 4 + 象限) × 2 + 外圈
					var qk := (int(tree_data[b + 5]) * 4 + int(p.x >= cam.x) + 2 * int(p.z >= cam.z)) * 2 + int(d >= inner_sq)
					if not lists.has(qk):
						lists[qk] = []
					lists[qk].append(t)
	for qk in tree_near:
		if not lists.has(qk):
			(tree_near[qk] as MultiMeshInstance3D).multimesh.visible_instance_count = 0
	for qk in lists:
		var l: Array = lists[qk]
		var sp: int = qk >> 3
		var mi: MultiMeshInstance3D = tree_near.get(qk)
		if mi == null:
			mi = MultiMeshInstance3D.new()
			var mm0 := MultiMesh.new()
			mm0.transform_format = MultiMesh.TRANSFORM_3D
			mm0.use_custom_data = true
			mm0.mesh = _tree_mesh(GameData.TREE_ORDER[sp], (qk & 1) == 1)
			mi.multimesh = mm0
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if _tree_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			tree_root.add_child(mi)
			tree_near[qk] = mi
			tree_lod0.append(mi)
		var mm := mi.multimesh
		if mm.instance_count < l.size():
			mm.instance_count = maxi(64, nearest_po2(l.size()))
		for q in l.size():
			var id: int = l[q]
			var instance: Variant = _near_instances.get(id)
			if instance == null:
				var b := id * 8
				var basis := Basis(Vector3.UP, -tree_data[b + 3]).scaled(Vector3.ONE * tree_data[b + 4])
				var origin := Vector3(tree_data[b], tree_data[b + 2], tree_data[b + 1])
				var tint := _tint(sp, int(tree_data[b + 6]), fposmod(origin.x * 0.37 + origin.z * 0.71, 1.0))
				instance = [Transform3D(basis, origin), tint]
			next_instances[id] = instance
			mm.set_instance_transform(q, instance[0])
			mm.set_instance_custom_data(q, instance[1])
		mm.visible_instance_count = l.size()
	_near_instances = next_instances
	_update_shadow_cards()
	if imp_mid != null:
		imp_mid.set_shader_parameter("near_c", cam)
		imp_mid.set_shader_parameter("near_r", r)

# 低模距离（米，默认 60 × dist_mul）。G8 掉帧兜底另有 lod_k（gfx 那一路的 world.lod_k，< 1 时低模距离跟着乘，见 _lod_k）
func set_tree_lod(d: float) -> void:
	tree_lod = d
	if tree_c.is_finite():
		_tree_update(tree_c, true)

# 掉帧兜底的倍数：world 上有 lod_k（gfx 那一路 G8 的 lod_trim 设）就按它缩低模距离；按名字读，不依赖那边的代码
func _lod_k() -> float:
	var k = get(&"lod_k")
	return clampf(float(k), 0.3, 1.0) if k != null else 1.0

static func _tuft(blades: int, h: float, spread: float) -> ArrayMesh:
	var v := PackedVector3Array()
	var nrm := PackedVector3Array()
	var col := PackedColorArray()
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	for i in blades:
		var a := rng.randf() * TAU
		var o := Vector3(cos(a), 0, sin(a)) * spread * sqrt(rng.randf())
		var d := rng.randf() * TAU
		var w := Vector3(cos(d), 0, sin(d)) * 0.035
		var lean := Vector3(cos(a), 0, sin(a)) * 0.16 * rng.randf_range(0.3, 1.2)
		var hh := h * rng.randf_range(0.6, 1.1)
		var tip := o + lean + Vector3(0, hh, 0)
		for p in [o - w, o + w, tip]:
			v.append(p)
			nrm.append(Vector3.UP)
		col.append_array(PackedColorArray([Color(0, 0, 0), Color(0, 0, 0), Color(1, 1, 1)]))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = nrm
	arr[Mesh.ARRAY_COLOR] = col
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return m

func _clutter(dir: String) -> void:
	for key in ["SM_Grass_Clump", "SM_Grass_Tall", "SM_Flower_Patch_01", "SM_Flower_Patch_02", "SM_Azalea", "SM_Bush"]:
		var d := _bin(dir + key + ".bin")
		if d.is_empty():
			continue
		var mesh: Mesh
		var grass: bool = key.begins_with("SM_Grass")
		var tall: bool = key == "SM_Grass_Tall"
		var rng_end := 46.0
		if tall:
			# 芒草沿用两片交叉面，每面显示原模型的一个正交视图。
			mesh = _tree_cards(false)
			mesh.surface_set_material(0, Mats.make("susuki", Mats.SUSUKI, {"tex": Mats.tex("susuki.png")}))
			rng_end = 70.0
		elif grass:
			mesh = _tuft(9, 0.34, 0.34)
			var b := Color(0.30, 0.42, 0.14)
			var t := Color(0.56, 0.68, 0.30)
			if map_id == "MomijiTouge":
				b = Color(0.42, 0.36, 0.14)
				t = Color(0.78, 0.66, 0.34)
			elif map_id == "KuroshioCircuit":
				b = Color(0.23, 0.24, 0.09)
				t = Color(0.65, 0.64, 0.30)
			mesh.surface_set_material(0, Mats.make("grass", Mats.GRASS, {"base": b, "tip": t}))
		else:
			var sp: String = key if key.begins_with("SM_Flower") else key + "_01"
			mesh = _tree_mesh(sp)
			rng_end = 130.0 if key.begins_with("SM_Flower") else 100.0
		var cell := GRASS_CELL if grass else 64.0
		var cells := {}
		for i in range(0, d.size(), 5):
			var k2 := Vector2i(floori(d[i] / cell), floori(d[i + 1] / cell))
			if not cells.has(k2):
				cells[k2] = []
			cells[k2].append(i)
		for k2 in cells:
			var ids: Array = cells[k2]
			var ctr := Vector3((k2.x + 0.5) * cell, 0, (k2.y + 0.5) * cell)
			var mm := MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = ids.size()
			for q in ids.size():
				var i: int = ids[q]
				var sc := d[i + 4]
				var pos := Vector3(d[i], d[i + 2], d[i + 1]) - ctr
				var size := Vector3.ONE * sc
				if tall:
					# build_flora_props.py 正交烘焙的宽、高、根部偏移，实例的包围盒随之更新。
					size *= Vector3(2.338, 1.987, 2.338)
					pos.y -= 0.05 * sc
				mm.set_instance_transform(q, Transform3D(Basis(Vector3.UP, -d[i + 3]) * Basis.from_scale(size), pos))
			var mi := MultiMeshInstance3D.new()
			mi.multimesh = mm
			mi.position = ctr
			mi.visibility_range_end = rng_end * dist_mul + cell * 0.5
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)
			mi.add_to_group(&"w_clutter")
			if grass:
				grass_nodes.append(mi)

# ------------------------------------------------------------------ 道具
func _prop_mesh(name: String) -> Mesh:
	var p := "res://assets/props/%s.glb" % name
	if not ResourceLoader.exists(p):
		return null
	var root: Node = (load(p) as PackedScene).instantiate()
	var mi: MeshInstance3D = root.find_children("*", "MeshInstance3D", true, false)[0]
	var m: Mesh = mi.mesh
	root.free()
	var material: Material = mats["Concrete"] if name in ["SM_PitBarrier", "SM_CurveBarrier"] else mats["Prop"]
	if name.begins_with("SM_Minka_"):
		if not mats.has("Minka"):
			mats["Minka"] = Mats.make("minka", Mats.MINKA, {"atlas": Mats.tex("minka.png")})
			mats["Minka"].render_priority = -1
		material = mats["Minka"]
	for s in m.get_surface_count():
		m.surface_set_material(s, material)
	return m

func _multi(mesh: Mesh, xfs: Array, cell: float, end: float, shadow := false, colors: Array = []) -> void:
	var cells := {}
	for i in xfs.size():
		var o: Vector3 = xfs[i].origin
		var k := Vector2i(floori(o.x / cell), floori(o.z / cell))
		if not cells.has(k):
			cells[k] = []
		cells[k].append(i)
	for k in cells:
		var ids: Array = cells[k]
		var ctr := Vector3((k.x + 0.5) * cell, 0, (k.y + 0.5) * cell)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = not colors.is_empty()
		mm.mesh = mesh
		mm.instance_count = ids.size()
		for q in ids.size():
			var x: Transform3D = xfs[ids[q]]
			x.origin -= ctr
			mm.set_instance_transform(q, x)
			if not colors.is_empty():
				mm.set_instance_color(q, colors[ids[q]])
		var mi := MultiMeshInstance3D.new()
		mi.multimesh = mm
		mi.position = ctr
		mi.visibility_range_end = end * dist_mul + cell * 0.5
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)

# 跑分排查（perf_test.gd）按组开关：c0 之后加进来的子节点进 grp 组
func _tag_kids(c0: int, grp: StringName) -> void:
	for i in range(c0, get_child_count()):
		get_child(i).add_to_group(grp)

# 路灯只投到城区街面。高架和山路的灯杆离地高度不同，使用路面本身的烘焙照度。
func _lamp_reflections(xfs: Array) -> void:
	var lamps_on_street: Array[Transform3D] = []
	for xf: Transform3D in xfs:
		if absf(xf.origin.y - 2.95) < 0.01:
			lamps_on_street.append(xf)
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	var strip := PlaneMesh.new()
	strip.subdivide_depth = 3
	batch.mesh = strip
	batch.instance_count = lamps_on_street.size()
	for i in lamps_on_street.size():
		batch.set_instance_transform(i, lamps_on_street[i])
	var lights := MultiMeshInstance3D.new()
	lights.multimesh = batch
	lights.material_override = mats["LampReflection"]
	lights.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lights.extra_cull_margin = 86.0
	_city_mirrors.add_child(lights)

func _props() -> void:
	var c0 := get_child_count()
	var pr: Dictionary = meta.get("props", {})
	# v2.14 新图可以在 map.json 里改：prop_cell / prop_end（成批的小道具：星汐湾两千多盏路灯，格子大一点 draw 少）、big_end（房子这类大件多远不画）
	var pcell := float(meta.get("prop_cell", 220.0))
	var pend := float(meta.get("prop_end", 260.0))
	var bend := float(meta.get("big_end", 2500.0))
	# 每种道具自己的可见距离（map.json prop_dist，米）：规格14 §8 第 10 条补的障碍模型（海崖、岸吊、仓库 2500 m，石头 380–520 m……）；1500 m 以上的大件投影
	var pdist: Dictionary = meta.get("prop_dist", {})
	for name in pr:
		var m := _prop_mesh(name)
		if m == null:
			continue
		var xfs: Array = []
		for r in pr[name]:
			xfs.append(Transform3D(Basis(Vector3.UP, -float(r[3])).scaled(Vector3.ONE * float(r[4])), Vector3(r[0], r[1], r[2])))
		var big: bool = name.contains("Pagoda") or name.contains("Torii_L") or name.contains("StartArch") or name.contains("Minka") or name.contains("Shrine") or name.contains("Grandstand")
		var end_m := float(pdist.get(name, bend if big else pend))
		var shadow: bool = big or end_m >= 1500.0 or name in ["SM_TunnelGalleryArch", "SM_PitBarrier", "SM_CurveBarrier"]
		_multi(m, xfs, 4000.0 if pr[name].size() < 3 else pcell, end_m, shadow)
		if name == "SM_Hoshi_StreetLamp" and _city_mirrors != null:
			_lamp_reflections(xfs)
	# 弯道导向牌
	var sg: Array = meta.get("signs", [])
	if sg.size() > 0:
		var m2 := _sign_mesh()
		var xfs2: Array = []
		for r in sg:
			var yaw := float(r[3])
			var b := Basis(Vector3.UP, -yaw)
			if float(r[4]) < 0.0:
				b = b * Basis.from_scale(Vector3(1, 1, -1))
			if map_id == "KuroshioCircuit":
				# 黑潮 LED 牌宽 3.10 m、顶高 2.60 m。
				b = b * Basis.from_scale(Vector3(1.0, 2.08, 3.69))
			xfs2.append(Transform3D(b, Vector3(r[0], r[1], r[2])))
		_multi(m2, xfs2, 160.0, 260.0)
	# 集装箱
	var ct: Array = meta.get("containers", [])
	if ct.size() > 0:
		var pal := [Color(0.45, 0.06, 0.03), Color(0.03, 0.13, 0.32), Color(0.05, 0.25, 0.12), Color(0.62, 0.30, 0.03), Color(0.35, 0.36, 0.37)]
		var xfs3: Array = []
		var cols: Array = []
		for r in ct:
			xfs3.append(Transform3D(Basis(Vector3.UP, -float(r[3])), Vector3(r[0], r[1], r[2])))
			cols.append(pal[int(r[4])])
		_multi(_container_mesh(), xfs3, 200.0, 600.0, true, cols)
	_tag_kids(c0, &"w_props")

# 规格14 §2.2：obstacles.json 里能撞、但没有对上任何画出来的树 / 房屋 / 集装箱的东西（build_maps.py 对过，写在 map.json 的 obs_vis），
# 这里用简单外形补画，保证不会撞到看不见的东西。cyl = [x, y, z0, r, h]，box = [x, y, z0, hx, hy, hz, yaw(度)]，UE 米
func _obs_vis() -> void:
	var ov = meta.get("obs_vis")
	if not (ov is Dictionary):
		print("[MAP] %s obs_vis 补画：圆柱 0、盒子 0" % map_id)
		return
	var c0 := get_child_count()
	var cyl: Array = ov.get("cyl", [])
	var box: Array = ov.get("box", [])
	# 规格14 §8 第 10 条：每个障碍都该有对应的模型，这里的补画只是兜底，发布版应为 0（CI 日志里看这一行）
	print("[MAP] %s obs_vis 补画：圆柱 %d、盒子 %d" % [map_id, cyl.size(), box.size()])
	if cyl.size() > 0:
		var cm := CylinderMesh.new()
		cm.top_radius = 1.0
		cm.bottom_radius = 1.0
		cm.height = 1.0
		cm.radial_segments = 8
		cm.rings = 1
		cm.material = Mats.make("vcol", Mats.VCOL, {"rough": 0.9, "spec": 0.2, "raw": 1.0})
		var xfs: Array = []
		var cols: Array = []
		for c in cyl:
			var r := float(c[3])
			var h := float(c[4])
			xfs.append(Transform3D(Basis.from_scale(Vector3(r, h, r)), Vector3(float(c[0]), float(c[2]) + h * 0.5, float(c[1]))))
			cols.append(Color(0.24, 0.20, 0.16) if r < 1.2 else Color(0.42, 0.41, 0.39))
		_multi(cm, xfs, 220.0, 400.0, true, cols)
	if box.size() > 0:
		# 房屋 / 看台 / 塔这类用长方体；悬崖、礁石、大石头用凹凸的石头网格（整个包住碰撞盒，不会撞到看不见的角）
		var bm := BoxMesh.new()
		bm.size = Vector3.ONE
		bm.material = Mats.make("vcol", Mats.VCOL, {"rough": 0.85, "spec": 0.25, "raw": 1.0})
		var bkind: Array = ov.get("box_kind", [])
		var xfs2: Array = []
		var cols2: Array = []
		var xfr: Array = []
		var colr: Array = []
		for q in box.size():
			var b: Array = box[q]
			var kind := String(bkind[q]) if q < bkind.size() else ""
			var hz := float(b[5])
			var rot := Basis(Vector3.UP, -deg_to_rad(float(b[6])))
			if kind.contains("cliff") or kind.contains("rock") or kind.contains("boulder"):
				xfr.append(Transform3D(rot * Basis.from_scale(Vector3(2.0 * float(b[3]), 2.0 * hz, 2.0 * float(b[4]))), Vector3(float(b[0]), float(b[2]), float(b[1]))))
				var t := fposmod(float(b[0]) * 0.37 + float(b[1]) * 0.53, 1.0)
				colr.append(Color(0.36, 0.34, 0.31).lerp(Color(0.50, 0.47, 0.42), t))
			else:
				xfs2.append(Transform3D(rot * Basis.from_scale(Vector3(2.0 * float(b[3]), 2.0 * hz, 2.0 * float(b[4]))), Vector3(float(b[0]), float(b[2]) + hz, float(b[1]))))
				cols2.append(_obs_color(kind))
		if xfs2.size() > 0:
			_multi(bm, xfs2, 220.0, 900.0, true, cols2)
		if xfr.size() > 0:
			# 石头网格很省（银岭峠 1171 块），格子放大到 400 m，远处少几次 draw
			_multi(_rock_mesh(), xfr, 400.0, 1200.0, false, colr)
	# 集装箱（黑潮）：按障碍表的位置、朝向、尺寸画（UE 的 40 尺箱子 12.2 m 长），颜色按位置挑
	var cont: Array = ov.get("cont", [])
	if cont.size() > 0:
		var pal := [Color(0.45, 0.06, 0.03), Color(0.03, 0.13, 0.32), Color(0.62, 0.30, 0.03), Color(0.05, 0.25, 0.12), Color(0.35, 0.36, 0.37)]
		var xfs3: Array = []
		var cols3: Array = []
		for c in cont:
			var rot := Basis(Vector3.UP, -deg_to_rad(float(c[6])))
			var bx: Vector3 = rot * Vector3(1, 0, 0)       # 箱子自己的 x（UE），短边
			var bz: Vector3 = rot * Vector3(0, 0, 1)       # 箱子自己的 y（UE），长边
			# 网格长边在自己的 x（半长 3.03）、短边在 z（半宽 1.22）、高 2.6；列向量 (长边, 上, −短边) 保持右手系
			var bs := Basis(bz * (float(c[4]) / 3.03), Vector3.UP * (2.0 * float(c[5]) / 2.6), -bx * (float(c[3]) / 1.22))
			xfs3.append(Transform3D(bs, Vector3(float(c[0]), float(c[2]), float(c[1]))))
			cols3.append(pal[int(absf(float(c[0]) * 0.73 + float(c[1]) * 1.37)) % pal.size()])
		_multi(_container_mesh(), xfs3, 200.0, 600.0, true, cols3)
	_tag_kids(c0, &"w_obs_vis")

# 单位石头：底面 y = 0、x / z 在 ±0.5、顶 y = 1 的盒子每面分 3×3，顶点只往外推（随机 0–28%），平面着色。
# 按障碍长方体缩放后整个包住它（碰撞盒的角不会露在石头外面）
static func _rock_mesh() -> Mesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var faces := [[Vector3(0, 1, 0), Vector3(1, 0, 0), Vector3(0, 0, 1)], [Vector3(1, 0, 0), Vector3(0, 0, 1), Vector3(0, 1, 0)], [Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)],
		[Vector3(0, 0, 1), Vector3(0, 1, 0), Vector3(1, 0, 0)], [Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(0, 1, 0)]]
	var push := {}
	for f in faces:
		var n: Vector3 = f[0]
		var u: Vector3 = f[1]
		var v: Vector3 = f[2]
		var g := []
		for j in 3:
			var row := []
			for i in 3:
				var p: Vector3 = n * 0.5 + u * (i - 1) * 0.5 + v * (j - 1) * 0.5
				var key := Vector3i(roundi(p.x * 4.0), roundi(p.y * 4.0), roundi(p.z * 4.0))
				if not push.has(key):
					push[key] = 1.0 + rng.randf_range(0.0, 0.28)
				var q := Vector3(p.x, p.y + 0.5, p.z)
				var out := Vector3(p.x, p.y, p.z) * (float(push[key]) - 1.0)
				q += Vector3(out.x, maxf(out.y, 0.0), out.z) if p.y > -0.49 else Vector3(out.x, 0.0, out.z)
				row.append(q)
			g.append(row)
		for j in 2:
			for i in 2:
				var a: Vector3 = g[j][i]
				var b: Vector3 = g[j][i + 1]
				var c: Vector3 = g[j + 1][i + 1]
				var d: Vector3 = g[j + 1][i]
				for tri in [[a, b, c], [a, c, d]]:
					var nn: Vector3 = (tri[1] - tri[0]).cross(tri[2] - tri[0])
					var o: Array = tri if nn.dot(n) < 0.0 else [tri[0], tri[2], tri[1]]
					var fn: Vector3 = (o[1] - o[0]).cross(o[2] - o[0]).normalized() * -1.0
					for vv in o:
						st.set_normal(fn)
						st.set_color(Color(1, 1, 1))
						st.add_vertex(vv)
	var m := st.commit()
	m.surface_set_material(0, Mats.make("vcol", Mats.VCOL, {"rough": 0.95, "spec": 0.15, "raw": 1.0}))
	return m

static func _obs_color(kind: String) -> Color:
	if kind.contains("Warehouse"):
		return Color(0.50, 0.53, 0.56)
	if kind.contains("PitGarage") or kind.contains("Grandstand"):
		return Color(0.72, 0.72, 0.70)
	if kind.contains("Gantry") or kind.contains("Floodlight"):
		return Color(0.30, 0.30, 0.32)
	if kind.contains("crane"):
		return Color(0.80, 0.56, 0.08)
	if kind.contains("cliff") or kind.contains("rock") or kind.contains("boulder"):
		return Color(0.40, 0.38, 0.35)
	return Color(0.46, 0.43, 0.38)

func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color) -> void:
	for tri in [[a, b, c], [a, c, d]]:
		var nn: Vector3 = (tri[1] - tri[0]).cross(tri[2] - tri[0])
		var o: Array = tri if nn.dot(n) < 0.0 else [tri[0], tri[2], tri[1]]   # Godot 顺时针为正面
		for v in o:
			st.set_normal(n)
			st.set_color(col)
			st.add_vertex(v)

func _sign_mesh() -> Mesh:
	# 面向 -X（迎着来车），箭头指向 +Z（右弯）
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var y0 := 0.55
	var y1 := 1.25
	var w := 0.42
	var n := Vector3(-1, 0, 0)
	var circuit := map_id == "KuroshioCircuit"
	var panel := Color(0.018, 0.019, 0.021) if circuit else Color(0.72, 0.04, 0.03)
	var arrow := Color(1.0, 0.64, 0.035) if circuit else Color(0.95, 0.95, 0.93)
	_quad(st, Vector3(0, y0, -w), Vector3(0, y0, w), Vector3(0, y1, w), Vector3(0, y1, -w), n, panel)
	_quad(st, Vector3(0.02, y0, -w), Vector3(0.02, y0, w), Vector3(0.02, y1, w), Vector3(0.02, y1, -w), -n, Color(0.4, 0.4, 0.4))
	var ym := (y0 + y1) * 0.5
	var scale_z := 0.72 if circuit else 1.0
	for k in (3 if circuit else 2):
		var z := -0.325 + 0.245 * k if circuit else -0.28 + 0.34 * k
		for sg in [-1.0, 1.0]:
			_quad(st, Vector3(-0.012, ym, z + 0.26 * scale_z), Vector3(-0.012, ym, z + 0.10 * scale_z),
				Vector3(-0.012, ym + sg * 0.27, z - 0.08 * scale_z), Vector3(-0.012, ym + sg * 0.27, z + 0.08 * scale_z), n, arrow)
	for z in [-0.3, 0.3]:
		_quad(st, Vector3(0.01, -0.3, z - 0.03), Vector3(0.01, -0.3, z + 0.03), Vector3(0.01, y0, z + 0.03), Vector3(0.01, y0, z - 0.03), n, Color(0.4, 0.4, 0.4))
	var m := st.commit()
	var mt := Mats.make("signs", """
shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled;
uniform float glow;
void fragment() {
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 1.0;
	EMISSION = COLOR.rgb * glow;
}
""", {"glow": 0.65 if circuit else 0.12})
	m.surface_set_material(0, mt)
	return m

func _container_mesh() -> Mesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hx := 3.03
	var hz := 1.22
	var h := 2.6
	for sg in [-1.0, 1.0]:
		var n := Vector3(0, 0, sg)
		var cnt := 11
		for i in cnt:
			var x0 := -hx + 2.0 * hx * i / cnt
			var x1 := -hx + 2.0 * hx * (i + 1) / cnt
			var z := hz if i % 2 == 0 else hz - 0.05
			_quad(st, Vector3(x0, 0, sg * z), Vector3(x1, 0, sg * z), Vector3(x1, h, sg * z), Vector3(x0, h, sg * z), n, Color(1, 1, 1) if i % 2 == 0 else Color(0.6, 0.6, 0.6))
		_quad(st, Vector3(sg * hx, 0, -hz), Vector3(sg * hx, 0, hz), Vector3(sg * hx, h, hz), Vector3(sg * hx, h, -hz), Vector3(sg, 0, 0), Color(0.85, 0.85, 0.85))
	_quad(st, Vector3(-hx, h, -hz), Vector3(hx, h, -hz), Vector3(hx, h, hz), Vector3(-hx, h, hz), Vector3.UP, Color(0.9, 0.9, 0.9))
	var m := st.commit()
	m.surface_set_material(0, Mats.make("vcol", Mats.VCOL, {"rough": 0.6, "spec": 0.35, "raw": 1.0}))
	return m

# ------------------------------------------------------------------ 可撞飞道具
func _dynamic(dir: String) -> void:
	var root: Node = (load(dir + "dyn.glb") as PackedScene).instantiate()
	var meshes := {}
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var m: Mesh = node.mesh
		m.surface_set_material(0, mats["Paint"])
		meshes[String(node.name)] = m
	root.free()
	var kinds: Dictionary = meta["kinds"]
	var shapes := {}
	for k in kinds:
		var d: Dictionary = kinds[k]
		var off := Vector3.ZERO
		var sh: Shape3D
		match d["shape"]:
			"box":
				var b := BoxShape3D.new()
				b.size = Vector3(d["size"][0], d["size"][2], d["size"][1])
				sh = b
				off.y = b.size.y * 0.5
			"sphere":
				var s := SphereShape3D.new()
				s.radius = d["r"]
				sh = s
				off.y = s.radius
			"cyl":
				var c := CylinderShape3D.new()
				c.radius = d["r"]
				c.height = d["h"]
				sh = c
				off.y = c.height * 0.5
			_:
				var cv := ConvexPolygonShape3D.new()
				var pts := PackedVector3Array()
				var r: float = d["r"]
				var h: float = d["h"]
				for q in 8:
					var a := TAU * q / 8.0
					pts.append(Vector3(cos(a) * r * 0.85, 0, sin(a) * r * 0.85))
					pts.append(Vector3(cos(a) * r, h * 0.3, sin(a) * r))
					pts.append(Vector3(cos(a) * r * 0.25, h, sin(a) * r * 0.25))
				cv.points = pts
				sh = cv
		shapes[k] = [sh, off]
	var pm := PhysicsMaterial.new()
	pm.friction = 0.7
	pm.bounce = 0.15
	for k in meta["dyn"]:
		for r in meta["dyn"][k]:
			var rb := RigidBody3D.new()
			rb.mass = kinds[k]["mass"]
			rb.collision_layer = 2
			rb.collision_mask = 1 | 2 | 4
			rb.physics_material_override = pm
			rb.linear_damp = 0.15
			rb.angular_damp = 0.5
			rb.can_sleep = true
			var cs := CollisionShape3D.new()
			cs.shape = shapes[k][0]
			cs.position = shapes[k][1]
			rb.add_child(cs)
			var mi := MeshInstance3D.new()
			mi.mesh = meshes[k]
			mi.visibility_range_end = 260.0 * minf(dist_mul, 1.3)
			rb.add_child(mi)
			var xf := Transform3D(Basis(Vector3.UP, -float(r[3])), Vector3(r[0], r[1], r[2]))
			rb.transform = xf
			rb.sleeping = true
			add_child(rb)
			dyn_bodies.append(rb)
			dyn_home.append(xf)

func reset_props() -> void:
	for i in dyn_bodies.size():
		var rb := dyn_bodies[i]
		var rid := rb.get_rid()
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
		PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_TRANSFORM, dyn_home[i])
		rb.global_transform = dyn_home[i]
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
		rb.sleeping = true

func moved_props() -> int:
	var c := 0
	for i in dyn_bodies.size():
		if dyn_bodies[i].global_position.distance_to(dyn_home[i].origin) > 1.0:
			c += 1
	return c

# ------------------------------------------------------------------ 天气
var blend_sample := -1
var _weather_materials := {}

# 和 Windows 共用 45 秒周期、前后各 4 秒、20 Hz。先用雾遮住天空贴图的切换。
func room_weather(base: int, elapsed: float) -> bool:
	var step := floori(elapsed / 45.0)
	var index := (base + step) % 3
	var phase := elapsed - step * 45.0
	var before := phase >= 41.0
	var blending := before or (step > 0 and phase < 4.0)
	var changed := weather_i != index or (not blending and blend_sample != -1)
	if changed:
		set_weather(index)
	if not blending:
		return changed
	var sample := floori((phase - 41.0 if before else phase + 4.0) * 20.0)
	if sample == blend_sample:
		return changed
	blend_sample = sample
	var t := smoothstep(0.0, 160.0, float(sample))
	var first := index if before else (index + 2) % 3
	var last := (first + 1) % 3
	var a := GameData.weather(map_id, first)
	var b := GameData.weather(map_id, last)
	for key in ["color", "energy", "ambient", "fog", "fog_d", "wet", "snow", "spots", "exposure", "petals", "road_gain", "floor_value", "warm"]:
		wx[key] = lerp(a[key], b[key], t)
	var p := deg_to_rad(lerpf(a.pitch, b.pitch, t))
	var y := lerp_angle(deg_to_rad(a.yaw), deg_to_rad(b.yaw), t)
	sun.look_at_from_position(Vector3.ZERO, Vector3(cos(p) * cos(y), sin(p), cos(p) * sin(y)), Vector3.UP)
	sun.light_color = wx.color.linear_to_srgb()
	_chaos_env()
	env.fog_sky_affect = maxf(cx_fog_k, 4.0 * t * (1.0 - t))
	env.tonemap_exposure = float(wx.exposure) * (1.0 if Gfx.on and Gfx.tone == Gfx.TONE_AGX else 0.8)
	var emit := lerpf(a.get("emit", 2.2 if a.night else 0.35), b.get("emit", 2.2 if b.night else 0.35), t)
	mats["Prop"].set_shader_parameter("emit", emit)
	mats["Far"].set_shader_parameter("haze_col", wx.fog)
	for key in _weather_materials:
		for mat in _weather_materials[key]:
			mat.set_shader_parameter(key, emit if key == &"lights_on" else wx[key])
	if snow == null and float(wx.snow) > 0.0:
		_snow()
	_snow_count()
	var ra := Gfx.real_look(map_id, first, a)
	var rb := Gfx.real_look(map_id, last, b)
	real_fx.blend_rain(ra, rb, t)
	return changed

func set_weather(idx: int) -> void:
	blend_sample = -1
	_weather_materials.clear()
	weather_i = idx
	wx = GameData.weather(map_id, idx)
	var p := deg_to_rad(wx["pitch"])
	var y := deg_to_rad(wx["yaw"])
	var dir := Vector3(cos(p) * cos(y), sin(p), cos(p) * sin(y))
	sun.look_at_from_position(Vector3.ZERO, dir, Vector3.UP)
	sun.light_color = wx["color"].linear_to_srgb()
	sun.light_energy = 0.92 * float(wx["energy"])
	var si: Dictionary = GameData.sky_info[wx["sky"]]
	var sm := ShaderMaterial.new()
	sm.shader = Mats._shader("sky", Mats.SKY)
	sm.set_shader_parameter("hi", load("res://assets/sky/%s.jpg" % wx["sky"]))
	sm.set_shader_parameter("lo", load("res://assets/sky/%s_rad.png" % wx["sky"]))   # 1024×512 HDR（RGBE 编码，规格14 G2）
	sm.set_shader_parameter("k", float(si["k"]))
	sm.set_shader_parameter("gain", float(wx["sky_gain"]))
	sm.set_shader_parameter("sun_az", y + PI)
	sm.set_shader_parameter("horizon", wx["fog"])
	sm.set_shader_parameter("haze", float(wx["haze"]))
	sm.set_shader_parameter("haze_k", 0.96 if float(wx["haze"]) > 0.3 else 0.75)
	sm.set_shader_parameter("warm", float(wx["warm"]))
	if map_id in ["FujiSakura", "MomijiTouge", "KuroshioCircuit"]:
		var crown := {"FujiSakura": "SM_Sakura_01", "MomijiTouge": "SM_Maple_01", "KuroshioCircuit": "SM_Pine_01"}
		var tree: Array = GameData.atlas[GameData.TREE_ORDER.find(crown[map_id])].uv
		var tint := Vector3(4.55, 5.15, 5.5)
		if map_id == "MomijiTouge":
			tint = Vector3(2.2, 8.4, 11.2)
		elif map_id == "KuroshioCircuit":
			tint = Vector3(2.5, 2.7, 2.7)
		sm.set_shader_parameter("tree_rect", Vector4(tree[0], tree[1], tree[2], tree[3]))
		sm.set_shader_parameter("trees", Mats.tex("trees_atlas.png"))
		sm.set_shader_parameter("leaves", tint * (0.14 if wx.night else 1.0))
		sm.set_shader_parameter("grove", 0.73 if map_id == "FujiSakura" else 0.28)
	if wx.sky == "KuroSunset":
		sm.set_shader_parameter("sky_tint", Vector3(1.14, 1.21, 1.09))
	if wx.sky == "KuroNight" and map_id != "TrainingPark":
		sm.set_shader_parameter("sky_tint", Vector3(1.53, 1.46, 1.38))
	if map_id == "HoshishioBay":
		sm.set_shader_parameter("city", float(wx["spots"]))
		if wx.sky == "HoshiDusk":
			sm.set_shader_parameter("sky_tint", Vector3(0.38, 0.53, 0.84))
	var sky := Sky.new()
	sky.sky_material = sm
	# 车漆清漆、水面上的天空反射：手机 256、Mac 好画质档 512（规格14 §4.2 G2；每次换天气只算一次）
	sky.radiance_size = _radiance_size()
	sky.process_mode = Sky.PROCESS_MODE_QUALITY
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 0.78 * float(wx["ambient"])
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_env_look()
	if scatter == null:
		_scatter_setup()    # 地表散布（§2.5）在第一次设天气时建（载图后 main 马上设天气）
	# 按天气的 uniform：wet 路面湿、snow 降雪量、spots 星汐湾烘焙的路灯光斑亮度（GameData.weather）。
	# world.mats 里哪个材质的着色器声明了就设给哪个，没声明的不设（老图只有路面声明了 wet，和以前一样）
	for key in ["wet", "snow", "spots", "road_gain", "floor_value"]:
		_mat_param(StringName(key), float(wx.get(key, 0.0)))
	mats["Prop"].set_shader_parameter("emit", float(wx.get("emit", 2.2 if wx["night"] else 0.35)))
	# v2.14 新图的楼窗、招牌、大屏、发光件、海面倒影：按同一个“灯多亮”（白天 0.35、黄昏 0.9–1.5、夜里 2.2）
	_mat_param(&"lights_on", float(wx.get("emit", 2.2 if wx["night"] else 0.35)))
	# 远景环的山脚往雾色里混（顶点色 alpha < 1 的部分；老图的远景 alpha 都是 1，不受影响）
	mats["Far"].set_shader_parameter("haze_col", wx["fog"])
	_lamps()
	_petals()
	_snow()
	_post()
	_real()
	# 随机效果开着的时候换了天气：照样叠加
	if cx_fog_k > 0.0 or cx_light != 1.0:
		_chaos_env()
	if cx_ice > 0.0:
		chaos_ice(cx_ice)

# 给 mats 里声明了 uniform `param` 的着色器材质设值（换天气时调，每种材质查一次 uniform 表）
func _mat_param(param: StringName, v: float) -> void:
	for key in mats:
		var sm := mats[key] as ShaderMaterial
		if sm == null or sm.shader == null:
			continue
		for u in sm.shader.get_shader_uniform_list():
			if StringName(String((u as Dictionary).get("name", ""))) == param:
				sm.set_shader_parameter(param, v)
				if param in [&"wet", &"snow", &"spots", &"lights_on", &"road_gain", &"floor_value"]:
					if not _weather_materials.has(param):
						_weather_materials[param] = []
					_weather_materials[param].append(sm)
				break

# 规格15 写实化（real_fx.gd）：云影、雨丝、暗角、楼窗室内。换天气、换画质、掉帧兜底、换调色时重设（不在 _post 里调：随机效果过渡时每帧调 _post）
var real_fx: RealFx = null

func _real() -> void:
	if real_fx == null:
		real_fx = RealFx.new()
		real_fx.name = "RealFx"
		add_child(real_fx)
	real_fx.apply(self)

# 后期。Mac 好画质档：柔和泛光（夜里的灯、霓虹、车灯）+ 色彩调整。
# 手机（规格14 §4.2 G10）：只在夜图开泛光（流畅档、掉帧兜底 lod_k < 1 时不开；夜里天气写了 glow = false 的——星汐湾蓝调黄昏——也不开）；
# G4：手机也按天气调饱和度 / 对比度（Gfx.tone）。随机效果“黑白电影”开着时（cx_gray > 0）照样打开色彩调整去色。
# 换天气、换画质、掉帧兜底（lod_trim）都会调到这里：顺便按画质和 lod_k 定降雪画多少片（_snow_count）
func _post() -> void:
	_snow_count()
	var on := Gfx.hq(quality)
	# 按夜景算泛光：night 且没写 glow = false（蓝调黄昏灯亮了但天还亮，Mac 好画质档也按白天的泛光参数）
	var night: bool = wx.get("night", false) and wx.get("glow", true)
	var phone_glow := Gfx.on and night and not Desk.active and quality >= 1 and lod_k >= 1.0
	env.glow_enabled = (on and not cheap) or phone_glow      # Mac 掉帧兜底（cheap_shadows）关泛光，色彩调整照旧
	env.adjustment_enabled = adjust_base() or cx_gray > 0.0
	if wx.is_empty():
		return
	if on:
		env.glow_intensity = 0.62 if night else 0.45
		env.glow_strength = 1.05 if night else 0.9
		env.glow_bloom = 0.0 if night else 0.02
		env.glow_hdr_threshold = 0.78 if night else 1.15
		env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN if night else Environment.GLOW_BLEND_MODE_SOFTLIGHT
		if not Desk.active:
			# 手机极致档：开 2、3 级（5 个 pass；Mac 用引擎默认的 3、5 级）。夜里泛光那套改过级数，这里每次重设
			for i in 7:
				env.set_glow_level(i, [0.0, 0.6, 1.0, 0.0, 0.0, 0.0, 0.0][i])
	elif phone_glow:
		# Mobile 渲染器的 3D 缓冲只到 2.0：门槛压到 1 以下、强度加一点。
		# 只开 1、2 级（v214-perf）：Mobile 渲染器的泛光按开着的最高一级往下采样再往上合（最高第 n 级 = 2n−1 个渲染 pass）。原来开 2–4 级，
		# CI 上关掉第 4 级不省时间、只留第 2 级每帧 −0.5 ~ −1.3 ms（星汐湾夜里，47277300118 / 47285757811），规格14 §0 的“新图不慢于老图平均”靠这个过。
		# 最宽那层光晕（第 3 级）没了：第 2 级加到 1.0、补一点第 1 级，亮度和原来差不多、光晕收窄一些。要原来的样子就换回 [0, 0.7, 0.5, 0.25]
		env.glow_intensity = 1.0
		env.glow_strength = 1.1
		env.glow_bloom = 0.0
		env.glow_hdr_threshold = 0.85
		env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
		for i in 7:
			env.set_glow_level(i, [0.3, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0][i])
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.0
	env.adjustment_saturation = 1.0
	if Gfx.on and Gfx.tone != Gfx.TONE_V213 and not look.is_empty():
		if Gfx.tone == Gfx.TONE_AGX:
			env.adjustment_saturation = float(look["agx_sat"])
		else:
			env.adjustment_contrast = float(look["con"])
			env.adjustment_saturation = float(look["sat"])
	elif on:
		env.adjustment_contrast = 1.05
		env.adjustment_saturation = float(wx.get("sat", 1.05))
	if cx_gray > 0.0:
		env.adjustment_saturation *= 1.0 - cx_gray
		env.adjustment_contrast = lerpf(env.adjustment_contrast, 1.15, cx_gray)
	_fplus_env()

# ------------------------------------------------------------------ v2.15 极致档的 Forward+ 效果（规格15 §7；换渲染器见 gfx.gd）
# 只在 Forward+ 渲染器、极致档时开（Mobile 渲染器都没有）：屏幕空间环境光遮蔽（车底、树根、墙角压暗）、屏幕空间反射（湿路积水、车漆）、
# 太阳软阴影（PCSS：影子离物体越远越虚）；间接光 SSIL 和体积雾（雾天的光柱）只在 M 系列 Mac / iPad 和电脑上（Gfx.fplus_heavy）。
# 掉帧兜底 fp_load（main._perf_step 给）：1 = perf.trim，先关 SSIL 和体积雾；2 = perf.step ≥ 1，反射和遮蔽也关
var fp_load := 0

func fplus_load(level: int) -> void:
	if level == fp_load:
		return
	fp_load = level
	_fplus_env()

func fplus_fx() -> bool:
	return Gfx.on and Gfx.fplus() and quality >= 3

func car_reflection(pos: Vector3) -> float:
	if quality < 1 or not Gfx.real or env.ssr_enabled or lod_k < 1.0 or cheap or wx.is_empty():
		return 0.0
	var wet := smoothstep(0.61, 0.98, float(wx.wet))
	if wet > 0.0 and track.cp != null and track.cp.in_dry(pos):
		wet = 0.0
	return maxf(wet, cx_ice * 0.45) * cx_light

func _fplus_env() -> void:
	var on := fplus_fx()
	var heavy := on and Gfx.fplus_heavy() and fp_load < 1
	var night: bool = wx.get("night", false)
	env.ssao_enabled = on and fp_load < 2
	if env.ssao_enabled:
		env.ssao_radius = 1.4
		env.ssao_intensity = 1.8
		env.ssao_power = 1.6
		env.ssao_detail = 0.5
		env.ssao_horizon = 0.06
		env.ssao_sharpness = 0.98
		env.ssao_light_affect = 0.05
		env.ssao_ao_channel_affect = 0.0
	env.ssr_enabled = on and fp_load < 2
	_mirrors()
	if env.ssr_enabled:
		env.ssr_max_steps = 32 if fp_load > 0 else 56
		env.ssr_fade_in = 0.12
		env.ssr_fade_out = 2.5
		env.ssr_depth_tolerance = 0.35
	env.ssil_enabled = heavy and not night
	if env.ssil_enabled:
		env.ssil_radius = 4.0
		env.ssil_intensity = 0.9
		env.ssil_sharpness = 0.98
		env.ssil_normal_rejection = 1.0
	# 体积雾：只在有雾 / 朝阳散射的天气开（look 的 sun、hf 或天气雾够浓：富士湖雾、红枫晨雾、夕照、雨雾），雾里有光柱；晴天不开（近处会发灰）。
	# 随机效果“大雾”开着时不开（那边按天气原值还原雾）
	var mist: bool = float(look.get("sun", 0.0)) > 0.0 or float(look.get("hf", 0.0)) > 0.0 or float(wx.get("fog_d", 0.0)) >= 0.0009
	env.volumetric_fog_enabled = heavy and mist and cx_fog_k <= 0.0 and Gfx.volumetric_fog_supported()
	if env.volumetric_fog_enabled:
		env.volumetric_fog_density = clampf(float(wx.get("fog_d", 0.0)) * 5.0, 0.002, 0.012)
		env.volumetric_fog_albedo = env.fog_light_color
		env.volumetric_fog_emission = Color(0, 0, 0)
		env.volumetric_fog_anisotropy = 0.65
		env.volumetric_fog_length = 96.0
		env.volumetric_fog_detail_spread = 2.0
		env.volumetric_fog_ambient_inject = 0.3
		env.volumetric_fog_sky_affect = 0.0
		env.volumetric_fog_temporal_reprojection_enabled = true
	# 太阳软阴影（PCSS）：太阳视直径约 0.5°
	sun.light_angular_distance = 0.5 if on else 0.0

func _mirrors() -> void:
	var high := Gfx.real and quality >= 2 and lod_k >= 1.0 and not cheap
	var on := high and not env.ssr_enabled
	if _sea_mirror != null:
		_sea_mirror.visible = on
		_wind_farm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if high else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if _city_mirrors != null:
		_city_mirrors.visible = on and float(wx.get("wet", 0.0)) > 0.52 and cx_light > 0.25

# ------------------------------------------------------------------ 随机效果（chaos.gd）
# 在当前天气上叠加：大雾 / 黑夜 / 去色（k = 0 关、1 全开，chaos.gd 开关时给 0.4 秒过渡）、冰面路面。
# 全部回到 0 / 1 时完全是天气原值；set_weather 重设天气后照样叠加。只改环境参数和路面材质的一个 uniform，不加后处理通道
var cx_fog_m := 0.0          # 大雾：能见度（米）
var cx_fog_k := 0.0
var cx_light := 1.0          # 黑夜：太阳 / 环境光 / 天空亮度倍率
var cx_gray := 0.0           # 黑白电影：去色程度
var cx_ice := 0.0            # 冰面：路面泛蓝白、变亮滑
var cx_fog_col := Color(0.70, 0.72, 0.75)   # 雾的颜色（大雾灰白；v2.13 暴风雪更白）
const _ICE_MATS := ["Road", "Pad", "Street", "Pavers", "Port"]
const FOG_GRAY := Color(0.70, 0.72, 0.75)

func chaos_view(fog_m: float, fog_k: float, light: float, gray: float, fog_col := FOG_GRAY) -> void:
	cx_fog_m = fog_m
	cx_fog_k = clampf(fog_k, 0.0, 1.0)
	cx_light = light
	cx_gray = clampf(gray, 0.0, 1.0)
	cx_fog_col = fog_col
	_chaos_env()
	_post()

func chaos_ice(k: float) -> void:
	cx_ice = k
	for nm in _ICE_MATS:
		if mats.has(nm):
			(mats[nm] as ShaderMaterial).set_shader_parameter(&"ice", k)

func _chaos_env() -> void:
	if wx.is_empty():
		return
	_mirrors()
	var lk := cx_light
	sun.light_energy = 0.92 * float(wx["energy"]) * lk
	env.ambient_light_energy = 0.78 * float(wx["ambient"]) * lk
	env.background_energy_multiplier = lk
	# 空气透视、太阳散射（规格14 §4.2 G1）在大雾里淡掉：浓雾不该透出天空色。留一点点不到 0，免得着色器换一套特化（换的那一下要编管线）
	var ap0 := float(look.get("ap", 0.0))
	var sun0 := float(look.get("sun", 0.0))
	var ap := maxf(ap0 * (1.0 - cx_fog_k), 0.002) if ap0 > 0.0 else 0.0
	var fc: Color = Gfx.fog_base(wx, ap) if Gfx.on else wx["fog"]
	var fd := float(wx["fog_d"])
	if cx_fog_k > 0.0 and cx_fog_m > 0.0:
		# 指数雾 1 − e^(−距离·密度)：能见度那么远处 90% 是雾（和平时的天气雾同一条管线，不多编着色器）
		fc = fc.lerp(cx_fog_col, cx_fog_k)
		fd = lerpf(fd, log(10.0) / cx_fog_m, cx_fog_k)
	env.fog_light_color = Color(fc.r * lk, fc.g * lk, fc.b * lk)
	env.fog_density = fd
	env.fog_sky_affect = cx_fog_k
	env.fog_aerial_perspective = ap
	env.fog_sun_scatter = maxf(sun0 * (1.0 - cx_fog_k), 0.002) if sun0 > 0.0 else 0.0

func _lamps() -> void:
	for l in lamps:
		l.queue_free()
	lamps.clear()
	if not wx["night"]:
		return
	var ls: Array = meta.get("lights", [])
	# 夜间只放少量大范围无阴影点光
	var cnt := 0
	for q in ls:
		if map_id != "TrainingPark" and cnt >= 60:
			break
		var o := OmniLight3D.new()
		o.position = Vector3(q[0], q[1], q[2])
		o.shadow_enabled = false
		if map_id == "TrainingPark":
			o.omni_range = 260.0
			o.light_energy = 11.0
			o.omni_attenuation = 0.8
			o.light_color = Color(0.96, 0.97, 1.0)
		else:
			o.omni_range = 20.0
			o.light_energy = 3.4
			o.omni_attenuation = 1.0
			o.light_color = Color(1.0, 0.84, 0.62)
		o.distance_fade_enabled = map_id != "TrainingPark"
		o.distance_fade_begin = 110.0
		o.distance_fade_length = 40.0
		add_child(o)
		lamps.append(o)
		cnt += 1

func _petals() -> void:
	if petals:
		petals.queue_free()
		petals = null
	if float(wx["petals"]) < 0.1 or quality < 1:
		return
	petals = GPUParticles3D.new()
	petals.amount = int(70 * float(wx["petals"]))
	petals.lifetime = 5.0
	petals.preprocess = 4.0
	petals.visibility_aabb = AABB(Vector3(-30, -20, -30), Vector3(60, 40, 60))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(24, 7, 24)
	pm.direction = Vector3(1, -0.4, 0.3)
	pm.spread = 30.0
	pm.initial_velocity_min = 0.8
	pm.initial_velocity_max = 2.2
	pm.gravity = Vector3(0.5, -0.55, 0.2)
	pm.angular_velocity_min = -160.0
	pm.angular_velocity_max = 160.0
	pm.scale_min = 0.6
	pm.scale_max = 1.2
	petals.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.085, 0.06)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.cull_mode = BaseMaterial3D.CULL_DISABLED
	sm.albedo_color = Color(0.80, 0.30, 0.10) if map_id == "MomijiTouge" else Color(0.98, 0.80, 0.87)
	sm.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	q.material = sm
	petals.draw_pass_1 = q
	petals.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(petals)

# ------------------------------------------------------------------ 降雪（银岭峠“飘雪阴天”：wx["snow"] = 降雪量 0–1；UE 在这张图把 ApplyPetals 的飘落体积换成雪花）
# 和随机效果“暴风雪”一个做法（chaos_world.gd 的 SNOW_SHADER，v2.13 起在用）：一个 MultiMesh，每片雪的基准位置在一个盒子里，
# 顶点着色器按风和时间平移、绕镜头取模（车开多快雪都一样密、往后掠过镜头；花瓣那种跟着车的粒子发射盒，车速一快就把雪甩在后面），再朝向镜头。
# CPU 每帧只设镜头位置；一次绘制，最多 SNOW_MAX 片。画多少片 = 降雪量 × 画质（流畅 0.4 / 均衡 0.7 / 精致 1.0：雪是这个天气的主角，
# 流畅档也留一点，花瓣在流畅档不放）× 掉帧兜底（lod_k < 1 时 0.6），改 visible_instance_count。镜头进了干区（隧道，Track.cp.dry）淡出。
# 雪花不受光（unshaded），颜色按阴天白天定；要在黄昏 / 夜里下雪得按天气改 tint
const SNOW_MAX := 2000
const SNOW_BOX := Vector3(40.0, 18.0, 40.0)
const SNOW_A := 0.8
const SNOW_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_mix;
uniform vec3 center = vec3(0.0);
uniform vec3 wind = vec3(0.6, -1.2, 0.25);
uniform vec3 box = vec3(40.0, 18.0, 40.0);
uniform vec3 tint : source_color = vec3(0.9, 0.92, 0.95);
uniform float a = 0.8;
varying float fade;
void vertex() {
	vec3 base = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float r = INSTANCE_CUSTOM.r;
	// 每片下落快慢不同（0.7–1.3 倍），再左右飘一点
	vec3 p = base + vec3(wind.x, wind.y * (0.7 + 0.6 * r), wind.z) * TIME;
	p.x += sin(TIME * (0.7 + 0.8 * r) + base.y * 1.3) * 0.5;
	p.z += cos(TIME * (0.5 + 0.7 * r) + base.x * 0.9) * 0.5;
	p = mod(p - center + box * 0.5, box) - box * 0.5;
	// 盒子边上淡出（取模换到对面时不跳），贴着镜头的也淡出（不糊在镜头上）
	vec3 q = abs(p) / (box * 0.5);
	fade = 1.0 - smoothstep(0.6, 1.0, max(max(q.x, q.y), q.z));
	vec3 v = (VIEW_MATRIX * vec4(p + center, 1.0)).xyz;
	fade *= smoothstep(0.6, 2.2, -v.z);
	v += vec3(VERTEX.xy * (0.07 + 0.05 * r), 0.0);
	POSITION = PROJECTION_MATRIX * vec4(v, 1.0);
}
void fragment() {
	float d = length(UV - 0.5) * 2.0;
	ALBEDO = tint;
	ALPHA = smoothstep(1.0, 0.15, d) * a * fade;
}
"""
var snow: MultiMeshInstance3D
var _snow_mat: ShaderMaterial
var _snow_n := -1            # 现在画几片（visible_instance_count）
var _snow_k := 1.0           # 隧道里淡出（0–1）

# 换天气时：要下雪就建（每张图第一次用到时建一次，之后反复用）、按降雪量定片数；不下雪就藏起来
func _snow() -> void:
	if float(wx.get("snow", 0.0)) <= 0.0:
		if snow != null:
			snow.visible = false
			_snow_n = 0
		return
	if snow == null:
		var quad := QuadMesh.new()
		quad.size = Vector2(1.0, 1.0)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = quad
		mm.instance_count = SNOW_MAX
		var rng := RandomNumberGenerator.new()
		rng.seed = 7151
		for i in SNOW_MAX:
			mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(rng.randf() * SNOW_BOX.x, rng.randf() * SNOW_BOX.y, rng.randf() * SNOW_BOX.z)))
			mm.set_instance_custom_data(i, Color(rng.randf(), 0.0, 0.0, 0.0))
		_snow_mat = Mats.make("weather_snow", SNOW_SHADER, {"box": SNOW_BOX, "a": SNOW_A})
		snow = MultiMeshInstance3D.new()
		snow.name = "Snowfall"
		snow.multimesh = mm
		snow.material_override = _snow_mat
		snow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# 位置全在顶点着色器里算（节点留在原点）：包围盒给大，不被剔除（同随机效果的暴风雪）
		snow.custom_aabb = AABB(Vector3(-20000, -2000, -20000), Vector3(40000, 4000, 40000))
		snow.top_level = true
		add_child(snow)
		_snow_n = -1
		_snow_k = 1.0
	_snow_count()
	_snow_follow()

# 片数 = 降雪量 × 画质 × 掉帧兜底（_post 里调：换天气 / 画质 / lod_trim 都会到）
func _snow_count() -> void:
	if snow == null:
		return
	var tier: float = [0.4, 0.7, 1.0][clampi(quality, 0, 2)]
	var n := clampi(int(float(SNOW_MAX) * float(wx.get("snow", 0.0)) * tier * (1.0 if lod_k >= 1.0 else 0.6)), 0, SNOW_MAX)
	if n != _snow_n:
		_snow_n = n
		snow.multimesh.visible_instance_count = n
	snow.visible = n > 0

# 每帧（follow）：雪的盒子跟着镜头（中心比镜头高 4 m：镜头下 5 m 到上 13 m，地面以下的被地面挡住）；镜头在隧道里慢慢淡出
func _snow_follow() -> void:
	if snow == null or not snow.visible or not is_inside_tree():
		return
	var c := get_viewport().get_camera_3d()
	if c == null:
		return
	var cp := c.global_position
	var dry := track.cp != null and track.cp.in_dry(cp)
	_snow_k = move_toward(_snow_k, 0.0 if dry else 1.0, get_process_delta_time() * 1.5)
	_snow_mat.set_shader_parameter(&"center", cp + Vector3(0.0, 4.0, 0.0))
	_snow_mat.set_shader_parameter(&"a", SNOW_A * _snow_k)

func follow(pos: Vector3) -> void:
	if petals:
		petals.global_position = pos + Vector3(0, 5, 0)
	if snow != null:
		_snow_follow()
	# 规格14 §2.7：树的近处低模按镜头位置重选（main 每帧调 follow；World 的 _process 只给画质的雾顶跟随用）
	if not tree_data.is_empty():
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			_tree_update(cam.global_position)

func set_quality(q: int) -> void:
	quality = q
	_update_park_forest()
	for mat in _baked_materials:
		mat.set_shader_parameter("baked", Gfx.real and q >= 1)
	var lite := cheap and Gfx.hq(q)
	if Desk.active or q >= 3:
		# Mac：两级阴影（近处细、远处也有）、4096 阴影图、柔和阴影；近处树也投影。手机的极致档也这样，阴影画到 110 米（v2.15）
		# 掉帧兜底（lite）：单级正交阴影、2048 阴影图、阴影最远距离 ×0.6、只保留近树投影、不泛光（_post）
		var hq := Gfx.hq(q)
		var two := hq and not lite
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if two else DirectionalLight3D.SHADOW_ORTHOGONAL
		sun.directional_shadow_split_1 = 0.22
		sun.directional_shadow_blend_splits = two
		var far: float = float([50.0, 120.0, 180.0, 240.0][clampi(q, 0, 3)]) if Desk.active else 110.0
		sun.directional_shadow_max_distance = far * (0.6 if lite else 1.0)
		RenderingServer.directional_shadow_atlas_set_size(4096 if two and lod_k >= 1.0 else 2048, true)
		var soft := hq and Gfx.fplus()
		RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM if soft else RenderingServer.SHADOW_QUALITY_SOFT_LOW)
	else:
		# 手机流畅 / 均衡 / 精致：单级正交阴影、2048 阴影图、最柔和的那档最便宜（project.godot 的手机默认；从极致换回来时还原）
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		sun.directional_shadow_blend_splits = false
		RenderingServer.directional_shadow_atlas_set_size(2048, true)
		RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW)
		sun.directional_shadow_max_distance = [34.0, 46.0, 70.0][clampi(q, 0, 2)]
	for g in grass_nodes:
		g.visible = q >= 1
	var tree_shadow := q >= 1 if Desk.active else q >= 2
	_tree_shadow = tree_shadow     # 之后才建的近处低模也照这个设
	_update_shadow_cards()
	for tnode in tree_lod0:
		tnode.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if tree_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if scatter != null:
		scatter.set_quality(q)
	if not wx.is_empty():
		_post()
		_real()

# 高画质持续掉帧时，保留近处的树影，把两级阴影改为短距正交。
func cheap_shadows(on: bool) -> void:
	if cheap == on:
		return
	cheap = on
	set_quality(quality)

# ------------------------------------------------------------------ 画质（规格14 §4.2，参数在 gfx.gd）
var weather_i := 0           # 当前天气序号（set_weather 记下，Gfx.look 按它取参数）
var look: Dictionary = {}    # 当前天气的画质参数（Gfx.look；Gfx.on = false 的 A/B 测试里是空的 = v2.13）
var lod_k := 1.0             # 掉帧兜底（perf.trim，G8）：树的低模距离、地表散布半径的倍数；< 1 时手机夜里也不开泛光
var scatter: Scatter = null  # 地表散布（规格14 §2.5，scatter.gd）
var _hf_cam := 0.0           # > 0：高度雾的雾顶 = 相机高度 − 这么多米（红枫晨雾，每帧跟）
var _car_y := NAN            # 车的高度（_fog_follow 每帧从 main 的 car 取）：俯视之类的高机位时雾顶按车算，不把脚下的路埋进雾里

func _radiance_size() -> Sky.RadianceSize:
	if not Gfx.on:
		return Sky.RADIANCE_SIZE_256 if Gfx.hq(quality) else Sky.RADIANCE_SIZE_128
	return Sky.RADIANCE_SIZE_512 if Gfx.hq(quality) else Sky.RADIANCE_SIZE_256

# 色调映射和雾（G1 / G4）。雾密度、fog_sky_affect 仍是天气原值（随机效果的还原检查按它们查）
func _env_look() -> void:
	look = Gfx.look(map_id, weather_i, wx) if Gfx.on else {}
	var ap := float(look.get("ap", 0.0))
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 0.80 * float(wx["exposure"])
	env.tonemap_white = 6.0
	if Gfx.on and Gfx.tone == Gfx.TONE_AGX:
		# AgX 没有 ACES 那 1.8 倍的输入增益：中灰要一样亮，曝光乘 1.25（0.8 → 1.0）。Mobile 渲染器上 AgX 的白点固定 2.0
		env.tonemap_mode = Environment.TONE_MAPPER_AGX
		env.tonemap_exposure = 1.0 * float(wx["exposure"])
		env.tonemap_agx_contrast = float(look["agx_con"])
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_light_color = Gfx.fog_base(wx, ap) if Gfx.on else wx["fog"]
	env.fog_light_energy = 1.0
	env.fog_density = wx["fog_d"]
	env.fog_sky_affect = 0.0
	env.fog_aerial_perspective = ap
	env.fog_sun_scatter = float(look.get("sun", 0.0))
	env.fog_height_density = float(look.get("hf", 0.0))
	env.fog_height = float(look.get("hf_h", 0.0))
	_hf_cam = float(look.get("hf_cam", 0.0)) if env.fog_height_density > 0.0 else 0.0
	_fog_follow(true)
	env.adjustment_enabled = false
	env.glow_enabled = false

# 换调色方案（Gfx.tone）后只重设色调映射、雾和后期，不重建天空（A/B 截图用）
func refresh_look() -> void:
	if wx.is_empty():
		return
	_env_look()
	_post()
	_real()
	if cx_fog_k > 0.0 or cx_light != 1.0:
		_chaos_env()

# 红枫晨雾：雾顶跟着相机，总在相机下面 _hf_cam 米（往下看山谷是一层雾，脚下的路不雾）；动了 0.5 米以上才改
func _fog_follow(force: bool) -> void:
	if _hf_cam <= 0.0 or not is_inside_tree():
		return
	var c: Camera3D = get_viewport().get_camera_3d()
	if c == null:
		return
	# main 的 car（按名字取，不依赖 main 的代码）
	var car: Node3D = null
	if get_parent() != null:
		car = get_parent().get(&"car") as Node3D
	_car_y = car.global_position.y if car != null and car.is_inside_tree() else NAN
	var y := c.global_position.y
	if not is_nan(_car_y):
		y = minf(y, _car_y + 3.0)
	var h := y - _hf_cam
	if force or absf(env.fog_height - h) > 0.5:
		env.fog_height = h

func _process(_dt: float) -> void:
	if _hf_cam > 0.0:
		_fog_follow(false)

# 色彩调整平时开不开（不算随机效果的去色）：Mac 好画质档一直开；G4 的调色方案手机也开
func adjust_base() -> bool:
	return Gfx.hq(quality) or (Gfx.on and Gfx.tone != Gfx.TONE_V213)

# 掉帧兜底（规格14 §4.2 G8，perf.trim > 0；main._perf_step 调）：先缩树的低模距离（×0.76，默认 60 m → 约 46 m；_tree_update 按 _lod_k() 重选，中格 impostor 的 near_r 跟着）、
# 地表散布半径，手机夜里关泛光，分辨率不动；trim 回 0 全部还原。每个节点第一次缩时把原值记在 meta 里
func lod_trim(level: int) -> void:
	var k := (0.55 if cheap else 0.76) if level > 0 else 1.0
	if is_equal_approx(k, lod_k):
		return
	lod_k = k
	_update_park_forest()
	_update_shadow_cards()
	# 路边草按方格裁剪。保留半格余量，以原距离为基准恢复。
	for g in grass_nodes:
		if not g.has_meta(&"grass_end"):
			g.set_meta(&"grass_end", g.visibility_range_end)
		g.visibility_range_end = lerpf(GRASS_CELL * 0.5, float(g.get_meta(&"grass_end")), k)
	if Gfx.hq(quality) and not cheap:
		RenderingServer.directional_shadow_atlas_set_size(2048 if level > 0 else 4096, true)
	for t in tree_lod0:
		if not t.has_meta(&"lod_end"):
			t.set_meta(&"lod_end", t.visibility_range_end)
		t.visibility_range_end = float(t.get_meta(&"lod_end")) * k
	# 近处的 impostor（从低模距离开始画的那些，visibility_range_begin > 0）
	for c in get_children():
		var g := c as GeometryInstance3D
		if g != null and (g.visibility_range_begin > 0.0 or g.has_meta(&"lod_begin")):
			if not g.has_meta(&"lod_begin"):
				g.set_meta(&"lod_begin", g.visibility_range_begin)
			g.visibility_range_begin = float(g.get_meta(&"lod_begin")) * k
	if scatter != null:
		scatter.set_trim(k)
	if not wx.is_empty():
		_post()
		_real()

func _scatter_setup() -> void:
	if not Gfx.on or map_id == "":
		return
	scatter = Scatter.new()
	scatter.name = "Scatter"
	add_child(scatter)
	scatter.setup(self, "res://assets/maps/%s/" % map_id)
