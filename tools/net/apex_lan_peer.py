#!/usr/bin/env python3
"""APEX DRIFT 局域网联机协议的参考实现（Tools/net/LAN_PROTOCOL.md）。

可以当房主或客户端，车是假的（沿圆圈匀速跑），用来测 UE 版和移动版：
  房主：  python apex_lan_peer.py host --name PyHost --map FujiSakura --mode race --autostart 2 --quit-after 120
  客户端：python apex_lan_peer.py join auto --name PyBot --finish-after 40 --quit-after 120
结果写到 --log（每行一个 JSON），退出码 0 = 看到了预期的流程（见 --expect）。
只用标准库，Python 3.8+。
"""
import argparse
import json
import math
import os
import random
import socket
import struct
import sys
import time

PROTO = 1
BASE_PORT = 47820
NUM_PORTS = 8
CONTENT = "2.11"
T = dict(DISCOVER=1, ROOM=2, JOIN=3, JOIN_RESULT=4, PLAYER=5, ROOM_STATE=6, LEAVE=7, PING=8, PONG=9, CAR=0x10, CARS=0x11)
CLOCK0 = time.monotonic()


def now():
    return time.monotonic()


def ms_clock():
    return int((now() - CLOCK0) * 1000) & 0xFFFFFFFF


def pack(ptype, payload=b""):
    return b"APXD" + bytes([PROTO, ptype, 0, 0]) + payload


def jpack(ptype, obj):
    return pack(ptype, json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))


CAR_FMT = "<BBHI3f3h3h3ffbBHbBfBB"
assert struct.calcsize(CAR_FMT) == 60


def car_pack(c):
    def u(v):
        return max(-32767, min(32767, int(round(v * 32767))))
    return struct.pack(CAR_FMT, c["slot"], c["flags"], c["seq"] & 0xFFFF, c["time"] & 0xFFFFFFFF,
                       *c["pos"], *(u(x) for x in c["fwd"]), *(u(x) for x in c["up"]), *c["vel"], c["yaw"],
                       max(-127, min(127, int(round(c["steer"] * 2)))), max(0, min(255, int(c["thr"] * 255))),
                       max(0, min(65535, int(c["rpm"]))), max(-127, min(127, c["gear"])), max(0, min(255, c["lap"])),
                       c["dist"], max(0, min(255, int(c["skid"] * 255))), 0)


def car_unpack(b):
    v = struct.unpack(CAR_FMT, b)
    return dict(slot=v[0], flags=v[1], seq=v[2], time=v[3], pos=list(v[4:7]), fwd=[x / 32767 for x in v[7:10]],
                up=[x / 32767 for x in v[10:13]], vel=list(v[13:16]), yaw=v[16], steer=v[17] / 2, thr=v[18] / 255,
                rpm=v[19], gear=v[20], lap=v[21], dist=v[22], skid=v[23] / 255)


class FakeCar:
    """沿圆圈匀速跑的假车：圆心 center（米），半径 r，速度 v（米/秒）"""

    def __init__(self, center, r=60.0, v=30.0, phase=0.0):
        self.c, self.r, self.v, self.a = center, r, v, phase
        self.seq = 0
        self.moving = False

    def state(self, slot, dt, lap=0, dist=0.0, flags=0):
        w = self.v / self.r
        if self.moving:
            self.a += w * dt
        x = self.c[0] + self.r * math.cos(self.a)
        y = self.c[1] + self.r * math.sin(self.a)
        # UE 坐标：沿 a 增加方向前进（X→Y 即向右转），车头 = 切线
        fx, fy = -math.sin(self.a), math.cos(self.a)
        spd = self.v if self.moving else 0.0
        self.seq += 1
        return dict(slot=slot, flags=flags | 128 | 2, seq=self.seq, time=ms_clock(), pos=[x, y, self.c[2]], fwd=[fx, fy, 0.0],
                    up=[0.0, 0.0, 1.0], vel=[fx * spd, fy * spd, 0.0], yaw=w if self.moving else 0.0, steer=8.0 if self.moving else 0.0,
                    thr=0.7 if self.moving else 0.0, rpm=5200 if self.moving else 900, gear=3 if self.moving else 1, lap=lap, dist=dist,
                    skid=0.0)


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
        self.start = now()

    def log(self, kind, **kw):
        self.events[kind] = self.events.get(kind, 0) + 1
        rec = dict(t=round(now() - self.start, 3), ev=kind, **kw)
        line = json.dumps(rec, ensure_ascii=False)
        if self.log_f:
            self.log_f.write(line + "\n")
            self.log_f.flush()
        if self.a.verbose or kind not in ("car",):
            print(line, flush=True)

    def recv_all(self):
        out = []
        while True:
            try:
                data, addr = self.sock.recvfrom(65536)
            except (BlockingIOError, InterruptedError):
                break
            except ConnectionResetError:
                continue
            if len(data) < 8 or data[:4] != b"APXD" or data[4] != PROTO:
                continue
            out.append((data[5], data[8:], addr))
        return out

    def send(self, addr, raw):
        try:
            self.sock.sendto(raw, addr)
        except OSError:
            pass

    def on_car(self, rec):
        self.remote[rec["slot"]] = (now(), rec)
        self.remote_count[rec["slot"]] = self.remote_count.get(rec["slot"], 0) + 1
        if self.remote_count[rec["slot"]] % 30 == 1:
            self.log("car", slot=rec["slot"], pos=[round(v, 2) for v in rec["pos"]], spd=round(math.hypot(*rec["vel"][:2]), 1),
                     lap=rec["lap"], flags=rec["flags"])


# ---------------------------------------------------------------- 房主
class Host(Peer):
    def __init__(self, args):
        super().__init__(args)
        bound = None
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
        self.room = dict(room=random.randint(1, 2 ** 31), rev=1, race=0, name=args.room or f"{self.name} 的房间", map=args.map,
                         mode=args.mode, laps=3, weather=0, phase="lobby", max=8)
        self.players = {0: dict(slot=0, token=0, name=self.name, car=self.car_id, paint=0, plat="py", ready=True, loaded="",
                                ping=0, finish_ms=-1, best_ms=-1, drift=0, rank=0, dnf=False, addr=None, heard=now(), car_rec=None,
                                car_t=0.0)}
        self.phase_t = now()
        self.go = 0.0
        self.end = 0.0
        self.first_fin = 0.0
        self.rounds_done = 0
        self.car = FakeCar(center=args.center, phase=0.0)
        self.log("host", port=bound, room=self.room["room"])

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
        if ph == "results":
            self.ranks()
        self.touch()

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
        d["players"] = [{k: v for k, v in p.items() if k not in ("token", "addr", "heard", "car_rec", "car_t")} for p in
                        sorted(self.players.values(), key=lambda p: p["slot"])]
        return d

    def run(self):
        self.dirty = True
        last_state = last_cars = 0.0
        last_tick = now()
        while True:
            t = now()
            dt, last_tick = t - last_tick, t
            for ptype, pl, addr in self.recv_all():
                self.handle(ptype, pl, addr)
            me = self.players[0]
            ph = self.room["phase"]
            # 自己的“车”
            if ph != "lobby":
                if ph == "loading" and me["loaded"] != self.room["map"]:
                    me["loaded"] = self.room["map"]
                    self.touch()
                self.car.moving = ph in ("race", "free")
                race_t = t - self.go if ph == "race" else 0.0
                lap = 1 + int(race_t // 20) if ph == "race" else 0
                flags = 1 if ph == "countdown" else 0
                if me["finish_ms"] >= 0:
                    flags |= 64
                me["car_rec"] = self.car.state(0, dt, lap=min(lap, 3), dist=race_t * self.car.v, flags=flags)
                me["car_t"] = t
                if ph == "race" and me["finish_ms"] < 0 and self.a.finish_after > 0 and race_t > self.a.finish_after:
                    me["finish_ms"] = int(race_t * 1000)
                    me["best_ms"] = int(race_t * 1000 / 3)
                    self.touch()
                    self.log("finish", ms=me["finish_ms"])
            # 超时
            for s in [s for s, p in self.players.items() if s != 0]:
                p = self.players[s]
                loading = ph == "loading" or (ph != "lobby" and p["loaded"] != self.room["map"])
                if t - p["heard"] > (30 if loading else 8):
                    self.log("timeout", slot=s)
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
            if self.dirty or t - last_state >= 0.5:
                raw = jpack(T["ROOM_STATE"], self.state_json())
                for p in self.players.values():
                    if p["addr"]:
                        self.send(p["addr"], raw)
                last_state, self.dirty = t, False
            if t - last_cars >= 1 / 30:
                last_cars = t
                recs = [p["car_rec"] for p in self.players.values() if p["car_rec"] and t - p["car_t"] < 2]
                if recs:
                    raw = pack(T["CARS"], bytes([len(recs)]) + b"".join(car_pack(r) for r in recs))
                    for p in self.players.values():
                        if p["addr"]:
                            self.send(p["addr"], raw)
            if self.a.quit_after and t - self.start > self.a.quit_after:
                break
            if self.a.rounds and self.rounds_done >= self.a.rounds and ph == "lobby" and t - self.phase_t > 3:
                break
            time.sleep(0.004)
        for _ in range(3):
            for p in self.players.values():
                if p["addr"]:
                    self.send(p["addr"], jpack(T["LEAVE"], dict(closed=True)))
        self.log("quit", rounds=self.rounds_done, remote_cars={str(k): v for k, v in self.remote_count.items()})

    def kick(self, s, why):
        p = self.players.pop(s, None)
        if p and p["addr"]:
            self.send(p["addr"], jpack(T["LEAVE"], dict(kick=True, reason=why)))
        self.log("kick", slot=s, why=why)
        self.touch()

    def by_addr(self, addr):
        for p in self.players.values():
            if p["addr"] == addr:
                return p
        return None

    def handle(self, ptype, pl, addr):
        t = now()
        if ptype == T["DISCOVER"]:
            self.send(addr, jpack(T["ROOM"], dict(room=self.room["room"], name=self.room["name"], host_name=self.name, map=self.room["map"],
                                                  mode=self.room["mode"], laps=3, phase=self.room["phase"], players=len(self.players),
                                                  max=8, c=CONTENT, port=self.port, plat="py")))
        elif ptype == T["JOIN"]:
            j = json.loads(pl.decode("utf-8"))
            tok = int(j.get("token", 0))
            for p in self.players.values():
                if p["slot"] != 0 and p["token"] == tok:
                    p["addr"], p["heard"] = addr, t
                    self.send(addr, jpack(T["JOIN_RESULT"], dict(ok=True, slot=p["slot"], token=tok)))
                    return
            why = None
            if j.get("c") != CONTENT:
                why = "version"
            elif self.room["phase"] not in ("lobby", "free"):
                why = "racing"
            elif len(self.players) >= 8:
                why = "full"
            if why:
                self.send(addr, jpack(T["JOIN_RESULT"], dict(ok=False, reason=why, token=tok)))
                self.log("reject", why=why)
                return
            s = next(i for i in range(1, 8) if i not in self.players)
            self.players[s] = dict(slot=s, token=tok, name=j.get("name", "?")[:16], car=j.get("car", "HeroCar"), paint=j.get("paint", 0),
                                   plat=j.get("plat", ""), ready=False, loaded="", ping=0, finish_ms=-1, best_ms=-1, drift=0, rank=0,
                                   dnf=False, addr=addr, heard=t, car_rec=None, car_t=0.0)
            self.send(addr, jpack(T["JOIN_RESULT"], dict(ok=True, slot=s, token=tok)))
            self.log("join", slot=s, name=self.players[s]["name"], plat=self.players[s]["plat"], addr="%s:%d" % addr)
            self.touch()
        elif ptype == T["PLAYER"]:
            j = json.loads(pl.decode("utf-8"))
            p = next((x for x in self.players.values() if x["slot"] != 0 and x["token"] == int(j.get("token", 0))), None)
            if not p:
                return
            p["heard"], p["addr"] = t, addr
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
                    for k in ("finish_ms", "best_ms", "drift"):
                        if j.get(k, p[k]) != p[k]:
                            p[k] = j[k]
                            ch = True
                            if k == "finish_ms":
                                self.log("remote_finish", slot=p["slot"], ms=p["finish_ms"])
            if ch:
                self.touch()
        elif ptype == T["CAR"] and len(pl) >= 60:
            p = self.by_addr(addr)
            if not p:
                return
            rec = car_unpack(pl[:60])
            rec["slot"] = p["slot"]
            p["heard"], p["car_rec"], p["car_t"] = t, rec, t
            self.on_car(rec)
        elif ptype == T["PING"] and len(pl) >= 4:
            self.send(addr, pack(T["PONG"], pl[:4] + struct.pack("<I", ms_clock())))
            p = self.by_addr(addr)
            if p:
                p["heard"] = t
        elif ptype == T["LEAVE"]:
            p = self.by_addr(addr)
            if p:
                self.log("leave", slot=p["slot"])
                self.players.pop(p["slot"], None)
                self.touch()


# ---------------------------------------------------------------- 客户端
class Client(Peer):
    def __init__(self, args):
        super().__init__(args)
        self.sock.bind(("0.0.0.0", 0))
        self.token = random.randint(1, 2 ** 31)
        self.slot = -1
        self.host = None
        self.room = {}
        self.race = 0
        self.loaded = ""
        self.ready = False
        self.finish = -1
        self.go = 0.0
        self.rtt = 0.0
        self.car = FakeCar(center=args.center, phase=math.pi)
        self.phases = []

    def targets(self):
        out = [("255.255.255.255", p) for p in range(BASE_PORT, BASE_PORT + NUM_PORTS)]
        out += [("127.0.0.1", p) for p in range(BASE_PORT, BASE_PORT + NUM_PORTS)]
        if self.a.target != "auto":
            ip, _, port = self.a.target.partition(":")
            out = [(ip, int(port) if port else BASE_PORT)]
        return out

    def run(self):
        t0 = now()
        last_disc = last_join = last_player = last_ping = last_car = 0.0
        last_heard = now()
        last_tick = now()
        seen_self = False
        while True:
            t = now()
            dt, last_tick = t - last_tick, t
            for ptype, pl, addr in self.recv_all():
                if self.host and addr == self.host:
                    last_heard = t
                if ptype == T["ROOM"] and not self.host:
                    j = json.loads(pl.decode("utf-8"))
                    self.log("room", name=j.get("name"), addr="%s:%d" % addr, plat=j.get("plat"), phase=j.get("phase"))
                    self.host = addr
                    last_heard = t
                elif ptype == T["JOIN_RESULT"] and addr == self.host and self.slot < 0:
                    j = json.loads(pl.decode("utf-8"))
                    if j.get("token") != self.token:
                        continue
                    if j.get("ok"):
                        self.slot = j["slot"]
                        self.log("joined", slot=self.slot)
                    else:
                        self.log("rejected", why=j.get("reason"))
                        return
                elif ptype == T["ROOM_STATE"] and addr == self.host and self.slot >= 0:
                    j = json.loads(pl.decode("utf-8"))
                    mine = [p for p in j.get("players", []) if p["slot"] == self.slot]
                    if not mine:
                        if seen_self:
                            self.log("kicked")
                            return
                        continue
                    seen_self = True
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
                    if ph in ("loading", "countdown", "race", "free") and self.loaded != j.get("map"):
                        self.loaded = j.get("map")      # 假装加载完了
                        last_player = 0
                    self.room = j
                elif ptype == T["CARS"] and addr == self.host and pl:
                    n = pl[0]
                    for i in range(n):
                        rec = car_unpack(pl[1 + i * 60: 61 + i * 60])
                        if rec["slot"] != self.slot:
                            self.on_car(rec)
                elif ptype == T["PONG"] and addr == self.host and len(pl) >= 8:
                    sent = struct.unpack("<I", pl[:4])[0] / 1000 + CLOCK0
                    r = (t - sent) * 1000
                    self.rtt = r if not self.rtt else self.rtt * 0.75 + r * 0.25
                elif ptype == T["LEAVE"] and addr == self.host:
                    j = json.loads(pl.decode("utf-8"))
                    self.log("host_left", **j)
                    return
            if not self.host:
                if t - last_disc > 1.5:
                    last_disc = t
                    for tgt in self.targets():
                        self.send(tgt, jpack(T["DISCOVER"], dict(c=CONTENT)))
                if t - t0 > self.a.find_timeout:
                    self.log("no_room")
                    return
            elif self.slot < 0:
                if t - last_join > 0.3:
                    last_join = t
                    self.send(self.host, jpack(T["JOIN"], dict(token=self.token, name=self.name, car=self.car_id, paint=1, plat="py", c=CONTENT)))
            else:
                ph = self.room.get("phase", "lobby")
                if ph == "lobby" and not self.ready and self.a.ready:
                    self.ready = True
                    last_player = 0
                if ph == "race" and self.finish < 0 and self.a.finish_after > 0 and t - self.go > self.a.finish_after:
                    self.finish = int((t - self.go) * 1000)
                    self.log("finish", ms=self.finish)
                    last_player = 0
                if t - last_player > 0.5:
                    last_player = t
                    self.send(self.host, jpack(T["PLAYER"], dict(slot=self.slot, token=self.token, race=self.race, name=self.name, car=self.car_id,
                                                                 paint=1, plat="py", ready=self.ready, loaded=self.loaded, ping=int(self.rtt),
                                                                 finish_ms=self.finish, best_ms=self.finish // 3 if self.finish > 0 else -1, drift=1234)))
                if t - last_ping > 1:
                    last_ping = t
                    self.send(self.host, pack(T["PING"], struct.pack("<I", ms_clock())))
                if ph != "lobby" and t - last_car >= 1 / 30:
                    last_car = t
                    self.car.moving = ph in ("race", "free")
                    race_t = t - self.go if ph == "race" else 0.0
                    flags = 1 if ph == "countdown" else 0
                    if self.finish >= 0:
                        flags |= 64
                    self.send(self.host, pack(T["CAR"], car_pack(self.car.state(self.slot, 1 / 30, lap=1 + int(race_t // 20) if ph == "race" else 0,
                                                                                dist=race_t * self.car.v, flags=flags))))
                if t - last_heard > (30 if self.room.get("phase") == "loading" else 8):
                    self.log("host_timeout")
                    return
                if self.a.leave_after_results and "results" in self.phases and self.room.get("phase") == "lobby":
                    break
            if self.a.quit_after and t - self.start > self.a.quit_after:
                break
            time.sleep(0.004)
        if self.host and self.slot >= 0:
            for _ in range(3):
                self.send(self.host, jpack(T["LEAVE"], dict(slot=self.slot, token=self.token)))
        self.log("quit", phases=self.phases, remote_cars={str(k): v for k, v in self.remote_count.items()})


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass
    ap = argparse.ArgumentParser()
    ap.add_argument("role", choices=["host", "join"])
    ap.add_argument("target", nargs="?", default="auto")
    ap.add_argument("--name", default="PyBot")
    ap.add_argument("--car", default="Goblin")
    ap.add_argument("--room", default="")
    ap.add_argument("--map", default="FujiSakura")
    ap.add_argument("--mode", default="race")
    ap.add_argument("--autostart", type=int, default=0)
    ap.add_argument("--rounds", type=int, default=1)
    ap.add_argument("--free-secs", type=float, default=0)
    ap.add_argument("--finish-after", type=float, default=0)
    ap.add_argument("--quit-after", type=float, default=0)
    ap.add_argument("--find-timeout", type=float, default=30)
    ap.add_argument("--ready", action="store_true")
    ap.add_argument("--leave-after-results", action="store_true")
    ap.add_argument("--center", type=lambda s: [float(v) for v in s.split(",")], default=[0.0, 0.0, 0.0])
    ap.add_argument("--log", default="")
    ap.add_argument("--expect", default="", help="逗号分隔的事件名，全部出现才返回 0")
    ap.add_argument("--verbose", action="store_true")
    a = ap.parse_args()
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
