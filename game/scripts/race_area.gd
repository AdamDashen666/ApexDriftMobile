class_name RaceArea
extends RefCounted
# 出界、落水、掉落（规格14 §1.7，所有模式都判；数据在 Track.cp：area / hard_m / water_z / floor_z / dry）。
# main 每个 PLAY 物理帧调 tick()，返回要复位的原因（"" = 不用）：
#   "out" 在比赛区域外满 5 秒、"hard" 越出区域超过 hard_m、"water" 车中心比水面低 0.5 m 以上连续 1 秒、"fall" 低于 floor_z 或低于脚下地形 5 m 以上。
# 车中心在水面以下时设 car.in_water（车自己加水的阻力）。在干区（dry）里不判落水、不判“低于脚下地形”（floor_z 照判）。
# 脚下地形高度的接口：World.terrain_height(x, z) -> float（Godot 坐标，返回那里地形的 y；没有数据返回 NAN）。World 没有这个方法时只看 floor_z。
# HUD 读 out_left()（出界倒计时）；复位后的提示 note（main 弹 callout）。

const OUT_S := 5.0
const LOCK_OUT_S := 10.0
const SINK_M := 0.5
const SINK_S := 1.0
const BELOW_M := 5.0

var out_t := 0.0             # 在区域外多久了
var out_m := 0.0             # 越出区域多少米（在区域里 0）
var track_countdown := false
var out_active := false
var out_duration := OUT_S
var return_s := -1.0
var return_ground := Vector3.INF
var return_heading := 0.0
var road_center := Vector3.INF
var history: Array[Vector4] = []
var rejoin_t := 0.0
var sink_t := 0.0            # 车中心比水面低 0.5 m 以上连续多久
var note := ""               # 最近一次自动复位的提示
var resets := {}             # 原因 -> 次数（测试看）

func reset() -> void:
	rejoin_t = 0.0
	out_t = 0.0
	out_m = 0.0
	out_active = false
	track_countdown = false
	sink_t = 0.0

func clear_return_point() -> void:
	reset()
	return_s = -1.0
	return_ground = Vector3.INF
	road_center = Vector3.INF
	history.clear()

func record_road(s: float, center: Vector3, length: float) -> void:
	var gap := absf(s - return_s)
	if return_s >= 0 and minf(gap, length - gap) > 35.0:
		history.clear()
	return_s = s
	road_center = center
	if not history.is_empty():
		var last := history.back() as Vector4
		if center.distance_squared_to(Vector3(last.x, last.y, last.z)) < 36.0:
			return
	if history.size() >= 16:
		history.pop_front()
	history.append(Vector4(center.x, center.y, center.z, s))

static func _clear_of_cars(point: Vector3, occupied: Array[Vector3]) -> bool:
	for other in occupied:
		var diff := point - other
		if absf(diff.y) < 3.0 and Vector2(diff.x, diff.z).length_squared() < 5.5 * 5.5:
			return false
	return true

func safe_road(occupied: Array[Vector3]) -> float:
	if _clear_of_cars(road_center, occupied):
		return return_s
	for i in range(history.size() - 1, -1, -1):
		var p := history[i]
		if _clear_of_cars(Vector3(p.x, p.y, p.z), occupied):
			return p.w
	return return_s

# 出界倒计时还剩几秒（不在区域外返回 -1）
func out_left() -> float:
	return maxf(0.0, out_duration - out_t) if out_active else -1.0

func tick(dt: float, car: Car, w: World, boundary_lock := false, free_map := false, limit_seconds := LOCK_OUT_S) -> String:
	var cp: Checkpoints = w.track.cp if (w != null and w.track != null) else null
	if cp == null:
		car.in_water = false
		clear_return_point()
		return ""
	if not boundary_lock and (return_s >= 0 or return_ground.is_finite()):
		clear_return_point()
	var p := car.global_position
	var dry := cp.in_dry(p)
	# 水面支撑（道具全地形、随机效果小黄鸭，规格14 §8.2 38、§8.7 87）开着：浮在水面上，不算水的阻力、不会被水复位；结束时在水里照常判
	var wet := cp.has_water and not dry and not (car.water_top_it > 0.0 or car.water_top_cx > 0.0)
	car.in_water = wet and p.y < cp.water_y
	if wet and p.y < cp.water_y - SINK_M:
		sink_t += dt
	else:
		sink_t = 0.0
	if p.y < cp.floor_y:
		return "fall"
	if not dry and w.has_method("terrain_height"):
		var th: float = w.call("terrain_height", p.x, p.z)
		if is_finite(th) and p.y < th - BELOW_M:
			return "fall"
	if sink_t >= SINK_S:
		return "water"
	out_m = cp.out_m(p)
	var off_track := false
	if boundary_lock and not car.it_zip:
		var safe_ground := out_m <= 0.0 and not car.in_water and car.grounded >= 2 and car.global_basis.y.y > 0.5
		if free_map:
			if safe_ground:
				return_ground = p + Vector3.UP * 0.2
				return_heading = car.heading()
		else:
			var tr := w.track
			tr.query(p, car.hint)
			var width := RaceGates.NEAR_ROAD_M if car.road_wheels >= 2 else RaceGates.NEAR_M
			var wrong_level := p.y < tr.q_y - 3.0 or (car.grounded >= 2 and p.y > tr.q_y + 3.0)
			off_track = wrong_level or tr.q_dist > width or (car.road_wheels == 0 and car.off_wheels >= 2)
			var jump := return_s >= 0 and absf(tr.ds(tr.q_s, return_s)) > 35.0
			var on_road := not off_track and safe_ground and car.road_wheels >= 2
			rejoin_t = rejoin_t + dt if jump and on_road else 0.0
			if jump and rejoin_t < 0.75:
				off_track = true
			if not off_track and on_road:
				record_road(tr.q_s, tr.point(tr.q_s, 0), tr.length)
	if not boundary_lock and out_m > cp.hard_m:
		return "hard"
	out_active = out_m > 0.0 or off_track
	track_countdown = out_active and boundary_lock and not free_map
	if out_active:
		out_duration = limit_seconds if boundary_lock else OUT_S
		out_t += dt
		if out_t >= out_duration:
			return "out"
	else:
		out_t = 0.0
	return ""

# 复位做完了（main._auto_reset）：计时清零、记下提示
func done(why: String) -> void:
	var was_off_track := track_countdown
	reset()
	resets[why] = int(resets.get(why, 0)) + 1
	match why:
		"water":
			note = "落水，已复位"
		"fall":
			note = "掉出地图，已复位"
		_:
			note = "偏离赛道，已复位" if was_off_track else "离开比赛区域，已复位"
