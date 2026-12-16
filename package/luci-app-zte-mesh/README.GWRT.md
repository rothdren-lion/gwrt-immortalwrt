# luci-app-zte-mesh（GWRT 移植）

`zte-meshd` 的 LuCI 界面，源自 ZWRT 项目。

| 项 | 值 |
|---|---|
| 仓库 | https://github.com/fxfall/ZWRT |
| 分支 / 提交 | `next` / `68d00b7e824d1e29e5483904d0c79e1abf408d89` |
| 原路径 | `package/zte/luci-app-zte-mesh` |
| 版本 | `2.2.0-r4` |
| 许可 | GPL-2.0-only |

页面：`网络 → Wi-Fi Mesh 组网`，下含
`拓扑与总览`、`Wi-Fi 与组网设置`、`节点与 FTTR 管理`、`漫游、策略与多架构`。

依赖：`rpcd-mod-ucode`、`zte-meshd`；`luci-base` 由 `luci.mk` 自带，不能再写进
`LUCI_DEPENDS`（否则递归依赖，defconfig 会丢掉本包）。

未做本地化改动；中文字符串随包发布。
