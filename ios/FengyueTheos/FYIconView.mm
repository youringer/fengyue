#import "FYIconView.h"
#include <math.h>

@implementation FYIconView

- (id)initWithKind:(FYIconKind)kind tint:(UIColor *)tint
{
    self = [super initWithFrame:CGRectMake(0, 0, 24, 24)];
    if (self) {
        _kind = kind;
        _tint = [tint retain];
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;   // 不拦截所在按钮的整块热区
        self.opaque = NO;
    }
    return self;
}

- (void)setTint:(UIColor *)tint
{
    if (tint != _tint) {
        [_tint release];
        _tint = [tint retain];
        [self setNeedsDisplay];
    }
}

- (void)setKind:(FYIconKind)kind
{
    if (kind != _kind) {
        _kind = kind;
        [self setNeedsDisplay];
    }
}

+ (FYIconView *)icon:(FYIconKind)kind tint:(UIColor *)tint frame:(CGRect)frame
{
    FYIconView *v = [[[FYIconView alloc] initWithKind:kind tint:tint] autorelease];
    v.frame = frame;
    return v;
}

- (void)drawRect:(CGRect)r
{
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextScaleCTM(c, r.size.width / 24.0, r.size.height / 24.0);
    CGContextSetLineWidth(c, 1.8);
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineJoin(c, kCGLineJoinRound);
    CGContextSetStrokeColorWithColor(c, [_tint CGColor]);
    CGContextSetFillColorWithColor(c, [_tint CGColor]);

    switch (_kind) {
        case FYIconBack:
            CGContextMoveToPoint(c, 15, 5); CGContextAddLineToPoint(c, 8, 12); CGContextAddLineToPoint(c, 15, 19);
            CGContextStrokePath(c);
            break;
        case FYIconClose:
            CGContextMoveToPoint(c, 6, 6); CGContextAddLineToPoint(c, 18, 18);
            CGContextMoveToPoint(c, 18, 6); CGContextAddLineToPoint(c, 6, 18);
            CGContextStrokePath(c);
            break;
        case FYIconChevronRight:
            CGContextMoveToPoint(c, 9, 5); CGContextAddLineToPoint(c, 16, 12); CGContextAddLineToPoint(c, 9, 19);
            CGContextStrokePath(c);
            break;
        case FYIconChevronDown:
            CGContextMoveToPoint(c, 5, 9); CGContextAddLineToPoint(c, 12, 16); CGContextAddLineToPoint(c, 19, 9);
            CGContextStrokePath(c);
            break;
        case FYIconSearch:
            CGContextStrokeEllipseInRect(c, CGRectMake(3.5, 3.5, 12, 12));
            CGContextMoveToPoint(c, 12.5, 12.5); CGContextAddLineToPoint(c, 20, 20);
            CGContextStrokePath(c);
            break;
        case FYIconGrid:
            CGContextStrokeRect(c, CGRectMake(3, 3, 7, 7));
            CGContextStrokeRect(c, CGRectMake(14, 3, 7, 7));
            CGContextStrokeRect(c, CGRectMake(3, 14, 7, 7));
            CGContextStrokeRect(c, CGRectMake(14, 14, 7, 7));
            break;
        case FYIconHeart:
        case FYIconHeartFill: {
            CGContextMoveToPoint(c, 12, 20.5);
            CGContextAddCurveToPoint(c, 4, 15.5, 2.5, 10.5, 5.2, 7.2);
            CGContextAddCurveToPoint(c, 7.2, 4.8, 10.4, 5.2, 12, 7.8);
            CGContextAddCurveToPoint(c, 13.6, 5.2, 16.8, 4.8, 18.8, 7.2);
            CGContextAddCurveToPoint(c, 21.5, 10.5, 20, 15.5, 12, 20.5);
            CGContextClosePath(c);
            if (_kind == FYIconHeartFill) CGContextFillPath(c);
            else CGContextStrokePath(c);
            break;
        }
        case FYIconBookmark:
            CGContextMoveToPoint(c, 6, 3.5); CGContextAddLineToPoint(c, 18, 3.5);
            CGContextAddLineToPoint(c, 18, 20.5); CGContextAddLineToPoint(c, 12, 16);
            CGContextAddLineToPoint(c, 6, 20.5); CGContextClosePath(c);
            CGContextStrokePath(c);
            break;
        case FYIconShare:
            CGContextStrokeEllipseInRect(c, CGRectMake(15, 2.5, 5, 5));
            CGContextStrokeEllipseInRect(c, CGRectMake(2.5, 9.5, 5, 5));
            CGContextStrokeEllipseInRect(c, CGRectMake(15, 16.5, 5, 5));
            CGContextMoveToPoint(c, 7.2, 11.8); CGContextAddLineToPoint(c, 15, 6.5);
            CGContextMoveToPoint(c, 7.2, 12.2); CGContextAddLineToPoint(c, 15, 17.5);
            CGContextStrokePath(c);
            break;
        case FYIconList:
            CGContextMoveToPoint(c, 8, 6); CGContextAddLineToPoint(c, 20, 6);
            CGContextMoveToPoint(c, 8, 12); CGContextAddLineToPoint(c, 20, 12);
            CGContextMoveToPoint(c, 8, 18); CGContextAddLineToPoint(c, 20, 18);
            CGContextStrokePath(c);
            CGContextFillRect(c, CGRectMake(3.5, 4.8, 2.4, 2.4));
            CGContextFillRect(c, CGRectMake(3.5, 10.8, 2.4, 2.4));
            CGContextFillRect(c, CGRectMake(3.5, 16.8, 2.4, 2.4));
            break;
        case FYIconBookshelf:
            CGContextMoveToPoint(c, 12, 6);
            CGContextAddCurveToPoint(c, 9.5, 4, 5.5, 3.8, 3, 5);
            CGContextAddLineToPoint(c, 3, 19);
            CGContextAddCurveToPoint(c, 5.5, 17.8, 9.5, 18, 12, 20);
            CGContextAddCurveToPoint(c, 14.5, 18, 18.5, 17.8, 21, 19);
            CGContextAddLineToPoint(c, 21, 5);
            CGContextAddCurveToPoint(c, 18.5, 3.8, 14.5, 4, 12, 6);
            CGContextStrokePath(c);
            CGContextMoveToPoint(c, 12, 6); CGContextAddLineToPoint(c, 12, 20);
            CGContextStrokePath(c);
            break;
        case FYIconPlay:
            CGContextMoveToPoint(c, 8, 5); CGContextAddLineToPoint(c, 19, 12);
            CGContextAddLineToPoint(c, 8, 19); CGContextClosePath(c);
            CGContextFillPath(c);
            break;
        case FYIconPause:
            CGContextFillRect(c, CGRectMake(7, 5, 3.5, 14));
            CGContextFillRect(c, CGRectMake(13.5, 5, 3.5, 14));
            break;
        case FYIconSkipBack:
            CGContextMoveToPoint(c, 19, 5); CGContextAddLineToPoint(c, 9, 12);
            CGContextAddLineToPoint(c, 19, 19); CGContextClosePath(c);
            CGContextFillPath(c);
            CGContextMoveToPoint(c, 5, 5); CGContextAddLineToPoint(c, 5, 19);
            CGContextStrokePath(c);
            break;
        case FYIconSkipForward:
            CGContextMoveToPoint(c, 5, 5); CGContextAddLineToPoint(c, 15, 12);
            CGContextAddLineToPoint(c, 5, 19); CGContextClosePath(c);
            CGContextFillPath(c);
            CGContextMoveToPoint(c, 19, 5); CGContextAddLineToPoint(c, 19, 19);
            CGContextStrokePath(c);
            break;
        case FYIconSettings:
            CGContextMoveToPoint(c, 3, 7); CGContextAddLineToPoint(c, 21, 7);
            CGContextMoveToPoint(c, 3, 12); CGContextAddLineToPoint(c, 21, 12);
            CGContextMoveToPoint(c, 3, 17); CGContextAddLineToPoint(c, 21, 17);
            CGContextStrokePath(c);
            CGContextStrokeEllipseInRect(c, CGRectMake(8, 4, 6, 6));
            CGContextFillEllipseInRect(c, CGRectMake(14, 9, 6, 6));
            CGContextStrokeEllipseInRect(c, CGRectMake(6, 14, 6, 6));
            break;
        case FYIconClock:
            CGContextStrokeEllipseInRect(c, CGRectMake(3, 3, 18, 18));
            CGContextMoveToPoint(c, 12, 7); CGContextAddLineToPoint(c, 12, 12);
            CGContextAddLineToPoint(c, 16, 14);
            CGContextStrokePath(c);
            break;
        case FYIconBarChart:
            CGContextMoveToPoint(c, 3, 21); CGContextAddLineToPoint(c, 21, 21);
            CGContextStrokePath(c);
            CGContextStrokeRect(c, CGRectMake(5, 12, 3.5, 9));
            CGContextStrokeRect(c, CGRectMake(10.5, 7, 3.5, 14));
            CGContextStrokeRect(c, CGRectMake(16, 4, 3.5, 17));
            break;
        case FYIconHeadphones:
            CGContextAddArc(c, 12, 12, 8, M_PI, 0, 0); CGContextStrokePath(c);
            CGContextStrokeRect(c, CGRectMake(2.5, 12, 3.5, 7));
            CGContextStrokeRect(c, CGRectMake(18, 12, 3.5, 7));
            break;
        case FYIconSparkles: {
            CGContextMoveToPoint(c, 10, 2); CGContextAddLineToPoint(c, 11.8, 8.2);
            CGContextAddLineToPoint(c, 18, 10); CGContextAddLineToPoint(c, 11.8, 11.8);
            CGContextAddLineToPoint(c, 10, 18); CGContextAddLineToPoint(c, 8.2, 11.8);
            CGContextAddLineToPoint(c, 2, 10); CGContextAddLineToPoint(c, 8.2, 8.2);
            CGContextClosePath(c); CGContextStrokePath(c);
            CGContextMoveToPoint(c, 18.5, 15); CGContextAddLineToPoint(c, 19.2, 17.3);
            CGContextAddLineToPoint(c, 21.5, 18); CGContextAddLineToPoint(c, 19.2, 18.7);
            CGContextAddLineToPoint(c, 18.5, 21); CGContextAddLineToPoint(c, 17.8, 18.7);
            CGContextAddLineToPoint(c, 15.5, 18); CGContextAddLineToPoint(c, 17.8, 17.3);
            CGContextClosePath(c); CGContextStrokePath(c);
            break;
        }
        case FYIconPlus:
            CGContextMoveToPoint(c, 12, 5); CGContextAddLineToPoint(c, 12, 19);
            CGContextMoveToPoint(c, 5, 12); CGContextAddLineToPoint(c, 19, 12);
            CGContextStrokePath(c);
            break;
        case FYIconImage:
            CGContextStrokeRect(c, CGRectMake(3, 4, 18, 16));
            CGContextStrokeEllipseInRect(c, CGRectMake(7.5, 8, 2.5, 2.5));
            CGContextMoveToPoint(c, 4, 18); CGContextAddLineToPoint(c, 9.5, 12.5);
            CGContextAddLineToPoint(c, 13, 16); CGContextAddLineToPoint(c, 16, 13);
            CGContextAddLineToPoint(c, 20, 17);
            CGContextStrokePath(c);
            break;
        case FYIconSend:
            CGContextMoveToPoint(c, 21, 3); CGContextAddLineToPoint(c, 3, 10);
            CGContextAddLineToPoint(c, 10, 13); CGContextAddLineToPoint(c, 13, 20);
            CGContextAddLineToPoint(c, 21, 3); CGContextClosePath(c);
            CGContextStrokePath(c);
            CGContextMoveToPoint(c, 10, 13); CGContextAddLineToPoint(c, 21, 3);
            CGContextStrokePath(c);
            break;
        case FYIconMenu:
            CGContextMoveToPoint(c, 4, 6); CGContextAddLineToPoint(c, 20, 6);
            CGContextMoveToPoint(c, 4, 12); CGContextAddLineToPoint(c, 20, 12);
            CGContextMoveToPoint(c, 4, 18); CGContextAddLineToPoint(c, 20, 18);
            CGContextStrokePath(c);
            break;
        case FYIconBrain:
            CGContextStrokeEllipseInRect(c, CGRectMake(6, 3.5, 12, 12));
            CGContextMoveToPoint(c, 9, 17); CGContextAddLineToPoint(c, 15, 17);
            CGContextMoveToPoint(c, 10, 20); CGContextAddLineToPoint(c, 14, 20);
            CGContextStrokePath(c);
            break;
        case FYIconGlobe:
            CGContextStrokeEllipseInRect(c, CGRectMake(3, 3, 18, 18));
            CGContextMoveToPoint(c, 3, 12); CGContextAddLineToPoint(c, 21, 12);
            CGContextStrokePath(c);
            CGContextAddEllipseInRect(c, CGRectMake(8, 3, 8, 18));
            CGContextStrokePath(c);
            break;
        case FYIconDownload:
            CGContextMoveToPoint(c, 12, 3); CGContextAddLineToPoint(c, 12, 15);
            CGContextMoveToPoint(c, 7.5, 10.5); CGContextAddLineToPoint(c, 12, 15);
            CGContextAddLineToPoint(c, 16.5, 10.5);
            CGContextMoveToPoint(c, 4, 19); CGContextAddLineToPoint(c, 20, 19);
            CGContextStrokePath(c);
            break;
        case FYIconTrash:
            CGContextMoveToPoint(c, 3.5, 6); CGContextAddLineToPoint(c, 20.5, 6);
            CGContextMoveToPoint(c, 9, 6); CGContextAddLineToPoint(c, 9, 3.5);
            CGContextAddLineToPoint(c, 15, 3.5); CGContextAddLineToPoint(c, 15, 6);
            CGContextMoveToPoint(c, 5.5, 6); CGContextAddLineToPoint(c, 6.5, 20.5);
            CGContextAddLineToPoint(c, 17.5, 20.5); CGContextAddLineToPoint(c, 18.5, 6);
            CGContextStrokePath(c);
            break;
        case FYIconAlert:
            CGContextStrokeEllipseInRect(c, CGRectMake(3, 3, 18, 18));
            CGContextMoveToPoint(c, 12, 7); CGContextAddLineToPoint(c, 12, 13);
            CGContextStrokePath(c);
            CGContextFillRect(c, CGRectMake(11.1, 15.5, 1.8, 1.8));
            break;
        case FYIconBolt:
            CGContextMoveToPoint(c, 13, 2); CGContextAddLineToPoint(c, 5, 13);
            CGContextAddLineToPoint(c, 11, 13); CGContextAddLineToPoint(c, 10, 22);
            CGContextAddLineToPoint(c, 19, 10); CGContextAddLineToPoint(c, 13, 10);
            CGContextClosePath(c); CGContextStrokePath(c);
            break;
        case FYIconUser:
            CGContextStrokeEllipseInRect(c, CGRectMake(8, 3, 8, 8));
            CGContextAddArc(c, 12, 21, 7.5, M_PI, 0, 0);
            CGContextStrokePath(c);
            break;
        case FYIconComment:
            CGContextMoveToPoint(c, 20, 11.5);
            CGContextAddArc(c, 12, 11.5, 8, 0, M_PI, 0);
            CGContextAddLineToPoint(c, 4, 19); CGContextAddLineToPoint(c, 8.5, 17.5);
            CGContextStrokePath(c);
            break;
        case FYIconInfo:
            CGContextStrokeEllipseInRect(c, CGRectMake(3, 3, 18, 18));
            CGContextMoveToPoint(c, 12, 11); CGContextAddLineToPoint(c, 12, 17);
            CGContextStrokePath(c);
            CGContextFillRect(c, CGRectMake(11.1, 7, 1.8, 1.8));
            break;
        case FYIconAutoScroll:
            CGContextMoveToPoint(c, 12, 4); CGContextAddLineToPoint(c, 12, 16);
            CGContextMoveToPoint(c, 7.5, 11.5); CGContextAddLineToPoint(c, 12, 16);
            CGContextAddLineToPoint(c, 16.5, 11.5);
            CGContextMoveToPoint(c, 5, 20); CGContextAddLineToPoint(c, 19, 20);
            CGContextStrokePath(c);
            break;
        default:
            break;
    }
}

- (void)dealloc
{
    [_tint release];
    [super dealloc];
}
@end
