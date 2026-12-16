'use strict';
'require view';
'require dom';
'require ui';
'require zte-mesh.api as api';

return view.extend({
	load: function() {
		api.ensureCss();
		return Promise.all([ api.getDashboard(), api.getConfig() ]);
	},

	reloadView: function(container) {
		var self = this;
		return Promise.all([ api.getDashboard(), api.getConfig() ]).then(function(res) {
			dom.content(container, self.renderBody(res, container));
		});
	},

	openNodeEditor: function(node, ov, container) {
		var self = this;
		var curOv = ov || {};
		var is1905 = (node.proto === 'zte-1905' || node.proto === 'tplink-easymesh' || node.proto === 'easymesh');
		var isExtAp = (node.proto === 'ext-ap');
		var radios = Array.isArray(node.radios) ? node.radios : [];
		var aliasOnly = !!(node.is_fttr_onu || isExtAp || !radios.length);

		var aliasIn = E('input', {
			'class': 'zmesh-input',
			'maxlength': '32',
			'value': curOv.alias || node.custom_alias || '',
			'placeholder': '默认: ' + (node.alias || node.hostname || node.node_id) + '（留空恢复默认）'
		});
		var ssidOvIn = E('input', { 'class': 'zmesh-input', 'value': curOv.ssid_override || '', 'placeholder': '留空则跟随全网统一主 SSID' });
		var bandControls = {};

		var radioBlocks = aliasOnly ? [] : radios.map(function(r) {
			var b = (r.subband === '5gh') ? '5gh' : (r.band || '2g');
			var k = 'band_' + b;
			var bandLabel = (b === '5gh') ? '5G-HIGH (高频)' : ((r.subband === '5gl') ? '5G-LOW (低频)' : b.toUpperCase());
			var disChk = E('input', { 'type': 'checkbox', 'checked': (curOv[k + '_disabled'] === '1' || r.disabled) ? 'checked' : null });

			var curChOv = curOv[k + '_channel'] || '';
			var chOpts = [
				E('option', { 'value': '', 'selected': !curChOv ? 'selected' : null }, '跟随全局 / 保持当前 (' + (r.channel || 'auto') + ')')
			];
			var seenCh = {};
			(r.supported_channels || [ 'auto' ]).forEach(function(ch) {
				var cs = String(ch);
				if (seenCh[cs])
					return;
				seenCh[cs] = true;
				chOpts.push(E('option', { 'value': cs, 'selected': String(curChOv) === cs ? 'selected' : null },
					cs === 'auto' ? '自动优选 (Auto)' : ('信道 ' + cs)));
			});
			var chSel = E('select', { 'class': 'zmesh-select' }, chOpts);

			var curHtOv = curOv[k + '_htmode'] || '';
			var htOpts = [
				E('option', { 'value': '', 'selected': !curHtOv ? 'selected' : null }, '跟随全局 / 保持当前 (' + (r.htmode || 'HE80') + ')')
			];
			(r.supported_htmodes || [ r.htmode ]).forEach(function(ht) {
				if (!ht)
					return;
				htOpts.push(E('option', { 'value': ht, 'selected': curHtOv === ht ? 'selected' : null }, ht));
			});
			var htSel = E('select', { 'class': 'zmesh-select' }, htOpts);

			var pwrIn = E('input', { 'class': 'zmesh-input', 'type': 'number', 'min': '1', 'max': '30', 'value': curOv[k + '_txpower'] ? String(curOv[k + '_txpower']) : '', 'placeholder': '留空保持默认 (' + (r.txpower || 20) + ' dBm)' });
			var biIn = E('input', { 'class': 'zmesh-input', 'type': 'number', 'min': '40', 'max': '1000', 'value': curOv[k + '_beacon_int'] ? String(curOv[k + '_beacon_int']) : '', 'placeholder': '留空跟随全局 (默认 100 ms)' });

			bandControls[k] = { dis: disChk, ch: chSel, ht: htSel, pwr: pwrIn, bi: biIn };
			return E('div', { 'class': 'zmesh-node-card', 'style': 'margin-top:8px;' }, [
				E('strong', {}, bandLabel + ' 频段射频 (' + (r.driver || 'mt76') + (is1905 ? ' · 经 0x8006 远程调控' : '') + ')'),
				!is1905 ? E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '关闭此节点该频段'), disChk ]) : '',
				E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '独立信道覆写'), chSel ]),
				!is1905 ? E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '频宽模式覆写'), htSel ]) : '',
				E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '发射功率覆写 (1~30 dBm)'), pwrIn ]),
				!is1905 ? E('div', { 'class': 'zmesh-row' }, [ E('label', {}, 'Beacon 周期 (40~1000 ms)'), biIn ]) : ''
			]);
		});

		var saveModalBtn = E('button', {
			'class': 'zmesh-btn zmesh-btn-primary',
			'click': function() {
				var payload = {
					node_id: node.node_id,
					alias: aliasIn.value,
					alias_only: aliasOnly
				};
				if (!aliasOnly) {
					payload.ssid_override = ssidOvIn.value;
					Object.keys(bandControls).forEach(function(k) {
						payload[k + '_disabled'] = bandControls[k].dis.checked;
						payload[k + '_channel'] = bandControls[k].ch.value;
						payload[k + '_htmode'] = bandControls[k].ht.value;
						payload[k + '_txpower'] = bandControls[k].pwr.value.trim();
						payload[k + '_beacon_int'] = bandControls[k].bi.value.trim();
					});
				}
				saveModalBtn.setAttribute('disabled', 'disabled');
				api.saveNodeOverride(payload).then(function(res) {
					saveModalBtn.removeAttribute('disabled');
					if (res && res.ok === false) {
						ui.addNotification(null, E('p', {}, res.error), 'danger');
						return;
					}
					ui.hideModal();
					ui.addNotification(null, E('p', {}, aliasOnly ? '节点房间别名已保存' : '节点配置已保存并同步生效'), 'info');
					self.reloadView(container);
				}).catch(function() {
					saveModalBtn.removeAttribute('disabled');
				});
			}
		}, aliasOnly ? '保存别名' : '保存并下发');

		var modalTitle = node.is_fttr_onu ? '修改 FTTR 从光猫房间别名 — ' :
			(isExtAp ? '修改通用 L2 第三方节点房间别名 — ' : '管理节点射频与房间名称 — ');

		ui.showModal(modalTitle + (node.alias || node.hostname || node.node_id), [
			E('div', { 'class': 'zmesh-modal' }, [
				E('div', { 'class': 'zmesh-form' }, [
					E('div', { 'class': 'zmesh-row' }, [
						E('label', {}, node.is_fttr_onu ? '房间位置别名 (同步至 FTTR)' : '节点房间/位置别名'),
						aliasIn
					]),
					(!node.is_fttr_onu && !is1905 && !isExtAp) ? E('div', { 'class': 'zmesh-row' }, [
						E('label', {}, '单节点专属 SSID 覆写'),
						ssidOvIn
					]) : ''
				]),
				isExtAp ? E('div', { 'class': 'zmesh-sub', 'style': 'margin-top:8px;' },
					'提示：该设备通过通用 L2 识别纳管（第三方私有 Mesh 协议插件接口已预留），请在设备原厂后台设置与主路由相同的 Wi-Fi 名称与密码，本机将自动提供全网拓扑关联与 NPU 0x0b 漫游快转。') : '',
				E('div', {}, radioBlocks),
				E('div', { 'style': 'display:flex;gap:8px;justify-content:flex-end;margin-top:16px;' }, [
					E('button', { 'class': 'zmesh-btn', 'click': ui.hideModal }, '取消'),
					saveModalBtn
				])
			])
		]);
	},

	sendNodeCmd: function(node, cmd, label, container) {
		var self = this;
		api.meshAction({
			cmd: cmd,
			node_id: node.node_id,
			onu_id: (node.fttr_onu_id !== undefined) ? node.fttr_onu_id : -1
		}).then(function(r) {
			if (r && r.ok === false) {
				ui.addNotification(null, E('p', {}, r.error || (label + '失败')), 'danger');
				return;
			}
			ui.addNotification(null, E('p', {}, '已执行：' + label), 'info');
			self.reloadView(container);
		});
	},

	renderBody: function(res, container) {
		var self = this;
		var dash = res[0] || {};
		var cfg = res[1] || {};
		var overrides = cfg.overrides || {};
		var nodes = dash.nodes || [];

		var cards = nodes.map(function(n) {
			var isLocal = n.node_id === dash.local_node_id;
			var nidKey = String(n.node_id || '').toLowerCase();
			var dispName = (overrides[nidKey] && overrides[nidKey].alias) || n.alias || n.hostname || n.node_id;
			var isOem = api.isOemStockProto(n.proto);
			var isTpEasyMesh = (n.proto === 'tplink-easymesh' || n.proto === 'easymesh');
			var isExtAp = (n.proto === 'ext-ap');
			var nodeAdminUrl = (!isLocal && !n.is_fttr_onu) ? api.formatHostUrl(n.ip, isOem ? '/' : '/cgi-bin/luci/') : '';

			var bhTone = (n.backhaul_type === 'fttr') ? 'cyan' : (n.backhaul_type === 'wired' ? 'ok' : 'purple');
			var badges = [
				isLocal ? api.pill('accent', n.role === 'master' ? '本机主控 AC' : '本机主节点') : api.pill(bhTone, api.backhaulLabel(n.backhaul_type)),
				api.pill('muted', api.protoTag(n))
			];

			if (n.is_fttr_onu && n.optical_health) {
				badges.push(api.pill(n.optical_health.level, n.optical_health.label));
			} else if (n.need_re_pair) {
				badges.push(api.pill('warn', '待重按 Mesh 键同步新密码'));
			} else {
				var txTone = n.tx_status === 'rolled_back' ? 'warn' : (n.online === false ? 'err' : 'ok');
				var txText = n.tx_status === 'rolled_back' ? '超时已自动回滚' : (n.online === false ? '节点离线' : (n.tx_status === 'applying' ? '事务确认中...' : '配置已同步'));
				badges.push(api.pill(txTone, txText));
			}

			var detailLine = '';
			if (n.is_fttr_onu) {
				var uniStr = (n.fttr_unis || []).map(function(u) {
					return 'UNI' + u.port + ':' + (u.link ? ((u.speed_mbps || 1000) + 'M') : '未连');
				}).join(' | ');
				detailLine = '光距: ' + (n.distance_m != null ? (n.distance_m + 'm') : '-') +
					' · OLT回光: ' + (n.olt_rx_dbm != null ? (Number(n.olt_rx_dbm).toFixed(1) + 'dBm') : '-') +
					(uniStr ? (' · ' + uniStr) : '');
			} else if (n.role === 'master') {
				detailLine = '纯有线主控 AC 模式（本机无线不纳入 Mesh 覆写）';
			} else if (isExtAp && (!n.radios || !n.radios.length)) {
				detailLine = '通用 L2 识别纳管 · 协议扩展接口已预留' +
					(n.backhaul_port ? ('（' + (n.link_port_shared ? '经 ' : '上联 ') + n.backhaul_port + (n.link_port_shared ? ' 共享口' : '') + ' · NPU 0x0b 漫游快转）') : '（NPU 0x0b 漫游快转）');
			} else {
				detailLine = (n.radios || []).map(function(r) {
					var bTag = (r.subband === '5gh') ? '5G-H' : ((r.subband === '5gl') ? '5G-L' : String(r.band || '2g').toUpperCase());
					return bTag + ': ' + (r.disabled ? '已关闭' : ('CH ' + r.channel + ' · ' + r.htmode + ' · ' + r.txpower + 'dBm'));
				}).join('  |  ') || '等待节点上报无线射频能力...';
			}

			var ledStatus = (!n.is_fttr_onu && (n.light_state === 1 || n.light_state === 0)) ?
				(' · 面板灯: ' + (n.light_state === 1 ? '常亮' : '已关')) : '';

			var actions = [];
			if (n.is_fttr_onu) {
				actions.push(E('button', { 'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-primary', 'click': function() { self.openNodeEditor(n, overrides[nidKey], container); } }, '修改房间别名'));
				actions.push(E('button', {
					'class': 'zmesh-btn zmesh-btn-sm',
					'click': function() {
						if (!window.confirm('确认通过 OMCI 重启 FTTR 从光猫 [' + dispName + ']？'))
							return;
						self.sendNodeCmd(n, 'reboot_onu', '重启从光猫 ' + dispName, container);
					}
				}, '重启从光猫'));
				actions.push(E('button', {
					'class': 'zmesh-btn zmesh-btn-sm' + (n.blocked ? '' : ' zmesh-btn-danger'),
					'click': function() {
						var cmd = n.blocked ? 'unisolate_onu' : 'isolate_onu';
						var actName = n.blocked ? '恢复从光猫光路' : '隔离从光猫光路';
						if (!n.blocked && !window.confirm('确认隔离从光猫 [' + dispName + '] 的下行光路？'))
							return;
						self.sendNodeCmd(n, cmd, actName + ' ' + dispName, container);
					}
				}, n.blocked ? '恢复光路' : '光路隔离'));
				actions.push(E('a', { 'class': 'zmesh-btn zmesh-btn-sm', 'href': L.url('admin/network/zte-fttr') }, '光路详情'));
				actions.push(E('button', {
					'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-danger',
					'click': function() {
						var isOn = (n.online !== false);
						var tip = '确认删除 FTTR 从光猫 [' + dispName + '] 的别名与登记记录？' +
							(isOn ? '\n提示：该从光猫当前在线，若光纤未拔出将会被 OLT 自动重新发现。' : '');
						if (!window.confirm(tip))
							return;
						self.sendNodeCmd(n, 'remove_node', '删除从光猫 ' + dispName, container);
					}
				}, '删除节点'));
			} else if (isExtAp) {
				actions.push(E('button', { 'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-primary', 'click': function() { self.openNodeEditor(n, overrides[nidKey], container); } }, '修改房间别名'));
				if (nodeAdminUrl)
					actions.push(E('a', { 'class': 'zmesh-btn zmesh-btn-sm', 'href': nodeAdminUrl, 'target': '_blank', 'rel': 'noopener' }, '打开原厂后台'));
				if (!isLocal) {
					actions.push(E('button', {
						'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-danger',
						'click': function() {
							if (!window.confirm('确认移除通用 L2 纳管节点 [' + dispName + ']？移除后可随时在总览页邻居表中重新纳入拓扑。'))
								return;
							self.sendNodeCmd(n, 'remove_node', '删除通用 L2 节点 ' + dispName, container);
						}
					}, '删除节点'));
				}
			} else if (isTpEasyMesh) {
				actions.push(E('button', { 'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-primary', 'click': function() { self.openNodeEditor(n, overrides[nidKey], container); } }, '射频(0x8006)与别名'));
				if (n.vendor === 'TP-Link')
					actions.push(E('span', { 'class': 'zmesh-pill muted', 'title': 'TP-Link 原厂易展子路由入网后固件默认关闭独立 Web 后台（返回 HTTP 403），由主路由统一管控' }, '原厂后台已托管(403)'));
				else if (nodeAdminUrl)
					actions.push(E('a', { 'class': 'zmesh-btn zmesh-btn-sm', 'href': nodeAdminUrl, 'target': '_blank', 'rel': 'noopener' }, '打开原厂后台'));
				if (!isLocal) {
					actions.push(E('button', {
						'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-danger',
						'click': function() {
							if (!window.confirm('确认移除易展 / EasyMesh 子路由 [' + dispName + '] 及其自动热同步白名单记录？移除后该设备必须重新按机身易展/WPS 键才能再次入网。'))
								return;
							self.sendNodeCmd(n, 'remove_node', '删除易展子路由 ' + dispName, container);
						}
					}, '删除节点'));
				}
			} else {
				actions.push(E('button', { 'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-primary', 'click': function() { self.openNodeEditor(n, overrides[nidKey], container); } }, '射频与别名'));
				actions.push(E('button', { 'class': 'zmesh-btn zmesh-btn-sm', 'click': function() { self.sendNodeCmd(n, 'led_on', '开启面板指示灯 (' + dispName + ')', container); } }, '开灯'));
				actions.push(E('button', { 'class': 'zmesh-btn zmesh-btn-sm', 'click': function() { self.sendNodeCmd(n, 'led_off', '关闭面板指示灯 (' + dispName + ')', container); } }, '夜间关灯'));
				actions.push(E('button', { 'class': 'zmesh-btn zmesh-btn-sm', 'click': function() { self.sendNodeCmd(n, 'locate', '面板灯闪烁定位 (' + dispName + ')', container); } }, '闪灯定位'));
				if (nodeAdminUrl)
					actions.push(E('a', { 'class': 'zmesh-btn zmesh-btn-sm', 'href': nodeAdminUrl, 'target': '_blank', 'rel': 'noopener' }, isOem ? '打开原厂后台' : '打开后台'));
				if (!isLocal) {
					actions.push(E('button', {
						'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-danger',
						'click': function() {
							if (!window.confirm('确认远程重启子路由 [' + dispName + ']？该节点下挂终端将短暂断连。'))
								return;
							self.sendNodeCmd(n, 'reboot', '重启子路由 ' + dispName, container);
						}
					}, '重启节点'));
					actions.push(E('button', {
						'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-danger',
						'click': function() {
							var isOn = (n.online !== false);
							var tip = isOn ?
								('确认从节点列表删除 [' + dispName + '] 及其授权白名单/别名/射频记录？\n提示：删除后将同步吊销 1905 免按重连白名单。') :
								('确认删除离线节点 [' + dispName + '] 及其授权白名单/别名/射频记录？');
							if (!window.confirm(tip))
								return;
							self.sendNodeCmd(n, 'remove_node', '删除节点 ' + dispName, container);
						}
					}, '删除节点'));
				}
			}

			var artUrl = api.routerArtUrl(n);
			return E('div', { 'class': 'zmesh-node-card' }, [
				E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;' }, [
					E('div', { 'style': 'display:flex;align-items:center;gap:8px;min-width:0;' }, [
						artUrl ? E('img', {
							'src': artUrl, 'alt': '', 'loading': 'lazy',
							'onerror': function() { this.style.display = 'none'; },
							'style': 'width:36px;height:36px;object-fit:contain;border:1px solid var(--zmesh-border);border-radius:8px;background:#fff;padding:2px;flex:none;'
						}) : '',
						E('strong', { 'style': 'font-size:14.5px;' }, dispName)
					]),
					E('div', { 'style': 'display:flex;gap:5px;flex-wrap:wrap;' }, badges)
				]),
				E('div', { 'class': 'zmesh-sub' },
					'型号: ' + (n.oem_name || n.model || '-') +
					' · 地址: ' + (n.is_fttr_onu ? ('SN ' + (n.fttr_sn || '-')) : (n.ip || '-')) +
					(n.fttr_parent_sn ? (' · 上联从光猫: ' + n.fttr_parent_sn) : '') +
					ledStatus),
				E('div', { 'style': 'font-size:12.2px;font-family:var(--zmesh-mono);' }, detailLine),
				E('div', { 'style': 'display:flex;gap:6px;flex-wrap:wrap;margin-top:4px;' }, actions)
			]);
		});

		return E('div', { 'class': 'zmesh-root' }, [
			E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, '本机、多品牌子路由（ZWRT / 中兴 / TP-Link 易展 / 通用 L2 节点）与 FTTR 从光猫统一管理'),
						E('div', { 'class': 'zmesh-sub' }, '按节点协议能力自动适配管控动作：支持 0x8006 跨品牌射频信道/功率调控、中兴 00:19:C6 面板灯与重启、通用 L2 拓扑纳管（扩展接口已预留）及 FTTR 光路管控')
					])
				]),
				E('div', { 'class': 'zmesh-node-grid' }, cards)
			])
		]);
	},

	render: function(res) {
		var container = E('div');
		dom.content(container, this.renderBody(res, container));
		return container;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
