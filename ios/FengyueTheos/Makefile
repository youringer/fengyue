TARGET := Fengyue
TYPE := APPLICATION
SDKVERSION := 9.3
ARCHS := armv7 arm64
SYSROOT := $(THEOS)/sdks/iPhoneOS9.3.sdk

include $(THEOS)/makefiles/common.mk

Fengyue_FILES := main.mm FYAppDelegate.mm FYNetwork.mm FYOfflineStore.mm FYViewControllers.mm FYReaderVC.mm
Fengyue_FRAMEWORKS := UIKit Foundation CoreGraphics

include $(THEOS_MAKE_PATH)/application.mk
