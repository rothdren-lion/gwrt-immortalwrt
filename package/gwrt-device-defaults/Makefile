#
# GWRT cross-platform defaults. New radios receive their settings directly
# from wifi-scripts; the remaining first-boot work preserves saved configuration.
#
include $(TOPDIR)/rules.mk

PKG_NAME:=gwrt-device-defaults
PKG_VERSION:=1.0
PKG_RELEASE:=12
PKG_LICENSE:=GPL-2.0

include $(INCLUDE_DIR)/package.mk

define Package/gwrt-device-defaults
  SECTION:=base
  CATEGORY:=Base system
  TITLE:=GWRT cross-platform first-boot defaults
  DEPENDS:=+jshn +gwrt-wifi-defaults +gwrt-emmc-storage +ucode-mod-struct \
	+kmod-usb-net \
	+kmod-usb-net-rndis \
	+kmod-usb-net-cdc-ether \
	+kmod-usb-net-cdc-eem \
	+kmod-usb-net-cdc-ncm \
	+kmod-usb-net-cdc-mbim \
	+kmod-usb-net-ipheth \
	+kmod-usb-net-rtl8152 \
	+kmod-usb-net-asix \
	+kmod-usb-net-asix-ax88179 \
	+kmod-usb-net-aqc111 \
	+kmod-usb-net-smsc95xx \
	+kmod-usb-net-dm9601-ether
  PKGARCH:=all
endef

define Package/gwrt-device-defaults/description
  Cross-platform GWRT wireless generation policy, first-boot defaults,
  eMMC data/swap preparation and LAN/WAN sanity checks.  Offline wifiroam
  provisioning is kept for non-Airoha targets; an7581 uses ZWRT EasyMesh.
endef

define Build/Compile
endef

define Package/gwrt-device-defaults/install
	$(INSTALL_DIR) $(1)/etc/uci-defaults $(1)/etc/init.d $(1)/usr/libexec
	$(INSTALL_BIN) ./files/91_gwrt-network-defaults $(1)/etc/uci-defaults/91_gwrt-network-defaults
	$(INSTALL_BIN) ./files/93_gwrt-lang $(1)/etc/uci-defaults/93_gwrt-lang
	$(INSTALL_BIN) ./files/94_gwrt-invalid-mac $(1)/etc/uci-defaults/94_gwrt-invalid-mac
	$(INSTALL_BIN) ./files/94_gwrt-360t7-factory-mac $(1)/etc/uci-defaults/94_gwrt-360t7-factory-mac
	$(INSTALL_BIN) ./files/94_gwrt-lan-ip $(1)/etc/uci-defaults/94_gwrt-lan-ip
	$(INSTALL_BIN) ./files/95_gwrt-wifi-compat $(1)/etc/uci-defaults/95_gwrt-wifi-compat
	$(INSTALL_BIN) ./files/95_gwrt-wifi-defaults $(1)/etc/uci-defaults/95_gwrt-wifi-defaults
	$(INSTALL_BIN) ./files/96_gwrt-lite-panels $(1)/etc/uci-defaults/96_gwrt-lite-panels
	$(INSTALL_BIN) ./files/98_gwrt-agent-defaults $(1)/etc/uci-defaults/98_gwrt-agent-defaults
	$(INSTALL_BIN) ./files/99_gwrt-data-part $(1)/etc/uci-defaults/99_gwrt-data-part
	$(INSTALL_BIN) ./files/99_gwrt-services-off $(1)/etc/uci-defaults/99_gwrt-services-off
	$(INSTALL_BIN) ./files/99_gwrt-led-defaults $(1)/etc/uci-defaults/99_gwrt-led-defaults
	$(INSTALL_BIN) ./files/gwrt-ssid-name $(1)/usr/libexec/gwrt-ssid-name
	$(INSTALL_BIN) ./files/gwrt-ss01-firstboot $(1)/usr/libexec/gwrt-ss01-firstboot
	$(INSTALL_BIN) ./files/gwrt-wifi-late $(1)/usr/libexec/gwrt-wifi-late
	$(INSTALL_BIN) ./files/gwrt-wifi-late.init $(1)/etc/init.d/gwrt-wifi-late
	$(INSTALL_BIN) ./files/gwrt-ipv6-nat66 $(1)/usr/libexec/gwrt-ipv6-nat66
	$(INSTALL_BIN) ./files/gwrt-ipv6-nat66.init $(1)/etc/init.d/gwrt-ipv6-nat66
	$(INSTALL_DIR) $(1)/etc/hotplug.d/iface $(1)/etc/nftables.d $(1)/etc/rc.d
	$(INSTALL_BIN) ./files/96_gwrt-ipv6-nat66 $(1)/etc/hotplug.d/iface/96_gwrt-ipv6-nat66
	$(INSTALL_DATA) ./files/20-gwrt-mss-clamp6.nft $(1)/etc/nftables.d/20-gwrt-mss-clamp6.nft
	$(LN) ../init.d/gwrt-wifi-late $(1)/etc/rc.d/S99gwrt-wifi-late
	$(LN) ../init.d/gwrt-ipv6-nat66 $(1)/etc/rc.d/S99gwrt-ipv6-nat66
# an7581 用 ZWRT EasyMesh（zte-meshd）取代旧 wifiroam 无线漫游，不装其离线 APK 与首启覆盖层。
	if [ "$(CONFIG_TARGET_airoha)" != "y" ]; then \
		$(INSTALL_DIR) $(1)/usr/share/gwrt/apk $(1)/usr/share/gwrt/wifiroam; \
		$(INSTALL_BIN) ./files/92_gwrt-wifiroam-fw $(1)/etc/uci-defaults/92_gwrt-wifiroam-fw; \
		$(INSTALL_BIN) ./files/96_gwrt-preset-apk $(1)/etc/uci-defaults/96_gwrt-preset-apk; \
		$(INSTALL_BIN) ./files/97_gwrt-wifiroam-defaults $(1)/etc/uci-defaults/97_gwrt-wifiroam-defaults; \
		$(INSTALL_DATA) ./files/apk/luci-app-wifiroam-*.apk ./files/apk/luci-i18n-wifiroam-*.apk ./files/apk/wifiroam-*.apk $(1)/usr/share/gwrt/apk/; \
		if [ -n "$(findstring aarch64,$(ARCH))" ]; then \
			$(INSTALL_DATA) ./files/apk/ucode-mod-socket*.apk $(1)/usr/share/gwrt/apk/; \
		fi; \
		$(INSTALL_BIN) ./files/gwrt-wifiroam-autopair $(1)/usr/libexec/gwrt-wifiroam-autopair; \
		$(INSTALL_BIN) ./files/gwrt-wifiroam-autopair.init $(1)/etc/init.d/gwrt-wifiroam-autopair; \
		$(INSTALL_DATA) ./files/wifiroam/*.js $(1)/usr/share/gwrt/wifiroam/; \
		$(INSTALL_DATA) ./files/wifiroam/*.uc ./files/wifiroam/wifiroam.css \
			./files/wifiroam/backhaul-acl.json $(1)/usr/share/gwrt/wifiroam/; \
		$(INSTALL_DATA) ./files/wifiroam/menu.json $(1)/usr/share/gwrt/wifiroam/menu.json; \
		$(INSTALL_DATA) ./files/wifiroam.default-config $(1)/usr/share/gwrt/wifiroam/default-config; \
	fi
endef

$(eval $(call BuildPackage,gwrt-device-defaults))
