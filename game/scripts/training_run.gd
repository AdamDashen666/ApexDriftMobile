extends RefCounted

# 湖畔游乐场的直线实测。速度用 km/h，时间用秒，距离用米。
const TARGET := 100.0
const STOP := 0.5
enum { WAIT, READY, ACCEL, BRAKE }

var active := false
var slot := 0
var phase := WAIT
var elapsed := 0.0
var distance := 0.0
var last_accel := 0.0
var last_brake := 0.0
var best := Vector2.ZERO
var changed := false
var _previous := 0.0
var _position := Vector2.ZERO
var _has_sample := false
var _resets := 0
var _model := ""
var _assist := 0
var _manual := false

func begin(car: Car) -> void:
	clear()
	active = true
	_model = car.info.id
	_assist = car.assist
	_manual = car.manual
	_resets = car.teleports
	slot = Save.tuning_slot(_model)
	best = Save.training_for(car.info, slot, _assist, _manual)

func clear() -> void:
	active = false
	cancel()
	last_accel = 0.0
	last_brake = 0.0
	best = Vector2.ZERO
	changed = false

func cancel() -> void:
	phase = WAIT
	elapsed = 0.0
	distance = 0.0
	_has_sample = false

func tick(dt: float, car: Car) -> void:
	if not active:
		return
	if _model != car.info.id or _assist != car.assist or _manual != car.manual or slot != Save.tuning_slot(_model):
		var pending := changed
		begin(car)
		changed = pending
	if _resets != car.teleports:
		_resets = car.teleports
		cancel()
		return
	var v := car.linear_velocity
	var speed := Vector2(v.x, v.z).length() * 3.6
	var forward := v.dot(car.global_basis.x)
	if forward < 0.0:
		speed = -speed
	var clean := car.grounded >= 2 and car.ground_up.y > 0.996 and not car.in_hand and not car.in_water \
		and not car.drift_on and car.boost_t <= 0.0 and car.stun_t <= 0.0 and car.wall_touch_t <= 0.0 \
		and (absf(speed) < 6.0 or forward * 3.6 >= speed * 0.98)
	var position := Vector2(car.global_position.x, car.global_position.z)
	var travel := _position.distance_to(position) if _has_sample else 0.0
	_position = position
	if sample(dt, speed, car.in_throttle, car.in_brake, clean, travel):
		Save.set_training(car.info, slot, _assist, _manual, best)
		changed = true

func sample(dt: float, kmh: float, throttle: float, brake: float, clean: bool, meters := -1.0) -> bool:
	# 碰墙、腾空、回退和大幅跳帧均不能把一次测试变成漂亮的假成绩。
	if not clean or not is_finite(kmh) or dt <= 0.0 or dt > 0.2 \
			or (_has_sample and absf(kmh - _previous) > 108.0 * dt + 2.0):
		cancel()
		return false
	var prev := _previous
	var paired := _has_sample
	_previous = kmh
	_has_sample = true
	if phase == READY and kmh > 0.02 and kmh > prev and throttle > 0.05 and brake < 0.1:
		phase = ACCEL
		# 起步帧可能已经有一小段速度，按前后两个样本推回零点。
		elapsed = dt * clampf(prev / (kmh - prev), 0.0, 1.0)
	if phase == ACCEL:
		if brake >= 0.1 or kmh <= 0.0 or elapsed >= 30.0:
			phase = WAIT
		elif kmh >= TARGET:
			phase = WAIT
			last_accel = elapsed + dt * inverse_lerp(prev, kmh, TARGET)
			if best.x <= 0.0 or last_accel < best.x:
				best.x = last_accel
				return true
		else:
			elapsed += dt
	# 踩刹车后向下越过 100 才量距离；只累加 100 至停车之间的分段。
	if brake >= 0.1 and throttle < 0.1 and paired and prev >= TARGET and kmh < TARGET:
		phase = BRAKE
		distance = 0.0
	if phase == BRAKE:
		if brake < 0.1 or throttle >= 0.1 or kmh > prev + 0.5 or distance > 200.0:
			phase = WAIT
		else:
			var start := minf(prev, TARGET)
			var end := maxf(0.0, kmh)
			var portion := (start - end) / (prev - kmh) if prev > kmh else 1.0
			# 优先使用实际水平位移，首帧只取过百后的那部分。切入倒挡时按速度插值到零。
			if meters >= 0.0 and kmh >= 0.0:
				distance += meters * portion * (start + end) / (prev + kmh)
			else:
				distance += (start + end) * dt * portion / 7.2
			if kmh <= STOP:
				phase = READY if absf(kmh) <= STOP else WAIT
				last_brake = distance
				if best.y <= 0.0 or last_brake < best.y:
					best.y = last_brake
					return true
	if phase == WAIT or phase == READY:
		phase = READY if absf(kmh) <= STOP else WAIT
	return false

func hint() -> String:
	if phase == ACCEL:
		return "加速中"
	if phase == BRAKE:
		return "保持制动"
	if _has_sample and _previous >= TARGET:
		return "现在可以刹停"
	if phase == READY:
		return "踩油门起步"
	return "平地静止起步"
