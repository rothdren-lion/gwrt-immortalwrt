#!/bin/sh
# gusb-cpe agent: polls the phone's read-only /api/summary over USB tethering.
# Carrier-agnostic: everything shown comes from the phone JSON.
CONF=/etc/config/gusb-cpe
get_opt() { uci -q get "gusb-cpe.main.$1" 2>/dev/null; }

OUT=/tmp/gusb-cpe.json
META=/tmp/gusb-cpe.meta
LAST_OK=0

write_meta() {
  # $1 status, $2 gw, $3 iface, $4 now
  printf '{"status":"%s","gw":"%s","iface":"%s","wan_ip":"%s","port":"%s","ok":%s,"last_ok":%s}\n' \
    "$1" "$2" "$3" "$5" "$PORT" "$4" "$LAST_OK" > "$META.tmp" && mv -f "$META.tmp" "$META"
}

usb_ifaces() {
  ls /sys/class/net 2>/dev/null | grep -E '^(usb|rndis|ncm)'
}

find_gateway() {
  out=$(ip -4 route show default 2>/dev/null | awk '
    /^default / {
      gw=""; dev="";
      for (i = 1; i <= NF; i++) {
        if ($i == "via") gw = $(i + 1);
        if ($i == "dev") dev = $(i + 1);
      }
      if (gw != "" && dev ~ /^(usb|rndis|ncm)/) { print gw, dev; exit }
    }')
  if [ -n "$out" ]; then echo "$out"; return; fi
  for d in $(usb_ifaces); do
    gw=$(ip -4 route show dev "$d" 2>/dev/null | awk '/ via / {print $3; exit}')
    [ -z "$gw" ] && gw=$(ip -4 neigh show dev "$d" 2>/dev/null | awk '/lladdr/ {print $1; exit}')
    if [ -n "$gw" ]; then echo "$gw $d"; return; fi
  done
}

while true; do
  NOW=$(date +%s)
  ENABLED=$(get_opt enabled)
  PORT=$(get_opt port); [ -z "$PORT" ] && PORT=8088
  if uci -q get gusb-cpe.main.token >/dev/null 2>&1; then
    TOKEN=$(get_opt token)
  else
    TOKEN=abc123
  fi
  INTERVAL=$(get_opt interval); [ -z "$INTERVAL" ] && INTERVAL=5
  PHONE_IP=$(get_opt phone_ip)

  if [ "$ENABLED" != "1" ]; then
    sleep "$INTERVAL"
    continue
  fi

  GW="$PHONE_IP"
  IFACE=""
  if [ -z "$GW" ]; then
    set -- $(find_gateway)
    GW="$1"
    IFACE="$2"
  fi
  WAN_IP=""
  CHECK_IF="$IFACE"
  [ -z "$CHECK_IF" ] && CHECK_IF=$(usb_ifaces | head -n 1)
  if [ -n "$CHECK_IF" ]; then
    WAN_IP=$(ip -4 addr show dev "$CHECK_IF" 2>/dev/null | awk '/inet / {sub(/\/.*/, "", $2); print $2; exit}')
  fi

  if [ -z "$GW" ]; then
    write_meta "down" "" "$IFACE" "$NOW" "$WAN_IP"
    sleep "$INTERVAL"
    continue
  fi

  TMP=$(mktemp /tmp/gusb.XXXXXX 2>/dev/null || echo /tmp/gusb.tmp)
  # USB peers are allowed passwordless; token is only a fallback for older app builds.
  wget -q -T 6 -O "$TMP" "http://$GW:$PORT/api/summary" 2>/dev/null
  if [ $? -ne 0 ]; then
    sleep 1
    wget -q -T 6 -O "$TMP" "http://$GW:$PORT/api/summary" 2>/dev/null
  fi
  if [ $? -ne 0 ] && [ -n "$TOKEN" ]; then
    wget -q -T 6 -O "$TMP" --header "X-Token: $TOKEN" "http://$GW:$PORT/api/summary" 2>/dev/null
  fi
  if [ -s "$TMP" ]; then
    mv -f "$TMP" "$OUT"
    LAST_OK="$NOW"
    write_meta "ok" "$GW" "$IFACE" "$NOW" "$WAN_IP"
  else
    rm -f "$TMP"
    if wget -q -T 4 -O /dev/null "http://$GW:$PORT/" 2>/dev/null; then
      write_meta "auth" "$GW" "$IFACE" "$NOW" "$WAN_IP"
    else
      write_meta "down" "$GW" "$IFACE" "$NOW" "$WAN_IP"
    fi
  fi
  sleep "$INTERVAL"
done
