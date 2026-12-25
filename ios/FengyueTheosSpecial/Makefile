TARGET := iphone:clang:9.3:6.0
TYPE := APPLICATION
ARCHS := armv7 arm64

include $(THEOS)/makefiles/common.mk

Fengyue_FILES := main.mm FYAppDelegate.mm FYNetwork.mm FYOfflineStore.mm FYViewControllers.mm FYReaderVC.mm FYTheme.mm FYBookCell.mm FYAIVC.mm
Fengyue_FRAMEWORKS := UIKit Foundation CoreGraphics QuartzCore AVFoundation CoreMedia

include $(THEOS_MAKE_PATH)/application.mk
