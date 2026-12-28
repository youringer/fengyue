#import <UIKit/UIKit.h>

// 全手绘 Lucide 风格线框矢量图标（不依赖任何图片资源与系统控件）
typedef enum {
    FYIconBack = 0,
    FYIconClose,
    FYIconChevronRight,
    FYIconChevronDown,
    FYIconSearch,
    FYIconGrid,
    FYIconHeart,
    FYIconHeartFill,
    FYIconBookmark,
    FYIconShare,
    FYIconList,
    FYIconBookshelf,
    FYIconPlay,
    FYIconPause,
    FYIconSkipBack,
    FYIconSkipForward,
    FYIconSettings,
    FYIconClock,
    FYIconBarChart,
    FYIconHeadphones,
    FYIconSparkles,
    FYIconPlus,
    FYIconImage,
    FYIconSend,
    FYIconMenu,
    FYIconBrain,
    FYIconGlobe,
    FYIconDownload,
    FYIconTrash,
    FYIconAlert,
    FYIconBolt,
    FYIconUser,
    FYIconComment,
    FYIconInfo,
    FYIconAutoScroll
} FYIconKind;

@interface FYIconView : UIView
{
    FYIconKind _kind;
    UIColor *_tint;
}
- (id)initWithKind:(FYIconKind)kind tint:(UIColor *)tint;
- (void)setTint:(UIColor *)tint;
- (void)setKind:(FYIconKind)kind;
+ (FYIconView *)icon:(FYIconKind)kind tint:(UIColor *)tint frame:(CGRect)frame;
@end
