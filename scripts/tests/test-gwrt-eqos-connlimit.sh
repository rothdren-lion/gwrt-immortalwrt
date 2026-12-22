#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
script="$root/package/gwrt-eqos/files/eqos-connlimit"
init="$root/package/gwrt-eqos/files/eqos.init"
makefile="$root/package/gwrt-eqos/Makefile"

sh -n "$script"
sh -n "$init"
sh -n "$root/package/gwrt-eqos/files/90_gwrt-eqos"
grep -q '/usr/libexec/gwrt-eqos-connlimit' "$makefile"
grep -q '^LUCI_DEPENDS:=.*+gwrt-eqos' "$root/gwrt-theme-V3/theme/luci-theme-gwrt/Makefile"
grep -q '^CONFIG_PACKAGE_gwrt-eqos=y$' "$root/gwrt-theme-V3/manifest/config.fragment"
grep -q 'nft delete table inet gwrt_eqos' "$init"
grep -q 'gwrt-eqos-connlimit' "$init"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM
log="$tmp/nft.log"
fixture="$tmp/conntrack"
cat > "$tmp/nft" <<'EOF'
#!/bin/sh
printf 'NFT %s\n' "$*" >> "$GWRT_TEST_NFT_LOG"
if [ "${1:-}" = "-f" ]; then
	cat >> "$GWRT_TEST_NFT_LOG"
fi
exit 0
EOF
chmod 755 "$tmp/nft"

cat > "$fixture" <<'EOF'
ipv4     2 tcp      6 431999 ESTABLISHED src=192.168.1.10 dst=1.1.1.1 sport=1234 dport=443 packets=1 bytes=1 src=1.1.1.1 dst=192.168.1.10 sport=443 dport=1234 packets=1 bytes=1 [ASSURED] mark=0 use=2
ipv4     2 tcp      6 431999 ESTABLISHED src=192.168.1.10 dst=8.8.8.8 sport=1235 dport=53 packets=1 bytes=1 src=8.8.8.8 dst=192.168.1.10 sport=53 dport=1235 packets=1 bytes=1 [ASSURED] mark=0 use=2
ipv4     2 udp      17 29 src=192.168.1.20 dst=9.9.9.9 sport=5300 dport=53 packets=1 bytes=1 src=9.9.9.9 dst=192.168.1.20 sport=53 dport=5300 mark=0 use=2
ipv4     2 tcp      6 431999 ESTABLISHED src=192.168.1.99 dst=1.1.1.1 sport=1236 dport=80 packets=1 bytes=1 src=1.1.1.1 dst=192.168.1.99 sport=80 dport=1236 packets=1 bytes=1 [ASSURED] mark=0 use=2
EOF

GWRT_EQOS_CONN_LIMITS='192.168.1.10:2 192.168.1.20:3 192.168.1.99:1 192.168.1.10:1 192.168.1.250:1 192.168.1.0:1 192.168.1.256:1' \
GWRT_EQOS_CONN_NFT="$tmp/nft" \
GWRT_EQOS_CONN_CONNTRACK="$fixture" \
GWRT_EQOS_CONN_RUNS=1 \
GWRT_EQOS_CONN_POLL=0 \
GWRT_TEST_NFT_LOG="$log" \
sh "$script"

grep -qx 'NFT delete table inet gwrt_eqos' "$log"
grep -q 'type filter hook forward priority -145; policy accept;' "$log"
grep -q 'ip saddr @conn_blocked ct state new drop' "$log"
grep -qx 'NFT add element inet gwrt_eqos conn_blocked { 192.168.1.10 timeout 15s }' "$log"
grep -qx 'NFT add element inet gwrt_eqos conn_blocked { 192.168.1.99 timeout 15s }' "$log"
[ "$(grep -c 'add element inet gwrt_eqos conn_blocked { 192.168.1.10 ' "$log")" -eq 1 ]
! grep -q '192.168.1.20 timeout' "$log"
! grep -q '192.168.1.250' "$log"
! grep -q '192.168.1.256' "$log"
! grep -q '192.168.1.0 ' "$log"

: > "$log"
GWRT_EQOS_CONN_LIMITS='' \
GWRT_EQOS_CONN_NFT="$tmp/nft" \
GWRT_EQOS_CONN_CONNTRACK="$fixture" \
GWRT_EQOS_CONN_RUNS=1 \
GWRT_TEST_NFT_LOG="$log" \
sh "$script"
[ ! -s "$log" ]

: > "$log"
cat > "$fixture" <<'EOF'
ipv4     2 tcp      6 431999 ESTABLISHED src=192.168.1.30 dst=1.1.1.1 sport=1234 dport=443 packets=1 bytes=1 src=1.1.1.1 dst=192.168.1.30 sport=443 dport=1234 packets=1 bytes=1 [ASSURED] mark=0 use=2
EOF
GWRT_EQOS_CONN_LIMITS='192.168.1.30:1' \
GWRT_EQOS_CONN_NFT="$tmp/nft" \
GWRT_EQOS_CONN_CONNTRACK="$fixture" \
GWRT_EQOS_CONN_RUNS=2 \
GWRT_EQOS_CONN_POLL=1 \
GWRT_TEST_NFT_LOG="$log" \
sh "$script" &
helper=$!
sleep 0.3
: > "$fixture"
wait "$helper"
grep -qx 'NFT add element inet gwrt_eqos conn_blocked { 192.168.1.30 timeout 15s }' "$log"
grep -qx 'NFT delete element inet gwrt_eqos conn_blocked { 192.168.1.30 }' "$log"

echo 'PASS GWRT EQoS per-device session limit helper'
