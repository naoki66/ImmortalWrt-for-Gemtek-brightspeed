# XR1710G CPU1 bit63 故障复核

日期：2026-11-07；移除调频后的固件复测：2026-11-08。
原始材料：`XR1710G-CPU1-bit63-bugreport-20261107.zip`。

## 当前判断

原始日志证明异常与 CPU1 高度相关，内核指针经常出现 bit63 清零。
本次 A/B/A 对照中，两轮禁用 cpufreq 的冷启动均运行至 320 秒无异常；
中间恢复原调频路径后在 50.72 秒复现同签名故障。直接 PLL 调频路径是
目前优先嫌疑，已找到可复现的规避条件：启动前禁用调频，四核保留在
bootloader 初始 1200MHz。该结果尚未定位到具体寄存器写入，也不能
完整排除 SoC/固件对切频的限制；不应认定 CPU1 已物理损坏。
关闭 CPU1 是已观察到有效的临时规避，不是根因证明。

2026-11-08 已完成源码清理、干净构建及正常 sysupgrade。新固件编译关闭
CPU DVFS，启动无需 `cpufreq.off=1`，保留四核和初始 1200MHz。升级后
启动与一次物理冷启动均通过 CPU1 fork/exec、四核并行内存负载测试；
冷启动观察到 576.28 秒故障数仍为 0。当前已验证可用的处理是移除调频，
尚未证明原切频代码中具体指令的硬件后果，也未完成长期稳定性测试。

压缩包 CRC 校验通过，解包目录中对应文件与 ZIP 内容逐个 SHA-256 一致。
复核期间的采集保存在 `bugreport-xr1710g-cpu1-bit63/followup/`。

## 原报告需要修正的推论

1. “500MHz 无效，因此排除供电/时钟问题”不成立。`S01cpucap`
   需要通过现有 cpufreq 驱动切换频率；更早的默认 governor 也可能已切频。
   运行频率降低，不能排除切频过程导致的问题。
2. “稳定 120 秒后不再发生”与串口原文冲突。`serial-1107-212028.log`
   在 283.37 秒发生坏 PC，在 286.08 秒报告调度器 wild-memory-access。
   对照观察应至少覆盖 300 秒。
3. “相同地址重复，因此排除软件竞态”不成立。内核明确打印
   `KASLR disabled due to lack of seed`，重复代码/静态数据地址符合预期。
4. 三个子系统受损，不能排除共享的 DMA、缓存一致性或异常上下文保存问题。
   KASAN 报告的是坏指针被使用的位置，未捕获制造坏指针的第一条写入。
5. 用户态内存测试通过不能完整排除缓存、DRAM、电源或特定物理页问题。
   原测试也未固定 CPU，CPU1 离线后的 PASS 不能用于验证 CPU1。
6. `monitor5.log` 中第一轮 CPU1 离线启动 `0aa8410a` 的采样频率是
   1400000kHz，随后两轮为 500000kHz，不能把三轮都表述为已实测 500MHz。

## 补丁和构建产物核对

- `0401-pmdomain-airoha-fallback-to-PLL-registers-when-BL31-GET_FREQ-fails.patch`
  增加直接写 CPU PLL/MCUCFG 的频率控制，切 PLL2、改 PCW/分频、等待
  20 微秒后切回 ARMPLL，只在调用核心执行 `local_irq_save()`。
  对稳定条件、硬件要求和集群协调仍需验证，当前列为优先对照对象。
- `0402-pmdomain-airoha-allow-board-opt-in-direct-pll.patch` 增加
  `airoha,force-direct-pll`；XR1710G DTS 启用了此属性，启动日志确认走直接 PLL。
  因此不能直接套用“由 ATF 安全完成切频”的假设。
- 744/747 改动 RTL826x SerDes/链路状态逻辑。静态检查未发现直接修改
  arm64 返回地址、CPU1 上下文或通用指针 bit63 的代码。
  这不等于完成运行时因果排除。
- 禁用 MT76 NPU offload 后仍复现，只排除了该 offload 路径。
  启动日志仍显示 Airoha NPU 固件运行，不能据此排除整个 NPU/DMA。
- 远端 `vmlinux.debug` 中 `copy_process=ffff80008004ef00`、
  `sched_balance_find_src_group=ffff8000800b6780`、`rcu_core=ffff800080112d00`
  与串口 `/proc/kallsyms` 一致。`copy_process+0x12ac` 是从 `mm_init`
  返回后的指令；坏 PC/LR 支持返回地址受损，但没有证明损坏发生于
  栈写入、栈读取还是寄存器保存/恢复。
- 实际运行产物为 KASAN OUTLINE、48 位 VA、4 级页表；Windows 工作树
  配置写的是 INLINE。因此分析构建行为应以产物 `.config` 为准。

## 本次实机测试

### 已完成：分别固定到四个核心的用户态测试

原 boot_id：`19a8fecf-7ccb-444a-b0b4-5bd5597a068d`，频率采样 500000kHz。
在 uptime 1668.99 秒临时上线 CPU1，依次在 CPU0、CPU1、CPU2、CPU3 运行
`taskset -c N /root/memtest 1 100`，全部返回 0 / `RESULT: PASS`。
测试覆盖 address-in-address、内核指针值哨兵、两种 64 位数据模式。
未新增 Oops/KASAN，结束后恢复 CPU1 离线。

局限：这是热态短测试，不能代替冷启动或内核态上下文测试。
证据：`followup/live-core-test.log`。

### 已完成一轮：冷启动、四核、cpufreq.off=1

已把 `/etc/rc.d/S01cpuoffline` 暂存为
`/etc/rc.d/.S01cpuoffline-bit63-backup`，保留原符号链接和脚本。
保持其他软件/驱动及内核镜像，断电 10 秒重新上电，在新版 U-Boot 中执行：

```text
setenv bootargs "console=ttyS0,115200 earlycon ubi.block=0,fit root=/dev/fit0 rootwait rdinit=/sbin/init cpufreq.off=1"
run boot_ubi
```

没有执行 `saveenv` 或刷写。串口已确认内核命令行包含 `cpufreq.off=1`，
四个核心启动，PM domain 探测读取初始频率为 1200MHz。
boot_id：`f1438ef6-0fc4-4e7e-869e-d4e4168e1164`。观察至 uptime
320.01 秒，无 Oops/KASAN。`/sys/module/cpufreq/parameters/off=1`，
`/sys/devices/system/cpu/cpufreq/` 不存在，在线列表为 `0-3`。

在 CPU1 上运行 1000 次外部 `cat /proc/self/stat` 的 fork/exec 测试，返回 0；
绑定 CPU1 的 `memtest 64 10` 返回 0 / PASS。
只读 PLL 寄存器值为 PCW `0x18000000`、CHG `0x00080105`、
MCUCFG source `0x000002ff`，按驱动算法解码为 1200MHz。
证据：`followup/cold-cpufreq-off.log`，包含本轮完整 dmesg。

单独看这一轮阴性结果，不足以证明补丁因果；应结合后续 B/A 结果。

另一个已确认的配置差异：DTS 中虽有
`cpufreq.default_governor=powersave`，实际 U-Boot bootargs 覆盖后不含此项；
实际构建的默认 governor 是 ONDEMAND。因此 `S01cpucap` 运行前并非已知
一直处于 powersave/500MHz。

### 已完成：恢复原调频路径的四核冷启动对照

boot_id：`eca8af35-506f-4b53-87dd-cfb37e774c11`。用户再次断电上电，
没有刷写或改内核；启动参数不含 `cpufreq.off=1`，sysfs 参数 `off=0`，
四核在线，uptime 82.85 秒采样频率 500000kHz。

在 50.719389 秒发生：

```text
Unable to handle kernel paging request at virtual address 7fff800080319fd8
CPU: 1 UID: 0 PID: 3553 Comm: odhcpd
pc : 0x7fff800080319fd8
lr : 0x7fff800080319fd8
kasan_quarantine_reduce+0x138/0x1bc
__kasan_slab_alloc+0x58/0x84
kmem_cache_alloc_noprof+0xcc/0x2a4
```

证据：`followup/cold-control-dvfs.log`。上一轮等待超过采集器原先的
15 分钟时限，未捕获本轮最早期 UART；已从本轮内核补采完整 dmesg、
boot_id、cmdline、在线列表和 cpufreq 状态，不能称为本轮完整 UART 录像。
保存后暂时下线 CPU1，随后进行了下一轮冷启动反向复验。

### 已完成：再次禁用调频的四核冷启动反向复验

boot_id：`74c7c2e8-1a29-4744-9806-e9450c080dd9`。断电后重新上电，
自动停在新版 U-Boot，再次临时加入 `cpufreq.off=1`；没有刷写或保存环境。
本轮内核 FIT SHA1 为 `f7541598f00655f191b647a011d7a32e551c8a69`，
DTB SHA1 为 `92efaa9af9549dc951e4929c033d8ec70b93f37e`，与第一轮 A 相同。

观察至 uptime 320.13 秒：四核在线，`off=1`，无 Oops/KASAN。
CPU1 绑定运行 `memtest 64 10`，返回 0 / PASS；PCW/CHG 仍为
`0x18000000` / `0x00080105`，解码为 1200MHz。
本机 HTTP 请求返回成功，WAN 和三路 Wi-Fi AP 接口均为 UP。
证据：`followup/cold-cpufreq-off-repeat.log`，含完整冷启动及最终 dmesg。
诊断结束恢复开机保底链接后，最终采样 uptime 458.68 秒，仍为四核在线、
`off=1`、故障数 0。

| 实验 | 四核在线 | cpufreq | 结果 |
| --- | --- | --- | --- |
| A：禁用调频 | 是 | off=1，初始 PLL 1200MHz | 320 秒无异常，CPU1 压测通过 |
| B：原调频路径 | 是 | off=0，82.85 秒采样 500MHz | 50.72 秒 CPU1 bit63 故障 |
| A：再次禁用调频 | 是 | off=1，PLL 1200MHz | 最终 458.68 秒无异常，CPU1 压测通过 |

该 A/B/A 结果支持优先处理直接 PLL 调频路径。样本量仍小，且禁用调频
也改变了启动时序，不能把相关性表述成已经逐行证明了 0401/0402 中的
某条指令有误。禁止把未经硬件文档及实测验证的 PLL 写入改法作为正式修复。

恢复方式（Linux 中）：

```sh
test ! -e /etc/rc.d/S01cpuoffline &&
    mv /etc/rc.d/.S01cpuoffline-bit63-backup /etc/rc.d/S01cpuoffline
echo 0 > /sys/devices/system/cpu/cpu1/online
```

`cpufreq.off=1` 仅在本次 U-Boot 内存环境中，重启后恢复原启动参数。

## 当前处理建议

1. 当前已验证的四核规避：在内核启动参数中使用 `cpufreq.off=1`，
   保留 bootloader 的初始 1200MHz。只在 S01 限到 500MHz 不等价。
2. 持久化应让该参数在内核初始化前生效，或制作 XR1710G 专用、禁用
   CPU DVFS 提供者的固件。DTS `chosen.bootargs` 会被当前 U-Boot 环境覆盖，
   因此只往 DTS 的 bootargs 中追加参数并不能保证生效。
3. 若希望恢复动态调频，应先核对 ATF AVS 支持和 OPP 范围，再验证安全的
   固件控制路径或厂商规定的 PLL 切换序列、稳定条件和集群协调。
   不建议继续强制直接 PLL 并仅用降低最高频率来掩盖问题。
4. 前一阶段 A/B/A 没有修改内核补丁或刷写固件。当时运行保留四核、禁用调频；
   已验证恢复 `/etc/rc.d/S01cpuoffline -> ../init.d/cpuoffline`，
   作为下次未加参数启动的临时保底，不会立即关闭本次运行的 CPU1。

## 下一步判据

- 若完全禁用 cpufreq 后仍出现同签名：降低直接 PLL 切频路径的优先级，
  下轮应从启动前禁用 Airoha NPU/以太网/PCIe 做最小系统对照，避免运行时
  unbind 已知会崩溃的 NPU 驱动。
- 两轮禁用调频已通过本次 320 秒观察，但还不能代表长期稳定性验证。
  正式部署后仍需更长时间、更多次冷启动及正常业务负载验证。
- 当前优先嫌疑是直接 PLL 调频路径。对其进一步修复，需要把软件切换
  序列与硬件/固件要求对应起来；不能直接把问题定性为主板硬件损坏。

## 2026-11-08：移除 CPU DVFS 的固件实验

用户要求分析源码、彻底清理 CPU PLL/cpufreq 并编译复测。修改范围为
AN7581 的 CPU DVFS，保留 PSCI 四核启动、基础外设时钟、温度读取及
120°C critical 过热关机；取消依赖 cpufreq 的降频 cooling map。
由于内核配置和 SoC DTS 共用，此变更影响 AN7581 下所有板型的 CPU
调频支持，不能当作只改变 XR1710G 的板级设置。AN7583 原生支持保留。

源码改动：

- 删除 0401/0402 直接 PLL fallback/强制绕过 ATF 补丁。
- 从 AN7581 SoC DTS 删除 CPU OPP、SMCCC OPP、调频 provider 及每核
  clock/performance-domain/cooling 引用；删除 XR1710G/XG2010G 两种布局
  的强制 PLL 属性、MMIO 映射、1.25–1.4GHz OPP 和 governor 启动参数。
- 编译关闭 `CPU_FREQ` 和独立的 `AIROHA_CPU_PM_DOMAIN`；其依赖的
  Airoha cpufreq driver、通用 CPU OPP/genpd 支持随之关闭。
- 1710 seed 不再选择通用 cpufreq 包；删除板级调频 UCI defaults。
  通用包本身及 607 原生驱动返回值修复保留，后者不进入本测试内核。
- 外部 LuCI feed 通过本仓库 `patches/feeds/app_airoha/` 的可复现补丁修改：
  无 cpufreq core 时启动脚本立即返回，页面隐藏调频选择控件；RPC
  本身已在没有 policy 时拒绝写入。没有给 CPU PLL 增加替代写入。
- 保留 MT76 NPU offload 关闭、744/747 PHY 修改和实际运行的 KASAN
  OUTLINE/VA48 条件。补全 KASAN 配置项及 VA39 的显式关闭，避免干净
  构建要求交互补配置；`BRIDGE_NETFILTER=m` 与原运行产物一致。

远端构建：`alex@10.10.20.6:/home/alex/ImmortalWrt-for-Pon`。
使用现有工具链、feeds 和顶层配置，不更新 feeds，不 reset 工作树。
原配置、源码、工作树 diff、符号 ELF 和基线固件备份到
`/home/alex/verify-logs/xr1710g-nodvfs-20261108/`。
基线 sysupgrade SHA256：
`bee9e0b091edd0df52288d6a59e8460d076b55e41682957208f7b48093cae188`。
先执行 `make target/linux/clean`，确认重新解包后的 provider 源码不再
包含直接 PLL 实现，再完整构建。测试版标识 `20261108-nodvfs-test`。

实机配置已在刷写前备份；网络和 Wi-Fi 设置保留，恢复包去掉旧 cpufreq
配置、NPU CPU 设置及纯诊断 rc.local。CPU1 离线/限频脚本另行备份，
不带入新镜像。

### 已完成：产物与升级校验

本地固件：
`bin/nodvfs-test-20261108/xr1710g-20261108-nodvfs-test-sysupgrade.itb`
（53,748,024 字节）。SHA256：
`9728a21979e278b5cdd1b8a95839a16bdee843bfcf608e8b5b402d97680bf6f2`。

从最终 FIT 的外置数据区提取并逐项核对 SHA1：

| 组成 | SHA1 |
| --- | --- |
| kernel | `0b4b8048653764a3dcc74788dc4d11137f939a44` |
| DTB | `2df5cb9a302ec19a03543358bd93f30a4be59f17` |
| rootfs | `6951745903753ddb15b7dda848f9a9c1af63b210` |

FIT DTB 与本次生成的 DTB 逐字节一致：四核均由 PSCI 启动，没有 CPU
调频 provider/OPP 或 CPU 时钟/性能域引用。解包 FIT 内的 squashfs 确认
无 cpufreq 包、旧限频/离线脚本和调频 defaults，NPU 启动脚本已含
无 cpufreq 时立即返回的处理，版本标识正确。符号表中没有 Airoha CPU
调频/PM-domain/直接 PLL 控制函数及 `cpufreq_register_driver`。
实际内核 `.config` 相对基线的有效差异仅为 CPU DVFS 及其依赖关闭。

Gemtek profile 隔离检查通过。通用 artifact 检查脚本会匹配输出目录中
旧镜像，不能用其成功证明新固件正确；本次另行验证了上述精确文件。
元数据 supported_devices 仅为 `gemtek,xr1710g`，未使用 `xr1710g-ubi`
布局。主机和设备上固件 SHA256 相同，`sysupgrade -T -f` 返回 0。
随后执行正常 sysupgrade，日志记录 `sysupgrade successful`。
没有刷 bootloader、保存 U-Boot 环境或改基础 PLL 初始化。
FIT/kernel 时间戳使用可复现构建的旧 epoch，镜像身份以版本及哈希核对。

证据：`followup/artifact-verification.log`、`followup/nodvfs-kernel.config`、
`followup/nodvfs-upgrade.log`。构建源码归档保存在本地同一固件目录的
`final-source.tar.gz`，包含当次构建配置和已有 PHY/NPU 改动。

### 已完成：升级后的四核启动和负载测试

boot_id：`f23bf293-80ef-4389-9e8e-b9c7f5030131`。
实际命令行不含 `cpufreq.off=1`，四核在线，
`/sys/module/cpufreq` 和 cpufreq policy 均不存在，DT 中也没有 CPU
OPP/provider。CPU1 的 1000 次 fork/exec 通过，四核同时各运行
64MiB×20 轮 memtest，全部 PASS，脚本返回 0。
负载前后 PCW/CHG/source 为 `0x18000000` / `0x00080105` /
`0x000002ff`，解码仍为 bootloader 初始 1200MHz。
Web、WAN 和三路 Wi-Fi AP 工作；采样温度 42.6°C。

uptime 264.19 秒完整内核故障筛查为 0；321.63 秒仍四核在线，PLL 未变，
调频 RPC `setCpuSettings` 返回 `CPU frequency scaling is not available`。
该 RPC 没有恢复 policy 或写 CPU PLL。
证据：`followup/nodvfs-warm-test.log`（含完整测试输出及 dmesg）。

### 冷启动复测

用户完成断电至少 10 秒再上电。boot_id：
`1742613e-4597-4fcf-a83d-97caecfe33e5`。
采集进程没有保留本轮最早期 UART；已在 uptime 497.77 秒补采本轮完整
dmesg（从 0 秒开始）、版本、命令行和四核在线状态。不得称为本轮完整
UART 录像。已确认使用 nodvfs 固件，不含 `cpufreq.off=1`，无原同签名
故障。

在 uptime 520.37 秒开始负载复测，544.78 秒测试完成：CPU1 的
1000 次 fork/exec 通过，四核并行各 64MiB×20 轮 memtest 全部 PASS，
脚本返回 0。负载前后只读 PLL 寄存器仍为上述初始 1200MHz 对应值。
Web 请求成功，WAN 获得原地址、三路 Wi-Fi AP 正常，温度采样 35.3°C。
uptime 576.28 秒再次确认四核在线、内核故障筛查计数为 0。
无 CPU1 离线脚本、限频脚本、调频包或额外的禁调频启动参数。
证据：`followup/nodvfs-cold-boot.log`，含本轮完整 dmesg 与测试输出。

| 新固件实验 | boot_id | 观察和结果 |
| --- | --- | --- |
| sysupgrade 后启动 | `f23bf293-80ef-4389-9e8e-b9c7f5030131` | 四核，321.63 秒；CPU1 fork/exec、四核内存负载通过 |
| 物理断电冷启动 | `1742613e-4597-4fcf-a83d-97caecfe33e5` | 四核，576.28 秒；相同负载通过，故障计数 0 |

这验证了移除 CPU DVFS 后可以保持四核运行，结合前一阶段 A/B/A，
直接 PLL 调频仍为首要嫌疑。实验没有隔离直接 PLL 序列中的某一条
寄存器写入，也不能区分实现缺陷与 SoC/ATF/供电对切频的限制。
当前设备留在该 nodvfs 实验固件运行，保留 KASAN；没有恢复 CPU1 离线。
后续如恢复调频，应另开实验验证厂商规定的固件接口与时钟切换要求。
