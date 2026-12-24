#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 CSS 中的 var(--fy-xxx) 替换为硬编码值，确保 iOS 6 兼容。"""

REPLACEMENTS = [
    ('var(--fy-accent)', '#EF5038'),
    ('var(--fy-accent-dark)', '#D9412A'),
    ('var(--fy-paper)', '#F5F4F0'),
    ('var(--fy-card)', '#FFFFFF'),
    ('var(--fy-ink)', '#262522'),
    ('var(--fy-ink-sub)', '#8A7E72'),
    ('var(--fy-ink-light)', '#A08E80'),
    ('var(--fy-line)', '#EDE9E2'),
    ('var(--fy-line-strong)', '#E7E2D8'),
    ('var(--fy-night-bg)', '#1c1a18'),
    ('var(--fy-night-card)', '#2b2723'),
    ('var(--fy-night-ink)', '#d9cfc4'),
    ('var(--fy-night-sub)', '#c9bfb5'),
    ('var(--fy-ps-bg)', '#000000'),
    ('var(--fy-ps-card)', '#111111'),
    ('var(--fy-radius)', '12px'),
    ('var(--fy-radius-pill)', '20px'),
    ('var(--fy-shadow)', '0 1px 4px rgba(120,90,60,.05)'),
    ('var(--fy-shadow-md)', '0 4px 12px rgba(90,58,38,.10)'),
]

with open('E:/fengyue/site_v5.py', 'r', encoding='utf-8') as f:
    content = f.read()

# 只替换 CSS 块（在 PC_CSS 定义之前），PC_CSS 和 CSS 块都需要替换
# 找到 CSS 块开始和 JS 块开始
css_start = content.find('# ===== 手机 CSS')
js_start = content.find("'''\n\nJS = '''")

if css_start == -1 or js_start == -1:
    print('ERROR: 找不到 CSS 或 JS 块边界')
else:
    css_block = content[css_start:js_start]
    new_css_block = css_block
    for old, new in REPLACEMENTS:
        new_css_block = new_css_block.replace(old, new)
    
    # 检查是否还有 var(--fy-*) 剩余
    import re
    remaining = re.findall(r'var\(--fy-[^)]+\)', new_css_block)
    if remaining:
        print(f'WARNING: 仍有 {len(remaining)} 个 var(--fy-*) 未替换: {set(remaining)}')
    else:
        print('所有 var(--fy-*) 已替换完毕')
    
    new_content = content[:css_start] + new_css_block + content[js_start:]
    with open('E:/fengyue/site_v5.py', 'w', encoding='utf-8') as f:
        f.write(new_content)
    print('CSS var 替换完成')
