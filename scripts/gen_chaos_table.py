"""由 tools/net/chaos_effects.json（随机效果总表，唯一来源；UE 工程 Tools/net/ 的副本）生成 game/scripts/chaos_table.gd。

  python scripts/gen_chaos_table.py

v2.14（规格14 §8）：100 个可抽的效果 + 3 个内部效果（bomb_pass / bomb_boom / box_tag，internal = true，不参加抽取）。
表里的新键 race_only / items_only / min_players / internal 原样带进生成的表（抽取规则见 net.gd 的 _chaos_usable）。
UE 版的 C++ 表手写，它的测试读 json 逐项比对；Godot 的 --chaostest 开头也拿生成的表和 json 逐项比对。
UE 工程里的 Tools/net/gen_chaos_table.py 生成一字不差的内容（另外把 json / md 拷进本仓库 tools/net/），两个生成器要一起改。
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGETS = ("all", "one", "leader", "last", "two", "center")


def main():
    t = json.loads((ROOT / "tools" / "net" / "chaos_effects.json").read_text(encoding="utf-8"))
    fx = t["effects"]
    ids = [e["id"] for e in fx]
    if len(ids) != len(set(ids)):
        sys.exit("效果 id 有重复")
    pub = [e for e in fx if not e.get("internal")]
    if len(pub) != 100 or len(fx) != 103:
        sys.exit(f"必须正好 100 个可抽的效果 + 3 个内部效果（现在 {len(pub)} + {len(fx) - len(pub)}）")
    for e in fx:
        if e["target"] not in TARGETS or e["dur"] < 0 or e["dur"] > 30:
            sys.exit(f"效果 {e['id']} 的目标或时长不对")
        for k in ("race_only", "items_only", "internal"):
            if k in e and not isinstance(e[k], bool):
                sys.exit(f"效果 {e['id']} 的 {k} 必须是 true / false")
        if "min_players" in e and not isinstance(e["min_players"], int):
            sys.exit(f"效果 {e['id']} 的 min_players 必须是整数")

    def lit(v):
        return json.dumps(v, ensure_ascii=False)

    lines = [
        "# 自动生成，不要手改：改 tools/net/chaos_effects.json（UE 工程 Tools/net/ 的副本）后运行 python scripts/gen_chaos_table.py",
        "# 随机效果总表（规则见 tools/net/CHAOS_EFFECTS.md、tools/SPEC_v2.13.md §2 和 tools/SPEC_v2.14.md §8）。Godot / UE / Python 参考端用同一份数值，",
        "# --chaostest 开头逐项和 chaos_effects.json 比对。race_only = 要赛道样条（自由驾驶不出）；items_only = 只在房间开了道具时出；",
        "# min_players = 至少几个在赛的人；internal = 房主内部发的后续效果（bomb_pass / bomb_boom / box_tag，不参加抽取、不进“最近抽过”）",
        "class_name ChaosTable",
        "",
        f"const VERSION := {t['version']}",
        f"const CONTENT := {lit(t.get('content', ''))}",
        f"const EVERY := {float(t['every_s'])}",
        f"const ROULETTE := {float(t['roulette_s'])}",
        f"const NO_REPEAT := {t['no_repeat']}",
        f"const RELAX_PAD := {float(t['relax_pad_s'])}",
        f"const TELEPORT_GRACE := {float(t['teleport_grace_s'])}",
        f"const IDS := {lit(ids)}",
        f"const INTERNAL := {lit([e['id'] for e in fx if e.get('internal')])}",
        "",
        "const EFFECTS := [",
    ]
    lines += [f"\t{lit(e)}," for e in fx]
    lines += [
        "]",
        "",
        "",
        "static func find(id: String) -> Dictionary:",
        "\tfor e in EFFECTS:",
        "\t\tif e[\"id\"] == id:",
        "\t\t\treturn e",
        "\treturn {}",
        "",
        "# 内部效果（不参加抽取、轮盘里也不出现）",
        "static func internal(id: String) -> bool:",
        "\treturn INTERNAL.has(id)",
        "",
    ]
    out = ROOT / "game" / "scripts" / "chaos_table.gd"
    out.write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print(f"写好 {out}（{len(pub)} 个效果 + {len(fx) - len(pub)} 个内部效果）")


if __name__ == "__main__":
    main()
