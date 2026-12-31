#import "SKEngine.h"
#import "SKData.h"
#import <UIKit/UIKit.h>

/* ============ 基础工具 ============ */
static CGFloat F(id o){ return [o isKindOfClass:[NSNumber class]] ? [o floatValue] : 0; }
static int I(id o){ return [o isKindOfClass:[NSNumber class]] ? [o intValue] : 0; }
static void SET(NSMutableDictionary *d, id v, NSString *k){ if(v) [d setObject:v forKey:k]; else [d removeObjectForKey:k]; }
static CGFloat CLAMP(CGFloat v,CGFloat a,CGFloat b){ return v<a?a:(v>b?b:v); }
static CGFloat DIST(CGFloat ax,CGFloat ay,CGFloat bx,CGFloat by){ CGFloat dx=ax-bx,dy=ay-by; return sqrtf(dx*dx+dy*dy); }
static CGFloat RND(CGFloat a,CGFloat b){ return a+arc4random_uniform(10000)/10000.0f*(b-a); }
static int RI(int a,int b){ return a+(int)arc4random_uniform((unsigned)(b-a+1)); }
static UIColor *SKC(unsigned int rgb){
    return [UIColor colorWithRed:((rgb>>16)&255)/255.0f green:((rgb>>8)&255)/255.0f blue:(rgb&255)/255.0f alpha:1];
}
static void fillRect(CGContextRef c,CGFloat x,CGFloat y,CGFloat w,CGFloat h,UIColor *col){
    CGContextSetFillColorWithColor(c,col.CGColor);
    CGContextFillRect(c,CGRectMake(roundf(x),roundf(y),roundf(w),roundf(h)));
}
static void strokeRect(CGContextRef c,CGFloat x,CGFloat y,CGFloat w,CGFloat h,UIColor *col,CGFloat lw){
    CGContextSetStrokeColorWithColor(c,col.CGColor);CGContextSetLineWidth(c,lw);
    CGContextStrokeRect(c,CGRectMake(roundf(x)+lw/2,roundf(y)+lw/2,roundf(w)-lw,roundf(h)-lw));
}
static void fillOval(CGContextRef c,CGFloat x,CGFloat y,CGFloat r,UIColor *col,CGFloat flat){
    CGContextSetFillColorWithColor(c,col.CGColor);
    CGContextFillEllipseInRect(c,CGRectMake(x-r,y-r*flat,2*r,2*r*flat));
}
static void ringOval(CGContextRef c,CGFloat x,CGFloat y,CGFloat r,UIColor *line,UIColor *bg,CGFloat lw){
    if(bg) fillOval(c,x,y,r,bg,1);
    CGContextSetStrokeColorWithColor(c,line.CGColor);CGContextSetLineWidth(c,lw);
    CGContextStrokeEllipseInRect(c,CGRectMake(x-r,y-r,2*r,2*r));
}
static void drawText(CGContextRef c,NSString *s,CGFloat x,CGFloat y,CGFloat size,UIColor *col,NSTextAlignment align,BOOL stroke){
    CGContextSaveGState(c);
    UIFont *f=[UIFont boldSystemFontOfSize:size];
    CGSize sz=[s sizeWithFont:f];
    CGFloat tx=x;
    if(align==NSTextAlignmentCenter) tx=x-sz.width/2;
    else if(align==NSTextAlignmentRight) tx=x-sz.width;
    if(stroke){
        CGContextSetTextDrawingMode(c,kCGTextStroke);
        CGContextSetStrokeColorWithColor(c,[SKC(0x1a1210) CGColor]);
        CGContextSetLineWidth(c,MAX(2,size/5));
        [s drawAtPoint:CGPointMake(roundf(tx),roundf(y)) withFont:f];
    }
    CGContextSetTextDrawingMode(c,kCGTextFill);
    CGContextSetFillColorWithColor(c,(col?col:[UIColor whiteColor]).CGColor);
    [s drawAtPoint:CGPointMake(roundf(tx),roundf(y)) withFont:f];
    CGContextRestoreGState(c);
}
static void woodPanel(CGContextRef c,CGFloat x,CGFloat y,CGFloat w,CGFloat h,BOOL hi){
    fillRect(c,x,y,w,h,SKC(0x2b1a10));
    fillRect(c,x+2,y+2,w-4,h-4,SKC(hi?0xc5934b:0x8b5a2b));
    fillRect(c,x+4,y+4,w-8,h-8,SKC(0x5c3a1e));
    CGContextSetFillColorWithColor(c,[UIColor colorWithWhite:0 alpha:.13].CGColor);
    for(CGFloat k=y+8;k<y+h-5;k+=6) CGContextFillRect(c,CGRectMake(x+5,k,w-10,1));
    fillRect(c,x+3,y+3,w-6,1,[UIColor colorWithRed:1 green:.93 blue:.72 alpha:.45]);
}

/* ============ 设计令牌 ============ */
static const unsigned int SKWoodDark=0x2b1a10,SKRare[]={0xe8e8e8,0x4caf50,0x2196f3,0x9c27b0,0xff9800,0xf44336};
static const unsigned int SKRareNum[]={0,1,2,3,4,5};
static NSString *SKRareName[]={@"白",@"绿",@"蓝",@"紫",@"橙",@"红"};
typedef struct { const char *name; unsigned int a,b,wall,moss,torch; } SKBiome;
static const SKBiome SKBiomes[]={
    {"森林",0x1c4f46,0x21594f,0x2b3b34,0x4e9b48,0xff9a2e},
    {"冰原",0x1d5568,0x236176,0x2d4e5c,0x8fd8e8,0xffb84d},
    {"墓穴",0x2c2638,0x332c41,0x1c1826,0x6c5a8a,0xff7a2e},
    {"火山",0x5e1f0c,0x702712,0x3b170e,0xe05a1c,0xffd24d}
};
static const int SKDirs[4][3]={{0,-1},{1,0},{0,1},{-1,0}};
static NSString *SKDirName[]={@"N",@"E",@"S",@"W"};

/* ============ 引擎实现 ============ */
@interface SKEngine () {
    NSString *ST;
    NSMutableDictionary *G;
    NSMutableDictionary *sprCache;
    NSMutableArray *btnRects;
    int heroIdx, TS;
    CGFloat W,H,OX,OY,RW,RH,ZL;
    CGFloat joyX,joyY,shake,flash,menuT,aimX,aimY;
    BOOL btnA,btnS,btnW,autoAim,sfxOn,aimHold;
    NSUserDefaults *defs;
}
- (void)enterRoom:(NSString *)key;
- (void)newGame;
- (void)applyTalent:(int)idx;
- (void)fire;
- (void)useSkill;
- (void)swapWeapon;
- (void)interact;
- (CGImageRef)imageForSprite:(const char *)name scale:(int)sc;
@end

@implementation SKEngine

- (id)init{
    self=[super init];
    if(self){
        ST=@"MENU"; sprCache=[[NSMutableDictionary alloc] init]; btnRects=[[NSMutableArray alloc] init];
        defs=[NSUserDefaults standardUserDefaults];
        heroIdx=(int)[defs integerForKey:@"hero"];
        sfxOn=[defs objectForKey:@"sfx"]==nil || [defs boolForKey:@"sfx"];
        autoAim=[defs objectForKey:@"autoAim"]==nil || [defs boolForKey:@"autoAim"];
    }
    return self;
}
- (void)dealloc{
    [G release];[sprCache release];[btnRects release];
    [super dealloc];
}

/* 精灵预渲染缓存，避免逐帧数百次 fillRect */
- (CGImageRef)imageForSprite:(const char *)name scale:(int)sc{
    NSString *key=[NSString stringWithFormat:@"%s_%d",name,sc];
    NSValue *cached=[sprCache objectForKey:key];
    if(cached) return (CGImageRef)[cached pointerValue];
    const SKSprite *sp=NULL;
    for(int i=0;SKSprites[i].name;i++) if(strcmp(SKSprites[i].name,name)==0){sp=&SKSprites[i];break;}
    if(!sp) return NULL;
    int cols=0,rows=0;
    for(int j=0;j<16;j++){ if(sp->rows[j][0]){ rows=j+1; cols=(int)strlen(sp->rows[j]); } }
    if(cols==0) return NULL;
    int bw=cols*sc,bh=rows*sc;
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef bc=CGBitmapContextCreate(NULL,bw,bh,8,bw*4,cs,kCGBitmapByteOrder32Little|kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(cs);
    if(!bc) return NULL;
    for(int j=0;j<rows;j++){
        const char *row=sp->rows[j];
        for(int i=0;i<(int)strlen(row);i++){
            unsigned int rgb=0; BOOL found=NO;
            for(int p=0;SKPalette[p].ch;p++) if(SKPalette[p].ch==row[i]){rgb=SKPalette[p].rgb;found=YES;break;}
            if(!found) continue;
            CGContextSetFillColorWithColor(bc,SKC(rgb).CGColor);
            CGContextFillRect(bc,CGRectMake(i*sc,(rows-1-j)*sc,sc,sc));
        }
    }
    CGImageRef img=CGBitmapContextCreateImage(bc);
    CGContextRelease(bc);
    [sprCache setObject:[NSValue valueWithPointer:img] forKey:key];
    return img;
}
- (void)drawSprite:(const char *)name x:(CGFloat)x y:(CGFloat)y scale:(int)sc in:(CGContextRef)c{
    CGImageRef img=[self imageForSprite:name scale:sc];
    if(!img) return;
    CGFloat w=CGImageGetWidth(img),h=CGImageGetHeight(img);
    CGContextDrawImage(c,CGRectMake(roundf(x),roundf(y),w,h),img);
}

/* ============ 房间与地图（5×5 网格，7 类房间） ============ */
- (NSMutableDictionary *)makeFloor:(int)floor{
    NSMutableDictionary *cells=[NSMutableDictionary dictionary];
    NSMutableArray *path=[NSMutableArray array];
    NSMutableDictionary *start=[NSMutableDictionary dictionaryWithObjectsAndKeys:
        @2,@"x",@2,@"y",@"start",@"type",@YES,@"seen",@YES,@"cleared",[NSMutableDictionary dictionary],@"doors",nil];
    [cells setObject:start forKey:@"2,2"];[path addObject:start];
    int cx=2,cy=2,steps=(floor%5==0)?4:3;
    for(int s=0;s<steps;s++){
        NSMutableArray *opts=[NSMutableArray array];
        for(int d=0;d<4;d++){
            int nx=cx+SKDirs[d][0],ny=cy+SKDirs[d][1];
            if(nx<0||nx>4||ny<0||ny>4) continue;
            NSString *k=[NSString stringWithFormat:@"%d,%d",nx,ny];
            if([cells objectForKey:k]) continue;
            [opts addObject:[NSNumber numberWithInt:d]];
        }
        if(!opts.count) break;
        int d=[[opts objectAtIndex:arc4random_uniform((unsigned)opts.count)] intValue];
        cx+=SKDirs[d][0];cy+=SKDirs[d][1];
        NSString *k=[NSString stringWithFormat:@"%d,%d",cx,cy];
        NSMutableDictionary *c=[NSMutableDictionary dictionaryWithObjectsAndKeys:
            @(cx),@"x",@(cy),@"y",@"battle",@"type",@NO,@"seen",@NO,@"cleared",[NSMutableDictionary dictionary],@"doors",nil];
        [cells setObject:c forKey:k];[path addObject:c];
    }
    NSMutableDictionary *last=[path lastObject];
    [last setObject:((floor%5==0)?@"boss":@"portal") forKey:@"type"];
    [last setObject:@NO forKey:@"cleared"];
    NSArray *branches=[NSArray arrayWithObjects:@"treasure",@"special",@"battle",nil];
    for(NSString *br in branches){
        NSMutableArray *cands=[NSMutableArray array];
        for(NSString *key in cells){
            NSMutableDictionary *c=[cells objectForKey:key];
            for(int d=0;d<4;d++){
                int nx=I([c objectForKey:@"x"])+SKDirs[d][0],ny=I([c objectForKey:@"y"])+SKDirs[d][1];
                if(nx<0||nx>4||ny<0||ny>4) continue;
                NSString *nk=[NSString stringWithFormat:@"%d,%d",nx,ny];
                if([cells objectForKey:nk]) continue;
                [cands addObject:[NSArray arrayWithObjects:key,@(nx),@(ny),nil]];
            }
        }
        if(!cands.count) continue;
        NSArray *ch=[cands objectAtIndex:arc4random_uniform((unsigned)cands.count)];
        NSString *nk=[NSString stringWithFormat:@"%@,%@",[ch objectAtIndex:1],[ch objectAtIndex:2]];
        NSMutableDictionary *c=[NSMutableDictionary dictionaryWithObjectsAndKeys:
            [ch objectAtIndex:1],@"x",[ch objectAtIndex:2],@"y",br,@"type",@NO,@"seen",@NO,@"cleared",[NSMutableDictionary dictionary],@"doors",nil];
        [cells setObject:c forKey:nk];
    }
    for(NSString *key in cells){
        NSMutableDictionary *c=[cells objectForKey:key];
        NSMutableDictionary *doors=[c objectForKey:@"doors"];
        for(int d=0;d<4;d++){
            NSString *nk=[NSString stringWithFormat:@"%d,%d",I([c objectForKey:@"x"])+SKDirs[d][0],I([c objectForKey:@"y"])+SKDirs[d][1]];
            if([cells objectForKey:nk]) [doors setObject:nk forKey:SKDirName[d]];
        }
    }
    SKBiome b=SKBiomes[((floor-1)/5)%4];
    return [NSMutableDictionary dictionaryWithObjectsAndKeys:
        @(floor),@"floor",cells,@"cells",@"2,2",@"cur",@(b.a),@"ca",@(b.b),@"cb",
        @(b.wall),@"wall",@(b.moss),@"moss",@(b.torch),@"torch",
        [NSString stringWithUTF8String:b.name],@"biomeName",nil];
}
- (NSMutableDictionary *)cell{
    return [[G objectForKey:@"map"] objectForKey:@"cells"][[G objectForKey:@"cur"]];
}
- (NSMutableDictionary *)randWeapon:(int)maxR{
    int r=RI(0,MIN(5,maxR));
    NSMutableArray *pool=[NSMutableArray array];
    for(int i=0;i<SKWeaponCount;i++) if(SKWeapons[i].rare<=r) [pool addObject:[NSNumber numberWithInt:i]];
    int idx=[[pool objectAtIndex:arc4random_uniform((unsigned)pool.count)] intValue];
    const SKWeapon *w=&SKWeapons[idx];
    return [NSMutableDictionary dictionaryWithObjectsAndKeys:
        @(idx),@"idx",[NSString stringWithUTF8String:w->name],@"name",@(w->rare),@"r",@(w->d),@"d",
        @(w->cd/1000.0f),@"cd",@(w->cost),@"cost",@(w->sp),@"sp",@(w->b),@"b",
        [NSString stringWithUTF8String:w->kind],@"k",[NSString stringWithUTF8String:w->ef],@"ef",
        @(w->spread),@"spread",@(w->arc),@"arc",nil];
}
- (void)newGame{
    const SKHero *h=&SKHeroes[heroIdx];
    G=[NSMutableDictionary dictionaryWithObjectsAndKeys:
        @(heroIdx),@"hero",@1,@"floor",@0,@"score",@0,@"gold",@0,@"kills",@0,@"time",
        @(h->hp),@"hp",@(h->hp),@"maxHp",@(h->armor),@"armor",@(h->armor),@"maxArmor",
        @(h->mp),@"mp",@(h->mp),@"maxMp",@(h->crit),@"crit",
        @NO,@"gotChest",[NSMutableArray array],@"bullets",[NSMutableArray array],@"enemies",
        [NSMutableArray array],@"drops",[NSMutableArray array],@"parts",[NSMutableArray array],@"floats",
        [NSMutableArray array],@"blocks",[NSMutableArray array],@"npcs",[NSMutableArray array],@"chests",
        [NSMutableDictionary dictionary],@"talents",nil];
    NSMutableArray *wep=[NSMutableArray arrayWithObjects:[self randWeapon:0],[NSNull null],nil];
    if(heroIdx==0) [wep replaceObjectAtIndex:1 withObject:[self randWeapon:1]];
    if(heroIdx==1) [wep replaceObjectAtIndex:0 withObject:[self randWeapon:2]];
    if(heroIdx==2) [wep replaceObjectAtIndex:0 withObject:[self randWeapon:2]];
    if(heroIdx==3) [wep replaceObjectAtIndex:0 withObject:[self randWeapon:2]];
    if(heroIdx==4) [wep replaceObjectAtIndex:0 withObject:[self randWeapon:3]];
    [G setObject:wep forKey:@"wep"];[G setObject:@0 forKey:@"wi"];
    [G setObject:[self makeFloor:1] forKey:@"map"];
    [self enterRoom:@"2,2"];
    ST=@"PLAY";
}
- (void)enterRoom:(NSString *)key{
    NSMutableDictionary *map=[G objectForKey:@"map"];
    NSMutableDictionary *c=[[map objectForKey:@"cells"] objectForKey:key];
    if(!c) return;
    [map setObject:key forKey:@"cur"];
    [c setObject:@YES forKey:@"seen"];
    NSArray *clearKeys=[NSArray arrayWithObjects:@"bullets",@"enemies",@"drops",@"parts",@"floats",@"blocks",@"npcs",@"chests",nil];
    for(NSString *k in clearKeys) [[G objectForKey:k] removeAllObjects];
    [G removeObjectForKey:@"portal"];
    CGFloat cx=OX+RW/2,cy=OY+RH/2;
    [G setObject:@(cx) forKey:@"x"];[G setObject:@(cy+TS*1.5) forKey:@"y"];
    [G setObject:@(cx-18) forKey:@"px"];[G setObject:@(cy+8) forKey:@"py"];
    NSString *tp=[c objectForKey:@"type"];
    BOOL opened=([c boolForKey:@"cleared"] || [tp isEqualToString:@"start"] ||
                 [tp isEqualToString:@"treasure"] || [tp isEqualToString:@"special"] || [tp isEqualToString:@"portal"]);
    [G setObject:@(opened) forKey:@"doorOpen"];
    for(int i=0;i<RI(1,3);i++){
        CGFloat bx=OX+TS*RI(2,10),by=OY+TS*RI(2,6);
        if(DIST(bx,by,cx,cy)>TS*1.5)
            [[G objectForKey:@"blocks"] addObject:[NSDictionary dictionaryWithObjectsAndKeys:@(bx),@"x",@(by),@"y",@(TS),@"w",@(TS),@"h",nil]];
    }
    if([tp isEqualToString:@"battle"]||[tp isEqualToString:@"boss"]||[tp isEqualToString:@"elite"]){
        [G setObject:@NO forKey:@"doorOpen"];
        if([tp isEqualToString:@"boss"]){
            int floor=I([G objectForKey:@"floor"]);
            const SKBossType *b=&SKBosses[((floor-1)/5)%SKBossCount];
            int hp=(int)(b->hp*(1+(floor-1)*.12));
            [[G objectForKey:@"enemies"] addObject:[NSMutableDictionary dictionaryWithObjectsAndKeys:
                @"boss",@"type",[NSString stringWithUTF8String:b->spr],@"spr",
                [NSString stringWithUTF8String:b->name],@"name",@(hp),@"hp",@(hp),@"maxHp",
                @16,@"r",@(b->sp),@"sp",@3,@"d",@(b->col),@"col",@1.2f,@"cd",@YES,@"shoot",@0,@"ef",@0,@"hitT",nil]];
        }else{
            int floor=I([G objectForKey:@"floor"]);
            int n=RI(3,5)+floor/3;
            for(int e=0;e<n;e++){
                int ti=RI(0,floor>=3?4:3);
                const SKEnemyType *t=&SKEnemyTypes[ti];
                int hp=(int)(t->hp*(1+(floor-1)*.16));
                [[G objectForKey:@"enemies"] addObject:[NSMutableDictionary dictionaryWithObjectsAndKeys:
                    [NSString stringWithUTF8String:t->key],@"type",[NSString stringWithUTF8String:t->spr],@"spr",
                    @(hp),@"hp",@(hp),@"maxHp",@(t->r),@"r",@(t->sp),@"sp",@(t->d),@"d",
                    @(t->col),@"col",@(t->shoot),@"shoot",[NSNumber numberWithFloat:RND(.5,1.8)],@"cd",@0,@"ef",@0,@"hitT",nil]];
            }
        }
    }else if([tp isEqualToString:@"treasure"]){
        [[G objectForKey:@"chests"] addObject:[NSMutableDictionary dictionaryWithObjectsAndKeys:@(cx),@"x",@(cy),@"y",@YES,@"big",@NO,@"opened",nil]];
    }else if([tp isEqualToString:@"special"]){
        int sp=RI(0,2); NSString *nm=sp==0?@"骑士雕像":(sp==1?@"奸商":@"工匠");
        NSString *ty=sp==0?@"statue":(sp==1?@"shop":@"smith");
        [[G objectForKey:@"npcs"] addObject:[NSMutableDictionary dictionaryWithObjectsAndKeys:
            @(cx),@"x",@(cy),@"y",ty,@"type",nm,@"name",@NO,@"used",nil]];
    }else if([tp isEqualToString:@"portal"]){
        [G setObject:[NSDictionary dictionaryWithObjectsAndKeys:@(cx),@"x",@(cy-TS),@"y",@YES,@"open",nil] forKey:@"portal"];
    }
}
- (void)onRoomCleared{
    NSMutableDictionary *c=[self cell];
    if([c boolForKey:@"cleared"]) return;
    [c setObject:@YES forKey:@"cleared"];
    [G setObject:@YES forKey:@"doorOpen"];
    [[G objectForKey:@"chests"] addObject:[NSMutableDictionary dictionaryWithObjectsAndKeys:
        @(OX+RW/2),@"x",@(OY+RH/2),@"y",[[c objectForKey:@"type"] isEqualToString:@"boss"]?@YES:@NO,@"big",@NO,@"opened",nil]];
    if([[c objectForKey:@"type"] isEqualToString:@"boss"]){
        [G setObject:[NSDictionary dictionaryWithObjectsAndKeys:@(OX+RW/2),@"x",@(OY+TS*1.3),@"y",@YES,@"open",nil] forKey:@"portal"];
        [G setObject:@(I([G objectForKey:@"score"])+500) forKey:@"score"];
        [defs setInteger:[defs integerForKey:@"gem"]+50 forKey:@"gem"];[defs synchronize];
    }
}
- (void)nextFloor{
    [G setObject:@(I([G objectForKey:@"floor"])+1) forKey:@"floor"];
    int fl=I([G objectForKey:@"floor"]);
    if(fl>[defs integerForKey:@"bestFloor"]){[defs setInteger:fl forKey:@"bestFloor"];[defs synchronize];}
    NSMutableArray *pool=[NSMutableArray array];
    for(int i=0;i<SKTalentCount;i++) [pool addObject:[NSNumber numberWithInt:i]];
    NSMutableArray *opts=[NSMutableArray array];
    for(int i=0;i<3&&pool.count;i++){
        int k=(int)arc4random_uniform((unsigned)pool.count);
        [opts addObject:[NSNumber numberWithInt:[[pool objectAtIndex:k] intValue]]];
        [pool removeObjectAtIndex:k];
    }
    [G setObject:opts forKey:@"choice"];
    ST=@"CHOICE";
}
- (void)applyTalent:(int)idx{
    NSArray *opts=[G objectForKey:@"choice"];
    if(idx<0||idx>=(int)opts.count) return;
    int ti=[[opts objectAtIndex:idx] intValue];
    const SKTalent *t=&SKTalents[ti];
    NSString *k=[NSString stringWithUTF8String:t->key];
    NSMutableDictionary *tal=[G objectForKey:@"talents"];
    [tal setObject:@(I([tal objectForKey:k])+1) forKey:k];
    if([k isEqualToString:@"hp"]){[G setObject:@(I([G objectForKey:@"maxHp"])+2) forKey:@"maxHp"];[G setObject:@(I([G objectForKey:@"hp"])+2) forKey:@"hp"];}
    if([k isEqualToString:@"armor"]){[G setObject:@(I([G objectForKey:@"maxArmor"])+2) forKey:@"maxArmor"];[G setObject:@(I([G objectForKey:@"armor"])+2) forKey:@"armor"];}
    if([k isEqualToString:@"mp"]){[G setObject:@(I([G objectForKey:@"maxMp"])+40) forKey:@"maxMp"];[G setObject:@(F([G objectForKey:@"mp"])+40) forKey:@"mp"];}
    if([k isEqualToString:@"crit"])[G setObject:@(I([G objectForKey:@"crit"])+8) forKey:@"crit"];
    [G removeObjectForKey:@"choice"];
    [G setObject:[self makeFloor:I([G objectForKey:@"floor"])] forKey:@"map"];
    ST=@"PLAY";[self enterRoom:@"2,2"];
}
- (void)endGame:(BOOL)win{
    int gem=(int)[defs integerForKey:@"gem"]+I([G objectForKey:@"gold"])/2+I([G objectForKey:@"gems"])+(win?100:0);
    [defs setInteger:gem forKey:@"gem"];
    if(I([G objectForKey:@"score"])>[defs integerForKey:@"best"]) [defs setInteger:I([G objectForKey:@"score"]) forKey:@"best"];
    if(win) [defs setInteger:[defs integerForKey:@"wins"]+1 forKey:@"wins"];
    [defs synchronize];
    [G setObject:(win?@"通关成功 · 夺回魔法石":@"冒险结束") forKey:@"endReason"];
    ST=@"RESULT";
}
- (void)part:(CGFloat)x y:(CGFloat)y col:(unsigned int)col n:(int)n{
    NSMutableArray *pa=[G objectForKey:@"parts"];
    for(int i=0;i<n;i++){
        CGFloat a=RND(0,6.283),v=RND(30,100);
        [pa addObject:[NSDictionary dictionaryWithObjectsAndKeys:@(x),@"x",@(y),@"y",
            @(cosf(a)*v),@"vx",@(sinf(a)*v),@"vy",[NSNumber numberWithFloat:RND(.2,.5)],@"life",@(col),@"col",nil]];
    }
}
- (void)floatTxt:(CGFloat)x y:(CGFloat)y s:(NSString *)s col:(unsigned int)col{
    [[G objectForKey:@"floats"] addObject:[NSDictionary dictionaryWithObjectsAndKeys:
        @(x),@"x",@(y),@"y",s,@"s",@(col),@"col",@.75f,@"life",nil]];
}
- (void)damage:(NSMutableDictionary *)e d:(CGFloat)d crit:(BOOL)crit w:(NSDictionary *)w{
    int dd=MAX(1,(int)roundf(d*(crit?1.8:1)));
    [e setObject:@(I([e objectForKey:@"hp"])-dd) forKey:@"hp"];
    [e setObject:@.12f forKey:@"hitT"];
    [self floatTxt:F([e objectForKey:@"x"]) y:F([e objectForKey:@"y"])-14
                s:[NSString stringWithFormat:@"%@%d",crit?@"★":@"",dd] col:crit?0xf9e06b:0xffffff];
    [self part:F([e objectForKey:@"x"]) y:F([e objectForKey:@"y"]) col:I([e objectForKey:@"col"]) n:crit?8:4];
    if([[w objectForKey:@"ef"] isEqualToString:@"fire"]) [e setObject:@2 forKey:@"ef"];
    if([[w objectForKey:@"ef"] isEqualToString:@"ice"]) [e setObject:@1.5f forKey:@"ef"];
    if(I([e objectForKey:@"hp"])<=0){
        [G setObject:@(I([G objectForKey:@"kills"])+1) forKey:@"kills"];
        [G setObject:@(I([G objectForKey:@"score"])+10) forKey:@"score"];
        [G setObject:@(I([G objectForKey:@"gold"])+RI(1,3)) forKey:@"gold"];
        [self part:F([e objectForKey:@"x"]) y:F([e objectForKey:@"y"]) col:I([e objectForKey:@"col"]) n:12];
        if(arc4random_uniform(100)<22)
            [[G objectForKey:@"drops"] addObject:[NSDictionary dictionaryWithObjectsAndKeys:@(F([e objectForKey:@"x"])),@"x",@(F([e objectForKey:@"y"])),@"y",@"coin",@"k",@(RI(1,3)),@"v",nil]];
        if(arc4random_uniform(100)<14)
            [[G objectForKey:@"drops"] addObject:[NSDictionary dictionaryWithObjectsAndKeys:@(F([e objectForKey:@"x"])),@"x",@(F([e objectForKey:@"y"])),@"y",@"mp",@"k",@(RI(6,14)),@"v",nil]];
        if([[[self cell] objectForKey:@"type"] isEqualToString:@"boss"]){
            [G setObject:@(I([G objectForKey:@"gold"])+30) forKey:@"gold"];
            [G setObject:@(I([G objectForKey:@"score"])+300) forKey:@"score"];
            [[G objectForKey:@"drops"] addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                @(F([e objectForKey:@"x"])),@"x",@(F([e objectForKey:@"y"])),@"y",@"weapon",@"k",[self randWeapon:5],@"w",nil]];
        }
    }
}
- (void)hurtPlayer:(int)d fromX:(CGFloat)fx fromY:(CGFloat)fy{
    if(F([G objectForKey:@"dashT"])>0||F([G objectForKey:@"shieldT"])>0||F([G objectForKey:@"hurtT"])>0) return;
    CGFloat ang=atan2f(F([G objectForKey:@"y"])-fy,F([G objectForKey:@"x"])-fx);
    int armor=I([G objectForKey:@"armor"]);
    if(armor>0){
        [G setObject:@(MAX(0,armor-d)) forKey:@"armor"];
        if(d>armor+d) [G setObject:@(MAX(0,I([G objectForKey:@"hp"])-1)) forKey:@"hp"];
    }else [G setObject:@(MAX(0,I([G objectForKey:@"hp"])-d)) forKey:@"hp"];
    [G setObject:@.65f forKey:@"hurtT"];[G setObject:@0 forKey:@"restT"];
    flash=.25;shake=6;
    [G setObject:@(F([G objectForKey:@"vx"])+cosf(ang)*120) forKey:@"vx"];
    [G setObject:@(F([G objectForKey:@"vy"])+sinf(ang)*120) forKey:@"vy"];
    if(I([G objectForKey:@"hp"])<=0)[self endGame:NO];
}
- (void)fire{
    NSMutableArray *wep=[G objectForKey:@"wep"];
    int wi=I([G objectForKey:@"wi"]);
    if(wi>=(int)wep.count||[wep objectAtIndex:wi]==[NSNull null]) return;
    NSDictionary *w=[wep objectAtIndex:wi];
    if(F([G objectForKey:@"cd"])>0) return;
    if(F([G objectForKey:@"mp"])<F([w objectForKey:@"cost"])){
        [self floatTxt:F([G objectForKey:@"x"]) y:F([G objectForKey:@"y"])-18 s:@"能量不足" col:0x2196f3];return;
    }
    NSMutableDictionary *tal=[G objectForKey:@"talents"];
    CGFloat cd=F([w objectForKey:@"cd"])*powf(.85f,I([tal objectForKey:@"speed"]));
    [G setObject:@(F([G objectForKey:@"mp"])-F([w objectForKey:@"cost"])) forKey:@"mp"];
    [G setObject:@(cd) forKey:@"cd"];
    CGFloat aim=F([G objectForKey:@"face"]);
    NSMutableArray *ens=[G objectForKey:@"enemies"];
    if(aimHold){
        aim=atan2f(aimY-F([G objectForKey:@"y"]),aimX-F([G objectForKey:@"x"]));
    }else if(autoAim&&ens.count){
        CGFloat bd=9999; NSMutableDictionary *best=nil;
        for(NSMutableDictionary *e in ens){CGFloat dd=DIST(F([G objectForKey:@"x"]),F([G objectForKey:@"y"]),F([e objectForKey:@"x"]),F([e objectForKey:@"y"]));if(dd<bd){bd=dd;best=e;}}
        if(best) aim=atan2f(F([best objectForKey:@"y"])-F([G objectForKey:@"y"]),F([best objectForKey:@"x"])-F([G objectForKey:@"x"]));
    }
    [G setObject:@(aim) forKey:@"face"];
    NSString *kind=[w objectForKey:@"k"];
    if([kind isEqualToString:@"melee"]){
        CGFloat arc=F([w objectForKey:@"arc"])/180.0f*M_PI*(I([tal objectForKey:@"wide"])?1.3f:1),rad=arc/.5f;
        for(NSMutableDictionary *en in ens){
            CGFloat ea=atan2f(F([en objectForKey:@"y"])-F([G objectForKey:@"y"]),F([en objectForKey:@"x"])-F([G objectForKey:@"x"]));
            CGFloat df=fabsf(atan2f(sinf(ea-aim),cosf(ea-aim)));
            if(df<arc&&DIST(F([G objectForKey:@"x"]),F([G objectForKey:@"y"]),F([en objectForKey:@"x"]),F([en objectForKey:@"y"]))<rad+F([en objectForKey:@"r"])){
                BOOL cr=(arc4random_uniform(100)<I([G objectForKey:@"crit"])+([G boolForKey:@"critNext"]?100:0));
                [G setObject:@NO forKey:@"critNext"];
                [self damage:en d:F([w objectForKey:@"d"]) crit:cr w:w];
            }
        }
        for(NSMutableDictionary *bu in [G objectForKey:@"bullets"]){
            if(![[bu objectForKey:@"from"] isEqualToString:@"e"]) continue;
            if(DIST(F([G objectForKey:@"x"]),F([G objectForKey:@"y"]),F([bu objectForKey:@"x"]),F([bu objectForKey:@"y"]))<rad){
                [bu setObject:@"p" forKey:@"from"];
        [bu setObject:@(-F([bu objectForKey:@"vx"])) forKey:@"vx"];
        [bu setObject:@(-F([bu objectForKey:@"vy"])) forKey:@"vy"];
            }
        }
        return;
    }
    int b=I([w objectForKey:@"b"]);
    for(int s=0;s<b;s++){
        CGFloat a=aim+RND(-F([w objectForKey:@"spread"]),F([w objectForKey:@"spread"]));
        BOOL cr=arc4random_uniform(100)<I([G objectForKey:@"crit"])+([G boolForKey:@"critNext"]?100:0);
        [G setObject:@NO forKey:@"critNext"];
        unsigned int col=0xf0b12b;
        if([kind isEqualToString:@"fire"])col=0xff6a00;
        else if([kind isEqualToString:@"ice"])col=0x51adc2;
        else if([kind isEqualToString:@"gas"])col=0x76c043;
        else col=SKRare[I([w objectForKey:@"rare"])];
        NSMutableDictionary *bu=[NSMutableDictionary dictionaryWithObjectsAndKeys:
            @(F([G objectForKey:@"x"])+cosf(a)*10),@"x",@(F([G objectForKey:@"y"])+sinf(a)*10),@"y",
            @(cosf(a)*F([w objectForKey:@"sp"])),@"vx",@(sinf(a)*F([w objectForKey:@"sp"])),@"vy",
            @(F([w objectForKey:@"d"])*(cr?1.8:1)),@"d",@([kind isEqualToString:@"laser"]?3:4),@"r",
            @(col),@"col",@1.6f,@"life",@"p",@"from",@(cr),@"crit",nil];
        if([[w objectForKey:@"ef"] length])[bu setObject:[w objectForKey:@"ef"] forKey:@"ef"];
        if([[w objectForKey:@"ef"] isEqualToString:@"bounce"]||I([tal objectForKey:@"bounce"]))[bu setObject:@1 forKey:@"bounce"];
        if(I([tal objectForKey:@"pierce"]))[bu setObject:@1 forKey:@"pierce"];
        if([[w objectForKey:@"ef"] isEqualToString:@"home"])[bu setObject:@1 forKey:@"home"];
        [[G objectForKey:@"bullets"] addObject:bu];
    }
    shake=MAX(shake,1.2);
}
- (void)useSkill{
    if(F([G objectForKey:@"skillCd"])>0) return;
    [G setObject:@7 forKey:@"skillCd"];
    const SKHero *h=&SKHeroes[heroIdx];
    NSString *hid=[NSString stringWithUTF8String:h->id];
    if([hid isEqualToString:@"knight"]){[G setObject:@4 forKey:@"skillT"];[G setObject:@0 forKey:@"cd"];[self floatTxt:F([G objectForKey:@"x"]) y:F([G objectForKey:@"y"])-24 s:[NSString stringWithUTF8String:h->skill] col:0xf0b12b];}
    else if([hid isEqualToString:@"rogue"]){[G setObject:@.3f forKey:@"dashT"];[G setObject:@YES forKey:@"critNext"];[self floatTxt:F([G objectForKey:@"x"]) y:F([G objectForKey:@"y"])-24 s:[NSString stringWithUTF8String:h->skill] col:0x4caf50];}
    else if([hid isEqualToString:@"mage"]){
        for(int i=0;i<12;i++){CGFloat a=i/12.0f*6.283;
            [[G objectForKey:@"bullets"] addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                @(F([G objectForKey:@"x"])),@"x",@(F([G objectForKey:@"y"])),@"y",
                @(cosf(a)*280),@"vx",@(sinf(a)*280),@"vy",@5,@"d",@4,@"r",@0x9c27b0,@"col",@1.3f,@"life",@"p",@"from",@1,@"pierce",nil]];}
        [G setObject:@(MIN(F([G objectForKey:@"maxMp"]),F([G objectForKey:@"mp"])+40)) forKey:@"mp"];
    }
    else if([hid isEqualToString:@"paladin"]){[G setObject:@3 forKey:@"shieldT"];
        NSMutableArray *bs=[G objectForKey:@"bullets"];
        for(int i=(int)bs.count-1;i>=0;i--) if([[bs[i] objectForKey:@"from"] isEqualToString:@"e"]) [bs removeObjectAtIndex:i];
        [self part:F([G objectForKey:@"x"]) y:F([G objectForKey:@"y"]) col:0xf9e06b n:16];
    }
}
- (void)swapWeapon{
    NSMutableArray *wep=[G objectForKey:@"wep"];
    if(wep.count<2||[wep objectAtIndex:1]==[NSNull null])return;
    [G setObject:@(1-I([G objectForKey:@"wi"])) forKey:@"wi"];
}
- (void)interact{
    NSMutableArray *all=[NSMutableArray array];
    [all addObjectsFromArray:[G objectForKey:@"chests"]];
    [all addObjectsFromArray:[G objectForKey:@"npcs"]];
    NSMutableDictionary *near=nil;CGFloat bd=40;
    for(NSMutableDictionary *o in all){
        CGFloat dd=DIST(F([G objectForKey:@"x"]),F([G objectForKey:@"y"]),F([o objectForKey:@"x"]),F([o objectForKey:@"y"]));
        if(dd<bd){bd=dd;near=o;}
    }
    if(!near) return;
    if([near objectForKey:@"k"]==nil&&![near boolForKey:@"opened"]){
        [near setObject:@YES forKey:@"opened"];
        int coins=[near boolForKey:@"big"]?RI(8,15):RI(2,4);
        [G setObject:@(I([G objectForKey:@"gold"])+coins) forKey:@"gold"];
        [G setObject:@(MIN(F([G objectForKey:@"maxMp"]),F([G objectForKey:@"mp"])+([near boolForKey:@"big"]?20:8))) forKey:@"mp"];
        [[G objectForKey:@"drops"] addObject:[NSDictionary dictionaryWithObjectsAndKeys:
            @(F([near objectForKey:@"x"])-14),@"x",@(F([near objectForKey:@"y"])),@"y",@"weapon",@"k",[self randWeapon:[near boolForKey:@"big"]?5:3],@"w",nil]];
        [self floatTxt:F([near objectForKey:@"x"]) y:F([near objectForKey:@"y"])-20 s:[NSString stringWithFormat:@"+%d 金币",coins] col:0xf0b12b];
    }else if([[near objectForKey:@"type"] isEqualToString:@"shop"]&&![near boolForKey:@"used"]){
        if(I([G objectForKey:@"gold"])>=12){
            [G setObject:@(I([G objectForKey:@"gold"])-12) forKey:@"gold"];[near setObject:@YES forKey:@"used"];
            [[G objectForKey:@"drops"] addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                @(F([near objectForKey:@"x"])+16),@"x",@(F([near objectForKey:@"y"])),@"y",@"weapon",@"k",[self randWeapon:4],@"w",nil]];
        }
    }else if([[near objectForKey:@"type"] isEqualToString:@"smith"]&&![near boolForKey:@"used"]){
        if(I([G objectForKey:@"gold"])>=8){
            [G setObject:@(I([G objectForKey:@"gold"])-8) forKey:@"gold"];[near setObject:@YES forKey:@"used"];
        }
    }else if([[near objectForKey:@"type"] isEqualToString:@"statue"]&&![near boolForKey:@"used"]){
        [near setObject:@YES forKey:@"used"];
        [G setObject:@(MIN(I([G objectForKey:@"maxArmor"]),I([G objectForKey:@"armor"])+3)) forKey:@"armor"];
    }
}

/* ============ 布局与更新 ============ */
- (void)layoutForSize:(CGSize)sz{
    ZL=CLAMP(MIN(sz.width,sz.height)/320.0f,1,2.2f);
    W=roundf(sz.width/ZL);H=roundf(sz.height/ZL);
    TS=(int)CLAMP(floorf(MIN((W-14)/13.0f,(H-82)/9.0f)),16,32);
    RW=13*TS;RH=9*TS;OX=roundf((W-RW)/2);OY=roundf((H-RH)/2)+8;
}
- (void)setJoyX:(float)x y:(float)y{ joyX=CLAMP(x,-1,1); joyY=CLAMP(y,-1,1); }
- (void)releaseControls{ btnA=NO;btnS=NO;btnW=NO;aimHold=NO;joyX=0;joyY=0; }
- (void)releaseKey:(NSString *)key{
    if([key isEqualToString:@"A"])btnA=NO;
    else if([key isEqualToString:@"S"])btnS=NO;
    else if([key isEqualToString:@"W"])btnW=NO;
}
- (NSString *)hitKeyAt:(CGPoint)p{
    for(int i=(int)btnRects.count-1;i>=0;i--){
        NSDictionary *b=[btnRects objectAtIndex:i];
        CGRect r=[[b objectForKey:@"rect"] CGRectValue];
        if(CGRectContainsPoint(r,p)) return [b objectForKey:@"key"];
    }
    return nil;
}
- (void)setAimX:(CGFloat)x y:(CGFloat)y hold:(BOOL)hold{ aimX=x;aimY=y;aimHold=hold; }
- (BOOL)inPlay{ return [ST isEqualToString:@"PLAY"]; }
- (CGFloat)zoom{ return ZL; }
- (void)update:(NSTimeInterval)dt{
    menuT+=dt;shake=MAX(0,shake-dt*18);flash=MAX(0,flash-dt);
    if(!G||![ST isEqualToString:@"PLAY"]) return;
    [G setObject:@(F([G objectForKey:@"time"])+dt) forKey:@"time"];
    CGFloat mx=joyX,my=joyY;
    if(fabsf(mx)<.05&&fabsf(my)<.05){ mx=btnW?0:mx; }
    CGFloat ml=sqrtf(mx*mx+my*my);if(ml>1){mx/=ml;my/=ml;}
    CGFloat spd=105*([ST isEqualToString:@"PLAY"]&&F([G objectForKey:@"skillT"])>0&&heroIdx==0?1.35f:1);
    CGFloat vx,vy;
    if(F([G objectForKey:@"dashT"])>0){
        [G setObject:@(F([G objectForKey:@"dashT"])-dt) forKey:@"dashT"];
        vx=F([G objectForKey:@"dashX"])*260;vy=F([G objectForKey:@"dashY"])*260;
    }else{vx=mx*spd;vy=my*spd;}
    [G setObject:@(vx) forKey:@"vx"];[G setObject:@(vy) forKey:@"vy"];
    if(ml>.1)[G setObject:@(atan2f(my,mx)) forKey:@"face"];
    if(aimHold)[G setObject:@(atan2f(aimY-F([G objectForKey:@"y"]),aimX-F([G objectForKey:@"x"]))) forKey:@"face"];
    CGFloat nx=F([G objectForKey:@"x"])+vx*dt,ny=F([G objectForKey:@"y"])+vy*dt;
    CGFloat pad=TS*.35f;
    nx=CLAMP(nx,OX+pad,OX+RW-pad);ny=CLAMP(ny,OY+pad,OY+RH-pad);
    for(NSDictionary *bl in [G objectForKey:@"blocks"]){
        CGFloat bx=F([bl objectForKey:@"x"]),by=F([bl objectForKey:@"y"]);
        if(nx>bx-pad&&nx<bx+F([bl objectForKey:@"w"])+pad&&ny>by-pad&&ny<by+F([bl objectForKey:@"h"])+pad){nx=F([G objectForKey:@"x"]);ny=F([G objectForKey:@"y"]);}
    }
    [G setObject:@(nx) forKey:@"x"];[G setObject:@(ny) forKey:@"y"];
    [G setObject:@0 forKey:@"restT"];
    // 宠物跟随
    CGFloat px=F([G objectForKey:@"px"]),py=F([G objectForKey:@"py"]);
    if(DIST(px,py,nx,ny)>26){px+=(nx-px)*dt*4;py+=(ny-py)*dt*4;}
    [G setObject:@(px) forKey:@"px"];[G setObject:@(py) forKey:@"py"];
    [G setObject:@(F([G objectForKey:@"petCd"])-dt) forKey:@"petCd"];
    NSMutableArray *ens=[G objectForKey:@"enemies"];
    if(F([G objectForKey:@"petCd"])<=0&&ens.count){
        NSMutableDictionary *petTal=[G objectForKey:@"talents"];
        [G setObject:@(I([petTal objectForKey:@"pet"])?0.7f:1.1f) forKey:@"petCd"];
        NSMutableDictionary *pe=[ens objectAtIndex:0];CGFloat best=DIST(px,py,F([pe objectForKey:@"x"]),F([pe objectForKey:@"y"]));
        for(NSMutableDictionary *e in ens){CGFloat dd=DIST(px,py,F([e objectForKey:@"x"]),F([e objectForKey:@"y"]));if(dd<best){best=dd;pe=e;}}
        if(best<150){
            CGFloat a=atan2f(F([pe objectForKey:@"y"])-py,F([pe objectForKey:@"x"])-px);
            [[G objectForKey:@"bullets"] addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                @(px),@"x",@(py),@"y",@(cosf(a)*240),@"vx",@(sinf(a)*240),@"vy",
                @(I([petTal objectForKey:@"pet"])?3:1),@"d",@2,@"r",@0xf9f8d2,@"col",@1.0f,@"life",@"p",@"from",nil]];
        }
    }
    // 冷却与回复
    [G setObject:@(MAX(0,F([G objectForKey:@"cd"])-dt)) forKey:@"cd"];
    [G setObject:@(MAX(0,F([G objectForKey:@"skillCd"])-dt)) forKey:@"skillCd"];
    [G setObject:@(MAX(0,F([G objectForKey:@"skillT"])-dt)) forKey:@"skillT"];
    [G setObject:@(MAX(0,F([G objectForKey:@"shieldT"])-dt)) forKey:@"shieldT"];
    [G setObject:@(MAX(0,F([G objectForKey:@"hurtT"])-dt)) forKey:@"hurtT"];
    if(F([G objectForKey:@"skillT"])>0&&heroIdx==0&&F([G objectForKey:@"cd"])<=0)[self fire];
    if(btnA||aimHold)[self fire];
    if(btnS)[self useSkill];
    [G setObject:@(F([G objectForKey:@"restT"])+dt) forKey:@"restT"];
    NSMutableDictionary *tal=[G objectForKey:@"talents"];
    if(F([G objectForKey:@"restT"])>2.5&&F([G objectForKey:@"armor"])<F([G objectForKey:@"maxArmor"]))
        [G setObject:@(MIN(F([G objectForKey:@"maxArmor"]),F([G objectForKey:@"armor"])+dt*(I([tal objectForKey:@"armor"])?1.2:.7))) forKey:@"armor"];
    if(F([G objectForKey:@"restT"])>3&&F([G objectForKey:@"mp"])<F([G objectForKey:@"maxMp"]))
        [G setObject:@(MIN(F([G objectForKey:@"maxMp"]),F([G objectForKey:@"mp"])+dt*(I([tal objectForKey:@"mp"])?14:8))) forKey:@"mp"];
    // 敌人
    for(int i=(int)ens.count-1;i>=0;i--){
        NSMutableDictionary *e=[ens objectAtIndex:i];
        if(I([e objectForKey:@"hp"])<=0){[ens removeObjectAtIndex:i];continue;}
        [e setObject:@(MAX(0,F([e objectForKey:@"hitT"])-dt)) forKey:@"hitT"];
        CGFloat ef=F([e objectForKey:@"ef"]);
        if(ef>0){ef-=dt;[e setObject:@(ef) forKey:@"ef"];}
        if(ef>1.5){
            [e setObject:@(F([e objectForKey:@"hp"])-dt*3) forKey:@"hp"];
            if(F([e objectForKey:@"hp"])<=0){
                [G setObject:@(I([G objectForKey:@"kills"])+1) forKey:@"kills"];
                [G setObject:@(I([G objectForKey:@"score"])+10) forKey:@"score"];
                [self part:F([e objectForKey:@"x"]) y:F([e objectForKey:@"y"]) col:I([e objectForKey:@"col"]) n:12];
                [ens removeObjectAtIndex:i];continue;
            }
        }
        CGFloat ex=F([e objectForKey:@"x"]),ey=F([e objectForKey:@"y"]),r=F([e objectForKey:@"r"]);
        CGFloat ea=atan2f(ny-ey,nx-ex),ed=DIST(nx,ny,ex,ey),mul=ef>0?.5f:1;
        NSString *et=[e objectForKey:@"type"];
        if([et isEqualToString:@"bat"]||[et isEqualToString:@"boss"]){
            CGFloat wob=sinf(F([G objectForKey:@"time"])*3+i)*.5f;
            ex+=cosf(ea+wob)*F([e objectForKey:@"sp"])*dt*mul;ey+=sinf(ea+wob)*F([e objectForKey:@"sp"])*dt*mul;
        }else if(ed>r+14){ex+=cosf(ea)*F([e objectForKey:@"sp"])*dt*mul;ey+=sinf(ea)*F([e objectForKey:@"sp"])*dt*mul;}
        ex=CLAMP(ex,OX+TS*.5f,OX+RW-TS*.5f);ey=CLAMP(ey,OY+TS*.5f,OY+RH-TS*.5f);
        [e setObject:@(ex) forKey:@"x"];[e setObject:@(ey) forKey:@"y"];
        if(ed<r+9){[self hurtPlayer:I([e objectForKey:@"d"]) fromX:ex fromY:ey];if(![ST isEqualToString:@"PLAY"])return;}
        [e setObject:@(F([e objectForKey:@"cd"])-dt) forKey:@"cd"];
        if(([e boolForKey:@"shoot"]||[et isEqualToString:@"boss"])&&F([e objectForKey:@"cd"])<=0&&ed<260){
            [e setObject:@([et isEqualToString:@"boss"]?.85f:RND(1.3,2.2)) forKey:@"cd"];
            int n=[et isEqualToString:@"boss"]?8:1;
            for(int q=0;q<n;q++){
                CGFloat ba=ea+(n>1?q/n*6.283f:RND(-.12,.12));
                [[G objectForKey:@"bullets"] addObject:[NSDictionary dictionaryWithObjectsAndKeys:
                    @(ex),@"x",@(ey),@"y",@(cosf(ba)*140),@"vx",@(sinf(ba)*140),@"vy",
                    @(I([e objectForKey:@"d"])),@"d",@4,@"r",@(I([e objectForKey:@"col"])),@"col",@2.4f,@"life",@"e",@"from",nil]];
            }
        }
    }
    // 弹幕
    NSMutableArray *bs=[G objectForKey:@"bullets"];
    for(int bi=(int)bs.count-1;bi>=0;bi--){
        NSMutableDictionary *bu=[bs objectAtIndex:bi];
        [bu setObject:@(F([bu objectForKey:@"life"])-dt) forKey:@"life"];
        if([bu boolForKey:@"home"]&&[[bu objectForKey:@"from"] isEqualToString:@"p"]&&ens.count){
            NSMutableDictionary *tg=[ens objectAtIndex:0];CGFloat td=DIST(F([bu objectForKey:@"x"]),F([bu objectForKey:@"y"]),F([tg objectForKey:@"x"]),F([tg objectForKey:@"y"]));
            for(NSMutableDictionary *e in ens){CGFloat dd=DIST(F([bu objectForKey:@"x"]),F([bu objectForKey:@"y"]),F([e objectForKey:@"x"]),F([e objectForKey:@"y"]));if(dd<td){td=dd;tg=e;}}
            CGFloat ta=atan2f(F([tg objectForKey:@"y"])-F([bu objectForKey:@"y"]),F([tg objectForKey:@"x"])-F([bu objectForKey:@"x"]));
            CGFloat va=atan2f(F([bu objectForKey:@"vy"]),F([bu objectForKey:@"vx"]));
            CGFloat df=atan2f(sinf(ta-va),cosf(ta-va));va+=CLAMP(df,-3*dt,3*dt);
            CGFloat vv=sqrtf(F([bu objectForKey:@"vx"])*F([bu objectForKey:@"vx"])+F([bu objectForKey:@"vy"])*F([bu objectForKey:@"vy"]));
            [bu setObject:@(cosf(va)*vv) forKey:@"vx"];[bu setObject:@(sinf(va)*vv) forKey:@"vy"];
        }
        CGFloat bx=F([bu objectForKey:@"x"])+F([bu objectForKey:@"vx"])*dt,by=F([bu objectForKey:@"y"])+F([bu objectForKey:@"vy"])*dt;
        [bu setObject:@(bx) forKey:@"x"];[bu setObject:@(by) forKey:@"y"];
        if(F([bu objectForKey:@"life"])<=0||bx<OX+4||bx>OX+RW-4||by<OY+4||by>OY+RH-4){
            if(I([bu objectForKey:@"bounce"])>0&&bx>OX+4&&bx<OX+RW-4&&by>OY+4&&by<OY+RH-4){
                if(bx<OX+8||bx>OX+RW-8)[bu setObject:@(-F([bu objectForKey:@"vx"])) forKey:@"vx"];
                else [bu setObject:@(-F([bu objectForKey:@"vy"])) forKey:@"vy"];
                [bu setObject:@(I([bu objectForKey:@"bounce"])-1) forKey:@"bounce"];
            }else{[self part:bx y:by col:I([bu objectForKey:@"col"]) n:3];[bs removeObjectAtIndex:bi];continue;}
        }
        BOOL blocked=NO;
        for(NSDictionary *bl in [G objectForKey:@"blocks"]){
            CGFloat lx=F([bl objectForKey:@"x"]),ly=F([bl objectForKey:@"y"]);
            if(bx>lx&&bx<lx+F([bl objectForKey:@"w"])&&by>ly&&by<ly+F([bl objectForKey:@"h"])){blocked=YES;break;}
        }
        if(blocked){[self part:bx y:by col:I([bu objectForKey:@"col"]) n:3];[bs removeObjectAtIndex:bi];continue;}
        if([[bu objectForKey:@"from"] isEqualToString:@"e"]){
            if(DIST(bx,by,nx,ny)<F([bu objectForKey:@"r"])+8){
                [self hurtPlayer:MAX(1,(int)roundf(F([bu objectForKey:@"d"]))) fromX:bx fromY:by];
                [bs removeObjectAtIndex:bi];if(![ST isEqualToString:@"PLAY"])return;
            }
        }else{
            for(int ei=(int)ens.count-1;ei>=0;ei--){
                NSMutableDictionary *en=[ens objectAtIndex:ei];
                if(DIST(bx,by,F([en objectForKey:@"x"]),F([en objectForKey:@"y"]))<F([bu objectForKey:@"r"])+F([en objectForKey:@"r"])){
                    [self damage:en d:F([bu objectForKey:@"d"]) crit:[bu boolForKey:@"crit"] w:bu];
                    if([[bu objectForKey:@"ef"] isEqualToString:@"exec"]&&F([en objectForKey:@"hp"])>0&&F([en objectForKey:@"hp"])<F([en objectForKey:@"maxHp"])*.35f)
                        [self damage:en d:999 crit:NO w:nil];
                    if(I([bu objectForKey:@"pierce"])>0){[bu setObject:@(I([bu objectForKey:@"pierce"])-1) forKey:@"pierce"];[bu setObject:@(F([bu objectForKey:@"d"])*.7f) forKey:@"d"];}
                    else [bs removeObjectAtIndex:bi];
                    break;
                }
            }
        }
    }
    // 掉落
    NSMutableArray *drs=[G objectForKey:@"drops"];
    for(int di=(int)drs.count-1;di>=0;di--){
        NSDictionary *dr=[drs objectAtIndex:di];
        if(DIST(nx,ny,F([dr objectForKey:@"x"]),F([dr objectForKey:@"y"]))<22){
            NSString *k=[dr objectForKey:@"k"];
            if([k isEqualToString:@"coin"]){[G setObject:@(I([G objectForKey:@"gold"])+I([dr objectForKey:@"v"])) forKey:@"gold"];}
            else if([k isEqualToString:@"mp"]){[G setObject:@(MIN(F([G objectForKey:@"maxMp"]),F([G objectForKey:@"mp"])+F([dr objectForKey:@"v"]))) forKey:@"mp"];}
            else if([k isEqualToString:@"hp"]){[G setObject:@(MIN(F([G objectForKey:@"maxHp"]),F([G objectForKey:@"hp"])+F([dr objectForKey:@"v"]))) forKey:@"hp"];}
            else if([k isEqualToString:@"weapon"]){
                NSMutableArray *wep=[G objectForKey:@"wep"];int wi=I([G objectForKey:@"wi"]);
                NSDictionary *old=[wep objectAtIndex:wi];
                NSDictionary *nw=[dr objectForKey:@"w"];
                if([old isEqual:[NSNull null]]||I([nw objectForKey:@"r"])>=I([old objectForKey:@"r"])||arc4random_uniform(100)<50){
                    [wep replaceObjectAtIndex:wi withObject:nw];
                    [self floatTxt:F([dr objectForKey:@"x"]) y:F([dr objectForKey:@"y"])-20 s:[nw objectForKey:@"name"] col:SKRare[I([nw objectForKey:@"r"])]];
                }
            }
            [drs removeObjectAtIndex:di];
        }
    }
    NSMutableArray *pa=[G objectForKey:@"parts"];
    for(int i=(int)pa.count-1;i>=0;i--){
        NSMutableDictionary *p=[pa objectAtIndex:i];
        [p setObject:@(F([p objectForKey:@"x"])+F([p objectForKey:@"vx"])*dt) forKey:@"x"];
        [p setObject:@(F([p objectForKey:@"y"])+F([p objectForKey:@"vy"])*dt) forKey:@"y"];
        [p setObject:@(F([p objectForKey:@"life"])-dt) forKey:@"life"];
        if(F([p objectForKey:@"life"])<=0)[pa removeObjectAtIndex:i];
    }
    NSMutableArray *fl=[G objectForKey:@"floats"];
    for(int i=(int)fl.count-1;i>=0;i--){
        NSMutableDictionary *f=[fl objectAtIndex:i];
        [f setObject:@(F([f objectForKey:@"y"])-26*dt) forKey:@"y"];
        [f setObject:@(F([f objectForKey:@"life"])-dt) forKey:@"life"];
        if(F([f objectForKey:@"life"])<=0)[fl removeObjectAtIndex:i];
    }
    if(ens.count==0&&![G boolForKey:@"doorOpen"])[self onRoomCleared];
    // 门切换
    NSDictionary *c=[self cell];
    if([G boolForKey:@"doorOpen"]){
        NSDictionary *doors=[c objectForKey:@"doors"];
        NSString *dir=nil;CGFloat edge=TS*.45f;
        if(nx<OX+edge&&[doors objectForKey:@"W"])dir=@"W";
        else if(nx>OX+RW-edge&&[doors objectForKey:@"E"])dir=@"E";
        else if(ny<OY+edge&&[doors objectForKey:@"N"])dir=@"N";
        else if(ny>OY+RH-edge&&[doors objectForKey:@"S"])dir=@"S";
        if(dir){
            NSDictionary *portal=[G objectForKey:@"portal"];
            if(portal&&DIST(nx,ny,F([portal objectForKey:@"x"]),F([portal objectForKey:@"y"]))<22){[self nextFloor];return;}
            NSString *nk=[doors objectForKey:dir];
            [self enterRoom:nk];
            if([dir isEqualToString:@"E"])[G setObject:@(OX+TS*.8f) forKey:@"x"];
            if([dir isEqualToString:@"W"])[G setObject:@(OX+RW-TS*.8f) forKey:@"x"];
            if([dir isEqualToString:@"S"])[G setObject:@(OY+TS*.8f) forKey:@"y"];
            if([dir isEqualToString:@"N"])[G setObject:@(OY+RH-TS*.8f) forKey:@"y"];
        }
    }
}

/* ============ 渲染辅助 ============ */
- (void)addBtn:(CGRect)r key:(NSString *)key{
    [btnRects addObject:[NSDictionary dictionaryWithObjectsAndKeys:
        [NSValue valueWithCGRect:r],@"rect",key,@"key",nil]];
}
- (void)btn:(CGFloat)x y:(CGFloat)y w:(CGFloat)w h:(CGFloat)h label:(NSString *)s key:(NSString *)key hi:(BOOL)hi{
    CGContextRef c=UIGraphicsGetCurrentContext();
    woodPanel(c,x,y,w,h,hi);
    drawText(c,s,x+w/2,y+h/2-8,hi?16:14,hi?[UIColor colorWithRed:1 green:.95 blue:.77 alpha:1]:SKC(0xf9f8d2),NSTextAlignmentCenter,YES);
    [self addBtn:CGRectMake(x,y,w,h) key:key];
}
- (void)torch:(CGContextRef)c x:(CGFloat)x y:(CGFloat)y col:(unsigned int)col s:(CGFloat)s{
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGFloat comps[]={1,.74,.28,.30,1,.55,.12,0};
    CGFloat locs[]={0,1};
    CGGradientRef gr=CGGradientCreateWithColorComponents(cs,comps,locs,2);
    CGContextDrawRadialGradient(c,gr,CGPointMake(x,y-8),2,CGPointMake(x,y-8),TS*1.5,0);
    CGGradientRelease(gr);CGColorSpaceRelease(cs);
    fillRect(c,x-2,y-4,4,12,SKC(0x6e4420));
    fillRect(c,x-3,y-10,6,7,SKC(col));fillRect(c,x-2,y-13,4,4,SKC(0xfff2a8));
}
- (void)drawRoom:(CGContextRef)c{
    NSMutableDictionary *map=[G objectForKey:@"map"];
    unsigned int ca=I([map objectForKey:@"ca"]),cb=I([map objectForKey:@"cb"]),moss=I([map objectForKey:@"moss"]);
    fillRect(c,OX-8,OY-8,RW+16,RH+16,SKC(I([map objectForKey:@"wall"])));
    for(int j=0;j<9;j++)for(int i=0;i<13;i++){
        CGFloat x=OX+i*TS,y=OY+j*TS;
        fillRect(c,x,y,TS,TS,SKC(((i+j)%2==0)?ca:cb));
        fillRect(c,x,y,TS,1,[UIColor colorWithWhite:0 alpha:.10]);
    }
    for(int i=0;i<13;i++){
        fillRect(c,OX+i*TS,OY-8,TS-1,8,SKC(0x3a322a));fillRect(c,OX+i*TS,OY+RH,TS-1,8,SKC(0x3a322a));
        if(i%2==0){fillRect(c,OX+i*TS+2,OY-7,4,3,SKC(moss));fillRect(c,OX+i*TS+10,OY+RH+2,4,3,SKC(moss));}
    }
    for(int j=0;j<9;j++){
        fillRect(c,OX-8,OY+j*TS,8,TS-1,SKC(0x3a322a));fillRect(c,OX+RW,OY+j*TS,8,TS-1,SKC(0x3a322a));
        if(j%3==0){fillRect(c,OX-6,OY+j*TS+4,3,4,SKC(moss));fillRect(c,OX+RW+3,OY+j*TS+8,3,4,SKC(moss));}
    }
    NSDictionary *cell=[self cell],*doors=[cell objectForKey:@"doors"];
    BOOL open=[G boolForKey:@"doorOpen"];
    for(int d=0;d<4;d++){
        NSString *dn=SKDirName[d];if(![doors objectForKey:dn])continue;
        BOOL has=open;
        if(d==0)fillRect(c,OX+RW/2-TS*.65f,OY-8,TS*1.3f,8,SKC(has?0x123b34:0xa86b2c));
        if(d==2)fillRect(c,OX+RW/2-TS*.65f,OY+RH,TS*1.3f,8,SKC(has?0x123b34:0xa86b2c));
        if(d==3)fillRect(c,OX-8,OY+RH/2-TS*.65f,8,TS*1.3f,SKC(has?0x123b34:0xa86b2c));
        if(d==1)fillRect(c,OX+RW,OY+RH/2-TS*.65f,8,TS*1.3f,SKC(has?0x123b34:0xa86b2c));
    }
    CGFloat t=[[NSNumber numberWithDouble:F([G objectForKey:@"time"])] floatValue];
    [self torch:c x:OX+TS y:OY+TS col:I([map objectForKey:@"torch"]) s:t];
    [self torch:c x:OX+RW-TS y:OY+TS col:I([map objectForKey:@"torch"]) s:t+1];
    [self torch:c x:OX+TS y:OY+RH-TS col:I([map objectForKey:@"torch"]) s:t+2];
    [self torch:c x:OX+RW-TS y:OY+RH-TS col:I([map objectForKey:@"torch"]) s:t+3];
    for(NSDictionary *bl in [G objectForKey:@"blocks"]){
        CGFloat bx=F([bl objectForKey:@"x"]),by=F([bl objectForKey:@"y"]),bw=F([bl objectForKey:@"w"]);
        fillRect(c,bx,by,bw,bw,SKC(0x7a4c24));fillRect(c,bx+2,by+2,bw-4,bw-4,SKC(0xb87938));
        CGContextSetStrokeColorWithColor(c,SKC(0x4d2d14).CGColor);CGContextSetLineWidth(c,2);
        CGContextBeginPath(c);CGContextMoveToPoint(c,bx+3,by+3);CGContextAddLineToPoint(c,bx+bw-3,by+bw-3);
        CGContextMoveToPoint(c,bx+bw-3,by+3);CGContextAddLineToPoint(c,bx+3,by+bw-3);CGContextStrokePath(c);
    }
    for(NSDictionary *np in [G objectForKey:@"npcs"]){
        NSString *ty=[np objectForKey:@"type"];
        [self drawSprite:([ty isEqualToString:@"shop"]?"shopkeeper":"statue") x:F([np objectForKey:@"x"])-14 y:F([np objectForKey:@"y"])-16 scale:2 in:c];
        drawText(c,[np objectForKey:@"name"],F([np objectForKey:@"x"]),F([np objectForKey:@"y"])-32,10,SKC(0xf9e06b),NSTextAlignmentCenter,YES);
    }
    for(NSDictionary *cs in [G objectForKey:@"chests"]){
        if(![cs boolForKey:@"opened"]){
            [self drawSprite:"chest" x:F([cs objectForKey:@"x"])-14 y:F([cs objectForKey:@"y"])-14 scale:2 in:c];
            if([cs boolForKey:@"big"])drawText(c,@"宝箱",F([cs objectForKey:@"x"]),F([cs objectForKey:@"y"])-30,10,SKC(0xf0b12b),NSTextAlignmentCenter,YES);
        }else fillRect(c,F([cs objectForKey:@"x"])-12,F([cs objectForKey:@"y"])-4,24,10,SKC(0x3a2418));
    }
    NSDictionary *portal=[G objectForKey:@"portal"];
    if(portal){
        CGFloat px=F([portal objectForKey:@"x"]),py=F([portal objectForKey:@"y"]);
        fillOval(c,px,py,20,[UIColor colorWithRed:.13 green:.59 blue:.95 alpha:.35],1);
        fillOval(c,px,py,11,SKC(0x7ef5ff),.6);fillOval(c,px,py,8,SKC(0x0e1a2b),.55);
        drawText(c,@"传送门",px,py-30,10,SKC(0x7ef5ff),NSTextAlignmentCenter,YES);
    }
    for(NSDictionary *dr in [G objectForKey:@"drops"]){
        CGFloat dx=F([dr objectForKey:@"x"]),dy=F([dr objectForKey:@"y"])+sinf(t*5)*2;
        NSString *k=[dr objectForKey:@"k"];
        if([k isEqualToString:@"coin"]){fillOval(c,dx,dy,5,SKC(0xf0b12b),1);fillRect(c,dx-1,dy-4,2,8,SKC(0xc5934b));}
        else if([k isEqualToString:@"mp"])[self drawSprite:"gem" x:dx-5 y:dy-5 scale:1 in:c];
        else if([k isEqualToString:@"hp"])[self drawSprite:"heart" x:dx-5 y:dy-5 scale:1 in:c];
        else if([k isEqualToString:@"weapon"]){
            NSDictionary *w=[dr objectForKey:@"w"];unsigned int rc=SKRare[I([w objectForKey:@"r"])];
            fillRect(c,dx-13,dy-10,26,20,SKC(0x2b1a10));fillRect(c,dx-11,dy-8,22,16,SKC(rc));
            drawText(c,SKRareName[I([w objectForKey:@"r"])],dx,dy-6,11,SKC(0x1a1210),NSTextAlignmentCenter,NO);
        }
    }
    for(NSMutableDictionary *e in [G objectForKey:@"enemies"]){
        CGFloat ex=F([e objectForKey:@"x"]),ey=F([e objectForKey:@"y"]),r=F([e objectForKey:@"r"]);
        BOOL boss=[[e objectForKey:@"type"] isEqualToString:@"boss"];
        fillOval(c,ex,ey+r*.6,r,[UIColor colorWithWhite:0 alpha:.35],.4);
        [self drawSprite:[[e objectForKey:@"spr"] UTF8String] x:ex-(boss?18:14) y:ey-(boss?20:16) scale:boss?2:2 in:c];
        CGFloat bw=boss?64:24,bh=4,by=ey-(boss?34:22);
        fillRect(c,ex-bw/2-1,by-1,bw+2,bh+2,SKC(0x1a1210));
        fillRect(c,ex-bw/2,by,bw*CLAMP(F([e objectForKey:@"hp"])/F([e objectForKey:@"maxHp"]),0,1),bh,SKC(I([e objectForKey:@"col"])));
        if(boss)drawText(c,[e objectForKey:@"name"],ex,ey-46,11,SKC(0xf9e06b),NSTextAlignmentCenter,YES);
    }
    [self drawSprite:"cat" x:F([G objectForKey:@"px"])-12 y:F([G objectForKey:@"py"])-12 scale:2 in:c];
    if(F([G objectForKey:@"shieldT"])>0)ringOval(c,F([G objectForKey:@"x"]),F([G objectForKey:@"y"]),19,SKC(0xf9e06b),nil,2);
    if(F([G objectForKey:@"hurtT"])>0&&((int)(F([G objectForKey:@"hurtT"])*16))%2==0)CGContextSetAlpha(c,.45f);
    const SKHero *h=&SKHeroes[heroIdx];
    [self drawSprite:h->id x:F([G objectForKey:@"x"])-14 y:F([G objectForKey:@"y"])-16 scale:2 in:c];
    CGContextSetAlpha(c,1);
    NSMutableArray *wep=[G objectForKey:@"wep"];
    if(I([G objectForKey:@"wi"])<(int)wep.count&&[wep objectAtIndex:I([G objectForKey:@"wi"])]!=[NSNull null]){
        NSDictionary *w=[wep objectAtIndex:I([G objectForKey:@"wi"])];
        CGFloat a=F([G objectForKey:@"face"]);
        CGContextSaveGState(c);
        CGContextTranslateCTM(c,F([G objectForKey:@"x"])+cosf(a)*10,F([G objectForKey:@"y"])+sinf(a)*10);
        CGContextRotateCTM(c,a);
        fillRect(c,0,-2,[[w objectForKey:@"k"] isEqualToString:@"melee"]?18:12,4,SKC(SKRare[I([w objectForKey:@"r"])]));
        CGContextRestoreGState(c);
    }
    for(NSDictionary *bu in [G objectForKey:@"bullets"]){
        CGFloat bx=F([bu objectForKey:@"x"]),by=F([bu objectForKey:@"y"]),br=F([bu objectForKey:@"r"]);
        fillOval(c,bx,by,br+1,SKC(0x1a1210),1);fillOval(c,bx,by,br,SKC(I([bu objectForKey:@"col"])),1);
        fillRect(c,bx-1,by-1,2,2,[UIColor whiteColor]);
    }
    for(NSDictionary *p in [G objectForKey:@"parts"])fillRect(c,F([p objectForKey:@"x"]),F([p objectForKey:@"y"]),3,3,SKC(I([p objectForKey:@"col"])));
    for(NSDictionary *f in [G objectForKey:@"floats"])
        drawText(c,[f objectForKey:@"s"],F([f objectForKey:@"x"]),F([f objectForKey:@"y"]),11,SKC(I([f objectForKey:@"col"])),NSTextAlignmentCenter,YES);
}
- (void)hud:(CGContextRef)c{
    CGFloat top=8,left=8,bw=MIN(132,W*.42f),bh=54;
    woodPanel(c,left,top,bw,bh,YES);
    const char *icons[]={"heart","shield","gem"};
    unsigned int cols[]={0xe53935,0xb0b0b0,0x2196f3};
    NSString *keys[]={@"hp",@"armor",@"mp"};
    NSString *maxs[]={@"maxHp",@"maxArmor",@"maxMp"};
    for(int i=0;i<3;i++){
        CGFloat ry=top+6+i*16;
        [self drawSprite:icons[i] x:left+6 y:ry+1 scale:1 in:c];
        fillRect(c,left+18,ry+3,bw-46,9,SKC(0x1e140e));
        fillRect(c,left+19,ry+4,MAX(0,(bw-48)*CLAMP(F([G objectForKey:keys[i]])/F([G objectForKey:maxs[i]]),0,1)),7,SKC(cols[i]));
        drawText(c,[NSString stringWithFormat:@"%d/%d",I([G objectForKey:keys[i]]),I([G objectForKey:maxs[i]])],left+bw-6,ry,10,[UIColor whiteColor],NSTextAlignmentRight,YES);
    }
    [self drawSprite:"gem" x:W-80 y:10 scale:1 in:c];
    drawText(c,[NSString stringWithFormat:@"%d",I([G objectForKey:@"gold"])],W-60,10,14,SKC(0xf0b12b),NSTextAlignmentLeft,YES);
    woodPanel(c,W-38,6,30,30,YES);
    drawText(c,@"||",W-23,10,15,SKC(0xf9f8d2),NSTextAlignmentCenter,YES);
    [self addBtn:CGRectMake(W-38,6,30,30) key:@"pause"];
    CGFloat ms=8,mx=W-48,my=44;
    NSDictionary *map=[G objectForKey:@"map"];
    for(int gy=0;gy<5;gy++)for(int gx=0;gx<5;gx++){
        NSDictionary *rc=[[map objectForKey:@"cells"] objectForKey:[NSString stringWithFormat:@"%d,%d",gx,gy]];
        if(!rc||![rc boolForKey:@"seen"])continue;
        unsigned int col=0x4a5560;
        NSString *cur=[G objectForKey:@"cur"];
        if(I([rc objectForKey:@"x"])==I([[[map objectForKey:@"cells"] objectForKey:cur] objectForKey:@"x"])&&
           I([rc objectForKey:@"y"])==I([[[map objectForKey:@"cells"] objectForKey:cur] objectForKey:@"y"]))col=0xffffff;
        else{
            NSString *tp=[rc objectForKey:@"type"];
            if([tp isEqualToString:@"start"])col=0x4caf50;
            else if([tp isEqualToString:@"treasure"])col=0xf0b12b;
            else if([tp isEqualToString:@"special"])col=0xf9e06b;
            else if([tp isEqualToString:@"boss"])col=0x9c27b0;
            else if([tp isEqualToString:@"portal"])col=0x2196f3;
        }
        fillRect(c,mx+gx*ms,my+gy*ms,ms-1,ms-1,SKC(col));
    }
    drawText(c,[NSString stringWithFormat:@"%d-%d",I([map objectForKey:@"floor"]),[[G objectForKey:@"cur"] isEqualToString:@"2,2"]?1:2],W-24,my+5*ms+4,13,[UIColor whiteColor],NSTextAlignmentCenter,YES);
    NSMutableArray *wep=[G objectForKey:@"wep"];
    for(int wi=0;wi<2&&wi<(int)wep.count;wi++){
        if([wep objectAtIndex:wi]==[NSNull null])continue;
        NSDictionary *w=[wep objectAtIndex:wi];
        CGFloat bx=8+wi*100,wy=66;
        woodPanel(c,bx,wy-2,96,20,wi==I([G objectForKey:@"wi"]));
        fillRect(c,bx+4,wy+2,4,12,SKC(SKRare[I([w objectForKey:@"r"])]));
        drawText(c,[w objectForKey:@"name"],bx+12,wy+1,10,wi==I([G objectForKey:@"wi"])?[UIColor whiteColor]:SKC(0xb0b0b0),NSTextAlignmentLeft,YES);
    }
    CGFloat jx=64,jy=H-64;
    ringOval(c,jx,jy,34,[UIColor colorWithWhite:1 alpha:.48],[UIColor colorWithRed:.84 green:.89 blue:.87 alpha:.24],2);
    ringOval(c,jx+joyX*20,jy+joyY*20,14,[UIColor whiteColor],[UIColor colorWithWhite:1 alpha:.82],1);
    if([ST isEqualToString:@"PLAY"]&&aimHold){
        ringOval(c,aimX,aimY,11,[UIColor colorWithWhite:1 alpha:.75],nil,2);
        CGContextSetStrokeColorWithColor(c,[UIColor colorWithWhite:1 alpha:.75].CGColor);CGContextSetLineWidth(c,2);
        CGContextBeginPath(c);
        CGContextMoveToPoint(c,aimX-17,aimY);CGContextAddLineToPoint(c,aimX-6,aimY);
        CGContextMoveToPoint(c,aimX+6,aimY);CGContextAddLineToPoint(c,aimX+17,aimY);
        CGContextMoveToPoint(c,aimX,aimY-17);CGContextAddLineToPoint(c,aimX,aimY-6);
        CGContextMoveToPoint(c,aimX,aimY+6);CGContextAddLineToPoint(c,aimX,aimY+17);
        CGContextStrokePath(c);
    }
    CGFloat ax=W-54,ay=H-56,sx=W-116,sy=H-40,wx2=W-86,wy2=H-108;
    UIColor *bl=[UIColor colorWithWhite:1 alpha:.55],*bg=[UIColor colorWithRed:.84 green:.89 blue:.87 alpha:.28];
    ringOval(c,ax,ay,34,bl,bg,2);ringOval(c,ax,ay,13,[UIColor colorWithWhite:1 alpha:.75],nil,2);
    CGContextSetStrokeColorWithColor(c,[UIColor colorWithWhite:1 alpha:.7].CGColor);CGContextSetLineWidth(c,2);
    CGContextBeginPath(c);
    CGContextMoveToPoint(c,ax-19,ay);CGContextAddLineToPoint(c,ax-9,ay);
    CGContextMoveToPoint(c,ax+9,ay);CGContextAddLineToPoint(c,ax+19,ay);
    CGContextMoveToPoint(c,ax,ay-19);CGContextAddLineToPoint(c,ax,ay-9);
    CGContextMoveToPoint(c,ax,ay+9);CGContextAddLineToPoint(c,ax,ay+19);
    CGContextStrokePath(c);
    ringOval(c,sx,sy,23,[UIColor colorWithRed:.62 green:.85 blue:1 alpha:1],[UIColor colorWithRed:.13 green:.59 blue:.95 alpha:.48],2);
    [self drawSprite:"bolt" x:sx-8 y:sy-8 scale:2 in:c];
    ringOval(c,wx2,wy2,18,bl,bg,2);drawText(c,@"换",wx2,wy2-6,11,[UIColor whiteColor],NSTextAlignmentCenter,YES);
    BOOL has=NO;
    NSMutableArray *all=[NSMutableArray array];
    [all addObjectsFromArray:[G objectForKey:@"chests"]];[all addObjectsFromArray:[G objectForKey:@"npcs"]];
    for(NSDictionary *o in all) if(DIST(F([G objectForKey:@"x"]),F([G objectForKey:@"y"]),F([o objectForKey:@"x"]),F([o objectForKey:@"y"]))<40&&![o boolForKey:@"opened"]&&![o boolForKey:@"used"])has=YES;
    if(has){woodPanel(c,W-156,H-96,42,34,YES);drawText(c,@"互动",W-135,H-86,10,[UIColor whiteColor],NSTextAlignmentCenter,YES);
        [self addBtn:CGRectMake(W-156,H-96,42,34) key:@"use"];}
    [self addBtn:CGRectMake(jx-48,jy-48,96,96) key:@"joy"];
    [self addBtn:CGRectMake(ax-36,ay-36,72,72) key:@"A"];
    [self addBtn:CGRectMake(sx-25,sy-25,50,50) key:@"S"];
    [self addBtn:CGRectMake(wx2-20,wy2-20,40,40) key:@"W"];
}

/* ============ 各界面渲染 ============ */
- (void)bgFloor:(CGContextRef)c a:(unsigned int)a b:(unsigned int)b{
    for(int j=0;j<H;j+=TS)for(int i=0;i<W;i+=TS)
        fillRect(c,i,j,TS,TS,SKC(((i/TS+j/TS)%2==0)?a:b));
}
- (void)renderMenu:(CGContextRef)c{
    [self bgFloor:c a:0x101b22 b:0x13222a];
    for(int i=0;i<6;i++)[self torch:c x:40+i*(W-80)/5 y:40+(i%2)*20 col:0xff9a2e s:menuT+i];
    fillRect(c,0,0,W,H,[UIColor colorWithWhite:0 alpha:.55]);
    drawText(c,@"元 气 地 牢",W/2,H*.16f,MIN(40,W*.09f),SKC(0xf0b12b),NSTextAlignmentCenter,YES);
    drawText(c,@"SOUL  DUNGEON",W/2,H*.16f+44,12,SKC(0x51adc2),NSTextAlignmentCenter,YES);
    CGFloat bw=MIN(190,W*.6f),bx=(W-bw)/2,by=H*.36f,bh=38,gap=10;
    [self btn:bx y:by w:bw h:bh label:@"开始冒险" key:@"new" hi:YES];
    [self btn:bx y:by+(bh+gap) w:bw h:bh label:@"选择角色" key:@"hero" hi:NO];
    [self btn:bx y:by+(bh+gap)*2 w:bw h:bh label:(sfxOn?@"音效 开":@"音效 关") key:@"sfx" hi:NO];
    [self btn:bx y:by+(bh+gap)*3 w:bw h:bh label:(autoAim?@"自动瞄准 开":@"自动瞄准 关") key:@"aim" hi:NO];
    int gem=(int)[defs integerForKey:@"gem"],best=(int)[defs integerForKey:@"best"],bf=(int)[defs integerForKey:@"bestFloor"];
    drawText(c,[NSString stringWithFormat:@"宝石 %d   最高分 %d   最深层 %d",gem,best,bf],W/2,H-26,11,SKC(0xf9f8d2),NSTextAlignmentCenter,YES);
}
- (void)renderHero:(CGContextRef)c{
    [self bgFloor:c a:0x241815 b:0x2b1c18];
    drawText(c,@"选择角色",W/2,12,20,[UIColor whiteColor],NSTextAlignmentCenter,YES);
    [self drawSprite:"gem" x:W-72 y:14 scale:1 in:c];
    drawText(c,[NSString stringWithFormat:@"%ld",(long)[defs integerForKey:@"gem"]],W-54,14,13,SKC(0x3fd0f0),NSTextAlignmentLeft,YES);
    int n=SKHeroCount,cw=MIN(84,(W-40)/n),sx=(W-cw*n)/2,sy=56;
    for(int i=0;i<n;i++){
        CGFloat x=sx+i*cw,y=sy+(i==heroIdx?-4:0);
        woodPanel(c,x,y,cw-8,86,i==heroIdx);
        const SKHero *h=&SKHeroes[i];
        [self drawSprite:h->id x:x+(cw-8-29)/2 y:y+8 scale:2 in:c];
        drawText(c,[NSString stringWithUTF8String:h->name],x+(cw-8)/2,y+42,12,SKC(h->col),NSTextAlignmentCenter,YES);
        drawText(c,[NSString stringWithFormat:@"♥%d 甲%d",h->hp,h->armor],x+(cw-8)/2,y+60,9,[UIColor whiteColor],NSTextAlignmentCenter,YES);
        [self addBtn:CGRectMake(x,y,cw-8,86) key:[NSString stringWithFormat:@"hero%d",i]];
    }
    const SKHero *h=&SKHeroes[heroIdx];
    CGFloat px=24,py=158,pw=W-48,ph=MIN(100,H-py-64);
    woodPanel(c,px,py,pw,ph,YES);
    drawText(c,[NSString stringWithFormat:@"%s  ·  %s",h->name,h->skill],px+12,py+10,15,SKC(0xf9e06b),NSTextAlignmentLeft,YES);
    drawText(c,[NSString stringWithUTF8String:h->sd],px+12,py+32,11,SKC(0xf9f8d2),NSTextAlignmentLeft,YES);
    const char *bname[]={"生命","护甲","能量","暴击"};
    int bval[]={h->hp,h->armor,h->mp,h->crit},bmax[]={7,9,260,10};
    unsigned int bcol[]={0xe53935,0xb0b0b0,0x2196f3,0xf9e06b};
    for(int b=0;b<4;b++){
        CGFloat yy=py+52+b*13;
        drawText(c,[NSString stringWithUTF8String:bname[b]],px+12,yy,10,[UIColor whiteColor],NSTextAlignmentLeft,YES);
        fillRect(c,px+54,yy+2,pw-110,8,SKC(0x1e140e));
        fillRect(c,px+55,yy+3,(pw-112)*bval[b]/bmax[b],6,SKC(bcol[b]));
        drawText(c,[NSString stringWithFormat:@"%d",bval[b]],px+pw-12,yy,10,[UIColor whiteColor],NSTextAlignmentRight,YES);
    }
    [self btn:W/2-70 y:H-48 w:140 h:34 label:@"出发" key:@"start" hi:YES];
    [self btn:12 y:H-48 w:66 h:34 label:@"返回" key:@"menu" hi:NO];
}
- (void)renderLobby:(CGContextRef)c{
    [self bgFloor:c a:0x3a2418 b:0x432b1d];
    drawText(c,@"骑士之家",W/2,8,18,[UIColor whiteColor],NSTextAlignmentCenter,YES);
    [self drawSprite:"gem" x:W-72 y:10 scale:1 in:c];
    drawText(c,[NSString stringWithFormat:@"%ld",(long)[defs integerForKey:@"gem"]],W-54,10,13,SKC(0x3fd0f0),NSTextAlignmentLeft,YES);
    woodPanel(c,W/2-44,H/2-18,88,36,NO);
    [self drawSprite:"chest" x:W/2-16 y:H/2-30 scale:2 in:c];
    drawText(c,@"开局宝箱 · 点击获取武器",W/2,H/2+24,11,SKC(0xf0b12b),NSTextAlignmentCenter,YES);
    [self addBtn:CGRectMake(W/2-40,H/2-36,80,56) key:@"lobbyChest"];
    [self drawSprite:"cat" x:W/2-64 y:H/2+30 scale:2 in:c];
    woodPanel(c,W/2-34,44,68,46,YES);
    drawText(c,@"出发",W/2,58,16,SKC(0xf9e06b),NSTextAlignmentCenter,YES);
    [self addBtn:CGRectMake(W/2-34,44,68,46) key:@"go"];
    [self btn:12 y:H-46 w:72 h:34 label:@"返回" key:@"menu" hi:NO];
}
- (void)renderPause:(CGContextRef)c{
    [self drawRoom:c];[self hud:c];[btnRects removeAllObjects];
    fillRect(c,0,0,W,H,[UIColor colorWithWhite:0 alpha:.68]);
    CGFloat pw=MIN(220,W-40),ph=196,x=(W-pw)/2,y=(H-ph)/2;
    woodPanel(c,x,y,pw,ph,YES);
    drawText(c,@"暂停",W/2,y+12,20,SKC(0xf9e06b),NSTextAlignmentCenter,YES);
    [self btn:x+20 y:y+46 w:pw-40 h:32 label:@"继续游戏" key:@"resume" hi:YES];
    [self btn:x+20 y:y+84 w:pw-40 h:32 label:(sfxOn?@"音效 开":@"音效 关") key:@"sfx" hi:NO];
    [self btn:x+20 y:y+122 w:pw-40 h:32 label:(autoAim?@"自动瞄准 开":@"自动瞄准 关") key:@"aim" hi:NO];
    [self btn:x+20 y:y+160 w:pw-40 h:30 label:@"返回主菜单" key:@"menu" hi:NO];
}
- (void)renderChoice:(CGContextRef)c{
    [self drawRoom:c];[self hud:c];[btnRects removeAllObjects];
    fillRect(c,0,0,W,H,[UIColor colorWithWhite:0 alpha:.72]);
    drawText(c,@"选择天赋",W/2,16,22,SKC(0xf9e06b),NSTextAlignmentCenter,YES);
    NSArray *opts=[G objectForKey:@"choice"];
    int n=(int)opts.count,cw=MIN(118,(W-32)/MAX(1,n)),sx=(W-cw*n)/2,y=62;
    for(int i=0;i<n;i++){
        const SKTalent *t=&SKTalents[[[opts objectAtIndex:i] intValue]];
        CGFloat x=sx+i*cw;
        woodPanel(c,x,y,cw-8,150,YES);
        drawText(c,@"★",x+(cw-8)/2,y+14,22,SKC(0xf0b12b),NSTextAlignmentCenter,YES);
        drawText(c,[NSString stringWithUTF8String:t->name],x+(cw-8)/2,y+48,13,[UIColor whiteColor],NSTextAlignmentCenter,YES);
        drawText(c,[NSString stringWithUTF8String:t->desc],x+(cw-8)/2,y+78,10,SKC(0xf9f8d2),NSTextAlignmentCenter,YES);
        [self addBtn:CGRectMake(x,y,cw-8,150) key:[NSString stringWithFormat:@"talent%d",i]];
    }
    drawText(c,[NSString stringWithFormat:@"第 %d 层 · %@",I([G objectForKey:@"floor"]),[[G objectForKey:@"map"] objectForKey:@"biomeName"]],W/2,H-32,12,SKC(0x51adc2),NSTextAlignmentCenter,YES);
}
- (void)renderResult:(CGContextRef)c{
    [self bgFloor:c a:0x101b22 b:0x13222a];
    fillRect(c,0,0,W,H,[UIColor colorWithWhite:0 alpha:.55]);
    NSString *why=[G objectForKey:@"endReason"];
    drawText(c,why,W/2,H*.16f,24,[why rangeOfString:@"通关"].location!=NSNotFound?SKC(0xf9e06b):SKC(0xe53935),NSTextAlignmentCenter,YES);
    CGFloat pw=MIN(240,W-40),x=(W-pw)/2,y=H*.34f;
    woodPanel(c,x,y,pw,116,YES);
    NSArray *lines=[NSArray arrayWithObjects:
        [NSString stringWithFormat:@"得分 %d",I([G objectForKey:@"score"])],
        [NSString stringWithFormat:@"击杀 %d",I([G objectForKey:@"kills"])],
        [NSString stringWithFormat:@"到达 %d 层",I([G objectForKey:@"floor"])],
        [NSString stringWithFormat:@"获得金币 %d",I([G objectForKey:@"gold"])],
        [NSString stringWithFormat:@"历史最高 %ld",(long)[defs integerForKey:@"best"]],nil];
    for(int i=0;i<lines.count;i++)drawText(c,[lines objectAtIndex:i],x+18,y+12+i*20,13,[UIColor whiteColor],NSTextAlignmentLeft,YES);
    [self btn:W/2-80 y:H-52 w:160 h:36 label:@"再来一局" key:@"new" hi:YES];
}
- (void)render:(CGContextRef)c size:(CGSize)sz{
    NSAutoreleasePool *pool=[[NSAutoreleasePool alloc] init];
    [self layoutForSize:sz];
    CGContextSaveGState(c);
    CGContextScaleCTM(c,ZL,ZL);
    [btnRects removeAllObjects];
    fillRect(c,0,0,W,H,SKC(0x0a0d10));
    if(shake>0)CGContextTranslateCTM(c,RND(-shake,shake),RND(-shake,shake));
    if([ST isEqualToString:@"MENU"])[self renderMenu:c];
    else if([ST isEqualToString:@"HERO"])[self renderHero:c];
    else if([ST isEqualToString:@"LOBBY"])[self renderLobby:c];
    else if([ST isEqualToString:@"RESULT"])[self renderResult:c];
    else if([ST isEqualToString:@"PAUSE"])[self renderPause:c];
    else if([ST isEqualToString:@"CHOICE"])[self renderChoice:c];
    else{[self drawRoom:c];[self hud:c];}
    if(flash>0)fillRect(c,0,0,W,H,[UIColor colorWithRed:1 green:.23 blue:.16 alpha:flash*.5f]);
    CGContextRestoreGState(c);
    [pool release];
}

/* ============ 交互 ============ */
- (void)act:(NSString *)key{
    if(!key)return;
    if([key isEqualToString:@"sfx"]){sfxOn=!sfxOn;[defs setBool:sfxOn forKey:@"sfx"];[defs synchronize];return;}
    if([key isEqualToString:@"aim"]){autoAim=!autoAim;[defs setBool:autoAim forKey:@"autoAim"];[defs synchronize];return;}
    if([key isEqualToString:@"menu"]){ST=@"MENU";[G release];G=nil;return;}
    if([key isEqualToString:@"new"]){[self newGame];return;}
    if([key isEqualToString:@"hero"]){ST=@"HERO";return;}
    if([key isEqualToString:@"start"]){[self newGame];ST=@"LOBBY";return;}
    if([key isEqualToString:@"lobbyChest"]){
        if(![G boolForKey:@"gotChest"]){
            [G setObject:@YES forKey:@"gotChest"];
            NSMutableArray *wep=[G objectForKey:@"wep"];
            NSDictionary *w=[self randWeapon:2];
            if(wep.count<2)[wep addObject:w];else [wep replaceObjectAtIndex:1 withObject:w];
        }
        return;
    }
    if([key isEqualToString:@"go"]){ST=@"PLAY";[self enterRoom:[[G objectForKey:@"map"] objectForKey:@"cur"]];return;}
    if([key isEqualToString:@"pause"]){ST=@"PAUSE";return;}
    if([key isEqualToString:@"resume"]){ST=@"PLAY";return;}
    if([key isEqualToString:@"use"]){[self interact];return;}
    if([key isEqualToString:@"W"]){[self swapWeapon];return;}
    if([key isEqualToString:@"A"]){btnA=YES;return;}
    if([key isEqualToString:@"S"]){btnS=YES;return;}
    if([key hasPrefix:@"hero"]){heroIdx=[[key substringFromIndex:4] intValue];[defs setInteger:heroIdx forKey:@"hero"];[defs synchronize];return;}
    if([key hasPrefix:@"talent"]){[self applyTalent:[[key substringFromIndex:6] intValue]];return;}
}
- (void)press:(NSString *)key{
    if([key isEqualToString:@"A"]||[key isEqualToString:@"S"]||[key isEqualToString:@"W"]||[key isEqualToString:@"use"]){
        [self act:key];return;
    }
    if([key isEqualToString:@"pause"]){
        if([ST isEqualToString:@"PLAY"])ST=@"PAUSE";
        else if([ST isEqualToString:@"PAUSE"])ST=@"PLAY";
        return;
    }
    [self act:key];
}
- (void)tap:(CGPoint)p{
    for(int i=(int)btnRects.count-1;i>=0;i--){
        NSDictionary *b=[btnRects objectAtIndex:i];
        CGRect r=[[b objectForKey:@"rect"] CGRectValue];
        if(CGRectContainsPoint(r,p)){
            NSString *key=[b objectForKey:@"key"];
            if([key isEqualToString:@"joy"]){
                CGFloat jx=64,jy=H-64;
                [self setJoyX:(p.x-jx)/20.0f y:(p.y-jy)/20.0f];
            }else [self act:key];
            return;
        }
    }
}
@end
