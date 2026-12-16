include $(TOPDIR)/rules.mk

PKG_NAME:=gwrt-agent
PKG_VERSION:=1712
PKG_RELEASE:=14
PKG_MAINTAINER:=GWRT
PKG_LICENSE:=Apache-2.0
# shell 部分跨架构通用；预编译 aarch64(musl) 二进制仅随 aarch64 目标安装。
# 其它架构（MT7621 等 mipsel）：不装 .bin，shim 自动退回最小遥测载荷
# （payload() 已有 [ -x $ORIG ] 降级保护）。
PKGARCH:=all

include $(INCLUDE_DIR)/package.mk

define Package/gwrt-agent
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=GWRT device agent (prebuilt aarch64 binary + scripts)
  DEPENDS:=+jsonfilter +libgcc +curl +ucode +ucode-mod-fs +openssl-util
endef

define Package/gwrt-agent/description
 GWRT agent: telemetry and Mesh control daemon. Prefers IPv6
 direct API connections with bounded fallback and recovery over the tunnel.
 JSON is serialized with ucode; the original aarch64 binary is retained
 for telemetry collection, local CGI commands and gwrt-pair-v2 binding.
endef

define Package/gwrt-agent/conffiles
/etc/config/gwrt-agent
endef

# 预编译产物：不编译，直接安装 files/ 下的原样内容
define Build/Compile
endef

define Package/gwrt-agent/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] || {
	chmod 755 /usr/sbin/gwrt-agent /usr/libexec/rpcd/gwrt-agent 2>/dev/null || true
	[ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd reload >/dev/null 2>&1 || true
	rm -f /tmp/luci-indexcache* 2>/dev/null || true
	rm -rf /tmp/luci-modulecache/* 2>/dev/null || true
}
exit 0
endef

define Package/gwrt-agent/install
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_DATA) ./files/etc/config/gwrt-agent $(1)/etc/config/gwrt-agent
	$(INSTALL_DIR) $(1)/etc/gwrt-agent
	$(INSTALL_DATA) ./files/etc/gwrt-agent/gwrt-agent.pub $(1)/etc/gwrt-agent/gwrt-agent.pub
	$(INSTALL_DATA) ./files/etc/gwrt-agent/build.pem $(1)/etc/gwrt-agent/build.pem
	$(INSTALL_BIN) ./files/usr/sbin/gwrt-agent-update $(1)/usr/sbin/gwrt-agent-update
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/etc/init.d/gwrt-agent $(1)/etc/init.d/gwrt-agent
	$(INSTALL_BIN) ./files/etc/init.d/gwrt-mesh-window $(1)/etc/init.d/gwrt-mesh-window
	$(INSTALL_BIN) ./files/etc/init.d/gwrt-ipv6-auto $(1)/etc/init.d/gwrt-ipv6-auto
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/etc/uci-defaults/90_gwrt-agent-ipv6 $(1)/etc/uci-defaults/90_gwrt-agent-ipv6
	$(INSTALL_DIR) $(1)/usr/sbin
	$(INSTALL_BIN) ./files/usr/sbin/gwrt-agent $(1)/usr/sbin/gwrt-agent
ifneq ($(findstring aarch64,$(ARCH)),)
	$(INSTALL_BIN) ./files/usr/sbin/gwrt-agent.bin $(1)/usr/sbin/gwrt-agent.bin
endif
	$(INSTALL_BIN) ./files/usr/sbin/gwrt-ipv6-auto.sh $(1)/usr/sbin/gwrt-ipv6-auto.sh
	$(INSTALL_BIN) ./files/usr/sbin/gwrt-mesh-window $(1)/usr/sbin/gwrt-mesh-window
	$(INSTALL_DIR) $(1)/usr/share/gwrt-agent
	$(INSTALL_DATA) ./files/usr/share/gwrt-agent/json.uc $(1)/usr/share/gwrt-agent/json.uc
	$(INSTALL_DIR) $(1)/usr/libexec/rpcd
	$(INSTALL_BIN) ./files/usr/libexec/rpcd/gwrt-agent $(1)/usr/libexec/rpcd/gwrt-agent
	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) ./files/usr/share/rpcd/acl.d/gwrt-agent.json $(1)/usr/share/rpcd/acl.d/gwrt-agent.json
	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d
	$(INSTALL_DATA) ./files/usr/share/luci/menu.d/gwrt-agent.json $(1)/usr/share/luci/menu.d/gwrt-agent.json
	$(INSTALL_DIR) $(1)/www/cgi-bin
	$(INSTALL_BIN) ./files/www/cgi-bin/gwrt-agent $(1)/www/cgi-bin/gwrt-agent
	$(INSTALL_BIN) ./files/www/cgi-bin/mesh_status.sh $(1)/www/cgi-bin/mesh_status.sh
	$(INSTALL_DIR) $(1)/www/luci-static/resources/view/system
	$(INSTALL_DATA) ./files/www/luci-static/resources/view/system/gwrt-agent.js $(1)/www/luci-static/resources/view/system/gwrt-agent.js
	$(INSTALL_DIR) $(1)/www
	$(INSTALL_DATA) ./files/www/mesh.html $(1)/www/mesh.html
endef

$(eval $(call BuildPackage,gwrt-agent))
