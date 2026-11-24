# Issue 106：XR1710G 实机检查与 NPU 恢复补丁修正

检查日期：2026-11-25（Asia/Shanghai）。目标：`root@<internal-ip>`。
源码判断以本地工作树为准。没有修改路由器配置、替换模块、重启无线、
执行压力测速或写入 `sys_recovery`。诊断文件保存在
`diagnostics/issue106-20261125/`，该目录受仓库忽略规则管理。
本报告先记录只读调查，再记录用户授权后的本地补丁修正和隔离构建。

## 结论

1. 实机当前没有重现 issue 中的挂死。当前启动周期 PCIe AER 计数为零，
   WM/WA 完整重置计数均为零；检查前后的 dmesg 完全相同。
2. 实机磁盘模块的反汇编、加载基址和符号地址核对表明，完整重置分支
   缺少 NPU stop/re-init；L1 分支只初始化一次并忽略返回值。
   这与本地 128、129 补丁多套一层 diff、未实际修改驱动的判断一致。
3. 本轮启动约 42 秒时发生过一次 NPU RX 路径的 TX-free 通知解析
   边界 WARNING。它不是本轮检查诱发，也不能据此证明 issue 的首次触发原因。
4. 只读检查不能证明修正恢复补丁后已经能够恢复，也不能解释报告者
   关闭 NPU 后的低吞吐；这两项需要后续受控实验。
5. 后续已修正 128、129 的补丁格式、完整复位 NPU 生命周期及 L1
   失败升级路径。完整补丁栈应用、NPU 开关两种配置编译链接、7 种
   L1 模拟场景检查均已通过；没有部署到实机，不能据此宣称挂死已解决。

## 实机身份及运行状态

| 项目 | 结果 |
| --- | --- |
| 型号 | Gemtek XR1710G，airoha/an7581 |
| 固件自报版本 | `20261124-556b7863`，区别于 issue 的 `20261121-498af0a0` |
| 内核 | `6.18.60` |
| mt76 软件包版本 | `6.18.60.2026.10.28~0936617d-r4` |
| boot_id | `d2a60bac-a255-4d2d-afe5-7e72d11613b5` |
| 最后检查 uptime | 1 天 51 分钟 |
| mt76 npu_enable / mt7996e wed_enable | `Y` / `N` |
| NPU firmware | `0.1111` |
| NPU mailbox_errors / mailbox_timeouts | `1` / `0`，两次采样没有增长 |
| PCIe AER | 两个 root port 及两个 endpoint 的各类计数均为零 |
| WM / WA SYS_RESET_COUNT | `0` / `0` |
| dmesg WARNING | 初末均为 1，dmesg 字节内容未变 |

证据：`baseline-confirmed.log`、`runtime.log`、`radio-pcie.log`、
`npu-stations.log`、`dmesg-initial.log`、`dmesg-final.log`。
最初的 `baseline.log` 含一次 SSH 标准输入 CRLF 导致的命令错误，
后续改为直接传递 LF 命令并重新采集；不以该失败命令判断设备状态。

## 二进制验证恢复逻辑

从设备只读复制 `/lib/modules/6.18.60/mt7996e.ko` 到本地分析。
SHA-256：

```text
c5e4d53405a7eb11c1d2b6daa2e6feb80198e7ddb8264ad8c30011767b27b114
```

模块 `.text` 加载基址：`0xffffffc0794c3c40`。
ELF 符号偏移与实机 `/proc/kallsyms` 地址吻合，包括：

| 符号 | ELF .text 偏移 | 运行地址 |
| --- | --- | --- |
| mt7996_mac_reset_work | `0x19210` | `0xffffffc0794dce50` |
| __mt7996_npu_hw_init | `0x1ed40` | `0xffffffc0794e2980` |
| mt7996_npu_hw_stop | `0x1fce0` | `0xffffffc0794e3920` |

编译器将完整重置逻辑合入 `mt7996_mac_reset_work`。
完整重置分支调用 `mt7996_dma_reset`、`mt7996_mcu_init_firmware` 等，
没有调用 NPU stop/re-init。NPU stop 在 L1 分支的 `0x19c24`，
re-init 在 `0x19e78`。后者调用返回后，`0x19e7c` 立即执行
`mov x0, #0x200`，覆盖返回值；没有错误判断或五次重试。

模块也没有 128、129 拟增加的 `NPU re-init after full reset failed`、
`NPU re-init failed after L1 SER` 日志字符串，且仍保留不带错误码的
`failed getting NPU fw version`。这些字符串是辅助证据；主要证据为调用流程。

本地 128、129 文件的外层 diff 目标是
`package/kernel/mt76/patches/*.patch`，不是 `mt7996/mac.c`。
构建的 `patch -p1` 只处理这一层，不会递归应用新生成的补丁。
因此源码里存在补丁文件不能代表其修复进入了模块。
本地 132、133 也有相同包装问题，但本轮没有据此认定这两项与 issue 因果相关。

证据：`mt7996e.ko`、`mt7996e-symbols.log`、
`mt7996e-disassembly.log`、`reset-work-disassembly.log`。

## 开机 WARNING 的实际含义

原始日志在 uptime `42.405368` 报告：

```text
WARNING at mt7996_mac_wtbl_lmac_addr+0x638/0x868
mt7996_queue_rx_skb
mt76_npu_rx_poll
```

不能根据这个最近可见符号名直接认定 WTBL 寻址故障。
ELF 中 `mt7996_mac_wtbl_lmac_addr` 本体只有 104 字节，而告警偏移为
`0x638`，位于后方没有独立可见符号的代码。
按加载基址换算，故障指令是 `.text+0x15ef8` 的 `brk #0x800`。

附近代码调用 `mt76_token_release`，属于 TX-free 通知解析。
`0x15a2c` 从报文头提取 10 位计数到 `w27`；`w26` 为已处理计数。
`x25` 在函数入口设为数据起点加长度，`x20` 为当前解析指针。
`0x15a7c` 检查计数尚未完成后，`0x15a84` 比较末尾与当前指针；
到达末尾即跳至告警。

原始寄存器为 `w27=25`、`w26=6`，且 `x25=x20`。
因此这次 WARNING 表示通知声明的项目尚未处理完，解析已到数据末尾。
可能涉及通知长度、重组或报文格式解释不一致；没有保存触发时完整报文，
不能进一步区分 NPU 截断、RX 重组、固件格式或其他原因。

该告警是 WARN_ONCE 类检查；之后未增加 WARNING 不代表该条件绝不再发生。
本轮没有发现后续固件超时或重置，因此不能把它与 issue 的测速挂死直接连接。

## 当前负载及卸载观察的限制

两次 `/proc/stat` 和线程 stat 采样相隔 `52.76` 秒：

- 全机 CPU 忙碌比例约 `1.656%`。
- 最大 NAPI 线程约单核 `1.611%`；mt76-tx 线程约单核 `0.152%`。
- 没有出现报告中的持续单核满载。
- PPE summary 有 bound 流，NPU IRQ 及 RX 路径存在活动；
  未按目标客户端五元组核对这些 bound 流，不能据此宣称指定 Wi-Fi 流已卸载。
- 固件报告 `ppe_stats: unsupported`，流量计数为 `n/a`；
  不能由此判定卸载失败。

证据：`health-sample1.log`、`health-sample2.log`、`health-summary.json`。
线程 CPU 计算按 Linux USER_HZ=100；采样不是压力测速窗口。

## 建议的后续顺序

1. 在本地正确展开、重整 128 和 129，验证补丁应用后真正修改驱动，
   再以构建后二进制核对调用流程；现已完成，见文末实施记录。
2. 在可中断无线的维护窗口，保留有线管理和外部日志，验证主动完整重置。
   只有这个实验能检验恢复修复是否有效，当前零次重置不能证明恢复正常。
3. 使用同一客户端、同一 iperf3 参数分别测试路由器本机服务和有线主机服务，
   捕获首次异常，单独验证测速触发条件。
4. 若 TX-free 长度异常仍存在，采集报文声明长度、实际长度、队列及
   NPU RX slot count；避免只凭最近可见符号名修改 WTBL 代码。

## 再次复核：是否需要修正补丁（实施前）

需要修正，但应区分补丁应用错误和恢复策略的完整性。

在临时目录再次拆解 128、129、132、133，分别用 `git apply --numstat`
检查外层和内部补丁，并对外层执行 `patch --dry-run -p1`。
四个外层补丁均只新增 `.patch` 文件；内部补丁语法均可解析，
目标分别为 `mt7996/mac.c`、`mt7996/npu.c`、`mt7996/mcu.c` 和
`mt7996/pci.c`。结果保存在 `patch-reaudit.json`。
这只是补丁语法及目标验证；本轮没有完整 mt76 构建树，
没有据此声称内部补丁已通过当前源码的 prepare、编译或运行测试。

| 补丁 | 处理建议 | 原因 |
| --- | --- | --- |
| 128 | 优先修正应用格式，复核后构建验证 | 直接补足完整重置的 NPU 生命周期和队列处理，实机确认相应逻辑缺失 |
| 129 | 修正格式，并补足持续失败的处理 | 有限重试能处理瞬态错误，但原补丁五次失败后仍继续恢复收尾 |
| 132 | 单独审核 | 防止注册完成前触发恢复，不能由当前运行中故障证明其必要性 |
| 133 | 单独审核 | 涉及 PCIe probe、bus mastering 和 shutdown，影响范围大于运行中恢复 |

128 中完整重置前的 NPU stop 尤其重要：实机完整重置路径会先初始化
无线固件，然后才到拟增加的 NPU re-init 位置。因此，单纯增加后续
NPU 初始化重试，不能处理已经发生在前面的无线固件初始化失败。
仍需审核 NPU stop 返回错误和部分初始化失败后的重复完整重置，
不能把旧补丁的方案视为已经验证的完整恢复保证。

129 的明确不足是：重试失败后只有 `dev_err`，没有失败跳转、退出或
升级恢复的处理；后面的清除 reset 状态、恢复队列等收尾未由该补丁改变。
补丁本身也没有移除原有的 `L1 SER recovery completed` 输出。
所以“增加五次重试”并不等于“失败后不再按成功继续”。
最终失败路径需要结合锁、NAPI 和 workqueue 状态设计，避免简单加入
`return` 后留下锁或复位状态，也避免在持锁时直接调用另一条恢复路径。

建议修改范围先围绕 128、129；构建时重编并核对相互匹配的 mt76 模块，
在产物中确认真实调用流程，再分别验证完整重置和测速触发条件。
TX-free 边界 WARNING 继续独立追查，不通过关闭告警掩盖它。
上述再次复核时尚未修改驱动补丁或实机状态。

## 授权后的修正实施：2026-11-25

本次修改只涉及本地 128、129 及 mt76 软件包 release（`4 → 5`）。
修正与验证阶段没有从 GitHub 同步仓库代码，也没有提交、推送、替换设备模块
或重启无线；后续提交发布由用户另行授权。
132、133 保留原样，其嵌套补丁格式仍是单独待审核事项；本次的
“完整补丁栈通过”只表示构建脚本能够应用这些文件，不表示 132、133
内部的驱动修改已经生效。

### 128：每次完整复位均处理 NPU

- 去除外层“新增另一个补丁文件”的 diff，直接修改 `mt7996/mac.c`、
  `mt7996/npu.c` 和 `mt7996/mt7996.h`。
- 将 stop 拆分为持锁 helper 和原有加锁 wrapper。完整复位已经持有
  `mt76.mutex`，使用 helper，避免重复获取同一把锁。
- 在完整复位的每次尝试中先检查 NPU stop，再进入 DMA/WFSYS reset；
  固件初始化后重新交付 ring。stop/init 错误返回已有最多 10 次重试循环。
- 两处 RX NAPI 遍历均跳过 NPU 所有的 RRO、TX-free 队列。
- 编译关闭 NPU 时提供零返回 stub。

NPU stop 持续失败时不会强行执行这一次 DMA/WFSYS reset，最终仍由
现有完整复位逻辑报告失败。该补丁不保证 NPU 邮箱或无线固件永久无响应时
一定能够恢复，也没有改写完整复位重试耗尽后的既有 mac80211 重启逻辑。

### 129：L1 重试与失败升级

- 去除外层 diff，直接修改驱动；检查初始 NPU stop 返回值。
- NPU init 最多尝试 5 次，间隔 200 ms；再次初始化前先停止部分编程状态。
  中间 stop 失败则提前结束重试。
- 持续失败时保留 RESET 标志，保持 mac80211 发送队列停止；配平 host NAPI
  和 worker、释放 mutex 后，在同一个 reset_work 中进入完整复位分支。
- 失败分支不执行 L1 的唤醒队列、更新 beacon、重排 mac_work 或成功日志。
  后续完整复位仍按自身既有流程收尾。
- NPU firmware version 获取失败日志增加 errno。

### 应用、编译及控制流验证

1. 校验固定源码归档 SHA-256 与 Makefile 的 mirror hash 完全一致：
   `3a3844097e66021f21f0ec8508cb740ef6536a2243f74c47fd5a898edb26839f`。
2. 对全新解包源码按文件名顺序应用全部 16 个本地补丁，使用
   `patch --batch --fuzz=0 -p1`，全部成功；128、129 无偏移。
   135 等后续补丁存在正常行号偏移，没有 fuzz 或 reject。
   记录：`fixed-stack-application.json`。
3. 在 `alex@<internal-host>` 的独立目录
   `/home/alex/issue106-fix-20261125.tw8YDV` 编译，不替换服务器仓库源码。
   NPU on/off 两种配置的 `mt76.ko`、`mt76-connac-lib.ko`、`mt7996e.ko`
   均成功编译、通过 modpost 并链接；无未解析符号。
   modpost 保留三种模块已有的 `missing MODULE_DESCRIPTION()` 警告。
4. 首次使用服务器主构建树时，C 编译通过，但 modpost 因内核未启用
   `CONFIG_RELAY` 缺少 relay 符号而失败。最终验证使用服务器已有的
   `/home/alex/pon-sync-test/.../linux-6.18.60` 已准备内核（启用 RELAY），
   GCC 14.4.0；与主构建树的 mac80211/backport 头文件逐文件一致。
   这是外部模块隔离构建，未执行完整固件构建，产物不作为已验证可部署固件。
5. 从完整补丁应用后的源码提取原样 `mt7996_mac_reset_work()`，使用
   mock 硬件及锁/NAPI 状态断言运行 7 种场景：首次成功、两次超时后成功、
   第五次成功、五次均失败、初始 stop 失败、重试前 stop 失败、NPU 未启用。
   均通过，确认失败升级时未持锁、NAPI/worker 配平、未执行 L1 成功收尾。
   记录：`l1-recovery-harness.c`、`extracted-reset-work.inc`、
   `l1-recovery-harness.log`。此测试不模拟真实 DMA、固件或并发中断。
6. 新 `mt7996e.ko` 反汇编确认实际存在调用和返回值检查：
   完整复位 stop `0x193e4` → DMA reset `0x19598` → 固件初始化
   `0x196dc` → NPU init `0x196ec`；L1 init `0x19f24`、重试 stop
   `0x1a0d0`，失败在 `0x1a088` 解锁后跳回完整复位路径。
   NPU-off 模块不含 NPU init/stop 符号。
   记录：`fixed-reset-work-disassembly.log`。
7. `git diff --check` 通过；修改文件均为 UTF-8、LF，无 BOM。

NPU-on `mt7996e.ko` SHA-256：
`e542c980776379957003a942af4cc32461de6fe275204be0bd093beebc793491`。
NPU-off `mt7996e.ko` SHA-256：
`9e8cce247329c67cdec598c5024740e2923566daf65519444a80e396e2ae2157`。
对应日志和三个配套模块保存在诊断目录的 `build-npu-*.log`、
`sha256-npu-*.txt`、`built-npu-on/`、`built-npu-off/`。

剩余验证是维护窗口的实机完整复位和原始测速场景。首次挂死触发原因、
关闭 NPU 后的吞吐问题、TX-free 边界 WARNING 均未由此次修正证明解决。
