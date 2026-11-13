# 路由器本机 PPPoE 拨号：验证 PPE 硬件转发

从 LAN 客户端分别跑一条持续十几秒的 IPv4 和 IPv6 TCP 下载，确认客户端的两条连接都经这台路由器转发。访问路由器管理页、在路由器本机发起下载或用 ping，都不能验证 LAN → WAN 的 TCP/UDP flow offload。

在下载期间通过 SSH 连到路由器，间隔几秒各读取一次：

```sh
nft list flowtable inet fw4 ft
cat /proc/net/pppoe
cat /sys/kernel/debug/ppe/summary
cat /sys/kernel/debug/ppe/bind
```

- flowtable 应有 `flags offload`；`bind` 中按测试连接的五元组找正反两条 `BND`。IPv4 做 masquerade 时，`orig` / `new` 应显示上行 SNAT 和下行反向改写。
- `flow_stats: hardware` 时，两次快照中同一条目的 `packets` / `bytes` 应增长。仅有 conntrack 的 `[HW_OFFLOAD]` 不能证明 PPE 已命中；`summary` 中 `total` 也包括未绑定项。
- 新版调试输出的 `pppoe_sid` 是出方向 PPPoE 会话号（十六进制），可与 `/proc/net/pppoe` 核对。PPPoE 终结后往 LAN 发出的反向条目无需携带它。PON 上行的 `etype` 槽可能存的是 GEM 元数据，不能据此判断有没有 PPPoE。

2026-11-13 在 Nokia XG-040G-TF (UBI)、Linux 6.18.60、VLAN 1221 的 PPPoE 链路上实测：IPv4 和 IPv6 各有两条对应下载的 `BND`，每条的硬件计数都在增长。IPv4 两个方向的包计数分别从 484 增到 835、从 1007 增到 1694。这次实测使用的是添加 `pppoe_sid` 输出之前的固件。

## BND 条目少或出现晚

`cat /sys/kernel/debug/ppe/bind_rate` 会打印每个 PPE 的 L2B 和 L3 绑定门槛。真机两项都是 30，与厂商 SDK 默认值一致。这里的 rate 是触发绑定的包速率门槛，不是每秒最多允许建多少条 `BND`。上行、下行分别学习，下载时 ACK 方向也可能晚于数据方向绑定。短连接、低包速流量和空闲时的单次快照都容易看不到 `BND`。

保持默认门槛，用约一秒间隔采样一条新的 IPv4 HTTPS 下载：某次快照已经有 `[HW_OFFLOAD]`，但两方向都未绑定；约 1.06 秒后的下一次快照已有双向 `BND`。另一次采样先看到下行绑定，下一次才看到上行绑定。

若要评估低包速流量，且两个 PPE 当前都是 `l2b=30 l3=30`，可临时用 `echo '30 10' > /sys/kernel/debug/ppe/bind_rate` 只降低 L3 门槛，再用新的连接与默认值做对照。测完用 `echo '30 30' > /sys/kernel/debug/ppe/bind_rate` 恢复；写入会同时作用于两个 PPE，且不会持久保存。用同一条流的包计数和绑定时间判断效果，避免单凭表项变多就降低默认门槛。
