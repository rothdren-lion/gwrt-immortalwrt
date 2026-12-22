# 2026-12-20 SS-01 启动后不分配 IP / 反复重启式断网：gwrt-wifi-late 无限重载循环

## 现象

用户刷入 IPQ60xx SS-01 固件后，系统启动但客户端拿不到 DHCP 地址，随后网络反复中断，
看起来像自动重启；当前没有 TTL 串口可读取现场日志。

## 源码定位

SS-01 的 261216/261218/261219 系列镜像都包含 `gwrt-device-defaults` 的
`gwrt-wifi-late`（启动优化阶段引入），该脚本和 init 存在与 AN7581 12 月 16 日
`2bb2ccf376` 相同的缺陷，但 IPQ60xx 分支在切出后没有合入该修复：

- `package/gwrt-device-defaults/files/gwrt-wifi-late` 的 `up_radios()` 使用
  `json_get_keys radios radios`。`ubus call network.wireless status` 返回的是顶层
  `radio0`/`radio1` 对象，第二参数 `radios` 被当成嵌套键，取不到任何键，
  `up_radios` 永远输出 `0`。SS-01 有两个无线 radio，`enabled=2`，
  因此永远判定 `0/2` 未启动。
- 脚本每 15 秒调用 `/sbin/wifi reload`。本树 `/sbin/wifi` 的 `wifi_reload()`
  是 `ubus call network reload`，实际重载整个网络（包括无线和接口事件），
  不是仅重启无线。
- 12 次重试（约 3 分钟）后脚本退出，但 `gwrt-wifi-late.init` 仍有
  `procd_set_param respawn 3600 5 3`，procd 会再次拉起，形成无限循环。
  客户端无法稳定关联/获得 DHCP 地址，网络每 15 秒左右重新初始化，表现为反复
  “自动重启”式断网。

## SS-01 相关其它源码缺口（同分支核对）

- `261216-01` 使用的 `ipq60xx-easymesh-261216` 旧提交树缺少 SS-01 NSS 修复：
  DTS 未包含 `ipq6018-nss.dtsi`（DTB 无 `qcom,nss`/`qcom,nss-common` 节点），
  `nss-firmware` 安装阶段未建 `qca-nss0.bin` 软链，`0921` 时钟补丁缺少
  `bias_pll_cc_clk` 的全局 `.name` 回退。后续分支已切入原生
  qca-ppe + nss-wifi 配置。
- 当前分支 `nss-wifi-drv` 的 `nss-wifi.init` 仍把 NSS 核设备写死为
  `/sys/bus/platform/devices/39000000.nss`（实际设备树节点为
  `40000000.nss`），会静默回退 host ath11k；对应 `ba9b68c24f` 修复（r4）
  尚未合入，需在启用原生 NSS Wi-Fi offload 前单独处理。

## 修复

- `package/gwrt-device-defaults/files/gwrt-wifi-late`：
  `json_get_keys radios radios` → `json_get_keys radios`。
- `package/gwrt-device-defaults/files/gwrt-wifi-late.init`：移除
  `procd_set_param respawn 3600 5 3`，该脚本只应在启动时执行一次并在内部重试。
- `scripts/tests/test-gwrt-platform-hardening.sh`：加入上述两项回归断言。

## 验证

- `sh -n package/gwrt-device-defaults/files/gwrt-wifi-late package/gwrt-device-defaults/files/gwrt-wifi-late.init scripts/tests/test-gwrt-platform-hardening.sh` 通过。
- `sh scripts/tests/test-gwrt-platform-hardening.sh .` 全部通过，新增两项：
  `wifi-late uses single-arg json_get_keys radios`、`wifi-late init is one-shot`。

未重新编译固件、未刷机；需下一版构建后在 SS-01 上验证稳定 DHCP、无线和长期在线。
