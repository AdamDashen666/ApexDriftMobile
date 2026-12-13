"""在仓库根目录运行 python scripts/bake_light.py，需要 NumPy 和 Pillow。
每像素 2 米，图心为世界原点。RGB 存夜间照度和招牌色，A 存天空遮蔽率。
"""
import json
import struct
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter


MAPS = Path(__file__).resolve().parents[1] / "game/assets/maps"


def static_points(path):
    # 本工程的地图 glb 使用独立、紧排的世界空间 float3 顶点缓冲。
    with path.open("rb") as stream:
        stream.seek(12)
        size, tag = struct.unpack("<I4s", stream.read(8))
        assert tag == b"JSON"
        scene = json.loads(stream.read(size))
        stream.read(8)
        blob = stream.read()
    for mesh in scene["meshes"]:
        for part in mesh["primitives"]:
            material = scene["materials"][part["material"]]["name"]
            if material not in ("X_Sign", "X_Glow", "X_Screen", "X_Facade", "X_Rail") and not mesh["name"].startswith("Barrier_"):
                continue
            accessor = scene["accessors"][part["attributes"]["POSITION"]]
            view = scene["bufferViews"][accessor["bufferView"]]
            assert accessor["componentType"] == 5126 and view.get("byteStride", 12) == 12
            offset = view.get("byteOffset", 0) + accessor.get("byteOffset", 0)
            xyz = np.frombuffer(blob, "<f4", accessor["count"] * 3, offset).reshape(-1, 3)
            yield material, xyz[:, [0, 2]]


def bake(folder):
    data = json.loads((folder / "map.json").read_text(encoding="utf8"))
    points = np.array(data["p"]).reshape(-1, 3)[:, [0, 2]]
    if "bounds" in data:
        points = np.array(data["bounds"]).reshape(2, 2).T
    width, height = (np.ceil((abs(points).max(axis=0) + 96) / 128) * 128).astype(int)
    masks = {}

    def mark(key, xz):
        if not len(xz):
            return
        mask = masks.setdefault(key, np.zeros((height, width), dtype=np.uint8))
        x, z = np.floor(np.array(xz) / 2 + [width / 2, height / 2]).astype(int).T
        inside = (x >= 0) & (x < width) & (z >= 0) & (z < height)
        mask[z[inside], x[inside]] = 255

    def blur(key, radius, gain):
        if key not in masks:
            return np.zeros((height, width), dtype=np.float32)
        img = Image.fromarray(masks[key]).filter(ImageFilter.GaussianBlur(radius))
        return np.minimum(1, np.asarray(img, dtype=np.float32) * (gain / 255))

    trees = folder / "trees.bin"
    if trees.exists():
        mark("canopy", np.fromfile(trees, dtype="<f4").reshape(-1, 8)[:, :2])
    for name, placements in data["props"].items():
        xz = [[p[0], p[2]] for p in placements]
        mark("prop", xz)
        if "Lamp" in name or "Lantern" in name or "Floodlight" in name:
            mark("lamp", xz)
    mark("lamp", [[p[0], p[2]] for p in data.get("lights", [])])
    for name, xz in static_points(folder / "map.glb"):
        if name in ("X_Sign", "X_Screen", "X_Glow"):
            mark("neon" if name != "X_Glow" else "glow", xz)
        else:
            mark("edge", xz)
    sky = blur("canopy", 1.6, 6) * 0.51 + blur("prop", 1.4, 7) * 0.38 + blur("edge", 1, 3) * 0.42
    # 先汇合相邻光源再量化。海上桥面没有路灯，保留护栏的暖色反弹光。
    warm = blur("lamp", 1.35, 11) + blur("glow", 1.3, 3) * 0.45
    cool = blur("neon", 1.6, 6) + blur("glow", 1.0, 3) * 0.35
    if folder.name == "AkaneWind":
        warm += blur("edge", 1.6, 2) * 0.25
    rgba = np.stack([warm + cool * 0.24, warm * 0.70 + cool * 0.49, warm * 0.42 + cool, sky], axis=-1)
    # 外圈淡出，避免钳位采样把边界上的阴影拉到地图以外。
    rgba[[0, -1], :] = 0
    rgba[:, [0, -1]] = 0
    image = Image.fromarray(np.rint(np.clip(rgba, 0, 1) * 255).astype(np.uint8))
    image.save(folder / "light.png", optimize=True)
    print(folder.name, image.size, image.getextrema())


if __name__ == "__main__":
    for file in sorted(MAPS.glob("*/map.json")):
        bake(file.parent)
