"""烘焙全赛道共用的路面控制图。依赖 NumPy 和 Pillow。

横向 15 m，纵向每 72 m 循环。RGB 分别存反照率系数、磨光程度和残雪，
A 存路面积水倾向。天气、视角、标线和冰面仍在游戏里计算。
"""
from pathlib import Path

import numpy as np
from PIL import Image


OUTPUT = Path(__file__).resolve().parents[1] / "game/assets/tex/road_surface.png"
WIDTH, HEIGHT = 512, 2048
LENGTH = 72
LAT = ((np.arange(WIDTH) + 0.5) / WIDTH - 0.5) * 15
DIST = (np.arange(HEIGHT)[:, None] + 0.5) * LENGTH / HEIGHT


def smooth(lo, hi, value):
    t = np.clip((value - lo) / (hi - lo), 0, 1)
    return t * t * (3 - 2 * t)


def noise(rng, cols, rows):
    # 双向环绕插值，两端的一阶导数也连续。
    field = rng.uniform(-1, 1, (rows, cols))
    x = np.arange(WIDTH) * cols / WIDTH
    y = np.arange(HEIGHT)[:, None] * rows / HEIGHT
    i, j = x.astype(int), y.astype(int)
    tx, ty = smooth(0, 1, x - i), smooth(0, 1, y - j)
    stripe = field[:, i] * (1 - tx) + field[:, (i + 1) % cols] * tx
    return stripe[j, np.arange(WIDTH)] * (1 - ty) + stripe[(j + 1) % rows, np.arange(WIDTH)] * ty


def repairs(rng, tone, gloss):
    # 灌缝胶和补丁边缘在原图里保留约一个像素的覆盖率，远处由 mipmap 积分。
    for start in range(0, LENGTH, 9):
        if rng.random() >= 0.30:
            continue
        left = rng.uniform(-6.2, 2.6)
        right = left + rng.uniform(1.0, 3.7)
        front = start + rng.uniform(0.5, 2.6)
        back = front + rng.uniform(1.2, 5.4)
        inside = np.minimum(np.minimum(LAT - left, right - LAT), np.minimum(DIST - front, back - DIST))
        seam = 1 - smooth(0.012, 0.045, abs(inside))
        fill = smooth(-0.02, 0.02, inside)
        tone *= (1 - 0.52 * seam) * (1 - rng.uniform(0.12, 0.24) * fill)
        gloss += 0.52 * seam + 0.18 * fill

    seal = smooth(-0.4, 0.15, noise(rng, 3, 7))
    cracks = np.zeros_like(tone)
    for lane in [-5.1, 0.22, 5.1]:
        x = lane + noise(rng, 1, 8) * 0.23 + noise(rng, 1, 80) * 0.035
        span = smooth(-0.2, 0.2, noise(rng, 1, 4))
        cracks = np.maximum(cracks, (1 - smooth(0, 0.04, abs(LAT - x))) * span)
    for s in range(6, LENGTH, 12):
        if rng.random() < 0.45:
            continue
        y = s + rng.uniform(-3, 3) + noise(rng, 10, 1) * 0.36 + noise(rng, 45, 1) * 0.05
        span = smooth(-0.45, 0.25, noise(rng, 4, 1))
        cracks = np.maximum(cracks, (1 - smooth(0, 0.04, abs(DIST - y))) * span)
    tone *= 1 - cracks * (0.22 + seal * 0.48)
    gloss += cracks * 0.7 * seal

    # 一对刹车印，长短和曲率随路段变化。
    for start in [4, 46]:
        t = np.clip((DIST - start) / rng.uniform(9, 17), 0, 1)
        x = rng.uniform(-4.8, 2.6) + rng.uniform(-1.8, 1.8) * t * t
        tires = np.minimum(abs(LAT - x), abs(LAT - x - 1.55))
        skid = (1 - smooth(0.07, 0.14, tires)) * np.sin(t * np.pi)
        tone *= 1 - 0.24 * skid
        gloss += 0.2 * skid


def bake():
    rng = np.random.default_rng(2057)
    offset = abs(LAT)
    rut = np.exp(-((offset - 1.9) / 0.55) ** 2) + np.exp(-((offset - 4.6) / 0.6) ** 2)
    center = np.exp(-((offset - 3.25) / 0.55) ** 2)
    waves = noise(rng, 5, 8)
    long = noise(rng, 2, 3)
    pits = noise(rng, 11, 33) + 0.52 * noise(rng, 29, 103) + 0.21 * noise(rng, 84, 288)
    grit = noise(rng, 190, 810)
    oil = center * smooth(-0.25, 0.5, waves)
    tone = (1 + 0.17 * waves + 0.10 * pits + 0.09 * grit) * (1 - 0.075 * rut - 0.11 * oil)
    tone *= 1 - 0.14 * smooth(5.8, 7.4, offset)
    gloss = 0.22 * rut + 0.14 * oil
    repairs(rng, tone, gloss)
    # 银岭峠的轮迹、中线和路肩与 Windows M_GinreiRoad 同一横向尺度。
    edge = smooth(5.2, 7.0, offset + 0.48 * waves)
    mid = center + 0.8 * np.exp(-(offset / 0.45) ** 2)
    slush = edge + mid * (0.38 + 0.46 * smooth(-0.35, 0.5, long + waves * 0.32))
    slush *= 0.75 + 0.19 * pits + 0.25 * grit
    water = 0.45 + 0.14 * waves + 0.115 * pits + 0.10 * long + 0.06 * rut
    packed = np.stack((tone * 0.65, gloss, slush, water), axis=-1)
    data = np.rint(np.clip(packed, 0, 1) * 255).astype(np.uint8)
    Image.fromarray(data).save(OUTPUT, optimize=True)


if __name__ == "__main__":
    bake()
