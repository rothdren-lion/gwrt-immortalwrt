#!/bin/sh
# Offline hardening regression test for one GWRT source tree (no router needed).
set -eu
ROOT=${1:?usage: $0 <source-tree>}
ROOT=$(CDPATH= cd -- "$ROOT" && pwd)
TMP=$(mktemp -d /tmp/gwrt-platform-hardening.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
FAIL=0
ok() { printf 'PASS %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; FAIL=$((FAIL + 1)); }

BASE="$ROOT/package/base-files/files"
GUARD="$BASE/usr/libexec/gwrt-dnsmasq-conf-guard"
UH="$BASE/usr/libexec/gwrt-uhttpd-listen"
FH="$BASE/usr/libexec/gwrt-fake-hwclock"
MIGR="$BASE/etc/uci-defaults/25_gwrt-mgmt-hardening"

# ---------------------------------------------------------------------------
# Syntax checks
# ---------------------------------------------------------------------------
for f in \
	"$GUARD" "$UH" "$FH" "$MIGR" \
	"$BASE/etc/init.d/gwrt-fake-hwclock" \
	"$BASE/etc/init.d/sysfixtime" \
	"$BASE/etc/hotplug.d/iface/25-gwrt-uhttpd-listen" \
	"$BASE/etc/hotplug.d/ntp/10-gwrt-fake-hwclock" \
	"$ROOT/package/network/services/dnsmasq/files/dnsmasq.init" \
	"$ROOT/package/network/services/uhttpd/files/uhttpd.init" \
	"$ROOT/package/gwrt-tv-adblock/files/etc/init.d/gwrt-tv-adblock" \
	"$ROOT/package/gwrt-agent/files/usr/sbin/gwrt-agent" \
	"$ROOT/package/gwrt-agent/files/usr/libexec/rpcd/gwrt-agent" \
	"$ROOT/package/luci-app-usbwan/root/usr/libexec/usbwan/usbwan-lib.sh" \
	"$ROOT/package/luci-app-usbwan/root/usr/libexec/usbwan/usbwan-json.sh" \
	"$ROOT/package/luci-app-usbwan/root/usr/libexec/usbwan/usbwan-ctl.sh" \
	"$ROOT/package/luci-app-usbwan/root/usr/libexec/usbwan/probe.sh" \
	"$ROOT/package/luci-app-usbwan/root/usr/libexec/usbwan/selftest.sh" \
	"$ROOT/package/luci-app-usbwan/root/usr/libexec/rpcd/luci.usbwan" \
	"$ROOT/package/luci-app-usbwan/root/etc/hotplug.d/iface/90-usbwan" \
	"$ROOT/package/luci-app-usbwan/root/etc/uci-defaults/95_luci-app-usbwan" \
	"$ROOT/package/gwrt-device-defaults/files/91_gwrt-network-defaults" \
	"$ROOT/package/gwrt-device-defaults/files/gwrt-ipv6-nat66" \
	"$ROOT/package/gwrt-device-defaults/files/gwrt-ipv6-nat66.init" \
	"$ROOT/package/gwrt-device-defaults/files/96_gwrt-ipv6-nat66" \
	"$ROOT/gwrt-theme-V3/theme/luci-theme-gwrt/root/etc/init.d/gwrt-dns-urls" \
	"$ROOT/gwrt-theme-V3/theme/luci-theme-gwrt/root/etc/uci-defaults/33_gwrt-dual-theme-port" \
	"$ROOT/gwrt-theme-V3/theme/luci-theme-gwrt/root/etc/uci-defaults/38_gwrt-dns-log-defaults" \
	"$ROOT/gwrt-theme-V3/theme/luci-theme-gwrt/root/usr/libexec/gwrt-dns-urls" \
	"$ROOT/gwrt-theme-V3/theme/luci-theme-gwrt/root/usr/libexec/gwrt-navbar-status" \
	"$ROOT/gwrt-theme-V3/theme/luci-theme-gwrt/root/etc/hotplug.d/net/90-usb-lan"; do
	sh -n "$f" || bad "sh -n $f"
done
ok "shell syntax"
python3 - "$ROOT" <<'PY'
from pathlib import Path
import json, sys
root = Path(sys.argv[1])
for rel in (
    'package/gwrt-agent/files/usr/share/rpcd/acl.d/gwrt-agent.json',
    'package/gwrt-agent/files/usr/share/luci/menu.d/gwrt-agent.json',
    'package/luci-app-usbwan/root/usr/share/rpcd/acl.d/luci-app-usbwan.json',
    'package/luci-app-usbwan/root/usr/share/luci/menu.d/luci-app-usbwan.json',
    'package/gwrt-theme/luci-theme-gwrt/root/usr/share/rpcd/acl.d/luci-theme-gwrt.json',
):
    json.loads((root / rel).read_text())
acl = json.loads((root / 'package/gwrt-agent/files/usr/share/rpcd/acl.d/gwrt-agent.json').read_text())
assert 'uci' not in acl['gwrt-agent']['read'], 'agent ACL must not expose UCI secret config'
menu = json.loads((root / 'package/gwrt-agent/files/usr/share/luci/menu.d/gwrt-agent.json').read_text())
assert 'uci' not in menu['admin/system/gwrt-agent']['depends'], 'menu must not need UCI read'
PY
for js in \
	"$ROOT/package/gwrt-agent/files/www/luci-static/resources/view/system/gwrt-agent.js" \
	"$ROOT/package/luci-app-usbwan/htdocs/luci-static/resources/usbwan/api.js" \
	"$ROOT/package/luci-app-usbwan/htdocs/luci-static/resources/view/usbwan/status.js" \
	"$ROOT/gwrt-theme-V3/theme/luci-theme-gwrt/htdocs/luci-static/gwrt/resources/gwrt-navbar.js"; do
	node --check "$js" || bad "node --check $js"
done
ok "json and js syntax"
USBWAN_API="$ROOT/package/luci-app-usbwan/htdocs/luci-static/resources/usbwan/api.js"
grep -q "^'require baseclass';" "$USBWAN_API" && grep -q '^return baseclass.extend({' "$USBWAN_API" && ok "usbwan api exports LuCI class" || bad "usbwan api must export baseclass constructor"
USBWAN_STATUS="$ROOT/package/luci-app-usbwan/htdocs/luci-static/resources/view/usbwan/status.js"
if sed -n '/^function mono(/,/^}/p' "$USBWAN_STATUS" | grep -q 'return E('; then
	bad "usbwan status mono returns DOM node"
else
	ok "usbwan status mono returns text"
fi

# ---------------------------------------------------------------------------
# dnsmasq conflict guard
# ---------------------------------------------------------------------------
mkdir -p "$TMP/bin" "$TMP/etc/config" "$TMP/etc/honk" "$TMP/etc/init.d" "$TMP/usr/libexec"
cat >"$TMP/uci-guard" <<'SH'
#!/bin/sh
case "$*" in
  *'dhcp.@dnsmasq[0].logfacility'*) echo '/tmp/dnsq.log' ;;
  *'dhcp.@dnsmasq[0].cachesize'*) echo '8000' ;;
  *'dhcp.@dnsmasq[0].logqueries'*) echo '1' ;;
  *) exit 1 ;;
esac
SH
chmod +x "$TMP/uci-guard"
printf 'address=/example.com/\nlog-facility=/dev/null\n' >"$TMP/cand-bad.conf"
printf 'address=/example.com/\nlog-queries=extra\n' >"$TMP/cand-ok.conf"
if GWRT_DNSMASQ_UCI="$TMP/uci-guard" sh "$GUARD" check-candidate "$TMP/cand-bad.conf" >/dev/null 2>"$TMP/guard.err"; then
	bad "guard missed log-facility conflict"
else
	grep -q 'duplicate dnsmasq keyword log-facility' "$TMP/guard.err" && ok "guard detects log-facility conflict" || bad "guard error text"
fi
if GWRT_DNSMASQ_UCI="$TMP/uci-guard" sh "$GUARD" check-candidate "$TMP/cand-ok.conf" >/dev/null 2>&1; then
	ok "guard accepts repeatable log-queries/address"
else
	bad "guard falsely rejects repeatable options"
fi
printf 'log-facility=/tmp/dnsq.log\naddress=/x.com/\n' >"$TMP/gen.conf"
if sh "$GUARD" check-startup "$TMP/gen.conf" "$TMP/cand-ok.conf" >/dev/null 2>&1; then
	ok "guard startup accepts clean config"
else
	bad "guard startup falsely rejected clean config"
fi
printf 'log-facility=/tmp/dnsq.log\n' >"$TMP/gen-bad.conf"
if sh "$GUARD" check-startup "$TMP/gen-bad.conf" "$TMP/cand-bad.conf" >/dev/null 2>&1; then
	bad "guard startup missed conflict"
else
	ok "guard startup catches generated/extra conflict"
fi
grep -q 'gwrt-dnsmasq-conf-guard check-startup' "$ROOT/package/network/services/dnsmasq/files/dnsmasq.init" && ok "dnsmasq startup calls guard" || bad "dnsmasq guard call missing"
grep -q '>> "/etc/dnsmasq.conf"' "$ROOT/package/emortal/default-settings/files/99-default-settings" && bad "default-settings still appends to dnsmasq.conf" || ok "default-settings no longer appends log-facility"
grep -q 'gwrt-dnsmasq-conf-guard check-candidate' "$ROOT/package/gwrt-tv-adblock/files/etc/init.d/gwrt-tv-adblock" && ok "tv-adblock validates candidate" || bad "tv-adblock guard missing"

# ---------------------------------------------------------------------------
# uhttpd LAN listener normalizer
# ---------------------------------------------------------------------------
cat >"$TMP/uci-uh" <<'PY'
#!/usr/bin/env python3
import json, os, sys
p = os.environ["MOCK_UH_STATE"]
try: state = json.load(open(p))
except Exception: state = {}
args = [a for a in sys.argv[1:] if a != "-q"]
cmd = args[0]
if cmd == "get":
    k = args[1]
    if k in state: print(state[k])
    else: sys.exit(1)
elif cmd == "delete": state.pop(args[1], None); json.dump(state, open(p,"w"))
elif cmd == "add_list":
    k, v = args[1].split("=", 1)
    vals = state.get(k, "").split()
    if v not in vals: vals.append(v)
    state[k] = " ".join(vals); json.dump(state, open(p,"w"))
elif cmd == "commit": json.dump(state, open(p,"w"))
else: sys.exit(2)
PY
chmod +x "$TMP/uci-uh"
cat >"$TMP/uh-state.json" <<'JSON'
{
  "uhttpd.main": "uhttpd",
  "uhttpd.main.listen_http": "0.0.0.0:80 [::]:80 0.0.0.0:81 [::]:81",
  "uhttpd.main.listen_https": "0.0.0.0:443 [::]:443 0.0.0.0:444 [::]:444",
  "network.lan": "interface",
  "network.lan.ipaddr": "192.168.1.1",
  "network.lan.ip6addr": "fd8b:dd65:fadc::1/60"
}
JSON
MOCK_UH_STATE="$TMP/uh-state.json" GWRT_UHTTPD_UCI="$TMP/uci-uh" \
	GWRT_UHTTPD_UBUS=/nonexistent GWRT_UHTTPD_JSONFILTER=/nonexistent \
	sh "$UH" --quiet
http=$(MOCK_UH_STATE="$TMP/uh-state.json" "$TMP/uci-uh" -q get uhttpd.main.listen_http)
https=$(MOCK_UH_STATE="$TMP/uh-state.json" "$TMP/uci-uh" -q get uhttpd.main.listen_https)
case "$http" in
*0.0.0.0*|*'[::]:'*) bad "uhttpd http still wildcard: $http" ;;
*192.168.1.1:80*127.0.0.1:80*'[fd8b:dd65:fadc::1]:80'*) ok "uhttpd http bound LAN/ULA/loopback" ;;
*) bad "uhttpd http unexpected: $http" ;;
esac
case "$https" in
*0.0.0.0*|*'[::]:'*) bad "uhttpd https still wildcard: $https" ;;
*192.168.1.1:444*127.0.0.1:444*) ok "uhttpd https bound LAN/loopback" ;;
*) bad "uhttpd https unexpected: $https" ;;
esac
grep -q 'gwrt-uhttpd-listen --quiet' "$ROOT/package/network/services/uhttpd/files/uhttpd.init" && ok "uhttpd init normalizes listeners" || bad "uhttpd init helper call missing"

# ---------------------------------------------------------------------------
# One-time hardening migration (isolated /etc via bwrap)
# ---------------------------------------------------------------------------
cat >"$TMP/bin/uci" <<'PY'
#!/usr/bin/env python3
import json, os, sys
p = os.environ["MOCK_UCI_STATE"]
try: state = json.load(open(p))
except Exception: state = {}
args = [a for a in sys.argv[1:] if a != "-q"]
if not args: sys.exit(1)
cmd = args[0]
if cmd == "get":
    k = args[1]
    if k in state: print(state[k])
    else: sys.exit(1)
elif cmd == "set":
    k, v = args[1].split("=", 1); state[k] = v; json.dump(state, open(p,"w"))
elif cmd == "delete":
    k = args[1]
    for old in list(state):
        if old == k or old.startswith(k + "."): del state[old]
    json.dump(state, open(p,"w"))
elif cmd == "commit": json.dump(state, open(p,"w"))
elif cmd == "export":
    cfg = args[1]
    print(f"# mock export {cfg}")
else:
    sys.exit(2)
PY
chmod +x "$TMP/bin/uci"
printf '#!/bin/sh\nexit 0\n' >"$TMP/bin/logger"
printf '#!/bin/sh\nexit 0\n' >"$TMP/bin/sync"
chmod +x "$TMP/bin/logger" "$TMP/bin/sync"
AWK_REAL=$(readlink -f /usr/bin/awk)
cat >"$TMP/bin/awk" <<SH
#!/bin/sh
exec "$AWK_REAL" "\$@"
SH
chmod +x "$TMP/bin/awk"
cat >"$TMP/h-state.json" <<'JSON'
{
  "system.@system[0]": "system",
  "system.@system[0].timezone": "GMT0",
  "system.@system[0].zonename": "UTC",
  "firewall.zone1": "zone",
  "firewall.zone1.name": "wan",
  "firewall.zone1.network": "wan wan6"
}
JSON
printf 'address=/keep.example/\nlog-facility=/dev/null\n' >"$TMP/etc/dnsmasq.conf"
cat >"$TMP/etc/honk/config.dae" <<'EOF'
native_api { listen: '0.0.0.0:9527' }
clash_api { external_controller: '0.0.0.0:9090' }
EOF
printf 'config system\n' >"$TMP/etc/config/system"
printf 'config firewall\n' >"$TMP/etc/config/firewall"
printf 'config uhttpd\n' >"$TMP/etc/config/uhttpd"
printf '#!/bin/sh\nexit 0\n' >"$TMP/usr/libexec/gwrt-uhttpd-listen"
printf '#!/bin/sh\nexit 0\n' >"$TMP/usr/libexec/gwrt-fake-hwclock"
printf '#!/bin/sh\nexit 0\n' >"$TMP/etc/init.d/gwrt-fake-hwclock"
chmod +x "$TMP/usr/libexec/gwrt-uhttpd-listen" "$TMP/usr/libexec/gwrt-fake-hwclock" "$TMP/etc/init.d/gwrt-fake-hwclock"
if command -v bwrap >/dev/null 2>&1; then
	MOCK_UCI_STATE="$TMP/h-state.json" bwrap --ro-bind / / --dev /dev --proc /proc \
		--bind "$TMP" "$TMP" --bind "$TMP/etc" /etc --bind "$TMP/usr/libexec" /usr/libexec \
		--setenv PATH "$TMP/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
		--setenv MOCK_UCI_STATE "$TMP/h-state.json" \
		sh "$MIGR"
	if grep -q 'log-facility=/dev/null' "$TMP/etc/dnsmasq.conf"; then bad "legacy dnsmasq line not removed"; else ok "legacy dnsmasq line removed"; fi
	grep -q 'address=/keep.example/' "$TMP/etc/dnsmasq.conf" && ok "dnsmasq user rules preserved" || bad "dnsmasq rules lost"
	if grep -q '0\.0\.0\.0:' "$TMP/etc/honk/config.dae"; then bad "honk wildcard listeners remain"; else ok "honk listeners moved to loopback"; fi
	python3 - "$TMP/h-state.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
assert s.get("firewall.gwrt_wan_mgmt_guard") == "rule", s
assert s.get("firewall.gwrt_wan_mgmt_guard.src") == "wan", s
assert s.get("firewall.gwrt_wan_mgmt_guard.dest_port") == "80 81 443 444 9527 9090", s
assert s.get("firewall.gwrt_wan_mgmt_guard.target") == "REJECT", s
assert s.get("system.@system[0].timezone") == "CST-8", s
assert s.get("system.@system[0].zonename") == "Asia/Shanghai", s
PY
	ok "firewall guard rule and timezone written"
	[ -f "$TMP/etc/gwrt-backups/20261216-hardening/rollback.sh" ] && ok "rollback script created" || bad "rollback script missing"
	[ -f "$TMP/etc/gwrt-backups/20261216-hardening/dnsmasq.conf" ] && ok "dnsmasq backup created" || bad "dnsmasq backup missing"
	printf 'mutated\n' >>"$TMP/etc/dnsmasq.conf"
	bwrap --ro-bind / / --dev /dev --proc /proc \
		--bind "$TMP" "$TMP" --bind "$TMP/etc" /etc --bind "$TMP/usr/libexec" /usr/libexec \
		--setenv PATH "$TMP/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
		sh "$TMP/etc/gwrt-backups/20261216-hardening/rollback.sh" >/dev/null 2>&1 || true
	grep -q 'log-facility=/dev/null' "$TMP/etc/dnsmasq.conf" && ok "rollback script restores dnsmasq backup" || bad "rollback script restore failed"
	grep -q '0\.0\.0\.0:9527' "$TMP/etc/honk/config.dae" && ok "rollback script restores honk config" || bad "rollback script honk restore failed"
else
	bad "bwrap missing; migration runtime test skipped"
fi

# ---------------------------------------------------------------------------
# dns-urls UCI logging settings helper (sourced; isolated paths)
# ---------------------------------------------------------------------------
cat >"$TMP/uci-dns" <<'PY'
#!/usr/bin/env python3
import json, os, sys
p = os.environ["MOCK_DNS_STATE"]
try: state = json.load(open(p))
except Exception: state = {}
args = [a for a in sys.argv[1:] if a != "-q"]
if not args: sys.exit(1)
cmd = args[0]
if cmd == "get":
    k = args[1]
    if k in state: print(state[k])
    else: sys.exit(1)
elif cmd == "set":
    k, v = args[1].split("=", 1); state[k] = v
elif cmd == "delete": state.pop(args[1], None)
elif cmd == "commit": pass
else: sys.exit(2)
json.dump(state, open(p,"w"))
PY
chmod +x "$TMP/uci-dns"
mkdir -p "$TMP/dnsbin"
cp "$TMP/uci-dns" "$TMP/dnsbin/uci"
cat >"$TMP/dns-state.json" <<JSON
{
  "gwrt.dns_log": "gwrt",
  "gwrt.dns_log.enabled": "0",
  "dhcp.@dnsmasq[0]": "dnsmasq",
  "dhcp.@dnsmasq[0].logqueries": "1",
  "dhcp.@dnsmasq[0].logfacility": "$TMP/dnsq.log"
}
JSON
cp "$ROOT/package/gwrt-theme/luci-theme-gwrt/root/etc/init.d/gwrt-dns-urls" "$TMP/dns-init.sh"
sed -i "s#/tmp/dnsq.log#$TMP/dnsq.log#g; s#/etc/init.d/dnsmasq#$TMP/dnsmasq-mock#g" "$TMP/dns-init.sh"
printf '#!/bin/sh\nexit 0\n' >"$TMP/dnsmasq-mock"; chmod +x "$TMP/dnsmasq-mock"
MOCK_DNS_STATE="$TMP/dns-state.json" PATH="$TMP/dnsbin:$PATH" \
	sh -c '. "'"$TMP"'/dns-init.sh"; apply_dns_settings'
python3 - "$TMP/dns-state.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
assert s.get("dhcp.@dnsmasq[0].logqueries") == "0", s
assert "dhcp.@dnsmasq[0].logfacility" not in s, s
PY
ok "dns_log disabled clears logqueries and managed logfacility"
python3 - "$TMP/dns-state.json" <<'PY'
import json, sys
p = sys.argv[1]; s = json.load(open(p)); s["gwrt.dns_log.enabled"] = "1"; json.dump(s, open(p, "w"))
PY
MOCK_DNS_STATE="$TMP/dns-state.json" PATH="$TMP/dnsbin:$PATH" \
	sh -c '. "'"$TMP"'/dns-init.sh"; apply_dns_settings'
python3 - "$TMP/dns-state.json" "$TMP/dnsq.log" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
assert s.get("dhcp.@dnsmasq[0].logqueries") == "1", s
assert s.get("dhcp.@dnsmasq[0].logfacility") == sys.argv[2], s
PY
ok "dns_log enabled writes logqueries/logfacility"
grep -q 'max_bytes' "$ROOT/package/gwrt-theme/luci-theme-gwrt/root/usr/share/gwrt/dns-urls.uc" && ok "dns-urls.uc uses max_bytes/max_lines" || bad "dns-urls.uc bounds missing"
grep -q 'START=17' "$ROOT/package/gwrt-theme/luci-theme-gwrt/root/etc/init.d/gwrt-dns-urls" && ok "dns-urls starts before dnsmasq" || bad "dns-urls START wrong"
grep -q 'gwrt-uhttpd-listen' "$ROOT/package/gwrt-theme/luci-theme-gwrt/root/etc/uci-defaults/33_gwrt-dual-theme-port" && ok "theme dual-port normalizes listeners" || bad "theme dual-port missing normalizer"
grep -q 'usbwan.global.enabled' "$ROOT/package/gwrt-theme/luci-theme-gwrt/root/etc/hotplug.d/net/90-usb-lan" && grep -q 'usbwan.main.enabled' "$ROOT/package/gwrt-theme/luci-theme-gwrt/root/etc/hotplug.d/net/90-usb-lan" && ok "USB LAN hotplug respects both usbwan schemas" || bad "USB LAN hotplug schema support missing"
for cfg in \
	"$ROOT/gwrt-theme-V3/theme/luci-theme-gwrt/root/etc/config/gwrt" \
	"$ROOT/package/gwrt-theme/luci-theme-gwrt/root/etc/config/gwrt" \
	"$ROOT/package/gwrt-theme/luci-theme-gwrt/luci-theme-gwrt/root/etc/config/gwrt" \
	"$ROOT/package/gwrt-theme-lite/luci-theme-gwrt-lite/root/etc/config/gwrt"; do
	[ -f "$cfg" ] && grep -q "config gwrt 'dns_log'" "$cfg" || bad "dns_log default missing in $cfg"
done
ok "dns_log defaults present in theme config copies"

# ---------------------------------------------------------------------------
# fake-hwclock helper
# ---------------------------------------------------------------------------
GWRT_FAKE_HWCLOCK_RTC="$TMP/no-rtc" GWRT_FAKE_HWCLOCK_FILE="$TMP/fake-clock" sh "$FH" save
saved=$(cat "$TMP/fake-clock")
case "$saved" in ''|*[!0-9]*) bad "fake-hwclock save invalid: $saved" ;; *) [ "$saved" -ge 946684800 ] && ok "fake-hwclock save epoch" || bad "fake-hwclock epoch too small" ;; esac
GWRT_FAKE_HWCLOCK_RTC="$TMP/no-rtc" GWRT_FAKE_HWCLOCK_FILE="$TMP/fake-clock" sh "$FH" load && ok "fake-hwclock load succeeds" || bad "fake-hwclock load failed"
grep -q 'gwrt-fake-hwclock load' "$BASE/etc/init.d/sysfixtime" && grep -q 'gwrt-fake-hwclock save' "$BASE/etc/init.d/sysfixtime" && ok "sysfixtime loads/saves fake clock" || bad "sysfixtime fake clock hooks missing"
grep -qx '/etc/gwrt/fake-hwclock' "$BASE/lib/upgrade/keep.d/gwrt-fake-hwclock" && ok "fake-hwclock sysupgrade keep list" || bad "fake-hwclock keep list missing"

# ---------------------------------------------------------------------------
# gwrt-agent status-json, pair-guide, recheck
# ---------------------------------------------------------------------------
cat >"$TMP/bin/ucode" <<'SH'
#!/bin/sh
# json.uc quote mode returns escaped text without the surrounding quotes.
printf '%s' "$3" | sed 's/\\/\\\\/g; s/"/\\"/g'
SH
chmod +x "$TMP/bin/ucode"
cat >"$TMP/bin/uci-agent" <<'SH'
#!/bin/sh
case "$*" in
  *'gwrt-agent.main.device_id'*) echo 'GWRT-testdevice' ;;
  *'gwrt-agent.main.endpoint'*) echo 'https://op.gwrt.uk' ;;
  *'gwrt-agent.main.prefer_ipv6'*) echo '0' ;;
  *'gwrt-agent.main.pair_token'*) echo 'token-present' ;;
  *'gwrt-agent.main.lan_ifname'*) echo 'br-lan' ;;
  *) exit 1 ;;
esac
SH
chmod +x "$TMP/bin/uci-agent"
cp "$TMP/bin/uci-agent" "$TMP/bin/uci"
mkdir -p "$TMP/agent-state"
AGENT="$ROOT/package/gwrt-agent/files/usr/sbin/gwrt-agent"
printf '1893456000\n3\nhttp 401 unknown device or token\n' >"$TMP/agent-state/auth"
AG=$(PATH="$TMP/bin:$PATH" GWRT_AGENT_STATE_DIR="$TMP/agent-state" sh "$AGENT" status-json)
printf '%s' "$AG" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["auth"]=="rejected" and d["device_id"]=="GWRT-testdevice" and d["auth_level"]==3 and d["pair_token_present"] is True; assert "pair_token" not in d and "local_token" not in d, d'
ok "agent status-json reports rejected auth without secrets"
AG2=$(PATH="$TMP/bin:$PATH" GWRT_AGENT_STATE_DIR="$TMP/agent-state" sh "$AGENT" pair-guide)
printf '%s' "$AG2" | grep -q '需要重新绑定' && printf '%s' "$AG2" | grep -q 'gwrt-agent pair --qr' && ok "agent pair-guide text" || bad "agent pair-guide text"

# Recheck behavior with stubbed registration, sourced without final dispatch.
cat >"$TMP/recheck-test.sh" <<SH
set -e
. "\$1" < /dev/null >/dev/null 2>&1 || true
SH
# Create a sourceable prefix of the script (stop before the command dispatch).
sed '/^case "${1:-daemon}" in$/,$d' "$AGENT" >"$TMP/agent-lib.sh"
run_recheck() { # $1 = stub body
	cat >"$TMP/recheck-runner.sh" <<EOF
export GWRT_AGENT_STATE_DIR="$TMP/recheck-state"
. "$TMP/agent-lib.sh"
JSON_HELPER=/nonexistent
log() { :; }
jstr() { printf '%s' "\$1" | sed 's/\\\\/\\\\\\\\/g; s/"/\\\\"/g'; }
cfg() { case "\$1" in pair_token) printf token; ;; lan_ifname) printf br-lan; ;; esac; }
did() { printf test-device; }
endpoint() { printf https://examples.invalid; }
ipv6_endpoint() { return 1; }
$1
do_recheck
EOF
	PATH="$TMP/bin:$PATH" sh "$TMP/recheck-runner.sh"
}
rm -rf "$TMP/recheck-state"; mkdir -p "$TMP/recheck-state"
printf '1893456000\n3\nold reason\n' >"$TMP/recheck-state/auth"
out=$(run_recheck 'do_register() { return 0; }')
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["auth"]=="ok", d'
[ ! -f "$TMP/recheck-state/auth" ] && ok "agent recheck success clears rejected state" || bad "agent recheck success left rejected state"
rm -rf "$TMP/recheck-state"; mkdir -p "$TMP/recheck-state"
printf '1893456000\n3\nold reason\n' >"$TMP/recheck-state/auth"
out=$(run_recheck 'do_register() { return 1; }')
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["auth"]=="rejected" and d["auth_level"]==3, d'
[ "$(cat "$TMP/recheck-state/auth")" = "$(printf '1893456000\n3\nold reason')" ] && ok "agent recheck transport failure preserves state" || bad "agent recheck transport failure lost state"
rm -rf "$TMP/recheck-state"; mkdir -p "$TMP/recheck-state"
printf '1893456000\n3\nold reason\n' >"$TMP/recheck-state/auth"
out=$(run_recheck 'do_register() { auth_fail "http 401"; return 1; }')
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["auth"]=="rejected" and d["auth_level"]==1, d'
ok "agent recheck rejection writes fresh backoff"

# ---------------------------------------------------------------------------
# USB WAN package static checks and DNS guard integration
# ---------------------------------------------------------------------------
grep -q 'luci-app-usbwan' "$ROOT/package/gwrt-agent/../luci-app-usbwan/Makefile" && ok "luci-app-usbwan package present" || bad "luci-app-usbwan missing"
grep -q 'gwrt-dnsmasq-conf-guard' "$ROOT/package/luci-app-usbwan/root/usr/libexec/usbwan/usbwan-lib.sh" && ok "usbwan uses shared dnsmasq guard" || bad "usbwan guard integration missing"
grep -q 'peerdns=0' "$ROOT/package/luci-app-usbwan/root/usr/libexec/usbwan/usbwan-lib.sh" && grep -q '223.5.5.5' "$ROOT/package/luci-app-usbwan/root/usr/libexec/usbwan/usbwan-lib.sh" && ok "usbwan writes fixed DNS fallback" || bad "usbwan fixed DNS fallback missing"
grep -q 'strictorder' "$ROOT/package/network/services/dnsmasq/files/dhcp.conf" && grep -q 'dns.msftncsi.com' "$ROOT/package/network/services/dnsmasq/files/dhcp.conf" && grep -q '223.5.5.5' "$ROOT/package/network/services/dnsmasq/files/dhcp.conf" && ok "dnsmasq defaults include stable servers and rebind whitelist" || bad "dnsmasq defaults missing"
grep -q 'masq6' "$ROOT/package/network/config/firewall/files/firewall.config" && ok "firewall default has masq6" || bad "firewall default masq6 missing"
grep -q 'dport(22, 80, 81, 443, 444, 7681, 9527) -> direct(must)' "$ROOT/feeds/daeuniverse/honk/files/config.dae" && grep -q 'dip(127.0.0.1) -> direct(must)' "$ROOT/feeds/daeuniverse/honk/files/config.dae" && ok "honk skeleton has management direct rules" || bad "honk management direct rules missing"
grep -q 'pull-backoff' "$ROOT/package/gwrt-agent/files/usr/sbin/gwrt-agent" && grep -q 'endpoint path not found' "$ROOT/package/gwrt-agent/files/usr/sbin/gwrt-agent" && ok "agent 404 handling and pull backoff present" || bad "agent 404/backoff missing"
grep -q 'BuildPackage' "$ROOT/package/luci-app-usbwan/Makefile" && ok "usbwan Makefile has scan signature" || bad "usbwan scan signature missing"
# DNS guard integration in usbwan when a mock guard is available
USBWAN_DNS_GUARD="$TMP/mock-guard" USBWAN_RUN_DIR="$TMP/usbwan-run" sh -c '
. "'"$ROOT"'/package/luci-app-usbwan/root/usr/libexec/usbwan/usbwan-lib.sh"
mkdir -p "$USBWAN_RUN_DIR"
[ -r /etc/dnsmasq.conf ] || exit 0
' || true

# Regression checks for HM2004/wifi-late/HTTPS/USB probe fixes
WIFI_LATE="$ROOT/package/gwrt-device-defaults/files/gwrt-wifi-late"
WIFI_LATE_INIT="$ROOT/package/gwrt-device-defaults/files/gwrt-wifi-late.init"
if [ -f "$WIFI_LATE" ]; then
	grep -q 'json_get_keys radios 2>/dev/null' "$WIFI_LATE" || bad "wifi-late missing corrected json_get_keys"
	grep -q 'json_get_keys radios radios' "$WIFI_LATE" && bad "wifi-late still has broken two-arg json_get_keys" || ok "wifi-late uses single-arg json_get_keys radios"
	if [ -f "$WIFI_LATE_INIT" ]; then
		grep -q 'procd_set_param respawn' "$WIFI_LATE_INIT" && bad "wifi-late init still respawns one-shot helper" || ok "wifi-late init is one-shot"
	fi
fi
if [ -f "$ROOT/gwrt-mk-an7581-config.sh" ]; then
	grep -q 'openssl-util' "$ROOT/gwrt-mk-an7581-config.sh" && ok "an7581 generator installs openssl-util cert generator" || bad "an7581 generator missing openssl-util"
fi
if [ -f "$ROOT/target/linux/airoha/dts/an7581.dtsi" ]; then
	awk '/thermal: thermal-sensor@1efbd000/,/};/' "$ROOT/target/linux/airoha/dts/an7581.dtsi" | grep -q '#thermal-sensor-cells = <1>;' && ok "an7581 thermal provider exposes one sensor cell" || bad "an7581 thermal-sensor-cells mismatch remains"
fi
if [ -f "$ROOT/target/linux/airoha/dts/an7581-h3c-hm2004-du.dts" ]; then
	grep -q 'vbus-supply = <&reg_usb_vbus>' "$ROOT/target/linux/airoha/dts/an7581-h3c-hm2004-du.dts" && ok "HM2004 USB VBUS regulator wired" || bad "HM2004 vbus-supply missing"
	grep -q 'wifi_hm2004: wifi@0,0' "$ROOT/target/linux/airoha/dts/an7581-h3c-hm2004-du.dts" && \
	grep -q 'thermal-sensors = <&wifi_hm2004 0>' "$ROOT/target/linux/airoha/dts/an7581-h3c-hm2004-du.dts" && \
	grep -q 'thermal-sensors = <&wifi_hm2004 1>' "$ROOT/target/linux/airoha/dts/an7581-h3c-hm2004-du.dts" && ok "HM2004 wifi thermal zones bind both ids" || bad "HM2004 wifi thermal zones missing"
fi

# NAT66/PD helper: ULA-only br-lan enables masq6/ra_default; public prefix withdraws.
if [ -x "$ROOT/package/gwrt-device-defaults/files/gwrt-ipv6-nat66" ]; then
	mkdir -p "$TMP/natbin" "$TMP/natstate"
	cat >"$TMP/natbin/uci" <<'PY'
#!/usr/bin/env python3
import json, os, sys
p = os.environ["MOCK_UCI_STATE"]
try: s = json.load(open(p))
except Exception: s = {}
args = [a for a in sys.argv[1:] if a != "-q"]
cmd = args[0]
def save(): json.dump(s, open(p, "w"))
if cmd == "get":
    k = args[1]
    if k in s: print(s[k]); sys.exit(0)
    sys.exit(1)
elif cmd == "show":
    cfg = args[1]; seen = set()
    for k, v in sorted(s.items()):
        if not k.startswith(cfg + "."): continue
        rest = k[len(cfg) + 1:]
        if "." not in rest:
            if rest not in seen: print(f"{cfg}.{rest}={v}"); seen.add(rest)
        else:
            sec, opt = rest.split(".", 1); print(f"{cfg}.{sec}.{opt}='{v}'")
elif cmd == "set":
    k, v = args[1].split("=", 1); s[k] = v; save()
elif cmd == "commit": save()
else: sys.exit(2)
PY
	cat >"$TMP/natbin/ip" <<'SH'
#!/bin/sh
if [ "$MOCK_PUBLIC6" = 1 ]; then
	echo '    inet6 240a:42cc:c02:3aa7::1/64 scope global dynamic'
else
	echo '    inet6 fdee:6d03:205d::1/60 scope global noprefixroute'
fi
SH
	chmod +x "$TMP/natbin/uci" "$TMP/natbin/ip"
	printf '%s\n' '{"firewall.zone1":"zone","firewall.zone1.name":"wan","dhcp.lan":"dhcp"}' >"$TMP/natstate/state.json"
	MOCK_UCI_STATE="$TMP/natstate/state.json" PATH="$TMP/natbin:$PATH" MOCK_PUBLIC6=0 sh "$ROOT/package/gwrt-device-defaults/files/gwrt-ipv6-nat66" apply --no-reload
	python3 - "$TMP/natstate/state.json" <<'PY2'
import json, sys
s = json.load(open(sys.argv[1]))
assert s["firewall.zone1.masq6"] == "1" and s["dhcp.lan.ra_default"] == "1", s
PY2
	ok "NAT66 helper enables masq6/ra_default without public prefix"
	MOCK_UCI_STATE="$TMP/natstate/state.json" PATH="$TMP/natbin:$PATH" MOCK_PUBLIC6=1 sh "$ROOT/package/gwrt-device-defaults/files/gwrt-ipv6-nat66" apply --no-reload
	python3 - "$TMP/natstate/state.json" <<'PY2'
import json, sys
s = json.load(open(sys.argv[1]))
assert s["firewall.zone1.masq6"] == "0" and s["dhcp.lan.ra_default"] == "0", s
PY2
	ok "NAT66 helper withdraws masq6/ra_default when br-lan has public prefix"
fi

[ "$FAIL" -eq 0 ] || { echo "FAILED: $FAIL"; exit 1; }
echo "all platform hardening tests passed: $ROOT"
