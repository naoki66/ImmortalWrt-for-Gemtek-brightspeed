# XR1710G 测速未完全硬件加速：实机诊断

日期：2026-11-08，约 18:36–18:52（Asia/Shanghai）。
设备：SSH `root@<internal-ip>`，UART `COM4 / 115200 8N1`。
日志与探针源码：`diagnostics/npu-20261108/`。

## 结论

**当前固件的 MT76/MT7996 Wi-Fi NPU 支持被编译关闭；有线 PPE 正常。**
此次观察到的“部分加速”首先来自两条路径的配置差异。当前并不是已经启用
Wi-Fi NPU 后，只有少量测速包偶发回退的问题。

`package/kernel/mt76/Makefile:507` 保留了此前 CPU DVFS 排查的诊断设置：

```make
# Keep MT7996 NPU offload disabled during the CPU DVFS investigation.
# CPU1 bit63 corruption also reproduced without this path; this setting
# preserves the existing test baseline and does not identify the root cause.
# ifdef CONFIG_TARGET_airoha_an7581
#   PKG_MAKE_FLAGS += CONFIG_MT76_NPU=y
#   PKG_MAKE_FLAGS += CONFIG_MT7996_NPU=y
#   NOSTDINC_FLAGS += -DCONFIG_MT76_NPU
#   NOSTDINC_FLAGS += -DCONFIG_MT7996_NPU
# endif
```

Windows 工作树及构建机 `/home/alex/ImmortalWrt-for-Pon` 都是这个状态。
实机 `/proc/kallsyms` 中 `mt76_npu`、`mt7996_npu` 匹配数均为 0，
普通 `mt76_rx_poll_complete`、`mt76_dma_attach` 符号存在。
实机模块和构建机打包目录中的模块 SHA-256 完全一致：

| 模块 | SHA-256 |
| --- | --- |
| mt76.ko | `2b5267177f34a6ff18216a8adc039f11d542969554c7cecaf2c98f757ca40797` |
| mt7996e.ko | `95813e3ebb4dd1c54556bb794591412a01892ad72ea77baf31f25d6e1775a0ac` |

证据：`mt76-runtime-proof.log`、`source-build-proof.log`。

## 真实测速路径与采集

用户确认客户端为 `<internal-ip>`。ARP、FDB、Wi-Fi station 信息确认：

- MAC `b2:19:05:2e:a0:c0`，连接 `phy0.2-ap2`（OPYD_6G），VLAN 3。
- 测速对端 `<internal-ip>:8079`，HTTP 首页确认为 OpenSpeedTest。
- 本机 Windows 的 WLAN 当前关联另一台 AP，未把这条无线连接误当作目标 AP 的测试路径。

在 18:42:36 左右开始的约 20.923 秒 CPU 可见抓包中，记录到六条测速上传 TCP
连接（客户端端口 37026、37038、37040、37042、37046、37048），合计
1,096,388,962 字节 TCP 有效载荷。抓包共 63,567 个 skb，内核抓包丢弃为 0。
其中存在 GRO 合并后的大 skb，因此不能把 skb 数直接当作空口帧数或计算精确的
硬件卸载百分比；持续出现的大量有效载荷证明该阶段存在大量 Linux 软件转发。

证据：`client-speedtest.pcap`、`client-speedtest-summary.json`、
`client-capture.log`、`target-sampling.log`。

## 主动诱发与有线对照

构建机是可控发包端：`<internal-host>` 和 `<internal-ip>`。UDP 测试均为固定五元组、
每秒 1,000 包、持续 8 秒；抓包使用 `-p`，未新增混杂模式设置。

| 实验 | 发包与接收 | AP 的 CPU 可见结果 | PPE |
| --- | --- | --- | --- |
| 构建机 → 目标 Wi-Fi 客户端，UDP 1200 字节 | 发 8,000 包；未在客户端部署接收器 | 8,000 个 UDP 包全部可见 | 流持续 `UNB` |
| 同一路径，UDP 64 字节 | 发 8,000 包；未在客户端部署接收器 | 8,000 个 UDP 包全部可见 | 流持续 `UNB` |
| Windows `<internal-ip>` ↔ 构建机 `<internal-ip>`，有线 UDP echo 1200 字节 | 发 8,000 包；服务端收到并回显 7,991 包，客户端收到 7,991 包 | 每方向只有起始 31 包可见，合计 62 包，约 30 毫秒后不再进入抓包 | 双向 `BND` |

Wi-Fi UDP 目标端口没有测试接收器，手机仅返回少量 ICMP port unreachable；
因此此实验用于验证 AP 转发与绑定，不用于报告手机 UDP 接收吞吐或丢包率。
小包、大包均未入表，也不支持把现象仅解释为 MTU 边界。

有线对照中 9 包未到 echo 服务端，未定位具体丢失位置，不能称为零丢包；
双向 `BND` 与 CPU 抓包在起始 31 包之后停止，构成该有线流成功卸载的证据。

另在临时观察模块运行期间，构建机发送 1,200 个 1200 字节 ICMP echo 请求，
收到 1,200 个响应；Wi-Fi PPE 观察回调依旧为零。ICMP 与实际 TCP 测速的
卸载条件不相同，此项仅作为主动触发流量的辅助证据。

证据：`udp-1200*`、`udp-64*`、`wired-control*`。

## 临时内核探针

实际内核关闭了 KPROBES/FTRACE。使用构建机与实机匹配的内核树，单独编译
`module/npu_probe.c` 为临时模块，未修改生产内核或驱动源码。
运行内核的 `airoha_ppe_check_skb`、`airoha_ppe_foe_insert_entry` 符号地址
与构建机 vmlinux 相同，模块构建成功并通过内核装载检查。

探针仅包装 `ppe->dev.ops.check_skb`，随后调用原函数，累计 Wi-Fi 提交次数；
前 16 个匹配目标的调用还会观察 MAC header、设备、VLAN、桥出口解析及绑定
前后状态。**不直接写 FOE 表，不强制绑定，不修改报文。**
mt76 调用该接口时持有 RCU 读锁；卸载时恢复原指针并等待 RCU grace period。
有线驱动直接调用原函数，因此这个回调计数只用于 Wi-Fi 路径，不能作为有线统计。

模块于 uptime `2875.256672` 装载，90 秒后统计为：

```text
calls=0 target=0 no_dev=0 no_mac=0 local_mac=0
path_fail_first16=0 before_bound=0 after_bound=0
```

uptime `2965.338118` 串口确认：

```text
NPU_PROBE removed, original callback restored
```

没有进入 Wi-Fi PPE 回调，因此这次没有获得 VLAN/FDB 解析失败的内部样本，
不能把零 `path_fail` 解释为已经验证这部分逻辑正确。
该模块依赖此次精确的内核私有结构与客户端 MAC，不宜直接用于其他内核。

证据：`module-live.log`、`serial-continuous.log`、`probe-status-1.log`、
`probe-status-2.log`。

## 统计口径及剩余验证

- `npu_attached: 1` 和固件版本 `0.1111` 只证明以太网/NPU 关联与固件启动，
  不能证明 MT76 Wi-Fi NPU 被编译或启用。
- NPU debugfs 报告 `ppe_stats: unavailable`；有线对照确实成功卸载时，FOE 的
  packets/bytes 仍为 0。因此不能用这两个零计数判定未加速。
- `offload drops` 对应 flowtable 下发错误，不完整覆盖 native bridge 学习路径。
- 本次观察 mailbox_errors 为 1、mailbox_timeouts 为 0；未发现它们增长，
  没有证据把当前 Wi-Fi 未入表归因于 mailbox 超时。
- 本次初末 `oops_count`、`warn_count` 均为 0，未观察到新增 CPU bit63 故障。

后续处理应先恢复 AN7581 的 `CONFIG_MT76_NPU` / `CONFIG_MT7996_NPU` 及对应
编译宏，重编译相互匹配的 mt76 核心、connac 与 mt7996 模块/固件，再重复
真实 TCP 双向测速与此处的固定流对照。恢复后是否仍有 VLAN、桥学习或无线质量
问题，需要另行实测；此次未证明启用后的吞吐上限或完全卸载比例。

此次按“先分析与诱发”的范围完成诊断，未恢复编译开关、未刷写、未重启，
未修改 AP 的 UCI、桥 VLAN、无线配置及 NPU 寄存器。临时模块已卸载，
串口采集已结束；原有工作树改动保留。
