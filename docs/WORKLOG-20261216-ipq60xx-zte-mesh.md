# 2026-12-16 IPQ60xx 四机型接入 ZWRT EasyMesh（替代 wifiroam）与主题 r139

## 目标

按 AN7581 序列做法把 ipq6000 四机型（SS-01 / CS-07 / NN6000 v2 / Redmi AX5）
的旧 wifiroam 无线漫游组网替换为 ZWRT EasyMesh（`zte-meshd` +
`luci-app-zte-mesh`）；主题使用当前最新 r139（含 PON/硬件 DPI 改动）并合入
AN7581 的 EasyMesh 首页卡片/ACL/机型图库。ipq60xx 与 AN7581 一样没有硬件
DPI，OAF/appfilter 保持原样保留。

## 改动

- `scripts/gwrt-mk-ipq60xx-honk-multi-config.py`：安装 `zte-meshd`、
  `luci-app-zte-mesh`、`rpcd-mod-ucode`、`ucode-mod-fs/ubus/uci/uloop`；
  移除 `gwrt-mesh-apmode`、`gwrt-mesh-led`、`gwrt-wifiroam-v5`（含 SS-01
  设备包）、`gwrt-wifiroam-v5-art`、`wifiroam`、`luci-app-wifiroam`、
  `luci-i18n-wifiroam-zh-cn`；保留 `appfilter`/`kmod-oaf`/`luci-app-oaf`。
- `scripts/gwrt-validate-ipq60xx-honk-multi.py`：必装项加入 zte-mesh 与 OAF
  三包，禁止旧 wifiroam/legacy mesh 包，SS-01 设备包去掉 `gwrt-wifiroam-v5`。
- `package/gwrt-device-defaults/Makefile`：仅当目标不是 airoha 且不是
  qualcommax 时才安装 wifiroam 离线 APK/首启覆盖层；保留 13 个 USB 网卡驱动
  依赖（含安卓 RNDIS `kmod-usb-net-rndis`、Apple iPhone `kmod-usb-net-ipheth`
  及 RTL8152/ASIX/AQC111 等常见 USB 网卡），生成器与校验器显式要求。
- `package/gwrt-agent` + `json.uc`：按 AN7581 改为 `luci.zte_mesh get_dashboard`
  与 `zte.mesh` 控制（配对/解绑/角色/开关/SSID 同步），新增
  `mesh-zte`/`mesh-discover`；保留现有 r13 更新/IPv6/插件清单与 wifiroam 回退。
- `package/zte-meshd`、`package/luci-app-zte-mesh`：同步 AN7581 最新版
  （默认 SSID `gwrt-mesh`/密钥、`96_zte-mesh-defaults` 迁移、WPS 仅
  `enabled=1` 接管、EasyMesh 页面机型图）。
- 主题：规范源 `gwrt-theme-V3/theme/luci-theme-gwrt` 合入 AN7581 的 EasyMesh
  首页卡片；ACL 去掉 wifiroam、增加 `luci.zte_mesh`，保留 `gwrt-dpi`；补齐
  主题自带 5 张机型图并切到主题图库；经 `integrate.sh --no-config` 同步
  flat/nested/lite/mirror 副本。
- 测试：更新 `test-gwrt-mesh-ui.js`、`test-zte-mesh-port.sh`，迁入
  `test-zte-mesh-wps-gate.sh`、`test-zte-mesh-router-art.js` 并接入
  `gwrt-source-preflight.sh`。

## 本地验证

- `sh scripts/gwrt-source-preflight.sh` 通过（含主题同步、zte-mesh 移植/WPS
  门控/机型图测试、hw-dpi、主题安全与 lite 副本检查）。
- `python3 scripts/gwrt-mk-ipq60xx-honk-multi-config.py 261216-01` 生成四机型
  配置，`gwrt-validate-ipq60xx-honk-multi.py .config` 通过；配置确认
  `zte-meshd=y`、`luci-app-zte-mesh=y`、OAF 三包=y，无旧 wifiroam/legacy mesh。
- 未本地编译固件；推送 GitHub 分支触发四机型编译（三机型 + AX5 去 BTF）。
