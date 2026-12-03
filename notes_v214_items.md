# v2.14 道具 26–45 / 随机效果 81–100（移动版，items-godot）交接

分支 `v214-items`（已合并 `v214-race`；只在本地提交，不推、不跑 CI）。全部还没编译、没跑测试：按用户要求合并到 main 后统一编译、统一测。

## 状态
- A、B 段都写完了：道具 26–45 + dud、随机效果 81–100 + box_tag 全部有实现和测试用例（--itemtest / --chaostest；房主账本的离线用例在 `ItemTest214.host`）。
- 新道具 / 新效果的联机 lantest 没加：Python 参考端还没有它们（这一路不能改 `tools/net/*.py`）。

## 文件
- 数据：`tools/net/items.json`、`chaos_effects.json`（content "2.14"；必须和 UE 版逐字节一样）→ `scripts/gen_item_table.py`、`gen_chaos_table.py` 生成 `game/scripts/item_table.gd`、`chaos_table.gd`。UE 的 `Tools/net/gen_chaos_table.py` 表头注释要和这边一致。
- 道具：`items214.gd`（Items214，`Items.x`）、`items214b.gd`（Items214B，`Items.x.b`：后悔药 / 子弹头 / 滑索 / 全地形，含画面）、`item_fx214.gd`（A 段画面）、`net_items214.gd`（NetItems214，`Net.n214`：房主账本的 v2.14 部分）、`item_test214.gd`。
- 随机效果：`chaos214.gd`（Chaos214，`Chaos._c2`）、`chaos214b.gd`（Chaos214B，`_c2.b`：岩浆 / 海啸 / 小黄鸭）、`chaos_test214.gd`。
- 钩子（都标了规格14 注释）：items.gd、net.gd、car.gd、chaos.gd、chaos_world.gd、item_test.gd、chaos_test2.gd；B 段另有 puppet.gd（`it_wheels`）、race_area.gd（水面支撑时不算落水，2 行）。不改 project.godot（native 号不变）：全局着色器参数 `lava` 由 `Chaos214B.ensure_globals()` 在启动时用 `RenderingServer.global_shader_parameter_add` 加。
- car.gd 的 B 段状态：`it_auto`（1 子弹头 / 2 滑索）、`it_lock_v/dir`（`_lock_step`）、`it_zip/it_zip_v`（`_zip_step`）、`at_on/at_grip`、`water_top_it/cx`（水面支撑：悬挂射线穿过水面就当打在水面上）、`water_wheels`、`lava_wheels`、`teleport(..., w)`。

## 决定（另外两端要对上的）
- 内容版本：race 已把 `Net.CONTENT` 改成 "2.14"，Python 参考端仍是 2.13（`main._lan_py` 跑 lantest 时把它换成 Net.CONTENT）。表检查 = json 和表都是 "2.14" 且 ≤ Net.CONTENT。
- 协议字段：手套 / 风扇 `side` ±1、回旋镖 `v`（0–200）、奶牛群 `seed`（int）；粘弹引爆 `det {ref}`；反射镜由被打的一端判定，发 `reflect {ref, from, item, p}`，房主合成一条 `refl: 1` 的使用事件转发（记 fwd 防反射链重复）；后悔药 / 滑索的 `use` 带 `p`、`q`。
- 偷 / 恶作剧：房主给偷的人发 `give`（box −2），恶作剧把对方的道具换成 dud；房主对被偷道具给一次性 grace，客户端 `give_filter` 只过滤偷之前发出的拾取（box ≥ 0）。活体道具箱摸到 → `give`（box −3）+ 内部效果 `box_tag`。
- 房主核对（和 UE / Python 对过）：后悔药的 p 离他最新记录 < 15 m + 0.15 × 车速、q 离他 0.4–5.5 秒前某条车辆记录 < host_tol（`n214.pos_log`）；滑索 |q − p| ≤ max_m + 5，读得到门表时 q 离他下一个门（按最新记录的进度；还没出发 = 门 0）水平 ≥ stop_m − 5。按宽限 / 竞态照收的 use 也照常做已冲线、后悔药、滑索这几项核对。客户端查房主的这几条没做（v2.13 的 HostWatch 也没做道具事件核对）。
- 恶作剧的竞态（三端一起修）：房主 4 秒内对他发过恶作剧，账本是真道具、他用 dud，或账本是 dud、他用真道具 → 照收、账本记成用掉了、不记分（`NetItems214.prank_race_ok`，用例在 `ItemTest214.host`）。
- 风车阵的横杆：免疫的（子弹头 bit5 / 幽灵道具、无敌星、地狱火、侧闪的无敌）直接穿过去，不推、不算冷却；立柱照撞墙算。
- 子弹头直接用 `ghost_t` 点 bit5（不碰撞、免疫、不捡箱子，同幽灵道具）；后悔药回去后进度接着存的进度算（`RaceGates._put_prog`，同 race 的挪车规则）。
- 安全气囊：`bag_t` 期间 `_launch` / `_wall_penalty` 不生效，撞墙 / 撞车走 `_bag_bounce`。

## 规格没写清、移动版的选择（转 items-ue 对齐）
- 风车：θ=0 沿柱子处样条切线，俯视逆时针为正；立柱不是碰撞体（消掉朝里的速度 + `hit_barrier(into × post_k)`，0.5 秒一次）。no_place：先顺延，再按顺延后的位置判离门 0 是否 < gate0_m；顺延后离前一根摆了的 < spacing / 2 也不摆。门 0 位置 = 本端样条的 `cp.gs[0]`。
- 倾斜世界开始时也从 0 余弦过渡；竹蜻蜓照字面会冲过天花板再振荡，改成目标爬升速度、最后 fade_m 减到 0（测试放宽到 8–10.5 米）；静电 bit2 用 bit_s 0.4 秒。
- 碰碰车偏航随机；环绕镜头逆时针、从车后开始；转播镜头先右后左；眩晕变焦从 fov_min 开始；第一名 = 没跑完的人里 ROOM_STATE 名次最好的；大换车抓地比 < 1 按冰面；效果结束后才到的 box_tag 照样画、照样减速。
- 子弹头瞄准用的“自己的样条位置”：在路附近用最近样条点、路外才用进度换算（同 ChaosWorld._my_s；正式数据只有 2 个门，进度换算的位置和车实际在哪差得远）。
- 滑索：钢索 = 车中心上方 hang 米 → 门中心路面上方 hang 米；T 离门中心“水平”stop_m 米（这样房主的“水平 ≥ stop_m − 5”稳过）；挡没挡 = 相邻采样点连线 + 每点往下 clear 米 + 车顶到起点。§8.5 的“到门前 25 ± 3 米落地”按松开的位置量：松开后以 0.85 × 极速往前掉 4 米，真正着地要再往前 60–80 米（可能已过门），规格要确认。
- 岩浆：bit_s 0.6 > tick_s 0.5，烧着时 bit2 是一直亮的（规格写“一下一下亮”），测试改成数“烧了几下”。地面变色要地形 / 地面 / 草的着色器读 `global uniform float lava;`（素材 / 画面那一路；这边只在运行时注册了全局参数，另画火星、车上的火、暖色的雾）。
- 海啸：横向速度“每秒衰减 lat_damp”按 × (1 − lat_damp)^dt；没给 s 时用自己的进度 − behind。
- 全地形 / 小黄鸭：压在水面上的车轮按路面算；水上极速倍率按压在水面上的车轮比例插值；同时开着两个时倍率相乘。

## 要别的路做的
- items-ue / Python：同上的选择对齐；Python 补新道具、新效果、`--steal-race`、`layout --json`（风车阵 / 倾斜世界 / 牛群），之后加新道具的 lantest。
- 素材 / 画面：地形、地面、草的着色器读全局参数 `lava`（0–1；运行时注册，见上，Chaos 在 main._ready 里建、早于加载地图），草和地表散布在岩浆时隐藏。
- 合并到 main 后统一编译、跑 --itemtest / --chaostest / --racetest / --lantest。
