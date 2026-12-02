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
a9a55652 →（并行会话）a3494d06、d18a8cab → 46e8ab68、ba0ed5d2。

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

## 3. 本地验证（/home/godsun/build/tyfza1-build，-j6）

- 生成器 + make defconfig：无告警，新包符号全部就位。
- make target/linux/compile -j6：43 补丁全量应用，vmlinux 编出，0 error。
- make package/rtl9617c-pe-offload/compile：OK（含配套 PE 固件）。
- make package/luci-app-rtl9617c-pe/compile：OK。
- make package/feeds/openwrt_fttr/tyfza1-cane-fpga/compile：OK。
- openwrt-fttr（Rust）：本地不可达 static.rust-lang.org（直连被墙、
  本机代理 7890 拒连），CI 工作流自带 Rust/bpf-linker 安装步。
- kmod-rtl9617c-wfo：其 firmware 子包要求宿主 clang 17-19 + ld.lld，
  本机缺失，同样留待 CI。

## 4. CI

分支 rtl9617c-driver-update-261202 已推送；触发 run 46844177413
（tyfza1-run49），监控 Build firmware → Verify image checksums →
Upload firmware artifact 全绿。

## 5. 回滚与边界

- 回滚：git revert ba0ed5d2 46e8ab68 并在
  feature/tyfza1-driver-update-261202 上重建，即可退回 31 补丁 + 旧
  pon pin 状态；submodule 旧 pin 内容未被覆盖。
- 未验证边界：wfo/wfo-firmware（clang 固件）、Rust fttrd 二进制无本地
  编译证据；lyq 654/655/656/747 未合入，相应 dslite/6rd 与部分 datapath
  优化暂缺；qos-v2 未选入，QoS 仍走 v1。
- 边界：只跑本地 make，未刷机、未重启、未改实机配置。