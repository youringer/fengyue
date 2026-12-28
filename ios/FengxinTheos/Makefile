TARGET := iphone:clang:9.3:6.1.3
TYPE := APPLICATION
ARCHS := armv7

include $(THEOS)/makefiles/common.mk

Fengxin_FILES := main.mm FXAppDelegate.mm FXStore.mm FXNetwork.mm FXCache.mm FXImageUtil.mm FXMsgCell.mm \
                FXChatRoomVC.mm FXAppGroupVC.mm FXQqDmVC.mm FXGroupManageVC.mm FXQQFriendVC.mm \
                FXTopBarView.mm FXShellVC.mm FXOnboardVC.mm FXChatsVC.mm FXGroupVC.mm \
                FXContactsVC.mm FXAddFriendVC.mm FXChatVC.mm FXSettingsVC.mm \
                FYTheme.mm FYDialog.mm FYIconView.mm
Fengxin_FRAMEWORKS := UIKit Foundation CoreGraphics QuartzCore

include $(THEOS_MAKE_PATH)/application.mk
