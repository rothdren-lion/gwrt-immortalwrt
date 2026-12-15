# GWRT Theme Project

This directory is the standalone source and integration entry point for the
GWRT LuCI theme. It is independent of the OpenWrt `package/` scan, so keeping
it in the firmware repository does not create a duplicate package.

## Layout

- `theme/luci-theme-gwrt/`: canonical `luci-theme-gwrt` package source.
- `overlays/`: compatibility files required by the theme, currently the OAF
  per-app checkbox fix and package release.
- `manifest/config.fragment`: theme feature packages enabled for firmware
  builds (OAF, Bandix, Coremark and OTA download tools).
- `theme/luci-theme-gwrt/root/etc/uci-defaults/30_gwrt-banner`: generates the
  SSH login banner from `/etc/openwrt_release`, keeps the firmware version
  aligned with the homepage first card, colors the middle logo row blue,
  shows the DTS model from `/tmp/sysinfo/model` with `/tmp/sysinfo/board_name`
  as fallback, and appends `|https://gwrt.uk` directly to the Source line.
- `scripts/integrate.sh` and `scripts/sync-packages.py` update the flat and
  nested packages and any existing Lite, ZTE and partial project mirrors.
  The default invocation also merges the config fragment and runs `make defconfig`.
  Presets selecting `luci-theme-gwrt-lite=y` use `manifest/config.fragment.lite`
  to keep their own application list and avoid installing both themes.
- `scripts/build-with-theme.sh`: integrates first, then runs the requested
  firmware `make` command.

## Usage

Run these commands from the ImmortalWrt source root after editing the canonical
theme. They preserve the hardware preset and work before the feeds are installed.

```sh
sh gwrt-theme-V3/scripts/integrate.sh --no-config
sh gwrt-theme-V3/scripts/integrate.sh --check --no-config
```

Existing UCI defaults and firmware identifiers stay local to each build.
Lite uses the same theme revision and dashboard for the RE-CP-02 and PZ-L8.
The generator omits optional app, plugin, container and router artwork, along
with PON detection, cards, forms, styles, traffic fallback and RPC permissions.
Ethernet WAN, Wi-Fi, Mesh and device accounting remain shared. The ZTE tree
under `zte-gwrt/` has its own Git history.

With feeds installed and a hardware preset selected, integrate the feature
fragment and build in one command.

```sh
taskset -c 0-5 sh gwrt-theme-V3/scripts/build-with-theme.sh --tree . -j6
```

The wrapper does not switch hardware profiles. Select and validate the target
profile first, then invoke it with the normal build arguments.

Do not edit generated copies under `package/gwrt-theme/luci-theme-gwrt/` after
adopting this workflow. Edit `theme/luci-theme-gwrt/`, run `integrate.sh`, and
verify with `--check`.

## Optical uplinks in the full package

Wrap PON-only code in matching `/* GWRT:PON */` and `/* /GWRT:PON */` comments.
Use `{# GWRT:PON #}` and `{# /GWRT:PON #}` in template markup. The Lite
generator strips those blocks and filters the dashboard ACL. The sync check
rejects unmatched markers and PON references left in generated scripts or styles.

The header discovers `pon` and numbered ports such as `pon0` in
`/sys/class/net` on page load. A VLAN, a board name or an installed plugin
alone cannot create a PON card. An unplugged fiber still leaves the port
visible. Without a port the theme hides optical navigation and skips PON
status requests.

ZTE uses `luci.zte-pon` or the older manager status command. Airoha uses
`ponctl`. TYFZA1 combines the native registration state with optical metrics
from `luci.pon-info`. The line settings link opens the installed platform
plugin. The ZTE panel routes line settings to the plugin's configuration
page and WAN binding to its status page, where a service flow must be
available. The inline VLAN form requires a readable `pon_wan` section,
the executable helper, and a supported `pon0` uplink outside router mode.
WAN accounting prefers the configured uplink and can use a PON port with
carrier when netifd has no WAN device. Kernel-only bytes appear as a
combined total.

Run the following local checks with Node, Playwright, Chrome and ucode installed.
For nonstandard installations, set `GWRT_PLAYWRIGHT`, `GWRT_CHROME`,
`GWRT_TEST_UCODE` and `GWRT_TEST_UCODE_LIB` as needed. The ZTE browser test
uses the plugin and LuCI feed under `zte-gwrt`. Set `GWRT_TEST_LUCI_WWW` to
an extracted firmware's `www` directory to exercise packaged LuCI assets.
The test intercepts all browser requests and simulates configuration writes.

```sh
python3 scripts/tests/test-gwrt-theme-sync.py
sh scripts/tests/test-gwrt-pon-traffic.sh
sh scripts/tests/test-gwrt-traffic-daily.sh
node scripts/tests/test-gwrt-pon-ui.js
node scripts/tests/test-gwrt-zte-pon-ui.js
GWRT_TEST_THEME=package/gwrt-theme-lite/luci-theme-gwrt-lite sh scripts/tests/test-gwrt-pon-traffic.sh
GWRT_TEST_THEME=package/gwrt-theme-lite/luci-theme-gwrt-lite node scripts/tests/test-gwrt-pon-ui.js
sh scripts/gwrt-source-preflight.sh
```

## AP8220 OTA notes

- AP8220 uses board `aliyun,ap8220`, target `qualcommax/ipq807x`, and OTA device manifest `gwrt-ota/stable/devices/aliyun_ap8220.json`.
- `31_luci-theme-gwrt` clears only the old built-in `gwrt-ota.json` manifest URL so the OTA helper can select `devices/<board>.json`.
- `32_gwrt-ota-github-hosts` conditionally adds a tagged `/etc/hosts` GitHub bypass only when DNS returns `198.18/198.19` fake-ip addresses, which was required for AP8220 router-local OTA downloads in the lab.
- Future OTA patches that carry `32_gwrt-ota-github-hosts` should keep `reboot: true` in the manifest, or the OTA backend must execute the script explicitly.

