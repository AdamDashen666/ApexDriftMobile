class_name CarTest
extends RefCounted
# --cartest：逐车直线测试（规格13 §5 第 7 条）。在一条平直的测试路面上（strip：游乐场上空 500 m、10 km 长的平板，不碰地图里任何东西）
# 每辆车从静止全油门直线开 RUN_S 秒，量 0-100、0-200 km/h 的用时和末速，打印成表。
# 顺带核对车表（cars.json）真的生效了：BOREAS 起步最快、AGUNTA 最慢，末速和表里的极速差 ±3% 以内（同 UE 的 -ApexBenchStraight 要求）。
# CI 用 --fixed-fps 120 跑（物理 120Hz 固定步长，结果可复现）。

const RUN_S := 45.0
const START := Vector3(-1800.0, 500.08, 0.0)

static var fails := 0

static func _ck(ok: bool, msg: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + msg)
	if not ok:
		fails += 1

# 平直的测试路面：顶面 y = 500，x 从 -2000 到 8000、z ±40。挂在 world 下面（换图时跟着删掉）
static func strip(main: Node) -> StaticBody3D:
	var w: Node = main.world
	var old := w.get_node_or_null("TestStrip")
	if old != null:
		return old as StaticBody3D
	var body := StaticBody3D.new()
	body.name = "TestStrip"
	body.collision_layer = 1
	body.collision_mask = 0
	var pm := PhysicsMaterial.new()
	pm.friction = 0.15
	body.physics_material_override = pm
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(10000.0, 2.0, 80.0)
	cs.shape = bx
	cs.set_meta("road", true)              # 测试路面算路面（规格14 §1.8：不带 road 元数据的地面都算越野）
	body.add_child(cs)
	body.position = Vector3(3000.0, 499.0, 0.0)
	w.add_child(body)
	return body

static func run(main: Node) -> void:
	fails = 0
	main.external = true
	Save.sound = false
	(main.sfx as Sfx).enabled = false
	var car: Car = main.car
	main.load_map(GameData.map_index("TrainingPark"))
	main.goto_menu()                       # MENU：本机裁判不查，main 不碰车
	strip(main)
	car.bounds = Rect2()                   # 游乐场的边界不管（测试路面在场地外面）
	await main.ticks(5)
	print("[CAR] 逐车直线（平直测试路面，均衡档，全油门 %.0f 秒）" % RUN_S)
	print("[CAR] %-8s %5s %5s %6s %8s %8s %9s %7s" % ["车", "加速", "极速", "0-100", "0-200", "末速", "表里极速", "差"])
	var res := {}
	for i in GameData.cars.size():
		var c: Dictionary = GameData.cars[i]
		car.set_car(i, 0)
		car.assist = 0
		car.locked = false
		car.teleport(START, 0.0)
		# 停稳（不踩刹车：静止时踩刹车会挂倒挡往后走）
		car.in_throttle = 0.0
		car.in_brake = 0.0
		car.in_steer = 0.0
		car.in_hand = false
		await main.ticks(60)
		var t := 0.0
		var t100 := -1.0
		var t200 := -1.0
		var y_min := 1e9
		for _s in int(RUN_S * 120.0):
			car.in_throttle = 1.0
			car.in_brake = 0.0
			car.in_steer = 0.0
			car.in_hand = false
			await main.get_tree().physics_frame
			t += 1.0 / 120.0
			if t100 < 0.0 and car.kmh >= 100.0:
				t100 = t
			if t200 < 0.0 and car.kmh >= 200.0:
				t200 = t
			y_min = minf(y_min, car.global_position.y)
		var vend := car.kmh
		var top := float(c["top"])
		var dv := (vend - top) / top * 100.0
		res[String(c["id"])] = [t100, t200, vend]
		print("[CAR] %-8s %5.2f %5.0f %5.2fs %7.2fs %6.1fkm/h %6.0fkm/h %+6.1f%%" % [String(c["name"]), float(c["accel"]), top, t100, t200, vend, top, dv])
		_ck(t100 > 0.0 and t200 > 0.0 and absf(dv) <= 3.0 and y_min > 499.0, "%s：0-100 %.2fs、0-200 %.2fs、末速 %.1f（表里 %.0f，差 %+.1f%%，±3%% 以内），一直在路面上（最低 %.1f m）"
			% [String(c["name"]), t100, t200, vend, top, dv, y_min])
	car.in_throttle = 0.0
	# 车表生效了：起步（0-100）BOREAS 最快、AGUNTA 最慢
	var fast := ""
	var slow := ""
	for id in res:
		var t1 := float(res[id][0])
		if t1 <= 0.0:
			continue
		if fast == "" or t1 < float(res[fast][0]):
			fast = String(id)
		if slow == "" or t1 > float(res[slow][0]):
			slow = String(id)
	_ck(fast == "Boreas" and slow == "Agunta", "0-100 最快 %s、最慢 %s（应是 BOREAS / AGUNTA）" % [fast, slow])
	car.set_car(0, 0)
	print("CARTEST %s fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
