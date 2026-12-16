# 2026-12-16 ZTE F7005MV3 统一加固与 luci-app-usbwan

## 请求与范围

用户转交 F7005MV3（GWRT 261215-01，ZTE ZX279133，无 RTC，USB RNDIS 共享网络）
的实测报告和 (a)-(f) 修复清单，并选择由本会话统一处理：
在 `zte-gwrt` 源码实现 `luci-app-usbwan` 和全部修复。**未刷机、未上传/修改实时
设备、未连接路由器**；仅完成源码、配置默认值、迁移备份/回滚和离线测试。

## 实现

### 新增 `luci-app-usbwan`（ZTE）

路径：`zte-gwrt/package/zte/luci-app-usbwan/`

- 默认配置 `root/etc/config/usbwan`：启用、自动检测 USB 网络设备、逻辑接口
  `usbwan`（DHCP，metric 20）、自动加入 WAN 防火墙 zone，空 `device` 自动选择
  第一个可用 USB tethering/网卡设备；可固定为 `usb0` 等。
- `/usr/libexec/gwrt-usbwan`：通过 sysfs 识别 RNDIS/CDC/NCM/MBIM/EEM/iPhone/USB
  网卡驱动及 USB ID；支持状态 JSON、应用配置、热插拔增删、UCI 备份、回滚。
  - 每次修改前将 `network`/`firewall`/`usbwan` 的原始文件和 `uci export` 存入
    `/etc/usbwan/backups/<timestamp>/`，保留最近 5 份，`.latest` 指向最新。
  - 配置提交/network 或 firewall reload 失败自动恢复备份并记录 `rolled_back`。
  - 自动处理：没有 USB 设备（`no_device`）、设备被 LAN 桥占用或已被其他网口使用
    （`conflict`）、无 carrier（`waiting_carrier`）、有 carrier 未获得 DHCP 租约
    （`waiting_lease`）、禁用（`disabled`）；无设备/无租约时不会破坏原网络配置。
  - 早期启动（netifd/fw4 尚未启动）只落盘 UCI，不因服务未就绪误判失败回滚。
  - 兼容 fw4/fw3（UCI firewall zone 做法相同，reload 探测 nft/iptables 规则表）
    及 apk/opkg（运行时不依赖包管理器；状态中上报当前检测结果）。
- `/etc/init.d/usbwan`（START=21）和 `etc/hotplug.d/net/20-gwrt-usbwan`：
  开机/热插拔自动应用；`hotplug.d/net/90-usb-lan` 在 usbwan 启用且匹配时不再把
  同一 USB 设备桥接进 br-lan。
- LuCI：`admin/network/usbwan` 页面（`view/network/usbwan.js`）、rpc 插件
  `luci.usbwan`（status/apply/rollback/backup_list）、ACL、菜单、ucitrack。
  页面显示设备、状态、carrier/IPv4/网关/租约、最近备份，可保存应用、重新检测、
  回滚最近备份。`/etc/usbwan/backups/` 加入 sysupgrade keep.d。
- `gwrt-mk-sg350h-config.sh` 增加包选择及 `need_pkg` 校验；当前 `.config` 和
  `configs/config.zte-261215-01-f7005mv3` 已补 `CONFIG_PACKAGE_luci-app-usbwan=y`。

### (a) dnsmasq 配置冲突前置自检

- 新增 `/usr/libexec/gwrt-dnsmasq-conf-guard`（base-files）：
  - `check-candidate <candidate>`：解析 UCI 生成的 `/var/etc/dnsmasq.conf.*`；若首次
    启动文件尚未生成，则从 `/etc/config/dhcp` 推导初始化生成的配置关键字，与候选
    `/etc/dnsmasq.conf` 比较，阻止重复 singleton 关键字（如 `log-facility`），允
    许 `address`/`server`/`log-queries` 等 dnsmasq 支持重复的关键字。
  - `check-startup <generated> [extra]`：解析实际生成的 UCI 配置与
    `/etc/dnsmasq.conf`，启动前冲突报错。
- `dnsmasq.init` 在生成配置后、procd 启动前调用 `check-startup`；失败记 logger 和
  stderr 并拒绝启动该实例。
- `gwrt-tv-adblock` 改为先生成候选临时文件，经 guard 与 `dnsmasq --test` 校验后原
  子替换 `/etc/dnsmasq.conf`；失败保留旧规则，不再原地破坏。
- `default-settings` 不再向 `/etc/dnsmasq.conf` 追加 `log-facility=/dev/null`。
- 新增一次性迁移 `35_zte-mgmt-hardening` 删除历史默认行，并在备份中保留原文件与
  `uci export`。

### (b) `/tmp/dnsq.log` 内存增长

- `/etc/config/gwrt` 新增 `dns_log` 节：默认 `enabled=0`（关闭 logqueries），
  `max_bytes=1048576`、`max_lines=5000`，均可配置；`38_gwrt-dns-log-defaults`
  为升级设备补节。
- `gwrt-dns-urls` init 改为 START=17（在 dnsmasq START=19 前生效）；默认关闭时
  将 `dhcp.@dnsmasq[0].logqueries=0`、删除旧 `/tmp/dnsq.log` facility 和日志文件；
  启用时写 `logqueries=1`、`logfacility=/tmp/dnsq.log` 并以配置阈值启动 ucode；
  UCI 变化且 dnsmasq 运行时重启它；新增 `service_triggers`。
- `dns-urls.uc` 移除固定 2MiB 轮转，按 `max_bytes`/`max_lines` 截断（每次循环统计
  新行并截空），保留原 15 分钟窗口聚合快照。

### (c) uhttpd / honk-core 监听与 WAN 防护

- 新增 `/usr/libexec/gwrt-uhttpd-listen`：从 netifd/UCI 获取 LAN IPv4、全局 IPv6
  （含 ULA）及 loopback，保留原 uhttpd 端口，重写 `listen_http`/`listen_https`，
  移除 `0.0.0.0`/`[::]` 通配绑定。
- `uhttpd.init` 启动前调用归一化；主题 `33_gwrt-dual-theme-port` 添加 80/81/443/
  444 时仅使用 LAN/loopback 并调用归一化；`uci-defaults` 迁移现有配置；
  `hotplug.d/iface/25-gwrt-uhttpd-listen` 在 LAN ifup 后同步地址。
- `35_zte-mgmt-hardening` 增加 UCI firewall 规则 `gwrt_wan_mgmt_guard`：源 `wan`
  （含后续加入的 usbwan）TCP/UDP 目标端口 `80 81 443 444 9527 9090` REJECT，
  fw4/fw3 通用。
- honk 默认 `config.dae` 将 `native_api.listen` 从 `0.0.0.0:9527` 改为
  `127.0.0.1:9527`（Clash API 已为 `127.0.0.1:9090`），并更新注释说明用 SSH
  隧道访问；`honk.uci-defaults` 和 35 迁移将旧配置中的 `0.0.0.0:9527/9090`
  替换为 loopback（保留 `.pre-loopback` 备份）。WAN 防护规则同时兜底任何显式
  LAN 监听配置。

### (d) 无 RTC 时间与时钟

- 新增 `/usr/libexec/gwrt-fake-hwclock`：无 `/dev/rtc0` 时将当前 epoch 原子保存到
  `/etc/gwrt/fake-hwclock`（2000 年后才保存），启动时当前时间落后于保存值则恢复。
- `sysfixtime` 的 boot/stop 接入 load/save；新增 target init
  `gwrt-fake-hwclock`（START=97，procd 每 30 分钟保存）及
  `/etc/hotplug.d/ntp/10-gwrt-fake-hwclock`（NTP 事件后保存）；
  `/etc/gwrt/fake-hwclock` 加入 sysupgrade keep.d。
- `35_zte-mgmt-hardening` 将 `system.@system[0].timezone` 设为 `CST-8`、
  `zonename` 设为 `Asia/Shanghai`，保证日志统一 UTC+08:00；fake-hwclock 同时减小
  NTP 首次校时跳变和 cron time disparity 警告。

### (e) gwrt-agent 401 可见化与重新绑定引导

- `gwrt-agent` 新增 `status-json`（含 `auth=ok/rejected`、reason、level、retry_in、
  device_id、endpoint、firmware 等，不暴露 pair/local token）、`pair-guide`、
  `recheck`（手动重试注册，传输失败不丢已拒绝状态）；`auth_fail` 级别封顶 6，
  同一拒绝不再每小时刷同一行日志，重试仍按 60/300/900/1800/3600 秒退避。
  `STATE_DIR` 支持 `GWRT_AGENT_STATE_DIR` 便于离线测试。
- 新增 rpc 插件 `/usr/libexec/rpcd/gwrt-agent`、ACL `gwrt-agent`、菜单
  `admin/system/gwrt-agent` 和 LuCI 页面 `view/system/gwrt-agent.js`
  （显示设备码、端点、传输、拒绝原因/重试信息、重新绑定步骤，按钮刷新/重试）。
- 主题 `gwrt-navbar-status` 增加 `agent.auth/reason/retry_in/level`；
  `gwrt-navbar.js` 在 auth=rejected 时在页面顶部显示“需要重新绑定”横幅并链接到
  绑定页，仅当新页面菜单存在时触发，避免影响尚未带该页面的其它构建。

### (f) 回滚与失败路径

- 35 一次性加固脚本备份 `/etc/dnsmasq.conf`、`/etc/config/{uhttpd,firewall,
  system,dhcp,gwrt}`、`/etc/honk/config.dae` 原始文件及 `uci export` 到
  `/etc/gwrt-backups/20261216-hardening/`，生成可执行 `rollback.sh`（恢复文件并
  reload network/firewall/dnsmasq/uhttpd/honk）。
- usbwan 每次 apply 前保存 UCI 原始文件/导出，失败自动回滚，提供 `rollback`
  CLI/rpc/UI 按钮和最近 5 份快照。
- 覆盖：apk/opkg（脚本不依赖包管理器，状态上报检测结果）、fw4/fw3（UCI 规则 +
  reload 探测）、kernel 6.x/7.x（只用 sysfs/netlink/ip/uci 稳定接口）、无 usb0、
  无 carrier、无 DHCP 租约；离线测试含失败重载自动回滚与显式回滚。

## 测试与构建验证

- `tests/test-zte-hardening.sh`：guard 冲突/放行、uhttpd LAN/ULA/loopback 归一化、
  35 迁移与生成 rollback.sh 执行恢复、dns_log 默认关闭/启用设置、fake-hwclock
  保存/读取、agent status-json/pair-guide；全部通过。
- `package/zte/luci-app-usbwan/tests/test-usbwan.sh`：无设备、无 carrier、无 DHCP
  租约、正常连接、配置提交/网络 reload 失败自动回滚、设备冲突、禁用、显式回滚、
  fw3/apk 检测、JSON 输出；全部通过。
- `ucode -c` 校验 `dns-urls.uc` 语法；host ucode 实跑截断逻辑（150 行 / 10KB 输入
  在 max_lines=100 下被清空并正常输出快照）。
- 主题规范源已用 `sync-packages.py` 同步到 outer flat/nested/lite 及 `zte-gwrt`
  （`sync-packages.py --check` 通过）。
- 本地已编译：`base-files`、`luci-app-usbwan`、`gwrt-agent`（1712-r14）、
  `luci-theme-gwrt`（r140）、`gwrt-tv-adblock`（2.2-r4）、`dnsmasq-full`
  （2.93-r5）、`uhttpd`、`default-settings`（r30）；生成器以
  `DEVICES=zte_f7005mv3` 试跑并保留 `luci-app-usbwan=y`。
- 未构建完整固件镜像（honk Rust 重编耗时，留待下次构建）；未刷机、未操作实机。
  实机验证需新固件或手动部署这些包/配置后进行。
> 2026-12-16 跨平台同步时补修：`do_recheck()` 成功后会误写回旧拒绝状态的问题已修复，ACL 去掉整份 `gwrt-agent` UCI 读权限（仅保留 ubus status/recheck），菜单不再依赖 UCI；详见 `docs/WORKLOG-20261216-cross-platform-hardening.md`。
