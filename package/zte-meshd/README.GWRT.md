# zte-meshd（GWRT 移植）

跨品牌 Wi-Fi Mesh 组网守护进程，源自 ZWRT 项目，按原样移植进 GWRT 源码树。

## 来源

| 项 | 值 |
|---|---|
| 仓库 | https://github.com/fxfall/ZWRT |
| 分支 | `next` |
| 提交 | `68d00b7e824d1e29e5483904d0c79e1abf408d89`（2026-12-14） |
| 原路径 | `package/zte/zte-meshd` |
| 版本 | `2.2.0-r3` |
| 许可 | GPL-2.0-only（各文件保留 SPDX 头） |

配套 LuCI 界面同样移植：`package/luci-app-zte-mesh`（原 `package/zte/luci-app-zte-mesh`，`2.2.0-r4`）。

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

1. 仅落位到本树，**未修改任何上游逻辑**。
2. `/etc/config/zte_mesh` 保持上游默认 `enabled=0`：不开启时守护进程空转，不改
   `wireless` / `network` 配置，固件行为与未集成时一致。
3. 打包进 MT7981 与 AN7581 两套配置生成器，默认关闭、菜单常驻：
   「网络 → Wi-Fi Mesh 组网」。

## 已知冲突

`zte-meshd` 会整体接管 `/etc/config/wireless`（带 `/etc/zte-mesh-wireless.bak`
备份与 pending 哨兵回滚），因此**不能与 GWRT 现有 `wifiroam` mesh 同时启用**。
两者同时打开会互相覆盖无线配置。

## 升级上游

```sh
# 取上游最新文件后覆盖本目录（保留本 README）
curl -sL https://api.github.com/repos/fxfall/ZWRT/contents/package/zte/zte-meshd?ref=next
```
