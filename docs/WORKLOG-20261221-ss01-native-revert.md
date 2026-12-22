# 2026-12-21 SS-01 261220-04 无网无 Wi-Fi 回退到已验证 legacy 有线栈

## 现象

用户刷入 261220-04 后路由绿灯亮，但有线 2.5G 口拿不到 IP，Wi-Fi 也没有 SSID。

## 原因

- 261219 起分支把 SS-01 切到尚未实机验证的原生 `qca-ppe/qca-edma` DSA 有线栈 +
  `nss-wifi-drv` NSS 无线 offload（`e4d6f96512`），同时全局打开
  `CONFIG_ATH11K_NSS_WIFI=y`。
- 打开该全局开关后，`ath11k_ahb` 不再由 `modules.d` 自动加载；Wi-Fi 完全依赖
  镜像内旧版 `nss-wifi.init`（r3），脚本把 NSS 核路径写死为
  `/sys/bus/platform/devices/39000000.nss`（实际节点是 `40000000.nss`），且
  offload 失败分支/初始化不可靠，导致无线不出现 SSID。原生有线栈也未在 SS-01
  上验证，2.5G 口无 DHCP。
- 261216-01 的 legacy 栈 WiFi 已实机可用，但该分支漏掉了 261123 系列已验证的
  SS-01 有线修复（4e9c：DTS 包含 `ipq6018-nss.dtsi`；63daa：安装
  `qca-nss0.bin` 软链；7c72：GCC UNIPHY/bias 父时钟全局名回退）。

## 本次修复

- SS-01 DTS 恢复已验证的 `ipq6018-ess-nss.dtsi` legacy 有线布局，并补
  `#include "ipq6018-nss.dtsi"`（4e9c）。
- 生成器/校验器：SS-01 恢复 legacy NSS/SSDK 包集，关闭
  `CONFIG_ATH11K_NSS_WIFI`，移除 `kmod-nss-wifi-drv`，恢复 `ath11k_ahb` 自动加载；
  其他 IPQ60xx 机型保留原 PPE/EDMA 有线配置，暂不启用未验证的 NSS Wi-Fi offload。
- `nss-firmware` 安装阶段补 `qca-nss0.bin`（及 HK 的 `qca-nss1.bin`）软链（63daa），
  默认固件线恢复 11.4。
- `0921` 时钟补丁补 `bias_pll_cc_clk` 的 `.name` 回退（7c72）。
- 保留主题 r153、gusb-cpe、unzip、sgdisk/cfdisk、usbutils、gwrt-eqos 等新内容。

## 验证

- 261221-01 配置生成与校验器通过（SS-01 使用 legacy 包集，无 `ATH11K_NSS_WIFI`）。
- 平台加固测试通过。
- 待编译后拆包确认 `modules.d/ath11k-ahb`、无 `nss-wifi`、`qca-nss0.bin` 软链、
  DTB legacy 节点与 `dp2..dp5` 标签；再刷机验证 LAN DHCP 与 Wi-Fi SSID。

## 构建交付结果

- GitHub 运行 `50669549684` 成功（仅 SS-01，`261221-01`，提交 `aa6f0fefbc`）。
- 成品已交付到 `//192.168.9.9/gwrt/ipq60xx-261221-01/`，未保留本地 release/cache 目录。
- sysupgrade SHA-256：`51566c2f30f90692b130b2c0e4ed2989b94b08f6a54bb8bd84c8db2d078e4c01`
  （101,581,064 字节）。
- factory SHA-256：`e498e289a180b9c227c92a55d91fe49958fb4580343786a35cee17cf31ddf61d`
  （107,171,965 字节）。
- squashfs 核验：Linux 6.18.67；主题 `1.0-r153`；`gwrt-wifi-late` 单次修复；
  `ath11k-ahb` 及 `30-qca-ssdk`/`31-qca-nss-dp`/`32-qca-nss-drv` 自动加载；
  无 `nss-wifi`；`qca-nss0.bin -> qca-nss0-retail.bin -> qca-nss0-retail-11.4.bin`；
  legacy NSS/SSDK 包与 `ipq-wifi-jdcloud_re-ss-01`、IPQ6018 `board-2.bin` 均在 rootfs；
  无 `kmod-qca-ppe`/`kmod-nss-wifi-drv`/`luci-app-eqos`；gusb-cpe、unzip、sgdisk、cfdisk、
  usbutils、gwrt-eqos 均在。
- 嵌入 DTB：`JDCloud RE-SS-01`，启用 `qcom,nss`、`qcom,nss-common`，
  `dp2..dp5` 对应 lan1/lan2/lan3/wan，无 native `qcom,package-mode`。
- 该树合并 manifest 只列全局包，不列 per-device 包；已改从 squashfs 包列表核验。
- 尚未实机刷机验证 LAN DHCP 和 Wi-Fi SSID。
