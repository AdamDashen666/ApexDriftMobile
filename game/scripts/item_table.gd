# 自动生成，不要手改：改 tools/net/items.json（UE 工程 Tools/net/ 的副本）后运行 python scripts/gen_item_table.py
# 联机道具总表（规则见 tools/net/LAN_PROTOCOL.md“道具”和 tools/SPEC_v2.13.md §1）。Godot / UE / Python 参考端用同一份数值，
# --itemtest 开头逐项和 items.json 比对。权重 w = [a, b] → a + b·f（f = (名次 − 1) / max(1, 人数 − 1)，负数按 0）
class_name ItemTable

const VERSION := 2
const CONTENT := "2.13"
const IDS := ["nitro", "oil", "mine", "pulse", "shield", "mega_nitro", "spring", "ghost", "star", "warp", "tow", "spikes", "glue", "fake_box", "barrier", "smoke", "missile", "ice_shot", "rewind", "anvil", "thunder", "ink_bomb", "emp", "bowling", "twister"]
const NAMES := {"nitro": "氮气", "oil": "油渍", "mine": "震荡雷", "pulse": "冲击波", "shield": "护盾", "mega_nitro": "超级氮气", "spring": "弹簧跳", "ghost": "幽灵", "star": "无敌星", "warp": "瞬移", "tow": "牵引光束", "spikes": "钉刺带", "glue": "胶水", "fake_box": "假道具箱", "barrier": "路障墙", "smoke": "烟幕弹", "missile": "追踪导弹", "ice_shot": "冰冻弹", "rewind": "时光弹", "anvil": "天降铁砧", "thunder": "万雷", "ink_bomb": "墨汁弹", "emp": "电磁脉冲", "bowling": "保龄球", "twister": "小旋风"}
const DESCS := {"nitro": "1.8 秒推背加速", "oil": "往身后放一滩油，压上去会打滑", "mine": "往身后放一颗震荡雷", "pulse": "向身后打出冲击波", "shield": "8 秒内挡掉一次道具", "mega_nitro": "3.5 秒超强加速，能冲过极速", "spring": "原地弹起，跳过障碍和车", "ghost": "5 秒穿过车辆、免疫一切道具", "star": "6 秒无敌加速，撞飞碰到的车", "warp": "瞬间传送到前方 70 米", "tow": "把你拉向前一名（最多 4 秒）", "spikes": "身后铺钉刺带，压过的车爆胎", "glue": "身后放胶水，进去的车被黏住", "fake_box": "放一个假道具箱，谁碰谁炸", "barrier": "身后立一道路障墙", "smoke": "身后放大团烟幕，挡住后车视线", "missile": "导弹追打前一名", "ice_shot": "冻住前一名 2 秒", "rewind": "把前一名送回 80 米", "anvil": "铁砧砸向第一名", "thunder": "雷劈所有排在你前面的人", "ink_bomb": "墨汁糊住所有对手的屏幕", "emp": "45 米内的车全部断电", "bowling": "沿赛道向前滚出巨型保龄球", "twister": "向身后放出一股小旋风"}

const ITEMS := [
	{"id": "nitro", "name": "氮气", "desc": "1.8 秒推背加速", "cls": "self", "w": [6, 14], "bit": 0, "bit_window_s": 4.5, "p": {"acc": 9, "dur": 1.8, "cap_top": 1.08}, "relax": {}},
	{"id": "oil", "name": "油渍", "desc": "往身后放一滩油，压上去会打滑", "cls": "drop", "w": [10, -6], "p": {"back": 6, "radius": 2.6, "ttl": 25, "spin_s": 1.3, "speed_mul": 0.7, "yaw_deg": 240}, "relax": {}},
	{"id": "mine", "name": "震荡雷", "desc": "往身后放一颗震荡雷", "cls": "drop", "w": [9, -6], "p": {"back": 5.5, "radius": 1.8, "arm": 0.6, "ttl": 30, "speed_mul": 0.45, "vy": 4.5, "no_throttle": 1.0, "yaw_deg": 90}, "relax": {}},
	{"id": "pulse", "name": "冲击波", "desc": "向身后打出冲击波", "cls": "area", "w": [6, 2], "p": {"near": 2, "far": 34, "lat0": 7, "lat_k": 0.15, "dy": 6, "speed_mul": 0.65, "no_throttle": 0.9}, "relax": {}},
	{"id": "shield", "name": "护盾", "desc": "8 秒内挡掉一次道具", "cls": "self", "w": [9, -5], "bit": 1, "bit_window_s": 11.5, "p": {"dur": 8}, "relax": {}},
	{"id": "mega_nitro", "name": "超级氮气", "desc": "3.5 秒超强加速，能冲过极速", "cls": "self", "w": [1, 9], "bit": 3, "bit_window_s": 7, "p": {"acc": 14, "dur": 3.5, "cap_top": 1.25, "fov": 12}, "relax": {"speed": 1.35, "window_s": 6.5}},
	{"id": "spring", "name": "弹簧跳", "desc": "原地弹起，跳过障碍和车", "cls": "self", "w": [4, 1], "p": {"vy": 10}, "relax": {"air": true, "window_s": 4}},
	{"id": "ghost", "name": "幽灵", "desc": "5 秒穿过车辆、免疫一切道具", "cls": "self", "w": [4, 2], "bit": 5, "bit_window_s": 8, "p": {"dur": 5, "alpha": 0.35}, "relax": {}},
	{"id": "star", "name": "无敌星", "desc": "6 秒无敌加速，撞飞碰到的车", "cls": "self", "w": [0, 6], "bit": 4, "bit_window_s": 9.5, "p": {"dur": 6, "top": 1.15, "acc": 1.3, "hit_r": 4.2, "hit_dy": 2.5, "victim_speed": 0.6, "victim_vy": 5, "victim_side": 6, "victim_yaw": 1.5, "victim_no_throttle": 0.8, "cooldown": 1.5}, "relax": {"speed": 1.25, "window_s": 9}},
	{"id": "warp", "name": "瞬移", "desc": "瞬间传送到前方 70 米", "cls": "self", "w": [1, 6], "p": {"dist": 70, "finish_margin": 30}, "relax": {"teleport": true, "window_s": 3}},
	{"id": "tow", "name": "牵引光束", "desc": "把你拉向前一名（最多 4 秒）", "cls": "self", "w": [0, 6], "bit": 3, "bit_window_s": 7, "p": {"max_s": 4, "acc": 11, "stop_gap": 10, "cap_top": 1.2, "max_gap": 300}, "relax": {"speed": 1.3, "window_s": 7}},
	{"id": "spikes", "name": "钉刺带", "desc": "身后铺钉刺带，压过的车爆胎", "cls": "drop", "w": [7, -5], "p": {"back": 6, "width": 9, "depth": 1.2, "ttl": 20, "speed_mul": 0.65, "top": 0.7, "acc": 0.6, "dur": 4, "shake": 0.8}, "relax": {}},
	{"id": "glue", "name": "胶水", "desc": "身后放胶水，进去的车被黏住", "cls": "drop", "w": [6, -4], "p": {"back": 6, "radius": 4.5, "ttl": 18, "cap_v": 13, "linger": 0.8}, "relax": {}},
	{"id": "fake_box", "name": "假道具箱", "desc": "放一个假道具箱，谁碰谁炸", "cls": "drop", "w": [7, -5], "p": {"back": 7, "radius": 2.4, "ttl": 40, "speed_mul": 0.5, "vy": 7, "yaw": 2, "no_throttle": 1.0}, "relax": {}},
	{"id": "barrier", "name": "路障墙", "desc": "身后立一道路障墙", "cls": "drop", "w": [6, -4], "p": {"back": 9, "width": 8, "height": 1.4, "ttl": 15, "hit_k": 0.6}, "relax": {}},
	{"id": "smoke", "name": "烟幕弹", "desc": "身后放大团烟幕，挡住后车视线", "cls": "drop", "w": [5, -3], "p": {"back": 10, "radius": 14, "height": 10, "ttl": 9, "fade": 3, "opacity": 0.85}, "relax": {}},
	{"id": "missile", "name": "追踪导弹", "desc": "导弹追打前一名", "cls": "target", "target": "ahead1", "w": [3, 5], "p": {"flight": 1.0, "speed_mul": 0.35, "vy": 8, "yaw": 2, "no_throttle": 1.2}, "relax": {}},
	{"id": "ice_shot", "name": "冰冻弹", "desc": "冻住前一名 2 秒", "cls": "target", "target": "ahead1", "w": [3, 3], "p": {"flight": 0.6, "freeze": 2.0}, "relax": {}},
	{"id": "rewind", "name": "时光弹", "desc": "把前一名送回 80 米", "cls": "target", "target": "ahead1", "w": [1, 5], "p": {"flight": 0.6, "back": 80, "keep_speed": 0.5}, "relax": {}, "victim_relax": {"teleport": true, "window_s": 4}},
	{"id": "anvil", "name": "天降铁砧", "desc": "铁砧砸向第一名", "cls": "target", "target": "leader", "w": [0, 4], "p": {"fall": 0.8, "height": 30, "speed_mul": 0.3, "no_throttle": 1.5, "squash": 0.35, "squash_s": 2.5}, "relax": {}},
	{"id": "thunder", "name": "万雷", "desc": "雷劈所有排在你前面的人", "cls": "target", "target": "ahead_all", "w": [0, 4], "p": {"delay": 0.3, "shrink": 0.5, "dur": 5, "top": 0.7, "acc": 0.7, "speed_mul": 0.75, "no_throttle": 0.6}, "relax": {}},
	{"id": "ink_bomb", "name": "墨汁弹", "desc": "墨汁糊住所有对手的屏幕", "cls": "target", "target": "others", "w": [2, 3], "p": {"delay": 0.2, "dur": 5, "cover": 0.35}, "relax": {}},
	{"id": "emp", "name": "电磁脉冲", "desc": "45 米内的车全部断电", "cls": "area", "w": [4, 1], "p": {"radius": 45, "dy": 8, "expand": 0.5, "power_off": 2.2, "speed_mul": 0.8}, "relax": {}},
	{"id": "bowling", "name": "保龄球", "desc": "沿赛道向前滚出巨型保龄球", "cls": "track", "w": [4, 2], "p": {"speed": 95, "max_s": 5, "radius": 1.6, "hit_r": 3.2, "center_v": 0.5, "speed_mul": 0.4, "vy": 9, "yaw": 2.5, "no_throttle": 1.2}, "relax": {}},
	{"id": "twister", "name": "小旋风", "desc": "向身后放出一股小旋风", "cls": "track", "w": [5, -2], "p": {"speed": -30, "max_s": 6, "sway": 0.6, "period": 2, "hit_r": 4.5, "vy": 11, "speed_mul": 0.5, "yaw": 3, "no_throttle": 1.0}, "relax": {}},
]


static func find(id: String) -> Dictionary:
	for e in ITEMS:
		if e["id"] == id:
			return e
	return {}
