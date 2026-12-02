#!/usr/bin/env python3
"""在 Linux 上打 Mac 版用的小工具（CI 的 mac 任务调用；check 在 Windows 上也能跑，用来自查）。

  python3 scripts/mac_linux.py preset game/export_presets.cfg <构建序号> <显示版本>
      导出前改 macOS 预设的 CFBundleVersion（application/version）和 CFBundleShortVersionString（application/short_version）。
      不能导出后再改 Info.plist：Godot 导出时已经用内置临时签名（预设 codesign/codesign=1）签好整个 .app，
      改了 plist 签名就失效，而 Linux 上没有 codesign 可以重签。
  python3 scripts/mac_linux.py check "<APEX DRIFT.app>" [构建序号]
      查导出的 .app：Info.plist 有局域网权限说明、版本号对；主程序是 arm64 + x86_64 通用二进制、
      每一份都带代码签名（LC_CODE_SIGNATURE）、有可执行权限；有签名资源表 _CodeSignature/CodeResources。
"""
import os
import plistlib
import re
import stat
import struct
import sys

CPU = {0x01000007: "x86_64", 0x0100000C: "arm64"}
LC_CODE_SIGNATURE = 0x1D


def preset(cfg, build, short):
    s = open(cfg, encoding="utf-8").read()
    # platform="macOS" 的 [preset.N]，改它的 [preset.N.options] 段（iOS 预设也有同名的键，不能全文替换）
    n = None
    for m in re.finditer(r"^\[preset\.(\d+)\]$", s, re.M):
        end = s.find("\n[", m.end())
        if re.search(r'^platform="macOS"$', s[m.end():len(s) if end < 0 else end], re.M):
            n = m.group(1)
            break
    if n is None:
        raise SystemExit("export_presets.cfg 里没有 macOS 预设")
    head = "[preset.%s.options]" % n
    i = s.index(head)
    j = s.find("\n[", i + len(head))
    j = len(s) if j < 0 else j
    sec = s[i:j]
    for k, v in (("application/version", str(build)), ("application/short_version", short)):
        sec, c = re.subn(r'^%s=".*"$' % re.escape(k), '%s="%s"' % (k, v), sec, flags=re.M)
        if c != 1:
            raise SystemExit("macOS 预设里找不到 %s" % k)
    with open(cfg, "w", encoding="utf-8", newline="\n") as f:
        f.write(s[:i] + sec + s[j:])
    print("macOS 预设（preset.%s）：application/version=%s，application/short_version=%s" % (n, build, short))


def slices(path):
    """[(架构名, 有没有 LC_CODE_SIGNATURE)]：通用二进制逐份看，单架构就一份"""
    with open(path, "rb") as f:
        data = f.read()
    magic, = struct.unpack(">I", data[:4])
    if magic in (0xCAFEBABE, 0xCAFEBABF):
        n, = struct.unpack(">I", data[4:8])
        size = 20 if magic == 0xCAFEBABE else 32
        out = []
        for k in range(n):
            e = data[8 + k * size:8 + (k + 1) * size]
            cpu, = struct.unpack(">i", e[:4])
            off = struct.unpack(">I", e[8:12])[0] if size == 20 else struct.unpack(">Q", e[8:16])[0]
            out.append((CPU.get(cpu & 0xFFFFFFFF, hex(cpu & 0xFFFFFFFF)), signed(data, off)))
        return out
    cpu, = struct.unpack("<I", data[4:8])
    return [(CPU.get(cpu, hex(cpu)), signed(data, 0))]


def signed(data, off):
    magic, = struct.unpack("<I", data[off:off + 4])
    if magic not in (0xFEEDFACF, 0xFEEDFACE):
        raise SystemExit("主程序里有一份不是 Mach-O（偏移 %d）" % off)
    ncmds, = struct.unpack("<I", data[off + 16:off + 20])
    p = off + (32 if magic == 0xFEEDFACF else 28)
    for _ in range(ncmds):
        cmd, size = struct.unpack("<II", data[p:p + 8])
        if cmd == LC_CODE_SIGNATURE:
            return True
        p += size
    return False


def check(app, build=""):
    bad = []
    with open(os.path.join(app, "Contents", "Info.plist"), "rb") as f:
        pl = plistlib.load(f)
    print("Info.plist：", {k: pl.get(k) for k in ("CFBundleIdentifier", "CFBundleExecutable", "CFBundleShortVersionString", "CFBundleVersion", "LSMinimumSystemVersion")})
    if not pl.get("NSLocalNetworkUsageDescription"):
        bad.append("Info.plist 缺 NSLocalNetworkUsageDescription（局域网联机要它）")
    if build and str(pl.get("CFBundleVersion")) != str(build):
        bad.append("CFBundleVersion 是 %s，应为 %s" % (pl.get("CFBundleVersion"), build))
    exe = os.path.join(app, "Contents", "MacOS", pl.get("CFBundleExecutable", ""))
    if not os.path.isfile(exe):
        bad.append("没有主程序 %s" % exe)
    else:
        sl = slices(exe)
        print("主程序：", ", ".join("%s%s" % (a, "（已签名）" if s else "（没签名）") for a, s in sl))
        archs = [a for a, _ in sl]
        if "arm64" not in archs or "x86_64" not in archs:
            bad.append("主程序不是 arm64 + x86_64 通用二进制：%s" % archs)
        if not all(s for _, s in sl):
            bad.append("主程序有一份没带代码签名（Apple 芯片上不签名不能运行）")
        if os.name != "nt" and not os.stat(exe).st_mode & stat.S_IXUSR:
            bad.append("主程序没有可执行权限")
    if not os.path.isfile(os.path.join(app, "Contents", "_CodeSignature", "CodeResources")):
        bad.append("没有签名资源表 Contents/_CodeSignature/CodeResources")
    for b in bad:
        print("::error::" + b)
    if bad:
        sys.exit(1)
    print("检查通过")


if __name__ == "__main__":
    if len(sys.argv) == 5 and sys.argv[1] == "preset":
        preset(sys.argv[2], sys.argv[3], sys.argv[4])
    elif len(sys.argv) in (3, 4) and sys.argv[1] == "check":
        check(sys.argv[2], sys.argv[3] if len(sys.argv) == 4 else "")
    else:
        print(__doc__)
        sys.exit(2)
