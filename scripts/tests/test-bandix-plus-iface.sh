#!/bin/sh
# Bandix Plus interface resolution: logical wan -> PON on AN7581 ONT, skip missing netdevs.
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
grep -q 'PON netdev' "$CFG" || fail "config lacks PON/wan resolution note"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mk() { mkdir -p "$tmp/$1"; [ "${2:-}" = "" ] || printf '%s\n' "$2" > "$tmp/$1/carrier"; }
run() { GWRT_BANDIX_NET_DIR="$tmp" GWRT_BANDIX_NETWORK_LIB=/dev/null sh "$HELPER" "$@"; }
expect() { want="$1"; shift; got=$(run "$@"); [ "$got" = "$want" ] || fail "run $* -> '$got', want '$want'"; }

mk br-lan
mk wan 1
expect "br-lan wan" br-lan wan
mk pon0 0
expect "br-lan pon0" br-lan wan
mk pon1 1
expect "br-lan pon1" br-lan wan
rm -rf "$tmp/pon0" "$tmp/pon1"
expect "br-lan wan" br-lan wan
rm -rf "$tmp/wan"
expect "br-lan" br-lan wan
mk pon0 0
expect "br-lan pon0" br-lan eth9 br-lan pon0
echo "PASS bandix-plus interface resolution (PON preferred, wan fallback, missing iface skipped)"
