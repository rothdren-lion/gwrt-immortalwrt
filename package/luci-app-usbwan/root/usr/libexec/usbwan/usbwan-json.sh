#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# JSON report builders for luci-app-usbwan (POSIX/BusyBox sh).
# Every dynamic string is escaped through uw_json_str(); no secrets are read
# into reports, and backup contents are never printed.

uw_json_present_bool() {
	[ -d "/sys/class/net/$1" ] && printf 'true' || printf 'false'
}

uw_meminfo_value() {
	awk -v k="$1" '$1 == k":" { print $2; exit }' /proc/meminfo 2>/dev/null
}

uw_df_field() {
	# $1 = path, $2 = field number (total=1 used=2 avail=3 percent=4)
	df -Pk "$1" 2>/dev/null | awk -v n="$2" 'NR == 2 { print $n; exit }'
}

uw_json_usb_interfaces() {
	printf '['
	_first=1
	for _d in /sys/class/net/*; do
		[ -d "$_d" ] || continue
		_n=${_d##*/}
		[ "$_n" = "lo" ] && continue
		uw_interface_is_usb "$_n" || continue
		_drv=$(uw_interface_driver "$_n")
		_link=$(readlink -f "$_d/device" 2>/dev/null)
		_is_usb=0
		case "$_link" in */usb*) _is_usb=1 ;; esac
		uw_driver_is_usbnet "$_drv" && _is_usb=1
		_carrier_raw=$(uw_interface_carrier_raw "$_n")
		if [ "$_carrier_raw" = "1" ]; then _carrier=true; elif [ "$_carrier_raw" = "0" ]; then _carrier=false; else _carrier=null; fi
		_oper=$(uw_interface_read "$_n" operstate | tr -d ' \r\n')
		_mac=$(uw_interface_read "$_n" address | tr -d ' \r\n')
		_speed=$(uw_interface_read "$_n" speed | tr -d ' \r\n')
		[ "$_first" = 1 ] || printf ','
		_first=0
		printf '{"name":%s,"usb":%s,"driver":%s,"carrier":%s,"carrier_raw":%s,"operstate":%s,"mac":%s,"speed":%s}' \
			"$(uw_json_str "$_n")" "$(uw_bool "$_is_usb")" "$(uw_json_str "$_drv")" \
			"$_carrier" "$(uw_json_str "$_carrier_raw")" "$(uw_json_str "$_oper")" \
			"$(uw_json_str "$_mac")" "$(uw_json_str "$_speed")"
	done
	printf ']'
}

uw_json_usb_devices() {
	printf '['
	_first=1
	for _d in /sys/bus/usb/devices/*; do
		[ -d "$_d" ] || continue
		_n=${_d##*/}
		case "$_n" in *:*) continue ;; esac
		[ -r "$_d/idVendor" ] || continue
		_vid=$(uw_read "$_d/idVendor" | tr -d ' \r\n')
		_pid=$(uw_read "$_d/idProduct" | tr -d ' \r\n')
		_prod=$(uw_read "$_d/product" | tr -d '\r\n')
		_bus=$(uw_read "$_d/busnum" | tr -d ' \r\n')
		_dev=$(uw_read "$_d/devnum" | tr -d ' \r\n')
		[ "$_first" = 1 ] || printf ','
		_first=0
		printf '{"id":%s,"vendor":%s,"product_id":%s,"product":%s,"busnum":%s,"devnum":%s}' \
			"$(uw_json_str "$_n")" "$(uw_json_str "$_vid")" "$(uw_json_str "$_pid")" \
			"$(uw_json_str "$_prod")" "$(uw_json_str "$_bus")" "$(uw_json_str "$_dev")"
	done
	printf ']'
}

uw_json_drivers() {
	printf '['
	_first=1
	for _spec in \
		"usbnet:kmod-usb-net:USB core" \
		"rndis_host:kmod-usb-net-rndis:RNDIS" \
		"cdc_ncm:kmod-usb-net-cdc-ncm:CDC NCM" \
		"cdc_ether:kmod-usb-net-cdc-ether:CDC Ethernet" \
		"cdc_mbim:kmod-usb-net-cdc-mbim:CDC MBIM" \
		"cdc_eem:kmod-usb-net-cdc-eem:CDC EEM" \
		"ipheth:kmod-usb-net-ipheth:Apple iPhone" \
		"asix:kmod-usb-net-asix:ASIX" \
		"ax88179_178a:kmod-usb-net-asix-ax88179:ASIX AX88179" \
		"r8152:kmod-usb-net-rtl8152:Realtek RTL8152" \
		"aqc111:kmod-usb-net-aqc111:Aquantia AQC111" \
		"smsc75xx:kmod-usb-net-smsc75xx:SMSC75xx" \
		"smsc95xx:kmod-usb-net-smsc95xx:SMSC95xx" \
		"dm9601:kmod-usb-net-dm9601-ether:DM9601"
	do
		_mod=${_spec%%:*}
		_rest=${_spec#*:}
		_pkg=${_rest%%:*}
		_label=${_rest#*:}
		_avail=0; uw_module_available "$_mod" && _avail=1
		_loaded=0; uw_module_loaded "$_mod" && _loaded=1
		_builtin=0; uw_module_builtin "$_mod" && _builtin=1
		_status=$(uw_module_status "$_mod")
		[ "$_first" = 1 ] || printf ','
		_first=0
		printf '{"module":%s,"package":%s,"label":%s,"available":%s,"loaded":%s,"builtin":%s,"status":%s}' \
			"$(uw_json_str "$_mod")" "$(uw_json_str "$_pkg")" "$(uw_json_str "$_label")" \
			"$(uw_bool "$_avail")" "$(uw_bool "$_loaded")" "$(uw_bool "$_builtin")" \
			"$(uw_json_str "$_status")"
	done
	printf ']'
}

uw_json_default_routes() {
	printf '['
	_first=1
	_records=$(uw_ip_json_defaults)
	while IFS='|' read -r _fam _via _dev _metric; do
		[ -n "$_fam" ] || continue
		[ "$_first" = 1 ] || printf ','
		_first=0
		printf '{"family":%s,"via":%s,"dev":%s,"metric":%s}' \
			"$(uw_json_str "$_fam")" "$(uw_json_str "$_via")" \
			"$(uw_json_str "$_dev")" "$(uw_json_str "$_metric")"
	done <<EOF
$_records
EOF
	printf ']'
}

uw_json_nat() {
	_fields=$(uw_nat_status_json_fields)
	_zone=""; _masq=""; _backend=""; _active="unknown"
	while IFS='=' read -r _k _v; do
		case "$_k" in
			zone) _zone=$_v ;;
			masq) _masq=$_v ;;
			backend) _backend=$_v ;;
			active) _active=$_v ;;
		esac
	done <<EOF
$_fields
EOF
	_masq_bool=false
	[ "$_masq" = "1" ] && _masq_bool=true
	_active_json=null
	[ "$_active" = "true" ] && _active_json=true
	[ "$_active" = "false" ] && _active_json=false
	printf '{"zone":%s,"zone_masq":%s,"backend":%s,"active":%s}' \
		"$(uw_json_str "$_zone")" "$_masq_bool" "$(uw_json_str "$_backend")" "$_active_json"
}

uw_json_probe() {
	uw_init_overrides
	_compat=$(uw_soc_compatible)
	_model=$(uw_soc_model)
	_board=$(uw_board_name)
	_target=$(uw_target_name)
	_arch=$(uw_get_arch)
	_dist=$(uw_get_release)
	_desc=$(uw_get_description)
	_fw_raw=$(uw_firewall_detect_raw)
	_fw_eff=$(uw_firewall_backend)
	_fw_forced=false
	case "$UW_FORCE_FIREWALL" in fw4|fw3|iptables|mixed|nftables) _fw_forced=true ;; esac
	_pm_raw=$(uw_pkg_manager_detect_raw)
	_pm_eff=$(uw_pkg_manager)
	_pm_forced=false
	case "$UW_FORCE_PKG_MANAGER" in apk|opkg) _pm_forced=true ;; esac
	_luci_raw=$(uw_luci_detect_raw)
	_luci_eff=$(uw_luci_family)
	_luci_forced=false
	case "$UW_FORCE_LUCI" in ucode|lua|mixed) _luci_forced=true ;; esac
	_theme=$(uw_luci_theme)
	_cfg_ifname=$(uw_cfg_get ifname "$USBWAN_DEFAULT_IFNAME")
	_cfg_iface=$(uw_cfg_get iface "$USBWAN_DEFAULT_IFACE")
	_cfg_metric=$(uw_cfg_get metric '')
	_cand=$(uw_resolve_ifname "")
	_dns_kw=$(uw_dns_conflict_name)

	_flow_en=0; [ "$(uw_firewall_defaults_opt flow_offloading)" = "1" ] && _flow_en=1
	_hw_en=0; [ "$(uw_firewall_defaults_opt flow_offloading_hw)" = "1" ] && _hw_en=1
	_fc_en=0; [ "$(uw_firewall_defaults_opt fullcone)" = "1" ] && _fc_en=1
	_flow_avail=0
	for _m in nft_flow_offload xt_FLOWOFFLOAD nf_flow_table; do
		uw_module_available "$_m" && { _flow_avail=1; break; }
	done
	_fc_avail=0; uw_fullcone_available && _fc_avail=1
	_mem_total=$(uw_meminfo_value MemTotal)
	_mem_avail=$(uw_meminfo_value MemAvailable)
	[ -n "$_mem_avail" ] || _mem_avail=$(uw_meminfo_value MemFree)
	_swap_total=$(uw_meminfo_value SwapTotal)
	_swap_free=$(uw_meminfo_value SwapFree)
	_ov_path=/overlay
	[ -d "$_ov_path" ] || _ov_path=/
	_ov_total=$(uw_df_field "$_ov_path" 2)
	_ov_used=$(uw_df_field "$_ov_path" 3)
	_ov_avail=$(uw_df_field "$_ov_path" 4)
	_ov_writable=false
	[ -d /overlay ] && [ -w /overlay ] && _ov_writable=true
	[ -d /overlay ] || { [ -w / ] && _ov_writable=true; }
	_tmp_total=$(uw_df_field /tmp 2)
	_tmp_used=$(uw_df_field /tmp 3)
	_tmp_avail=$(uw_df_field /tmp 4)
	_swap_active=false
	[ -n "$(awk 'NR > 1 { print; exit }' /proc/swaps 2>/dev/null)" ] && _swap_active=true
	_ucode_present=false; uw_cmd ucode && _ucode_present=true
	[ -d /usr/share/ucode/luci ] && _ucode_present=true
	_lua_present=false
	[ -d /usr/lib/lua/luci ] || [ -d /usr/lib/luci ] && _lua_present=true
	_res_present=false
	[ -d /www/luci-static/resources/view ] && _res_present=true
	_fw4_present=false
	[ -x /usr/sbin/fw4 ] || [ -x /sbin/fw4 ] && _fw4_present=true
	[ -r /etc/init.d/firewall ] && grep -q fw4 /etc/init.d/firewall 2>/dev/null && _fw4_present=true
	_fw3_present=false
	[ -x /usr/sbin/fw3 ] || [ -x /sbin/fw3 ] && _fw3_present=true
	[ -r /etc/init.d/firewall ] && grep -q fw3 /etc/init.d/firewall 2>/dev/null && _fw3_present=true
	_nft_present=false; uw_cmd nft && _nft_present=true
	_ipt_present=false
	{ uw_cmd iptables-restore || uw_cmd iptables; } && _ipt_present=true
	_apk_present=false; { uw_cmd apk || [ -x /usr/bin/apk ] || [ -x /sbin/apk ]; } && _apk_present=true
	_opkg_present=false; { uw_cmd opkg || [ -x /bin/opkg ] || [ -x /usr/bin/opkg ]; } && _opkg_present=true

	printf '{'
	printf '"generated_at":%s,' "$(date +%s 2>/dev/null || printf 0)"
	printf '"soc":{"compatible":%s,"model":%s,"target":%s,"board":%s,"arch":%s,"release":%s,"description":%s,"cpu_model":%s,"cpu_cores":%s},' \
		"$(uw_json_str "$_compat")" "$(uw_json_str "$_model")" "$(uw_json_str "$_target")" \
		"$(uw_json_str "$_board")" "$(uw_json_str "$_arch")" "$(uw_json_str "$_dist")" \
		"$(uw_json_str "$_desc")" "$(uw_json_str "$(uw_cpu_model)")" "$(uw_json_str "$(uw_cpu_cores)")"
	printf '"kernel":{"release":%s,"major":%s,"family":%s,"usb_layout":%s,"forced":%s},' \
		"$(uw_json_str "$(uw_kernel_release)")" "$(uw_json_str "$(uw_kernel_major)")" \
		"$(uw_json_str "$(uw_kernel_family)")" "$(uw_json_str "$(uw_kernel_usb_layout)")" \
		"$(uw_bool "$(case "$UW_FORCE_KERNEL" in 6*|7*) printf 1;; *) printf 0;; esac)")"
	printf '"firewall":{"backend":%s,"detected":%s,"forced":%s,"fw4":%s,"fw3":%s,"nft":%s,"iptables":%s,"init_firewall":%s,"dnsmasq_conflict":%s,"dnsmasq_conflict_keyword":%s},' \
		"$(uw_json_str "$_fw_eff")" "$(uw_json_str "$_fw_raw")" "$_fw_forced" \
		"$(uw_bool "$_fw4_present")" "$(uw_bool "$_fw3_present")" "$(uw_bool "$_nft_present")" \
		"$(uw_bool "$_ipt_present")" "$(uw_bool "$([ -x /etc/init.d/firewall ] && echo 1 || echo 0)")" \
		"$(uw_bool "$([ -n "$_dns_kw" ] && echo 1 || echo 0)")" "$(uw_json_str "$_dns_kw")"
	printf '"package_manager":{"name":%s,"detected":%s,"forced":%s,"apk":%s,"opkg":%s},' \
		"$(uw_json_str "$_pm_eff")" "$(uw_json_str "$_pm_raw")" "$_pm_forced" \
		"$(uw_bool "$_apk_present")" "$(uw_bool "$_opkg_present")"
	printf '"luci":{"family":%s,"detected":%s,"forced":%s,"theme":%s,"ucode":%s,"lua":%s,"resource_views":%s},' \
		"$(uw_json_str "$_luci_eff")" "$(uw_json_str "$_luci_raw")" "$_luci_forced" \
		"$(uw_json_str "$_theme")" "$(uw_bool "$_ucode_present")" "$(uw_bool "$_lua_present")" \
		"$(uw_bool "$_res_present")"
	printf '"offload":{"flow_offloading_available":%s,"flow_offloading_kind":%s,"flow_offloading_enabled":%s,"flow_offloading_hw_enabled":%s,"fullcone_available":%s,"fullcone_enabled":%s,"nft_flow_offload":%s,"xt_FLOWOFFLOAD":%s,"fullconenat":%s},' \
		"$(uw_bool "$_flow_avail")" "$(uw_json_str "$(uw_offload_available_kind)")" \
		"$(uw_bool "$_flow_en")" "$(uw_bool "$_hw_en")" "$(uw_bool "$_fc_avail")" "$(uw_bool "$_fc_en")" \
		"$(uw_json_str "$(uw_module_status nft_flow_offload)")" \
		"$(uw_json_str "$(uw_module_status xt_FLOWOFFLOAD)")" \
		"$(uw_json_str "$(uw_module_status fullconenat)")"
	printf '"usb":{"candidate":%s,"candidate_present":%s,"config_ifname":%s,"config_iface":%s,"config_metric":%s,"drivers":%s,"interfaces":%s,"devices":%s},' \
		"$(uw_json_str "$_cand")" "$(uw_json_present_bool "$_cand")" "$(uw_json_str "$_cfg_ifname")" \
		"$(uw_json_str "$_cfg_iface")" "$(uw_json_str "$_cfg_metric")" \
		"$(uw_json_drivers)" "$(uw_json_usb_interfaces)" "$(uw_json_usb_devices)"
	printf '"resources":{"mem_total_kb":%s,"mem_available_kb":%s,"swap_total_kb":%s,"swap_free_kb":%s,"swap_active":%s,"overlay_path":%s,"overlay_total_kb":%s,"overlay_used_kb":%s,"overlay_avail_kb":%s,"overlay_writable":%s,"tmp_total_kb":%s,"tmp_used_kb":%s,"tmp_avail_kb":%s},' \
		"$(uw_json_num "${_mem_total:-0}")" "$(uw_json_num "${_mem_avail:-0}")" \
		"$(uw_json_num "${_swap_total:-0}")" "$(uw_json_num "${_swap_free:-0}")" "$(uw_bool "$_swap_active")" \
		"$(uw_json_str "$_ov_path")" "$(uw_json_num "${_ov_total:-0}")" "$(uw_json_num "${_ov_used:-0}")" \
		"$(uw_json_num "${_ov_avail:-0}")" "$(uw_bool "$_ov_writable")" \
		"$(uw_json_num "${_tmp_total:-0}")" "$(uw_json_num "${_tmp_used:-0}")" "$(uw_json_num "${_tmp_avail:-0}")"
	printf '"compile_overrides":{"force_ifname":%s,"force_firewall":%s,"force_package_manager":%s,"force_luci":%s,"force_kernel":%s}' \
		"$(uw_json_str "$UW_FORCE_IFNAME")" "$(uw_json_str "$UW_FORCE_FIREWALL")" \
		"$(uw_json_str "$UW_FORCE_PKG_MANAGER")" "$(uw_json_str "$UW_FORCE_LUCI")" \
		"$(uw_json_str "$UW_FORCE_KERNEL")"
	printf '}\n'
}

# Small helpers used above; wrappers keep uw_target_info parsing centralized.
uw_get_arch() {
	_a=$(sed -n "s/^DISTRIB_ARCH=['\"]\([^'\"]*\)['\"]$/\1/p" /etc/openwrt_release 2>/dev/null | head -n 1)
	[ -n "$_a" ] || _a=$(uname -m 2>/dev/null)
	printf '%s' "$_a"
}

uw_get_release() {
	_r=$(sed -n "s/^DISTRIB_RELEASE=['\"]\([^'\"]*\)['\"]$/\1/p" /etc/openwrt_release 2>/dev/null | head -n 1)
	printf '%s' "$_r"
}

uw_get_description() {
	_d=$(sed -n "s/^DISTRIB_DESCRIPTION=['\"]\([^'\"]*\)['\"]$/\1/p" /etc/openwrt_release 2>/dev/null | head -n 1)
	printf '%s' "$_d"
}

uw_json_num() {
	case "${1-}" in
		''|*[!0-9]*) printf '0' ;;
		*) printf '%s' "$1" ;;
	esac
}

# -- Status report ---------------------------------------------------------

uw_json_status() {
	uw_init_overrides
	_iface=$(uw_cfg_get iface "$USBWAN_DEFAULT_IFACE")
	[ -n "$_iface" ] || _iface="$USBWAN_DEFAULT_IFACE"
	_cfg_enabled=$(uw_cfg_get enabled '0')
	_cfg_ifname=$(uw_cfg_get ifname "$USBWAN_DEFAULT_IFNAME")
	_net_dev=""
	_net_present=false
	if uw_uci_available && uci -q get "network.$_iface" >/dev/null 2>&1; then
		_net_present=true
		_net_dev=$(uci -q get "network.$_iface.device" 2>/dev/null) || _net_dev=""
		_net_proto=$(uci -q get "network.$_iface.proto" 2>/dev/null) || _net_proto=""
		_net_clientid=$(uci -q get "network.$_iface.sendclientid" 2>/dev/null) || _net_clientid=""
		_net_metric=$(uci -q get "network.$_iface.metric" 2>/dev/null) || _net_metric=""
		_net_auto=$(uci -q get "network.$_iface.auto" 2>/dev/null) || _net_auto=""
	else
		_net_proto=""; _net_clientid=""; _net_metric=""; _net_auto=""
	fi
	_dev=${_net_dev:-$_cfg_ifname}
	[ -n "$_dev" ] || _dev="$USBWAN_DEFAULT_IFNAME"
	_present=$(uw_json_present_bool "$_dev")
	_is_usb=0
	[ -d "/sys/class/net/$_dev" ] && uw_interface_is_usb "$_dev" && _is_usb=1
	_drv=$(uw_interface_driver "$_dev")
	_carrier_raw=$(uw_interface_carrier_raw "$_dev")
	if [ "$_carrier_raw" = "1" ]; then _carrier=true; elif [ "$_carrier_raw" = "0" ]; then _carrier=false; else _carrier=null; fi
	_oper=$(uw_interface_read "$_dev" operstate | tr -d ' \r\n')
	_mac=$(uw_interface_read "$_dev" address | tr -d ' \r\n')
	_speed=$(uw_interface_read "$_dev" speed | tr -d ' \r\n')
	_ipv4=$(uw_interface_ipv4 "$_dev")
	_ipv4_addr="${_ipv4%/*}"
	_ipv4_prefix="${_ipv4##*/}"
	[ "$_ipv4" = "$_ipv4_addr" ] && _ipv4_prefix=""
	_netmask=""
	[ -n "$_ipv4_prefix" ] && _netmask=$(uw_prefix_to_netmask "$_ipv4_prefix")
	_gw=$(uw_route_gateway_for "$_dev")
	_route_metric=$(uw_route_metric_for "$_dev")
	_zone_sec=$(uw_find_wan_zone)
	_zone=""
	[ -n "$_zone_sec" ] && _zone=$(uw_uci_get "firewall.$_zone_sec.name")
	_member=0
	if [ -n "$_zone" ]; then
		for _m in $(uw_firewall_zone_list "$_zone_sec"); do [ "$_m" = "$_iface" ] && _member=1; done
	fi
	_enabled=0
	[ "$_cfg_enabled" = "1" ] && [ "$_net_present" = "true" ] && _enabled=1
	_dns_kw=$(uw_dns_conflict_name)
	_err=$(uw_last_error)
	_err_ts=$(uw_last_error_ts)
	_state_result=$(uw_state_get last_result)
	_state_updated=$(uw_state_get updated_at)
	_ho_time=""; _ho_action=""; _ho_iface=""
	if [ -r "$USBWAN_HOTPLUG_FILE" ]; then
		while IFS='=' read -r _k _v; do
			case "$_k" in
				time) _ho_time=$_v ;;
				action) _ho_action=$_v ;;
				interface) _ho_iface=$_v ;;
			esac
		done < "$USBWAN_HOTPLUG_FILE"
	fi
	_backup_available=false
	[ -d "$USBWAN_BACKUPS_DIR" ] && [ -n "$(ls -1 "$USBWAN_BACKUPS_DIR" 2>/dev/null | head -n 1)" ] && _backup_available=true
	_backend=$(uw_firewall_backend)

	printf '{'
	printf '"ok":true,"generated_at":%s,' "$(date +%s 2>/dev/null || printf 0)"
	printf '"enabled":%s,"config_enabled":%s,"iface":%s,"ifname":%s,' \
		"$(uw_bool "$_enabled")" \
		"$(uw_bool "$([ "$_cfg_enabled" = "1" ] && echo 1 || echo 0)")" \
		"$(uw_json_str "$_iface")" "$(uw_json_str "$_dev")"
	printf '"network":{"present":%s,"proto":%s,"sendclientid":%s,"metric":%s,"auto":%s,"device":%s},' \
		"$_net_present" "$(uw_json_str "$_net_proto")" "$(uw_json_str "$_net_clientid")" \
		"$(uw_json_str "$_net_metric")" "$(uw_json_str "$_net_auto")" "$(uw_json_str "$_net_dev")"
	printf '"interface":{"present":%s,"usb":%s,"driver":%s,"carrier":%s,"carrier_raw":%s,"operstate":%s,"mac":%s,"speed":%s,"ipv4":%s,"ipv4_address":%s,"ipv4_prefix":%s,"netmask":%s,"gateway":%s,"default_route_metric":%s,"routes":%s},' \
		"$_present" "$(uw_bool "$_is_usb")" "$(uw_json_str "$_drv")" \
		"$_carrier" "$(uw_json_str "$_carrier_raw")" "$(uw_json_str "$_oper")" \
		"$(uw_json_str "$_mac")" "$(uw_json_str "$_speed")" "$(uw_json_str "$_ipv4")" \
		"$(uw_json_str "$_ipv4_addr")" "$(uw_json_str "$_ipv4_prefix")" \
		"$(uw_json_str "$_netmask")" "$(uw_json_str "$_gw")" "$(uw_json_str "$_route_metric")" \
		"$(uw_json_default_routes)"
	printf '"firewall":{"backend":%s,"wan_zone":%s,"wan_zone_section":%s,"wan_member":%s,"nat":%s,"dnsmasq_conflict":%s,"dnsmasq_conflict_keyword":%s},' \
		"$(uw_json_str "$_backend")" "$(uw_json_str "$_zone")" "$(uw_json_str "$_zone_sec")" "$(uw_bool "$_member")" \
		"$(uw_json_nat)" "$(uw_bool "$([ -n "$_dns_kw" ] && echo 1 || echo 0)")" "$(uw_json_str "$_dns_kw")"
	printf '"last_error":{"message":%s,"timestamp":%s},' \
		"$(uw_json_str "$_err")" "$(uw_json_str "$_err_ts")"
	printf '"state":{"result":%s,"updated_at":%s,"backup_available":%s},' \
		"$(uw_json_str "$_state_result")" "$(uw_json_str "$_state_updated")" "$_backup_available"
	printf '"hotplug":{"time":%s,"action":%s,"interface":%s}' \
		"$(uw_json_str "$_ho_time")" "$(uw_json_str "$_ho_action")" "$(uw_json_str "$_ho_iface")"
	printf '}\n'
}

# -- Live diagnostics ------------------------------------------------------

uw_json_diagnose() {
	uw_init_overrides
	_iface=$(uw_cfg_get iface "$USBWAN_DEFAULT_IFACE")
	[ -n "$_iface" ] || _iface="$USBWAN_DEFAULT_IFACE"
	_cfg_ifname=$(uw_cfg_get ifname "$USBWAN_DEFAULT_IFNAME")
	_dev=""
	if uw_uci_available && uci -q get "network.$_iface" >/dev/null 2>&1; then
		_dev=$(uci -q get "network.$_iface.device" 2>/dev/null) || _dev=""
	fi
	[ -n "$_dev" ] || _dev="$_cfg_ifname"
	[ -n "$_dev" ] || _dev="$USBWAN_DEFAULT_IFNAME"
	_cfg_enabled=$(uw_cfg_get enabled '0')
	_present=0; [ -d "/sys/class/net/$_dev" ] && _present=1
	_carrier_raw=$(uw_interface_carrier_raw "$_dev")
	_carrier_ok=0; [ "$_carrier_raw" = "1" ] && _carrier_ok=1
	_ipv4=$(uw_interface_ipv4 "$_dev")
	_dhcp_ok=0; [ -n "$_ipv4" ] && _dhcp_ok=1
	_gw=$(uw_route_gateway_for "$_dev")
	_gw_ping=0
	[ -n "$_gw" ] && uw_ping_test "$_gw" && _gw_ping=1
	_uplink_ping=0
	uw_ping_test "$USBWAN_NAT_TEST_IP" && _uplink_ping=1
	_dns_ok=0
	_dns_rc=1
	uw_dns_test "$USBWAN_DEFAULT_DNS_NAME"
	_dns_rc=$?
	[ "$_dns_rc" = 0 ] && _dns_ok=1
	_field=$(uw_nat_status_json_fields)
	_nat_active="unknown"; _nat_masq=""
	while IFS='=' read -r _k _v; do
		case "$_k" in
			active) _nat_active=$_v ;;
			masq) _nat_masq=$_v ;;
		esac
	done <<EOF
$_field
EOF
	_nat_ok=0
	{ [ "$_nat_masq" = "1" ] || [ "$_nat_active" = "true" ]; } && _nat_ok=1
	_route_ok=0
	[ -n "$(uw_route_metric_for "$_dev")" ] && _route_ok=1
	_all_ok=0
	[ "$_cfg_enabled" = "1" ] && [ "$_present" = 1 ] && [ "$_carrier_ok" = 1 ] && \
		[ "$_dhcp_ok" = 1 ] && [ "$_route_ok" = 1 ] && [ "$_gw_ping" = 1 ] && \
		[ "$_uplink_ping" = 1 ] && [ "$_dns_ok" = 1 ] && [ "$_nat_ok" = 1 ] && _all_ok=1
	_err=$(uw_last_error)
	printf '{'
	printf '"ok":true,"generated_at":%s,"enabled":%s,"iface":%s,"ifname":%s,' \
		"$(date +%s 2>/dev/null || printf 0)" \
		"$(uw_bool "$([ "$_cfg_enabled" = "1" ] && echo 1 || echo 0)")" \
		"$(uw_json_str "$_iface")" "$(uw_json_str "$_dev")"
	printf '"checks":{"device_present":%s,"carrier":%s,"dhcp_ipv4":%s,"default_route":%s,"gateway_ping":%s,"uplink_ping":%s,"dns":%s,"dns_rc":%s,"dns_name":%s,"nat_zone_masq":%s,"nat_active":%s,"nat_ok":%s,"all_passed":%s},' \
		"$(uw_bool "$_present")" "$(uw_bool "$_carrier_ok")" "$(uw_bool "$_dhcp_ok")" \
		"$(uw_bool "$_route_ok")" "$(uw_bool "$_gw_ping")" "$(uw_bool "$_uplink_ping")" \
		"$(uw_bool "$_dns_ok")" "$(uw_json_num "$_dns_rc")" "$(uw_json_str "$USBWAN_DEFAULT_DNS_NAME")" \
		"$(uw_json_str "$_nat_masq")" "$(uw_json_str "$_nat_active")" "$(uw_bool "$_nat_ok")" \
		"$(uw_bool "$_all_ok")"
	printf '"interface":{"ipv4":%s,"gateway":%s,"carrier_raw":%s,"route_metric":%s},' \
		"$(uw_json_str "$_ipv4")" "$(uw_json_str "$_gw")" "$(uw_json_str "$_carrier_raw")" \
		"$(uw_json_str "$(uw_route_metric_for "$_dev")")"
	printf '"last_error":{"message":%s,"timestamp":%s}' \
		"$(uw_json_str "$_err")" "$(uw_json_str "$(uw_last_error_ts)")"
	printf '}\n'
}
