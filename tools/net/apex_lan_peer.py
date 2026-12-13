#!/usr/bin/env python3
"""APEX DRIFT 局域网联机协议 v2 的参考实现（Tools/net/LAN_PROTOCOL.md）。

可以当房主或客户端，车是假的（沿圆圈跑），用来测 UE 版和移动版：
  房主：  python apex_lan_peer.py host --name PyHost --map FujiSakura --mode race --autostart 2 --quit-after 120
  客户端：python apex_lan_peer.py join auto --name PyBot --finish-after 40 --quit-after 120
v2 全套：
  - 找房间双向：客户端绑 47830–47837、每 1.5 秒广播 DISCOVER + 每秒约 32 个的单播扫描；房主在 lobby / free 阶段
    每 1.5 秒向 47830–47837 广播 ROOM + 反向扫描；房间 6 秒没再收到就过期。
  - 包尾 MAC（JOIN / JOIN_RESULT 用 K0，其余用会话 key Ks），MAC 不对的包直接丢。
  - 道具由房主发放：客户端发 pick，房主核对后按名次权重抽道具发 give（只发给他）；use / 地上的 / 打人的 / 范围的 / 沿赛道跑的 / hit 都要核对。
    v2.13（Tools/SPEC_v2.13.md §1）：25 个道具，数值和权重读同目录的 items.json；房主核对通过的 use 也转发给别人，打人的事件房主按名次
    填 to、连使用者也发一份；第 59 字节 bit3 加速中 / bit4 无敌星 / bit5 幽灵道具；道具的反作弊放宽（relax / victim_relax）。
    参考端的车是假的：自己用的道具照规则发事件、亮效果位（超级氮气 / 无敌星 / 幽灵 / 牵引），瞬移沿圆圈往前、弹簧往上跳；
    被打的一侧只做打人的道具（导弹、冰冻弹、时光弹、铁砧、万雷、墨汁弹：到时间记 item_hit、车速 / 竖直速度 / bit2）和电磁脉冲，
    地上的 / 沿赛道跑的不判（不知道赛道）。测试参数 --item-seq / --item-seed / --drop-at / --track-at / --dist0。
  - 房主判定的反作弊：车速 / 加速 / 瞬移 / 时钟 / 进度 / 道具效果、道具事件、成绩、PLAYER 的 tamper；违规分每秒减 1，
    到 20 踢人（LEAVE kick + reason），ROOM_STATE 里每人带 flag，最近一次踢人写进 notice。客户端对收到的车也跑同样的车辆检查（只记日志）。
  - 联网房间（--relay URL）：经服务器中转（relay/RELAY_PROTOCOL.md），peer 号当地址，房间里照样跑上面这套 v2；
    房主建房打印房间号，客户端按房间号（或 auto 列表里第一个能进的）加入；--relay-udp 做 UDP 加速；--relay-drop-at 模拟断线续上。
  - 房主开挂（v2.13，Tools/SPEC_v2.13.md §4，逻辑在同目录 apex_host_watch.py）：房主自查（自己的车检查到 20 分，或 --self-tamper 模拟
    本机自检发现 tamper）→ LEAVE {"closed":true,"reason":"host_cheat","why"} 关房；客户端对房主的车跑整套检查记 host_flag，到 20 自动离开
    （联网房间先发中转的 REPORT）。房主带 --cheat speed|teleport|clock|items 时作用到自己的车，--no-self-check 关掉房主自查（测客户端查房主）。
    放宽信息兜底：房主在 ROOM_STATE 里带 "fx"（还没结束的放宽窗口），客户端合进放宽表、已经记了的分落在窗口里的退回；
    host_flag 到 20 先待确认 2 秒（照常每秒 −1，同 UE；“成绩不可能”当场离开）。--drop-effect：房主不发 / 客户端不收 EFFECT（测兜底），
    --fx-late 秒：房主的窗口晚这么久才写进 fx。
  - 随机效果（房主 --chaos）：按 CHAOS_EFFECTS.md / chaos_effects.json 每 30 秒一个，生效前 3 秒发 EFFECT（0x13，连发 3 次）；
    客户端按 n 去重、到时间加到假车上（freeze / rocket / launch / tp_fwd / swap 有动作，其余只记日志）；
    房主按效果放宽反作弊，并核对目标的车辆记录里确实出现了效果（chaos_seen / chaos_missing）。--chaos-every / --chaos-delay /
    --chaos-seq / --chaos-to 调间隔、轮盘时间、顺序和目标（--chaos-seq 里的 "-" = 这一格不出效果）。
    v2.13（Tools/SPEC_v2.13.md §2）：80 个效果 + 内部效果 bomb_pass / bomb_boom；抽取认 race_only / items_only / min_players / internal；
    房主给龙卷风 / 黑洞 / 警车发 s（比赛进度），烫手山芋按车辆记录传递、到时发 bomb_boom，道具雨按名次给手里空着的人发 give（box −1）；
    客户端收到 bomb_pass / bomb_boom 记日志，被炸的持有者假车往上抛（按 air 放宽）。
  - 赛道摆法（§2.1）：python apex_lan_peer.py layout --seed 123456 --track-len 2784.923 --hw 8.95 [--json] [--map 图名]
    打印加速带、跳台候选、油田、路人车（s 和横向）、龙卷风 φ，和移动版 / UE 同一个随机数和取数顺序；--map 时按该图的 no_place 顺延摆放点。
  - v2.14（Tools/SPEC_v2.14.md §1，规格14）：检查点表读本文件所在目录的 checkpoints.json（UE Tools/net/、移动版 tools/net/ 放同一份）。
    车辆记录第 54 字节的进度改成“路线米”：--track-len 不给时按房间地图的 route_m（L_route）查“进度”、成绩下限用 min_m（L_min），
    -1 = 不查；假车的进度 = 开过的路程，圈 = 1 + floor(进度 / L_route)，冲线后进度 = 圈数 × L_route（带幽灵位，finish_ms 晚 0.2 秒报）；
    挪车不跨过门 0；加速检查在空中（第 1 字节 bit7 着地没置位）和落地后 0.5 秒内不查。
    快速自测：python apex_lan_peer.py cptest（门表、进度 / 圈、进度 ↔ 样条、no_place 顺延、加速检查的空中放宽、成绩下限）。
  - v2.14 道具 26–45 + 哑炮、随机效果 81–100 + 内部效果 box_tag（规格14 §8，正文 Tools/research_v2.14/items_chaos_proposal.md §8）：
    房主：顺手牵羊（ahead_item、账本挪过去、give box −2）/ 恶作剧（ahead_all 再过滤、账本换成 dud）只在那一刻改账本、清 regive、
    记一次性宽限（受害者 grace 秒内用一次原道具照收），之后发 give 不再调整（同 Godot NetItems214）、按宽限补记效果位；
    恶作剧的竞态（恶作剧后 4 秒内账本和他本机一边哑炮、一边真道具：照收一次，同 UE PrankRaceOk）；
    反弹镜反弹 reflect 的核对和代发（refl、镜子对镜子）、粘弹引爆 det 的期限；
    新字段 side / v / seed、后悔药的 q（房主留每人 6 秒记录）、滑索的终点；打人的也给使用者开放宽（鱼叉）；子弹头复用 bit5；
    大海啸的 EFFECT s；活体道具箱（每 0.1 秒查、give box −3 + box_tag）。客户端 / 机器人：20 个新道具都按规则发（字段齐全），
    反弹镜开着时反弹指定目标道具、粘弹粘上 2 秒后引爆、鱼叉弹射、被偷 / 被换的本机宽限（同 Godot Items214.give_filter：只管在偷 / 换之前
    发的 pick 的 give——被偷的那件丢掉一次、恶作剧宽限里换成哑炮）；--steal-race、--item-seq v214。
    自测：python apex_lan_peer.py --selftest items214；layout 加打风车阵（--map 时按 no_place 顺延、离门 0 / 离前一根太近的不摆）、
    倾斜世界的方向、牛群（--json 的 sweepers = [[s, ω, φ, 摆不摆], …]、tilt = [起始方向, φ]，同移动版的格式）。
测试开关见 main() 的参数说明（--force-item、--no-discover、--park-until、--pick-at、--cheat、--relay 等）。
结果写到 --log（每行一个 JSON），退出码 0 = 看到了预期的事件（见 --expect）。
只用标准库，Python 3.8+。
"""
import argparse
import base64
import collections
import hashlib
import hmac
import json
import math
import os
import random
import re
import socket
import ssl
import struct
import subprocess
import sys
import time
from urllib.parse import urlparse

# 房主开挂（Tools/SPEC_v2.13.md §4）：客户端查房主、房主自查关房，在同目录的 apex_host_watch.py
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from apex_host_watch import (HostWatch, close_payload, is_host_cheat_close, REPORT_MAX, fx_encode, fx_decode, fx_merge,  # noqa: E402
                             relaxed, finish_bad)

# UE / 移动版看到这个为 True 才开始拿它测 v2（本文件的房主 / 客户端两两互测全部通过后才置上）
PROTOCOL_V2_READY = True

PROTO = 2
BASE_PORT = 47820          # 房主：47820–47827
CLIENT_PORT = 47830        # 客户端：47830–47837（都占用才用随机端口）
NUM_PORTS = 8
MAX_PLAYERS = 8
CONTENT = "2.20"
T = dict(DISCOVER=1, ROOM=2, JOIN=3, JOIN_RESULT=4, PLAYER=5, ROOM_STATE=6, LEAVE=7, PING=8, PONG=9, CAR=0x10, CARS=0x11, ITEM=0x12,
         EFFECT=0x13)
NO_MAC = (T["DISCOVER"], T["ROOM"])
SWEEP_RATE = 32.0          # 单播扫描 / 反向扫描：每秒最多发多少个地址
F_GHOST = 1
F_FINISHED = 64
F_GROUNDED = 128
KICK_AT = 20.0
# 道具表（v2.13 起 25 个，规格 Tools/SPEC_v2.13.md §1；数值和权重的唯一来源是同目录的 items.json，读不到时退回 v2.12 的 5 个）
try:
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "items.json"), encoding="utf-8") as _f:
        ITEMS = json.load(_f)
except (OSError, ValueError):
    ITEMS = {"items": []}
ITEM_DEF = {e["id"]: e for e in ITEMS.get("items", [])}
ITEM_KINDS = tuple(ITEM_DEF) or ("nitro", "oil", "mine", "pulse", "shield")
ITEM_CLS = {k: e.get("cls", "") for k, e in ITEM_DEF.items()} or dict(nitro="self", shield="self", oil="drop", mine="drop", pulse="area")
SELF_KINDS = tuple(k for k in ITEM_KINDS if ITEM_CLS.get(k) == "self")
DROP_KINDS = tuple(k for k in ITEM_KINDS if ITEM_CLS.get(k) == "drop")
TARGET_KINDS = tuple(k for k in ITEM_KINDS if ITEM_CLS.get(k) == "target")
TRACK_KINDS = tuple(k for k in ITEM_KINDS if ITEM_CLS.get(k) == "track")
EVENT_KINDS = tuple(k for k in ITEM_KINDS if k not in SELF_KINDS)        # 用的时候发事件本身的（不是 use）
DIR_KINDS = ("pulse", "spikes", "barrier", "missile", "ice_shot", "rewind", "anvil", "thunder", "bowling", "twister",
             # v2.14（规格14 §8.3，同 UE / Godot 的 NeedsDir）
             "laser", "boomerang", "glove", "sticky", "harpoon", "remote", "sentry", "fan", "bumper", "cows")   # 要方向 d 的
HIT_KINDS = ("oil", "mine", "fake_box", "barrier", "sentry")             # 被吃掉 / 撞碎发 hit、房主要核对的（v2.14 加哨戒炮）
# ---- v2.14 道具 26–45（规格14 §8，Tools/SPEC_v2.14.md §8；正文 Tools/research_v2.14/items_chaos_proposal.md §8.0–§8.9）
V214_ITEMS = ("laser", "boomerang", "glove", "sticky", "harpoon", "sentry", "reflector", "undo", "cleanse", "airbag", "bullet", "zipline",
              "allterrain", "dash", "fan", "bumper", "cows", "remote", "steal", "prank")   # 26–45 的顺序（--item-seq v214 展开成这 20 个）
SPECIAL_KINDS = ("reflect", "det")       # 特殊事件（不是道具、不进账本，§8.1）：反弹镜反弹、粘弹引爆
REFLECTABLE = ("missile", "ice_shot", "rewind", "anvil", "thunder", "ink_bomb", "sticky", "harpoon", "remote")   # 反弹镜能反弹的（§8.2 32）
RACE_USE = ("warp", "undo", "bullet", "zipline")   # use 另要他在比赛中、没冲线（§8.3）
BOT_NOW = ("reflector", "airbag", "allterrain", "remote", "sticky")   # 机器人拿到马上用（§8.1“机器人”）
# 效果位 → 点亮它的道具（房主按宽限补记 use 用，§8.1“账本”；顺序同 UE FApexNetV214::InferFromGrace）
GRACE_BITS = ((1, "nitro"), (2, "shield"), (8, "mega_nitro"), (8, "tow"), (16, "star"), (32, "ghost"), (32, "bullet"))
# 恶作剧的竞态（规格14 §8 定稿第 1 条：绝不能让正常玩家被记“道具异常”）：被恶作剧后这么多秒内，账本和他本机一边哑炮、一边真道具照收一次（同 UE FApexNetV214::PrankRaceS）
PRANK_RACE_S = 4.0


def ip(k, name, d=0.0):
    """道具 k 的数值 p[name]"""
    return float(ITEM_DEF.get(k, {}).get("p", {}).get(name, d))


def item_flight(k):
    """打人的道具从收到到生效的秒数：导弹 / 冰冻弹 / 时光弹 flight、铁砧 fall、万雷 / 墨汁弹 delay"""
    p = ITEM_DEF.get(k, {}).get("p", {})
    return float(p.get("flight", p.get("fall", p.get("delay", 0.5))))


# 效果位：位掩码 -> (合法 use 之后多久内带着算正常（秒）, [点亮它的道具…])（items.json 的 bit / bit_window_s）
FX_BITS = {}
for _k, _e in ITEM_DEF.items():
    if "bit" in _e:
        _b = 1 << int(_e["bit"])
        _w, _ids = FX_BITS.get(_b, (0.0, []))
        FX_BITS[_b] = (max(_w, float(_e.get("bit_window_s", 0))), _ids + [_k])
if not FX_BITS:
    FX_BITS = {1: (4.5, ["nitro"]), 2: (11.5, ["shield"])}
# 车型极速（km/h），和移动版 cars.json / UE 车表一致（v2.13 车辆平衡，规格13 §5；v2.14 新车 4 辆，规格14 §6）；查不到按 400
CAR_TOP_KMH = {"HeroCar": 368.0, "Goblin": 375.0, "Agunta": 360.0, "Saetta": 350.0, "Falco": 305.0, "Boreas": 355.0, "Kestrel": 335.0,
               "Tsubame": 318.0, "Typhon": 371.0, "Sperber": 373.0, "Ogre": 330.0, "Vesper": 364.0}
VIRTUAL_NIC = ("vethernet", "vmware", "virtualbox", "vboxnet", "hyper-v", "docker", "wsl", "npcap", "loopback", "tap", "tun", "utun",
               "ppp", "ipsec", "zerotier", "tailscale", "clash", "meta", "mihomo", "awdl", "llw", "bridge", "vmnet")
# 蜂窝数据网卡（iOS pdp_ip、安卓 rmnet / ccmni、电脑 wwan）：不扫、不广播、不当本机地址（运营商内网，扫了没用还费流量）
CELL_NIC = ("pdp_ip", "rmnet", "ccmni", "wwan")
MAX_ROOMS = 32             # 客户端的局域网房间列表最多记多少个
CLOCK0 = time.monotonic()
# 随机效果表（CHAOS_EFFECTS.md；数值的唯一来源是同目录的 chaos_effects.json）
try:
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "chaos_effects.json"), encoding="utf-8") as _f:
        CHAOS = json.load(_f)
except (OSError, ValueError):
    CHAOS = {"every_s": 30, "roulette_s": 3, "no_repeat": 8, "relax_pad_s": 3, "teleport_grace_s": 2, "effects": []}
CHAOS_FX = {e["id"]: e for e in CHAOS.get("effects", [])}


def chaos_p(k):
    """随机效果 k 的数值表 p"""
    return (CHAOS_FX.get(k) or {}).get("p", {})


# 检查点表（规格14 §1.2）：读本文件所在目录的 checkpoints.json（UE 在 Tools/net/、移动版在 tools/net/，两边放同一份；不写死工程路径）。
# 读不到 / 缺的键按空处理：游乐场只有 area / hard_m / water_z / floor_z（没有门），no_place、dry、spline_m 可能没有
try:
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "checkpoints.json"), encoding="utf-8") as _f:
        CHECKPOINTS = json.load(_f)
except (OSError, ValueError):
    CHECKPOINTS = {}
LAPS = 3                   # 竞速圈数（房间的 laps，现在固定 3）
FIN_REPORT_S = 0.2         # 假车冲线：车辆记录马上报（进度 = 圈数 × L_route、幽灵位），finish_ms 晚这么多秒才报（先让对方收到冲线进度）
TP_EDGE = 30.0             # 挪车不跨过门 0：往前最远停在门 0 前 30 米、往后最远停在门 0 后 30 米（规格14 §1.11）


def cp_map(name):
    """checkpoints.json 里的一张图：K 门数、s 门的 UE 样条位置、R = [R_0 … R_K]（门中心水平折线从门 0 累计的长度，R_K = 自算的闭合长度）、
    route = L_route（文件的 route_m，缺了用自算的；少于 2 个门 = 0，不查进度）、route_calc、min = L_min（min_m，缺了同 route）、
    item_gates、no_place（UE 样条米的区间）、spline = UE 样条长（spline_m，缺了 0）。没有这张图 = 全空"""
    maps = CHECKPOINTS.get("maps") if isinstance(CHECKPOINTS, dict) else None
    m = maps.get(str(name)) if isinstance(maps, dict) else None
    m = m if isinstance(m, dict) else {}
    gates = [g for g in (m.get("gates") or []) if isinstance(g, dict) and isinstance(g.get("p"), list) and len(g["p"]) >= 2]
    K = len(gates)
    R = [0.0]
    for k in range(K if K >= 2 else 0):
        a, b = gates[k]["p"], gates[(k + 1) % K]["p"]
        R.append(R[-1] + math.hypot(float(b[0]) - float(a[0]), float(b[1]) - float(a[1])))
    calc = R[-1] if K >= 2 else 0.0
    route = float(m.get("route_m") or 0.0) if K >= 2 else 0.0
    route = route if route > 0 else calc
    mn = float(m.get("min_m") or 0.0) if K >= 2 else 0.0
    return dict(K=K, s=[float(g.get("s") or 0.0) for g in gates], R=R, route=route, route_calc=calc, min=mn if mn > 0 else route,
                item_gates=[int(x) for x in (m.get("item_gates") or []) if isinstance(x, (int, float))],
                no_place=[[float(x[0]), float(x[1])] for x in (m.get("no_place") or [])
                          if isinstance(x, (list, tuple)) and len(x) >= 2 and all(isinstance(v, (int, float)) for v in x[:2])],
                spline=float(m.get("spline_m") or 0.0))


def track_lens(a, map_name):
    """(L_route, L_min)（规格14 §1.12、§1.14）：--track-len > 0 = 用它当 L_route（L_min 取这张图的 min_m、不超过它，没有就同 L_route）；
    0（不给）= 房间地图的 route_m / min_m（没有门的图 = (0, 0)，不查进度和成绩）；< 0 = 当作不知道路线长（(0, 0)，同 v2.13 不给时）"""
    tl = float(a.track_len or 0.0)
    if tl < 0:
        return 0.0, 0.0
    cp = cp_map(map_name or "")
    if tl > 0:
        return tl, (min(cp["min"], tl) if cp["min"] > 0 else tl)
    return cp["route"], cp["min"]


def fake_lap(prog, L, laps, finished, race_t):
    """假车按新含义报圈和进度（规格14 §1.4、§1.5）：进度 = 路线米（开过的路程），圈 = 1 + floor(进度 / L_route)（限 1 … 圈数），
    冲线后进度固定为 圈数 × L_route。L ≤ 0（不知道路线长）：圈照旧每 20 秒加一、进度照报。返回 (圈, 进度)"""
    if L <= 0:
        return min(1 + int(race_t // 20), laps), prog
    if finished:
        return laps, laps * L
    return max(1, min(laps, 1 + int(math.floor(prog / L)))), prog


def tp_progress(cur, delta, L):
    """挪车（瞬移、时光弹、传送门……，规格14 §1.11）：进度 cur 往前 / 往后挪 delta 米，永远不跨过门 0：往前最远停在门 0 前 TP_EDGE 米、
    往后最远停在门 0 后 TP_EDGE 米，已经在这 30 米里的不动。L ≤ 0（不知道路线长）不限。返回新进度"""
    if L <= 0 or not delta:
        return cur + delta
    k = math.floor(cur / L)
    if delta > 0:
        return max(cur, min(cur + delta, (k + 1) * L - TP_EDGE))
    return min(cur, max(cur + delta, k * L + TP_EDGE))


def route_to_spline(prog, cp, own_len=0.0):
    """进度 → 样条位置（规格14 §1.11）：门 k 在本端样条上的位置 s_k = 门的 s × 本端样条长 / UE 样条长（Python 端按 UE 长度：own_len 不给
    = UE 样条长，s_k 就是门的 s）。q = 进度对 L_route 取正模，落在第 k 段（R_k ≤ q < R_{k+1}）时
    样条位置 = s_k + (q − R_k) / seg_k × (s_{k+1} − s_k)（s_K = s_0 + 样条长），按样条长取正模。没有门 / 没有 spline_m 返回 None"""
    if cp["K"] < 2 or cp["spline"] <= 0 or cp["route"] <= 0:
        return None
    Ls = own_len if own_len > 0 else cp["spline"]
    sk = [x * Ls / cp["spline"] for x in cp["s"]] + [cp["s"][0] * Ls / cp["spline"] + Ls]
    q = prog % cp["route"]
    R = cp["R"]
    k = max(i for i in range(cp["K"]) if R[i] <= q)
    f = min(1.0, max(0.0, (q - R[k]) / max(1e-6, R[k + 1] - R[k])))
    return (sk[k] + f * (sk[k + 1] - sk[k])) % Ls


def spline_to_route(s, cp, own_len=0.0):
    """样条位置 → 一圈里的进度（路线米，§1.11 反过来）：s 在 [s_k, s_{k+1}) 时 进度 = R_k + (s − s_k) / (s_{k+1} − s_k) × seg_k。
    没有门 / 没有 spline_m 返回 None"""
    if cp["K"] < 2 or cp["spline"] <= 0:
        return None
    Ls = own_len if own_len > 0 else cp["spline"]
    sk = [x * Ls / cp["spline"] for x in cp["s"]] + [cp["s"][0] * Ls / cp["spline"] + Ls]
    q = (s - sk[0]) % Ls + sk[0]
    k = max(i for i in range(cp["K"]) if sk[i] <= q)
    R = cp["R"]
    return R[k] + (q - sk[k]) / max(1e-6, sk[k + 1] - sk[k]) * (R[k + 1] - R[k])


class Lcg:
    """三端一样的随机数（规格13 §2.1）：x0 = seed mod 2^31（负数取正模）；每次 x = (x·1103515245 + 12345) mod 2^31，返回 x / 2^31"""

    def __init__(self, seed):
        self.x = int(seed) % 2147483648

    def next(self):
        self.x = (self.x * 1103515245 + 12345) % 2147483648
        return self.x / 2147483648.0


def np_shift(s, no_place, L):
    """不许摆的区间（规格14 §1.11）：s 落在某个区间 [s0, s1]（含端点，按表里的顺序找第一个）里就改成 s1 + 5，循环到不落在任何区间为止
    （最多 区间数 + 1 次），最后按 L 取正模。区间是 UE 样条米，参考端按 UE 样条长算。没有区间时原样返回（和 v2.13 一样）"""
    if not no_place:
        return s
    for _ in range(len(no_place) + 1):
        hit = next((b for a, b in no_place if a <= s <= b), None)
        if hit is None:
            break
        s = hit + 5.0
    return s % L if L > 0 else s


def chaos_layout(seed, track_len, hw, no_place=()):
    """赛道上的摆法（规格13 §2.1；移动版 ChaosWorld.*_layout、UE 同一个算法、同一个取数顺序）：
    加速带 s = (seed mod spacing) + k·spacing（不取数）；跳台候选 s = (seed mod spacing) + offset + k·spacing（留不留看赛道曲率，参考端不算）；
    油田第 k 排 s = (seed mod spacing) + k·spacing、横向 = (r·2 − 1) × (hw − edge)（每排取一个数），每 double_every 排的最后一排多一滩：
    横向 = −第一滩，两滩差 < 5 米时改成第一滩往中线方向挪 5 米（第一滩 ≥ 0 往负、< 0 往正），收在 ±(hw − edge) 内（不再取数）；
    路人车 n = clamp(floor(赛道长 / per_m + 0.5), min, max)，第 i 辆依次取 4 个数：起点抖动 j、车道 floor(r·3)、车模 floor(r·7)、漆色 floor(r·3)，
    s = (seed mod 1000) + i·赛道长 / n + (j − 0.5)·40（用的时候按赛道长取正模）、横向 = lanes[车道] × hw；龙卷风 φ = 第一个数 × 2π。
    hw = 路面半宽（8.95，只给摆放用，规格14 §1.1）。no_place（规格14 §1.11）：上面算出来的每个摆放点（加速带、跳台候选、油田每排、
    路人车先按赛道长取正模）再按 np_shift 顺延；不消耗随机数、取数顺序不变，没有区间时结果和 v2.13 完全一样"""
    L, hw = float(track_len), float(hw)
    bp, jp, op, tp = chaos_p("boost_pads"), chaos_p("jump_pads"), chaos_p("oil_field"), chaos_p("traffic")
    sp = float(bp.get("spacing", 140))
    boost = []
    while float(seed) % sp + len(boost) * sp < L:
        boost.append(float(seed) % sp + len(boost) * sp)
    jsp = float(jp.get("spacing", 220))
    jb = float(seed) % jsp + float(jp.get("offset", 70))
    jump = []
    while jb + len(jump) * jsp < L:
        jump.append(jb + len(jump) * jsp)
    osp, de, lim = float(op.get("spacing", 90)), int(op.get("double_every", 3)), hw - float(op.get("edge", 2.5))
    r = Lcg(seed)
    oil = []
    k = 0
    while float(seed) % osp + k * osp < L:
        a = (r.next() * 2.0 - 1.0) * lim
        row = [float(seed) % osp + k * osp, a]
        if de > 0 and k % de == de - 1:
            b = -a
            if abs(b - a) < 5.0:
                b = min(lim, max(-lim, a + (-5.0 if a >= 0.0 else 5.0)))
            row.append(b)
        oil.append(row)
        k += 1
    n = min(int(tp.get("max", 36)), max(int(tp.get("min", 12)), int(math.floor(L / float(tp.get("per_m", 220)) + 0.5))))
    lanes = tp.get("lanes", [-0.55, 0.0, 0.55])
    r = Lcg(seed)
    traffic = []
    for i in range(n):
        j = r.next()
        ln = min(int(math.floor(r.next() * 3.0)), 2)
        md = min(int(math.floor(r.next() * 7.0)), 6)
        pt = min(int(math.floor(r.next() * 3.0)), 2)
        traffic.append(dict(s=float(seed) % 1000.0 + i * L / n + (j - 0.5) * 40.0, lane=ln, lat=float(lanes[ln]) * hw, model=md, paint=pt))
    r = Lcg(seed)
    rng = [r.next() for _ in range(6)]
    if no_place:
        boost = [np_shift(x, no_place, L) for x in boost]
        jump = [np_shift(x, no_place, L) for x in jump]
        for row in oil:
            row[0] = np_shift(row[0], no_place, L)
        for c in traffic:
            c["s"] = np_shift(c["s"] % L, no_place, L)
    return dict(seed=int(seed), L=L, hw=hw, rng=rng, boost=boost, jump_cand=jump, oil=oil, traffic_n=n, traffic=traffic,
                phi=Lcg(seed).next() * 2.0 * math.pi)


# ---------------------------------------------------------------- v2.14 的摆法（规格14 §8.6 的取数顺序，三端一样；UE ApexChaos::Sweepers / TiltInit / Cows）
def sweepers_layout(seed, track_len, gate0_s=0.0, no_place=()):
    """风车阵（规格14 §8.7 85）：第 k 根 s_k = (seed mod spacing) + offset + k·spacing（< 样条长）；rng(seed)，k 从 0 往上每根依次取 3 个数：
    |ω| = w_min + r·(w_max − w_min)、转向 r < 0.5 ? 俯视逆时针（+）: 顺时针（−）、相位 φ = r·2π；离门 0 的样条位置 gate0_s 前后 gate0_m 米内的
    标 skip（不摆，照样取数；样条闭合，按圈长取最近距离）。no_place（只在 layout --map 时给，同 Godot Chaos214.sweep_rows、UE ApexChaos::PlaceSweepers）：
    s 先按 np_shift 顺延；挪了的再按顺延后的位置判离门 0 < gate0_m，离前一根真正摆了的 < spacing / 2 的也不摆（长区间会把几根挤到一处）；
    没挪的照上面的结果。返回 [{k, s, w, phi, skip}]"""
    L = float(track_len)
    p = chaos_p("sweepers")
    sp = float(p.get("spacing", 280))
    out = []
    if L <= 0 or sp <= 0:
        return out
    s0 = float(seed) % sp + float(p.get("offset", 40))
    wmin, wmax, gate = float(p.get("w_min", 0.7)), float(p.get("w_max", 1.2)), float(p.get("gate0_m", 80))

    def ds(a, b):
        d = abs(math.fmod(a - b, L))
        return min(d, L - d)

    r = Lcg(seed)
    k = 0
    last = None                    # 前一根真正摆了的位置
    while s0 + k * sp < L and k < 4096:
        s = s0 + k * sp
        mag = wmin + r.next() * (wmax - wmin)
        sgn = 1.0 if r.next() < 0.5 else -1.0
        phi = r.next() * 2.0 * math.pi
        skip = ds(s, gate0_s) < gate
        if no_place:
            s1 = np_shift(s, no_place, L)
            if abs(s1 - s) > 1e-6:
                s = s1
                skip = ds(s, gate0_s) < gate or (last is not None and ds(s, last) < sp * 0.5)
        if not skip:
            last = s
        out.append(dict(k=k, s=s, w=mag * sgn, phi=phi, skip=skip))
        k += 1
    return out


def tilt_init(seed):
    """倾斜世界（规格14 §8.7 81）：rng(seed) 第 1 个数 < 0.5 ? +1（往右）: −1 = 起始方向；第 2 个数 × 2π = 自由驾驶时的固定方向角"""
    r = Lcg(seed)
    return (1 if r.next() < 0.5 else -1), r.next() * 2.0 * math.pi


def cows_layout(seed, n, spread):
    """牛群（道具，规格14 §8.2 42）：rng(事件的 seed)，第 i 头依次取 3 个数：沿 d 的偏移 (r − 0.5)·2·spread、出发边 r < 0.5 左（−1）/ 否则右（+1）、
    相位 r（一个来回里的位置）。对照（seed 123456，n 6，spread 12）：偏移 +3.232 / −8.389 / +9.435 / +3.363 / −10.784 / −6.104，
    出发边 左 左 左 左 左 右，相位 0.0293 / 0.1785 / 0.9860 / 0.6813 / 0.1442 / 0.5128"""
    r = Lcg(seed)
    out = []
    for _ in range(max(0, min(64, int(n)))):
        off = (r.next() - 0.5) * 2.0 * float(spread)
        side = -1 if r.next() < 0.5 else 1
        out.append(dict(off=off, side=side, phase=r.next()))
    return out


def cp_gates(name):
    """checkpoints.json 里一张图的门（和 cp_map 同样的过滤：有 p、至少两个数），没有 = []"""
    maps = CHECKPOINTS.get("maps") if isinstance(CHECKPOINTS, dict) else None
    m = maps.get(str(name)) if isinstance(maps, dict) else None
    m = m if isinstance(m, dict) else {}
    return [g for g in (m.get("gates") or []) if isinstance(g, dict) and isinstance(g.get("p"), list) and len(g["p"]) >= 2]


def next_gate_p(name, prog):
    """规格14 §8.3 滑索核对：按比赛进度（路线米）找他下一个该过的门的中心（UE 米，[x, y, z]）：还没出发（进度 < 0）= 门 0；
    否则进度对 L_route 取正模落在第 k 段（R_k ≤ q < R_{k+1}）时是门 k + 1（最后一段回到门 0）。没有门表 / 不到 2 个门返回 None"""
    cp = cp_map(name or "")
    gates = cp_gates(name or "")
    if cp["K"] < 2 or cp["route"] <= 0 or len(gates) != cp["K"]:
        return None
    if prog < 0:
        k1 = 0
    else:
        q = prog % cp["route"]
        k1 = (max(i for i in range(cp["K"]) if cp["R"][i] <= q) + 1) % cp["K"]
    g = gates[k1]["p"]
    return [float(g[0]), float(g[1]), float(g[2]) if len(g) > 2 else 0.0]


def car_swap_map(to, cars):
    """大换车（规格14 §8.7 91）的对应关系（三端一样）：EFFECT 的 to 按槽号从小到大排成 R，R[i] 开 R[(i+1) mod n] 的车（cars = 槽 -> 生效时
    ROOM_STATE 里那人的 car）；和自己的车一样时改用车表里排在那辆后面、第一辆和自己不一样的车（车表顺序 = CAR_TOP_KMH 的顺序，同 UE 车表；
    v2.14 的 4 辆新车定了以后要加进 CAR_TOP_KMH）。返回 {槽: 开的车}"""
    R = sorted(int(x) for x in to)
    table = list(CAR_TOP_KMH)
    out = {}
    for i, s in enumerate(R):
        own = str(cars.get(s, ""))
        got = str(cars.get(R[(i + 1) % len(R)], ""))
        if got == own and table:
            j = table.index(got) if got in table else -1
            got = next((table[(j + d) % len(table)] for d in range(1, len(table) + 1) if table[(j + d) % len(table)] != own), own)
        out[s] = got
    return out


def layout_main(a):
    """layout 角色：按 §2.1 打印 seed 的摆法（--json：一行 JSON，移动版 --chaostest 拿它逐项比对）。
    --map（规格14 §1.11）：按 checkpoints.json 里该图的 no_place 顺延摆放点，没给 --track-len 时赛道长用该图的 spline_m（UE 样条长）；
    不给 --map 时输出和 v2.13 完全一样"""
    cp = cp_map(a.map) if a.map else None
    L = a.track_len if a.track_len > 0 else (cp["spline"] if cp and cp["spline"] > 0 else 2784.923)
    d = chaos_layout(a.seed, L, a.hw, cp["no_place"] if cp else ())
    # v2.14（规格14 §8.8）：风车阵（门 0 的样条位置：--map 时取该图门 0 的 s，否则 0）、倾斜世界的起始方向 / 自由驾驶方向、牛群（道具，seed 同 --seed）
    sw = sweepers_layout(a.seed, L, cp["s"][0] if cp and cp["K"] >= 1 else 0.0, cp["no_place"] if cp else ())
    t_sign, t_phi = tilt_init(a.seed)
    cows = cows_layout(a.seed, int(ip("cows", "n", 6)), ip("cows", "spread", 12))
    if a.json:
        out = dict(d, jump_cand=d["jump_cand"][:5], oil=d["oil"][:5], traffic=d["traffic"][:5])
        if cp is not None:
            out.update(map=a.map, no_place=cp["no_place"])
        # sweepers = [[s, ω, φ, 摆不摆], …]、tilt = [起始方向, φ]：同 Godot Chaos214.sweep_layout / tilt_init 的格式（移动版 --chaostest 的 layout 一项拿它逐项比）
        out.update(sweepers=[[round(x["s"], 3), round(x["w"], 6), round(x["phi"], 6), not x["skip"]] for x in sw],
                   tilt=[t_sign, round(t_phi, 6)], cows=[dict(x, off=round(x["off"], 4), phase=round(x["phase"], 6)) for x in cows])
        print(json.dumps(out, ensure_ascii=False), flush=True)
        return
    print("seed %d  赛道长 %.3f m  半宽 hw %.2f m（规格13 §2.1）" % (d["seed"], d["L"], d["hw"]))
    print("随机数前 6 个：" + " ".join("%.9f" % x for x in d["rng"]))
    print("加速带 s（共 %d 条）：%s" % (len(d["boost"]), " ".join("%.0f" % x for x in d["boost"])))
    print("跳台候选 s：%s（后面 %.0f 米内弯道半径都 > %.0f 米的才留，要赛道样条，参考端不算）" % (
        " ".join("%.0f" % x for x in d["jump_cand"][:5]), float(chaos_p("jump_pads").get("straight_len", 150)), float(chaos_p("jump_pads").get("straight_r", 400))))
    print("油田前 5 排（共 %d 排）：" % len(d["oil"]))
    print("  k        s     第一滩     第二滩")
    for k, row in enumerate(d["oil"][:5]):
        print("  %d  %7.3f  %+9.4f  %s" % (k, row[0], row[1], "%+9.4f" % row[2] if len(row) > 2 else ""))
    print("路人车 n = %d，前 5 辆：" % d["traffic_n"])
    print("  i         s  车道      横向  车模  漆")
    for i, c in enumerate(d["traffic"][:5]):
        print("  %d  %9.3f  %d  %+9.4f  %d     %d" % (i, c["s"], c["lane"], c["lat"], c["model"], c["paint"]))
    print("龙卷风 φ = %.6f" % d["phi"])
    # v2.14（规格14 §8.7 81 / 85、§8.2 42 的对照）
    print("风车阵（共 %d 根，规格14 §8.7 85；ω + = 俯视逆时针）：" % len(sw))
    print("  k         s        ω         φ  跳过")
    for x in sw:
        print("  %d  %8.3f  %+8.4f  %8.4f  %s" % (x["k"], x["s"], x["w"], x["phi"], "是" if x["skip"] else "否"))
    print("倾斜世界：起始方向 %s（%+d），自由驾驶方向 φ = %.6f（规格14 §8.7 81）" % ("往右" if t_sign > 0 else "往左", t_sign, t_phi))
    print("牛群（道具，seed %d，n %d，spread %g，规格14 §8.2 42）：" % (a.seed, len(cows), ip("cows", "spread", 12)))
    print("  i      偏移  出发边    相位")
    for i, c in enumerate(cows):
        print("  %d  %+8.3f  %s  %.4f" % (i, c["off"], "左" if c["side"] < 0 else "右", c["phase"]))
    if cp is not None:
        print("地图 %s：不许摆的区间 no_place = %s（UE 样条米；摆放点落进去顺延到区间末端 + 5 米，规格14 §1.11）"
              % (a.map, json.dumps(cp["no_place"]) if cp["no_place"] else "无"))


def cptest_main(a):
    """cptest 角色（规格14 §1.14 的快速自测，不联网）：逐图读 checkpoints.json 打出 K、L_route（自算 vs 文件）、L_min、item_gates，
    再测 --track-len 默认值、进度 / 圈换算、挪车不跨门 0、进度 ↔ 样条换算、no_place 顺延、摆法和 v2.13 的对照、
    加速检查的空中 / 落地放宽、冲线进度跳变、成绩下限。每项打 PASS / FAIL，全部 PASS 返回 0"""
    res = []

    def ck(name, ok, info=""):
        res.append(bool(ok))
        print("%s  %s%s" % ("PASS" if ok else "FAIL", name, "：" + info if info else ""), flush=True)

    def ns(tl):
        return argparse.Namespace(track_len=tl)

    maps = CHECKPOINTS.get("maps") if isinstance(CHECKPOINTS, dict) else None
    maps = maps if isinstance(maps, dict) else {}
    ck("读 checkpoints.json（本文件所在目录）", bool(maps), "%d 张图：%s" % (len(maps), " ".join(maps)))
    for name in maps:
        cp = cp_map(name)
        K, L, R, ss = cp["K"], cp["route"], cp["R"], cp["s"]
        if K < 2:
            ck("%s 没有门（联机只开自由驾驶，不查进度 / 成绩）" % name, L == 0 and track_lens(ns(0.0), name) == (0.0, 0.0),
               "键 %s" % " ".join(sorted(maps[name])))
            continue
        print("      %s：K = %d，L_route 文件 %.2f / 自算 %.3f，L_min %.2f，item_gates %s，spline_m %s，no_place %s" % (
            name, K, L, cp["route_calc"], cp["min"], cp["item_gates"], cp["spline"] or "缺",
            json.dumps(cp["no_place"]) if cp["no_place"] else "无"), flush=True)
        ck("%s L_route 自算 = 文件（差 ≤ 0.5 米）" % name, abs(cp["route_calc"] - L) <= 0.5, "差 %+.3f" % (cp["route_calc"] - L))
        ck("%s 0 < L_min ≤ L_route" % name, 0 < cp["min"] <= L, "%.2f / %.2f" % (cp["min"], L))
        if K >= 3:
            want = []
            for f in (0.2, 0.5, 0.8):
                want.append(min((k for k in range(K) if k not in want), key=lambda k: abs(R[k] - f * L)))
            ck("%s item_gates = R_k 离 20%%、50%%、80%% L_route 最近的门" % name, cp["item_gates"] == want,
               "文件 %s，算出 %s" % (cp["item_gates"], want))
        else:
            # 正式数据（规格14 §1.2：只有终点门 + 折返点）没有 item_gates，道具箱照 v2.13 放在样条 20% / 50% / 80%（§1.11）
            ck("%s 只有终点门 + 折返点：没有 item_gates" % name, cp["item_gates"] == [], "文件 %s" % cp["item_gates"])
        ck("%s 门的 s 沿样条递增" % name, all(ss[i] < ss[i + 1] for i in range(K - 1)) and (cp["spline"] <= 0 or ss[-1] < ss[0] + cp["spline"]))
        ck("%s no_place 区间（s0 ≤ s1，在样条长内）" % name,
           all(x0 <= x1 and (cp["spline"] <= 0 or (0 <= x0 and x1 <= cp["spline"])) for x0, x1 in cp["no_place"]), "%d 个" % len(cp["no_place"]))
        ck("%s --track-len：不给 = (route_m, min_m)，给了用它，-1 不查" % name,
           track_lens(ns(0.0), name) == (L, cp["min"]) and track_lens(ns(5000.0), name) == (5000.0, min(cp["min"], 5000.0))
           and track_lens(ns(1000.0), name) == (1000.0, 1000.0) and track_lens(ns(-1.0), name) == (0.0, 0.0))
        if cp["spline"] > 0:
            Ls = cp["spline"]
            e1 = max(abs((route_to_spline(R[k], cp) - ss[k] + Ls / 2) % Ls - Ls / 2) for k in range(K))
            ps = [-20.0, 0.0, 0.37 * L, 0.5 * L + 3.3, L - 1.0, 1.5 * L, 2 * L + 123.4]
            e2 = max(abs(spline_to_route(route_to_spline(p, cp), cp) - p % L) for p in ps)
            own = Ls - 12.0
            e3 = max(abs(spline_to_route(route_to_spline(p, cp, own), cp, own) - p % L) for p in ps)
            ck("%s 进度 ↔ 样条位置（门 k ↔ s_k；进度 → 样条 → 进度）" % name, max(e1, e2, e3) < 1e-6,
               "误差 %.1e / %.1e / 本端样条短 12 米 %.1e" % (e1, e2, e3))
        else:
            print("SKIP  %s 没有 spline_m，进度 ↔ 样条换算不测" % name, flush=True)

    # 进度 / 圈（规格14 §1.4、§1.5）
    L = 2450.74
    cases = [((-10.0, L, 3, False, 1.0), (1, -10.0)), ((0.0, L, 3, False, 1.0), (1, 0.0)), ((L - 0.01, L, 3, False, 1.0), (1, L - 0.01)),
             ((L, L, 3, False, 1.0), (2, L)), ((2.5 * L, L, 3, False, 1.0), (3, 2.5 * L)), ((3 * L + 50, L, 3, False, 1.0), (3, 3 * L + 50)),
             ((1234.0, L, 3, True, 1.0), (3, 3 * L)), ((100.0, 0.0, 3, False, 25.0), (2, 100.0)), ((100.0, 0.0, 3, False, 75.0), (3, 100.0))]
    bad = [(c, fake_lap(*c)) for c, w in cases if fake_lap(*c) != w]
    ck("假车圈 = 1 + floor(进度 / L_route)（1 … 圈数），冲线后进度 = 圈数 × L_route，没有 L_route 时圈按时间", not bad,
       "%d 例%s" % (len(cases), "，不对：%s" % bad if bad else ""))
    cases = [((500.0, 60.0, 1000.0), 560.0), ((950.0, 60.0, 1000.0), 970.0), ((980.0, 60.0, 1000.0), 980.0), ((1500.0, 70.0, 1000.0), 1570.0),
             ((1100.0, -80.0, 1000.0), 1030.0), ((1010.0, -80.0, 1000.0), 1010.0), ((1200.0, -80.0, 1000.0), 1120.0),
             ((-5.0, 60.0, 1000.0), -5.0), ((500.0, 60.0, 0.0), 560.0)]
    bad = [(c, tp_progress(*c)) for c, w in cases if abs(tp_progress(*c) - w) > 1e-9]
    ck("挪车不跨过门 0（往前最远门 0 前 30 米、往后最远门 0 后 30 米）", not bad, "%d 例%s" % (len(cases), "，不对：%s" % bad if bad else ""))

    # no_place 顺延（规格14 §1.11）
    Lk = 2784.923
    npl = [[100.0, 200.0], [203.0, 250.0], [2700.0, 2780.0]]
    cases = [((50.0, npl, Lk), 50.0), ((100.0, npl, Lk), 255.0), ((200.0, npl, Lk), 255.0), ((201.0, npl, Lk), 201.0),
             ((230.0, npl, Lk), 255.0), ((250.0, npl, Lk), 255.0), ((2750.0, npl, Lk), 2785.0 - Lk), ((2780.0, npl, Lk), 2785.0 - Lk),
             ((0.0, [[0.0, 10.0], [15.0, 20.0], [25.0, 30.0]], Lk), 35.0), ((3000.0, [], Lk), 3000.0), ((-5.0, [], Lk), -5.0)]
    bad = [(c[0], np_shift(*c)) for c, w in cases if abs(np_shift(*c) - w) > 1e-9]
    ck("no_place 顺延：落在 [s0, s1]（含端点）→ s1 + 5，连环顺延，最后按 L 取正模；没有区间原样", not bad,
       "%d 例%s" % (len(cases), "，不对：%s" % bad if bad else ""))
    d0 = chaos_layout(123456, Lk, 8.95)
    tr = [(round(c["s"], 3), c["lane"], round(c["lat"], 4), c["model"], c["paint"]) for c in d0["traffic"][:5]]
    ok = (all(abs(x - y) < 5e-10 for x, y in zip(d0["rng"], [0.634674725, 0.275280326, 0.029300585, 0.150478652, 0.249984766, 0.178464507]))
          and [round(x) for x in d0["boost"][:5]] == [116, 256, 396, 536, 676] and [round(x) for x in d0["jump_cand"][:5]] == [106, 326, 546, 766, 986]
          and [[round(v, 4) for v in r] for r in d0["oil"][:5]] == [[66, 1.7373], [156, -2.8989], [246, -6.072, 6.072], [336, -4.5088], [426, -3.2252]]
          and d0["traffic_n"] == 13 and tr == [(461.387, 0, -4.9225, 0, 0), (660.224, 0, -4.9225, 6, 0), (903.889, 1, 0.0, 1, 2),
                                               (1080.702, 0, -4.9225, 1, 0), (1324.205, 1, 0.0, 0, 2)]
          and abs(d0["phi"] - 3.987779) < 5e-7)
    ck("摆法 = CHAOS_EFFECTS.md 的对照表（seed 123456、L 2784.923、hw 8.95）", ok)
    ck("不传 no_place / 空表时摆法完全一样", chaos_layout(123456, Lk, 8.95, []) == d0 == chaos_layout(123456, Lk, 8.95, ()))
    sets = [(n, cp_map(n)["spline"], cp_map(n)["no_place"]) for n in maps if cp_map(n)["no_place"] and cp_map(n)["spline"] > 0]
    sets = sets or [("合成区间（各图还没有 no_place）", Lk, [[100.0, 300.0], [305.0, 420.0], [1000.0, 1100.0], [2700.0, 2784.0]])]
    for name, Ls, npl in sets:
        plain, moved = chaos_layout(123456, Ls, 8.95), chaos_layout(123456, Ls, 8.95, npl)
        raw = plain["boost"] + plain["jump_cand"] + [r[0] for r in plain["oil"]] + [c["s"] % Ls for c in plain["traffic"]]
        got = moved["boost"] + moved["jump_cand"] + [r[0] for r in moved["oil"]] + [c["s"] for c in moved["traffic"]]
        inside, wrap = [], []
        for x, y in zip(raw, got):
            if any(a0 <= y <= b0 for a0, b0 in npl):
                (wrap if np_shift(x, npl, 0.0) >= Ls else inside).append(round(y, 2))
        same = (got == [np_shift(x, npl, Ls) for x in raw] and plain["rng"] == moved["rng"] and plain["phi"] == moved["phi"]
                and [r[1:] for r in plain["oil"]] == [r[1:] for r in moved["oil"]]
                and [(c["lane"], c["lat"], c["model"], c["paint"]) for c in plain["traffic"]]
                == [(c["lane"], c["lat"], c["model"], c["paint"]) for c in moved["traffic"]])
        ck("%s：顺延后没有摆放点落在区间里，个数 / 横向 / 车型 / 随机数不变" % name, same and not inside,
           "%d 个摆放点%s%s" % (len(got), "，落在区间里：%s" % inside if inside else "",
                              "；顺延过终点、取模后又落进开头区间的（按规则不再顺延）：%s" % wrap if wrap else ""))

    # 加速检查（规格14 §1.12）：车在空中（第 1 字节 bit7 着地没置位）和落地后 0.5 秒内不查，之后照查
    def accel_hits(segs):
        """segs = [(秒数, 起速, 终速, 着地)]，30Hz 合成车辆记录喂给 CarCheck，返回记了几次“加速异常”"""
        cc, x, t0, n = CarCheck(), 0.0, 0.0, 0
        for dur, v0, v1, g in segs:
            m = int(round(dur * 30))
            for i in range(m):
                tt, v = t0 + i / 30.0, v0 + (v1 - v0) * i / m
                x += v / 30.0
                rec = dict(slot=1, flags=F_GROUNDED if g else 0, time=int(round(tt * 1000)), pos=[x, 0.0, 0.0], vel=[v, 0.0, 0.0], fx=0,
                           dist=x, lap=1)
                n += sum(1 for why, _ in cc.check(1, rec, 100.0 + tt, 102.0, 0.0, racing=True, clock=False) if why == "加速异常")
            t0 += m / 30.0
        return n
    na = accel_hits([(1.0, 30, 30, True), (1.0, 30, 70, False), (1.0, 70, 70, True)])
    nb = accel_hits([(1.0, 30, 30, True), (0.5, 30, 30, False), (0.4, 30, 45, True), (1.0, 45, 45, True)])
    nc = accel_hits([(1.0, 30, 30, True), (0.5, 30, 30, False), (0.6, 30, 30, True), (0.4, 30, 50, True), (0.5, 50, 50, True)])
    nd = accel_hits([(1.0, 30, 30, True), (0.4, 30, 50, True), (0.5, 50, 50, True)])
    ck("加速检查：在空中 30 → 70 m/s（40 m/s²）不报", na == 0, "记了 %d 次" % na)
    ck("加速检查：落地后 0.4 秒内 +37.5 m/s² 不报", nb == 0, "记了 %d 次" % nb)
    ck("加速检查：落地 0.6 秒后 +50 m/s² 照报", nc >= 1, "记了 %d 次" % nc)
    ck("加速检查：一直着地 +50 m/s² 照报", nd >= 1, "记了 %d 次" % nd)
    car = FakeCar(center=[0.0, 0.0, 0.0])
    g0 = car.state(1)["flags"] & F_GROUNDED
    car.vz, car.z = 16.0, 0.01
    car.step(0.5)
    g1 = car.state(1)["flags"] & F_GROUNDED
    ck("假车第 1 字节 bit7：贴地时置、被抛起在空中时不置", bool(g0) and not g1)

    # 冲线：进度跳到 圈数 × L_route 的那条带幽灵位，不查“进度”（不带幽灵位会记）
    Lr, Lmn, tms = 2450.74, 2358.22, top_ms("HeroCar")
    r1 = dict(slot=1, flags=F_GROUNDED, time=0, pos=[0.0, 0.0, 0.0], vel=[30.0, 0.0, 0.0], fx=0, dist=1200.0, lap=1)
    r2 = dict(r1, flags=F_GROUNDED | F_FINISHED | F_GHOST, time=33, pos=[1.0, 0.0, 0.0], dist=3 * Lr, lap=3)
    c1, c2 = CarCheck(), CarCheck()
    c1.check(1, r1, 0.0, tms, Lr, racing=True, clock=False)
    c2.check(1, r1, 0.0, tms, Lr, racing=True, clock=False)
    o1 = c1.check(1, r2, 0.033, tms, Lr, racing=True, clock=False)
    o2 = c2.check(1, dict(r2, flags=F_GROUNDED | F_FINISHED), 0.033, tms, Lr, racing=True, clock=False)
    ck("冲线那条进度跳到 圈数 × L_route：带幽灵位不记“进度异常”，不带会记", not any(w == "进度异常" for w, _ in o1) and any(w == "进度异常" for w, _ in o2))

    # 成绩下限（规格14 §1.12）：完成时间 < 圈数 × L_min ÷ (极速 × 1.12)，或冲线前 3 秒内最大进度 < 圈数 × L_route − 300
    lim = 3 * Lmn / (tms * 1.12) * 1000
    cases = [((lim - 1, tms, Lr, Lmn, 3, 3 * Lr), True), ((lim + 1, tms, Lr, Lmn, 3, 3 * Lr), False),
             ((200000, tms, Lr, Lmn, 3, 3 * Lr - 301), True), ((200000, tms, Lr, Lmn, 3, 3 * Lr - 299), False),
             ((3 * Lr / (tms * 1.12) * 1000 - 1, tms, Lr, 0.0, 3, 3 * Lr), True)]
    bad = [c for c, w in cases if finish_bad(*c) != w]
    ck("成绩下限 finish_bad（L_min 定时间下限、L_route 定冲线进度）", not bad, "黑潮 3 圈下限 %.1f 秒%s" % (lim / 1000, "，不对：%s" % bad if bad else ""))
    cc = CarCheck()
    cc.check(0, dict(r2, slot=0), 10.0, tms, Lr, racing=True, clock=False)
    w0 = HostWatch(cc, Scores())
    st = dict(phase="race", players=[dict(slot=0, finish_ms=int(lim) + 5000)])
    a1 = w0.on_state(st, 10.1, tms)
    w0.set_track(Lr, Lmn, 3)
    a2 = w0.on_state(st, 10.1, tms)
    a3 = HostWatch(cc, Scores(), Lr, min_len=Lmn).on_state(dict(phase="race", players=[dict(slot=0, finish_ms=int(lim) - 5000)]), 10.1, tms)
    ck("查房主的成绩：不知道路线长不查，set_track 后正常成绩不报、太快的当场判“成绩不可能”", a1 == [] and a2 == [] and a3[:1] == [("成绩不可能", 20.0)],
       "%s / %s / %s" % (a1, a2, a3))

    nf = res.count(False)
    print("cptest：%d 项，PASS %d，FAIL %d" % (len(res), len(res) - nf, nf), flush=True)
    return 0 if nf == 0 else 1


def now():
    return time.monotonic()


def ms_clock():
    return int((now() - CLOCK0) * 1000) & 0xFFFFFFFF


def top_ms(car_id):
    return CAR_TOP_KMH.get(str(car_id), 400.0) / 3.6


# ---------------------------------------------------------------- 安全（协议“安全”）
# 共享密钥拆成几段异或存放（它不是真正的秘密，只挡改包的人）；三端（UE ApexNetSecret.h、移动版 guard.gd、这里）必须一样
_SA = "7cb2d77505963299319facd55eb25f00d2371a97bbb071e95cd95e41923fc4a2"


def _secret():
    a = bytes.fromhex(_SA)
    b = bytes.fromhex(_SB)
    return bytes(x ^ y ^ ((i * 73 + 0x5B) & 0xFF) for i, (x, y) in enumerate(zip(a, b)))


def hmac256(key, msg):
    return hmac.new(key, msg, hashlib.sha256).digest()


def session_key(room, cn, hn):
    return hmac256(SECRET, ("apex-session-v2|%d|%s|%s" % (int(room), cn, hn)).encode("utf-8"))


def mac8(key, data):
    return hmac256(key, data)[:8]


def pack(ptype, payload=b"", key=None, bad=False):
    """包头 + 负载（+ 8 字节 MAC；DISCOVER / ROOM 不带）。bad=True 故意签错（测试“MAC 不对就丢”）"""
    raw = b"APXD" + bytes([PROTO, ptype, 0, 0]) + payload
    if ptype in NO_MAC:
        return raw
    m = mac8(key or b"x", raw)
    if bad:
        m = bytes([m[0] ^ 0x5A]) + m[1:]
    return raw + m


def jbytes(obj):
    return json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def jpack(ptype, obj, key=None, bad=False):
    return pack(ptype, jbytes(obj), key, bad)


def mac_ok(key, signed, mac):
    return key is not None and mac is not None and hmac.compare_digest(mac8(key, signed), mac)


_SB = "c5a1b83d3cdd000021aad640866919e966dc88cbd4bbf036b212f40843ce5ad2"
SECRET = _secret()
K0 = hmac256(SECRET, b"apex-join-v2")


def rand_hex64():
    return "%016x" % random.getrandbits(64)


# ---------------------------------------------------------------- 车辆记录（60 字节）
CAR_FMT = "<BBHI3f3h3h3ffbBHbBfBB"
assert struct.calcsize(CAR_FMT) == 60


def car_pack(c):
    def u(v):
        return max(-32767, min(32767, int(round(v * 32767))))
    return struct.pack(CAR_FMT, c["slot"], c["flags"], c["seq"] & 0xFFFF, c["time"] & 0xFFFFFFFF,
                       *c["pos"], *(u(x) for x in c["fwd"]), *(u(x) for x in c["up"]), *c["vel"], c["yaw"],
                       max(-127, min(127, int(round(c["steer"] * 2)))), max(0, min(255, int(c["thr"] * 255))),
                       max(0, min(65535, int(c["rpm"]))), max(-127, min(127, c["gear"])), max(0, min(255, c["lap"])),
                       c["dist"], max(0, min(255, int(c["skid"] * 255))), c.get("fx", 0) & 0xFF)


REC_MAX_POS = 1e5          # 车辆记录的数值上限：|pos| < 1e5 米、|v| < 1000 m/s（随机效果“火箭引擎”是 ×6 极速，不能卡 300）
REC_MAX_VEL = 1000.0


def _norm(a):
    return math.sqrt(sum(x * x for x in a))


def car_unpack(b):
    """60 字节 → dict。数值检查（协议“车辆记录”）不过返回 None：整条丢掉，不存、不转发、不判定。
    每个数有限；|pos| < 1e5；|v| < 1000；fwd、up 不是零向量（长度 ≥ 0.5）且 |fwd·up| < 0.5（之后按单位向量用）"""
    v = struct.unpack(CAR_FMT, b)
    pos, vel = list(v[4:7]), list(v[13:16])
    f = [x / 32767 for x in v[7:10]]
    u = [x / 32767 for x in v[10:13]]
    if v[0] >= MAX_PLAYERS or not all(math.isfinite(x) for x in pos + vel + [v[16], v[22]]):
        return None
    nf, nu = _norm(f), _norm(u)
    if _norm(pos) >= REC_MAX_POS or _norm(vel) >= REC_MAX_VEL or nf < 0.5 or nu < 0.5:
        return None
    f = [x / nf for x in f]
    u = [x / nu for x in u]
    if abs(f[0] * u[0] + f[1] * u[1] + f[2] * u[2]) >= 0.5:
        return None
    return dict(slot=v[0], flags=v[1], seq=v[2], time=v[3], pos=pos, fwd=f, up=u, vel=vel, yaw=v[16], steer=v[17] / 2, thr=v[18] / 255,
                rpm=v[19], gear=v[20], lap=v[21], dist=v[22], skid=v[23] / 255, fx=v[24])


def seq_newer(a, b):
    d = (a - b) & 0xFFFF
    return d != 0 and d < 0x8000


def vec3(a):
    if isinstance(a, (list, tuple)) and len(a) >= 3:
        try:
            v = [float(a[0]), float(a[1]), float(a[2])]
        except (TypeError, ValueError):
            return None
        if all(math.isfinite(x) for x in v):
            return v
    return None


def dist3(a, b):
    return math.sqrt((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2 + (a[2] - b[2]) ** 2)


def hdist(a, b):
    return math.hypot(a[0] - b[0], a[1] - b[1])


# ---------------------------------------------------------------- 网卡（协议“找房间 / 网卡顺序”）
def ip2int(ip):
    return struct.unpack("!I", socket.inet_aton(ip))[0]


def int2ip(n):
    return socket.inet_ntoa(struct.pack("!I", n & 0xFFFFFFFF))


def is_private(ip):
    try:
        a, b = [int(x) for x in ip.split(".")[:2]]
    except ValueError:
        return False
    return a == 10 or (a == 172 and 16 <= b <= 31) or (a == 192 and b == 168)


def nic_rank(name, ip):
    virt = any(k in name.lower() for k in VIRTUAL_NIC)
    pref = 0 if ip.startswith("192.168.") else (1 if ip.startswith("10.") else 2)
    return (1 if virt else 0, pref)


def list_nics():
    """[(名字, IPv4, 前缀长度)]：只要私有地址，虚拟网卡 / VPN 排最后，其余按 192.168 → 10 → 172.16"""
    out = []
    try:
        if sys.platform.startswith("win"):
            cmd = ("[Console]::OutputEncoding = [Text.Encoding]::UTF8; "
                   "Get-NetIPAddress -AddressFamily IPv4 | Select-Object InterfaceAlias,IPAddress,PrefixLength | ConvertTo-Json -Compress")
            r = subprocess.run(["powershell", "-NoProfile", "-Command", cmd], capture_output=True, timeout=10)
            data = json.loads(r.stdout.decode("utf-8", "replace") or "[]")
            for d in ([data] if isinstance(data, dict) else data):
                out.append((str(d.get("InterfaceAlias", "")), str(d.get("IPAddress", "")), int(d.get("PrefixLength", 24))))
        elif sys.platform == "darwin":
            r = subprocess.run(["ifconfig"], capture_output=True, timeout=10, text=True)
            name = ""
            for line in r.stdout.splitlines():
                m = re.match(r"^(\S+):", line)
                if m:
                    name = m.group(1)
                m = re.search(r"inet (\d+\.\d+\.\d+\.\d+) netmask 0x([0-9a-f]+)", line)
                if m:
                    out.append((name, m.group(1), bin(int(m.group(2), 16)).count("1")))
        else:
            r = subprocess.run(["ip", "-o", "-4", "addr", "show"], capture_output=True, timeout=10, text=True)
            for line in r.stdout.splitlines():
                m = re.search(r"^\d+:\s+(\S+)\s+inet (\d+\.\d+\.\d+\.\d+)/(\d+)", line)
                if m:
                    out.append((m.group(1), m.group(2), int(m.group(3))))
    except Exception:
        out = []
    if not out:
        # 拿不到网卡信息：按主机名解析出的地址、/24
        try:
            for ai in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
                out.append(("", ai[4][0], 24))
        except OSError:
            pass
    seen = set()
    res = []
    for n, ip, pf in out:
        if any(k in n.lower() for k in CELL_NIC):
            continue
        if is_private(ip) and ip not in seen:
            seen.add(ip)
            res.append((n, ip, max(0, min(32, pf))))
    res.sort(key=lambda x: nic_rank(x[0], x[1]))
    return res


def subnet_bcast(ip, prefix):
    mask = (0xFFFFFFFF << (32 - prefix)) & 0xFFFFFFFF if prefix > 0 else 0
    return int2ip((ip2int(ip) & mask) | (~mask & 0xFFFFFFFF))


def subnet_hosts(ip, prefix):
    """子网里的每个地址（子网大于 /22 时只扫本机所在的 /22），不含自己"""
    pf = max(prefix, 22)
    if pf >= 31:
        return []
    mask = (0xFFFFFFFF << (32 - pf)) & 0xFFFFFFFF
    me = ip2int(ip)
    net = me & mask
    bc = net | (~mask & 0xFFFFFFFF)
    return [int2ip(x) for x in range(net + 1, bc) if x != me]


def interleave(lists):
    out = []
    i = 0
    while any(i < len(l) for l in lists):
        for l in lists:
            if i < len(l):
                out.append(l[i])
        i += 1
    return out


class Finder:
    """找房间 / 被找到：每 1.5 秒发一轮广播，另按每秒约 32 个逐个单播扫描子网（扫完隔 2 秒再从头）"""

    def __init__(self, peer, ports, sweep_port, extra=(), use_nics=True):
        self.p = peer
        self.ports = ports
        self.sweep_port = sweep_port
        self.extra = list(extra)
        self.use_nics = use_nics and peer.a.ifaces == "auto"
        self.nics = list_nics() if self.use_nics else []
        self.nic_t = now()
        self.last_bc = -100.0
        self.sweep = []
        self.si = 0
        self.round_end = -100.0
        self.acc = 0.0
        self.last = now()
        self._build()
        peer.log("nics", nics=[dict(name=n, ip=ip, prefix=pf) for n, ip, pf in self.nics])

    def _build(self):
        # 127.0.0.1：同一台电脑开两个游戏（客户端的 DISCOVER 协议里就有；房主的 ROOM 也发一份，--no-discover 在同一台机器上才找得到）
        bc = [("255.255.255.255", p) for p in self.ports] + [("127.0.0.1", p) for p in self.ports]
        for _, ip, pf in self.nics:
            b = subnet_bcast(ip, pf if pf < 31 else 24)
            bc += [(b, p) for p in self.ports]
        self.bcast = bc + self.extra
        self.sweep = interleave([subnet_hosts(ip, pf) for _, ip, pf in self.nics])

    def tick(self, payload_fn):
        t = now()
        if self.use_nics and t - self.nic_t > 30.0:
            self.nic_t = t
            self.nics = list_nics()
            self._build()
        if t - self.last_bc >= 1.5:
            self.last_bc = t
            raw = payload_fn()
            for a in self.bcast:
                self.p.send(a, raw)
        if self.si >= len(self.sweep) and t - self.round_end >= 2.0 and self.sweep:
            self.si = 0
        self.acc = min(self.acc + (t - self.last) * SWEEP_RATE, 4.0)
        self.last = t
        raw = None
        while self.acc >= 1.0 and self.si < len(self.sweep):
            raw = raw or payload_fn()
            self.p.send((self.sweep[self.si], self.sweep_port), raw)
            self.si += 1
            self.acc -= 1.0
            if self.si >= len(self.sweep):
                self.round_end = t


# ---------------------------------------------------------------- 反作弊（协议“反作弊”）
class Scores:
    """违规分：每秒减 1；记最近 10 秒每条违规的原因，踢人时用分数最多的那个原因"""

    def __init__(self):
        self.v = {}
        self.hist = {}

    def decay(self, dt):
        """每秒减 1（客户端查房主“待确认”的 2 秒里 host_flag 也照常减，同 UE，规格13 §4.2）"""
        for s in self.v:
            self.v[s] = max(0.0, self.v[s] - dt)

    def forgive(self, s, wins, t):
        """放宽信息兜底（规格13 §4.2）：已经记了的分落在放宽窗口里、正好是这个窗口放宽的那一项，按原因退回（最多追溯 10 秒）。返回退了多少分"""
        h = self.hist.get(s)
        if not wins or not h:
            return 0.0
        back = sum(p for tt, r, p in h if t - tt <= 10.0 and relaxed(r, tt, wins))
        if back > 0:
            self.hist[s] = [e for e in h if not (t - e[0] <= 10.0 and relaxed(e[1], e[0], wins))]
            self.v[s] = max(0.0, self.v.get(s, 0.0) - back)
        return back

    def add(self, s, pts, reason, t):
        self.v[s] = self.v.get(s, 0.0) + pts
        h = self.hist.setdefault(s, [])
        h.append((t, reason, pts))
        while h and t - h[0][0] > 10.0:
            h.pop(0)
        return self.v[s]

    def get(self, s):
        return self.v.get(s, 0.0)

    def reason(self, s, t):
        tot = {}
        for tt, r, p in self.hist.get(s, []):
            if t - tt <= 10.0:
                tot[r] = tot.get(r, 0.0) + p
        return max(tot, key=tot.get) if tot else ""

    def drop(self, s):
        self.v.pop(s, None)
        self.hist.pop(s, None)


CLOCK_WIN = 30.0           # 时钟：≥ 30 秒窗口，超出 ±5%，连续 3 次判定起每次计分（第 4 次就踢）
CLOCK_TOL = 0.05
CLOCK_RUN = 3
CLOCK_HOST_TOL = 0.025     # “大多数同向偏”：最近 5 秒内有读数的车至少 2 辆、超过一半往同一方向偏 2.5% 以上 → 房主这边的问题，不判
CLOCK_HOST_WIN = 5.0
FX_OK = {1: 4.5, 2: 11.5}  # 道具效果位：合法 use 之后多久内带着算正常（氮气 1.8 秒 / 护盾 8 秒，按真实时间留足余量）
FX_GRACE = 1.0             # 异常持续 1 秒才算，每一段只记一次
FX_PTS = 6
HIT_GRACE = 0.5             # 加速：被道具打中（第 59 字节 bit2）的记录、以及这个位灭掉后这么多秒内（发送方时钟）不查
AIR_GRACE = 0.5             # 加速（规格14 §1.12）：车在空中（第 1 字节 bit7 着地没置位）的记录、以及落地后这么多秒内（发送方时钟）不查


class CarCheck:
    """车辆记录检查（协议“反作弊”表）：每个槽一份状态，check() 返回这条记录的违规 [(原因, 分)]。
    dt 一律用发送方时钟（记录第 4 字节的毫秒），不受网络抖动影响；时钟一项用 2 秒小窗里延迟最小的那条记录比，抗抖动"""

    def __init__(self):
        self.st = {}

    def clock_host_side(self, slot, d, t):
        """时钟“大多数同向偏”：最近 5 秒内有读数的车（含这辆）至少 2 辆，并且超过一半往同一方向偏 2.5% 以上
        → 房主这边的问题（房主卡顿 / 时钟不准），这一次不判"""
        n = same = 1
        for k, o in self.st.items():
            if k == slot or t - o.get("ck_rt", -1e9) > CLOCK_HOST_WIN:
                continue
            n += 1
            r = o.get("ck_ratio", 1.0)
            if (d > 0 and r > 1 + CLOCK_HOST_TOL) or (d < 0 and r < 1 - CLOCK_HOST_TOL):
                same += 1
        return n >= 2 and same * 2 > n

    def reset(self, slot=None):
        if slot is None:
            self.st.clear()
        else:
            self.st.pop(slot, None)

    def recent_dist(self, slot, t):
        s = self.st.get(slot)
        if not s:
            return -1e9
        ds = [d for tt, d in s["dists"] if t - tt <= 3.0]
        return max(ds) if ds else -1e9

    def check(self, slot, rec, recv_t, tms, track_len=0.0, racing=False, others=(), uses=None, clock=True, relax=None):
        """relax：随机效果的放宽（Peer.relax_for）：speed 车速上限倍率（> 1 时加速一项不查）、air 加速一项不查、
        teleport 不查瞬移、进度和加速（乾坤大挪移连车速一起换成对方的）、fx 这些效果位不算道具异常"""
        out = []
        s = self.st.get(slot)
        if s is None:
            s = self.st[slot] = dict(prev=None, ut=0.0, win=[], near=-1e9, ck=[], ck_t0=recv_t, ck_next=0.0, ck_bad=0, ck_ratio=1.0,
                                     ck_rt=-1e9, last_recv=recv_t, fx={}, fxc={}, dists=[], hit_ut=-1e9, air_ut=-1e9)
        relax = relax or {}
        rk = relax.get("speed", 1.0)
        r_air, r_tp, r_fx = relax.get("air", False), relax.get("teleport", False), relax.get("fx", 0)
        prev = s["prev"]
        ut = 0.0
        if prev is not None:
            d = (rec["time"] - prev["time"]) & 0xFFFFFFFF
            if d >= 0x80000000:
                d -= 0x100000000
            ut = s["ut"] + d / 1000.0
        pos, vel = rec["pos"], rec["vel"]
        ghost = (rec["flags"] & F_GHOST) != 0
        hs = math.hypot(vel[0], vel[1])
        # 车速：水平速度 > 极速 × 1.12（× 随机效果放宽倍率）+ 8
        if hs > tms * 1.12 * rk + 8.0:
            out.append(("车速异常", 2))
        # 加速：≥ 0.25 秒窗口里平均增加率 > 32 m/s²，且窗口里 8 米内没有别的车。只看增加，减速不算（撞墙一下扣掉 85% 车速，
        # 一帧里的减速度能上千 m/s²）。只在竞速比赛中查：游乐场的翻滚环 / 半管 / 碗池壁上竖直和水平速度互相转换，会误报。
        # 随机效果放宽速度 / 空中 / 传送的窗口里，以及被道具打中（第 59 字节 bit2）的记录和这个位灭掉后 HIT_GRACE 秒内不查
        # （中招会被抛起，落地一弹水平速度会突然涨）；规格14 §1.12：任何时候车在空中（第 1 字节 bit7 着地没置位）的记录和落地后
        # AIR_GRACE 秒内也不查（飞坡、从坡上冲下来落地）；不查的时候窗口从头算
        for o in others:
            if dist3(o, pos) < 8.0:
                s["near"] = ut
        if rec["fx"] & 4:
            s["hit_ut"] = ut
        if not rec["flags"] & F_GROUNDED:
            s["air_ut"] = ut
        if not racing or rk > 1.0 or r_air or r_tp or ut - s["hit_ut"] < HIT_GRACE or ut - s["air_ut"] < AIR_GRACE:
            s["win"] = [(ut, hs)]
        else:
            win = s["win"]
            win.append((ut, hs))
            while len(win) > 2 and ut - win[0][0] > 1.5:
                win.pop(0)
            for t0, h0 in reversed(win[:-1]):
                if ut - t0 >= 0.25:
                    if (hs - h0) / (ut - t0) > 32.0 and s["near"] < t0:
                        out.append(("加速异常", 3))
                        s["win"] = [(ut, hs)]
                    break
        if prev is not None and not r_tp:
            dt = ut - s["ut"]
            # 瞬移：位置差 > |v|·dt × 1.5 + 6，且新记录没有幽灵位
            v = max(math.sqrt(sum(x * x for x in vel)), math.sqrt(sum(x * x for x in prev["vel"])))
            if not ghost and dist3(pos, prev["pos"]) > v * max(dt, 0.0) * 1.5 + 6.0:
                out.append(("瞬移", 6))
            # 进度（竞速、知道路线长 L_route 时；规格14 进度是路线米，规则和阈值不变）：dist 增长 > 极速 × 1.15 × dt + 10
            if racing and track_len > 0 and not ghost and dt >= 0.02 and rec["dist"] - prev["dist"] > tms * 1.15 * rk * dt + 10.0:
                out.append(("进度异常", 4))
        # 时钟：发送方时钟走过的时间 ÷ 收到的时间，≥ 30 秒窗口里超出 0.95–1.05，连续 3 次判定才计分（每次 +12）；
        # 大多数车同时朝同一方向偏 = 房主这边的问题，不判
        if clock:
            if prev is not None and recv_t - s["last_recv"] > 1.0:
                s["ck"] = []                       # 中间断过（对方休眠 / 卡住 / 切后台）：重新量
                s["ck_t0"] = recv_t
                s["ck_bad"] = 0
            off = recv_t - ut
            b = int(recv_t / 0.5)
            ck = s["ck"]
            if ck and ck[-1][0] == b:
                if off < ck[-1][3]:
                    ck[-1] = (b, recv_t, ut, off)
            else:
                ck.append((b, recv_t, ut, off))
            while ck and recv_t - ck[0][1] > CLOCK_WIN + 4.0:
                ck.pop(0)
            if recv_t - s["ck_t0"] >= CLOCK_WIN + 3.5 and recv_t >= s["ck_next"]:
                s["ck_next"] = recv_t + 2.5
                a = min((c for c in ck if recv_t - CLOCK_WIN - 3.5 <= c[1] <= recv_t - CLOCK_WIN - 1.5), key=lambda c: c[3], default=None)
                bb = min((c for c in ck if c[1] >= recv_t - 1.5), key=lambda c: c[3], default=None)
                if a and bb and bb[1] - a[1] >= CLOCK_WIN:
                    ratio = (bb[2] - a[2]) / (bb[1] - a[1])
                    s["ck_ratio"], s["ck_rt"] = ratio, recv_t
                    d = 1 if ratio > 1 + CLOCK_TOL else (-1 if ratio < 1 - CLOCK_TOL else 0)
                    if d == 0 or self.clock_host_side(slot, d, recv_t):
                        s["ck_bad"] = 0
                    else:
                        s["ck_bad"] += 1
                        if s["ck_bad"] >= CLOCK_RUN:
                            out.append(("游戏速度被修改", 12))
        # 道具效果（房主）：效果位在最近一次合法 use（点亮这一位的任一道具）之后 bit_window_s 秒以外出现 = 异常
        # （氮气 4.5、护盾 11.5、超级氮气 / 牵引 7、无敌星 9.5、幽灵 8，见 FX_BITS）。
        # 异常持续 1 秒才算（use 可能比车辆记录晚到），每一段异常只记一次（+6）。
        # 账本里他正拿着这个道具（use 全丢了）时房主先补记一次 use（Host.fx_backfill），不会走到这里；随机效果放宽的位不查
        if uses is not None:
            fxb = rec["fx"] & ~r_fx
            for bit, (win, ids) in FX_BITS.items():
                used = max((uses.get(i, -1e9) for i in ids), default=-1e9)
                if not (fxb & bit) or recv_t - used <= win:
                    s["fx"][bit], s["fxc"][bit] = None, False      # 这一段结束
                    continue
                if s["fx"].get(bit) is None:
                    s["fx"][bit] = recv_t                          # 一段异常开始
                elif recv_t - s["fx"][bit] >= FX_GRACE and not s["fxc"].get(bit):
                    s["fxc"][bit] = True
                    out.append(("道具异常", FX_PTS))
        s["prev"] = rec
        s["ut"] = ut
        s["last_recv"] = recv_t
        s["dists"].append((recv_t, rec["dist"]))
        while s["dists"] and recv_t - s["dists"][0][0] > 3.0:
            s["dists"].pop(0)
        return out


def roll_item(rank, n, u=None):
    """按名次抽道具（规格13 §1.1）：f = (r − 1) / max(1, n − 1)，0 = 第一、1 = 最后；权重 = a + b·f（items.json 的 w，负数按 0）。
    u = [0, 1) 的随机数（不给就现抽）；和移动版 Items.roll_item 同一个算法"""
    f = (rank - 1) / max(1, n - 1)
    if ITEM_DEF:
        ws = [(k, max(0.0, ITEM_DEF[k]["w"][0] + ITEM_DEF[k]["w"][1] * f)) for k in ITEM_KINDS]
    else:
        ws = list(zip(ITEM_KINDS, [8 + 36 * f, 30 - 18 * f, 26 - 16 * f, 14 + 8 * f, 22 - 10 * f]))
    r = (random.random() if u is None else u) * sum(x for _, x in ws)
    for k, x in ws:
        if x <= 0:
            continue
        r -= x
        if r <= 0:
            return k
    return ITEM_KINDS[0]


# ---------------------------------------------------------------- 道具事件的收发
ITEM_RESEND = (0.0, 0.15, 0.35, 0.6, 1.0)
REGIVE_S = 6.0                # 账本里还拿着道具又来捡同一个箱子：这么多秒内重发原来的 give，之后（或换了箱子）清账重抽


class ItemLink:
    """道具事件（ITEM 包）：每个 1 秒内发 5 次（立刻、+0.15、+0.35、+0.6、+1.0 秒），收到的按 (race, slot, id, kind) 去重"""

    def __init__(self):
        self.seen = set()
        self.queue = []        # (发送时刻, 发送函数)
        self.seq = 0

    def make(self, slot, race, kind, **kw):
        self.seq += 1
        return dict(race=race, slot=slot, id=slot * (1 << 24) + self.seq, kind=kind, **kw)

    def first_time(self, j):
        key = (int(j.get("race", -1)), int(j.get("slot", -1)), int(j.get("id", 0)), str(j.get("kind", "")))
        if key in self.seen:
            return False
        self.seen.add(key)
        return True

    def schedule(self, send_fn):
        t = now()
        for d in ITEM_RESEND:
            self.queue.append((t + d, send_fn))
        self.pump()

    def pump(self):
        t = now()
        keep = []
        for due, fn in self.queue:
            if due <= t:
                fn()
            else:
                keep.append((due, fn))
        self.queue = keep

    def clear(self):
        self.seen.clear()
        self.queue = []


class FakeCar:
    """沿圆圈跑的假车：圆心 center（米，UE 坐标），半径 r，目标车速 v（米/秒），起步按 acc 加速（不能瞬间到速，否则会被判“加速异常”）"""

    def __init__(self, center, r=60.0, v=30.0, phase=0.0, acc=24.0):
        self.c = list(center)
        self.r, self.v, self.a, self.acc = r, v, phase, acc
        self.spd = 0.0
        self.seq = 0
        self.moving = False
        self.off = [0.0, 0.0, 0.0]     # 测试“瞬移”：整体平移
        self.z = 0.0                   # 随机效果“飞天”：离地高度、竖直速度
        self.vz = 0.0

    def step(self, dt, target=None):
        tgt = (self.v if target is None else target) if self.moving else 0.0
        if self.spd < tgt:
            self.spd = min(tgt, self.spd + self.acc * dt)
        else:
            self.spd = max(tgt, self.spd - self.acc * 2 * dt)
        self.a += self.spd / self.r * dt
        if self.z > 0.0 or self.vz > 0.0:
            self.vz -= 9.8 * dt
            self.z = max(0.0, self.z + self.vz * dt)
            if self.z <= 0.0:
                self.vz = 0.0

    def pos_fwd(self):
        x = self.c[0] + self.r * math.cos(self.a) + self.off[0]
        y = self.c[1] + self.r * math.sin(self.a) + self.off[1]
        # UE 坐标：沿 a 增加方向前进（X→Y 即向右转），车头 = 切线
        return [x, y, self.c[2] + self.off[2] + self.z], [-math.sin(self.a), math.cos(self.a), 0.0]

    def state(self, slot, lap=0, dist=0.0, flags=0, fx=0, clock=None, vel_override=None):
        p, f = self.pos_fwd()
        spd = self.spd if vel_override is None else vel_override
        self.seq += 1
        mv = self.spd > 0.05
        # 第 1 字节：bit1 大灯；bit7 着地只在车贴地时置（被弹起 / 飞天在空中时不置，规格14 §1.12 的加速检查按它放宽）
        return dict(slot=slot, flags=flags | (F_GROUNDED if self.z <= 0.0 else 0) | 2, seq=self.seq, time=ms_clock() if clock is None else clock, pos=p, fwd=f,
                    up=[0.0, 0.0, 1.0], vel=[f[0] * spd, f[1] * spd, self.vz], yaw=self.spd / self.r, steer=8.0 if mv else 0.0,
                    thr=0.7 if mv else 0.0, rpm=5200 if mv else 900, gear=3 if mv else 1, lap=lap, dist=dist, skid=0.0, fx=fx)


# ---------------------------------------------------------------- 联网房间：经服务器中转（relay/RELAY_PROTOCOL.md v1）
R_MAGIC = b"\xe7AR"
R_VER = 1
R = dict(HELLO=1, OPEN=2, LIST=3, JOIN=4, DATA=5, LEAVE=6, PING=7, ROOM=8, KICK=9, UDP_HELLO=10, UDP_ACK=11, UDP_OFF=12, REPORT=13,
         WELCOME=0x81, OPENED=0x82, ROOMS=0x83, JOINED=0x84, S_DATA=0x85, PEER=0x86, PONG=0x87, CLOSED=0x88, ERROR=0x89,
         UDP_CHAL=0x8A, UDP_OK=0x8B)
RELAY_IP = "relay"          # 中转模式下的“地址”：(RELAY_IP, peer 号)。peer 不是 LAN 的槽号
RELAY_RESUME = 15.0         # 断线后多久内能续上
RELAY_MAX_DATA = 1400       # DATA 负载（LAN 包）上限：WELCOME 没给 max_data（老服务器）时按它
RELAY_MAX_UDP = 1200        # DATA 负载走 UDP 的上限：WELCOME 没给 max_udp 时按它（手机网络常丢 IP 分片，宁小勿大）
RELAY_MAX_WS = 16000        # WebSocket 一帧 ≤ 16384 字节：DATA 负载最多 16000（WELCOME 的 max_data 再大也不超过它）
RELAY_UDP_STALE = 1.5       # 这么久没收到任何 UDP 包 → 在 WebSocket 上发 UDP_OFF、自己改走 WebSocket、重新握手
RELAY_WS_STALE = 10.0       # 这么久没在 WebSocket 上收到任何帧 → 当作半断，带 resume 重连
WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
RELAY_ERR = {"no_room": "没有这个房间号", "full": "房间已满（最多 8 人）", "locked": "房间正在比赛，结束后再加入",
             "version": "游戏版本不同，不能一起玩", "banned": "你已被这个房间移出，不能再加入", "limit": "服务器忙，稍后再试",
             "bad": "请求格式不对", "not_host": "只有房主能这样做", "in_room": "已经在房间里了", "relay_version": "中转协议版本不同",
             "cooldown": "你的房间刚被多数玩家举报作弊而关闭，10 分钟内不能再建房"}


def rframe(op, body=b""):
    return R_MAGIC + bytes((R_VER, op)) + body


def rjframe(op, obj):
    return rframe(op, jbytes(obj))


def ws_mask(data, key):
    n = len(data)
    if not n:
        return data
    k = (key * (n // 4 + 1))[:n]
    return (int.from_bytes(data, "little") ^ int.from_bytes(k, "little")).to_bytes(n, "little")


class RelayConn:
    """经服务器中转：WebSocket（必须）+ UDP 加速（可选）。同步、非阻塞，主循环里调 poll()。
    WebSocket 断了自动带 resume 重连（15 秒内续上：同一个房间、同一个 peer）；UDP 只走 DATA / PING（DATA 不超过 max_udp），1.5 秒收不到 UDP 包就发 UDP_OFF、改回 WebSocket、重新握手"""

    def __init__(self, peer, url, udp=False, insecure=False):
        self.p = peer
        self.url = url
        self.use_udp = udp
        self.insecure = insecure
        u = urlparse(url)
        self.secure = u.scheme == "wss"
        self.host = u.hostname or "127.0.0.1"
        self.port = u.port or (443 if self.secure else 80)
        self.path = u.path or "/"
        self.s = None
        self.rbuf = b""
        self.wbuf = b""
        self.state = "off"          # off / hello / ready / lost（等续上）/ dead
        self.tok = None
        self.resuming = False
        self.udp_port = 0
        self.udp = None
        self.udp_state = "off"      # off / hello / ok
        self.udp_tries = 0
        self.udp_t = 0.0
        self.udp_rx = 0.0
        self.udp_retry = 0.0        # UDP 握手失败后多久再试
        self.udp_fail_n = 0         # UDP 握手连续失败几轮（再试的间隔 5 → 15 → 30 秒；握上清零）
        self.udp_block = 0.0        # 测试（--relay-udp-gap-at）：到这个时刻前收到的 UDP 包全丢掉，模拟换网络
        self.ws_rx = 0.0            # WebSocket 上最近一次收到帧（判断半断：切后台回来、换网络）
        self.ws_ping = 0.0
        self.code = ""
        self.peer = -1
        self.lost_t = 0.0
        self.retry_t = 0.0
        self.ping_t = 0.0
        self.rtt = 0.0
        self.frames = []            # 控制消息 [(op, dict)]；另有 ("LOST", {}) 连不上 / ("GONE", {}) 续不上
        self.data = []              # 收到的 DATA [(from peer, LAN 包)]
        self.stats = collections.Counter()
        self.resumed = 0
        self.max_data = RELAY_MAX_DATA  # DATA 负载上限（WELCOME 的 max_data，WebSocket；现在的服务器 16000）
        self.max_udp = RELAY_MAX_UDP    # 走 UDP 的 DATA 负载上限（WELCOME 的 max_udp，现在 1200；没给按 1200）：更大的走 WebSocket

    # ---- WebSocket
    def connect(self, resume=None, timeout=8.0):
        s = socket.create_connection((self.host, self.port), timeout)
        if self.secure:
            ctx = ssl.create_default_context()
            if self.insecure:
                ctx.check_hostname = False
                ctx.verify_mode = ssl.CERT_NONE
            s = ctx.wrap_socket(s, server_hostname=self.host)
        key = base64.b64encode(os.urandom(16)).decode()
        s.sendall((f"GET {self.path} HTTP/1.1\r\nHost: {self.host}:{self.port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                   f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\nUser-Agent: apex-lan-peer\r\n\r\n").encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            b = s.recv(4096)
            if not b:
                raise OSError("握手时连接被关闭")
            buf += b
        head, _, rest = buf.partition(b"\r\n\r\n")
        want = base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest())
        if b" 101" not in head.split(b"\r\n", 1)[0] or want not in head:
            raise OSError("WebSocket 握手失败：" + head.split(b"\r\n", 1)[0].decode("latin-1"))
        s.setblocking(False)
        self.s, self.rbuf, self.wbuf = s, rest, b""
        self.ws_rx = self.ws_ping = now()
        hello = {"v": 1, "proto": PROTO, "c": CONTENT, "name": self.p.name, "plat": "py"}
        self.resuming = bool(resume)
        if resume:
            hello["resume"] = resume
        self.state = "hello"
        self.ws_send(rjframe(R["HELLO"], hello))
        self.parse_ws()

    def ws_send(self, payload, opcode=0x2):
        if self.s is None:
            return
        n = len(payload)
        key = os.urandom(4)
        if n < 126:
            hdr = bytes((0x80 | opcode, 0x80 | n))
        elif n < 65536:
            hdr = bytes((0x80 | opcode, 0x80 | 126)) + struct.pack(">H", n)
        else:
            hdr = bytes((0x80 | opcode, 0x80 | 127)) + struct.pack(">Q", n)
        self.wbuf += hdr + key + ws_mask(payload, key)
        self.flush()

    def flush(self):
        while self.wbuf and self.s is not None:
            try:
                n = self.s.send(self.wbuf)
            except (BlockingIOError, InterruptedError, ssl.SSLWantWriteError, ssl.SSLWantReadError):
                return
            except OSError:
                self.on_lost()
                return
            self.wbuf = self.wbuf[n:]

    def parse_ws(self):
        while self.s is not None and len(self.rbuf) >= 2:
            op, n, i = self.rbuf[0] & 0x0F, self.rbuf[1] & 0x7F, 2
            if n == 126:
                if len(self.rbuf) < 4:
                    return
                n, i = struct.unpack(">H", self.rbuf[2:4])[0], 4
            elif n == 127:
                if len(self.rbuf) < 10:
                    return
                n, i = struct.unpack(">Q", self.rbuf[2:10])[0], 10
            if len(self.rbuf) < i + n:
                return
            payload, self.rbuf = self.rbuf[i:i + n], self.rbuf[i + n:]
            if op == 0x8:
                self.on_lost()
                return
            if op == 0x9:
                self.ws_send(payload, 0xA)
            elif op == 0x2:
                self.dispatch(payload, "ws")

    def drop(self):
        """测试：模拟断网（不发关闭帧直接断开 TCP），之后自动带 resume 续上"""
        self.p.log("relay_drop")
        if self.s is not None:
            try:
                self.s.close()
            except OSError:
                pass
            self.s = None
        self.on_lost()

    def on_lost(self):
        if self.s is not None:
            try:
                self.s.close()
            except OSError:
                pass
            self.s = None
        if self.state == "ready" and self.tok:
            # 刚断：立刻重连，15 秒窗口从这里算
            self.state = "lost"
            self.lost_t = self.retry_t = now()
            self.udp_state = "off"
            self.p.log("relay_lost")
        elif self.state == "hello" and self.resuming:
            self.state = "lost"              # 这次续上没成：1 秒后再试，窗口不重算
            self.retry_t = now() + 1.0
        elif self.state not in ("lost", "dead"):
            self.state = "dead"
            self.frames.append(("LOST", {}))

    # ---- UDP
    def udp_start(self):
        if not (self.use_udp and self.udp_port):
            return
        if self.udp is None:
            self.udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            self.udp.setblocking(False)
            self.udp.connect((socket.gethostbyname(self.host), self.udp_port))
        self.udp_state, self.udp_tries, self.udp_t = "hello", 0, 0.0

    def udp_send(self, f):
        try:
            self.udp.send(f)
            return True
        except OSError:
            return False

    # ---- 收
    def dispatch(self, buf, via):
        if len(buf) < 5 or buf[:3] != R_MAGIC or buf[3] != R_VER:
            self.stats["bad"] += 1
            return
        op, body = buf[4], bytes(buf[5:])
        self.stats["rx_" + via] += 1
        if via == "udp":
            self.udp_rx = now()
        else:
            self.ws_rx = now()
        if op == R["S_DATA"]:
            if body:
                self.data.append((body[0], body[1:]))
            return
        if op == R["PONG"]:
            if len(body) >= 4:
                echo = struct.unpack("<I", body[:4])[0]
                r = (ms_clock() - echo) & 0xFFFFFFFF
                if r < 10000:
                    self.rtt = r if not self.rtt else self.rtt * 0.75 + r * 0.25
            return
        try:
            j = json.loads(body.decode("utf-8")) if body else {}
        except ValueError:
            return
        if not isinstance(j, dict):
            return
        if op == R["UDP_CHAL"]:
            if self.udp is not None and self.tok:
                self.udp_send(rjframe(R["UDP_ACK"], {"tok": self.tok, "n": j.get("n")}))
            return
        if op == R["UDP_OK"]:
            if self.udp_state != "ok":
                self.udp_state = "ok"
                self.udp_fail_n = 0
                self.p.log("relay_udp_ok", port=self.udp_port)
            return
        if op == R["WELCOME"]:
            self.tok = j.get("tok")
            self.udp_port = int(j.get("udp", 0) or 0)
            md, mu = j.get("max_data"), j.get("max_udp")
            self.max_data = min(RELAY_MAX_WS, max(RELAY_MAX_DATA, int(md))) if isinstance(md, (int, float)) else RELAY_MAX_DATA
            self.max_udp = int(mu) if isinstance(mu, (int, float)) and 0 < mu <= 1494 else RELAY_MAX_UDP
            self.state = "ready"
            if self.resuming:
                self.resuming = False
                if j.get("resumed"):
                    self.resumed += 1
                    self.p.log("relay_resumed", code=j.get("code"), peer=j.get("peer"), after=round(now() - self.lost_t, 2))
                else:
                    self.frames.append(("GONE", j))
            self.udp_start()
        elif op in (R["OPENED"], R["JOINED"]):
            self.code = str(j.get("code", ""))
            self.peer = int(j.get("peer", 0))
        elif op == R["CLOSED"]:
            self.code, self.peer = "", -1
        self.frames.append((op, j))

    def poll(self):
        t = now()
        if self.s is not None:
            self.flush()
            while self.s is not None:
                try:
                    b = self.s.recv(65536)
                except (BlockingIOError, InterruptedError, ssl.SSLWantReadError, ssl.SSLWantWriteError):
                    break
                except OSError:
                    self.on_lost()
                    break
                if not b:
                    self.on_lost()
                    break
                self.rbuf += b
            self.parse_ws()
        while self.udp is not None:
            try:
                b = self.udp.recv(65536)
            except (BlockingIOError, InterruptedError):
                break
            except OSError:
                break
            if t < self.udp_block:
                continue
            self.dispatch(b, "udp")
        if self.state == "lost":
            if t - self.lost_t > RELAY_RESUME:
                self.state = "dead"
                self.frames.append(("LOST", {}))
            elif t >= self.retry_t:
                self.retry_t = t + 1.0
                try:
                    self.connect(resume=self.tok, timeout=3.0)
                except OSError:
                    self.s = None
        if self.state != "ready":
            return
        # WebSocket 半断：10 秒没在 WebSocket 上收到帧（PING 的回包：只走 WebSocket 时每 2 秒、UDP 加速时每 4 秒一个）→ 带 resume 重连
        if t - self.ws_rx > RELAY_WS_STALE:
            self.stats["ws_stale"] += 1
            self.drop()
            return
        # 保活 + 量延迟：只走 WebSocket 时每 2 秒一个 PING；UDP 加速时每 0.5 秒一个、走 UDP（服务器 2 秒内收到过我们的 UDP 包才用 UDP 发过来，
        # 我们 1.5 秒收不到 UDP 包就当下行断了），另外每 4 秒在 WebSocket 上也发一个，确认 WebSocket 还活着
        if t - self.ping_t >= (0.5 if self.udp_state == "ok" else 2.0):
            self.ping_t = t
            self.send_frame(rframe(R["PING"], struct.pack("<I", ms_clock() or 1)), rt=True)
        if self.udp_state == "ok" and t - self.ws_ping >= 4.0:
            self.ws_ping = t
            self.ws_send(rframe(R["PING"], struct.pack("<I", ms_clock() or 1)))
        # UDP 1.5 秒没收到任何包（只丢下行、换了网络 / NAT 映射过期）：在 WebSocket 上发 UDP_OFF（服务器马上全改走 WebSocket，
        # 不再往收不到的 UDP 地址发），自己发 DATA 也改走 WebSocket（send_frame），然后重新握手
        if self.udp_state == "ok" and t - self.udp_rx > RELAY_UDP_STALE:
            self.stats["udp_stale"] += 1
            self.ws_send(rjframe(R["UDP_OFF"], {}))
            self.stats["udp_off"] += 1
            self.p.log("relay_udp_off")
            self.udp_state, self.udp_tries, self.udp_t = "hello", 0, 0.0
        # 握手：前 5 次每 0.3 秒一个，之后每秒一个，共 15 次（UDP 断一会儿又好了也能接上）；都没握上就先只用 WebSocket，
        # 5 / 15 / 30 秒后换一个新套接字再试
        if self.udp_state == "hello" and t - self.udp_t >= (0.3 if self.udp_tries < 5 else 1.0):
            if self.udp_tries >= 15:
                self.udp_fail_n += 1
                if self.udp is not None:
                    self.udp.close()
                    self.udp = None
                self.udp_state = "off"
                self.udp_retry = t + (5.0, 15.0, 30.0)[min(self.udp_fail_n, 3) - 1]
                self.p.log("relay_udp_fail")
            else:
                self.udp_tries += 1
                self.udp_t = t
                self.udp_send(rjframe(R["UDP_HELLO"], {"tok": self.tok, "pad": "x" * 96}))
        if self.udp_state == "off" and self.udp_retry and t >= self.udp_retry:
            self.udp_retry = 0.0
            self.udp_start()

    # ---- 发
    def send_frame(self, f, rt=False):
        if rt and self.udp_state == "ok" and now() - self.udp_rx < RELAY_UDP_STALE and self.udp_send(f):
            self.stats["tx_udp"] += 1
            return
        if self.state in ("ready", "hello"):
            self.ws_send(f)
            self.stats["tx_ws"] += 1

    def send_json(self, op, obj):
        self.send_frame(rjframe(op, obj))

    def send_data(self, to, pkt, ws=False):
        """DATA：ws=True 强制走 WebSocket（LEAVE 等要和后面的 KICK / LEAVE 保持先后顺序）。
        负载 > max_udp（1400，比如 5–8 人房间的 ROOM_STATE）走 WebSocket；> max_data（16000，老服务器没给就是 1400）不发，只计数"""
        if len(pkt) > self.max_data:
            self.stats["too_big"] += 1
            if self.stats["too_big"] == 1:
                self.p.log("relay_too_big", size=len(pkt), type=pkt[5] if len(pkt) > 5 else -1)
            return
        big = len(pkt) > self.max_udp
        if big:
            self.stats["tx_big"] += 1
        self.send_frame(rframe(R["DATA"], bytes((to,)) + pkt), rt=not ws and not big)

    def wait(self, ops, timeout=8.0):
        """阻塞等某种控制消息（建房 / 加入前用），返回 (op, dict)；超时 / 连接没了返回 (None, {})"""
        t0 = now()
        while now() - t0 < timeout:
            self.poll()
            for i, (op, j) in enumerate(self.frames):
                if op in ops or op in ("LOST", "GONE", R["ERROR"]):
                    del self.frames[i]
                    return op, j
            time.sleep(0.005)
        return None, {}

    def close(self):
        if self.s is not None:
            self.ws_send(rjframe(R["LEAVE"], {}))
            self.ws_send(struct.pack(">H", 1000), 0x8)
            self.state = "closing"          # 之后断开不再续上
            # 等发完、服务器关掉连接（最多 1.5 秒）再关：手里还有没读的数据时直接关，系统发 RST，服务器可能丢掉最后几帧（LEAVE）
            t0 = now()
            while self.s is not None and now() - t0 < 1.5:
                self.flush()
                try:
                    b = self.s.recv(65536)
                    if not b:
                        break
                except (BlockingIOError, InterruptedError, ssl.SSLWantReadError, ssl.SSLWantWriteError):
                    time.sleep(0.01)
                except OSError:
                    break
            if self.s is not None:
                try:
                    self.s.close()
                except OSError:
                    pass
                self.s = None
        self.state = "dead"


# ---------------------------------------------------------------- 公共
class Peer:
    def __init__(self, args):
        self.a = args
        self.log_f = open(args.log, "w", encoding="utf-8") if args.log else None
        self.events = {}
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        self.sock.setblocking(False)
        self.name = args.name
        self.car_id = args.car
        self.remote = {}       # slot -> 最近一条车辆记录
        self.remote_count = {}
        self.remote_fx = {}    # slot -> 收到过的道具效果位（按位或）
        self.items = ItemLink()
        self.items_rx = []     # 收到的道具事件（去重后）
        self.mac_bad = 0
        self.start = now()
        self.clock_k = 1.10 if args.cheat == "clock" else 1.0
        # 道具（自己这辆车）
        self.held = ""
        self.wait_until = 0.0
        self.use_at = 0.0
        self.nitro_until = 0.0
        self.shield_until = 0.0
        self.hit_until = 0.0   # 被道具打中（第 59 字节 bit2）到这个时刻（测试 --hit-test 用）
        self.mega_until = 0.0  # v2.13 自己用的道具：超级氮气 / 牵引光束（bit3）、无敌星（bit4）、幽灵（bit5）到这个时刻
        self.tow_until = 0.0
        self.tow_to = -1
        self.star_until = 0.0
        self.ghost_until = 0.0
        self.frozen_until = 0.0  # 被冰冻弹冻住（假车车速 0）到这个时刻
        self.victim_q = []     # 打到自己的道具：[(生效时刻, kind, 使用者槽, 事件 id)]（id：反弹镜反弹 / 粘弹引爆要对上）
        self.seq_i = 0         # 房主 --item-seq 发到第几个
        self.own_hz = []       # 自己放下、还在地上的油渍 / 雷 [(id, kind, p)]
        self.oil_at_used = False
        self.pick_times = sorted(float(x) for x in args.pick_at.split(",") if x.strip()) if args.pick_at else []
        self.pick_boxes = [int(x) for x in str(args.pick_box).split(",") if x.strip()] or [0]
        self.pick_i = 0
        self.lose_give_until = 0.0
        self.fake_item_t = -9.0
        self.fake_pulse_done = False
        self.hit_own_done = False
        self.relay = None              # 联网房间（--relay）：RelayConn；None = 局域网
        # 随机效果
        self.relax_w = {}              # 槽 -> [(开始, 结束, 速度倍率, 空中, 传送到期, 允许的效果位)]
        self.fx_w = {}                 # 客户端：房主在 ROOM_STATE 的 fx 里给的放宽窗口（同上格式，规格13 §4.2 放宽信息兜底）
        self.fx_sig = None             # 客户端：上次记日志的 fx（变了才记）
        self.fx_pending = []           # [(本地生效时刻, EFFECT, 对方的记录快照)]：作用到自己的（swap 用收到 EFFECT 时对方最近一条记录）
        self.fx_cur = None             # 当前作用在自己车上的效果 {id, until}
        self.effect_seen = set()
        self.int_pending = []          # 收到的内部效果（bomb_pass / bomb_boom）[(本地生效时刻, EFFECT)]：不换掉“当前效果”
        self.bomb_holder = -1          # 烫手山芋现在在谁车上（只记日志）
        # 规格14：(L_route, L_min)（track_lens：房主按房间地图、客户端按 ROOM_STATE 的 map）、圈数、假车冲线的时刻（finish_ms 晚 FIN_REPORT_S 秒报）
        self.trk = (0.0, 0.0)
        self.laps = LAPS
        self.fin_t = 0.0
        self.v214_client_reset()

    def car_prog(self):
        """假车现在的比赛进度（路线米，不含 --cheat progress）= --dist0 + 开过的路程"""
        return self.a.dist0 + (self.car.a - self.a_phase()) * self.car.r

    def car_move(self, delta):
        """假车沿赛道挪 delta 米（瞬移 / 传送门 / 时光弹）：按规格14 §1.11 不跨过门 0（tp_progress），进度跟着圆圈上的角度一起变"""
        cur = self.car_prog()
        self.car.a += (tp_progress(cur, delta, self.trk[0]) - cur) / self.car.r
        self.v_move_t = now()          # 后悔药只回到最近一次挪车以后的地方（规格14 §8.2 33 条件②）

    def relax_add(self, slots, e, act):
        """反作弊放宽窗口（效果表“放宽”一栏）：[生效 − 0.2 秒, 生效 + 时长 + RELAX_PAD]（有 window_s 的取大的）。
        速度×k：车速上限 × k、加速不查；空中：加速不查；传送：生效后 TELEPORT_GRACE 秒内不查瞬移和进度；
        氮气 / 火焰（rocket）/ 护盾（shield_all）：对应效果位不算道具异常"""
        rl, pp = e.get("relax", {}), e.get("p", {})
        t1 = act + max(float(e.get("dur", 0)) + CHAOS.get("relax_pad_s", 3), float(rl.get("window_s", 0)))
        fx = (1 if (rl.get("nitro") or pp.get("flame")) else 0) | (2 if "shield" in pp else 0)
        # 传送：瞬间效果生效后 TELEPORT_GRACE 秒；持续效果里随时可能触发的传送（黑洞吞噬）整个窗口都算（规格13 §2.1，同 UE / Godot）
        tp = -1.0
        if rl.get("teleport"):
            tp = t1 if float(e.get("dur", 0)) > 0 else act + CHAOS.get("teleport_grace_s", 2)
        w = (act - 0.2, t1, float(rl.get("speed", 1.0)), bool(rl.get("air")), tp, fx)
        t = now()
        for sl in slots:
            self.relax_w[sl] = [x for x in self.relax_w.get(sl, []) if x[1] >= t - 1.0] + [w]

    def relax_for(self, sl, t):
        out = {}
        for t0, t1, k, air, tp, fx in self.relax_w.get(sl, []) + self.fx_w.get(sl, []):
            if t0 <= t <= t1:
                out["speed"] = max(out.get("speed", 1.0), k)
                if air:
                    out["air"] = True
                if t <= tp:
                    out["teleport"] = True
                out["fx"] = out.get("fx", 0) | fx
        return out

    # ---- 道具的反作弊放宽（规格13 §1.4）：核对通过的 use / 事件带 relax 的给使用者开 [现在 − 0.2, 现在 + window_s]；
    # 带 victim_relax 的（时光弹）给 to 里每个人开 [现在 − 0.2, 现在 + flight + window_s]，“传送”的 2 秒宽限从生效（现在 + flight）起算。
    # 房主核对通过时开；客户端收到房主转发的 use / 事件时也开（检查别人的车时用）
    def relax_item(self, slots, rl, t0, t1, tp):
        w = (t0, t1, float(rl.get("speed", 1.0)), bool(rl.get("air")), tp, 0)
        t = now()
        for sl in slots:
            self.relax_w[sl] = [x for x in self.relax_w.get(sl, []) if x[1] >= t - 1.0] + [w]

    def relax_user(self, s, it, t):
        rl = ITEM_DEF.get(it, {}).get("relax", {})
        if rl:
            g = CHAOS.get("teleport_grace_s", 2)
            self.relax_item([s], rl, t - 0.2, t + float(rl.get("window_s", 0)), t + g if rl.get("teleport") else -1.0)

    def relax_victims(self, k, to, t):
        rl = ITEM_DEF.get(k, {}).get("victim_relax", {})
        if rl and to:
            fl = ip(k, "flight")
            g = CHAOS.get("teleport_grace_s", 2)
            self.relax_item(to, rl, t - 0.2, t + fl + float(rl.get("window_s", 0)), t + fl + g if rl.get("teleport") else -1.0)

    def relax_rx(self, j, t):
        """客户端：收到房主转发的 use / 事件，按同样的规则开放宽窗口"""
        k = str(j.get("kind", ""))
        if k == "use":
            self.relax_user(int(j.get("slot", -1)), str(j.get("item", "")), t)
        elif k in ITEM_DEF:
            self.relax_user(int(j.get("slot", -1)), k, t)
            self.relax_victims(k, self.effect_slots(j), t)

    def victim_tick(self, t):
        """打到自己的道具到时间了：中招（护盾挡一次、无敌星 / 幽灵免疫）"""
        due = [x for x in self.victim_q if x[0] <= t]
        if due:
            self.victim_q = [x for x in self.victim_q if x[0] > t]
        for _, k, owner, eid in due:
            self.v214_victim(k, owner, eid, t)        # v2.14：先免疫、再反弹镜、再护盾（规格14 §8.2 32），粘弹 / 鱼叉 / 遥控器另算
        self.v214_tick(t)

    def victim_hit(self, k, owner):
        """参考端的假车中招：水平车速 × speed_mul、竖直速度至少 vy、bit2 亮 max(no_throttle, 0.8) 秒（被抛起来的多 1 秒）；
        冰冻弹车速 0 冻住、时光弹沿圆圈往回 back 米、电磁脉冲断电（氮气 / 超级氮气 / 牵引立刻结束）"""
        t = now()
        car = self.car
        if self.v214_immune(t):
            self.log("item_immune", item=k, by=owner)
            return
        if t < self.shield_until:
            self.shield_until = 0.0
            self.log("item_blocked", item=k, by=owner)
            return
        p = ITEM_DEF.get(k, {}).get("p", {})
        car.spd *= float(p.get("speed_mul", p.get("keep_speed", 1.0)))
        vy = float(p.get("vy", 0.0))
        if vy > 0:
            car.vz, car.z = max(car.vz, vy), max(car.z, 0.01)
        nt = max(float(p.get("no_throttle", 0.0)), float(p.get("power_off", 0.0)))
        if k == "ice_shot":
            car.spd = 0.0
            nt = 0.2 + float(p.get("freeze", 2.0))
            self.frozen_until = t + nt
        elif k == "rewind":
            self.car_move(-float(p.get("back", 80.0)))       # 往后最远停在门 0 后 30 米（规格14 §1.11）
        elif k == "emp":
            self.nitro_until = self.mega_until = self.tow_until = 0.0
        self.hit_until = max(self.hit_until, t + max(nt, 0.8) + (1.0 if vy > 0 else 0.0))
        self.v_hit_t = t                   # 机器人：中招以后才用后悔药（规格14 §8.1“机器人”）
        self.log("item_hit", item=k, by=owner, spd=round(car.spd, 1))

    def others_recs(self):
        """别人最近一条车辆记录：槽 -> rec（客户端：收到的 CARS；房主覆盖成账上的）"""
        return {sl: r[1] for sl, r in self.remote.items()}

    def tow_find(self, my_slot, my_dist):
        """牵引光束的前车：在自己前面、比赛进度差 ≤ max_gap 米里最近的一辆（没冲线的）；没有返回 None"""
        best, gap_best = None, ip("tow", "max_gap", 300.0) + 0.001
        for sl, rec in self.others_recs().items():
            if sl == my_slot or rec is None or rec["flags"] & F_FINISHED:
                continue
            gap = rec["dist"] - my_dist
            if 0 < gap < gap_best:
                best, gap_best = sl, gap
        return best

    def tow_tick(self, t, my_dist):
        """牵引中：离前车 < stop_gap 米（或前车不见了）就结束"""
        if t >= self.tow_until:
            return
        rec = self.others_recs().get(self.tow_to)
        if rec is None or rec["dist"] - my_dist < ip("tow", "stop_gap", 10.0):
            self.tow_until = 0.0
            self.log("tow_end", to=self.tow_to)

    @staticmethod
    def effect_slots(j):
        return [int(x) for x in j.get("to", []) if isinstance(x, (int, float))]

    def fx_tick(self, t, my_slot, car, phase0):
        """作用到自己的效果到时间就加到自己的假车上。参考端只做测试要量的 5 个（freeze 速度清零、rocket 极速 × 6 / 加速 × 3（同效果表）、
        launch 向上 16 m/s、tp_fwd 往前 60 米、swap 换到对方最近一条记录的位置、进度和车速），其余只记日志。同一时间只有一个效果"""
        due_i = [x for x in self.int_pending if x[0] <= t]
        if due_i:
            self.int_pending = [x for x in self.int_pending if x[0] > t]
        for _, j in due_i:
            self.internal_apply(j, my_slot, t)
        due = [x for x in self.fx_pending if x[0] <= t]
        if due:
            self.fx_pending = [x for x in self.fx_pending if x[0] > t]
        for at, j, snap in due:
            self.fx_end(car)
            k = j.get("id")
            self.fx_cur = dict(id=k, until=at + float(j.get("dur", 0) or 0))
            if k == "launch":
                car.vz, car.z = 16.0, max(car.z, 0.01)
            elif k == "tp_fwd":
                self.car_move(60.0)                           # 往前最远停在门 0 前 30 米（规格14 §1.11）
            elif k == "rocket":
                car.acc = 72.0
            elif k == "swap":
                rec = snap
                if rec:
                    car.a = phase0 + (rec["dist"] - self.a.dist0) / car.r     # 连比赛状态一起换：进度换成对方的（规格14 §1.11）
                    p, _ = car.pos_fwd()
                    car.off[0] += rec["pos"][0] - p[0]
                    car.off[1] += rec["pos"][1] - p[1]
                    car.spd = math.hypot(rec["vel"][0], rec["vel"][1])     # 两人交换位置和速度（CHAOS_EFFECTS.md）
                    self.v_move_t = t
            elif k == "car_swap":
                # v2.14 大换车（规格14 §8.7 91）：参考端的假车不换性能，只打对应关系（两端日志要一样）
                self.log("car_swap_map", n=j.get("n"), map={str(s): c for s, c in car_swap_map(self.effect_slots(j), self.room_cars()).items()})
            self.log("effect_apply", id=k, n=j.get("n"), late=round(t - at, 3))
        if self.fx_cur and t >= self.fx_cur["until"]:
            self.fx_end(car)
        if self.fx_cur and self.fx_cur["id"] == "freeze":
            car.spd = 0.0

    def fx_end(self, car):
        if self.fx_cur and self.fx_cur["id"] == "rocket":
            car.acc = 24.0
            # 游戏里加速类效果结束后按 exp(−2t) 收回到极速 × 1.08（UE ChaosBleedTop / Godot cx_bleed），放宽的 3 秒余量内就收完；
            # 假车没有这一步的话会一直超速，被自己或房主判“车速 / 进度异常”
            car.spd = min(car.spd, top_ms(self.car_id) * 1.08)
        self.fx_cur = None

    def internal_apply(self, j, my_slot, t):
        """内部效果（规格13 §2.2 #63，房主发，不进轮盘、不换掉当前效果）：bomb_pass 换持有者（to 为空 = 没人可传，拆除）；
        bomb_boom 炸当时的持有者：他的假车水平车速 × speed_mul、竖直速度 vy（护盾 / 无敌星 / 幽灵都挡不住），bit2 亮到落地后 0.5 秒"""
        k = j.get("id")
        to = self.effect_slots(j)
        if k == "bomb_pass":
            self.bomb_holder = to[0] if to else -1
            self.log("bomb_pass_rx", n=j.get("n"), to=to, dur=j.get("dur"), mine=my_slot in to, **{"from": j.get("from")})
        elif k == "bomb_boom":
            self.bomb_holder = -1
            self.log("bomb_boom_rx", n=j.get("n"), to=to, mine=my_slot in to)
            if my_slot in to:
                p = chaos_p("bomb_boom")
                car = self.car
                vy = float(p.get("vy", 14.0))
                car.spd *= float(p.get("speed_mul", 0.3))
                car.vz, car.z = vy, max(car.z, 0.01)
                self.hit_until = max(self.hit_until, t + max(float(p.get("no_throttle", 1.5)), 0.8, 2.0 * vy / 9.8 + 0.5))
                self.log("bomb_hit", vy=vy, spd=round(car.spd, 1))
        elif k == "box_tag":
            # v2.14 活体道具箱（规格14 §8.7 98）：from 摸到了目标（to）；目标是自己时水平速度 × tag_mul，护盾不管。from 的道具房主另发 give（box −3）
            self.log("box_tag_rx", n=j.get("n"), to=to, mine=my_slot in to, tagged=j.get("from") == my_slot, **{"from": j.get("from")})
            if my_slot in to:
                self.car.spd *= float(chaos_p("box_leader").get("tag_mul", 0.92))

    def room_cars(self):
        """槽 -> 车型（大换车的对应关系用）：客户端按最近的 ROOM_STATE 的 players（房主覆盖成自己的玩家表）"""
        ps = self.room.get("players", []) if isinstance(getattr(self, "room", None), dict) else []
        return {int(p["slot"]): str(p.get("car", "")) for p in ps if isinstance(p, dict) and isinstance(p.get("slot"), (int, float))}

    def fx_target(self, target):
        """效果改目标车速：rocket = 极速 × 表里的倍数（6）；freeze / 冰冻弹 = 0；超级氮气 / 牵引光束 = 极速 × cap_top"""
        k = self.fx_cur["id"] if self.fx_cur else ""
        if k == "rocket":
            return top_ms(self.car_id) * float((CHAOS_FX.get("rocket") or {}).get("p", {}).get("top", 6.0))
        if k == "freeze" or now() < self.frozen_until:
            return 0.0
        t = now()
        if self.car.moving and (t < self.mega_until or t < self.tow_until):
            return top_ms(self.car_id) * (ip("mega_nitro", "cap_top", 1.25) if t < self.mega_until else ip("tow", "cap_top", 1.2))
        if self.car.moving and t < self.v_zip_until:
            # v2.14 滑索（规格14 §8.2 37）：沿钢索以 max(车速, 极速 × speed_k) 匀速滑；假车沿圆圈开过同样的路程
            return max(self.car.v if target is None else target, top_ms(self.car_id) * ip("zipline", "speed_k", 0.85))
        return target

    def partner_rec(self, sl):
        return None

    def effect_rx(self, j, t, my_slot, race):
        """收到 EFFECT（客户端）：局号不对丢掉、按 n 去重；作用到自己的排进 fx_pending；所有目标记放宽窗口（本机也查别人的车）"""
        if not isinstance(j, dict) or j.get("race") != race:
            return
        n = j.get("n")
        if not isinstance(n, (int, float)) or n < 0 or int(n) in self.effect_seen:
            return
        self.effect_seen.add(int(n))
        e = CHAOS_FX.get(j.get("id"))
        at = t + max(0.0, min(10.0, float(j.get("delay", 0) or 0) / 1000.0))
        self.log("effect_rx", n=int(n), id=j.get("id"), to=j.get("to"), delay=j.get("delay"), c=j.get("c"), a=j.get("a"), b=j.get("b"),
                 s=j.get("s"))
        if e is None:
            return
        slots = self.effect_slots(j)
        self.relax_add(slots, e, at)
        if e.get("internal"):
            self.int_pending.append((at, j))
        elif my_slot in slots:
            self.fx_pending.append((at, j, self.swap_snap(j, my_slot)))

    def swap_snap(self, j, my_slot):
        """swap：对方（a / b 里不是自己的那个）现在最近一条车辆记录（拷一份）"""
        if j.get("id") != "swap":
            return None
        other = j.get("b") if j.get("a") == my_slot else j.get("a")
        rec = self.partner_rec(int(other)) if isinstance(other, (int, float)) else None
        return dict(rec, pos=list(rec["pos"])) if rec else None

    def chaos_reset(self):
        self.relax_w.clear()
        self.fx_w = {}
        self.fx_pending = []
        self.int_pending = []
        self.bomb_holder = -1
        self.effect_seen.clear()
        self.fx_end(self.car)

    def relay_start(self):
        """连中转服务器、等 WELCOME（建房 / 加入前）"""
        self.relay = RelayConn(self, self.a.relay, udp=self.a.relay_udp, insecure=self.a.relay_insecure)
        try:
            self.relay.connect()
        except OSError as e:
            raise SystemExit("连不上中转服务器：%s" % e)
        op, j = self.relay.wait((R["WELCOME"],))
        if op != R["WELCOME"]:
            raise SystemExit("中转服务器没回 WELCOME：%s %s" % (op, j))
        self.log("relay_welcome", sid=j.get("sid"), udp=j.get("udp"))

    def relay_drop(self, ph, race_t):
        """--relay-drop-at：开跑这么多秒后模拟断网一次（之后自动带 resume 续上）"""
        if self.relay is not None and self.a.relay_drop_at > 0 and not getattr(self, "dropped", False) \
                and ph == "race" and race_t >= self.a.relay_drop_at:
            self.dropped = True
            self.relay.drop()
        if self.relay is not None and self.a.relay_udp_gap_at > 0 and not self.events.get("relay_udp_gap") \
                and ph == "race" and race_t >= self.a.relay_udp_gap_at:
            # --relay-udp-gap-at：--relay-udp-gap-for（默认 3.5）秒收不到 UDP（模拟只丢下行 / 换网络：1.5 秒后发 UDP_OFF、
            # 改走 WebSocket、重新握手，下行好了再恢复 UDP）
            self.log("relay_udp_gap", sec=self.a.relay_udp_gap_for)
            self.relay.udp_block = now() + self.a.relay_udp_gap_for

    def relay_stats(self):
        if self.relay is None:
            return {}
        return dict(relay=dict(self.relay.stats, resumed=self.relay.resumed, udp=self.relay.udp_state, rtt=round(self.relay.rtt, 1)))

    def relay_close(self):
        if self.relay is not None:
            self.relay.close()

    def rec_clock(self):
        """车辆记录里的发送方时钟（--cheat clock 时故意走快 10%）"""
        return int((now() - CLOCK0) * 1000 * self.clock_k) & 0xFFFFFFFF

    def log(self, ev_name, **kw):
        self.events[ev_name] = self.events.get(ev_name, 0) + 1
        rec = dict(t=round(now() - self.start, 3), ev=ev_name, **kw)
        line = json.dumps(rec, ensure_ascii=False)
        if self.log_f:
            self.log_f.write(line + "\n")
            self.log_f.flush()
        if (self.a.verbose or ev_name not in ("car",)) and not getattr(self.a, "quiet", False):
            print(line, flush=True)

    def recv_all(self):
        """[(类型, 负载, MAC, 签名部分, 来源)]：DISCOVER / ROOM 的 MAC 是 None。中转模式的来源是 (RELAY_IP, peer 号)"""
        out = []
        raw = []
        if self.relay is not None:
            self.relay.poll()
            raw += [(d, (RELAY_IP, frm)) for frm, d in self.relay.data]
            self.relay.data = []
        else:
            per = {}
            for _ in range(1024):           # 每轮最多 1024 个，同一个来源最多 48 个（有人狂发也挤不掉别人的包）
                try:
                    data, addr = self.sock.recvfrom(65536)
                except (BlockingIOError, InterruptedError):
                    break
                except ConnectionResetError:
                    continue
                except OSError:
                    break
                per[addr] = per.get(addr, 0) + 1
                if per[addr] <= 48:
                    raw.append((data, addr))
        for data, addr in raw:
            if len(data) < 8 or data[:4] != b"APXD" or data[4] != PROTO:
                continue
            t = data[5]
            if t in NO_MAC:
                if self.relay is None:
                    out.append((t, data[8:], None, None, addr))
            elif len(data) >= 16:
                out.append((t, data[8:-8], data[-8:], data[:-8], addr))
        return out

    def send(self, addr, raw):
        if addr and addr[0] == RELAY_IP:
            if self.relay is not None:
                self.relay.send_data(addr[1], raw, ws=len(raw) > 5 and raw[5] == T["LEAVE"])
            return
        try:
            self.sock.sendto(raw, addr)
        except OSError:
            pass

    def note_mac_bad(self, ptype, addr):
        self.mac_bad += 1
        self.log("mac_bad", type=ptype, addr="%s:%d" % addr, n=self.mac_bad)

    def on_car(self, rec):
        self.remote[rec["slot"]] = (now(), rec)
        self.remote_count[rec["slot"]] = self.remote_count.get(rec["slot"], 0) + 1
        if rec.get("fx", 0) & ~self.remote_fx.get(rec["slot"], 0):
            self.remote_fx[rec["slot"]] = self.remote_fx.get(rec["slot"], 0) | rec["fx"]
            self.log("remote_fx", slot=rec["slot"], fx=rec["fx"])
        if self.remote_count[rec["slot"]] % 30 == 1:
            self.log("car", slot=rec["slot"], pos=[round(v, 2) for v in rec["pos"]], spd=round(math.hypot(*rec["vel"][:2]), 1),
                     lap=rec["lap"], flags=rec["flags"], fx=rec["fx"])

    def on_item_rx(self, j, my_slot):
        """收到一个转发来的道具事件（已去重、本局）。打人的：自己发的（房主回发、带 to）记 item_echo，to 里有自己就排进 victim_q；
        电磁脉冲：自己的假车在范围里就断电"""
        self.items_rx.append(j)
        k = str(j.get("kind"))
        self.log("item_rx", item=k, slot=j.get("slot"), id=j.get("id"), target=j.get("target"), owner=j.get("owner"),
                 to=j.get("to"), got=j.get("item"), p=[round(v, 2) for v in (vec3(j.get("p")) or [])])
        self.log("item_rx_" + k, slot=j.get("slot"), id=j.get("id"), target=j.get("target"), got=j.get("item"))
        if k == "hit" and int(j.get("owner", -1)) == my_slot:
            self.own_hz = [h for h in self.own_hz if h[0] != int(j.get("target", 0))]
        if k == "give" and int(j.get("to", -1)) == my_slot:
            self.on_give(j)
        owner = int(j.get("slot", -1))
        if k in TARGET_KINDS:
            to = self.effect_slots(j)
            if owner == my_slot:
                self.log("item_echo", item=k, to=to, refl=j.get("refl"))
                self.v214_echo(j, k, to)
            elif my_slot in to and k in ("steal", "prank"):
                self.v214_robbed(j, k, owner)              # v2.14：顺手牵羊 / 恶作剧收到就处理（房主已经改好账本，§8.2 44 / 45）
            elif my_slot in to:
                self.victim_q.append((now() + item_flight(k), k, owner, int(j.get("id", 0))))
        elif k in V214_ITEMS or k in SPECIAL_KINDS or k == "use":
            self.v214_rx(j, k, owner, my_slot)
        if k == "emp" and owner != my_slot:
            p = vec3(j.get("p"))
            me, _ = self.car.pos_fwd()
            if p and hdist(p, me) < ip(k, "radius", 45.0) and abs(p[2] - me[2]) < ip(k, "dy", 8.0):
                self.victim_hit(k, owner)

    def on_give(self, j):
        # 1.5 秒超时后才到的 give 也收（手里空着就算拿到），不然房主记着他有道具、他自己却没有
        it = str(j.get("item", ""))
        if it not in ITEM_DEF and it not in ITEM_KINDS:
            return
        # v2.14：先过顺手牵羊 / 恶作剧的宽限（§8.2 44 / 45；同 Godot：手里不空的 give 也先过，那条宽限照样用掉）
        it = self.v214_give_filter(it, j, now())
        if not it:
            return
        if self.held:
            self.log("give_ignored", item=it)
            return
        late = now() > self.wait_until
        self.held = it
        self.wait_until = 0.0
        self.use_at = now() + self.v214_use_delay(it)
        self.v_held_t = now()
        self.log("give", item=it, box=j.get("box"), late=late)

    def hit_script(self, t, race_t):
        """测试（--hit-test T）：开跑 T 秒后大撞墙（一下扣掉 85% 车速）；T+3 秒撞雷（被打中位亮 1 秒、水平 × 0.45、向上 4.5 m/s），
        T+3.8 秒落地一弹（被打中位还亮着）水平车速 +12，T+4.3 秒（位刚灭 0.3 秒）再弹一下 +10。
        房主的加速检查：减速不算、中招期间和位灭后 0.5 秒内不查，都不该计分"""
        T = self.a.hit_test
        car = self.car
        steps = [("hit_wall", T), ("hit_mine", T + 3.0), ("hit_bounce", T + 3.8), ("hit_bounce2", T + 4.3)]
        for name, at in steps:
            if race_t >= at and not self.events.get(name):
                if name == "hit_wall":
                    car.spd *= 0.15
                elif name == "hit_mine":
                    self.hit_until = t + 1.0
                    car.spd *= 0.45
                    car.vz, car.z = 4.5, max(car.z, 0.01)
                elif name == "hit_bounce":
                    car.spd += 12.0
                else:
                    car.spd += 10.0
                self.log(name, spd=round(car.spd, 1), hit=t < self.hit_until)

    def fx_bits(self):
        if self.a.cheat == "fxbits":
            return 3
        t = now()
        bits = (1 if t < self.nitro_until else 0) | (2 if t < self.shield_until else 0) | (4 if t < self.hit_until else 0)
        # v2.13：bit3 加速中（超级氮气 / 牵引光束）、bit4 无敌星、bit5 幽灵道具
        bits |= (8 if (t < self.mega_until or t < self.tow_until) else 0) | (16 if t < self.star_until else 0) | (32 if t < self.ghost_until else 0)
        bits |= 32 if t < self.v_bullet_until else 0       # v2.14 子弹头复用 bit5（规格14 §8.1）
        # 作用到自己的随机效果也会亮效果位（同游戏）：氮气雨、火箭的火焰 → 氮气位；全员护盾 → 护盾位
        if self.fx_cur and t < self.fx_cur["until"]:
            e = CHAOS_FX.get(self.fx_cur["id"]) or {}
            pp = e.get("p", {})
            bits |= (1 if (e.get("relax", {}).get("nitro") or pp.get("flame")) else 0) | (2 if "shield" in pp else 0)
        return bits

    def item_script(self, slot, race, race_t, st, send_event):
        """测试：开跑后按命令行捡箱子（车停在 --pick-box 上）、拿到后用掉、发不持有的冲击波、吃自己的油渍"""
        t = now()
        a = self.a
        pos, fwd = st["pos"], st["fwd"]
        self.v214_flush(slot, race, st, send_event)        # v2.14：反弹、引爆、--steal-race 的原道具（§8.1、§8.2 29 / 32）
        if self.pick_i < len(self.pick_times) and race_t >= self.pick_times[self.pick_i]:
            self.pick_i += 1
            if self.held or t < self.wait_until or self.v214_no_pick(t):
                self.log("pick_skip", held=self.held)
            else:
                self.wait_until = t + 1.5
                box = self.pick_boxes[min(self.pick_i - 1, len(self.pick_boxes) - 1)]
                j = self.items.make(slot, race, "pick", box=box)
                self.v_pick_t = t                      # v2.14：顺手牵羊 / 恶作剧的宽限只管这个时刻以前发的 pick 的 give（v214_give_filter）
                send_event(j)
                self.log("pick", box=box, id=j["id"])
                if a.lose_give > 0 and not self.lose_give_until:
                    self.lose_give_until = t + a.lose_give      # 测试：这次 pick 之后这么多秒里收到的 give 全当丢了
        if self.held and t >= self.use_at:
            k = self.held
            j = self.item_event(k, slot, race, st)
            if j is None:
                self.use_at = t + 1.0              # 牵引光束前面没车：道具留在手里，1 秒后再试
                return
            self.held = ""
            if j["kind"] == "use" and k in ("nitro", "shield") and a.lose_use:
                # 测试：use 全丢了（不发），效果位照样带上，房主应该补记 use、不算违规
                self.log("use_lost", item=k, id=j["id"])
                return
            send_event(j)
            self.log("use", item=k, id=j["id"], p=[round(v, 2) for v in (vec3(j.get("p")) or [])], to=j.get("to"), s=j.get("s"),
                     lat=j.get("lat"), q=j.get("q"))
        if a.fake_pulse_at > 0 and not self.fake_pulse_done and race_t >= a.fake_pulse_at:
            self.fake_pulse_done = True
            j = self.items.make(slot, race, "pulse", p=[round(v, 3) for v in pos], d=[round(v, 4) for v in fwd])
            send_event(j)
            self.log("fake_pulse", id=j["id"], held=self.held)
        if a.hit_own_at > 0 and not self.hit_own_done and race_t >= a.hit_own_at and self.own_hz:
            self.hit_own_done = True
            h = self.own_hz.pop()
            j = self.items.make(slot, race, "hit", target=h[0], owner=slot)
            send_event(j)
            self.log("hit_own", target=h[0], kind=h[1])

    def item_event(self, k, slot, race, st):
        """用掉道具 k：照规则发的事件（规格13 §1.1 的字段），并把自己用的效果加到假车上。牵引光束前面没车返回 None（不能用）"""
        t = now()
        a = self.a
        pos, fwd = st["pos"], st["fwd"]
        cls = ITEM_CLS.get(k, "")
        rp = [round(v, 3) for v in pos]
        rd = [round(v, 4) for v in fwd]
        if k in V214_ITEMS or k == "dud":
            return self.v214_item_event(k, slot, race, st)     # v2.14 的 20 个 + 哑炮（规格14 §8.2）
        if cls == "self":
            extra = {}
            if k == "nitro":
                self.nitro_until = t + ip(k, "dur", 1.8)
            elif k == "shield":
                self.shield_until = t + ip(k, "dur", 8.0)
            elif k == "mega_nitro":
                self.mega_until = t + ip(k, "dur", 3.5)
            elif k == "spring":
                self.car.vz, self.car.z = max(self.car.vz, ip(k, "vy", 10.0)), max(self.car.z, 0.01)
            elif k == "ghost":
                self.ghost_until = t + ip(k, "dur", 5.0)
            elif k == "star":
                self.star_until = t + ip(k, "dur", 6.0)
            elif k == "warp":
                # 沿自己的圆圈往前 dist 米（比赛进度也 +dist，不跨过门 0，规格14 §1.11）；p = 瞬移前、q = 瞬移后（画特效用）
                self.car_move(ip(k, "dist", 70.0))
                q, _ = self.car.pos_fwd()
                extra = dict(p=rp, q=[round(v, 3) for v in q])
            elif k == "tow":
                tg = self.tow_find(slot, st["dist"])
                if tg is None:
                    self.log("tow_no_target")
                    return None
                self.tow_until, self.tow_to = t + ip(k, "max_s", 4.0), tg
                extra = {"to": [tg]}
            return self.items.make(slot, race, "use", item=k, **extra)
        if cls == "drop":
            if k == "oil" and a.oil_at and not self.oil_at_used:
                self.oil_at_used = True
                p = list(a.oil_at)
            elif a.drop_at:
                p = list(a.drop_at)
            else:
                back = ip(k, "back", 6.0)
                p = [pos[0] - fwd[0] * back, pos[1] - fwd[1] * back, pos[2]]
            j = self.items.make(slot, race, k, p=[round(v, 3) for v in p], d=rd)
            self.own_hz.append((j["id"], k, p))
            return j
        if cls == "track":
            # 赛道上的位置：参考端不知道赛道，按 --track-at（停着时自己在 UE 样条上的 s、横向）加上开过的路程算，
            # 对 UE 样条长取模（s 仍是使用者在赛道样条上的位置，和 v2.13 一样；只有 EFFECT 的 s 改成路线米）
            ts, tl = (a.track_at[0], a.track_at[1]) if a.track_at else (0.0, 0.0)
            trav = st["dist"] - a.dist0
            spl = cp_map(self.room.get("map", "") if isinstance(getattr(self, "room", None), dict) else "")["spline"]
            L = spl if spl > 0 else 1e6
            sd = a.item_seed if a.item_seed >= 0 else random.randint(0, 2 ** 31 - 1)
            return self.items.make(slot, race, k, p=rp, d=rd, s=round((ts + trav) % L, 2), lat=round(tl, 2), seed=int(sd))
        return self.items.make(slot, race, k, p=rp, d=rd)          # 打人的 / 范围的：p = 自己的车，d = 车头

    def reset_items(self):
        self.held = ""
        self.wait_until = 0.0
        self.nitro_until = 0.0
        self.shield_until = 0.0
        self.mega_until = self.tow_until = self.star_until = self.ghost_until = self.frozen_until = 0.0
        self.tow_to = -1
        self.victim_q = []
        self.seq_i = 0
        self.hit_until = 0.0   # 被道具打中（第 59 字节 bit2）到这个时刻（测试 --hit-test 用）
        self.own_hz = []
        self.oil_at_used = False
        self.pick_i = 0
        self.fake_pulse_done = False
        self.hit_own_done = False
        self.items.clear()
        self.v214_client_reset()

    # ================================================================ v2.14 道具 26–45 的本机部分（规格14 §8.1、§8.2）
    # 参考端的车是假的（沿圆圈跑）：自己用的道具照规则发事件 / use（字段齐全、能过房主核对），效果只做测试要量的那几样
    # （反弹镜反弹、粘弹粘上 / 引爆、鱼叉拽和弹射、子弹头 bit5、后悔药回到 3 秒前、滑索沿圆圈滑过去），别的记日志；
    # 地上的东西（炮台、风扇、蘑菇、牛）不判（参考端不知道赛道，同 v2.13 的地上道具）；激光、回旋镖、拳击手套、清障波按位置粗判。
    def v214_client_reset(self):
        self.v_mirror_until = 0.0          # 反弹镜：开到这个时刻、这次 use 反弹过没有
        self.v_mirror_spent = False
        self.v_bullet_until = 0.0          # 子弹头（bit5）
        self.v_iframe_until = 0.0          # 侧闪的 iframe
        self.v_airbag_until = 0.0
        self.v_allterrain_until = 0.0
        self.v_remote_until = 0.0          # 被遥控到这个时刻（假车没有方向，只记日志）
        self.v_zip_until = 0.0             # 滑索：沿圆圈按 max(车速, 极速 × 0.85) 滑到这个时刻
        self.v_stuck = []                  # 粘在自己车上的粘弹 [(使用者槽, 事件 id, 粘上的时刻)]
        self.v_det_q = []                  # 自己的粘弹：[(引爆时刻, 粘弹的 id, 粘上的期限)]
        self.v_sling_q = []                # 鱼叉使用者：[(到达时刻, 目标槽)]
        # 本机宽限（同 Godot Items214.stolen / prank_until / prank_t / pick_t）：只管在被偷 / 被换之前发的 pick 的 give
        self.v_stolen = []                 # 顺手牵羊：[(道具, 到期, 收到偷的时刻)]
        self.v_prank_until = 0.0           # 恶作剧（被换时手里空着）：到这个时刻
        self.v_prank_t = -1e9              # 收到恶作剧的时刻
        self.v_pick_t = -1e9               # 最近一次发 pick 的时刻
        self.v_race_q = []                 # --steal-race：[(发出时刻, 原道具)]
        self.v_area = []                   # 正在判的范围道具：激光 / 回旋镖 / 拳击手套
        self.v_out = []                    # 要发的特殊事件 [(kind, 字段)]（在 item_script 里用当时的槽号、局号发）
        self.v_hist = []                   # 后悔药：每 sample 秒一份 (时刻, 圆圈角度, 车速, 平移, 离地高度)
        self.v_refl_seen = {}              # 别人最近一次 use reflector 的时刻（鱼叉弹射前看）
        self.v_move_t = -1e9               # 最近一次挪车 / 复位（瞬移、时光弹、tp_fwd、swap、后悔药）
        self.v_hit_t = -1e9                # 最近一次中招
        self.v_held_t = 0.0                # 拿到手里这件的时刻（机器人最多拿 15 秒）

    def v214_immune(self, t):
        """免疫中招（自己不消失，规格14 §8.1“谁挡得住”）：无敌星、幽灵道具、子弹头、侧闪的 iframe"""
        return t < self.star_until or t < self.ghost_until or t < self.v_bullet_until or t < self.v_iframe_until

    def v214_use_delay(self, it):
        """机器人（规格14 §8.1）：反弹镜 / 安全气囊 / 全地形 / 遥控器 / 粘弹拿到马上用，其余 v2.14 的拿到 1 秒后用；老道具照 --use-delay"""
        if it in BOT_NOW:
            return 0.0
        if it in V214_ITEMS or it == "dud":
            return max(1.0, self.a.use_delay)
        return self.a.use_delay

    def v214_no_pick(self, t):
        """拿着“引爆”（自己的粘弹粘上了、还没引爆、没过 fuse）时本机不捡道具箱（规格14 §8.2 29）"""
        return any(t < until for _, _, until in self.v_det_q)

    def v214_give_filter(self, it, j, t):
        """房主发来的 give 收不收、收成什么（"" = 丢掉；同 Godot Items214.give_filter，收到 give 先过它再看手里空不空）。
        宽限只管“在被偷 / 被换之前发的 pick 的 give”（box ≥ 0、最近一次发 pick 的时刻不晚于收到偷 / 换的时刻）：之后自己又捡的箱子、道具雨（box −1）、
        偷来的（−2）、活体道具箱（−3）都是房主账本里新记的，照收不动（不然本机和账本对不上，用的时候会被记“道具异常”）。
        顺手牵羊：这样的 give 正好是被偷的那件 → 丢掉（这条宽限只用一次）；恶作剧宽限里：这样的 give（不是 dud）→ 换成哑炮"""
        b = j.get("box", 0)
        box = int(b) if isinstance(b, (int, float)) and not isinstance(b, bool) else 0
        for i in range(len(self.v_stolen) - 1, -1, -1):
            item, until, ts = self.v_stolen[i]
            if t > until:
                del self.v_stolen[i]
            elif item == it and box >= 0 and self.v_pick_t <= ts:
                del self.v_stolen[i]
                self.log("give_dropped_stolen", item=it, box=box)
                return ""
        if t < self.v_prank_until and box >= 0 and self.v_pick_t <= self.v_prank_t and it != "dud":
            self.log("give_to_dud", item=it, box=box)
            return "dud"
        return it

    def v214_send(self, kind, **kw):
        self.v_out.append((kind, kw))

    def v214_flush(self, slot, race, st, send_event):
        """item_script 里：发排着的特殊事件（反弹 / 引爆），到时间的 --steal-race 原道具"""
        t = now()
        out, self.v_out = self.v_out, []
        for kind, kw in out:
            j = self.items.make(slot, race, kind, **kw)
            send_event(j)
            self.log(kind + "_tx", id=j["id"], ref=j.get("ref"), item=j.get("item"), **({"from": j["from"]} if "from" in j else {}))
        due = [x for x in self.v_race_q if x[0] <= t]
        if due:
            self.v_race_q = [x for x in self.v_race_q if x[0] > t]
        for _, it in due:
            # 测试（--steal-race）：被偷 / 被换之前就已经用掉了的那件，use / 事件晚 0.2 秒才发出去（房主的宽限要照收）
            j = self.item_event(it, slot, race, st)
            if j is not None:
                send_event(j)
                self.log("steal_race_use", item=it, id=j["id"], kind=j["kind"])

    def v214_robbed(self, j, k, owner):
        """自己被顺手牵羊 / 恶作剧（规格14 §8.2 44 / 45，房主已经改好账本）"""
        t = now()
        if k == "steal":
            it = str(j.get("item", ""))
            if it and self.held == it:
                self.held = ""
                self.log("item_stolen", item=it, by=owner)
                if self.a.steal_race:
                    self.v_race_q.append((t + 0.2, it))
            elif it:
                # 手里不是（还没收到那个 give，或刚用掉）：记下 (这件, 到期, 现在)，grace 秒内收到这件、而且是在这之前发的 pick 的 give 丢掉
                self.v_stolen.append((it, t + ip("steal", "grace", 3.0), t))
                self.log("item_stolen_grace", item=it, by=owner, held=self.held)
            return
        if self.held and self.held != "dud":
            it = self.held
            if self.a.steal_race:
                # 测试：模拟“恶作剧到之前就已经用掉了”：手里空出来、记恶作剧宽限，0.2 秒后照发原道具
                self.held = ""
                self.v_prank_until, self.v_prank_t = t + ip("prank", "grace", 3.0), t
                self.v_race_q.append((t + 0.2, it))
                self.log("item_pranked_race", item=it, by=owner)
                return
            self.held = "dud"
            self.log("item_pranked", item=it, by=owner)
        else:
            # 手里空着（或已经是哑炮，同 Godot）：grace 秒内收到的、在这之前发的 pick 的 give 换成哑炮
            self.v_prank_until, self.v_prank_t = t + ip("prank", "grace", 3.0), t
            self.log("item_pranked_grace", by=owner, held=self.held)

    def v214_echo(self, j, k, to):
        """自己的打人道具（房主回发、带 to）：粘弹粘上后 2 秒引爆（机器人）、鱼叉到达时看要不要弹射、顺手牵羊 / 恶作剧记日志"""
        t = now()
        if k == "sticky" and to:
            fl = item_flight(k)
            self.v_det_q.append((t + fl + 2.0, int(j.get("id", 0)), t + fl + ip(k, "fuse", 6.0)))
        elif k == "harpoon" and to:
            self.v_sling_q.append((t + item_flight(k), to[0]))
        elif k in ("steal", "prank"):
            self.log(k + "_echo", to=to, got=j.get("item"))

    def v214_victim(self, k, owner, eid, t):
        """打到自己的道具到时间了：免疫的根本不中（镜子不消耗）→ 反弹镜 → 护盾 → 中（粘弹粘上、鱼叉拽、遥控器，其余走 victim_hit）"""
        if self.v214_immune(t):
            self.log("item_immune", item=k, by=owner)
            return
        if k in REFLECTABLE and t < self.v_mirror_until and not self.v_mirror_spent:
            self.v_mirror_spent = True
            me, _ = self.car.pos_fwd()
            self.v214_send("reflect", ref=eid, item=k, p=[round(v, 3) for v in me], **{"from": owner})
            self.log("item_reflected", item=k, by=owner, id=eid)
            return
        if k not in ("sticky", "harpoon", "remote"):
            self.victim_hit(k, owner)
            return
        if t < self.shield_until:
            self.shield_until = 0.0
            self.log("item_blocked", item=k, by=owner)
            return
        if k == "sticky":
            self.v_stuck.append((owner, eid, t))
            self.log("sticky_stuck", by=owner, id=eid)
        elif k == "harpoon":
            yank = ip(k, "yank_s", 0.6)
            # 0.6 秒内每步 30 m/s² 往使用者拽、只拽慢：假车直接掉 pull × yank_s（约 18 m/s）
            self.car.spd = max(0.0, self.car.spd - ip(k, "pull", 30.0) * yank)
            self.hit_until = max(self.hit_until, t + max(yank, 0.8, ip(k, "no_throttle", 0.6)))
            self.v_hit_t = t
            self.log("item_hit", item=k, by=owner, spd=round(self.car.spd, 1))
        else:
            self.v_remote_until = t + ip(k, "dur", 3.0)
            self.log("item_hit", item=k, by=owner, dur=ip(k, "dur", 3.0))

    def v214_sticky_boom(self, owner, eid, why):
        """粘弹爆炸（规格14 §8.2 29）：护盾挡不住，免疫的照样免疫（只炸出火光）"""
        t = now()
        self.v_stuck = [x for x in self.v_stuck if not (x[0] == owner and x[1] == eid)]
        if self.v214_immune(t):
            self.log("sticky_boom", by=owner, id=eid, why=why, immune=True)
            return
        car = self.car
        car.spd *= ip("sticky", "speed_mul", 0.4)
        vy = ip("sticky", "vy", 10.0)
        car.vz, car.z = max(car.vz, vy), max(car.z, 0.01)
        self.hit_until = max(self.hit_until, t + max(ip("sticky", "no_throttle", 1.2), 0.8) + 1.0)
        self.v_hit_t = t
        self.log("sticky_boom", by=owner, id=eid, why=why, spd=round(car.spd, 1))

    def v214_rx(self, j, k, owner, my_slot):
        """收到别人的 v2.14 事件（不是打自己的指定目标）：引爆、use（反弹镜 / 子弹头…只记）、范围的排进判定、地上的只记日志"""
        t = now()
        if k == "det":
            ref = j.get("ref")
            hit = [x for x in self.v_stuck if x[0] == owner and x[1] == ref]
            if hit:
                self.v214_sticky_boom(owner, ref, "det")
            else:
                self.log("det_rx", by=owner, ref=ref, stuck=False)
            return
        if k == "use":
            if str(j.get("item", "")) == "reflector":
                self.v_refl_seen[owner] = t
            return
        if owner == my_slot or k in SPECIAL_KINDS:
            return
        if k == "cleanse":
            p = vec3(j.get("p"))
            if p:
                r, dy = ip(k, "radius", 40.0), ip(k, "dy", 10.0)
                n0 = len(self.own_hz)
                self.own_hz = [h for h in self.own_hz if not (hdist(h[2], p) < r and abs(h[2][2] - p[2]) < dy)]
                self.v_area = [x for x in self.v_area if not (x["k"] == "boomerang" and hdist(x["pos"], p) < r and abs(x["pos"][2] - p[2]) < dy)]
                self.log("cleanse_rx", by=owner, removed=n0 - len(self.own_hz))
            return
        if k in ("laser", "boomerang", "glove"):
            p, d = vec3(j.get("p")), vec3(j.get("d"))
            if p and d:
                n = math.hypot(d[0], d[1]) or 1.0
                d = [d[0] / n, d[1] / n, 0.0]
                v_out = max(ip(k, "out_min", 60.0), float(j.get("v", 0) or 0) + ip(k, "out_add", 45.0))
                self.v_area.append(dict(k=k, owner=owner, t0=t, p=p, d=d, side=int(j.get("side", 1) or 1), pos=list(p), leg=0, hits=0, last=-1e9,
                                        hit_legs=set(), v_out=v_out, past=0.0, done=False))
            return
        self.log("v214_rx", item=k, by=owner)       # 地上的：参考端不判（不知道赛道），只记日志

    def v214_owner_pf(self, owner, p0, d0):
        """使用者现在的位置和车头：最新车辆记录；没有就用事件的 p / d"""
        rec = self.others_recs().get(owner)
        if rec:
            f = rec["fwd"]
            n = math.hypot(f[0], f[1]) or 1.0
            return list(rec["pos"]), [f[0] / n, f[1] / n, 0.0], math.hypot(rec["vel"][0], rec["vel"][1])
        return list(p0), list(d0), 0.0

    def v214_area_hit(self, x, k, t):
        """范围道具打中自己（统一中招，护盾挡一次、免疫的不中；安全气囊、反弹镜不管）"""
        if self.v214_immune(t):
            self.log("item_immune", item=k, by=x["owner"])
            return
        if t < self.shield_until:
            self.shield_until = 0.0
            self.log("item_blocked", item=k, by=x["owner"])
            return
        self.victim_hit(k, x["owner"])

    def v214_area_tick(self, t, dt):
        """激光 / 回旋镖 / 拳击手套：按本地收到时刻起算，只判自己（规格14 §8.2 26–28；参考端不截断光束、不管地形）"""
        me, _ = self.car.pos_fwd()
        keep = []
        for x in self.v_area:
            k, age = x["k"], t - x["t0"]
            if k == "laser":
                ch, dur = ip(k, "charge", 0.25), ip(k, "dur", 1.6)
                if age > ch + dur:
                    continue
                keep.append(x)
                if age < ch or x["hits"] >= int(ip(k, "max_hits", 2)) or t - x["last"] < ip(k, "rehit", 0.6):
                    continue
                s, f, _ = self.v214_owner_pf(x["owner"], x["p"], x["d"])
                a = [s[0] + f[0] * ip(k, "nose", 2.5), s[1] + f[1] * ip(k, "nose", 2.5), s[2] + ip(k, "height", 0.8)]
                L = ip(k, "len", 110.0)
                u = max(0.0, min(L, (me[0] - a[0]) * f[0] + (me[1] - a[1]) * f[1]))
                if math.hypot(me[0] - a[0] - f[0] * u, me[1] - a[1] - f[1] * u) < ip(k, "hit_r", 1.8) and abs(me[2] - a[2]) < ip(k, "dy", 3.0):
                    x["hits"] += 1
                    x["last"] = t
                    self.v214_area_hit(x, k, t)
            elif k == "glove":
                if age < ip(k, "delay", 0.15):
                    keep.append(x)
                    continue
                s, f, _ = self.v214_owner_pf(x["owner"], x["p"], x["d"])
                u = [-f[1] * x["side"], f[0] * x["side"]]          # 车的右方 (−f.y, f.x) × side（UE 左手系，z 向上）
                rx, ry = me[0] - s[0], me[1] - s[1]
                a_u, a_f = rx * u[0] + ry * u[1], rx * f[0] + ry * f[1]
                if ip(k, "min_a", 1.2) < a_u < ip(k, "reach", 14.0) and abs(a_f) < ip(k, "width", 4.0) and abs(me[2] - s[2]) < ip(k, "dy", 3.0):
                    self.v214_area_hit(x, k, t)
            elif k == "boomerang":
                if age > ip(k, "max_s", 3.0) or x["done"]:
                    continue
                keep.append(x)
                if x["leg"] == 0:
                    x["pos"] = [x["p"][0] + x["d"][0] * x["v_out"] * age, x["p"][1] + x["d"][1] * x["v_out"] * age, x["p"][2]]
                    if age >= ip(k, "out_s", 0.9):
                        x["leg"] = 1
                elif x["leg"] == 1:
                    s, _, sv = self.v214_owner_pf(x["owner"], x["p"], x["d"])
                    v = max(ip(k, "back_v", 90.0), sv + ip(k, "back_add", 25.0))
                    dx, dy_ = s[0] - x["pos"][0], s[1] - x["pos"][1]
                    dd = math.hypot(dx, dy_)
                    if dd < ip(k, "catch_r", 3.0):
                        x["leg"], x["dir"] = 2, [dx / (dd or 1.0), dy_ / (dd or 1.0)]
                    else:
                        step = min(dd, v * dt)
                        x["pos"] = [x["pos"][0] + dx / dd * step, x["pos"][1] + dy_ / dd * step, s[2]]
                else:
                    step = ip(k, "back_v", 90.0) * dt
                    x["pos"] = [x["pos"][0] + x["dir"][0] * step, x["pos"][1] + x["dir"][1] * step, x["pos"][2]]
                    x["past"] += step
                    if x["past"] >= ip(k, "past_m", 40.0):
                        x["done"] = True
                leg = 0 if x["leg"] == 0 else 1           # 去程、回程（含接住后再飞的那段）各自最多打一次
                # 参考端不知道地面：回旋镖的高度按使用者车的高度算（离地 height 和车中心离地差不多），高差 < dy
                if leg not in x["hit_legs"] and hdist(me, x["pos"]) < ip(k, "hit_r", 2.4) and abs(me[2] - x["pos"][2]) < ip(k, "dy", 2.5):
                    x["hit_legs"].add(leg)
                    self.v214_area_hit(x, k, t)
        self.v_area = keep

    def v214_tick(self, t):
        """每帧（比赛中，victim_tick 里）：粘弹 fuse、自己粘弹的引爆、鱼叉弹射、范围道具、后悔药的记录"""
        dt = max(0.0, min(0.1, t - getattr(self, "_v_last_t", t)))
        self._v_last_t = t
        if self.v_stuck and (getattr(self, "fin_ms", -1) >= 0 or getattr(self, "finish", -1) >= 0):
            self.v_stuck = []                  # 冲线就拿掉、不爆（规格14 §8.2 29；房主是 fin_ms、客户端是 finish）
            self.log("sticky_removed", why="finish")
        # 粘在自己身上的粘弹：fuse 秒没收到 det 就自己爆（之后到的 det 不理）
        for owner, eid, t0 in list(self.v_stuck):
            if t - t0 >= ip("sticky", "fuse", 6.0):
                self.v214_sticky_boom(owner, eid, "fuse")
        # 自己的粘弹：粘上后 2 秒引爆（机器人）；fuse 过了就不发
        due = [x for x in self.v_det_q if x[0] <= t]
        if due:
            self.v_det_q = [x for x in self.v_det_q if x[0] > t]
        for _, eid, until in due:
            if t < until:
                self.v214_send("det", ref=eid)
        # 鱼叉到达：目标最新记录没有护盾 / 无敌星 / 幽灵位、10 秒内没用反弹镜 → 沿车头 +sling，最高极速 × cap_top（假车直接加车速）
        due = [x for x in self.v_sling_q if x[0] <= t]
        if due:
            self.v_sling_q = [x for x in self.v_sling_q if x[0] > t]
        for _, tg in due:
            rec = self.others_recs().get(tg)
            ok = rec is not None and not (rec.get("fx", 0) & (2 | 16 | 32)) and t - self.v_refl_seen.get(tg, -1e9) > 10.0
            if ok:
                self.car.spd = min(self.car.spd + ip("harpoon", "sling", 8.0), top_ms(self.car_id) * ip("harpoon", "cap_top", 1.1))
            self.log("harpoon_sling", to=tg, ok=ok, spd=round(self.car.spd, 1))
        if self.v_area:
            self.v214_area_tick(t, dt)
        # 后悔药：每 sample 秒存一份（圆圈角度、车速、平移、离地高度），留 max_s 秒
        if not self.v_hist or t - self.v_hist[-1][0] >= ip("undo", "sample", 0.1):
            c = self.car
            self.v_hist.append((t, c.a, c.spd, list(c.off), c.z))
            while self.v_hist and t - self.v_hist[0][0] > ip("undo", "max_s", 5.0) + 0.2:
                self.v_hist.pop(0)

    def v214_undo_pick(self, t):
        """后悔药选哪一份（规格14 §8.2 33）：先取至少 back_s 秒前的最新一份；要①没跨门 0（同一圈）②在最近一次挪车以后 ③着地（参考端没有水 / 区域）；
        不合格往更近的找（到 min_s），再往更早的找（到 max_s）。返回那一份或 None"""
        back, mn, mx = ip("undo", "back_s", 3.0), ip("undo", "min_s", 0.5), ip("undo", "max_s", 5.0)
        L = self.trk[0]
        lap_now = math.floor(self.car_prog() / L) if L > 0 else 0

        def ok(h):
            prog = self.a.dist0 + (h[1] - self.a_phase()) * self.car.r
            return (L <= 0 or math.floor(prog / L) == lap_now) and h[0] > self.v_move_t and h[4] <= 0.0
        old = [h for h in self.v_hist if back <= t - h[0] <= mx]
        newer = [h for h in self.v_hist if mn <= t - h[0] < back]
        for h in ([old[-1]] if old else []) + list(reversed(newer)) + list(reversed(old[:-1])):
            if ok(h):
                return h
        return None

    def v214_item_event(self, k, slot, race, st):
        """用掉 v2.14 的道具 k（规格14 §8.1 的字段）：自用的发 use（后悔药 / 滑索带 p、q，侧闪带 d），其余发事件本身；不能用返回 None（道具留着、1 秒后再试）"""
        t = now()
        pos, fwd = st["pos"], st["fwd"]
        rp = [round(v, 3) for v in pos]
        rd = [round(v, 4) for v in fwd]
        right = [-fwd[1], fwd[0], 0.0]                 # 车的右方（UE 左手系）
        cls = ITEM_CLS.get(k, "")
        car = self.car
        if cls == "self":
            extra = {}
            if k == "reflector":
                self.v_mirror_until, self.v_mirror_spent = t + ip(k, "dur", 10.0), False
            elif k == "airbag":
                self.v_airbag_until = t + ip(k, "dur", 10.0)
            elif k == "allterrain":
                self.v_allterrain_until = t + ip(k, "dur", 12.0)
            elif k == "bullet":
                self.v_bullet_until = t + ip(k, "dur", 4.0)
            elif k == "dash":
                # 方向：没有方向输入（假车）→ 往离自己 near_m 米内最近那辆车的反方向，再没有就往右；iframe 内免疫中招
                near, side = ip(k, "near_m", 20.0), 1
                best = near
                for sl, rec in self.others_recs().items():
                    if sl != slot and rec is not None and hdist(rec["pos"], pos) < best:
                        best = hdist(rec["pos"], pos)
                        side = -1 if (rec["pos"][0] - pos[0]) * right[0] + (rec["pos"][1] - pos[1]) * right[1] > 0 else 1
                self.v_iframe_until = t + ip(k, "iframe", 0.5)
                car.spd = min(car.spd + ip(k, "fwd", 4.0), top_ms(self.car_id) * ip(k, "cap_top", 1.05))
                extra = dict(d=[round(right[0] * side, 4), round(right[1] * side, 4), 0.0])
            elif k == "undo":
                held_long = t - self.v_held_t >= 15.0
                if t - self.v_hit_t > 3.0 and not held_long:
                    return None                      # 机器人：中招以后（或拿了 15 秒）才用
                h = self.v214_undo_pick(t)
                if h is None:
                    self.log("undo_no_place")      # “没有可以回去的地方”：道具留着
                    return None
                car.a, car.off, car.z = h[1], list(h[3]), h[4]
                car.spd = h[2] * ip(k, "keep_speed", 1.0)
                car.vz = 0.0
                self.v_move_t = t
                q, _ = car.pos_fwd()
                extra = dict(p=rp, q=[round(v, 3) for v in q])
            elif k == "zipline":
                # 终点：沿圆圈往前 D 米的点、高 hang 米；D 从 100 起试，要 ≥ min_m、离下一个门中心 ≥ stop_m（同房主核对；假车的门按进度找）
                mapn = self.room.get("map", "") if isinstance(getattr(self, "room", None), dict) else ""
                g = next_gate_p(mapn, st["dist"])
                q = None
                for D in (100.0, 80.0, 120.0, 60.0, 140.0, 50.0):
                    if D < ip(k, "min_m", 40.0) or D > ip(k, "max_m", 220.0):
                        continue
                    a2 = car.a + D / car.r
                    cand = [car.c[0] + car.r * math.cos(a2) + car.off[0], car.c[1] + car.r * math.sin(a2) + car.off[1], pos[2] + ip(k, "hang", 4.0)]
                    if g is None or hdist(cand, g) >= ip(k, "stop_m", 25.0):
                        q = cand
                        break
                if q is None:
                    self.log("zipline_no", why="gate")
                    return None
                v = max(car.spd, top_ms(self.car_id) * ip(k, "speed_k", 0.85))
                self.v_zip_until = t + ip(k, "lift_s", 0.3) + dist3(pos, q) / max(1.0, v)
                extra = dict(p=rp, q=[round(x, 3) for x in q])
            return self.items.make(slot, race, "use", item=k, **extra)
        if cls == "drop":
            if self.a.drop_at:
                p = list(self.a.drop_at)
            else:
                back = ip(k, "back", 6.0)
                p = [pos[0] - fwd[0] * back, pos[1] - fwd[1] * back, pos[2]]
            extra = {}
            if k == "fan":
                extra["side"] = 1                 # 往离得近的那边路外吹；参考端没有样条和方向输入，按 +1（§8.2 40）
            elif k == "cows":
                extra["seed"] = int(self.a.item_seed if self.a.item_seed >= 0 else random.randint(0, 2 ** 31 - 1))
            j = self.items.make(slot, race, k, p=[round(v, 3) for v in p], d=rd, **extra)
            if k in HIT_KINDS:
                self.own_hz.append((j["id"], k, p))
            return j
        if k == "cleanse":
            # 清障波（§8.2 34）：使用者本机清掉自己身上道具造成的负面（粘弹、遥控、中招的不能给油 / bit2）
            self.v_stuck, self.v_remote_until, self.hit_until = [], 0.0, 0.0
            return self.items.make(slot, race, k, p=rp)
        if k == "prank":
            return self.items.make(slot, race, k, p=rp)          # 恶作剧不要 d（§8.2 45）
        if k == "steal":
            self.wait_until = t + 1.5                              # 等偷来的 give 的期间（最多 1.5 秒）不捡道具箱
        extra = {}
        if k == "glove":
            # 选边：左右两侧 reach 米内、前后 ±width 米内最近的那辆车在哪边就打哪边；都没有按方向输入（假车没有）→ 右边
            best, side = ip(k, "reach", 14.0), 1
            for sl, rec in self.others_recs().items():
                if sl == slot or rec is None:
                    continue
                rx, ry = rec["pos"][0] - pos[0], rec["pos"][1] - pos[1]
                a_r, a_f = rx * right[0] + ry * right[1], rx * fwd[0] + ry * fwd[1]
                if abs(a_r) < best and abs(a_f) < ip(k, "width", 4.0):
                    best, side = abs(a_r), (1 if a_r > 0 else -1)
            extra["side"] = side
        elif k == "boomerang":
            vel = st.get("vel") or [0.0, 0.0, 0.0]
            extra["v"] = round(max(0.0, vel[0] * fwd[0] + vel[1] * fwd[1]), 3)   # 使用者车速在 d 上的分量（≥ 0）
        return self.items.make(slot, race, k, p=rp, d=rd, **extra)

    def car_cheats(self, car, race_t, ph):
        """--cheat：比赛中故意发出异常的车辆数据；返回 (目标车速, 记录里报的速度)（None = 照常）"""
        c = self.a.cheat
        target, vrep = None, None
        if ph != "race":
            return target, vrep
        if c == "speed":
            vrep = top_ms(self.car_id) * 1.5                      # 记录里报 1.5 倍极速（改速度字段；位置照常走，不会同时触发“进度”）
        elif c == "accel":
            target = 80.0 if int(race_t / 0.4) % 2 else 20.0     # 20 ↔ 80 m/s 来回跳（都没超速）
            car.spd = target
        elif c == "teleport":
            k = int(race_t / 1.5)
            if k != getattr(self, "_tele_k", 0):
                self._tele_k = k
                car.off[0] += 60.0                                # 每 1.5 秒平移 60 米，不带幽灵位
        return target, vrep

    def cheat_dist(self, race_t):
        if self.a.cheat == "progress":
            return 500.0 * int(race_t / 0.5)
        return 0.0


# ---------------------------------------------------------------- 房主
class Host(Peer):
    def __init__(self, args, offline=False):
        super().__init__(args)
        bound = None
        if args.relay or offline:
            bound = 0                   # 联网房间：不开局域网端口，只连中转；offline（--selftest）：不联网
        else:
            for p in range(BASE_PORT, BASE_PORT + NUM_PORTS):
                try:
                    self.sock.bind(("0.0.0.0", p))
                    bound = p
                    break
                except OSError:
                    continue
        if bound is None:
            raise SystemExit("ports busy")
        self.port = bound
        self.room = dict(room=random.randint(1, 2 ** 31 - 1), rev=1, race=0, name=args.room or f"{self.name} 的房间", map=args.map,
                         mode=args.mode, laps=3, weather=0, items=not args.no_items and args.mode == "race", chaos=bool(args.chaos),
                         phase="lobby", max=MAX_PLAYERS)
        # 随机效果（房主决定一切）：下次生效时刻、已发出的那次、本局序号、最近抽过的、待发的 EFFECT、等着核对的效果
        self.chaos_next = 0.0
        self.chaos_fired = 0.0
        self.chaos_n = 0
        self.chaos_recent = []
        self.chaos_seq_i = 0
        self.effect_q = []
        self.chaos_expect = []
        self.bomb = None                # 烫手山芋：{holder, prev, prev_until, act, end, next, hdist, cancel}（规格13 §2.2 #63）
        self.rain_at = 0.0              # 道具雨：到这个时刻发 give
        self.players = {0: dict(slot=0, token=0, name=self.name, car=self.car_id, paint=0, plat="py", ready=True, loaded="",
                                ping=0, finish_ms=-1, best_ms=-1, drift=0, rank=0, dnf=False, flag=0, addr=None, heard=now(), car_rec=None,
                                car_t=0.0, key=None)}
        self.phase_t = now()
        self.go = 0.0
        self.end = 0.0
        self.first_fin = 0.0
        self.rounds_done = 0
        phase = args.phase if args.phase is not None else 0.0
        self.car = FakeCar(center=args.center, v=args.speed, phase=phase)
        self.ac = CarCheck()           # 房主判定：每个客户端的车
        self.self_ac = CarCheck()      # 房主自查自己的车
        self.scores = Scores()
        self.notice_rev = 0
        # 道具：房主记的每人手里的道具、上次捡每个箱子的时刻、合法使用的时刻、本局放下过的油渍 / 雷
        self.held_by = {}
        self.last_pick = {}
        self.uses = {}
        self.hazards = {}
        self.last_give = {}             # 槽 -> (最近发给他的 give, 时刻)：他 6 秒内又来捡同一个箱子 = give 丢了，重发
        self.backfilled = {}            # 槽 -> (道具, 时刻)：效果位先到时补记的 use
        self.v214_host_reset()          # v2.14：宽限、反弹镜、转发记录、活体道具箱、每人最近 6 秒的位置（规格14 §8.1 / §8.3 / §8.7 98）
        self.v214_box_reset()
        self.disc_t = {}                # 回 DISCOVER 限速：来源 -> 上次回的时刻；总数令牌桶
        self.disc_tokens = 16.0
        self.disc_last = now()
        self.last_self = 0.0
        self.relay_sent = None          # 最近一次发给中转的 (phase, lock, map, mode, items)
        self.dropped = False
        self.closing = ""               # 房主自查发现异常、已经关房（规格13 §4.1）的原因
        self.finder = None if (args.relay or offline) else Finder(self, [CLIENT_PORT + k for k in range(NUM_PORTS)], CLIENT_PORT)
        self.fin_ms = -1                # 自己的假车冲线的成绩（车辆记录马上带冲线；ROOM_STATE 的 finish_ms 晚 FIN_REPORT_S 秒）
        self.log("host", port=bound, room=self.room["room"])
        # 规格14 §1.14：--track-len 不给时按房间地图的 route_m / min_m（没有门的图 0 = 不查进度和成绩）
        self.trk = track_lens(args, self.room["map"])
        self.laps = int(self.room.get("laps") or LAPS)
        self.log("track", map=self.room["map"], route_m=round(self.trk[0], 2), min_m=round(self.trk[1], 2))
        if args.relay:
            self.relay_start()
            self.relay.send_json(R["OPEN"], dict(name=self.room["name"], map=self.room["map"], mode=self.room["mode"], laps=3,
                                                 items=bool(self.room["items"]), max=MAX_PLAYERS, private=bool(args.private),
                                                 chaos=bool(self.room["chaos"])))
            op, j = self.relay.wait((R["OPENED"],))
            if op != R["OPENED"]:
                e = j.get("e", str(op)) if isinstance(j, dict) else str(op)
                self.log("relay_error", e=e, text=RELAY_ERR.get(e, e))
                raise SystemExit("建房失败：%s" % RELAY_ERR.get(e, e))
            self.log("relay_open", code=j.get("code"), private=bool(args.private), udp=self.relay.udp_port)
            print("房间号 %s" % j.get("code"), flush=True)
            self.relay_room()

    def relay_room(self):
        """联网房间：列表里的摘要。竞速从加载到结算都锁上（中转拒绝新加入），回大厅解锁；自由驾驶不锁"""
        if self.relay is None:
            return
        ph = self.room["phase"]
        race = self.room["mode"] == "race" and ph in ("loading", "countdown", "race", "results")
        info = dict(phase="race" if race else ph, lock=race, map=self.room["map"], mode=self.room["mode"], items=bool(self.room["items"]),
                    chaos=bool(self.room["chaos"]))
        key = tuple(sorted(info.items()))
        if key != self.relay_sent:
            self.relay_sent = key
            self.relay.send_json(R["ROOM"], info)
            self.log("relay_room", **info)

    def relay_tick(self):
        """中转的控制消息：PEER 离开立刻释放槽；连接没了（15 秒没续上）返回 False"""
        fr, self.relay.frames = self.relay.frames, []
        for op, j in fr:
            if op == R["PEER"]:
                peer = int(j.get("peer", -1)) if str(j.get("peer", "")).lstrip("-").isdigit() else -1
                if j.get("in"):
                    self.log("relay_peer_in", peer=peer, name=j.get("name"), plat=j.get("plat"))
                    continue
                p = self.by_addr((RELAY_IP, peer))
                self.log("relay_peer_out", peer=peer, why=j.get("why"), slot=p["slot"] if p else -1)
                if p:
                    s = p["slot"]
                    self.players.pop(s, None)
                    self.scores.drop(s)
                    self.ac.reset(s)
                    self.held_by.pop(s, None)
                    self.last_give.pop(s, None)
                    self.backfilled.pop(s, None)
                    self.touch()
            elif op == R["ERROR"]:
                self.log("relay_error", e=j.get("e"), op=j.get("op"), text=RELAY_ERR.get(j.get("e"), j.get("e")))
            elif op == R["CLOSED"]:
                # 中转按多数玩家的举报关了房间（规格13 §4.4：why host_cheat，房主也收到）
                self.log("relay_closed", why=j.get("why"))
                return False
            elif op in ("LOST", "GONE"):
                self.log("relay_gone", why=op)
                return False
        return True

    def host_cheat_close(self, why, tamper=False):
        """规格13 §4.1：房主自查发现异常（本机自检 tamper，或者对自己的车跑的检查到 20 分）→ 自动关房：
        每个客户端 LEAVE {"closed":true,"reason":"host_cheat","why":原因} 3 次（中转模式下 LEAVE 走 WebSocket，先到），
        联网房间同时离开中转的房间（中转关房，其他人收到 CLOSED）"""
        if self.closing:
            return
        self.closing = str(why) or "数据异常"
        pl = jbytes(close_payload(self.closing))
        for _ in range(3):
            self.send_clients(T["LEAVE"], pl)
        if self.relay is not None:
            self.relay.send_json(R["LEAVE"], {})
        self.log("host_cheat_close", why=self.closing, tamper=bool(tamper))

    def touch(self):
        self.room["rev"] += 1
        self.dirty = True

    def set_phase(self, ph):
        self.log("phase", frm=self.room["phase"], to=ph)
        self.room["phase"] = ph
        self.phase_t = now()
        if ph == "countdown":
            self.go = now() + 4.0
        elif ph == "free":
            self.go = now()
        elif ph in ("lobby", "loading"):
            self.go = self.end = self.first_fin = 0.0
            self.new_round()
        if ph == "results":
            self.ranks()
            self.chaos_next = 0.0
            self.effect_q = []
            self.bomb = None
            self.rain_at = 0.0
            self.fx_end(self.car)
        self.touch()
        self.relay_room()

    def new_round(self):
        """换局 / 回房间：清掉道具状态和车辆检查的历史（违规分照常随时间减）"""
        self.held_by.clear()
        self.last_pick.clear()
        self.uses.clear()
        self.hazards.clear()
        self.last_give.clear()
        self.backfilled.clear()
        self.ac.reset()
        self.self_ac.reset()
        self.reset_items()
        self.chaos_next = self.chaos_fired = 0.0
        self.chaos_n = self.chaos_seq_i = 0
        self.chaos_recent = []
        self.effect_q = []
        self.chaos_expect = []
        self.bomb = None
        self.rain_at = 0.0
        self.chaos_reset()
        self.v214_host_reset()
        self.v214_box_reset()
        self.fin_ms = -1

    def a_phase(self):
        return self.a.phase or 0.0

    def partner_rec(self, sl):
        p = self.players.get(sl)
        return p["car_rec"] if p else None

    def others_recs(self):
        return {s: p["car_rec"] for s, p in self.players.items() if s != 0 and p["car_rec"]}

    def item_targets(self, s, mode):
        """打人的事件的 to（规格13 §1.1）：按房主的实时名次（ranks），只算还在比赛、没冲线的人"""
        racers = [x for x, p in self.players.items() if p["finish_ms"] < 0 and not (p["car_rec"] and p["car_rec"]["flags"] & F_FINISHED)]
        racers.sort(key=lambda x: (self.players[x].get("rank") or 99 + x))
        if s not in racers:
            return []
        i = racers.index(s)
        if mode == "ahead1":
            return [racers[i - 1]] if i > 0 else []
        if mode == "leader":
            return [racers[0]] if i > 0 else []
        if mode == "ahead_all":
            return racers[:i]
        if mode == "others":
            return [x for x in racers if x != s]
        if mode == "ahead_item":
            # v2.14 顺手牵羊（规格14 §8.1）：名次比使用者好、离他最近、账本里拿着道具、而且这件道具是 hold_s 秒以前发给他的那个人（没有 = 空）
            hold, t = ip("steal", "hold_s", 1.5), now()
            for x in reversed(racers[:i]):
                if self.held_by.get(x) and t - self.v214_give_t(x) >= hold:
                    return [x]
        return []

    def room_cars(self):
        return {s: str(p.get("car", "")) for s, p in self.players.items()}

    # ---- 随机效果（CHAOS_EFFECTS.md）：竞速从 GO 起、自由驾驶从进入自由驾驶起，每 EVERY 秒生效一次，生效前 ROULETTE 秒抽好、发 EFFECT
    def chaos_tick(self, t):
        ph = self.room["phase"]
        if not self.room.get("chaos") or ph not in ("race", "free") or not self.go:
            self.chaos_next = 0.0
            self.bomb = None
            self.rain_at = 0.0
            self.v214_box_reset()
            return
        if self.rain_at and t >= self.rain_at:
            self.rain_at = 0.0
            self.item_rain(t)
        self.bomb_tick(t)
        self.v214_box_tick(t)          # v2.14 活体道具箱：每 check_s 秒查谁摸到了第一名（规格14 §8.7 98）
        every = self.a.chaos_every or float(CHAOS.get("every_s", 30))
        lead = self.a.chaos_delay / 1000.0 if self.a.chaos_delay >= 0 else float(CHAOS.get("roulette_s", 3))
        if not self.chaos_next:
            self.chaos_next = self.go + every
        if t >= self.chaos_next - lead and self.chaos_fired != self.chaos_next:
            self.chaos_fired = self.chaos_next
            self.chaos_fire(self.chaos_next, t)
        if t >= self.chaos_next:
            while self.chaos_next <= t:          # 卡了好几个间隔也只补这一个，下次排到将来的格子上
                self.chaos_next += every
            self.touch()

    def chaos_racers(self):
        race = self.room["mode"] == "race"
        return [s for s, p in sorted(self.players.items()) if not race or p["finish_ms"] < 0]

    def chaos_pref(self, racers):
        return self.a.chaos_to if self.a.chaos_to in racers else random.choice(racers)

    def chaos_usable(self, e, racers, by_lap, free):
        """这个效果现在能不能抽：internal（房主内部发的）不抽；自由驾驶不出“位置”类和 race_only（要赛道样条）；
        items_only 只在这局开了道具时出；至少 min_players 个在赛的人（规格13 §2.1）；再看目标"""
        if e.get("internal"):
            return False
        if free and (e.get("cat") == "position" or e.get("race_only")):
            return False
        if e.get("items_only") and not self.room.get("items"):
            return False
        if len(racers) < int(e.get("min_players", 0)):
            return False
        tg = e.get("target")
        if tg in ("one", "all"):
            return len(racers) >= 1
        if tg in ("leader", "last", "center"):
            return len(racers) >= 2
        if tg == "two":
            return any(len(v) >= 2 for v in by_lap.values())
        return False

    def chaos_targets(self, e, racers, by_lap):
        tg = e.get("target")
        if tg == "one":
            return dict(to=[self.chaos_pref(racers)])
        if tg == "all":
            return dict(to=list(racers))
        if tg in ("leader", "last"):
            if len(racers) < 2:
                return None
            if self.a.chaos_to in racers:
                return dict(to=[self.a.chaos_to])
            order = sorted(racers, key=lambda x: (self.players[x].get("rank") or 99 + x))
            return dict(to=[order[0] if tg == "leader" else order[-1]])
        if tg == "center":
            if len(racers) < 2:
                return None
            c = random.choice(racers)
            return dict(to=[x for x in racers if x != c], c=c)
        if tg == "two":
            groups = [v for v in by_lap.values() if len(v) >= 2]
            g = random.choice(groups) if groups else (list(racers) if self.a.chaos_seq and len(racers) >= 2 else [])
            if len(g) < 2:
                return None
            a, b = random.sample(g, 2)
            return dict(to=[a, b], a=a, b=b)
        return None

    def chaos_fire(self, act, t):
        racers = self.chaos_racers()
        if not racers:
            return
        if t > act:
            # 房主卡顿过（这次发晚了）：生效时刻已经过了就改成现在 + 0.3 秒，放宽窗口也按新的生效时刻算
            # （不然客户端收到就立刻生效，放宽窗口却按过去的时刻算，传送的 2 秒宽限可能已经过了）
            self.log("effect_late", late=round(t - act, 2))
            act = t + 0.3
        free = self.room["mode"] == "free"
        by_lap = {}
        for x in racers:
            rec = self.players[x]["car_rec"]
            by_lap.setdefault(rec["lap"] if rec else 0, []).append(x)
        seq = [x for x in self.a.chaos_seq.split(",") if x.strip()] if self.a.chaos_seq else []
        if seq:
            e = CHAOS_FX.get(seq[self.chaos_seq_i % len(seq)].strip())
            self.chaos_seq_i += 1
        else:
            cands = [x for x in CHAOS.get("effects", []) if x["id"] not in self.chaos_recent and self.chaos_usable(x, racers, by_lap, free)]
            e = random.choice(cands) if cands else None
        if e is None:
            return
        tg = self.chaos_targets(e, racers, by_lap)
        if not tg:
            self.log("effect_skip", id=e["id"])
            return
        self.chaos_recent = (self.chaos_recent + [e["id"]])[-int(CHAOS.get("no_repeat", 8)):]
        j = dict(n=self.chaos_n, race=self.room["race"], id=e["id"], to=tg["to"], dur=e["dur"], delay=int((act - t) * 1000),
                 seed=random.randint(0, 2 ** 31 - 1))
        for k in ("c", "a", "b"):
            if k in tg:
                j[k] = tg[k]
        # v2.13（规格13 §2.1）s = 比赛进度（含圈数，和车辆记录的 dist 同一个量）：龙卷风 / 黑洞 = 第一名进度 + ahead，
        # 警车 = 目标进度 − behind。规格14 §1.11：单位是路线米，房主不取模；各端对 L_route 取正模后按门换算到自己的样条上
        eid, ep = e["id"], e.get("p", {})
        if eid in ("tornado", "black_hole"):
            order = sorted(racers, key=lambda x: (self.players[x].get("rank") or 99 + x))
            j["s"] = round(self.dist_of(order[0]) + float(ep.get("ahead", 0)), 2)
        elif eid == "police":
            j["s"] = round(self.dist_of(tg["to"][0]) - float(ep.get("behind", 0)), 2)
        elif eid == "tsunami":
            # v2.14 大海啸（规格14 §8.6）：s = 在赛的人里进度最小的那个的进度 − behind（路线米，取到 0.01 米，不取模）
            j["s"] = round(min(self.dist_of(x) for x in racers) - float(ep.get("behind", 150)), 2)
        # 烫手山芋：记下持有者，生效后每 check_s 秒查一次传递；下一个效果生效时还没爆的作废（不爆）。道具雨：生效时发 give
        if self.bomb:
            self.bomb["cancel"] = act
        self.v214_chaos_fire(j, e, act)                 # v2.14 活体道具箱：新效果生效时上一个停查；box_leader 开查（规格14 §8.7 98）
        if eid == "bomb":
            h = tg["to"][0]
            self.bomb = dict(holder=h, prev=-1, prev_until=0.0, act=act, end=act + float(e["dur"]), next=act, hdist=self.dist_of(h), cancel=None)
        elif eid == "item_rain":
            self.rain_at = act
        self.chaos_n += 1
        self.log("effect_tx", n=j["n"], id=j["id"], to=j["to"], dur=j["dur"], delay=j["delay"], c=j.get("c"), a=j.get("a"), b=j.get("b"),
                 s=j.get("s"))
        for d in (0.0, 0.1, 0.2):                       # 连发 3 次、间隔 100ms，delay 每次按剩余时间算
            self.effect_q.append((t + d, j, act))
        self.effect_pump(t)
        slots = self.effect_slots(j)
        self.relax_add(slots, e, act)
        if 0 in slots:                                  # 房主自己也是玩家：本机直接按同一条处理
            self.fx_pending.append((act, j, self.swap_snap(j, 0)))
        # 等着在对方的车辆记录里看到效果（测试核对：参考端客户端会做的那 5 个）
        for sl in slots:
            if sl != 0 and e["id"] in ("freeze", "rocket", "launch", "tp_fwd", "swap"):
                ref = {}
                if e["id"] == "swap":
                    other = j["b"] if j["a"] == sl else j["a"]
                    orec = self.players.get(other, {}).get("car_rec")
                    ref["pos"] = list(orec["pos"]) if orec else None
                self.chaos_expect.append((j["n"], e["id"], sl, act, ref))

    def effect_pump(self, t):
        keep = []
        for due, j, act in self.effect_q:
            if due > t:
                keep.append((due, j, act))
                continue
            jj = dict(j, delay=max(0, int((act - t) * 1000)))
            if self.a.drop_effect:
                # 测试（规格13 §4.2 放宽信息兜底）：EFFECT 一份都不发，客户端只能靠 ROOM_STATE 的 fx 放宽
                if not self.events.get("effect_dropped"):
                    self.log("effect_dropped", n=j.get("n"), id=j.get("id"))
                continue
            self.send_clients(T["EFFECT"], jbytes(jj))
        self.effect_q = keep

    def chaos_verify(self, s, rec, old, t):
        """对方的车辆记录里看到效果了没有（freeze 速度到 0、rocket 超过原极速、launch 离地、tp_fwd 一下前进、swap 换到对方的位置、
        bomb_boom 持有者被炸飞）"""
        for x in list(self.chaos_expect):
            n, k, sl, act, ref = x
            if sl != s or t < act:
                continue
            if t > act + 4.0:
                self.chaos_expect.remove(x)
                self.log("chaos_missing", id=k, slot=s, n=n)
                continue
            hs = math.hypot(rec["vel"][0], rec["vel"][1])
            ok = False
            if k == "freeze":
                ok = t > act + 0.2 and hs < 0.5
            elif k == "rocket":
                ok = hs > top_ms(self.players[s]["car"]) * 1.05
            elif k == "launch":
                ok = rec["vel"][2] > 4.0 or rec["pos"][2] > 1.5
            elif k == "tp_fwd":
                ok = old is not None and rec["dist"] - old["dist"] > 40.0
            elif k == "swap":
                ok = ref.get("pos") is not None and old is not None and dist3(rec["pos"], old["pos"]) > 10.0 and dist3(rec["pos"], ref["pos"]) < 40.0
            elif k == "bomb_boom":
                ok = rec["vel"][2] > 4.0
            if ok:
                self.chaos_expect.remove(x)
                self.log("chaos_seen", id=k, slot=s, n=n, after=round(t - act, 2))

    def dist_of(self, s):
        """槽 s 最近一条车辆记录里的比赛进度（米）；没有记录 = 0"""
        p = self.players.get(s)
        r = p["car_rec"] if p else None
        return float(r["dist"]) if r else 0.0

    def in_race(self, s):
        """还在比赛里（在房间里、没冲线）"""
        p = self.players.get(s)
        if not p or p["finish_ms"] >= 0:
            return False
        r = p["car_rec"]
        return not (r and r["flags"] & F_FINISHED)

    def send_internal(self, cid, to, extra, t):
        """房主发内部效果（bomb_pass / bomb_boom，规格13 §2.2 #63）：delay 0，同样连发 3 次、按 n 去重；不进“最近抽过”。
        表里的放宽（bomb_boom：空中）照常给 to 开窗口；房主本机也按同一条处理"""
        e = CHAOS_FX.get(cid) or {}
        j = dict(n=self.chaos_n, race=self.room["race"], id=cid, to=list(to), dur=0, delay=0, seed=random.randint(0, 2 ** 31 - 1))
        j.update(extra)
        self.chaos_n += 1
        self.log(cid + "_tx", n=j["n"], to=j["to"], **extra)
        for d in (0.0, 0.1, 0.2):
            self.effect_q.append((t + d, j, t))
        self.effect_pump(t)
        slots = self.effect_slots(j)
        self.relax_add(slots, e, t)
        self.internal_apply(j, 0, t)
        if cid == "bomb_boom":
            for sl in slots:
                if sl != 0:
                    self.chaos_expect.append((j["n"], cid, sl, t, {}))

    def bomb_tick(self, t):
        """烫手山芋（房主）：每 check_s 秒用最新车辆记录查，持有者离另一个在赛、没冲线、不是幽灵（flags bit0、效果位 bit5 都不算）的人
        水平 < pass_r、高差 < pass_dy，就传给最近的那个（新持有者 pass_back_s 秒内不能传回上一个人）；到时对持有者发 bomb_boom。
        持有者冲线 / 掉线：传给比赛进度离他最近的在赛的人，没人可传就拆除（bomb_pass 的 to 为空），不爆"""
        b = self.bomb
        if not b:
            return
        if b.get("cancel") is not None and t >= b["cancel"]:
            self.log("bomb_cancel", holder=b["holder"])
            self.bomb = None
            return
        if t < b["act"]:
            return
        bp = chaos_p("bomb")
        h = b["holder"]
        if not self.in_race(h):
            cands = [s for s in self.players if s != h and self.in_race(s)]
            if not cands:
                self.send_internal("bomb_pass", [], {"from": h, "dur": 0}, t)
                self.log("bomb_defuse", holder=h)
                self.bomb = None
                return
            self.bomb_pass(min(cands, key=lambda s: abs(self.dist_of(s) - b["hdist"])), h, t)
            return
        b["hdist"] = self.dist_of(h)
        if t >= b["end"]:
            self.send_internal("bomb_boom", [h], {}, t)
            self.bomb = None
            return
        if t < b["next"]:
            return
        b["next"] = t + float(bp.get("check_s", 0.1))
        hr = self.players[h]["car_rec"]
        if not hr:
            return
        best, bd = None, float("inf")
        for s, p in self.players.items():
            if s == h or not self.in_race(s) or (s == b["prev"] and t < b["prev_until"]):
                continue
            r = p["car_rec"]
            if not r or r["flags"] & F_GHOST or r.get("fx", 0) & 32:
                continue
            dh = math.hypot(r["pos"][0] - hr["pos"][0], r["pos"][1] - hr["pos"][1])
            if dh < float(bp.get("pass_r", 5.5)) and abs(r["pos"][2] - hr["pos"][2]) < float(bp.get("pass_dy", 3.0)) and dh < bd:
                best, bd = s, dh
        if best is not None:
            self.bomb_pass(best, h, t)

    def bomb_pass(self, to_s, from_s, t):
        b = self.bomb
        b.update(prev=from_s, prev_until=t + float(chaos_p("bomb").get("pass_back_s", 1.0)), holder=to_s, hdist=self.dist_of(to_s))
        self.send_internal("bomb_pass", [to_s], {"from": from_s, "dur": round(max(0.0, b["end"] - t), 2)}, t)

    def draw_item(self, r, n):
        """发道具抽哪个：--force-item 固定、--item-seq 按顺序（循环），否则按名次权重抽（捡箱子和道具雨共用）"""
        if self.a.force_item:
            return self.a.force_item
        seq = self.a.item_seq_list
        if seq:
            it = seq[self.seq_i % len(seq)]
            self.seq_i += 1
            return it
        return roll_item(r, n)

    def item_rain(self, t):
        """道具雨（规格13 §2.2 #66，房主）：给每个在赛、手里空着（账本）的人按他的名次照常抽一个道具，发 give（box −1）、记进账本；
        手里有道具的人不给。和捡箱子同一套发放"""
        if not (self.room.get("items") and self.room["phase"] == "race"):
            self.log("item_rain_skip", items=bool(self.room.get("items")), phase=self.room["phase"])
            return
        n = len(self.players)
        for s, p in sorted(self.players.items()):
            if not self.in_race(s) or self.held_by.get(s):
                continue
            r = max(1, min(n, int(p.get("rank", 1) or 1)))
            item = self.draw_item(r, n)                  # 照常抽（box −1：受害者本机的宽限也不动它，同 Godot）
            self.held_by[s] = item
            g = self.items.make(0, self.room["race"], "give", to=s, box=-1, item=item)
            self.items.first_time(g)
            self.last_give[s] = (g, t)
            self.log("item_rain_give", to=s, item=item, rank=r)
            if s == 0:
                self.on_item_rx(g, 0)
            else:
                gb = jbytes(g)
                self.items.schedule(lambda p=p, gb=gb: self.send_to(p, T["ITEM"], gb))

    def ranks(self):
        ps = list(self.players.values())

        def key(p):
            fin = p["finish_ms"] >= 0
            d = p["car_rec"]["dist"] if p["car_rec"] else -1e9
            return (0 if fin else 1, p["finish_ms"] if fin else -d)
        ps.sort(key=key)
        for i, p in enumerate(ps):
            p["rank"] = i + 1
            p["dnf"] = self.room["phase"] == "results" and p["finish_ms"] < 0

    def summary(self):
        return dict(room=self.room["room"], name=self.room["name"], host_name=self.name, map=self.room["map"], mode=self.room["mode"], laps=3,
                    phase=self.room["phase"], players=len(self.players), max=MAX_PLAYERS, c=CONTENT, port=self.port, plat="py",
                    items=self.room["items"], chaos=bool(self.room.get("chaos")))

    def state_json(self):
        t = now()
        ph = self.room["phase"]
        go_ms = 0
        if ph == "countdown":
            go_ms = max(0, int((self.go - t) * 1000))
        elif ph in ("race", "free"):
            go_ms = -int((t - self.go) * 1000)
        d = dict(self.room)
        d["go_ms"] = go_ms
        d["end_ms"] = int((self.end - t) * 1000) if self.end > 0 else -1
        d["chaos_next"] = int((self.chaos_next - t) * 1000) if self.chaos_next and self.chaos_next >= t else -1
        # 还没结束的放宽窗口（随机效果的、道具的，含房主自己和每个客户端）：客户端 EFFECT / use 全丢了也能按它放宽、退分（规格13 §4.2）
        d["fx"] = fx_encode(self.relax_w, t, self.a.fx_late)
        d["players"] = [{k: v for k, v in p.items() if k not in ("token", "addr", "heard", "car_rec", "car_t", "key", "cn", "hn")} for p in
                        sorted(self.players.values(), key=lambda p: p["slot"])]
        if self.a.pad_state > 0:
            d["_pad"] = "x" * self.a.pad_state      # 测试：把 ROOM_STATE 撑大（模拟 5–8 人的房间；经中转时 > 1200 字节要走 WebSocket）
        return d

    def send_to(self, p, ptype, payload, bad=False):
        if p["addr"] and p["key"]:
            self.send(p["addr"], pack(ptype, payload, p["key"], bad))

    def send_clients(self, ptype, payload, skip_slot=-1):
        for p in self.players.values():
            if p["slot"] != 0 and p["slot"] != skip_slot:
                self.send_to(p, ptype, payload)

    def racing(self):
        return self.room["mode"] == "race" and self.room["phase"] == "race"

    def others(self, slot):
        return [p["car_rec"]["pos"] for s, p in self.players.items() if s != slot and p["car_rec"]]

    def violation(self, s, pts, reason):
        t = now()
        sc = self.scores.add(s, pts, reason, t)
        if s == 0:
            self.log("self_violation", reason=reason, pts=pts, score=round(sc, 1))
            # 房主自查到 20：自动关房（规格13 §4.1）。--no-self-check 模拟改过游戏、去掉了自查的房主（测客户端查房主，§4.2）
            if sc >= KICK_AT and not self.a.no_self_check:
                self.host_cheat_close(self.scores.reason(0, t))
            return
        self.log("violation", slot=s, reason=reason, pts=pts, score=round(sc, 1))
        if sc >= KICK_AT and s in self.players:
            self.kick(s, "反作弊：" + self.scores.reason(s, t), anti=True)

    def run(self):
        self.dirty = True
        last_state = last_cars = 0.0
        last_tick = now()
        while True:
            t = now()
            dt, last_tick = t - last_tick, t
            for pkt in self.recv_all():
                self.handle(*pkt)
            if self.relay is not None and not self.relay_tick():
                break
            if self.closing:
                break                            # 自查发现异常、已经关房（§4.1）
            me = self.players[0]
            ph = self.room["phase"]
            self.chaos_tick(t)
            self.effect_pump(t)
            # 违规分每秒减 1；ROOM_STATE 里的 flag 跟着变
            self.scores.decay(dt)
            for s, p in self.players.items():
                fl = int(self.scores.get(s))
                if fl != p.get("flag", 0):
                    p["flag"] = fl
                    self.touch()
            # 房间处于 lobby / free 时主动广播 ROOM + 反向扫描（其余阶段不扫；联网房间不广播）
            if ph in ("lobby", "free") and self.finder:
                self.finder.tick(lambda: jpack(T["ROOM"], self.summary()))
            # 自己的“车”
            if ph != "lobby":
                if ph == "loading" and me["loaded"] != self.room["map"]:
                    me["loaded"] = self.room["map"]
                    self.touch()
                race_t = t - self.go if ph == "race" else 0.0
                self.relay_drop(ph, race_t)
                if self.a.stall_at > 0 and ph == "race" and race_t >= self.a.stall_at and not self.events.get("stall"):
                    # 测试：房主卡一下（主循环停 --stall-for 秒，像载图 / 切后台）：之后补发的随机效果生效时刻要往后挪
                    self.log("stall", sec=self.a.stall_for)
                    time.sleep(self.a.stall_for)
                    t = now()
                    race_t = t - self.go
                    last_tick = t                    # 卡住期间游戏世界是停的：自己的假车不补走这几秒
                self.car.moving = ph in ("race", "free") and race_t >= self.a.park_until
                target, vrep = self.car_cheats(self.car, race_t, ph)
                self.fx_tick(t, 0, self.car, self.a.phase or 0.0)
                self.car.step(dt, self.fx_target(target))
                flags = 1 if ph == "countdown" else 0
                if self.fin_ms >= 0:
                    flags |= F_FINISHED | F_GHOST       # 冲线后带幽灵位（协议“幽灵”）：进度跳到 圈数 × L_route 的那条不查“进度”
                # --dist0（测试）：倒计时里也报这个数，开跑时比赛进度不会一下跳上去（房主会判“进度异常”）
                dist = self.a.dist0 + (self.car.a - (self.a.phase or 0.0)) * self.car.r + self.cheat_dist(race_t) if ph == "race" else (self.a.dist0 if ph == "countdown" else 0.0)
                # 规格14 §1.4、§1.5：圈 = 1 + floor(进度 / L_route)，冲线后进度 = 圈数 × L_route
                lap, dist = fake_lap(dist, self.trk[0], self.laps, self.fin_ms >= 0, race_t) if ph == "race" else (0, dist)
                if ph == "race":
                    self.victim_tick(t)
                    self.tow_tick(t, dist)
                me["car_rec"] = self.car.state(0, lap=lap, dist=dist, flags=flags, fx=self.fx_bits() if ph == "race" else 0,
                                               clock=self.rec_clock(), vel_override=vrep)
                me["car_t"] = t
                self.v214_hist_add(0, me["car_rec"], t)
                if t - self.last_self >= 1 / 30:
                    self.last_self = t
                    for why, pts in self.self_ac.check(0, me["car_rec"], t, top_ms(self.car_id), self.trk[0], self.racing(),
                                                       self.others(0), self.uses.get(0, {}), clock=False, relax=self.relax_for(0, t)):
                        self.violation(0, pts, why)
                if ph == "race" and self.room.get("items"):
                    self.item_script(0, self.room["race"], race_t, me["car_rec"], self.host_own_item)
                if ph == "race":
                    self.host_tests(race_t)
                if self.closing:
                    break
                if ph == "race" and self.fin_ms < 0 and self.a.finish_after > 0 and race_t > self.a.finish_after:
                    self.fin_ms, self.fin_t = int(race_t * 1000), t      # 车辆记录从下一条起带冲线（进度 = 圈数 × L_route）
                if ph == "race" and self.fin_ms >= 0 > me["finish_ms"] and t - self.fin_t >= FIN_REPORT_S:
                    # finish_ms 晚 FIN_REPORT_S 秒才进 ROOM_STATE：客户端查房主的成绩时看“冲线前 3 秒内最大进度”，要先收到冲线进度的车辆记录
                    me["finish_ms"] = self.fin_ms
                    me["best_ms"] = self.fin_ms // 3
                    self.touch()
                    self.log("finish", ms=me["finish_ms"])
            # 超时
            for s in [s for s, p in self.players.items() if s != 0]:
                p = self.players[s]
                loading = ph == "loading" or (ph != "lobby" and p["loaded"] != self.room["map"])
                if t - p["heard"] > (30 if loading else 8):
                    self.log("timeout", slot=s)
                    if self.relay is not None and p["addr"] and p["addr"][0] == RELAY_IP and not self.a.no_timeout_kick:
                        # 联网房间：也让中转把他从房间里去掉（不封），不然中转那边还挂着这个人（切后台回来的人成了“幽灵成员”）
                        self.relay.send_json(R["KICK"], {"peer": p["addr"][1], "ban": False})
                    del self.players[s]
                    self.touch()
            # 状态机
            if ph == "lobby" and self.a.autostart and len(self.players) >= self.a.autostart and self.rounds_done < self.a.rounds \
                    and t - self.phase_t > 3:
                self.room["race"] += 1
                for p in self.players.values():
                    p.update(loaded="", finish_ms=-1, best_ms=-1, drift=0, rank=0, dnf=False, car_rec=None)
                self.set_phase("loading")
            elif ph == "loading":
                if all(p["loaded"] == self.room["map"] for p in self.players.values()):
                    self.set_phase("countdown" if self.room["mode"] == "race" else "free")
                elif t - self.phase_t > 40:
                    for s in [s for s, p in self.players.items() if s != 0 and p["loaded"] != self.room["map"]]:
                        self.kick(s, "加载地图超时")
            elif ph == "countdown" and t >= self.go:
                self.set_phase("race")
            elif ph == "race":
                done = sum(1 for p in self.players.values() if p["finish_ms"] >= 0)
                if done and not self.first_fin:
                    self.first_fin = t
                    self.end = t + 60
                    self.touch()
                self.ranks()
                if done == len(self.players) or (self.end and t >= self.end):
                    self.set_phase("results")
            elif ph == "results" and t - self.phase_t > 5 and self.a.autostart:
                self.rounds_done += 1
                self.set_phase("lobby")
            elif ph == "free" and self.a.free_secs and t - self.phase_t > self.a.free_secs:
                self.rounds_done += 1
                self.set_phase("lobby")
            self.items.pump()
            if self.dirty or t - last_state >= 0.5:
                self.send_clients(T["ROOM_STATE"], jbytes(self.state_json()))
                last_state, self.dirty = t, False
            if t - last_cars >= 1 / 30:
                last_cars = t
                recs = [p["car_rec"] for p in self.players.values() if p["car_rec"] and t - p["car_t"] < 2]
                if recs:
                    self.send_clients(T["CARS"], bytes([len(recs)]) + b"".join(car_pack(r) for r in recs))
            if self.a.quit_after and t - self.start > self.a.quit_after:
                break
            if self.a.rounds and self.rounds_done >= self.a.rounds and ph == "lobby" and t - self.phase_t > 3:
                break
            time.sleep(0.004)
        if not self.closing:                     # 自查关房时已经发过带原因的 LEAVE
            for _ in range(3):
                self.send_clients(T["LEAVE"], jbytes(dict(closed=True)))
        self.log("quit", rounds=self.rounds_done, remote_cars={str(k): v for k, v in self.remote_count.items()},
                 items=[dict(kind=j.get("kind"), slot=j.get("slot"), target=j.get("target")) for j in self.items_rx],
                 remote_fx={str(k): v for k, v in self.remote_fx.items()}, mac_bad=self.mac_bad, **self.relay_stats())
        self.relay_close()

    def host_tests(self, race_t):
        """房主开挂的测试开关（规格13 §4.6，比赛中）：
        --cheat items：不捡箱子直接用道具（每 3 秒一个氮气 use，不过自己的核对、直接转发给客户端，车辆记录带氮气位；
          客户端要靠 §4.3 的账本才查得出，这次没做）；--self-tamper 秒：模拟房主本机自检发现 tamper → 按 §4.1 关房；
        --false-kick 秒：以反作弊原因踢掉所有客户端（测被踢的人那边的 §4.5 提示）"""
        a = self.a
        if a.cheat == "items" and race_t >= 2.0 and race_t - self.fake_item_t >= 3.0:
            self.fake_item_t = race_t
            j = self.items.make(0, self.room["race"], "use", item="nitro")
            self.items.first_time(j)
            jb = jbytes(j)
            self.items.schedule(lambda jb=jb: self.send_clients(T["ITEM"], jb))
            self.nitro_until = now() + ip("nitro", "dur", 1.8)
            self.log("fake_item", item="nitro", id=j["id"])
        if a.self_tamper > 0 and race_t >= a.self_tamper and not self.closing:
            self.log("self_tamper", why="memory")
            self.host_cheat_close("数值被修改", tamper=True)
        if a.false_kick > 0 and race_t >= a.false_kick and not self.events.get("false_kick"):
            self.log("false_kick")
            for s in [s for s in self.players if s != 0]:
                self.kick(s, "反作弊：车速异常", anti=True)

    def kick(self, s, why, anti=False):
        p = self.players.pop(s, None)
        if p:
            for _ in range(3):
                self.send_to(p, T["LEAVE"], jbytes(dict(kick=True, reason=why)))
            if self.relay is not None and p["addr"] and p["addr"][0] == RELAY_IP:
                # 中转模式：LEAVE 走 WebSocket，先到；再让中转把他断开（反作弊踢的这个房间以后不让他再进）
                self.relay.send_json(R["KICK"], {"peer": p["addr"][1], "ban": bool(anti)})
            if anti:
                self.notice_rev += 1
                self.room["notice"] = dict(text="%s 因反作弊检测被移出（%s）" % (p["name"], why.replace("反作弊：", "")), rev=self.notice_rev)
        self.scores.drop(s)
        self.ac.reset(s)
        self.held_by.pop(s, None)
        self.last_give.pop(s, None)
        self.backfilled.pop(s, None)
        self.log("kick", slot=s, why=why)
        self.touch()

    def by_addr(self, addr):
        for p in self.players.values():
            if p["slot"] != 0 and p["addr"] == addr:
                return p
        return None

    # ---- 道具：房主核对 + 发放（v2.12 的规则 + 规格13 §1.3）
    def item_check(self, s, j):
        """返回 "" = 通过，"skip" = 不处理也不算违规（不在比赛中 / 不认识的类型），其他 = 核对不过的原因"""
        kind = str(j.get("kind", ""))
        if not (self.room["mode"] == "race" and self.room.get("items") and self.room["phase"] == "race"):
            return "skip"
        if kind not in ("pick", "use", "hit", "give") + EVENT_KINDS + SPECIAL_KINDS:
            return "skip"
        if int(j.get("slot", -1)) != s:
            return "槽号不对"
        if kind == "give":
            return "客户端不能发 give"
        if kind in SPECIAL_KINDS:
            return ""                                   # v2.14 reflect / det：在 v214_special 里核对（规格14 §8.3）
        rec = self.players[s]["car_rec"] if s in self.players else None
        if kind == "pick":
            box = j.get("box")
            if not isinstance(box, (int, float)) or int(box) < 0 or int(box) > 11:
                return "箱子编号不对"
            if rec is None:
                return "还没有车辆记录"
            # 账本里他还拿着上次发的道具，他却又来捡：give 丢了（5 份全丢）。同一个箱子、离上次发 give 不到 REGIVE_S 秒 → 重发同一个 give
            # （同一个 id），不重新抽、不算违规；换了箱子（或同一个箱子已过 REGIVE_S 秒）→ 清账重抽：这次 pick 照下面几条正常核对，
            # 过了就重新抽、覆盖账本（item_from），不算违规
            if self.held_by.get(s):
                lg = self.last_give.get(s)
                if lg and lg[0].get("box") == int(box) and now() - lg[1] <= REGIVE_S:
                    return "regive"
            if rec["flags"] & F_GHOST:
                return "幽灵状态"
            # 箱子位置：Python 不知道赛道，不查“离箱子 < 12 米”
            if now() - self.last_pick.get((s, int(box)), -1e9) < 4.5:
                return "这个箱子刚捡过"
            return ""
        if kind == "use":
            it = j.get("item")
            if it not in SELF_KINDS:
                return "不能用 use 发这个道具"
            # 瞬移、v2.14 后悔药 / 子弹头 / 滑索另要他在比赛中、没冲线（规格14 §8.3）；后悔药的 q、滑索的终点另查（v214_check_use）
            racing = self.players[s]["finish_ms"] < 0 and not (rec is not None and rec["flags"] & F_FINISHED)
            race_ok = racing or it not in RACE_USE
            t = now()
            why = ""
            if self.held_by.get(s) == it and race_ok:
                why = self.v214_check_use(s, j, rec, t)
                if not why:
                    return ""
            elif race_ok and self.v214_grace_has(s, it, t):
                # v2.14：被偷 / 被换成哑炮以后 grace 秒内用了原道具（他是在收到之前就用掉了）：照收（规格14 §8.1“账本”，“正常核对”）
                why = self.v214_check_use(s, j, rec, t)
                if not why:
                    return "grace"
            elif race_ok and self.v214_prank_race_ok(s, it, t):
                # v2.14 恶作剧的竞态（规格14 §8 定稿第 1 条）：账本是真道具、他用了哑炮（恶作剧前发的 pick 后到），或账本是 dud、他用了真道具：
                # 4 秒内照收一次（宽限优先，在上面），照常核对
                why = self.v214_check_use(s, j, rec, t)
                if not why:
                    return "prank_race"
            bf = self.backfilled.get(s)
            if bf and bf[0] == it and t - bf[1] <= 2.0:
                del self.backfilled[s]          # 效果位先到、已经补记过这次 use：补记后 2 秒内晚到的 use 照收
                return ""
            if why:
                return why
            if self.held_by.get(s) != it:
                return "手里没有这个道具"
            return "已经冲线"
        if kind in EVENT_KINDS:
            # 放在地上的 / 打人的 / 范围的 / 沿赛道跑的：手里确实是它；p 有限、离他最新车辆记录水平 < 15 米；要方向的 d 有限、水平 ≥ 0.1；
            # 沿赛道跑的另要 0 ≤ s < 1e6、|lat| ≤ 30、seed 是整数。v2.14：被偷 / 被换掉以后 grace 秒内发来的原道具照收（规格14 §8.1），
            # 恶作剧的竞态（§8 定稿第 1 条：4 秒内账本是 dud、他用了真道具）也照收
            if self.held_by.get(s) != kind and not self.v214_grace_has(s, kind, now()) and not self.v214_prank_race_ok(s, kind, now()):
                return "手里没有这个道具"
            p = vec3(j.get("p"))
            if p is None:
                return "位置不对"
            lim = 15.0
            if ITEM_CLS.get(kind) == "drop":
                lim = max(lim, ip(kind, "back", 0.0) + 5.0)     # v2.14：牛群往后 back 25 米放（§8.2 42）：drop 按 max(15, back + 5) 米（同 UE）
            if rec is None or hdist(p, rec["pos"]) >= lim:
                return "离车太远"
            if kind in DIR_KINDS:
                d = vec3(j.get("d"))
                if d is None or math.hypot(d[0], d[1]) < 0.1:
                    return "方向不对"
            if kind in TRACK_KINDS:
                sv, lv, sd = j.get("s"), j.get("lat"), j.get("seed")
                if not (isinstance(sv, (int, float)) and not isinstance(sv, bool) and math.isfinite(sv) and 0 <= sv < 1e6):
                    return "赛道位置不对"
                if not (isinstance(lv, (int, float)) and not isinstance(lv, bool) and math.isfinite(lv) and abs(lv) <= 30):
                    return "横向位置不对"
                if not (isinstance(sd, int) and not isinstance(sd, bool) or (isinstance(sd, float) and math.isfinite(sd) and sd == int(sd))):
                    return "种子不对"
            return self.v214_check_fields(kind, j)     # v2.14 新字段（规格14 §8.3）：side / v / seed
        # hit：这个油渍 / 雷 / 假道具箱 / 路障墙（v2.14 哨戒炮）本局确实放下过，吃它的人离它不远
        h = self.hazards.get((int(j.get("owner", -1)), int(j.get("target", 0))))
        if h is None:
            return "没有这个道具"
        if rec is None or hdist(h[1], rec["pos"]) >= 20.0:
            return "离道具太远"
        return ""

    def item_from(self, s, j, payload):
        """槽 s 的道具事件（已去重、本局）：核对通过就处理 / 转发 / 发道具，核对不过丢掉并记违规"""
        kind = str(j.get("kind", ""))
        why = self.item_check(s, j)
        if why == "skip":
            return False
        if why == "regive":
            g = self.last_give[s][0]
            self.log("regive", to=s, box=g.get("box"), item=g.get("item"), id=g.get("id"))
            if s == 0:
                self.on_item_rx(g, 0)
            else:
                p = self.players[s]
                gb = jbytes(g)
                self.items.schedule(lambda: self.send_to(p, T["ITEM"], gb))
            return True
        if why and why not in ("grace", "prank_race"):  # "grace" = v2.14 宽限里收下的原道具（规格14 §8.1），"prank_race" = 恶作剧的竞态（§8 定稿第 1 条），照收
            self.log("item_bad", slot=s, kind=kind, why=why, id=j.get("id"))
            self.violation(s, 4, "道具异常")
            return False
        self.log("item_ok", slot=s, kind=kind, id=j.get("id"))
        t = now()
        if kind == "pick":
            box = int(j["box"])
            n = len(self.players)
            r = max(1, min(n, int(self.players[s].get("rank", 1) or 1)))
            # 照常抽：被偷 / 被换的人的宽限不改发的东西（同 Godot：房主只在偷 / 换那一刻改账本；在那之前发的 pick 的 give 由他本机 v214_give_filter 处理）
            item = self.draw_item(r, n)
            if self.held_by.get(s):
                self.log("reroll", slot=s, old=self.held_by[s], box=box)     # 账本里的作废（give 丢了），换箱子 / 超过 6 秒重抽
            self.held_by[s] = item
            self.last_pick[(s, box)] = t
            g = self.items.make(0, self.room["race"], "give", to=s, box=box, item=item)
            self.items.first_time(g)
            self.last_give[s] = (g, t)
            self.log("give_tx", to=s, box=box, item=item)
            if s == 0:
                self.on_item_rx(g, 0)
            else:
                p = self.players[s]
                gb = jbytes(g)
                self.items.schedule(lambda: self.send_to(p, T["ITEM"], gb))
            return True
        if kind in SPECIAL_KINDS:
            self.v214_special(s, j, payload, t)        # v2.14 reflect / det（规格14 §8.3）：通过的代发 / 转发，不过的丢掉 +4
            return True
        if kind == "use":
            if why == "grace":
                self.v214_grace_take(s, str(j["item"]), t)    # 宽限里收下的原道具：消掉那条宽限，账本不动（恶作剧的哑炮一起清）
            elif why == "prank_race":
                self.v214_prank_race_take(s, str(j["item"]), t)   # 恶作剧的竞态：账本改成用掉了（清空），这次窗口用掉，不记分
            else:
                self.held_by[s] = ""
            self.uses.setdefault(s, {})[j["item"]] = t
            self.relax_user(s, str(j["item"]), t)
            self.v214_on_use_ok(s, str(j["item"]), t)
            # v2.13：核对通过的 use 也转发给使用者以外的所有人（瞬移 / 弹簧 / 牵引光束要画；客户端按它开放宽窗口）
            self.items.schedule(lambda: self.send_clients(T["ITEM"], payload, skip_slot=s))
            if s != 0:
                self.on_item_rx(j, 0)
            return True
        if kind in TARGET_KINDS:
            # 打人的：按房主的实时名次填 to，发给所有客户端（含使用者：他用它画飞向谁），房主本机也按它处理
            self.v214_take(s, kind, t)
            if kind in ("steal", "prank"):
                return self.v214_targeted(s, j, t)    # v2.14 顺手牵羊 / 恶作剧：房主当场处理（账本、转发含本机、给道具，规格14 §8.1）
            to = self.item_targets(s, ITEM_DEF.get(kind, {}).get("target", ""))
            j2 = dict(j, to=to)
            b2 = jbytes(j2)
            self.relax_victims(kind, to, t)
            self.log("item_to", slot=s, kind=kind, to=to)
            self.items.schedule(lambda: self.send_clients(T["ITEM"], b2))
            self.on_item_rx(j2, 0)
            self.v214_after_targeted(s, int(j.get("id", 0)), kind, to, t)   # v2.14：转发记录（反弹 / 引爆核对）、使用者的放宽（鱼叉）
            return True
        if kind != "hit":
            self.v214_take(s, kind, t)                 # v2.14：账本里是它就清掉，不是它 = 宽限里收下的原道具（消掉那条宽限）
            self.relax_user(s, kind, t)
            if kind in HIT_KINDS:
                self.hazards[(s, int(j.get("id", 0)))] = (kind, vec3(j["p"]))
        # 放在地上的 / 范围的 / 沿赛道跑的 / hit：转发给除发送者以外的所有客户端（每个人按自己的 Ks 签，重发 5 次）
        self.items.schedule(lambda: self.send_clients(T["ITEM"], payload, skip_slot=s))
        if s != 0:
            self.on_item_rx(j, 0)
        return True

    def fx_backfill(self, s, rec, t):
        """车辆记录带某个道具的效果位（氮气 / 护盾 / 超级氮气·牵引 / 无敌星 / 幽灵），而账本里他正拿着这个道具 → 他的 use 全丢了，
        补记一次 use（放宽窗口一起开），不算违规。随机效果放宽覆盖的效果位来自效果本身，先去掉"""
        have = self.held_by.get(s, "")
        bit = (1 << int(ITEM_DEF[have]["bit"])) if have in ITEM_DEF and "bit" in ITEM_DEF[have] else 0
        fx = rec["fx"] & ~self.relax_for(s, t).get("fx", 0)     # 随机效果放宽覆盖的效果位（氮气雨、火箭的火焰、全员护盾）不能拿来补记
        if bit and (fx & bit):
            self.held_by[s] = ""
            self.uses.setdefault(s, {})[have] = t
            self.backfilled[s] = (have, t)
            self.relax_user(s, have, t)
            self.log("use_backfill", slot=s, item=have)
        # v2.14：被偷 / 被换掉的人在宽限里用了原道具、use 全丢了：按宽限补记（不算可疑，规格14 §8.1“账本”）；子弹头的 bit5 由上面按账本补记
        self.v214_infer_from_grace(s, fx, t)

    def discover_ok(self, addr, t):
        """回 DISCOVER 限速：同一个来源 0.5 秒一次，总共每秒最多 16 个（伪造源地址的 DISCOVER 会让房主往不存在的地址发包）"""
        self.disc_tokens = min(16.0, self.disc_tokens + max(0.0, t - self.disc_last) * 16.0)
        self.disc_last = t
        if self.disc_tokens < 1.0 or t - self.disc_t.get(addr, -10.0) < 0.5:
            return False
        self.disc_tokens -= 1.0
        if len(self.disc_t) > 256:
            self.disc_t.clear()
        self.disc_t[addr] = t
        return True

    def host_own_item(self, j):
        """房主自己的道具事件：走同一套核对；pick / use 不发出去"""
        self.items.first_time(j)
        self.item_from(0, j, jbytes(j))

    # ================================================================ v2.14 房主（规格14 §8.1、§8.3、§8.7 98；同 UE FApexNetV214）
    # 顺手牵羊 / 恶作剧的账本和宽限（§8.10 第 1 条：绝不能让正常玩家被记“道具异常”）、反弹镜的核对和代发、粘弹引爆的核对、
    # 新字段、后悔药 / 滑索的 use 核对、活体道具箱（give box −3 + 内部效果 box_tag）
    def v214_host_reset(self):
        self.v_graces = []             # 宽限：[{slot, item, until, prank}]（受害者 grace 秒内发来的原道具照收）
        self.v_prank_at = {}           # 槽 -> 最近一次被恶作剧的时刻（房主时钟）：恶作剧的竞态窗口（v214_prank_race_ok，规格14 §8 定稿第 1 条）
        self.v_refl_use = {}           # 槽 -> 最近一次合法 use reflector 的时刻
        self.v_refl_spent = {}         # 槽 -> 这次 use 已经反弹过
        self.v_fwd = []                # 房主转发过的指定目标事件：[{frm, id, kind, to, t, refl_by, det}]
        self.v_rec_hist = {}           # 槽 -> [(收到时刻, 位置)]：最近 6 秒的车辆记录（后悔药的 q 核对）

    def v214_box_reset(self):
        self.v_box = dict(on=False, target=-1, start=0.0, end=0.0, next=0.0, defuse=0.0, last_tag={}, tag_r=6.0, dy=3.0, check_s=0.1, cd_s=3.0)

    def v214_hist_add(self, s, rec, t):
        h = self.v_rec_hist.setdefault(s, [])
        if h and t - h[-1][0] < 1.0 / 30:
            return
        h.append((t, list(rec["pos"])))
        while h and t - h[0][0] > 6.0:
            h.pop(0)

    def v214_give_t(self, s):
        """最近一次发给他的 give 的时刻（hold_s 用；没有 = 很久以前）"""
        lg = self.last_give.get(s)
        return lg[1] if lg else -1e9

    def v214_clear_regive(self, s):
        """清掉“上次发的 give”：他再来捡同一个箱子也不会重发旧道具（时刻留着）"""
        lg = self.last_give.get(s)
        if lg:
            self.last_give[s] = (dict(lg[0], box=-1, id=0), lg[1])

    def v214_grace_add(self, s, item, until, prank):
        if not item:
            return
        t = now()
        self.v_graces = [g for g in self.v_graces if g["until"] >= t - 1.0]
        self.v_graces.append(dict(slot=s, item=item, until=until, prank=prank))

    def v214_grace_has(self, s, item, t):
        return any(g["slot"] == s and g["item"] == item and t <= g["until"] for g in self.v_graces)

    def v214_grace_take(self, s, item, t):
        """宽限里收下了原道具：消掉这条；恶作剧的受害者账本里那个哑炮也一起清掉（他手里的原道具已经用掉了，本机不会再有哑炮）"""
        g = next((g for g in self.v_graces if g["slot"] == s and g["item"] == item and t <= g["until"]), None)
        if g is None:
            return False
        self.v_graces.remove(g)
        if g["prank"] and self.held_by.get(s) == "dud":
            self.held_by[s] = ""
        self.log("item_grace_take", slot=s, item=item, prank=g["prank"])
        return True

    def v214_prank_race_ok(self, s, item, t):
        """恶作剧的竞态（规格14 §8 定稿第 1 条：绝不能让正常玩家被记“道具异常”）：恶作剧之前发出的 pick 在恶作剧之后才到房主时，
        账本是真道具、他本机是哑炮（他把那个 give 换成了哑炮），或反过来账本是 dud、他用了真道具：恶作剧后 PRANK_RACE_S 秒内照收一次（同 UE PrankRaceOk）"""
        if t - self.v_prank_at.get(s, -100.0) > PRANK_RACE_S or not item:
            return False
        held = self.held_by.get(s, "")
        return (item == "dud" and held not in ("", "dud")) or (held == "dud" and item != "dud")

    def v214_prank_race_take(self, s, item, t):
        """恶作剧的竞态照收：账本改成用掉了（清空），这次窗口用掉，不记分（同 UE PrankRaceTake）"""
        self.log("use_prank_race", slot=s, item=item, held=self.held_by.get(s, ""), after=round(t - self.v_prank_at.get(s, -100.0), 2))
        self.held_by[s] = ""
        self.v_prank_at[s] = -100.0

    def v214_take(self, s, kind, t):
        """事件通过核对后：账本里是它就清掉；不是它 = 宽限里收下的原道具（消掉那条宽限，账本不动），
        或恶作剧的竞态（账本是 dud、他用了真道具：账本改成用掉了，同 UE）"""
        if self.held_by.get(s) == kind:
            self.held_by[s] = ""
        elif not self.v214_grace_take(s, kind, t) and self.v214_prank_race_ok(s, kind, t):
            self.v214_prank_race_take(s, kind, t)

    def v214_infer_from_grace(self, s, fx, t):
        """被偷 / 被换掉的人在宽限里用了原道具、use 全丢了，车辆记录先带上了效果位：按宽限补记（同 v2.13 的补记，之后 2 秒内晚到的 use 照收）"""
        if not self.v_graces:
            return
        for bit, it in GRACE_BITS:
            if not (fx & bit) or not self.v214_grace_has(s, it, t):
                continue
            self.v214_grace_take(s, it, t)
            self.uses.setdefault(s, {})[it] = t
            self.backfilled[s] = (it, t)
            self.relax_user(s, it, t)
            self.log("use_grace_inferred", slot=s, item=it)

    @staticmethod
    def v214_num(v):
        return isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v)

    def v214_check_fields(self, kind, j):
        """新字段（规格14 §8.3）：glove / fan 的 side 只能是 −1 或 1；boomerang 的 v 有限且 0 ≤ v < 200；cows 的 seed 是整数（|seed| < 2^31 − 1，同 UE）"""
        if kind in ("glove", "fan"):
            sd = j.get("side")
            if not (self.v214_num(sd) and sd in (1, -1)):
                return "side 不对"
        if kind == "boomerang":
            v = j.get("v")
            if not (self.v214_num(v) and 0 <= v < 200):
                return "v 不对"
        if kind == "cows":
            sd = j.get("seed")
            if not (self.v214_num(sd) and sd == int(sd) and abs(sd) < 2147483647):
                return "种子不对"
        return ""

    def v214_check_use(self, s, j, rec, t):
        """use 的另查（规格14 §8.3）：后悔药 p / q 有限、p 离他最新记录 < 15 米（+ 0.15 秒的车速余量，同 UE）、q 离房主存的他 0.4–5.5 秒前
        某一条记录 < host_tol；滑索 |q − p| ≤ max_m + 5、读得到门表时 q 离他下一个门中心水平 ≥ stop_m − 5。返回不合格的原因（"" = 过）"""
        it = j.get("item")
        if it == "undo":
            p, q = vec3(j.get("p")), vec3(j.get("q"))
            if p is None or q is None:
                return "undo p/q"
            if rec is not None and hdist(p, rec["pos"]) >= 15.0 + math.hypot(rec["vel"][0], rec["vel"][1]) * 0.15:
                return "undo p far"
            tol = ip("undo", "host_tol", 25.0)
            if not any(0.4 <= t - th <= 5.5 and dist3(q, ph) < tol for th, ph in self.v_rec_hist.get(s, [])):
                return "undo q"
        elif it == "zipline":
            p, q = vec3(j.get("p")), vec3(j.get("q"))
            if p is None or q is None:
                return "zipline p/q"
            if dist3(p, q) > ip("zipline", "max_m", 220.0) + 5.0:
                return "zipline too long"
            g = next_gate_p(self.room["map"], float(rec["dist"])) if rec is not None else None
            if g is not None and hdist(q, g) < ip("zipline", "stop_m", 25.0) - 5.0:
                return "zipline gate"
        return ""

    def v214_on_use_ok(self, s, it, t):
        if it == "reflector":
            # 同一个效果还在时又用了一面：时长重新算，仍只反弹一次（规格14 §8.1“叠加”）
            self.v_refl_use[s] = t
            self.v_refl_spent[s] = False

    def v214_reject(self, s, what):
        self.log("item_bad", slot=s, kind="v214", why=what)
        self.violation(s, 4, "道具异常")

    def v214_add_fwd(self, frm, eid, kind, to, t):
        self.v_fwd = [f for f in self.v_fwd if t - f["t"] <= 12.0]
        self.v_fwd.append(dict(frm=frm, id=int(eid), kind=kind, to=list(to), t=t, refl_by=set(), det=False))

    def v214_send_give(self, s, box, item, t, fixed=False):
        p = self.players.get(s)
        if not p:
            return
        self.held_by[s] = item
        g = self.items.make(0, self.room["race"], "give", to=s, box=box, item=item)
        self.items.first_time(g)
        self.last_give[s] = (g, t)
        self.log("give_tx", to=s, box=box, item=item, fixed=fixed)
        if s == 0:
            self.on_item_rx(g, 0)
        else:
            gb = jbytes(g)
            self.items.schedule(lambda p=p, gb=gb: self.send_to(p, T["ITEM"], gb))

    def v214_host_give(self, s, box, t):
        """按名次照常抽、记账、发 give（活体道具箱 box −3；同 Godot NetItems214.give：宽限不改发的东西）"""
        p = self.players.get(s)
        if not p:
            return
        n = len(self.players)
        r = max(1, min(n, int(p.get("rank", 1) or 1)))
        item = self.draw_item(r, n)
        if box >= 0:
            self.last_pick[(s, box)] = t
        self.v214_send_give(s, box, item, t)

    def v214_targeted(self, s, j, t):
        """顺手牵羊 / 恶作剧（规格14 §8.2 44 / 45）：房主当场处理，转发给所有客户端（含使用者）、本机也按它处理。返回 True"""
        kind = j["kind"]
        if kind == "steal":
            # 找 ahead_item；找到 → 账本里把那件拿走记给使用者，转发 {…, to:[他], item}，再给使用者发 give（box −2）；没找到 → to:[]、落空
            to = self.item_targets(s, "ahead_item")
            item = ""
            if to:
                v = to[0]
                item = self.held_by.get(v, "")
                self.held_by[v] = ""
                self.v214_clear_regive(v)
                self.v214_grace_add(v, item, t + ip("steal", "grace", 3.0), False)
            j2 = dict(j, to=to)
            j2.pop("item", None)
            if item:
                j2["item"] = item
            self.log("item_to", slot=s, kind=kind, to=to, got=item)
            b2 = jbytes(j2)
            self.items.schedule(lambda: self.send_clients(T["ITEM"], b2))
            self.on_item_rx(j2, 0)
            if item:
                self.v214_send_give(s, -2, item, t, fixed=True)   # 偷来的原样发给使用者（同 Godot host_take：使用者自己在恶作剧宽限里也不换）
            return True
        # 恶作剧：to = ahead_all 里拿着道具（不是 dud）、而且是 hold_s 秒以前发的那些人；账本换成 dud（记下原来的，宽限用）
        hold, grace = ip("prank", "hold_s", 1.5), ip("prank", "grace", 3.0)
        to = []
        for v in self.item_targets(s, "ahead_all"):
            h = self.held_by.get(v, "")
            if not h or h == "dud" or t - self.v214_give_t(v) < hold:
                continue
            self.v214_grace_add(v, h, t + grace, True)
            self.v_prank_at[v] = t                     # 恶作剧的竞态窗口（v214_prank_race_ok）
            self.log("item_prank", slot=v, item=h)
            self.held_by[v] = "dud"
            self.v214_clear_regive(v)
            to.append(v)
        j2 = dict(j, to=to)
        j2.pop("item", None)
        self.log("item_to", slot=s, kind=kind, to=to)
        b2 = jbytes(j2)
        self.items.schedule(lambda: self.send_clients(T["ITEM"], b2))
        self.on_item_rx(j2, 0)
        return True

    def v214_after_targeted(self, s, eid, kind, to, t):
        """别的指定目标事件转发以后：记下转发记录（反弹 / 引爆核对），给使用者开放宽（鱼叉的弹射，§8.3“打人分支也要给使用者开 relax”）"""
        self.v214_add_fwd(s, eid, kind, to, t)
        self.relax_user(s, kind, t)

    def v214_special(self, s, j, payload, t):
        """det（粘弹引爆）/ reflect（反弹镜反弹）的核对（规格14 §8.3）：不过的丢掉 +4"""
        kind = j.get("kind")
        ref = j.get("ref")
        ref = int(ref) if self.v214_num(ref) and 0 <= ref <= 4294967295 else None
        if kind == "det":
            # 发的人就是那颗粘弹的 slot；ref 是 fuse + det_late（7.5）秒内转发过、to 不为空、还没引爆过的 sticky → 转发给除发送者以外的所有人
            win = ip("sticky", "fuse", 6.0) + ip("sticky", "det_late", 1.5)
            f = next((x for x in self.v_fwd if x["frm"] == s and x["id"] == ref and x["kind"] == "sticky"), None) if ref is not None else None
            if not f or not f["to"] or f["det"] or t - f["t"] > win:
                self.v214_reject(s, "det ref=%s (%s)" % (ref, "no sticky" if not f else ("empty to" if not f["to"] else ("already" if f["det"] else "late"))))
                return
            f["det"] = True
            self.log("item_fwd_det", slot=s, ref=ref, after=round(t - f["t"], 2))
            self.items.schedule(lambda: self.send_clients(T["ITEM"], payload, skip_slot=s))
            if s != 0:
                self.on_item_rx(j, 0)
            return
        # reflect：发的人 reflector 的合法 use 在 dur + 1 秒内、这次 use 还没反弹过；ref + from 是 ref_window 秒内转发过、to 里有他、能反弹、还没被他反弹过的事件
        dur, rw = ip("reflector", "dur", 10.0) + 1.0, ip("reflector", "ref_window", 4.0)
        mirror = 0 <= s < MAX_PLAYERS and t - self.v_refl_use.get(s, -100.0) <= dur and not self.v_refl_spent.get(s, False)
        frm = int(j["from"]) if self.v214_num(j.get("from")) else -1
        item = str(j.get("item", "") or "")
        f = next((x for x in self.v_fwd if x["frm"] == frm and x["id"] == ref and s in x["to"] and s not in x["refl_by"]), None) \
            if ref is not None else None
        if not mirror or not f or t - f["t"] > rw or f["kind"] not in REFLECTABLE or (item and item != f["kind"]):
            self.v214_reject(s, "reflect ref=%s from=%d item=%s (%s)" % (ref, frm, item, "no mirror" if not mirror else ("no event" if not f else "late / kind")))
            return
        self.v_refl_spent[s] = True
        f["refl_by"].add(s)
        kind2, orig = f["kind"], f["frm"]
        # 代发（§8.2 32）：{race, slot: 反弹的人, id: reflect 的 id, kind: 原 kind, p: 反弹的人最新记录位置, d: 指向原使用者, to: [原使用者], refl: 1}
        mine = (self.players.get(s) or {}).get("car_rec")
        p = list(mine["pos"]) if mine else (vec3(j.get("p")) or [0.0, 0.0, 0.0])
        orec = (self.players.get(orig) or {}).get("car_rec")
        dx, dy = (orec["pos"][0] - p[0], orec["pos"][1] - p[1]) if orec else (0.0, 0.0)
        dn = math.hypot(dx, dy)
        d = [dx / dn, dy / dn, 0.0] if dn * dn > 0.01 else (vec3(j.get("d")) or [1.0, 0.0, 0.0])
        to = [orig] if self.in_race(orig) else []           # 原使用者已冲线 / 掉线：to 为空，道具飞回去以后落空炸掉
        nj = dict(race=self.room["race"], slot=s, id=int(j.get("id", 0)), kind=kind2, p=[round(v, 3) for v in p], d=[round(v, 4) for v in d],
                  to=to, refl=1)
        self.items.first_time(nj)
        self.relax_victims(kind2, to, t)                    # 时光弹的 victim_relax 照常给新的 to 开
        self.relax_user(s, kind2, t)                        # 反弹的人成了这件的使用者（鱼叉的弹射）
        self.v214_add_fwd(s, nj["id"], kind2, to, t)        # 镜子对镜子：对方也能再弹回来（每面镜子一次）
        self.log("item_reflect", slot=s, item=kind2, to=to, ref=ref, id=nj["id"])
        b2 = jbytes(nj)
        self.items.schedule(lambda: self.send_clients(T["ITEM"], b2))
        self.on_item_rx(nj, 0)

    def v214_chaos_fire(self, j, e, act):
        """新效果生效前，上一个全部结束：活体道具箱在新效果生效时停查；box_leader 开查（规格14 §8.7 98）"""
        if self.v_box["on"]:
            self.v_box["defuse"] = act
        if e.get("id") != "box_leader" or not j.get("to"):
            return
        p = e.get("p", {})
        self.v214_box_reset()
        self.v_box.update(on=True, target=int(j["to"][0]), start=act, end=act + float(j.get("dur", e.get("dur", 20))), next=act,
                          tag_r=float(p.get("tag_r", 6)), dy=float(p.get("dy", 3)), check_s=max(0.02, float(p.get("check_s", 0.1))),
                          cd_s=float(p.get("cd_s", 3)))

    def v214_box_tick(self, t):
        """活体道具箱（房主）：每 check_s 秒用最新车辆记录查，别的在赛、没冲线、不是幽灵（第 1 字节 bit0、第 59 字节 bit5）、账本里手是空的、
        离他上次摸到 ≥ cd_s 秒的人离目标水平 < tag_r、高差 < dy → 按名次照常抽一个道具发 give（box −3），再发内部效果 box_tag（to = [目标]，from = 他）"""
        b = self.v_box
        if not b["on"] or t < b["start"]:
            return
        if self.room["phase"] != "race" or not self.room.get("items") or (b["defuse"] > 0 and t >= b["defuse"]) or t >= b["end"]:
            b["on"] = False
            return
        if not self.in_race(b["target"]):
            self.log("box_leader_end", target=b["target"])      # 目标冲线 / 掉线：效果结束（房主不再查）
            b["on"] = False
            return
        if t < b["next"]:
            return
        b["next"] = t + b["check_s"]
        tc = self.players[b["target"]]["car_rec"]
        if not tc:
            return
        tagged = []
        for s, p in sorted(self.players.items()):
            if s == b["target"] or not 0 <= s < MAX_PLAYERS or not self.in_race(s):
                continue
            r = p["car_rec"]
            if not r or r["flags"] & F_GHOST or r.get("fx", 0) & 32:
                continue
            if self.held_by.get(s) or t - b["last_tag"].get(s, -100.0) < b["cd_s"]:
                continue
            if hdist(r["pos"], tc["pos"]) >= b["tag_r"] or abs(r["pos"][2] - tc["pos"][2]) >= b["dy"]:
                continue
            tagged.append(s)
        for s in tagged:
            b["last_tag"][s] = t
            self.v214_host_give(s, -3, t)
            self.send_internal("box_tag", [b["target"]], {"from": s, "dur": 0}, t)
            self.log("box_leader_tag", target=b["target"], by=s)

    def handle(self, ptype, pl, mac, signed, addr):
        t = now()
        if ptype == T["DISCOVER"]:
            if self.discover_ok(addr, t):
                self.send(addr, jpack(T["ROOM"], self.summary()))
            return
        if ptype == T["ROOM"]:
            return
        if ptype == T["JOIN"]:
            if not mac_ok(K0, signed, mac):
                self.note_mac_bad(ptype, addr)
                return
            try:
                j = json.loads(pl.decode("utf-8"))
            except ValueError:
                return
            self.on_join(j, addr, t)
            return
        p = self.by_addr(addr)
        if p is None and ptype in (T["PLAYER"], T["LEAVE"]):
            try:
                tok = int(json.loads(pl.decode("utf-8")).get("token", 0))
            except (ValueError, AttributeError, TypeError):
                tok = 0
            p = next((x for x in self.players.values() if x["slot"] != 0 and x["token"] == tok), None)
        if p is None:
            return                      # 不认识的发送方（比如已经离开的人多发的 LEAVE）：没有会话 key，直接丢
        if not mac_ok(p["key"], signed, mac):
            self.note_mac_bad(ptype, addr)
            return
        p["heard"] = t
        if ptype == T["PLAYER"]:
            p["addr"] = addr
            try:
                j = json.loads(pl.decode("utf-8"))
            except ValueError:
                return
            if isinstance(j, dict):
                self.on_player(p, j)
        elif ptype == T["CAR"] and len(pl) >= 60:
            rec = car_unpack(pl[:60])
            if rec is None:
                self.log("rec_bad", slot=p["slot"])          # 数值检查不过：整条丢掉
                return
            rec["slot"] = p["slot"]
            old = p["car_rec"]
            if old is not None and not seq_newer(rec["seq"], old["seq"]):
                return
            p["car_rec"], p["car_t"] = rec, t
            self.on_car(rec)
            s = p["slot"]
            self.v214_hist_add(s, rec, t)                # v2.14：后悔药的 q 要对得上他 0.4–5.5 秒前到过的地方（规格14 §8.3）
            self.fx_backfill(s, rec, t)
            self.chaos_verify(s, rec, old, t)
            for why, pts in self.ac.check(s, rec, t, top_ms(p["car"]), self.trk[0], self.racing(), self.others(s), self.uses.get(s, {}),
                                          relax=self.relax_for(s, t)):
                self.violation(s, pts, why)
                if s not in self.players:
                    break
        elif ptype == T["ITEM"]:
            try:
                j = json.loads(pl.decode("utf-8"))
            except ValueError:
                return
            if not isinstance(j, dict) or int(j.get("race", -1)) != self.room["race"] or not self.items.first_time(j):
                return
            self.item_from(p["slot"], j, pl)
        elif ptype == T["PING"] and len(pl) >= 4:
            self.send_to(p, T["PONG"], pl[:4] + struct.pack("<I", ms_clock()))
        elif ptype == T["LEAVE"]:
            self.log("leave", slot=p["slot"])
            self.players.pop(p["slot"], None)
            self.scores.drop(p["slot"])
            self.touch()

    def on_join(self, j, addr, t):
        tok = int(j.get("token", 0))
        cn = j.get("cn")
        for p in self.players.values():
            if p["slot"] != 0 and p["token"] == tok:
                if p.get("cn") != cn:
                    self.log("join_cn_mismatch", slot=p["slot"])     # 只对上 token 的不认（别人照抄不走他的槽）
                    return
                p["addr"], p["heard"] = addr, t
                self.send(addr, jpack(T["JOIN_RESULT"], dict(ok=True, slot=p["slot"], token=tok, hn=p["hn"], room=self.room["room"]), K0))
                self.log("join_dup", slot=p["slot"])
                return
        why = None
        cn = j.get("cn")
        if not isinstance(cn, str) or not (0 < len(cn) <= 64):
            return                      # v1 客户端 / 坏包：没有 cn 算不出会话 key
        if j.get("c") != CONTENT:
            why = "version"
        elif self.room["phase"] not in ("lobby", "free"):
            why = "racing"
        elif len(self.players) >= MAX_PLAYERS:
            why = "full"
        if why:
            self.send(addr, jpack(T["JOIN_RESULT"], dict(ok=False, reason=why, token=tok), K0))
            self.log("reject", why=why)
            return
        s = next(i for i in range(1, MAX_PLAYERS) if i not in self.players)
        hn = rand_hex64()
        self.players[s] = dict(slot=s, token=tok, name=str(j.get("name", "?"))[:16], car=j.get("car", "HeroCar"), paint=j.get("paint", 0),
                               plat=j.get("plat", ""), ready=False, loaded="", ping=0, finish_ms=-1, best_ms=-1, drift=0, rank=0,
                               dnf=False, flag=0, addr=addr, heard=t, car_rec=None, car_t=0.0, cn=cn, hn=hn,
                               key=session_key(self.room["room"], cn, hn))
        self.send(addr, jpack(T["JOIN_RESULT"], dict(ok=True, slot=s, token=tok, hn=hn, room=self.room["room"]), K0))
        self.log("join", slot=s, name=self.players[s]["name"], plat=self.players[s]["plat"], addr="%s:%d" % addr)
        self.touch()

    def on_player(self, p, j):
        if j.get("tamper"):
            self.kick(p["slot"], "反作弊：客户端被修改（%s）" % str(j.get("tamper"))[:24], anti=True)
            return
        p["ping"] = j.get("ping", p["ping"])
        ch = False
        for k in ("name", "car", "paint", "ready"):
            if k in j and j[k] != p[k]:
                p[k] = j[k]
                ch = True
        if j.get("race") == self.room["race"] and self.room["phase"] != "lobby":
            if j.get("loaded", "") != p["loaded"]:
                p["loaded"] = j.get("loaded", "")
                ch = True
                self.log("loaded", slot=p["slot"], map=p["loaded"])
            if self.room["phase"] == "race":
                fin = int(j.get("finish_ms", p["finish_ms"]))
                if fin >= 0 > p["finish_ms"] and self.trk[0] > 0:
                    # 成绩（规格14 §1.12）：完成时间 < 圈数 × L_min ÷ (极速 × 1.12)（物理上不可能），或冲线前 3 秒内最大进度
                    # < 圈数 × L_route − 300 米 → 不认，直接踢
                    if finish_bad(fin, top_ms(p["car"]), self.trk[0], self.trk[1], self.laps, self.ac.recent_dist(p["slot"], now())):
                        self.kick(p["slot"], "反作弊：成绩不可能", anti=True)
                        return
                for k in ("finish_ms", "best_ms", "drift"):
                    if j.get(k, p[k]) != p[k]:
                        p[k] = j[k]
                        ch = True
                        if k == "finish_ms":
                            self.log("remote_finish", slot=p["slot"], ms=p["finish_ms"])
        if ch:
            self.touch()


# ---------------------------------------------------------------- 客户端
class Client(Peer):
    def __init__(self, args):
        super().__init__(args)
        bound = 0
        for p in range(CLIENT_PORT, CLIENT_PORT + NUM_PORTS) if not args.relay else ():
            try:
                self.sock.bind(("0.0.0.0", p))
                bound = p
                break
            except OSError:
                continue
        if not bound and not args.relay:
            self.sock.bind(("0.0.0.0", 0))
            bound = self.sock.getsockname()[1]
        self.port = bound
        self.token = random.randint(1, 2 ** 31 - 1)
        self.cn = rand_hex64()
        self.slot = -1
        self.host = None
        self.room_id = 0
        self.hn = ""
        self.key = None
        self.rooms = {}        # room id -> {addr, seen, ...}
        self.room = {}
        self.race = 0
        self.loaded = ""
        self.ready = False
        self.finish = -1
        self.go = 0.0
        self.rtt = 0.0
        phase = args.phase if args.phase is not None else math.pi
        self.car = FakeCar(center=args.center, v=args.speed, phase=phase)
        self.phases = []
        self.cc = CarCheck()   # 对收到的每辆车（含房主）跑同样的车辆检查，只记日志
        self.cs = Scores()
        # 查房主（规格13 §4.2）：房主的车跑整套检查（含效果位、知道路线长时的进度和成绩），host_flag 到 20 自动离开（联网房间先 REPORT）。
        # 规格14：路线长从 ROOM_STATE 的 map 按 checkpoints.json 取（--track-len 给了就用它），收到 ROOM_STATE 时更新
        self.trk = track_lens(args, None)
        self.hw = HostWatch(self.cc, self.cs, self.trk[0], check_finish=not args.no_host_finish_check, log=self.log, min_len=self.trk[1])
        self.flagged = set()
        self.flags_seen = {}
        self.notice_rev = 0
        self.dropped = False
        recent = [x for x in args.recent.split(",") if x.strip()] if args.recent else []
        extra = [(ip.strip(), BASE_PORT) for ip in recent]
        if args.target != "auto" and not args.relay:
            ip, _, port = args.target.partition(":")
            extra.append((ip, int(port) if port else BASE_PORT))
        self.finder = None
        if not args.no_discover and not args.relay:
            if args.target != "auto":
                # 指定了地址：只往那里（和最近加入过的房主）发 DISCOVER
                self.finder = Finder(self, [], BASE_PORT, extra, use_nics=False)
                self.finder.bcast = list(extra)
            else:
                self.finder = Finder(self, [BASE_PORT + k for k in range(NUM_PORTS)], BASE_PORT, extra)
        self.log("client", port=bound, no_discover=bool(args.no_discover))

    def send_host(self, ptype, payload, bad=False):
        self.send(self.host, pack(ptype, payload, self.key, bad))

    def on_room(self, j, addr):
        rid = int(j.get("room", 0) or 0)
        if not rid:
            return
        r = self.rooms.get(rid)
        if r is None:
            if len(self.rooms) >= MAX_ROOMS:
                return                  # 列表有上限（有人伪造一堆 ROOM 也撑不爆）
            self.log("room", name=j.get("name"), addr="%s:%d" % addr, plat=j.get("plat"), phase=j.get("phase"), items=j.get("items"))
            r = self.rooms[rid] = dict(room=rid, addrs=set())
        if "addr" not in r or not addr[0].startswith("127."):
            r["addr"] = addr
        r["addrs"].add(addr)            # 同一个房间可能从几条路收到（127.0.0.1、局域网地址、虚拟网卡）
        r.update(seen=now(), name=j.get("name"), c=j.get("c"), phase=j.get("phase"))

    def pick_room(self):
        """auto：第一个能进的房间（同版本、lobby / free）；指定了 IP[:端口]：从这个地址收到过 ROOM 的房间，就用这个地址加入"""
        if self.a.target == "auto":
            for r in self.rooms.values():
                if r.get("c") == CONTENT and r.get("phase") in ("lobby", "free"):
                    return r, r["addr"]
            return None, None
        ip, _, port = self.a.target.partition(":")
        for r in self.rooms.values():
            for a in r["addrs"]:
                if a[0] == ip and (not port or a[1] == int(port)):
                    return r, a
        return None, None

    def relay_join(self):
        """联网房间：连中转，target 是 4 位房间号（或 auto：列表里第一个能进的、名字等于 --room 的），JOINED 后房主就是 (RELAY_IP, 0)"""
        self.relay_start()
        code = "" if self.a.target == "auto" else self.a.target.strip().upper()
        t0 = now()
        last_list = -9.0
        while not code:
            if now() - t0 > self.a.find_timeout:
                self.log("no_room")
                return False
            if now() - last_list >= 2.0:         # 列表界面每 2 秒刷新一次
                last_list = now()
                self.relay.send_json(R["LIST"], {})
            op, j = self.relay.wait((R["ROOMS"],), timeout=0.5)
            if op in ("LOST", "GONE"):
                self.log("relay_gone", why=op)
                return False
            if op != R["ROOMS"]:
                continue
            for r in j.get("rooms", []):
                if not isinstance(r, dict) or (self.a.room and r.get("name") != self.a.room):
                    continue
                if r.get("phase") in ("lobby", "free") and not r.get("lock") and int(r.get("players", 0)) < int(r.get("max", 8)):
                    code = str(r.get("code", ""))
                    self.log("relay_room", code=code, name=r.get("name"), host=r.get("host"), players=r.get("players"), map=r.get("map"),
                             chaos=r.get("chaos"))
                    break
        self.relay.send_json(R["JOIN"], {"code": code})
        op, j = self.relay.wait((R["JOINED"],))
        if op != R["JOINED"]:
            e = j.get("e", str(op)) if isinstance(j, dict) else str(op)
            self.log("relay_error", e=e, text=RELAY_ERR.get(e, e))
            return False
        self.log("relay_joined", code=j.get("code"), peer=j.get("peer"), host=j.get("host"), udp=self.relay.udp_port)
        self.host = (RELAY_IP, 0)
        self.room_id = 0               # 房间号从 JOIN_RESULT 拿（中转模式没有 ROOM 摘要）
        return True

    def relay_tick(self):
        """中转的控制消息：被移出 / 房间关了 / 连接没了 → 返回 False（结束）"""
        fr, self.relay.frames = self.relay.frames, []
        for op, j in fr:
            if op == R["CLOSED"]:
                self.log("relay_closed", why=j.get("why"))
                return False
            if op == R["ERROR"]:
                self.log("relay_error", e=j.get("e"), op=j.get("op"), text=RELAY_ERR.get(j.get("e"), j.get("e")))
            elif op in ("LOST", "GONE"):
                self.log("relay_gone", why=op)
                return False
        return True

    def run(self):
        t0 = now()
        last_join = last_player = last_ping = last_car = last_forge = 0.0
        last_heard = now()
        last_tick = now()
        seen_self = False
        join_t = 0.0
        tamper_sent = False
        left = False                       # 查房主到 20 已经离开（§4.2，LEAVE 已经发过）
        if self.a.relay:
            if not self.relay_join():
                self.log("quit", phases=self.phases, **self.relay_stats())
                self.relay_close()
                return
            join_t = last_heard = now()
        while True:
            t = now()
            dt, last_tick = t - last_tick, t
            self.cs.decay(dt)                  # host_flag（槽 0）待确认时也照常减（规格13 §4.2，同 UE）
            if self.relay is not None and not self.relay_tick():
                break
            for ptype, pl, mac, signed, addr in self.recv_all():
                if ptype == T["ROOM"]:
                    try:
                        self.on_room(json.loads(pl.decode("utf-8")), addr)
                    except ValueError:
                        pass
                    continue
                if not self.host or ptype == T["DISCOVER"]:
                    continue
                # 房主有多块网卡时 JOIN_RESULT 的源地址由它的路由决定，不一定是我们发 JOIN 的那个（LAN_PROTOCOL.md“加入”）：
                # 还没加入时端口对就看，token 和房间号都对上才认，并改用回包的地址
                moved = (addr != self.host and ptype == T["JOIN_RESULT"] and self.slot < 0 and self.relay is None
                         and isinstance(addr, tuple) and isinstance(self.host, tuple) and addr[1] == self.host[1])
                if addr != self.host and not moved:
                    continue
                if ptype == T["JOIN_RESULT"]:
                    if not mac_ok(K0, signed, mac):
                        self.note_mac_bad(ptype, addr)
                        continue
                    try:
                        j = json.loads(pl.decode("utf-8"))
                    except ValueError:
                        continue
                    if not isinstance(j, dict) or j.get("token") != self.token:
                        continue
                    if moved:
                        if not j.get("ok") or "room" not in j or j.get("room") != self.room_id:
                            continue
                        self.log("host_moved", old="%s:%d" % self.host, new="%s:%d" % addr)
                        self.host = addr
                    last_heard = t
                    if self.slot >= 0:
                        if j.get("ok") and j.get("hn") != self.hn:
                            self.log("hn_mismatch", hn=j.get("hn"))
                        continue
                    if j.get("ok"):
                        # JOIN_RESULT 带房间号：局域网核对（对不上 = 这个地址上换了一个房间）；中转模式直接用它算会话 key
                        try:
                            rr = int(j["room"]) if "room" in j else None
                        except (TypeError, ValueError):
                            rr = -1
                        if self.relay is not None:
                            if not rr or rr < 0:
                                self.log("room_missing")
                                return
                            self.room_id = rr
                        elif rr is not None and rr != self.room_id:
                            self.log("room_changed", want=self.room_id, got=rr, text="房间已变化，请重新加入")
                            return
                        self.slot = j["slot"]
                        self.hn = str(j.get("hn", ""))
                        self.key = session_key(self.room_id, self.cn, self.hn)
                        self.log("joined", slot=self.slot, room=self.room_id)
                    else:
                        self.log("rejected", why=j.get("reason"))
                        return
                    continue
                if self.key is None:
                    continue                # 还没收到 JOIN_RESULT、没有会话 key（经中转时大的 ROOM_STATE 走 WebSocket，可能比走 UDP 的 JOIN_RESULT 先到）：丢掉，不算 MAC 错
                if not mac_ok(self.key, signed, mac):
                    self.note_mac_bad(ptype, addr)
                    continue
                last_heard = t
                if ptype in (T["ROOM_STATE"], T["LEAVE"]):
                    try:
                        j = json.loads(pl.decode("utf-8"))
                    except ValueError:
                        continue
                    if not isinstance(j, dict):
                        continue
                if ptype == T["ROOM_STATE"] and self.slot >= 0:
                    mine = [p for p in j.get("players", []) if p["slot"] == self.slot]
                    if not mine:
                        if seen_self:
                            self.log("kicked", reason="不在名单里")
                            return
                        continue
                    seen_self = True
                    for p in j.get("players", []):
                        fl = int(p.get("flag", 0))
                        if fl > self.flags_seen.get(p["slot"], 0):
                            self.log("flag", slot=p["slot"], flag=fl)
                        self.flags_seen[p["slot"]] = fl
                    nt = j.get("notice")
                    if isinstance(nt, dict) and int(nt.get("rev", 0)) > self.notice_rev:
                        self.notice_rev = int(nt.get("rev", 0))
                        self.log("notice", text=nt.get("text"))
                    ph = j.get("phase")
                    if ph != self.room.get("phase"):
                        self.log("phase", to=ph, go_ms=j.get("go_ms"), players=len(j.get("players", [])))
                        self.phases.append(ph)
                        if ph == "countdown" or (ph in ("race", "free") and not self.go):
                            self.go = t + j.get("go_ms", 0) / 1000 - self.rtt / 2000   # rtt 是毫秒
                        if ph in ("lobby",):
                            self.ready = False
                            self.loaded = ""
                            self.go = 0.0
                        if ph == "results":
                            self.log("results", standings=[(p["rank"], p["name"], p["finish_ms"], p["dnf"]) for p in j["players"]])
                    if j.get("race") != self.race:
                        self.race = j.get("race")
                        self.finish = -1
                        self.loaded = ""
                        self.reset_items()
                        self.cc.reset()
                        self.flagged.clear()
                        self.chaos_reset()
                        self.hw.new_race()
                    # 规格14 §1.14：房间地图的 L_route / L_min（进度检查、成绩下限）
                    trk = track_lens(self.a, j.get("map"))
                    if trk != self.trk:
                        self.trk = trk
                        self.log("track", map=j.get("map"), route_m=round(trk[0], 2), min_m=round(trk[1], 2))
                    self.laps = int(j.get("laps") or LAPS)
                    self.hw.set_track(trk[0], trk[1], self.laps)
                    # 房主报了冲线：查他的成绩（规格13 §4.2）
                    host_car = next((p.get("car") for p in j.get("players", []) if p.get("slot") == 0), None)
                    for why, pts in self.hw.on_state(j, t, top_ms(host_car)):
                        self.log("host_flag", reason=why, pts=pts, flag=round(self.hw.flag(), 1))
                    # 房主给的放宽窗口：合进放宽表，已经记了的分落在窗口里的退回（规格13 §4.2 放宽信息兜底）
                    self.fx_rx(j.get("fx"), t)
                    if j.get("chaos_next", -1) >= 0 and not self.events.get("chaos_next"):
                        self.log("chaos_next", ms=j.get("chaos_next"), chaos=j.get("chaos"))
                    if ph in ("loading", "countdown", "race", "free") and self.loaded != j.get("map"):
                        self.loaded = j.get("map")      # 假装加载完了
                        last_player = 0
                    self.room = j
                elif ptype == T["CARS"] and self.slot >= 0 and pl:
                    n = pl[0]
                    tops = {p["slot"]: top_ms(p.get("car")) for p in self.room.get("players", [])}
                    racing = self.room.get("mode") == "race" and self.room.get("phase") == "race"
                    for i in range(n):
                        if len(pl) < 61 + i * 60:
                            break
                        rec = car_unpack(pl[1 + i * 60: 61 + i * 60])
                        if rec is None or rec["slot"] == self.slot:
                            continue
                        old = self.remote.get(rec["slot"])
                        if old and not seq_newer(rec["seq"], old[1]["seq"]):
                            continue
                        self.on_car(rec)
                        s = rec["slot"]
                        others = [v[1]["pos"] for k, v in self.remote.items() if k != s] + [self.car.pos_fwd()[0]]
                        if s == 0:
                            # 房主的车：整套检查（含效果位；知道路线长时查进度），记 host_flag（规格13 §4.2）
                            vs = self.hw.check(rec, t, tops.get(0, 400 / 3.6), racing, others, self.relax_for(0, t))
                            for why, pts in vs:
                                self.log("host_flag", reason=why, pts=pts, flag=round(self.hw.flag(), 1))
                        else:
                            vs = self.cc.check(s, rec, t, tops.get(s, 400 / 3.6), 0.0, racing, others, relax=self.relax_for(s, t))
                            for why, pts in vs:
                                self.cs.add(s, pts, why, t)
                        for why, pts in vs:
                            sc = self.cs.get(s)
                            if sc >= 10 and s not in self.flagged:
                                self.flagged.add(s)
                                self.log("local_flag", slot=s, reason=why, score=round(sc, 1))
                elif ptype == T["ITEM"] and self.slot >= 0:
                    try:
                        j = json.loads(pl.decode("utf-8"))
                    except ValueError:
                        continue
                    if isinstance(j, dict) and j.get("kind") == "give" and t < self.lose_give_until:
                        self.log("give_lost", id=j.get("id"))           # 测试：当这个 give 丢了（不去重、不处理）
                        continue
                    if isinstance(j, dict) and int(j.get("race", -1)) == self.race and self.items.first_time(j):
                        self.hw.on_item(j, t)            # 房主自己合法的 use（效果位核对；§4.3 的入口）
                        if j.get("kind") == "give" and int(j.get("to", -1)) != self.slot:
                            continue
                        self.on_item_rx(j, self.slot)
                        self.relax_rx(j, t)
                elif ptype == T["EFFECT"] and self.slot >= 0:
                    try:
                        j = json.loads(pl.decode("utf-8"))
                    except ValueError:
                        continue
                    if self.a.drop_effect:
                        if not self.events.get("effect_dropped"):
                            self.log("effect_dropped", n=j.get("n") if isinstance(j, dict) else None)
                        continue
                    self.effect_rx(j, t, self.slot, self.race)
                elif ptype == T["PONG"] and len(pl) >= 8:
                    sent = struct.unpack("<I", pl[:4])[0] / 1000 + CLOCK0
                    r = (t - sent) * 1000
                    if 0 <= r < 5000:
                        self.rtt = r if not self.rtt else self.rtt * 0.75 + r * 0.25
                elif ptype == T["LEAVE"]:
                    if j.get("kick"):
                        self.log("kicked", reason=j.get("reason", ""))
                    elif is_host_cheat_close(j):
                        # 房主自查发现异常关的房（规格13 §4.1）
                        self.log("host_cheat_closed", why=j.get("why", ""), text="房主被反作弊检测到（%s），房间已关闭" % j.get("why", ""))
                    else:
                        self.log("host_left", **j)
                    return
            # 房间列表：6 秒没再收到就去掉
            for rid in [k for k, r in self.rooms.items() if t - r["seen"] > 6.0]:
                self.log("room_expired", room=rid)
                del self.rooms[rid]
            if not self.host:
                if self.finder:
                    self.finder.tick(lambda: jpack(T["DISCOVER"], dict(c=CONTENT)))
                pick, paddr = self.pick_room()
                if pick:
                    self.host = paddr
                    self.room_id = pick["room"]
                    join_t = t
                    last_heard = t
                    self.log("joining", addr="%s:%d" % self.host, room=self.room_id)
                elif t - t0 > self.a.find_timeout:
                    self.log("no_room")
                    return
            elif self.slot < 0:
                if t - last_join > 0.3:
                    last_join = t
                    self.send(self.host, jpack(T["JOIN"], dict(token=self.token, name=self.name, car=self.car_id, paint=1, plat="py",
                                                               c=CONTENT, cn=self.cn), K0))
                if t - join_t > 8.0:
                    self.log("join_timeout")
                    return
            else:
                ph = self.room.get("phase", "lobby")
                if ph == "lobby" and not self.ready and self.a.ready:
                    self.ready = True
                    last_player = 0
                if ph == "race" and self.finish < 0 and self.a.finish_after > 0 and t - self.go > self.a.finish_after:
                    self.finish = int((t - self.go) * 1000)
                    self.fin_t = t
                    self.log("finish", ms=self.finish)
                    # 车辆记录马上带冲线（进度 = 圈数 × L_route）；PLAYER 的 finish_ms 晚 FIN_REPORT_S 秒发：
                    # 房主查成绩看“冲线前 3 秒内最大进度”，要先收到这几条车辆记录
                    last_player = t + FIN_REPORT_S - 0.5
                if t - last_player > 0.5:
                    last_player = t
                    fin = self.finish if self.finish >= 0 and t - self.fin_t >= FIN_REPORT_S else -1
                    pj = dict(slot=self.slot, token=self.token, race=self.race, name=self.name, car=self.car_id, paint=1, plat="py",
                              ready=self.ready, loaded=self.loaded, ping=int(self.rtt), finish_ms=fin,
                              best_ms=fin // 3 if fin > 0 else -1, drift=1234)
                    if self.a.cheat == "tamper":
                        pj["tamper"] = "memory"
                        if not tamper_sent:
                            tamper_sent = True
                            self.log("tamper_tx")
                    self.send_host(T["PLAYER"], jbytes(pj))
                if t - last_ping > 1:
                    last_ping = t
                    self.send_host(T["PING"], struct.pack("<I", ms_clock()))
                if self.a.cheat == "badmac" and t - last_forge > 0.4:
                    # 故意签错的包：离开、改名、乱飞的车、不持有的冲击波。房主必须全部丢掉（不处理、不算收到）
                    last_forge = t
                    self.send_host(T["LEAVE"], jbytes(dict(slot=self.slot, token=self.token)), bad=True)
                    self.send_host(T["PLAYER"], jbytes(dict(slot=self.slot, token=self.token, race=self.race, name="HACKED", car=self.car_id,
                                                            paint=1, plat="py", ready=True, loaded=self.loaded, ping=0, finish_ms=-1,
                                                            best_ms=-1, drift=0)), bad=True)
                    bogus = self.car.state(self.slot, clock=self.rec_clock())
                    bogus["pos"] = [bogus["pos"][0] + 5000.0, bogus["pos"][1], bogus["pos"][2]]
                    bogus["seq"] = self.car.seq + 1000
                    self.send_host(T["CAR"], car_pack(bogus), bad=True)
                    self.send_host(T["ITEM"], jbytes(self.items.make(self.slot, self.race, "pulse", p=bogus["pos"], d=[1.0, 0.0, 0.0])), bad=True)
                    self.log("forged", n=self.events.get("forged", 0) + 1)
                race_t = t - self.go if ph == "race" else 0.0
                self.relay_drop(ph, race_t)
                self.car.moving = ph in ("race", "free") and race_t >= self.a.park_until
                target, vrep = self.car_cheats(self.car, race_t, ph)
                if self.a.chaos_self and ph == "race" and race_t >= 3.0 and not self.events.get("chaos_self"):
                    # 测试反证：没有房主的 EFFECT 自己加效果（房主不知道 → 不放宽，应该照判）
                    self.log("chaos_self", id=self.a.chaos_self)
                    self.fx_pending.append((t, dict(id=self.a.chaos_self, dur=30, n=-1), None))
                if ph == "race" and self.a.hit_test > 0:
                    self.hit_script(t, race_t)
                self.fx_tick(t, self.slot, self.car, self.a_phase())
                self.car.step(dt, self.fx_target(target))
                if ph != "lobby" and t - last_car >= 1 / 30:
                    last_car = t
                    flags = 1 if ph == "countdown" else 0
                    if self.finish >= 0:
                        flags |= F_FINISHED | F_GHOST       # 冲线后带幽灵位（协议“幽灵”）：进度跳到 圈数 × L_route 的那条不查“进度”
                    dist = self.a.dist0 + (self.car.a - self.a_phase()) * self.car.r + self.cheat_dist(race_t) if ph == "race" else (self.a.dist0 if ph == "countdown" else 0.0)
                    # 规格14 §1.4、§1.5：圈 = 1 + floor(进度 / L_route)，冲线后进度 = 圈数 × L_route
                    lap, dist = fake_lap(dist, self.trk[0], self.laps, self.finish >= 0, race_t) if ph == "race" else (0, dist)
                    if ph == "race":
                        self.victim_tick(t)
                        self.tow_tick(t, dist)
                    st = self.car.state(self.slot, lap=lap, dist=dist, flags=flags,
                                        fx=self.fx_bits() if ph == "race" else 0, clock=self.rec_clock(), vel_override=vrep)
                    if self.a.cheat == "badrec" and ph == "race" and self.car.seq % 10 == 0:
                        # 数值不合格的记录（速度 5000 m/s、位置 1e6 米、朝向和上方向平行轮流来）：房主应该整条丢掉，不判定、不转发
                        k = self.car.seq // 10 % 3
                        bad = dict(st, vel=[5000.0, 0.0, 0.0]) if k == 0 else (dict(st, pos=[1e6, 0.0, 0.0]) if k == 1 else dict(st, up=list(st["fwd"])))
                        self.send_host(T["CAR"], car_pack(bad))
                        self.log("badrec_tx", n=self.events.get("badrec_tx", 0) + 1)
                    else:
                        self.send_host(T["CAR"], car_pack(st))
                    if ph == "race" and self.room.get("items"):
                        self.item_script(self.slot, self.race, race_t, st, self.send_item)
                    if self.a.cheat in ("item", "items") and ph == "race" and race_t - self.fake_item_t >= 0.5:
                        # 和 UE 的 -ApexNetCheat=item 一样：手里没道具也每 0.5 秒报一次“放油渍”（房主每次 +4，约 2.5 秒踢掉）
                        self.fake_item_t = race_t
                        j = self.items.make(self.slot, self.race, "oil", p=[round(v, 3) for v in st["pos"]])
                        self.send_item(j)
                        self.log("fake_item", id=j["id"])
                self.items.pump()
                # 查房主（规格13 §4.2）：host_flag 到 20 → 联网房间先 REPORT，再 LEAVE 3 次离开
                why = self.hw.due(t)
                if why:
                    self.host_cheat_leave(why)
                    left = True
                    break
                if t - last_heard > (30 if self.room.get("phase") == "loading" else 8):
                    self.log("host_timeout")
                    return
                if self.a.leave_after_results and "results" in self.phases and self.room.get("phase") == "lobby":
                    break
            if self.a.quit_after and t - self.start > self.a.quit_after:
                break
            time.sleep(0.004)
        if self.host and self.slot >= 0 and not left:
            for _ in range(3):
                self.send_host(T["LEAVE"], jbytes(dict(slot=self.slot, token=self.token)))
        self.log("quit", phases=self.phases, remote_cars={str(k): v for k, v in self.remote_count.items()},
                 items=[dict(kind=j.get("kind"), slot=j.get("slot"), target=j.get("target")) for j in self.items_rx],
                 remote_fx={str(k): v for k, v in self.remote_fx.items()}, mac_bad=self.mac_bad, host_flag_max=round(self.hw.peak, 1),
                 **self.relay_stats())
        self.relay_close()

    def fx_rx(self, v, t):
        """ROOM_STATE 的 "fx"（规格13 §4.2 放宽信息兜底）：换成本地时刻合进 fx_w，每个槽（含房主）已经记了的分落在窗口里的退回"""
        self.fx_w = fx_merge(self.fx_w, fx_decode(v, t), t)
        sig = sorted((s, round(k, 2), air, tp > 0, fx) for s, ws in self.fx_w.items() for a, b, k, air, tp, fx in ws if b >= t)
        if sig != self.fx_sig:
            self.fx_sig = sig
            self.log("fx_rx", fx=v if isinstance(v, list) else None)
        for s, ws in self.fx_w.items():
            back = self.cs.forgive(s, ws, t)
            if back > 0:
                self.log("fx_forgive", slot=s, pts=round(back, 1), score=round(self.cs.get(s), 1))

    def host_cheat_leave(self, why):
        """规格13 §4.2：host_flag 到 20 → 联网房间先在中转上举报房主（REPORT，§4.4），再 LEAVE 3 次离开。
        举报后等一下中转：多数玩家举报就关房，所有人（含自己）收到 CLOSED host_cheat"""
        self.log("host_cheat_leave", reason=why, flag=round(self.hw.flag(), 1))
        if self.relay is not None:
            self.relay.send_json(R["REPORT"], {"reason": str(why)[:REPORT_MAX]})
            self.log("report_tx", reason=why)
            t_end = now() + 1.5
            while now() < t_end:
                self.relay.poll()
                fr, self.relay.frames = self.relay.frames, []
                self.relay.data = []
                closed = [j for op, j in fr if op == R["CLOSED"]]
                if closed:
                    self.log("relay_closed", why=closed[0].get("why"))
                    break
                time.sleep(0.01)
        for _ in range(3):
            self.send_host(T["LEAVE"], jbytes(dict(slot=self.slot, token=self.token)))

    def a_phase(self):
        return self.a.phase if self.a.phase is not None else math.pi

    def partner_rec(self, sl):
        r = self.remote.get(sl)
        return r[1] if r else None

    def send_item(self, j):
        """客户端的道具事件只发给房主（每个发 5 次）。打人的事件房主会填上 to 再回发一份：不记成“收到过”，回发的才收得下"""
        if j.get("kind") not in TARGET_KINDS:
            self.items.first_time(j)
        b = jbytes(j)
        self.items.schedule(lambda: self.send_host(T["ITEM"], b))


# ---------------------------------------------------------------- 自测（--selftest items214，规格14 §8.5：房主账本的竞态、宽限、regive 清理、反弹链、引爆窗口）
def items214_selftest(a):
    """离线、不联网：一个不开端口的房主（Host(offline=True)），按模拟的事件顺序走 item_from 的整条路（核对、转发、账本），
    逐项对照 UE 的 -ApexGuardTest=items214（UApexNetSession::RunItems214SelfTest 的 A–J）。给 give 的规则同 Godot（NetItems214 / Items214.give_filter）：
    D / E 是“偷 / 换以后房主照常发 give”，K 是使用者在恶作剧宽限里偷到照样拿原道具，L 是客户端本机的宽限（按最近一次发 pick 的时刻），M 是恶作剧的竞态（对照 UE 的 K）。返回失败项数"""
    a = argparse.Namespace(**vars(a))
    a.log, a.relay, a.quiet, a.no_items, a.mode, a.chaos = "", "", True, False, "race", False
    a.force_item, a.item_seq_list = "", ["nitro"]       # 抽道具固定给氮气（测试里要能分辨“抽来的”和“偷来的”）
    h = Host(a, offline=True)
    out = []

    def check(ok, what):
        out.append(("PASS " if ok else "FAIL ") + what)
        print(out[-1], flush=True)

    ids = [1000]

    def rec(s, pos=None):
        return dict(slot=s, flags=F_GROUNDED, seq=1, time=0, pos=list(pos or [s * 2.0, 0.0, 0.0]), fwd=[1.0, 0.0, 0.0], up=[0.0, 0.0, 1.0],
                    vel=[0.0, 0.0, 0.0], yaw=0.0, steer=0.0, thr=0.0, rpm=900, gear=1, lap=1, dist=1200.0 - 100.0 * s, skid=0.0, fx=0)

    def setup():
        # 槽 0 = 房主（第 1，进度 1200）、槽 1（第 2，1100）、槽 2（第 3，1000）、槽 3（第 4，900）：都在 10 米内（核对 p 用），进度决定名次
        h.room.update(mode="race", items=True, phase="race", race=77, chaos=False)
        h.players = {s: dict(slot=s, token=s, name="P%d" % s, car="HeroCar", paint=0, plat="py", ready=True, loaded="", ping=0, finish_ms=-1,
                             best_ms=-1, drift=0, rank=0, dnf=False, flag=0, addr=None, heard=now(), car_rec=rec(s), car_t=now(), key=None)
                     for s in range(4)}
        h.ranks()
        for d in (h.held_by, h.last_pick, h.uses, h.hazards, h.last_give, h.backfilled, h.relax_w):
            d.clear()
        h.scores = Scores()
        h.items.clear()
        h.items_rx = []
        h.reset_items()
        h.v214_host_reset()
        h.v214_box_reset()
        h.seq_i = 0

    def hold(s, item, ago):
        h.held_by[s] = item
        h.last_give[s] = (dict(race=77, slot=0, id=555 + s, kind="give", to=s, box=3, item=item), now() - ago)

    def ev(s, kind, **kw):
        ids[0] += 1
        return dict(race=77, slot=s, id=ids[0], kind=kind, p=list(h.players[s]["car_rec"]["pos"]), d=[1.0, 0.0, 0.0], **kw)

    def use(s, item):
        ids[0] += 1
        return dict(race=77, slot=s, id=ids[0], kind="use", item=item)

    def from_client(j):
        if h.items.first_time(j):
            h.item_from(int(j["slot"]), j, jbytes(j))

    def score(s):
        return h.scores.get(s)

    def inbox(kind, s=-1, refl=None):
        return next((x for x in h.items_rx if x.get("kind") == kind and (s < 0 or x.get("slot") == s) and (refl is None or bool(x.get("refl")) == refl)), None)

    # A：顺手牵羊——偷前面最近一个拿着道具（≥ hold_s 秒以前发的）的人：账本挪过去、转发带 item、给使用者 give（box −2），受害者“上次发的 give”清掉
    setup()
    hold(1, "missile", 2.0)
    hold(2, "steal", 2.0)
    from_client(ev(2, "steal"))
    f = inbox("steal", 2)
    check(f is not None and f.get("to") == [1] and f.get("item") == "missile" and not h.held_by.get(1) and h.held_by.get(2) == "missile"
          and h.last_give[2][0].get("box") == -2 and h.last_give[1][0].get("box") == -1 and score(2) == 0,
          "偷到：to=%s item=%s，使用者账本 %s（box %s），受害者上次 give 清掉，使用者违规分 %.0f"
          % (f and f.get("to"), f and f.get("item"), h.held_by.get(2), h.last_give.get(2, ({},))[0].get("box"), score(2)))
    from_client(ev(1, "missile"))                       # 竞态 1：被偷的人正好在用（收到之前就用掉了）：宽限里照收、转发
    check(score(1) == 0 and inbox("missile", 1) is not None, "被偷的人宽限里用原道具：照收并转发，违规分 %.0f（应为 0）" % score(1))
    from_client(ev(1, "missile"))                       # 同一条宽限只能用一次
    check(score(1) >= 3.9, "宽限用过一次后再发原道具：记可疑 %.0f（应为 4）" % score(1))
    # B：hold_s：刚发 1 秒的道具不能偷（give 可能还在路上）→ to 为空、账本不动
    setup()
    hold(1, "missile", 1.0)
    hold(2, "steal", 2.0)
    from_client(ev(2, "steal"))
    f = inbox("steal", 2)
    check(f is not None and f.get("to") == [] and h.held_by.get(1) == "missile" and not h.held_by.get(2) and score(2) == 0,
          "刚发 1 秒（< hold_s 1.5）：落空 to=%s，受害者账本还是 %s" % (f and f.get("to"), h.held_by.get(1)))
    # C：同一个箱子重发：被偷以后受害者又来捡同一个箱子（以为 give 丢了）→ 不重发旧道具，按正常 pick 重新抽
    setup()
    hold(1, "missile", 2.0)
    hold(2, "steal", 2.0)
    from_client(ev(2, "steal"))
    h.items_rx = []
    rg0 = h.events.get("regive", 0)
    ids[0] += 1
    from_client(dict(race=77, slot=1, id=ids[0], kind="pick", box=3))
    check(h.events.get("regive", 0) == rg0 and h.held_by.get(1) == "nitro" and score(1) == 0,
          "被偷后捡同一个箱子：没有 regive（%d），重新抽到 %s，违规分 %.0f" % (h.events.get("regive", 0) - rg0, h.held_by.get(1), score(1)))
    # D：偷完以后再给受害者发 give：房主照常抽、不重抽（同 Godot：房主只在偷那一刻改账本；偷之前发的 pick 的 give 由受害者本机丢掉，见 L）
    setup()
    hold(1, "missile", 2.0)
    hold(2, "steal", 2.0)
    from_client(ev(2, "steal"))
    h.a.item_seq_list, h.seq_i = ["missile", "nitro"], 0
    h.v214_host_give(1, 5, now())
    check(h.held_by.get(1) == "missile", "偷完以后给受害者发道具：照常抽到 %s（应为 missile，房主不重抽）" % h.held_by.get(1))
    h.a.item_seq_list, h.seq_i = ["nitro"], 0
    # E：恶作剧——前面拿着道具（不是 dud、≥ hold_s）的人都换成 dud；宽限里用原道具照收（账本里的 dud 一起清掉）；
    # 之后房主发的 give 照常（同 Godot，不换哑炮；恶作剧之前发的 pick 的 give 由他本机换，见 L）
    setup()
    hold(0, "shield", 2.0)
    hold(1, "nitro", 2.0)
    hold(2, "dud", 2.0)
    hold(3, "prank", 2.0)
    from_client(ev(3, "prank"))
    f = inbox("prank", 3)
    check(f is not None and sorted(f.get("to", [])) == [0, 1] and h.held_by.get(0) == "dud" and h.held_by.get(1) == "dud" and score(3) == 0,
          "恶作剧：to=%s（应为 [0, 1]），槽 0 → %s、槽 1 → %s，已经是 dud 的槽 2 不算" % (f and f.get("to"), h.held_by.get(0), h.held_by.get(1)))
    from_client(use(1, "nitro"))
    check(score(1) == 0 and not h.held_by.get(1), "被换的人宽限里用原道具：违规分 %.0f，账本里的 dud 清掉=%s" % (score(1), not h.held_by.get(1)))
    h.v214_host_give(0, 6, now())
    check(h.held_by.get(0) == "nitro", "恶作剧以后房主发 give：账本照常 = %s（应为 nitro，不换哑炮）" % h.held_by.get(0))
    from_client(use(2, "dud"))
    check(score(2) == 0 and not h.held_by.get(2), "用哑炮：违规分 %.0f，账本清掉=%s" % (score(2), not h.held_by.get(2)))
    setup()
    hold(1, "missile", 1.0)
    hold(3, "prank", 2.0)
    from_client(ev(3, "prank"))
    check(h.held_by.get(1) == "missile", "刚发 1 秒（< hold_s）：不换，还是 %s" % h.held_by.get(1))
    # F：use 全丢了、车辆记录先带了效果位（被偷的人宽限里用了氮气）：按宽限补记，之后晚到的 use 照收
    setup()
    hold(1, "nitro", 2.0)
    hold(2, "steal", 2.0)
    from_client(ev(2, "steal"))
    h.v214_infer_from_grace(1, 1, now())
    from_client(use(1, "nitro"))
    check(score(1) == 0 and h.uses.get(1, {}).get("nitro", -1e9) > now() - 1.0, "宽限里的效果位补记 + 晚到的 use：违规分 %.0f" % score(1))
    # G：反弹镜——槽 1 开镜子，槽 2 的导弹打槽 1 → 槽 1 发 reflect → 房主代发导弹打槽 2（refl、id = reflect 的 id）；镜子对镜子；同一面镜子第二次 = +4
    setup()
    hold(1, "reflector", 2.0)
    from_client(use(1, "reflector"))
    hold(2, "missile", 2.0)
    m = ev(2, "missile")
    from_client(m)
    fm = inbox("missile", 2)
    r1 = ev(1, "reflect", ref=m["id"], item="missile", **{"from": 2})
    from_client(r1)
    back = inbox("missile", 1, refl=True)
    check(fm is not None and 1 in fm.get("to", []) and back is not None and back.get("to") == [2] and back.get("id") == r1["id"] and score(1) == 0,
          "反弹：代发 %s（slot 1 → to %s，id = reflect 的 id %s），违规分 %.0f"
          % ("有" if back else "没有", back and back.get("to"), bool(back) and back.get("id") == r1["id"], score(1)))
    hold(2, "reflector", 2.0)
    from_client(use(2, "reflector"))
    r2 = ev(2, "reflect", ref=r1["id"], item="missile", **{"from": 1})
    from_client(r2)
    back2 = inbox("missile", 2, refl=True)
    check(back2 is not None and back2.get("to") == [1] and score(2) == 0, "镜子对镜子：槽 2 再弹回槽 1 %s，违规分 %.0f" % ("有" if back2 else "没有", score(2)))
    from_client(ev(1, "reflect", ref=r2["id"], item="missile", **{"from": 2}))
    check(score(1) >= 3.9, "一面镜子只反弹一次：第二次记可疑 %.0f（应为 4）" % score(1))
    from_client(ev(3, "reflect", ref=m["id"], **{"from": 2}))
    check(score(3) >= 3.9, "没开镜子 / 不在 to 里发 reflect：记可疑 %.0f" % score(3))
    # H：粘弹引爆——使用者在 fuse + det_late 秒内发 det：转发；第二次、别人发、过期的：+4
    setup()
    hold(2, "sticky", 2.0)
    st = ev(2, "sticky")
    from_client(st)
    fs = inbox("sticky", 2)
    ids[0] += 1
    from_client(dict(race=77, slot=2, id=ids[0], kind="det", ref=st["id"]))
    check(fs is not None and len(fs.get("to", [])) == 1 and inbox("det", 2) is not None and score(2) == 0,
          "粘弹打槽 %s，使用者引爆：转发=%s，违规分 %.0f" % (fs and fs.get("to"), inbox("det", 2) is not None, score(2)))
    ids[0] += 1
    from_client(dict(race=77, slot=2, id=ids[0], kind="det", ref=st["id"]))
    check(score(2) >= 3.9, "同一颗引爆第二次：记可疑 %.0f" % score(2))
    ids[0] += 1
    from_client(dict(race=77, slot=3, id=ids[0], kind="det", ref=st["id"]))
    check(score(3) >= 3.9, "不是使用者发的 det：记可疑 %.0f" % score(3))
    setup()
    hold(2, "sticky", 2.0)
    st2 = ev(2, "sticky")
    from_client(st2)
    for x in h.v_fwd:
        x["t"] -= 8.0
    ids[0] += 1
    from_client(dict(race=77, slot=2, id=ids[0], kind="det", ref=st2["id"]))
    check(score(2) >= 3.9, "超过 fuse + det_late（7.5 秒）才引爆：记可疑 %.0f" % score(2))
    # I：新字段核对：glove 的 side 不是 ±1、boomerang 的 v 超范围、cows 没有整数 seed → +4；合法的照收
    setup()
    hold(1, "glove", 2.0)
    from_client(ev(1, "glove", side=1))
    s1 = score(1)
    hold(1, "glove", 2.0)
    from_client(ev(1, "glove", side=0))
    hold(2, "boomerang", 2.0)
    from_client(ev(2, "boomerang", v=250.0))
    hold(3, "cows", 2.0)
    from_client(ev(3, "cows"))
    check(s1 == 0 and score(1) >= 3.9 and score(2) >= 3.9 and score(3) >= 3.9,
          "side=1 照收（%.0f）；side 不对 %.0f、v=250 %.0f、cows 没 seed %.0f（都应为 4）" % (s1, score(1) - s1, score(2), score(3)))
    # J：活体道具箱——槽 1 离第一名（槽 0）4 米、手里空：give box −3 + box_tag；cd_s 内不再摸；手里有道具的不摸
    setup()
    h.players[1]["car_rec"]["pos"] = [4.0, 0.0, 0.0]
    h.players[2]["car_rec"]["pos"] = [3.0, 1.0, 0.0]
    hold(2, "oil", 5.0)
    bd = CHAOS_FX.get("box_leader")
    tags = []
    send0 = h.send_internal
    h.send_internal = lambda cid, to, extra, t: (tags.append((cid, list(to), extra.get("from"))), send0(cid, to, extra, t))
    t0 = now()
    if bd:
        h.v214_chaos_fire(dict(id="box_leader", to=[0], dur=bd["dur"]), bd, t0)
        for i in range(41):
            h.v214_box_tick(t0 + i * 0.05)
    n_tag = sum(1 for c, to, fr in tags if c == "box_tag" and fr == 1 and to == [0])
    lg1 = h.last_give.get(1, ({}, 0))[0]
    check(bd is not None and n_tag == 1 and h.held_by.get(1) == "nitro" and lg1.get("box") == -3 and h.held_by.get(2) == "oil",
          "摸到第一名：box_tag %d 次（2 秒里应为 1：cd_s 3 秒），give box %s 拿到 %s，手里有道具的槽 2 没摸" % (n_tag, lg1.get("box"), h.held_by.get(1)))
    h.send_internal = send0
    # K：使用者自己正在恶作剧宽限里（他之前也被换过）时偷到东西：照样发偷来的原道具（give box −2，同 Godot host_take，不换成哑炮）
    setup()
    hold(1, "missile", 2.0)
    hold(2, "steal", 2.0)
    h.v214_grace_add(2, "oil", now() + 3.0, True)
    from_client(ev(2, "steal"))
    lg2 = h.last_give.get(2, ({}, 0))[0]
    check(h.held_by.get(2) == "missile" and lg2.get("box") == -2 and lg2.get("item") == "missile",
          "恶作剧宽限里偷到：使用者账本 %s，give box %s %s（应为 missile）" % (h.held_by.get(2), lg2.get("box"), lg2.get("item")))
    # L：本机宽限（客户端，同 Godot Items214.give_filter）：只管在偷 / 换之前发的 pick 的 give（box ≥ 0）
    setup()
    t0 = now()
    h.held = ""
    h.v_pick_t = t0 - 0.5                               # 偷之前发的 pick：give 还在路上
    h.v214_robbed(dict(item="missile"), "steal", 2)
    g1 = h.v214_give_filter("missile", dict(box=3), now())
    g2 = h.v214_give_filter("missile", dict(box=3), now())
    check(g1 == "" and g2 == "missile", "被偷时手里空着，之后收到偷之前发的 pick 的同一件：丢掉（%r）；这条只用一次，再来一件照收（%r）" % (g1, g2))
    h.v214_robbed(dict(item="missile"), "steal", 2)
    h.v_pick_t = now() + 0.01                           # 偷之后又捡了箱子
    g3 = h.v214_give_filter("missile", dict(box=4), now() + 0.02)
    h.v_pick_t = t0 - 0.5
    g4 = h.v214_give_filter("missile", dict(box=-3), now())    # 活体道具箱（道具雨 −1、偷来的 −2 同理）：房主新记的，照收
    check(g3 == "missile" and g4 == "missile", "偷之后发的 pick 的 give 照收（%r）；box −3 的照收（%r）" % (g3, g4))
    h.v214_robbed(dict(), "prank", 3)                   # 手里空着被恶作剧
    g5 = h.v214_give_filter("nitro", dict(box=3), now())
    g6 = h.v214_give_filter("nitro", dict(box=-1), now())
    g7 = h.v214_give_filter("dud", dict(box=3), now())
    h.v_pick_t = now() + 0.01
    g8 = h.v214_give_filter("nitro", dict(box=3), now() + 0.02)
    check(g5 == "dud" and g6 == "nitro" and g7 == "dud" and g8 == "nitro",
          "恶作剧宽限：之前发的 pick 的 give 换成哑炮（%r），道具雨照收（%r），dud 照收（%r），之后发的 pick 照收（%r）" % (g5, g6, g7, g8))
    # M：恶作剧的竞态（规格14 §8 定稿第 1 条，对照 UE 的 K）：槽 1 拿着 nitro，用掉以后马上捡箱子（两个包都在路上），房主先处理了恶作剧 → 账本 dud + 宽限；
    # use nitro 到了（宽限照收、账本清空）；恶作剧之前发的 pick 后到（房主照常发 → 账本是真道具），他本机把这个 give 换成了哑炮、用 dud → 照收、不记分
    setup()
    hold(1, "nitro", 2.0)
    hold(3, "prank", 2.0)
    from_client(ev(3, "prank"))
    from_client(use(1, "nitro"))
    ids[0] += 1
    from_client(dict(race=77, slot=1, id=ids[0], kind="pick", box=4))
    real = h.held_by.get(1, "")
    pr0 = h.events.get("use_prank_race", 0)
    from_client(use(1, "dud"))
    check(real not in ("", "dud") and score(1) == 0 and not h.held_by.get(1) and h.events.get("use_prank_race", 0) == pr0 + 1,
          "恶作剧的竞态：账本 %s、本机用 dud → 照收（违规分 %.0f，账本清空=%s，use_prank_race +%d）"
          % (real, score(1), not h.held_by.get(1), h.events.get("use_prank_race", 0) - pr0))
    # 反过来：账本是 dud、本机用了真道具（不是宽限里那件）→ 4 秒内照收
    setup()
    hold(1, "missile", 2.0)
    hold(3, "prank", 2.0)
    from_client(ev(3, "prank"))
    from_client(use(1, "nitro"))
    check(score(1) == 0 and not h.held_by.get(1), "恶作剧的竞态（反过来）：账本 dud、本机用 nitro → 照收（违规分 %.0f）" % score(1))
    # 超过 4 秒：照常 +4
    setup()
    hold(1, "missile", 2.0)
    hold(3, "prank", 2.0)
    from_client(ev(3, "prank"))
    h.v_prank_at[1] = now() - 5.0
    from_client(use(1, "nitro"))
    check(score(1) == 4, "恶作剧 4 秒以后账本对不上：照常记 +4（违规分 %.0f）" % score(1))
    nf = sum(1 for x in out if x.startswith("FAIL"))
    print("items214: %d 项，失败 %d" % (len(out), nf), flush=True)
    return nf


def selftest_main(a):
    if a.selftest == "items214":
        return 0 if items214_selftest(a) == 0 else 1
    print("不认识的自测：%s（现在只有 items214）" % a.selftest, flush=True)
    return 2


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass

    def vec(s):
        return [float(v) for v in s.split(",")]
    ap = argparse.ArgumentParser(description="APEX DRIFT 局域网联机协议 v2 参考实现（房主 / 客户端，假车）")
    ap.add_argument("role", nargs="?", default=None, choices=["host", "join", "layout", "cptest"],
                    help="layout = 只打印随机效果的赛道摆法（规格13 §2.1），不联网；cptest = 检查点 / 进度 / 反作弊的快速自测（规格14），不联网；"
                         "只跑 --selftest 时可以不给")
    ap.add_argument("target", nargs="?", default="auto",
                    help="客户端：auto（加入第一个找到的房间）或 IP[:端口]；联网房间（--relay）是 4 位房间号或 auto（列表里第一个能进的）")
    ap.add_argument("--name", default="PyBot")
    ap.add_argument("--car", default="Goblin")
    ap.add_argument("--room", default="")
    ap.add_argument("--map", default=None, help="房主：房间地图（默认 FujiSakura）；layout：按这张图的 no_place 顺延摆放点（不给就不顺延）")
    ap.add_argument("--mode", default="race")
    ap.add_argument("--autostart", type=int, default=0, help="房主：等到这么多人就开始")
    ap.add_argument("--rounds", type=int, default=1)
    ap.add_argument("--free-secs", type=float, default=0)
    ap.add_argument("--finish-after", type=float, default=0, help="开跑这么多秒后报冲线")
    ap.add_argument("--quit-after", type=float, default=0)
    ap.add_argument("--find-timeout", type=float, default=30)
    ap.add_argument("--ready", action="store_true")
    ap.add_argument("--leave-after-results", action="store_true")
    ap.add_argument("--center", type=vec, default=[0.0, 0.0, 0.0], help="假车圆心（UE 米）")
    ap.add_argument("--phase", type=float, default=None, help="假车起点在圆上的角度（弧度；客户端默认 π，房主 0）")
    ap.add_argument("--speed", type=float, default=30.0, help="假车目标车速 m/s")
    ap.add_argument("--no-items", action="store_true", help="房主：竞速不带道具")
    ap.add_argument("--force-item", choices=ITEM_KINDS, default="", help="房主：抽道具固定给这个")
    ap.add_argument("--item-seq", nargs="*", default=[], help="测试：房主按这个顺序发道具（空格或逗号分隔，循环），例如 --item-seq missile warp；"
                                                             "v214 = 规格14 §8.2 的 20 个新道具按 26–45 的顺序（--item-seq v214）")
    ap.add_argument("--steal-race", action="store_true", help="测试（规格14 §8.5）：被顺手牵羊 / 恶作剧以后 0.2 秒照样发原道具的 use / 事件"
                                                             "（模拟“收到之前就用掉了”，房主的宽限要照收、不算可疑）")
    ap.add_argument("--selftest", default="", help="离线自测：items214 = 规格14 §8.5 的房主账本（顺手牵羊 / 恶作剧的宽限和竞态、regive 清理、"
                                                   "反弹链、引爆窗口、新字段、活体道具箱），对照 UE 的 -ApexGuardTest=items214")
    ap.add_argument("--item-seed", type=int, default=-1, help="测试：沿赛道跑的道具（保龄球 / 小旋风）的 seed 固定用这个（默认随机）")
    ap.add_argument("--drop-at", type=vec, default=None, help="测试：放在地上的道具都放在这个点（UE 米，要离车 15 米内）；默认车后 back 米")
    ap.add_argument("--track-at", type=vec, default=None, help="测试：沿赛道跑的道具用的“自己在 UE 样条上的 s,横向”（参考端不知道赛道；停着时就是这个点，"
                                                               "开起来按开过的路程往前加，对 checkpoints.json 的 spline_m 取模）")
    ap.add_argument("--dist0", type=float, default=0.0, help="测试：车辆记录里的比赛进度（路线米）从这个数起算（用来安排名次 / 牵引光束的前车）")
    ap.add_argument("--track-len", type=float, default=0, help="L_route（米）：查“进度”“成绩”两条；不给（0）= 按房间地图从 "
                                                               "checkpoints.json 取 route_m（成绩下限用 min_m；没有门的图不查），-1 = 不查（规格14 §1.14）；"
                                                               "layout：赛道长（不给按 --map 的 spline_m，再没有按黑潮港湾的 UE 样条长 2784.923）")
    ap.add_argument("--no-discover", action="store_true", help="客户端：不发 DISCOVER，只靠房主广播 / 反向扫描找房间")
    ap.add_argument("--ifaces", choices=["auto", "none"], default="auto", help="none = 不枚举网卡（只用 255.255.255.255 和 127.0.0.1，不扫局域网）")
    ap.add_argument("--recent", default="", help="客户端：最近加入过的房主 IP（逗号分隔），每轮也发 DISCOVER")
    ap.add_argument("--park-until", type=float, default=0, help="开跑后先停着，到这么多秒才开")
    ap.add_argument("--pick-box", default="0", help="--pick-at 时报的箱子编号（车要停在这个箱子上）；逗号分隔 = 依次每次 pick 用的箱子")
    ap.add_argument("--lose-give", type=float, default=0, help="测试：第一次 pick 之后这么多秒里收到的 give 全当丢了（房主应该重发 / 重新抽）")
    ap.add_argument("--lose-use", action="store_true", help="测试：用氮气 / 护盾时不发 use（全丢了），效果位照带（房主应该补记）")
    ap.add_argument("--pick-at", default="", help="开跑后这些秒（逗号分隔）各发一次 pick，等房主 give")
    ap.add_argument("--use-delay", type=float, default=0.5, help="拿到道具后多少秒用掉")
    ap.add_argument("--oil-at", type=vec, default=None, help="拿到的第一个油渍放在这个点（UE 米，要离车 15 米内）；默认车后 6 米")
    ap.add_argument("--fake-pulse-at", type=float, default=0, help="开跑这么多秒后发一个手里没有的冲击波（应被房主拒绝）")
    ap.add_argument("--hit-own-at", type=float, default=0, help="开跑这么多秒后报自己吃掉了自己最近放的油渍 / 雷")
    ap.add_argument("--cheat", choices=["speed", "accel", "clock", "teleport", "item", "items", "fxbits", "progress", "badmac", "tamper", "badrec"], default="",
                    help="故意发异常数据：speed 1.5 倍极速、accel 车速来回跳、clock 时钟快 10%%、teleport 每 1.5 秒平移 60 米、"
                         "item / items 手里没道具也每 0.5 秒报一次放油渍（同 UE；房主是每 3 秒不捡箱子直接转发一个氮气 use）、fxbits 不用道具就一直带氮气 / 护盾位、"
                         "progress 进度乱跳、badmac 另发签错的包、tamper PLAYER 带 tamper、badrec 每 10 条发一条数值不合格的记录（应被整条丢掉）。"
                         "speed / accel / clock / teleport / progress 当房主时作用到房主自己的车（规格13 §4.6，客户端查房主）")
    ap.add_argument("--no-self-check", action="store_true",
                    help="房主：自己的车检查到 20 分时不自动关房（模拟改过游戏、去掉了自查的房主，测客户端查房主 §4.2）")
    ap.add_argument("--self-tamper", type=float, default=0,
                    help="房主测试：开跑这么多秒后模拟本机自检发现 tamper，按规格13 §4.1 关房（LEAVE 带 reason host_cheat）")
    ap.add_argument("--false-kick", type=float, default=0,
                    help="房主测试：开跑这么多秒后以“反作弊：车速异常”踢掉所有客户端（测被踢的人那边的 §4.5 提示）")
    ap.add_argument("--no-host-finish-check", action="store_true",
                    help="客户端：查房主时不查他报的冲线成绩（测试比赛只跑二十几秒时用）")
    ap.add_argument("--drop-effect", action="store_true",
                    help="测试（规格13 §4.2 放宽信息兜底）：房主一份 EFFECT 都不发 / 客户端收到的 EFFECT 全丢掉，只能靠 ROOM_STATE 的 fx 放宽")
    ap.add_argument("--fx-late", type=float, default=0,
                    help="房主测试：放宽窗口开始这么多秒以后才写进 ROOM_STATE 的 fx（模拟带着它的包一直丢，测客户端退分和 2 秒待确认）")
    ap.add_argument("--chaos", action="store_true", help="房主：开随机效果（每 30 秒一个，CHAOS_EFFECTS.md）")
    ap.add_argument("--chaos-every", type=float, default=0, help="测试：随机效果间隔（秒，默认 30）")
    ap.add_argument("--chaos-delay", type=int, default=-1, help="测试：轮盘时间 = 生效前多久发 EFFECT（毫秒，默认 3000）")
    ap.add_argument("--chaos-seq", default="", help="测试：按这个顺序出效果（逗号分隔的 id，例如 freeze,rocket,launch,tp_fwd,swap；\"-\" = 这一格不出）")
    ap.add_argument("--chaos-to", type=int, default=-1, help="测试：“一人 / 第一名 / 最后一名”都选这个槽")
    ap.add_argument("--chaos-self", default="", help="测试反证：客户端开跑 3 秒后不经房主自己加这个效果（房主应该照判）")
    ap.add_argument("--relay", default="", help="联网房间：经中转服务器，例如 wss://8.148.152.154/apexdrift/ws（测试用 ws://127.0.0.1:端口/ws）")
    ap.add_argument("--relay-udp", action="store_true", help="联网房间：服务器开放了 UDP（WELCOME 的 udp > 0）就做 UDP 加速")
    ap.add_argument("--relay-insecure", action="store_true", help="wss 不校验证书（老系统 / IP 证书校验失败时）")
    ap.add_argument("--private", action="store_true", help="房主：私密房间（不出现在列表里，只能输房间号进）")
    ap.add_argument("--hit-test", type=float, default=0, help="测试：开跑这么多秒后大撞墙、3 秒后撞雷并落地弹两下（房主不该计加速分）")
    ap.add_argument("--stall-at", type=float, default=0, help="测试：房主开跑这么多秒后主循环停 --stall-for 秒（模拟卡顿，看补发的随机效果）")
    ap.add_argument("--stall-for", type=float, default=0, help="测试：--stall-at 停多少秒")
    ap.add_argument("--no-timeout-kick", action="store_true", help="测试：房主 8 秒超时移除联网房间的人时不发 KICK（模拟老版本房主，测客户端续上后补发 LEAVE）")
    ap.add_argument("--pad-state", type=int, default=0, help="测试：房主的 ROOM_STATE 多带这么多字节的 _pad（模拟 5–8 人房间的大包；收的人忽略这个键）")
    ap.add_argument("--relay-udp-gap-at", type=float, default=0, help="测试：开跑这么多秒后一段时间收不到 UDP（只丢下行：应发 UDP_OFF、改走 WebSocket、重新握手）")
    ap.add_argument("--relay-udp-gap-for", type=float, default=3.5, help="测试：--relay-udp-gap-at 收不到 UDP 的秒数（默认 3.5）")
    ap.add_argument("--relay-drop-at", type=float, default=0, help="开跑这么多秒后模拟断网一次（不发关闭帧直接断开，之后带 resume 续上）")
    ap.add_argument("--seed", type=int, default=123456, help="layout：随机效果的 seed（默认 123456）")
    ap.add_argument("--hw", type=float, default=8.95, help="layout：路面半宽（米，只给摆放用，默认 8.95，规格14 §1.1）")
    ap.add_argument("--json", action="store_true", help="layout：打印一行 JSON（随机数前 6 个、加速带、跳台候选 / 油田 / 路人车前 5、路人车数、φ）")
    ap.add_argument("--log", default="")
    ap.add_argument("--expect", default="", help="逗号分隔的事件名，全部出现才返回 0")
    ap.add_argument("--verbose", action="store_true")
    a = ap.parse_args()
    if a.role == "layout":
        layout_main(a)       # --track-len 没给时按 --map 的 spline_m，再没有按黑潮港湾的 UE 样条长 2784.923
        sys.exit(0)
    if a.role == "cptest":
        sys.exit(cptest_main(a))
    a.map = a.map or "FujiSakura"
    seq = [x.strip() for v in a.item_seq for x in str(v).split(",") if x.strip()]
    seq = [y for x in seq for y in (V214_ITEMS if x == "v214" else (x,))]          # v214 = 规格14 §8.2 的 20 个新道具
    a.item_seq_list = [x for x in seq if x in ITEM_DEF or x in ITEM_KINDS]
    if a.selftest:
        sys.exit(selftest_main(a))
    if a.role is None:
        ap.error("要给角色 host / join / layout / cptest（或者 --selftest）")
    p = Host(a) if a.role == "host" else Client(a)
    try:
        p.run()
    except KeyboardInterrupt:
        pass
    missing = [e for e in a.expect.split(",") if e and not p.events.get(e)]
    if missing:
        print("MISSING", missing, flush=True)
        sys.exit(1)
    sys.exit(0)


if __name__ == "__main__":
    main()
