#import "SKGameVC.h"
#import "SKEngine.h"
#import <QuartzCore/QuartzCore.h>

@interface SKGameView : UIView {
    SKEngine *_eng;
    CADisplayLink *_link;
    NSTimeInterval _last;
}
- (id)initWithFrame:(CGRect)frame engine:(SKEngine *)eng;
@end

@implementation SKGameView

- (id)initWithFrame:(CGRect)frame engine:(SKEngine *)eng{
    self=[super initWithFrame:frame];
    if(self){
        _eng=[eng retain];
        self.contentMode=UIViewContentModeRedraw;
        self.multipleTouchEnabled=YES;
        self.exclusiveTouch=YES;
        _link=[CADisplayLink displayLinkWithTarget:self selector:@selector(step:)];
        [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSDefaultRunLoopMode];
    }
    return self;
}
- (void)dealloc{
    [_link invalidate];[_link release];[_eng release];[super dealloc];
}
- (void)step:(CADisplayLink *)l{
    NSTimeInterval now=[NSDate timeIntervalSinceReferenceDate];
    NSTimeInterval dt=_last?MIN(.05,now-_last):.016;
    _last=now;
    [_eng update:dt];
    [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)r{
    [_eng render:UIGraphicsGetCurrentContext() size:self.bounds.size];
}
- (CGPoint)logic:(UITouch *)t{
    CGPoint p=[t locationInView:self];
    CGFloat z=[_eng zoom];
    return CGPointMake(p.x/z,p.y/z);
}
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event{
    for(UITouch *t in touches) [_eng tap:[self logic:t]];
}
- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event{
    for(UITouch *t in touches){
        CGPoint p=[self logic:t];
        CGFloat jx=64,jy=self.bounds.size.height/[_eng zoom]-64;
        if(p.x<jx+56){
            [_eng setJoyX:(p.x-jx)/20.0f y:(p.y-jy)/20.0f];
        }
    }
}
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event{
    [_eng releaseControls];
}
- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event{
    [_eng releaseControls];
}
@end

@implementation SKGameVC {
    SKEngine *_eng;
}
- (void)loadView{
    _eng=[[SKEngine alloc] init];
    // 画布固定在状态栏下方并铺满剩余高度：iOS6 根视图已在状态栏下方（sy=0），iOS7+ 根视图从屏幕顶开始（sy=20）
    CGRect sb=[[UIScreen mainScreen] bounds];
    CGFloat sy=([[UIDevice currentDevice].systemVersion floatValue]>=7.0)?20:0;
    CGRect f=CGRectMake(0,sy,sb.size.width,sb.size.height-sy);
    SKGameView *v=[[[SKGameView alloc] initWithFrame:f engine:_eng] autorelease];
    self.view=v;
}
- (void)dealloc{ [_eng release]; [super dealloc]; }
- (BOOL)shouldAutorotateToInterfaceOrientation:(UIInterfaceOrientation)toInterfaceOrientation{
    return (toInterfaceOrientation==UIInterfaceOrientationPortrait);
}
@end
