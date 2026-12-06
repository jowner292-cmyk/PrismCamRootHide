ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:16.0
THEOS_PACKAGE_SCHEME = rootless
PACKAGE_VERSION = 1.0.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = VCamSystemWide
VCamSystemWide_FILES = Tweak.xm
VCamSystemWide_CFLAGS = -fobjc-arc -Wall -Wextra
VCamSystemWide_FRAMEWORKS = Foundation CoreMedia CoreVideo
VCamSystemWide_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk
