# v2.14 perf 交接笔记（跑分没达标的排查和修正，分支 v214-perf）

分支 `v214-perf`（worktree `.wt/perf`，从 `v214-int` 8cd7fd0 拉出；已合 `v214-mobmaps` 1d80070 = 六张图的发布数据（星汐湾是 city 收尾后的最终导出）、
`v214-int` 4745635）。合并时并进 agent.md / important.md 后删掉本文件。没改 project.godot。

## 标准（UE `Tools/SPEC_v2.14.md` 第 45 行）
同一次 CI 里和 v2.13（4a224d6）交替跑分：每张老图平均帧数 ≥ v2.13 的 90%（ms_new ≤ ms_base / 0.9），新图 ≤ 老图平均（按 v2.14 自己四张老图的平均 ms 比，最严的读法）；
draws / 三角形写进 agent.md。CI 的 Metal 是 macOS 虚拟机的 “Apple Paravirtual device”：量不到 GPU 时间，机器快慢在几分钟里能差 2 倍，只看同一次里交替的比。

## 量法（CI 的 iOS 任务；提交信息带 `[perf]` 时不出包、不截图，只跑下面两样，任务时限 95 分钟）
- `--bench`（main._bench）+ `bench_probe.gd`：每帧按 process_frame / frame_pre_draw / frame_post_draw 分三段（脚本 / 渲染含等 GPU / 物理等）、
  每帧平均 draws / 三角形、内存（`[BENCHX]`）；全量跑时每张图再量 HUD 开 / 关（`[BENCHHUD]`）和随机效果车模池的内存（`[BENCHMEM]`）。
  `--benchmap=N` 只跑一张图（载入后先开 6 秒再量 15 秒）。`scripts/bench_base_patch.py` 把同一份探针插进 v2.13 基线（只改 CI 临时 worktree）。
  A/B：先各跑一遍全量，再每张老图 新 / 旧 / 旧 / 新 / 新 / 旧，每张老图之后两张新图各跑一遍（新图和老图分布在同一段时间里）。
  解析：每张老图的帧数比 = 旧的平均 ms / 新的平均 ms。
- `--perfbench`（perf_test.gd）：每张图 0 号天气（星汐湾是夜里）、自动漂移、追车镜头；逐项关掉（v_ 开头的是候选改法，打开）量 全开 / 关 / 关 / 全开 四段，
  每段 2 秒、seek 到同一时刻；换时刻后先开 1.5 秒不量（47261819300 里第一段常比后三段慢 1–4 ms：近处树重选、散布整片重建）。
  `[PERFSUM]` 一行一项（Δ、中位数的 Δ、脚本 / 渲染各差多少、两对各自的差）；`[PERFCENSUS]` 场景清单。噪声 ±0.3–1 ms，只信两对同号的。

## 找到的原因
（按时间：826a1a2 → 47247431196 老数据；HUD 合批后 47261819300；impostor 改完后 47269296132）
- HUD：关掉每帧快 1.0–2.0 ms（47247431196），draws 多 ~60（v2.13 HUD ≈ 69 个，v2.14 ≈ 130）。Godot 的 draw_arc / polyline / circle / colored_polygon
  每调一次是一个多边形命令（不合批、每次重画新建顶点缓冲），抗锯齿的弧 / 折线另有两条羽化带 = 3 个 draw call。→ 合批（见下），之后 HUD ≈ 77–81 个，和 v2.13 差不多。
- 树的 alpha-to-coverage（G5）：引擎把用了 alpha-to-coverage 的材质放进 alpha 队列（从后往前画、开混合，Godot 源码 scene_shader_forward_mobile
  `uses_alpha_pass()`），一片树冠层层都要算。47261819300：关掉 alpha-to-coverage 红枫 −2.1 ms（−29%）；只把 impostor 改回 scissor 训练场 −1.8、红枫 −0.9 ms。
- 岩浆分支：地形等材质平时 lava = 0 也带着 Voronoi 那段（寄存器按最坏的路分），改成平时用去掉分支的着色器（量出来在噪声里，留着：没有坏处）。
- 脚本：HUD 关掉时 v2.14 的脚本段比 v2.13 多 0.2–0.3 ms（v2.13 0.52–0.59，v2.14 0.75–0.92），见 `p_ui / p_main / p_car / scripts` 几项。

## 改了什么
- `canvas_batch.gd`（新）+ `ui.gd` / `race_hud.gd`：HUD 形状合批。和 Godot 4.7 RendererCanvasCull 同一套算法把弧 / 圆 / 折线 / 多边形算成三角形，
  攒着在画文字 / 贴图 / 变换之前一次提交（canvas_item_add_triangle_array），先后顺序不变；羽化边用 2×1 渐变贴图的 UV（颜色不用逐顶点算）。
  不变的形状按参数缓存，每帧都变的弧（转速、漂移角、倒计时）照原样画；只在比赛画面合批（`CanvasBatch.enabled = false` 就是原来的画法）。
  uishots 逐像素比过（47250090652 没合批 vs 47255783516 合批）：HUD 截图差别只在 3D 画面里的树叶（风吹），界面像素一样。
- 岩浆：`Mats.no_lava_shader` / `lava_orig`，`World.set_lava_shaders`（换天气时扫一遍读 lava 的材质），`Chaos214B.lava_view` 开始前换回原版、褪完换回去，
  `warm()` 预热时也换一下（第一次“地板是岩浆”不现编管线）。chaostest 全过。
- 树：`Mats.scissor_code`（LEAF / IMPOSTOR 的 v2.13 alpha scissor 版：按 mip 级放大 alpha、门槛 = scissor + edge）。impostor（60 m 外）用它；
  近处低模的树叶照旧 alpha-to-coverage。`World.leaf_a2c_r`（默认 0 = 不开）：近处低模只在这个距离内用 alpha-to-coverage、外圈用 scissor（--perfbench 的 v_leaf_ring 量）。
- 跑分工具：`bench_probe.gd`、`perf_test.gd`（`--perfbench`）、`scripts/bench_base_patch.py`、build.yml 的 `[perf]` 模式（导入 + `--check-only`、--perfbench、A/B）。

## 结果
（待 47269296132）

## 内存（47261819300 全量那遍，静态 / 显存 MB；纹理那一项 Godot 计数下溢，不看）
| 图 | v2.13 静态 | v2.14 静态 | v2.13 显存 | v2.14 显存 |
|---|---|---|---|---|
| 富士 | 163.6 | 220.0 | 218.4 | 225.8 |
| 红枫 | 173.8 | 236.2 | 226.5 | 234.2 |
| 黑潮 | 159.2 | 204.8 | 197.5 | 216.6 |
| 训练场 | 240.2 | 297.9 | 230.2 | 245.3 |
| 银岭峠 | — | 240.0 | — | 239.3 |
| 星汐湾（旧导出） | — | 225.0 | — | 263.5 |
- 静态峰值（一进程连载六张图）：v2.13 250.7、v2.14 353.1 MB（峰值出现在载银岭峠时）。
- 随机效果车模池（`ChaosWorld._cv_prewarm`）：v2.13 7 种车，每种 1 辆（大换车预载）+2.4 MB 静态 / +24.2 MB 显存，每种 3 辆（路人车预热）+4.3 / +26.4；
  v2.14 11 种车，每种 1 辆 +3.9 / +41.5，每种 3 辆 +6.9 / +44.7（每种车约 4 MB 显存，和 v2.13 的 3.5 MB 差不多，多的是车的种数）。

## 导出那边（UE / assets-godot）
（待定）
