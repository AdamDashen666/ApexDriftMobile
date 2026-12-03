# 自动生成，不要手改：改 tools/net/items.json（UE 工程 Tools/net/ 的副本）后运行 python scripts/gen_item_table.py
# 联机道具总表（规则见 tools/net/LAN_PROTOCOL.md“道具”、tools/SPEC_v2.13.md §1 和 tools/SPEC_v2.14.md §8）。Godot / UE / Python 参考端用同一份数值，
# --itemtest 开头逐项和 items.json 比对。权重 w = [a, b] → a + b·f（f = (名次 − 1) / max(1, 人数 − 1)，负数按 0；dud 是 [0, 0]，只会被恶作剧放进账本）
class_name ItemTable

const VERSION := 2
const CONTENT := "2.14"
const IDS := ["nitro", "oil", "mine", "pulse", "shield", "mega_nitro", "spring", "ghost", "star", "warp", "tow", "spikes", "glue", "fake_box", "barrier", "smoke", "missile", "ice_shot", "rewind", "anvil", "thunder", "ink_bomb", "emp", "bowling", "twister", "laser", "boomerang", "glove", "sticky", "harpoon", "sentry", "reflector", "undo", "cleanse", "airbag", "bullet", "zipline", "allterrain", "dash", "fan", "bumper", "cows", "remote", "steal", "prank", "dud"]
const NAMES := {"nitro": "氮气", "oil": "油渍", "mine": "震荡雷", "pulse": "冲击波", "shield": "护盾", "mega_nitro": "超级氮气", "spring": "弹簧跳", "ghost": "幽灵", "star": "无敌星", "warp": "瞬移", "tow": "牵引光束", "spikes": "钉刺带", "glue": "胶水", "fake_box": "假道具箱", "barrier": "路障墙", "smoke": "烟幕弹", "missile": "追踪导弹", "ice_shot": "冰冻弹", "rewind": "时光弹", "anvil": "天降铁砧", "thunder": "万雷", "ink_bomb": "墨汁弹", "emp": "电磁脉冲", "bowling": "保龄球", "twister": "小旋风", "laser": "激光", "boomerang": "回旋镖", "glove": "拳击手套", "sticky": "粘弹", "harpoon": "鱼叉", "sentry": "哨戒炮", "reflector": "反弹镜", "undo": "后悔药", "cleanse": "清障波", "airbag": "安全气囊", "bullet": "子弹头", "zipline": "滑索", "allterrain": "全地形", "dash": "侧闪", "fan": "大风扇", "bumper": "弹力蘑菇", "cows": "牛群", "remote": "遥控器", "steal": "顺手牵羊", "prank": "恶作剧", "dud": "哑炮"}
const DESCS := {"nitro": "1.8 秒推背加速", "oil": "往身后放一滩油，压上去会打滑", "mine": "往身后放一颗震荡雷", "pulse": "向身后打出冲击波", "shield": "8 秒内挡掉一次道具", "mega_nitro": "3.5 秒超强加速，能冲过极速", "spring": "原地弹起，跳过障碍和车", "ghost": "5 秒穿过车辆、免疫一切道具", "star": "6 秒无敌加速，撞飞碰到的车", "warp": "瞬间传送到前方 70 米", "tow": "把你拉向前一名（最多 4 秒）", "spikes": "身后铺钉刺带，压过的车爆胎", "glue": "身后放胶水，进去的车被黏住", "fake_box": "放一个假道具箱，谁碰谁炸", "barrier": "身后立一道路障墙", "smoke": "身后放大团烟幕，挡住后车视线", "missile": "导弹追打前一名", "ice_shot": "冻住前一名 2 秒", "rewind": "把前一名送回 80 米", "anvil": "铁砧砸向第一名", "thunder": "雷劈所有排在你前面的人", "ink_bomb": "墨汁糊住所有对手的屏幕", "emp": "45 米内的车全部断电", "bowling": "沿赛道向前滚出巨型保龄球", "twister": "向身后放出一股小旋风", "laser": "向车头方向扫射 1.6 秒激光", "boomerang": "飞出去再飞回来，来回都打", "glove": "一拳把旁边的车打出赛道", "sticky": "粘在前一名车上，再按一次引爆", "harpoon": "钩住前一名狠狠往回拽", "sentry": "身后放炮台，自动打后面的车 12 秒", "reflector": "10 秒内把打你的道具弹回给发射的人", "undo": "回到 3 秒前的位置和车速", "cleanse": "清掉 40 米内地上的道具和身上的负面效果", "airbag": "10 秒内撞墙撞车撞障碍都不掉速", "bullet": "变成子弹沿赛道自动冲 4 秒", "zipline": "拉一条滑索直飞向下一个检查点", "allterrain": "12 秒越野不减速，还能在水上开", "dash": "瞬间横移一大步，躲开攻击", "fan": "身后放大风扇，把车吹出赛道", "bumper": "身后放弹力柱，撞上就被弹回去", "cows": "身后放一群牛横穿马路", "remote": "前一名的方向盘归你管 3 秒", "steal": "偷走前面一个人手里的道具", "prank": "前面所有人手里的道具都变成哑炮", "dud": "被恶作剧换掉的道具，用了只会喷彩带"}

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
	{"id": "laser", "name": "激光", "desc": "向车头方向扫射 1.6 秒激光", "cls": "area", "w": [3, 3], "p": {"charge": 0.25, "dur": 1.6, "len": 110, "nose": 2.5, "height": 0.8, "hit_r": 1.8, "dy": 3, "speed_mul": 0.65, "yaw": 0.6, "no_throttle": 0.6, "max_hits": 2, "rehit": 0.6}, "relax": {}},
	{"id": "boomerang", "name": "回旋镖", "desc": "飞出去再飞回来，来回都打", "cls": "area", "w": [4, 1], "p": {"out_s": 0.9, "out_add": 45, "out_min": 60, "back_v": 90, "back_add": 25, "catch_r": 3, "past_m": 40, "max_s": 3.0, "height": 1.2, "hit_r": 2.4, "dy": 2.5, "speed_mul": 0.55, "vy": 6, "yaw": 2.0, "no_throttle": 0.8}, "relax": {}},
	{"id": "glove", "name": "拳击手套", "desc": "一拳把旁边的车打出赛道", "cls": "area", "w": [5, 1], "p": {"delay": 0.15, "reach": 14, "min_a": 1.2, "width": 4.0, "dy": 3, "push": 17, "vy": 4, "yaw": 1.2, "speed_mul": 0.9, "no_throttle": 0.5}, "relax": {}},
	{"id": "sticky", "name": "粘弹", "desc": "粘在前一名车上，再按一次引爆", "cls": "target", "target": "ahead1", "w": [2, 4], "p": {"flight": 0.5, "fuse": 6, "det_late": 1.5, "speed_mul": 0.4, "vy": 10, "side": 5, "yaw": 2.5, "no_throttle": 1.2}, "relax": {}},
	{"id": "harpoon", "name": "鱼叉", "desc": "钩住前一名狠狠往回拽", "cls": "target", "target": "ahead1", "w": [2, 4], "p": {"flight": 0.4, "yank_s": 0.6, "pull": 30, "no_throttle": 0.6, "sling": 8, "cap_top": 1.1}, "relax": {"speed": 1.15, "window_s": 3}},
	{"id": "sentry", "name": "哨戒炮", "desc": "身后放炮台，自动打后面的车 12 秒", "cls": "drop", "w": [5, -2], "p": {"back": 5, "ttl": 12, "arm": 0.8, "range": 55, "dy": 8, "every": 0.7, "shot_v": 90, "shot_s": 1.0, "lead": 0.5, "hit_r": 1.6, "max_hits": 3, "speed_mul": 0.8, "yaw": 0.8, "no_throttle": 0.3, "vy": 2, "body_r": 2.4, "hit_k": 0.6}, "relax": {}},
	{"id": "reflector", "name": "反弹镜", "desc": "10 秒内把打你的道具弹回给发射的人", "cls": "self", "w": [4, 1], "p": {"dur": 10, "ref_window": 4}, "relax": {}},
	{"id": "undo", "name": "后悔药", "desc": "回到 3 秒前的位置和车速", "cls": "self", "w": [2, 3], "p": {"back_s": 3.0, "min_s": 0.5, "max_s": 5.0, "sample": 0.1, "keep_speed": 1.0, "host_tol": 25}, "relax": {"teleport": true, "speed": 1.3, "window_s": 4}},
	{"id": "cleanse", "name": "清障波", "desc": "清掉 40 米内地上的道具和身上的负面效果", "cls": "area", "w": [2, 3], "p": {"radius": 40, "dy": 10, "expand": 0.4}, "relax": {}},
	{"id": "airbag", "name": "安全气囊", "desc": "10 秒内撞墙撞车撞障碍都不掉速", "cls": "self", "w": [5, -1], "p": {"dur": 10, "rest": 0.35, "fric": 0.3, "bump_k": 0.5}, "relax": {}},
	{"id": "bullet", "name": "子弹头", "desc": "变成子弹沿赛道自动冲 4 秒", "cls": "self", "w": [0, 5], "bit": 5, "bit_window_s": 7, "p": {"dur": 4, "speed_k": 1.25, "ramp_s": 0.6, "look": 35, "lat_v": 6, "max_off": 40, "finish_margin": 30, "exit_s": 0.5}, "relax": {"speed": 1.4, "window_s": 6}},
	{"id": "zipline", "name": "滑索", "desc": "拉一条滑索直飞向下一个检查点", "cls": "self", "w": [1, 4], "p": {"max_m": 220, "min_m": 40, "stop_m": 25, "hang": 4, "speed_k": 0.85, "lift_s": 0.3, "check_step": 10, "clear": 1.5}, "relax": {"speed": 1.1, "window_s": 6}},
	{"id": "allterrain", "name": "全地形", "desc": "12 秒越野不减速，还能在水上开", "cls": "self", "w": [3, 1], "p": {"dur": 12, "wheel": 1.35, "grip": 1.1, "water_top": 0.9, "warn_s": 3}, "relax": {}},
	{"id": "dash", "name": "侧闪", "desc": "瞬间横移一大步，躲开攻击", "cls": "self", "w": [5, 0], "p": {"side_v": 13, "fwd": 4, "cap_top": 1.05, "iframe": 0.5, "steer_min": 0.2, "near_m": 20}, "relax": {"speed": 1.1, "window_s": 2}},
	{"id": "fan", "name": "大风扇", "desc": "身后放大风扇，把车吹出赛道", "cls": "drop", "w": [6, -3], "p": {"back": 8, "len": 40, "width": 14, "dy": 4, "ttl": 15, "push": 22, "max_dv": 14}, "relax": {}},
	{"id": "bumper", "name": "弹力蘑菇", "desc": "身后放弹力柱，撞上就被弹回去", "cls": "drop", "w": [6, -3], "p": {"back": 7, "radius": 2.2, "hit_r": 3.4, "dy": 2.5, "rest": 1.25, "max_v": 28, "min_close": 2, "vy": 4, "yaw": 1.5, "no_throttle": 0.4, "ttl": 20, "cooldown": 1.0}, "relax": {}},
	{"id": "cows", "name": "牛群", "desc": "身后放一群牛横穿马路", "cls": "drop", "w": [5, -2], "p": {"back": 25, "n": 6, "spread": 12, "walk_v": 2.5, "edge": 6, "ttl": 14, "hit_r": 2.3, "dy": 2.5, "speed_mul": 0.6, "vy": 3, "yaw": 1.6, "no_throttle": 0.6}, "relax": {}},
	{"id": "remote", "name": "遥控器", "desc": "前一名的方向盘归你管 3 秒", "cls": "target", "target": "ahead1", "w": [2, 3], "p": {"flight": 0.3, "dur": 3.0, "gain": 1.0, "max_deg": 110, "stale_s": 0.4, "lost_s": 1.0}, "relax": {}},
	{"id": "steal", "name": "顺手牵羊", "desc": "偷走前面一个人手里的道具", "cls": "target", "target": "ahead_item", "w": [1, 4], "p": {"hold_s": 1.5, "grace": 3, "flight": 0.6}, "relax": {}},
	{"id": "prank", "name": "恶作剧", "desc": "前面所有人手里的道具都变成哑炮", "cls": "target", "target": "ahead_all", "w": [1, 3], "p": {"hold_s": 1.5, "grace": 3}, "relax": {}},
	{"id": "dud", "name": "哑炮", "desc": "被恶作剧换掉的道具，用了只会喷彩带", "cls": "self", "w": [0, 0], "p": {}, "relax": {}},
]


static func find(id: String) -> Dictionary:
	for e in ITEMS:
		if e["id"] == id:
			return e
	return {}
