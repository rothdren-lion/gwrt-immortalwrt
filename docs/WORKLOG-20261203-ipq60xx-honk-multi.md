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

- 新增 `target/linux/qualcommax/dts/ipq6000-redmi-ax5-jdcloud.dts`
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
