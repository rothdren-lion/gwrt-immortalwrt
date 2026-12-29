# zte-meshd（GWRT 移植）

跨品牌 Wi-Fi Mesh 组网守护进程，源自 ZWRT 项目，按原样移植进 GWRT 源码树。

## 来源

| 项 | 值 |
|---|---|
| 仓库 | https://github.com/fxfall/ZWRT |
| 分支 | `next` |
| 提交 | `ba90ad2c4ffa6a7d6ef784bf2fbf19761127202d`（2026-12-17 `next`） |
| 原路径 | `package/zte/zte-meshd` |
| 版本 | `3.0.0-r11` |
| 许可 | GPL-2.0-only（各文件保留 SPDX 头） |

配套 LuCI 界面同样移植：`package/luci-app-zte-mesh`（原 `package/zte/luci-app-zte-mesh`，`3.0.0-r6`）。

## 它是什么

IEEE 1905.1 / Wi-Fi EasyMesh 控制器与代理合一的守护进程：

- 自带 1905 传输层（raw L2 socket、LLDP 邻居发现、CMDU 编解码、WSC M1/M2 加密），
  不依赖 hostapd 的 Multi-AP 补丁；
- `oem_direct_pair` 打开后可直接配对 **TP-Link EasyMesh**、通用 **IEEE 1905.1** 代理，
  这是跨品牌组网的部分；
- 无线后端按驱动自动选：`mt76`（MT7981 / MT7916）、`ath11k`、`ath12k`、`mtwifi`、
  `mac80211-generic`，另有 `fttr-omci`；
- 可选 ZTE 专属能力（`/dev/zx279133-ctl` NPU 漫游 ioctl、mt76 `zte_woe_en` 参数）
  在缺失时自动降级，不影响其它平台。

## GWRT 侧的改动

1. 落位到本树，除下面「GWRT 适配」一处内核头兼容外**未修改上游逻辑**。
2. `/etc/config/zte_mesh` 保持上游默认 `enabled=0`：`transport` + `controller`
   进程仍常驻（上游设计，切换开关不必等启动），但 `enabled=0` 时只做清理，不下发
   无线/网络配置。首次启动会补写 `mesh_token` / `mesh_key` 到 `/etc/config/zte_mesh`。
3. WPS 键仍然归 GWRT：`/etc/rc.wps/10-zte-mesh` 和 WPS 按键热插拔脚本只在
   `zte_mesh.global.enabled=1` 时接手，否则返回非 0 让 `/etc/rc.wps/50-gwrt-mesh`
   继续执行。少了这层判断时，守护进程常驻导致 ubus 对象一直存在，`enabled=0`
   下也会吞掉 GWRT 一键配对，按键还会进入 ZWRT `agent_onboard` 把 LAN 临时切成
   DHCP（回归测试 `scripts/tests/test-zte-mesh-wps-gate.sh`）。
4. 打包进 MT7981（`gwrt-mk-xingloo-ax3000-config.sh`）与 AN7581
   （`gwrt-mk-an7581-config.sh`）两套配置生成器，默认关闭、菜单常驻：
   「网络 → Wi-Fi Mesh 组网」。

## GWRT 适配（2026-12-14）

非 ZTE 平台（MT7981 / AN7581）的内核头没有 ZTE NPU 漫游 ioctl，原样编译会失败：

- `src/zte_mesh_transport.c`：以符号存在性（`#ifndef ZTE_NPU_CTL_IOC_MESH_ROAM`）
  判断是否使用本地 fallback 定义，而不是只看 `linux/zte_npu_ctl.h` 是否存在；
  运行时把 `ENOTTY` / `ENOSYS` 视为「无硬件 NPU 漫游」，软件记录降级，不报错。
- 编译验证：GWRT ZWRT 树（ZX279133 / aarch64）`zte-meshd-3.0.0-r11.apk` 实编通过，
  122,761 字节；同一份源码用于 AN7581，仅工具链不同。

## 已知冲突

`zte-meshd` 会整体接管 `/etc/config/wireless`（带 `/etc/zte-mesh-wireless.bak`
备份与 pending 哨兵回滚），因此**不能与 GWRT 现有 `wifiroam` mesh 同时启用**。
两者同时打开会互相覆盖无线配置。

## 升级上游

```sh
# 取上游最新文件后覆盖本目录（保留本 README）
curl -sL https://api.github.com/repos/fxfall/ZWRT/contents/package/zte/zte-meshd?ref=next
```
