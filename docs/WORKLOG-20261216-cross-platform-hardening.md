# 2026-12-16 AN7581 / RTL9617C / IPQ60xx 同源加固与 USB WAN

## 范围与核查结果

按 ZTE F7005MV3 的实测问题逐项检查三个工作树：

- IPQ60xx：本工作树，分支 `ipq60xx-honk-4model-261216`
- AN7581：`/tmp/opencode/fttr-branch`，分支 `an758x-fttr-261210`
- TYFZA1（RTL9617C）：`/home/godsun/build/gwrt-tyfza1`，分支
  `rtl9617c-tyfza1-gige-261205`

三套源码都存在同类问题：`default-settings` 仍向 `/etc/dnsmasq.conf` 追加
`log-facility=/dev/null`，而主题 `gwrt-dns-urls` START=96 又把
`logqueries=1` + `logfacility=/tmp/dnsq.log` 写入 UCI，启动即可能重复
`log-facility`；查询日志常开且无行数上限；uhttpd 仍为 `0.0.0.0`/`[::]`
通配监听；honk `native_api.listen` 仍为 `0.0.0.0:9527`；缺少 fake-hwclock
与升级迁移；旧版 agent 只有指数退避没有可见的重新绑定入口；三套树都没有
跨平台 USB WAN 包。**未构建完整镜像、未刷机、未操作实机。**

## 实施内容（三棵树同步）

### 1. DNS 冲突前置校验与安全写入

- `package/base-files/files/usr/libexec/gwrt-dnsmasq-conf-guard`：
  `check-startup` 校验 UCI 生成配置与 `/etc/dnsmasq.conf` 的 singleton
  关键字冲突（允许 `address`/`server`/`log-queries` 等可重复项），
  `check-candidate` 在首次启动没有生成文件时从 UCI 选项推导。
- `dnsmasq.init` 启动前调用 `check-startup`，失败记日志并拒绝启动；包
  release 3→4。
- `gwrt-tv-adblock` 先生成候选文件，经 guard + `dnsmasq --test` 校验后
  原子替换，失败保留旧规则；release 3→4。
- `default-settings` 不再追加 `log-facility=/dev/null`；release 29→30。

### 2. DNS 查询日志默认关闭与大小限制

- 主题 r140（AN7581/TYFZA1 由 r139 升到 r140，规范源加全部副本同步；
  缓存版本更新为 `20261216r140`）：
  - `/etc/config/gwrt` 增加 `dns_log` 节，默认 `enabled=0`、
    `max_bytes=1048576`、`max_lines=5000`；新增 `38_gwrt-dns-log-defaults`
    迁移脚本补节。
  - `gwrt-dns-urls` START=96→17，在 dnsmasq 前生效；默认清除
    `logqueries` 和管理过的 `/tmp/dnsq.log` facility，启用时按配置阈值
    启动守护并支持 UCI reload trigger。
  - `dns-urls.uc` 接收 `max_bytes`/`max_lines` 参数，按行数和字节数截断，
    仍保留 15 分钟窗口聚合。

### 3. uhttpd / honk 管理面监听与 WAN 防护

- 新增 `gwrt-uhttpd-listen`（LAN IPv4/IPv6/ULA + loopback，保留端口）、
  `uhttpd.init` 启动前归一化、`25-gwrt-uhttpd-listen` iface ifup/ifupdate
  热插拔；主题 `33_gwrt-dual-theme-port` 只添加 LAN/loopback 端口。
- 三棵树 `feeds/daeuniverse/honk/files/config.dae` 与 `honk.uci-defaults`
  改为 loopback 监听并迁移旧 `0.0.0.0:9527/9090`，同时放入
  `gwrt-overlays/feeds/daeuniverse/honk/files/`，CI 每次覆盖 feeds 后仍生效。
- 新增通用 `package/base-files/files/etc/uci-defaults/25_gwrt-mgmt-hardening`：
  备份 `/etc/dnsmasq.conf`、uhttpd/firewall/system/dhcp/gwrt/usbwan 配置及
  `uci export` 到 `/etc/gwrt-backups/20261216-hardening/`，生成可执行
  `rollback.sh`；清理旧 `log-facility=/dev/null`，归一化 uhttpd，添加
  UCI 规则 `gwrt_wan_mgmt_guard`（`src wan`、TCP/UDP 80/81/443/444/9527/9090
  `REJECT`，fw4/fw3 通用），迁移 honk 监听并启用 fake-hwclock。

### 4. 无 RTC 时钟持久化

- 新增 `gwrt-fake-hwclock` helper：无 `/dev/rtc0` 时把当前 epoch 原子保存到
  `/etc/gwrt/fake-hwclock`，boot 时仅在当前时间落后时恢复；`sysfixtime`
  boot/stop 接入。`/etc/init.d/gwrt-fake-hwclock` START=97 每 30 分钟保存，
  NTP 事件 hotplug 立即保存，`lib/upgrade/keep.d/gwrt-fake-hwclock` 保留升级。
- 通用 35 迁移把时区设为 `CST-8`/`Asia/Shanghai`（TYFZA1 原有
  `95-tyfza1-timezone` 仍保留并幂等）。

### 5. gwrt-agent 认证失败可见化与重新绑定

- 三套树均新增 `status-json`（不返回 pair/local token）、`pair-guide`、
  `recheck`；`auth_fail` 级别封顶 6，同一拒绝不再每小时重复日志；
  `STATE_DIR` 支持 `GWRT_AGENT_STATE_DIR` 便于离线测试。修复了
  `do_recheck()` 在成功清除拒绝状态后又把旧状态写回的缺陷（ZTE 参考树同修）。
- 新增 rpcd 插件、窄 ACL（仅 `gwrt-agent` ubus status/recheck，不读整份
  UCI 配置）、菜单 `admin/system/gwrt-agent`、LuCI 页面
  `view/system/gwrt-agent.js` 以及 postinst 刷新 rpcd/缓存。
- 主题 r140 `gwrt-navbar-status`/`gwrt-navbar.js` 增加 `agent.auth` 字段与
  “需要重新绑定”横幅。

### 6. 跨平台 `luci-app-usbwan`

- 将通用包 `package/luci-app-usbwan/` 同步到三棵树（外层工作树原有实现，
  保留 probe/诊断/自检/UI/rpcd 固定方法），补强 DNS 冲突检查：优先调用
  `gwrt-dnsmasq-conf-guard`，避免把 `address` 等可重复关键字误报为冲突，
  guard 不可用时保留旧逻辑。
- 主题 `90-usb-lan` 同时兼容通用包 `usbwan.global` 与 ZTE 包
  `usbwan.main` schema，并优先以 `network.usbwan.device` 判断实际管理设备。
- 三套生成器都加入 `luci-app-usbwan`：IPQ60xx Python 生成器/校验器、
  AN7581/TYFZA1 shell 生成器（外层旧生成器副本也同步）。

## 验证

- 三个树均运行 `scripts/tests/test-gwrt-platform-hardening.sh`：DNS guard
  冲突/放行、uhttpd LAN/ULA/loopback、35 迁移/回滚（bwrap 隔离）、
  `dns_log` 默认关闭/启用、主题配置副本、fake-hwclock、agent
  status-json/pair-guide/recheck 成功/传输失败/再拒绝分支、USB WAN 接入
  检查全部通过。
- 三个树均运行 `scripts/tests/test-gwrt-usbwan-generic.sh`（bwrap 隔离
  `/etc`、`/sys/class/net` + mock ip/uci/network/firewall/guard）：无 usb0、
  无 carrier、DNS 冲突不改配置、正常启用写 network/firewall/备份/状态、
  reload 失败自动回滚、disable 移除成员、probe JSON 通过。
- 主题：三树 `sync-packages.py --check`、`test-gwrt-theme-security-ports.js`、
  r122/r128 及 sync 回归通过；外层 `scripts/gwrt-source-preflight.sh` 通过。
- AN7581 `scripts/tests/test-an7581-profile-packages.sh` 通过；IPQ60xx
  生成器/校验器临时 seed 试跑确认 `CONFIG_PACKAGE_luci-app-usbwan=y` 并
  校验通过。
- 在 TYFZA1 本地构建树临时启用并编译 `luci-app-usbwan` 成功（生成
  `luci-app-usbwan-1.0.0-r1.apk` 26,381 B，含中文包；编译后恢复原 `.config`）。
- ZTE 参考树 `tests/test-zte-hardening.sh` 与
  `package/zte/luci-app-usbwan/tests/test-usbwan.sh` 回归仍通过。

## 未验证与注意事项

- 未编译整机固件、未推送、未刷机；USB WAN 实机联网、真实 fw3/iptables 与
  6.x/7.x 拔插、uhttpd 实际端口隔离、Honk 实际监听、无 RTC 断电恢复和
  agent 实机重新绑定均待实机验证。
- TYFZA1 的 GitHub workflow 在非 master 分支会从 `origin/master` 覆盖
  `package/`、`gwrt-theme-V3/`、`scripts/`、`configs/`、`.github/`、
  `gwrt-*.sh`；后续走 GitHub 编译前需把这些共享层修改合入 master（或调整
  workflow 的共享层同步策略），否则云端会丢掉本次 TYFZA1 修复。
- 回滚：设备上运行 `/etc/gwrt-backups/20261216-hardening/rollback.sh` 可恢复
  迁移前配置；USB WAN 保留最近 5 份快照（`/tmp/usbwan/backups/`），
  `usbwan-ctl.sh disable` 可显式禁用。
