#!/bin/sh
# zte-meshd 不能在 EasyMesh 关闭（默认 enabled=0）时占用 WPS 键。
# 守护进程始终运行，ubus 对象一直存在；若只用 ubus 判断，/etc/rc.wps/10-zte-mesh
# 会返回 0 抢占分发，GWRT 的 /etc/rc.wps/50-gwrt-mesh 永不执行；按键还会进入
# ZWRT agent onboarding，把 LAN 临时切成 DHCP。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname "$0")/../.." && pwd)
CLAIM="$ROOT/package/zte-meshd/files/10-zte-mesh.wps"
BUTTON="$ROOT/package/zte-meshd/files/wps.button"

fail() {
	echo "FAIL: $*" >&2
	exit 1
}

for f in "$CLAIM" "$BUTTON"; do
	[ -f "$f" ] || fail "missing $f"
	sh -n "$f" || fail "$f does not parse"
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"

cat >"$tmp/bin/uci" <<'EOF'
#!/bin/sh
[ "${1:-}" = "-q" ] && shift
if [ "${1:-}" = "get" ] && [ "${2:-}" = "zte_mesh.global.enabled" ]; then
	[ -n "${ZMESH_TEST_ENABLED:-}" ] || exit 1
	printf '%s\n' "$ZMESH_TEST_ENABLED"
	exit 0
fi
exit 1
EOF

cat >"$tmp/bin/ubus" <<'EOF'
#!/bin/sh
exit "${ZMESH_TEST_UBUS_RC:-0}"
EOF

chmod +x "$tmp/bin/uci" "$tmp/bin/ubus"

claim_rc() {
	# $1 enabled value (empty = option missing), $2 ubus exit code
	ZMESH_TEST_ENABLED="$1" ZMESH_TEST_UBUS_RC="$2" \
		PATH="$tmp/bin:$PATH" sh "$CLAIM" >/dev/null 2>&1
}

claim_rc 0 0 && fail "disabled EasyMesh still claims /etc/rc.wps (GWRT pairing would be skipped)"
claim_rc "" 0 && fail "missing zte_mesh config still claims /etc/rc.wps"
claim_rc 1 1 && fail "enabled EasyMesh claims /etc/rc.wps even without the daemon"
claim_rc 1 0 || fail "enabled EasyMesh with a running daemon must claim /etc/rc.wps"

grep -q 'zte_mesh.global.enabled' "$BUTTON" ||
	fail "WPS button handler does not gate on zte_mesh.global.enabled"
grep -q 'BUTTON" = "wps" \] && \[ ".*zte_mesh.global.enabled.* = "1"' "$BUTTON" ||
	fail "WPS button handler gate is not combined with the wps button check"

# 仅当 enabled=1 时才允许进入配对流程/点亮 WPS 灯。
if PATH="$tmp/bin:$PATH" ZMESH_TEST_ENABLED=0 ZMESH_TEST_UBUS_RC=0 \
	sh -c 'BUTTON=wps ACTION=pressed; . "$1"' sh "$BUTTON" 2>/dev/null; then
	:
else
	fail "sourcing the WPS handler failed for the disabled case"
fi
[ ! -e /var/run/zte-mesh-wps.pid ] ||
	fail "disabled EasyMesh still armed the zte-mesh WPS hold timer"

echo "PASS: zte-meshd WPS dispatch only claimed while EasyMesh is enabled"
