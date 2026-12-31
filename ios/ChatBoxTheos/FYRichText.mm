#import "FYRichText.h"
#import <objc/runtime.h>
#include <ctype.h>

// iOS6 UIKit 已声明 NSFontAttributeName / NSForegroundColorAttributeName（实际键值为 NSFont / NSColor）
// 必须使用 SDK 常量而非同名字符串字面量，否则 iOS6 的 UILabel 无法识别字体与颜色属性
static NSString *FYAttrFont(void) { return NSFontAttributeName; }
static NSString *FYAttrColor(void) { return NSForegroundColorAttributeName; }
static NSString *FYAttrLink(void) { return @"NSLinkAttributeName"; }

static NSString *FYUnescapeHTML(NSString *s)
{
    NSMutableString *m = [NSMutableString stringWithString:s];
    [m replaceOccurrencesOfString:@"&lt;" withString:@"<" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"&gt;" withString:@">" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"&quot;" withString:@"\"" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"&#39;" withString:@"'" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"&apos;" withString:@"'" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"&nbsp;" withString:@" " options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"&amp;" withString:@"&" options:0 range:NSMakeRange(0, m.length)];
    return m;
}

static NSString *FYStripHTML(NSString *s)
{
    NSMutableString *m = [NSMutableString stringWithString:s ?: @""];
    [m replaceOccurrencesOfString:@"<script" withString:@"\u0001script" options:NSCaseInsensitiveSearch range:NSMakeRange(0, m.length)];
    NSRange r = NSMakeRange(0, m.length);
    while (1) {
        NSRange a = [m rangeOfString:@"<script" options:NSCaseInsensitiveSearch range:r];
        if (a.location == NSNotFound) break;
        NSRange b = [m rangeOfString:@"</script>" options:NSCaseInsensitiveSearch range:NSMakeRange(a.location, m.length - a.location)];
        NSInteger from = a.location;
        NSInteger to = (b.location == NSNotFound) ? m.length : NSMaxRange(b);
        [m deleteCharactersInRange:NSMakeRange(from, to - from)];
        r = NSMakeRange(from, m.length - from);
    }
    [m replaceOccurrencesOfString:@"<br/>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"<br>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"</p>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"</div>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"</li>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"</h1>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"</h2>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"</h3>" withString:@"\n" options:NSCaseInsensitiveSearch range:NSMakeRange(0, m.length)];
    r = NSMakeRange(0, m.length);
    while (1) {
        NSRange a = [m rangeOfString:@"<" options:0 range:r];
        if (a.location == NSNotFound) break;
        NSRange b = [m rangeOfString:@">" options:0 range:NSMakeRange(a.location, m.length - a.location)];
        if (b.location == NSNotFound) break;
        [m deleteCharactersInRange:NSMakeRange(a.location, NSMaxRange(b) - a.location)];
        r = NSMakeRange(a.location, m.length - a.location);
    }
    return FYUnescapeHTML(m);
}

static NSString *FYMathUnicode(NSString *tex)
{
    NSMutableString *s = [NSMutableString stringWithString:tex ?: @""];
    NSDictionary *sym = [NSDictionary dictionaryWithObjectsAndKeys:
        @"α", @"alpha", @"β", @"beta", @"γ", @"gamma", @"δ", @"delta", @"ε", @"epsilon",
        @"θ", @"theta", @"λ", @"lambda", @"μ", @"mu", @"π", @"pi", @"σ", @"sigma", @"ω", @"omega",
        @"Δ", @"Delta", @"Σ", @"Sigma", @"Ω", @"Omega", @"∞", @"infty", @"×", @"times",
        @"·", @"cdot", @"÷", @"div", @"±", @"pm", @"≤", @"leq", @"≥", @"geq", @"≠", @"neq",
        @"≈", @"approx", @"→", @"to", @"⇒", @"Rightarrow", @"∀", @"forall", @"∃", @"exists",
        @"∈", @"in", @"∑", @"sum", @"∏", @"prod", @"∫", @"int", @"√", @"sqrt", @"∂", @"partial",
        @"∇", @"nabla", @"∠", @"angle", @"⊥", @"perp", @"½", @"frac12", @"¼", @"frac14", nil];
    // \frac{a}{b} -> a/b，支持一层嵌套
    NSRange r = NSMakeRange(0, s.length);
    while (1) {
        NSRange a = [s rangeOfString:@"\\frac{" options:0 range:NSMakeRange(r.location, s.length - r.location)];
        if (a.location == NSNotFound) break;
        NSInteger p = NSMaxRange(a);
        NSInteger depth = 1, q = -1;
        for (NSInteger i = p; i < (NSInteger)s.length; i++) {
            unichar c = [s characterAtIndex:i];
            if (c == '{') depth++;
            else if (c == '}') { depth--; if (depth == 0) { q = i; break; } }
        }
        if (q < 0 || q + 2 >= (NSInteger)s.length || [s characterAtIndex:q + 1] != '{') break;
        NSInteger d2 = 1, q2 = -1;
        for (NSInteger i = q + 2; i < (NSInteger)s.length; i++) {
            unichar c = [s characterAtIndex:i];
            if (c == '{') d2++;
            else if (c == '}') { d2--; if (d2 == 0) { q2 = i; break; } }
        }
        if (q2 < 0) break;
        NSString *num = [s substringWithRange:NSMakeRange(p, q - p)];
        NSString *den = [s substringWithRange:NSMakeRange(q + 2, q2 - (q + 2))];
        [s replaceCharactersInRange:NSMakeRange(a.location, q2 + 1 - a.location)
                          withString:[NSString stringWithFormat:@"(%@)/(%@)", num, den]];
        r = NSMakeRange(NSMaxRange(a), s.length - NSMaxRange(a));
    }
    [s replaceOccurrencesOfString:@"\\sqrt{" withString:@"√(" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"\\left" withString:@"" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"\\right" withString:@"" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"\\displaystyle" withString:@"" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"\\textstyle" withString:@"" options:0 range:NSMakeRange(0, s.length)];
    NSDictionary *sup = [NSDictionary dictionaryWithObjectsAndKeys:
        @"⁰", @"0", @"¹", @"1", @"²", @"2", @"³", @"3", @"⁴", @"4",
        @"⁵", @"5", @"⁶", @"6", @"⁷", @"7", @"⁸", @"8", @"⁹", @"9", nil];
    r = NSMakeRange(0, s.length);
    while (1) {
        NSRange a = [s rangeOfString:@"^" options:0 range:r];
        if (a.location == NSNotFound) break;
        NSInteger p = a.location + 1;
        if (p >= (NSInteger)s.length) break;
        NSString *rep = nil; NSInteger len = 1;
        if ([s characterAtIndex:p] == '{') {
            NSRange b = [s rangeOfString:@"}" options:0 range:NSMakeRange(p + 1, s.length - p - 1)];
            if (b.location == NSNotFound) break;
            NSString *inner = [s substringWithRange:NSMakeRange(p + 1, b.location - p - 1)];
            NSMutableString *out = [NSMutableString string];
            for (int i = 0; i < (int)inner.length; i++) {
                NSString *ch = [inner substringWithRange:NSMakeRange(i, 1)];
                [out appendFormat:@"%@", [sup objectForKey:ch] ?: ch];
            }
            rep = out; len = NSMaxRange(b) - a.location;
        } else {
            NSString *ch = [s substringWithRange:NSMakeRange(p, 1)];
            rep = [sup objectForKey:ch] ?: ch;
            len = 2;
        }
        [s replaceCharactersInRange:NSMakeRange(a.location, len) withString:rep ?: @""];
        r = NSMakeRange(a.location + (rep ? rep.length : 0), s.length - a.location - (rep ? rep.length : 0));
    }
    [s replaceOccurrencesOfString:@"_{" withString:@"_" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"{" withString:@"" options:0 range:NSMakeRange(0, s.length)];
    [s replaceOccurrencesOfString:@"}" withString:@"" options:0 range:NSMakeRange(0, s.length)];
    // 命令替换
    NSMutableString *out = [NSMutableString string];
    NSInteger i = 0;
    while (i < (NSInteger)s.length) {
        if ([s characterAtIndex:i] == '\\' && i + 1 < (NSInteger)s.length) {
            NSInteger j = i + 1;
            while (j < (NSInteger)s.length && isalpha([s characterAtIndex:j])) j++;
            if (j > i + 1) {
                NSString *cmd = [s substringWithRange:NSMakeRange(i + 1, j - i - 1)];
                [out appendFormat:@"%@", [sym objectForKey:cmd] ?: cmd];
                i = j; continue;
            }
            i++; continue;
        }
        [out appendFormat:@"%C", [s characterAtIndex:i]];
        i++;
    }
    return out;
}

static NSString *FYMathToPlain(NSString *s)
{
    // 去掉 $$ 与 $ 定界符，把常见 LaTeX 命令转成可读 Unicode
    NSMutableString *m = [NSMutableString stringWithString:s ?: @""];
    [m replaceOccurrencesOfString:@"$$" withString:@"\n" options:0 range:NSMakeRange(0, m.length)];
    NSRange r = NSMakeRange(0, m.length);
    while (1) {
        NSRange a = [m rangeOfString:@"$" options:0 range:r];
        if (a.location == NSNotFound) break;
        NSRange b = [m rangeOfString:@"$" options:0 range:NSMakeRange(a.location + 1, m.length - a.location - 1)];
        if (b.location == NSNotFound) break;
        NSString *tex = [m substringWithRange:NSMakeRange(a.location + 1, b.location - a.location - 1)];
        NSString *plain = [NSString stringWithFormat:@" %@ ", FYMathUnicode(tex)];
        [m replaceCharactersInRange:NSMakeRange(a.location, NSMaxRange(b) - a.location) withString:plain];
        r = NSMakeRange(a.location + plain.length, m.length - a.location - plain.length);
    }
    return m;
}

static NSString *FYMarkdownToPlain(NSString *s)
{
    NSMutableString *m = [NSMutableString stringWithString:FYMathToPlain(FYStripHTML(s))];
    [m replaceOccurrencesOfString:@"```" withString:@"" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"**" withString:@"" options:0 range:NSMakeRange(0, m.length)];
    [m replaceOccurrencesOfString:@"`" withString:@"" options:0 range:NSMakeRange(0, m.length)];
    NSRange r = NSMakeRange(0, m.length);
    while (1) {
        NSRange a = [m rangeOfString:@"[" options:0 range:r];
        if (a.location == NSNotFound) break;
        NSRange mid = [m rangeOfString:@"](" options:0 range:NSMakeRange(a.location + 1, m.length - a.location - 1)];
        if (mid.location == NSNotFound) break;
        NSRange end = [m rangeOfString:@")" options:0 range:NSMakeRange(mid.location + 2, m.length - mid.location - 2)];
        if (end.location == NSNotFound) break;
        NSString *label = [m substringWithRange:NSMakeRange(a.location + 1, mid.location - a.location - 1)];
        [m replaceCharactersInRange:NSMakeRange(a.location, NSMaxRange(end) - a.location) withString:label];
        r = NSMakeRange(a.location + label.length, m.length - a.location - label.length);
    }
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *line in [m componentsSeparatedByString:@"\n"]) {
        NSString *t = line;
        if ([t hasPrefix:@"#"]) {
            NSInteger k = 0;
            while (k < (int)t.length && [t characterAtIndex:k] == '#') k++;
            if (k < (int)t.length && [t characterAtIndex:k] == ' ') t = [t substringFromIndex:k + 1];
        } else if ([t hasPrefix:@"- "] || [t hasPrefix:@"* "]) {
            t = [@"• " stringByAppendingString:[t substringFromIndex:2]];
        }
        [lines addObject:t];
    }
    return [lines componentsJoinedByString:@"\n"];
}

@implementation FYRichText

+ (NSString *)plainText:(NSString *)s
{
    return FYMarkdownToPlain(s);
}

+ (NSAttributedString *)attributedText:(NSString *)s
                                  font:(UIFont *)font
                                 color:(UIColor *)color
                            linkColor:(UIColor *)linkColor
{
    UIFont *f = font ?: [UIFont systemFontOfSize:14];
    UIColor *c = color ?: [UIColor blackColor];
    UIColor *lc = linkColor ?: c;
    NSString *plain = FYMarkdownToPlain(s);
    NSMutableAttributedString *as = [[[NSMutableAttributedString alloc] initWithString:plain] autorelease];
    [as addAttribute:FYAttrFont() value:f range:NSMakeRange(0, as.length)];
    [as addAttribute:FYAttrColor() value:c range:NSMakeRange(0, as.length)];
    if (!plain.length) return as;
    UIFont *bold = [UIFont boldSystemFontOfSize:f.pointSize];
    UIFont *head = [UIFont boldSystemFontOfSize:f.pointSize + 2];
    UIFont *code = [UIFont fontWithName:@"Courier" size:MAX(10, f.pointSize - 1)] ?: f;
    // 标题行加粗放大
    NSArray *lines = [plain componentsSeparatedByString:@"\n"];
    NSInteger pos = 0;
    for (NSString *line in lines) {
        if ([line hasPrefix:@"#"] || [line hasPrefix:@"• "]) {
            [as addAttribute:FYAttrFont() value:head range:NSMakeRange(pos, line.length)];
        }
        pos += line.length + 1;
    }
    // 行内等宽代码与数学公式着色
    NSRange r = NSMakeRange(0, plain.length);
    while (1) {
        NSRange a = [plain rangeOfString:@"`" options:0 range:r];
        if (a.location == NSNotFound) break;
        NSRange b = [plain rangeOfString:@"`" options:0 range:NSMakeRange(a.location + 1, plain.length - a.location - 1)];
        if (b.location == NSNotFound) break;
        [as addAttribute:FYAttrFont() value:code range:NSMakeRange(a.location + 1, b.location - a.location - 1)];
        [as addAttribute:FYAttrColor() value:lc range:NSMakeRange(a.location + 1, b.location - a.location - 1)];
        r = NSMakeRange(b.location + 1, plain.length - b.location - 1);
    }
    // 链接着色
    r = NSMakeRange(0, plain.length);
    while (1) {
        NSRange a = [plain rangeOfString:@"http" options:0 range:r];
        if (a.location == NSNotFound) break;
        NSInteger j = a.location;
        while (j < (int)plain.length && !isspace([plain characterAtIndex:j]) && [plain characterAtIndex:j] != 0xFF0C
               && [plain characterAtIndex:j] != 0x3002 && [plain characterAtIndex:j] != ')' && [plain characterAtIndex:j] != ']') j++;
        if (j > a.location + 4) {
            [as addAttribute:FYAttrColor() value:lc range:NSMakeRange(a.location, j - a.location)];
            [as addAttribute:FYAttrLink() value:[plain substringWithRange:NSMakeRange(a.location, j - a.location)]
                   range:NSMakeRange(a.location, j - a.location)];
        }
        r = NSMakeRange(MAX(j, (NSInteger)a.location + 1), plain.length - MAX(j, (NSInteger)a.location + 1));
    }
    (void)bold;
    return as;
}

@end
