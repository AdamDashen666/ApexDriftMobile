# v2.14 gfx-godot 交接笔记（规格14 §4.2 G1 / G2 车漆 / G4 / G5 / G7 / G8 / G10、§2.5 移动版地表散布）

分支 `v214-gfx`，工作目录 `.wt/gfx`。合并时并进 agent.md / important.md 后删掉本文件。

## 改了什么、在哪
- `game/scripts/gfx.gd`（新，class Gfx）：画质开关和按天气的参数表。`Gfx.on`（正式版永远 true，A/B 测试切 false = v2.13 画面）、
  `Gfx.tone`（G4 调色方案：0 v2.13 / 1 AgX / 2 调过的 ACES，**待用户选**）、`Gfx.metalfx`（G7 设置项）、`Gfx.look(map, 天气)`、
  `SKY_AVG`（天空辐射度水平方向平均色，`scripts/gfx_sky_ap.py` 从 `assets/sky/*.hdr` 算；**assets-godot 换了天空图要重跑替换**）。
- `world.gd`：`set_weather` 的环境段换成 `_env_look()`；`_post()`（G4 调色、G10 手机夜里泛光）；`_chaos_env()`（大雾时空气透视 / 太阳散射淡掉，
  雾色用补偿后的）；文件末尾新函数 `_env_look / refresh_look / _fog_follow / _process / adjust_base / lod_trim / _scatter_setup`；
  `load_map` 末尾一行 `_scatter_setup(dir)`；`set_quality` 里一行 `scatter.set_quality(q)`。雾密度、`fog_sky_affect` 仍是天气原值（随机效果的还原检查按它们查）。
- `mats.gd`：LEAF / IMPOSTOR 加 alpha-to-coverage（G5）；`car_mats` 的 Paint、Tex_toppaint 调 `Mats.coat()` 加清漆（G2）；新着色器 SCATTER_GRASS / SCATTER。
- `perf.gd`：G8 `trim`（掉帧先减负：MSAA 4→2、树低模距离 92→70 m、散布半径 ×0.76、手机夜里关泛光；分辨率不动）+ 还原 / 防抖；
  G7：iOS 上 `Gfx.metalfx_on()` 时用 MetalFX 空间超分；`msaa()` 新函数。
- `scatter.gd`（新，class Scatter）：§2.5 地表散布，见文件头注释。
- `gfx_test.gd`（新，class GfxTest）：`--gfxshots=<目录>`（`--gfxlite` 只出一种天气两个机位）、`--gfxbench`。
- `main.gd`：参数分派 2 处（`--gfxshots=`、`--gfxbench`）、`_perf_step` 一行 `world.lod_trim(perf.trim)`、autotest 的掉帧断言改写 + 新增“先减负 / 还原 / 防抖”3 条。
- `chaos.gd` 一行（race-godot 的文件）：还原检查里“色彩调整”按 `w.adjust_base()` 比（G4 让手机平时也开色彩调整）。
- `.github/workflows/build.yml`：preview 加一步“Graphics A/B shots (software Vulkan)”（continue-on-error）；iOS 的 Metal 步骤加 gfxshots + gfxbench。

## 需要别人配合（合并时）
- **ui-godot**：G7 设置项。存档加 `s/metalfx`（默认 false）读进 `Gfx.metalfx`；设置页加一行“MetalFX 超分（实验）”，只在 `Gfx.metalfx_ok()` 为真时显示
  （iOS、Metal、A14 及以后、引擎报告支持），切换时 `Gfx.metalfx = v; main.perf.apply()`。G4 选定后如果要做成设置项也在那边加（现在是代码常量 `Gfx.tone`）。
- **assets-godot**：① 地形碰撞要能被认成“地面”：地形的 CollisionObject3D 或它的 CollisionShape3D 加进 `"terrain"` 组（`Scatter.TERRAIN_GROUP`），
  路 / 平台 / 桥 / 房子不要进这个组；② `height5.bin` + `map.json` 的 `hgrid` 按规格 §2.1 出了以后散布自动改用它（采样点对齐 5 m 格点）；
  ③ 树改成全区域分块后：近处低模节点放进 `world.tree_lod0`，近处 impostor 用 `visibility_range_begin` = 低模距离（G8 的 `lod_trim` 按这两样缩放）；
  ④ 换了天空 HDR 后重跑 `python scripts/gfx_sky_ap.py` 把输出替换 `gfx.gd` 的 `SKY_AVG`。
- **race-godot**：车轮判路面 / 越野如果给地形碰撞做了标记，和上面 ①的 `"terrain"` 组统一一个约定即可。

## 现状
- 2026-12-03 用户改了规则：各路不再推分支跑 CI，合并后统一编译测试。本分支只跑过一轮 CI（47108386845，第一次提交 3d7b3f7），结果见回报；
  之后的提交（自查修改）没在 CI 上跑过。
- G4 三版都在、能切：`Gfx.tone` 默认 AgX（暂定）；命令行 `--gfxtone=v213|agx|aces` 整套换；`--gfxshots=<目录>` 一次出三版同机位截图
  （`<图>_w<天气>_<机位>_a_v213 / _b_agx / _c_aces.jpg`），`--gfxbench` 同一进程 v2.13 / 新画面 ABBAAB 跑分（`[GFXBENCH]` 行，最后有汇总）。
  合并后的统一测试里跑这两个，截图拼三联图给用户选（拼图脚本可参考：每格缩一半、左中右 = v2.13 / AgX / ACES）。
- 地表散布在 assets-godot 的地形碰撞 / height5.bin 合进来之前，正式游戏里找不到地面、什么都不放（规格要求的“没有就不放”）；
  `--gfxshots` / `--gfxbench` 临时用 Terrain_* 网格建碰撞（第 16 层、"terrain" 组），所以截图和跑分里有散布；`--gfxshots` 还会造一张假的 5 m 高度表测 height5 的路子。
- 空气透视按规格是 0.5–0.8；红枫晨雾（浓雾）用 0.35、两张夜图 0.4（浓雾 / 夜里透出天空色不好看），其余 0.5–0.55。
- 规格 §2.5 的“地表遮罩”现在用坡度 + 离路距离 + 噪声 + 水面 + 平台代替（ground.jpg 在手机上是 VRAM 压缩的，CPU 读不了）。

## 坑
- Godot 4.7 的 Mobile 渲染器 3D 缓冲只到 2.0：AgX 的白点固定 2.0（`tonemap_agx_white` 无效）；泛光门槛要 < 1。
- 雾的空气透视读天空辐射度图最模糊的几层（相机远平面 22 km），HDR 天空地平线以下是照片地面，平均暗一半：必须用 `SKY_AVG` 补偿雾色，否则远山变暗、按方向忽明忽暗。
- Godot 的高度雾不看距离（只看像素高度），雾顶以下多近都一样雾：红枫晨雾的雾顶跟着相机（相机下 14 m），富士湖面薄雾用绝对高度（低于湖边的路）。
- 雾的空气透视 / 太阳散射 / 高度雾在 Mobile 渲染器里是着色器特化常量：从 0 变非 0 要编一套新管线。大雾效果里把它们压到 0.002 而不是 0。
- alpha-to-coverage 的材质引擎放进 alpha 队列（照样写深度、照样投影）；没开 MSAA 时等于同门槛的 alpha scissor。
- GDScript 的 Packed 数组按值（写时复制）：散布的缓冲必须是成员变量直接写（`_bb`），传进函数再写会复制一份、原数组不变。
