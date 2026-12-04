# v2.14 perf 交接笔记（跑分没达标的排查和修正，分支 v214-perf）

分支 `v214-perf`（worktree `.wt/perf`，从 `v214-int` 8cd7fd0 拉出，已合 `v214-mobmaps` f306793 = 五张图的发布数据）。合并时并进 agent.md / important.md 后删掉本文件。

## 标准（UE `Tools/SPEC_v2.14.md` 第 45 行）
同一次 CI 里和 v2.13（4a224d6）交替跑分：每张老图平均帧数 ≥ v2.13 的 90%（ms_new ≤ ms_base / 0.9），新图 ≤ 老图平均；draws / 三角形写进 agent.md。
CI 的 Metal 是 macOS 虚拟机的 “Apple Paravirtual device”，量不到 GPU 时间、每次分到的机器快慢差很多（同一次里也会抖），只看同一次里交替的比。

## 量法（都在 CI 的 iOS 任务里；提交信息带 `[perf]` 时不出包、不截图，只跑下面两样）
- `--bench`（main._bench）+ `bench_probe.gd`：每帧按 process_frame / frame_pre_draw / frame_post_draw 分三段（脚本 / 渲染含等 GPU / 物理等），
  每帧平均 draws / 三角形、内存（`[BENCHX]`）；全量跑时每张图再量 HUD 开 / 关（`[BENCHHUD]`，同一段自动漂移、追车镜头）和随机效果车模池内存（`[BENCHMEM]`）。
  `--benchmap=N` 只跑一张图。CI 的 A/B 用 `scripts/bench_base_patch.py` 把同一份探针插进 v2.13 基线（只改临时 worktree）。
  A/B：先各跑一遍全量，再按图交替 新 / 旧 / 旧 / 新（每次 15 秒），帧数比按交替的这些算。
- `--perfbench`（perf_test.gd）：每张图白天、追车镜头，逐项关掉（或打开候选改法）各量四段（正序 + 倒序 × 自动漂移的两个时刻），和全开比；
  场景清单 `[PERFCENSUS]`；运镜开 / 关 `[PERFDIR]`。逐项结果用中位数看，噪声约 ±0.3–0.5 ms。

## 结果（按时间）
- CI 47247431196（826a1a2，老数据，机器很稳）：A/B 两轮 v2.13 → v2.14（ms）：富士 4.15 → 5.38（77%）、红枫 4.70 → 5.96（79%）、
  黑潮 3.60 → 4.56（79%）、训练场 3.85 → 4.66（83%）；银岭峠 4.80、星汐湾 5.27。多出来的一半在脚本（0.65–0.71 → 1.06–1.24 ms），一半在渲染。
  --perfbench：关掉 HUD 每帧快 1.0–2.0 ms（−12% ~ −39%，draws 少 ~130，脚本少 ~0.5 ms），是最大的一项；红枫的树（近处低模 −0.75、中格 −0.62、
  alpha-to-coverage −0.80，彼此有重叠）次之；阴影 −0.3 ~ −0.85（主要是车，v2.13 一样）；其余在噪声里。
- CI 47250090652（b6c1179，发布数据）：这台机器很抖（同一张图两轮 8.2 / 12.7 ms），A/B 不作数；--perfbench 里只有 HUD 一项稳定（−28% ~ −48%）。
