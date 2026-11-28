# honk feed 与构建

`feeds.conf` 与 `feeds.conf.default` 用一个 `honk` feed 引入
[kenzok8/openwrt-honk](https://github.com/kenzok8/openwrt-honk)。仓库有两个包目录：

| 包目录 | 内容 | 处理方式 |
| --- | --- | --- |
| `luci-app-honk/` | LuCI 页面、rpcd 服务、Doona 静态资源；zh-cn 翻译编译进主包 | 直接由 feeds 扫描；依赖 `+honk` |
| `honk/` | honk-core 二进制、procd 服务、默认 UCI 与 DAE 配置 | 核心使用 pin 过的预编译归档，不参与交叉编译 |

不需要拆成两个 feed，也不需要 `--directory` 或 `--root`。这两个选项会限制扫描范围；普通 `src-git honk ...` 可以发现两个包。该仓库不发布独立的 `luci-i18n-honk-zh-cn`：`po/zh-cn/honk.po` 由 `po2lmo` 编译成 `honk.zh-cn.lmo`，随 `luci-app-honk` 一起安装，因此种子配置不再选择 `luci-i18n-honk-zh-cn`。

## 核心来源

`honk/Makefile` 用 `PKG_SOURCE` 下载上游 CI 发布的 `honk-core-<CORE_COMMIT>-<arch>.tar.gz`，用 `PKG_HASH` 校验后只解包、不编译。`CORE_COMMIT`、`HONK_SOURCE_TAG` 与散列都写在 Makefile 里，随 feed 提交固定，构建时不需要额外参数。

- 覆盖的 `ARCH_PACKAGES` 为 `x86_64`、`aarch64*` 与 `arm_*`。四个路由版种子都是 `aarch64_cortex-a53`，命中 aarch64 资产。
- 归档由 `make download` 取到 `dl/`，与其他包走同一条下载路径，不经过宿主机工具链。
- 早前的 `QiuSimons/luci-app-honk` 在编译机本地用 Rust、Zig 和 `bpf-linker` 现场构建核心；换源后这套工具链不再需要，`scripts/prepare-honk-core.sh` 改为只校验 feed 布局。

## 配置与依赖

四个路由版种子配置（`1710.config`、`2010.config`、`040.config`、`040-tf.config`）启用 `honk` 与 `luci-app-honk`。上游包不再提供 `HONK_USE_KERNEL_BTF`、`HONK_USE_VMLINUX_BTF` 编译选项，BTF 在运行时解析；种子保留 `CONFIG_KERNEL_DEBUG_INFO_BTF=y`，`/sys/kernel/btf/vmlinux` 因此存在，无需额外的 `vmlinux-btf` 包。

`honk` 的依赖由包声明：`kmod-sched-core`、`kmod-sched-bpf`、`kmod-veth`、`kmod-nft-queue`、`ip-full`、`ca-bundle`、`jsonfilter`、`jshn`、`usign`、`sqlite3-cli`、`coreutils-stat`、`v2ray-geoip` 与 `v2ray-geosite`。种子额外显式选择 `sqlite3-cli` 与 `coreutils-stat`，其余保持原有选择。

PassWall 主包、中文翻译及 `luci-app-passwall_INCLUDE_*` 选项已取消默认选择。其他独立选中的代理工具保持各自配置。

## 保留配置升级

从本版本开始，路由版内置 `naoki66-proxy-preserve`，并通过 `CONFIG_APK_FULL=y` 提供本地 APK 打包工具。设置页集成在 `luci-app-naoki66-ota` 的「系统 → 在线升级 → 升级保留」标签中，只显示总开关、预填的额外路径文本框和通用恢复状态。软件快照在底层自动处理，用户可直接修改需要额外保留的文件或目录。

本版本继续预装 honk 和 OpenClash，让用户正常保留配置升级到此版本。用户下一次升级时，旧系统即可自动制作软件快照，之后的路由版可以取消代理软件预装，但必须继续内置保留组件及匹配新内核的相关模块和 BTF。没有保留入口的更早版本直接刷入精简版，无法补回未备份的软件。AP 版不启用本功能。

固件仓库保留 `/sbin/sysupgrade` 备份入口及二进制 tar 成员支持；软件快照、离线恢复和配置规则位于应用 feed 的核心包中，LuCI 设置页与状态 RPC 随 OTA 包安装。设置页会检查升级入口与打包工具是否就绪。只安装应用包不能给旧固件补齐 sysupgrade 入口；发布前应确认 feeds 已包含核心包及新版 OTA 包，生成配置和镜像清单均包含它们。

## 编译入口

更新并安装 feeds、复制种子配置、执行 `make defconfig` 后运行：

```bash
bash scripts/prepare-honk-core.sh .config
make -j"$(nproc)" world
```

准备脚本只在选中 `honk` 时工作，检查两件事：`feeds/honk/honk/Makefile` 是否存在，以及是否残留旧源的 `build_honk_core.sh`。缺 feed 会提示重新同步；仍是旧源布局会要求删除 `feeds/honk` 后重新 `feeds update`/`feeds install`。核心归档在 `make download` 阶段下载，`make world` 直接复用。

## 首次启动

预装软件包不等于启用透明代理。`/etc/config/honk` 的 `enabled` 默认是 `0`，默认节点与订阅是示例占位符。首次在 LuCI「服务 → Honk」完成引导：填写节点或订阅、确认 LAN 与监听端口，运行系统检查后再启用服务。引导完成后主配置由 `/etc/honk/config.dae` 维护，概览页的 LAN、端口和 Clash API 选项只用于首次初始化。Doona 静态资源随 LuCI 包安装到 `/usr/share/doona`，在服务就绪后从管理页进入。
