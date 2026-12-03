# v2.14 race-godot 交接笔记（移动版比赛逻辑：去空气墙 + 按顺序过检查点）

分支 `v214-race`（worktree `.wt/race`）。规格 `Tools/SPEC_v2.14.md` §0、§1、§2.2，代码注释写“规格14 §n”。
只在 CI 编过一轮（见“测试”），其余改动没编译过，合并后统一编译、跑测试。

## 结构（新文件）
- `checkpoints.gd`（Checkpoints）：读 `res://assets/data/checkpoints.json`（= UE `Tools/net/checkpoints.json` 原样拷贝，UE (x,y,z) → Godot (x,z,y)），
  `for_map(id, track)` 挂到 `Track.cp`。门对到本端样条（s_k，±60 m 找最近点再投影）、R_k / seg_k / u_k、过门几何（线门 / 点区）、
  进度 ↔ 样条位置、比赛区域 / 干区 / no_place。门数、位置全看数据（通用 K）。
- `race_gates.gd`（RaceGates，`score.race`）：自己车的门状态机（START / GATE / LAP / EARLY / SHORT）、路线米进度、复位 `put`、
  挪车 `warp_s` + `warp_done`、swap `take_over`、逆行 / 错过门。
- `race_area.gd`（RaceArea，`main.area`）：出界 5 秒 / hard_m、落水（阻力 + 1 秒）、floor_z、低于脚下地形 5 m；main `_area_tick` → `_auto_reset`。
- `race_hud.gd`（RaceHud）：箭头 + 距离、错过门 / “还没到折返点，这圈不算”、出界倒计时、小地图门点、帮助一行。
- `gate_marks.gd`（GateMarks）：下一个 / 下下个门的柱子 + 高光柱（无碰撞，hidden 点区不画）。
- `obstacle_pool.gd`（ObstaclePool）：`assets/maps/<图>/obstacles.json` → 自己车 60 m 内的预建圆柱 / 长方体碰撞（层 1，无 road 元数据）。
- `race_test.gd`（RaceTest，`--racetest`，CI 在 autotest 后面一步）。

## 给别的路的接口
- `Score.race_lap(sec, lap_no)`：只在竞速模式按门计的圈发（ui-godot 的竞速最快圈新键接它；`lap_done` 照旧任何模式都发）。
  单机竞速 = `score.laps_total = 3`，Score 自己开检查点（`race_check`：laps_total > 0、不是游乐场、有门）。
- `main.route_m()` / `route_min()`：L_route / L_min（没检查点数据退回样条长）；`score.route_len(track)`；`net.track_len` = L_route、`net.track_min` = L_min。
- 地形：`World.terrain_height(x, z) -> float`（Godot 坐标，没数据 NAN；素材那一路已实现，`has_method` 判断，没有时只看 floor_z）。
- 路面判断（§1.8）：`Car.is_road_hit` = 碰撞体或碰撞形状带 meta `road`。`main._race_world_setup` 给 `world.road_body`（素材那一路的路面 / 平台 / Solid_ 体）
  打 meta；老 world.gd 在三个形状上打。以后新加的桥面、隧道底、城市街道、广场都要进 road_body 或自己打 `road` 元数据，否则算越野。
- 越野参数：`cars.json` 的 `off_grip` / `off_drag`（默认 0.72 / 1.6，`Car.OFF_GRIP/OFF_DRAG`）；`Car.road_wheels / off_wheels / offroad_t / in_water`。
- 路面半宽 `Track.ROAD_HW = 8.95`（摆放用）；`car.wall_lat` 游戏里恒 0，只有测试立虚拟护墙。

## 偏离规格 / 要拍板的
1. `RaceGates.WARP_KEEP_PROGRESS = false` = 规格原文（挪车 / swap 后 b_ref 重取，进度回到 R_k）。正式数据只有 2 个门、段很长：
   往前瞬移进度反而掉到 R_k、名次掉一大截，连续挪车更怪。建议三端一起改成“进度接着新样条位置”（改常量为 true 即可，UE / Python 同改）。
2. §1.13“错过门”按规格原文（进度换算的样条位置超过下一个门 60 m）永远不会触发（进度在过门前封顶）：实现成“路附近时最近样条点超过 60 m”。
3. 在路附近：离中线 12 m，车轮压在路面上时 20 m（黑潮样条在发夹里偏离路面中线 8 m）。
4. 开始时车已在门 0 前 60 m 内、门宽以内 → 当作已出发（数据保护；正式数据发车格都在门 0 后，`_data_check` 会查）。
5. 赛道机关“只画 ±400 m”：在路上用最近样条点、路外用进度换算（只影响画面）。
6. 规格写“第 59 字节 bit7 着地”，实际是第 1 字节 flags 的 bit7（`Net.F_GROUNDED` = 128）。
7. `items.json` / `chaos_effects.json` 的 content 还是 2.13（归 race-ue）：两张表的检查改成“json == 表 且 ≤ Net.CONTENT”。
8. 联机测试的 Python 参考端还是 2.13：`main._lan_py` 用 `python -c` 引导把参考端的 CONTENT 换成 `Net.CONTENT` 再跑（参考端升到 2.14 后什么都不换）。
9. 本机裁判圈速下限只查按门计的圈；非竞速模式还是按样条半圈 + 过线计圈，去掉空气墙后能抄近路（不进纪录）。

## 测试（合并后在 main 上统一跑）
- `--racetest`：假门的过门 / 计圈 / 漏门 / 掉头 / 飞过 / 高速跨点区 / 15 秒 / 传送不算；进度连续、≤ 1.18 × 距离；区域 / 干区 / no_place；
  各图数据（门对样条、发车格在门 0 后、进度↔样条来回一致、道具箱 20/50/80%）；黑潮自动驾驶 3 圈（冲线进度 = 3 × L_route、违规 0）；
  各图抄近路直线（事件、违规 0）；飞坡加速不报；越野极速 70–75%（默认参数的车）、路面板不降速、35° 陡坡车速检查不报；漂移计分 2 轮在路面、
  全越野 1 秒结算；富士复位（发车前 / 门 0 / 最后的门）、出界倒计时 + 取消、hard、落水（有地形时放最深的水底）、掉落、翻车、过门 0 完成一圈、
  小地图缩放；挪车不跨门 0、越过 / 退回门、挪车后进度、大炮瞄门；碰撞池 60 m。
- 改过的老测试：autotest（乱开 / 撞墙、PhysicsTests 贴墙临时立虚拟护墙）、chaostest（tp / swap / 黑洞 / 龙卷风 / 大炮 / 跳伞按进度换算）、
  itemtest（瞬移 / 时光弹）、guardtest `ref_lap`（按门伪造一圈）、cartest（测试路面打 road）、lantest 道具两项（dist0 按路线米）。
- CI：推过一次（ace9b29，run 47110761532）只到 Import 步：4 处编译错误已修（`Geometry2D.get_closest_point_to_segment`、`RaceGates._set` 和 Object._set 重名、
  referee 里 `sc` 重复声明、main `why` 显式类型），之后按规则不再推。
- 地形接入后测试摆放已考虑：出界 / hard / 翻车平台按 `terrain_height` 抬到地形上方；富士区域边上地形 370–410 m。

## 合并注意
- `world.gd` 归素材那一路：我只在三个碰撞形状上加了 `set_meta("road", true)`；以他们的 `_collision` 为准，meta 由 main 补在 `road_body` 上。
- `main.gd`：load_map（wall_lat 0、bounds 清空、cp、area、`_race_world_setup`）、`_physics_process`（碰撞池 tick、`_area_tick` 换掉老的 −40 m 掉落）、
  reset_car（竞速 → `_race_reset`）、`_tick_net`（L_route / L_min、race_check、冲线进度 × route_len）、`--racetest`、测试段。ui 那一路也动 reset_car / 菜单附近。
- `ui.gd`：`_draw_hud` 调 `RaceHud.draw`、`_minimap` 缩放 + 门点 + 车点不再隐藏、帮助加 `RaceHud.HELP_LINE`。
- 素材那一路的 `_shots_offroad` 用 `St.MENU` 绕开掉落复位，和 `_area_tick` 只在 PLAY 判一致。

## 没做
- 落水水花效果（规格说各端自己做）。
- UE / Python 参考端、协议文档（race-ue）。
