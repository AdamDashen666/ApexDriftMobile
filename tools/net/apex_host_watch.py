"""房主开挂（Tools/SPEC_v2.13.md §4）的参考实现，apex_lan_peer.py 里 import。

和移动版对应：客户端查房主 = game/scripts/host_watch.gd，房主自查关房 = net.gd 的 _host_cheat_close。
- §4.1 房主自查 → 关房：房主本机自检发现 tamper，或者房主对自己的车跑的检查到 20 分，对每个客户端发
  LEAVE {"closed":true,"reason":"host_cheat","why":"<原因>"} 3 次（联网房间同时离开中转的房间 = 中转关房）。
- §4.2 客户端查房主：对房主的车（CARS 里槽 0）跑和房主查别人一样的整套检查（车速、加速、瞬移、进度、时钟、效果位），
  放宽按收到的 EFFECT 和房主转发来的道具事件 / use 一样开；效果位按房主转发来的他自己的合法 use 核对。
  成绩：房主报的 finish_ms 物理上不可能，或者他冲线时最近 3 秒的最大进度 < 3 × 赛道长 − 300，直接记满 20（要知道赛道长）。
  记 host_flag（同样的分值，每秒 −1），到 20：联网房间先发中转的 REPORT（§4.4），再 LEAVE 3 次、离开。
  时钟：客户端只有房主这一个对象，规格要求“本机时钟自检也正常时才计分”；参考端没有本机时钟自检，照常计分。
- §4.3（房主把自己的 pick / give 也发出来、客户端记账核对）这次不做：on_item 只记房主合法 use 的时刻。
只用标准库。
"""

LEAVE_AT = 20.0                # host_flag 到 20 自动离开（= 房主踢人的 KICK_AT）
HOST_CHEAT = "host_cheat"      # LEAVE 的 reason、中转 CLOSED 的 why
REPORT_MAX = 60                # 中转 REPORT 的原因最多 60 个字


def close_payload(why):
    """房主自查关房（§4.1）的 LEAVE 内容"""
    return {"closed": True, "reason": HOST_CHEAT, "why": str(why)[:24]}


def is_host_cheat_close(j):
    """客户端收到的 LEAVE 是不是房主自查关房（§4.1）"""
    return isinstance(j, dict) and bool(j.get("closed")) and j.get("reason") == HOST_CHEAT


class HostWatch:
    """客户端查房主（§4.2）。cc / scores = 客户端那一份 CarCheck / Scores（槽 0 就是房主，分数就是 host_flag）"""

    def __init__(self, cc, scores, track_len=0.0, check_finish=True):
        self.cc, self.cs = cc, scores
        self.track_len = float(track_len or 0.0)
        self.check_finish = check_finish
        self.uses = {}             # 房主合法使用自用道具的时刻：道具 id -> 时刻（效果位核对用）
        self.fin_checked = False
        self.done = False
        self.peak = 0.0
        self.reason = ""

    def new_race(self):
        self.uses.clear()
        self.fin_checked = False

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
            L = self.track_len
            if fin < 3 * L / (tms * 1.12) * 1000 or self.cc.recent_dist(0, t) < 3 * L - 300:
                self.cs.add(0, LEAVE_AT, "成绩不可能", t)
                self.peak = max(self.peak, self.flag())
                return [("成绩不可能", LEAVE_AT)]
            return []
        return []

    def due(self, t):
        """host_flag 到 20：返回原因（最近 10 秒分数最多的一项），只返回一次；没到返回空字符串"""
        if self.done or self.flag() < LEAVE_AT:
            return ""
        self.done = True
        self.reason = self.cs.reason(0, t) or "数据异常"
        return self.reason
