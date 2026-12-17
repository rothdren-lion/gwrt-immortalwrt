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
