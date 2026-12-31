#import "SKGameVC.h"
#import "SKEngine.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>

static const void *kSKRoleKey=&kSKRoleKey;

@interface SKGameView : UIView {
    SKEngine *_eng;
    CADisplayLink *_link;
    NSTimeInterval _last;
    CGPoint _joyStart;   // 左摇杆按下点（相对拖动）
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
- (NSString *)roleOf:(UITouch *)t{
    id r=objc_getAssociatedObject(t,kSKRoleKey);
    return [r isKindOfClass:[NSString class]]?r:nil;
}
- (void)setRole:(NSString *)r for:(UITouch *)t{
    objc_setAssociatedObject(t,kSKRoleKey,r,OBJC_ASSOCIATION_COPY_NONATOMIC);
}

/* ====== 多指操作（对齐元气骑士双拇指手感）：
   左手 = 摇杆（摇杆热区或左半屏下半区按下即动态接管，相对拖动）
   右手 = 攻击键(按住连射) / 技能键 / 换枪 / 互动 / 空白处按住 = 朝手指方向瞄准并持续射击
   各手指用 UITouch 关联角色，互不干扰，松开一根不会重置其它指的状态 ====== */
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event{
    CGFloat z=[_eng zoom];
    CGFloat W=self.bounds.size.width/z,H=self.bounds.size.height/z;
    for(UITouch *t in touches){
        CGPoint p=[self logic:t];
        NSString *k=[_eng hitKeyAt:p];
        if([k isEqualToString:@"joy"]||(k==nil&&[_eng inPlay]&&p.x<W*0.5f&&p.y>H*0.42f)){
            [self setRole:@"joy" for:t];
            _joyStart=p;
            [_eng setJoyX:0 y:0];
        }else if([k isEqualToString:@"A"]){
            [self setRole:@"A" for:t];
            [_eng press:@"A"];
        }else if([k isEqualToString:@"S"]){
            [self setRole:@"S" for:t];
            [_eng press:@"S"];
        }else if(k.length){
            [self setRole:@"tap" for:t];
            [_eng press:k];
        }else if([_eng inPlay]){
            [self setRole:@"aim" for:t];
            [_eng setAimX:p.x y:p.y hold:YES];
        }
    }
}
- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event{
    for(UITouch *t in touches){
        NSString *r=[self roleOf:t];
        if(!r) continue;
        CGPoint p=[self logic:t];
        if([r isEqualToString:@"joy"]){
            [_eng setJoyX:(p.x-_joyStart.x)/22.0f y:(p.y-_joyStart.y)/22.0f];
        }else if([r isEqualToString:@"aim"]){
            [_eng setAimX:p.x y:p.y hold:YES];
        }
    }
}
- (void)endTouches:(NSSet *)touches{
    for(UITouch *t in touches){
        NSString *r=[self roleOf:t];
        if(!r) continue;
        if([r isEqualToString:@"joy"]) [_eng setJoyX:0 y:0];
        else if([r isEqualToString:@"A"]) [_eng releaseKey:@"A"];
        else if([r isEqualToString:@"S"]) [_eng releaseKey:@"S"];
        objc_setAssociatedObject(t,kSKRoleKey,nil,OBJC_ASSOCIATION_COPY_NONATOMIC);
    }
}
- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event{
    [self endTouches:touches];
}
- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event{
    [self endTouches:touches];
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
