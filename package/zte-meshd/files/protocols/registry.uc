// SPDX-License-Identifier: GPL-2.0-only
'use strict';

import { access } from 'fs';

/*
 * Multi-Architecture & Multi-Vendor Mesh Protocol Registry (D-061..D-068, D4-001..D4-115)
 * - Active native engines: zwrt_hybrid (ZWRT / ZTE / TP-Link EasyMesh + Generic L2), zte_oem_1905, easymesh_std
 * - OpenWrt ecosystem bridges: openwrt_batman, openwrt_roam
 * - Extensible third-party vendor descriptors & plugin hook slots (Xiaomi / Huawei / ASUS reserved)
 */

const custom_vendor_plugins = {};

export default {
	register_vendor_plugin: function(oui_prefix, descriptor) {
		if (oui_prefix && type(descriptor) == 'object')
			custom_vendor_plugins[uc('' + oui_prefix)] = descriptor;
	},

	probe_all: function(ubus_conn) {
		const ubus_objs = (ubus_conn && ubus_conn.list()) || [];
		const has_usteer = ('usteer' in ubus_objs);
		const has_dawn = ('dawn' in ubus_objs);
		const has_batadv = access('/sys/module/batman_adv') || access('/usr/sbin/batctl');
		const fttr_st = ubus_conn ? ubus_conn.call('zte.fttr', 'status') : null;
		const has_fttr = (type(fttr_st) == 'object' && !!fttr_st.hw_ready);

		return {
			usteer_active: has_usteer,
			dawn_active: has_dawn,
			batman_installed: has_batadv,
			fttr_ready: has_fttr,
			architectures: [
				{
					id: 'zwrt_hybrid',
					name: 'ZWRT 全融合组网 (ZWRT + 中兴 + TP-Link 易展 + FTTR + 通用 L2)',
					support_level: 'native',
					available: true,
					summary: '默认推荐：一次按键开启 120s 跨品牌并发配对窗口，免进原厂后台直连 ZWRT、中兴与 TP-Link 易展子路由；其余品牌走通用 L2 识别纳管并预留协议插件接口'
				},
				{
					id: 'zte_oem_1905',
					name: '中兴原厂 Mesh 专有兼容 (IEEE 1905.1 + ZTE 00:19:C6)',
					support_level: 'native',
					available: true,
					summary: '洁净室原生实现 WSC M1/M2、0x8006 信道功率、MarketSign 8000、CurHop、0200fe MLO 及子路由指示灯/重启控制'
				},
				{
					id: 'easymesh_std',
					name: 'Wi-Fi Alliance 标准 EasyMesh R2 跨品牌互通 (2 步 / 8 步 WSC)',
					support_level: 'native',
					available: true,
					summary: '完整实现 WSC 2.0 M1~M8 嵌套 0x100E 多凭据下发、0x000A 免按键换密续约与 0x8014/0x8016 终端漫游及黑名单控制'
				},
				{
					id: 'openwrt_batman',
					name: 'OpenWrt B.A.T.M.A.N. Advanced (802.11s + bat0)',
					support_level: has_batadv ? 'native' : 'reserved',
					available: true,
					summary: has_batadv ?
						'已检测到 kmod-batman-adv，支持多品牌 OpenWrt 节点二层 bat0 分布式网格路由' :
						'架构接口已就绪（当前固件未安装 kmod-batman-adv，自动回退内置 802.11s + 有线防环引擎）'
				},
				{
					id: 'openwrt_roam',
					name: 'OpenWrt usteer / DAWN 漫游协同桥接',
					support_level: (has_usteer || has_dawn) ? 'native' : 'reserved',
					available: true,
					summary: (has_usteer || has_dawn) ?
						sprintf('已检测到 %s 运行中，自动移交 802.11k/v BTM 漫游裁决避免双重引导冲突', has_usteer ? 'usteer' : 'DAWN') :
						'漫游协同钩子已预留（安装 usteer 或 dawn 后自动接管跨品牌 OpenWrt AP 漫游调度）'
				}
			],
			vendor_matrix: [
				{ vendor: 'ZTE 中兴 (原厂固件 / ZWRT)', oui: '00:19:C6 / D4:76:EA', status: 'native', note: '原生全功能双向互通（WSC M1/M2、多 BSS、信道功率、重启、面板灯、MLO、FTTR）' },
				{ vendor: 'TP-Link 普联易展原厂固件 (TL-7DR6430 / XDR 等)', oui: '00:0A:EB / 9C:47:82 / A8:57:4E', status: 'native', note: '免进原厂后台：按“易展”键直连，完整 8 步 WSC M1~M8 + 加密 0x6A/0x4C/0x60 有线回程确认，支持改密自动续约、信道/黑名单与漫游引导' },
				{ vendor: '主线与闭源 SDK OpenWrt (mt76 / ath11k / ath12k / mtwifi)', oui: 'mac80211 / mtwifi HAL', status: 'native', note: '原生支持双频/三频 (5GL/5GH/6G)、Wi-Fi 7 MLD、802.11s/WDS/MWDS 回程与一键 WPS 切 IP 防砖入网' },
				{ vendor: '通用 L2 识别（小米 / 华为智联 / 华硕 AiMesh 等第三方原厂）', oui: '8C:BE:BE / 00:E0:FC / 04:D4:C4', status: ('8C:BE:BE' in custom_vendor_plugins || '00:E0:FC' in custom_vendor_plugins || '04:D4:C4' in custom_vendor_plugins) ? 'plugin' : 'reserved', note: '通用 L2 识别（LLDP / ARP / FDB / OUI 识别与同 SSID 802.11r 有线 AP 硬件 NPU 漫游快转），第三方私有 Mesh 协议扩展接口已预留' }
			]
		};
	},

	transport_proto_for_arch: function(arch_mode) {
		if (arch_mode == 'zte_oem_1905')
			return 'zte_oem_1905';
		if (arch_mode == 'easymesh_std')
			return 'easymesh_std';
		return 'zwrt_hybrid';
	}
};
