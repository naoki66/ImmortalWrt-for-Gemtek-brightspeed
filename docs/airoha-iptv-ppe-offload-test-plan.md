# AN7581 IPTV 与 PPE 组播卸载：测试和移植交接

2026-11-13。范围：XG-040G-TF / XG-040G-MD 的 IPTV 转发与 PPE 组播卸载。**先验证现有实现，再决定是否补代码。** 本文的现网基线来自只读检查和被动抓包；正式的换台、退组、硬件转发和性能对照均待测。

## 已知现网基线

| 项目 | `<internal-ip>`（TF） | `<internal-ip>`（MD） |
| --- | --- | --- |
| 固件 / 内核 | `20261111-8e02d129` / `6.18.60` | `20261108-c1220bc5` / `6.18.60` |
| PON 驱动 / daemon | `kmod-airoha-xpon` r69 / `airoha-pond` r4 | 同左 |
| PON | XG-PON，O5，`service_ready=1` | 同左 |
| IPTV 桥 / 机顶盒侧端口 | `br-iptv` / `lan4` | `br-iptv` / `lan2` |
| IPTV 业务接口 | `ct-iptv-svc`，VID **3169** → GEM **1305**；`pppoe-itv` 在线 | `ct-iptv-svc`，VID **297** → GEM **1550**；未见独立 IPTV PPPoE |
| IPTV 组播接口 | `ct-iptv-mc`，VID **3799**；短采样看到 1 个下行 IPv4 组播包 | `ct-iptv-mc`，VID **4035**；短采样看到至少 12 个下行 IPv4 组播包 |
| 上网对照 | `ct-wanup`，VID **784**，`pppoe-wan` 在线 | `ct-wanup`，VID **1099**，`pppoe-wan` 在线；另有语音 VID **2034** |

- 两台的 Linux bridge snooping 已开启，bridge querier 和 VLAN filtering 关闭；`ponctl igmp show` 显示 PON 专用 snooping、MLD、MVLAN 和 fast leave 关闭。开始新一轮测试前重新读取实际状态。
- 两台当前 `pondctl datapath` 的 OMCI Class 171、281、309、310 内容逐字节相同，Class 84 业务 VID 和实际 GEM 映射不同。驱动均有下行组播 GEM **65534**（`0xfffe`），映射中的 VID **65535** 是通配值，不是线上 VLAN。OMCI 状态没有提供这两条组播 VID，取值要结合实际接口与抓包，不能拿业务 VID 代替组播 VID。
- 上网 PPPoE 已观察到 `ct-wanup` 无标签、`pon0` 带上网 VID 的双向报文；PPE `bind` 也有上网 VID 项。这些是**上网路径**的证据，不算 IPTV 硬件卸载成功。`pon0` 短采样的组播报文也不能证明已转发至机顶盒。

### 追加实测：`<internal-ip>` 切到单线复用（2026-11-13 21:46）

- 实际 IPTV 拓扑变为 `lan1 / VID 3169 (mux-dn1) ↔ br-mux-1 ↔ pon0 / VID 3169 (mux-up1)`。`br-iptv` 和 `ct-iptv-mc` 已不存在，`lan4` 无载波，原 `itv` PPPoE 未上线。当前 IPTV 桥上未配置独立的 `3799` 组播 VLAN；上网 PPPoE 与 PON O5 状态正常。
- 约 48 秒的换台采样中，`lan1` 仅看到 24 个 SSDP 发现包（`239.255.255.250:1900`）。`mux-dn1` 和 `mux-up1` 没抓到 IGMP 或节目流，两个接口的包计数也没增长；`pon0` 没抓到过滤范围内的 `3169/3799` 报文。桥 MDB 未见 IPv4 频道组，PON 专用 snooping 关闭且无转发表项。
- 用户确认 IPTV 用 PPPoE。21:48 复查：ONU 的 `ifstatus itv` 报 `NO_DEVICE`，仍绑定已不存在的 `br-iptv`；`/proc/net/pppoe` 只有 `ct-wanup` 的上网会话。再次按 PPPoE Discovery/Session（`0x8863/0x8864`）抓包：两个 `mux` 口均为 0；`lan1` 与 `pon0` 上带 VID 3169/3799 的 PPPoE 帧均为 0。只换台未必会重新发起 PPPoE，采样结果也不能排除其他设备或路径有会话。
- 当前无法验收 PPE，先明确 IPTV 的拨号端。若 ONU 拨号，要先解决 `itv` 绑定失效；若下游设备拨号，核对下游接入 VLAN 及到 `lan1` 的 VID 3169，并在拨号窗口按 PADI → PADO → PADR → PADS 和会话 ID 逐段跟踪。PPPoE 建立后，在终结端 PPP 接口抓解封装的 IGMP/节目流，并单独检查是否另有 3799 上的原生组播；直接在以太网桥口用 `igmp` 过滤会漏掉 PPPoE 内层。PPE 的原生组播表不能替代 PPPoE 会话验证。

### 机顶盒重启后进入直播（`<internal-ip>`，同日 21:50–21:52）

- 用户重启机顶盒前，`lan1`、`mux-dn1`、`mux-up1` 和 `pon0` 已开始抓包；用户确认已进入直播。重启与播放期间两个 IPTV 子接口的 RX/TX 计数保持 `0/14` 和 `5/8`，桥 MDB 没有频道组，本机仍只有 `ct-wanup` 的 PPPoE 会话。
- 直播期间追加 14 秒无 VLAN 预筛选采样：`pon0` 抓到的 **5,202** 帧均为 **VID 784 的 PPPoE**；`lan1` 抓到无标签和 VID 9 的流量，两个 `mux` 口均为 0。能进入直播不代表经过了 ONU 的 `3169` 桥或 `3799` 组播路径；也不能凭上网会话上的背景流量断言节目一定走公网。先确认机顶盒实际接入（网线/Wi-Fi、下游端口）及 IPTV 的拨号设备，再在实际终结端抓包。本轮没有节目组可用于 PPE 验收。
- 用户确认物理拓扑：机顶盒接交换机的 VID 3169 无标签口；交换机用带 VID 3169 标签的 trunk 接 ONU `lan1`。21:55 核对：ONU 两个 VID 3169 子接口均处于桥转发状态，`lan1` 入方向采样 1,334 帧，仅有无标签或 VID 9，`mux-dn1` 自创建以来仍为 0 RX。下一步在交换机上核对机顶盒接入口的 **PVID**（只配置出方向 untagged 不一定改变入方向 PVID）、机顶盒 MAC 学习到的 VID，以及 ONU 上联口是否允许并以 tagged 发送 VID 3169。必要时镜像接入口和上联口，在同一次拨号中追踪同一源 MAC 的 PADI。现有 ONU 证据不足以断定是交换机配置、机顶盒实际联网路径或其他环节的问题。
- 用户随后确认机顶盒口 PVID 为 3169，并提供机顶盒 MAC `20:be:b4:32:50:4f`。21:57 起按该 MAC 被动抓包 30 秒，`lan1`、`br-lan`、`mux-dn1`、`mux-up1` 和 `pon0` 都是 0 包，光猫网桥 FDB 也未见该 MAC；`mux-dn1` RX 仍为 0。优先在交换机的动态 MAC 表查实际学到的端口和 VID。若只在正确接入口的 3169 学到，再镜像光猫上联口核对是否发出带 3169 的 PPPoE；若查不到，先确认该 MAC 是否是机顶盒当前使用的有线接口地址及接入口 RX 是否增长。

### 找到机顶盒实际走的 ONU：`<internal-ip>`（同日 22:01）

- `<internal-ip>` 是 XG-040G-MD（`20261111-8e02d129`，内核 `6.18.60`），XG-PON O5、业务就绪。`br-mux-1` 从 `mux-dn1` 学到机顶盒 MAC `20:be:b4:32:50:4f`，从 `mux-up1` 学到 PPPoE 对端 MAC。实际线路是 `pon0 / VID 3169 ↔ mux-up1 ↔ br-mux-1 ↔ mux-dn1 ↔ lan1 / VID 3169`；驱动将 VID 3169 映射到 **GEM 1337 / Alloc-ID 1081**。此前在 `20.1` 的零流量不构成交换机配置故障的证据。
- 22 秒采样在 `lan1` 上抓到发往机顶盒的 **18,472** 帧和来自机顶盒的 **217** 帧，均为 VID 3169 的 PPPoE 会话帧；两个桥口可见同一会话，下行样本为会话 `0xec45` 内的 UDP `225.0.4.144:7980`。外层以太网目的 MAC 是机顶盒的单播地址。样本在 `pon0` 上为 PCP 2、`lan1` 上为 PCP 0；VID 保持 3169。ONU 只在本机终结上网 PPPoE（VID 466），IPTV 会话由桥透传至机顶盒。
- `br-mux-1` 与 PON 专用 snooping 均关闭，没有频道 MDB/IGMP 转发表。PPE `entries` 可见匹配机顶盒和 PPPoE 对端的两条 L2B，状态均为 `UNB`，`bind` 未找到匹配；`ponctl igmp ppe 225.0.4.144` 返回 `EINVAL`，不能将其解释为组播表项 `absent`。本轮证实了 IPTV 透传，未证实硬件卸载。
- **此线路若需要提速，先评估 PPPoE 二层桥卸载。** 以外层 `VID + EtherType + PPPoE Session ID + 两端 MAC/方向` 识别流量，核对 `UNB → BND`、正确出口、计数与会话清理。不要为内层频道地址添加原生 PON IGMP/PPE 规则；它不是 ONU 桥看到的外层转发键。原生组播的验收仍应另选能直接观测到原生频道组的线路，例如 `30.1` 的 VID 4035。

### `<internal-ip>` 原生组播：IGMP 上行可达，下行 VID 未接入桥（同日 22:11–22:14）

- 设备也已切换单线复用。机顶盒 MAC `98:ee:8c:22:28:9e` 学在 `mux-dn1`；实际路径为 `lan1 / VID 297 ↔ mux-dn1 ↔ br-mux-1 ↔ mux-up1 ↔ pon0 / VID 297`。旧 `br-iptv`、`ct-iptv-mc` 不存在，`lan2` 无载波。OMCI/GEM 映射中 297 对应 GEM 1550 / Alloc-ID 1038。
- 捕获机顶盒的 IGMPv2 Report/Leave（`231.10.23.71`、`239.253.112.17`、`239.253.112.18`）。`231.10.23.71` 的 Leave 和 Report 在两个桥口及 `pon0` 都有对应报文，物理口均为 VID **297**；Linux bridge MDB 学到了频道组，`mux-up1` 被识别为组播路由端口。没有观察到该机顶盒的 PPPoE 会话流量。
- PON 下行是**原生组播**：35 秒采样中，`pon0` 的 VID **4035** 抓到约 **12.6 万** 个 UDP 帧，其中有机顶盒订阅的 `.17`、`.18`。再按两个组播目的 MAC 同时抓三个口，12 秒内 `pon0` 收到 `.17` 的 **10,380** 帧（VID 4035、PCP 7），`lan1` 和 `mux-dn1` 均为 **0**。没有观察到原生节目流穿过当前桥。机顶盒侧仍有到其单播 MAC 的 TCP/UDP，不能仅凭流量确定播放源或回退行为。
- 当前没有将 `pon0.4035` 接入 IPTV 数据路径；PON 专用 snooping 关闭，PPE 没有匹配的 `BND`，组查询返回 `EINVAL`。优先在可回退的窗口验证软件转发如何把 **297 上的控制面**和 **4035 的下行数据**配对，向机顶盒侧仅放行所订阅的节目组，并保持控制报文走 297、避免把全部下行组播泛洪到 LAN。软件路径验证通过后，再做 PPE A/B。不要把 `10.1` 的 PPPoE 二层桥卸载方案套用到这条线。

### `<internal-ip>` 单线复用修复（同日 22:22–22:25）

- 已在运行设备上保存定向配置：`pon0.4035`（`iptv-mc4035`）只作为原生 IPv4 UDP 组播的下行入口接入 `br-mux-1`，机顶盒侧仍由 `lan1.297` 送出。IGMP 上行仍由 `mux-up1` 走 `pon0.297`；禁止转发到 4035 口，关闭机顶盒侧未注册组播泛洪，并保留 Linux bridge snooping。交换机和 LuCI IPTV 表单均未改，现有 trunk 只交付 297。
- 抓包验收：第一轮 `pon0.4035` 同时有九个节目组，`lan1` 的 VID 297 在该采样窗口只出现已订阅的 `239.253.112.12`；保存后再抓到另一已订阅组 `239.253.112.32:9000` 从 `lan1` 以 VID 297 发出。上网 PPPoE 在线、PON O5 且 `service_ready=1`。电视端实际画面、完整换台/退组和 PPE 卸载仍需分别验收；未重启设备验证恢复。
- 设备持久化文件：`/etc/hotplug.d/iface/25-onu-iptv4035`、`/etc/onu-iptv4035.nft` 和防火墙 UCI 的 `firewall.onu_iptv4035`。已用 `sh -n`、完整 `fw4 print` 的 `nft -c` 和手动 `ifupdate` 验证。源码副本在 [`iptv-4035-handoff/`](iptv-4035-handoff/)；它按本机拓扑和 LuCI 配置匹配，不是通用固件默认设置。原配置备份在设备 `/root/onu-iptv4035-backup-20261113/`。
- 如需撤销，在设备删除上述两个自定义文件，运行 `uci -q delete firewall.onu_iptv4035; uci commit firewall`，然后依次运行 `ip link del dev iptv-mc4035`、`bridge link set dev mux-dn1 mcast_flood on mcast_router 1`、`nft delete table bridge onu_iptv4035`。不需要重启或还原整份防火墙文件。

### `30.1` 换台体验跟踪（同日 22:31–22:33）

- 用户报告：4K 换台会黑一会儿；普通 HD 先通过 FC 快启立即出画，切到组播时画面回退几秒。抓包没有频道名与画面时间标记，不能把具体组地址直接标成 HD 或 4K。
- 四个可对齐的组从 `mux-dn1` 首个 IGMP Report 到同接口首个目标组 UDP/9000：`239.253.112.108` 约 **16 ms**、`.129` 约 **72 ms**、`.103` 约 **31 ms**、`.72` 约 **13 ms**；相应 IGMP 转发到 `mux-up1` 约 **0.07–0.13 ms**。部分 `START` 样本在两个独立抓包点先后次序不一致，长采样的机顶盒侧抓包也有内核丢包；这些数值只描述同一观测点，不能用来推导精确的跨口首包延迟或业务丢包率。
- `.133` 样本中，机顶盒侧单播 UDP 大流比发出 IGMP Join 早约 **1.75 秒**，加入后约 **24 ms** 已在机顶盒侧看到节目 UDP/9000。这符合先快启单播再并入组播的时序，但仅靠报文到达时间不能判断画面为何回退。另一次 13 秒窄过滤抓包，机顶盒侧 `.133` 和 `.131` 的 UDP/9000 最大包间隔分别约 **3.3 ms** 和 **10.8 ms**，无超过 250 ms 的空档，VLAN 297 上行子接口未看到下行原生组播。同步短测中 ONU 接口错误/丢弃计数未增长。
- 当前证据未显示 ONU 桥将 Join 或节目流扣住数秒，不改已验证的 VLAN/IGMP/PPE 配置。复测应各选一个已知 HD、4K 频道，标出按键、黑屏起止/画面回退时刻；窄过滤捕获单播快启与同频道组播，先识别媒体封装，再对齐 RTP 序号/时间戳或 MPEG-TS PCR、PTS、首个可解码关键帧；必要时镜像交换机的机顶盒接入口。这样才能区分快启/组播时间轴、关键帧等待和 ONU 后段转发问题。

### `30.1` HD / 4K 互切黑屏复测（同日 23:00）

- 用户报告 HD 和 4K 互切黑屏约 3 秒。设备仍是 `luci-app-onu 0.1.0-r40`，23:00 只读检查和抓包，未部署 r45 或重载配置。临时组播脚本与规则的 SHA-256 和留存副本一致。
- 在 `mux-dn1` 观察到三次完整的 FCC 单播到直播组播接续。FCC 请求到首个媒体 UDP 约 4–5 ms，三个单播媒体流在 `mux-up1` 和 `mux-dn1` 的包数一致。IGMP Join 经 297 上行；`.41`、`.91`、`.39` 从 Join 到下联节目组播首包分别约 139、10、357 ms。
- 三组的首个节目组播包分别比最后一个快启单播包早约 1、4、10 ms，RTP 序号分别相同、重叠 6 和 8 个，未见交接处的序号缺口。`iptv-mc4035` 的组播首包到 `mux-dn1` 约 13–23 μs。样本中光猫下联未出现对应三秒的媒体断流。此抓包点位于交换机之前，不能证明机顶盒实际收包或已成功解码。下一步优先镜像机顶盒接入口，结合黑屏起止检查首个可解码帧和媒体时间轴。

### `30.1` 机顶盒侧下行复测（同日 23:26）

- `1111.pcapng` 从交换机机顶盒接入口下行抓取，时长 17.618 秒，共 33,669 帧。捕获了目的 MAC 为 `98:ee:8c:22:28:9e` 的 FCC 单播和直播组播；未捕获机顶盒发出的请求或 IGMP。下表时间从抓包首帧起算。

| 目标组 | FCC 首包 → 最后一包（秒） | 直播组播首包（秒） | 交接 |
| --- | --- | --- | --- |
| `239.253.112.91`（HEVC） | 3.694272 → 5.021044 | 5.013418 | 重叠 7.626 ms，9 个相同 RTP 序号/时间戳的 TS 负载逐字节一致 |
| `239.253.112.39`（H.264） | 12.216553 → 14.317222 | 14.312989 | 重叠 4.233 ms，3 个相同 RTP 序号/时间戳的 TS 负载逐字节一致 |

- 两次按 RTP 序号合并 FCC 与组播后均连续。两条 FCC 流在首包后约 1 ms 已看到视频参数集和 IDR 起始；仅从组播开始解析时，首次看到 IDR 起始分别是 FCC 首包后的约 1.73 秒和 2.93 秒。这只是比对线索，不代表机顶盒实际解码或显示的时间。
- 若同样本确实黑屏约三秒，抓包不支持机顶盒网线侧缺少快启流或交接断流。优先对齐按键、恢复出画和 FCC 首包时间，必要时结合机顶盒的解码/HDMI 日志或录像，确认机顶盒是否采用 FCC、是否等待组播 IDR，或是否发生输出模式切换。

## 测试步骤

顺序：先在 `<internal-ip>` 验证组播流量较明显的线路，再用 `<internal-ip>` 的独立 IPTV PPPoE 做对照。两条线路各自记录结果，保留原有上网、IPTV、语音和管理配置。先跑只读基线；需要开关驱动或 MVLAN 的 A/B 测试只在可回退的测试窗口进行。

### A. 记录现场和换台基线

在 ONU 上执行；先确认机顶盒侧真实端口。实际设备的工具名为 `ponctl`，其他构建可能叫 `airoha-ponctl`。

```sh
ubus call system board
ponctl --device pon0 status
ponctl --device pon0 data-path show
pondctl datapath --line line0
ponctl --device pon0 igmp show
ponctl --device pon0 igmp mvlan list
ponctl --device pon0 igmp fwd
cat /proc/net/vlan/config
bridge link show master br-iptv
bridge mdb show dev br-iptv
ip -s link show dev pon0
ip -s link show dev ct-iptv-mc
```

用独立 SSH 窗口在机顶盒口、桥和 PON 口同时被动采样。以下命令以 `30.1` 的原独立端口配置为例。`30.1` 现用单线复用，换成 `mux-dn1`、`br-mux-1`，并加抓 `mux-up1` 和 `lan1`；PON 仍用 `SVC=297`、`MC=4035`。`20.1` 单线复用同样观察 `lan1`、`mux-dn1`、`mux-up1` 和 `br-mux-1`，PON 用 `SVC=3169`、`MC=3799`，但当前这台机顶盒的直播实际在 `10.1`。先启动抓包，再打开频道 A → 换到 B → 退出播放；重复至少三轮并记录动作时间。`-p` 避免抓包工具额外开启混杂模式。

```sh
# 窗口 1：机顶盒侧 IGMP 查询、加入和离开
timeout 60 tcpdump -p -nn -e -tttt -i lan2 -s 128 'igmp'

# 窗口 2：桥上的 IGMP；桥或硬件卸载路径可能不会把所有帧交给抓包
timeout 60 tcpdump -p -nn -e -tttt -i br-iptv -s 128 'igmp'

# 窗口 3：PON 上的服务 VLAN 与组播 VLAN；保留方向、标签和组地址
SVC=297; MC=4035
timeout 60 tcpdump -p -nn -e -tttt -i pon0 -s 128 \
  "(ether[12:2] = 0x8100 or ether[12:2] = 0x88a8) and \
   ((ether[14:2] & 0x0fff) = $SVC or (ether[14:2] & 0x0fff) = $MC)"
```

如果 PON 抓包被业务流量刷屏，先从窗口 1 找到频道组 `GROUP`，再分别在 `ct-iptv-mc` 和 `ct-iptv-svc` 上用 `igmp or (ip and dst host GROUP)`（将 `GROUP` 换成实际 IPv4 地址）缩小范围。没有查询、报告或退组时，先区分机顶盒行为、桥 MDB、proxy、上游控制报文和数据是否可见；没抓到 Leave 的场景要等实际老化时间。若现网确有 IPv6 IPTV，另做 MLDv1/v2 和 IPv6 组播对照；仅有 IPv4 样本时将 MLD 标为未验证。

### B. 核对 PPE，并在测试窗口做 A/B

本轮实现的是 **已有 BND 表项的维护**：合并 LAN 口掩码，退一个口只去掉对应位，最后一口退组或老化后使表项失效。LuCI 从 r46 起只管理网桥侦听；以下 `ponctl` 步骤只用于隔离的测试板。先用已具备 BND 表项的同 VID 环境验证维护逻辑。现网 30.1 的报告 VID 297 与直播数据 VID 4035 不同，继续使用软件桥。

本地验证：xPON 和 PPE 的 ARM64 对象编译通过；PPE 使用重建的 6.18.60 驱动源码和现成的 6.18.55 构建头文件。模拟表验证了掩码合并与缩减、最后一口删表、同 MAC 不同 VID、歧义匹配和 SRAM 读写超时。未生成整机镜像或上板。L2B 的匹配仍依赖组播 MAC 和 VID，不能证明完整的 IP 源/组或 PON 入口身份；有这些歧义的拓扑先留在软件路径。

1. 换台前、频道 A 稳定、切到 B、退出后各记录一次 `bridge mdb show dev br-iptv`、`ponctl --device pon0 igmp fwd`。对实际频道组执行 `ponctl --device pon0 igmp ppe "$GROUP"`，记录状态和 `port_mask`，与实际 LAN 端口核对。两台当前驱动 snooping 关闭，基线没有对应 PPE 表项不代表故障。
2. 先保存 `igmp show`、`igmp mvlan list` 的原值和可执行的恢复步骤。仅在测试窗口，在同一台板、同一频道、同一拓扑下，对照现有设置与开启 PON snooping 后的表现。若基线开关与本文一致，可用 `ponctl --device pon0 igmp set --enable 1 --snooping 1` 单独验证 IPv4，测试结束用 `ponctl --device pon0 igmp set --snooping 0 --enable 0` 恢复，并回读。原值不同就恢复实际原值。首轮不同时开启 MLD、fast leave 或 MVLAN，避免无法定位差异。
3. 对照 `/sys/kernel/debug/ppe/bind` 确认 L2B 的入、出 VID 和 BND 状态。`igmp ppe` 的 `absent` 表示没有匹配项；`probed` 表示匹配项的端口掩码为零；`present` 表示查到了非零掩码。该回读按推导的组播 MAC 匹配，**不含 VLAN**；有多个匹配项时报 `ENOTUNIQ`，只有一项也无法排除同 MAC 的 IP 组。`ENODEV` 则先核对运行固件的 `CONFIG_AIROHA_PON_COMPAT` 和 PPE 接口。
4. 每种设置在相同背景负载下观察首帧时间、丢包/卡顿、`top`（或 `top -b -n 1`）的 CPU 数据和接口收包增量。退出后核对旧组按实际定时器清理；有第二个订阅端时，确认一个端口退出不影响另一个。若软硬转发同时可见，留意重复包；硬件转发可能绕过 CPU，不能只用 `tcpdump` 抓包数量判定吞吐。
5. 仅在确有隔离需求时单独验证 MVLAN：按现场拓扑确认驱动观察的是报告 VID 还是数据 VID，再原子下发测试表，分别测试允许和拒绝组。**MVLAN 不建 PPE 表项并不等于 CPU 慢路径已阻断组播。** 如果需求是完整隔离，要独立验收桥/软件路径；测完恢复原始表和开关。

验收分开记：① 机顶盒能收播、换台和退出，其他业务无回归；② 预期频道组实际进入 PPE、出口正确、清理正常，无错口或重复转发；③ 在同等负载下有可复现的 CPU 收益。只通过①时，记录“业务可用，卸载未证实”；只看到 PPE 表项时，也不能写“硬件转发已通过”。

表项维护验收用两台接在不同物理 LAN 口的客户端：先后加入同组，确认两个端口位都出现；让第一台退出，确认退组宽限期后只剩第二个端口位、第二台播放不中断；再让第二台退出，确认该项离开 BND。另测宽限期内重报、无 Leave 的老化和同 MAC 不同 VID 不被改动。若两台客户端都经同一交换机上联进入同一个 ONU 口，PPE 只能看到一个物理口，不能用这个拓扑验证两位掩码。

30.1 跨 VLAN 卸载的下一步：把桥 MDB 的订阅端口与真实 PON 数据入口关联，再实现首次绑定和出口换标。绑定前必须区分数据 VID、业务 VID、入口、组与源，明确单一硬件转发的生效条件。上板时同时检查 PON 侧 4035、交换机上联 297、机顶盒口无标签；按上述退组矩阵核对表项与实际出流，比较同负载下 CPU，并用线侧抓包排查重复 RTP。不能用报告 VID 297 直接匹配数据 VID 4035。

## 拟移植要点与触发条件

| 可复现证据 | 优先改哪里 | SDK 参考点 |
| --- | --- | --- |
| 加入报文到达，但组播表没建、老化错误，或 IGMPv3/MLDv2 源过滤错 | `pon_drivers` 的 `airoha-xpon/src/airoha-xpon-igmp.c`；先查 bridge/PON hook 所在位置和实际报文版本 | `private/gpon_igmp/`、`private/xpon_igmp/`：报告解析、源过滤、退组和老化语义。VEIP 与端口要按现有拓扑映射，不照搬厂商端口号 `21`。 |
| 软件组表正确，PPE 不下发、端口掩码错误、退出后有残项，或 VID/MAC 碰撞 | 核对驱动提交的组/源/VID/端口，以及主仓库 PPE 的 `airoha_ppe_mc_update`、`clear`、`get_portmask`；确认当前硬件表能区分哪些键 | `private/hw_nat/ra_nat_multicast.c`：端口聚合和更新/清理的行为。优先验证 AN7581 已支持的 LAN 口；WLAN、XSI 和多个 VID 先保持已知安全的转发路径，实测有需求再扩展。 |
| 控制流与数据流分处不同 VID，或 OLT 实际下发的换标规则未执行 | 先判定是 `onu_config` 的 IPTV 桥接/proxy、OMCI 业务配置，还是驱动/PPE 问题 | `private/pon_vlan/`、`private/xpon_map/`：参考对应的匹配和动作语义。只有抓包证明需要标签改写时，才补具体规则；不把这两条线的 VID 写死到驱动里。 |
| 某一类流量只在启用卸载时异常，关掉卸载即恢复 | 给现有 PPE 路径增加最小适用条件的 CPU 回退，并用同一流量做开关对照 | `private/hw_nat/ra_nat_offload.c`：只比较实际相关分支；`FORCE_TO_CPU` 枚举不是通用免卸载清单，不照搬 OOKLA 或隧道类别。 |

保持现有 `airoha_eth`/PPE 架构，不引入整套 `hw_nat`、`ecnt_hook` 或厂商私有 `sk_buff` 字段。SDK 文件逐项核对授权；未确认可再分发时，用公开协议和可观察行为描述需求，由现有架构独立实现。

## 交给后续 AI 的入口

- 固件仓库：`target/linux/airoha/patches-6.18/920-20-net-airoha-legacy-xpon-compat.patch`（PPE 组播接口）、`9995-net-airoha-complete-ppe-offload.patch`（PPE 规则与端口映射）。
- 独立 feed：`openwrt-pon-drivers` 的 `airoha-xpon/src/airoha-xpon-igmp.c`、`airoha-xpon-netlink.c`、`docs/mvlan.md`；`OpenWrt_ONU_CONFIG` 的 `luci-app-onu/root/usr/libexec/iptv-apply` 和 `airoha-pon-daemons/src/src/omci/`。提交修复时先确认实际运行版本，勿把本地 feed HEAD 当成现网代码。
- 交接记录每轮至少包含：`设备/版本｜组地址与源｜机顶盒口｜报告 VID / 数据 VID｜加入/首帧/退出时间｜MDB｜PON fwd｜PPE 状态/掩码｜CPU/丢包｜已恢复设置`。先用这些数据把问题定位到配置、协议、驱动或硬件，再决定是否移植；没有证据的分支标为待测。
