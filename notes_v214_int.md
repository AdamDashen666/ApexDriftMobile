# v2.14 int-godot 交接笔记（移动版集成分支 v214-int）

分支 `v214-int`（worktree `.wt/int`，从 main b8e7051 拉出），已推到 origin 跑全套 CI（第五轮，见文末）；本机不编译，验证都在 CI。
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
| 8279542 | v214-items（8ce77d9：2330d11、8ce77d9 两个新提交） | 无 |
| 0d6f388 | 拷 UE 定稿的 tools/net、SPEC_v2.14，重新生成道具 / 随机效果表 | — |
| d4af6b4、bd63405、8b00aec、7ac05cc | 第四轮 CI 的修正、联机测试加两项、CI 并行（见文末） | — |
| 040380b、aa50415、4745635 | 第五轮：镜头防穿、岩浆远处裂纹、横幅错开、OGRE 追车（见文末） | — |
| 0414c8c | v214-mobmaps（f306793：五张图按 UE scenery 重导；0ba6665：障碍模型 / 雪墙 / 山环的代码） | 无（mats.gd 自动合并） |
| 98edd33 | v214-cars（a102d54、e74379d：BOREAS 漆面减面，OGRE / TYPHON 车尾收进共用碰撞体，OGRE 车高 2.443） | 无 |
| 91c6da9 | v214-mobmaps（1d80070：星汐湾按 UE city 收尾 cdc5e10 重导，obstacles.json 和 UE 主工程逐字节一致） | 无（world.gd 自动合并） |
| 5d438b8 | v214-perf（4824236：HUD 形状走 canvas_batch 的 `cb.*`、手机夜里泛光 2–4 → 1–2 级、--perfbench、A/B 加长、iOS 时限 100 分钟；见 notes_v214_perf.md） | 无（main.gd 自动合并） |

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
- 岩浆地形的裂纹每像素多 9 格 Voronoi（只在 20 秒效果期间）：规格要求“岩浆 + 像素世界”跑分不低于无效果的 90%，现在的跑分（--bench / --gfxbench）不开效果，没量到。
- 新图的自动一圈（R≈26 m 发夹，规格14 §5 要专门测）、静置 / 3 秒加速 / 撞墙那几项、racetest 的数据检查（发车格在门 0 后等）是新图第一次跑；PhysicsTests 的贴墙只跑三张老图（mobmaps 定的）。
- `--cartest` 的“0-100 BOREAS 最快、AGUNTA 最慢”：按 `accel_at` 离线估算 11 辆仍成立，但 TYPHON 只慢 BOREAS 约 0.08 s。
- gfx 笔记：Metal 上 A2C / 清漆 / 散布着色器、A12 采样器槽都还没验证。mobmaps 笔记：FACADE / REFL 的 POSITION、地形 NaN 顶点、Jolt 高度场把 NaN 当洞都要看 CI。
- `chaos_world` 给每个车型预热 3 个路人车外观，车型 7 → 11；大换车预载全部车模，手机内存要量。
- items 笔记里“规格没写清、移动版的选择”那一段要和 items-ue / Python 对齐。
- 最后整理文档时并进 important.md（mobmaps 要求）：`GameData.MAPS` 的顺序 = UE `ApexMapRegistry`，新图只能加在最后（存档按下标存，联机 ROOM 的 weather 是序号）。

## 第四轮：拷 UE 定稿的 tools/net、推 CI（到可以发布）
- 合并 `v214-items` 的 2330d11、8ce77d9（8279542）。拷过来的文件和来源逐字节一致（0d6f388）：`apex_lan_peer.py`、`apex_host_watch.py` 取 UE `v214-items` a910023（含恶作剧竞态）；`LAN_PROTOCOL.md`、`CHAOS_EFFECTS.md`、`items.json`、`chaos_effects.json` 取 UE `v214-int`（已含 a367d1d）；`tools/net/checkpoints.json` 和 `game/assets/data/checkpoints.json` 都换成 UE 主工程 `Content/Data/checkpoints.json`；另加 `tools/SPEC_v2.14.md`；`gen_item_table.py` / `gen_chaos_table.py` 重新生成两张表（表头同 UE）。UE 那份 `CHAOS_EFFECTS.md` 在 UE 工作区里是 CRLF，仓库里的 blob 和这边一样。
- CI 改动：桌面 / 联机 / 正常启动 / 截图在导入成功后，前面的测试没过也接着跑；iOS / 安卓 / Mac 不再 `needs: preview`，和测试并行（一轮省一个多小时，测试没过整轮照样红）。
- 联机测试新增两项（Python v2.14 当房主、双方开 v2.14 新车 OGRE / SPERBER，Python 开 TYPHON / TSUBAME）：`v214_items_client`（17 个能停着用的新道具，账本全过；子弹头 / 滑索 / 鱼叉会把车带走，在 --itemtest 里测）、`v214_chaos_client`（10 个新效果）。
- 测试 / 代码修正（d4af6b4、7ac05cc）：
  - autotest：后面的操控 / 坡道 / 游乐场 / 撞箱墙先载训练场（地图表里训练场后面多了两张新图）；反作弊加速的伪造记录带着地位；按名次抽道具的期望值按 Python v2.14 的 roll_item。
  - racetest：进度单元测试的起点同 `_fresh`；碰撞体的墙（护栏碰撞带）和虚拟护墙一样把这一步朝墙的速度去掉（× 1.08），不再被磨到 0 km/h（`car.gd _contacts`）。
  - tp_fwd / 瞬移“不跨门 0”按进度换成的位置算期望：§1.5 的分母 0.05 托底，两门数据最后一段很长，段尾进度最多 R_k + 0.95 × seg_k（UE race 测试同样按 0.95）。
  - 岩浆褪完雾的颜色回到平时（`lava_view(0)` 原来把雾色留成岩浆色），还原检查等 fade_s；红灯的“不能给油”按被抓那一刻量；牛群测试挑走在路上的那头（同 UE）。
  - 子弹头：路附近沿本车样条切线 + 横向往中线收（同 UE 8b570e8，弯里不再切 7 m）；bit5 多给 0.25 秒、到期时灭（最后一帧不再比子弹头先灭）。
  - 碰撞池加开关（`ObstaclePool.set_enabled`）：自动一圈、贴墙过弯测试时关掉（只测走线 / 撞墙结算）；racetest 新增“障碍压在路面上”的数据检查，只出 CI warning。
  - 联机：v2.14 的 Python 不给 `--track-len` 时按房间地图查进度和成绩，测试里本机提前冲线的：Python 房主加 `--track-len=-1`（同 v2.13 不查）、Python 客户端加 `--no-host-finish-check`；host 测试的强制道具改成按槽（`Items.force_for`，`draw_item` 多传槽号）；chaos_host 的乾坤大挪移在“收到 → 生效”这段里找房主的位置，道具雨看 `Net.rain_gave`。
  - 房主核对地上道具：p 离车 max(15, back + 5) 米（牛群往后 25 米放；三端一条：UE `HostCheckItemEvent` 4e077eb、Python 房主、`LAN_PROTOCOL.md`）。客户端查房主（`HostWatch`）不核对道具位置。
  - 训练场散布：平台边上按 5 m 格子插值会放进平台，生成时按实际位置再挡一次（GFXTEST 的“平台上 7”）。
- 跟 UE 合并测试第四轮（UE v214-int bfc1ce4，188b002）：`apex_lan_peer.py`、`apex_host_watch.py`、`LAN_PROTOCOL.md` 再拷一遍（md5 和 bfc1ce4 一致；含 cptest 终点门档 K = 2、牛群核对距离）；子弹头的“路附近”按 UE `ApexCp::NearRoad`（12 m，两个车轮压路面 20 m），路外瞄进度换算的样条位置。另两条移动版不用改：测试机器人卡住时移动版是回发车格（自动漂移），没有“放回最近样条点”；移动版没有自动曝光（固定 `tonemap_exposure`），岩浆期间不会被提亮。
- 要 UE 那一路改的（数据，移动版不单独改；UE 修完由导出那一路重出、这边合进来）：
  - （第五轮已由 0414c8c 合进富士 / 红枫 / 黑潮 / 训练场 / 银岭峠的重导，下面是当时的清单；星汐湾还是旧数据）障碍 / 道具数据压在路上（racetest 的 `[OBST] 数据问题` warning，离线核对同一结论）：富士樱湖红桥上 4 个 `SM_BridgePier`（props 和 obstacles.json 的 box 28–31）立在桥面上，6 m 高、横跨整个路面（s≈1641 / 1665，像是重新落地时落到了桥面上，应在桥下），车会撞停；黑潮最急的发夹弯（s≈2557）两只集装箱（box 8、9）压在左半边路面上，高出路面 1.1 m；银岭峠 s≈5124 / 5243 两根柱子（cyl 4、10，r 1.5）伸进路面左侧 4.8–7.8 m；星汐湾 45 个：r 1.6 的柱子（如 cyl 5，s≈1568，横向 +7.3…+10.5；离线按同一套算还有 cyl 13 在 s≈1701 的右车道里）和一排 r 0.14 的细杆（离中线 5.7–8.2 m，街道比 8.95 m 宽的话没事）。
  - UE 第四轮的结论：富士桥墩 UE 已从碰撞池拿掉、摆放要 scenery 重搭；星汐湾沉管隧道口码头岸壁 `SM_Hoshi_Quay` 横穿下沉路面（约 s 5137，UE 跑分机器人卡住），要在隧道口断开、重导出。这两张图等 UE 修完重出，移动版现在的数据还是旧的（富士桥上的桥墩在移动版仍有碰撞）。
- CI 记录（run 号 / 提交 / 结果）：47175172079 / 0d6f388 逻辑测试挂了 → 取消；47183222777 / d4af6b4 逻辑、桌面、启动全过，联机 6 项挂（v2.14 Python 查成绩等）→ 取消拿日志；47185026902 / 8b00aec iOS、安卓、Mac、mac_test 全过，联机 8 项挂、警车偶发；47226277315 / 7ac05cc **全绿**（autotest、racetest、chaostest 111/111、itemtest 51/51、guardtest 6 项、cartest、desktest、联机 17 项、中转 wss、正常启动、截图、GFXTEST、iOS（导出 / 120 Hz / IPA / Metal 截图 / gfxshots / gfxbench / A-B 跑分）、安卓（签名 / pck 截图 / 模拟器）、Mac dmg、mac_test）；47235476808 / 188b002（跟 UE bfc1ce4）**全绿**（同上各项；联机 v214_items_client 17 个新道具含牛群、Python 房主按 max(15, back + 5) 核对通过）。截图那一步里的 `--lanshots`、`--chaosshots` 只出图、不算数（按真实时间跑，倒计时 / 名次这类时序项会挂，以前就这样）。
- 截图 / 跑分里看到的（Metal 是 macOS 构建机上的虚拟显卡，软件 Vulkan 是 CI 的 lavapipe）：
  - 岩浆（chaos_lava_floor）：路外地面变成暗壳 + 橙色 Voronoi 裂纹、草和地表散布都藏了，路面不变；远处裂纹格子显得规整（第五轮改了）。其余 v2.14 效果截图正常；环绕镜头（orbit_cam）会转进樱花树冠里（第五轮见文末）。
  - 新图：银岭峠路边雪墙是大块没纹理的白面，远景山像一圈贴片、下沿和远处雾里的浅色树影能看出边；星汐湾夜景、楼、霓虹正常，路中间偶尔有路灯杆入镜（见上面的细杆）。黑潮港口远处那排灰白长方体是 `obs_vis` 给“没对上画面”的障碍补画的方块。树的近 / 远交界在这些截图里没看到明显接缝。
  - 界面：手机 / Mac 两套 uishots 和 Metal 的菜单、暂停、设置、操作说明、制作人员、结算都正常；6 张图、11 辆车都在。uishots 的 ui_result_attack 上有“本次成绩不计入纪录：车速异常”（截图流程里摆车触发的，不是界面问题）。
  - 跑分（Metal 虚拟显卡，A/B 同一台机器）：v2.14 比 v2.13 每帧慢约 15–30%（富士 6.3–7.3 → 8.3–8.6 ms，红枫 6.7–8.2 → 8.6–8.9，黑潮 5.9–6.1 → 7.0，训练场 6.2–6.5 → 7.2），两张新图 7.0 / 9.0 ms。`timeout waiting for fence` 在 v2.13 的基线里也有（虚拟显卡），不是这次的问题。
  - 安卓模拟器（SwiftShader）：能进主菜单、返回键有反应，进主菜单要约 95 秒，`1_menu.png` 截的那一刻还没画出来（黑屏），smoke test 照样过。

## 第五轮：镜头防穿、岩浆远处裂纹、横幅错开、OGRE 镜头；合 v214-mobmaps 重导的五张图
- 镜头防穿（规格14 §8 第 9 条，UE f1153d9 → 6d43ef9）在 `chaos214.gd`：`_orbit_frame` 半径按角度收到机位离样条中线 ≤ 8.95 m（最小 4 m，车在路外 |lat| > 8.95 时 4 m），
  收小立即、放大按 0.3 秒平滑（生效第一帧直接取目标）；`_cam_cast` 从车顶上方 1.2 m 向机位做 0.3 m 球形 `cast_motion`（碰撞层 1 = 地图 + 碰撞池，车不在这层），
  碰到放在碰撞点前 0.5 m、离起点 ≥ 2.5 m。`_tv_cut` 每次切机位从中线点（同高）向机位探测；隧道 / 雪棚（checkpoints 干区）里机位高度按路面 + height（原来往下打射线会落到山顶上）。
  转播机位在车前约 70 m，碰撞池（车 60 m 内）里没有那里的树干 / 杆子，扫不到——规格认可。
- 树冠没有碰撞（碰撞池只有树干圆柱），规格靠“留在路面上空”躲。离线量过（trees.bin 每棵树的位置 / 朝向 / 缩放 × flora 模型里非 Bark 的叶子顶点，按最近样条点算横向）：机位高度（路面 + 3 m）处
  树冠离中线最近 富士 5.2 m、红枫 5.6 m；进到 8.95 m 以内的树 富士 248 棵（约 1.7 km / 4.05 km 路段）、红枫 355 棵（约 2.9 km / 4.34 km），黑潮 / 银岭峠 / 训练场没有。
  所以 8.95 m 的上限在这两张图上仍会扫到树叶；要彻底躲开得按树的数据查树冠（每种树叶子的包围椭球 × 实例缩放 / 朝向，附近十几棵），规格待定。
- 岩浆（mats.gd TERRAIN / ICE）：Voronoi 坐标加两层低频值噪声扰动（`lava_uv`），80–320 m 外裂纹亮度淡到 35%；只在 lava > 0 的分支里。
- 横幅（race_hud.gd）：“方向错误”亮着时检查点 / 出界横幅整排挪到 y 328（逆行框 226–290 下面），几条同时出现依次 +50。
- OGRE 追车（cam.gd）：按 car.info height 抬高拉远，距离 +0.6 ×、高度 +1.4 ×、看的点 +0.4 ×（车高 − 1.25 m；notes_v214_cars.md 的建议值，OGRE 2.443 m 时动态追车机位约 3.45 m，UE 约 3.4 m）。
  标准：前方 20 m 的路面露出车顶皮划艇上沿。原来按 UE 弹簧臂换算的 +0.64 × 在 uishots 里车顶货物顶到地平线、近追车机位比车顶还低。uishots 的 ui_hud_ogre / _close / ui_menu_ogre / _back 看。
- Mac（--desktop）那遍 uishots 不是卡住，是慢：1280×800 桌面画质在软件 Vulkan 上约 2 秒一帧，到结算已 630 秒，OGRE 段要再 250 秒（`_cap` 打了 t=秒）。
  OGRE 段挪到最后、只在手机那遍跑；uishots / chaosshots 时限 900 秒。
- 合 v214-mobmaps（0414c8c）：五张图重导，map.json 的 obs_vis 全 0（world.gd 载图时打印 `[MAP] <图> obs_vis 补画`）。racetest `[OBST]` 改按 §8 第 8 条行车包络
  （离中线 8.95 m、路面上 0.2–4.5 m）：run 47256499365 里五张图只剩黑潮两座龙门架 4 条腿（s 93 / 2117，离中线 8.7 m，有意留），星汐湾旧数据 54；
  星汐湾按 city 收尾重导（91c6da9）后离线算 0，obs_vis 0（8727 圆柱 + 2478 长方体全对上）。
- 测试：chaostest 的 orbit_cam 加“车靠左 4 m 转一圈：目标 / 实际机位 ≤ 8.95 m、半径最小 4.95；靠左 8 m 收到 4 m；路外 4 m”，tv_cam 加“中线点 → 机位不被挡”（只查地图本身）。
  测试里停车要拉手刹：按住刹车停住后会挂倒挡往后开（040380b 那轮就是这样车跑了位置）。截图那一遍（--chaosshots）最后出 cam_*.jpg：富士环绕 58° / 90°、银岭峠隧道 s 4260 / 雪棚 s 4480 的环绕和转播；
  截图时 Engine.time_scale = 0 并把环绕角度摆准（软件渲染一帧零点几秒，不停的话截下来又多转几十度）；同时把本机裁判的 `_paused` 设成真，
  否则 2 秒后判“游戏速度被修改”、截图上冒提示。星汐湾另有定点截图 spot5_*.jpg（海滨大道 s 300、霓虹 1000、斜拉桥 4285、人工岛 4850、隧道口 4935）。
- CI：47245970927 / 040380b 只有 chaostest orbit_cam 没过（上面的倒车）；47256499365 / 4745635 **全绿**（autotest、racetest、chaostest 111/111、itemtest 51/51、guardtest 6、cartest、desktest、
  联机 17 项、启动、截图、GFXTEST、iOS / 安卓 / Mac / mac_test），orbit_cam：目标机位最远 8.95 m、实际 8.99 m、半径最小 4.95 / 4.00；Metal 和软件 Vulkan 的 obs_vis 六张图都是 0。
  47269195891 / 8f702b9（合了 v214-cars、星汐湾重导）**全绿**；[OBST] 星汐湾 0、黑潮 4（龙门架腿）、其余 0；OGRE 追车两张里前方约 18 m 起的路面露在车顶货物上面（达标）；
  富士 58° / 90° 环绕（车停在 s 75 路中线）没进树冠。47279738640 / 8fddba9 只有 chaostest 的 police 没过：警车逮住后“2 秒闪完结束效果”
  靠 `_pol_flash > 0` 判，但 `_police_frame`（渲染帧）闪完会把 `_pol_flash` 清零，渲染帧先跑到时效果就一直到 20 秒才完（第四轮偶发的就是它）；
  chaos_world.gd 另记 `_pol_end` 修掉。星汐湾定点截图（Metal）：拉索灰色钢 + 小灯珠、洞口名牌、店面 / 霓虹、人工岛都在。
  47289831301 / 0479b0d **全绿**（police 2.0 秒后结束）。之后合 v214-perf 4824236（5d438b8）：以后 HUD 里画形状用 `cb.*`，直接画文字 / 贴图前 `cb.flush()`；
  notes_v214_perf.md 原样留着（合 main 时由协调并进 agent.md；perf 已改 agent.md 第 48 行）。
  47345819547 / 9e43eee（合了 v214-perf 后）**全绿**：五个任务都过，chaostest 111/111、itemtest 51/51、联机 17 项、[OBST] 星汐湾 0；
  包体 APK 187,462,338 B（178.8 MiB）、IPA 134,207,568 B（128.0 MiB）、dmg 166,130,517 B（158.4 MiB）。之后合 565dbee（只改 perf 笔记）没再跑 CI。
- 还没解决：树冠没有碰撞，富士 / 红枫有路段树冠在机位高度伸进 8.95 m 以内（见上），环绕镜头转到那边仍可能扫到树叶，规格待定；
  雪棚的转播机位可能隔着柱子看车（规格认可）；新图地表散布的草离中线最近 12.2 / 10.6 m（perf 笔记，协调定先不管）。
