# 固件发布标准流程（SOP）

适用仓库：`ImmortalWrt-for-Pon`（私有，编译用）+ `ImmortalWrt-for-Gemtek-brightspeed`（公开，发布目标）。
配套技能：`.workbuddy/skills/immortalwrt-firmware-release/`（含脚本与规则速查）。

> **第一道门控：流程一开始必须先问用户本次 config-epoch 版本**。epoch 写入镜像 `/etc/naoki66-ota-config-epoch`，编译后无法只改说明补救。2026-11-27 因编译完成后才从 `1` 改到 `2`，五个镜像整套重编。
>
> **发布说明每次必须等用户确认**。写完说明后停下展示全文，得到明确「发布」指令才可执行发布。这是永久约定，不因上次确认过而豁免。

## 环境约定

| 项 | 值 |
|---|---|
| 编译机 | `alex@<internal-host>`，SSH 免密；gh 已认证 naoki66 |
| 源码树 | `~/ImmortalWrt-for-Pon`，分支 `main` |
| 编译顺序 | `040` → `040-tf` → `2010` → `1710` →（可选）`1710-ap` |
| AP 覆盖层 | `1710-ap.config` 是包选择覆盖层，须 `prepare-firmware-config.sh` + `make defconfig` 展开，不可直接 `cp` |
| 并发 | `make -j4 V=s`（禁止 j8，用户明确要求） |
| honk 核心 | feed 内 pin 过的预编译归档，`make download` 取回并校验；无需 rustup/zig/bpf-linker |
| **epoch 源文件** | `feeds/naoki66_app/luci-app-naoki66-ota/root/etc/naoki66-ota-config-epoch` |
| **epoch 锁定文件** | 编译机 `~/release-epoch.lock`，第 0 步写入，后续只读它 |
| **feed 基线快照** | `~/release-feed-snapshot.txt`，发布成功后自动写入，供下次统计 feed 变更 |
| **feed 变更日志** | `~/feed-changelog-YYYYMMDD.md`，写发布说明「软件包与 Feed 更新」用 |
| **epoch 补丁** | `patches/feeds/naoki66_app/NNN-ota-config-epoch-<N>.patch`，由 `apply-feed-patches.sh` 在每次 make 时自动应用 |
| 发布目标 | `naoki66/ImmortalWrt-for-Gemtek-brightspeed` |
| Tag | 纯日期 `YYYYMMDD`；正式 release（非 prerelease） |
| 资产 | 仅 `-squashfs-sysupgrade.itb`：默认 4 个，含 AP 时 5 个。SHA256 校验附件、manifest/config/buildinfo 只留在构建产物中，不上传 Releases |

## 流程

### 0. 先问 config-epoch（第一道门控，先于一切动作）

1. 向用户提问并得到明确答复：沿用当前 `N`（同代兼容）/ 递增 `N+1`（不兼容变更）/ 自定义。**禁止沿用上次值或从模板推断**。
2. 写入编译机锁文件，后续所有阶段只读它：
   ```bash
   ssh alex@<internal-host> 'echo <N> > ~/release-epoch.lock'
   ```
3. 第 1 步 feeds 同步后，在第 2 步预检里读取源文件实际值 `CUR` 并对齐；`CUR != N` 必须生成并应用补丁（详见技能 SKILL.md 阶段 2）。
4. 补丁需提交并推送，否则下次干净同步会退回旧值；是否推送由用户决定（推送 main 可能触发 CI）。

**三处一致**：feed 源文件 == 镜像内置 == 发布说明 `OTA: config-epoch=N`。任一不等立即停，禁止只改说明。

### 1. 同步源码与 feed

```bash
ssh alex@<internal-host> 'cd ~/ImmortalWrt-for-Pon && git pull --ff-only && \
  ./scripts/feeds update -a && ./scripts/feeds install -a'
```

记录 `git log --oneline -10` 与 feeds 最新提交，供第 4 步写「本次更新」。

**feed 变更必须单独采集**：`feeds/*` 是独立仓库，主仓库 git log 不包含它们。`scripts/sync-and-preflight.sh` 会在 feeds install 后调用 `scripts/collect-feed-changelog.sh`，生成 `~/feed-changelog-YYYYMMDD.md`：

```bash
ssh alex@<internal-host> 'cd ~/ImmortalWrt-for-Pon && \
  bash .workbuddy/skills/immortalwrt-firmware-release/scripts/collect-feed-changelog.sh'
```

基线优先取 `~/release-feed-snapshot.txt`（每次发布成功后由 `publish-release.sh` 写入各 feed HEAD），缺失时回退到最近一次 Release 日期或最近 7 天；可用 `--since YYYY-MM-DD` 手动指定。该产物是第 4 步「软件包与 Feed 更新」小节的唯一来源。

### 2. 预检（不可跳过）

- 无残留编译进程（有则用 `kill-build-tree.sh <PID>` 杀整树）
- `find {build_dir,staging_dir} -user root | wc -l` = 0
- 磁盘空闲 ≥ 40G
- 分支 = main，工作树干净
- 所需 config 与 `package/feeds` 就绪
- **epoch 对齐**：`cat feeds/naoki66_app/luci-app-naoki66-ota/root/etc/naoki66-ota-config-epoch` == `cat ~/release-epoch.lock`；不等则按第 0 步生成补丁并应用后再编译
- **libwebsockets staging 一致性**：由 `build-all-j4.sh` 的 `lws_staging_gate()` 在编译前强制重建 lws（删所有变体 build_dir / install 戳 / staging 的 `.a`、`.so`、头、插件）并删除 ttyd build_dir；四个 config 都必须显式 `CONFIG_PACKAGE_libwebsockets-full=y`。2026-11-28 混合变体曾导致固件内 ttyd 段错误（见常见坑 12）。

### 3. 编译（j4，遇错即停）

技能脚本不会自动同步到编译机，先上传再后台运行：

```bash
scp -r .workbuddy/skills/immortalwrt-firmware-release/scripts alex@<internal-host>:~/release-scripts/
ssh alex@<internal-host> 'nohup bash ~/release-scripts/build-all-j4.sh \
  > ~/build-4fw-j4.wrapper.log 2>&1 & echo $! > ~/build-4fw-j4.pid'
```

每轮：`cp config` → `make defconfig` → `set-build-version.sh .config` → `prepare-honk-core.sh .config`（仅校验 feed 布局）→ `make -j4 V=s`。任一步失败立即停止，先修复再从失败轮重跑。脚本启动时会校验 `~/release-epoch.lock` 与 feed epoch，不一致直接 BLOCK。

脚本启动后先执行 `lws_staging_gate()`，随后 `make -j4` 会重新执行 libwebsockets 的 `Build/InstallDev`，保证 `libwebsockets.a`、`libwebsockets.so.23`、`lws_config.h`、`libwebsockets-evlib_*.so` 全部来自 full 变体；每轮编译成功后再校验 staging `.a` 与 ttyd 产物都含 `role_ops_cgi`（openssl 变体为 0 次命中），不命中即判失败。**禁止绕过该门控直接 copy 旧的 staging 或单包编译产物进固件。**

判成功：每轮 `BUILD_RC=0`、`.itb` magic `d00dfeed`、镜像内置 `config-epoch` == 锁定值、lws full 变体校验通过。

### 4. 写发布说明 → 等用户确认（门控）

按 `.workbuddy/skills/immortalwrt-firmware-release/references/release-rules.md` 模板生成 `release-notes-YYYYMMDD.md`：

- 章节顺序：`本次更新`（首行）→ 镜像文件 → 升级说明 → 引导程序 → 重置后的默认值 → 已知问题 → `校验` → `版本`（后置）
- 两行 OTA 指令写在**「校验」章节内**、各独占一行：`OTA: config-epoch=<N>` + `OTA: wipe-config`（不写首行；后端逐行解析，位置不影响生效，但必须全篇各出现一次）。`<N>` **从 `~/release-epoch.lock` 读取，禁止手填**
- epoch 递增 → 用「不兼容变更 / 默认不保留配置」模板；epoch 沿用 → 用「同代兼容 / 默认保留配置」模板
- 本次更新条目来自第 1 步的 git log；**feed 更新必须并入 `~/feed-changelog-YYYYMMDD.md` 的「软件包与 Feed 更新」小节**，作为 `###` 子节附在「本次更新」下，不能只写「同步最新 feed」
- 镜像表、升级说明、重置默认值（管理地址只出现一次；Wi-Fi 默认值按设备区分）、引导链接、开源声明齐全
- 资产清单与实际一致：默认「4 个 itb」；含 AP 时「5 个 itb」；禁止上传 SHA256 校验附件、manifest/config/buildinfo

**生成后把说明全文展示给用户，停止，等待确认。** 用户说「需修改」→ 改完再次展示等待；说「发布」→ 进入第 5 步。

### 5. 发布

```bash
scp release-notes-YYYYMMDD.md alex@<internal-host>:~/
ssh alex@<internal-host> 'bash ~/publish-release.sh YYYYMMDD ~/release-notes-YYYYMMDD.md'
# epoch 省略时脚本自动读 ~/release-epoch.lock
# 含 AP：EXPECTED_ITBS=5；只上传镜像，校验使用 GitHub asset.digest
```

脚本内建校验：说明中 `OTA: config-epoch=<N>` 恰好一次、镜像内置 epoch == N、FIT magic、tag 空闲；发布后自动比对全部 asset digest 与本地 sha256sum，并把各 feed 当前 HEAD 写入 `~/release-feed-snapshot.txt`，作为下次 feed 变更统计的基线。

**若发布后用户要求改说明**：用 `gh release edit <tag> --repo <target> --notes-file <file>` 同步线上 Release，不能只改本地文件。

## 发布说明模板要点

完整模板见 `references/release-rules.md` 第 5 节。核心结构：

```
## 本次更新（首行）
## 镜像文件（按本次范围的机型表）
## 升级说明 / ## 引导程序 / ## 重置后的默认值
## 已知问题
## 校验
OTA: config-epoch=<N>      ← 独占一行，N 取自 ~/release-epoch.lock
OTA: wipe-config           ← 独占一行，旧客户端重置提醒
## 版本（后置）
---
开源声明 + 打赏图
```

epoch 规则：**每次流程开始由用户确认**，写入 `~/release-epoch.lock`；同代兼容不递增，不兼容变更才递增；过渡期两行 OTA 指令始终并存。历史 `1`（20261125）→ `2`（20261127），仅作记录、不作默认值。三处（feed 源 / 镜像内置 / 说明）必须一致。

## 常见坑（详见底层 skill 的 pitfalls.md）

1. root 戳文件导致 prereq 失败 → 删戳文件重建，永不用 sudo 跑 make。
2. cmake 安装瞬态 Permission denied → 确认属主后重跑。
3. 孤儿编译进程抢 build_dir → 递归杀整树，不只 kill wrapper。
4. 内核树 root 遗留 → 需 sudo 清理（唯一无法用 alex 绕过的场景）。
5. 补丁 hunk 失效 → 改上下文文字、保持 hunk 头行数标注。
6. BTF_MODULES syncconfig 非交互挂起 → 补 `# CONFIG_DEBUG_INFO_BTF_MODULES is not set`。
7. kmod kernel hash 冲突 → 清理陈旧 .ko 与旧 apk（保留 .itb）。
8. honk feed 仍是旧源布局（`feeds/honk` 里残留 QiuSimons 版 `build_honk_core.sh`）→ 删 `feeds/honk` 后重新 `feeds update`/`feeds install`；`prepare-honk-core.sh` 会直接报错并给出命令。新源核心是预编译归档，`make world` 若报 `zig not found`，说明 feed 没同步干净。
9. `--verify-tag` 失败 → tag 未预创建时去掉该参数，由 gh 自动建 tag。
10. **epoch 编译后才确定 → 整套重编**（2026-11-27 实际发生，五个镜像 + Release 说明返工）→ 根治：第 0 步先问、写 lock、编译前对齐 feed 源。
11. **feed 补丁残留导致 `feeds update` 失败**（「本地修改将被合并操作覆盖」）→ 备份 `git -C feeds/<feed> diff`，`git -C feeds/<feed> reset --hard origin/main`，重跑同步后由 `apply-feed-patches.sh` 重新应用补丁；切勿丢弃未备份的用户改动。
12. **staging 里 libwebsockets 混合变体 → 固件内 ttyd 段错误**（2026-11-28 实际发生，系统终端打不开）→ 用不带 lws 变体的 `.config` 做过单包编译后，openssl 变体的 `Build/InstallDev` 覆盖 staging，只手工还原 `.so.23` 与 `lws_config.h` 会漏掉 `libwebsockets.a`；ttyd 链接行同时链 `.a` 与 `.so`，本地 `lws_create_context` 优先，full 头编译的 `lws_context_creation_info`（1032 B）被按 openssl 布局（1024 B）读取 → 字段错位段错误。**lws 不重编就不会重新 InstallDev，混合态会静默进入固件**。根治：第 3 步的 `lws_staging_gate()` + 编译后 `role_ops_cgi` 校验；单包编译务必用选中 `libwebsockets-full=y` 的发布 config。
13. **跟随分支的 git 包复用旧源码缓存 → 编进旧二进制**（2026-11-29 实际发生，AP 一直提示 ac-agent 升级）→ `ac-agent`/`ac-controller` 用 `PKG_SOURCE_VERSION:=main`，而 `dl/<name>-<PKG_VERSION>.tar.zst` 在 `PKG_VERSION` 不变时会被原样复用：11/15 抓的 `ac-agent-0.3.0.tar.zst` 缺 `protocol_version`，11/25 与 11/29 两次编译都打入旧 agent，页面永远提示升级。根治：`build-all-j4.sh` 的 `moving_source_gate()` 在编译前删除移动引用包的 `dl` 缓存、build_dir 与旧 apk；同时建议协议变更时 bump `PKG_VERSION`，否则新旧二进制都自报 0.3.0。

## 日志噪音（不要据此判失败）

`ERROR: module 'x' is missing`、`abort-due-to-no-makefile`、`help2man is needed`、`cannot run C compiled programs`、`malformed host...`、`warning: -j1 forced in submake`、`Kernel config unchanged...`、honk 的 `unused dependency anyhow` / `linker stderr library directory FileNotFound` 均为正常输出。

**判成功只认**：`BUILD_RC=0` + FIT magic `d00dfeed` + 发布 asset digest 与本地 sha256sum 一致。
