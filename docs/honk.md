# honk feed 与构建

`feeds.conf` 与 `feeds.conf.default` 用一个 `honk` feed 引入
[QiuSimons/luci-app-honk](https://github.com/QiuSimons/luci-app-honk)。仓库有两个包目录：

| 包目录 | 内容 | 处理方式 |
| --- | --- | --- |
| `luci-app-honk/` | LuCI 页面、rpcd ucode 服务、Doona 静态资源和翻译 | 直接由 feeds 扫描；依赖 `+honk` |
| `honk/` | honk-core 构建脚本、procd 服务和默认配置 | 同一个 feed 提供，核心需独立的宿主机工具链 |

不需要拆成两个 feed，也不需要 `--directory` 或 `--root`。这两个选项会限制扫描范围；普通 `src-git honk ...` 可以发现两个包。`luci-i18n-honk-zh-cn` 由 LuCI 的 `luci.mk` 根据 `po/zh_Hans/honk.po` 生成。

四个路由版种子配置（`1710.config`、`2010.config`、`040.config`、`040-tf.config`）启用 `honk`、`luci-app-honk`、`luci-i18n-honk-zh-cn`，使用已启用的 `CONFIG_KERNEL_DEBUG_INFO_BTF=y`，选择 `CONFIG_HONK_USE_KERNEL_BTF=y`，无需额外的 `vmlinux-btf` 包。所需的 `kmod-sched-core`、`kmod-sched-bpf`、`kmod-veth`、`kmod-nft-queue`、GeoIP/Geosite、`rpcd-mod-ucode` 和 `unzip` 一并选择。

PassWall 主包、中文翻译及 `luci-app-passwall_INCLUDE_*` 选项已取消默认选择。其他独立选中的代理工具保持各自配置。

## 保留配置升级

从本版本开始，路由版内置 `naoki66-proxy-preserve`，并通过 `CONFIG_APK_FULL=y` 提供本地 APK 打包工具。设置页集成在 `luci-app-naoki66-ota` 的「系统 → 在线升级 → 升级保留」标签中，只显示总开关、预填的额外路径文本框和通用恢复状态。软件快照在底层自动处理，用户可直接修改需要额外保留的文件或目录。

本版本继续预装 honk 和 OpenClash，让用户正常保留配置升级到此版本。用户下一次升级时，旧系统即可自动制作软件快照，之后的路由版可以取消代理软件预装，但必须继续内置保留组件及匹配新内核的相关模块和 BTF。没有保留入口的更早版本直接刷入精简版，无法补回未备份的软件。AP 版不启用本功能。

固件仓库保留 `/sbin/sysupgrade` 备份入口及二进制 tar 成员支持；软件快照、离线恢复和配置规则位于应用 feed 的核心包中，LuCI 设置页与状态 RPC 随 OTA 包安装。设置页会检查升级入口与打包工具是否就绪。只安装应用包不能给旧固件补齐 sysupgrade 入口；发布前应确认 feeds 已包含核心包及新版 OTA 包，生成配置和镜像清单均包含它们。

## 宿主机准备

上游 `honk/Makefile` 不使用 OpenWrt 的 `rust/host`，而是在编译包时调用 `build_honk_core.sh`。它从 `HONK_SRC_URL` 的 `HONK_SRC_VERSION` 编译静态链接的 musl ELF，目前支持 aarch64 和 x86_64。不要将 CI 发布的 APK/IPK 当作核心二进制使用。

以下命令适用于 Debian/Ubuntu AMD64 构建机。本地与远程构建机都需要准备，远程构建时应在运行构建任务的用户下安装 Rust。工具版本由 feed 中所锁定的 honk commit 解析，随上游更新，不在本仓库另写固定版本：

```bash
sudo apt-get update
sudo apt-get install -y clang llvm libbpf-dev cmake libclang-dev zstd \
  make perl file binutils git curl xz-utils pkg-config ca-certificates

curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | \
  sh -s -- -y --profile minimal --no-modify-path
. "$HOME/.cargo/env"

./scripts/feeds update honk
./scripts/feeds install -a -p honk
eval "$(bash feeds/honk/honk/honk_toolchain.sh)"

curl -fsSL --retry 3 -o /tmp/honk-bpf-linker.tar.zst \
  "https://github.com/aya-rs/bpf-linker/releases/download/v${BPF_LINKER_VERSION}/bpf-linker-x86_64-unknown-linux-musl.tar.zst"
echo "${BPF_LINKER_SHA256}  /tmp/honk-bpf-linker.tar.zst" | sha256sum -c -
sudo tar --zstd -xf /tmp/honk-bpf-linker.tar.zst -C /usr/local/bin

curl -fsSL --retry 3 -o /tmp/honk-zig.tar.xz \
  "https://ziglang.org/download/${ZIG_VERSION}/zig-x86_64-linux-${ZIG_VERSION}.tar.xz"
sudo tar -xJf /tmp/honk-zig.tar.xz -C /usr/local
sudo ln -sfn "/usr/local/zig-x86_64-linux-${ZIG_VERSION}/zig" /usr/local/bin/zig
```

## 编译入口

更新并安装 feeds、复制种子配置、执行 `make defconfig` 后运行：

```bash
bash scripts/prepare-honk-core.sh .config
make -j"$(nproc)" world
```

准备脚本检查宿主机工具并调用上游构建脚本；上游会检查 Zig 版本、安装 Rust target 和 eBPF nightly 工具链、构建 eBPF 对象及核心，并校验 ELF 与静态链接。初次构建及工具链更新需要联网下载 Rust 工具链、Cargo crates 和 honk 源码，这部分下载不经过 OpenWrt 的 `make download`。

核心输出到 `feeds/honk/honk/files/honk-core.bin`，随后 OpenWrt 包编译直接复用。准备脚本每次调用上游构建，避免上游仅记录目标架构的 `.stamp` 在同架构更新 feed 后复用旧核心；源码未变化时由 Cargo 复用缓存。未选中 `honk` 的配置直接跳过。

CI 在配置生成后按上游 pin 安装 Zig、校验并安装 bpf-linker，再准备核心；使用 runner 自带的 Rust/rustup。`scripts/remote-build-worker.sh` 在 `world` 构建前执行同一准备脚本；仅编译内核时不构建核心。

## 首次启动

预装软件包不等于启用透明代理。上游 `/etc/config/honk` 的 `enabled` 默认是 `0`，节点和订阅是示例占位符。先在 LuCI 中填写配置并确认 `br-lan`/WAN 接口，再启用服务。Doona 静态资源随 LuCI 包安装，控制面板按需启用。
