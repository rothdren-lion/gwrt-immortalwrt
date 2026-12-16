'use strict';
'require view';
'require dom';
'require poll';
'require ui';
'require zte-mesh.api as api';

return view.extend({
	busy: false,
	refreshSeq: 0,
	pairRemainLocal: 0,

	load: function() {
		api.ensureCss();
		return api.getDashboard();
	},

	showNodeDetailModal: function(node, container) {
		var self = this;
		var aliasInput = E('input', {
			'type': 'text',
			'class': 'zmesh-input zmesh-input-sm',
			'maxlength': '32',
			'value': node.custom_alias || '',
			'placeholder': '默认: ' + (node.alias || node.hostname || node.node_id) + '（留空恢复默认）',
			'style': 'flex:1;min-width:160px;'
		});
		var saveAliasBtn = E('button', {
			'type': 'button',
			'class': 'zmesh-btn zmesh-btn-primary'
		}, '保存别名');
		var doSaveAlias = function() {
			if (saveAliasBtn.disabled)
				return;
			saveAliasBtn.disabled = true;
			saveAliasBtn.textContent = '保存中...';
			api.saveNodeOverride({
				node_id: node.node_id,
				alias: aliasInput.value.trim(),
				alias_only: true
			}).then(function(res) {
				saveAliasBtn.disabled = false;
				saveAliasBtn.textContent = '保存别名';
				if (res && res.ok === false) {
					ui.addNotification(null, E('p', {}, res.error || '保存节点别名失败'), 'danger');
					return;
				}
				ui.hideModal();
				ui.addNotification(null, E('p', {}, '节点别名已更新并同步至节点配置与首页'), 'info');
				if (container)
					self.refresh(container);
			}).catch(function(err) {
				saveAliasBtn.disabled = false;
				saveAliasBtn.textContent = '保存别名';
				ui.addNotification(null, E('p', {}, '保存失败: ' + (err && err.message ? err.message : String(err))), 'danger');
			});
		};
		saveAliasBtn.addEventListener('click', doSaveAlias);
		aliasInput.addEventListener('keydown', function(ev) {
			if (ev.key === 'Enter') {
				ev.preventDefault();
				doSaveAlias();
			}
		});

		var blocks = [
			E('p', { 'class': 'zmesh-sub', 'style': 'margin-top:0;' },
				'原厂型号: ' + (node.oem_name || node.model || '-') +
				' | 协议栈: ' + api.protoTag(node) +
				' | 管理地址: ' + (node.is_fttr_onu ? ('OMCI SN ' + (node.fttr_sn || '-')) : (node.ip || '-'))),
			E('div', { 'style': 'display:flex;align-items:center;gap:8px;flex-wrap:wrap;margin:10px 0 14px;padding:10px 12px;background:var(--zmesh-surface-alt);border:1px solid var(--zmesh-border);border-radius:var(--zmesh-radius-sm);' }, [
				E('span', { 'style': 'font-size:12.5px;font-weight:600;white-space:nowrap;' }, '自定义别名'),
				aliasInput,
				saveAliasBtn
			])
		];

		if (node.is_fttr_onu || (node.onu_rx_dbm !== null && node.onu_rx_dbm !== undefined)) {
			var unis = Array.isArray(node.fttr_unis) ? node.fttr_unis : [];
			var uniRows = unis.map(function(u) {
				return E('tr', {}, [
					E('td', {}, 'UNI ' + u.port),
					E('td', {}, u.link ? api.pill('ok', '已连接') : api.pill('muted', '未插线')),
					E('td', { 'style': 'font-family:var(--zmesh-mono);' }, u.link ? ((u.speed_mbps || 1000) + ' Mbps') : '-'),
					E('td', {}, u.vlan_id ? ('VLAN ' + u.vlan_id) : '透传 (Untagged)')
				]);
			});

			blocks.push(E('div', { 'class': 'zmesh-stats', 'style': 'margin:10px 0;' }, [
				E('div', { 'class': 'zmesh-stat' }, [
					E('div', { 'class': 'zmesh-stat-k' }, 'ONU 接收光功率'),
					E('div', { 'class': 'zmesh-stat-v' }, (node.onu_rx_dbm !== null && node.onu_rx_dbm !== undefined) ? (Number(node.onu_rx_dbm).toFixed(2) + ' dBm') : '-')
				]),
				E('div', { 'class': 'zmesh-stat' }, [
					E('div', { 'class': 'zmesh-stat-k' }, '主网关 OLT 回光'),
					E('div', { 'class': 'zmesh-stat-v' }, (node.olt_rx_dbm !== null && node.olt_rx_dbm !== undefined) ? (Number(node.olt_rx_dbm).toFixed(2) + ' dBm') : '-')
				]),
				E('div', { 'class': 'zmesh-stat' }, [
					E('div', { 'class': 'zmesh-stat-k' }, '光纤测距'),
					E('div', { 'class': 'zmesh-stat-v' }, (node.distance_m !== null && node.distance_m !== undefined) ? (node.distance_m + ' m') : '-')
				])
			]));

			if (unis.length) {
				blocks.push(E('div', { 'class': 'zmesh-table-wrap', 'style': 'margin-bottom:12px;' }, [
					E('table', { 'class': 'zmesh-table' }, [
						E('thead', {}, E('tr', {}, [
							E('th', {}, '从光猫端口'),
							E('th', {}, '链路状态'),
							E('th', {}, '协商速率'),
							E('th', {}, 'VLAN 模式')
						])),
						E('tbody', {}, uniRows)
					])
				]));
			}
		}

		if (!node.is_fttr_onu) {
			var clients = Array.isArray(node.clients) ? node.clients : [];
			var rows = clients.map(function(c) {
				var sig = (c.signal !== null && c.signal !== undefined) ? (c.signal + ' dBm') : '-';
				var spd = api.formatSpeedShort(c.tx_mbps || c.rx_mbps);
				var rate = (c.conn_type === 'wired') ?
					(spd ? ('有线直连 ' + spd) : '有线接入') :
					((c.conn_type === 'lan') ?
						'共享口 (速率/介质未知)' :
						((c.tx_mbps || c.rx_mbps) ? ('↑' + (c.tx_mbps || 0) + ' / ↓' + (c.rx_mbps || 0) + ' Mbps') : 'IEEE 1905.1 上报'));
				var connDesc = (c.conn_type === 'wired') ?
					('有线直连 · ' + (c.ifname || '-')) :
					((c.conn_type === 'lan') ?
						('局域网 · 经 ' + (c.ifname || 'br-lan') + ' (交换机/AP)') :
						((c.band ? (c.band + ' · ') : '') + (c.ifname || 'Wi-Fi')));
				var hostCell = E('span', { 'style': 'display:inline-flex;align-items:center;gap:4px;' }, [
					E('span', {}, c.hostname || c.ip || c.mac || '-')
				]);
				api.decorateOUI(hostCell, c.mac, false);
				return E('tr', {}, [
					E('td', {}, hostCell),
					E('td', { 'style': 'font-family:var(--zmesh-mono);' }, c.ip || '-'),
					E('td', { 'style': 'font-family:var(--zmesh-mono);' }, c.mac || '-'),
					E('td', {}, connDesc),
					E('td', {}, sig),
					E('td', {}, rate)
				]);
			});

			blocks.push(E('div', { 'class': 'zmesh-table-wrap' }, [
				E('table', { 'class': 'zmesh-table' }, [
					E('thead', {}, E('tr', {}, [
						E('th', {}, '终端名称'),
						E('th', {}, 'IP 地址'),
						E('th', {}, 'MAC 地址'),
						E('th', {}, '接入方式'),
						E('th', {}, '信号强度'),
						E('th', {}, '协商速率')
					])),
					E('tbody', {}, rows.length ? rows : [
						E('tr', {}, E('td', { 'colspan': 6, 'style': 'text-align:center;padding:16px;' }, '当前节点暂无关联终端'))
					])
				])
			]));
		}

		var isOemStock = api.isOemStockProto(node.proto);
		var isTpStockRe = (node.role === 'agent' && node.proto === 'tplink-easymesh');
		var isRemovable = (node.role === 'agent' || !!node.is_fttr_onu);
		var nodeUrl = (!node.is_fttr_onu && node.role === 'agent' && !isTpStockRe) ? api.formatHostUrl(node.ip, isOemStock ? '/' : '/cgi-bin/luci/') : '';
		var delBtn = isRemovable ? E('button', {
			'class': 'zmesh-btn zmesh-btn-danger',
			'style': 'margin-right:auto;',
			'click': function() {
				var disp = node.alias || node.hostname || node.node_id;
				var isOn = (node.online !== false);
				var tip = isOn ?
					('确认删除节点 [' + disp + '] 及其配对白名单/别名记录？\n提示：删除后将移出免按键续约名单并断开其无线回程关联。') :
					('确认删除离线节点 [' + disp + '] 及其配对白名单/别名记录？');
				if (!window.confirm(tip))
					return;
				api.meshAction({
					cmd: 'remove_node',
					node_id: node.node_id,
					onu_id: (node.fttr_onu_id !== undefined) ? node.fttr_onu_id : -1
				}).then(function(r) {
					if (r && r.ok === false) {
						ui.addNotification(null, E('p', {}, r.error || '删除节点失败'), 'danger');
						return;
					}
					ui.hideModal();
					ui.addNotification(null, E('p', {}, '已删除节点：' + disp), 'info');
					if (container)
						self.refresh(container);
				});
			}
		}, '删除节点') : '';
		blocks.push(E('div', { 'style': 'margin-top:14px;display:flex;justify-content:flex-end;align-items:center;gap:8px;flex-wrap:wrap;' }, [
			delBtn,
			node.is_fttr_onu ? E('a', { 'class': 'zmesh-btn', 'href': L.url('admin/network/zte-fttr') }, '前往 FTTR 全光组网详情') : '',
			isTpStockRe ? E('span', { 'class': 'zmesh-pill muted', 'title': 'TP-Link 原厂易展子路由入网后固件默认禁用独立 Web 后台（返回 HTTP 403），由主路由统一管控' }, '原厂子路由后台已托管 (固件默认 403)') : '',
			nodeUrl ? E('a', { 'class': 'zmesh-btn', 'href': nodeUrl, 'target': '_blank', 'rel': 'noopener' }, '访问该节点后台 (' + node.ip + ')') : '',
			E('button', { 'class': 'zmesh-btn zmesh-btn-primary', 'click': ui.hideModal }, '关闭')
		]));

		ui.showModal('节点详情 — ' + (node.alias || node.hostname || node.node_id), [
			E('div', { 'class': 'zmesh-modal' }, blocks)
		]);
	},

	triggerWpsPair: function(container, preferRole) {
		var self = this;
		var pref = preferRole || 'auto';
		if (self.busy)
			return;
		self.busy = true;
		api.meshAction({ cmd: 'wps_press', seconds: 120, prefer_role: pref }).then(function(r) {
			self.busy = false;
			if (r && r.ok === false) {
				ui.addNotification(null, E('p', {}, r.error || '无法开启配对窗口'), 'danger');
				return;
			}
			var isSub = (r && r.pair_mode === 'agent_onboard') || pref === 'agent';
			var msg = isSub ?
				'已作为【子路由】开启 120 秒待绑定窗口（本机 LAN DHCP 已静默）。请按住母路由 WPS 键 ≥2 秒（或在母路由网页点配对）。' :
				'已开启 120 秒跨品牌并发配对窗口！无需进原厂后台改中继模式：请按下 TP-Link“易展”键、中兴/ZWRT“Mesh/WPS”键，或插网线接入 LAN 口（其余品牌自动走通用 L2 识别）。';
			ui.addNotification(null, E('p', {}, msg), 'info');
			self.refresh(container);
		}).catch(function() {
			self.busy = false;
		});
	},

	renderPairPanel: function(d, pairRem, container) {
		var self = this;
		if (d.pair_mode === 'agent_onboard') {
			return E('div', { 'class': 'zmesh-banner zmesh-banner-ok' }, [
				E('div', {}, [
					E('strong', {}, '子路由零接触配网搜索中（剩余 '),
					E('strong', { 'id': 'zmesh-wps-rem', 'style': 'font-family:var(--zmesh-mono);' }, String(pairRem)),
					E('strong', {}, ' 秒）'),
					E('div', { 'style': 'margin-top:3px;opacity:0.9;' },
						'正在二层 (0x893A) 搜索上级主路由：绑定成功后本机 192.168.1.1 将自动转为 DHCP 客户端并接入主网（若 60s 未联通自动安全回滚）。')
				]),
				E('button', {
					'class': 'zmesh-btn',
					'click': function() {
						api.meshAction({ cmd: 'stop_pair' }).then(function() { self.refresh(container); });
					}
				}, '提前关闭配对窗口')
			]);
		}

		var prog = Array.isArray(d.pair_progress) ? d.pair_progress : [];
		var maxStep = 1;
		prog.forEach(function(item) {
			var st = Number(item.step || 0);
			if (st > maxStep)
				maxStep = st;
		});

		var stepCls = function(idx) {
			if (maxStep > idx || (idx === 3 && maxStep >= 3))
				return 'zmesh-step zmesh-step-done';
			if (maxStep === idx)
				return 'zmesh-step zmesh-step-active';
			return 'zmesh-step';
		};

		var recentLogs = prog.slice(-4).reverse();

		return E('div', { 'class': 'zmesh-pair-panel' }, [
			E('div', { 'style': 'display:flex;justify-content:space-between;align-items:center;flex-wrap:wrap;gap:8px;' }, [
				E('div', { 'style': 'display:flex;align-items:center;gap:8px;flex-wrap:wrap;' }, [
					E('strong', { 'style': 'font-size:14px;color:var(--zmesh-ok);' }, [
						'跨品牌原厂免后台直连配对开启中（剩余 ',
						E('span', { 'id': 'zmesh-wps-rem', 'style': 'font-family:var(--zmesh-mono);' }, String(pairRem)),
						' 秒）'
					]),
					api.pill('ok', 'WSC M1~M8 + 4-Addr WPS'),
					api.pill('cyan', '通用 L2 识别就绪')
				]),
				E('button', {
					'class': 'zmesh-btn zmesh-btn-sm',
					'click': function() {
						api.meshAction({ cmd: 'stop_pair' }).then(function() { self.refresh(container); });
					}
				}, '提前关闭配对窗口')
			]),
			E('div', { 'class': 'zmesh-stepper' }, [
				E('div', { 'class': stepCls(1) }, '① 发现原厂子路由信标 / M1 请求'),
				E('div', { 'class': stepCls(2) }, '② 加密下发前传 Wi-Fi 与四地址回程'),
				E('div', { 'class': stepCls(3) }, '③ 子路由自动切入 AP/Agent 并上线')
			]),
			E('div', { 'class': 'zmesh-guide-grid' }, [
				E('div', { 'class': 'zmesh-guide-item' }, [
					E('strong', {}, 'TP-Link 普联原厂 (易展)'),
					E('div', { 'class': 'zmesh-sub' }, '无需进后台改模式：直接短按子路由机身“易展”键，或恢复出厂后插网线接主路由 LAN 口。')
				]),
				E('div', { 'class': 'zmesh-guide-item' }, [
					E('strong', {}, '通用 L2 第三方路由（接口已预留）'),
					E('div', { 'class': 'zmesh-sub' }, '通过 LLDP / ARP / FDB / OUI 自动识别小米、华为、华硕等路由；设为有线 AP / 中继后点“纳入拓扑”启用 NPU 漫游快转。')
				]),
				E('div', { 'class': 'zmesh-guide-item' }, [
					E('strong', {}, 'ZTE 中兴原厂子路由'),
					E('div', { 'class': 'zmesh-sub' }, '通电后直接插网线接入 LAN 口，或按住机身 WPS / Mesh 键 ≥2 秒自动完成配网。')
				]),
				E('div', { 'class': 'zmesh-guide-item' }, [
					E('strong', {}, 'ZWRT 刷机子路由'),
					E('div', { 'class': 'zmesh-sub' }, '支持 WAN/LAN 盲插网线自动选主切 DHCP 入网，或按住机身 WPS 键 ≥2 秒无线配网。')
				])
			]),
			recentLogs.length ? E('div', { 'class': 'zmesh-progress-log' },
				recentLogs.map(function(ev) {
					var tone = ev.step >= 3 ? 'ok' : (ev.step < 0 ? 'warn' : 'accent');
					return E('div', { 'style': 'display:flex;align-items:center;gap:7px;flex-wrap:wrap;' }, [
						api.pill(tone, ev.brand || 'Mesh'),
						E('span', {}, ev.msg || ev.stage || '-'),
						ev.mac ? E('span', { 'style': 'font-family:var(--zmesh-mono);color:var(--zmesh-muted);' }, '(' + ev.mac + ')') : ''
					]);
				})
			) : ''
		]);
	},

	renderContent: function(data, container) {
		var self = this;
		var d = data || {};
		var caps = d.wpad_caps || {};
		var isAgent = (d.role === 'agent');
		var isUncfg = (!d.enabled && d.onboard_state === 'unconfigured' && d.role !== 'controller' && d.role !== 'master');
		var pairRem = Number(d.pair_remaining || 0);
		self.pairRemainLocal = pairRem;

		var ctrlUrl = isAgent ? api.formatControllerUrl(d.controller_ip) : '';
		var fttr = d.fttr;
		var neighbors = Array.isArray(d.discovered_neighbors) ? d.discovered_neighbors : [];
		var rogueAlerts = Array.isArray(d.rogue_dhcp_alerts) ? d.rogue_dhcp_alerts : [];
		var needRepairCnt = Number(d.need_re_pair_count || 0);
		var weakOnu = (d.nodes || []).find(function(n) {
			return n.is_fttr_onu && n.online && n.optical_health && n.optical_health.level === 'warn';
		});

		return E('div', { 'class': 'zmesh-root' }, [
			pairRem > 0 ? self.renderPairPanel(d, pairRem, container) : '',

			rogueAlerts.length ? E('div', { 'class': 'zmesh-banner zmesh-banner-err' }, [
				E('div', { 'style': 'display:flex;flex-direction:column;gap:4px;' }, rogueAlerts.map(function(ra) {
					return E('span', {}, '冲突网关 / LAN 口误插告警 [' + (ra.port || 'br-lan') + ' · ' + (ra.vendor || 'OEM') + ' ' + (ra.mac || '') + ']：' + (ra.hint || ('检测到冲突网关 ' + (ra.rogue_ip || ''))));
				}))
			]) : '',

			d.pair_conflict_mac ? E('div', { 'class': 'zmesh-banner zmesh-banner-warn' }, [
				E('span', {}, '多主防冲突提醒：检测到局域网内另一台母路由 (' + d.pair_conflict_mac + ') 也开启了配对。本机已锁定母路由身份不会降级；如需将对方纳管为子路由，请先在对方页面解绑或恢复未配置态。')
			]) : '',

			(fttr && fttr.rogue_alarm) ? E('div', { 'class': 'zmesh-banner zmesh-banner-err' }, [
				E('span', {}, '告警：检测到 FTTR 光路长发光流氓从光猫告警（槽位 #' + fttr.rogue_slot + ' 已自动硬件隔离），请检查光纤尾纤与从光猫状态。'),
				E('a', { 'class': 'zmesh-btn', 'href': L.url('admin/network/zte-fttr') }, '前往 FTTR 光路排障')
			]) : (weakOnu ? E('div', { 'class': 'zmesh-banner zmesh-banner-warn' }, [
				E('span', {}, '光路提醒：从光猫 [' + (weakOnu.alias || weakOnu.fttr_sn) + '] 当前收光 ' + Number(weakOnu.onu_rx_dbm).toFixed(1) + ' dBm 光衰偏大，请检查隐形光纤是否有折弯挤压。'),
				E('a', { 'class': 'zmesh-btn', 'href': L.url('admin/network/zte-fttr') }, '查看光功率 DDM')
			]) : ''),

			(d.sched_mute_all || d.sched_mute_guest || d.guest_remaining_sec > 0) ? E('div', { 'class': 'zmesh-banner zmesh-banner-warn' }, [
				E('span', {},
					d.sched_mute_all ?
						'当前处于【定时静音时段】，全网前传 Wi-Fi 已按计划休眠（802.11s/WDS/有线/FTTR 回程保持在线，到点自动恢复）。' :
						(d.sched_mute_guest ?
							'当前处于【访客网络定时静音时段】，访客 Wi-Fi 已暂停广播。' :
							('访客 Wi-Fi 限时开启中，预计剩余 ' + Math.ceil(d.guest_remaining_sec / 60) + ' 分钟后自动关闭。')))
			]) : '',

			(isAgent || isUncfg) ? E('div', { 'class': 'zmesh-banner' }, [
				E('span', {},
					isAgent ?
						('当前设备处于【受控子路由 Agent】模式，Wi-Fi 与漫游策略由母路由 (' + (d.controller_ip || 'L2-1905') + ') 统一同步；长按机身 WPS ≥8 秒或点击右侧按钮可解绑恢复 192.168.1.1。') :
						'当前设备尚未激活 Mesh（默认静默防误绑）：无物理 WPS 键的主网关可直接点“作为母路由开启并配对”，再去按原厂子路由的易展 / Mesh / WPS 键；若本机当子路由则点“作为子路由接入”。'),
				E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap;' }, [
					isUncfg ? E('button', {
						'class': 'zmesh-btn zmesh-btn-primary',
						'click': function() { self.triggerWpsPair(container, 'controller'); }
					}, '作为母路由开启并配对 (120s)') : '',
					E('button', {
						'class': isUncfg ? 'zmesh-btn' : 'zmesh-btn zmesh-btn-primary',
						'click': function() { self.triggerWpsPair(container, 'agent'); }
					}, '作为子路由接入母路由 (120s)'),
					(isAgent && d.enabled) ? E('button', {
						'class': 'zmesh-btn zmesh-btn-danger',
						'click': function() {
							if (!window.confirm('确认解绑脱离当前 Mesh 集群，并还原绑定前的 192.168.1.1 独立路由与 DHCP 配置？'))
								return;
							self.busy = true;
							api.meshAction({ cmd: 'unbind' }).then(function() {
								self.busy = false;
								ui.addNotification(null, E('p', {}, '已触发解绑还原，设备正切回独立路由 IP (默认 192.168.1.1)'), 'info');
								self.refresh(container);
							}).catch(function() { self.busy = false; });
						}
					}, '解绑恢复独立路由') : '',
					ctrlUrl ? E('a', { 'class': 'zmesh-btn', 'href': ctrlUrl }, '跳转母路由管理页') : ''
				])
			]) : '',

			(caps.present && (!caps.mesh || !caps.sae)) ? E('div', { 'class': 'zmesh-banner zmesh-banner-warn' }, [
				E('span', {}, '提示：当前 wpad 未包含完整 802.11s/SAE 组件，系统将自动使用有线 / FTTR / 4-Addr WDS / IEEE 1905.1 回程。')
			]) : '',

			E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, 'Wi-Fi Mesh 全屋组网总览'),
						E('div', { 'class': 'zmesh-sub' }, '架构模式: ' + api.archLabel(d.arch_mode) + ' · 原厂子路由无需进后台改中继，按机身“易展 / Mesh / WPS”键或重置插线即可直连纳管')
					]),
					(!isAgent && !isUncfg) ? E('div', { 'style': 'display:flex;gap:8px;flex-wrap:wrap;' }, [
						E('button', {
							'class': 'zmesh-btn',
							'click': function() {
								api.meshAction({ cmd: 'sync_all' }).then(function() {
									ui.addNotification(null, E('p', {}, '已触发全网 ZWRT 节点与已注册 1905/易展原厂子路由 (0x000A) 热同步'), 'info');
								});
							}
						}, '一键全网同步'),
						E('button', {
							'class': 'zmesh-btn zmesh-btn-primary',
							'click': function() { self.triggerWpsPair(container, 'controller'); }
						}, '开启多品牌配对 (120s)')
					]) : ''
				]),
				E('div', { 'class': 'zmesh-stats' }, [
					E('div', { 'class': 'zmesh-stat' }, [
						E('div', { 'class': 'zmesh-stat-k' }, '运行状态 / 节点角色'),
						E('div', { 'class': 'zmesh-stat-v' }, (d.enabled ? '运行中' : '待机') + ' · ' + api.roleLabel(d.role))
					]),
					E('div', { 'class': 'zmesh-stat' }, [
						E('div', { 'class': 'zmesh-stat-k' }, '主 Wi-Fi (SSID)'),
						E('div', { 'class': 'zmesh-stat-v' },
							(d.smart_connect === false && d.ssid_5g && d.ssid_5g !== d.ssid) ?
							((d.ssid || '-') + ' / ' + d.ssid_5g + (d.ssid_5gh ? (' / ' + d.ssid_5gh) : '')) :
							((d.ssid || '-') + (d.mlo_enable ? ' · MLO' : '')))
					]),
					E('div', { 'class': 'zmesh-stat' }, [
						E('div', { 'class': 'zmesh-stat-k' }, '在线节点 (含易展/FTTR/通用L2)'),
						E('div', { 'class': 'zmesh-stat-v' }, String(d.online_nodes || 1) + ' 台')
					]),
					E('div', { 'class': 'zmesh-stat' }, [
						E('div', { 'class': 'zmesh-stat-k' }, '全网关联终端'),
						E('div', { 'class': 'zmesh-stat-v' }, String(d.total_clients || 0) + ' 台')
					]),
					(fttr && fttr.hw_ready) ? E('div', { 'class': 'zmesh-stat' }, [
						E('div', { 'class': 'zmesh-stat-k' }, 'FTTR 主光口 (OLT TX)'),
						E('div', { 'class': 'zmesh-stat-v' },
							fttr.laser_on ?
								((fttr.olt_tx_dbm !== null && fttr.olt_tx_dbm !== undefined ? Number(fttr.olt_tx_dbm).toFixed(1) + ' dBm' : '发光正常') + ' · ' + (fttr.online_count || 0) + ' ONU') :
								'激光器已关')
					]) : ''
				])
			]),

			E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, '实时光电一体多品牌 Mesh 拓扑图'),
						E('div', { 'class': 'zmesh-sub' }, '自动识别有线 1G/2.5G/10G、FTTR 光回程与 4-Addr WDS 无线回程信号，与首页 OUI 图标实时联动；点击任意节点查看详情')
					]),
					E('div', { 'style': 'display:flex;gap:6px;flex-wrap:wrap;' }, [
						d.l2_ready ? api.pill('accent', 'IEEE 1905.1 (0x893A) 就绪') : '',
						d.lldp_ready ? api.pill('cyan', 'LLDP (0x88CC) 邻居发现') : '',
						d.woe_offload ? api.pill('ok', '0-CPU WOE + NPU 漫游快刷') : api.pill('warn', '软件转发')
					])
				]),
				E('div', { 'class': 'zmesh-topo-wrap' }, [
					api.renderMeshTopologySvg(d.nodes || [], function(n) { self.showNodeDetailModal(n, container); })
				])
			]),

			neighbors.length ? E('div', { 'class': 'zmesh-card' }, [
				E('div', { 'class': 'zmesh-head' }, [
					E('div', {}, [
						E('h3', { 'class': 'zmesh-title' }, '局域网已发现待纳管原厂路由器 / 普通有线 AP'),
						E('div', { 'class': 'zmesh-sub' }, '未配对的有线中继/普通 AP 仅列于此，不干扰 Mesh 拓扑；支持易展/Mesh 的设备可开启配对后按机身键直连以获取无线终端与漫游管理，或点右侧“纳入拓扑”作通用 L2 节点展示')
					])
				]),
				E('div', { 'class': 'zmesh-table-wrap' }, [
					E('table', { 'class': 'zmesh-table' }, [
						E('thead', {}, E('tr', {}, [
							E('th', {}, '品牌 / 厂商 OUI'),
							E('th', {}, '发现协议 / 端口'),
							E('th', {}, '设备型号'),
							E('th', {}, 'MAC 地址'),
							E('th', {}, '管理 IP'),
							E('th', {}, '操作')
						])),
						E('tbody', {}, neighbors.map(function(nb) {
							var pLabel = (nb.proto === 'lldp') ? 'LLDP 0x88CC' :
								     (nb.proto === 'rogue-lan' ? 'LAN 口误插冲突' :
								     ((nb.proto === 'l2-generic' || nb.proto === 'wired-dhcp') ? '通用 L2 识别' : 'IEEE 1905.1'));
							var pTone = (nb.proto === 'rogue-lan') ? 'err' :
								    ((nb.proto === 'lldp' || nb.proto === 'l2-generic') ? 'cyan' : 'accent');
							var portInfo = (nb.rx_ifname && nb.rx_ifname !== 'br-lan') ? (' · ' + nb.rx_ifname) : '';
							var canAdopt = (nb.proto !== 'rogue-lan' && nb.al_mac && nb.al_mac.indexOf(':') !== -1);
							var artUrl = api.routerArtUrl(nb);
							return E('tr', {}, [
								E('td', {}, api.pill('muted', nb.vendor || 'IEEE-1905')),
								E('td', {}, api.pill(pTone, pLabel + portInfo)),
								E('td', {}, [
									E('div', { 'style': 'display:flex;align-items:center;gap:8px;' }, [
										artUrl ? E('img', {
											'src': artUrl, 'alt': '', 'loading': 'lazy',
											'onerror': function() { this.style.display = 'none'; },
											'style': 'width:30px;height:30px;object-fit:contain;border:1px solid var(--zmesh-border);border-radius:6px;background:#fff;padding:2px;flex:none;'
										}) : '',
										E('div', {}, [
											E('div', {}, nb.model || '-'),
											nb.hint ? E('div', { 'style': 'font-size:11px;opacity:.78;margin-top:2px;' }, nb.hint) : ''
										])
									])
								]),
								E('td', { 'style': 'font-family:var(--zmesh-mono);' }, nb.al_mac || '-'),
								E('td', { 'style': 'font-family:var(--zmesh-mono);' },
									(nb.ip && nb.ip.indexOf('.') !== -1) ?
										E('a', { 'href': 'http://' + nb.ip + '/', 'target': '_blank', 'rel': 'noopener' }, nb.ip) :
										(nb.ip || '-')),
								E('td', {}, canAdopt ? E('button', {
									'class': 'zmesh-btn zmesh-btn-primary',
									'style': 'padding:4px 10px;font-size:12px;',
									'click': function() {
										self.busy = true;
										api.meshAction({
											cmd: 'enroll_ext_ap',
											mac: nb.al_mac,
											vendor: nb.vendor || '',
											model: nb.model || '',
											proto: 'ext-ap'
										}).then(function(res) {
											self.busy = false;
											if (res && res.ok)
												ui.addNotification(null, E('p', {}, '已将 ' + (nb.model || nb.al_mac) + ' 纳入 ZWRT 跨品牌拓扑'), 'info');
											else
												ui.addNotification(null, E('p', {}, '纳入失败：' + (res && res.error ? res.error : '未知错误')), 'warning');
											self.refresh(container);
										}).catch(function() { self.busy = false; });
									}
								}, '纳入拓扑') : api.pill('err', '请先改插或切 AP 模式'))
							]);
						}))
					])
				])
			]) : ''
		]);
	},

	refresh: function(container) {
		if (this.busy)
			return Promise.resolve();
		var self = this;
		var seq = ++this.refreshSeq;
		return api.getDashboard().then(function(d) {
			if (seq === self.refreshSeq && !self.busy)
				dom.content(container, self.renderContent(d, container));
		});
	},

	render: function(data) {
		var container = E('div');
		var self = this;
		dom.content(container, this.renderContent(data, container));
		poll.add(function() { return self.refresh(container); }, 5);

		if (typeof window !== 'undefined') {
			if (window.__zmeshWpsTick) {
				window.clearInterval(window.__zmeshWpsTick);
				window.__zmeshWpsTick = null;
			}
			window.__zmeshWpsTick = window.setInterval(function() {
				if (!document.body || !document.body.contains(container)) {
					window.clearInterval(window.__zmeshWpsTick);
					window.__zmeshWpsTick = null;
					return;
				}
				if (self.pairRemainLocal > 0) {
					self.pairRemainLocal--;
					var el = document.getElementById('zmesh-wps-rem');
					if (el)
						el.textContent = String(self.pairRemainLocal);
				}
			}, 1000);
		}
		return container;
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
