"""按每款车前后灯的实际形状烘焙局部光晕，依赖 NumPy、trimesh。"""
from pathlib import Path
import json

import numpy as np
import trimesh


CARS = Path(__file__).resolve().parents[1] / "game/assets/cars"
OUTPUT = CARS / "details/lamps.glb"
CELL = 0.048


def emitters(mesh, kind):
    # 在车灯正面按网格汇总有效面积，曲面转角处保留最靠外的深度。
    weights = mesh.area_faces * np.abs(mesh.face_normals[:, 0])
    if weights.sum() < 1e-8:
        return
    points, _ = trimesh.sample.sample_surface(mesh, 24000, face_weight=weights, seed=47)
    cells = np.floor(points[:, 1:] / CELL + [0.5, 0.0])
    _, labels, count = np.unique(cells, axis=0, return_inverse=True, return_counts=True)
    labels = labels.ravel()
    power = count * weights.sum() / (len(points) * CELL ** 2)
    pos = np.zeros((len(count), 3))
    np.add.at(pos, labels, points)
    pos /= count[:, None]
    sign = -1 if kind == "Tail" else 1
    depth = np.full(len(count), -np.inf)
    np.maximum.at(depth, labels, sign * points[:, 0])
    pos[:, 0] = depth * sign
    # 连成一片的大灯，光斑重叠得更多。按局部发光面积压低亮度。
    power = np.minimum(power, 1.0)
    delta = pos[:, None, :] - pos[None, :, :]
    radius = 2.0 * CELL
    falloff = np.maximum(1.0 - np.sum(delta ** 2, axis=2) / radius ** 2, 0.0)
    power /= np.maximum(1.0, falloff @ power / 2.8)
    for xyz, weight in zip(pos, power):
        if weight > 0.012:
            yield xyz, weight, kind == "Running"


def lamp_mesh(path):
    scene = trimesh.load_scene(path, process=False)
    vertices, colors, faces = [], [], []
    for mesh in scene.geometry.values():
        slot = mesh.visual.material.name.removeprefix("X_")
        if slot not in {"Tail", "Head", "Running"}:
            continue
        for center, weight, amber in emitters(mesh, slot):
            start = len(vertices)
            for u, v in [(0, 0), (1, 0), (1, 1), (0, 1)]:
                vertices.append(center + [0, (v - 0.5) * 0.012, (u - 0.5) * 0.012])
                colors.append([255 * u, 255 * v, 255 * int(amber), round(255 * weight)])
            faces += [[start, start + 1, start + 2], [start, start + 2, start + 3]]
    return trimesh.Trimesh(vertices, faces, vertex_colors=np.asarray(colors, dtype=np.uint8), process=False)


def bake():
    result = trimesh.Scene()
    for car in json.loads((CARS / "cars.json").read_text(encoding="utf8")):
        key = car["id"]
        mesh = lamp_mesh(CARS / f"{key}.glb")
        print(key, len(mesh.faces) // 2)
        result.add_geometry(mesh, node_name=key, geom_name=key)
    OUTPUT.parent.mkdir(exist_ok=True)
    result.export(OUTPUT, include_normals=True)


if __name__ == "__main__":
    bake()
