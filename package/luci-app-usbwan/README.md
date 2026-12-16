# luci-app-usbwan

LuCI 插件：把手机 USB 共享网络 / USB 网卡（RNDIS、iPhone、CDC、常见 USB
Ethernet）作为**额外 WAN**。面向同一 GWRT 源码树中的多 SoC（ZTE zx279133、
Airoha AN7581/AN7583、Qualcomm IPQ、Realtek RTL9617 等），内核 6.x / 7.x，
fw4(nftables) 与 fw3/iptables 回退路径，apk 与 opkg 根文件系统。

本目录只做源码交付，不包含任何编译产物；请按下面命令在目标构建树中集成。

## 1. 设计原则：先探测、再适配

所有平台差异都在运行时探测，并且探测结果直接显示在 LuCI 状态页“原始探测
JSON”与“硬件/平台探测”卡片中；没有硬编码 SoC、设备树、交换机寄存器或
vendor 私有接口路径。`/usr/libexec/usbwan/probe.sh` 可单独输出 JSON，用于给
不同板子收集回归 profile。

探测内容与分支：

| 项 | 探测方法（运行时） | 分支/落点 |
|---|---|---|
| SoC / DTS | `/proc/device-tree/{compatible,model}`、`/sys/firmware/devicetree/base`、`/etc/openwrt_release`、`/tmp/sysinfo`、`uname -m` | 仅展示/回归 profile；操作不写 SoC 私有路径 |
| 内核 6.x/7.x | `uname -r` 主版本；兼容编译强制 `CONFIG_PACKAGE_USBWAN_FORCE_KERNEL` | `kernel.{family,usb_layout}`；USB 模块探测同时读 `modules.builtin`、`modules.builtin.modinfo`、`modules.dep` 与 `/sys/module` |
| 防火墙后端 | `/usr/sbin/fw4`、`/sbin/fw4`、`/usr/sbin/fw3`、`/sbin/fw3`、`/etc/init.d/firewall` 内容、`nft`/`iptables*` 命令存在性 | 优先 `fw4`；其次 `fw3`；二者符号交叉时报告 `mixed`；再退回 `nftables`/`iptables`。reload 优先 `/etc/init.d/firewall reload`，否则 `fw4 reload`/`fw3 reload`。禁止脚本手写 nft/iptables 规则 |
| 包管理器 | `apk`/`opkg` 命令与 `/usr/bin`、`/sbin`、`/bin` 路径；强制 `CONFIG_PACKAGE_USBWAN_FORCE_PACKAGE_MANAGER` | 状态/诊断展示；包本身走标准 `luci.mk`，构建树决定输出 `.apk` 或 `.ipk` |
| LuCI/主题 | `ucode` 命令、`/usr/share/ucode/luci`、`/www/luci-static/resources/view`、`/usr/lib/lua/luci`、`/usr/lib/luci`、`uci get luci.main.theme/mediaurlbase`；强制 `CONFIG_PACKAGE_USBWAN_FORCE_LUCI` | 探测报告 `luci.family/theme/mode`。状态页若发现传统 Lua LuCI 会显示兼容提示；UI 使用现代资源视图 `menu.d` + `rpc.declare` |
| fullcone / flow offload | `/lib/modules/<ver>` 模块存在性（`nft_flow_offload`、`xt_FLOWOFFLOAD`、`nf_flow_table`、`fullconenat`）、`/sys/module`、UCI `firewall.@defaults` 的 `flow_offloading`/`flow_offloading_hw`/`fullcone` | `offload.*` 探测结果；不启用或关闭用户已有 offload，避免与硬件流表冲突 |
| USB 网卡驱动 | 14 个驱动模块（下表）在 `modules.builtin`/`modules.builtin.modinfo`/`modules.dep`/`/lib/modules/<ver>` 与 `/sys/module` 的存在性 | `usb.drivers[]`；驱动缺失只报告，不假设模块位置 |
| USB 接口/设备 | `/sys/class/net/*` 的 `device/driver`、USB 设备树路径、`carrier`；`/sys/bus/usb/devices/*` 的 `idVendor:idProduct`、`product` | 自动候选/枚举；支持指定 `ifname`（默认配置 `usb0`，空输入自动检测；Android RNDIS 通常 `usb0`，iPhone `ipheth` 为 `eth1`/`eth*`，界面会优先填入已探测候选） |
| 交换/内存/overlay | `/proc/meminfo`、`/proc/swaps`、`df -Pk /overlay`（回退 `/`）、`df -Pk /tmp`、`/overlay` 写权限 | 资源探测与状态页展示；状态/错误/备份限定在 `/tmp/usbwan` |

支持的 USB 网卡驱动包（`usb.drivers` 会逐个报告 `available/loaded/builtin/status`）：
`kmod-usb-net`（usbnet 核心）、`kmod-usb-net-rndis`（Android RNDIS 共享）、
`kmod-usb-net-ipheth`（Apple iPhone）、`kmod-usb-net-cdc-ether`、`-cdc-eem`、
`-cdc-ncm`、`-cdc-mbim`、`-asix`、`-asix-ax88179`、`-rtl8152`、`-aqc111`、
`-smsc75xx`、`-smsc95xx`、`-dm9601-ether`。

## 2. 架构与文件清单

```
package/luci-app-usbwan/
├── Makefile
├── README.md
├── po/zh_Hans/usbwan.po                       # 生成 luci-i18n-usbwan-zh-cn
├── htdocs/luci-static/resources/
│   ├── usbwan/api.js                          # rpc.declare 白名单
│   └── view/usbwan/status.js                  # 状态页 + 启用/禁用/诊断/自检按钮
└── root/
    ├── etc/config/usbwan                      # UCI 默认：enabled=0
    ├── etc/uci-defaults/95_luci-app-usbwan    # 幂等首启
    ├── etc/hotplug.d/iface/90-usbwan          # netifd iface 事件钩子（非轮询）
    ├── usr/libexec/rpcd/luci.usbwan           # rpcd exec 插件（固定方法白名单）
    ├── usr/share/luci/menu.d/luci-app-usbwan.json
    ├── usr/share/rpcd/acl.d/luci-app-usbwan.json
    ├── usr/share/usbwan/compile-defaults.conf # 编译期强制项（空=自动）
    └── usr/libexec/usbwan/
        ├── usbwan-lib.sh                      # POSIX 探测/备份/UCI 操作/链路验证
        ├── usbwan-json.sh                     # 状态/探测/诊断 JSON
        ├── usbwan-ctl.sh                      # probe/status/enable/disable/diagnose/selftest
        ├── probe.sh                           # 独立探测报告 JSON
        └── selftest.sh                        # PASS/FAIL 自检
```

### 启用/禁用执行流（安全边界）

`enable` 顺序：

1. 校验 `ifname`（1..15 位 `[A-Za-z0-9_.:-]`，拒绝 `lo`/`br-lan`/`lan*`/`wan`/
   `wan6`），要求 `/sys/class/net/<ifname>` 存在、是 USB net 接口、不是桥/从接口、
   未被其它 UCI interface 占用、`carrier=1`。
2. 检查 `/etc/dnsmasq.conf` 与 UCI 生成的 dnsmasq 配置（或 UCI dnsmasq 选项）
   是否有同名关键字（尤其 `log-facility`），有冲突直接报错并退出，**不修改任何
   网络配置**。
3. 按 wan zone 的 `option name 'wan'` 动态查找 zone，不硬编码 `@zone[N]` 索引。
4. 计算 metric：用户显式指定优先生效；否则取当前不含目标设备的所有 IPv4/IPv6
   默认路由最小 metric 的 `min - 1`（min=0 时用 0；无默认路由时用 10），不修改原
   `wan`/`wan6` 的配置和 metric。
5. 在第一次 UCI 写入前用 root-only 0700 目录创建快照：
   - `uci export` 全量导出（0600，**只在 RAM `/tmp/usbwan/backups/<时间>` 保存，
     从不打印、不返回、不写入日志/状态页**）；
   - 单独 `cp -p` 备份 `network`、`firewall`、`dhcp`、`gwrt`、`usbwan`（存在才备）。
6. 写入：
   - `network.usbwan=interface`：`proto=dhcp`、`device=<ifname>`、
     `sendclientid=auto`、`metric=<计算值>`、`auto=1`、`usbwan_managed=1`；
   - 把 `usbwan` 加入已存在 wan zone 的 `network` list（已在列表则不重复加）；
     NAT 完全交给防火墙 zone 的 masq/fw4 处理，不写任何 nft/iptables 规则；
   - `/etc/config/usbwan` 记录 `enabled/ifname/iface/metric/driver`（无敏感值）。
7. `/etc/init.d/network reload` + 防火墙 reload（`/etc/init.d/firewall reload`，
   回退 `fw4 reload`/`fw3 reload`）；有界等待 DHCP/网关。
8. 验证链路：`ping 网关` → `ping 223.5.5.5` → `nslookup openwrt.org`（DNS 名可
   在库内常量 `USBWAN_DEFAULT_DNS_NAME` 调整）。任一失败或 reload 失败自动从
   快照恢复 `network/firewall/dhcp/gwrt/usbwan` 并 reload，结果标记
   `rolled_back=true`，错误写 `/tmp/usbwan/last_error`（≤240 字节，无密钥）。
9. 成功后保留最近 5 份 RAM 快照（总量限制约 2 MiB，超过自动裁剪旧备份）；状态写
   `/tmp/usbwan/state`（约 200 B）。

`disable`：备份快照后从 wan zone 的 `network` list 移除 `usbwan`（只移除我们
加的项）、删除 `network.usbwan`、把 `/etc/config/usbwan` 置回 `enabled=0`、
reload network/firewall、清运行状态；不删除/禁用原 `wan`/`wan6`。

### 安全约束落实

- 不读取、不输出、不写日志任何 token/密钥/agent 凭证；探测和状态只读系统
  metadata/设备信息，备份文件仅留在 root-only RAM 目录，RPC 不返回备份内容。
- 特权操作只通过 rpcd 的固定方法 `luci.usbwan`（`status`/`probe`/`diagnose`/
  `selftest` 只读，`enable`/`disable` 写）执行；UI 无 `fs.exec`、无任意命令执行、
  无 UCI/文件直接写权限。
- 不修改原 `wan`/`wan6` 配置、不桥接 `br-lan` 与 USB 口、不开放 WAN input
  端口、不手写 nft/iptables 规则；ACL 仅授权 `luci.usbwan` 方法，不含全局
  `uci`/`file` 写权限。
- 所有 shell 脚本均经 `sh -n` 检查，使用 POSIX/BusyBox sh 语法（无 bashism；
  `local`/数组/`[[`/进程替换均未使用）。

## 3. 编译、集成、安装

### 3.1 打开 CONFIG 开关

标准 OpenWrt/ImmortalWrt 构建（包会被 luci.mk 自动纳入菜单）：

```sh
make menuconfig
# LuCI -> Applications -> luci-app-usbwan
# 可选编译期强制项（config 名字前缀为 CONFIG_PACKAGE_）：
#   CONFIG_PACKAGE_USBWAN_FORCE_IFNAME="usb0"
#   CONFIG_PACKAGE_USBWAN_FORCE_FIREWALL="fw4"
#   CONFIG_PACKAGE_USBWAN_FORCE_PACKAGE_MANAGER="apk"
#   CONFIG_PACKAGE_USBWAN_FORCE_LUCI="ucode"
#   CONFIG_PACKAGE_USBWAN_FORCE_KERNEL="6"
```

也可以用脚本追加 `.config` 后 `make defconfig`（空字符串表示 auto）：

```sh
cat >> .config <<'CFG'
CONFIG_PACKAGE_luci-app-usbwan=y
# 以下按需取消注释：
# CONFIG_PACKAGE_USBWAN_FORCE_IFNAME="usb0"
# CONFIG_PACKAGE_USBWAN_FORCE_FIREWALL="fw4"
# CONFIG_PACKAGE_USBWAN_FORCE_PACKAGE_MANAGER="apk"
# CONFIG_PACKAGE_USBWAN_FORCE_LUCI="ucode"
# CONFIG_PACKAGE_USBWAN_FORCE_KERNEL="6"
CFG
make defconfig
```

`CONFIG_PACKAGE_luci-app-usbwan=y` 会生成主包 `luci-app-usbwan`；若启用中文翻译
（默认由 `LUCI_LANG_zh-cn` 触发）还会生成 `luci-i18n-usbwan-zh-cn`。

### 3.2 多 SoC 构建命令示例

所有目标都使用同一包目录；只有目标配置/生成器不同：

```sh
# 通用：在目标构建树添加符号后
make package/luci-app-usbwan/compile

# Airoha AN7581/AN7583（GWRT）
sh gwrt-mk-an7581-config.sh
# 编辑生成的 config/config.an7581-* 或 .config 加入 CONFIG_PACKAGE_luci-app-usbwan=y
make -C . defconfig

# ZTE zx279133（GWRT，zte-gwrt 树）
VER=261215-01 sh gwrt-mk-sg350h-config.sh
# 在生成的 configs/config.zte-* 中打开 CONFIG_PACKAGE_luci-app-usbwan=y

# Realtek RTL9617C / TYFZA1（rtl9617c-tyfza1 分支）
VER=261215-01 sh gwrt-mk-tyfza1-config.sh
# 在 .config/configs/config.tyfza1-* 中打开 CONFIG_PACKAGE_luci-app-usbwan=y

# Qualcomm IPQ / MT7981 等其它目标：同样在菜单或 .config 打开该符号。
```

在实际固件里若使用生成器自动携带，可直接把 `luci-app-usbwan` 加入对应
`add_pkg` 列表（本包不修改任何 vendor include 脚本、`/usr/libexec/prism/`、
`/usr/share/zx279133/` 等只读路径）。

### 3.3 产物格式（apk / ipk）

包本身不硬编码包格式：OpenWrt/ImmortalWrt 构建树使用 apk 时会生成
`luci-app-usbwan-<版本>.apk`，使用 opkg 时生成 `.ipk`（两者均由 `luci.mk` 的
`BuildPackage` 生成）。安装：

```sh
# apk 目标
apk add /tmp/luci-app-usbwan-*.apk

# opkg 目标
opkg install /tmp/luci-app-usbwan_*.ipk
```

安装后由 rpcd/热点目录自动注册 `luci.usbwan` 对象；确认：

```sh
ls -l /usr/libexec/rpcd/luci.usbwan /usr/libexec/usbwan/
ubus list luci.usbwan
```

## 4. 使用与验证

### 4.1 CLI / 无浏览器调试

```sh
# 探测报告（JSON，可直接给回归收集）
/usr/libexec/usbwan/probe.sh

# 当前状态
/usr/libexec/usbwan/usbwan-ctl.sh status

# 启用/禁用（ifname/metric 可留空自动；root 执行）
# 自动识别当前 USB 接口（Android usb0 / iPhone eth1 等）：
/usr/libexec/usbwan/usbwan-ctl.sh enable '' ''
# 也可指定已存在的接口名，例如：
# /usr/libexec/usbwan/usbwan-ctl.sh enable usb0 ''
# /usr/libexec/usbwan/usbwan-ctl.sh enable eth1 ''
/usr/libexec/usbwan/usbwan-ctl.sh disable

# 实时诊断与 PASS/FAIL 自检
/usr/libexec/usbwan/usbwan-ctl.sh diagnose
/usr/libexec/usbwan/selftest.sh
```

LuCI 页面位于“网络 → USB 共享网络 (WAN)”（admin/network/usbwan）。页面按钮：
**启用 USB WAN**、**禁用 USB WAN**、**诊断**、**刷新探测**、**自检 PASS/FAIL**；
下方显示当前状态、实时链路诊断、探测报告与原始 JSON。

### 4.2 验收场景对应

- 无 USB 共享/无 carrier：`enable` 在写 UCI 前返回 `ok=false`，消息包含
  “未检测到 USB 网络设备”或“无 carrier”，`/etc/config/network`/`firewall` 零改动。
- 有 USB 共享：取得 IPv4、生成默认路由且 metric 低于其它默认路由；LAN 侧经 wan
  zone NAT 上网；页面诊断显示 gateway/uplink/DNS 全 PASS。
- 重复启用：`network.usbwan` 复用且仅在 wan zone 列表缺少时添加一次；重算 metric
  时排除目标设备自身默认路由，避免每次递减。
- 禁用：删除 `network.usbwan`、从 wan zone network 列表移除、reload、清状态；
  原 `wan`/`wan6` 保持不变。
- 失败回滚：reload/链路验证失败恢复备份并 reload，返回 `rolled_back=true` 和原因。

### 4.3 板级探测命令（给其它 SoC 的回归 profile）

```sh
uname -a; cat /etc/openwrt_release; df -h; cat /proc/cpuinfo | head -30
lsusb; dmesg | grep -i -E 'usb|rndis|cdc' | tail -30
nft list ruleset | head -50          # 确认是否 fw4/nft
which apk opkg; cat /etc/os-release
/usr/libexec/usbwan/probe.sh         # 本插件 JSON 探测报告
```

## 5. 回滚与故障排查

- **自动回滚**：`enable` 在启动/重载/链路验证失败时已自动恢复快照并 reload；
  接口返回 `{"ok":false,"rolled_back":true,...}`，错误在状态页“最近错误”。
- **手动回滚到快照**（恢复网络配置；备份目录权限 0700，注意不要打印到终端/日志）：

```sh
ls -ld /tmp/usbwan/backups/*
# 选择快照目录（包含 network/firewall/dhcp/gwrt/usbwan 与 configs.list）
SNAP=/tmp/usbwan/backups/<时间戳>
for c in $(cat "$SNAP/configs.list"); do cp "$SNAP/$c" "/etc/config/$c"; done
/etc/init.d/network reload
/etc/init.d/firewall reload   # 或 fw4 reload / fw3 reload
```

- **驱动缺失**：打开状态页“USB 网卡驱动探测”或 `probe.sh` 查看
  `usb.drivers[].status`；按所需类型补 `kmod-usb-net-rndis` / `kmod-usb-net-ipheth`
  等（本树已有 GWRT 驱动包组；若仅 `missing` 则检查 `/lib/modules/$(uname -r)`）。
- **carrier=0 / carrier 读取 EINVAL**：Android RNDIS/CDC 与 iPhone `ipheth`
  在 netdev 尚未 up 时不会报告 carrier；启用流程会在写 UCI 前临时
  `ip link set dev <ifname> up` 并等待 carrier=1（失败会恢复 down 且不改配置）。
  若等待后仍为 0，确认手机已打开 USB 共享模式、线缆支持数据、USB host 控制器
  已加载（部分目标需要 `kmod-usb3`/平台 USB PHY 驱动）。iPhone 还需在手机上
  “信任此电脑”，并等待 carrier 变为 1 后再启用。
- **Android / iPhone 接口名不同**：Android RNDIS/CDC NCM 常为 `usb0`；
  iPhone `ipheth` 固定使用 `eth%d`（本机已有 `eth0` 时通常为 `eth1`），
  不是 `usb0`。页面打开后点“刷新探测”会显示/自动填入候选接口；留空输入
  或旧配置名不存在时会自动回退到当前检测到的 USB 接口。
- **DHCP 超时**：检查 `logread -e netifd`、`ifstatus usbwan`、`ip -4 addr show
  dev <ifname>`；确认 USB 网卡驱动匹配设备 ID（状态页 USB 设备列表）。
- **dnsmasq 关键字冲突**：状态页/`enable` 会报
  `dnsmasq 配置关键字冲突：<key>`；先清理 `/etc/dnsmasq.conf` 与 UCI dnsmasq
  的重复关键字（尤其 `log-facility`），脚本不会静默覆盖任何一侧。
- **fw4/fw3/iptables 混合后端**：探测报告会显示 `backend/detected`；可临时用
  `USBWAN_FORCE_FIREWALL_ENV=fw4`（开发测试）或编译期
  `CONFIG_PACKAGE_USBWAN_FORCE_FIREWALL="fw4"` 强制，但不要同时手写 nft 规则。
- **数据/配置**：状态只写 `/tmp/usbwan/{state,last_error,last_error_ts,hotplug,
  backups/}`；备份总量约限制 2 MiB；重启后 /tmp 清空，不影响 `/etc/config`。

## 6. 覆盖与未覆盖（按当前源码验证记录）

- **已实现并可探测/分支**：kernel 6.x/7.x 模块布局探测；fw4 优先、fw3/iptables/
  mixed 回退；apk/opkg 探测；ucode/Lua/混合 LuCI 与主题探测；fullcone/flow
  offloading 能力探测；14 类 USB net 驱动探测；swap/内存/overlay/tmp 空间探测。
- **未覆盖/假设（需实机验证）**：
  1. 本环境没有目标 SoC 板卡、USB 手机共享设备或固件编译产物，因此未做实机
     `enable/disable`、NAT 上网、4G/iPhone USB 绑定顺序、内核 6.x 与 7.x 实际
     USB 子系统动态行为验证；请在目标板运行 4.3 命令和 `selftest.sh` 后反馈。
  2. 状态页 UI 面向现代资源视图 LuCI（menu.d + `rpc.declare`，如 GWRT r139）；
     传统 Lua-only LuCI 会在探测报告显示 `family=lua` 并显示兼容提示，但未提供
     Lua 视图页面（rpcd 与 CLI 不依赖 LuCI 版本）。若需 Lua 视图可增加
     `luasrc` 兼容层。
  3. 默认 DNS 自检域名为 `openwrt.org`，外网不可达环境可能需在
     `usbwan-lib.sh` 修改为本地可达域名；这不影响驱动/接口探测。
  4. fw4 的 NAT 活跃检测使用 `nft list chain inet fw4 srcnat_<zone>`，fw3/
     iptables 使用 `iptables -t nat -S postrouting_<zone>`；若发行版修改了
     chain 命名，状态会显示 `unknown`，但 zone masq 探测仍有效。
  5. 编译期强制项在 `compile-defaults.conf` 中以未转义单引号值写入；请仅填写
     简单 ASCII 值（ifname 字符集/自动、firewall 枚举、apk/opkg、ucode/lua/
     mixed、6/7）。
