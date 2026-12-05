include $(TOPDIR)/rules.mk

PKG_NAME:=airoha-en7581-mt7916-npu-firmware
PKG_RELEASE:=5

PKG_LICENSE:=Proprietary
PKG_MAINTAINER:=GWRT (guards from Enceka/ponwrt wifi/offload-fixes)

include $(INCLUDE_DIR)/package.mk

define Package/airoha-en7581-mt7916-npu-firmware
  SECTION:=firmware
  CATEGORY:=Firmware
  TITLE:=Airoha EN7581 MT7916 NPU firmware (TDMA guarded)
  DEPENDS:=@TARGET_airoha_an7581
endef

define Package/airoha-en7581-mt7916-npu-firmware/description
  Vendor 98K EN7581 NPU RV32 firmware for MT7916 RX offload, with the three
  TDMA stability guards already applied at packaging time: RX length guard,
  dual-core pipeline ordering, and hardware-lock 10 TDMA enqueue
  serialization. tools/*.py regenerate the image from
  files/en7581_MT7916_npu_rv32.bin.orig.
endef

define Build/Compile
endef

define Package/airoha-en7581-mt7916-npu-firmware/install
	$(INSTALL_DIR) $(1)/lib/firmware/airoha
	$(INSTALL_DATA) ./files/en7581_MT7916_npu_rv32.bin $(1)/lib/firmware/airoha/
	$(INSTALL_DATA) ./files/en7581_MT7916_npu_data.bin $(1)/lib/firmware/airoha/
endef

$(eval $(call BuildPackage,airoha-en7581-mt7916-npu-firmware))
