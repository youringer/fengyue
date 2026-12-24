TARGET := iphone:clang:9.3:6.0
TYPE := APPLICATION
ARCHS := armv7 arm64

include $(THEOS)/makefiles/common.mk

ChatBox_FILES := main.mm CBAppDelegate.mm CBTheme.mm CBNetwork.mm CBChatVC.mm
ChatBox_FRAMEWORKS := UIKit Foundation CoreGraphics QuartzCore

include $(THEOS_MAKE_PATH)/application.mk
