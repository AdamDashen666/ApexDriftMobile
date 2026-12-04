# v2.14 mobmaps 交接笔记（两张新图的移动版：银岭峠 GinreiPass、星汐湾 HoshishioBay）

分支：移动版 `v214-mobmaps`（本目录），导出脚本在 UE 工作目录 `ApexDrift_wt/mobmaps` 的分支 `v214-mobmaps`：
`Tools/mobile/build_maps.py`（共用工具 + 步骤分派）、`map_ginrei.py`（`ginrei()`）、`map_hoshi.py`（`hoshi()`）。两个 map_*.py 由 build_maps.py 按它的全局 exec，直接用它的工具函数。
依据：规格14 §5、`Tools/MAPS_v2.14_plan.md` §6.6；两路建图笔记 `git show v214-snow:Tools/research_v2.14/notes_v214_snow.md`、`v214-city:...notes_v214_city.md`。

## 重新导出
`python Tools/mobile/build_maps.py <game/assets> sky data ui Ginrei Hoshi`（Python 3.11 带 scipy / cv2；约 1 分钟），再 `python Tools/mobile/write_imports.py <game>`。
第二轮（障碍模型 / 雪墙 / 山环）：富士、红枫、黑潮、游乐场、银岭峠已按 scenery 641fbc7 / e824461 的数据重导（obs_vis 全 0，富士桥墩 / 黑潮发夹弯集装箱 / 银岭峠螺旋桥墩都不在行车包络里）；星汐湾等 city 改完再导：
1. `blender -b --factory-startup -P Tools/mobile/build_props_v214.py -- <game/assets>`（Blender 5.2.2，路径见 UE 的 important.md）：PolyHaven 的石头 / 海崖 / 岸吊减面成移动版道具；
2. `python Tools/mobile/build_maps.py <game/assets> tex props Fuji Momiji Kuro Train Ginrei Hoshi`（`tex` 多出 snow_n.png，`props` 把 UE Custom OBJ 转成道具 + 40 尺集装箱三色）；
3. `write_imports.py`（snow_n.png 走 ASTC 高质量）。

## 障碍都要有模型（规格14 §8 第 10 条；2026-12-03 第二轮查的）
- int 那轮的 obs_vis 兜底：富士 0；红枫 852 块石头（boulder_01_1k 443、coast_rocks_05_1k 409）；黑潮 447 + 24 集装箱（海崖 coastal_cliff_01 156 / 02 108、大石头 84、海岸岩 63、
  泛光灯塔 14、岸吊 overhead_crane 6、维修区 SM_PitGarageBay 5、仓库 SM_HarborWarehouse 4、龙门架 SM_StartGantry 4、看台 SM_Grandstand 3）；游乐场 30 座泛光灯塔；银岭峠 1171 块落石；星汐湾 0。
- 原因都是“移动版没有那个模型”（不是名字 / 位置对不上）：移动版道具以前只转了 JapanProps 的 FBX；PolyHaven 的石头 / 海崖 / 岸吊和 UE 自己生成的 Custom 网格从没转过。
  黑潮港口那排灰白方块 = 仓库 / 维修区 / 龙门架 / 灯塔 / 岸吊按 `_obs_color` 上色的补画盒子。
- 现在：Custom OBJ（UE 厘米、Z 向上）在 `build_maps.py props()` 里直接转（坐标 = gd() / 100，这样 world.gd 的 Basis(UP, -yaw) 就是 UE 的偏航）；PolyHaven glTF 在 Blender 里减面 + 贴图按角采样成顶点色
  （核过：局部 = glTF 局部，岸吊 12 个碰撞盒中位偏差 0.02 m）。黑潮按 props.json 的 batches / actors、红枫按 instances.npz、银岭峠按对上障碍的 SM_GinreiBoulder 实例（积雪版石头）、游乐场按 map.json props 摆。
  试导出（scratchpad）：四张图 obs_vis 全空；新道具每帧沿赛道 黑潮平均 1.6 万三角（最多 3.2 万）、银岭峠 0.3 万、红枫 / 游乐场 < 0.1 万。map.json 新键 `prop_dist`（每种道具画多远），1500 m 以上的投影。
- `obstacles_out` 有剩下没对上的会打 `!!` 一行（银岭峠的落石在后面单独处理，那一行的圆柱数可以不管）。

## 星汐湾收尾（UE v214-city cdc5e10，之后不再改星汐湾的 RawAssets）
- 拉索：灰色钢索（polish_meshes 的颜色），索端 576 个小套筒不画；沿索每 7 m 一颗灯珠（四面体，Glow 夜里亮，不加真灯）：600 m 内每颗、600–3000 m 每三颗一颗。
- 海底隧道：衬砌 / 洞门 / 壁灯并成一个 Unlit 面 + 洞名牌（`plate.png` = Tex/T_Hoshi_TunnelPlate.png，材质 Plate = 招牌着色器）；地堑墙按材质（混凝土 / 压顶 / 钢件 Paint、壁灯 Glow、顶上铺砖 Pavers、栏杆 Rail 单独切块 300 m）。
- 收尾网格（polish_meshes：普通面 → Paint，发光 → Glow a = 0.5，都不对应真灯）：near 组（店面、霓虹、小卖亭）400 m 一格画到 600 m，far 组（通风塔楼、仓库细节）1000 m 一格画到 1000 m；
  霓虹灯管六棱管段 → 三棱柱（3.2 万 → 1.6 万三角），仓库的细装饰条和钢件不画（2.8 万三角）。灯表的 dir / cone 不用（移动版的路灯光斑是烘好的 spots.png，跟着新的 LightSpots 重出）。
- 新加的东西多了 draw / 三角形，从老的里省回来：铺装面格子 600 → 800 m、画到 1000 m（原来 1400）；倒影条 1500 m 一块；远处天际线 8000 m 一块；桥和高架切成 500 m 的块（原来整座一个节点）。
- 导出前 → 后（map.glb，沿赛道每帧，不含地形 / 树 / 道具的离线估算）：画的节点 177 → 172，三角形平均 8.2 万 → 9.1 万（最多 12.3 万 → 13.9 万），draw 平均 85 → 75（最多 129 → 125）；
  map.glb 存的三角形 19.0 万 → 25.0 万（画的），目录 16.2 → 19.2 MB；地图贴图显存约 9.0 MB（多一张 512×92 的洞名牌）。障碍 8727 圆柱 + 2478 长方体全部对上（新加的 15 个长椅盒子 = props 的长椅）。

## 银岭峠雪墙、远景山环（第二轮）
- 雪墙：材质 `SnowWall`（mats.gd SNOWWALL）：`tex/snow_n.png`（Snow004：R 细节、GB 法线，一个采样器）三平面投影 + 法线扰动 + 雪层线（顶点色 alpha = 离路面多高 / 16 m，雪层顺着路的坡度）+ 很淡的竖向刀纹；
  不用各向异性过滤。雪地地形的近处细节图也换成 snow_n.png（`terrain_detail_tex`，强度 0.5）。
- 远景山环：网格 34×168 → 46×336；方块边外 260 m 内高度从近景地形边上（−3 m）过渡到远景网格，内圈压到地形下 6 m（接缝没有台阶）；
  顶点色 alpha = 离山脚多高 / 180 m（方块边外 700 m 内不加），Far 材质往天气的雾色里混（`haze_col`，set_weather 设；老图 alpha = 1 不变）。
- 远处浅色树影：远格 impostor 在 far_r 的最后 16% 按距离贴着树底缩到没有（不再齐刷刷断开）；远格的积雪 × 0.55。
- `sky`：六张新天空（GinreiClear / GinreiSnowfall / GinreiDusk、HoshiNight / HoshiRain / HoshiDusk）和老图一起出 jpg + `_rad.png` + sky.json。
- `data`：checkpoints.json 改从 UE 主工程 `Content/Data/checkpoints.json` 拷（带两张新图；没有才退回 `Tools/net/`）。
- `ui`：地图卡 / 加载图 = `RawAssets/UI/Thumbs/T_Map_<图>.png` 缩成 480×270 jpg。

## map.glb 约定（world.gd 实现；新图导出必须照这个）
- 所有节点都在原点（顶点就是世界坐标）。`Road_*` 路面碰撞 + 画（主路 Road / Shoulder 用 UE 的 UV；街道 Street、铺砖 Pavers、港区 Port、村子街道用 UV = 世界 xz / 10）。
  `Col_*` 只碰撞（护栏带、桥栏、隧道衬砌、防雪棚、雪墙、地堑墙）。看得见又要撞的结构 = 一个画的节点 + 一个 Col_ 节点。`Solid_` 只在自由场地图有碰撞，新图不用。
- `Ice_*`：画 + 越野碰撞（单独的 `ice_body`，不进 terrain 组）。`Refl_*`：海面灯光倒影（顶点在灯下方的根部，着色器拉向镜头；包围盒放大 45 m）。
- 名字后缀：`__v<米>` 多远以外不画、`__b<米>` 多近以内不画（乘 dist_mul）；`HF_<键>` + `__in_HF_<键>` 是 HLOD（近处的挂远处合并块当 visibility_parent）。现在两张图都没用 HLOD（星汐湾的楼是 8 块 1000 m 合并网格，总共 2.6 万三角，不分两级更省）。
- 新材质（mats.gd，X_<键>）：PAVED（Street / Pavers / Port，kind 0/1/2）、UNLIT（隧道里面）、GLOW（COLOR.a = 1 常亮；< 1 只在灯亮的天气亮）、FACADE（楼：程序画窗格，夜里按 lights_on 亮一部分，远了换平均值）、
  SIGN（地图目录 signs.png 图集）、SCREEN（ads.png，每 9 秒换一张）、ICE、REFL；Snow = VCOL 的一个实例。
- 按天气的 uniform：world.set_weather 把 `wet` / `snow` / `spots` / `lights_on`（= 天气的 emit：白天 0.35、黄昏 0.9–1.5、夜里 2.2）推给声明了它的材质（`_mat_param`）。
- map.json 新键：`water`（星汐湾 0）、`spot_box` [x0, z0, 1/宽, 1/高]（spots.png 的范围，Godot x/z）、`ads` {cols, rows, n}、`frost`（银岭峠 1：树叶 / impostor / 灌木盖雪）、
  `terrain_detail`（银岭峠 0.3：地面细节图弱一点）、`prop_cell` / `prop_end`（星汐湾 400 / 300）、`big_end`（银岭峠 900：民家多远不画）、`hgrid.holes`。
- 地形洞（隧道 / 地堑口）：瓦片里挖掉的格子 → 5 m 格点写 -10000、下标进 `hgrid.holes`；world.gd 把这些点的碰撞高度设 NaN（Godot 的 Jolt 高度场当洞）、`terrain_height` 给 NAN；
  地形着色器按 < -9000 判洞、把顶点写成 NaN（三角形被丢掉；不用 isnan，Metal 快速数学会把它优化掉）。10 m 那一级洞附近也挖。银岭峠 25 个点、星汐湾 59 个点。

## 两张图怎么简化的（细节见 map_*.py 开头和函数注释）
- 银岭峠：地形 8×8 瓦片 2.5 m → 5 m（681²）；树 3.4 万（GinreiFir 没有移动版模型，映射到 Cedar_01 ×0.75 / Cedar_02 ×0.66 / Cedar_02 ×0.40，`frost` 盖雪）；
  路面按 UE 网格，隧道里 AO 0.22、防雪棚 0.5；护栏 807 段合成连续的波形梁；1171 块大石头走 obs_vis 的石头网格；不能撞的碎石 / 岩壁贴片 / 倒木没画（只有地面贴图里的岩石）。
- 星汐湾：地形 10×10 瓦片 4 m → 5 m（881²）；楼 1954 个盒子（FACADE）+ 1516 块招牌 + 34 块大屏 + 1500 个屋顶设备；路灯光斑烘成 spots.png（夜里 spots = 1）；
  路灯 / 售货机 / 电线杆 / 红绿灯 / 路障 / 长椅是新的低模道具 `props/SM_Hoshi_*.glb`（MultiMesh，灯头 COLOR.a < 1 夜里发光）；集装箱 1665 个是 map.glb 里的 40 尺箱（不走 world.gd 的 20 尺箱）；
  停着的车 165 辆是约 60 三角的低模；海面倒影 174 条；电线、灯塔光束、离路线 30 m 外的标线、2220 个小屋顶设备没画。
- 可撞障碍全部画出来了（银岭峠 32735 圆柱 + 247 盒子，星汐湾 8742 + 2433；obs_vis 只剩银岭峠的 1171 块石头）。

## 估算（没在 Godot 里跑过）
- 素材（源文件）：银岭峠 10.8 MB、星汐湾 16.2 MB、新天空 2.9 MB、道具 / 地图卡 0.1 MB，合计 30.0 MB（≤ 35 MB；压缩后约 14.6 MB）。
- 每帧（地形 HLOD + 树 60 / 500 / 512 m + map.glb 的可见距离 + 道具格子，沿赛道平均 / 最多）：银岭峠 16.7 万 / 28.3 万三角、108 / 165 draws（最多是村子和之字坡俯瞰：民家每栋 1.6–2.6 千三角；
  之后加了 big_end 900 m，最多会低一些）；星汐湾 13.7 万 / 19.5 万三角、130 / 195 draws。

## 合并时要注意
- world.gd：`load_map`（Ice_ / Refl_ / __v / HLOD）、`_make_mats`（新材质、银岭峠黄色中线）、`_terrain` / `_terrain_collision`（洞、detail_k）、`_trees` / `_tree_mesh`（frost）、`_props`（prop_cell / prop_end / big_end）、
  `_obs_vis` 的石头格子 220 → 400 m、`set_weather` 推 lights_on、`_ICE_MATS` 加了街道三种。mats.gd：ROAD 加光斑（spots）和 vertex()、TERRAIN、LEAF / IMPOSTOR（frost，原是 gfx 那一路的）、新着色器。
- 集成那一路（这次由子代理做的游戏侧接入）：game_data.gd 两张图排在最后（顺序同 UE ApexMapRegistry，天气名和顺序也照 UE）、weather() 加 snow / spots / glow / emit、gfx.gd look + SKY_AVG、
  world.gd 降雪（`_snow`，≤ 2000 片，隧道干区淡出）、夜里才开泛光（蓝调黄昏 glow = false）、save.gd `fit_weather`（老存档 4 张图补齐）、ui.gd 地图卡一排放下 6 张、scatter.gd 两张图的配色、测试脚本覆盖新图。
- 合并时整理进 important.md：`GameData.MAPS` 的顺序 = UE `ApexMapRegistry`，新图只能加在最后（存档按下标存，联机 ROOM 的 weather 是序号）。
- CREDITS.txt 加了国土地理院标高瓦片（PDL1.0）和招牌字体。

## 没做 / 风险
- 全部没编译、没在 Godot 里跑过：新着色器（FACADE / REFL 的 POSITION / TERRAIN 的 NaN 顶点）、HLOD 和洞要在合并后的 CI 截图里看。
- 银岭峠没有专门的冷杉模型、屋顶没有雪、没有温泉蒸汽；民家多时三角形偏多（可以给民家做 LOD）。星汐湾楼只有盒子 + 程序窗格。
- 两张图的天气数值是按老图的换算比例推的，没看过画面。
