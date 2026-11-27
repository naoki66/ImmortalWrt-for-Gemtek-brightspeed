include $(TOPDIR)/rules.mk

ARCH:=arm
BOARD:=airoha
BOARDNAME:=Airoha ARM
SUBTARGETS:=en7523 an7581 an7583
FEATURES:=dt dt-overlay squashfs nand ramdisk gpio

KERNEL_PATCHVER:=6.18

include $(INCLUDE_DIR)/target.mk

# XR1710G has no optical PON frontend. Keep the shared PON-board defaults
# while excluding legacy FE/QDMA and multicast compatibility from its kernel.
ifneq ($(filter y,$(CONFIG_TARGET_airoha_an7581_DEVICE_gemtek_xr1710g) $(CONFIG_TARGET_airoha_an7581_DEVICE_gemtek_xr1710g-ubi) $(CONFIG_TARGET_DEVICE_airoha_an7581_DEVICE_gemtek_xr1710g) $(CONFIG_TARGET_DEVICE_airoha_an7581_DEVICE_gemtek_xr1710g-ubi)),)
  LINUX_KCONFIG_LIST += $(PLATFORM_DIR)/an7581/config-xr1710g
  KERNEL_CONFIG_DEPENDS += $(PLATFORM_DIR)/an7581/config-xr1710g
endif

DEFAULT_PACKAGES += \
	kmod-leds-gpio kmod-gpio-button-hotplug

$(eval $(call BuildTarget))
