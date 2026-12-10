class_name RaceArea
extends RefCounted
# 出界、落水、掉落（规格14 §1.7，所有模式都判；数据在 Track.cp：area / hard_m / water_z / floor_z / dry）。
# main 每个 PLAY 物理帧调 tick()，返回要复位的原因（"" = 不用）：
#   "out" 在比赛区域外满 5 秒、"hard" 越出区域超过 hard_m、"water" 车中心比水面低 0.5 m 以上连续 1 秒、"fall" 低于 floor_z 或低于脚下地形 5 m 以上。
# 车中心在水面以下时设 car.in_water（车自己加水的阻力）。在干区（dry）里不判落水、不判“低于脚下地形”（floor_z 照判）。
# 脚下地形高度的接口：World.terrain_height(x, z) -> float（Godot 坐标，返回那里地形的 y；没有数据返回 NAN）。World 没有这个方法时只看 floor_z。
# HUD 读 out_left()（出界倒计时）；复位后的提示 note（main 弹 callout）。

const OUT_S := 5.0
const SINK_M := 0.5
const SINK_S := 1.0
const BELOW_M := 5.0

var out_t := 0.0             # 在区域外多久了
var out_m := 0.0             # 越出区域多少米（在区域里 0）
var sink_t := 0.0            # 车中心比水面低 0.5 m 以上连续多久
var note := ""               # 最近一次自动复位的提示
var resets := {}             # 原因 -> 次数（测试看）

func reset() -> void:
	out_t = 0.0
	out_m = 0.0
	sink_t = 0.0

# 出界倒计时还剩几秒（不在区域外返回 -1）
func out_left() -> float:
	return maxf(0.0, OUT_S - out_t) if out_m > 0.0 else -1.0

func tick(dt: float, car: Car, w: World, boundary_lock := false) -> String:
	var cp: Checkpoints = w.track.cp if (w != null and w.track != null) else null
	if cp == null:
		car.in_water = false
		out_m = 0.0
		return ""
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
	if out_m > (0.0 if boundary_lock else cp.hard_m):
		return "hard"
	if out_m > 0.0:
		out_t += dt
		if out_t >= OUT_S:
			return "out"
	else:
		out_t = 0.0
	return ""

# 复位做完了（main._auto_reset）：计时清零、记下提示
func done(why: String) -> void:
	reset()
	resets[why] = int(resets.get(why, 0)) + 1
	match why:
		"water":
			note = "落水，已复位"
		"fall":
			note = "掉出地图，已复位"
		_:
			note = "离开比赛区域，已复位"
