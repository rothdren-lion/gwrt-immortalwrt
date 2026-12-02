import { select_sample, new_state, update_state, checkpoint_due, public_state, restore_state, persistent_state, day_key, week_key } from 'gwrt.traffic';
let checks = 0;
function check(ok, message) { if (!ok) die('FAIL: ' + message + '\n'); checks++; }
const t = timegm({ year: 2026, mon: 11, mday: 17, hour: 12 });
function sample(n, now, uptime, boot, source) {
	return { now, uptime, boot: boot || 'a', source: source || 'bandix:wan', bytes: { up4: n, down4: n * 2, up6: n * 3, down6: n * 4 }, rates: { up4: 1, down4: 2, up6: 3, down6: 4 }, available: { ipv4: true, ipv6: true } };
}
function saved(s, now) { return restore_state(persistent_state(s, now), now); }
let snapshot = { ok: true, data: { interfaces: [
	{ ifname: 'br-lan', zone: 'lan', cumulative: { up_v4_bytes: 999999, down_v4_bytes: 999999, up_v6_bytes: 999999, down_v6_bytes: 999999 } },
	{ ifname: 'wan', zone: 'unknown', cumulative: { up_v4_bytes: 10, down_v4_bytes: 20, up_v6_bytes: 30, down_v6_bytes: 40 }, metrics: { up_v4_bps: 800, down_v4_bps: 1600, up_v6_bps: 2400, down_v6_bps: 3200 } }
] } };
let picked = select_sample(snapshot, { interface: [ { interface: 'wan', l3_device: 'pppoe-wan', device: 'wan', up: true } ] }, t, 100, 'a');
check(picked.source == 'bandix:wan', 'PPPoE physical WAN with unknown zone');
check(picked.bytes.up4 == 10 && picked.bytes.down6 == 40, 'WAN only; do not duplicate LAN');
check(picked.rates.up4 == 100 && picked.rates.down6 == 400, 'bps converted to bytes/s');
check(select_sample(null, {}, t, 100, 'a') == null, 'failed snapshot unavailable');
check(select_sample(snapshot, {}, t, 100, 'a') == null, 'unknown-zone entry needs WAN match');
delete snapshot.data.interfaces[1].cumulative.up_v6_bytes;
picked = select_sample(snapshot, { interface: [ { interface: 'wan', device: 'wan' } ] }, t, 100, 'a');
check(picked.available.ipv4 && !picked.available.ipv6, 'missing family unavailable');
let s = new_state();
update_state(s, sample(100, t, 100), t);
check(s.totals.up4 == 100 && s.today.up4 == 0, 'adopt old totals without fabricating today');
check(checkpoint_due(s, t), 'initial baseline persisted');
s = saved(s, t);
update_state(s, sample(150, t + 5, 105), t + 5);
check(s.today.up4 == 50 && s.week.up4 == 50 && s.totals.up4 == 150, 'day/week/total increment together');
check(s.month.up4 == 50 && s.year.up4 == 50, 'month/year increment with observed usage');
update_state(s, sample(150, t + 10, 110), t + 10);
check(s.today.up4 == 50, 'same counter never counts twice');
check(!checkpoint_due(s, t + 10), 'short service restart does not force flash');
let before = sprintf('%J', s.totals);
update_state(s, null, t + 15);
check(!s.ok && sprintf('%J', s.totals) == before, 'probe failure preserves totals');
check(length(s.history) == 2, 'failed probe adds no fake zeros');
check(!public_state(s, t + 100).ok, 'stale samples marked stale');
update_state(s, sample(5, t + 20, 120), t + 20);
check(s.totals.up4 == 150, 'counter reset establishes baseline');
update_state(s, sample(15, t + 25, 125), t + 25);
check(s.totals.up4 == 160, 'reset counter resumes increments');
update_state(s, sample(900, t + 30, 130, 'a', 'bandix:wan2'), t + 30);
check(s.totals.up4 == 160, 'source switch avoids double counting');
update_state(s, sample(1, t + 35, 1, 'b', 'bandix:wan2'), t + 35);
check(s.totals.up4 == 160, 'reboot retains aggregate');
update_state(s, sample(6, t + 40, 6, 'b', 'bandix:wan2'), t + 40);
check(s.totals.up4 == 165, 'new boot baseline resumes');

s = new_state();update_state(s, sample(100, t, 100), t);s = saved(s, t);
update_state(s, sample(200, t + 1799, 1899), t + 1799);
check(!checkpoint_due(s, t + 1799), 'no flash before 30 minutes');
update_state(s, sample(201, t + 1800, 1900), t + 1800);
check(checkpoint_due(s, t + 1800), 'checkpoint due at 1800 seconds');
s = saved(s, t + 1800);
check(!checkpoint_due(s, t + 1801), 'checkpoint restart stays throttled');
update_state(s, sample(202, t + 3600, 1901), t + 3600);
check(!checkpoint_due(s, t + 3600), 'NTP forward jump cannot force flash');
update_state(s, sample(203, t - 3600, 3700), t - 3600);
check(checkpoint_due(s, t - 3600), 'NTP backward jump cannot stop checkpoints');
s = saved(s, t - 3600);
check(!checkpoint_due(s, t - 3600), 'clock jump checkpoint still throttled');

s = new_state();update_state(s, sample(100, t, 100), t);s = saved(s, t);
update_state(s, sample(150, t + 5, 105), t + 5);
update_state(s, null, t + 1800);
check(checkpoint_due(s, t + 1800, 1900, 'a'), 'failed probe still checkpoints accumulated traffic on router uptime');
let failed_saved = persistent_state(s, t + 1800, 1900, 'a');
s = restore_state(failed_saved, t + 1800);
check(s.totals.up4 == 150 && s.persisted_uptime == 1900, 'failed probe checkpoint retains exact aggregate and actual commit uptime');
check(!checkpoint_due(s, t + 1805, 1905, 'a'), 'restart after failed-probe checkpoint remains throttled');

let boundary = timegm({ year: 2026, mon: 11, mday: 23, hour: 0 });
s = new_state();update_state(s, sample(100, boundary - 5, 100), boundary - 5);
s = saved(s, boundary - 5);
check(week_key(boundary - 5) == '2026-11-16' && week_key(boundary) == '2026-11-23', 'Monday week boundary');
update_state(s, sample(200, boundary + 5, 110), boundary + 5);
check(s.today.up4 == 50 && s.week.up4 == 50, 'midnight/Monday sample apportioned');
check(!checkpoint_due(s, boundary + 5), 'date rollover does not bypass half-hour limit');
let restored = saved(s, boundary + 5);
update_state(restored, sample(210, boundary + 10, 115), boundary + 10);
check(restored.today.up4 == 60 && restored.totals.up4 == 210, 'restore baseline/aggregate without duplicates');
check(length(restored.history) == 1, 'persistent restore never restores graph history');
update_state(restored, sample(220, boundary + 3 * 86400, 110 + 3 * 86400 - 5), boundary + 3 * 86400);
check(restored.today.up4 == 0 && restored.totals.up4 == 220, 'multi-day gap keeps total without inventing daily detail');

let monthBoundary = timegm({ year: 2026, mon: 12, mday: 1, hour: 0 });
s = new_state();update_state(s, sample(100, monthBoundary - 5, 100), monthBoundary - 5);s = saved(s, monthBoundary - 5);
update_state(s, sample(200, monthBoundary + 5, 110), monthBoundary + 5);
check(s.today.up4 == 50 && s.month.up4 == 50, 'month/day boundary apportions the short sample');
check(s.year.up4 == 100 && s.week.up4 == 100, 'year/week periods retain the boundary sample');
s = saved(s, monthBoundary + 5);
update_state(s, sample(300, monthBoundary + 10, 115), monthBoundary + 10);
check(s.month.up4 == 150 && s.year.up4 == 200, 'month/year aggregates survive a restart');

let legacy = {version:1,first:t-10*86400,coverage_start:t-10*86400,totals:{up4:1234,down4:2345,up6:3456,down6:4567},days:{},history:[{t:123}],last:sample(100,t,100),sampled:t,ok:true,persisted_at:t};
legacy.days['2026-11-16']={up4:2,down4:3,up6:4,down6:5};
legacy.days['2026-11-17']={up4:11,down4:12,up6:13,down6:14};
legacy.days['2026-10-01']={up4:999,down4:999,up6:999,down6:999};
s=restore_state(legacy,t);
check(s.version==3 && s.totals.up4==1234 && s.totals.down6==4567, 'v1 migration retains exact dual-stack totals');
check(s.today.up4==11 && s.week.up4==13, 'v1 migration retains current day/week');
check(s.month.up4==13 && s.year.up4==1012, 'v1 migration compacts daily records into month/year');
check(s.days==null && checkpoint_due(s,t), 'v1 detail dropped; one initial compaction');
let compact=persistent_state(s,t);
check(compact.version==3 && compact.days==null && compact.history==null && compact.last.rates==null, 'no daily list/curves/rates on flash');
let field_count=length(keys(compact));
for(let i=0;i<1000;i++){
 let now=t+i*86400;
 update_state(s,sample(100+i,now,100+i*86400),now);
}
compact=persistent_state(s,t+1000*86400);
check(length(keys(compact))==field_count && length(sprintf('%J',compact))<1200, '1000 days still one bounded record');
check(length(s.history)<=60, 'runtime history bounded');
check(restore_state({version:2,totals:{}},t)==null, 'malformed file rejected');
let v2={version:2,first:t-3*86400,coverage_start:t-3*86400,totals:{up4:700,down4:800,up6:900,down6:1000},day_key:day_key(t),today:{up4:7,down4:8,up6:9,down6:10},week_key:week_key(t),week:{up4:17,down4:18,up6:19,down6:20},last:sample(100,t,100),sampled:t,ok:true,persisted_at:t};
s=restore_state(v2,t);
check(s.version==3 && s.totals.up4==700 && s.today.up4==7 && s.week.up4==17, 'v2 migration retains lifetime/day/week values');
check(s.coverage_start==t && s.month.up4==0 && s.year.up4==0 && checkpoint_due(s,t), 'v2 migration starts month/year coverage and compacts immediately');
check(length(public_state(s,t).periods)==1, 'v2 migration hides unobserved week/month/year periods');
let afterV2=persistent_state(s,t);
check(afterV2.version==3 && afterV2.days==null && afterV2.month.up4==0, 'v2 migration persists bounded v3 aggregates');
let early=new_state();update_state(early,sample(10,1000,10),1000);
check(!early.first&&!checkpoint_due(early,1000),'unset clock creates no dates/flash snapshots');
update_state(early,sample(20,t,20),t);
check(early.first==t&&early.today.up4==0&&early.totals.up4==20,'NTP initial correction retains total and starts dated baseline');
s=new_state();update_state(s,sample(100,t,100),t);
check(length(public_state(s,t).periods)==1,'week hidden without enough coverage');
s.coverage_start=t-10*86400;
check(length(public_state(s,t).periods)==2,'week available with coverage');
let unchanged=sprintf('%J',s);public_state(s,t);public_state(s,t);
check(sprintf('%J',s)==unchanged,'page read never mutates state');
printf('PASS traffic r123: %d checks\n', checks);
