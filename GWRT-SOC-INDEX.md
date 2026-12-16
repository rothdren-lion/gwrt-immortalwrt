# GWRT 多 SoC 机型源码索引

> 本文档梳理 GWRT 仓库中各 SoC 平台的设备树、镜像定义、配置生成器、构建脚本、专属包、文档与工作日志。
> 统计时间：2026-12-09
> 仓库根目录：`/home/godsun/orca/workspaces/gwrt/gwrt-3`

---

## 目录

1. [MT7981 (Filogic 820)](#mt7981-filogic-820)
2. [IPQ60xx (IPQ6018/6010/6000)](#ipq60xx-ipq601860106000)
3. [IPQ53xx / IPQ5018 (Qualcomm BE)](#ipq53xx--ipq5018-qualcomm-be)
4. [RTL9617C (Realtek)](#rtl9617c-realtek)
5. [AN758x / AN7581 / AN7583 (Airoha)](#an758x--an7581--an7583-airoha)
6. [MT7621 (京东云鲁班 RE-CP-02)](#mt7621-京东云鲁班-re-cp-02)
7. [通用 GWRT 组件](#通用-gwrt-组件)
8. [构建与验证脚本](#构建与验证脚本)
9. [文档与工作日志索引](#文档与工作日志索引)

---

## MT7981 (Filogic 820)

### 目标机型（5 款，共用一套 GWRT 插件/默认值/Mesh，配置生成器一次全编）

| 机型 | 设备树 | 镜像定义 | 备注 |
|------|--------|----------|------|
| **XINGLOO AX3000** (COMFAST CF-WR630AX) | `mt7981b-xingloo-ax3000.dts`<br>`mt7981b-xingloo-ax3000-512m.dts` | `xingloo_ax3000`<br>`xingloo_ax3000-512m` | 256M/512M 两个变体 |
| **Qihoo 360T7** | `mt7981b-qihoo-360t7.dts`<br>`mt7981b-qihoo-360t7-ubi.dts` | `qihoo_360t7`<br>`qihoo_360t7-ubi` | 原厂分区 / UBI 两个 profile |
| **H3C Magic NX30 Pro** | `mt7981b-h3c-magic-nx30-pro.dts` | `h3c_magic-nx30-pro` | OpenWrt U-Boot 布局 |
| **Xiaomi Mi Router AX3000T** | `mt7981b-xiaomi-mi-router-ax3000t.dts`<br>`mt7981b-xiaomi-mi-router-ax3000t-ubootmod.dts` | `xiaomi_mi-router-ax3000t`<br>`xiaomi_mi-router-ax3000t-ubootmod` | 原厂 / OpenWrt U-Boot 布局 |
| **CMCC RAX3000M** | `mt7981b-cmcc-rax3000m.dts`<br>`mt7981b-cmcc-rax3000m-nand.dtso`<br>`mt7981b-cmcc-rax3000m-ubi.dtso`<br>`mt7981b-cmcc-rax3000m-emmc.dtso`<br>`mt7981b-cmcc-rax3000me.dts` | `cmcc_rax3000m`<br>`cmcc_rax3000me` | NAND/eMMC/UBI 多存储变体 |

### 源码路径

| 类型 | 路径 |
|------|------|
| 设备树 | `target/linux/mediatek/dts/mt7981b-*.dts` |
| 镜像定义 | `target/linux/mediatek/image/filogic.mk` (行 1066-1231, 2170-2195, 3548-3586, 4248-4350) |
| Kernel 配置 | `target/linux/mediatek/config-6.18` (隐含) |
| Patches | `target/linux/mediatek/patches-6.18/` |
| 基础文件 | `target/linux/mediatek/base-files/` |
| 文件覆盖 | `target/linux/mediatek/files-6.18/` |

### 配置生成器

- **主生成器**：`gwrt-mk-wr630ax-config.sh` (同时启用 wr630ax + 360T7，一次编出 4 个 profile)
- **XINGLOO 专用**：`gwrt-mk-xingloo-ax3000-config.sh`
- **构建脚本**：`gwrt-build-wr630ax.sh`

### 本地编译流程

```sh
VER=<版本> sh gwrt-mk-wr630ax-config.sh
cd /home/godsun/build/immortalwrt-mt7981
sh gwrt-build-wr630ax.sh 6 <版本>
# 产物：bin/targets/mediatek/filogic/gwrt-mediatek-filogic-*
```

### 种子配置

- `configs/config.mt7981-wr630ax-261029-02`
- `configs/config.mt7981-wr632ax-261025-01`

---

## IPQ60xx (IPQ6018/6010/6000)

### 目标机型（Honk + EasyTier + DDNS 统一配置，GitHub Actions 两次构建全绿）

| 机型 | SoC | 设备树 | 镜像定义 | 内核大小 |
|------|-----|--------|----------|----------|
| **SS-01** (京东云 AX1800Pro) | IPQ6018 | `ipq6000-re-ss-01.dts` | `re-ss-01` | 标准 |
| **CS-07** | IPQ6010 | `ipq6010-re-cs-07.dts` | `re-cs-07` | 标准 |
| **NN6000 v2** | IPQ6000 | `ipq6000-nn6000-v2.dts` | `nn6000-v2` | 标准 |
| **Redmi AX5 JDCloud** | IPQ6000 | `ipq6000-ax5-jdcloud.dts` | `redmi_ax5-jdcloud` | **6 MiB (无 BTF)** |

### 源码路径

| 类型 | 路径 |
|------|------|
| 设备树 | `target/linux/qualcommax/dts/ipq60*.dts` |
| 设备树 include | `target/linux/qualcommax/dts/ipq6010-re-cs.dtsi` |
| IPQ60xx 专用 | `target/linux/qualcommax/ipq60xx/` (base-files, config-default, target.mk) |
| 镜像定义 | `target/linux/qualcommax/image/` (隐含) |
| Kernel 配置 | `target/linux/qualcommax/config-6.18` |
| Patches | `target/linux/qualcommax/patches-6.18/` |
| NSS/SSDK | `package/qca-nss/` |

### 配置生成器（多机型统一）

- **多机型生成器**：`scripts/gwrt-mk-ipq60xx-honk-multi-config.py` (`--devices` / `--no-btf`)
- **SS-01 专用 Honk+EasyTier**：`scripts/gwrt-mk-ss01-honk-easytier-config.py`
- **Feed 配置**：`configs/ipq60xx-honk-multi-feeds.conf` (7 feed 最新 HEAD、daeuniverse 固定 beta.6)

### 验证器

- `scripts/gwrt-validate-ipq60xx-honk-multi.py`
- `scripts/gwrt-validate-ss01-honk-easytier.py`
- `scripts/gwrt-verify-ipq60xx-image.py`
- `scripts/gwrt-verify-ss01-image.py`

### 种子配置

- `configs/config.ci-ss01-261030-01`
- `configs/config.ci-cs07-261030-01`
- `configs/config.ci-cs02-gwrt2-261030-01`

### GitHub Actions

- Workflow：`.github/workflows/gwrt-ipq60xx-honk-multi.yml`
- 运行记录：run 47238792918 (三机型)、47238807846 (AX5)

### 产物归档

- `/home/godsun/build/gwrt-releases/{ss01,cs07,nn6000v2}-honk-261203-13/`
- `/home/godsun/build/gwrt-releases/ax5-jdcloud-261203-14/`

---

## IPQ53xx / IPQ5018 (Qualcomm BE)

### 目标机型

| 机型 | SoC | 设备树 | 镜像定义 | 备注 |
|------|-----|--------|----------|------|
| **CS-06** (京东云 RE-CS-06) | IPQ5322 | 隐含在 `ipq53xx` base-files | `jdcloud_re-cs-06` | 7 MiB 内核、eMMC、MLO opt-out |
| **CS-08** (京东云 RE-CS-08) | IPQ5322 | 隐含 | `jdcloud_re-cs-08` | 无 Wi-Fi、需 NVMe、SFP |
| **PZ-L8** (CMCC PL08) | IPQ5018 | `ipq5018-jdcloud-ax3000.dts` | 预设 `pzl8` | Mesh 子 AP + easytier 全家桶 |
| **GL-BE6500** | IPQ5322 | `ipq5322-gl-be6500.dts` | `glinet_gl-be6500` | 参考机型 |
| **GL-BE9300** | IPQ5332 | `ipq9570-be10000.dts` | `glinet_gl-be9300` | 参考机型 |
| **BE6500 通用** | IPQ5312 | `ipq5312-be6500.dts` | - | 参考机型 |
| **BE10000 通用** | IPQ9574 | `ipq9574-be10000-pro.dts` | - | 参考机型 |

### 源码路径

| 类型 | 路径 |
|------|------|
| 设备树 | `target/linux/qualcommbe/dts/` |
| IPQ53xx 专用 | `target/linux/qualcommbe/ipq53xx/` (base-files, config-default, target.mk) |
| 镜像定义 | `target/linux/qualcommbe/image/ipq53xx.mk` (行 180-240: CS-06/CS-08) |
| Kernel 配置 | `target/linux/qualcommbe/config-6.18` |
| Patches | `target/linux/qualcommbe/patches-6.18/` |
| Wi-Fi 固件 | `ath12k-firmware-ipq5332-ddwrt`, `ath12k-firmware-qcn9274-ddwrt` |

### 配置生成器

- **CS-06**：`gwrt-mk-cs06-config.sh` / `gwrt-mk-cs06-minimal-config.sh` (最小插件测试)
- **CS-08**：`gwrt-mk-cs08-config.sh` (已剔除 athena-led、强制 kmod-nvme)
- **PZ-L8**：`gwrt-mk-pzl8-config.sh`
- **BE6500 通用**：`gwrt-mk-be6500-config.sh`
- **构建脚本**：`gwrt-build-cs06.sh` / `gwrt-build-cs08.sh`

### 种子配置

- `configs/config.cs06-261026-01`
- `configs/config.cs07-261029-03` (注：CS-07 属 IPQ60xx)
- `configs/config.cs08-261026-01`
- `configs/config.cs02-gwrt2-261029-03`

### 验证器

- `scripts/gwrt-verify-cs06-kernel.py`
- `scripts/gwrt-verify-cs06-minimal.py`
- `scripts/gwrt-verify-nezha-minimal.py`

### 关键补丁/修复

- **CS-06 MLO opt-out**：板级关闭 MLO，QMI 显式传 MLO=0，跳过伙伴 ready/teardown (2026-11-13)
- **CS-06 PCI 崩溃恢复**：整组恢复补丁，7 次 PCI crash 后恢复进展 (2026-11-14/15)
- **CS-06 TX encap opt-out**：仅 CS-06 关闭 TX 封装卸载 (2026-11-15)
- **CS-08 NVMe**：强制 `kmod-nvme`，剔除 `athena-led` (2026-11-14)
- **qualcommbe 同步脚本**：`scripts/gwrt-sync-qualcommbe.sh`

---

## RTL9617C (Realtek)

### 目标机型

| 机型 | 设备树 | 镜像定义 | 备注 |
|------|--------|----------|------|
| **TYFZA1** (天邑光猫) | `rtl9617c-tyfza1.dts` + 多 .dtsi | 隐含 | XGPON、2.5G PCIE、USB、LED、NAND/UBI 多变体 |

### 源码路径

| 类型 | 路径 |
|------|------|
| 设备树 | `target/linux/rtl9617c/dts/` (18 个 .dts/.dtsi) |
| 通用定义 | `target/linux/rtl9617c/generic/` |
| 镜像定义 | `target/linux/rtl9617c/image/` |
| Kernel 配置 | `target/linux/rtl9617c/config-6.18` |
| Patches | `target/linux/rtl9617c/patches-6.18/` (43 个补丁，含 12 个新增) |
| 文件覆盖 | `target/linux/rtl9617c/files-6.18/` |
| Python 工具 | `target/linux/rtl9617c/python/` |

### 配置生成器

- `gwrt-mk-tyfza1-config.sh`
- `gwrt-build-tyfza1.sh`

### Feed 配置

- `configs/tyfza1-feeds.conf`

### 新增内核模块 (2026-12-02)

| 包 | 说明 |
|----|------|
| `kmod-rtl9617c-pe` / `pe-offload` / `pe-LuCI` | PE 卸载 |
| `kmod-rtl9617c-wfo` / `wfo-firmware` | WFO 射频 |
| `kmod-tyfza1-cane-fpga` | Cane FPGA |
| `kmod-openwrt-fttr` / `luci-app-fttr` | FTTR 控制器 (Rust fttrd) |
| `rtw89-ap-firmware` | AP 固件变体 (双芯片 5G/2.4G) |

### CI 验证

- qemu-user-static 回归测试 (6 行 PASS)
- `ucode-mod-socket` 必选 (daed/OAF 依赖)
- Workflow：`.github/workflows/gwrt-tyfza1-build.yml` (薄包装复用 gwrt-build.yml)

### 产物归档

- `/home/godsun/build/gwrt-releases/tyfza1-20261202-01/` (115,938,920 字节)

---

## AN758x / AN7581 / AN7583 (Airoha)

### 目标机型

| 机型 | 设备树 | 备注 |
|------|--------|------|
| **AN7581 EVB** | `an7581-evb.dts` | 参考板 |
| **FiberHome HG5585F-CT** | `an7581-fiberhome-hg5585f-ct.dts` | 光猫，USB3/SFP 变体 |
| **FiberHome HG5382A** | `an7581-fiberhome-hg5382a.dts` | 光猫 |
| **Nokia XG-040G** | `an7581-nokia_xg-040g-md.dts` / `-ubi.dts` | 多变体 |
| **Gemtek XG2010G** | `an7581-gemtek-xg2010g.dts` | |
| **H3C HM2004-DU** | `an7581-h3c-hm2004-du.dts` | FTTR 主网关：上行 xpon + 下行 FMCS Micro-OLT（fttr0，openwrt-fttr 栈） |
| **ZNXT ZN504XG-D / ZN515XG-D** | `an7581-znxt-zn504xg-d.dts` | PON |
| **AN7583 变体** | `an7583-*.dts` | 更高规格 |

### 源码路径

| 类型 | 路径 |
|------|------|
| 设备树 | `target/linux/airoha/dts/an7581*.dts` / `an7583*.dts` |
| SoC 基础 | `target/linux/airoha/dts/an7581.dtsi` (26KB) / `an7583.dtsi` (21KB) |
| AN7581 专用 | `target/linux/airoha/an7581/` (base-files, config-6.18, target.mk) |
| AN7583 专用 | `target/linux/airoha/an7583/` |
| 镜像定义 | `target/linux/airoha/image/an7581.mk` / `an7583.mk` |
| NPU 绑定 | `an7581-npu-*.dtsi` (mt7992/mt7996/wlan) |
| Kernel 配置 | `target/linux/airoha/an7581/config-6.18` |
| Patches | `target/linux/airoha/patches-6.18/` (含 931-net-airoha-fix-wan-ipv6-pppoe-flow-offload) |

### 配置生成器

- `gwrt-mk-an7581-config.sh` (含 PON 包列表、daed/tv-adblock/主题 r117)

### 关键修复 (2026-11-14/19/20)

| 修复 | 说明 |
|------|------|
| **daed 集成** | 需 `KERNEL_XDP_SOCKETS=y`、`KERNEL_DEBUG_INFO_BTF` 依赖处理；BTF/DWARF 撞 145G 磁盘墙，拆两组编译 |
| **NPU 状态** | `gwrt-accelinfo` 探测补齐 `airoha-npu` 驱动；`luci-app-airoha-npu` 固件回退、核心计数修复 |
| **Bandix-plus** | 流量监控唯一来源，已加入安装清单 |
| **IPv6 PPPoE PPE 卸载** | 移植 wuziwei/ponwrt 补丁链 (4 项修复) |
| **SoC 显示商品名** | `gwrt-socinfo` compatible 匹配 `airoha,an[0-9]*`，输出 `an7581/an7583` |
| **超频验证** | CPU PLL 1200/1300/1400 MHz 实机通过 (2026-11-11) |

### 产物归档

- `/home/godsun/build/gwrt-releases/an758x-261115/sysupgrade/` (21 个 sysupgrade)

---

## MT7621 (京东云鲁班 RE-CP-02)

### 目标机型

| 机型 | 设备树 | 镜像定义 | 备注 |
|------|--------|----------|------|
| **RE-CP-02** (鲁班) | `mt7621_jdcloud_re-cp-02.dts` | 隐含 | 最低 Mesh 配置，GitHub Actions 云端编译 |

### 源码路径

| 类型 | 路径 |
|------|------|
| 设备树 | `target/linux/ramips/dts/mt7621_jdcloud_re-cp-02.dts` |
| MT7621 专用 | `target/linux/ramips/mt7621/` (base-files, config-6.18, target.mk) |
| Kernel 配置 | `target/linux/ramips/mt7621/config-6.18` |

### 配置生成器

- `gwrt-mk-cp02-config.sh` (最低 Mesh 配置)
- `gwrt-build-cp02.sh` (本地编译脚本，主走 GitHub CI)

### GitHub Actions 云端编译

```sh
gh workflow run gwrt-build.yml -R rothdren-lion/gwrt-immortalwrt -f device=cp02
gh run list -R rothdren-lion/gwrt-immortalwrt --limit 3
gh run download <run-id> -R rothdren-lion/gwrt-immortalwrt -D /tmp/cp02-out
```

- 私有仓：`rothdren-lion/gwrt-immortalwrt` (含同名源码快照 + CI)
- 本地磁盘不足 (~40G 剩余，全量树需 ~25G)
- 改 cp02 相关文件后需同步到该仓 (导出副本在 `/home/godsun/build/gwrt-github-export`)

### 种子配置

- `configs/config.ci-cp02-...` (隐含)

### 产物归档

- `bin-cp02-261027-01/` (拆包验证 7/7，mipsel 降级生效)
- preset：`cp02` / `pzl8`

---

## 通用 GWRT 组件

### 核心包 (`package/`)

| 包 | 说明 | 路径 |
|----|------|------|
| **gwrt-device-defaults** | 首启默认值 (LAN IP、SSID、wifiroam、防火墙、APK 预置) | `package/gwrt-device-defaults/` |
| **gwrt-mesh-led** | Mesh 状态灯 + WPS/MESH 一键配对 | `package/gwrt-mesh-led/` |
| **gwrt-mesh-apmode** | 从 AP 有线优先、无线中继、临时路由状态机 | `package/gwrt-mesh-apmode/` |
| **gwrt-agent** | gwrt-agent shim (遥测 + APP 命令，含 mesh.*) | `package/gwrt-agent/` |
| **gwrt-theme** | gwrt 主题 (首页/温度/拓扑/mesh 行) | `package/gwrt-theme/luci-theme-gwrt/` |
| **gwrt-theme-V3** | 主题源码 (同步到 package/gwrt-theme/) | `gwrt-theme-V3/` |
| **gwrt-wifiroam-v5** | wifiroam v5 覆盖层 (上游 0.1.0-r47 + GWRT 补丁) | `package/gwrt-wifiroam-v5/` |
| **gwrt-tv-adblock** | 电视/国内广告 dnsmasq 域名层拦截 (纯文本库 522 条) | `package/gwrt-tv-adblock/` |
| **gwrt-bandix-plus** / **luci-app-bandix-plus** | 流量监控采样唯一来源 | `package/gwrt-bandix-plus/` |
| **gwrt-emmc-storage** | eMMC 存储默认编排 (数据分区挂载、swap 初始化、SMB/NFS/Aria2 预配) | `package/gwrt-emmc-storage/` |
| **luci-app-airoha-npu** | AN758x NPU 监控页面 | `package/luci-app-airoha-npu/` |
| **luci-app-pon-info** | PON 光口/身份/OMCI/统计采集 + 页面 | `package/luci-app-pon-info/` |
| **luci-app-ont-mode** | 光猫模式切换 | `package/gwrt-luci-app-ont-mode/` |
| **gwrt-wifi-defaults** | 无线默认值生成 | `package/gwrt-wifi-defaults/` |
| **gwrt-eqos** | 企业级 QoS | `package/gwrt-eqos/` |
| **gwrt-cs06-diag-defaults** | CS-06 诊断默认值 | `package/gwrt-cs06-diag-defaults/` |

### 依赖包 (第三方/上游)

| 包 | 说明 |
|----|------|
| `qca-nss` | NSS/SSDK 驱动 (IPQ60xx/IPQ807x) |
| `ath11k-firmware-ipq6018-ddwrt` | IPQ6018 Wi-Fi 固件 |
| `ath11k-firmware-qcn9074-ddwrt` | QCN9074 Wi-Fi 固件 |
| `ath12k-firmware-ipq5332-ddwrt` | IPQ5332 Wi-Fi 固件 |
| `ath12k-firmware-qcn9274-ddwrt` | QCN9274 Wi-Fi 固件 |
| `luci-app-easytier` | EasyTier 组网 |
| `luci-app-homeproxy` / `luci-app-kixdns-lite` | 代理/广告拦截 |
| `luci-app-ssr-plus` | 科学上网 |
| `luci-app-turboacc` | 流量加速 |
| `luci-app-fttr` | FTTR 控制器 |

---

## 构建与验证脚本

### 根目录脚本

| 脚本 | 用途 |
|------|------|
| `gwrt-mk-wr630ax-config.sh` | MT7981 多机型配置生成器 |
| `gwrt-mk-xingloo-ax3000-config.sh` | XINGLOO 专用配置生成器 |
| `gwrt-mk-cp02-config.sh` | MT7621 CP-02 配置生成器 |
| `gwrt-mk-pzl8-config.sh` | IPQ5018 PZ-L8 配置生成器 |
| `gwrt-mk-cs06-config.sh` / `gwrt-mk-cs06-minimal-config.sh` | CS-06 配置生成器 |
| `gwrt-mk-cs08-config.sh` | CS-08 配置生成器 |
| `gwrt-mk-cs07-config.sh` | CS-07 配置生成器 |
| `gwrt-mk-tyfza1-config.sh` | TYFZA1 配置生成器 |
| `gwrt-mk-an7581-config.sh` | AN7581 配置生成器 |
| `gwrt-mk-nezha-config.sh` / `gwrt-mk-nezha-minimal-config.sh` | Nezha 配置生成器 |
| `gwrt-build-wr630ax.sh` | MT7981 本地构建 |
| `gwrt-build-cp02.sh` | MT7621 本地构建 (主走云端) |
| `gwrt-build-cs06.sh` / `gwrt-build-cs08.sh` | IPQ53xx 本地构建 |
| `gwrt-build-tyfza1.sh` | RTL9617C 本地构建 |
| `gwrt-build-an7581.sh` | AN7581 本地构建 |
| `gwrt-cfg-dupcheck.sh` | 配置重复检查 |
| `gwrt-check-target.sh` | 目标检查 |
| `gwrt-verify.sh` | 通用验证 |
| `gwrt-next-firmware-version.sh` | 版本号生成 |

### scripts/ 目录关键脚本

| 脚本 | 用途 |
|------|------|
| `gwrt-mk-ipq60xx-honk-multi-config.py` | IPQ60xx 多机型 Honk 配置生成器 |
| `gwrt-mk-ss01-honk-easytier-config.py` | SS-01 Honk+EasyTier 配置生成器 |
| `gwrt-validate-ipq60xx-honk-multi.py` | IPQ60xx 多机型验证器 |
| `gwrt-validate-ss01-honk-easytier.py` | SS-01 验证器 |
| `gwrt-verify-ipq60xx-image.py` | IPQ60xx 镜像验证 |
| `gwrt-verify-ss01-image.py` | SS-01 镜像验证 |
| `gwrt-verify-cs06-kernel.py` | CS-06 内核验证 |
| `gwrt-verify-cs06-minimal.py` | CS-06 最小配置验证 |
| `gwrt-verify-nezha-minimal.py` | Nezha 最小配置验证 |
| `gwrt-sync-mesh.sh` | Mesh 组件同步到其它源码树 |
| `gwrt-sync-qualcommbe.sh` | QualcommBE 同步 |
| `gwrt-sync-daed-adblock.py` | daed 广告拦截同步 |
| `gwrt-source-preflight.sh` | 源码预检 (143 项检查) |
| `gwrt-build-daed-runtime.sh` | daed runtime 构建 |
| `gwrt-collect-firmware.py` | 固件收集 |
| `gwrt-apply-feed-overlays.sh` | Feed 覆盖层应用 |

### 测试脚本 (`scripts/tests/`)

| 脚本 | 用途 |
|------|------|
| `test-gwrt-an758x-npu-status.sh` | AN758x NPU 状态测试 |
| `test-gwrt-socinfo.sh` | SoC 信息测试 (含 an7581 用例) |
| `test-gwrt-theme-r121.js` | 主题 r121 回归测试 |
| `mesh-behavior.uc.in` | Mesh 行为测试模板 |

---

## 文档与工作日志索引

### 核心设计文档

| 文档 | 说明 |
|------|------|
| `docs/GWRT-MESH.md` | Mesh 设计、协议、APP 命令契约、验证清单 |
| `docs/GWRT-CI-PRESETS.md` | CI 预设说明 |
| `docs/GWRT-TV-ADBLOCK.md` | TV 广告拦截设计 |
| `docs/GWRT-NEXT-BUILD.md` | 下一步构建计划 |
| `docs/GWRT-BUGS-20261024.md` | 已知问题清单 |

### 关键构建日志 (按时间倒序)

| 日志 | 日期 | 核心内容 |
|------|------|----------|
| `WORKLOG-20261203-ipq60xx-honk-multi.md` | 12-03 | IPQ60xx 四机型 Honk+EasyTier+DDNS，AX5 移植、6MiB 内核去 BTF |
| `WORKLOG-20261202-rtl9617c-driver-update.md` | 12-02 | RTL9617C 上游驱动批量接入 (31→43 补丁)，PE/WFO/FTTR 新增 |
| `WORKLOG-20261202-tyfza1-ci-qemu-socket.md` | 12-02 | TYFZA1 CI 三连修：qemu、mesh-behavior、ucode-mod-socket |
| `WORKLOG-20261119-mesh-backhaul.md` | 11-19 | 无线漫游回传更新：有线优先、失联循环、主网段管理 |
| `WORKLOG-20261119-an758x-npu-status.md` | 11-19 | AN758x NPU 状态数据链路修复 |
| `WORKLOG-20261118-tyfza1-port.md` | 11-18 | RTL9617C (TYFZA1) 平台迁入 |
| `WORKLOG-20261117-gwrt-theme-r121.md` | 11-17 | 主题 r121：存储/双栈流量/SoC 识别/紧凑卡片 |
| `WORKLOG-20261117-cross-platform-startup-optimization.md` | 11-17 | 跨系列无线生成/启动优化 |
| `WORKLOG-20261115-cs06-minimal-tx-encap.md` | 11-15 | CS-06 最小插件测试，TX encap opt-out |
| `WORKLOG-20261115-cs06-authentication.md` | 11-15 | CS-06 实机认证失败分析 (7次 PCI crash) |
| `WORKLOG-20261114-ipq60xx-build.md` | 11-14 | SS-01/CS-02/GWRT2/CS-07 同源 12M 构建 |
| `WORKLOG-20261114-an7581-daed.md` | 11-14 | AN7581 集成 daed/tv-adblock/主题 r117 |
| `WORKLOG-20261113-ss01-daed-build.md` | 11-13 | SS-01 HomeProxy→daed 重新编译 |
| `WORKLOG-20261113-cs06-mlo-workaround.md` | 11-13 | CS-06 MLO opt-out 兼容候选 |
| `WORKLOG-20261113-daed-oaf-livefix.md` | 11-13 | daed/OAF 实机热修复 |
| `WORKLOG-20261112-ss01-wifi-mesh.md` | 11-12 | SS-01 无线/Mesh 包和延后首启修复 |
| `WORKLOG-20261112-agent-ipv6.md` | 11-12 | agent 1712-r8 IPv6 直连优先 |
| `WORKLOG-20261111-ss01-boot-loop.md` | 11-11 | SS-01 启动循环 (S18gwrt-caldata) |
| `WORKLOG-20261109-ss01-build.md` | 11-09 | SS-01 恢复构建 (主题 r114 / NSS) |
| `WORKLOG-20261026-jdcloud-cp02-mt7621.md` | 10-26 | CP-02 最低 Mesh 集成、GitHub Actions 云端编译 |
| `WORKLOG-20261026-qualcommbe-cs06-be6500-be10000.md` | 10-26 | qualcommbe 同步、CS-06 配置派生 |

### 产物归档路径

```
/home/godsun/build/gwrt-releases/
├── {ss01,cs07,nn6000v2}-honk-261203-13/
├── ax5-jdcloud-261203-14/
├── tyfza1-20261202-01/
├── an758x-261115/sysupgrade/
├── cs06-7M-minimal/
├── cs08-261114-01/
├── {ss01-12M,cs02-12M,cs02-gwrt2-12M,cs07-12M}/
└── bin-cp02-261027-01/
```

---

## 快速参考：各 SoC 对应的配置生成器与构建方式

| SoC | 机型代表 | 配置生成器 | 构建方式 | 产物位置 |
|-----|----------|------------|----------|----------|
| MT7981 | XINGLOO AX3000, 360T7, NX30 Pro, AX3000T, RAX3000M | `gwrt-mk-wr630ax-config.sh` | 本地 (`/home/godsun/build/immortalwrt-mt7981`) | `bin/targets/mediatek/filogic/` |
| IPQ60xx | SS-01, CS-07, NN6000 v2, AX5 | `scripts/gwrt-mk-ipq60xx-honk-multi-config.py` | GitHub Actions (`.github/workflows/gwrt-ipq60xx-honk-multi.yml`) | `gwrt-releases/*-honk-*/` |
| IPQ53xx | CS-06, CS-08 | `gwrt-mk-cs06-config.sh` / `gwrt-mk-cs08-config.sh` | 本地/云端 | `gwrt-releases/cs0*/` |
| IPQ5018 | PZ-L8 | `gwrt-mk-pzl8-config.sh` | 本地 | - |
| RTL9617C | TYFZA1 | `gwrt-mk-tyfza1-config.sh` | 本地 (需无冒号路径) | `gwrt-releases/tyfza1-*/` |
| AN758x | HG5585F, HG5382A 等 | `gwrt-mk-an7581-config.sh` | GitHub Actions (拆两组) | `gwrt-releases/an758x-*/` |
| MT7621 | RE-CP-02 | `gwrt-mk-cp02-config.sh` | GitHub Actions (`rothdren-lion/gwrt-immortalwrt`) | `bin-cp02-*/` |

---

## 注意事项

1. **本地构建树无 `.git`**：`make` 必须带 `REVISION=<sha>`，否则 `package/base-files` 报 `package version is invalid` (`~unknown`)
2. **MT7621 (CP-02) 主走 GitHub Actions**：本地磁盘不足，改文件后需同步到 `rothdren-lion/gwrt-immortalwrt`
3. **AN7581 BTF/DWARF 磁盘墙**：145G 超过 runner 限制，需拆两组编译 (11 profile + 10 profile)
4. **TYFZA1 本地编译路径不能含冒号**：SMB 路径含冒号导致 make 无法解析，需在无冒号本地副本编译
5. **Mesh 同步脚本**：`scripts/gwrt-sync-mesh.sh /path/to/openwrt` 同步所有 `package/gwrt-*` 自定义包、文档、配置生成器、构建脚本
6. **版本号格式**：`YYMMDD-NN` (如 `261203-13`)，由 `gwrt-next-firmware-version.sh` 生成