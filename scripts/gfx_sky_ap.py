"""算每张天空图在水平方向的“模糊辐射度”平均色，打印成 game/scripts/gfx.gd 的 SKY_AVG 表（规格14 §4.2 G1）。

  python scripts/gfx_sky_ap.py            # 要 numpy；读 *_rad.png（RGBE 编码的 PNG）时还要 Pillow

天空辐射度的源：v2.14 起是 game/assets/sky/<天空>_rad.png（1024×512，RGBE 编码存在 PNG 里，assets-godot 出），
旧的 <天空>.hdr（256×128）也认；同名两种都有时用 _rad.png。

为什么要这张表：雾的空气透视（Environment.fog_aerial_perspective）按视线方向读天空辐射度图的最模糊几层
（相机远平面 22 km，几公里内的东西都读到粗糙度约 0.85 的那层，几乎是半球平均），而这些 HDR 天空的地平线以下是
照片里的地面，平均下来比可见的地平线暗一半。直接打开空气透视，远山会变暗、按方向忽明忽暗。
gfx.gd 用这张表把雾色补偿回来：雾色' = (天气雾色 − ap × 平均色 × sky_gain) / (1 − ap)，
这样各方向雾色的平均值不变，只留下“朝太阳暖、背太阳冷”这类方向差。换了天空图后重跑本脚本、替换表。
"""
import re
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parent.parent


def read_hdr(path: Path) -> np.ndarray:
    b = path.read_bytes()
    i = b.find(b"\n\n")
    rest = b[i + 2:]
    j = rest.find(b"\n")
    m = re.match(r"-Y (\d+) \+X (\d+)", rest[:j].decode())
    h, w = int(m.group(1)), int(m.group(2))
    data = rest[j + 1:]
    out = np.zeros((h, w, 4), np.uint8)
    p = 0
    for y in range(h):
        if data[p] == 2 and data[p + 1] == 2:
            p += 4
            for c in range(4):
                x = 0
                while x < w:
                    n = data[p]
                    p += 1
                    if n > 128:
                        n -= 128
                        out[y, x:x + n, c] = data[p]
                        p += 1
                    else:
                        out[y, x:x + n, c] = np.frombuffer(data[p:p + n], np.uint8)
                        p += n
                    x += n
        else:
            out[y] = np.frombuffer(data[p:p + w * 4], np.uint8).reshape(w, 4)
            p += w * 4
    e = out[..., 3].astype(np.float32)
    f = np.where(e > 0, np.ldexp(1.0, (e - 136).astype(np.int32)), 0.0)
    return out[..., :3].astype(np.float32) * f[..., None]


def read_rgbe_png(path: Path) -> np.ndarray:
    from PIL import Image
    t = np.asarray(Image.open(path).convert("RGBA"), dtype=np.float32)
    # 和 mats.gd 的 SKY 着色器同一个解码：(rgb·255 + 0.5) · 2^(a·255 − 136)（这里 rgb、a 本来就是 0–255 的整数）
    return (t[..., :3] + 0.5) * np.exp2(t[..., 3:4] - 136.0)


def horizon_avg(a: np.ndarray) -> np.ndarray:
    # 太大的图先按 4×4 平均缩小（只要很模糊的平均，精度够）
    while a.shape[0] > 256:
        h, w = a.shape[0] // 2 * 2, a.shape[1] // 2 * 2
        a = a[:h, :w].reshape(h // 2, 2, w // 2, 2, 3).mean((1, 3))
    h, w, _ = a.shape
    th, ph = np.meshgrid((np.arange(h) + 0.5) / h * np.pi, (np.arange(w) + 0.5) / w * 2 * np.pi, indexing="ij")
    d = np.stack([np.sin(th) * np.cos(ph), np.cos(th), np.sin(th) * np.sin(ph)], -1)
    sa = np.sin(th)
    cols = []
    # 视线在地平线上下 ±1.7°、24 个方位；cos^2.2 的瓣 ≈ 粗糙度 0.85 的 GGX
    for az in np.linspace(0, 2 * np.pi, 24, endpoint=False):
        for el in (0.03, -0.03):
            q = np.array([np.cos(el) * np.cos(az), np.sin(el), np.cos(el) * np.sin(az)])
            wgt = np.clip((d * q).sum(-1), 0, None) ** 2.2 * sa
            cols.append((a * wgt[..., None]).sum((0, 1)) / wgt.sum())
    return np.array(cols).mean(0)


def main() -> int:
    sky = ROOT / "game" / "assets" / "sky"
    skies = {}
    for f in sorted(sky.glob("*.hdr")):
        skies[f.stem] = f
    for f in sorted(sky.glob("*_rad.png")):
        skies[f.stem[:-4]] = f
    if not skies:
        print("没找到 game/assets/sky/*_rad.png 或 *.hdr", file=sys.stderr)
        return 1
    print("const SKY_AVG := {")
    for name in sorted(skies):
        f = skies[name]
        r = horizon_avg(read_rgbe_png(f) if f.suffix == ".png" else read_hdr(f))
        print('\t"%s": Color(%.3f, %.3f, %.3f),' % (name, r[0], r[1], r[2]))
    print("}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
