class_name Car
extends RigidBody3D

const CarTune = preload("res://scripts/car_tune.gd")
# 车辆：四点悬挂射线 + 自写的抓地/漂移/自由旋转控制（从 PC 版移植手感）
# 本地坐标：+X 前、+Y 上、+Z 右，原点在前后轴中点的地面

signal impact(strength: float, pos: Vector3, is_prop: bool)
signal spin_done()
signal wall_penalty(lost_kmh: float)     # 撞墙掉速（km/h），HUD 提示用
signal drift_boost(level: int)           # 漂移结束给的加速档位 1–3

const MASS := 1400.0
const K_SPRING := 46000.0
const C_DAMP := 4600.0
const RAY_TOP := 0.72
const RAY_DROOP := 0.20
const WHEELBASE := 2.8
const MAX_STEER := 0.60      # rad
# 拟真档自由滑动甩过 90° 后的回正 / 阻尼（Windows 版 ApexSim::Tune() 的 BackAlign / BackDamp；阻尼 2.2 时甩到 144° 松手会冲过 180° 转回朝前）
const SIM_BACK_ALIGN := 0.45
const SIM_BACK_DAMP := 6.0
# 墙摩擦（v2.12 §1，2026-12-02 审查后加）：每个物理步所有墙接触的法向速度变化之和 × 1.0，从水平切向速度里扣掉；
# 算作撞击的那一步不扣（撞击扣速已经算了这一下）。贴着外墙高速过弯每步的法向速度只有 v²·dt/R，到不了撞墙惩罚的 hit ≥ 1；
# 216 km/h 贴着半径 40 米的弯约 −90 m/s²，全油门贴墙只能稳在约 45–55 km/h。最初定 0.3，离线估算 216 km/h 冲进最急的弯贴墙反而更快，改成 1.0
const WALL_FRIC := 1.0
const MINE_YAW := 1.6        # 中震荡雷一次性给的横摆角速度（rad/s，方向随机，v2.12 §4）
const BODY_LOW := 0.41       # 车身碰撞盒底面在车体坐标 y = 0.31，往上 10 cm 以内的接触算“车底”（判墙用，见 _wall_kind）

# ---- 输入
var in_throttle := 0.0
var in_brake := 0.0
var in_steer := 0.0
var in_hand := false
var locked := true

# ---- 状态
var info: Dictionary = {}
var performance := CarTune.new()
var assist := 0              # 0 均衡 1 专业 2 拟真
var grounded := 0
var ground_up := Vector3.UP
var speed := 0.0             # m/s 水平
var kmh := 0.0
var beta := 0.0              # 速度方向相对车头（度，右正）
var slip_deg := 0.0          # 给计分和音效
var steer := 0.0
var steer_vis := 0.0
var drift_on := false
var drift_dir := 1.0
var drift_ang := 0.0
var drift_t := 0.0
var exit_t := 0.0
var power_t := 0.0
# 规格15 §6（参考 FH6，Windows 版 BrakeHoldT 那一组）：点刹 / 收油（重心前移）的时机——专业档点刹入弯、专业 / 拟真收油（或点刹）换向都看它
var _brake_hold := 0.0       # 这次刹车已经按了多久
var _tap_ago := 99.0         # 上一次点刹（按 0.04–0.4 秒就松开）松开到现在
var _tap_steer := 0.0        # 点刹松开那一刻方向打向哪边（0 = 没打）
var _shift_ago := 99.0       # 上一次收油 / 踩刹车结束到现在；正在收油 = 0
var _dend_ago := 99.0        # 上一段漂移结束到现在
var _last_dir := 0.0         # 上一段漂移的方向
var _drift_was := false
var _down_ago := 99.0        # 手动挡上一次高转速降挡到现在（FH6 的离合踢：转速一冲，后轮瞬间打滑）
var _sim_kick := 0.0         # 拟真档离合踢甩起来以后这段时间里不算收住（车头刚开始转，还没甩过正前方）
var path_rate := 0.0         # 度/秒，右正
var accel_f := 0.0
var sim_free := false
var sim_rate := 0.0
var sim_spin := 0.0
var sim_psi := 0.0
var sim_air := 0.0
var assist_t := 0.0
var reverse := false
var gear := 1
var rpm := 900.0
var shift_t := 0.0
# 手动挡（ui_parity A8，照 UE：自己升降挡；转速低没劲、顶到红线断油，不升挡车速就上不去）。只用这几个单独的变量，不改 info（Guard 有内存影子）
var manual := false
const GEAR_RATIOS := [0.0, 0.20, 0.34, 0.50, 0.68, 0.85, 1.04]   # 每挡红线时的车速 / 极速
const RPM_MAX := 7800.0
var air_t := 0.0
var flip_t := 0.0
var wheel_comp := PackedFloat32Array([0, 0, 0, 0])
var wheel_hit: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var wheel_on := PackedByteArray([0, 0, 0, 0])
var wheel_rot := PackedFloat32Array([0, 0])
var wheel_spin_f := 0.0
var wheel_spin_r := 0.0
var skid := 0.0
var boost := 0.0

var track: Track
# 虚拟护墙（_walls 按横偏夹车）：规格14 §1.1 起竞速图 wall_lat = 0、游乐场 bounds 为空，游戏里不再夹车。
# 只有测试会设 wall_lat > 0 = 测试自己立一道虚拟护墙（贴墙过弯、拿墙当刹车、撞墙惩罚）；撞墙结算（_wall_response / _wall_end）护栏、陡坡、障碍照样走
var wall_lat := 0.0          # 0 表示没有护墙
var free_roam := false
var bounds := Rect2()        # 自由场地能开到的范围（Godot x / z），空 = 不限
var hint := -1
# ---- 越野（规格14 §1.8）、落水（§1.7）
const OFF_GRIP := 0.72       # 越野车轮的抓地倍率默认值（每辆车可在 cars.json 给 off_grip）
const OFF_DRAG := 1.6        # 越野阻力倍率默认值（cars.json 的 off_drag）
# “这辆车自己当前车速下的风阻”：移动版给油时的加速曲线（accel_at）里没有单独的风阻项，按 极速时 2.9 × 加速倍率 m/s²、随车速平方算。
# 默认 0.72 / 1.6 时平地草上的极速是路面的 72% 左右（各车 71.5%–73.5%，规格14 §1.8 要 70%–75%）
const AERO_TOP := 2.9
var road_wheels := 0         # 这一步压在路面上的车轮数（碰撞形状 / 碰撞体带 road 元数据：Road_、游乐场平台、Solid_）
var off_wheels := 0          # 这一步压在越野地面上的车轮数（地形、障碍……）
var offroad_t := 0.0         # 着地的车轮全在越野上（没有一个在路面上）持续多久（Score：超过 1 秒这串漂移结算）
var in_water := false        # main 每个物理帧设：车中心在水面以下（不在干区）→ 加水的阻力 3 + 0.02·v² m/s²
var _surf_grip := 1.0        # 这一步的抓地倍率：着地车轮的平均（路面 1、越野 off_grip）
var _wheel_road := PackedByteArray([1, 1, 1, 1])
var _wheel_cid := PackedInt64Array([0, 0, 0, 0])    # 每个车轮上次射线碰到的碰撞体 / 形状（判路面的缓存）
var _wheel_sh := PackedInt32Array([-1, -1, -1, -1])
var wall_hit_cd := 0.0
var last_hit := 0.0

# ---- 撞墙惩罚 / 漂移加速 / 道具效果（2026-12，v2.12；和 Windows 版同一套数，见 agent.md“撞墙惩罚与漂移加速”）
var thr_eff := 0.0           # 本步实际用的油门（失速时打折）
var stun_t := 0.0            # 失速剩余：撞墙后油门只剩 30%，被道具打中时油门为 0
var stun_mul := 1.0
var wall_touch_t := 0.0      # 还贴着墙：擦墙持续减速 6 m/s²
var wall_scrub_cd := 0.0     # 一次撞击只扣一次速
var drift_charge := 0.0      # 这段漂移攒下的加速（秒）
var boost_t := 0.0           # 漂移加速剩余时间
var boost_a := 0.0           # 漂移加速 m/s²
var _sliding_prev := false
var spin_t := 0.0            # 道具打滑剩余时间
var spin_rate := 0.0         # 道具甩出的横摆（度/秒，右正），按 exp(-2.2t) 衰减
# 会出现在车辆记录效果位（第 59 字节）里的计时按真实时间（毫秒时钟）到期，不按物理步累计（v2.12 §4）：
# 手机切后台、来电、卡顿、低帧率时物理时间变慢，按物理步算效果位会比房主预期的久，正常玩家会被判违规
var hit_t: float:            # 被道具打中的效果还剩多久（fx bit2）
	get:
		return _left(_hit_end)
	set(v):
		_hit_end = _until(float(v))
var shield_t: float:         # 护盾剩余（fx bit1）
	get:
		return _left(_shield_end)
	set(v):
		_shield_end = _until(float(v))
var nitro_t: float:          # 氮气剩余（fx bit0）
	get:
		return _left(_nitro_end)
	set(v):
		_nitro_end = _until(float(v))
var _hit_end := 0
var _shield_end := 0
var _nitro_end := 0
var _hit_kind := ""          # 下一个物理步要施加的道具效果
var _hit_side := 1.0
var _mine_yaw := 0.0         # 中震荡雷：这一步末尾一次性加的横摆角速度（rad/s）
var _launch_cd := 0.0        # 撞击起飞的冷却
var _bump_s := 0.0           # 下一个物理步要处理的车车互撞强度（m/s）
var _bump_from := Vector3.ZERO
var launches := 0            # 起飞次数（测试统计；本机裁判看它变了就是“撞墙起飞”）
var teleports := 0           # teleport 次数：复位 / 摆车都走 teleport，本机裁判看它变了就“记下复位”（规格13 §3.1）
# 每步墙接触的累计（撞墙惩罚、墙摩擦按这一步所有墙接触加起来算，v2.12 §1）
var _w_dvn := 0.0            # 法向速度变化之和（m/s）
var _w_away := Vector3.ZERO  # 离墙方向（按冲量加权）
var _w_sp0 := 0.0            # 碰墙前的水平车速
var _w_new := false          # 这一步之前 0.12 秒内没有墙接触（这一步碰上就是新接触 = 撞击）
var wall_fric_sum := 0.0     # 墙摩擦累计扣掉的速度（m/s，测试看）
var wall_impacts := 0        # 算作撞击的次数（测试看）
var wall_steps := 0          # 有墙接触的物理步数（测试看）

# ---- 随机效果（chaos.gd，联机“随机效果模式”）。只用这些单独的倍率 / 开关：
# 不改 info（它就是 GameData.cars 里的字典，有内存影子校验），不改全局重力、Engine.time_scale
var cx_top := 1.0            # 最高速度倍率
var cx_acc := 1.0            # 驱动加速度倍率
var cx_steer := 1.0          # 转向速率倍率
var cx_grip_lat := 1.0       # 侧向抓地倍率（< 1 冰面：车头照常转，行进方向只跟上一部分 → 侧滑变大；> 1 转得更急）
var cx_grip_long := 1.0      # 驱动 / 刹车抓地倍率
var cx_dcharge := 1.0        # 漂移集气倍率
var cx_dpush := 1.0          # 漂移切向推力倍率
var cx_no_thr := false       # 熄火：油门无效
var cx_full_thr := false     # 油门卡死：油门始终 100%
var cx_no_brake := false     # 刹车失灵（含倒车）
var cx_swap := false         # 油门刹车互换
var cx_invert := false       # 方向反转
var cx_no_drift := false     # 漂移键无效、不能进漂移
var cx_wave := 0.0           # 醉驾：方向叠加正弦的幅度
var cx_wave_per := 1.7       # 醉驾：周期（秒）
var cx_wave_t := 0.0
var cx_frozen := false       # 冰冻：原地锁住、速度清零、输入无效
var cx_freeze_xf := Transform3D.IDENTITY
var cx_acc_v := Vector3.ZERO # 持续的额外加速度 m/s²（磁铁）
var cx_bleed := false        # 加速类效果刚结束：比极速快就收回来（见 _cx_bleed_step）
var cx_bleed_wait := 0.0     # 过这么久才开始收（弹射）
var look_scale := 1.0        # 外观缩放（巨无霸 / 迷你车：只缩外观，碰撞不变）
var paint_i := 0             # 当前漆色（彩虹车结束时还原）
var _cx_dv := Vector3.ZERO   # 下一个物理步加上的速度（弹起、冲击波、飞天、跳……）
var _cx_roll := 0.0          # 下一个物理步加上的横滚角速度（rad/s，绕车头轴）
var _cx_hmul := 1.0          # 下一个物理步水平速度乘的倍数（急刹、原地陀螺）
var _cx_fwd := 0.0           # 下一个物理步沿车头加的速度（弹射，m/s）
var _cx_fcap := 0.0          # 弹射后的水平车速上限（m/s）
var _cx_hold := 0.0          # 原地陀螺：spin_rate 不衰减的剩余时间
var cx_immune := false       # 随机效果 inferno：免疫一切“中招”，自己不消失（见 hit_guard）
var cx_ground_immune := false  # 随机效果 hover：只免疫地上的东西（油渍、雷、钉刺带、胶水、油田、地狱火的火）
# v2.13 随机效果 51–80（规格13 §2；chaos.gd / chaos_world.gd 设，chaos_clear 还原）
var cx_fence := 0.0          # 赛道收窄：激光栅栏离中线的横向距离（米，0 = 没有）。车中心从栏内往外越过栏线 = 撞墙（_fence）
var cx_fence_in := false     # 车中心在栏内（生效时已经在栏外的车不受罚，开回栏内以后才会被拦住）
var cx_fence_hits := 0       # 撞栏次数（画火花、测试看）
var cx_pinball := 0.0        # 弹球护墙：撞墙法向速度反弹 × 这个系数，不扣速、不失速、不起飞、没有贴墙摩擦（0 = 平时的撞墙）
var cx_bounces := 0          # 弹球反弹次数（画火花、测试看）
var cx_bounce_at := Vector3.ZERO
var cx_side := 0.0           # 全员横着走：强制漂移的目标侧滑角（度，0 = 没有）
var cx_side_range := 15.0    # 方向键在 ±range 度内调角度
var cx_side_kmh := 45.0      # 车速低于它（或离地）回到正常抓地
var cx_hold := 0             # UFO 绑架：2 = 往上升（cx_hold_v，绕竖直轴慢转 cx_hold_spin）、3 = 悬停；不受重力、不走悬挂和操控（0 = 平时）
var cx_hold_v := 0.0
var cx_hold_spin := 0.0
var cx_no_input := false     # 所有输入无效（UFO 全程）
var cx_hdecay := 0.0         # 水平速度按 exp(−k·t) 衰减（UFO 前 stop_s 秒），1/s
var cx_spin_add := 0.0       # 龙卷风：车身额外绕地面法线逆时针转（rad/s；直接转车身、不改角速度，车身稳定照常往回扶，所以是被卷得侧滑）
var cx_lift := 0.0           # 整个外观抬高（米；反重力悬浮），碰撞不变
var cx_body_lift := 0.0      # 只抬车身外观（米；大脚怪），碰撞不变
var cx_look_v := Vector3.ONE # 外观按轴缩放（纸片车：z = 横向 width），碰撞不变
var cx_wheel_k := 1.0        # 大脚怪：轮子外观放大倍数（轮心跟着抬高，轮底贴地）
var cx_wheel_flat := false   # 反重力悬浮：轮子横过来（像气垫）
var _cx_setv := Vector3.INF  # 下一个物理步把速度设成这个（INF = 不设）：加速带、跳台、人间大炮、跳伞、龙卷风卷起……（一次性的）
# 每帧都要改的（人间大炮 / 跳伞的制导）只改水平速度：随机效果在 _physics_process 里读到的速度还没算这一步的重力，
# 下一步整个设回去会把每一步的重力都抵掉（车一直往上飞、伞永远开不了）
var _cx_seth := Vector3.INF  # 下一个物理步把水平速度设成这个的 x、z（竖直照物理算；INF = 不设）
var cx_sink := 0.0           # 跳伞：下沉最快这么多 m/s（0 = 不限），在物理步里限
var _v_prev := Vector3.ZERO  # 上一个物理步交给物理引擎的速度（接触求解之前；弹球护墙按它算反弹）

# ---- 道具效果（v2.13，规格13 §1）。和随机效果一样只用单独的倍率变量，不改 info / Engine.time_scale；
# 会影响车辆记录效果位的计时一律按真实时间（毫秒时钟）到期（同 hit_t）
const GUARD_HIT := 0         # hit_guard 的结果：中招
const GUARD_SHIELD := 1      # 护盾挡下（护盾消失）
const GUARD_IMMUNE := 2      # 免疫（无敌星 / 幽灵道具 / inferno；hover 只免疫地上的东西），自己不消失
var last_guard := GUARD_HIT  # 最近一次 hit_guard 的结果（HUD 文字用）
var it_top := 1.0            # 道具的极速倍率（无敌星 × 1.15、钉刺带 / 万雷 × 0.7），每个物理步按计时重算
var it_acc := 1.0            # 道具的驱动加速度倍率
var it_look := Vector3.ONE   # 道具的外观缩放（铁砧压扁 y、万雷缩小），碰撞盒不变；_process 里平滑跟到目标
var mega_acc := 14.0         # 超级氮气：额外加速度 m/s²、最高到极速的倍数（use_mega 按表设）
var mega_cap := 1.25
var tow_v := Vector3.ZERO    # 牵引光束：这一步沿赛道切线的额外加速度（Items 每个物理帧设，结束清零）
var tow_cap := 1.2
var glue_in := false         # 车中心在胶水里（Items 每个物理帧设；第 59 字节 bit2）
var glue_cap := 13.0         # 胶水：水平车速上限 m/s
var mega_t: float:           # 超级氮气剩余（bit3）
	get:
		return _left(_mega_end)
	set(v):
		_mega_end = _until(float(v))
var tow_t: float:            # 牵引光束剩余（bit3）
	get:
		return _left(_tow_end)
	set(v):
		_tow_end = _until(float(v))
var star_t: float:           # 无敌星剩余（bit4）
	get:
		return _left(_star_end)
	set(v):
		_star_end = _until(float(v))
var ghost_t: float:          # 幽灵道具剩余（bit5；不用第 1 字节的联机幽灵位）
	get:
		return _left(_ghost_end)
	set(v):
		_ghost_end = _until(float(v))
var spike_t: float:          # 钉刺带爆胎剩余（极速 / 加速打折、方向盘抖）
	get:
		return _left(_spike_end)
	set(v):
		_spike_end = _until(float(v))
var thunder_t: float:        # 万雷：缩小、极速 / 加速打折剩余
	get:
		return _left(_thunder_end)
	set(v):
		_thunder_end = _until(float(v))
var emp_t: float:            # 电磁脉冲断电剩余（不能给油、车灯灭）
	get:
		return _left(_emp_end)
	set(v):
		_emp_end = _until(float(v))
var ice_t: float:            # 冰冻弹剩余（0.2 秒减到 0 + 锁住）
	get:
		return _left(_ice_end)
	set(v):
		_ice_end = _until(float(v))
var glue_t: float:           # 胶水：离开后还压着车速的剩余（linger）
	get:
		return _left(_glue_end)
	set(v):
		_glue_end = _until(float(v))
var squash_t: float:         # 铁砧压扁的剩余（只是外观）
	get:
		return _left(_squash_end)
	set(v):
		_squash_end = _until(float(v))
var _mega_end := 0
var _tow_end := 0
var _star_end := 0
var _ghost_end := 0
var _spike_end := 0
var _thunder_end := 0
var _emp_end := 0
var _ice_end := 0
var _glue_end := 0
var _squash_end := 0
var _star_top := 1.0
var _star_acc := 1.0
var _spk_top := 1.0
var _spk_acc := 1.0
var _shake_amp := 0.0        # 钉刺带：方向盘抖的幅度 rad/s
var _shake_ph := 0.0
var _shake_prev := 0.0
var _thn_top := 1.0
var _thn_acc := 1.0
var _thn_shrink := 1.0
var _squash_k := 1.0
var _boost_was := false      # 上一步还有超级氮气 / 牵引 / 无敌星（结束时比极速快就收回来，同随机效果的加速类）
var _st_on := false          # 排队的“中招”（strike），下一个物理步一次性施加
var _st_k := 1.0
var _st_vy := 0.0
var _st_yaw := 0.0
var _st_nt := 0.0
var _st_side := Vector3.ZERO
var _hit_air := -1.0         # 被抛起来以后（≥ 0）：落地 0.5 秒后 bit2 才灭（房主那边这段不查加速）
var _spring_vy := 0.0        # 弹簧跳：下一个物理步竖直速度至少这么多
var _bar_hit := 0.0          # 撞上路障墙：下一个物理步按撞墙公式算（hit m/s）
var _bar_away := Vector3.ZERO
var _ice_ramp := 0.0         # 冰冻弹：水平速度降到 0 还剩多久（物理时间）
var _ice_lock := false       # 冰冻弹：锁住中
var _ice_xf := Transform3D.IDENTITY
var _alpha_cx := 0.0         # 半透明：随机效果的和道具（幽灵）的取大的
var _alpha_it := 0.0
var _look_cur := Vector3.ONE
var _st_ysign := 0.0         # 排队的中招的横摆方向（0 = 随机；拳击手套“往离开的方向转”）
# ---- v2.14 道具（规格14 §8.2，items214.gd 设）：同样只用单独的变量，计时按真实时间（毫秒时钟）
var bag_t: float:            # 安全气囊剩余：撞墙 / 护栏 / 障碍不扣速、不失速、不起飞，法向按 bag_rest 弹开、切向扣 bag_fric × 法向变化
	get:
		return _left(_bag_end)
	set(v):
		_bag_end = _until(float(v))
var iframe_t: float:         # 侧闪的无敌（hit_guard 免疫一切中招；风、重力、环境照常）
	get:
		return _left(_iframe_end)
	set(v):
		_iframe_end = _until(float(v))
var _bag_end := 0
var _iframe_end := 0
var bag_rest := 0.35
var bag_fric := 0.3
var bag_hits := 0            # 气囊弹开的次数（画“噗”、测试看）
var it_acc_v := Vector3.ZERO # 道具的持续水平加速度 m/s²（鱼叉拽、大风扇）：Items214 每个物理帧设，物理步末尾加上
var it_steer_lock := false   # 遥控器：自己的方向输入整个不用、手刹不能起漂（步末还原），横摆跟 it_yaw_deg
var it_yaw_deg := 0.0        # 遥控器：横摆角速度目标（度/秒，右正）
# ---- v2.14 B 段（规格14 §8.2 36–38、§8.7 82 / 87；Items214B / Chaos214B 设）
var it_auto := 0             # 自动开的道具：1 子弹头、2 滑索（倾斜世界 / 尾流 / 风扇 / 碰碰车 / 海啸 / 静电都不作用到本车）
var it_lock_v := 0.0         # 子弹头：> 0 时水平车速锁在这个值、方向 it_lock_dir（步末直接锁过去），不读输入
var it_lock_dir := Vector3.RIGHT
var it_zip := false          # 滑索：挂在钢索上（_zip_step：不走悬挂和操控、不受重力，速度 it_zip_v）；中招就脱钩
var it_zip_v := Vector3.ZERO
var it_zip_roll := 0.0
var it_zip_pitch := 0.0
var it_zip_yaw := 0.0
var at_on := false           # 全地形：四个轮子都按路面算，越野地面上抓地 × at_grip
var at_grip := 1.1
var it_wheel_k := 1.0        # 全地形：轮子外观再放大（乘在 cx_wheel_k 上）
var water_top_it := 0.0      # 水面支撑（> 0 = 开，值 = 水上的极速倍率）：道具全地形
var water_top_cx := 0.0      # 同上：随机效果小黄鸭（chaos_clear 清）
var water_wheels := 0        # 这一步压在水面上的车轮数（水面支撑开着时；按路面算）
var lava_wheels := 0         # 这一步压在越野地面（不在水下）上的车轮数（地板是岩浆看它）
var _water_k := 1.0          # 水上的极速倍率（按压在水面上的车轮平均），乘进 it_top
var _pending_w := Vector3.ZERO
var _tree_k := 1.0           # 规格15 §5 撞断树（tree_break.gd → tree_hit）：下一个物理步开头水平车速乘它、横摆角速度加 _tree_w
var _tree_w := 0.0

# ---- 自动漂移
var auto: AutoRun = null

# ---- 插值
var _prev := Transform3D.IDENTITY
var _cur := Transform3D.IDENTITY
var _teleport := false
var _pending_xf := Transform3D.IDENTITY
var _pending := false
var _pending_vel := Vector3.ZERO

# ---- 外观
var vis: Node3D
var body_mesh: MeshInstance3D
var lean := BodyLean.new()    # v2.15 R9 车身侧倾 / 俯仰（lean.gd）
var wheels: Array[Node3D] = []
var wheel_pivots: Array[Node3D] = []
var mats: Dictionary = {}
var blob: Contact
var reflection_world: World
# 对手单独用第二个可见层，跟车时限制车身受光，不影响前方路面和护栏。
const PEER_LAYER := 1 << 1
var head_l: SpotLight3D
var peer_light: SpotLight3D
var _rp := PhysicsRayQueryParameters3D.new()
var _wl: Array[Vector3] = [Vector3(1.45, 0, -0.8), Vector3(1.45, 0, 0.8), Vector3(-1.45, 0, -0.8), Vector3(-1.45, 0, 0.8)]

func _init() -> void:
	mass = MASS
	can_sleep = false
	continuous_cd = true
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp = 0.0
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, 0.30, 0)
	inertia = Vector3(1000, 2600, 2500)
	collision_layer = 4
	collision_mask = 1 | 2
	contact_monitor = true
	max_contacts_reported = 6
	var pm := PhysicsMaterial.new()
	pm.friction = 0.05
	pm.bounce = 0.0
	physics_material_override = pm
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new()
	bx.size = Vector3(4.1, 0.62, 1.78)
	cs.shape = bx
	cs.position = Vector3(0, 0.62, 0)
	add_child(cs)
	_rp.collision_mask = 1
	_rp.hit_from_inside = false

func _ready() -> void:
	vis = Node3D.new()
	vis.top_level = true
	add_child(vis)
	_cur = global_transform
	_prev = _cur

# 真实时间计时（毫秒时钟）：到期时刻 / 剩余秒
static func _until(sec: float) -> int:
	return Time.get_ticks_msec() + int(maxf(sec, 0.0) * 1000.0)

static func _left(end_ms: int) -> float:
	return maxf(0.0, float(end_ms - Time.get_ticks_msec()) * 0.001)

# ------------------------------------------------------------------ 外观
var room_gravity := 1.0

# 四个受力方向单独累计，车轮、碰撞盒和轮胎抓地仍取物理车身。
const FX_COLLISION := 64   # 独立的观战与回放提示，有效期 0.65 秒
const FX_TOW := 128        # 观战中途加入时，首个车帧就能区分牵引和超级氮气
var _crush := Vector4.ZERO
var _crush_shift := Vector3.ZERO
var _last_body_hit := -10.0

func record_impact(at: Vector3, speed_ms: float) -> void:
	var now := Net.now()
	if locked or speed_ms < 4.5 or now - _last_body_hit < 0.25 or body_mesh == null:
		return
	_last_body_hit = now
	var point := to_local(at)
	var side := (0 if point.x > 0 else 1) if absf(point.x) > 2.0 * absf(point.z) else (2 if point.z > 0 else 3)
	_crush[side] = minf(0.028, _crush[side] + 0.002 * (speed_ms - 2.0))
	_crush_shift = Vector3(_crush.y - _crush.x, 0, _crush.w - _crush.z) * body_mesh.get_aabb().size * 0.5

func repair_body() -> void:
	if _crush != Vector4.ZERO and is_instance_valid(body_mesh):
		body_mesh.scale = Vector3.ONE
		body_mesh.position = Vector3(0, cx_body_lift + kit_lift, 0)
	_crush = Vector4.ZERO
	_crush_shift = Vector3.ZERO
	_last_body_hit = -10.0

const KIT_LABELS := ["轮毂", "尾翼", "车高", "氮气", "胎烟"]
const KIT_OPTIONS := [["原厂", "钛银", "古铜", "曜黑"], ["原厂", "双层短翼", "赛道翼", "宽体翼"], ["原厂", "降低 2 cm", "升高 3 cm", "升高 6 cm"], ["冰蓝", "橙红", "薄荷", "紫罗兰"], ["原厂", "橙红", "薄荷", "紫罗兰"]]
const KIT_COLORS := [Color.WHITE, Color(1, 0.24, 0.08), Color(0.15, 1, 0.68), Color(0.68, 0.22, 1)]
const KIT_LIFT := [0.0, -0.02, 0.03, 0.06]
var kit := 0
var kit_lift := 0.0

static func style_body(body: MeshInstance3D, car_id: String, materials: Dictionary, code: int) -> void:
	var rim := code & 3
	var stock: Color = materials.Rim.get_meta(&"stock_color", Color(0.16, 0.165, 0.175))
	materials.Rim.albedo_color = [stock, Color(0.84, 0.86, 0.9), Color(0.75, 0.44, 0.19), Color(0.045, 0.045, 0.05)][rim]
	for key in ["Tex_wheels", "Tex_wheel"]:
		if materials.has(key):
			materials[key].albedo_color = Color.WHITE if rim == 0 else materials.Rim.albedo_color
	style_wing(body, car_id, code, materials)

# 每种车型首次使用改装翼时读取三款网格。车漆和透明度由各辆车单独覆盖。
static var _wings := {}

static func _read_parts(path: String) -> Dictionary:
	var scene := load(path) as PackedScene
	var parts := {}
	if scene != null:
		var root := scene.instantiate()
		for part in root.find_children("*", "MeshInstance3D", true, false):
			parts[String(part.name)] = part.mesh
		root.free()
	return parts

static func style_wing(body: MeshInstance3D, car_id: String, code: int, materials: Dictionary) -> void:
	var wing := (code >> 2) & 3
	var stock := body.get_node_or_null("GTWing") as MeshInstance3D
	var aero := body.get_node_or_null("Aero") as MeshInstance3D
	var selected: Mesh
	if wing > 0:
		if not _wings.has(car_id):
			_wings[car_id] = _read_parts("res://assets/cars/aero/%s.glb" % car_id)
		selected = _wings[car_id].get("Wing%d" % wing)
	if stock != null:
		stock.visible = selected == null
	if selected == null:
		if aero != null:
			body.remove_child(aero)
			aero.queue_free()
		return
	if aero == null:
		aero = MeshInstance3D.new()
		aero.name = "Aero"
		body.add_child(aero)
	aero.mesh = selected
	apply_mats(aero, materials)

func apply_kit(code: int) -> void:
	kit = clampi(code, 0, 1023)
	kit_lift = KIT_LIFT[(kit >> 4) & 3]
	style_body(body_mesh, info.id, mats, kit)
	if _alpha_cx > 0.0 or _alpha_it > 0.0:
		_alpha_apply()

# 本车和附近的联机车辆共用一个平面网格。每辆车独立传入车漆、灯光和图集行号。
class Contact extends MeshInstance3D:
	static var plane: PlaneMesh
	var mat: ShaderMaterial
	var shine := Vector3.ZERO

	func _init() -> void:
		if plane == null:
			plane = PlaneMesh.new()
			plane.size = Vector2(5.6, 3.1)
		mesh = plane
		mat = Mats.make("blob", Mats.CONTACT, {
			"masks": Mats.tex("car_reflections.png"), "detail": Mats.tex("asphalt_n.png"),
		})
		material_override = mat
		extra_cull_margin = 5.0
		cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		top_level = true
		visible = false

	func configure(index: int, color: Color) -> void:
		var data: Dictionary = GameData.cars[index]
		var front: Array = data.wheels[0]
		var rear: Array = data.wheels[2]
		mat.set_shader_parameter("axles", Vector4(absf(front[0]), absf(front[2]), absf(rear[0]), absf(rear[2])))
		mat.set_shader_parameter("bounds", Vector4(data.head[0], data.tail[0], data.width * 0.47, index))
		mat.set_shader_parameter("paint", color)

	func place(origin: Vector3, up: Vector3, forward: Vector3, size: Vector3, wet: float, lights: Dictionary) -> void:
		var side := forward.cross(up)
		visible = side.length_squared() > 0.001
		if not visible:
			return
		side = side.normalized()
		var surface := Basis(up.cross(side), up, side)
		global_transform = Transform3D(surface * Basis.from_scale(size), origin + up * 0.03)
		var value := Vector3.ZERO
		if wet > 0.0:
			value = Vector3(wet, lights.Head.emission_energy_multiplier, lights.Tail.emission_energy_multiplier)
		if not value.is_equal_approx(shine):
			shine = value
			mat.set_shader_parameter("shine", shine)

func set_car(i: int, paint: int) -> void:
	repair_body()
	info = GameData.cars[i]
	performance = CarTune.new(info, Save.tune_for(info))
	paint_i = paint
	for c in vis.get_children():
		c.queue_free()
	wheels.clear()
	wheel_pivots.clear()
	mats = Mats.car_mats(paint, info["id"])
	var v := build_vis(vis, info, mats)
	body_mesh = v["body"]
	_cabin = null
	_lamp_glow = null
	set_details(_details_on)
	apply_kit(Save.kit_for(info.id))
	wheel_pivots.assign(v["pivots"])
	wheels.assign(v["wheels"])
	for w in 4:
		var pos: Vector3 = wheel_pivots[w].position
		_wl[w] = Vector3(pos.x, 0.0, pos.z)
	if blob == null:
		blob = Contact.new()
		add_child(blob)
	blob.configure(i, mats.Paint.albedo_color)
	blob.mat.set_shader_parameter("opacity", 1.0 - maxf(_alpha_cx, _alpha_it))
	if head_l == null:
		head_l = SpotLight3D.new()
		head_l.spot_range = 95.0
		head_l.spot_angle = 36.0
		head_l.spot_attenuation = 0.5
		head_l.light_energy = 16.0
		head_l.light_color = Color(0.94, 0.97, 1.0)
		head_l.shadow_enabled = false
		head_l.light_cull_mask &= ~PEER_LAYER
		head_l.visible = false
		peer_light = head_l.duplicate() as SpotLight3D
		peer_light.light_cull_mask = PEER_LAYER
		peer_light.light_energy = 3.1
		peer_light.light_specular = 0.15
		head_l.add_child(peer_light)
		head_l.top_level = true
		add_child(head_l)

# 本车的座舱和车灯光晕各用一个批次。对手、幽灵、回放复用基础车模。
static var _cabins := {}
static var _emitters := {}
var _cabin: MeshInstance3D
var _lamp_glow: MeshInstance3D
var _details_on := false

func _detail_mesh(part_name: String, mesh: Mesh, mat: Material) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.name = part_name
	part.mesh = mesh
	part.material_override = mat
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body_mesh.add_child(part)
	return part

func set_details(on: bool) -> void:
	if _details_on == on and (not on or _lamp_glow != null):
		return
	_details_on = on
	if body_mesh == null:
		return
	if on and _lamp_glow == null:
		if _emitters.is_empty():
			_emitters = _read_parts("res://assets/cars/details/lamps.glb")
			_cabins = _read_parts("res://assets/cars/details/cabins.glb")
		if _cabins.has(info.id):
			var interior := Mats.std(Color.WHITE, 0.0, 0.73, 0.14)
			interior.vertex_color_is_srgb = true
			interior.albedo_color = Color(1.5, 1.45, 1.45)
			interior.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
			interior.cull_mode = BaseMaterial3D.CULL_DISABLED
			mats.Cabin = interior
			_cabin = _detail_mesh("Cabin", _cabins[info.id], interior)
		if _emitters.has(info.id):
			var lamp := Mats.make("lamp_glow", Mats.LAMP_GLOW, {})
			lamp.render_priority = 2
			_lamp_glow = _detail_mesh("LampGlow", _emitters[info.id], lamp)
			_lamp_glow.extra_cull_margin = 0.24
	if _cabin != null:
		_cabin.visible = on
		mats.Glass = Mats.car_window(info.id, on)
		apply_mats(body_mesh, mats)
	if _alpha_cx > 0.0 or _alpha_it > 0.0:
		_alpha_apply()
	else:
		update_lamp_glow()

func update_lamp_glow() -> void:
	if _lamp_glow == null:
		return
	var tail: float = mats.Tail.emission_energy_multiplier
	var head: float = mats.Head.emission_energy_multiplier
	_lamp_glow.visible = _details_on and maxf(_alpha_cx, _alpha_it) == 0.0 and (tail > 1.29 or head > 0.81)
	if _lamp_glow.visible:
		var lamp := _lamp_glow.material_override as ShaderMaterial
		lamp.set_shader_parameter("lamps", Vector2(tail, head))

# 阴影通道只画烘好的车壳和共用的圆柱。尾翼仍用当前套件，随车身一起升降。
static var _shadow_bodies := {}
static var _shadow_tire: CylinderMesh

static func _shadow(parent: Node3D, mesh: Mesh) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	part.name = "Shadow"
	part.mesh = mesh
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	parent.add_child(part)
	return part

static func _tire_shadow(pivot: Node3D, radius: float, width: float) -> void:
	if _shadow_tire == null:
		_shadow_tire = CylinderMesh.new()
		_shadow_tire.top_radius = 1.0
		_shadow_tire.bottom_radius = 1.0
		_shadow_tire.height = 1.0
		_shadow_tire.radial_segments = 20
		_shadow_tire.rings = 0
	var tire := _shadow(pivot, _shadow_tire)
	tire.rotation.x = PI * 0.5
	tire.scale = Vector3(radius, width, radius)

# 计时幽灵和分身会关闭全部投影，建模时跳过投影专用网格，避免它们被切成可见。
static func build_vis(parent: Node3D, inf: Dictionary, m: Dictionary, shadows := true) -> Dictionary:
	var src := _read_parts("res://assets/cars/%s.glb" % inf["id"])
	var body := MeshInstance3D.new()
	body.mesh = src["Body"]
	apply_mats(body, m)
	parent.add_child(body)
	if shadows:
		if _shadow_bodies.is_empty():
			_shadow_bodies = _read_parts("res://assets/cars/shadows/bodies.glb")
		if _shadow_bodies.has(inf.id):
			body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_shadow(body, _shadow_bodies[inf.id])
	# 独立的原厂尾翼随车身升降、侧倾和淡出。其他车型可只提供车身。
	if src.has("GTWing"):
		var stock := MeshInstance3D.new()
		stock.name = "GTWing"
		stock.mesh = src["GTWing"]
		apply_mats(stock, m)
		body.add_child(stock)
	var pivots: Array[Node3D] = []
	var spins: Array[Node3D] = []
	var ws: Array = inf["wheels"]
	for w in 4:
		var pivot := Node3D.new()
		pivot.position = Vector3(ws[w][0], ws[w][1], ws[w][2])
		parent.add_child(pivot)
		var mi := MeshInstance3D.new()
		mi.mesh = src["WheelF"] if w < 2 else src["WheelR"]
		apply_mats(mi, m)
		# 模型外侧朝 +Z（右轮）；左轮绕 Y 转 180
		var spin := Node3D.new()
		pivot.add_child(spin)
		if w % 2 == 0:
			mi.rotation.y = PI
		spin.add_child(mi)
		if shadows:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_tire_shadow(pivot, inf.rf if w < 2 else inf.rr, inf.wf if w < 2 else inf.wr)
		# 卡钳随转向和悬挂运动，车轮的滚动单独作用在 spin 上。
		var clamp_name: String = ["CaliperF_L", "CaliperF_R", "CaliperR_L", "CaliperR_R"][w]
		if src.has(clamp_name):
			var caliper := MeshInstance3D.new()
			caliper.name = clamp_name
			caliper.mesh = src[clamp_name]
			caliper.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			apply_mats(caliper, m)
			pivot.add_child(caliper)
		pivots.append(pivot)
		spins.append(spin)
	return {"body": body, "pivots": pivots, "wheels": spins}

# 纯显示车辆按时间对应的滚动距离摆轮，暂停和跳至事件不会积累自转误差。
static func pose_playback_wheels(parts: Dictionary, info: Dictionary, travel: float, steer: float) -> void:
	var front := -travel / maxf(info.get("rf", 0.32), 0.1)
	var rear := -travel / maxf(info.get("rr", 0.34), 0.1)
	for i in 4:
		(parts.wheels[i] as Node3D).rotation.z = front if i < 2 else rear
		if i < 2:
			(parts.pivots[i] as Node3D).rotation.y = -steer

static func apply_mats(mi: MeshInstance3D, m: Dictionary) -> void:
	for s in mi.mesh.get_surface_count():
		var nm := ""
		var mt: Material = mi.mesh.surface_get_material(s)
		if mt:
			nm = mt.resource_name
		nm = nm.replace("X_", "")
		if nm.begins_with("Tex_"):
			nm = "Tex_" + nm.substr(4).to_lower()
		mi.set_surface_override_material(s, m[nm] if m.has(nm) else m["Dark"])

func _apply(mi: MeshInstance3D) -> void:
	for s in mi.mesh.get_surface_count():
		var nm := ""
		var m: Material = mi.mesh.surface_get_material(s)
		if m:
			nm = m.resource_name
		nm = nm.replace("X_", "")
		if nm.begins_with("Tex_"):
			nm = "Tex_" + nm.substr(4).to_lower()
		if mats.has(nm):
			mi.set_surface_override_material(s, mats[nm])
		else:
			mi.set_surface_override_material(s, mats["Dark"])

func set_paint(paint: int) -> void:
	paint_i = paint
	var nm := Mats.car_mats(paint, info["id"])
	for key in nm:
		if key != "Glass" and mats.has(key):
			var a: StandardMaterial3D = mats[key]
			var b: StandardMaterial3D = nm[key]
			a.albedo_color = b.albedo_color
			a.metallic = b.metallic
			a.roughness = b.roughness
	apply_kit(kit)
	_sync_reflection_paint()

# ------------------------------------------------------------------ 位置
func teleport(pos: Vector3, yaw: float, vel := Vector3.ZERO, w := Vector3.ZERO) -> void:
	var b := Basis(Vector3.UP, -yaw)     # 航向角：0 朝 +X，右转为正
	teleports += 1
	_pending_xf = Transform3D(b, pos)
	_pending_vel = vel
	_pending_w = w                       # 角速度（只有后悔药给，规格14 §8.2 33；其余 0）
	_pending = true
	cx_freeze_xf = _pending_xf           # 冰冻中被复位：锁在新位置
	_ice_xf = _pending_xf
	# 所有复位 / 放到起点 / 瞬移都走这里：失速、漂移攒的加速、墙接触状态一律清掉（车还没进场景树时也清）
	hint = -1
	reset_state()
	if not is_inside_tree():
		return
	global_transform = _pending_xf
	linear_velocity = vel
	angular_velocity = w
	_prev = _pending_xf
	_cur = _pending_xf

func reset_state() -> void:
	repair_body()
	lean.reset()
	drift_on = false
	sim_free = false
	sim_rate = 0.0
	sim_spin = 0.0
	path_rate = 0.0
	steer = 0.0
	accel_f = 0.0
	assist_t = 0.0
	air_t = 0.0
	flip_t = 0.0
	offroad_t = 0.0
	reverse = false
	gear = 1
	stun_t = 0.0
	stun_mul = 1.0
	wall_touch_t = 0.0
	wall_scrub_cd = 0.0
	wall_hit_cd = 0.0
	_launch_cd = 0.0
	_bump_s = 0.0
	drift_charge = 0.0
	boost_t = 0.0
	_sliding_prev = false
	spin_t = 0.0
	spin_rate = 0.0
	hit_t = 0.0
	nitro_t = 0.0
	_hit_kind = ""
	_mine_yaw = 0.0
	_cx_hold = 0.0
	_st_on = false
	_hit_air = -1.0
	_spring_vy = 0.0
	_bar_hit = 0.0
	_ice_ramp = 0.0
	_tree_k = 1.0
	_tree_w = 0.0
	_brake_hold = 0.0
	_tap_ago = 99.0
	_tap_steer = 0.0
	_shift_ago = 99.0
	_dend_ago = 99.0
	_last_dir = 0.0
	_drift_was = false
	_down_ago = 99.0
	_sim_kick = 0.0

# 联机道具：去掉身上所有效果（换局、回房间）
func clear_items() -> void:
	shield_t = 0.0
	nitro_t = 0.0
	hit_t = 0.0
	spin_t = 0.0
	_hit_kind = ""
	if stun_mul < 0.01:
		stun_t = 0.0
		stun_mul = 1.0
	mega_t = 0.0
	tow_t = 0.0
	star_t = 0.0
	ghost_t = 0.0
	spike_t = 0.0
	thunder_t = 0.0
	emp_t = 0.0
	ice_t = 0.0
	glue_t = 0.0
	squash_t = 0.0
	tow_v = Vector3.ZERO
	glue_in = false
	it_top = 1.0
	it_acc = 1.0
	it_look = Vector3.ONE
	_look_cur = Vector3.ONE
	_shake_amp = 0.0
	_st_on = false
	_hit_air = -1.0
	_spring_vy = 0.0
	_bar_hit = 0.0
	_ice_ramp = 0.0
	_ice_lock = false
	_boost_was = false
	it_alpha(0.0)
	bag_t = 0.0
	iframe_t = 0.0
	it_acc_v = Vector3.ZERO
	it_steer_lock = false
	it_yaw_deg = 0.0
	_st_ysign = 0.0
	it_auto = 0
	it_lock_v = 0.0
	it_zip = false
	it_zip_v = Vector3.ZERO
	at_on = false
	it_wheel_k = 1.0
	water_top_it = 0.0

# 清障波（规格14 §8.2 34）：清掉自己身上道具造成的负面——钉刺带、胶水（含 linger）、万雷缩小、铁砧压扁、电磁脉冲断电、
# 中招的不能给油 / bit2 计时。墨汁、烟幕、遥控、粘弹、鱼叉拽在 Items214 清；随机效果不清
func cleanse_bad() -> void:
	spike_t = 0.0
	_shake_amp = 0.0
	glue_t = 0.0
	thunder_t = 0.0
	squash_t = 0.0
	emp_t = 0.0
	hit_t = 0.0
	_hit_air = -1.0
	_st_on = false
	if stun_mul < 0.01:
		stun_t = 0.0
		stun_mul = 1.0

# 规格15 §5 撞断树（tree_break.gd；同 UE ApplyTreeHit）：树的碰撞体已经撤掉，物理不会撞上；这里只扣一点水平车速
# （frac × 车速，最多 max_kmh），偏心撞（side：树在车头右侧 > 0、左侧 < 0，−1…1）车头往树那边偏 yaw_kick × (0.4 + 0.6 × 粗细) rad/s。
# 下一个物理步开头施加；返回扣掉的 km/h
func tree_hit(frac: float, max_kmh: float, size_n: float, side: float, yaw_kick_r: float) -> float:
	var sp := Vector2(linear_velocity.x, linear_velocity.z).length() * _tree_k
	if sp < 1.0:
		return 0.0
	var dv := minf(sp * clampf(frac, 0.0, 0.5), max_kmh / 3.6)
	_tree_k *= (sp - dv) / sp
	_tree_w -= side * yaw_kick_r * (0.4 + 0.6 * size_n)
	return dv * 3.6

# 一次性横摆角速度 rad/s（Godot 绕 +Y，正 = 左转），下一个物理步末尾加上（碰碰车、静电这类不算中招的甩一下）
func yaw_kick(rate: float) -> void:
	_mine_yaw += rate

# 被道具打中（协议“道具 / 中招”）：side +1 往右甩、−1 往左。护盾挡掉（护盾消失）、免疫的都返回 false（原因在 last_guard）
func item_hit(kind: String, side: float) -> bool:
	if hit_guard(kind == "oil" or kind == "mine") != GUARD_HIT:
		return false
	_hit_kind = kind
	_hit_side = 1.0 if side >= 0.0 else -1.0
	return true

# 谁挡得住（规格13 §1.1）：无敌星、幽灵道具、随机效果 inferno 全免疫（自己不消失）；hover 只免疫地上的东西（ground）；
# 护盾（道具护盾、随机效果 shield_all）挡一次、挡下就消失。返回 GUARD_HIT / GUARD_SHIELD / GUARD_IMMUNE（也记在 last_guard）
func hit_guard(ground := false) -> int:
	if star_t > 0.0 or ghost_t > 0.0 or cx_immune or iframe_t > 0.0 or (ground and cx_ground_immune):
		last_guard = GUARD_IMMUNE
	elif shield_t > 0.0:
		shield_t = 0.0
		last_guard = GUARD_SHIELD
	else:
		last_guard = GUARD_HIT
	return last_guard

# 中招（规格13 §1.1，公用函数）：下一个物理步一次性施加——水平速度 × speed_mul、竖直速度设成至少 vy、
# 一次性横摆 ±yaw rad/s（方向随机）、no_throttle 秒不能给油；side = 额外加的水平速度（无敌星把人往外撞）。
# 同时 bit2 亮 max(no_throttle, 0.8) 秒；被抛起来的（vy > 0）落地后 0.5 秒才灭（房主那边这段不查加速）。
# yaw_sign：横摆方向（Godot 绕 +Y，正 = 左转；0 = 随机）。不查护盾 / 免疫：调用方先 hit_guard
func strike(speed_mul: float, vy: float, yaw: float, no_throttle: float, side := Vector3.ZERO, yaw_sign := 0.0) -> void:
	if _st_on:
		# 同一步挨了两下：合起来（速度取小的倍数、竖直取大的、失速取长的）
		_st_k = minf(_st_k, speed_mul)
		_st_vy = maxf(_st_vy, vy)
		_st_yaw = maxf(_st_yaw, yaw)
		_st_nt = maxf(_st_nt, no_throttle)
		_st_side += side
		if _st_ysign == 0.0:
			_st_ysign = signf(yaw_sign)
		return
	_st_on = true
	_st_k = speed_mul
	_st_vy = vy
	_st_yaw = yaw
	_st_nt = no_throttle
	_st_side = side
	_st_ysign = signf(yaw_sign)

# ---- 自己用的道具（Items.use 调，数值从 ItemTable 来）
func use_mega(sec: float, acc: float, cap: float) -> void:
	mega_t = sec
	mega_acc = acc
	mega_cap = cap

func use_spring(vy: float) -> void:
	_spring_vy = maxf(_spring_vy, vy)

func use_ghost(sec: float) -> void:
	ghost_t = sec

func use_star(sec: float, top: float, acc: float) -> void:
	star_t = sec
	_star_top = top
	_star_acc = acc

func use_tow(sec: float, cap: float) -> void:
	tow_t = sec
	tow_cap = cap

func tow_end() -> void:
	tow_t = 0.0
	tow_v = Vector3.ZERO

# ---- 被道具打中（各端只判自己的车；Items 先 hit_guard，再调这些）
# 钉刺带：车速 × k，接下来 sec 秒极速 × top、加速 × acc、方向盘抖 ±shake rad/s
func hit_spikes(k: float, sec: float, top: float, acc: float, shake: float) -> void:
	strike(k, 0.0, 0.0, 0.0)
	spike_t = sec
	_spk_top = top
	_spk_acc = acc
	_shake_amp = shake
	_shake_ph = randf()

# 路障墙：按撞墙公式（_wall_penalty），hit = 沿墙法线的车速 × hit_k；away = 从墙指向车（水平）
func hit_barrier(hit: float, away: Vector3) -> void:
	_bar_hit = maxf(_bar_hit, hit)
	_bar_away = away

# 冰冻弹：0.2 秒内水平速度降到 0，然后锁住 freeze 秒，期间所有输入无效
func hit_ice(freeze: float) -> void:
	ice_t = 0.2 + freeze
	_ice_ramp = 0.2
	_ice_lock = false
	hit_t = maxf(hit_t, 0.2 + freeze)
	drift_on = false
	sim_free = false

# 电磁脉冲：断电 sec 秒（不能给油，氮气 / 超级氮气 / 牵引 / 漂移加速立刻结束，车灯灭），车速 × k
func hit_emp(sec: float, k: float) -> void:
	strike(k, 0.0, 0.0, sec)
	emp_t = sec
	nitro_t = 0.0
	mega_t = 0.0
	tow_end()
	boost_t = 0.0
	drift_charge = 0.0

# 天降铁砧：车速 × k、nt 秒不能给油，外观压扁（高度 × squash）sec 秒
func hit_anvil(k: float, nt: float, squash: float, sec: float) -> void:
	strike(k, 0.0, 0.0, nt)
	squash_t = sec
	_squash_k = squash

# 万雷：车速 × k、nt 秒不能给油；之后 sec 秒外观 × shrink、极速 × top、加速 × acc
func hit_thunder(k: float, nt: float, sec: float, top: float, acc: float, shrink: float) -> void:
	strike(k, 0.0, 0.0, nt)
	thunder_t = sec
	_thn_top = top
	_thn_acc = acc
	_thn_shrink = shrink

# 车车互撞（傀儡碰撞盒 bumped 的强度 s，m/s；from = 对方的位置）：下一个物理步按规格 §3 起飞
func bump_launch(s: float, from: Vector3) -> void:
	if s >= 14.0 and s > _bump_s:
		_bump_s = s
		_bump_from = from

# 撞击起飞（v2.12 规格 §3）：竖直速度 + 往远离对方 / 墙那边倒的滚转（+ 抬头）。away = 从墙 / 对方指向本车的水平方向。
# 撞墙和车车互撞共用 0.25 秒冷却，只在自己着地（≥ 2 个轮子）时起飞，旋转轴 = 路面法线 × 离开方向
func _launch(st: PhysicsDirectBodyState3D, vy: float, roll: float, pitch: float, away: Vector3) -> void:
	if _launch_cd > 0.0 or grounded < 2 or locked or bag_t > 0.0:      # 安全气囊：撞墙 / 车车互撞都不起飞
		return
	_launch_cd = 0.25
	launches += 1
	var a := Vector3(away.x, 0.0, away.z)
	a = a.normalized() if a.length() > 0.01 else Vector3.ZERO
	var axis := ground_up.cross(a)
	st.linear_velocity += Vector3.UP * vy
	st.angular_velocity += axis * roll + st.transform.basis.z.normalized() * pitch

# 道具氮气 1.8 秒；随机效果“氮气雨”每次 1 秒（同样的加速度和上限）
func use_nitro(sec := 1.8) -> void:
	nitro_t = maxf(nitro_t, sec)

func use_shield() -> void:
	shield_t = 8.0

# 车辆记录第 59 字节：bit0 氮气、bit1 护盾、bit2 被道具打中（含被抛起来到落地后 0.5 秒、在胶水里）、
# bit3 加速中（超级氮气 / 牵引光束）、bit4 无敌星、bit5 幽灵道具（规格13 §1.1）
func fx_bits() -> int:
	var bits := item_fx_bits()
	if _last_body_hit >= 0.0 and Net.now() - _last_body_hit < 0.65:
		bits |= FX_COLLISION
	return bits

func item_fx_bits() -> int:
	var b := (1 if nitro_t > 0.0 else 0) | (2 if shield_t > 0.0 else 0)
	if hit_t > 0.0 or _hit_air >= 0.0 or glue_in:
		b |= 4
	if mega_t > 0.0 or tow_t > 0.0:
		b |= 8
	if tow_t > 0.0 and mega_t <= 0.0:
		b |= FX_TOW
	if star_t > 0.0:
		b |= 16
	if ghost_t > 0.0:
		b |= 32
	return b

func _stun(sec: float, mul: float) -> void:
	stun_mul = mul if stun_t <= 0.0 else minf(stun_mul, mul)
	stun_t = maxf(stun_t, sec)

# 漂移加速 / 氮气的额外加速度（m/s²）。失速时没有；不叠加，取大的
func _boost_accel(ctop: float) -> float:
	if stun_t > 0.0:
		return 0.0
	var a := 0.0
	if boost_t > 0.0 and kmh < ctop * 1.05:
		a = boost_a
	if nitro_t > 0.0 and kmh < ctop * 1.08:
		a = maxf(a, 9.0)
	# 超级氮气（规格13 §1.2）：和氮气、漂移加速不叠加，取大的；最高到极速 × mega_cap
	if mega_t > 0.0 and kmh < ctop * mega_cap:
		a = maxf(a, mega_acc)
	return a

func heading() -> float:
	var f := global_transform.basis.x
	return atan2(f.z, f.x)

func start_auto(a: AutoRun) -> void:
	auto = a
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true
	reset_state()

func stop_auto(keep_speed := true) -> void:
	if auto == null:
		return
	var v := auto.vel
	var xf := auto.xf
	auto = null
	freeze = false
	global_transform = xf
	linear_velocity = v if keep_speed else Vector3.ZERO
	angular_velocity = Vector3.ZERO
	reset_state()
	in_throttle = 0.0
	in_brake = 0.0
	in_steer = 0.0
	in_hand = false
	assist_t = 0.5

# ------------------------------------------------------------------ 随机效果的接口（chaos.gd 调；都在下一个物理步生效）
# 倍率 / 开关全部还原（full：连排队还没施加的速度变化也清掉，用于 clear_all）。漆色、半透明由 chaos.gd 另外还原
func chaos_clear(full: bool) -> void:
	cx_top = 1.0
	cx_acc = 1.0
	cx_steer = 1.0
	cx_grip_lat = 1.0
	cx_grip_long = 1.0
	cx_dcharge = 1.0
	cx_dpush = 1.0
	cx_no_thr = false
	cx_full_thr = false
	cx_no_brake = false
	cx_swap = false
	cx_invert = false
	cx_no_drift = false
	cx_wave = 0.0
	cx_wave_t = 0.0
	cx_frozen = false
	cx_acc_v = Vector3.ZERO
	_cx_hold = 0.0
	gravity_scale = room_gravity
	look_scale = 1.0
	cx_immune = false
	cx_ground_immune = false
	cx_fence = 0.0
	cx_fence_in = false
	cx_pinball = 0.0
	cx_side = 0.0
	cx_hold = 0
	cx_hold_v = 0.0
	cx_hold_spin = 0.0
	cx_no_input = false
	cx_hdecay = 0.0
	cx_spin_add = 0.0
	cx_lift = 0.0
	cx_body_lift = 0.0
	cx_look_v = Vector3.ONE
	cx_wheel_k = 1.0
	cx_wheel_flat = false
	cx_sink = 0.0
	water_top_cx = 0.0
	_cx_seth = Vector3.INF
	if full:
		_cx_dv = Vector3.ZERO
		_cx_roll = 0.0
		_cx_hmul = 1.0
		_cx_fwd = 0.0
		_cx_setv = Vector3.INF
		cx_bleed = false
		cx_bleed_wait = 0.0

func chaos_kick(dv: Vector3) -> void:
	_cx_dv += dv

func chaos_roll(r: float) -> void:
	_cx_roll += r

func chaos_hmul(k: float) -> void:
	_cx_hmul *= k

# 沿车头加 add m/s，加完水平车速不超过 cap（原本就更快的不减）
func chaos_forward(add: float, cap: float) -> void:
	_cx_fwd = add
	_cx_fcap = cap

# 原地陀螺（复用道具打滑）：横摆定在 rate 度/秒 sec 秒（期间不衰减），油门无效
func chaos_spin(rate: float, sec: float) -> void:
	spin_t = sec
	spin_rate = rate
	_cx_hold = sec
	_stun(sec, 0.0)
	drift_on = false
	sim_free = false

func chaos_freeze(on: bool) -> void:
	cx_frozen = on
	if on:
		cx_freeze_xf = global_transform
		drift_on = false
		sim_free = false

# 下一个物理步把速度整个设成 v（一次性的：加速带、跳台、人间大炮发射、跳伞起跳、龙卷风卷起……；每帧的制导用 chaos_set_hvel）
func chaos_set_vel(v: Vector3) -> void:
	if v.is_finite():
		_cx_setv = v

# 下一个物理步只把水平速度设成 h 的 x、z（竖直速度、重力照物理算）：每帧的制导用这个
func chaos_set_hvel(h: Vector3) -> void:
	if h.is_finite():
		_cx_seth = h

# 外观压扁（大脚怪碾压：高度 × k，sec 秒；和铁砧同一个外观通道，碰撞不变）
func squash(k: float, sec: float) -> void:
	_squash_k = k
	squash_t = sec

# 像油渍那样甩：横摆定成 rate 度/秒（右正）、按 exp(−2.2t) 衰减 sec 秒（光轮尾迹）
func chaos_slide(rate: float, sec: float) -> void:
	spin_t = maxf(spin_t, sec)
	spin_rate = rate
	_cx_hold = 0.0
	drift_on = false
	sim_free = false

# 随机效果和道具幽灵取更高的透明度。Mobile 渲染器需要在车辆自己的材质上设置透明通道。
static func fade_visuals(meshes: Array, materials: Dictionary, fade: float) -> void:
	for mesh in meshes:
		var part := mesh as MeshInstance3D
		part.transparency = fade
		if part.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			part.visible = fade == 0.0
	if Gfx.fplus():
		return
	for key in materials:
		var material: StandardMaterial3D = materials[key]
		var opacity: float = material.get_meta(&"base_opacity", 1.0) * (1.0 - fade)
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if opacity < 1.0 else BaseMaterial3D.TRANSPARENCY_DISABLED
		material.albedo_color.a = opacity

func cx_alpha(a: float) -> void:
	_alpha_cx = a
	_alpha_apply()

func it_alpha(a: float) -> void:
	if a == _alpha_it:
		return
	_alpha_it = a
	_alpha_apply()

func _alpha_apply() -> void:
	if vis == null:
		return
	var fade := maxf(_alpha_cx, _alpha_it)
	fade_visuals(vis.find_children("*", "MeshInstance3D", true, false), mats, fade)
	update_lamp_glow()
	if blob != null:
		blob.mat.set_shader_parameter("opacity", 1.0 - fade)

# 彩虹车：直接改车漆材质的颜色（不建新材质）；cx_paint_reset 按当前漆色还原
static func tint_body(materials: Dictionary, color: Color, top: Color) -> void:
	if materials.has("Paint"):
		var paint: StandardMaterial3D = materials.Paint
		paint.albedo_color = Color(color, paint.albedo_color.a)
	if materials.has("Tex_toppaint"):
		var panel: StandardMaterial3D = materials.Tex_toppaint
		panel.albedo_color = Color(top, panel.albedo_color.a)

static func restore_body_color(materials: Dictionary, index: int) -> void:
	if GameData.PAINTS.is_empty():
		return
	var c: Color = GameData.PAINTS[clampi(index, 0, GameData.PAINTS.size() - 1)][1]
	tint_body(materials, c.linear_to_srgb(), Color(minf(1.0, c.r * 1.5 + 0.10), minf(1.0, c.g * 1.5 + 0.10), minf(1.0, c.b * 1.5 + 0.10)))

func cx_paint(c: Color) -> void:
	tint_body(mats, c, c)
	_sync_reflection_paint()

func cx_paint_reset() -> void:
	restore_body_color(mats, paint_i)
	_sync_reflection_paint()

func _sync_reflection_paint() -> void:
	if blob != null:
		blob.mat.set_shader_parameter("paint", mats.Paint.albedo_color)

# ------------------------------------------------------------------ 物理
static func accel_at(v_kmh: float, a: float, top: float) -> float:
	var kmh2 := v_kmh * 368.0 / maxf(top, 120.0)
	var V := [0.0, 60.0, 110.0, 160.0, 210.0, 260.0, 310.0, 345.0, 368.0]
	var A := [12.0, 12.0, 10.4, 8.6, 6.8, 5.0, 3.2, 1.5, 0.0]
	for i in range(1, 9):
		if kmh2 < V[i]:
			return a * lerpf(A[i - 1], A[i], (kmh2 - V[i - 1]) / (V[i] - V[i - 1]))
	return -0.8

func _physics_process(dt: float) -> void:
	_prev = _cur
	if auto != null:
		auto.step(dt, self)
		global_transform = auto.xf
		_cur = auto.xf
		speed = auto.vel.length()
		kmh = speed * 3.6
		beta = -auto.psi
		slip_deg = absf(wrapf(auto.psi, -180.0, 180.0))
		grounded = 4
		road_wheels = 4
		off_wheels = 0
		offroad_t = 0.0
		_surf_grip = 1.0
		ground_up = auto.xf.basis.y
		steer_vis = clampf(-deg_to_rad(wrapf(auto.psi, -180.0, 180.0)) * 0.8, -0.55, 0.55) if slip_deg < 95.0 else 0.0
		skid = clampf((slip_deg - 8.0) / 30.0, 0.0, 1.0) * clampf(speed / 12.0, 0.0, 1.0)
		in_throttle = auto.throttle
		in_brake = auto.brake
		_wheels_auto(dt)
		_engine(dt)
		return
	_cur = global_transform

func _integrate_forces(st: PhysicsDirectBodyState3D) -> void:
	if auto != null:
		return
	if _pending:
		_pending = false
		st.transform = _pending_xf
		st.linear_velocity = _pending_vel
		st.angular_velocity = _pending_w
	if _tree_k < 1.0 or _tree_w != 0.0:
		var tv := st.linear_velocity
		st.linear_velocity = Vector3(tv.x * _tree_k, tv.y, tv.z * _tree_k)
		st.angular_velocity += Vector3(0.0, _tree_w, 0.0)
		_tree_k = 1.0
		_tree_w = 0.0
	if it_zip and _st_on:
		it_zip = false                   # 滑索期间中招：脱钩掉下来，再中招（规格14 §8.1；中招在下面 _tick_effects 里照常施加）
	var dt := minf(st.step, 0.02)
	_tick_effects(st, dt)
	if cx_frozen:
		_frozen_step(st, dt, cx_freeze_xf)
		return
	if _ice_lock:
		_frozen_step(st, dt, _ice_xf)
		return
	if cx_hold >= 2 and not locked:
		_hold_step(st, dt)
		return
	if it_zip and not locked:
		_zip_step(st, dt)
		return
	var xf := st.transform
	var v := st.linear_velocity
	var w := st.angular_velocity
	var up := xf.basis.y
	var space := st.get_space_state()
	# ---- 悬挂（随机效果改了这辆车的重力倍率时，预压跟着变，车身高度不变）
	grounded = 0
	var rw := 0
	var ow := 0
	var nsum := Vector3.ZERO
	var fbase := MASS * 9.8 * 0.25 * gravity_scale
	# 水面支撑（全地形 / 小黄鸭，规格14 §8.2 38、§8.7 87）：悬挂射线穿过水面、水面以上没打到东西 → 当成打在水面上（只挡自己）
	var ww := 0
	var lw := 0
	var hw := track != null and track.cp != null and track.cp.has_water
	var hy: float = track.cp.water_y if hw else 0.0
	var wsup := hw and (water_top_it > 0.0 or water_top_cx > 0.0)
	for i in 4:
		var top := xf * (_wl[i] + Vector3(0, RAY_TOP, 0))
		_rp.from = top
		_rp.to = top - up * (RAY_TOP + RAY_DROOP)
		var h := space.intersect_ray(_rp)
		var on_w := false
		if wsup and _rp.from.y > hy and _rp.to.y < hy and (h.is_empty() or (h.position as Vector3).y < hy):
			h = {"position": _rp.from.lerp(_rp.to, (_rp.from.y - hy) / (_rp.from.y - _rp.to.y)), "normal": Vector3.UP}
			on_w = true
		if h.is_empty():
			wheel_on[i] = 0
			wheel_comp[i] = move_toward(wheel_comp[i], -0.10, dt * 1.2)
			wheel_hit[i] = _rp.to
			continue
		var d: float = top.distance_to(h.position)
		var comp := RAY_TOP - d
		var n: Vector3 = h.normal
		if n.dot(up) < 0.25:
			wheel_on[i] = 0
			continue
		wheel_comp[i] = comp
		wheel_hit[i] = h.position
		var rel: Vector3 = h.position - xf.origin
		var pv := v + w.cross(rel - xf.basis * center_of_mass)
		var cv := pv.dot(n)
		var f := fbase + K_SPRING * comp - C_DAMP * cv
		if comp > 0.15:
			# 触底：压缩时硬、回弹时放掉大半，免得坡口把车弹飞
			f += (comp - 0.15) * (150000.0 if cv < 0.0 else 25000.0)
		f = clampf(f, 0.0, MASS * 26.0)
		if f > 0.0:
			wheel_on[i] = 1
			grounded += 1
			nsum += n
			st.apply_force(n * f, rel)
			if on_w:
				ww += 1
			elif _road_at(i, h):
				rw += 1
			else:
				ow += 1
				if not (hw and (h.position as Vector3).y < hy):
					lw += 1                  # 越野地面、不在水下：地板是岩浆看它（规格14 §8.7 82）
		else:
			wheel_on[i] = 0
	ground_up = nsum.normalized() if grounded > 0 else up
	# 越野（规格14 §1.8）：每个车轮各自判断；越野的车轮抓地 × off_grip（纵向、横向一样），按着地的车轮平均
	# 压在水面上的车轮按路面算；全地形（规格14 §8.2 38）把越野的车轮也按路面算（越野抓地、越野阻力都不算），越野地面上抓地 × at_grip
	water_wheels = ww
	lava_wheels = lw
	_water_k = 1.0
	if ww > 0:
		var wt := (water_top_it if water_top_it > 0.0 else 1.0) * (water_top_cx if water_top_cx > 0.0 else 1.0)
		_water_k = 1.0 - (1.0 - wt) * float(ww) / float(rw + ow + ww)
	var og: float = at_grip if at_on else float(info.get("off_grip", OFF_GRIP))
	_surf_grip = (float(rw + ww) + og * float(ow)) / float(rw + ow + ww) if rw + ow + ww > 0 else 1.0
	if at_on:
		rw += ow
		ow = 0
	rw += ww
	road_wheels = rw
	off_wheels = ow
	if rw > 0:
		offroad_t = 0.0
	elif ow > 0:
		offroad_t += dt
	# ---- 操控
	v = st.linear_velocity
	w = st.angular_velocity
	var gup := ground_up
	var fwd := xf.basis.x
	fwd = (fwd - gup * fwd.dot(gup)).normalized()
	var right := fwd.cross(gup)
	right = -right if right.dot(xf.basis.z) < 0.0 else right
	var vn := gup * v.dot(gup)
	var vt := v - vn
	speed = vt.length()
	kmh = speed * 3.6
	var vf := vt.dot(fwd)
	var vr := vt.dot(right)
	var forward := vf > 0.0
	beta = rad_to_deg(atan2(vr, vf)) if speed > 2.0 else 0.0
	slip_deg = absf(beta) if (forward or sim_free) else 0.0
	assist_t = maxf(0.0, assist_t - dt)
	wall_hit_cd = maxf(0.0, wall_hit_cd - dt)
	var yaw := -w.dot(gup)       # 右转为正，rad/s

	if locked:
		in_throttle = 0.0
		in_brake = 1.0
		in_steer = 0.0
		in_hand = false
	# 随机效果改输入（熄火 / 油门卡死 / 刹车失灵 / 油门刹车互换 / 方向反转 / 醉驾 / 漂移键无效）：
	# 触屏、手柄、键盘、测试直接设的输入都从这里过；这一步用改过的，步末还原成原始输入（下一帧照常从界面读）
	var raw_t := in_throttle
	var raw_b := in_brake
	var raw_s := in_steer
	var raw_h := in_hand
	var cx_in := not locked and (cx_swap or cx_no_thr or cx_full_thr or cx_no_brake or cx_invert or cx_no_drift or cx_wave != 0.0 or _ice_ramp > 0.0 or cx_no_input or it_steer_lock or it_lock_v > 0.0)
	if cx_in:
		_chaos_input(dt)
		if it_steer_lock:
			# 遥控器（规格14 §8.2 43）：自己的方向输入整个不用（盖过方向反转 / 醉驾），手刹不能起漂；横摆在 _drive 里跟 it_yaw_deg
			in_steer = 0.0
			in_hand = false
		if it_lock_v > 0.0:
			# 子弹头（规格14 §8.2 36）：不读玩家输入（自己定速，方向在步末 _lock_step 锁过去）
			in_throttle = 0.0
			in_brake = 0.0
			in_steer = 0.0
			in_hand = false
		if _ice_ramp > 0.0 or cx_no_input:
			# 冰冻弹正在把车速降到 0 / UFO 绑架：所有输入无效（步末还原）
			in_throttle = 0.0
			in_brake = 0.0
			in_steer = 0.0
			in_hand = false
	thr_eff = in_throttle * (stun_mul if stun_t > 0.0 else 1.0) * _manual_k()
	# 方向平滑
	var returning := absf(in_steer) < absf(steer) or in_steer * steer < 0.0
	var hs := clampf(kmh / 260.0, 0.0, 1.0)
	steer = move_toward(steer, in_steer, dt * performance.agility * cx_steer * (8.0 if returning else lerpf(5.5, 2.6, hs)))
	# 规格15 §6（参考 FH6）：点刹（按 0.04–0.4 秒就松开）和收油 / 踩刹车（重心前移）的时机
	_shift_ago = 0.0 if (in_throttle < 0.25 or in_brake > 0.3) else _shift_ago + dt
	if in_brake > 0.35:
		_brake_hold += dt
	else:
		if _brake_hold > 0.04 and _brake_hold < 0.4:
			_tap_ago = 0.0
			_tap_steer = signf(in_steer) if absf(in_steer) > 0.5 else 0.0
		else:
			_tap_ago += dt
		_brake_hold = 0.0
	_dend_ago += dt
	_down_ago += dt
	_sim_kick = maxf(0.0, _sim_kick - dt)
	if _drift_was and not drift_on:
		_dend_ago = 0.0
		_last_dir = drift_dir
	_drift_was = drift_on

	if grounded >= 2:
		air_t = 0.0
		_drive(st, dt, v, vn, vt, w, gup, fwd, right, vf, vr, forward, yaw)
	else:
		air_t += dt
		skid = 0.0
		if sim_free:
			# Windows v2.11：离地不结束自由滑动（以前 0.35 秒就结束，落地被抓地态一把扶正），带着角度起跳、落地接着滑；
			# 空中只记角度和转速、不加力矩，飞太久（翻车、掉下去）才放弃
			sim_air += dt
			if not _sim_track(-beta if speed > 2.0 else 0.0):
				sim_rate = clampf(rad_to_deg(-w.dot(up)) - path_rate, -345.0, 345.0)   # 落地时从空中的实际转速接着算
		# 空中（Windows v2.11）：只压俯仰 / 侧倾，绕车身竖轴的转动保留惯性（带着甩尾、转圈起跳，空中照样转）；
		# 机头慢慢扶正，落地不容易翻。以前三个方向一起衰减，空中的转动 0.3 秒就没了，像在空中停住
		var wy := up * w.dot(up)
		w = wy + (w - wy) * exp(-3.6 * dt)
		var err := up.cross(Vector3.UP)
		w += err * minf(5.0 * dt, 1.0)
		if it_steer_lock:
			# 遥控器：空中照样跟（只转车身）
			w += up * ((-deg_to_rad(it_yaw_deg) - w.dot(up)) * (1.0 - exp(-8.0 * dt)))
		st.angular_velocity = w
		path_rate = lerpf(path_rate, 0.0, 1.0 - exp(-4.0 * dt))
	if off_wheels > 0:
		_offroad_drag(st, dt)
	if in_water:
		# 落水（规格14 §1.7）：车中心在水面以下时减速度 3 + 0.02·v² m/s²（v = 车速）
		var wv := st.linear_velocity
		var ws := wv.length()
		if ws > 0.01:
			st.linear_velocity = wv * (maxf(0.0, ws - (3.0 + 0.02 * ws * ws) * dt) / ws)
	_wall_begin(st)
	_walls(st)
	_fence(st)
	_contacts(st)
	_wall_end(st)
	_after_walls(st, dt)
	_cx_bleed_step(st, dt)
	_item_step(st, dt)
	if it_lock_v > 0.0:
		_lock_step(st)
	if _mine_yaw != 0.0:
		# 中震荡雷：一次性给横摆角速度（绕车身竖轴），不依赖着地（v2.12 §4）
		st.angular_velocity += st.transform.basis.y.normalized() * _mine_yaw
		_mine_yaw = 0.0
	# 翻车计时
	if xf.basis.y.y < 0.25 and st.linear_velocity.length() < 4.0:
		flip_t += dt
	else:
		flip_t = 0.0
	wheel_spin_f = vf
	wheel_spin_r = lerpf(wheel_spin_r, (0.0 if in_hand and grounded > 0 else vf + (6.0 * in_throttle if (drift_on or sim_free) else 0.0)), 1.0 - exp(-14.0 * dt))
	_engine(dt)
	if cx_in:
		in_throttle = raw_t
		in_brake = raw_b
		in_steer = raw_s
		in_hand = raw_h
	_v_prev = st.linear_velocity

func _drive(st: PhysicsDirectBodyState3D, dt: float, _v: Vector3, vn: Vector3, vt: Vector3, w: Vector3, gup: Vector3, fwd: Vector3, right: Vector3, vf: float, _vr: float, forward: bool, yaw: float) -> void:
	var grip: float = performance.grip * _surf_grip     # 越野的车轮抓地 × off_grip（规格14 §1.8）
	var cdrift: float = performance.drift
	# 随机效果 / 道具的倍率乘在局部变量上（info 就是 GameData.cars 里的字典，不能改）
	var cacc: float = performance.accel * cx_acc * it_acc
	var ctop: float = performance.top * cx_top * it_top
	var gl := minf(cx_grip_lat, 1.0)     # 冰面：行进方向只跟上车头转动的这一部分、车身扶正也按这个比例变慢
	var gk := cx_grip_long * _surf_grip  # 驱动 / 刹车抓地（越野纵向也 × off_grip）
	var th := thr_eff
	var br := in_brake
	# 重力沿坡面的分量：横向一律抵消，纵向保留
	var gt := Vector3(0, -9.8 * gravity_scale, 0)
	gt -= gup * gt.dot(gup)
	var sliding := drift_on or sim_free
	if not sliding:
		vt -= right * gt.dot(right) * dt
	# ---- 低速与倒车
	var low := speed < 3.2 and not sliding
	if low or reverse:
		drift_on = false
		sim_free = false
		var a := 0.0
		if reverse:
			if th > 0.05 and vf > -0.6:
				reverse = false
			a = (-7.0 * br * clampf(1.0 + vf / 13.0, 0.0, 1.0) + 14.0 * th) * gk
			if br < 0.05 and th < 0.05:
				a += clampf(-vf * 2.0, -4.0, 4.0)
		else:
			a = accel_at(kmh, cacc, ctop) * th * gk
			if br > 0.05:
				if vf > 0.4:
					a -= 14.0 * br * gk * performance.brake
				elif not locked:
					reverse = true
				else:
					a -= clampf(vf * 10.0, -14.0, 14.0)
			elif th < 0.05:
				a -= clampf(vf * 1.5, -3.0, 3.0)
		var nv := vf + a * dt
		if th < 0.02 and br < 0.02 and absf(nv) < 0.35:
			nv = 0.0
			vt = Vector3.ZERO
		if locked and absf(nv) < 0.4:
			nv = 0.0
		if not locked and not (th < 0.02 and br < 0.02):
			nv += gt.dot(fwd) * 0.0
		var lat := (vt - fwd * vf) * exp(-10.0 * gl * dt)
		vt = fwd * nv + lat
		var sd := steer * MAX_STEER
		var want := nv * tan(sd) / WHEELBASE
		var ny := lerpf(yaw, want, 1.0 - exp(-14.0 * dt))
		st.angular_velocity = w - gup * (ny - yaw)
		st.linear_velocity = vt + vn
		path_rate = rad_to_deg(ny)
		steer_vis = sd
		skid = clampf(th * 1.5 - 0.6, 0.0, 1.0) * 0.5 if (vf < 3.0 and th > 0.8 and not locked) else 0.0
		return
	var dirv := vt / maxf(speed, 0.01)
	var side := dirv.cross(gup)
	# 随机效果“全员横着走”：三档都走均衡 / 专业的漂移态（拟真的自由滑动是惯性积分，没法定住一个角度）
	var sim := assist == 2 and cx_side <= 0.0
	var pro := assist == 1
	var b := beta if forward else 0.0
	var ab := absf(b)
	var side_on := cx_side > 0.0 and forward and kmh > cx_side_kmh

	if sim:
		if _sim_slide(st, dt, vn, vt, w, gup, dirv, side, yaw, forward):
			return
	else:
		sim_free = false
	if cx_no_drift:
		drift_on = false                 # 强力胶胎：不能漂移
	if cx_side > 0.0 and drift_on and not side_on:
		drift_on = false                 # 横着走：车速掉到 min_kmh 以下回到正常抓地
		assist_t = maxf(assist_t, 0.3)
	# ---- 进入漂移
	if forward and kmh > 28.0 and not sim and not cx_no_drift:
		var hand_entry := in_hand and absf(in_steer) > 0.18
		# 规格15 §6（FH6 的换向）：专业档收油或点刹（重心前移）的同时往另一边打、再给油，不拉手刹也能甩到另一边
		var flick := pro and absf(in_steer) > 0.5 and in_throttle > 0.6 and _shift_ago < 0.6 and kmh > 40.0
		if not drift_on:
			var enter := hand_entry or side_on
			var kick := 8.0                 # 起始角下限
			if not enter and pro:
				var pw := th > 0.85 and absf(in_steer) > 0.8 and kmh > 36.0 and kmh < 105.0 and assist_t <= 0.0
				power_t = power_t + dt if pw else 0.0
				enter = power_t > 0.65
				# FH6 的点刹入弯：打着方向点一下刹车，0.5 秒内给油就甩尾。长时间带刹车入弯（循迹刹车）不算
				if not enter and _tap_ago < 0.5 and _tap_steer * in_steer > 0.5 and in_throttle > 0.6 and kmh > 45.0 and kmh < 170.0:
					enter = true
					kick = 16.0
				# FH6 的离合踢（手动挡）：打着方向给油时高转速降一挡，0.35 秒内甩尾
				if not enter and manual_on() and _down_ago < 0.35 and absf(in_steer) > 0.6 and in_throttle > 0.6 and kmh > 45.0 and kmh < 170.0:
					enter = true
					kick = 14.0
				# 漂移刚收住 0.45 秒内：收油 / 点刹往另一边打再给油，直接甩到另一边
				if not enter and flick and _dend_ago < 0.45 and _last_dir * in_steer < 0.0:
					enter = true
					kick = 12.0
			if enter:
				drift_on = true
				# 横着走自动进入：方向随打方向的方向，没打方向就随当前侧滑方向
				drift_dir = signf(in_steer) if absf(in_steer) > 0.1 else (-signf(b) if absf(b) > 1.0 else 1.0)
				drift_t = 0.0
				drift_ang = clampf(-b * drift_dir, kick, 30.0)
				exit_t = 0.0
				power_t = 0.0
				_tap_ago = 99.0
				_down_ago = 99.0
		elif (hand_entry and in_steer * drift_dir < -0.3) or (flick and in_steer * drift_dir < -0.5 and maxf(drift_ang, ab) > 8.0):
			drift_dir = -drift_dir
			drift_t = 0.0
			drift_ang = 12.0
			exit_t = 0.0
	if drift_on:
		drift_t += dt
		var si := in_steer * drift_dir
		var mx := minf((54.0 if pro else 44.0) * cdrift, 57.0)
		var goal := 0.0
		var fall := (42.0 if pro else 50.0) + 1.3 * drift_ang
		if si > 0.12:
			goal = lerpf(24.0 * cdrift, mx, pow(si, 0.8))
		elif si < -0.12:
			fall = 150.0 if pro else 175.0
		if in_hand and si > -0.12:
			goal = maxf(goal, 32.0) + 6.0
		goal *= lerpf(0.30, 1.0, clampf(th * (1.25 if pro else 1.6), 0.0, 1.0))   # 专业（FH6）：油门控角度，80% 油门才到满角
		goal *= 1.0 - 0.9 * clampf(br * 1.5, 0.0, 1.0)
		goal *= lerpf(1.0, 0.72, clampf((kmh - 130.0) / 110.0, 0.0, 1.0))
		if th < 0.2 or br > 0.3:
			fall = maxf(fall, 70.0 if pro else 95.0)
		goal = clampf(goal, 0.0, mx)
		if side_on:
			# 横着走：目标侧滑角固定 angle 度，方向键在 ±range 度内调（不管油门、刹车），不会自己收住
			goal = cx_side + cx_side_range * clampf(si, -1.0, 1.0)
			fall = 115.0
		drift_ang = move_toward(drift_ang, goal, dt * (115.0 if goal > drift_ang else fall))
		var out := goal < 1.0 and drift_ang < 6.0 and not in_hand
		exit_t = exit_t + dt if out else 0.0
		if not side_on and ((out and ab < 11.0) or exit_t > 0.35 or kmh < 18.0 or not forward):
			drift_on = false
			assist_t = maxf(assist_t, 0.35)
	var lat_max := grip * maxf(cx_grip_lat, 1.0) * ((14.0 if sim else 16.5) + 5.0 * clampf(pow(speed / 70.0, 2.0), 0.0, 1.3)) * (1.0 - 0.15 * br)
	# 被撞得横过来或调头：车头拧回行进方向
	if not forward and kmh > 25.0 and not in_hand:
		var e := rad_to_deg(atan2(vt.dot(right), vt.dot(fwd)))
		var wantr := deg_to_rad(clampf(e * 3.4, -200.0, 200.0))
		st.angular_velocity = w - gup * ((wantr - yaw) * (1.0 - exp(-9.0 * dt)))
		st.linear_velocity = vt * (1.0 - 0.4 * dt) + vn
		skid = 1.0
		return
	var nspeed := speed
	var tgt_rate := 0.0
	var yaw_want := 0.0
	var stiff := 14.0
	var vk := 1.0                        # 行进方向跟着 path_rate 转的比例（冰面 < 1）
	if drift_on:
		var si2 := in_steer * drift_dir
		var bt := -drift_dir * drift_ang
		var closing := ab > drift_ang + 2.0
		var kk := 4.0 if in_hand else (4.8 if closing else 3.2)
		var gain := clampf(ab / 26.0, 0.0, 1.1)     # v2.16：/26 同 Windows 版（以前 /30），甩起来那一下就开始转，入弯少冲约 3 m
		var lat_a := -signf(b) * 15.6 * lerpf(1.0, grip, 0.6) * gl * gain * (0.84 + 0.30 * maxf(si2, -0.6)) * (lerpf(1.12, 1.0, th) if pro else lerpf(0.72, 1.0, th)) * clampf(kmh / 55.0, 0.4, 1.0)   # 专业（FH6）：收一点油走线收紧
		tgt_rate = rad_to_deg(lat_a / maxf(speed, 6.0))
		path_rate = lerpf(path_rate, tgt_rate, 1.0 - exp(-9.0 * dt))
		yaw_want = clampf(path_rate + kk * (b - bt), -145.0, 145.0)
		stiff = 11.0
		# 漂移给油的切向加速度：v2.12 起全油门稳在约 173km/h（以前 150，漂移比贴墙直冲慢）。
		# 随机效果：车速轴按极速倍率伸缩，给油的推力乘漂移推力 / 驱动抓地倍率
		var pa := lerpf(7.2 * cacc, -2.8, clampf((kmh / maxf(cx_top * it_top, 0.1) - 65.0) / 150.0, 0.0, 1.0))
		if pa > 0.0:
			pa *= cx_dpush * gk
		# v2.16（同 Windows 版）：横着搓掉的速度。侧滑角超过目标角范围（往弯内打的最小角 24·漂移倍率 → 这一档最大角）的 35% 才开始，
		# 到最大角时 5.5·加速倍率 m/s2：满舵全油门（大角度 = 急弯）稳在约 90 km/h，不再越漂越快、半径越拉越大撞外墙；
		# 半舵约 150、小角度照旧约 173。随机效果“全员横着走”强制大角度，不搓
		var mxa := minf((54.0 if pro else 44.0) * cdrift, 57.0)
		var s0 := lerpf(24.0 * cdrift, mxa, 0.35)
		var sx := clampf((ab - s0) / maxf(mxa - s0, 1.0), 0.0, 1.0)
		var scrub := 0.0 if side_on else 5.5 * performance.accel * sx * sx * (3.0 - 2.0 * sx)
		var ta := lerpf(-3.5, pa, th) - br * 9.0 * gk * performance.brake - scrub - (7.0 if in_hand else 0.0)   # 漂移中拉住手刹：再收紧、掉速（以前 2.6；Windows 版辅助 4 + 锁死后轮自己的拖拽，这里没有轮胎物理，一起算 7）
		accel_f = lerpf(accel_f, clampf(ta, -14.0, 13.0), 1.0 - exp(-8.0 * dt))
		nspeed = maxf(0.0, speed + (accel_f + _boost_accel(ctop)) * dt)
		steer_vis = clampf(deg_to_rad(b) + in_steer * 0.12, -MAX_STEER, MAX_STEER)
		skid = clampf((ab - 6.0) / 22.0, 0.0, 1.0)
	else:
		var mxy := minf(80.0 if sim else 84.0, rad_to_deg(lat_max / maxf(speed, 6.0)))
		# 低速按几何转角
		var geo := rad_to_deg(speed * tan(absf(steer) * MAX_STEER) / WHEELBASE)
		tgt_rate = signf(steer) * minf(absf(steer) * mxy, geo)
		if it_steer_lock:
			tgt_rate = it_yaw_deg            # 遥控器：行进方向和车头跟使用者的横摆（Items214 已按 max_deg 限好）
		path_rate = lerpf(path_rate, tgt_rate, 1.0 - exp(-(9.0 if assist_t <= 0.0 else 12.0) * dt))
		yaw_want = clampf(path_rate + (6.5 + 3.0 * float(assist_t > 0.0)) * gl * b, -160.0, 160.0)
		stiff = lerpf(16.0, 40.0, clampf((speed - 35.0) / 50.0, 0.0, 1.0))
		vk = gl
		var ta2 := 0.0
		if br > 0.05 and vf > 1.0:
			ta2 = -17.0 * br * gk * performance.brake
		elif in_hand:
			ta2 = -7.5 * gk
		elif th > 0.05:
			ta2 = accel_at(kmh, cacc, ctop) * th * (1.0 - 0.22 * absf(steer)) * gk
			if kmh > ctop:
				ta2 = -2.0
		else:
			ta2 = -1.2 - 0.0009 * speed * speed
		accel_f = lerpf(accel_f, ta2, 1.0 - exp(-14.0 * dt))
		nspeed = maxf(0.0, speed + (accel_f + gt.dot(dirv) * 0.35 + _boost_accel(ctop)) * dt)
		# 前轮画出来的角度（Windows v2.16 拟真抓地态：阿克曼角按 0.75 倍侧向能力 + 0.3°）
		var lim := clampf(rad_to_deg(atan(WHEELBASE * lat_max * (0.75 if sim else 1.0) / maxf(speed * speed, 1.0))) + (0.3 if sim else 5.5), 0.6 if sim else 6.0, 34.0)
		if sim and steer * b > 0.0 and (steer * path_rate < 3.0 or ab > 6.0):
			lim = minf(maxf(lim, ab + 4.0), 34.0)     # 拟真：真反打（走线往另一边弯，或侧滑已经很大）可以多打一些
		steer_vis = steer * deg_to_rad(lim)
		skid = clampf((ab - 5.0) / 14.0, 0.0, 1.0)
		if br > 0.8 and kmh > 60.0:
			skid = maxf(skid, 0.25)
		if in_hand and kmh > 20.0:
			skid = maxf(skid, 0.6)
	# 速度方向按 path_rate 转，行进方向右转为正
	var nd := dirv.rotated(gup, -deg_to_rad(path_rate * vk) * dt)
	st.linear_velocity = nd * nspeed + vn
	var ny2 := lerpf(yaw, deg_to_rad(yaw_want), 1.0 - exp(-stiff * dt))
	st.angular_velocity = w - gup * (ny2 - yaw)
	# 下压
	st.apply_central_force(-gup * minf(0.0009 * speed * speed, 6.0) * MASS)

# 拟真档的自由滑动（Windows 版 UpdateSimSlide，v2.5 的做法 + v2.10 的倒着滑）：只由手刹+方向 >30km/h 进入，
# 车头相对行进方向按惯性转，不拉回；没甩过 90° 松手自然转回朝前，甩过约 93° 就车尾朝前一直倒着滑
func _sim_slide(st: PhysicsDirectBodyState3D, dt: float, vn: Vector3, vt: Vector3, w: Vector3, gup: Vector3, dirv: Vector3, _side: Vector3, yaw: float, forward: bool) -> bool:
	var cdrift: float = performance.drift
	var grip: float = performance.grip * _surf_grip     # 越野的车轮抓地 × off_grip（规格14 §1.8）
	var gkl := cx_grip_long * _surf_grip
	var cacc: float = performance.accel * cx_acc * it_acc
	var psi := -beta if speed > 2.0 else 0.0     # 车头相对行进方向，右正
	var yd := rad_to_deg(yaw)
	if not sim_free:
		# 规格15 §6（FH6 的离合踢，Windows 版同）：手动挡高转速降挡那一下后轮瞬间打滑，同时打着方向、给着油就甩起来
		# （条件和专业档一样）。平时打方向、给油照旧不会滑出去
		var kick := manual_on() and _down_ago < 0.35 and absf(in_steer) > 0.6 and in_throttle > 0.6 and kmh > 45.0 and kmh < 170.0
		if not (forward and kmh > 30.0 and ((in_hand and absf(in_steer) > 0.18) or kick)):
			sim_psi = psi
			return false
		sim_free = true
		sim_rate = clampf(yd - path_rate, -60.0, 60.0)
		if kick and not in_hand:
			sim_rate = signf(in_steer) * 60.0
			_sim_kick = 0.35
			_down_ago = 99.0
		sim_spin = 0.0
		sim_psi = psi
		sim_air = 0.0
	sim_air = 0.0
	# 规格15 §6（FH6 的换向，Windows 版同）：收油或点刹以后再给油，同时方向一直往车头正在转的方向打着（反打不松），
	# 车头甩过正前方不算收住，接着甩到另一边继续滑；不收油、不点刹的反打照旧在正前方收住。没有加任何拉回
	var flick := not in_hand and kmh > 40.0 and absf(steer) > 0.5 and steer * sim_rate > 0.0 and in_throttle > 0.6 and _shift_ago < 0.6
	if _sim_track(psi, flick):
		return false
	var ap := absf(psi)
	var sp := clampf(speed / 13.0, 0.25, 1.0)
	var kk := 515.0 * sp
	var into := steer * psi >= 0.0
	var tq := 0.0
	if in_hand:
		tq = steer * kk * 1.62 * cdrift
	elif into:
		tq = steer * kk * lerpf(0.30, 0.76, thr_eff) * cdrift
	else:
		tq = steer * kk * 0.85
	# 回正（Windows v2.10）：90° 以内车头朝前稳定（-K·sinψ，v2.5 原样）；约 80°–105° 过渡到车尾朝前稳定
	# （+0.45K·sinψ，阻尼 6），所以甩过约 93° 松手会一直倒着滑到车速 <12km/h，打方向 / 拉手刹也能转回来
	var back_w := smoothstep(80.0, 105.0, ap)
	var sinp := sin(deg_to_rad(psi))
	var al := lerpf(-kk * sinp, SIM_BACK_ALIGN * kk * sinp, back_w)
	var dm := 1.5 if in_hand else lerpf(lerpf(3.6, 0.9, clampf((ap - 55.0) / 25.0, 0.0, 1.0)), SIM_BACK_DAMP, back_w)
	sim_rate += (tq + al - dm * sim_rate) * dt
	sim_rate = clampf(sim_rate, -345.0, 345.0)
	if not in_hand and sim_rate * psi < 0.0 and ap < 90.0:
		var cap := 5.2 * ap + (80.0 if flick else 22.0)   # 换向时带着转速甩过去
		sim_rate = clampf(sim_rate, -cap, cap)
	var cosp := cos(deg_to_rad(psi))
	# 规格15 §6（FH6 “收一点油收紧走线”）：车头朝前滑时收油向心力掉得少（以前 14 → 5，一收油就往外跑）；倒着滑照旧
	# v2.16（同 Windows 版）：车头朝前滑（< 80°）时向心力随角度很快饱和（约 38° 到顶），按 Windows 版实测标定（满油约 16.5、半油约 14.4 m/s2）；
	# 以前 sinψ·14（约 10 m/s2），甩起来以后比抓地还转不动，大弯直接冲到外墙。倒着滑照旧
	var fwd_lat := sin(deg_to_rad(minf(ap * 2.4, 90.0))) * lerpf(12.2, 16.4, thr_eff)
	var lat := signf(psi) * lerpf(fwd_lat, absf(sinp) * lerpf(5.0, 14.0, thr_eff), back_w) * lerpf(1.0, grip, 0.6) * minf(cx_grip_lat, 1.0) * clampf(speed / 14.0, 0.3, 1.0)
	path_rate = lerpf(path_rate, rad_to_deg(lat / maxf(speed, 5.0)), 1.0 - exp(-7.0 * dt))
	# 随机效果：车速轴按极速倍率伸缩，给油推力乘漂移推力 / 驱动抓地倍率，刹车乘驱动抓地倍率
	var sk := speed / maxf(cx_top * it_top, 0.1)
	# 横着搓掉的速度（v2.16 同 Windows 版）：车头朝前时 6.5·sin²ψ（满舵满油约 50° 稳在约 85 km/h）；以前 1.6·|sinψ|，满油滑着还在加速。倒着滑照旧。
	# 拉着手刹 4（以前 1.6）：Windows 版手刹锁死后轮、给油也不往前推，甩的那一下车速不涨
	var tn := thr_eff * cacc * cx_dpush * gkl * lerpf(8.0, 1.0, clampf((sk - 15.0) / 38.0, 0.0, 1.0)) * maxf(cosp, -0.35) - lerpf(6.5 * sinp * sinp, 1.6 * absf(sinp), back_w) - 0.4 - (4.0 if in_hand else 0.0) - in_brake * 9.0 * gkl * performance.brake - (1.0 - thr_eff) * 1.5
	accel_f = lerpf(accel_f, clampf(tn, -12.0, 15.0), 1.0 - exp(-8.0 * dt))
	var nd := dirv.rotated(gup, -deg_to_rad(path_rate) * dt)
	st.linear_velocity = nd * maxf(0.0, vt.length() + (accel_f + _boost_accel(performance.top * cx_top * it_top)) * dt) + vn
	var want := deg_to_rad(path_rate + sim_rate)
	st.angular_velocity = w - gup * ((want - yaw) * (1.0 - exp(-30.0 * dt)))
	steer_vis = clampf(deg_to_rad(-psi) + steer * 0.16, -MAX_STEER, MAX_STEER) if ap < 95.0 else steer * 0.4
	skid = clampf((ap - 6.0) / 22.0, 0.0, 1.0)
	st.apply_central_force(-gup * minf(0.0009 * speed * speed, 5.0) * MASS)
	return true

# 自由滑动的角度记账（地面和空中共用）：累计车头转过的角度、记 360；收住、太慢或飞太久就结束，返回 true
func _sim_track(psi: float, flick := false) -> bool:
	var pp := sim_psi
	sim_spin += wrapf(psi - pp, -180.0, 180.0)
	sim_psi = psi
	var ap := absf(psi)
	var caught := not in_hand and not flick and _sim_kick <= 0.0 and ap < 60.0 and (pp * psi < 0.0 or (ap < 5.0 and absf(sim_rate) < 30.0))
	if absf(sim_spin) > 325.0 and ap < 45.0:
		sim_spin -= signf(sim_spin) * 360.0
		spin_done.emit()
	if caught or kmh < 12.0 or sim_air > 4.0:
		sim_free = false
		sim_rate = 0.0
		if caught:
			assist_t = maxf(assist_t, 0.30)
		return true
	return false

# 随机效果改输入（_integrate_forces 里调，步末还原）
func _chaos_input(dt: float) -> void:
	if cx_swap:
		var t := in_throttle
		in_throttle = in_brake
		in_brake = t
	if cx_no_thr:
		in_throttle = 0.0
	elif cx_full_thr:
		in_throttle = 1.0
	if cx_no_brake:
		in_brake = 0.0
	if cx_invert:
		in_steer = -in_steer
	if cx_wave != 0.0:
		cx_wave_t += dt
		in_steer = clampf(in_steer + cx_wave * sin(TAU * cx_wave_t / maxf(cx_wave_per, 0.1)), -1.0, 1.0)
	if cx_no_drift:
		in_hand = false

# 子弹头（规格14 §8.2 36）：水平速度的方向和车头每个物理步直接锁到 it_lock_dir（同自动漂移的做法），水平车速 = it_lock_v；竖直照物理
func _lock_step(st: PhysicsDirectBodyState3D) -> void:
	var d := Vector3(it_lock_dir.x, 0.0, it_lock_dir.z)
	if d.length() < 0.01:
		return
	d = d.normalized()
	var lv := st.linear_velocity
	st.linear_velocity = Vector3(d.x * it_lock_v, lv.y, d.z * it_lock_v)
	var xf := st.transform
	var fh := Vector3(xf.basis.x.x, 0.0, xf.basis.x.z)
	if fh.length() > 0.01:
		st.transform = Transform3D(xf.basis.rotated(Vector3.UP, fh.normalized().signed_angle_to(d, Vector3.UP)), xf.origin)
	var av := st.angular_velocity
	st.angular_velocity = Vector3(av.x, 0.0, av.z)
	path_rate = 0.0
	drift_on = false
	sim_free = false

# 滑索（规格14 §8.2 37）：挂在钢索上——不走悬挂和操控、不受重力，速度 = it_zip_v（Items214B 每个物理帧按钢索算好），
# 车头转向钢索的水平方向、车身摆正
func _zip_step(st: PhysicsDirectBodyState3D, dt: float) -> void:
	st.linear_velocity = it_zip_v
	st.apply_central_force(Vector3.UP * MASS * 9.8 * gravity_scale)
	var xf := st.transform
	var hv := Vector3(it_zip_v.x, 0.0, it_zip_v.z)
	var fh := Vector3(xf.basis.x.x, 0.0, xf.basis.x.z)
	var yw := 0.0
	if hv.length() > 0.5 and fh.length() > 0.01:
		yw = fh.normalized().signed_angle_to(hv.normalized(), Vector3.UP) * 8.0
	if absf(it_zip_roll) + absf(it_zip_pitch) + absf(it_zip_yaw) > 0.0 and hv.length() > 0.5:
		var fw := hv.normalized()
		var side := fw.cross(Vector3.UP)
		xf.basis = Basis(fw, Vector3.UP, side).orthonormalized() * Basis.from_euler(Vector3(it_zip_roll, it_zip_yaw, it_zip_pitch))
		st.transform = xf
		st.angular_velocity = Vector3.ZERO
	else:
		st.angular_velocity = Vector3.UP * yw + xf.basis.y.normalized().cross(Vector3.UP) * 4.0
	grounded = 0
	road_wheels = 0
	off_wheels = 0
	water_wheels = 0
	lava_wheels = 0
	for i in 4:
		wheel_on[i] = 0
	speed = hv.length()
	kmh = speed * 3.6
	drift_on = false
	sim_free = false
	path_rate = 0.0
	steer = 0.0
	accel_f = 0.0
	_engine(dt)
	_v_prev = st.linear_velocity

# UFO 绑架（随机效果 ufo）：被光柱吸着往上升（cx_hold 2）/ 悬停（3）。不受重力、不走悬挂和操控；车身慢慢摆正，只留绕竖直轴的慢转
func _hold_step(st: PhysicsDirectBodyState3D, dt: float) -> void:
	var rise := cx_hold == 2
	st.linear_velocity = Vector3(0.0, cx_hold_v if rise else 0.0, 0.0)
	var err := st.transform.basis.y.normalized().cross(Vector3.UP)
	st.angular_velocity = Vector3.UP * (cx_hold_spin if rise else 0.0) + err * 3.0
	st.apply_central_force(Vector3.UP * MASS * 9.8 * gravity_scale)
	grounded = 0
	road_wheels = 0
	off_wheels = 0
	speed = 0.0
	kmh = 0.0
	beta = 0.0
	slip_deg = 0.0
	skid = 0.0
	steer = 0.0
	steer_vis = 0.0
	path_rate = 0.0
	accel_f = 0.0
	drift_on = false
	sim_free = false
	air_t += dt
	wheel_spin_f = 0.0
	wheel_spin_r = 0.0
	_engine(dt)
	_v_prev = st.linear_velocity

# 越野阻力（规格14 §1.8）：每个压在越野地面上的车轮加四分之一份 = off_drag × 这辆车当前车速下的风阻 + 1.0 m/s²（只在车在动时），从地面切向速度里扣
func _offroad_drag(st: PhysicsDirectBodyState3D, dt: float) -> void:
	var lv := st.linear_velocity
	var g := ground_up
	var vn := g * lv.dot(g)
	var vt := lv - vn
	var sp := vt.length()
	if sp < 0.3:
		return
	var cacc: float = performance.accel * cx_acc * it_acc
	var vtop: float = maxf(performance.top * cx_top * it_top / 3.6, 10.0)
	var aero := AERO_TOP * cacc * (sp / vtop) * (sp / vtop)
	var dec := 0.25 * float(off_wheels) * (float(info.get("off_drag", OFF_DRAG)) * aero + 1.0)
	st.linear_velocity = vt * (maxf(0.0, sp - dec * dt) / sp) + vn

# 悬挂射线碰到的是不是路面（规格14 §1.8）：碰撞形状（CollisionShape3D）或整个碰撞体带 road 元数据 = 路面
# （world.gd 给 Road_ 路面、游乐场平台、Solid_ 坡道 / 土路的形状打上；新加的桥面、隧道底、城市街道等也要打上），其余（地形、障碍、测试地面……）都是越野
static func is_road_hit(h: Dictionary) -> bool:
	var co: Object = h.get("collider")
	if co == null:
		return false
	if co.has_meta("road"):
		return bool(co.get_meta("road"))
	if co is CollisionObject3D:
		var cob := co as CollisionObject3D
		var ow: Object = cob.shape_owner_get_owner(cob.shape_find_owner(int(h.get("shape", 0))))
		if ow != null and ow.has_meta("road"):
			return bool(ow.get_meta("road"))
	return false

# 每个车轮缓存上一次碰到的碰撞体 / 形状（大多数步还是同一个形状，不用每步都查元数据）
func _road_at(i: int, h: Dictionary) -> bool:
	var co: Object = h.get("collider")
	var cid: int = co.get_instance_id() if co != null else 0
	var sh := int(h.get("shape", 0))
	if cid == _wheel_cid[i] and sh == _wheel_sh[i]:
		return _wheel_road[i] == 1
	_wheel_cid[i] = cid
	_wheel_sh[i] = sh
	var r := is_road_hit(h)
	_wheel_road[i] = 1 if r else 0
	return r

# 赛道收窄（随机效果 narrow，规格13 §2.2）：车中心从栏内往外越过栏线 = 撞墙：往外的横向速度反向 × 0.3、车推回栏内 0.1 米，
# hit = 往外的横向速度，按 v2.12 的撞墙公式扣速 / 失速 / 起飞（_wall_penalty，0.15 秒冷却同真墙）。
# 生效时已经在栏外的车不受罚（cx_fence_in 为假），开回栏内以后才会被拦住
func _fence(st: PhysicsDirectBodyState3D) -> void:
	if cx_fence <= 0.0 or track == null or free_roam or locked:
		return
	var xf := st.transform
	track.query(xf.origin, hint)
	var lat := track.q_lat
	if absf(lat) <= cx_fence:
		cx_fence_in = true
		return
	if not cx_fence_in:
		return
	var sg := signf(lat)
	var out_n := Vector3(-track.q_dir.y * sg, 0.0, track.q_dir.x * sg)      # 赛道右方向 × 符号 = 往外
	var v := st.linear_velocity
	var vo := v.dot(out_n)
	xf.origin -= out_n * (absf(lat) - cx_fence + 0.1)
	st.transform = xf
	if vo <= 0.0:
		return
	var sp0 := Vector2(v.x, v.z).length()
	st.linear_velocity = v - out_n * vo * 1.3
	cx_fence_hits += 1
	_wall_penalty(st, vo, sp0, -out_n)

# 冰冻（随机效果 freeze / 道具冰冻弹）：原地锁在 xf、速度清零、输入无效；抵消这辆车的重力，免得每步往下掉一点
func _frozen_step(st: PhysicsDirectBodyState3D, dt: float, xf: Transform3D) -> void:
	st.transform = xf
	st.linear_velocity = Vector3.ZERO
	st.angular_velocity = Vector3.ZERO
	st.apply_central_force(Vector3.UP * MASS * 9.8 * gravity_scale)
	speed = 0.0
	kmh = 0.0
	beta = 0.0
	slip_deg = 0.0
	skid = 0.0
	steer = 0.0
	steer_vis = 0.0
	path_rate = 0.0
	accel_f = 0.0
	drift_on = false
	sim_free = false
	wheel_spin_f = 0.0
	wheel_spin_r = 0.0
	_engine(dt)

# 每个物理步开头：效果计时，施加排队的道具打击（协议“道具 / 中招”）和随机效果的速度变化。
# 氮气 / 护盾 / 被打中（车辆记录的效果位）按真实时间到期，不在这里减
func _tick_effects(st: PhysicsDirectBodyState3D, dt: float) -> void:
	stun_t = maxf(0.0, stun_t - dt)
	if stun_t <= 0.0:
		stun_mul = 1.0
	boost_t = maxf(0.0, boost_t - dt)
	wall_scrub_cd = maxf(0.0, wall_scrub_cd - dt)
	_launch_cd = maxf(0.0, _launch_cd - dt)
	if spin_t > 0.0:
		spin_t = maxf(0.0, spin_t - dt)
		if _cx_hold > 0.0:
			_cx_hold = maxf(0.0, _cx_hold - dt)
		else:
			spin_rate *= exp(-2.2 * dt)
	if _bump_s > 0.0:
		var s := _bump_s
		_bump_s = 0.0
		_launch(st, minf((s - 14.0) * 0.35, 6.5), minf((s - 14.0) * 0.09, 2.0), 0.0, st.transform.origin - _bump_from)
	_cx_kicks(st, dt)
	_item_effects(st, dt)
	if _hit_kind == "":
		return
	var v := st.linear_velocity
	var k := 1.0
	match _hit_kind:
		"oil":
			k = 0.70
			spin_t = 1.3
			spin_rate = 240.0 * _hit_side
			_stun(1.3, 0.0)
		"mine":
			# 向上 4.5 m/s 后车马上离地，打滑（只在着地时有效）执行不了：改成一次性给横摆角速度 ±1.6 rad/s，方向随机（v2.12 §4）
			k = 0.45
			v.y += 4.5
			_mine_yaw = MINE_YAW if randf() < 0.5 else -MINE_YAW
			_stun(1.0, 0.0)
			_hit_air = 0.0                   # 被抛起来：落地 0.5 秒后 bit2 才灭（规格13 §1.1）
		"pulse":
			k = 0.65
			_stun(0.9, 0.0)
	v.x *= k
	v.z *= k
	st.linear_velocity = v
	hit_t = maxf(hit_t, stun_t)
	drift_on = false
	sim_free = false
	drift_charge = 0.0
	boost_t = 0.0
	_hit_kind = ""

# 随机效果排队的速度变化（急刹、原地陀螺、弹射、弹起、冲击波、飞天）和持续的加速度（磁铁）。
# 锁车时（发车倒计时、联机暂停）全部作废，不攒到解锁时一起放：暂停中的车不会被震、被弹、被磁铁拉走
func _cx_kicks(st: PhysicsDirectBodyState3D, dt: float) -> void:
	if locked:
		_cx_hmul = 1.0
		_cx_fwd = 0.0
		_cx_dv = Vector3.ZERO
		_cx_roll = 0.0
		_cx_setv = Vector3.INF
		_cx_seth = Vector3.INF
		return
	if _cx_setv.is_finite():
		st.linear_velocity = _cx_setv
		_cx_setv = Vector3.INF
	if _cx_seth.is_finite():
		st.linear_velocity = Vector3(_cx_seth.x, st.linear_velocity.y, _cx_seth.z)
		_cx_seth = Vector3.INF
	if cx_sink > 0.0 and st.linear_velocity.y < -cx_sink:
		st.linear_velocity = Vector3(st.linear_velocity.x, -cx_sink, st.linear_velocity.z)
	if cx_hdecay > 0.0:
		var hd := st.linear_velocity
		var kd := exp(-cx_hdecay * dt)
		st.linear_velocity = Vector3(hd.x * kd, hd.y, hd.z * kd)
	if _cx_hmul != 1.0:
		var hv := st.linear_velocity
		st.linear_velocity = Vector3(hv.x * _cx_hmul, hv.y, hv.z * _cx_hmul)
		_cx_hmul = 1.0
	if _cx_fwd > 0.0:
		var lv := st.linear_velocity
		var f := st.transform.basis.x
		f = Vector3(f.x, 0.0, f.z)
		f = f.normalized() if f.length() > 0.01 else Vector3.RIGHT
		var h := Vector3(lv.x, 0.0, lv.z)
		var cap := maxf(_cx_fcap, h.length())
		h += f * _cx_fwd
		var hl := h.length()
		if hl > cap and hl > 0.001:
			h *= cap / hl
		st.linear_velocity = Vector3(h.x, lv.y, h.z)
		_cx_fwd = 0.0
	if _cx_dv != Vector3.ZERO:
		st.linear_velocity += _cx_dv
		_cx_dv = Vector3.ZERO
	if _cx_roll != 0.0:
		st.angular_velocity += st.transform.basis.x.normalized() * _cx_roll
		_cx_roll = 0.0
	if cx_acc_v != Vector3.ZERO:
		st.linear_velocity += cx_acc_v * dt

# 随机效果：极速倍率 < 1 时、或加速类效果刚结束（cx_bleed）时比极速快 → 按 exp(−2t) 收回到极速 × 1.08（氮气的上限）。
# 效果结束后房主的反作弊只再放宽 3 秒：从 800 km/h 约 1.2 秒回到车速检查的上限（极速 × 1.12 + 8 m/s）以内
# 道具的极速倍率（钉刺带 / 万雷 < 1）一样：比打折后的极速快就收回来；超级氮气 / 牵引 / 无敌星结束时设 cx_bleed（见 _item_effects）
func _cx_bleed_step(st: PhysicsDirectBodyState3D, dt: float) -> void:
	var kt := cx_top * it_top
	if not cx_bleed and kt >= 1.0:
		return
	if cx_bleed_wait > 0.0:
		cx_bleed_wait = maxf(0.0, cx_bleed_wait - dt)
		return
	var lim := performance.top * kt * 1.08 / 3.6
	var lv := st.linear_velocity
	var hsp := Vector2(lv.x, lv.z).length()
	if hsp > lim + 0.3:
		var k := (lim + (hsp - lim) * exp(-2.0 * dt)) / hsp
		st.linear_velocity = Vector3(lv.x * k, lv.y, lv.z * k)
	elif kt >= 1.0:
		cx_bleed = false

# 道具效果（规格13 §1），每个物理步开头（_tick_effects 里，排队的随机效果速度变化之后）：
# 倍率按计时重算；施加排队的“中招”、弹簧、路障墙；冰冻弹把车速降到 0 / 锁住；加速类结束时比极速快就收回来
func _item_effects(st: PhysicsDirectBodyState3D, dt: float) -> void:
	var tk := 1.0
	var ak := 1.0
	if star_t > 0.0:
		tk = _star_top
		ak = _star_acc
	var slow_t := 1.0
	var slow_a := 1.0
	if spike_t > 0.0:
		slow_t = minf(slow_t, _spk_top)
		slow_a = minf(slow_a, _spk_acc)
	if thunder_t > 0.0:
		slow_t = minf(slow_t, _thn_top)
		slow_a = minf(slow_a, _thn_acc)
	it_top = tk * slow_t * _water_k        # 水上的极速倍率（全地形 / 小黄鸭，规格14 §8.2 38、§8.7 87）
	it_acc = ak * slow_a
	var boosting := mega_t > 0.0 or tow_t > 0.0 or star_t > 0.0
	if _boost_was and not boosting:
		cx_bleed = true
	_boost_was = boosting
	if tow_t <= 0.0:
		tow_v = Vector3.ZERO
	if locked:
		_st_on = false
		_spring_vy = 0.0
		_bar_hit = 0.0
		return
	if _st_on:
		_st_on = false
		var v := st.linear_velocity
		v.x *= _st_k
		v.z *= _st_k
		v += Vector3(_st_side.x, 0.0, _st_side.z)
		if _st_vy > 0.0:
			v.y = maxf(v.y, _st_vy)
			_hit_air = 0.0
		st.linear_velocity = v
		if _st_yaw > 0.0:
			var ys := _st_ysign if _st_ysign != 0.0 else (1.0 if randf() < 0.5 else -1.0)
			_mine_yaw += _st_yaw * ys
		if _st_nt > 0.0:
			_stun(_st_nt, 0.0)
		hit_t = maxf(hit_t, maxf(_st_nt, 0.8))
		drift_on = false
		sim_free = false
		drift_charge = 0.0
		boost_t = 0.0
	if _spring_vy > 0.0:
		var v2 := st.linear_velocity
		v2.y = maxf(v2.y, _spring_vy)
		st.linear_velocity = v2
		_spring_vy = 0.0
	if _bar_hit > 0.0:
		var lv := st.linear_velocity
		wall_scrub_cd = 0.0
		_wall_penalty(st, _bar_hit, Vector2(lv.x, lv.z).length(), _bar_away)
		hit_t = maxf(hit_t, 0.8)
		_bar_hit = 0.0
	if _ice_ramp > 0.0:
		var hv := st.linear_velocity
		var k := maxf(0.0, (_ice_ramp - dt) / _ice_ramp)
		st.linear_velocity = Vector3(hv.x * k, hv.y, hv.z * k)
		_ice_ramp -= dt
		if _ice_ramp <= 0.0:
			_ice_ramp = 0.0
			_ice_lock = true
			_ice_xf = st.transform
	elif _ice_lock and ice_t <= 0.0:
		_ice_lock = false

# 道具效果，每个物理步末尾：牵引加速度、胶水压车速、钉刺带方向盘抖、被抛起来以后的落地判定
func _item_step(st: PhysicsDirectBodyState3D, dt: float) -> void:
	if locked:
		return
	var lv := st.linear_velocity
	if it_acc_v != Vector3.ZERO:
		# v2.14 道具的持续加速度（鱼叉拽、大风扇，规格14 §8.2）：只有水平分量
		lv += Vector3(it_acc_v.x, 0.0, it_acc_v.z) * dt
		st.linear_velocity = lv
	var hsp := Vector2(lv.x, lv.z).length()
	if tow_v != Vector3.ZERO and stun_t <= 0.0:
		# 牵引光束：沿赛道切线额外加速，最高到极速 × tow_cap
		var cap := performance.top * cx_top * it_top * tow_cap / 3.6
		if hsp < cap:
			lv += tow_v * dt
			st.linear_velocity = lv
			hsp = Vector2(lv.x, lv.z).length()
	if glue_t > 0.0 or glue_in:
		# 胶水：水平车速压到 ≤ glue_cap，不给漂移加速
		if hsp > glue_cap:
			var k := glue_cap / hsp
			st.linear_velocity = Vector3(lv.x * k, lv.y, lv.z * k)
		boost_t = 0.0
		drift_charge = 0.0
	if spike_t > 0.0 and _shake_amp > 0.0 and grounded >= 2:
		# 钉刺带爆胎：横摆叠加 ±_shake_amp rad/s、约 5 Hz 的抖动（只加这一步和上一步的差，车身稳定会把它慢慢拉回）
		_shake_ph += dt * 5.0
		var s := _shake_amp * sin(TAU * _shake_ph)
		st.angular_velocity -= ground_up * (s - _shake_prev)
		_shake_prev = s
	elif _shake_prev != 0.0:
		_shake_prev = 0.0
	if _hit_air >= 0.0:
		_hit_air += dt
		if _hit_air > 0.25 and grounded >= 2:
			hit_t = maxf(hit_t, 0.5)       # 落地后 0.5 秒 bit2 才灭
			_hit_air = -1.0
		elif _hit_air > 8.0:
			_hit_air = -1.0

# 护墙之后：擦墙减速、道具打滑的横摆、漂移攒加速 / 结束时给加速
func _after_walls(st: PhysicsDirectBodyState3D, dt: float) -> void:
	if wall_touch_t > 0.0:
		wall_touch_t = maxf(0.0, wall_touch_t - dt)
		var lv := st.linear_velocity
		var hs := Vector2(lv.x, lv.z).length()
		if hs > 5.0 and not locked:
			var k := maxf(hs - 6.0 * dt, 0.0) / hs
			st.linear_velocity = Vector3(lv.x * k, lv.y, lv.z * k)
	if spin_t > 0.0 and grounded >= 2:
		# 道具打滑：直接定横摆（盖过 _drive 里的车身稳定），行进方向不跟着转 = 甩尾滑出去
		var gu := ground_up
		var w3 := st.angular_velocity
		var cur := -w3.dot(gu)
		st.angular_velocity = w3 - gu * (deg_to_rad(spin_rate) - cur)
	if cx_spin_add != 0.0 and not locked:
		# 龙卷风：车身绕地面法线逆时针多转 cx_spin_add rad/s（直接转车身；行进方向不变，车身稳定往回扶，看起来就是被卷得侧滑）
		var xs := st.transform
		xs.basis = Basis(ground_up if grounded >= 2 else Vector3.UP, cx_spin_add * dt) * xs.basis
		st.transform = xs
	# 漂移加速：横滑（均衡 / 专业的漂移、拟真的自由滑动）时攒，结束时按攒的时间给 1–3 档加速。撞墙失速会清掉
	var sliding := drift_on or sim_free
	if sliding and not _sliding_prev:
		drift_charge = 0.0
	if sliding and grounded >= 2 and kmh >= 45.0 and slip_deg >= 15.0 and slip_deg <= 80.0 and stun_t <= 0.0:
		drift_charge += dt * clampf((slip_deg - 10.0) / 25.0, 0.4, 1.0) * cx_dcharge
	if _sliding_prev and not sliding:
		if drift_charge >= 0.6 and stun_t <= 0.0 and not locked:
			var lv2 := 1 if drift_charge < 1.4 else (2 if drift_charge < 2.4 else 3)
			boost_t = [0.8, 1.2, 1.6][lv2 - 1]
			boost_a = [4.5, 6.0, 7.5][lv2 - 1]
			drift_boost.emit(lv2)
		drift_charge = 0.0
	_sliding_prev = sliding

# 撞墙惩罚（和 Windows 版同一公式，v2.12 §1）：hit = 这一步所有墙接触的法向速度变化之和 m/s，sp = 撞前水平车速 m/s。
# 掉速 = clamp(0.03·hit + 0.45·hit/max(sp, 8) + 0.01·max(hit − 10, 0), 0, 0.85)；
# hit > 2.5 时失速 clamp(0.2 + 0.05·hit + 0.08·max(hit − 10, 0), 0, 3) 秒（油门 30%），漂移攒的加速作废。
# hit > 10 的加项和封顶（以前 0.55 / 1 秒）只管大撞击：拿墙当刹车（不刹车冲进弯、靠撞墙减速）要比好好刹车慢；
# hit ≤ 6.4 时掉速、hit ≤ 10 时失速和以前完全一样，小擦碰（hit 2–5）手感不变
func _wall_penalty(st: PhysicsDirectBodyState3D, hit: float, sp: float, away := Vector3.ZERO) -> void:
	if locked or hit < 1.0 or wall_scrub_cd > 0.0 or bag_t > 0.0:      # 安全气囊（规格14 §8.2 35）：不扣速、不失速、不起飞
		return
	wall_scrub_cd = 0.15
	var big := maxf(hit - 10.0, 0.0)
	var loss := clampf(0.03 * hit + 0.45 * hit / maxf(sp, 8.0) + 0.01 * big, 0.0, 0.85)
	var v := st.linear_velocity
	st.linear_velocity = Vector3(v.x * (1.0 - loss), v.y, v.z * (1.0 - loss))
	# 高速撞墙起飞（规格 §3）
	if hit > 12.0 and away != Vector3.ZERO:
		var roll := minf((hit - 12.0) * 0.10, 2.4)
		_launch(st, minf((hit - 12.0) * 0.32, 7.0), roll, roll * 0.3, away)
	if hit > 2.5:
		_stun(clampf(0.2 + 0.05 * hit + 0.08 * big, 0.0, 3.0), 0.3)
		drift_charge = 0.0
		boost_t = 0.0
	var lost := Vector2(v.x, v.z).length() * loss * 3.6
	if lost >= 8.0:
		wall_penalty.emit(lost)

# 这一步的墙接触从零开始记（虚拟护墙 / 游乐场边界在 _wall_response 里记，碰撞体的墙在 _contacts 里记）
func _wall_begin(st: PhysicsDirectBodyState3D) -> void:
	_w_dvn = 0.0
	_w_away = Vector3.ZERO
	_w_new = wall_touch_t <= 0.0
	var lv := st.linear_velocity
	_w_sp0 = Vector2(lv.x, lv.z).length()

# 这一步所有墙接触加起来（v2.12 §1）：
# - 撞击 = 新接触（之前 0.12 秒内没有墙接触）或这一步 hit ≥ 6（只靠弯道曲率到不了，是真撞上了凸出的墙角）：
#   才扣速、失速、起飞（按 hit = Δvn 之和，0.15 秒冷却）。持续贴墙每步的 hit 随帧率变，不算撞击；
# - 墙摩擦：不算撞击的步（持续贴墙）把 Δvn × WALL_FRIC（1.0）从水平切向速度里扣（最多扣到 0），不受 hit 阈值和冷却限制；
#   算作撞击的那一步不扣（撞击扣速已经算了这一下，两样都扣是重复罚：144 km/h、18° 撞墙会只剩约 23 km/h，不扣约 67 km/h）；
# - 擦墙减速 6 m/s² 在 _after_walls（wall_touch_t）
func _wall_end(st: PhysicsDirectBodyState3D) -> void:
	if _w_dvn <= 0.0:
		return
	wall_steps += 1
	var away := Vector3(_w_away.x, 0.0, _w_away.z)
	away = away.normalized() if away.length() > 0.001 else Vector3.ZERO
	if _w_new or _w_dvn >= 6.0:
		wall_impacts += 1
		_wall_penalty(st, _w_dvn, _w_sp0, away)
		return
	var lv := st.linear_velocity
	var hv := Vector3(lv.x, 0.0, lv.z)
	var tv := hv - away * hv.dot(away)
	var tl := tv.length()
	if tl > 0.001:
		var cut := minf(WALL_FRIC * _w_dvn, tl)
		hv -= tv * (cut / tl)
		st.linear_velocity = Vector3(hv.x, lv.y, hv.z)
		wall_fric_sum += cut

func _walls(st: PhysicsDirectBodyState3D) -> void:
	var xf := st.transform
	if free_roam:
		# 训练场四周
		if bounds.size.x <= 0.0:
			return
		var lo := bounds.position
		var hi := bounds.end
		var n := Vector3.ZERO
		if xf.origin.x < lo.x:
			n.x = 1.0
			xf.origin.x = lo.x
		elif xf.origin.x > hi.x:
			n.x = -1.0
			xf.origin.x = hi.x
		if xf.origin.z < lo.y:
			n.z = 1.0
			xf.origin.z = lo.y
		elif xf.origin.z > hi.y:
			n.z = -1.0
			xf.origin.z = hi.y
		if n != Vector3.ZERO:
			st.transform = xf
			_wall_response(st, n.normalized(), xf.origin)
		return
	if track == null or wall_lat <= 0.0:
		return
	track.query(xf.origin, hint)
	hint = track.q_i
	# 车身四角离中心线的最大横偏：按车头夹角估
	var f := xf.basis.x
	var rel := Vector2(f.x, f.z)
	var r := Vector2(-track.q_dir.y, track.q_dir.x)
	var ext := absf(rel.dot(r)) * 2.05 + absf(rel.dot(track.q_dir)) * 0.92
	var lim2 := wall_lat - ext
	if absf(track.q_lat) > lim2:
		var sg := signf(track.q_lat)
		var over := absf(track.q_lat) - lim2
		var n2 := Vector3(-r.x * sg, 0, -r.y * sg)
		xf.origin += n2 * over
		st.transform = xf
		_wall_response(st, n2, xf.origin - n2 * ext)

# 虚拟护墙 / 游乐场边界：法向速度反弹，记进这一步的墙接触（惩罚和墙摩擦在 _wall_end 里按总和算）
func _wall_response(st: PhysicsDirectBodyState3D, n: Vector3, pos: Vector3) -> void:
	var v := st.linear_velocity
	var vn := v.dot(n)
	if vn >= 0.0:
		return
	if cx_pinball > 0.0:
		# 弹球护墙（随机效果 pinball）：法向速度反弹 × restitution、切向不变；不记进这一步的墙接触（不扣速、不失速、不起飞、没有贴墙摩擦）
		st.linear_velocity = v - n * vn * (1.0 + cx_pinball)
		cx_bounces += 1
		cx_bounce_at = pos
		return
	if bag_t > 0.0:
		# 安全气囊（规格14 §8.2 35）：法向按 bag_rest 弹开、切向扣 bag_fric × 法向变化；不记进这一步的墙接触（不扣速、不失速、不起飞）
		_bag_bounce(st, n, -vn)
		return
	wall_touch_t = 0.12
	v -= n * vn * 1.08
	var hit := -vn
	st.linear_velocity = v
	_w_dvn += hit
	_w_away += n * hit
	if hit > 1.2:
		assist_t = 0.45
		if hit > 5.0:
			drift_on = false
			sim_free = false
		if wall_hit_cd <= 0.0:
			wall_hit_cd = 0.12
			impact.emit(hit, pos, false)
	_wall_turn(st, n, hit)

# 车头顺着墙拧（n = 离墙方向，朝车这边）：虚拟护墙和碰撞体的墙（_contacts）一样
func _wall_turn(st: PhysicsDirectBodyState3D, n: Vector3, hit: float) -> void:
	var f := st.transform.basis.x
	var t := (f - n * f.dot(n))
	if t.length() > 0.2 and absf(f.dot(n)) > 0.05 and f.dot(n) < 0.0:
		var e := f.cross(t.normalized())
		st.angular_velocity += Vector3(0, e.y, 0) * clampf(hit * 0.35, 0.0, 1.6)

# 安全气囊弹开（n = 离墙的法线，into = 撞墙前朝墙的速度 > 0）：法向速度至少 bag_rest × into 往外，
# 切向（水平）扣 bag_fric × 法向速度的变化（(1 + bag_rest) × into），最多扣到 0
func _bag_bounce(st: PhysicsDirectBodyState3D, n: Vector3, into: float) -> void:
	if into <= 0.0:
		return
	var v := st.linear_velocity
	var vn := v.dot(n)
	if vn < bag_rest * into:
		v += n * (bag_rest * into - vn)
	var nh := Vector3(n.x, 0.0, n.z)
	nh = nh.normalized() if nh.length() > 0.01 else Vector3.ZERO
	var hv := Vector3(v.x, 0.0, v.z)
	var tv := hv - nh * hv.dot(nh)
	var tl := tv.length()
	if tl > 0.001:
		v -= tv * (minf(bag_fric * (1.0 + bag_rest) * into, tl) / tl)
	st.linear_velocity = v
	if into > 0.5:
		bag_hits += 1

func _contacts(st: PhysicsDirectBodyState3D) -> void:
	var now := Time.get_ticks_msec() * 0.001
	# 这一步有没有“车身侧面撞上、车正往里开”的墙接触。只碰到车底那一层的（跳台棱边、路面接缝）、
	# 或者车正离开的（车尾压过跳台尾巴）都不是撞墙；有一个侧面接触，这一步所有墙接触才一起算
	var side := false
	var bounced := false
	for i in st.get_contact_count():
		if _wall_kind(st, i) == 2:
			side = true
			break
	# 这一步碰撞体墙的 hit（规格14 §1.1 / §2.3：护栏碰撞带、陡坡、障碍都走这套撞墙结算，和虚拟护墙 / 游乐场边界一个口径）：
	# 引擎报的接触冲量 / 质量之和（Jolt 的接触冲量是估算值，擦着撞上时只有实际法向速度的一小半，撞了也不扣速）
	# 和撞墙前朝墙的速度（_v_prev 在离墙方向上的分量 = _wall_response 的 hit；同一步几个接触点算同一个车速，取最大不累加）取大的
	var w_any := false
	var w_imp := 0.0
	var w_into := 0.0
	var w_dir := Vector3.ZERO
	for i in st.get_contact_count():
		var o := st.get_contact_collider_object(i)
		var iv := st.get_contact_impulse(i)
		var imp := iv.length() / MASS
		if o is RigidBody3D:
			if imp > 0.12 and now - last_hit > 0.06:
				last_hit = now
				impact.emit(imp, st.get_contact_collider_position(i), true)
		elif o is StaticBody3D:
			var n := st.get_contact_local_normal(i)
			var kind := _wall_kind(st, i)
			var into := 0.0
			if kind > 0:
				into = maxf(-_v_prev.dot(_wall_nh(st, i, n)), 0.0)
			# 墙（v2.12 §1）：见 _wall_kind
			if side and kind > 0:
				var hn := absf(iv.dot(n)) / MASS
				if cx_pinball > 0.0:
					# 弹球护墙：反弹后的法向速度 = restitution × 撞墙前一帧朝墙的速度（_v_prev；不按这一步的接触冲量算，冲量随帧率变）。
					# 换掉法向分量（同一步几个接触点重复算也是同一个结果），切向不变；不算撞墙、没有墙摩擦
					var nh := _wall_nh(st, i, n)
					if into > 0.0:
						var vb := st.linear_velocity
						st.linear_velocity = vb - nh * vb.dot(nh) + nh * (cx_pinball * into)
						if not bounced and into > 0.5:
							bounced = true
							cx_bounces += 1
							cx_bounce_at = st.get_contact_collider_position(i)
				elif bag_t > 0.0:
					# 安全气囊：同弹球护墙按撞墙前一帧朝墙的速度弹开（× bag_rest），不算撞墙；这一步只弹一次（几个接触点不重复扣切向）
					var nb := _wall_nh(st, i, n)
					var into_b := -_v_prev.dot(nb)
					if into_b > 0.0 and not bounced:
						bounced = true
						_bag_bounce(st, nb, into_b)
				else:
					w_any = true
					w_imp += hn
					w_into = maxf(w_into, into)
					w_dir += _wall_nh(st, i, n) * maxf(hn, into)
			# 撞击提示 / 断漂移：算作撞墙的接触按冲量和朝墙速度取大的（同上，Jolt 的冲量偏小）；弹球护墙、车底碰到的棱照旧按冲量
			var strength := imp
			if side and kind > 0 and cx_pinball <= 0.0:
				strength = maxf(imp, into)
			if absf(n.y) < 0.6 and strength > 0.8:
				assist_t = 0.4
				if strength > 4.0:
					drift_on = false
					sim_free = false
				if wall_hit_cd <= 0.0:
					wall_hit_cd = 0.15
					impact.emit(strength, st.get_contact_collider_position(i), false)
	if w_any:
		var hit := maxf(w_imp, w_into)
		var away := Vector3(w_dir.x, 0.0, w_dir.z)
		away = away.normalized() if away.length() > 0.0001 else Vector3.ZERO
		wall_touch_t = 0.12
		_w_dvn += hit
		_w_away += away * hit
		if away != Vector3.ZERO:
			# 同虚拟护墙（_wall_response）：这一步朝墙的速度去掉（× 1.08 稍微弹开），引擎不用再顶一大下。不去掉的话车头还朝着墙时
			# _drive 每步把速度转回朝墙，下一步的朝墙速度（_v_prev）和接触冲量又算一遍墙摩擦，100 km/h 斜 18° 擦 1 m 高的护栏带会被磨到停
			#（v214-int 第一轮 CI 的 racetest：碰撞带 0 km/h、同位置虚拟边界 57 km/h）
			var vb := st.linear_velocity
			var vn := vb.dot(away)
			if vn < 0.0:
				st.linear_velocity = vb - away * vn * 1.08
			# 和虚拟护墙一样车头顺着墙拧（不然车头一直朝墙里，每步的朝墙速度都算墙摩擦，比虚拟护墙罚得重）
			_wall_turn(st, away, hit)

# 一个接触是不是撞墙：0 不是；1 墙面但只碰到车底那一层；2 车身侧面碰到的墙。条件（v2.12 §1）：
# - 和车所在面的法线夹角大（ground_up：着地时是路面法线，离地时就是车身朝上方向，所以空中撞墙也算；
#   翻滚环、半管里车身蹭到的是路面，不算撞墙——只按世界竖直判会把环面当成墙，被墙摩擦打下环），
#   并且对世界竖直方向也是侧面（|n.y| < 0.6：车身倾斜时碗沿、半管底的折角面不算墙）；
# - 车是往墙里开的：去掉这个接触自己的冲量，接触前的速度朝着墙（车尾压过跳台尾巴、车后面的棱不算）；
# - 接触点在车身碰撞盒底面往上 10 cm 以内的算“车底”（墙撞的是车身侧面，车底只会碰到跳台棱边、路面接缝）
func _wall_kind(st: PhysicsDirectBodyState3D, i: int) -> int:
	if not (st.get_contact_collider_object(i) is StaticBody3D):
		return 0
	var n := st.get_contact_local_normal(i)
	if absf(n.dot(ground_up)) >= 0.6 or absf(n.y) >= 0.6:
		return 0
	var nh := _wall_nh(st, i, n)
	# 接触前的离墙速度 = 现在的 − 这个接触给车的冲量 / 质量。接触冲量总是把车往离墙方向推，取绝对值（不依赖引擎冲量正负号的约定）。
	# Jolt 的接触冲量是估算值（擦着撞上时偏小），再看撞墙前一步结束时的车速（_v_prev，引擎解碰撞之前）：两个有一个朝着墙就算往墙里开
	var pre := minf(st.linear_velocity.dot(nh) - absf(st.get_contact_impulse(i).dot(nh)) / MASS, _v_prev.dot(nh))
	if pre >= 0.0:
		return 0
	var xf := st.transform
	var h := (st.get_contact_local_position(i) - xf.origin).dot(xf.basis.y.normalized())
	return 2 if h > BODY_LOW else 1

# 离墙方向 = 接触法线的水平分量（|n.y| < 0.6，水平分量不会太短），正负号按“车心 − 接触点”定成朝车这边。
# 不直接用“车心 − 接触点”：只有一个车角擦墙时它和墙面法线能差 60° 以上，墙摩擦按它分解切向会把车往墙里推
func _wall_nh(st: PhysicsDirectBodyState3D, i: int, n: Vector3) -> Vector3:
	var nh := Vector3(n.x, 0.0, n.z).normalized()
	var aw := st.transform.origin - st.get_contact_collider_position(i)
	if nh.dot(Vector3(aw.x, 0.0, aw.z)) < 0.0:
		nh = -nh
	return nh

# ------------------------------------------------------------------ 手动挡
# 自动漂移自己选挡（同 UE），只有玩家开车时按手动
func manual_on() -> bool:
	return manual and auto == null

func shift_up() -> void:
	if locked or not manual_on() or reverse or gear >= 6:
		return
	gear += 1
	shift_t = 0.22

func shift_down() -> void:
	if locked or not manual_on() or reverse or gear <= 1:
		return
	# 规格15 §6（FH6 的离合踢，Windows 版 ShiftDown 同）：高转速（> 55%）降挡记下时刻，专业档打着方向给油时会甩尾；转速太低才降挡的不算
	if rpm > 0.55 * RPM_MAX:
		_down_ago = 0.0
	gear -= 1
	shift_t = 0.18

# 这一挡按车速算的转速比例（0..1.05，1 = 红线）
func gear_load() -> float:
	if gear < 1:
		return 0.0
	var top: float = performance.top * cx_top * it_top
	return clampf(kmh / maxf(top, 1.0) / float(GEAR_RATIOS[mini(gear, 6)]), 0.0, 1.05)

# 手动挡的油门系数（UE UpdateHandling 的手动段）：转速 3600 以下没劲（最少 25%），顶到红线断油；换挡那一下也断一下
func _manual_k() -> float:
	if not manual_on() or reverse:
		return 1.0
	if gear_load() >= 0.985:
		return 0.0
	var k := clampf(rpm / 3600.0, 0.25, 1.0)
	return k * (0.35 if shift_t > 0.1 else 1.0)

# HUD 的换挡提示（同 UE ShiftHint）：1 升挡、−1 降挡、0 没有
func shift_hint() -> int:
	if not manual_on() or reverse or gear <= 0:
		return 0
	var u := rpm / RPM_MAX
	if gear < 6 and u > 0.90:
		return 1
	if gear > 1 and u < 0.30 and in_throttle > 0.4:
		return -1
	return 0

# ------------------------------------------------------------------ 发动机（声音和转速表用）
func _engine(dt: float) -> void:
	var top: float = performance.top
	var ratios := GEAR_RATIOS
	shift_t = maxf(0.0, shift_t - dt)
	var r := kmh / top
	if reverse:
		gear = -1
		rpm = lerpf(rpm, 1200.0 + kmh * 110.0, 1.0 - exp(-8.0 * dt))
		return
	if gear < 1:
		gear = 1
	if manual_on():
		# 手动：不自动换挡，转速按这一挡的车速算（漂移空转时照样往上走），到红线就顶住
		var mt := gear_load()
		var mw := lerpf(1500.0, RPM_MAX, mt)
		if gear == 1 and kmh < 20.0:
			mw = maxf(mw, 1000.0 + in_throttle * 3800.0)
		if (drift_on or sim_free) and in_throttle > 0.3:
			mw = maxf(mw, minf(RPM_MAX, mw + 900.0 * in_throttle))
		mw = maxf(900.0, mw - (900.0 if shift_t > 0.12 else 0.0))
		rpm = lerpf(rpm, minf(mw, RPM_MAX * 1.01), 1.0 - exp(-11.0 * dt))
		boost = lerpf(boost, in_throttle * clampf((rpm - 2400.0) / 5000.0, 0.0, 1.0), 1.0 - exp(-4.0 * dt))
		return
	var lo: float = ratios[gear - 1] * 0.82
	var hi: float = ratios[gear]
	if shift_t <= 0.0:
		if r > hi * 0.97 and gear < 6 and (grounded > 0):
			gear += 1
			shift_t = 0.28
		elif r < lo and gear > 1:
			gear -= 1
			shift_t = 0.22
	var t := clampf(r / float(ratios[gear]), 0.0, 1.05)
	var want := lerpf(1500.0, 7800.0, t)
	if gear == 1 and kmh < 20.0:
		want = maxf(want, 1000.0 + in_throttle * 3800.0)
	if drift_on or sim_free:
		want = maxf(want, 5200.0 + 2200.0 * in_throttle)
	if grounded == 0 and in_throttle > 0.3:
		want = 7600.0
	want = maxf(900.0, want - (900.0 if shift_t > 0.15 else 0.0))
	rpm = lerpf(rpm, want, 1.0 - exp(-11.0 * dt))
	boost = lerpf(boost, in_throttle * clampf((rpm - 2400.0) / 5000.0, 0.0, 1.0), 1.0 - exp(-4.0 * dt))

func _wheels_auto(dt: float) -> void:
	var f := auto.xf.basis.x
	var vf := auto.vel.dot(f)
	wheel_spin_f = vf
	wheel_spin_r = lerpf(wheel_spin_r, vf + 8.0 * auto.throttle * skid, 1.0 - exp(-12.0 * dt))
	for i in 4:
		wheel_comp[i] = 0.0
		wheel_on[i] = 1
		wheel_hit[i] = auto.xf * _wl[i]

# ------------------------------------------------------------------ 画面
func visual_xf() -> Transform3D:
	return _prev.interpolate_with(_cur, Engine.get_physics_interpolation_fraction())

func visual_vel() -> Vector3:
	return auto.vel if auto != null else linear_velocity

func _process(dt: float) -> void:
	var xf := visual_xf()
	# 随机效果“巨无霸 / 迷你车”、道具“铁砧压扁 / 万雷缩小”：只缩放外观（碰撞盒不变）；原点在车底，放大从地面往上长
	var lk := Vector3.ONE
	if thunder_t > 0.0:
		lk *= _thn_shrink
	if squash_t > 0.0:
		lk.y *= _squash_k
	_look_cur = _look_cur.lerp(lk, 1.0 - exp(-14.0 * dt)) if _look_cur.distance_to(lk) > 0.002 else lk
	it_look = _look_cur
	# 随机效果：纸片车按轴压扁（cx_look_v）、反重力悬浮整个外观抬高（cx_lift）
	var sv := it_look * look_scale * cx_look_v
	if sv != Vector3.ONE or cx_lift != 0.0:
		vis.global_transform = Transform3D(xf.basis * Basis.from_scale(sv), xf.origin + xf.basis.y * cx_lift)
	else:
		vis.global_transform = xf
	if wheel_pivots.size() < 4:
		return
	var rf: float = info["rf"]
	var rr: float = info["rr"]
	wheel_rot[0] = fmod(wheel_rot[0] + wheel_spin_f / rf * dt, TAU)
	wheel_rot[1] = fmod(wheel_rot[1] + wheel_spin_r / rr * dt, TAU)
	# 大脚怪：车身外观抬高、轮子放大（轮心跟着抬，轮底贴地）；反重力悬浮：轮子横过来
	if body_mesh != null:
		body_mesh.position.y = cx_body_lift
	var wk := cx_wheel_k * it_wheel_k          # 全地形的粗齿胎（规格14 §8.2 38）乘在大脚怪上
	for i in 4:
		var pv := wheel_pivots[i]
		var base: float = info["wheels"][i][1]
		if wk != 1.0:
			base += (wk - 1.0) * (rf if i < 2 else rr)
		pv.position.y = lerpf(pv.position.y, base + clampf(wheel_comp[i], -0.09, 0.10), 1.0 - exp(-30.0 * dt))
		pv.scale = Vector3.ONE * wk
		pv.rotation.x = PI * 0.5 if cx_wheel_flat else 0.0
		if i < 2:
			pv.rotation.y = lerp_angle(pv.rotation.y, -steer_vis, 1.0 - exp(-22.0 * dt))
		wheels[i].rotation.z = -wheel_rot[0 if i < 2 else 1]
	# 车身侧倾、俯仰（纯视觉）
	if Gfx.real:
		# v2.15 R9（lean.gd）：横向加速度 = 车速 × 行进方向的转速，纵向 = accel_f；弹簧阻尼去追，绕外侧车轮 / 前后轴附近转
		lean.step(accel_f, speed * deg_to_rad(path_rate), dt)
		body_mesh.transform = lean.xform(_wl[0].x, _wl[2].x, absf(_wl[0].z), cx_body_lift + kit_lift)
	else:
		body_mesh.position = Vector3(0.0, cx_body_lift + kit_lift, 0.0)
		var roll := clampf(deg_to_rad(path_rate) * speed * 0.0022, -0.045, 0.045)
		var pit := clampf(-accel_f * 0.0016, -0.02, 0.022)
		body_mesh.rotation = body_mesh.rotation.lerp(Vector3(-roll, 0, -pit), 1.0 - exp(-7.0 * dt))
	if _crush != Vector4.ZERO:
		body_mesh.scale = Vector3(1.0 - _crush.x - _crush.y, 1.0, 1.0 - _crush.z - _crush.w)
		body_mesh.position += _crush_shift
	var tail := Mats.tail_energy(in_brake > 0.1 and not locked, head_l.visible)
	var current: float = mats.Tail.emission_energy_multiplier
	if not is_equal_approx(current, tail):
		mats.Tail.emission_energy_multiplier = tail if absf(current - tail) < 0.001 else lerpf(current, tail, 1.0 - exp(-20.0 * dt))
		update_lamp_glow()
	# 贴地阴影片
	if grounded > 0 and vis.visible:
		var wet := 0.0
		if road_wheels >= 2 and reflection_world != null and cx_lift == 0.0:
			wet = reflection_world.car_reflection(xf.origin)
		blob.place(xf.origin, ground_up, xf.basis.x, sv, wet, mats)
	else:
		blob.visible = false
	if head_l and head_l.visible:
		head_l.global_transform = Transform3D(xf.basis * Basis(Vector3.UP, -PI * 0.5), xf * Vector3(-0.8, 5.6, 0)) * Transform3D(Basis(Vector3.RIGHT, -0.25), Vector3.ZERO)
