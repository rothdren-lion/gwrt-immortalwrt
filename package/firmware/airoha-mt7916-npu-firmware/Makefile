include $(TOPDIR)/rules.mk

PKG_NAME:=airoha-mt7916-npu-firmware
PKG_RELEASE:=1

PKG_LICENSE:=Proprietary
PKG_MAINTAINER:=GWRT

include $(INCLUDE_DIR)/package.mk

define Package/airoha-mt7916-npu-firmware
  SECTION:=firmware
  CATEGORY:=Firmware
  TITLE:=Airoha EN7581 + MT7916 NPU firmware
  DEPENDS:=@TARGET_airoha_an7581
endef

define Build/Compile
endef

define Package/airoha-mt7916-npu-firmware/install
	$(INSTALL_DIR) $(1)/lib/firmware/airoha
	$(INSTALL_DATA) ./files/lib/firmware/airoha/en7581_MT7916_npu_rv32.bin $(1)/lib/firmware/airoha/
	$(INSTALL_DATA) ./files/lib/firmware/airoha/en7581_MT7916_npu_data.bin $(1)/lib/firmware/airoha/
endef

$(eval $(call BuildPackage,airoha-mt7916-npu-firmware))
