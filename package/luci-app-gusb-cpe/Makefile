# SPDX-License-Identifier: GPL-2.0-only
# G-CPE USB tethering status page + agent for GWRT (extracted from 192.168.3.3).
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-gusb-cpe
PKG_VERSION:=1.0
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0-only
PKG_MAINTAINER:=GWRT

LUCI_TITLE:=G-CPE USB tethering WAN and phone status
LUCI_DEPENDS:=+luci-base +rpcd
LUCI_PKGARCH:=all

define Package/luci-app-gusb-cpe/conffiles
/etc/config/gusb-cpe
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
