# WORKLOG 2026-12-03 — IPQ60xx 四机型 Honk + EasyTier + DDNS 构建

## 目标

用户要求：SS-01、CS-07、JDC AX5、NN6000 一起编译，沿用 SS-01 现有的 Honk 配置，
加 DDNS 插件，源码和插件都用最新，走 GitHub Actions（提交 m00002、m00009）。

## 机型与路径

| 机型 | target 设备 | 说明 |
|---|---|---|
| JDCloud RE-SS-01 | `jdcloud_re-ss-01` | 沿用 NSS 有线/无线栈 |
| JDCloud RE-CS-07 | `jdcloud_re-cs-07` | 无无线，PPE/EDMA |
| Link NN6000 v2 | `link_nn6000-v2` | eMMC，PPE/EDMA |
| Redmi AX5 JDCloud | `redmi_ax5-jdcloud` | 新移植，IPQ6000 + NSS，eMMC |

AX5 在 gwrt/master 无支持，按 vikingyfy/owrt(QWRT) 的板级信息移植，并改为与
SS-01 相同的 `ipq6018-ess-nss.dtsi` + `dp2..dp5` 拓扑（QCA8075 PHY 1–4 不变）。

## 改动

- 新增 `target/linux/qualcommax/dts/ipq6000-ax5-jdcloud.dts`
- `target/linux/qualcommax/image/ipq60xx.mk` 新增 `redmi_ax5-jdcloud`
  （`Device/FitImage` + `Device/EmmcImage`，KERNEL_SIZE 6144k，DTS config@cp03-c1）
- 板级文件接入：01_leds、02_network（lan1 lan2 lan3 / wan）、11-ath11k-caldata
  （`0:ART` 0x1000 0x10000）、platform.sh（eMMC BOOTCONFIG 分区判断）
- 新增 `scripts/gwrt-mk-ipq60xx-honk-multi-config.py`：以 SS-01 honk 种子为基线，
  删除其它代理内核，选 Honk/EasyTier/DDNS，生成 4 设备 multi-profile 配置，
  NSS 仅在 SS-01/AX5 打开，CS-07/NN6000 走 PPE/EDMA
- 新增 `scripts/gwrt-validate-ipq60xx-honk-multi.py`：校验配置与 4 份 manifest
- 新增 `configs/ipq60xx-honk-multi-feeds.conf`：7 个上游 feed 用最新 HEAD，
  daeuniverse 固定 `bb039381`（Honk v0.1.0-beta.6）
- 新增 `.github/workflows/gwrt-ipq60xx-honk-multi.yml`
- 同步 `package/gwrt-theme/luci-theme-gwrt/luci-theme-gwrt` 嵌套副本
  （master 上 `index_gwrt.ut`/`Makefile` 与 canonical 不一致，导致 preflight 失败）

## 本机验证

- `make defconfig` rc=0（仅 feeds 内 qt5 递归依赖告警）
- `scripts/gwrt-validate-ipq60xx-honk-multi.py .config` 通过
- `scripts/gwrt-source-preflight.sh` 通过（含 multi-profile 选择测试）

## 风险 / 待验证

- AX5 为新 DTS，未在本机交叉编译；eMMC 分区、LED、WAN/LAN 映射和无线校准变体
  `Redmi-AX5-JDCloud` 需实机确认
- 上游 feed 用最新 HEAD，可能与 `gwrt-overlays/feeds` 存在兼容差异
- 四机型共用一个 multi-profile 构建，任一 device 包缺失会导致该镜像失败

## 构建迭代记录

- 运行 46939593276（261203-01）：target 阶段 DTB 失败，
  `cc1: fatal error: ../dts/ipq6000-ax5-jdcloud.dts` — qualcommax 默认
  `DEVICE_DTS = $(SOC)-$(lastword $(subst _, ,$(1)))`，AX5 解析为
  `ipq6000-ax5-jdcloud`，已重命名文件。
- 运行 46976865561（261203-02）：AX5 DTB 通过，NN6000 v2 失败于
  `ipq6018-512m.dtsi:9.1-16 Label or path ramoops_region not found`。
  6.18 内核与补丁均不再定义 `ramoops_region`（`CONFIG_PSTORE` 关闭），
  该覆写为历史遗留，已在 512m dtsi 内补上 reserved-memory 节点定义。
- 本机用 linux-6.18.62 源码 + 0906 wifi 补丁 + repo files/include 头文件
  与 dtc 1.7.2 预编译四份 DTB，全部通过（SS-01/CS-07/NN6000 v2/AX5）。
- 运行 46999722988（261203-03）：四份 DTB 全部通过，image 阶段失败：
  `jdcloud_re-cs-07-uImage.itb is too big: 104205564 > 12582912`。
  原因是 seed 打开 `CONFIG_TARGET_ROOTFS_INITRAMFS`，在 per-device rootfs
  模式下 initramfs 内核与普通 `Image` 共用 build 目录，FIT 取到内嵌整包
  rootfs 的内核（gzip 后约 100 MB）。生成器已显式关闭
  `TARGET_ROOTFS_INITRAMFS`（本次只交付 sysupgrade/factory），本地
  `make defconfig` 后仍为 not set，validator 通过。
- 运行 47027845694（261203-04）：DTB 与内核均通过，image 安装失败于
  `gwrt-wifiroam-v5 / kmod-nss-wifi-drv / nss-eip-firmware (no such package)`。
  per-device 包列表只影响镜像安装，不会触发编译；改为全局 `=m`（编译不安装），
  由 SS-01/AX5 的设备列表安装。
- AX5 内核分区 6144k，带 BTF 的内核 6.92MB（`.BTF` 为 ALLOC 段，约占 1.5MB
  压缩体积），无法放入。生成器新增 `--devices` 与 `--no-btf`：AX5 单独构建，
  关闭 BTF/Honk，保留 EasyTier/DDNS。
- run 5/6（261203-05 SS-01/CS-07/NN6000、261203-06 AX5）同时在 `nss-wifi-drv` 失败：
  `nss_core.c:35: fatal error: linux/soc/qcom/qca_edma.h: No such file or directory`。
  该头文件与它要求的 `qca_edma_cpu_queues_*`/`qca_ppe_fw_booted` 导出只存在于
  `cs02-ppe-only-261202`（无关历史，无法直接合并），当前 base 的 qca_edma/qca_ppe
  驱动不提供。原 config 里的 NSS 无线（`kmod-nss-wifi-drv`）在本树本来就没有编过：
  run 01-04 因生成器整组剔除 NSS 而未编译它，本次改为全局 =m 后暴露。
- 处理：本次 SS-01/AX5 走原生 ath11k，NSS 只保留有线侧 kmod-qca-nss-dp/drv/
  bridge-mgr/vlan-mgr/ecm/ssdk 与固件；`kmod-nss-wifi-drv` 从包集移除并在生成器注释。
  离线校验：3 机型（261203-07）与 AX5 去 BTF（261203-08）defconfig/校验均通过。
- run 7/8（261203-07/08）仍编 nss-wifi-drv：生成器把 seed 里的 `=y` 统一改 `=m`
  时按前缀 `kmod-nss-` 命中，覆盖了"移除"意图。改为对该包显式 unset，
  离线 `.config` 变为 `# CONFIG_PACKAGE_kmod-nss-wifi-drv is not set`，
  两套配置 defconfig/校验通过（261203-09/10）。
- run 10（261203-10 AX5）构建与出图都通过，倒在校验器：多机型构建未产出
  per-device `.manifest`（`Image/Manifest` 只在 install 阶段按 PROFILE 写一份），
  `expected exactly one manifest for redmi_ax5-jdcloud, found 0`。校验器改为：
  有 manifest 时按机型核对包，没有时以镜像文件存在为准（包选择已在 .config 校验）；
  artifact 上传改 `if: always()`，失败也能拿到已出镜像。
- run 11/12（261203-11 三机型、261203-12 AX5）镜像全部产出并通过校验；脚本尾行
  `grep -c ...DEVICE_.*=y$` 在多机型下计数为 0，`set -o pipefail` 把 `grep -c` 的
  退出码 1 当失败，故 run 显示红。改为 `|| true`。
- 实物校验：SS-01 632 包（honk/easytier/ddns/gwrt-wifiroam-v5/ipq-wifi-jdcloud_re-ss-01/
  kmod-qca-nss-dp/wpad-openssl），CS-07 621 包（honk/easytier/ddns/kmod-qca-ppe，无 wpad），
  NN6000 v2 624 包（honk/easytier/ddns/ipq-wifi-link_nn6000/kmod-qca-ppe），
  AX5 626 包（easytier/ddns/ath11k-firmware-ipq6018-ddwrt/ipq-wifi-redmi_ax5-jdcloud，
  无 honk）；AX5 FIT 5,849,400 字节 < 6 MiB，rootfs 位于 0x600000。
- sha256：SS-01 factory 3f7ded57…, sysupgrade a3e0ba07…；CS-07 factory b16523cc…,
  sysupgrade 083976e4…；NN6000 v2 factory 6076d08b…, sysupgrade 85f9e884…；
  AX5 factory 70067fd7…, sysupgrade be39c4c2…。
- run 13（47238792918，三机型）/ run 14（47238807846，AX5）全绿 23/23。产物
  `/home/godsun/build/gwrt-releases/{ss01-honk-261203-13,cs07-honk-261203-13,
  nn6000v2-honk-261203-13,ax5-jdcloud-261203-14}/`，均含 factory/sysupgrade/sha256sums。
  sha256（sysupgrade）：SS-01 `311051d842f67e0bbe9fe2fae054f2a1a4fa7595f577a2dba9e8521610d156df`、
  CS-07 `2b6c62b1ea3795c649c6ae7bf67b8858f5244ba3d44ec5fcce8e5473236defea`、
  NN6000 v2 `7990384a962be1b805470a20ecd3ca0865709a376235283593102615dbbb4f05`、
  AX5 `3d6ca8a45552913bb1b5d692cd8c0b9f47d8d4a6e329c989513031bc7fdd4b90`。
- 逐机型 rootfs 复核（squashfs 解包 apk db）：SS-01 632 包（honk/wifiroam v5/ipq-wifi ss01/
  nss-dp/wpad）、CS-07 621 包（honk/ppe，无 wpad）、NN6000 v2 624 包（honk/link wifi/ppe/wpad）、
  AX5 626 包（easytier/ddns/ath11k ddwrt 固件/ipq-wifi ax5，无 honk）；AX5 FIT 5,849,404 < 6 MiB。
- 未刷机、未上机。SS-01/AX5 本轮无 NSS 无线卸载（原生 ath11k），需实机验证无线与
  AX5 的 eMMC/U-Boot 分区识别。
