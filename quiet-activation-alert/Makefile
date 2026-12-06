ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:16.0
THEOS_PACKAGE_SCHEME = rootless
PACKAGE_VERSION = 1.0.1

include $(THEOS)/makefiles/common.mk

SUBPROJECTS += tweak

include $(THEOS_MAKE_PATH)/aggregate.mk
