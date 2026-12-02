# APEX DRIFT 移动版 交接

## 目标
把 Windows 版 APEX DRIFT 做成移动版：目标 120fps、不锁帧。iOS 出**未签名 IPA** 给用户自己签；安卓出**已签名、可直接安装的 APK**；Mac 出 dmg（2026-11-30 起：UE 版在用户的 Mac 上带不动，用户要直接用 iOS 的画质，所以 Mac 版就是这个工程）。

## 结构（非显而易见的部分）
- Godot 工程在 `game/`；全部逻辑是 GDScript（`game/scripts/`），界面自绘（`ui.gd`），材质全在 `mats.gd`。
- 素材不手改：由 UE 工程 `C:/Users/Admin/.gemini/antigravity/scratch/ApexDrift/Tools/mobile/` 下脚本生成到 `game/assets`（`build_cars.py`、`build_flora_props.py`、`build_maps.py`、`build_misc.py`，新增贴图后跑 `write_imports.py <game>`）。
- 车是 RigidBody3D + 射线悬挂（`car.gd`），物理 120Hz，手动插值。坐标：UE (x, y, z 上) → Godot (x, z, y)，航向 yaw = atan2(z, x)。
- 操控三档都在 `car.gd` 的 `_drive`（直接设速度方向和横摆的手感模型，不是轮胎物理）。拟真档 = Windows v2.10（v2.5 的做法 + 倒着滑）：平时走抓地态的车身稳定（拟真专用 LatMax 14、横摆上限 80°/s、转角上限 +4°）；手刹+方向 >30km/h 进 `_sim_slide`（= UE `UpdateSimSlide`）：车头相对行进方向的转动按惯性积分，回正力矩 90° 内 −K·sinψ，80°–105° 过渡到 +0.45K·sinψ、阻尼 6（`SIM_BACK_ALIGN` / `SIM_BACK_DAMP`），所以甩过约 93° 松手会一直倒着滑到 <12km/h。UE 抓地态横摆闭环里“允许少量侧滑（低速 3°、高速 0.3°，油门加方向再多约 9°）”没有照搬：移动版是运动学模型，轮胎自己不产生侧滑，照搬只会让车头滞后形成方向不对的侧滑，所以保留原来的全程扶正（Windows v2.10 实测这些场景也只滑 0.5–1.7°）。v2.6–v2.9 的轮胎物理和“牵引力控制”设置已删掉（旧存档里的 `tcs` 键不再读）。
- 空中（= Windows v2.11）：`_integrate_forces` 的离地分支只按 exp(−3.6t) 衰减俯仰 / 侧倾（外加扶正力），绕车身竖轴的转动不衰减，带着甩尾起跳空中照样转。拟真自由滑动离地不结束：`_sim_track`（地面 / 空中共用：累计角度、记 360、收住判定）在空中只把 `sim_rate` 设成实际横摆 − path_rate，落地接着滑，离地 >4s 才放弃。UE 的“车身陡于 Up.Z<0.55 时停掉辅助交给 Chaos”没照搬：移动版的操控全在地面法线平面里算，没有 UE 按水平面算把车拧歪的问题，也没有轮胎物理可交（停掉就没有抓地了）；翻滚环 / 墙骑弯 / 半管测试都过。车身碰撞摩擦本来就是 0.05（UE v2.11 才改成 0.1）。
- 车辆（v2.11，7 辆）：APEX GT、GOBLIN、AGUNTA、SAETTA、FALCO、BOREAS、KESTREL，表在 `game/assets/cars/cars.json`（各车的抓地 / 漂移 / 加速 / 极速 / 灵活倍率）；质量、碰撞盒共用，悬挂射线按各车轮位。模型取 UE `RawAssets/Models/Cars/<Id>`（UE `Tools/cars/build_<id>.py` 已去掉全部厂标、赞助商字样，换虚构车牌），由 `Tools/mobile/build_cars.py` 转出；署名照抄 UE 的 `CREDITS.txt` 和各车 `LICENSE`。
- 游乐场（v2.11，id 仍 `TrainingPark`，`build_maps.py` 的训练场段）按手机性能的取舍：整片场地是 10×10 块平面（场内地形不出）；>12000 面的重网格（越野土地、集装箱、水泥墩等）按 250m 切块、650m 外不画（碰撞每块一个形状，不随距离剔除）；1864 个可撞道具全保留但 260m 外不画（UE 350m），平时休眠；场边水泥墩只看不撞（靠 `car.gd` 的矩形边界挡车）；30 座灯塔模型不放，夜里只有 30 个无阴影点光；全场淡网格线不要（小屏会闪）；场外树：边界外 45m 内全留，45–620m 随机留一半做远景 impostor；远山是低分辨率环。越野区道具按土地三角面重新贴地（UE 生成器取最近网格点，最多悬空 0.53m）。地图卡缩略图还是旧训练场（UE 也是）。
- 地图网格材质名以 `X_` 开头，`world.gd` 按名字换成 `mats.gd` 的材质；节点名 `Road_` 进路面碰撞，`Solid_` 是实体碰撞，`Rail_` / `Marks_` 只看不撞。
- 性能手段：顶点色材质、树远景 impostor 图集、MultiMesh 分格 + visibility_range、正交单级阴影、动态分辨率（`perf.gd`）、HUD 60Hz 重画。
- 署名文件 `game/CREDITS.txt`，导出时随包（include_filter `*.txt`），游戏内可看；素材来源有变要同步改。
- 安卓专用代码只在 `droid.gd`（`Droid.active` 为假时全是空操作）：经 AndroidRuntime 插件 + JavaClassWrapper 取屏幕支持的最高刷新率，对渲染 SurfaceView 的 Surface / SurfaceControl 调 `setFrameRate`。`perf.gd` 在安卓上每 2 秒核对系统实际刷新率（省电 / 过热 / 用户锁 60 时直接按 60 跑）。
- 返回键：`main.gd` 的 `go_back()`（安卓返回键 / 桌面 Esc）——游戏中打开暂停，暂停里继续，设置 / 帮助 / 署名 / 结算返回上一级，主菜单 2 秒内按两次才退出。`quit_on_go_back=false`。
- 安卓图标：`game/android_icons/`（带 `.gdignore`，不进 pck）由 `python scripts/make_android_icons.py` 从 `game/icon.png` 生成前景 / 背景 / 单色三层；改了 icon.png 要重跑。
- 局域网联机（2026-11-29，和 Windows / Mac 版同房间，最多 8 人）：协议见 `tools/net/LAN_PROTOCOL.md`（UE 工程 `Tools/net/` 的副本，三端共用，改协议要三处一起改：UE `Source/ApexDrift/Net/`、这里的 `net.gd`、Python 参考实现 `tools/net/apex_lan_peer.py`）。`net.gd`（class Net，房主中转的 UDP，坐标进出都用 Godot 坐标、内部换 UE 坐标）、`puppet.gd`（别人的车：外观按 `Net.sample` 插值 / 外推，另有一个和真车一样重、只和本地车碰撞的碰撞盒按速度伺服，被撞后 0.35 秒放软，层 8）、`main.gd` 的联机段（`_lan_action`、`_tick_net`、`_net_load` / `_net_place` / `_net_begin` / `_net_finish`、`_update_puppets`）、`ui.gd` 末尾的联机界面（screen `lan` = 找房间 / 房间，`lanwait` = 等加载 / 冲线后等人 / 结算；输入框是临时 LineEdit）。联机时暂停不停世界（刹车，算幽灵），复位后 3 秒幽灵，游乐场连按两次复位回自己的发车位。iOS 要 `NSLocalNetworkUsageDescription`（export_presets 的 additional_plist_content），安卓要 INTERNET。
- 安卓导出用 gradle 构建（只有 gradle 构建才能设最低版本），模板在 CI 里 `--install-android-build-template` 装到 `game/android/`（已 gitignore）。
- 随机效果（v2.12，联机房间设置 `chaos`，规格 / 数值见 `tools/net/CHAOS_EFFECTS.md`、生成的 `chaos_table.gd`）：协议、房主排程、反作弊放宽在 `net.gd`；效果本身在 `chaos.gd`（class Chaos，main 建好 car / cam / net 后 `setup(main)`；接口 `announce(e)` / `apply_now(e)` / `clear_all()` / `tick(dt)` / `hud_state()` / `jump_key()`）。车上只用 `car.gd` 的 `cx_*` 倍率 / 开关和排队的速度变化（`chaos_kick` 等），输入变换在 `_integrate_forces` 里做、步末还原；镜头效果靠 `process_priority = 100` 排在 `Cam._process` 后面改镜头；环境叠加在 `world.gd` `chaos_view` / `chaos_ice`（路面 / 平场着色器有 `ice` uniform）；别人车的外观在 `puppet.gd` 的 `vis` 子节点（`cx_look` / `cx_paint`）。全屏着色器两个：镜像（读屏幕，只在“镜像世界”开）、盖层（管中窥豹 / 颗粒 / 雷击白闪）。时长按真实时间（毫秒时钟），取包里和表里较小的。新效果生效先把画面效果全部复位（上一个可能还在 0.4 秒淡出）。乾坤大挪移生效时双方各自判：圈数不同、任一方冲线、任一方离起终点线 < 40 米就取消（横幅“交换取消”），换完超过自己极速开 `cx_bleed`。锁车（倒计时 / 联机暂停）时随机效果排队的推力和磁铁全部作废。巨无霸时追车镜头距离 / 高度 × max(look_scale, 1)（`cam.gd` `_ls`，平滑过渡）。
- v2.12 撞墙（`car.gd`，2026-12-02 审查后）：每步所有墙接触的 Δvn 求和（`_wall_begin` / `_walls` / `_contacts` / `_wall_end`）；撞击 = 新接触（0.12 秒内没碰过墙）或 Δvn ≥ 6 才扣速 `clamp(0.03·hit + 0.45·hit/max(sp,8) + 0.01·max(hit−10,0), 0, 0.85)` / 失速 `clamp(0.2 + 0.05·hit + 0.08·max(hit−10,0), 0, 3)` 秒 / 起飞（hit > 10 的加项专治“拿墙当刹车”，hit ≤ 6.4 的扣速、hit ≤ 10 的失速和最早的规格一样）；墙摩擦 1.0·Δvn（`WALL_FRIC`）从水平切向速度扣（只扣持续贴墙的步，算作撞击的那一步只扣撞击、不扣摩擦，免得重复罚）；判墙（`_wall_kind`，只管碰撞体；赛道护墙是虚拟的，在 `_walls`）= 和车所在面法线夹角大（空中用车身朝上）且 `|n.y| < 0.6`，并且车正往墙里开（接触前离墙速度 < 0，冲量取绝对值）；接触点在碰撞盒底面往上 10 cm（`BODY_LOW`）以内的算“车底”（跳台棱边、路面接缝），只有同一步还有车身侧面的接触时才一起算。离墙方向用接触法线的水平分量（按“车心 − 接触点”定正负号；只用车心 − 接触点的话单个车角擦墙会偏 60° 以上）。氮气 / 护盾 / 被打中（车辆记录效果位）按真实时间到期（`nitro_t` 等是读写真实时钟的属性）；中震荡雷一次性 ±1.6 rad/s 横摆。

- Mac（桌面模式）：`desk.gd` 的 `Desk.active`（macOS 导出预设的 `apex_desktop` 特性打开，`--desktop` / `--desktest` 强制打开）。画质、玩法同 iOS，只换：不画触屏按钮、鼠标游戏中不当方向盘、键盘 / 手柄快捷键（`main.gd` `_unhandled_input`）、默认全屏、设置页换成桌面版（全屏开关，去掉转向方式和震动）、窗口大小变化时 `perf.setup` 重算起步分辨率。只有自动挡（移动版本来就没有手动挡）。安装和操作说明 `mac/打开方法.txt`（打进 dmg）。

## 验证
- CI `preview`：`--autotest` 逻辑测试（四图静置、自动漂移一圈、三档操控、拟真档场景 `_sim_tests`（对照 UE `-ApexBenchSim` / `-ApexBenchGrip`：直线起步、S60/S120/S180、低速全油门满舵、全刹、手刹甩到 40° 自己回正、甩到 140° 倒着滑、甩起来只给油门维持角度不转圈、按住手刹 360、空中偏航保留 / 俯仰侧倾压住、手刹甩起来起跳滑动不断、倒车、滑动中复位）、坡道、游乐场扩建 8 项（照抄 UE `-ApexBenchRamps`：翻滚环、巨跳 12 / 34、高台 42、长半管、墙骑弯、大碗池、越野环）、撞道具、双击复位、存档写读、菜单每个按钮、用真实触摸点地图卡（含第 4 张训练场）再开赛、返回键各级）+ 联机测试 `--lantest=host|join --peer=tools/net/apex_lan_peer.py`（Godot 进程自己起 Python 对端：host = 本机开竞速房、Python 加入跑完，含撞车、名牌、暂停、名次、结算、回房间；join = Python 开游乐场自由驾驶房、本机按 IP 加入）+ 无参数正常启动两次 + `--shots=<目录>` 截图（另跑一遍 `--lantest=host --lanshots=<目录>` 出 `lan_*.jpg`）。
- `[ipa]` 提交才跑 macOS：导出 Xcode 工程 → 未签名 IPA → 在 macOS 上用 Metal 跑截图、跑导出的 pck、跑分（官方模板的模拟器库只有 x86_64 且不支持 Metal 渲染，所以不用模拟器）。
- `[mac]` 提交才跑 Mac：导出通用二进制、临时签名，直接跑导出的 app（`--desktest`、Metal 16:10 截图、跑分、正常启动要出现“进入主菜单”），出 `mac-app/ApexDrift-mac-lite.dmg`。下载后复制到 `ApexDrift_Packaged\Mac\ApexDrift-mac-v2.11-lite.dmg`。`--desktest`（真实按键事件测操作和设置页）在 Linux preview 里每次都跑。
- `[apk]` 提交才跑安卓（ubuntu）：gradle 导出 arm64 APK → `apksigner verify`、`aapt2 dump badging`（包名、最低 API 29、只有 arm64-v8a、只有 VIBRATE + INTERNET 权限、桌面入口）、体积 < 200MB → 解出 APK 的 `assets/`，用 Linux 版 Godot `--main-pack assets/assets.sparsepck` 加软件 Vulkan 跑截图 → 另导一个 x86_64 测试包在 API 34 模拟器（SwiftShader Vulkan）里冷启动、按返回键，看游戏日志（Vulkan 初始化、进菜单、首帧画出、刷新率申请的 Java 调用、返回键只提示不退出）。**模拟器测试不稳定、未作为门槛**（`continue-on-error`，结果在 `android-logs/emulator/`）：模拟器截屏多为黑屏或旧帧，不能当画面证据；画面以 Linux 跑 APK 里的 pck 截图为准。
- 手动触发 workflow 时 iOS 和安卓都出。Windows 上不在本机运行 Godot（权限不允许），全部在 CI 上跑；`scripts/ci-run.sh` 推送并等构建、下载产物到 `out/<run_id>/`。

## 当前状态
- Mac 最新包：run 46397845664（2026-11-30），dmg 约 138MB，bundle id `com.adamdashen666.apexdriftlite`，CI 全绿；还没在真 Mac 上开过。
- 暂停菜单里换页画面不更新（time_scale=0 不重画）已在 `ui.gd` 修好，但下面这个 iOS IPA / 安卓 APK 是修之前出的，要带 `[ipa] [apk]` 重出才有修复。
- 最新包：run 46284125056（2026-11-29，提交 2ae707e = v2.11 + 局域网联机；之后的提交只改测试和文档）：iOS 未签名 IPA 约 99MB（`out/46284125056/ios-app/`），安卓 APK 约 152MB（versionCode 31，调试签名，权限 INTERNET + VIBRATE，`out/46284125056/android-apk/`）；三个任务全绿，LAN host / join 测试通过，macOS Metal 截图正常。首个 iOS 包是 run 45689037016。
- 局域网联机 CI 数值（无界面，和 Python 参考实现互联）：房主每秒发出 29 条车辆记录（应 30），最长一帧 17ms；Python 的假车按网络位置还原 27–30 m/s、半径 60.0m（坐标换算对）；撞停着的别人车：16.4m/s 撞上被挡停、竖直速度 ≤0.33m/s（没被撞飞）。截图步骤里那一遍是软件 Vulkan、约 4 帧/秒，每秒只能发约 4 条，不作数。修过的坑：找房间的 /24 扫描太快会让整个游戏每 3 秒卡 2.7 秒（见 net.gd `_tick_browse` 注释、important.md）。
- 已同步到 Windows v2.10：拟真档回到 v2.5 的做法 + 甩过约 93° 后倒着滑，设置页去掉“牵引力控制”，帮助页拟真说明与 Windows 同文（分两行）。v2.6 的另两个修复移动版不需要：复位 bug 是 UE Chaos `ResetVehicleState` 特有的（移动版没有 Chaos、没有手动挡），第 4 张地图卡移动版本来就能点；两者都有测试。DLSS 不适用。
- 拟真档 CI 数值（APEX GT，训练场平地）：0-100 2.44s、S60（定速）/S120/S180 侧滑 1.0°/0.5°/0.2°、55km/h 全油门满舵 1.0°、150km/h 全刹 0°；100km/h 手刹甩到 40° 全松：最大 71° 后转回朝前；110km/h 甩到 141° 全松：倒着滑满 4 秒（Windows 也是 4 秒）；甩起来只给油门+满舵：维持在 75° 以内不转圈；按住手刹满舵 2.5s 转 682°（记 360 两次）；三辆车手刹+满舵 0.9s 甩过 130–162° 后都稳在倒着滑（172–177°）。
- v2.11 车辆 / 空中 / 游乐场 CI 数值：空中 0.4 秒偏航 70→70°/s、俯仰侧倾 55→5°/s；拟真手刹甩到 45° 起跳腾空 1.19s，滑动不断、空中横摆 203°/s 保持、落地接着滑。游乐场 8 项（定速开，到时还在空中就等落地稳住再判）最高高度 移动版 / Windows：翻滚环 22.1 / 21.8m（转过顶）、巨跳12 25.2 / 17.3、巨跳34 66.3 / 64.4、高台42 51.1 / 49.2、墙骑弯 12.9 / 12.0；长半管两边都只在管底直开；大碗池两边都开上北侧碗壁后沿碗沿骑（竖直 0.35 / 0.39）；越野环起点在 2.1m 高的土地上（UE 测试按 0.45m 放，车在土地网格底下开、单面碰撞穿出去，那一项 UE 没测到路面），移动版改成先打射线放到地面上后：翻过 4.4m 土包、腾空 1.9s，90km/h 开出土地区不翻。
- 安卓 v1.0 已交付（最终绿灯 run 45824639448，APK 在 `out/45824639448/android-apk/`）：APK 约 138MB（其中 libgodot_android.so 71MB 不压缩存放），versionName 1.0，最低 Android 10（API 29），target 36，只有 arm64-v8a，权限只有 VIBRATE，横屏 userLandscape，gradle 构建。
- 安卓签名：默认每次构建临时生成调试密钥库（`androiddebugkey`/`android`），**签名每次不同，覆盖安装前要先卸载旧版**；仓库若配了 `ANDROID_KEYSTORE_BASE64` / `ANDROID_KEYSTORE_PASSWORD` / `ANDROID_KEY_ALIAS` 三个 secrets 就用用户证书（用户自己运行 `scripts/set-android-signing.sh` 设置）。versionCode = 构建序号。
- `perf.gd`：动态分辨率 → 到底还掉帧就逐级关 MSAA、再降分辨率、关阴影；低电量锁 60 时自动按 60 跑。
- 每帧约 140–330 draws、9–19 万三角。CI 的 macOS 虚拟机（Apple 虚拟 GPU，关垂直同步，约 1.39M 像素的 3D 画面）平均 97–216fps，机器波动大，只能看趋势，不代表 iPhone。

- 随机效果 50 个（`chaos.gd`，`--chaostest` = `Chaos.run_test(main)`）、v2.12 撞墙（`car.gd`）、`physics_tests.gd`（`--autotest` 里 `PhysicsTests.run(main)`）已接进 CI。CI 第一轮 run 46869889437（日志 `out/46869889437/preview/test.log`、`chaos.log`）：全部编译通过，autotest 5 项失败、chaostest 54/56。第二轮前已改、**还没在 CI 验证**：
  - 3 秒加速（Fuji 70 / Kuroshio 68）：起点就在弯口，不打方向直冲约 45 米撞外侧护墙，v2.12 撞击扣速 / 失速压到 70 左右（离线模型 68/69）；不是复位残留失速（所有复位都走 `teleport` → `reset_state`，现在车不在场景树里也清）。测试在竞速图上改成沿赛道打方向（`main.gd` `_drive_track`；游乐场没护墙，照旧直线），阈值 85 不变。
  - 20° 坡道翻车（最小竖直 0.06、出来 42 km/h）：推测坡顶棱边 / 车底擦碰被当成撞墙（扣速 + 失速 + 起飞），`_wall_kind` 加了车底 / 正离开过滤；测试消息加了撞击 / 起飞 / 墙接触 / 最长失速诊断，第二轮看它们是否为 0。
  - 火箭 591（要 > 736）、跳跳车第一下 0.16 m：放车只给水平速度，测试直道是 4% 下坡，车先飞 0.8 秒、跑步机挪回后再飞 1.4 秒，空中没有推力；跳跳车按键时还没着地，按设计不跳（第二下才跳，落在量的窗口外）。放车 / 瞬移速度改沿坡度（`Chaos.dir3`，运行时的回溯 / 传送 / 交换也是）；跳跳车测试等着地再按，并检查第一下就跳。
  - 贴墙用时阈值 1.10 → 1.05（协调方定）；`_corner` 起步速度也沿坡度（各起点 1–7% 下坡，216 km/h 水平给速度要飞 0.3–0.9 秒，正常线刹不了车）。Momiji 高速那遍 216 → 150 km/h（`ENTRY_OVERRIDE`：216 的起点落在最急弯前 S 弯的右弯里，27 米后半径约 80 m，任何走线都刹不住；150 时离线估算拿墙当刹车 1.12 × 正常线、贴墙 1.35 ×）。
- 贴墙测试设定：最急弯，100 / 216 km/h（Momiji 100 / 150）从“弯前 30 米 + 刹车距离”起步；离线估算贴墙出弯车速是正常线的 0.61–0.66、用时 ≥ 1.18 倍（最紧 Kuroshio 216）。拿墙当刹车（朝弯心打方向、全油门、从不刹车）是用户要求“加强撞墙惩罚，阻止无脑直线加速”的回归测试（要比正常线慢）：离线估算 1.07–1.35 倍（最紧 Fuji 216；CI 第一轮 1.02），决定性的撞击是 hit 17.5–22，所以靠 hit > 10 的加项，光调封顶没用。鱼眼 = 当前水平视野（Cam 按车速算的）+ 35°，最多 150°，每帧按宽高比换成竖直 fov；改过的 fov 在下一帧 Cam 算之前还原（`_pre_cam`，导演镜头是在当前 fov 上插值的）。

## 未覆盖
- 局域网联机只在 CI 上和 Python 参考实现互联过（同一台 Linux 机器），没在真 iPhone / 安卓和 Windows 之间试过；iOS 没有多播权限，收发不了广播，靠 /24 单播扫描和手动输入 IP 找房间（理论上够用，未实测）。
- 移动版给油时不算风阻（只有松油门才有 −1.2−0.0009v²），部分油门（手柄半按）会一直慢慢加速到极速，Windows 版会稳在某个车速；牵涉手感，没改。
- 拟真档手感没在真机上试过。甩起来只给油门+满舵维持的角度移动版是 75°，Windows 写的是约 50°（同一套力矩公式，轨迹 / 车速模型不同），没调。
- 没有真机：120fps、重力感应、震动、手柄、声音、发热都没在真机验证；A13 以上走的 Metal 参数缓冲路径 CI 上也跑不到（虚拟 GPU 是 Apple5）。
- 安卓同样没有真机：高刷申请（`Surface.setFrameRate`）、关掉 Swappy 后的帧节奏、刘海安全区、180° 翻转后的重力方向、震动强度都只在代码层面和模拟器里走过。
- 首次启动要在设备上编译着色器（虚拟机上约 40 秒，之后不到 1 秒），没有做导出时预编译（shader_baker 需要把材质改成资源文件，且没有真机可验）。
