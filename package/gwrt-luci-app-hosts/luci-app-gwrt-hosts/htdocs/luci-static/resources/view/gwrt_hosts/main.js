'use strict';
'require view';
'require form';
'require uci';
'require rpc';
'require ui';

var callStatus = rpc.declare({ object: 'luci.gwrt_hosts', method: 'status', expect: { '': {} } });
var callSync = rpc.declare({ object: 'luci.gwrt_hosts', method: 'sync', expect: { '': {} } });
var callApply = rpc.declare({ object: 'luci.gwrt_hosts', method: 'apply', expect: { '': {} } });

function fmtTime(ts) {
	ts = Number(ts || 0);
	if (!ts) return '-';
	var d = new Date(ts * 1000);
	function p(n) { return n < 10 ? '0' + n : '' + n; }
	return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) + ' ' + p(d.getHours()) + ':' + p(d.getMinutes());
}

function statusText(s) {
	s = s || {};
	if (!s.enabled) return '已关闭（hosts 已还原为系统原有内容）';
	if (!s.active) return s.error ? ('已开启，同步失败：' + s.error) : '已开启，等待首次同步';
	return '已开启 · 最近同步 ' + fmtTime(s.synced_at) + ' · ' + (s.entries || 0) + ' 条' + (s.error ? ('（更新失败：' + s.error + '，保留上次结果）') : '');
}

return view.extend({
	load: function() {
		return Promise.all([
			uci.load('gwrt_hosts'),
			callStatus().catch(function() { return {}; })
		]);
	},

	render: function(data) {
		var st = (data && data[1]) || {};
		var statusEl = null;
		var m, s, o;

		if (!uci.get('gwrt_hosts', 'config'))
			uci.add('gwrt_hosts', 'config', 'gwrt_hosts');

		function renderStatus(s) {
			st = s || {};
			if (!statusEl) return;
			statusEl.innerHTML = '';
			statusEl.appendChild(E('div', {}, statusText(st)));
			if (st.source && st.active)
				statusEl.appendChild(E('div', { style: 'font-size:12px;opacity:0.75;word-break:break-all' }, st.source));
			var btn = E('button', {
				'class': 'btn cbi-button cbi-button-action',
				style: 'margin-top:8px',
				disabled: st.enabled ? null : 'disabled'
			}, '立即同步');
			btn.addEventListener('click', function() {
				btn.disabled = true;
				btn.textContent = '同步中…';
				Promise.resolve(callSync()).then(function(res) {
					renderStatus(res);
					ui.addNotification(null, E('p', {}, (res && res.ok) ? 'GitHub Hosts 同步完成' : ('同步失败：' + ((res && res.error) || '未知错误'))), (res && res.ok) ? 'info' : 'error');
				}).catch(function(e) {
					btn.disabled = false;
					btn.textContent = '立即同步';
					ui.addNotification(null, E('p', {}, '同步请求失败：' + e), 'error');
				});
			});
			statusEl.appendChild(btn);
		}

		var self = this;
		function applyNow() {
			return Promise.resolve(callApply()).then(function(res) {
				renderStatus(res);
				ui.addNotification(null, E('p', {},
					(res && res.enabled) ? ((res.ok) ? 'GitHub Hosts 已开启' : ('开启失败：' + (res.error || '未知错误'))) : 'GitHub Hosts 已关闭，hosts 已还原'),
					(res && res.ok) ? 'info' : 'error');
				return res;
			});
		}
		self._applyHosts = applyNow;

		m = new form.Map('gwrt_hosts', 'GitHub Hosts',
			'每周自动同步 GitHub 加速 hosts（来源：ittuann/GitHub-IP-hosts），默认关闭。开启后会每周自动同步，关闭后会停止同步并移除同步条目，保留系统原有 hosts 内容。');

		s = m.section(form.NamedSection, 'config', 'gwrt_hosts');
		s.anonymous = true;
		s.addremove = false;

		o = s.option(form.Flag, 'enabled', '启用 GitHub Hosts',
			'默认关闭；开启后每周自动更新一次。关闭后立即还原为系统原有 hosts（去掉同步条目）。');
		o.default = '0';
		o.rmempty = false;

		o = s.option(form.DummyValue, '_status', '同步状态');
		o.rawhtml = true;
		o.render = function() {
			statusEl = E('div', {});
			renderStatus(st);
			return statusEl;
		};

		return m.render();
	},

	handleSave: function(ev) {
		var self = this;
		return this.super('handleSave', [ev]).then(function() { return self._applyHosts(); });
	}
});
