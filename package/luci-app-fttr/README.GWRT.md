# luci-app-fttr（GWRT 内置）

FTTR 控制器 LuCI 界面，源自 LazuliKao 的 `luci-app-fttr`，按原样内置到本源码树。

| 项 | 值 |
|---|---|
| 仓库 | https://github.com/LazuliKao/luci-app-fttr |
| 提交 | `b0142d6ebab18181ce6b3926035d73b1035e26d8`（上游 `package` 分支，对应 main `8dbe772741025c2145cee28d43b9a3daa944ca86`） |
| 版本 | `2026.12.16.102946`-r1 |
| 许可 | Apache-2.0（见 `LICENSE`） |

## 为什么不再用 feed

上游仓库是**单包仓库**，包 Makefile 直接放在仓库根目录。把它写成
`src-git fttr_luci ...` 后，`./scripts/feeds update` 的阶段会生成索引：

```
grep: feeds/fttr_luci/Makefile:#: No such file or directory
feeds/fttr_luci.tmp/info/.files-packageinfo.mk:1: *** target pattern contains no '%'.  Stop.
```

随后 `feeds install -a` 输出 `Ignoring feed 'fttr_luci' - index missing`，
`luci-app-fttr` 根本进不了配置（`CONFIG_PACKAGE_luci-app-fttr` 不存在），
`image/an7581.mk` 里 `h3c_hm2004-du` 的 `DEVICE_PACKAGES` 引用它的那一项被
静默丢弃。

现在改为把包文件放在 `package/luci-app-fttr/`（本目录），`configs/an758x-feeds.conf`
与 `feeds.conf` 里只保留 `fttr`（多包仓库）feed。依赖关系不变：
`LUCI_DEPENDS:=+luci-base +rpcd +openwrt-fttr`，`openwrt-fttr` 仍由 `fttr` feed 提供。

## 升级

```sh
git -C /tmp/luci-app-fttr fetch origin && git -C /tmp/luci-app-fttr checkout <sha>
rm -rf package/luci-app-fttr/{htdocs,po,root}
cp -a /tmp/luci-app-fttr/{Makefile,LICENSE,README.md,htdocs,po,root} package/luci-app-fttr/
```

`README.md` 为上游原文，本文件是本树自己的说明。

## HM2004-DU NPU / 硬件卸载说明

- **内核补丁**：`942-net-airoha-fttr-direction-admission.patch`
  提供 `/sys/module/airoha_eth/parameters/fttr_offload_directions`（bit0 上行、
  bit1 下行、bit2 ONU 互转）；`943-...` 拒绝未解析的桥主设备别名路径；
  `944-...` 在 `/sys/kernel/debug/ppe/config` 输出 `flow_stats_enabled`。
  AN7581 使用 991 的 CPU-direct PPE 初始化且不挂 NPU，因此即使
  `CONFIG_NET_AIROHA_FLOW_STATS=y`，有效能力仍报告 `flow_stats_enabled: 0`
  （`fttrd` 会正确显示“CPU direct 模式下无逐流计数”，只统计绑定流数/表项）。
- **防火墙桥流表**：`firewall4` 补丁 `002-firewall4-add-bridge-flowtable-support.patch`
  按当前 bridge 端口动态生成 `table bridge fw4 { flowtable fb { ... } }`，设备列表
  来自实际存在的桥端口（`lan1-4`、`fttr1-16`、`phy*-ap*`、`pon0` 等），
  需要 `/etc/config/firewall` 的 `defaults` 同时开启 `flow_offloading=1` 与
  `flow_offloading_hw=1`（镜像默认已开启）。`fttrd` 检测到 `fttrN` 拓扑变化会
  触发 `/etc/init.d/firewall reload` 刷新 `fb`。
- **`npu_set` 参数**：`ubus call fttr npu_set` 的 5 个字段均为必填：
  `enabled`(bool)、`bridge`(1-15 位接口名，默认 `br-lan`)、`wan_upstream`(bool)、
  `wan_downstream`(bool)、`onu_bridge`(bool)，例如：

  ```sh
  ubus call fttr npu_set '{"enabled":true,"bridge":"br-lan",
      "wan_upstream":true,"wan_downstream":true,"onu_bridge":true}'
  ubus call fttr npu_status
  ```

- **devmem / Frame Engine**：`CONFIG_KERNEL_DEVMEM=y` 与
  `CONFIG_BUSYBOX_DEFAULT_DEVMEM=y` 会被最终 `make defconfig` 重置，CI 在最终
  defconfig 后调用 `scripts/gwrt-an758x-postdefconfig.sh .config` 重新写入并由
  `gwrt-validate-build-config.py` 强校验；`devmem 0x1fb00064` 可验证 applet，
  `/dev/mem` 需节点存在。
- **Bandix / tc**：`bandix-plus` 默认监控 `br-lan` + 默认路由网卡（`pon0`/`wan` 等）。
  硬件 PPE 卸载建立后流量可能绕过 CPU 的 tc 统计；刷机后在实机上核对
  `luci.bandix_plus getSnapshot` 与 `tc` 计数，必要时切回软件流卸载或调整
  `bandix_plus.general.tc_backend`。
