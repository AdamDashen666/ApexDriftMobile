#!/usr/bin/env python3
"""APEX DRIFT 中转协议（RELAY_PROTOCOL.md）的参考客户端和测试。只用标准库。

  python relay_client.py selftest                       # 本机起一个 apex_relay.py，跑全部场景
  python relay_client.py smoke --url wss://8.148.152.154/apexdrift/ws [--udp-host 8.148.152.154]
                               [--proxy http://127.0.0.1:7910] [--connect-host 127.0.0.1] [--insecure]
"""
from __future__ import annotations

import argparse
import asyncio
import base64
import collections
import hashlib
import json
import os
import socket
import ssl
import struct
import subprocess
import sys
import time
import urllib.request
from pathlib import Path
from urllib.parse import urlparse

MAGIC = b"\xe7AR"
VER = 1
HELLO, OPEN, LIST, JOIN, DATA, LEAVE, PING, ROOM, KICK, UDP_HELLO, UDP_ACK, UDP_OFF, REPORT = range(1, 14)
WELCOME, OPENED, ROOMS, JOINED, S_DATA, PEER, PONG, CLOSED, ERROR, UDP_CHAL, UDP_OK = range(0x81, 0x8C)
WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


def frame(op, body=b""):
    return MAGIC + bytes((VER, op)) + body


def jframe(op, obj):
    return frame(op, json.dumps(obj, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))


def now_ms():
    return int(time.monotonic() * 1000) & 0xFFFFFFFF


def mask_bytes(data, key):
    n = len(data)
    if not n:
        return data
    k = (key * (n // 4 + 1))[:n]
    return (int.from_bytes(data, "little") ^ int.from_bytes(k, "little")).to_bytes(n, "little")


class _Udp(asyncio.DatagramProtocol):
    def __init__(self, cl):
        self.cl = cl

    def datagram_received(self, data, addr):
        self.cl._dispatch(data, "udp")

    def error_received(self, exc):
        pass


class Client:
    def __init__(self, name="py", proto=2, c="2.13", plat="py", keepalive=True):
        self.name, self.proto, self.c, self.plat = name, proto, c, plat
        self.keepalive = keepalive
        self.ctrl = asyncio.Queue()
        self.data = asyncio.Queue()
        self.events = asyncio.Queue()
        self.pongs = asyncio.Queue()
        self.stats = collections.Counter()
        self.tok = None
        self.welcome = None
        self.closed = False
        self.udp_tr = None
        self.udp_ok = asyncio.Event()
        self.writer = None

    # ---------------------------------------------------------------- 连接
    async def connect(self, url, proxy=None, connect_host=None, insecure=False, timeout=8.0):
        u = urlparse(url)
        secure = u.scheme == "wss"
        host, port, path = u.hostname, u.port or (443 if secure else 80), u.path or "/"
        ctx = None
        if secure:
            ctx = ssl.create_default_context()
            if insecure:
                ctx.check_hostname = False
                ctx.verify_mode = ssl.CERT_NONE
        if proxy:  # HTTP CONNECT（比如 Clash 的直连入口），隧道建好后再握 TLS
            p = urlparse(proxy)
            sock = await asyncio.get_running_loop().run_in_executor(None, self._connect_tunnel, p.hostname, p.port, host, port, timeout)
            reader, writer = await asyncio.wait_for(
                asyncio.open_connection(sock=sock, ssl=ctx, server_hostname=host if secure else None), timeout)
        else:
            reader, writer = await asyncio.wait_for(
                asyncio.open_connection(connect_host or host, port, ssl=ctx, server_hostname=host if secure else None), timeout)
        key = base64.b64encode(os.urandom(16)).decode()
        writer.write((f"GET {path} HTTP/1.1\r\nHost: {host}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                      f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\nUser-Agent: apex-relay-test\r\n\r\n").encode())
        head = await asyncio.wait_for(reader.readuntil(b"\r\n\r\n"), timeout)
        status = head.split(b"\r\n", 1)[0]
        want = base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest())
        if b" 101" not in status or want not in head:
            raise RuntimeError(f"WebSocket 握手失败：{status.decode('latin-1')}")
        self.reader, self.writer = reader, writer
        self.task = asyncio.create_task(self._read_loop())
        if self.keepalive:
            self.ka = asyncio.create_task(self._keepalive())

    async def _keepalive(self):
        while not self.closed:
            await asyncio.sleep(1.0)
            if self.tok and not self.closed:
                self.send(frame(PING, struct.pack("<I", 0)))

    @staticmethod
    def _connect_tunnel(phost, pport, host, port, timeout):
        s = socket.create_connection((phost, pport), timeout)
        s.sendall(f"CONNECT {host}:{port} HTTP/1.1\r\nHost: {host}:{port}\r\n\r\n".encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            b = s.recv(4096)
            if not b:
                raise RuntimeError("代理关闭了连接")
            buf += b
        if b" 200" not in buf.split(b"\r\n", 1)[0]:
            raise RuntimeError("代理拒绝：" + buf.split(b"\r\n", 1)[0].decode("latin-1"))
        s.settimeout(None)
        s.setblocking(False)
        return s

    async def _read_loop(self):
        r = self.reader
        try:
            while True:
                h = await r.readexactly(2)
                op, n = h[0] & 0x0F, h[1] & 0x7F
                if n == 126:
                    n = struct.unpack(">H", await r.readexactly(2))[0]
                elif n == 127:
                    n = struct.unpack(">Q", await r.readexactly(8))[0]
                payload = await r.readexactly(n) if n else b""
                if op == 0x8:
                    self.close_code = struct.unpack(">H", payload[:2])[0] if len(payload) >= 2 else 0
                    break
                if op == 0x9:
                    self._ws_write(0xA, payload)
                elif op == 0x2:
                    self._dispatch(payload, "ws")
        except (asyncio.IncompleteReadError, ConnectionError, OSError):
            pass
        finally:
            self.closed = True
            self.events.put_nowait(("ws_closed", None))

    def _dispatch(self, buf, via):
        if len(buf) < 5 or buf[:3] != MAGIC:
            self.stats["bad"] += 1
            return
        op, body = buf[4], buf[5:]
        self.stats["rx_" + via] += 1
        if op == S_DATA:
            self.data.put_nowait((body[0], bytes(body[1:]), via))
        elif op == PONG:
            echo = struct.unpack("<I", body[:4])[0]
            if echo:
                self.pongs.put_nowait((echo, via))
        elif op in (PEER, CLOSED):
            self.events.put_nowait((op, json.loads(body)))
        elif op == UDP_CHAL:
            self.udp_tr.sendto(jframe(UDP_ACK, {"tok": self.tok, "n": json.loads(body)["n"]}))
        elif op == UDP_OK:
            self.udp_ok.set()
        else:
            self.ctrl.put_nowait((op, json.loads(body)))

    def _ws_write(self, opcode, payload):
        if self.writer is None or self.writer.is_closing():
            return
        n = len(payload)
        key = os.urandom(4)
        if n < 126:
            hdr = bytes((0x80 | opcode, 0x80 | n))
        elif n < 65536:
            hdr = bytes((0x80 | opcode, 0x80 | 126)) + struct.pack(">H", n)
        else:
            hdr = bytes((0x80 | opcode, 0x80 | 127)) + struct.pack(">Q", n)
        self.writer.write(hdr + key + mask_bytes(payload, key))

    def send(self, buf, udp=False):
        if udp and self.udp_ok.is_set():
            self.udp_tr.sendto(buf)
            self.stats["tx_udp"] += 1
        else:
            self._ws_write(0x2, buf)
            self.stats["tx_ws"] += 1

    # ---------------------------------------------------------------- 请求
    async def req(self, op, obj, timeout=3.0):
        self.send(jframe(op, obj))
        return await asyncio.wait_for(self.ctrl.get(), timeout)

    async def hello(self, resume=None):
        o = {"v": 1, "proto": self.proto, "c": self.c, "name": self.name, "plat": self.plat}
        if resume:
            o["resume"] = resume
        op, j = await self.req(HELLO, o)
        if op != WELCOME:
            raise RuntimeError(f"HELLO 被拒：{j}")
        self.welcome, self.tok = j, j["tok"]
        return j

    async def open(self, **info):
        op, j = await self.req(OPEN, info)
        if op != OPENED:
            raise RuntimeError(f"建房失败：{j}")
        return j["code"]

    async def list(self):
        op, j = await self.req(LIST, {})
        return j["rooms"] if op == ROOMS else None

    async def join(self, code):
        return await self.req(JOIN, {"code": code})

    def room(self, **info):
        self.send(jframe(ROOM, info))

    def kick(self, peer, ban=False):
        self.send(jframe(KICK, {"peer": peer, "ban": ban}))

    def leave(self):
        self.send(jframe(LEAVE, {}))

    def report(self, reason):
        """举报所在房间的房主作弊（v2.13，0x0D REPORT）：服务器不回应"""
        self.send(jframe(REPORT, {"reason": reason}))

    def put(self, to, payload, udp=False):
        self.send(frame(DATA, bytes((to,)) + payload), udp)

    async def recv(self, timeout=2.0):
        return await asyncio.wait_for(self.data.get(), timeout)

    async def nothing(self, q, wait):
        try:
            await asyncio.wait_for(q.get(), wait)
            return False
        except asyncio.TimeoutError:
            return True

    async def event(self, timeout=3.0):
        while True:
            ev = await asyncio.wait_for(self.events.get(), timeout)
            if ev[0] != "ws_closed":
                return ev

    async def ping(self, udp=False, timeout=2.0):
        t = now_ms() or 1
        self.send(frame(PING, struct.pack("<I", t)), udp)
        while True:
            echo, via = await asyncio.wait_for(self.pongs.get(), timeout)
            if echo == t:
                return (now_ms() - t) & 0xFFFFFFFF, via

    async def udp_upgrade(self, host, port, again=False):
        if not again or self.udp_tr is None:
            loop = asyncio.get_running_loop()
            self.udp_tr, _ = await loop.create_datagram_endpoint(lambda: _Udp(self), remote_addr=(host, port))
        self.udp_ok.clear()
        for _ in range(5):
            self.udp_tr.sendto(jframe(UDP_HELLO, {"tok": self.tok, "pad": "x" * 80}))
            try:
                await asyncio.wait_for(self.udp_ok.wait(), 0.4)
                return True
            except asyncio.TimeoutError:
                pass
        return False

    def abort(self):
        """模拟断网：不发关闭帧直接断开"""
        self.closed = True
        if self.writer is not None:
            self.writer.transport.abort()

    async def close(self):
        if self.udp_tr is not None:
            self.udp_tr.close()
        if self.writer is not None and not self.writer.is_closing():
            self._ws_write(0x8, struct.pack(">H", 1000))
            self.writer.close()


# ==================================================================== 测试
class Checks:
    def __init__(self):
        self.fails = 0
        self.n = 0

    def ok(self, cond, what):
        self.n += 1
        if not cond:
            self.fails += 1
        print(("  通过  " if cond else "  失败  ") + what, flush=True)
        return cond


def free_port(kind):
    s = socket.socket(socket.AF_INET, kind)
    s.bind(("127.0.0.1", 0))
    p = s.getsockname()[1]
    s.close()
    return p


def start_relay(extra):
    ws, udp = free_port(socket.SOCK_STREAM), free_port(socket.SOCK_DGRAM)
    relay = Path(__file__).with_name("apex_relay.py")
    p = subprocess.Popen([sys.executable, "-I", "-X", "utf8", str(relay), "--ws-port", str(ws), "--udp-host", "127.0.0.1",
                          "--udp-port", str(udp)] + extra, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    deadline = time.time() + 10
    while time.time() < deadline:
        line = p.stdout.readline().decode("utf-8", "replace")
        if "READY" in line:
            return p, ws, udp
        if not line and p.poll() is not None:
            break
    p.kill()
    raise RuntimeError("中转没起来")


async def connected(url, name, **kw):
    cl = Client(name, **kw)
    await cl.connect(url)
    await cl.hello()
    return cl


async def selftest_async():
    ck = Checks()
    proc, wsp, udpp = start_relay(["--advertise-udp", "--resume", "1.5", "--idle", "3", "--per-ip", "40", "--rooms-per-ip", "5"])
    url = f"ws://127.0.0.1:{wsp}/apexdrift/ws"
    try:
        print("健康检查 / 建房 / 列表")
        h = json.loads(urllib.request.urlopen(f"http://127.0.0.1:{wsp}/relay/health", timeout=3).read())
        ck.ok(h.get("ok") and h.get("ver") == 1, f"health {h}")
        A = Client("房主A")
        await A.connect(url)
        w = await A.hello()
        ck.ok(w["udp"] == udpp and not w["resumed"], "WELCOME 带 UDP 端口")
        code = await A.open(name="A 的房间", map="FujiSakura", mode="race", laps=3, items=True, max=8, chaos=True)
        ck.ok(len(code) == 4, f"建房得到房间号 {code}")
        B = await connected(url, "B")
        rooms = await B.list()
        ck.ok(any(r["code"] == code and r["host"] == "房主A" and r["players"] == 1 and r["chaos"] is True for r in rooms), "列表里有这个房间（带随机效果标记）")
        ck.ok(w.get("max_data") == 16000 and w.get("max_udp") == 1200, f"WELCOME 带上限 {w.get('max_data')} / {w.get('max_udp')}")
        C = await connected(url, "C", c="9.99")
        ck.ok(not any(r["code"] == code for r in await C.list()), "内容版本不同不列出")
        op, j = await C.join(code)
        ck.ok(op == ERROR and j["e"] == "version", "内容版本不同不能加入")
        op, j = await B.join(code.lower())
        ck.ok(op == JOINED and j["peer"] == 1 and j["host"] == "房主A", "加入（房间号不分大小写）得到 peer 1")
        ev = await A.event()
        ck.ok(ev[0] == PEER and ev[1] == {"peer": 1, "in": True, "name": "B", "plat": "py"}, "房主收到 PEER 进入")

        print("转发")
        B.put(0, b"hello-host")
        ck.ok(await A.recv() == (1, b"hello-host", "ws"), "B → 房主")
        A.put(1, b"hello-b")
        ck.ok(await B.recv() == (0, b"hello-b", "ws"), "房主 → B")
        A.put(255, b"to-all")
        ck.ok(await B.recv() == (0, b"to-all", "ws"), "房主广播")
        B.put(3, b"nope")
        ck.ok(await A.nothing(A.data, 0.3), "客户端不能发给别的客户端")
        rtt, via = await B.ping()
        ck.ok(rtt < 500 and via == "ws", f"WebSocket PING {rtt} ms")

        print("UDP 加速")
        ck.ok(await B.udp_upgrade("127.0.0.1", udpp), "UDP 握手（挑战 / 应答）")
        A.put(1, b"via-udp")
        ck.ok(await B.recv() == (0, b"via-udp", "udp"), "房主 → B 走 UDP")
        B.put(0, b"from-udp", udp=True)
        ck.ok(await A.recv() == (1, b"from-udp", "ws"), "B 经 UDP → 房主（房主走 WebSocket）")
        rtt, via = await B.ping(udp=True)
        ck.ok(via == "udp", f"UDP PING {rtt} ms")
        big = os.urandom(8000)
        A.put(1, big)
        ck.ok(await B.recv() == (0, big, "ws"), "8 KB 的 DATA：B 的 UDP 正常也改走 WebSocket")
        B.put(0, big)
        ck.ok(await A.recv() == (1, big, "ws"), "8 KB 的 DATA 经 WebSocket 发给房主")
        mid = os.urandom(1300)
        A.put(1, mid)
        ck.ok(await B.recv() == (0, mid, "ws"), "1.3 KB 的 DATA：超过 UDP 上限 1200，B 的 UDP 正常也走 WebSocket")
        B.put(0, b"y" * 1300, udp=True)
        ck.ok(await A.nothing(A.data, 0.3), "UDP 上超过 1210 字节的帧丢掉")
        B.send(jframe(UDP_OFF, {}))
        await asyncio.sleep(0.1)
        A.put(1, b"after-udp-off")
        ck.ok(await B.recv() == (0, b"after-udp-off", "ws"), "UDP_OFF 之后立刻改走 WebSocket")
        ck.ok(await B.udp_upgrade("127.0.0.1", udpp, again=True), "UDP_OFF 之后能重新握手")
        A.put(1, b"udp-again")
        ck.ok(await B.recv() == (0, b"udp-again", "udp"), "重新握手后又走 UDP")
        raw = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        raw.settimeout(0.4)
        for junk in (os.urandom(40), jframe(UDP_HELLO, {"tok": "0" * 16, "pad": "x" * 90}), jframe(UDP_HELLO, {"tok": B.tok}),
                     frame(DATA, b"\x00hijack"), frame(PING, b"\x01\x02\x03\x04")):
            raw.sendto(junk, ("127.0.0.1", udpp))
        try:
            raw.recvfrom(2048)
            got = True
        except socket.timeout:
            got = False
        ck.ok(not got, "陌生 UDP 地址的包（乱码 / 错 tok / 太短的握手 / DATA / PING）一律不回")
        ck.ok(await A.nothing(A.data, 0.2), "陌生地址的 DATA 没转进房间")

        print("断线续上")
        tok_b = B.tok
        B.abort()
        await asyncio.sleep(0.3)
        B2 = Client("B")
        await B2.connect(url)
        w = await B2.hello(resume=tok_b)
        ck.ok(w["resumed"] and w["peer"] == 1 and w["code"] == code, "15 秒内续上：同一个房间、同一个 peer")
        ck.ok(await A.nothing(A.events, 0.4), "续上期间房主没收到离开")
        B2.put(0, b"back")
        ck.ok(await A.recv() == (1, b"back", "ws"), "续上后转发正常")
        op, j = await B2.join(code)
        ck.ok(op == JOINED and j["peer"] == 1, "重复 JOIN 同一个房间：原样回 JOINED、peer 不变")
        ck.ok(await A.nothing(A.events, 0.3), "重复 JOIN 不惊动房主")

        print("房间自愈（客户端以为自己已经离开）")
        Z = await connected(url, "Z")
        code_z = await Z.open(name="Z 的房间")
        op, j = await Z.join(code)
        ck.ok(op == JOINED, "房主 Z 直接去加入别的房间：先关掉自己的房间再加入")
        ev = await A.event()
        ck.ok(ev[0] == PEER and ev[1]["in"] and ev[1]["name"] == "Z", "A 收到 Z 进入")
        ck.ok(not any(r["code"] == code_z for r in await Z.list()), "Z 原来的房间已关闭")
        code_z2 = await Z.open(name="Z 的新房间")
        ck.ok(len(code_z2) == 4, "还在 A 房间里时直接建房：先离开再建")
        ev = await A.event()
        ck.ok(ev[0] == PEER and not ev[1]["in"] and ev[1]["why"] == "left", "A 收到 Z 离开")
        Z.leave()
        await Z.close()

        print("掉线 / 踢人 / 锁房 / 满员")
        D = await connected(url, "D")
        op, j = await D.join(code)
        ck.ok(op == JOINED and j["peer"] == 2, "D 加入 peer 2")
        await A.event()
        D.abort()
        ev = await A.event(timeout=4)
        ck.ok(ev == (PEER, {"peer": 2, "in": False, "why": "timeout"}), "D 断线没续上：房主收到 timeout")
        Q = await connected(url, "Q", keepalive=False)
        op, j = await Q.join(code)
        await A.event()
        ev = await A.event(timeout=7)
        ck.ok(ev == (PEER, {"peer": j["peer"], "in": False, "why": "timeout"}), "一直不发帧（没保活）：闲置断开后房主收到 timeout")
        E = await connected(url, "E")
        op, j = await E.join(code)
        await A.event()
        A.kick(j["peer"], ban=True)
        ck.ok(await E.event() == (CLOSED, {"why": "kicked"}), "被踢的人收到 CLOSED kicked")
        ck.ok((await A.event())[1] == {"peer": j["peer"], "in": False, "why": "kicked"}, "房主收到 PEER kicked")
        op, j = await E.join(code)
        ck.ok(op == JOINED, "旧版房主发 ban 后，同一会话可以立即重新加入")
        ck.ok((await A.event())[1]["in"], "房主收到重新加入通知")
        A.kick(j["peer"], ban="ip")
        ck.ok(await E.event() == (CLOSED, {"why": "kicked"}), "旧版按 IP 移出仍结束本次连接")
        await A.event()
        op, j = await E.join(code)
        ck.ok(op == JOINED, "同一 IP 可以立即重新加入")
        await A.event()
        E.leave()
        await A.event()
        A.room(lock=True, phase="race")
        F = await connected(url, "F")
        op, j = await F.join(code)
        ck.ok(op == ERROR and j["e"] == "locked", "锁房时不能加入")
        A.room(lock=False, phase="lobby")
        op, j = await F.join(code)
        ck.ok(op == JOINED, "解锁后能加入")
        await A.event()
        extra = []
        for i in range(5):
            g = await connected(url, f"G{i}")
            op, j = await g.join(code)
            extra.append(g)
            await A.event()
        H = await connected(url, "H")
        op, j = await H.join(code)
        ck.ok(op == ERROR and j["e"] == "full", "8 人满了不能加入")
        rooms = await H.list()
        ck.ok(any(r["code"] == code and r["players"] == 8 for r in rooms), "列表人数 8")

        print("限流 / 坏帧")
        for i in range(600):
            F.put(0, b"flood")
        got = 0
        while True:
            try:
                await A.recv(timeout=0.5)
                got += 1
            except asyncio.TimeoutError:
                break
        ck.ok(120 <= got <= 300, f"客户端瞬间发 600 帧，房主收到 {got}（突发 180 + 每秒 90）")
        big = Client("big")
        await big.connect(url)
        await big.hello()
        big._ws_write(0x2, frame(DATA, b"\x00" + b"x" * 17000))
        await asyncio.sleep(0.3)
        ck.ok(big.closed, "超过 16384 字节的 WebSocket 帧：断开")
        bad = Client("bad")
        await bad.connect(url)
        bad._ws_write(0x2, MAGIC + bytes((2, HELLO)) + b"{}")
        op, j = await asyncio.wait_for(bad.ctrl.get(), 2)
        await asyncio.sleep(0.2)
        ck.ok(op == ERROR and j["e"] == "relay_version" and bad.closed, "版本不对：ERROR relay_version 后断开")
        h = json.loads(urllib.request.urlopen(f"http://127.0.0.1:{wsp}/relay/health", timeout=3).read())
        ck.ok(h["rooms"] == 1, f"坏客户端之后服务正常：{h}")

        print("关房")
        A.leave()
        ck.ok(await B2.event() == (CLOSED, {"why": "host_left"}), "房主离开：其他人收到 host_left")
        ck.ok(not any(r["code"] == code for r in await H.list()), "关掉的房间不在列表里")
        K = await connected(url, "K")
        code2 = await K.open(name="K", private=True)
        L = await connected(url, "L")
        ck.ok(not any(r["code"] == code2 for r in await L.list()), "私密房间不在列表里")
        op, j = await L.join(code2)
        ck.ok(op == JOINED, "私密房间能用房间号进")
        await K.event()
        K.abort()
        ev = await L.event(timeout=4)
        ck.ok(ev == (CLOSED, {"why": "host_timeout"}), "房主断线没续上：其他人收到 host_timeout")
        w = None
        Kb = Client("K")
        await Kb.connect(url)
        w = await Kb.hello(resume=K.tok)
        ck.ok(not w["resumed"], "过期的会话续不上（resumed:false）")

        print("举报房主作弊（规格13 §4.4：REPORT 0x0D）")
        Hh = await connected(url, "房主H")
        code3 = await Hh.open(name="H 的房间", map="KuroshioCircuit", mode="race", max=8)
        reps = []
        for i in range(3):
            x = await connected(url, f"R{i + 1}")
            op, j = await x.join(code3)
            reps.append(x)
            await Hh.event()
        R1, R2, R3 = reps
        Hh.report("车速异常")
        ck.ok(await Hh.nothing(Hh.ctrl, 0.3) and await R1.nothing(R1.events, 0.1), "房主自己发 REPORT：不理、不回应")
        R1.report("车速异常")
        ck.ok(await R1.nothing(R1.events, 0.4) and await R2.nothing(R2.events, 0.1) and await R1.nothing(R1.ctrl, 0.1)
              and any(r["code"] == code3 for r in await R3.list()), "3 个客户端只有 1 个举报：不关房、不回应")
        R1.report("车速异常")
        ck.ok(await R3.nothing(R3.events, 0.4) and any(r["code"] == code3 for r in await R3.list()), "同一个客户端再举报一次只算一次：还是不关")
        R2.report("瞬移")
        evs = [await x.event() for x in (R1, R2, R3, Hh)]
        ck.ok(all(e == (CLOSED, {"why": "host_cheat"}) for e in evs), f"3 个里 2 个举报（≥ ceil(3/2)）：所有成员（含房主）收到 CLOSED host_cheat {evs}")
        ck.ok(not any(r["code"] == code3 for r in await R3.list()), "被举报关掉的房间不在列表里")
        op, j = await Hh.req(OPEN, {"name": "H 再开一个"})
        ck.ok(op == OPENED and j.get("code"), "被举报关房后同一会话可以立即重新建房")
        Ho = await connected(url, "房主O")
        code4 = await Ho.open(name="O 的房间", max=8)
        S1 = await connected(url, "S1")
        S2 = await connected(url, "S2")
        for x in (S1, S2):
            op, j = await x.join(code4)
            await Ho.event()
        Zr = await connected(url, "不在房间")
        Zr.report("车速异常")
        ck.ok(await Zr.nothing(Zr.ctrl, 0.3) and await Ho.nothing(Ho.events, 0.1), "不在房间里发 REPORT：不理、不回应")
        S1.report("车速异常")
        S1.leave()                    # 举报完马上离开（客户端查房主到 20 分就是这样，§4.2）
        evs = [await x.event() for x in (S1, S2, Ho)]
        ck.ok(all(e == (CLOSED, {"why": "host_cheat"}) for e in evs),
              f"2 个客户端的房间 1 个举报就够（max(1, ceil(2/2)) = 1）：举报的人（紧接着离开）、另一个客户端、房主都收到 CLOSED host_cheat {evs}")
        op, j = await Ho.req(OPEN, {"name": "O 再开"})
        ck.ok(op == OPENED and j.get("code"), "举报人立即离开时，原房主也能马上建房")
        h = json.loads(urllib.request.urlopen(f"http://127.0.0.1:{wsp}/relay/health", timeout=3).read())
        ck.ok(h.get("ok"), f"举报关房后服务正常：{h}")
        for cl in [B2, C, E, F, H, L, Kb, big, bad, Hh, Ho, S1, S2, Zr] + extra + reps:
            await cl.close()
    finally:
        proc.terminate()
        try:
            proc.wait(5)
        except subprocess.TimeoutExpired:
            proc.kill()

    print("每个 IP 的会话上限")
    proc, wsp, udpp = start_relay(["--per-ip", "2"])
    url = f"ws://127.0.0.1:{wsp}/ws"
    try:
        a = await connected(url, "a")
        b = await connected(url, "b")
        c = Client("c")
        await c.connect(url)
        try:
            await c.hello()
            refused = False
        except RuntimeError:
            refused = True
        ck.ok(refused, "同一 IP 第 3 个会话：ERROR limit")
        w = a.welcome
        ck.ok(w["udp"] == 0, "没加 --advertise-udp 时 WELCOME 的 udp 是 0")
        for cl in (a, b, c):
            await cl.close()
    finally:
        proc.terminate()
        try:
            proc.wait(5)
        except subprocess.TimeoutExpired:
            proc.kill()
    print(f"{'全部通过' if not ck.fails else '有失败'}：{ck.n - ck.fails}/{ck.n}")
    return ck.fails == 0


async def smoke_async(a):
    ck = Checks()
    kw = dict(proxy=a.proxy or None, connect_host=a.connect_host or None, insecure=a.insecure)
    t0 = time.monotonic()
    A = Client("smoke-host", proto=a.proto, c=a.content)
    await A.connect(a.url, **kw)
    w = await A.hello()
    ck.ok(True, f"连上 {a.url}（{(time.monotonic() - t0) * 1000:.0f} ms）WELCOME udp={w['udp']}")
    code = await A.open(name="smoke", private=True, max=2)
    B = Client("smoke-client", proto=a.proto, c=a.content)
    await B.connect(a.url, **kw)
    await B.hello()
    op, j = await B.join(code)
    ck.ok(op == JOINED, f"建私密房间 {code} 并加入")
    await A.event()
    rtts = []
    for i in range(10):
        rtts.append((await B.ping())[0])
        await asyncio.sleep(0.05)
    rtts.sort()
    ck.ok(True, f"WebSocket 往返 中位 {rtts[5]} ms，最大 {rtts[-1]} ms")
    lost = 0
    for i in range(30):
        B.put(0, b"c%d" % i)
        A.put(1, b"h%d" % i)
        await asyncio.sleep(0.02)
    for q in (A, B):
        for i in range(30):
            try:
                await q.recv(timeout=2)
            except asyncio.TimeoutError:
                lost += 1
    ck.ok(lost == 0, f"双向各 30 个 DATA，丢 {lost}")
    if w["udp"] and a.udp_host:
        up = await B.udp_upgrade(a.udp_host, w["udp"])
        if ck.ok(up, f"UDP {a.udp_host}:{w['udp']} 握手"):
            u = sorted([(await B.ping(udp=True))[0] for _ in range(10)])
            ck.ok(True, f"UDP 往返 中位 {u[5]} ms")
    A.leave()
    ck.ok(await B.event() == (CLOSED, {"why": "host_left"}), "关房通知")
    await A.close()
    await B.close()
    print(f"{'冒烟测试通过' if not ck.fails else '冒烟测试有失败'}：{ck.n - ck.fails}/{ck.n}")
    return ck.fails == 0


def main():
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("selftest")
    s = sub.add_parser("smoke")
    s.add_argument("--url", default="wss://8.148.152.154/apexdrift/ws")
    s.add_argument("--udp-host", default="")
    s.add_argument("--proxy", default="")
    s.add_argument("--connect-host", default="")
    s.add_argument("--insecure", action="store_true")
    s.add_argument("--proto", type=int, default=2)
    s.add_argument("--content", default="2.13")
    a = ap.parse_args()
    ok = asyncio.run(selftest_async() if a.cmd == "selftest" else smoke_async(a))
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
