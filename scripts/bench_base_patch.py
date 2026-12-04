#!/usr/bin/env python3
"""CI 的 A/B 跑分（build.yml 的 Bench A/B 那一步）：把 bench_probe.gd 和 v2.14 main._bench 里用它的几行，原样插进 v2.13 基线的 _bench，
两边打同样的 [BENCHX]（每帧分脚本 / 渲染 / 物理等三段、每帧平均 draws / 三角形、内存）和 [BENCHMEM]（随机效果车模池的内存）。
只动 CI 临时检出的基线 worktree，不动仓库。锚点找不到或不唯一就报错退出（基线固定为 4a224d6，不会变）。
用法：bench_base_patch.py <基线的 game 目录> <bench_probe.gd>
"""
import shutil
import sys
from pathlib import Path


def main() -> int:
    game = Path(sys.argv[1])
    probe = Path(sys.argv[2])
    shutil.copyfile(probe, game / "scripts" / "bench_probe.gd")
    path = game / "scripts" / "main.gd"
    src = path.read_text(encoding="utf-8")
    head = "func _bench() -> void:\n"
    a = src.find(head)
    if a < 0 or src.find(head, a + 1) >= 0:
        print("::error::基线 main.gd 里找不到唯一的 func _bench")
        return 1
    b = src.find("\nfunc ", a + len(head))
    if b < 0:
        b = len(src)
    body = src[a:b]
    # (锚点, 插入的行, 插在锚点前 / 后)
    edits = [
        ("\tRenderingServer.viewport_set_measure_render_time(rid, true)\n", "\tvar probe := BenchProbe.new()\n\tadd_child(probe)\n", "after"),
        ("\tfor mi in 4:\n", "\t\tif probe.skip_map(mi):\n\t\t\tcontinue\n", "after"),
        ("\t\tvar dts: Array[float] = []\n", "\t\tawait probe.settle()\n\t\tprobe.begin(rid)\n", "before"),
        ("\t\tvar n := dts.size()\n", "\t\tvar px := probe.finish(String(GameData.MAPS[mi][\"id\"]))\n", "before"),
        ("\t\tcar.stop_auto(false)\n", "\t\tprint(px)\n\t\tif probe.full_run():\n\t\t\tprint(await probe.hud_ab(self, rid, String(GameData.MAPS[mi][\"id\"])))\n", "before"),
        ("\tget_tree().quit(0)\n", "\tif probe.full_run():\n\t\tawait probe.car_pool_mem(self)\n", "before"),
    ]
    for anchor, ins, where in edits:
        if body.count(anchor) != 1:
            print("::error::基线 _bench 里的锚点不唯一或找不到：%r（%d 处）" % (anchor, body.count(anchor)))
            return 1
        body = body.replace(anchor, anchor + ins if where == "after" else ins + anchor)
    const = "const BenchProbe := preload(\"res://scripts/bench_probe.gd\")\n\n"
    path.write_text(src[:a] + const + body + src[b:], encoding="utf-8")
    print("基线 _bench 已插入 bench_probe（%s）" % path)
    return 0


if __name__ == "__main__":
    sys.exit(main())
