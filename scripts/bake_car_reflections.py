"""烘焙雨天车底反光用的侧面、车尾和车头遮罩。依赖 NumPy、Pillow、trimesh。
每行一辆车，车序同 cars.json。RGB 存中性亮度、车漆权重、车灯，A 存轮廓覆盖率。
"""
import json
from pathlib import Path

import numpy as np
import trimesh
from PIL import Image


CARS = Path(__file__).resolve().parents[1] / "game/assets/cars"
OUTPUT = CARS.parent / "tex/car_reflections.png"
HEIGHT = 128
SCALE = 2


def geometry(car):
    scene = trimesh.load_scene(CARS / (car["id"] + ".glb"), process=False)
    for part, mesh in scene.geometry.items():
        material = mesh.visual.material.name.removeprefix("X_")
        if material in {"Lens", "RearLens", "Running"}:
            continue
        if part.startswith("Body"):
            yield mesh.triangles, material
        elif part.startswith("Wheel"):
            axle = 0 if part.startswith("WheelF") else 2
            for index in [axle, axle + 1]:
                mirror = [1, 1, 1] if index % 2 else [-1, 1, -1]
                yield mesh.triangles * mirror + car["wheels"][index], material


def raster(triangles, colors, width):
    # 每个三角形仅检查包围框中的像素。插值到同一像素的片元按深度选择最近的一个。
    height = HEIGHT * SCALE
    width *= SCALE
    pixels = np.zeros((height * width, 4), dtype=np.uint8)
    depth = np.full(height * width, -np.inf)
    for first in range(0, len(triangles), 1024):
        batch = triangles[first:first + 1024]
        xy = batch[:, :, :2] * (height / 2.8) + [width / 2, 0]
        lo = np.maximum(np.floor(xy.min(axis=1)).astype(int), 0)
        hi = np.minimum(np.ceil(xy.max(axis=1)).astype(int), [width, height])
        size = np.maximum(hi - lo, 0)
        count = size[:, 0] * size[:, 1]
        indices = np.repeat(np.arange(len(batch)), count)
        offset = np.arange(len(indices)) - (np.cumsum(count) - count)[indices]
        x = lo[indices, 0] + offset % size[indices, 0]
        y = lo[indices, 1] + offset // size[indices, 0]
        a, b, c = xy.transpose(1, 0, 2)
        dx, dy = (b - a).T
        ex, ey = (c - a).T
        rx = x + 0.5 - a[indices, 0]
        ry = y + 0.5 - a[indices, 1]
        det = (dx * ey - dy * ex)[indices]
        with np.errstate(divide="ignore", invalid="ignore"):
            u = (rx * ey[indices] - ry * ex[indices]) / det
            v = (ry * dx[indices] - rx * dy[indices]) / det
            inside = (u >= 0) & (v >= 0) & (u + v <= 1)
        slot = (y[inside] * width + x[inside])
        face = indices[inside]
        za, zb, zc = batch[face, :, 2].T
        z = za + u[inside] * (zb - za) + v[inside] * (zc - za)
        np.maximum.at(depth, slot, z)
        front = z == depth[slot]
        pixels[slot[front]] = colors[first + face[front]]
    return pixels.reshape(height, width, 4)


def views(car):
    parts, colors = [], []
    for triangles, material in geometry(car):
        # 烘入简单的向上明暗。反射颜色和车灯状态仍由游戏实时控制。
        valid = trimesh.triangles.nondegenerate(triangles)
        triangles = triangles[valid]
        normal, valid = trimesh.triangles.normals(triangles)
        triangles = triangles[valid]
        if not len(triangles):
            continue
        intensity = {"Metal": 0.35, "Plate": 0.91, "Rim": 0.17, "Glass": 0.07,
                     "Tire": 0.016, "Dark": 0.025, "Carbon": 0.035}.get(material, 0.055)
        tint = float(material == "Paint")
        glow = float(material in {"Head", "Tail"})
        rgb = (0.73 + 0.27 * normal[:, 1:2]) * [intensity, tint, 0]
        rgb[:, 2] = glow
        colors.append(np.column_stack([rgb, np.ones(len(rgb))]))
        parts.append(triangles)
    triangles = np.concatenate(parts)
    colors = np.rint(np.concatenate(colors) * 255).astype(np.uint8)
    side = raster(triangles, colors, 256)
    end = triangles[:, :, [2, 1, 0]]
    rear = raster(end * [1, 1, -1], colors, 128)
    front = raster(end, colors, 128)
    return np.hstack([side, rear, front])


def bake():
    cars = json.loads((CARS / "cars.json").read_text(encoding="utf8"))
    ids = [car["id"] for car in cars]
    if not ids or len(set(ids)) != len(ids):
        raise ValueError("cars.json 需要非空且唯一的车型 ID，图集按这个列表的原顺序排布")
    atlas = Image.new("RGBA", (512, HEIGHT * len(cars)))
    for index, car in enumerate(cars):
        row = Image.fromarray(views(car))
        if not row.getbbox():
            raise ValueError(f"{car['id']} 的反射轮廓为空")
        atlas.paste(row.resize((512, HEIGHT), Image.Resampling.LANCZOS), (0, index * HEIGHT))
        print(car["id"])
    atlas.save(OUTPUT, optimize=True)


if __name__ == "__main__":
    bake()
