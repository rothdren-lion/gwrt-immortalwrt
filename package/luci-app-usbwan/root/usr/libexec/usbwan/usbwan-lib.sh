#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Shared POSIX/BusyBox sh helpers for luci-app-usbwan.
# No bashisms.  All output written here is deliberately redacted: callers
# must never log UCI dumps, credentials or agent configuration.

USBWAN_RUN_DIR="${USBWAN_RUN_DIR:-/tmp/usbwan}"
USBWAN_BACKUPS_DIR="$USBWAN_RUN_DIR/backups"
USBWAN_STATE_FILE="$USBWAN_RUN_DIR/state"
USBWAN_ERROR_FILE="$USBWAN_RUN_DIR/last_error"
USBWAN_HOTPLUG_FILE="$USBWAN_RUN_DIR/hotplug"
USBWAN_COMPILE_DEFAULTS="${USBWAN_COMPILE_DEFAULTS:-/usr/share/usbwan/compile-defaults.conf}"

USBWAN_DEFAULT_IFACE="usbwan"
USBWAN_DEFAULT_IFNAME="usb0"
USBWAN_DEFAULT_DNS_NAME="openwrt.org"
USBWAN_NAT_TEST_IP="223.5.5.5"

# Runtime cache populated by uw_init_overrides().
UW_FORCE_IFNAME=""
UW_FORCE_FIREWALL=""
UW_FORCE_PKG_MANAGER=""
UW_FORCE_LUCI=""
UW_FORCE_KERNEL=""
UW_BACKUP_DIR=""

uw_cmd() {
	command -v "$1" >/dev/null 2>&1
}

uw_read() {
	[ -r "$1" ] || return 0
	cat "$1" 2>/dev/null
}

uw_trim() {
	printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}

uw_one_line() {
	printf '%s' "$1" | tr '\n\r\t' '   '
}

uw_short_text() {
	# Keep status text bounded and free of control characters.
	uw_one_line "$1" | cut -c1-240
}

uw_bool() {
	case "$1" in
		1|true|yes|on) printf 'true' ;;
		*) printf 'false' ;;
	esac
}

uw_json_str() {
	_v=$(printf '%s' "${1-}" | tr '\n\r\t' '   ')
	printf '"%s"' "$(printf '%s' "$_v" | sed 's/\\/\\\\/g; s/"/\\"/g')"
}

uw_init_overrides() {
	UW_FORCE_IFNAME=""
	UW_FORCE_FIREWALL=""
	UW_FORCE_PKG_MANAGER=""
	UW_FORCE_LUCI=""
	UW_FORCE_KERNEL=""
	if [ -r "$USBWAN_COMPILE_DEFAULTS" ]; then
		while IFS='=' read -r _k _v; do
			[ -n "$_k" ] || continue
			case "$_k" in
				force_ifname) UW_FORCE_IFNAME="$_v" ;;
				force_firewall) UW_FORCE_FIREWALL="$_v" ;;
				force_package_manager) UW_FORCE_PKG_MANAGER="$_v" ;;
				force_luci) UW_FORCE_LUCI="$_v" ;;
				force_kernel) UW_FORCE_KERNEL="$_v" ;;
			esac
		done < "$USBWAN_COMPILE_DEFAULTS"
	fi
	# Optional process-local overrides for development/test harnesses only.
	[ -n "${USBWAN_FORCE_IFNAME_ENV:-}" ] && UW_FORCE_IFNAME="$USBWAN_FORCE_IFNAME_ENV"
	[ -n "${USBWAN_FORCE_FIREWALL_ENV:-}" ] && UW_FORCE_FIREWALL="$USBWAN_FORCE_FIREWALL_ENV"
	[ -n "${USBWAN_FORCE_PKG_MANAGER_ENV:-}" ] && UW_FORCE_PKG_MANAGER="$USBWAN_FORCE_PKG_MANAGER_ENV"
	[ -n "${USBWAN_FORCE_LUCI_ENV:-}" ] && UW_FORCE_LUCI="$USBWAN_FORCE_LUCI_ENV"
	[ -n "${USBWAN_FORCE_KERNEL_ENV:-}" ] && UW_FORCE_KERNEL="$USBWAN_FORCE_KERNEL_ENV"
}

uw_ensure_run_dir() {
	mkdir -p "$USBWAN_RUN_DIR" 2>/dev/null || return 1
	chmod 700 "$USBWAN_RUN_DIR" 2>/dev/null || true
}

# -- Basic system probes ----------------------------------------------------

uw_kernel_release() {
	uname -r 2>/dev/null || printf 'unknown'
}

uw_kernel_major() {
	_r=$(uw_kernel_release)
	_r=${_r%%-*}
	_m=${_r%%.*}
	case "$_m" in
		''|*[!0-9]*) printf '0' ;;
		*) printf '%s' "$_m" ;;
	esac
}

uw_kernel_family() {
	uw_init_overrides
	case "$UW_FORCE_KERNEL" in
		6|6.x|7|7.x)
			case "$UW_FORCE_KERNEL" in
				6*) printf '6.x' ;;
				*) printf '7.x' ;;
			esac
			return 0
			;;
	esac
	_m=$(uw_kernel_major)
	if [ "$_m" -ge 7 ] 2>/dev/null; then
		printf '7.x'
	elif [ "$_m" -ge 6 ] 2>/dev/null; then
		printf '6.x'
	else
		printf 'other'
	fi
}

uw_kernel_usb_layout() {
	# Kept as a small explicit branch for kernel-6.x vs kernel-7.x module
	# metadata.  On the target both layouts are probed without assuming files.
	case "$(uw_kernel_family)" in
		7.x) printf 'kernel-7.x (modules.builtin/modinfo + modules.dep)' ;;
		6.x) printf 'kernel-6.x (modules.builtin + modules.dep)' ;;
		*) printf 'unknown-kernel' ;;
	esac
}

uw_target_info() {
	_rf=/etc/openwrt_release
	_dist=""; _board=""; _arch=""; _target=""; _desc=""
	if [ -r "$_rf" ]; then
		_dist=$(sed -n "s/^DISTRIB_RELEASE=['\"]\([^'\"]*\)['\"]$/\1/p" "$_rf" 2>/dev/null | head -n 1)
		_board=$(sed -n "s/^DISTRIB_BOARD=['\"]\([^'\"]*\)['\"]$/\1/p" "$_rf" 2>/dev/null | head -n 1)
		_arch=$(sed -n "s/^DISTRIB_ARCH=['\"]\([^'\"]*\)['\"]$/\1/p" "$_rf" 2>/dev/null | head -n 1)
		_target=$(sed -n "s/^DISTRIB_TARGET=['\"]\([^'\"]*\)['\"]$/\1/p" "$_rf" 2>/dev/null | head -n 1)
		_desc=$(sed -n "s/^DISTRIB_DESCRIPTION=['\"]\([^'\"]*\)['\"]$/\1/p" "$_rf" 2>/dev/null | head -n 1)
	fi
	[ -n "$_board" ] || _board=$(uw_read /tmp/sysinfo/board_name)
	[ -n "$_board" ] || _board=$(uw_read /tmp/sysinfo/model)
	[ -n "$_arch" ] || _arch=$(uname -m 2>/dev/null)
	printf '%s|%s|%s|%s|%s\n' "$_dist" "$_board" "$_arch" "$_target" "$_desc"
}

uw_board_name() {
	_t=$(uw_target_info)
	_b=${_t#*|}; _b=${_b%%|*}
	printf '%s' "${_b:-unknown}"
}

uw_target_name() {
	_t=$(uw_target_info)
	_s=${_t#*|*|*|}; _s=${_s%%|*}
	printf '%s' "${_s:-unknown}"
}

uw_soc_compatible() {
	_v=$(uw_read /proc/device-tree/compatible | tr '\0' ' ' | tr -s ' ')
	[ -n "$_v" ] || _v=$(uw_read /sys/firmware/devicetree/base/compatible | tr '\0' ' ' | tr -s ' ')
	printf '%s' "$(uw_trim "$_v")"
}

uw_soc_model() {
	_v=$(uw_read /proc/device-tree/model | tr '\0' ' ' | tr -s ' ')
	[ -n "$_v" ] || _v=$(uw_read /sys/firmware/devicetree/base/model | tr '\0' ' ' | tr -s ' ')
	printf '%s' "$(uw_trim "$_v")"
}

uw_cpu_model() {
	awk -F: '
		/^model name[[:space:]]*:/ { gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit }
		/^Hardware[[:space:]]*:/ { gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit }
		/^Processor[[:space:]]*:/ { gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit }
		/^cpu model[[:space:]]*:/ { gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit }
	' /proc/cpuinfo 2>/dev/null | head -n 1
}

uw_cpu_cores() {
	_n=$(grep -c '^processor[[:space:]]*:' /proc/cpuinfo 2>/dev/null)
	[ -n "$_n" ] || _n=0
	printf '%s' "$_n"
}

# -- UCI helpers ------------------------------------------------------------

uw_uci_available() {
	uw_cmd uci
}

uw_uci_get() {
	if uw_uci_available; then
		uci -q get "$1" 2>/dev/null || true
	fi
}

uw_uci_show() {
	if uw_uci_available; then
		uci -q show "$1" 2>/dev/null || true
	fi
}

uw_cfg_get() {
	_k=$1
	_d=${2-}
	_v=""
	if uw_uci_available; then
		_v=$(uci -q get "usbwan.global.$_k" 2>/dev/null) || _v=""
	elif [ -r /etc/config/usbwan ]; then
		_v=$(awk -v k="$_k" '$1 == "option" && $2 == k { print $3; exit }' /etc/config/usbwan 2>/dev/null | sed "s/^'//; s/'$//; s/^\"//; s/\"$//")
	fi
	[ -n "$_v" ] || _v="$_d"
	printf '%s' "$_v"
}

uw_cfg_set_runtime() {
	# Persist only non-sensitive state in /etc/config/usbwan.
	uw_uci_available || return 0
	uci -q set "usbwan.global.$1=$2" 2>/dev/null || true
}

uw_uci_commit() {
	uw_uci_available || return 0
	uci -q commit "$1" >/dev/null 2>&1
}

uw_uci_revert() {
	uw_uci_available || return 0
	uci -q revert "$1" >/dev/null 2>&1 || true
}

# Find a UCI section by type without using a hardcoded index.
uw_uci_section_by_type() {
	_cfg=$1
	_type=$2
	_sec=""
	_lines=$(uw_uci_show "$_cfg")
	while IFS= read -r _line; do
		case "$_line" in
			"$_cfg".*=*)
				_l=${_line#$_cfg.}
				_s=${_l%%=*}
				_v=${_l#*=}
				if [ "$_v" = "$_type" ]; then
					_sec="$_s"
					break
				fi
				;;
		esac
	done <<EOF
$_lines
EOF
	[ -n "$_sec" ] && printf '%s' "$_sec"
}

# Firewall wan zone is always looked up by option name='wan', never @zone[N].
uw_find_wan_zone() {
	_lines=$(uw_uci_show firewall)
	_sec=""
	while IFS= read -r _line; do
		case "$_line" in
			firewall.*.name=*)
				_l=${_line#firewall.}
				_s=${_l%%.name=*}
				_v=${_l#*.name=}
				_v=${_v#\'}; _v=${_v%\'}
				_v=${_v#\"}; _v=${_v%\"}
				if [ "$_v" = "wan" ]; then
					_sec="$_s"
					break
				fi
				;;
		esac
	done <<EOF
$_lines
EOF
	[ -n "$_sec" ] && printf '%s' "$_sec"
}

uw_firewall_zone_list() {
	_z=$1
	uw_uci_get "firewall.$_z.network" || true
}

uw_firewall_zone_masq() {
	_z=$1
	uw_uci_get "firewall.$_z.masq"
}

# -- Firewall backend detection --------------------------------------------

uw_firewall_detect_raw() {
	_has_fw4=0
	_has_fw3=0
	_has_nft=0
	_has_ipt=0
	[ -x /usr/sbin/fw4 ] || [ -x /sbin/fw4 ] && _has_fw4=1
	[ -x /usr/sbin/fw3 ] || [ -x /sbin/fw3 ] && _has_fw3=1
	if [ -r /etc/init.d/firewall ]; then
		grep -q 'fw4' /etc/init.d/firewall 2>/dev/null && _has_fw4=1
		grep -q 'fw3' /etc/init.d/firewall 2>/dev/null && _has_fw3=1
	fi
	uw_cmd nft && _has_nft=1
	{ uw_cmd iptables-restore || uw_cmd iptables; } && _has_ipt=1
	if [ "$_has_fw4" = 1 ]; then
		printf 'fw4'
	elif [ "$_has_fw3" = 1 ]; then
		printf 'fw3'
	elif [ "$_has_nft" = 1 ] && [ "$_has_ipt" = 1 ]; then
		printf 'mixed'
	elif [ "$_has_nft" = 1 ]; then
		printf 'nftables'
	elif [ "$_has_ipt" = 1 ]; then
		printf 'iptables'
	else
		printf 'unknown'
	fi
}

uw_firewall_backend() {
	uw_init_overrides
	case "$UW_FORCE_FIREWALL" in
		fw4|fw3|iptables|mixed|nftables)
			printf '%s' "$UW_FORCE_FIREWALL"
			return 0
			;;
	esac
	uw_firewall_detect_raw
}

uw_firewall_reload() {
	_backend=$(uw_firewall_backend)
	if [ -x /etc/init.d/firewall ]; then
		/etc/init.d/firewall reload >/dev/null 2>&1
		return $?
	fi
	case "$_backend" in
		fw4|nftables)
			if uw_cmd fw4; then fw4 reload >/dev/null 2>&1; return $?; fi
			;;
		fw3|iptables|mixed)
			if uw_cmd fw3; then fw3 reload >/dev/null 2>&1; return $?; fi
			;;
	esac
	printf 'firewall reload backend unavailable\n' >&2
	return 1
}

# -- Package manager / LuCI / theme probes ---------------------------------

uw_pkg_manager_detect_raw() {
	_apk=0
	_opkg=0
	uw_cmd apk && _apk=1
	[ -x /usr/bin/apk ] || [ -x /sbin/apk ] && _apk=1
	uw_cmd opkg && _opkg=1
	[ -x /bin/opkg ] || [ -x /usr/bin/opkg ] && _opkg=1
	if [ "$_apk" = 1 ]; then
		printf 'apk'
	elif [ "$_opkg" = 1 ]; then
		printf 'opkg'
	else
		printf 'unknown'
	fi
}

uw_pkg_manager() {
	uw_init_overrides
	case "$UW_FORCE_PKG_MANAGER" in
		apk|opkg)
			printf '%s' "$UW_FORCE_PKG_MANAGER"
			return 0
			;;
	esac
	uw_pkg_manager_detect_raw
}

uw_luci_detect_raw() {
	_ucode=0
	_lua=0
	_res=0
	uw_cmd ucode && _ucode=1
	[ -d /usr/share/ucode/luci ] && _ucode=1
	[ -d /www/luci-static/resources/view ] && _res=1
	[ -d /usr/lib/lua/luci ] || [ -d /usr/lib/luci ] && _lua=1
	if [ "$_res" = 1 ] || [ "$_ucode" = 1 ]; then
		printf 'ucode'
	elif [ "$_lua" = 1 ]; then
		printf 'lua'
	else
		printf 'unknown'
	fi
}

uw_luci_family() {
	uw_init_overrides
	case "$UW_FORCE_LUCI" in
		ucode|lua|mixed)
			printf '%s' "$UW_FORCE_LUCI"
			return 0
			;;
	esac
	uw_luci_detect_raw
}

uw_luci_theme() {
	_t=""
	if uw_uci_available; then
		_t=$(uci -q get luci.main.theme 2>/dev/null) || _t=""
		[ -n "$_t" ] || _t=$(uci -q get luci.main.mediaurlbase 2>/dev/null) || _t=""
	fi
	if [ -z "$_t" ] && [ -r /etc/config/luci ]; then
		_t=$(sed -n "s/^[[:space:]]*option[[:space:]]*theme[[:space:]]*['\"]\([^'\"]*\)['\"].*/\1/p" /etc/config/luci 2>/dev/null | head -n 1)
		[ -n "$_t" ] || _t=$(sed -n "s/^[[:space:]]*option[[:space:]]*mediaurlbase[[:space:]]*['\"]\([^'\"]*\)['\"].*/\1/p" /etc/config/luci 2>/dev/null | head -n 1)
	fi
	case "$_t" in
		*argon*) printf 'argon' ;;
		*bootstrap*) printf 'bootstrap' ;;
		*gwrt*) printf 'gwrt' ;;
		*material*) printf 'material' ;;
		*) printf '%s' "${_t:-unknown}" ;;
	esac
}

# -- Kernel module / offload probes ----------------------------------------

uw_module_builtin() {
	_m=$1
	_rel=$(uw_kernel_release)
	for _f in "/lib/modules/$_rel/modules.builtin" "/lib/modules/$_rel/modules.builtin.modinfo"; do
		[ -r "$_f" ] || continue
		if grep -Eq "(^|/)${_m}\\.ko([[:space:]:]|$)" "$_f" 2>/dev/null; then
			return 0
		fi
	done
	return 1
}

uw_module_available() {
	_m=$1
	_rel=$(uw_kernel_release)
	if [ -d "/sys/module/$_m" ] || [ -d "/sys/module/$(printf '%s' "$_m" | tr '-' '_')" ]; then
		return 0
	fi
	uw_module_builtin "$_m" && return 0
	for _f in "/lib/modules/$_rel/modules.dep" "/lib/modules/$_rel/modules.dep.bb"; do
		[ -r "$_f" ] || continue
		if grep -Eq "(^|/)${_m}\\.ko(\\.(gz|xz|zst))?([[:space:]:]|$)" "$_f" 2>/dev/null; then
			return 0
		fi
	done
	[ -d "/lib/modules/$_rel" ] || return 1
	_found=$(find "/lib/modules/$_rel" -type f -name "${_m}.ko*" 2>/dev/null | head -n 1)
	[ -n "$_found" ]
}

uw_module_loaded() {
	_m=$1
	[ -d "/sys/module/$_m" ] || [ -d "/sys/module/$(printf '%s' "$_m" | tr '-' '_')" ]
}

uw_module_status() {
	_rel=$(uw_kernel_release)
	if uw_module_loaded "$1"; then
		uw_module_builtin "$1" && printf 'builtin' || printf 'loaded'
	elif uw_module_builtin "$1"; then
		printf 'builtin'
	elif [ -d "/lib/modules/$_rel" ] && uw_module_available "$1"; then
		printf 'available'
	else
		printf 'missing'
	fi
}

uw_firewall_defaults_opt() {
	_sec=$(uw_uci_section_by_type firewall defaults)
	[ -n "$_sec" ] || _sec="@defaults[0]"
	uw_uci_get "firewall.$_sec.$1"
}

uw_offload_available_kind() {
	# Probe a small set of known OpenWrt offload implementations.
	uw_module_available nft_flow_offload && { printf 'nft-flow-offload'; return; }
	uw_module_available xt_FLOWOFFLOAD && { printf 'iptables-flow-offload'; return; }
	uw_module_available nf_flow_table && { printf 'nf_flow_table'; return; }
	printf 'unknown'
}

uw_fullcone_available() {
	uw_module_available fullconenat || uw_module_available nft_fullcone || return 1
}

# -- USB network interface discovery ---------------------------------------

uw_driver_is_usbnet() {
	case "$1" in
		usbnet|rndis_host|cdc_ncm|cdc_ether|cdc_mbim|cdc_eem|cdc_subset|\
		ipheth|asix|ax88179_178a|r8152|aqc111|smsc75xx|smsc95xx|\
		dm9601|pegasus|kaweth|mcs7830|lan78xx|rtl8150|hso|qmi_wwan)
			return 0 ;;
	esac
	return 1
}

uw_interface_driver() {
	_n=$1
	[ -d "/sys/class/net/$_n" ] || return 0
	_l=$(readlink "/sys/class/net/$_n/device/driver" 2>/dev/null)
	[ -n "$_l" ] || return 0
	printf '%s' "${_l##*/}"
}

uw_interface_read() {
	# $1 = ifname, $2 = attribute
	uw_read "/sys/class/net/$1/$2"
}

uw_interface_carrier_raw() {
	_v=$(uw_interface_read "$1" carrier | tr -d ' \r\n')
	printf '%s' "$_v"
}

uw_interface_is_usb() {
	_n=$1
	[ -d "/sys/class/net/$_n" ] || return 1
	[ "$_n" = "lo" ] && return 1
	[ "$_n" = "br-lan" ] && return 1
	_drv=$(uw_interface_driver "$_n")
	if uw_driver_is_usbnet "$_drv"; then
		return 0
	fi
	_l=$(readlink -f "/sys/class/net/$_n/device" 2>/dev/null)
	case "$_l" in
		*/usb*) return 0 ;;
	esac
	return 1
}

uw_interface_is_bridge_or_slave() {
	_n=$1
	[ -d "/sys/class/net/$_n/bridge" ] && return 0
	[ -e "/sys/class/net/$_n/master" ] && return 0
	return 1
}

uw_validate_ifname() {
	_n=$1
	[ -n "$_n" ] || return 1
	[ ${#_n} -le 15 ] || return 1
	case "$_n" in
		*[!A-Za-z0-9_.:-]*) return 1 ;;
		lo|br-lan|br-*|lan*|wan|wan6) return 1 ;;
	esac
	return 0
}

uw_usb_iface_names() {
	# Sorted glob order, excluding loopback and bridges.
	for _d in /sys/class/net/*; do
		[ -d "$_d" ] || continue
		_n=${_d##*/}
		[ "$_n" = "lo" ] && continue
		uw_interface_is_usb "$_n" || continue
		printf '%s\n' "$_n"
	done
}

uw_resolve_ifname() {
	# Compile-time force wins when valid.  An explicit argument is honored
	# when the netdev exists; if it is the configured/default name and that
	# device is absent (Android usb0 -> iPhone eth1 etc), fall back to the
	# first detected USB net interface.  Empty argument prefers the configured
	# interface when present, then any detected USB interface.
	uw_init_overrides
	if [ -n "$UW_FORCE_IFNAME" ] && uw_validate_ifname "$UW_FORCE_IFNAME"; then
		printf '%s' "$UW_FORCE_IFNAME"
		return 0
	fi
	_cfg=$(uw_cfg_get ifname "$USBWAN_DEFAULT_IFNAME")
	_first=$(uw_usb_iface_names | head -n 1)
	_req=$1
	if [ -n "$_req" ]; then
		if [ -d "/sys/class/net/$_req" ]; then
			printf '%s' "$_req"
			return 0
		fi
		if [ -n "$_first" ] && { [ "$_req" = "$_cfg" ] || [ "$_req" = "$USBWAN_DEFAULT_IFNAME" ]; }; then
			printf '%s' "$_first"
			return 0
		fi
		printf '%s' "$_req"
		return 0
	fi
	if [ -n "$_cfg" ] && [ -d "/sys/class/net/$_cfg" ]; then
		printf '%s' "$_cfg"
		return 0
	fi
	if [ -n "$_first" ]; then
		printf '%s' "$_first"
		return 0
	fi
	printf '%s' "${_cfg:-$USBWAN_DEFAULT_IFNAME}"
}

uw_iface_in_use_by_other() {
	# Reject stealing an existing non-usbwan UCI interface's device.
	_n=$1
	_managed=$2
	_lines=$(uw_uci_show network)
	while IFS= read -r _line; do
		case "$_line" in
			network.*.device=*)
				_l=${_line#network.}
				_s=${_l%%.device=*}
				_v=${_l#*.device=}
				_v=${_v#\'}; _v=${_v%\'}
				_v=${_v#\"}; _v=${_v%\"}
				if [ "$_v" = "$_n" ] && [ "$_s" != "$_managed" ]; then
					return 0
				fi
				;;
		esac
	done <<EOF
$_lines
EOF
	return 1
}

# -- Route / address / DNS probes ------------------------------------------

uw_ip_available() {
	uw_cmd ip
}

uw_ip_json_defaults() {
	# Emit newline-separated records: family|via|dev|metric
	if ! uw_ip_available; then
		return 0
	fi
	for _fam in 4 6; do
		ip -"$_fam" route show default 2>/dev/null | awk -v fam="$_fam" '
			{
				via="-"; dev="-"; metric="0";
				for (i = 1; i <= NF; i++) {
					if ($i == "via" && (i + 1) <= NF) via = $(i + 1);
					else if ($i == "dev" && (i + 1) <= NF) dev = $(i + 1);
					else if ($i == "metric" && (i + 1) <= NF) metric = $(i + 1);
				}
				if (metric !~ /^[0-9]+$/) metric = "0";
				printf "%s|%s|%s|%s\n", fam, via, dev, metric;
			}
		'
	done
}

uw_default_metric_for() {
	# $1 = target ifname; $2 = explicit metric (empty = auto).
	_metric=$2
	if [ -n "$_metric" ]; then
		case "$_metric" in
			''|*[!0-9]*) return 1 ;;
		esac
		[ "$_metric" -le 65535 ] 2>/dev/null || return 1
		printf '%s' "$_metric"
		return 0
	fi
	_min=""
	uw_ensure_run_dir || true
	uw_ip_json_defaults | while IFS='|' read -r _fam _via _dev _m; do
		[ "$_dev" = "$1" ] && continue
		case "$_m" in ''|*[!0-9]*) _m=0 ;; esac
		printf '%s\n' "$_m"
	done > "$USBWAN_RUN_DIR/.metrics.$$" 2>/dev/null || true
	if [ -s "$USBWAN_RUN_DIR/.metrics.$$" ]; then
		_min=$(sort -n "$USBWAN_RUN_DIR/.metrics.$$" 2>/dev/null | head -n 1)
	fi
	rm -f "$USBWAN_RUN_DIR/.metrics.$$"
	if [ -z "$_min" ]; then
		printf '10'
	elif [ "$_min" -gt 0 ] 2>/dev/null; then
		printf '%s' "$((_min - 1))"
	else
		printf '0'
	fi
}

uw_interface_ipv4() {
	_n=$1
	if ! uw_ip_available; then
		return 0
	fi
	ip -4 -o addr show dev "$_n" scope global 2>/dev/null | awk '
		{
			for (i = 1; i <= NF; i++)
				if ($i == "inet" && (i + 1) <= NF) { print $(i + 1); exit }
		}
	' | head -n 1
}

uw_prefix_to_netmask() {
	awk -v p="$1" 'BEGIN {
		if (p < 0 || p > 32) { print "-"; exit }
		m = 0;
		for (i = 0; i < p; i++) m += 2 ^ (31 - i);
		printf "%d.%d.%d.%d\n", int(m / 16777216) % 256, int(m / 65536) % 256, int(m / 256) % 256, m % 256;
	}'
}

uw_route_gateway_for() {
	_n=$1
	uw_ip_json_defaults | while IFS='|' read -r _fam _via _dev _m; do
		[ "$_fam" = "4" ] && [ "$_dev" = "$_n" ] && [ "$_via" != "-" ] && {
			printf '%s' "$_via"
			break
		}
	done
}

uw_route_metric_for() {
	_n=$1
	uw_ip_json_defaults | while IFS='|' read -r _fam _via _dev _m; do
		[ "$_fam" = "4" ] && [ "$_dev" = "$_n" ] && {
			printf '%s' "$_m"
			break
		}
	done
}

uw_run_timeout() {
	_t=$1
	shift
	if uw_cmd timeout; then
		timeout "$_t" "$@"
	elif [ -x /usr/bin/timeout ]; then
		/usr/bin/timeout "$_t" "$@"
	else
		"$@"
	fi
}

uw_ping_test() {
	_t=$1
	uw_cmd ping || return 2
	uw_run_timeout 5 ping -c 1 -W 2 "$_t" >/dev/null 2>&1
}

uw_dns_test() {
	_d=${1:-$USBWAN_DEFAULT_DNS_NAME}
	uw_cmd nslookup || return 2
	_out=$(uw_run_timeout 6 nslookup "$_d" 2>&1)
	_rc=$?
	[ "$_rc" = 0 ] || return 1
	case "$_out" in
		*"can't find"*|*"NXDOMAIN"*|*"No answer"*) return 1 ;;
	esac
	return 0
}

# -- NAT / firewall status --------------------------------------------------

uw_nat_status_json_fields() {
	# Emits key=value fields; zone is the zone option name (normally "wan"),
	# not the UCI anonymous section index.  No firewall rules are modified.
	_zsec=$(uw_find_wan_zone)
	_zone=""
	[ -n "$_zsec" ] && _zone=$(uw_uci_get "firewall.$_zsec.name")
	_backend=$(uw_firewall_backend)
	_masq=""
	_active="unknown"
	if [ -n "$_zsec" ]; then
		_masq=$(uw_firewall_zone_masq "$_zsec")
	fi
	case "$_zone" in
		''|*[!A-Za-z0-9_.-]*) _zone_valid=0 ;;
		*) _zone_valid=1 ;;
	esac
	case "$_backend" in
		fw4|nftables)
			if uw_cmd nft && [ "$_zone_valid" = 1 ]; then
				if nft list chain inet fw4 "srcnat_${_zone}" 2>/dev/null | grep -q masquerade; then
					_active="true"
				elif nft list chain inet fw4 "srcnat_${_zone}" >/dev/null 2>&1; then
					_active="false"
				fi
			fi
			;;
		fw3|iptables|mixed)
			if uw_cmd iptables && [ "$_zone_valid" = 1 ]; then
				if iptables -t nat -S "postrouting_${_zone}" 2>/dev/null | grep -q MASQUERADE; then
					_active="true"
				elif iptables -t nat -S "postrouting_${_zone}" >/dev/null 2>&1; then
					_active="false"
				fi
			fi
			;;
	esac
	printf 'zone=%s\nmasq=%s\nbackend=%s\nactive=%s\n' "$_zone" "$_masq" "$_backend" "$_active"
}

# -- Backup / restore / errors ---------------------------------------------

uw_backup_prune() {
	[ -d "$USBWAN_BACKUPS_DIR" ] || return 0
	_n=0
	for _d in $(ls -1dt "$USBWAN_BACKUPS_DIR"/* 2>/dev/null); do
		[ -d "$_d" ] || continue
		_n=$((_n + 1))
		if [ "$_n" -gt 5 ]; then
			rm -rf "$_d"
		fi
	done
	# Bound /tmp usage from our own directory (never remove current state).
	_kb=$(du -sk "$USBWAN_RUN_DIR" 2>/dev/null | awk '{print $1}')
	if [ -n "$_kb" ] && [ "$_kb" -gt 2048 ]; then
		_n=1
		for _d in $(ls -1dt "$USBWAN_BACKUPS_DIR"/* 2>/dev/null); do
			[ -d "$_d" ] || continue
			if [ "$_n" -ge 2 ]; then rm -rf "$_d"; fi
			_n=$((_n + 1))
		done
	fi
}

uw_backup_create() {
	uw_ensure_run_dir || return 1
	mkdir -p "$USBWAN_BACKUPS_DIR" 2>/dev/null || return 1
	chmod 700 "$USBWAN_BACKUPS_DIR" 2>/dev/null || true
	_id=$(date +%Y%m%d-%H%M%S 2>/dev/null)
	[ -n "$_id" ] || _id=$(date +%s 2>/dev/null)
	_dir="$USBWAN_BACKUPS_DIR/$_id"
	[ -e "$_dir" ] && _dir="${_dir}-$$"
	( umask 077; mkdir -p "$_dir" ) || return 1
	chmod 700 "$_dir" 2>/dev/null || true
	( umask 077; : > "$_dir/configs.list" ) || return 1
	# Required full UCI export.  It may contain configuration values; keep it
	# root-only in RAM and never print or return its contents.  A failed export
	# aborts the operation before any UCI write.
	if uw_uci_available; then
		( umask 077; uci export > "$_dir/uci-export.txt" 2>/dev/null ) || return 1
		[ -s "$_dir/uci-export.txt" ] || return 1
		chmod 600 "$_dir/uci-export.txt" 2>/dev/null || true
	fi
	for _cfg in network firewall dhcp gwrt usbwan; do
		if [ -f "/etc/config/$_cfg" ]; then
			( umask 077; cp -p "/etc/config/$_cfg" "$_dir/$_cfg" ) || return 1
			chmod 600 "$_dir/$_cfg" 2>/dev/null || true
			printf '%s\n' "$_cfg" >> "$_dir/configs.list"
		fi
	done
	UW_BACKUP_DIR="$_dir"
	printf '%s\n' "$_dir" > "$USBWAN_RUN_DIR/backup.current" 2>/dev/null || true
	chmod 600 "$USBWAN_RUN_DIR/backup.current" 2>/dev/null || true
	uw_backup_prune
	return 0
}

uw_backup_restore() {
	_dir=$1
	[ -n "$_dir" ] || _dir=$(uw_read "$USBWAN_RUN_DIR/backup.current")
	_dir=$(uw_trim "$_dir")
	[ -n "$_dir" ] && [ -d "$_dir" ] || return 1
	for _cfg in network firewall dhcp gwrt usbwan; do
		uw_uci_revert "$_cfg"
	done
	_restored=0
	while IFS= read -r _cfg; do
		[ -n "$_cfg" ] || continue
		[ -f "$_dir/$_cfg" ] || continue
		( umask 077; cp "$_dir/$_cfg" "/etc/config/$_cfg" ) || return 1
		_restored=1
	done < "$_dir/configs.list"
	# If a config was created by this plugin and did not exist in the
	# snapshot, remove it on rollback.
	for _cfg in network firewall dhcp gwrt usbwan; do
		if [ -f "/etc/config/$_cfg" ] && ! grep -qx "$_cfg" "$_dir/configs.list" 2>/dev/null; then
			case "$_cfg" in
				usbwan) rm -f "/etc/config/usbwan" ;;
			esac
		fi
	done
	[ "$_restored" = 1 ] || return 0
	return 0
}

uw_reload_all() {
	[ -x /etc/init.d/network ] && /etc/init.d/network reload >/dev/null 2>&1 || true
	uw_firewall_reload || true
}

uw_set_error() {
	uw_ensure_run_dir || return 0
	printf '%s\n' "$(uw_short_text "$1")" > "$USBWAN_ERROR_FILE" 2>/dev/null || true
	date +%s > "$USBWAN_RUN_DIR/last_error_ts" 2>/dev/null || true
	chmod 600 "$USBWAN_ERROR_FILE" 2>/dev/null || true
}

uw_clear_error() {
	rm -f "$USBWAN_ERROR_FILE" "$USBWAN_RUN_DIR/last_error_ts" 2>/dev/null || true
}

uw_last_error() {
	uw_read "$USBWAN_ERROR_FILE" | head -n 1
}

uw_last_error_ts() {
	uw_read "$USBWAN_RUN_DIR/last_error_ts" | head -n 1
}

uw_write_state() {
	# Bounded key=value status cache, never contains credentials.
	uw_ensure_run_dir || return 0
	( umask 077; {
		printf 'updated_at=%s\n' "$(date +%s 2>/dev/null)"
		printf 'ifname=%s\n' "$(uw_short_text "$1")"
		printf 'iface=%s\n' "$(uw_short_text "$2")"
		printf 'metric=%s\n' "$(uw_short_text "$3")"
		printf 'last_result=%s\n' "$(uw_short_text "$4")"
	} > "$USBWAN_STATE_FILE" ) 2>/dev/null || true
	chmod 600 "$USBWAN_STATE_FILE" 2>/dev/null || true
}

uw_state_get() {
	[ -r "$USBWAN_STATE_FILE" ] || return 0
	awk -v k="$1" -F= '$1 == k { print substr($0, length(k) + 2); exit }' "$USBWAN_STATE_FILE" 2>/dev/null
}

# -- DNS config conflict guard ---------------------------------------------

uw_dns_keyword_normalize() {
	# Lowercase, trim, turn UCI underscores into dnsmasq hyphens.
	printf '%s' "$1" | tr 'A-Z' 'a-z' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/_/-/g'
}

uw_dns_gen_keywords() {
	# Prefer actual UCI-generated dnsmasq config files.  Only when none exist
	# fall back to extracting option names from dnsmasq UCI sections.
	_found=0
	for _f in /var/etc/dnsmasq.conf.* /tmp/etc/dnsmasq.conf.* /var/etc/dnsmasq.conf /tmp/etc/dnsmasq.conf; do
		[ -r "$_f" ] || continue
		_found=1
		awk '
			/^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
			{
				line = $0;
				sub(/^[[:space:]]+/, "", line);
				sub(/[=[:space:]].*$/, "", line);
				if (line != "") print line;
			}
		' "$_f" 2>/dev/null
	done
	[ "$_found" = 1 ] && return 0
	if uw_uci_available; then
		uci -q show dhcp 2>/dev/null | awk '
			/^dhcp\./ {
				line = $0;
				sub(/^dhcp\./, "", line);
				eq = index(line, "=");
				if (eq > 0) {
					left = substr(line, 1, eq - 1);
					right = substr(line, eq + 1);
					dot = index(left, ".");
					if (dot == 0) {
						types[left] = right;
					} else {
						sec = substr(left, 1, dot - 1);
						opt = substr(left, dot + 1);
						if (types[sec] == "dnsmasq" && opt != "instance" && opt != "name")
							print opt;
					}
				}
			}
		' 2>/dev/null
	fi
}

uw_dns_conflict_name() {
	# Prints the first keyword present in both /etc/dnsmasq.conf and an
	# OpenWrt UCI-generated dnsmasq config (or UCI option fallback).
	uw_ensure_run_dir || true
	[ -r /etc/dnsmasq.conf ] || return 0
	# Prefer the shared GWRT guard, which knows which dnsmasq keywords are
	# intentionally repeatable (address/server/log-queries/...).
	_guard="${USBWAN_DNS_GUARD:-/usr/libexec/gwrt-dnsmasq-conf-guard}"
	if [ -x "$_guard" ]; then
		_err=$("$_guard" check-candidate /etc/dnsmasq.conf 2>&1 >/dev/null)
		_rc=$?
		if [ "$_rc" = 0 ]; then
			return 0
		elif [ "$_rc" = 1 ]; then
			printf '%s' "$_err" | sed -n 's/.*duplicate dnsmasq keyword \([^: ]*\):.*/\1/p' | head -n 1
			return 0
		fi
	fi
	_kw_file="$USBWAN_RUN_DIR/.dns-kw-user.$$"
	_kw_gen="$USBWAN_RUN_DIR/.dns-kw-gen.$$"
	awk '
		/^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
		{
			line = $0;
			sub(/^[[:space:]]+/, "", line);
			sub(/[=[:space:]].*$/, "", line);
			if (line != "") print tolower(line);
		}
	' /etc/dnsmasq.conf 2>/dev/null | sed 's/_/-/g' | sort -u > "$_kw_file"
	uw_dns_gen_keywords | tr 'A-Z' 'a-z' \
		| sed 's/^[[:space:]]*//; s/[[:space:]]*$//; s/_/-/g' \
		| sed 's/^logfacility$/log-facility/; s/^confdir$/conf-dir/; s/^resolvfile$/resolv-file/; s/^serversfile$/servers-file/; s/^addnhosts$/addn-hosts/' \
		| sort -u > "$_kw_gen"
	_conflict=""
	if [ -s "$_kw_file" ] && [ -s "$_kw_gen" ]; then
		_conflict=$(awk 'NR==FNR { a[$0]=1; next } a[$0] { print $0; exit }' "$_kw_gen" "$_kw_file")
	fi
	rm -f "$_kw_file" "$_kw_gen"
	[ -n "$_conflict" ] && printf '%s' "$_conflict"
	return 0
}

uw_check_dnsmasq_conflict() {
	uw_ensure_run_dir || true
	_kw=$(uw_dns_conflict_name)
	if [ -n "$_kw" ]; then
		uw_set_error "dnsmasq 配置关键字冲突：$_kw（请先处理 /etc/dnsmasq.conf 与 UCI dnsmasq 配置，未修改任何网络设置）"
		printf '%s' "$_kw" > "$USBWAN_RUN_DIR/dns_conflict_keyword" 2>/dev/null || true
		chmod 600 "$USBWAN_RUN_DIR/dns_conflict_keyword" 2>/dev/null || true
		return 1
	fi
	rm -f "$USBWAN_RUN_DIR/dns_conflict_keyword" 2>/dev/null || true
	return 0
}

# -- Validate / rollback / enable / disable --------------------------------

uw_validate_link() {
	_dev=$1
	_iface=$2
	_ok=1
	_gw=$(uw_route_gateway_for "$_dev")
	_addr=$(uw_interface_ipv4 "$_dev")
	_gw_ok=0; _uplink_ok=0; _dns_ok=0
	if [ -n "$_gw" ]; then
		uw_ping_test "$_gw" && _gw_ok=1
	fi
	uw_ping_test "$USBWAN_NAT_TEST_IP" && _uplink_ok=1
	uw_dns_test "$USBWAN_DEFAULT_DNS_NAME" && _dns_ok=1
	if [ "$_gw_ok" = 1 ] && [ "$_uplink_ok" = 1 ] && [ "$_dns_ok" = 1 ]; then
		_ok=1
	else
		_ok=0
	fi
	printf '%s\n' "gw=${_gw:-}" "addr=${_addr:-}" "gw_ok=$_gw_ok" "uplink_ok=$_uplink_ok" "dns_ok=$_dns_ok" "ok=$_ok"
}

uw_enable() {
	_req_ifname=$1
	_req_metric=$2
	_iface=$(uw_cfg_get iface "$USBWAN_DEFAULT_IFACE")
	[ -n "$_iface" ] || _iface="$USBWAN_DEFAULT_IFACE"
	ifname=$(uw_resolve_ifname "$_req_ifname")
	if ! uw_validate_ifname "$ifname"; then
		uw_set_error "ifname 非法（需 1..15 位字母/数字/._-，且不能是 lo/br-lan/lan*/wan）"
		printf '{"ok":false,"error":"ifname 非法","rolled_back":false}\n'
		return 1
	fi
	if ! uw_validate_ifname "$_iface"; then
		uw_set_error "配置的 interface 名非法"
		printf '{"ok":false,"error":"interface 名非法","rolled_back":false}\n'
		return 1
	fi
	# Preflight: USB device existence / carrier / bridge / conflict checks.
	if ! [ -d "/sys/class/net/$ifname" ]; then
		uw_set_error "未检测到 USB 网络设备：/sys/class/net/$ifname 不存在"
		printf '{"ok":false,"error":"未检测到 USB 网络设备","ifname":%s,"rolled_back":false}\n' "$(uw_json_str "$ifname")"
		return 1
	fi
	if ! uw_interface_is_usb "$ifname"; then
		uw_set_error "接口 $ifname 不是 USB 网络接口"
		printf '{"ok":false,"error":"接口不是 USB 网络接口","ifname":%s,"rolled_back":false}\n' "$(uw_json_str "$ifname")"
		return 1
	fi
	if uw_interface_is_bridge_or_slave "$ifname"; then
		uw_set_error "接口 $ifname 属于桥/从接口，拒绝将其作为 USB WAN"
		printf '{"ok":false,"error":"接口属于桥或从接口","rolled_back":false}\n'
		return 1
	fi
	if uw_iface_in_use_by_other "$ifname" "$_iface"; then
		uw_set_error "接口 $ifname 已被其它网络接口占用"
		printf '{"ok":false,"error":"接口已被其它网络接口占用","rolled_back":false}\n'
		return 1
	fi
	_carrier=$(uw_interface_carrier_raw "$ifname")
	if [ "$_carrier" != "1" ]; then
		# Android RNDIS/CDC and iPhone ipheth keep carrier unreadable/off
		# until the netdev is opened.  Bring the link up (non-persistent,
		# before any UCI write) and wait briefly for the phone link; restore
		# the original down state if carrier never comes up.
		_was_down=0
		case "$(uw_interface_read "$ifname" operstate | tr -d ' \r\n')" in
			down|lowerlayerdown|notpresent) _was_down=1 ;;
		esac
		uw_cmd ip && ip link set dev "$ifname" up >/dev/null 2>&1 || true
		_i=0
		while [ "$_i" -lt 5 ]; do
			_carrier=$(uw_interface_carrier_raw "$ifname")
			[ "$_carrier" = "1" ] && break
			sleep 1
			_i=$((_i + 1))
		done
		if [ "$_carrier" != "1" ] && [ "$_was_down" = 1 ]; then
			uw_cmd ip && ip link set dev "$ifname" down >/dev/null 2>&1 || true
		fi
	fi
	if [ "$_carrier" != "1" ]; then
		uw_set_error "USB 接口 $ifname 无 carrier（未连接或未开启 USB 共享）"
		printf '{"ok":false,"error":"USB 接口无 carrier","ifname":%s,"carrier":%s,"rolled_back":false}\n' "$(uw_json_str "$ifname")" "$(uw_json_str "$_carrier")"
		return 1
	fi
	# Existing network.usbwan conflict guard.
	if uw_uci_available && uci -q get "network.$_iface" >/dev/null 2>&1; then
		_marker=$(uci -q get "network.$_iface.usbwan_managed" 2>/dev/null) || _marker=""
		if [ "$_marker" != "1" ]; then
			uw_set_error "network.$_iface 已存在且不是本插件管理，拒绝覆盖"
			printf '{"ok":false,"error":"network.%s 已存在且非插件管理","rolled_back":false}\n' "$_iface"
			return 1
		fi
	fi
	_zone=$(uw_find_wan_zone)
	if [ -z "$_zone" ]; then
		uw_set_error "未找到 firewall zone name=wan"
		printf '{"ok":false,"error":"未找到 wan 防火墙 zone","rolled_back":false}\n'
		return 1
	fi
	if ! uw_check_dnsmasq_conflict; then
		_msg="$(uw_last_error)"
		printf '{"ok":false,"error":%s,"rolled_back":false}\n' "$(uw_json_str "${_msg:-dnsmasq 配置关键字冲突}")"
		return 1
	fi
	metric=$(uw_default_metric_for "$ifname" "$_req_metric") || {
		uw_set_error "metric 参数非法（应为 0..65535 的整数）"
		printf '{"ok":false,"error":"metric 参数非法","rolled_back":false}\n'
		return 1
	}
	_already_enabled=0
	if uw_uci_available && [ "$(uw_cfg_get enabled 0)" = "1" ] && \
		[ "$(uci -q get "network.$_iface.device" 2>/dev/null)" = "$ifname" ] && \
		[ "$(uci -q get "network.$_iface.proto" 2>/dev/null)" = "dhcp" ] && \
		[ "$(uci -q get "network.$_iface.metric" 2>/dev/null)" = "$metric" ] && \
		[ "$(uci -q get "network.$_iface.sendclientid" 2>/dev/null)" = "auto" ]; then
		_was_member=0
		for _wm in $(uw_firewall_zone_list "$_zone"); do
			[ "$_wm" = "$_iface" ] && _was_member=1
		done
		[ "$_was_member" = 1 ] && _already_enabled=1
	fi
	# Create root-only RAM snapshot before the first write.
	if ! uw_backup_create; then
		uw_set_error "创建配置备份失败，未修改配置"
		printf '{"ok":false,"error":"创建配置备份失败","rolled_back":false}\n'
		return 1
	fi
	_snapshot="$UW_BACKUP_DIR"
	_fail_rollback() {
		_reason=$1
		uw_backup_restore "$_snapshot" >/dev/null 2>&1 || true
		uw_reload_all
		uw_set_error "$_reason"
		uw_cfg_set_runtime enabled '0'
		uw_uci_commit usbwan || true
		uw_ensure_run_dir
		printf '%s\n' "$_snapshot" > "$USBWAN_RUN_DIR/last_rollback_snapshot" 2>/dev/null || true
		chmod 600 "$USBWAN_RUN_DIR/last_rollback_snapshot" 2>/dev/null || true
	}
	# Apply network interface UCI (idempotent values).
	if ! uw_uci_available; then
		_fail_rollback "uci 不可用"
		printf '{"ok":false,"error":"uci 不可用","rolled_back":true}\n'
		return 1
	fi
	uci -q set "network.$_iface=interface" 2>/dev/null || { _fail_rollback "写入 network.$_iface 失败"; printf '{"ok":false,"error":"写入网络接口失败","rolled_back":true}\n'; return 1; }
	uci -q set "network.$_iface.proto=dhcp" 2>/dev/null || true
	uci -q set "network.$_iface.device=$ifname" 2>/dev/null || true
	uci -q set "network.$_iface.sendclientid=auto" 2>/dev/null || true
	uci -q set "network.$_iface.metric=$metric" 2>/dev/null || true
	uci -q set "network.$_iface.auto=1" 2>/dev/null || true
	uci -q set "network.$_iface.usbwan_managed=1" 2>/dev/null || true
	# Fixed fallback DNS: USB tethering DHCP DNS is unstable or briefly absent
	# during reconnects; do not let resolv.conf.auto go empty.
	uci -q set "network.$_iface.peerdns=0" 2>/dev/null || true
	_dns_cur=$(uci -q get "network.$_iface.dns" 2>/dev/null) || _dns_cur=""
	for _dns in 223.5.5.5 119.29.29.29; do
		case " $_dns_cur " in
			*" $_dns "*) ;;
			*)
				uci -q add_list "network.$_iface.dns=$_dns" 2>/dev/null || \
					uci -q set "network.$_iface.dns=${_dns_cur:+$_dns_cur }$_dns" 2>/dev/null || true
				_dns_cur="${_dns_cur:+$_dns_cur }$_dns"
				;;
		esac
	done
	if ! uci -q commit network >/dev/null 2>&1; then
		_fail_rollback "提交 network 配置失败"
		printf '{"ok":false,"error":"提交 network 配置失败","rolled_back":true}\n'
		return 1
	fi
	# Firewall: append to existing wan zone's network list only if absent.
	_member=0
	for _m in $(uw_firewall_zone_list "$_zone"); do
		[ "$_m" = "$_iface" ] && _member=1
	done
	if [ "$_member" = 0 ]; then
		if ! uci -q add_list "firewall.$_zone.network=$_iface" 2>/dev/null; then
			# BusyBox uci older versions may not support add_list.
			_old=$(uw_firewall_zone_list "$_zone")
			uci -q set "firewall.$_zone.network=${_old:+$_old }$_iface" 2>/dev/null || {
				_fail_rollback "写入 firewall wan zone 失败"
				printf '{"ok":false,"error":"写入防火墙失败","rolled_back":true}\n'
				return 1
			}
		fi
	fi
	if ! uci -q commit firewall >/dev/null 2>&1; then
		_fail_rollback "提交 firewall 配置失败"
		printf '{"ok":false,"error":"提交 firewall 配置失败","rolled_back":true}\n'
		return 1
	fi
	# Save plugin state in /etc/config/usbwan (no secrets).
	uci -q set usbwan.global.enabled=1 2>/dev/null || true
	uci -q set "usbwan.global.ifname=$ifname" 2>/dev/null || true
	uci -q set "usbwan.global.iface=$_iface" 2>/dev/null || true
	[ -n "$_req_metric" ] && uci -q set "usbwan.global.metric=$_req_metric" 2>/dev/null || uci -q set usbwan.global.metric='' 2>/dev/null || true
	uci -q set "usbwan.global.driver=$(uw_interface_driver "$ifname")" 2>/dev/null || true
	uci -q commit usbwan >/dev/null 2>&1 || true
	# Reload network and firewall.
	if ! /etc/init.d/network reload >/dev/null 2>&1; then
		_fail_rollback "network reload 失败"
		printf '{"ok":false,"error":"network reload 失败","rolled_back":true}\n'
		return 1
	fi
	if ! uw_firewall_reload; then
		_fail_rollback "firewall reload 失败"
		printf '{"ok":false,"error":"firewall reload 失败","rolled_back":true}\n'
		return 1
	fi
	# Wait for DHCP address/default route with a bounded loop; no hotplug
	# polling daemon is installed, this is only the synchronous verification.
	_i=0
	while [ "$_i" -lt 12 ]; do
		_addr=$(uw_interface_ipv4 "$ifname")
		[ -n "$_addr" ] && [ -n "$(uw_route_gateway_for "$ifname")" ] && break
		sleep 1
		_i=$((_i + 1))
	done
	_val=$(uw_validate_link "$ifname" "$_iface")
	_gw_ok=0; _up_ok=0; _dns_ok=0; _all_ok=0
	# Parse key=value lines without eval.
	_gw=""; _addr=""
	_gw_ok=$(printf '%s\n' "$_val" | awk -F= '$1=="gw_ok"{print $2}')
	_up_ok=$(printf '%s\n' "$_val" | awk -F= '$1=="uplink_ok"{print $2}')
	_dns_ok=$(printf '%s\n' "$_val" | awk -F= '$1=="dns_ok"{print $2}')
	_addr=$(printf '%s\n' "$_val" | awk -F= '$1=="addr"{print $2}')
	_gw=$(printf '%s\n' "$_val" | awk -F= '$1=="gw"{print $2}')
	if [ "$_gw_ok" != 1 ] || [ "$_up_ok" != 1 ] || [ "$_dns_ok" != 1 ]; then
		_reason="链路验证失败"
		[ -z "$_addr" ] && _reason="未获得 IPv4 地址（DHCP 超时）"
		[ "$_gw_ok" != 1 ] && [ -n "$_addr" ] && _reason="ping 网关失败"
		[ "$_up_ok" != 1 ] && [ -n "$_addr" ] && _reason="ping 223.5.5.5 失败"
		[ "$_dns_ok" != 1 ] && [ -n "$_addr" ] && _reason="DNS 解析自检失败"
		_fail_rollback "$_reason"
		printf '{"ok":false,"error":%s,"rolled_back":true,"ifname":%s,"metric":%s,"gateway":%s,"ipv4":%s,"checks":{"gateway_ping":%s,"uplink_ping":%s,"dns":%s},"snapshot":%s}\n' \
			"$(uw_json_str "$_reason")" "$(uw_json_str "$ifname")" "$(uw_json_str "$metric")" \
			"$(uw_json_str "$_gw")" "$(uw_json_str "$_addr")" \
			"$(uw_bool "$_gw_ok")" "$(uw_bool "$_up_ok")" "$(uw_bool "$_dns_ok")" "$(uw_json_str "$_snapshot")"
		return 1
	fi
	uw_clear_error
	uw_write_state "$ifname" "$_iface" "$metric" "enabled" || true
	uw_cfg_set_runtime last_ifname "$ifname" || true
	uw_cfg_set_runtime last_metric "$metric" || true
	uw_cfg_set_runtime last_driver "$(uw_interface_driver "$ifname")" || true
	uw_cfg_set_runtime last_gateway "$_gw" || true
	uw_cfg_set_runtime last_ipv4 "$_addr" || true
	uw_uci_commit usbwan || true
	printf '{"ok":true,"message":"USB WAN 已启用","already_enabled":%s,"ifname":%s,"iface":%s,"metric":%s,"gateway":%s,"ipv4":%s,"snapshot":%s,"checks":{"gateway_ping":true,"uplink_ping":true,"dns":true}}\n' \
		"$(uw_bool "$_already_enabled")" "$(uw_json_str "$ifname")" "$(uw_json_str "$_iface")" "$(uw_json_str "$metric")" \
		"$(uw_json_str "$_gw")" "$(uw_json_str "$_addr")" "$(uw_json_str "$_snapshot")"
	return 0
}

uw_disable() {
	_iface=$(uw_cfg_get iface "$USBWAN_DEFAULT_IFACE")
	[ -n "$_iface" ] || _iface="$USBWAN_DEFAULT_IFACE"
	_zone=$(uw_find_wan_zone)
	if ! uw_backup_create; then
		uw_set_error "创建配置备份失败，未修改配置"
		printf '{"ok":false,"error":"创建配置备份失败","rolled_back":false}\n'
		return 1
	fi
	_snapshot="$UW_BACKUP_DIR"
	_changed=0
	if uw_uci_available; then
		if uci -q get "network.$_iface" >/dev/null 2>&1; then
			uci -q delete "network.$_iface" 2>/dev/null || true
			_changed=1
		fi
		if [ -n "$_zone" ] && uw_uci_get "firewall.$_zone" >/dev/null 2>&1; then
			_old=$(uw_firewall_zone_list "$_zone")
			_new=""
			for _m in $_old; do
				[ "$_m" = "$_iface" ] && { _changed=1; continue; }
				_new="${_new:+$_new }$_m"
			done
			if [ "$_changed" = 1 ]; then
				uci -q delete "firewall.$_zone.network" 2>/dev/null || true
				for _m in $_new; do
					uci -q add_list "firewall.$_zone.network=$_m" 2>/dev/null || \
						uci -q set "firewall.$_zone.network=${_new}" 2>/dev/null || true
				done
			fi
		fi
		uci -q set usbwan.global.enabled=0 2>/dev/null || true
		uci -q set usbwan.global.metric='' 2>/dev/null || true
		for _opt in driver last_ifname last_metric last_driver last_gateway last_ipv4; do
			uci -q delete "usbwan.global.$_opt" 2>/dev/null || true
		done
		uci -q commit network >/dev/null 2>&1 || true
		uci -q commit firewall >/dev/null 2>&1 || true
		uci -q commit usbwan >/dev/null 2>&1 || true
	fi
	uw_reload_all
	rm -f "$USBWAN_STATE_FILE" "$USBWAN_RUN_DIR/.validate."* 2>/dev/null || true
	uw_clear_error
	uw_ensure_run_dir
	rm -f "$USBWAN_HOTPLUG_FILE" 2>/dev/null || true
	printf '{"ok":true,"message":"USB WAN 已禁用","changed":%s,"iface":%s,"snapshot":%s}\n' \
		"$(uw_bool "$_changed")" "$(uw_json_str "$_iface")" "$(uw_json_str "$_snapshot")"
	return 0
}

# -- Conflict keyword helper used before JSON quoting exists ----------------
# Callers that need a JSON string escape can define uw_json_str; the small
# helper below is also available to selftest/ctl without extra dependencies.

uw_hotplug_record() {
	# $1 = action, $2 = interface from hotplug environment
	uw_ensure_run_dir || return 0
	[ -n "$1" ] || return 0
	( umask 077; {
		printf 'time=%s\n' "$(date +%s 2>/dev/null)"
		printf 'action=%s\n' "$(uw_short_text "$1")"
		printf 'interface=%s\n' "$(uw_short_text "$2")"
	} > "$USBWAN_HOTPLUG_FILE" ) 2>/dev/null || true
	chmod 600 "$USBWAN_HOTPLUG_FILE" 2>/dev/null || true
}
