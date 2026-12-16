# Copyright (C) 2026 OpenWrt.org
#
# This is free software, licensed under the Apache License, Version 2.0.

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-pon-wan
PKG_VERSION:=1.0.0
PKG_RELEASE:=2
PKG_LICENSE:=GPL-2.0-only

LUCI_TITLE:=LuCI PON WAN service (VLAN/LAN ID) for Airoha ONT
LUCI_DEPENDS:=+luci-base +luci-compat +uci
LUCI_PKGARCH:=all

define Build/Prepare/luci-app-pon-wan
	chmod 0755 $(PKG_BUILD_DIR)/root/etc/init.d/pon-wan \
		$(PKG_BUILD_DIR)/root/usr/libexec/pon-wan-apply
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
