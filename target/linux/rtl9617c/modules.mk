# SPDX-License-Identifier: GPL-2.0-only
#
# RTL9617C (Taurus) platform drivers are built-in (=y) via kernel Kconfig
# following crysister/rtl9617c-immortalwrt. No separate kmod packages needed.
# Wireless uses in-tree rtw89 (=y), replacing the old out-of-tree rtl_ax_ap.

define KernelPackage/tyfza1-usb-led
  SUBMENU:=LED modules
  TITLE:=TYFZA1 USB presence and activity LED
  DEPENDS:=@TARGET_rtl9617c +kmod-usb-core
  KCONFIG:=CONFIG_LEDS_TRIGGER_TYFZA1_USB
  FILES:=$(LINUX_DIR)/drivers/leds/ledtrig-tyfza1-usb.ko
  AUTOLOAD:=$(call AutoLoad,60,ledtrig-tyfza1-usb)
endef

$(eval $(call KernelPackage,tyfza1-usb-led))
