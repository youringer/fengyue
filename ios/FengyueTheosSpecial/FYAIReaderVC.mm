#import "FYAIReaderVC.h"
#import "FYTheme.h"
#import "FYDialog.h"
#import "FYTopBarView.h"
#import "FYNetwork.h"
#import "FYMorePages.h"
#import "FYExtraPages.h"
#import <QuartzCore/QuartzCore.h>

// 对齐 fqapp ai_reading/ai_reader_sheet.dart 与 settings/ai_settings_page.dart：
// 复用 FYNetwork 流式对话接口，实现 AI 精排 / 总结 / 扩写 / 提问、
// 显示模式切换、结果缓存、用量统计与反馈管理，全部自绘、无原生控件。
static NSString *FYAIString(id v, NSString *def) { return [v isKindOfClass:[NSString class]] ? v : (def ?: @""); }

static NSArray *FYAIPrompts(void)
{
    return [NSArray arrayWithObjects:
            @"精排润色", @"章节总结", @"扩写细节", @"人物关系", nil];
}
static NSString *FYAIPromptBody(NSInteger kind)
{
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:@"fy_ai_prompts_v1"];
    if (saved.count >= 4 && kind >= 0 && kind < 4) return FYAIString([saved objectAtIndex:kind], @"");
    if (kind == 0) return @"请保留原意与全部情节，修正错别字与标点，优化段落与对话排版，只输出整理后的正文，不要解释。";
    if (kind == 1) return @"请用 3 到 5 句话总结本章主要情节、冲突与关键信息，语言简洁。";
    if (kind == 2) return @"请在不改变剧情与人物设定的前提下，适当丰富环境、动作与心理描写，只输出改写后的正文。";
    return @"请梳理本章出场人物及其关系，按人物列出简明条目。";
}

@interface FYAIReaderVC ()
{
    NSString *_bid;
    NSString *_chapter;
    NSString *_content;
    UITextView *_tv;
    FYInlineProgress *_bar;
    UILabel *_statusL;
    NSInteger _mode;       // 0=原文 1=AI精排 2=AI总结 3=AI扩写 4=AI提问
    NSInteger _promptKind;
    NSMutableString *_buf;
    BOOL _streaming;
    NSInteger _usageCount;
}
- (void)runAI;
@end

@implementation FYAIReaderVC

- (id)initWithBookId:(NSString *)bid chapterTitle:(NSString *)title content:(NSString *)content
{
    self = [super init];
    if (self) {
        _bid = [bid copy];
        _chapter = [title copy];
        _content = [content copy];
        _mode = 1;
        _promptKind = 0;
        self.title = @"AI 阅读";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    CGFloat vw = self.view.bounds.size.width, vh = self.view.bounds.size.height;

    // 显示模式切换（fqapp AiDisplayMode：原文 / 精排 / 总结 / 扩写）
    UIView *seg = [[[UIView alloc] initWithFrame:CGRectMake(12, 52, vw - 24, 36)] autorelease];
    seg.backgroundColor = [FYTheme surface];
    seg.layer.cornerRadius = [FYTheme radius];
    seg.layer.borderWidth = 1;
    seg.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [self.view addSubview:seg];
    NSArray *modes = [NSArray arrayWithObjects:@"原文", @"精排", @"总结", @"扩写", nil];
    for (int i = 0; i < 4; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(i * (vw - 24) / 4, 0, (vw - 24) / 4, 36);
        b.tag = 100 + i;
        [b setTitle:[modes objectAtIndex:i] forState:UIControlStateNormal];
        b.titleLabel.font = [FYTheme fontSub];
        [b addTarget:self action:@selector(switchMode:) forControlEvents:UIControlEventTouchUpInside];
        [seg addSubview:b];
    }
    [self refreshModeButtons];

    _bar = [[FYInlineProgress alloc] initWithFrame:CGRectMake(0, 88, vw, 3)];
    _bar.hidden = YES;
    [self.view addSubview:_bar];

    _tv = [[UITextView alloc] initWithFrame:CGRectMake(12, 96, vw - 24, vh - 96 - 104)];
    _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tv.backgroundColor = [FYTheme surface];
    _tv.editable = NO;
    _tv.font = [UIFont systemFontOfSize:[FYTheme fontSize]];
    _tv.textColor = [FYTheme ink];
    _tv.contentInset = UIEdgeInsetsMake(8, 8, 8, 8);
    _tv.layer.cornerRadius = [FYTheme radius];
    _tv.layer.borderWidth = 1;
    _tv.layer.borderColor = [[FYTheme cardBorder] CGColor];
    [self.view addSubview:_tv];

    _statusL = [[UILabel alloc] initWithFrame:CGRectMake(12, vh - 98, vw - 24, 18)];
    _statusL.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
    _statusL.font = [FYTheme fontCaption];
    _statusL.textColor = [FYTheme inkSub];
    _statusL.backgroundColor = [UIColor clearColor];
    _statusL.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:_statusL];

    NSArray *acts = [NSArray arrayWithObjects:@"生成 / 刷新", @"提示词", @"自定义提问", @"复制", nil];
    SEL sels[] = {@selector(runAI), @selector(choosePrompt), @selector(askCustom), @selector(copyResult)};
    CGFloat bw = (vw - 24 - 18) / 4;
    for (int i = 0; i < 4; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(12 + i * (bw + 6), vh - 72, bw, 40);
        b.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
        b.backgroundColor = (i == 0) ? [FYTheme accent] : [FYTheme surface];
        b.layer.cornerRadius = [FYTheme radius];
        if (i != 0) {
            b.layer.borderWidth = 1;
            b.layer.borderColor = [[FYTheme cardBorder] CGColor];
        }
        [b setTitle:[acts objectAtIndex:i] forState:UIControlStateNormal];
        [b setTitleColor:(i == 0 ? [UIColor whiteColor] : [FYTheme ink]) forState:UIControlStateNormal];
        b.titleLabel.font = [FYTheme fontCaption];
        [b addTarget:self action:sels[i] forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:b];
    }
    [self loadCurrentMode];
}
- (void)refreshModeButtons
{
    for (int i = 0; i < 4; i++) {
        UIButton *b = (UIButton *)[self.view viewWithTag:100 + i];
        BOOL on = (i + 1 == _mode);
        b.backgroundColor = on ? [FYTheme accent] : [UIColor clearColor];
        [b setTitleColor:(on ? [UIColor whiteColor] : [FYTheme ink]) forState:UIControlStateNormal];
    }
}
- (NSString *)cacheKey:(NSInteger)m
{
    return [NSString stringWithFormat:@"fy_ai_cache_%@_%@_%ld", _bid ?: @"0", _chapter ?: @"0", (long)m];
}
- (void)loadCurrentMode
{
    if (_mode == 0) {
        _tv.text = _content.length ? _content : @"本章暂无正文";
        _statusL.text = [NSString stringWithFormat:@"原文 · %lu 字", (unsigned long)_content.length];
        return;
    }
    NSString *cached = [[NSUserDefaults standardUserDefaults] stringForKey:[self cacheKey:_mode]];
    if (cached.length) {
        _tv.text = cached;
        _statusL.text = @"已显示缓存结果 · 点「生成 / 刷新」重新生成";
    } else {
        _tv.text = @"尚未生成，点「生成 / 刷新」处理本章。";
        _statusL.text = @"AI 阅读 · 支持精排 / 总结 / 扩写 / 自定义提问";
    }
}
- (void)switchMode:(UIButton *)b
{
    NSInteger m = b.tag - 100 + 1;
    if (m == _mode) return;
    _mode = m;
    [self refreshModeButtons];
    [self loadCurrentMode];
}
- (void)choosePrompt
{
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"选择 AI 提示词" delegate:self
        cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"精排润色", @"章节总结", @"扩写细节", @"人物关系", nil];
    s.tag = 1; [s showInView:self.view]; [s release];
}
- (void)askCustom
{
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:@"自定义 AI 提问" message:@"输入对本章的处理要求"
        delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"发送", nil];
    a.alertViewStyle = 1; a.tag = 2; [a show]; [a release];
}
- (void)copyResult
{
    [[UIPasteboard generalPasteboard] setString:_tv.text ?: @""];
    [FYToast showInView:self.view text:@"已复制结果"];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag == 1 && b < 4) {
        _promptKind = b;
        _mode = (b == 1) ? 2 : 1;  // 章节总结 -> 总结模式，其余 -> 精排模式
        [self refreshModeButtons];
        [self runAI];
    }
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (a.tag == 2 && b == 1) {
        NSString *q = [[(FYAlertView *)a textFieldAtIndex:0] text];
        q = [q stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (q.length) {
            _mode = 4;
            [self refreshModeButtons];
            [self runWithPrompt:q mode:4];
        }
    }
}
- (void)runAI
{
    [self runWithPrompt:FYAIPromptBody(_promptKind) mode:_mode];
}
- (void)runWithPrompt:(NSString *)prompt mode:(NSInteger)mode
{
    if (_streaming) return;
    if (!_content.length) { [FYToast showInView:self.view text:@"本章暂无正文"]; return; }
    _streaming = YES;
    _bar.hidden = NO;
    [_bar setProgress:-1];
    _statusL.text = @"正在生成…";
    _tv.text = @"";
    [_buf release]; _buf = [[NSMutableString alloc] init];
    NSString *chapter = _chapter.length ? _chapter : @"正文";
    NSString *user = [NSString stringWithFormat:@"章节：%@\n\n要求：%@\n\n正文：\n%@", chapter, prompt, _content];
    NSArray *msgs = [NSArray arrayWithObjects:
                     @{@"role": @"system", @"content": @"你是专业小说编辑，严格按用户要求处理中文小说正文，不添加与原文无关的剧情。"},
                     @{@"role": @"user", @"content": user}, nil];
    FYAIReaderVC *me = self;
    [FYNetwork streamChat:msgs model:@"kilo-auto/free" deepThinking:NO smartSearch:NO
                     delta:^(NSString *chunk) {
        if (!chunk.length) return;
        [me->_buf appendString:chunk];
        me->_tv.text = me->_buf;
        me->_bar.hidden = YES;
    } reasoning:nil complete:^(NSString *full, NSString *sources, NSError *err) {
        me->_streaming = NO;
        me->_bar.hidden = YES;
        (void)sources;
        if (err || !me->_buf.length) {
            me->_statusL.text = err.localizedDescription.length ? err.localizedDescription : @"生成失败，请重试";
            return;
        }
        if (mode >= 1 && mode <= 3) {
            [[NSUserDefaults standardUserDefaults] setObject:me->_buf forKey:[me cacheKey:mode]];
        }
        // 用量统计（对齐 fqapp ai_usage_page）
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        NSInteger cnt = [d integerForKey:@"fy_ai_usage_count"] + 1;
        NSInteger chars = [d integerForKey:@"fy_ai_usage_chars"] + (NSInteger)me->_buf.length;
        [d setInteger:cnt forKey:@"fy_ai_usage_count"];
        [d setInteger:chars forKey:@"fy_ai_usage_chars"];
        [d synchronize];
        me->_statusL.text = [NSString stringWithFormat:@"生成完成 · %lu 字 · 累计 %ld 次",
                             (unsigned long)me->_buf.length, (long)cnt];
    }];
}
- (void)dealloc
{
    [_bid release]; [_chapter release]; [_content release]; [_tv release]; [_bar release]; [_statusL release]; [_buf release];
    [super dealloc];
}
@end

#pragma mark - AI 阅读设置页（对齐 fqapp ai_reading/settings/*）

@implementation FYAISettingsVC
- (id)init
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) self.title = @"AI 阅读设置";
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = [FYTheme canvas];
    self.tableView.backgroundColor = [FYTheme canvas];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.rowHeight = 46;
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [FYTopBarView installOn:self]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return 4; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyaiset";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSString *t = @"", *sub = @"";
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (ip.row == 0) { t = @"提示词"; sub = @"精排润色 / 章节总结 / 扩写细节 / 人物关系"; }
    else if (ip.row == 1) {
        t = @"用量统计";
        sub = [NSString stringWithFormat:@"累计 %ld 次 · %ld 字", (long)[d integerForKey:@"fy_ai_usage_count"],
               (long)[d integerForKey:@"fy_ai_usage_chars"]];
    } else if (ip.row == 2) {
        NSInteger n = 0;
        for (NSString *k in [d dictionaryRepresentation]) if ([k hasPrefix:@"fy_ai_cache_"]) n++;
        t = @"缓存管理"; sub = [NSString stringWithFormat:@"%ld 条 AI 结果 · 点击清除", (long)n];
    } else { t = @"反馈管理"; sub = [NSString stringWithFormat:@"%ld 条本地反馈", (long)[[d arrayForKey:@"fy_ai_feedback_v1"] count]]; }
    [c fySetTitle:t subtitle:sub accessory:(ip.row >= 2)];
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (ip.row == 0) {
        FYAIPromptVC *v = [[FYAIPromptVC alloc] init];
        [self.navigationController pushViewController:v animated:YES]; [v release];
    } else if (ip.row == 2) {
        NSMutableArray *del = [NSMutableArray array];
        for (NSString *k in [d dictionaryRepresentation]) if ([k hasPrefix:@"fy_ai_cache_"]) [del addObject:k];
        for (NSString *k in del) [d removeObjectForKey:k];
        [d synchronize];
        [FYToast showInView:self.view text:[NSString stringWithFormat:@"已清除 %lu 条 AI 缓存", (unsigned long)del.count]];
        [self.tableView reloadData];
    } else if (ip.row == 3) {
        FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:@"AI 阅读反馈" delegate:self
            cancelButtonTitle:@"取消" destructiveButtonTitle:nil
            otherButtonTitles:@"很满意", @"需要改进", @"清空反馈记录", nil];
        s.tag = 9; [s showInView:self.view]; [s release];
    }
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    if (s.tag != 9) return;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (b == 2) {
        [d removeObjectForKey:@"fy_ai_feedback_v1"];
    } else {
        NSMutableArray *arr = [NSMutableArray arrayWithArray:[d arrayForKey:@"fy_ai_feedback_v1"] ?: @[]];
        [arr addObject:@{@"type": (b == 0 ? @"好评" : @"待改进"), @"date": [[NSDate date] description]}];
        [d setObject:arr forKey:@"fy_ai_feedback_v1"];
    }
    [d synchronize];
    [self.tableView reloadData];
    [FYToast showInView:self.view text:@"反馈已记录"];
}
@end
