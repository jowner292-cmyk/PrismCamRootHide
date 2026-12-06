ARCHS = arm64 arm64e
TARGET = iphone:clang:latest:16.0
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = PrismCamProbe

PrismCamProbe_FILES = Tweak.xm
PrismCamProbe_CFLAGS = -fobjc-arc
PrismCamProbe_FRAMEWORKS = Foundation CoreMedia CoreVideo
PrismCamProbe_LIBRARIES = substrate

include $(THEOS_MAKE_PATH)/tweak.mk
