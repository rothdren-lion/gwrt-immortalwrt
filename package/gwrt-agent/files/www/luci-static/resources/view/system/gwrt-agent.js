'use strict';

'require view';
'require rpc';
'require ui';

var callStatus = rpc.declare({
	object: 'gwrt-agent',
	method: 'status',
	expect: { '': {} }
});

var callRecheck = rpc.declare({
	object: 'gwrt-agent',
	method: 'recheck',
	expect: { '': {} }
});

function statusBadge(st) {
	if (!st)
		return E('span', { 'class': 'label' }, '未知');
	if (st.auth === 'rejected')
		return E('span', { 'class': 'label label-danger' }, '需重新绑定');
	return E('span', { 'class': 'label label-success' }, '已绑定 / 凭据有效');
}

return view.extend({
	load: function() {
		return callStatus().catch(function() { return {}; });
	},

	render: function(st) {
		st = st || {};
		var self = this;
		var card = E('div', { 'class': 'cbi-section' });

		function renderCard(data) {
			card.innerHTML = '';
			var rejected = data.auth === 'rejected';
			if (rejected) {
				card.appendChild(E('div', { 'class': 'alert-message warning' }, [
					E('h4', {}, '云端绑定已失效，需要重新绑定'),
					E('p', {}, '路由器上报被云端以 401/403 拒绝（' + (data.auth_reason || 'unknown device or token') +
						'）。自动重试不会恢复绑定，请按下方步骤重新绑定；本地路由器不保存云端账户凭据。')
				]));
			}
			card.appendChild(E('h3', {}, 'GWRT Agent 云端绑定状态'));
			var rows = [
				['当前状态', [ statusBadge(data), ' ' + (rejected ? '云端拒绝本机凭据' : '凭据有效') ]],
				['设备码 (device_id)', (data.device_id || '（尚未生成）')],
				['服务端点', (data.endpoint || '-') + (data.endpoint_ipv6 ? ' / ' + data.endpoint_ipv6 : '')],
				['最近传输', data.transport || '-'],
				['重试信息', rejected ? ('level=' + (data.auth_level || 0) + '，约 ' + (data.auth_retry_in || 0) + ' 秒后自动重试') : '无需重试'],
				['固件', data.firmware || '-'],
				['版本', data.version || '-']
			];
			rows.forEach(function(row) {
				card.appendChild(E('div', { 'class': 'cbi-value' }, [
					E('label', { 'class': 'cbi-value-title' }, row[0]),
					E('div', { 'class': 'cbi-value-field' }, row[1])
				]));
			});
			card.appendChild(E('div', { 'class': 'cbi-value' }, [
				E('div', { 'class': 'cbi-value-field' }, [
					E('div', { 'class': 'btn-group' }, [
						E('button', {
							'class': 'btn cbi-button cbi-button-action',
							'click': function() {
								return callRecheck().then(function(res) {
									return callStatus().then(function(latest) {
										renderCard(latest || res || {});
										if (latest && latest.auth === 'rejected')
											ui.addNotification(null, E('p', {}, '重新注册仍被云端拒绝；请按下方步骤在 App/云端重新绑定。'), 'warning');
										else if (latest && latest.auth === 'ok')
											ui.addNotification(null, E('p', {}, '重新注册成功，云端凭据已恢复。'), 'info');
									});
								}).catch(function(err) {
									ui.addNotification(null, E('p', {}, '操作失败：' + (err.message || String(err))), 'danger');
								});
							}
						}, '立即重试注册'),
						E('button', {
							'class': 'btn cbi-button cbi-button-reset',
							'click': function() {
								return callStatus().then(function(latest) {
									renderCard(latest || {});
								}).catch(function(err) {
									ui.addNotification(null, E('p', {}, '刷新失败：' + (err.message || String(err))), 'danger');
								});
							}
						}, '刷新状态')
					])
				])
			]));
		}

		renderCard(st);

		var guide = E('div', { 'class': 'cbi-section' }, [
			E('h3', {}, '重新绑定引导'),
			E('div', { 'class': 'cbi-value' }, [
				E('div', { 'class': 'cbi-value-field' }, [
					E('ol', {}, [
						E('li', {}, '打开 GWRT App / 云端控制台，选择“添加设备”或“重新绑定设备”。'),
						E('li', {}, [
							'在路由器 SSH 执行 ',
							E('code', {}, 'gwrt-agent pair --qr'),
							' 生成绑定二维码；或执行 ',
							E('code', {}, 'gwrt-agent pair'),
							' 查看设备码/配对码。'
						]),
						E('li', {}, '在 App 中扫描二维码或输入绑定信息，完成云端重新绑定。'),
						E('li', {}, '回到本页点击“刷新状态”或“立即重试注册”。')
					]),
					E('div', { 'class': 'cbi-value-description' },
						'若只是云端暂时不可达，可稍后重试；若云端已删除设备记录，必须先通过 App/云端重新 pair。')
				])
			])
		]);

		return E('div', { 'class': 'cbi-map' }, [
			E('h2', {}, 'GWRT 云端绑定'),
			E('div', { 'class': 'cbi-map-descr' }, '查看 agent 认证状态；认证失败时明确提示需要重新绑定，不再静默重试。'),
			card,
			guide
		]);
	},

	handleSaveApply: null,
	handleSave: null,
	handleReset: null
});
