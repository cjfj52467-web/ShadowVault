TARGET := iphone:clang:latest:15.0
INSTALL_TARGET_PROCESSES = SpringBoard
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = ShadowVault

ShadowVault_FILES = Tweak.x SVShared.m
ShadowVault_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wno-unused-variable -Wall
ShadowVault_FRAMEWORKS = UIKit Foundation Security AudioToolbox

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += ShadowVaultPrefs
include $(THEOS_MAKE_PATH)/aggregate.mk
