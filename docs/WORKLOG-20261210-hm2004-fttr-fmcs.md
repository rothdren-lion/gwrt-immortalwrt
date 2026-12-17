# WORKLOG 2026-12-10 — H3C HM2004-DU 下行 FTTR（FMCS Micro-OLT）驱动接入

## 需求

用户："现在 an7581 里面 h3c hm2004 的下行 pon 带有驱动吗，没有从这里拿"
（来源：<https://github.com/LazuliKao/openwrt-fttr>）。

经确认：**当前树没有下行驱动**。`an7581-h3c-hm2004-du.dts` 里只有一个
`status = "disabled"` 的 `fmcs` 骨架节点（"Skeleton once a binding exists"），
无内核驱动、无 FPGA 固件、无用户态；上行 PON（xpon_mac/pon0）驱动原本就有。

用户选择：完整 FTTR 栈（kmod + 固件 + Rust fttrd + LuCI）；h3c_hm2004-du 进默认
编译清单。用户随后问"还没编译吗"，授权编译：改动移植到活跃 AN7581 绿线
`an758x-enceka-261206`（035dd6099，12-08 全绿）之上，推分支
`an758x-fttr-261210`（f6e45278e5），触发
[run 48470082673](https://github.com/rothdren-lion/gwrt-immortalwrt/actions/runs/48470082673)
`an758x-261210-01`（release=false）。master 不动：master 的 an7581 内容落后
enceka 线（缺 Honk/BTF/NPU-dtsi/oaf），且 `upstream-sync-261208` 分支正因
6.18.66 内核升级撞 `310-10-net-airoha-add-phylink-support.patch`
（airoha_eth.h Hunk#1，run45-48 四连败，run51 被取消）——那是另一会话的线。

**分支版与本地版的两处差异**（各自跟随所在线的结构）：
- feed 位置：`an758x-fttr-261210` 加在 `configs/an758x-feeds.conf`
  （enceka 线的 an758x 构建用该文件，gwrt-build.yml `an758x|an7583) cp`）；
  本地 gwrt-3 加在 `feeds.conf.default`（gwrt-3 的 workflow 无 an758x case）。
- DTS：分支版保留 enceka 线的 `#include "an7581-npu-mt7916.dtsi"`，
  an7581.mk/generator 同理基于 enceka 版（带 airoha-en7581-mt7916-npu-firmware、
  honk/oaf/coremark 段）之上叠加；本地版基于 master 同源内容。

## 来源与固定版本

| 组件 | 来源 | 固定 |
| --- | --- | --- |
| `kmod-h3c-fmcs` / `h3c-fmcs-firmware` / `openwrt-fttr` | feed `fttr`（LazuliKao/openwrt-fttr，包在子目录可作 feed 索引） | `27bae97dc67d45e532e90a32cbda1929540bf71b` |
| `luci-app-fttr` | feed `fttr_luci`（LazuliKao/luci-app-fttr package 分支 HEAD） | `22063f1ea5003f42bce059dd848562c7148949c5` |

驱动要点（h3c-fmcs 1，Linux 6.x，按 PonWrt 6.18 API 写）：
探测 `compatible = "h3c,fmcs"`，自映射 SNFI SPI（0x1FA10000）/NFI（0x1FA11000）
MMIO 并通过 `spi-controller` phandle 与 SPI-NAND 做总线仲裁；FPGA 比特流
`FTTR_TOP.sbit`（2,087,000 字节）probe 时经 request_firmware 加载；
hm2004-du 板用驱动内置 gpiod lookup table 补 fpga-config/enable/init/done
（GPIO 5/22/27/28），fpga-spi-int(23)/fpga-clk(29)/fpga-data(30) 由 DT 提供；
产出 `/dev/fmcs_mci` 字符设备与 `molt_omci`/`molt_ploam` 虚拟网口。
`openwrt-fttr`（Rust fttrd/fttrctl）平台 choice 对
`TARGET_DEVICE_airoha_an7581_DEVICE_h3c_hm2004-du` 自动选 H3C 后端；
fttrd init 带 `--platform-check`，非 H3C 板不启动；下行/加速默认并入 `br-lan`，
与上行 `airoha-pond` 无冲突。

## 改动清单

1. `target/linux/airoha/dts/an7581-h3c-hm2004-du.dts`
   - `fmcs` 骨架节点 → 真实绑定（`spi-controller = <&snfi>`、GPIO 23/29/30、
     MAC 取 `base_mac 9`、status okay），与 pbs05/ponwrt master 参考一致；
   - 新增 `&usb_pcs` 使能（USB1 SerDes 接下行 FMCS FPGA）；
   - `gdm4` 拆双端口：NBQ0 `lan_2p5g`（EN8811H 面板口，base_mac 0，lan1）、
     NBQ1 `fttr0`（USB HSGMII，fixed-link 2500，base_mac 3）；
   - `label-mac-device` 由 `&gdm4` 改 `&lan_2p5g`（同一 MAC，行为不变）。
2. `target/linux/airoha/image/an7581.mk`：`Device/h3c_hm2004-du` 的
   `DEVICE_PACKAGES` 追加 `kmod-h3c-fmcs h3c-fmcs-firmware openwrt-fttr
   luci-app-fttr`——走 per-device rootfs，其它 an7581 profile 镜像不带。
3. `feeds.conf.default`：新增 `fttr` / `fttr_luci` 两条固定 SHA feed。包均有
   TARGET 门控（`@TARGET_airoha_an7581` / `@TARGET_airoha`），其它目标不选中、
   不受影响；ipq60xx/x86 等构建用各自 feeds.conf 覆盖，看不到该 feed。
4. `gwrt-mk-an7581-config.sh`：`DEVICE` 支持空格分隔多设备列表（`all` 语义不变）；
   默认 `nokia_xg-040g-md-ubi h3c_hm2004-du`；头注释记录 FTTR 下行包只挂在
   an7581.mk 的 DEVICE_PACKAGES，脚本不 add_pkg。

注意：an758x 的 CI（gwrt-build.yml `an758x) DEVICE=all`）本来就编全部 profile，
hm2004-du 无需改动即进入 CI 清单；本地默认列表只影响手动生成。

## 验证

- DTS：cpp 预处理（含从 patches-6.18 抽取的 dt-bindings 头）通过，
  `usb_pcs`/`lan_2p5g`/`fttr0`/`fmcs`/`spi-controller` 引用全部解析；
  uart1 占 GPIO0/1，与 23/29/30 及 lookup table 的 5/22/27/28 无冲突。
- 设备元数据：`make defconfig` 解析 target 元数据成功，
  `tmp/.targetinfo` 中 `DEVICE_h3c_hm2004-du` 的 Profile-Packages 含四个 FTTR 包
  （以及 AIROHA_USB_STORAGE_PACKAGES 展开）。随后 defconfig 在 `package/sing-box`
  报空 `depends on` ——系本地未装 feeds 时 `GO_ARCH_DEPENDS` 展开为空的**既有
  现象**（golang 在 feeds），与本次改动无关；feeds 装好后由 CI defconfig 复验。
- 生成器：以 no-op make 桩全流程跑通，seed 正确产出两行
  `CONFIG_TARGET_DEVICE_airoha_an7581_DEVICE_{nokia_xg-040g-md-ubi,h3c_hm2004-du}=y`，
  各 add_pkg 段与复检段正常；临时产物（config.an7581-261210-01/.config）已清理。
- Feed 拉取：luci-app-fttr 按 scripts/feeds 的 init_commit 流程
  （clone --depth 1 + fetch SHA + checkout）实测成功；openwrt-fttr 本地克隆即
  固定 SHA。依赖确认：packages feed 有 `lang/rust/rust-package.mk`（HTTP 200），
  树内有 `KernelPackage/spi-gpio`（spi.mk）与 `KernelPackage/nf-flow`
  （netfilter.mk）；fttr 无 rust-toolchain.toml，走 rust/host 标准机制。
- 未编译内核/固件：h3c-fmcs 对 6.18 的编译兼容（class_create 单参、gpiod
  lookup、dev_err_probe 等）为源码级核对，最终以 CI 为准。

## 261210-01 失败与 6.18 兼容修复（当日追加）

首次构建 [run 48470082673](https://github.com/rothdren-lion/gwrt-immortalwrt/actions/runs/48470082673)
（261210-01）失败于 `feeds/fttr/h3c-fmcs`：`fmcs_netdev.c:607` 取
`dev_fill_bridge_path` 函数地址做 `__builtin_return_address` 比对，而该符号
**主线内核没有**（torvalds master 与 v6.18 的 netdevice.h 均无，属
bridge-flowtable 补丁系——GWRT qualcommbe 设计文档里的"675 系"符号），驱动
是针对带该 backport 的树写的；上游 fttr CI 只测 Rust 用户态契约、不编内核
模块，故未被发现。`netif_is_bridge_master`/`br_vlan_enabled` 等其余符号均为
老 API，无问题。

修复（overlay，不动 feed 固定 SHA）：`gwrt-overlays/feeds/fttr/h3c-fmcs/patches/
100-fmcs-linux-6.18-dev-fill-bridge-path-compat.patch`（提交 `8c85176c7c`），
把探测分支编译为恒 `false`——6.18 下桥路径解析器不会进入 `nd_fill_forward_path`，
该分支本不可能触发，路由路径（WAN<->FTTR ONU）硬件卸载不受影响；日后若
airoha 引入 bridge-flowtable backport 再恢复探测。经
`gwrt-apply-feed-overlays.sh` 在 feeds install 前拷入
`feeds/fttr/h3c-fmcs/patches/`，包 prepare 阶段应用（`PATCH_DIR=$(CURDIR)/patches`，
`src/.` 平铺进 PKG_BUILD_DIR 后打补丁，路径 `a/fmcs_netdev.c` 已验证正反向
可干净应用）。overlay 文件已同步本地 gwrt-3 的 `gwrt-overlays/`。

重触发 [run 48516275932](https://github.com/rothdren-lion/gwrt-immortalwrt/actions/runs/48516275932)
261210-02（同分支 HEAD 8c85176c7c，release=false）。**已 success**：21 个 profile
全部出镜像（1.1G），归档 `/home/godsun/build/gwrt-releases/an758x-261210-02/sysupgrade/`
（HM2004-DU sysupgrade sha256 前缀 7f55be2bde5367df）。

拆包核对（unsquashfs rootfs 对照）：
- hm2004-du：FTTR 相关 30 个文件（fttrd 8.5M、fttrctl、`/lib/firmware/FTTR_TOP.sbit`、
  `/etc/init.d/fttr`、`/etc/config/fttr`、`/etc/modules.d/h3c-fmcs`、luci 静态资源），
  apk 包清单含 kmod-h3c-fmcs / h3c-fmcs-firmware / openwrt-fttr / luci-app-fttr，
  FIT 内 dtb 含 `h3c,fmcs` 与 `fttr0` 节点；
- nokia_xg-040g-md-ubi（对照）：FTTR/fmcs 文件 0 个，apk 335 包（hm2004 为 340，
  差值即 4 FTTR 包 + 1 依赖），FIT 内 `h3c,fmcs` 出现 0 次——per-device 隔离成立。
- bridge 软件元组特例属细化项，如后续 airoha 移植 675 系补丁需回改。

## 2026-12-11 精简 profile 清单（用户裁定）

用户从 21 个中剔除 6 个不需要的：`nokia_xg-040g-md`（非 UBI）、
`fiberhome_hg5585f-ct-usb-sfp`、`fiberhome_hg5585f-cu-usb-sfp`、EVB 三个
参考板（`airoha_an7581-evb`/-emmc-eagle/-emmc-kite）。DTS 与 image 定义保留
在树中，仅不编镜像。实现：`gwrt-an758x-build.yml` 的 `models` 输入加默认值
= 15 型号清单（commit `ada41acf89`，走 `gwrt-select-models.py` 从全量 preset
筛选；显式传 models=all 可回全量）。261210-02 归档同步剔除这 6 个镜像，
剩 15 个。重触发
[run 48605631872](https://github.com/rothdren-lion/gwrt-immortalwrt/actions/runs/48605631872)
`an758x-261211-01`（15 profile，release=false）。**已 success**：恰好 15 个镜像
（保留清单逐一吻合、6 个剔除项全部缺席），hm2004-du FIT 内 `h3c,fmcs`/`fttr0`
在、nokia 对照 0 次；归档
`/home/godsun/build/gwrt-releases/an758x-261211-01/sysupgrade/`（749M，
sha256sums.txt 全量，HM2004-DU 前缀 e17fc82d326c131c）。

## 边界与待验证

- 本地 gwrt-3 工作区保持"源码集成"状态；编译在 `an758x-fttr-261210` 分支
  （基于 enceka 线）上进行，HM2004-DU 实机未接触。
- 分支上的 enceka 基线（Honk/BTF/MT7916-NPU/oaf/coremark）会随之进入
  HM2004-DU 镜像——这正是选它做基线的原因；与 master 线固件内容不同。
- FPGA 固件加载、下行 GPON 认证、fttr0 数据面、下行光校准（AN75XX-factory
  导入 1MiB factory，或 LuCI 校准页上传）均待实机验证。
- 厂内 1MiB factory 布局的 PON 校准 cell（0x2000，EN7572）已在 DTS nvmem 挂给
  en7572 光前端（原有），fmcs 侧校准由 fttrd 校准页处理（`source auto`）。
- 下行流量若需镜像口/加速调优，再按上游 fttr 文档（offload 段）另行配置。

## 回滚

- `feeds.conf.default` 删掉 `fttr`/`fttr_luci` 两行；
- `an7581.mk` 从 DEVICE_PACKAGES 删 `kmod-h3c-fmcs h3c-fmcs-firmware
  openwrt-fttr luci-app-fttr`；
- DTS 还原 fmcs 骨架（disabled）、删 `&usb_pcs` 段、gdm4 还原单网口写法、
  `label-mac-device` 还原 `&gdm4`；
- 生成器 DEVICE 默认还原单设备、删头注释 FTTR 段。
