#!/usr/bin/env python3
"""APEX DRIFT 联网房间中转服务器（协议见同目录 RELAY_PROTOCOL.md，v1）。只用 Python 3 标准库。

  python3 apex_relay.py --ws-port 4340 --udp-port 47850 [--advertise-udp]

WebSocket 只听本机（Caddy 终结 TLS，把 /apexdrift/ws 转过来）；UDP 听所有地址，--advertise-udp 时才在 WELCOME
里告诉客户端（阿里云控制台防火墙放行了才有用）。中转只转发房间里的 LAN v2 包，不懂游戏规则，房主判定一切；
唯一的例外是 v2.13 的举报（REPORT，规格 Tools/SPEC_v2.13.md §4.4）：房间里多数客户端举报房主作弊就关房。
"""
from __future__ import annotations

import argparse
import asyncio
import base64
import collections
import hashlib
import json
import math
import secrets
import signal
import struct
import time

MAGIC = b"\xe7AR"
VER = 1
WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
CODE_CHARS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
MAX_FRAME = 1210          # UDP 一帧：加上 IP/UDP 头 1238 字节 < 1280（手机网络常丢分片，宁小勿大）
MAX_DATA = 1200           # UDP 里 DATA 的负载
MAX_FRAME_WS = 16384      # WebSocket 一帧：8 人房间的 ROOM_STATE 会超过 1400，大包走 WebSocket
MAX_DATA_WS = 16000
MAX_JSON = 1024
UDP_HELLO_MIN = 96
UDP_FRESH = 2.0           # 这么久没收到客户端的 UDP 包，就改走 WebSocket 发给它

# 客户端 → 服务器（REPORT 0x0D：v2.13 举报房主作弊）
HELLO, OPEN, LIST, JOIN, DATA, LEAVE, PING, ROOM, KICK, UDP_HELLO, UDP_ACK, UDP_OFF, REPORT = range(1, 14)
# 服务器 → 客户端
WELCOME, OPENED, ROOMS, JOINED, S_DATA, PEER, PONG, CLOSED, ERROR, UDP_CHAL, UDP_OK = range(0x81, 0x8C)


def frame(op: int, body: bytes = b"") -> bytes:
    return MAGIC + bytes((VER, op)) + body


def jframe(op: int, obj) -> bytes:
    return frame(op, json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))


def ms() -> int:
    return int(time.monotonic() * 1000) & 0xFFFFFFFF


def clean(v, n: int = 24) -> str:
    s = "" if v is None else str(v)
    return "".join(ch for ch in s if ch.isprintable())[:n]


def log(msg: str):
    print(time.strftime("%m-%d %H:%M:%S"), msg, flush=True)


def unmask(data: bytes, key: bytes) -> bytes:
    n = len(data)
    if not n:
        return data
    k = (key * (n // 4 + 1))[:n]
    return (int.from_bytes(data, "little") ^ int.from_bytes(k, "little")).to_bytes(n, "little")


class Bucket:
    __slots__ = ("rate", "burst", "level", "t")

    def __init__(self, rate: float, burst: float):
        self.rate, self.burst, self.level, self.t = rate, burst, burst, time.monotonic()

    def take(self, n: float = 1.0) -> bool:
        now = time.monotonic()
        self.level = min(self.burst, self.level + (now - self.t) * self.rate)
        self.t = now
        if self.level >= n:
            self.level -= n
            return True
        return False


class Session:
    def __init__(self, relay: "Relay", ip: str):
        self.sid = relay.next_sid()
        self.tok = secrets.token_hex(8)
        self.ip = ip
        self.name = self.plat = self.c = ""
        self.proto = 0
        self.ws: WsConn | None = None
        self.udp = None
        self.udp_last = 0.0
        self.udp_nonce = None
        self.udp_pending = None
        self.room: Room | None = None
        self.peer = -1
        self.last = time.monotonic()
        self.detached = None
        self.pending: list[bytes] = []
        self.over = None
        self.cooldown = 0.0   # 当房主时因多数玩家举报被关房：到这个时刻前不能再 OPEN（规格13 §4.4）
        self.set_rate(relay.cfg.rate)

    def set_rate(self, r):
        self.fb = Bucket(r[0], r[1])
        self.bb = Bucket(r[2], r[3])


class Room:
    def __init__(self, code: str, host: Session, info: dict):
        self.code = code
        self.host = host
        self.members = {0: host}
        self.info = info
        self.proto = host.proto
        self.c = host.c
        self.banned_tok: set[str] = set()
        self.banned_ip: set[str] = set()
        self.reports: dict[int, float] = {}   # 举报过房主的会话 sid -> 举报时刻（一个会话在一个房间只算一次）


ROOM_STR = {"name": 24, "map": 32, "mode": 16, "phase": 16}
ROOM_INT = {"laps": (0, 99), "max": (2, 8)}
ROOM_BOOL = ("items", "private", "lock", "chaos")


def room_info(j: dict, base: dict | None = None) -> dict:
    info = dict(base or {"name": "", "map": "", "mode": "", "phase": "lobby", "laps": 0, "items": False,
                         "max": 8, "private": False, "lock": False, "chaos": False})
    for k, n in ROOM_STR.items():
        if k in j:
            info[k] = clean(j[k], n)
    for k, (lo, hi) in ROOM_INT.items():
        if k in j:
            try:
                info[k] = max(lo, min(hi, int(j[k])))
            except (TypeError, ValueError):
                pass
    for k in ROOM_BOOL:
        if k in j:
            info[k] = bool(j[k])
    return info


class WsConn:
    def __init__(self, relay: "Relay", reader, writer, ip: str):
        self.relay, self.reader, self.writer, self.ip = relay, reader, writer, ip
        self.session: Session | None = None
        self.closed = False

    def send(self, data: bytes, rt: bool = False):
        if self.closed:
            return
        tr = self.writer.transport
        if tr is None or tr.is_closing():
            self.closed = True
            return
        size = tr.get_write_buffer_size()
        if rt and size > 64 * 1024:
            self.relay.stat["drop_slow"] += 1
            return
        if size > 1024 * 1024:
            self.close(1008)
            return
        n = len(data)
        if n < 126:
            hdr = bytes((0x82, n))
        elif n < 65536:
            hdr = bytes((0x82, 126)) + struct.pack(">H", n)
        else:
            hdr = bytes((0x82, 127)) + struct.pack(">Q", n)
        self.writer.write(hdr + data)

    def close(self, code: int = 1000):
        if self.closed:
            return
        self.closed = True
        try:
            self.writer.write(bytes((0x88, 2)) + struct.pack(">H", code))
            self.writer.close()
        except Exception:
            pass


class UdpProto(asyncio.DatagramProtocol):
    def __init__(self, relay: "Relay"):
        self.relay = relay

    def datagram_received(self, data, addr):
        try:
            self.relay.on_udp(data, addr)
        except Exception as e:  # 一个坏包不能拖垮服务
            self.relay.stat["udp_err"] += 1
            log(f"UDP 处理出错：{type(e).__name__}: {e}")

    def error_received(self, exc):
        pass


class Relay:
    def __init__(self, cfg):
        self.cfg = cfg
        self.sessions: dict[int, Session] = {}
        self.by_tok: dict[str, Session] = {}
        self.udp_addr: dict[tuple, Session] = {}
        self.rooms: dict[str, Room] = {}
        self.ip_n: collections.Counter = collections.Counter()
        self.stat: collections.Counter = collections.Counter()
        self.adv_udp = cfg.udp_port if (cfg.udp_port and cfg.advertise_udp) else 0
        self.udp_tr = None
        self.udp_reply = Bucket(200, 400)
        self.t0 = time.monotonic()
        self._sid = 0

    def next_sid(self) -> int:
        self._sid += 1
        return self._sid

    def health(self) -> dict:
        return {"ok": True, "ver": VER, "rooms": len(self.rooms), "sessions": len(self.sessions),
                "udp": self.adv_udp, "uptime": int(time.monotonic() - self.t0)}

    # ---------------------------------------------------------------- 发送
    def send(self, s: Session, data: bytes, rt: bool = False):
        if rt and len(data) <= MAX_FRAME and s.udp is not None and self.udp_tr is not None and time.monotonic() - s.udp_last < UDP_FRESH:
            self.udp_tr.sendto(data, s.udp)
            self.stat["out_udp"] += 1
        elif s.ws is not None:
            s.ws.send(data, rt)
            self.stat["out_ws"] += 1
        elif not rt and s.detached is not None and len(s.pending) < 32:
            s.pending.append(data)

    def ctl(self, s: Session, op: int, obj: dict):
        self.send(s, jframe(op, obj))

    def err(self, s: Session, e: str, op: int):
        self.ctl(s, ERROR, {"e": e, "op": op})

    # ---------------------------------------------------------------- WebSocket
    async def ws_client(self, reader, writer):
        peer = writer.get_extra_info("peername")
        try:
            head = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), 10)
            lines = head.decode("latin-1").split("\r\n")
            method, target = lines[0].split(" ")[:2]
            hdrs = {}
            for ln in lines[1:]:
                if ":" in ln:
                    k, v = ln.split(":", 1)
                    hdrs[k.strip().lower()] = v.strip()
        except Exception:
            writer.close()
            return
        path = target.split("?", 1)[0]
        if method == "GET" and path in ("/health", "/relay/health", "/apexdrift/relay/health"):
            body = json.dumps(self.health()).encode()
            writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n"
                         b"Content-Length: %d\r\nConnection: close\r\n\r\n" % len(body) + body)
            await self._close_quietly(writer)
            return
        key = hdrs.get("sec-websocket-key", "")
        if method != "GET" or path not in ("/ws", "/apexdrift/ws") or "websocket" not in hdrs.get("upgrade", "").lower() or not key:
            writer.write(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
            await self._close_quietly(writer)
            return
        # Caddy 在 X-Forwarded-For 最后追加它看到的真实来源地址
        ip = hdrs.get("x-forwarded-for", "").split(",")[-1].strip() or (peer[0] if peer else "?")
        accept = base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest()).decode()
        writer.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                      f"Sec-WebSocket-Accept: {accept}\r\n\r\n").encode())
        conn = WsConn(self, reader, writer, ip)
        try:
            await self.ws_loop(conn)
        except (asyncio.IncompleteReadError, ConnectionError, OSError):
            pass
        except Exception as e:
            log(f"WebSocket 处理出错：{type(e).__name__}: {e}")
        finally:
            conn.close()
            self.detach(conn)

    async def _close_quietly(self, writer):
        try:
            await asyncio.wait_for(writer.drain(), 5)
        except Exception:
            pass
        writer.close()

    async def ws_loop(self, conn: WsConn):
        r = conn.reader
        buf, frag = b"", 0
        while not conn.closed:
            try:
                h = await asyncio.wait_for(r.readexactly(2), self.cfg.idle if conn.session else 10.0)
            except asyncio.TimeoutError:
                s = conn.session
                if s is not None and time.monotonic() - s.last < self.cfg.idle:
                    continue  # 这段时间走的是 UDP
                conn.close(1001)
                return
            b0, b1 = h
            fin, op, n = b0 & 0x80, b0 & 0x0F, b1 & 0x7F
            if not (b1 & 0x80) or (b0 & 0x70):  # 客户端帧必须掩码；不支持扩展
                conn.close(1002)
                return
            if n == 126:
                n = struct.unpack(">H", await r.readexactly(2))[0]
            elif n == 127:
                n = struct.unpack(">Q", await r.readexactly(8))[0]
            if n > MAX_FRAME_WS:
                conn.close(1009)
                return
            key = await r.readexactly(4)
            payload = unmask(await r.readexactly(n), key) if n else b""
            if op >= 0x8:
                if not fin or n > 125:
                    conn.close(1002)
                    return
                if op == 0x8:
                    conn.close(1000)
                    return
                if op == 0x9 and not conn.closed:
                    conn.writer.write(bytes((0x8A, n)) + payload)
                continue
            if op == 0x0:
                if not frag:
                    conn.close(1002)
                    return
                buf += payload
            elif op in (0x1, 0x2):
                if frag:
                    conn.close(1002)
                    return
                frag, buf = op, payload
            else:
                conn.close(1002)
                return
            if len(buf) > MAX_FRAME_WS:
                conn.close(1009)
                return
            if not fin:
                continue
            kind, msg, frag, buf = frag, buf, 0, b""
            if kind != 0x2:
                conn.close(1003)
                return
            self.on_ws_frame(conn, msg)

    def on_ws_frame(self, conn: WsConn, msg: bytes):
        if conn.session is not None:
            self.on_frame(conn.session, msg, udp=False)
            return
        if len(msg) < 5 or msg[:3] != MAGIC:
            conn.close(1002)
            return
        if msg[3] != VER:
            conn.send(jframe(ERROR, {"e": "relay_version", "op": msg[4]}))
            conn.close(1002)
            return
        if msg[4] != HELLO:
            conn.send(jframe(ERROR, {"e": "bad", "op": msg[4]}))
            conn.close(1002)
            return
        self.on_hello(conn, msg[5:])

    def on_hello(self, conn: WsConn, body: bytes):
        j = self.parse_json(body)
        if j is None:
            conn.send(jframe(ERROR, {"e": "bad", "op": HELLO}))
            conn.close(1002)
            return
        now = time.monotonic()
        old = self.by_tok.get(j.get("resume")) if isinstance(j.get("resume"), str) else None
        if old is not None:
            if old.ws is not None and old.ws is not conn:  # 旧连接还没发现断了：让位
                prev, old.ws = old.ws, None
                prev.session = None
                prev.close(4000)
            if old.ip != conn.ip:
                self.ip_dec(old.ip)
                old.ip = conn.ip
                self.ip_n[conn.ip] += 1
            old.ws, conn.session = conn, old
            old.detached, old.last = None, now
            w = {"sid": old.sid, "tok": old.tok, "udp": self.adv_udp, "resumed": True, "max_data": MAX_DATA_WS, "max_udp": MAX_DATA}
            if old.room is not None:
                w.update(code=old.room.code, peer=old.peer)
            conn.send(jframe(WELCOME, w))
            for d in old.pending:
                conn.send(d)
            old.pending.clear()
            self.stat["resumed"] += 1
            return
        if len(self.sessions) >= self.cfg.max_sessions or self.ip_n[conn.ip] >= self.cfg.per_ip:
            conn.send(jframe(ERROR, {"e": "limit", "op": HELLO}))
            conn.close(1013)
            self.stat["refused"] += 1
            return
        s = Session(self, conn.ip)
        s.name, s.plat, s.c = clean(j.get("name")), clean(j.get("plat"), 12), clean(j.get("c"), 16)
        try:
            s.proto = int(j.get("proto") or 0)
        except (TypeError, ValueError):
            s.proto = 0
        self.sessions[s.sid] = s
        self.by_tok[s.tok] = s
        self.ip_n[s.ip] += 1
        s.ws, conn.session = conn, s
        conn.send(jframe(WELCOME, {"sid": s.sid, "tok": s.tok, "udp": self.adv_udp, "resumed": False,
                                   "max_data": MAX_DATA_WS, "max_udp": MAX_DATA}))
        self.stat["hello"] += 1

    def detach(self, conn: WsConn):
        s, conn.session = conn.session, None
        if s is not None and s.ws is conn:
            s.ws = None
            s.detached = time.monotonic()

    # ---------------------------------------------------------------- UDP
    def on_udp(self, data: bytes, addr):
        if len(data) < 5 or len(data) > MAX_FRAME or data[:3] != MAGIC or data[3] != VER:
            return
        op = data[4]
        s = self.udp_addr.get(addr)
        if s is not None and op in (DATA, PING):
            self.on_frame(s, data, udp=True)
            return
        if op == UDP_HELLO:
            if len(data) < UDP_HELLO_MIN or not self.udp_reply.take():
                return
            j = self.parse_json(data[5:])
            s2 = self.by_tok.get(j.get("tok")) if j else None
            if s2 is None:
                return
            # 同一个地址重试 / 已握手过：发同一个挑战；新地址（换了网络）：新挑战，旧地址在新地址握手成功前照常用
            if not (s2.udp_nonce and addr in (s2.udp, s2.udp_pending)):
                s2.udp_nonce, s2.udp_pending = secrets.token_hex(6), addr
            self.udp_tr.sendto(jframe(UDP_CHAL, {"n": s2.udp_nonce}), addr)  # 比请求短：不放大
        elif op == UDP_ACK:
            j = self.parse_json(data[5:])
            s2 = self.by_tok.get(j.get("tok")) if j else None
            if s2 is None or not s2.udp_nonce or j.get("n") != s2.udp_nonce:
                return
            if s2.udp == addr:  # UDP_OK 丢了，客户端重发 ACK
                self.udp_tr.sendto(frame(UDP_OK, b"{}"), addr)
                return
            if s2.udp_pending != addr or not self.udp_reply.take():
                return
            if s2.udp is not None and self.udp_addr.get(s2.udp) is s2:
                del self.udp_addr[s2.udp]
            s2.udp, s2.udp_pending, s2.udp_last = addr, None, time.monotonic()
            self.udp_addr[addr] = s2
            self.udp_tr.sendto(frame(UDP_OK, b"{}"), addr)
            self.stat["udp_ok"] += 1

    # ---------------------------------------------------------------- 帧处理
    @staticmethod
    def parse_json(body: bytes):
        if len(body) > MAX_JSON:
            return None
        try:
            j = json.loads(bytes(body).decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            return None
        return j if isinstance(j, dict) else None

    def on_frame(self, s: Session, buf: bytes, udp: bool):
        if len(buf) < 5 or buf[:3] != MAGIC or len(buf) > (MAX_FRAME if udp else MAX_FRAME_WS):
            self.stat["bad"] += 1
            return
        if buf[3] != VER:
            if not udp:
                self.err(s, "relay_version", buf[4])
            return
        now = time.monotonic()
        s.last = now
        if udp:
            s.udp_last = now
        if not (s.fb.take() and s.bb.take(len(buf))):
            self.stat["drop_rate"] += 1
            if s.over is None:
                s.over = now
            elif now - s.over > self.cfg.over_kick:
                self.stat["kick_rate"] += 1
                self.kill(s, "limit")
            return
        s.over = None
        self.stat["in_udp" if udp else "in_ws"] += 1
        op = buf[4]
        if op == DATA:
            self.on_data(s, buf, udp)
            return
        if op == PING:
            if len(buf) >= 9:
                pong = frame(PONG, bytes(buf[5:9]) + struct.pack("<I", ms()))
                if udp:
                    self.udp_tr.sendto(pong, s.udp)
                elif s.ws is not None:
                    s.ws.send(pong, True)
            return
        if udp:
            return  # 其余操作只走 WebSocket
        j = self.parse_json(buf[5:])
        if j is None:
            self.err(s, "bad", op)
            return
        h = {OPEN: self.op_open, LIST: self.op_list, JOIN: self.op_join, LEAVE: self.op_leave,
             ROOM: self.op_room, KICK: self.op_kick, UDP_OFF: self.op_udp_off, REPORT: self.op_report}.get(op)
        if h is not None:
            h(s, j)
        elif op != HELLO:  # 重复的 HELLO 不理
            self.err(s, "bad", op)

    def on_data(self, s: Session, buf: bytes, udp: bool = False):
        r = s.room
        if r is None or len(buf) < 7:
            return
        to, payload = buf[5], bytes(buf[6:])
        if len(payload) > (MAX_DATA if udp else MAX_DATA_WS):
            self.stat["drop_big"] += 1
            return
        if s.peer == 0:
            out = frame(S_DATA, b"\x00" + payload)
            if to == 255:
                for p, m in r.members.items():
                    if p:
                        self.send(m, out, rt=True)
            elif to and to in r.members:
                self.send(r.members[to], out, rt=True)
        elif to == 0:  # 星形：客户端只能发给房主
            self.send(r.host, frame(S_DATA, bytes((s.peer,)) + payload), rt=True)

    def op_open(self, s: Session, j: dict):
        # 刚因为多数玩家举报作弊被关了房（规格13 §4.4）：这个会话 10 分钟内不能再建房
        if time.monotonic() < s.cooldown:
            self.stat["open_cooldown"] += 1
            return self.err(s, "cooldown", OPEN)
        if s.room is not None:  # 自愈：客户端以为自己已经离开了（比如断线时没发出去的 LEAVE），先离开旧房间
            self.leave_room(s, "left")
        mine = sum(1 for r in self.rooms.values() if r.host.ip == s.ip)
        if len(self.rooms) >= self.cfg.max_rooms or mine >= self.cfg.rooms_per_ip:
            return self.err(s, "limit", OPEN)
        while True:
            code = "".join(secrets.choice(CODE_CHARS) for _ in range(4))
            if code not in self.rooms:
                break
        info = room_info(j)
        info["max"] = min(info["max"], self.cfg.max_players)
        r = Room(code, s, info)
        self.rooms[code] = r
        s.room, s.peer = r, 0
        s.set_rate(self.cfg.host_rate)
        self.ctl(s, OPENED, {"code": code})
        self.stat["rooms_opened"] += 1

    def op_list(self, s: Session, _j: dict):
        out = []
        for r in self.rooms.values():
            if r.info["private"] or r.proto != s.proto or r.c != s.c:
                continue
            i = r.info
            out.append({"code": r.code, "name": i["name"], "host": r.host.name, "map": i["map"], "mode": i["mode"],
                        "laps": i["laps"], "items": i["items"], "players": len(r.members), "max": i["max"],
                        "phase": i["phase"], "lock": i["lock"], "chaos": i["chaos"]})
            if len(out) >= 50:
                break
        self.ctl(s, ROOMS, {"rooms": out})

    def op_join(self, s: Session, j: dict):
        code = clean(j.get("code"), 8).strip().upper()
        if s.room is not None:
            if s.room.code == code:  # 重复的 JOIN（回包丢了重发）：原样回 JOINED，peer 不变
                return self.ctl(s, JOINED, {"code": code, "peer": s.peer, "host": s.room.host.name})
            self.leave_room(s, "left")  # 自愈：换房间，先离开旧的
        r = self.rooms.get(code)
        e = None
        if r is None:
            e = "no_room"
        elif r.proto != s.proto or r.c != s.c:
            e = "version"
        elif s.tok in r.banned_tok or s.ip in r.banned_ip:
            e = "banned"
        elif r.info["lock"]:
            e = "locked"
        elif len(r.members) >= r.info["max"]:
            e = "full"
        if e:
            return self.err(s, e, JOIN)
        peer = next(i for i in range(1, 8) if i not in r.members)
        r.members[peer] = s
        s.room, s.peer = r, peer
        self.ctl(s, JOINED, {"code": r.code, "peer": peer, "host": r.host.name})
        self.ctl(r.host, PEER, {"peer": peer, "in": True, "name": s.name, "plat": s.plat})
        self.stat["joins"] += 1

    def op_leave(self, s: Session, _j: dict):
        self.leave_room(s, "left")

    def op_report(self, s: Session, j: dict):
        """举报自己所在房间的房主作弊（规格13 §4.4，客户端查房主到 20 分时在 LEAVE 之前发）。
        不在房间里的、房主自己发的都不理，不回应；一个会话在一个房间只算一次。按举报这一刻算：房间里 60 秒内举报过的不同客户端
        （举报完已经离开的也算，规格13 §4.2 里举报的人马上就离开）≥ max(1, ceil(当前客户端数 / 2)) → 关房：所有成员（含房主）
        收到 CLOSED {"why":"host_cheat"}，房主的这个会话 10 分钟内不能再 OPEN。日志只记计数"""
        r = s.room
        if r is None or s.peer == 0 or s.sid in r.reports:
            return
        now = time.monotonic()
        r.reports[s.sid] = now
        self.stat["reports"] += 1
        n = sum(1 for t in r.reports.values() if now - t <= self.cfg.report_window)
        clients = len(r.members) - 1
        if n >= max(1, math.ceil(clients / 2)):
            r.host.cooldown = now + self.cfg.cheat_cooldown
            self.close_room(r, "host_cheat")
            self.stat["closed_host_cheat"] += 1
            log(f"房间因多数玩家举报房主作弊关闭（举报 {n}，客户端 {clients}）")

    def op_udp_off(self, s: Session, _j: dict):
        # 客户端发现下行 UDP 收不到了：立刻全部改走 WebSocket（不用等 UDP_FRESH），之后它会重新做 UDP 握手
        if s.udp is not None and self.udp_addr.get(s.udp) is s:
            del self.udp_addr[s.udp]
        s.udp, s.udp_nonce, s.udp_pending = None, None, None
        self.stat["udp_off"] += 1

    def op_room(self, s: Session, j: dict):
        if s.room is None or s.peer != 0:
            return self.err(s, "not_host", ROOM)
        r = s.room
        r.info = room_info(j, r.info)
        r.info["max"] = max(len(r.members), min(r.info["max"], self.cfg.max_players))

    def op_kick(self, s: Session, j: dict):
        if s.room is None or s.peer != 0:
            return self.err(s, "not_host", KICK)
        try:
            peer = int(j.get("peer"))
        except (TypeError, ValueError):
            return self.err(s, "bad", KICK)
        r = s.room
        m = r.members.get(peer)
        if peer == 0 or m is None:
            return
        if j.get("ban"):
            r.banned_tok.add(m.tok)
        if j.get("ban") == "ip":
            r.banned_ip.add(m.ip)
        del r.members[peer]
        m.room, m.peer = None, -1
        m.set_rate(self.cfg.rate)
        self.ctl(m, CLOSED, {"why": "kicked"})
        self.ctl(s, PEER, {"peer": peer, "in": False, "why": "kicked"})
        self.stat["kicks"] += 1

    # ---------------------------------------------------------------- 离开 / 清理
    def leave_room(self, s: Session, why: str):
        r = s.room
        if r is None:
            return
        if s.peer == 0:
            self.close_room(r, "host_left" if why == "left" else "host_timeout", skip=s)
        else:
            r.members.pop(s.peer, None)
            self.ctl(r.host, PEER, {"peer": s.peer, "in": False, "why": why})
        s.room, s.peer = None, -1
        s.set_rate(self.cfg.rate)

    def close_room(self, r: Room, why: str, skip: Session | None = None):
        for m in list(r.members.values()):
            m.room, m.peer = None, -1
            m.set_rate(self.cfg.rate)
            if m is not skip:
                self.ctl(m, CLOSED, {"why": why})
        r.members.clear()
        self.rooms.pop(r.code, None)

    def ip_dec(self, ip: str):
        self.ip_n[ip] -= 1
        if self.ip_n[ip] <= 0:
            del self.ip_n[ip]

    def kill(self, s: Session, why: str):
        if self.sessions.pop(s.sid, None) is None:
            return
        self.by_tok.pop(s.tok, None)
        if s.udp is not None and self.udp_addr.get(s.udp) is s:
            del self.udp_addr[s.udp]
        self.leave_room(s, why)
        self.ip_dec(s.ip)
        if s.ws is not None:
            c, s.ws = s.ws, None
            c.session = None
            c.close(1008 if why == "limit" else 1000)

    async def ticker(self):
        last_log = time.monotonic()
        while True:
            await asyncio.sleep(0.5)
            now = time.monotonic()
            for s in list(self.sessions.values()):
                if s.ws is None:
                    if s.detached is not None and now - s.detached > self.cfg.resume:
                        self.kill(s, "timeout")
                elif now - s.last > self.cfg.idle:
                    s.ws.close(1001)  # ws_loop 结束后进入“等续上”
                if s.udp is not None and now - s.udp_last > 120:
                    if self.udp_addr.get(s.udp) is s:
                        del self.udp_addr[s.udp]
                    s.udp = None
            if now - last_log >= self.cfg.log_every:
                last_log = now
                if self.stat:
                    log(f"rooms={len(self.rooms)} sessions={len(self.sessions)} " +
                        " ".join(f"{k}={v}" for k, v in sorted(self.stat.items())))
                    self.stat.clear()

    def shutdown(self):
        for r in list(self.rooms.values()):
            self.close_room(r, "server")
        for s in list(self.sessions.values()):
            if s.ws is not None:
                s.ws.close(1001)


async def main_async(cfg):
    relay = Relay(cfg)
    loop = asyncio.get_running_loop()
    srv = await asyncio.start_server(relay.ws_client, cfg.ws_host, cfg.ws_port, limit=16384)
    if cfg.udp_port:
        relay.udp_tr, _ = await loop.create_datagram_endpoint(lambda: UdpProto(relay), local_addr=(cfg.udp_host, cfg.udp_port))
    tick = asyncio.create_task(relay.ticker())
    stop = asyncio.Event()
    for sig in (signal.SIGTERM, signal.SIGINT):
        try:
            loop.add_signal_handler(sig, stop.set)
        except (NotImplementedError, RuntimeError, AttributeError, ValueError):
            pass
    log(f"启动：WebSocket {cfg.ws_host}:{cfg.ws_port}，UDP {cfg.udp_host}:{cfg.udp_port}"
        f"（{'告诉客户端' if relay.adv_udp else '不告诉客户端'}）")
    print("READY", flush=True)
    await stop.wait()
    log("停止")
    relay.shutdown()
    srv.close()
    tick.cancel()
    await asyncio.sleep(0.3)


def parse_args(argv=None):
    ap = argparse.ArgumentParser(description="APEX DRIFT 联网房间中转")
    ap.add_argument("--ws-host", default="127.0.0.1")
    ap.add_argument("--ws-port", type=int, default=4340)
    ap.add_argument("--udp-host", default="0.0.0.0")
    ap.add_argument("--udp-port", type=int, default=47850, help="0 = 不开 UDP")
    ap.add_argument("--advertise-udp", action="store_true", help="在 WELCOME 里告诉客户端 UDP 端口（防火墙放行后再开）")
    ap.add_argument("--resume", type=float, default=15.0, help="断线后等续上的秒数")
    ap.add_argument("--idle", type=float, default=20.0, help="多少秒收不到帧就断开")
    ap.add_argument("--max-sessions", type=int, default=600)
    ap.add_argument("--max-rooms", type=int, default=80)
    ap.add_argument("--per-ip", type=int, default=6)
    ap.add_argument("--rooms-per-ip", type=int, default=2)
    ap.add_argument("--log-every", type=float, default=600.0)
    ap.add_argument("--report-window", type=float, default=60.0, help="举报房主：多少秒内的举报一起算（规格13 §4.4）")
    ap.add_argument("--cheat-cooldown", type=float, default=600.0, help="因多数玩家举报被关房的房主多少秒内不能再建房")
    cfg = ap.parse_args(argv)
    cfg.max_players = 8
    cfg.rate = (90, 180, 128 * 1024, 256 * 1024)        # 帧/秒、帧突发、字节/秒、字节突发
    cfg.host_rate = (400, 800, 512 * 1024, 1024 * 1024)
    cfg.over_kick = 10.0
    return cfg


if __name__ == "__main__":
    try:
        asyncio.run(main_async(parse_args()))
    except KeyboardInterrupt:
        pass
