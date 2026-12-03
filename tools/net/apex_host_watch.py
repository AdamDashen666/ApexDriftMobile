"""房主开挂（Tools/SPEC_v2.13.md §4）的参考实现，apex_lan_peer.py 里 import。

和移动版对应：客户端查房主 = game/scripts/host_watch.gd，房主自查关房 = net.gd 的 _host_cheat_close。
- §4.1 房主自查 → 关房：房主本机自检发现 tamper，或者房主对自己的车跑的检查到 20 分，对每个客户端发
  LEAVE {"closed":true,"reason":"host_cheat","why":"<原因>"} 3 次（联网房间同时离开中转的房间 = 中转关房）。
- §4.2 客户端查房主：对房主的车（CARS 里槽 0）跑和房主查别人一样的整套检查（车速、加速、瞬移、进度、时钟、效果位），
  放宽按收到的 EFFECT 和房主转发来的道具事件 / use 一样开；效果位按房主转发来的他自己的合法 use 核对。
  成绩：房主报的 finish_ms 物理上不可能，或者他冲线时最近 3 秒的最大进度 < 3 × 赛道长 − 300，直接记满 20（要知道赛道长）。
  规格14 §1.12：完成时间 < 圈数 × L_min ÷ (极速 × 1.12)，或冲线前 3 秒内最大进度 < 圈数 × L_route − 300（finish_bad）；
  L_route / L_min 是房间地图在 checkpoints.json 的 route_m / min_m（客户端收到 ROOM_STATE 时 set_track），进度检查也按 L_route。
  记 host_flag（同样的分值，每秒 −1），到 20：联网房间先发中转的 REPORT（§4.4），再 LEAVE 3 次、离开。
  时钟：客户端只有房主这一个对象，规格要求“本机时钟自检也正常时才计分”；参考端没有本机时钟自检，照常计分。
  放宽信息兜底（防误判）：房主在 ROOM_STATE 里带 "fx"（还没结束的放宽窗口，fx_encode），客户端换成本地时刻合进放宽表
  （fx_decode / fx_merge），已经记了的分落在窗口里的按原因退回（Scores.forgive + relaxed，最多追溯 10 秒；查别的车也一样）。
  host_flag 到 20 先“待确认”2 秒（这期间照常收 ROOM_STATE、照常退分，host_flag 也照常每秒 −1，同 UE），2 秒后仍 ≥ 20 才离开，
  中途掉到 20 以下就取消。唯一例外是“成绩不可能”（一次记满 20）：当场判定、离开，不走两步确认。
- §4.3（房主把自己的 pick / give 也发出来、客户端记账核对）这次不做：on_item 只记房主合法 use 的时刻。
只用标准库。
"""
import math

LEAVE_AT = 20.0                # host_flag 到 20 自动离开（= 房主踢人的 KICK_AT）
HOST_CHEAT = "host_cheat"      # LEAVE 的 reason、中转 CLOSED 的 why
REPORT_MAX = 60                # 中转 REPORT 的原因最多 60 个字
CONFIRM_S = 2.0                # host_flag 到 20 以后待确认多久（§4.2 放宽信息兜底）
FX_MAX = 16                    # ROOM_STATE 的 fx 最多几项
FX_PAD = 0.25                  # fx 换成本地时刻时两头各放宽一点（网络抖动；CARS 和 ROOM_STATE 的延迟不完全一样）


def fx_encode(wins, t, late=0.0):
    """房主：ROOM_STATE 的 "fx" —— 还没结束的放宽窗口，每项 [槽, t0, t1, k, f]：t0 / t1 相对现在的毫秒（t0 可以为负），
    k = 车速上限倍率 × 100（没有车速放宽 = 100），f：1 空中、2 传送、4 效果位不算异常；最多 FX_MAX 项，按 t1 由近到远。
    wins = 槽 -> [(开始, 结束, 速度倍率, 空中, 传送到期, 允许的效果位)]（Peer.relax_w）。传送只管开头一段的单独成一项。
    late（测试 --fx-late）：窗口开始这么多秒以后才写进来（模拟带着它的 ROOM_STATE 一直丢）"""
    out = []
    for s, ws in wins.items():
        for a, b, k, air, tp, fx in ws:
            if b < t or (late > 0 and t < a + late):
                continue
            kk = int(math.floor(k * 100 + 0.5))
            f = (1 if air else 0) | (4 if fx else 0) | (2 if tp >= b else 0)
            if kk != 100 or f:
                out.append([int(s), int(math.floor((a - t) * 1000 + 0.5)), int(math.floor((b - t) * 1000 + 0.5)), kk, f])
            if t <= tp < b:
                out.append([int(s), int(math.floor((a - t) * 1000 + 0.5)), int(math.floor((tp - t) * 1000 + 0.5)), 100, 2])
    out.sort(key=lambda x: x[2])
    return out[:FX_MAX]


def _num(x):
    return isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)


def fx_decode(v, t):
    """客户端：收到的 "fx" 换成本地窗口（收到时刻 + t，两头各放宽 FX_PAD），格式同 relax_w：槽 -> [(开始, 结束, 速度倍率, 空中, 传送到期, 效果位)]。
    不合格的项跳过；k 限制在 1–10 倍，t 在 ±60 秒内"""
    out = {}
    if not isinstance(v, list):
        return out
    n = 0
    for e in v:
        if n >= FX_MAX:
            break
        if not isinstance(e, list) or len(e) < 5 or not all(_num(x) for x in e[:5]):
            continue
        s, t0, t1 = int(e[0]), e[1] / 1000.0, e[2] / 1000.0
        if not 0 <= s <= 7 or t1 < t0 or t0 < -60 or t1 > 60:
            continue
        f = int(e[4])
        b = t + t1 + FX_PAD
        out.setdefault(s, []).append((t + t0 - FX_PAD, b, min(10.0, max(1.0, e[3] / 100.0)), bool(f & 1), b if f & 2 else -1.0, 0xFF if f & 4 else 0))
        n += 1
    return out


def fx_merge(old, nw, t):
    """新收到的换掉旧的（房主每 500ms 发一次全部还没结束的）；旧的里面本地刚结束（2 秒内）的留着：晚到的车辆记录还要用"""
    for s, ws in old.items():
        for w in ws:
            if t - 2.0 <= w[1] < t:
                nw.setdefault(s, []).append(w)
    return nw


def relaxed(reason, et, wins):
    """这一项违规（原因、时刻）在不在某个放宽窗口里、正好被它放宽（和 CarCheck.check 里各项不查 / 放宽的条件一致）"""
    for a, b, k, air, tp, fx in wins:
        if not a <= et <= b:
            continue
        fast, tpo = k > 1.0, et <= tp
        if reason == "车速异常" and fast:
            return True
        if reason == "加速异常" and (fast or air or tpo):
            return True
        if reason == "瞬移" and tpo:
            return True
        if reason == "进度异常" and (fast or tpo):
            return True
        if reason == "道具异常" and fx:
            return True
    return False


def finish_bad(fin_ms, tms, route, min_len, laps, recent):
    """成绩下限（规格14 §1.12，房主查别人、客户端查房主共用）：完成时间 < 圈数 × L_min ÷ (极速 × 1.12) × 1000 毫秒（物理上不可能），
    或冲线前 3 秒内最大进度 recent < 圈数 × L_route − 300 米。min_len ≤ 0 时按 L_route"""
    lm = min_len if min_len > 0 else route
    return fin_ms < laps * lm / (tms * 1.12) * 1000 or recent < laps * route - 300


def close_payload(why):
    """房主自查关房（§4.1）的 LEAVE 内容"""
    return {"closed": True, "reason": HOST_CHEAT, "why": str(why)[:24]}


def is_host_cheat_close(j):
    """客户端收到的 LEAVE 是不是房主自查关房（§4.1）"""
    return isinstance(j, dict) and bool(j.get("closed")) and j.get("reason") == HOST_CHEAT


class HostWatch:
    """客户端查房主（§4.2）。cc / scores = 客户端那一份 CarCheck / Scores（槽 0 就是房主，分数就是 host_flag）"""

    def __init__(self, cc, scores, track_len=0.0, check_finish=True, log=None, min_len=0.0, laps=3):
        self.cc, self.cs = cc, scores
        self.log = log or (lambda ev, **kw: None)
        self.pend_t = None         # host_flag 到 20、开始待确认的时刻（None = 没在待确认）
        self.pends = 0             # 进过几次待确认 / 取消过几次（测试看）
        self.cancels = 0
        self.track_len = float(track_len or 0.0)   # L_route（进度检查、冲线前 3 秒的最大进度；0 = 不知道，这两条不查）
        self.min_len = float(min_len or 0.0)       # L_min（成绩下限，规格14 §1.12；0 = 按 L_route）
        self.laps = int(laps or 3)
        self.check_finish = check_finish
        self.uses = {}             # 房主合法使用自用道具的时刻：道具 id -> 时刻（效果位核对用）
        self.fin_checked = False
        self.done = False
        self.peak = 0.0
        self.reason = ""
        self.instant = ""          # 当场判定、不走待确认的原因（“成绩不可能”），下一次 due 就返回

    def new_race(self):
        self.uses.clear()
        self.fin_checked = False

    def set_track(self, route, min_len, laps=3):
        """客户端从 ROOM_STATE 的 map 知道房间地图后更新 L_route / L_min / 圈数（规格14 §1.14）"""
        self.track_len, self.min_len, self.laps = float(route or 0.0), float(min_len or 0.0), int(laps or 3)

    def flag(self):
        return self.cs.get(0)

    def on_item(self, j, t):
        """房主转发来的道具事件（已去重、本局）：记房主自己合法 use 的时刻。
        §4.3 的入口：房主把自己的 pick / give（to = 0）也发出来以后，在这里给房主记账（不合法 +4）"""
        if isinstance(j, dict) and int(j.get("slot", -1)) == 0 and j.get("kind") == "use":
            self.uses[str(j.get("item", ""))] = t

    def check(self, rec, t, tms, racing, others, relax):
        """房主的一条车辆记录：整套检查，违规记进 host_flag。返回这条记的 [(原因, 分)]"""
        out = self.cc.check(0, rec, t, tms, self.track_len, racing, others, uses=self.uses, clock=True, relax=relax)
        for why, pts in out:
            self.cs.add(0, pts, why, t)
        self.peak = max(self.peak, self.flag())
        return out

    def on_state(self, j, t, tms):
        """ROOM_STATE：房主报了冲线就查成绩（只查一次）。返回记的 [(原因, 分)]"""
        if self.fin_checked or not self.check_finish or self.track_len <= 0 or not isinstance(j, dict) or j.get("phase") != "race":
            return []
        for p in j.get("players", []):
            if not isinstance(p, dict) or p.get("slot") != 0:
                continue
            fin = int(p.get("finish_ms", -1))
            if fin < 0:
                return []
            self.fin_checked = True
            if finish_bad(fin, tms, self.track_len, self.min_len, self.laps, self.cc.recent_dist(0, t)):
                self.cs.add(0, LEAVE_AT, "成绩不可能", t)
                self.peak = max(self.peak, self.flag())
                # 一次记满 20：当场判定，不走两步确认（host_flag 照常衰减，正好 20 的待确认一下就会被减到 20 以下取消）
                self.instant = "成绩不可能"
                return [("成绩不可能", LEAVE_AT)]
            return []
        return []

    def due(self, t):
        """“成绩不可能”当场返回原因；其余 host_flag 到 20 先待确认 CONFIRM_S 秒（这期间照常收 ROOM_STATE 的 fx 退分，host_flag 也照常每秒 −1），
        2 秒后仍 ≥ 20 才返回原因（最近 10 秒分数最多的一项），只返回一次；中途掉到 20 以下就取消待确认。没到返回空字符串"""
        if self.done:
            return ""
        if self.instant:
            self.done = True
            self.reason = self.instant
            self.log("host_flag_instant", flag=round(self.flag(), 1), reason=self.reason)
            return self.reason
        f = self.flag()
        if f < LEAVE_AT:
            if self.pend_t is not None:
                self.pend_t = None
                self.cancels += 1
                self.log("host_flag_cancel", flag=round(f, 1))
            return ""
        if self.pend_t is None:
            self.pend_t = t
            self.pends += 1
            self.log("host_flag_pending", flag=round(f, 1), reason=self.cs.reason(0, t))
            return ""
        if t - self.pend_t < CONFIRM_S:
            return ""
        self.done = True
        self.reason = self.cs.reason(0, t) or "数据异常"
        return self.reason
