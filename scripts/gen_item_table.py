"""由 tools/net/items.json（道具总表，唯一来源）生成 game/scripts/item_table.gd。

  python scripts/gen_item_table.py

UE 的道具表手写，Python 参考端直接读 json；Godot 用这里生成的表，--itemtest 开头再逐项和 json 比对（规格13 §1.5、规格14 §8.5）。
v2.14（规格14 §8）：45 个道具 + 只有恶作剧会发的 dud（权重 [0, 0]，永远抽不到）；新目标 ahead_item（顺手牵羊）。
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CLS = ("self", "drop", "target", "area", "track")
TARGETS = ("ahead1", "leader", "ahead_all", "others", "ahead_item")


def main():
    t = json.loads((ROOT / "tools" / "net" / "items.json").read_text(encoding="utf-8"))
    items = t["items"]
    ids = [e["id"] for e in items]
    if len(ids) != 46 or len(set(ids)) != 46 or ids[-1] != "dud":
        sys.exit("必须正好 45 个不重复的道具 + 最后一个 dud")
    if items[-1]["w"] != [0, 0] or any(e["w"] == [0, 0] for e in items[:-1]):
        sys.exit("只有 dud 的权重是 [0, 0]")
    for e in items:
        if e["cls"] not in CLS or len(e["w"]) != 2:
            sys.exit(f"道具 {e['id']} 的 cls / 权重不对")
        if e["cls"] == "target" and e.get("target") not in TARGETS:
            sys.exit(f"道具 {e['id']} 的 target 不对")

    def lit(v):
        return json.dumps(v, ensure_ascii=False)

    lines = [
        "# 自动生成，不要手改：改 tools/net/items.json（UE 工程 Tools/net/ 的副本）后运行 python scripts/gen_item_table.py",
        "# 联机道具总表（规则见 tools/net/LAN_PROTOCOL.md“道具”、tools/SPEC_v2.13.md §1 和 tools/SPEC_v2.14.md §8）。Godot / UE / Python 参考端用同一份数值，",
        "# --itemtest 开头逐项和 items.json 比对。权重 w = [a, b] → a + b·f（f = (名次 − 1) / max(1, 人数 − 1)，负数按 0；dud 是 [0, 0]，只会被恶作剧放进账本）",
        "class_name ItemTable",
        "",
        f"const VERSION := {t['version']}",
        f"const CONTENT := {lit(t['content'])}",
        f"const IDS := {lit(ids)}",
        f"const NAMES := {lit({e['id']: e['name'] for e in items})}",
        f"const DESCS := {lit({e['id']: e['desc'] for e in items})}",
        "",
        "const ITEMS := [",
    ]
    lines += [f"\t{lit(e)}," for e in items]
    lines += [
        "]",
        "",
        "",
        "static func find(id: String) -> Dictionary:",
        "\tfor e in ITEMS:",
        "\t\tif e[\"id\"] == id:",
        "\t\t\treturn e",
        "\treturn {}",
        "",
    ]
    out = ROOT / "game" / "scripts" / "item_table.gd"
    out.write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print(f"写好 {out}（{len(ids)} 个道具）")


if __name__ == "__main__":
    main()
