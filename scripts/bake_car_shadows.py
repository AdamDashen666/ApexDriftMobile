"""从原车的 Body 烘焙单材质投影外壳。车轮、尾翼在游戏内独立运动。
在仓库根目录运行 python scripts/bake_car_shadows.py。
依赖 NumPy、trimesh、scipy、scikit-image、fast-simplification。
"""
import json
from pathlib import Path

import numpy as np
import trimesh
from scipy.ndimage import gaussian_filter
from skimage.measure import marching_cubes


CARS = Path(__file__).resolve().parents[1] / "game/assets/cars"
OUTPUT = CARS / "shadows/bodies.glb"


def shadow_body(path):
    scene = trimesh.load_scene(path, skip_materials=True, merge_primitives=True, process=False)
    transform, name = scene.graph["Body"]
    body = scene.geometry[name].apply_transform(transform)
    # 从三个轴的投影填充内部，消除座椅、格栅等细件，保留前后轮拱。
    grid = body.voxelized(pitch=0.025).fill(method="orthographic")
    density = gaussian_filter(np.pad(grid.matrix.astype(np.float32), 3), sigma=0.63)
    vertices, faces, _, _ = marching_cubes(density, level=0.5, gradient_direction="ascent")
    vertices = trimesh.transform_points(vertices - 3, grid.transform)
    shell = trimesh.Trimesh(vertices, faces)
    hull = shell.simplify_quadric_decimation(face_count=1800, aggression=5)
    hull.vertices = np.clip(hull.vertices, *body.bounds)
    if hull.volume < 0:
        hull.invert()
    print(path.stem, len(body.faces), "->", len(hull.faces))
    return hull


def bake():
    shadows = trimesh.Scene()
    for car in json.loads((CARS / "cars.json").read_text(encoding="utf8")):
        name = car["id"]
        mesh = shadow_body(CARS / f"{name}.glb")
        shadows.add_geometry(mesh, node_name=name, geom_name=name)
    OUTPUT.parent.mkdir(exist_ok=True)
    shadows.export(OUTPUT, include_normals=True)


if __name__ == "__main__":
    bake()
