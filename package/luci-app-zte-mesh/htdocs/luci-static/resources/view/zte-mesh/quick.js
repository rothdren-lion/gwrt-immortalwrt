'use strict';
'require view';
'require dom';
'require ui';
'require zte-mesh.api as api';

return view.extend({
	load: function() {
		api.ensureCss();
		return Promise.all([ api.getConfig(), api.getDashboard() ]);
	},

	render: function(res) {
		var cfg = res[0] || {};
		var dash = res[1] || {};
		var isAgent = (dash.role === 'agent' && (cfg.role === 'agent' || cfg.role === 'auto'));
		var showTriband5gh = !!(dash.has_triband_5gh || (cfg.ssid_5gh && cfg.ssid_5gh.length > 0));

		var enInput = E('input', { 'type': 'checkbox', 'checked': cfg.enabled ? 'checked' : null });
		var archSel = E('select', { 'class': 'zmesh-select' }, [
			E('option', { 'value': 'zwrt_hybrid', 'selected': cfg.arch_mode === 'zwrt_hybrid' || !cfg.arch_mode ? 'selected' : null }, 'ZWRT 全融合组网（推荐：原生支持 ZWRT + 中兴 1905 + TP-Link 易展免后台直连 + FTTR，其余品牌走通用 L2 识别）'),
			E('option', { 'value': 'zte_oem_1905', 'selected': cfg.arch_mode === 'zte_oem_1905' ? 'selected' : null }, '中兴原厂 Mesh 专有兼容（IEEE 1905.1 + ZTE 00:19:C6 纯原厂协议）'),
			E('option', { 'value': 'easymesh_std', 'selected': cfg.arch_mode === 'easymesh_std' ? 'selected' : null }, 'Wi-Fi Alliance 标准 EasyMesh R2（含 TP-Link 易展 8 步 WSC M1~M8 直连互通）'),
			E('option', { 'value': 'openwrt_batman', 'selected': cfg.arch_mode === 'openwrt_batman' ? 'selected' : null }, 'OpenWrt B.A.T.M.A.N. Advanced (802.11s + bat0 L2 网格)'),
			E('option', { 'value': 'openwrt_roam', 'selected': cfg.arch_mode === 'openwrt_roam' ? 'selected' : null }, 'OpenWrt usteer / DAWN 漫游控制器协同模式')
		]);

		var roleSel = E('select', { 'class': 'zmesh-select' }, [
			E('option', { 'value': 'auto', 'selected': cfg.role === 'auto' ? 'selected' : null }, '自动识别（主网关为控制器，WPS 绑定设备为子路由）'),
			E('option', { 'value': 'controller', 'selected': cfg.role === 'controller' ? 'selected' : null }, '主路由兼发 Wi-Fi (Main / Controller，推荐)'),
			E('option', { 'value': 'master', 'selected': cfg.role === 'master' ? 'selected' : null }, '纯有线主控 AC（Master，仅下发子路由，不改本机无线）'),
			E('option', { 'value': 'agent', 'selected': cfg.role === 'agent' ? 'selected' : null }, '受控子路由 (Slave / Agent)')
		]);

		var oemDirectChk = E('input', { 'type': 'checkbox', 'checked': cfg.oem_direct_pair !== false ? 'checked' : null });
		var blindWanChk = E('input', { 'type': 'checkbox', 'checked': cfg.blind_plug_wan !== false ? 'checked' : null });
		var masterHint = E('div', { 'class': 'zmesh-banner zmesh-banner-warn', 'style': (cfg.role === 'master') ? '' : 'display:none;' }, [
			E('span', {}, '已选择【纯有线主控 AC (Master)】：本机仅作为 Mesh 控制器给子路由下发 Wi-Fi 配置，不会修改本机自身的无线设置（注意：无线免插线直连原厂子路由需主路由自身具备无线射频，纯有线主控模式下请通过网线直连原厂子路由配对）。')
		]);

		var scInput = E('input', { 'type': 'checkbox', 'checked': cfg.smart_connect !== false ? 'checked' : null });
		var ssidLabel = E('label', {}, (cfg.smart_connect !== false) ? '主 Wi-Fi 名称 (SSID)' : '2.4G Wi-Fi 名称 (SSID)');
		var keyLabel = E('label', {}, (cfg.smart_connect !== false) ? '主 Wi-Fi 密码' : '2.4G Wi-Fi 密码');
		var encLabel = E('label', {}, (cfg.smart_connect !== false) ? '安全加密方式' : '2.4G 安全加密方式');
		var ssidInput = E('input', { 'class': 'zmesh-input', 'type': 'text', 'maxlength': '32', 'value': cfg.ssid || 'gwrt-mesh' });
		var keyInput = E('input', { 'class': 'zmesh-input', 'type': 'password', 'value': cfg.key || '', 'placeholder': '8~63 位无线密码（开放模式可留空）' });
		var showPwd = E('input', { 'type': 'checkbox', 'change': function() { keyInput.type = this.checked ? 'text' : 'password'; } });
		var encSel = E('select', { 'class': 'zmesh-select' }, [
			E('option', { 'value': 'sae-mixed', 'selected': cfg.encryption === 'sae-mixed' ? 'selected' : null }, 'WPA2-PSK / WPA3-SAE 混合加密（推荐，兼顾新手机与智能家居）'),
			E('option', { 'value': 'sae', 'selected': cfg.encryption === 'sae' ? 'selected' : null }, '纯 WPA3-SAE 个人级加密'),
			E('option', { 'value': 'psk2', 'selected': cfg.encryption === 'psk2' ? 'selected' : null }, 'WPA2-PSK (AES) 兼容模式（兼容旧款原厂子路由）'),
			E('option', { 'value': 'none', 'selected': cfg.encryption === 'none' ? 'selected' : null }, '开放不加密 (Open)')
		]);

		var default5gSsid = cfg.ssid_5g || ((cfg.ssid || 'gwrt-mesh') + (cfg.essid_suffix || '-5G')).slice(0, 32);
		var default5gKey = (cfg.key_5g !== undefined && cfg.key_5g !== null) ? cfg.key_5g : (cfg.key || '');
		var default5gEnc = cfg.encryption_5g || cfg.encryption || 'sae-mixed';
		var ssid5gInput = E('input', { 'class': 'zmesh-input', 'type': 'text', 'maxlength': '32', 'value': default5gSsid, 'placeholder': '自定义 5G Wi-Fi 名称 (1~32 字节)' });
		var key5gInput = E('input', { 'class': 'zmesh-input', 'type': 'password', 'value': default5gKey, 'placeholder': '8~63 位 5G 无线密码（开放模式可留空）' });
		var showPwd5g = E('input', { 'type': 'checkbox', 'change': function() { key5gInput.type = this.checked ? 'text' : 'password'; } });
		var enc5gSel = E('select', { 'class': 'zmesh-select' }, [
			E('option', { 'value': 'sae-mixed', 'selected': default5gEnc === 'sae-mixed' ? 'selected' : null }, 'WPA2-PSK / WPA3-SAE 混合加密（推荐）'),
			E('option', { 'value': 'sae', 'selected': default5gEnc === 'sae' ? 'selected' : null }, '纯 WPA3-SAE 个人级加密'),
			E('option', { 'value': 'psk2', 'selected': default5gEnc === 'psk2' ? 'selected' : null }, 'WPA2-PSK (AES) 兼容模式'),
			E('option', { 'value': 'none', 'selected': default5gEnc === 'none' ? 'selected' : null }, '开放不加密 (Open)')
		]);

		var default5ghSsid = cfg.ssid_5gh || '';
		var default5ghKey = (cfg.key_5gh !== undefined && cfg.key_5gh !== null) ? cfg.key_5gh : default5gKey;
		var default5ghEnc = cfg.encryption_5gh || default5gEnc;
		var ssid5ghInput = E('input', { 'class': 'zmesh-input', 'type': 'text', 'maxlength': '32', 'value': default5ghSsid, 'placeholder': '可选：三频机型独立 5G-High (149~165) 名称，留空跟随 5G' });
		var key5ghInput = E('input', { 'class': 'zmesh-input', 'type': 'password', 'value': default5ghKey, 'placeholder': '8~63 位 5G-High 无线密码' });
		var showPwd5gh = E('input', { 'type': 'checkbox', 'change': function() { key5ghInput.type = this.checked ? 'text' : 'password'; } });
		var enc5ghSel = E('select', { 'class': 'zmesh-select' }, [
			E('option', { 'value': 'sae-mixed', 'selected': default5ghEnc === 'sae-mixed' ? 'selected' : null }, 'WPA2-PSK / WPA3-SAE 混合加密（推荐）'),
			E('option', { 'value': 'sae', 'selected': default5ghEnc === 'sae' ? 'selected' : null }, '纯 WPA3-SAE 个人级加密'),
			E('option', { 'value': 'psk2', 'selected': default5ghEnc === 'psk2' ? 'selected' : null }, 'WPA2-PSK (AES) 兼容模式'),
			E('option', { 'value': 'none', 'selected': default5ghEnc === 'none' ? 'selected' : null }, '开放不加密 (Open)')
		]);

		var band5ghBox = E('div', {
			'style': 'display:' + ((cfg.smart_connect === false && showTriband5gh) ? 'flex' : 'none') + ';flex-direction:column;gap:12px;padding-top:10px;border-top:1px dashed var(--zmesh-border,#d8e0ea);'
		}, [
			E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '5G-High 高频 Wi-Fi 名称'), ssid5ghInput ]),
			E('div', { 'class': 'zmesh-row' }, [
				E('label', {}, '5G-High 高频 Wi-Fi 密码'),
				E('div', { 'style': 'display:flex;flex-direction:column;gap:6px;' }, [
					key5ghInput,
					E('label', { 'style': 'font-size:12px;color:var(--zmesh-muted);display:inline-flex;align-items:center;gap:6px;cursor:pointer;' }, [ showPwd5gh, '显示明文密码' ])
				])
			]),
			E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '5G-High 安全加密方式'), enc5ghSel ])
		]);

		var band5gBox = E('div', {
			'style': 'display:' + ((cfg.smart_connect !== false) ? 'none' : 'flex') + ';flex-direction:column;gap:12px;padding-top:10px;border-top:1px dashed var(--zmesh-border,#d8e0ea);'
		}, [
			E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '5G Wi-Fi 名称 (SSID)'), ssid5gInput ]),
			E('div', { 'class': 'zmesh-row' }, [
				E('label', {}, '5G Wi-Fi 密码'),
				E('div', { 'style': 'display:flex;flex-direction:column;gap:6px;' }, [
					key5gInput,
					E('label', { 'style': 'font-size:12px;color:var(--zmesh-muted);display:inline-flex;align-items:center;gap:6px;cursor:pointer;' }, [ showPwd5g, '显示明文密码' ])
				])
			]),
			E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '5G 安全加密方式'), enc5gSel ]),
			band5ghBox
		]);

		function syncSmartConnectUi() {
			var unified = scInput.checked;
			ssidLabel.textContent = unified ? '主 Wi-Fi 名称 (SSID)' : '2.4G Wi-Fi 名称 (SSID)';
			keyLabel.textContent = unified ? '主 Wi-Fi 密码' : '2.4G Wi-Fi 密码';
			encLabel.textContent = unified ? '安全加密方式' : '2.4G 安全加密方式';
			band5gBox.style.display = unified ? 'none' : 'flex';
			band5ghBox.style.display = (!unified && showTriband5gh) ? 'flex' : 'none';
			if (!unified) {
				if (!ssid5gInput.value.trim())
					ssid5gInput.value = ((ssidInput.value.trim() || 'gwrt-mesh') + '-5G').slice(0, 32);
				if (!key5gInput.value && keyInput.value)
					key5gInput.value = keyInput.value;
				if (!key5ghInput.value && key5gInput.value)
					key5ghInput.value = key5gInput.value;
			}
		}
		scInput.addEventListener('change', syncSmartConnectUi);

		var hiddenChk = E('input', { 'type': 'checkbox', 'checked': cfg.hidden ? 'checked' : null });

		var mloChk = E('input', { 'type': 'checkbox', 'checked': cfg.mlo_enable !== false ? 'checked' : null });
		var guestEn = E('input', { 'type': 'checkbox', 'checked': cfg.guest_enabled ? 'checked' : null });
		var guestSsid = E('input', { 'class': 'zmesh-input', 'type': 'text', 'value': cfg.guest_ssid || 'ZWRT-Guest' });
		var guestKey = E('input', { 'class': 'zmesh-input', 'type': 'password', 'value': cfg.guest_key || '', 'placeholder': '留空为开放访客网络，或填 8~63 位密码' });
		var guestDurSel = E('select', { 'class': 'zmesh-select' }, [
			E('option', { 'value': '0', 'selected': Number(cfg.guest_duration_hours || 0) === 0 ? 'selected' : null }, '长期开启（不自动关闭）'),
			E('option', { 'value': '2', 'selected': Number(cfg.guest_duration_hours) === 2 ? 'selected' : null }, '限时 2 小时后自动关闭'),
			E('option', { 'value': '4', 'selected': Number(cfg.guest_duration_hours) === 4 ? 'selected' : null }, '限时 4 小时后自动关闭'),
			E('option', { 'value': '8', 'selected': Number(cfg.guest_duration_hours) === 8 ? 'selected' : null }, '限时 8 小时后自动关闭'),
			E('option', { 'value': '24', 'selected': Number(cfg.guest_duration_hours) === 24 ? 'selected' : null }, '限时 24 小时后自动关闭')
		]);
		var guestBox = E('div', { 'style': 'display:' + (cfg.guest_enabled ? 'flex' : 'none') + ';flex-direction:column;gap:12px;' }, [
			E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '访客 Wi-Fi 名称'), guestSsid ]),
			E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '访客 Wi-Fi 密码'), guestKey ]),
			E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '访客限时自动关闭'), guestDurSel ])
		]);
		guestEn.addEventListener('change', function() {
			guestBox.style.display = guestEn.checked ? 'flex' : 'none';
		});

		var extraBssState = (Array.isArray(cfg.extra_bss) ? cfg.extra_bss : []).map(function(b) {
			return {
				enabled: b.enabled !== false,
				band: b.band || 'both',
				ssid: b.ssid || '',
				key: b.key || '',
				encryption: b.encryption || 'psk2',
				hidden: !!b.hidden,
				isolate: !!b.isolate
			};
		});

		var bssTableHost = E('div');
		function isFormLocked() {
			return (roleSel.value === 'agent') || (roleSel.value === 'auto' && dash.role === 'agent');
		}

		var addBssBtn = E('button', {
			'class': 'zmesh-btn zmesh-btn-sm',
			'type': 'button',
			'click': function() {
				if (isFormLocked())
					return;
				if (extraBssState.length >= 4) {
					ui.addNotification(null, E('p', {}, '扩展多 SSID 槽位最多支持 4 个'), 'warning');
					return;
				}
				extraBssState.push({
					enabled: true,
					band: '2g',
					ssid: (ssidInput.value || cfg.ssid || 'gwrt-mesh') + '-IoT',
					key: keyInput.value || cfg.key || '',
					encryption: 'psk2',
					hidden: false,
					isolate: false
				});
				renderBssSlots();
			}
		}, '+ 新增 SSID 槽位');

		function renderBssSlots() {
			var locked = isFormLocked();
			var dis = locked ? 'disabled' : null;
			if (!extraBssState.length) {
				dom.content(bssTableHost, E('div', { 'class': 'zmesh-sub' },
					'暂未配置扩展槽位（如需建立独立 2.4G 智能家居专网或向中兴/易展 1905 原厂子路由下发第 2~4 个 BSS 槽位，请点击右上角新增）。'));
				return;
			}
			var rows = extraBssState.map(function(item, idx) {
				var enChk = E('input', { 'type': 'checkbox', 'checked': item.enabled ? 'checked' : null, 'disabled': dis, 'change': function() { item.enabled = this.checked; } });
				var bandSel = E('select', { 'class': 'zmesh-select zmesh-select-sm', 'disabled': dis, 'change': function() { item.band = this.value; } }, [
					E('option', { 'value': 'both', 'selected': item.band === 'both' ? 'selected' : null }, '双频'),
					E('option', { 'value': '2g', 'selected': item.band === '2g' ? 'selected' : null }, '仅 2.4G'),
					E('option', { 'value': '5g', 'selected': item.band === '5g' ? 'selected' : null }, '仅 5G')
				]);
				var sIn = E('input', { 'class': 'zmesh-input zmesh-input-sm', 'value': item.ssid, 'disabled': dis, 'placeholder': 'SSID 名称', 'input': function() { item.ssid = this.value; } });
				var eSel = E('select', { 'class': 'zmesh-select zmesh-select-sm', 'disabled': dis, 'change': function() { item.encryption = this.value; } }, [
					E('option', { 'value': 'psk2', 'selected': item.encryption === 'psk2' ? 'selected' : null }, 'WPA2-PSK'),
					E('option', { 'value': 'sae-mixed', 'selected': item.encryption === 'sae-mixed' ? 'selected' : null }, 'WPA2/WPA3'),
					E('option', { 'value': 'none', 'selected': item.encryption === 'none' ? 'selected' : null }, '不加密')
				]);
				var kIn = E('input', { 'class': 'zmesh-input zmesh-input-sm', 'type': 'password', 'value': item.key, 'disabled': dis, 'placeholder': '8~63 位密码', 'focus': function() { this.type = 'text'; }, 'blur': function() { this.type = 'password'; }, 'input': function() { item.key = this.value; } });
				var isoChk = E('input', { 'type': 'checkbox', 'checked': item.isolate ? 'checked' : null, 'disabled': dis, 'change': function() { item.isolate = this.checked; } });
				var delBtn = E('button', { 'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-danger', 'type': 'button', 'disabled': dis, 'click': function() { extraBssState.splice(idx, 1); renderBssSlots(); } }, '删除');
				return E('tr', {}, [
					E('td', {}, enChk),
					E('td', {}, bandSel),
					E('td', {}, sIn),
					E('td', {}, eSel),
					E('td', {}, kIn),
					E('td', {}, isoChk),
					E('td', {}, delBtn)
				]);
			});
			dom.content(bssTableHost, E('div', { 'class': 'zmesh-table-wrap' }, [
				E('table', { 'class': 'zmesh-table' }, [
					E('thead', {}, E('tr', {}, [
						E('th', {}, '启用'),
						E('th', {}, '频段'),
						E('th', {}, 'SSID 名称'),
						E('th', {}, '加密'),
						E('th', {}, '无线密码'),
						E('th', {}, '隔离'),
						E('th', {}, '操作')
					])),
					E('tbody', {}, rows)
				])
			]));
		}

		function applyLockState() {
			var lock = isFormLocked();
			masterHint.style.display = (roleSel.value === 'master') ? '' : 'none';
			[
				archSel, oemDirectChk, ssidInput, keyInput, showPwd, encSel, scInput,
				ssid5gInput, key5gInput, showPwd5g, enc5gSel,
				ssid5ghInput, key5ghInput, showPwd5gh, enc5ghSel,
				hiddenChk, mloChk, guestEn, guestSsid, guestKey, guestDurSel, addBssBtn
			].forEach(function(el) {
				if (lock)
					el.setAttribute('disabled', 'disabled');
				else
					el.removeAttribute('disabled');
			});
			renderBssSlots();
		}

		roleSel.addEventListener('change', applyLockState);
		applyLockState();

		var saveBtn = E('button', {
			'class': 'zmesh-btn zmesh-btn-primary',
			'click': function() {
				saveBtn.setAttribute('disabled', 'disabled');
				api.saveQuick({
					enabled: enInput.checked,
					arch_mode: archSel.value,
					role: roleSel.value,
					oem_direct_pair: oemDirectChk.checked,
					blind_plug_wan: blindWanChk.checked,
					ssid: ssidInput.value,
					key: keyInput.value,
					encryption: encSel.value,
					ssid_5g: ssid5gInput.value,
					key_5g: key5gInput.value,
					encryption_5g: enc5gSel.value,
					ssid_5gh: ssid5ghInput.value,
					key_5gh: key5ghInput.value,
					encryption_5gh: enc5ghSel.value,
					hidden: hiddenChk.checked,
					smart_connect: scInput.checked,
					mlo_enable: mloChk.checked,
					guest_enabled: guestEn.checked,
					guest_ssid: guestSsid.value,
					guest_key: guestKey.value,
					guest_duration_hours: Number(guestDurSel.value),
					extra_bss: extraBssState
				}).then(function(r) {
					saveBtn.removeAttribute('disabled');
					if (r && r.ok === false)
						ui.addNotification(null, E('p', {}, r.error), 'danger');
					else
						ui.addNotification(null, E('p', {}, 'Wi-Fi 与组网设置已保存并同步下发至全网在线节点'), 'info');
				}).catch(function() {
					saveBtn.removeAttribute('disabled');
				});
			}
		}, '保存并全网同步');

		return E('div', { 'class': 'zmesh-root' }, [
			isAgent ? E('div', { 'class': 'zmesh-banner' }, [
				E('span', {}, '当前设备正作为受控子路由 (Agent) 运行，全局 Wi-Fi 模板已只读保护；如需转为独立主控路由，请将“本机节点角色”切换为主路由后保存。')
			]) : '',
			masterHint,
			E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, 'Mesh 组网架构与原厂子路由免后台直连'),
						E('div', { 'class': 'zmesh-sub' }, '原生支持 ZWRT、TP-Link 易展与中兴原厂子路由免进后台直连配对；其余品牌支持通用 L2 识别并预留协议插件接口')
					])
				]),
				E('div', { 'class': 'zmesh-form' }, [
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '启用 Mesh 统一管理'), enInput ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, 'Mesh 协议架构模式'), archSel ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '本机节点角色'), roleSel ]),
					E('div', { 'class': 'zmesh-row' }, [
						E('label', {}, '原厂子路由按键/重置免后台直连'),
						E('label', { 'style': 'font-size:12.5px;color:var(--zmesh-muted);display:flex;align-items:center;gap:6px;' }, [
							oemDirectChk,
							' 常驻隐藏四地址回程锚点 (zmesh_bh_ap)，配对窗口内并发接纳 TP-Link 易展 (8 步 WSC)、中兴原厂与标准 EasyMesh R2 子路由'
						])
					]),
					E('div', { 'class': 'zmesh-row' }, [
						E('label', {}, '子路由 WAN 口盲插自动并桥'),
						E('label', { 'style': 'font-size:12.5px;color:var(--zmesh-muted);display:flex;align-items:center;gap:6px;' }, [
							blindWanChk,
							' 作为 ZWRT 子路由按 WPS 配对时，若主路由网线插在本机 WAN 口则自动并入 br-lan'
						])
					])
				])
			]),
			E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, '主 Wi-Fi 与访客网络（全网自动下发）'),
						E('div', { 'class': 'zmesh-sub' }, '支持 ZWRT 子路由与 TP-Link 易展 / 中兴原厂 (1905 WSC Renew 免按自动热同步) 统一配置')
					])
				]),
				E('div', { 'class': 'zmesh-form' }, [
					E('div', { 'class': 'zmesh-row' }, [
						E('label', {}, '双频合一 (2.4G / 5G 同名优选)'),
						E('label', { 'style': 'font-size:12.5px;color:var(--zmesh-muted);display:flex;align-items:center;gap:6px;' }, [
							scInput,
							' 关闭后可分别自定义 2.4G 与 5G' + (showTriband5gh ? ' / 5G-High' : '') + ' 的独立 Wi-Fi 名称、密码与加密方式'
						])
					]),
					E('div', { 'class': 'zmesh-row' }, [ ssidLabel, ssidInput ]),
					E('div', { 'class': 'zmesh-row' }, [
						keyLabel,
						E('div', { 'style': 'display:flex;flex-direction:column;gap:6px;' }, [
							keyInput,
							E('label', { 'style': 'font-size:12px;color:var(--zmesh-muted);display:inline-flex;align-items:center;gap:6px;cursor:pointer;' }, [ showPwd, '显示明文密码' ])
						])
					]),
					E('div', { 'class': 'zmesh-row' }, [ encLabel, encSel ]),
					band5gBox,
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '隐藏主 Wi-Fi 广播'), hiddenChk ]),
					E('div', { 'class': 'zmesh-row' }, [
						E('label', {}, 'Wi-Fi 7 MLO 多链路协同'),
						E('label', { 'style': 'font-size:12.5px;color:var(--zmesh-muted);display:flex;align-items:center;gap:6px;' }, [
							mloChk,
							' 对支持 Wi-Fi 7 的本机射频 (ath12k / mt76) 及中兴原厂子路由 (0200fe) 同步开启 MLO'
						])
					]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '开启隔离访客 Wi-Fi'), guestEn ]),
					guestBox
				])
			]),
			E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, '扩展多 SSID 槽位（IoT 专网 / 原厂多 BSS 槽位）'),
						E('div', { 'class': 'zmesh-sub' }, '最多可添加 4 个额外无线网络（例如独立 2.4G WPA2 智能家居专网），主从节点与原厂 1905 / 易展子路由自动同步')
					]),
					addBssBtn
				]),
				bssTableHost,
				E('div', { 'style': 'margin-top:16px;' }, [ saveBtn ])
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
