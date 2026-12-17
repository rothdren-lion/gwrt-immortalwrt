# 2026-12-14 AN7581 接入 ZWRT 跨品牌 EasyMesh（zte-meshd）

## 目标

用户要求「an7581 序列的固件获取 ZWRT 里面的 mesh 组网出来准备编译」：把
ZWRT（`zte-gwrt`，基于 `fxfall/ZWRT`）里的 `zte-meshd` + `luci-app-zte-mesh`
落到 AN7581 固件线，并生成/校验可编译配置。

## 源码落位

包内容来自 ZWRT 树（`zte-gwrt`，`package/zte/zte-meshd`、
`package/zte/luci-app-zte-mesh`，作者已在其中做过 GWRT 适配）：

| 包 | 版本 | 说明 |
|---|---|---|
| `zte-meshd` | 2.2.0-r3 | IEEE 1905.1 / EasyMesh 控制器+代理；自带 raw L2 + LLDP + CMDU + WSC M1/M2；`oem_direct_pair` 可直连 TP-Link EasyMesh / 通用 1905.1；后端按驱动选 mt76/ath11k/ath12k/mtwifi/mac80211-generic/fttr-omci |
| `luci-app-zte-mesh` | 2.2.0-r4 | 四个页面：拓扑总览 / Wi-Fi 与组网 / 节点与 FTTR / 漫游策略 |

非 ZTE 平台适配（相对上游的仅有两处改动）：

1. `src/zte_mesh_transport.c`：用符号存在性
   `#ifndef ZTE_NPU_CTL_IOC_MESH_ROAM` 判断是否使用本地 fallback 定义，而不是
   只看 `linux/zte_npu_ctl.h` 是否存在；运行时 `ENOTTY`/`ENOSYS` 视为无硬件
   NPU 漫游，软件降级，不报错。
2. `luci-app-zte-mesh/Makefile`：`LUCI_DEPENDS` 去掉 `+luci-base`（`luci.mk`
   已自带），否则递归依赖导致 `make defconfig` 丢包。

`/etc/config/zte_mesh` 保持上游默认 `enabled=0`；不开启时不改
`wireless`/`network`。它与现有 `wifiroam` mesh 互斥，不能同时启用。

## 两条分支的提交

| 分支 / 工作树 | 提交 | 内容 |
|---|---|---|
| `upstream-merge-261211`（gwrt-3） | `fbb61bdd67` | 两包 + `gwrt-mk-an7581-config.sh` 接线 + 测试 |
| `an758x-fttr-261210`（`/tmp/opencode/fttr-branch`） | `82dff822a6` + `9406ba152d` | 移植 + 内核头/依赖修复（MT7981、AN7581 两套生成器） |

生成器接线（两分支一致）：`AN7581` 在原有 `gwrt-mesh-*` 之后加
`zte-meshd`、`luci-app-zte-mesh`、`rpcd-mod-ucode`、`ucode-mod-fs/ubus/uci/uloop`。
MT7981 生成器上一提交 `c46990e75a` 已接入。

新增 `scripts/tests/test-zte-mesh-port.sh`：检查包文件、依赖、默认关闭、两套
生成器接线，`PASS`。

## 验证

1. **编译验证**（同架构实编）：`zte-gwrt`（ZX279133，同为
   `aarch64_cortex-a53`）已实编出
   `zte-meshd-2.2.0-r3.apk`（122,761 字节）和
   `luci-app-zte-mesh-2.2.0-r4.apk`（40,527 字节），源码与本次落位一致。
2. **配置验证**（AN7581 全设备）：在 `an758x-fttr-261210` 工作树装好
   `configs/an758x-feeds.conf` 后执行
   `OUT=configs/config.an7581-261214-04 VER=261214-04 DEVICE=all WITH_OPENCLASH=0 WITH_SMB=1 sh gwrt-mk-an7581-config.sh`：
   - 21 个 an7581 profile；
   - `CONFIG_PACKAGE_zte-meshd=y`、`CONFIG_PACKAGE_luci-app-zte-mesh=y`；
   - `CONFIG_PACKAGE_MAC80211_MESH=y`、`wpad-openssl=y`、`kmod-mt7915e=y`；
   - `gwrt-validate-build-config.py .config an758x` PASS，
     `gwrt-check-target.sh` PASS。
3. 未编 AN7581 整机镜像、未刷机、未上机。

## 编译前的两个已知阻塞（本轮未改）

1. **rust host 的 LLVM 下载 404**：`feeds/packages/lang/rust/Makefile` 固定
   `--set=llvm.download-ci-llvm=true`，rust 1.96.1 的 ci-llvm 产物已被
   rust-lang 删除（S3 delete marker），`x.py` 直接失败。
   - 影响：`an758x-261214-02`（master，run 49141387221）与
     `an758x-261214-03`（an758x-fttr，run 49199043038）都在
     `package/feeds/packages/rust [host]` 失败；`airoha-ponctl` 的
     `PKG_BUILD_DEPENDS:=rust/host` 会拉入该构建，固件必过这一关。
   - 可选修法：feed overlay 把 `download-ci-llvm=false` 改为源码编 LLVM
     （耗时/磁盘增加），或把 rust 钉到 ci-llvm 仍可下载的版本。
2. **`fttr_luci` feed 索引失败**：`luci-app-fttr` 仓库的 Makefile 在根目录，
   `scripts/feeds` 会生成坏的 `.files-packageinfo.mk`（`目标模式不含有“%”`），
   日志出现 `Ignoring feed 'fttr_luci' - index missing`，于是
   `luci-app-fttr` 一直不在配置里（261210 起的 AN7581 镜像都缺 FTTR 页面）。
   - 与本轮 mesh 无关，但会影响 HM2004-DU 的 FTTR 功能，需单独修
     （建议 in-tree 落位或做 feed 后处理）。

## 下一步

- 推送 `an758x-fttr-261210` 后触发 `gwrt-an758x-build.yml`（版本建议
  `261214-04`），前提是先处理 rust/LLVM。
- 生成的全量配置留在 an758x 工作树 `configs/config.an7581-261214-04`
  （未提交，CI 会按生成器重新生成）。
