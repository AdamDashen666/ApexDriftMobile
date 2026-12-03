# v2.14 ui-godot 交接笔记（分支 v214-ui）

范围：ui_parity.md 第 2 节里改 Godot 的项（A1–A4、A6–A9、A11、A14、A15、B1–B4、C1–C3、D1、D2、E1–E3、F1–F3、G1、H1、I1、I2）+ 规格14 §3 定的几条 + §1.12 新圈速纪录键；后加：G7 MetalFX 设置行、镜头按地形抬高、竞速最快圈接 `Score.race_lap`。手机不适合照搬的按 ui_parity 第 3 节做。

## 测试状态（重要）
- 只跑过一次 CI（run 47109265065）：编译不过，`ui.gd` 的 `var three := … not main.net_on()` 推不出类型，已改成 `var three: bool`。之后按用户要求不再推 CI：**所有测试（autotest / desktest / 联机 / 截图）都还没真正跑过**，界面截图一张都没看过。
- 自查：4 个独立审查（ui.gd 三段 + main.gd 和其余脚本）+ 脚本扫描（`:=` 推断、未声明标识符、调用参数个数、成员是否存在、局部变量重名），只查出上面那一处和几处测试 / 逻辑小问题（已改）。

## 改了哪些文件（合并时注意）
- `ui.gd`：几乎重写（菜单、设置、暂停、结算、加载、操作说明、HUD、导航、改键界面）；联机界面只做 G1 的局部改动。**合并 v214-race 时整个文件取 v214-ui 的（`git checkout --ours`），不要逐块解**（试合并有 5 块冲突；逐块解会把 race 的 `var mm_zoom` 一类的行带进来，多余），race / gfx 两路对旧 ui.gd 的改动已经搬进来了：
  - race-godot 的钩子：`_draw_hud` 里调 `RaceHud.draw`、小地图 `RaceHud.minimap_gates`（车头朝上时用画布变换转过去）、`_mm_zoom`（车开出赛道包围盒时小地图缩小，规格14 §1.13）。`RaceHud` 合并前不存在，用 `Ui.race_hud()` 按类名动态找；合并后可以改成直接调用，不改也能用。`RaceHud.HELP_LINE` 没用：操作说明“比赛规则”页有完整的检查点一段（终点门 + 折返点，规格14 §1.2–§1.4）。
  - gfx-godot 的 G7：设置“画面”页的“MetalFX 超分”行只在 `Gfx.metalfx_ok()` 为真时显示（`Ui.gfx_cls()` 动态找 `Gfx`），切换 = `Save.metalfx` → `Gfx.metalfx` → `perf.apply()`；开机在第一次 `perf.setup` 前设好。存档键 `s/metalfx`，默认关。
- `main.gd`：模式（`cur_mode`）、开局 / 结算 / 纪录（`_commit_records`、`best_race_lap()`、`_on_race_lap`）、自动漂移规则、按键和手柄、返回键、`_on_action` 新动作（含 `set_mfx`）、`_restore_defaults`、测试（`_manual_test`、`_v214_ui_tests`、desktest 加项）、截图 `--uishots=`。
  - `reset_car` 没动；`_tick_net` 只改一行（联机通知走 `ui.hud_notice`），和 race 的改动不重叠，合并以 race 的写法为准。
  - 试合并（`git merge-tree`）：和 race 只冲突 `_ready` 里测试参数那一块（并起来：`--uishots=` + `--racetest`），和 assets 只冲突文件末尾两边各加的函数（都留）；gfx / cars / items 不冲突（main.gd 的 `load_map`、`_physics_process` 都能自动合）。
- `score.gd`：只改计分规则（衔接 2.4、漂移区 ×1.25 / 贴弯 ×1.65、擦墙 1.8–6.8 / 断连击 ≥ 8.5、撞道具不加分、事件文案中英）、影子 `best` / `peak` / `max_mult`、`map_id`、`clip_points()`、`fmt_lap()`。race 也改了 score.gd：试合并只冲突逆行那一行（都是 18 km/h，用 race 的 `RaceGates.WRONG_KMH` 那行），其余自动合。
- `referee.gd`：`record_ok(key, v, meta)` 加新键的上下限、`NOTE_MS` 6 秒。`tick()` 已退回原样（竞速的加速 / 进度检查用 race 的版本：`score.race.on`、L_route）。
- `car.gd`：手动挡。`cam.gd`：4 个机位、按住后视、视野偏移、5 机位运镜、菜单拖动环视、**机位抬到地形以上**（`_above_ground`：有 `world.terrain_height` 才处理；车自己在地形下面时——隧道、桥下——不抬）、**高车按车高抬高拉远**（`_tall()` = max(cars.json `height` − 1.25, 0)，系数照 UE 弹簧臂：追车高度 +0.64 ×、距离 +0.59 ×、看的点 +0.55 ×，菜单环绕半径 +1.2 ×、看的点 +0.3 ×；OGRE 2.27 m 要看截图再调）。
- `save.gd` 漆色：`fit_paints()` 按 cars.json 的车数补齐 / 截断（v2.14 起 11 辆，新车用 `paint` 字段）；老存档 7 辆的漆色保留前 7 个。选车界面本来就按 `GameData.cars.size()` 显示 n / 11 和序号点。
- 新文件 `keys.gd`；`save.gd`、`game_data.gd`、`sfx.gd`、`puppet.gd`、`update.gd`、CI `build.yml`（截图步骤加两遍 `--uishots`）。

## 定下来的做法
- 纪录键：`<图>_0` 自由漂移、`<图>_1` 三分钟、`<图>_lap14` 三圈竞速最快圈（规格14 §1.12）、全局 `single` / `peak` / `combo`，都在 `Save.best`，签名照旧。最快圈下限 = L_min ÷ (该车极速 × 1.12 + 8)，L_min 读 `checkpoints.json` 的 `min_m`，没有时按全长 × 0.9。
- **最快圈只在三圈竞速里记**，值取 `Score.race_lap` 报的圈（没有这个信号时用 `score.best_lap`）。UE 侧（ui-ue / race-ue）请对齐。
- 纪录写入时机同 UE CommitSessionRecord：重开、回主菜单（一局进行中）、结算；自动漂移参与过、联机、裁判判无效、自检发现修改都不写。
- 贴弯点：地图数据没有，`Score.clip_points()` 按 UE 地图脚本的算法从漂移区算（和 UE 差 ≤ 2.2 m）；`map.json` 的 zone 有 `clip` / `cr` 时直接用。
- 车灯夜间默认开（H / 手柄 ↑）；主音量 0 = 静音；视野相对默认 −10…+15°；帧率显示默认关；撞道具不加分；联网 / 局域网用页签；Mac 全屏 F11 / ⌃⌘F，道具 G。
- “退出游戏？”框开着时回车 / 手柄 Start 不在框后面开局。

## 需要别人配合 / 合并后要看
- assets-godot：`build_maps.py` 导出 zone 时带上 `clip`（Godot 坐标）和 `cr`，代码会优先用。
- 合并后统一测试时请看：手机 / Mac 两套 `--uishots` 截图（加载、菜单 3 模式、设置 4 页、操作说明 3 页、倒计时、HUD 三种模式、逆行、手动挡、暂停、结算）；`RaceHud` 的横幅（y = 252）和“方向错误”横幅（y 226–290）同时出现会叠在一起，要挪一个。
- UE（ui-ue）：新圈速纪录键“只在三圈竞速里记”对齐；操作说明的检查点 / 越野文案可以照抄 `ui.gd` `_help_rules()`。
