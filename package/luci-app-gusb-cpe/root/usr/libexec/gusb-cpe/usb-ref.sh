#!/bin/sh
# gusb-cpe USB detailed reference (read-only JSON, schema 1).
# Combines local sysfs/UCI data with optional luci-app-usbwan status/probe.
# Future PCIe/USB CPE modules can add /usr/libexec/gusb-cpe/ref.d/*.sh;
# each executable prints one JSON object with label/bus/kind/state/summary.
NOW=$(date +%s)
USBWAN_BASE=/usr/libexec/usbwan
PROBE_CACHE=/tmp/gusb-cpe-probe.json
PROBE_TS=/tmp/gusb-cpe-probe.ts
PROBE_MAX_AGE=30

json_escape() {
	printf '%s' "$1" | tr -d '\r\n' | sed 's/\\/\\\\/g; s/"/\\"/g; s/[[:cntrl:]]//g'
}
jstr() { printf '"%s"' "$(json_escape "$1")"; }
jbool() { case "$1" in 1|true|yes|on) printf true;; *) printf false;; esac; }
nz() { case "$1" in ''|*[!0-9]*) printf '0';; *) printf '%s' "$1";; esac; }
run_limited() {
	_sec=$1; shift
	if command -v timeout >/dev/null 2>&1; then
		timeout "$_sec" "$@"
	else
		"$@"
	fi
}

STATUS='{"ok":false,"error":"usbwan not installed"}'
if [ -x "$USBWAN_BASE/usbwan-ctl.sh" ]; then
	out=$(run_limited 6 "$USBWAN_BASE/usbwan-ctl.sh" status 2>/dev/null) || out=""
	out=$(printf '%s' "$out" | tr -d '\r\n')
	case "$out" in
		\{*\}) STATUS="$out" ;;
	esac
fi

PROBE='{"ok":false,"error":"usbwan probe unavailable"}'
if [ -x "$USBWAN_BASE/probe.sh" ]; then
	fresh=0
	if [ -s "$PROBE_CACHE" ] && [ -s "$PROBE_TS" ]; then
		pts=$(cat "$PROBE_TS" 2>/dev/null)
		case "$pts" in
			''|*[!0-9]*) ;;
			*)
				age=$((NOW - pts))
				[ "$age" -ge 0 ] && [ "$age" -lt "$PROBE_MAX_AGE" ] && fresh=1
				;;
		esac
	fi
	if [ "$fresh" != "1" ]; then
		out=$(run_limited 8 "$USBWAN_BASE/probe.sh" 2>/dev/null) || out=""
		out=$(printf '%s' "$out" | tr -d '\r\n')
		case "$out" in
			\{*\})
				tmp="$PROBE_CACHE.$$"
				if printf '%s' "$out" >"$tmp" 2>/dev/null && mv -f "$tmp" "$PROBE_CACHE" 2>/dev/null; then
					printf '%s' "$NOW" >"$PROBE_TS.$$" 2>/dev/null && mv -f "$PROBE_TS.$$" "$PROBE_TS" 2>/dev/null
				fi
				rm -f "$tmp" "$PROBE_TS.$$" 2>/dev/null || true
				;;
		esac
	fi
	if [ -s "$PROBE_CACHE" ]; then
		out=$(tr -d '\r\n' <"$PROBE_CACHE" 2>/dev/null)
		case "$out" in
			\{*\}) PROBE="$out" ;;
		esac
	fi
fi

# Locate the local USB network interface. Prefer usbwan's configured device,
# then fall back to kernel USB/RNDIS/NCM naming.
IFNAME=$(uci -q get usbwan.global.ifname 2>/dev/null)
case "$IFNAME" in */*) IFNAME='' ;; esac
if [ -z "$IFNAME" ] || [ ! -d "/sys/class/net/$IFNAME" ]; then
	IFNAME=''
	for d in /sys/class/net/usb* /sys/class/net/rndis* /sys/class/net/ncm*; do
		[ -d "$d" ] || continue
		IFNAME=${d##*/}
		break
	done
fi

IFACE=''
if [ -n "$IFNAME" ]; then
	for s in $(uci -q show network 2>/dev/null |
		sed -n "s/^network\.\([^.=]*\)\.device='$IFNAME'$/\1/p" | sort -u); do
		IFACE="$s"
		break
	done
fi

PRESENT=0
CARRIER=0
OPERSTATE=''
MAC=''
MTU='0'
SPEED=''
DRIVER=''
RX_BYTES='0'
TX_BYTES='0'
IPV4=''
IPV4_ADDR=''
IPV4_PREFIX=''
GATEWAY=''
METRIC=''
ROUTE_LINE=''
if [ -n "$IFNAME" ] && [ -d "/sys/class/net/$IFNAME" ]; then
	PRESENT=1
	d=$(readlink "/sys/class/net/$IFNAME/device/driver" 2>/dev/null) || d=""
	DRIVER=${d##*/}
	[ -n "$DRIVER" ] || DRIVER='unknown'
	carrier_raw=$(cat "/sys/class/net/$IFNAME/carrier" 2>/dev/null) || carrier_raw=""
	[ "$carrier_raw" = "1" ] && CARRIER=1
	OPERSTATE=$(cat "/sys/class/net/$IFNAME/operstate" 2>/dev/null) || OPERSTATE=''
	MAC=$(cat "/sys/class/net/$IFNAME/address" 2>/dev/null) || MAC=''
	MTU=$(nz "$(cat "/sys/class/net/$IFNAME/mtu" 2>/dev/null)")
	SPEED=$(cat "/sys/class/net/$IFNAME/speed" 2>/dev/null) || SPEED=''
	RX_BYTES=$(nz "$(cat "/sys/class/net/$IFNAME/statistics/rx_bytes" 2>/dev/null)")
	TX_BYTES=$(nz "$(cat "/sys/class/net/$IFNAME/statistics/tx_bytes" 2>/dev/null)")
	raw=$(ip -4 addr show dev "$IFNAME" 2>/dev/null | awk '$1 == "inet" { print $2; exit }')
	if [ -n "$raw" ]; then
		case "$raw" in
			*/*) IPV4_ADDR=${raw%/*}; IPV4_PREFIX=${raw#*/} ;;
			*) IPV4_ADDR="$raw" ;;
		esac
		IPV4="$raw"
	fi
	ROUTE_LINE=$(ip -4 route show default dev "$IFNAME" 2>/dev/null | head -n 1 | tr -d '\r\n')
	if [ -n "$ROUTE_LINE" ]; then
		GATEWAY=$(printf '%s\n' "$ROUTE_LINE" | awk '{ for (i=1;i<=NF;i++) if ($i=="via") { print $(i+1); exit } }')
		METRIC=$(printf '%s\n' "$ROUTE_LINE" | awk '{ for (i=1;i<=NF;i++) if ($i=="metric") { print $(i+1); exit } }')
	fi
fi

NET_PRESENT=0
NET_PROTO=''
if [ -n "$IFACE" ] && uci -q get "network.$IFACE" >/dev/null 2>&1; then
	NET_PRESENT=1
	NET_PROTO=$(uci -q get "network.$IFACE.proto" 2>/dev/null)
fi

FW_ZONE=''
FW_MEMBER=0
FW_MASQ=''
FW_MASQ6=''
for zsec in $(uci -q show firewall 2>/dev/null | sed -n 's/^firewall\.\([^.=]*\)=zone$/\1/p'); do
	zname=$(uci -q get "firewall.$zsec.name" 2>/dev/null)
	for member in $(uci -q get "firewall.$zsec.network" 2>/dev/null); do
		if [ -n "$IFACE" ] && [ "$member" = "$IFACE" ]; then
			FW_ZONE="$zname"
			FW_MEMBER=1
			FW_MASQ=$(uci -q get "firewall.$zsec.masq" 2>/dev/null)
			FW_MASQ6=$(uci -q get "firewall.$zsec.masq6" 2>/dev/null)
			break 2
		fi
	done
done

SVC_ENABLED=$(uci -q get gusb-cpe.main.enabled 2>/dev/null)
USBWAN_ENABLED=$(uci -q get usbwan.global.enabled 2>/dev/null)
MODULE_PRESENT=0
[ -x "$USBWAN_BASE/usbwan-ctl.sh" ] && MODULE_PRESENT=1
if [ "$PRESENT" = "1" ] && [ "$CARRIER" = "1" ]; then
	MODULE_ACTIVE=1
	MODULE_STATE='active'
elif [ "$PRESENT" = "1" ]; then
	MODULE_ACTIVE=0
	MODULE_STATE='detected'
elif [ "$MODULE_PRESENT" = "1" ]; then
	MODULE_ACTIVE=0
	MODULE_STATE='idle'
else
	MODULE_ACTIVE=0
	MODULE_STATE='unavailable'
fi
MODULE_SUMMARY="${IFNAME:-no-usb-iface}${DRIVER:+ · $DRIVER}${IPV4:+ · $IPV4}${GATEWAY:+ → $GATEWAY}"

MODULES=$(printf '{"id":"usbwan","label":"本地 USB 共享 WAN（luci-app-usbwan）","bus":"usb","kind":"usb-net","present":%s,"active":%s,"state":%s,"summary":%s}' \
	"$(jbool "$MODULE_PRESENT")" "$(jbool "$MODULE_ACTIVE")" "$(jstr "$MODULE_STATE")" "$(jstr "$MODULE_SUMMARY")")

for provider in /usr/libexec/gusb-cpe/ref.d/*.sh; do
	[ -x "$provider" ] || continue
	out=$(run_limited 3 sh "$provider" 2>/dev/null) || out=""
	out=$(printf '%s' "$out" | tr -d '\r\n')
	case "$out" in
		\{*\}) MODULES="$MODULES,$out" ;;
	esac
done

printf '{"ok":true,"generated_at":%s,"schema":1,"source":"gusb-cpe-usb-ref","local":{"enabled":%s,"iface":%s,"ifname":%s,"present":%s,"usb":%s,"driver":%s,"carrier":%s,"operstate":%s,"mac":%s,"mtu":%s,"speed":%s,"ipv4":%s,"ipv4_address":%s,"ipv4_prefix":%s,"gateway":%s,"metric":%s,"route":%s,"rx_bytes":%s,"tx_bytes":%s,"network_present":%s,"network_proto":%s,"firewall_zone":%s,"firewall_member":%s,"masq":%s,"masq6":%s,"usbwan_enabled":%s},"usbwan":%s,"probe":%s,"modules":[%s]}\n' \
	"$NOW" \
	"$(jbool "$SVC_ENABLED")" "$(jstr "$IFACE")" "$(jstr "$IFNAME")" \
	"$(jbool "$PRESENT")" "$(jbool "$PRESENT")" "$(jstr "$DRIVER")" \
	"$(jbool "$CARRIER")" "$(jstr "$OPERSTATE")" "$(jstr "$MAC")" "$MTU" "$(jstr "$SPEED")" \
	"$(jstr "$IPV4")" "$(jstr "$IPV4_ADDR")" "$(jstr "$IPV4_PREFIX")" "$(jstr "$GATEWAY")" "$(jstr "$METRIC")" \
	"$(jstr "$ROUTE_LINE")" "$RX_BYTES" "$TX_BYTES" \
	"$(jbool "$NET_PRESENT")" "$(jstr "$NET_PROTO")" \
	"$(jstr "$FW_ZONE")" "$(jbool "$FW_MEMBER")" "$(jbool "$FW_MASQ")" "$(jbool "$FW_MASQ6")" \
	"$(jbool "$USBWAN_ENABLED")" "$STATUS" "$PROBE" "$MODULES"
