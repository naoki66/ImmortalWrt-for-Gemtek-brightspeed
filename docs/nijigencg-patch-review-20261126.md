# nijigenCG XR1710G 补丁吸收审查（2026-11-26）

## 审查基线与结论

参考仓库固定在 [`783cc95b57f673f26eee904d3f6f45c518c55d5a`](https://github.com/nijigenCG/ImmortalWrt-for-Gemtek-brightspeed/commit/783cc95b57f673f26eee904d3f6f45c518c55d5a)。
[BENCHMARK_REPORT.md](https://github.com/nijigenCG/ImmortalWrt-for-Gemtek-brightspeed/blob/783cc95b57f673f26eee904d3f6f45c518c55d5a/docs/BENCHMARK_REPORT.md)
的标题仍写 Phase G，但正文已补充到 2026-11-26 Phase J v2。
本地基线为 `fb3c4721b0e9a4afa28292c9f1fe046259cce739` 加当前工作区，
包括尚未提交的 AP 固件和 `npu_tx_band_map=2` 实现。
两边 mt76 均固定在 `0936617dc529ff9da0385221d3fa6de732231177`，因此可以选择性回移植。

优先吸收稳定性与正确性修复：`126-v2`、解包 `132`、`134`、
`201–221`（含 `218a/b/c`，共 24 个）、`913/914`，以及 iwinfo `998/999`。
保留本地重做的 `128/129`、NPU 开关、TX 映射和热管理。
网口状态、硬件统计和 PMU 可随后独立合入。
IRQ 分核与 6 GHz 关闭 beamformer 作为下一轮实机 A/B 项；
不把参考仓库的吞吐数字当成本固件的性能结果。

初次审查仅新增本文件，并在临时源码树验证组合。随后按用户授权吸收核心驱动、
iwinfo、网口诊断与 PMU，实施与编译记录见文末。

## 第一批：mt76/NPU 核心修复

| 补丁 | 处理意见 | 本地适配重点 |
| --- | --- | --- |
| `126-mt76-npu-fix-rx-ring-handling.patch` 的 v2 | 优先替换本地旧版 | 保留 refill 后才交还槽位的策略，增加 `dma_wmb()`、无 refill 不写索引、`READ_ONCE()`、fragment 上限和 OOM 回收。仍需压测 RX 队列与内存回收。 |
| `132-mt7996-guard-MCU-reset-before-registration.patch` | 优先解包使其生效 | 本地文件实际创建另一个同名补丁，不改驱动；参考版直接修改 `mt7996/mcu.c`，在 `hw_init_done` 前禁止安排恢复工作。不能仅看构建成功判断原补丁已生效。 |
| `134-mt7996-use-five-second-channel-MIB-query-deadline.patch` | 可以吸收 | STA_REC、BSS_INFO 使用默认超时来自上游 `461aea7afc68`；GET_MIB_INFO 恢复默认 5 秒是本地扩展，应区分来源。保留 `135` 的温度查询专用 3 秒及遥测错误处理。 |
| `201–207` | 按依赖顺序一起吸收 | A-MSDU 生命周期、RRO 的 QoS/TID、BA 释放时 PN 检查、CCMP-256/GCMP/GCMP-256 防重放，以及重放帧整条子帧链回收。`206` 还避免安装 IGTK/BIGTK 时破坏数据帧 PN 状态。 |
| `208–210` | 可以吸收 | RX WCID 判空、重关联恢复 flags、仅删除实际添加过的 RX NAPI。涉及所有使用 mt76 公共接收路径的选中驱动，不能只验 XR1710G 吞吐。 |
| `211–212` | 可以吸收 | 修正当前信道的 SKU 限制和监管域变化后的 BSS TX 功率保留；这不是提高或绕过功率上限。 |
| `213–216` | 可以吸收，`216` 需重基 | 重载固件后重读 MIB 基线、重发 global WCID / Beacon 速率表、L1 SER 后恢复工作信道与 DFS 状态。`216` 的信道恢复应放在本地 `129` 的失败升级分支之后。 |
| `217–219`，含 `218a/b/c` | 按依赖顺序一起吸收 | reset 清 PS、仅对 MLD 应用 PS bitmap、STA 移除和 reset 清 TWT、持锁遍历 TWT，以及 TWT/PS 状态分离。需覆盖非 MLO、MLO 和省电终端。 |
| `220–221` | 成对吸收并重基 | 先同步 airtime 软件基线，再减少与固件竞争的 ADM 清零。保留本地 `msta->seclink_id` 和 NPU station 删除。`221` 并未消除 airtime poll 中所有 WTBL 竞态，不能称为完全修复。 |
| `913-mt76-mt7996-clean-up-truncated-txfree.patch` | 建议吸收 | TXFREE 线性化、固定头和完整 word 边界检查；截断时退出解析但仍执行已完成前缀的队列唤醒和 free_list 回收。OOM 时只解析线性区，不回收未经确认完成的 token。属于社区加固，不算入上述 24 个上游提交。 |
| `914-mt76-mt7996-free-rro-drop-buffers.patch` | 建议吸收 | `rx_check` 拒收或 `build_skb` 失败时，把已经脱离 RX token 所有权的原始页归还 page pool。需要验证丢包与 OOM 分支没有重复释放。 |

### 必须保留或单独处理的本地实现

- `128/129`：保留当前版本。参考仓库 `129` 重试失败后只记日志，随后仍清 reset flags、唤醒队列；本地会升级到完整 reset，并处理部分初始化后的 NPU 停止和锁关系。参考 `128` 也没有本地每次重试前停止 NPU、传播停止错误的处理。
- `130/131`：保留加载时 NPU 开关、无 NPU 路径保护，以及已经实现的 XR1710G 双 HIF TX 分配。参考 `9998` 提供运行时可写参数且缺少本地板型约束，不应覆盖当前实现。
- `133`：本地同样是双层包装，当前不作用于驱动。建议在核心修复批次清理这个无效文件，避免误以为已有 shutdown 防护；不要直接解包启用。其清 Bus Master 的操作没有协调 NPU DMA，停机时序需要另立补丁审查。
- `135`：保留当前 B12 stock ADC、热缓存、reset 状态保护和遥测策略。参考仓库删除它不能作为本地删除的依据。
- `929-03`：本地已经是直接修改 PHY 的有效补丁。参考仓库因双层包装无效而删除其副本，不适用于本地；不能照抄删除。

### 上游提交追溯

逐一从 `openwrt/mt76` 原始提交下载 `.patch`，使用 `git patch-id --stable` 比对。
21 个一致；`218b`、`220`、`221` 不一致，差异分别为 reset 上下文、
保留 NPU station 删除的上下文，以及该调用附近的空行处理。
未发现这三项更改上游修复意图，但仍需本地重基。

| 编号 | openwrt/mt76 原始提交 |
| --- | --- |
| 201 | `6a2f14547f724e6c4f882cfb44e81f04e6e82357` |
| 202 | `9a5227284c5ab94788eb41c2f1474e4111cc9708` |
| 203 | `06025c1cab20bb8aba788d502a43687882f120e7` |
| 204 | `028951c4bf7820a70669755d3f0519d19c0d5e49` |
| 205 | `aa7fc23961a115cf1cc54db7f19ef9bcda269438` |
| 206 | `3c17c4d96e584233334935416abfac23fb0f5617` |
| 207 | `3115dbc9eedfa2d37b1e14c0bfb396e58263efbf` |
| 208 | `8f2975b18a5e9fd20891ebe2e42182efa2a8865d` |
| 209 | `06ff80b55450685ac53653f217fab76ab62100d3` |
| 210 | `8d67c5c7782c2a0c9fab8fcdda0657fd7cc55e5a` |
| 211 | `9b06eef071847f1abc1d46aedf9eceb1554b5660` |
| 212 | `08feb26e5be0c3a3b7bff61cd393f56ba7ae793e` |
| 213 | `c6d10d23f8c03ecf32c74405d18a7067365a3d40` |
| 214 | `83520a045a45de7164e757fc983c02cd3da24b5c` |
| 215 | `a0007bb6e63db1bb5237077c06657084e5b23c98` |
| 216 | `8f340d06f38327c1a2bbb8d1098889a7c9c86e8e` |
| 217 | `e3cc87292ff97a0352be3748fe9624f790812c51` |
| 218 | `4bbb6457ff86f1aa7ae76368dc148b9fc9176811` |
| 218a | `2b4a2a162a1b6ed3cf1e38af57dbdeaeec3a8630` |
| 218b | `8c5c04e07ae2722aea0a58e5a8b15d469b8d2961` |
| 218c | `badbd18bab1bb3e9efcb63e9d305fab82845cacf` |
| 219 | `742a17ccb29e7fd0d0ef950ca5264ef78dd4d1aa` |
| 220 | `59f00daa9756fbc14bdaf605ca1c3a49d02a5d4f` |
| 221 | `a4bc3dd95b6e22bc9ac491f48efc3034c657fc89` |

## 第二批：界面、网口诊断和 PMU

| 补丁 | 处理意见 | 验收重点 |
| --- | --- | --- |
| iwinfo `998-fix-multi-radio-scan.patch` | 优先吸收 | 基于 UCI `radio` 索引和 `VIF_RADIO_MASK`，避免 single-wiphy 下借错频段或不受限 MLO 接口；禁用频段应走限定 radio 的临时 STA 扫描路径。不能把 UCI 节名尾号当硬件索引。 |
| iwinfo `999-fix-txpower-list.patch` | 与 998 一起吸收 | 支持 split-wiphy dump，按实际频率而非易重复的信道号匹配功率；验证三频、关闭某频段、自动信道和错误返回。显示正确不等于发射功率改变。 |
| `747-02-net-phy-realtek-report-actual-RTL826x-autonegotiated-speed.patch` | 建议独立吸收 | 从 PHY 实际状态解码速率，纠正 downshift 后仍按共同 advertised 能力报告速率的问题；测试 100M/1G/2.5G/5G/10G、拔插和 MDIO 错误。不是单向断流的修复。 |
| `9999-40-net-airoha-export-existing-hardware-ethtool-stats.patch` | 建议独立吸收 | 导出已有 GDM/NBQ 缓存的 29 项硬件计数，便于观察 PPE 流量与 CRC/drop。核对本地 `192/193` 等统计修复、锁上下文、连续采样与并发端口，不能把共享 GDM 计数当成单接口独占流量。 |
| AN7581 PMU 节点 | 可以吸收 | 只增加 `arm,cortex-a53-pmu` 节点，并确认内核配置、DTS 编译和 `perf` 实际可用；不复制参考 DTS 的保留内存、USB 或 thermal 差异。 |
| procd `001-watchdog-reconcile-timeout.patch` | 可独立评估，优先级低于驱动 | 以实际接受的 timeout 校正喂狗周期，对第一次 EINVAL 且能读回有效 timeout 的情形降低日志级别。当前默认喂狗周期 5 秒已短于报告中的 28 秒硬件上限，不能把少一条日志当成性能或恢复能力改善。保留本地 procd 其他功能和包版本演进。 |

## 第三批：需要实机 A/B 的性能和互通改动

| 改动 | 建议 |
| --- | --- |
| `airoha_eth.4→CPU1`、`mt76-npu.0→CPU2`、`mt76-npu.1→CPU3` | 值得优先实验。参考测试报告下行由 3061.93 到 3418.73 Mbps，属于该设备与工况的结果。本地已有 threaded-NAPI/mt76-tx 亲和性设置，硬 IRQ 分核是另一层；应整合进板型限定、可重入的 packet-steering 生命周期，按 IRQ 名和在线 CPU 解析，并验证生效掩码及 irqbalance 竞争。不要直接安装覆盖全 AN7581 的 `rc.local`。 |
| 6 GHz 关闭 `eht_su/mu_beamformer`、`he_su/mu_beamformer` | 作为明确可回退的兼容选项测试。参考仓库报告 WCN7850/一加 13 反馈停滞及过夜劣化，本地默认仍开启。先在 XR1710G 单独比较近距、弱信号、过夜和多终端；不要扩大到 W1700K、5 GHz 或全部用户。配置应写 radio 设备节，并按实际 band 确定 radio。 |
| `9997` 的 EHT320 sounding 位拼接 | 值得拆出小修复进一步核对；当前 `<< 1` 与参考 `<< 2` 存在差异。不要捆绑 `max_amsdu_num=8→31`，后者是单独的聚合行为变化。 |
| `9999` 的 EHT BF / HE BW320 / RC 同步 | 暂列实验。需要分别核对固件 TLV 语义、带宽切换、NSS、MLO 和不同客户端；参考固件仍通过关闭 6 GHz beamformer 绕过故障，不能据此宣布 eBF 问题已修复。删去或降级长期输出的 station 参数日志。 |
| `9995` Beacon Protection capability | 可作为功能扩展单独评估，先合 PN/IGTK/BIGTK 修复，再验证固件、hostapd、BIGTK 轮换和实际 Beacon MMIE；不是本次吞吐优化的必要条件。 |
| `9996` SKU / BF backoff debugfs 开关 | 暂不吸收进默认固件。参考报告中的关闭限制实验没有稳定正收益，且引入全设备发射功率控制状态；目前没有足够理由增加这条运行时控制路径。 |
| NAS 的 BBR / CUBIC 设置 | 吸收测试方法。它改变 TCP 发送端行为，应在同机同位置亮屏条件下比较，不能通过修改桥接 AP 的拥塞控制宣称改变转发连接的拥塞算法，也不泛化为 BBR 在所有网络都更差。 |

参考仓库关于 NPU TX 分流改变“上下行全路径”的说法超出了该出口函数本身的作用范围。
本地实现仅声明改变 PPE/NPU TX 出口，已有 5 GHz ring 活动验证，
但仍缺少高信号 6 GHz、路由/NAT、AP 专用固件和三频并发验收。
继续遵循 [本地 NPU TX/HIF 记录](xr1710g-npu-tx-hif-map.md) 的边界。

## 本轮验证与后续门槛

已完成：

1. 拉取参考仓库并固定 SHA，核对当前工作区已有功能，逐一比较 24 个上游提交来源。
2. 在原始 mt76 上应用本地全部 16 个补丁，确认 132/133 只创建嵌套补丁文件。
3. 直接追加参考候选时，`216`、`220`、`221` 在零 fuzz 检查中产生 reject：分别涉及本地 L1 失败升级、thermal 结构定义和 `seclink_id` 上下文。
4. 在临时目录重基上述三项。拟吸收组合为：本地补丁栈替换 `126/132`、排除无效 `133`、加入 `134`、24 个上游回移植与 `913/914`；保留其余本地补丁。共 42 个，使用 `patch -p1 --batch --forward --fuzz=0` 按文件名顺序全部应用成功。
5. 在本地固定版本 iwinfo `66bdd1a071895d91babc9b9228bb84626bbce226` 上，先应用现有 `100-multi_radio`，再应用 `998/999`，全部零 fuzz 成功。procd 固定版本 `fb6116870115a66686709017ecabfd724804bbdf` 的 watchdog 补丁也零 fuzz 成功。

以上为吸收前的审查结果，仅证明来源、补丁落点和组合的文本兼容性。
后续实施、模块编译和完整固件构建结果见文末；尚未进行本地设备运行验证。

实施时建议分成核心驱动、iwinfo、网口诊断/PMU、独立 watchdog、性能实验几批，
各自增加相应包 release，保留可定位的回退点。
核心批次至少验证 NPU 开/关构建、受影响 mt76 驱动构建、三频连接与重关联、
WPA2/WPA3/GCMP、MLO/非 MLO/TWT、省电终端、扫描/DFS 与 L1/完整恢复路径，
并进行持续上下行与 page pool/token 回收观察。
测速用外部有线端点穿过桥接 AP，确认 PPE 绑定、单核负载和网口计数；
AP 本机 iperf3 作为另一类终结测试单列，不与桥接加速吞吐混用。

分区布局相同不充分证明引导布局和 sysupgrade 兼容。
本次不吸收参考报告的强制刷写命令，不改变本地镜像和升级检查。

## 吸收实施与编译记录

2026-11-26 已实施：

- 替换 `126`，解包 `132`，删除无效双层包装 `133`；增加 `134`、
  `201–221`（含 `218a/b/c`）和 `913/914`。`216`、`220/221` 已适配本地上下文。
- 保留本地 `128/129/130/131/135`、`seclink_id`、NPU station 删除及现有 PHY 校准。
  mt76 release 从工作区原有的 6 增至 7。
- 增加 iwinfo `998/999`，libiwinfo release 从 1 增至 2。
- 增加 RTL826x 实际协商速率和 Airoha 29 项硬件统计补丁；
  仅向 AN7581 DTS 增加 PMU 节点，`1710.config` 启用 `KERNEL_PERF_EVENTS`，
  `1710-ap.config` 继承该设置。
- IRQ 分核、beamformer、聚合上限、功率 debugfs、Beacon Protection 和 watchdog
  暂不随此批启用，继续按上文的独立验证条件处理。

主机回归：

```sh
python3 scripts/tests/test-mt7996-npu-tx-map.py /path/to/pristine/mt76
python3 scripts/tests/test-mt76-npu-rx.py /path/to/patched/mt76
```

前者实际应用全部 42 个补丁，并在 WED 开/关两种构建下各通过 384 个 TX 路径用例；
后者抽取实际 `mt76_npu_dequeue()`，使用 AddressSanitizer/UBSan 检查队列环绕、
未完成描述符、槽位数量异常、fragment 上限、OOM 页归还和成功 skb 所有权。
`MAX_SKB_FRAGS=2/17` 各通过 2240 个用例。这不模拟真实 DMA 缓存一致性。
使用原有补丁栈运行同一 RX 测试，会在 OOM 后队列 tail 的断言失败，
确认该测试能检出本次修复的回收问题。远端实际构建源码也已通过这 4480 个 RX 用例。

编译机：`alex@<internal-host>`。独立测试目录：
`/home/alex/pon-nijigen-20261126-8a793daa`，初始匿名源码快照
`8a793daaba9cfecf3b117cf52499bdfc6d01178d`。
保留原编译目录中的未提交脚本，独立准备 target staging 与 kernel/package 构建目录，
复用已有 host/toolchain 缓存和下载缓存。未推送到 GitHub，也未刷写设备。

已完成 Linux 6.18.60 编译及 XR1710G DTB 编译。生成的 DTB 中，
`/pmu/compatible` 为 `arm,cortex-a53-pmu`，中断 cells 为 `1 7 8`；
内核 `PERF_EVENTS`、`ARM_PMU`、`ARM_PMUV3` 均为 `y`。
DTB 编译仍有既有 PCI bridge/unit-address 警告。

远端检查于 2026-11-26 14:34:28（UTC+8）完成，续跑退出码为 0，
日志包含 `NIJIGEN_COMPILE_CHECKS_PASSED`：

| 检查 | 结果 |
| --- | --- |
| `make -j6 target/linux/compile V=s` | 通过；包含实际生成的 Airoha Ethernet 与 Realtek PHY 对象 |
| XR1710G `compile-dtb` 与 PMU 属性检查 | 通过；有上述既有 DTS 警告 |
| mt76 NPU 开启编译 | 通过 |
| mt76 clean 后 NPU 关闭编译 | 通过；保存配置确认 `PACKAGE_MT7996_NPU` 未启用 |
| mt76 clean 后恢复 NPU 开启编译 | 通过；最终模块包含 NPU 符号 |
| iwinfo 编译 | 通过；生成 `libiwinfo20230701-2026.05.26~66bdd1a0-r2.apk` |
| AP 配置及 `check-ap-profile.sh` | 通过；AP 的 NPU 与 `KERNEL_PERF_EVENTS` 均启用 |
| 实际远端源码 NPU RX 主机回归 | 4480 用例通过，启用 ASan/UBSan |

mt76 输出包版本为 `6.18.60.2026.10.28~0936617d-r7`。
AP 检查仅验证配置复用与隔离，没有另行完成 AP 整机镜像构建。
该轮定向验证未包含完整固件打包；后续 1710 路由版打包记录见下节。
尚未进行设备刷写、实机 DMA/PMU 或性能回归，
仍需按上文验收条件测试三频、重关联、加密、TWT 和恢复路径。

测试脚本首次在切换 NPU 配置时误调用了 `scripts/config` 目录而退出（126），
已改用修改 `.config` 后运行 `make defconfig`，并从该阶段继续；此前内核和包编译结果有效。

现有 feeds 在 `make defconfig` 时报告 `fwknopd` / `luci-app-fwknopd` /
`FWKNOPD_GPG` 递归依赖；命令仍返回 0 并写出配置，本轮目标编译均成功。
同时仍有既有缺失 feed 依赖提示，因此不将本轮结果表述为完整固件无错误构建。
该 feeds 问题未混入本次补丁修改。

远端日志在测试目录的 `logs/nijigen-review/`；本地归档在
`bin/remote-build/nijigen-20261126/`（已忽略，不纳入源码提交），包括
`compile.log`、`resume.log`、`dtb.log`、`rx-test.log`、三份配置、状态及产物 SHA-256。
保留远端测试工作树与构建产物供后续核对。源码、补丁和测试文件通过 UTF-8/LF/无 BOM 检查，
全部候选文件（含未跟踪文件）通过临时索引 `git diff --cached --check`，
实际工作区通过 `git diff --check`。

## 1710 路由版完整固件

按用户要求，在同一编译机和独立测试目录执行 `1710.config` 的完整构建。
最终源码快照为 `11edd4044fe0cdb0b1cbcf9ac65dfb5afffb8011`，
本地及编译机均保留 `refs/codex/builds/xr1710g-20261126`，未推送到 GitHub。
远端目录仍为 `/home/alex/pon-nijigen-20261126-8a793daa`；目录名保留初始快照缩写。

首次完整构建生成镜像后，最终隔离检查发现共享内核配置中的
`CONFIG_AIROHA_PON_COMPAT=y`，因此未将该镜像作为合格产物交付。
已在 Airoha target makefile 中增加仅对 XR1710G 普通版／UBI 版生效的内核配置覆盖，
通过 `an7581/config-xr1710g` 关闭 legacy PON 兼容层，保留其他 PON 机型的共享默认值。
AP 与路由版使用同一 XR1710G 设备选择，因此共用该覆盖。
`scripts/tests/test-xr1710g-kernel-config.py` 实际调用 target makefile 和 Kconfig 合并器，
验证四种设备选择符号形式及共享默认值，五项均通过。

清理独立工作树内的内核及模块构建目录后，重新执行完整 `world` 构建；
于 **2026-11-26 16:45:08（UTC+8）** 以退出码 0 完成。
完整构建、镜像存在性检查、1710 配置／内核／包清单隔离检查均通过。
最终内核为 Linux 6.18.60，NPU、PERF_EVENTS 和 ARM PMUv3 开启，PON 兼容层关闭。
镜像内核、设备树及 rootfs 的 FIT 条目均已核对；元数据声明
`firmware_variant=router`、`supported_devices=["gemtek,xr1710g"]`。
包清单确认包含 mt76 r7、iwinfo r2，并且不含 AP defaults。

产物：

- 文件名：`immortalwrt-naoki66-20261126-11edd404-airoha-an7581-gemtek_xr1710g-squashfs-sysupgrade.itb`
- 大小：37,015,892 字节（35.30 MiB）。
- SHA-256：`e74911f552beed9711cb469e43521f5fa8e6fa37dd68555e8521fb116ed2ceae`
- 远端：测试目录的 `bin/targets/airoha/an7581/`。
- 本地：`bin/firmware/1710/20261126-11edd404/`，含镜像、包清单、构建配置、feeds 信息、profiles JSON 和校验和。

远端及本地副本的全部六项 SHA-256 均通过。
最终状态、完整日志、元数据、FIT 列表、配置合并回归及内核配置已归档至
`bin/remote-build/nijigen-20261126/world*`、`config-world`、`kernel-config-world`。
既有 fwknop 递归依赖提示仍在配置阶段出现，但本轮完整构建及最终校验均成功。
设备刷写和实机功能／吞吐验收留待后续进行。

## 2026-11-26 实机升级与上行性能回归

本节补充上述构建完成后的实机情况。18:18 左右对 `<internal-ip>`
执行正常保留配置升级，镜像校验与 `sysupgrade -T` 均通过，未使用强制升级。
设备重启后确认版本为 `20261126-11edd404`，三频 AP 和 AC agent 正常启动。
首次启动脚本覆盖了无线信道／功率，已从升级前备份恢复无线配置并 reload；
最终 `/etc/config/wireless` SHA-256 为
`16edb0c44757b6e40dc8c2c983889b16e26d1b9dd67c47305330988aa791b992`，
与升级前完全一致。网络、防火墙、DHCP、system、dropbear 配置也与备份一致。
LuCI 使用镜像内可用的 Argon 主题，未保留镜像中缺失的 naoki66 主题。

用户随后报告 OPPO Find X9 Ultra 在同一台 XR1710G、同一位置、同一 NAS
`<internal-ip>` 的网页测速中，原先上下行约 3800 Mbps，新版下行约 3700 Mbps、
上行约 2100 Mbps。按用户报告，上行相对先前下降约 45%；应按性能回归排查，
不能将本次补丁组合标记为实机性能验收通过。尚未完成同一时段的新旧固件 A/B，
也未定位到单个补丁。

22:57–23:02 的只读检查与 23:00:26 起约 50 秒采样发现：

- 对应终端连接在 `phy0.2-ap2`，6 GHz、320 MHz、2 spatial streams；
  测速相关连接为 `<internal-ip>` 与 NAS 的 TCP 8079 端口。
- `/sys/kernel/debug/ppe/entries` 同时存在终端到 NAS、NAS 到终端的 BND 项。
  这证明相关流存在硬件绑定，不能据此证明全程稳定或全部连接均已加速。
- AP 视角的 RX 是手机上行，TX 是手机下行。采样中的 EHT RX 速率在
  2882.6、3843.1、4322.6 Mbps 间变化；TX 在 2594.2–4803.8 Mbps 间变化。
  另有 6 Mbps 瞬时读数，不能直接当成测速期间持续的数据帧速率。
- 信号约 -51 至 -55 dBm。没有发现 MCU timeout、SER/reset、Oops 或 BUG。
- 有线 wan 为 10Gbps/Full；采样前后 GDM CRC/error/drop 均为 0。
  采样中未见 CPU 满载、softnet drop/time_squeeze 增长或 RX buffer 数量耗尽。
  这些是本次观测结果，不能排除短时问题或硬件内部丢弃。
- NPU 已启用，`npu_tx_band_map=2`，WED 未启用；无线配置仍与升级前一致。
- station 字节增量远低于同时观测到的硬件字节增量，不能用该字节统计直接
  计算此场景吞吐。当前驱动的 `tx_failed` 累加表达式还包含 `tx_retries`，
  不能把其与 `tx_packets` 的比值直接称为真实丢包率。
- PMU 已注册 `armv8_cortex_a53`，但设备没有安装 `perf`，硬件事件计数尚未验收。
  三频 iwinfo 功率列表可读，当前配置功率分别为 16/20/22 dBm。

下一步应使用同机、同无线配置、同 NAS 的对照固件：优先准备仅回退本轮
mt76 补丁组、保留本轮其余内核／iwinfo／诊断改动的镜像。若上行恢复，
再分别隔离 NPU RX `126`、RRO/加密相关 `201–210` 与其余 mt7996 改动。
这只是定位顺序，不表示已经证实这些补丁存在缺陷。避免同时改变带宽、
beamformer、IRQ 亲和性和 NPU 状态，以免对照无法解释。

本地私有采样归档：
`bin/firmware/1710/20261126-11edd404/deployment-<internal-ip>/oppo-uplink-capture-2259.log`。
该目录已被 Git 忽略，配置备份未纳入源码。

## 2026-11-27 mt76 对照固件与刷入结果

按用户授权制作并刷入 `20261127-635abaae` 对照固件。对照基于前述
`11edd4044fe0cdb0b1cbcf9ac65dfb5afffb8011` 快照，仅改变
`package/kernel/mt76/`：

- 从吸收前提交 `fb3c4721b0e9a4afa28292c9f1fe046259cce739` 恢复旧版 `126/132/133`。
  `132/133` 也恢复为原先的嵌套补丁形式，以复现吸收前实际行为。
- 移除本轮新增 `134`、`201–221`（含 `218a/b/c`）及 `913/914` 共 27 个文件，
  对照补丁栈共 16 个。
- 保留 `130` 中已有的 NPU 开关、XR1710G TX 映射，以及其他原有 mt76 补丁。
  mt76 包 release 使用 8 区分对照产物。
- iwinfo r2、网口速率／29 项统计、PMU 和 XR1710G PON 内核隔离均保留。
  未调整带宽、beamformer、IRQ 亲和性或 NPU 配置。

对照匿名源码快照为 `635abaaede734f9e1df27c9617636e05a524cb6f`，保留在本地及
编译机的 `refs/codex/builds/xr1710g-mt76-control-20261127`。
用户本地工作分支中的新版补丁栈继续保留；未推送 GitHub。
复用此前独立编译目录，先保存原版镜像归档，再清理 mt76 包并执行完整 world 增量构建。
编译于 **2026-11-27 00:53:29（UTC+8）** 以退出码 0 完成。

验证结果：

- 对照源码差异范围检查通过；16 个补丁均零 fuzz 应用。
- NPU TX 映射主机测试在 WED 开／关情况下各通过 384 个用例。
  本版恢复旧 RX 实现，先前用于新版 RX 的 OOM 回收回归结果不作为本版通过项。
- 最终内核配置与 `11edd404` 完全相同；构建配置仅版本号／版本 code 不同。
- 包集合完全相同，版本差异仅为 base-files 构建标识及五个 mt76 系列包的 r7→r8。
- FIT 设备树载荷完全相同。解压后的 kernel 载荷仅 55 字节不同，均为四处构建时间、
  一处 GNU build ID 及三个内置 cpio 头的时间字段；规范化这些元数据后逐字节相同。
- 镜像元数据声明 router 变体及 `gemtek,xr1710g`，FIT 和全部六项 SHA-256 校验通过。

镜像：
`immortalwrt-naoki66-20261127-635abaae-airoha-an7581-gemtek_xr1710g-squashfs-sysupgrade.itb`
（37,015,892 字节）。SHA-256：
`4e50f4af0a2d8d12d6c373b951bea07614d487cb404ba8a2c0ed1c16bc7f8d1c`。
本地产物在 `bin/firmware/1710/20261127-635abaae/`；构建审计、配置、包差异和
FIT 比较在 `bin/remote-build/mt76-control-20261127/`。

设备 `<internal-ip>` 已执行正常保留配置 sysupgrade，刷写前先完成本轮配置备份、
镜像哈希与 `sysupgrade -T` 验证。重启后版本及 mt76 r8 包均已确认；
boot ID 为 `5ac5e361-5d8a-4060-8c26-2f53bdf24959`。
已将首次启动脚本覆盖的无线配置从本轮备份恢复并 reload，
最终所有 `/etc/config/*` 文件哈希与本轮刷写前完全一致。

实机确认三频 AP 正常、无无线 setup failure，信道／功率分别为
2.4 GHz 1／16 dBm、5 GHz 36／160 MHz／20 dBm、6 GHz 37／320 MHz／22 dBm。
NPU 开启且 TX map 为 2，AC agent 和 HTTP 管理服务正常。
NAS `<internal-ip>` 可达，随后五次 ping 为 0.37–0.76 ms；初次唤醒时出现较高延迟，
未将其用于吞吐结论。初始内核日志未见 MCU timeout、驱动 reset、Oops 或 BUG。
设备上 mt7996e.ko／mt76.ko 的 SHA-256 与构建 rootfs 内文件相同。

对照已就绪，OPPO 手机同位置、同 NAS 的上下行测速结果待用户提供。
上行若恢复，应继续细分回移植组定位；若仍低，应扩大到旧版整机固件及终端／
测试端状态的同条件对照，暂不对单个补丁作因果判断。

### 对照吞吐反馈与后续只读检查

用户随后报告对照版上下行均约 **2600 Mbps**。相较新版报告的下行约 3700、
上行约 2100 Mbps，上行增加但下行降低，仍未恢复先前约 3800 Mbps 的结果。
这次结果不能证明新增 mt76 补丁组导致了原先的上行回归，也不能证明回退已解决。

01:05 左右检查时，手机链路为 TX 4803.8／RX 4322.6 Mbps，320 MHz、NSS2，
信号约 -52 dBm；手机与 NAS 两个方向均有 PPE BND 项，无线／网络配置哈希
继续匹配刷写前配置。WAN 为 10Gbps/Full，硬件错误计数为零。

01:07:54–01:08:50 再采样 12 次，WAN RX／TX 仅分别增加 1,823,056／
2,195,813 字节，因此未覆盖到持续的高速测速，不能作为满负载 CPU 或吞吐
验证。该窗口内非 6 Mbps 的无线瞬时读数为 TX 3843.1、RX 2594.2–2882.6 Mbps，
信号多数为 -58 dBm；保留了低速／空闲读数，不将其当成测速中的持续数据速率。
硬件错误与 softnet drop/time_squeeze 均未增长，温度为 48.1／55.7°C。
采样存于当前镜像部署目录的 `oppo-control-capture-0108.log`。
NAS 8079 首页确认使用 OpenSpeedTest 2.5.4，默认上下行各 6 个 HTTP 连接、
各 12 秒测试及 1.04 补偿系数；当前未修改测试页面或参数。

再次比较原整机提交 `556b7863` 与当前对照源码，确认当前保留的
`130` TX map=2 并不存在于原整机提交；`127/128`、PPE hotplug、内核配置等
也有差异。因此当前镜像只能隔离本轮吸收的 mt76 补丁组，不等于原整机固件。
下一轮需先同步有效测速，再选择单独 map=0 对照或原整机固件对照；
尚未进行新的参数切换、重启或刷写。

### 2026-11-27 NPU TX map=0 单变量对照就绪

用户回复“继续”后执行 map 对照。切换前 01:11:42–01:13:11 的 map=2
采样共 45 次，WAN RX／TX 分别只增加 2,484,118／2,063,822 字节，
未捕获到持续高速测试；本轮仍以用户此前报告的约 2600／2600 Mbps 作为
待重复确认的参考值，不能把这次空闲采样当成 map=2 的测速验证。
原始数据为当前镜像部署目录的 `oppo-map2-capture.log`。

已在路由器 `/root/codex-map-ab-20261127-0112/` 保存原模块加载文件、
所有 UCI 配置哈希及配置备份，另下载私有配置备份至本地忽略目录。
仅将 `/etc/modules.d/mt7996e` 从 `mt7996e` 修改为
`mt7996e npu_tx_band_map=0`，随后正常重启；未重新编译或刷写固件。
修改文件由本地 `apply_patch` 生成后传入，并在覆盖前后完成比较。

01:13:59 已通过 SSH 确认新 boot ID 为
`79ce1954-395b-49d2-915d-ae03d80dba72`，实际加载的 map 参数为 0。
01:15:01 进一步确认 NPU 开启、WED 关闭、所有 `/etc/config/*` 哈希
与重启前完全一致；三频 AP 正常，6 GHz 信道 37／320 MHz／22 dBm，
5 GHz 信道 36／160 MHz／20 dBm，2.4 GHz 信道 1／20 MHz／16 dBm。
WAN 为 10Gbps/Full。检查时目标 OPPO 尚未接入，map=0 吞吐及对应 PPE
出口验证待手机重新连接后进行，不能据参数值单独宣告吞吐恢复。
健康记录为 `map0-post-reboot-health.log` 和 `map0-ready.log`。
后续就绪检查已看到该 OPPO 重新连接，瞬时 TX／RX 为 3459.3／2882.6 Mbps，
仍为 320 MHz、NSS2。管理 HTTP 服务运行，NAS 三次 ping 均成功；
首次为 40.232 ms，随后为 0.495／0.458 ms，未作为测速证据。
为覆盖用户收到就绪消息后进行的测速，在上述路由器备份目录启动约五分钟的
有限采样，输出 `oppo-map0-capture.log`；吞吐结论仍待用户实测反馈。

如需恢复 map=2，可将上述备份目录的 `mt7996e.original` 恢复至
`/etc/modules.d/mt7996e` 后正常重启；不在运行中卸载无线驱动。

### map=0 首轮测速改善及证据

用户随后反馈 map=0 **下行约 3700、上行约 3000 Mbps，有改善**。
相较此前当前对照固件 map=2 的约 2600／2600 Mbps，分别增加约 42%／15%。
当前仍为回退本轮 mt76 补丁组的 `635abaae` 固件，不能将这个结果当成
完整吸收补丁版已通过；上行也仍低于用户原先约 3800 Mbps 的基线。

01:17:09 拉取的采样快照包含从 01:16:03 开始的 33 个样本，覆盖高速流量：

- 下行阶段，01:16:21–01:16:29 的 WAN RX 两秒区间均值约 3741–3827 Mbps；
  上行阶段，01:16:38–01:16:46 的 WAN TX 区间均值约 2918–3109 Mbps。
  这是网口全部流量的硬件字节增量，没有宣称为单终端的应用净吞吐。
- 对应样本常见无线 TX 4803.8／RX 3843.1 Mbps，320 MHz、NSS2；
  存在 TX 4322.6 及单次 RX 6 Mbps 读数，未当成整个测速的持续速率。
- 采样中 CPU 总体忙碌率最高 6.7%，各核最高为 2.5／3.4／8.0／18.1%，
  没有观察到 CPU 饱和；全部 GDM error/drop/CRC/overerror 为零，
  四核 softnet drop/time_squeeze 均无增量。
- 实际 map=0；NAS→手机的 PPE BND 出口 `ib2=0003e0e1`，
  先前 map=2 为 `0003e0e0`，证明相关流已切换出口。
  手机→NAS 为 `0003e240`，未将 TX 映射解释为直接修改 RX/RRO。
- 全部 UCI 配置校验再次通过；未发现 MCU timeout、driver own failed、
  无线 setup failed、Oops 或 BUG。station `rx drop misc` 出现累计 1，
  不能据此量化高速流的真实丢包比例。

证据保存为当前镜像部署目录的 `oppo-map0-capture.log`（本地为上述时刻
截取的快照）、`map0-observation.log`、`map0-config-check.log`。
设备继续保留 map=0，源码默认参数仍为 2，尚未因单次结果修改发布默认值。
该结果提高了 TX map 改动与性能变化相关的嫌疑，但重启、无线速率变化及
缺少紧邻的 map=2 有效采样仍是限制。下一项对照应保持 map=0，测试完整
吸收补丁版；若要确认 map 的因果关系，还需同条件 map=2→0 的重复对照。

### 完整补丁 + map=0 升级尝试：设备离线，转人工恢复

用户继续授权后，计划复用已成功启动过的完整补丁 `20261126-11edd404`
原始镜像，使用 `sysupgrade -f` 携带原配置及 map=0 加载文件。
本地六项产物哈希、设备端镜像哈希、router／XR1710G 元数据及
`sysupgrade -T -f` 均通过；随后启动正常 sysupgrade，无强制或清空配置参数。
但设备此后一直未恢复 SSH，其他已知管理 VLAN 地址也无响应；用户报告红灯
持续闪烁。因此本轮升级不能标记为启动成功，亦无完整补丁 + map=0 测速结果。

排查发现额外配置归档生成存在明确错误：原标准备份在 `umask 077` 下解包，
再按整个临时目录打包，带入 `.`、`./etc` 等 18 个目录的 0700 权限。
原验证器只比较文件，跳过目录，未能阻止此问题。
这些目录元数据可能覆盖设备根目录及系统目录权限；离线原因尚无串口证据确认。
该额外配置包 SHA-256 为
`07d46436f31aa8aca60562ddab75ca9da292f2f0357e4c2c2f7d7f49617c3104`，
保留作审计，禁止再次用于恢复或升级；原始 ITB 镜像不包含该额外归档。

已修正本地生成流程为逐条复制标准归档成员，只增加模块加载文件，不增加目录
元数据；验证器现在拒绝根目录／目录条目。修正包为
`config-with-map0-corrected.tar.gz`，SHA-256
`b5d904a13fc7414ca42d4d14f92edb2c6d07a7c0d5332e7b64b1aaa6d1573bca`，
文件内容、权限、所有者与原标准备份一致，另含 map=0 文件；未再次刷入设备。
原标准备份 `config-backup.tar.gz` SHA-256 为
`62cc6b59a89d71d2266f6defb2faee705e195e912adca0e0bc3e675352c210cd`，
完整保存在本地忽略目录，未公开其中秘密。

已从实际构建配置及源码核实 failsafe 地址为 192.168.50.1，入口 LAN2，
failsafe 触发窗口为 4 秒，设备树蓝灯对应 failsafe、红灯对应 boot。
用户表示只能手工 U-Boot 刷入，并要求固件，故提供此前已成功启动的对照
`20261127-635abaae` 原始 ITB，重新计算 SHA-256 与原记录一致。
该原始镜像的默认 map 为 2；之前 map=0 的测速依赖加载参数覆盖。
当前首要目标是恢复设备启动，尚未宣告完成恢复或回到 map=0。

### U-Boot 恢复成功：map=2 同样获得更高吞吐

用户手工刷入上述对照镜像后反馈 **下行 4259、上行 3189 Mbps**。
02:45–02:47 只读检查确认设备已恢复 SSH，运行
`20261127-635abaae-6003f6b8`，boot ID 为
`5fc66e09-2162-416e-95d7-68541fac3cfd`；mt76 系列为 r8，mt7996e.ko／mt76.ko
哈希与此前已验证的对照产物一致。实际加载参数为 **map=2**，模块加载文件
为原始 `mt7996e`，NPU 开启，WED 关闭。因此先前 map=0 单轮改善不足以
证明 map=2 导致降速；本次也不能宣称完整吸收补丁版已经恢复吞吐。

无线配置 SHA-256 仍为 `16edb0c44757b6e40dc8c2c983889b16e26d1b9dd67c47305330988aa791b992`；
三频信道、带宽及功率与之前一致，6 GHz 为信道 37／320 MHz／22 dBm。
网络配置变为 `21be507da0147277f431c6a065bef6eefccca867a54d57f15c7a5ce912e43ced`，
而刷写前为 `ad83391c6cbed2f35958a6cf5c5695c810d7259eec57b3d1a5f9318fed2f5a3f`。
私有文件比较显示语义差异为 VLAN 2／3 中的 LAN2、LAN3 untagged 成员互换，
另有空白行差异；恢复后 LAN2 属 VLAN 2，LAN3 属 VLAN 3。
NAS FDB 仍显示 `dev wan vlan 3 offload`，WAN 协商 10Gbps/Full，未观察到
硬件 error/drop/CRC 增长。该端口归属差异的性能影响尚未建立，不能直接归因。

HTTP 管理与 AC agent 均运行，初步日志未发现 MCU timeout、driver own failed、
setup failed、Oops 或 BUG。`ls -ld` 确认 `/`、`/etc`、`/etc/config`、
`/etc/modules.d` 已具备正常的目录遍历权限；先前额外归档中的 0700 根目录
状态不再存在。设备没有 `stat` 命令，未使用先前准备的权限修复脚本；
用户的 U-Boot 恢复完成了当前启动恢复。

以标准 `sysupgrade -b` 重新备份当前运行配置，未加入额外归档成员或目录。
备份 SHA-256 为
`4fe719bd3ffd34390557d858b6b1409a89cd4a89fc3e24ee06fd45c5ff91ebb5`，
与健康日志、当前网络配置、配置哈希一起保存在
`bin/firmware/1710/20261127-635abaae/deployment-uboot-recovery-20261127-<internal-ip>/`。
本次没有改变设备参数、还原旧网络配置或再次刷写，也没有同步覆盖到用户所报的
4259／3189 Mbps 测速，数值仍按用户实测记录。
后续完整补丁对照应以当前 map=2 及当前整套配置为基线，并在测速期间采样；
不再以“map=0 已证实更快”作为前提。旧的修正配置归档也仍包含恢复前的网络
配置，不能作为这一新基线的升级备份。

### 完整补丁 + map=2：标准保留配置升级成功，待同条件测速

用户再次回复“继续”后，以 U-Boot 恢复后的整套配置作为基线，复用已构建的
完整补丁 `20261126-11edd404` 原始 ITB，未重新编译或改变源码默认 map。
07:25–07:29 的复核确认配置未变、实际 map=2、模块加载文件为原始
`mt7996e`。标准 `sysupgrade -b` 备份 SHA-256 仍为
`4fe719bd3ffd34390557d858b6b1409a89cd4a89fc3e24ee06fd45c5ff91ebb5`；
本地验证 72 个归档成员均为文件或符号链接、全部 UCI 内容哈希匹配，
验证器同时确认拒绝此前带根目录／目录元数据的错误归档。

镜像 SHA-256 为
`e74911f552beed9711cb469e43521f5fa8e6fa37dd68555e8521fb116ed2ceae`，
本地和设备端一致；元数据确认 router、airoha/an7581、`gemtek,xr1710g`，
`sysupgrade -T` 通过。07:29:32 开始执行标准 `sysupgrade IMAGE`，
未使用 `-f`、`-n` 或强制升级参数。07:31:11 已恢复 SSH，版本为
`20261126-11edd404-6003f6b8`，boot ID 变为
`395a88a4-1367-4976-98a5-97f604e185a9`，实际 map=2。

首次启动后的无线配置哈希为 `df833be8…`，与备份不同。
在设备私有临时目录中仅解出本轮标准备份的 `etc/config/wireless`，
使用 `cp -p` 复制该文件并执行 `wifi reload`，没有将暂存目录复制到根目录。
之后全部 41 个 `/etc/config/*` 和模块加载文件哈希均与本轮升级前一致；
无线哈希恢复为 `16edb0c4…`，网络哈希保持 `21be507d…`，
恢复后的 LAN2／LAN3 VLAN 归属保留。

07:32 实机检查确认内核 6.18.60，mt76／mt7996 包为完整补丁版 r7，
NPU=Y、WED=N、map=2。三频均 up：2.4GHz 信道 1／20MHz／16dBm，
5GHz 信道 36／160MHz／20dBm，6GHz 信道 37／320MHz／22dBm。
WAN 为 10Gbps/Full，NAS FDB 仍为 WAN、VLAN 3、offload；
重新连通后的 NAS ping 为 0.416–0.834ms、4/4 应答。
网口错误／丢弃／CRC 计数为零，HTTP 和 AC agent 均运行，
初步日志未发现 MCU timeout、driver own failed、无线 setup failed、Oops 或 BUG。
手机当时尚未重新关联 OPYD_6G，因此以上检查不能作为吞吐验收。

本轮备份、升级前后配置哈希、镜像测试／元数据、无线恢复和健康日志保存在
`bin/firmware/1710/20261126-11edd404/deployment-full-map2-standard-20261127-<internal-ip>/`。
继续使用有界采样记录 CPU、softnet、WAN 硬件字节和手机无线速率，
等待用户在同位置、同 NAS 网页重复测速，与对照固件的 4259／3189 Mbps 比较。
本轮已确认完整补丁版正常启动及配置一致，尚未确认吞吐回归通过。

### 完整补丁复测波动、桥接参数差异及核心修复对照版

用户随后报告完整补丁版先后为 **3200／2300、2200／3100、3300／2000 Mbps**。
最初 07:33–07:38 的 150 点采样没有关联到该手机、也没有高速流量，
因此不能拿这段空闲数据解释上述测速。07:48:42 重新开启采样，
至 07:57:58 留存 277 个完整样本，其中 121 个两秒区间超过 100Mbps。
这些活跃区间 CPU 总体最高 31.7%，各核最高 28.3／24.2／39.5／34.4%，
未见 CPU 饱和；非活跃区间出现过单核 100%，不能将其混入测速结论。
全部 GDM error/drop/CRC 与 softnet drop/time_squeeze 均无增量。
NAS 8079 与手机双向均观察到 PPE BND，不能据此证明所有流始终被加速。
手机信号及 PHY 速率有变化，尚不能仅由这些统计确定单个补丁的因果关系。

进一步比较完整的标准备份，发现此前仅校验 UCI 和模块加载文件漏掉了
**非 UCI 桥接参数**：升级前无 `12-apmode-offload.conf`，
`14-vlan-offload.conf` 中 VLAN 两项为 0；升级后前者出现并将四项置 1，
后者将 VLAN 两项置 1，运行中的六项桥接 sysctl 也均为 1。
用户确认未手工改变这两个开关。文件写入接口在 overview RPC，
但尚未确认何种调用触发了此次变化；不能直接认定为某个首次启动脚本。
原 4259／3189 测速瞬间的六项运行值未采集，备份与默认配置只支持推导其
预期状态，不能冒充当时已直接核实的运行值。

07:57:57 在完整补丁版同一 boot ID、map=2、无线配置不变的条件下，
保留当前文件副本，仅恢复原备份的 VLAN sysctl 文件，并移走新增 AP-mode
覆盖文件；按包内 `11-br-netfilter.conf` 及内核 PPPoE 默认值将六项运行值置 0。
用户报告 **2500／2100、2700／2500 Mbps**，这次参数恢复没有重现较好的基线。
07:57:59–08:02:19 的 130 点采样含 77 个活跃区间，活跃时 CPU 总体最高
30.6%、单核最高 35.8%，未见 GDM 错误或 softnet 丢弃增长。
这说明仅恢复这些参数没有解决问题，仍不足以直接判定完整新增补丁组有缺陷。
前文“配置一致”应限定为当时检查过的 UCI 文件，不能理解为全部系统参数一致。

为缩小范围，在独立索引创建核心修复快照
`32e9f3c1bb2a5d441d1d53f5e6b0535b7b014731`，不修改用户普通索引或工作区。
相对完整补丁快照仅移除 `201–221`（含 `218a/b/c`）共 24 个回移植补丁，
mt76 发布号增为 r9；保留 `126 v2`、生效的 `132`、`134`、`913/914` 及
其他本地补丁，总计 18 个。非 mt76 源码与完整补丁版／回退对照版相同。

编译机同一隔离工作树于 07:54:48 完成 `1710.config` 的完整 world 构建，
18 个补丁零 fuzz 应用，WED 开／关各 384 个 TX 路径用例通过。
构建后的 RX 检查首次因测试脚本不在旧快照中而返回 2；将本地既有测试脚本
作为独立检查工具上传到日志目录后，07:58:22 补完检查，
ASan/UBSan 的两种 fragment 上限各 2240 个 RX 用例通过，保留首次失败记录。
内核配置与回退对照版完全一致，包集合相同，版本差异仅 base-files 与 mt76 r8→r9。
镜像 router／XR1710G 元数据、全部产物哈希及主机检查均通过。

镜像 `immortalwrt-naoki66-20261127-32e9f3c1-airoha-an7581-gemtek_xr1710g-squashfs-sysupgrade.itb`
大小 37,015,892 字节，SHA-256 为
`aa992f53b45b76e6ebbb4757a532db8e28e2e4719df7880b510a49a0112a1976`。
本地及设备端一致，`sysupgrade -T` 通过。
08:01:34 重新备份已对齐为六项桥接参数 0 的当前状态，72 个成员通过验证，
备份 SHA-256 为
`fd93e64fec69b008f631d87ce8605f889a19425831028d456aa5367cdcb5d65e`。
此前 07:54 的 73 成员备份含六项参数 1，仅保留作审计，未用于这次升级。

08:02:35 执行标准保留配置 `sysupgrade IMAGE`，无额外归档、清配置或强制参数。
08:04:38 恢复 SSH，版本 `20261127-32e9f3c1-6003f6b8`，boot ID 为
`40f1d907-2e71-471a-a7dd-0071b9278213`。
首次读取再次出现无线默认文件哈希 `df833be8…` 和六项桥接参数 1，
因此这项启动后的配置漂移已经复现，但写入来源尚未确定。
08:05 从本轮标准备份单独恢复无线／VLAN 文件、移走额外 AP-mode 覆盖文件，
将六项运行参数恢复为 0；08:06 全部 41 个 UCI 文件、6 个 sysctl 文件、
模块加载文件与六项运行参数均与本轮升级前一致。
实际 mt76 r9，NPU=Y、WED=N、map=2，两个模块哈希与编译机 rootfs 一致。
三频 up，信道／带宽／功率仍为 1／20／16、36／160／20、37／320／22；
WAN 10G/Full，NAS 在 WAN／VLAN3／offload，HTTP 与 AC agent 运行，
未发现初步 MCU timeout、setup failed、Oops 或 BUG。

完整补丁两轮采样及桥接恢复日志保存在原完整补丁部署目录，核心版构建证据在
`bin/remote-build/mt76-core-ab-20261127/`，镜像在
`bin/firmware/1710/20261127-32e9f3c1/`，本轮部署证据在其
`deployment-sysctl0-<internal-ip>/`。
核心版吞吐待用户测试；新采样除 CPU／softnet／网口／手机速率外，
还逐次记录六项桥接参数并周期检查无线／网络哈希，避免漏掉后续配置漂移。

## 2026-11-27：按补丁作用复核，修订验收方法

用户随后报告核心版下行 **3700／上行 3100 Mbps**。09:25 只读复核版本、
boot ID、map=2、41 个 UCI 文件、6 个 sysctl 文件及六项桥接运行参数仍与
本轮基线一致。但旧采样在 08:27:30 结束，600 点中没有活跃测速区间，
没有覆盖这次结果，不能借用其空闲 CPU/错误计数解释该次吞吐。

用户指出无线干扰与随机性大，应分析补丁作用。本次据实际源码逐项复核了
24 个回移植补丁的触发条件、正常收发路径、NPU 适用范围及依赖。
结论和修订吸收顺序见
[mt76 补丁作用复核](mt76-patch-effects-20261127.md)。
不能由上述单轮改善断言被移除组有性能回归，也不能为了吞吐永久撤掉安全修复。
新一轮核心/仅 218/17 项安全恢复组/完整 24 项组合的实际 PS 事件 handler
抽取测试，共 104 个指定场景断言通过，ASan/UBSan 无报告；
确认 218 不能漏掉配套 219，但没有证明手机实际协商 TWT 或固件事件语义。
本次未改设备参数、未刷机；35 补丁候选只完成零 fuzz 组合验证，尚未编译。

用户另报“空口效率 54%、重试 81.3%、较差”。核验已安装页面与驱动后，
确认效率是 expected/PHY 的估值，重试是累计 retries/(packets+retries)，
而当前 NPU=Y、WED=N 的 station packets 未覆盖全部加速流量。
“较差”由该比值 >50 直接生成，不能当作独立空口诊断或 81.3% 丢包率。
公式、源码落点及限制也已记录在上述复核文档中。

## 2026-11-27：35 补丁候选与 config / feed 更新整合

用户授权后，按当前配置及重新更新的 feeds 完成 35 补丁候选
`95687b51f90b193528ad7124681c4b2358a05e3b`，mt76 r10。
保留核心 18 项，恢复 `201–210`、`213–216`、`218a/b/c`；功率、PS 事件和 airtime 三组
继续排除。同步 naoki66 主题配置，修正 AC feed 子目录，处理 IPTV 预设首次打包顺序检查。
完整 world、TX/RX 主机检查、内核配置隔离及镜像校验最终全部通过。

10:55 保留配置升级 <internal-ip>，10:57 已以实际新版本及 boot ID 确认启动。
已恢复首次启动的无线／AP sysctl 漂移，42 个 UCI、6 个 sysctl 文件、实际模块哈希及
三频基本运行验证通过。保留本轮升级前的 VLAN 两项 1，其余桥接值 0，map=2。
新候选的多轮手机吞吐待用户测试；本轮同时更新 feeds，不能视为纯 mt76 A/B。
镜像哈希、备份、失败及重试审计、部署和采样详情见
[补丁作用复核的整合测试记录](mt76-patch-effects-20261127.md)。
