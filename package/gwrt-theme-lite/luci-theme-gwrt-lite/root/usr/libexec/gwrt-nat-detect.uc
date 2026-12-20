'use strict';
// STUN NAT behaviour probe used by the GWRT dashboard NAT row.
// Sends standard Binding requests only; no configuration is modified.
import * as socket from 'socket';

const MAGIC = 0x2112a442;
const XOR_COOKIE = sprintf("%c%c%c%c", 0x21, 0x12, 0xa4, 0x42);
const CANDIDATES = [
	{ host: "stun.miwifi.com", port: 3478 },
	{ host: "stun.epygi.com", port: 3478 },
	{ host: "stun.srce.hr", port: 3478 },
	{ host: "stun.aa.net.uk", port: 3478 },
	{ host: "stun.cdnbye.com", port: 3478 },
	{ host: "stun.chat.bilibili.com", port: 3478 },
	{ host: "stun.qq.com", port: 3478 }
];
let sequence = 0;

function u8(s, i) { return ord(substr(s, i, 1)); }
function u16(s, i) { return u8(s, i) * 256 + u8(s, i + 1); }
function u32(s, i) { return ((u8(s, i) * 256 + u8(s, i + 1)) * 256 + u8(s, i + 2)) * 256 + u8(s, i + 3); }
function be16(v) { return sprintf("%c%c", (v >> 8) & 255, v & 255); }
function be32(v) { return sprintf("%c%c%c%c", (v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255); }
function newTx() {
	sequence++;
	return sprintf("%c%c%c%c", 0x47, 0x57, 0x52, 0x54) + be32(time()) + be32(sequence);
}
function nowMs() {
	let c = clock(true);
	return c[0] * 1000 + c[1] / 1000000;
}
function ipFrom(s, off, xor) {
	let a = u8(s, off), b = u8(s, off + 1), c = u8(s, off + 2), d = u8(s, off + 3);
	if (xor) {
		a = a ^ u8(XOR_COOKIE, 0); b = b ^ u8(XOR_COOKIE, 1);
		c = c ^ u8(XOR_COOKIE, 2); d = d ^ u8(XOR_COOKIE, 3);
	}
	return sprintf("%d.%d.%d.%d", a, b, c, d);
}
function parseBinding(data, tx) {
	if (type(data) != "string" || length(data) < 20) return null;
	let mtype = u16(data, 0);
	if ((mtype != 0x0101 && mtype != 0x0111) || u32(data, 4) != MAGIC) return null;
	if (hexenc(substr(data, 8, 12)) != hexenc(tx)) return null;
	let out = { type: mtype, mapped: null, other: null, errorCode: 0 };
	let end = 20 + u16(data, 2);
	if (end > length(data)) end = length(data);
	let pos = 20;
	while (pos + 4 <= end) {
		let at = u16(data, pos), al = u16(data, pos + 2), v = pos + 4;
		if (v + al > length(data)) break;
		if ((at == 0x0020 || at == 0x0001) && al >= 8) {
			if (u8(data, v + 1) == 1 && !out.mapped) {
				let port = u16(data, v + 2);
				let ip;
				if (at == 0x0020) { port = port ^ 0x2112; ip = ipFrom(data, v + 4, true); }
				else { ip = ipFrom(data, v + 4, false); }
				out.mapped = { ip: ip, port: port };
			}
		} else if ((at == 0x0005 || at == 0x802c) && al >= 8) {
			if (u8(data, v + 1) == 1 && !out.other)
				out.other = { ip: ipFrom(data, v + 4, false), port: u16(data, v + 2) };
		} else if (at == 0x0009 && al >= 4) {
			out.errorCode = (u8(data, v + 2) & 7) * 100 + u8(data, v + 3);
		}
		pos = v + al;
		let rem = al % 4;
		if (rem) pos += 4 - rem;
	}
	return out;
}
function request(sock, dst, change, timeoutMs) {
	let tx = newTx();
	let attrs = change == null ? "" : be16(0x0003) + be16(4) + be32(change);
	let pkt = be16(0x0001) + be16(length(attrs)) + be32(MAGIC) + tx + attrs;
	if (!sock.send(pkt, 0, { address: dst.ip, port: dst.port })) return { error: "send" };
	let start = nowMs();
	while (nowMs() - start < timeoutMs) {
		let left = timeoutMs - (nowMs() - start);
		if (left < 1) left = 1;
		if (left > 120) left = 120;
		let ev = socket.poll(left, sock);
		if (!ev || !length(ev)) continue;
		let addr = {};
		let data = sock.recv(4096, 0, addr);
		if (!data || !length(data)) continue;
		let reply = parseBinding(data, tx);
		if (!reply) continue;
		return { from: { ip: addr.address, port: addr.port }, reply: reply };
	}
	return { error: "timeout" };
}
function resolveHost(host, port) {
	let ais;
	try { ais = socket.addrinfo(host, "" + port, { family: socket.AF_INET, socktype: socket.SOCK_DGRAM }); }
	catch (e) { return null; }
	if (!ais) return null;
	for (let a in ais) {
		let addr = a.addr;
		if (addr && addr.address) return { ip: addr.address, port: port };
	}
	return null;
}
function sameAddr(a, b) {
	return a && b && a.ip == b.ip && a.port == b.port;
}
function fail(error, localPort, extra) {
	let out = { ok: false, error: error, mapping: "unknown", filtering: "unknown",
		public_ip: null, public_port: null, local_port: localPort || 0,
		server: null, detected_at: time() };
	if (extra) for (let k in extra) out[k] = extra[k];
	return out;
}
function run() {
	let sock = socket.create(socket.AF_INET, socket.SOCK_DGRAM | socket.SOCK_NONBLOCK, 0);
	if (!sock) return fail("socket_failed");
	if (!sock.bind({ address: "0.0.0.0", port: 0 })) { sock.close(); return fail("bind_failed"); }
	let localPort = sock.sockname().port || 0;
	let start = nowMs();
	let result = fail("stun_failed", localPort);
	let fallback = null;
	for (let c in CANDIDATES) {
		if (nowMs() - start > 7500) break;
		let primary = resolveHost(c.host, c.port);
		if (!primary) continue;
		let first = request(sock, primary, null, 1000);
		if (!first.reply || first.reply.type != 0x0101 || !first.reply.mapped) continue;
		let mapped1 = first.reply.mapped, other = first.reply.other;
		let serverLabel = c.host + ":" + c.port;
		if (!other) {
			if (!fallback) fallback = { mapped: mapped1, server: serverLabel };
			else if (!sameAddr(fallback.mapped, mapped1)) {
				result = { ok: true, error: null, mapping: "address-port-dependent", filtering: "unknown",
					public_ip: mapped1.ip, public_port: mapped1.port, local_port: localPort,
					server: serverLabel, detected_at: time() };
				break;
			}
			continue;
		}
		let mapping = "unknown", filtering = "unknown";
		let dest2 = { ip: other.ip, port: primary.port };
		let second = request(sock, dest2, null, 1000);
		if (second.reply && second.reply.type == 0x0101 && second.reply.mapped) {
			let mapped2 = second.reply.mapped;
			if (sameAddr(mapped1, mapped2)) {
				mapping = "endpoint-independent";
			} else {
				let third = request(sock, other, null, 1000);
				if (third.reply && third.reply.type == 0x0101 && third.reply.mapped) {
					mapping = sameAddr(mapped2, third.reply.mapped) ? "address-dependent" : "address-port-dependent";
				} else {
					mapping = "address-port-dependent";
				}
			}
		}
		let changeUnsupported = false;
		let firstChange = request(sock, primary, 6, 1200);
		if (firstChange.reply) {
			if (firstChange.reply.type == 0x0101 && sameAddr(firstChange.from, other))
				filtering = "endpoint-independent";
			else if (firstChange.reply.type == 0x0101 && sameAddr(firstChange.from, primary))
				changeUnsupported = true;
			else if (firstChange.reply.errorCode == 420)
				changeUnsupported = true;
		}
		if (filtering == "unknown" && !changeUnsupported) {
			let expected = { ip: primary.ip, port: other.port };
			let secondChange = request(sock, primary, 2, 1200);
			if (secondChange.reply) {
				if (secondChange.reply.type == 0x0101 && sameAddr(secondChange.from, expected))
					filtering = "address-dependent";
				else if (secondChange.reply.type == 0x0101 && sameAddr(secondChange.from, primary))
					changeUnsupported = true;
				else if (secondChange.reply.errorCode == 420)
					changeUnsupported = true;
			} else if (secondChange.error == "timeout") {
				filtering = "address-port-dependent";
			}
		}
		/* A timeout on both change requests means the server's alternate
		 * source was filtered by the network path. */
		if (filtering == "unknown" && firstChange.error == "timeout" && !changeUnsupported)
			filtering = "address-port-dependent";
		if (changeUnsupported && filtering == "unknown") {
			if (mapping != "unknown" && !result.ok) {
				result = { ok: true, error: null, mapping: mapping, filtering: "unknown",
					public_ip: mapped1.ip, public_port: mapped1.port, local_port: localPort,
					server: serverLabel, detected_at: time() };
			}
			continue;
		}
		result = { ok: true, error: null, mapping: mapping, filtering: filtering,
			public_ip: mapped1.ip, public_port: mapped1.port, local_port: localPort,
			server: serverLabel, detected_at: time() };
		if (mapping != "unknown" && filtering != "unknown") break;
	}
	if (!result.ok && fallback) {
		let compared = 0;
		for (let c in CANDIDATES) {
			if (nowMs() - start > 7500) break;
			let dst = resolveHost(c.host, c.port);
			if (!dst) continue;
			let r = request(sock, dst, null, 1000);
			if (!r.reply || r.reply.type != 0x0101 || !r.reply.mapped) continue;
			if (!sameAddr(fallback.mapped, r.reply.mapped)) {
				result = { ok: true, error: null, mapping: "address-port-dependent", filtering: "unknown",
					public_ip: r.reply.mapped.ip, public_port: r.reply.mapped.port, local_port: localPort,
					server: c.host + ":" + c.port, detected_at: time() };
				break;
			}
			compared++;
			if (compared > 0) {
				result = { ok: true, error: null, mapping: "endpoint-independent", filtering: "unknown",
					public_ip: fallback.mapped.ip, public_port: fallback.mapped.port, local_port: localPort,
					server: fallback.server, detected_at: time() };
				break;
			}
		}
	}
	sock.close();
	result.detected_at = time();
	return result;
}
print(sprintf("%J", run()));
