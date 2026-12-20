#!/bin/sh
# Bandix Plus interface resolution: configured existing netdevs + every
# default-route netdev, regardless of wan/pon/usb/cpe naming.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
HELPER="$ROOT/package/gwrt-bandix-plus/bandix-plus/files/bandix-plus-ifaces"
INIT="$ROOT/package/gwrt-bandix-plus/bandix-plus/files/bandix-plus.init"
MK="$ROOT/package/gwrt-bandix-plus/bandix-plus/Makefile"
CFG="$ROOT/package/gwrt-bandix-plus/bandix-plus/files/bandix_plus.config"

fail() { echo "FAIL: $*" >&2; exit 1; }
[ -x "$HELPER" ] || fail "missing executable $HELPER"
sh -n "$HELPER" || fail "helper syntax"
sh -n "$INIT" || fail "init syntax"
grep -q 'bandix-plus-ifaces' "$INIT" || fail "init does not call interface resolver"
grep -q 'bandix-plus-ifaces.*usr/libexec/bandix-plus-ifaces' "$MK" || fail "helper is not installed"
grep -q 'default IPv4/IPv6 route' "$CFG" || fail "config lacks dynamic uplink note"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mk() { mkdir -p "$tmp/$1"; }
run() { GWRT_BANDIX_NET_DIR="$tmp" GWRT_BANDIX_ROUTE_DEVS="${ROUTE_DEVS-}" sh "$HELPER" "$@"; }
expect() { want="$1"; shift; got=$(run "$@"); [ "$got" = "$want" ] || fail "run $* -> '$got', want '$want'"; }

ROUTE_DEVS="" mk br-lan
ROUTE_DEVS="" expect "br-lan" br-lan
ROUTE_DEVS="usb0" mk usb0
ROUTE_DEVS="usb0" expect "br-lan usb0" br-lan usb0
ROUTE_DEVS="usb0" expect "br-lan usb0" br-lan wan
ROUTE_DEVS="usb0 usb0" expect "br-lan usb0" br-lan
ROUTE_DEVS="pon0 pppoe-wan" mk pon0; mk pppoe-wan
ROUTE_DEVS="pon0 pppoe-wan" expect "br-lan pon0 pppoe-wan" br-lan wan
ROUTE_DEVS="ghost0 usb0" expect "br-lan usb0" br-lan
ROUTE_DEVS="" mk pon0
ROUTE_DEVS="" expect "br-lan" br-lan wan
rm -rf "$tmp/br-lan"
ROUTE_DEVS="usb0" expect "usb0" br-lan wan
ROUTE_DEVS="" expect "" br-lan wan
echo "PASS bandix-plus interface resolution (all default-route netdevs, no invented uplink)"
