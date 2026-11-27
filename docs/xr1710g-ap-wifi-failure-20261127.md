# XR1710G AP 无线启动失败诊断（2026-11-27）

## 结论

SSH 检查 `root@<internal-ip>`：无线启动失败的直接原因是镜像中的
MT76 无线模块与运行内核使用了不同的 `struct sk_buff` 布局。
`mt7996e` 在首次 MCU 初始化命令阶段触发缓冲区下溢并 Oops，尚未注册无线 PHY。

设备为 Gemtek XR1710G，版本 `20261127-47d8c5a1`，内核 `6.18.60`。
初次诊断采用只读检查，没有修改设备配置、重载驱动或重启设备。

## 实机证据

启动约 14.66 秒出现：

```text
skbuff: skb_under_panic: ... len:68 put:64 ... dev:<NULL>
Kernel BUG at skb_panic+0x4c/0x50
mt7996_mcu_send_message+0x110/0x1720 [mt7996e]
mt76_mcu_skb_send_and_get_msg ... [mt76]
mt76_mcu_send_and_get_msg ... [mt76]
mt76_connac_mcu_patch_sem_ctrl ... [mt76_connac_lib]
mt7996_mcu_init_firmware ... [mt7996e]
mt7996_pci_probe ... [mt7996e]
```

`/proc/modules` 中 `mt7996e` 停在 `Loading`，模块 `initstate` 为 `coming`；
`/sys/class/ieee80211` 为空，`iw dev` 无输出，`wifi status` 为 `{}`，
`/etc/config/wireless` 为零字节。PCIe 已枚举到 `14c3:7990` 和 `14c3:7991`，
MT7996 的 ROM patch、WM、WA、DSP 和 EEPROM 文件均存在。

从设备读取 `/sys/kernel/btf/vmlinux` 并解析类型信息，再反汇编设备实际安装的
`mt76.ko`、`mt7996e.ko`，得到以下字节偏移：

| `sk_buff` 字段 | 运行内核 BTF | 无线模块机器码 |
| --- | ---: | ---: |
| `len` | 104 | 112（`mt7996e`） |
| `tail` | 176 | 184（`mt76`） |
| `head` | 184 | 192（`mt76`） |
| `data` | 192 | 200（`mt76`） |

因此 `__mt76_mcu_msg_alloc()` 的清零、`skb_reserve()` 等操作访问了错误字段，
与随后内核 `skb_push()` 使用的布局冲突。该差异足以解释此次启动崩溃。
设备 `/rom` 中也包含这些模块，因此问题存在于镜像内置模块。

原始 BTF 与模块副本保存在本地忽略目录 `tmp/ap-wifi-20261127/`。

## 构建侧证据与原因判断

核对编译机 `alex@<internal-host>` 的 `/home/alex/ImmortalWrt-for-Pon`：

- AP 内核 `.config` 禁用了 `CONFIG_NF_CONNTRACK`。
- 此内核的 `include/linux/skbuff.h` 在启用 `CONFIG_NF_CONNTRACK` 或
  `CONFIG_NF_CONNTRACK_MODULE` 时，于 `len` 之前增加一个 8 字节的 `_nfct` 字段，
  正好解释实机观察到的偏移差。
- 编译机 `mt76/mcu.o` 和 `mt7996/mcu.o` 的时间分别为 14:58:12 和 14:58:17，
  AP 内核 `vmlinux` 为 15:00:52；AP 编译日志中 MT76 阶段约 2.22 秒，复用了旧对象。
- 五固件脚本按普通 1710 → 1710 AP 顺序使用同一构建树，切换前未清理无线包。

综合判断：普通版切换到 AP 配置后，内核取消连接跟踪并改变了内核数据结构，
但无线包继续使用普通版配置下的对象文件，形成 ABI 不一致的镜像。

## 已实现修复

`scripts/set-build-version.sh` 的内核配置指纹升级到版本 2：使用与
`Kernel/Configure/Default` 相同的 `package-metadata.pl kconfig` 生成软件包
KCONFIG，并纳入通用、target、subtarget 内核默认配置和环境配置的哈希。
元数据尚未生成时保守跟踪所有软件包选择；生成后切换到完整指纹也会清理旧对象。

指纹变化时沿用现有清理机制，删除外部模块包的构建目录，重新构建
mac80211、MT76 及其他外部模块。保留内核源码树、host 工具和安装副本，
避免破坏打包戳。没有修改无线驱动收发路径。

新增 `scripts/check-wireless-kernel-abi.py`，从内核和独立对象文件的 DWARF
比较 `sk_buff` 大小及 `len/tail/end/head/data` 偏移；不使用可能引用内核类型的
模块 split BTF 作为独立证据。旧无线对象校验失败，重编对象校验通过。

## 编译与回归验证

在 `alex@<internal-host>` 以 `make -j4 V=s` 完成首次修复编译，`BUILD_RC=0`。
测试镜像版本为 `20261127-47d8c5a1-apfix1`，大小 20,537,687 字节，SHA256：

```text
60f15660e6b24cfd2f43b743fc7d3474900c69286e12d5a17803177a7f58e097
```

内核及 MT76 MCU、MT7996 MCU、connac MCU、mac80211 和 cfg80211 对象均为
`sizeof(sk_buff)=216`，上述五字段偏移分别为 `104/176/180/184/192`。
FIT magic、AP config/manifest 校验通过；从实际 ITB 提取 rootfs 确认 epoch 为 2、
包含 Bootstrap 主题及 `mt7996e.ko`，没有 Argon 资源。

回归验证通过：普通版/AP 双向切换、软件包 KCONFIG 和 target 默认配置变化、
元数据缺失回退及无关产物保留；AP 默认配置迁移和幂等性；27 种 board/variant
隔离组合；OTA 的 41 个断言（包含无校验附件时使用 GitHub asset.digest，以及
旧发布通用 `sha256sums` 的 AP 校验回退）。发布上传白名单也已离线验证，只允许
ITB，拒绝 SHA256 校验附件、manifest、config 和 buildinfo；此测试使用模拟 gh，
没有创建 Release。

## 提交版本重编与刷写

修改已推送到源码仓库，固件对应提交 `62489f88072`。
编译机同步该提交后重新以 `-j4` 构建，`BUILD_RC=0`：

```text
immortalwrt-naoki66-20261127-62489f88-ap-airoha-an7581-gemtek_xr1710g-squashfs-sysupgrade.itb
20537680 bytes
sha256:0bfb9eaa1d9854c5dfc27b67554ac2883f0e55976ad9936f6038745330f279a8
```

最终 ITB 提取的五个无线模块与构建 rootfs 安装副本逐字节一致；未剥离的最终
模块 DWARF 与内核也全部通过布局检查。epoch 为 2，Bootstrap 存在，Argon 不存在。
编译机、本地和设备 `/tmp` 三端 SHA256 一致，设备 `sysupgrade -T` 返回成功。

2026-11-27 16:10:02 CST 在设备执行 `sysupgrade -n /tmp/apfix-62489f88.itb`。
升级关闭服务后，设备持续响应 ping，但超过 5 分钟 SSH/HTTP/Telnet 仍未开放，
尚不能确认新版本已启动。请求现场断电重启后继续验收。

可能原因：旧内核在 `driver_probe_device()` 调用期间 Oops，未执行 `probe_count`
递减；而重启路径 `device_shutdown()` 会先调用 `wait_for_device_probe()` 等待
该计数归零。源码路径为 `drivers/base/dd.c` 与 `drivers/base/core.c`。
这能够解释升级关闭服务后重启卡住，但没有串口日志，不能据此确认升级所处阶段。

## 重启后的实机验收

2026-11-27 16:26 CST 后已通过 SSH 确认设备运行 `20261127-62489f88`、
内核 `6.18.60`，配置 epoch 为 2。此前升级后等待重启的记录已结束。

- `mt7996e` 的 initstate 为 `live`，本次启动未发现 Oops、panic、
  `skb_under_panic` 或 Call trace。
- MT7996 在一个 `phy0` 下提供三路 radio，2.4G / 5G / 6G 均有
  `AP-ENABLED`，不是必须出现三个独立 phy 名称。
- 5G、6G 已观察到真实客户端关联；随后 AC 重新下发配置，多个 SSID 的
  客户端完成 WPA 加密握手。所见 PHY 速率不能当成实测吞吐。
- Bootstrap 已安装并启用，Argon 不存在；LED 为绿灯亮、蓝灯灭。
- AC 下发后可通过 `<internal-ip>/24` 管理，桥上同时有其他业务 VLAN 地址。

`bridger` 进程和启动链接存在，PPE `/sys/kernel/debug/ppe/bind` 可见多条
`BND` IPv4 / IPv6 流，包含 VLAN 3 的无线客户端流量。概览的三个旧状态分别
读取防火墙 flow_offloading 配置、bridge-netfilter 的 AP 相关 sysctl、VLAN
相关 sysctl，没有覆盖 bridger 的 TC 桥接路径。因此三个状态均为 0，不能
推断所有硬件卸载被关闭，也不应为了点亮状态而开启桥 netfilter。
用户反馈测速超过 3000Mbps；未同步捕获测速流和 CPU 负载，不能据此断言
该次测试的每条流均走硬件。

EIP93 平台设备存在但未绑定驱动；AP 内核 `CONFIG_CRYPTO_HW` 未启用，
镜像没有 EIP93 模块。它是独立的系统加密引擎，MT7996 的无线密钥路径在
`mt7996_set_key()` / `mt7996_set_hw_key()` 中，不依赖此平台驱动。
本次没有为普通桥接 AP 补装 EIP93 或更改 AC 下发配置。

尚需区分的非致命日志：

- `WDT failed to set timeout 30s: Invalid argument`：watchdog 设备存在，
  procd 已持有它，但 30 秒设置被拒绝；尚未确认实际超时，不能判为完全正常。
- `PPE flow stats unavailable: -22`：当前 NPU 固件 `0.1111` 不提供该统计
  命令，debugfs 报 `ppe_stats: unsupported`、mailbox timeouts 为 0；
  BND 流仍存在，不能将统计缺失当作卸载失败。
- AC 重下发前曾有 `127.0.0.1:8090` enrollment 连接拒绝，最后样本为
  16:28:30；随后已收到配置。没有修改 AC 发现或控制器地址。

## Bootstrap 概览显示修复

概览源码位于 `<redacted-private-feed>` feed，修复提交为
`5ca6d23b03c406c80749e7ca617a6c85df3d92ef`，包版本 `2.0.0-r22`。
Bootstrap 的 `#view div[style] > svg line[style]` 使用 `!important`
强制重画旧实时图表，误将本页 CPU 网格、悬停线和断点连线改成白色。
将相对定位移到 `.ai-chart-wrap` 类以避开该规则，并将文字映射改为
`text-color-highest` / `text-color-high`，避免暗色主题使用近黑色辅助文字。

已备份设备原页面资源并同步三个 JS 文件，无需重启网络。实机暗色模式
验证网格线为 `rgb(51,51,51)`，坐标为 `rgb(191,191,191)`，正文为白色，
截图确认曲线和文字清晰，浏览器未发现 error/warn。JS 语法、diff 空白与
LF / 无 BOM 检查通过。本节记录的是在线资源修复，设备固件版本仍为
`20261127-62489f88`；没有因页面修改重新刷写或发布 Release。
