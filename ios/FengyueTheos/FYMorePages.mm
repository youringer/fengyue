#import "FYMorePages.h"
#import "FYTheme.h"
#import "FYDialog.h"
#import "FYTopBarView.h"
#import "FYNetwork.h"
#import "FYOfflineStore.h"
#import "FYViewControllers.h"
#import "FYCategoryVC.h"
#import "FYStatsVC.h"
#import "FYAIReaderVC.h"
#import "FYExtraPages.h"
#import "FYOfflineBooksVC.h"
#import <QuartzCore/QuartzCore.h>


// 对齐 fqapp 二三四五级页面与菜单：全自绘、统一顶栏返回、无系统原生控件
static UIView *FYMoreHeader(NSString *title, CGFloat width)
{
    UIView *v = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, width, 28)] autorelease];
    v.backgroundColor = [FYTheme canvas];
    UIView *bar = [[[UIView alloc] initWithFrame:CGRectMake(12, 8, 3, 12)] autorelease];
    bar.backgroundColor = [FYTheme accent];
    bar.layer.cornerRadius = 1.5;
    [v addSubview:bar];
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectMake(22, 4, width - 34, 20)] autorelease];
    l.text = title;
    l.font = [UIFont boldSystemFontOfSize:13];
    l.textColor = [FYTheme inkSub];
    l.backgroundColor = [UIColor clearColor];
    [v addSubview:l];
    return v;
}
static void FYMoreStyle(UITableViewController *vc)
{
    vc.view.backgroundColor = [FYTheme canvas];
    vc.tableView.backgroundColor = [FYTheme canvas];
    vc.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    vc.tableView.rowHeight = 46;
}
static NSString *FYMoreStr(id v, NSString *def) { return [v isKindOfClass:[NSString class]] ? v : (def ?: @""); }
@interface FYThemeVC : UIViewController
- (void)rebuildThemeUI;
@end

#pragma mark - 设置总页（fqapp settings_page / settings_category_page）

@implementation FYSettingsVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"设置";
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    FYMoreStyle(self);
}
- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    [FYTopBarView installOn:self];
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s
{
    return s == 0 ? 5 : (s == 1 ? 5 : 2);
}
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s { return 28; }
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s
{
    NSArray *ts = [NSArray arrayWithObjects:@"阅读与界面", @"服务与数据", @"关于", nil];
    return FYMoreHeader([ts objectAtIndex:s], tv.bounds.size.width);
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fysettingcell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSString *t = @"", *sub = @"";
    if (ip.section == 0) {
        if (ip.row == 0) { t = @"阅读偏好"; sub = [NSString stringWithFormat:@"字号 %ld · 行距 %.1f",
            (long)[FYTheme fontSize], [FYTheme lineSpacing]]; }
        else if (ip.row == 1) { t = @"外观主题"; sub = [NSString stringWithFormat:@"当前：%@",
            [[NSArray arrayWithObjects:@"纸白", @"夜间", @"护眼", @"绿色", nil] objectAtIndex:MIN(3, MAX(0, [FYTheme readTheme]))]]; }
        else if (ip.row == 2) { t = @"书架与分组"; sub = @"管理分组、筛选与视图"; }
        else if (ip.row == 3) { t = @"文本替换"; sub = @"自定义敏感词/错字替换"; }
        else { t = @"AI 阅读设置"; sub = @"提示词 / 用量 / 缓存 / 反馈"; }
    } else if (ip.section == 1) {
        if (ip.row == 0) { t = @"接口服务"; sub = @"307 落地缓存与连接测试"; }
        else if (ip.row == 1) { t = @"备份与导入"; sub = @"书架 / 进度 / 分组"; }
        else if (ip.row == 2) { t = @"元气地牢（复刻元气骑士）"; sub = @"在线安装原生版（IPA）/ 浏览器直接玩"; }
        else if (ip.row == 3) { t = @"离线缓存"; sub = [NSString stringWithFormat:@"%lu 本已缓存",
            (unsigned long)[FYOfflineStore offlineBookIds].count]; }
        else { t = @"数据管理"; sub = @"备份 / 导入 / 本地数据统计"; }
    } else {
        if (ip.row == 0) { t = @"关于枫阅"; sub = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleShortVersionString"]; }
        else { t = @"检查小更新"; sub = [NSString stringWithFormat:@"服务端热更新 v%ld · 无需重装", (long)[FYNetwork hotfixVersion]]; }
    }
    [c fySetTitle:t subtitle:sub accessory:YES];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.section == 0 && ip.row == 0) {
        FYReaderPrefsVC *v = [[FYReaderPrefsVC alloc] init];
        [self.navigationController pushViewController:v animated:YES]; [v release];
    } else if (ip.section == 0 && ip.row == 1) {
        FYThemeVC *v = [[FYThemeVC alloc] init];
        [self.navigationController pushViewController:v animated:YES]; [v release];
    } else if (ip.section == 0 && ip.row == 2) {
        FYShelfGroupsVC *v = [[FYShelfGroupsVC alloc] init];
        [self.navigationController pushViewController:v animated:YES]; [v release];
    } else if (ip.section == 0 && ip.row == 3) {
        FYTextReplaceVC *v = [[FYTextReplaceVC alloc] init];
        [self.navigationController pushViewController:v animated:YES]; [v release];
    } else if (ip.section == 0 && ip.row == 4) {
        FYAISettingsVC *v = [[FYAISettingsVC alloc] init];
        [self.navigationController pushViewController:v animated:YES]; [v release];
    } else if (ip.section == 1 && ip.row == 0) {
        FYServiceVC *v = [[FYServiceVC alloc] init];
        [self.navigationController pushViewController:v animated:YES]; [v release];
    } else if (ip.section == 1 && ip.row == 1) {
        [self performSelector:@selector(openBackup)];
    } else if (ip.section == 1 && ip.row == 2) {
        [self openGameSheet];
    } else if (ip.section == 1 && ip.row == 3) {
        FYOfflineBooksVC *v = [[FYOfflineBooksVC alloc] init];
        [self.navigationController pushViewController:v animated:YES]; [v release];
    } else if (ip.section == 1 && ip.row == 4) {
        FYDataManageVC *v = [[FYDataManageVC alloc] init];
        [self.navigationController pushViewController:v animated:YES]; [v release];
    } else if (ip.section == 2 && ip.row == 0) {
        FYAboutVC *v = [[FYAboutVC alloc] init];
        [self.navigationController pushViewController:v animated:YES]; [v release];
    } else {
        [FYNetwork fetchHotfixWithCompletion:^(NSDictionary *cfg, NSError *e) {
            if (e || !cfg) { [FYToast showInView:self.view text:@"检查失败，请稍后重试"]; return; }
            NSString *note = [cfg objectForKey:@"hotfix_note"] ?: @"";
            [FYToast showInView:self.view text:[NSString stringWithFormat:@"服务端小更新 v%ld 已生效%@",
                (long)[[cfg objectForKey:@"config_version"] integerValue], note.length ? [NSString stringWithFormat:@" · %@", note] : @""]];
        }];
    }
}
- (void)openBackup
{
    // 复用「我的」页的备份与导入逻辑（触发 FYProfileVC 的同名入口）
    for (UIViewController *vc in self.navigationController.viewControllers) {
        if ([vc isKindOfClass:[FYProfileVC class]]) {
            if ([vc respondsToSelector:@selector(backupShelf)]) [vc performSelector:@selector(backupShelf)];
            break;
        }
    }
}
// 复刻元气骑士的「元气地牢」：设置页直接提供 在线安装(IPA) / 下载 IPA / 网页版试玩
- (void)openGameSheet
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"元气地牢 · 复刻元气骑士"
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"在线安装（IPA）", @"下载 IPA", @"浏览器直接玩网页版", nil];
    s.tag = 7;
    [s showInView:self.view];
    [s release];
}
- (void)openGameURL:(NSString *)u
{
    NSURL *url = [NSURL URLWithString:u];
    if (url && [[UIApplication sharedApplication] canOpenURL:url]) {
        [[UIApplication sharedApplication] openURL:url];
    } else {
        [FYToast showInView:self.view text:@"无法打开链接，请检查网络"];
    }
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 1 && b < 4) {
        [FYTheme setReadTheme:b];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"FYReaderPrefsChanged" object:nil];
        [self.tableView reloadData];
    } else if (s.tag == 7) {
        NSString *base = [FYNetwork siteURL] ?: @"http://novel.148368.xyz";
        if ([base hasSuffix:@"/"]) base = [base substringToIndex:base.length - 1];
        // iOS7+ 的 itms-services 要求 manifest 走 https，统一升级（novel 会 307 到落地域名）
        if ([base hasPrefix:@"http://"]) base = [@"https://" stringByAppendingString:[base substringFromIndex:7]];
        if (b == 0) {
            NSString *man = [NSString stringWithFormat:@"%@/manifest-game.plist?v=1.0.2", base];
            NSString *enc = (NSString *)CFURLCreateStringByAddingPercentEscapes(
                kCFAllocatorDefault, (CFStringRef)man, NULL, CFSTR(":/?#[]@!$&'()*+,;="), kCFStringEncodingUTF8);
            [enc autorelease];
            [self openGameURL:[NSString stringWithFormat:@"itms-services://?action=download-manifest&url=%@", enc]];
        } else if (b == 1) {
            [self openGameURL:[NSString stringWithFormat:@"%@/ipa/SoulDungeon-v1.0.2.ipa", base]];
        } else if (b == 2) {
            [self openGameURL:[NSString stringWithFormat:@"%@/game", base]];
        }
    }
}
@end


#pragma mark - 外观主题（fqapp theme_page）：4 套阅读主题卡片，点击即生效并全局广播

@implementation FYThemeVC
- (id)init
{
    self = [super init];
    if (self) self.title = @"外观主题";
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    [self rebuildThemeUI];
}
- (void)rebuildThemeUI
{
    NSArray *oldSubs = self.view.subviews;
    for (NSUInteger vi = 0; vi < oldSubs.count; vi++) [[oldSubs objectAtIndex:vi] removeFromSuperview];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;
    UIScrollView *sv = [[[UIScrollView alloc] initWithFrame:CGRectMake(0, 44, vw, vh - 44)] autorelease];
    sv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    sv.backgroundColor = [FYTheme canvas];
    sv.alwaysBounceVertical = YES;
    [self.view addSubview:sv];

    NSArray *names = [NSArray arrayWithObjects:@"纸白", @"夜间", @"羊皮", @"护眼", nil];
    NSArray *descs = [NSArray arrayWithObjects:@"柔和米白，日间默认", @"深色护眼，弱光阅读", @"暖黄纸张，长时间读", @"淡绿背景，缓解疲劳", nil];
    UIColor *bgs[4] = {
        [UIColor colorWithRed:0xF4/255.0 green:0xF3/255.0 blue:0xEF/255.0 alpha:1],
        [UIColor colorWithRed:0x17/255.0 green:0x19/255.0 blue:0x1A/255.0 alpha:1],
        [UIColor colorWithRed:0xF3/255.0 green:0xE4/255.0 blue:0xC2/255.0 alpha:1],
        [UIColor colorWithRed:0xE8/255.0 green:0xF1/255.0 blue:0xDF/255.0 alpha:1]
    };
    UIColor *fgs[4] = {
        [UIColor colorWithRed:0x2B/255.0 green:0x2A/255.0 blue:0x27/255.0 alpha:1],
        [UIColor colorWithRed:0xF4/255.0 green:0xF4/255.0 blue:0xF5/255.0 alpha:1],
        [UIColor colorWithRed:0.32 green:0.26 blue:0.18 alpha:1],
        [UIColor colorWithRed:0.15 green:0.28 blue:0.15 alpha:1]
    };
    CGFloat pad = 12, gap = 10;
    CGFloat cw = (vw - pad * 2 - gap) / 2, ch = 132;
    for (int i = 0; i < 4; i++) {
        CGFloat x = pad + (i % 2) * (cw + gap);
        CGFloat y = 8 + (i / 2) * (ch + gap);
        UIButton *card = [UIButton buttonWithType:UIButtonTypeCustom];
        card.frame = CGRectMake(x, y, cw, ch);
        card.tag = 700 + i;
        card.backgroundColor = [FYTheme surface];
        card.layer.cornerRadius = 12;
        card.layer.masksToBounds = YES;
        card.layer.borderWidth = ([FYTheme readTheme] == i) ? 2 : 1;
        card.layer.borderColor = [([FYTheme readTheme] == i ? [FYTheme accent] : [FYTheme line]) CGColor];
        // 预览块
        UIView *pv = [[[UIView alloc] initWithFrame:CGRectMake(8, 8, cw - 16, 78)] autorelease];
        pv.backgroundColor = bgs[i];
        pv.layer.cornerRadius = 8;
        pv.layer.masksToBounds = YES;
        pv.userInteractionEnabled = NO;
        UILabel *aa = [[[UILabel alloc] initWithFrame:CGRectMake(8, 6, cw - 32, 26)] autorelease];
        aa.text = @"Aa 正文示例";
        aa.font = [UIFont boldSystemFontOfSize:15];
        aa.textColor = fgs[i];
        aa.backgroundColor = [UIColor clearColor];
        [pv addSubview:aa];
        UILabel *ln1 = [[[UILabel alloc] initWithFrame:CGRectMake(8, 34, cw - 44, 10)] autorelease];
        ln1.backgroundColor = [fgs[i] colorWithAlphaComponent:0.35];
        [pv addSubview:ln1];
        UILabel *ln2 = [[[UILabel alloc] initWithFrame:CGRectMake(8, 50, cw - 64, 10)] autorelease];
        ln2.backgroundColor = [fgs[i] colorWithAlphaComponent:0.22];
        [pv addSubview:ln2];
        [card addSubview:pv];
        UILabel *nm = [[[UILabel alloc] initWithFrame:CGRectMake(10, 90, cw - 40, 18)] autorelease];
        nm.text = [names objectAtIndex:i];
        nm.font = [UIFont boldSystemFontOfSize:13];
        nm.textColor = [FYTheme ink];
        nm.backgroundColor = [UIColor clearColor];
        nm.userInteractionEnabled = NO;
        [card addSubview:nm];
        UILabel *ds = [[[UILabel alloc] initWithFrame:CGRectMake(10, 108, cw - 20, 14)] autorelease];
        ds.text = [descs objectAtIndex:i];
        ds.font = [UIFont systemFontOfSize:10];
        ds.textColor = [FYTheme inkSub];
        ds.backgroundColor = [UIColor clearColor];
        ds.userInteractionEnabled = NO;
        [card addSubview:ds];
        if ([FYTheme readTheme] == i) {
            UILabel *ck = [[[UILabel alloc] initWithFrame:CGRectMake(cw - 28, 88, 20, 18)] autorelease];
            ck.text = @"✓";
            ck.font = [UIFont boldSystemFontOfSize:14];
            ck.textColor = [FYTheme accent];
            ck.textAlignment = NSTextAlignmentRight;
            ck.backgroundColor = [UIColor clearColor];
            ck.userInteractionEnabled = NO;
            [card addSubview:ck];
        }
        [card addTarget:self action:@selector(pickTheme:) forControlEvents:UIControlEventTouchUpInside];
        [sv addSubview:card];
    }
    UILabel *tip = [[[UILabel alloc] initWithFrame:CGRectMake(pad, 8 + 2 * (ch + gap) + 6, vw - pad * 2, 18)] autorelease];
    tip.text = [NSString stringWithFormat:@"当前：%@ · 省电模式%@", [names objectAtIndex:MIN(3, MAX(0, [FYTheme readTheme]))],
                [FYTheme powerSaveEnabled] ? @"已开启（主题切换暂停）" : @"关闭"];
    tip.font = [FYTheme fontCaption];
    tip.textColor = [FYTheme inkSub];
    tip.backgroundColor = [UIColor clearColor];
    tip.tag = 711;
    [sv addSubview:tip];
    sv.contentSize = CGSizeMake(vw, 8 + 2 * (ch + gap) + 40);
}
- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    [FYTopBarView installOn:self];
}
- (void)pickTheme:(UIButton *)b
{
    NSInteger idx = b.tag - 700;
    if (idx < 0 || idx > 3) return;
    if ([FYTheme powerSaveEnabled]) {
        [FYToast showInView:self.view text:@"省电模式已开启，主题切换暂停（可在「我的 → 省电模式」关闭）"];
        return;
    }
    [FYTheme setReadTheme:idx];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"FYReaderPrefsChanged" object:nil];
    // 重建卡片刷新选中描边与说明
    [self rebuildThemeUI];
    [FYTopBarView installOn:self];
}
@end

#pragma mark - 阅读偏好二级页（fqapp reader_page_preferences / reader/settings/*）

@implementation FYReaderPrefsVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"阅读偏好";
    return self;
}
- (void)viewDidLoad { [super viewDidLoad]; FYMoreStyle(self); }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return 8; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyreaderpref";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSString *t = @"", *sub = @"";
    if (ip.row == 0) { t = @"正文字号"; sub = [NSString stringWithFormat:@"%ld pt", (long)[FYTheme fontSize]]; }
    else if (ip.row == 1) { t = @"阅读字体"; sub = [FYTheme fontFamilyLabel]; }
    else if (ip.row == 2) { t = @"行间距"; sub = [NSString stringWithFormat:@"%.1f 倍", [FYTheme lineSpacing]]; }
    else if (ip.row == 3) { t = @"段首缩进"; sub = [FYTheme textAlignment] == 1 ? @"首行缩进两字" : @"左对齐"; }
    else if (ip.row == 4) {
        NSString *mode = [[NSUserDefaults standardUserDefaults] stringForKey:@"fy_page_mode_v1"];
        if (!mode.length) mode = @"book";
        sub = [mode isEqualToString:@"scroll"] ? @"上下滚动（无缝接章）" : ([mode isEqualToString:@"page"] ? @"平移（原生 Scroll）" : @"仿真翻页（iOS6 原生）");
        t = @"翻页方式";
    } else if (ip.row == 5) { t = @"省电模式"; sub = [FYTheme powerSaveEnabled] ? @"已开启" : @"关闭"; }
    else if (ip.row == 6) { t = @"点击区域"; sub = [[NSArray arrayWithObjects:@"默认（左右28%）", @"扩大翻页区（38%）", @"仅中央唤出菜单", nil] objectAtIndex:MIN(2, MAX(0, [[NSUserDefaults standardUserDefaults] integerForKey:@"fy_tap_zone_v1"]))]; }
    else {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        BOOL on = ![d objectForKey:@"fy_auto_cache_v1"] || [d boolForKey:@"fy_auto_cache_v1"];
        t = @"自动缓存后续章节"; sub = on ? @"已开启（阅读时自动预取后几章）" : @"关闭（不预取，仅缓存已读章）";
    }
    [c fySetTitle:t subtitle:sub accessory:YES];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    FYActionSheet *s = nil;
    if (ip.row == 0) {
        s = [[FYActionSheet alloc] initWithTitle:@"正文字号" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"14", @"16", @"18", @"20", @"22", @"24", @"26", @"28", @"30", nil];
        s.tag = 10;
    } else if (ip.row == 1) {
        s = [[FYActionSheet alloc] initWithTitle:@"阅读字体" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"系统默认", @"宋体", @"楷体", @"黑体", nil];
        s.tag = 15;
    } else if (ip.row == 2) {
        s = [[FYActionSheet alloc] initWithTitle:@"行间距" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"1.0", @"1.2", @"1.4", @"1.6", @"1.8", @"2.0", nil];
        s.tag = 11;
    } else if (ip.row == 3) {
        s = [[FYActionSheet alloc] initWithTitle:@"段落排版" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"左对齐", @"首行缩进两字", nil];
        s.tag = 12;
    } else if (ip.row == 4) {
        s = [[FYActionSheet alloc] initWithTitle:@"翻页方式" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"仿真翻页（原生 PageCurl）", @"平移（原生 Scroll）", @"上下滚动（无缝接章）", nil];
        s.tag = 13;
    } else if (ip.row == 5) {
        s = [[FYActionSheet alloc] initWithTitle:@"省电模式" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:([FYTheme powerSaveEnabled] ? @"关闭省电模式" : @"开启省电模式"), nil];
        s.tag = 14;
    } else if (ip.row == 6) {
        FYReaderTapZoneVC *v = [[FYReaderTapZoneVC alloc] init];
        [self.navigationController pushViewController:v animated:YES]; [v release];
        return;
    } else {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        BOOL on = ![d objectForKey:@"fy_auto_cache_v1"] || [d boolForKey:@"fy_auto_cache_v1"];
        s = [[FYActionSheet alloc] initWithTitle:@"自动缓存后续章节" delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:(on ? @"关闭自动缓存" : @"开启自动缓存"), nil];
        s.tag = 16;
    }
    [s showInView:self.view]; [s release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 10 && b < 9) [FYTheme setFontSize:14 + b * 2];
    else if (s.tag == 15 && b < 4) [FYTheme setFontFamilyIdx:b];
    else if (s.tag == 11 && b < 6) [FYTheme setLineSpacing:1.0 + b * 0.2];
    else if (s.tag == 12 && b < 2) [FYTheme setTextAlignment:b];
    else if (s.tag == 13 && b < 3) {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        [d setInteger:b forKey:@"fy_page_mode_v1_num"];
        [d setObject:(b == 0 ? @"book" : (b == 1 ? @"page" : @"scroll")) forKey:@"fy_page_mode_v1"];
        [d synchronize];
    } else if (s.tag == 14 && b == 0) [FYTheme setPowerSave:![FYTheme powerSaveEnabled]];
    else if (s.tag == 16 && b == 0) {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        BOOL on = ![d objectForKey:@"fy_auto_cache_v1"] || [d boolForKey:@"fy_auto_cache_v1"];
        [d setBool:!on forKey:@"fy_auto_cache_v1"];
        [d synchronize];
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:@"FYReaderPrefsChanged" object:nil];
    [self.tableView reloadData];
}
@end

#pragma mark - 书架与分组（fqapp shelf_groups_sheet / shelf_toolbar）

@interface FYShelfGroupsVC ()
{
    NSMutableArray *_groups;
}
@end
@implementation FYShelfGroupsVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"书架与分组";
        _groups = [[NSMutableArray alloc] initWithObjects:@"全部", @"默认", @"正在读", @"想读", @"已读完", nil];
        NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:@"fy_grp_defs_v1"];
        if ([saved isKindOfClass:[NSArray class]] && saved.count) [_groups setArray:saved];
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    FYMoreStyle(self);
    self.navigationItem.rightBarButtonItem = nil;
    UIButton *add = [UIButton buttonWithType:UIButtonTypeCustom];
    add.frame = CGRectMake(self.view.bounds.size.width - 64, 0, 64, 44);
    [add setTitle:@"+ 分组" forState:UIControlStateNormal];
    [add setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    add.titleLabel.font = [FYTheme fontSub];
    [add addTarget:self action:@selector(addGroup) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:add];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; }
- (void)saveGroups { [[NSUserDefaults standardUserDefaults] setObject:_groups forKey:@"fy_grp_defs_v1"]; }
- (void)addGroup
{
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"新增分组" message:@"输入分组名称"
        delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"添加", nil];
    a.alertViewStyle = 1;
    a.tag = 31;
    [a show]; [a release];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (a.tag == 31 && b == 1) {
        NSString *name = [[(FYAlertView *)a textFieldAtIndex:0] text];
        name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length && ![_groups containsObject:name]) {
            [_groups addObject:name]; [self saveGroups]; [self.tableView reloadData];
        }
    } else if (a.tag >= 200 && a.tag < 300) {
        NSInteger row = a.tag - 200;
        if (b == 1 && row >= 0 && row < (NSInteger)_groups.count) {
            NSString *name = [[(FYAlertView *)a textFieldAtIndex:0] text];
            name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if (name.length && ![_groups containsObject:name]) {
                [_groups replaceObjectAtIndex:row withObject:name];
                [self saveGroups]; [self.tableView reloadData];
            }
        }
    }
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_groups.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fygrpcell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSString *g = [_groups objectAtIndex:ip.row];
    [c fySetTitle:g subtitle:[NSString stringWithFormat:@"分组 %ld", (long)ip.row] accessory:YES];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSString *g = [_groups objectAtIndex:ip.row];
    if ([g isEqualToString:@"全部"]) return;
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:g delegate:self cancelButtonTitle:@"取消"
        destructiveButtonTitle:nil otherButtonTitles:@"设为书架筛选", @"重命名", @"删除分组", nil];
    s.tag = 40 + ip.row;
    [s showInView:self.view]; [s release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    NSInteger row = s.tag - 40;
    if (row < 0 || row >= (NSInteger)_groups.count) return;
    NSString *g = [_groups objectAtIndex:row];
    if (b == 0) {
        [[NSUserDefaults standardUserDefaults] setObject:g forKey:@"fy_grp_selected"];
        [FYToast showInView:self.view text:[NSString stringWithFormat:@"已筛选：%@", g]];
    } else if (b == 1) {
        FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"重命名分组" message:g
            delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"保存", nil];
        a.alertViewStyle = 1; a.tag = 200 + row;
        [(FYAlertView *)a textFieldAtIndex:0].text = g;
        [a show]; [a release];
    } else if (b == 2 && ![g isEqualToString:@"全部"]) {
        [_groups removeObjectAtIndex:row]; [self saveGroups]; [self.tableView reloadData];
    }
}
- (void)dealloc { [_groups release]; [super dealloc]; }
@end

#pragma mark - 文本替换（fqapp text_replacement_page）

@interface FYTextReplaceVC () { NSMutableArray *_rules; }
@end
@implementation FYTextReplaceVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"文本替换";
        NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:@"fy_text_replace_v1"];
        _rules = saved ? [[NSMutableArray alloc] initWithArray:saved] : [[NSMutableArray alloc] init];
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    FYMoreStyle(self);
    UIButton *add = [UIButton buttonWithType:UIButtonTypeCustom];
    add.frame = CGRectMake(self.view.bounds.size.width - 64, 0, 64, 44);
    [add setTitle:@"+ 新增" forState:UIControlStateNormal];
    [add setTitleColor:[FYTheme accent] forState:UIControlStateNormal];
    add.titleLabel.font = [FYTheme fontSub];
    [add addTarget:self action:@selector(addRule) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:add];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; }
- (void)saveRules { [[NSUserDefaults standardUserDefaults] setObject:_rules forKey:@"fy_text_replace_v1"]; }
- (void)addRule
{
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"新增替换规则" message:@"第一行：原词\n第二行：替换为"
        delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"添加", nil];
    a.alertViewStyle = 2; a.tag = 51; [a show]; [a release];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (b != 1) return;
    if (a.tag == 51) {
        NSString *from = [[(FYAlertView *)a textFieldAtIndex:0] text];
        NSString *to = [[(FYAlertView *)a textFieldAtIndex:1] text];
        if (from.length) {
            [_rules addObject:@{@"from": from, @"to": to ?: @""}];
            [self saveRules]; [self.tableView reloadData];
        }
    } else if (a.tag >= 200 && a.tag < 300) {
        NSInteger row = a.tag - 200;
        if (row >= 0 && row < (NSInteger)_rules.count) {
            if (b == 1) {
                NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:[_rules objectAtIndex:row]];
                [m setObject:[[(FYAlertView *)a textFieldAtIndex:0] text] ?: @"" forKey:@"from"];
                [m setObject:[[(FYAlertView *)a textFieldAtIndex:1] text] ?: @"" forKey:@"to"];
                [_rules replaceObjectAtIndex:row withObject:m];
                [self saveRules]; [self.tableView reloadData];
            } else if (b == 2) {
                [_rules removeObjectAtIndex:row];
                [self saveRules]; [self.tableView reloadData];
            }
        }
    }
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_rules.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyreplacecell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *r = [_rules objectAtIndex:ip.row];
    [c fySetTitle:FYMoreStr([r objectForKey:@"from"], @"") subtitle:[NSString stringWithFormat:@"→ %@", FYMoreStr([r objectForKey:@"to"], @"")]
        accessory:YES];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSDictionary *r = [_rules objectAtIndex:ip.row];
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"编辑替换规则" message:nil
        delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"保存", @"删除", nil];
    a.alertViewStyle = 2; a.tag = 200 + ip.row;
    [(FYAlertView *)a textFieldAtIndex:0].text = FYMoreStr([r objectForKey:@"from"], @"");
    [(FYAlertView *)a textFieldAtIndex:1].text = FYMoreStr([r objectForKey:@"to"], @"");
    [a show]; [a release];
}
- (void)dealloc { [_rules release]; [super dealloc]; }
@end

#pragma mark - 接口服务（fqapp api_service_page）

@implementation FYServiceVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"接口服务";
    return self;
}
- (void)viewDidLoad { [super viewDidLoad]; FYMoreStyle(self); }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return 4; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyservicecell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSString *t = @"", *sub = @"";
    if (ip.row == 0) { t = @"入口地址"; sub = [FYNetwork siteURL]; }
    else if (ip.row == 1) {
        NSDictionary *cache = [FYNetwork redirectCacheSnapshot];
        t = @"307 落地缓存"; sub = [NSString stringWithFormat:@"%lu 条 · 失败自动刷新", (unsigned long)cache.count];
    } else if (ip.row == 2) { t = @"体验优化"; sub = [FYOfflineStore optimizationEnabled] ? @"已开启（采用落地直连缓存）" : @"关闭"; }
    else { t = @"清除落地缓存"; sub = @"下次请求重新走 307 获取新端口"; }
    [c fySetTitle:t subtitle:sub accessory:(ip.row == 3)];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    if (ip.row == 3) {
        [FYNetwork clearRedirectCache];
        [FYToast showInView:self.view text:@"落地缓存已清除，将重新 307 跳转"];
        [self.tableView reloadData];
    }
}
@end

#pragma mark - 关于（fqapp about_page）

@implementation FYAboutVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"关于枫阅";
    return self;
}
- (void)viewDidLoad { [super viewDidLoad]; FYMoreStyle(self); }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return 4; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyaboutcell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSString *t = @"", *sub = @"";
    if (ip.row == 0) { t = @"版本"; sub = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleShortVersionString"] ?: @"0.0.0"; }
    else if (ip.row == 1) { t = @"支持系统"; sub = @"iOS 6.0 - 9.3.6 · armv7"; }
    else if (ip.row == 2) { t = @"现代 TLS 通道"; sub = @"静态 OpenSSL + libcurl · 随包 CA 校验"; }
    else { t = @"开源参考"; sub = @"fqapp / iOS6-Revival"; }
    [c fySetTitle:t subtitle:sub accessory:NO];
    c.backgroundColor = [FYTheme surface];
    return c;
}
@end

#pragma mark - 书签与想法（fqapp reader_bookmarks_panel / reader_ideas_sheet）

@interface FYBookmarksVC () { NSString *_bid; NSString *_chapter; NSMutableArray *_items; }
@end
@implementation FYBookmarksVC
- (id)initWithBookId:(NSString *)bid chapterTitle:(NSString *)title
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"书签与想法";
        _bid = [bid copy]; _chapter = [title copy];
        // 读取阅读页真实写入的书签 fy_bm_<bid>_<paraNo> -> iid
        NSMutableArray *arr = [NSMutableArray array];
        NSDictionary *prefs = [[NSUserDefaults standardUserDefaults] dictionaryRepresentation];
        NSString *prefix = [NSString stringWithFormat:@"fy_bm_%@_", bid ?: @""];
        for (NSString *k in prefs) {
            if (![k isKindOfClass:[NSString class]] || ![k hasPrefix:prefix]) continue;
            NSString *para = [k substringFromIndex:prefix.length];
            [arr addObject:@{@"key": k, @"text": [NSString stringWithFormat:@"第%@段 · 书签", para],
                             @"book": title ?: @"", @"date": FYMoreStr([prefs objectForKey:k], @"")}];
        }
        _items = [arr retain];
    }
    return self;
}
- (void)viewDidLoad { [super viewDidLoad]; FYMoreStyle(self); }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; [self.tableView reloadData]; }
- (void)save { [[NSUserDefaults standardUserDefaults] setObject:_items forKey:@"fy_bookmarks_v1"]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_items.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fybmcell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *d = [_items objectAtIndex:ip.row];
    [c fySetTitle:FYMoreStr([d objectForKey:@"text"], @"书签")
        subtitle:[NSString stringWithFormat:@"%@ · %@", FYMoreStr([d objectForKey:@"book"], @""), FYMoreStr([d objectForKey:@"date"], @"")]
        accessory:YES];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSDictionary *d = [_items objectAtIndex:ip.row];
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:FYMoreStr([d objectForKey:@"text"], @"书签")
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"复制内容", @"删除书签", nil];
    s.tag = 60 + ip.row; [s showInView:self.view]; [s release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    NSInteger row = s.tag - 60;
    if (row < 0 || row >= (NSInteger)_items.count) return;
    NSDictionary *d = [_items objectAtIndex:row];
    if (b == 0) [[UIPasteboard generalPasteboard] setString:FYMoreStr([d objectForKey:@"text"], @"")];
    else if (b == 1) {
        NSDictionary *d = [_items objectAtIndex:row];
        NSString *key = FYMoreStr([d objectForKey:@"key"], @"");
        if (key.length) [[NSUserDefaults standardUserDefaults] removeObjectForKey:key];
        [_items removeObjectAtIndex:row]; [self save]; [self.tableView reloadData];
    }
}
- (void)dealloc { [_bid release]; [_chapter release]; [_items release]; [super dealloc]; }
@end

#pragma mark - 书内查找（fqapp reader_find_panel）

@interface FYFindVC () { NSString *_content; NSArray *_matches; }
@end
@implementation FYFindVC
- (id)initWithBookId:(NSString *)bid chapterTitle:(NSString *)title content:(NSString *)content
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        self.title = @"书内查找";
        _content = [content copy];
        _matches = [[NSArray alloc] init];
    }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    FYMoreStyle(self);
    UIView *bar = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 52)] autorelease];
    bar.backgroundColor = [FYTheme surface];
    UITextField *tf = [[[UITextField alloc] initWithFrame:CGRectMake(12, 8, self.view.bounds.size.width - 24, 36)] autorelease];
    tf.placeholder = @"输入要查找的文字";
    tf.borderStyle = UITextBorderStyleRoundedRect;
    tf.returnKeyType = UIReturnKeySearch;
    tf.tag = 91;
    [bar addSubview:tf];
    self.tableView.tableHeaderView = bar;
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; }
- (BOOL)textFieldShouldReturn:(UITextField *)tf
{
    [tf resignFirstResponder];
    NSString *q = [tf.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSMutableArray *res = [NSMutableArray array];
    if (q.length) {
        NSArray *lines = [_content componentsSeparatedByString:@"\n"];
        for (NSString *line in lines) {
            if ([line rangeOfString:q].location != NSNotFound) [res addObject:line];
            if (res.count >= 80) break;
        }
    }
    [_matches release]; _matches = [res copy];
    [self.tableView reloadData];
    return YES;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_matches.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyfindcell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    [c fySetTitle:[_matches objectAtIndex:ip.row] subtitle:nil accessory:NO];
    [c fyTitleLabel].numberOfLines = 3;
    [c fySetTitleFont:[FYTheme fontSub] color:[FYTheme ink]];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    NSString *t = [_matches objectAtIndex:ip.row];
    CGFloat h = [t sizeWithFont:[FYTheme fontSub] constrainedToSize:CGSizeMake(tv.bounds.size.width - 24, 200)
                  lineBreakMode:NSLineBreakByWordWrapping].height + 16;
    return MAX(44, h);
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    [[UIPasteboard generalPasteboard] setString:[_matches objectAtIndex:ip.row]];
    [FYToast showInView:self.view text:@"已复制该段内容"];
}
- (void)dealloc { [_content release]; [_matches release]; [super dealloc]; }
@end
