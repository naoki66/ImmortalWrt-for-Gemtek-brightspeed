# XR1710G 纯 AP 固件

首版范围为 `1710.config` 使用的 `gemtek_xr1710g` 原厂 U-Boot + chainloader
布局。AP 与普通版使用相同 DTS、分区及 `SUPPORTED_DEVICES`，不新增硬件型号。
手动互刷仍走原有 sysupgrade 检查；不同引导布局不在互刷范围内。

参考项目：<https://github.com/nijigenCG/ImmortalWrt-for-Gemtek-brightspeed>，
2026-11-27 复查 HEAD 为 `354f48d588acf6d4a4fc1afcd66d351c075ca1bd`。
采用它保留二层硬件卸载、移除路由业务的思路。参考项目的射频功率、波束成形、
PCIe 分流及 IRQ 参数暂不作为默认值，需要在当前驱动和实际终端上单独做 A/B 测试。

## 功能与网络

- 保留 MT7996 三频 Wi-Fi 7、MLO、MT7996 专用 NPU 固件、bridger 及 BPF/flower/VLAN 卸载模块。
  DTS 使用 MT7996 专用镜像，移除未被该板引用的通用 NPU 固件。
- 使用 ImmortalWrt 默认的 LuCI/Bootstrap 主题，保留中文、SSH/SFTP、AC agent、风扇控制、系统概览、OTA，及
  iperf3、ethtool、tcpdump、iw 等诊断工具。
- 移除 DHCP/DNS 服务器、PPP/PPPoE、路由模式切换、UPnP、策略路由、DDNS、VPN、
  代理、IPTV 服务端及完整路由 LuCI 集合；保留 BusyBox `udhcpc`（IPv4）和
  `odhcp6c`（IPv6）**客户端**用于管理连接。
- `lan2 lan3 lan4 wan` 全部加入 `br-lan`，原 WAN 可用作上联或普通 LAN 口。
  管理 IPv4 通过上级 DHCP 获取地址、默认网关和 DNS，IPv6 使用 DHCPv6 客户端且不申请 PD。
  切入 AP 和后续 AP 升级都会启用管理接口自动启动、上游网关/DNS 和默认 DHCP 参数请求，
  清除残留静态地址与接口禁用标记，避免普通版保留配置阻断 DHCP 客户端。
  IPv4/IPv6 三层转发及 bridge netfilter 调用默认关闭。
- 首次切入 AP 应选择不保留配置，随后在上级 DHCP 租约表查找 `XR1710G`；
  无 DHCP 服务时用 OpenWrt failsafe 维护。接上级网络后再连接无线终端。
  不设置备用静态管理地址；需要固定管理地址时，在上级路由器绑定 DHCP 租约。
- AP 到 AP 保留配置升级会恢复 DHCP 管理地址，保留用户的 VLAN、桥端口和无线配置。
  手动从普通版保留配置切入 AP 时会执行一次桥接迁移；建议仍重置配置。
- 默认关闭并移除 DHCP/DNS/RA 服务端与 firewall4；迁移时停止、禁用残留服务，
  关闭所有已有 DHCP 接口段的 DHCPv4、DHCPv6、RA 和 NDP 服务。
  `udhcpc`、`odhcp6c` 客户端继续保留，BusyBox `udhcpd` 服务端显式关闭。
- VLAN 与 SSID 映射由 VLAN-aware bridge 和无线网络绑定完成，不依赖
  `kmod-nft-bridge` 或 `kmod-nf-conntrack-bridge`，两包从 AP 配置移除。
  AP 的 bridger/TC/PPE 二层加速不依赖 firewall4 的路由/NAT flow offload 开关。
  如需桥上的 nft ACL 或有状态连接过滤，需要重新引入相应模块。
  默认平面桥可从任意网口管理；配置管理 VLAN 后，只有允许该 VLAN 的端口可访问。

## 2026-11-27 参考仓库复查

参考提交 `354f48d588acf6d4a4fc1afcd66d351c075ca1bd` 的
[`1710-ap-only.config`](https://github.com/nijigenCG/ImmortalWrt-for-Gemtek-brightspeed/blob/354f48d588acf6d4a4fc1afcd66d351c075ca1bd/1710-ap-only.config)
仍启用了以下包。这只证明其配置选择，不能证明这些包是 AP/NPU 的技术依赖：

| 包 | 参考配置行 | 本地 AP 处理与依据 |
| --- | --- | --- |
| `firewall4` | 2676 | 移除；本地 AP 使用 bridger/TC 和 PPE 二层卸载，不使用路由/NAT flowtable。 |
| `kmod-nf-conntrack-bridge` | 3643 | 移除；VLAN 成员关系与 SSID 映射不需要桥上的连接跟踪。 |
| `kmod-nft-bridge` | 3675 | 移除；当前 AP 不配置 bridge family nft 过滤规则。 |
| `airoha-en7581-npu-firmware` | 2890 | 移除；本板 DTS 引用 MT7996 专用两份镜像，保留第 2889 行对应的专用包。 |

两个桥过滤模块也列在参考仓库
[`an7581.mk` 第 199–200 行](https://github.com/nijigenCG/ImmortalWrt-for-Gemtek-brightspeed/blob/354f48d588acf6d4a4fc1afcd66d351c075ca1bd/target/linux/airoha/image/an7581.mk#L199)
的 XR1710G 默认包中；通用 NPU 固件来自
[`an7581/target.mk`](https://github.com/nijigenCG/ImmortalWrt-for-Gemtek-brightspeed/blob/354f48d588acf6d4a4fc1afcd66d351c075ca1bd/target/linux/airoha/an7581/target.mk)
的子目标默认包。默认包来源不是必须保留的证明，本次未查到作者对 AP 中保留它们的专门说明。

额外设置的逐项处理：

| 设置 | 本地结论 |
| --- | --- |
| 无线热插拔后的 firewall reload | 共享 `99-ppe-reload` 在 AP 版直接退出；普通路由版沿用原行为。首次启动 firewall 默认脚本也跳过 AP。 |
| IPv6 转发 | AP 同时关闭 `default.forwarding` 与 `all.forwarding`，防止后创建的接口继承路由版默认值。 |
| 保留配置升级的无线参数 | AP 已初始化且无线配置存在时，共享 `03_wireless` 跳过默认值重写，保留信道、功率和波束成形选择。 |
| packet steering / MT7996 线程分核 | 本地脚本与参考版本相同，BusyBox taskset 已启用，现有 default-settings 会初始化 packet_steering=1。无需重复移植。 |
| 额外 IRQ 绑核 | 参考 rc.local 将 airoha_eth.4、mt76-npu.0/.1 分到 CPU1/2/3。本地暂不加入，需要观察各核负载并测试无线重载后的行为。 |
| 6 GHz HE/EHT beamformer 全关 | 参考项目针对特定终端的试验设置，本地保持现有默认值，需同位置、同终端对照。 |
| socket buffer / backlog | 参考板级文件将 rmem/wmem 上限设为 1 MiB，本地已有 4 MiB 上限；不直接覆盖。其默认缓冲、文件数及 backlog 调整也未作为本地必需项。 |
| rc.local 运行时写 NPU TX map | 本地已有板型约束的加载参数实现，不追加第二套运行时写入。 |

验证包括本地配置门禁、OpenWrt 容器迁移/升级回归，以及在实际 feeds/Kconfig 上
以临时配置运行依赖解析。解析后 NPU、MT7996 专用固件、bridger、DHCP 客户端仍启用，
firewall4、两个桥过滤模块及通用 NPU 固件均未被依赖重新选入。
共享脚本的 AP 分支同时检查 `gemtek,xr1710g` 板型和 AP 标记；隔离回归覆盖普通
1710、2010、040 等 9 个板型与 3 种固件标记，共 27 个组合。
普通 `1710.config`、`2010.config`、`040.config`、`040-tf.config` 经准备脚本后
保持字节一致，AP 门禁不作用于这些配置。
这不是新 AP 镜像的完整构建或实机 VLAN 隔离、吞吐验收。

## 构建

`1710-ap.config` 是包选择覆盖层，沿用 `1710.config` 的目标与内核配置，防止
两份完整配置长期漂移。必须使用准备脚本展开，不能直接复制这个覆盖层为 `.config`：

```sh
./scripts/feeds update -a
./scripts/feeds install -a
bash scripts/prepare-firmware-config.sh 1710-ap.config .config
make defconfig
bash scripts/set-build-version.sh .config
bash scripts/check-ap-profile.sh --config .config
make download -j4
make -j4
bash scripts/check-ap-profile.sh --config .config \
  --manifest bin/targets/airoha/an7581/immortalwrt-naoki66-*-ap-airoha-an7581-gemtek_xr1710g.manifest
```

GitHub Actions 的 `config_seed` 和 Windows 远程构建脚本均可选 `1710-ap.config`。
包依赖解析后及最终 manifest 均设有检查，防止元包或依赖重新引入路由组件。

## OTA 隔离规则

1. AP 包在只读固件中安装 `/usr/share/naoki66-firmware/variant`，值为 `ap`。
   OTA 只读 `/rom` 中的标记，保留配置或修改 UCI 不会改变固件身份。
   没有标记的旧固件按普通版处理；未知标记拒绝 OTA。
2. 普通版文件名沿用 `...-日期-commit-airoha-...`；AP 为
   `...-日期-commit-ap-airoha-...`。旧 OTA 正则无法匹配 AP 文件，防止旧客户端误选。
3. 新 OTA 必须同时匹配硬件 profile、分区布局和固件类型；没有对应 AP 发布时显示
   无可用固件，不回退到普通版。预发布仍由原有开关决定是否纳入。
4. 缓存复用检查运行版本、设备与类型，并重新检查资产名称。旧下载状态不能直接刷入。
5. 下载要求 SHA256；新发布只上传固件，使用 GitHub 资产 digest。
   客户端也兼容旧发布的 `sha256sums` 或 `sha256sums-1710-ap.config` 校验文件。
   刷写前再次计算实际文件 SHA256，读取 fwtool 内嵌 `firmware_variant`，并执行
   `sysupgrade -T`。普通旧镜像缺少类型字段时仅允许普通版 OTA。
6. 本地上传和手动 sysupgrade 不套用 OTA 类型限制，继续由已有硬件与布局检查控制；
   因此可以主动换版本。跨 AP/普通版时建议重置配置。

Release 仅上传 `.itb` 镜像，不上传 SHA256 校验附件。
manifest、config 和 buildinfo 留在构建产物中用于校验，不上传 Releases。
AP OTA 不依赖下载 manifest。普通版和 AP 可放在同一 Release；
现有普通版无需先更新 OTA 插件即可安全跳过 AP。

离线回归（需要 Docker 和应用 feed）：

```sh
python3 scripts/tests/test-ap-ota.py /path/to/<redacted-private-feed>
python3 scripts/tests/test-ap-config.py
docker run --rm --network=none -v "$PWD:/w:ro" \
  immortalwrt/rootfs:x86-generic-openwrt-24.10 sh /w/scripts/tests/test-ap-defaults.sh
docker run --rm --network=none -v "$PWD:/w:ro" \
  immortalwrt/rootfs:x86-generic-openwrt-24.10 sh /w/scripts/tests/test-ap-isolation.sh
```

应用仓库提交 `3339c3ae65b04ee31010c346478e86726c8369d8` 已修复后端
`epoch_value()` 和 `preserve_config_epoch()` 定义晚于调用者的问题，以及 SHA256
文本回退使用 JavaScript 数组方法的问题，应用包 release 为 4。
AP 补丁以该提交为基线，只补充固件类型隔离及刷写检查，应用包 release 从 4 增至 5。
该补丁通过构建时 feed hook 应用；修改源码不会直接更新已刷写设备上的 OTA 插件。

后续实机验收：冷启动获取管理地址、四网口桥接、无 DHCP/RA 服务冲突、三频及 MLO、
无线到有线双向吞吐与 PPE 命中、风扇/温度、断网重连、AP 保留配置升级，以及
AP/普通版手动切换后的重置配置启动。未完成这些测试前，不把参考仓库的吞吐数字
作为本固件性能结果。
