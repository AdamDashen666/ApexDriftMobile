#!/usr/bin/env python3
"""在 Linux 上打 Mac 版用的小工具（CI 的 mac 任务调用；check 在 Windows 上也能跑，用来自查）。

  python3 scripts/mac_linux.py preset game/export_presets.cfg <构建序号> <显示版本> [macOS|iOS]
      导出前改所选平台的 CFBundleVersion（application/version）和 CFBundleShortVersionString（application/short_version）。
      不能导出后再改 Info.plist：Godot 导出时已经用内置临时签名（预设 codesign/codesign=1）签好整个 .app，
      改了 plist 签名就失效，而 Linux 上没有 codesign 可以重签。
  python3 scripts/mac_linux.py check "<APEX DRIFT.app>" [构建序号]
      查导出的 .app：Info.plist 有局域网权限说明、版本号对；主程序是 arm64 + x86_64 通用二进制、有可执行权限；
      并且自己核对代码签名（Linux 上没有 codesign）：每一份主程序的 CodeDirectory 页哈希、Info.plist 和
      CodeResources 的哈希（特殊槽 -1 / -3），CodeResources 里每个资源文件的 SHA-256。签名对不上，Apple 芯片的 Mac 不让运行。
"""
import hashlib
import os
import plistlib
import re
import stat
import struct
import sys

CPU = {0x01000007: "x86_64", 0x0100000C: "arm64"}
LC_CODE_SIGNATURE = 0x1D
HASHES = {1: hashlib.sha1, 2: hashlib.sha256, 3: hashlib.sha256}   # CodeDirectory 的 hashType（3 = SHA-256 截到 20 字节）


def preset(cfg, build, short, platform="macOS"):
    if platform not in ("macOS", "iOS"):
        raise SystemExit("只支持 macOS 或 iOS 预设")
    s = open(cfg, encoding="utf-8").read()
    # 两个平台共用这些键，只改所选平台的 [preset.N.options] 段。
    n = None
    for m in re.finditer(r"^\[preset\.(\d+)\]$", s, re.M):
        end = s.find("\n[", m.end())
        if re.search(rf'^platform="{platform}"$', s[m.end():len(s) if end < 0 else end], re.M):
            n = m.group(1)
            break
    if n is None:
        raise SystemExit(f"export_presets.cfg 里没有 {platform} 预设")
    head = "[preset.%s.options]" % n
    i = s.index(head)
    j = s.find("\n[", i + len(head))
    j = len(s) if j < 0 else j
    sec = s[i:j]
    for k, v in (("application/version", str(build)), ("application/short_version", short)):
        sec, c = re.subn(r'^%s=".*"$' % re.escape(k), '%s="%s"' % (k, v), sec, flags=re.M)
        if c != 1:
            raise SystemExit(f"{platform} 预设里找不到 {k}")
    with open(cfg, "w", encoding="utf-8", newline="\n") as f:
        f.write(s[:i] + sec + s[j:])
    print(f"{platform} 预设（preset.{n}）版本 {short}，构建 {build}")


def slices(path):
    """[(架构名, 签名数据或 None, 这一份的字节)]：通用二进制逐份看，单架构就一份"""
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
            if size == 20:
                off, ln = struct.unpack(">II", e[8:16])
            else:
                off, ln = struct.unpack(">QQ", e[8:24])
            sl = data[off:off + ln]
            out.append((CPU.get(cpu & 0xFFFFFFFF, hex(cpu & 0xFFFFFFFF)), code_sig(sl), sl))
        return out
    cpu, = struct.unpack("<I", data[4:8])
    return [(CPU.get(cpu, hex(cpu)), code_sig(data), data)]


def code_sig(sl):
    """这一份 Mach-O 的签名数据（LC_CODE_SIGNATURE 指向的 SuperBlob），没有就 None"""
    magic, = struct.unpack("<I", sl[:4])
    if magic not in (0xFEEDFACF, 0xFEEDFACE):
        raise SystemExit("主程序里有一份不是 Mach-O")
    ncmds, = struct.unpack("<I", sl[16:20])
    p = 32 if magic == 0xFEEDFACF else 28
    for _ in range(ncmds):
        cmd, size = struct.unpack("<II", sl[p:p + 8])
        if cmd == LC_CODE_SIGNATURE:
            off, ln = struct.unpack("<II", sl[p + 8:p + 16])
            return sl[off:off + ln]
        p += size
    return None


def verify_sig(arch, sig, sl, contents):
    """核对一份主程序的签名：每个 CodeDirectory 的代码页哈希、特殊槽 -1（Info.plist）和 -3（CodeResources）。返回问题列表"""
    bad = []
    magic, _, count = struct.unpack(">III", sig[:12])
    if magic != 0xFADE0CC0:
        return ["%s：签名不是 SuperBlob" % arch]
    cds = []
    for k in range(count):
        typ, off = struct.unpack(">II", sig[12 + k * 8:20 + k * 8])
        if typ == 0 or 0x1000 <= typ < 0x1005:
            cds.append(sig[off:])
    if not cds:
        return ["%s：签名里没有 CodeDirectory" % arch]
    files = {1: os.path.join(contents, "Info.plist"), 3: os.path.join(contents, "_CodeSignature", "CodeResources")}
    for cd in cds:
        cmagic, _, version, flags, hash_off, ident_off, n_special, n_code, code_limit = struct.unpack(">IIIIIIIII", cd[:36])
        hash_size, hash_type, _, page_log = struct.unpack(">BBBB", cd[36:40])
        if cmagic != 0xFADE0C02 or hash_type not in HASHES:
            bad.append("%s：CodeDirectory 格式不认识（magic %x，hashType %d）" % (arch, cmagic, hash_type))
            continue
        h = lambda b: HASHES[hash_type](b).digest()[:hash_size]
        page = 1 << page_log if page_log else code_limit
        wrong = 0
        for i in range(n_code):
            want = cd[hash_off + i * hash_size:hash_off + (i + 1) * hash_size]
            if h(sl[i * page:min((i + 1) * page, code_limit)]) != want:
                wrong += 1
        if wrong:
            bad.append("%s：%d / %d 个代码页的哈希对不上" % (arch, wrong, n_code))
        for slot, path in files.items():
            if n_special < slot:
                continue
            want = cd[hash_off - slot * hash_size:hash_off - (slot - 1) * hash_size]
            if want == bytes(hash_size):
                continue                       # 全 0 = 这个槽没用
            with open(path, "rb") as f:
                if h(f.read()) != want:
                    bad.append("%s：签名里记的 %s 哈希和文件对不上" % (arch, os.path.basename(path)))
        print("  %s：CodeDirectory hashType %d、%d 个代码页、%d 个特殊槽，核对%s" % (arch, hash_type, n_code, n_special, "通过" if not bad else "有问题"))
    return bad


def verify_resources(contents):
    """CodeResources 的 files2：每个文件的 SHA-256（hash2）。返回问题列表"""
    with open(os.path.join(contents, "_CodeSignature", "CodeResources"), "rb") as f:
        cr = plistlib.load(f)
    bad = []
    n = 0
    for rel, v in cr.get("files2", {}).items():
        want = v.get("hash2") if isinstance(v, dict) else None
        if want is None:
            continue
        path = os.path.join(contents, rel)
        if not os.path.isfile(path):
            if not (isinstance(v, dict) and v.get("optional")):
                bad.append("资源表里的 %s 不在包里" % rel)
            continue
        with open(path, "rb") as f:
            if hashlib.sha256(f.read()).digest() != want:
                bad.append("资源文件 %s 的哈希和资源表对不上" % rel)
        n += 1
    print("  资源表：核对了 %d 个文件" % n)
    return bad


def check(app, build=""):
    bad = []
    with open(os.path.join(app, "Contents", "Info.plist"), "rb") as f:
        pl = plistlib.load(f)
    print("Info.plist：", {k: pl.get(k) for k in ("CFBundleIdentifier", "CFBundleExecutable", "CFBundleShortVersionString", "CFBundleVersion", "LSMinimumSystemVersion")})
    if not pl.get("NSLocalNetworkUsageDescription"):
        bad.append("Info.plist 缺 NSLocalNetworkUsageDescription（局域网联机要它）")
    if build and str(pl.get("CFBundleVersion")) != str(build):
        bad.append("CFBundleVersion 是 %s，应为 %s" % (pl.get("CFBundleVersion"), build))
    contents = os.path.join(app, "Contents")
    has_cr = os.path.isfile(os.path.join(contents, "_CodeSignature", "CodeResources"))
    if not has_cr:
        bad.append("没有签名资源表 Contents/_CodeSignature/CodeResources")
    exe = os.path.join(contents, "MacOS", pl.get("CFBundleExecutable", ""))
    if not os.path.isfile(exe):
        bad.append("没有主程序 %s" % exe)
    else:
        sl = slices(exe)
        print("主程序：", ", ".join("%s%s" % (a, "（已签名）" if s else "（没签名）") for a, s, _ in sl))
        archs = [a for a, _, _ in sl]
        if "arm64" not in archs or "x86_64" not in archs:
            bad.append("主程序不是 arm64 + x86_64 通用二进制：%s" % archs)
        for a, s, data in sl:
            if s is None:
                bad.append("%s 那一份没带代码签名（Apple 芯片上不签名不能运行）" % a)
            elif has_cr:
                bad += verify_sig(a, s, data, contents)
        if os.name != "nt" and not os.stat(exe).st_mode & stat.S_IXUSR:
            bad.append("主程序没有可执行权限")
    if has_cr:
        bad += verify_resources(contents)
    for b in bad:
        print("::error::" + b)
    if bad:
        sys.exit(1)
    print("检查通过")


if __name__ == "__main__":
    if len(sys.argv) in (5, 6) and sys.argv[1] == "preset":
        preset(*sys.argv[2:])
    elif len(sys.argv) in (3, 4) and sys.argv[1] == "check":
        check(sys.argv[2], sys.argv[3] if len(sys.argv) == 4 else "")
    else:
        print(__doc__)
        sys.exit(2)
