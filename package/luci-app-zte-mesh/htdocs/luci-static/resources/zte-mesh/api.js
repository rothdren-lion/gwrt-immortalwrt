'use strict';
'require baseclass';
'require rpc';
'require uci';

var SVG_NS = 'http://www.w3.org/2000/svg';
var XLINK_NS = 'http://www.w3.org/1999/xlink';
var CSS_ID = 'zmesh-css-v4';
var ouiPromise = null;

/* 机型图片：使用主题自带的 /luci-static/gwrt/img/routers/（不再依赖 wifiroam 资源）。
 * 数据与 gwrt-theme-V3/.../resources/router-models.js 保持一致。 */
var ROUTER_ART_BASE = '/luci-static/gwrt/img/routers/';
var ROUTER_ART_MODELS = {"ASUS RT AC66U":"华硕_RTAC66U.png","Buffalo WHR-G300N":"巴法络_WHR-G300N.png","D-Link DIR-842":"DLink_DIR-842.png","D-Link DIR-842 C1":"DLink_DIR-842.png","D-Link DIR-842 C2":"DLink_DIR-842.png","D-Link DIR-842 C3":"DLink_DIR-842.png","H3C Magic NX30 Pro (OpenWrt U-Boot layout)":"H3C_NX30Pro.png","HiWiFi HC5611":"极路由_HC5611.png","HiWiFi HC5661":"极路由_HC5661.png","HiWiFi HC5661A":"极路由_HC5661A.png","HiWiFi HC5761":"极路由_HC5761.png","HiWiFi HC5761A":"极路由_HC5761.png","HiWiFi HC5861":"极路由_HC5861.png","HiWiFi HC5861B":"极路由_HC5861B.png","JCG Q20":"JCG_Q20.png","JDCloud RE-CP-02":"京东云_AX1800鲁班悦享.png","JDCloud RE-CP-03":"京东云_AX6000百里.png","JDCloud RE-CS-02":"京东云_AX6600无线宝.png","JDCloud RE-CS-05":"京东云_AX6000百里.png","JDCloud RE-SS-01":"京东云_AX1800Pro.png","Linksys E5600":"领势_E5600.png","Linksys E7350":"Linksys_E7350.png","Linksys E8450":"领势_E8450.png","Linksys E8450 UBI":"领势_E8450.png","Linksys EA7500 v1":"领势_EA7500v1.png","Linksys EA7500 v3":"领势_EA7500v3.png","Linksys MR6350":"领势_MR6350.png","Linksys MR7350":"领势_MR7350.png","Linksys MX2000":"领势_MX2000.png","Linksys RE7000":"领势_RE7000.png","Linksys WRT1200AC":"领势_WRT1200AC.png","Linksys WRT1900AC v1":"领势_WRT1900ACv1.png","Linksys WRT1900AC v2":"领势_WRT1900ACv2.png","NETGEAR WNDR4300":"网件_WNDR4300.png","NETGEAR WNDR4300 v2":"网件_WNDR4300v2.png","NETGEAR WNDR4300SW":"网件_WNDR4300.png","NETGEAR WNDR4300TN":"网件_WNDR4300.png","NETGEAR r6120":"网件_r6120.png","Netcore N60":"磊科_N60.png","Netcore N60 Pro":"磊科_N60.png","Phicomm K2P":"斐讯_K2P.png","Phicomm K2T":"斐讯_K2T.png","Qihoo 360T7":"360_T7U联通版.png","Qihoo 360T7 (UBI)":"360_T7U联通版.png","Qihoo 360V6":"360_V6.png","Redmi AX5":"Redmi_AX5.png","Redmi AX5 JDCloud":"Redmi_AX5.png","Redmi AX6":"Redmi_AX6.png","Ruijie RG-EW1200G PRO v1.1":"锐捷_RG-EW1200GPROv1.1.png","Ruijie RG-EW1300G v1":"锐捷_RG-EW1300Gv1.png","Ruijie RG-X60":"锐捷_RG-X60.png","Ruijie RG-X60 Pro":"锐捷_RG-X60Pro.png","Super Gateway S20P":"储流箱_S20P.png","TP-Link TL-XDR6088":"TPLINK_XDR6088易展Turbo.png","Wavlink WL-WN575A3":"Wavlink_WL-WN575A3.png","Xiaomi AX1800":"小米_AX1800.png","Xiaomi AX3600 (OpenWrt expand layout)":"小米_AX3600.png","Xiaomi AX6000":"小米_AX6000.png","Xiaomi AX9000 (OpenWrt expand layout)":"小米_AX9000.png","Xiaomi BE6500":"小米_BE6500.png","Xiaomi BE7000":"小米_BE7000.png","Xiaomi BE7000 Pro":"小米_BE7000.png","Xiaomi Mi Router 4A Gigabit Edition":"小米_4A千兆版.png","Xiaomi Mi Router 4A Gigabit Edition v2":"小米_4A千兆版.png","Xiaomi Mi Router AX3000T (OpenWrt U-Boot layout)":"小米_AX3000T.png","Xiaomi Mi Router AX3000T (stock layout)":"小米_AX3000T.png","Xiaomi Redmi Router AX6000 (OpenWrt U-Boot layout)":"Redmi_AX6000.png","Xiaomi Redmi Router AX6000 (stock layout)":"Redmi_AX6000.png","Xiaomi Redmi Router AX6S":"Redmi_AX6S.png","JDCloud RE-CS-02 GWRT2":"京东云_AX6600无线宝.png","jdcloud,re-cs-02-gwrt2":"京东云_AX6600无线宝.png","jdcloud,re-cs-02":"京东云_AX6600无线宝.png","CS-02":"京东云_AX6600无线宝.png","CS-02-GWRT2":"京东云_AX6600无线宝.png","jdc-ax6600 cs-02":"京东云_AX6600无线宝.png","jdcloud,re-ss-01":"京东云_AX1800Pro.png","jdcloud,re-cp-02":"京东云_AX1800鲁班悦享.png","jdcloud,re-cp-03":"京东云_AX6000百里.png","jdcloud,re-cs-05":"京东云_AX6000百里.png","jdcloud,re-cs-06":"京东云_RE-CS-06.png","JDCloud RE-CS-06":"京东云_RE-CS-06.png","qihoo,360t7":"360_T7U联通版.png","qihoo,360t7-ubi":"360_T7U联通版.png","h3c,magic-nx30-pro":"H3C_NX30Pro.png","xiaomi,mi-router-ax3000t":"小米_AX3000T.png","xiaomi,mi-router-ax3000t-ubootmod":"小米_AX3000T.png","Xiaomi Mi Router 4A 100M Edition":"小米_4A千兆版.png","Xiaomi Mi Router 4A 100M International Edition":"小米_4A千兆版.png","Xiaomi Mi Router 4A 100M International Edition V2":"小米_4A千兆版.png","Xiaomi Redmi AX5400":"Redmi_AX5.png","ipTIME AX3000M":"小米_AX3000.png","ipTIME AX3000SM":"小米_AX3000.png","Phicomm K3":"斐讯_K3.png","斐讯 K3":"斐讯_K3.png","Huawei Q6":"华为_凌霄Q6网线版.png","Huawei Q6 Mesh":"华为_凌霄Q6网线版.png","华为凌霄Q6网线版":"华为_凌霄Q6网线版.png","Huawei AX3":"华为_AX3.png","华为 AX3":"华为_AX3.png","Oray X4":"蒲公英_X4.png","蒲公英 X4":"蒲公英_X4.png","HONOR Router 4":"荣耀_路由4.png","荣耀路由4":"荣耀_路由4.png"};
var ROUTER_ART_TOKENS = [["ruijie","rg-ew1200gprov1","锐捷_RG-EW1200GPROv1.1.png"],["ruijie","rg-ew1300gv1","锐捷_RG-EW1300Gv1.png"],["asus","rt-ax86upro","华硕_RT-AX86UPro.png"],["linksys","wrt1900acv1","领势_WRT1900ACv1.png"],["linksys","wrt1900acv2","领势_WRT1900ACv2.png"],["wavlink","wl-wn575a3","Wavlink_WL-WN575A3.png"],["zte","ax5400pro+","中兴_AX5400Pro+.png"],["mercury","mac1200rv2","水星_MAC1200Rv2.0.png"],["netgear","wndr4300v2","网件_WNDR4300v2.png"],["jdcloud","ax1800pro","京东云_AX1800Pro.png"],["asus","gt-ax6000","华硕_GT-AX6000.png"],["xiaomi","be6500pro","小米_BE6500Pro.png"],["buffalo","whr-g300n","巴法络_WHR-G300N.png"],["ruijie","rg-x60pro","锐捷_RG-X60Pro.png"],["linksys","wrt1200ac","领势_WRT1200AC.png"],["mikrotik","l009uigs","MikroTik_L009UiGS.png"],["jdcloud","re-cs-06","京东云_RE-CS-06.png"],["asus","rt-ac51u","华硕_RT-AC51U.png"],["asus","rt-ac68u","华硕_RT-AC68U.png"],["asus","rt-ax88u","华硕_RT-AX88U.png"],["asus","rt-be88u","华硕_RT-BE88U.png"],["netgear","wndr4300","网件_WNDR4300.png"],["linksys","ea7500v1","领势_EA7500v1.png"],["linksys","ea7500v3","领势_EA7500v3.png"],["d-link","dir-842","DLink_DIR-842.png"],["dlink","dir-842","DLink_DIR-842.png"],["h3c","nx30pro","H3C_NX30Pro.png"],["tp-link","wdr5620","TPLINK_WDR5620千兆版.png"],["tplink","wdr5620","TPLINK_WDR5620千兆版.png"],["tp-link","xdr3010","TPLINK_XDR3010易展版.png"],["tplink","xdr3010","TPLINK_XDR3010易展版.png"],["tp-link","xdr5430","TPLINK_XDR5430易展版.png"],["tplink","xdr5430","TPLINK_XDR5430易展版.png"],["tp-link","xdr5480","TPLINK_XDR5480易展Turbo.png"],["tplink","xdr5480","TPLINK_XDR5480易展Turbo.png"],["tp-link","xdr6088","TPLINK_XDR6088易展Turbo.png"],["tplink","xdr6088","TPLINK_XDR6088易展Turbo.png"],["asus","rtac66u","华硕_RTAC66U.png"],["xiaomi","ax3000t","小米_AX3000T.png"],["hiwifi","hc5661a","极路由_HC5661A.png"],["hiwifi","hc5861b","极路由_HC5861B.png"],["gl.inet","be3600","GLiNet_BE3600.png"],["glinet","be3600","GLiNet_BE3600.png"],["linksys","mx4200","Linksys_MX4200.png"],["redmi","ax3000","Redmi_AX3000.png"],["redmi","ax6000","Redmi_AX6000.png"],["zte","ax3000","中兴_AX3000巡天版.png"],["zte","be5100","中兴_巡天BE5100.png"],["jdcloud","ax1800","京东云_AX1800鲁班悦享.png"],["jdcloud","ax3000","京东云_AX3000后裔.png"],["jdcloud","ax6000","京东云_AX6000百里.png"],["jdcloud","ax6600","京东云_AX6600无线宝.png"],["huawei","ax2pro","华为_AX2Pro.png"],["huawei","ax3pro","华为_AX3Pro.png"],["huawei","be3pro","华为_BE3Pro.png"],["asus","ax5400","华硕_TUF_AX5400.png"],["xiaomi","ax1800","小米_AX1800.png"],["xiaomi","ax3000","小米_AX3000.png"],["xiaomi","ax3600","小米_AX3600.png"],["xiaomi","ax6000","小米_AX6000.png"],["xiaomi","ax9000","小米_AX9000.png"],["xiaomi","be6500","小米_BE6500.png"],["xiaomi","be7000","小米_BE7000.png"],["hiwifi","hc5611","极路由_HC5611.png"],["hiwifi","hc5661","极路由_HC5661.png"],["hiwifi","hc5761","极路由_HC5761.png"],["hiwifi","hc5861","极路由_HC5861.png"],["mercury","ax3000","水星_奇峰AX3000.png"],["netgear","r7000p","网件_R7000P.png"],["tenda","ax3000","腾达_云霄AX3000.png"],["ruijie","rg-x60","锐捷_RG-X60.png"],["ruijie","x32pro","锐捷_星耀X32PRO.png"],["linksys","mr6350","领势_MR6350.png"],["linksys","mr7350","领势_MR7350.png"],["linksys","mx2000","领势_MX2000.png"],["linksys","re7000","领势_RE7000.png"],["linksys","e7350","Linksys_E7350.png"],["asus","rtn12","华硕_RTN12.png"],["netgear","r7000","网件_R7000.png"],["netgear","r7800","网件_R7800.png"],["netgear","rax50","网件_RAX50.png"],["netgear","xr500","网件_XR500.png"],["netgear","r6120","网件_r6120.png"],["honor","x4pro","荣耀_X4Pro.png"],["oray","x5pro","蒲公英_X5Pro.png"],["linksys","e5600","领势_E5600.png"],["linksys","e8450","领势_E8450.png"],["h3c","nx54","H3C_NX54.png"],["redmi","ax6s","Redmi_AX6S.png"],["super","s20p","储流箱_S20P.png"],["mercury","x18g","水星_X18G.png"],["tenda","ac11","腾达_AC11.png"],["tenda","ax12","腾达_AX12.png"],["ruijie","x30e","锐捷_雪豹X30E.png"],["huawei","ax3","华为_AX3.png"],["huawei","q6网线版","华为_凌霄Q6网线版.png"],["huawei","凌霄q6","华为_凌霄Q6网线版.png"],["phicomm","k3","斐讯_K3.png"],["oray","x4","蒲公英_X4.png"],["honor","router4","荣耀_路由4.png"],["honor","路由4","荣耀_路由4.png"]];
var ROUTER_ART_BRANDS = {jdcloud:['jdcloud','jdc','京东云','无线宝'],xiaomi:['xiaomi','小米'],redmi:['redmi','红米'],
  huawei:['huawei','华为'],honor:['honor','荣耀'],asus:['asus','华硕'],netgear:['netgear','网件'],
  hiwifi:['hiwifi','极路由'],ruijie:['ruijie','锐捷'],tenda:['tenda','腾达'],zte:['zte','中兴'],
  'tp-link':['tplink','普联'],tplink:['tplink','普联'],mercury:['mercury','水星'],phicomm:['phicomm','斐讯'],oray:['oray','蒲公英']};
function routerArtNormalize(value) {
	return String(value || '').toLowerCase().replace(/（/g,'(').replace(/）/g,')')
		.replace(/\((?:openwrt|stock|ubi)[^)]*\)/g,'').replace(/[^a-z0-9+\u3400-\u9fff]/g,'');
}
var ROUTER_ART_EXACT = {};
Object.keys(ROUTER_ART_MODELS).forEach(function(key) {
	ROUTER_ART_EXACT[routerArtNormalize(key)] = ROUTER_ART_MODELS[key];
});
function resolveRouterArtUrl(n) {
	if (!n || typeof n !== 'object')
		return '';
	var values = [
		n.board_name, n.model, n.oem_name, n.vendor,
		(n.vendor && n.model) ? (n.vendor + ' ' + n.model) : '',
		(n.oem_name && n.model) ? (n.oem_name + ' ' + n.model) : '',
		n.board && n.board.board_name, n.board && n.board.model,
		n.hostname, n.name, n.alias
	];
	for (var i = 0; i < values.length; i++) {
		var text = routerArtNormalize(values[i]);
		if (!text)
			continue;
		if (ROUTER_ART_EXACT[text])
			return ROUTER_ART_BASE + encodeURIComponent(ROUTER_ART_EXACT[text]);
		for (var j = 0; j < ROUTER_ART_TOKENS.length; j++) {
			var entry = ROUTER_ART_TOKENS[j];
			var brand = ROUTER_ART_BRANDS[entry[0]] || [ routerArtNormalize(entry[0]) ];
			var model = routerArtNormalize(entry[1]);
			if (!brand.some(function(b) { return text.indexOf(b) >= 0; }))
				continue;
			var at = text.indexOf(model);
			if (at >= 0 && (at + model.length === text.length ||
				/^(?:openwrt|stock|uboot|ubi|layout|gwrt|v[0-9])/.test(text.slice(at + model.length))))
				return ROUTER_ART_BASE + encodeURIComponent(entry[2]);
		}
	}
	return '';
}

var FALLBACK_ROUTER_SVG = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(
	'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#2563eb" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round">' +
	'<rect x="2.5" y="13" width="19" height="7" rx="2"/>' +
	'<path d="M6.5 16.5h.01M10 16.5h.01M14.5 16.5h3.5M6.5 13V7.5M17.5 13V7.5"/>' +
	'<path d="M9.5 6.8a4 4 0 0 1 5 0M7.5 4.5a7 7 0 0 1 9 0"/></svg>'
);
var FALLBACK_ZTE_SVG = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(
	'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">' +
	'<path fill="#0066cc" d="M1.4 7.6h6.8v1.7L3.6 15h4.7v1.7H1.3v-1.7L5.9 9.3H1.4V7.6zm7.7 0h7v1.7h-2.6v7.4h-1.8V9.3H9.1V7.6zm8 0h5.6v1.7h-3.8v1.9h3.4v1.6h-3.4v2.2h3.9v1.7h-5.7V7.6z"/></svg>'
);
var FALLBACK_CLIENT_SVG = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(
	'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#64748b" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round">' +
	'<rect x="1.5" y="4" width="14" height="11" rx="1.5"/>' +
	'<path d="M8.5 15v4m-4 0h8M2 12h13"/>' +
	'<rect x="18" y="3" width="4.5" height="17" rx="1"/>' +
	'<path d="M19.7 6h1.1m-1.1 3h1.1m-.55 7.5h.01"/></svg>'
);

function ouiIconUrl(file) {
	return L.resource('oui', file);
}

function meshIconUrl(file) {
	return L.resource('zte-mesh', file);
}

function ensureOUI() {
	if (typeof window === 'undefined' || typeof document === 'undefined')
		return Promise.resolve(null);
	if (window.luciOUI && (typeof window.luciOUI.resolve === 'function' || typeof window.luciOUI.decorate === 'function'))
		return Promise.resolve(window.luciOUI);
	if (!ouiPromise) {
		ouiPromise = Promise.all([
			L.resolveDefault(uci.load('oui'), null),
			new Promise(function(resolve) {
				if (window.luciOUI) {
					resolve(window.luciOUI);
					return;
				}
				var script = document.createElement('script');
				script.src = L.resource('oui', 'oui.js') + '?v=11';
				script.onload = function() { resolve(window.luciOUI || null); };
				script.onerror = function() { resolve(null); };
				document.head.appendChild(script);
			})
		]).then(function(res) {
			var oui = res[1];
			if (oui && typeof oui.setDevices === 'function') {
				try {
					oui.setDevices(uci.sections('oui', 'device'));
				} catch (e) {}
			}
			return oui;
		});
	}
	return ouiPromise;
}

function setSvgImageHref(imgEl, src, fallbackSrc) {
	if (!imgEl || !src)
		return;
	if (fallbackSrc) {
		imgEl._zmeshFallback = fallbackSrc;
		if (!imgEl._zmeshErrBound) {
			imgEl._zmeshErrBound = true;
			imgEl.addEventListener('error', function() {
				var fb = imgEl._zmeshFallback;
				if (!fb || imgEl.getAttribute('href') === fb)
					return;
				imgEl.setAttribute('href', fb);
				try {
					imgEl.setAttributeNS(XLINK_NS, 'xlink:href', fb);
				} catch (e) {}
			});
		}
	}
	imgEl.setAttribute('href', src);
	try {
		imgEl.setAttributeNS(XLINK_NS, 'xlink:href', src);
	} catch (e) {}
}

function normalizeResolvedSvgSrc(src) {
	if (!src || typeof src !== 'string')
		return '';
	if (/\/zte\.svg(?:$|\?)/.test(src))
		return meshIconUrl('zte.svg');
	if (/\/router\.svg(?:$|\?)/.test(src))
		return meshIconUrl('router.svg');
	return src;
}

function resolveRouterInitialIcon(n, isZteNode) {
	var icon;
	if (isZteNode) {
		icon = { src: meshIconUrl('zte.svg'), fallback: FALLBACK_ZTE_SVG };
	} else {
		var hay = String((n.proto || '') + ' ' + (n.vendor || '') + ' ' + (n.oem_name || '') + ' ' + (n.model || '')).toLowerCase();
		var vendorMap = [
			[ /tp-?link|tplink|tl-|archer|deco/, 'tplink.svg' ],
			[ /xiaomi|miwifi|redmi/, 'xiaomi.svg' ],
			[ /huawei/, 'huawei.svg' ],
			[ /honor/, 'honor.svg' ],
			[ /asus|zenwifi/, 'asus.svg' ],
			[ /netgear/, 'netgear.svg' ],
			[ /linksys/, 'linksys.svg' ],
			[ /ubiquiti|unifi/, 'ubiquiti.svg' ],
			[ /nokia/, 'nokia.svg' ]
		];
		icon = { src: meshIconUrl('router.svg'), fallback: FALLBACK_ROUTER_SVG };
		for (var i = 0; i < vendorMap.length; i++) {
			if (vendorMap[i][0].test(hay)) {
				icon = { src: ouiIconUrl(vendorMap[i][1]), fallback: FALLBACK_ROUTER_SVG };
				break;
			}
		}
	}
	var art = resolveRouterArtUrl(n);
	if (art)
		return { src: art, fallback: icon.fallback || FALLBACK_ROUTER_SVG, product: true };
	return icon;
}

function resolveSvgViaOUI(oui, entry) {
	if (!oui || !entry || !entry.mac)
		return;
	var isRouter = !!(entry.opts && entry.opts.isRouter);
	var fallback = entry.fallback || (isRouter ? FALLBACK_ROUTER_SVG : FALLBACK_CLIENT_SVG);

	if (typeof oui.resolve === 'function') {
		oui.resolve(entry.mac, entry.opts).then(function(res) {
			if (!res || !res.src)
				return;
			var src = normalizeResolvedSvgSrc(res.src);
			if (isRouter && !res.override && (/\/(?:router|computer)\.svg(?:$|\?)/.test(src)))
				return;
			setSvgImageHref(entry.el, src, fallback);
		});
		return;
	}

	if (typeof oui.decorate !== 'function' || typeof document === 'undefined')
		return;

	var probe = document.createElement('div');
	try {
		oui.decorate(probe, entry.mac, false);
	} catch (e) {
		return;
	}
	var pImg = probe.querySelector('img');
	if (!pImg)
		return;

	function applySrc() {
		var raw = pImg.getAttribute('src') || pImg.src || '';
		if (!raw)
			return false;
		var isGeneric = /\/computer\.svg(?:$|\?)/.test(raw);
		if (isRouter && isGeneric)
			return false;
		var src = normalizeResolvedSvgSrc(raw);
		setSvgImageHref(entry.el, src, fallback);
		return !isGeneric;
	}

	if (applySrc())
		return;

	if (typeof MutationObserver === 'function') {
		var obs = new MutationObserver(function() {
			if (applySrc()) {
				obs.disconnect();
				clearTimeout(timer);
			}
		});
		obs.observe(pImg, { attributes: true, attributeFilter: [ 'src' ] });
		var timer = setTimeout(function() {
			obs.disconnect();
		}, 5000);
	}
}

function decorateOUI(el, mac, opts) {
	if (!el)
		return;
	ensureOUI().then(function(oui) {
		if (oui && typeof oui.decorate === 'function')
			oui.decorate(el, mac, opts || false);
	});
}

var callGetDashboard = rpc.declare({
	object: 'luci.zte_mesh',
	method: 'get_dashboard',
	expect: { '': {} }
});

var callGetConfig = rpc.declare({
	object: 'luci.zte_mesh',
	method: 'get_config',
	expect: { '': {} }
});

var callGetDiag = rpc.declare({
	object: 'luci.zte_mesh',
	method: 'get_diag',
	expect: { '': {} }
});

var callSaveQuick = rpc.declare({
	object: 'luci.zte_mesh',
	method: 'save_quick',
	params: [ 'payload' ],
	expect: { '': {} }
});

var callSaveNodeOverride = rpc.declare({
	object: 'luci.zte_mesh',
	method: 'save_node_override',
	params: [ 'payload' ],
	expect: { '': {} }
});

var callSaveAdvanced = rpc.declare({
	object: 'luci.zte_mesh',
	method: 'save_advanced',
	params: [ 'payload' ],
	expect: { '': {} }
});

var callMeshAction = rpc.declare({
	object: 'luci.zte_mesh',
	method: 'mesh_action',
	params: [ 'payload' ],
	expect: { '': {} }
});

function ensureCss() {
	if (typeof document === 'undefined' || document.getElementById(CSS_ID))
		return;
	var link = document.createElement('link');
	link.id = CSS_ID;
	link.rel = 'stylesheet';
	link.href = L.resource('zte-mesh/zte-mesh.css') + '?v=2.2.0-r3';
	document.head.appendChild(link);
}

function svgEl(tag, attrs, children) {
	var el = document.createElementNS(SVG_NS, tag);
	Object.keys(attrs || {}).forEach(function(k) {
		if (attrs[k] !== null && attrs[k] !== undefined)
			el.setAttribute(k, String(attrs[k]));
	});
	(children || []).forEach(function(c) {
		if (typeof c === 'string')
			el.appendChild(document.createTextNode(c));
		else if (c)
			el.appendChild(c);
	});
	return el;
}

function pill(tone, text) {
	return E('span', { 'class': 'zmesh-pill zmesh-pill-' + tone }, text);
}

function formatHostUrl(ip, path) {
	var s = String(ip || '').trim();
	if (!s || s === '0.0.0.0' || s === '::' || s === 'DHCP' || s.indexOf('L2-') === 0)
		return '';
	var proto = (typeof window !== 'undefined' && window.location && window.location.protocol === 'https:') ? 'https://' : 'http://';
	var suffix = path || '/cgi-bin/luci/admin/network/zte-mesh';
	if (/^(?:[0-9]{1,3}\.){3}[0-9]{1,3}$/.test(s)) {
		var parts = s.split('.');
		for (var i = 0; i < 4; i++) {
			if (Number(parts[i]) > 255)
				return '';
		}
		return proto + s + suffix;
	}
	if (/^[0-9a-fA-F:]+$/.test(s) && s.indexOf(':') >= 0)
		return proto + '[' + s + ']' + suffix;
	return '';
}

function formatControllerUrl(ip) {
	return formatHostUrl(ip, '/cgi-bin/luci/admin/network/zte-mesh');
}

function roleLabel(role) {
	if (role === 'master')
		return '纯有线主控 AC (Master)';
	if (role === 'controller' || role === 'main')
		return '主控路由 (Main)';
	if (role === 'agent' || role === 'slave')
		return '子路由 (Agent)';
	if (role === 'unconfigured')
		return '待配对新机';
	return role || 'Controller';
}

function archLabel(arch) {
	var map = {
		'zwrt_hybrid': 'ZWRT 全融合 (ZWRT+中兴+易展+FTTR+通用L2)',
		'zte_oem_1905': 'ZTE 原厂 1905 专有兼容',
		'easymesh_std': 'EasyMesh R2 跨品牌标准',
		'openwrt_batman': 'OpenWrt 802.11s + batman-adv',
		'openwrt_roam': 'OpenWrt usteer / DAWN 协同'
	};
	return map[arch] || 'ZWRT 全融合';
}

function isOemStockProto(proto) {
	return (proto === 'zte-1905' || proto === 'tplink-easymesh' ||
		proto === 'ext-ap' || proto === 'easymesh');
}

function protoTag(node) {
	if (node.is_fttr_onu || node.proto === 'fttr-omci')
		return 'FTTR-OMCI';
	if (node.proto === 'tplink-easymesh')
		return 'TP-Link 易展直连';
	if (node.proto === 'ext-ap')
		return '通用 L2 (接口已预留)';
	if (node.proto === 'zte-1905')
		return 'ZTE-1905 原厂';
	if (node.proto === 'easymesh')
		return 'EasyMesh R2';
	return 'ZWRT · ' + String(node.driver || 'mt76').toUpperCase();
}

function backhaulLabel(bh) {
	if (bh === 'fttr')
		return 'FTTR 光回程';
	if (bh === 'wired')
		return '有线回程';
	if (bh === 'mwds')
		return 'MWDS 无线回程';
	if (bh === 'wds')
		return '4-Addr WDS 回程';
	return '802.11s 无线回程';
}

function backhaulStyle(node, online) {
	var bh = node.backhaul_type;
	if (online === false || node.blocked) {
		return {
			color: 'var(--zmesh-err)',
			dash: '4,4',
			label: node.blocked ? '光路已隔离' : '节点离线'
		};
	}
	if (node.need_re_pair) {
		return {
			color: 'var(--zmesh-warn)',
			dash: '5,3',
			label: '待重同步新密码'
		};
	}
	if (bh === 'fttr') {
		var weak = (node.optical_health && node.optical_health.level === 'warn') ||
			   (node.onu_rx_dbm !== null && node.onu_rx_dbm !== undefined && Number(node.onu_rx_dbm) < -25.0);
		return {
			color: weak ? 'var(--zmesh-warn)' : 'var(--zmesh-cyan)',
			dash: null,
			label: weak ? 'FTTR 弱光预警' : 'FTTR 光回程'
		};
	}
	if (bh === 'wired') {
		return {
			color: 'var(--zmesh-ok)',
			dash: null,
			label: '有线回程'
		};
	}
	return {
		color: 'var(--zmesh-purple)',
		dash: '6,4',
		label: backhaulLabel(bh)
	};
}

function formatSpeedShort(mbps) {
	var v = Number(mbps || 0);
	if (!isFinite(v) || v <= 0)
		return '';
	if (v >= 9500) return '10G';
	if (v >= 4500) return '5G';
	if (v >= 2300) return '2.5G';
	if (v >= 950 && v <= 1050) return '1G';
	return Math.round(v) + 'M';
}

function truncStr(str, maxChars) {
	var s = String(str || '');
	if (s.length <= maxChars)
		return s;
	return s.slice(0, Math.max(1, maxChars - 1)) + '…';
}

function approxTextPx(str, fontSize) {
	var s = String(str || '');
	var w = 0;
	for (var i = 0; i < s.length; i++)
		w += (s.charCodeAt(i) > 127) ? fontSize * 0.96 : fontSize * 0.58;
	return Math.ceil(w);
}

function truncPx(str, maxPx, fontSize) {
	var s = String(str || '');
	if (approxTextPx(s, fontSize) <= maxPx)
		return s;
	var ellPx = fontSize * 0.85;
	var w = 0;
	var out = '';
	for (var i = 0; i < s.length; i++) {
		var cw = (s.charCodeAt(i) > 127) ? fontSize * 0.96 : fontSize * 0.58;
		if (w + cw + ellPx > maxPx)
			break;
		w += cw;
		out += s.charAt(i);
	}
	return (out || s.slice(0, 1)) + '…';
}

function renderMeshTopologySvg(nodes, onSelectNode) {
	var list = Array.isArray(nodes) ? nodes : [];
	if (!list.length)
		return svgEl('svg', { 'class': 'zmesh-topo-svg', 'viewBox': '0 0 720 180', 'preserveAspectRatio': 'xMidYMid meet' });

	var NODE_W = 268, NODE_H = 100;
	var CLI_W = 214, CLI_H = 46;
	var ROUTER_GAP_X = 196;
	var CLI_GAP_X = 132;
	var ROW_GAP_ROUTER = 22;
	var ROW_GAP_CLI = 10;
	var PAD_X = 28, PAD_Y = 24;
	var MAX_VISIBLE_CLI = 6;

	var root = list.find(function(n) { return n.role === 'controller' || n.role === 'master'; }) || list[0];
	var byId = {};
	list.forEach(function(n) { byId[n.node_id] = n; });

	var childrenMap = {};
	list.forEach(function(n) { childrenMap[n.node_id] = []; });
	var attached = {};
	attached[root.node_id] = true;

	list.forEach(function(n) {
		if (n.node_id === root.node_id)
			return;
		var pid = n.parent_node_id;
		var p = (pid && byId[pid] && pid !== n.node_id) ? byId[pid] : root;
		childrenMap[p.node_id].push(n);
		attached[n.node_id] = true;
	});

	function buildTree(node, depth, seen) {
		seen[node.node_id] = true;
		var item = {
			kind: 'router',
			node: node,
			depth: depth,
			w: NODE_W,
			h: NODE_H,
			children: []
		};
		(childrenMap[node.node_id] || []).forEach(function(ch) {
			if (!seen[ch.node_id])
				item.children.push(buildTree(ch, depth + 1, seen));
		});
		var clis = Array.isArray(node.clients) ? node.clients : [];
		if (clis.length > 0 && (node.online !== false || node.node_id === root.node_id)) {
			var showList = (clis.length > MAX_VISIBLE_CLI) ? clis.slice(0, MAX_VISIBLE_CLI - 1) : clis;
			showList.forEach(function(c) {
				item.children.push({
					kind: 'client',
					client: c,
					parentNode: node,
					depth: depth + 1,
					w: CLI_W,
					h: CLI_H,
					children: []
				});
			});
			if (clis.length > MAX_VISIBLE_CLI) {
				item.children.push({
					kind: 'client_more',
					moreCount: clis.length - (MAX_VISIBLE_CLI - 1),
					totalCount: clis.length,
					parentNode: node,
					depth: depth + 1,
					w: CLI_W,
					h: 36,
					children: []
				});
			}
		}
		return item;
	}

	var treeRoot = buildTree(root, 0, {});

	function computeSubtreeH(item) {
		if (!item.children.length) {
			item.subH = item.h;
			return item.subH;
		}
		var sum = 0;
		item.children.forEach(function(ch, idx) {
			var h = computeSubtreeH(ch);
			sum += h;
			if (idx > 0) {
				var prevKind = item.children[idx - 1].kind;
				sum += (prevKind === 'router' || ch.kind === 'router') ? ROW_GAP_ROUTER : ROW_GAP_CLI;
			}
		});
		item.subH = Math.max(item.h, sum);
		return item.subH;
	}

	computeSubtreeH(treeRoot);

	var allItems = [];
	var edges = [];
	var maxRight = 0;

	function placeTree(item, xLeft, yTop, parentItem) {
		item.x = xLeft;
		item.cy = Math.round(yTop + item.subH / 2);
		item.y = Math.round(item.cy - item.h / 2);
		if (item.x + item.w > maxRight)
			maxRight = item.x + item.w;
		allItems.push(item);
		if (parentItem)
			edges.push({ parent: parentItem, child: item });

		if (!item.children.length)
			return;
		var totalChildrenH = 0;
		item.children.forEach(function(ch, idx) {
			totalChildrenH += ch.subH;
			if (idx > 0) {
				var prevKind = item.children[idx - 1].kind;
				totalChildrenH += (prevKind === 'router' || ch.kind === 'router') ? ROW_GAP_ROUTER : ROW_GAP_CLI;
			}
		});
		var curY = yTop + Math.round((item.subH - totalChildrenH) / 2);
		item.children.forEach(function(ch, idx) {
			if (idx > 0) {
				var prevKind = item.children[idx - 1].kind;
				curY += (prevKind === 'router' || ch.kind === 'router') ? ROW_GAP_ROUTER : ROW_GAP_CLI;
			}
			var gapX = (ch.kind === 'router') ? ROUTER_GAP_X : CLI_GAP_X;
			placeTree(ch, item.x + item.w + gapX, curY, item);
			curY += ch.subH;
		});
	}

	placeTree(treeRoot, PAD_X, PAD_Y, null);

	var width = Math.max(660, maxRight + PAD_X);
	var height = Math.max(196, treeRoot.subH + PAD_Y * 2);
	var svg = svgEl('svg', {
		'class': 'zmesh-topo-svg',
		'viewBox': '0 0 ' + width + ' ' + height,
		'preserveAspectRatio': 'xMidYMid meet',
		'data-natural-w': String(width),
		'data-natural-h': String(height)
	});

	edges.forEach(function(edge) {
		var p = edge.parent, c = edge.child;
		var x1 = p.x + p.w, y1 = p.cy;
		var x2 = c.x, y2 = c.cy;
		var mx = Math.round((x1 + x2) / 2);
		var my = Math.round((y1 + y2) / 2);

		if (c.kind === 'router') {
			var n = c.node;
			var isOnline = (n.online !== false) && !n.blocked;
			var st = backhaulStyle(n, isOnline);
			svg.appendChild(svgEl('path', {
				d: 'M ' + x1 + ' ' + y1 + ' C ' + mx + ' ' + y1 + ', ' + mx + ' ' + y2 + ', ' + x2 + ' ' + y2,
				fill: 'none',
				stroke: st.color,
				'stroke-width': (isOnline && n.backhaul_type === 'fttr') ? 3.0 : 2.2,
				'stroke-dasharray': st.dash
			}));

			var linkMeta = st.label;
			if (isOnline && !n.need_re_pair) {
				if (n.backhaul_type === 'fttr' && n.is_fttr_onu) {
					linkMeta = 'FTTR · 2.5G/1.25G';
					if (n.onu_rx_dbm !== null && n.onu_rx_dbm !== undefined && isFinite(Number(n.onu_rx_dbm)))
						linkMeta += ' · ' + Number(n.onu_rx_dbm).toFixed(1) + 'dBm';
				} else {
					var spd = formatSpeedShort(n.link_tx_mbps || n.link_rx_mbps);
					if (n.backhaul_type === 'wired') {
						if (n.link_port_shared && !spd) {
							linkMeta = n.backhaul_port ? ('经 ' + n.backhaul_port + ' 有线') : '有线回程';
						} else {
							linkMeta = (n.backhaul_port ? (n.backhaul_port + ' 有线') : '有线回程') + (spd ? (' · ' + spd) : '');
						}
					} else {
						linkMeta = st.label + (spd ? (' · ' + spd) : '');
						if (n.link_rssi_dbm !== null && n.link_rssi_dbm !== undefined && isFinite(Number(n.link_rssi_dbm)))
							linkMeta += ' ' + Number(n.link_rssi_dbm).toFixed(0) + 'dBm';
					}
				}
			}

			var gapAvail = Math.max(80, x2 - x1 - 18);
			var pillW = Math.min(gapAvail, Math.max(76, approxTextPx(linkMeta, 11) + 20));
			svg.appendChild(svgEl('rect', {
				x: Math.round(mx - pillW / 2),
				y: my - 11,
				width: Math.round(pillW),
				height: 22,
				rx: 11,
				fill: 'var(--zmesh-surface)',
				stroke: st.color,
				'stroke-opacity': isOnline ? '0.45' : '0.3',
				'stroke-width': 1.2
			}));
			svg.appendChild(svgEl('text', {
				x: mx,
				y: my + 3.8,
				'text-anchor': 'middle',
				fill: isOnline ? 'var(--zmesh-text)' : 'var(--zmesh-muted)',
				'font-size': 11,
				'font-weight': 600
			}, [ linkMeta ]));
		} else {
			var isWiredCli = (c.kind === 'client' && c.client.conn_type === 'wired');
			var isLanCli = (c.kind === 'client' && c.client.conn_type === 'lan');
			var cliColor = isWiredCli ? 'var(--zmesh-ok)' : (isLanCli ? 'var(--zmesh-muted)' : 'var(--zmesh-accent)');
			svg.appendChild(svgEl('path', {
				d: 'M ' + x1 + ' ' + y1 + ' C ' + mx + ' ' + y1 + ', ' + mx + ' ' + y2 + ', ' + x2 + ' ' + y2,
				fill: 'none',
				stroke: cliColor,
				'stroke-opacity': isLanCli ? '0.45' : '0.55',
				'stroke-width': 1.5,
				'stroke-dasharray': (isWiredCli || isLanCli) ? null : '4,3'
			}));
			if (c.kind === 'client') {
				var cliSpd = formatSpeedShort(c.client.tx_mbps || c.client.rx_mbps);
				var cliLbl = isWiredCli ?
					((c.client.ifname || '有线') + (cliSpd ? (' · ' + cliSpd) : '')) :
					(isLanCli ?
						(c.client.ifname ? ('经 ' + c.client.ifname) : '局域网') :
						((c.client.band ? (c.client.band + ' ') : 'Wi-Fi') + (c.client.signal !== null && c.client.signal !== undefined ? (' ' + c.client.signal + 'dBm') : (cliSpd ? (' · ' + cliSpd) : ''))));
				var cpW = Math.min(Math.max(60, x2 - x1 - 14), Math.max(54, approxTextPx(cliLbl, 10) + 14));
				svg.appendChild(svgEl('rect', {
					x: Math.round(mx - cpW / 2),
					y: my - 9,
					width: Math.round(cpW),
					height: 18,
					rx: 9,
					fill: 'var(--zmesh-surface)',
					stroke: 'var(--zmesh-border-strong)',
					'stroke-width': 1
				}));
				svg.appendChild(svgEl('text', {
					x: mx,
					y: my + 3.2,
					'text-anchor': 'middle',
					fill: 'var(--zmesh-muted)',
					'font-size': 10,
					'font-weight': 500
				}, [ cliLbl ]));
			}
		}
	});

	var pendingIcons = [];

	allItems.forEach(function(item) {
		if (item.kind === 'router') {
			var n = item.node;
			var isRoot = n.node_id === root.node_id;
			var isOnline = isRoot || ((n.online !== false) && !n.blocked);
			var stroke = isRoot ? 'var(--zmesh-accent)' : backhaulStyle(n, isOnline).color;
			var cliList = Array.isArray(n.clients) ? n.clients : [];
			var wifiCnt = cliList.filter(function(c) { return c.conn_type !== 'wired' && c.conn_type !== 'lan'; }).length;
			var lanCnt = cliList.filter(function(c) { return c.conn_type === 'lan'; }).length;
			var wiredCnt = cliList.length - wifiCnt - lanCnt;
			var titlePrefix = isRoot ? (n.role === 'master' ? '[主控AC] ' : '[主路由] ') : (isOnline ? '' : '[离线] ');
			var titleStr = truncPx(titlePrefix + (n.alias || n.hostname || n.node_id), 182, 13);
			var oemRealName = (n.proto && isOemStockProto(n.proto)) ?
				(protoTag(n) + (n.oem_name && n.oem_name !== protoTag(n) ? (' · ' + n.oem_name) : '')) :
				(n.oem_name || n.model || protoTag(n));
			var oemStr = truncPx(oemRealName, 198, 10.8);
			var ipStr = n.is_fttr_onu ? ('SN: ' + (n.fttr_sn || 'OMCI')) : (n.ip || '-');
			var bottomText = '等待节点重连...';
			var bottomFill = isOnline ? 'var(--zmesh-accent)' : 'var(--zmesh-muted)';

			if (n.need_re_pair) {
				bottomText = '主Wi-Fi已改密 · 请按Mesh键重同步';
				bottomFill = 'var(--zmesh-warn)';
			} else if (isOnline) {
				if (n.is_fttr_onu) {
					var upUnis = (n.fttr_unis || []).filter(function(u) { return !!u.link; }).length;
					bottomText = (n.optical_health ? n.optical_health.label : '光路在线') + ' · UNI在线: ' + upUnis;
				} else if (n.role === 'master') {
					bottomText = cliList.length ? ('纯主控AC · 局域网终端 ' + cliList.length + ' 台') : '纯主控下发模式 (本机无线独立)';
				} else if (wifiCnt > 0 && (wiredCnt + lanCnt) > 0) {
					bottomText = '无线 ' + wifiCnt + ' 台 · ' + (lanCnt > 0 ? '局域网 ' : '有线 ') + (wiredCnt + lanCnt) + ' 台';
				} else {
					bottomText = '关联终端: ' + cliList.length + ' 台';
				}
			}

			var iconImg = svgEl('image', {
				x: item.x + 17,
				y: item.cy - 13,
				width: 26,
				height: 26,
				preserveAspectRatio: 'xMidYMid meet'
			});
			var isZteNode = (n.proto === 'zte-1905' || (n.vendor && /zte/i.test(n.vendor)) || (n.model && /zte|sr1010|sr7015|g7615|f7615|g7715/i.test(n.model)));
			var initRouter = resolveRouterInitialIcon(n, isZteNode);
			setSvgImageHref(iconImg, initRouter.src, initRouter.fallback);
			if (!initRouter.product)
				pendingIcons.push({ el: iconImg, mac: n.al_mac || n.br_mac || '', opts: { isRouter: true }, isZte: isZteNode, fallback: initRouter.fallback });

			var txLeft = item.x + 58;
			var children = [
				svgEl('rect', {
					x: item.x,
					y: item.y,
					width: item.w,
					height: item.h,
					rx: 12,
					fill: 'var(--zmesh-surface)',
					stroke: stroke,
					'stroke-width': isRoot ? 2.4 : 1.9,
					'stroke-dasharray': isOnline ? null : '5,4'
				}),
				svgEl('rect', {
					x: item.x + 11,
					y: item.cy - 19,
					width: 38,
					height: 38,
					rx: 9,
					fill: '#ffffff',
					stroke: 'var(--zmesh-border)',
					'stroke-width': 1
				}),
				iconImg,
				svgEl('text', {
					x: txLeft,
					y: item.y + 24,
					fill: 'var(--zmesh-text)',
					'font-size': 13,
					'font-weight': 700
				}, [ titleStr ]),
				svgEl('text', {
					x: txLeft,
					y: item.y + 43,
					fill: 'var(--zmesh-muted)',
					'font-size': 10.8
				}, [ oemStr ]),
				svgEl('text', {
					x: txLeft,
					y: item.y + 62,
					fill: 'var(--zmesh-muted)',
					'font-size': 10.8,
					'font-family': 'var(--zmesh-mono)'
				}, [ truncPx(ipStr, 198, 10.8) ]),
				svgEl('text', {
					x: txLeft,
					y: item.y + 82,
					fill: bottomFill,
					'font-size': 10.8,
					'font-weight': 600
				}, [ truncPx(bottomText, 198, 10.8) ])
			];

			if (!n.is_fttr_onu && (n.light_state === 1 || n.light_state === 0)) {
				children.push(svgEl('circle', {
					cx: item.x + item.w - 14,
					cy: item.y + 15,
					r: 4.5,
					fill: n.light_state === 1 ? 'var(--zmesh-ok)' : 'var(--zmesh-muted)'
				}));
			}

			var g = svgEl('g', { 'style': 'cursor:pointer;' + (isOnline ? '' : 'opacity:0.68;') }, children);
			if (typeof onSelectNode === 'function')
				g.addEventListener('click', function() { onSelectNode(n); });
			svg.appendChild(g);
		} else if (item.kind === 'client') {
			var cli = item.client;
			var pNode = item.parentNode;
			var cName = truncStr(cli.hostname || cli.ip || cli.mac || '终端设备', 18);
			var cSub = truncStr((cli.ip && cli.hostname ? cli.ip : (cli.mac || '')).toUpperCase(), 21);

			var cliImg = svgEl('image', {
				x: item.x + 11,
				y: item.cy - 10,
				width: 20,
				height: 20,
				preserveAspectRatio: 'xMidYMid meet'
			});
			setSvgImageHref(cliImg, ouiIconUrl('computer.svg'), FALLBACK_CLIENT_SVG);
			pendingIcons.push({ el: cliImg, mac: cli.mac || '', opts: { isRouter: false }, fallback: FALLBACK_CLIENT_SVG });

			var cg = svgEl('g', { 'style': 'cursor:pointer;' }, [
				svgEl('rect', {
					x: item.x,
					y: item.y,
					width: item.w,
					height: item.h,
					rx: 9,
					fill: 'var(--zmesh-surface)',
					stroke: 'var(--zmesh-border-strong)',
					'stroke-width': 1.2
				}),
				svgEl('rect', {
					x: item.x + 7,
					y: item.cy - 14,
					width: 28,
					height: 28,
					rx: 7,
					fill: '#ffffff',
					stroke: 'var(--zmesh-border)',
					'stroke-width': 1
				}),
				cliImg,
				svgEl('text', {
					x: item.x + 42,
					y: item.y + 19,
					fill: 'var(--zmesh-text)',
					'font-size': 11.5,
					'font-weight': 600
				}, [ cName ]),
				svgEl('text', {
					x: item.x + 42,
					y: item.y + 35,
					fill: 'var(--zmesh-muted)',
					'font-size': 10,
					'font-family': 'var(--zmesh-mono)'
				}, [ cSub ])
			]);
			if (typeof onSelectNode === 'function')
				cg.addEventListener('click', function() { onSelectNode(pNode); });
			svg.appendChild(cg);
		} else if (item.kind === 'client_more') {
			var mpNode = item.parentNode;
			var mg = svgEl('g', { 'style': 'cursor:pointer;' }, [
				svgEl('rect', {
					x: item.x,
					y: item.y,
					width: item.w,
					height: item.h,
					rx: 9,
					fill: 'var(--zmesh-accent-soft)',
					stroke: 'var(--zmesh-accent)',
					'stroke-opacity': '0.4',
					'stroke-width': 1.2,
					'stroke-dasharray': '4,3'
				}),
				svgEl('text', {
					x: Math.round(item.x + item.w / 2),
					y: item.cy + 4,
					'text-anchor': 'middle',
					fill: 'var(--zmesh-accent)',
					'font-size': 11.5,
					'font-weight': 600
				}, [ '+ 还有 ' + item.moreCount + ' 台终端 (点击查看全部)' ])
			]);
			if (typeof onSelectNode === 'function')
				mg.addEventListener('click', function() { onSelectNode(mpNode); });
			svg.appendChild(mg);
		}
	});

	if (pendingIcons.length) {
		ensureOUI().then(function(oui) {
			if (!oui)
				return;
			pendingIcons.forEach(function(entry) {
				resolveSvgViaOUI(oui, entry);
			});
		});
	}

	return svg;
}

return baseclass.extend({
	ensureCss: ensureCss,
	ensureOUI: ensureOUI,
	decorateOUI: decorateOUI,
	formatSpeedShort: formatSpeedShort,
	getDashboard: callGetDashboard,
	getConfig: callGetConfig,
	getDiag: callGetDiag,
	saveQuick: callSaveQuick,
	saveNodeOverride: callSaveNodeOverride,
	saveAdvanced: callSaveAdvanced,
	meshAction: callMeshAction,
	pill: pill,
	roleLabel: roleLabel,
	archLabel: archLabel,
	isOemStockProto: isOemStockProto,
	protoTag: protoTag,
	backhaulLabel: backhaulLabel,
	formatHostUrl: formatHostUrl,
	formatControllerUrl: formatControllerUrl,
	routerArtUrl: resolveRouterArtUrl,
	renderMeshTopologySvg: renderMeshTopologySvg
});
