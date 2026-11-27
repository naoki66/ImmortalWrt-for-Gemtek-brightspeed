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

重启后需确认新版本、无 Oops、无线 PHY 注册成功、三频 AP 启动及 Bootstrap
默认主题。终端连接和吞吐需有实际客户端证据才判定通过。
