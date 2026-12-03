# v2.14 int-godot 交接笔记（移动版集成分支 v214-int）

分支 `v214-int`（worktree `.wt/int`，从 main b8e7051 拉出），只在本地提交，没推、没跑 CI，本机不编译（全部验证留到统一 CI）。
各路笔记 `notes_v214_{race,assets,gfx,cars,ui,items}.md` 原样保留；agent.md / important.md 用 main 的（没改）。

## 已合并（按顺序，`git merge --no-ff` 本地分支，每个一提交）
| 提交 | 分支（分支头） | 冲突 |
|---|---|---|
| 31d86ee | v214-race（5028b36） | 无 |
| a94dcf1 | v214-assets（22a5676） | 无 |
| 0457aae | v214-gfx（3bd95ca） | 无 |
| 2df6142 | v214-cars（ee3553b） | 无 |
| 0b89e3a | v214-ui（ed38b19） | main.gd、score.gd、ui.gd |
| f7bdc1a、4616daa | 第一轮合并后衔接修正（见下） | — |
| 75a87e9 | v214-items（9138842，已含 race 5028b36） | 无 |
| 68ddd1e、b1ab0a3 | 地板是岩浆的着色器（见下） | — |
| f18a12c | 界面道具数 25 → 45 种 | — |

## 冲突怎么解的
- `ui.gd`：整个取 v214-ui 的。race 对旧 ui.gd 的改动已由 ui 搬进去：`RaceHud.draw` / `minimap_gates` 按类名动态找（`Ui.race_hud()`），小地图缩放叫 `_mm_zoom`；`RaceHud.HELP_LINE` 不用（操作说明“比赛规则”页有完整一段）。
- `main.gd`：`_ready` 两处测试参数并起来：`--uishots=`、`--racetest`，另把 gfx 的 `--gfxshots=` / `--gfxbench` 加进 test_mode（同 `--shots=` / `--bench`），`--gfxshots=` 加进 `Referee.ratio_on = false` 那行（GfxTest.shots 自己也设）。文件末尾 assets 的 `_shots_offroad` 和 ui 的 `_uishots` 都留。
- `score.gd`：计圈 / 逆行用 race 的（`_lap_complete`、`RaceGates.WRONG_KMH` = 18）；ui 改的最快圈文案 `BEST LAP! 刷新最快圈速` 挪进 `_lap_complete`（race 把那段代码搬进了这个函数，冲突块里取 race 的会丢掉它）。

## 自动合并、逐处核对过的
- `reset_car` = race 的；`_tick_net` = race 的 + ui 的 `ui.hud_notice(nt)` 一行（冲线进度 `score.route_len`、赛道长 `route_m()` / `route_min()`）。`load_map`、`_physics_process`、`_autotest` 各路的改动都在。
- `referee.gd`：race 的 `tick` / 竞速检查 + ui 的 `record_ok(key, v, meta)` 新键上下限、`NOTE_MS` 6000（整个取 race 的会丢掉 record_ok 的第三个参数，save.gd 调用会编不过）。
- `world.gd`：以 assets 为底（地形 / 树 / 碰撞 / 加载）；race 的 3 行 `set_meta("road")` 在 `_collision`；gfx 的 `_env_look` / `_post` / `lod_trim` / `_process`（雾顶跟随）/ 散布在后面；`lod_k` 由 gfx 定义、assets 的 `_lod_k()` 读它。
- `mats.gd`：assets 的路面 / 地面 / 天空 + gfx 的车漆清漆 / 树叶 A2C / 散布着色器都在。`chaos.gd`：race + items 的改动 + gfx 的 `w.adjust_base()` 一行。
- items：`car.gd` 的道具状态和 ui 的手动挡（`thr_eff` 乘 `_manual_k()`）、`puppet.gd` 的 `it_wheels` 和 ui 的 `net_ghost` 都在；新道具名 / 说明从 ItemTable 取，界面直接显示；大换车按 `GameData.cars`（11 辆）。
- `cars.json`、`CREDITS.txt` 和 v214-cars 一字不差（11 辆，带 off_grip / off_drag）。
- `build.yml`：race 的 `--racetest`、ui 的两遍 `--uishots`、gfx 的 Graphics A/B（软件 Vulkan）+ Metal gfxshots / gfxbench、assets 的 A/B 跑分都在；YAML 能解析。

## 合并后衔接修正
1. `race_test.gd` 的 `(m.ui as Ui).mm_zoom` → `_mm_zoom`：静态类型访问，不改 `--check-only` 就编不过（整轮 CI 卡在导入）。
2. `gfx_test._ground`：assets 的 map.glb 已经没有 `Terrain_*` 网格，临时地形碰撞建不出来，原来只打第 16 层射线 → 处处 NAN，`--gfxshots` 四张图都找不到远景 / 路外草地机位（FAIL）。改成先用 `world.terrain_height`，不在网格里才打射线。
3. A/B 跑分：基线从 `origin/main` 改成固定 v2.13 提交 `4a224d6`（已在 origin；game/ 和 e8b0abc 相同），`v214-*` 和 main 上都跑（只在 iOS 任务里，`[ipa]` / 手动触发）。v2.14 发布后改基线或删掉这一步。
4. 注释：树低模距离现在是 assets 的 60 m 默认 × G8 的 lod_k 0.76 ≈ 46 m（原注释写 v2.13 的 92 → 70 m）；World 现在有 gfx 的 `_process`。
5. 界面里写死的“25 种”道具（操作说明、联机房间两处）改成 45 种。UE 文案定了再对一遍。

## 地板是岩浆的画面（items 交代的，68ddd1e、b1ab0a3）
- 全局着色器参数 `lava`（0–1，`Chaos214B.lava_view` 按 fade_s 过渡设）统一由 `Mats.ensure_globals()` 注册：静态标记、进程里只 `global_shader_parameter_add` 一次，`Mats._shader` 编含 `global uniform` 的着色器前先调；`Chaos214B.ensure_globals()` 改成转调它。原来的 `global_shader_parameter_get_list()` 在真渲染器（Metal / Vulkan）上只有编辑器里能用（Godot 源码里非编辑器直接 ERR 返回空），正式版和 CI 的截图 / Metal 那几步每次启动报一行错；两处各自 add 还会报重复（dummy 和真渲染器的 add 遇到重名都 ERR）。运行时引擎不校验着色器里的全局参数是否存在（只在编辑器里校验）；无窗口（dummy）下 add 只记个名字、set 是空操作。
- `TERRAIN`：lava > 0 时越野地面变暗色冷却壳 + Voronoi 裂纹自发光（约 3.6 m 一块、慢慢明暗起伏），只在效果期间算，不多采样、不加采样器；远处按像素宽度加宽裂纹不闪。`VCOL_FLAT`（远景环 Far_）：同样的暗壳 + 按裂纹平均亮度的均匀暗红光（车在区域边上时接得上；Far_ 查过没有水面颜色）。
- `GRASS`（路边草）、`SCATTER_GRASS` / `SCATTER`（地表散布的草、花、碎石）：顶点按 1 − lava 缩到 0，岩浆时整个看不见（不动节点可见性）。
- 不变色：路面、路肩（Road_ 网格里的 X_Shoulder，碰撞上算路面）、游乐场平台、Solid_（规格14 §1.8 都是路面），水，树和路边灌木。
- 只用 glslangValidator 套 GLSL 450 外壳查过这 5 个着色器的语法；Godot 里的编译、Metal（A12 采样器槽）、画面效果都要统一测试看（`--chaostest` 的 lava_floor 只查玩法和 `_lv_k`）。

## 本机做过的静态检查（没有 Godot）
冲突标记、重复的 func / var / signal / class_name、各脚本对 main / ui / world / 各类成员的引用、`(x as 类).成员`、调用参数个数、`res://` 路径、每路新增的行是否都还在（除上面有意取舍的几行）。

## 拿不准 / 统一测试时要看
- 掉帧减负（G8）把树低模缩到约 46 m（v2.13 是 70 m）：近处换 impostor 会不会太近，要看截图 / 帧数再定 0.76 还是改成按绝对距离。
- 岩浆地形的裂纹每像素多 9 格 Voronoi（只在 20 秒效果期间）：规格要求“岩浆 + 像素世界”跑分不低于无效果的 90%，统一跑分时看。
- 联机测试的 Python 参考端还是 2.13：`CONTENT`（race 的 `main._lan_py` 运行时替换）、`CAR_TOP_KMH` 没有 4 辆新车（不认识的车按 400 km/h，偏松，不会误报）、没有新道具 / 新效果。等 UE 定稿的 `tools/net/` 整个拷过来后复核。
- 载图变重：obstacles.json（红枫 1.6 MB）+ trees.bin + height5 + 散布在每次 load_map 解析，联机等加载的超时、autotest 720 s / racetest 600 s / cartest 400 s（11 辆）/ itemtest / chaostest 的时限可能吃紧。
- `--cartest` 的“0-100 BOREAS 最快、AGUNTA 最慢”：按 `accel_at` 离线估算 11 辆仍成立，但 TYPHON 只慢 BOREAS 约 0.08 s。
- ui 笔记：检查点横幅（y 252）和逆行横幅会叠；OGRE 镜头抬高的系数待截图。gfx 笔记：Metal 上 A2C / 清漆 / 散布着色器、A12 采样器槽都还没验证。
- `chaos_world` 给每个车型预热 3 个路人车外观，车型 7 → 11；大换车预载全部车模，手机内存要量。
- items 笔记里“规格没写清、移动版的选择”那一段要和 items-ue / Python 对齐。

## 下一轮（等通知）
- `v214-mobmaps`（两张新图，从 77f0159 拉出）：它那边还没提交；本分支之后又改了 `mats.gd` 的 TERRAIN / VCOL_FLAT（岩浆），它要是也改这两个着色器，合的时候两边都留。
- UE 定稿的 `tools/net/`（两份 Python、协议文档、checkpoints.json、items / chaos 的 json）整个拷过来逐字节对齐，再推 `v214-int` 跑全套 CI。本分支各提交都带 `[skip ci]`，推的时候分支头要是不带它的提交。
