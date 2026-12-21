include $(TOPDIR)/rules.mk

LUCI_TITLE:=GWRT GitHub Hosts weekly sync
LUCI_DEPENDS:=+luci-base +rpcd +uclient-fetch +ca-bundle
LUCI_PKGARCH:=all

PKG_NAME:=luci-app-gwrt-hosts
PKG_VERSION:=1.0
PKG_RELEASE:=1
PKG_LICENSE:=MIT
PKG_MAINTAINER:=GWRT

define Package/luci-app-gwrt-hosts/conffiles
/etc/config/gwrt_hosts
endef

define Package/luci-app-gwrt-hosts/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	chmod 755 /etc/init.d/gwrt-hosts /usr/libexec/gwrt-hosts /usr/libexec/rpcd/luci.gwrt_hosts /etc/hotplug.d/iface/95-gwrt-hosts 2>/dev/null || true
	[ -x /etc/init.d/gwrt-hosts ] && /etc/init.d/gwrt-hosts enable >/dev/null 2>&1 || true
	[ -x /etc/init.d/gwrt-hosts ] && /etc/init.d/gwrt-hosts start >/dev/null 2>&1 || true
	rm -f /tmp/luci-indexcache.* 2>/dev/null || true
	rm -rf /tmp/luci-modulecache/ 2>/dev/null || true
	[ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd reload >/dev/null 2>&1 || true
}
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
