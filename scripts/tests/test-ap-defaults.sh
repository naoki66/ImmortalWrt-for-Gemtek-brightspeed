#!/bin/sh
# Run only inside a disposable OpenWrt container:
# docker run --rm --network=none -v "$PWD:/w:ro" \
#   immortalwrt/rootfs:x86-generic-openwrt-24.10 sh /w/scripts/tests/test-ap-defaults.sh
set -eu
mkdir -p /tmp/sysinfo /etc/config /var/lock /usr/share/naoki66-firmware
printf 'gemtek,xr1710g\n' > /tmp/sysinfo/board_name
printf 'ap\n' > /usr/share/naoki66-firmware/variant
# Keep service lifecycle checks inside this disposable fixture.
for service in dnsmasq odhcpd firewall miniupnpd; do
 cat > "/etc/init.d/$service" <<'EOF'
#!/bin/sh
printf '%s %s\n' "${0##*/}" "$1" >> /tmp/ap-service-actions
EOF
 chmod +x "/etc/init.d/$service"
done
sh /w/target/linux/airoha/an7581/base-files/etc/uci-defaults/18-xr1710g-firewall-defaults
ACTION=add DEVICE=phy0-ap0 sh /w/package/network/config/airoha-an7581-mt7996-board/files/etc/hotplug.d/net/99-ppe-reload
[ ! -e /tmp/ap-service-actions ]
[ ! -e /var/run/fw_reload.pending ]
cat > /etc/config/network <<'EOF'
config device 'dummy'
 option name 'dummy0'
config device 'bridge'
 option name 'br-lan'
 option type 'bridge'
 list ports 'lan2'
 list ports 'lan3'
 list ports 'lan4'
 option vlan_filtering '1'
config bridge-vlan 'old_vlan'
 option device 'br-lan'
 option vlan '10'
 list ports 'lan2:u*'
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
config dhcp 'guest'
 option interface 'guest'
 option ra 'server'
 option dhcpv6 'server'
 option ndp 'relay'
EOF
# Docker bind-mounts its own /etc/resolv.conf. Redirect that one filesystem
# operation so the production script can be exercised without changing it.
sed 's|/etc/resolv.conf|/tmp/ap-resolv.conf|g' \
 /w/package/network/config/naoki66-ap-defaults/files/99-naoki66-ap > /tmp/ap-defaults.sh
ap=/tmp/ap-defaults.sh
cat > /etc/config/luci <<'EOF'
config core 'main'
 option mediaurlbase '/luci-static/argon'
config internal 'themes'
 option Argon '/luci-static/argon'
EOF
sh "$ap"
[ "$(uci get luci.main.mediaurlbase)" = /luci-static/bootstrap ]
! uci -q get luci.themes.Argon
[ "$(uci get network.lan.proto)" = dhcp ]
[ "$(uci get network.lan.auto)" = 1 ]
[ "$(uci get network.lan.defaultroute)" = 1 ]
[ "$(uci get network.lan.peerdns)" = 1 ]
[ "$(uci get network.lan.defaultreqopts)" = 1 ]
! uci -q get network.lan.disabled
! uci -q get network.lan.gateway
! uci -q get network.lan.dns
[ "$(uci get network.bridge.ports)" = 'lan2 lan3 lan4 wan' ]
[ "$(uci get network.bridge.vlan_filtering)" = 0 ]
! uci -q get network.old_vlan
[ "$(uci get network.dummy.name)" = dummy0 ]
! uci -q get network.wan
! uci -q get network.wan6
! uci -q get network.lan.ipaddr
! uci -q get network.lan.ip6assign
[ "$(uci get network.lan6.proto)" = dhcpv6 ]
[ "$(uci get network.lan6.reqprefix)" = no ]
for section in lan wan guest; do
 [ "$(uci get dhcp.$section.ignore)" = 1 ]
 for option in ra dhcpv6 ndp; do
  [ "$(uci get dhcp.$section.$option)" = disabled ]
 done
done
for service in dnsmasq odhcpd firewall miniupnpd; do
 grep -qx "$service stop" /tmp/ap-service-actions
 grep -qx "$service disable" /tmp/ap-service-actions
done
[ "$(readlink /tmp/ap-resolv.conf)" = /tmp/resolv.conf.d/resolv.conf.auto ]
# AP -> AP restores upstream addressing while preserving configured VLANs.
uci set network.lan.proto=static
uci set network.lan.ipaddr=192.168.1.10
uci set network.lan.device=br-lan.20
uci set network.lan.defaultroute=0
uci set network.lan.peerdns=0
uci set network.bridge.vlan_filtering=1
uci del_list network.bridge.ports=wan
uci set network.ssid_vlan=bridge-vlan
uci set network.ssid_vlan.device=br-lan
uci set network.ssid_vlan.vlan=20
uci add_list network.ssid_vlan.ports=lan2:t
uci add_list network.ssid_vlan.ports=lan3:u*
uci commit network
touch /etc/config/wireless
uci set wireless.radio0=wifi-device
uci set wireless.radio0.channel=6
uci set wireless.radio0.txpower=16
uci set wireless.radio2=wifi-device
uci set wireless.radio2.eht_su_beamformer=0
uci commit wireless
wireless_before=$(uci export wireless)
sh /w/package/network/config/airoha-an7581-mt7996-board/files/etc/uci-defaults/03_wireless
[ "$(uci export wireless)" = "$wireless_before" ]
sh "$ap"
[ "$(uci get network.lan.proto)" = dhcp ]
! uci -q get network.lan.ipaddr
[ "$(uci get network.lan.defaultroute)" = 1 ]
[ "$(uci get network.lan.peerdns)" = 1 ]
[ "$(uci get network.lan.device)" = br-lan.20 ]
[ "$(uci get network.bridge.vlan_filtering)" = 1 ]
[ "$(uci get network.bridge.ports)" = 'lan2 lan3 lan4' ]
[ "$(uci get network.ssid_vlan.vlan)" = 20 ]
[ "$(uci get network.ssid_vlan.ports)" = 'lan2:t lan3:u*' ]
before=$(uci export network)
sh "$ap"
[ "$(uci export network)" = "$before" ]
# An adopted AP is owned by the controller. Its next firmware upgrade restores
# this uci-defaults script, but the controller's lan/lan6 addressing and bridge
# VLANs must survive: only the service policy is reasserted.
cat > /etc/config/ac <<'EOF'
config agent 'agent'
 option enabled '1'
 option ac_addr '10.10.30.5:8090'
EOF
uci set network.lan.proto=static
uci set network.lan.ipaddr=10.10.10.250
uci set network.lan.device=br-lan.1
uci set network.lan6='interface'
uci set network.lan6.device=br-lan.6
uci set network.lan6.proto=static
uci set network.lan6.ipaddr=10.10.60.250
uci commit network
before=$(uci export network)
sh "$ap"
[ "$(uci export network)" = "$before" ]
rm -f /etc/config/ac
echo 'AP defaults: migration, service policy, preserved VLANs/wireless and idempotence passed'
echo 'AC-managed AP keeps controller network across an upgrade'
