# 自动生成，不要手改：改 UE 工程 Tools/net/chaos_effects.json 后运行 Tools/net/gen_chaos_table.py
# 随机效果总表（规则见 tools/net/CHAOS_EFFECTS.md）。Godot / UE / Python 参考端用同一份数值。
class_name ChaosTable

const VERSION := 1
const EVERY := 30.0
const ROULETTE := 3.0
const NO_REPEAT := 8
const RELAX_PAD := 3.0
const TELEPORT_GRACE := 2.0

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
]


static func find(id: String) -> Dictionary:
	for e in EFFECTS:
		if e["id"] == id:
			return e
	return {}
