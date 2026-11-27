# 四固件发布标准流程（SOP）

适用仓库：`ImmortalWrt-for-Pon`（私有，编译用）+ `ImmortalWrt-for-Gemtek-brightspeed`（公开，发布目标）。
配套技能：`.workbuddy/skills/immortalwrt-firmware-release/`（含脚本与规则速查）。

> **发布说明每次必须等用户确认**。写完说明后停下展示全文，得到明确「发布」指令才可执行发布。这是永久约定，不因上次确认过而豁免。

## 环境约定

| 项 | 值 |
|---|---|
| 编译机 | `alex@<internal-host>`，SSH 免密；gh 已认证 naoki66 |
| 源码树 | `~/ImmortalWrt-for-Pon`，分支 `main` |
| 编译顺序 | `040` → `040-tf` → `2010` → `1710` |
| 并发 | `make -j4 V=s`（禁止 j8，用户明确要求） |
| honk 工具链 | rustup/zig/bpf-linker 装在 `~/.cargo/bin`、`~/.local`，无需 sudo |
| 发布目标 | `naoki66/ImmortalWrt-for-Gemtek-brightspeed` |
| Tag | 纯日期 `YYYYMMDD`；正式 release（非 prerelease） |
| 资产 | 仅 4 个 `-squashfs-sysupgrade.itb` |

## 流程

### 1. 同步源码与 feed

```bash
ssh alex@<internal-host> 'cd ~/ImmortalWrt-for-Pon && git pull --ff-only && \
  ./scripts/feeds update -a && ./scripts/feeds install -a'
```

记录 `git log --oneline -10` 与 feeds 最新提交，供第 4 步写「本次更新」。

### 2. 预检（不可跳过）

- 无残留编译进程（有则用 `kill-build-tree.sh <PID>` 杀整树）
- `find {build_dir,staging_dir} -user root | wc -l` = 0
- 磁盘空闲 ≥ 40G
- 分支 = main，工作树干净
- 4 个 config 与 `package/feeds` 就绪

### 3. 编译（j4，遇错即停）

```bash
ssh alex@<internal-host> 'nohup bash ~/.workbuddy-skills/immortalwrt-firmware-release/scripts/build-all-j4.sh \
  > ~/build-4fw-j4.wrapper.log 2>&1 & echo $! > ~/build-4fw-j4.pid'
```

每轮：`cp config` → `set-build-version.sh .config` → `prepare-honk-core.sh .config` → `make -j4 V=s`。任一步失败立即停止，先修复再从失败轮重跑。

判成功：每轮 `BUILD_RC=0`、`.itb` magic `d00dfeed`。

### 4. 写发布说明 → 等用户确认（门控）

按 `.workbuddy/skills/immortalwrt-firmware-release/references/release-rules.md` 模板生成 `release-notes-YYYYMMDD.md`：

- 章节顺序：`本次更新`（首行）→ 镜像文件 → 升级说明 → 引导程序 → 重置后的默认值 → 已知问题 → `校验` → `版本`（后置）
- 两行 OTA 指令写在**「校验」章节内**、各独占一行：`OTA: config-epoch=1` + `OTA: wipe-config`（不写首行；后端逐行解析，位置不影响生效，但必须全篇各出现一次）
- 本次更新条目来自第 1 步的 git log
- 四设备镜像表、升级说明、重置默认值、引导链接、开源声明齐全
- 资产仅 4 itb，不要写「随附 sha256sums」

**生成后把说明全文展示给用户，停止，等待确认。** 用户说「需修改」→ 改完再次展示等待；说「发布」→ 进入第 5 步。

### 5. 发布

```bash
scp release-notes-YYYYMMDD.md alex@<internal-host>:~/
ssh alex@<internal-host> 'bash ~/publish-release.sh YYYYMMDD ~/release-notes-YYYYMMDD.md'
```

发布后验证：4 个 asset 名称/大小/digest 与本地 sha256sum 一致；说明「校验」章节内 OTA 指令完整；正式 release。

## 发布说明模板要点

完整模板见 `references/release-rules.md` 第 5 节。核心结构：

```
## 本次更新（首行）
## 镜像文件（四设备表）
## 升级说明 / ## 引导程序 / ## 重置后的默认值
## 已知问题
## 校验
OTA: config-epoch=1        ← 独占一行，新客户端兼容代号（写在校验章节内）
OTA: wipe-config           ← 独占一行，旧客户端重置提醒
## 版本（后置）
---
开源声明 + 打赏图
```

epoch 规则：起点 `1`；同代兼容发布不递增；不兼容变更才递增；过渡期两行 OTA 指令始终并存。

## 常见坑（详见底层 skill 的 pitfalls.md）

1. root 戳文件导致 prereq 失败 → 删戳文件重建，永不用 sudo 跑 make。
2. cmake 安装瞬态 Permission denied → 确认属主后重跑。
3. 孤儿编译进程抢 build_dir → 递归杀整树，不只 kill wrapper。
4. 内核树 root 遗留 → 需 sudo 清理（唯一无法用 alex 绕过的场景）。
5. 补丁 hunk 失效 → 改上下文文字、保持 hunk 头行数标注。
6. BTF_MODULES syncconfig 非交互挂起 → 补 `# CONFIG_DEBUG_INFO_BTF_MODULES is not set`。
7. kmod kernel hash 冲突 → 清理陈旧 .ko 与旧 apk（保留 .itb）。
8. honk 核心缺 zig/cargo/rustup/bpf-linker → 用户级安装 + `prepare-honk-core.sh`，漏跑会在 `make world` 报 `zig not found`。
9. `--verify-tag` 失败 → tag 未预创建时去掉该参数，由 gh 自动建 tag。

## 日志噪音（不要据此判失败）

`ERROR: module 'x' is missing`、`abort-due-to-no-makefile`、`help2man is needed`、`cannot run C compiled programs`、`malformed host...`、`warning: -j1 forced in submake`、`Kernel config unchanged...`、honk 的 `unused dependency anyhow` / `linker stderr library directory FileNotFound` 均为正常输出。

**判成功只认**：`BUILD_RC=0` + FIT magic `d00dfeed` + 发布 asset digest 与本地 sha256sum 一致。
