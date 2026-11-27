# SPDX-License-Identifier: GPL-2.0-only
include $(TOPDIR)/rules.mk

PKG_NAME:=naoki66-ap-defaults
PKG_RELEASE:=2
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

define Package/naoki66-ap-defaults/install
	$(INSTALL_DIR) $(1)/usr/share/naoki66-firmware
	printf 'ap\n' > $(1)/usr/share/naoki66-firmware/variant
	$(INSTALL_DIR) $(1)/etc/uci-defaults $(1)/etc/sysctl.d
	$(INSTALL_BIN) ./files/99-naoki66-ap $(1)/etc/uci-defaults/
	$(INSTALL_DATA) ./files/90-naoki66-ap.conf $(1)/etc/sysctl.d/
endef

$(eval $(call BuildPackage,naoki66-ap-defaults))
