# XR1710G：YYH 6.18 integration 补丁差异与融合审查

审查对象为 YYH 分支当时抓取的 tip `359f96c2be5040c87f653cbca9305bdcf7600602`，本地基线 `35a0d795bc36c8e93380991ab7de76dc239b9cfb`。远端相对本地有 343 个提交，包含不同内核、驱动补丁栈与设备配置，不能整支 cherry-pick。mt76 上游源码固定为 `0936617dc529ff9da0385221d3fa6de732231177`。

后续全栈复核确认，远端 mt76 Makefile 与本地使用相同的上游源码 commit。远端当前有 71 个 mt76 补丁，在该源码快照上按名称顺序全部 `--fuzz=0` 应用通过。远端已用大量有序补丁替换早期 NPU 生命周期修复，所以正确的优化方向是逐个比较新旧状态机并迁移到本地定制，而不是把首次看起来独立的 EHT 补丁当成全部工作。

远端相对本地值得优先审查的 NPU 改动群包括 `0153–0167`（NPU teardown、DMA memory consumer 生命周期、恢复等待、RX queue teardown、descriptor publication、TX ring headroom、HIF2/provider 及部分 DMA init 清理）、`0193–0209`（事件边界、NAPI/IRQ teardown、恢复状态机、zero-budget poll、TXFREE 批处理）和 `0211–0221`（NPU stop callback、拒收帧、reset/DMA quiesce、descriptor publication、RRO 重建、BA retirement）。这些覆盖本地 `126/128/129/130/131/210` 等旧补丁的同一生命周期区间，且不能简单叠加。

## 已融合

| 远端改动 | 本地情况 | 处理 |
| --- | --- | --- |
| `9990` EHT firmware rate control mode | 本地已有 `9993` 向 rate control 传递 operating mode，但没有将 station EHT 能力写入 `ra->supp_mode`。二者修改同一 MCU rate-control 流程但语义互补。 | 新增 `9990-wifi-mt76-mt7996-advertise-eht-to-firmware-rate-control.patch`。只有 `link_sta->eht_cap.has_eht` 时设置 `MODE_EHT`，不改非 EHT 对端。 |
| `99990` NPU RX ring ownership | 远端原补丁与本地 `126/128/129/210` 生命周期代码重叠，直接叠加会漏掉本地 TXFREE 标记语义。检查发现 `MT_NPU_Q_TXFREE` 不带 `MT_QFLAG_NPU`：通用 RX init 会为它注册 NAPI/填 host page pool，而 reset 在稍后才返回，之前已经可能改写 NPU 描述符。NPU RRO 的描述符 ctrl 同样可能在 host reset guard 之前被写入。 | 新增本地重基补丁 `99990-wifi-mt76-mt7996-preserve-npu-owned-rx-rings.patch`：启动跳过 NPU TXFREE host NAPI/refill；RX reset 在读写 descriptor 前跳过 NPU TXFREE/RRO；RRO start 不建 host NAPI；full/L1 reset 保留 NPU RRO ring；TXFREE band0 仅在 MT7996 标记为 NPU；IRQ tasklet 只调度已注册 NAPI。 |

其原理是明确告知固件 rate-adaptation 输入中的 EHT 支持，避免固件仅凭其他 STA 记录推断 EHT peer。该修复改变固件控制面能力标记，不直接改空口带宽、功率或每包调度。

## 已重基并纳入本地补丁栈

原表把“已经重基/引入”和“仍待融合”混在一起，因此显示 6 行。下面 3 项已不属于待办：

| 远端补丁 | 原理及本地交互 | 当前处理 |
| --- | --- | --- |
| `0080` TX queue DDONE 检查 | TX cleanup 只在描述符 DMA_DONE 时回收，可防止 DMA index 尚未完成时释放 token。它还把 WED/NPU queue flags 从赋值改为按位合并。本地 `9999` 修复 NPU DMA-index 读取失败的 fallback，并保护 TXFREE、IRQ mask 和 RRO unwind；首个 hunk 依赖 `CHECK_DDONE` 定义。 | 已引入远端 `0080` 并保留本地 `9999`。完整序列零 fuzz 应用通过；flag 合并保留 WED/NPU 位。当前本地没有设置 `MT_QFLAG_CHECK_DDONE` 的队列，因此 DONE gate 暂时不改变运行行为，后续再确认适用队列及 WED/NPU 共存模型。 |
| `9992` DFS channel calibration wrapper | 本地私有 `__mt7996_mcu_set_chan_info(..., sta)` 需要在头文件公开内部入口，并保留原有二参接口供其它调用点使用。 | 已将声明 hunk 缩到真实相邻接口，并修正 unified-diff 上下文，现可在完整本地补丁序列中应用。 |
| `9994` RTS threshold scope/disable | 本地 `135` 增加 `txpower` 字段初始化，设备结构也增加 thermal cache，导致原远端上下文不匹配。 | 已按前置本地结构重基初始化与字段声明 hunk；保留分 radio 更新、失败回滚、禁用 sentinel 编码与 reset replay 语义。 |

## 仍有价值、尚未融合的 3 类

| 远端补丁 | 原理及本地交互 | 当前决定 |
| --- | --- | --- |
| `9998` EHT320 HE/BF 与 A-MPDU 统计 | 分为两组独立问题：HE 320 MHz 对端需要正确填充 160 MHz fallback MCS，同时检查对端 HE160 能力；EHT BF 的 320 MHz sounding dimension 由 CAP2 两位与 CAP3 高位组成，当前 `<< 1` 应为 `<< 2`，本机广播能力也要编码该高位，且 ncol 不能超过 nrow。另一个独立问题是 A-MPDU 长度直方图：上游轮询 16 个计数器，却从 `MIB_TRDR1` 起读且只显示 15 桶，会错位并漏掉最高桶。 | 可融合，建议拆为“HE/BF 能力”和“16 桶 A-MPDU 统计”两个补丁，分别重基到本地 `222/224/225` 和 `99995` 之后。`222` 的 NSS 限制、`224` 的逐 link HE capability、`225` 的 NSS 变化重发都必须保留；`99995` 修的是 PLE 的 A-MSDU pack 总数/溢出，两种统计源不同，不能当作覆盖。固定上游源码中 `mac.c` 确实读/清 16 项，而 `regs.h` 的起始项是 `MIB_TRDR1`；仍需编译，并用计数器读回或硬件统计确认 TRDR0 地址与 16 桶含义。 |
| `9996` WDMA link RCU snapshot | forward-path 同时读取 station link 与 VIF link；如果 default link 在两次读取间变化，WCID、band、BSS 可能来自不同 link。补丁先快照 link id，在 RCU 下读取成对指针；写侧则先初始化 WCID/WTBL 再发布指针，撤销指针后等 grace period，最后清理 WCID 和回收/复用 link storage。单独给读取函数加 RCU 锁不足以解决生命周期问题。 | 值得融合，但必须作为完整读写生命周期重基，不能只摘 RCU reader。合并进本地 `130` 的 WDMA 选择后，link id、`wcid.phy_idx`、VIF link/BSS 必须来自同一快照；与本地 `201/202/208/210/218a/219/220/221` 的 remove/reset/WTBL 处理合并，并保留 `0003` 在撤销 station link 前发送 NPU `DEL_STA`。重点验证 atomic station iterator 退出后才执行 grace period、WCID mask 不提前复用、deflink embedded storage 不被过早清理。 |
| 远端 `9994/9995` NPU flow origin 与 bind timing | `9994` 为 `TC_SETUP_BLOCK` 与 `TC_SETUP_FT` 使用不同 callback，将 flowtable 来源传给 PPE，避免把 flowtable tuple 当 flower cookie。`9995` 将 NPU FOE slot 暂存到 RX status，在 `ieee80211_rx_list()` 之后仅对确实被接受、仍在输出 list 中的 skb 调 PPE；这能避免对 mac80211 已丢弃或内部转发的帧建流。它也在授权、删除及 link 变更时刷新 bridge path。 | 两者应成套重基。保留本地 `9994` 的 NPU RX `skb->dev` 设置，但把 PPE 建流动作从 `mt7996_mac_fill_rx()` 延后到成功交付点；同时保留 `0003` 的硬件 NPU `DEL_STA`，它与 bridge path cache flush 解决不同状态。当前仓库的 Airoha 6.18 补丁公开的是 `airoha_ppe_setup_tc_block_cb(dev, type_data)` 二参接口，而远端 mt76 hunk 调用的是名称不同的 `airoha_ppe_dev_setup_tc_block_cb(ppe_dev, type_data, flowtable)`。因此不能只移植 mt76 补丁；需核对并同步修改目标 Airoha PPE 声明、实现和导出符号，再做 TC flower 与 flowtable 并行卸载/解绑测试。这里的远端 `9994` 与已重基的 RTS `9994` 是不同主题，编号相同不代表同一补丁。 |

### 融合顺序建议

先单独重基 EHT HE/BF 和 A-MPDU 直方图两组改动。它们落在 mt7996 的能力下发和只读计数路径，与 NPU 生命周期状态机相对独立，适合先编译并在设备上核验 320 MHz 连接、BF 能力和 16 桶计数。随后处理 WDMA RCU：基于本地最终 link add/remove/reset 代码重写生命周期，而不是把远端函数版本整段替换。最后成套处理 flow origin 与延迟 bind，因为它横跨 mt76 RX list、mt7996 station 状态、Airoha PPE TC callback 三层；先验证目标内核 PPE API，再落驱动补丁。 |

## 设备调参与资源变更

- 远端 `99993` 为每个 band 增加最大 PPDU duration 控制，并由设备 UBI 默认值设 6 GHz 650 μs。它限制 TXOP/PPDU 时长，可能改变吞吐、排队延迟与公平性；不能仅凭提交说明作为通用性能优化。保持本地默认固件值，待固定客户端与多轮无线实测后再决定是否设值。
- 远端 `99996` 将 NPU HW token pool 扩到 16384，和 `tx-bufid`、TX packet buffer 预留及 RAM 布局共同约束。本地 DTS 已采用 `tx-bufid=0x10000`、`tx-pkt=64 MiB`，不与远端原 DTS 重叠；仍需按本地 NPU 固件/内存边界验证池大小，不能只因空间看似足够而扩大。
- 远端 XR1710G EHT320 TXOP、RTS、stats/debugfs 补丁与本地 `99991` max A-MSDU、`99992` DFS calibration、`99994` RTS scope、`99995` TX stats 已有对应主题。逐文件比较表明本地 patch 版本不等于远端文件版本；保留本地已验证实现，不重复叠加同一逻辑。远端的 16 桶统计修正仍需单独重基，不视作本地 `99995` 已覆盖。
- 本地 DTS token buffer 已分区，因此远端修复其自身 DTS `tx-bufid` 与 BA 区域重叠的那部分不能原样套用。

## 验证

新增 `0080` 后，本地 `9999` 首个 hunk 由其明确依赖满足。将 `99992` 和 `99994` 按前置本地改动重基后，从固定 mt76 源码开始、按文件名顺序的本地应用测试中，52 个补丁可由 `git apply --check` 检查并应用；余下两个不通过：`9997` 的 PCI hunk依赖远端 HIF2/provider 生命周期重构，`99995` 的统计 hunk与远端及本地 MLD/link 统计布局冲突。测试跳过失败补丁后继续检查后续补丁，因此“52 个通过”表示逐个可应用，不表示生成的跳过失败组合可编译或可运行。

2026-12-06 在编译机 `alex@<internal-host>` 的隔离 worktree `/home/alex/xr1710g-mt76-buildtest-20261206` 上继续验证。最初复用了主树 `build_dir/staging_dir/bin`，主树缓存内核配置关闭 PPP，而测试 `.config` 启用 `kmod-pppox`，导致包打包时报 `pppox.ko is missing`。这属于共享缓存配置不一致，不是 mt76 源码错误。后续改用独立 `CONFIG_BUILD_SUFFIX=codex-20261206` 和独立 binary folder；重建内核确认 `CONFIG_PPP=m` 且 `pppox.ko` 已生成。

独立 `package/kernel/mt76/compile` 首次暴露三处真实编译问题并已修复：

- `9999` 的 RRO `page_map` 初始化使用未声明的 `idx`；改为循环内声明索引。
- `99994` 回滚失败处理调用本地树中不存在的 `mt7996_schedule_full_reset()`；改为排队现有 `dev->reset_work`。
- `9997` 的 NPU ring 地址计算引用 `MT_RING_SIZE`，其定义由通用 `dma.h` 提供；在 `mt7996/npu.c` 补入 `../dma.h`。

将 `99990` 按本地补丁状态机重基后，在 mt76 源码目录用 `patch --fuzz=0 -p1 --dry-run` 零 fuzz 检查通过。mt76 `PKG_RELEASE` 增至 17；在隔离编译 worktree 执行 `make CONFIG_BUILD_SUFFIX=codex-20261206 CONFIG_BINARY_FOLDER=/home/alex/xr1710g-mt76-buildtest-20261206-output -j4 package/kernel/mt76/clean` 后重编 `package/kernel/mt76/compile V=s` 返回 0，55 个补丁序列应用成功，mt7996 相关目标完成编译与打包。此项仅验证补丁应用和包编译，不包含路由器硬件行为验证。

后续在同一 AP worktree 首次完整构建成功生成镜像，但 ABI 检查发现缓存中的 `mac80211.ko` 和 `cfg80211.ko` 与该内核的 `sk_buff` 布局各差 8 字节。根因是共享 `build_dir/staging_dir` 在 generic 与 AP 配置间复用，单独清理 mt76 不足以确保整套无线模块来自同一内核配置。随后依次执行 `make target/linux/clean`、`make package/kernel/mac80211/clean package/kernel/mt76/clean`，保留 AP `.config` 并从头完成 `make -j4 V=s`；重建后 kernel、mt76、mt7996e、mac80211、cfg80211 的 ABI 检查全部通过。新镜像 FIT magic 为 `d00dfeed`，内部 kernel/FDT/rootfs 哈希均有效，SHA256 为 `f111fd83b50b28a01948ad1fe62d0e8c0d723690875678ab23561fe99477f021`。产物路径为 `bin/targets/airoha/an7581/immortalwrt-naoki66-20261206-8da3bf58-ap-airoha-an7581-gemtek_xr1710g-squashfs-sysupgrade.itb`；`naoki66-ap-defaults` 已包含。设备启动仍需通过 chainloader 实测。

远端候选栈与本地选择性补丁合并测试中，RX A-MSDU/PN 与多个 reset/PS/TWT 补丁共有 20 个上下文冲突，需基于最终函数逐项重写；不能把上下文冲突当成重复功能。HIF2 选择尤其不能只挪 `9997`：远端方案先建立 NPU 状态再探测 HIF2，并依赖 `0165–0167` 的 probe/bookkeeping/DMA 清理和 `0194/0197` 的错误释放及 supplier 生命周期保护。本地旧 `pci.c` 在 HIF2 查找和释放上仍使用旧状态机；因此 `9997` 当前作为未融合项，不应宣称可用。EHT/NPU 行为的硬件侧验证也尚未由补丁应用测试覆盖。

工作区保留的用户原有 `.workbuddy`、release notes 和其它未跟踪文件未纳入本次改动。

## 2026-12-07 XR1710G AP 固件 r19 历史验证

记录来自 PR #1 的 `8a57733f76` 和 `d544834a60`。编译机 `30.6` 使用隔离的 `CONFIG_BUILD_SUFFIX=codex-20261206` 和独立输出目录，清理并重新应用了当时的 mt76 补丁栈，完成 mt76、mt76-connac 和 mt7996e 的模块编译与打包。旧版 WDMA RCU 补丁来自 `8d4f9f27b4f`，其 SHA-256 为 `ec44ca72c5bd5dfedaa884de3f73c39905950af8eb60d01db918882ff156b637`。

驱动包先以 `PKG_RELEASE=19` 参数单独构建。随后将测试树 Makefile 的 mt76 包版本从 r18 改为 r19，并完成 XR1710G AP profile 整机编译。记录显示，约 20 MiB 的 FIT 经 `mkimage -l` 核对包含 Linux 6.18.60、`gemtek_xr1710g` FDT 与 rootfs，默认配置为 `config-1`，三个 FIT 节点均列出 CRC32 和 SHA-1。镜像文件名为 `immortalwrt-naoki66-20261206-8da3bf58-ap-airoha-an7581-gemtek_xr1710g-squashfs-sysupgrade.itb`，SHA-256 为 `fcf88d623657edf0d349a0a53c2bbff4cb4854d124b9db6c848feb8cd67b9043`。同名镜像也出现在前文的 ABI 验证记录中，须按 SHA-256 区分两次产物。

镜像 manifest 确认下列三个包均为 r19。校验值来自历史构建记录。

| APK | 单独构建的 SHA-256 | 整机重打包后的 SHA-256 |
| --- | --- | --- |
| `kmod-mt76-connac` | `c77503de8db4e7d24c71999190d10ba492a412bf79f0d89256b150960f4e1b2d` | `bc9fd108f15137243ffa4cbb0f63db98882d6be710e45e7efd60596995794733` |
| `kmod-mt76-core` | `9077d360024fff7eaec42332720d7d2d80adf5cfaefbeb64bb2d8a3cb6c00c80` | `5431994f457787fcaafb7181a669403cc2dc427a9d32cf28f8cfbf9bd5e9dba6` |
| `kmod-mt7996e` | `f3535c98ac454029bf062a9aab6e48fdc302084a0fe0f7dcb73560f76ce58292` | `922fa3c6ca3a2ce84d9cdc14fc6530b324a9c5876828c3b49bba75df43895241` |

当时仍待核对镜像的完整源码状态和整机模块 ABI。目标设备的 SSH 主机密钥与已知记录不符，当时未刷入镜像，启动、无线和 NPU 行为均未验证。

## 2026-12-11 选择性吸收补充

本次选取以 YYH 分支的 `48f059bb32` 为参考，基于本地固定的 mt76 源码 `0936617dc529ff9da0385221d3fa6de732231177` 逐项重基。

- 吸收 `99972` HE160 fallback：EHT 320 MHz 关联需要同时生成 HE160 fallback MCS，并检查对端是否声明 HE160；保留本地 `222/224/225` 对 NSS 与多 link 能力的约束。
- 吸收 `99974` 与 `999741`：硬件提供 16 个 A-MPDU 长度桶，原读取起始地址偏移且 debugfs 漏显示第 16 桶；分别修正寄存器读取和 ethtool 展示。它们与本地 `99995` 的 PLE A-MSDU 统计不是同一计数源。
- 吸收 `99989` 固定速率带宽校验：拒绝超出硬件/频段能力的带宽输入，避免非法速率配置进入 MCU 命令路径。
- 保留本地 `99995` 已有的 RTS/ACK 计数展示。固定速率带宽校验统一由 `99989` 实现。
- Makefile 增加 `MAC80211_DEBUGFS` 配置依赖并把 `PKG_RELEASE` 从 17 增至 18，使 debugfs 选项变化能触发 mt76 配置重建。

`9994` NPU TC block 来源补丁未单独吸收：远端调用三参数 `airoha_ppe_dev_setup_tc_block_cb()`，而本地 Airoha PPE API 仍为二参数 `airoha_ppe_setup_tc_block_cb()`；需把 PPE 声明、实现与调用端作为一组接口变更重基。`9995` RX 成功交付后建流也应与该变更及本地 NPU RX 路径一起审查。

后续检查了 YYH 分支的 `b5153fe809`。本地固定的 mt76 源码在 SCS 状态、WED 流量统计和 TX 优先级标志上与当前 backports 接口不匹配。`99996` 将 mt7996 改为使用本地的 SCS 状态数组、WED 最近活动时间及显式 TX 优先级标志。完整补丁栈通过了包构建，`kmod-mt7996e` 成功打包。

在 WSL 上用 `1710.config` 完成了 XR1710G 整机编译，生成的 sysupgrade FIT 镜像通过 SHA-256 校验。WSL 的 Ruby 主机解析探测在内核网络查询中阻塞，本次仅在主机构建目录跳过该运行探测，并继续使用系统解析器。无线能力、计数器和转发行为仍需实机验证。

后续 `main` 通过 `e3cb1aebb3` 纳入 EHT 160/320 MHz 波束成形修正，通过 `800415cab6` 纳入重基后的 WDMA RCU 补丁。基于 Linux 6.18.66 的 r20 构建完成了 `mt7996e.ko` 链接和 `kmod-mt7996e` 打包。MLO 切链和 full reset 仍待实机验证。
