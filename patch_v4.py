# -*- coding: utf-8 -*-
import io
src = r'E:\fengyue\site_v2.py'
dst = r'E:\fengyue\site_v4.py'
s = io.open(src, encoding='utf-8').read()
rep = {
    '#b98a6a': '#EF5038', '#c65f3c': '#D9412A',
    '#f4f1ee': '#F4F3EF', '#ece4db': '#F4F3EF', '#ece2d8': '#E7E2D8',
    '#f0ece7': '#F4F3EF', '#7a5a48': '#8A6A52', '#4a3a30': '#262522',
    '#5a3a26': '#262522', '#c65f3c': '#D9412A',
}
for a,b in rep.items():
    s = s.replace(a,b)
old = """    body = (f'<p class="tip">搜索番茄小说，在线阅读</p>{search}'
            f'<div class="section-title">热门推荐</div>{"".join(recs[1:])}'
            f'<p class="tip">枫阅 · 枫林云盘</p>')
    return page('枫阅', body, tab='search', user=user)"""
new = """    cats = ['玄幻','都市','仙侠','历史','科幻','游戏','悬疑','言情']
    chips = ''.join('<a class="chip" href="/search?q=' + urllib.parse.quote(c) + '">' + c + '</a>' for c in cats)
    colors = ['#EF5038','#3E6A72','#8A6A52','#6B7A9A','#A06A8A','#A08A4A']
    card_html = ''.join(
        '<a class="bcard" href="/search?q=' + urllib.parse.quote(nm) + '"><span class="bcov" style="background:' + colors[i % 6] + '">' + nm[:1] + '</span><span class="bmeta"><b>' + nm + '</b><small>' + au + '</small></span></a>'
        for i, (nm, au) in enumerate(RECOMMEND))
    body = (f'<p class="tip">搜索番茄小说，在线阅读</p>{search}'
            f'<div class="chips">{chips}</div>'
            f'<div class="section-title">热门推荐</div>{card_html}'
            f'<p class="tip">枫阅 · FENGYUE</p>')
    return page('枫阅', body, tab='search', user=user)"""
if old in s:
    s = s.replace(old, new)
    print('home replaced')
else:
    print('home pattern NOT found')
extra = """
/* fqapp style */
.chips{white-space:nowrap;overflow-x:auto;margin:6px 0 16px;padding-bottom:4px;}
.chips .chip{display:inline-block;padding:7px 15px;margin:0 6px 0 0;background:#fff;
 border:1px solid #E7E2D8;border-radius:18px;color:#8A6A52;text-decoration:none;font-size:13px;}
.bcard{display:-webkit-box;-webkit-box-align:center;background:#fff;border:1px solid #E7E2D8;
 border-radius:12px;padding:10px;margin-bottom:9px;text-decoration:none;color:#262522;}
.bcov{width:46px;height:62px;border-radius:6px;margin-right:12px;color:#fff;font-size:19px;
 font-weight:bold;display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:center;}
.bmeta b{font-size:15px;} .bmeta small{display:block;font-size:12px;color:#a08e80;margin-top:5px;}
"""
s = s.replace("body.night{background:#1c1a18", extra + "body.night{background:#1c1a18")
io.open(dst,'w',encoding='utf-8').write(s)
print('wrote', dst, len(s))