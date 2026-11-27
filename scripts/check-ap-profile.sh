#!/usr/bin/env bash
# Check the resolved configuration and final package manifest, not just a seed.
set -euo pipefail
config=''
manifest=''
while (( $# )); do
	case "$1" in
		--config) config="$2"; shift 2 ;;
		--manifest) manifest="$2"; shift 2 ;;
		*) echo "usage: $0 --config <file> [--manifest <file>]" >&2; exit 2 ;;
	esac
done
[[ -f "$config" ]] || exit 2
grep -Fqx 'CONFIG_PACKAGE_naoki66-ap-defaults=y' "$config" || exit 0
grep -Fqx 'CONFIG_TARGET_airoha_an7581_DEVICE_gemtek_xr1710g=y' "$config"
grep -Fqx 'CONFIG_EXTRA_IMAGE_NAME="ap"' "$config"
grep -Fqx 'CONFIG_APK_FULL=y' "$config" || {
	echo 'AP config missing APK creation tools required by OTA preservation' >&2; exit 1;
}
# BusyBox is selected as a package, but its DHCP client can be disabled alone.
busybox_symbols=DEFAULT
if grep -Fqx 'CONFIG_BUSYBOX_CUSTOM=y' "$config"; then
	busybox_symbols=CONFIG
fi
grep -Fqx "CONFIG_BUSYBOX_${busybox_symbols}_UDHCPC=y" "$config" || {
	echo 'AP config missing BusyBox IPv4 DHCP client (udhcpc)' >&2; exit 1;
}
if grep -Fqx "CONFIG_BUSYBOX_${busybox_symbols}_UDHCPD=y" "$config"; then
	echo 'AP config contains BusyBox DHCP server (udhcpd)' >&2; exit 1
fi
# Shared low-level netfilter modules can be pulled in by diagnostic packages.
# Exclude routing services and bridge firewall modules, not all NF plumbing.
forbidden='(dnsmasq[^ ]*|odhcpd[^ ]*|ppp[^ ]*|firewall|firewall4|nftables[^ ]*|iptables[^ ]*|ebtables[^ ]*|luci|luci-light|luci-app-(firewall|naoki66-netmode|naoki66-iptvserver|pbr|upnp|ddns|easytier|zerotier|honk|wechatpush)|luci-proto-ppp|kmod-(ppp[^ ]*|mppe|nft-bridge|nf-conntrack-bridge|slhc|nft-fullcone|nft-nat|nf-nathelper[^ ]*|wireguard|tun)|ruby[^ ]*|libruby|pbr|miniupnpd[^ ]*|ddns-scripts[^ ]*|smartdns[^ ]*|zerotier|wireguard-tools|3proxy|rtp2httpd|honk|easytier[^ ]*)'
if grep -En "^CONFIG_PACKAGE_${forbidden}=(y|m)$" "$config"; then
	echo 'AP config contains router services' >&2
	exit 1
fi
forbidden="($forbidden|luci-theme-(argon[^ ]*|naoki66))"
if grep -En "^CONFIG_PACKAGE_luci-theme-(argon[^ ]*|naoki66)=(y|m)$" "$config"; then
	echo 'AP config must use the default Bootstrap theme' >&2; exit 1
fi
required=(base-files busybox netifd procd uci ubox naoki66-ap-defaults bridger kmod-sched-bpf kmod-sched-flower kmod-sched-act-vlan kmod-mt7996e airoha-en7581-mt7996-npu-firmware luci-theme-bootstrap luci-app-mlo luci-app-naoki66-fancontrol luci-app-naoki66-ota naoki66-proxy-preserve apk-openssl coreutils-stat ac-agent odhcp6c fwtool)
for package in "${required[@]}"; do
	grep -Fqx "CONFIG_PACKAGE_$package=y" "$config" || {
		echo "AP config missing $package" >&2; exit 1;
	}
done
if [[ -n "$manifest" ]]; then
	[[ -s "$manifest" ]]
	if grep -En "^${forbidden}([[:space:]]|$)" "$manifest"; then
		echo 'AP manifest contains router services' >&2; exit 1
	fi
	for package in "${required[@]}"; do
		grep -Eq "^${package}([[:space:]]|$)" "$manifest" || {
			echo "AP manifest missing $package" >&2; exit 1;
		}
	done
fi
echo 'XR1710G AP profile check passed'
