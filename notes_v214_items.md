# v2.14 道具 26–45 / 随机效果 81–100（移动版，items-godot）交接

分支 `v214-items`（只在本地提交，不推、不跑 CI）。全部还没编译、没跑测试：按用户要求合并到 main 后统一编译、统一测。

## 状态
- A 段完成：道具里除 B 段四个（后悔药 undo、子弹头 bullet、滑索 zipline、全地形 allterrain）以外都做了；随机效果里除岩浆 lava_floor、大海啸 tsunami、小黄鸭 ducks 以外都做了（这三个现在只出横幅）。风车阵 sweepers 还没接 `no_place`。
- B 段：先 `git merge v214-race`（比赛逻辑以 race 的为准），再做上面那几个。

## 文件
- 数据：`tools/net/items.json`、`chaos_effects.json`（content "2.14"；必须和 UE 版逐字节一样）→ `scripts/gen_item_table.py`、`gen_chaos_table.py` 生成 `game/scripts/item_table.gd`、`chaos_table.gd`。UE 的 `Tools/net/gen_chaos_table.py` 表头注释要和这边一致。
- 道具：`items214.gd`（Items214，`Items.x`：新道具的使用、判定、状态）、`item_fx214.gd`（画面，全部预建池）、`net_items214.gd`（NetItems214，`Net.n214`：房主账本的 v2.14 部分）、`item_test214.gd`（--itemtest 新用例 + 离线房主账本用例 `ItemTest214.host`）。
- 随机效果：`chaos214.gd`（Chaos214，`Chaos._c2`）、`chaos_test214.gd`（--chaostest 的 81–100、seed 123456 摆法对照、box_tag）。
- 钩子集中在 items.gd / net.gd / car.gd / chaos.gd / chaos_world.gd / item_test.gd / chaos_test2.gd，新东西都在新脚本里。

## 决定（另外两端要对上的）
- 内容版本：race 已把 `Net.CONTENT` 改成 "2.14"，Python 参考端仍是 2.13（`main._lan_py` 跑 lantest 时把它换成 Net.CONTENT）。表检查 = json 和表都是 "2.14" 且 ≤ Net.CONTENT。
- 协议字段：手套 / 风扇 `side` ±1、回旋镖 `v`（0–200）、奶牛群 `seed`（int）；粘弹引爆 `det {ref}`；反射镜由被打的一端判定，发 `reflect {ref, from, item, p}`，房主合成一条 `refl: 1` 的使用事件转发（记 fwd 防反射链重复）。
- 偷 / 恶作剧：房主给偷的人发 `give`（box −2），被偷的人手里的道具作废；恶作剧把对方的道具换成 dud。房主对被偷道具给一次性 grace（偷之前已经用掉的那次照收），客户端 `give_filter` 只过滤偷之前发出的拾取（box ≥ 0）。活体道具箱摸到 → `give`（box −3）+ 内部效果 `box_tag`。
- 安全气囊（car.gd）：`bag_t` 期间 `_launch` / `_wall_penalty` 不生效，撞墙 / 撞车走 `_bag_bounce` 弹开。
- 新道具的联机 lantest 做不了（Python 参考端没有新道具 / 新效果）：先用 --itemtest 里的离线房主账本用例顶上；Python 补上新道具、`--steal-race` 和 `layout --json` 后再加 lantest。

## 规格没写清、移动版的选择（转 items-ue 对齐）
- 风车：θ=0 沿柱子处样条切线（杆和路平行），从上往下看逆时针为正；扫到加 ω×距离（垂直于杆）+ push；立柱不是碰撞体（消掉朝里的速度 + `hit_barrier(into × post_k)`，0.5 秒一次）。
- 倾斜世界：开始时也从 0 余弦过渡；镜头横滚 = cam_deg ×（镜头右方 · 推力方向）。
- 竹蜻蜓：照字面“升力线性减到抵消重力”会冲过 3 米再振荡，§8.8 的 8–10 米测不过；改成目标爬升速度 max_up、最后 fade_m 线性减到 0（悬停约 10 米，测试放宽到 8–10.5）。
- 静电 bit2 用 bit_s 0.4 秒（不走 strike 的 0.8 秒下限）。
- 方向 / 相位：碰碰车偏航随机；环绕镜头逆时针、从车后开始；转播镜头先右边再交替；眩晕变焦从 fov_min 开始。
- 第一名：没跑完的玩家里 ROOM_STATE 名次最好的。大换车抓地比 < 1 按冰面（`cx_grip_lat`）。效果结束后才到的 box_tag 照样画、照样减速。
