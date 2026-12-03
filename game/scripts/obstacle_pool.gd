class_name ObstaclePool
extends Node3D
# 可撞障碍的碰撞池（规格14 §2.2）：读 res://assets/maps/<图>/obstacles.json（地图脚本生成，三端同一份位置；由素材那一路放进来），
# 只在自己的车周围 RANGE 米内把障碍变成静态碰撞体（别人的车不需要）。车每移动 MOVE_M 米或每 EVERY_S 秒更新一次；
# 碰撞形状预先建好（圆柱 CYL_N 个、长方体 BOX_N 个），换的时候只改尺寸 / 变换和 disabled，不新建节点。文件不存在（现在的老图）就什么都不做。
# 格式（UE 世界坐标，米）：{"version": 1, "map": "...", "cyl": [[x, y, z0, r, h], ...], "box": [[x, y, z0, hx, hy, hz, yaw], ...]}
#   cyl 竖直圆柱（底面中心、半径、高）；box 长方体（底面中心、半长 / 半宽 / 半高、绕竖直轴的偏航角，度）。Godot 换算 (x, y, z) → (x, z, y)。
# 碰撞层 1（和地图一样，车会撞、悬挂射线也会打到——不带 road 元数据，压上去算越野），撞上去走 Car 的撞墙结算。

const RANGE := 60.0
const MOVE_M := 10.0
const EVERY_S := 0.2
const CELL := 32.0
const CYL_N := 160
const BOX_N := 64

var ok := false
var map_id := ""
var cyl := PackedFloat32Array()     # 每个 6 个数：x, z（Godot 水平）, 底 y, r, h, 0
var box := PackedFloat32Array()     # 每个 8 个数：x, z, 底 y, hx, hz（UE hy）, hy（UE hz，竖直）, yaw（弧度，Godot）, 0
var _grid := {}                     # Vector2i 格子 -> [编号（圆柱 i，长方体 −1 − i）]
var _body: StaticBody3D
var _cs_c: Array = []               # 圆柱槽：CollisionShape3D
var _cs_b: Array = []
var _slot_c := {}                   # 圆柱编号 -> 槽
var _slot_b := {}
var _free_c: Array = []
var _free_b: Array = []
var _last := Vector3.INF
var _t := 0.0
var active_n := 0                   # 现在开着的碰撞体数（测试看）
var enabled := true                 # 测试临时关掉（自动一圈 / 贴墙过弯只测走线和车，不受障碍数据影响；障碍压在路上另查，见 race_test._obst_on_road）

func set_enabled(on: bool) -> void:
	enabled = on
	_last = Vector3.INF
	if not on:
		_release_all()

func setup(id: String) -> void:
	map_id = id
	ok = false
	cyl = PackedFloat32Array()
	box = PackedFloat32Array()
	_grid.clear()
	_last = Vector3.INF
	if _body == null:
		_build()
	_release_all()
	var path := "res://assets/maps/%s/obstacles.json" % id
	if not FileAccess.file_exists(path):
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return
	var j: Variant = JSON.parse_string(f.get_as_text())
	if not (j is Dictionary):
		push_warning("obstacles.json 读不了：" + path)
		return
	load_data(j)

# 按 obstacles.json 的格式装数据（测试也直接用它）
func load_data(d: Dictionary) -> void:
	cyl = PackedFloat32Array()
	box = PackedFloat32Array()
	_grid.clear()
	_last = Vector3.INF
	if _body == null:
		_build()
	_release_all()
	for c in d.get("cyl", []):
		if c is Array and (c as Array).size() >= 5:
			var a: Array = c
			var i := cyl.size() / 6
			cyl.append_array(PackedFloat32Array([float(a[0]), float(a[1]), float(a[2]), maxf(float(a[3]), 0.05), maxf(float(a[4]), 0.1), 0.0]))
			_add(Vector2(float(a[0]), float(a[1])), float(a[3]), i)
	for b in d.get("box", []):
		if b is Array and (b as Array).size() >= 7:
			var a: Array = b
			var i := box.size() / 8
			# UE 绕竖直轴的偏航（+X 转向 +Y）在 Godot 里是绕 +Y 转 −yaw（坐标 y / z 互换是镜像）
			box.append_array(PackedFloat32Array([float(a[0]), float(a[1]), float(a[2]), maxf(float(a[3]), 0.05), maxf(float(a[4]), 0.05), maxf(float(a[5]), 0.05), -deg_to_rad(float(a[6])), 0.0]))
			_add(Vector2(float(a[0]), float(a[1])), Vector2(float(a[3]), float(a[4])).length(), -1 - i)
	ok = cyl.size() + box.size() > 0
	print("[OBST] %s：可撞圆柱 %d 个、长方体 %d 个" % [map_id, cyl.size() / 6, box.size() / 8])

# 按外接圆登记到所有压到的格子
func _add(c: Vector2, r: float, idx: int) -> void:
	var a := Vector2i(floori((c.x - r) / CELL), floori((c.y - r) / CELL))
	var b := Vector2i(floori((c.x + r) / CELL), floori((c.y + r) / CELL))
	for gx in range(a.x, b.x + 1):
		for gy in range(a.y, b.y + 1):
			var key := Vector2i(gx, gy)
			if not _grid.has(key):
				_grid[key] = []
			(_grid[key] as Array).append(idx)

func _build() -> void:
	_body = StaticBody3D.new()
	_body.name = "Obstacles"
	_body.collision_layer = 1
	_body.collision_mask = 0
	var pm := PhysicsMaterial.new()
	pm.friction = 0.15
	_body.physics_material_override = pm
	add_child(_body)
	for i in CYL_N:
		var cs := CollisionShape3D.new()
		cs.shape = CylinderShape3D.new()
		cs.disabled = true
		_body.add_child(cs)
		_cs_c.append(cs)
	for i in BOX_N:
		var cs := CollisionShape3D.new()
		cs.shape = BoxShape3D.new()
		cs.disabled = true
		_body.add_child(cs)
		_cs_b.append(cs)

func _release_all() -> void:
	for cs in _cs_c:
		(cs as CollisionShape3D).disabled = true
	for cs in _cs_b:
		(cs as CollisionShape3D).disabled = true
	_slot_c.clear()
	_slot_b.clear()
	_free_c = range(_cs_c.size())
	_free_b = range(_cs_b.size())
	active_n = 0

# 每个物理帧（main）：车移动了 MOVE_M 米或过了 EVERY_S 秒就重新挑 RANGE 米内的障碍
func tick(p: Vector3) -> void:
	if not ok or not enabled:
		return
	_t += get_physics_process_delta_time()
	if _last.is_finite() and _last.distance_to(p) < MOVE_M and _t < EVERY_S:
		return
	_t = 0.0
	_last = p
	refresh(p)

func refresh(p: Vector3) -> void:
	var want_c := {}
	var want_b := {}
	var dc: Array = []
	var db: Array = []
	var q := Vector2(p.x, p.z)
	var r := RANGE + CELL
	var a := Vector2i(floori((q.x - r) / CELL), floori((q.y - r) / CELL))
	var b := Vector2i(floori((q.x + r) / CELL), floori((q.y + r) / CELL))
	for gx in range(a.x, b.x + 1):
		for gy in range(a.y, b.y + 1):
			var cell: Variant = _grid.get(Vector2i(gx, gy))
			if cell == null:
				continue
			for x in cell:
				var idx: int = x
				if idx >= 0:
					if want_c.has(idx):
						continue
					var o := idx * 6
					var dd := q.distance_to(Vector2(cyl[o], cyl[o + 1])) - cyl[o + 3]
					if dd <= RANGE:
						want_c[idx] = true
						dc.append([dd, idx])
				else:
					var bi := -1 - idx
					if want_b.has(bi):
						continue
					var o2 := bi * 8
					var dd2 := q.distance_to(Vector2(box[o2], box[o2 + 1])) - Vector2(box[o2 + 3], box[o2 + 4]).length()
					if dd2 <= RANGE:
						want_b[bi] = true
						db.append([dd2, bi])
	# 多于槽数：只留最近的
	if dc.size() > _cs_c.size():
		dc.sort_custom(func(u, v): return float(u[0]) < float(v[0]))
		dc.resize(_cs_c.size())
	if db.size() > _cs_b.size():
		db.sort_custom(func(u, v): return float(u[0]) < float(v[0]))
		db.resize(_cs_b.size())
	var keep_c := {}
	for e in dc:
		keep_c[int(e[1])] = true
	var keep_b := {}
	for e in db:
		keep_b[int(e[1])] = true
	# 不要了的放回去
	for idx in _slot_c.keys():
		if not keep_c.has(idx):
			var sl: int = _slot_c[idx]
			(_cs_c[sl] as CollisionShape3D).disabled = true
			_free_c.append(sl)
			_slot_c.erase(idx)
	for idx in _slot_b.keys():
		if not keep_b.has(idx):
			var sl: int = _slot_b[idx]
			(_cs_b[sl] as CollisionShape3D).disabled = true
			_free_b.append(sl)
			_slot_b.erase(idx)
	# 新的占一个槽
	for idx in keep_c:
		if _slot_c.has(idx) or _free_c.is_empty():
			continue
		var sl: int = _free_c.pop_back()
		_slot_c[idx] = sl
		var o: int = int(idx) * 6
		var cs: CollisionShape3D = _cs_c[sl]
		var sh := cs.shape as CylinderShape3D
		sh.radius = cyl[o + 3]
		sh.height = cyl[o + 4]
		cs.transform = Transform3D(Basis.IDENTITY, Vector3(cyl[o], cyl[o + 2] + cyl[o + 4] * 0.5, cyl[o + 1]))
		cs.disabled = false
	for idx in keep_b:
		if _slot_b.has(idx) or _free_b.is_empty():
			continue
		var sl: int = _free_b.pop_back()
		_slot_b[idx] = sl
		var o: int = int(idx) * 8
		var cs: CollisionShape3D = _cs_b[sl]
		var sh := cs.shape as BoxShape3D
		sh.size = Vector3(box[o + 3] * 2.0, box[o + 5] * 2.0, box[o + 4] * 2.0)
		cs.transform = Transform3D(Basis(Vector3.UP, box[o + 6]), Vector3(box[o], box[o + 2] + box[o + 5], box[o + 1]))
		cs.disabled = false
	active_n = _slot_c.size() + _slot_b.size()
