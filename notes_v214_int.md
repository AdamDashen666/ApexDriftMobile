# v2.14 int-godot 交接笔记（移动版集成分支 v214-int）

分支 `v214-int`（worktree `.wt/int`，从 main b8e7051 拉出），只在本地提交，没推、没跑 CI，本机不编译（全部验证留到统一 CI）。
各路笔记 `notes_v214_{race,assets,gfx,cars,ui,items,mobmaps}.md` 原样保留；agent.md / important.md 用 main 的（没改）。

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
| c82014b | v214-mobmaps（5669fb6，两张新图） | mats.gd 的 TERRAIN |
| baced86、387e239 | 冰湖也变岩浆；新图的测试 / CI 时限（见下） | — |

## 冲突怎么解的
- `ui.gd`：整个取 v214-ui 的。race 对旧 ui.gd 的改动已由 ui 搬进去：`RaceHud.draw` / `minimap_gates` 按类名动态找（`Ui.race_hud()`），小地图缩放叫 `_mm_zoom`；`RaceHud.HELP_LINE` 不用（操作说明“比赛规则”页有完整一段）。
- `main.gd`：`_ready` 两处测试参数并起来：`--uishots=`、`--racetest`，另把 gfx 的 `--gfxshots=` / `--gfxbench` 加进 test_mode（同 `--shots=` / `--bench`），`--gfxshots=` 加进 `Referee.ratio_on = false` 那行（GfxTest.shots 自己也设）。文件末尾 assets 的 `_shots_offroad` 和 ui 的 `_uishots` 都留。
- `score.gd`：计圈 / 逆行用 race 的（`_lap_complete`、`RaceGates.WRONG_KMH` = 18）；ui 改的最快圈文案 `BEST LAP! 刷新最快圈速` 挪进 `_lap_complete`（race 把那段代码搬进了这个函数，冲突块里取 race 的会丢掉它）。
- `mats.gd` 的 `TERRAIN`（mobmaps）：两边都留——mobmaps 的 `detail_k`、地形洞（`hs()`、洞点顶点写 NaN）和岩浆（`global uniform lava`、`lava_h2` / `lava_edge`、片元里的岩浆段）。

## 自动合并、逐处核对过的
- `reset_car` = race 的；`_tick_net` = race 的 + ui 的 `ui.hud_notice(nt)` 一行（冲线进度 `score.route_len`、赛道长 `route_m()` / `route_min()`）。`load_map`、`_physics_process`、`_autotest` 各路的改动都在。
- `referee.gd`：race 的 `tick` / 竞速检查 + ui 的 `record_ok(key, v, meta)` 新键上下限、`NOTE_MS` 6000（整个取 race 的会丢掉 record_ok 的第三个参数，save.gd 调用会编不过）。
- `world.gd`：以 assets 为底（地形 / 树 / 碰撞 / 加载）；race 的 3 行 `set_meta("road")` 在 `_collision`；gfx 的 `_env_look` / `_post` / `lod_trim` / `_process`（雾顶跟随）/ 散布在后面；`lod_k` 由 gfx 定义、assets 的 `_lod_k()` 读它；mobmaps 的新图加载、地形洞、降雪（`follow()` 里跟）、`_post` 的“夜里才泛光”都在。
- `mats.gd`：assets 的路面 / 地面 / 天空 + gfx 的车漆清漆 / 树叶 A2C / 散布着色器 + mobmaps 的新材质都在。`chaos.gd`：race + items 的改动 + gfx 的 `w.adjust_base()` 一行。
- items：`car.gd` 的道具状态和 ui 的手动挡（`thr_eff` 乘 `_manual_k()`）、`puppet.gd` 的 `it_wheels` 和 ui 的 `net_ghost` 都在；新道具名 / 说明从 ItemTable 取，界面直接显示；大换车按 `GameData.cars`（11 辆）。
- `cars.json`、`CREDITS.txt` 和 v214-cars 一字不差（11 辆，带 off_grip / off_drag）；CREDITS 另有 mobmaps 加的国土地理院标高瓦片和招牌字体。
- `build.yml`：race 的 `--racetest`、ui 的两遍 `--uishots`、gfx 的 Graphics A/B（软件 Vulkan）+ Metal gfxshots / gfxbench、assets 的 A/B 跑分都在；YAML 能解析。

## 合并后衔接修正
1. `race_test.gd` 的 `(m.ui as Ui).mm_zoom` → `_mm_zoom`：静态类型访问，不改 `--check-only` 就编不过（整轮 CI 卡在导入）。
2. `gfx_test._ground`：assets 的 map.glb 已经没有 `Terrain_*` 网格，临时地形碰撞建不出来，原来只打第 16 层射线 → 处处 NAN，`--gfxshots` 四张图都找不到远景 / 路外草地机位（FAIL）。改成先用 `world.terrain_height`，不在网格里才打射线。
3. A/B 跑分：基线从 `origin/main` 改成固定 v2.13 提交 `4a224d6`（已在 origin；game/ 和 e8b0abc 相同），`v214-*` 和 main 上都跑（只在 iOS 任务里，`[ipa]` / 手动触发）。v2.14 发布后改基线或删掉这一步。
4. 注释：树低模距离现在是 assets 的 60 m 默认 × G8 的 lod_k 0.76 ≈ 46 m（原注释写 v2.13 的 92 → 70 m）；World 现在有 gfx 的 `_process`。
5. 界面里写死的“25 种”道具（操作说明、联机房间两处）改成 45 种。UE 文案定了再对一遍。
6. 新图的测试时限（387e239）：autotest 的“自动一圈”最多等 max(200 秒, 赛道长 / 25 m/s)（老图 57–90 秒，银岭峠放宽到约 261 秒）。autotest / racetest 进程的 720 / 600 秒不用改（assets 那轮 CI 整个 autotest 41 秒）。
   `--shots` 在软件 Vulkan 上约 0.6 秒一帧，assets 那轮（run 47110743046）四张老图 + 离路截图就跑满 600 秒、停在 train_390；六张图约 20 分钟。preview 截图和安卓 APK 里 pck 的截图（要跑到 ui_pause 才算过，不放宽必挂）改 1800 秒；iOS / mac_test 的 Metal 截图 420 → 900、跑分 200 → 300。各任务总时限够（preview 110 / iOS 70 / android 75 / mac_test 40 分钟）。

## 地板是岩浆的画面（items 交代的，68ddd1e、b1ab0a3、baced86）
- 全局着色器参数 `lava`（0–1，`Chaos214B.lava_view` 按 fade_s 过渡设）统一由 `Mats.ensure_globals()` 注册：静态标记、进程里只 `global_shader_parameter_add` 一次，`Mats._shader` 编含 `global uniform` 的着色器前先调；`Chaos214B.ensure_globals()` 改成转调它。原来的 `global_shader_parameter_get_list()` 在真渲染器（Metal / Vulkan）上只有编辑器里能用（Godot 源码里非编辑器直接 ERR 返回空），正式版和 CI 的截图 / Metal 那几步每次启动报一行错；两处各自 add 还会报重复（dummy 和真渲染器的 add 遇到重名都 ERR）。运行时引擎不校验着色器里的全局参数是否存在（只在编辑器里校验）；无窗口（dummy）下 add 只记个名字、set 是空操作。
- `TERRAIN`：lava > 0 时越野地面变暗色冷却壳 + Voronoi 裂纹自发光（约 3.6 m 一块、慢慢明暗起伏），只在效果期间算，不多采样、不加采样器；远处按像素宽度加宽裂纹不闪。`ICE`（银岭峠冰湖，碰撞上是越野）同一套。`VCOL_FLAT`（远景环 Far_）：同样的暗壳 + 按裂纹平均亮度的均匀暗红光（车在区域边上时接得上；Far_ 查过没有水面颜色）。
- `GRASS`（路边草）、`SCATTER_GRASS` / `SCATTER`（地表散布的草、花、碎石）：顶点按 1 − lava 缩到 0，岩浆时整个看不见（不动节点可见性）。
- 不变色：路面、路肩（Road_ 网格里的 X_Shoulder，碰撞上算路面）、新图的街道 / 铺砖 / 港区（也是 Road_）、游乐场平台、Solid_（规格14 §1.8 都是路面），水，树和路边灌木。
- 用 glslangValidator 套 GLSL 450 外壳查过 mats.gd 全部 24 个 spatial 着色器（含 mobmaps 的新材质）和其余脚本里的着色器常量的语法；Godot 里的编译、Metal（A12 采样器槽）、画面效果都要统一测试看（`--chaostest` 的 lava_floor 只查玩法和 `_lv_k`）。

## 新图的地形洞（mobmaps）和“读不到高度就跳过”
- 隧道 / 地堑口的格点在 `hdata` 里是 NaN，`terrain_height` 插到它就返回 NaN。查过所有用的地方都先判：`race_area.gd`（掉落：`is_finite(th)` 才比）、`cam.gd`（镜头抬高：车脚下或机位读不到都不抬）、`race_test.gd`（`is_finite`）、`main._shots_offroad`（`is_nan`）、`gfx_test._ground`（`is_nan` 后退回射线）、`scatter.gd`（采样点 NaN 不放、插出来 NaN 不放）。
- 离线按游戏里同一套数据核对过（scratchpad 的 Python，不是测试）：两张新图样条上低于地形 5 m 以上的点（银岭峠 88、星汐湾 173）全在 `dry` 里，不会被判掉落；星汐湾海底隧道低于海面的 223 个点全在 `dry` 里；样条全在比赛区域里（离区域边最近 290 m 以上），都高于 `floor_z`。
- `game/assets/data/checkpoints.json`（mobmaps 从 UE `Content/Data` 拷的，含两张新图）和 UE 主工程现在的 `Tools/net/checkpoints.json` 不一样；拷 UE 定稿的 `tools/net/` 时这两份要对成一样（规格14 §0）。

## 本机做过的静态检查（没有 Godot）
冲突标记、重复的 func / var / signal / class_name、各脚本对 main / ui / world / 各类成员的引用、`(x as 类).成员`、调用参数个数、`res://` 路径、每路新增的行是否都还在（除上面有意取舍的几行）、着色器语法。

## 拿不准 / 统一测试时要看
- 掉帧减负（G8）把树低模缩到约 46 m（v2.13 是 70 m）：近处换 impostor 会不会太近，要看截图 / 帧数再定 0.76 还是改成按绝对距离。
- 岩浆地形的裂纹每像素多 9 格 Voronoi（只在 20 秒效果期间）：规格要求“岩浆 + 像素世界”跑分不低于无效果的 90%，统一跑分时看。
- 新图的自动一圈（R≈26 m 发夹，规格14 §5 要专门测）、静置 / 3 秒加速 / 撞墙那几项、racetest 的数据检查（发车格在门 0 后等）是新图第一次跑；PhysicsTests 的贴墙只跑三张老图（mobmaps 定的）。
- 联机测试的 Python 参考端还是 2.13：`CONTENT`（race 的 `main._lan_py` 运行时替换）、`CAR_TOP_KMH` 没有 4 辆新车（不认识的车按 400 km/h，偏松，不会误报）、没有新道具 / 新效果、不认识两张新图。等 UE 定稿的 `tools/net/` 整个拷过来后复核。
- `--cartest` 的“0-100 BOREAS 最快、AGUNTA 最慢”：按 `accel_at` 离线估算 11 辆仍成立，但 TYPHON 只慢 BOREAS 约 0.08 s。
- ui 笔记：检查点横幅（y 252）和逆行横幅会叠；OGRE 镜头抬高的系数待截图。gfx 笔记：Metal 上 A2C / 清漆 / 散布着色器、A12 采样器槽都还没验证。mobmaps 笔记：FACADE / REFL 的 POSITION、地形 NaN 顶点、Jolt 高度场把 NaN 当洞都要看 CI。
- `chaos_world` 给每个车型预热 3 个路人车外观，车型 7 → 11；大换车预载全部车模，手机内存要量。
- items 笔记里“规格没写清、移动版的选择”那一段要和 items-ue / Python 对齐。
- 最后整理文档时并进 important.md（mobmaps 要求）：`GameData.MAPS` 的顺序 = UE `ApexMapRegistry`，新图只能加在最后（存档按下标存，联机 ROOM 的 weather 是序号）。

## 下一轮（等通知）
- UE 定稿的 `tools/net/`（两份 Python、协议文档、checkpoints.json、items / chaos 的 json）整个拷过来逐字节对齐，再推 `v214-int` 跑全套 CI。本分支各提交都带 `[skip ci]`，推的时候分支头要是不带它的提交。
