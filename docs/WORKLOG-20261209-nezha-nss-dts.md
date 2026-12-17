# 2026-12-09 nezha（京东云 AX3000 RE-CS-03）NSS/DTB 修复线，#414 首次成功

## 背景
master 上 `device=nezha`（qualcommax/ipq50xx，`nezha_minimal=true`）自 #395 起连续
failure，全部死在 qca-nss 系列包对 linux 6.18 + `-Wall -Werror` 的编译。今天
（UTC 12-08/09）连修三处，#414（run 48166203777，commit 50f83f9c）首次 success，
出 `ipq5018-jdcloud-ax3000` factory/sysupgrade 镜像。

## 修复链（本线三提交，均已推 master）
1. **`16fa7ee7` — qca-nss-dp STP stub 补 `__maybe_unused`（修 #412）**
   013 补丁在 ipq50xx 用 `-EOPNOTSUPP` stub 替换 `nss_dp_stp_state_set`
   （MP SSDK `IN_STP=FALSE` 不导出 `fal_stp_port_state_set`）后，引用它的
   `nss_dp_set_slow_proto_filter` 在 ipq50xx 分支无调用点，
   `-Werror=unused-function` 编译失败。给该函数加 `__maybe_unused`，
   stub 用 `#ifdef NSS_DP_IPQ50XX` 包裹。补丁对 nss-dp d8f802f0
   `patch -p1 -F0` 零 fuzz 验证。

2. **`2613d1f8` — qca-nss-drv ipq50xx hal helper 改 static（修 #413）**
   `nss_hal/ipq50xx/nss_hal_pvt.c` 的 `__nss_hal_init_imem` /
   `__nss_hal_init_utcm_shared` 无头文件声明、仅被本文件
   `nss_hal_ipq50xx_ops` 引用，`-Werror=missing-prototypes` 失败。
   003 补丁当年只改了 ipq60xx 段，ipq50xx 段漏改。与 ipq60xx 同法改
   static。对 nss-drv 6aa14c7 `-F0` 验证。**#413 起 qca-nss-dp、
   qca-nss-drv、qca-nss-ecm 全部编过。**

3. **`50f83f9c` — ipq5018-ess.dtsi 补回 DWMAC gmac0/gmac1 节点（修 #414）**
   #413 首次走到 target install/DTB 阶段即暴露：
   `ipq5018-jdcloud-ax3000.dts:116/125 Label or path gmac0/gmac1 not found`。
   根因：fork 把上游 `ipq5018-ess.dtsi`（纯 DWMAC gmac 节点，78 行）换成
   QSDK NSS 版（ess-switch + ess-uniphy + dp1/dp2，118 行）时丢了 gmac
   节点，而 fork 全部 ipq5018 设备树（jdcloud/redmi-ax5400/mx-base 等）
   都引用 `&gmac0`/`&gmac1`（DWMAC+DSA qca8k 范式，上游已验证路线；
   fork 的 `ipq50xx/config-default` 里 DWMAC_IPQ5018/STMMAC/QCA8K/PCS
   已全开）。从上游原样补回 gmac0/gmac1（默认 disabled，与 dp1/dp2
   并存，设备二选一）；用到的 `GCC_GMAC0_SYS_CLK`/`SNOC_GMAC0_AXI_CLK`/
   `GMAC0_BCR` 等宏与 6.18 绑定头逐个核对存在，`pcs-handle` 指向 0842
   补丁的 `uniphy0`。其余引用标签（mdio0/1、ge_phy、q6v5_wcss[0189]、
   wifi/wifi1[qcn6122.dtsi]、UNIPHY_CLK_REF[files/include]）全部预核。

## 产物
`/home/godsun/build/gwrt-releases/nezha-261209-02/`
- `gwrt-qualcommax-ipq50xx-jdcloud_ax3000-squashfs-factory.bin`
  17,104,896 B，纯 squashfs rootfs（EmmcImage 设计：rootfs 单独 dd）
- `gwrt-qualcommax-ipq50xx-jdcloud_ax3000-squashfs-sysupgrade.bin`
  22,753,540 B，tar 内 FIT kernel 5,906,248 B（`0xd00dfeed`，塞得进
  6 MiB 0:HLOS）+ rootfs + CONTROL(BOARD=jdcloud_ax3000)
- sha256：factory `2f9c62be…e47a8`；sysupgrade `5c94c94b…b2259`

## 边界与待验证
- 仅编译成功；**未刷机、未上机**。eMMC 刷法按 fork 设计：kernel FIT dd 到
  0:HLOS、factory.bin dd 到 rootfs 分区（或走 sysupgrade）。
- DWMAC+DSA 路线为上游已验证范式，但本机 NSS DP（dp1/dp2、syn_gmac_dp、
  ECM）编译通过 ≠ 运行时验证；NSS 加速路径待刷机后逐步验证。
- `# CONFIG_KERNEL_WERROR is not set` 的机型（如 cs02 ipq60xx）不走
  `-Werror`，故只有 nezha 线踩到这一串包级 `-Werror`。
