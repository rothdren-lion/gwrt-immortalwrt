#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# CLI/RPC backend for luci-app-usbwan.  Every invocation produces one JSON
# object on stdout.  Only root/rpcd calls this script; UI never runs commands
# directly.

SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$SELF_DIR/usbwan-lib.sh"
. "$SELF_DIR/usbwan-json.sh"

uw_fail_json() {
	printf '{"ok":false,"error":%s}\n' "$(uw_json_str "$1")"
}

case "${1-}" in
	probe)
		uw_json_probe
		;;
	status)
		uw_json_status
		;;
	diagnose)
		uw_json_diagnose
		;;
	enable)
		uw_enable "${2-}" "${3-}" || true
		;;
	disable)
		uw_disable || true
		;;
	selftest)
		if [ -x "$SELF_DIR/selftest.sh" ]; then
			_out=$("$SELF_DIR/selftest.sh" 2>&1)
			_rc=$?
		else
			_out="selftest.sh missing"
			_rc=1
		fi
		if [ "$_rc" = 0 ]; then _ok=true; else _ok=false; fi
		printf '{"ok":true,"passed":%s,"output":%s}\n' "$_ok" "$(uw_json_str "$_out")"
		;;
	*)
		uw_fail_json "未知操作"
		exit 1
		;;
esac
