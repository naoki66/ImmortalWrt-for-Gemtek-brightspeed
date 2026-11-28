# SPDX-License-Identifier: GPL-2.0-only
include $(TOPDIR)/rules.mk

PKG_NAME:=naoki66-ap-defaults
PKG_RELEASE:=3
PKG_LICENSE:=GPL-2.0-only
PKGARCH:=all

include $(INCLUDE_DIR)/package.mk

define Package/naoki66-ap-defaults
  SECTION:=net
  CATEGORY:=Network
  TITLE:=XR1710G pure AP defaults and immutable OTA identity
  DEPENDS:=@TARGET_airoha_an7581_DEVICE_gemtek_xr1710g +bridger +odhcp6c
endef

define Build/Compile
endef

# Only the AP edition may install these files. Keep an empty install when this
# package is not selected so a router build on the same device can never ship
# the AP uci-defaults, even if the package is built by mistake.
ifeq ($(CONFIG_PACKAGE_naoki66-ap-defaults),y)
define Package/naoki66-ap-defaults/install
	$(INSTALL_DIR) $(1)/usr/share/naoki66-firmware
	printf 'ap\n' > $(1)/usr/share/naoki66-firmware/variant
	$(INSTALL_DIR) $(1)/etc/uci-defaults $(1)/etc/sysctl.d
	$(INSTALL_BIN) ./files/99-naoki66-ap $(1)/etc/uci-defaults/
	$(INSTALL_DATA) ./files/90-naoki66-ap.conf $(1)/etc/sysctl.d/
endef
else
define Package/naoki66-ap-defaults/install
endef
endif

$(eval $(call BuildPackage,naoki66-ap-defaults))
