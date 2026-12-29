#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Self-test: ifname/carrier/DHCP/metric/NAT/DNS and link reachability.
# Prints PASS/FAIL per check and exits 0 only when all checks pass.
SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$SELF_DIR/usbwan-lib.sh"
. "$SELF_DIR/usbwan-json.sh"

_ok=1
pass() { printf 'PASS: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; _ok=0; }

_iface=$(uw_cfg_get iface "$USBWAN_DEFAULT_IFACE")
[ -n "$_iface" ] || _iface="$USBWAN_DEFAULT_IFACE"
_cfg_enabled=$(uw_cfg_get enabled '0')
_net_dev=""
if uw_uci_available && uci -q get "network.$_iface" >/dev/null 2>&1; then
	_net_dev=$(uci -q get "network.$_iface.device" 2>/dev/null) || _net_dev=""
fi
_dev=${_net_dev:-$(uw_cfg_get ifname "$USBWAN_DEFAULT_IFNAME")}
[ -n "$_dev" ] || _dev="$USBWAN_DEFAULT_IFNAME"

if [ "$_cfg_enabled" = "1" ] && [ -d "/sys/class/net/$_dev" ]; then
	pass "interface $_dev configured as network.$_iface"
elif [ "$_cfg_enabled" != "1" ]; then
	fail "USB WAN disabled in /etc/config/usbwan"
else
	fail "interface $_dev not found in /sys/class/net"
fi

if [ -d "/sys/class/net/$_dev" ]; then
	_drv=$(uw_interface_driver "$_dev")
	if [ -n "$_drv" ]; then
		pass "ifname $_dev driver=${_drv}"
	else
		fail "ifname $_dev has no bound USB net driver"
	fi
else
	fail "ifname $_dev missing"
fi

_carrier=$(uw_interface_carrier_raw "$_dev")
if [ "$_carrier" = "1" ]; then
	pass "carrier=1 on $_dev"
else
	fail "carrier=${_carrier:-unknown} on $_dev"
fi

_ipv4=$(uw_interface_ipv4 "$_dev")
if [ -n "$_ipv4" ]; then
	pass "DHCP IPv4 $_ipv4 on $_dev"
else
	fail "no IPv4 address acquired on $_dev"
fi

_gw=$(uw_route_gateway_for "$_dev")
if [ -n "$_gw" ]; then
	pass "gateway $_gw via $_dev"
else
	fail "no IPv4 default gateway via $_dev"
fi

_route_metric=$(uw_route_metric_for "$_dev")
if [ -n "$_route_metric" ]; then
	_min_other=$(uw_ip_json_defaults | while IFS='|' read -r _fam _via _d _m; do
		[ "$_d" = "$_dev" ] && continue
		case "$_m" in ''|*[!0-9]*) _m=0 ;; esac
		printf '%s\n' "$_m"
	done | sort -n 2>/dev/null | head -n 1)
	if [ -z "$_min_other" ] || [ "$_route_metric" -lt "$_min_other" ] 2>/dev/null; then
		pass "default route metric=$_route_metric via $_dev (lowest; other=${_min_other:-none})"
	else
		fail "default route metric=$_route_metric via $_dev is not lower than other metric=$_min_other"
	fi
else
	fail "no default route metric via $_dev"
fi

if [ -n "$_gw" ]; then
	if uw_ping_test "$_gw"; then
		pass "ping gateway $_gw"
	else
		fail "ping gateway $_gw"
	fi
else
	fail "gateway ping skipped (no gateway)"
fi

if uw_ping_test "$USBWAN_NAT_TEST_IP"; then
	pass "ping $USBWAN_NAT_TEST_IP"
else
	fail "ping $USBWAN_NAT_TEST_IP"
fi

_fields=$(uw_nat_status_json_fields)
_nat_zone=""; _nat_masq=""; _nat_active="unknown"
while IFS='=' read -r _k _v; do
	case "$_k" in
		zone) _nat_zone=$_v ;;
		masq) _nat_masq=$_v ;;
		active) _nat_active=$_v ;;
	esac
done <<INNER_EOF
$_fields
INNER_EOF
if [ "$_nat_masq" = "1" ] || [ "$_nat_active" = "true" ]; then
	pass "NAT enabled (zone=${_nat_zone:-none} masq=${_nat_masq:-unknown} active=${_nat_active})"
else
	fail "NAT not confirmed (zone=${_nat_zone:-none} masq=${_nat_masq:-unknown} active=${_nat_active})"
fi

if uw_dns_test "$USBWAN_DEFAULT_DNS_NAME"; then
	pass "DNS resolution $USBWAN_DEFAULT_DNS_NAME"
else
	fail "DNS resolution $USBWAN_DEFAULT_DNS_NAME"
fi

if [ "$_ok" = 1 ]; then
	printf 'RESULT: PASS\n'
	exit 0
fi
printf 'RESULT: FAIL\n'
exit 1
