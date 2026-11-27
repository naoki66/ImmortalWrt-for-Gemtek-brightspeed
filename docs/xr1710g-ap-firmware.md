# XR1710G 纯 AP 固件

首版范围为 `1710.config` 使用的 `gemtek_xr1710g` 原厂 U-Boot + chainloader
布局。AP 与普通版使用相同 DTS、分区及 `SUPPORTED_DEVICES`，不新增硬件型号。
手动互刷仍走原有 sysupgrade 检查；不同引导布局不在互刷范围内。

参考项目：<https://github.com/nijigenCG/ImmortalWrt-for-Gemtek-brightspeed>，
检查时 HEAD 为 `f6c9154a5c01c64e1a760df30574fa0e395a0648`。
采用它保留二层硬件卸载、移除路由业务的思路。参考项目的射频功率、波束成形、
PCIe 分流及 IRQ 参数暂不作为默认值，需要在当前驱动和实际终端上单独做 A/B 测试。

## 功能与网络

- 保留 MT7996 三频 Wi-Fi 7、MLO、PPE/NPU 固件、bridger 及 BPF/flower/VLAN 卸载模块。
- 保留 LuCI/Argon、中文、SSH/SFTP、AC agent、风扇控制、系统概览、OTA，及
  iperf3、ethtool、tcpdump、iw 等诊断工具。
- 移除 DHCP/DNS 服务器、PPP/PPPoE、路由模式切换、UPnP、策略路由、DDNS、VPN、
  代理、IPTV 服务端及完整路由 LuCI 集合；保留 BusyBox `udhcpc`（IPv4）和
  `odhcp6c`（IPv6）**客户端**用于管理连接。
- `lan2 lan3 lan4 wan` 全部加入 `br-lan`，原 WAN 可用作上联或普通 LAN 口。
  管理 IPv4 通过上级 DHCP 获取地址、默认网关和 DNS，IPv6 使用 DHCPv6 客户端且不申请 PD。
  首次切入 AP 会启用管理接口自动启动、上游网关/DNS 和默认 DHCP 参数请求，
  清除残留静态地址与接口禁用标记，避免普通版保留配置阻断 DHCP 客户端。
  IPv4/IPv6 三层转发及 bridge netfilter 调用默认关闭。
- 首次切入 AP 应选择不保留配置，随后在上级 DHCP 租约表查找 `XR1710G`；
  无 DHCP 服务时用 OpenWrt failsafe 维护。接上级网络后再连接无线终端。
  需要固定管理地址时可在 LuCI 配置静态地址、网关和 DNS。
- AP 到 AP 保留配置升级不会重写用户的地址、VLAN 和无线配置。
  手动从普通版保留配置切入 AP 时会执行一次桥接迁移；建议仍重置配置。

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
5. 下载要求发布 SHA256；AP 使用 `sha256sums-1710-ap.config`。
   刷写前再次计算实际文件 SHA256，读取 fwtool 内嵌 `firmware_variant`，并执行
   `sysupgrade -T`。普通旧镜像缺少类型字段时仅允许普通版 OTA。
6. 本地上传和手动 sysupgrade 不套用 OTA 类型限制，继续由已有硬件与布局检查控制；
   因此可以主动换版本。跨 AP/普通版时建议重置配置。

发布时 AP 镜像与对应 manifest/checksums 必须成套上传。普通版和 AP 可放在同一
Release；资产名称与校验文件不同。现有普通版无需先更新 OTA 插件即可安全跳过 AP。

离线回归（需要 Docker 和应用 feed）：

```sh
python3 scripts/tests/test-ap-ota.py /path/to/<redacted-private-feed>
python3 scripts/tests/test-ap-config.py
docker run --rm --network=none -v "$PWD:/w:ro" \
  immortalwrt/rootfs:x86-generic-openwrt-24.10 sh /w/scripts/tests/test-ap-defaults.sh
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
