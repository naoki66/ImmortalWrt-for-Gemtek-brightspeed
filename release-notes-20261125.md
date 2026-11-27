## 本次更新

- 新增 honk 代理核心，替代默认 PassWall；保留 EasyTier / ZeroTier / OpenClash。
- 清理历史遗留的 PassWall 内核模块，以及 udpxy、vlmcsd、msd_lite 等未启用服务。
- Argon 主题适配上游 3.2.0，修复 ONU 菜单图标加载。
- MT76 应用 NPU 恢复补丁，提升 L1 失败处理等级。
- 构建系统：禁用已移除的 helloworld feed，发布前执行设备隔离与 tag 校验。

> **注意：本次为配置兼容代号 `1` 的首次启用，包含不兼容改动。** 所有用户升级时默认不保留配置：网络、Wi-Fi、管理员密码、插件设置都会恢复出厂默认，升级后需要重新配置路由器。请先备份（系统 → 备份/升级 → 生成备份）。

## 镜像文件

| 设备 | 文件 |
| --- | --- |
| Gemtek XR1710G | `immortalwrt-naoki66-20261125-ff49896c-airoha-an7581-gemtek_xr1710g-squashfs-sysupgrade.itb` |
| Gemtek XG2010G | `immortalwrt-naoki66-20261125-ff49896c-airoha-an7581-gemtek_xg2010g-ubi-squashfs-sysupgrade.itb` |
| Nokia XG-040G-MD | `immortalwrt-naoki66-20261125-ff49896c-airoha-an7581-nokia_xg-040g-md-ubi-squashfs-sysupgrade.itb` |
| Nokia XG-040G-TF | `immortalwrt-naoki66-20261125-ff49896c-airoha-an7581-nokia_xg-040g-tf-ubi-squashfs-sysupgrade.itb` |

## 升级说明

- 支持在线升级：LuCI → 系统 → 在线升级（或 OTA 入口），选择匹配当前设备的镜像后下载、校验并自动重启。
- 首次启用配置代号 `1`：OTA 页面会以红色提示「本次更新不能保留配置」，并默认不勾选保留配置。即使从较近版本升级，也请按不保留配置处理。
- 仍可在弹窗中手动勾选「强制保留当前配置」，但本次为不兼容变更，**不建议**，可能出现配置不兼容甚至无法启动。
- 通过 apk 额外安装的插件、`/opt`、`/usr/local` 以及外置存储中的配置**不会保留**，升级后需重新安装与设置。
- 升级过程约 3～5 分钟，请不要断电；设备重启后如未自动回到首页，请按下方「重置后的默认值」中的管理地址访问。

## 引导程序

- 1710 的引导：https://github.com/naoki66/Gemtek-brightspeed-chainloader/releases
- 其余机型引导：https://github.com/naoki66/uboot-an758x/releases

## 重置后的默认值

| 项目 | 默认值 |
| --- | --- |
| 管理地址 | XG2010G / XG-040G-MD / XG-040G-TF：`http://192.168.1.1`；XR1710G：`http://192.168.50.1` |
| 用户名 / 密码 | `root` / 首次登录后自行设置（固件不预设明文密码） |
| Wi-Fi | 默认未启用（需手动配置 SSID 与密码） |

## 已知问题

- 无。

## 校验

OTA: config-epoch=1
OTA: wipe-config

- 可使用 GitHub 自动生成的资产 digest 校验镜像 SHA256。

## 版本

`20261125-ff49896c`（构建日期 2026-11-25）

---

本项目永久开源，无任何付费交流群。
欢迎大家二次打包、继续优化，遇到问题欢迎反馈。
如果本固件对你有所帮助，可以请我喝杯咖啡，支持后续持续维护更新。

<img width="400" height="400" alt="c6ea388c976395326514814f80d512d5" src="https://github.com/user-attachments/assets/0ac90d58-ac73-4dc1-b926-276e539e5d0f" />
