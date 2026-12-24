#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 site_v5.py 中所有剩余的 var(--fy-xxx) 替换为硬编码值（iOS 6 兼容）。"""

import re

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

for old, new in REPLACEMENTS:
    content = content.replace(old, new)

# 检查剩余
remaining = re.findall(r'var\(--fy-[^)]+\)', content)
if remaining:
    print(f'WARNING: 仍有 {len(remaining)} 个 var(--fy-*) 未替换: {set(remaining)}')
else:
    print('所有 var(--fy-*) 已替换完毕')

with open('E:/fengyue/site_v5.py', 'w', encoding='utf-8') as f:
    f.write(content)
print('完成')
