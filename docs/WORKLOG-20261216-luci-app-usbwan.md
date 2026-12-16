# 2026-12-16 luci-app-usbwan：USB 共享网络作为额外 WAN

## 结论

新增独立 LuCI 包 `package/luci-app-usbwan/`（未编译、未刷机、未修改 vendor
include/只读路径）。把手机 USB 共享 / USB 网卡（RNDIS、iPhone ipheth、CDC、
常见 USB Ethernet）作为额外 WAN：运行时探测 SoC/内核/防火墙/包管理/LuCI/主题/
offload/USB 驱动/资源，写 UCI `network.usbwan` 并只把接口加入现有 wan zone，
不删除原 wan/wan6、不桥接 LAN、不手写 nft/iptables 规则。特权操作全部通过
rpcd 固定方法 `luci.usbwan`。

## 文件清单（17 个）

- `package/luci-app-usbwan/Makefile`（`luci-app-usbwan` +
  `CONFIG_PACKAGE_USBWAN_FORCE_{IFNAME,FIREWALL,PACKAGE_MANAGER,LUCI,KERNEL}`；
  luci.mk 自动生成 apk/ipk，po 生成 `luci-i18n-usbwan-zh-cn`）
- `README.md`、`po/zh_Hans/usbwan.po`
- `htdocs/luci-static/resources/usbwan/api.js`
- `htdocs/luci-static/resources/view/usbwan/status.js`
- `root/etc/config/usbwan`、`root/etc/uci-defaults/95_luci-app-usbwan`、
  `root/etc/hotplug.d/iface/90-usbwan`
- `root/usr/libexec/rpcd/luci.usbwan`
- `root/usr/share/rpcd/acl.d/luci-app-usbwan.json`
- `root/usr/share/luci/menu.d/luci-app-usbwan.json`
- `root/usr/share/usbwan/compile-defaults.conf`
- `root/usr/libexec/usbwan/{usbwan-lib.sh,usbwan-json.sh,usbwan-ctl.sh,probe.sh,selftest.sh}`

## 关键实现

- 探测报告：`/usr/libexec/usbwan/probe.sh` 输出 JSON，包含 SoC/DTS/target、
  内核 6/7 布局、firewall backend 与 fw4/fw3/nft/iptables 标志、apk/opkg、
  LuCI ucode/lua/资源视图/主题、flow offload/fullcone、14 类 USB net 驱动、
  USB 接口/设备、内存/swap/overlay/tmp、编译期强制项。
- `enable`：预检 ifname/设备/carrier/桥接/usbwan 冲突→dnsmasq 同名关键字冲突
  （log-facility 等，命中即终止且不改配置）→动态查 name=wan zone→计算低于现有
  默认路由的 metric（排除目标设备自身）→0700/0600 RAM 快照（uci export + 单独
  backup network/firewall/dhcp/gwrt/usbwan）→写 network.usbwan/firewall list→
  reload network+firewall→等待 DHCP/网关→ping 网关→ping 223.5.5.5→nslookup；
  任一失败恢复快照并 reload。
- `disable`：移除 wan zone network list 中的 usbwan、删 network.usbwan、清
  usbwan 状态字段、reload、清 /tmp 运行状态；原 wan 不变。
- `selftest.sh`：ifname/driver/carrier/DHCP/网关/metric/NAT/两个 ping/DNS 输出
  PASS/FAIL，全部通过才 exit 0。
- 安全：ACL 只授权 `luci.usbwan` 读/写方法；状态/备份在 `/tmp/usbwan`（备份
  0600/目录 0700，最多 5 份约 2MiB）；不输出/记录 token、密钥、agent 凭证；
  不修改原 wan、不桥接 LAN、不开 WAN input、不写规则。

## 本地验证（未编译目标固件）

- 所有 shell `sh -n` 通过（POSIX/BusyBox 语法）；两个 JS `node --check` 通过；
  ACL/menu JSON 解析通过；主机及沙箱 `probe/status/diagnose` JSON 校验通过。
- `/tmp/usbwan-test` 用假 sysfs/UCI/ip/ping/nslookup 沙箱回归通过：
  无 carrier 零配置改动、DNS `log-facility` 冲突零改动、链路失败自动回滚并
  reload、启用成功 metric=9（原 wan=10）、重复启用 already_enabled=true 且
  firewall list 无重复、disable 后无 usbwan/原 wan metric=10、selftest RESULT: PASS。
- 未覆盖/待实机验证：未编译任何目标固件；未在真实 6.x/7.x、fw3/iptables 与
  apk/opkg 板卡做动态 USB 拔插/NAT 上网验证；传统 Lua-only LuCI 仅探测提示，
  状态页面向资源视图 LuCI（rpcd/CLI 不依赖 LuCI 版本），详见 README 第 6 节。
