TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = ShadowVaultPrefs

ShadowVaultPrefs_FILES = SVRootListController.m SVAppPickerController.m ../SVShared.m
ShadowVaultPrefs_FRAMEWORKS = UIKit Foundation Security
ShadowVaultPrefs_PRIVATE_FRAMEWORKS = Preferences
ShadowVaultPrefs_INSTALL_PATH = /Library/PreferenceBundles
ShadowVaultPrefs_CFLAGS = -fobjc-arc -Wno-deprecated-declarations -Wall -I..

include $(THEOS_MAKE_PATH)/bundle.mk
