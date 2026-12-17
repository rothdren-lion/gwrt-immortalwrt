// SPDX-License-Identifier: GPL-2.0-only

'use strict';
'require fs';
'require form';
'require uci';
'require view';

return view.extend({
	load: function() {
		return Promise.all([
			uci.load('ont_mode'),
			fs.read('/etc/board.json').then(function(data) {
				var ports = [];
				var net;

				try {
					net = (JSON.parse(data) || {}).network || {};
				}
				catch (e) {
					net = {};
				}

				Object.keys(net).forEach(function(key) {
					var section = net[key] || {};
					var sectionPorts = section.ports || [];
					var device = section.device || '';

					sectionPorts.forEach(function(port) {
						if (ports.indexOf(port) < 0)
							ports.push(port);
					});

					if (/^[A-Za-z0-9_]+$/.test(device) &&
					    device.indexOf('pon') !== 0 &&
					    device.indexOf('br-') !== 0 &&
					    ports.indexOf(device) < 0)
						ports.push(device);
				});

				return ports.sort();
			}).catch(function() {
				return [];
			})
		]);
	},

	render: function(data) {
		var portList = data[1] || [];
		var current = uci.get('ont_mode', 'settings', 'wan_port') || 'lan1';
		var m, s, o;

		m = new form.Map('ont_mode', _('ONT Mode'),
			_('Select the uplink mode. Saving rewrites the WAN interface and the br-lan port list and applies immediately. The management address may change when switching modes.'));

		m.readonly = !L.hasViewPermission();

		s = m.section(form.NamedSection, 'settings', 'ont_mode');
		s.anonymous = true;
		s.addremove = false;

		o = s.option(form.ListValue, 'mode', _('Uplink mode'));
		o.default = 'pon';
		o.rmempty = false;
		o.value('pon', _('PON mode (fiber uplink, factory default)'));
		o.value('router', _('Router mode (LAN port as WAN)'));

		o = s.option(form.ListValue, 'wan_port', _('Router mode WAN port'),
			_('Physical port used as WAN in router mode. It is removed from the LAN bridge automatically and returned on switch-back.'));
		o.default = 'lan1';
		o.rmempty = false;
		o.depends('mode', 'router');

		if (portList.indexOf('lan1') < 0)
			portList.push('lan1');
		if (current && portList.indexOf(current) < 0)
			portList.push(current);
		portList.sort();
		portList.forEach(function(port) {
			o.value(port);
		});

		return m.render();
	}
});
