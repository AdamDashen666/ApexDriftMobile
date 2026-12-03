# v2.14 mobmaps 交接笔记（两张新图的移动版：银岭峠 GinreiPass、星汐湾 HoshishioBay）

分支：移动版 `v214-mobmaps`（本目录），导出脚本在 UE 工作目录 `ApexDrift_wt/mobmaps` 的分支 `v214-mobmaps`：
`Tools/mobile/build_maps.py`（共用工具 + 步骤分派）、`map_ginrei.py`（`ginrei()`）、`map_hoshi.py`（`hoshi()`）。两个 map_*.py 由 build_maps.py 按它的全局 exec，直接用它的工具函数。
依据：规格14 §5、`Tools/MAPS_v2.14_plan.md` §6.6；两路建图笔记 `git show v214-snow:Tools/research_v2.14/notes_v214_snow.md`、`v214-city:...notes_v214_city.md`。

## 重新导出
`python Tools/mobile/build_maps.py <game/assets> sky data ui Ginrei Hoshi`（Python 3.11 带 scipy / cv2；约 1 分钟），再 `python Tools/mobile/write_imports.py <game>`。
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
