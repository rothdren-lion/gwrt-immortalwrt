/* SPDX-License-Identifier: GPL-2.0-only */
#define _GNU_SOURCE
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "zte_mesh_1905.h"

/* IEEE 1905.1 Multicast MAC: 01:80:C2:00:00:13 */
static const uint8_t I1905_MCAST_MAC[6] = { 0x01, 0x80, 0xC2, 0x00, 0x00, 0x13 };
/* WFA Multi-AP OUI: 50:6F:9A */
static const uint8_t WFA_MAP_OUI[3] = { 0x50, 0x6F, 0x9A };
/* WFA WSC Vendor Extension ID: 00:37:2A */
static const uint8_t WFA_WSC_OUI[3] = { 0x00, 0x37, 0x2A };
/* ZTE IEEE 1905.1 Vendor OUI (verified from multiapd 0x3af18 -> 00:19:C6) */
static const uint8_t ZTE_1905_OUI[3] = { 0x00, 0x19, 0xC6 };
/* TP-Link IEEE 1905.1 Vendor OUI (verified live from TL-7DR6430 0x0007/0x0009 -> 00:0A:EB) */
static const uint8_t TPLINK_1905_OUI[3] = { 0x00, 0x0A, 0xEB };

static bool is_zero_mac(const uint8_t m[6])
{
	return (m[0] | m[1] | m[2] | m[3] | m[4] | m[5]) == 0;
}

/* ZWRT L2 Onboarding Sub-Protocol over CMDU 0x0004 + ZTE_1905_OUI + "ZML2" */
#define ZML2_SUB_CTRL_ANNOUNCE	0xF1U
#define ZML2_SUB_ONBOARD_REQ	0xF2U
#define ZML2_SUB_ONBOARD_OFFER	0xF3U
#define ZML2_SUB_ONBOARD_ACK	0xF4U
#define ZML2_SUB_ONBOARD_PART	0xF5U
#define ZML2_FIRST_CHUNK_MAX	1024U
#define ZML2_CONT_CHUNK_MAX	1280U

struct __attribute__((packed)) i1905_cmdu_hdr {
	uint8_t  message_version;
	uint8_t  reserved;
	uint16_t message_type_be;
	uint16_t message_id_be;
	uint8_t  fragment_id;
	uint8_t  flags; /* bit7: last_fragment, bit6: relay_indicator */
};

_Static_assert(sizeof(struct i1905_cmdu_hdr) == 8, "CMDU header must be 8 bytes");

static inline uint16_t rd_be16(const uint8_t *p)
{
	return (uint16_t)(((uint16_t)p[0] << 8) | p[1]);
}

static inline uint32_t rd_be32(const uint8_t *p)
{
	return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
	       ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static inline void wr_be16(uint8_t *p, uint16_t v)
{
	p[0] = (uint8_t)(v >> 8);
	p[1] = (uint8_t)v;
}

static inline void wr_be32(uint8_t *p, uint32_t v)
{
	p[0] = (uint8_t)(v >> 24);
	p[1] = (uint8_t)(v >> 16);
	p[2] = (uint8_t)(v >> 8);
	p[3] = (uint8_t)v;
}

static void mac_to_colon(const uint8_t m[6], char out[18])
{
	snprintf(out, 18, "%02x:%02x:%02x:%02x:%02x:%02x",
		 m[0], m[1], m[2], m[3], m[4], m[5]);
}

static void sanitize_utf8_str(const uint8_t *src, size_t len, char *dst, size_t dst_cap)
{
	size_t o = 0;

	if (dst_cap == 0)
		return;
	for (size_t i = 0; i < len && o + 1 < dst_cap; ) {
		uint8_t c = src[i];
		if (c == 0)
			break;
		if (c == '"' || c == '\\') {
			dst[o++] = '_';
			i++;
		} else if (c >= 0x20 && c <= 0x7e) {
			dst[o++] = (char)c;
			i++;
		} else if ((c & 0xE0U) == 0xC0U && i + 1 < len && (src[i + 1] & 0xC0U) == 0x80U) {
			if (o + 2 >= dst_cap) break;
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
		} else if ((c & 0xF0U) == 0xE0U && i + 2 < len &&
			   (src[i + 1] & 0xC0U) == 0x80U && (src[i + 2] & 0xC0U) == 0x80U) {
			if (o + 3 >= dst_cap) break;
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
		} else if ((c & 0xF8U) == 0xF0U && i + 3 < len &&
			   (src[i + 1] & 0xC0U) == 0x80U && (src[i + 2] & 0xC0U) == 0x80U &&
			   (src[i + 3] & 0xC0U) == 0x80U) {
			if (o + 4 >= dst_cap) break;
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
		} else {
			i++;
		}
	}
	while (o > 0 && dst[o - 1] == ' ')
		o--;
	dst[o] = '\0';
}

/*
 * Lossless UTF-8 JSON string escaper for SSIDs & WPA passphrases (S1-PRE-07, D4-068):
 * Preserves multi-byte UTF-8 (Chinese SSIDs), spaces, quotes (\"), and backslashes (\\).
 */
static void json_escape_utf8_str(const uint8_t *src, size_t len, char *dst, size_t dst_cap)
{
	size_t o = 0;

	if (dst_cap == 0)
		return;
	for (size_t i = 0; i < len && o + 1U < dst_cap; ) {
		uint8_t c = src[i];
		if (c == 0)
			break;
		if (c == '"' || c == '\\') {
			if (o + 2U >= dst_cap)
				break;
			dst[o++] = '\\';
			dst[o++] = (char)c;
			i++;
		} else if (c >= 0x20U && c <= 0x7eU) {
			dst[o++] = (char)c;
			i++;
		} else if ((c & 0xE0U) == 0xC0U && i + 1U < len &&
			   (src[i + 1U] & 0xC0U) == 0x80U) {
			if (o + 2U >= dst_cap)
				break;
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
		} else if ((c & 0xF0U) == 0xE0U && i + 2U < len &&
			   (src[i + 1U] & 0xC0U) == 0x80U &&
			   (src[i + 2U] & 0xC0U) == 0x80U) {
			if (o + 3U >= dst_cap)
				break;
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
		} else if ((c & 0xF8U) == 0xF0U && i + 3U < len &&
			   (src[i + 1U] & 0xC0U) == 0x80U &&
			   (src[i + 2U] & 0xC0U) == 0x80U &&
			   (src[i + 3U] & 0xC0U) == 0x80U) {
			if (o + 4U >= dst_cap)
				break;
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
			dst[o++] = (char)src[i++];
		} else {
			i++;
		}
	}
	dst[o] = '\0';
}

static void sanitize_json_str(const uint8_t *src, size_t len, char *dst, size_t dst_cap)
{
	size_t o = 0;

	if (dst_cap == 0)
		return;
	for (size_t i = 0; i < len && o + 1 < dst_cap; i++) {
		uint8_t c = src[i];
		if (c == 0)
			break;
		if (c == '"' || c == '\\') {
			if (o + 2 >= dst_cap)
				break;
			dst[o++] = '_';
		} else if (c >= 0x20 && c <= 0x7e) {
			dst[o++] = (char)c;
		}
	}
	dst[o] = '\0';
}

static const char *lookup_exact_oui(uint32_t oui)
{
	switch (oui) {
	case 0x0019C6U: case 0x001E73U: case 0x002293U: case 0x38D82FU:
	case 0x74A78EU: case 0x8C79F5U: case 0xC492D9U: case 0xC864C7U:
	case 0xD476EAU: case 0xD4B709U: case 0xE47726U: case 0xF8DF15U:
		return "ZTE";
	case 0x00E0FCU: case 0x488EEFU: case 0x707BE8U: case 0x88F872U:
	case 0xC8D15EU:
		return "Huawei";
	case 0x04CF8CU: case 0x185936U: case 0x286C07U: case 0x28D127U:
	case 0x34CE00U: case 0x4C49E3U: case 0x50642BU: case 0x50EC50U:
	case 0x584498U: case 0x640980U: case 0x6490C1U: case 0x64CC2EU:
	case 0x7811DCU: case 0x88C397U: case 0x8CBEBEU: case 0x9C9D7EU:
	case 0xA439B3U: case 0xC40BCBU: case 0xD4619DU: case 0xD4970BU:
	case 0xEC4118U: case 0xF0B429U: case 0xF48B32U:
		return "Xiaomi";
	case 0x001D0FU: case 0x14EBB6U: case 0x1C3BF3U: case 0x246968U:
	case 0x30B5C2U: case 0x3460F9U: case 0x40ED00U: case 0x50C7BFU:
	case 0x54AF97U: case 0x5C628BU: case 0x5CA6E6U: case 0x60A4B7U:
	case 0x6C5AB0U: case 0x74DA88U: case 0x788CB5U: case 0x80EA07U:
	case 0x98DAC4U: case 0x9C4782U: case 0xA8574EU: case 0xB09575U:
	case 0xC006C3U: case 0xC0C9E3U: case 0xD80D17U: case 0xE848B8U:
	case 0xEC086BU: case 0xF4F26DU:
		return "TP-Link";
	case 0x04D4C4U: case 0x2CFDA1U: case 0xF02F74U:
		return "ASUS";
	case 0x3891D5U: case 0x70F96DU:
		return "H3C";
	default:
		return NULL;
	}
}

const char *i1905_classify_oui_vendor(const uint8_t mac[6])
{
	uint32_t oui = ((uint32_t)mac[0] << 16) | ((uint32_t)mac[1] << 8) | mac[2];
	const char *v = lookup_exact_oui(oui);

	if (v)
		return v;

	/*
	 * Strip locally-administered bit (0x02) and Realtek/QCA VAP low-nibble flips
	 * (e.g. TP-Link TL-7DR6430 A8:57:4E -> AA:57:4E / AE:57:4E / A2:57:4E, S1-PRE-08)
	 */
	if (mac[0] & 0x02U) {
		uint32_t base_oui = ((uint32_t)(mac[0] & ~0x02U) << 16) |
				    ((uint32_t)mac[1] << 8) | mac[2];
		v = lookup_exact_oui(base_oui);
		if (v)
			return v;
		uint32_t rtk_oui = (((uint32_t)((mac[0] & 0xF0U) | 0x08U)) << 16) |
				   ((uint32_t)mac[1] << 8) | mac[2];
		v = lookup_exact_oui(rtk_oui);
		if (v)
			return v;
		return "Local/ZWRT";
	}
	return "Generic-1905";
}

void i1905_init(struct i1905_ctx *ctx, const uint8_t al_mac[6],
		i1905_tx_fn tx_cb, i1905_event_fn ev_cb, void *cb_priv)
{
	uint8_t rnd[2] = { 0x10, 0x00 };

	memset(ctx, 0, sizeof(*ctx));
	memcpy(ctx->al_mac, al_mac, 6);
	snprintf(ctx->hostname, sizeof(ctx->hostname), "ZWRT");
	snprintf(ctx->model, sizeof(ctx->model), "ZXHN G7615AV5");
	snprintf(ctx->market_sign, sizeof(ctx->market_sign), "8000");
	ctx->beacon_int_ms = 100;
	ctx->roam_rssi_2g = -78;
	ctx->roam_rssi_5g = -74;
	ctx->mlo_enable = true;
	ctx->last_disc_mono = -100;
	(void)zm_csprng(rnd, sizeof(rnd));
	ctx->next_mid = (uint16_t)(0x4000U | (rd_be16(rnd) & 0x3fffU));
	ctx->tx_cb = tx_cb;
	ctx->ev_cb = ev_cb;
	ctx->cb_priv = cb_priv;
}

void i1905_set_enrolled_macs(struct i1905_ctx *ctx,
			     const uint8_t (*macs)[6], uint8_t count)
{
	if (!ctx)
		return;
	if (count > I1905_MAX_PEERS)
		count = I1905_MAX_PEERS;
	ctx->enrolled_count = count;
	if (count > 0 && macs)
		memcpy(ctx->enrolled_macs, macs, (size_t)count * 6U);

	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (ctx->peers[i].used && i1905_is_mac_enrolled(ctx, ctx->peers[i].al_mac))
			ctx->peers[i].is_enrolled = true;
	}
}

bool i1905_is_mac_enrolled(const struct i1905_ctx *ctx, const uint8_t mac[6])
{
	if (!ctx || !mac)
		return false;
	for (uint8_t i = 0; i < ctx->enrolled_count && i < I1905_MAX_PEERS; i++) {
		if (memcmp(ctx->enrolled_macs[i], mac, 6) == 0)
			return true;
	}
	return false;
}

static void enroll_mac_runtime(struct i1905_ctx *ctx, struct i1905_peer *peer,
			       const uint8_t mac[6], const char *rx_ifname)
{
	if (peer)
		peer->is_enrolled = true;
	if (!i1905_is_mac_enrolled(ctx, mac) && ctx->enrolled_count < I1905_MAX_PEERS) {
		memcpy(ctx->enrolled_macs[ctx->enrolled_count++], mac, 6);
	}
	if (ctx->ev_cb) {
		char jbuf[192];
		snprintf(jbuf, sizeof(jbuf),
			 "{\"vendor\":\"%.*s\",\"model\":\"%.*s\"}",
			 48, (peer && peer->vendor[0]) ? peer->vendor : i1905_classify_oui_vendor(mac),
			 48, (peer && peer->model[0]) ? peer->model : "IEEE 1905.1 Agent");
		ctx->ev_cb(ctx->cb_priv, "wsc_peer_enrolled", mac, rx_ifname, jbuf);
	}
}

/* Emit sanitized handshake telemetry when diag_until_mono is active (S1-PRE-15) */
static void emit_diag_event(struct i1905_ctx *ctx, int64_t now_mono,
			    const uint8_t src_mac[6], const char *rx_ifname,
			    const char *stage, const char *detail)
{
	char jbuf[256];

	if (!ctx || !ctx->ev_cb || now_mono >= ctx->diag_until_mono)
		return;
	snprintf(jbuf, sizeof(jbuf),
		 "{\"stage\":\"%.*s\",\"detail\":\"%.*s\"}",
		 32, stage ? stage : "1905",
		 160, detail ? detail : "");
	ctx->ev_cb(ctx->cb_priv, "oem_diag", src_mac, rx_ifname, jbuf);
}

/* Append a standard IEEE 1905.1 TLV [1B type][2B BE len][value] */
static bool tlv_put(uint8_t *buf, size_t cap, size_t *off,
		    uint8_t type, const void *val, uint16_t len)
{
	if (*off + 3U + len > cap)
		return false;
	buf[*off] = type;
	wr_be16(buf + *off + 1U, len);
	if (len > 0 && val)
		memcpy(buf + *off + 3U, val, len);
	*off += 3U + len;
	return true;
}

static bool peer_is_known_non_zte(const struct i1905_peer *peer)
{
	if (!peer || peer->is_zte_oem || peer->is_zwrt)
		return false;
	if (peer->vendor[0] == '\0' ||
	    strcmp(peer->vendor, "ZTE") == 0 ||
	    strcmp(peer->vendor, "Generic-1905") == 0 ||
	    strcmp(peer->vendor, "Local/ZWRT") == 0)
		return false;
	return true;
}

/*
 * Append ZTE OEM 1905.1 Admission Vendor TLV (0x0B) matching stock multiapd.
 * Automatically omitted in PROTO_MODE_EASYMESH_STD OR on unicast replies to
 * positively identified third-party non-ZTE vendors (e.g. TP-Link dms, S1-PRE-08).
 */
static bool tlv_put_zte_dev_iden_ext_peer(const struct i1905_ctx *ctx,
					  const struct i1905_peer *peer,
					  uint8_t *buf, size_t cap, size_t *off)
{
	if (ctx->proto_mode == PROTO_MODE_EASYMESH_STD || peer_is_known_non_zte(peer))
		return true;

	uint8_t vbuf[256];
	size_t voff = 0;
	const char *model = ctx->model[0] ? ctx->model : "ZXSLC SR1010";
	const char *msign = ctx->market_sign[0] ? ctx->market_sign : "8000";
	size_t mlen = strlen(model);
	size_t slen = strlen(msign);

	if (mlen > 48)
		mlen = 48;
	if (slen > 15)
		slen = 15;

	/* 6B ZTE Vendor Header */
	memcpy(vbuf, ZTE_1905_OUI, 3);
	vbuf[3] = 0x02U;
	vbuf[4] = 0x00U;
	vbuf[5] = 0x09U;
	voff = 6U;

	/* Sub-TLV 0x40 (VonderDevIdenExt) */
	size_t sub40_hdr = voff;
	vbuf[voff++] = 0x40U;
	voff += 2U; /* reserve 2B BE sub-length */
	size_t sub40_start = voff;

	memset(vbuf + voff, 0, 128U);
	snprintf((char *)(vbuf + voff), 64U, "ZWRT%02X%02X%02X%02X%02X%02X",
		 ctx->al_mac[0], ctx->al_mac[1], ctx->al_mac[2],
		 ctx->al_mac[3], ctx->al_mac[4], ctx->al_mac[5]);
	voff += 128U;

	vbuf[voff++] = 0x00U; /* str[0]: "" */
	vbuf[voff++] = (uint8_t)mlen;
	memcpy(vbuf + voff, model, mlen);
	voff += mlen;
	vbuf[voff++] = 3U; /* str[2]: "ZTE" */
	memcpy(vbuf + voff, "ZTE", 3U);
	voff += 3U;
	vbuf[voff++] = (uint8_t)slen;
	memcpy(vbuf + voff, msign, slen);
	voff += slen;
	vbuf[voff++] = 0x00U; /* str[4]: "" */
	wr_be32(vbuf + voff, 0x00000080U);
	voff += 4U;

	wr_be16(vbuf + sub40_hdr + 1U, (uint16_t)(voff - sub40_start));

	/* Sub-TLV 0x41 (DeviceVersion) */
	vbuf[voff++] = 0x41U;
	wr_be16(vbuf + voff, 3U);
	voff += 2U;
	vbuf[voff++] = 0x03U;
	vbuf[voff++] = 0x03U;
	vbuf[voff++] = 0x03U;

	return tlv_put(buf, cap, off, TLV_VENDOR_SPECIFIC, vbuf, (uint16_t)voff);
}

static bool tlv_put_zte_dev_iden_ext(const struct i1905_ctx *ctx,
				     uint8_t *buf, size_t cap, size_t *off)
{
	return tlv_put_zte_dev_iden_ext_peer(ctx, NULL, buf, cap, off);
}

static bool tlv_put_map_profile_peer(const struct i1905_peer *peer,
				     uint8_t *buf, size_t cap, size_t *off)
{
	/* Use Profile-1 (0x01) for ZTE OEM compatibility, Profile-2 (0x02) for modern EasyMesh */
	uint8_t prof = peer_is_known_non_zte(peer) ? 0x02U : 0x01U;
	return tlv_put(buf, cap, off, TLV_MAP_PROFILE, &prof, 1U);
}

static bool tlv_put_tplink_sub(uint8_t *buf, size_t cap, size_t *off,
			       uint8_t sub, const void *val, uint16_t len)
{
	size_t tlv_val_len = 6U + (size_t)len;
	if (tlv_val_len > 0xffffU || *off + 3U + tlv_val_len > cap)
		return false;
	buf[*off] = TLV_VENDOR_SPECIFIC;
	wr_be16(buf + *off + 1U, (uint16_t)tlv_val_len);
	memcpy(buf + *off + 3U, TPLINK_1905_OUI, 3);
	buf[*off + 6U] = sub;
	wr_be16(buf + *off + 7U, len);
	if (len > 0U && val)
		memcpy(buf + *off + 9U, val, len);
	*off += 3U + tlv_val_len;
	return true;
}

static void build_tplink_identity_token(const struct i1905_ctx *ctx,
					const char *ssid_opt,
					uint8_t tok_out[32])
{
	const char *ssid = (ssid_opt && ssid_opt[0] != '\0') ? ssid_opt : NULL;
	if (!ssid) {
		for (uint8_t i = 0; i < ctx->bss_count && i < I1905_MAX_BSS_SLOTS; i++) {
			if (ctx->bss[i].enabled && !ctx->bss[i].is_backhaul &&
			    ctx->bss[i].ssid[0] != '\0') {
				ssid = ctx->bss[i].ssid;
				break;
			}
		}
		if (!ssid) {
			for (uint8_t i = 0; i < ctx->bss_count && i < I1905_MAX_BSS_SLOTS; i++) {
				if (ctx->bss[i].enabled && ctx->bss[i].ssid[0] != '\0') {
					ssid = ctx->bss[i].ssid;
					break;
				}
			}
		}
		if (!ssid)
			ssid = "ZWRT";
	}
	uint8_t seed[64];
	size_t slen = strlen(ssid);
	if (slen > 32U)
		slen = 32U;
	memcpy(seed, "ZWRT-TP-TOKEN!", 14U);
	memcpy(seed + 14U, ctx->al_mac, 6U);
	memcpy(seed + 20U, ssid, slen);
	zm_sha256(seed, 20U + slen, tok_out);
	zm_memzero_explicit(seed, sizeof(seed));
}

static void build_tplink_ctrl_mesh_id(const struct i1905_ctx *ctx, uint8_t out[9])
{
	char id_s[16];
	out[0] = 0x01U; /* CAP / Controller mesh_id tag */
	snprintf(id_s, sizeof(id_s), "ZWRT%02X%02X", ctx->al_mac[4], ctx->al_mac[5]);
	memcpy(out + 1U, id_s, 8U);
}

static bool tlv_put_tplink_common_tail(const struct i1905_ctx *ctx,
				       uint8_t *buf, size_t cap, size_t *off)
{
	uint8_t mid_buf[9];
	uint8_t b_one = 0x01U;
	build_tplink_ctrl_mesh_id(ctx, mid_buf);
	return tlv_put_tplink_sub(buf, cap, off, 0x01U, mid_buf, 9U) &&
	       tlv_put_tplink_sub(buf, cap, off, 0xA8U, &b_one, 1U) &&
	       tlv_put_tplink_sub(buf, cap, off, 0x68U, ctx->al_mac, 6U);
}

static void parse_tplink_vendor_tlv(struct i1905_peer *peer, const uint8_t *v, size_t l)
{
	if (!peer || l < 6U || memcmp(v, TPLINK_1905_OUI, 3) != 0)
		return;
	if (!peer->is_zwrt) {
		peer->is_tplink_ez = true;
		peer->is_zte_oem = false;
		snprintf(peer->vendor, sizeof(peer->vendor), "TP-Link");
	}
	uint8_t sub = v[3];
	uint16_t sl = rd_be16(v + 4U);
	if (6U + sl > l)
		return;
	const uint8_t *sv = v + 6U;
	if (sub == 0x93U && sl > 0U) {
		char m_cand[68] = { 0 };
		sanitize_utf8_str(sv, sl, m_cand, sizeof(m_cand));
		if (m_cand[0])
			snprintf(peer->model, sizeof(peer->model), "%s", m_cand);
	}
}

static void parse_zte_vendor_tlv(struct i1905_peer *peer, const uint8_t *v, size_t l)
{
	if (!peer || l < 6U || memcmp(v, ZTE_1905_OUI, 3) != 0 || v[3] != 0x02U)
		return;

	if (!peer->is_zwrt)
		peer->is_zte_oem = true;
	if (strcmp(peer->vendor, "Generic-1905") == 0 || peer->vendor[0] == '\0')
		snprintf(peer->vendor, sizeof(peer->vendor), "ZTE");

	size_t s = 6U;
	while (s + 3U <= l) {
		uint8_t st = v[s];
		uint16_t sl = rd_be16(v + s + 1U);
		if (s + 3U + sl > l)
			break;
		const uint8_t *sv = v + s + 3U;
		if (st == 0x40U && sl > 130U) {
			if (memcmp(sv, "ZWRT", 4) == 0) {
				peer->is_zwrt = true;
				peer->is_zte_oem = false;
				snprintf(peer->vendor, sizeof(peer->vendor), "ZWRT");
			}
			if (sv[64] != 0) {
				char pname[68] = { 0 };
				sanitize_utf8_str(sv + 64U, 64U, pname, sizeof(pname));
				if (pname[0])
					snprintf(peer->product_name, sizeof(peer->product_name), "%s", pname);
			}
			size_t q = 128U;
			char s1[68] = { 0 }, s2[68] = { 0 };
			for (unsigned int idx = 0; idx < 4U && q < sl; idx++) {
				uint8_t n = sv[q++];
				if (q + n > sl)
					break;
				if (idx == 1U && n > 0U)
					sanitize_json_str(sv + q, n, s1, sizeof(s1));
				else if (idx == 2U && n > 0U)
					sanitize_json_str(sv + q, n, s2, sizeof(s2));
				q += n;
			}
			const char *m_cand = NULL;
			if (strcasecmp(s1, "ZTE") == 0) {
				snprintf(peer->vendor, sizeof(peer->vendor), "ZTE");
				if (s2[0])
					m_cand = s2;
			} else if (strcasecmp(s2, "ZTE") == 0) {
				snprintf(peer->vendor, sizeof(peer->vendor), "ZTE");
				if (s1[0])
					m_cand = s1;
			} else if (s1[0]) {
				m_cand = s1;
			}
			if (m_cand && (peer->model[0] == '\0' ||
				       strcmp(peer->model, "IEEE 1905.1 Device") == 0))
				snprintf(peer->model, sizeof(peer->model), "%s", m_cand);
		} else if (st == 0x48U && sl >= 1U) {
			peer->light_state = sv[sl - 1U] ? 1 : 0;
		}
		s += 3U + sl;
	}
}

/* Append a WSC attribute [2B BE type][2B BE len][value] */
static bool wsc_put(uint8_t *buf, size_t cap, size_t *off,
		    uint16_t attr, const void *val, uint16_t len)
{
	if (*off + 4U + len > cap)
		return false;
	wr_be16(buf + *off, attr);
	wr_be16(buf + *off + 2U, len);
	if (len > 0 && val)
		memcpy(buf + *off + 4U, val, len);
	*off += 4U + len;
	return true;
}

static bool wsc_put_u8(uint8_t *buf, size_t cap, size_t *off, uint16_t attr, uint8_t v)
{
	return wsc_put(buf, cap, off, attr, &v, 1);
}

static bool wsc_put_be16(uint8_t *buf, size_t cap, size_t *off, uint16_t attr, uint16_t v)
{
	uint8_t b[2];

	wr_be16(b, v);
	return wsc_put(buf, cap, off, attr, b, 2);
}

static uint8_t wsc_peek_msg_type(const uint8_t *wsc, size_t wsc_len)
{
	size_t off = 0;

	while (off + 4U <= wsc_len) {
		uint16_t attr = rd_be16(wsc + off);
		uint16_t alen = rd_be16(wsc + off + 2U);
		if (off + 4U + alen > wsc_len)
			break;
		if (attr == 0x1022U && alen == 1U)
			return wsc[off + 4U];
		off += 4U + alen;
	}
	return 0;
}

/*
 * Fragment-aware CMDU transmitter (D-026, R2-032):
 * Splits TLV stream cleanly on TLV boundaries whenever total > I1905_FRAG_PAYLOAD_MAX,
 * attaching End-of-Message TLV (0x00, 0x0000) to every fragment.
 */
static int send_cmdu_tlvs(struct i1905_ctx *ctx, int ifindex,
			  const uint8_t dst_mac[6], uint16_t mtype,
			  uint16_t mid, bool relay,
			  const uint8_t *tlvs, size_t tlvs_len)
{
	uint8_t frame[1514];
	size_t pos = 0;
	uint8_t fid = 0;
	int out_if = (ifindex > 0) ? ifindex : ctx->default_ifindex;

	if (!ctx->tx_cb)
		return -ENOTCONN;

	do {
		struct i1905_cmdu_hdr *hdr = (struct i1905_cmdu_hdr *)frame;
		size_t chunk = 0;

		while (pos + chunk + 3U <= tlvs_len) {
			uint16_t tlen = rd_be16(tlvs + pos + chunk + 1U);
			size_t step = 3U + (size_t)tlen;
			if (pos + chunk + step > tlvs_len) {
				pos = tlvs_len;
				break;
			}
			if (chunk > 0 && chunk + step > I1905_FRAG_PAYLOAD_MAX)
				break;
			if (chunk == 0 && step > I1905_FRAG_PAYLOAD_MAX)
				return -EMSGSIZE;
			chunk += step;
		}

		bool is_last = (pos + chunk >= tlvs_len);
		hdr->message_version = 0x00;
		hdr->reserved = 0x00;
		wr_be16((uint8_t *)&hdr->message_type_be, mtype);
		wr_be16((uint8_t *)&hdr->message_id_be, mid);
		hdr->fragment_id = fid++;
		hdr->flags = (uint8_t)((is_last ? 0x80U : 0x00U) |
				       (relay ? 0x40U : 0x00U));

		if (chunk > 0)
			memcpy(frame + 8U, tlvs + pos, chunk);
		frame[8U + chunk]     = 0x00;
		frame[8U + chunk + 1] = 0x00;
		frame[8U + chunk + 2] = 0x00;

		size_t wire_len = 8U + chunk + 3U;
		if (wire_len < 46U) {
			memset(frame + wire_len, 0, 46U - wire_len);
			wire_len = 46U;
		}

		int rc = ctx->tx_cb(ctx->cb_priv, out_if, dst_mac, frame, wire_len);
		if (rc < 0)
			return rc;
		pos += chunk;
	} while (pos < tlvs_len);

	return 0;
}

static uint16_t alloc_mid(struct i1905_ctx *ctx)
{
	if (++ctx->next_mid == 0)
		ctx->next_mid = 1;
	return ctx->next_mid;
}

static struct i1905_peer *find_or_alloc_peer(struct i1905_ctx *ctx,
					     const uint8_t al_mac[6],
					     const uint8_t src_mac[6],
					     int rx_ifindex,
					     const char *rx_ifname,
					     int64_t now_mono)
{
	int free_idx = -1, oldest_idx = 0;
	int64_t oldest_ts = INT64_MAX;

	if (memcmp(al_mac, ctx->al_mac, 6) == 0)
		return NULL;

	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (ctx->peers[i].used &&
		    memcmp(ctx->peers[i].al_mac, al_mac, 6) == 0) {
			struct i1905_peer *p = &ctx->peers[i];
			memcpy(p->src_mac, src_mac, 6);
			p->rx_ifindex = rx_ifindex;
			if (rx_ifname && rx_ifname[0])
				snprintf(p->rx_ifname, sizeof(p->rx_ifname), "%.*s",
					 (int)(sizeof(p->rx_ifname) - 1U), rx_ifname);
			if (i1905_is_mac_enrolled(ctx, al_mac))
				p->is_enrolled = true;
			p->last_seen_mono = now_mono;
			return p;
		}
		if (!ctx->peers[i].used && free_idx < 0) {
			free_idx = (int)i;
		} else if (ctx->peers[i].used && ctx->peers[i].last_seen_mono < oldest_ts) {
			oldest_ts = ctx->peers[i].last_seen_mono;
			oldest_idx = (int)i;
		}
	}

	int idx = (free_idx >= 0) ? free_idx : oldest_idx;
	struct i1905_peer *p = &ctx->peers[idx];
	memset(p, 0, sizeof(*p));
	p->used = true;
	p->is_1905 = true;
	p->light_state = -1;
	memcpy(p->al_mac, al_mac, 6);
	memcpy(p->src_mac, src_mac, 6);
	p->rx_ifindex = rx_ifindex;
	if (rx_ifname && rx_ifname[0])
		snprintf(p->rx_ifname, sizeof(p->rx_ifname), "%.*s",
			 (int)(sizeof(p->rx_ifname) - 1U), rx_ifname);
	snprintf(p->vendor, sizeof(p->vendor), "%s", i1905_classify_oui_vendor(al_mac));
	p->is_zte_oem = (strcmp(p->vendor, "ZTE") == 0);
	p->is_enrolled = i1905_is_mac_enrolled(ctx, al_mac);
	p->first_seen_mono = now_mono;
	p->last_seen_mono = now_mono;
	return p;
}

static struct i1905_peer *find_peer_by_src_or_al(struct i1905_ctx *ctx,
						 const uint8_t mac[6])
{
	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (!ctx->peers[i].used)
			continue;
		if (memcmp(ctx->peers[i].al_mac, mac, 6) == 0 ||
		    memcmp(ctx->peers[i].src_mac, mac, 6) == 0)
			return &ctx->peers[i];
	}
	return NULL;
}

static void peer_learn_radio(struct i1905_peer *peer, const uint8_t ruid[6],
			     uint8_t band, bool verified)
{
	if (!peer)
		return;
	for (uint8_t i = 0; i < peer->radio_count; i++) {
		if (memcmp(peer->radios[i].ruid, ruid, 6) == 0) {
			if (verified || !peer->radios[i].band_verified) {
				peer->radios[i].band = band;
				peer->radios[i].band_verified = verified;
			}
			return;
		}
	}
	if (peer->radio_count < I1905_MAX_RADIOS) {
		struct i1905_peer_radio *pr = &peer->radios[peer->radio_count++];
		memcpy(pr->ruid, ruid, 6);
		pr->band = band;
		pr->band_verified = verified;
	}
}

static void peer_update_sta_metric(struct i1905_peer *peer, const uint8_t sta_mac[6],
				   int8_t rssi_dbm, uint16_t rx_mbps, uint16_t tx_mbps)
{
	if (!peer)
		return;
	for (uint8_t i = 0; i < peer->sta_count; i++) {
		if (memcmp(peer->sta_macs[i], sta_mac, 6) == 0) {
			peer->sta_rssi[i] = rssi_dbm;
			peer->sta_rx_mbps[i] = rx_mbps;
			peer->sta_tx_mbps[i] = tx_mbps;
			return;
		}
	}
	if (peer->sta_count < I1905_MAX_STAS_PER_PEER) {
		uint8_t idx = peer->sta_count++;
		memcpy(peer->sta_macs[idx], sta_mac, 6);
		peer->sta_rssi[idx] = rssi_dbm;
		peer->sta_rx_mbps[idx] = rx_mbps;
		peer->sta_tx_mbps[idx] = tx_mbps;
	}
}

/* ---------------- ZWRT L2 DH-Encrypted Zero-Touch Onboarding ---------------- */

int i1905_send_zwrt_ctrl_announce(struct i1905_ctx *ctx)
{
	uint8_t tlvs[384], vpay[320];
	size_t off = 0, voff = 0;
	char json[256], mac_s[18];

	mac_to_colon(ctx->al_mac, mac_s);
	int jlen = snprintf(json, sizeof(json),
			    "{\"al_mac\":\"%s\",\"hostname\":\"%s\",\"model\":\"%s\","
			    "\"established\":%d,\"tier\":%u,\"wired_ac\":%d}",
			    mac_s, ctx->hostname, ctx->model,
			    ctx->is_established_ctrl ? 1 : 0,
			    (unsigned int)ctx->role_tier,
			    ctx->is_wired_ac ? 1 : 0);
	if (jlen <= 0 || (size_t)jlen >= sizeof(json))
		return -EINVAL;

	memcpy(vpay, ZTE_1905_OUI, 3);
	memcpy(vpay + 3, "ZML2", 4);
	vpay[7] = ZML2_SUB_CTRL_ANNOUNCE;
	wr_be16(vpay + 8, (uint16_t)jlen);
	memcpy(vpay + 10, json, (size_t)jlen);
	voff = 10U + (size_t)jlen;

	if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) ||
	    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_VENDOR_SPECIFIC, vpay, (uint16_t)voff))
		return -ENOSPC;

	/* Set relay=true so intermediate TP-Link map_filter.ko / 1905 bridges forward ZML2 (S1-PRE-10) */
	return send_cmdu_tlvs(ctx, ctx->default_ifindex, I1905_MCAST_MAC,
			      CMDU_VENDOR_SPECIFIC, alloc_mid(ctx), true, tlvs, off);
}

int i1905_send_zwrt_onboard_req(struct i1905_ctx *ctx, const uint8_t dst_mac[6],
				int ifindex, int64_t now_mono)
{
	uint8_t tlvs[512], vpay[420];
	size_t off = 0, voff = 0;
	char meta[160];

	if (!ctx->has_ephemeral_dh || (now_mono - ctx->eph_ts_mono) > 120) {
		if (zm_dh1536_keypair(ctx->eph_priv, ctx->eph_pub) < 0 ||
		    zm_csprng(ctx->eph_nonce, 16) < 0)
			return -EIO;
		ctx->has_ephemeral_dh = true;
		ctx->eph_ts_mono = now_mono;
	}

	int mlen = snprintf(meta, sizeof(meta),
			    "{\"hostname\":\"%s\",\"model\":\"%s\"}",
			    ctx->hostname, ctx->model);
	if (mlen <= 0 || (size_t)mlen >= sizeof(meta))
		return -EINVAL;

	/* Wire: OUI(3) | "ZML2"(4) | 0xF2(1) | al_mac(6) | n1(16) | pke(192) | meta_len(2) | meta */
	memcpy(vpay, ZTE_1905_OUI, 3);
	memcpy(vpay + 3, "ZML2", 4);
	vpay[7] = ZML2_SUB_ONBOARD_REQ;
	memcpy(vpay + 8, ctx->al_mac, 6);
	memcpy(vpay + 14, ctx->eph_nonce, 16);
	memcpy(vpay + 30, ctx->eph_pub, ZM_DH1536_PUB_LEN);
	wr_be16(vpay + 222, (uint16_t)mlen);
	memcpy(vpay + 224, meta, (size_t)mlen);
	voff = 224U + (size_t)mlen;

	if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) ||
	    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_VENDOR_SPECIFIC, vpay, (uint16_t)voff))
		return -ENOSPC;

	const uint8_t *target = dst_mac ? dst_mac : I1905_MCAST_MAC;
	bool is_mcast = (dst_mac == NULL);
	return send_cmdu_tlvs(ctx, ifindex, target, CMDU_VENDOR_SPECIFIC,
			      alloc_mid(ctx), is_mcast, tlvs, off);
}

static void compute_zml2_ack_hmac(const uint8_t auth_key[32],
				  const uint8_t agent_mac[6],
				  const uint8_t ctrl_mac[6],
				  uint8_t out_hmac[32])
{
	uint8_t msg[20];

	memcpy(msg, "ZML2-ACK", 8);
	memcpy(msg + 8, agent_mac, 6);
	memcpy(msg + 14, ctrl_mac, 6);
	zm_hmac_sha256(auth_key, 32, msg, sizeof(msg), out_hmac);
}

/*
 * Multi-TLV fragmentation-safe ZML2 ONBOARD_OFFER sender (R2-029, R2-031, R2-032)
 */
static int send_zwrt_onboard_offer(struct i1905_ctx *ctx, int rx_ifindex,
				   const uint8_t dst_mac[6],
				   const uint8_t agent_al_mac[6],
				   const uint8_t n1[16],
				   const uint8_t pke[ZM_DH1536_PUB_LEN])
{
	uint8_t priv_r[ZM_DH1536_PRIV_LEN], pub_r[ZM_DH1536_PUB_LEN];
	uint8_t dhkey[32], auth_key[32], kw_key[16], n2[16], iv[16], hmac[32];
	static uint8_t cipher[4200], vpay[1400], tlvs[5200];
	size_t clen = 0, off = 0;
	size_t blen = strlen(ctx->onboard_bundle_json);

	if (blen < 2 || blen > 4000)
		return -EINVAL;
	if (zm_dh1536_keypair(priv_r, pub_r) < 0 ||
	    zm_dh1536_shared_sha256(pke, priv_r, dhkey) < 0 ||
	    zm_csprng(n2, 16) < 0 || zm_csprng(iv, 16) < 0) {
		zm_memzero_explicit(priv_r, sizeof(priv_r));
		return -EINVAL;
	}

	zm_wsc_derive_keys(dhkey, n1, agent_al_mac, n2, auth_key, kw_key);
	int rc = zm_aes128_cbc_encrypt_pkcs7(kw_key, iv,
					     (const uint8_t *)ctx->onboard_bundle_json,
					     blen, cipher, sizeof(cipher), &clen);
	if (rc == 0) {
		size_t first_c = (clen > ZML2_FIRST_CHUNK_MAX) ? ZML2_FIRST_CHUNK_MAX : clen;

		memcpy(vpay, ZTE_1905_OUI, 3);
		memcpy(vpay + 3, "ZML2", 4);
		vpay[7] = ZML2_SUB_ONBOARD_OFFER;
		memcpy(vpay + 8, ctx->al_mac, 6);
		memcpy(vpay + 14, n2, 16);
		memcpy(vpay + 30, pub_r, ZM_DH1536_PUB_LEN);
		memcpy(vpay + 222, iv, 16);
		wr_be16(vpay + 270, (uint16_t)clen);
		memcpy(vpay + 272, cipher, first_c);
		zm_hmac_sha256_2(auth_key, 32, vpay, 238, cipher, clen, hmac);
		memcpy(vpay + 238, hmac, 32);

		if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) ||
		    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_VENDOR_SPECIFIC,
			     vpay, (uint16_t)(272U + first_c))) {
			rc = -ENOSPC;
		} else {
			size_t cpos = first_c;
			while (cpos < clen) {
				size_t part = clen - cpos;
				if (part > ZML2_CONT_CHUNK_MAX)
					part = ZML2_CONT_CHUNK_MAX;
				memcpy(vpay, ZTE_1905_OUI, 3);
				memcpy(vpay + 3, "ZML2", 4);
				vpay[7] = ZML2_SUB_ONBOARD_PART;
				wr_be16(vpay + 8, (uint16_t)cpos);
				wr_be16(vpay + 10, (uint16_t)part);
				memcpy(vpay + 12, cipher + cpos, part);
				if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_VENDOR_SPECIFIC,
					     vpay, (uint16_t)(12U + part))) {
					rc = -ENOSPC;
					break;
				}
				cpos += part;
			}
		}

		if (rc == 0) {
			memcpy(ctx->last_offer_agent_mac, agent_al_mac, 6);
			memcpy(ctx->last_offer_auth_key, auth_key, 32);
			ctx->has_offer_session = true;

			rc = send_cmdu_tlvs(ctx, rx_ifindex, dst_mac,
					    CMDU_VENDOR_SPECIFIC, alloc_mid(ctx),
					    false, tlvs, off);
		}
	}

	zm_memzero_explicit(priv_r, sizeof(priv_r));
	zm_memzero_explicit(dhkey, sizeof(dhkey));
	zm_memzero_explicit(auth_key, sizeof(auth_key));
	zm_memzero_explicit(kw_key, sizeof(kw_key));
	return rc;
}

static int parse_json_int_field(const char *jstr, const char *key, int defval)
{
	const char *p = strstr(jstr, key);
	if (!p)
		return defval;
	p += strlen(key);
	while (*p == ' ' || *p == '\t')
		p++;
	if (*p < '0' || *p > '9')
		return defval;
	return atoi(p);
}

static void handle_zml2_cmdu(struct i1905_ctx *ctx, int rx_ifindex,
			     const char *rx_ifname, bool is_wired_rx,
			     const uint8_t src_mac[6],
			     const uint8_t *tlvs, size_t tlvs_len,
			     const uint8_t *head_v, size_t head_vlen,
			     int64_t now_mono)
{
	bool pair_open = (now_mono < ctx->pair_until_mono);
	bool auto_wired = is_wired_rx && (ctx->proto_mode == PROTO_MODE_ZWRT_HYBRID);

	if ((!pair_open && !auto_wired) || head_vlen < 10)
		return;

	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (ctx->peers[i].used &&
		    (memcmp(ctx->peers[i].al_mac, src_mac, 6) == 0 ||
		     memcmp(ctx->peers[i].src_mac, src_mac, 6) == 0)) {
			ctx->peers[i].is_zwrt = true;
			ctx->peers[i].is_zte_oem = false;
			snprintf(ctx->peers[i].vendor, sizeof(ctx->peers[i].vendor), "ZWRT");
			break;
		}
	}

	uint8_t sub = head_v[7];
	if (sub == ZML2_SUB_CTRL_ANNOUNCE && ctx->is_unconfigured_agent) {
		if (!pair_open && (now_mono - ctx->last_auto_req_mono) < 5)
			return;
		ctx->last_auto_req_mono = now_mono;
		(void)i1905_send_zwrt_onboard_req(ctx, src_mac, rx_ifindex, now_mono);
		if (ctx->ev_cb)
			ctx->ev_cb(ctx->cb_priv, "ctrl_detected", src_mac, rx_ifname, "{}");
	} else if (sub == ZML2_SUB_CTRL_ANNOUNCE && ctx->is_controller &&
		   memcmp(src_mac, ctx->al_mac, 6) != 0) {
		uint16_t jlen = rd_be16(head_v + 8);
		char jstr[280];
		bool peer_est = true;
		int peer_tier = -1;
		int peer_wac = 0;

		if (10U + jlen <= head_vlen) {
			size_t cp = (jlen < sizeof(jstr) - 1) ? jlen : (sizeof(jstr) - 1);
			memcpy(jstr, head_v + 10, cp);
			jstr[cp] = '\0';
			if (strstr(jstr, "\"established\":0") != NULL)
				peer_est = false;
			peer_tier = parse_json_int_field(jstr, "\"tier\":", -1);
			peer_wac = parse_json_int_field(jstr, "\"wired_ac\":", 0);
		}
		if (peer_tier < 0)
			peer_tier = peer_est ? (int)ZWRT_TIER_EXPLICIT_CTRL : (int)ZWRT_TIER_AUTO_STANDALONE;

		bool should_yield = (!ctx->is_established_ctrl && peer_est);
		if (!should_yield && auto_wired &&
		    ctx->role_tier == ZWRT_TIER_AUTO_STANDALONE &&
		    peer_tier >= (int)ZWRT_TIER_AUTO_STANDALONE) {
			int my_wac = ctx->is_wired_ac ? 1 : 0;
			if (peer_tier > (int)ctx->role_tier ||
			    (peer_tier == (int)ctx->role_tier && peer_wac > my_wac) ||
			    (peer_tier == (int)ctx->role_tier && peer_wac == my_wac &&
			     memcmp(src_mac, ctx->al_mac, 6) < 0))
				should_yield = true;
		}

		if (should_yield) {
			if (!pair_open && (now_mono - ctx->last_auto_req_mono) < 5)
				return;
			ctx->last_auto_req_mono = now_mono;
			if (ctx->ev_cb) {
				char evbuf[96];
				snprintf(evbuf, sizeof(evbuf),
					 "{\"auto_wired\":%d,\"peer_tier\":%d}",
					 auto_wired ? 1 : 0, peer_tier);
				ctx->ev_cb(ctx->cb_priv, "established_ctrl_seen",
					   src_mac, rx_ifname, evbuf);
			}
		} else if (pair_open && ctx->ev_cb) {
			ctx->ev_cb(ctx->cb_priv, "controller_conflict",
				   src_mac, rx_ifname, "{}");
		}
	} else if (sub == ZML2_SUB_ONBOARD_REQ && ctx->is_controller && ctx->enabled) {
		if (!pair_open && ctx->role_tier < ZWRT_TIER_AUTO_STANDALONE)
			return;
		if (head_vlen < 224)
			return;
		const uint8_t *agent_mac = head_v + 8;
		const uint8_t *n1 = head_v + 14;
		const uint8_t *pke = head_v + 30;
		uint16_t mlen = rd_be16(head_v + 222);
		if (224U + mlen > head_vlen)
			return;
		if (!pair_open && ctx->has_offer_session &&
		    memcmp(agent_mac, ctx->last_offer_agent_mac, 6) == 0 &&
		    (now_mono - ctx->last_auto_offer_mono) < 2)
			return;
		ctx->last_auto_offer_mono = now_mono;
		if (send_zwrt_onboard_offer(ctx, rx_ifindex, src_mac,
					    agent_mac, n1, pke) == 0 && ctx->ev_cb) {
			ctx->ev_cb(ctx->cb_priv, "onboard_offered", agent_mac, rx_ifname, "{}");
		}
	} else if (sub == ZML2_SUB_ONBOARD_OFFER && ctx->is_unconfigured_agent &&
		   ctx->has_ephemeral_dh) {
		static uint8_t reasm_cipher[4112], plain[4112];
		if (head_vlen < 272)
			return;
		const uint8_t *ctrl_mac = head_v + 8;
		const uint8_t *n2 = head_v + 14;
		const uint8_t *pkr = head_v + 30;
		const uint8_t *iv = head_v + 222;
		const uint8_t *rx_hmac = head_v + 238;
		uint16_t total_clen = rd_be16(head_v + 270);
		if (total_clen == 0 || (total_clen & 15U) != 0 || total_clen > 4096)
			return;

		size_t first_part = head_vlen - 272U;
		if (first_part > total_clen)
			return;
		memcpy(reasm_cipher, head_v + 272, first_part);
		size_t filled = first_part;

		if (filled < total_clen) {
			size_t toff = 0;
			while (toff + 3U <= tlvs_len) {
				uint8_t t = tlvs[toff];
				uint16_t l = rd_be16(tlvs + toff + 1U);
				if (t == 0x00U || toff + 3U + l > tlvs_len)
					break;
				const uint8_t *tv = tlvs + toff + 3U;
				if (t == TLV_VENDOR_SPECIFIC && l >= 12 &&
				    memcmp(tv, ZTE_1905_OUI, 3) == 0 &&
				    memcmp(tv + 3, "ZML2", 4) == 0 &&
				    tv[7] == ZML2_SUB_ONBOARD_PART) {
					uint16_t cpos = rd_be16(tv + 8);
					uint16_t cl = rd_be16(tv + 10);
					if (12U + cl <= l && cpos == filled &&
					    (size_t)cpos + cl <= total_clen) {
						memcpy(reasm_cipher + cpos, tv + 12, cl);
						filled += cl;
					}
				}
				toff += 3U + l;
			}
		}
		if (filled != total_clen)
			return;

		uint8_t dhkey[32], auth_key[32], kw_key[16], calc_hmac[32];
		size_t plen = 0;

		if (zm_dh1536_shared_sha256(pkr, ctx->eph_priv, dhkey) < 0)
			return;
		zm_wsc_derive_keys(dhkey, ctx->eph_nonce, ctx->al_mac, n2, auth_key, kw_key);
		zm_hmac_sha256_2(auth_key, 32, head_v, 238, reasm_cipher, total_clen, calc_hmac);

		if (zm_const_time_eq(rx_hmac, calc_hmac, 32) &&
		    zm_aes128_cbc_decrypt_pkcs7(kw_key, iv, reasm_cipher, total_clen,
						plain, sizeof(plain) - 1, &plen) == 0) {
			plain[plen] = '\0';
			zm_memzero_explicit(ctx->eph_priv, sizeof(ctx->eph_priv));
			ctx->has_ephemeral_dh = false;

			uint8_t ack_tlv[160], ack_v[48], ack_mac[32];
			size_t aoff = 0;
			compute_zml2_ack_hmac(auth_key, ctx->al_mac, ctrl_mac, ack_mac);
			memcpy(ack_v, ZTE_1905_OUI, 3);
			memcpy(ack_v + 3, "ZML2", 4);
			ack_v[7] = ZML2_SUB_ONBOARD_ACK;
			memcpy(ack_v + 8, ctx->al_mac, 6);
			memcpy(ack_v + 14, ack_mac, 32);
			if (tlv_put(ack_tlv, sizeof(ack_tlv), &aoff, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) &&
			    tlv_put(ack_tlv, sizeof(ack_tlv), &aoff, TLV_VENDOR_SPECIFIC, ack_v, 46))
				(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
						     CMDU_VENDOR_SPECIFIC, alloc_mid(ctx),
						     false, ack_tlv, aoff);

			if (ctx->ev_cb)
				ctx->ev_cb(ctx->cb_priv, "onboard_offer_verified",
					   ctrl_mac, rx_ifname, (const char *)plain);
			zm_memzero_explicit(plain, sizeof(plain));
		}
		zm_memzero_explicit(dhkey, sizeof(dhkey));
		zm_memzero_explicit(auth_key, sizeof(auth_key));
		zm_memzero_explicit(kw_key, sizeof(kw_key));
	} else if (sub == ZML2_SUB_ONBOARD_ACK && ctx->is_controller &&
		   ctx->has_offer_session && head_vlen >= 46) {
		uint8_t exp_hmac[32];
		const uint8_t *agent_mac = head_v + 8;

		if (memcmp(agent_mac, ctx->last_offer_agent_mac, 6) != 0)
			return;
		compute_zml2_ack_hmac(ctx->last_offer_auth_key, agent_mac,
				      ctx->al_mac, exp_hmac);
		if (!zm_const_time_eq(head_v + 14, exp_hmac, 32))
			return;

		zm_memzero_explicit(ctx->last_offer_auth_key, sizeof(ctx->last_offer_auth_key));
		ctx->has_offer_session = false;
		ctx->pair_until_mono = 0;
		if (ctx->ev_cb)
			ctx->ev_cb(ctx->cb_priv, "onboard_ack", agent_mac, rx_ifname, "{}");
	}
}

/* -------- Clean-Room WSC 2.0 2-Step (M1/M2) & 8-Step (M1..M8) Engine -------- */

struct wsc_m1_parsed {
	bool has_mac;
	bool has_n1;
	bool has_pke;
	bool has_uuid;
	uint8_t mac[6];
	uint8_t uuid_e[16];
	uint8_t n1[16];
	uint8_t pke[ZM_DH1536_PUB_LEN];
	uint8_t rf_bands; /* bit0=2.4G, bit1=5G */
	uint16_t auth_flags;
	uint16_t encr_flags;
	uint16_t dev_pwd_id;
	uint8_t vendor_oui[3];
	bool has_vendor_oui;
	char manufacturer[36];
	char model_name[36];
};

static bool parse_wsc_m1(const uint8_t *m1, size_t m1_len, struct wsc_m1_parsed *out)
{
	size_t off = 0;
	uint8_t msg_type = 0;

	memset(out, 0, sizeof(*out));
	out->rf_bands = 1;
	out->dev_pwd_id = 0x0004U;
	while (off + 4U <= m1_len) {
		uint16_t attr = rd_be16(m1 + off);
		uint16_t alen = rd_be16(m1 + off + 2U);
		if (off + 4U + alen > m1_len)
			return false;
		const uint8_t *av = m1 + off + 4U;

		switch (attr) {
		case 0x1022U:
			if (alen == 1) msg_type = av[0];
			break;
		case 0x1020U:
			if (alen == 6) { memcpy(out->mac, av, 6); out->has_mac = true; }
			break;
		case 0x1047U:
			if (alen == 16) { memcpy(out->uuid_e, av, 16); out->has_uuid = true; }
			break;
		case 0x101AU:
			if (alen == 16) { memcpy(out->n1, av, 16); out->has_n1 = true; }
			break;
		case 0x1032U:
			if (alen == ZM_DH1536_PUB_LEN) {
				memcpy(out->pke, av, ZM_DH1536_PUB_LEN);
				out->has_pke = true;
			}
			break;
		case 0x103CU:
			if (alen == 1) out->rf_bands = av[0];
			break;
		case 0x1004U:
			if (alen == 2) out->auth_flags = rd_be16(av);
			break;
		case 0x1010U:
			if (alen == 2) out->encr_flags = rd_be16(av);
			break;
		case 0x1012U:
			if (alen == 2) out->dev_pwd_id = rd_be16(av);
			break;
		case 0x1021U:
			sanitize_utf8_str(av, alen, out->manufacturer, sizeof(out->manufacturer));
			break;
		case 0x1023U:
			sanitize_utf8_str(av, alen, out->model_name, sizeof(out->model_name));
			break;
		case 0x1049U:
			if (alen >= 3 && memcmp(av, WFA_WSC_OUI, 3) != 0) {
				memcpy(out->vendor_oui, av, 3);
				out->has_vendor_oui = true;
			}
			break;
		default:
			break;
		}
		off += 4U + alen;
	}
	return msg_type == WSC_MSG_M1 && out->has_mac && out->has_n1 && out->has_pke;
}

static void wsc_clear_sess(struct wsc_registrar_sess *s)
{
	if (s)
		zm_memzero_explicit(s, sizeof(*s));
}

static void wsc_prune_sessions(struct i1905_ctx *ctx, int64_t now_mono)
{
	for (unsigned int i = 0; i < I1905_WSC_MAX_SESSIONS; i++) {
		if (ctx->wsc_sess[i].used && (now_mono - ctx->wsc_sess[i].ts_mono) > 30)
			wsc_clear_sess(&ctx->wsc_sess[i]);
	}
}

static struct wsc_registrar_sess *wsc_alloc_sess(struct i1905_ctx *ctx,
						 const uint8_t al_mac[6],
						 int64_t now_mono)
{
	int free_i = -1, old_i = 0;
	int64_t old_ts = INT64_MAX;

	wsc_prune_sessions(ctx, now_mono);
	for (unsigned int i = 0; i < I1905_WSC_MAX_SESSIONS; i++) {
		if (ctx->wsc_sess[i].used &&
		    memcmp(ctx->wsc_sess[i].al_mac, al_mac, 6) == 0) {
			wsc_clear_sess(&ctx->wsc_sess[i]);
			return &ctx->wsc_sess[i];
		}
		if (!ctx->wsc_sess[i].used && free_i < 0)
			free_i = (int)i;
		else if (ctx->wsc_sess[i].used && ctx->wsc_sess[i].ts_mono < old_ts) {
			old_ts = ctx->wsc_sess[i].ts_mono;
			old_i = (int)i;
		}
	}
	int idx = (free_i >= 0) ? free_i : old_i;
	wsc_clear_sess(&ctx->wsc_sess[idx]);
	return &ctx->wsc_sess[idx];
}

static struct wsc_registrar_sess *wsc_find_sess(struct i1905_ctx *ctx,
						const uint8_t src_mac[6],
						const uint8_t *opt_n2,
						int64_t now_mono)
{
	wsc_prune_sessions(ctx, now_mono);
	for (unsigned int i = 0; i < I1905_WSC_MAX_SESSIONS; i++) {
		struct wsc_registrar_sess *s = &ctx->wsc_sess[i];
		if (!s->used)
			continue;
		if (opt_n2 && memcmp(s->n2, opt_n2, 16) == 0)
			return s;
		if (!opt_n2 && (memcmp(s->src_mac, src_mac, 6) == 0 ||
				memcmp(s->al_mac, src_mac, 6) == 0))
			return s;
	}
	return NULL;
}

static void send_wsc_m2d(struct i1905_ctx *ctx, int rx_ifindex,
			 const uint8_t dst_mac[6], uint16_t rx_mid,
			 const struct wsc_m1_parsed *m1)
{
	uint8_t m2d[192], tlvs[224], n2[16], uuid_r[16];
	size_t moff = 0, off = 0;
	static const uint8_t wsc_v2_ext[6] = { 0x00, 0x37, 0x2A, 0x00, 0x01, 0x20 };

	if (zm_csprng(n2, 16) < 0)
		return;
	memset(uuid_r, 0x5A, 10);
	memcpy(uuid_r + 10, ctx->al_mac, 6);

	if (!wsc_put_u8(m2d, sizeof(m2d), &moff, 0x104AU, 0x10U) ||
	    !wsc_put_u8(m2d, sizeof(m2d), &moff, 0x1022U, WSC_MSG_M2D) ||
	    !wsc_put(m2d, sizeof(m2d), &moff, 0x101AU, m1->n1, 16) ||
	    !wsc_put(m2d, sizeof(m2d), &moff, 0x1039U, n2, 16) ||
	    !wsc_put(m2d, sizeof(m2d), &moff, 0x1048U, uuid_r, 16) ||
	    !wsc_put_be16(m2d, sizeof(m2d), &moff, 0x1004U, 0x0061U) ||
	    !wsc_put_be16(m2d, sizeof(m2d), &moff, 0x1010U, 0x0009U) ||
	    !wsc_put_u8(m2d, sizeof(m2d), &moff, 0x100DU, 0x01U) ||
	    !wsc_put_be16(m2d, sizeof(m2d), &moff, 0x1008U, 0x2080U) ||
	    !wsc_put(m2d, sizeof(m2d), &moff, 0x1021U, "ZWRT", 4) ||
	    !wsc_put(m2d, sizeof(m2d), &moff, 0x1023U, "ZWRT-Mesh", 9) ||
	    !wsc_put(m2d, sizeof(m2d), &moff, 0x1024U, "2.2", 3) ||
	    !wsc_put(m2d, sizeof(m2d), &moff, 0x1042U, "00000000", 8) ||
	    !wsc_put_u8(m2d, sizeof(m2d), &moff, 0x103CU, m1->rf_bands) ||
	    !wsc_put_be16(m2d, sizeof(m2d), &moff, 0x1002U, 0x0000U) ||
	    !wsc_put_be16(m2d, sizeof(m2d), &moff, 0x1009U, 0x0000U) ||
	    !wsc_put(m2d, sizeof(m2d), &moff, 0x1049U, wsc_v2_ext, sizeof(wsc_v2_ext)))
		return;

	if (tlv_put(tlvs, sizeof(tlvs), &off, TLV_WSC, m2d, (uint16_t)moff))
		(void)send_cmdu_tlvs(ctx, rx_ifindex, dst_mac,
				     CMDU_AP_AUTOCONFIG_WSC, rx_mid, false, tlvs, off);
}

static bool build_single_wsc_m2(struct i1905_ctx *ctx,
				const uint8_t *m1_raw, size_t m1_len,
				const struct wsc_m1_parsed *m1,
				const uint8_t peer_al[6],
				const uint8_t pub_r[ZM_DH1536_PUB_LEN],
				const uint8_t dhkey[32],
				const struct i1905_bss_cfg *bss,
				bool teardown,
				bool omit_enc_settings,
				uint8_t *m2_out, size_t m2_cap, size_t *m2_len_out,
				struct wsc_registrar_sess *save_sess)
{
	uint8_t auth_key[32], kw_key[16], n2[16], iv[16], uuid_r[16];
	uint8_t plain[256], enc_settings[320], hmac[32];
	size_t poff = 0, clen = 0, moff = 0;

	if (zm_csprng(n2, 16) < 0 || zm_csprng(iv, 16) < 0)
		return false;

	memset(uuid_r, 0x5A, 10);
	memcpy(uuid_r + 10, ctx->al_mac, 6);
	/* WSC 2.0 KDF MUST use exact 0x1020 MAC bytes from M1 (even if 00:00:00:00:00:00) */
	zm_wsc_derive_keys(dhkey, m1->n1, m1->mac, n2, auth_key, kw_key);

	if (!omit_enc_settings) {
		const char *ssid = teardown ? "TEARDOWN" : bss->ssid;
		const char *key = (teardown || bss->wsc_auth == 0x0001U) ? "" : bss->key;
		uint16_t auth_t = 0x0001U;
		uint16_t encr_t = 0x0001U;
		if (!teardown && key[0] != '\0') {
			uint16_t want = bss->wsc_auth ? bss->wsc_auth : 0x0020U;
			if ((want == 0x0060U || want == 0x0040U) && (m1->auth_flags & 0x0040U))
				auth_t = want;
			else
				auth_t = 0x0020U;
			encr_t = 0x0008U;
		}
		uint8_t map_ext[9] = {
			WFA_WSC_OUI[0], WFA_WSC_OUI[1], WFA_WSC_OUI[2],
			0x00, 0x01, 0x20,
			0x06, 0x01,
			teardown ? 0x10U : (bss->is_backhaul ? 0x40U : 0x20U)
		};

		if (!wsc_put(plain, sizeof(plain), &poff, 0x1045U, ssid, (uint16_t)strlen(ssid)) ||
		    !wsc_put_be16(plain, sizeof(plain), &poff, 0x1003U, auth_t) ||
		    !wsc_put_be16(plain, sizeof(plain), &poff, 0x100FU, encr_t) ||
		    !wsc_put(plain, sizeof(plain), &poff, 0x1027U, key, (uint16_t)strlen(key)) ||
		    !wsc_put(plain, sizeof(plain), &poff, 0x1020U, peer_al, 6) ||
		    !wsc_put(plain, sizeof(plain), &poff, 0x1049U, map_ext, sizeof(map_ext)))
			goto fail;

		zm_hmac_sha256(auth_key, 32, plain, poff, hmac);
		if (!wsc_put(plain, sizeof(plain), &poff, 0x101EU, hmac, 8))
			goto fail;

		memcpy(enc_settings, iv, 16);
		if (zm_aes128_cbc_encrypt_pkcs7(kw_key, iv, plain, poff,
						enc_settings + 16, sizeof(enc_settings) - 16,
						&clen) < 0)
			goto fail;
	}

	static const uint8_t wsc_v2_ext[6] = { 0x00, 0x37, 0x2A, 0x00, 0x01, 0x20 };
	static const uint8_t dev_type[8] = { 0x00, 0x06, 0x00, 0x50, 0xF2, 0x04, 0x00, 0x01 };
	static const uint8_t os_ver[4] = { 0x80, 0x00, 0x00, 0x01 };
	const char *model_str = ctx->model[0] ? ctx->model : "ZXSLC SR1010";
	const char *host_str = ctx->hostname[0] ? ctx->hostname : "ZWRT";
	uint16_t reg_auth_flags = omit_enc_settings ? 0x0021U : 0x0061U;
	uint16_t reg_cfg_methods = omit_enc_settings ? 0x2480U : 0x2080U;
	uint16_t reg_assoc_state = omit_enc_settings ? 0x0000U : 0x0001U;

	if (!wsc_put_u8(m2_out, m2_cap, &moff, 0x104AU, 0x10U) ||
	    !wsc_put_u8(m2_out, m2_cap, &moff, 0x1022U, WSC_MSG_M2) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x101AU, m1->n1, 16) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x1039U, n2, 16) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x1048U, uuid_r, 16) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x1032U, pub_r, ZM_DH1536_PUB_LEN) ||
	    !wsc_put_be16(m2_out, m2_cap, &moff, 0x1004U, reg_auth_flags) ||
	    !wsc_put_be16(m2_out, m2_cap, &moff, 0x1010U, 0x0009U) ||
	    !wsc_put_u8(m2_out, m2_cap, &moff, 0x100DU, 0x01U) ||
	    !wsc_put_be16(m2_out, m2_cap, &moff, 0x1008U, reg_cfg_methods) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x1021U, omit_enc_settings ? "ZWRT" : "ZTE",
		     omit_enc_settings ? 4U : 3U) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x1023U, model_str, (uint16_t)strlen(model_str)) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x1024U, "V3.0", 4) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x1042U, "00000000", 8) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x1054U, dev_type, 8) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x1011U, host_str, (uint16_t)strlen(host_str)) ||
	    !wsc_put_u8(m2_out, m2_cap, &moff, 0x103CU, m1->rf_bands) ||
	    !wsc_put_be16(m2_out, m2_cap, &moff, 0x1002U, reg_assoc_state) ||
	    !wsc_put_be16(m2_out, m2_cap, &moff, 0x1009U, 0x0000U) ||
	    !wsc_put_be16(m2_out, m2_cap, &moff, 0x1012U, 0x0004U) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x102DU, os_ver, 4) ||
	    (!omit_enc_settings && !wsc_put(m2_out, m2_cap, &moff, 0x1018U, enc_settings, (uint16_t)(16U + clen))) ||
	    !wsc_put(m2_out, m2_cap, &moff, 0x1049U, wsc_v2_ext, sizeof(wsc_v2_ext)))
		goto fail;

	/* Authenticator (0x1005) = first 8B of HMAC-SHA256(AuthKey, M1 || M2*) */
	zm_hmac_sha256_2(auth_key, 32, m1_raw, m1_len, m2_out, moff, hmac);
	if (!wsc_put(m2_out, m2_cap, &moff, 0x1005U, hmac, 8))
		goto fail;

	if (save_sess && moff <= sizeof(save_sess->last_msg)) {
		save_sess->used = true;
		save_sess->stage = 2U; /* M2_SENT */
		memcpy(save_sess->al_mac, peer_al, 6);
		memcpy(save_sess->m1_mac, m1->mac, 6);
		save_sess->rf_bands = m1->rf_bands;
		save_sess->auth_flags = m1->auth_flags;
		memcpy(save_sess->n1, m1->n1, 16);
		memcpy(save_sess->n2, n2, 16);
		memcpy(save_sess->auth_key, auth_key, 32);
		memcpy(save_sess->kw_key, kw_key, 16);
		memcpy(save_sess->pke, m1->pke, ZM_DH1536_PUB_LEN);
		memcpy(save_sess->pkr, pub_r, ZM_DH1536_PUB_LEN);
		zm_wsc_derive_psk12_pbc(auth_key, save_sess->psk1, save_sess->psk2);
		(void)zm_csprng(save_sess->r_s1, 16);
		(void)zm_csprng(save_sess->r_s2, 16);
		memcpy(save_sess->last_msg, m2_out, moff);
		save_sess->last_msg_len = moff;
	}

	*m2_len_out = moff;
	zm_memzero_explicit(auth_key, sizeof(auth_key));
	zm_memzero_explicit(kw_key, sizeof(kw_key));
	zm_memzero_explicit(plain, sizeof(plain));
	return true;

fail:
	zm_memzero_explicit(auth_key, sizeof(auth_key));
	zm_memzero_explicit(kw_key, sizeof(kw_key));
	zm_memzero_explicit(plain, sizeof(plain));
	return false;
}

static void handle_controller_wsc_m1(struct i1905_ctx *ctx, int rx_ifindex,
				     const char *rx_ifname, const uint8_t src_mac[6],
				     uint16_t rx_mid, const uint8_t *opt_ruid,
				     const uint8_t *m1_raw, size_t m1_len, int64_t now_mono)
{
	struct wsc_m1_parsed m1;
	static uint8_t tlvs[6144], m2_buf[1024];
	uint8_t priv_r[ZM_DH1536_PRIV_LEN], pub_r[ZM_DH1536_PUB_LEN], dhkey[32];
	size_t off = 0;
	unsigned int built = 0;

	if (!parse_wsc_m1(m1_raw, m1_len, &m1)) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m1_err", "parse_wsc_m1 failed");
		return;
	}

	const uint8_t *peer_al = is_zero_mac(m1.mac) ? src_mac : m1.mac;
	{
		char ddetail[112];
		snprintf(ddetail, sizeof(ddetail),
			 "M1 rf=%u pwd=0x%04x zero_mac=%u vs=%02x:%02x:%02x model=%.*s",
			 m1.rf_bands, m1.dev_pwd_id, is_zero_mac(m1.mac) ? 1U : 0U,
			 m1.vendor_oui[0], m1.vendor_oui[1], m1.vendor_oui[2],
			 28, m1.model_name);
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m1", ddetail);
	}

	uint8_t cur_band = (m1.rf_bands == 2) ? 1U : ((m1.rf_bands == 4) ? 2U : 0U);
	struct i1905_peer *peer = find_or_alloc_peer(ctx, peer_al, src_mac,
						     rx_ifindex, rx_ifname, now_mono);
	if (peer) {
		/* Native ZWRT agents are managed via ZML2 + L3 cfg_push; skip WSC M2 psk2 downgrade */
		if (peer->is_zwrt && ctx->proto_mode == PROTO_MODE_ZWRT_HYBRID)
			return;
		if (opt_ruid)
			peer_learn_radio(peer, opt_ruid, cur_band, true);
		if (m1.manufacturer[0] && !peer->is_zwrt) {
			if (strcasestr(m1.manufacturer, "TP-LINK") != NULL ||
			    strcasestr(m1.manufacturer, "TPLINK") != NULL) {
				snprintf(peer->vendor, sizeof(peer->vendor), "TP-Link");
				peer->is_zte_oem = false;
			} else if (strcasestr(m1.manufacturer, "XIAOMI") != NULL) {
				snprintf(peer->vendor, sizeof(peer->vendor), "Xiaomi");
				peer->is_zte_oem = false;
			} else {
				snprintf(peer->vendor, sizeof(peer->vendor), "%.*s",
					 (int)(sizeof(peer->vendor) - 1U), m1.manufacturer);
				if (strcasestr(m1.manufacturer, "ZTE") != NULL)
					peer->is_zte_oem = true;
			}
		}
		if (m1.model_name[0])
			snprintf(peer->model, sizeof(peer->model), "%.*s",
				 (int)(sizeof(peer->model) - 1U), m1.model_name);

		/*
		 * Security Gate (S1-PRE-06, D4-020):
		 * When wps_gate_1905 is enabled, unknown 1905 Agents require an active
		 * 120s WPS pairing window for initial onboarding, while already-enrolled
		 * or provisioned Agents are always permitted buttonless 0x000A Renew!
		 */
		bool pair_open = (now_mono < ctx->pair_until_mono);
		if (ctx->wps_gate_1905 && !pair_open &&
		    !peer->is_enrolled && !peer->wsc_provisioned) {
			send_wsc_m2d(ctx, rx_ifindex, src_mac, rx_mid, &m1);
			if (ctx->ev_cb) {
				char bjson[160];
				snprintf(bjson, sizeof(bjson),
					 "{\"vendor\":\"%.*s\",\"model\":\"%.*s\"}",
					 40, peer->vendor, 40, peer->model);
				ctx->ev_cb(ctx->cb_priv, "wsc_m1_blocked", peer_al, rx_ifname, bjson);
			}
			return;
		}

		if (peer->last_m1_mono[cur_band] > 0 &&
		    (now_mono - peer->last_m1_mono[cur_band]) < 1)
			return;
		peer->last_m1_mono[cur_band] = now_mono;
	}

	if (zm_dh1536_keypair(priv_r, pub_r) < 0 ||
	    zm_dh1536_shared_sha256(m1.pke, priv_r, dhkey) < 0) {
		zm_memzero_explicit(priv_r, sizeof(priv_r));
		zm_memzero_explicit(dhkey, sizeof(dhkey));
		return;
	}
	zm_memzero_explicit(priv_r, sizeof(priv_r));

	/* Support both single-band (1 or 2) and dual-band (3 = 2.4G|5G) M1 (S1-PRE-20) */
	uint8_t target_band_mask = (m1.rf_bands & 0x03U) ? (m1.rf_bands & 0x03U) : 0x01U;
	bool is_tp_ez = (peer && peer->is_tplink_ez);
	bool single_m2_for_8step = (peer && (peer->is_tplink_ez || strcmp(peer->vendor, "TP-Link") == 0));

	struct wsc_registrar_sess *sess = wsc_alloc_sess(ctx, peer_al, now_mono);
	if (sess) {
		memcpy(sess->src_mac, src_mac, 6);
		if (opt_ruid) {
			memcpy(sess->ruid, opt_ruid, 6);
			sess->has_ruid = true;
		}
		sess->is_tplink_ez = is_tp_ez;
		sess->ts_mono = now_mono;
	}

	if (is_tp_ez) {
		uint8_t b_one = 0x01U;
		(void)tlv_put_tplink_sub(tlvs, sizeof(tlvs), &off, 0x92U, &b_one, 1U);
	}
	if (opt_ruid || !is_tp_ez) {
		(void)tlv_put(tlvs, sizeof(tlvs), &off, TLV_MAP_AP_RADIO_IDENTIFIER,
			      opt_ruid ? opt_ruid : peer_al, 6U);
	}

	for (uint8_t i = 0; i < ctx->bss_count && i < I1905_MAX_BSS_SLOTS; i++) {
		size_t m2_len = 0;
		if (!ctx->bss[i].enabled || !(ctx->bss[i].band_mask & target_band_mask))
			continue;
		if (build_single_wsc_m2(ctx, m1_raw, m1_len, &m1, peer_al, pub_r, dhkey, &ctx->bss[i],
					false, single_m2_for_8step, m2_buf, sizeof(m2_buf), &m2_len,
					(built == 0) ? sess : NULL) &&
		    tlv_put(tlvs, sizeof(tlvs), &off, TLV_WSC, m2_buf, (uint16_t)m2_len)) {
			built++;
			if (single_m2_for_8step)
				break;
		}
	}

	if (built == 0) {
		size_t m2_len = 0;
		struct i1905_bss_cfg dummy;
		memset(&dummy, 0, sizeof(dummy));
		if (build_single_wsc_m2(ctx, m1_raw, m1_len, &m1, peer_al, pub_r, dhkey, &dummy,
					true, single_m2_for_8step, m2_buf, sizeof(m2_buf), &m2_len, sess))
			(void)tlv_put(tlvs, sizeof(tlvs), &off, TLV_WSC, m2_buf, (uint16_t)m2_len);
	}
	zm_memzero_explicit(dhkey, sizeof(dhkey));

	if (is_tp_ez)
		(void)tlv_put_tplink_common_tail(ctx, tlvs, sizeof(tlvs), &off);
	(void)tlv_put_zte_dev_iden_ext_peer(ctx, peer, tlvs, sizeof(tlvs), &off);

	if (off > 0 && send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
				      CMDU_AP_AUTOCONFIG_WSC, rx_mid,
				      false, tlvs, off) == 0) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m2",
				single_m2_for_8step ? "M1->M2 (8-step) sent" : "M1->M2 (2-step) sent");
		if (peer) {
			peer->wsc_last_stage = 2U;
			/* 2-step Agents (ZTE/Multi-AP) complete at M2; TP-Link upgrades to 8/15 on M8/Done */
			if (!single_m2_for_8step) {
				peer->wsc_provisioned = true;
				enroll_mac_runtime(ctx, peer, peer_al, rx_ifname);
			}
		}
		if (ctx->ev_cb && now_mono < ctx->pair_until_mono) {
			char pjson[160];
			snprintf(pjson, sizeof(pjson),
				 "{\"step\":1,\"vendor\":\"%.*s\",\"model\":\"%.*s\"}",
				 40, peer ? peer->vendor : "1905",
				 40, peer ? peer->model : "Agent");
			ctx->ev_cb(ctx->cb_priv, "wsc_pair_progress", peer_al, rx_ifname, pjson);
		}
		if (!single_m2_for_8step)
			(void)i1905_send_policy_config(ctx, peer_al);
	}
}

/*
 * WSC M3 -> M4 (S1-PRE-04, D4-004):
 * Verify M3 Authenticator over M2 || M3*, store E-Hash1/E-Hash2, send R-Hash1/R-Hash2 + Encrypted(R-S1).
 */
static void handle_controller_wsc_m3(struct i1905_ctx *ctx, int rx_ifindex,
				     const char *rx_ifname, const uint8_t src_mac[6],
				     uint16_t rx_mid, const uint8_t *m3, size_t m3_len,
				     int64_t now_mono)
{
	size_t off = 0, auth_off = 0, poff = 0, clen = 0, m4_off = 0, tlv_off = 0;
	bool has_n2 = false, has_eh1 = false, has_eh2 = false, has_auth = false;
	uint8_t n2[16], eh1[32], eh2[32], rx_auth[8], calc_hmac[32];
	uint8_t r_hash1[32], r_hash2[32], iv[16], plain[96], enc[128], m4[512], tlvs[600];
	static const uint8_t wsc_v2_ext[6] = { 0x00, 0x37, 0x2A, 0x00, 0x01, 0x20 };

	while (off + 4U <= m3_len) {
		uint16_t attr = rd_be16(m3 + off);
		uint16_t alen = rd_be16(m3 + off + 2U);
		if (off + 4U + alen > m3_len)
			return;
		const uint8_t *av = m3 + off + 4U;
		if (attr == 0x1039U && alen == 16U) { memcpy(n2, av, 16); has_n2 = true; }
		else if (attr == 0x1014U && alen == 32U) { memcpy(eh1, av, 32); has_eh1 = true; }
		else if (attr == 0x1015U && alen == 32U) { memcpy(eh2, av, 32); has_eh2 = true; }
		else if (attr == 0x1005U && alen == 8U) {
			auth_off = off;
			memcpy(rx_auth, av, 8);
			has_auth = true;
		}
		off += 4U + alen;
	}
	if (!has_n2 || !has_eh1 || !has_eh2 || !has_auth || m3_len > 1024U)
		return;

	struct wsc_registrar_sess *s = wsc_find_sess(ctx, src_mac, n2, now_mono);
	if (!s || s->stage != 2U) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m3_err", "no sess or stage!=2");
		return;
	}

	zm_hmac_sha256_2(s->auth_key, 32, s->last_msg, s->last_msg_len, m3, auth_off, calc_hmac);
	if (!zm_const_time_eq(rx_auth, calc_hmac, 8)) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m3_err", "M3 auth HMAC mismatch");
		return;
	}

	memcpy(s->e_hash1, eh1, 32);
	memcpy(s->e_hash2, eh2, 32);
	zm_wsc_secret_hash(s->auth_key, s->r_s1, s->psk1, s->pke, s->pkr, r_hash1);
	zm_wsc_secret_hash(s->auth_key, s->r_s2, s->psk2, s->pke, s->pkr, r_hash2);

	if (zm_csprng(iv, 16) < 0)
		return;
	if (!wsc_put(plain, sizeof(plain), &poff, 0x103FU, s->r_s1, 16) ||
	    !wsc_put(plain, sizeof(plain), &poff, 0x1049U, wsc_v2_ext, sizeof(wsc_v2_ext)))
		return;
	zm_hmac_sha256(s->auth_key, 32, plain, poff, calc_hmac);
	if (!wsc_put(plain, sizeof(plain), &poff, 0x101EU, calc_hmac, 8))
		return;

	memcpy(enc, iv, 16);
	if (zm_aes128_cbc_encrypt_pkcs7(s->kw_key, iv, plain, poff,
					enc + 16, sizeof(enc) - 16, &clen) < 0)
		return;

	if (!wsc_put_u8(m4, sizeof(m4), &m4_off, 0x104AU, 0x10U) ||
	    !wsc_put_u8(m4, sizeof(m4), &m4_off, 0x1022U, WSC_MSG_M4) ||
	    !wsc_put(m4, sizeof(m4), &m4_off, 0x101AU, s->n1, 16) ||
	    !wsc_put(m4, sizeof(m4), &m4_off, 0x103DU, r_hash1, 32) ||
	    !wsc_put(m4, sizeof(m4), &m4_off, 0x103EU, r_hash2, 32) ||
	    !wsc_put(m4, sizeof(m4), &m4_off, 0x1018U, enc, (uint16_t)(16U + clen)) ||
	    !wsc_put(m4, sizeof(m4), &m4_off, 0x1049U, wsc_v2_ext, sizeof(wsc_v2_ext)))
		return;

	zm_hmac_sha256_2(s->auth_key, 32, m3, m3_len, m4, m4_off, calc_hmac);
	if (!wsc_put(m4, sizeof(m4), &m4_off, 0x1005U, calc_hmac, 8))
		return;

	if (s->is_tplink_ez) {
		uint8_t b_one = 0x01U;
		(void)tlv_put_tplink_sub(tlvs, sizeof(tlvs), &tlv_off, 0x92U, &b_one, 1U);
	}
	if (s->has_ruid)
		(void)tlv_put(tlvs, sizeof(tlvs), &tlv_off, TLV_MAP_AP_RADIO_IDENTIFIER, s->ruid, 6);
	if (tlv_put(tlvs, sizeof(tlvs), &tlv_off, TLV_WSC, m4, (uint16_t)m4_off) &&
	    (!s->is_tplink_ez || tlv_put_tplink_common_tail(ctx, tlvs, sizeof(tlvs), &tlv_off)) &&
	    send_cmdu_tlvs(ctx, rx_ifindex, src_mac, CMDU_AP_AUTOCONFIG_WSC,
			   rx_mid, false, tlvs, tlv_off) == 0) {
		memcpy(s->last_msg, m4, m4_off);
		s->last_msg_len = m4_off;
		s->stage = 4U;
		s->ts_mono = now_mono;
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m4", "M3->M4 OK");
	}
	zm_memzero_explicit(plain, sizeof(plain));
}

/*
 * WSC M5 -> M6 (S1-PRE-04, D4-005):
 * Verify M5 Authenticator over M4 || M5*, decrypt E-S1 & verify E-Hash1, send Encrypted(R-S2).
 */
static void handle_controller_wsc_m5(struct i1905_ctx *ctx, int rx_ifindex,
				     const char *rx_ifname, const uint8_t src_mac[6],
				     uint16_t rx_mid, const uint8_t *m5, size_t m5_len,
				     int64_t now_mono)
{
	size_t off = 0, auth_off = 0, enc_len = 0, plen = 0;
	bool has_n2 = false, has_auth = false, has_es1 = false, kw_ok = false;
	const uint8_t *enc_ptr = NULL;
	uint8_t n2[16], rx_auth[8], calc_hmac[32], es1[16], plain[256];
	static const uint8_t wsc_v2_ext[6] = { 0x00, 0x37, 0x2A, 0x00, 0x01, 0x20 };

	while (off + 4U <= m5_len) {
		uint16_t attr = rd_be16(m5 + off);
		uint16_t alen = rd_be16(m5 + off + 2U);
		if (off + 4U + alen > m5_len)
			return;
		const uint8_t *av = m5 + off + 4U;
		if (attr == 0x1039U && alen == 16U) { memcpy(n2, av, 16); has_n2 = true; }
		else if (attr == 0x1018U && alen >= 32U) { enc_ptr = av; enc_len = alen; }
		else if (attr == 0x1005U && alen == 8U) {
			auth_off = off;
			memcpy(rx_auth, av, 8);
			has_auth = true;
		}
		off += 4U + alen;
	}
	if (!has_n2 || !has_auth || !enc_ptr || ((enc_len - 16U) & 15U) != 0 || m5_len > 1024U)
		return;

	struct wsc_registrar_sess *s = wsc_find_sess(ctx, src_mac, n2, now_mono);
	if (!s || s->stage != 4U) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m5_err", "no sess or stage!=4");
		return;
	}

	zm_hmac_sha256_2(s->auth_key, 32, s->last_msg, s->last_msg_len, m5, auth_off, calc_hmac);
	if (!zm_const_time_eq(rx_auth, calc_hmac, 8)) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m5_err", "M5 auth HMAC mismatch");
		return;
	}

	if (zm_aes128_cbc_decrypt_pkcs7(s->kw_key, enc_ptr, enc_ptr + 16U, enc_len - 16U,
					plain, sizeof(plain), &plen) < 0) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m5_err", "M5 AES decrypt fail");
		return;
	}

	size_t soff = 0;
	while (soff + 4U <= plen) {
		uint16_t sa = rd_be16(plain + soff);
		uint16_t sl = rd_be16(plain + soff + 2U);
		if (soff + 4U + sl > plen)
			break;
		const uint8_t *sv = plain + soff + 4U;
		if (sa == 0x1016U && sl == 16U) {
			memcpy(es1, sv, 16);
			has_es1 = true;
		} else if (sa == 0x101EU && sl == 8U) {
			zm_hmac_sha256(s->auth_key, 32, plain, soff, calc_hmac);
			kw_ok = zm_const_time_eq(sv, calc_hmac, 8);
		}
		soff += 4U + sl;
	}
	zm_memzero_explicit(plain, sizeof(plain));
	if (!has_es1 || !kw_ok)
		return;

	zm_wsc_secret_hash(s->auth_key, es1, s->psk1, s->pke, s->pkr, calc_hmac);
	zm_memzero_explicit(es1, sizeof(es1));
	if (!zm_const_time_eq(calc_hmac, s->e_hash1, 32)) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m5_err", "M5 E-Hash1 mismatch");
		return;
	}

	uint8_t iv[16], p6[96], enc6[128], m6[512], tlvs[600];
	size_t poff = 0, clen = 0, m6_off = 0, tlv_off = 0;

	if (zm_csprng(iv, 16) < 0)
		return;
	if (!wsc_put(p6, sizeof(p6), &poff, 0x1040U, s->r_s2, 16) ||
	    !wsc_put(p6, sizeof(p6), &poff, 0x1049U, wsc_v2_ext, sizeof(wsc_v2_ext)))
		return;
	zm_hmac_sha256(s->auth_key, 32, p6, poff, calc_hmac);
	if (!wsc_put(p6, sizeof(p6), &poff, 0x101EU, calc_hmac, 8))
		return;

	memcpy(enc6, iv, 16);
	if (zm_aes128_cbc_encrypt_pkcs7(s->kw_key, iv, p6, poff,
					enc6 + 16, sizeof(enc6) - 16, &clen) < 0)
		return;
	zm_memzero_explicit(p6, sizeof(p6));

	if (!wsc_put_u8(m6, sizeof(m6), &m6_off, 0x104AU, 0x10U) ||
	    !wsc_put_u8(m6, sizeof(m6), &m6_off, 0x1022U, WSC_MSG_M6) ||
	    !wsc_put(m6, sizeof(m6), &m6_off, 0x101AU, s->n1, 16) ||
	    !wsc_put(m6, sizeof(m6), &m6_off, 0x1018U, enc6, (uint16_t)(16U + clen)) ||
	    !wsc_put(m6, sizeof(m6), &m6_off, 0x1049U, wsc_v2_ext, sizeof(wsc_v2_ext)))
		return;

	zm_hmac_sha256_2(s->auth_key, 32, m5, m5_len, m6, m6_off, calc_hmac);
	if (!wsc_put(m6, sizeof(m6), &m6_off, 0x1005U, calc_hmac, 8))
		return;

	if (s->is_tplink_ez) {
		uint8_t b_one = 0x01U;
		(void)tlv_put_tplink_sub(tlvs, sizeof(tlvs), &tlv_off, 0x92U, &b_one, 1U);
	}
	if (s->has_ruid)
		(void)tlv_put(tlvs, sizeof(tlvs), &tlv_off, TLV_MAP_AP_RADIO_IDENTIFIER, s->ruid, 6);
	if (tlv_put(tlvs, sizeof(tlvs), &tlv_off, TLV_WSC, m6, (uint16_t)m6_off) &&
	    (!s->is_tplink_ez || tlv_put_tplink_common_tail(ctx, tlvs, sizeof(tlvs), &tlv_off)) &&
	    send_cmdu_tlvs(ctx, rx_ifindex, src_mac, CMDU_AP_AUTOCONFIG_WSC,
			   rx_mid, false, tlvs, tlv_off) == 0) {
		memcpy(s->last_msg, m6, m6_off);
		s->last_msg_len = m6_off;
		s->stage = 6U;
		s->ts_mono = now_mono;
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m6", "M5->M6 OK");
	}
}

/*
 * Append one standard WSC 2.0 §8.5.8 `0x100E Credential` container into M8 plaintext
 * (S1-PRE-05, D4-007).
 */
static bool wsc_put_m8_credential(uint8_t *plain, size_t plain_cap, size_t *poff,
				  uint8_t net_idx, const struct i1905_bss_cfg *bss,
				  bool teardown, bool allow_bh_share, uint16_t m1_auth_flags,
				  const uint8_t enrollee_mac[6])
{
	uint8_t cred[256];
	size_t coff = 0;
	const char *ssid = teardown ? "TEARDOWN" : bss->ssid;
	const char *key = (teardown || bss->wsc_auth == 0x0001U) ? "" : bss->key;
	uint16_t auth_t = 0x0001U;
	uint16_t encr_t = 0x0001U;

	if (!teardown && key[0] != '\0') {
		uint16_t want = bss->wsc_auth ? bss->wsc_auth : 0x0020U;
		if ((want == 0x0060U || want == 0x0040U) && (m1_auth_flags & 0x0040U))
			auth_t = want;
		else
			auth_t = 0x0020U;
		encr_t = 0x0008U;
	}

	uint8_t map_ext[12] = {
		WFA_WSC_OUI[0], WFA_WSC_OUI[1], WFA_WSC_OUI[2],
		0x00, 0x01, 0x20, /* Version2 = 2.0 */
		0x01, 0x01, 0x01, /* NetworkKeyShareable = TRUE */
		0x06, 0x01,
		teardown ? 0x10U : (bss->is_backhaul ? 0x40U : (allow_bh_share ? 0x60U : 0x20U))
	};

	if (!wsc_put_u8(cred, sizeof(cred), &coff, 0x1026U, net_idx) ||
	    !wsc_put(cred, sizeof(cred), &coff, 0x1045U, ssid, (uint16_t)strlen(ssid)) ||
	    !wsc_put_be16(cred, sizeof(cred), &coff, 0x1003U, auth_t) ||
	    !wsc_put_be16(cred, sizeof(cred), &coff, 0x100FU, encr_t) ||
	    !wsc_put_u8(cred, sizeof(cred), &coff, 0x1028U, 1U) ||
	    !wsc_put(cred, sizeof(cred), &coff, 0x1027U, key, (uint16_t)strlen(key)) ||
	    !wsc_put(cred, sizeof(cred), &coff, 0x1020U, enrollee_mac, 6) ||
	    !wsc_put(cred, sizeof(cred), &coff, 0x1049U, map_ext, sizeof(map_ext)))
		return false;

	bool ok = wsc_put(plain, plain_cap, poff, 0x100EU, cred, (uint16_t)coff);
	zm_memzero_explicit(cred, sizeof(cred));
	return ok;
}

static size_t json_escape_copy(char *dst, size_t cap, const char *src)
{
	size_t o = 0;

	if (!src) {
		if (cap > 0)
			dst[0] = '\0';
		return 0;
	}
	for (size_t i = 0; src[i] != '\0' && o + 2U < cap; i++) {
		unsigned char c = (unsigned char)src[i];
		if (c == '"' || c == '\\') {
			if (o + 3U >= cap)
				break;
			dst[o++] = '\\';
			dst[o++] = (char)c;
		} else if (c >= 0x20U) {
			dst[o++] = (char)c;
		}
	}
	if (cap > 0)
		dst[o] = '\0';
	return o;
}

/*
 * Build clean-room TP-Link EasyMesh (易展) M8 Credential (0x100E) + cap_al_mac:
 *  - Inside 0x100E: 0x1026/0x1045/0x1003/0x100F/0x1027, 0x1049 V1 Identity IE
 *    (CRC-32 of PKr embedded at payload[4,6,8,10]), V2 sub 0x03 (32B Mesh token),
 *    V2 sub 0x04 (identity_ver=0x0000), V2 sub 0x02 (LZMA1-compressed CSM v1
 *    wireless JSON), and 0x1020 MACAddress.
 *  - Outside 0x100E: 0x1049 V2 sub 0x06 (cap_al_mac).
 */
static bool wsc_put_tplink_m8_credential(const struct i1905_ctx *ctx,
					 const struct wsc_registrar_sess *s,
					 const struct i1905_bss_cfg *bss,
					 uint8_t *plain, size_t plain_cap,
					 size_t *poff)
{
	uint8_t cred[1088];
	size_t coff = 0;
	const char *ssid = (bss && bss->ssid[0] != '\0') ? bss->ssid : "ZWRT";
	const char *key = (bss && bss->wsc_auth != 0x0001U) ? bss->key : "";
	bool has_key = (key[0] != '\0');
	uint8_t mid_buf[9];
	char bh_ssid[9];
	const char *bh_key = (has_key && strlen(key) >= 8U) ? key : "ZWRT666E12345678";
	uint16_t auth_t = 0x0020U; /* WPA2-PSK for hidden backhaul credential */
	uint16_t encr_t = 0x0008U; /* AES */

	build_tplink_ctrl_mesh_id(ctx, mid_buf);
	memcpy(bh_ssid, mid_buf + 1U, 8U);
	bh_ssid[8] = '\0';

	/* 1. Build TPDS wireless JSON inside CSM v1 container (84B header + 34B mod header + JSON) */
	char essid[132], ekey[132], jbuf[768];
	json_escape_copy(essid, sizeof(essid), ssid);
	json_escape_copy(ekey, sizeof(ekey), key);
	int jn;
	if (has_key) {
		jn = snprintf(jbuf, sizeof(jbuf),
			      "{\"wifi-web\":{"
			      "\"wlan_bs\":{\"bs_enable\":\"1\",\"wifi_enable\":\"1\",\"ssid\":\"%s\",\"ssidbrd\":\"1\","
			      "\"encryption\":\"1\",\"key\":\"%s\",\"auth\":\"3\",\"cipher\":\"1\"},"
			      "\"wlan_host_2g\":{\"enable\":\"1\",\"ssid\":\"%s\",\"ssidbrd\":\"1\","
			      "\"encryption\":\"1\",\"key\":\"%s\",\"auth\":\"3\",\"cipher\":\"1\"},"
			      "\"wlan_host_5g\":{\"enable\":\"1\",\"ssid\":\"%s\",\"ssidbrd\":\"1\","
			      "\"encryption\":\"1\",\"key\":\"%s\",\"auth\":\"3\",\"cipher\":\"1\"}}}",
			      essid, ekey, essid, ekey, essid, ekey);
	} else {
		jn = snprintf(jbuf, sizeof(jbuf),
			      "{\"wifi-web\":{"
			      "\"wlan_bs\":{\"bs_enable\":\"1\",\"wifi_enable\":\"1\",\"ssid\":\"%s\",\"ssidbrd\":\"1\","
			      "\"encryption\":\"0\",\"key\":\"\"},"
			      "\"wlan_host_2g\":{\"enable\":\"1\",\"ssid\":\"%s\",\"ssidbrd\":\"1\","
			      "\"encryption\":\"0\",\"key\":\"\"},"
			      "\"wlan_host_5g\":{\"enable\":\"1\",\"ssid\":\"%s\",\"ssidbrd\":\"1\","
			      "\"encryption\":\"0\",\"key\":\"\"}}}",
			      essid, essid, essid);
	}
	if (jn <= 0 || (size_t)jn >= sizeof(jbuf)) {
		zm_memzero_explicit(ekey, sizeof(ekey));
		zm_memzero_explicit(jbuf, sizeof(jbuf));
		return false;
	}

	uint8_t uncomp[1024];
	size_t mod_payload_len = 34U + (size_t)jn;
	size_t uncomp_len = 84U + mod_payload_len;
	if (uncomp_len > sizeof(uncomp)) {
		zm_memzero_explicit(ekey, sizeof(ekey));
		zm_memzero_explicit(jbuf, sizeof(jbuf));
		return false;
	}
	memset(uncomp, 0, 84U + 34U);
	wr_be16(uncomp + 80U, 1U); /* module_count = 1 */
	wr_be16(uncomp + 82U, (uint16_t)mod_payload_len);
	memcpy(uncomp + 84U, "wireless", 8U);
	wr_be16(uncomp + 116U, (uint16_t)jn);
	memcpy(uncomp + 118U, jbuf, (size_t)jn);
	zm_md5(uncomp + 84U, mod_payload_len, uncomp);

	uint8_t cfg_blob[700];
	size_t lzma_len = 0;
	if (zm_lzma1_compress(uncomp, uncomp_len, cfg_blob + 8U,
			      sizeof(cfg_blob) - 8U, &lzma_len) < 0 ||
	    8U + lzma_len > sizeof(cfg_blob)) {
		zm_memzero_explicit(uncomp, sizeof(uncomp));
		zm_memzero_explicit(ekey, sizeof(ekey));
		zm_memzero_explicit(jbuf, sizeof(jbuf));
		return false;
	}
	wr_be32(cfg_blob, (uint32_t)uncomp_len);
	wr_be32(cfg_blob + 4U, (uint32_t)lzma_len);
	size_t cfg_blob_len = 8U + lzma_len;
	zm_memzero_explicit(uncomp, sizeof(uncomp));
	zm_memzero_explicit(ekey, sizeof(ekey));
	zm_memzero_explicit(jbuf, sizeof(jbuf));

	/* 2. Build 0x1049 V1 Identity IE: CRC-32(PKr, 192) LE bytes at payload[4,6,8,10] */
	uint8_t tp_v1[25];
	tp_v1[0] = 0x00U; tp_v1[1] = 0x0AU; tp_v1[2] = 0xEBU;
	tp_v1[3] = 0x00U; tp_v1[4] = 0x00U; tp_v1[5] = 0x02U; tp_v1[6] = 0x01U;
	tp_v1[7] = 0x01U; tp_v1[8] = 0x10U;
	if (zm_csprng(tp_v1 + 9U, 16U) < 0)
		memset(tp_v1 + 9U, 0xA5, 16U);
	uint32_t pkr_crc = zm_crc32(s->pkr, ZM_DH1536_PUB_LEN);
	tp_v1[9U + 4U]  = (uint8_t)(pkr_crc & 0xFFU);
	tp_v1[9U + 6U]  = (uint8_t)((pkr_crc >> 8) & 0xFFU);
	tp_v1[9U + 8U]  = (uint8_t)((pkr_crc >> 16) & 0xFFU);
	tp_v1[9U + 10U] = (uint8_t)((pkr_crc >> 24) & 0xFFU);

	/* 3. Build 0x1049 V2 sub 0x03 (32B wired identity_token) */
	uint8_t tp_tok[42];
	tp_tok[0] = 0x00U; tp_tok[1] = 0x0AU; tp_tok[2] = 0xEBU;
	tp_tok[3] = 0x00U; tp_tok[4] = 0x00U; tp_tok[5] = 0x02U; tp_tok[6] = 0x02U;
	tp_tok[7] = 0x03U; tp_tok[8] = 0x00U; tp_tok[9] = 0x20U;
	build_tplink_identity_token(ctx, ssid, tp_tok + 10U);

	/* 4. Build 0x1049 V2 sub 0x04 (identity_ver = 0x0000) */
	static const uint8_t tp_ver[12] = {
		0x00U, 0x0AU, 0xEBU, 0x00U, 0x00U, 0x02U, 0x02U,
		0x04U, 0x00U, 0x02U, 0x00U, 0x00U
	};

	/* 5. Build 0x1049 V2 sub 0x02 (WPS_TP_ID_JSON_CONFIG) */
	uint8_t tp_cfg[720];
	if (12U + cfg_blob_len > sizeof(tp_cfg))
		return false;
	tp_cfg[0] = 0x00U; tp_cfg[1] = 0x0AU; tp_cfg[2] = 0xEBU;
	tp_cfg[3] = 0x00U; tp_cfg[4] = 0x00U; tp_cfg[5] = 0x02U; tp_cfg[6] = 0x02U;
	tp_cfg[7] = 0x02U;
	wr_be16(tp_cfg + 8U, (uint16_t)(cfg_blob_len + 2U));
	wr_be16(tp_cfg + 10U, (uint16_t)cfg_blob_len);
	memcpy(tp_cfg + 12U, cfg_blob, cfg_blob_len);

	/* 6. Assemble 0x100E Credential: 0x1045/0x1027 set hidden backhaul & self_device->network_id */
	bool ok = wsc_put_u8(cred, sizeof(cred), &coff, 0x1026U, 1U) &&
		  wsc_put(cred, sizeof(cred), &coff, 0x1045U, bh_ssid, 8U) &&
		  wsc_put_be16(cred, sizeof(cred), &coff, 0x1003U, auth_t) &&
		  wsc_put_be16(cred, sizeof(cred), &coff, 0x100FU, encr_t) &&
		  wsc_put(cred, sizeof(cred), &coff, 0x1027U, bh_key, (uint16_t)strlen(bh_key)) &&
		  wsc_put(cred, sizeof(cred), &coff, 0x1049U, tp_v1, sizeof(tp_v1)) &&
		  wsc_put(cred, sizeof(cred), &coff, 0x1049U, tp_tok, sizeof(tp_tok)) &&
		  wsc_put(cred, sizeof(cred), &coff, 0x1049U, tp_ver, sizeof(tp_ver)) &&
		  wsc_put(cred, sizeof(cred), &coff, 0x1049U, tp_cfg, (uint16_t)(12U + cfg_blob_len)) &&
		  wsc_put(cred, sizeof(cred), &coff, 0x1020U, s->m1_mac, 6U) &&
		  wsc_put(plain, plain_cap, poff, 0x100EU, cred, (uint16_t)coff);

	/* 7. Outside 0x100E: 0x1049 V2 sub 0x06 (cap_al_mac) */
	if (ok) {
		uint8_t tp_cap[16];
		tp_cap[0] = 0x00U; tp_cap[1] = 0x0AU; tp_cap[2] = 0xEBU;
		tp_cap[3] = 0x00U; tp_cap[4] = 0x00U; tp_cap[5] = 0x02U; tp_cap[6] = 0x02U;
		tp_cap[7] = 0x06U; tp_cap[8] = 0x00U; tp_cap[9] = 0x06U;
		memcpy(tp_cap + 10U, ctx->al_mac, 6U);
		ok = wsc_put(plain, plain_cap, poff, 0x1049U, tp_cap, sizeof(tp_cap));
	}

	zm_memzero_explicit(cred, sizeof(cred));
	zm_memzero_explicit(tp_cfg, sizeof(tp_cfg));
	zm_memzero_explicit(cfg_blob, sizeof(cfg_blob));
	return ok;
}

/*
 * WSC M7 -> M8 (S1-PRE-04/05/20, D4-006/007):
 * Verify M7 Authenticator over M6 || M7*, decrypt E-S2 & verify E-Hash2,
 * build M8 containing nested 0x100E Credential containers for Fronthaul + Guest + Backhaul.
 */
static void handle_controller_wsc_m7(struct i1905_ctx *ctx, int rx_ifindex,
				     const char *rx_ifname, const uint8_t src_mac[6],
				     uint16_t rx_mid, const uint8_t *m7, size_t m7_len,
				     int64_t now_mono)
{
	size_t off = 0, auth_off = 0, enc_len = 0, plen = 0;
	bool has_n2 = false, has_auth = false, has_es2 = false, kw_ok = false;
	bool has_vs_oui = false;
	uint8_t vs_raw[2][64];
	size_t vs_raw_len[2] = { 0, 0 };
	unsigned int vs_cnt = 0;
	char attr_list[64] = { 0 };
	size_t attr_off = 0;
	const uint8_t *enc_ptr = NULL;
	uint8_t n2[16], rx_auth[8], calc_hmac[32], es2[16], plain[1024];
	static const uint8_t wsc_v2_ext[6] = { 0x00, 0x37, 0x2A, 0x00, 0x01, 0x20 };

	while (off + 4U <= m7_len) {
		uint16_t attr = rd_be16(m7 + off);
		uint16_t alen = rd_be16(m7 + off + 2U);
		if (off + 4U + alen > m7_len)
			return;
		const uint8_t *av = m7 + off + 4U;
		if (attr == 0x1039U && alen == 16U) { memcpy(n2, av, 16); has_n2 = true; }
		else if (attr == 0x1018U && alen >= 32U) { enc_ptr = av; enc_len = alen; }
		else if (attr == 0x1049U && alen >= 3U && memcmp(av, WFA_WSC_OUI, 3) != 0) {
			has_vs_oui = true;
			if (vs_cnt < 2U) {
				vs_raw_len[vs_cnt] = (alen > sizeof(vs_raw[0])) ? sizeof(vs_raw[0]) : (size_t)alen;
				memcpy(vs_raw[vs_cnt], av, vs_raw_len[vs_cnt]);
				vs_cnt++;
			}
		} else if (attr == 0x1005U && alen == 8U) {
			auth_off = off;
			memcpy(rx_auth, av, 8);
			has_auth = true;
		}
		off += 4U + alen;
	}
	if (!has_n2 || !has_auth || !enc_ptr || ((enc_len - 16U) & 15U) != 0 || m7_len > 1450U) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m7_err", "M7 bad attrs or len");
		return;
	}

	struct wsc_registrar_sess *s = wsc_find_sess(ctx, src_mac, n2, now_mono);
	if (!s || s->stage != 6U) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m7_err", "no sess or stage!=6");
		return;
	}

	zm_hmac_sha256_2(s->auth_key, 32, s->last_msg, s->last_msg_len, m7, auth_off, calc_hmac);
	if (!zm_const_time_eq(rx_auth, calc_hmac, 8)) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m7_err", "M7 auth HMAC mismatch");
		return;
	}

	if (zm_aes128_cbc_decrypt_pkcs7(s->kw_key, enc_ptr, enc_ptr + 16U, enc_len - 16U,
					plain, sizeof(plain), &plen) < 0) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m7_err", "M7 AES decrypt fail");
		return;
	}

	size_t soff = 0;
	while (soff + 4U <= plen) {
		uint16_t sa = rd_be16(plain + soff);
		uint16_t sl = rd_be16(plain + soff + 2U);
		if (soff + 4U + sl > plen)
			break;
		const uint8_t *sv = plain + soff + 4U;
		if (attr_off + 8U < sizeof(attr_list))
			attr_off += (size_t)snprintf(attr_list + attr_off, sizeof(attr_list) - attr_off,
						     "%s%04x(%u)", attr_off ? "," : "", sa, sl);
		if (sa == 0x1017U && sl == 16U) {
			memcpy(es2, sv, 16);
			has_es2 = true;
		} else if (sa == 0x1049U && sl >= 3U) {
			if (memcmp(sv, WFA_WSC_OUI, 3) != 0)
				has_vs_oui = true;
			if (vs_cnt < 2U) {
				vs_raw_len[vs_cnt] = (sl > sizeof(vs_raw[0])) ? sizeof(vs_raw[0]) : (size_t)sl;
				memcpy(vs_raw[vs_cnt], sv, vs_raw_len[vs_cnt]);
				vs_cnt++;
			}
		} else if (sa == 0x101EU && sl == 8U) {
			zm_hmac_sha256(s->auth_key, 32, plain, soff, calc_hmac);
			kw_ok = zm_const_time_eq(sv, calc_hmac, 8);
		}
		soff += 4U + sl;
	}
	zm_memzero_explicit(plain, sizeof(plain));
	if (!has_es2 || !kw_ok) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m7_err",
				!has_es2 ? "M7 missing E-S2" : "M7 KeyWrapAuth fail");
		return;
	}

	zm_wsc_secret_hash(s->auth_key, es2, s->psk2, s->pke, s->pkr, calc_hmac);
	zm_memzero_explicit(es2, sizeof(es2));
	if (!zm_const_time_eq(calc_hmac, s->e_hash2, 32)) {
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m7_err", "M7 E-Hash2 mismatch");
		return;
	}

	if (has_vs_oui || attr_off > 0) {
		char ddetail[168];
		snprintf(ddetail, sizeof(ddetail), "M7 attrs=[%s] vs_cnt=%u", attr_list, vs_cnt);
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m7", ddetail);
		for (unsigned int k = 0; k < vs_cnt; k++) {
			char vhex[132] = { 0 };
			size_t vh = 0;
			for (size_t vi = 0; vi < vs_raw_len[k] && vi < 56U && vh + 3U < sizeof(vhex); vi++)
				vh += (size_t)snprintf(vhex + vh, sizeof(vhex) - vh, "%02x", vs_raw[k][vi]);
			snprintf(ddetail, sizeof(ddetail), "vs[%u](%zu)=%s", k, vs_raw_len[k], vhex);
			emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m7_vs", ddetail);
		}
	}

	uint8_t iv[16], p8[1280], enc8[1344], m8[1420], tlvs[1496];
	size_t poff = 0, clen = 0, m8_off = 0, tlv_off = 0;
	uint8_t target_band_mask = (s->rf_bands & 0x03U) ? (s->rf_bands & 0x03U) : 0x01U;
	uint8_t net_idx = 0;

	if (zm_csprng(iv, 16) < 0)
		return;

	if (s->is_tplink_ez) {
		const struct i1905_bss_cfg *primary = NULL;
		for (uint8_t i = 0; i < ctx->bss_count && i < I1905_MAX_BSS_SLOTS; i++) {
			if (!ctx->bss[i].enabled)
				continue;
			if (!primary || (!ctx->bss[i].is_backhaul && primary->is_backhaul))
				primary = &ctx->bss[i];
		}
		if (!wsc_put_tplink_m8_credential(ctx, s, primary, p8, sizeof(p8), &poff)) {
			emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m7_err",
					"TP-Link M8 credential build failed");
			zm_memzero_explicit(p8, sizeof(p8));
			return;
		}
		net_idx = 1U;
	} else {
		for (uint8_t i = 0; i < ctx->bss_count && i < I1905_MAX_BSS_SLOTS; i++) {
			if (!ctx->bss[i].enabled || !(ctx->bss[i].band_mask & target_band_mask))
				continue;
			/* Deduplicate identical SSID+key+role when dual-band M1 (0x03) matches Smart-Connect */
			bool dup = false;
			for (uint8_t j = 0; j < i; j++) {
				if (ctx->bss[j].enabled && (ctx->bss[j].band_mask & target_band_mask) &&
				    ctx->bss[j].is_backhaul == ctx->bss[i].is_backhaul &&
				    strcmp(ctx->bss[j].ssid, ctx->bss[i].ssid) == 0 &&
				    strcmp(ctx->bss[j].key, ctx->bss[i].key) == 0) {
					dup = true;
					break;
				}
			}
			if (dup)
				continue;
			if (wsc_put_m8_credential(p8, sizeof(p8), &poff, (uint8_t)(net_idx + 1U),
						  &ctx->bss[i], false, false, s->auth_flags, s->m1_mac))
				net_idx++;
		}

		if (net_idx == 0) {
			struct i1905_bss_cfg dummy;
			memset(&dummy, 0, sizeof(dummy));
			if (!wsc_put_m8_credential(p8, sizeof(p8), &poff, 1U,
						   &dummy, true, false, s->auth_flags, s->m1_mac))
				return;
		}
	}

	if (!wsc_put(p8, sizeof(p8), &poff, 0x1049U, wsc_v2_ext, sizeof(wsc_v2_ext))) {
		zm_memzero_explicit(p8, sizeof(p8));
		return;
	}
	zm_hmac_sha256(s->auth_key, 32, p8, poff, calc_hmac);
	if (!wsc_put(p8, sizeof(p8), &poff, 0x101EU, calc_hmac, 8)) {
		zm_memzero_explicit(p8, sizeof(p8));
		return;
	}

	memcpy(enc8, iv, 16);
	if (zm_aes128_cbc_encrypt_pkcs7(s->kw_key, iv, p8, poff,
					enc8 + 16, sizeof(enc8) - 16, &clen) < 0) {
		zm_memzero_explicit(p8, sizeof(p8));
		return;
	}
	zm_memzero_explicit(p8, sizeof(p8));

	if (!wsc_put_u8(m8, sizeof(m8), &m8_off, 0x104AU, 0x10U) ||
	    !wsc_put_u8(m8, sizeof(m8), &m8_off, 0x1022U, WSC_MSG_M8) ||
	    !wsc_put(m8, sizeof(m8), &m8_off, 0x101AU, s->n1, 16) ||
	    !wsc_put(m8, sizeof(m8), &m8_off, 0x1018U, enc8, (uint16_t)(16U + clen)) ||
	    !wsc_put(m8, sizeof(m8), &m8_off, 0x1049U, wsc_v2_ext, sizeof(wsc_v2_ext)))
		return;

	zm_hmac_sha256_2(s->auth_key, 32, m7, m7_len, m8, m8_off, calc_hmac);
	if (!wsc_put(m8, sizeof(m8), &m8_off, 0x1005U, calc_hmac, 8))
		return;

	if (s->is_tplink_ez) {
		uint8_t b_one = 0x01U;
		(void)tlv_put_tplink_sub(tlvs, sizeof(tlvs), &tlv_off, 0x92U, &b_one, 1U);
	}
	if (s->has_ruid)
		(void)tlv_put(tlvs, sizeof(tlvs), &tlv_off, TLV_MAP_AP_RADIO_IDENTIFIER, s->ruid, 6);
	if (tlv_put(tlvs, sizeof(tlvs), &tlv_off, TLV_WSC, m8, (uint16_t)m8_off) &&
	    (!s->is_tplink_ez || tlv_put_tplink_common_tail(ctx, tlvs, sizeof(tlvs), &tlv_off)) &&
	    send_cmdu_tlvs(ctx, rx_ifindex, src_mac, CMDU_AP_AUTOCONFIG_WSC,
			   rx_mid, false, tlvs, tlv_off) == 0) {
		s->stage = 8U;
		s->ts_mono = now_mono;
		struct i1905_peer *peer = find_peer_by_src_or_al(ctx, s->al_mac);
		if (peer) {
			peer->wsc_provisioned = true;
			peer->wsc_last_stage = 8U;
			enroll_mac_runtime(ctx, peer, s->al_mac, rx_ifname);
		}
		if (ctx->ev_cb) {
			char pjson[192];
			snprintf(pjson, sizeof(pjson),
				 "{\"step\":2,\"creds\":%u,\"vendor\":\"%.*s\",\"model\":\"%.*s\"}",
				 (unsigned int)net_idx,
				 40, peer ? peer->vendor : "TP-Link",
				 40, peer ? peer->model : "EasyMesh Agent");
			ctx->ev_cb(ctx->cb_priv, "wsc_m8_sent", s->al_mac, rx_ifname, pjson);
		}
		emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_m8", "M7->M8 Credential push OK");
	}
}

static void handle_controller_wsc_done(struct i1905_ctx *ctx, int rx_ifindex,
				       const char *rx_ifname, const uint8_t src_mac[6],
				       uint16_t rx_mid, const uint8_t *msg, size_t msg_len,
				       int64_t now_mono)
{
	size_t off = 0, ack_off = 0, tlv_off = 0;
	bool has_n1 = false, has_n2 = false;
	uint8_t n1[16], n2[16], ack[96], tlvs[256];
	static const uint8_t wsc_v2_ext[6] = { 0x00, 0x37, 0x2A, 0x00, 0x01, 0x20 };

	while (off + 4U <= msg_len) {
		uint16_t attr = rd_be16(msg + off);
		uint16_t alen = rd_be16(msg + off + 2U);
		if (off + 4U + alen > msg_len)
			return;
		const uint8_t *av = msg + off + 4U;
		if (attr == 0x101AU && alen == 16U) { memcpy(n1, av, 16); has_n1 = true; }
		else if (attr == 0x1039U && alen == 16U) { memcpy(n2, av, 16); has_n2 = true; }
		off += 4U + alen;
	}
	if (!has_n1 || !has_n2)
		return;

	struct wsc_registrar_sess *s = wsc_find_sess(ctx, src_mac, n2, now_mono);
	if (!s || s->stage != 8U || memcmp(s->n1, n1, 16) != 0)
		return;

	uint8_t done_mac[6];
	memcpy(done_mac, s->al_mac, 6);

	if (s->is_tplink_ez) {
		uint8_t b_one = 0x01U;
		(void)tlv_put_tplink_sub(tlvs, sizeof(tlvs), &tlv_off, 0x92U, &b_one, 1U);
	}
	if (wsc_put_u8(ack, sizeof(ack), &ack_off, 0x104AU, 0x10U) &&
	    wsc_put_u8(ack, sizeof(ack), &ack_off, 0x1022U, WSC_MSG_ACK) &&
	    wsc_put(ack, sizeof(ack), &ack_off, 0x101AU, n1, 16) &&
	    wsc_put(ack, sizeof(ack), &ack_off, 0x1039U, n2, 16) &&
	    wsc_put(ack, sizeof(ack), &ack_off, 0x1049U, wsc_v2_ext, sizeof(wsc_v2_ext)) &&
	    tlv_put(tlvs, sizeof(tlvs), &tlv_off, TLV_WSC, ack, (uint16_t)ack_off) &&
	    (!s->is_tplink_ez || tlv_put_tplink_common_tail(ctx, tlvs, sizeof(tlvs), &tlv_off))) {
		(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac, CMDU_AP_AUTOCONFIG_WSC,
				     rx_mid, false, tlvs, tlv_off);
	}

	wsc_clear_sess(s);
	struct i1905_peer *peer = find_peer_by_src_or_al(ctx, done_mac);
	if (peer) {
		peer->wsc_provisioned = true;
		peer->wsc_last_stage = WSC_MSG_DONE;
		enroll_mac_runtime(ctx, peer, done_mac, rx_ifname);
	}
	if (ctx->ev_cb) {
		char pjson[160];
		snprintf(pjson, sizeof(pjson),
			 "{\"step\":3,\"vendor\":\"%.*s\",\"model\":\"%.*s\"}",
			 40, peer ? peer->vendor : "TP-Link",
			 40, peer ? peer->model : "EasyMesh Agent");
		ctx->ev_cb(ctx->cb_priv, "wsc_m8_done", done_mac, rx_ifname, pjson);
	}
	emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_done", "WSC_Done -> WSC_ACK complete");
}

static void handle_controller_wsc_nack(struct i1905_ctx *ctx, const char *rx_ifname,
				       const uint8_t src_mac[6],
				       const uint8_t *msg, size_t msg_len, int64_t now_mono)
{
	size_t off = 0;
	bool has_n2 = false;
	uint8_t n2[16];
	uint16_t cfg_err = 0;

	while (off + 4U <= msg_len) {
		uint16_t attr = rd_be16(msg + off);
		uint16_t alen = rd_be16(msg + off + 2U);
		if (off + 4U + alen > msg_len)
			break;
		const uint8_t *av = msg + off + 4U;
		if (attr == 0x1039U && alen == 16U) { memcpy(n2, av, 16); has_n2 = true; }
		else if (attr == 0x1009U && alen == 2U) cfg_err = rd_be16(av);
		off += 4U + alen;
	}
	struct wsc_registrar_sess *s = wsc_find_sess(ctx, src_mac, has_n2 ? n2 : NULL, now_mono);
	if (s)
		wsc_clear_sess(s);
	char ddetail[64];
	snprintf(ddetail, sizeof(ddetail), "WSC_NACK err=0x%04x", cfg_err);
	emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "wsc_nack", ddetail);
}

static void handle_controller_wsc_tlv(struct i1905_ctx *ctx, int rx_ifindex,
				      const char *rx_ifname, const uint8_t src_mac[6],
				      uint16_t rx_mid, const uint8_t *opt_ruid,
				      const uint8_t *wsc, size_t wsc_len, int64_t now_mono)
{
	uint8_t mtype = wsc_peek_msg_type(wsc, wsc_len);

	switch (mtype) {
	case WSC_MSG_M1:
		handle_controller_wsc_m1(ctx, rx_ifindex, rx_ifname, src_mac,
					 rx_mid, opt_ruid, wsc, wsc_len, now_mono);
		break;
	case WSC_MSG_M3:
		handle_controller_wsc_m3(ctx, rx_ifindex, rx_ifname, src_mac,
					 rx_mid, wsc, wsc_len, now_mono);
		break;
	case WSC_MSG_M5:
		handle_controller_wsc_m5(ctx, rx_ifindex, rx_ifname, src_mac,
					 rx_mid, wsc, wsc_len, now_mono);
		break;
	case WSC_MSG_M7:
		handle_controller_wsc_m7(ctx, rx_ifindex, rx_ifname, src_mac,
					 rx_mid, wsc, wsc_len, now_mono);
		break;
	case WSC_MSG_DONE:
		handle_controller_wsc_done(ctx, rx_ifindex, rx_ifname, src_mac,
					   rx_mid, wsc, wsc_len, now_mono);
		break;
	case WSC_MSG_NACK:
		handle_controller_wsc_nack(ctx, rx_ifname, src_mac, wsc, wsc_len, now_mono);
		break;
	default:
		break;
	}
}

/* Slave / Enrollee WSC M1 builder & M2 decryptor (D-035, R2-005..R2-011) */
int i1905_slave_send_autoconfig_search(struct i1905_ctx *ctx, uint8_t band, int64_t now_mono)
{
	uint8_t tlvs[320];
	size_t off = 0;
	uint8_t role_reg = 0x00;
	uint8_t freq = (band == 1) ? 0x01U : 0x00U;
	uint8_t sup_svc[2] = { 0x01, 0x01 };
	uint8_t srch_svc[2] = { 0x01, 0x00 };

	(void)now_mono;
	if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) ||
	    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_SEARCHED_ROLE, &role_reg, 1) ||
	    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_AUTOCONFIG_FREQ_BAND, &freq, 1) ||
	    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_MAP_SUPPORTED_SERVICE, sup_svc, 2) ||
	    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_MAP_SEARCHED_SERVICE, srch_svc, 2) ||
	    !tlv_put_map_profile_peer(NULL, tlvs, sizeof(tlvs), &off) ||
	    !tlv_put_zte_dev_iden_ext(ctx, tlvs, sizeof(tlvs), &off))
		return -ENOSPC;

	int rc = send_cmdu_tlvs(ctx, ctx->default_ifindex, I1905_MCAST_MAC,
				CMDU_AP_AUTOCONFIG_SEARCH, alloc_mid(ctx),
				true, tlvs, off);
	if (ctx->is_unconfigured_agent && ctx->wan_ifindex > 0 &&
	    ctx->wan_ifindex != ctx->default_ifindex)
		(void)send_cmdu_tlvs(ctx, ctx->wan_ifindex, I1905_MCAST_MAC,
				     CMDU_AP_AUTOCONFIG_SEARCH, alloc_mid(ctx),
				     true, tlvs, off);
	return rc;
}

static void slave_send_wsc_m1(struct i1905_ctx *ctx, int rx_ifindex,
			      const uint8_t registrar_mac[6], uint8_t band)
{
	uint8_t m1[512], tlvs[900], uuid_e[16], radio_attr[10];
	size_t moff = 0, off = 0;
	static const uint8_t dev_type[8] = { 0x00, 0x06, 0x00, 0x50, 0xF2, 0x04, 0x00, 0x01 };
	static const uint8_t wsc_v2_ext[6] = { 0x00, 0x37, 0x2A, 0x00, 0x01, 0x20 };
	static const uint8_t os_ver[4] = { 0x80, 0x00, 0x00, 0x01 };
	const char *model_str = ctx->model[0] ? ctx->model : "ZXSLC SR1010";
	const char *host_str = ctx->hostname[0] ? ctx->hostname : "ZWRT";

	if (zm_dh1536_keypair(ctx->slave_priv, ctx->slave_pub) < 0 ||
	    zm_csprng(ctx->slave_n1, 16) < 0)
		return;

	memset(uuid_e, 0x5E, 10);
	memcpy(uuid_e + 10, ctx->al_mac, 6);

	if (!wsc_put_u8(m1, sizeof(m1), &moff, 0x104AU, 0x10U) ||
	    !wsc_put_u8(m1, sizeof(m1), &moff, 0x1022U, WSC_MSG_M1) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x1047U, uuid_e, 16) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x1020U, ctx->al_mac, 6) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x101AU, ctx->slave_n1, 16) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x1032U, ctx->slave_pub, ZM_DH1536_PUB_LEN) ||
	    !wsc_put_be16(m1, sizeof(m1), &moff, 0x1004U, 0x0061U) ||
	    !wsc_put_be16(m1, sizeof(m1), &moff, 0x1010U, 0x0009U) ||
	    !wsc_put_u8(m1, sizeof(m1), &moff, 0x100DU, 0x01U) ||
	    !wsc_put_be16(m1, sizeof(m1), &moff, 0x1008U, 0x2080U) ||
	    !wsc_put_u8(m1, sizeof(m1), &moff, 0x1044U, 0x01U) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x1021U, "ZTE", 3) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x1023U, model_str, (uint16_t)strlen(model_str)) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x1024U, "V3.0", 4) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x1042U, "00000000", 8) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x1054U, dev_type, 8) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x1011U, host_str, (uint16_t)strlen(host_str)) ||
	    !wsc_put_u8(m1, sizeof(m1), &moff, 0x103CU, (band == 1) ? 0x02U : 0x01U) ||
	    !wsc_put_be16(m1, sizeof(m1), &moff, 0x1002U, 0x0000U) ||
	    !wsc_put_be16(m1, sizeof(m1), &moff, 0x1012U, 0x0004U) ||
	    !wsc_put_be16(m1, sizeof(m1), &moff, 0x1009U, 0x0000U) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x102DU, os_ver, 4) ||
	    !wsc_put(m1, sizeof(m1), &moff, 0x1049U, wsc_v2_ext, sizeof(wsc_v2_ext)))
		return;

	memcpy(ctx->slave_m1_raw, m1, moff);
	ctx->slave_m1_raw_len = moff;
	ctx->slave_m1_band = band;
	ctx->slave_m1_active = true;

	memcpy(radio_attr, ctx->al_mac, 6);
	radio_attr[5] = (uint8_t)(radio_attr[5] + band);
	radio_attr[6] = 4;
	radio_attr[7] = 1;
	radio_attr[8] = (band == 1) ? 115U : 81U;
	radio_attr[9] = 20;

	struct i1905_peer *peer = find_peer_by_src_or_al(ctx, registrar_mac);
	if (tlv_put(tlvs, sizeof(tlvs), &off, TLV_MAP_AP_RADIO_BASIC_CAP, radio_attr, 10) &&
	    tlv_put(tlvs, sizeof(tlvs), &off, TLV_WSC, m1, (uint16_t)moff) &&
	    tlv_put_zte_dev_iden_ext_peer(ctx, peer, tlvs, sizeof(tlvs), &off))
		(void)send_cmdu_tlvs(ctx, rx_ifindex, registrar_mac,
				     CMDU_AP_AUTOCONFIG_WSC, alloc_mid(ctx),
				     false, tlvs, off);
}

static bool slave_handle_wsc_m2(struct i1905_ctx *ctx, const uint8_t src_mac[6],
				const char *rx_ifname, const uint8_t *m2, size_t m2_len,
				unsigned int m2_idx_in_cmdu)
{
	size_t off = 0, auth_attr_off = 0, enc_len = 0;
	bool has_n2 = false, has_pkr = false, has_auth = false, ok = false;
	uint8_t msg_type = 0, n2[16], pkr[ZM_DH1536_PUB_LEN], rx_auth[8];
	const uint8_t *enc_ptr = NULL;

	if (!ctx->slave_m1_active || ctx->slave_m1_raw_len == 0)
		return false;

	while (off + 4U <= m2_len) {
		uint16_t attr = rd_be16(m2 + off);
		uint16_t alen = rd_be16(m2 + off + 2U);
		if (off + 4U + alen > m2_len)
			return false;
		const uint8_t *av = m2 + off + 4U;
		if (attr == 0x1022U && alen == 1) msg_type = av[0];
		else if (attr == 0x1039U && alen == 16) { memcpy(n2, av, 16); has_n2 = true; }
		else if (attr == 0x1032U && alen == ZM_DH1536_PUB_LEN) { memcpy(pkr, av, ZM_DH1536_PUB_LEN); has_pkr = true; }
		else if (attr == 0x1018U && alen >= 32) { enc_ptr = av; enc_len = alen; }
		else if (attr == 0x1005U && alen == 8) {
			auth_attr_off = off;
			memcpy(rx_auth, av, 8);
			has_auth = true;
		}
		off += 4U + alen;
	}

	if (msg_type != WSC_MSG_M2 || !has_n2 || !has_pkr || !has_auth || !enc_ptr)
		return false;

	uint8_t dhkey[32], auth_key[32], kw_key[16], calc_hmac[32], plain[512];
	size_t plen = 0;

	if (zm_dh1536_shared_sha256(pkr, ctx->slave_priv, dhkey) < 0)
		return false;
	zm_wsc_derive_keys(dhkey, ctx->slave_n1, ctx->al_mac, n2, auth_key, kw_key);
	zm_hmac_sha256_2(auth_key, 32, ctx->slave_m1_raw, ctx->slave_m1_raw_len,
			 m2, auth_attr_off, calc_hmac);

	if (zm_const_time_eq(rx_auth, calc_hmac, 8) &&
	    zm_aes128_cbc_decrypt_pkcs7(kw_key, enc_ptr, enc_ptr + 16, enc_len - 16,
					plain, sizeof(plain), &plen) == 0) {
		char ssid[72] = {0}, key[140] = {0};
		uint16_t auth_t = 0x0020U;
		uint8_t map_flags = 0x20U;
		bool kw_auth_ok = false;
		size_t soff = 0;

		while (soff + 4U <= plen) {
			uint16_t sa = rd_be16(plain + soff);
			uint16_t sl = rd_be16(plain + soff + 2U);
			if (soff + 4U + sl > plen)
				break;
			const uint8_t *sv = plain + soff + 4U;
			if (sa == 0x1045U)
				json_escape_utf8_str(sv, sl, ssid, sizeof(ssid));
			else if (sa == 0x1027U)
				json_escape_utf8_str(sv, sl, key, sizeof(key));
			else if (sa == 0x1003U && sl == 2)
				auth_t = rd_be16(sv);
			else if (sa == 0x101EU && sl == 8) {
				uint8_t kw_hmac[32];
				zm_hmac_sha256(auth_key, 32, plain, soff, kw_hmac);
				kw_auth_ok = zm_const_time_eq(sv, kw_hmac, 8);
			} else if (sa == 0x1049U && sl >= 6 && memcmp(sv, WFA_WSC_OUI, 3) == 0) {
				for (size_t k = 3; k + 2 <= sl; ) {
					uint8_t sub_id = sv[k], sub_l = sv[k + 1];
					if (k + 2 + sub_l > sl) break;
					if (sub_id == 0x06 && sub_l == 1)
						map_flags = sv[k + 2];
					k += 2U + sub_l;
				}
			}
			soff += 4U + sl;
		}

		if (kw_auth_ok && ctx->ev_cb && (ssid[0] || (map_flags & 0x10U))) {
			const char *enc_str = "psk2";
			if (auth_t == 0x0001U || key[0] == '\0')
				enc_str = "none";
			else if (auth_t == 0x0040U)
				enc_str = "sae";
			else if (auth_t == 0x0060U)
				enc_str = "sae-mixed";

			char jbuf[420];
			snprintf(jbuf, sizeof(jbuf),
				 "{\"band\":\"%s\",\"slot\":%u,\"ssid\":\"%s\",\"key\":\"%s\","
				 "\"encryption\":\"%s\",\"is_backhaul\":%s,\"teardown\":%s}",
				 ctx->slave_m1_band == 1 ? "5g" : "2g",
				 m2_idx_in_cmdu,
				 ssid, key, enc_str,
				 (map_flags & 0x40U) ? "true" : "false",
				 (map_flags & 0x10U) ? "true" : "false");
			ctx->ev_cb(ctx->cb_priv, "wsc_m2_applied", src_mac, rx_ifname, jbuf);
			ok = true;
		}
		zm_memzero_explicit(plain, sizeof(plain));
	}
	zm_memzero_explicit(dhkey, sizeof(dhkey));
	zm_memzero_explicit(auth_key, sizeof(auth_key));
	zm_memzero_explicit(kw_key, sizeof(kw_key));
	return ok;
}

/* -------- Standard 1905, TP-Link EasyMesh & ZTE OEM Control Actions -------- */

int i1905_broadcast_renew(struct i1905_ctx *ctx)
{
	int rc = 0;

	/* Clear 1s M1 rate-limiter so immediate Renew M1 replies are never dropped (S1-PRE-19) */
	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (ctx->peers[i].used)
			memset(ctx->peers[i].last_m1_mono, 0, sizeof(ctx->peers[i].last_m1_mono));
	}

	for (uint8_t band = 0; band <= 1; band++) {
		uint8_t tlvs[320];
		size_t off = 0;
		uint8_t role_reg = 0x00;

		if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) ||
		    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_SUPPORTED_ROLE, &role_reg, 1) ||
		    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_SUPPORTED_FREQ_BAND, &band, 1) ||
		    !tlv_put_zte_dev_iden_ext(ctx, tlvs, sizeof(tlvs), &off))
			return -ENOSPC;
		rc = send_cmdu_tlvs(ctx, ctx->default_ifindex, I1905_MCAST_MAC,
				    CMDU_AP_AUTOCONFIG_RENEW, alloc_mid(ctx),
				    true, tlvs, off);
	}
	return rc;
}

int i1905_send_policy_config(struct i1905_ctx *ctx, const uint8_t dst_al_mac[6])
{
	uint8_t tlvs[256], mrp[36];
	size_t off = 0;
	int rssi2 = ctx->roam_rssi_2g;
	int rssi5 = ctx->roam_rssi_5g;
	uint8_t rcpi2 = (uint8_t)((rssi2 < -110) ? 0 : ((rssi2 > 0) ? 220 : (rssi2 + 110) * 2));
	uint8_t rcpi5 = (uint8_t)((rssi5 < -110) ? 0 : ((rssi5 > 0) ? 220 : (rssi5 + 110) * 2));
	const struct i1905_peer *peer = NULL;
	const uint8_t *tx_dst = dst_al_mac;
	int tx_if = ctx->default_ifindex;

	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (ctx->peers[i].used && memcmp(ctx->peers[i].al_mac, dst_al_mac, 6) == 0) {
			peer = &ctx->peers[i];
			tx_dst = peer->src_mac;
			if (peer->rx_ifindex > 0)
				tx_if = peer->rx_ifindex;
			break;
		}
	}

	mrp[0] = 5;
	if (peer && peer->radio_count > 0) {
		uint8_t k = (peer->radio_count > 3) ? 3 : peer->radio_count;
		mrp[1] = k;
		for (uint8_t r = 0; r < k; r++) {
			size_t ro = 2U + (size_t)r * 10U;
			memcpy(mrp + ro, peer->radios[r].ruid, 6);
			mrp[ro + 6] = (peer->radios[r].band == 0) ? rcpi2 : rcpi5;
			mrp[ro + 7] = 4;
			mrp[ro + 8] = 90;
			mrp[ro + 9] = 0xC0U;
		}
		if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_MAP_METRIC_REPORTING_POLICY,
			     mrp, (uint16_t)(2U + (uint16_t)k * 10U)))
			return -ENOSPC;
	} else {
		mrp[1] = 2;
		memcpy(mrp + 2, dst_al_mac, 6);
		mrp[8] = rcpi2; mrp[9] = 4; mrp[10] = 90; mrp[11] = 0xC0U;
		memcpy(mrp + 12, dst_al_mac, 6);
		mrp[17] = (uint8_t)(mrp[17] + 1);
		mrp[18] = rcpi5; mrp[19] = 4; mrp[20] = 90; mrp[21] = 0xC0U;
		if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_MAP_METRIC_REPORTING_POLICY, mrp, 22))
			return -ENOSPC;
	}

	return send_cmdu_tlvs(ctx, tx_if, tx_dst,
			      CMDU_MULTIAP_POLICY_CFG_REQ, alloc_mid(ctx),
			      false, tlvs, off);
}

/* CMDU 0x8006 Channel Selection Request */
int i1905_send_channel_selection(struct i1905_ctx *ctx, const uint8_t dst_al_mac[6],
				 uint8_t band, uint8_t channel, uint8_t txpower_dbm)
{
	uint8_t tlvs[128], cpref[16], txp[8], ruid[6];
	const uint8_t *tx_dst = dst_al_mac;
	int tx_if = ctx->default_ifindex;
	size_t off = 0;
	uint8_t opclass = (band == 0) ? 81U :
			  (channel >= 149 ? 125U :
			  (channel >= 100 ? 121U :
			  (channel >= 52 ? 118U : 115U)));

	memcpy(ruid, dst_al_mac, 6);
	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (ctx->peers[i].used && memcmp(ctx->peers[i].al_mac, dst_al_mac, 6) == 0) {
			tx_dst = ctx->peers[i].src_mac;
			if (ctx->peers[i].rx_ifindex > 0)
				tx_if = ctx->peers[i].rx_ifindex;
			for (uint8_t r = 0; r < ctx->peers[i].radio_count; r++) {
				if (ctx->peers[i].radios[r].band == band) {
					memcpy(ruid, ctx->peers[i].radios[r].ruid, 6);
					break;
				}
			}
			break;
		}
	}

	if (channel > 0) {
		memcpy(cpref, ruid, 6);
		cpref[6] = 1;
		cpref[7] = opclass;
		cpref[8] = 1;
		cpref[9] = channel;
		cpref[10] = 0xE0U; /* Preference=14 (highest explicit), Reason=0 */
		if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_MAP_CHANNEL_PREFERENCE, cpref, 11))
			return -ENOSPC;
	}

	if (txpower_dbm >= 1 && txpower_dbm <= 30) {
		memcpy(txp, ruid, 6);
		txp[6] = txpower_dbm;
		if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_MAP_TX_POWER_LIMIT, txp, 7))
			return -ENOSPC;
	}

	if (off == 0)
		return 0;
	return send_cmdu_tlvs(ctx, tx_if, tx_dst,
			      CMDU_CHANNEL_SEL_REQ, alloc_mid(ctx), false, tlvs, off);
}

/* CMDU 0x8016 Client Association Control Request (WFA Multi-AP §17.2.33, D4-024) */
int i1905_send_client_acl_ctrl(struct i1905_ctx *ctx, const uint8_t dst_al_mac[6],
			       const uint8_t sta_mac[6], bool block)
{
	const struct i1905_peer *peer = NULL;
	const uint8_t *tx_dst = dst_al_mac;
	int tx_if = ctx->default_ifindex;
	int rc = 0;

	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (ctx->peers[i].used && memcmp(ctx->peers[i].al_mac, dst_al_mac, 6) == 0) {
			peer = &ctx->peers[i];
			tx_dst = peer->src_mac;
			if (peer->rx_ifindex > 0)
				tx_if = peer->rx_ifindex;
			break;
		}
	}

	uint8_t count = (peer && peer->bssid_count > 0) ? peer->bssid_count : 1U;
	for (uint8_t b = 0; b < count; b++) {
		uint8_t tlvs[32], body[16];
		size_t off = 0;
		const uint8_t *bssid = (peer && peer->bssid_count > 0) ?
				       peer->bssids[b] : dst_al_mac;
		memcpy(body, bssid, 6);
		body[6] = block ? 0x00U : 0x01U;
		wr_be16(body + 7, block ? 65535U : 0U);
		body[9] = 1;
		memcpy(body + 10, sta_mac, 6);
		if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_MAP_CLIENT_ASSOC_CTRL_REQ, body, 16))
			return -ENOSPC;
		int r = send_cmdu_tlvs(ctx, tx_if, tx_dst,
				       CMDU_CLIENT_ASSOC_CTRL_REQ, alloc_mid(ctx), false, tlvs, off);
		if (r < 0)
			rc = r;
	}
	return rc;
}

/* CMDU 0x8014 Client Steering Request (TLV 0x9B, WFA Multi-AP §17.2.29, S1-PRE-09) */
int i1905_send_client_steering_req(struct i1905_ctx *ctx, const uint8_t dst_al_mac[6],
				   const uint8_t cur_bssid[6], const uint8_t sta_mac[6],
				   const uint8_t target_bssid[6],
				   uint8_t target_opclass, uint8_t target_channel)
{
	uint8_t tlvs[64], body[32];
	const struct i1905_peer *peer = NULL;
	const uint8_t *tx_dst = dst_al_mac;
	const uint8_t *src_bssid = cur_bssid;
	int tx_if = ctx->default_ifindex;
	size_t off = 0;

	if (!ctx || !dst_al_mac || !sta_mac || !target_bssid)
		return -EINVAL;

	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (ctx->peers[i].used && memcmp(ctx->peers[i].al_mac, dst_al_mac, 6) == 0) {
			peer = &ctx->peers[i];
			tx_dst = peer->src_mac;
			if (peer->rx_ifindex > 0)
				tx_if = peer->rx_ifindex;
			if (!src_bssid && peer->bssid_count > 0)
				src_bssid = peer->bssids[0];
			break;
		}
	}
	if (!src_bssid)
		src_bssid = dst_al_mac;
	if (target_opclass == 0)
		target_opclass = (target_channel > 14U) ?
				 (target_channel >= 149U ? 125U : 115U) : 81U;

	/*
	 * Steering Request TLV (0x9B):
	 *   [0..5]   Current BSSID (6B)
	 *   [6]      Request Mode: bit7=Mandate(1), bit6=BTM Disassoc Imminent(1), bit5=Abridged(1) -> 0xE0
	 *   [7..8]   Steering Opportunity Window (0)
	 *   [9..10]  BTM Disassociation Timer (100 TUs)
	 *   [11]     STA List Count = 1
	 *   [12..17] STA MAC (6B)
	 *   [18]     Target BSSID List Count = 1
	 *   [19..24] Target BSSID (6B)
	 *   [25]     Target BSS Operating Class
	 *   [26]     Target BSS Channel Number
	 */
	memcpy(body, src_bssid, 6);
	body[6] = 0xE0U;
	wr_be16(body + 7, 0U);
	wr_be16(body + 9, 100U);
	body[11] = 1U;
	memcpy(body + 12, sta_mac, 6);
	body[18] = 1U;
	memcpy(body + 19, target_bssid, 6);
	body[25] = target_opclass;
	body[26] = target_channel;

	if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_MAP_STEERING_REQUEST, body, 27U))
		return -ENOSPC;
	return send_cmdu_tlvs(ctx, tx_if, tx_dst,
			      CMDU_CLIENT_STEERING_REQ, alloc_mid(ctx), false, tlvs, off);
}

/* ZTE OEM 00:19:C6 Remote Reboot (MsgClass=0x07, Sub-TLV=0x21, len=7) (D-046) */
int i1905_send_zte_node_reboot(struct i1905_ctx *ctx, const uint8_t dst_al_mac[6])
{
	uint8_t tlvs[64], zpay[16];
	const uint8_t *tx_dst = dst_al_mac;
	int tx_if = ctx->default_ifindex;
	size_t off = 0;

	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (ctx->peers[i].used && memcmp(ctx->peers[i].al_mac, dst_al_mac, 6) == 0) {
			tx_dst = ctx->peers[i].src_mac;
			if (ctx->peers[i].rx_ifindex > 0)
				tx_if = ctx->peers[i].rx_ifindex;
			break;
		}
	}

	ctx->zte_tunnel_seq = (uint8_t)((ctx->zte_tunnel_seq + 1U) & 7U);
	memcpy(zpay, ZTE_1905_OUI, 3);
	zpay[3] = 0x02; zpay[4] = ctx->zte_tunnel_seq; zpay[5] = 0x07;
	zpay[6] = 0x21; wr_be16(zpay + 7, 7);
	memcpy(zpay + 9, dst_al_mac, 6);
	zpay[15] = 0x01;

	if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) ||
	    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_VENDOR_SPECIFIC, zpay, 16))
		return -ENOSPC;

	return send_cmdu_tlvs(ctx, tx_if, tx_dst,
			      CMDU_VENDOR_SPECIFIC, alloc_mid(ctx), false, tlvs, off);
}

/* ZTE OEM 00:19:C6 Panel LED Light On/Off (MsgClass=0x07, Sub-TLV=0x20, len=7) (D-046) */
int i1905_send_zte_node_light(struct i1905_ctx *ctx, const uint8_t dst_al_mac[6], bool on)
{
	uint8_t tlvs[64], zpay[16];
	const uint8_t *tx_dst = dst_al_mac;
	int tx_if = ctx->default_ifindex;
	size_t off = 0;

	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (ctx->peers[i].used && memcmp(ctx->peers[i].al_mac, dst_al_mac, 6) == 0) {
			ctx->peers[i].light_state = on ? 1 : 0;
			tx_dst = ctx->peers[i].src_mac;
			if (ctx->peers[i].rx_ifindex > 0)
				tx_if = ctx->peers[i].rx_ifindex;
			break;
		}
	}

	ctx->zte_tunnel_seq = (uint8_t)((ctx->zte_tunnel_seq + 1U) & 7U);
	memcpy(zpay, ZTE_1905_OUI, 3);
	zpay[3] = 0x02; zpay[4] = ctx->zte_tunnel_seq; zpay[5] = 0x07;
	zpay[6] = 0x20; wr_be16(zpay + 7, 7);
	memcpy(zpay + 9, dst_al_mac, 6);
	zpay[15] = on ? 0x01U : 0x00U;

	if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) ||
	    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_VENDOR_SPECIFIC, zpay, 16))
		return -ENOSPC;

	return send_cmdu_tlvs(ctx, tx_if, tx_dst,
			      CMDU_VENDOR_SPECIFIC, alloc_mid(ctx), false, tlvs, off);
}

/* ZTE OEM 00:19:C6 Wi-Fi 7 MLO Tunnel Notification (02 00 fe) (D-044) */
int i1905_send_zte_mlo_sync(struct i1905_ctx *ctx, const uint8_t dst_al_mac[6], bool mlo_en)
{
	uint8_t tlvs[128], zpay[64];
	const uint8_t *tx_dst = dst_al_mac;
	int tx_if = ctx->default_ifindex;
	size_t off = 0;

	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (ctx->peers[i].used && memcmp(ctx->peers[i].al_mac, dst_al_mac, 6) == 0) {
			tx_dst = ctx->peers[i].src_mac;
			if (ctx->peers[i].rx_ifindex > 0)
				tx_if = ctx->peers[i].rx_ifindex;
			break;
		}
	}

	ctx->zte_tunnel_seq = (uint8_t)((ctx->zte_tunnel_seq + 1U) & 7U);
	memset(zpay, 0, sizeof(zpay));
	memcpy(zpay, ZTE_1905_OUI, 3);
	zpay[3] = 0x02; zpay[4] = ctx->zte_tunnel_seq; zpay[5] = 0xFEU;
	zpay[6] = 0xFEU; wr_be16(zpay + 7, 50);
	wr_be16(zpay + 9, 36);
	memcpy(zpay + 11, "cspd.wlan_manage.wlan_mgr", 25);
	wr_be32(zpay + 47, 1U);
	wr_be32(zpay + 51, 4U);
	wr_be32(zpay + 55, mlo_en ? 1U : 0U);

	if (!tlv_put(tlvs, sizeof(tlvs), &off, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) ||
	    !tlv_put(tlvs, sizeof(tlvs), &off, TLV_VENDOR_SPECIFIC, zpay, 59))
		return -ENOSPC;

	return send_cmdu_tlvs(ctx, tx_if, tx_dst,
			      CMDU_VENDOR_SPECIFIC, alloc_mid(ctx), false, tlvs, off);
}

int i1905_forget_peer(struct i1905_ctx *ctx, const uint8_t al_mac[6])
{
	if (!ctx || !al_mac)
		return -EINVAL;
	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		if (!ctx->peers[i].used)
			continue;
		if (memcmp(ctx->peers[i].al_mac, al_mac, 6) == 0 ||
		    memcmp(ctx->peers[i].src_mac, al_mac, 6) == 0) {
			memset(&ctx->peers[i], 0, sizeof(ctx->peers[i]));
		}
	}
	uint8_t out_cnt = 0;
	for (uint8_t i = 0; i < ctx->enrolled_count && i < I1905_MAX_PEERS; i++) {
		if (memcmp(ctx->enrolled_macs[i], al_mac, 6) != 0) {
			if (out_cnt != i)
				memcpy(ctx->enrolled_macs[out_cnt], ctx->enrolled_macs[i], 6);
			out_cnt++;
		}
	}
	ctx->enrolled_count = out_cnt;
	return 0;
}

/* ---------------- Complete CMDU Dispatcher ---------------- */

static void send_1905_ack(struct i1905_ctx *ctx, int rx_ifindex,
			  const uint8_t dst_mac[6], uint16_t rx_mid)
{
	(void)send_cmdu_tlvs(ctx, rx_ifindex, dst_mac, CMDU_1905_ACK,
			     rx_mid, false, NULL, 0);
}

static void send_higher_layer_resp(struct i1905_ctx *ctx,
				   const struct i1905_peer *peer,
				   int rx_ifindex,
				   const uint8_t dst_mac[6], uint16_t rx_mid)
{
	uint8_t tlvs[512], dev_id[192], ipv4_tlv[32], zhop[16];
	size_t off = 0;
	uint8_t prof_v = 0x01; /* 1905.1a */

	memset(dev_id, 0, sizeof(dev_id));
	snprintf((char *)dev_id, 64, "%s", ctx->hostname);
	snprintf((char *)dev_id + 64, 64, "ZTE");
	snprintf((char *)dev_id + 128, 64, "%s", ctx->model);

	memset(ipv4_tlv, 0, sizeof(ipv4_tlv));
	ipv4_tlv[0] = 1;
	memcpy(ipv4_tlv + 1, ctx->al_mac, 6);
	ipv4_tlv[7] = 1;
	ipv4_tlv[8] = ctx->is_controller ? 2U : 1U;
	memcpy(ipv4_tlv + 9, ctx->ipv4, 4);

	(void)tlv_put(tlvs, sizeof(tlvs), &off, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6);
	(void)tlv_put(tlvs, sizeof(tlvs), &off, TLV_1905_PROFILE_VERSION, &prof_v, 1);
	(void)tlv_put(tlvs, sizeof(tlvs), &off, TLV_DEVICE_IDENTIFICATION, dev_id, 192);
	(void)tlv_put(tlvs, sizeof(tlvs), &off, TLV_IPV4, ipv4_tlv, 17);

	/* ZTE OEM CurHop = 2 sub-TLV 0x43 (D-039, omitted for known third-party vendors) */
	if (ctx->is_controller && ctx->proto_mode != PROTO_MODE_EASYMESH_STD &&
	    !peer_is_known_non_zte(peer)) {
		memcpy(zhop, ZTE_1905_OUI, 3);
		zhop[3] = 0x02; zhop[4] = 0x00; zhop[5] = 0x00;
		zhop[6] = 0x43; wr_be16(zhop + 7, 4);
		wr_be32(zhop + 9, 2U);
		(void)tlv_put(tlvs, sizeof(tlvs), &off, TLV_VENDOR_SPECIFIC, zhop, 13);
	}

	(void)send_cmdu_tlvs(ctx, rx_ifindex, dst_mac, CMDU_HIGHER_LAYER_RESPONSE,
			     rx_mid, false, tlvs, off);
}

static bool ipv4_same_slash24(const uint8_t a[4], const uint8_t b[4])
{
	return (a[0] != 0 || a[1] != 0 || a[2] != 0 || a[3] != 0) &&
	       a[0] == b[0] && a[1] == b[1] && a[2] == b[2];
}

static bool ip_str_in_ctrl_subnet(const struct i1905_ctx *ctx, const char *ip_str)
{
	unsigned int o0 = 0, o1 = 0, o2 = 0, o3 = 0;
	if (!ip_str || !ip_str[0] ||
	    (ctx->ipv4[0] == 0 && ctx->ipv4[1] == 0 && ctx->ipv4[2] == 0 && ctx->ipv4[3] == 0))
		return true;
	if (sscanf(ip_str, "%u.%u.%u.%u", &o0, &o1, &o2, &o3) != 4 ||
	    o0 > 255U || o1 > 255U || o2 > 255U || o3 > 255U)
		return false;
	uint8_t oct[4] = { (uint8_t)o0, (uint8_t)o1, (uint8_t)o2, (uint8_t)o3 };
	return ipv4_same_slash24(ctx->ipv4, oct);
}

static void parse_ipv4_tlv_payload(const struct i1905_ctx *ctx,
				   const uint8_t *v, size_t l, char out_ip[16])
{
	if (l < 1)
		return;
	uint8_t nif = v[0];
	size_t q = 1;
	uint8_t best_ip[4] = { 0, 0, 0, 0 };
	int best_score = 0;

	for (uint8_t i = 0; i < nif && q + 7U <= l; i++) {
		uint8_t nip = v[q + 6U];
		q += 7U;
		for (uint8_t a = 0; a < nip && q + 9U <= l; a++) {
			uint8_t atype = v[q];
			const uint8_t *ip = v + q + 1U;
			if ((ip[0] != 0 || ip[1] != 0 || ip[2] != 0 || ip[3] != 0) &&
			    ip[0] != 127 && !(ip[0] == 169 && ip[1] == 254)) {
				int score = 1;
				if (atype == 1U)
					score = 2;
				if (ipv4_same_slash24(ctx->ipv4, ip))
					score = (atype == 1U) ? 4 : 3;
				if (score > best_score) {
					best_score = score;
					memcpy(best_ip, ip, 4);
				}
			}
			q += 9U;
		}
	}
	if (best_score > 0)
		snprintf(out_ip, 16, "%u.%u.%u.%u",
			 best_ip[0], best_ip[1], best_ip[2], best_ip[3]);
}

/*
 * Fold WSC MsgType into CMDU 0x0009 dedup key so OEM stacks that reuse MID across
 * M1->M3->M5->M7->Done are never misclassified as duplicate frames (S1-PRE-18).
 */
static uint16_t compute_dedup_mtype(uint16_t mtype, const uint8_t *tlvs, size_t tlvs_len)
{
	if (mtype == CMDU_VENDOR_SPECIFIC) {
		size_t off = 0;
		while (off + 3U <= tlvs_len) {
			uint8_t t = tlvs[off];
			uint16_t l = rd_be16(tlvs + off + 1U);
			if (t == TLV_END_OF_MESSAGE || off + 3U + l > tlvs_len)
				break;
			if (t == TLV_VENDOR_SPECIFIC && l >= 6U &&
			    memcmp(tlvs + off + 3U, TPLINK_1905_OUI, 3) == 0)
				return (uint16_t)(0x0400U | tlvs[off + 6U]);
			off += 3U + l;
		}
		return mtype;
	}
	if (mtype != CMDU_AP_AUTOCONFIG_WSC)
		return mtype;
	size_t off = 0;
	while (off + 3U <= tlvs_len) {
		uint8_t t = tlvs[off];
		uint16_t l = rd_be16(tlvs + off + 1U);
		if (t == TLV_END_OF_MESSAGE || off + 3U + l > tlvs_len)
			break;
		if ((t == TLV_WSC || (t == 0x0FU && l >= 64U)) && l >= 8U) {
			uint8_t wm = wsc_peek_msg_type(tlvs + off + 3U, l);
			if (wm != 0)
				return (uint16_t)(0x0900U | wm);
		}
		off += 3U + l;
	}
	return mtype;
}

static bool cmdu_check_and_record_dedup(struct i1905_ctx *ctx,
					const uint8_t src_mac[6],
					uint16_t dedup_mtype, uint16_t mid,
					int64_t now_mono)
{
	for (unsigned int i = 0; i < 128U; i++) {
		if (ctx->dedup[i].exp_mono >= now_mono &&
		    ctx->dedup[i].mid == mid &&
		    ctx->dedup[i].mtype == dedup_mtype &&
		    memcmp(ctx->dedup[i].src_mac, src_mac, 6) == 0)
			return true;
	}
	unsigned int di = ctx->dedup_idx++ & 127U;
	memcpy(ctx->dedup[di].src_mac, src_mac, 6);
	ctx->dedup[di].mid = mid;
	ctx->dedup[di].mtype = dedup_mtype;
	ctx->dedup[di].exp_mono = now_mono + 12;
	return false;
}

/* Parse TLV 0x96 Associated STA Link Metrics inside CMDU 0x800C / 0x800E (S1-PRE-09) */
static void parse_sta_link_metrics_tlvs(struct i1905_peer *peer,
					const uint8_t *tlvs, size_t tlvs_len)
{
	size_t p = 0;

	if (!peer)
		return;
	while (p + 3U <= tlvs_len) {
		uint8_t t = tlvs[p];
		uint16_t l = rd_be16(tlvs + p + 1U);
		if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
			break;
		const uint8_t *v = tlvs + p + 3U;
		if (t == TLV_MAP_ASSOC_STA_LINK_METRICS && l >= 7U) {
			const uint8_t *sta_mac = v;
			uint8_t nbss = v[6];
			if (nbss >= 1U && 7U + 19U <= l) {
				uint32_t dl_mbps = rd_be32(v + 7U + 10U);
				uint32_t ul_mbps = rd_be32(v + 7U + 14U);
				uint8_t rcpi = v[7U + 18U];
				int rssi = ((int)rcpi / 2) - 110;
				if (rssi < -105) rssi = -105;
				if (rssi > -15)  rssi = -15;
				uint16_t tx_m = (dl_mbps > 65000U) ? 65000U : (uint16_t)dl_mbps;
				uint16_t rx_m = (ul_mbps > 65000U) ? 65000U : (uint16_t)ul_mbps;
				peer_update_sta_metric(peer, sta_mac, (int8_t)rssi, rx_m, tx_m);
			}
		}
		p += 3U + l;
	}
}

/* ---------------- Clean-Room TP-Link EasyMesh Pairwise & CCM Uplink ---------------- */

static void tp_ensure_keys(struct i1905_ctx *ctx)
{
	if (ctx->tp_keys_ready)
		return;
	if (zm_csprng(ctx->tp_ucast_key, 16U) < 0)
		memset(ctx->tp_ucast_key, 0x5AU, 16U);
	if (zm_csprng(ctx->tp_mcast_key, 16U) < 0)
		memset(ctx->tp_mcast_key, 0xA5U, 16U);
	ctx->tp_ucast_key[0] |= 0x01U; /* guarantee non-zero */
	ctx->tp_mcast_key[0] |= 0x02U;
	ctx->tp_ucast_pn = 0;
	ctx->tp_mcast_pn = 0;
	ctx->tp_keys_ready = true;
}

static void tp_wr_le64(uint8_t out[8], uint64_t v)
{
	for (int i = 0; i < 8; i++) {
		out[i] = (uint8_t)(v & 0xffU);
		v >>= 8;
	}
}

static bool tp_sub_tlv_put(uint8_t *buf, size_t cap, size_t *off,
			   uint8_t stype, const void *val, uint16_t slen)
{
	if (*off + 3U + slen > cap)
		return false;
	buf[*off] = stype;
	wr_be16(buf + *off + 1U, slen);
	if (slen > 0U && val)
		memcpy(buf + *off + 3U, val, slen);
	*off += 3U + slen;
	return true;
}

/* IEEE 802.11i-style PRF-SHA1 with UTF-32LE label "Pairwise key expansion" (88B) */
static void tp_derive_ptk(const uint8_t pmk[32],
			  const uint8_t peer_nonce[32], const uint8_t peer_mac[6],
			  const uint8_t local_nonce[32], const uint8_t local_mac[6],
			  uint8_t ptk_out[20])
{
	static const char lbl[] = "Pairwise key expansion";
	uint8_t buf[88U + 1U + 76U + 1U];
	size_t off = 0;

	memset(buf, 0, sizeof(buf));
	for (size_t i = 0; i < 22U; i++)
		buf[i * 4U] = (uint8_t)lbl[i];
	off = 88U;
	buf[off++] = 0x00U;

	if (memcmp(local_mac, peer_mac, 6) < 0) {
		memcpy(buf + off, local_mac, 6);
		memcpy(buf + off + 6U, peer_mac, 6);
	} else {
		memcpy(buf + off, peer_mac, 6);
		memcpy(buf + off + 6U, local_mac, 6);
	}
	off += 12U;

	if (memcmp(local_nonce, peer_nonce, 32) < 0) {
		memcpy(buf + off, local_nonce, 32);
		memcpy(buf + off + 32U, peer_nonce, 32);
	} else {
		memcpy(buf + off, peer_nonce, 32);
		memcpy(buf + off + 32U, local_nonce, 32);
	}
	off += 64U;
	buf[off++] = 0x00U;

	zm_hmac_sha1(pmk, 32U, buf, off, ptk_out);
	zm_memzero_explicit(buf, sizeof(buf));
}

static bool tp_aes_wrap_key16(const uint8_t kek[16], const uint8_t key16[16],
			      uint8_t out48[48])
{
	size_t clen = 0;
	if (zm_csprng(out48, 16U) < 0)
		memset(out48, 0x3CU, 16U);
	if (zm_aes128_cbc_encrypt_pkcs7(kek, out48, key16, 16U,
					out48 + 16U, 32U, &clen) != 0 ||
	    clen != 32U)
		return false;
	return true;
}

/*
 * Wrap an inner IEEE 1905.1 CMDU TLV body in TP-Link's AES-128-CCM envelope
 * (OUI 00:0A:EB sub 0x59 metadata + sub 0x58 PN[8]||0x00||CCM_CT+Tag16).
 */
static int tp_send_encrypted_cmdu(struct i1905_ctx *ctx, int ifindex,
				  const uint8_t dst_mac[6], uint16_t mtype,
				  uint16_t mid, bool is_mcast,
				  uint8_t inner_tp_sub,
				  const uint8_t *inner_tlvs,
				  size_t inner_tlvs_len)
{
	uint8_t pt[1360], ct[1380], aad[37], wire[1480];
	uint8_t sub59_val[6], pn_le[8];
	size_t pt_len = inner_tlvs_len + 3U;
	size_t ct_len = 0, woff = 0;

	if (!ctx->tx_cb || pt_len > sizeof(pt))
		return -EINVAL;
	tp_ensure_keys(ctx);

	if (inner_tlvs_len > 0U)
		memcpy(pt, inner_tlvs, inner_tlvs_len);
	pt[inner_tlvs_len] = 0x00U;
	pt[inner_tlvs_len + 1U] = 0x00U;
	pt[inner_tlvs_len + 2U] = 0x00U;

	uint64_t pn = is_mcast ? ++ctx->tp_mcast_pn : ++ctx->tp_ucast_pn;
	tp_wr_le64(pn_le, pn);
	const uint8_t *key = is_mcast ? ctx->tp_mcast_key : ctx->tp_ucast_key;

	size_t sub58_val_len = 9U + pt_len + 16U;
	size_t sub58_tlv_total = 3U + 6U + sub58_val_len;

	/* Build 37B AAD: Eth[14] || CMDU_hdr[8] || sub=0x59 TLV[15] */
	memcpy(aad, dst_mac, 6);
	memcpy(aad + 6U, ctx->al_mac, 6);
	aad[12] = 0x89U;
	aad[13] = 0x3AU;
	aad[14] = 0x00U;
	aad[15] = 0x00U;
	wr_be16(aad + 16U, mtype);
	wr_be16(aad + 18U, mid);
	aad[20] = 0x00U;
	aad[21] = 0x80U; /* last_fragment=1, relay=0 */

	sub59_val[0] = 0x01U; /* crypt_ver = 1 */
	wr_be16(sub59_val + 1U, 37U); /* AAD total bytes (Eth14 + CMDU8 + sub59_15) */
	wr_be16(sub59_val + 3U, (uint16_t)sub58_tlv_total);
	sub59_val[5] = inner_tp_sub;

	size_t aoff = 22U;
	if (!tlv_put_tplink_sub(aad, sizeof(aad), &aoff, 0x59U, sub59_val, 6U) ||
	    aoff != 37U)
		return -EINVAL;

	if (zm_aes128_ccm_encrypt(key, pn_le, 8U, aad, 37U,
				  pt, pt_len, 16U,
				  ct, sizeof(ct), &ct_len) != 0)
		return -EINVAL;

	/* Assemble wire payload (after 14B Ethernet header) */
	if (23U + 3U + 6U + 9U + ct_len + 3U > sizeof(wire))
		return -ENOSPC;
	memcpy(wire, aad + 14U, 23U);
	woff = 23U;

	/* sub=0x58 TLV: 0x0B | BE16(6 + 9 + ct_len) | 00:0A:EB | 0x58 | BE16(9 + ct_len) | PN[8] | 0x00 | ct */
	wire[woff] = TLV_VENDOR_SPECIFIC;
	wr_be16(wire + woff + 1U, (uint16_t)(6U + 9U + ct_len));
	memcpy(wire + woff + 3U, TPLINK_1905_OUI, 3);
	wire[woff + 6U] = 0x58U;
	wr_be16(wire + woff + 7U, (uint16_t)(9U + ct_len));
	memcpy(wire + woff + 9U, pn_le, 8U);
	wire[woff + 17U] = 0x00U;
	memcpy(wire + woff + 18U, ct, ct_len);
	woff += 18U + ct_len;

	/* Outer End-of-Message TLV */
	wire[woff++] = 0x00U;
	wire[woff++] = 0x00U;
	wire[woff++] = 0x00U;

	return ctx->tx_cb(ctx->cb_priv, ifindex, dst_mac, wire, woff);
}

/* Send encrypted unicast TP-Link sub=0x6A (mesh_passthrough DS JSON) */
static void tp_send_passthrough_ds(struct i1905_ctx *ctx, int ifindex,
				   const uint8_t dst_mac[6],
				   const char *req_id, const char *json)
{
	uint8_t pay[512], inner[640];
	size_t poff = 0, ioff = 0;
	uint8_t dir = 0x00U;
	size_t id_len = strlen(req_id);
	size_t j_len = strlen(json) + 1U; /* include NUL for jsonObjectFromString */

	if (id_len == 0U || id_len > 31U || j_len > 440U)
		return;
	if (!tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x02U, req_id, (uint16_t)id_len) ||
	    !tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x03U, &dir, 1U) ||
	    !tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x04U, json, (uint16_t)j_len) ||
	    poff + 3U > sizeof(pay))
		return;
	pay[poff++] = 0x00U;
	pay[poff++] = 0x00U;
	pay[poff++] = 0x00U;

	if (tlv_put_tplink_sub(inner, sizeof(inner), &ioff, 0x6AU, pay, (uint16_t)poff) &&
	    tlv_put_tplink_common_tail(ctx, inner, sizeof(inner), &ioff))
		(void)tp_send_encrypted_cmdu(ctx, ifindex, dst_mac,
					     CMDU_VENDOR_SPECIFIC, alloc_mid(ctx),
					     false, 0x6AU, inner, ioff);
}

/* Register CAP AL MAC into RE's /mapd/topology_db via sub=0x6A so parse_cmdu_message calls netif_eth_set_bh() */
static void tp_sync_cap_to_re_topo_db(struct i1905_ctx *ctx, int ifindex,
				      const uint8_t dst_mac[6], bool do_set)
{
	char mac_key[16], json[256];
	const uint8_t *m = ctx->al_mac;

	/* TP-Link TPDS @type:"MAC" requires 12-char uppercase hex WITHOUT colons/hyphens! */
	snprintf(mac_key, sizeof(mac_key), "%02X%02X%02X%02X%02X%02X",
		 m[0], m[1], m[2], m[3], m[4], m[5]);
	if (!do_set) {
		snprintf(json, sizeof(json),
			 "{\"method\":\"add\",\"mapd\":{\"table\":\"topology_db\","
			 "\"name\":\"%s\",\"para\":{\"mac\":\"%s\",\"name\":\"ZWRT\",\"model\":\"ZWRT\"}}}",
			 mac_key, mac_key);
		tp_send_passthrough_ds(ctx, ifindex, dst_mac, "1", json);
	} else {
		snprintf(json, sizeof(json),
			 "{\"method\":\"set\",\"mapd\":{\"%s\":{\"mac\":\"%s\",\"name\":\"ZWRT\",\"model\":\"ZWRT\"}}}",
			 mac_key, mac_key);
		tp_send_passthrough_ds(ctx, ifindex, dst_mac, "2", json);
	}
}

static bool tp_discovery_paused(const struct i1905_ctx *ctx, int64_t now_mono)
{
	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		const struct i1905_peer *p = &ctx->peers[i];
		if (!p->used || !p->is_tplink_ez || (now_mono - p->last_seen_mono) > 45)
			continue;
		if (p->tp_ageout_until_mono > now_mono)
			return true;
		if ((p->tp_pw_ready || p->wsc_last_stage >= WSC_MSG_M8) &&
		    !p->tp_topo_synced && (now_mono - p->last_seen_mono) <= 12)
			return true;
	}
	return false;
}

static bool tp_ageout_active(const struct i1905_ctx *ctx, int64_t now_mono)
{
	for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
		const struct i1905_peer *p = &ctx->peers[i];
		if (p->used && p->is_tplink_ez && p->tp_ageout_until_mono > now_mono)
			return true;
	}
	return false;
}

/* Broadcast encrypted TP-Link sub=0x4C (bh_info_inform, 102B) advertising CAP wired uplink */
static void tp_send_bh_info_inform(struct i1905_ctx *ctx, int ifindex)
{
	uint8_t bh[102], mid_buf[9], inner[256];
	size_t ioff = 0;

	memset(bh, 0, sizeof(bh));
	bh[0] = 0x03U; /* bh_info version 3 */
	bh[3] = 0x00U; /* distance2cap = 0 (CAP) */
	bh[4] = 0x01U; /* is_controller = 1 */
	bh[6] = 0x00U; /* linkmap = 0 */
	memcpy(bh + 7U, ctx->al_mac, 6U);
	bh[13] = 0xE8U; /* LE16 rate2cap = 1000 Mbps */
	bh[14] = 0x03U;
	memcpy(bh + 15U, ctx->al_mac, 6U); /* cap_al_mac */
	bh[21] = 0x03U; /* wan_status = 3 (WAN online + Internet reachable; Pass-1 priority) */
	bh[22] = 0x00U;
	build_tplink_ctrl_mesh_id(ctx, mid_buf);
	memcpy(bh + 23U, mid_buf + 1U, 8U); /* 8B network_id */

	/* Populate confirmed downstream peer AL MACs (bh[53]=count, bh[54..]=6B*N, max 8) */
	uint8_t nsta = 0;
	for (unsigned int i = 0; i < I1905_MAX_PEERS && nsta < 8U; i++) {
		if (!ctx->peers[i].used || !ctx->peers[i].is_tplink_ez ||
		    !ctx->peers[i].tp_uplink_confirmed)
			continue;
		memcpy(bh + 54U + (size_t)nsta * 6U, ctx->peers[i].al_mac, 6U);
		nsta++;
	}
	bh[53] = nsta;

	if (tlv_put_tplink_sub(inner, sizeof(inner), &ioff, 0x4CU, bh, sizeof(bh)) &&
	    tlv_put_tplink_common_tail(ctx, inner, sizeof(inner), &ioff))
		(void)tp_send_encrypted_cmdu(ctx, ifindex, I1905_MCAST_MAC,
					     CMDU_VENDOR_SPECIFIC, alloc_mid(ctx),
					     true, 0x4CU, inner, ioff);
}

static void tp_send_cap_discovery(struct i1905_ctx *ctx, int ifindex)
{
	uint8_t tp_dtlvs[256], mid_buf[9];
	uint8_t sup_svc[2] = { 0x01U, 0x00U };
	uint8_t b_one = 0x01U;
	uint8_t ver6[3] = { 0x00, 0x00, 0x06 };
	uint8_t tp_prod_st[4] = { 0x00, 0x00, 0x00, 0x22 };
	size_t tpoff = 0;

	build_tplink_ctrl_mesh_id(ctx, mid_buf);
	if (tlv_put(tp_dtlvs, sizeof(tp_dtlvs), &tpoff, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) &&
	    tlv_put(tp_dtlvs, sizeof(tp_dtlvs), &tpoff, TLV_MAC_ADDRESS, ctx->al_mac, 6) &&
	    tlv_put_tplink_sub(tp_dtlvs, sizeof(tp_dtlvs), &tpoff, 0x92U, &b_one, 1U) &&
	    tlv_put_tplink_sub(tp_dtlvs, sizeof(tp_dtlvs), &tpoff, 0x01U, mid_buf, 9U) &&
	    tlv_put(tp_dtlvs, sizeof(tp_dtlvs), &tpoff, TLV_MAP_SUPPORTED_SERVICE, sup_svc, 2) &&
	    tlv_put_tplink_sub(tp_dtlvs, sizeof(tp_dtlvs), &tpoff, 0x02U, ver6, 3U) &&
	    tlv_put_tplink_sub(tp_dtlvs, sizeof(tp_dtlvs), &tpoff, 0xA8U, &b_one, 1U) &&
	    tlv_put_tplink_sub(tp_dtlvs, sizeof(tp_dtlvs), &tpoff, 0xA7U, tp_prod_st, 4U) &&
	    tlv_put_tplink_sub(tp_dtlvs, sizeof(tp_dtlvs), &tpoff, 0x68U, ctx->al_mac, 6U))
		(void)send_cmdu_tlvs(ctx, ifindex, I1905_MCAST_MAC,
				     CMDU_TOPOLOGY_DISCOVERY, alloc_mid(ctx),
				     false, tp_dtlvs, tpoff);
}

/* Decrypt incoming TP-Link AES-128-CCM CMDU (sub 0x59 + sub 0x58) */
static bool tp_try_decrypt_cmdu(const struct i1905_ctx *ctx,
				const uint8_t dst_mac[6], const uint8_t src_mac[6],
				const uint8_t *pkt, size_t pkt_len,
				uint8_t *plain_tlvs, size_t plain_cap,
				size_t *plain_len_out)
{
	if (!ctx->tp_keys_ready || pkt_len < 8U + 15U + 18U)
		return false;
	const uint8_t *t59 = pkt + 8U;
	if (t59[0] != TLV_VENDOR_SPECIFIC)
		return false;
	uint16_t l59 = rd_be16(t59 + 1U);
	if (l59 < 12U || 8U + 3U + l59 > pkt_len)
		return false;
	if (memcmp(t59 + 3U, TPLINK_1905_OUI, 3) != 0 || t59[6] != 0x59U)
		return false;
	uint16_t s59_len = rd_be16(t59 + 7U);
	if (s59_len < 6U || 6U + s59_len > l59)
		return false;
	const uint8_t *v59 = t59 + 9U;
	if (v59[0] != 0x01U)
		return false;

	uint16_t aad_len = rd_be16(v59 + 1U);
	if (aad_len < 22U || aad_len > 160U || (size_t)(aad_len - 14U) >= pkt_len)
		return false;
	const uint8_t *t58 = pkt + (aad_len - 14U);
	size_t rem = pkt_len - (size_t)(aad_len - 14U);
	if (rem < 18U || t58[0] != TLV_VENDOR_SPECIFIC)
		return false;
	uint16_t l58 = rd_be16(t58 + 1U);
	if (l58 < 6U + 9U + 16U || 3U + (size_t)l58 > rem)
		return false;
	if (memcmp(t58 + 3U, TPLINK_1905_OUI, 3) != 0 || t58[6] != 0x58U)
		return false;
	uint16_t s58_len = rd_be16(t58 + 7U);
	if (s58_len < 9U + 16U || 6U + s58_len > l58)
		return false;

	uint8_t aad[160];
	memcpy(aad, dst_mac, 6);
	memcpy(aad + 6U, src_mac, 6);
	aad[12] = 0x89U;
	aad[13] = 0x3AU;
	memcpy(aad + 14U, pkt, (size_t)(aad_len - 14U));
	aad[14] = 0x00U;
	aad[15] = 0x00U;

	const uint8_t *pn = t58 + 9U;
	const uint8_t *ct = t58 + 18U;
	size_t ct_len = (size_t)(s58_len - 9U);
	size_t pt_len = 0;

	int rc = zm_aes128_ccm_decrypt(ctx->tp_ucast_key, pn, 8U, aad, aad_len,
				       ct, ct_len, 16U,
				       plain_tlvs, plain_cap, &pt_len);
	if (rc != 0)
		rc = zm_aes128_ccm_decrypt(ctx->tp_mcast_key, pn, 8U, aad, aad_len,
					   ct, ct_len, 16U,
					   plain_tlvs, plain_cap, &pt_len);
	if (rc != 0)
		return false;

	/* Trim at End-of-Message TLV so caller gets valid_tlvs_len */
	size_t vlen = 0;
	while (vlen + 3U <= pt_len) {
		uint8_t t = plain_tlvs[vlen];
		uint16_t l = rd_be16(plain_tlvs + vlen + 1U);
		if (t == TLV_END_OF_MESSAGE && l == 0U)
			break;
		if (vlen + 3U + l > pt_len)
			break;
		vlen += 3U + l;
	}
	*plain_len_out = vlen;
	return true;
}

/* Handle TP-Link 00:0A:EB vendor sub-CMDUs (0x53/0x55 pairwise + 0x60/0x62 LAN uplink) */
static void tp_handle_vendor_sub(struct i1905_ctx *ctx, struct i1905_peer *peer,
				 int rx_ifindex, const char *rx_ifname,
				 const uint8_t src_mac[6], uint16_t mid,
				 uint8_t sub, const uint8_t *sv, uint16_t sl,
				 int64_t now_mono)
{
	if (!ctx->is_controller || !ctx->enabled)
		return;
	if (!peer)
		peer = find_or_alloc_peer(ctx, src_mac, src_mac, rx_ifindex, rx_ifname, now_mono);
	if (!peer)
		return;
	if (!peer->is_zwrt) {
		peer->is_tplink_ez = true;
		peer->is_zte_oem = false;
		if (peer->vendor[0] == '\0' || strcmp(peer->vendor, "Generic-1905") == 0)
			snprintf(peer->vendor, sizeof(peer->vendor), "TP-Link");
	}

	if (sub == 0x53U) {
		/* Pairwise Message 1 (RE -> CAP): sub-TLV 0x01 ver=1, 0x02 ANonce(32B) */
		uint8_t ver = 0;
		const uint8_t *anonce = NULL;
		size_t p = 0;
		while (p + 3U <= sl) {
			uint8_t st = sv[p];
			uint16_t stl = rd_be16(sv + p + 1U);
			if (st == 0U && stl == 0U)
				break;
			if (p + 3U + stl > sl)
				break;
			if (st == 0x01U && stl == 1U)
				ver = sv[p + 3U];
			else if (st == 0x02U && stl == 32U)
				anonce = sv + p + 3U;
			p += 3U + stl;
		}
		if (ver != 0x01U || !anonce)
			return;

		bool anonce_changed = (memcmp(peer->tp_anonce, anonce, 32U) != 0);
		memcpy(peer->tp_anonce, anonce, 32U);
		uint8_t z32[32] = { 0 };
		if (anonce_changed || memcmp(peer->tp_snonce, z32, 32U) == 0) {
			if (zm_csprng(peer->tp_snonce, 32U) < 0)
				memset(peer->tp_snonce, 0x77U, 32U);
		}

		uint8_t tok[32], mid_buf[9];
		build_tplink_identity_token(ctx, NULL, tok);
		if (!ctx->tp_pmk_valid || memcmp(ctx->tp_pmk_token, tok, 32U) != 0) {
			build_tplink_ctrl_mesh_id(ctx, mid_buf);
			zm_pbkdf2_hmac_sha1(tok, 32U, mid_buf + 1U, 8U, 4096U, ctx->tp_pmk, 32U);
			memcpy(ctx->tp_pmk_token, tok, 32U);
			ctx->tp_pmk_valid = true;
		}
		tp_derive_ptk(ctx->tp_pmk, peer->tp_anonce, peer->al_mac,
			      peer->tp_snonce, ctx->al_mac, peer->tp_ptk);
		zm_memzero_explicit(tok, sizeof(tok));

		/* Build Pairwise Message 2 (sub=0x54): 0x01 ver=1 | 0x04 SNonce | 0x05 MIC(16B) | 00 00 00 */
		uint8_t pay[96], mic[20], rtlv[192];
		size_t poff = 0, roff = 0;
		uint8_t b_ver = 0x01U;
		if (!tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x01U, &b_ver, 1U) ||
		    !tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x04U, peer->tp_snonce, 32U))
			return;
		zm_hmac_sha1(peer->tp_ptk, 16U, pay, poff, mic);
		if (!tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x05U, mic, 16U) ||
		    poff + 3U > sizeof(pay))
			return;
		pay[poff++] = 0x00U; pay[poff++] = 0x00U; pay[poff++] = 0x00U;

		if (tlv_put_tplink_sub(rtlv, sizeof(rtlv), &roff, 0x54U, pay, (uint16_t)poff) &&
		    tlv_put_tplink_common_tail(ctx, rtlv, sizeof(rtlv), &roff)) {
			(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
					     CMDU_VENDOR_SPECIFIC, alloc_mid(ctx),
					     false, rtlv, roff);
			emit_diag_event(ctx, now_mono, src_mac, rx_ifname,
					"tp_pw_54_tx", "Sent TP-Link pairwise M2 (0x54)");
		}
	} else if (sub == 0x55U) {
		/* Pairwise Message 3 (RE -> CAP): verify sub-TLV 0x05 MIC, reply 0x56 with wrapped keys */
		const uint8_t *peer_mic = NULL;
		size_t mic_off = 0, p = 0;
		while (p + 3U <= sl) {
			uint8_t st = sv[p];
			uint16_t stl = rd_be16(sv + p + 1U);
			if (st == 0U && stl == 0U)
				break;
			if (p + 3U + stl > sl)
				break;
			if (st == 0x05U && stl == 16U) {
				peer_mic = sv + p + 3U;
				mic_off = p;
				break;
			}
			p += 3U + stl;
		}
		if (!peer_mic || mic_off == 0U)
			return;
		uint8_t exp_mic[20];
		zm_hmac_sha1(peer->tp_ptk, 16U, sv, mic_off, exp_mic);
		if (!zm_const_time_eq(exp_mic, peer_mic, 16U)) {
			emit_diag_event(ctx, now_mono, src_mac, rx_ifname,
					"tp_pw_55_mic_fail", "TP-Link pairwise M3 (0x55) MIC mismatch");
			return;
		}

		tp_ensure_keys(ctx);
		uint8_t wrap_uc[48], wrap_mc[48], pn_pair[16];
		if (!tp_aes_wrap_key16(peer->tp_ptk, ctx->tp_ucast_key, wrap_uc) ||
		    !tp_aes_wrap_key16(peer->tp_ptk, ctx->tp_mcast_key, wrap_mc))
			return;
		tp_wr_le64(pn_pair, ctx->tp_ucast_pn);
		tp_wr_le64(pn_pair + 8U, ctx->tp_mcast_pn);

		/* Build Pairwise Message 4 (sub=0x56): 0x01 | 0x06 cap_mac | 0x07 ucast | 0x08 mcast | 0x0B pns | 0x05 MIC | 00 00 00 */
		uint8_t pay[208], mic[20], rtlv[300];
		size_t poff = 0, roff = 0;
		uint8_t b_ver = 0x01U;
		if (!tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x01U, &b_ver, 1U) ||
		    !tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x06U, ctx->al_mac, 6U) ||
		    !tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x07U, wrap_uc, 48U) ||
		    !tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x08U, wrap_mc, 48U) ||
		    !tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x0BU, pn_pair, 16U))
			return;
		zm_hmac_sha1(peer->tp_ptk, 16U, pay, poff, mic);
		if (!tp_sub_tlv_put(pay, sizeof(pay), &poff, 0x05U, mic, 16U) ||
		    poff + 3U > sizeof(pay))
			return;
		pay[poff++] = 0x00U; pay[poff++] = 0x00U; pay[poff++] = 0x00U;

		if (tlv_put_tplink_sub(rtlv, sizeof(rtlv), &roff, 0x56U, pay, (uint16_t)poff) &&
		    tlv_put_tplink_common_tail(ctx, rtlv, sizeof(rtlv), &roff)) {
			(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
					     CMDU_VENDOR_SPECIFIC, alloc_mid(ctx),
					     false, rtlv, roff);
			peer->tp_pw_ready = true;
			peer->tp_last_bh_inform_mono = now_mono;
			emit_diag_event(ctx, now_mono, src_mac, rx_ifname,
					"tp_pw_56_tx", "Completed TP-Link pairwise M4 (0x56), sending bh_info (0x4C)");
			tp_send_bh_info_inform(ctx, rx_ifindex);
		}
	} else if (sub == 0x57U) {
		/* Pairwise M5 complete ACK from RE: sync CAP MAC to RE /mapd/topology_db FIRST (before 0x0000!) */
		peer->tp_pw_ready = true;
		peer->tp_last_bh_inform_mono = now_mono;
		tp_sync_cap_to_re_topo_db(ctx, rx_ifindex, src_mac, false);
	} else if (sub == 0x6AU) {
		/* Encrypted mesh_passthrough DS JSON response from RE */
		char rid[24] = "?";
		size_t p = 0;
		while (p + 3U <= (size_t)sl) {
			uint8_t st = sv[p];
			uint16_t stl = rd_be16(sv + p + 1U);
			if (st == 0x00U && stl == 0U)
				break;
			if (p + 3U + stl > (size_t)sl)
				break;
			if (st == 0x02U && stl > 0U) {
				size_t rl = stl < sizeof(rid) - 1U ? (size_t)stl : sizeof(rid) - 1U;
				memcpy(rid, sv + p + 3U, rl);
				rid[rl] = '\0';
			} else if (st == 0x04U && stl > 0U) {
				const char *js = (const char *)(sv + p + 3U);
				size_t jlen = (size_t)stl;
				char dbuf[128];
				int hdr_n = snprintf(dbuf, sizeof(dbuf), "id=%s ", rid);
				size_t off = (hdr_n > 0 && (size_t)hdr_n < sizeof(dbuf) - 1U) ? (size_t)hdr_n : 0U;
				size_t cl = jlen < (sizeof(dbuf) - 1U - off) ? jlen : (sizeof(dbuf) - 1U - off);
				memcpy(dbuf + off, js, cl);
				dbuf[off + cl] = '\0';
				for (size_t i = off; i < off + cl; i++) {
					if (dbuf[i] == '"' || dbuf[i] == '\\' || (unsigned char)dbuf[i] < 0x20U)
						dbuf[i] = ' ';
				}
				emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "tp_6a_resp", dbuf);
				if (strcmp(rid, "1") == 0) {
					if (memmem(js, jlen, "-40203", 6)) {
						tp_sync_cap_to_re_topo_db(ctx, rx_ifindex, src_mac, true);
					} else if (memmem(js, jlen, "\"error_code\":0", 14)) {
						peer->tp_topo_synced = true;
						peer->tp_just_synced_new = true;
						peer->tp_topo_sync_mono = now_mono;
						tp_send_cap_discovery(ctx, rx_ifindex);
						tp_send_bh_info_inform(ctx, rx_ifindex);
					}
				} else if (strcmp(rid, "2") == 0) {
					peer->tp_topo_synced = true;
					peer->tp_topo_sync_mono = now_mono;
					tp_send_cap_discovery(ctx, rx_ifindex);
					tp_send_bh_info_inform(ctx, rx_ifindex);
				}
				break;
			}
			p += 3U + stl;
		}
	} else if (sub == 0x60U) {
		/* Encrypted LAN Uplink Confirm (RE -> CAP): reply encrypted 0x61 echoing EXACT mid! */
		uint8_t inner[96];
		size_t ioff = 0;
		if (tlv_put_tplink_sub(inner, sizeof(inner), &ioff, 0x61U, ctx->al_mac, 6U) &&
		    tlv_put_tplink_common_tail(ctx, inner, sizeof(inner), &ioff)) {
			(void)tp_send_encrypted_cmdu(ctx, rx_ifindex, src_mac,
						     CMDU_VENDOR_SPECIFIC, mid,
						     false, 0x61U, inner, ioff);
			peer->tp_pw_ready = true;
			peer->tp_uplink_confirmed = true;
			emit_diag_event(ctx, now_mono, src_mac, rx_ifname,
					"tp_uplink_61_ack", "Sent encrypted TP-Link LAN uplink confirm ACK (0x61)");
			tp_send_bh_info_inform(ctx, rx_ifindex);
		}
	} else if (sub == 0x62U) {
		/* Encrypted LAN Uplink Cancel (RE -> CAP): reply encrypted 0x63 echoing EXACT mid */
		uint8_t inner[96];
		size_t ioff = 0;
		if (tlv_put_tplink_sub(inner, sizeof(inner), &ioff, 0x63U, NULL, 0U) &&
		    tlv_put_tplink_common_tail(ctx, inner, sizeof(inner), &ioff)) {
			(void)tp_send_encrypted_cmdu(ctx, rx_ifindex, src_mac,
						     CMDU_VENDOR_SPECIFIC, mid,
						     false, 0x63U, inner, ioff);
			peer->tp_uplink_confirmed = false;
		}
	}
}

static void dispatch_complete_cmdu(struct i1905_ctx *ctx, int rx_ifindex,
				   const char *rx_ifname, bool is_wired_rx,
				   const uint8_t src_mac[6],
				   uint16_t mtype, uint16_t mid,
				   const uint8_t *tlvs, size_t tlvs_len,
				   int64_t now_mono)
{
	uint8_t peer_al[6];
	bool has_al = false;
	size_t off = 0;

	memcpy(peer_al, src_mac, 6);

	/* First pass: extract AL MAC TLV (0x01) or Device Info TLV (0x03) + ZML2 */
	while (off + 3U <= tlvs_len) {
		uint8_t t = tlvs[off];
		uint16_t l = rd_be16(tlvs + off + 1U);
		if (t == TLV_END_OF_MESSAGE || off + 3U + l > tlvs_len)
			break;
		const uint8_t *v = tlvs + off + 3U;

		if (t == TLV_AL_MAC_ADDRESS && l == 6) {
			memcpy(peer_al, v, 6);
			has_al = true;
		} else if (t == TLV_DEVICE_INFORMATION && l >= 7) {
			memcpy(peer_al, v, 6);
			has_al = true;
		} else if (t == TLV_VENDOR_SPECIFIC && l >= 8 &&
			   memcmp(v, ZTE_1905_OUI, 3) == 0 &&
			   memcmp(v + 3, "ZML2", 4) == 0 &&
			   v[7] != ZML2_SUB_ONBOARD_PART) {
			handle_zml2_cmdu(ctx, rx_ifindex, rx_ifname, is_wired_rx,
					 src_mac, tlvs, tlvs_len, v, l, now_mono);
			return;
		}
		off += 3U + l;
	}

	if (memcmp(peer_al, ctx->al_mac, 6) == 0)
		return;

	struct i1905_peer *peer = NULL;
	if (has_al || mtype == CMDU_TOPOLOGY_RESPONSE ||
	    mtype == CMDU_AP_AUTOCONFIG_WSC ||
	    mtype == CMDU_AP_METRICS_RESPONSE ||
	    mtype == CMDU_ASSOC_STA_LINK_METRICS_RSP) {
		if (!has_al) {
			peer = find_peer_by_src_or_al(ctx, src_mac);
			if (peer) {
				peer->rx_ifindex = rx_ifindex;
				if (rx_ifname && rx_ifname[0])
					snprintf(peer->rx_ifname, sizeof(peer->rx_ifname), "%.*s",
						 (int)(sizeof(peer->rx_ifname) - 1U), rx_ifname);
				peer->last_seen_mono = now_mono;
			}
		}
		if (!peer)
			peer = find_or_alloc_peer(ctx, peer_al, src_mac, rx_ifindex, rx_ifname, now_mono);
	} else {
		peer = find_peer_by_src_or_al(ctx, src_mac);
	}

	/* Learn ZTE OEM vendor/model/light from TLV 0x0B on ANY CMDU */
	if (peer) {
		size_t p = 0;
		while (p + 3U <= tlvs_len) {
			uint8_t t = tlvs[p];
			uint16_t l = rd_be16(tlvs + p + 1U);
			if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
				break;
			if (t == TLV_VENDOR_SPECIFIC && l >= 6U) {
				parse_zte_vendor_tlv(peer, tlvs + p + 3U, l);
				parse_tplink_vendor_tlv(peer, tlvs + p + 3U, l);
			}
			p += 3U + l;
		}
	}

	if (!ctx->enabled && !ctx->is_unconfigured_agent)
		return;

	if (mtype == CMDU_TOPOLOGY_DISCOVERY && peer && ctx->enabled && ctx->is_controller) {
		if (peer->is_tplink_ez) {
			/* Reply immediately if peer requested discovery response (sub=0x00) */
			size_t dp = 0;
			while (dp + 3U <= tlvs_len) {
				uint8_t dt = tlvs[dp];
				uint16_t dl = rd_be16(tlvs + dp + 1U);
				if (dt == TLV_END_OF_MESSAGE || dp + 3U + dl > tlvs_len)
					break;
				if (dt == TLV_VENDOR_SPECIFIC && dl >= 6U &&
				    memcmp(tlvs + dp + 3U, TPLINK_1905_OUI, 3) == 0 &&
				    tlvs[dp + 6U] == 0x00U) {
					if (!tp_discovery_paused(ctx, now_mono))
						tp_send_cap_discovery(ctx, rx_ifindex);
					break;
				}
				dp += 3U + dl;
			}
		}
		if (peer->model[0] == '\0' || peer->ipv4[0] == '\0') {
			uint8_t qtlvs[320], htlvs[128];
			size_t qoff = 0, hoff = 0;
			if (peer->is_tplink_ez) {
				(void)tlv_put_tplink_common_tail(ctx, qtlvs, sizeof(qtlvs), &qoff);
				(void)tlv_put_tplink_common_tail(ctx, htlvs, sizeof(htlvs), &hoff);
			} else {
				(void)tlv_put_map_profile_peer(peer, qtlvs, sizeof(qtlvs), &qoff);
				(void)tlv_put_zte_dev_iden_ext_peer(ctx, peer, qtlvs, sizeof(qtlvs), &qoff);
			}
			(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
					     CMDU_TOPOLOGY_QUERY, alloc_mid(ctx), false, qtlvs, qoff);
			(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
					     CMDU_HIGHER_LAYER_QUERY, alloc_mid(ctx), false,
					     hoff ? htlvs : NULL, hoff);
		}
	} else if (mtype == CMDU_TOPOLOGY_NOTIFICATION && ctx->enabled && ctx->is_controller) {
		/* Instant topology refresh when an Agent notifies STA join/leave (S1-PRE-22) */
		uint8_t qtlvs[320];
		size_t qoff = 0;
		if (peer && peer->is_tplink_ez) {
			(void)tlv_put_tplink_common_tail(ctx, qtlvs, sizeof(qtlvs), &qoff);
		} else {
			(void)tlv_put_map_profile_peer(peer, qtlvs, sizeof(qtlvs), &qoff);
			(void)tlv_put_zte_dev_iden_ext_peer(ctx, peer, qtlvs, sizeof(qtlvs), &qoff);
		}
		(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
				     CMDU_TOPOLOGY_QUERY, alloc_mid(ctx), false, qtlvs, qoff);
	} else if (mtype == CMDU_TOPOLOGY_QUERY && ctx->enabled) {
		uint8_t rtlvs[768], dev_info[7], sup_svc[2], op_bss[384];
		size_t roff = 0, boff = 0;

		memcpy(dev_info, ctx->al_mac, 6);
		dev_info[6] = 0;
		sup_svc[0] = 0x01;
		sup_svc[1] = ctx->is_controller ? 0x00U : 0x01U;

		op_bss[boff++] = 2;
		for (uint8_t r = 0; r < 2; r++) {
			uint8_t ruid[6];
			uint8_t bmask = (r == 0) ? 0x01U : 0x02U;
			memcpy(ruid, ctx->al_mac, 6);
			ruid[5] = (uint8_t)(ruid[5] + r);
			if (boff + 7U > sizeof(op_bss))
				break;
			memcpy(op_bss + boff, ruid, 6);
			boff += 6;
			size_t nbss_pos = boff++;
			uint8_t nbss = 0;
			for (uint8_t bi = 0; bi < ctx->bss_count && bi < I1905_MAX_BSS_SLOTS; bi++) {
				if (!ctx->bss[bi].enabled || !(ctx->bss[bi].band_mask & bmask))
					continue;
				uint8_t slen = (uint8_t)strlen(ctx->bss[bi].ssid);
				if (boff + 7U + slen > sizeof(op_bss))
					break;
				uint8_t bssid[6];
				memcpy(bssid, ruid, 6);
				bssid[5] = (uint8_t)(ruid[5] + (nbss * 2U));
				memcpy(op_bss + boff, bssid, 6);
				boff += 6;
				op_bss[boff++] = slen;
				memcpy(op_bss + boff, ctx->bss[bi].ssid, slen);
				boff += slen;
				nbss++;
			}
			op_bss[nbss_pos] = nbss;
		}

		bool is_tp = (peer && peer->is_tplink_ez);
		if (is_tp) {
			uint8_t b_one = 0x01U;
			(void)tlv_put_tplink_sub(rtlvs, sizeof(rtlvs), &roff, 0x92U, &b_one, 1U);
		}
		if (tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_DEVICE_INFORMATION, dev_info, 7) &&
		    tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_MAP_SUPPORTED_SERVICE, sup_svc, 2) &&
		    tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_MAP_AP_OPERATIONAL_BSS,
			    op_bss, (uint16_t)boff) &&
		    (is_tp ? tlv_put_tplink_common_tail(ctx, rtlvs, sizeof(rtlvs), &roff)
			   : (tlv_put_map_profile_peer(peer, rtlvs, sizeof(rtlvs), &roff) &&
			      tlv_put_zte_dev_iden_ext_peer(ctx, peer, rtlvs, sizeof(rtlvs), &roff))))
			(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
					     CMDU_TOPOLOGY_RESPONSE, mid, false, rtlvs, roff);
	} else if (mtype == CMDU_TOPOLOGY_RESPONSE && peer) {
		size_t p = 0;
		while (p + 3U <= tlvs_len) {
			uint8_t t = tlvs[p];
			uint16_t l = rd_be16(tlvs + p + 1U);
			if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
				break;
			const uint8_t *v = tlvs + p + 3U;

			if (t == TLV_MAP_AP_OPERATIONAL_BSS && l >= 1) {
				uint8_t nr = v[0];
				size_t q = 1;

				peer->bssid_count = 0;
				for (uint8_t r = 0; r < nr && q + 7U <= l; r++) {
					const uint8_t *ruid = v + q;
					uint8_t nbss = v[q + 6U];
					peer_learn_radio(peer, ruid, (r < 2) ? r : 1U, false);
					q += 7U;
					for (uint8_t b = 0; b < nbss && q + 7U <= l; b++) {
						uint8_t slen = v[q + 6U];
						if (q + 7U + slen > l) {
							q = l;
							break;
						}
						if (peer->bssid_count < I1905_MAX_PEER_BSSIDS)
							memcpy(peer->bssids[peer->bssid_count++], v + q, 6);
						for (uint8_t bi = 0; bi < ctx->bss_count && bi < I1905_MAX_BSS_SLOTS; bi++) {
							if (ctx->bss[bi].enabled &&
							    slen == strlen(ctx->bss[bi].ssid) &&
							    memcmp(v + q + 7U, ctx->bss[bi].ssid, slen) == 0) {
								peer->wsc_provisioned = true;
								break;
							}
						}
						q += 7U + slen;
					}
				}
			} else if (t == TLV_MAP_ASSOCIATED_CLIENTS && l >= 1) {
				uint8_t old_cnt = peer->sta_count;
				uint8_t old_macs[I1905_MAX_STAS_PER_PEER][6];
				int8_t old_rssi[I1905_MAX_STAS_PER_PEER];
				uint16_t old_rx[I1905_MAX_STAS_PER_PEER];
				uint16_t old_tx[I1905_MAX_STAS_PER_PEER];

				memcpy(old_macs, peer->sta_macs, sizeof(old_macs));
				memcpy(old_rssi, peer->sta_rssi, sizeof(old_rssi));
				memcpy(old_rx, peer->sta_rx_mbps, sizeof(old_rx));
				memcpy(old_tx, peer->sta_tx_mbps, sizeof(old_tx));

				uint8_t nbss = v[0];
				size_t q = 1;
				peer->sta_count = 0;
				memset(peer->sta_rssi, 0, sizeof(peer->sta_rssi));
				memset(peer->sta_rx_mbps, 0, sizeof(peer->sta_rx_mbps));
				memset(peer->sta_tx_mbps, 0, sizeof(peer->sta_tx_mbps));

				for (uint8_t b = 0; b < nbss && q + 8U <= l; b++) {
					uint16_t nsta = rd_be16(v + q + 6U);
					q += 8U;
					for (uint16_t s = 0; s < nsta && q + 8U <= l; s++) {
						if (peer->sta_count < I1905_MAX_STAS_PER_PEER) {
							uint8_t idx = peer->sta_count++;
							memcpy(peer->sta_macs[idx], v + q, 6);
							for (uint8_t oi = 0; oi < old_cnt; oi++) {
								if (memcmp(old_macs[oi], v + q, 6) == 0) {
									peer->sta_rssi[idx] = old_rssi[oi];
									peer->sta_rx_mbps[idx] = old_rx[oi];
									peer->sta_tx_mbps[idx] = old_tx[oi];
									break;
								}
							}
						}
						q += 8U;
					}
				}
			}
			p += 3U + l;
		}
	} else if (mtype == CMDU_HIGHER_LAYER_QUERY && ctx->enabled) {
		send_higher_layer_resp(ctx, peer, rx_ifindex, src_mac, mid);
	} else if (mtype == CMDU_HIGHER_LAYER_RESPONSE && peer) {
		size_t p = 0;
		while (p + 3U <= tlvs_len) {
			uint8_t t = tlvs[p];
			uint16_t l = rd_be16(tlvs + p + 1U);
			if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
				break;
			const uint8_t *v = tlvs + p + 3U;
			if ((t == TLV_DEVICE_IDENTIFICATION || t == 0x14U) && l >= 192) {
				sanitize_utf8_str(v, 64, peer->hostname, sizeof(peer->hostname));
				if (!peer->is_zwrt) {
					char vnd[68] = { 0 };
					sanitize_utf8_str(v + 64, 64, vnd, sizeof(vnd));
					if (strcasestr(vnd, "TP-LINK") || strcasestr(vnd, "TPLINK")) {
						snprintf(peer->vendor, sizeof(peer->vendor), "TP-Link");
						peer->is_zte_oem = false;
					} else if (vnd[0]) {
						snprintf(peer->vendor, sizeof(peer->vendor), "%s", vnd);
						if (strcasestr(vnd, "ZTE"))
							peer->is_zte_oem = true;
					}
				}
				sanitize_utf8_str(v + 128, 64, peer->model, sizeof(peer->model));
			} else if ((t == TLV_IPV4 || t == 0x16U) && l >= 13) {
				parse_ipv4_tlv_payload(ctx, v, l, peer->ipv4);
			}
			p += 3U + l;
		}
	} else if (mtype == CMDU_AP_AUTOCONFIG_SEARCH && ctx->enabled && ctx->is_controller &&
		   ctx->proto_mode != PROTO_MODE_PASSIVE_ONLY) {
		uint8_t req_band = 0, rtlvs[320];
		size_t p = 0, roff = 0;
		while (p + 3U <= tlvs_len) {
			uint8_t t = tlvs[p];
			uint16_t l = rd_be16(tlvs + p + 1U);
			if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
				break;
			if (t == TLV_AUTOCONFIG_FREQ_BAND && l == 1)
				req_band = tlvs[p + 3U];
			p += 3U + l;
		}
		uint8_t role_reg = 0x00;
		uint8_t sup_svc[2] = { 0x01, 0x00 };
		bool pair_open = (now_mono < ctx->pair_until_mono);
		bool tp_ez_reply = (peer && peer->is_tplink_ez && (pair_open || peer->is_enrolled));
		if (tp_ez_reply) {
			/* TP-Link 易展 (TL-7DR6430 verified): emit 0x0000 + 0x0008 with 00:0A:EB sub-TLVs (no 0xB3) */
			uint8_t dtlvs[256], mid_buf[9];
			size_t doff = 0;
			uint8_t b_one = 0x01U;
			uint8_t ver6[3] = { 0x00, 0x00, 0x06 };
			/* product_status: bit1=1 (EasyMesh mgmt_mode=1, disable CAPWAP AC), bit5=1 (dev_class=1 Router) */
			uint8_t tp_prod_st[4] = { 0x00, 0x00, 0x00, 0x22 };
			const char *mstr = ctx->model[0] ? ctx->model : "ZWRT-SR1010";
			build_tplink_ctrl_mesh_id(ctx, mid_buf);

			if (tlv_put(dtlvs, sizeof(dtlvs), &doff, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) &&
			    tlv_put(dtlvs, sizeof(dtlvs), &doff, TLV_MAC_ADDRESS, ctx->al_mac, 6) &&
			    tlv_put_tplink_sub(dtlvs, sizeof(dtlvs), &doff, 0x92U, &b_one, 1U) &&
			    tlv_put_tplink_sub(dtlvs, sizeof(dtlvs), &doff, 0x01U, mid_buf, 9U) &&
			    tlv_put(dtlvs, sizeof(dtlvs), &doff, TLV_MAP_SUPPORTED_SERVICE, sup_svc, 2) &&
			    tlv_put_tplink_sub(dtlvs, sizeof(dtlvs), &doff, 0x02U, ver6, 3U) &&
			    tlv_put_tplink_sub(dtlvs, sizeof(dtlvs), &doff, 0xA8U, &b_one, 1U) &&
			    tlv_put_tplink_sub(dtlvs, sizeof(dtlvs), &doff, 0xA7U, tp_prod_st, 4U) &&
			    tlv_put_tplink_sub(dtlvs, sizeof(dtlvs), &doff, 0x68U, ctx->al_mac, 6U))
				(void)send_cmdu_tlvs(ctx, rx_ifindex, I1905_MCAST_MAC,
						     CMDU_TOPOLOGY_DISCOVERY, alloc_mid(ctx),
						     false, dtlvs, doff);

			if (tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_SUPPORTED_ROLE, &role_reg, 1) &&
			    tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_SUPPORTED_FREQ_BAND, &req_band, 1) &&
			    tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_MAP_SUPPORTED_SERVICE, sup_svc, 2) &&
			    tlv_put_tplink_sub(rtlvs, sizeof(rtlvs), &roff, 0x92U, &b_one, 1U) &&
			    tlv_put_tplink_sub(rtlvs, sizeof(rtlvs), &roff, 0x93U, mstr, (uint16_t)(strlen(mstr) + 1U)) &&
			    tlv_put_tplink_sub(rtlvs, sizeof(rtlvs), &roff, 0x01U, mid_buf, 9U) &&
			    tlv_put_tplink_sub(rtlvs, sizeof(rtlvs), &roff, 0xA9U, &b_one, 1U) &&
			    tlv_put_tplink_sub(rtlvs, sizeof(rtlvs), &roff, 0xA8U, &b_one, 1U) &&
			    tlv_put_tplink_sub(rtlvs, sizeof(rtlvs), &roff, 0xA7U, tp_prod_st, 4U) &&
			    tlv_put_tplink_sub(rtlvs, sizeof(rtlvs), &roff, 0xAAU, tp_prod_st, 4U) &&
			    tlv_put_tplink_sub(rtlvs, sizeof(rtlvs), &roff, 0x02U, ver6, 3U) &&
			    tlv_put_tplink_sub(rtlvs, sizeof(rtlvs), &roff, 0x68U, ctx->al_mac, 6U))
				(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
						     CMDU_AP_AUTOCONFIG_RESPONSE, mid, false, rtlvs, roff);
			emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "0x0007_search",
					(req_band == 1) ? "band=5G -> TP-Link 0x0008 Resp" : "band=2.4G -> TP-Link 0x0008 Resp");
		} else {
			if (tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_SUPPORTED_ROLE, &role_reg, 1) &&
			    tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_SUPPORTED_FREQ_BAND, &req_band, 1) &&
			    tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_MAP_SUPPORTED_SERVICE, sup_svc, 2) &&
			    tlv_put_zte_dev_iden_ext_peer(ctx, peer, rtlvs, sizeof(rtlvs), &roff) &&
			    tlv_put_map_profile_peer(peer, rtlvs, sizeof(rtlvs), &roff))
				(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
						     CMDU_AP_AUTOCONFIG_RESPONSE, mid, false, rtlvs, roff);
			emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "0x0007_search",
					(req_band == 1) ? "band=5G -> 0x0008 Resp" : "band=2.4G -> 0x0008 Resp");
		}
	} else if (mtype == CMDU_AP_AUTOCONFIG_RESPONSE && !ctx->is_controller) {
		uint8_t band = 0;
		size_t p = 0;
		while (p + 3U <= tlvs_len) {
			uint8_t t = tlvs[p];
			uint16_t l = rd_be16(tlvs + p + 1U);
			if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
				break;
			if (t == TLV_SUPPORTED_FREQ_BAND && l == 1)
				band = tlvs[p + 3U];
			p += 3U + l;
		}
		slave_send_wsc_m1(ctx, rx_ifindex, src_mac, (band >= 1) ? 1U : 0U);
	} else if (mtype == CMDU_AP_AUTOCONFIG_RENEW && !ctx->is_controller && ctx->enabled) {
		uint8_t band = 0;
		size_t p = 0;
		ctx->slave_done_bands = 0;
		while (p + 3U <= tlvs_len) {
			uint8_t t = tlvs[p];
			uint16_t l = rd_be16(tlvs + p + 1U);
			if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
				break;
			if (t == TLV_SUPPORTED_FREQ_BAND && l == 1)
				band = tlvs[p + 3U];
			p += 3U + l;
		}
		(void)i1905_slave_send_autoconfig_search(ctx, (band >= 1) ? 1U : 0U, now_mono);
	} else if (mtype == CMDU_AP_AUTOCONFIG_WSC &&
		   ctx->proto_mode != PROTO_MODE_PASSIVE_ONLY) {
		const uint8_t *rx_ruid = NULL;
		unsigned int m2_idx = 0;
		bool slave_got_m2 = false;
		size_t p = 0;

		while (p + 3U <= tlvs_len) {
			uint8_t t = tlvs[p];
			uint16_t l = rd_be16(tlvs + p + 1U);
			if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
				break;
			const uint8_t *v = tlvs + p + 3U;
			if (t == TLV_MAP_AP_RADIO_BASIC_CAP && l >= 9) {
				rx_ruid = v;
				if (peer) {
					uint8_t opcls = v[8];
					peer_learn_radio(peer, v, (opcls >= 115) ? 1U : 0U, true);
				}
			}
			p += 3U + l;
		}

		p = 0;
		while (p + 3U <= tlvs_len) {
			uint8_t t = tlvs[p];
			uint16_t l = rd_be16(tlvs + p + 1U);
			if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
				break;
			const uint8_t *v = tlvs + p + 3U;
			if ((t == TLV_WSC || (t == 0x0FU && l >= 64)) && l >= 16) {
				if (ctx->is_controller && ctx->enabled) {
					handle_controller_wsc_tlv(ctx, rx_ifindex, rx_ifname,
								  src_mac, mid, rx_ruid, v, l, now_mono);
				} else if (!ctx->is_controller) {
					if (slave_handle_wsc_m2(ctx, src_mac, rx_ifname, v, l, m2_idx)) {
						slave_got_m2 = true;
						m2_idx++;
					}
				}
			}
			p += 3U + l;
		}

		if (slave_got_m2 && !ctx->is_controller) {
			uint8_t done_bit = (uint8_t)(1U << (ctx->slave_m1_band & 1U));
			uint8_t other_band = (ctx->slave_m1_band == 0) ? 1U : 0U;
			uint8_t other_bit = (uint8_t)(1U << other_band);

			ctx->slave_done_bands |= done_bit;
			ctx->slave_m1_active = false;
			zm_memzero_explicit(ctx->slave_priv, sizeof(ctx->slave_priv));

			if (!(ctx->slave_done_bands & other_bit))
				(void)i1905_slave_send_autoconfig_search(ctx, other_band, now_mono);
		}
	} else if (mtype == CMDU_CHANNEL_SEL_REQ && !ctx->is_controller && ctx->enabled) {
		int ch = -1, pwr = -1;
		uint8_t opcls = 0;
		size_t p = 0;
		while (p + 3U <= tlvs_len) {
			uint8_t t = tlvs[p];
			uint16_t l = rd_be16(tlvs + p + 1U);
			if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
				break;
			const uint8_t *v = tlvs + p + 3U;
			if (t == TLV_MAP_CHANNEL_PREFERENCE && l >= 11 && v[6] >= 1 && v[8] >= 1) {
				opcls = v[7];
				ch = v[9];
			} else if (t == TLV_MAP_TX_POWER_LIMIT && l >= 7) {
				pwr = v[6];
			}
			p += 3U + l;
		}
		uint8_t resp_tlv[16], rbody[7];
		size_t roff = 0;
		memcpy(rbody, ctx->al_mac, 6);
		rbody[6] = 0x00;
		if (tlv_put(resp_tlv, sizeof(resp_tlv), &roff, TLV_MAP_CHANNEL_SEL_RESP, rbody, 7))
			(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
					     CMDU_CHANNEL_SEL_RESP, mid, false, resp_tlv, roff);
		if (ctx->ev_cb && (ch >= 0 || pwr > 0)) {
			char jbuf[128];
			snprintf(jbuf, sizeof(jbuf),
				 "{\"band\":\"%s\",\"channel\":%d,\"txpower\":%d}",
				 (opcls >= 115) ? "5g" : "2g", ch, pwr);
			ctx->ev_cb(ctx->cb_priv, "slave_radio_cfg", src_mac, rx_ifname, jbuf);
		}
	} else if (mtype == CMDU_OPERATING_CHANNEL_REPORT) {
		struct i1905_peer *op_peer = peer ? peer :
			find_or_alloc_peer(ctx, peer_al, src_mac, rx_ifindex, rx_ifname, now_mono);
		if (op_peer) {
			size_t p = 0;
			while (p + 3U <= tlvs_len) {
				uint8_t t = tlvs[p];
				uint16_t l = rd_be16(tlvs + p + 1U);
				if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
					break;
				const uint8_t *v = tlvs + p + 3U;
				if (t == TLV_MAP_OPERATING_CHANNEL_RPT && l >= 10U) {
					const uint8_t *ruid = v;
					uint8_t nop = v[6];
					if (nop >= 1U && (size_t)(7U + nop * 2U + 1U) <= l) {
						uint8_t opcls = v[7];
						uint8_t ch = v[8];
						uint8_t txp = v[7U + nop * 2U];
						uint8_t rband = (opcls >= 131U) ? 2U : ((opcls >= 115U || ch > 14U) ? 1U : 0U);
						peer_learn_radio(op_peer, ruid, rband, true);
						for (uint8_t r = 0; r < op_peer->radio_count; r++) {
							if (memcmp(op_peer->radios[r].ruid, ruid, 6) == 0) {
								op_peer->radios[r].channel = ch;
								if (txp > 0U && txp <= 35U)
									op_peer->radios[r].txpower = txp;
								break;
							}
						}
					}
				}
				p += 3U + l;
			}
		}
		send_1905_ack(ctx, rx_ifindex, src_mac, mid);
	} else if (mtype == CMDU_AP_METRICS_RESPONSE ||
		   mtype == CMDU_ASSOC_STA_LINK_METRICS_RSP) {
		parse_sta_link_metrics_tlvs(peer, tlvs, tlvs_len);
		send_1905_ack(ctx, rx_ifindex, src_mac, mid);
	} else if (mtype == CMDU_LINK_METRIC_QUERY && ctx->enabled) {
		uint8_t qtype = 0x02U; /* 0=TX, 1=RX, 2=both */
		size_t p = 0;
		while (p + 3U <= tlvs_len) {
			uint8_t t = tlvs[p];
			uint16_t l = rd_be16(tlvs + p + 1U);
			if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
				break;
			if (t == TLV_LINK_METRIC_QUERY && l >= 2U) {
				const uint8_t *v = tlvs + p + 3U;
				if (v[0] == 0x01U && l >= 8U)
					qtype = v[7];
				else if (v[0] == 0x00U)
					qtype = v[1];
				break;
			}
			p += 3U + l;
		}
		const uint8_t *peer_al = peer ? peer->al_mac : src_mac;
		uint8_t rtlvs[256];
		size_t roff = 0;
		if (qtype == 0x00U || qtype == 0x02U) {
			uint8_t txm[41];
			memset(txm, 0, sizeof(txm));
			memcpy(txm + 0U, ctx->al_mac, 6);
			memcpy(txm + 6U, peer_al, 6);
			memcpy(txm + 12U, ctx->al_mac, 6);
			memcpy(txm + 18U, peer_al, 6);
			wr_be16(txm + 24U, 0x0001U); /* IEEE 802.3ab Gigabit Ethernet */
			txm[26] = 0x00U;             /* BridgeFlag = 0 */
			wr_be32(txm + 27U, 0U);      /* PacketErrors */
			wr_be32(txm + 31U, 1U);      /* TransmittedPackets */
			wr_be16(txm + 35U, 1000U);   /* MACThroughputCapacity (Mbps) */
			wr_be16(txm + 37U, 100U);    /* LinkAvailability (%) */
			wr_be16(txm + 39U, 1000U);   /* PHYRate (Mbps) */
			(void)tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_TX_LINK_METRIC, txm, sizeof(txm));
		}
		if (qtype == 0x01U || qtype == 0x02U) {
			uint8_t rxm[35];
			memset(rxm, 0, sizeof(rxm));
			memcpy(rxm + 0U, ctx->al_mac, 6);
			memcpy(rxm + 6U, peer_al, 6);
			memcpy(rxm + 12U, ctx->al_mac, 6);
			memcpy(rxm + 18U, peer_al, 6);
			wr_be16(rxm + 24U, 0x0001U); /* IEEE 802.3ab Gigabit Ethernet */
			wr_be32(rxm + 26U, 0U);      /* PacketErrors */
			wr_be32(rxm + 30U, 1U);      /* PacketsReceived */
			rxm[34] = 0xFFU;             /* RSSI N/A for wired Ethernet */
			(void)tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_RX_LINK_METRIC, rxm, sizeof(rxm));
		}
		if (peer && peer->is_tplink_ez && peer->tp_pw_ready) {
			if (tlv_put_tplink_common_tail(ctx, rtlvs, sizeof(rtlvs), &roff))
				(void)tp_send_encrypted_cmdu(ctx, rx_ifindex, src_mac,
							     CMDU_LINK_METRIC_RESPONSE, mid,
							     false, 0x00U, rtlvs, roff);
		} else {
			(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
					     CMDU_LINK_METRIC_RESPONSE, mid, false, rtlvs, roff);
		}
	} else if (mtype == CMDU_AP_CAP_QUERY && ctx->enabled) {
		uint8_t rtlvs[128];
		size_t roff = 0;
		uint8_t ap_cap = 0x00U;
		if (tlv_put(rtlvs, sizeof(rtlvs), &roff, TLV_MAP_AP_CAPABILITY, &ap_cap, 1U)) {
			if (peer && peer->is_tplink_ez && peer->tp_pw_ready) {
				if (tlv_put_tplink_common_tail(ctx, rtlvs, sizeof(rtlvs), &roff))
					(void)tp_send_encrypted_cmdu(ctx, rx_ifindex, src_mac,
								     CMDU_AP_CAP_REPORT, mid,
								     false, 0x00U, rtlvs, roff);
			} else {
				(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
						     CMDU_AP_CAP_REPORT, mid, false, rtlvs, roff);
			}
		}
	} else if (mtype == CMDU_MULTIAP_POLICY_CFG_REQ ||
		   mtype == CMDU_CLIENT_ASSOC_CTRL_REQ ||
		   mtype == CMDU_CLIENT_STEERING_REQ ||
		   mtype == CMDU_AP_CAP_REPORT ||
		   mtype == CMDU_CHAN_PREF_REPORT ||
		   mtype == CMDU_CLIENT_CAP_REPORT ||
		   mtype == CMDU_CLIENT_STEERING_BTM_REPORT ||
		   mtype == CMDU_STEERING_COMPLETED ||
		   mtype == CMDU_HIGHER_LAYER_DATA) {
		send_1905_ack(ctx, rx_ifindex, src_mac, mid);
	} else if (mtype == CMDU_VENDOR_SPECIFIC) {
		size_t p = 0;
		while (p + 3U <= tlvs_len) {
			uint8_t t = tlvs[p];
			uint16_t l = rd_be16(tlvs + p + 1U);
			if (t == TLV_END_OF_MESSAGE || p + 3U + l > tlvs_len)
				break;
			const uint8_t *v = tlvs + p + 3U;
			if (t == TLV_VENDOR_SPECIFIC && l >= 3U &&
			    memcmp(v, ZTE_1905_OUI, 3) != 0) {
				bool is_tp_tail = (l >= 4U && memcmp(v, TPLINK_1905_OUI, 3) == 0 &&
						   (v[3] == 0x01U || v[3] == 0xA8U || v[3] == 0x68U));
				if (!is_tp_tail) {
					char ddetail[96];
					if (l >= 4U && memcmp(v, TPLINK_1905_OUI, 3) == 0)
						snprintf(ddetail, sizeof(ddetail),
							 "CMDU 0x0004 TP-Link sub=0x%02x len=%u",
							 v[3], (unsigned int)l);
					else
						snprintf(ddetail, sizeof(ddetail),
							 "CMDU 0x0004 Vendor OUI=%02x:%02x:%02x len=%u",
							 v[0], v[1], v[2], (unsigned int)l);
					emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "0x0004_vs", ddetail);
				}
			}
			if (t == TLV_VENDOR_SPECIFIC && l >= 6U &&
			    memcmp(v, TPLINK_1905_OUI, 3) == 0) {
				uint8_t tp_sub = v[3];
				uint16_t tp_sl = rd_be16(v + 4U);
				if (6U + tp_sl <= l &&
				    (tp_sub == 0x53U || tp_sub == 0x55U || tp_sub == 0x57U ||
				     tp_sub == 0x60U || tp_sub == 0x62U || tp_sub == 0x6AU)) {
					tp_handle_vendor_sub(ctx, peer, rx_ifindex, rx_ifname,
							     src_mac, mid, tp_sub,
							     v + 6U, tp_sl, now_mono);
				}
			} else if (t == TLV_VENDOR_SPECIFIC && l >= 3 && memcmp(v, WFA_MAP_OUI, 3) == 0) {
				if (peer && strcmp(peer->vendor, "Generic-1905") == 0)
					snprintf(peer->vendor, sizeof(peer->vendor), "EasyMesh-WFA");
			} else if (t == TLV_VENDOR_SPECIFIC && l >= 6U &&
				   memcmp(v, ZTE_1905_OUI, 3) == 0 && v[3] == 0x01U &&
				   v[5] <= 0x02U &&
				   ctx->is_controller && ctx->enabled &&
				   ctx->proto_mode != PROTO_MODE_EASYMESH_STD) {
				uint8_t vpay[48], rtlv[64];
				size_t voff = 6U, roff = 0;
				uint8_t qband = v[4];
				uint8_t qtype = v[5];
				memcpy(vpay, v, 6U);

				if (qtype == 0x00U) {
					uint32_t bint = (ctx->beacon_int_ms >= 20U && ctx->beacon_int_ms <= 1000U)
							? ctx->beacon_int_ms : 100U;
					uint32_t max_hop = 4U;
					vpay[voff++] = 0x07U;
					wr_be16(vpay + voff, 4U); voff += 2U;
					wr_be32(vpay + voff, bint); voff += 4U;
					vpay[voff++] = 0x19U;
					wr_be16(vpay + voff, 4U); voff += 2U;
					wr_be32(vpay + voff, max_hop); voff += 4U;
				} else if (qtype == 0x01U) {
					uint8_t ssid_idx = 0U;
					size_t s = 6U;
					while (s + 3U <= l) {
						uint8_t st = v[s];
						uint16_t sl = rd_be16(v + s + 1U);
						if (s + 3U + sl > l) break;
						if (st == 0x0BU && sl >= 1U)
							ssid_idx = v[s + 3U];
						s += 3U + sl;
					}
					uint8_t bmask = (qband == 0U) ? 0x01U : ((qband == 1U) ? 0x02U : 0x04U);
					uint8_t band_fh_cnt = 0U;
					for (uint8_t bi = 0; bi < ctx->bss_count && bi < I1905_MAX_BSS_SLOTS; bi++) {
						if (ctx->bss[bi].enabled && !ctx->bss[bi].is_backhaul &&
						    (ctx->bss[bi].band_mask & bmask))
							band_fh_cnt++;
					}
					uint8_t ssid_en = (ssid_idx < band_fh_cnt) ? 1U : 0U;
					vpay[voff++] = 0x0BU;
					wr_be16(vpay + voff, 1U); voff += 2U;
					vpay[voff++] = ssid_idx;
					vpay[voff++] = 0x0CU;
					wr_be16(vpay + voff, 1U); voff += 2U;
					vpay[voff++] = ssid_en;
					vpay[voff++] = 0x11U;
					wr_be16(vpay + voff, 4U); voff += 2U;
					memset(vpay + voff, 0, 4U); voff += 4U;
				}
				if (tlv_put(rtlv, sizeof(rtlv), &roff, TLV_VENDOR_SPECIFIC,
					    vpay, (uint16_t)voff))
					(void)send_cmdu_tlvs(ctx, rx_ifindex, src_mac,
							     CMDU_VENDOR_SPECIFIC, mid,
							     false, rtlv, roff);
			} else if (t == TLV_VENDOR_SPECIFIC && l >= 9 &&
				   memcmp(v, ZTE_1905_OUI, 3) == 0 && v[3] == 0x02) {
				if (peer && !peer->is_zwrt)
					peer->is_zte_oem = true;
				size_t s = 6;
				while (s + 3U <= l) {
					uint8_t st = v[s];
					uint16_t sl = rd_be16(v + s + 1U);
					if (s + 3U + sl > l) break;
					const uint8_t *sv = v + s + 3U;
					if (st == 0x48U && sl >= 1 && peer) {
						peer->light_state = sv[sl - 1] ? 1 : 0;
					} else if (!ctx->is_controller && ctx->enabled &&
						   sl == 7 && memcmp(sv, ctx->al_mac, 6) == 0 &&
						   ctx->ev_cb) {
						if (st == 0x21U && sv[6])
							ctx->ev_cb(ctx->cb_priv, "slave_cmd", src_mac, rx_ifname, "{\"cmd\":\"reboot\"}");
						else if (st == 0x20U)
							ctx->ev_cb(ctx->cb_priv, "slave_cmd", src_mac, rx_ifname,
								   sv[6] ? "{\"cmd\":\"led_on\"}" : "{\"cmd\":\"led_off\"}");
					}
					s += 3U + sl;
				}
			}
			p += 3U + l;
		}
	}
}

void i1905_rx_packet(struct i1905_ctx *ctx, int rx_ifindex, const char *rx_ifname,
		     bool is_wired_rx, const uint8_t src_mac[6], const uint8_t dst_mac[6],
		     const uint8_t *pkt, size_t pkt_len, int64_t now_mono)
{
	if (!pkt || pkt_len < sizeof(struct i1905_cmdu_hdr) + 3U)
		return;
	if (memcmp(src_mac, ctx->al_mac, 6) == 0)
		return;

	const struct i1905_cmdu_hdr *hdr = (const struct i1905_cmdu_hdr *)pkt;
	if (hdr->message_version != 0x00)
		return;

	uint16_t mtype = rd_be16((const uint8_t *)&hdr->message_type_be);
	uint16_t mid = rd_be16((const uint8_t *)&hdr->message_id_be);
	uint8_t fid = hdr->fragment_id;
	bool is_last = (hdr->flags & 0x80U) != 0;

	const uint8_t *body = pkt + 8U;
	size_t body_cap = pkt_len - 8U;
	size_t valid_tlvs_len = 0;

	while (valid_tlvs_len + 3U <= body_cap) {
		uint8_t t = body[valid_tlvs_len];
		uint16_t l = rd_be16(body + valid_tlvs_len + 1U);
		if (t == TLV_END_OF_MESSAGE && l == 0U)
			break;
		if (valid_tlvs_len + 3U + l > body_cap)
			return;
		valid_tlvs_len += 3U + l;
	}

	if (fid == 0 && is_last) {
		uint8_t tp_dec[1400];
		size_t tp_dec_len = 0;
		bool tp_decrypted = false;
		if (ctx->tp_keys_ready &&
		    tp_try_decrypt_cmdu(ctx, dst_mac, src_mac, pkt, pkt_len,
					tp_dec, sizeof(tp_dec), &tp_dec_len)) {
			body = tp_dec;
			valid_tlvs_len = tp_dec_len;
			tp_decrypted = true;
			char dbuf[80];
			snprintf(dbuf, sizeof(dbuf), "Decrypted TP-Link CMDU 0x%04x len=%zu",
				 (unsigned)mtype, tp_dec_len);
			emit_diag_event(ctx, now_mono, src_mac, rx_ifname, "tp_dec_ok", dbuf);
		}
		uint16_t dmtype = compute_dedup_mtype(mtype, body, valid_tlvs_len);
		bool skip_dedup = (tp_decrypted ||
				   (mtype == CMDU_VENDOR_SPECIFIC && (dmtype >> 8) == 0x04U));
		if (!skip_dedup &&
		    cmdu_check_and_record_dedup(ctx, src_mac, dmtype, mid, now_mono))
			return;
		dispatch_complete_cmdu(ctx, rx_ifindex, rx_ifname, is_wired_rx, src_mac,
				       mtype, mid, body, valid_tlvs_len, now_mono);
		return;
	}

	/* Multi-fragment reassembly (D-026, R2-033) */
	struct i1905_frag_slot *slot = NULL;
	int free_i = -1, old_i = 0;
	int64_t old_ts = INT64_MAX;

	for (int i = 0; i < 8; i++) {
		if (ctx->frags[i].used && (now_mono - ctx->frags[i].ts_mono) > 5)
			ctx->frags[i].used = false;
		if (ctx->frags[i].used &&
		    ctx->frags[i].mid == mid &&
		    ctx->frags[i].mtype == mtype &&
		    memcmp(ctx->frags[i].src_mac, src_mac, 6) == 0) {
			slot = &ctx->frags[i];
			break;
		}
		if (!ctx->frags[i].used && free_i < 0)
			free_i = i;
		else if (ctx->frags[i].used && ctx->frags[i].ts_mono < old_ts) {
			old_ts = ctx->frags[i].ts_mono;
			old_i = i;
		}
	}

	if (fid == 0) {
		slot = &ctx->frags[(free_i >= 0) ? free_i : old_i];
		memset(slot, 0, sizeof(*slot));
		slot->used = true;
		slot->is_wired_rx = is_wired_rx;
		memcpy(slot->src_mac, src_mac, 6);
		slot->mid = mid;
		slot->mtype = mtype;
		slot->next_fid = 1;
		slot->rx_ifindex = rx_ifindex;
		slot->ts_mono = now_mono;
		if (valid_tlvs_len > sizeof(slot->buf)) {
			slot->used = false;
			return;
		}
		memcpy(slot->buf, body, valid_tlvs_len);
		slot->len = valid_tlvs_len;
	} else {
		if (!slot || fid != slot->next_fid ||
		    slot->len + valid_tlvs_len > sizeof(slot->buf)) {
			if (slot) slot->used = false;
			return;
		}
		memcpy(slot->buf + slot->len, body, valid_tlvs_len);
		slot->len += valid_tlvs_len;
		slot->next_fid++;
		slot->ts_mono = now_mono;
	}

	if (is_last && slot) {
		bool slot_wired = slot->is_wired_rx && is_wired_rx;
		uint16_t dmtype = compute_dedup_mtype(mtype, slot->buf, slot->len);
		slot->used = false;
		if (cmdu_check_and_record_dedup(ctx, src_mac, dmtype, mid, now_mono))
			return;
		dispatch_complete_cmdu(ctx, rx_ifindex, rx_ifname, slot_wired, src_mac,
				       mtype, mid, slot->buf, slot->len, now_mono);
	}
}

void i1905_periodic_tick(struct i1905_ctx *ctx, int64_t now_mono)
{
	wsc_prune_sessions(ctx, now_mono);

	/* 1. Active WPS Zero-Touch L2 Onboarding window (including blind-plug WAN port, R2-025) */
	if (now_mono < ctx->pair_until_mono) {
		if (ctx->is_controller && ctx->enabled) {
			(void)i1905_send_zwrt_ctrl_announce(ctx);
		} else if (ctx->is_unconfigured_agent) {
			(void)i1905_send_zwrt_onboard_req(ctx, NULL, ctx->default_ifindex, now_mono);
			if (ctx->wan_ifindex > 0 && ctx->wan_ifindex != ctx->default_ifindex)
				(void)i1905_send_zwrt_onboard_req(ctx, NULL, ctx->wan_ifindex, now_mono);
		}
	} else if (ctx->proto_mode == PROTO_MODE_ZWRT_HYBRID &&
		   ctx->enabled && ctx->is_controller &&
		   ctx->role_tier >= ZWRT_TIER_AUTO_STANDALONE &&
		   ctx->onboard_bundle_json[0] != '\0' &&
		   (now_mono - ctx->last_auto_ann_mono) >= 5) {
		ctx->last_auto_ann_mono = now_mono;
		(void)i1905_send_zwrt_ctrl_announce(ctx);
	}

	if (!ctx->enabled || ctx->proto_mode == PROTO_MODE_PASSIVE_ONLY)
		return;

	/* 1b. Periodic encrypted TP-Link bh_info_inform (sub=0x4C) every 3s & fresh-pair age-out self-heal */
	if (ctx->is_controller) {
		for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
			struct i1905_peer *p = &ctx->peers[i];
			if (!p->used || !p->is_tplink_ez || (now_mono - p->last_seen_mono) > 45)
				continue;
			if (p->tp_just_synced_new && p->tp_topo_synced &&
			    !p->tp_uplink_confirmed && !p->tp_ageout_done &&
			    p->tp_topo_sync_mono > 0 && (now_mono - p->tp_topo_sync_mono) >= 8) {
				p->tp_ageout_done = true;
				p->tp_ageout_until_mono = now_mono + 42;
				emit_diag_event(ctx, now_mono, p->al_mac, p->rx_ifname,
						"tp_ageout_start", "Pausing TP-Link 0x0000 for 42s to clear pre-is_bh topo entry");
			} else if (p->tp_ageout_until_mono > 0 && now_mono >= p->tp_ageout_until_mono) {
				p->tp_ageout_until_mono = 0;
				tp_send_cap_discovery(ctx, p->rx_ifindex);
				tp_send_bh_info_inform(ctx, p->rx_ifindex);
				emit_diag_event(ctx, now_mono, p->al_mac, p->rx_ifname,
						"tp_ageout_resume", "Resumed TP-Link 0x0000 + 0x4C after age-out");
			}
		}
	}
	if (ctx->is_controller && (now_mono - ctx->last_tp_bh_mono) >= 3 &&
	    !tp_ageout_active(ctx, now_mono)) {
		bool has_tp_peer = false;
		for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
			if (ctx->peers[i].used && ctx->peers[i].is_tplink_ez &&
			    (ctx->peers[i].tp_pw_ready || ctx->peers[i].is_enrolled) &&
			    (now_mono - ctx->peers[i].last_seen_mono) <= 45) {
				has_tp_peer = true;
				break;
			}
		}
		if (has_tp_peer) {
			ctx->last_tp_bh_mono = now_mono;
			tp_send_bh_info_inform(ctx, ctx->default_ifindex);
		}
	}

	/* 2. IEEE 1905.1 Topology Discovery & Metrics Polling (every ~10s) */
	if ((now_mono - ctx->last_disc_mono) >= 10) {
		uint8_t tlvs[320];
		size_t off = 0;

		ctx->last_disc_mono = now_mono;
		if (tlv_put(tlvs, sizeof(tlvs), &off, TLV_AL_MAC_ADDRESS, ctx->al_mac, 6) &&
		    tlv_put(tlvs, sizeof(tlvs), &off, TLV_MAC_ADDRESS, ctx->al_mac, 6) &&
		    tlv_put_zte_dev_iden_ext(ctx, tlvs, sizeof(tlvs), &off))
			(void)send_cmdu_tlvs(ctx, ctx->default_ifindex, I1905_MCAST_MAC,
					     CMDU_TOPOLOGY_DISCOVERY, alloc_mid(ctx),
					     false, tlvs, off);

		/* Also broadcast TP-Link EasyMesh (00:0A:EB) Topology Discovery so paired REs keep CAP alive */
		if (ctx->is_controller && !tp_discovery_paused(ctx, now_mono))
			tp_send_cap_discovery(ctx, ctx->default_ifindex);

		if (ctx->is_controller) {
			for (unsigned int i = 0; i < I1905_MAX_PEERS; i++) {
				struct i1905_peer *p = &ctx->peers[i];
				uint8_t qtlvs[320];
				size_t qoff = 0;

				if (!p->used || (now_mono - p->last_seen_mono) > 45)
					continue;
				if (p->is_tplink_ez) {
					uint8_t b_one = 0x01U;
					(void)tlv_put_tplink_sub(qtlvs, sizeof(qtlvs), &qoff, 0x92U, &b_one, 1U);
					(void)tlv_put_tplink_common_tail(ctx, qtlvs, sizeof(qtlvs), &qoff);
				} else {
					(void)tlv_put_map_profile_peer(p, qtlvs, sizeof(qtlvs), &qoff);
					(void)tlv_put_zte_dev_iden_ext_peer(ctx, p, qtlvs, sizeof(qtlvs), &qoff);
				}
				(void)send_cmdu_tlvs(ctx, p->rx_ifindex, p->src_mac,
						     CMDU_TOPOLOGY_QUERY, alloc_mid(ctx),
						     false, qtlvs, qoff);
				if (p->ipv4[0] == '\0' || p->model[0] == '\0' ||
				    !ip_str_in_ctrl_subnet(ctx, p->ipv4)) {
					if (p->is_tplink_ez && p->tp_pw_ready) {
						uint8_t htlvs[96];
						size_t hoff = 0;
						if (tlv_put_tplink_common_tail(ctx, htlvs, sizeof(htlvs), &hoff))
							(void)tp_send_encrypted_cmdu(ctx, p->rx_ifindex, p->src_mac,
										     CMDU_HIGHER_LAYER_QUERY, alloc_mid(ctx),
										     false, 0x00U, htlvs, hoff);
					} else {
						(void)send_cmdu_tlvs(ctx, p->rx_ifindex, p->src_mac,
								     CMDU_HIGHER_LAYER_QUERY, alloc_mid(ctx),
								     false, NULL, 0);
					}
				}

				/* Poll AP Metrics (0x800B -> 0x800C TLV 0x96 STA RCPI) when STAs are present */
				if (p->bssid_count > 0 && p->sta_count > 0) {
					uint8_t mtlvs[64], mq[40];
					size_t moff = 0;
					uint8_t nb = (p->bssid_count > 6U) ? 6U : p->bssid_count;
					mq[0] = nb;
					memcpy(mq + 1U, p->bssids, (size_t)nb * 6U);
					if (tlv_put(mtlvs, sizeof(mtlvs), &moff,
						    TLV_MAP_AP_METRIC_QUERY, mq, (uint16_t)(1U + nb * 6U)))
						(void)send_cmdu_tlvs(ctx, p->rx_ifindex, p->src_mac,
								     CMDU_AP_METRICS_QUERY, alloc_mid(ctx),
								     false, mtlvs, moff);
				}
			}
		}
	}
}
