'use strict';
'require view';
'require dom';
'require ui';
'require zte-mesh.api as api';

var WEEK_LABELS = [
	{ d: '1', t: '一' },
	{ d: '2', t: '二' },
	{ d: '3', t: '三' },
	{ d: '4', t: '四' },
	{ d: '5', t: '五' },
	{ d: '6', t: '六' },
	{ d: '0', t: '日' }
];

return view.extend({
	load: function() {
		api.ensureCss();
		return Promise.all([ api.getConfig(), api.getDashboard() ]);
	},

	render: function(res) {
		var cfg = res[0] || {};
		var dash = res[1] || {};
		var nodes = dash.nodes || [];
		var protos = dash.protocols || {};
		var fttr = dash.fttr || null;
		var isAgent = (dash.role === 'agent');
		var disAttr = isAgent ? 'disabled' : null;

		var r11 = E('input', { 'type': 'checkbox', 'checked': cfg.ieee80211r !== false ? 'checked' : null, 'disabled': disAttr });
		var mdIn = E('input', { 'class': 'zmesh-input', 'value': cfg.mobility_domain || '4f57', 'maxlength': '4', 'disabled': disAttr });
		var ftDsSel = E('select', { 'class': 'zmesh-select', 'disabled': disAttr }, [
			E('option', { 'value': '0', 'selected': !cfg.ft_over_ds ? 'selected' : null }, 'FT-over-Air 空中快速切换（默认，含 FT-SAE 跨节点自动派生密钥）'),
			E('option', { 'value': '1', 'selected': cfg.ft_over_ds ? 'selected' : null }, 'FT-over-DS 分布式系统切换')
		]);
		var k11 = E('input', { 'type': 'checkbox', 'checked': cfg.ieee80211k !== false ? 'checked' : null, 'disabled': disAttr });
		var v11 = E('input', { 'type': 'checkbox', 'checked': cfg.ieee80211v !== false ? 'checked' : null, 'disabled': disAttr });
		var bandSteerChk = E('input', { 'type': 'checkbox', 'checked': cfg.band_steer !== false ? 'checked' : null, 'disabled': disAttr });
		var rssi2gIn = E('input', { 'class': 'zmesh-input', 'type': 'number', 'min': '-95', 'max': '-40', 'value': String(cfg.roam_rssi_2g || -78), 'disabled': disAttr });
		var rssi5gIn = E('input', { 'class': 'zmesh-input', 'type': 'number', 'min': '-95', 'max': '-40', 'value': String(cfg.roam_rssi_5g || cfg.rssi_steer_threshold || -74), 'disabled': disAttr });
		var roamForceChk = E('input', { 'type': 'checkbox', 'checked': cfg.roam_force ? 'checked' : null, 'disabled': disAttr });
		var beaconIntIn = E('input', { 'class': 'zmesh-input', 'type': 'number', 'min': '40', 'max': '1000', 'value': String(cfg.beacon_interval || 100), 'disabled': disAttr });

		var bhModeSel = E('select', { 'class': 'zmesh-select', 'disabled': disAttr }, [
			E('option', { 'value': 'auto', 'selected': cfg.backhaul_mode !== 'wired' && cfg.backhaul_mode !== 'wireless' ? 'selected' : null }, 'FTTR 光纤 / 有线优先，断纤自动无缝热切无线回程（<100ms 热备防环）'),
			E('option', { 'value': 'wired', 'selected': cfg.backhaul_mode === 'wired' ? 'selected' : null }, '仅使用有线 / FTTR 光纤回程（关闭无线回程接口）'),
			E('option', { 'value': 'wireless', 'selected': cfg.backhaul_mode === 'wireless' ? 'selected' : null }, '强制保持无线回程 (802.11s / 4-Addr WDS / MWDS)')
		]);
		var bhChSel = E('select', { 'class': 'zmesh-select', 'disabled': disAttr },
			[ '36', '40', '44', '48', '149', '153', '157', '161' ].map(function(c) {
				return E('option', { 'value': c, 'selected': String(cfg.backhaul_channel || '36') === c ? 'selected' : null }, '5G 非 DFS 信道 ' + c);
			}));
		var meshIdIn = E('input', { 'class': 'zmesh-input', 'value': cfg.mesh_id || 'ZWRT-11S-BACKHAUL', 'disabled': disAttr });
		var meshKeyIn = E('input', { 'class': 'zmesh-input', 'type': 'password', 'value': cfg.mesh_key || '', 'placeholder': '8~63 位密钥，留空保持原随机高强度密钥', 'disabled': disAttr });
		var meshRssiIn = E('input', { 'class': 'zmesh-input', 'type': 'number', 'min': '-95', 'max': '-40', 'value': String(cfg.mesh_rssi_threshold || -78), 'disabled': disAttr });
		var woeChk = E('input', { 'type': 'checkbox', 'checked': cfg.woe_offload !== false ? 'checked' : null, 'disabled': disAttr });
		var marketSignIn = E('input', { 'class': 'zmesh-input', 'value': cfg.market_sign || '8000', 'maxlength': '16', 'disabled': disAttr });
		var meshV2Chk = E('input', { 'type': 'checkbox', 'checked': cfg.mesh_v2 ? 'checked' : null, 'disabled': disAttr });
		var wpsGateChk = E('input', { 'type': 'checkbox', 'checked': cfg.wps_gate_1905 !== false ? 'checked' : null, 'disabled': disAttr });

		var timerState = (Array.isArray(cfg.timers) ? cfg.timers : []).map(function(t) {
			return {
				enabled: t.enabled !== false,
				scope: (t.scope === 'guest') ? 'guest' : 'all',
				start: t.start || '23:30',
				end: t.end || '06:30',
				days: t.days || '0,1,2,3,4,5,6'
			};
		});
		var timerHost = E('div');
		var addTimerBtn = E('button', {
			'class': 'zmesh-btn zmesh-btn-sm',
			'type': 'button',
			'disabled': disAttr,
			'click': function() {
				if (timerState.length >= 8) {
					ui.addNotification(null, E('p', {}, '定时规则最多支持 8 条'), 'warning');
					return;
				}
				timerState.push({ enabled: true, scope: 'all', start: '23:30', end: '06:30', days: '0,1,2,3,4,5,6' });
				renderTimers();
			}
		}, '+ 添加定时规则');

		function renderTimers() {
			if (!timerState.length) {
				dom.content(timerHost, E('div', { 'class': 'zmesh-sub' },
					'暂未配置 Wi-Fi 定时静音规则（定时休眠期间仅关闭前传 AP / 访客网络，自动保持无线回程与光纤/有线回程不断连，且在未完成 NTP 校时前绝不误触发）。'));
				return;
			}
			var rows = timerState.map(function(tr, idx) {
				var daySet = {};
				String(tr.days || '').split(',').forEach(function(x) {
					if (x !== '')
						daySet[x.trim()] = true;
				});
				var dayBoxes = WEEK_LABELS.map(function(wl) {
					var chk = E('input', {
						'type': 'checkbox',
						'checked': daySet[wl.d] ? 'checked' : null,
						'disabled': disAttr,
						'change': function() {
							if (this.checked)
								daySet[wl.d] = true;
							else
								delete daySet[wl.d];
							tr.days = Object.keys(daySet).join(',');
						}
					});
					return E('label', { 'class': 'zmesh-day' }, [ chk, wl.t ]);
				});
				return E('tr', {}, [
					E('td', {}, E('input', { 'type': 'checkbox', 'checked': tr.enabled ? 'checked' : null, 'disabled': disAttr, 'change': function() { tr.enabled = this.checked; } })),
					E('td', {}, E('select', { 'class': 'zmesh-select zmesh-select-sm', 'disabled': disAttr, 'change': function() { tr.scope = this.value; } }, [
						E('option', { 'value': 'all', 'selected': tr.scope !== 'guest' ? 'selected' : null }, '全网前传 Wi-Fi'),
						E('option', { 'value': 'guest', 'selected': tr.scope === 'guest' ? 'selected' : null }, '仅访客 Wi-Fi')
					])),
					E('td', {}, E('input', { 'class': 'zmesh-input zmesh-input-sm', 'type': 'time', 'value': tr.start, 'disabled': disAttr, 'change': function() { tr.start = this.value; } })),
					E('td', {}, E('input', { 'class': 'zmesh-input zmesh-input-sm', 'type': 'time', 'value': tr.end, 'disabled': disAttr, 'change': function() { tr.end = this.value; } })),
					E('td', {}, E('div', { 'class': 'zmesh-days' }, dayBoxes)),
					E('td', {}, !isAgent ? E('button', { 'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-danger', 'type': 'button', 'click': function() { timerState.splice(idx, 1); renderTimers(); } }, '删除') : '-')
				]);
			});
			dom.content(timerHost, E('div', { 'class': 'zmesh-table-wrap' }, [
				E('table', { 'class': 'zmesh-table' }, [
					E('thead', {}, E('tr', {}, [
						E('th', {}, '启用'),
						E('th', {}, '静音范围'),
						E('th', {}, '关闭时间'),
						E('th', {}, '恢复时间'),
						E('th', {}, '重复星期'),
						E('th', {}, '操作')
					])),
					E('tbody', {}, rows)
				])
			]));
		}
		renderTimers();

		var aclModeSel = E('select', { 'class': 'zmesh-select', 'disabled': disAttr }, [
			E('option', { 'value': 'disabled', 'selected': cfg.acl_mode !== 'deny' && cfg.acl_mode !== 'allow' ? 'selected' : null }, '关闭 MAC 访问控制'),
			E('option', { 'value': 'deny', 'selected': cfg.acl_mode === 'deny' ? 'selected' : null }, '黑名单模式（禁止列表内终端连入全网任一节点并立即踢下线）'),
			E('option', { 'value': 'allow', 'selected': cfg.acl_mode === 'allow' ? 'selected' : null }, '白名单模式（仅允许列表内终端接入 Wi-Fi）')
		]);
		var aclMacs = Array.isArray(cfg.acl_macs) ? cfg.acl_macs.slice() : [];
		var aclTagsHost = E('div');
		var macManualIn = E('input', { 'class': 'zmesh-input', 'placeholder': '输入终端 MAC，如 AA:BB:CC:DD:EE:FF', 'disabled': disAttr });

		var onlineClientOpts = [ E('option', { 'value': '' }, '从当前在线无线终端快速选取...') ];
		var seenCli = {};
		nodes.forEach(function(n) {
			(n.clients || []).forEach(function(c) {
				var m = String(c.mac || '').toLowerCase();
				if (m && !seenCli[m]) {
					seenCli[m] = true;
					onlineClientOpts.push(E('option', { 'value': m }, m + ' (' + (n.alias || n.hostname || n.node_id) + ')'));
				}
			});
		});
		var onlinePicker = E('select', {
			'class': 'zmesh-select',
			'disabled': disAttr,
			'change': function() {
				if (this.value) {
					addAclMac(this.value);
					this.value = '';
				}
			}
		}, onlineClientOpts);

		function addAclMac(raw) {
			var m = String(raw || '').trim().toLowerCase();
			if (!/^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/.test(m)) {
				ui.addNotification(null, E('p', {}, '请输入合法的 6 字节十六进制 MAC 地址（如 aa:bb:cc:dd:ee:ff）'), 'warning');
				return;
			}
			if ((parseInt(m.slice(0, 2), 16) & 1) !== 0 || m === '00:00:00:00:00:00') {
				ui.addNotification(null, E('p', {}, '不可添加组播、广播或全零 MAC 地址'), 'warning');
				return;
			}
			if (aclMacs.indexOf(m) >= 0)
				return;
			if (aclMacs.length >= 32) {
				ui.addNotification(null, E('p', {}, 'MAC 访问控制列表最多支持 32 个终端'), 'warning');
				return;
			}
			aclMacs.push(m);
			renderAclTags();
		}

		function renderAclTags() {
			if (!aclMacs.length) {
				dom.content(aclTagsHost, E('div', { 'class': 'zmesh-sub' },
					'当前列表为空。全网统一生效（含 ZWRT 子节点 hostapd/mtwifi 过滤及 IEEE 1905.1 0x8017 关联封禁/解封）。'));
				return;
			}
			dom.content(aclTagsHost, E('div', { 'class': 'zmesh-mac-tags' }, aclMacs.map(function(m, idx) {
				return E('span', { 'class': 'zmesh-mac-tag' }, [
					E('span', {}, m),
					!isAgent ? E('button', {
						'class': 'zmesh-btn zmesh-btn-sm',
						'type': 'button',
						'style': 'padding:0 5px;border:none;background:transparent;color:var(--zmesh-err);',
						'click': function() { aclMacs.splice(idx, 1); renderAclTags(); }
					}, '×') : ''
				]);
			})));
		}
		renderAclTags();

		var vendorRows = (protos.vendor_matrix || []).map(function(v) {
			var tone = v.status === 'native' ? 'ok' : (v.status === 'interop' ? 'accent' : (v.status === 'plugin' ? 'purple' : 'muted'));
			var stText = v.status === 'native' ? '原生免后台直连' : (v.status === 'interop' ? '标准协议互通' : (v.status === 'plugin' ? '扩展插件已激活' : 'L2 识别 + 接口已预留'));
			return E('tr', {}, [
				E('td', { 'style': 'font-weight:600;' }, v.vendor),
				E('td', { 'style': 'font-family:var(--zmesh-mono);' }, v.oui),
				E('td', {}, api.pill(tone, stText)),
				E('td', {}, v.note)
			]);
		});

		var halRows = nodes.map(function(n) {
			var r0 = (n.radios && n.radios[0]) || {};
			var drv = String(n.driver || r0.driver || '');
			var accelName = (drv === 'mtwifi') ? 'MTK WARP/WED 硬件加速' : ((drv === 'ath11k' || drv === 'ath12k') ? 'QCA NSS/PPE 硬件加速' : '0-CPU WOE + ZFP');
			var accel = n.is_fttr_onu ?
				('ZX279201 UNI 56 + NPU 硬件转发' + (fttr && fttr.hairpin_active ? ' (Hairpin 已开)' : '')) :
				((r0.woe && r0.woe.supported) ?
					(r0.woe.active ? (accelName + ' 已激活') : ('支持 ' + accelName + ' (当前关闭)')) :
					(n.proto === 'zte-1905' ? '中兴原厂硬件转发栈' :
						(n.proto === 'tplink-easymesh' ? 'TP-Link 易展硬件转发 + NPU 0x0b 协同' :
							(n.proto === 'ext-ap' ? '通用 L2 有线 AP + NPU 0x0b 协同' : '标准软件/驱动栈'))));
			var bhCap = n.is_fttr_onu ?
				'GPON / XGPON OMCI 光回程' :
				(n.proto === 'tplink-easymesh' ? 'IEEE 1905.1 4-Addr Multi-AP + LLDP 有线' :
					(n.proto === 'ext-ap' ? '通用 L2 (LLDP / ARP / FDB · 接口已预留)' :
						(r0.supports_80211s ? '支持 (802.11s SAE + 4-Addr WDS + 有线/FTTR)' :
							(drv === 'mtwifi' ? '支持 (MTK MWDS ApCli + 有线)' :
								(r0.supports_wds ? '支持 (4-addr WDS + 有线/FTTR)' : 'IEEE 1905.1 Multi-AP / 有线')))));
			return E('tr', {}, [
				E('td', {}, n.alias || n.hostname || n.node_id),
				E('td', {}, api.pill('accent', api.protoTag(n))),
				E('td', {}, bhCap),
				E('td', {}, accel)
			]);
		});

		var saveAdvBtn = !isAgent ? E('button', {
			'class': 'zmesh-btn zmesh-btn-primary',
			'click': function() {
				saveAdvBtn.setAttribute('disabled', 'disabled');
				api.saveAdvanced({
					ieee80211r: r11.checked,
					mobility_domain: mdIn.value,
					ft_over_ds: ftDsSel.value === '1',
					ieee80211k: k11.checked,
					ieee80211v: v11.checked,
					band_steer: bandSteerChk.checked,
					roam_rssi_2g: Number(rssi2gIn.value),
					roam_rssi_5g: Number(rssi5gIn.value),
					rssi_steer_threshold: Number(rssi5gIn.value),
					roam_force: roamForceChk.checked,
					beacon_interval: Number(beaconIntIn.value),
					backhaul_mode: bhModeSel.value,
					backhaul_channel: bhChSel.value,
					mesh_id: meshIdIn.value,
					mesh_key: meshKeyIn.value,
					mesh_rssi_threshold: Number(meshRssiIn.value),
					woe_offload: woeChk.checked,
					market_sign: marketSignIn.value,
					mesh_v2: meshV2Chk.checked,
					wps_gate_1905: wpsGateChk.checked,
					acl_mode: aclModeSel.value,
					acl_macs: aclMacs,
					timers: timerState
				}).then(function(r) {
					saveAdvBtn.removeAttribute('disabled');
					if (r && r.ok === false)
						ui.addNotification(null, E('p', {}, r.error), 'danger');
					else
						ui.addNotification(null, E('p', {}, '漫游参数、原厂安全门控、定时计划与 MAC 访问控制已保存并同步'), 'info');
				}).catch(function() {
					saveAdvBtn.removeAttribute('disabled');
				});
			}
		}, '保存高级参数与全网策略') : '';

		/* Sanitized OEM Handshake & Air-Beacon Diagnostic Card (S3-PRE-03) */
		var diagHost = E('div', { 'class': 'zmesh-sub' }, '正在读取脱敏诊断摘要...');
		var sniffBtn = !isAgent ? E('button', {
			'class': 'zmesh-btn zmesh-btn-sm zmesh-btn-primary',
			'type': 'button',
			'click': function() {
				sniffBtn.setAttribute('disabled', 'disabled');
				api.meshAction({ cmd: 'oem_sniff', seconds: 30 }).then(function(r) {
					sniffBtn.removeAttribute('disabled');
					if (r && r.ok === false) {
						ui.addNotification(null, E('p', {}, r.error || '开启嗅探失败'), 'danger');
						return;
					}
					ui.addNotification(null, E('p', {}, '已开启 30 秒原厂 L2 握手与空口 IE 0xDD 脱敏嗅探'), 'info');
					window.setTimeout(loadDiagPanel, 800);
				}).catch(function() {
					sniffBtn.removeAttribute('disabled');
				});
			}
		}, '开启 30s 握手与空口嗅探') : '';

		var refreshDiagBtn = E('button', {
			'class': 'zmesh-btn zmesh-btn-sm',
			'type': 'button',
			'click': function() { loadDiagPanel(); }
		}, '刷新诊断摘要');

		function renderDiagPanel(d) {
			var info = d || {};
			var entries = Array.isArray(info.entries) ? info.entries : [];
			var airList = Array.isArray(info.air_candidates) ? info.air_candidates : [];
			var statusPill = info.active ?
				api.pill('accent', '嗅探采集中 · 剩余 ' + (info.remaining_sec || 0) + ' 秒') :
				api.pill('muted', '待命模式（仅采集协议头摘要，零密钥/零私钥落盘）');

			var frameBlock = entries.length ? E('div', { 'class': 'zmesh-table-wrap', 'style': 'margin-top:10px;' }, [
				E('table', { 'class': 'zmesh-table' }, [
					E('thead', {}, E('tr', {}, [
						E('th', {}, '单调时钟 / 方向'),
						E('th', {}, '对端 MAC'),
						E('th', {}, '协议类型 / CMDU / WSC 步骤'),
						E('th', {}, 'OUI / 脱敏摘要')
					])),
					E('tbody', {}, entries.map(function(e) {
						var protoDesc = String(e.proto || e.ethertype || '-') +
							(e.cmdu_type ? (' · CMDU ' + e.cmdu_type) : '') +
							(e.wsc_step ? (' · ' + e.wsc_step) : '');
						var noteDesc = (e.vendor_oui ? ('[' + e.vendor_oui + '] ') : '') + String(e.note || e.summary || '-');
						return E('tr', {}, [
							E('td', { 'style': 'font-family:var(--zmesh-mono);' }, String(e.ts_mono != null ? (e.ts_mono + 's') : '-') + ' ' + String(e.dir || '')),
							E('td', { 'style': 'font-family:var(--zmesh-mono);' }, String(e.src_mac || e.peer_mac || '-')),
							E('td', { 'style': 'font-family:var(--zmesh-mono);' }, protoDesc),
							E('td', {}, noteDesc)
						]);
					}))
				])
			]) : E('div', { 'class': 'zmesh-sub', 'style': 'margin-top:8px;' }, '暂无近期原厂 L2 / WSC 握手帧记录（点击右上角“开启 30s 握手与空口嗅探”可在配对时捕获报文元数据）。');

			var airBlock = airList.length ? E('div', { 'class': 'zmesh-table-wrap', 'style': 'margin-top:12px;' }, [
				E('table', { 'class': 'zmesh-table' }, [
					E('thead', {}, E('tr', {}, [
						E('th', {}, '空口候选 BSSID'),
						E('th', {}, '识别品牌 / L2 厂商'),
						E('th', {}, '广播 SSID'),
						E('th', {}, '信道 / 信号'),
						E('th', {}, '协议特征')
					])),
					E('tbody', {}, airList.map(function(a) {
						var feat = [ a.candidate_type || a.vendor || '', a.wps_pbc ? 'WPS PBC' : '' ].filter(Boolean).join(' · ') || 'IEEE 802.11 Beacon';
						return E('tr', {}, [
							E('td', { 'style': 'font-family:var(--zmesh-mono);' }, String(a.bssid || '-')),
							E('td', {}, api.pill('purple', String(a.vendor || 'L2'))),
							E('td', {}, String(a.ssid || '(隐藏 SSID)')),
							E('td', { 'style': 'font-family:var(--zmesh-mono);' }, 'CH ' + String(a.channel || a.freq || '-') + (a.signal != null ? (' · ' + a.signal + 'dBm') : '')),
							E('td', {}, feat)
						]);
					}))
				])
			]) : E('div', { 'class': 'zmesh-sub', 'style': 'margin-top:8px;' }, '暂未扫描到处于待配网广播状态的原厂子路由空口信标（支持 TP-Link 易展、标准 EasyMesh 及通用 L2 OUI 信标）。');

			dom.content(diagHost, E('div', {}, [
				E('div', { 'style': 'display:flex;align-items:center;gap:8px;flex-wrap:wrap;' }, [ statusPill ]),
				frameBlock,
				airBlock
			]));
		}

		function loadDiagPanel() {
			return api.getDiag().then(function(d) {
				renderDiagPanel(d);
			}).catch(function() {
				dom.content(diagHost, E('div', { 'class': 'zmesh-sub' }, '无法获取诊断摘要（请确认 zte-meshd 服务正在运行）。'));
			});
		}
		loadDiagPanel();

		return E('div', { 'class': 'zmesh-root' }, [
			isAgent ? E('div', { 'class': 'zmesh-banner' }, [
				E('span', {}, '受控子路由 (Agent) 的漫游、定时与访问控制策略由主路由统一同步下发。')
			]) : '',
			E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, '802.11k/v/r 快速漫游、回程防环与原厂直连安全门控'),
						E('div', { 'class': 'zmesh-sub' }, '已内置 FT-SAE 跨节点密钥自动派生、30 秒防乒乓冷却、1905 陌生设备配网门控及通用 L2 邻居发现')
					])
				]),
				E('div', { 'class': 'zmesh-form' }, [
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '启用 802.11r 快速漫游 (FT)'), r11 ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '移动域 ID (Mobility Domain)'), mdIn ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '802.11r 切换传输方式'), ftDsSel ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '启用 802.11k 邻居报告 (RRM)'), k11 ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '启用 802.11v 弱信号漫游引导'), v11 ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '5G 频段优选引导 (Band Steer)'), bandSteerChk ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '2.4G 漫游引导阈值 (dBm)'), rssi2gIn ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '5G 漫游引导阈值 (dBm)'), rssi5gIn ]),
					E('div', { 'class': 'zmesh-row' }, [
						E('label', {}, '顽固弱信号终端辅助踢除重连'),
						E('label', { 'style': 'font-size:12.5px;color:var(--zmesh-muted);display:flex;align-items:center;gap:6px;' }, [
							roamForceChk,
							' 信号持续低于阈值 8dB 以上且存在多台在线节点时温和触发重关联'
						])
					]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '全局 Beacon 周期 (40~1000 ms)'), beaconIntIn ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '混合回程调度与防环策略'), bhModeSel ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '无线回程锁定非 DFS 信道'), bhChSel ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '802.11s 隐藏回程 Mesh ID'), meshIdIn ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '802.11s 回程 SAE 密钥'), meshKeyIn ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '802.11s 节点接入最低 RSSI'), meshRssiIn ]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '前传 AP 0-CPU WOE 硬件卸载'), woeChk ]),
					E('div', { 'class': 'zmesh-row' }, [
						E('label', {}, '陌生 1905 / 易展设备配网门控'),
						E('label', { 'style': 'font-size:12.5px;color:var(--zmesh-muted);display:flex;align-items:center;gap:6px;' }, [
							wpsGateChk,
							' 未入网的陌生 1905 设备仅在 120s 配对窗口内下发 Wi-Fi 凭据；已授权子路由支持免按 0x000A 热更新（强烈建议保持开启）'
						])
					]),
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '中兴原厂 MarketSign 市场码'), marketSignIn ]),
					E('div', { 'class': 'zmesh-row' }, [
						E('label', {}, '原厂严格市场码校验 (mesh_v2)'),
						E('label', { 'style': 'font-size:12.5px;color:var(--zmesh-muted);display:flex;align-items:center;gap:6px;' }, [
							meshV2Chk,
							' 默认关闭以兼容零售版/运营商版全系中兴原厂子路由'
						])
					])
				])
			]),
			E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, 'Wi-Fi 定时静音计划（支持跨午夜时段）'),
						E('div', { 'class': 'zmesh-sub' }, '适合夜间定时关闭 Wi-Fi 或仅关闭访客网络；无线回程接口保持在线确保次日准时自动唤醒')
					]),
					addTimerBtn
				]),
				timerHost
			]),
			E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, '全网统一 MAC 黑白名单访问控制'),
						E('div', { 'class': 'zmesh-sub' }, '一次配置同步至主路由与所有子路由，防止被封禁终端通过漫游绕过限制')
					])
				]),
				E('div', { 'class': 'zmesh-form', 'style': 'margin-bottom:12px;' }, [
					E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '访问控制模式'), aclModeSel ]),
					!isAgent ? E('div', { 'class': 'zmesh-row' }, [ E('label', {}, '从在线终端一键选取'), onlinePicker ]) : '',
					!isAgent ? E('div', { 'class': 'zmesh-row' }, [
						E('label', {}, '手动添加终端 MAC'),
						E('div', { 'style': 'display:flex;gap:8px;' }, [
							macManualIn,
							E('button', { 'class': 'zmesh-btn', 'type': 'button', 'click': function() { addAclMac(macManualIn.value); macManualIn.value = ''; } }, '添加')
						])
					]) : ''
				]),
				aclTagsHost,
				!isAgent ? E('div', { 'style': 'margin-top:16px;' }, [ saveAdvBtn ]) : ''
			]),
			E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, '多品牌 Mesh 协议架构与六大驱动 HAL 兼容矩阵'),
						E('div', { 'class': 'zmesh-sub' }, '已内置 mt76、ath11k、ath12k、闭源 mtwifi、mac80211-generic 与 fttr-omci 六类驱动后端，原生支持 ZWRT / ZTE 1905 / TP-Link 易展直连，其余品牌支持通用 L2 识别并预留协议插件接口')
					]),
					dash.roam_stats ? api.pill('ok', 'NPU 0x0b 漫游快刷: ' + (dash.roam_stats.events || 0) + ' 次 (FDB ' + (dash.roam_stats.flushed_fdb || 0) + ' / Flow ' + (dash.roam_stats.flushed_flows || 0) + ')') : ''
				]),
				vendorRows.length ? E('div', { 'class': 'zmesh-table-wrap', 'style': 'margin-bottom:14px;' }, [
					E('table', { 'class': 'zmesh-table' }, [
						E('thead', {}, E('tr', {}, [
							E('th', {}, '生态 / 品牌架构'),
							E('th', {}, '协议 OUI / 标识'),
							E('th', {}, '当前支持等级'),
							E('th', {}, '互通能力与免后台直连机制说明')
						])),
						E('tbody', {}, vendorRows)
					])
				]) : '',
				E('div', { 'class': 'zmesh-table-wrap' }, [
					E('table', { 'class': 'zmesh-table' }, [
						E('thead', {}, E('tr', {}, [
							E('th', {}, '当前在线节点'),
							E('th', {}, '协议 / 驱动 HAL'),
							E('th', {}, '回程能力'),
							E('th', {}, 'NPU / WOE / FTTR 硬件协同')
						])),
						E('tbody', {}, halRows)
					])
				])
			]),
			E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, '原厂握手帧与空口信标脱敏诊断'),
						E('div', { 'class': 'zmesh-sub' }, '辅助排查 TP-Link 易展 WSC M1~M8 / 加密回程、中兴 1905 与通用 L2 握手阶段（严格过滤一切 Wi-Fi 密码与会话密钥）')
					]),
					E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap;' }, [ sniffBtn, refreshDiagBtn ])
				]),
				diagHost
			])
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
