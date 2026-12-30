
#pragma mark - 段评浮层（fqapp reader_paragraph_menu / 段评）

@interface FYParaCommentsVC () <UIAlertViewDelegate>
{
    NSString *_bid;
    NSString *_iid;
    NSInteger _paraNo;
    NSString *_paraText;
    NSMutableArray *_comments;
}
@end
@implementation FYParaCommentsVC
- (id)initWithBookId:(NSString *)bid chapterId:(NSString *)iid
         paragraphNo:(NSInteger)paraNo text:(NSString *)text
{
    self = [super initWithStyle:UITableViewStylePlain];
    if (self) {
        _bid = [bid copy]; _iid = [iid copy];
        _paraNo = MAX(1, paraNo);
        _paraText = [text copy];
        self.title = [NSString stringWithFormat:@"第%ld段 · 段评", (long)_paraNo];
        [self loadComments];
    }
    return self;
}
- (NSString *)key { return [NSString stringWithFormat:@"fy_parac_%@_%@_%ld", _bid ?: @"0", _iid ?: @"0", (long)_paraNo]; }
- (void)loadComments
{
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:[self key]];
    [_comments release];
    _comments = saved ? [[NSMutableArray alloc] initWithArray:saved] : [[NSMutableArray alloc] init];
}
- (void)saveComments { [[NSUserDefaults standardUserDefaults] setObject:_comments forKey:[self key]]; }
- (void)viewDidLoad
{
    [super viewDidLoad];
    FYExtraStyle(self);
    UIView *head = [[[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 78)] autorelease];
    head.backgroundColor = [FYTheme surface];
    UILabel *quote = [[[UILabel alloc] initWithFrame:CGRectMake(12, 8, self.view.bounds.size.width - 24, 40)] autorelease];
    quote.text = _paraText.length ? _paraText : @"（本段内容）";
    quote.font = [FYTheme fontSub];
    quote.textColor = [FYTheme inkSub];
    quote.backgroundColor = [UIColor clearColor];
    quote.numberOfLines = 2;
    quote.lineBreakMode = NSLineBreakByTruncatingTail;
    [head addSubview:quote];
    UIButton *add = [UIButton buttonWithType:UIButtonTypeCustom];
    add.frame = CGRectMake(12, 48, self.view.bounds.size.width - 24, 26);
    add.backgroundColor = [FYTheme accent];
    add.layer.cornerRadius = 6;
    [add setTitle:@"+ 发表段评" forState:UIControlStateNormal];
    [add setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    add.titleLabel.font = [FYTheme fontCaption];
    [add addTarget:self action:@selector(addComment) forControlEvents:UIControlEventTouchUpInside];
    [head addSubview:add];
    self.tableView.tableHeaderView = head;
}
- (void)viewWillAppear:(BOOL)a
{
    [super viewWillAppear:a];
    [FYTopBarView installOn:self];
    [self loadComments];
    [self.tableView reloadData];
    FYParaCommentsVC *me = self;
    [FYNetwork paraComments:_bid iid:_iid para:_paraNo success:^(NSArray *cs) {
        if (!cs.count) return;
        NSMutableArray *all = [NSMutableArray arrayWithArray:me->_comments];
        for (NSDictionary *c in cs) {
            NSString *t = FYExtraStr([c objectForKey:@"text"], @"");
            if (!t.length) continue;
            BOOL dup = NO;
            for (NSDictionary *e in all) if ([FYExtraStr([e objectForKey:@"text"], @"") isEqualToString:t]) { dup = YES; break; }
            if (!dup) [all addObject:@{@"text": t, @"user": FYExtraStr([c objectForKey:@"user"], @"读者"), @"date": @""}];
        }
        [me->_comments release]; me->_comments = [all retain];
        [me.tableView reloadData];
    } failure:^(NSError *e) {}];
}
- (void)addComment
{
    FYAlertView *a = [[FYAlertView alloc] initWithTitle:[NSString stringWithFormat:@"第%ld段 · 段评", (long)_paraNo]
        message:@"写下你的想法" delegate:self cancelButtonTitle:@"取消" otherButtonTitles:@"发表", nil];
    a.alertViewStyle = 1; a.tag = 97; [a show]; [a release];
}
- (void)alertView:(UIAlertView *)a clickedButtonAtIndex:(NSInteger)b
{
    if (a.tag != 97 || b != 1) return;
    NSString *t = [[(FYAlertView *)a textFieldAtIndex:0] text];
    t = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!t.length) return;
    [_comments insertObject:@{@"text": t, @"user": [FYOfflineStore userName].length ? [FYOfflineStore userName] : @"我",
                              @"date": [[NSDate date] description]} atIndex:0];
    [self saveComments]; [self.tableView reloadData];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_comments.count; }
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip
{
    NSString *t = FYExtraStr([[_comments objectAtIndex:ip.row] objectForKey:@"text"], @"");
    return MAX(52, [t sizeWithFont:[FYTheme fontBody] constrainedToSize:CGSizeMake(tv.bounds.size.width - 24, 160)
                     lineBreakMode:NSLineBreakByWordWrapping].height + 28);
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip
{
    static NSString *idn = @"fyparacell";
    FYBaseCell *c = [tv dequeueReusableCellWithIdentifier:idn];
    if (!c) c = [[[FYBaseCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:idn] autorelease];
    NSDictionary *d = [_comments objectAtIndex:ip.row];
    [c fySetTitle:FYExtraStr([d objectForKey:@"text"], @"")
         subtitle:[NSString stringWithFormat:@"%@ · %@", FYExtraStr([d objectForKey:@"user"], @"我"), FYExtraStr([d objectForKey:@"date"], @"")]
         accessory:NO];
    [c fyTitleLabel].numberOfLines = 0;
    c.backgroundColor = [FYTheme surface];
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip
{
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSDictionary *d = [_comments objectAtIndex:ip.row];
    FYActionSheet *s = [[FYActionSheet alloc] initWithTitle:FYExtraStr([d objectForKey:@"text"], @"")
        delegate:self cancelButtonTitle:@"取消" destructiveButtonTitle:nil
        otherButtonTitles:@"复制", @"删除", nil];
    s.tag = 99 + ip.row; [s showInView:self.view]; [s release];
}
- (void)actionSheet:(UIActionSheet *)s clickedButtonAtIndex:(NSInteger)b
{
    NSInteger row = s.tag - 99;
    if (row < 0 || row >= (NSInteger)_comments.count) return;
    if (b == 0) [[UIPasteboard generalPasteboard] setString:FYExtraStr([[_comments objectAtIndex:row] objectForKey:@"text"], @"")];
    else if (b == 1) { [_comments removeObjectAtIndex:row]; [self saveComments]; [self.tableView reloadData]; }
}
- (void)dealloc { [_bid release]; [_iid release]; [_paraText release]; [_comments release]; [super dealloc]; }
@end
