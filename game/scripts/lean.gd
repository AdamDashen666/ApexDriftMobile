class_name BodyLean
extends RefCounted
# 规格15 R9 车身侧倾 / 俯仰（纯视觉，同 UE 的 ApexDriftVehiclePawnLean.cpp、ApexGfx.h 的 FLean）：
# 目标角 = 加速度（g）× 每 g 多少度（夹在最大角以内），二阶弹簧阻尼去追（1.6 Hz、阻尼比 0.55，按 1/240 秒小步算，帧率高低结果一样）。
# 侧倾绕外侧车轮 0.75 倍半轮距的接地点转（车身不往外侧轮子里沉，内侧抬起来）；俯仰抬头绕后轴附近、点头绕前轴附近。
# car.gd（本地车）和 puppet.gd（联机傀儡车）各一个。Gfx.real = false（v2.14 对照）时不用，走原来的简单侧倾

const ROLL_PER_G := 3.0     # 度 / g
const PITCH_PER_G := 1.6
const MAX_ROLL := 3.5       # 度
const MAX_PITCH := 1.8
const HZ := 1.6
const DAMP := 0.55
const PIVOT := 0.75
const SUB := 1.0 / 240.0

var rx := 0.0     # 侧倾（弧度，绕车头方向 +x 转；右转时车身往左倒 = 负）
var rz := 0.0     # 俯仰（弧度，绕右侧 +z 转；加速抬头 = 正）
var _vx := 0.0
var _vz := 0.0
var _acc := 0.0   # 还没算的小步时间

func reset() -> void:
	rx = 0.0
	rz = 0.0
	_vx = 0.0
	_vz = 0.0
	_acc = 0.0

# ax 纵向加速度（m/s²，往前为正）、ay 横向加速度（往右为正）
func step(ax: float, ay: float, dt: float) -> void:
	var tx := deg_to_rad(-clampf(ay / 9.81 * ROLL_PER_G, -MAX_ROLL, MAX_ROLL))
	var tz := deg_to_rad(clampf(ax / 9.81 * PITCH_PER_G, -MAX_PITCH, MAX_PITCH))
	var w := TAU * HZ
	_acc = minf(_acc + maxf(dt, 0.0), 0.1)
	while _acc >= SUB:
		_acc -= SUB
		_vx += (w * w * (tx - rx) - 2.0 * DAMP * w * _vx) * SUB
		rx += _vx * SUB
		_vz += (w * w * (tz - rz) - 2.0 * DAMP * w * _vz) * SUB
		rz += _vz * SUB

# 车身网格的局部变换（父节点是车的外观根：车头 +x、右 +z、上 +y，原点在车底中心）；lift = 只抬车身的高度（大脚怪）
func xform(front_x: float, rear_x: float, half_track: float, lift: float) -> Transform3D:
	var b := Basis.from_euler(Vector3(rx, 0.0, rz))
	var mid := (front_x + rear_x) * 0.5
	var p := Vector3(lerpf(mid, rear_x if rz > 0.0 else front_x, PIVOT), 0.0, signf(rx) * half_track * PIVOT)
	return Transform3D(b, p - b * p + Vector3(0.0, lift, 0.0))
