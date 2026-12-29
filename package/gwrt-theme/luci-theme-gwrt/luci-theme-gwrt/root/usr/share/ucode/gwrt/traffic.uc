// All byte accounting is independent of the browser and of flash writes.
const fields = [ 'up4', 'down4', 'up6', 'down6', 'upOther', 'downOther' ];
export function empty_bytes() { return { up4: 0, down4: 0, up6: 0, down6: 0, upOther: 0, downOther: 0 }; }
function field_family(key) { return index(key, 'Other') >= 0 ? 'total' : index(key, '4') >= 0 ? 'ipv4' : 'ipv6'; }
export function day_key(now) {
	let d = localtime(now);
	return sprintf('%04d-%02d-%02d', d.year, d.mon, d.mday);
}
export function month_key(now) {
	let d = localtime(now);
	return sprintf('%04d-%02d', d.year, d.mon);
}
export function year_key(now) {
	let d = localtime(now);
	return sprintf('%04d', d.year);
}
function midnight(now) {
	let d = localtime(now);
	d.hour = 0; d.min = 0; d.sec = 0;
	return timelocal(d);
}
function month_start(now) {
	let d = localtime(now);
	d.mday = 1; d.hour = 0; d.min = 0; d.sec = 0;
	return timelocal(d);
}
function year_start(now) {
	let d = localtime(now);
	d.mon = 1; d.mday = 1; d.hour = 0; d.min = 0; d.sec = 0;
	return timelocal(d);
}
function valid_number(n) { return (type(n) == 'int' || type(n) == 'double') && n >= 0; }

// Prefer the primary WAN's real/netifd device. PPPoE commonly reports a
// physical "wan" entry with zone "unknown"; never add LAN to the same traffic.
function interface_default_route(item) {
	for (let route in (item?.route || [])) {
		if (type(route) != 'object') continue;
		let target = '' + (route.target ?? ''), mask = +route.mask;
		if ((target == '0.0.0.0' && mask == 0) || (target == '::' && mask == 0) || target == 'default')
			return true;
	}
	return false;
}
export function internet_devices(network) {
	let entries = [], index = 0;
	for (let item in (network?.interface || [])) {
		if (type(item) != 'object' || item.up === false || item.available === false || !interface_default_route(item)) {
			index++;
			continue;
		}
		let metric = +item.metric;
		if (!(metric >= 0)) metric = 0;
		push(entries, { item: item, metric: metric, order: index++ });
	}
	// Stable metric ordering; keep the netifd order for equal metrics.
	for (let i = 0; i < length(entries); i++) {
		for (let j = i + 1; j < length(entries); j++) {
			if (entries[j].metric < entries[i].metric ||
			    (entries[j].metric == entries[i].metric && entries[j].order < entries[i].order)) {
				let swap = entries[i]; entries[i] = entries[j]; entries[j] = swap;
			}
		}
	}
	let out = [], seen = {};
	for (let entry in entries) {
		for (let name in [ entry.item.l3_device, entry.item.device ]) {
			if (type(name) != 'string' || !name || name == 'lo' || name == 'br-lan' || seen[name]) continue;
			seen[name] = 1;
			push(out, name);
		}
	}
	return out;
}
function legacy_wan_devices(network, out, seen) {
	for (let item in (network?.interface || [])) {
		if (type(item) != 'object' || item.interface != 'wan') continue;
		for (let name in [ item.l3_device, item.device ]) {
			if (type(name) != 'string' || !name || name == 'lo' || name == 'br-lan' || seen[name]) continue;
			seen[name] = 1;
			push(out, name);
		}
	}
}
function bandix_has_counters(item) {
	let cumulative = item?.cumulative;
	if (type(cumulative) != 'object') return false;
	for (let key in [ 'up_v4_bytes', 'down_v4_bytes', 'up_v6_bytes', 'down_v6_bytes' ])
		if (valid_number(cumulative[key]) && cumulative[key] > 0) return true;
	return false;
}
export function select_sample(snapshot, network, now, uptime, boot, candidates) {
	let data = snapshot?.ok == true ? snapshot.data : null;
	if (type(data?.interfaces) != 'array') return null;
	let names = [], seen = {};
	if (type(candidates) == 'array') {
		for (let name in candidates)
			if (type(name) == 'string' && name && !seen[name]) { seen[name] = 1; push(names, name); }
	} else {
		let routed = internet_devices(network);
		for (let name in routed)
			if (!seen[name]) { seen[name] = 1; push(names, name); }
		legacy_wan_devices(network, names, seen);
	}
	let selected = null;
	for (let name in names) {
		if (!name || name == 'br-lan' || name == 'lo') continue;
		for (let item in data.interfaces)
			if (item.ifname == name && bandix_has_counters(item)) { selected = item; break; }
		if (selected) break;
	}
	if (!selected && !length(names)) {
		for (let item in data.interfaces) {
			if (item.zone != 'wan' || !item.ifname || !bandix_has_counters(item)) continue;
			if (item.ifname == 'br-lan' || item.ifname == 'lo') continue;
			/* GWRT:PON */
			// A stale zone must not revive a disconnected optical port.
			if (match(item.ifname, /^pon[0-9]*$/)) continue;
			/* /GWRT:PON */
			selected = item;
			break;
		}
	}
	if (!selected) return null;
	let selectedUp = true;
	for (let item in (network?.interface || [])) {
		if (type(item) != 'object' || (item.l3_device != selected.ifname && item.device != selected.ifname)) continue;
		if (item.up === false) selectedUp = false;
		else if (item.up === true) { selectedUp = true; break; }
	}
	let c = selected.cumulative, m = selected.metrics || {}, bytes = empty_bytes(), rates = {}, available = {};
	for (let family in [ '4', '6' ]) {
		let up = c['up_v' + family + '_bytes'], down = c['down_v' + family + '_bytes'];
		available['ipv' + family] = valid_number(up) && valid_number(down);
		if (!available['ipv' + family]) continue;
		bytes['up' + family] = up; bytes['down' + family] = down;
		for (let direction in [ 'up', 'down' ]) {
			let rate = m[direction + '_v' + family + '_bps'];
			rates[direction + family] = valid_number(rate) ? rate / 8.0 : null;
			if (!selectedUp) rates[direction + family] = 0;
		}
	}
	if (!available.ipv4 && !available.ipv6) return null;
	let devices = [], by_mac = {};
	for (let item in (data.devices || [])) {
		if (item.online === false) continue;
		let mac = type(item.mac) == 'string' ? lc(item.mac) : '', c = item.cumulative || {}, counters = empty_bytes(), valid = false;
		if (match(mac, /^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/) == null) continue;
		for (let family in [ '4', '6' ]) {
			let up = c['up_v' + family + '_bytes'], down = c['down_v' + family + '_bytes'];
			if (valid_number(up) && valid_number(down)) {
				valid = true;
				counters['up' + family] = up; counters['down' + family] = down;
			}
		}
		if (!valid) continue;
		let total = 0, previous_total = 0;
		for (let k in fields) { total += counters[k]; previous_total += by_mac[mac]?.bytes[k] ?? 0; }
		if (!by_mac[mac] || total > previous_total) by_mac[mac] = { mac, bytes: counters };
	}
	for (let mac, device in by_mac) push(devices, device);
	return { now, uptime, boot, source: 'bandix:' + selected.ifname, bytes, rates, available, devices };
}

// Daily records, aggregate counters and their baseline are stored on flash.
// Short graph history belongs exclusively to the runtime state in /tmp.
export function week_key(now) {
	let d = localtime(now);
	d.mday -= (d.wday + 6) % 7;
	d.hour = 0; d.min = 0; d.sec = 0;
	return day_key(timelocal(d));
}
function week_start(now) {
	let d = localtime(now);
	d.mday -= (d.wday + 6) % 7;
	d.hour = 0; d.min = 0; d.sec = 0;
	return timelocal(d);
}
function bytes_valid(bytes) {
	if (type(bytes) != 'object') return false;
	for (let k in fields)
		if (!(index(k, 'Other') >= 0 && bytes[k] == null) && !valid_number(bytes[k])) return false;
	return true;
}
function bytes_copy(bytes) {
	let copy = empty_bytes();
	for (let k in fields) copy[k] = bytes[k] ?? 0;
	return copy;
}
export function new_state() {
	return { version: 4, first: 0, coverage_start: 0, totals: empty_bytes(),
		day_key: '', today: empty_bytes(), week_key: '', week: empty_bytes(),
		month_key: '', month: empty_bytes(), year_key: '', year: empty_bytes(),
		daily: [], devices: {}, history: [], last: null, sampled: 0, ok: false,
		persisted_at: 0, persisted_boot: '', persisted_uptime: 0 };
}
function daily_valid(item) {
	return type(item) == 'object' && type(item.key) == 'string' &&
		match(item.key, /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/) != null && bytes_valid(item.bytes);
}
function daily_availability(value) {
	if (type(value) != 'object') return { ipv4: true, ipv6: true, total: false };
	return { ipv4: value.ipv4 == true, ipv6: value.ipv6 == true, total: value.total == true };
}
function daily_copy(list) {
	let out = [];
	if (type(list) != 'array') return out;
	let seen = {};
	for (let item in list)
		if (daily_valid(item)) seen[item.key] = { key: item.key, bytes: bytes_copy(item.bytes), available: daily_availability(item.available) };
	for (let key in sort(keys(seen))) push(out, seen[key]);
	return slice(out, -8);
}
function daily_add(state, key, bytes, ratio, available) {
	if (type(key) != 'string' || !key || !bytes_valid(bytes)) return;
	let found = null;
	for (let item in state.daily)
		if (item.key == key) { found = item; break; }
	if (!found) {
		found = { key, bytes: empty_bytes(), available: daily_availability(available) };
		push(state.daily, found);
	} else if (type(available) == 'object') {
		for (let family in [ 'ipv4', 'ipv6', 'total' ])
			found.available[family] = found.available[family] || available[family] == true;
	}
	for (let k in fields)
		found.bytes[k] += int((bytes[k] ?? 0) * ratio);
	state.daily = daily_copy(state.daily);
}
function daily_delta(state, previous, now, delta, span, available) {
	let previous_key = day_key(previous), current_key = day_key(now);
	if (previous_key == current_key) {
		daily_add(state, current_key, delta, 1, available);
		return;
	}
	if (span <= 0 || span > 120) return;
	let boundary = midnight(now);
	let left = (boundary - previous) * 1.0 / span;
	if (left < 0) left = 0;
	if (left > 1) left = 1;
	let before = empty_bytes(), after = empty_bytes();
	for (let k in fields) {
		after[k] = int((delta[k] ?? 0) * (1 - left));
		before[k] = (delta[k] ?? 0) - after[k];
	}
	daily_add(state, previous_key, before, 1, available);
	daily_add(state, current_key, after, 1, available);
}
function daily_window(state, now) {
	let out = [];
	if (!state.first || now < 1704067200) return out;
	for (let offset = 0; offset < 8; offset++) {
		let d = localtime(now);
		d.mday -= offset;
		let key = day_key(timelocal(d)), found = null;
		for (let item in state.daily)
			if (item.key == key) { found = item; break; }
		push(out, { key, observed: !!found, bytes: found ? bytes_copy(found.bytes) : empty_bytes(),
			available: found ? daily_availability(found.available) : { ipv4: false, ipv6: false, total: false } });
	}
	return out;
}
export function restore_state(raw, now) {
	if ((raw?.version != 1 && raw?.version != 2 && raw?.version != 3 && raw?.version != 4) || !bytes_valid(raw.totals)) return null;
	let state = new_state();
	state.totals = bytes_copy(raw.totals);
	state.first = valid_number(raw.first) ? raw.first : 0;
	state.coverage_start = valid_number(raw.coverage_start) ? raw.coverage_start : state.first;
	if (raw.version == 1) {
		// Keep the previous aggregates and the seven most recent daily records.
		if (now >= 1704067200 && type(raw.days) == 'object') {
			state.day_key = day_key(now); state.week_key = week_key(now);
			state.month_key = month_key(now); state.year_key = year_key(now);
			for (let key, bytes in raw.days)
				if (bytes_valid(bytes)) {
					daily_add(state, key, bytes, 1);
					if (key == state.day_key)
						add_bytes(state.today, bytes, 1);
					if (key >= state.week_key && key <= state.day_key)
						add_bytes(state.week, bytes, 1);
					if (substr(key, 0, 7) == state.month_key && key <= state.day_key)
						add_bytes(state.month, bytes, 1);
					if (substr(key, 0, 4) == state.year_key && key <= state.day_key)
						add_bytes(state.year, bytes, 1);
				}
		}
	} else if (raw.version == 2) {
		if (!bytes_valid(raw.today) || !bytes_valid(raw.week)) return null;
		state.today = bytes_copy(raw.today); state.week = bytes_copy(raw.week);
		state.day_key = type(raw.day_key) == 'string' ? raw.day_key : '';
		state.week_key = type(raw.week_key) == 'string' ? raw.week_key : '';
		// Version 2 did not store monthly/yearly totals. Start their coverage
		// clock at migration so a partial period is never presented as complete.
		state.coverage_start = now;
	} else {
		if (!bytes_valid(raw.today) || !bytes_valid(raw.week) ||
			!bytes_valid(raw.month) || !bytes_valid(raw.year)) return null;
		state.today = bytes_copy(raw.today); state.week = bytes_copy(raw.week);
		state.month = bytes_copy(raw.month); state.year = bytes_copy(raw.year);
		state.day_key = type(raw.day_key) == 'string' ? raw.day_key : '';
		state.week_key = type(raw.week_key) == 'string' ? raw.week_key : '';
		state.month_key = type(raw.month_key) == 'string' ? raw.month_key : '';
		state.year_key = type(raw.year_key) == 'string' ? raw.year_key : '';
		state.daily = daily_copy(raw.daily);
		state.persisted_at = valid_number(raw.persisted_at) ? raw.persisted_at : 0;
		state.persisted_boot = type(raw.persisted_boot) == 'string' ? raw.persisted_boot : '';
		state.persisted_uptime = valid_number(raw.persisted_uptime) ? raw.persisted_uptime : 0;
	}
	if (type(raw.devices) == 'object') {
		let count = 0;
		for (let mac, device in raw.devices) {
			if (count >= 128) break;
			if (match(mac, /^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/) == null ||
				!valid_number(device?.first) || !valid_number(device?.last?.now) ||
				!valid_number(device.last.uptime) || !bytes_valid(device.last.bytes) ||
				type(device.last.boot) != 'string') continue;
			state.devices[mac] = { first: device.first, daily: daily_copy(device.daily),
				last: { now: device.last.now, uptime: device.last.uptime, boot: device.last.boot,
					bytes: bytes_copy(device.last.bytes) } };
			count++;
		}
	}
	if (!length(state.daily) && state.day_key && bytes_valid(state.today))
		daily_add(state, state.day_key, state.today, 1);
	let last = raw.last;
	if (type(last) == 'object' && bytes_valid(last.bytes) && type(last.available) == 'object' &&
		type(last.source) == 'string' && type(last.boot) == 'string' && valid_number(last.now) && valid_number(last.uptime)) {
		state.last = { now: last.now, uptime: last.uptime, boot: last.boot, source: last.source,
			bytes: bytes_copy(last.bytes), available: { ipv4: last.available.ipv4 == true, ipv6: last.available.ipv6 == true, total: last.available.total == true }, rates: {} };
		for (let k in fields) state.last.rates[k] = valid_number(last.rates?.[k]) ? last.rates[k] : null;
	}
	state.sampled = valid_number(raw.sampled) ? raw.sampled : 0;
	state.ok = raw.ok == true;
	if (type(raw.history) == 'array') state.history = slice(raw.history, -60);
	return state;
}
export function persistent_state(state, now, uptime, boot) {
	let last = state.last;
	return { version: 4, first: state.first, coverage_start: state.coverage_start,
		totals: bytes_copy(state.totals), day_key: state.day_key, today: bytes_copy(state.today),
		week_key: state.week_key, week: bytes_copy(state.week),
		month_key: state.month_key, month: bytes_copy(state.month),
		year_key: state.year_key, year: bytes_copy(state.year),
		daily: daily_copy(state.daily), devices: state.devices,
		last: last ? { now: last.now, uptime: last.uptime, boot: last.boot, source: last.source,
			bytes: bytes_copy(last.bytes), available: last.available } : null,
		persisted_at: now, persisted_boot: boot || last?.boot || '',
		persisted_uptime: valid_number(uptime) ? uptime : last?.uptime || 0 };
}
function add_bytes(target, bytes, ratio) {
	for (let k in fields) target[k] += int((bytes[k] ?? 0) * ratio);
}
function daily_intersection(previous, current) {
	return { ipv4: previous?.ipv4 == true && current?.ipv4 == true,
		ipv6: previous?.ipv6 == true && current?.ipv6 == true,
		total: previous?.total == true && current?.total == true };
}
function update_devices(state, sample, now) {
	if (now < 1704067200) return;
	for (let mac, device in state.devices)
		if (now - device.last.now > 7 * 86400) delete state.devices[mac];
	for (let item in (sample.devices || [])) {
		let mac = type(item.mac) == 'string' ? lc(item.mac) : '';
		if (match(mac, /^[0-9a-f]{2}(:[0-9a-f]{2}){5}$/) == null || !bytes_valid(item.bytes)) continue;
		let device = state.devices[mac];
		if (!device) {
			if (length(state.devices) >= 128) continue;
			device = state.devices[mac] = { first: now, daily: [], last: null };
		}
		let previous = device.last, span = previous ? now - previous.now : 0;
		let clock_ok = previous && previous.boot == sample.boot && span > 0 &&
			sample.uptime >= previous.uptime && span - (sample.uptime - previous.uptime) >= -10 && span - (sample.uptime - previous.uptime) <= 10;
		daily_add(device, day_key(now), empty_bytes(), 1);
		if (clock_ok) {
			let delta = empty_bytes();
			for (let k in fields)
				if ((item.bytes[k] ?? 0) >= previous.bytes[k]) delta[k] = (item.bytes[k] ?? 0) - previous.bytes[k];
			daily_delta(device, previous.now, now, delta, span);
		}
		device.last = { now, uptime: sample.uptime, boot: sample.boot, bytes: bytes_copy(item.bytes) };
	}
}
export function update_state(state, sample, now) {
	state.ok = sample != null;
	if (!sample) return state; // A failed probe must not erase any counters.
	update_devices(state, sample, now);
	let prev = state.last, delta = empty_bytes();
	let dated = now >= 1704067200;
	let compatible = prev && prev.source == sample.source && prev.boot == sample.boot && sample.uptime >= prev.uptime;
	if (!state.first && dated) { state.first = now; state.coverage_start = now; }
	let coverage_lost = prev && !compatible;
	if (prev && compatible) {
		for (let family in [ 'ipv4', 'ipv6', 'total' ])
			if (prev.available[family] != sample.available[family]) coverage_lost = true;
		for (let k in fields) {
			let family = field_family(k);
			if (prev.available[family] && sample.available[family] && sample.bytes[k] < prev.bytes[k]) coverage_lost = true;
		}
	}
	if (dated && (coverage_lost || (!prev && state.sampled))) state.coverage_start = now;
	if (!prev && !state.sampled && !state.first) {
		for (let k in fields) state.totals[k] += sample.bytes[k] ?? 0;
	} else if (!prev && !state.sampled) {
		// Adopt existing counter totals once, without fabricating dated usage.
		for (let k in fields) if (!state.totals[k]) state.totals[k] = sample.bytes[k] ?? 0;
	} else if (compatible) {
		for (let k in fields) {
			let family = field_family(k);
			if (!prev.available[family] || !sample.available[family]) continue;
			// A source/counter restart establishes a baseline, never a negative delta.
			if (sample.bytes[k] >= prev.bytes[k]) delta[k] = sample.bytes[k] - prev.bytes[k];
		}
		for (let k in fields) state.totals[k] += delta[k];
	}
	let span = prev ? now - prev.now : 0;
	if (compatible && span > 0)
		for (let k in fields)
			if (!valid_number(sample.rates[k]) && prev.available[field_family(k)] && sample.available[field_family(k)])
				sample.rates[k] = delta[k] / span;
	let monotonic_span = prev ? sample.uptime - prev.uptime : 0;
	let clock_ok = compatible && span > 0 && (span - monotonic_span >= -10 && span - monotonic_span <= 10) && prev.now >= 1704067200;
	if (dated) {
		let key = day_key(now), week = week_key(now), month = month_key(now), year = year_key(now);
		if (state.day_key != key) { state.day_key = key; state.today = empty_bytes(); }
		if (state.week_key != week) { state.week_key = week; state.week = empty_bytes(); }
		if (state.month_key != month) { state.month_key = month; state.month = empty_bytes(); }
		if (state.year_key != year) { state.year_key = year; state.year = empty_bytes(); }
		daily_add(state, key, empty_bytes(), 1, sample.available);
		if (clock_ok) {
			daily_delta(state, prev.now, now, delta, span, daily_intersection(prev.available, sample.available));
			if (day_key(prev.now) == key) add_bytes(state.today, delta, 1);
			else if (span <= 120) add_bytes(state.today, delta, (now - midnight(now)) * 1.0 / span);
			if (week_key(prev.now) == week) add_bytes(state.week, delta, 1);
			else if (span <= 120) add_bytes(state.week, delta, (now - week_start(now)) * 1.0 / span);
			if (month_key(prev.now) == month) add_bytes(state.month, delta, 1);
			else if (span <= 120) add_bytes(state.month, delta, (now - month_start(now)) * 1.0 / span);
			if (year_key(prev.now) == year) add_bytes(state.year, delta, 1);
			else if (span <= 120) add_bytes(state.year, delta, (now - year_start(now)) * 1.0 / span);
		}
		if (prev && (span < 0 || (compatible && !clock_ok) || (span > 120 && day_key(prev.now) != key))) state.coverage_start = now;
	}
	state.last = sample; state.sampled = now;
	push(state.history, { t: now * 1000, ipv4: sample.available.ipv4 ? { up: sample.rates.up4, down: sample.rates.down4 } : null, ipv6: sample.available.ipv6 ? { up: sample.rates.up6, down: sample.rates.down6 } : null,
		total: sample.available.total ? { up: sample.rates.upOther, down: sample.rates.downOther } : null });
	while (length(state.history) > 60) shift(state.history);
	return state;
}
export function checkpoint_due(state, now, uptime, boot) {
	if (!state.first || now < 1704067200 || !state.last) return false;
	if (!state.persisted_at) return true; // Initial baseline or one-time v1 compaction.
	// Use router uptime across wall-clock changes and service restarts.
	let current_uptime = valid_number(uptime) ? uptime : state.last.uptime;
	let current_boot = boot || state.last.boot;
	if (current_boot == state.persisted_boot && current_uptime >= state.persisted_uptime)
		return current_uptime - state.persisted_uptime >= 1800;
	// Across a router reboot use elapsed wall time, or one new-boot interval
	// if the wall clock moved back. A stop/restart never forces a flash write.
	return now >= state.persisted_at ? now - state.persisted_at >= 1800 : current_uptime >= 1800;
}
export function public_state(state, now) {
	let dated = now >= 1704067200, periods = [];
	if (dated && state.first) {
		push(periods, { key: 'today', label: '今天', bytes: state.day_key == day_key(now) ? state.today : empty_bytes() });
		if (now - state.coverage_start >= 7 * 86400 && state.coverage_start <= week_start(now))
			push(periods, { key: 'week', label: '本周', bytes: state.week_key == week_key(now) ? state.week : empty_bytes() });
		if (now - state.coverage_start >= 30 * 86400 && state.coverage_start <= month_start(now))
			push(periods, { key: 'month', label: '本月', bytes: state.month_key == month_key(now) ? state.month : empty_bytes() });
		if (now - state.coverage_start >= 365 * 86400 && state.coverage_start <= year_start(now))
			push(periods, { key: 'year', label: '本年', bytes: state.year_key == year_key(now) ? state.year : empty_bytes() });
	}
	let families = {};
	for (let family in [ '4', '6' ]) {
		let name = 'ipv' + family;
		families[name] = { available: state.last?.available[name] == true, up: state.last?.rates['up' + family], down: state.last?.rates['down' + family], total: state.totals['up' + family] + state.totals['down' + family] };
	}
	let total = 0, devices = {}, daily = daily_window(state, now), recent = empty_bytes(), observed_days = 0;
	for (let k in fields) total += state.totals[k];
	for (let item in slice(daily, 0, 7))
		if (item.observed) { add_bytes(recent, item.bytes, 1); observed_days++; }
	for (let mac, device in state.devices) {
		let window = daily_window(device, now), recent = empty_bytes(), today = empty_bytes(), days = 0;
		for (let i, item in window) {
			if (i >= 7) continue;
			if (!item.observed) continue;
			add_bytes(recent, item.bytes, 1); days++;
			if (item.key == day_key(now)) today = item.bytes;
		}
		devices[mac] = { first: device.first, sampled: device.last.now, today, recent, observed_days: days };
	}
	let unclassified = { available: state.last?.available.total == true, up: state.last?.rates.upOther,
		down: state.last?.rates.downOther, total: state.totals.upOther + state.totals.downOther };
	return { version: 4, ok: state.ok && now - state.sampled <= 20 && now >= state.sampled,
		sampled: state.sampled, first: state.first, source: state.last?.source, families, unclassified, total,
		history: state.history, periods, daily, today_key: day_key(now), recent: { bytes: recent, observed_days },
		devices, persisted_at: state.persisted_at };
}
