ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:16.0
THEOS_PACKAGE_SCHEME = rootless
PACKAGE_VERSION = 0.1.0

include $(THEOS)/makefiles/common.mk

SUBPROJECTS += app daemon camera overlay

include $(THEOS_MAKE_PATH)/aggregate.mk

before-package::
	chmod 0755 $(THEOS_STAGING_DIR)/DEBIAN/postinst
	chmod 0755 $(THEOS_STAGING_DIR)/DEBIAN/prerm
