import { select_sample, new_state, update_state, checkpoint_due, public_state, day_key, restore_state, persistent_state, empty_bytes } from 'gwrt.traffic';
let checks = 0;
function check(ok, message) { if (!ok) die('FAIL: ' + message + '\n'); checks++; }
const t = timegm({ year: 2026, mon: 11, mday: 17, hour: 12 });
function sample(n, now, uptime, boot, source) {
	return { now, uptime, boot: boot || 'a', source: source || 'bandix:wan', bytes: { up4: n, down4: n * 2, up6: n * 3, down6: n * 4 }, rates: { up4: 1, down4: 2, up6: 3, down6: 4 }, available: { ipv4: true, ipv6: true } };
}
let snapshot = { ok: true, data: { interfaces: [
	{ ifname: 'br-lan', zone: 'lan', cumulative: { up_v4_bytes: 999999, down_v4_bytes: 999999, up_v6_bytes: 999999, down_v6_bytes: 999999 } },
	{ ifname: 'wan', zone: 'unknown', cumulative: { up_v4_bytes: 10, down_v4_bytes: 20, up_v6_bytes: 30, down_v6_bytes: 40, up_v4_bps: 88888888 }, metrics: { up_v4_bps: 800, down_v4_bps: 1600, up_v6_bps: 2400, down_v6_bps: 3200 } }
] } };
let picked = select_sample(snapshot, { interface: [ { interface: 'wan', l3_device: 'pppoe-wan', device: 'wan', up: true } ] }, t, 100, 'a');
check(picked.source == 'bandix:wan', 'PPPoE physical WAN with unknown zone');
check(picked.bytes.up4 == 10 && picked.bytes.down6 == 40, 'WAN only, do not duplicate LAN');
check(picked.rates.up4 == 100 && picked.rates.down6 == 400, 'metrics bps converted to bytes/s');
snapshot.data.devices = [
	{ mac: 'AA:BB:CC:DD:EE:FF', online: false, cumulative: { up_v4_bytes: 900, down_v4_bytes: 900 } },
	{ mac: 'aa:bb:cc:dd:ee:ff', online: true, cumulative: { up_v4_bytes: 10, down_v4_bytes: 20 } }
];
let device_sample = select_sample(snapshot, { interface: [ { interface: 'wan', device: 'wan' } ] }, t, 100, 'a');
check(length(device_sample.devices) == 1 && device_sample.devices[0].bytes.up4 == 10, 'offline history does not crowd out active device counters');
check(select_sample(null, {}, t, 100, 'a') == null, 'failed snapshot unavailable');
check(select_sample(snapshot, {}, t, 100, 'a') == null, 'unknown-zone entry needs netifd WAN match');
delete snapshot.data.interfaces[1].cumulative.up_v6_bytes;
picked = select_sample(snapshot, { interface: [ { interface: 'wan', device: 'wan' } ] }, t, 100, 'a');
check(picked.available.ipv4 && !picked.available.ipv6, 'missing family stays unavailable');

let s = new_state();
update_state(s, sample(100, t, 100), t);
check(s.totals.up4 == 100 && length(s.daily) == 1 && s.daily[0].bytes.up4 == 0, 'old totals do not fabricate today');
check(checkpoint_due(s, t), 'first valid baseline is persisted');
s.persisted_at = t; s.persisted_boot = 'a'; s.persisted_uptime = 100;
update_state(s, sample(150, t + 5, 105), t + 5);
check(s.daily[0].bytes.up4 == 50 && s.totals.up4 == 150, 'daily delta');
update_state(s, sample(150, t + 10, 110), t + 10);
check(s.daily[0].bytes.up4 == 50, 'same counters do not count twice');
check(!checkpoint_due(s, t + 10), 'no repeated same-day flash checkpoint');
let before = sprintf('%J', s.totals);
update_state(s, null, t + 15);
check(!s.ok && sprintf('%J', s.totals) == before, 'probe failure keeps totals');
check(length(s.history) == 3, 'probe failure does not append fake zeros');
check(public_state(s, t + 100).ok == false, 'stale sampling is not live');
update_state(s, sample(5, t + 20, 120), t + 20);
check(s.totals.up4 == 150, 'counter reset establishes baseline');
update_state(s, sample(15, t + 25, 125), t + 25);
check(s.totals.up4 == 160, 'counter reset continues incrementally');
update_state(s, sample(900, t + 30, 130, 'a', 'bandix:wan2'), t + 30);
check(s.totals.up4 == 160, 'source switch does not double totals');
update_state(s, sample(1, t + 35, 1, 'b', 'bandix:wan2'), t + 35);
check(s.totals.up4 == 160, 'reboot keeps the saved aggregate');
update_state(s, sample(6, t + 40, 6, 'b', 'bandix:wan2'), t + 40);
check(s.totals.up4 == 165, 'reboot new counters resume');

let boundary = timegm({ year: 2026, mon: 11, mday: 18, hour: 0 });
s = new_state();
update_state(s, sample(100, boundary - 5, 100), boundary - 5);
s.persisted_at = boundary - 5; s.persisted_boot = 'a'; s.persisted_uptime = 100;
update_state(s, sample(200, boundary + 5, 110), boundary + 5);
let daily_by_key = {};
for (let item in s.daily) daily_by_key[item.key] = item.bytes;
check(daily_by_key['2026-11-17'].up4 == 50 && daily_by_key['2026-11-18'].up4 == 50, 'midnight delta belongs to both dates');
check(!checkpoint_due(s, boundary + 5), 'midnight preserves the half-hour flash interval');
s.persisted_at = boundary + 5; s.persisted_boot = 'a'; s.persisted_uptime = 110;
check(!checkpoint_due(s, boundary + 6), 'new date is overwritten only once');
let restored = json(sprintf('%J', s));
update_state(restored, sample(210, boundary + 10, 115), boundary + 10);
let restored_daily = {};
for (let item in restored.daily) restored_daily[item.key] = item.bytes;
check(restored_daily['2026-11-18'].up4 == 60, 'checkpoint and previous baseline restore together');
update_state(restored, sample(220, boundary + 3 * 86400, 110 + 3 * 86400 - 5), boundary + 3 * 86400);
check(public_state(restored, boundary + 3 * 86400).daily[1].observed == false && restored.today.up4 == 0, 'multi-day gap stays unobserved and does not fabricate today');

s = new_state(); update_state(s, sample(100, t, 100), t);
check(length(public_state(s, t).periods) == 1, 'short history shows today only');
s.first = t - 370 * 86400; s.coverage_start = s.first;
check(length(public_state(s, t).periods) == 4, 'old enough history shows week/month/year');
s.coverage_start = t - 10 * 86400;
let p = public_state(s, t).periods;
check(length(p) == 2 && p[1].key == 'week', 'month/year remain hidden without history');
check(length(public_state(s, t).daily) == 8, 'daily window keeps today and seven previous dates');
let state_text = sprintf('%J', s);
public_state(s, t); public_state(s, t);
check(sprintf('%J', s) == state_text, 'read-only projection does not mutate persisted state');
let early = new_state();
update_state(early, sample(10, 1000, 10), 1000);
check(!early.first && !checkpoint_due(early, 1000), 'unset clock does not create dates or flash snapshots');
update_state(early, sample(20, t, 20), t);
check(early.first == t && early.daily[0].bytes.up4 == 0, 'NTP jump starts a clean dated baseline');
let odd = new_state();
update_state(odd, sample(100, boundary - 1, 100), boundary - 1);
update_state(odd, sample(101, boundary + 2, 103), boundary + 2);
check(odd.daily[0].bytes.up4 + odd.daily[1].bytes.up4 == 1, 'midnight preserves every byte');
check(odd.today.up4 == odd.daily[1].bytes.up4, 'today agrees with daily record after midnight rounding');
let saved = persistent_state(odd, boundary + 2, 103, 'a');
let recovered = restore_state(json(sprintf('%J', saved)), boundary + 2);
check(recovered.totals.up4 == odd.totals.up4 && length(recovered.daily) == 2, 'persistent state restores totals and daily records');
check(length(recovered.history) == 0 && !saved.history, 'short graph history stays out of flash');
saved.daily = [saved.daily[0], saved.daily[1], saved.daily[1]];
check(length(restore_state(saved, boundary + 2).daily) == 2, 'duplicate persisted dates are normalized');
let v3 = persistent_state(odd, boundary + 2, 103, 'a');
v3.version = 3; delete v3.daily; delete v3.devices;
for (let name in ['totals', 'today', 'week', 'month', 'year']) { delete v3[name].upOther; delete v3[name].downOther; }
delete v3.last.bytes.upOther; delete v3.last.bytes.downOther;
let migrated = restore_state(v3, boundary + 2);
check(migrated.totals.up4 == odd.totals.up4 && migrated.totals.upOther == 0, 'v3 counters migrate without losing totals');
check(migrated.daily[0].bytes.up4 == odd.today.up4, 'v3 today seeds its daily record');

let kernel = new_state();
function kernel_sample(tx, rx, now, uptime) {
 return { now, uptime, boot: 'a', source: 'kernel:wan', available: {ipv4:false,ipv6:false,total:true}, rates: {},
  bytes: {up4:0,down4:0,up6:0,down6:0,upOther:tx,downOther:rx} };
}
update_state(kernel, kernel_sample(100, 200, t, 100), t);
update_state(kernel, kernel_sample(150, 300, t + 5, 105), t + 5);
let kp = public_state(kernel, t + 5);
check(kp.total == 450 && kp.families.ipv4.total == 0 && !kp.families.ipv4.available, 'kernel totals never become fabricated IPv4 counters');
check(kp.unclassified.up == 10 && kp.unclassified.down == 20, 'kernel rates use counter deltas');
check(kernel.today.upOther == 50 && kernel.today.downOther == 100, 'kernel daily totals are recorded separately');
check(kp.daily[0].available.total && !kp.daily[0].available.ipv4 && !kp.daily[0].available.ipv6, 'daily records identify the available counter families');
let kr = restore_state(persistent_state(kernel, t + 5, 105, 'a'), t + 5);
update_state(kr, kernel_sample(175, 350, t + 10, 110), t + 10);
check(public_state(kr,t + 10).total == 525, 'kernel baseline survives a service restart');

let ds = new_state(), mac = 'aa:bb:cc:dd:ee:ff';
let d1 = sample(100,t,100); d1.devices = [{mac,bytes:sample(100,t,100).bytes}];
update_state(ds,d1,t);
let d2 = sample(110,t+5,105); d2.devices = [{mac,bytes:sample(130,t+5,105).bytes}];
update_state(ds,d2,t+5);
let dp = public_state(ds,t+5).devices[mac];
check(dp.today.up4 == 30 && dp.recent.down6 == 120, 'device today and seven-day deltas are recorded');
check(dp.observed_days == 1, 'new device history exposes its actual coverage');
let dr = restore_state(persistent_state(ds,t+5,105,'a'),t+5);
check(public_state(dr,t+5).devices[mac].today.up4 == 30, 'device history survives persistence');
let d3 = sample(120,t+10,110); d3.devices = [{mac,bytes:sample(1,t+10,110).bytes}];
update_state(dr,d3,t+10);
check(public_state(dr,t+10).devices[mac].today.up4 == 30, 'device counter reset keeps its recorded usage');
for (let i=1; i<=10; i++) {
 let now=t+i*86400;
 update_state(ds,sample(100+i,now,100+i*86400),now);
}
check(length(ds.daily)<=8 && length(public_state(ds,t+10*86400).daily)==8, 'daily storage stays bounded to today and seven prior dates');
printf('PASS traffic accounting: %d checks\n', checks);
