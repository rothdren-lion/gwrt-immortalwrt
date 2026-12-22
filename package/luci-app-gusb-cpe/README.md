# luci-app-gusb-cpe

Source snapshot pulled from GWRT `192.168.3.3` (`261216-05` / `295f3142`) on
2026-12-18.  It drives the G-CPE Android app's read-only
`/api/summary` over USB tethering and exposes the router-side switch, CGI page
and LuCI iframe.

## Files

- `root/etc/config/gusb-cpe` — UCI config, default `enabled=0`, mode 600.
- `root/etc/init.d/gusb-cpe` — procd service, starts only when enabled=1.
- `root/usr/bin/gusb-cpe-agent.sh` — 5s polling agent, atomic `/tmp/gusb-cpe.{json,meta}`.
- `root/usr/bin/gusb-cpe-ctl` — enable/disable/status switch (JSON only).
- `root/www/cgi-bin/gusb-cpe` — page, `?json=1`, `?meta=1`, `?action=enable|disable`.
- `root/www/luci-static/resources/view/gusb-cpe.js` — transparent LuCI iframe.
- `root/usr/share/luci/menu.d/luci-app-gusb-cpe.json` — LuCI menu entry.
- `G-CPE App` — **not shipped in firmware**. The latest APK pulled from the
  router is staged at `/home/godsun/build/gwrt-gusb-cpe-20261218/g-cpe-latest.apk`
  (27,608,012 bytes, SHA-256 `890645bf3ae07212fe9d35578895c76bab164eaeffdb321935273c1379f8eb2b`)
  for upload to GitHub; older copy is in `raw/`. The page links to
  `https://github.com/rothdren-lion/G-CPE/releases/latest/download/g-cpe.apk`
  by default; override with `uci set gusb-cpe.main.apk_url=...`.
- `root/usr/libexec/gusb-cpe/usb-ref.sh` — detailed local USB reference JSON
  (`/cgi-bin/gusb-cpe?ref=1`), combining sysfs/UCI with optional
  `luci-app-usbwan` status/probe (probe cached 30s under `/tmp`).
- `root/usr/libexec/gusb-cpe/ref.d/README` — extension hook: future PCIe/USB
  CPE modules can drop an executable `*.sh` that prints one JSON module object;
  it is appended to the `modules` array and rendered generically in the
  “USB 详细参考” section.

## Changes made while importing

- Clean default config (`enabled=0`, `phone_ip=''`, comments) + ensure mode 600.
- Agent keeps an explicitly empty `token` empty (does not force `abc123`).
- `gusb-cpe-ctl` ensures wan zone membership, `masq=1`, `mtu_fix=1`, missing
  `fullcone=1`, and a `lan -> wan` forwarding rule; output stays JSON-only.
- CGI action hides stderr and returns a JSON fallback; uses `var(--warn)` for
  the error line and places it at the bottom; handles missing RSRP gracefully.

Original untouched device files are archived at
`/home/godsun/build/gwrt-gusb-cpe-20261218/raw/` with `device-manifest.txt`.
