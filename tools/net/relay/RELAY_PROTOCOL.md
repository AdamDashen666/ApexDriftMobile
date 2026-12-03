# APEX DRIFT 联网房间中转协议 v1（RELAY）

不在同一个局域网的玩家经服务器 `8.148.152.154` 一起玩。中转服务器只转发、不懂游戏：房间里跑的仍是 `LAN_PROTOCOL.md`（v2）的包，房主照样判定一切（道具、反作弊）。中转只管房间号、房间列表、转发、限流、落实房主的踢人，以及 v2.13 起按多数客户端的举报关掉作弊房主的房间（REPORT，见“举报房主”）。
- 服务器：`apex_relay.py`（Python 3 标准库，无依赖），服务器上是 `apexdrift-relay.service`（独立进程、systemd 限内存 / CPU、优先级低于无畏契约的对枪服务）。
- 参考客户端 + 测试：`relay_client.py`（`selftest` 本机全场景；`smoke` 测线上）。
- 和无畏契约共用服务器：只在 Caddy 的 APEX DRIFT 路由块里加转发，不用它的端口（UDP 443 是对枪服务的）。

## 连接
- **必须：WebSocket** `wss://8.148.152.154/apexdrift/ws`。Caddy 转给本机 `127.0.0.1:4340`。二进制消息，一条消息 = 一帧。证书是 Let's Encrypt 的 IP 证书；游戏客户端只做正常校验（移动版用 Godot 自带的 CA），校验不过就报连不上，不退回不验证（CI 有连线上的 wss 冒烟测试）。
- **可选：UDP 加速**，端口看 WELCOME 的 `udp`（0 = 服务器没开放 UDP，比如阿里云控制台防火墙还没放行）。UDP 只走 DATA / PING，连接控制始终走 WebSocket。见“UDP 加速”。客户端不要写死端口。
- 服务器的 Caddy 重载（两个游戏部署时都可能有）不会立刻断开 WebSocket，最多再保持 10 分钟；手机切网络会断。所以客户端都要会“断线续上”。

## 帧
| 偏移 | 内容 |
|---|---|
| 0 | `E7 41 52`（`\xE7AR`） |
| 3 | u8 中转协议版本 `1` |
| 4 | u8 操作码 |
| 5… | 内容：DATA / PING / PONG 是二进制，其余是 UTF-8 JSON 对象（不带 BOM） |

帧大小上限：**UDP 一帧 ≤ 1210 字节**（DATA 负载 ≤ 1200；加上 IP / UDP 头 1238 字节 < 1280，手机网络常丢分片，宁小勿大），**WebSocket 一帧 ≤ 16384 字节**（DATA 负载 ≤ 16000，超过就断开）。WELCOME 里的 `max_data` / `max_udp` 就是这两个负载上限。超过 1200 的 DATA（比如 5–8 人房间的 ROOM_STATE）必须走 WebSocket；服务器转发时，超过 1210 字节的帧也一律走 WebSocket。服务器发的 ROOMS 可能到 8 KB。版本不对：服务器回 ERROR `relay_version` 后断开。

### 客户端 → 服务器
| 码 | 名称 | 内容 | 回应 |
|---|---|---|---|
| 0x01 | HELLO | `{"v":1,"proto":2,"c":"2.13","name","plat","resume":tok}`（`resume` 只在续上时带）。连接后第一帧，10 秒内不发就断开 | WELCOME |
| 0x02 | OPEN | `{"name","map","mode","laps","items","max","private","chaos"}`：建房，自己成为房主（peer 0）。这个会话的房间刚因多数举报被关（10 分钟内）回 ERROR `cooldown` | OPENED / ERROR |
| 0x03 | LIST | `{}` | ROOMS |
| 0x04 | JOIN | `{"code"}` | JOINED / ERROR |
| 0x05 | DATA | u8 发给谁 + 一个 LAN v2 原始包。客户端只能发给 0（房主）；房主发给 1–7 或 255（房间里所有人） | — |
| 0x06 | LEAVE | `{}`：离开房间；房主离开 = 关房 | — |
| 0x07 | PING | u32 客户端毫秒时钟 | PONG（从同一条路回） |
| 0x08 | ROOM | 只有房主：更新列表里的摘要 `name` `map` `mode` `laps` `items` `chaos` `phase` `max` `private` `lock`（`lock:true` 时拒绝新加入） | — |
| 0x09 | KICK | 只有房主：`{"peer","ban":true}`。中转立刻停止转发他的包并发 CLOSED；`ban:true` 这个房间以后拒绝他的会话，`ban:"ip"` 连同 IP 一起拒绝（同一个 Wi-Fi / 手机网络的人会共用 IP，慎用） | — |
| 0x0A | UDP_HELLO | 只走 UDP：`{"tok","pad":"…"}`，整帧至少 96 字节 | UDP_CHALLENGE |
| 0x0B | UDP_ACK | 只走 UDP：`{"tok","n"}` | UDP_OK |
| 0x0C | UDP_OFF | 只走 WebSocket：`{}`。客户端发现下行 UDP 收不到了：服务器立刻忘掉这个 UDP 地址，全部改走 WebSocket；之后客户端可以重新做 UDP 握手 | — |
| 0x0D | REPORT | 只走 WebSocket（v2.13）：`{"reason":"<原因>"}`（UTF-8 JSON，原因不超过 60 字）。举报自己所在房间的房主作弊，见“举报房主” | —（不回应） |

### 服务器 → 客户端
| 码 | 名称 | 内容 |
|---|---|---|
| 0x81 | WELCOME | `{"sid","tok","udp","resumed","max_data","max_udp"}`；续上成功时 `resumed:true`，在房间里的话再带 `code`、`peer` |
| 0x82 | OPENED | `{"code"}`：4 位房间号 |
| 0x83 | ROOMS | `{"rooms":[{"code","name","host","map","mode","laps","items","chaos","players","max","phase","lock"}]}`：只列 `proto` 和 `c` 都和自己相同、不私密的房间，最多 50 个 |
| 0x84 | JOINED | `{"code","peer","host"}` |
| 0x85 | DATA | u8 来自谁（0 = 房主）+ 原始包 |
| 0x86 | PEER | 只发给房主：`{"peer","in":true,"name","plat"}` 或 `{"peer","in":false,"why":"left|timeout|kicked|limit"}` |
| 0x87 | PONG | 原样返回的 u32 + u32 服务器毫秒时钟 |
| 0x88 | CLOSED | 你已不在房间里：`{"why":"host_left|host_timeout|kicked|server|host_cheat"}`（`host_cheat`：多数客户端举报房主作弊，房间被关，所有成员含房主都收到，v2.13） |
| 0x89 | ERROR | `{"e","op"}`，`e` 是 `no_room` `full` `locked` `version` `banned` `limit` `bad` `not_host` `relay_version` `cooldown`（`cooldown`：OPEN 时这个会话的房间 10 分钟内被举报关过，v2.13；`in_room` 不再出现，见“房间”） |
| 0x8A | UDP_CHALLENGE | `{"n"}` |
| 0x8B | UDP_OK | `{}` |

## 房间
- 房间号 4 位，字符集 `ABCDEFGHJKLMNPQRSTUVWXYZ23456789`（不分大小写输入）。最多 8 人：房主 peer 0，加入的人 1–7。**peer 不是 LAN 的槽号**，槽照旧由房主在 LAN `JOIN_RESULT` 里分。
- 客户端在中转模式下把 peer 当成“地址”：LAN v2 里所有“发给房主 / 某地址发来的包”换成 DATA(to / from peer)，其余照旧（JOIN 的 token / cn、MAC、PLAYER、CARS、ITEM、反作弊、8 秒掉线判定）。找房间用 LIST（列表界面每 2 秒刷新一次），不发 DISCOVER / ROOM。
- 加入：中转 JOINED 之后照常每 300ms 发 LAN JOIN 给 peer 0，直到 JOIN_RESULT。
- 房主收到 PEER `in:false` 就立刻释放那个人的槽（不用等 8 秒）；房主踢人（LAN 反作弊判定）时除了 LAN LEAVE `{"kick":true}` 还要发 KICK，让中转把人真正断开。
- 房主进入倒计时 / 比赛时发 ROOM `{"phase":"race","lock":true}`，回大厅时 `{"phase":"lobby","lock":false}`；自由驾驶不锁。
- `private:true` 的房间不出现在列表里，只能输房间号进。
- 自愈：已经在房间里时再 OPEN，或 JOIN 别的房间，服务器先替你离开旧房间（你是房主就关房），再照常处理；JOIN 自己已经在的房间，原样回 JOINED（peer 不变，房主收不到任何事件）。客户端以为自己离开了而服务器没收到 LEAVE（比如断线期间）也不会卡住。

## 举报房主（v2.13，规格 `Tools/SPEC_v2.13.md` §4.4）
房主自己是裁判，房主作弊没人踢：客户端对房主的车跑和房主查别人一样的检查（`LAN_PROTOCOL.md`“反作弊 / 房主开挂”），记的分到 20 就离开房间，联网房间离开前先在中转上举报。
- 客户端发 REPORT `{"reason":"<原因>"}`（只走 WebSocket，原因不超过 60 字，例如 `车速异常`），然后再照常发 LAN LEAVE、中转 LEAVE。中转协议版本仍是 1。
- 不在房间里的、房主自己发的：不理，不回应。一个会话在一个房间只算一次（重复的 REPORT 不再算）。
- 按举报这一刻算：房间里 60 秒内举报过的**不同**客户端数（举报完马上离开了的也算：客户端查到 20 分是先举报再离开）≥ max(1, ceil(当前客户端数 / 2)) 时，服务器：
  1. 关闭房间：对所有成员（含房主）发 CLOSED `{"why":"host_cheat"}`，删掉房间（举报的人紧接着发的 LEAVE 已经不在房间里，忽略）；
  2. 日志只记计数（`reports`、`closed_host_cheat`），不记 IP；
  3. 这个房主的会话 10 分钟内再 OPEN，回 ERROR `{"e":"cooldown","op":2}`。
- 例：2 个客户端的房间 1 个人举报就关；3 个客户端要 2 个人举报，只有 1 个人举报（他还留在房间里）不关。
- 客户端收到 CLOSED `why:"host_cheat"`：提示“房主被多数玩家举报作弊，房间已关闭”，回到房间列表；房主收到时提示“你被房间里的多数玩家举报作弊，房间已关闭”。
- 旧版服务器不认识 0x0D（回 ERROR `bad`，客户端忽略）：上线顺序是先部署新中转，再发布客户端。服务器参数 `--report-window`（默认 60 秒）、`--cheat-cooldown`（默认 600 秒）。

## 断线续上
WebSocket 断开后立刻重连，HELLO 里带 `resume: tok`。15 秒内续上：保留房间和 peer（WELCOME `resumed:true`），断开期间发给你的 DATA 丢弃（LAN v2 靠定时重发自愈），控制消息（PEER、CLOSED）补发。超过 15 秒：当成离开（房主收到 PEER `timeout`；房主自己超过 15 秒没续上，房间关闭，其他人收到 CLOSED `host_timeout`）。WELCOME `resumed:false` 说明会话已经没了：回到列表重新加入。

## UDP 加速（可选）
WELCOME 的 `udp` > 0 时，WebSocket 连上后：
1. 用一个 UDP 套接字向 `8.148.152.154:<udp>` 发 UDP_HELLO（带 tok，`pad` 补到整帧 ≥ 96 字节），每 300ms 一次，最多 5 次；
2. 收到 UDP_CHALLENGE `{"n"}` 回 UDP_ACK `{"tok","n"}`（UDP_OK 丢了可以重发同一个 ACK）；收到 UDP_OK 后就从这个套接字发 DATA / PING。
3. 服务器只在 **2 秒**内收到过你的 UDP 包时才用 UDP 发 DATA 给你，否则走 WebSocket；所以没有比赛数据时每秒发一个 UDP PING 保活。客户端 **1.5 秒**没收到任何 UDP 包：在 WebSocket 上发 UDP_OFF（服务器立刻改走 WebSocket）、自己也改回 WebSocket 发 DATA，然后重新握手（服务器两条路都收）。
4. UDP 地址变了（换网络）：重新做 1–2。

## 限额（服务器强制）
- 每个连接每秒 90 帧（突发 180）、128 KB；房主每秒 400 帧（突发 800）、512 KB。超出的帧丢弃，连续超出 10 秒断开。服务器发给慢连接的 DATA 积压超过 64 KB 就丢新的（实时数据，旧了也没用）。
- 每个 IP 最多 6 个会话、同时开 2 个房间；全服最多 600 个会话、80 个房间。满了回 ERROR `limit`。
- 20 秒收不到某会话的任何帧（WebSocket 和 UDP 都算）就断开它的 WebSocket（大厅里每 2 秒发 PING）。
- 只回应握手过的 UDP 地址；UDP_CHALLENGE 比 UDP_HELLO 短，不会被用来放大流量。
- 日志只有计数，不记 IP。

## 客户端要点（游戏：移动版 `relay_link.gd` / `net.gd`；参考：`apex_lan_peer.py` 的 RelayConn）
- 保活和半断：只走 WebSocket 时每 2 秒一个 PING；开着 UDP 时每 0.5 秒一个 UDP PING（1.5 秒的判断里能收到三个回包），另外每 4 秒在 WebSocket 上也发一个。10 秒没在 WebSocket 上收到任何帧 = 半断，带 `resume` 重连。
- 主循环停过（切后台回来、锁屏醒来、同步载图卡了 2 秒以上）：先把攒下的帧读完，再在 WebSocket 上发一个 PING 探一下，5 秒内还没收到任何帧才重连。不能一回来就把连接断掉：连接可能好好的，没读的 PEER / CLOSED 也会丢。
- UDP：DATA 负载不超过 `max_udp`（没给按 1200）才走 UDP，更大的走 WebSocket（不超过 `max_data`）。1.5 秒没收到任何 UDP 包：发 UDP_OFF、DATA 改走 WebSocket、重新握手（前 5 次每 0.3 秒一次，之后每秒一次，共 15 次）；都没握上就先只用 WebSocket，5 / 15 / 30 秒后换一个新的 UDP 套接字再试。
- 续上后核对房间：WELCOME `resumed:true` 带的 `code` / `peer` 是服务器眼里你所在的房间。本机已经离开了（离开时连接正断着，LEAVE 没发出去）→ 补发 LEAVE；建房 / 加入的回包（OPENED / JOINED）随断线丢了、服务器已经办了 → 照收到处理；断线期间点的建房 / 加入 → 续上（`resumed` 或 `resumed:false`）后再发。
- 迟到的 OPENED / JOINED（本机已经不建房 / 不加入了）：发 LEAVE，不在别人的房间里留“幽灵成员”。
- 房主按 LAN 的 8 秒超时移除经中转的人时，也发 KICK `{"peer","ban":false}`（不封），让中转把他从房间里去掉。
- 查房主到 20 分（v2.13）：先发 REPORT，再发 LAN LEAVE 和中转 LEAVE；收到 CLOSED `host_cheat` 按“举报房主”提示，不等 LAN LEAVE。房主自查发现异常自己关房（LAN LEAVE 带 `reason:"host_cheat"`，再离开中转的房间）时，其他人收到的中转 CLOSED 是 `host_left`，提示以先到的 LAN LEAVE 为准。

## 健康检查
`GET https://8.148.152.154/apexdrift/relay/health` → `{"ok":true,"ver":1,"rooms","sessions","udp","uptime"}`
