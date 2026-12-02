# WORKLOG 2026-12-02 — RTL9617C/TYFZA1 CI 失败定位与修复

> 用户问题：RTL9617c 序列的还没有编译成功。
> 结论：固件本身已经编出来了，卡在编译后的两个后置步骤；本轮共三处根因，
> 全部修复并已推送，新运行 46798819436 启动。

## 1. CI 现状（修复前）

- 工作流 `.github/workflows/gwrt-tyfza1-build.yml`，分支 `rtl9617c-integrate-6.18.64`
  （HEAD 195f15f1），仓库 `rothdren-lion/gwrt-immortalwrt`。
- 历史 10 次运行全 failure：2026-11-28 的 8 次停在 **Build firmware**
  （真实编译失败，后续提交已修好）。
- 最新两次（46327739956 / 46338831243，版本 tyfza1-261128-64g/64h）：
  **Build firmware 成功**（日志推进到 `make[2] target/install` 与
  `make[2] package/index json_overview_image_info checksum`，编译错误为 0），
  但整轮仍 red：第 17 步 "Test wifiroam helpers (qemu)" 以 exit 1 结束，
  后续 "Verify image checksums" 与 "Upload firmware artifact" 被跳过。
  → 即"还没有编译成功"的现状是**后置回归步骤失败**，不是内核/镜像编不出。

## 2. 根因一：qemu 二进制名（已修，分支 35b54823）

工作流步：

```sh
if ! command -v qemu-aarch64 >/dev/null 2>&1; then
  sudo apt-get update -y -o Acquire::Retries=5
  sudo apt-get install -y -o Acquire::Retries=5 qemu-user-static
fi
```

- Debian 包 `qemu-user-static` 只提供 `/usr/bin/qemu-aarch64-static`；
  `qemu-aarch64` 在 `qemu-user` 包里（`dpkg -c` 逐字节核对过两个 deb）。
- `scripts/tests/test-gwrt-wifiroam.py:16` 用 `shutil.which("qemu-aarch64")`，
  取不到就直接退出，报错文案同时覆盖 sysroot 检查，因此日志里出现误导性的
  "no aarch64 staging root with usr/bin/ucode" 印象（实际 sysroot/ucode 检查通过）。
- 修复：`qemu-user-static qemu-user` 一起装；仍找不到时把
  `/usr/bin/qemu-aarch64-static` 软链到 `/usr/local/bin/qemu-aarch64`；
  再加显式 `::error::` 与 `exit 1`，不再混同两种原因。
- 同样的步骤在 `.github/workflows/gwrt-sbe1v1k-build.yml`（分支）存在同样问题，
  一并修复。

## 3. 根因二：回归模板对不上重构后的守护进程（已修，master 292b2160）

- CI 构建时会把 **master 的 scripts/、package/** 签出到工作树
  （只排除 `package/rtl9617c-*`、`package/luci-app-rtl9617c-*`、
  `package/tyfza1-*`、`package/luci-app-tyfza1-pon`、`gwrt-mk-tyfza1-config.sh`、
  `configs/tyfza1-feeds.conf`），所以脚本类修复必须落 master，job 正在跑的
  工作流定义则来自分支自己的 `.github/workflows/`。
- master 的 `scripts/tests/mesh-behavior.uc.in` 仍是重构前版本：
  `/* PRODUCTION:local_wireless_nat */`，而共享守护进程
  `package/gwrt-device-defaults/files/wifiroam/wifiroamd.uc` 在 2026-11-19
  无线回传重构（7b873775）后已无该函数，`apply_roam_local()` 还依赖
  `mesh.wirelessVersion()`。测试在抽取阶段就 `AssertionError: missing
  production function local_wireless_nat`。
- 函数存在性矩阵（shared / v5）：`wireless_relay` 1/0、`refresh_client_identity`
  1/0、`steer_has_target` 1/0、`apply_roam_local` 1/1、`apply_wifi_from_cap` 1/1、
  `steer_tick` 1/1；`mesh-behavior` 只对 shared 变体执行（`variant and name ==
  "mesh-behavior"` 时跳过 v5）。
- 修复：模板换成工作副本里较新的变体（import `./mesh-state.uc` /
  `./mesh-fronthaul.uc`，hook 改 `wireless_relay`），与 SMB 工作副本内容一致
  （sha256 `f013119155e2c7cecd10d2679a6ebe7b632d91e25e0351b6d241492d1502fbc0`）。
- 副作用：master/分支的历史容错步（`python3 scripts/tests/test-gwrt-wifiroam.py
  || echo "wifiroam test skipped"`）从此能真正跑到用例，不再静默跳过；
  master 上所有调用均为容错写法，不会因此变红。

## 4. 根因三：镜像不带 ucode-mod-socket（已修，分支 35b54823）

- `wifiroamd.uc`（shared 与 v5 两份都是）第 14 行 `import * as socket from
  "socket"`，`mesh-state.uc` 另需 `struct`（PKTINFO 辨识入接口）。
- 本地已建的 rtl9617c 树 `/home/godsun/build/tyfza1-build`（images 11-27 构建）
  manifest 显示镜像只有 `ucode-mod-struct` 等，**没有 `ucode-mod-socket`**；
  全仓只有 `package/network/services/unetmsg` 以 DEPENDS 拉它，而
  tyfza1/sbe1v1k 配置都没选 unetmsg。aarch64 的该模块向来靠首启 apk
  （`files/apk/ucode-mod-socket-2026.07.09~b885dd0f-r1.apk`）补装。
- 后果：一是守护进程要等首启 apk 装上才能启动；二是 CI 回归在 staging root
  里既编不了 daemon（`ucode -c` 会解析 import）也跑不了 fixture。
- 修复：`gwrt-mk-tyfza1-config.sh` 与 `gwrt-mk-sbe1v1k-config.sh` 的 mesh 段
  之后 `add_pkg ucode-mod-socket`，附中文注释说明原因。sbe1v1k 属于同类缺口
  （其 qemu 步同样是严格模式），同一条修复保证两个工作流都能过。

## 5. 本地验证（推送前）

- staging root：`/home/godsun/build/tyfza1-build/staging_dir/target-aarch64_cortex-a53_musl/root-rtl9617c`，
  `make package/utils/ucode/compile`（`.config` 置 `CONFIG_PACKAGE_ucode-mod-socket=y`）
  后 `usr/lib/ucode/` 内有 `socket.so`、`struct.so`。
- qemu：`/tmp/qemu-local/usr/bin/qemu-aarch64`（`dpkg-deb -x` qemu-user deb）。
- 实跑（与 CI 同参数）：

```sh
PATH="/tmp/qemu-local/usr/bin:$PATH" \
GWRT_TEST_SYSROOT="$B/staging_dir/target-aarch64_cortex-a53_musl/root-rtl9617c" \
python3 scripts/tests/test-gwrt-wifiroam.py
```

  输出 6 行 PASS：9 live-lease identity、14 steering/relay/FT safety、
  CAP/SAP backhaul/front-haul、authenticated satellite management（两种 link
  模式各一遍）→ exit 0。修复前同一命令在旧模板上
  `missing production function local_wireless_nat`，旧模板补上 mesh 后仍
  `left-hand side expression is null`（`mesh.wirelessVersion()`）。
- daemon 与 mesh-*.uc 在 master(17490d53) 与分支 HEAD 之间逐字节相同，
  本地验证结论对 CI 生效。

## 6. 提交与同步

- master `292b2160`：仅 `scripts/tests/mesh-behavior.uc.in`（14+/19-）。
- 分支 `35b54823`：两个 workflow 的 qemu 步、两个配置生成器的
  `ucode-mod-socket`、模板对齐（master 已含，随分支一致性）。
- 直连推送（代理对 github.com 直连被拒的坑依旧存在，必须用
  `https://rothdren-lion@github.com/...` 且清掉 `HTTPS_PROXY/HTTP_PROXY`）。
- SMB 工作副本同步 5 个文件并逐项 sha256 回读一致（见上）；模板本就在
  工作副本里为新版，无需改。
- 未改动：任何 target/DTS、内核补丁、其它机型配置、固件默认值；未刷机、
  未重启、未连设备。

## 7. 结果（202612-02 04:24 UTC）

- 运行 46798819436（`tyfza1-run48`，版本 `20261202-01`，commit 分支 35b54823）
  **success**，耗时 1 小时 28 分。"Test wifiroam helpers (qemu)" 与本地一致的
  6 行 PASS；"Verify image checksums" 全部 `: OK`；"Upload firmware artifact"
  成功（artifact `gwrt-tyfza1-20261202-01`，95,750,558 字节）。
- sha256（`bin/targets/rtl9617c/generic/sha256sums`）：
  - `gwrt-...tianyi_tyfza1_2p5g-squashfs-sysupgrade.itb`
    `3054b775eb4b875a1e23b6377bcf80fdff0e1bb6028368c841e12f3ea0133576`
    （41,681,189 字节）
  - `...-initramfs-recovery.itb`
    `66607d6d5b6b3521392b860ef83113d676b2ae2a670a8b3495d26c72bb8e115c`
    （54,001,664 字节）
- profiles.json：kernel 6.18.64、arch aarch64_cortex-a53、
  git_commit 35b54823a97e9ac58e5040f7cdae0dca61a3da5b。
- 命中根因三：从 sysupgrade.itb 抽出 FIT 载荷 squashfs 后列出文件清单，
  `/usr/lib/ucode/` 下已有 `ucode-mod-socket`（此前 manifest 无此项）。
- 产物下载：`/tmp/tyfza1-run48/bin/targets/rtl9617c/generic/`（本地核验用，
  未刷机、未连设备）。

## 8. 局限与后续

- `gwrt-sbe1v1k-build.yml`（XER5）自 12-01 起同样全 failure，同源问题已修，
  但其配置的 socket 缺口只按同一改动处理，未单独跑一轮验证。
- 本机未实机验证：固件未刷机、未重启、未连设备；实机 wifiroam/首启流程待用户
  自行验证。
- 更彻底的方案是让 `gwrt-wifiroam-v5`/`gwrt-device-defaults` 在 aarch64 上
  `DEPENDS +ucode-mod-socket`（对所有 GWRT aarch64 镜像生效），本轮只按最小
  范围改两个生成器，未动共享包 Makefile。
- 分支相对 master 还有 `package/gwrt-device-defaults/files/92_gwrt-wifiroam-fw`、
  `96_gwrt-preset-apk` 两个较新版本，但 CI 会把 master 版签出覆盖，等于这两个
  改动目前不进 tyfza1 镜像；属既有同步策略问题，本轮未处理。
- 运行日志里另有既存告警：`package/gwrt-wifiroam-v5/Makefile` 的
  `libnetfilter-queue` 依赖在当前 feeds 下不存在（warning 非 error，不影响编译），
  建议后续单独核对。