'use strict';
'require baseclass';
'require rpc';

var callStatus = rpc.declare({
	object: 'luci.usbwan', method: 'status', expect: { '': {} }
});
var callProbe = rpc.declare({
	object: 'luci.usbwan', method: 'probe', expect: { '': {} }
});
var callDiagnose = rpc.declare({
	object: 'luci.usbwan', method: 'diagnose', expect: { '': {} }
});
var callEnable = rpc.declare({
	object: 'luci.usbwan', method: 'enable', params: [ 'ifname', 'metric' ], expect: { '': {} }
});
var callDisable = rpc.declare({
	object: 'luci.usbwan', method: 'disable', expect: { '': {} }
});
var callSelftest = rpc.declare({
	object: 'luci.usbwan', method: 'selftest', expect: { '': {} }
});

function safe(promise) {
	return Promise.resolve(promise).catch(function(err) {
		return { ok: false, error: err && err.message ? err.message : String(err) };
	});
}

return baseclass.extend({
	status: function() { return safe(callStatus()); },
	probe: function() { return safe(callProbe()); },
	diagnose: function() { return safe(callDiagnose()); },
	enable: function(ifname, metric) {
		return safe(callEnable(ifname == null ? '' : String(ifname),
			metric == null ? '' : String(metric)));
	},
	disable: function() { return safe(callDisable()); },
	selftest: function() { return safe(callSelftest()); }
});
