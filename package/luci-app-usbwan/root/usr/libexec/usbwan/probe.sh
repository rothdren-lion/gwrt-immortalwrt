#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Standalone runtime probe report (JSON).  See README.md for field meanings.
SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
. "$SELF_DIR/usbwan-lib.sh"
. "$SELF_DIR/usbwan-json.sh"
uw_json_probe
