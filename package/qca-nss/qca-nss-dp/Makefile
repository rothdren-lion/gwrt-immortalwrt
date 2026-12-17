include $(TOPDIR)/rules.mk

PKG_NAME:=qca-nss-dp
PKG_RELEASE:=1

PKG_SOURCE_URL:=https://git.codelinaro.org/clo/qsdk/oss/lklm/nss-dp.git
PKG_SOURCE_PROTO:=git
PKG_SOURCE_DATE:=2026-01-19
PKG_SOURCE_VERSION:=d8f802f08fd8ff31057ba58edb20bbe448e7b505
PKG_MIRROR_HASH:=e990afc68ac816c9e373fc05196360c5c3315f0e71ddb841b075142c45823c97

PKG_BUILD_PARALLEL:=1
PKG_FLAGS:=nonshared

PKG_CONFIG_DEPENDS:= \
	CONFIG_TARGET_SUBTARGET

include $(INCLUDE_DIR)/kernel.mk
include $(INCLUDE_DIR)/package.mk

QCA_SSDK_SYMVERS:=$(PKG_SYMVERS_DIR)/qca-ssdk.symvers

define KernelPackage/qca-nss-dp
  SECTION:=kernel
  CATEGORY:=Kernel modules
  SUBMENU:=Network Devices
  TITLE:=Qualcomm NSS dataplane ethernet driver
  DEPENDS:=@TARGET_qualcommax \
	+kmod-qca-ssdk
  FILES:=$(PKG_BUILD_DIR)/qca-nss-dp.ko
  AUTOLOAD:=$(call AutoLoad,31,qca-nss-dp,1)
endef

define KernelPackage/qca-nss-dp/description
  NSS dataplane ethernet driver for Qualcomm SoCs.
endef

define Build/InstallDev
	$(INSTALL_DIR) $(1)/usr/include/qca-nss-dp
	$(CP) $(PKG_BUILD_DIR)/exports/* $(1)/usr/include/qca-nss-dp/
endef

NSS_DP_SUBTARGET:=$(subst ",,$(CONFIG_TARGET_SUBTARGET))

# Data-plane HAL headers are SoC specific and every flavour ships a
# nss_dp_hal_info.h guarded by the very same __NSS_DP_HAL_INFO_H__ macro, so
# the search order decides which implementation is used. ipq50xx runs the
# Synopsys GMAC data plane and needs syn_gmac_dp/include, otherwise the empty
# edma_v1 wrapper wins and struct syn_dp_info stays undefined.
NSS_DP_INCLUDE_DIRS:= \
	$(PKG_BUILD_DIR)/include \
	$(PKG_BUILD_DIR)/exports \
	$(PKG_BUILD_DIR)/hal/include \
	$(PKG_BUILD_DIR)/hal/dp_ops/include

ifeq ($(NSS_DP_SUBTARGET),ipq50xx)
NSS_DP_INCLUDE_DIRS+= $(PKG_BUILD_DIR)/hal/dp_ops/syn_gmac_dp/include
endif

NSS_DP_INCLUDE_DIRS+= \
	$(PKG_BUILD_DIR)/hal/dp_ops/edma_dp/edma_v1/include \
	$(STAGING_DIR)/usr/include/qca-ssdk

NSS_DP_INCLUDES:=$(patsubst %,-I%,$(NSS_DP_INCLUDE_DIRS))

# The vendor data path adds -Wall -Werror itself. Newer kernels enable
# -Wmissing-prototypes and GCC 14 raises warnings the QSDK code never saw, so
# relax the same set the other qca-nss packages already suppress.
EXTRA_CFLAGS += \
	-I$(STAGING_DIR)/usr/include/qca-ssdk \
	-Wno-missing-prototypes \
	-Wno-missing-declarations \
	-Wno-unused-variable

NSS_DP_HAL_DIR:=$(PKG_BUILD_DIR)/hal

define Build/Configure
	$(CP) $(NSS_DP_HAL_DIR)/soc_ops/$(NSS_DP_SUBTARGET)/nss_$(NSS_DP_SUBTARGET).h \
		$(PKG_BUILD_DIR)/exports/nss_dp_arch.h
endef

define Build/Compile
	+$(KERNEL_MAKE) $(PKG_JOBS) \
		M="$(PKG_BUILD_DIR)" \
		KBUILD_EXTRA_SYMBOLS="$(QCA_SSDK_SYMVERS)" \
		NSS_DP_INCLUDE="$(NSS_DP_INCLUDES)" \
		EXTRA_CFLAGS="$(EXTRA_CFLAGS)" \
		SoC="$(NSS_DP_SUBTARGET)" \
		modules
endef

$(eval $(call KernelPackage,qca-nss-dp))
