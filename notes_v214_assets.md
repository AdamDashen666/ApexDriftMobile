# v2.14 assets-godot 交接笔记（地图素材流水线、地形 / 树分块、天空 / AO / 路面法线）

分支：移动版 `v214-assets`（本目录），素材脚本在 UE 工作目录 `ApexDrift_wt/assets` 的分支 `v214-assets`（`Tools/mobile/build_maps.py`、`write_imports.py`）。
重新导出：`python Tools/mobile/build_maps.py <game/assets> data Fuji Momiji Kuro Train tex sky`（Python 3.11，有 scipy；约 1 分钟），再 `python Tools/mobile/write_imports.py <game>`。
`atlas` 这一步要先跑 `build_flora_props.py`（出 `_imp.png`），这次没动树的图集，不用跑。

## 数据格式（别的代理在用，改之前先说）
- `maps/<图>/height5.bin`：规格14 §2.1，小端 float16，第 j 行第 i 列 = UE (x0 + 5i, y0 + 5j) 的地形高度（UE z 米）；`map.json` 的 `hgrid` = `{x0, y0, dx: 5, nx, ny, file}`。
  覆盖整个 UE 近景地形方块（= `area` 外扩 60 m，比 `area + hard_m` 大 20 m）：富士 601×601、红枫 559×559、黑潮 389×341（扩到和 UE 一样的 1940×1700 m）、游乐场 801×801。
  - 路下的地形已经压到路面以下：按 Godot 高度图的三角化（每格对角线 (i+1,j)-(i,j+1)）逐点查导出的路面三角形，能开的路面（±9.9 m）比地形至少高 12 cm；float16 一律往下取整。路肩外坡（9.9–11.6 m）允许地形盖上去（填成浅沟，没有台阶）。
  - float16 精度：256 m 以上 0.125 m、512 m 以上 0.25 m，都在远离道路的陡坡上（缓坡且 ≥ 256 m 的格点 < 0.2%），路附近 ≤ 3 cm。
  - 游乐场：场地平台（边界外扩 2 m、顶面 0）下面的地形压到 −0.14 m（和场外一圈的地形一样高，平台边是 UE 那样的 14 cm 台阶）。
- `maps/<图>/terrain_lod.bin`：远处 10 / 25 / 50 m 三级的高度（float16，同样按行存，`map.json` 的 `terrain.lods[k] = {f, nx, ny, off}`，第 c 个点在 5 m 网格的 min(c·f, n−1) 处）；路下额外压低 30 cm，只给画面用。
  `terrain.aabb` 每块（50 格 = 250 m，行优先：块 (a, b) = 第 b 行第 a 列）各级合起来的高度范围；`terrain.skip` 不画的块（游乐场场地下面）；`terrain.hmin/hmax`。
- `maps/<图>/trees.bin`：全部的树（不再按离赛道取舍），每棵 8 个 float32：x, y, z（UE 米）、yaw（弧度）、scale、树种（GameData.TREE_ORDER）、变体、远处保留（0/1）。`trees_near.bin` / `trees_far.bin` 删了。
- `data/checkpoints.json`：主工程 `Tools/net/checkpoints.json` 原样拷来（`data` 这一步；合并时以最新的为准，race-godot 也拷同一份）。
- `maps/<图>/obstacles.json`：场景代理生成 `RawAssets/Maps/<图>/obstacles.json` 后重跑那张图就会拷进来（现在四张老图都还没有）。
  导出时逐条对“画没画”：树干对树（全部画了），长方体按 `kinds`/`box_k` 对移动版本来就画的道具；没画的写进 `map.json` 的 `obs_vis`（`cyl` / `box` + `box_kind` / `cont` 集装箱），world.gd 用简单外形补画（集装箱用自己的箱子网格，其余按网格名上色的长方体 / 圆柱）。黑潮有障碍表后不再随机摆集装箱。
- 护栏 / 墙 / 水泥墩碰撞带（规格14 §2.3，场景代理出 `SM_<前缀>_RailCol.glb`、`SM_Train_BarrierCol.glb`）：有就原样放进 map.glb（节点 `Col_*`），world.gd 只建碰撞不画；黑潮有 `props.json` 时护栏只画留下的。现在这些文件都还没有。

## 合并时要注意（和 gfx / race 两路的 world.gd 改动）
- World 自己**不定义 `_process`**（gfx 那一路加了 `_process` 跟雾）：树的近处低模由 `follow()` 触发（main 每帧调）。
- gfx 的 G8 `lod_trim` 按“直接子节点里 visibility_range_begin > 0 的”缩可见距离：地形块和树都放在容器节点（`TerrainLOD`、`Trees`）下面，不会被它缩乱（地形四级靠距离互补，单独缩一级会重叠）。
  树的低模距离改为读 `world.lod_k`（按名字读，`_lod_k()`），gfx 那边不用改；`tree_lod0` 里的近处低模没有 visibility_range_end，被它乘也没影响。
- gfx 的地表散布（scatter.gd）读 height5.bin，向下打射线时只认 `"terrain"` 组：`terrain_body` 已加进这个组。
- race 的 `Car.is_road_hit` 看碰撞形状 / 碰撞体的 meta `road`：地形、护栏碰撞带都没有这个 meta = 越野；race 那边 `_collision` 里给路面 / 平台 / Solid_ 加 `set_meta("road", true)` 的改动和这里给 body 起名、记 `road_body` 的改动在同一个函数里，合并时两边都留。
- race 的掉落判定用 `World.terrain_height(x, z)`（has_method），已提供。
- CI：`.github/workflows/build.yml` 的 iOS 任务里加了 “Bench A/B vs main” 一步（只在 `v214-*` 分支上跑，和 main 交替跑分两轮）；合并后要在 main 上比 v2.13，可以改成按 tag / 提交号取基线。

## CI（2026-12-03，本路最后一次，run 47110743046，提交 e3c143b）
- 导入 + 编脚本过；chaostest 89/89、itemtest 29/29、guardtest 6 项、cartest 过。
- autotest 2 项不过：`拿墙当刹车` 红枫 100 km/h（用时比 0.87）、黑潮 216 km/h（0.94）。原因是弯道上有了场景代理的真实护栏碰撞带（wall_body），测试车先撞上真实碰撞带、没被扣速（最低车速 = 入弯车速）。
  这组测试归 race 那一路（规格14 §1.15 要改成测试里自己立墙）：测试里调 `world.set_walls_enabled(false)` 关掉真实碰撞带再立虚拟墙，测完打开；另外“撞真实碰撞带不扣速”本身也要 race 那边查 car.gd 的判墙。
- 截图（软件 Vulkan）：地形分块、全区域的树、离路 12 张都正常；`[APEX] offroad` 12 处车和地形高差 −0.02…+0.01 m、四轮着地（地形碰撞和 terrain_height 一致）。
  `off3_1`（游乐场南边 45° 的坡上车头朝下坡）追车镜头钻进了山体（从山体里面往外看，地形背面不画，看到下面的湖面）：cam.gd（ui 那一路）要按 `world.terrain_height` 把镜头抬到地形以上。
- 截图那一遍的 lanshots（软件渲染约 4 帧/秒，倒计时 / 等 Python 车超时）、chaosshots 3 项“不算数”的失败，没和 main 对比过。
- 三角形：截图里富士 17.8–20.8 万、红枫 19.9–26.6 万（树林里离路）、黑潮 15.0–17.1 万、游乐场 16.6–20.2 万，draws 137–340（v2.13 是 9–19 万三角、140–330 draws）。iOS / A/B 跑分这次没跑到（前一步失败就跳过了）。
  帧数不够时先调：树的低模距离 92 m（`_trees` 里的 `tree_lod`）、中格距离 800 m（`mid_r`）、远格保留比例 0.55（build_maps.py `trees_all(keep_far)`）。

## world.gd 给别人用的接口
- `world.terrain_height(x, z)`：Godot 坐标的地形高度（和碰撞同一套数据、同一种三角化），不在网格里返回 NAN。
- `world.terrain_body`（地形，meta `offroad` = true）、`world.road_body`（路面 / 平台 / Solid_）、`world.wall_body`（护栏碰撞带，meta `wall`）：三个 StaticBody3D，都在第 1 层。越野判断（§1.8）按车轮射线打到的 collider 分。
- `world.set_tree_lod(d)`：近处低模距离（默认 92 × dist_mul）；`world.set_walls_enabled(on)`：测试里临时关掉护栏碰撞带。
- `world.hdata` / `hg_*`：高度网格本身。

## 实现要点（不看代码不容易知道的）
- 地形碰撞：一整张 HeightMapShape3D。Godot 4.7.2 的 Jolt（`modules/jolt_physics/shapes/jolt_height_map_shape_3d.cpp`）只要宽 = 深 ≥ 4 就建真正的高度场，不要求 2 的幂（Jolt 自己把边补到块大小 2 的倍数，补的点无碰撞）；宽 ≠ 深退回三角网格。所以长方形的图（黑潮）补成正方形（补的部分在 y > 780，比赛区域外）。
  格距靠节点缩放：数据存 1/5 高度（`update_map_data_from_image(img, 0, 0.2)`）、CollisionShape3D 等比缩放 5——Jolt 在形状自己的坐标里判“有效边”，不等比缩放（5,1,5）会把坡度放大 5 倍、平缓处的边也当成硬边。
- 可见地形：每级一个共用网格（`_grid_mesh`），块节点只是位置不同；顶点高度在 `Mats.TERRAIN` 的 vertex() 里 texelFetch 高度图，块在数据边外的顶点收到边上；四级的 MeshInstance3D 用同一个 custom_aabb，visibility_range 互补（300 / 600 / 1300 m，乘 dist_mul，margin 0——有 margin 时刚建出来的块在过渡带里会两级都不画）。可见距离按包围盒中心的三维距离算。
- 树：近处低模每种一个 MultiMesh，镜头每走 12 m 重选 104 m 内的树（`_process`，process_priority 200 排在镜头后面）；中格 256 m 是全部树的 impostor（中心离镜头 800 m 内），远格 1024 m 只画 55%（游乐场 50%）放大 1.12 倍，逐棵画到 1500 m。
  互补靠 impostor 着色器（运行时在 `Mats.IMPOSTOR` 的 vertex() 开头插代码，原文不动）：中格收掉离 `near_c` < `near_r` 的实例；远格收掉“所在中格可见”的实例（中格包围盒中心的高度统一放在 `mid_y`，着色器用同一个点算）和 1500 m 外的。镜头位置用 `MAIN_CAM_INV_VIEW_MATRIX`（阴影那一遍也是主镜头）。
- G2：天空反射源 `sky/<名>_rad.png` = 1024×512 RGBE（Godot 把 .hdr 原样存成 RGBE9995、每张进 pck 2 MB；PNG 0.23–0.52 MB），无损导入（write_imports.py 特判 `_rad.png`），`Mats.SKY` 立方图分支 texelFetch 解码 + 手动双线性。手机辐射度贴图还是 128（`set_weather` 里的 `radiance_size` 归 gfx 那一路，规格 G2 要 256）。
- G3：路面 / 路肩顶点色 = 烘焙 AO（树冠下 −42%、护栏脚 0.70），着色器 `pow(COLOR.r, 2.2)`；`ground.jpg` 乘地形天空可见度（16 个方位最大仰角，线性 0.35 + 0.65·V^1.5）。
- G6：`tex/asphalt_n.png`（R 细节、G/B 法线 X/Y，OpenGL 约定，源图 asphalt_04 nor_dx 绿通道取反），ASTC 高质量；路面着色器 `NORMAL_MAP`，标线 / 积水 / 冰面处更平；平场、标线只用 R。采样器数量没变。

## 状态 / 待办
- 四张老图已按场景代理 2026-12-03 08:00 的数据导出（obstacles.json、RailCol / BarrierCol、只留危险段的护栏、红枫修过断崖的地形和重撒的树、黑潮新 height.npz / props.json / SM_Kuro_Far 远景）。
  场景代理还在修观察点，最后以它的回报为准：数据再变就重跑 `python Tools/mobile/build_maps.py <game/assets> data Fuji Momiji Kuro Train` + `write_imports.py`（约 1 分钟，日志里会打路面比地形高多少、障碍补画了多少）。
- 黑潮的仓库、维修区、看台、龙门架、起重机脚移动版没有模型，按障碍表用上色的长方体画；悬崖 / 礁石 / 大石头用包住碰撞盒的凹凸石头网格。要好看得把 UE 的源网格（`RawAssets/Models/{overhead_crane,coastal_cliff_*,boulder_01,coast_rocks_05}` 等）减面转成移动版道具。游乐场的 30 座灯塔同样是长方体柱子。
- 2026-12-03 起按用户要求本路不再推 CI：截图（含离路 `off<图>_<k>.jpg`，日志 `[APEX] offroad` 打车和地形的高差）、`--bench`（多打三角形数）、A/B 跑分、包体积对比合并后统一做。
- 包体积（估算，没出包）：map.glb 去掉地形网格 −约 9 MB，height5 + terrain_lod +约 3 MB，trees.bin（全部的树）+约 1.3 MB，obstacles.json 四张 3.1 MB（压缩后约 0.9 MB），天空 PNG +约 2.6 MB → APK 大致持平（−2 ~ +1 MB）。
