# APEX DRIFT 移动版 交接

## 目标
- 把 Windows 版 APEX DRIFT（UE 工程 `C:/Users/Admin/.gemini/antigravity/scratch/ApexDrift`）做成移动版：120fps、不锁帧。iOS 出未签名 IPA（用户自签），安卓出已签名、可直接装的 APK，Mac 出 dmg（Mac 版 = 本工程的桌面模式，iOS 同款画质）。
- Godot 4.7.2，公开 GitHub 仓库；出包和发布前的整套测试在 CI，2026-12-05 起本机也能跑 Godot（导入、逻辑测试、截图，见 important.md）。用户的长期规矩和踩过的坑在 `important.md`。

## 当前状态（2026-12-05）
- **v2.16 做好待发布（和 Windows 21601 一起发）**：专业 / 拟真漂移和过弯重调（UE `Tools/SPEC_v2.16.md`；`car.gd` 漂移态按侧滑角横搓速度、手刹 7，`_sim_slide` 向心力饱和 + 横搓 6.5·sin²ψ，拟真抓地只改画出来的前轮角），训练场转弯测试 `main.gd` 的 `_turn_tests`，内容版本 2.16。代码 ec5b867（v216 快进进 main 并推送），本机整套 16 项全过（`out/local/tests_20261205_122013`）。**发布用的包 = main 手动触发的 CI 47548993535（build 96）**，5 个 job 全过（安卓 / iOS / Mac dmg + dmg 测试、Linux AUTOTEST fails=0），下载到 `out/47548993535/`；包体同 v2.15（APK 180.4 MiB、IPA 129.6 MiB、dmg 160.2 MiB、pck 150.2 MiB），dmg 本地副本 `…\ApexDrift_Packaged\Mac\ApexDrift-mac-v2.16-lite.dmg`。
- v2.15 已发布（2026-12-05，和 Windows 21501 同时）：build 95（CI 47518973343，代码 2113200），native 仍是 4.7.2-1，老版本在 App 里用更新包升级（iOS 也不用重装）。包体 APK 180.4 MiB、IPA 129.6 MiB、dmg 160.2 MiB，更新包 pck 每个平台 150.2 MiB。
- v2.14（2026-12-04，和 Windows 21401 同时）：内容和 Windows v2.14 一致（`Net.CONTENT` / `game/build.json` content "2.14"）：新图银岭峠 GinreiPass、星汐湾 HoshishioBay，新车 TSUBAME / TYPHON / SPERBER / OGRE（共 11 辆），道具 45、随机效果 100，去掉空气墙（改按检查点），画质 G 系列（调色 AgX）和性能。规格 `tools/SPEC_v2.14.md`（代码注释“规格14 §n”）。project.godot / 导出预设没改，native 仍是 4.7.2-1。
- v2.14 的 main aaaf4ca（代码同 9e43eee）：CI 47345819547 全部 job 通过（autotest、racetest、chaostest 111/111、itemtest 51/51、guardtest 6、cartest、desktest、联机 17 项、启动、截图、iOS / 安卓 / Mac / mac_test）。包体 APK 178.8 MiB、IPA 128.0 MiB、dmg 158.4 MiB。
- 线上：build 95（main 手动触发的 run 47518973343，代码 2113200，产物在 `out/47518973343/`），安卓 / iOS / Mac 三个平台；Mac dmg 本地副本 `C:\Users\Admin\.gemini\antigravity\scratch\ApexDrift_Packaged\Mac\ApexDrift-mac-v2.15-lite.dmg`。v2.14 是 build 85，v2.13 是 build 54。
- 发布在 UE 工程那台电脑上做（用户当次明确说发才发）：`python Tools/update/publish_update.py godot <mac|ios|android> <产物的 update-<平台> 目录> [--full <dmg 或 apk>]`（见 UE `Tools/update/README.md`）。内容版本不同不能和 Windows 版联机，两端要同时发布。
- 性能（规格第 45 行：同一次 CI 里和 v2.13 交替跑，老图帧数 ≥ v2.13 的 90%、新图不慢于老图平均）：手机模式（两次合起来）富士 90.6%、红枫 93.4%、黑潮 99.5%、训练场 93.8%，银岭峠比老图快，星汐湾比老图平均慢约 2.5%（压线、在 CI 误差内，定了不再为它降画面）；Mac 桌面模式（CI 47345702800）富士 93.2%、红枫 96.5%、黑潮 102.8%、训练场 95.4%，两张新图比老图快 8–9%。CI 的帧数不代表 iPhone。
- 每帧 draws / 三角形（手机模式，CI 47292594181，15 秒自动漂移 + 运镜的平均）：富士 175 / 16.9 万、红枫 199 / 22.2 万、黑潮 178 / 15.4 万、训练场 201 / 16.7 万、银岭峠 188 / 22.0 万、星汐湾 197 / 21.4 万（v2.13 老四张依次 169 / 15.2 万、238 / 19.2 万、169 / 12.7 万、210 / 15.8 万）。内存：老图静态多 46–62 MB、显存多 8–20 MB，连载全部图的静态峰值 353.5 MB（v2.13 250.6）。
- v214-* 分支都已并进 main 并删掉。那段时间的 CI 产物下载在 v2.15 发布后已删（C 盘紧）。各路交接笔记已删，细节（数据格式、逐项跑分和内存、各端约定）用 `git show aaaf4ca:notes_v214_<int|perf|assets|mobmaps|race|items|ui|gfx|cars>.md` 查。

## 接下来
0. v2.16：CI 47548993535 已全过、产物核对过、UE 工程 `release.py check 2.16 --offline` 通过，和 Windows 一起等用户说发布（UE 工程 `release.py publish 2.16 --yes`，已在 `releases.json` 登记）。发布后 `out/` 删掉 v2.15 的 `47518973343/`，只留 build 96 的下载和 `local/`。
1. v2.15（和 UE 工程同一个更新，规格 UE `Tools/SPEC_v2.15.md` §1–§7）已并进 main 并发布：写实化 9cd8366、复位 / 引导 / 撞断树 b319fc5、FH6 漂移辅助 b2a31bd、极致档 + Forward+ d36f80f、远处林区 619b906 / ed048cd、复位不放到门跟前或门后 2113200（UE RC4 联机冒烟发现，见 important.md）。**线上的包 = main 手动触发的 CI 47518973343（build 95，代码 2113200），产物在 `out/47518973343/`**：安卓 / iOS / Mac 出包和 dmg 测试通过，Metal GFXTEST 两种渲染器 0 项失败，和 v2.14 包的 A/B 每图 ≥ 92.9 %（几何平均 101.3 %），Linux 全部通过（逻辑 / 竞速 / 联机，三遍截图 GFXTEST 都 PASS，新加的“锚在门 0 后 6 m”那项是通过），Linux 日志和截图在 `out/47518973343/linux/`。2113200 之后的提交只动测试（本机测试脚本、随机效果测试的时序和 `--chaosonly`），发布包不变。上一轮 build 94（CI 47506169959）只差复位这条修复，下载已删。
2. 2026-12-05 已发布（UE 工程 `Tools/update/release.py`，两端同时，公网核对过）。`out/` 只留线上的 `47518973343/` 和本机测试的 `local/`；下一版出了新的发布包、发布后再删这份。
3. 等用户真机反馈；G7 MetalFX 默认关，等用户在 iPhone 上试；Forward+ 只在 CI 的软件 Vulkan / 虚拟 Metal 上跑过。

## 结构（非显而易见的部分）
- Godot 工程在 `game/`，逻辑全是 GDScript（`game/scripts/`）。`boot.gd` 是 main_scene（验签、挂更新包后进 `main.tscn`）；`main.gd` 管流程和全部测试入口；界面全自绘在 `ui.gd`（HUD 形状经 `canvas_batch.gd` 合批）；材质 / 着色器全在 `mats.gd`。
- 素材不手改，由 UE 工程 `Tools/mobile/` 的脚本生成到 `game/assets`：Blender 脚本（`blender -b --factory-startup -P <脚本> -- <输出目录>`）`build_cars.py`、`build_flora_props.py`、`build_props_v214.py`；Python 3.11（scipy / cv2）`build_misc.py <game/assets>`、`build_maps.py <game/assets> <步骤 tex sky atlas data ui props> <图 Fuji Momiji Kuro Train Ginrei Hoshi>`（不带参数时不含新图、ui、props；新图在 `map_ginrei.py` / `map_hoshi.py`），最后 `write_imports.py <game>`。
- map.glb 约定（新图导出必须照做）：节点都在原点；`Road_` 画 + 路面碰撞（`road_body`）；`Col_` 只碰撞（护栏带、隧道衬砌、雪墙等，`wall_body`）；`Solid_` 只在游乐场；`Ice_` 画 + 越野碰撞（`ice_body`）；`Refl_` 海面倒影；`Rail_` / `Marks_` 只画；后缀 `__v<米>` / `__b<米>` = 多远以外 / 多近以内不画，`HF_<键>` + `__in_HF_<键>` = HLOD；材质名 `X_<键>` 换成 `mats.gd` 的材质。代码里另建的路面也要进 `road_body` 或打 meta `road`，否则算越野。
- 每张图的数据在 `game/assets/maps/<图>/`：`height5.bin`（5 m 格 float16 地形高度，路下压到路面以下 ≥ 12 cm，隧道 / 地堑口是洞）、`terrain_lod.bin`（远处三级）、`trees.bin`（全部树）、`obstacles.json`（UE 场景代理的可撞障碍，碰撞池用；`map.json` 的 `obs_vis` 补画数应为 0）。`game/assets/data/checkpoints.json` 和 `tools/net/checkpoints.json` 都 = UE 主工程 `Content/Data/checkpoints.json`。
- `world.gd`：地形碰撞是一整张 HeightMapShape3D（Jolt 的限制见 important.md）；`terrain_height(x, z)` 在网格外和洞里返回 NAN。地形碰撞体 `terrain_body`（越野，"terrain" 组）；`set_walls_enabled` 开关 `wall_body`。树：近处低模 60 m × dist_mul × `lod_k`（镜头每走 10 m 由 `follow()` 重选），256 m 格 impostor 画到 500 m，512 m 格只留 44%（游乐场 40%）画到 1500 m，两级互补靠 `Mats.IMPOSTOR` 里插的顶点代码；近处树叶 alpha-to-coverage，impostor 用 alpha scissor（性能取舍）。
- 比赛（规格14 §1）：`checkpoints.gd`（门、进度 ↔ 样条、比赛区域 / 干区）、`race_gates.gd`（门状态机、路线米进度，挪车 / 交换后进度接着算）、`race_area.gd`（出界 5 秒、落水、掉落）、`obstacle_pool.gd`（车 60 m 内的障碍建碰撞，树冠没有碰撞）。游戏里没有空气墙（`car.wall_lat` = 0、`car.bounds` 空）；测试要立虚拟护墙时先 `main._real_walls(false)`。越野按车轮射线打到的碰撞体有没有 meta `road` 分，参数是 `cars.json` 的 `off_grip` / `off_drag`。
- 车（`car.gd`）：RigidBody3D + 射线悬挂，物理 120 Hz、手动插值；坐标 UE (x, y, z 上) → Godot (x, z, y)，航向 yaw = atan2(z, x)。三档操控都在 `_drive`，是直接设速度方向和横摆的运动学模型（拟真档的规矩见 important.md，改了对照 autotest 日志 `_sim_tests` 的数值和 UE `-ApexBenchSim` / `-ApexBenchGrip`）。没照搬 UE 的两处：抓地态“允许少量侧滑”（运动学模型照搬只会让车头滞后），空中“车身太陡交给 Chaos 物理”（这里没有轮胎物理可交）。撞墙：每步墙接触的 Δvn 求和，新接触或 Δvn ≥ 6 才算撞击（扣速 / 失速 / 起飞；hit > 10 的加项专治“拿墙当刹车”，是用户要求的回归测试，必须比正常走线慢）；碰撞体墙的 hit 取 max(Jolt 冲量 / 质量, 撞前朝墙速度)（Jolt 擦撞时冲量偏小）。
- 车表 `game/assets/cars/cars.json`（11 辆，和 UE 车表一致）。OGRE 高 2.443 m：`cam.gd` 按 (height − 1.25) 把追车镜头抬高拉远。
- 画质 `gfx.gd`（Gfx）：`Gfx.on` 关 = v2.13 画面（A/B 用）、`Gfx.tone`（G4 调色，AgX）、`Gfx.look(图, 天气)`（每图每天气的参数，新图要加）、`SKY_AVG`（补偿雾色；`scripts/gfx_sky_ap.py` 算，换 / 加天空要重跑）、`Gfx.metalfx`（G7，iOS A14 以后，设置页“MetalFX 超分”）。地表散布 `scatter.gd`。`perf.gd`：动态分辨率 → G8 `trim` 先减负（MSAA 4→2、`lod_k` 0.76 缩树低模和散布、关手机夜里泛光）→ 再关 MSAA、降分辨率、关阴影。手机夜里泛光（`World._post` 的 phone_glow）为过跑分从 2–4 级改成 1–2 级 [0.3, 1.0]，要原来的样子改回 [0, 0.7, 0.5, 0.25]。
- 道具 / 随机效果：`scripts/gen_item_table.py` / `gen_chaos_table.py` 从 `tools/net/items.json` / `chaos_effects.json` 生成 `item_table.gd` / `chaos_table.gd`。道具 `items.gd`、`item_fx.gd`，随机效果 `chaos.gd`、`chaos_world.gd`（世界里摆的东西，rng / 摆放三端一样）；v2.14 新增的在 `*214*.gd`（`net_items214.gd` 是房主账本，`chaos214.gd` 含环绕 / 转播镜头防穿）。镜头效果靠 `process_priority = 100` 排在 `Cam._process` 后面；岩浆的全局着色器参数 `lava` 由 `Mats.ensure_globals()` 注册。
- 联机：协议 `tools/net/LAN_PROTOCOL.md`（三端共用：UE `Source/ApexDrift/Net/`、这里的 `net.gd`、Python 参考端 `tools/net/apex_lan_peer.py` / `apex_host_watch.py`）。`net.gd`（房主中转的 UDP，包尾 HMAC，共享密钥在 `guard.gd`）、`puppet.gd`（别人的车）、`anticheat.gd`（房主判定）、`referee.gd`（单机裁判）、`host_watch.gd`（查房主）、`relay_link.gd`（联网房间经中转 `wss://8.148.152.154/apexdrift/ws`，UDP 47850 可选，服务器代码在 UE `Tools/net/relay/`）。iOS 没有多播权限，靠 /24 单播扫描和手输 IP 找房间。
- 联网更新：`boot.gd` 启动时验签（RSA-SHA256，公钥在 boot.gd 和 update.gd 各一份）再挂 `user://update/` 的 pck，所以 boot.gd 不能引用别的游戏脚本；`update.gd` 查 `https://8.148.152.154/apexdrift/<平台>/latest.json`。`game/build.json`：`build` 由 CI 写成运行序号；改了 project.godot / 导出预设 / Godot 版本 / 原生设置要手动把 `native` 加一（不一样就提示装完整包）。
- 存档 / 纪录（`save.gd`）：纪录键 `<图>_0` 自由漂移、`<图>_1` 三分钟、`<图>_lap14` 三圈竞速最快圈（只在三圈竞速里记）、全局 `single` / `peak` / `combo`；老存档按车数 / 图数补齐（`fit_paints` / `fit_weather`）。改键 `keys.gd`。
- 平台：安卓专用代码只在 `droid.gd`（高刷申请）；安卓用 gradle 构建（模板在 CI 里装到 `game/android/`）；改了 `game/icon.png` 要跑 `scripts/make_android_icons.py`。返回键 / Esc 走 `main.gd` 的 `go_back()`。Mac 桌面模式 = `desk.gd` 的 `Desk.active`（macOS 预设的 `apex_desktop` 特性，`--desktop` 强制）：只换操作、设置页和全屏，其余同 iOS；dmg 里的 `README.txt` 来自 `mac/打开方法.txt`。
- 署名 `game/CREDITS.txt`（随包）：素材来源有变要同步改。

## 验证（全在 CI）
- 推 main（或 workflow 认的分支前缀）跑 `preview`（Linux，软件 Vulkan）：导入 + `--check-only` 编脚本 → `--autotest`、`--racetest`、`--chaostest`、`--itemtest`、`--guardtest=<6 个用例>`、`--cartest` → `--desktest` → 联机 17 个场景（`--lantest=<场景>`，对端是 Python 参考端）→ `--relaysmoke`（连线上中转，允许失败）→ 正常启动两次 → 截图（`--shots`、手机和 `--desktop` 两遍 `--uishots`、`--lanshots`、`--chaosshots`，只出图不算数）→ 画质 A/B 截图 `--gfxshots --gfxlite`（GFXTEST 检查，允许失败）。导入成功后各步互不依赖，出包任务和测试并行，任一步没过整轮红。
- 提交信息开关：`[ipa]` iOS（未签名 IPA、查 120 Hz、macOS 上 Metal 截图 / `--bench` / `--gfxshots` / `--gfxbench`、和 v2.13 交替的 A/B 跑分）；`[apk]` 安卓（gradle 出 arm64 APK、apksigner / aapt2 检查、Linux 跑 APK 里的 pck 截图、x86_64 模拟器冒烟不当门槛）；`[mac]` 在 Linux 上出 dmg（`scripts/mac_linux.py preset / check`、libdmg-hfsplus）；`[mactest]` macOS 构建机挂 dmg、`codesign --verify`、`--desktest`、Metal 截图、跑分（排不上机器会被取消）；`[perf]` iOS 任务不出包，只跑 `--perfbench` + A/B；`[perf] [gfxonly]` 只拍六张图的 Metal 画质对比图；`[skip ci]` 只改文档时用。手动触发 = 全部平台 + mac_test（正式出包这样跑）。
- `bash scripts/ci-run.sh` 推送当前分支、等构建、下载产物到 `out/<run_id>/`（`--no-push` = 手动触发一次）。
- 跑分工具：`--bench`（`bench_probe.gd`：分段计时、draws / 三角形、内存）、`--benchmap=N` 只跑一张、`--perfbench`（`perf_test.gd`，逐项快速交替开关，`[PERFSUM]`；`--perfitems=` / `--perfmaps=`）；A/B 由 `scripts/bench_base_patch.py` 把探针插进基线的临时 worktree。量法见 important.md。
- 安卓签名：默认每次构建临时生成调试密钥库（签名每次不同，覆盖安装前要先卸载）；用户自己用 `scripts/set-android-signing.sh` 设了那三个 secrets 才用他的证书。versionCode = 构建序号。

## 已知问题 / 没验证
- 树冠没有碰撞：相机高度处富士约 248 棵、红枫约 355 棵树冠伸进路中线 8.95 m 以内，环绕镜头在这些路段可能扫进树叶；要彻底躲得按树的数据查树冠，规格待定。银岭峠雪棚的转播镜头可能隔着柱子看车（规格接受）。
- 黑潮两座龙门架 4 条腿离中线 8.7 m（有意留，racetest `[OBST]` 只出 warning）。
- BOREAS 在 Metal 车库截图前翼轮拱处有一点斑点。各车的转向灯 / 倒车灯在手机上是银色（`build_cars.py` 把 LED 归到 Metal）。岩浆效果期间的帧数没量。
- 没有真机：iPhone、安卓、M 系列 Mac 都没实测（120 fps、触控 / 重力 / 震动 / 手柄、声音、发热、内存；Metal 参数缓冲、MetalFX、Apple 芯片专用路径和安卓高刷申请 CI 都跑不到）。用户的 Codemagic（每月 500 分钟 M2）可补 Mac 实机，用户说先不用。
- 联机只在 CI 上和 Python 参考端互联过（同一台 Linux），没跨设备试过；联网更新的下载 / 验签 / 挂包只在 CI 测过逻辑。
- 首次启动要在设备上编着色器（虚拟机约 40 秒），没做导出时预编译（shader_baker 要把材质改成资源文件）。
- 规格13 §4.3（房主自己的 pick / give 发给客户端核对）三端都没做；Godot 和 UE 同一张图的样条长度不同（黑潮差约 12 m）。
- 手感：给油时不算风阻（部分油门会一直加速到极速）；拟真档只给油 + 满舵维持 75°（Windows 约 50°）。牵涉手感，都没改。
