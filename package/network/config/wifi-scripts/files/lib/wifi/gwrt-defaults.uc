// Defaults for newly detected radios only. Existing UCI radios are never edited.
import { readfile } from 'fs';

function valid_mac(value) {
	value = trim(value ?? '');
	return match(value, /^[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}$/) &&
		value != '00:00:00:00:00:00' && lc(value) != 'ff:ff:ff:ff:ff:ff' &&
		!(hex(substr(value, 0, 2)) & 1);
}

function mac_suffix(board, macaddr) {
	// Prefer the same Ethernet MAC for all radios, regardless of probe order.
	let label = board.network?.lan?.macaddr;
	for (let value in [readfile('/sys/class/net/eth0/address'), label,
		readfile('/sys/class/net/lan1/address'), readfile('/sys/class/net/wan/address'),
		readfile('/sys/class/net/br-lan/address'), macaddr]) {
		if (valid_mac(value))
			return uc(substr(replace(trim(value), ':', ''), -4));
	}
	return null;
}

export function load_policy() {
	let data = readfile('/usr/share/gwrt/wifi-defaults.json');
	if (!data)
		return null;
	try {
		let policy = json(data);
		if (type(policy) == 'object' && policy.ssid_prefix == 'GWRT' &&
			type(policy.country) == 'string' && match(policy.country, /^([A-Z]{2}|00)$/) &&
			type(policy.key) == 'string' && length(policy.key) >= 8 && length(policy.key) <= 63 &&
			!match(policy.key, /['\r\n\\]/))
			return policy;
	} catch (e) { /* An invalid optional policy must not break wifi detection. */ }
	return null;
}

export function radio_defaults(policy, board, path, band_name, band, rband, channel, htmode, macaddr) {
	if (!policy)
		return null;

	if (band_name == '5g') {
		let channels = rband.channels ?? band.channels;
		let high = match(board.model?.id ?? '', /^jdcloud,re-(ss-01|cs-02(-gwrt2)?)$/) &&
			match(path, /(^|\/)c000000\.wifi(\+[0-9]+)?$/);
		let preferred = high ? [149, 36] : [36, 149];
		// Unified US policy: always apply the channel preference, regardless of the
		// detector's board default country, so 5.2G lands on 36 after every reset.
		for (let candidate in preferred) {
			if (type(channels) == 'array' && index(channels, candidate) >= 0) {
				channel = candidate;
				break;
			}
		}
		// No width fallback chain: 5.2G is HE80 outright (160 is never set by default).
		htmode = band.he ? 'HE80' : (index(band.modes, 'VHT80') >= 0 ? 'VHT80' : htmode);
	}

	let label = band_name == '2g' ? '2.4G' :
		band_name == '5g' ? (int(channel) >= 149 ? '5.8G' : '5.2G') :
		band_name == '6g' ? '6G' : band_name == '60g' ? '60G' : 'W';
	let suffix = mac_suffix(board, macaddr);
	return {
		channel, htmode,
		ssid: suffix ? policy.ssid_prefix + '_' + label + '_' + suffix : policy.ssid_prefix + '_' + label,
		country: band_name == '2g' || band_name == '5g' ? policy.country : null,
		encryption: band_name == '2g' || band_name == '5g' ? 'psk2+ccmp' : null,
		key: band_name == '2g' || band_name == '5g' ? policy.key : null,
	};
}
