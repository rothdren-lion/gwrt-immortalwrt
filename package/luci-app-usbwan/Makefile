# SPDX-License-Identifier: GPL-2.0-only
# luci-app-usbwan: add a USB tethering / USB NIC interface as an extra WAN.
include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-usbwan
PKG_VERSION:=1.0.0
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0-only
PKG_MAINTAINER:=GWRT

PKG_CONFIG_DEPENDS:= \
	CONFIG_PACKAGE_USBWAN_FORCE_IFNAME \
	CONFIG_PACKAGE_USBWAN_FORCE_FIREWALL \
	CONFIG_PACKAGE_USBWAN_FORCE_PACKAGE_MANAGER \
	CONFIG_PACKAGE_USBWAN_FORCE_LUCI \
	CONFIG_PACKAGE_USBWAN_FORCE_KERNEL

LUCI_TITLE:=LuCI USB Tethering as Extra WAN (RNDIS / iPhone / CDC / USB NIC)
LUCI_DEPENDS:=+luci-base +rpcd +jshn
LUCI_PKGARCH:=all

define Package/luci-app-usbwan/config
	if PACKAGE_luci-app-usbwan
	config PACKAGE_USBWAN_FORCE_IFNAME
		string "Forced USB WAN ifname (empty = auto detect, e.g. usb0)"
		default ""
		help
		  Runtime probe normally detects the USB net interface (prefers usb0
		  and scans known USB net drivers).  Set this to force a name in the
		  build; it is written to /usr/share/usbwan/compile-defaults.conf.

	config PACKAGE_USBWAN_FORCE_FIREWALL
		string "Forced firewall backend: auto / fw4 / fw3 / iptables / mixed"
		default ""
		help
		  Empty or auto uses runtime detection.  Use this only when a target's
		  fw4/fw3 detection is ambiguous; the status page reports the override.

	config PACKAGE_USBWAN_FORCE_PACKAGE_MANAGER
		string "Forced package manager: auto / apk / opkg"
		default ""
		help
		  Empty or auto uses runtime detection.  This affects the probe report
		  and diagnostics only; OpenWrt itself selects the package format.

	config PACKAGE_USBWAN_FORCE_LUCI
		string "Forced LuCI family: auto / ucode / lua / mixed"
		default ""
		help
		  Empty or auto uses runtime detection.  This affects the probe report
		  and UI compatibility warning only.

	config PACKAGE_USBWAN_FORCE_KERNEL
		string "Forced kernel family: auto / 6 / 7"
		default ""
		help
		  Empty or auto uses the running kernel major.  This affects the probe
		  USB module-layout branch only.
	endif
endef

define Package/luci-app-usbwan/conffiles
/etc/config/usbwan
endef

define Build/Prepare/luci-app-usbwan
	mkdir -p $(PKG_BUILD_DIR)/root/usr/share/usbwan
	printf '%s\n' \
		'force_ifname=$(if $(CONFIG_PACKAGE_USBWAN_FORCE_IFNAME),$(CONFIG_PACKAGE_USBWAN_FORCE_IFNAME))' \
		'force_firewall=$(if $(CONFIG_PACKAGE_USBWAN_FORCE_FIREWALL),$(CONFIG_PACKAGE_USBWAN_FORCE_FIREWALL))' \
		'force_package_manager=$(if $(CONFIG_PACKAGE_USBWAN_FORCE_PACKAGE_MANAGER),$(CONFIG_PACKAGE_USBWAN_FORCE_PACKAGE_MANAGER))' \
		'force_luci=$(if $(CONFIG_PACKAGE_USBWAN_FORCE_LUCI),$(CONFIG_PACKAGE_USBWAN_FORCE_LUCI))' \
		'force_kernel=$(if $(CONFIG_PACKAGE_USBWAN_FORCE_KERNEL),$(CONFIG_PACKAGE_USBWAN_FORCE_KERNEL))' \
		> $(PKG_BUILD_DIR)/root/usr/share/usbwan/compile-defaults.conf
	chmod 0644 $(PKG_BUILD_DIR)/root/usr/share/usbwan/compile-defaults.conf
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
