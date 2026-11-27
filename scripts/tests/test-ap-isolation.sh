#!/bin/sh
# Run inside a disposable OpenWrt container, like test-ap-defaults.sh.
set -eu
mkdir -p /tmp/sysinfo /etc/config /var/run /tmp/ap-isolation-bin /tmp/ap-phy0 \
	/usr/share/naoki66-firmware
cat > /etc/init.d/firewall <<'EOF'
#!/bin/sh
printf '%s\n' "$1" >> /tmp/ap-firewall-actions
EOF
chmod +x /etc/init.d/firewall
for command in lock logger; do
	printf '#!/bin/sh\nexit 0\n' > "/tmp/ap-isolation-bin/$command"
	chmod +x "/tmp/ap-isolation-bin/$command"
done
export PATH="/tmp/ap-isolation-bin:$PATH"
# Keep hardware discovery and debounce delays outside the fixture; execute
# the production board/variant guards and configuration logic unchanged.
sed 's|/sys/class/ieee80211/phy0|/tmp/ap-phy0|g' \
	/w/package/network/config/airoha-an7581-mt7996-board/files/etc/uci-defaults/03_wireless \
	> /tmp/ap-wireless.sh
sed 's/sleep 2/:/' \
	/w/package/network/config/airoha-an7581-mt7996-board/files/etc/hotplug.d/net/99-ppe-reload \
	> /tmp/ap-hotplug.sh
firewall_defaults=/w/target/linux/airoha/an7581/base-files/etc/uci-defaults/18-xr1710g-firewall-defaults
ap_defaults=/w/package/network/config/naoki66-ap-defaults/files/99-naoki66-ap
cases=0
for board in gemtek,xr1710g gemtek,xr1710g-ubi \
	gemtek,xg2010g gemtek,xg2010g-ubi gemtek,xg2010g-2g gemtek,xg2010g-2g-ubi \
	nokia,xg-040g-md nokia,xg-040g-md-ubi nokia,xg-040g-tf-ubi; do
	printf '%s\n' "$board" > /tmp/sysinfo/board_name
	for variant in missing router ap; do
		if [ "$variant" = missing ]; then
			rm -f /usr/share/naoki66-firmware/variant
		else
			printf '%s\n' "$variant" > /usr/share/naoki66-firmware/variant
		fi
		cat > /etc/config/firewall <<'EOF'
config defaults
 option flow_offloading '0'
 option flow_offloading_hw '0'
EOF
		cat > /etc/config/network <<'EOF'
config interface 'lan'
 option proto 'static'
 option ipaddr '192.168.50.1'
 option naoki66_ap '1'
config interface 'wan'
 option proto 'dhcp'
EOF
		cat > /etc/config/wireless <<'EOF'
config wifi-device 'radio0'
 option channel '6'
 option txpower '16'
config wifi-device 'radio1'
 option channel '149'
config wifi-device 'radio2'
 option channel '69'
EOF
		rm -f /tmp/ap-firewall-actions /var/run/fw_reload.pending
		sh "$firewall_defaults"
		if [ "$board:$variant" = 'gemtek,xr1710g:ap' ]; then
			[ "$(uci get firewall.@defaults[0].flow_offloading)" = 0 ]
			[ ! -e /tmp/ap-firewall-actions ]
		else
			[ "$(uci get firewall.@defaults[0].flow_offloading)" = 1 ]
			[ "$(uci get firewall.@defaults[0].flow_offloading_hw)" = 1 ]
			[ "$(cat /tmp/ap-firewall-actions)" = "$(printf 'enable\nrestart')" ]
		fi
		rm -f /tmp/ap-firewall-actions
		ACTION=add DEVICE=phy0-ap0 sh -c '. "$1"; wait' sh /tmp/ap-hotplug.sh
		if [ "$board:$variant" = 'gemtek,xr1710g:ap' ]; then
			[ ! -e /tmp/ap-firewall-actions ]
			[ ! -e /var/run/fw_reload.pending ]
		else
			[ "$(cat /tmp/ap-firewall-actions)" = reload ]
		fi
		wireless_before=$(uci export wireless)
		sh /tmp/ap-wireless.sh
		case "$board:$variant" in
		gemtek,xr1710g:ap)
			[ "$(uci export wireless)" = "$wireless_before" ] ;;
		gemtek,xr1710g:*|gemtek,xr1710g-ubi:*)
			[ "$(uci get wireless.radio0.channel)" = auto ]
			[ "$(uci get wireless.radio1.channel)" = 36 ]
			[ "$(uci get wireless.radio2.channel)" = 37 ] ;;
		*) [ "$(uci export wireless)" = "$wireless_before" ] ;;
		esac
		if [ "$board" != 'gemtek,xr1710g' ]; then
			network_before=$(uci export network)
			! sh "$ap_defaults"
			[ "$(uci export network)" = "$network_before" ]
		fi
		cases=$((cases + 1))
	done
done
echo "AP isolation: $cases board/variant combinations passed"
