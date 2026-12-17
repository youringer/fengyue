TARGET := iphone:clang:9.3:6.0
TYPE := APPLICATION
ARCHS := armv7 arm64

include $(THEOS)/makefiles/common.mk

QQClient_FILES := main.mm AppDelegate.mm QQLoginVC.mm QQNetwork.mm QQContactVC.mm QQChatVC.mm QQMessage.mm
QQClient_FRAMEWORKS := UIKit Foundation CoreGraphics CFNetwork Security

include $(THEOS_MAKE_PATH)/application.mk
