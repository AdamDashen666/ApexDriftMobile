# v2.14 cars 路交接笔记（移动版）

分支 `v214-cars`，只在本地提交（2026-12-03 用户要求：各路不推分支跑 CI，合并后统一测）。UE 侧的完整说明、平衡表和依据见 UE 工作目录
`ApexDrift_wt\cars\Tools\research_v2.14\notes_v214_cars.md`。

## 改了什么
- 4 辆新车（规格14 §6）：TSUBAME、TYPHON、SPERBER、OGRE。
  - `game/assets/cars/{Tsubame,Typhon,Sperber,Ogre}.glb`：UE 工程 `Tools/mobile/build_cars.py -- <cars 目录> Tsubame Typhon Sperber Ogre` 导出（从 UE 的 RawAssets 车模减面、合材质、烘 AO；每辆 3.5–5.8 万三角，1.0–2.0 MB，和老车同一量级）。
  - `game/assets/tex/car_{tsubame_trim,tsubame_wheel,sperber_trim,sperber_mech,sperber_wheel,ogre_detail}.jpg` + `.import`：UE 工程 `Tools/mobile/build_misc.py` 输出到临时目录后只拷这 6 张（老车的贴图它重出的和仓库里逐字节相同）。
    槽名都在 `mats.gd` `car_mats()` 认的列表里（trim / wheel / mech / detail），不用改 mats.gd。
- `game/assets/cars/cars.json`：11 辆（新车排在最后，老车序号不变）。字段照原格式；每辆加 `off_grip` / `off_drag`（规格14 §1.8、§6，和 UE 车表一样）。
  SAETTA 的 tag “车头最灵”→“车头很灵”，KESTREL “横着走最带劲”→“很带劲”（TSUBAME 现在最灵、最好漂）。
- `game/CREDITS.txt`：加 4 辆新车的作者、链接、许可和改动。
- 合并后统一测试返工（UE 那边改车模，这边重导 GLB）：`Boreas.glb`（车漆重建：去侧壁、抹平台阶、取回源法线、盒投影 UV，引擎盖 / 前保险杠 / 尾翼反光不再发皱）、
  `Ogre.glb`（车尾挂架上的备胎 + 沙板放平到车顶箱子上、油桶挪到行李架，挂架和铁锹删掉）、`Typhon.glb`（后轮拱以后沿车长压短约 13.5 cm）；
  `cars.json` 跟着 UE 几何更新：OGRE length 4.835 → 4.364、height 2.27 → 2.443，TYPHON length 4.87 → 4.734、tail / exhaust 的 x 往前约 10–12 cm。
  int-godot 合进去后看 CI 截图（BOREAS 漆面、OGRE 车顶、TYPHON 车尾）。

## 需要别人改（本路不碰这些文件）
1. **ui-godot，必须**：`save.gd` 的 `paints` 默认 `[0, 5, 6, 3, 2, 4, 7]` 只有 7 个，`load_cfg()` 只收长度 == 车数的存档 → 选第 8–11 辆车 `Save.paints[Save.car]` 越界。建议：
   ```gdscript
   # 车数变了（v2.14 起 11 辆）：短了按 cars.json 的默认漆补齐（老存档前 7 辆保留），长了截掉
   static func fit_paints() -> void:
   	while paints.size() < GameData.cars.size():
   		paints.append(int(GameData.cars[paints.size()].get("paint", 0)))
   	if paints.size() > GameData.cars.size():
   		paints.resize(GameData.cars.size())
   ```
   `load_cfg()` 开头（没有存档直接 return 之前）调一次；读 `paints` 那里改成 `if p.size() > 0 and p.size() <= GameData.cars.size(): paints = p.duplicate()` 再 `fit_paints()`。
   `main.gd` 存档写读测试里的 `Save.paints = [0, 0, 0, 0, 0, 0, 0]` 改成按车数生成。
2. **ui-godot（OGRE 车高 2.64 m）**：`cam.gd` 追车镜头高度 1.72 m、距离 5.1 m 是固定的，OGRE 车顶的皮划艇和备胎会挡住前方路面。UE 按 `Geo.Height` 抬高拉远（镜头约 3.4 m 高）。建议：
   ```gdscript
   var tall := maxf(float(car.info.get("height", 1.1)) - 1.25, 0.0)   # 只有 OGRE（2.443）明显大于 0；FALCO 1.62 → 0.37
   dist += 0.6 * tall
   height += 1.4 * tall
   look_h += 0.4 * tall
   ```
   （放在算完 dist / height / look_h、乘 `_ls` 之前；数值按 OGRE 让前方 20 m 的路面露出皮划艇上沿估的，请实机 / CI 截图再调）
3. **race-godot**：越野代码读 `off_grip` / `off_drag`（没填按 0.72 / 1.6）；`guard.gd` `_watch()` 的车字段考虑加这两个；`tools/net/apex_lan_peer.py` 的 `CAR_TOP_KMH` 加 `"Tsubame": 318.0, "Typhon": 371.0, "Sperber": 373.0, "Ogre": 330.0`（和 UE 仓库的副本一起改）。
4. 性能注意：`chaos_world.gd` 给每个车型预热 3 个路人车外观（车型从 7 变 11）；OGRE 车顶装备多，手机上 3.7 万三角。

## 没做 / 风险
- 没跑 CI：选车界面 11 辆、`--cartest` 逐车直线、截图都要合并后看。
- `build_cars.py` 把 TurnLED / ReverseLED 归到 Metal（所有车都这样），新车的转向灯 / 倒车灯在手机上是银色。
