#!/bin/sh
# Offline regression tests for the cross-platform package/luci-app-usbwan
# using bubblewrap to provide isolated /etc and /sys/class/net.
set -eu
ROOT=${1:?usage: $0 <source-tree>}
ROOT=$(CDPATH= cd -- "$ROOT" && pwd)
PKG="$ROOT/package/luci-app-usbwan"
CTL="$PKG/root/usr/libexec/usbwan/usbwan-ctl.sh"
command -v bwrap >/dev/null 2>&1 || { echo "SKIP: bwrap missing"; exit 0; }
TMP=$(mktemp -d /tmp/usbwan-generic-test.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
FAIL=0
ok() { printf 'PASS %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; FAIL=$((FAIL + 1)); }

mkdir -p "$TMP/bin" "$TMP/etc/config" "$TMP/etc/init.d" "$TMP/sysnet" "$TMP/run"
# Host awk goes through /etc/alternatives, which is hidden by the /etc bind.
AWK_REAL=$(readlink -f /usr/bin/awk)
cat >"$TMP/bin/awk" <<SH
#!/bin/sh
exec "$AWK_REAL" "\$@"
SH
chmod +x "$TMP/bin/awk"

cat >"$TMP/bin/uci" <<'PY'
#!/usr/bin/env python3
import json, os, sys
p = os.environ["MOCK_UCI_STATE"]
try: state = json.load(open(p))
except Exception: state = {}
def save(): json.dump(state, open(p, "w"))
args = [a for a in sys.argv[1:] if a != "-q"]
if not args: sys.exit(1)
cmd = args[0]
if cmd == "get":
    k = args[1]
    if k in state: print(state[k])
    else: sys.exit(1)
elif cmd == "show":
    cfg = args[1]
    for k in sorted(state):
        if k.startswith(cfg + "."):
            v = state[k]
            if "." not in k[len(cfg) + 1:]:
                print(f"{k}={v}")
            else:
                print(f"{k}='{v}'")
elif cmd == "set":
    k, v = args[1].split("=", 1)
    if k.count(".") < 2:
        for old in list(state):
            if old.startswith(k + "."): del state[old]
    state[k] = v; save()
elif cmd == "delete":
    k = args[1]
    for old in list(state):
        if old == k or old.startswith(k + "."): del state[old]
    save()
elif cmd == "add_list":
    k, v = args[1].split("=", 1)
    vals = state.get(k, "").split()
    if v not in vals: vals.append(v)
    state[k] = " ".join(vals); save()
elif cmd == "commit":
    save()
elif cmd == "export":
    print("# mock uci export")
    for k, v in sorted(state.items()): print(f"{k}={v}")
else:
    sys.exit(2)
PY
chmod +x "$TMP/bin/uci"

cat >"$TMP/bin/ip" <<'PY'
#!/usr/bin/env python3
import os, sys
args = sys.argv[1:]
state = os.environ.get("MOCK_IP", "noip")
sysnet = os.environ.get("MOCK_SYSNET", "")
dev = os.environ.get("MOCK_IP_DEV", "usb0")
# find dev name from addr command
if "addr" in args and "dev" in args:
    dev = args[args.index("dev") + 1]
if "link" in args and "set" in args:
    if "dev" in args:
        ldev = args[args.index("dev") + 1]
    elif len(args) > 2:
        ldev = args[2]
    else:
        ldev = "usb0"
    carrier = os.path.join(sysnet, ldev, "carrier")
    if "up" in args and os.path.exists(os.path.join(sysnet, ldev, ".carrier_when_up")):
        open(carrier, "w").write("1\n")
    if "down" in args and os.path.exists(carrier):
        os.remove(carrier)
    sys.exit(0)
if "-4" in args and "addr" in args and "show" in args:
    if state in ("ok", "lease"):
        print(f"2: {dev}    inet 192.168.45.167/24 brd 192.168.45.255 scope global {dev}")
    sys.exit(0)
if "-4" in args and "route" in args and "show" in args and "default" in args:
    print("default via 192.168.1.1 dev eth0 metric 10")
    if state in ("ok", "lease"):
        print(f"default via 192.168.45.1 dev {dev} metric 20")
    sys.exit(0)
sys.exit(0)
PY
chmod +x "$TMP/bin/ip"
cat >"$TMP/bin/ping" <<'SH'
#!/bin/sh
exit 0
SH
cat >"$TMP/bin/nslookup" <<'SH'
#!/bin/sh
printf 'Name:\topenwrt.org\nAddress: 192.0.2.1\n'
exit 0
SH
chmod +x "$TMP/bin/ping" "$TMP/bin/nslookup"
cat >"$TMP/etc/init.d/network" <<'SH'
#!/bin/sh
[ "${MOCK_NETWORK_FAIL:-0}" = "1" ] && exit 1
exit 0
SH
cat >"$TMP/etc/init.d/firewall" <<'SH'
#!/bin/sh
# fw4 test
[ "${MOCK_FIREWALL_FAIL:-0}" = "1" ] && exit 1
exit 0
SH
chmod +x "$TMP/etc/init.d/network" "$TMP/etc/init.d/firewall"
printf 'config interface lan\n' >"$TMP/etc/config/network"
printf 'config zone\n' >"$TMP/etc/config/firewall"
printf 'config usbwan global\n' >"$TMP/etc/config/usbwan"
printf 'config dnsmasq\n' >"$TMP/etc/config/dhcp"
printf 'config gwrt\n' >"$TMP/etc/config/gwrt"
printf 'log-facility=/tmp/dnsq.log\n' >"$TMP/etc/dnsmasq.conf"

setup() {
	rm -rf "$TMP/sysnet" "$TMP/run" "$TMP/backups"
	mkdir -p "$TMP/sysnet" "$TMP/run" "$TMP/backups"
	printf 'config interface lan\n' >"$TMP/etc/config/network"
	printf 'config zone\n' >"$TMP/etc/config/firewall"
	printf 'config usbwan global\n' >"$TMP/etc/config/usbwan"
	printf 'log-facility=/tmp/dnsq.log\n' >"$TMP/etc/dnsmasq.conf"
	cat >"$TMP/state.json" <<'JSON'
{
  "usbwan.global": "usbwan",
  "usbwan.global.enabled": "0",
  "usbwan.global.iface": "usbwan",
  "usbwan.global.ifname": "usb0",
  "usbwan.global.metric": "",
  "network.lan": "interface",
  "network.lan.device": "br-lan",
  "network.wan": "interface",
  "network.wan.device": "eth0",
  "firewall.zone1": "zone",
  "firewall.zone1.name": "wan",
  "firewall.zone1.network": "wan wan6",
  "firewall.zone1.masq": "1",
  "firewall.defaults": "defaults",
  "firewall.defaults.flow_offloading": "0"
}
JSON
}
add_usb_named() {
	local name="$1" carrier="${2:-1}" driver="${3:-rndis_host}"
	mkdir -p "$TMP/sysnet/$name/device"
	printf '%s\n' "$carrier" >"$TMP/sysnet/$name/carrier"
	printf 'up\n' >"$TMP/sysnet/$name/operstate"
	printf '02:11:22:33:44:55\n' >"$TMP/sysnet/$name/address"
	printf '425\n' >"$TMP/sysnet/$name/speed"
	ln -sfn "/drivers/$driver" "$TMP/sysnet/$name/device/driver"
}
add_usb() {
	add_usb_named usb0 "${1:-1}" rndis_host
}
run_ctl() {
	bwrap --ro-bind / / --dev /dev --proc /proc \
		--bind "$TMP" "$TMP" \
		--bind "$TMP/etc" /etc \
		--bind "$TMP/sysnet" /sys/class/net \
		--setenv PATH "$TMP/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
		--setenv MOCK_UCI_STATE "$TMP/state.json" \
		--setenv MOCK_IP "${MOCK_IP:-noip}" \
		--setenv MOCK_IP_DEV "${MOCK_IP_DEV:-usb0}" \
		--setenv MOCK_SYSNET "$TMP/sysnet" \
		--setenv MOCK_NETWORK_FAIL "${MOCK_NETWORK_FAIL:-0}" \
		--setenv MOCK_FIREWALL_FAIL "${MOCK_FIREWALL_FAIL:-0}" \
		--setenv USBWAN_RUN_DIR "$TMP/run" \
		--setenv USBWAN_DNS_GUARD "${USBWAN_DNS_GUARD:-/nonexistent}" \
		--setenv USBWAN_FORCE_FIREWALL_ENV "${USBWAN_FORCE_FIREWALL_ENV:-}" \
		sh "$CTL" "$@"
}
json_get() { python3 -c 'import json,sys; d=json.load(sys.stdin); print(eval(sys.argv[1], {"__builtins__": {}}, {"d": d}))' "$1"; }
state_get() { python3 - "$TMP/state.json" "$1" <<'PY'
import json, sys
s = json.load(open(sys.argv[1])); print(s.get(sys.argv[2], ""))
PY
}

# 1. no USB device
setup
out=$(run_ctl enable usb0 "" || true)
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["ok"] is False and "未检测到 USB 网络设备" in d["error"], d'
[ "$(state_get network.usbwan | wc -c)" -eq 1 ] && ok "no usb0 leaves network untouched" || bad "no usb0 modified network"

# 2. no carrier
setup; add_usb 0
out=$(run_ctl enable usb0 "" || true)
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["ok"] is False and "carrier" in d["error"], d'
[ "$(state_get network.usbwan | wc -c)" -eq 1 ] && ok "no carrier leaves network untouched" || bad "no carrier modified network"

# 3. DNS conflict aborts before config changes
setup; add_usb 1
cat >"$TMP/mock-guard" <<'SH'
#!/bin/sh
echo "duplicate dnsmasq keyword log-facility: conf:1 (log-facility=/tmp/dnsq.log) and /etc/dnsmasq.conf:1 (log-facility=/dev/null)" >&2
exit 1
SH
chmod +x "$TMP/mock-guard"
out=$(USBWAN_DNS_GUARD="$TMP/mock-guard" run_ctl enable usb0 "" || true)
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["ok"] is False and "log-facility" in d["error"], d'
[ "$(state_get network.usbwan | wc -c)" -eq 1 ] && ok "dns conflict leaves network untouched" || bad "dns conflict modified network"

# 4. valid USB WAN: enable writes network/firewall + backup, valid JSON
setup; add_usb 1
MOCK_IP=lease run_ctl enable usb0 "" >"$TMP/out.json" || true
python3 - "$TMP/out.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d.get("ok") is True, d
assert d.get("ifname") == "usb0", d
assert d.get("metric") == "9", d
PY
[ "$(state_get network.usbwan.device)" = usb0 ] && ok "usbwan interface device" || bad "usbwan device missing"
[ "$(state_get network.usbwan.proto)" = dhcp ] && ok "usbwan interface proto dhcp" || bad "usbwan proto wrong"
[ "$(state_get network.usbwan.peerdns)" = 0 ] && ok "usbwan interface peerdns=0" || bad "usbwan peerdns wrong"
case " $(state_get network.usbwan.dns) " in *223.5.5.5*) ok "usbwan interface fixed DNS list (AliDNS)" ;; *) bad "usbwan DNS list missing AliDNS" ;; esac
case " $(state_get network.usbwan.dns) " in *119.29.29.29*) ok "usbwan interface fixed DNS list (DNSPod)" ;; *) bad "usbwan DNS list missing DNSPod" ;; esac
case " $(state_get firewall.zone1.network) " in *" usbwan "*) ok "firewall wan zone membership" ;; *) bad "firewall membership missing" ;; esac
[ "$(state_get usbwan.global.enabled)" = 1 ] && ok "usbwan config enabled" || bad "usbwan config not enabled"
[ -f "$TMP/run/backups/.latest" ] 2>/dev/null || [ -n "$(ls -A "$TMP/run/backups" 2>/dev/null)" ] && ok "usbwan backup created" || bad "usbwan backup missing"
[ -f "$TMP/run/state" ] && ok "usbwan state written" || bad "usbwan state missing"

# 5. reload failure auto-rollback restores config
setup; add_usb 1
cp "$TMP/etc/config/network" "$TMP/network.before"
cp "$TMP/state.json" "$TMP/state.before"
out=$(MOCK_IP=lease MOCK_NETWORK_FAIL=1 run_ctl enable usb0 "" 2>/dev/null || true)
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d.get("ok") is False and d.get("rolled_back") is True, d'
cmp -s "$TMP/etc/config/network" "$TMP/network.before" && ok "network file restored after reload failure" || bad "network file not restored"
grep -q usbwan "$TMP/etc/config/network" && bad "reload failure left usbwan in network file" || ok "reload failure rolls back network config"

# 6. disable removes usbwan and firewall membership
setup; add_usb 1
MOCK_IP=lease run_ctl enable usb0 "" >/dev/null 2>&1 || true
MOCK_IP=lease run_ctl disable >"$TMP/disable.json" || true
python3 - "$TMP/disable.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); assert d.get("ok") is True, d
PY
[ "$(state_get network.usbwan | wc -c)" -eq 1 ] && ok "disable removes network.usbwan" || bad "disable left network.usbwan"
case " $(state_get firewall.zone1.network) " in *" usbwan "*) bad "disable left firewall membership" ;; *) ok "disable removes firewall membership" ;; esac
[ "$(state_get usbwan.global.enabled)" = 0 ] && ok "disable sets enabled=0" || bad "disable enabled flag"

# 7. probe output is valid JSON
setup; add_usb 1
out=$(run_ctl probe)
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert "usb" in d and "firewall" in d and "soc" in d, d'
ok "probe returns valid JSON"

# 8. uw_bool accepts the true/1 forms used by probe fields
bool_out=$(bwrap --ro-bind / / --dev /dev --proc /proc \
	--setenv PATH "$TMP/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
	sh -c '. "$1"; uw_bool true; printf " "; uw_bool 1; printf " "; uw_bool false; echo' _ \
	"$PKG/root/usr/libexec/usbwan/usbwan-lib.sh")
[ "$bool_out" = "true true false" ] && ok "uw_bool accepts true/1 and false" || bad "uw_bool boolean conversion broken"

# 9. iPhone ipheth uses eth%d while config default is usb0
setup; add_usb_named eth1 1 ipheth
out=$(run_ctl probe)
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["usb"]["candidate"] == "eth1" and d["usb"]["candidate_present"] is True, d["usb"]'
ok "probe auto-detects iPhone eth1 despite config usb0"
MOCK_IP=lease MOCK_IP_DEV=eth1 run_ctl enable usb0 "" >"$TMP/ipheth.json" || true
python3 - "$TMP/ipheth.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d.get("ok") is True and d.get("ifname") == "eth1", d
PY
[ "$(state_get network.usbwan.device)" = eth1 ] && ok "stale usb0 request falls back to iPhone eth1" || bad "iPhone eth1 fallback failed"
[ "$(state_get usbwan.global.ifname)" = eth1 ] && ok "usbwan config saves iPhone eth1" || bad "usbwan config did not save eth1"

# 10. configured custom ifname absent, Android usb0 present -> auto candidate usb0
rm -rf "$TMP/sysnet"; mkdir -p "$TMP/sysnet"; add_usb 1
out=$(run_ctl probe)
printf '%s' "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); assert d["usb"]["candidate"] == "usb0" and d["usb"]["candidate_present"] is True, d["usb"]'
ok "probe falls back to Android usb0 when saved eth1 is gone"

# 11. Android RNDIS starts DOWN with unreadable carrier; enable brings it up
setup; add_usb 1
rm -f "$TMP/sysnet/usb0/carrier"
: >"$TMP/sysnet/usb0/.carrier_when_up"
MOCK_IP=lease run_ctl enable usb0 "" >"$TMP/rndis-down.json" || true
python3 - "$TMP/rndis-down.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d.get("ok") is True and d.get("ifname") == "usb0", d
PY
[ "$(state_get network.usbwan.device)" = usb0 ] && ok "RNDIS down interface is brought up before enable" || bad "RNDIS down interface enable failed"

[ "$FAIL" -eq 0 ] || { echo "FAILED: $FAIL"; exit 1; }
echo "all generic usbwan tests passed: $ROOT"
