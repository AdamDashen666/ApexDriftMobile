# v2.14 int-godot 交接笔记（移动版集成分支 v214-int）

分支 `v214-int`（worktree `.wt/int`，从 main b8e7051 拉出），只在本地提交，没推、没跑 CI，本机不编译（全部验证留到统一 CI）。
各路笔记 `notes_v214_{race,assets,gfx,cars,ui}.md` 原样保留；agent.md / important.md 用 main 的（没改）。

## 第一轮已合并（按顺序，`git merge --no-ff` 本地分支，每个一提交）
| 提交 | 分支（分支头） | 冲突 |
|---|---|---|
| 31d86ee | v214-race（5028b36） | 无 |
| a94dcf1 | v214-assets（22a5676） | 无 |
| 0457aae | v214-gfx（3bd95ca） | 无 |
| 2df6142 | v214-cars（ee3553b） | 无 |
| 0b89e3a | v214-ui（ed38b19） | main.gd、score.gd、ui.gd |
| f7bdc1a、4616daa | 合并后衔接修正（见下） | — |

## 冲突怎么解的
- `ui.gd`：整个取 v214-ui 的。race 对旧 ui.gd 的改动已由 ui 搬进去：`RaceHud.draw` / `minimap_gates` 按类名动态找（`Ui.race_hud()`），小地图缩放叫 `_mm_zoom`；`RaceHud.HELP_LINE` 不用（操作说明“比赛规则”页有完整一段）。
- `main.gd`：`_ready` 两处测试参数并起来：`--uishots=`、`--racetest`，另把 gfx 的 `--gfxshots=` / `--gfxbench` 加进 test_mode（同 `--shots=` / `--bench`），`--gfxshots=` 加进 `Referee.ratio_on = false` 那行（GfxTest.shots 自己也设）。文件末尾 assets 的 `_shots_offroad` 和 ui 的 `_uishots` 都留。
- `score.gd`：计圈 / 逆行用 race 的（`_lap_complete`、`RaceGates.WRONG_KMH` = 18）；ui 改的最快圈文案 `BEST LAP! 刷新最快圈速` 挪进 `_lap_complete`（race 把那段代码搬进了这个函数，冲突块里取 race 的会丢掉它）。

## 自动合并、逐处核对过的
- `reset_car` = race 的；`_tick_net` = race 的 + ui 的 `ui.hud_notice(nt)` 一行（冲线进度 `score.route_len`、赛道长 `route_m()` / `route_min()`）。`load_map`、`_physics_process`、`_autotest` 三路的改动都在。
- `referee.gd`：race 的 `tick` / 竞速检查 + ui 的 `record_ok(key, v, meta)` 新键上下限、`NOTE_MS` 6000（ui 自己把 tick 退回了原样，不冲突；整个取 race 的会丢掉 record_ok 的第三个参数，save.gd 调用会编不过）。
- `world.gd`：以 assets 为底（地形 / 树 / 碰撞 / 加载）；race 的 3 行 `set_meta("road")` 在 `_collision`；gfx 的 `_env_look` / `_post` / `lod_trim` / `_process`（雾顶跟随）/ 散布在后面；`lod_k` 由 gfx 定义、assets 的 `_lod_k()` 读它。
- `mats.gd`：assets 的路面 / 地面 / 天空 + gfx 的车漆清漆 / 树叶 A2C / 散布着色器都在。`chaos.gd`：race 的改动 + gfx 的 `w.adjust_base()` 一行。
- `cars.json`、`CREDITS.txt` 和 v214-cars 一字不差（11 辆，带 off_grip / off_drag）。
- `build.yml`：race 的 `--racetest`、ui 的两遍 `--uishots`、gfx 的 Graphics A/B（软件 Vulkan）+ Metal gfxshots / gfxbench、assets 的 A/B 跑分都在；YAML 能解析。

## 合并后衔接修正（f7bdc1a、4616daa）
1. `race_test.gd` 的 `(m.ui as Ui).mm_zoom` → `_mm_zoom`：静态类型访问，不改 `--check-only` 就编不过（整轮 CI 卡在导入）。
2. `gfx_test._ground`：assets 的 map.glb 已经没有 `Terrain_*` 网格，临时地形碰撞建不出来，原来只打第 16 层射线 → 处处 NAN，`--gfxshots` 四张图都找不到远景 / 路外草地机位（FAIL）。改成先用 `world.terrain_height`，不在网格里才打射线。
3. A/B 跑分：基线从 `origin/main` 改成固定 v2.13 提交 `4a224d6`（已在 origin；game/ 和 e8b0abc 相同），`v214-*` 和 main 上都跑（只在 iOS 任务里，`[ipa]` / 手动触发）。v2.14 发布后改基线或删掉这一步。
4. 注释：树低模距离现在是 assets 的 60 m 默认 × G8 的 lod_k 0.76 ≈ 46 m（原注释写 v2.13 的 92 → 70 m）；World 现在有 gfx 的 `_process`。

## 本机做过的静态检查（没有 Godot）
冲突标记、重复的 func / var / signal / class_name、各脚本对 main / ui / 各类成员的引用、`(x as 类).成员`、调用参数个数、`res://` 路径、每路新增的行是否都还在（除上面有意取舍的几行）。只查出上面第 1、2 条。

## 拿不准 / 统一测试时要看
- 掉帧减负（G8）把树低模缩到约 46 m（v2.13 是 70 m）：近处换 impostor 会不会太近，要看截图 / 帧数再定 0.76 还是改成按绝对距离。
- 联机测试的 Python 参考端还是 2.13：`CONTENT`（race 的 `main._lan_py` 运行时替换）、`CAR_TOP_KMH` 没有 4 辆新车（不认识的车按 400 km/h，偏松，不会误报）。下一轮整个换成 UE 的 `tools/net/` 后要复核。
- `items.json` / `chaos_effects.json` 的 content 仍是 2.13（race 的检查放宽成 ≤ Net.CONTENT）。
- 载图变重：obstacles.json（红枫 1.6 MB）+ trees.bin + height5 + 散布在每次 load_map 解析，联机等加载的超时、autotest 720 s / racetest 600 s / cartest 400 s（11 辆）的时限可能吃紧。
- `--cartest` 的“0-100 BOREAS 最快、AGUNTA 最慢”：按 `accel_at` 离线估算 11 辆仍成立，但 TYPHON 只慢 BOREAS 约 0.08 s。
- ui 笔记：检查点横幅（y 252）和逆行横幅会叠；OGRE 镜头抬高的系数待截图。gfx 笔记：Metal 上 A2C / 清漆 / 散布着色器、A12 采样器槽都还没验证。
- `chaos_world` 给每个车型预热 3 个路人车外观，车型 7 → 11。

## 下一轮（等通知）
- `git merge-tree HEAD v214-items`（items 已提交的 e528eda，里面已合过 race）现在没有文本冲突；但 items 的工作目录还有未提交的 `project.godot`、`car.gd`、`puppet.gd`、`race_area.gd`，要等它提交。改 project.godot 会牵涉 native 版本（规格14 §0 尽量保持 4.7.2-1）。
- 两张新图素材、UE 定稿的 `tools/net/` 逐字节对齐，然后推 `v214-int` 跑全套 CI。注意本分支各提交都带 `[skip ci]`，推的时候分支头要是不带它的提交。
