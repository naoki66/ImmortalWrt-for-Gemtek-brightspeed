#!/bin/sh
# Run only inside a disposable OpenWrt container:
# docker run --rm --network=none -v "$PWD:/w:ro" \
#   immortalwrt/rootfs:x86-generic-openwrt-24.10 sh /w/scripts/tests/test-ap-defaults.sh
set -eu
mkdir -p /tmp/sysinfo /etc/config /var/lock
printf 'gemtek,xr1710g\n' > /tmp/sysinfo/board_name
cat > /etc/config/network <<'EOF'
config device 'dummy'
 option name 'dummy0'
config device 'bridge'
 option name 'br-lan'
 option type 'bridge'
 list ports 'lan2'
 list ports 'lan3'
 list ports 'lan4'
config interface 'lan'
 option device 'br-lan'
 option proto 'static'
 option ipaddr '192.168.50.1'
 option netmask '255.255.255.0'
 option gateway '192.168.50.254'
 list dns '192.168.50.254'
 option auto '0'
 option disabled '1'
 option defaultroute '0'
 option peerdns '0'
 option defaultreqopts '0'
 option ip6assign '60'
config interface 'wan'
 option device 'wan'
 option proto 'pppoe'
config interface 'wan6'
 option device '@wan'
 option proto 'dhcpv6'
EOF
cat > /etc/config/dhcp <<'EOF'
config dhcp 'lan'
 option interface 'lan'
 option ra 'server'
 option dhcpv6 'server'
config dhcp 'wan'
 option interface 'wan'
EOF
# Docker bind-mounts its own /etc/resolv.conf. Redirect that one filesystem
# operation so the production script can be exercised without changing it.
sed 's|/etc/resolv.conf|/tmp/ap-resolv.conf|g' \
 /w/package/network/config/naoki66-ap-defaults/files/99-naoki66-ap > /tmp/ap-defaults.sh
ap=/tmp/ap-defaults.sh
sh "$ap"
[ "$(uci get network.lan.proto)" = dhcp ]
[ "$(uci get network.lan.auto)" = 1 ]
[ "$(uci get network.lan.defaultroute)" = 1 ]
[ "$(uci get network.lan.peerdns)" = 1 ]
[ "$(uci get network.lan.defaultreqopts)" = 1 ]
! uci -q get network.lan.disabled
! uci -q get network.lan.gateway
! uci -q get network.lan.dns
[ "$(uci get network.bridge.ports)" = 'lan2 lan3 lan4 wan' ]
[ "$(uci get network.dummy.name)" = dummy0 ]
! uci -q get network.wan
! uci -q get network.wan6
! uci -q get network.lan.ipaddr
! uci -q get network.lan.ip6assign
[ "$(uci get network.lan6.proto)" = dhcpv6 ]
[ "$(uci get network.lan6.reqprefix)" = no ]
[ "$(uci get dhcp.lan.ignore)" = 1 ]
[ "$(uci get dhcp.lan.ra)" = disabled ]
[ "$(readlink /tmp/ap-resolv.conf)" = /tmp/resolv.conf.d/resolv.conf.auto ]
# AP -> AP must preserve a user's static IP, VLANs and bridge port choices.
uci set network.lan.proto=static
uci set network.lan.ipaddr=192.168.1.10
uci set network.lan.defaultroute=0
uci set network.lan.peerdns=0
uci set network.bridge.vlan_filtering=1
uci del_list network.bridge.ports=wan
uci commit network
before=$(uci export network)
sh "$ap"
[ "$(uci export network)" = "$before" ]
echo 'AP defaults: migration and preserved configuration passed'
