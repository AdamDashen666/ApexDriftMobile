# 长期事项

## 用户要求和长期决定
- “移动端” = 除 Windows 以外的所有版本（iPhone / iPad / Mac / 安卓）（用户 2026-12-05）；要在帧率稳定的前提下可选很惊艳的画质（v2.15 的“极致”档，各档均跟随系统刷新率）。
- 用户要求：移动端 120fps 以上、不限帧率；iOS 交付未签名 IPA（用户自签，不要催证书），安卓交付已签名可直接安装的 APK；沟通、注释、界面用中文。
- 不复刻任何具体游戏；素材只用原创或 CC0 / CC-BY 等许可明确的来源，包内必须带 `CREDITS.txt`。2026-12-04 用户说不是商业游戏、不要求完全原创、效果优先：可以直接用许可明确的第三方素材，但不从别的游戏里扒。
- 拟真档跟 Windows 版 v2.10 走（`ApexDriftVehiclePawn.cpp` 里 `UpdateHandling` 的 `bSimRaw` 分支 + `UpdateSimSlide`）：平时是带车身稳定的抓地态（`car.gd` 的 `_drive`），只有手刹+方向 >30km/h 才进自由滑动 `_sim_slide`，甩起来以后不许加任何拉回 / 摆正。用户试过 v2.6–v2.9 的四轮轮胎物理，觉得“超级打滑、基本玩不了”，不要再改回轮胎物理。两边要一起改，改完对照两边的拟真测试数值。
- 移动版是运动学的（横向直接等于目标、没有轮胎拖拽）：从 Windows 版搬漂移 / 滑动的减速项时要比 UE 的辅助项大（v2.16 漂移中手刹 UE 辅助 4 + 锁死后轮自己的拖拽 ≈ 这里 7，拟真滑动手刹 4）。和 Windows 版对过弯数字用训练场的 `_turn_tests`（UE `-ApexBenchTurn` 同口径：90° 时前冲、180° 内移、平均侧向），只在同一入弯车速下比：`_sim_at` 定速入弯实际约快 10 km/h。
- 仓库公开（macOS 构建免费），代码和素材别人都能看到，不要放任何密钥、密钥库、密码；签名 secrets 只能由用户自己设置（`scripts/set-android-signing.sh`），代理不要代设、不要接触用户证书。例外：联机协议的共享密钥（`guard.gd` 拆段异或存放、`tools/net/apex_lan_peer.py`）是有意放在公开仓库里的——用户 2026-12-02 决定不隐藏：它随安装包分发，本来就能被读出，防作弊靠房主判定。不要再把它移到 CI 机密里。
- 发布用 UE 工程的 `Tools/update/publish_update.py`（`godot android|ios|mac`），在 UE 工程那台电脑上做；代理只在用户当次明确说“发布”时才发（v2.14 是用户授权代理发的）。
- 用户要求（2026-11-30）：Mac 版用本工程出 dmg（iOS 同款画质），不再靠削减 UE 版；`Desk.active` 为假时行为必须和手机版一致。
- 本机可以跑 Godot（2026-12-05 用户允许，为了比等 CI 快）：官方 4.7.2 在 `D:\ProgramFiles\Godot\4.7.2`（`._sc_` 自包含，编辑器设置在同目录 `editor_data\`）。用 `tools/local_godot.ps1`（tests / shots / import，用法见脚本开头）在 `.wt\local` 工作树里跑和 CI 同参数的测试：全部逻辑测试约 3 分钟（同时跑 8 项），三遍画质截图约 40 秒（本机显卡；CI 软件渲染要七十多分钟）。结果和每项的 user://（脚本给每项单独设 APPDATA）都在 `out\local\`；`%APPDATA%\Godot\app_userdata\Buckshot Roulette` 是用户自己的，别动。别在主工作树里导入：仓库只提交带自定义参数的最简 `.import`，导入会把它们补全（uid、dest_files）并生成一百多个 `.import` / `.uid`，这些不进 git。尽量不弹窗（用户 2026-12-05 从“不许”放宽成“尽量”）：逻辑测试 `--headless`；截图必须开窗口，Godot 建窗口时会夹回屏幕、留三分之一在里面，脚本开在右下角外面、露出来马上挪走，并让窗口不抢焦点。出包、联机测试和发布前的整套测试仍走 CI。
- Mac 版在 Linux 上打 dmg（2026-12-02 用户决定）：GitHub 的 macOS arm64 构建机经常排不上（v2.12 那天 Mac 任务连续 3 次没分到机器被取消），别改回在 macOS 构建机上出包。Godot 导出时已用内置临时签名签好整个 .app，导出后不能再改里面任何文件（Linux 上没法重签）；dmg 里的文件名只能用 ASCII（libdmg-hfsplus 按字节写文件名，中文会乱码）。
- 用户要求（2026-12-02 / 12-03）：大的更新能并行就并行；各路只写代码、自查、在本地提交，不单独推 CI，“全部做完一起编译测试”（合并到 main 后统一跑 CI，问题那时再改）。移动版并行时用分支 + worktree（`.wt/`，写进 `.git/info/exclude`）；workflow 的 `on.push.branches` 认 main 和当次的分支前缀（v2.14 是 `v214-*`，下次要换），合并后删分支。

## 三端共用（UE / 移动版 / Python 参考端）
- 局域网联机协议三端共用（UE、移动版、Python 参考实现），版本号 `Net.CONTENT` 必须和 Windows / Mac 版的 `ApexNet::ContentVersion` 一样，否则列表里显示“版本不同”不能加入；改了车辆 id 或地图 id 也要三端一致。
- 每次发版都升内容版本（游戏里显示的版本号就是它；联机包没变也升）：`net.gd` 的 `CONTENT`、`build.yml` 写 `build.json` 的三处（ios / android / mac）、仓库里开发用的 `game/build.json`（autotest 要它的 content 等于 `Net.CONTENT`，v2.15 漏改过一次，逻辑测试挂了）、`tools/net/apex_lan_peer.py`，和 UE 同一天改（UE 那边要改的见 UE 工程 important.md）。`item_table.gd` / `chaos_table.gd` 的 content 只在表变了时改。
- 三端共用的数据从 UE 拷、逐字节一致，不在这边单独改：`tools/net/` 的协议文档、`items.json`、`chaos_effects.json`、Python 参考端（拷完用 `scripts/gen_*_table.py` 重新生成表）；`tools/net/checkpoints.json` 和 `game/assets/data/checkpoints.json` = UE 主工程 `Content/Data/checkpoints.json`。
- `GameData.MAPS` 的顺序 = UE `ApexMapRegistry`（每图天气的名字和顺序也照 UE），新图只能加在最后；`cars.json` 的新车也只加在最后：存档按下标存（车、漆色、天气），联机 ROOM 的 weather 是序号。
- 竞速里任何挪车（复位、自动复位、测试放回、以后的传送类道具）都不能把车放在下一个门跟前或门后：进度按到下一个门的距离算，门没过、反推的 b_ref 只剩几米，下一圈开到门前进度一下涨几百米，房主 / 查房主 / 本机裁判都判“进度异常”（v2.15 UE RC4 联机冒烟真出过）。离门不到 `main.gd` 的 `GATE_GUARD_M`（5 m，`RaceGates.near_or_past_next`）或已过门就改放门前 `MISS_BACK_M`（30 m），和 UE 的 `ResetGateGuardM` / `MissResetBackM` 一起改。
- Godot 的 `PacketPeerUDP.put_packet` 在发送缓冲满时原地空转等待（不会丢包返回）。给不存在的局域网地址发包，Linux / 安卓上包要等约 3 秒 ARP 超时才释放、一直占着缓冲；所以 /24 扫描必须限速（每秒约 32 个）、只扫主网段，客户端进房后停扫，房主只在 lobby / free 阶段反向扫描（比赛中不扫），否则整个游戏每 3 秒卡 2.7 秒。

## 引擎和平台的坑
- `preferredFrameRate=120` 需要 `display/window/ios/allow_high_refresh_rate=true` 且 Info.plist `CADisableMinimumFrameDurationOnPhone=true`，CI 会检查；60Hz 机型和低电量模式上限就是 60。
- 安卓高刷：Android 15 起系统默认把游戏压在 60Hz，必须对渲染 Surface 调 `setFrameRate()`（`droid.gd`）。Godot 自带的 Swappy 会按启动时刻的刷新率定死交换间隔（启动时 60 就一直 60），所以 `display/window/frame_pacing/android/enable_frame_pacing=false`，别打开。
- GDScript 调 Java（JavaClassWrapper / AndroidRuntime）前先 `has_java_method`：方法不存在时直接调用会让整个函数报错中断。
- 安卓导出必须用 gradle 构建：非 gradle 的模板 APK 最低版本固定 API 24，改不了；gradle 模板（4.7.2）要 build-tools 36.1.0、platform 36、JDK 17。aapt2 的 badging 写 `minSdkVersion:`，桌面入口是 activity-alias（不显示为 launchable-activity）。
- Godot 安卓遇到 Activity 重建（不在 configChanges 里的配置变化，如模拟器刚开机时的主题覆盖层）会直接退出进程；CI 模拟器开机后要等系统稳定再启动。模拟器截屏常是黑屏 / 旧帧，不能当画面证据。
- 安卓包里的工程数据是 sparse pck：`assets/assets.sparsepck` 只是目录，文件散在 `assets/` 下；Linux 编辑器版 Godot 用 `--main-pack <解包目录>/assets/assets.sparsepck` 能直接跑。
- glTF 顶点色被 Godot 导入时编码成 sRGB，shader 里用网格 `COLOR` 要先 `pow(2.2)`；SurfaceTool 自建网格不用。
- 天空 HDR（`sky/*.hdr`）和 JPG 的经度差 90°，`SKY` shader 的 cubemap 分支里已补偿。
- shader 里不要用 `filter_*_anisotropic`：A12 及更老的机型走 Metal 直接绑定，采样器只有 16 个槽，各向异性那个会越界，整个材质不显示（2026-11 路面和平场中过招）。软件 Vulkan 查不出，改 shader 后要看 macOS Metal 那一步。唯一例外是 Mac 的 Apple 芯片（`Desk.apple_gpu()`，CI 的 macOS 虚拟机是 Apple5，不算）。
- 着色器里别用 `isnan`（Metal 快速数学会把它优化掉）：地形洞在数据里写 −10000、着色器按 < −9000 判；`World.terrain_height` 在洞里 / 网格外返回 NAN，调用处都要先 `is_finite`。
- Godot 4.7 Mobile 渲染器：3D 缓冲最高 2.0（AgX 白点固定 2.0，泛光门槛要 < 1）；雾的空气透视 / 太阳散射 / 高度雾是着色器特化常量，从 0 变非 0 要编新管线（会卡一下），想关就压到 0.002；用了 alpha-to-coverage 的材质进 alpha 队列（从后往前、开混合），大片树冠很费，所以 impostor 用 alpha scissor。
- Godot 的 Mobile 渲染器没有 FSR 1.0（只在 Forward+ 里）：Mac 低于原生分辨率时，Apple 芯片用 MetalFX 空间超分，其余（Intel Mac、CI 虚拟机）只能双线性（`desk.gd`）。
- 全局着色器参数（如 `lava`）只能由 `Mats.ensure_globals()` 在进程里 `global_shader_parameter_add` 一次：`global_shader_parameter_get_list()` 只在编辑器里能用（正式版报错、返回空），重复 add 也报错。
- Jolt 高度场（Godot 4.7.2）：宽 = 深 ≥ 4 才是真高度场（不必 2 的幂；宽 ≠ 深会退回三角网格，所以长方形图补成正方形）；不能非等比缩放（Jolt 在形状坐标里判有效边，缓坡也会变硬边），所以数据存 1/5 高度、节点等比缩放 5；高度 NaN = 洞。
- HUD 画形状一律走 `cb.*`（`canvas_batch.gd`，每帧都变的弧用 `cb.arc_now`），直接画文字 / 贴图 / 改变换之前先 `cb.flush()`（`_txt` 自己会 flush）：Godot 的 draw_arc / polyline / circle 每次调用是单独的多边形命令、不合批（抗锯齿的是 3 个 draw call），v2.14 的 HUD 不合批每帧多 1–2 ms。
- `audio/general/ios/session_category`：3 = Playback（静音开关打开也有声）；1 是 Multi Route，别用错。
- 暂停时 `Engine.time_scale = 0`，所有 `_process` 的 dt 都是 0：靠累加 dt 触发的逻辑（界面重画等）在暂停里会停住。
- Godot 发布版的 print 有缓冲，强杀进程日志就没了：CI 里验证启动要让游戏自己退出（`--quit-after`）。
- UE 的 FOV 是水平的，Godot `Camera3D.fov` 默认是竖直的（`keep_aspect = KEEP_HEIGHT`）：照搬 UE / 规格里的视野角要按画面宽高比换算（竖直 = 2·atan(tan(水平/2)/宽高比)），手机 19.5:9 上平时镜头的水平视野已有 105–124°。
- GDScript 里没有着色器函数（`step()` 等），`match` 的模式也不能换行写；`--import` 不编译脚本，脚本错误要靠导入后的 `--check-only` 那一步才能马上报出（v2.13 有一轮 CI 因此白等 32 分钟）。
- GDScript 编不过的常见原因（v2.14 各路都栽过）：`:=` 推不出类型（从 Dictionary / Array 取值、`not f()` 之类）要写明类型；自定义函数别和 Object 的虚函数重名（如 `_set`）；Packed 数组传参是写时复制，要原地改就直接写成员变量；三元式里的数组字面量是无类型 `Array`，`var a: Array[int] = [..] if c else [..]` 编得过、运行时报错（要分开写）。

## CI、测试和玩法改动
- 画质 A/B 和极致档截图没过只算警告（Linux 那两步 continue-on-error，iOS 那几行是 `::warning::`），任务照样绿：每轮都要看 `gfxshots.log` / `metal-gfxshots.log` / `metal-fp-gfxshots.log` 末尾有没有 `GFXTEST PASS`（v2.15 有个运行时类型错误让它们从 9cd8366 起一直没跑完，好几轮后才发现）。
- Windows 上 `gh` 的输出行尾带 `\r`，脚本里判断状态前先 `tr -d '\r'`。
- CI 的 Python 是 3.14：argparse 在 `add_argument` 时就按 % 格式检查帮助文字，帮助里的百分号要写 `%%`（本机 3.10 查不出；v2.12 头两轮 CI 所有联机场景的 Python 对端都因此一启动就退出，日志里只有“等待超时：Python …”）。
- CI 的 iOS 任务时限 100 分钟：`[ipa]` 出包约 25 分钟 + Metal 截图和画质 A/B 约 14 分钟 + 和 v2.13 的 A/B 跑分约 40 分钟（只在 main / `v214-*`），原来的 70 分钟会超时；加步骤前先算总时长。
- CI 跑分（macOS 虚拟 GPU）抖得厉害，偶尔一整遍慢三四成：只比同一次 CI 里交替跑的，每边多跑几遍按中位数比；逐项开关要快速交替（每几帧一换），慢速 ABBA 量出过不可能的数；刚载入的图先开几秒再量（引擎在后台编管线）。CI 的 macOS 上带 `.mobile` 的设置不生效，帧数不等于 iPhone。
- 按真实时间（毫秒时钟）到期的东西：车的 `nitro_t` / `shield_t` / `hit_t`（车辆记录效果位，v2.12 §4）、随机效果的时长和轮盘。CI 的 `--autotest` 用 `--fixed-fps 120`，物理帧和真实时间不同步（通常比真实时间快），测试等这些到期要按毫秒时钟等，不能按物理帧数等。
- 测试里把车传送到游乐场某处要先向下打射线放到地面上：越野区土地比平地高（起点处 2.1m），地图碰撞是双面的，放在土地下面会在网格底下开、到边缘被土地底面卡住（UE `-ApexBenchRamps` 的越野环就是这样放的）。另外移动版给油时没有风阻，测试想保持车速要按目标速度定速给油，不能照搬 UE 的“到速后 0.25 油门”。
- 传送车并给速度时，速度要沿路面坡度（`chaos.gd` 的 `dir3`：取赛道前后各 2 米两点的方向）：只给水平速度，下坡路段车会先飞出去（4% 下坡、100 m/s 约 0.8 秒），空中没有驱动、刹车和抓地，测试数值会被拖垮（CI 第一轮火箭、跳跳车、Momiji / Fuji 216 正常线都栽在这）。
- 竞速图的起点不一定在直道上：黑潮起点在半径约 80 m 的弯上，沿车头直线约 44 m 就到护墙（半宽 8.95 m），Fuji 起点也在弯口。测试要沿赛道打方向（`main.gd` `_drive_track`），或者把直线开的距离 / 摆东西的位置放在护墙内（CI 第一轮“3 秒加速”、第一二轮“190 km/h 追尾”都是车先撞了护墙）。
- 测试里停车别一直按刹车：停住后再按会挂倒挡往后开（最快 13 m/s，v2.14 又栽过一次），要停住就拉手刹，或者往前动才刹、快停住就松开。随机效果每帧设整个速度会把这一步的重力抵掉（车一直往上飞），只设水平速度（`Car.chaos_set_hvel`）。
- 随机效果 / 任何玩法改动都不能改 `GameData.cars` / `car.info`（同一个字典，Guard 内存影子会判“内存被改”）、`Engine.time_scale`（联机时 Guard 盯着）、ProjectSettings 的重力：只用单独的倍率变量（`car.gd` 的 `cx_*`、这辆车的 `gravity_scale`）。
- 极致档的 Forward+ 靠 `project.godot` 的 `config/project_settings_override="user://apex_render.cfg"`（覆盖文件只写渲染器）：选极致后下次启动才换。`boot.gd` 防闪退：用 Forward+ 启动先把 `user://apex_render_try.txt` 的次数加一、main 跑稳后删掉；次数 ≥ 2 就删覆盖文件、写 `apex_render_fail.txt`（以后不再提供）。boot.gd 不能引用 gfx.gd，三个路径两边各写一份。
- 覆盖项是安装包里的工程设置：联网更新的老安装包（native 没变）读不到，`gfx.gd` 这时不提供 Forward+。为了让 v2.15 能走联网更新，没有升 native。
- 远处林区（规格15 §7）：`trees.bin` 后面接着远处补种的树（原来的树序号不变，撞断树按序号藏），`obstacles.json` 和 UE 同一份；`ground.jpg` 烘了远处树冠。都由 UE 工程 `Tools/mobile/build_maps.py` 生成，前面的步骤顺序见 UE 的 `Tools/SPEC_v2.15.md` §7。补种的树从 map.json 的 `trees_ff_from` 起；它们的 impostor 按画质档定画多少（`world.gd` 的 `ff_mid_keep` / `ff_far`：极致全画、精致中格 60 %、均衡中格 35 % 不进远格、流畅 20 %），因为全画时 A/B 均衡档富士只有 v2.14 的 76 %（CI 47498317603）。重新导出地图时 `trees_ff_from` 要跟着写进 map.json。
