# -*- coding: utf-8 -*-
import io
src = r'E:\fengyue\site_v2.py'
dst = r'E:\fengyue\site_v3.py'
s = io.open(src, encoding='utf-8').read()
# fqapp Material 3 design language
rep = {
    '#b98a6a': '#EF5038',   # brand orange
    '#c65f3c': '#D9412A',   # accent darker orange
    '#f4f1ee': '#F4F3EF',   # paper canvas
    '#ece4db': '#F4F3EF',   # pc bg
    '#ece2d8': '#E7E2D8',   # border
    '#f0ece7': '#F4F3EF',   # pc body bg
    '#7a5a48': '#8A6A52',   # secondary
}
for a,b in rep.items():
    s = s.replace(a,b)
# port 8091 keep
io.open(dst,'w',encoding='utf-8').write(s)
print('wrote',dst,len(s))