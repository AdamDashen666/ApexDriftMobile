# 自动生成，不要手改：改 tools/net/chaos_effects.json（UE 工程 Tools/net/ 的副本）后运行 python scripts/gen_chaos_table.py
# 随机效果总表（规则见 tools/net/CHAOS_EFFECTS.md 和 tools/SPEC_v2.13.md §2）。Godot / UE / Python 参考端用同一份数值，
# --chaostest 开头逐项和 chaos_effects.json 比对。race_only = 要赛道样条（自由驾驶不出）；items_only = 只在房间开了道具时出；
# min_players = 至少几个在赛的人；internal = 房主内部发的后续效果（bomb_pass / bomb_boom，不参加抽取、不进“最近抽过”）
class_name ChaosTable

const VERSION := 2
const CONTENT := "2.13"
const EVERY := 30.0
const ROULETTE := 3.0
const NO_REPEAT := 8
const RELAX_PAD := 3.0
const TELEPORT_GRACE := 2.0
const IDS := ["slow50", "rocket", "turbo_all", "shield_all", "leader_slow", "last_boost", "random_speed", "stall", "stuck_throttle", "no_brake", "pedal_swap", "nitro_rain", "reverse_steer", "heavy_steer", "twitchy", "ice", "glue", "drift_king", "drunk", "wobble", "spin", "lightning", "launch", "launch_all", "freeze", "ghost_all", "moon", "heavy", "pogo", "jump", "stop", "kick", "shockwave", "magnet", "tp_back", "tp_fwd", "swap", "flip", "mirror", "fog", "night", "tunnel", "fisheye", "topdown", "quake", "gray", "invisible", "giant", "tiny", "rainbow", "boost_pads", "jump_pads", "oil_field", "traffic", "narrow", "pinball", "tornado", "black_hole", "meteor", "light_trails", "police", "ufo", "bomb", "tether", "monster", "item_rain", "cannon", "parachute", "sideways", "hover", "decoys", "inferno", "sidecam", "rearview", "telephoto", "seasick", "ink", "glitch", "blizzard", "paper", "bomb_pass", "bomb_boom"]
const INTERNAL := ["bomb_pass", "bomb_boom"]

const EFFECTS := [
	{"id": "slow50", "name": "龟速", "target": "one", "dur": 30, "cat": "speed", "p": {"top": 0.5, "acc": 0.5}, "relax": {}},
	{"id": "rocket", "name": "火箭引擎", "target": "one", "dur": 30, "cat": "speed", "p": {"top": 6.0, "acc": 3.0, "flame": true, "ccd": true}, "relax": {"speed": 6.6}},
	{"id": "turbo_all", "name": "全员涡轮", "target": "all", "dur": 30, "cat": "speed", "p": {"top": 1.5, "acc": 1.5}, "relax": {"speed": 1.65}},
	{"id": "shield_all", "name": "全员护盾", "target": "all", "dur": 8, "cat": "speed", "p": {"shield": 8}, "relax": {}},
	{"id": "leader_slow", "name": "领跑税", "target": "leader", "dur": 30, "cat": "speed", "p": {"top": 0.7}, "relax": {}},
	{"id": "last_boost", "name": "落后补偿", "target": "last", "dur": 30, "cat": "speed", "p": {"top": 1.4, "acc": 1.6}, "relax": {"speed": 1.8}},
	{"id": "random_speed", "name": "忽快忽慢", "target": "all", "dur": 30, "cat": "speed", "p": {"every": 2.0, "min": 0.5, "max": 1.8}, "relax": {"speed": 2.0}},
	{"id": "stall", "name": "熄火", "target": "one", "dur": 4, "cat": "speed", "p": {"no_throttle": true}, "relax": {}},
	{"id": "stuck_throttle", "name": "油门卡死", "target": "one", "dur": 20, "cat": "speed", "p": {"full_throttle": true}, "relax": {}},
	{"id": "no_brake", "name": "刹车失灵", "target": "one", "dur": 25, "cat": "speed", "p": {"no_brake": true}, "relax": {}},
	{"id": "pedal_swap", "name": "油门刹车互换", "target": "one", "dur": 15, "cat": "speed", "p": {"swap_pedals": true}, "relax": {}},
	{"id": "nitro_rain", "name": "氮气雨", "target": "all", "dur": 30, "cat": "speed", "p": {"every": 3.0, "nitro": 1.0}, "relax": {"nitro": true}},
	{"id": "reverse_steer", "name": "方向反转", "target": "one", "dur": 20, "cat": "handling", "p": {"invert_steer": true}, "relax": {}},
	{"id": "heavy_steer", "name": "方向盘生锈", "target": "all", "dur": 30, "cat": "handling", "p": {"steer": 0.4}, "relax": {}},
	{"id": "twitchy", "name": "方向超灵敏", "target": "all", "dur": 30, "cat": "handling", "p": {"steer": 2.2}, "relax": {}},
	{"id": "ice", "name": "冰面", "target": "all", "dur": 30, "cat": "handling", "p": {"grip_lat": 0.35, "grip_long": 0.6, "road_tint": true}, "relax": {}},
	{"id": "glue", "name": "强力胶胎", "target": "all", "dur": 30, "cat": "handling", "p": {"grip_lat": 2.0, "no_drift": true}, "relax": {}},
	{"id": "drift_king", "name": "漂移之王", "target": "all", "dur": 30, "cat": "handling", "p": {"drift_charge": 2.0, "drift_push": 1.5}, "relax": {"speed": 1.2}},
	{"id": "drunk", "name": "醉驾", "target": "one", "dur": 20, "cat": "handling", "p": {"steer_wave": 0.35, "period": 1.7, "cam_sway": true}, "relax": {}},
	{"id": "wobble", "name": "轮子松了", "target": "one", "dur": 20, "cat": "handling", "p": {"every": 1.5, "side_kick": 2.0}, "relax": {}},
	{"id": "spin", "name": "原地陀螺", "target": "one", "dur": 2.5, "cat": "handling", "p": {"spin_deg": 300, "speed": 0.8}, "relax": {}},
	{"id": "lightning", "name": "雷击", "target": "leader", "dur": 0, "cat": "handling", "p": {"item_hit": "pulse"}, "relax": {}},
	{"id": "launch", "name": "飞天", "target": "one", "dur": 0, "cat": "physics", "p": {"vy": 16, "roll": 2.4}, "relax": {"air": true}},
	{"id": "launch_all", "name": "全体起飞", "target": "all", "dur": 0, "cat": "physics", "p": {"vy": 10}, "relax": {"air": true}},
	{"id": "freeze", "name": "冰冻", "target": "one", "dur": 5, "cat": "physics", "p": {"freeze": true, "ice_block": true}, "relax": {}},
	{"id": "ghost_all", "name": "幽灵车", "target": "all", "dur": 30, "cat": "physics", "p": {"ghost": true}, "relax": {}},
	{"id": "moon", "name": "月球重力", "target": "all", "dur": 30, "cat": "physics", "p": {"gravity": 0.3}, "relax": {"air": true}},
	{"id": "heavy", "name": "超重力", "target": "all", "dur": 30, "cat": "physics", "p": {"gravity": 2.2}, "relax": {}},
	{"id": "pogo", "name": "弹簧车", "target": "all", "dur": 20, "cat": "physics", "p": {"every": 1.2, "vy": 5}, "relax": {"air": true}},
	{"id": "jump", "name": "跳跳车", "target": "all", "dur": 30, "cat": "physics", "p": {"jump_vy": 7, "cooldown": 1.5}, "relax": {"air": true}},
	{"id": "stop", "name": "急刹", "target": "leader", "dur": 0, "cat": "physics", "p": {"speed": 0.1}, "relax": {}},
	{"id": "kick", "name": "弹射", "target": "last", "dur": 0, "cat": "physics", "p": {"add_speed": 25, "cap_top": 1.3}, "relax": {"speed": 1.4, "window_s": 5}},
	{"id": "shockwave", "name": "冲击波", "target": "center", "dur": 0, "cat": "physics", "p": {"radius": 25, "push": 10, "vy": 5}, "relax": {"air": true}},
	{"id": "magnet", "name": "磁铁", "target": "center", "dur": 30, "cat": "physics", "p": {"radius": 30, "pull": 4}, "relax": {"speed": 1.2}},
	{"id": "tp_back", "name": "时光倒流", "target": "leader", "dur": 0, "cat": "position", "p": {"dist": -80, "keep_speed": 0.5}, "relax": {"teleport": true}},
	{"id": "tp_fwd", "name": "传送门", "target": "last", "dur": 0, "cat": "position", "p": {"dist": 60, "keep_speed": 1.0, "finish_margin": 30}, "relax": {"teleport": true}},
	{"id": "swap", "name": "乾坤大挪移", "target": "two", "dur": 0, "cat": "position", "p": {"swap": true}, "relax": {"teleport": true, "speed": 1.4, "window_s": 5}},
	{"id": "flip", "name": "天旋地转", "target": "one", "dur": 15, "cat": "view", "p": {"flip_v": true}, "relax": {}},
	{"id": "mirror", "name": "镜像世界", "target": "one", "dur": 20, "cat": "view", "p": {"flip_h": true}, "relax": {}},
	{"id": "fog", "name": "大雾", "target": "all", "dur": 30, "cat": "view", "p": {"fog_m": 35}, "relax": {}},
	{"id": "night", "name": "黑夜", "target": "all", "dur": 30, "cat": "view", "p": {"light": 0.1, "headlights": true}, "relax": {}},
	{"id": "tunnel", "name": "管中窥豹", "target": "one", "dur": 20, "cat": "view", "p": {"radius": 0.28}, "relax": {}},
	{"id": "fisheye", "name": "鱼眼", "target": "all", "dur": 30, "cat": "view", "p": {"add_deg": 35, "max_h": 150}, "relax": {}},
	{"id": "topdown", "name": "上帝视角", "target": "one", "dur": 20, "cat": "view", "p": {"height": 35}, "relax": {}},
	{"id": "quake", "name": "地震", "target": "all", "dur": 15, "cat": "view", "p": {"shake_m": 0.4, "shake_deg": 3, "hz": 12, "every": 0.8, "vy": 1.5}, "relax": {"air": true}},
	{"id": "gray", "name": "黑白电影", "target": "all", "dur": 30, "cat": "view", "p": {"gray": true, "grain": true}, "relax": {}},
	{"id": "invisible", "name": "隐身", "target": "one", "dur": 25, "cat": "look", "p": {"invisible": true}, "relax": {}},
	{"id": "giant", "name": "巨无霸", "target": "one", "dur": 30, "cat": "look", "p": {"scale": 2.5}, "relax": {}},
	{"id": "tiny", "name": "迷你车", "target": "all", "dur": 30, "cat": "look", "p": {"scale": 0.45}, "relax": {}},
	{"id": "rainbow", "name": "彩虹车", "target": "all", "dur": 30, "cat": "look", "p": {"every": 0.25}, "relax": {}},
	{"id": "boost_pads", "name": "加速带", "target": "all", "dur": 25, "cat": "track", "race_only": true, "p": {"spacing": 140, "pad_len": 6, "boost": 16, "cap_top": 1.45, "cooldown": 1.0}, "relax": {"speed": 1.5}},
	{"id": "jump_pads", "name": "弹射跳台", "target": "all", "dur": 25, "cat": "track", "race_only": true, "p": {"spacing": 220, "offset": 70, "pad_len": 5, "vy": 9, "straight_r": 400, "straight_len": 150, "cooldown": 1.5}, "relax": {"air": true}},
	{"id": "oil_field", "name": "油田", "target": "all", "dur": 25, "cat": "track", "race_only": true, "p": {"spacing": 90, "radius": 2.6, "double_every": 3, "edge": 2.5, "cooldown": 2.0, "item_hit": "oil"}, "relax": {}},
	{"id": "traffic", "name": "早高峰", "target": "all", "dur": 25, "cat": "track", "race_only": true, "p": {"per_m": 220, "min": 12, "max": 36, "speed": 20, "lanes": [-0.55, 0.0, 0.55], "hit_long": 3.2, "hit_lat": 1.5, "close_v": 3, "speed_mul": 0.35, "vy": 3, "no_throttle": 0.8, "cooldown": 1.0}, "relax": {}},
	{"id": "narrow", "name": "赛道收窄", "target": "all", "dur": 20, "cat": "track", "race_only": true, "p": {"half": 0.45, "min_half": 3.5, "draw_m": 250}, "relax": {}},
	{"id": "pinball", "name": "弹球护墙", "target": "all", "dur": 20, "cat": "track", "p": {"restitution": 0.9}, "relax": {}},
	{"id": "tornado", "name": "龙卷风", "target": "all", "dur": 20, "cat": "track", "race_only": true, "p": {"ahead": 320, "speed": -16, "sway": 0.5, "period": 6, "pull_r": 26, "pull": 9, "spin": 1.2, "core_r": 7, "vy": 13, "swirl": 10, "speed_mul": 0.5, "cooldown": 2.5}, "relax": {"air": true, "speed": 1.3}},
	{"id": "black_hole", "name": "黑洞", "target": "all", "dur": 20, "cat": "track", "race_only": true, "p": {"ahead": 260, "height": 3.5, "radius": 4, "pull_r": 70, "pull": 12, "eat_r": 6, "back": 120, "keep_speed": 0.4, "cooldown": 3}, "relax": {"teleport": true, "speed": 1.3}},
	{"id": "meteor", "name": "流星雨", "target": "all", "dur": 20, "cat": "track", "p": {"every": 1.1, "first": 0.5, "lead_s": 1.6, "scatter": 9, "fall_s": 1.6, "hit_r": 5.5, "speed_mul": 0.55, "vy": 9, "yaw": 1.6, "hit_s": 1.0}, "relax": {"air": true}},
	{"id": "light_trails", "name": "光轮尾迹", "target": "all", "dur": 20, "cat": "track", "p": {"trail_s": 2.0, "sample": 0.05, "height": 1.1, "hit_r": 0.9, "min_age": 0.25, "speed_mul": 0.6, "yaw": 2.2, "no_throttle": 0.7, "cooldown": 1.0, "gap_m": 15}, "relax": {}},
	{"id": "police", "name": "警车追捕", "target": "leader", "dur": 25, "cat": "chase", "race_only": true, "p": {"behind": 220, "speed": 80, "lat_rate": 6, "catch_long": 4, "catch_lat": 2.5, "speed_mul": 0.1, "no_throttle": 2.0}, "relax": {}},
	{"id": "ufo", "name": "UFO 绑架", "target": "leader", "dur": 6, "cat": "chase", "p": {"height": 22, "stop_s": 0.6, "rise_s": 3.0, "rise_v": 3.5, "hold_s": 1.0, "spin": 1.0}, "relax": {"air": true}},
	{"id": "bomb", "name": "烫手山芋", "target": "one", "dur": 20, "cat": "chase", "min_players": 2, "p": {"pass_r": 5.5, "pass_dy": 3, "pass_back_s": 1.0, "check_s": 0.1}, "relax": {}},
	{"id": "tether", "name": "连体绳", "target": "two", "dur": 20, "cat": "chase", "race_only": true, "p": {"slack": 25, "k": 0.12, "max_acc": 9, "cap_top": 1.25}, "relax": {"speed": 1.3}},
	{"id": "monster", "name": "大脚怪", "target": "one", "dur": 20, "cat": "chase", "p": {"lift": 1.3, "wheel": 2.4, "crush_r": 4.0, "crush_dy": 3, "top": 1.1, "speed_mul": 0.5, "vy": 6, "yaw": 1.5, "no_throttle": 0.8, "cooldown": 1.5}, "relax": {"speed": 1.2}},
	{"id": "item_rain", "name": "道具雨", "target": "all", "dur": 0, "cat": "chase", "race_only": true, "items_only": true, "p": {}, "relax": {}},
	{"id": "cannon", "name": "人间大炮", "target": "last", "dur": 0, "cat": "action", "p": {"min_v": 40, "cap_top": 1.3, "vy": 16, "guide_deg_s": 60, "guide_s": 3.5}, "relax": {"speed": 1.4, "air": true, "window_s": 6}},
	{"id": "parachute", "name": "跳伞", "target": "one", "dur": 9, "cat": "action", "p": {"vy": 24, "min_fwd": 15, "gravity": 0.12, "max_sink": 3, "glide_v": 18, "steer_v": 6, "guide_deg_s": 45}, "relax": {"air": true}},
	{"id": "sideways", "name": "全员横着走", "target": "all", "dur": 20, "cat": "action", "p": {"min_kmh": 45, "angle": 40, "range": 15}, "relax": {"speed": 1.25}},
	{"id": "hover", "name": "反重力悬浮", "target": "all", "dur": 20, "cat": "action", "p": {"lift": 1.4, "grip_lat": 0.45, "top": 1.2, "acc": 1.2, "ground_immune": true}, "relax": {"speed": 1.3}},
	{"id": "decoys", "name": "分身术", "target": "one", "dur": 20, "cat": "action", "p": {"offsets": [[-8, -5], [-8, 5], [9, -5], [9, 5]], "wobble": 1.5, "hide_names": true}, "relax": {}},
	{"id": "inferno", "name": "地狱火", "target": "last", "dur": 20, "cat": "action", "p": {"top": 1.3, "acc": 1.6, "immune": true, "drop_every": 0.15, "fire_ttl": 2.5, "fire_r": 1.6, "speed_mul": 0.75, "no_throttle": 0.5, "cooldown": 1.0}, "relax": {"speed": 1.45}},
	{"id": "sidecam", "name": "横版过关", "target": "one", "dur": 15, "cat": "view", "p": {"dist": 22, "height": 2.5, "fov": 35}, "relax": {}},
	{"id": "rearview", "name": "倒视镜头", "target": "one", "dur": 10, "cat": "view", "p": {"ahead": 9, "height": 3}, "relax": {}},
	{"id": "telephoto", "name": "望远镜", "target": "one", "dur": 15, "cat": "view", "p": {"fov": 24, "dist": 30}, "relax": {}},
	{"id": "seasick", "name": "晕船", "target": "all", "dur": 20, "cat": "view", "p": {"roll_deg": 32, "roll_period": 3.5, "pitch_deg": 6, "pitch_period": 2.3, "tint": true}, "relax": {}},
	{"id": "ink", "name": "墨汁", "target": "all", "dur": 12, "cat": "view", "p": {"blobs_min": 6, "blobs_max": 9, "cover": 0.45, "fade_s": 4}, "relax": {}},
	{"id": "glitch", "name": "信号干扰", "target": "all", "dur": 15, "cat": "view", "p": {"every_min": 0.7, "every_max": 1.6, "burst_s": 0.35}, "relax": {}},
	{"id": "blizzard", "name": "暴风雪", "target": "all", "dur": 25, "cat": "view", "p": {"fog_m": 70, "gust_every_min": 2, "gust_every_max": 3, "gust_v": 3, "frost": true}, "relax": {}},
	{"id": "paper", "name": "纸片车", "target": "all", "dur": 20, "cat": "look", "p": {"width": 0.04}, "relax": {}},
	{"id": "bomb_pass", "name": "炸弹传递", "target": "one", "dur": 0, "cat": "chase", "internal": true, "p": {}, "relax": {}},
	{"id": "bomb_boom", "name": "炸弹爆炸", "target": "one", "dur": 0, "cat": "chase", "internal": true, "p": {"vy": 14, "side": 6, "speed_mul": 0.3, "yaw": 2.5, "no_throttle": 1.5}, "relax": {"air": true}},
]


static func find(id: String) -> Dictionary:
	for e in EFFECTS:
		if e["id"] == id:
			return e
	return {}

# 内部效果（不参加抽取、轮盘里也不出现）
static func internal(id: String) -> bool:
	return INTERNAL.has(id)
