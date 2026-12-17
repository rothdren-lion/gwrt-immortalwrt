# 运营商光猫 SoC 系列图｜硬件、DTS 与跑分依据

整理日期：2026-12-10。海报数据文件：`series_data.json`、`hardware_data.json`。

## 1. 清单口径

- 共 **27 个去重后的光猫 / ONU 机型**：AN7581 9 款、AN7583 1 款、RTL9617C 3 款、ZX279132 1 款、ZX279133 13 款。
- 同一物理机型的 CT/CU、UBI、USB/SFP、2.5G/4GE、H01/H10 等 DTS 或镜像变体合并为一个机型。
- 排除开发板、纯路由器及未使用内置 PON 的设备：AN7581/AN7583 EVB、Gemtek W1700K、Nokia Valyrian、Quantum Fiber Q1000K、ZTE SR1010 / SR1010 Max。
- **DTS 适配不等于全部功能已实机验证，也不等于存在可直接刷入的稳定固件。** ZWRT 支持表会区分 sysupgrade/initramfs、已实测/测试中。
- 机型上的 2.5G / Wi-Fi 标签表示对应 DTS、项目支持表所列的**板载硬件**；不代表当前每个固件分支都已驱动。

## 2. SoC 独特硬件能力与真实边界

| SoC | 加速引擎 | 已查到的特殊硬件能力 | DPI 说明 |
|---|---|---|---|
| AN7581 | 8 核 RISC-V NPU + **2 个 PPE** | IPv4/IPv6、二层桥、PPPoE 流卸载；NPU 管理 PPE/WDMA；EIP93 硬件加密 | 本次核对的 DTS、驱动与 LuCI 文档中，**未见同类独立硬件 DPI 引擎的公开说明** |
| AN7583 | RISC-V NPU + **1 个 PPE** | 双栈/桥接/PPPoE 数据面；EIP93 硬件加密 | 同样未见独立硬件 DPI 公开资料；NPU 核数没有找到独立厂商资料，未套用 AN7581 的 8 核描述 |
| RTL9617C | **双核 800 MHz Taroko MIPS PE0/PE1** + L2/L3 FE/TE | 首包七层 DPI、8-VoQ、POL1/POL2、WRED、硬件 TBF；PE 可承担 IPSec/SRv6/FQ-CoDel/IPTV/L3QM；无线 WFO；片上密码引擎 | 有 `kmod-rtl9617c-dpi` 与硬件 QoS/DPI 软件栈；DPI 可关闭并使用纯硬件流控 |
| ZX279132 | 公开资料为 **8 核 NPU**，驱动中数据面称 PPU | 双栈、NAT66、二层桥、隧道与 Wi-Fi WOE；2028 桶 PLCR、8 队列 DWRR；BTTL SEC 加密 | ZWRT 说明包含 1000 槽 PPU 纯 SRAM 硬件 DPI 与应用识别/限速 |
| ZX279133 | 公开资料为 **8 核 NPU**，驱动中数据面称 PPU | 同系列 NPU 转发、隧道、WOE、硬件 SQM 与 BTTL SEC | ZWRT 明确列出硬件 DPI、应用识别、2028 桶 PLCR 与客户端行为统计 |

**NSS 是 Qualcomm 的加速架构。这五款 SoC 都不是高通平台，因此不应标注 NSS。** Airoha 的对应术语是 NPU/PPE；Realtek 是 PE/FE/TE；ZTE 是 NPU/PPU。

### Airoha 直接证据

- 当前源码 `package/luci-app-airoha-npu/htdocs/luci-static/resources/view/airoha_npu/status.js`：NPU 描述为 `8x RISC-V via PCIe RAM`，负责 PPE 初始化、WDMA rings、flow stats。
- 当前源码 `target/linux/airoha/patches-6.18/155-v7.2-net-airoha-Rename-get_src_port_id-callback-in-get_sp.patch`：SoC 数据明确为 EN7581 `.num_ppe = 2`、AN7583 `.num_ppe = 1`。
- 当前源码 `an7581.dtsi` / `an7583.dtsi`：都有 NPU 节点、`inside-secure,safexcel-eip93ies` 加密节点，以及 GPON/XG-PON/EPON 寄存器区域。
- Linux 上游 NPU 驱动：<https://github.com/torvalds/linux/blob/master/drivers/net/ethernet/airoha/airoha_npu.c>
- NPU/PPE LuCI 文档：<https://github.com/rchen14b/luci-app-airoha-npu>
- “未见 DPI”是本次公开代码/资料的检索结论，**不是对芯片绝对不具备该功能的证明**，故海报采用“未见公开资料”，而不是“确定没有”。

### Realtek 直接证据

- 主目标说明与机型表：<https://github.com/crysister/rtl9617c-immortalwrt/blob/HEAD/target/linux/rtl9617c/README.md>
- 完整硬件栈说明：<https://github.com/crysister/rtl9617c-packages>。其中明确列出双核 800 MHz Taroko PE、FE/TE、首包七层 DPI、WFO、POL1/POL2 与密码引擎。
- 当前 DTS 的 CPU compatible 为 **Cortex-A55**。上述目标 README 首段仍有“Cortex-A53”的旧文案，海报以四个 CPU 节点的实际 DTS compatible 为准。

### ZTE 直接证据

- ZWRT 硬件能力与机型状态：<https://github.com/fxfall/ZWRT#readme>
- `sqm-npu-policy` 描述：8 队列 DWRR、外部 OAF 规则、2028 桶 PLCR：
  <https://github.com/fxfall/ZWRT/blob/HEAD/package/zte/sqm-npu-policy/Makefile>
- NPU 数据面补丁：
  <https://github.com/fxfall/ZWRT/blob/HEAD/target/linux/zte/patches-7.3/330-net-zx279133-npu-datapath.patch>
- ZX279132 的 8 核 NPU 公开拆机资料示例：<https://new.qq.com/rain/a/20230801A08XDS00>。NPU 在这里是网络数据包加速引擎，不是 AI 跑分意义上的神经网络单元。

## 3. 各机型 2.5G / Wi-Fi 标签依据

### AN7581

| 机型 | 有线标签 | 无线标签 | 依据摘要 |
|---|---|---|---|
| FiberHome HG5382A | 2.5G | 无 Wi-Fi | DTS：GPY211、`2500base-x`；无无线节点 |
| FiberHome HG5585F | 2.5G | Wi-Fi 6 | CT/CU DTS：2.5G PHY；MT7916D 双 PCIe HIF；CT/CU 合并 |
| Gemtek XG2010G | 2.5G + 10G×2 | 无 Wi-Fi | DTS：EN8811H 2.5G、两个 RTL8261N 10G 口；相关 PCIe SerDes 用于有线 |
| H3C HM2004-DU | 2.5G | Wi-Fi 6 | DTS：EN8811H `2500base-x`、MT7916D 双频节点 |
| Nokia XG-040G-MD | 2.5G | 无 Wi-Fi | 共用 DTSI：EN8811H `2500base-x`；无无线节点 |
| Nokia XG-040G-TF | 2.5G | 无 Wi-Fi | XG-040G 共用硬件 DTSI；无无线节点 |
| Unionman UNG00A | 2.5G | 无 Wi-Fi | DTS：EN8811H `2500base-x`；无无线节点 |
| ZNXT ZN504XG-D | 2.5G | 无 Wi-Fi | 共用 DTSI：EN8811H `2500base-x`；无无线节点 |
| ZNXT ZN515XG-D | 2.5G | Wi-Fi 6 | 同一 2.5G DTSI，另有 MT7916D 双 PCIe 无线节点 |

### AN7583

- Nokia XG-040G-MF：**2.5G / 无 Wi-Fi**。`an7583-nokia_xg-040g-mf-common.dtsi` 明确列出 EN8811H 2.5G PHY 与 `2500base-x`，未列无线节点；原厂/UBI 变体合并。

### RTL9617C

| 合并机型 | 海报标签 | 必须保留的版本边界 |
|---|---|---|
| Tianyi TYFZA1 | 2.5G* / Wi-Fi 6 | 2.5G 版为 1×2.5G+3×GE；4GE 版没有 2.5G 面板口。两者均有 RTL8852CE + RTL8192XBE 双频无线 |
| Youhua PT1500 | 2.5G / 无 Wi-Fi | H01/H10 都是 1×2.5G+3×GE，项目机型表无线列为空 |
| Youhua PT1570 | 2.5G* / Wi-Fi 6 | H10-CU 为 2.5G；R10 为 4×GE。两者 DTS 均有双无线节点与 `realtek,wifi-wfo-radios = <2>` |

### ZX279132

- ZTE G7615：**2.5G / Wi-Fi 6†**。DTS 列出 RTL8221B 2.5G；ZWRT 支持表列出 MT7916。当前项目仍标为测试，且该板 DTS 因冷启动避让暂禁 PCIe/WOE，所以无线标签仅表示板载硬件。

### ZX279133

| 机型 | 2.5G | 无线硬件 |
|---|---|---|
| CMDC HX5-9saLite | 有 | 无 Wi-Fi |
| Skyworth SK-D849N CU | 有 | MT7916 Wi-Fi 6†；DTS 注释仍称无线暂未支持 |
| Skyworth SK-D840N | 有 | 无 Wi-Fi |
| STAR SG350H | 有 | 无 Wi-Fi |
| ZTE F7005MV3 / F7005TV3 | 有 | 无 Wi-Fi |
| ZTE F7015TV3 / F7015UV3b | 有 | 无 Wi-Fi |
| ZTE F7615UV3b | 有 | MT7916 Wi-Fi 6 |
| ZTE F7615MV30 | 有 | MT7916AN + MT7976DN，AX3000 Wi-Fi 6 |
| ZTE G7615AV5 / G7615V2 | 有 | MT7916 Wi-Fi 6 |
| ZTE G7715V5 | 有 | QCN9224 Wi-Fi 7†；当前项目为测试/实机验证中 |

F7615MV30 独立项目硬件与验证状态：<https://github.com/rodso/f7615mv30-openwrt#readme>。该项目明确提示其 PON/OMCI/硬件加速尚未完整业务验收，不能用“有 DTS”替代功能验收。

## 4. CoreMark 显示口径

按需求方最新更正，海报展示：**AN7581 四核约 15000、RTL9617C 四核约 14000、ZX279133 约 6000；AN7583 与 ZX279132 标为“未测”**。未测机型不套用同系列其他 SoC 的分数。这些数值由需求方提供，并非本次统一环境实测。

CoreMark 会受单/多线程、迭代次数、编译器与优化参数、CPU 频率、温控及系统负载影响，不能据此直接进行严谨横向性能排名。

## 5. 刷机提示

必须匹配具体机型、硬件版本、固件 profile 和分区布局；先备份 factory、PON/BOSA、Wi-Fi 校准、MAC/SN 等板级数据。DTS 文件存在不代表可以跨机型通刷。
