# -*- coding: utf-8 -*-
"""枫阅 — iOS6/iPhone4s 兼容的番茄小说网页端。
依赖本地 fanqie-lite-api（18921）提供签名与解密。
纯标准库，无第三方依赖。监听 0.0.0.0:8091。
"""
import os
import re
import json
import html
import time
import asyncio
import zipfile
import threading
import urllib.request
import urllib.parse
import urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = 8091
API = 'http://127.0.0.1:18921'
BASE = os.path.dirname(os.path.abspath(__file__))
DL_DIR = os.path.join(BASE, 'downloads')
os.makedirs(DL_DIR, exist_ok=True)
# TTS 听书（edge-tts）缓存
AUDIO_DIR = os.path.join(BASE, 'audio')
os.makedirs(AUDIO_DIR, exist_ok=True)
VOICES = {'xiaoxiao': 'zh-CN-XiaoxiaoNeural', 'yunxi': 'zh-CN-YunxiNeural',
          'xiaoyi': 'zh-CN-XiaoyiNeural'}


def tts_generate(text, key, voice='xiaoxiao'):
    """用 edge-tts 生成语音缓存到 audio/<key>.mp3，返回路径或 None。"""
    path = os.path.join(AUDIO_DIR, key + '.mp3')
    if os.path.isfile(path) and os.path.getsize(path) > 0:
        return path
    text = text[:4000]  # 单章太长限制长度（约 8-10 分钟）
    try:
        import edge_tts
        async def _gen():
            c = edge_tts.Communicate(text, VOICES.get(voice, VOICES['xiaoxiao']))
            await c.save(path)
        asyncio.run(_gen())
        return path if os.path.isfile(path) and os.path.getsize(path) > 0 else None
    except Exception:
        return None
# 下载任务状态：{安全文件名: {'title':..,'total':..,'done':..,'status':..,'file':..}}
JOBS = {}
JLOCK = threading.Lock()


def safe_name(s):
    return re.sub(r'[\\/:*?"<>|\r\n]', '_', str(s)).strip()[:80]


TOKEN = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'token.txt'),
             encoding='utf-8').read().strip() if os.path.exists(
    os.path.join(os.path.dirname(os.path.abspath(__file__)), 'token.txt')) else 'fengyue2026'


def api(path, **params):
    """调用后端 API，返回 data 字段（失败返回 None）。"""
    url = API + path
    if params:
        url += '?' + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={'Authorization': 'Bearer ' + TOKEN})
    try:
        with urllib.request.urlopen(req, timeout=45) as r:
            obj = json.load(r)
        if obj.get('code') not in (0, 200, None):
            return None
        # 上游原样透传时 data 可能为 None，此时返回整个对象（search_tabs 在顶层）
        return obj.get('data') if obj.get('data') is not None else obj
    except Exception:
        return None


CSS = '''
body{margin:0;padding:0;font-family:-webkit-system-font,"Helvetica Neue",Helvetica,Arial,sans-serif;
 background:#f4f1ee;color:#4a3a30;font-size:15px;-webkit-text-size-adjust:100%;}
header{background:#b98a6a;color:#fff;padding:13px 14px;
 box-shadow:0 1px 3px rgba(90,58,38,.25);position:relative;}
header a{color:#fff;text-decoration:none;}
header h1{margin:0;font-size:19px;font-weight:bold;letter-spacing:2px;}
header .sub{font-size:11px;opacity:.85;letter-spacing:1px;margin-top:2px;}
.wrap{padding:12px 12px 68px;min-height:420px;}
form.search{display:block;margin:0 0 14px 0;}
form.search input[type=text]{width:64%;padding:11px 12px;border:1px solid #e0d3c6;border-radius:9px 0 0 9px;
 font-size:15px;background:#fff;color:#4a3a30;-webkit-appearance:none;box-sizing:border-box;}
form.search input[type=submit]{width:32%;padding:11px 0;border:0;border-radius:0 9px 9px 0;
 background:#c65f3c;color:#fff;font-size:15px;font-weight:bold;-webkit-appearance:none;box-sizing:border-box;
 box-shadow:0 1px 2px rgba(198,95,60,.4);}
ul.list{list-style:none;margin:0;padding:0;}
ul.list li{margin:0 0 9px 0;}
ul.list li a{display:block;background:#fff;border:1px solid #ece2d8;border-radius:11px;
 padding:12px 13px;text-decoration:none;color:#4a3a30;-webkit-tap-highlight-color:rgba(185,138,106,.3);
 box-shadow:0 1px 2px rgba(90,58,38,.06);}
ul.list li a:active{background:#faf6f2;}
.ttl{font-size:15px;font-weight:bold;word-break:break-all;line-height:1.4;}
.meta{font-size:12px;color:#a08e80;margin-top:5px;}
.pages{margin:16px 0;text-align:center;font-size:14px;}
.pages a{display:inline-block;background:#fff;border:1px solid #d8cabc;border-radius:8px;
 padding:8px 16px;margin:0 5px;text-decoration:none;color:#7a5a48;}
.empty{text-align:center;color:#a08e80;padding:40px 0;}
.art{background:#fff;border:1px solid #ece2d8;border-radius:11px;padding:15px;
 box-shadow:0 1px 2px rgba(90,58,38,.06);}
.art h2{font-size:19px;margin:0 0 5px 0;color:#5a3a26;line-height:1.35;}
.art .body{font-size:17px;line-height:1.9;color:#3a2d24;word-break:break-all;}
.art .body p{margin:0 0 1em 0;text-indent:2em;}
.nav{display:block;background:#b98a6a;color:#fff;text-align:center;padding:12px;
 border-radius:9px;text-decoration:none;margin-top:12px;font-size:15px;font-weight:500;
 -webkit-tap-highlight-color:rgba(185,138,106,.3);}
.nav:active{opacity:.85;}
.tip{font-size:12px;color:#a08e80;text-align:center;padding:11px;line-height:1.6;}
.fav{display:block;text-align:center;color:#c65f3c;font-size:14px;padding:11px;
 text-decoration:none;border:1px solid #e6d5c8;border-radius:9px;background:#fff;margin-top:11px;}
.section-title{font-size:13px;color:#8a7668;margin:16px 2px 8px;font-weight:bold;letter-spacing:1px;}
/* 底部 Tab 栏 */
.tabbar{position:fixed;bottom:0;left:0;right:0;height:56px;background:#fff;
 border-top:1px solid #ece2d8;display:-webkit-box;-webkit-box-orient:horizontal;z-index:10;}
.tabbar a{-webkit-box-flex:1;display:block;text-align:center;text-decoration:none;color:#a08e80;
 padding:7px 0 3px;font-size:11px;-webkit-tap-highlight-color:transparent;}
.tabbar a.on{color:#c65f3c;}
.tabbar .ti{font-size:24px;line-height:1.1;display:block;font-weight:bold;}
/* 书架卡片 */
.bookcard{display:-webkit-box;-webkit-box-align:center;padding:12px;}
.cover{width:52px;height:70px;border-radius:5px;margin-right:12px;
 display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:center;
 color:#fff;font-size:20px;font-weight:bold;box-shadow:0 2px 5px rgba(90,58,38,.2);
 -webkit-box-flex:0;}
.binfo{-webkit-box-flex:1;overflow:hidden;}
/* 阅读器设置 */
.readset{background:#fff;border:1px solid #ece2d8;border-radius:11px;padding:12px;margin-top:12px;}
.readset .row{display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:justify;padding:6px 0;}
.readset .row span{font-size:14px;color:#7a5a48;}
.readset .btns a{display:inline-block;padding:5px 12px;margin:0 3px;border:1px solid #d8cabc;
 border-radius:7px;text-decoration:none;color:#7a5a48;font-size:13px;}
.readset .btns a.sel{background:#c65f3c;color:#fff;border-color:#c65f3c;}
body.night{background:#1c1a18;color:#c9bfb5;}
body.night header{background:#2e2822;}
body.night .art,body.night .readset,body.night .tabbar{background:#2b2723;border-color:#3d362e;}
body.night .art .body,body.night .ttl,body.night .art h2{color:#d9cfc4;}
body.night ul.list li a{background:#2b2723;border-color:#3d362e;}
body.night .nav{background:#7a5a48;}
body.powersave{background:#000!important;color:#fff!important;}
body.powersave header{background:#111!important;}
body.powersave .art,body.powersave .readset,body.powersave .tabbar,body.powersave .userbar{background:#111!important;border-color:#333!important;}
body.powersave .art .body,body.powersave .ttl,body.powersave .art h2,body.powersave .meta,
body.powersave .section-title{color:#ccc!important;}
body.powersave ul.list li a{background:#111!important;border-color:#333!important;color:#fff!important;}
body.powersave .readset .btns a{background:#333!important;color:#fff!important;border-color:#555!important;}
@media (max-width:320px){header h1{font-size:17px;} .art .body{font-size:16px;} .wrap{padding-bottom:64px;}}
/* 电脑 / 平板宽屏适配：居中限宽、放大字号、工具栏居中 */
/* ==================== PC 端桌面布局 ==================== */
@media (min-width:860px){
 body{background:#ece4db;overflow-x:hidden;}
 .wrap{max-width:1200px;margin:0 auto;padding:0;}
 header{position:sticky;top:0;z-index:20;background:#b98a6a;box-shadow:0 2px 10px rgba(90,58,38,.12);}
 header h1{font-size:22px;text-align:center;letter-spacing:3px;}
 header .sub{font-size:11px;text-align:center;}
 /* 搜索框居中 */
 form.search{max-width:520px;margin:0 auto;display:flex;}
 form.search input[type=text]{flex:1;padding:12px 16px;border:1px solid #d8cabc;border-radius:10px 0 0 10px;font-size:16px;}
 form.search input[type=submit]{width:110px;padding:12px 0;border:0;border-radius:0 10px 10px 0;background:#c65f3c;color:#fff;font-size:16px;font-weight:bold;cursor:pointer;}
 .tabbar{display:none;}
 .pc-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(200px,1fr));gap:16px;margin-top:26px;}
 .pc-card{background:#fff;border:1px solid #ece2d8;border-radius:12px;padding:18px;text-decoration:none;color:#4a3a30;box-shadow:0 1px 3px rgba(90,58,38,.06);transition:all .2s;}
 .pc-card:hover{transform:translateY(-2px);box-shadow:0 6px 16px rgba(90,58,38,.14);border-color:#c65f3c;}
 .pc-card .t{font-size:16px;font-weight:bold;color:#4a3a30;margin-bottom:6px;word-break:break-all;}
 .pc-card .m{font-size:12px;color:#a08e80;}
 ul.list li a{padding:16px 18px;}
 ul.list li a:active{background:#faf6f2;}
 .art .body{font-size:18px;line-height:2.1;}
 .nav{padding:14px 20px;font-size:16px;display:inline-block;min-width:140px;text-align:center;}
 .pc-btn{display:inline-block;background:#b98a6a;color:#fff;text-decoration:none;padding:10px 20px;border-radius:8px;margin:8px 8px 0 0;font-size:15px;font-weight:500;cursor:pointer;}
 .pc-btn.red{background:#c65f3c;}
 .pc-btn.gray{background:#8a7668;}
 .pc-btn:hover{opacity:.92;}
 .section-title{font-size:13px;color:#8a7668;margin:26px 0 12px;font-weight:bold;letter-spacing:1px;}
 .empty{text-align:center;color:#a08e80;padding:60px 0;}
 .appitem a{padding:20px 8px;}
 .ico{font-size:34px;}
.lbl{font-size:14px;}
.readset{margin:24px 0;padding:20px;}
.readset .row{margin-bottom:10px;}
.readset .btns a{padding:6px 16px;font-size:14px;}
/* 设置页分组 */
.settings-box{margin-bottom:16px;}
.set-group{background:#fff;border:1px solid #ece2d8;border-radius:11px;margin-bottom:10px;overflow:hidden;}
.set-title{background:#f4f1ee;padding:10px 14px;font-size:13px;font-weight:bold;color:#8a7668;border-bottom:1px solid #ece2d8;}
.settings-box .readset{margin:0;border:none;}
.settings-box .readset .row{padding:10px 14px;}
 .appgrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:14px;margin-top:20px;}
 .appitem{padding:10px;}
 .install{margin:26px 0;}
}
@media (min-width:1200px){
 ul.list{-webkit-column-count:2;-moz-column-count:2;column-count:2;-webkit-column-gap:16px;column-gap:16px;}
 ul.list li{-webkit-column-break-inside:avoid;page-break-inside:avoid;break-inside:avoid;}
}
'''

JS = '''
function getFavs(){try{return JSON.parse(localStorage.getItem('fy_favs')||'[]');}catch(e){return [];}}
function saveFavs(a){try{localStorage.setItem('fy_favs',JSON.stringify(a));}catch(e){}}
function toggleFav(id,name){
 var a=getFavs(),found=false,n=[];
 for(var i=0;i<a.length;i++){if(a[i].id==id){found=true;}else{n.push(a[i]);}}
 if(!found){n.push({id:id,name:name});}
 saveFavs(n);
 renderFav(id);
}
function renderFav(id){
 var el=document.getElementById('favbtn');if(!el)return;
 var a=getFavs(),has=false;
 for(var i=0;i<a.length;i++){if(a[i].id==id)has=true;}
 el.innerHTML=has?'已加入书架 (点击移除)':'加入书架';
}
function loadShelf(){
 var a=getFavs(),box=document.getElementById('shelf');if(!box)return;
 if(a.length==0){box.innerHTML='<div class="empty">书架还是空的<br>搜索小说后点「加入书架」即可收藏</div>';return;}
 var colors=['#c65f3c','#b98a6a','#8a9a6a','#7a8fa8','#a8829a','#a8945a'];
 var h='<ul class="list">';
 for(var i=0;i<a.length;i++){
  var c=colors[i%colors.length];
  var nm=a[i].name||'未命名';
  h+='<li><a href="/book/'+a[i].id+'"><div class="bookcard">'+
     '<div class="cover" style="background:'+c+'">'+nm.substring(0,1)+'</div>'+
     '<div class="binfo"><div class="ttl">'+nm+'</div><div class="meta">点击进入目录 →</div></div>'+
     '</div></a></li>';
 }
 box.innerHTML=h+'</ul>';
}
/* 阅读器设置 */
var FONTS=[15,17,19,21,23],LINES=[1.6,1.9,2.2];
function getRead(){try{var o=JSON.parse(localStorage.getItem('fy_read')||'{}');return {font:o.font||1,line:o.line||1,night:o.night||0};}catch(e){return {font:1,line:1,night:0};}}
function saveRead(o){try{localStorage.setItem('fy_read',JSON.stringify(o));}catch(e){}}
function applyRead(){
 var o=getRead(),b=document.getElementById('rbody');
 if(b){b.style.fontSize=FONTS[o.font]+'px';b.style.lineHeight=LINES[o.line];}
 if(o.night){document.body.className='night';}else{document.body.className='';}
 var ps=localStorage.getItem('fy_powersave');
 if(ps==='1'){document.body.className='powersave';}
 var fs=document.getElementById('fs'+(o.font+1));
 if(fs)fs.className='sel';
 var ls=document.getElementById('ls'+(o.line+1));
 if(ls)ls.className='sel';
 var nb=document.getElementById('nightbtn');
 if(nb)nb.className=o.night?'sel':'';
}
function setFont(n){var o=getRead();o.font=n;saveRead(o);applyRead();}
function setLine(n){var o=getRead();o.line=n;saveRead(o);applyRead();}
function toggleNight(){var o=getRead();o.night=o.night?0:1;saveRead(o);applyRead();}
window.onload=function(){applyRead();var b=document.body;if(b.getAttribute('data-tab')){
 var el=document.getElementById('tab-'+b.getAttribute('data-tab'));if(el)el.className='on';}
 var psb=document.getElementById('psbtn');if(psb){psb.textContent=localStorage.getItem('fy_powersave')==='1'?'开启':'关闭';psb.className=localStorage.getItem('fy_powersave')==='1'?'sel':'';}};
'''


def page(title, body, tab=''):
    return f'''<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="default">
<title>{html.escape(title)}</title><style>{CSS}</style>
<script>{JS}</script></head><body data-tab="{tab}">
<header><a href="/app"><h1>枫阅</h1><div class="sub">FENGYUE · 阅读</div></a></header>
<div class="wrap">{body}</div>
<div class="tabbar">
<a id="tab-shelf" href="/shelf"><span class="ti">📚</span>书架</a>
<a id="tab-search" href="/"><span class="ti">🔍</span>搜索</a>
<a id="tab-app" href="/app"><span class="ti">⚙️</span>更多</a>
</div></body></html>'''


def make_epub(title, chapters, path):
    """用标准库生成最小合规 EPUB（iOS 图书 App 可打开）。
    chapters: [(章节标题, 正文文本), ...]
    """
    uid = 'fengyue-' + str(abs(hash(title)))
    esc = html.escape
    container = '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>'''
    opf = f'''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:title>{esc(title)}</dc:title><dc:creator>枫阅</dc:creator>
<dc:identifier id="uid">{uid}</dc:identifier><dc:language>zh-CN</dc:language>
</metadata>
<manifest>
<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
<item id="c1" href="chapter1.xhtml" media-type="application/xhtml+xml"/>
</manifest>
<spine><itemref idref="c1"/></spine>
</package>'''
    nav = f'''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>目录</title></head>
<body><nav epub:type="toc"><h1>目录</h1><ol>
{''.join(f'<li><a href="chapter1.xhtml">{esc(ct)}</a></li>' for ct, _ in chapters[:1])}
</ol></nav></body></html>'''
    all_body = ''.join(f'<h2>{esc(ct)}</h2>' + ''.join(
        f'<p>{esc(line.strip())}</p>' for line in body.splitlines() if line.strip())
        for ct, body in chapters)
    chapter = f'''<?xml version="1.0" encoding="UTF-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>{esc(title)}</title></head>
<body>{all_body}</body></html>'''
    with zipfile.ZipFile(path, 'w', zipfile.ZIP_DEFLATED) as z:
        z.writestr('mimetype', 'application/epub+zip', compress_type=zipfile.ZIP_STORED)
        z.writestr('META-INF/container.xml', container)
        z.writestr('OEBPS/content.opf', opf)
        z.writestr('OEBPS/nav.xhtml', nav)
        z.writestr('OEBPS/chapter1.xhtml', chapter)


def build_download(bid):
    """后台线程：分批取正文，拼成 txt 和 epub。"""
    with JLOCK:
        job = JOBS.get(str(bid))
    if not job:
        return
    try:
        info = api(f'/api/v1/books/{bid}') or {}
        title = info.get('title') or info.get('book_name') or str(bid)
        d = api(f'/api/v1/books/{bid}/directory') or {}
        items = d.get('item_data_list') or []
        ids = [str(x.get('item_id')) for x in items if x.get('item_id')]
        total = len(ids)
        with JLOCK:
            job['title'] = title
            job['total'] = total
            job['status'] = 'running'
        chapters = []
        BATCH = 80  # 每批章数，避免单次请求过大
        for i in range(0, total, BATCH):
            batch = ids[i:i + BATCH]
            full = api('/api/v1/chapters/full', book_id=bid, item_ids=','.join(batch)) or {}
            infos = full.get('item_infos') or {}
            for cid in batch:
                c = infos.get(cid) or {}
                ct = c.get('title') or '未命名章节'
                body = (c.get('content') or '').replace('\r', '')
                chapters.append((ct, body))
            with JLOCK:
                job['done'] = min(i + BATCH, total)
        safe = safe_name(title)
        # TXT
        fname = safe + '.txt'
        fpath = os.path.join(DL_DIR, fname)
        with open(fpath, 'w', encoding='utf-8') as f:
            f.write(f'{title}\n（枫阅导出）\n' + ''.join(
                f'\n\n{ct}\n\n{body}\n' for ct, body in chapters))
        # EPUB（iOS 图书 App 可直接打开）
        ename = safe + '.epub'
        epath = os.path.join(DL_DIR, ename)
        make_epub(title, chapters, epath)
        with JLOCK:
            job['status'] = 'done'
            job['file'] = fname
            job['epub'] = ename
            job['size'] = os.path.getsize(fpath)
    except Exception as e:
        with JLOCK:
            job['status'] = 'error'
            job['error'] = str(e)[:100]


def download_page(bid):
    with JLOCK:
        job = JOBS.get(str(bid))
        if not job:
            job = {'status': 'queued', 'done': 0, 'total': 0, 'title': '准备中'}
            JOBS[str(bid)] = job
        status = dict(job)
    # 文件丢失或状态失效时，重置任务重新生成（避免 getsize 崩溃）
    f = status.get('file')
    if f and not os.path.isfile(os.path.join(DL_DIR, f)):
        with JLOCK:
            JOBS[str(bid)] = {'status': 'queued', 'done': 0, 'total': 0, 'title': '准备中'}
        status = dict(JOBS[str(bid)])
    if status['status'] in ('queued', 'none'):
        threading.Thread(target=build_download, args=(bid,), daemon=True).start()
    if status['status'] == 'done' and status.get('file'):
        q = urllib.parse.quote(status['file'])
        eq = urllib.parse.quote(status.get('epub', ''))
        body = (f'<div class="art"><h2>{html.escape(status["title"])}</h2>'
                f'<div class="meta">已生成 · {os.path.getsize(os.path.join(DL_DIR, status["file"]))//1024} KB</div></div>'
                f'<a class="nav" href="/dl/{eq}" style="background:#c65f3c">📖 下载 EPUB（iPhone 图书 App 打开）</a>'
                f'<div class="tip">iPhone/iPad 建议用 EPUB，下载后用「图书」App 打开；TXT 在 iOS 上会直接显示文本。</div>'
                f'<a class="nav" href="/dl/{q}">下载 TXT</a>'
                f'<a class="nav" href="/book/{bid}" style="background:#7a5a48">返回目录</a>')
    elif status['status'] == 'error':
        body = (f'<div class="empty">下载失败：{html.escape(status.get("error", "未知错误"))}</div>'
                f'<a class="nav" href="/book/{bid}">返回目录</a>')
    else:
        pct = int(status['done'] * 100 / status['total']) if status['total'] else 0
        body = (f'<div class="art"><h2>{html.escape(status.get("title", "准备中"))}</h2>'
                f'<div class="meta">正在导出 {status["done"]}/{status["total"]} 章 · {pct}%</div>'
                f'<div class="tip">生成完成后会自动显示下载按钮，请刷新此页面</div></div>'
                f'<a class="nav" href="/download/{bid}">刷新进度</a>')
    return page('下载 - 枫阅', body)


def home():
    body = '''
<p class="tip">搜索番茄小说，在线阅读</p>
<form class="search" action="/search" method="get">
<input type="text" name="q" placeholder="输入书名或作者" autocapitalize="off" autocomplete="off">
<input type="submit" value="搜索"></form>
<p class="tip">枫阅 · 枫林云盘</p>'''
    return page('枫阅', body, tab='search')


def do_search(q, offset=0):
    d = api('/api/v1/search', query=q, offset=offset, tab_type=3, count=10)
    # 后端原样透传上游 JSON：search_tabs 在顶层（data 可能为 None）
    if isinstance(d, dict):
        tabs = d.get('search_tabs') or (d.get('data') or {}).get('search_tabs', [])
    else:
        tabs = []
    tabs = tabs if isinstance(tabs, list) else []
    books = []
    for tab in tabs:
        if tab.get('title') == '书籍' or str(tab.get('tab_type')) == '3':
            books = tab.get('data', [])
            break
    if not books and tabs:
        books = tabs[0].get('data', [])
    rows = []
    for item in books:
        b = (item.get('book_data') or [{}])[0]
        bid = b.get('book_id', '')
        name = b.get('book_name', '未知书名')
        author = b.get('author', '')
        words = b.get('word_number', '')
        rows.append(f'<li><a href="/book/{html.escape(str(bid))}">'
                    f'<div class="ttl">《{html.escape(str(name))}》</div>'
                    f'<div class="meta">{html.escape(str(author))} · {html.escape(str(words))}字</div></a></li>')
    qe = urllib.parse.quote(q)
    nav = '<div class="pages">'
    if offset > 0:
        nav += f'<a href="/search?q={qe}&offset={max(0,offset-10)}">上一页</a>'
    if len(books) >= 10:
        nav += f'<a href="/search?q={qe}&offset={offset+10}">下一页</a>'
    nav += '</div>'
    body = f'''<form class="search" action="/search" method="get">
<input type="text" name="q" value="{html.escape(q)}" autocapitalize="off">
<input type="submit" value="搜索"></form>
{f'<ul class="list">{"".join(rows)}</ul>' if rows else '<div class="empty">没有找到相关小说</div>'}
{nav}'''
    return page('搜索 - 枫阅', body, tab='search')


def show_book(bid):
    info = api(f'/api/v1/books/{bid}')
    title = '小说目录'
    if isinstance(info, dict):
        title = info.get('title') or info.get('book_name') or title
    d = api(f'/api/v1/books/{bid}/directory')
    items = (d or {}).get('item_data_list', []) if isinstance(d, dict) else []
    rows = []
    for it in items:
        iid = it.get('item_id', '')
        name = it.get('title', '未命名章节')
        rows.append(f'<li><a href="/read/{html.escape(str(bid))}/{html.escape(str(iid))}">'
                    f'<div class="ttl">{html.escape(str(name))}</div></a></li>')
    safe_title = html.escape(str(title)).replace("'", "\\'")
    body = (f'<div class="art"><h2>{html.escape(str(title))}</h2>'
            f'<div class="meta">共 {len(items)} 章</div></div>'
            f'<a class="fav" id="favbtn" href="javascript:toggleFav(\'{bid}\',\'{safe_title}\')">加入书架</a>'
            f'<script>renderFav(\'{bid}\');</script>'
            f'<a class="nav" href="/download/{bid}" style="margin-top:12px;background:#c65f3c">下载全书 TXT</a>'
            + (f'<ul class="list" style="margin-top:12px">{"".join(rows)}</ul>' if rows
               else '<div class="empty">目录加载失败，请稍后重试</div>'))
    return page(str(title) + ' - 枫阅', body)


def read_chapter(bid, iid):
    # 单章 /chapters/{item_id} 上游常返回空，改用 /chapters/full（已解密）
    d = api('/api/v1/chapters/full', book_id=bid, item_ids=iid)
    content = ''
    title = '正文'
    if isinstance(d, dict):
        infos = d.get('item_infos') or {}
        info = infos.get(str(iid)) or {}
        content = info.get('content', '')
        title = info.get('title') or d.get('title') or '正文'
    # 正文按换行分段
    paras = ''.join(f'<p>{html.escape(line.strip())}</p>' for line in content.splitlines() if line.strip())
    # 上一章/下一章：从目录算
    prev_link = next_link = ''
    dd = api(f'/api/v1/books/{bid}/directory')
    items = (dd or {}).get('item_data_list', []) if isinstance(dd, dict) else []
    ids = [str(x.get('item_id', '')) for x in items]
    if str(iid) in ids:
        i = ids.index(str(iid))
        if i > 0:
            prev_link = f'<a class="nav" href="/read/{bid}/{ids[i-1]}">← 上一章</a>'
        if i < len(ids) - 1:
            next_link = f'<a class="nav" href="/read/{bid}/{ids[i+1]}">下一章 →</a>'
    # 阅读器设置面板（字号/行距/夜间）
    settings = ('<div class="readset">'
                '<div class="row"><span>字号</span><div class="btns">'
                '<a id="fs1" href="javascript:setFont(0)">小</a>'
                '<a id="fs2" href="javascript:setFont(1)">中</a>'
                '<a id="fs3" href="javascript:setFont(2)">大</a>'
                '<a id="fs4" href="javascript:setFont(3)">特大</a>'
                '<a id="fs5" href="javascript:setFont(4)">超大</a>'
                '</div></div>'
                '<div class="row"><span>行距</span><div class="btns">'
                '<a id="ls1" href="javascript:setLine(0)">紧</a>'
                '<a id="ls2" href="javascript:setLine(1)">适中</a>'
                '<a id="ls3" href="javascript:setLine(2)">宽</a>'
                '</div></div>'
                '<div class="row"><span>模式</span><div class="btns">'
                '<a id="nightbtn" href="javascript:toggleNight()">夜间</a>'
                '</div></div></div>')
    js_save = (f'<script>try{{var h=JSON.parse(localStorage.getItem("fy_hist")||"[]");'
               f'h=[{{bid:"{bid}",iid:"{iid}",t:"{html.escape(str(title)).replace(chr(39), chr(92)+chr(39))}",'
               f'at:Date.now()}}].concat(h.filter(function(x){{return x.iid!="{iid}";}})).slice(0,50);'
               f'localStorage.setItem("fy_hist",JSON.stringify(h));}}catch(e){{}}</script>')
    body = (f'<a class="nav" href="/listen/{bid}/{iid}" style="background:#7a9a6a;margin-bottom:12px">♪ 听这一章</a>'
            f'<div class="art"><h2>{html.escape(str(title))}</h2>'
            f'<div class="body" id="rbody">{paras or "<p>正文加载失败，请稍后重试</p>"}</div></div>'
            f'{prev_link}{next_link}'
            f'<a class="nav" href="/book/{bid}" style="background:#7a5a48">返回目录</a>'
            f'{settings}{js_save}')
    return page(str(title) + ' - 枫阅', body)


def shelf_page():
    body = ('<div class="empty">加载书架中...</div>'
            '<div id="shelf"></div>'
            '<script>loadShelf();</script>')
    return page('书架 - 枫阅', body, tab='shelf')


def settings_page():
    body = ('<div class="section-title">阅读偏好</div>'
            '<div class="settings-box">'
            '<div class="set-group"><div class="set-title">字号/行距</div>'
            '<div class="readset"><div class="row"><span>字号</span><div class="btns">'
            '<a id="fs1" href="javascript:setFont(0)">小</a><a id="fs2" href="javascript:setFont(1)">中</a>'
            '<a id="fs3" href="javascript:setFont(2)">大</a><a id="fs4" href="javascript:setFont(3)">特大</a>'
            '<a id="fs5" href="javascript:setFont(4)">超大</a></div></div>'
            '<div class="row"><span>行距</span><div class="btns">'
            '<a id="ls1" href="javascript:setLine(0)">紧</a><a id="ls2" href="javascript:setLine(1)">适中</a>'
            '<a id="ls3" href="javascript:setLine(2)">宽</a></div></div>'
            '<div class="row"><span>模式</span><div class="btns">'
            '<a id="nightbtn" href="javascript:toggleNight()">夜间</a></div></div></div></div>'
            '<div class="set-group"><div class="set-title">系统</div>'
            '<div class="readset"><div class="row"><span>省电模式</span><div class="btns">'
            '<a id="psbtn" href="javascript:togglePowerSave()">关闭</a></div></div></div></div>'
            '<div class="set-group"><div class="set-title">关于</div>'
            '<div class="readset"><div class="row"><span>版本</span><div class="btns">'
            '<a class="sel">枫阅 v0.2.1</a></div></div></div></div>'
            '<script>'
            'function togglePowerSave(){var b=document.getElementById("psbtn");'
            'var on=b.textContent==="开启";b.textContent=on?"关闭":"开启";'
            'b.className=on?"":"sel";'
            'localStorage.setItem("fy_powersave",on?"0":"1");'
            'alert(on?"已关闭省电模式":"已开启省电模式：黑白主题，无动画，纯文本阅读");}'
            '</script></div>')
    return page('阅读设置 - 枫阅', body, tab='app')


def dlhelp_page():
    body = ('<div class="art"><h2>如何把小说保存到手机</h2>'
            '<div class="body" style="text-indent:0;font-size:14px;line-height:1.8">'
            '<p><b>iPhone / iPad：</b>下载 <b>EPUB</b> 后，Safari 会弹出保存，'
            '打开「图书」App 就能看到这本书，翻页、书签都支持。</p>'
            '<p><b>为什么 TXT 会直接显示文本？</b>iOS 不支持把 txt 存成文件，点开只在网页里显示，这是系统限制。</p>'
            '<p><b>电脑：</b>TXT 和 EPUB 都能正常下载到本地。</p>'
            '<p><b>离线阅读：</b>加入书架后，打开过的章节会缓存在手机里。</p>'
            '</div></div>')
    return page('下载说明 - 枫阅', body, tab='app')


def listen_page(bid, iid, voice='xiaoxiao'):
    """听书页：取章节正文 → edge-tts 生成 mp3 → 播放器。"""
    d = api('/api/v1/chapters/full', book_id=bid, item_ids=iid) or {}
    infos = d.get('item_infos') or {}
    info = infos.get(str(iid)) or {}
    content = info.get('content', '')
    title = info.get('title', '章节')
    if not content:
        return page('听书 - 枫阅',
                    '<div class="empty">章节内容加载失败，请稍后重试</div>'
                    f'<a class="nav" href="/read/{bid}/{iid}">返回阅读</a>')
    key = re.sub(r'[^A-Za-z0-9]', '', bid + iid + voice)[:60]
    path = tts_generate(content, key, voice)
    if not path:
        return page('听书 - 枫阅',
                    '<div class="empty">语音生成失败，请稍后重试</div>'
                    f'<a class="nav" href="/read/{bid}/{iid}">返回阅读</a>')
    qkey = urllib.parse.quote(key + '.mp3')
    cur = {'xiaoxiao': '晓晓(女)', 'yunxi': '云希(男)', 'xiaoyi': '晓伊(女)'}
    links = []
    for vk, vn in cur.items():
        cls = ' class="sel"' if vk == voice else ''
        links.append(f'<a{cls} href="/listen/{bid}/{iid}?v={vk}">{vn}</a>')
    voices = ('<div class="readset"><div class="row"><span>音色</span><div class="btns">'
              + ''.join(links) + '</div></div></div>')
    body = (f'<div class="art"><h2>♪ {html.escape(str(title))}</h2>'
            f'<div class="tip">枫阅听书 · 语音朗读</div></div>'
            f'<div class="art" style="margin-top:12px">'
            f'<audio controls preload="none" style="width:100%" src="/audio/{qkey}">'
            f'您的浏览器不支持音频播放</audio></div>'
            f'{voices}'
            f'<a class="nav" href="/read/{bid}/{iid}" style="background:#7a5a48">返回阅读</a>')
    return page('听书 - 枫阅', body)


def listenhelp_page():
    body = ('<div class="art"><h2>枫阅听书</h2>'
            '<div class="body" style="text-indent:0;font-size:14px;line-height:1.8">'
            '<p>在任意章节的阅读页，点顶部绿色的<b>「♪ 听这一章」</b>即可语音朗读。</p>'
            '<p>支持 3 种音色：晓晓(女)、云希(男)、晓伊(女)，可在听书页切换。</p>'
            '<p>首次生成需要几十秒（服务端合成语音），之后会缓存，再听就是秒开。</p>'
            '<p>点右下角切换音色，点「返回阅读」回到正文。</p>'
            '</div></div>')
    return page('听书说明 - 枫阅', body, tab='app')


def history_page():
    body = ('<div class="section-title">最近阅读</div>'
            '<div id="hist"></div>'
            '<script>'
            'function loadHist(){var b=document.getElementById("hist");if(!b)return;'
            'var h=[];try{h=JSON.parse(localStorage.getItem("fy_hist")||"[]");}catch(e){}'
            'if(!h.length){b.innerHTML="<div class=empty>还没有阅读记录</div>";return;}'
            'var s="<ul class=list>";'
            'for(var i=0;i<h.length&&i<30;i++){s+="<li><a href=/read/"+h[i].bid+"/"+h[i].iid+">'
            '<div class=ttl>"+h[i].t+"</div><div class=meta>继续阅读 →</div></a></li>";}'
            'b.innerHTML=s+"</ul>";}'
            'loadHist();</script>')
    return page('阅读历史 - 枫阅', body, tab='app')


def app_page():
    """应用主屏：添加到主屏幕后全屏运行，宫格入口。"""
    body = '''
<style>
.appgrid{display:-webkit-box;-webkit-box-orient:horizontal;-webkit-box-lines:multiple;-webkit-box-wrap:wrap;margin:8px 0;}
.appitem{width:33%;padding:8px;text-align:center;}
.appitem a{display:block;background:#fff;border:1px solid #e2d9d0;border-radius:12px;padding:16px 6px;
 text-decoration:none;color:#7a5a48;-webkit-tap-highlight-color:rgba(185,138,106,.3);}
.ico{font-size:30px;line-height:1.2;color:#c65f3c;font-weight:bold;}
.lbl{font-size:13px;margin-top:6px;}
.install{background:#fff;border:1px solid #d8cabc;border-radius:8px;padding:12px;margin:12px 0;
 font-size:13px;color:#7a5a48;line-height:1.6;}
</style>
<div class="section-title">阅读</div>
<div class="appgrid">
 <div class="appitem"><a href="/"><div class="ico">🔍</div><div class="lbl">搜索小说</div></a></div>
 <div class="appitem"><a href="/shelf"><div class="ico">📚</div><div class="lbl">我的书架</div></a></div>
 <div class="appitem"><a href="/history"><div class="ico">🕒</div><div class="lbl">阅读历史</div></a></div>
 <div class="appitem"><a href="/settings"><div class="ico">⚙️</div><div class="lbl">阅读设置</div></a></div>
 <div class="appitem"><a href="/install"><div class="ico">📱</div><div class="lbl">安装 IPA</div></a></div>
 <div class="appitem"><a href="/installremote"><div class="ico">🔗</div><div class="lbl">远程安装</div></a></div>
 <div class="appitem"><a href="/browsers"><div class="ico">🌐</div><div class="lbl">iOS6 浏览器</div></a></div>
 <div class="appitem"><a href="/listenhelp"><div class="ico">🎧</div><div class="lbl">听书说明</div></a></div>
 <div class="appitem"><a href="/dlhelp"><div class="ico">💾</div><div class="lbl">下载说明</div></a></div>
</div>
<div class="install"><b>安装到主屏幕</b><br>iPhone4s 请用 Safari 打开本页 → 点底部「分享」→「添加到主屏幕」，即可像 App 一样全屏使用枫阅。</div>
'''
    return page('枫阅 · 应用', body, tab='app')


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        path, qs = u.path, urllib.parse.parse_qs(u.query)

        def send(body, ctype='text/html; charset=utf-8', code=200):
            data = body.encode('utf-8') if isinstance(body, str) else body
            self.send_response(code)
            self.send_header('Content-Type', ctype)
            self.send_header('Cache-Control', 'no-cache')
            self.send_header('Content-Length', str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        try:
            if path == '/':
                send(home())
            elif path == '/search':
                q = qs.get('q', [''])[0].strip()
                if not q:
                    send(home())
                else:
                    try:
                        offset = int(qs.get('offset', ['0'])[0])
                    except ValueError:
                        offset = 0
                    send(do_search(q, offset))
            elif path.startswith('/book/'):
                send(show_book(path.split('/')[2]))
            elif path.startswith('/read/'):
                parts = path.split('/')
                send(read_chapter(parts[2], parts[3]))
            elif path.startswith('/listen/'):
                parts = path.split('/')
                voice = qs.get('v', ['xiaoxiao'])[0]
                send(listen_page(parts[2], parts[3], voice))
            elif path.startswith('/audio/'):
                name = urllib.parse.unquote(path[7:])
                if '/' in name or '\\' in name or not name.endswith('.mp3'):
                    self.send_error(403)
                    return
                fpath = os.path.join(AUDIO_DIR, name)
                if not os.path.isfile(fpath):
                    self.send_error(404)
                    return
                size = os.path.getsize(fpath)
                # 支持 Range 请求（Safari 播放器拖动需要）
                rng = self.headers.get('Range')
                start, end = 0, size - 1
                status = 200
                if rng and rng.startswith('bytes='):
                    try:
                        parts = rng[6:].split('-')
                        start = int(parts[0]) if parts[0] else 0
                        end = int(parts[1]) if parts[1] and parts[1] else size - 1
                        status = 206
                    except Exception:
                        start, end, status = 0, size - 1, 200
                self.send_response(status)
                self.send_header('Content-Type', 'audio/mpeg')
                self.send_header('Accept-Ranges', 'bytes')
                self.send_header('Content-Length', str(end - start + 1))
                if status == 206:
                    self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
                self.end_headers()
                with open(fpath, 'rb') as f:
                    f.seek(start)
                    remaining = end - start + 1
                    while remaining > 0:
                        chunk = f.read(min(65536, remaining))
                        if not chunk:
                            break
                        self.wfile.write(chunk)
                        remaining -= len(chunk)
            elif path.startswith('/download/'):
                send(download_page(path.split('/')[2]))
            elif path.startswith('/dl/'):
                name = urllib.parse.unquote(path[4:])
                if '/' in name or '\\' in name or not name.lower().endswith(('.txt', '.epub')):
                    self.send_error(403)
                    return
                fpath = os.path.join(DL_DIR, name)
                if not os.path.isfile(fpath):
                    self.send_error(404)
                    return
                size = os.path.getsize(fpath)
                mime = 'application/epub+zip' if name.lower().endswith('.epub') else 'application/octet-stream'
                self.send_response(200)
                self.send_header('Content-Type', mime)
                self.send_header('Content-Disposition',
                                 'attachment; filename*=UTF-8\'\'' + urllib.parse.quote(name))
                self.send_header('Content-Length', str(size))
                self.end_headers()
                with open(fpath, 'rb') as f:
                    while True:
                        chunk = f.read(65536)
                        if not chunk:
                            break
                        self.wfile.write(chunk)
            elif path == '/shelf':
                send(shelf_page())
            elif path == '/app':
                send(app_page())
            elif path == '/history':
                send(history_page())
            elif path == '/settings':
                send(settings_page())
            elif path == '/dlhelp':
                send(dlhelp_page())
            elif path == '/listenhelp':
                send(listenhelp_page())
            elif path == '/healthz':
                send('ok', 'text/plain; charset=utf-8')
            else:
                self.send_error(404)
        except Exception as e:
            send(page('错误 - 枫阅', f'<div class="empty">出错了：{html.escape(str(e))}</div>'))

    def log_message(self, fmt, *args):
        pass


if __name__ == '__main__':
    ThreadingHTTPServer(('0.0.0.0', PORT), Handler).serve_forever()
