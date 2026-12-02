# WORKLOG-20261202-rtl9617c-driver-update — RTL9617C 上游驱动更新批量接入

## 1. 背景与目标

用户指示（原话）：「一起撸它」（承接 m00629 的 GitHub 上游调研）。
目标：把调研发现的所有 RTL9617C 上游更新一次性接入 GWRT TYFZA1 构建树，
本地验证后推 CI。

主力上游：lyq1996/rtl9617c-openwrt（补丁最全的父移植，patches-6.18 44 个）、
crysister/rtl9617c-immortalwrt（同为 6.18.64 内核，快照更新）；驱动/LuCI
解耦仓来自 crysister（pe-offload/wfo/pe/qos-v2/fttr-luci/pon），FTTR 控制器
来自 LazuliKao/openwrt-fttr（含 TYFZA1 平台支持）。

## 2. 接入内容

提交链（分支 rtl9617c-driver-update-261202，自 rtl9617c-integrate-6.18.64）：
a9a55652 →（并行会话）a3494d06、d18a8cab → 46e8ab68、ba0ed5d2、
ffad2a1d（文档）、5ff8961d（Wi-Fi/WFO 数据通路，见 §2.2）。
另 master 收 ab03116f（mac80211 侧，供分支 CI 的 master→分支 package/ 同步层）：
c01e0495 → ab03116f。

补丁（target/linux/rtl9617c/patches-6.18，31→43 个）：
- 新增 401-mtd-nand-bbt-fix-genmask-shift-overflow、402-mtd-spinand-gsto
  （两上游内容一致）。
- 新增 651-netfilter-flowtable-vlan-used-keys。
- 新增 743-net-skbuff-rtl9617c-wifi-miss、744-arm64-csum-carry-chain、
  745-udp-mapped-connected-route-cache、746-rtl9617c-wifi-rps-flow-balance、
  748-rtl9617c-bridge-local-udp-egress、749-rtl9617c-ipv4-udp-linear-send、
  750-rtl9617c-bridge-ipv4-udp-neigh-egress、751-rtl9617c-wifi-ax3000-datapath。
- 撤回未合入：656-netfilter-flowtable-offload-dslite-6rd 与 lyq1996 新版
  654/655。二者依赖 lyq1996 自身迭代后的 flowtable 基线（其 654 由 19,920
  字节扩到 29,429 字节，重写 nf_flow_table_path.c / netdevice.h 大量上下文），
  在当前 CI 已验证序列上 hunk 大面积失败（本地复现：新版 654 于
  nf_flow_table_path.c 9/10 hunk 失败；656 22 hunk 失败）。处置：保持旧版
  654/655，656 暂不入树，待与上游对齐基线后单独再合。

config-6.18 与两上游逐字节对齐（7 行）：CONFIG_ARM64_ERRATUM_2441007=y、
CONFIG_ARM64_WORKAROUND_REPEAT_TLBI=y、CONFIG_RTL9617C_WIFI=y、
CONFIG_STREAM_PARSER=y、CONFIG_TLS=y、CONFIG_TLS_DEVICE not set、
CONFIG_TLS_TOE not set。

新增硬件卸载/FTTR 包（gwrt-mk-tyfza1-config.sh 两个新块）：
- kmod-rtl9617c-pe、rtl9617c-pe-offload、kmod-rtl9617c-wfo、
  rtl9617c-wfo-firmware、luci-app-rtl9617c-pe（PE 块）；
  kmod-tyfza1-cane-fpga、openwrt-fttr、luci-app-fttr（FTTR 块）。
  qos-v2 只登记不选（与 qos v1 CONFLICTS，默认保留 v1）。
- 接入方式：crysister 的 pe-offload、wfo、pe、qos-v2、fttr-luci 五个单包仓
  的 Makefile 在仓根，OpenWrt feed 扫描会生成空目录项使 make 报
  「目标模式不含有%」而全树失败（本地实测复现），故按既有 pon/pon-control
  的做法以 in-tree git submodule 接入，SHA：
  pe-offload 2930350a671fd3d0240576e4a4352241a1bb9b3f、
  wfo c51f4bc3c19b4d95a7ca79acd1325dc6f374c752、
  pe e94eabd7c93386568dafc3d185f5cf7426a6e2dd、
  qos-v2 9d8075dcbc2c444cc0fdcda5b3118d4d8904c5be（不选）、
  fttr-luci 3b1dae990766d0021da758bdf431b96a40f613ca。
- LazuliKao/openwrt-fttr 为多包源码仓（Makefile 在子目录），作 feed 正常，
  以 configs/tyfza1-feeds.conf 的 `src-git openwrt_fttr ...^e4c903b` 固定。
- pon pin 2e760f17 → ee1ea638（pon-info/小区家用查询开关）。
- 已知坑：luci-app-rtl9617c-fttr 仓的 PKG_NAME 实为 luci-app-fttr，
  生成器按 PKG_NAME 选包（首版按仓名写符号，被 defconfig 静默丢弃）。

## 2.2 Wi-Fi/WFO 数据通路补全（run49 失败后的第二轮接入）

run49（46844177413）在 Build firmware 红于：
`ERROR: module '.../mac80211-regular/backports-7.2/drivers/net/wireless/realtek/rtw89/rtw89_core.ko' is missing.`（kmod-rtw89-6.18.64.7.2-r15）。
本地复查明了两层原因：

1. KernelPackage/rtw89（package/kernel/mac80211/realtek.mk，HIDDEN）只装
   rtw89_core.ko，必须由芯片变体（rtw89-8852ce/8192xbe）选中
   RTW89_CORE 才会编译；而我们的 realtek.mk 没有 8192xbe，也没有 AP
   firmware 变体，生成器只选了 kmod-rtw89（由新 wfo 的
   DEPENDS +kmod-rtw89 带出）。
2. 上游 rtl9617c 无线栈比我们此前认识的「只有 backports 补丁」多一半：
   内核侧 WFO 数据通道（CONFIG_RTL9617C_WIFI）整个缺失——
   files-6.18 的 Kconfig `config RTL9617C_WIFI tristate`、Makefile
   `obj-$(CONFIG_RTL9617C_WIFI) += rtl9617c-wifi.o` 与 ni/ni_wifi.o、
   rtl9617c-wifi.c/rtl9617c-wifi-format.h/ni_wifi.c 均不在树。
   缺失时 modpost 报
   `ERROR: modpost: "rtl9617c_wfo_register_backend" [rtl9617c-wfo.ko] undefined!`
   （本地实测）。config-6.18 的 CONFIG_RTL9617C_WIFI=y 因内核无此符号
   被静默丢弃。

接入：
- mac80211 侧（随分支 5ff8961d，并同内容进 master ab03116f，因 CI 的
  master→分支同步只覆盖 package/）：rtl/100-wifi-rtw89-ap-firmware-variant、
  101-factory-calibration、102-8852c-ap-firmware-support、103-add-8192xbe、
  104-ap-led-and-fw-warn、105-ap-ra-and-txpwr、106-rtl9617c-wfo；
  realtek.mk 增加 KernelPackage/rtw89-8192xbe（FILES rtw89_8192xb.ko/
  rtw89_8192xbe.ko，DEPENDS kmod-rtw89-pci + rtl8192xbe-ap-firmware）与
  config-$(...) += RTW89_8192XB RTW89_8192XBE，8852ce 改依赖
  rtl8852ce-ap-firmware；PKG_RELEASE 15→16；新增
  package/firmware/rtw89-ap-firmware（无 clang 依赖，直接装
  rtw8852c_ap_fw.bin 767,936 B + rtw8192xb_ap_fw.bin 767,408 B）。
  106 以 `ifneq ($(CONFIG_RTL9617C_WIFI),)` / rtl9617c-wfo.h 存在性
  双保险包裹，非 rtl9617c 目标零影响。
- subsys 补丁 610-mac80211-rx-shortcut-state、611-inline-rx、
  612-rx-ba-unfiltered-sync、613-rtl9617c-tcp-ack-coalesce；
  611 首 quilt 失败（GWRT base 无 IEEE80211_HW_AP_REMOVAL_BEACON_HOLD），
  已就地改 hunk（flags 枚举 + debugfs FLAG 两处）后 610-613 全平。
- 内核侧：files-6.18/ 与上游逐字节对齐（rsync，见上文 122 文件），
  含 Kconfig/Makefile/三源文件；621 之前的 ni_wifi 依赖由 Makefile
  一并引入（ni_l2_sec/ni_pie 上游同样有，无我方独有文件）。
- 板级芯片事实（DTS：rtk-taurus.dtsi + rtl9617c-tianyi-tyfza1-2p5g.dts）：
  5G wifi@0,0 compatible pci10ec,c852（RTL8852CE AP 固件）+
  2.4G wifi@0,0 compatible pci10ec,0192（RTL8192XBE，rtw89 家族），
  对应 rtw89-8852ce + rtw89-8192xbe 双芯片选型。
- 生成器无线块改写：wpad-mbedtls/wifi-scripts/iw/wireless-regdb/
  kmod-mac80211/kmod-cfg80211/kmod-rtw89/kmod-rtw89-pci/
  kmod-rtw89-8852ce/rtl8852ce-ap-firmware/kmod-rtw89-8192xbe/
  rtl8192xbe-ap-firmware（原注释「关闭 backports 版」有误：rtw89 依赖链
  会自动带回 kmod-mac80211，已更正）。

## 3. 本地验证（/home/godsun/build/tyfza1-build，-j6）

第一轮（46e8ab68/ba0ed5d2）：
- 生成器 + make defconfig：无告警，新包符号全部就位。
- make target/linux/compile -j6：43 补丁全量应用，vmlinux 编出，0 error。
- make package/rtl9617c-pe-offload/compile：OK（含配套 PE 固件）。
- make package/luci-app-rtl9617c-pe/compile：OK。
- make package/feeds/openwrt_fttr/tyfza1-cane-fpga/compile：OK。
- openwrt-fttr（Rust）：本地不可达 static.rust-lang.org（直连被墙、
  本机代理 7890 拒连），CI 工作流自带 Rust/bpf-linker 安装步。
- kmod-rtl9617c-wfo：其 firmware 子包要求宿主 clang 17-19 + ld.lld，
  本机缺失，同样留待 CI。

第二轮（5ff8961d）：
- files-6.18 同步后重编内核：CONFIG_RTL9617C_WIFI=y 生存，
  rtl9617c-wifi.o + ni/ni_wifi.o 进 vmlinux，0 error。
- mac80211 干净重编（~318 s）：7 个 rtl 补丁 + 610-613 全平；
  backports .config 出现 CPTCFG_RTL9617C_WIFI=y（内核 .config 传播），
  rtw89_core.ko 含 wfo.o；产出 apk：kmod-rtw89-6.18.64.7.2-r16、
  kmod-rtw89-8192xbe-r16、kmod-rtw89-8852ce-r16、kmod-rtw89-pci-r16、
  rtl8192xbe-ap-firmware-1、rtl8852ce-ap-firmware-1。
- make package/rtl9617c-wfo/compile：kmod 段 `make -C linux-6.18.64
  M=kmod modules` 链接通过（run49 的 undefined 错误消失）；包失败仅剩
  firmware 段 `clang is required`（本地无 clang，CI 具备）。

## 4. CI

- run 46844177413（tyfza1-run49，ba0ed5d2）：其余步骤全绿，Build firmware
  红于 kmod-rtw89 缺失（见 §2.2），未产出镜像。
- run 46912318730（tyfza1-run50，5ff8961d）：**success**（2026-12-02T17:04:13Z，
  ~1h41m）。全程 25 步全绿：Generate TYFZA1 config 打出
  rtw89/rtw89-pci/rtw89-8852ce/rtw89-8192xbe/rtl8192xbe-ap-firmware 选型，
  Install build dependencies 装 clang 18（wfo pe-radio.bin 编译就绪），
  Build firmware 出 vmlinux + 全部新包（pe-offload/pe-LuCI/wfo/wfo-firmware/
  cane-fpga/fttr/fttr-LuCI/rtw89-ap-firmware），wifiroam qemu 四组 PASS，
  Verify image checksums 全 `: OK`，Upload firmware artifact 成功。
  产物 `gwrt-tyfza1-20261202-01`（115,938,920 字节，较 run48 增约 20 MB，
  即 WiFi/PE/FTTR 栈）；sysupgrade
  `d925c7b3a7e384e21d1e6db105f6ecb570728bb9d56391f5326ec32d386a2829`，
  initramfs-recovery
  `e2570259510db1af257525f6eb6261ff0291f9f0f15081861f46d98b2cffd990`；
  本地留档 /tmp/tyfza1-run50/bin/targets/rtl9617c/generic/。

## 5. 回滚与边界

- 回滚：git revert 5ff8961d ba0ed5d2 46e8ab68（master 侧 revert
  ab03116f）即可退回 31 补丁 + 旧 pon pin 状态；submodule 旧 pin
  内容未被覆盖。
- 未验证边界：实机射频功能（8852CE/8192XBE 双芯片 AP、WFO/PE 卸载转发、
  Cane FPGA 与 FTTR 控制器）未上机验证；lyq 654/655/656/747 未合入，dslite/6rd flowtable
  与部分 datapath 优化暂缺；qos-v2 未选入，QoS 仍走 v1。
- master 侧只收 mac80211 侧改动（ab03116f）：分支 CI 的
  master→package/ 同步层只覆盖 package/；target/linux/rtl9617c
  与 generator 属分支独有（master 的 rtl9617c target 是更早期变体，
  不做合并，避免大范围 DTS/config 回退）。
- 边界：只跑本地 make，未刷机、未重启、未改实机配置。