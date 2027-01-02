# -*- coding: utf-8 -*-
"""枫阅 v2 — 番茄小说网页端。iPhone4s/iOS6 + PC 双端。
新增：账户注册登录、首页推荐、PC 独立 UI。
端口 8091。后端 fanqie-lite-api:18921。
"""
import os
import io
import re
import json
import html
import time
import asyncio
import hashlib
import base64
import secrets
import zipfile
import threading
import socket
import subprocess
import urllib.request
import urllib.parse
import urllib.error
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from concurrent.futures import ThreadPoolExecutor
import fydb  # SQLite 数据层（users/sessions/shelf/feedback/messages/progress）
import drama_transcode  # 短剧 HEVC -> H.264 按需转码
import fengxin_db  # 枫信 SQLite 数据层（注册/联系人/消息/机器人队列）
import cleanup  # 服务器缓存定期清理

PORT = 8091
# iOS6 OTA 直连端点：证书链为 Root YR（与 /cert/ISRG-Root-YR.crt 匹配），无 307 跳转
OTA_BASE = 'https://lyfl.148368.xyz:9394'

# ===== NeroNet OneBot (E://NeroNet) 枫信机器人链路 =====
NERONET_HTTP = 'http://127.0.0.1:3000'
NERONET_TOKEN = 'Hi03VDYw4rXSmfmnQ6mOTEtXewSqR1_sfYZICYzGeSw'
FX_DEFAULT_GROUP = fengxin_db.FX_DEFAULT_GROUP  # 175622735
FX_REG_CMD = '注册枫信'
FX_WEB_TOKENS = {}  # 枫信网页版登录令牌 token -> {user, qq, ts}


def fx_web_auth(tok):
    """校验枫信网页版令牌（30 天有效，访问自动续期）。"""
    d = FX_WEB_TOKENS.get(str(tok or ''))
    if not d or time.time() - d.get('ts', 0) > 30 * 86400:
        return None
    d['ts'] = time.time()
    return d


def fx_web_session_user(handler):
    """读取枫阅站点 cookie 对应的已登录用户名。"""
    ck = handler.headers.get('Cookie', '')
    for part in ck.split(';'):
        part = part.strip()
        if part.startswith('fy_sess='):
            return SESSIONS.get(part.split('=', 1)[1], '') or ''
    return ''


def fx_web_send(user, kind, cid, text, image_b64=''):
    """枫信网页版统一发送入口：QQ 群 / QQ 好友私聊 / App 内建群 / 原生枫信消息。"""
    acc = fengxin_db.account_get(user)
    if not acc:
        return {'code': -1, 'msg': '请先登录枫信'}
    qq = str(acc.get('qq') or fengxin_db.config_get('bot_qq', '3870092769'))
    text = str(text or '').strip()
    img = fx_clean_b64(image_b64)
    if not text and not img:
        return {'code': -1, 'msg': '内容不能为空'}
    body = text or ('[图片]' if img else '')
    if kind == 'group':
        gid = str(cid or FX_DEFAULT_GROUP)
        content = body if fengxin_db.is_direct_bot_user(user) else ('%s: %s' % (user, body))
        try:
            nr = neronet_action('send_group_msg', {'group_id': int(gid),
                                                   'message': fx_msg_segments(content, img)})
            if isinstance(nr, dict) and (nr.get('status') == 'failed' or nr.get('retcode') not in (None, 0)):
                reason = (nr.get('wording') or nr.get('message') or '机器人未能发到该群')
                fengxin_db.group_msg_add(gid, sender_user=user, source='app',
                                         text=text, raw=content, status='failed', image_b64=img)
                return {'code': -1, 'msg': str(reason)[:160], 'retry': True}
            m = fengxin_db.group_msg_add(gid, sender_user=user, source='app',
                                         text=text, raw=content, status='done', image_b64=img)
            return {'code': 0, 'message': m}
        except Exception as ex:
            return {'code': -1, 'msg': '群消息发送失败：%s' % ex, 'retry': True}
    if kind == 'qq_dm':
        peer = str(cid or '').strip()
        if not fengxin_db.qq_friend_get(user, peer):
            return {'code': -1, 'msg': '请先通过 QQ 给机器人发「加好友 %s」' % peer}
        content = body if fengxin_db.is_direct_bot_user(user) else ('%s: %s' % (user, body))
        try:
            neronet_action('send_private_msg', {'user_id': int(peer),
                                                'message': fx_msg_segments(content, img)})
            m = fengxin_db.qq_dm_add(user, peer, sender_user=user, source='app',
                                     text=text, image_b64=img)
            return {'code': 0, 'message': m}
        except Exception as ex:
            return {'code': -1, 'msg': '私聊发送失败：%s' % ex, 'retry': True}
    if kind == 'app_group':
        m = fengxin_db.app_group_msg_add(str(cid or ''), user, text=text, image_b64=img)
        return {'code': 0, 'message': m} if m else {'code': -1, 'msg': '群号无效或你不在该群'}
    if kind == 'native':
        m = fengxin_db.send(qq, str(cid or ''), text)
        return {'code': 0, 'message': m} if m else {'code': -1, 'msg': '发送失败，请确认对方 QQ 号'}
    return {'code': -1, 'msg': '未知会话类型'}


def neronet_action(action, params):
    """调用 E 盘 NeroNet OneBot HTTP 动作接口。"""
    url = fengxin_db.config_get('neronet_url', NERONET_HTTP).rstrip('/')
    tok = fengxin_db.config_get('neronet_token', NERONET_TOKEN)
    # NeroNet HTTP 端点从请求体根读取动作参数（如 group_id / message）；
    # 同时保留 action/params 字段以兼容包装式端点。
    body_obj = {'action': action, 'params': params}
    if isinstance(params, dict):
        for k, v in params.items():
            body_obj.setdefault(k, v)
    body = json.dumps(body_obj, ensure_ascii=False).encode('utf-8')
    req = urllib.request.Request(url + '/' + action, data=body,
        headers={'Authorization': 'Bearer ' + tok, 'Content-Type': 'application/json'}, method='POST')
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.loads(r.read().decode('utf-8', 'replace'))


def fx_clean_b64(v):
    v = str(v or '').strip()
    if v.startswith('data:') and ';base64,' in v:
        v = v.split(';base64,', 1)[1]
    if v.startswith('base64://'):
        v = v[9:]
    return v[:400000]


def fx_msg_segments(text, image_b64=''):
    segs = []
    if text:
        segs.append({'type': 'text', 'data': {'text': text}})
    ib = fx_clean_b64(image_b64)
    if ib:
        segs.append({'type': 'image', 'data': {'file': 'base64://' + ib}})
    return segs if segs else ''


def fx_bot_friend_ids():
    try:
        r = neronet_action('get_friend_list', {})
        return {str(x.get('user_id')): (x.get('remark') or x.get('nickname') or str(x.get('user_id')))
                for x in (r.get('data') or []) if isinstance(x, dict)}
    except Exception:
        return {}


def fx_bot_friends_sync(owner_user, force=False):
    """把机器人 QQ 好友自动同步到 App 可选好友列表（避免枫信好友页空、无法选择好友）。"""
    owner_user = str(owner_user or '').strip()
    if not owner_user or not fengxin_db.account_get(owner_user):
        return []
    friends = fengxin_db.qq_friends(owner_user)
    if friends and not force:
        return friends
    bot_friends = fx_bot_friend_ids()
    for qq, name in bot_friends.items():
        try:
            fengxin_db.qq_friend_add(owner_user, qq, name)
        except Exception:
            pass
    return fengxin_db.qq_friends(owner_user)


def fx_bot_groups_sync():
    """从 NeroNet 导入机器人加入的全部群聊，并置顶默认群与 iOSIPA 群。"""
    try:
        r = neronet_action('get_group_list', {})
        gs = r.get('data') or []
        if isinstance(gs, list) and gs:
            fengxin_db.bot_group_upsert_many(gs)
            return len(gs)
    except Exception:
        pass
    return 0


def fx_group_history_sync(gid, count=30):
    """按需拉取单个群的最近聊天记录，存入枫信本地库。"""
    try:
        r = neronet_action('get_group_msg_history', {'group_id': int(gid), 'count': max(1, min(100, int(count)))})
        ms = ((r.get('data') or {}).get('messages') or [])
        n = 0
        for ev in ms:
            if not isinstance(ev, dict):
                continue
            msg = ev.get('message')
            if isinstance(msg, list):
                txt = ''.join(str((s.get('data') or {}).get('text') or '')
                              for s in msg if isinstance(s, dict) and s.get('type') == 'text').strip()
            else:
                txt = str(msg or ev.get('raw_message') or '').strip()
            if not txt:
                continue
            sender = ev.get('sender') or {}
            uid = str(ev.get('user_id') or '')
            if fengxin_db.group_msg_add(gid,
                                        sender_user=fengxin_db.account_by_qq(uid).get('user') if uid and fengxin_db.account_by_qq(uid) else '',
                                        sender_qq=uid,
                                        sender_name=sender.get('card') or sender.get('nickname') or uid,
                                        source='qq', text=txt, raw=ev.get('raw_message') or txt,
                                        msg_id=ev.get('message_id') or ''):
                n += 1
        fengxin_db.bot_group_mark_sync(gid)
        return n
    except Exception:
        return 0


def fx_release_ipa_url(app, ver):
    """按应用与版本拼出 GitHub Release 上的实际 IPA 资产地址。"""
    base = 'https://v4.gh-proxy.org/https://github.com/youringer/fengyue/releases/download/'
    if app == 'reader':
        return base + ('v%s/Fengyue.ipa' % ver)
    if app == 'special':
        return base + ('fengyue-special-v%s/FengyueSpecial-v%s.ipa' % (ver, ver))
    if app == 'fengxin':
        return base + ('fengxin-v%s/Fengxin-v%s.ipa' % (ver, ver))
    if app == 'ai':
        return base + ('chatbox-v%s/ChatBox.ipa' % ver)
    if app == 'game':
        return base + ('game-v%s/SoulDungeon.ipa' % ver)
    return ''


def fx_mirror_ipa(name):
    """本地 downloads/ 缺少新版 IPA 时，按版本号从 Release 自动补齐，避免安装页 404。"""
    m = re.match(r'^(Fengyue|FengyueSpecial|Fengxin|ChatBox|SoulDungeon)-v(\d+\.\d+\.\d+)\.ipa$', name)
    if not m:
        return False
    prefix, ver = m.group(1), m.group(2)
    app = {'Fengyue': 'reader', 'FengyueSpecial': 'special',
           'Fengxin': 'fengxin', 'ChatBox': 'ai', 'SoulDungeon': 'game'}[prefix]
    url = fx_release_ipa_url(app, ver)
    if not url:
        return False
    try:
        data = urllib.request.urlopen(url, timeout=60).read()
        if len(data) < 100000:
            return False
        tmp = os.path.join(DL_DIR, name + '.tmp')
        with open(tmp, 'wb') as f:
            f.write(data)
        os.replace(tmp, os.path.join(DL_DIR, name))
        return True
    except Exception:
        return False


def fx_register_prompt(user, ok=True, reason=''):
    if not ok:
        return '注册失败：' + reason + '\n用法：注册枫信 用户名 密码'
    direct = ('\n该账号直联机器人账号，发消息不带用户名前缀。' if fengxin_db.is_direct_bot_user(user) else '')
    return ('注册成功！欢迎使用枫信，账号：%s\n'
            '已导入机器人全部群聊，默认置顶 %s（枫系列软件交流群）与 %s（iOSIPA软件网 1 群）。%s\n'
            '使用提示：\n'
            '1) 在枫信 App 内发消息/图片到群，群内同步显示；\n'
            '2) 群里其他人发的消息自动同步回枫信 App；\n'
            '3) 发「加好友 QQ号」可添加机器人好友私聊，App 内可建群；\n'
            '4) App 安装页：/install-fengxin' % (user, FX_DEFAULT_GROUP, fengxin_db.IOSIPA_GROUP, direct))

# 与 iOS 端 FYIconView 同源的 Lucide 风格自绘矢量图标（网页端不使用字符/emoji 冒充图标）
ICO_PATHS = {
    'back': '<path d="M15 5L8 12l7 7"/>',
    'settings': '<line x1="4" y1="7" x2="20" y2="7"/><line x1="4" y1="12" x2="20" y2="12"/><line x1="4" y1="17" x2="20" y2="17"/><circle cx="10" cy="7" r="2"/><circle cx="15" cy="12" r="2"/><circle cx="9" cy="17" r="2"/>',
    'menu': '<line x1="4" y1="6" x2="20" y2="6"/><line x1="4" y1="12" x2="20" y2="12"/><line x1="4" y1="18" x2="20" y2="18"/>',
    'close': '<line x1="6" y1="6" x2="18" y2="18"/><line x1="18" y1="6" x2="6" y2="18"/>',
    'heart': '<path d="M12 20.5C4 15.5 2.5 10.5 5.2 7.2 7.2 4.8 10.4 5.2 12 7.8c1.6-2.6 4.8-3 6.8-.6 2.7 3.3 1.2 8.3-6.8 13.3z"/>',
    'star': '<path d="M12 2l3 6.6 7.2 1-5.2 5 1.2 7.1L12 18.4 5.8 21.7 7 14.6 1.8 9.6l7.2-1z"/>',
    'book': '<path d="M12 6C9.5 4 5.5 3.8 3 5v14c2.5-1.2 6.5-1 9 1 2.5-2 6.5-2.2 9-1V5c-2.5-1.2-6.5-1-9 1z"/><line x1="12" y1="6" x2="12" y2="20"/>',
    'share': '<circle cx="18" cy="5" r="3"/><circle cx="6" cy="12" r="3"/><circle cx="18" cy="19" r="3"/><line x1="8.6" y1="10.7" x2="15.4" y2="6.3"/><line x1="8.6" y1="13.3" x2="15.4" y2="17.7"/>',
    'list': '<line x1="8" y1="6" x2="20" y2="6"/><line x1="8" y1="12" x2="20" y2="12"/><line x1="8" y1="18" x2="20" y2="18"/><circle cx="4.5" cy="6" r="1"/><circle cx="4.5" cy="12" r="1"/><circle cx="4.5" cy="18" r="1"/>',
    'music': '<path d="M9 18V5l12-2v13"/><circle cx="6" cy="18" r="3"/><circle cx="18" cy="16" r="3"/>',
}

def ico(name, size=20):
    return ('<svg viewBox="0 0 24 24" width="%d" height="%d" fill="none" '
            'stroke="currentColor" stroke-width="1.8" stroke-linecap="round" '
            'stroke-linejoin="round" aria-hidden="true">%s</svg>' % (size, size, ICO_PATHS.get(name, '')))

API = 'http://127.0.0.1:18921'
BASE = os.path.dirname(os.path.abspath(__file__))
DL_DIR = os.path.join(BASE, 'downloads')
AUDIO_DIR = os.path.join(BASE, 'audio')
USERS_FILE = os.path.join(BASE, 'users.json')
SESSIONS_FILE = os.path.join(BASE, 'sessions.json')  # 持久化登录态，服务重启不退登
SHELF_FILE = os.path.join(BASE, 'shelf.json')  # 云端书架，登录后同步
FEEDBACK_FILE = os.path.join(BASE, 'feedback.json')  # 用户反馈
os.makedirs(DL_DIR, exist_ok=True)
os.makedirs(AUDIO_DIR, exist_ok=True)
VOICES = {'xiaoxiao': 'zh-CN-XiaoxiaoNeural', 'yunxi': 'zh-CN-YunxiNeural',
          'xiaoyi': 'zh-CN-XiaoyiNeural'}
JOBS = {}
JLOCK = threading.Lock()
TTS_TONE_FAILED = set()   # 已探测为下线/不可用的番茄音色，跳过以加快听书首响

# ===== 漫画图片兜底：lite-api /api/v1/manga 上游失败时，直接用章节 novel 的 picInfos
# （encrypt_key + AES-256-GCM 加密图）在本机解密并缓存到 comic_cache，经 /cimg/ 提供。
COMIC_CACHE = os.path.join(BASE, 'comic_cache')
COMIC_FETCH = os.path.join(BASE, 'comic_fetch.py')
COMIC_PY = r'C:\Users\admin\AppData\Local\Programs\Python\Python313\python.exe'
COMIC_MEM = {}
COMIC_ROUTE_MEM = {}          # iid -> (ts, [图片绝对地址])：/api/v1/manga 路由级缓存
COMIC_BACKEND_BLOCK = {'until': 0.0}   # lite-api 上游失败后的冷却截止时间
COMIC_MEM_TTL = 1800          # 章节图列表缓存 30 分钟（图片名按内容 hash，不会变）
COMIC_THUMBS = os.path.join(COMIC_CACHE, 's')
COMIC_MOBILE_MAXW = 960       # iOS6/iPhone4 解码 3000x4500 大图会白屏/爆内存，统一缩到移动尺寸
COMIC_MOBILE_MAXH = 1500
os.makedirs(COMIC_CACHE, exist_ok=True)
os.makedirs(COMIC_THUMBS, exist_ok=True)


def comic_thumb_path(name):
    """把 comic_cache 原图缩成移动端尺寸（jpg），返回实际文件路径；失败回退原图。"""
    name = os.path.basename(name)
    src = os.path.join(COMIC_CACHE, name)
    if not os.path.isfile(src):
        return src
    base = name.rsplit('.', 1)[0]
    dst = os.path.join(COMIC_THUMBS, base + '.jpg')
    try:
        if os.path.isfile(dst) and os.path.getmtime(dst) >= os.path.getmtime(src) and os.path.getsize(dst) > 0:
            return dst
        from PIL import Image
        im = Image.open(src)
        w, h = im.size
        scale = min(1.0, COMIC_MOBILE_MAXW / max(1, w), COMIC_MOBILE_MAXH / max(1, h))
        if im.mode not in ('RGB', 'L'):
            im = im.convert('RGB')
        if scale < 0.999:
            im = im.resize((max(1, int(w * scale)), max(1, int(h * scale))), Image.LANCZOS)
        tmp = dst + '.%d.part' % os.getpid()
        im.save(tmp, 'JPEG', quality=80, optimize=True)
        os.replace(tmp, dst)
        return dst
    except Exception:
        return src


def comic_chapter_images(iid, bid=''):
    """返回漫画章节解密后的相对图片地址列表 ['/cimg/s/img_xxx.jpg', ...]，失败返回 []。"""
    iid = str(iid or '').strip()
    if not re.match(r'^[A-Za-z0-9_\-]+$', iid):
        return []
    now = time.time()
    c = COMIC_MEM.get(iid)
    if c and now - c[0] < COMIC_MEM_TTL:
        return c[1]
    try:
        py = COMIC_PY if os.path.exists(COMIC_PY) else sys.executable
        r = subprocess.run([py, COMIC_FETCH, iid, bid or ''], capture_output=True,
                           text=True, timeout=180)
        lines = [x for x in (r.stdout or '').splitlines() if x.strip()]
        j = json.loads(lines[-1]) if lines else {}
        if j.get('ok'):
            names = ['/cimg/s/' + n.rsplit('.', 1)[0] + '.jpg' for n in (j.get('images') or [])]
            if names:
                COMIC_MEM[iid] = (now, names)
                return names
    except Exception:
        pass
    return []


def comic_backend_images(iid, bid='', timeout=6):
    """优先走 lite-api /api/v1/manga（上游可用时由后端解密并返回 /src/...）。"""
    # 上游失败后冷却 120 秒直接走本机解密，避免每章都先白等一次上游超时（原 12s + 解密 8s+ 会超过 App 25s 超时）
    if time.time() < COMIC_BACKEND_BLOCK.get('until', 0.0):
        return []
    url = API + '/api/v1/manga/' + urllib.parse.quote(str(iid), safe='')
    if bid:
        url += '?book_id=' + urllib.parse.quote(str(bid), safe='')
    try:
        req = urllib.request.Request(url, headers={'Authorization': 'Bearer ' + TOKEN})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            obj = json.load(r)
        d = obj.get('data') if isinstance(obj, dict) else None
        if isinstance(d, dict):
            imgs = d.get('images')
            if isinstance(imgs, list):
                out = []
                for it in imgs:
                    if isinstance(it, dict):
                        it = it.get('url') or it.get('src') or ''
                    if isinstance(it, str) and it:
                        out.append(it)
                if out:
                    return out
            c = d.get('content')
            if isinstance(c, str) and '<img' in c.lower():
                return re.findall(r'<img[^>]+src=["\']([^"\']+)["\']', c, re.I)
    except Exception:
        COMIC_BACKEND_BLOCK['until'] = time.time() + 120
    return []

# API 重定向地址缓存：path -> {'url': 重定向后的最终地址, 'ts': 缓存时间戳}
# 避免每次打开书/章节都走一次 307 重定向，连不上主地址时再重新解析
API_REDIRECT_CACHE = {}
API_CACHE_TTL = 300  # 缓存 5 分钟
# 书籍最新章节元数据缓存：bid -> {"last_iid":..., "title":..., "ts":...}
META_CACHE = {}
META_CACHE_TTL = 600  # 缓存 10 分钟（最新章节不会秒变）


def get_book_meta(bid):
    """取书籍最新章节iid（带缓存），用于书架'已更新'判断。失败返回空dict。"""
    now = time.time()
    cached = META_CACHE.get(bid)
    if cached and now - cached.get('ts', 0) < META_CACHE_TTL:
        return cached
    try:
        d = api(f'/api/v1/books/{bid}') or {}
        meta = {
            'last_iid': str(d.get('last_chapter_item_id', '') or ''),
            'last_title': str(d.get('last_chapter_title', '') or ''),
            'ts': now,
        }
        META_CACHE[bid] = meta
        return meta
    except Exception:
        return cached or {}


def _load_sessions():
    """登录态从 SQLite 恢复，服务重启后 cookie 仍有效。"""
    return fydb.load_sessions()


def save_sessions():
    """登录态落盘（SQLite）：服务重启后 cookie 仍有效，避免莫名退登。"""
    try:
        for tok, u in SESSIONS.items():
            fydb.save_session(tok, u)
    except Exception:
        pass


SESSIONS = _load_sessions()  # token -> username（从文件恢复）

TOKEN = os.environ.get('FENGYUE_API_TOKEN', '')
if not TOKEN:
    # 兼容本地 token.txt（不提交到 GitHub）
    _tok_path = os.path.join(BASE, 'token.txt')
    if os.path.exists(_tok_path):
        TOKEN = open(_tok_path, encoding='utf-8').read().strip()


def _resolve_redirect(url, timeout=10):
    """跟随 307/302 重定向，返回最终落地地址；失败返回原 url。"""
    try:
        req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0', 'Authorization': 'Bearer ' + TOKEN})
        # 不自动跟随重定向：手动读取 Location 头，缓存最终地址后下次直连
        opener = urllib.request.build_opener(urllib.request.HTTPRedirectHandler)
        class NoRedirect(urllib.request.HTTPRedirectHandler):
            def redirect_request(self, req, fp, code, msg, headers, newurl):
                return None  # 拒绝跟随，保持原请求
        opener.handlers = [h for h in opener.handlers if not isinstance(h, urllib.request.HTTPRedirectHandler)]
        opener.add_handler(NoRedirect())
        with opener.open(req, timeout=timeout) as r:
            loc = r.headers.get('Location') or r.headers.get('location')
            if loc:
                return urllib.parse.urljoin(url, loc)
    except Exception:
        pass
    return url


def _normalize_fq_books(obj, out=None, seen=None):
    """从番茄账号书架响应里递归提取书籍，统一成枫阅书架条目格式。"""
    if out is None: out = []
    if seen is None: seen = set()
    if isinstance(obj, dict):
        bid = str(obj.get('book_id') or obj.get('bid') or obj.get('item_id') or obj.get('novel_id') or '').strip()
        name = str(obj.get('book_name') or obj.get('name') or obj.get('title') or '').strip()
        if bid and name and bid not in seen:
            seen.add(bid)
            out.append({'bid': bid,
                        'name': name,
                        'author': str(obj.get('author') or obj.get('author_name') or ''),
                        'cover': str(obj.get('cover') or obj.get('cover_url') or obj.get('thumb_url') or '')})
        for v in obj.values():
            _normalize_fq_books(v, out, seen)
    elif isinstance(obj, list):
        for v in obj:
            _normalize_fq_books(v, out, seen)
    return out


def _bing_search(q, limit=5):
    """枫灵Ai 智能搜索：抓取必应结果标题/链接/摘要，作为上下文注入模型。"""
    try:
        url = 'https://cn.bing.com/search?q=' + urllib.parse.quote(q) + '&setlang=zh-cn'
        req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0 (Windows NT 6.1; WOW64) AppleWebKit/537.36'})
        with urllib.request.urlopen(req, timeout=12) as r:
            body = r.read().decode('utf-8', 'ignore')
        out = []
        for b in re.findall(r'<li class="b_algo".*?</li>', body, re.S)[:limit]:
            m = re.search(r'<h2[^>]*>\s*<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>', b, re.S)
            if not m:
                continue
            link = html.unescape(m.group(1))
            title = html.unescape(re.sub(r'<[^>]+>', '', m.group(2))).strip()
            sp = re.search(r'<p[^>]*>(.*?)</p>', b, re.S)
            snip = html.unescape(re.sub(r'<[^>]+>', '', sp.group(1))).strip() if sp else ''
            if title and link.startswith('http'):
                out.append({'title': title, 'url': link, 'snippet': snip[:300]})
        return out
    except Exception:
        return []


def api(path, _timeout=45, **params):
    # 优先用缓存的重定向后地址，避免每次都走一次 307 往返
    cached = API_REDIRECT_CACHE.get(path)
    now = time.time()
    if cached and now - cached.get('ts', 0) < API_CACHE_TTL:
        url = cached['url']
    else:
        url = API + path
    if params:
        sep = '&' if '?' in url else '?'
        url += sep + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={'Authorization': 'Bearer ' + TOKEN})
    try:
        with urllib.request.urlopen(req, timeout=_timeout) as r:
            obj = json.load(r)
        # 如果响应被重定向了，记录最终地址（urlopen 已跟随，r.geturl() 为最终地址）
        final = r.geturl()
        if final != url:
            API_REDIRECT_CACHE[path] = {'url': final, 'ts': now}
        if obj.get('code') not in (0, 200, None):
            return None
        return obj.get('data') if obj.get('data') is not None else obj
    except Exception:
        # 主地址连不上，尝试缓存的重定向地址重试一次
        if cached and now - cached.get('ts', 0) < API_CACHE_TTL * 10:
            try:
                retry_url = cached['url']
                if params:
                    sep = '&' if '?' in retry_url else '?'
                    retry_url += sep + urllib.parse.urlencode(params)
                req2 = urllib.request.Request(retry_url, headers={'Authorization': 'Bearer ' + TOKEN})
                with urllib.request.urlopen(req2, timeout=45) as r:
                    obj = json.load(r)
                return obj.get('data') if obj.get('data') is not None else obj
            except Exception:
                pass
        return None


drama_transcode.configure(api, TOKEN)


# ===== 账户 =====
def load_users():
    return fydb.load_users()


def save_users(u):
    fydb.save_users(u)


def load_json_file(path, default):
    try:
        with open(path, encoding='utf-8') as f:
            return json.load(f)
    except Exception:
        return default


def save_json_file(path, data):
    try:
        with open(path, 'w', encoding='utf-8') as f:
            json.dump(data, f, ensure_ascii=False)
    except Exception:
        pass


def load_shelf(user):
    """读取指定用户的云端书架列表（SQLite）。"""
    return fydb.load_shelf(user)


def save_shelf(user, items):
    """保存指定用户的云端书架列表（SQLite）。"""
    fydb.save_shelf(user, items)


def append_feedback(text, user='', ua=''):
    """追加一条用户反馈（SQLite）。"""
    return fydb.append_feedback(text, user, ua)


# ===== 消息中心图片 =====
MSG_IMG_DIR = os.path.join(BASE, 'msg_uploads')
MSG_IMG_MAX = 6                # 单条消息最多图片数
MSG_IMG_BYTES = 1200 * 1024    # 单张图片解码后上限（约 1.2MB）


def save_msg_image(data_url):
    """保存消息中心图片（data URL 或 base64），返回 /msgimg/<name>；失败返回空串。"""
    try:
        if not isinstance(data_url, str):
            return ''
        b64 = ''
        mime = 'image/jpeg'
        if ';base64,' in data_url:
            head, b64 = data_url.split(';base64,', 1)
            if head.startswith('data:'):
                mime = (head[5:].split(';')[0] or mime).lower()
        elif data_url.startswith('base64://'):
            b64 = data_url[9:]
        else:
            return ''
        raw = base64.b64decode(b64[:int(MSG_IMG_BYTES * 1.5)], validate=False)
        if not raw or len(raw) > MSG_IMG_BYTES:
            return ''
        ext = {'image/jpeg': 'jpg', 'image/jpg': 'jpg', 'image/png': 'png',
               'image/gif': 'gif', 'image/webp': 'webp'}.get(mime, 'jpg')
        if not os.path.isdir(MSG_IMG_DIR):
            os.makedirs(MSG_IMG_DIR)
        name = 'm%d_%s.%s' % (int(time.time()), secrets.token_hex(4), ext)
        with open(os.path.join(MSG_IMG_DIR, name), 'wb') as f:
            f.write(raw)
        return '/msgimg/' + name
    except Exception:
        return ''


# ===== 段评 / 短评 / 图片代理 =====
IMG_CACHE_DIR = os.path.join(BASE, 'img_cache')
_PARAC_COUNT_CACHE = {}
_SHORTREV_CACHE = {}


def img_proxy_url(u):
    """把远端图片（含签名/大图）转成经 8091 代理的本地地址，便于老设备与缓存显示。"""
    if not isinstance(u, str) or not u:
        return ''
    u = u.strip()
    if u.startswith('//'):
        u = 'https:' + u
    if u.startswith('/msgimg/') or u.startswith('/cimg/'):
        return u
    if u.startswith('http://') or u.startswith('https://'):
        return '/imgproxy?u=' + urllib.parse.quote(u, safe='')
    return ''


def _extract_comment_images(obj):
    """从官方评论数据中递归提取图片地址（兼容 image_data_list / pic_infos / images 等字段）。"""
    out = []
    seen = set()
    def add(u):
        if not isinstance(u, str):
            return
        u = u.strip()
        if u.startswith('//'):
            u = 'https:' + u
        if u.startswith('http://') or u.startswith('https://'):
            p = img_proxy_url(u)
            if p and p not in seen:
                seen.add(p)
                out.append(p)
    def walk(x, depth=0):
        if depth > 4 or x is None:
            return
        if isinstance(x, str):
            if x.startswith('http://') or x.startswith('https://') or x.startswith('//'):
                add(x)
            return
        if isinstance(x, list):
            for it in x[:12]:
                walk(it, depth + 1)
            return
        if isinstance(x, dict):
            for k, v in x.items():
                kl = str(k).lower()
                if any(t in kl for t in ('image', 'pic', 'photo', 'media', 'avatar')):
                    if isinstance(v, str):
                        add(v)
                    elif isinstance(v, dict):
                        for kk in ('url', 'image_url', 'pic_url', 'download_url', 'source_url', 'uri', 'path'):
                            if isinstance(v.get(kk), str):
                                add(v[kk])
                    walk(v, depth + 1)
                elif kl in ('content', 'text', 'user_info'):
                    if kl == 'content' and isinstance(v, dict):
                        walk(v, depth + 1)
    walk(obj)
    return out[:6]


def _official_parac_counts(bid, iid):
    """从本章说/段评气泡接口按段落取官方段评数，缓存 10 分钟。"""
    if not iid:
        return {}
    now = time.time()
    hit = _PARAC_COUNT_CACHE.get(iid)
    if hit and now - hit.get('ts', 0) < 600:
        return hit.get('counts', {})
    counts = {}
    try:
        d = api('/api/v1/chapters/%s/paragraphs/0/reviews' % iid, _timeout=8, count=1)
        if isinstance(d, dict):
            m = d.get('data') if isinstance(d.get('data'), dict) else d
            for k, v in m.items():
                if str(k).isdigit() and isinstance(v, dict):
                    n = int(v.get('count') or 0)
                    if n > 0:
                        counts[str(k)] = n
    except Exception:
        pass
    _PARAC_COUNT_CACHE[iid] = {'ts': now, 'counts': counts}
    return counts


def _short_reviews(bid, count=20):
    """书籍短评/书评（含昵称、头像、点赞、配图与热门回复），缓存 3 分钟。"""
    if not bid:
        return []
    now = time.time()
    hit = _SHORTREV_CACHE.get(bid)
    if hit and now - hit.get('ts', 0) < 180:
        return hit.get('items', [])
    items = []
    try:
        d = api('/api/v1/books/%s/comments' % bid, _timeout=10, count=max(10, min(50, int(count))))
        cs = (d.get('comment') or []) if isinstance(d, dict) else []
        for c in cs if isinstance(cs, list) else []:
            if not isinstance(c, dict):
                continue
            ui = c.get('user_info') if isinstance(c.get('user_info'), dict) else {}
            avatar = img_proxy_url(ui.get('user_avatar') or ui.get('profile_cover_url') or '')
            txt = str(c.get('text') or c.get('content') or '').strip()
            imgs = _extract_comment_images(c)
            replies = []
            for r in (c.get('reply_list') or [])[:3]:
                if not isinstance(r, dict):
                    continue
                rui = r.get('user_info') if isinstance(r.get('user_info'), dict) else {}
                rt = str(r.get('text') or '').strip()
                if rt:
                    replies.append({'user': str(rui.get('user_name') or '读者'),
                                    'text': rt, 'images': _extract_comment_images(r)})
            if txt or imgs:
                items.append({
                    'id': str(c.get('comment_id') or ''),
                    'user': str(ui.get('user_name') or c.get('user_name') or '读者'),
                    'avatar': avatar,
                    'text': txt,
                    'images': imgs,
                    'digg': int(c.get('digg_count') or 0),
                    'replies': len(replies),
                    'reply_list': replies,
                    'ts': int(c.get('create_timestamp') or 0),
                })
    except Exception:
        pass
    _SHORTREV_CACHE[bid] = {'ts': now, 'items': items}
    return items


def pw_hash(pw, salt):
    return hashlib.sha256((salt + pw).encode('utf-8')).hexdigest()


def current_user(handler):
    ck = handler.headers.get('Cookie', '')
    for part in ck.split(';'):
        part = part.strip()
        if part.startswith('fy_sess='):
            return SESSIONS.get(part.split('=', 1)[1], '')
    return ''


# ===== TTS =====
def tts_generate(text, key, voice='xiaoxiao'):
    path = os.path.join(AUDIO_DIR, key + '.mp3')
    if os.path.isfile(path) and os.path.getsize(path) > 0:
        return path
    text = text[:4000]
    try:
        import edge_tts
        async def _gen():
            c = edge_tts.Communicate(text, VOICES.get(voice, VOICES['xiaoxiao']))
            await asyncio.wait_for(c.save(path), timeout=25)
        asyncio.run(_gen())
        return path if os.path.isfile(path) and os.path.getsize(path) > 0 else None
    except Exception:
        try:
            if os.path.isfile(path):
                os.remove(path)
        except Exception:
            pass
        return None


def safe_name(s):
    return re.sub(r'[\\/:*?"<>|\r\n]', '_', str(s)).strip()[:80]


# ===== 手机 CSS（fqapp 风格统一设计系统，iOS6 兼容）=====
CSS = '''
*{box-sizing:border-box;}
html,body{overflow-x:hidden;-webkit-tap-highlight-color:transparent;}
body{margin:0;padding:0;font-family:-webkit-system-font,"Helvetica Neue",Helvetica,Arial,sans-serif;
 background:#F5F4F0;color:#262522;font-size:15px;-webkit-text-size-adjust:100%;line-height:1.5;}
a{color:inherit;text-decoration:none;-webkit-tap-highlight-color:transparent;}
/* 页面容器 */
.wrap{max-width:480px;margin:0 auto;padding:10px 10px 70px;min-height:420px;}
/* 页头 */
header{background:#FFFFFF;color:#262522;padding:8px 10px 7px;
 box-shadow:0 2px 8px rgba(90,58,38,.10);display:-webkit-box;-webkit-box-align:center;position:relative;z-index:30;}
header a{color:#292724;text-decoration:none;}
.logo{display:-webkit-box;-webkit-box-align:center;gap:8px;text-decoration:none;color:#262522;flex:0 0 auto;}
.logo-mark{width:34px;height:34px;border-radius:9px;background:#FA6725;display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:center;flex:0 0 34px;box-shadow:0 2px 5px rgba(120,20,10,.18);position:relative;}
.logo-mark .lmi{display:block;width:18px;height:15px;position:relative;border-left:3px solid #FFFFFF;border-right:3px solid #FFFFFF;}
.logo-mark .lmi:before,.logo-mark .lmi:after{content:"";position:absolute;top:0;width:9px;height:15px;border-top:3px solid #FFFFFF;}
.logo-mark .lmi:before{left:0;border-left:3px solid #FFFFFF;border-radius:3px 0 0 0;}
.logo-mark .lmi:after{right:0;border-right:3px solid #FFFFFF;border-radius:0 3px 0 0;}
.logo-name{font-size:18px;font-weight:800;letter-spacing:1px;white-space:nowrap;}
.logo-sub{font-size:9px;opacity:.85;letter-spacing:.5px;}
header .hdr-spacer{-webkit-box-flex:1;}
/* 返回按钮：非首页始终在左上角，近乎透明（背景极浅、无粗边框，不抢书名/菜单视觉） */
.hdr-back{display:none;position:relative;z-index:30;cursor:pointer;-webkit-box-flex:0;flex:0 0 auto;color:#8A7E72;font-size:13px;font-weight:600;padding:6px 10px;
 margin-right:8px;white-space:nowrap;border-radius:14px;background:rgba(244,243,239,.55);
 border:1px solid rgba(244,243,239,.5);font-weight:600;}
.hdr-back.show{display:block;}
.hdr-back:hover{background:rgba(244,243,239,.85);color:#262522;border-color:rgba(237,233,226,.9);}
.hdr-back i{display:inline-block;width:8px;height:8px;border-left:2px solid #8A7E72;border-bottom:2px solid #8A7E72;
 -webkit-transform:rotate(45deg);transform:rotate(45deg);margin-right:5px;vertical-align:middle;}
/* 右上角菜单 */
.hdr-menu{position:relative;-webkit-box-flex:0;}
.hdr-menu-btn{display:block;color:#262522;font-size:15px;font-weight:bold;padding:7px 12px;border:1px solid #EDE9E2;
 border-radius:16px;background:#F4F3EF;white-space:nowrap;}
.hdr-menu-pop{display:none;position:absolute;right:0;top:42px;background:#FFFFFF;border:1px solid #EDE9E2;
 border-radius:12px;min-width:150px;box-shadow:0 4px 12px rgba(90,58,38,.10);z-index:50;overflow:hidden;}
.hdr-menu-pop.open{display:block;}
.hdr-menu-pop a{display:block;padding:11px 14px;color:#3A332A;font-size:15px;font-weight:bold;border-bottom:1px solid #F0EDE7;
 text-decoration:none;background:#FFFFFF;}
.hdr-menu-pop a:last-child{border-bottom:0;}
.hdr-menu-pop a:active{background:#F6F3EE;}
/* 一级 Tab 吸顶导航 */
.topbar{background:#FFFFFF;border-bottom:1px solid #EDE9E2;display:-webkit-box;-webkit-box-align:center;
 height:44px;position:relative;z-index:20;}
.topbar .tb-inner{display:-webkit-box;width:100%;height:100%;}
.topbar a{-webkit-box-flex:1;display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:center;
 font-size:15px;color:#8A7E72;position:relative;}
.topbar a.on{color:#FA6725;font-weight:bold;}
.topbar a.on:after{content:"";position:absolute;bottom:0;left:26%;right:26%;height:3px;
 background:#FA6725;border-radius:2px;}
/* 搜索框：胶囊式，去掉原生按钮 */
.searchbox{display:-webkit-box;-webkit-box-align:center;background:#fff;border-radius:20px;
 padding:4px 4px 4px 12px;margin:10px 0 8px;border:1px solid #EDE9E2;}
.searchbox .s-ico{font-size:14px;color:#C4B8AC;margin-right:7px;}
.searchbox input{-webkit-box-flex:1;min-width:0;border:0;outline:none;background:transparent;
 font-size:15px;padding:7px 0;color:#262522;-webkit-appearance:none;border-radius:0;}
.searchbox input::-webkit-input-placeholder{color:#BDB2A7;}
.searchbox .s-go{-webkit-appearance:none;-webkit-box-flex:0;flex:0 0 auto;width:auto;
 border:0;background:#FA6725;color:#fff;font-size:13px;font-weight:bold;
 padding:7px 16px;border-radius:16px;line-height:normal;}
.searchbox .s-go:active{opacity:.85;}
/* 旧式搜索表单（兼容） */
form.search{display:block;margin:0 0 10px 0;}
form.search input[type=text]{width:64%;padding:10px 12px;border:1px solid #e0d3c6;border-radius:9px 0 0 9px;
 font-size:15px;background:#fff;color:#262522;-webkit-appearance:none;box-sizing:border-box;}
form.search input[type=submit]{width:32%;padding:10px 0;border:0;border-radius:0 9px 9px 0;
 background:#FA6725;color:#fff;font-size:15px;font-weight:bold;-webkit-appearance:none;box-sizing:border-box;}
form.search input[type=submit]:active{opacity:.85;}
/* 二级频道横滑 */
.channels{white-space:nowrap;overflow-x:auto;-webkit-overflow-scrolling:touch;margin:4px 0 6px;
 padding-bottom:4px;font-size:0;}
.channels::-webkit-scrollbar{display:none;}
.channels a{display:inline-block;font-size:13px;padding:6px 14px;margin:0 6px 0 0;
 border-radius:16px;background:#fff;color:#8A7E72;border:1px solid #EDE9E2;}
.channels a.on{background:#FA6725;color:#fff;border-color:#FA6725;font-weight:bold;}
.channels a:active{opacity:.85;}
/* 信息流书卡：封面 + 书名评分 + 作者 + 简介 + 标签 */
.feed{display:-webkit-box;-webkit-box-align:flex-start;background:#FFFFFF;border:1px solid #EFEBE4;
 border-radius:12px;padding:12px;margin-bottom:10px;box-shadow:0 1px 4px rgba(120,90,60,.05);}
.feed .fcov{width:66px;height:92px;border-radius:8px;-webkit-box-flex:0;display:-webkit-box;
 -webkit-box-align:center;-webkit-box-pack:center;color:#fff;font-size:26px;font-weight:800;
 position:relative;overflow:hidden;text-shadow:0 1px 3px rgba(0,0,0,.25);
 background-size:cover;background-position:center;}
.feed .fcov:after{content:"";position:absolute;left:0;right:0;bottom:0;height:26px;
 background:-webkit-gradient(linear,left bottom,left top,from(rgba(0,0,0,.28)),to(rgba(0,0,0,0)));}
.feed .fbody{-webkit-box-flex:1;margin-left:12px;min-width:0;overflow:hidden;}
.feed .frow1,.feed .fauthor,.feed .fabs,.feed .ftags{overflow:hidden;}
.feed .frow1{display:-webkit-box;-webkit-box-align:center;}
.feed .fname{font-size:16px;font-weight:bold;color:#262522;overflow:hidden;
 text-overflow:ellipsis;white-space:nowrap;-webkit-box-flex:1;}
.feed .fscore{font-size:12px;color:#FA6725;font-weight:bold;margin-left:6px;-webkit-box-flex:0;}
.feed .fauthor{font-size:12px;color:#A09589;margin-top:6px;}
.feed .fabs{font-size:12px;color:#8D8276;line-height:17px;margin-top:6px;
 display:block;height:34px;max-height:34px;overflow:hidden;word-wrap:break-word;
 white-space:normal;word-break:break-all;-webkit-line-clamp:2;}
.feed .ftags{margin-top:8px;}
.feed .ftag{display:inline-block;font-size:11px;color:#9A8E82;background:#F5F2ED;
 padding:2px 8px;border-radius:9px;margin:0 5px 0 0;}
.feed .ftag.score{color:#FA6725;background:#FFF1ED;}
.feed:active{background:#FAF8F4;}
/* 书架 / 书城 列表卡片 */
ul.list{list-style:none;margin:0;padding:0;}
ul{list-style:none;margin:0;padding:0;}
.doc-list{list-style:disc!important;padding-left:22px!important;}
ul.list li{margin:0 0 10px 0;}
ul.list li a{display:block;background:#FFFFFF;border:1px solid #E7E2D8;
 border-radius:12px;padding:12px 13px;text-decoration:none;color:#262522;
 -webkit-tap-highlight-color:rgba(185,138,106,.3);box-shadow:0 1px 4px rgba(120,90,60,.05);}
ul.list li a:active{background:#FAF8F4;border-color:#FA6725;}
.ttl{font-size:15px;font-weight:bold;word-break:break-all;line-height:1.4;color:#262522;}
.meta{font-size:12px;color:#8A7E72;margin-top:4px;}
/* 书架卡片横向布局 */
.bookcard{display:-webkit-box;-webkit-box-align:center;padding:12px;}
.cover{position:relative;width:54px;height:74px;border-radius:7px;margin-right:12px;display:-webkit-box;
 -webkit-box-align:center;-webkit-box-pack:center;color:#fff;font-size:22px;font-weight:800;
 box-shadow:0 2px 6px rgba(90,58,38,.18);-webkit-box-flex:0;background-size:cover;background-position:center;
 background:linear-gradient(135deg,#FA6725,#FA6725);overflow:hidden;}
.cover .cover-ico{display:block;width:26px;height:22px;margin:0 auto 4px;border:4px solid rgba(255,255,255,.55);
 border-top:4px solid transparent;border-radius:4px;opacity:.9;box-shadow:0 2px 4px rgba(0,0,0,.15);}
.cover .cover-line{display:block;width:70%;height:3px;background:rgba(255,255,255,.45);border-radius:2px;margin:6px auto 0;}
.cover .cover-line.sm{width:45%;margin-top:8px;opacity:.7;}
.cover .first{font-size:20px;line-height:1;}
.cover .upd-badge{position:absolute;top:-6px;right:-6px;background:#FA6725;color:#fff;font-size:8px;
 line-height:1;padding:3px 5px;border-radius:8px;font-weight:normal;box-shadow:0 1px 3px rgba(0,0,0,.2);white-space:nowrap;}
.cover .prog-badge{position:absolute;left:0;right:0;bottom:0;background:rgba(0,0,0,.55);color:#fff;
 font-size:9px;text-align:center;padding:2px 0;border-radius:0 0 7px 7px;}
.binfo{-webkit-box-flex:1;overflow:hidden;}
ul.list li a.bookrow{display:-webkit-box;-webkit-box-align:center;padding:10px 12px;}
ul.list li a.bookrow .ttl,ul.list li a.bookrow .meta{display:block;}
/* PC 卡片 */
.pc-card{background:#FFFFFF;border:1px solid #EDE9E2;border-radius:12px;
 padding:14px;text-decoration:none;color:#262522;box-shadow:0 1px 4px rgba(120,90,60,.05);transition:all .2s;overflow:hidden;}
.pc-card:hover{transform:translateY(-3px);box-shadow:0 4px 12px rgba(90,58,38,.10);border-color:#FA6725;}
.pc-card:active{transform:translateY(-1px);opacity:.95;}
.pc-card .pc-cover{width:100%;height:150px;border-radius:8px;display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:center;
 color:#fff;font-size:44px;font-weight:800;text-shadow:0 2px 6px rgba(0,0,0,.25);margin-bottom:10px;background-size:cover;background-position:center;}
.pc-card .t{font-size:15px;font-weight:bold;color:#262522;margin-bottom:6px;word-break:break-all;
 white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}
.pc-card .m{font-size:12px;color:#8A7E72;}
.pc-btn{display:inline-block;background:#FA6725;color:#fff;text-decoration:none;padding:9px 20px;
 border-radius:10px;font-size:14px;font-weight:500;margin:6px 6px 0 0;}
.pc-btn:hover{opacity:.92;}
.pc-btn:active{opacity:.85;}
.pc-btn.red{background:#FA6725;}
.pc-btn.gray{background:#FA6725;}
.pc-btn.sel{background:#FA6725;color:#fff;border-color:#FA6725;}
.empty{text-align:center;color:#A08E80;padding:50px 0;font-size:14px;}
/* 文章/阅读页 */
.art{background:#FFFFFF;border:1px solid #E7E2D8;border-radius:12px;padding:14px 10px;}
.art h2{font-size:20px;margin:0 0 8px 0;color:#262522;line-height:1.35;}
.art .body{font-size:19px;line-height:1.85;color:#3a2d24;word-break:break-all;}
.art .body p{margin:0 0 1em 0;text-indent:2em;}
.ch-img{margin:12px 0;text-align:center;}
.ch-img img{max-width:100%;height:auto;border-radius:4px;}
.pc-art .body{font-size:19px;line-height:1.9;color:#3a2d24;word-break:break-all;}
.pc-art .ch-img img{max-width:100%;height:auto;border-radius:4px;}
.bk-intro{background:#FBF8F2;border-left:3px solid #FA6725;padding:9px 10px;margin:8px 0;font-size:12px;
 color:#7A6A5C;line-height:1.6;border-radius:4px;}
.jump-item{display:block;padding:9px 12px;border-bottom:1px solid #F0EDE7;color:#3A332A;font-size:13px;text-decoration:none;}
.jump-item:active{background:#FAF2EC;}
.fmore{position:absolute;right:8px;top:8px;width:28px;height:28px;line-height:26px;text-align:center;
 background:rgba(255,255,255,.88);border:1px solid #E7E2D8;border-radius:50%;color:#8A6A52;font-size:18px;font-weight:bold;z-index:3;}
.bkmenu-mask{position:fixed;left:0;top:0;right:0;bottom:0;background:rgba(0,0,0,.45);z-index:140;display:none;}
.bkmenu{position:fixed;left:50%;margin-left:-130px;bottom:0;width:260px;background:#fff;border-radius:12px 12px 0 0;z-index:150;display:none;color:#262522;}
.bkmenu h3{margin:0;padding:14px;font-size:15px;border-bottom:1px solid #F0EDE7;text-align:center;}
.bkmenu a{display:block;padding:13px 16px;font-size:15px;color:#3A332A;border-bottom:1px solid #F0EDE7;text-decoration:none;text-align:center;}
.bkmenu a:active{background:#FAF2EC;}
/* 通用按钮 */
.field{display:block;width:100%;box-sizing:border-box;padding:12px 14px;margin:0 0 10px;
 border:1px solid #E5E2DC;border-radius:10px;background:#FFFFFF;color:#292724;font-size:15px;outline:none;-webkit-appearance:none;}
.field:focus{border-color:#FA6725;}
.nav{display:block;background:#FA6725;color:#fff;text-align:center;padding:11px;
 border-radius:10px;text-decoration:none;margin-top:10px;font-size:15px;font-weight:bold;}
.nav:active{opacity:.85;}
.nav.gray{background:#FA6725;}
.nav.red{background:#FA6725;}
.nav.sel{background:#FA6725;color:#fff;border-color:#FA6725;}
.nav.sel:active{opacity:.85;}
/* 三按钮并排（iOS6 用 float/table，不用 flex gap） */
.btn-row{display:table;width:100%;table-layout:fixed;margin-top:12px;}
.btn-row .nav{display:table-cell;width:33.33%;padding:11px 2px;margin:0;font-size:12px;
 white-space:nowrap;overflow:hidden;text-overflow:ellipsis;
 border-radius:8px;border:2px solid #fff;-webkit-box-sizing:border-box;}
.btn-row .nav:first-child{border-radius:8px 0 0 8px;}
.btn-row .nav:last-child{border-radius:0 8px 8px 0;}
/* 标签/分段 */
.chips{white-space:nowrap;overflow-x:auto;margin:6px 0 14px;padding-bottom:4px;}
.chips .chip{display:inline-block;padding:6px 14px;margin:0 6px 0 0;background:#fff;
 border:1px solid #EDE9E2;border-radius:16px;color:#8A6A52;text-decoration:none;font-size:13px;}
.chips .chip.on{background:#FA6725;color:#fff;border-color:#FA6725;}
.chips .chip-cm{background:#FA6725;color:#fff;border-color:#FA6725;font-weight:bold;}
.chips .chip:active{opacity:.85;}
.bcard{display:-webkit-box;-webkit-box-align:center;background:#fff;border:1px solid #EDE9E2;
 border-radius:12px;padding:10px;margin-bottom:9px;text-decoration:none;color:#262522;}
.bcov{width:48px;height:66px;border-radius:7px;margin-right:12px;color:#fff;font-size:20px;
 font-weight:bold;display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:center;}
.bmeta b{font-size:15px;} .bmeta small{display:block;font-size:12px;color:#a08e80;margin-top:4px;}
/* 分区标题 */
.agg-tabs{display:flex;gap:6px;overflow-x:auto;padding:8px 2px 4px;}
.agg-tab{flex:0 0 auto;padding:6px 14px;border-radius:16px;font-size:13px;background:#fff;color:#75706A;text-decoration:none;border:1px solid #E8E4DE;}
.agg-tab.sel{background:#EF5038;color:#fff;border-color:#EF5038;}
.agg-tag{display:inline-block;margin-left:6px;padding:1px 5px;border-radius:4px;font-size:10px;background:#FFECE8;color:#EF5038;vertical-align:middle;}
.sq-cover{width:76px;height:104px;border-radius:6px;background-size:cover;background-position:center;flex:0 0 auto;}
.sq-meta{font-size:12px;color:#75706A;margin:6px 0;}
.sq-chapters{display:grid;grid-template-columns:repeat(3,1fr);gap:8px;padding:8px 0;}
.sq-chapters a{display:block;padding:8px 6px;background:#fff;border:1px solid #E8E4DE;border-radius:8px;font-size:12px;color:#2B2A27;text-decoration:none;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;}
.sq-chapters a.vip{color:#EF5038;}
.sq-reader{padding:14px 16px;font-size:17px;line-height:1.9;color:#2B2A27;background:#F4F3EF;white-space:pre-wrap;}
.sq-reader-nav{display:flex;justify-content:space-between;padding:12px 2px;}
.sq-reader-nav a{background:#EF5038;color:#fff;padding:8px 16px;border-radius:8px;text-decoration:none;font-size:13px;}
.section-title{font-size:13px;color:#8a7668;margin:14px 2px 8px;font-weight:bold;letter-spacing:.5px;}
.subhead{font-size:18px;font-weight:bold;color:#262522;margin:4px 2px 12px;}
/* 无限滚动 */
.loadmore{text-align:center;color:#A09589;font-size:13px;padding:16px 0 30px;}
.loadmore a{color:#8A6A52;text-decoration:underline;}
/* 短剧 · 抖音式全屏沉浸流 */
.dy-wrap{position:fixed;left:0;top:0;right:0;bottom:0;background:#000;z-index:100;overflow:hidden;}
.dy-top{position:absolute;left:0;top:0;right:0;z-index:10;display:-webkit-box;-webkit-box-align:center;
 -webkit-box-pack:justify;padding:10px 14px;color:#fff;font-size:15px;}
.dy-top a{color:#fff;text-decoration:none;}
.dy-tabs{display:-webkit-box;-webkit-box-align:center;font-size:16px;font-weight:bold;}
.dy-tabs .on{color:#fff;border-bottom:2px solid #fff;padding-bottom:2px;margin-right:22px;}
.dy-tabs a{opacity:.7;}
.dy-stage{position:absolute;left:0;top:0;right:0;bottom:0;background:#000;}
.dy-video{position:absolute;left:0;top:0;width:100%;height:100%;object-fit:cover;background:#000;}
.dy-mask{position:absolute;left:0;top:0;right:0;bottom:0;
 background:-webkit-gradient(linear,left top,left bottom,from(rgba(0,0,0,.35)),color-stop(0.55,rgba(0,0,0,0)),to(rgba(0,0,0,.75)));}
.dy-info{position:absolute;left:14px;bottom:92px;right:76px;color:#fff;z-index:3;}
.dy-title{font-size:17px;font-weight:bold;line-height:1.35;text-shadow:0 1px 3px rgba(0,0,0,.6);}
.dy-desc{font-size:12px;line-height:1.45;margin-top:5px;opacity:.9;max-height:38px;overflow:hidden;}
.dy-meta{font-size:12px;opacity:.85;margin-top:5px;}
.dy-ep{display:inline-block;margin-top:8px;padding:5px 12px;border:1px solid rgba(255,255,255,.7);
 border-radius:16px;color:#fff;text-decoration:none;font-size:12px;}
.dy-actions{position:absolute;right:10px;bottom:110px;z-index:4;}
.dy-act{display:block;width:56px;margin-bottom:16px;padding:0;border:0;background:none;color:#fff;
 text-align:center;font-size:13px;white-space:nowrap;}
.dy-act .ico{display:flex;align-items:center;justify-content:center;width:38px;height:38px;margin:0 auto;border:1px solid rgba(255,255,255,.75);
 border-radius:50%;font-size:16px;font-weight:bold;text-shadow:0 1px 3px rgba(0,0,0,.6);background:rgba(0,0,0,.22);}
.dy-act small{display:block;font-size:11px;margin-top:2px;}
.dy-act.on .ico{color:#FA6725;}
.dy-bar{position:absolute;left:0;right:0;bottom:0;height:6px;background:rgba(255,255,255,.25);z-index:5;}
.dy-bar i{display:block;height:100%;width:0;background:#FA6725;}
.dy-player-ctrl{position:absolute;left:10px;right:10px;bottom:16px;display:-webkit-box;-webkit-box-pack:justify;z-index:6;}
.dy-pc{background:rgba(0,0,0,.42);color:#fff;border:1px solid rgba(255,255,255,.28);border-radius:14px;
 font-size:12px;padding:5px 10px;-webkit-appearance:none;white-space:nowrap;}
.dy-pc:active{background:#FA6725;}
.dy-hint{position:absolute;left:0;right:0;bottom:8px;text-align:center;color:rgba(255,255,255,.6);font-size:11px;z-index:4;}
.dy-tip{position:absolute;right:8px;top:8px;max-width:62%;text-align:right;color:rgba(255,255,255,.9);font-size:11px;
 background:rgba(0,0,0,.48);padding:4px 8px;border-radius:10px;z-index:6;line-height:1.35;}
.dy-sheet{position:fixed;left:0;right:0;bottom:0;max-height:65%;background:#fff;z-index:130;
 border-radius:14px 14px 0 0;display:none;color:#262522;}
.dy-sheet.show{display:block;}
.dy-sheet-hd{padding:14px;font-size:15px;font-weight:bold;border-bottom:1px solid #EDE9E2;}
.dy-sheet-bd{padding:10px;max-height:46vh;overflow:auto;display:-webkit-box;-webkit-box-orient:horizontal;
 -webkit-box-wrap:wrap;}
.dy-sheet-bd a{display:block;width:20%;margin:1.5%;padding:9px 0;text-align:center;font-size:13px;
 background:#F4F1EE;color:#5A524B;border-radius:6px;text-decoration:none;}
.dy-sheet-ft{padding:12px;text-align:center;color:#8A6A52;border-top:1px solid #EDE9E2;font-size:14px;}
/* 旧卡片样式保留供列表页兼容 */
.drama-grid{display:-webkit-box;-webkit-box-orient:horizontal;-webkit-box-wrap:wrap;-webkit-box-align:start;}
.drama-card{width:48%;margin:0 1% 14px;display:block;text-decoration:none;color:#262522;}
.drama-cov{position:relative;width:100%;height:150px;border-radius:10px;background:#FA6725;}
.drama-play{position:absolute;left:50%;top:50%;margin:-18px 0 0 -18px;width:36px;height:36px;border-radius:50%;
 background:rgba(0,0,0,.5);color:#fff;font-size:14px;line-height:36px;text-align:center;}
.drama-title{font-size:13px;font-weight:bold;margin-top:6px;line-height:1.3;
 overflow:hidden;text-overflow:ellipsis;white-space:nowrap;}
.drama-meta{font-size:11px;color:#A09589;margin-top:3px;}
.drama-intro{font-size:13px;color:#6B625A;line-height:1.6;margin:10px 2px;}
.ep-grid{display:-webkit-box;-webkit-box-orient:horizontal;-webkit-box-wrap:wrap;}
.ep-btn{display:block;width:20%;margin:0 1.5% 8px;padding:8px 0;text-align:center;font-size:12px;
 background:#F4F1EE;color:#5A524B;border-radius:6px;text-decoration:none;}
.ep-btn.sel{background:#FA6725;color:#fff;}
.loadmore .spin{display:inline-block;width:14px;height:14px;border:2px solid #EAD5CC;
 border-top-color:#FA6725;border-radius:50%;vertical-align:-2px;margin-right:6px;
 -webkit-animation:sp .7s linear infinite;}
@-webkit-keyframes sp{to{-webkit-transform:rotate(360deg);}}
/* 阅读设置面板 */
.readset{background:#FFFFFF;border:1px solid #E7E2D8;border-radius:12px;
 padding:14px;margin-top:12px;}
.readset .row{display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:justify;padding:8px 0;}
.readset .row span{font-size:14px;color:#8A6A52;}
.readset .btns a{display:inline-block;padding:6px 14px;margin:0 4px;border:1px solid #d8cabc;
 border-radius:16px;text-decoration:none;color:#8A6A52;font-size:13px;}
.readset .btns a.sel{background:#FA6725;color:#fff;border-color:#FA6725;}
.readset .btns a:active{opacity:.85;}
.rec-card{background:#FFFFFF;border:1px solid #E7E2D8;border-radius:12px;
 padding:14px;margin-bottom:10px;}
/* 用户卡 + 分组列表（我的页） */
.userbar{background:#FFFFFF;border:1px solid #E7E2D8;border-radius:12px;
 padding:14px;margin-bottom:12px;font-size:14px;}
.userbar a{color:#FA6725;text-decoration:none;margin-left:8px;}
.m-user{position:relative;background:#FFFFFF;border:1px solid #EFEBE4;
 border-radius:12px;padding:14px 14px 14px 80px;margin:10px 0 14px;min-height:56px;}
.m-avatar{position:absolute;left:14px;top:50%;margin-top:-24px;width:48px;height:48px;
 border-radius:50%;background:#FA6725;color:#fff;font-size:22px;font-weight:800;
 display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:center;}
.m-uname{font-size:17px;font-weight:bold;color:#262522;line-height:1.6;}
.m-login,.m-logout{position:absolute;right:12px;top:50%;margin-top:-13px;
 font-size:13px;color:#fff;background:#FA6725;padding:6px 12px;border-radius:15px;white-space:nowrap;}
.m-logout{background:#F5F2ED;color:#8A7E72;}
.m-group{background:#FFFFFF;border:1px solid #EFEBE4;border-radius:12px;margin-bottom:10px;overflow:hidden;}
.m-gt{font-size:12px;color:#A09589;font-weight:bold;padding:10px 14px;background:#FAF8F4;
 border-bottom:1px solid #EFEBE4;letter-spacing:1px;}
.m-row{display:block;position:relative;padding:12px 30px 12px 54px;border-bottom:1px solid #F0EDE7;min-height:46px;}
.m-row:last-child{border-bottom:0;}
.m-row:active{background:#F6F3EE;}
.mr-ico{position:absolute;left:14px;top:50%;margin-top:-13px;font-size:14px;font-weight:bold;
 width:26px;height:26px;line-height:26px;text-align:center;border-radius:8px;
 background:#FA6725;color:#fff;}
.mr-txt{display:block;}
.mr-name{display:block;font-size:15px;color:#262522;line-height:1.4;}
.mr-sub{display:block;font-size:12px;color:#A09589;margin-top:2px;}
.mr-arrow{position:absolute;right:12px;top:50%;margin-top:-13px;font-size:22px;color:#C9BFB4;}
.mtip{font-size:12px;color:#A09589;text-align:center;padding:8px 14px 24px;line-height:1.6;}
/* 版权声明（我的页） */
.copyright{background:#FFF7F2;border:1px solid #EFCEBD;border-radius:10px;padding:12px 14px;margin:10px 2px 4px;font-size:13px;color:#6A5C52;line-height:1.7;}
.copyright h3{font-size:15px;margin:0 0 6px;color:#B23A2E;}
.copyright b{color:#B23A2E;}
/* 聊天式反馈消息（iOS6 兼容：不用 flex gap / CSS变量） */
.msg-list{padding:8px 4px 70px;}
.msg-row{margin:10px 0;overflow:hidden;}
.msg-bub{max-width:78%;padding:9px 12px;border-radius:14px;font-size:14px;line-height:1.55;word-break:break-word;white-space:pre-wrap;}
.msg-doc{padding:8px 10px;max-width:92%;}
.msg-doc-h{font-weight:bold;font-size:13px;margin-bottom:6px;overflow:hidden;}
.msg-doc-btn{float:right;font-size:11px;padding:2px 8px;border:1px solid #DDD5CB;background:#fff;color:#FA6725;border-radius:6px;}
.msg-doc-body{white-space:pre-wrap;word-break:break-word;font-size:12px;line-height:1.6;margin:0;max-height:220px;overflow:hidden;font-family:Menlo,Consolas,monospace;}
.msg-doc.open .msg-doc-body{max-height:none;overflow:visible;}
.msg-user{float:right;background:#FA6725;color:#fff;border-bottom-right-radius:3px;}
.msg-me{float:left;background:#FFFFFF;color:#262522;border:1px solid #EFEBE4;border-bottom-left-radius:3px;}
.msg-build{float:left;background:#FA6725;color:#fff;border-bottom-left-radius:3px;}
.msg-time{font-size:10px;color:#B0A69A;display:block;margin:2px 6px;}
.msg-user+.msg-time{text-align:right;}
.msg-bar{position:fixed;bottom:48px;left:0;right:0;background:#FFFFFF;border-top:1px solid #EDE9E2;
 padding:8px 8px;z-index:45;}
.math{font-family:Georgia,"Times New Roman",serif;font-style:italic;background:#F7F5F0;padding:0 3px;border-radius:3px;}
.math-block{display:block;text-align:center;margin:6px 0;padding:4px 6px;background:#F7F5F0;border-radius:6px;overflow-x:auto;}
.math-frac{font-style:normal;}
.md-code{background:#F4F3EF;border:1px solid #EDE9E2;border-radius:6px;padding:8px;font-size:12px;overflow-x:auto;white-space:pre-wrap;}
.md-ul{margin:6px 0;padding-left:20px;} .md-h{margin:6px 0;font-size:15px;}
.msg-bub code{background:rgba(0,0,0,.06);padding:1px 3px;border-radius:3px;font-size:12px;}
.msg-bar input[type=text]{width:66%;padding:9px 10px;border:1px solid #EDE9E2;border-radius:16px;
 font-size:14px;-webkit-appearance:none;outline:none;background:#F7F5F0;}
.msg-bar input[type=button]{width:21%;padding:9px 0;border:0;border-radius:16px;background:#FA6725;
 color:#fff;font-size:14px;font-weight:bold;-webkit-appearance:none;}
.msg-empty{text-align:center;color:#A09589;font-size:13px;padding:30px 10px;line-height:1.7;}
.msg-imgs{margin:2px 0 0;}
.msg-imgs img{max-width:148px;max-height:148px;border-radius:8px;margin:2px 4px 2px 0;vertical-align:top;cursor:pointer;background:#F4F3EF;}
.msg-bub .msg-imgs:first-child{margin-top:0;}
.msg-pick{display:inline-block;width:10%;height:36px;line-height:34px;text-align:center;font-size:22px;color:#FA6725;border:1px solid #EDE9E2;border-radius:16px;background:#F7F5F0;cursor:pointer;-webkit-box-sizing:border-box;box-sizing:border-box;}
.msg-pre{position:fixed;bottom:92px;left:0;right:0;background:#FFFFFF;border-top:1px solid #EDE9E2;padding:6px 8px;display:none;z-index:46;white-space:nowrap;overflow-x:auto;}
.msg-pre .pitem{display:inline-block;position:relative;margin-right:8px;}
.msg-pre img{height:52px;border-radius:6px;display:block;background:#F4F3EF;}
.msg-pre b{position:absolute;right:-5px;top:-6px;width:19px;height:19px;line-height:19px;text-align:center;background:#E53935;color:#fff;border-radius:50%;font-size:12px;font-weight:normal;cursor:pointer;}
.img-view{position:fixed;left:0;top:0;right:0;bottom:0;background:rgba(0,0,0,.9);z-index:300;display:none;text-align:center;}
.img-view img{max-width:96%;max-height:84%;margin-top:8%;border-radius:6px;}
.img-view .iv-hint{color:rgba(255,255,255,.7);font-size:12px;margin-top:10px;}

/* 版权公告弹窗（iOS6 兼容：垂直居中，小屏完整显示） */
.notice-mask{position:fixed;left:0;top:0;right:0;bottom:0;background:rgba(0,0,0,.5);z-index:200;
 display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:center;overflow-y:auto;-webkit-overflow-scrolling:touch;
 margin:0;padding:10px 0;}
.notice-panel{width:90%;max-width:340px;background:#FFFFFF;border-radius:12px;padding:15px 15px 13px;
 box-shadow:0 4px 20px rgba(0,0,0,.2);-webkit-box-sizing:border-box;box-sizing:border-box;}
.notice-panel h3{font-size:15px;margin:0 0 8px;color:#262522;line-height:1.35;}
.notice-panel .notice-txt{font-size:12px;color:#5A4E44;line-height:1.6;margin-bottom:9px;}
.notice-btns{text-align:center;margin-top:10px;}
.notice-btns a.nav{display:inline-block;background:#FA6725;color:#FFFFFF;text-decoration:none;border-radius:8px;
 padding:10px 30px;font-weight:bold;font-size:14px;min-width:120px;}
.notice-btns a.nav:active{opacity:.85;}
/* 段评浮层（iOS6 兼容） */
.pc-mask{display:none;position:fixed;left:0;top:0;right:0;bottom:0;background:rgba(0,0,0,.45);z-index:100;}
.pc-panel{display:none;position:fixed;left:0;right:0;bottom:0;background:#FFFFFF;z-index:101;
 border-radius:14px 14px 0 0;padding:14px;max-height:70%;overflow:auto;}
.pc-panel.open{display:block;}
.pc-mask.open{display:block;}
.pc-panel h3{font-size:15px;margin:0 0 10px;color:#262522;}
.pc-item{font-size:13px;color:#5A4E44;padding:8px 0;border-bottom:1px solid #F0EDE7;line-height:1.5;}
.pc-item b{color:#FA6725;}
.pc-in{width:100%;padding:9px 10px;border:1px solid #EDE9E2;border-radius:8px;font-size:14px;
 -webkit-appearance:none;outline:none;background:#F7F5F0;box-sizing:border-box;}
.pc-send{margin-top:8px;width:140px;padding:8px 16px;border:0;border-radius:8px;background:#FA6725;
 color:#fff;font-size:14px;font-weight:bold;-webkit-appearance:none;display:block;margin:8px auto 0;}
.pc-none{font-size:12px;color:#A09589;padding:10px 0;text-align:center;}
/* 段评气泡（段落末尾，对齐 fqapp 段评气泡） */
.pc-bubble{display:inline-block;margin:0 0 0 6px;padding:1px 6px;font-size:10px;line-height:1.4;
 vertical-align:middle;color:#A09589;background:#F5F2ED;border:1px solid #EDE9E2;
 border-radius:11px;cursor:pointer;white-space:nowrap;}
.pc-bubble.on{color:#FFFFFF;background:#FA6725;border-color:#FA6725;font-weight:bold;}
/* 段评/短评图片与全屏看图（iOS6 兼容） */
.pc-item img,.sr-card img{display:block;max-width:100%;height:auto;border-radius:6px;margin:6px 0;cursor:pointer;}
.pc-imgs{display:-webkit-box;-webkit-box-orient:horizontal;-webkit-box-wrap:wrap;margin:4px -3px;}
.pc-imgs img{width:31%;margin:1%;max-width:31%;height:auto;-webkit-box-sizing:border-box;box-sizing:border-box;}
.pc-up{display:inline-block;margin-top:8px;padding:5px 10px;font-size:12px;color:#FA6725;
 border:1px solid #F4CBB8;border-radius:8px;background:#FFF8F3;cursor:pointer;}
.sr-wrap{padding:10px 14px 18px;}
.sr-card{padding:10px 0;border-bottom:1px solid #F0EDE7;font-size:13px;color:#5A4E44;line-height:1.55;}
.sr-hd{display:-webkit-box;-webkit-box-align:center;margin-bottom:5px;}
.sr-av{width:28px;height:28px;border-radius:50%;background:#F6E7DC;color:#FA6725;
 font-size:13px;font-weight:bold;line-height:28px;text-align:center;margin-right:8px;flex:0 0 28px;overflow:hidden;}
.sr-av img{width:28px;height:28px;margin:0;border-radius:50%;object-fit:cover;}
.sr-name{font-weight:bold;color:#262522;}
.sr-meta{margin-left:auto;color:#A09589;font-size:11px;}
.sr-txt{white-space:pre-wrap;}
.fy-imgview{display:none;position:fixed;left:0;top:0;right:0;bottom:0;z-index:99999;
 background:rgba(0,0,0,.92);text-align:center;}
.fy-imgview.open{display:block;}
.fy-imgview img{max-width:100%;max-height:92%;margin-top:4%;}
/* 阅读背景4色选择（fqapp 风格） */
.pm-grid{padding:8px 12px 12px;}
.pm-grid a{display:inline-block;width:23%;text-align:center;font-size:12px;color:#8A7E72;
 text-decoration:none;vertical-align:top;}
.pm-grid .pm-sw{display:block;width:44px;height:44px;line-height:44px;margin:0 auto 5px;
 border-radius:50%;border:2px solid #EDE9E2;}
.pm-grid a.sel{color:#FA6725;font-weight:bold;}
.pm-grid a.sel .pm-sw{border-color:#FA6725;box-shadow:0 0 0 2px rgba(250,103,37,.2);}
/* 阅读页书名条（点进书可看详情） */
.book-bar{display:block;background:#FFFFFF;border:1px solid #EFEBE4;border-radius:10px;
 padding:10px 14px;margin-top:10px;text-decoration:none;}
.bb-name{display:block;font-size:14px;font-weight:bold;color:#262522;overflow:hidden;
 white-space:nowrap;text-overflow:ellipsis;}
.bb-go{display:block;font-size:12px;color:#FA6725;margin-top:3px;}
.book-bar:active{background:#FAF8F4;}
/* 输入框 */
input.field{width:92%;padding:11px;border:1px solid #d8cabc;border-radius:10px;font-size:15px;
 margin-bottom:10px;-webkit-appearance:none;box-sizing:border-box;background:#fff;}
/* 设置页 */
.settings-box{margin-bottom:14px;}
.set-group{background:#FFFFFF;border:1px solid #E7E2D8;border-radius:12px;
 margin-bottom:10px;overflow:hidden;}
.set-title{background:#f4f1ee;padding:10px 14px;font-size:13px;font-weight:bold;color:#8a7668;
 border-bottom:1px solid #E7E2D8;}
.settings-box .readset{margin:0;border:none;}
.settings-box .readset .row{padding:10px 14px;}
/* 翻页模式浮层 */
.pagemode{position:fixed;left:0;top:0;right:0;bottom:0;background:rgba(0,0,0,.55);display:none;
 z-index:1000;-webkit-box-align:center;-webkit-box-pack:center;}
.pagemode .pop{background:#FFFFFF;border-radius:12px;width:86%;max-width:340px;padding:20px;text-align:center;}
.pagemode .pop h3{font-size:16px;font-weight:bold;margin:0 0 14px;color:#262522;}
.pagemode .pop .btns{display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:center;gap:10px;flex-wrap:wrap;}
.pagemode .pop a{display:inline-block;padding:10px 22px;border:1px solid #EDE9E2;border-radius:10px;
 text-decoration:none;color:#262522;font-size:14px;min-width:70px;}
.pagemode .pop a.sel{background:#FA6725;color:#fff;border-color:#FA6725;}
.pagemode .pop a.close{margin-top:14px;display:block;background:#F5F2ED;color:#8A7E72;}
.pagemode .pop a.close:active{background:#EFE8DE;}
.pagemode .pop a:active{opacity:.85;}
/* 翻页模式类名 */
body.pm-night{background:#1c1a18!important;color:#d9cfc4!important;}
body.pm-night header{background:linear-gradient(90deg,#3E322A,#2E2822)!important;}
body.pm-night .topbar,body.pm-night .feed,body.pm-night .searchbox,body.pm-night .channels a,body.pm-night .m-group,body.pm-night .m-row,body.pm-night .m-user{
 background:#2b2723!important;border-color:#3d362e!important;}
body.pm-night .art,body.pm-night .readset,body.pm-night .tabbar,body.pm-night .rec-card,body.pm-night .userbar,body.pm-night .set-group{
 background:#2b2723!important;border-color:#3d362e!important;}
body.pm-night .art .body,body.pm-night .ttl,body.pm-night .art h2,body.pm-night .subhead,body.pm-night .m-uname,body.pm-night .mr-name{color:#d9cfc4!important;}
body.pm-night ul.list li a,body.pm-night .pc-card{background:#2b2723!important;border-color:#3d362e!important;color:#d9cfc4!important;}
body.pm-night .feed .fname,body.pm-night .subhead{color:#d9cfc4!important;}
body.pm-night .feed .ftag{background:#3d362e!important;color:#c9bfb5!important;}
body.pm-night .meta,body.pm-night .fauthor,body.pm-night .fabs,body.pm-night .ink-sub,body.pm-night .mr-sub,body.pm-night .mr-arrow{color:#8a7e72!important;}
body.pm-night .section-title,body.pm-night .set-title{color:#a08e80!important;}
body.pm-night .pc-card .t{color:#fff!important;} body.pm-night .pc-card .m{color:#aaa!important;}
body.pm-night .readset .btns a{background:#333!important;color:#fff!important;border-color:#555!important;}
body.pm-night .set-title{background:#1a1a1a!important;color:#ccc!important;border-color:#333!important;}
body.pm-night .hdr-menu-pop{background:#2b2723!important;border-color:#3d362e!important;}
body.pm-night .hdr-menu-pop a{background:#2b2723!important;color:#d9cfc4!important;}
body.pm-night .hdr-menu-pop a:active{background:#3d362e!important;}
body.pm-sepia{background:#f4efe1!important;color:#5a432c!important;}
body.pm-sepia header{background:linear-gradient(90deg,#8a6a52,#6a4a3a)!important;}
body.pm-sepia .topbar,body.pm-sepia .feed,body.pm-sepia .searchbox,body.pm-sepia .channels a,body.pm-sepia .m-group,body.pm-sepia .m-row,body.pm-sepia .m-user{
 background:#e8dcc8!important;border-color:#d9c8ac!important;}
body.pm-sepia .art,body.pm-sepia .readset,body.pm-sepia .tabbar,body.pm-sepia .rec-card,body.pm-sepia .userbar,body.pm-sepia .set-group{
 background:#e8dcc8!important;border-color:#d9c8ac!important;color:#5a432c!important;}
body.pm-sepia .art .body,body.pm-sepia .ttl,body.pm-sepia .art h2,body.pm-sepia .subhead,body.pm-sepia .m-uname,body.pm-sepia .mr-name{color:#5a432c!important;}
body.pm-sepia ul.list li a,body.pm-sepia .pc-card{background:#e8dcc8!important;border-color:#d9c8ac!important;color:#5a432c!important;}
body.pm-sepia .feed .fname{color:#5a432c!important;}
body.pm-sepia .feed .ftag{background:#d9c8ac!important;color:#5a432c!important;}
body.pm-sepia .meta,body.pm-sepia .fauthor,body.pm-sepia .fabs,body.pm-sepia .mr-sub,body.pm-sepia .mr-arrow{color:#8a7a60!important;}
body.pm-sepia .section-title,body.pm-sepia .set-title{color:#8a7a60!important;}
body.pm-sepia .pc-card .t{color:#5a432c!important;} body.pm-sepia .pc-card .m{color:#8a7a60!important;}
body.pm-sepia .readset .btns a{background:#d9c8ac!important;color:#5a432c!important;border-color:#b79b7a!important;}
body.pm-sepia .set-title{background:#d2c4b0!important;color:#5a432c!important;border-color:#b79b7a!important;}
body.pm-sepia .hdr-menu-pop{background:#e8dcc8!important;border-color:#d9c8ac!important;}
body.pm-sepia .hdr-menu-pop a{background:#e8dcc8!important;color:#5a432c!important;}
body.pm-sepia .hdr-menu-pop a:active{background:#d9c8ac!important;}
body.pm-green{background:#e8f4e8!important;color:#2d5a2d!important;}
body.pm-green header{background:linear-gradient(90deg,#6a9a6a,#4a7a4a)!important;}
body.pm-green .topbar,body.pm-green .feed,body.pm-green .searchbox,body.pm-green .channels a,body.pm-green .m-group,body.pm-green .m-row,body.pm-green .m-user{
 background:#d8ecd8!important;border-color:#c8dcc8!important;}
body.pm-green .art,body.pm-green .readset,body.pm-green .tabbar,body.pm-green .rec-card,body.pm-green .userbar,body.pm-green .set-group{
 background:#d8ecd8!important;border-color:#c8dcc8!important;color:#2d5a2d!important;}
body.pm-green .art .body,body.pm-green .ttl,body.pm-green .art h2,body.pm-green .subhead,body.pm-green .m-uname,body.pm-green .mr-name{color:#2d5a2d!important;}
body.pm-green ul.list li a,body.pm-green .pc-card{background:#d8ecd8!important;border-color:#c8dcc8!important;color:#2d5a2d!important;}
body.pm-green .feed .fname{color:#2d5a2d!important;}
body.pm-green .feed .ftag{background:#c8dcc8!important;color:#2d5a2d!important;}
body.pm-green .meta,body.pm-green .fauthor,body.pm-green .fabs,body.pm-green .mr-sub,body.pm-green .mr-arrow{color:#6a8a6a!important;}
body.pm-green .section-title,body.pm-green .set-title{color:#6a8a6a!important;}
body.pm-green .pc-card .t{color:#2d5a2d!important;} body.pm-green .pc-card .m{color:#6a8a6a!important;}
body.pm-green .readset .btns a{background:#c8dcc8!important;color:#2d5a2d!important;border-color:#a8bcac!important;}
body.pm-green .set-title{background:#c2d6c2!important;color:#2d5a2d!important;border-color:#a8bcac!important;}
body.pm-green .hdr-menu-pop{background:#d8ecd8!important;border-color:#c8dcc8!important;}
body.pm-green .hdr-menu-pop a{background:#d8ecd8!important;color:#2d5a2d!important;}
body.pm-green .hdr-menu-pop a:active{background:#c8dcc8!important;}
/* 底部 Tab 栏 */
.tabbar{position:fixed;bottom:0;left:0;right:0;height:48px;background:#FFFFFF;
 border-top:1px solid #EDE9E2;display:-webkit-box;-webkit-box-orient:horizontal;z-index:120;}
body.dy-mode .tabbar{display:none!important;}
body.dy-mode .tabbar a{color:rgba(255,255,255,.8)!important;}
body.dy-mode .tabbar a.on{color:#fff!important;}
.tabbar a{-webkit-box-flex:1;width:25%;min-width:0;display:block;text-align:center;
 text-decoration:none;color:#8A7E72;font-size:14px;line-height:47px;position:relative;}
.tabbar a:active{opacity:.7;}
.tabbar a.on{color:#FA6725;font-weight:bold;}
.tabbar a.on:before{content://;position:absolute;top:0;left:30%;right:30%;height:3px;background:#FA6725;}

.tabbar a.on .ti{filter:drop-shadow(0 0 2px rgba(250,103,37,.5));}
/* 夜间模式 */
body.night{background:#1c1a18!important;color:#d9cfc4!important;}
body.night header{background:linear-gradient(90deg,#3E322A,#2E2822)!important;}
body.night .topbar,body.night .feed,body.night .searchbox,body.night .channels a,body.night .m-group,body.night .m-row,body.night .m-user{
 background:#2b2723!important;border-color:#3d362e!important;}
body.night .art,body.night .readset,body.night .tabbar,body.night .rec-card,body.night .userbar,body.night .set-group{
 background:#2b2723!important;border-color:#3d362e!important;}
body.night .art .body,body.night .ttl,body.night .art h2,body.night .subhead,body.night .m-uname,body.night .mr-name{color:#d9cfc4!important;}
body.night ul.list li a,body.night .pc-card{background:#2b2723!important;border-color:#3d362e!important;color:#d9cfc4!important;}
body.night .feed .fname,body.night .subhead{color:#d9cfc4!important;}
body.night .feed .ftag{background:#3d362e!important;color:#c9bfb5!important;}
body.night .meta,body.night .fauthor,body.night .fabs,body.night .ink-sub,body.night .mr-sub,body.night .mr-arrow{color:#8a7e72!important;}
body.night .section-title,body.night .set-title{color:#a08e80!important;}
body.night .pc-card .t{color:#fff!important;} body.night .pc-card .m{color:#aaa!important;}
body.night .readset .btns a{background:#333!important;color:#fff!important;border-color:#555!important;}
body.night .set-title{background:#1a1a1a!important;color:#ccc!important;border-color:#333!important;}
body.night .hdr-menu-pop{background:#2b2723!important;border-color:#3d362e!important;}
body.night .hdr-menu-pop a{background:#2b2723!important;color:#d9cfc4!important;}
body.night .hdr-menu-pop a:active{background:#3d362e!important;}
/* 省电模式 */
body.powersave{background:#000000!important;color:#fff!important;}
body.powersave header{background:#111!important;}
body.powersave .topbar,body.powersave .feed,body.powersave .searchbox,body.powersave .channels a,body.powersave .m-group,body.powersave .m-row,body.powersave .m-user{
 background:#111111!important;border-color:#333!important;}
body.powersave .art,body.powersave .readset,body.powersave .tabbar,body.powersave .rec-card,body.powersave .userbar,body.powersave .set-group,body.powersave .pc-card{
 background:#111111!important;border-color:#333!important;color:#fff!important;}
body.powersave .art .body,body.powersave .ttl,body.powersave .art h2,body.powersave .subhead,body.powersave .m-uname,body.powersave .mr-name{color:#fff!important;}
body.powersave .meta,body.powersave .fauthor,body.powersave .fabs,body.powersave .ink-sub,body.powersave .mr-sub,body.powersave .mr-arrow{color:#aaa!important;}
body.powersave .section-title,body.powersave .set-title{color:#888!important;}
body.powersave .pc-card .t{color:#fff!important;} body.powersave .pc-card .m{color:#aaa!important;}
body.powersave .readset .btns a{background:#333!important;color:#fff!important;border-color:#555!important;}
body.powersave .set-title{background:#1a1a1a!important;color:#ccc!important;border-color:#333!important;}
body.powersave .tabbar a{color:#888!important;} body.powersave .tabbar a.on{color:#fff!important;}
body.powersave .nav,body.powersave .pc-btn{background:#333!important;color:#fff!important;}
body.powersave .cover{background:#222!important;color:#fff!important;}
body.powersave .feed .ftag{background:#222!important;color:#aaa!important;}
body.powersave .hdr-menu-pop{background:#111!important;border-color:#333!important;}
body.powersave .hdr-menu-pop a{background:#111!important;color:#ccc!important;}
body.powersave .hdr-menu-pop a:active{background:#222!important;}
body.powersave .pagemode .pop{background:#111!important;color:#fff!important;}
body.powersave .pagemode .pop h3{color:#fff!important;}
body.powersave .pagemode .pop a{background:#222!important;color:#fff!important;border-color:#444!important;}
body.powersave .pagemode .pop a.sel{background:#FA6725!important;color:#fff!important;}
body.powersave .pagemode .pop a.close{background:#222!important;color:#888!important;}
@media (min-width:768px){
 .wrap{max-width:720px;padding:14px 12px 70px;}
 header{padding:10px 18px;}
 .tabbar{left:50%;right:auto;width:720px;max-width:720px;-webkit-transform:translateX(-50%);border-radius:12px 12px 0 0;border-left:1px solid #EDE9E2;border-right:1px solid #EDE9E2;}
 .msg-bar{left:50%;right:auto;width:720px;max-width:720px;-webkit-transform:translateX(-50%);}
 #feedList:after{content:"";display:block;clear:both;}
 .feed{float:left;width:47.5%;margin:0 1.25% 10px;}
 .feed .fabs{height:34px;}
 .art{padding:16px 20px;}
 body.pm-night .tabbar,body.night .tabbar{border-left-color:#3a3631;border-right-color:#3a3631;}
}
@media (max-width:320px){header h1{font-size:17px;} .art .body{font-size:18px;}}
/* 沉浸阅读/听书：隐藏顶栏与底部主导航，正文占满屏幕 */
body.immersive header,body.immersive .tabbar{display:none!important;}
body.immersive .wrap{padding:14px 14px 64px;}
.rd-tool{position:fixed;bottom:0;left:0;right:0;height:48px;background:#FFFFFF;
 border-top:1px solid #EDE9E2;display:-webkit-box;-webkit-box-orient:horizontal;z-index:80;}
.rd-tool a{-webkit-box-flex:1;display:block;text-align:center;line-height:47px;
 font-size:13px;color:#292724;text-decoration:none;}
.rd-tool a:first-child{color:#FA6725;font-weight:bold;}
.rd-tool a:active{background:#FAF9F6;color:#FA6725;}
.rd-tool a svg{display:block;margin:0 auto 2px;}
.rd-tool a span{display:block;font-size:10px;line-height:14px;margin-top:-4px;}
body.immersive .art{margin:0;padding:0;}
body.immersive .art h2{font-size:19px;margin:0 0 12px;color:#292724;}
body.immersive .art .body{font-size:17px;line-height:1.75;}
@media (max-width:320px){body.immersive .art .body{font-size:16px;line-height:1.7;}}
body.immersive .nav{display:inline-block;margin:8px 4px;padding:8px 14px;border-radius:16px;
 background:#FAF9F6!important;border:1px solid #E5E2DC!important;color:#292724!important;
 font-size:13px;text-decoration:none;}
'''

JS = r'''
function getFavs(){try{return JSON.parse(localStorage.getItem('fy_favs')||'[]');}catch(e){return [];}}
function toggleFav(id,name,cover,finish){var a=getFavs(),found=false,n=[];for(var i=0;i<a.length;i++){if(a[i].id==id){found=true;a[i].finish=finish;n.push(a[i]);}else{n.push(a[i]);}}if(!found){n.push({id:id,name:name,cover:cover||'',finish:finish||0});}saveFavs(n);renderFav(id);var box=document.getElementById('shelf');if(box)loadShelf();}
function renderFav(id){var el=document.getElementById('favbtn');if(!el)return;var a=getFavs(),has=false;for(var i=0;i<a.length;i++){if(a[i].id==id)has=true;}el.innerHTML=has?'已在书架':'+ 加入书架';}
function getMeta(){try{var m=JSON.parse(localStorage.getItem('fy_meta')||'{}');
  if(m._d&&m._d===new Date().toDateString())return m;return {};}catch(e){return {};}}
function saveMeta(m){try{m._d=new Date().toDateString();localStorage.setItem('fy_meta',JSON.stringify(m));}catch(e){}}
function loadShelf(){var a=getFavs(),box=document.getElementById('shelf');if(!box)return;if(a.length==0){box.innerHTML='<div class="empty">书架还是空的<br>搜索小说后点「加入书架」即可收藏</div>';return;}
  renderShelf(a);loadShelfMeta(a);}
function renderShelf(a){var box=document.getElementById('shelf');if(!box)return;
  var colors=['#FA6725','#FA6725','#8a9a6a','#7a8fa8','#a8829a','#a8945a'];
  var prog={};try{prog=JSON.parse(localStorage.getItem('fy_prog')||'{}');}catch(e){}
  var meta=getMeta();var h='<ul class="list">';
  for(var i=0;i<a.length;i++){var c=colors[i%colors.length];var nm=a[i].name||'书籍';var cv=a[i].cover||'';
    var covstyle=cv?('background-image:url('+cv+');background-size:cover;background-position:center'):('background:'+c);
    var p=prog[a[i].id];var progTxt=p&&p.t?('读到 '+p.t+(p.para&&p.para>0?('·第'+(p.para+1)+'段'):'')):'';
    var fin=a[i].finish==1?'完结':'连载';var bg=((a[i].finish==1)?'#7a8fa8':'#FA6725');
    // 已更新判断：连载书 + 有进度 + 读到的章节 != 最新章节 + 最新章在读完时间之后
    if(a[i].finish!=1&&p&&p.iid){var mt=meta[a[i].id];
      if(mt&&mt.last_iid&&mt.last_iid!=p.iid){fin='已更新';bg='#E8791E';}}
    var badge='<span class="upd-badge" style="background:'+bg+'">'+fin+'</span>';
    var pbadge=progTxt?('<span class="prog-badge">'+esc(progTxt)+'</span>'):'';
    var firstChar=nm?esc(nm.substring(0,1)):'书';
    var icoHtml=cv?'':('<span class="cover-ico"></span>'
                        +'<span class="cover-line"></span>'
                        +'<span class="cover-line sm"></span>'
                        +'<span class="first">'+firstChar+'</span>');
    h+='<li><a href="/book/'+a[i].id+'"><div class="bookcard"><div class="cover" style="'+covstyle+'">'+icoHtml+badge+pbadge+'</div><div class="binfo"><div class="ttl">'+esc(nm)+'</div><div class="meta">'+(progTxt?'继续阅读 →':'点击进入目录 →')+'</div></div></div></a></li>';}
  box.innerHTML=h+'</ul>';}
function loadShelfMeta(a){var meta=getMeta();var ids=[];for(var i=0;i<a.length;i++){if(a[i].finish!=1&&!meta[a[i].id])ids.push(a[i].id);}
  if(!ids.length)return;var x=new XMLHttpRequest();
  x.open('GET','/api/bookmeta?ids='+encodeURIComponent(ids.join(',')),true);
  x.onreadystatechange=function(){if(x.readyState!==4||x.status!==200)return;
    try{var j=JSON.parse(x.responseText),m=getMeta(),mm=j.meta||{};
      for(var k in mm){if(mm.hasOwnProperty(k))m[k]=mm[k];}
      saveMeta(m);renderShelf(getFavs());}catch(e){}};x.send();}
// ===== 书架云端同步 =====
function syncShelf(){if(window.__fyFetching)return;var u=document.getElementById('__fy_user');if(!u||!u.value)return;var a=getFavs(),p={};try{p=JSON.parse(localStorage.getItem('fy_prog')||'{}');}catch(e){}
var arr=[];for(var k in p){if(!p.hasOwnProperty(k))continue;var v=p[k];if(v&&v.iid)arr.push({bid:k,iid:v.iid,para:v.para||0,title:v.t||'',ts:Math.floor((v.at||Date.now())/1000)});}
var xhr=new XMLHttpRequest();xhr.open('POST','/api/sync',true);xhr.setRequestHeader('Content-Type','application/x-www-form-urlencoded');
xhr.send('user='+encodeURIComponent(u.value)+'&shelf='+encodeURIComponent(JSON.stringify(a))+'&progress='+encodeURIComponent(JSON.stringify(arr)));}
function fetchShelf(){var u=document.getElementById('__fy_user');if(!u||!u.value)return;window.__fyFetching=true;var xhr=new XMLHttpRequest();xhr.onreadystatechange=function(){if(xhr.readyState!==4)return;window.__fyFetching=false;if(xhr.status===200){try{var j=JSON.parse(xhr.responseText);var items=j.shelf||j.items||[];var local=getFavs();var ids={};for(var i=0;i<local.length;i++)ids[local[i].id]=true;var merged=false;for(var i=0;i<items.length;i++){if(!ids[items[i].id]){local.push(items[i]);ids[items[i].id]=true;merged=true;}}if(merged){saveFavsSilent(local);}
var remote=j.progress||{},cur={};try{cur=JSON.parse(localStorage.getItem('fy_prog')||'{}');}catch(e){}
var pm=false;for(var bid in remote){if(!remote.hasOwnProperty(bid))continue;var r=remote[bid],c=cur[bid];if(!c||(r.ts||0)>(c.at||0)/1000){cur[bid]={iid:r.iid,t:r.title||'',para:r.para||0,at:(r.ts||0)*1000};pm=true;}}
if(pm)localStorage.setItem('fy_prog',JSON.stringify(cur));
window.__fyLastProg=(function(){try{return localStorage.getItem('fy_prog')||'';}catch(e){return '';}})();
var box=document.getElementById('shelf');if(box)loadShelf();}catch(e){window.__fyFetching=false;}}};xhr.open('GET','/api/sync?user='+encodeURIComponent(u.value),true);xhr.send();}
// 阅读进度自动云同步：fy_prog 任意写入后节流上传，换端口/换设备也能恢复进度
window.__fyLastProg=(function(){try{return localStorage.getItem('fy_prog')||'';}catch(e){return '';}})();
window.__fySyncTimer=0;
function scheduleSync(){if(window.__fySyncTimer)return;window.__fySyncTimer=setTimeout(function(){window.__fySyncTimer=0;syncShelf();},600);}
setInterval(function(){if(window.__fyFetching)return;try{var v=localStorage.getItem('fy_prog')||'';if(v!==window.__fyLastProg){window.__fyLastProg=v;scheduleSync();}}catch(e){}},1000);
window.addEventListener('beforeunload',function(){syncShelf();},false);
// 静态保存：只写 localStorage，不再调用 syncShelf（避免与 fetchShelf 互相触发造成重复上传）
function saveFavsSilent(a){try{localStorage.setItem('fy_favs',JSON.stringify(a));}catch(e){}}
// 带同步的保存：写 localStorage 并上传云端
function saveFavs(a){saveFavsSilent(a);syncShelf();}
var FONTS=[15,17,19,21,23],LINES=[1.6,1.9,2.2];
function getRead(){try{var o=JSON.parse(localStorage.getItem('fy_read')||'{}');return {font:o.font||1,line:o.line||1,night:o.night||0};}catch(e){return {font:1,line:1,night:0};}}
function saveRead(o){try{localStorage.setItem('fy_read',JSON.stringify(o));}catch(e){}}
function applyRead(){var o=getRead(),b=document.getElementById('rbody');if(b){b.style.fontSize=FONTS[o.font]+'px';b.style.lineHeight=LINES[o.line];}if(localStorage.getItem('fy_turn')==='page')applyTurnMode();var pm=localStorage.getItem('fy_pagemode')||'normal';applyPageMode();var ps=localStorage.getItem('fy_powersave');if(ps==='1'){document.body.className='powersave';}var psb=document.getElementById('psbtn');if(psb)psb.textContent=ps==='1'?'关闭':'开启';var fs=document.getElementById('fs'+(o.font+1));if(fs)fs.className='sel';var ls=document.getElementById('ls'+(o.line+1));if(ls)ls.className='sel';var names=['normal','night','sepia','green'];for(var i=0;i<names.length;i++){var e=document.getElementById('pagemode-'+names[i]);if(e)e.className=(names[i]===pm?'sel':'');var e2=document.getElementById('pm-'+names[i]);if(e2)e2.className=(names[i]===pm?'sel':'');}}
function setFont(n){var o=getRead();o.font=n;saveRead(o);applyRead();}
function setLine(n){var o=getRead();o.line=n;saveRead(o);applyRead();}
function toggleNight(){var o=getRead();o.night=o.night?0:1;saveRead(o);applyRead();}
// ===== 背景主题浮层（夜间/白色/护眼/ sepia 四种）=====
function applyPageMode(){var pm=localStorage.getItem('fy_pagemode')||'normal';var bd=document.body;var cs=bd.className.split(' '),kept=[];for(var i=0;i<cs.length;i++){if(cs[i].indexOf('pm-')!==0&&cs[i]!=='')kept.push(cs[i]);}bd.className=kept.join(' ');if(pm!=='normal'){bd.className+=' pm-'+pm;}}
function togglePageMode(){var pm=localStorage.getItem('fy_pagemode')||'normal';var modes=['normal','night','sepia','green'];var i=modes.indexOf(pm);i=(i+1)%modes.length;pm=modes[i];localStorage.setItem('fy_pagemode',pm);applyPageMode();var box=document.getElementById('pagemodePop');if(box)box.style.display='none';}

// ===== 真实左右翻页模式（滚动 / 左右翻页，iOS6 WebKit 多列兼容）=====
var FY_TURN_W=0,FY_TURN_P=0,FY_TURN_MAX=0;
function setTurnMode(m){localStorage.setItem('fy_turn',m);applyTurnMode();}
function updateTurnInd(){var ind=document.getElementById('fyTurnInd');if(ind)ind.textContent='第 '+(FY_TURN_P+1)+' / '+(FY_TURN_MAX+1)+' 页 · 点左右侧翻页';}
function turnPage(d){
  var b=document.getElementById('rbody');if(!b||!FY_TURN_W)return;
  var n=FY_TURN_P+d;if(n<0)return;
  if(n>FY_TURN_MAX){if(d>0&&window.__fyNext&&!window.__fyNav){window.__fyNav=1;try{fyToast('已读完本章，正在进入下一章…');}catch(e){}setTimeout(function(){location.href=window.__fyNext;},800);}return;}
  FY_TURN_P=n;
  b.style.webkitTransform='translateX('+(-n*FY_TURN_W)+'px)';
  updateTurnInd();
}
function applyTurnMode(){
  var m=localStorage.getItem('fy_turn')||'scroll',b=document.getElementById('rbody');
  var s=document.getElementById('ft-scroll'),p=document.getElementById('ft-page');
  if(s)s.className=(m==='scroll'?'sel':'');
  if(p)p.className=(m==='page'?'sel':'');
  if(!b)return;
  var box=document.getElementById('fyTurnBox');
  if(m!=='page'){
    document.body.className=document.body.className.replace(/\s*turn-page/g,'');
    if(box&&box.parentNode){box.parentNode.insertBefore(b,box);box.parentNode.removeChild(box);}
    b.style.cssText='';var _o=getRead();b.style.fontSize=FONTS[_o.font]+'px';b.style.lineHeight=LINES[_o.line];FY_TURN_W=0;return;
  }
  if(document.body.className.indexOf('turn-page')<0)document.body.className+=' turn-page';
  if(!box){
    box=document.createElement('div');box.id='fyTurnBox';
    b.parentNode.insertBefore(box,b);box.appendChild(b);
    var ind=document.createElement('div');ind.id='fyTurnInd';box.appendChild(ind);
    box.onclick=function(e){
      var t=e.target;if(t&&(t.tagName==='A'||t.tagName==='INPUT'||(t.className&&t.className.indexOf('pc-bubble')>=0)))return;
      var r=box.getBoundingClientRect(),x=(e.clientX-r.left)/Math.max(1,r.width);
      turnPage(x<0.35?-1:1);
    };
  }
  var w=box.clientWidth||(window.innerWidth-28);
  FY_TURN_W=w;
  var h=Math.max(240,(window.innerHeight||480)-150);
  box.style.width=w+'px';box.style.height=h+'px';box.style.position='relative';box.style.overflow='hidden';
  b.style.width=w+'px';b.style.height=h+'px';b.style.overflow='hidden';
  b.style.webkitColumnWidth=w+'px';b.style.webkitColumnGap='0px';b.style.columnWidth=w+'px';b.style.columnGap='0px';
  FY_TURN_MAX=Math.max(0,Math.round((b.scrollWidth||w)/w)-1);
  FY_TURN_P=0;
  b.style.webkitTransform='translateX(0px)';
  updateTurnInd();
}
function setPageMode(pm){localStorage.setItem('fy_pagemode',pm);applyPageMode();
  var names=['normal','night','sepia','green'];for(var i=0;i<names.length;i++){var e=document.getElementById('pm-'+names[i]);if(e)e.className=(names[i]===pm?'sel':'');var e3=document.getElementById('pmm-'+names[i]);if(e3)e3.className=(names[i]===pm?'sel':'');}}
// ===== 离线缓存：带 LRU 大小限制（防止 localStorage 溢出占用过多内存）=====
var OFFLINE_MAX_BYTES = 3*1024*1024;   // localStorage 最多占用 3MB
var OFFLINE_MAX_PER_BOOK = 120;         // 每本书最多缓存 120 章
function _offlineSize(){try{return (localStorage.getItem('fy_offline')||'').length;}catch(e){return 0;}}
function _offlineLruTrim(){try{var k='fy_offline';var o=JSON.parse(localStorage.getItem(k)||'{}');var all=[];for(var b in o){var chs=o[b];for(var i in chs){all.push({bid:b,iid:i,at:chs[i].at||0});}}all.sort(function(a,c){return a.at-c.at;});var total=_offlineSize();while(total>OFFLINE_MAX_BYTES&&all.length){var e=all.shift();if(o[e.bid]){delete o[e.bid][e.iid];if(Object.keys(o[e.bid]).length===0)delete o[e.bid];total=_offlineSize();}}localStorage.setItem(k,JSON.stringify(o));return true;}catch(e){return false;}}
function cacheChapter(bid,iid,title,body){try{var k='fy_offline';var o=JSON.parse(localStorage.getItem(k)||'{}');o[bid]=o[bid]||{};var cs=Object.keys(o[bid]);if(cs.length>=OFFLINE_MAX_PER_BOOK&&!o[bid][iid]){fyToast('《'+bid+'》已缓存'+cs.length+'章，已达每本书上限，请删除旧章节后再缓存。');return false;}o[bid][iid]={t:title,b:body,at:Date.now()};_offlineLruTrim();localStorage.setItem(k,JSON.stringify(o));return true;}catch(e){return false;}}
function getCached(bid){try{return (JSON.parse(localStorage.getItem('fy_offline')||'{}')[bid])||{};}catch(e){return {};}}
function delCached(bid,iid){try{var k='fy_offline';var o=JSON.parse(localStorage.getItem(k)||'{}');if(o[bid]){delete o[bid][iid];if(Object.keys(o[bid]).length===0)delete o[bid];localStorage.setItem(k,JSON.stringify(o));}}catch(e){}}
function renderOffline(){var box=document.getElementById('offlinebox');if(!box)return;var books=JSON.parse(localStorage.getItem('fy_offline')||'{}');var keys=Object.keys(books);if(!keys.length){box.innerHTML='<div class="empty">还没有缓存章节<br>阅读时会自动预取后几章，也可点「缓存本章」离线阅读</div>';return;}var h='';for(var b=0;b<keys.length;b++){var bid=keys[b],chs=books[bid],cs=Object.keys(chs);h+='<div class="section-title">书 '+bid+' · '+cs.length+' 章已缓存</div><ul class="list">';for(var c=0;c<cs.length;c++){var ch=chs[cs[c]];h+='<li><a href="javascript:showCached(\''+bid+'\',\''+cs[c]+'\')"><div class="ttl">'+ch.t+'</div><div class="meta">点击离线阅读 · 第'+(c+1)+'章</div></a></li>';}h+='</ul>';}box.innerHTML=h;}
function showCached(bid,iid){var ch=getCached(bid)[iid];if(!ch)return;var box=document.getElementById('offlinebox');box.innerHTML='<div class="art"><h2>'+ch.t+'</h2><div class="body" id="rbody">'+ch.b+'</div></div><a class="nav" href="javascript:renderOffline()">← 返回缓存列表</a>';applyRead();}
// 整本书离线缓存：分批缓存，受 per-book 上限保护
function cacheBook(bid,total){var cap=Math.min(total,OFFLINE_MAX_PER_BOOK);if(!confirm('要把《'+bid+'》前 '+cap+' 章缓存到本地吗？（每本书最多缓存'+OFFLINE_MAX_PER_BOOK+'章，已有缓存会优先保留）断网也能阅读。'))return; var btn=event&&event.target?event.target:null; if(btn){btn.textContent='缓存中…';btn.style.opacity=.6;} (function next(i){ if(i>cap){ if(btn){btn.textContent='已缓存 '+cap+' 章';btn.style.background='#7a8fa8';} fyToast('前 '+cap+' 章缓存完成，断网也可在「离线缓存」里阅读。'); return; } var xhr=new XMLHttpRequest(); xhr.open('GET','/read/'+bid+'/'+i,true); xhr.onreadystatechange=function(){ if(xhr.readyState===4&&xhr.status===200){ var _h=xhr.responseText; var _b=(typeof fyExtractBody==='function')?fyExtractBody(_h):''; if(!_b){var m=_h.match(new RegExp('<div class="body" id="rbody">([\\s\\S]*)</div></div>'));_b=m?m[1]:'';} var _t=_h.match(/<h2[^>]*>([\s\S]*?)<\/h2>/); cacheChapter(bid,i,_t?_t[1]:('第'+i+'章'),_b); if(btn){btn.textContent='缓存中 ('+i+'/'+cap+')';} setTimeout(function(){next(i+1);},150);} else if(xhr.readyState===4){ setTimeout(function(){next(i+1);},300);} }; xhr.send(); })(1); }
// ===== 信息流无限滚动（ES5，兼容 iOS6）=====
var feedLoading=false, feedDone=false, feedCh='推荐', feedOff=0;
function esc(s){s=String(s==null?'':s);return s.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/\"/g,'&quot;');}
function feedCardHTML(b){
  var cov=b.cover||'';
  var c=b.color||'#FA6725', first=esc(String(b.name||'书').charAt(0));
  var covstyle = cov ? ('background-image:url('+esc(cov)+');background-size:cover;background-position:center') : ('background:'+esc(c));
  var score=b.score?('<span class="fscore">'+esc(b.score)+'分</span>'):'';
  var tags='';
  if(b.score)tags+='<span class="ftag score">★ '+esc(b.score)+'</span>';
  if(b.category)tags+='<span class="ftag">'+esc(b.category)+'</span>';
  if(b.chapters)tags+='<span class="ftag">'+esc(b.chapters)+'章</span>';
  var fin=parseInt(b.finish,10)||0;
  tags+=fin===1?'<span class="ftag" style="background:#EAF1F7;color:#5A7A9A">完结</span>':'<span class="ftag" style="background:#FFF1ED;color:#FA6725">连载</span>';
  if(b.shelf&&b.shelf!=='0')tags+='<span class="ftag">'+esc(b.shelf)+'人在读</span>';
  return '<a class="feed" href="/book/'+esc(b.id)+'"><div class="fcov" style="'+covstyle+'">'+(cov?'':first)+'</div>'+
   '<div class="fbody"><div class="frow1"><span class="fname">'+esc(b.name)+'</span>'+score+'</div>'+
   '<div class="fauthor">'+esc(b.author)+'</div><div class="fabs">'+esc(b.abstract)+'</div>'+
   '<div class="ftags">'+tags+'</div></div></a>';
}
function setMore(elId,html){var m=document.getElementById(elId);if(m)m.innerHTML=html;}
function loadFeed(){
  if(feedLoading||feedDone)return;
  var list=document.getElementById('feedList');if(!list)return;
  feedLoading=true;
  setMore('feedMore','<span class="spin"></span>加载中…');
  var xhr=new XMLHttpRequest();
  xhr.onreadystatechange=function(){
    if(xhr.readyState!==4)return;
    feedLoading=false;
    if(xhr.status!==200){setMore('feedMore','<a href="javascript:;" onclick="loadFeed()">加载失败，点此重试</a>');return;}
    try{
      var j=JSON.parse(xhr.responseText);
      var books=j.books||[];
      for(var i=0;i<books.length;i++)list.innerHTML+=feedCardHTML(books[i]);
      feedOff=j.next_offset;
      feedDone=!j.has_more||books.length===0;
      setMore('feedMore',feedDone?'— 已经到底啦 —':'<a href="javascript:;" onclick="loadFeed()">上拉加载更多</a>');
    }catch(e){setMore('feedMore','<a href="javascript:;" onclick="loadFeed()">加载失败，点此重试</a>');}
  };
  xhr.open('GET','/api/feed?channel='+encodeURIComponent(feedCh)+'&offset='+feedOff,true);
  xhr.send();
}
function switchChannel(ch,el){
  var wrap=document.getElementById('channels');
  if(wrap){var as=wrap.getElementsByTagName('a');for(var i=0;i<as.length;i++)as[i].className='';}
  if(el)el.className='on';
  feedCh=ch;feedOff=0;feedDone=false;feedLoading=false;
  var list=document.getElementById('feedList');if(list)list.innerHTML='';
  loadFeed();
}
function doFeedSearch(){
  var el=document.getElementById('fq');if(!el)return;
  var v=el.value.replace(/^\\s+|\\s+$/g,'');
  if(v)location.href='/search?q='+encodeURIComponent(v);
}
// 搜索页：点“加载更多”时追加到当前页，不跳转（iOS6 兼容纯 XHR）
var searchLoading=false;
function loadMoreSearch(q,offset,boxId){
  if(searchLoading)return;
  searchLoading=true;
  var box=document.getElementById(boxId||'searchList');if(!box){searchLoading=false;return;}
  setMore('searchMore','<span class="spin"></span>加载中…');
  var xhr=new XMLHttpRequest();
  xhr.open('GET','/search?q='+encodeURIComponent(q||'')+'&offset='+offset+'&more=1',true);
  xhr.onreadystatechange=function(){
    if(xhr.readyState!==4)return;
    searchLoading=false;
    if(xhr.status!==200){setMore('searchMore','<a href="javascript:;" onclick="loadMoreSearch(\''+q.replace(/'/g,"\\'")+'\','+offset+',\''+boxId+'\')">加载失败，点此重试</a>');return;}
    try{
      var html=xhr.responseText;
      // 只取 <ul class="list">...</ul> 里的 <li>…</li> 片段追加
      var m=html.match(/<ul[^>]*class="list"[^>]*>([\s\S]*?)<\/ul>/);
      if(m&&m[1]){box.innerHTML+=m[1];}
      var hasMore=html.indexOf('offset='+(offset+10))>=0;
      setMore('searchMore',hasMore?'<a href="javascript:;" onclick="loadMoreSearch(\''+q.replace(/'/g,"\\'")+'\','+(offset+10)+',\''+boxId+'\')">点击加载更多</a>':'— 已经到底啦 —');
    }catch(e){setMore('searchMore','<a href="javascript:;" onclick="loadMoreSearch(\''+q.replace(/'/g,"\\'")+'\','+offset+',\''+boxId+'\')">加载失败，点此重试</a>');}
  };
  xhr.send();
}
function feedScrollCheck(){
  if(feedLoading||feedDone)return;
  var m=document.getElementById('feedMore');if(!m)return;
  var top=document.documentElement.scrollTop||document.body.scrollTop;
  if(top+window.innerHeight>=m.offsetTop-200)loadFeed();
}
// header 搜索框自动填入 URL 的 q 参数（搜索页保留搜索词）
function fillHeaderSearch(){var inputs=document.querySelectorAll('.pc-hsearch input[type=text],form.search input[name=q]');
  if(!inputs||!inputs.length)return;var m=location.search.match(/[?&]q=([^&]*)/);if(!m)return;
  var q='';try{q=decodeURIComponent(m[1]);}catch(e){q=m[1];}
  for(var i=0;i<inputs.length;i++){if(!inputs[i].value)inputs[i].value=q;}}
// 右上角菜单：点击开合，点外部关闭
function toggleMobileMenu(e){if(e)e.stopPropagation();var p=document.getElementById('hdrMenuPop');if(p)p.className=p.className.indexOf('open')>=0?'hdr-menu-pop':'hdr-menu-pop open';}
function togglePcMore(e){if(e)e.stopPropagation();var d=document.getElementById('pcMoreDrop');if(d)d.className=d.className.indexOf('open')>=0?'pc-more-drop':'pc-more-drop open';}
document.onclick=function(){var m=document.getElementById('hdrMenuPop');if(m)m.className='hdr-menu-pop';
  var d=document.getElementById('pcMoreDrop');if(d)d.className='pc-more-drop';};
// 滑动时自动收起菜单（addEventListener 不影响各页面自己的 onscroll）
function closeMenuOnScroll(){var m=document.getElementById('hdrMenuPop');if(m&&m.className.indexOf('open')>=0)m.className='hdr-menu-pop';
  var d=document.getElementById('pcMoreDrop');if(d&&d.className.indexOf('open')>=0)d.className='pc-more-drop';}
if(window.addEventListener)window.addEventListener('scroll',closeMenuOnScroll,false);
function goBackOrHome(){if(history.length>1){history.back();}else{location.href='/';}}
window.onload=function(){
  applyRead();applyTurnMode();fillHeaderSearch();var b=document.body;
  // 应用翻页模式
  try{applyPageMode();}catch(e){}
  // 非首页显示顶栏返回按钮（唯一一个）
  if(location.pathname!=='/' && !b.getAttribute('data-tab')){
    var hb=document.getElementById('hdrBack');if(hb)hb.className='hdr-back show';
  }
  if(typeof loadShelf==='function' && document.getElementById('shelf'))loadShelf();
  if(b.getAttribute('data-tab')){var el=document.getElementById('tab-'+b.getAttribute('data-tab'));if(el)el.className='on';}
  if(b.getAttribute('data-offline'))renderOffline();
  var psb=document.getElementById('psbtn');if(psb){psb.textContent=localStorage.getItem('fy_powersave')==='1'?'开启':'关闭';psb.className=localStorage.getItem('fy_powersave')==='1'?'sel':'';}
  var list=document.getElementById('feedList');
  if(list){
    feedCh=list.getAttribute('data-ch')||'推荐';
    feedOff=parseInt(list.getAttribute('data-off')||'0',10)||0;
    var m=document.getElementById('feedMore');
    feedDone=m?(m.getAttribute('data-more')==='0'):false;
    window.onscroll=feedScrollCheck;
  }
  // 首次进入弹出版权公告（localStorage 记录，只显示一次）
  try{showNotice();}catch(e){}
};
// ===== 版权公告弹窗（弹一次，关闭后永久不再弹）=====
function closeNotice(){
  var t=document.getElementById('fyNoticeTip');
  if(t&&t.parentNode)t.parentNode.removeChild(t);
}
function showNotice(){
  if(document.querySelector(".pc-rail"))return;
  try{if(localStorage.getItem('fy_notice_shown_v2')==='1')return;}catch(e){}
  try{localStorage.setItem('fy_notice_shown_v2','1');}catch(e){}
  if(document.getElementById('fyNoticeTip'))return;
  var t=document.createElement('div');
  t.id='fyNoticeTip';
  t.style.cssText='position:fixed;left:12px;right:12px;bottom:64px;z-index:9999;padding:10px 12px;border-radius:10px;background:rgba(255,249,238,.97);border:1px solid #f0dcc0;color:#6b625a;font-size:12px;line-height:1.5;box-shadow:0 2px 10px rgba(0,0,0,.08);';
  t.innerHTML='<b>枫阅</b> · 老设备第三方小说客户端，默认直连官方接口，可在「我的」开启体验优化。 <a href="javascript:;" onclick="closeNotice()" style="color:#EF5038;margin-left:6px;">知道了</a>';
  document.body.appendChild(t);
  setTimeout(closeNotice,4000);
}
// ===== 段评 / 短评 / 图片查看（点击段落浮层）=====
var _pcBid='',_pcIid='',_pcPara=0;
function fyImgCount(n){return n>=10000?(n/10000).toFixed(1)+'万':String(n);}
function fyImgListHTML(imgs){
  var a=imgs||[],s='<div class="pc-imgs">';
  for(var i=0;i<a.length&&i<6;i++){var u=String(a[i]||'');if(!u)continue;
    if(u.indexOf('/')===0||u.indexOf('http')===0)
      s+='<img src="'+esc(u)+'" alt="配图" onclick="fyViewImg(this.src)"/>';}
  return s+'</div>';
}
function fyViewImg(src){var v=document.getElementById('fyImgView');
  if(!v){v=document.createElement('div');v.id='fyImgView';v.className='fy-imgview';
    v.onclick=function(){v.className='fy-imgview';};document.body.appendChild(v);}
  v.innerHTML='<img src="'+esc(src)+'" alt="图片"/>';v.className='fy-imgview open';}
function openParaC(bid,iid,para){
  _pcBid=bid;_pcIid=iid;_pcPara=para;
  var m=document.getElementById('pcMask'),p=document.getElementById('pcPanel');
  if(!m||!p)return;m.className='pc-mask open';p.className='pc-panel open';
  var h=document.getElementById('pcTitle');if(h)h.innerHTML='第 '+(para+1)+' 段 · 段评';
  var box=document.getElementById('pcList');if(box)box.innerHTML='<div class="pc-none">加载中…</div>';
  var x=new XMLHttpRequest();
  x.open('GET','/api/parac?bid='+encodeURIComponent(bid)+'&iid='+encodeURIComponent(iid)+'&para='+para,true);
  x.onreadystatechange=function(){if(x.readyState!==4||x.status!==200)return;
    try{var j=JSON.parse(x.responseText),cs=j.comments||[],s='';
      var n=Math.max(Number(j.count||0),cs.length);
      if(h)h.innerHTML='第 '+(para+1)+' 段 · '+(n?fyImgCount(n)+' 条段评':'段评');
      var bub=document.getElementById('pb'+para);
      if(bub){bub.className=n?'pc-bubble on':'pc-bubble';bub.textContent=n?('评 '+fyImgCount(n)):'+ 段评';}
      if(!cs.length)s='<div class="pc-none">'+(n?'官方段评需登录番茄账号查看，可先发表本地段评':'还没有段评，来说第一句吧')+'</div>';
      for(var i=0;i<cs.length;i++){
        s+='<div class="pc-item"><b>'+esc(cs[i].user)+'：</b>'+esc(cs[i].text||'');
        if(cs[i].images&&cs[i].images.length)s+=fyImgListHTML(cs[i].images);
        s+='</div>';}
      if(box)box.innerHTML=s;
    }catch(e){if(box)box.innerHTML='<div class="pc-none">加载失败</div>';}};
  x.send();
}
function closeParaC(){var m=document.getElementById('pcMask'),p=document.getElementById('pcPanel');
  if(m)m.className='pc-mask';if(p)p.className='pc-panel';}
function postParaImg(file){
  if(!file)return;var r=new FileReader();
  r.onload=function(){var x=new XMLHttpRequest();x.open('POST','/api/parac',true);
    x.setRequestHeader('Content-Type','application/x-www-form-urlencoded');
    x.onreadystatechange=function(){if(x.readyState===4)openParaC(_pcBid,_pcIid,_pcPara);};
    x.send('bid='+encodeURIComponent(_pcBid)+'&iid='+encodeURIComponent(_pcIid)+'&para='+_pcPara+'&images='+encodeURIComponent(String(r.result||'')));};
  r.readAsDataURL(file);
}
function loadShortReviews(bid,boxId){
  var box=document.getElementById(boxId||'srList');if(!box)return;
  box.innerHTML='<div class="pc-none">加载短评…</div>';
  var x=new XMLHttpRequest();x.open('GET','/api/shortreviews?bid='+encodeURIComponent(bid)+'&count=15',true);
  x.onreadystatechange=function(){if(x.readyState!==4||x.status!==200)return;
    try{var j=JSON.parse(x.responseText),a=j.reviews||[],s='';
      if(!a.length)s='<div class="pc-none">暂无短评</div>';
      for(var i=0;i<a.length;i++){var c=a[i];
        s+='<div class="sr-card"><div class="sr-hd">'+
           (c.avatar?'<span class="sr-av"><img src="'+esc(c.avatar)+'" onerror="this.parentNode.innerHTML=\'评\'"/></span>':'<span class="sr-av">评</span>')+
           '<span class="sr-name">'+esc(c.user)+'</span><span class="sr-meta">赞 '+Number(c.digg||0)+(c.replies?' · 回复 '+Number(c.replies):'')+'</span></div>'+
           '<div class="sr-txt">'+esc(c.text||'')+'</div>';
        if(c.images&&c.images.length)s+=fyImgListHTML(c.images);
        s+='</div>';}
      box.innerHTML=s;
    }catch(e){box.innerHTML='<div class="pc-none">短评加载失败</div>';}};
  x.send();
}
// 轻量富文本渲染：Markdown + LaTeX + 安全 HTML（ES5，兼容 iOS6 Safari）
function fyMath(tex){
  var greek={'alpha':'α','beta':'β','gamma':'γ','delta':'δ','epsilon':'ε','theta':'θ','lambda':'λ','mu':'μ','pi':'π','sigma':'σ','omega':'ω','Delta':'Δ','Sigma':'Σ','Omega':'Ω','infty':'∞','times':'×','cdot':'·','div':'÷','pm':'±','leq':'≤','geq':'≥','neq':'≠','approx':'≈','to':'→','Rightarrow':'⇒','forall':'∀','exists':'∃','in':'∈','sum':'∑','prod':'∏','int':'∫','sqrt':'√','partial':'∂','nabla':'∇','angle':'∠','perp':'⊥'};
  var s=String(tex||'').replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/\\(left|right|displaystyle|textstyle|big|Big|!)/g,'');
  s=s.replace(/\\frac\s*\{([^{}]*)\}\s*\{([^{}]*)\}/g,'<span class="math-frac">($1)/($2)</span>');
  s=s.replace(/\\sqrt\s*\{([^{}]*)\}/g,'√($1)');
  s=s.replace(/\\([a-zA-Z]+)/g,function(m,c){return greek[c]||c;});
  s=s.replace(/\^\{([^{}]*)\}/g,'<sup>$1</sup>').replace(/\^([a-zA-Z0-9])/g,'<sup>$1</sup>');
  s=s.replace(/_\{([^{}]*)\}/g,'<sub>$1</sub>').replace(/_([a-zA-Z0-9])/g,'<sub>$1</sub>');
  return '<span class="math">'+s+'</span>';
}
function fyRich(src){
  var s=String(src==null?'':src),maths=[];
  function keep(t,b){maths.push((b?'<div class="math-block">':'')+fyMath(t)+(b?'</div>':''));return '\u0001M'+(maths.length-1)+'\u0001';}
  s=s.replace(/\$\$([\s\S]+?)\$\$/g,function(m,t){return keep(t,true);});
  s=s.replace(/\$([^$\n]+?)\$/g,function(m,t){return keep(t,false);});
  s=s.replace(/<script[\s\S]*?<\/script>/gi,'').replace(/<iframe[\s\S]*?<\/iframe>/gi,'');
  s=s.replace(/\son[a-z]+\s*=\s*(['"])[^'"]*\1/gi,'').replace(/javascript:/gi,'');
  var fences=[];
  s=s.replace(/```([\s\S]*?)```/g,function(m,c){fences.push('<pre class="md-code">'+c.replace(/</g,'&lt;').replace(/>/g,'&gt;')+'</pre>');return '\u0001C'+(fences.length-1)+'\u0001';});
  var lines=s.split('\n'),out=[],inList=false;
  for(var i=0;i<lines.length;i++){
    var L=lines[i];
    if(/^\s*[-*]\s+/.test(L)){if(!inList){out.push('<ul class="md-ul">');inList=true;}out.push('<li>'+L.replace(/^\s*[-*]\s+/,'')+'</li>');continue;}
    if(inList){out.push('</ul>');inList=false;}
    if(/^#{1,6}\s+/.test(L)){var lv=L.match(/^#+/)[0].length;out.push('<h'+lv+' class="md-h">'+L.replace(/^#{1,6}\s+/,'')+'</h'+lv+'>');continue;}
    out.push(L);
  }
  if(inList)out.push('</ul>');
  s=out.join('\n');
  s=s.replace(/\*\*([^*]+)\*\*/g,'<strong>$1</strong>').replace(/\*([^*]+)\*/g,'<em>$1</em>');
  s=s.replace(/`([^`]+)`/g,'<code>$1</code>');
  s=s.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g,'<a href="$2" target="_blank">$1</a>');
  s=s.replace(/\u0001C(\d+)\u0001/g,function(m,k){return fences[Number(k)]||'';});
  s=s.replace(/\u0001M(\d+)\u0001/g,function(m,k){return maths[Number(k)]||'';});
  return s;
}
function fyScrollBottom(){try{window.scrollTo(0,Math.max(document.body.scrollHeight,document.documentElement.scrollHeight));}catch(e){}}
function fyToast(msg){var t=document.getElementById('fyToast');if(!t){t=document.createElement('div');t.id='fyToast';t.style.cssText='position:fixed;left:50%;bottom:88px;z-index:99999;max-width:80%;padding:9px 14px;border-radius:10px;background:rgba(28,28,30,.88);color:#fff;font-size:13px;line-height:1.4;text-align:center;-webkit-transform:translateX(-50%);transform:translateX(-50%);pointer-events:none;';document.body.appendChild(t);}t.innerHTML='';t.appendChild(document.createTextNode(msg));t.style.display='block';if(t._tm)clearTimeout(t._tm);t._tm=setTimeout(function(){t.style.display='none';},2200);}
function sendParaC(){var i=document.getElementById('pcInput');
  if(!i||!i.value){var f=document.getElementById('pcFile');if(f)f.click();return;}
  var txt=i.value;i.value='';
  var x=new XMLHttpRequest();x.open('POST','/api/parac',true);
  x.setRequestHeader('Content-Type','application/x-www-form-urlencoded');
  x.onreadystatechange=function(){if(x.readyState===4){openParaC(_pcBid,_pcIid,_pcPara);}};
  x.send('bid='+encodeURIComponent(_pcBid)+'&iid='+encodeURIComponent(_pcIid)+'&para='+_pcPara+'&text='+encodeURIComponent(txt));}
'''

# ===== PC 独立 CSS（宽屏专用，桌面布局）=====
PC_CSS = '''
*{box-sizing:border-box;}
a{color:inherit;text-decoration:none;}
body{background:#FAF9F6;font-family:-webkit-system-font,"Helvetica Neue",Helvetica,Arial,sans-serif;color:#292724;font-size:15px;line-height:1.5;}
.wrap{max-width:1200px;margin:0 auto;padding:0;}
header{position:sticky;top:0;z-index:20;background:#FFFFFF;border-bottom:1px solid #E5E2DC;
 display:flex;align-items:center;gap:14px;padding:10px 24px;flex-wrap:wrap;color:#292724;}
header a{color:#292724;text-decoration:none;}
.hdr-back{display:none;position:relative;z-index:30;cursor:pointer;flex:0 0 auto;color:#8A7E72;font-size:13px;padding:8px 10px 8px 8px;
 margin-right:6px;white-space:nowrap;border-radius:14px;background:rgba(244,243,239,.55);
 border:1px solid rgba(244,243,239,.5);}
.hdr-back.show{display:block;}
.hdr-back:hover{background:rgba(244,243,239,.85);color:#262522;border-color:rgba(237,233,226,.9);}
.hdr-back i{display:inline-block;width:9px;height:9px;border-left:2px solid #8A7E72;
 border-bottom:2px solid #8A7E72;-webkit-transform:rotate(45deg);transform:rotate(45deg);
 margin-right:6px;vertical-align:middle;}
.logo{display:flex;align-items:center;gap:10px;color:#262522;flex:0 0 auto;}
.logo-mark{width:38px;height:38px;border-radius:11px;background:#FA6725;color:#fff;display:flex;align-items:center;justify-content:center;font-size:22px;font-weight:800;flex:0 0 38px;}
.logo-name{font-size:19px;font-weight:bold;letter-spacing:2px;white-space:nowrap;}
.logo-sub{display:none;}
header .sub{font-size:11px;text-align:center;color:#8A7E72;}
.pc-nav{display:flex;flex-wrap:wrap;gap:4px;order:3;flex:1 0 100%;min-width:0;}
.pc-nav::-webkit-scrollbar{display:none;}
.pc-nav a{padding:7px 16px;color:#5A544D;text-decoration:none;font-size:14px;white-space:nowrap;
 flex:0 0 auto;border-radius:16px;background:transparent;border:1px solid transparent;}
.pc-nav a:hover{background:#FAF9F6;color:#FA6725;}
.pc-nav a.on{background:#FA6725;color:#fff;font-weight:bold;border-color:#FA6725;}
.pc-hsearch{display:flex;flex:0 1 320px;margin-left:auto;}
.pc-hsearch input[type=text]{flex:1;min-width:0;padding:8px 12px;border:0;border-radius:20px 0 0 20px;font-size:14px;outline:none;-webkit-appearance:none;background:#fff;}
.pc-hsearch input[type=submit]{width:auto;padding:8px 14px;border:0;border-radius:0 20px 20px 0;background:#FA6725;color:#fff;font-size:14px;font-weight:bold;cursor:pointer;-webkit-appearance:none;}
.pc-more{position:relative;flex:0 0 auto;color:#5A544D;cursor:pointer;padding:8px 12px;border-radius:16px;font-size:14px;white-space:nowrap;border:1px solid #E5E2DC;background:#FAF9F6;}
.pc-more:hover{background:rgba(255,255,255,.16);}
.pc-more-drop{display:none;position:absolute;top:100%;right:0;background:#FFFFFF;border:1px solid #EDE9E2;
 border-radius:12px;min-width:180px;box-shadow:0 4px 12px rgba(90,58,38,.10);z-index:30;}
.pc-more-drop.open{display:block;}
.pc-more-drop a{display:block;padding:9px 14px;color:#5A4E44;text-decoration:none;font-size:14px;
 border-bottom:1px solid #F3EFE9;}
.pc-more-drop a:last-child{border-bottom:none;}
.pc-more-drop a:hover{background:#F6F3EE;color:#FA6725;}

/* 聚合搜索与书旗（PC 与手机端一致风格） */
.agg-wrap{max-width:820px;margin:0 auto;}
.agg-tabs{display:flex;gap:8px;overflow-x:auto;padding:12px 2px 6px;}
.agg-tab{flex:0 0 auto;padding:7px 16px;border-radius:18px;font-size:14px;background:#fff;color:#75706A;text-decoration:none;border:1px solid #E8E4DE;cursor:pointer;}
.agg-tab:hover{border-color:#EF5038;color:#EF5038;}
.agg-tab.sel{background:#EF5038;color:#fff;border-color:#EF5038;}
.agg-tag{display:inline-block;margin-left:6px;padding:1px 6px;border-radius:4px;font-size:10px;background:#FFECE8;color:#EF5038;vertical-align:middle;}
.sq-cover{width:96px;height:132px;border-radius:8px;background-size:cover;background-position:center;flex:0 0 auto;}
.sq-meta{font-size:13px;color:#75706A;margin:8px 0;}
.sq-chapters{display:grid;grid-template-columns:repeat(auto-fill,minmax(120px,1fr));gap:8px;padding:8px 0;}
.sq-chapters a{display:block;padding:9px 8px;background:#fff;border:1px solid #E8E4DE;border-radius:8px;font-size:13px;color:#2B2A27;text-decoration:none;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;}
.sq-chapters a:hover{border-color:#EF5038;color:#EF5038;}
.sq-chapters a.vip{color:#EF5038;}
.sq-reader{max-width:820px;margin:0 auto;padding:20px 26px;font-size:18px;line-height:2;color:#2B2A27;background:#F4F3EF;white-space:pre-wrap;border-radius:12px;}
.sq-reader-nav{max-width:820px;margin:0 auto;display:flex;justify-content:space-between;padding:14px 2px;}
.sq-reader-nav a{background:#EF5038;color:#fff;padding:9px 18px;border-radius:10px;text-decoration:none;font-size:14px;}
.loadmore a{display:inline-block;background:#EF5038;color:#fff;text-decoration:none;padding:10px 26px;border-radius:20px;font-size:14px;font-weight:bold;}
.loadmore a:hover{opacity:.92;}
form.search{max-width:560px;margin:16px auto 8px;display:flex;}
form.search input[type=text]{flex:1;padding:12px 16px;border:1px solid #EDE9E2;border-radius:20px 0 0 20px;font-size:16px;outline:none;-webkit-appearance:none;background:#fff;}
form.search input[type=submit]{width:110px;padding:12px 0;border:0;border-radius:0 20px 20px 0;background:#FA6725;color:#fff;font-size:16px;font-weight:bold;cursor:pointer;-webkit-appearance:none;}
.tabbar{display:none;}
.pc-backbar{display:none;margin:14px 0 0;}
.pc-backbar.show{display:block;}
.loadmore a.nav,.loadmore a.pc-btn{display:inline-block;background:#FA6725;color:#fff;text-decoration:none;
 padding:10px 26px;border-radius:20px;font-size:14px;font-weight:bold;}
.loadmore a.nav:hover{opacity:.9;}
.pc-form{max-width:420px;margin:24px auto;background:#FFFFFF;border:1px solid #E5E2DC;border-radius:14px;padding:24px;}
.pc-form .field{display:block;width:100%;box-sizing:border-box;padding:12px 14px;margin:0 0 12px;border:1px solid #E5E2DC;border-radius:10px;background:#FAF9F6;color:#292724;font-size:15px;outline:none;-webkit-appearance:none;}
.pc-form .field:focus{border-color:#FA6725;background:#FFFFFF;}
.pc-form input[type=submit]{display:block;width:100%;padding:13px;border:0;border-radius:10px;background:#FA6725;color:#fff;font-size:16px;font-weight:bold;cursor:pointer;-webkit-appearance:none;}
.pc-backbar a{display:inline-block;color:#8A6A52;font-size:13px;text-decoration:none;padding:6px 12px;background:#fff;border:1px solid #EDE9E2;border-radius:16px;}
.pc-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(200px,1fr));gap:16px;margin-top:26px;}
.pc-card{background:#FFFFFF;border:1px solid #EDE9E2;border-radius:12px;padding:14px;text-decoration:none;color:#262522;box-shadow:0 1px 4px rgba(120,90,60,.05);transition:all .2s;overflow:hidden;}
.pc-card:hover{transform:translateY(-3px);box-shadow:0 4px 12px rgba(90,58,38,.10);border-color:#FA6725;}
.pc-card:active{transform:translateY(-1px);opacity:.95;}
.pc-card .pc-cover{width:100%;height:150px;border-radius:8px;display:flex;align-items:center;justify-content:center;
 color:#fff;font-size:44px;font-weight:800;text-shadow:0 2px 6px rgba(0,0,0,.25);margin-bottom:12px;background-size:cover;background-position:center;}
.pc-card .t{font-size:15px;font-weight:bold;color:#262522;margin-bottom:6px;word-break:break-all;
 white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}
.pc-card .m{font-size:12px;color:#8A7E72;}
ul.list{list-style:none;margin:0;padding:0;}
ul.list li{list-style:none;margin:0 0 10px 0;}
ul.list li a{display:block;background:#FFFFFF;border:1px solid #EDE9E2;border-radius:10px;
 padding:14px 16px;color:#262522;text-decoration:none;}
ul.list li a:active{background:#FAF8F4;border-color:#FA6725;}
ul.list li a .ttl{font-size:15px;font-weight:600;line-height:1.4;}
ul.list li a .meta{font-size:12px;color:#A08E80;margin-top:4px;}
.art{background:#FFFFFF;border:1px solid #E7E2D8;border-radius:12px;padding:28px 38px;max-width:820px;line-height:2;}
.art h2{font-size:24px;color:#262522;margin:0 0 16px;line-height:1.4;}
.art .body{font-size:18px;line-height:2.1;color:#3a2d24;}
.art .body p{text-indent:2em;margin:0 0 1em;}
.nav{padding:14px 20px;font-size:16px;display:inline-block;min-width:140px;text-align:center;background:#FA6725;color:#fff;border-radius:10px;}
.pc-btn{display:inline-block;background:#FA6725;color:#fff;text-decoration:none;padding:10px 20px;border-radius:10px;margin:8px 8px 0 0;font-size:15px;font-weight:500;cursor:pointer;}
.pc-btn.red{background:#FA6725;}
.pc-btn.gray{background:#FA6725;}
.pc-btn:hover{opacity:.92;}
.pc-btn:active{opacity:.85;}
.section-title{font-size:13px;color:#8a7668;margin:26px 0 12px;font-weight:bold;letter-spacing:1px;}
.empty{text-align:center;color:#A08E80;padding:60px 0;font-size:14px;}
/* 短剧（PC · 抖音式全屏，居中竖屏） */
.dy-wrap{position:fixed;left:0;top:0;right:0;bottom:0;background:#000;z-index:100;overflow:hidden;}
.dy-top{position:absolute;left:0;top:0;right:0;z-index:10;display:flex;align-items:center;justify-content:space-between;padding:14px 28px;color:#fff;font-size:15px;}
.dy-top a{color:#fff;text-decoration:none;}
.dy-tabs{display:flex;align-items:center;font-size:17px;font-weight:bold;}
.dy-tabs .on{color:#fff;border-bottom:2px solid #fff;padding-bottom:2px;margin-right:28px;}
.dy-tabs a{opacity:.7;}
.dy-stage{position:absolute;left:0;top:0;right:0;bottom:0;background:#000;display:flex;align-items:center;justify-content:center;}
.dy-video{position:relative;left:auto;top:auto;width:auto;height:100%;max-width:100%;object-fit:contain;background:#000;}
.dy-mask{position:absolute;left:0;top:0;right:0;bottom:0;
 background:linear-gradient(to bottom,rgba(0,0,0,.3),rgba(0,0,0,0) 50%,rgba(0,0,0,.7));pointer-events:none;}
.dy-info{position:absolute;left:calc(50% - 26vh);bottom:60px;width:46vh;max-width:520px;color:#fff;z-index:3;}
.dy-title{font-size:20px;font-weight:bold;}
.dy-desc{font-size:13px;line-height:1.6;margin-top:8px;opacity:.9;max-height:60px;overflow:hidden;}
.dy-meta{font-size:13px;opacity:.8;margin-top:8px;}
.dy-ep{display:inline-block;margin-top:10px;padding:6px 16px;border:1px solid rgba(255,255,255,.7);border-radius:18px;color:#fff;text-decoration:none;font-size:13px;}
.dy-actions{position:absolute;right:28px;bottom:70px;z-index:4;}
.dy-act{display:block;width:56px;margin-bottom:18px;padding:0;border:0;background:none;color:#fff;text-align:center;font-size:13px;cursor:pointer;}
.dy-act .ico{display:flex;align-items:center;justify-content:center;width:38px;height:38px;margin:0 auto;border:1px solid rgba(255,255,255,.75);border-radius:50%;font-size:16px;font-weight:bold;background:rgba(0,0,0,.22);}
.dy-act small{display:block;font-size:11px;margin-top:2px;}
.dy-act.on .ico{color:#FA6725;}
.dy-bar{position:absolute;left:0;right:0;bottom:0;height:6px;background:rgba(255,255,255,.25);z-index:5;}
.dy-bar i{display:block;height:100%;width:0;background:#FA6725;}
.dy-player-ctrl{position:absolute;left:10px;right:10px;bottom:16px;display:-webkit-box;-webkit-box-pack:justify;z-index:6;}
.dy-pc{background:rgba(0,0,0,.42);color:#fff;border:1px solid rgba(255,255,255,.28);border-radius:14px;
 font-size:12px;padding:5px 10px;-webkit-appearance:none;white-space:nowrap;}
.dy-pc:active{background:#FA6725;}
.dy-hint{position:absolute;left:0;right:0;bottom:8px;text-align:center;color:rgba(255,255,255,.6);font-size:12px;z-index:4;}
.dy-tip{position:absolute;right:10px;top:10px;max-width:50%;text-align:right;color:rgba(255,255,255,.9);font-size:11px;background:rgba(0,0,0,.48);padding:4px 8px;border-radius:10px;z-index:6;line-height:1.35;}
.dy-sheet{position:fixed;left:50%;margin-left:-320px;bottom:0;width:640px;max-height:65%;background:#fff;z-index:130;border-radius:14px 14px 0 0;display:none;color:#262522;}
.dy-sheet.show{display:block;}
.dy-sheet-hd{padding:16px;font-size:16px;font-weight:bold;border-bottom:1px solid #EDE9E2;}
.dy-sheet-bd{padding:12px;max-height:46vh;overflow:auto;display:grid;grid-template-columns:repeat(8,1fr);gap:8px;}
.dy-sheet-bd a{padding:8px 0;text-align:center;font-size:13px;background:#F4F1EE;color:#5A524B;border-radius:6px;text-decoration:none;}
.dy-sheet-ft{padding:14px;text-align:center;color:#8A6A52;border-top:1px solid #EDE9E2;font-size:14px;cursor:pointer;}
.drama-grid{display:grid;grid-template-columns:repeat(5,1fr);gap:18px;}
.drama-card{display:block;text-decoration:none;color:#262522;}
.drama-cov{position:relative;width:100%;height:220px;border-radius:10px;background:#FA6725;}
.drama-play{position:absolute;left:50%;top:50%;margin:-22px 0 0 -22px;width:44px;height:44px;border-radius:50%;
 background:rgba(0,0,0,.5);color:#fff;font-size:18px;line-height:44px;text-align:center;}
.drama-title{font-size:14px;font-weight:bold;margin-top:8px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;}
.drama-meta{font-size:12px;color:#A09589;margin-top:4px;}
.ep-grid{display:grid;grid-template-columns:repeat(10,1fr);gap:8px;}
.ep-btn{padding:8px 0;text-align:center;font-size:13px;background:#F4F1EE;color:#5A524B;border-radius:6px;text-decoration:none;}
.ep-btn.sel{background:#FA6725;color:#fff;}
.drama-intro{font-size:14px;color:#6B625A;line-height:1.7;margin:14px 0;}
.appitem a{padding:20px 8px;}
.ico{font-size:34px;}
.lbl{font-size:14px;}
.readset{margin:24px 0;padding:20px;background:#FFFFFF;border:1px solid #E7E2D8;border-radius:12px;}
.readset .row{margin-bottom:10px;}
.readset .btns a{padding:6px 16px;font-size:14px;border:1px solid #d8cabc;border-radius:16px;text-decoration:none;color:#8A6A52;display:inline-block;margin:0 4px;}
.readset .btns a:hover{opacity:.85;}
.appgrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:14px;margin-top:20px;}
.appitem{padding:10px;}
.install{margin:26px 0;}
ul.list{-webkit-column-count:2;-moz-column-count:2;column-count:2;-webkit-column-gap:16px;column-gap:16px;}
ul.list li{-webkit-column-break-inside:avoid;page-break-inside:avoid;break-inside:avoid;}
@media (max-width:860px){
 .wrap{max-width:720px;margin:0 auto;padding:22px 20px 88px;}
 .tabbar{display:block;}
 header h1{font-size:19px;}
 header .sub{font-size:11px;}
 form.search{max-width:none;}
 form.search input[type=text]{width:64%;border-radius:20px 0 0 20px;}
 form.search input[type=submit]{width:32%;border-radius:0 20px 20px 0;}
 .art{padding:15px;max-width:100%;}
 .art .body{font-size:17px;line-height:1.9;}
 .nav{padding:12px;width:100%;margin-top:12px;}
 .pc-grid{grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:12px;margin-top:16px;}
 .pc-card{padding:14px;}
 .install{margin:12px 0;}
}
/* fqapp desktop_app_frame.dart：左侧 88pt NavigationRail + 顶部 48pt 工具条 + 右侧内容区 */
.pc-rail{position:fixed;left:0;top:0;bottom:0;width:88px;background:#FFFFFF;border-right:1px solid #E5E2DC;
 display:flex;flex-direction:column;align-items:center;z-index:60;}
.pc-rail .rail-logo{width:44px;height:44px;border-radius:9px;background:#FA6725;color:#fff;font-size:24px;font-weight:800;
 display:flex;align-items:center;justify-content:center;margin:16px 0 10px;text-decoration:none;box-shadow:0 2px 6px rgba(250,103,37,.22);}
.pc-rail .rail-item{width:88px;height:68px;display:flex;flex-direction:column;align-items:center;justify-content:center;
 gap:4px;color:#8A7E72;font-size:11px;text-decoration:none;border-left:3px solid transparent;}
.pc-rail .rail-item:hover{color:#FA6725;background:#FAF8F4;}
.pc-rail .rail-item.on{color:#FA6725;background:rgba(250,103,37,.08);border-left-color:#FA6725;font-weight:bold;}
.pc-rail .rail-ico{font-size:20px;line-height:1;}
.pc-rail .rail-foot{margin-top:auto;width:88px;padding-bottom:14px;border-top:1px solid #F0ECE6;}
.pc-shell{margin-left:88px;min-height:100vh;}
.pc-topbar{position:sticky;top:0;z-index:40;height:48px;background:#FFFFFF;border-bottom:1px solid #E5E2DC;
 display:flex;align-items:center;gap:12px;padding:0 24px;}
.pc-topbar .pc-title{font-size:17px;font-weight:700;color:#262522;white-space:nowrap;}
.pc-topbar .pc-hsearch{margin-left:auto;flex:0 1 320px;}
.pc-topbar .pc-more{margin-left:4px;}
.pc-shell .wrap{max-width:1120px;margin:0 auto;padding:22px 28px 64px;}
.pc-rail .pc-more-drop{left:0;right:auto;top:auto;bottom:100%;}
.pm-grid{padding:8px 12px 12px;}
.pm-grid a{display:inline-block;width:23%;text-align:center;font-size:12px;color:#8A7E72;text-decoration:none;vertical-align:top;}
.pm-grid .pm-sw{display:block;width:44px;height:44px;border-radius:50%;border:2px solid #EDE9E2;margin:0 auto 5px;}
.pm-grid a.sel{color:#FA6725;font-weight:bold;}
.pm-grid a.sel .pm-sw{border-color:#FA6725;}
.pc-settings{display:flex;background:#FFFFFF;border:1px solid #E5E2DC;border-radius:14px;overflow:hidden;}
.pc-set-menu{width:248px;flex:0 0 248px;border-right:1px solid #E5E2DC;padding:12px;background:#FAF9F6;}
.pc-set-item{display:block;padding:12px 14px;border-radius:10px;margin-bottom:6px;color:#5A544D;text-decoration:none;}
.pc-set-item:hover{background:#F0EDE7;}
.pc-set-item b{display:block;font-size:14px;color:#262522;}
.pc-set-item span{display:block;font-size:12px;color:#9A8E82;margin-top:2px;}
.pc-set-body{flex:1;min-width:0;padding:0 20px 16px;}
.pc-set-body .set-group{border:0;border-bottom:1px solid #F0ECE6;padding:14px 0;}
.pc-set-body .set-group:last-of-type{border-bottom:0;}
body.night{background:#1c1a18!important;color:#d9cfc4!important;}
body.night header{background:linear-gradient(90deg,#3E322A,#2E2822)!important;}
body.night .pc-card,body.night .art,body.night .readset{background:#2b2723!important;border-color:#3d362e!important;color:#d9cfc4!important;}
body.night .pc-card .t,body.night .art h2,body.night .art .body{color:#d9cfc4!important;}
body.night .pc-card .m,body.night .section-title{color:#a08e80!important;}
body.night .pc-nav a{color:rgba(255,255,255,.85)!important;}
body.night .pc-nav a.on{background:#FA6725!important;}
body.night form.search input[type=text]{background:#2b2723!important;border-color:#3d362e!important;color:#fff!important;}
body.night .pc-hsearch input[type=text]{background:#2b2723!important;color:#fff!important;}
body.night .pc-btn{background:#FA6725!important;}
body.night .pc-btn.gray{background:#443a34!important;color:#d9cfc4!important;}
body.night .pc-form{max-width:420px;margin:24px auto;background:#FFFFFF;border:1px solid #E5E2DC;border-radius:14px;padding:24px;}
.pc-form .field{display:block;width:100%;box-sizing:border-box;padding:12px 14px;margin:0 0 12px;border:1px solid #E5E2DC;border-radius:10px;background:#FAF9F6;color:#292724;font-size:15px;outline:none;-webkit-appearance:none;}
.pc-form .field:focus{border-color:#FA6725;background:#FFFFFF;}
.pc-form input[type=submit]{display:block;width:100%;padding:13px;border:0;border-radius:10px;background:#FA6725;color:#fff;font-size:16px;font-weight:bold;cursor:pointer;-webkit-appearance:none;}
.pc-backbar a{background:#2b2723!important;border-color:#3d362e!important;color:#d9cfc4!important;}
body.night .pc-more-drop{background:#2b2723!important;border-color:#3d362e!important;}
body.night .pc-more-drop a{color:#d9cfc4!important;background:#2b2723!important;}
body.night .pc-more-drop a:hover{background:#3d362e!important;color:#FA6725!important;}
body.night .empty{color:#8a7e72!important;}
body.powersave{background:#000000!important;color:#fff!important;}
body.powersave header{background:#111!important;}
body.powersave .pc-card,body.powersave .art,body.powersave .readset{background:#111111!important;border-color:#333!important;color:#fff!important;}
body.powersave .pc-card .t,body.powersave .art h2,body.powersave .art .body{color:#fff!important;}
body.powersave .pc-card .m,body.powersave .section-title{color:#888!important;}
body.powersave .pc-nav a{color:#888!important;}
body.powersave .pc-nav a.on{background:#fff!important;color:#000!important;}
body.powersave form.search input[type=text]{background:#111!important;border-color:#333!important;color:#fff!important;}
body.powersave .pc-hsearch input[type=text]{background:#111!important;color:#fff!important;}
body.powersave .pc-btn{background:#333!important;color:#fff!important;}
body.powersave .pc-btn.gray{background:#444!important;color:#aaa!important;}
body.powersave .pc-form{max-width:420px;margin:24px auto;background:#FFFFFF;border:1px solid #E5E2DC;border-radius:14px;padding:24px;}
.pc-form .field{display:block;width:100%;box-sizing:border-box;padding:12px 14px;margin:0 0 12px;border:1px solid #E5E2DC;border-radius:10px;background:#FAF9F6;color:#292724;font-size:15px;outline:none;-webkit-appearance:none;}
.pc-form .field:focus{border-color:#FA6725;background:#FFFFFF;}
.pc-form input[type=submit]{display:block;width:100%;padding:13px;border:0;border-radius:10px;background:#FA6725;color:#fff;font-size:16px;font-weight:bold;cursor:pointer;-webkit-appearance:none;}
.pc-backbar a{background:#111!important;border-color:#333!important;color:#aaa!important;}
body.powersave .pc-more-drop{background:#111!important;border-color:#333!important;}
body.powersave .pc-more-drop a{color:#ccc!important;background:#111!important;}
body.powersave .pc-more-drop a:hover{background:#222!important;color:#fff!important;}
body.powersave .empty{color:#888!important;}
/* 短评/段评图片与看图 */
.pc-imgs{display:flex;flex-wrap:wrap;margin:4px -3px;}
.pc-imgs img{width:31%;margin:1%;max-width:31%;height:auto;border-radius:6px;cursor:pointer;}
.pc-item img,.sr-card img{display:block;max-width:100%;height:auto;border-radius:6px;margin:6px 0;cursor:pointer;}
.sr-wrap{padding:8px 0 18px;max-width:900px;}
.sr-card{padding:12px 0;border-bottom:1px solid #F0EDE7;font-size:14px;color:#5A4E44;line-height:1.55;}
.sr-hd{display:flex;-webkit-box-align:center;align-items:center;margin-bottom:5px;}
.sr-av{width:28px;height:28px;border-radius:50%;background:#F6E7DC;color:#FA6725;
 font-size:13px;font-weight:bold;line-height:28px;text-align:center;margin-right:8px;flex:0 0 28px;overflow:hidden;}
.sr-av img{width:28px;height:28px;margin:0;border-radius:50%;object-fit:cover;}
.sr-name{font-weight:bold;color:#262522;}
.sr-meta{margin-left:auto;color:#A09589;font-size:12px;}
.sr-txt{white-space:pre-wrap;}
.pc-up{display:inline-block;margin:8px 6px 0 0;padding:5px 10px;font-size:12px;color:#FA6725;
 border:1px solid #F4CBB8;border-radius:8px;background:#FFF8F3;cursor:pointer;}
.fy-imgview{display:none;position:fixed;left:0;top:0;right:0;bottom:0;z-index:99999;
 background:rgba(0,0,0,.92);text-align:center;}
.fy-imgview.open{display:block;}
.fy-imgview img{max-width:100%;max-height:92%;margin-top:4%;}
'''


def page(title, body, tab='', user='', pc=False, show_userbar=False, immersive=False):
    if pc:
        return pc_page(title, body, tab, user)
    userbar = ''
    if show_userbar:
        if user:
            userbar = (f'<div class="userbar">{html.escape(user)}'
                       f'<a href="/logout">退出</a></div>')
        else:
            userbar = ('<div class="userbar">游客模式 · '
                       f'<a href="/login">登录</a><a href="/register">注册</a></div>')
    # 账号信息只在「我的」页显示，菜单里不再重复显示用户名
    menu_acct = ''
    menu = ('<div class="hdr-menu">'
            '<a href="javascript:void(0)" onclick="toggleMobileMenu(event);return false;" class="hdr-menu-btn">' + ico('menu', 16) + ' 菜单</a>'
            '<div class="hdr-menu-pop" id="hdrMenuPop">'
            '<a href="/">书城</a>'
            '<a href="/drama">短剧</a>'
            '<a href="/rank">排行榜</a>'
            '<a href="/shelf">书架</a>'
            '<a href="/settings">阅读设置</a>'
            '<a href="/messages">消息中心</a>'
            '<a href="/fxweb">枫信网页版</a>'
            '<a href="/feedback">意见反馈</a>'
            '<a href="/install">安装枫阅 IPA</a>'
            '<a href="/qq">QQ 客户端</a>'
            '<a href="/installremote">远程安装</a>'
            '<a href="/browsers">iOS6 浏览器</a>'
            '<a href="/dl/FinkReader-1.0.4-x64.Setup.exe">桌面端下载</a>'
            + menu_acct +
            '</div></div>')
    sync_input = f'<input type="hidden" id="__fy_user" value="{html.escape(user)}">' if user else ''
    sync_script = '<script>fetchShelf();</script>' if user else ''
    return f'''<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
<meta name="apple-mobile-web-app-capable" content="yes">
<link rel="icon" href="/favicon.ico" type="image/x-icon">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
<link rel="apple-touch-icon-precomposed" href="/apple-touch-icon.png">
<title>{html.escape(title)}</title><style>{CSS}</style><script>{JS}</script></head>
<body data-tab="{tab}" class="{'immersive' if immersive else ''}"><header>
<a href="javascript:goBackOrHome()" class="hdr-back" id="hdrBack"><i></i>返回</a>
<a href="/" class="logo"><div class="logo-mark"><i class="lmi"></i></div><div class="logo-name">枫阅</div></a>
<div class="hdr-spacer"></div>{menu}
</header>
<div class="wrap">{userbar}{sync_input}{body}</div>
{sync_script}
<div class="bkmenu-mask" id="bkMask" onclick="closeBookMenu()"></div>
<div class="bkmenu" id="bkMenu"><h3 id="bkMenuTitle">书籍操作</h3><div id="bkMenuBody"></div></div>
<script>
var BK_BID="",BK_NAME="";
function openBookMenu(e,bid,name){{
 if(e){{e.stopPropagation();e.preventDefault();}}
 BK_BID=bid;BK_NAME=name;
 document.getElementById("bkMenuTitle").textContent=name;
 document.getElementById("bkMenuBody").innerHTML=
  '<a href="javascript:;" onclick="bookMenuLv2(&quot;add&quot;)">加入书架</a>'+
  '<a href="javascript:;" onclick="bookMenuLv2(&quot;listen&quot;)">听书</a>'+
  '<a href="javascript:;" onclick="bookMenuLv2(&quot;share&quot;)">分享</a>'+
  '<a href="/book/'+bid+'">查看详情</a>';
 document.getElementById("bkMask").style.display="block";
 document.getElementById("bkMenu").style.display="block";
}}
function bookMenuLv2(act){{
 var box=document.getElementById("bkMenuBody");
 if(act==="add"){{
  document.getElementById("bkMenuTitle").textContent="加入书架 · 选分组";
  box.innerHTML='<a href="javascript:;" onclick="bookMenuLv3(&quot;grp&quot;,&quot;默认&quot;)">默认</a>'+
   '<a href="javascript:;" onclick="bookMenuLv3(&quot;grp&quot;,&quot;正在读&quot;)">正在读</a>'+
   '<a href="javascript:;" onclick="bookMenuLv3(&quot;grp&quot;,&quot;想读&quot;)">想读</a>'+
   '<a href="javascript:;" onclick="bookMenuLv3(&quot;grp&quot;,&quot;已读完&quot;)">已读完</a>';
 }}else if(act==="share"){{
  document.getElementById("bkMenuTitle").textContent="分享 · 选方式";
  box.innerHTML='<a href="javascript:;" onclick="bookMenuLv3(&quot;copy&quot;,&quot;&quot;)">复制链接</a>'+
   '<a href="sms:?body='+encodeURIComponent(location.origin+"/book/"+BK_BID)+'">短信分享</a>';
 }}else if(act==="listen"){{
  location.href="/book/"+BK_BID;
 }}else{{closeBookMenu();}}
}}
function bookMenuLv3(act,v){{
 if(act==="grp"){{
  try{{var g=JSON.parse(localStorage.getItem("fy_grp")||"{{}}");g[BK_BID]=v;localStorage.setItem("fy_grp",JSON.stringify(g));}}catch(e){{}}
  try{{var s=JSON.parse(localStorage.getItem("fy_shelf")||"[]");if(!s.some(function(x){{return x.id===BK_BID;}})){{s.unshift({{id:BK_BID,name:BK_NAME,group:v}});localStorage.setItem("fy_shelf",JSON.stringify(s));}}}}catch(e){{}}
  fyToast("已加入书架（"+v+"）");
 }}else if(act==="copy"){{
  var u=location.origin+"/book/"+BK_BID;
  try{{prompt("复制链接",u);}}catch(e){{fyToast(u);}}
 }}
 closeBookMenu();
}}
function closeBookMenu(){{
 document.getElementById("bkMask").style.display="none";
 document.getElementById("bkMenu").style.display="none";
}}
</script>
<div class="tabbar">
<a id="tab-store" href="/">书城</a>
<a id="tab-drama" href="/drama">短剧</a>
<a id="tab-shelf" href="/shelf">书架</a>
<a id="tab-app" href="/app">我的</a>
</div></body></html>'''


def pc_page(title, body, tab, user):
    # 对齐 fqapp desktop_app_frame.dart：左侧 NavigationRail（4 主项 + 底部设置）+ 顶部 48 工具条
    rail_nav = [('/', '书城', 'search', '⌂'), ('/drama', '短剧', 'drama', '▣'),
                ('/shelf', '书架', 'shelf', '▤'), ('/app', '我的', 'app', '◉')]
    more_nav = [('/comic', '漫画'), ('/game', '元气地牢'), ('/rank', '排行'), ('/history', '历史'),
                ('/settings', '设置'), ('/feedback', '反馈'),
                ('/fxweb', '枫信网页版'), ('/fengxin', '枫信说明'),
                ('/qq', 'QQ OneBot 安装'), ('/install', '安装 IPA'), ('/install-special', '安装洋柿子小说'),
                ('/installremote', '远程安装 IPA'), ('/browsers', 'iOS6 浏览器'),
                ('/dl/FinkReader-1.0.4-x64.Setup.exe', '桌面端下载')]
    def pclink(href):
        return href + ('&' if '?' in href else '?') + 'pc=1'
    rail_links = ''
    for href, name, key, ico in rail_nav:
        cls = ' class="rail-item on"' if key and tab == key else ' class="rail-item"'
        rail_links += f'<a href="{pclink(href)}"{cls}><span class="rail-ico">{ico}</span><span>{name}</span></a>'
    more_links = ''.join(f'<a href="{pclink(href)}">{name}</a>' for href, name in more_nav)
    if user:
        more_links += f'<a href="{pclink("/logout")}">{html.escape(user)} · 退出</a>'
    else:
        more_links += f'<a href="{pclink("/login")}">登录</a><a href="{pclink("/register")}">注册</a>'
    account = (f'<a href="{pclink("/app")}" class="pc-title">{html.escape(user)}</a>'
               if user else f'<a href="{pclink("/login")}" class="pc-title">登录 / 注册</a>')
    back_html = '<a href="javascript:history.back()" class="pc-title" title="返回">← 返回</a>' if tab != 'search' else ''
    nav_html = (
        f'<aside class="pc-rail">'
        f'<a href="{pclink("/")}" class="rail-logo">枫</a>'
        f'{rail_links}'
        f'<div class="rail-foot"><div class="pc-more" id="pcMore" onclick="togglePcMore(event)">更多 ▾'
        f'<div class="pc-more-drop" id="pcMoreDrop">{more_links}</div></div></div>'
        f'</aside><div class="pc-shell">'
        f'<div class="pc-topbar">'
        f'{back_html}'
        f'<span class="pc-title">{html.escape(title)}</span>'
        f'<form class="pc-hsearch" action="/search" method="get">'
        f'<input type="hidden" name="pc" value="1">'
        f'<input type="text" name="q" placeholder="搜索书名 / 作者">'
        f'<input type="submit" value="搜索"></form>'
        f'{account}</div>')
    sync_input = f'<input type="hidden" id="__fy_user" value="{html.escape(user)}">' if user else ''
    sync_script = '<script>fetchShelf();</script>' if user else ''
    return f'''<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<link rel="icon" href="/favicon.ico" type="image/x-icon">
<link rel="apple-touch-icon" href="/apple-touch-icon.png">
<link rel="apple-touch-icon-precomposed" href="/apple-touch-icon.png">
<title>{html.escape(title)} - 枫阅</title>
<style>{PC_CSS}</style><script>{JS}</script></head>
<body data-tab="{tab}">{nav_html}
<div class="wrap">{sync_input}{body}</div>{sync_script}</div></body></html>'''


EPUB_IMG_DIR = os.path.join(AUDIO_DIR, 'epub_images')


def _to_compatible_jpeg(data, max_side=1600):
    """把 WebP / 带透明通道 PNG / GIF 等老设备不能解码的图统一转成不透明 JPEG。
    返回 (bytes, 'jpg') 或 ('png' 原样)；空白/全透明占位图返回 (None, None)。"""
    if not data or len(data) <= 100:
        return None, None
    try:
        from PIL import Image
        im = Image.open(io.BytesIO(data))
        im.load()
        w, h = im.size
        if w < 24 or h < 24:
            return None, None
        if im.mode in ('RGBA', 'LA') or (im.mode == 'P' and 'transparency' in im.info):
            rgba = im.convert('RGBA')
            alpha = rgba.getchannel('A')
            if alpha.getextrema()[1] < 32:  # 全透明占位图，避免导出空白透明图
                return None, None
            bg = Image.new('RGB', rgba.size, (255, 255, 255))
            bg.paste(rgba, mask=alpha)
            im = bg
        elif im.mode != 'RGB':
            im = im.convert('RGB')
        if max(w, h) > max_side:
            im.thumbnail((max_side, max_side), Image.LANCZOS)
        out = io.BytesIO()
        im.save(out, 'JPEG', quality=84, optimize=True)
        blob = out.getvalue()
        return (blob, 'jpg') if len(blob) > 100 else (None, None)
    except Exception:
        if data[:2] == b'\xff\xd8':
            return data, 'jpg'
        if data[:8] == b'\x89PNG\r\n\x1a\n':
            return data, 'png'
        return None, None


def _epub_compat_image(fp, max_side=1600):
    """确保缓存的插图能被旧版 iOS 图书 App / EPUB 阅读器解码；
    旧缓存 WebP/透明 PNG 就地转成 .jpg，超大图按 max_side 缩小避免旧设备空白页，失败返回 None。"""
    if not fp or not os.path.isfile(fp):
        return None
    if fp.lower().endswith('.jpg') and fp.split('.')[-1] == 'jpg':
        try:
            with open(fp, 'rb') as f:
                head = f.read(4)
            if head[:2] == b'\xff\xd8' and os.path.getsize(fp) > 100:
                if max_side >= 1600:
                    return fp
                try:
                    from PIL import Image
                    with Image.open(fp) as _im:
                        w, h = _im.size
                    if max(w, h) <= max_side:
                        return fp
                    with open(fp, 'rb') as f:
                        raw = f.read(4 * 1024 * 1024)
                    blob, _ext = _to_compatible_jpeg(raw, max_side=max_side)
                    if blob:
                        tmp = fp + '.tmp%d' % os.getpid()
                        with open(tmp, 'wb') as f:
                            f.write(blob)
                        os.replace(tmp, fp)
                except Exception:
                    pass
                return fp
        except OSError:
            return None
    try:
        with open(fp, 'rb') as f:
            raw = f.read(4 * 1024 * 1024)
        blob, ext = _to_compatible_jpeg(raw, max_side=max_side)
        if not blob:
            return None
        dst = os.path.splitext(fp)[0] + '.' + ext
        if os.path.abspath(dst) == os.path.abspath(fp):
            return fp
        tmp = dst + '.tmp%d' % os.getpid()
        with open(tmp, 'wb') as f:
            f.write(blob)
        os.replace(tmp, dst)
        return dst
    except Exception:
        return None


def _epub_img_display_size(fp, max_w=360, max_h=540):
    """按图片实际像素给出默认显示尺寸（写进 XHTML img 的 width/height）。
    旧版 iOS 图书 App / WebKit 没有显式尺寸时会把 max-width:100%;height:auto 的图算成 0 高，
    表现就是「图片空白、点不到」，因此必须给出固定宽高属性。"""
    try:
        from PIL import Image
        with Image.open(fp) as im:
            w, h = im.size
        w, h = int(w), int(h)
        if w <= 0 or h <= 0:
            return 0, 0
        scale = min(1.0, max_w / float(w), max_h / float(h))
        return max(1, int(round(w * scale))), max(1, int(round(h * scale)))
    except Exception:
        return 0, 0


def _fetch_epub_image(url, max_side=960):
    """下载并缓存正文插图，统一转 JPEG（解决导出 EPUB 插图空白/透明），返回本地文件路径。"""
    if not url or not (url.startswith('http://') or url.startswith('https://')):
        return None
    os.makedirs(EPUB_IMG_DIR, exist_ok=True)
    key = hashlib.md5(url.encode('utf-8')).hexdigest()
    cached = _epub_compat_image(os.path.join(EPUB_IMG_DIR, key + '.jpg'), max_side=max_side)
    if cached:
        return cached
    # 兼容旧版缓存（签名图已过期，直接把本地 WebP/PNG 转 JPEG，无需重新下载）
    for ext in ('webp', 'png', 'gif'):
        legacy = os.path.join(EPUB_IMG_DIR, key + '.' + ext)
        if os.path.isfile(legacy) and os.path.getsize(legacy) > 100:
            return _epub_compat_image(legacy, max_side=max_side)
    try:
        req = urllib.request.Request(url, headers={'User-Agent': 'Mozilla/5.0'})
        with urllib.request.urlopen(req, timeout=12) as r:
            data = r.read(4 * 1024 * 1024)
        blob, ext = _to_compatible_jpeg(data, max_side=max_side)
        if not blob:
            return None
        dst = os.path.join(EPUB_IMG_DIR, key + '.' + ext)
        tmp = dst + '.tmp%d' % os.getpid()
        with open(tmp, 'wb') as f:
            f.write(blob)
        os.replace(tmp, dst)
        return dst
    except Exception:
        return None


def make_epub(title, chapters, path, cover_path=None):
    """EPUB 2.0 标准：mimetype + container.xml + content.opf + toc.ncx + 各章 XHTML。
    兼容旧版 iOS 图书 App 及各类阅读器，避免 EPUB 3 nav.xhtml 导致目录/章节不显示。
    cover_path: 本地封面图片路径（jpg/png），会作为封面页 + meta cover 嵌入。
    正文中的 [[IMG:url]] 标记会下载并内嵌到 OEBPS/images/，保证离线也能看到插图。"""
    esc = html.escape
    n = max(1, len(chapters))
    uid = 'fengyue-' + str(abs(hash(title)))
    container = ('<?xml version="1.0"?>'
                 '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
                 '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>'
                 '</container>')
    css = ('body{font-family:"Noto Serif CJK SC","Songti SC",serif;line-height:1.9;'
           'margin:1.2em 1em;}h2{font-size:1.3em;margin:0 0 1em;}p{margin:0 0 0.8em;text-indent:2em;}'
           '.illus{text-align:center;margin:0.8em 0;text-indent:0;}'
           '.illus img{display:block;margin:0 auto;border:0;max-width:100%;}'
           '.navlink{display:block;margin:1.5em 0 0.3em;color:#FA6725;text-decoration:none;}'
           'ol li{margin:0.4em 0;}a{color:#FA6725;text-decoration:none;}'
           '.cover{text-align:center;margin:0;padding:0;}'
           '.cover img{border:0;max-width:100%;}')
    # 并发下载正文插图（去重，缓存复用，失败不阻断导出）
    img_urls = sorted({m.group(1) for _, body in chapters
                       for m in (IMG_MARKER_RE.match(l.strip()) for l in (body or '').splitlines()) if m})
    img_map = {}
    img_dims = {}
    if img_urls:
        with ThreadPoolExecutor(max_workers=8) as ex:
            for u, fp in zip(img_urls, ex.map(lambda u: _fetch_epub_image(u, max_side=960), img_urls)):
                fp = _epub_compat_image(fp, max_side=960)
                if fp:
                    img_map[u] = fp
                    img_dims[u] = _epub_img_display_size(fp, max_w=360, max_h=540)
    # 封面：有图片则嵌入为独立 cover.xhtml + meta:cover（EPUB2 标准）
    has_cover = bool(cover_path and os.path.isfile(cover_path) and os.path.getsize(cover_path) > 0)
    cover_ext = 'jpg'
    cover_attrs = ''
    if has_cover:
        cover_path = _epub_compat_image(cover_path, max_side=960) or cover_path
        ext = os.path.splitext(cover_path)[1].lower()
        cover_ext = 'png' if ext == '.png' else 'jpg'
        cw, ch = _epub_img_display_size(cover_path, max_w=360, max_h=480)
        if cw and ch:
            cover_attrs = f' width="{cw}" height="{ch}"'
    manifest_items = ['<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>',
                      '<item id="css" href="style.css" media-type="text/css"/>']
    spine_items = []
    if has_cover:
        manifest_items.append(
            f'<item id="cover-image" href="cover.{cover_ext}" media-type="image/{ "png" if cover_ext=="png" else "jpeg" }"/>')
        manifest_items.append('<item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>')
        spine_items.append('<itemref idref="cover"/>')
    img_item_names = {}
    for idx, (u, fp) in enumerate(sorted(img_map.items())):
        ext = os.path.splitext(fp)[1].lstrip('.').lower()
        mime = {'png': 'png', 'gif': 'gif', 'webp': 'webp'}.get(ext, 'jpeg')
        name = f'img{idx + 1}.{ext}'
        img_item_names[u] = name
        manifest_items.append(f'<item id="epubimg{idx + 1}" href="images/{name}" media-type="image/{mime}"/>')
    for i in range(n):
        cid = f'c{i + 1}'
        manifest_items.append(f'<item id="{cid}" href="{cid}.xhtml" media-type="application/xhtml+xml"/>')
        spine_items.append(f'<itemref idref="{cid}"/>')
    manifest = ''.join(manifest_items)
    spine = ''.join(spine_items)
    cover_meta = '<meta name="cover" content="cover-image"/>' if has_cover else ''
    opf = ('<?xml version="1.0"?>'
           '<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="uid">'
           '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
           f'<dc:title>{esc(title)}</dc:title>'
           f'<dc:creator>枫阅</dc:creator>'
           f'<dc:identifier id="uid">{uid}</dc:identifier>'
           '<dc:language>zh-CN</dc:language>'
           f'{cover_meta}'
           '</metadata>'
           f'<manifest>{manifest}</manifest>'
           f'<spine toc="ncx">{spine}</spine>'
           '</package>')
    # EPUB 2.0 toc.ncx（标准目录，阅读器必读）
    nav_points = ''.join(
        f'<navPoint id="np{i + 1}" playOrder="{i + 1}">'
        f'<navLabel><text>{esc(ct)}</text></navLabel>'
        f'<content src="{cid}.xhtml"/>'
        f'</navPoint>'
        for i, (ct, _) in enumerate(chapters) for cid in [f'c{i + 1}']
    )
    ncx = ('<?xml version="1.0"?>'
           '<!DOCTYPE ncx PUBLIC "-//NISO//DTD ncx 2005-1//EN"'
           '"http://www.daisy.org/z3986/2005/ncx-2005-1.dtd">'
           '<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
           '<head><meta name="dtb:uid" content="{uid}"/><meta name="dtb:depth" content="1"/></head>'
           '<docTitle><text>{title}</text></docTitle>'
           '<navMap>{nav_points}</navMap>'
           '</ncx>').format(uid=uid, title=esc(title), nav_points=nav_points)
    with zipfile.ZipFile(path, 'w', zipfile.ZIP_DEFLATED) as z:
        z.writestr('mimetype', 'application/epub+zip', compress_type=zipfile.ZIP_STORED)
        z.writestr('META-INF/container.xml', container)
        z.writestr('OEBPS/content.opf', opf)
        z.writestr('OEBPS/toc.ncx', ncx)
        z.writestr('OEBPS/style.css', css)
        if has_cover:
            # 封面页：图片铺满，兼容旧版 iOS 图书 App
            cover_xhtml = ('<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head>'
                           f'<title>{esc(title)}</title><link rel="stylesheet" type="text/css" href="style.css"/>'
                           '</head><body class="cover">'
                           f'<img src="cover.{cover_ext}"{cover_attrs} alt="{esc(title)}"/>'
                           '</body></html>')
            z.writestr('OEBPS/cover.xhtml', cover_xhtml)
            z.write(cover_path, f'OEBPS/cover.{cover_ext}')
        for i, (ct, body) in enumerate(chapters):
            cid = f'c{i + 1}'
            parts = []
            for l in (body or '').splitlines():
                l = l.strip()
                if not l:
                    continue
                m = IMG_MARKER_RE.match(l)
                if m and m.group(1) in img_item_names:
                    w, h = img_dims.get(m.group(1), (0, 0))
                    size_attr = f' width="{w}" height="{h}"' if w and h else ''
                    parts.append(f'<div class="illus"><img src="images/{img_item_names[m.group(1)]}"{size_attr} alt="插图"/></div>')
                elif m:
                    parts.append(f'<p>{esc("[图片：" + m.group(1) + "]", quote=True)}</p>')
                else:
                    parts.append(f'<p>{esc(l)}</p>')
            paras = ''.join(parts)
            links = '<a class="navlink" href="toc.ncx">← 返回目录</a>'
            if i > 0:
                links += f'<a class="navlink" href="c{i}.xhtml">← 上一章</a>'
            if i < n - 1:
                links += f'<a class="navlink" href="c{i + 2}.xhtml">下一章 →</a>'
            page_html = ('<?xml version="1.0"?><html xmlns="http://www.w3.org/1999/xhtml"><head>'
                         f'<title>{esc(ct)}</title><link rel="stylesheet" type="text/css" href="style.css"/>'
                         f'</head><body><h2>{esc(ct)}</h2>{paras}{links}</body></html>')
            z.writestr(f'OEBPS/{cid}.xhtml', page_html)
        for u, fp in img_map.items():
            z.write(fp, 'OEBPS/images/' + img_item_names[u])


def _fetch_cover(info, bid):
    """下载书籍封面到本地缓存，返回图片路径；失败返回 None。"""
    cover_url = (info.get('thumb_url') or info.get('expand_thumb_url')
                 or info.get('detail_page_thumb_url') or '')
    if not cover_url:
        return None
    # 用 bid 做缓存文件名（统一转兼容 JPEG，避免 WebP 伪装 .jpg 导致封面空白）
    cached = os.path.join(AUDIO_DIR, f'cover_{bid}.jpg')
    compat = _epub_compat_image(cached)
    if compat:
        return compat
    try:
        req = urllib.request.Request(cover_url, headers={'User-Agent': 'Mozilla/5.0'})
        with urllib.request.urlopen(req, timeout=20) as r:
            data = r.read(4 * 1024 * 1024)
        blob, ext = _to_compatible_jpeg(data)
        if blob:
            dst = os.path.join(AUDIO_DIR, f'cover_{bid}.{ext}')
            tmp = dst + '.tmp%d' % os.getpid()
            with open(tmp, 'wb') as f:
                f.write(blob)
            os.replace(tmp, dst)
            return dst
    except Exception:
        pass
    return None


EXPORT_CACHE_DIR = os.path.join(AUDIO_DIR, 'export_chapters')


def _export_chapter(bid, cid, dir_title='', dir_md5=''):
    """单章拉取并按内容 md5 落盘缓存：/chapters/full → novel/toutiao 回退，保留插图标记。"""
    os.makedirs(EXPORT_CACHE_DIR, exist_ok=True)
    key = hashlib.md5((str(bid) + '|' + str(cid) + '|' + str(dir_md5 or '')).encode('utf-8')).hexdigest()[:24]
    cache = os.path.join(EXPORT_CACHE_DIR, key + '.json')
    if os.path.isfile(cache):
        try:
            with open(cache, encoding='utf-8') as f:
                d = json.load(f)
            if d.get('content'):
                return d.get('title') or dir_title or '正文', d['content']
        except Exception:
            pass
    ct, cv = '', ''
    try:
        one = api('/api/v1/chapters/full', _timeout=4, book_id=bid, item_ids=cid) or {}
        c = (one.get('item_infos') or {}).get(str(cid)) or {}
        ct, cv = c.get('title') or '', c.get('content') or ''
    except Exception:
        pass
    if not cv:
        cv, ft = fy_chapter_fallback(cid)
        ct = ct or ft
    elif '<' in cv and '>' in cv:
        cv = fy_html_to_text(cv)
    ct = ct or dir_title or '正文'
    cv = (cv or '').replace('\r', '').strip()
    try:
        tmp = cache + '.tmp%d' % os.getpid()
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump({'title': ct, 'content': cv}, f, ensure_ascii=False)
        os.replace(tmp, cache)
    except Exception:
        pass
    return ct, cv


def build_download(bid):
    """并发导出：批量接口可用时按批并发，失效（500）时单章 16 线程并发 + 磁盘缓存，
    把原先串行逐章 0.2~0.4s/章 提速到数十章/秒。"""
    with JLOCK:
        job = JOBS.get(str(bid))
    if not job:
        return
    try:
        info = api(f'/api/v1/books/{bid}') or {}
        title = info.get('title') or info.get('book_name') or str(bid)
        d = api(f'/api/v1/books/{bid}/directory') or {}
        items = _extract_items(d)
        ids = [str(x.get('item_id')) for x in items if x.get('item_id')]
        meta = {str(x.get('item_id')): (x.get('title') or '', x.get('content_md5') or '')
                for x in items if x.get('item_id')}
        total = len(ids)
        with JLOCK:
            job.update(title=title, total=total, status='running', done=0)
        # 探测批量接口：可用则批量并发，否则直接走并发单章（避免在 500 上反复浪费时间）
        probe = api('/api/v1/chapters/full', _timeout=4, book_id=bid, item_ids=','.join(ids[:40])) if ids else {}
        batch_ok = bool((probe or {}).get('item_infos'))
        chapters = [None] * total
        done = [0]
        def _mark(*_a):
            with JLOCK:
                job['done'] = min(total, done[0])
        if batch_ok:
            def _fetch_batch(start):
                batch = ids[start:start + 40]
                try:
                    full = api('/api/v1/chapters/full', _timeout=8, book_id=bid,
                               item_ids=','.join(batch)) or {}
                    infos = full.get('item_infos') or {}
                except Exception:
                    infos = {}
                out = []
                for cid in batch:
                    c = infos.get(cid) or {}
                    cv = c.get('content') or ''
                    ct = c.get('title') or meta.get(cid, ('正文', ''))[0]
                    if not cv:
                        dt, dm = meta.get(cid, ('', ''))
                        ct, cv = _export_chapter(bid, cid, dt, dm)
                    elif '<' in cv and '>' in cv:
                        cv = fy_html_to_text(cv)
                    out.append((ct or '正文', cv.replace('\r', '')))
                return start, out
            starts = list(range(0, total, 40))
            with ThreadPoolExecutor(max_workers=6) as ex:
                for start, out in ex.map(_fetch_batch, starts):
                    for j, ch in enumerate(out):
                        if start + j < total:
                            chapters[start + j] = ch
                    done[0] += len(out)
                    _mark()
        else:
            def _fetch_one(pair):
                i, cid = pair
                dt, dm = meta.get(cid, ('', ''))
                ct, cv = _export_chapter(bid, cid, dt, dm)
                return i, (ct or '正文', cv.replace('\r', ''))
            with ThreadPoolExecutor(max_workers=16) as ex:
                for i, ch in ex.map(_fetch_one, enumerate(ids)):
                    chapters[i] = ch
                    done[0] += 1
                    if done[0] % 8 == 0 or done[0] == total:
                        _mark()
        chapters = [c for c in chapters if c is not None]
        fname = f'{safe_name(title)}_{bid}.txt'
        ename = f'{safe_name(title)}_{bid}.epub'
        fpath = os.path.join(DL_DIR, fname)
        epath = os.path.join(DL_DIR, ename)
        tag = '%d_%d' % (os.getpid(), threading.get_ident())
        ftmp = fpath + '.tmp' + tag
        etmp = epath + '.tmp' + tag
        with open(ftmp, 'w', encoding='utf-8') as f:
            f.write(f'{title}\n（枫阅导出）\n' + ''.join(
                f'\n\n{ct}\n\n'
                + ''.join(('[图片：' + IMG_MARKER_RE.match(l.strip()).group(1) + ']\n'
                           if IMG_MARKER_RE.match(l.strip()) else l.strip() + '\n')
                          for l in (bd or '').splitlines() if l.strip())
                + '\n' for ct, bd in chapters))
        cover_file = _fetch_cover(info, bid)
        make_epub(title, chapters, etmp, cover_path=cover_file)
        # 原子覆盖：不调用 os.remove，避免覆盖导出受删除守卫/文件占用影响
        try:
            os.replace(ftmp, fpath)
            os.replace(etmp, epath)
        except FileNotFoundError:
            # 极端情况下临时文件被外部清理：直接重写出最终文件，保证导出成功
            with open(fpath, 'w', encoding='utf-8') as f:
                f.write(f'{title}\n（枫阅导出）\n' + ''.join(
                    f'\n\n{ct}\n\n'
                    + ''.join(('[图片：' + IMG_MARKER_RE.match(l.strip()).group(1) + ']\n'
                               if IMG_MARKER_RE.match(l.strip()) else l.strip() + '\n')
                              for l in (bd or '').splitlines() if l.strip())
                    + '\n' for ct, bd in chapters))
            make_epub(title, chapters, epath, cover_path=cover_file)
        with JLOCK:
            job.update(status='done', file=fname, epub=ename, chapters=len(chapters),
                       size=os.path.getsize(fpath))
    except Exception as e:
        with JLOCK:
            job.update(status='error', error=str(e)[:200])


def _clear_export_files(bid):
    """重置导出任务状态，不在此处同步删除磁盘文件。

    历史实现会在 /download/ 请求线程里逐个 os.remove 旧 epub/txt，一旦删除被
    安全删除守卫拦下（SystemExit / fail-closed）或文件正被导出线程占用，请求
    线程会在发出 HTTP 头之前终止，Safari 因此报「using HTTP/0.9」白屏。
    现在改为由 build_download 写临时文件后 os.replace 原子覆盖，无需删除；
    旧文件由 cleanup 守护进程异步清理。
    """
    with JLOCK:
        JOBS[str(bid)] = {'status': 'queued', 'done': 0, 'total': 0, 'title': '准备中'}


def download_page(bid, user='', pc=False):
    """每次进入下载页都强制重新导出，保证拿到分章正确的最新 EPUB。
    进度轮询走 /api/dlstatus?bid=（只查状态，绝不触发重建）。"""
    # 同一本书已有导出在跑时不重复起线程，避免并发写同一目标文件
    with JLOCK:
        _cur = JOBS.get(str(bid)) or {}
        _active = _cur.get('status') in ('queued', 'running')
    if not _active:
        _clear_export_files(bid)
        threading.Thread(target=build_download, args=(bid,), daemon=True).start()
    with JLOCK:
        status = dict(JOBS[str(bid)])
    pct = int(status['done'] * 100 / status['total']) if status['total'] else 0
    # 关键：完成后就地渲染下载按钮，绝不 location.reload()（reload 会再次触发导出→死循环）
    body = (f'<div class="art"><h2 id="dltitle">{html.escape(status.get("title", "准备中"))}</h2>'
            f'<div class="meta" id="dlprog">正在导出 {status["done"]}/{status["total"]} 章 · {pct}%</div>'
            f'<div class="tip">极速并发导出 · 含正文插图 · 重新导出会直接覆盖同名旧文件（分章完整）</div>'
            f'<div id="dlresult"></div></div>'
            f'<a class="nav" href="/book/{bid}">返回目录</a>'
            f'<a class="nav" id="dlrebuild" href="/download/{bid}" style="display:none;background:#FA6725">重新导出（覆盖旧文件）</a>'
            f'<script>(function(){{var n=0;var t=setInterval(function(){{'
            f'n++;if(n>300){{clearInterval(t);return;}}'
            f'var x=new XMLHttpRequest();'
            f'x.onreadystatechange=function(){{'
            f'if(x.readyState!==4)return;'
            f'if(x.status!==200)return;'
            f'try{{var j=JSON.parse(x.responseText);'
            f'if(j.status==="done"&&j.epub){{'
            f'clearInterval(t);'
            f'var r=document.getElementById("dlresult");'
            f'if(r){{var ea=encodeURIComponent(j.epub||""),ta=encodeURIComponent(j.file||""),ts=new Date().getTime();'
            f'r.innerHTML=\'<a class="nav" href="/dl/\'+ea+\'?t=\'+ts+\'" style="background:#FA6725">下载 EPUB（图书 App 打开）</a>\''
            f'+\'<a class="nav" href="/dl/\'+ta+\'?t=\'+ts+\'">下载 TXT</a>\''
            f'+\'<div class="meta">\'+(j.chapters||0)+\' 章 · 导出完成</div>\';}}'
            f'var p=document.getElementById("dlprog");if(p)p.style.display="none";'
            f'var rb=document.getElementById("dlrebuild");if(rb)rb.style.display="block";'
            f'return;}}'
            f'if(j.status==="error"){{clearInterval(t);var e=document.getElementById("dlprog");if(e)e.textContent="导出失败："+(j.error||"");return;}}'
            f'var pct=j.total?Math.floor(j.done*100/j.total):0;'
            f'var e=document.getElementById("dlprog");if(e)e.textContent="正在导出 "+j.done+"/"+j.total+" 章 · "+pct+"%";'
            f'}}catch(err){{}}'
            f'}};'
            f'x.open("GET","/api/dlstatus?bid={bid}&t="+new Date().getTime(),true);x.send();'
            f'}},1500);}})();</script>')
    # 若导出已瞬间完成，直接渲染下载按钮
    if status['status'] == 'done' and status.get('file'):
        q = urllib.parse.quote(status['file'])
        eq = urllib.parse.quote(status.get('epub', ''))
        nch = status.get('chapters', '')
        chinfo = f' · {nch} 章' if nch else ''
        ts = int(time.time())
        body = (f'<div class="art"><h2>{html.escape(status["title"])}{chinfo}</h2>'
                f'<div class="tip">极速并发导出 · 含正文插图 · 重新导出直接覆盖旧文件</div></div>'
                f'<a class="nav" href="/dl/{eq}?t={ts}" style="background:#FA6725">下载 EPUB（图书 App 打开）</a>'
                f'<a class="nav" href="/dl/{q}?t={ts}">下载 TXT</a>'
                f'<a class="nav" href="/download/{bid}" style="background:#FA6725">重新导出（覆盖旧文件）</a>'
                f'<a class="nav" href="/book/{bid}">返回目录</a>')
    return page('下载 - 枫阅', body, user=user, pc=pc)


def dlstatus_json(bid):
    """只返回导出进度状态，不触发任何导出（供下载页轮询）。"""
    with JLOCK:
        s = dict(JOBS.get(str(bid), {'status': 'none', 'done': 0, 'total': 0, 'title': ''}))
    return json.dumps(s, ensure_ascii=False)


# ===== 首页（含推荐）=====
RECOMMEND = [
    ('剑来', '烽火戏诸侯'), ('十日终焉', '杀虫队队员'), ('诡秘之主', '爱潜水的乌贼'),
    ('斗破苍穹', '天蚕土豆'), ('遮天', '辰东'), ('凡人修仙传', '忘语'),
]


def feed_card_html(b):
    """服务端首屏渲染一条信息流书卡（结构与前端 JS 一致）。"""
    c = b.get('color') or COVER_COLORS[0]
    name = html.escape(str(b.get('name', '未知')))
    first = html.escape(str(b.get('name', '书'))[:1])
    score = f'<span class="fscore">{html.escape(str(b.get("score")))}分</span>' if b.get('score') else ''
    author = html.escape(str(b.get('author', '')))
    abstract = html.escape(str(b.get('abstract', '')))
    tags = ''
    if b.get('score'):
        tags += f'<span class="ftag score">★ {html.escape(str(b.get("score")))}</span>'
    if b.get('category'):
        tags += f'<span class="ftag">{html.escape(str(b.get("category")))}</span>'
    if b.get('chapters'):
        tags += f'<span class="ftag">{b.get("chapters")}章</span>'
    # 完结/连载状态（番茄 finish: 1=完结, 0=连载）
    try:
        fin = int(b.get('finish') or 0)
        if fin == 1:
            tags += '<span class="ftag" style="background:#EAF1F7;color:#5A7A9A">完结</span>'
        else:
            tags += '<span class="ftag" style="background:#FFF1ED;color:#FA6725">连载</span>'
    except Exception:
        pass
    if b.get('shelf'):
        tags += f'<span class="ftag">{b.get("shelf")}人在读</span>'
    bid = html.escape(str(b.get('id', '')))
    jname = html.escape(name).replace(chr(39), chr(92) + chr(39))
    return (f'<a class="feed" href="/book/{bid}" style="position:relative">'
            f'<div class="fcov" style="{("background-image:url("+html.escape(b.get("cover",""))+")" if b.get("cover") else "background:"+c)}">{first if not b.get("cover") else ""}</div>'
            f'<div class="fbody"><div class="frow1"><span class="fname">{name}</span>{score}</div>'
            f'<div class="fauthor">{author}</div>'
            f'<div class="fabs">{abstract}</div>'
            f'<div class="ftags">{tags}</div></div>'
            f'<span class="fmore" onclick="openBookMenu(event,\'{bid}\',\'{jname}\')">+</span></a>')


def topbar_html(active='store'):
    """一级导航 Tab（吸顶）。"""
    tabs = [('store', '/', '书城'), ('drama', '/drama', '短剧'), ('rank', '/rank', '排行'),
            ('shelf', '/shelf', '书架'), ('app', '/app', '更多')]
    links = ''.join(f'<a href="{href}"{" class=\"on\"" if key == active else ""}>{name}</a>'
                    for key, href, name in tabs)
    return f'<div class="topbar"><div class="tb-inner">{links}</div></div>'


def home(user='', pc=False):
    search = ('<form class="search" action="/search" method="get">'
              '<input type="text" name="q" placeholder="输入书名或作者" autocapitalize="off">'
              '<input type="submit" value="搜索"></form>')
    recs = ['<div class="section-title">热门推荐</div>']
    for name, author in RECOMMEND:
        q = urllib.parse.quote(name)
        if pc:
            recs.append(f'<a class="pc-card" href="/search?q={q}"><div class="t">{name}</div><div class="m">{author}</div></a>')
        else:
            recs.append(f'<div class="rec-card"><a href="/search?q={q}" style="text-decoration:none;color:#262522">'
                        f'<div class="ttl">《{name}》</div><div class="meta">{author}</div></a></div>')
    if pc:
        fd = feed_data('推荐', 0, count=24)
        pc_cards = ''.join(
            f'<a class="pc-card" href="/book/{b["id"]}">'
            f'<div class="pc-cover" style="{("background-image:url("+html.escape(b.get("cover",""))+")" if b.get("cover") else "background:"+html.escape(b.get("color") or COVER_COLORS[0]))};background-size:cover;background-position:center">{html.escape(str(b["name"])[:1]) if not b.get("cover") else ""}</div>'
            f'<div class="t">{html.escape(b["name"])}</div>'
            f'<div class="m">{html.escape(b["author"])} · ★{html.escape(str(b.get("score","")))}</div></a>'
            for b in fd['books'])
        more = ''
        if fd['has_more']:
            more = (f'<div class="loadmore" style="margin:26px 0;">'
                    f'<a href="/search?q=%E5%B0%8F%E8%AF%B4&offset={fd["next_offset"]}">点击加载更多</a></div>')
        body = (f'<h2 class="pc-head">枫阅 · 发现好书</h2>'
                f'<div class="pc-grid">{pc_cards}</div>{more}')
        return pc_page('枫阅', body, 'search', user)

    channels = list(CHANNEL_QUERY.keys())
    chips = ''.join(f'<a href="javascript:;" data-ch="{html.escape(c)}"'
                    f'{" class=\"on\"" if i == 0 else ""}'
                    f' onclick="switchChannel(\'{html.escape(c)}\',this)">{html.escape(c)}</a>'
                    for i, c in enumerate(channels))
    chips += '<a href="/comic" class="chip-cm">漫画 ›</a><a href="/game" class="chip-cm">游戏 ›</a><a href="/rank" class="chip-cm">排行 ›</a>'
    # 首屏服务端渲染第一批（channel=推荐, offset=0），后续 JS 续载
    first = feed_data('推荐', 0)
    cards = ''.join(feed_card_html(b) for b in first['books'])
    off = first['next_offset']
    more = first['has_more']
    # 用原生 form：iOS6 上 Enter 键与按钮点击均可提交（div+a onclick 在 iOS6 常失效）
    search_box = ('<form class="searchbox" action="/search" method="get">'
                  '<span class="s-ico">搜</span>'
                  '<input type="text" name="q" id="fq" placeholder="搜索书名 / 作者" autocapitalize="off">'
                  '<input type="submit" class="s-go" value="搜索"></form>')
    body = (search_box
            + f'<div class="channels" id="channels">{chips}</div>'
            + f'<div id="feedList" data-ch="推荐" data-off="{off}">{cards}</div>'
            + f'<div class="loadmore" id="feedMore" data-more="{1 if more else 0}">'
            + ('<span class="spin"></span>加载中…' if more else '— 已经到底啦 —') + '</div>')
    return page('枫阅', body, tab='store', user=user, show_userbar=False)


def rank_page(user='', pc=False):
    """排行榜页：一级Tab + 榜单信息流（复用 feed 无限滚动）。"""
    if pc:
        fd = feed_data('推荐', 0)
        cards = ''.join(f'<a class="pc-card" href="/book/{b["id"]}"><div class="pc-cover" style="{("background-image:url("+html.escape(b.get("cover",""))+")" if b.get("cover") else "background:"+html.escape(b.get("color") or COVER_COLORS[0]))};background-size:cover;background-position:center">{html.escape(str(b["name"])[:1])}</div><div class="t">{html.escape(b["name"])}</div><div class="m">{html.escape(b["author"])} · ★{html.escape(str(b.get("score","")))}</div></a>' for b in fd['books'])
        body = f'<h2 class="pc-head">排行榜</h2><div class="pc-grid">{cards}</div>'
        return pc_page('排行榜 - 枫阅', body, 'rank', user)
    # 榜单用几个频道分组展示，取推荐/经典/玄幻首批
    sections = []
    for ch in ['推荐', '玄幻', '都市']:
        fd = feed_data(ch, 0)
        cards = ''.join(feed_card_html(b) for b in fd['books'][:5])
        sections.append(f'<div class="subhead">{ch} · 热门榜</div>{cards}')
    body = '<div class="subhead">排行榜</div>' + ''.join(sections) + '<div class="loadmore">— 榜单每日更新 —</div>'
    return page('排行榜 - 枫阅', body, tab='rank', user=user, show_userbar=False)


# ===== 短剧（番茄官方 series-feed，直连上游，不落地内容） =====
DRAMA_CELL_ID = '6952850996422770718'  # 看剧 tab 的短剧中台 cell
_drama_cache = {}
_drama_last_good = []
_DRAMA_CACHE_TTL = 300
DRAMA_DISK_CACHE = os.path.join(BASE, 'drama_feed_cache.json')


def _drama_one(i):
    """单条短剧刷：短超时，避免上游个别请求拖垮整个 feed。"""
    d = api('/api/v1/recommend/series-feed', _timeout=8, cell_id=DRAMA_CELL_ID, offset=i)
    vd = ((d or {}).get('cell_view') or {}).get('video_data') or []
    return vd[0] if vd else None


def drama_feed(offset=0, count=12):
    """短剧feed：官方单条刷结构，并发拉取后按序去重；5分钟缓存 + 上次成功结果兜底。"""
    global _drama_last_good
    now = time.time()
    key = (offset, count)
    c = _drama_cache.get(key)
    if c and now - c[0] < _DRAMA_CACHE_TTL:
        return c[1]
    # 首屏磁盘缓存：进程重启后直接秒开，不阻塞 iOS6 客户端
    if key == (0, 16):
        try:
            if os.path.isfile(DRAMA_DISK_CACHE) and now - os.path.getmtime(DRAMA_DISK_CACHE) < 1800:
                disk = json.load(open(DRAMA_DISK_CACHE, encoding='utf-8'))
                if isinstance(disk, list) and disk:
                    _drama_cache[key] = (os.path.getmtime(DRAMA_DISK_CACHE), disk)
                    return disk
        except Exception:
            pass
    out, seen = [], set()
    # 串行 16 条 × 1s ≈ 17s 会触发移动端超时；并发拉取压到 2~3s
    with ThreadPoolExecutor(max_workers=min(8, max(1, count))) as ex:
        items = list(ex.map(_drama_one, range(offset, offset + count)))
    for v in items:
        if not isinstance(v, dict):
            continue
        sid = str(v.get('series_id') or '')
        if not sid or sid in seen:
            continue
        seen.add(sid)
        play = v.get('show_play_cnt')
        if isinstance(play, bool) or play is None:
            play = v.get('play_cnt') or ''
        out.append({
            'id': sid,
            'title': str(v.get('title') or '未命名短剧'),
            'cover': str(v.get('cover') or v.get('horiz_cover') or ''),
            'score': str(v.get('score') or ''),
            'episodes': v.get('episode_cnt') or 0,
            'play': str(play) if isinstance(play, (str, int, float)) else '',
            'desc': str(v.get('video_desc') or v.get('sub_title') or ''),
            'vid': str(v.get('vid') or ''),
        })
    if out:
        _drama_last_good = out
        _drama_cache[key] = (now, out)
        if key == (0, 16):
            try:
                tmp = DRAMA_DISK_CACHE + '.tmp'
                with open(tmp, 'w', encoding='utf-8') as f:
                    json.dump(out, f, ensure_ascii=False)
                os.replace(tmp, DRAMA_DISK_CACHE)
            except Exception:
                pass
        return out
    return _drama_last_good


def drama_card_html(d):
    cov = (f'background-image:url({html.escape(d["cover"])})' if d['cover'] else 'background:' + COVER_COLORS[0])
    meta = []
    if d['score']:
        meta.append('★' + html.escape(d['score']))
    if d['episodes']:
        meta.append(f'{d["episodes"]}集')
    if d['play']:
        try:
            n = int(d['play'])
            play_txt = (f'{n / 10000:.1f}万次播放' if n >= 10000 else f'{n}次播放')
        except (ValueError, TypeError):
            play_txt = html.escape(d['play'])
        meta.append(play_txt)
    return (f'<a class="drama-card" href="/drama/{d["id"]}">'
            f'<div class="drama-cov" style="{cov};background-size:cover;background-position:center">'
            f'<span class="drama-play">▶</span></div>'
            f'<div class="drama-title">{html.escape(d["title"])}</div>'
            f'<div class="drama-meta">{" · ".join(meta)}</div></a>')


def drama_page(user='', pc=False, offset=0):
    """抖音式全屏竖屏沉浸刷剧：上下滑切换、右侧点赞/收藏/分享/选集、透明顶栏。"""
    items = drama_feed(offset, 16)
    first = items[0] if items else {}
    init_json = json.dumps(items, ensure_ascii=False).replace('</', '<\\/')
    body = (
        '<div class="dy-wrap" id="dyWrap">'
        '<div class="dy-top">'
        '<a href="/" class="dy-back">' + ico('close', 16) + ' 返回</a>'
        '<div class="dy-tabs"><span class="on">推荐</span><a href="/drama?tab=fav" onclick="return false">收藏</a></div>'
        '<a href="/drama?view=list" class="dy-listbtn">列表</a>'
        '</div>'
        '<div class="dy-stage" id="dyStage">'
        '<video id="dyVideo" class="dy-video" playsinline webkit-playsinline autoplay loop '
        'poster="' + html.escape(first.get('cover', '')) + '"></video>'
        '<div class="dy-mask"></div>'
        '<div class="dy-info">'
        '<div class="dy-title" id="dyTitle">' + html.escape(first.get('title', '')) + '</div>'
        '<div class="dy-desc" id="dyDesc">' + html.escape(first.get('desc', '')) + '</div>'
        '<div class="dy-meta" id="dyMeta"></div>'
        '<a class="dy-ep" id="dyEp" href="javascript:;" onclick="openDramaEps()">选集 ›</a>'
        '</div>'
        '<div class="dy-actions">'
        '<button class="dy-act" id="dyDigg" onclick="dyDigg()"><span class="ico">' + ico('heart', 20) + '</span><small>点赞</small></button>'
        '<button class="dy-act" id="dyFav" onclick="dyFav()"><span class="ico">' + ico('star', 20) + '</span><small>收藏</small></button>'
        '<button class="dy-act" id="dyShelf" onclick="dyAddShelf()"><span class="ico">' + ico('book', 20) + '</span><small>书架</small></button>'
        '<button class="dy-act" onclick="dyShare()"><span class="ico">' + ico('share', 20) + '</span><small>分享</small></button>'
        '<button class="dy-act" onclick="openDramaEps()"><span class="ico">' + ico('list', 20) + '</span><small>选集</small></button>'
        '</div>'
        '<div class="dy-player-ctrl">'
        '<button class="dy-pc" id="dyPrev" onclick="dyStep(-1)">‹ 上一条</button>'
        '<button class="dy-pc" id="dyPlayPause" onclick="dyTogglePlay()">暂停</button>'
        '<button class="dy-pc" id="dyMute" onclick="dyToggleMute()">音</button>'
        '<button class="dy-pc" id="dyRate" onclick="dyCycleRate()">1.0x</button>'
        '<button class="dy-pc" id="dyNext" onclick="dyNext()">下一条 ›</button>'
        '</div>'
        '<div class="dy-bar" id="dyBarBox" onclick="dySeek(event)"><i id="dyBar"></i></div>'
        '<div class="dy-tip" id="dyTip" style="display:none">转码中…</div>'
        '<div class="dy-hint">↑ 上一条 · ↓ 下一条 · 点屏暂停 · 拖进度条快进</div>'
        '</div>'
        '<div class="dy-sheet" id="dySheet"><div class="dy-sheet-hd" id="dySheetTitle">选集</div>'
        '<div class="dy-sheet-bd" id="dySheetBody"></div>'
        '<div class="dy-sheet-ft" onclick="closeDramaEps()">关闭</div></div>'
        '</div>'
        '<script>'
        'var DY_ITEMS=' + init_json + ',DY_IDX=0,DY_OFFSET=16,DY_BUSY=false,DY_SID="",'
        'DY_EPS=[],DY_EP_IDX=-1,DY_CUR_VID="",DY_H264=false;'
        'function dyCur(){return DY_ITEMS[DY_IDX]||{};}'
        'function dyPlay(vid){'
        'if(!vid)return;DY_CUR_VID=vid;DY_H264=false;'
        'var v=document.getElementById("dyVideo"),tip=document.getElementById("dyTip"),d=dyCur();'
        'if(tip)tip.style.display="none";'
        'v.poster=d.cover||"";'
        'v.src="/src/"+vid+".mp4";v.load();try{v.play();}catch(e){}'
        'dySyncBtn();'
        'var nx=(DY_EPS.length&&DY_EP_IDX>=0&&DY_EP_IDX+1<DY_EPS.length)?(DY_EPS[DY_EP_IDX+1].vid||""):((DY_IDX+1<DY_ITEMS.length)?(DY_ITEMS[DY_IDX+1].vid||""):"");'
        'var x=new XMLHttpRequest();x.open("GET","/api/drama/ready?vid="+vid+(nx&&nx!=vid?"&next="+nx:""),true);'
        'x.onreadystatechange=function(){if(x.readyState!=4||vid!=DY_CUR_VID)return;'
        'try{var j=JSON.parse(x.responseText);'
        'if(j.h264&&!DY_H264){DY_H264=true;if(tip)tip.style.display="none";v.src=j.h264;v.load();try{v.play();}catch(e){}}'
        'else if(!j.h264){if(tip){tip.style.display="block";tip.textContent="转码中…";}dyFallbackH264(vid);}}catch(e){}};'
        'x.send();'
        'setTimeout(function(){if(vid==DY_CUR_VID&&v.readyState<2)dyFallbackH264(vid);},1500);'
        '}'
        'function dyFallbackH264(vid){'
        'if(DY_H264||vid!=DY_CUR_VID)return;'
        'var v=document.getElementById("dyVideo"),tip=document.getElementById("dyTip");'
        'if(tip){tip.style.display="block";tip.textContent="转码中…";}'
        'var x=new XMLHttpRequest();x.open("GET","/api/drama/ready?vid="+vid,true);'
        'x.onreadystatechange=function(){if(x.readyState!=4||vid!=DY_CUR_VID)return;'
        'try{var j=JSON.parse(x.responseText);'
        'if(j.h264){DY_H264=true;if(tip)tip.style.display="none";'
        'v.src=j.h264;v.load();try{v.play();}catch(e){}}'
        'else if(j.state=="error"){if(tip)tip.style.display="block";tip.textContent="片源不可用";}'
        'else{setTimeout(function(){dyFallbackH264(vid);},1500);}}catch(e){}};x.send();'
        '}'
        'function dySyncBtn(){var v=document.getElementById("dyVideo"),b=document.getElementById("dyPlayPause");'
        'if(b)b.textContent=v.paused?"播放":"暂停";}'
        'function dyTogglePlay(){var v=document.getElementById("dyVideo");'
        'if(v.paused){try{v.play();}catch(e){}}else v.pause();dySyncBtn();}'
        'function dyNext(){if(!dyNextEp())dyStep(1);}'
        'function dyNextEp(){'
        'if(!DY_EPS.length||DY_EP_IDX<0||DY_EP_IDX+1>=DY_EPS.length)return false;'
        'DY_EP_IDX++;dyMarkEp();dyPlay(DY_EPS[DY_EP_IDX].vid||"");return true;}'
        'function dyMarkEp(){var bs=document.querySelectorAll("#dySheetBody a");'
        'for(var i=0;i<bs.length;i++)bs[i].className=(i==DY_EP_IDX?"ep-btn sel":"ep-btn");}'
        'function dyRender(){'
        'var d=dyCur(),v=document.getElementById("dyVideo");'
        'DY_SID=d.id||"";DY_EPS=[];DY_EP_IDX=-1;'
        'document.getElementById("dyTitle").textContent=d.title||"";'
        'document.getElementById("dyDesc").textContent=d.desc||"";'
        'var m=[];if(d.score)m.push("★"+d.score);if(d.episodes)m.push("共"+d.episodes+"集");'
        'if(d.play)m.push(d.play);document.getElementById("dyMeta").textContent=m.join(" · ");'
        'v.poster=d.cover||"";v.playbackRate=DY_RATES[DY_RI];v.muted=DY_MUTED;'
        'if(d.vid)dyPlay(d.vid);dyPreloadNext();'
        'var k="dy_"+d.id;'
        'document.getElementById("dyDigg").className="dy-act"+((localStorage.getItem(k+"_d")=="1")?" on":"");'
        'document.getElementById("dyFav").className="dy-act"+((localStorage.getItem(k+"_f")=="1")?" on":"");'
        'if(DY_IDX>=DY_ITEMS.length-3)dyMore();'
        '}'
        'function dyMore(){'
        'if(DY_BUSY)return;DY_BUSY=true;'
        'var x=new XMLHttpRequest();x.open("GET","/api/drama/feed?offset="+DY_OFFSET,true);'
        'x.onreadystatechange=function(){if(x.readyState!=4)return;DY_BUSY=false;'
        'try{var j=JSON.parse(x.responseText);var arr=j.items||[];'
        'var has={};for(var i=0;i<DY_ITEMS.length;i++)has[DY_ITEMS[i].id]=1;'
        'for(var i=0;i<arr.length;i++)if(!has[arr[i].id]){DY_ITEMS.push(arr[i]);has[arr[i].id]=1;}'
        'DY_OFFSET+=16;}catch(e){}};x.send();'
        '}'
        'function dyStep(n){var t=DY_IDX+n;if(t<0||t>=DY_ITEMS.length)return;DY_IDX=t;dyRender();}'
        'function dyDigg(){var k="dy_"+dyCur().id+"_d",on=localStorage.getItem(k)=="1";'
        'localStorage.setItem(k,on?"0":"1");document.getElementById("dyDigg").className="dy-act"+(on?"":" on");}'
        'function dyFav(){var k="dy_"+dyCur().id+"_f",on=localStorage.getItem(k)=="1";'
        'localStorage.setItem(k,on?"0":"1");document.getElementById("dyFav").className="dy-act"+(on?"":" on");}'
        'function dyAddShelf(){var d=dyCur();if(!d.id)return;var a=getFavs(),found=false;for(var i=0;i<a.length;i++){if(a[i].id==d.id){found=true;break;}}if(!found){a.unshift({id:d.id,name:d.title||"未命名短剧",cover:d.cover||"",finish:0,type:"drama"});saveFavsSilent(a);}var b=document.getElementById("dyShelf");if(b){var old=b.innerHTML;b.innerHTML="✓ 已加入书架";setTimeout(function(){b.innerHTML=old;},1500);}}'
        'function dyShare(){var d=dyCur();var u=location.origin+"/drama/"+d.id;'
        'if(prompt("复制短剧链接：",u)){} }'
        'function openDramaEps(){if(!DY_SID)return;'
        'document.getElementById("dySheet").className="dy-sheet show";'
        'document.getElementById("dySheetBody").innerHTML="加载中…";'
        'var x=new XMLHttpRequest();x.open("GET","/api/drama/eps?sid="+DY_SID,true);'
        'x.onreadystatechange=function(){if(x.readyState!=4)return;'
        'var b=document.getElementById("dySheetBody");'
        'try{var j=JSON.parse(x.responseText);document.getElementById("dySheetTitle").textContent=(j.title||"选集")+" · 共"+j.total+"集";'
        'DY_EPS=j.eps||[];'
        'var h="";for(var i=0;i<DY_EPS.length;i++){'
        'h+=\'<a href="javascript:;" data-vid="\'+DY_EPS[i].vid+\'" data-i="\'+i+\'" onclick="dyPlayVid(this)">第\'+DY_EPS[i].index+\'集</a>\';}'
        'b.innerHTML=h||"暂无选集";dyMarkEp();}catch(e){b.innerHTML="加载失败";}};x.send();'
        '}'
        'function dyPlayVid(el){closeDramaEps();DY_EP_IDX=parseInt(el.getAttribute("data-i"),10)||0;dyMarkEp();dyPlay(el.getAttribute("data-vid"));}'
        'function closeDramaEps(){document.getElementById("dySheet").className="dy-sheet";}'
        'var DY_RATES=[0.75,1,1.25,1.5,2],DY_RI=1,DY_MUTED=false,DY_PRE=null;'
        'function dyCycleRate(){DY_RI=(DY_RI+1)%DY_RATES.length;var r=DY_RATES[DY_RI];'
        'document.getElementById("dyVideo").playbackRate=r;'
        'document.getElementById("dyRate").textContent=r.toFixed(2).replace(/0$/,"")+"x";}'
        'function dyToggleMute(){DY_MUTED=!DY_MUTED;var v=document.getElementById("dyVideo");'
        'v.muted=DY_MUTED;document.getElementById("dyMute").textContent=DY_MUTED?"静":"音";'
        'if(!DY_MUTED)v.play();}'
        'function dySeek(e){var v=document.getElementById("dyVideo");if(!v.duration)return;'
        'var b=document.getElementById("dyBarBox"),r=b.getBoundingClientRect();'
        'var p=(e.clientX-r.left)/r.width;if(p<0)p=0;if(p>1)p=1;v.currentTime=p*v.duration;}'
        'function dyPreloadNext(){var n=DY_ITEMS[DY_IDX+1];if(!n||!n.vid)return;'
        'try{if(!DY_PRE)DY_PRE=document.createElement("video");DY_PRE.preload="metadata";'
        'DY_PRE.muted=true;DY_PRE.src="/src/"+n.vid+".mp4";DY_PRE.load();}catch(e){}}'
        '(function(){var v=document.getElementById("dyVideo");'
        'v.addEventListener("timeupdate",function(){if(v.duration)'
        'document.getElementById("dyBar").style.width=(v.currentTime/v.duration*100)+"%";},false);'
        'v.addEventListener("ended",function(){dyNext();},false);'
        'v.addEventListener("error",function(){if(v.src)dyFallbackH264(DY_CUR_VID);},false);'
        'v.addEventListener("play",dySyncBtn,false);v.addEventListener("pause",dySyncBtn,false);'
        '})();'
        '(function(){'
        'var st=0,scrolled=false;'
        'document.getElementById("dyStage").addEventListener("touchstart",function(e){st=e.touches[0].clientY;scrolled=false;},false);'
        'document.getElementById("dyStage").addEventListener("touchmove",function(e){'
        'if(Math.abs(e.touches[0].clientY-st)>30)scrolled=true;},false);'
        'document.getElementById("dyStage").addEventListener("touchend",function(e){'
        'var dy=e.changedTouches[0].clientY-st;if(Math.abs(dy)>60)dyStep(dy<0?1:-1);'
        'else if(!scrolled)dyTogglePlay();},false);'
        'document.getElementById("dyStage").addEventListener("click",function(e){'
        'var n=e.target.tagName;if(n==="A"||n==="BUTTON"||n==="INPUT")return;dyTogglePlay();},false);'
        'document.getElementById("dyStage").addEventListener("wheel",function(e){'
        'if(Math.abs(e.deltaY)>20)dyStep(e.deltaY>0?1:-1);},false);'
        'document.addEventListener("keydown",function(e){'
        'if(e.keyCode==27)closeDramaEps();'
        'else if(e.keyCode==38)dyStep(-1);else if(e.keyCode==40)dyStep(1);'
        'else if(e.keyCode==32)dyTogglePlay();},false);'
        'document.body.className+=" dy-mode";'
        'dyRender();'
        '})();'
        '</script>')
    if pc:
        return pc_page('短剧 - 枫阅', body, 'drama', user)
    return page('短剧 - 枫阅', body, tab='drama', user=user, show_userbar=False)


def drama_detail(sid, user='', pc=False):
    """短剧播放页：官方详情（剧集列表）+ 竖屏视频播放 + 选集。"""
    d = api(f'/api/v1/series/{sid}/detail') or {}
    vd = d.get('video_data') or {}
    title = str(vd.get('series_title') or '短剧')
    cover = str(vd.get('series_cover') or '')
    intro = str(vd.get('series_intro') or '')
    eps = vd.get('video_list') or []
    total = vd.get('episode_cnt') or len(eps)
    # 首集播放地址（网关 /src/{vid}.mp4 实时解密流秒开；不支持 HEVC 时自动切 H.264）
    ep_list = []
    for i, e in enumerate(eps[:200]):
        vid = str(e.get('vid') or '')
        idx = e.get('vid_index') or (i + 1)
        if vid:
            ep_list.append({'vid': vid, 'idx': idx})
    first_vid = ep_list[0]['vid'] if ep_list else str(vd.get('recommend_group_id') or '')
    ep_json = json.dumps(ep_list, ensure_ascii=False).replace('</', '<\\/')
    player = (f'<div class="dd-stage" id="ddStage"><video id="dramaVideo" controls playsinline '
              f'poster="{html.escape(cover)}" '
              f'src="/src/{html.escape(first_vid)}.mp4" style="width:100%;max-height:70vh;background:#000"></video>'
              f'<div class="dd-tip" id="ddTip" style="display:none">转码中…</div>'
              f'<div class="dd-ctrl">'
              f'<button class="dy-pc" onclick="ddPrev()">‹ 上一集</button>'
              f'<button class="dy-pc" id="ddPP" onclick="ddToggle()">暂停</button>'
              f'<button class="dy-pc" onclick="ddNext()">下一集 ›</button>'
              f'</div></div>'
              if first_vid else '<div class="empty">暂时无法播放，请稍后再试</div>')
    ep_links = []
    for i, ep in enumerate(ep_list):
        ep_links.append(f'<a href="javascript:;" onclick="playDrama({i},this)" class="ep-btn">第{ep["idx"]}集</a>')
    ep_html = ''.join(ep_links) or '<div class="empty">暂无选集</div>'
    script = (
        '<style>.dd-stage{position:relative;background:#000;}'
        '.dd-tip{position:absolute;top:8px;right:8px;background:rgba(0,0,0,.48);color:rgba(255,255,255,.9);'
        'padding:4px 8px;border-radius:10px;font-size:11px;max-width:62%;text-align:right;}'
        '.dd-ctrl{display:-webkit-box;background:#FFFFFF;border:1px solid #E5E2DC;border-radius:0 0 10px 10px;}'
        '.dd-ctrl button{-webkit-box-flex:1;background:none;border:0;padding:10px 4px;'
        'font-size:13px;color:#292724;cursor:pointer;}</style>'
        '<script>'
        'var DD_EPS=' + ep_json + ',DD_IDX=0,DD_CUR="",DD_H264=false;'
        'function ddSync(){var v=document.getElementById("dramaVideo"),b=document.getElementById("ddPP");'
        'if(b)b.textContent=v.paused?"播放":"暂停";}'
        'function ddToggle(){var v=document.getElementById("dramaVideo");'
        'if(v.paused){try{v.play();}catch(e){}}else v.pause();ddSync();}'
        'function ddMark(){var bs=document.querySelectorAll(".ep-btn");'
        'for(var i=0;i<bs.length;i++)bs[i].className="ep-btn"+(i==DD_IDX?" sel":"");}'
        'function playDrama(i,el){'
        'if(i<0||i>=DD_EPS.length)return;DD_IDX=i;DD_H264=false;DD_CUR=DD_EPS[i].vid;'
        'var cur=DD_CUR,v=document.getElementById("dramaVideo"),tip=document.getElementById("ddTip");'
        'if(tip)tip.style.display="none";'
        'var canHEVC=v.canPlayType&&v.canPlayType("video/mp4; codecs=\"hvc1.1.6.L93.B0\"");'
        'if(canHEVC){v.src="/src/"+cur+".mp4";v.load();try{v.play();}catch(e){}}'
        'ddMark();ddSync();'
        'var x=new XMLHttpRequest();x.open("GET","/api/drama/ready?vid="+cur,true);'
        'x.onreadystatechange=function(){if(x.readyState!=4||DD_CUR!=cur)return;'
        'try{var j=JSON.parse(x.responseText);'
        'if(j.h264&&!DD_H264){DD_H264=true;if(tip)tip.style.display="none";v.src=j.h264;v.load();try{v.play();}catch(e){}}'
        'else if(!canHEVC&&!j.h264&&tip){tip.style.display="block";tip.textContent="转码中…";ddFallback(cur);}}catch(e){}};'
        'x.send();}'
        'function ddFallback(vid){'
        'if(DD_H264||vid!=DD_CUR)return;'
        'var v=document.getElementById("dramaVideo"),tip=document.getElementById("ddTip");'
        'if(tip)tip.style.display="block";'
        'var x=new XMLHttpRequest();x.open("GET","/api/drama/ready?vid="+vid,true);'
        'x.onreadystatechange=function(){if(x.readyState!=4||vid!=DD_CUR)return;'
        'try{var j=JSON.parse(x.responseText);'
        'if(j.h264){DD_H264=true;if(tip)tip.style.display="none";v.src=j.h264;v.load();try{v.play();}catch(e){}}'
        'else if(j.state!="error")setTimeout(function(){ddFallback(vid);},2000);'
        'else if(tip)tip.textContent="片源不可用";}catch(e){}};x.send();}'
        'function ddNext(){if(DD_IDX+1<DD_EPS.length)playDrama(DD_IDX+1);}'
        'function ddPrev(){if(DD_IDX>0)playDrama(DD_IDX-1);}'
        '(function(){var v=document.getElementById("dramaVideo");if(!v)return;'
        'DD_CUR=DD_EPS[0]?DD_EPS[0].vid:"";'
        'v.addEventListener("ended",ddNext,false);'
        'v.addEventListener("play",ddSync,false);v.addEventListener("pause",ddSync,false);'
        'v.addEventListener("error",function(){if(DD_CUR)ddFallback(DD_CUR);},false);'
        'setTimeout(function(){if(v.readyState<2&&DD_CUR)ddFallback(DD_CUR);},1500);'
        'var st=document.getElementById("ddStage");'
        'if(st)st.addEventListener("click",function(e){'
        'if(e.target.tagName==="BUTTON")return;ddToggle();},false);'
        'ddMark();ddSync();'
        'var x=new XMLHttpRequest();x.open("GET","/api/drama/ready?vid="+DD_CUR,true);x.send();'
        '})();</script>')
    body = (f'<div class="subhead">{html.escape(title)} · 共{total}集</div>'
            f'{player}'
            f'<div class="drama-intro">{html.escape(intro)}</div>'
            f'<div class="subhead">选集（前{len(ep_list)}集）</div>'
            f'<div class="ep-grid">{ep_html}</div>{script}')
    if pc:
        return pc_page(title, f'<h2 class="pc-head">{html.escape(title)}</h2><div class="pc-art">{body}</div>', 'drama', user)
    return page(title, body, tab='drama', user=user, show_userbar=False)


def _search_tab_items(q, tab_type, count=16):
    """按 tab_type 取番茄搜索结果中的 book_data 列表。"""
    try:
        d = api('/api/v1/search', query=q, offset=0, tab_type=tab_type, count=count) or {}
    except Exception:
        return []
    tabs = d.get('search_tabs') or (d.get('data') or {}).get('search_tabs', [])
    for t in tabs if isinstance(tabs, list) else []:
        if str(t.get('tab_type')) == str(tab_type):
            out = []
            for it in (t.get('data') or []):
                bd = (it.get('book_data') or [{}])[0]
                if bd and bd.get('book_id'):
                    out.append(bd)
            return out
    return []


def _unwrap_data(d):
    """api() 已自动解包 data，这里兼容再次嵌套的情况。"""
    if isinstance(d, dict) and 'data' in d and isinstance(d['data'], (dict, list)):
        return d['data']
    return d


def _shuqi_items(q, count=16):
    """书旗书源搜索结果，统一成卡片结构。"""
    try:
        items = _unwrap_data(api('/api/v1/shuqi/search', key=q) or {})
        items = items if isinstance(items, list) else []
    except Exception:
        items = []
    out = []
    for x in items[:count]:
        bid = str(x.get('bookId') or '')
        if not bid:
            continue
        out.append({
            'id': bid,
            'name': str(x.get('name') or ''),
            'author': str(x.get('author') or ''),
            'cover': str(x.get('coverUrl') or ''),
            'intro': str(x.get('intro') or ''),
            'url': '/sqbook/' + bid,
        })
    return out


def _agg_row(item, url, tag=''):
    """聚合搜索统一紧凑书卡。"""
    name = html.escape(str(item.get('name') or '未知'))
    author = html.escape(str(item.get('author') or ''))
    cover = str(item.get('cover') or '')
    cs = (f'background-image:url({html.escape(cover)});background-size:cover;background-position:center'
          if cover else 'background:' + html.escape(item.get('color') or COVER_COLORS[0]))
    badge = f'<span class="agg-tag">{html.escape(tag)}</span>' if tag else ''
    first = '' if cover else html.escape(name[:1])
    return (f'<li><a class="bookrow" href="{html.escape(url)}">'
            f'<div class="cover" style="{cs}">{first}</div>'
            f'<div class="binfo"><div class="ttl">《{name}》{badge}</div>'
            f'<div class="meta">{author}</div></div></a></li>')


def aggregate_search_data(q):
    """聚合搜索：番茄小说 + 漫画 + 短剧 + 书旗。"""
    books = _search_tab_items(q, 3, 16)
    comics = _search_tab_items(q, 8, 16)
    shuqi = _shuqi_items(q, 16)
    try:
        dramas = (api('/api/drama/feed') or {}).get('items') or []
    except Exception:
        dramas = []
    ql = (q or '').lower()
    dramas = [d for d in dramas if ql in str(d.get('title', '')).lower() or ql in str(d.get('desc', '')).lower()][:16]
    return {'books': books, 'comics': comics, 'dramas': dramas, 'shuqi': shuqi}


def shuqi_book_page(bid, user='', pc=False):
    """书旗书源书籍详情 + 目录。"""
    try:
        info = _unwrap_data(api('/api/v1/shuqi/book', book_id=bid) or {})
        info = info if isinstance(info, dict) else {}
        toc_d = _unwrap_data(api('/api/v1/shuqi/toc', book_id=bid) or {})
        chapters = (toc_d.get('chapters') or []) if isinstance(toc_d, dict) else (toc_d if isinstance(toc_d, list) else [])
    except Exception:
        info, chapters = {}, []
    name = html.escape(str(info.get('name') or '书旗图书'))
    author = html.escape(str(info.get('author') or ''))
    intro = html.escape(str(info.get('intro') or ''))
    cover = str(info.get('coverUrl') or '')
    cs = (f'background-image:url({html.escape(cover)});background-size:cover;background-position:center'
          if cover else 'background:#EF5038')
    total = info.get('chapterTotalNum') or len(chapters)
    shown = chapters[:120]
    ch_html = ''.join(
        f'<a class="{"vip" if c.get("isVip") else ""}" href="/sqch/{html.escape(str(bid))}/{html.escape(str(c.get("chapterId") or ""))}">'
        f'{html.escape(str(c.get("title") or "正文"))}</a>' for c in shown)
    first = shown[0].get('chapterId') if shown else ''
    body = (f'<div class="section-title">书旗 · 图书详情</div>'
            '<div style="display:flex;gap:14px;padding:6px 2px;">'
            f'<div class="sq-cover" style="{cs}"></div>'
            '<div>'
            f'<div style="font-size:18px;font-weight:bold;">{name}</div>'
            f'<div class="sq-meta">{author} · 共{total}章</div>'
            f'<div style="font-size:12px;color:#75706A;">{intro[:140]}</div>'
            + (f'<div class="loadmore"><a class="nav" href="/sqch/{html.escape(str(bid))}/{html.escape(str(first))}">开始阅读</a></div>' if first else '')
            + '</div></div>'
            f'<div class="section-title">目录（前{len(shown)}章）</div>'
            f'<div class="sq-chapters">{ch_html or "<div class=empty>暂无目录</div>"}</div>')
    if pc:
        return pc_page(name, f'<h2 class="pc-head">{name}</h2><div class="pc-art">{body}</div>', 'search', user)
    return page(name, body, tab='search', user=user)


def shuqi_chapter_page(bid, cid, user='', pc=False):
    """书旗书源章节阅读。"""
    try:
        data = _unwrap_data(api('/api/v1/shuqi/chapter', book_id=bid, chapter_id=cid) or {})
        data = data if isinstance(data, dict) else {}
        content = str(data.get('content') or '')
        title = html.escape(str(data.get('title') or data.get('chapterName') or '正文'))
        toc_d = _unwrap_data(api('/api/v1/shuqi/toc', book_id=bid) or {})
        chapters = (toc_d.get('chapters') or []) if isinstance(toc_d, dict) else (toc_d if isinstance(toc_d, list) else [])
    except Exception:
        content, title, chapters = '', '正文', []
    idx = next((i for i, c in enumerate(chapters) if str(c.get('chapterId')) == str(cid)), -1)
    prev = chapters[idx - 1] if idx > 0 else None
    nxt = chapters[idx + 1] if 0 <= idx < len(chapters) - 1 else None
    eb, ec = html.escape(str(bid)), html.escape(str(cid))
    nav = ('<div class="sq-reader-nav">'
           + (f'<a href="/sqch/{eb}/{html.escape(str(prev.get("chapterId")))}">‹ 上一章</a>' if prev else '<span></span>')
           + f'<a href="/sqbook/{eb}">目录</a>'
           + (f'<a href="/sqch/{eb}/{html.escape(str(nxt.get("chapterId")))}">下一章 ›</a>' if nxt else '<span></span>')
           + '</div>')
    body = (f'<div class="subhead">{title}</div>'
            f'<div class="sq-reader">{html.escape(content) or "<div class=empty>本章暂不可用</div>"}</div>'
            f'{nav}')
    if pc:
        return pc_page(title, f'<div class="pc-art">{body}</div>', 'search', user)
    return page(title, body, tab='search', user=user, immersive=True)


def do_search(q, offset=0, user='', pc=False, more=False, tab='all'):
    """聚合搜索页：默认「全部」分组展示小说/漫画/短剧/书旗，支持分类筛选。"""
    qe = urllib.parse.quote(q)
    # 兼容信息流「点击加载更多」：只返回小说列表片段
    if more:
        d = api('/api/v1/search', query=q, offset=offset, tab_type=3, count=10)
        tabs = (d.get('search_tabs') or (d.get('data') or {}).get('search_tabs', [])) if isinstance(d, dict) else []
        books = []
        for t in tabs if isinstance(tabs, list) else []:
            if str(t.get('tab_type')) == '3':
                books = t.get('data', [])
                break
        rows = []
        for item in books:
            b = (item.get('book_data') or [{}])[0]
            bid, name = b.get('book_id', ''), b.get('book_name', '未知')
            cover = b.get('thumb_url') or b.get('expand_thumb_url') or ''
            covstyle = (f'background-image:url({html.escape(cover)});background-size:cover;background-position:center'
                        if cover else 'background:' + html.escape(b.get('color_dominate') or COVER_COLORS[0]))
            rows.append(f'<li><a class="bookrow" href="/book/{bid}">'
                        f'<div class="cover" style="{covstyle}">{html.escape(str(name)[:1]) if not cover else ""}</div>'
                        f'<div class="binfo"><div class="ttl">《{html.escape(str(name))}》</div></div></a></li>')
        more_btn = ('<div class="loadmore" id="searchMore">'
                    f'<a id="searchMoreBtn" href="javascript:;" onclick="loadMoreSearch(\'{q}\',{offset+10},\'searchList\')">'
                    '<span class="spin"></span>点击加载更多</a></div>') if len(books) >= 10 else ''
        return (''.join(rows) + more_btn)

    agg = aggregate_search_data(q)
    tabs = [('all', '全部'), ('books', '小说'), ('comic', '漫画'), ('drama', '短剧'), ('shuqi', '书旗')]
    tabbar = ('<div class="agg-tabs">' + ''.join(
        f'<a class="agg-tab{" sel" if tab == k else ""}" href="/search?q={qe}&tab={k}">{v}</a>'
        for k, v in tabs) + '</div>')
    search = (f'<form class="search" action="/search" method="get">'
              f'<input type="text" name="q" value="{html.escape(q)}" placeholder="搜索小说、漫画、短剧、书旗">'
              f'<input type="hidden" name="tab" value="{html.escape(tab)}">'
              f'<input type="submit" value="搜索"></form>')

    def _section(title, rows, more_href=''):
        if not rows:
            return ''
        h = f'<div class="section-title">{title}</div><ul class="list">{"".join(rows)}</ul>'
        if more_href:
            h += f'<div class="loadmore"><a href="{more_href}">查看更多 ›</a></div>'
        return h

    sec_books = _section('番茄小说',
        [_agg_row({'name': b.get('book_name'), 'author': b.get('author'), 'cover': b.get('thumb_url') or b.get('expand_thumb_url'), 'color': b.get('color_dominate')},
                  '/book/' + str(b.get('book_id')), '小说') for b in agg['books']],
        f'/search?q={qe}&tab=books')
    sec_comic = _section('漫画',
        [_agg_row({'name': b.get('book_name'), 'author': b.get('author'), 'cover': b.get('thumb_url') or b.get('expand_thumb_url'), 'color': b.get('color_dominate')},
                  '/comic/read/' + str(b.get('book_id')), '漫画') for b in agg['comics']],
        f'/comic?q={qe}')
    sec_drama = _section('短剧',
        [_agg_row({'name': d.get('title'), 'author': (str(d.get('episodes') or '') + '集'), 'cover': d.get('cover'), 'color': '#EF5038'},
                  '/drama/' + str(d.get('id')), '短剧') for d in agg['dramas']],
        f'/search?q={qe}&tab=drama')
    sec_shuqi = _section('书旗',
        [_agg_row(x, x['url'], '书旗') for x in agg['shuqi']],
        f'/search?q={qe}&tab=shuqi')

    sections = {'books': sec_books, 'comic': sec_comic, 'drama': sec_drama, 'shuqi': sec_shuqi}
    if tab in sections:
        body = search + tabbar + (sections[tab] or '<div class="empty">没有找到相关内容</div>')
    else:
        body = search + tabbar + (sec_books + sec_comic + sec_drama + sec_shuqi or '<div class="empty">没有找到相关内容，换个关键词试试</div>')
    if pc:
        return pc_page('搜索 - 枫阅', f'<div class="agg-wrap"><h2 class="pc-head">搜索「{html.escape(q)}」</h2>{body}</div>', 'search', user)
    return page('搜索 - 枫阅', body, tab='search', user=user)


# ===== 信息流数据（供前端无限滚动 /api/feed 调用）=====
COVER_COLORS = ['#FA6725', '#3E6A72', '#8A6A52', '#6B7A9A', '#A06A8A', '#A08A4A',
                '#C05B4A', '#4A7A6A', '#7A5A8A', '#8A7A3A', '#5A6A8A', '#A0524A']

# 二级频道 -> 搜索关键词（番茄搜索 tab_type=3 稳定分页）
CHANNEL_QUERY = {
    '推荐': '小说', '玄幻': '玄幻', '都市': '都市', '仙侠': '仙侠',
    '历史': '历史', '科幻': '科幻', '游戏': '游戏', '悬疑': '悬疑',
    '言情': '言情', '经典': '经典', '完本': '完结', '新书': '新书',
}


def _book_card_data(b, color=None):
    """把后端 book_data 统一抽成前端信息流书卡结构。"""
    bid = str(b.get('book_id', '') or '')
    name = str(b.get('book_name', '') or '未知')
    abstract = str(b.get('abstract') or b.get('book_abstract_v2') or '')
    if len(abstract) > 46:
        abstract = abstract[:46] + '…'
    cover = b.get('thumb_url') or b.get('expand_thumb_url') or b.get('detail_page_thumb_url') or ''
    # 连载/完结状态：番茄搜索接口用 creation_status（0=连载，1=完结），
    # 不是 finish/is_finished（那些字段不存在，导致以前全是连载）。
    finish = b.get('creation_status', b.get('finish', b.get('is_finished', 0)))
    try:
        finish = 1 if str(finish).strip() == '1' else 0
    except Exception:
        finish = 0
    return {
        'id': bid,
        'name': name,
        'author': str(b.get('author', '') or ''),
        'score': str(b.get('score', '') or ''),
        'category': str(b.get('category', '') or ''),
        'abstract': abstract,
        'shelf': b.get('all_bookshelf_count', 0),
        'chapters': b.get('chapter_number', 0),
        'words': b.get('word_number', 0),
        'color': color or '',
        'cover': cover,
        'finish': finish,  # 0=连载，1=完结
    }


def feed_data(channel='推荐', offset=0, count=12, query=None):
    """返回统一书卡流 + 分页信息。用搜索接口（tab_type=3），分页最可靠。"""
    q = query if query else CHANNEL_QUERY.get(channel, channel)
    q = urllib.parse.quote(q or '小说')
    try:
        d = api(f'/api/v1/search?query={q}&offset={offset}&tab_type=3&count={count}') or {}
    except Exception:
        return {'books': [], 'next_offset': offset, 'has_more': False}
    data = d.get('data', d)
    tabs = (data.get('data') or data).get('search_tabs', []) or []
    books, has_more, next_offset = [], False, offset
    for t in tabs:
        if str(t.get('tab_type')) == '3':
            has_more = bool(t.get('has_more'))
            next_offset = int(t.get('next_offset') or (offset + count))
            for i, item in enumerate(t.get('data') or []):
                bd = (item.get('book_data') or [{}])[0]
                if not bd or not bd.get('book_id'):
                    continue
                color = bd.get('color_dominate') or COVER_COLORS[(offset + i) % len(COVER_COLORS)]
                books.append(_book_card_data(bd, color))
            break
    return {'books': books, 'next_offset': next_offset, 'has_more': has_more}


def _extract_items(d):
    """从目录接口返回中容错提取章节列表（兼容多种字段路径）。"""
    if not isinstance(d, dict):
        return []
    # 常见路径：item_data_list / data.item_data_list / items / chapters / list
    for key in ('item_data_list', 'items', 'chapters', 'list', 'data'):
        v = d.get(key)
        if isinstance(v, list) and v:
            return v
    # 嵌套一层 data
    data = d.get('data')
    if isinstance(data, dict):
        for key in ('item_data_list', 'items', 'chapters', 'list'):
            v = data.get(key)
            if isinstance(v, list) and v:
                return v
    return []


def show_book(bid, user='', pc=False):
    info = api(f'/api/v1/books/{bid}') or {}
    title = info.get('title') or info.get('book_name') or '小说目录'
    cover = info.get('thumb_url') or info.get('expand_thumb_url') or info.get('detail_page_thumb_url') or ''
    d = api(f'/api/v1/books/{bid}/directory') or {}
    items = _extract_items(d)
    rows = []
    for idx, it in enumerate(items):
        if not isinstance(it, dict):
            continue
        iid = it.get('item_id', '')
        name = it.get('title') or ''
        # 脏数据兜底：章节标题为空、或等于书名（聚合站仿冒书只有1章且章节名=书名）时，用「第N章」
        if (not name.strip()) or str(name).strip() == str(title).strip():
            name = f'第{idx + 1}章'
        if pc:
            rows.append(f'<a class="pc-card" href="/read/{bid}/{iid}"><div class="t">{html.escape(str(name))}</div></a>')
        else:
            rows.append(f'<li><a href="/read/{bid}/{iid}"><div class="ttl">{html.escape(str(name))}</div></a></li>')
    # 书名/封面/连载完结用 json.dumps 安全注入 JS 变量，href 只调用无参函数，
    # 避免把含 & % 引号的超长封面 URL 塞进 href 属性导致 JS 语法错误（书架点了没反应）
    try:
        _cs = info.get('creation_status', info.get('finish', info.get('is_finished', 0)))
        _finish = 1 if str(_cs).strip() == '1' else 0
    except Exception:
        _finish = 0
    bk = json.dumps({'id': str(bid), 'name': str(title), 'cover': str(cover or ''), 'finish': _finish}, ensure_ascii=False)
    bk = bk.replace('<', '\\u003c').replace('>', '\\u003e')  # 防止 </script> 截断
    fav_script = (f'<script>var __BK={bk};'
                  f'function favClick(){{toggleFav(__BK.id,__BK.name,__BK.cover,__BK.finish);}}'
                  f'</script>')
    # 对齐 fqapp detail_page：封面 + 作者/评分/分类/状态/字数 + 可展开简介
    _author_raw = str(info.get('author') or info.get('author_name') or '')
    _author = html.escape(_author_raw)
    _score = html.escape(str(info.get('score') or ''))
    _cat = html.escape(str(info.get('category') or ''))
    _words = html.escape(str(info.get('word_number') or ''))
    _tags = html.escape(str(info.get('tags') or ''))
    _status = '完结' if _finish == 1 else '连载'
    _abs = html.escape(str(info.get('abstract') or info.get('book_abstract_v2') or '暂无简介'))
    _metas = [x for x in [(_score + '分') if _score else '', _cat, _status,
                          (_words + '字') if _words else ''] if x]
    _cov = html.escape(str(cover or ''))
    _first = html.escape(str(title)[:1])
    info_card = (
        '<div class="bk-detail" style="display:flex;gap:14px;padding:14px;background:#fff;border-radius:12px;border:1px solid #EDE9E2;margin-bottom:12px;">'
        f'<div style="width:76px;height:104px;flex:0 0 76px;border-radius:8px;background:' + (f'url({_cov}) center/cover' if _cov else '#FA6725') + ';color:#fff;display:flex;align-items:center;justify-content:center;font-size:28px;font-weight:bold;">' + ('' if _cov else _first) + '</div>'
        '<div style="flex:1;min-width:0;">'
        f'<div style="font-size:18px;font-weight:bold;color:#262522;line-height:1.35;">{html.escape(str(title))}</div>'
        f'<div style="font-size:13px;color:#8A7E72;margin-top:6px;">' + (f'<a href="/search?q={urllib.parse.quote(_author_raw)}" style="color:#EF5038;">{_author} ›</a>' if _author else '作者未知') + '</div>'
        f'<div style="font-size:12px;color:#9A8E82;margin-top:6px;">' + ' · '.join(html.escape(x) for x in _metas) + '</div>'
        + (f'<div style="font-size:11px;color:#EF5038;margin-top:6px;">{_tags}</div>' if _tags else '')
        + '</div></div>'
        f'<div class="bk-abs" style="padding:12px 14px;background:#fff;border-radius:12px;border:1px solid #EDE9E2;margin-bottom:12px;font-size:13px;line-height:1.7;color:#6B625A;">'
        f'<div id="bkAbs" style="display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:3;overflow:hidden;">{_abs}</div>'
        '<a href="javascript:;" onclick="var e=document.getElementById(\'bkAbs\');var on=e.style.display===\'block\';e.style.display=on?\'\':\'block\';this.textContent=on?\'展开全部 ›\':\'收起 ‹\';" style="display:block;text-align:center;color:#EF5038;font-size:12px;margin-top:8px;">展开全部 ›</a></div>'
    )
    if pc:
        body = (info_card +
                f'<h2 class="pc-head">{html.escape(str(title))} · 共 {len(items)} 章</h2>'
                f'{fav_script}'
                f'<a class="pc-btn" href="javascript:;" onclick="favClick();return false;" id="favbtn">加入书架</a>'
                f'<a class="pc-btn red" href="/download/{bid}">下载全书 EPUB</a>'
                f'<div class="pc-grid" style="margin-top:20px">{"".join(rows)}</div>'
                f'<h2 class="pc-head" style="margin-top:24px">短评 · 书评</h2>'
                f'<div class="sr-wrap" id="srList"><div class="pc-none">加载短评…</div></div>'
                f'<script>renderFav(\'{bid}\');loadShortReviews(\'{bid}\');</script>')
        return pc_page(str(title), body, '', user)
    first_id = str(items[0].get('item_id', '')) if items else ''
    ids = [str(it.get('item_id', '')) for it in items if isinstance(it, dict) and str(it.get('item_id', ''))]
    resume = (f'<a class="nav" id="resumebtn" href="/read/{bid}/{first_id}" '
              f'style="background:#FA6725;display:none">继续阅读：上次读到 <b id="resumet"></b></a>'
              f'<script>(function(){{try{{var p=JSON.parse(localStorage.getItem("fy_prog")||"{{}}")["{bid}"];'
              f'if(p&&p.iid){{var a=document.getElementById("resumebtn");'
              f'a.href="/read/{bid}/"+p.iid;document.getElementById("resumet").textContent=p.t||"上次章节";'
              f'a.style.display="block";}}}}catch(e){{}}}})();</script>') if items else ''
    first_listen = str(items[0].get('item_id', '')) if items else ''
    # 章节分段：先渲染前 DIR_PER_PAGE 章，超长列表底部加载更多，省 4s 内存
    DIR_PER_PAGE = 20
    visible_ids = ids[:DIR_PER_PAGE]
    visible_rows = rows[:DIR_PER_PAGE]
    jumpbox = ''
    if items:
        _idjson = json.dumps(ids, ensure_ascii=False)
        jumpbox = (f'<div class="jumpbox" style="margin:10px 0 6px 0;display:-webkit-box;-webkit-box-align:center;">'
                   f'<span style="font-size:13px;color:#8A7E72;white-space:nowrap;">跳转第</span>'
                   f'<input type="text" id="jumpCh" placeholder="章号" style="width:46px;padding:5px 6px;margin:0 5px;font-size:13px;border:1px solid #EDE9E2;border-radius:8px;color:#262522;-webkit-appearance:none;">'
                   f'<span style="font-size:13px;color:#8A7E72;white-space:nowrap;">章</span>'
                   f'<a id="jumpGo" href="javascript:;" style="display:inline-block;background:#FA6725;color:#fff;padding:6px 14px;margin-left:8px;border-radius:8px;font-size:13px;font-weight:bold;">跳转</a>'
                   f'</div>'
                   f'<script>var __jumpIds={_idjson};document.getElementById(\'jumpGo\')&&(document.getElementById(\'jumpGo\').onclick=function(){{var v=document.getElementById(\'jumpCh\').value||0;var n=parseInt(v,10);if(!n||n<1||n>{len(ids)}){{fyToast(\'请输入 1~{len(ids)} 之间的章号\');return;}}location.href=\'/read/{bid}/\'+__jumpIds[n-1];}};document.getElementById(\'jumpCh\')&&(document.getElementById(\'jumpCh\').onkeydown=function(e){{if(e.keyCode===13){{document.getElementById(\'jumpGo\').click();}}}});</script>')
    dir_list = (f'<ul class="list" id="dirList" style="margin-top:12px">{"".join(visible_rows)}</ul>' if visible_rows else '<div class="empty">目录加载失败</div>')
    dir_more = ''
    if len(ids) > DIR_PER_PAGE:
        dir_more = (f'<div class="loadmore" id="dirMore">'
                    f'<a id="dirMoreBtn" href="javascript:;"><span class="spin"></span>点击加载更多章节</a></div>'
                    f'<script>var __dirStart={DIR_PER_PAGE};var __dirTotal={len(ids)};var __dirBid="{html.escape(str(bid))}";var __dirLoading=false;'
                    f'document.getElementById("dirMoreBtn").onclick=function(){{\n'
                    f'  if(__dirLoading)return;__dirLoading=true;'
                    f'  setMore("dirMore","<span class=spin></span>加载中…");'
                    f'  var x=new XMLHttpRequest();'
                    f'  x.open("GET","/api/bookdir?bid="+encodeURIComponent(__dirBid)+"&start="+__dirStart+"&count=20",true);'
                    f'  x.onreadystatechange=function(){{if(x.readyState!==4)return;'
                    f'  __dirLoading=false;'
                    f'  if(x.status!==200){{setMore("dirMore","<a href=javascript:; onclick=\'document.getElementById(\\\"dirMoreBtn\\\").click()\'>加载失败，点此重试</a>");return;}}'
                    f'  var box=document.getElementById("dirList");'
                    f'  var m=x.responseText.match(/<ul[^>]*>([\\s\\S]*?)<\\/ul>/);'
                    f'  if(m&&m[1]){{box.innerHTML+=m[1];}}'
                    f'  var mark=x.responseText.match(/data-hasmore="([01])"/);'
                    f'  __dirStart+=20;'
                    f'  if(!mark||mark[1]!=="1"||__dirStart>=__dirTotal){{setMore("dirMore","— 已经到底啦 —");}}'
                    f'  else{{setMore("dirMore","<a href=javascript:; onclick=\'document.getElementById(\\\"dirMoreBtn\\\").click()\'>点击加载更多章节</a>");}}'
                    f'}};x.send();}};</script>')
    body = (info_card
            + resume + fav_script + jumpbox +
            '<div class="btn-row">'
            f'<a class="nav" id="favbtn" href="javascript:;" onclick="favClick();return false;">加入书架</a>'
            f'<a class="nav" href="/listen/{bid}/{first_listen}" style="background:#FA6725">听书</a>'
            f'<a class="nav" href="/download/{bid}" style="background:#FA6725">下载 EPUB</a>'
            '</div>'
            f'<script>renderFav(\'{bid}\');</script>'
            + dir_list + dir_more
            + '<h2 style="font-size:16px;margin:20px 0 4px;padding:0 14px;color:#262522">短评 · 书评</h2>'
            + '<div class="sr-wrap" id="srList"><div class="pc-none">加载短评…</div></div>'
            + f'<script>loadShortReviews(\'{bid}\');</script>')
    return page(str(title) + ' - 枫阅', body, user=user)


def _chapter_title_fallback(bid, iid, default='正文'):
    """从目录接口兜底获取章节标题，避免阅读页显示'未命名'。"""
    try:
        dd = api(f'/api/v1/books/{bid}/directory') or {}
        items = _extract_items(dd)
        for it in items:
            if str(it.get('item_id', '')) == str(iid):
                t = it.get('title') or ''
                if t:
                    return t
    except Exception:
        pass
    return default


IMG_MARKER_RE = re.compile(r'^\[\[IMG:([^\]]+)\]\]$')


def fy_html_to_text(s):
    """正文 HTML 转纯文本段落，兼容 /chapters/{id}/novel 与 /toutiao。
    图片不再被丢弃：统一转成 [[IMG:url]] 行标记，供网页阅读与 EPUB/TXT 导出还原。"""
    s = s or ''
    imgs = []
    def _keep_img(m):
        u = html.unescape(m.group(1) or '').strip()
        if u.startswith('//'):
            u = 'https:' + u
        if u.startswith('http://') or u.startswith('https://'):
            imgs.append(u)
            return '\n[[IMG:%s]]\n' % u
        return ''
    s = re.sub(r'<img\b[^>]*?\bsrc\s*=\s*["\']([^"\']+)["\'][^>]*>', _keep_img, s, flags=re.I)
    s = re.sub(r'<header[\s\S]*?</header>', '', s, flags=re.I)
    s = re.sub(r'<br\s*/?>', '\n', s, flags=re.I)
    s = re.sub(r'</(p|div|header|article|h\d)>', '\n', s, flags=re.I)
    s = re.sub(r'<[^>]+>', '', s)
    s = html.unescape(s)
    lines = [l.strip() for l in s.splitlines()]
    return '\n'.join(l for l in lines if l).strip()


def fy_chapter_fallback(iid):
    """当 /api/v1/chapters/full 返回 500/空正文时，回落到单章 novel / toutiao。"""
    for ep in ('/api/v1/chapters/%s/novel' % iid, '/api/v1/chapters/%s/toutiao' % iid):
        try:
            d = api(ep, _timeout=4) or {}
            # api() 已剥离一层 data，两种形态都兼容
            data = d if 'content' in d else (d.get('data') or {})
            raw = data.get('content') or ''
            if not raw:
                continue
            title = html.unescape(str(data.get('title') or ''))
            m = re.search(r'<div class="tt-title">(.*?)</div>', raw, re.S)
            if m:
                t = fy_html_to_text(m.group(1))
                if t:
                    title = t
            return fy_html_to_text(raw), title
        except Exception:
            pass
    return '', ''


def read_chapter(bid, iid, user='', pc=False):
    d = api('/api/v1/chapters/full', book_id=bid, item_ids=iid) or {}
    infos = d.get('item_infos') or {}
    info = infos.get(str(iid)) or {}
    content = info.get('content', '')
    title = info.get('title') or ''
    if not content:
        content, fb_title = fy_chapter_fallback(iid)
        if not title:
            title = fb_title
    if not title:
        title = _chapter_title_fallback(bid, iid)
    if not title:
        title = '正文'
    # 段落加 data-pi 索引 + 段评气泡（服务端直接渲染已有段评数，点击段落/气泡展开）
    try:
        pcnts = {int(k): int(v) for k, v in _official_parac_counts(bid, iid).items()}
        for k, v in (fydb.get_chapter_comment_counts(bid, iid) or {}).items():
            pcnts[int(k)] = pcnts.get(int(k), 0) + int(v)
    except Exception:
        pcnts = {}
    def _para_html(i, raw):
        l = raw.strip()
        m = IMG_MARKER_RE.match(l)
        if m:
            u = html.escape(img_proxy_url(m.group(1)) or m.group(1), quote=True)
            return (f'<div class="ch-img"><img src="{u}" alt="正文插图" '
                    f'onclick="fyViewImg(this.src)" '
                    f'onerror="this.parentNode.style.display=\'none\'" /></div>')
        n = pcnts.get(i, 0)
        label = ('评 ' + (f'{n/10000:.1f}万' if n >= 10000 else str(n))) if n else '+ 段评'
        return (f'<p data-pi="{i}" onclick="openParaC(\'{bid}\',\'{iid}\',{i})">'
                f'{html.escape(l)}'
                f'<span class="pc-bubble{" on" if n else ""}" id="pb{i}">{label}</span></p>')
    paras = ''.join(_para_html(i, l) for i, l in enumerate(x for x in content.splitlines() if x.strip()))
    dd = api(f'/api/v1/books/{bid}/directory') or {}
    _ditems = _extract_items(dd)
    ids = [str(x.get('item_id', '')) for x in _ditems]
    _intro = ((dd.get('book_info') or {}).get('abstract') or '').strip()
    _intro_html = (f'<div class="bk-intro">简介：{html.escape(_intro[:140])}'
                   + ('…' if len(_intro) > 140 else '') + '</div>') if _intro else ''
    prev_link = next_link = ''
    if str(iid) in ids:
        i = ids.index(str(iid))
        if i > 0:
            prev_link = f'<a class="pc-btn" href="/read/{bid}/{ids[i-1]}">← 上一章</a>' if pc else f'<a class="nav" href="/read/{bid}/{ids[i-1]}">← 上一章</a>'
        if i < len(ids) - 1:
            next_link = f'<a class="pc-btn" href="/read/{bid}/{ids[i+1]}">下一章 →</a>' if pc else f'<a class="nav" href="/read/{bid}/{ids[i+1]}">下一章 →</a>'
    # 对齐 App/fqapp：阅读时自动预取后几章写入离线缓存 + 章末自动进入下一章
    _next_url = ''
    _ahead = []
    if str(iid) in ids:
        _pos = ids.index(str(iid))
        if _pos < len(ids) - 1:
            _next_url = f'/read/{bid}/{ids[_pos + 1]}'
        _ahead = [f'/read/{bid}/{ids[_pos + k]}' for k in (1, 2, 3) if _pos + k < len(ids)]
    _auto_js = (
        '<script>'
        'window.__fyNext=' + json.dumps(_next_url) + ';'
        'window.__fyAhead=' + json.dumps(_ahead) + ';'
        'window.__fyCur=' + json.dumps(str(iid)) + ';'
        'window.__fyBid=' + json.dumps(str(bid)) + ';'
        'function fyExtractBody(h){var s=h.indexOf(\'id="rbody">\');if(s<0)return "";s+=11;'
        'var e=h.indexOf(\'</div></div>\',s);if(e<0)return "";return h.substring(s,e);}'
        'function fySilentCache(bid,iid,t,body){try{var k="fy_offline";var o=JSON.parse(localStorage.getItem(k)||"{}");'
        'o[bid]=o[bid]||{};if(o[bid][iid])return false;'
        'if(Object.keys(o[bid]).length>=OFFLINE_MAX_PER_BOOK)return false;'
        'o[bid][iid]={t:t,b:body,at:Date.now(),auto:1};_offlineLruTrim();localStorage.setItem(k,JSON.stringify(o));return true;}catch(e){return false;}}'
        '(function(){'
        'var ahead=window.__fyAhead||[],bid=window.__fyBid;'
        'function prefetch(k){var u=ahead[k];if(!u)return;'
        'var id=u.split("/").pop();if(!id)return;'
        'try{var o=JSON.parse(localStorage.getItem("fy_offline")||"{}");'
        'if(o[bid]&&o[bid][id])return;'
        'if(o[bid]&&Object.keys(o[bid]).length>=OFFLINE_MAX_PER_BOOK)return;}catch(e){}'
        'var x=new XMLHttpRequest();x.open("GET",u,true);'
        'x.onreadystatechange=function(){if(x.readyState!==4||x.status!==200)return;'
        'var h=x.responseText;var b=fyExtractBody(h);if(!b)return;'
        'var m=h.match(/<h2[^>]*>([\\s\\S]*?)<\\/h2>/);var t=m?m[1]:"正文";fySilentCache(bid,id,t,b);};x.send();}'
        'setTimeout(function(){for(var k=0;k<3;k++)prefetch(k);},1500);'
        'var armed=false,nav=false;'
        'function endCheck(){if(nav||!armed||!window.__fyNext)return;'
        'if(localStorage.getItem("fy_turn")==="page")return;'
        'var d=document.documentElement;var y=(window.pageYOffset||d.scrollTop||0)+window.innerHeight;'
        'var h=Math.max(d.scrollHeight||0,document.body.scrollHeight||0);'
        'if(h-y<=90){nav=true;try{fyToast("已读完本章，正在进入下一章…");}catch(e){}'
        'setTimeout(function(){location.href=window.__fyNext;},900);}}'
        'window.addEventListener("scroll",function(){if((window.pageYOffset||document.documentElement.scrollTop||0)>30)armed=true;endCheck();},false);'
        '})();'
        '</script>')
    settings = ('<div class="readset"><div class="row"><span>字号</span><div class="btns">'
                '<a id="fs1" href="javascript:setFont(0)">小</a><a id="fs2" href="javascript:setFont(1)">中</a>'
                '<a id="fs3" href="javascript:setFont(2)">大</a><a id="fs4" href="javascript:setFont(3)">特大</a>'
                '<a id="fs5" href="javascript:setFont(4)">超大</a></div></div>'
                '<div class="row"><span>行距</span><div class="btns">'
                '<a id="ls1" href="javascript:setLine(0)">紧</a><a id="ls2" href="javascript:setLine(1)">适中</a>'
                '<a id="ls3" href="javascript:setLine(2)">宽</a></div></div>'
                '<div class="row"><span>背景</span><div class="btns">'
                '<a id="pagemode-normal" href="javascript:setPageMode(\'normal\')">白</a>'
                '<a id="pagemode-night" href="javascript:setPageMode(\'night\')">黑</a>'
                '<a id="pagemode-sepia" href="javascript:setPageMode(\'sepia\')">护眼</a>'
                '<a id="pagemode-green" href="javascript:setPageMode(\'green\')">绿</a></div></div>'
                '<div class="row"><span>翻页</span><div class="btns">'
                '<a id="ft-scroll" href="javascript:setTurnMode(\'scroll\')">滚动</a>'
                '<a id="ft-page" href="javascript:setTurnMode(\'page\')">左右翻页</a></div></div>'
                '<div class="row"><span>省电</span><div class="btns">'
                '<a id="psbtn" href="javascript:togglePowerSave()">关闭</a></div></div></div>')
    _jst = html.escape(str(title)).replace(chr(39), chr(92) + chr(39))
    js_hist = (f'<script>try{{var h=JSON.parse(localStorage.getItem("fy_hist")||"[]");'
               f'h=[{{bid:"{bid}",iid:"{iid}",t:"{_jst}",at:Date.now()}}]'
               f'.concat(h.filter(function(x){{return x.iid!="{iid}";}})).slice(0,50);'
               f'localStorage.setItem("fy_hist",JSON.stringify(h));'
               f'var p=JSON.parse(localStorage.getItem("fy_prog")||"{{}}");'
               f'var old=p["{bid}"]||{{}};'
               f'p["{bid}"]={{iid:"{iid}",t:"{_jst}",para:(old.iid=="{iid}"?old.para:0),at:Date.now()}};'
               f'localStorage.setItem("fy_prog",JSON.stringify(p));}}catch(e){{}}</script>')
    # 段落级进度：滚动时记录当前可见段落（节流，4s 省电）
    para_track = (
        '<script>'
        '(function(){var bid="' + str(bid) + '",iid="' + str(iid) + '";'
        'var ticking=false;'
        'function trackPara(){ticking=false;'
        'try{var body=document.getElementById("rbody");if(!body)return;'
        'var ps=body.getElementsByTagName("p");if(!ps.length)return;'
        'var top=window.pageYOffset||document.documentElement.scrollTop||0;'
        'var cur=0;for(var i=0;i<ps.length;i++){if(ps[i].offsetTop<=top+120)cur=i;else break;}'
        'var p=JSON.parse(localStorage.getItem("fy_prog")||"{}");'
        'var old=p[bid]||{};if(old.iid===iid&&old.para===cur)return;'
        'p[bid]={iid:iid,t:old.t||"",para:cur,at:Date.now()};'
        'localStorage.setItem("fy_prog",JSON.stringify(p));'
        '}catch(e){}}'
        'window.onscroll=function(){if(!ticking){ticking=true;setTimeout(trackPara,400);}};'
        '})();</script>')
    # 阅读时长统计（对齐 App：累计秒数 + 当日秒数，供 /stats 展示）
    read_time_js = (
        '<script>(function(){try{var d=new Date(),dk=d.getFullYear()+"-"+("0"+(d.getMonth()+1)).slice(-2)+"-"+("0"+d.getDate()).slice(-2);'
        'var k="fy_read_day_"+dk;setInterval(function(){'
        'localStorage.setItem("fy_read_sec",(parseInt(localStorage.getItem("fy_read_sec")||"0",10)||0)+1);'
        'localStorage.setItem(k,(parseInt(localStorage.getItem(k)||"0",10)||0)+1);},1000);'
        'window.onbeforeunload=function(){window.scrollTo(0,0);};}catch(e){}})();</script>')
    if pc:
        _pc_jump = (f'<a class="pc-btn" href="javascript:void(0)" onclick="window.location=\'/book/{bid}\'">目录(共{len(ids)}章)</a>'
                    if ids else '')
        body = (f'<h2 class="pc-head">{html.escape(str(title))}</h2>'
                f'<a class="pc-btn" href="/listen/{bid}/{iid}">听这一章</a>{_pc_jump}'
                f'{_intro_html}'
                f'<div class="pc-art"><div class="body" id="rbody">{paras or "<p>加载失败</p>"}</div></div>'
                f'{prev_link}{next_link}<a class="pc-btn gray" href="/book/{bid}">返回目录</a>'
                f'{settings}{js_hist}')
        return pc_page(str(title), body + _auto_js, '', user)
    cache_btn = (f'<a class="nav" id="cachebtn" href="javascript:void(0)" style="background:#FA6725" '
                 f'onclick="cacheChapter(\'{bid}\',\'{iid}\',\'{_jst}\',document.getElementById(\'rbody\').innerHTML);'
                 f'this.textContent=\'已缓存本章\';this.style.background=\'#7a8fa8\'">缓存本章（离线可看）</a>'
                 f'<a class="nav" id="cachebook" href="javascript:void(0)" style="background:#FA6725" '
                 f'onclick="cacheBook(\'{bid}\',{len(ids)});return false;">缓存全书（{len(ids)}章）</a>')
    para_panel = (
        '<div class="pc-mask" id="pcMask" onclick="closeParaC()"></div>'
        '<div class="pc-panel" id="pcPanel">'
        '<h3 id="pcTitle">段评</h3><div id="pcList"></div>'
        '<input type="text" class="pc-in" id="pcInput" placeholder="说点什么…">'
        '<input type="file" accept="image/*" id="pcFile" style="display:none" '
        'onchange="if(this.files&&this.files[0])postParaImg(this.files[0]);this.value=\'\'">'
        '<span class="pc-up" onclick="var f=document.getElementById(\'pcFile\');if(f)f.click()">＋ 配图段评</span>'
        '<input type="button" class="pc-send" value="发送段评" onclick="sendParaC()">'
        '</div>')
    last_id = str(ids[-1]) if ids else iid
    book_bar = (f'<a class="book-bar" href="/book/{bid}">'
                f'<span class="bb-name">《{html.escape(str(title))}》</span>'
                f'<span class="bb-go">查看书籍详情 ›</span></a>')
    # 跳到底部 / 最后一章按钮（章节列表超长时常用）
    to_bottom = (f'<a class="nav" href="/read/{bid}/{last_id}" style="background:#FA6725">跳到最后一章 ›</a>'
                 if len(ids) > 1 else '')
    _jump_links = ''.join(
        f'<a class="jump-item" href="/read/{bid}/{html.escape(str(x.get("item_id", "")))}">'
        f'{i + 1}. {html.escape(str(x.get("title") or "正文"))}</a>'
        for i, x in enumerate(_ditems[:80]))
    _jump_panel = (
        '<div class="pc-mask" id="jmask" onclick="toggleJump()"></div>'
        '<div class="pc-panel" id="jpanel" style="max-height:72%;overflow:auto;">'
        f'<h3>目录 · 共 {len(ids)} 章</h3>'
        '<div style="padding:8px 12px;border-bottom:1px solid #F0EDE7;">'
        '<input type="text" id="jnum" placeholder="输入章号快捷跳转" style="width:60%;padding:7px;border:1px solid #DDD5CB;border-radius:6px;font-size:13px;">'
        f'<input type="button" value="跳转" onclick="jumpToNum({len(ids)}, \'/read/{bid}/\')" '
        'style="padding:7px 14px;margin-left:6px;background:#FA6725;color:#fff;border:0;border-radius:6px;font-size:13px;">'
        '</div>'
        + _jump_links + '</div>')
    _jump_js = (
        '<script>function toggleJump(){var p=document.getElementById("jpanel"),m=document.getElementById("jmask");'
        'if(!p)return;var on=p.style.display==="block";p.style.display=on?"none":"block";'
        'm.style.display=on?"none":"block";}'
        'function jumpToNum(n,pre){var e=document.getElementById("jnum");if(!e)return;'
        'var k=parseInt(e.value,10);if(isNaN(k)||k<1||k>n){fyToast("请输入 1 - "+n+" 之间的章号");return;}'
        'var a=document.querySelectorAll("#jpanel a.jump-item");'
        'if(k-1<a.length&&a[k-1].href){location.href=a[k-1].href;return;}'
        'location.href=pre+"__N__".replace("__N__",window.__fyIds?window.__fyIds[k-1]:"");}'
        'window.__fyIds=' + json.dumps(ids[:400]) + ';</script>')
    rd_tool = (
        '<div class="rd-tool" id="rdTool">'
        f'<a href="/book/{bid}">' + ico('back', 18) + '<span>返回</span></a>'
        f'<a href="/listen/{bid}/{iid}">' + ico('music', 18) + '<span>听书</span></a>'
        '<a href="javascript:toggleJump()">' + ico('list', 18) + '<span>目录</span></a>'
        '<a href="javascript:toggleRdSet()">' + ico('settings', 18) + '<span>设置</span></a>'
        '</div>')
    rd_js = (
        '<script>function toggleRdSet(){var e=document.getElementById("readsetBox");'
        'if(e)e.style.display=e.style.display==="none"?"block":"none";}'
        '(function(){var t=document.getElementById("rdTool");'
        'if(!t)return;document.addEventListener("click",function(e){'
        'var n=e.target.tagName;if(n==="A"||n==="INPUT"||n==="BUTTON")return;'
        't.className=t.className.indexOf("show")>=0?"rd-tool":"rd-tool show";},false);})();</script>')
    body = (f'<div class="art"><h2>{html.escape(str(title))}</h2>'
            f'<div class="body" id="rbody">{paras or "<p>加载失败</p>"}</div></div>'
            f'<div style="margin:14px 0 6px;">{prev_link}{next_link}</div>'
            f'<div id="readsetBox" style="display:none;margin:12px 0;">{settings}</div>'
            f'{rd_tool}{js_hist}{para_track}{read_time_js}{para_panel}{_jump_panel}{_jump_js}{rd_js}')
    # 打开章节时，若有保存的段落进度且大于 0，自动滚动到上次读到的段落（iOS6 兼容纯 JS）
    _jump_script = ('<script>(function(){var p=JSON.parse(localStorage.getItem("fy_prog")||"{}")["'
                    + str(bid) + '"];if(p&&p.iid=="' + str(iid) + '"&&p.para>0){'
                    'var _b=document.getElementById("rbody");var _fn=function(){if(!_b){setTimeout(_fn,100);return;}'
                    'var _ps=_b.getElementsByTagName("p");if(_ps.length>p.para){window.scrollTo(0,_ps[p.para].offsetTop-60);window.removeEventListener("load",_fn);}'
                    'else{setTimeout(_fn,100);}};window.addEventListener("load",_fn,false);}})();</script>')
    body = body + _jump_script + _auto_js
    return page(str(title) + ' - 枫阅', body, user=user, immersive=True)


def shelf_page(user='', pc=False):
    """书架：服务端直接渲染云端收藏（iOS6 无 JS 也能看到书），本地 JS 再补充。"""
    # 服务端渲染云端书架（登录用户），保证 iOS6 首屏就有内容
    server_cards = '<div class="empty">书架还是空的<br>搜索小说后点「加入书架」即可收藏</div>'
    if user:
        cloud = load_shelf(user) or []
        if cloud:
            items_html = []
            for b in cloud:
                bid = str(b.get('id', ''))
                name = str(b.get('name', '未知'))
                cover = str(b.get('cover', '') or '')
                fin = '完结' if str(b.get('finish', '0')) == '1' else '连载'
                badge_bg = '#7a8fa8' if fin == '完结' else '#FA6725'
                covstyle = (f'background-image:url({html.escape(cover)});background-size:cover;background-position:center'
                            if cover else 'background:#FA6725')
                first = html.escape(name[:1]) if not cover else ''
                items_html.append(
                    f'<li><a href="/book/{html.escape(bid)}"><div class="bookcard">'
                    f'<div class="cover" style="{covstyle}">{first}'
                    f'<span class="upd-badge" style="background:{badge_bg}">{fin}</span></div>'
                    f'<div class="binfo"><div class="ttl">{html.escape(name)}</div>'
                    f'<div class="meta">点击进入目录 →</div></div></div></a></li>')
            server_cards = '<ul class="list">' + ''.join(items_html) + '</ul>'
        else:
            server_cards = '<div class="empty">书架还是空的<br>搜索小说后点「加入书架」即可收藏</div>'
    # 服务端内容放在 #shelf 里，JS 的 loadShelf 会覆盖它（用本地+云端合并结果）
    if pc:
        body = (f'<h2 class="pc-head">我的书架</h2>'
                f'<div id="shelf">{server_cards}</div>')
        return pc_page('书架 - 枫阅', body, 'shelf', user)
    refresh_btn = (f'<div style="margin:8px 0 4px 0;display:flex;-webkit-box-align:center;gap:6px;">'
                   f'<a class="nav" id="shelfRefresh" href="javascript:;" style="background:#FA6725;font-size:12px;padding:4px 10px;">刷新书架</a>'
                   f'<span style="font-size:12px;color:#8A7E72;">点击重新加载云端书架与本地书架</span>'
                   f'<script>document.getElementById("shelfRefresh")&&(document.getElementById("shelfRefresh").onclick=function(){{this.textContent="刷新中…";var x=new XMLHttpRequest();x.open("GET","/api/shelf?user='+urllib.parse.quote(user)+'&t="+new Date().getTime(),true);x.onreadystatechange=function(){{if(x.readyState===4){{this.textContent="刷新书架";if(typeof fetchShelf==="function")fetchShelf();else loadShelf();}}}};x.send();}});</script>'
                   f'</div>')
    body = f'{refresh_btn}<div id="shelf">{server_cards}</div>'
    return page('书架 - 枫阅', body, tab='shelf', user=user)


def history_page(user='', pc=False):
    script = ('<script>function loadHist(){var b=document.getElementById("hist");if(!b)return;'
              'var h=[];try{h=JSON.parse(localStorage.getItem("fy_hist")||"[]");}catch(e){}'
              'if(!h.length){b.innerHTML="<div class=empty>还没有阅读记录</div>";return;}'
              'var s="<ul class=list>";for(var i=0;i<h.length&&i<30;i++){s+="<li><a href=/read/"+h[i].bid+"/"+h[i].iid+">'
              '<div class=ttl>"+h[i].t+"</div><div class=meta>继续阅读 →</div></a></li>";}b.innerHTML=s+"</ul>";}loadHist();</script>')
    if pc:
        body = f'<h2 class="pc-head">阅读历史</h2><div id="hist"></div>{script}'
        return pc_page('阅读历史 - 枫阅', body, 'history', user)
    body = f'<div class="section-title">最近阅读</div><div id="hist"></div>{script}'
    return page('阅读历史 - 枫阅', body, tab='app', user=user)


def stats_page(user='', pc=False):
    """阅读统计（对齐 fqapp reading_statistics_page）：本地时长/在读/历史/常读榜。"""
    body = (
        '<div class="settings-box"><div class="set-group"><div class="set-title">阅读概览</div>'
        '<div class="readset">'
        '<div class="row"><span>累计阅读时长</span><div class="btns"><a class="sel" id="stDur">--</a></div></div>'
        '<div class="row"><span>今日阅读</span><div class="btns"><a class="sel" id="stToday">--</a></div></div>'
        '<div class="row"><span>在读进度</span><div class="btns"><a class="sel" id="stProg">--</a></div></div>'
        '<div class="row"><span>阅读记录</span><div class="btns"><a class="sel" id="stHist">--</a></div></div>'
        '</div></div>'
        '<div class="set-group"><div class="set-title">常读 TOP 5</div>'
        '<div class="readset" id="stTop">加载中…</div></div></div>'
        '<script>(function(){'
        'var sec=parseInt(localStorage.getItem("fy_read_sec")||"0",10)||0;'
        'var mins=Math.floor(sec/60),dur=mins>=60?(Math.floor(mins/60)+" 小时 "+(mins%60)+" 分"):(mins+" 分钟");'
        'document.getElementById("stDur").textContent=dur;'
        'var d=new Date(),dk=d.getFullYear()+"-"+("0"+(d.getMonth()+1)).slice(-2)+"-"+("0"+d.getDate()).slice(-2);'
        'document.getElementById("stToday").textContent=Math.floor((parseInt(localStorage.getItem("fy_read_day_"+dk)||"0",10)||0)/60)+" 分钟";'
        'var prog={};try{prog=JSON.parse(localStorage.getItem("fy_prog")||"{}");}catch(e){}'
        'var hist=[];try{hist=JSON.parse(localStorage.getItem("fy_hist")||"[]");}catch(e){}'
        'document.getElementById("stProg").textContent=Object.keys(prog).length+" 本";'
        'document.getElementById("stHist").textContent=hist.length+" 本";'
        'var cnt={},nm={};for(var i=0;i<hist.length;i++){var b=hist[i].bid||"";if(!b)continue;'
        'cnt[b]=(cnt[b]||0)+1;nm[b]=hist[i].t||hist[i].name||"未知书";}'
        'var ks=[];for(var k in cnt)ks.push(k);ks.sort(function(a,b){return cnt[b]-cnt[a];});'
        'var box=document.getElementById("stTop");if(!ks.length){box.textContent="暂无阅读记录，去书城看看";return;}'
        'var h="";for(var j=0;j<Math.min(5,ks.length);j++){var id=ks[j];'
        'h+=\'<div class="row"><span>\'+(j+1)+". "+nm[id]+\'</span><div class="btns"><a href="/book/\'+id+\'">\'+cnt[id]+\' 次 ›</a></div></div>\';}'
        'box.innerHTML=h;})();</script>'
    )
    return page('阅读统计 - 枫阅', body, user=user, pc=pc)


def comic_data(query='漫', offset=0, count=16):
    """漫画频道数据：搜索接口 tab_type=8（fqapp 漫画 tab）。"""
    q = urllib.parse.quote(query or '漫')
    try:
        d = api(f'/api/v1/search?query={q}&offset={offset}&tab_type=8&count={count}') or {}
    except Exception:
        return {'books': [], 'next_offset': offset, 'has_more': False}
    data = d.get('data', d)
    tabs = (data.get('data') or data).get('search_tabs', []) or []
    books, has_more, next_offset = [], False, offset
    for t in tabs:
        if str(t.get('tab_type')) == '8':
            has_more = bool(t.get('has_more'))
            next_offset = int(t.get('next_offset') or (offset + count))
            for i, item in enumerate(t.get('data') or []):
                bd = (item.get('book_data') or [{}])[0]
                if not bd or not bd.get('book_id'):
                    continue
                color = bd.get('color_dominate') or COVER_COLORS[(offset + i) % len(COVER_COLORS)]
                books.append(_book_card_data(bd, color))
            break
    return {'books': books, 'next_offset': next_offset, 'has_more': has_more}


def _comic_card(b, pc=False):
    bid = html.escape(str(b.get('id', '')))
    cover = html.escape(str(b.get('cover', '')))
    color = html.escape(str(b.get('color') or COVER_COLORS[0]))
    name = html.escape(str(b.get('name', '')))
    author = html.escape(str(b.get('author', '')))
    abstract = html.escape(str(b.get('abstract', '')))
    cs = (f'background-image:url({cover});background-size:cover;background-position:center'
          if cover else f'background:{color}')
    first = '' if cover else html.escape(str(b.get('name', ''))[:1])
    if pc:
        return (f'<a class="pc-card" href="/comic/read/{bid}">'
                f'<div class="pc-cover" style="{cs}">{first}</div>'
                f'<div class="t">{name}</div><div class="m">{author}</div></a>')
    return (f'<a class="feed" href="/comic/read/{bid}">'
            f'<div class="fcov" style="{cs}">{first}</div>'
            f'<div class="fbody"><div class="frow1"><span class="fname">{name}</span></div>'
            f'<div class="fauthor">{author}</div><div class="fabs">{abstract}</div></div></a>')


def comic_page(user='', pc=False, q='', offset=0):
    """漫画频道（对齐 fqapp 漫画分类）：搜索 + 真正的无限滚动加载。"""
    res = comic_data(q, offset, 16)
    books = res['books']
    cards = ''.join(_comic_card(b, pc) for b in books)
    grid_id = 'cmGrid' if pc else 'cmList'
    grid_cls = 'pc-grid' if pc else ''
    more_txt = ('— 已经到底啦 —' if not res['has_more']
                else '<a href="javascript:;" onclick="loadComicMore()">上拉加载更多</a>')
    cm_tpl = """<script>
var CM_Q=__Q__,CM_OFF=__OFF__,CM_LOADING=false,CM_DONE=__DONE__;
function cmCardHTML(b){
  var cov=b.cover||"",name=String(b.name||""),auth=b.author||"",abs=b.abstract||"";
  var cs=cov?("background-image:url("+cov+");background-size:cover;background-position:center"):("background:"+(b.color||"#FA6725"));
  var first=cov?"":esc(name.charAt(0));
  return __CARD__;
}
function setCMMore(h){var m=document.getElementById("cmMore");if(m)m.innerHTML=h;}
function loadComicMore(){
  if(CM_LOADING||CM_DONE)return;
  var box=document.getElementById("__GRID__");if(!box)return;
  CM_LOADING=true;setCMMore("<span class=spin></span>加载中…");
  var x=new XMLHttpRequest();
  x.onreadystatechange=function(){
    if(x.readyState!==4)return;CM_LOADING=false;
    if(x.status!==200){setCMMore('<a href="javascript:;" onclick="loadComicMore()">加载失败，点此重试</a>');return;}
    try{
      var j=JSON.parse(x.responseText),bs=j.books||[];
      for(var i=0;i<bs.length;i++)box.innerHTML+=cmCardHTML(bs[i]);
      CM_OFF=j.next_offset;CM_DONE=!j.has_more||bs.length===0;
      setCMMore(CM_DONE?"— 已经到底啦 —":'<a href="javascript:;" onclick="loadComicMore()">上拉加载更多</a>');
    }catch(e){setCMMore('<a href="javascript:;" onclick="loadComicMore()">加载失败，点此重试</a>');}
  };
  x.open("GET","/api/comic?q="+encodeURIComponent(CM_Q)+"&offset="+CM_OFF,true);x.send();
}
function cmScrollCheck(){
  var m=document.getElementById("cmMore");if(!m)return;
  var r=m.getBoundingClientRect();
  if(r.top<(window.innerHeight||480)+200)loadComicMore();
}
if(window.addEventListener){window.addEventListener("scroll",cmScrollCheck,false);document.addEventListener("scroll",cmScrollCheck,true);}
window.onscroll=cmScrollCheck;setTimeout(cmScrollCheck,300);
</script>"""
    card_js = (
        "'<a class=\\\"pc-card\\\" href=\\\"/comic/read/'+esc(b.id)+'\\\">' + "
        "'<div class=\\\"pc-cover\\\" style=\\\"'+cs+'\\\">'+first+'</div>' + "
        "'<div class=\\\"t\\\">'+esc(name)+'</div><div class=\\\"m\\\">'+esc(auth)+'</div></a>'"
        if pc else
        "'<a class=\\\"feed\\\" href=\\\"/comic/read/'+esc(b.id)+'\\\">' + "
        "'<div class=\\\"fcov\\\" style=\\\"'+cs+'\\\">'+first+'</div>' + "
        "'<div class=\\\"fbody\\\"><div class=\\\"frow1\\\"><span class=\\\"fname\\\">'+esc(name)+'</span></div>' + "
        "'<div class=\\\"fauthor\\\">'+esc(auth)+'</div><div class=\\\"fabs\\\">'+esc(abs)+'</div></div></a>'"
    )
    cm_js = (cm_tpl.replace('__Q__', json.dumps(q, ensure_ascii=False))
             .replace('__OFF__', str(int(res['next_offset'])))
             .replace('__DONE__', 'true' if not res['has_more'] else 'false')
             .replace('__GRID__', grid_id)
             .replace('__CARD__', card_js))
    if pc:
        body = (f'<h2 class="pc-head">漫画频道</h2>'
                f'<form class="search" action="/comic" method="get">'
                f'<input type="text" name="q" value="{html.escape(q)}" placeholder="搜索漫画（留空看频道推荐）">'
                f'<input type="submit" value="搜索"></form>'
                f'<div class="{grid_cls}" id="{grid_id}">{cards or "<div class=empty>暂无漫画结果，请换个关键词</div>"}</div>'
                f'<div class="loadmore" id="cmMore">{more_txt}</div>{cm_js}')
    else:
        body = (f'<div class="section-title">漫画频道</div>'
                f'<form class="search" action="/comic" method="get">'
                f'<input type="text" name="q" value="{html.escape(q)}" placeholder="搜索漫画（留空看频道推荐）">'
                f'<input type="submit" value="搜索"></form>'
                f'<div id="{grid_id}">{cards or "<div class=empty>暂无漫画结果，请换个关键词</div>"}</div>'
                f'<div class="loadmore" id="cmMore">{more_txt}</div>{cm_js}')
    return page('漫画 - 枫阅', body, user=user, pc=pc)


def comic_reader_page(bid='', iid='', user='', pc=False):
    """漫画阅读页（对齐 fqapp comic_reader_page）：纵向连续大图 + 无限接下一章。"""
    if not iid and bid:
        try:
            dd = api(f'/api/v1/books/{bid}/directory') or {}
            its = _extract_items(dd)
            if its:
                iid = str(its[0].get('item_id', ''))
        except Exception:
            pass
    urls = []
    if iid:
        # 后端 /api/v1/manga 可用时直接用；不可用时用章节 novel 的 picInfos 本机解密兜底
        for u in comic_backend_images(iid, bid):
            urls.append(u if u.startswith('http') else (u if u.startswith('/') else '/' + u))
        if not urls:
            urls = comic_chapter_images(iid, bid)
    body = (
        '<div class="cm-bar"><a href="javascript:goBackOrHome()">‹ 返回</a>'
        '<span>漫画阅读</span><a id="cmDir" href="javascript:;" onclick="cmToggleDir()">目录</a></div>'
        '<div class="cm-pages" id="cmPages">')
    if urls:
        for u in urls:
            body += f'<img class="cm-img" src="{html.escape(u)}" alt="">'
    else:
        body += '<div class="bk-intro">本章暂无可显示图片</div>'
    body += (
        '</div><div id="cmEnd" style="text-align:center;padding:16px 10px 24px;color:#8A6A52;font-size:13px;cursor:pointer;">上拉自动加载下一话'
        '<div id="cmBar" style="display:none;height:4px;margin:8px auto 0;max-width:260px;background:#EDE9E2;border-radius:2px;overflow:hidden;">'
        '<div id="cmFill" style="width:8%;height:100%;background:#FA6725;"></div></div></div>'
        '<div class="cm-dir" id="cmDirBox" style="display:none">章节加载中…</div>'
        '<style>'
        '.cm-bar{position:fixed;top:0;left:0;right:0;height:44px;background:#FFFFFF;border-bottom:1px solid #EDE9E2;'
        'display:-webkit-box;-webkit-box-align:center;-webkit-box-pack:justify;padding:0 12px;z-index:20;font-size:14px;}'
        '.cm-bar a{color:#FA6725;text-decoration:none;}.cm-bar span{color:#292724;font-weight:700;}'
        '.cm-pages{padding:44px 0 0;} .cm-img{display:block;width:100%;height:auto;}'
        '.cm-dir{position:fixed;top:44px;left:0;right:0;bottom:0;background:#FAF9F6;overflow:auto;z-index:19;padding:10px;}'
        '.cm-dir a{display:block;padding:10px 8px;border-bottom:1px solid #EDE9E2;color:#292724;text-decoration:none;font-size:14px;}'
        '</style>'
        '<script>(function(){var bid=' + json.dumps(bid) + ',cid=' + json.dumps(iid) + ';'
        'window.cmToggleDir=function(){var b=document.getElementById("cmDirBox");'
        'b.style.display=b.style.display=="none"?"block":"none";'
        'if(b.style.display=="block"&&b.innerHTML.indexOf("章节加载中")>=0){'
        'var x=new XMLHttpRequest();x.open("GET","/api/dir?bid="+encodeURIComponent(bid),true);'
        'x.onreadystatechange=function(){if(x.readyState!=4)return;'
        'try{var j=JSON.parse(x.responseText),h="";var cs=j.items||[];'
        'for(var i=0;i<cs.length;i++){h+=\'<a href="/comic/read/\'+bid+"/"+cs[i].iid+\'">\'+cs[i].title+\'</a>\';}'
        'b.innerHTML=h||"暂无目录";}catch(e){b.innerHTML="目录加载失败";}};x.send();}};'
        '})();</script>'
        '<script>(function(){var bid=' + json.dumps(bid) + ',cid=' + json.dumps(iid) + ';'
        'var items=[],idx=-1,busy=false,done=false;'
        'var end=document.getElementById("cmEnd"),pages=document.getElementById("cmPages");'
        'var cmBar=document.getElementById("cmBar"),cmFill=document.getElementById("cmFill"),cmTimer=null;'
        'function cmProg(p){cmFill.style.width=Math.max(4,Math.min(100,p))+"%";}'
        'function cmProgStart(){cmBar.style.display="block";cmProg(8);if(cmTimer)clearInterval(cmTimer);'
        'cmTimer=setInterval(function(){var w=parseFloat(cmFill.style.width)||8;cmProg(w>86?12:w+3);},250);}'
        'function cmProgStop(){if(cmTimer){clearInterval(cmTimer);cmTimer=null;}cmBar.style.display="none";}'
        'function loadDir(cb){if(items.length){cb();return;}'
        'var x=new XMLHttpRequest();x.open("GET","/api/dir?bid="+encodeURIComponent(bid),true);'
        'x.onreadystatechange=function(){if(x.readyState!=4)return;try{var j=JSON.parse(x.responseText);items=(j&&j.items)||[];}catch(e){items=[];}'
        'for(var i=0;i<items.length;i++){if(String(items[i].iid)===String(cid)){idx=i;break;}}cb();};x.send();}'
        'function cmNext(){if(busy||done)return;busy=true;end.textContent="正在加载下一话…";cmProgStart();'
        'loadDir(function(){if(idx<0||idx+1>=items.length){done=true;busy=false;cmProgStop();end.textContent="已是最新一话";return;}'
        'var ni=items[idx+1];var x=new XMLHttpRequest();'
        'x.open("GET","/api/v1/manga/"+encodeURIComponent(ni.iid)+"?book_id="+encodeURIComponent(bid),true);'
        'x.onreadystatechange=function(){if(x.readyState!=4)return;busy=false;'
        'try{var j=JSON.parse(x.responseText);var imgs=(j&&j.data&&j.data.images)||[];'
        'if(!imgs.length){cmProgStop();end.textContent="加载失败，点击重试";return;}'
        'var d=document.documentElement||document.body;var near=(d.scrollTop+d.clientHeight>=d.scrollHeight-600);'
        'var total=imgs.length,finished=0,first=null;'
        'end.textContent="正在加载图片 0/"+total+"…";cmProg(10);'
        'function step(){finished++;cmProg(10+90*finished/total);'
        'end.textContent="正在加载图片 "+finished+"/"+total+"…";'
        'if(finished>=total){cmProgStop();end.textContent="上拉自动加载下一话";}}'
        'for(var k=0;k<imgs.length;k++){var im=new Image();im.className="cm-img";im.src=imgs[k];im.alt="";'
        'im.onload=step;im.onerror=step;if(!first)first=im;pages.appendChild(im);}'
        'idx++;cid=ni.iid;'
        'if(near&&first){try{window.scrollTo(0,first.offsetTop-44);}catch(e){}}'
        '}catch(e){cmProgStop();end.textContent="加载失败，点击重试";}};x.send();});}'
        'end.onclick=function(){if(!busy&&end.textContent.indexOf("失败")>=0)cmNext();};'
        'window.addEventListener("scroll",function(){if(done||busy)return;var d=document.documentElement||document.body;'
        'if(d.scrollTop+d.clientHeight>=d.scrollHeight-500)cmNext();},false);'
        '})();</script>'
    )
    return page('漫画阅读 - 枫阅', body, user=user, pc=pc, immersive=True)


def category_page(user='', pc=False):
    """分类页（对齐 fqapp category_page）：热门标签 + 分类直达搜索。"""
    cats = ['玄幻', '都市', '言情', '悬疑', '历史', '科幻', '仙侠', '奇幻',
            '校园', '轻小说', '职场', '军事', '完结', '爽文', '系统', '重生']
    chips = ''.join(
        f'<a class="cat-chip" href="/search?q={urllib.parse.quote(c)}">{html.escape(c)}</a>'
        for c in cats)
    body = (f'<div class="settings-box"><div class="set-group"><div class="set-title">热门分类</div>'
            f'<div class="cat-grid">{chips}</div></div></div>'
            '<style>.cat-grid{padding:8px 4px 2px;font-size:0;}'
            '.cat-chip{display:inline-block;margin:5px;padding:9px 14px;border-radius:16px;'
            'background:#FAF9F6;border:1px solid #E5E2DC;color:#292724;font-size:14px;text-decoration:none;}'
            '.cat-chip:active{background:#FA6725;color:#fff;border-color:#FA6725;}</style>')
    return page('分类 - 枫阅', body, user=user, pc=pc)


def settings_page(user='', pc=False):
    """阅读设置页：分组+紧凑布局，避免单列过长；把相关项合并成行。"""
    acct_label = html.escape(user) if user else '未登录'
    panel = (f'<div class="settings-box">'
             '<div class="set-group"><div class="set-title">阅读偏好</div>'
             '<div class="readset">'
             '<div class="row"><span>字号</span><div class="btns">'
             '<a id="fs1" href="javascript:setFont(0)">小</a><a id="fs2" href="javascript:setFont(1)">中</a>'
             '<a id="fs3" href="javascript:setFont(2)">大</a><a id="fs4" href="javascript:setFont(3)">特大</a>'
             '<a id="fs5" href="javascript:setFont(4)">超大</a></div></div>'
             '<div class="row"><span>行距</span><div class="btns">'
             '<a id="ls1" href="javascript:setLine(0)">紧</a><a id="ls2" href="javascript:setLine(1)">适中</a>'
             '<a id="ls3" href="javascript:setLine(2)">宽</a></div></div>'
            '<div class="row"><span>模式</span><div class="btns">'
            '<a id="pmm-normal" href="javascript:setPageMode(\'normal\')">默认</a>'
            '<a id="pmm-night" href="javascript:setPageMode(\'night\')">夜间</a>'
            '<a id="pmm-sepia" href="javascript:setPageMode(\'sepia\')">护眼</a>'
            '<a id="pmm-green" href="javascript:setPageMode(\'green\')">绿色</a></div></div>'
            '<div class="row"><span>省电</span><div class="btns">'
            '<a id="psbtn" href="javascript:togglePowerSave()">关闭</a></div></div>'
            '</div></div>'
             '<div class="set-group"><div class="set-title">阅读背景</div>'
             '<div class="pm-grid">'
             '<a id="pm-normal" href="javascript:setPageMode(\'normal\')"><span class="pm-sw" style="background:#F4F3EF"></span>默认</a>'
             '<a id="pm-night" href="javascript:setPageMode(\'night\')"><span class="pm-sw" style="background:#1c1a18"></span>夜间</a>'
             '<a id="pm-sepia" href="javascript:setPageMode(\'sepia\')"><span class="pm-sw" style="background:#F5E6C8"></span>护眼</a>'
             '<a id="pm-green" href="javascript:setPageMode(\'green\')"><span class="pm-sw" style="background:#D8E8D0"></span>绿色</a>'
             '</div></div>'
             '<div class="set-group"><div class="set-title">API 模式与账号</div>'
             '<div class="bk-intro" style="margin:0 0 8px 0;">'
             '<b>官方直连（默认）</b>：直连官方服务，不经过第三方代理；账号体系与云同步默认禁用，不收集用户信息。'
             '<b>自建代理</b>：仅适用于用户自行搭建的私有服务。'
             '<br><b>账号说明</b>：账号功能默认关闭，所有书架、进度与备份均保存在本机。'
             '</div></div>'
             '<div class="set-group"><div class="set-title">账号与设备</div>'
             '<div class="readset">'
             '<div class="row"><span>登录状态</span><div class="btns">'
             '<a id="acctbtn" href="javascript:toggleAcct()">__ACCT__</a></div></div>'
             '<div class="row"><span>追更更新</span><div class="btns">'
             '<a id="updbtn" href="javascript:checkUpdate()">检查更新</a>'
             '<span id="updmsg" style="font-size:12px;color:#8A6A52;"></span></div></div>'
             '</div></div>'
             '<div class="set-group"><div class="set-title">游戏</div>'
             '<div class="readset">'
             '<div class="row"><span>元气地牢</span><div class="btns">'
             '<a href="/game">网页版试玩</a>'
             '<a href="/install#game">在线安装</a>'
             '<a href="/ipa/SoulDungeon-v1.0.2.ipa">下载 IPA</a></div></div>'
             '<div class="bk-intro" style="margin:8px 0 0 0;">复刻元气骑士的像素地牢射击：5 名英雄、18 把六档武器、随机关卡与 Boss 弹幕，支持双拇指操作；网页版无需安装，原生版支持离线存档。</div>'
             '</div></div>'
             '<div class="set-group"><div class="set-title">关于</div>'
             '<div class="readset"><div class="row"><span>版本</span><div class="btns">'
             '<a class="sel">枫阅 v0.8.81</a></div></div></div></div>'
             '<script>'
             'function togglePowerSave(){var b=document.getElementById("psbtn");'
             'var on=b.textContent==="开启";b.textContent=on?"关闭":"开启";'
             'b.className=on?"":"sel";'
             'localStorage.setItem("fy_powersave",on?"0":"1");'
             'fyToast(on?"已关闭省电模式":"已开启省电模式：黑白主题，无动画，纯文本阅读");}'
             'function toggleAcct(){var b=document.getElementById("acctbtn");'
             'if(b.textContent==="未登录"){location.href="/login";}'
             'else{b.textContent="未登录";localStorage.removeItem("fy_user");location.reload();}}'
             'function checkUpdate(){var b=document.getElementById("updbtn");var m=document.getElementById("updmsg");'
             'b.textContent="检查中...";'
             'var x=new XMLHttpRequest();'
             'x.onreadystatechange=function(){if(x.readyState!==4)return;'
             'if(x.status!==200){m.textContent="检查失败";b.textContent="检查更新";return;}'
             'try{var j=JSON.parse(x.responseText);'
             'if(j.code===0){m.textContent=j.msg||"已是最新版本";b.textContent="检查更新";'
             'if(j.new_version){m.textContent="有新版本："+j.new_version+" · 点安装页更新";}}'
             'else{m.textContent="检查失败";b.textContent="检查更新";}}'
             'catch(e){m.textContent="检查失败";b.textContent="检查更新";}};'
             'x.open("GET","/api/update?t="+new Date().getTime(),true);x.send();}'
             '</script></div>')
    panel = panel.replace('__ACCT__', acct_label)
    # 初始化高亮当前阅读背景模式
    panel += ('<script>(function(){var pm=localStorage.getItem("fy_pagemode")||"normal";'
              'var e=document.getElementById("pm-"+pm);if(e)e.className="sel";var e2=document.getElementById("pmm-"+pm);if(e2)e2.className="sel";})();</script>')
    if pc:
        cats = [('阅读偏好', '阅读偏好 / 背景 / 省电'), ('账号与设备', '登录 / 追更更新'),
                ('关于', '版本与兼容说明')]
        menu = ''.join(f'<a class="pc-set-item" href="#setg{i}"><b>{t}</b><span>{sub}</span></a>'
                       for i, (t, sub) in enumerate(cats))
        panel = panel.replace('<div class="set-group">', '<div class="set-group" id="setg0">', 1)
        # 给后续分组依次编号
        idx = [1]
        def tag_group(m):
            k = idx[0]; idx[0] += 1
            return f'<div class="set-group" id="setg{k}">'
        import re as _re
        panel = _re.sub(r'<div class="set-group">', tag_group, panel)
        body = (f'<div class="pc-settings"><nav class="pc-set-menu">{menu}</nav>'
                f'<div class="pc-set-body"><h2 class="pc-head">阅读设置</h2>{panel}</div></div>')
        return pc_page('阅读设置 - 枫阅', body, 'settings', user)
    return page('阅读设置 - 枫阅', panel, tab='app', user=user)


def _mrow(href, icon, name, sub=''):
    """fqapp 风格我的页：一行功能项（图标 + 名称 + 副说明 + 箭头）。"""
    sub_html = f'<div class="mr-sub">{html.escape(sub)}</div>' if sub else ''
    return (f'<a class="m-row" href="{href}">'
            f'<span class="mr-ico">{icon}</span>'
            f'<span class="mr-txt"><span class="mr-name">{html.escape(name)}</span>{sub_html}</span>'
            f'<span class="mr-arrow">›</span></a>')


def app_page(user=''):
    # fqapp 风格 MinePage：用户卡 + 纵向分组列表，所有项都能看到
    if user:
        acct = (f'<div class="m-user"><div class="m-avatar">{html.escape(user[:1])}</div>'
                f'<div class="m-uname">{html.escape(user)}</div>'
                f'<a class="m-logout" href="/logout">退出登录</a></div>')
    else:
        acct = ('<div class="m-user"><div class="m-avatar">阅</div>'
                '<div class="m-uname">未登录</div>'
                '<a class="m-login" href="/login">登录 / 注册</a></div>')

    g_read = ''.join([
        _mrow('/shelf', '书', '我的书架', '已收藏的小说'),
        _mrow('/history', '史', '阅读历史', '最近读过'),
        _mrow('/stats', '统', '阅读统计', '时长 / 藏书 / 常读榜'),
        _mrow('/category', '类', '全部分类', '按分类找书'),
        _mrow('/comic', '漫', '漫画频道', '漫画搜索与阅读'),
        _mrow('/game', '游', '元气地牢', '肉鸽射击小游戏'),
        _mrow('/offline', '存', '离线缓存', '断网也能读'),
        _mrow('/settings', '设', '阅读设置', '字号 / 行距 / 夜间 / 省电'),
    ])
    g_install = ''.join([
        _mrow('/install', '装', '安装枫阅 IPA', 'iPhone / iPad 原生版'),
        _mrow('/install-special', '柿', '安装洋柿子小说', 'iPhone / iPad 原生版'),
        _mrow('/install#game', '游', '安装元气地牢（游戏）', '复刻元气骑士 · IPA / 网页试玩'),
        _mrow('/fengxin', '信', '枫信 · QQ 机器人聊天', '机器人转达 / 好友原生聊天'),
        _mrow('/installqq', '息', '安装 QQ 第三方客户端', 'OneBot / neronet 登录 QQ'),
        _mrow('/installremote', '链', '远程安装 IPA', '粘贴直链一键装'),
        _mrow('/browsers', '网', 'iOS6 浏览器', 'PP 浏览器 / Mercury'),
    ])
    g_about = ''.join([
        _mrow('/messages', '息', '消息中心', '反馈问题 / 联系编译 agent'),
        _mrow('/feedback', '馈', '意见反馈', '提交一条反馈'),
        _mrow('/listenhelp', '听', '听书说明', '番茄真人音色'),
        _mrow('/dlhelp', '存', '下载说明', 'EPUB / TXT 导出'),
        _mrow('/about', '关', '关于枫阅', '版本与合规说明'),
    ])
    body = (acct
            + '<div class="section-title">阅读</div>' + f'<div class="m-group">{g_read}</div>'
            + '<div class="section-title">设备安装</div>' + f'<div class="m-group">{g_install}</div>'
            + '<div class="section-title">其他</div>' + f'<div class="m-group">{g_about}</div>'
            + '<div class="copyright">'
            + '<h3 style="font-size:15px;margin:0 0 6px;color:#262522;">应用介绍</h3>'
            + '<div style="font-size:13px;color:#6A5C52;line-height:1.7;">'
            + '枫阅是一款面向小说阅读场景的第三方客户端，主要围绕番茄小说内容提供移动端阅读入口。应用定位为概念验证，整体设计以轻量、简洁为主，方便读者在手机上集中浏览和阅读小说内容，适合希望体验第三方小说客户端的用户。它不作复杂扩展，重点放在基础阅读体验上，对喜欢网络文学、习惯使用轻量阅读工具的人群较为友好。应用默认直连官方接口，账号与云同步默认关闭，可在官方接口限频时按需开启体验优化。</div>'
            + '</div>'
            + '<div class="mtip">iPhone4s 用 Safari 打开 →「分享」→「添加到主屏幕」，即可全屏使用。</div>')
    return page('枫阅 · 我的', body, tab='app', user=user, show_userbar=False)


def simple_page(title, heading, paras, user='', pc=False, tab='app'):
    if pc:
        body = f'<h2 class="pc-head">{heading}</h2><div class="pc-art">' + ''.join(f'<p>{p}</p>' for p in paras) + '</div>'
        return pc_page(title, body, tab, user)
    body = f'<div class="art"><h2>{heading}</h2><div class="body" style="text-indent:0;font-size:14px">' + ''.join(f'<p>{p}</p>' for p in paras) + '</div></div>'
    return page(title, body, tab=tab, user=user)


def feedback_page(user='', pc=False):
    """用户反馈页：提交错误报告文字。"""
    form = (f'<form method="post" action="/api/feedback" class="{"pc-form" if pc else ""}">'
            '<textarea class="field" name="text" placeholder="请描述遇到的问题或建议（越详细越好，方便我们定位）" rows="6"></textarea>'
            '<input type="submit" value="提交反馈" class="pc-btn red" style="margin-top:10px;"></form>'
            '<div class="tip">提交后将生成一个编号，方便您跟进处理进度。感谢您的反馈！</div>')
    if pc:
        return pc_page('用户反馈 - 枫阅', f'<h2 class="pc-head">用户反馈</h2>{form}', 'feedback', user)
    return page('用户反馈 - 枫阅', form, tab='app', user=user)


_FX_GREEK = {
    'alpha': 'α', 'beta': 'β', 'gamma': 'γ', 'delta': 'δ', 'epsilon': 'ε',
    'theta': 'θ', 'lambda': 'λ', 'mu': 'μ', 'pi': 'π', 'sigma': 'σ', 'omega': 'ω',
    'Delta': 'Δ', 'Sigma': 'Σ', 'Omega': 'Ω', 'infty': '∞', 'times': '×',
    'cdot': '·', 'div': '÷', 'pm': '±', 'leq': '≤', 'geq': '≥', 'neq': '≠',
    'approx': '≈', 'to': '→', 'Rightarrow': '⇒', 'forall': '∀', 'exists': '∃',
    'in': '∈', 'sum': '∑', 'prod': '∏', 'int': '∫', 'sqrt': '√', 'partial': '∂',
    'nabla': '∇', 'angle': '∠', 'perp': '⊥',
}


def fy_math_web(tex):
    s = html.escape(str(tex or ''), quote=False)
    s = re.sub(r'\\(left|right|displaystyle|textstyle|big|Big|!)', '', s)
    s = re.sub(r'\\frac\s*\{([^{}]*)\}\s*\{([^{}]*)\}', r'<span class="math-frac">(\1)/(\2)</span>', s)
    s = re.sub(r'\\sqrt\s*\{([^{}]*)\}', r'√(\1)', s)
    s = re.sub(r'\\([a-zA-Z]+)', lambda m: _FX_GREEK.get(m.group(1), m.group(1)), s)
    s = re.sub(r'\^\{([^{}]*)\}', r'<sup>\1</sup>', s)
    s = re.sub(r'\^([a-zA-Z0-9])', r'<sup>\1</sup>', s)
    s = re.sub(r'_\{([^{}]*)\}', r'<sub>\1</sub>', s)
    s = re.sub(r'_([a-zA-Z0-9])', r'<sub>\1</sub>', s)
    return '<span class="math">' + s + '</span>'


def fy_rich_web(src):
    """服务端富文本渲染：Markdown + LaTeX + 安全 HTML（首屏无 JS 也能显示）。"""
    s = str(src or '')
    maths = []

    def _keep(tex, block):
        maths.append(('<div class="math-block">' if block else '') +
                     fy_math_web(tex) + ('</div>' if block else ''))
        return '\x01M%d\x01' % (len(maths) - 1)

    s = re.sub(r'\$\$([\s\S]+?)\$\$', lambda m: _keep(m.group(1), True), s)
    s = re.sub(r'\$([^$\n]+?)\$', lambda m: _keep(m.group(1), False), s)
    s = re.sub(r'<script[\s\S]*?</script>|<iframe[\s\S]*?</iframe>', '', s, flags=re.I)
    s = re.sub(r'\son[a-z]+\s*=\s*([\'"])[^\'"]*\1', '', s, flags=re.I)
    s = re.sub(r'javascript:', '', s, flags=re.I)
    fences = []

    def _fence(m):
        fences.append('<pre class="md-code">' + html.escape(m.group(1), quote=False) + '</pre>')
        return '\x01C%d\x01' % (len(fences) - 1)

    s = re.sub(r'```([\s\S]*?)```', _fence, s)
    lines, out, in_list = s.split('\n'), [], False
    for line in lines:
        if re.match(r'^\s*[-*]\s+', line):
            if not in_list:
                out.append('<ul class="md-ul">')
                in_list = True
            out.append('<li>' + re.sub(r'^\s*[-*]\s+', '', line) + '</li>')
            continue
        if in_list:
            out.append('</ul>')
            in_list = False
        h = re.match(r'^(#{1,6})\s+(.*)$', line)
        if h:
            out.append('<h%d class="md-h">%s</h%d>' % (len(h.group(1)), h.group(2), len(h.group(1))))
            continue
        out.append(line)
    if in_list:
        out.append('</ul>')
    s = '\n'.join(out)
    s = re.sub(r'\*\*([^*]+)\*\*', r'<strong>\1</strong>', s)
    s = re.sub(r'\*([^*]+)\*', r'<em>\1</em>', s)
    s = re.sub(r'`([^`]+)`', r'<code>\1</code>', s)
    s = re.sub(r'\[([^\]]+)\]\((https?://[^\s)]+)\)', r'<a href="\2" target="_blank">\1</a>', s)
    s = re.sub(r'\x01C(\d+)\x01', lambda m: fences[int(m.group(1))] if int(m.group(1)) < len(fences) else '', s)
    s = re.sub(r'\x01M(\d+)\x01', lambda m: maths[int(m.group(1))] if int(m.group(1)) < len(maths) else '', s)
    return s


def msg_bubble_html(text, cls, who, imgs=None):
    t = text or ''
    imgs = imgs or []
    img_html = ''
    if imgs:
        img_html = '<div class="msg-imgs">' + ''.join(
            '<img src="%s" onclick="msgView(this.src)">' % html.escape(str(u)) for u in imgs) + '</div>'
    if t.startswith('[DOC]'):
        parts = t.split('\n', 1)
        title = parts[0][5:].strip() or '文档'
        body = parts[1] if len(parts) > 1 else ''
        return (f'<div class="msg-bub {cls} msg-doc"><div class="msg-doc-h">{who}：{html.escape(title)}'
                f'<input type="button" class="msg-doc-btn" value="展开" onclick="msgDocToggle(this)"></div>'
                f'<pre class="msg-doc-body">{html.escape(body)}</pre>{img_html}</div>')
    if not t.strip():
        return f'<div class="msg-bub {cls}">{img_html}</div>'
    return f'<div class="msg-bub {cls}">{who}：{fy_rich_web(t)}{img_html}</div>'


def messages_page(user='', pc=False):
    """聊天式反馈消息页：支持文字 + 多张图片，自动轮询新消息，无需登录。"""
    uname = user or 'guest'
    history = fydb.get_messages(uname, 0, 80)
    rows = []
    for m in history:
        role = m['role']
        cls = 'msg-user' if role == 'user' else ('msg-build' if role == 'build' else 'msg-me')
        who = '我' if role == 'user' else ('编译' if role == 'build' else '枫阅')
        t = time.strftime('%H:%M', time.localtime(m['time']))
        is_read = m.get('read', 0)
        flag = (' ✓已读' if is_read else ' ·未读') if role == 'user' else ''
        bub = msg_bubble_html(m.get('text', ''), cls, who, m.get('images') or [])
        rows.append(f'<div class="msg-row">{bub}<span class="msg-time" data-msg-read="{is_read}">{t}{flag}</span></div>')
    if not rows:
        rows.append('<div class="msg-empty">留言给枫阅<br>可以反馈问题、提建议或发截图，也可以直接让编译 agent 构建新版本<br>发送后无需刷新，会自动收到回复</div>')
    tip = ('<div class="tip" style="text-align:center;font-size:12px;color:#A09589;padding:8px;">'
           '消息中心 · 支持文字与多张图片（最多 6 张），会自动同步给枫阅与编译 agent</div>')
    last_id = max([m['id'] for m in history], default=0)
    js = '\nvar _msgLast=%(last)s, _msgUser=%(user)r, _msgPick=[];\nfunction msgView(u){var v=document.getElementById("imgView");if(!v)return;document.getElementById("imgViewImg").src=u;v.style.display="block";}\nfunction msgCloseView(){var v=document.getElementById("imgView");if(v)v.style.display="none";}\nfunction msgDocToggle(btn){var p=btn.parentNode.parentNode;if(p.className.indexOf(" open")>=0){p.className=p.className.replace(" open","");btn.value="展开";}else{p.className=p.className+" open";btn.value="收起";}}\nfunction msgScroll(){window.scrollTo(0,document.body.scrollHeight);}\nfunction msgRenderPre(){var p=document.getElementById("msgPre");if(!p)return;if(!_msgPick.length){p.style.display="none";p.innerHTML="";return;}var h="";for(var i=0;i<_msgPick.length;i++){h+=\'<span class="pitem"><img src="\'+_msgPick[i].s+\'"><b onclick="msgDrop(\'+i+\')">×</b></span>\';}p.innerHTML=h;p.style.display="block";}\nfunction msgDrop(i){_msgPick.splice(i,1);msgRenderPre();}\nfunction msgCompress(file,cb){try{var fr=new FileReader();fr.onload=function(){var img=new Image();img.onload=function(){try{var mw=900,mh=900,w=img.width,h=img.height;if(w>mw||h>mh){var r=Math.min(mw/w,mh/h);w=Math.round(w*r);h=Math.round(h*r);}var cv=document.createElement("canvas");cv.width=w;cv.height=h;cv.getContext("2d").drawImage(img,0,0,w,h);var d=cv.toDataURL("image/jpeg",0.72);if(d.length>900000)d=cv.toDataURL("image/jpeg",0.5);cb(d);}catch(e){cb(fr.result);}};img.onerror=function(){cb(null);};img.src=fr.result;};fr.onerror=function(){cb(null);};fr.readAsDataURL(file);}catch(e){cb(null);}}\nfunction msgFileChange(inp){var fs=inp.files||[],list=[];for(var i=0;i<fs.length;i++)list.push(fs[i]);try{inp.value="";}catch(e){}(function next(){if(!list.length||_msgPick.length>=6){msgRenderPre();return;}var f=list.shift();msgCompress(f,function(d){if(d)_msgPick.push({d:d,s:d});next();});})();}\nfunction msgAppend(role,text,t,read,imgs){\n  var l=document.getElementById("msgList");if(!l)return;var e=l.firstChild;if(e&&e.className=="msg-empty")l.removeChild(e);\n  var d=document.createElement("div");d.className="msg-row";\n  var cls=role=="user"?"msg-user":(role=="build"?"msg-build":"msg-me");\n  var who=role=="user"?"我":(role=="build"?"编译":"枫阅");\n  var b=document.createElement("div");\n  var ih="";imgs=imgs||[];if(imgs.length){ih=\'<div class="msg-imgs">\';for(var q=0;q<imgs.length;q++)ih+=\'<img src="\'+esc(imgs[q])+\'" onclick="msgView(this.src)">\';ih+=\'</div>\';}\n  if(text&&text.indexOf("[DOC]")===0){\n    var lines=text.split("\\n"),title=lines[0].substring(5)||"文档",body=lines.length>1?lines.slice(1).join("\\n"):"";\n    b.className="msg-bub "+cls+" msg-doc";\n    b.innerHTML=\'<div class="msg-doc-h">\'+who+"："+esc(title)+\'<input type="button" class="msg-doc-btn" value="展开" onclick="msgDocToggle(this)"></div><pre class="msg-doc-body">\'+esc(body)+\'</pre>\'+ih;\n  } else if(!text||!text.replace(/\\s/g,"").length){\n    b.className="msg-bub "+cls;b.innerHTML=ih;\n  } else {\n    b.className="msg-bub "+cls;b.innerHTML=who+"："+fyRich(text)+ih;\n  }\n  d.appendChild(b);\n  var s=document.createElement("span");s.className="msg-time";\n  var flag=role==="user"?(read?" ✓已读":" ·未读"):"";\n  s.appendChild(document.createTextNode(t+flag));s.setAttribute("data-msg-read",read?"1":"0");\n  d.appendChild(s);l.appendChild(d);if(role!=\"user\")msgMarkMyRead();msgScroll();\n}\nfunction msgMarkMyRead(){var bs=document.querySelectorAll(\"#msgList .msg-bub\");for(var i=0;i<bs.length;i++){var b=bs[i];if(b.className.indexOf(\"msg-user\")<0)continue;var s=b.nextSibling;while(s&&s.nodeType!==1)s=s.nextSibling;if(s&&s.getAttribute&&s.getAttribute(\"data-msg-read\")===\"0\"){s.setAttribute(\"data-msg-read\",\"1\");s.textContent=s.textContent.replace(\"·未读\",\"✓已读\");}}}\nfunction msgMarkAssistantRead(){var x=new XMLHttpRequest();x.open(\"POST\",\"/api/messages/read\",true);x.setRequestHeader(\"Content-Type\",\"application/json\");x.send(JSON.stringify({user:_msgUser,upto:_msgLast}));}\nfunction msgSend(){\n  var i=document.getElementById("msgInput");var txt=i?i.value.replace(/^\\s+|\\s+$/g,""):"";\n  if(!txt&&!_msgPick.length)return;\n  var imgs=[],tmp=[];for(var k=0;k<_msgPick.length;k++){imgs.push(_msgPick[k].d);tmp.push(_msgPick[k].s);}\n  if(i)i.value="";_msgPick=[];msgRenderPre();\n  msgAppend("user",txt,"刚刚",false,tmp);\n  var x=new XMLHttpRequest();x.open("POST","/api/message",true);x.setRequestHeader("Content-Type","application/json");\n  x.onreadystatechange=function(){if(x.readyState!==4)return;try{var j=JSON.parse(x.responseText);if(j.id)_msgLast=j.id;}catch(e){}};\n  x.send(JSON.stringify({text:txt,images:imgs,user:_msgUser}));\n}\nfunction msgPoll(){var x=new XMLHttpRequest();x.open("GET","/api/messages?after="+_msgLast+"&user="+encodeURIComponent(_msgUser),true);\n  x.onreadystatechange=function(){if(x.readyState!==4||x.status!==200)return;try{var j=JSON.parse(x.responseText);var ms=j.messages||[],got=false;for(var k=0;k<ms.length;k++){var m=ms[k];if(m.id>_msgLast){var d=new Date(m.time*1000);var t=("0"+d.getHours()).slice(-2)+":"+("0"+d.getMinutes()).slice(-2);msgAppend(m.role,m.text,t,m.read,m.images);_msgLast=m.id;got=true;}if(got)msgMarkAssistantRead();}}catch(e){}};x.send();}\ndocument.getElementById("msgSend").onclick=msgSend;\ndocument.getElementById("msgInput").onkeydown=function(e){if(e.keyCode===13)msgSend();};\nvar _mf=document.getElementById("msgFile");if(_mf){_mf.onchange=function(){msgFileChange(_mf);};}\nsetInterval(msgPoll,5000);msgScroll();setTimeout(msgScroll,200);msgMarkAssistantRead();\n' % {'last': last_id, 'user': uname}
    chat = (f'{tip}<div class="msg-list" id="msgList">{"".join(rows)}</div>'
            '<div class="msg-pre" id="msgPre"></div>'
            '<div class="msg-bar">'
            '<label class="msg-pick" for="msgFile">＋</label>'
            '<input type="file" id="msgFile" accept="image/*" multiple style="display:none">'
            '<input type="text" id="msgInput" placeholder="输入消息…">'
            '<input type="button" id="msgSend" value="发送"></div>'
            '<div class="img-view" id="imgView" onclick="msgCloseView()"><img id="imgViewImg" src=""><div class="iv-hint">点任意处关闭</div></div>'
            '<script>' + js + '</script>')
    if pc:
        return pc_page('消息中心 - 枫阅', f'<h2 class="pc-head">消息中心</h2>{chat}', 'messages', user)
    return page('消息中心 - 枫阅', chat, tab='app', user=user, show_userbar=False)


def linkstar_qq_page(user='', pc=False, base=''):
    """QQ 客户端在线安装页：itms-services 一键安装 IPA，安装后在应用内填 neronet 地址登录。
    适配 iOS 6.1.3 / iPhone 4s，ES5 兼容。"""
    ipa_url = '/ipa/QQClient-v0.4.6.ipa'
    plist_url = base + '/manifestqq.plist?url=' + urllib.parse.quote(base + ipa_url, safe='')
    install_link = f'itms-services://?action=download-manifest&url={urllib.parse.quote(plist_url, safe="")}'
    direct_link = '/ipa/QQClient-v0.4.6.ipa'

    steps = ('<b>应用内登录步骤：</b>'
             '<ol style="text-align:left;display:inline-block;text-align:left;">'
'<li>安装完成后打开「Fengyue QQ」应用。</li>'
'<li>登录页 neronet 地址填你的电脑公网 IP 或域名（如 ls.148368.xyz），端口 <b>3001</b>，Token 亦预填。（不要填 localhost，手机上的 localhost 指手机自己，连不到电脑）</li>'
'<li>输入 QQ 帐号与密码，点「连接并登录 QQ」。</li>'
             '<li>登录成功后，在「联系人」查看好友与群聊，点击进入「消息」页收发消息。</li>'
             '</ol>')

    if pc:
        body = (f'<h2 class="pc-head">QQ 第三方客户端安装</h2>'
                f'<div class="pc-art">'
                f'<div class="meta">Fengyue QQ · v0.4.6 · armv7 · iOS 6.0+</div>'
                f'<a class="pc-btn red" href="{install_link}" style="display:block;width:300px;margin:16px auto;text-align:center;">一键安装 QQ 客户端 IPA（iPhone/iPad）</a>'
                f'<a class="pc-btn gray" href="{direct_link}" style="display:block;width:300px;margin:0 auto;text-align:center;">⬇️ 直接下载 IPA 文件</a>'
                f'<div class="tip" style="margin-top:14px;">{steps}</div>'
                f'<div style="margin-top:8px;"><a class="pc-btn gray" href="/">返回首页</a></div>'
                f'</div>')
        return pc_page('QQ 客户端安装 - 枫阅', body, 'app', user)

    body = ('<div class="art">'
            '<h2>QQ 第三方客户端安装</h2>'
            '<div class="meta">Fengyue QQ · v0.4.6 · armv7 · iOS 6.0+</div>'
            f'<a class="nav pc-btn red" href="{install_link}" style="display:block;width:220px;margin:16px auto;text-align:center;">一键安装 QQ 客户端 IPA（iPhone/iPad）</a>'
            f'<a class="nav pc-btn gray" href="{direct_link}" style="display:block;width:220px;margin:0 auto;text-align:center;">⬇️ 直接下载 IPA 文件</a>'
            f'<div class="tip" style="margin-top:14px;">{steps}</div>'
            '<div style="margin-top:8px;">'
            f'<a class="nav pc-btn gray" href="/">返回首页</a>'
            '</div></div>')
    return page('QQ 客户端安装 - 枫阅', body, tab='app', user=user, pc=pc)


def login_page(user='', pc=False, err=''):
    form = (f'<form method="post" action="/login" class="{"pc-form" if pc else ""}">'
            '<input class="field" name="username" placeholder="用户名" autocapitalize="off">'
            '<input class="field" name="password" type="password" placeholder="密码">'
            '<input type="submit" value="登录" class="pc-btn red"></form>'
            + (f'<div class="tip">{err}</div>' if err else '')
            + '<p class="tip">没有账号？<a href="/register">注册</a></p>')
    if pc:
        return pc_page('登录 - 枫阅', f'<h2 class="pc-head">登录</h2>{form}', '', user)
    return page('登录 - 枫阅', form, user=user)


def register_page(user='', pc=False, err=''):
    form = (f'<form method="post" action="/register" class="{"pc-form" if pc else ""}">'
            '<input class="field" name="username" placeholder="用户名（3-20字）" autocapitalize="off">'
            '<input class="field" name="password" type="password" placeholder="密码（至少4位）">'
            '<input type="submit" value="注册" class="pc-btn red"></form>'
            + (f'<div class="tip">{err}</div>' if err else '')
            + '<p class="tip">已有账号？<a href="/login">登录</a></p>')
    if pc:
        return pc_page('注册 - 枫阅', f'<h2 class="pc-head">注册</h2>{form}', '', user)
    return page('注册 - 枫阅', form, user=user)


# ===== 服务端热更新（小更新）通道 =====
# 客户端（枫阅 / 洋柿子小说）启动与回到前台时拉取 /api/hotfix，
# 通过改服务端 hotfix.json 即可下发开关、参数、落地服务器地址、接口路径与公告，
# 无需重装 IPA；只有涉及原生代码改动才需要升版大更新。
LATEST_READER = '0.8.81'
LATEST_SPECIAL = '1.0.69'
HOTFIX_FILE = os.path.join(BASE, 'hotfix.json')
HOTFIX_CACHE = {'mtime': -1, 'data': {}}
HOTFIX_LOCK = threading.Lock()
DEFAULT_HOTFIX = {
    'config_version': 1,
    'server_base': '',
    'flags': {},
    'params': {},
    'endpoints': {},
    'notice': '',
    'hotfix_note': '服务端热更新通道已启用。',
    'min_native_version': '0.8.81',
    'full_update_required': False,
}


def load_hotfix():
    """按文件 mtime 热加载 hotfix.json；改配置无需重启 8091。"""
    try:
        mt = os.path.getmtime(HOTFIX_FILE)
        if HOTFIX_CACHE['mtime'] == mt:
            return HOTFIX_CACHE['data']
        with open(HOTFIX_FILE, encoding='utf-8') as f:
            d = json.load(f)
        if not isinstance(d, dict):
            d = {}
        merged = dict(DEFAULT_HOTFIX)
        merged.update(d)
        with HOTFIX_LOCK:
            HOTFIX_CACHE['mtime'] = mt
            HOTFIX_CACHE['data'] = merged
        return merged
    except Exception:
        return dict(DEFAULT_HOTFIX)


def save_hotfix(d):
    """原子写入 hotfix.json（不删除旧文件）。"""
    if not isinstance(d, dict):
        raise ValueError('hotfix payload must be object')
    merged = dict(load_hotfix())
    merged.update(d)
    tmp = HOTFIX_FILE + '.tmp%d' % os.getpid()
    with open(tmp, 'w', encoding='utf-8') as f:
        json.dump(merged, f, ensure_ascii=False, indent=2)
    os.replace(tmp, HOTFIX_FILE)
    with HOTFIX_LOCK:
        HOTFIX_CACHE['mtime'] = -1
    return load_hotfix()


def hotfix_payload(app, cur, host='', scheme=''):
    """生成客户端小更新响应；server_base 优先按实际访问 Host 生成，便于域名切换免更新。"""
    cfg = load_hotfix()
    base = cfg.get('server_base') or ''
    if not base and host:
        base = f'{scheme or "http"}://{host}'
    def _vt(s):
        try:
            return tuple(int(x) for x in str(s).split('.'))
        except Exception:
            return (0,)
    min_native = str(cfg.get('min_native_version') or '0.0.0')
    need_full = bool(cfg.get('full_update_required')) and (_vt(cur or '0.0.0') < _vt(min_native))
    return {
        'code': 0,
        'config_version': int(cfg.get('config_version') or 1),
        'app': app,
        'server_base': base,
        'flags': cfg.get('flags') or {},
        'params': cfg.get('params') or {},
        'endpoints': cfg.get('endpoints') or {},
        'notice': cfg.get('notice') or '',
        'hotfix_note': cfg.get('hotfix_note') or '',
        'needs_full_update': need_full,
        'min_native_version': min_native,
        'full_update_url': ('/ipa/' + ('FengyueSpecial-v' + LATEST_SPECIAL + '.ipa' if app == 'special'
                                       else 'Fengyue-v' + LATEST_READER + '.ipa')) if need_full else '',
    }


class Handler(BaseHTTPRequestHandler):
    def is_pc(self):
        ua = self.headers.get('User-Agent', '').lower()
        # iPhone / 手机 = 移动；其余（含 iPad 桌面模式）按 PC
        mobile = ('iphone' in ua or 'android' in ua or 'ipod' in ua)
        # 显式 ?pc=1 / ?m=1 强制切换
        q = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
        if 'pc' in q:
            return True
        if 'm' in q:
            return False
        return not mobile and 'mobile' not in ua

    def _base_url(self):
        """根据请求 Host 生成绝对 URL 前缀，供 itms-services 使用（iOS 要求绝对地址）。"""
        host = self.headers.get('Host', '')
        proto = self.headers.get('X-Forwarded-Proto', '')
        if proto:
            scheme = proto.split(',')[0].strip()
        elif '148368' in host:
            scheme = 'https'
        else:
            scheme = 'http'
        if not host:
            host = '127.0.0.1:8091'
        return f'{scheme}://{host}'

    def resp(self, body, ctype='text/html; charset=utf-8', code=200, headers=None):
        data = body.encode('utf-8') if isinstance(body, str) else body
        self.send_response(code)
        self.send_header('Content-Type', ctype)
        self.send_header('Cache-Control', 'no-store, no-cache, must-revalidate, max-age=0')
        self.send_header('Pragma', 'no-cache')
        for k, v in (headers or {}).items():
            self.send_header(k, v)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        u = urllib.parse.urlparse(self.path)
        path, qs = u.path, urllib.parse.parse_qs(u.query)
        try:
            n = int(self.headers.get('Content-Length', 0))
            body = self.rfile.read(n).decode('utf-8', 'replace')
            if 'application/json' in (self.headers.get('Content-Type') or ''):
                try:
                    _j = json.loads(body or '{}')
                    data = {k: ([json.dumps(v, ensure_ascii=False)] if isinstance(v, (list, dict)) else [str(v)]) for k, v in _j.items()} if isinstance(_j, dict) else {}
                except ValueError:
                    data = {}
            else:
                data = urllib.parse.parse_qs(body)
            uname = data.get('username', [''])[0].strip()
            pw = data.get('password', [''])[0]
            users = load_users()
            pc = self.is_pc()
            if path == '/api/hotfix/save':
                # 服务端热更新配置下发：仅本机或携带 token 可改，改完立即生效，无需重启
                remote = self.client_address[0] if self.client_address else ''
                tok = data.get('token', [''])[0] or qs.get('token', [''])[0]
                local = remote in ('127.0.0.1', '::1', 'localhost')
                if not local and tok != 'fengyue2026':
                    self.resp(json.dumps({'code': -1, 'msg': 'forbidden'}), ctype='application/json; charset=utf-8')
                    return
                patch = {}
                if 'application/json' in (self.headers.get('Content-Type') or ''):
                    try:
                        patch = json.loads(body or '{}')
                    except ValueError:
                        patch = {}
                else:
                    for k in ('config_version', 'server_base', 'notice', 'hotfix_note',
                              'min_native_version', 'full_update_required'):
                        if k in data:
                            patch[k] = data[k][0]
                if not isinstance(patch, dict):
                    patch = {}
                cfg = save_hotfix(patch)
                self.resp(json.dumps({'code': 0, 'config_version': cfg.get('config_version')},
                                     ensure_ascii=False), ctype='application/json; charset=utf-8')
                return
            if path == '/register':
                if len(uname) < 3 or len(pw) < 4:
                    self.resp(register_page(pc=pc, err='用户名至少3字，密码至少4位'))
                    return
                if uname in users:
                    self.resp(register_page(pc=pc, err='用户名已存在'))
                    return
                salt = secrets.token_hex(8)
                users[uname] = {'salt': salt, 'hash': pw_hash(pw, salt)}
                save_users(users)
                token = secrets.token_urlsafe(24)
                SESSIONS[token] = uname
                save_sessions()
                self.resp(home(user=uname, pc=pc), headers={
                    'Set-Cookie': f'fy_sess={token}; Path=/; Max-Age=2592000'})
            elif path == '/login':
                rec = users.get(uname)
                if rec and pw_hash(pw, rec['salt']) == rec['hash']:
                    token = secrets.token_urlsafe(24)
                    SESSIONS[token] = uname
                    save_sessions()
                    self.resp(home(user=uname, pc=pc), headers={
                        'Set-Cookie': f'fy_sess={token}; Path=/; Max-Age=2592000'})
                else:
                    self.resp(login_page(pc=pc, err='用户名或密码错误'))
            else:
                if path.startswith('/api/fengxin/'):
                    sub = path[len('/api/fengxin/'):]
                    ctype = 'application/json; charset=utf-8'
                    g = lambda k, d='': data.get(k, [d])[0]
                    # ===== 枫信网页版登录/发送/已读 =====
                    if sub == 'web_login':
                        user, pw = g('user').strip(), g('password')
                        acc = fengxin_db.account_login(user, pw) if (user and pw) else None
                        if not acc:
                            su = fx_web_session_user(self)
                            if su and fengxin_db.account_get(su):
                                acc = fengxin_db.ensure_direct_bot_account() if su == fengxin_db.DIRECT_BOT_USER else fengxin_db.account_get(su)
                        if not acc:
                            self.resp(json.dumps({'code': -1, 'msg': '用户名或密码错误'}, ensure_ascii=False), ctype)
                            return
                        tok = secrets.token_urlsafe(24)
                        FX_WEB_TOKENS[tok] = {'user': acc['user'], 'qq': acc.get('qq', ''), 'ts': time.time()}
                        self.resp(json.dumps({'code': 0, 'token': tok, 'user': acc['user'],
                                              'qq': acc.get('qq', ''),
                                              'default_groups': fengxin_db.default_group_ids(),
                                              'direct_bot_user': fengxin_db.DIRECT_BOT_USER},
                                             ensure_ascii=False), ctype)
                        return
                    if sub in ('web_send', 'web_read', 'web_group_create', 'web_group_join'):
                        auth = fx_web_auth(g('token'))
                        if not auth:
                            self.resp(json.dumps({'code': -1, 'msg': '登录已过期，请重新进入枫信网页版'},
                                                 ensure_ascii=False), ctype)
                            return
                        user = auth['user']
                        if sub == 'web_send':
                            res = fx_web_send(user, g('kind', 'group'), g('id'),
                                              g('text'), fx_clean_b64(g('image_b64')))
                            self.resp(json.dumps(res, ensure_ascii=False), ctype)
                            return
                        if sub == 'web_read':
                            try:
                                upto = max(0, int(g('upto', '0') or 0))
                            except ValueError:
                                upto = 0
                            st = fengxin_db.sync_set(user, g('kind', 'group') + ':' + str(g('id')),
                                                     last_id=upto, init_synced=1)
                            self.resp(json.dumps({'code': 0, 'state': st}, ensure_ascii=False), ctype)
                            return
                        if sub == 'web_group_create':
                            grp = fengxin_db.app_group_create(g('name'), user)
                            self.resp(json.dumps({'code': 0 if grp else -1, 'group': grp,
                                                  'msg': '建群成功' if grp else '请填写群名'},
                                                 ensure_ascii=False), ctype)
                            return
                        grp = fengxin_db.app_group_join(g('code'), user)
                        self.resp(json.dumps({'code': 0 if grp else -1, 'group': grp,
                                              'msg': '已加入群' if grp else '群号不存在或不是 App 用户'},
                                             ensure_ascii=False), ctype)
                        return
                    if sub == 'register':
                        u = fengxin_db.register(g('qq'), g('nick'), g('bot_qq'), g('group_qq'))
                        self.resp(json.dumps({'code': 0 if u else -1, 'user': u,
                                              'msg': '注册成功' if u else '请填写 QQ 号'}, ensure_ascii=False), ctype)
                    elif sub == 'friend_req':
                        r = fengxin_db.friend_req(g('qq'), g('peer_qq'), g('peer_nick'))
                        self.resp(json.dumps({'code': 0 if r else -1, 'result': r,
                                              'msg': '已提交给机器人' if (r and r['mode'] == 'relay') else '可直接原生聊天'},
                                             ensure_ascii=False), ctype)
                    elif sub == 'send':
                        m = fengxin_db.send(g('from_qq'), g('to_qq'), g('text'))
                        self.resp(json.dumps({'code': 0 if m else -1, 'message': m}, ensure_ascii=False), ctype)
                    elif sub == 'inbound':
                        m = fengxin_db.inbound(g('bot_qq'), g('from_qq'), g('to_qq'), g('text'))
                        self.resp(json.dumps({'code': 0 if m else -1, 'message': m}, ensure_ascii=False), ctype)
                    elif sub == 'bot_ack':
                        fengxin_db.bot_ack(g('id'), g('status', 'done'))
                        self.resp(json.dumps({'code': 0}, ensure_ascii=False), ctype)
                    elif sub == 'app_group_create':
                        if not fengxin_db.account_login(g('user'), g('password')):
                            self.resp(json.dumps({'code': -1, 'msg': '账号或密码错误'}, ensure_ascii=False), ctype); return
                        grp = fengxin_db.app_group_create(g('name'), g('user'))
                        self.resp(json.dumps({'code': 0 if grp else -1, 'group': grp,
                                              'msg': '建群成功' if grp else '请填写群名'}, ensure_ascii=False), ctype)
                        return
                    elif sub == 'app_group_join':
                        if not fengxin_db.account_login(g('user'), g('password')):
                            self.resp(json.dumps({'code': -1, 'msg': '账号或密码错误'}, ensure_ascii=False), ctype); return
                        grp = fengxin_db.app_group_join(g('code'), g('user'))
                        self.resp(json.dumps({'code': 0 if grp else -1, 'group': grp,
                                              'msg': '已加入群' if grp else '群号不存在或不是 App 用户'}, ensure_ascii=False), ctype)
                        return
                    elif sub == 'app_group_send':
                        user = g('user'); pw = g('password'); code = g('code'); text = g('text').strip()
                        img = fx_clean_b64(g('image_b64'))
                        if not fengxin_db.account_login(user, pw):
                            self.resp(json.dumps({'code': -1, 'msg': '账号或密码错误'}, ensure_ascii=False), ctype); return
                        m = fengxin_db.app_group_msg_add(code, user, text=text, image_b64=img)
                        self.resp(json.dumps({'code': 0 if m else -1, 'message': m}, ensure_ascii=False), ctype)
                        return
                    elif sub == 'qq_dm_send':
                        user = g('user'); pw = g('password'); peer_qq = g('peer_qq').strip()
                        text = g('text').strip(); img = fx_clean_b64(g('image_b64'))
                        if not fengxin_db.account_login(user, pw):
                            self.resp(json.dumps({'code': -1, 'msg': '账号或密码错误'}, ensure_ascii=False), ctype); return
                        if not fengxin_db.qq_friend_get(user, peer_qq):
                            self.resp(json.dumps({'code': -1, 'msg': '请先通过 QQ 给机器人发「加好友 %s」' % peer_qq},
                                                 ensure_ascii=False), ctype); return
                        body_txt = text or ('[图片]' if img else '')
                        content = body_txt if fengxin_db.is_direct_bot_user(user) else ('%s: %s' % (user, body_txt))
                        try:
                            neronet_action('send_private_msg', {'user_id': int(peer_qq),
                                                                'message': fx_msg_segments(content, img)})
                            m = fengxin_db.qq_dm_add(user, peer_qq, sender_user=user, source='app',
                                                     text=text, image_b64=img)
                            self.resp(json.dumps({'code': 0, 'message': m, 'sent_text': content},
                                                 ensure_ascii=False), ctype)
                        except Exception as ex:
                            self.resp(json.dumps({'code': -1, 'msg': '发送失败：%s' % ex}, ensure_ascii=False), ctype)
                        return
                    elif sub == 'account_register':
                        # 私聊/群聊「注册枫信 user password」由 bot 转发到此；注册成功后 bot 自动发使用提示
                        acc, reason = fengxin_db.account_register(g('user'), g('password'), g('qq'))
                        fengxin_db.ensure_default_groups()
                        reply = fx_register_prompt(g('user'), bool(acc), reason)
                        sent = False
                        if g('qq'):
                            try:
                                neronet_action('send_private_msg', {'user_id': int(g('qq')), 'message': reply})
                                sent = True
                            except Exception:
                                sent = False
                        self.resp(json.dumps({'code': 0 if acc else -1, 'account': acc,
                                              'reply': reply, 'bot_sent': sent,
                                              'default_groups': fengxin_db.default_group_ids()},
                                             ensure_ascii=False), ctype)
                        return
                    elif sub == 'account_login':
                        acc = fengxin_db.account_login(g('user'), g('password'))
                        self.resp(json.dumps({'code': 0 if acc else -1, 'account': acc,
                                              'default_group': FX_DEFAULT_GROUP,
                                              'default_groups': fengxin_db.default_group_ids(),
                                              'msg': '登录成功' if acc else '用户名或密码错误'},
                                             ensure_ascii=False), ctype)
                        return
                    elif sub == 'bot_event':
                        # NeroNet 桥接上报 OneBot 事件：私聊注册指令 / 群消息同步
                        msgtype = g('message_type')
                        text = g('text').strip()
                        uid = g('user_id')
                        gid = g('group_id') or FX_DEFAULT_GROUP
                        name = g('sender_name') or uid
                        img = fx_clean_b64(g('image'))
                        if msgtype == 'group' and uid and str(uid) == str(fengxin_db.config_get('bot_qq', '3870092769')):
                            self.resp(json.dumps({'code': 0, 'ignored': 'self'}, ensure_ascii=False), ctype)
                            return
                        if text.startswith(FX_REG_CMD):
                            parts = text.split()
                            if len(parts) >= 3:
                                acc, reason = fengxin_db.account_register(parts[1], parts[2], uid)
                                fengxin_db.ensure_default_groups()
                                reply = fx_register_prompt(parts[1], bool(acc), reason)
                                act = 'send_group_msg' if msgtype == 'group' else 'send_private_msg'
                                target = {'group_id': int(gid)} if msgtype == 'group' else {'user_id': int(uid)}
                                target['message'] = reply
                                try:
                                    neronet_action(act, target)
                                except Exception:
                                    pass
                                # 同时私聊发送一份注册成功提示（群内注册时）
                                if msgtype == 'group' and uid and acc:
                                    try:
                                        neronet_action('send_private_msg', {'user_id': int(uid), 'message': reply})
                                    except Exception:
                                        pass
                                self.resp(json.dumps({'code': 0 if acc else -1, 'reply': reply,
                                                      'account': acc}, ensure_ascii=False), ctype)
                                return
                            else:
                                tip = '用法：注册枫信 用户名 密码'
                                try:
                                    if msgtype == 'group':
                                        neronet_action('send_group_msg', {'group_id': int(gid), 'message': tip})
                                    else:
                                        neronet_action('send_private_msg', {'user_id': int(uid), 'message': tip})
                                except Exception:
                                    pass
                                self.resp(json.dumps({'code': -1, 'reply': tip}, ensure_ascii=False), ctype)
                                return
                        if text.startswith('加好友'):
                            parts = text.split()
                            if len(parts) >= 2:
                                acc = fengxin_db.account_by_qq(uid)
                                peer_qq = parts[1].strip()
                                friends = fx_bot_friend_ids()
                                if not acc:
                                    reply = '请先发「注册枫信 用户名 密码」注册并绑定你的 QQ，再添加好友。'
                                elif not peer_qq.isdigit():
                                    reply = '用法：加好友 QQ号（例如：加好友 123456）'
                                elif peer_qq in friends:
                                    fengxin_db.qq_friend_add(acc['user'], peer_qq, friends[peer_qq])
                                    reply = ('加好友成功：%s(%s) 是机器人好友，已加入你的枫信好友列表。\n'
                                             '在 App 里给他发消息会显示「%s: 内容」，他回复的消息会同步回 App。'
                                             % (friends[peer_qq], peer_qq, acc['user']))
                                else:
                                    reply = ('对方还不是机器人好友，请先让对方加机器人 QQ %s 为好友，再发「加好友 %s」。'
                                             % (fengxin_db.config_get('bot_qq', '3870092769'), peer_qq))
                                act = 'send_group_msg' if msgtype == 'group' else 'send_private_msg'
                                target = {'group_id': int(gid)} if msgtype == 'group' else {'user_id': int(uid)}
                                target['message'] = reply
                                try:
                                    neronet_action(act, target)
                                except Exception:
                                    pass
                                self.resp(json.dumps({'code': 0, 'reply': reply}, ensure_ascii=False), ctype)
                                return
                        if msgtype == 'group' and (text or img):
                            acc = fengxin_db.account_by_qq(uid)
                            sender_user = acc['user'] if acc else (fengxin_db.DIRECT_BOT_USER
                                                                  if str(uid) == str(fengxin_db.config_get('bot_qq', '3870092769')) else '')
                            gname = g('group_name') or fengxin_db.bot_group_get(gid) or {}
                            if gname and isinstance(gname, dict):
                                fengxin_db.bot_group_upsert_many([{'group_id': gid, 'group_name': gname.get('group_name') or gid}])
                            m = fengxin_db.group_msg_add(gid,
                                                         sender_user=sender_user,
                                                         sender_qq=uid, sender_name=name,
                                                         source='qq', text=text or ('[图片]' if img else ''),
                                                         raw=g('raw') or text, image_b64=img,
                                                         msg_id=g('msg_id'))
                            self.resp(json.dumps({'code': 0, 'message': m}, ensure_ascii=False), ctype)
                            return
                        if msgtype == 'private' and (text or img):
                            owners = fengxin_db.qq_dm_owners_for_peer(uid)
                            saved = []
                            for ow in owners:
                                saved.append(fengxin_db.qq_dm_add(ow, uid, sender_qq=uid, sender_name=name,
                                                                  source='qq', text=text, image_b64=img))
                            self.resp(json.dumps({'code': 0, 'saved': len(saved)}, ensure_ascii=False), ctype)
                            return
                        self.resp(json.dumps({'code': 0, 'ignored': True}, ensure_ascii=False), ctype)
                        return
                    elif sub == 'group_send':
                        # App 发消息 -> 在默认群 175622735 发送「user: xxxxx」，并同步进群消息表
                        user = g('user'); pw = g('password'); text = g('text').strip()
                        img = fx_clean_b64(g('image_b64'))
                        acc = fengxin_db.account_login(user, pw)
                        if not acc:
                            self.resp(json.dumps({'code': -1, 'msg': '账号或密码错误，请重新登录'}, ensure_ascii=False), ctype)
                            return
                        gid = g('group_id') or FX_DEFAULT_GROUP
                        # 仅 youring 直联机器人账号：消息不带「用户名: 」前缀，如同原生账号
                        body_txt = text or ('[图片]' if img else '')
                        content = body_txt if fengxin_db.is_direct_bot_user(user) else ('%s: %s' % (user, body_txt))
                        try:
                            nr = neronet_action('send_group_msg', {'group_id': int(gid),
                                                                   'message': fx_msg_segments(content, img)})
                            # NeroNet 拒绝发送时返回 HTTP 200 + status=failed，原实现未判定导致
                            # 「消息其实没发出去，App 却提示成功」；这里如实回传失败原因供重试
                            if isinstance(nr, dict) and (nr.get('status') == 'failed' or
                                                         (nr.get('retcode') not in (None, 0))):
                                reason = (nr.get('wording') or nr.get('message') or
                                          (nr.get('data') if isinstance(nr.get('data'), str) else '') or
                                          '机器人未能发到该群')
                                fengxin_db.group_msg_add(gid, sender_user=user, source='app',
                                                         text=text, raw=content, status='failed', image_b64=img)
                                self.resp(json.dumps({'code': -1, 'msg': str(reason)[:160], 'retry': True},
                                                     ensure_ascii=False), ctype)
                                return
                            m = fengxin_db.group_msg_add(gid, sender_user=user, source='app',
                                                         text=text, raw=content, status='done', image_b64=img)
                            self.resp(json.dumps({'code': 0, 'message': m, 'sent_text': content},
                                                 ensure_ascii=False), ctype)
                        except Exception as ex:
                            fengxin_db.group_msg_add(gid, sender_user=user, source='app',
                                                     text=text, raw=content, status='failed', image_b64=img)
                            self.resp(json.dumps({'code': -1, 'msg': '群消息发送失败：%s' % ex, 'retry': True},
                                                 ensure_ascii=False), ctype)
                        return
                    elif sub == 'config':
                        for k in ('bot_qq', 'group_qq', 'welcome'):
                            if k in data:
                                fengxin_db.config_set(k, g(k))
                        self.resp(json.dumps({'code': 0,
                                              'bot_qq': fengxin_db.config_get('bot_qq'),
                                              'group_qq': fengxin_db.config_get('group_qq'),
                                              'default_groups': fengxin_db.default_group_ids(),
                                              'direct_bot_user': fengxin_db.DIRECT_BOT_USER,
                                              'welcome': fengxin_db.config_get('welcome')}, ensure_ascii=False), ctype)
                    else:
                        self.resp(json.dumps({'code': -1, 'msg': '未知接口'}, ensure_ascii=False), ctype)
                    return
                if path == '/api/shelf':
                    # 保存云端书架：POST user=&items=JSON
                    uname = data.get('user', [''])[0].strip()
                    items_raw = data.get('items', ['[]'])[0]
                    try:
                        items = json.loads(items_raw)
                    except Exception:
                        items = []
                    if uname:
                        save_shelf(uname, items)
                        self.resp(json.dumps({'code': 0, 'msg': '已同步'}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                    else:
                        self.resp(json.dumps({'code': -1, 'msg': '未登录'}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                    return
                if path == '/api/sync':
                    # 三端统一同步：POST user=&shelf=JSON&progress=JSON（按时间戳合并，不覆盖更新的记录）
                    uname = data.get('user', [''])[0].strip()
                    if not uname:
                        self.resp(json.dumps({'code': -1, 'msg': '未登录'}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                        return
                    shelf_raw = data.get('shelf', [''])[0]
                    prog_raw = data.get('progress', [''])[0]
                    if shelf_raw:
                        try:
                            sitems = json.loads(shelf_raw)
                            if isinstance(sitems, list) and sitems:
                                save_shelf(uname, sitems)
                        except Exception:
                            pass
                    n = 0
                    if prog_raw:
                        try:
                            pitems = json.loads(prog_raw)
                            n = fydb.merge_progress(uname, pitems)
                        except Exception:
                            pass
                    self.resp(json.dumps({'code': 0, 'msg': '已同步', 'progress_updated': n},
                                         ensure_ascii=False), ctype='application/json; charset=utf-8')
                    return
                if path == '/api/feedback':
                    text = data.get('text', [''])[0].strip()
                    if not text:
                        self.resp(json.dumps({'code': -1, 'msg': '内容不能为空'}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                        return
                    # 从 cookie 解析当前登录用户
                    ck = self.headers.get('Cookie', '')
                    fb_user = ''
                    for part in ck.split(';'):
                        part = part.strip()
                        if part.startswith('fy_sess='):
                            fb_user = SESSIONS.get(part.split('=', 1)[1], '')
                            break
                    ua = self.headers.get('User-Agent', '')
                    n = append_feedback(text, fb_user, ua)
                    self.resp(json.dumps({'code': 0, 'msg': '已提交，编号 #' + str(n)}, ensure_ascii=False),
                              ctype='application/json; charset=utf-8')
                    return
                if path == '/api/message':
                    # 聊天式反馈：支持文字 + 多张图片（JSON 或表单都行），无需登录
                    text = data.get('text', [''])[0].strip()
                    images = []
                    raw_imgs = data.get('images', [''])[0]
                    if raw_imgs:
                        try:
                            arr = json.loads(raw_imgs)
                        except ValueError:
                            arr = []
                        if isinstance(arr, list):
                            for it in arr[:MSG_IMG_MAX]:
                                u = save_msg_image(it)
                                if u:
                                    images.append(u)
                    if not text and not images:
                        self.resp(json.dumps({'code': -1, 'msg': '内容不能为空'}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                        return
                    fb_user = data.get('user', [''])[0].strip()
                    if not fb_user:
                        ck = self.headers.get('Cookie', '')
                        for part in ck.split(';'):
                            part = part.strip()
                            if part.startswith('fy_sess='):
                                fb_user = SESSIONS.get(part.split('=', 1)[1], '') or 'guest'
                                break
                    if not fb_user:
                        fb_user = 'guest'
                    append_feedback((text or '[图片]')[:4000], fb_user, self.headers.get('User-Agent', ''))
                    mid = fydb.add_message(fb_user, 'user', text, images)
                    self.resp(json.dumps({'code': 0, 'id': mid, 'images': images}, ensure_ascii=False),
                              ctype='application/json; charset=utf-8')
                    return
                if path == '/api/parac':
                    # 段评提交：POST bid=&iid=&para=&text=&images=（images 可为 data URL / /msgimg/ 路径）
                    text = data.get('text', [''])[0].strip()
                    bid = data.get('bid', [''])[0]
                    iid = data.get('iid', [''])[0]
                    try:
                        para = int(data.get('para', ['0'])[0])
                    except ValueError:
                        para = 0
                    imgs = []
                    raw_imgs = data.get('images', []) or data.get('images[]', [])
                    if raw_imgs and isinstance(raw_imgs, list):
                        vals = []
                        for it in raw_imgs:
                            if isinstance(it, str) and (';base64,' in it or it.startswith('base64://')):
                                vals.append(it)  # data URL 内含逗号，不可按逗号切分
                            else:
                                vals.extend(str(it).split(','))
                        for u in vals:
                            u = u.strip()
                            if not u:
                                continue
                            if u.startswith('/msgimg/'):
                                imgs.append(u)
                            else:
                                saved = save_msg_image(u)
                                if saved:
                                    imgs.append(saved)
                            if len(imgs) >= 3:
                                break
                    if (not text and not imgs) or len(text) > 200:
                        self.resp(json.dumps({'code': -1, 'msg': '内容为空或过长'}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                        return
                    ck = self.headers.get('Cookie', '')
                    fb_user = ''
                    for part in ck.split(';'):
                        part = part.strip()
                        if part.startswith('fy_sess='):
                            fb_user = SESSIONS.get(part.split('=', 1)[1], '') or 'guest'
                            break
                    cid = fydb.add_para_comment(bid, iid, para, fb_user or 'guest', text, imgs)
                    self.resp(json.dumps({'code': 0, 'id': cid, 'images': imgs}, ensure_ascii=False),
                              ctype='application/json; charset=utf-8')
                    return
                if path == '/api/ai/search':
                    q = data.get('q', [''])[0].strip()
                    if not q or len(q) > 200:
                        self.resp(json.dumps({'code': -1, 'msg': '查询为空或过长'}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                        return
                    res = _bing_search(q)
                    self.resp(json.dumps({'code': 0, 'results': res}, ensure_ascii=False),
                              ctype='application/json; charset=utf-8')
                    return
                if path == '/api/chat/sync':
                    # 枫灵Ai 对话云同步：与枫阅共用同一账号
                    uname = data.get('user', [''])[0].strip()
                    payload = data.get('sessions', [''])[0]
                    if not uname:
                        self.resp(json.dumps({'code': -1, 'msg': '未登录'}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                        return
                    if payload:
                        try:
                            json.loads(payload)
                            fydb.save_chat_sessions(uname, payload[:200000])
                        except Exception:
                            pass
                    self.resp(json.dumps({'code': 0, 'sessions': fydb.get_chat_sessions(uname) or ''}, ensure_ascii=False),
                              ctype='application/json; charset=utf-8')
                    return
                if path == '/api/fq/import':
                    # fqapp 番茄账号书架导入：Cookie 仅走 POST body，转发到 lite-api 账号采集端点
                    cookie = data.get('cookie', [''])[0].strip()
                    resource = data.get('resource', ['history'])[0].strip() or 'history'
                    proxy = data.get('proxy', [''])[0].strip() or os.environ.get('FQ_LITE_API', 'http://127.0.0.1:8090')
                    if not cookie or len(cookie) > 16384:
                        self.resp(json.dumps({'code': -1, 'msg': '请输入有效的番茄账号 Cookie'}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                        return
                    payload = json.dumps({'cookie': cookie, 'resource': resource}).encode('utf-8')
                    req = urllib.request.Request(proxy.rstrip('/') + '/api/v1/account/fanqie/library',
                                                 data=payload,
                                                 headers={'Content-Type': 'application/json'},
                                                 method='POST')
                    class _NoRedirect(urllib.request.HTTPRedirectHandler):
                        def redirect_request(self, req, fp, code, msg, headers, newurl):
                            return None
                    op = urllib.request.build_opener(_NoRedirect)
                    try:
                        with op.open(req, timeout=30) as r:
                            j = json.loads(r.read().decode('utf-8', 'ignore'))
                        if isinstance(j, dict) and j.get('code') not in (None, 0, 200, '0'):
                            self.resp(json.dumps({'code': -1, 'msg': str(j.get('msg') or j.get('message') or '番茄账号验证失败')}, ensure_ascii=False),
                                      ctype='application/json; charset=utf-8')
                            return
                        books = _normalize_fq_books(j)
                        self.resp(json.dumps({'code': 0, 'books': books, 'count': len(books)}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                    except Exception as e:
                        self.resp(json.dumps({'code': -1, 'msg': '番茄书架代理不可用：' + str(e)[:120]}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                    return
                if path == '/api/messages/read':
                    # 标记已读：
                    #   1) 传 user+upto → 用户已看过该会话 <= upto 的助手/编译消息（用户侧已读）
                    #   2) 传 id        → 单条标记已读（旧接口）
                    try:
                        mid = int(data.get('id', ['0'])[0] or 0)
                    except ValueError:
                        mid = 0
                    ruser = data.get('user', [''])[0].strip()
                    try:
                        rupto = int(data.get('upto', ['0'])[0] or 0)
                    except ValueError:
                        rupto = 0
                    if ruser and rupto:
                        n = fydb.mark_user_side_read(ruser, rupto)
                        self.resp(json.dumps({'code': 0, 'msg': '已读', 'updated': n}, ensure_ascii=False),
                                  ctype='application/json; charset=utf-8')
                        return
                    if mid:
                        fydb.mark_read(mid)
                    self.resp(json.dumps({'code': 0, 'msg': '已读'}, ensure_ascii=False),
                              ctype='application/json; charset=utf-8')
                    return
                self.send_error(404)
        except BaseException as e:
            # 连 SystemExit（安全删除守卫等 BaseException）也兜住，避免请求线程在发响应头前退出
            try:
                self.resp(page('错误', f'<div class="empty">{html.escape(str(e))}</div>'))
            except Exception:
                pass

    def do_GET(self):
        u = urllib.parse.urlparse(self.path)
        path, qs = u.path, urllib.parse.parse_qs(u.query)
        user = current_user(self)
        pc = self.is_pc()
        base = self._base_url()  # itms-services 安装链接需要绝对 URL
        try:
            if path == '/api/auth/register':
                # 原生 App 注册：?username=&password= -> {code,token,username}
                uname = qs.get('username', [''])[0].strip()
                pw = qs.get('password', [''])[0]
                users = load_users()
                if len(uname) < 2 or len(pw) < 4:
                    self.resp(json.dumps({'code': -1, 'msg': '用户名至少2字，密码至少4位'}), ctype='application/json; charset=utf-8')
                elif uname in users:
                    self.resp(json.dumps({'code': -2, 'msg': '用户名已存在'}), ctype='application/json; charset=utf-8')
                else:
                    salt = secrets.token_hex(8)
                    users[uname] = {'salt': salt, 'hash': pw_hash(pw, salt)}
                    save_users(users)
                    token = secrets.token_urlsafe(24)
                    SESSIONS[token] = uname
                    save_sessions()
                    self.resp(json.dumps({'code': 0, 'token': token, 'username': uname}), ctype='application/json; charset=utf-8')
            elif path == '/api/auth/login':
                # 原生 App 登录：?username=&password= -> {code,token,username}
                uname = qs.get('username', [''])[0].strip()
                pw = qs.get('password', [''])[0]
                rec = load_users().get(uname)
                if rec and pw_hash(pw, rec['salt']) == rec['hash']:
                    token = secrets.token_urlsafe(24)
                    SESSIONS[token] = uname
                    save_sessions()
                    self.resp(json.dumps({'code': 0, 'token': token, 'username': uname}), ctype='application/json; charset=utf-8')
                else:
                    self.resp(json.dumps({'code': -1, 'msg': '用户名或密码错误'}), ctype='application/json; charset=utf-8')
            elif path == '/api/auth/check':
                # 校验 token 是否有效 -> {code,username}
                token = qs.get('token', [''])[0]
                uname = SESSIONS.get(token, '')
                self.resp(json.dumps({'code': 0 if uname else -1, 'username': uname}), ctype='application/json; charset=utf-8')
            elif path.startswith('/api/fengxin/'):
                sub = path[len('/api/fengxin/'):]
                ctype = 'application/json; charset=utf-8'
                # ===== 枫信网页版：首次 50 条历史同步 + 实时拉取他人消息 =====
                if sub in ('web_bootstrap', 'web_messages', 'web_state'):
                    auth = fx_web_auth(qs.get('token', [''])[0])
                    if not auth:
                        self.resp(json.dumps({'code': -1, 'msg': '登录已过期，请重新进入枫信网页版'},
                                             ensure_ascii=False), ctype)
                        return
                    user = auth['user']
                    if sub == 'web_bootstrap':
                        if not fengxin_db.bot_groups():
                            fx_bot_groups_sync()
                        fx_bot_friends_sync(user)
                        fengxin_db.ensure_default_groups()
                        st = fengxin_db.sync_get(user, 'init')
                        first = not st.get('init_synced')
                        groups = fengxin_db.bot_groups()
                        defs = fengxin_db.default_group_ids()
                        groups.sort(key=lambda g: (-(1 if str(g['group_id']) in defs else 0),
                                                   -(int(g.get('pinned') or 0))))
                        convs = {}
                        limit = fengxin_db.HISTORY_FIRST
                        # 每个用户首次加载：把默认群最近的 50 条历史消息同步进去
                        gids = defs if first else [defs[0] if defs else FX_DEFAULT_GROUP]
                        for gid in gids:
                            ms = fengxin_db.group_messages(gid, 0, limit)
                            key = 'group:' + str(gid)
                            convs[key] = ms
                            last_id = max([int(m['id']) for m in ms], default=0)
                            fengxin_db.sync_set(user, key, last_id=last_id, init_synced=1)
                        if first:
                            fengxin_db.sync_set(user, 'init', init_synced=1)
                        self.resp(json.dumps({
                            'code': 0, 'account': {'user': user, 'qq': auth.get('qq', ''),
                                                   'direct_bot_user': fengxin_db.DIRECT_BOT_USER},
                            'init_sync': bool(first), 'history_limit': limit,
                            'groups': groups, 'default_groups': defs,
                            'friends': fengxin_db.qq_friends(user),
                            'app_groups': fengxin_db.app_group_list(user),
                            'conversations': convs, 'sync_state': fengxin_db.sync_state(user),
                            'bridge': fengxin_db.bridge_status(), 'server_time': int(time.time())
                        }, ensure_ascii=False), ctype)
                        return
                    if sub == 'web_messages':
                        kind = qs.get('kind', ['group'])[0]
                        cid = qs.get('id', [''])[0]
                        try:
                            since = max(0, int(qs.get('since', ['0'])[0] or 0))
                        except ValueError:
                            since = 0
                        try:
                            lim = max(0, min(200, int(qs.get('limit', ['0'])[0] or 0)))
                        except ValueError:
                            lim = 0
                        if kind == 'group':
                            cid = cid or (fengxin_db.default_group_ids()[0] if fengxin_db.default_group_ids() else FX_DEFAULT_GROUP)
                            msgs = fengxin_db.group_messages(cid, since, lim)
                        elif kind == 'qq_dm':
                            msgs = fengxin_db.qq_dm_messages(user, cid, since, lim)
                        elif kind == 'app_group':
                            msgs = fengxin_db.app_group_messages(cid, since, lim)
                        elif kind == 'native':
                            msgs = fengxin_db.pull(auth.get('qq') or user, since, lim)
                            cid = str(auth.get('qq') or user)
                        else:
                            msgs = []
                        key = kind + ':' + str(cid)
                        latest = max([int(m.get('id') or 0) for m in msgs], default=0)
                        st = fengxin_db.sync_get(user, key)
                        fengxin_db.sync_set(user, key, last_id=max(latest, int(st.get('last_id') or 0)),
                                            init_synced=1)
                        self.resp(json.dumps({'code': 0, 'kind': kind, 'id': cid,
                                              'messages': msgs, 'latest_id': latest,
                                              'conv_key': key, 'server_time': int(time.time())},
                                             ensure_ascii=False), ctype)
                        return
                    self.resp(json.dumps({'code': 0, 'sync_state': fengxin_db.sync_state(user),
                                          'bridge': fengxin_db.bridge_status(),
                                          'server_time': int(time.time())}, ensure_ascii=False), ctype)
                    return
                if sub == 'status':
                    self.resp(json.dumps({'code': 0, **fengxin_db.status(qs.get('qq', [''])[0])}, ensure_ascii=False), ctype)
                elif sub == 'contacts':
                    qq = qs.get('qq', [''])[0]
                    items = fengxin_db.contacts(qq)
                    _acc = fengxin_db.account_get(fengxin_db.DIRECT_BOT_USER) or {}
                    _botqq = str(_acc.get('qq') or '')
                    # 账号密码登录的用户 fx_qq 可能为空或填的是用户名；直联机器人账号统一从
                    # 机器人已同步好友生成联系人，避免联系人页显示为空
                    if not items and (not qq or qq == fengxin_db.DIRECT_BOT_USER or
                                      (_botqq and str(qq) == _botqq)):
                        items = [{'peer_qq': f['peer_qq'], 'peer_nick': f['peer_name'],
                                  'nick': f['peer_name'] or f['peer_qq'], 'registered': False,
                                  'mode': 'relay', 'status': 'done'}
                                 for f in fx_bot_friends_sync(fengxin_db.DIRECT_BOT_USER)]
                    self.resp(json.dumps({'code': 0, 'contacts': items}, ensure_ascii=False), ctype)
                elif sub == 'pull':
                    qq = qs.get('qq', [''])[0]
                    msgs = fengxin_db.pull(qq, qs.get('since', ['0'])[0])
                    self.resp(json.dumps({'code': 0, 'messages': msgs,
                                          'server_time': int(time.time())}, ensure_ascii=False), ctype)
                elif sub == 'bot_queue':
                    cmds = fengxin_db.bot_queue(qs.get('bot_qq', [''])[0], qs.get('limit', ['50'])[0])
                    self.resp(json.dumps({'code': 0, 'commands': cmds,
                                          'bot_qq': fengxin_db.config_get('bot_qq'),
                                          'group_qq': fengxin_db.config_get('group_qq')}, ensure_ascii=False), ctype)
                elif sub == 'app_groups':
                    self.resp(json.dumps({'code': 0, 'groups': fengxin_db.app_group_list(qs.get('user', [''])[0])},
                                         ensure_ascii=False), ctype)
                elif sub == 'app_group_members':
                    self.resp(json.dumps({'code': 0, 'members': fengxin_db.app_group_members(qs.get('code', [''])[0])},
                                         ensure_ascii=False), ctype)
                elif sub == 'app_group_messages':
                    self.resp(json.dumps({'code': 0, 'messages': fengxin_db.app_group_messages(
                        qs.get('code', [''])[0], qs.get('since', ['0'])[0])}, ensure_ascii=False), ctype)
                elif sub == 'qq_friends':
                    u = qs.get('user', [''])[0]
                    fr = fx_bot_friends_sync(u, force=(qs.get('refresh', ['0'])[0] == '1'))
                    self.resp(json.dumps({'code': 0, 'friends': fr}, ensure_ascii=False), ctype)
                elif sub == 'qq_dm':
                    self.resp(json.dumps({'code': 0, 'messages': fengxin_db.qq_dm_messages(
                        qs.get('user', [''])[0], qs.get('peer_qq', [''])[0], qs.get('since', ['0'])[0])},
                        ensure_ascii=False), ctype)
                elif sub == 'group_messages':
                    self.resp(json.dumps({'code': 0,
                                          'group_id': qs.get('group_id', [FX_DEFAULT_GROUP])[0],
                                          'default_group': FX_DEFAULT_GROUP,
                                          'messages': fengxin_db.group_messages(
                                              qs.get('group_id', [FX_DEFAULT_GROUP])[0],
                                              qs.get('since', ['0'])[0])}, ensure_ascii=False), ctype)
                elif sub == 'account_check':
                    self.resp(json.dumps({'code': 0,
                                          'default_group': FX_DEFAULT_GROUP,
                                          'registered': bool(fengxin_db.account_get(qs.get('user', [''])[0]))},
                                         ensure_ascii=False), ctype)
                elif sub == 'bot_groups':
                    if not fengxin_db.bot_groups():
                        fx_bot_groups_sync()
                    self.resp(json.dumps({'code': 0,
                                          'groups': fengxin_db.bot_groups(),
                                          'default_groups': fengxin_db.default_group_ids(),
                                          'direct_bot_user': fengxin_db.DIRECT_BOT_USER},
                                         ensure_ascii=False), ctype)
                elif sub == 'group_history':
                    gid = qs.get('group_id', [FX_DEFAULT_GROUP])[0]
                    if not fengxin_db.bot_group_last_sync(gid):
                        fx_group_history_sync(gid, 50)
                    self.resp(json.dumps({'code': 0, 'group_id': gid,
                                          'messages': fengxin_db.group_messages(
                                              gid, qs.get('since', ['0'])[0], qs.get('limit', ['50'])[0])},
                                         ensure_ascii=False), ctype)
                elif sub == 'config':
                    self.resp(json.dumps({'code': 0,
                                          'bot_qq': fengxin_db.config_get('bot_qq'),
                                          'group_qq': fengxin_db.config_get('group_qq'),
                                          'default_groups': fengxin_db.default_group_ids(),
                                          'direct_bot_user': fengxin_db.DIRECT_BOT_USER,
                                          'welcome': fengxin_db.config_get('welcome')}, ensure_ascii=False), ctype)
                else:
                    self.resp(json.dumps({'code': -1, 'msg': '未知接口'}, ensure_ascii=False), ctype)
            elif path == '/api/tones':
                # 原生 App 音色列表：番茄真人音色
                bid = qs.get('bid', [''])[0]
                try:
                    t = api(f'/api/v1/books/{bid}/tones') or {}
                    tones = t.get('tts_tones') or []
                    out = [{'id': x.get('id'), 'title': x.get('title', ''),
                            'desc': x.get('description', ''), 'badge': x.get('badge', ''),
                            'gender': x.get('tone_gender', 0)} for x in tones]
                    self.resp(json.dumps({'code': 0, 'tones': out, 'default': 4}), ctype='application/json; charset=utf-8')
                except Exception as ex:
                    self.resp(json.dumps({'code': -1, 'tones': [{'id': 4, 'title': '成熟大叔音'},
                                                                 {'id': 1, 'title': '甜美少女音'},
                                                                 {'id': 5, 'title': '开朗青年音'}], 'default': 4}),
                              ctype='application/json; charset=utf-8')
            elif path == '/api/tts':
                bid = qs.get('bid', [''])[0]
                iid = qs.get('iid', [''])[0]
                tone = qs.get('tone', ['4'])[0]   # 番茄音色 id：4/1/74/5/2/6...
                voice = qs.get('v', ['xiaoxiao'])[0]
                title = ''
                # 1) 番茄原生音色：audio/books/{bid}/chapters/{iid}?tone_id=X
                # 上游部分音色已下线（NO_THIS_TONE），按 /api/tones 动态列表依次尝试，
                # 保证听书页不会因默认音色 4 失效而整页不可用
                tone_ids = []
                try:
                    ts = api(f'/api/v1/books/{bid}/tones') or {}
                    tl = ts.get('tts_tones') if isinstance(ts, dict) else None
                    if isinstance(tl, list):
                        tone_ids = [str(x.get('id')) for x in tl if isinstance(x, dict) and x.get('id')]
                except Exception:
                    pass
                seen_tones = set()
                cand_list = []
                for _t in [tone] + tone_ids + ['97', '74', '1', '5', '2', '6']:
                    if _t and _t not in seen_tones and _t not in TTS_TONE_FAILED:
                        seen_tones.add(_t)
                        cand_list.append(_t)
                for cand in cand_list[:3]:
                    try:
                        pi = api(f'/api/v1/audio/books/{bid}/chapters/{iid}', _timeout=3, tone_id=cand) or {}
                        if isinstance(pi, list):
                            arr = pi
                        elif isinstance(pi, dict):
                            arr = pi.get('data') or (pi.get('item_list') or [])
                        else:
                            arr = []
                        if not isinstance(arr, list) or not arr:
                            TTS_TONE_FAILED.add(cand)
                            continue
                        item = arr[0]
                        url = item.get('backup_url') or item.get('url') or ''
                        if not url and isinstance(item.get('play_url'), dict):
                            url = item['play_url'].get('url', '')
                        if not url:
                            continue
                        ch_title = item.get('title') or ''
                        if not ch_title:
                            try:
                                dd = api(f'/api/v1/books/{bid}/directory') or {}
                                for it in (dd.get('item_data_list') or []):
                                    if str(it.get('item_id')) == str(iid):
                                        ch_title = it.get('title') or ''
                                        break
                            except Exception:
                                pass
                        self.resp(json.dumps({'code': 0, 'url': url, 'tone': cand,
                                              'title': ch_title or '章节', 'source': 'fanqie'}),
                                  ctype='application/json; charset=utf-8')
                        return
                    except Exception:
                        TTS_TONE_FAILED.add(cand)
                # 2) 回退：章节正文（单章 novel 兜底）+ edge-tts 合成
                # 上游已不可用时把探测控制在 3 秒内，避免 iOS6 旧网络库等待超时报
                # "Failure when receiving data from the peer"；漫画章没有正文则立即返回友好提示。
                d = api('/api/v1/chapters/full', _timeout=3, book_id=bid, item_ids=iid) or {}
                infos = d.get('item_infos') or {}
                info = infos.get(str(iid)) or {}
                content = info.get('content', '')
                title = info.get('title', '章节')
                if not content or len(content) < 20:
                    content, ft = fy_chapter_fallback(iid)
                    title = title or ft or '章节'
                if isinstance(content, str) and content.lstrip().startswith('{'):
                    try:
                        _cj = json.loads(content)
                        if isinstance(_cj, dict) and (_cj.get('picInfos') or _cj.get('encrypt_key')):
                            content = ''
                    except Exception:
                        pass
                if not content:
                    self.resp(json.dumps({'code': -1, 'msg': '该章节暂无可用音频（漫画章节不支持朗读），请换一章或切换音色重试'}), ctype='application/json; charset=utf-8')
                else:
                    # 去掉插图标记，只朗读正文文字，避免把 [[IMG:...]] 读出来
                    content = '\n'.join(l.strip() for l in content.splitlines()
                                        if l.strip() and not IMG_MARKER_RE.match(l.strip()))
                    if not content:
                        self.resp(json.dumps({'code': -1, 'msg': '该章节仅有图片，暂无可朗读文字'}), ctype='application/json; charset=utf-8')
                        return
                    key = re.sub(r'[^A-Za-z0-9]', '', bid + iid + voice)[:60]
                    ok = tts_generate(content, key, voice)
                    if not ok:
                        # 音色不可用再换备用音色合成一次
                        alt = 'yunxi' if voice != 'yunxi' else 'xiaoxiao'
                        key = re.sub(r'[^A-Za-z0-9]', '', bid + iid + alt)[:60]
                        ok = tts_generate(content, key, alt)
                    if ok:
                        host = self.headers.get('Host', '')
                        scheme = 'https' if '148368' in host else 'http'
                        url = f'{scheme}://{host}/audio/{urllib.parse.quote(key + ".mp3")}'
                        self.resp(json.dumps({'code': 0, 'url': url, 'title': title, 'source': 'edge-tts'}),
                                  ctype='application/json; charset=utf-8')
                    else:
                        self.resp(json.dumps({'code': -2, 'msg': '语音生成失败，请稍后重试或换音色'}), ctype='application/json; charset=utf-8')
            elif path == '/api/update':
                # 原生 App / 网页 追更更新检测：客户端传 ?current=&app= 版本号，低于最新则提示升级
                # app: 'reader' (枫阅 v0.8.81) / 'ai' (枫灵Ai v0.3.21) / 'special' (特供版独立渠道)
                LATEST_AI = '0.3.21'
                LATEST_READER = globals()['LATEST_READER']
                LATEST_SPECIAL = globals()['LATEST_SPECIAL']
                LATEST_FENGXIN = '0.1.43'
                LATEST_GAME = '1.0.2'
                app = qs.get('app', ['reader'])[0].strip()
                cur = qs.get('current', [''])[0].strip()
                if app == 'ai':
                    LATEST = LATEST_AI
                    cur = cur or LATEST_AI
                    ipa_name = 'ChatBox-v0.3.21.ipa'
                    release_tag = 'chatbox-v0.3.21'
                    app_name = '枫灵Ai'
                elif app == 'special':
                    # 特供版独立更新渠道，不与主版本混用
                    LATEST = LATEST_SPECIAL
                    cur = cur or LATEST_SPECIAL
                    ipa_name = 'FengyueSpecial-v' + LATEST_SPECIAL + '.ipa'
                    release_tag = 'fengyue-special-v' + LATEST_SPECIAL
                    app_name = '洋柿子小说'
                elif app == 'game':
                    LATEST = LATEST_GAME
                    cur = cur or LATEST_GAME
                    ipa_name = 'SoulDungeon-v1.0.2.ipa'
                    release_tag = 'game-v1.0.2'
                    app_name = '元气地牢'
                elif app == 'fengxin':
                    LATEST = LATEST_FENGXIN
                    cur = cur or LATEST_FENGXIN
                    ipa_name = 'Fengxin-v0.1.43.ipa'
                    release_tag = 'fengxin-v0.1.43'
                    app_name = '枫信'
                else:
                    LATEST = LATEST_READER
                    cur = cur or LATEST_READER
                    ipa_name = 'Fengyue-v' + LATEST_READER + '.ipa'
                    release_tag = 'v' + LATEST_READER
                    app_name = '枫阅'
                def _vt(s):
                    try:
                        return tuple(int(x) for x in s.split('.'))
                    except Exception:
                        return (0,)
                has_new = _vt(cur) < _vt(LATEST)
                self.resp(json.dumps({
                    'code': 0, 'current': LATEST, 'app': app, 'app_name': app_name,
                    'new_version': LATEST if has_new else None,
                    'msg': '发现新版本 v' + LATEST if has_new else '已是最新版本',
                    'ipa_url': 'https://v4.gh-proxy.org/https://github.com/youringer/fengyue/releases/download/' + release_tag + '/' + ('Fengyue.ipa' if app == 'reader' else ('ChatBox.ipa' if app == 'ai' else ipa_name)),
                    'local_url': '/ipa/' + ipa_name,
                    'hotfix_version': load_hotfix().get('config_version', 1),
                    'hotfix_note': load_hotfix().get('hotfix_note', ''),
                }, ensure_ascii=False), ctype='application/json; charset=utf-8')
            elif path == '/api/hotfix':
                app = qs.get('app', ['reader'])[0].strip()
                cur = qs.get('current', [''])[0].strip()
                host = self.headers.get('Host', '')
                proto = 'https' if ('148368' in host or self.headers.get('X-Forwarded-Proto', '') == 'https') else 'http'
                self.resp(json.dumps(hotfix_payload(app, cur, host, proto), ensure_ascii=False),
                          ctype='application/json; charset=utf-8')
            elif path == '/api/dlstatus':
                bid = qs.get('bid', [''])[0]
                self.resp(dlstatus_json(bid), ctype='application/json; charset=utf-8')
            elif path == '/api/shelf':
                # 云端书架：GET ?user= -> {code, items}
                uname = qs.get('user', [''])[0]
                items = load_shelf(uname) if uname else []
                self.resp(json.dumps({'code': 0, 'items': items}, ensure_ascii=False),
                          ctype='application/json; charset=utf-8')
            elif path == '/api/sync':
                # 三端统一同步：GET ?user= -> {code, shelf, progress}
                uname = qs.get('user', [''])[0]
                if uname:
                    data = {'code': 0,
                            'shelf': load_shelf(uname),
                            'progress': fydb.get_latest_progress(uname)}
                else:
                    data = {'code': -1, 'msg': '未登录'}
                self.resp(json.dumps(data, ensure_ascii=False), ctype='application/json; charset=utf-8')
            elif path == '/api/messages':
                # 聊天式反馈：拉取消息（轮询用）。用 cookie 或 ?user= 定位会话
                uname = qs.get('user', [''])[0]
                if not uname:
                    ck = self.headers.get('Cookie', '')
                    for part in ck.split(';'):
                        part = part.strip()
                        if part.startswith('fy_sess='):
                            uname = SESSIONS.get(part.split('=', 1)[1], '') or 'guest'
                            break
                if not uname:
                    uname = 'guest'
                try:
                    after = int(qs.get('after', ['0'])[0])
                except ValueError:
                    after = 0
                msgs = fydb.get_messages(uname, after, 80)
                self.resp(json.dumps({'code': 0, 'messages': msgs}, ensure_ascii=False),
                          ctype='application/json; charset=utf-8')
            elif path == '/api/messages/unread':
                # 未读消息（WorkBuddy 轮询用）
                uname = qs.get('user', ['youring'])[0]
                msgs = fydb.unread_messages(uname)
                self.resp(json.dumps({'code': 0, 'messages': msgs}, ensure_ascii=False),
                          ctype='application/json; charset=utf-8')
            elif path == '/api/parac':
                # 段评：GET ?bid=&iid=&para= -> {code, comments}
                bid = qs.get('bid', [''])[0]
                iid = qs.get('iid', [''])[0]
                try:
                    para = int(qs.get('para', ['0'])[0])
                except ValueError:
                    para = 0
                counts = _official_parac_counts(bid, iid) if bid and iid else {}
                cs = fydb.get_para_comments(bid, iid, para) if bid and iid else []
                # 官方本章说 infos（若上游返回评论正文）合入，保留本地段评与配图
                if bid and iid:
                    try:
                        up = api(f'/api/v1/chapters/{iid}/paragraphs/{para}/reviews',
                                 _timeout=8, count=20)
                        raw = (up.get('data') if isinstance(up, dict) else None) or {}
                        slot = raw.get(str(para)) if isinstance(raw, dict) else None
                        arr = (slot.get('infos') or []) if isinstance(slot, dict) else []
                        for c in arr if isinstance(arr, list) else []:
                            if not isinstance(c, dict):
                                continue
                            ui = c.get('user_info') if isinstance(c.get('user_info'), dict) else {}
                            t = str(c.get('text') or c.get('content') or c.get('comment_text') or '').strip()
                            if not t:
                                continue
                            cs.append({'user': str(ui.get('user_name') or c.get('user_name') or '读者'),
                                       'text': t, 'images': _extract_comment_images(c)})
                    except Exception:
                        pass
                official_n = int(counts.get(str(para), 0))
                self.resp(json.dumps({'code': 0, 'comments': cs, 'count': max(official_n, len(cs)),
                                      'counts': counts}, ensure_ascii=False),
                          ctype='application/json; charset=utf-8')
            elif path == '/api/parac/counts':
                # 本章各段段评气泡数（官方本章说 + 本地段评合并）
                bid = qs.get('bid', [''])[0]
                iid = qs.get('iid', [''])[0]
                counts = _official_parac_counts(bid, iid)
                try:
                    for k, v in (fydb.get_chapter_comment_counts(bid, iid) or {}).items():
                        counts[str(k)] = int(counts.get(str(k), 0)) + int(v)
                except Exception:
                    pass
                self.resp(json.dumps({'code': 0, 'counts': counts}, ensure_ascii=False),
                          ctype='application/json; charset=utf-8')
            elif path == '/api/shortreviews':
                # 书籍短评/书评（含昵称、头像、点赞与图片）
                bid = qs.get('bid', [''])[0]
                try:
                    n = int(qs.get('count', ['20'])[0])
                except ValueError:
                    n = 20
                self.resp(json.dumps({'code': 0, 'reviews': _short_reviews(bid, n)}, ensure_ascii=False),
                          ctype='application/json; charset=utf-8')
            elif path == '/imgproxy':
                # 图片代理 + 磁盘缓存：解决 iOS6 签名图/SNI/过期签名导致的「图片看不了」
                u = qs.get('u', [''])[0]
                if not (u.startswith('http://') or u.startswith('https://')):
                    self.send_error(400)
                    return
                if not os.path.isdir(IMG_CACHE_DIR):
                    os.makedirs(IMG_CACHE_DIR)
                key = hashlib.md5(u.encode('utf-8')).hexdigest()
                fp = os.path.join(IMG_CACHE_DIR, key + '.img')
                fp_jpg = os.path.join(IMG_CACHE_DIR, key + '.jpg')
                blob = None
                ct = 'image/jpeg'
                # 优先命中已转成 JPEG 的缓存；旧 .img 缓存若仍是 WebP 则就地转码
                for cfp in (fp_jpg, fp):
                    if os.path.isfile(cfp) and time.time() - os.path.getmtime(cfp) < 86400 * 7:
                        try:
                            with open(cfp, 'rb') as f:
                                cached = f.read(3 * 1024 * 1024)
                            if cached and cached[:4] == b'RIFF' and cached[8:12] == b'WEBP':
                                jb, _ = _to_compatible_jpeg(cached)
                                if jb:
                                    cached = jb
                                    with open(fp_jpg, 'wb') as f:
                                        f.write(jb)
                            if cached:
                                blob = cached
                                ct = 'image/png' if cached[:8] == b'\x89PNG\r\n\x1a\n' else 'image/jpeg'
                                break
                        except Exception:
                            pass
                if blob is None:
                    try:
                        req = urllib.request.Request(u, headers={'User-Agent': 'Mozilla/5.0'})
                        with urllib.request.urlopen(req, timeout=10) as r:
                            blob = r.read(3 * 1024 * 1024)
                        # 番茄正文插图大多是 WebP，旧 iOS 图书/浏览器解码失败显示为透明空白，
                        # 统一转 JPEG 返回，保证 EPUB 与网页/App 插图都能正常显示
                        if blob and not (blob[:2] == b'\xff\xd8' or blob[:8] == b'\x89PNG\r\n\x1a\n'):
                            jb, _ = _to_compatible_jpeg(blob)
                            if jb:
                                blob = jb
                        if blob:
                            ct = 'image/png' if blob[:8] == b'\x89PNG\r\n\x1a\n' else 'image/jpeg'
                            dst = fp_jpg if ct == 'image/jpeg' else fp
                            with open(dst, 'wb') as f:
                                f.write(blob)
                    except Exception:
                        blob = None
                if not blob or not ct.startswith('image/'):
                    self.send_error(404)
                    return
                self.send_response(200)
                self.send_header('Content-Type', ct)
                self.send_header('Content-Length', str(len(blob)))
                self.send_header('Cache-Control', 'public, max-age=604800')
                self.end_headers()
                self.wfile.write(blob)
                return
            elif path == '/api/bookmeta':
                # 批量书籍最新章节元数据（书架"已更新"判断用，带缓存）
                ids = [x for x in qs.get('ids', [''])[0].split(',') if x][:30]
                meta = {}
                for bid in ids:
                    m = get_book_meta(bid)
                    if m:
                        meta[bid] = {'last_iid': m.get('last_iid', ''), 'last_title': m.get('last_title', '')}
                self.resp(json.dumps({'code': 0, 'meta': meta}, ensure_ascii=False),
                          ctype='application/json; charset=utf-8')
            elif path == '/api/feed':
                # 信息流无限滚动：?channel=推荐&offset=0 或 ?q=关键词&offset=0
                # -> {code,books,next_offset,has_more}
                channel = qs.get('channel', ['推荐'])[0]
                query = qs.get('q', [''])[0] or None
                try:
                    offset = max(0, int(qs.get('offset', ['0'])[0]))
                except Exception:
                    offset = 0
                fd = feed_data(channel, offset, query=query)
                fd['code'] = 0
                self.resp(json.dumps(fd, ensure_ascii=False), ctype='application/json; charset=utf-8')
            elif path == '/api/search/all':
                q = qs.get('q', [''])[0].strip()
                res = aggregate_search_data(q) if q else {'books': [], 'comics': [], 'dramas': [], 'shuqi': []}
                res['code'] = 0
                self.resp(json.dumps(res, ensure_ascii=False), ctype='application/json; charset=utf-8')
            elif path == '/api/comic':
                q = qs.get('q', ['漫'])[0] or '漫'
                try:
                    offset = max(0, int(qs.get('offset', ['0'])[0]))
                except Exception:
                    offset = 0
                res = comic_data(q, offset, 16)
                res['code'] = 0
                self.resp(json.dumps(res, ensure_ascii=False), ctype='application/json; charset=utf-8')
            elif path == '/api/drama/ready':
                vid = qs.get('vid', [''])[0]
                # 统一 720p：转码快、兼容 iPhone4s/桌面浏览器，且与 App 端共享缓存
                q = drama_transcode.norm_q(qs.get('q', [''])[0] or 720)
                ready_q = q if drama_transcode.is_ready(vid, q) else (1080 if drama_transcode.is_ready(vid, 1080) else (720 if drama_transcode.is_ready(vid, 720) else 0))
                if ready_q:
                    st = {'state': 'ready', 'q': ready_q}
                else:
                    st = drama_transcode.status(vid, q)
                    if st.get('state') == 'idle':
                        st = drama_transcode.ensure(vid, q)
                # 预热下一集：后台转码，避免用户点「下一条」或选集时等待
                nxt = qs.get('next', [''])[0]
                if nxt and nxt != vid and drama_transcode._vid_ok(nxt):
                    threading.Thread(target=drama_transcode.ensure, args=(nxt, q), daemon=True).start()
                # stream 为网关实时 CENC 解密流（秒开，HEVC）；h264 为兼容缓存
                st['q'] = ready_q or q
                st['stream'] = '/src/' + vid + '.mp4'
                st['h264'] = ('/src/%s.h264.%d.mp4' % (vid, ready_q) if ready_q else '')
                self.resp(json.dumps(st, ensure_ascii=False), ctype='application/json; charset=utf-8')
            elif path.startswith('/cimg/'):
                small = path.startswith('/cimg/s/')
                name = os.path.basename(path[8:] if small else path[6:])
                if not re.match(r'^img_[0-9a-f]{32,64}\.(jpg|png|gif|webp)$', name):
                    self.send_error(404, 'Not Found')
                    return
                fp = comic_thumb_path(name) if small else os.path.join(COMIC_CACHE, name)
                if not os.path.isfile(fp):
                    self.send_error(404, 'Not Found')
                    return
                ct = 'image/jpeg' if small else {'jpg': 'image/jpeg', 'png': 'image/png',
                      'gif': 'image/gif', 'webp': 'image/webp'}[name.rsplit('.', 1)[1]]
                try:
                    data = open(fp, 'rb').read()
                except Exception:
                    self.send_error(404, 'Not Found')
                    return
                self.send_response(200)
                self.send_header('Content-Type', ct)
                self.send_header('Content-Length', str(len(data)))
                self.send_header('Cache-Control', 'public, max-age=86400')
                self.end_headers()
                try:
                    self.wfile.write(data)
                except Exception:
                    pass
                return
            elif path.startswith('/src/'):
                name = path[5:]
                mh = re.match(r'^(\d+)\.h264(?:\.(\d+))?\.mp4$', name)
                if mh:
                    # H.264 兼容缓存：手机 720p / 电脑 1080p
                    vid, q = mh.group(1), drama_transcode.norm_q(mh.group(2))
                    h264 = drama_transcode.out_path(vid, q)
                    ready = drama_transcode.is_ready(vid, q)
                else:
                    # /src/{vid}.mp4：反代网关实时 CENC 解密流（秒开，1080P HEVC）
                    if re.match(r'^\d+\.mp4$', name):
                        try:
                            up = urllib.request.Request('http://127.0.0.1:18921/src/' + name,
                                                        headers={'Authorization': 'Bearer ' + TOKEN})
                            rng = self.headers.get('Range', '')
                            if rng:
                                up.add_header('Range', rng)
                            with urllib.request.urlopen(up, timeout=60) as r:
                                self.send_response(r.status)
                                for k in ('Content-Type', 'Accept-Ranges', 'Content-Length', 'Content-Range'):
                                    v = r.headers.get(k)
                                    if v:
                                        self.send_header(k, v)
                                self.end_headers()
                                while True:
                                    b = r.read(65536)
                                    if not b:
                                        break
                                    self.wfile.write(b)
                        except Exception:
                            self.send_error(502, '片源暂不可用')
                        return
                    vid, q, h264, ready = '', 720, '', False
                if ready:
                    rng = self.headers.get('Range', '')
                    size = os.path.getsize(h264)
                    start, end = 0, size - 1
                    status = 200
                    if rng:
                        m = re.search(r'bytes=(\d+)-(\d*)', rng)
                        if m:
                            start = int(m.group(1))
                            end = int(m.group(2)) if m.group(2) else size - 1
                            end = min(end, size - 1)
                            status = 206
                    self.send_response(status)
                    self.send_header('Content-Type', 'video/mp4')
                    self.send_header('Accept-Ranges', 'bytes')
                    self.send_header('Content-Length', str(end - start + 1))
                    if status == 206:
                        self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
                    self.end_headers()
                    with open(h264, 'rb') as f:
                        f.seek(start)
                        rem = end - start + 1
                        while rem > 0:
                            c = f.read(min(65536, rem))
                            if not c:
                                break
                            self.wfile.write(c)
                            rem -= len(c)
                    return
                # 未缓存：起后台按端清晰度转码并返回 503，前端轮询 /api/drama/ready 后重试
                if vid:
                    drama_transcode.ensure(vid, q)
                self.send_error(503, '转码中')
                return
            elif path == '/api/drama/feed':
                try:
                    doff = max(0, int(qs.get('offset', ['0'])[0]))
                except ValueError:
                    doff = 0
                items = drama_feed(doff, 16)
                self.resp(json.dumps({'code': 0, 'items': items}, ensure_ascii=False),
                          ctype='application/json; charset=utf-8')
            elif path == '/api/dir':
                bid = qs.get('bid', [''])[0]
                try:
                    dd = api(f'/api/v1/books/{bid}/directory') or {}
                    items = [{'iid': str(it.get('item_id', '')), 'title': str(it.get('title') or '正文')}
                             for it in _extract_items(dd) if it.get('item_id')]
                except Exception:
                    items = []
                self.resp(json.dumps({'items': items}, ensure_ascii=False),
                          headers={'Content-Type': 'application/json; charset=utf-8'})
            elif path == '/api/drama/eps':
                sid = qs.get('sid', [''])[0]
                d = api(f'/api/v1/series/{sid}/detail') or {}
                vd = d.get('video_data') or {}
                eps = []
                for i, e in enumerate(vd.get('video_list') or []):
                    eps.append({'index': e.get('vid_index') or (i + 1),
                                'vid': str(e.get('vid') or ''),
                                'cover': str(e.get('episode_cover') or '')})
                self.resp(json.dumps({'code': 0, 'title': vd.get('series_title') or '',
                                      'total': vd.get('episode_cnt') or len(eps),
                                      'eps': eps}, ensure_ascii=False),
                          ctype='application/json; charset=utf-8')
            elif re.match(r'^/api/v1/manga/[^/]+$', path):
                # 漫画章节：优先走后端官方解密；后端上游失败时用章节 novel 的 picInfos 本机解密兜底
                iid = path.rsplit('/', 1)[-1]
                bid = qs.get('book_id', [''])[0]
                base = self._base_url().rstrip('/')
                imgs = []
                _rc = COMIC_ROUTE_MEM.get(iid)
                if _rc and time.time() - _rc[0] < COMIC_MEM_TTL:
                    cached = _rc[1]
                else:
                    cached = []
                    for u in comic_backend_images(iid, bid):
                        if u.startswith('http'):
                            cached.append(u)
                        else:
                            cached.append('/' + u.lstrip('/'))
                    if not cached:
                        cached = list(comic_chapter_images(iid, bid))
                    if cached:
                        COMIC_ROUTE_MEM[iid] = (time.time(), cached)
                # 始终按本次请求的 Host 拼绝对地址：缓存里只存相对路径，
                # 避免本机 127.0.0.1 预热过的章节在手机端返回打不开的本地地址（漫画加载完不显示）
                imgs = [u if u.startswith('http') else (base + '/' + u.lstrip('/')) for u in cached]
                if imgs:
                    self.resp(json.dumps({'code': 0, 'data': {'images': imgs}}, ensure_ascii=False),
                              ctype='application/json; charset=utf-8')
                else:
                    self.resp(json.dumps({'code': -1, 'msg': '漫画图片暂不可用'}, ensure_ascii=False),
                              ctype='application/json; charset=utf-8')
            elif path.startswith('/api/'):
                # 原生 App API 网关：转发到本地后端并原样返回 JSON
                target = API + path  # /api/v1/... 原样转发到后端
                if u.query:
                    target += '?' + u.query
                req = urllib.request.Request(target, headers={'Authorization': 'Bearer ' + TOKEN})
                try:
                    with urllib.request.urlopen(req, timeout=30) as r:
                        data = r.read()
                    self.resp(data, ctype='application/json; charset=utf-8')
                except Exception as ex:
                    self.resp(json.dumps({'code': -1, 'msg': str(ex)}), ctype='application/json; charset=utf-8', code=502)
            elif path == '/':
                self.resp(home(user, pc))
            elif path == '/rank':
                self.resp(rank_page(user, pc))
            elif path.startswith('/drama'):
                parts = path.split('/')
                if len(parts) >= 3 and parts[2]:
                    self.resp(drama_detail(parts[2], user, pc))
                else:
                    try:
                        doff = max(0, int(qs.get('offset', ['0'])[0]))
                    except ValueError:
                        doff = 0
                    if qs.get('view', [''])[0] == 'list':
                        items = drama_feed(doff, 12)
                        cards = ''.join(drama_card_html(d) for d in items)
                        body = ('<div class="subhead">短剧 · 全部剧集</div>'
                                '<div class="drama-grid">' + (cards or '<div class="empty">暂无数据</div>') + '</div>'
                                '<div class="loadmore"><a class="nav" href="/drama?view=list&offset=' + str(doff + 12) + '">加载更多</a></div>')
                        self.resp(pc_page('短剧列表 - 枫阅', body, 'drama', user) if pc
                                  else page('短剧列表 - 枫阅', body, tab='drama', user=user))
                    else:
                        self.resp(drama_page(user, pc, doff))
            elif path == '/search':
                q = qs.get('q', [''])[0].strip()
                if not q:
                    self.resp(home(user, pc))
                else:
                    try:
                        offset = int(qs.get('offset', ['0'])[0])
                    except ValueError:
                        offset = 0
                    more = qs.get('more', ['0'])[0] == '1'
                    self.resp(do_search(q, offset, user, pc, more=more, tab=qs.get('tab', ['all'])[0]))
            elif path.startswith('/sqbook/'):
                self.resp(shuqi_book_page(path.split('/')[2], user, pc))
            elif path.startswith('/sqch/'):
                parts = path.split('/')
                self.resp(shuqi_chapter_page(parts[2] if len(parts) > 2 else '',
                                             parts[3] if len(parts) > 3 else '', user, pc))
            elif path.startswith('/book/'):
                self.resp(show_book(path.split('/')[2], user, pc))
            elif path.startswith('/read/'):
                p = path.split('/')
                self.resp(read_chapter(p[2], p[3], user, pc))
            elif path.startswith('/listen/'):
                p = path.split('/')
                tone = qs.get('tone', qs.get('v', ['4'])[0])[0]
                self.resp(listen_page(p[2], p[3], tone, user, pc))
            elif path == '/tts/stream':
                # 番茄音频本地流式代理：解决 iOS Safari 跨域/证书导致的"无法播放"
                sbid = qs.get('bid', [''])[0]
                siid = qs.get('iid', [''])[0]
                stone = qs.get('tone', ['4'])[0]
                remote = get_tts_url(sbid, siid, stone)
                if not remote:
                    self.send_error(502)
                    return
                # 透传 Range 头（iOS <audio> 拖动进度需要）
                rng = self.headers.get('Range', '')
                creq = urllib.request.Request(remote, headers={
                    'User-Agent': 'Mozilla/5.0',
                    'Range': rng or 'bytes=0-',
                })
                try:
                    rresp = urllib.request.urlopen(creq, timeout=25)
                except Exception:
                    self.send_error(502)
                    return
                try:
                    ctype = rresp.headers.get('Content-Type', 'audio/mp4')
                    self.send_response(rresp.status)
                    self.send_header('Content-Type', ctype)
                    self.send_header('Accept-Ranges', 'bytes')
                    crange = rresp.headers.get('Content-Range')
                    clen = rresp.headers.get('Content-Length')
                    if crange:
                        self.send_header('Content-Range', crange)
                    if clen:
                        self.send_header('Content-Length', clen)
                    self.send_header('Cache-Control', 'public, max-age=3600')
                    self.end_headers()
                    # 分块流式转发（4s 内存友好：不整段读入内存）
                    while True:
                        chunk = rresp.read(32768)
                        if not chunk:
                            break
                        try:
                            self.wfile.write(chunk)
                        except Exception:
                            break
                finally:
                    rresp.close()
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
                rng = self.headers.get('Range')
                start, end, status = 0, size - 1, 200
                if rng and rng.startswith('bytes='):
                    try:
                        pp = rng[6:].split('-')
                        start = int(pp[0]) if pp[0] else 0
                        end = int(pp[1]) if pp[1] else size - 1
                        status = 206
                    except Exception:
                        pass
                self.send_response(status)
                self.send_header('Content-Type', 'audio/mpeg')
                self.send_header('Accept-Ranges', 'bytes')
                self.send_header('Content-Length', str(end - start + 1))
                if status == 206:
                    self.send_header('Content-Range', f'bytes {start}-{end}/{size}')
                self.end_headers()
                with open(fpath, 'rb') as f:
                    f.seek(start)
                    rem = end - start + 1
                    while rem > 0:
                        c = f.read(min(65536, rem))
                        if not c:
                            break
                        self.wfile.write(c)
                        rem -= len(c)
            elif path.startswith('/download/'):
                self.resp(download_page(path.split('/')[2], user, pc))
            elif path.startswith('/dl/'):
                name = urllib.parse.unquote(path[4:])
                if '/' in name or '\\' in name or not name.lower().endswith(('.txt', '.epub', '.ipa', '.exe')):
                    self.send_error(403)
                    return
                fpath = os.path.join(DL_DIR, name)
                if not os.path.isfile(fpath):
                    self.send_error(404)
                    return
                mime = 'application/octet-stream'
                if name.lower().endswith('.ipa'):
                    mime = 'application/octet-stream'
                elif name.lower().endswith('.epub'):
                    mime = 'application/epub+zip'
                self.send_response(200)
                self.send_header('Content-Type', mime)
                self.send_header('Content-Disposition', 'attachment; filename*=UTF-8\'\'' + urllib.parse.quote(name))
                self.send_header('Cache-Control', 'no-store, must-revalidate')
                self.send_header('Content-Length', str(os.path.getsize(fpath)))
                self.end_headers()
                with open(fpath, 'rb') as f:
                    while True:
                        c = f.read(65536)
                        if not c:
                            break
                        self.wfile.write(c)
            elif path.startswith('/ipa/'):
                name = urllib.parse.unquote(path[5:])
                if '/' in name or '\\' in name or not name.lower().endswith('.ipa'):
                    self.send_error(403)
                    return
                fpath = os.path.join(DL_DIR, name)
                if not os.path.isfile(fpath):
                    fx_mirror_ipa(name)  # 版本升级后首次访问自动从 Release 补齐
                if not os.path.isfile(fpath):
                    self.send_error(404)
                    return
                self.send_response(200)
                self.send_header('Content-Type', 'application/octet-stream')
                self.send_header('Content-Disposition', 'attachment; filename*=UTF-8\'\'' + urllib.parse.quote(name))
                self.send_header('Cache-Control', 'no-store, must-revalidate')
                self.send_header('Content-Length', str(os.path.getsize(fpath)))
                self.end_headers()
                with open(fpath, 'rb') as f:
                    while True:
                        c = f.read(65536)
                        if not c:
                            break
                        self.wfile.write(c)
            elif path == '/shelf':
                self.resp(shelf_page(user, pc))
            elif path == '/history':
                self.resp(history_page(user, pc))
            elif path == '/settings':
                self.resp(settings_page(user, pc))
            elif path == '/stats':
                self.resp(stats_page(user, pc))
            elif path == '/category':
                self.resp(category_page(user, pc))
            elif path == '/game':
                try:
                    with open(os.path.join(BASE, 'soulknight.html'), 'rb') as f:
                        data = f.read()
                    self.send_response(200)
                    self.send_header('Content-Type', 'text/html; charset=utf-8')
                    self.send_header('Content-Length', str(len(data)))
                    self.send_header('Cache-Control', 'no-cache')
                    self.end_headers()
                    self.wfile.write(data)
                except OSError:
                    self.send_error(404)
            elif path == '/comic':
                cq = qs.get('q', [''])[0]
                coff = int(qs.get('offset', ['0'])[0] or 0)
                self.resp(comic_page(user, pc, cq, coff))
            elif path.startswith('/comic/read/'):
                parts = path.split('/')
                self.resp(comic_reader_page(parts[3] if len(parts) > 3 else '',
                                            parts[4] if len(parts) > 4 else '', user, pc))
            elif path == '/offline':
                obody = ('<div class="section-title">离线缓存</div>'
                         '<div id="offlinebox"></div>'
                         '<script>renderOffline();</script>')
                self.resp(page('离线缓存 - 枫阅', obody, tab='app', user=user, pc=pc))
            elif path == '/login':
                self.resp(login_page(user, pc))
            elif path == '/register':
                self.resp(register_page(user, pc))
            elif path == '/logout':
                self.resp(home('', pc), headers={'Set-Cookie': 'fy_sess=; Path=/; Max-Age=0'})
            elif path == '/app':
                self.resp(app_page(user))
            elif path == '/dlhelp':
                self.resp(simple_page('下载说明 - 枫阅', '如何保存小说', [
                    '<b>iPhone/iPad：</b>下载 EPUB 后用「图书」App 打开。',
                    '<b>TXT：</b>iOS 会直接显示文本，属系统限制。',
                    '<b>电脑：</b>TXT 和 EPUB 都能正常下载。'], user, pc))
            elif path == '/listenhelp':
                self.resp(simple_page('听书说明 - 枫阅', '枫阅听书', [
                    '阅读页点「听这一章」即可语音朗读。',
                    '支持晓晓/云希/晓伊 3 种音色。',
                    '首次生成需几十秒，之后缓存秒开。'], user, pc))
            elif path == '/about':
                self.resp(simple_page('关于 - 枫阅', '关于枫阅', [
                    '<b>应用介绍</b>：' + '枫阅是一款面向小说阅读场景的第三方客户端，主要围绕番茄小说内容提供移动端阅读入口。应用定位为概念验证，整体设计以轻量、简洁为主，方便读者在手机上集中浏览和阅读小说内容，适合希望体验第三方小说客户端的用户。它不作复杂扩展，重点放在基础阅读体验上，对喜欢网络文学、习惯使用轻量阅读工具的人群较为友好。应用默认直连官方接口，账号与云同步默认关闭，可在官方接口限频时按需开启体验优化。',
                    '<b>iPhone / iPad 兼容信息</b>：通用 App（UIDeviceFamily = iPhone + iPad），'
                    'ARMv7 架构，最低 iOS 6.0，竖屏布局。'
                    '支持 iPhone 4s / 5 / 5s / SE 及更早 32 位机型，iPad 2 / 3 / 4 / mini / Air 等 ARMv7 机型；'
                    'iPad 上为兼容布局，建议竖屏使用。',
                    '<b>枫灵Ai 应用介绍</b>：' + '枫灵Ai 是一款面向移动端对话场景的 AI 助手客户端，定位为轻量概念验证，整体设计简洁清爽，方便用户在手机上随时进行问答、写作与资料查询。应用支持多款免费模型切换、深度思考、智能搜索与图片输入，对话以流式方式逐字呈现，并可按会话分类保存；登录后可与枫阅共用账号，实现对话记录云端同步。它不作复杂扩展，重点放在基础对话体验上，适合希望随时体验轻量 AI 助手的用户。'], user, pc))
            elif path == '/feedback':
                self.resp(feedback_page(user, pc))
            elif path == '/messages':
                self.resp(messages_page(user, pc))
            elif path == '/qq':
                self.resp(linkstar_qq_page(user, pc, base))
            elif path == '/install':
                self.resp(install_page(user, pc, base))
            elif path == '/install-special':
                self.resp(install_special_page(user, pc, base))
            elif path == '/install-fengxin':
                self.resp(install_fengxin_page(user, pc, base))
            elif path == '/fengxin':
                self.resp(fengxin_intro_page(user, pc, base))
            elif path in ('/fxweb', '/fengxin-web'):
                self.resp(fengxin_web_page(user, pc))
            elif path == '/installremote':
                self.resp(install_remote_page(user, pc, base))
            elif path == '/installqq':
                self.resp(install_qq_page(user, pc, base))
            elif path == '/browsers':
                self.resp(browsers_page(user, pc, base))
            elif path.startswith('/msgimg/'):
                name = os.path.basename(path)
                fp = os.path.join(MSG_IMG_DIR, name)
                if name and re.match(r'^[A-Za-z0-9_.-]+$', name) and os.path.isfile(fp):
                    ext = name.rsplit('.', 1)[-1].lower()
                    ct = {'jpg': 'image/jpeg', 'jpeg': 'image/jpeg', 'png': 'image/png',
                          'gif': 'image/gif', 'webp': 'image/webp'}.get(ext, 'application/octet-stream')
                    with open(fp, 'rb') as f:
                        blob = f.read()
                    self.send_response(200)
                    self.send_header('Content-Type', ct)
                    self.send_header('Content-Length', str(len(blob)))
                    self.send_header('Cache-Control', 'public, max-age=86400')
                    self.end_headers()
                    self.wfile.write(blob)
                else:
                    self.send_error(404)
            elif path == '/cert/ISRG-Root-X2.crt':
                fp = os.path.join(DL_DIR, 'ISRG-Root-X2.crt')
                if os.path.isfile(fp):
                    self.send_response(200)
                    self.send_header('Content-Type', 'application/x-x509-ca-cert')
                    self.send_header('Content-Length', str(os.path.getsize(fp)))
                    self.send_header('Content-Disposition', 'attachment; filename="ISRG-Root-X2.crt"')
                    self.end_headers()
                    with open(fp, 'rb') as f:
                        self.wfile.write(f.read())
                else:
                    self.send_error(404)
            elif path == '/cert/ISRG-Root-YR.crt':
                fp = os.path.join(DL_DIR, 'ISRG-Root-YR.crt')
                if os.path.isfile(fp):
                    self.send_response(200)
                    self.send_header('Content-Type', 'application/x-x509-ca-cert')
                    self.send_header('Content-Length', str(os.path.getsize(fp)))
                    self.send_header('Content-Disposition', 'attachment; filename="ISRG-Root-YR.crt"')
                    self.end_headers()
                    with open(fp, 'rb') as f:
                        self.wfile.write(f.read())
                else:
                    self.send_error(404)
            elif path == '/manifest.plist':
                ipa_url = qs.get('url', ['/ipa/Fengyue-v0.8.81.ipa'])[0]
                if ipa_url.startswith('/'):
                    ipa_url = base + ipa_url
                fname = urllib.parse.unquote(ipa_url.split('?')[0].rsplit('/', 1)[-1])
                mv = re.search(r'v?(\d+\.\d+\.\d+(?:\.\d+)?)', fname)
                bver = qs.get('version', [mv.group(1) if mv else '0.8.81'])[0]
                bid = qs.get('bid', ['com.yl.com.fengyue.special' if 'Special' in fname
                                     else 'com.yl.com.fengyue.reader'])[0]
                ttl = qs.get('title', ['洋柿子小说' if 'Special' in fname else '枫阅'])[0]
                self.resp(manifest_plist(ipa_url, bundle_id=bid, bundle_version=bver, title=ttl),
                          ctype='application/xml; charset=utf-8')
            elif path == '/manifest-fengxin.plist':
                ipa_url = qs.get('url', ['/ipa/Fengxin-v0.1.43.ipa'])[0]
                if ipa_url.startswith('/'):
                    ipa_url = base + ipa_url
                self.resp(manifest_plist(ipa_url, bundle_id='com.yl.com.fengxin.messenger',
                                         bundle_version='0.1.43', title='枫信'),
                          ctype='application/xml; charset=utf-8')
            elif path == '/manifest-special.plist':
                ipa_url = qs.get('url', ['/ipa/FengyueSpecial-v1.0.69.ipa'])[0]
                if ipa_url.startswith('/'):
                    ipa_url = base + ipa_url
                self.resp(manifest_plist(ipa_url, bundle_id='com.yl.com.fengyue.special',
                                         bundle_version='1.0.69', title='洋柿子小说'),
                          ctype='application/xml; charset=utf-8')
            elif path == '/manifestchatbox.plist':
                ipa_url = qs.get('url', ['/ipa/ChatBox-v0.3.21.ipa'])[0]
                if ipa_url.startswith('/'):
                    ipa_url = base + ipa_url
                self.resp(manifest_plist(ipa_url, bundle_id='com.yl.fengling.ai',
                                         bundle_version='0.3.21', title='枫灵Ai'),
                          ctype='application/xml; charset=utf-8')
            elif path == '/manifest-game.plist':
                ipa_url = qs.get('url', ['/ipa/SoulDungeon-v1.0.2.ipa'])[0]
                if ipa_url.startswith('/'):
                    ipa_url = base + ipa_url
                self.resp(manifest_plist(ipa_url, bundle_id='com.yl.souldungeon',
                                         bundle_version='1.0.2', title='元气地牢'),
                          ctype='application/xml; charset=utf-8')
            elif path == '/manifestqq.plist':
                ipa_url = qs.get('url', ['/ipa/QQClient-v0.4.6.ipa'])[0]
                if ipa_url.startswith('/'):
                    ipa_url = base + ipa_url
                self.resp(manifest_plist(ipa_url,
                    bundle_id='com.fengyue.qqclient',
                    bundle_version='0.4.6',
                    title='Fengyue QQ'),
                    ctype='application/xml; charset=utf-8')
            elif path == '/favicon.ico':
                fp = os.path.join(BASE, 'favicon.ico')
                if os.path.isfile(fp):
                    self.resp(open(fp, 'rb').read(), ctype='image/x-icon')
                else:
                    self.send_error(404)
            elif path == '/apple-touch-icon.png':
                fp = os.path.join(BASE, 'apple-touch-icon.png')
                if os.path.isfile(fp):
                    self.resp(open(fp, 'rb').read(), ctype='image/png')
                else:
                    self.resp(open(os.path.join(BASE, 'favicon.ico'), 'rb').read(), ctype='image/x-icon')
            elif path == '/healthz':
                self.resp('ok', 'text/plain; charset=utf-8')
            elif path == '/api/bookdir':
                # 章节列表分段：?bid=&start=&count= -> 返回 <li>…</li> 片段 + has_more 标记
                bid = qs.get('bid', [''])[0]
                try:
                    start = int(qs.get('start', ['0'])[0])
                except ValueError:
                    start = 0
                try:
                    count = int(qs.get('count', ['20'])[0])
                except ValueError:
                    count = 20
                d = api(f'/api/v1/books/{bid}/directory') or {}
                items = _extract_items(d)
                total = len(items)
                end = min(start + count, total)
                _binfo = api(f'/api/v1/books/{bid}') or {}
                _fin = _binfo.get('title') or _binfo.get('book_name') or '小说目录'
                lis = []
                for j, it in enumerate(items[start:end]):
                    if not isinstance(it, dict):
                        continue
                    iid = it.get('item_id', '')
                    name = it.get('title') or ''
                    if (not name.strip()) or str(name).strip() == str(_fin).strip():
                        name = f'第{start + j + 1}章'
                    lis.append(f'<li><a href="/read/{bid}/{iid}"><div class="ttl">{html.escape(str(name))}</div></a></li>')
                has_more = end < total
                more_mark = '<div id="dirMore" style="display:none" data-hasmore="'+('1' if has_more else '0')+'"></div>'
                self.resp(''.join(lis) + more_mark, ctype='text/html; charset=utf-8')
            else:
                self.send_error(404)
        except BaseException as e:
            # 任何异常（含 SystemExit）都必须返回合法 HTTP 响应，避免 iOS Safari 报 HTTP/0.9
            try:
                self.resp(page('错误 - 枫阅', f'<div class="empty">出错了：{html.escape(str(e))}</div>', user=user, pc=pc))
            except Exception:
                pass

    def log_message(self, fmt, *args):
        pass


def lan_urls():
    """获取本机手机最可能连上的局域网 HTTP 前缀（Wi-Fi 192.168.1.x 优先），供 iOS 6/7 免证书安装。"""
    ips = []
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if not ip.startswith('127.') and ip not in ips:
                ips.append(ip)
    except Exception:
        pass
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(('8.8.8.8', 80))
        primary = s.getsockname()[0]
        s.close()
        if primary not in ips:
            ips.append(primary)
    except Exception:
        pass
    # 192.168.1.x 是家用 Wi-Fi 最常见网段，也是本机手机实际所连网段；虚拟网卡 192.168.2.x 排后
    ips.sort(key=lambda ip: (0 if ip.startswith('192.168.1.') else 1, ip))
    return [f'http://{ips[0]}:8091'] if ips else []

def lan_links(path):
    return '、'.join(f'<a href="{u}{path}" style="color:#EF5038;">{u}{path}</a>' for u in lan_urls())



def fengxin_web_page(user='', pc=False):
    """枫信网页版：群聊 / QQ 好友私聊 / App 内建群，首次加载同步每人最近 50 条历史，
    定时轮询 QQ 桥接回传的他人消息，支持文字与图片、未读提醒、群搜索与建群加群。"""
    css = r'''<style>
.fxw{display:flex;flex-direction:column;height:calc(100vh - 130px);min-height:460px;background:#f7f4ef;border:1px solid #e6e0d8;border-radius:10px;overflow:hidden;color:#2f2a25;font-size:13px;}
.fxw-login{max-width:340px;margin:36px auto;padding:22px;background:#fff;border:1px solid #e6e0d8;border-radius:10px;text-align:center;}
.fxw-login h2{margin:0 0 6px;font-size:19px;color:#ef5038;}
.fxw-login .fxw-desc{color:#8b8278;font-size:12px;line-height:1.6;margin-bottom:16px;}
.fxw-login input{display:block;width:100%;box-sizing:border-box;margin:8px 0;padding:10px;border:1px solid #ddd5ca;border-radius:6px;font-size:14px;background:#fdfbf8;}
.fxw-login button,.fxw-btn{display:inline-block;padding:9px 14px;border:0;border-radius:6px;background:#ef5038;color:#fff;font-size:13px;cursor:pointer;margin:4px 2px;}
.fxw-login button.ghost,.fxw-btn.ghost{background:#eae4dc;color:#4a423a;}
.fxw-err{color:#c0392b;font-size:12px;min-height:18px;}
.fxw-body{display:flex;flex:1;min-height:0;}
.fxw-side{width:230px;flex-shrink:0;border-right:1px solid #e6e0d8;background:#fbf9f5;display:flex;flex-direction:column;}
.fxw-side-h{padding:10px 12px;border-bottom:1px solid #ece6dd;background:#f3eee7;}
.fxw-side-h b{color:#ef5038;font-size:14px;}
.fxw-sync{font-size:11px;color:#8b8278;margin-top:4px;line-height:1.4;}
.fxw-dot{display:inline-block;width:7px;height:7px;border-radius:50%;background:#48a868;margin-right:4px;}
.fxw-tabs{display:flex;border-bottom:1px solid #ece6dd;}
.fxw-tabs a{flex:1;text-align:center;padding:8px 0;color:#7c7268;text-decoration:none;font-size:12px;}
.fxw-tabs a.on{color:#ef5038;border-bottom:2px solid #ef5038;background:#fff;font-weight:bold;}
.fxw-find{width:calc(100% - 16px);margin:8px;padding:7px 9px;border:1px solid #e2dad0;border-radius:6px;font-size:12px;background:#fff;}
.fxw-list{flex:1;overflow-y:auto;}
.fxw-item{padding:9px 12px;border-bottom:1px solid #efeae2;cursor:pointer;position:relative;}
.fxw-item.on{background:#fff3ef;border-left:3px solid #ef5038;padding-left:9px;}
.fxw-item-n{font-weight:bold;font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}
.fxw-item-p{font-size:11px;color:#9a9085;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;margin-top:3px;}
.fxw-badge{position:absolute;right:10px;top:10px;min-width:17px;height:17px;line-height:17px;text-align:center;border-radius:9px;background:#ef5038;color:#fff;font-size:10px;padding:0 4px;}
.fxw-side-f{padding:8px;border-top:1px solid #ece6dd;background:#f7f3ed;}
.fxw-side-f .fxw-btn{padding:6px 8px;font-size:11px;}
.fxw-main{flex:1;display:flex;flex-direction:column;min-width:0;background:#fff;}
.fxw-h{padding:10px 14px;border-bottom:1px solid #ece6dd;background:#faf7f2;}
.fxw-h b{font-size:14px;color:#2f2a25;}
.fxw-h span{font-size:11px;color:#9a9085;margin-left:8px;}
.fxw-msgs{flex:1;overflow-y:auto;padding:12px;background:#fdfbf8;}
.fxw-row{margin:0 0 12px;}
.fxw-row.me{text-align:right;}
.fxw-who{font-size:11px;color:#9a9085;margin:0 0 3px;}
.fxw-bub{display:inline-block;max-width:78%;padding:8px 11px;border-radius:8px;background:#fff;border:1px solid #e8e1d7;text-align:left;line-height:1.55;word-break:break-word;white-space:pre-wrap;}
.fxw-row.me .fxw-bub{background:#ef5038;border-color:#ef5038;color:#fff;}
.fxw-bub img{max-width:100%;max-height:220px;border-radius:5px;display:block;margin-top:5px;}
.fxw-meta{font-size:10px;color:#b0a79c;margin-top:2px;}
.fxw-bar{display:flex;gap:6px;padding:9px;border-top:1px solid #ece6dd;background:#f7f3ed;}
.fxw-bar input[type=text]{flex:1;min-width:0;padding:9px;border:1px solid #ddd5ca;border-radius:6px;font-size:13px;background:#fff;}
.fxw-bar label.fxw-pick{padding:9px 10px;border:1px solid #ddd5ca;border-radius:6px;background:#fff;cursor:pointer;color:#ef5038;}
.fxw-bar .fxw-btn{padding:9px 14px;}
.fxw-tip{padding:18px;text-align:center;color:#a09589;font-size:12px;line-height:1.8;}
.fxw-toast{position:fixed;left:50%;bottom:76px;transform:translateX(-50%);background:rgba(47,42,37,.92);color:#fff;padding:9px 16px;border-radius:18px;font-size:12px;display:none;z-index:999;}
@media(max-width:640px){.fxw{height:auto;min-height:calc(100vh - 130px);}.fxw-body{flex-direction:column;}.fxw-side{width:100%;height:190px;border-right:0;border-bottom:1px solid #e6e0d8;}.fxw-main{height:calc(100vh - 330px);min-height:340px;}.fxw-tabs a{padding:6px 0;}}
</style>'''
    js = r'''<script>
var FXW={tok:"",user:"",qq:"",groups:[],friends:[],appGroups:[],convs:{},cur:"",tab:"group",find:"",lastPoll:0,busy:false};
function fxwEsc(s){return String(s==null?"":s).replace(/&/g,"&amp;").replace(/</g,"&lt;").replace(/>/g,"&gt;").replace(/"/g,"&quot;");}
function fxwToast(t){var e=document.getElementById("fxwToast");if(!e)return;e.textContent=t;e.style.display="block";setTimeout(function(){e.style.display="none";},2600);}
function fxwApi(method,sub,obj,cb){
  var x=new XMLHttpRequest(),p=[],k;
  if(FXW.tok)p.push("token="+encodeURIComponent(FXW.tok));
  if(method==="GET"){for(k in obj){if(obj.hasOwnProperty(k))p.push(k+"="+encodeURIComponent(obj[k]));}}
  x.open(method,"/api/fengxin/"+sub+(p.length?"?"+p.join("&"):""),true);
  if(method==="POST"){x.setRequestHeader("Content-Type","application/json");var d={};for(k in obj){if(obj.hasOwnProperty(k))d[k]=obj[k];}d.token=FXW.tok;x.send(JSON.stringify(d));}else x.send();
  x.onreadystatechange=function(){if(x.readyState!==4)return;var j={};try{j=JSON.parse(x.responseText);}catch(e){cb({code:-1,msg:"服务响应异常"});return;}cb(j);};
}
function fxwKey(kind,id){return kind+":"+String(id);}
function fxwConv(kind,id,name){var k=fxwKey(kind,id);if(!FXW.convs[k])FXW.convs[k]={kind:kind,id:String(id),name:name||id,msgs:[],lastId:0,unread:0};return FXW.convs[k];}
function fxwName(m){
  return m.sender_name||m.from_nick||m.sender_user||m.from_qq||m.sender_qq||m.nick||"QQ好友";
}
function fxwMine(m){
  var s=String(m.sender_user||m.from_qq||m.sender_qq||"");
  return !!(s&&(s===FXW.user||s===FXW.qq));
}
function fxwBody(m){
  var t=String(m.text||""),img=m.image_b64?"<img src=\"data:image/jpeg;base64,"+m.image_b64+"\">":"";
  return fxwEsc(t).replace(/(https?:\/\/[^\s<]+)/g,'<a href="$1" target="_blank">$1</a>')+img;
}
function fxwlogin(){
  var u=document.getElementById("fxwUser").value.replace(/^\s+|\s+$/g,"");
  var p=document.getElementById("fxwPass").value;
  var err=document.getElementById("fxwErr");err.textContent="";
  var x=new XMLHttpRequest();x.open("POST","/api/fengxin/web_login",true);x.setRequestHeader("Content-Type","application/json");
  x.onreadystatechange=function(){if(x.readyState!==4)return;var j={};try{j=JSON.parse(x.responseText);}catch(e){err.textContent="登录失败";return;}
    if(j.code===0){FXW.tok=j.token;FXW.user=j.user;FXW.qq=j.qq||"";try{localStorage.setItem("fxw_tok",FXW.tok);localStorage.setItem("fxw_user",FXW.user);}catch(e){}fxwBoot();}
    else err.textContent=j.msg||"登录失败";};
  x.send(JSON.stringify({user:u,password:p}));
}
function fxwLogout(){FXW.tok="";FXW.convs={};FXW.cur="";try{localStorage.removeItem("fxw_tok");}catch(e){}
  document.getElementById("fxwLogin").style.display="block";document.getElementById("fxwMain").style.display="none";}
function fxwBoot(){
  fxwApi("GET","web_bootstrap",{},function(j){
    if(j.code!==0){fxwToast(j.msg||"同步失败");return;}
    document.getElementById("fxwLogin").style.display="none";
    document.getElementById("fxwMain").style.display="flex";
    FXW.groups=j.groups||[];FXW.friends=j.friends||[];FXW.appGroups=j.app_groups||[];
    var cvs=j.conversations||{},k,ms,c,last;
    for(k in cvs){if(!cvs.hasOwnProperty(k))continue;ms=cvs[k];var parts=k.split(":"),kind=parts[0],id=parts.slice(1).join(":");
      c=fxwConv(kind,id,fxwGroupName(id));c.msgs=ms;last=0;for(var i=0;i<ms.length;i++){if(Number(ms[i].id)>last)last=Number(ms[i].id);}c.lastId=last;}
    fxwRenderSync(j.bridge);fxwRenderList();
    var defs=j.default_groups||["175622735"];
    var firstKey=fxwKey("group",defs[0]||"175622735");
    if(FXW.convs[firstKey])fxwSelect(firstKey);else fxwLoad("group",defs[0]||"175622735",fxwGroupName(defs[0]));
    if(j.init_sync)fxwToast("已同步最近 "+j.history_limit+" 条历史消息，并开启他人消息实时回传");
    FXW.lastPoll=Date.now();
  });
}
function fxwGroupName(id){for(var i=0;i<FXW.groups.length;i++){if(String(FXW.groups[i].group_id)===String(id))return FXW.groups[i].group_name||id;}
  if(String(id)==="175622735")return "枫系列软件交流群";if(String(id)==="930643297")return "iOSIPA软件网 1 群";return "群 "+id;}
function fxwRenderSync(b){
  var e=document.getElementById("fxwSync");if(!e)return;
  if(!b){e.innerHTML='<span class="fxw-dot"></span>QQ 桥接同步中…';return;}
  var t=b.last_sync?new Date(b.last_sync*1000):new Date();
  e.innerHTML='<span class="fxw-dot"></span>QQ 桥接在线 · 5分钟内 '+b.recent_5m+' 条 · 最新 #'+(b.last_id||0)+' ('+("0"+t.getHours()).slice(-2)+":"+("0"+t.getMinutes()).slice(-2)+")";
}
function fxwListItems(){
  var out=[],k,c,last,i,item,hit;
  for(k in FXW.convs){if(!FXW.convs.hasOwnProperty(k))continue;c=FXW.convs[k];
    if(c.kind!==FXW.tab)continue;
    last=c.msgs.length?c.msgs[c.msgs.length-1]:"";
    var prev=last?fxwName(last)+"："+String(last.text||(last.image_b64?"[图片]":"")):"暂无消息，点我开始聊天";
    hit=!FXW.find||(String(c.name).toLowerCase().indexOf(FXW.find)>=0)||(prev.toLowerCase().indexOf(FXW.find)>=0);
    if(!hit)continue;
    out.push('<div class="fxw-item'+(FXW.cur===k?" on":"")+'" onclick="fxwSelect(\''+k.replace(/'/g,"\\'")+'\')"><div class="fxw-item-n">'+fxwEsc(c.name)+'</div><div class="fxw-item-p">'+fxwEsc(prev.slice(0,60))+'</div>'+(c.unread?'<span class="fxw-badge">'+c.unread+'</span>':'')+'</div>');
  }
  if(FXW.tab==="qq_dm")for(i=0;i<FXW.friends.length;i++){var fr=FXW.friends[i],fk=fxwKey("qq_dm",fr.peer_qq);if(!FXW.convs[fk])fxwConv("qq_dm",fr.peer_qq,fr.peer_name||fr.peer_qq);if(!FXW.find||String(fr.peer_name||fr.peer_qq).toLowerCase().indexOf(FXW.find)>=0){if(!document.getElementById("fxwItem_"+fr.peer_qq))out.push('<div class="fxw-item" id="fxwItem_'+fr.peer_qq+'" onclick="fxwSelect(\''+fk+'\')"><div class="fxw-item-n">'+fxwEsc(fr.peer_name||fr.peer_qq)+'</div><div class="fxw-item-p">QQ 好友 · 点击加载聊天记录</div></div>');}}
  return out.join("");
}
function fxwRenderList(){
  var l=document.getElementById("fxwList");if(!l)return;
  var tabs=document.getElementById("fxwTabs").getElementsByTagName("a");
  for(var i=0;i<tabs.length;i++){tabs[i].className=(tabs[i].getAttribute("data-tab")===FXW.tab)?"on":"";}
  var h=fxwListItems();l.innerHTML=h||'<div class="fxw-tip">没有匹配的会话</div>';
}
function fxwRenderMsgs(){
  var box=document.getElementById("fxwMsgs"),t=document.getElementById("fxwTitle"),s=document.getElementById("fxwSub");
  var c=FXW.convs[FXW.cur];
  if(!c){box.innerHTML='<div class="fxw-tip">选择一个群或好友开始聊天<br>历史消息会在首次进入时自动同步最近 50 条</div>';t.textContent="枫信网页版";s.textContent="";return;}
  t.textContent=c.name;s.textContent=(c.kind==="qq_dm"?"QQ 好友私聊":(c.kind==="app_group"?"App 内建群":"QQ 群同步"))+" · "+c.msgs.length+" 条";
  if(!c.msgs.length){box.innerHTML='<div class="fxw-tip">暂无消息，发一条试试<br>群里其他人发的消息会自动同步回来</div>';return;}
  var h="",i,m,tm,cls;
  for(i=0;i<c.msgs.length;i++){m=c.msgs[i];tm=m.created_at?new Date(m.created_at*1000):new Date();
    cls=fxwMine(m)?"fxw-row me":"fxw-row";
    h+='<div class="'+cls+'"><div class="fxw-who">'+fxwEsc(fxwName(m))+'</div><div class="fxw-bub">'+fxwBody(m)+'</div>'
      +'<div class="fxw-meta">'+("0"+tm.getHours()).slice(-2)+":"+("0"+tm.getMinutes()).slice(-2)+(m.status==="failed"?" · 发送失败":"")+'</div></div>';}
  box.innerHTML=h;box.scrollTop=box.scrollHeight;
}
function fxwSelect(k){FXW.cur=k;FXW.convs[k].unread=0;fxwRenderList();fxwRenderMsgs();
  var c=FXW.convs[k];fxwApi("GET","web_messages",{kind:c.kind,id:c.id,since:c.lastId},function(j){
    if(j.code!==0)return;fxwMerge(c,j.messages||[]);fxwRenderMsgs();fxwRenderList();});
  fxwApi("POST","web_read",{kind:c.kind,id:c.id,upto:c.lastId},function(){});}
function fxwLoad(kind,id,name){
  var c=fxwConv(kind,id,name);FXW.cur=c.kind+":"+c.id;c.unread=0;fxwRenderList();fxwRenderMsgs();
  fxwApi("GET","web_messages",{kind:kind,id:id,since:0,limit:50},function(j){
    if(j.code!==0){fxwToast(j.msg||"加载失败");return;}c.msgs=[];c.lastId=0;fxwMerge(c,j.messages||[]);fxwRenderMsgs();fxwRenderList();});
}
function fxwMerge(c,ms){var seen={},i,m,id,fresh=false;for(i=0;i<c.msgs.length;i++)seen[String(c.msgs[i].id)]=1;
  for(i=0;i<ms.length;i++){m=ms[i];id=String(m.id);if(!id||seen[id])continue;seen[id]=1;c.msgs.push(m);fresh=true;if(Number(id)>c.lastId)c.lastId=Number(id);}
  if(fresh){c.msgs.sort(function(a,b){return Number(a.id)-Number(b.id);});fxwApi("POST","web_read",{kind:c.kind,id:c.id,upto:c.lastId},function(){});}return fresh;}
function fxwTab(t){FXW.tab=t;fxwRenderList();}
function fxwFindChange(v){FXW.find=String(v||"").toLowerCase().replace(/^\s+|\s+$/g,"");fxwRenderList();}
function fxwPoll(){
  if(!FXW.tok)return;
  var k,c,n=0;
  for(k in FXW.convs){if(!FXW.convs.hasOwnProperty(k))continue;c=FXW.convs[k];
    (function(cc){fxwApi("GET","web_messages",{kind:cc.kind,id:cc.id,since:cc.lastId},function(j){
      if(j.code!==0)return;var fresh=fxwMerge(cc,j.messages||[]);
      if(fresh&&FXW.cur!==cc.kind+":"+cc.id)cc.unread+=1;
      if(fresh){fxwRenderList();if(FXW.cur===cc.kind+":"+cc.id)fxwRenderMsgs();}
    });})(c);n++;if(n>12)break;}
  fxwApi("GET","web_state",{},function(j){if(j.code===0)fxwRenderSync(j.bridge);});
}
function fxwCompress(file,cb){try{var fr=new FileReader();fr.onload=function(){var img=new Image();img.onload=function(){try{var mw=900,mh=900,w=img.width,h=img.height;
  if(w>mw||h>mh){var r=Math.min(mw/w,mh/h);w=Math.round(w*r);h=Math.round(h*r);}
  var cv=document.createElement("canvas");cv.width=w;cv.height=h;cv.getContext("2d").drawImage(img,0,0,w,h);
  var d=cv.toDataURL("image/jpeg",0.72);if(d.length>600000)d=cv.toDataURL("image/jpeg",0.45);
  cb(d.split(",")[1]||"");}catch(e){cb("");}};img.onerror=function(){cb("");};img.src=fr.result;};fr.onerror=function(){cb("");};fr.readAsDataURL(file);}catch(e){cb("");}}
function fxwPick(inp){var fs=inp.files||[];if(!fs.length)return;var w=document.getElementById("fxwWait");if(w)w.textContent="图片处理中…";
  fxwCompress(fs[0],function(b64){if(w)w.textContent="";if(b64)FXW.pendingImg=b64;else fxwToast("图片读取失败");});try{inp.value="";}catch(e){}}
function fxwSend(){
  if(!FXW.cur){fxwToast("请先选择会话");return;}
  var c=FXW.convs[FXW.cur],i=document.getElementById("fxwText"),txt=i?i.value.replace(/^\s+|\s+$/g,""):"",img=FXW.pendingImg||"";
  if(!txt&&!img)return;if(FXW.busy)return;FXW.busy=true;if(i)i.value="";FXW.pendingImg="";
  var w=document.getElementById("fxwWait");if(w)w.textContent="发送中…";
  fxwApi("POST","web_send",{kind:c.kind,id:c.id,text:txt,image_b64:img},function(j){
    FXW.busy=false;if(w)w.textContent="";
    if(j.code===0){if(j.message){fxwMerge(c,[j.message]);fxwRenderMsgs();fxwRenderList();}else fxwPoll();}
    else{if(i&&!i.value)i.value=txt;fxwToast(j.msg||"发送失败，可重试");}});
}
function fxwNewGroup(){var n=prompt("输入 App 内建群名称：","");if(!n||!n.replace(/\s/g,""))return;
  fxwApi("POST","web_group_create",{name:n},function(j){if(j.code===0){fxwToast("建群成功："+n);fxwApi("GET","web_bootstrap",{},function(b){if(b.code===0){FXW.appGroups=b.app_groups||[];fxwLoad("app_group",j.group.group_code,j.group.name);}});}else fxwToast(j.msg||"建群失败");});}
function fxwJoinGroup(){var c=prompt("输入好友的 App 群号（6 位数字）：","");if(!c)return;
  fxwApi("POST","web_group_join",{code:c},function(j){if(j.code===0){fxwToast("已加入群");fxwLoad("app_group",j.group.group_code,j.group.name);}else fxwToast(j.msg||"加群失败");});}
function fxwSearchAll(){var q=prompt("搜索已同步的聊天记录（关键词）：","");if(!q)return;q=q.toLowerCase();
  var h="",k,c,i,m,hit=0;
  for(k in FXW.convs){if(!FXW.convs.hasOwnProperty(k))continue;c=FXW.convs[k];
    for(i=0;i<c.msgs.length;i++){m=c.msgs[i];if(String(m.text||"").toLowerCase().indexOf(q)>=0){
      var tm=m.created_at?new Date(m.created_at*1000):new Date();
      h+='<div class="fxw-row"><div class="fxw-who">['+fxwEsc(c.name)+'] '+fxwEsc(fxwName(m))+'</div><div class="fxw-bub">'+fxwBody(m)+'</div><div class="fxw-meta">'+("0"+tm.getHours()).slice(-2)+":"+("0"+tm.getMinutes()).slice(-2)+'</div></div>';hit++;}}}
  document.getElementById("fxwMsgs").innerHTML=h?'<div class="fxw-tip">找到 '+hit+' 条包含「'+fxwEsc(q)+'」的记录</div>'+h:'<div class="fxw-tip">没有找到包含「'+fxwEsc(q)+'」的记录</div>';
  document.getElementById("fxwTitle").textContent="搜索结果";}
(function(){
  try{var t=localStorage.getItem("fxw_tok");if(t){FXW.tok=t;FXW.user=localStorage.getItem("fxw_user")||"";fxwBoot();}}catch(e){}
  setInterval(fxwPoll,3500);
})();
</script>'''
    body = (f'<div class="fxw" id="fxwRoot">'
            '<div class="fxw-login" id="fxwLogin" style="display:none">'
            '<h2>枫信 · 网页版</h2>'
            '<div class="fxw-desc">与 iOS 枫信共用同一账号与 QQ 机器人桥接<br>首次加载自动同步每人最近 50 条历史，他人消息实时回传</div>'
            '<input id="fxwUser" placeholder="枫信用户名" autocapitalize="off">'
            '<input id="fxwPass" type="password" placeholder="密码">'
            '<button onclick="fxwlogin()">登录并进入</button>'
            '<button class="ghost" onclick="fxwlogin()">用已登录枫阅身份进入</button>'
            '<div class="fxw-err" id="fxwErr"></div>'
            '</div>'
            '<div class="fxw-body" id="fxwMain" style="display:none">'
            '<div class="fxw-side">'
            '<div class="fxw-side-h"><b>枫信 Web</b> <span id="fxwWait" style="color:#ef5038;font-size:11px;"></span>'
            f'<div class="fxw-sync" id="fxwSync">正在连接 QQ 桥接…</div>'
            f'<div class="fxw-sync">账号：{html.escape(user or "未登录")} · <a href="javascript:fxwLogout()">切换账号</a></div></div>'
            '<div class="fxw-tabs" id="fxwTabs">'
            '<a href="javascript:fxwTab(\'group\')" data-tab="group" class="on">群聊</a>'
            '<a href="javascript:fxwTab(\'qq_dm\')" data-tab="qq_dm">QQ好友</a>'
            '<a href="javascript:fxwTab(\'app_group\')" data-tab="app_group">App群</a></div>'
            '<input class="fxw-find" id="fxwFind" placeholder="筛选会话…" oninput="fxwFindChange(this.value)">'
            '<div class="fxw-list" id="fxwList"></div>'
            '<div class="fxw-side-f">'
            '<input type="button" class="fxw-btn" value="建群" onclick="fxwNewGroup()">'
            '<input type="button" class="fxw-btn ghost" value="加群" onclick="fxwJoinGroup()">'
            '<input type="button" class="fxw-btn ghost" value="搜记录" onclick="fxwSearchAll()">'
            '</div></div>'
            '<div class="fxw-main">'
            '<div class="fxw-h"><b id="fxwTitle">枫信网页版</b><span id="fxwSub"></span></div>'
            '<div class="fxw-msgs" id="fxwMsgs"></div>'
            '<div class="fxw-bar">'
            '<label class="fxw-pick" for="fxwImg">图</label>'
            '<input type="file" id="fxwImg" accept="image/*" style="display:none" onchange="fxwPick(this)">'
            '<input type="text" id="fxwText" placeholder="输入消息，Enter 发送…" onkeydown="if(event.keyCode===13){fxwSend();}">'
            '<input type="button" class="fxw-btn" value="发送" onclick="fxwSend()">'
            '</div></div></div></div><div class="fxw-toast" id="fxwToast"></div>' + css + js)
    if pc:
        return pc_page('枫信网页版 - 枫阅', f'<h2 class="pc-head">枫信网页版</h2>{body}', 'app', user)
    return page('枫信网页版 - 枫阅', body, tab='app', user=user)


def install_fengxin_page(user='', pc=False, base=''):
    """枫信安装页：QQ 机器人转达 + 原生聊天双模式。"""
    ipa_url = '/ipa/Fengxin-v0.1.43.ipa'
    inst_base = base or OTA_BASE
    plist_url = inst_base + '/manifest-fengxin.plist?url=' + urllib.parse.quote(inst_base + ipa_url, safe='')
    install_link = f'itms-services://?action=download-manifest&url={urllib.parse.quote(plist_url, safe="")}'
    body = ('<div class="art">'
            '<h2>枫信 v0.1.43</h2>'
            '<div class="meta">v0.1.43 · iPhone / iPad 通用 · armv7 · iOS 6.0 - 9.3.6</div>'
            '<div class="tip" style="margin-top:12px;">'
            '加 QQ / 群后向机器人注册 · 机器人代为加好友与转达消息 · 好友也用枫信即可原生聊天<br>'
            '也可以直接用 <a href="/fxweb" style="color:#EF5038;"><b>枫信网页版</b></a> 收发消息（自动同步最近 50 条历史与他人消息）'
            '</div>'
            f'<a class="nav pc-btn red" href="{install_link}" style="display:block;width:220px;margin:16px auto;text-align:center;">一键安装 枫信</a>'
            f'<a class="nav pc-btn gray" href="{ipa_url}" style="display:block;width:220px;margin:0 auto;text-align:center;">直接下载 IPA 文件</a>'
            '<div class="tip" style="margin-top:14px;">'
            '若提示「此时无法安装」：先安装 <a href="/cert/ISRG-Root-YR.crt" style="color:#EF5038;">Root YR 根证书</a> 并信任；'
            '如仍失败，再安装 <a href="/cert/ISRG-Root-X2.crt" style="color:#EF5038;">Root X2 根证书</a>；'
            f'本页已直连 lyfl:9394 无跳转，或同一 Wi-Fi 下改用 {lan_links("/install-fengxin")} 安装。'
            '</div>'
            '<div style="margin-top:12px;">'
            '<a class="nav pc-btn gray" href="/fengxin" style="display:block;width:220px;margin:0 auto;text-align:center;">使用说明与机器人对接</a>'
            '<a class="nav pc-btn gray" href="/" style="display:block;width:220px;margin:10px auto 0;text-align:center;">返回首页</a>'
            '</div></div>')
    if pc:
        return pc_page('安装 枫信', f'<div class="pc-art">{body}</div>', 'app', user)
    return page('安装 枫信', body, tab='app', user=user, pc=pc)


def fengxin_intro_page(user='', pc=False, base=''):
    """枫信使用说明 + QQ 机器人对接协议。"""
    bot = fengxin_db.config_get('bot_qq') or '待配置'
    grp = fengxin_db.config_get('group_qq') or '待配置'
    body = ('<div class="art">'
            '<h2>枫信 · 使用说明</h2>'
            '<div class="meta">iOS 6.0 - 9.3.6 · 最低标准 iOS 6.1.3</div>'
            '<div class="tip" style="margin-top:12px;">'
            f'当前机器人 QQ：<b>{html.escape(bot)}</b>　群号：<b>{html.escape(grp)}</b>'
            '</div>'
            '<h3 style="margin:16px 0 6px;">三步开始</h3>'
            '<div class="tip">1. 给机器人发 <b>注册枫信 用户名 密码</b>，注册成功后机器人回复使用提示。<br>'
            '2. 注册即默认加入群 <b>175622735</b>（枫系列软件交流群）。<br>'
            '3. 在 App 内发消息，群里显示「用户名: 内容」；群里人发的消息会自动同步回 App。<br>'
            '4. 给机器人发「加好友 QQ号」（对方须是机器人好友），即可在 App 与他私聊，消息显示为「用户名: 内容」，回复同步回来。<br>5. App 内可建群（仅 App 端用户可加入），支持发送图片。</div>'
            '<h3 style="margin:16px 0 6px;">QQ 机器人对接接口</h3>'
            '<div class="tip" style="font-size:12px;line-height:1.7;">'
            '· 取待办：<code>GET /api/fengxin/bot_queue</code>（返回 register / add_friend / relay 指令）<br>'
            '· 回报完成：<code>POST /api/fengxin/bot_ack</code> 参数 id, status=done<br>'
            '· 回传 QQ 回复：<code>POST /api/fengxin/inbound</code> 参数 bot_qq, from_qq, to_qq, text<br>'
            '· 配置机器人：<code>POST /api/fengxin/config</code> 参数 bot_qq, group_qq, welcome<br>'
            '· App 端注册/拉取：<code>/api/fengxin/register</code>、<code>/api/fengxin/contacts</code>、'
            '<code>/api/fengxin/friend_req</code>、<code>/api/fengxin/send</code>、'
            '<code>/api/fengxin/pull?qq=&amp;since=</code>'
            '</div>'
            f'<a class="nav pc-btn red" href="/fxweb" style="display:block;width:220px;margin:16px auto;text-align:center;">打开 枫信网页版</a>'
            f'<a class="nav pc-btn gray" href="/install-fengxin" style="display:block;width:220px;margin:10px auto 0;text-align:center;">安装 枫信 iOS 客户端</a>'
            '<a class="nav pc-btn gray" href="/" style="display:block;width:220px;margin:10px auto 0;text-align:center;">返回首页</a>'
            '</div>')
    if pc:
        return pc_page('枫信 · 说明', f'<div class="pc-art">{body}</div>', 'app', user)
    return page('枫信 · 说明', body, tab='app', user=user, pc=pc)

def install_page(user='', pc=False, base=''):
    """IPA 安装页：类 88ipa 一键安装，iOS 通过 itms-services 协议下载安装。"""
    ipa_url = '/ipa/Fengyue-v0.8.81.ipa'
    # iOS itms-services 要求 plist 与 IPA 均为绝对 URL
    inst_base = base or OTA_BASE
    plist_url = inst_base + '/manifest.plist?v=0.8.81&url=' + urllib.parse.quote(inst_base + ipa_url, safe='')
    install_link = f'itms-services://?action=download-manifest&url={urllib.parse.quote(plist_url, safe="")}'
    direct_link = '/ipa/Fengyue-v0.8.81.ipa'
    desktop_link = '/dl/FinkReader-1.0.4-x64.Setup.exe'
    desktop_block = (
        '<div style="margin-top:16px;padding:14px;background:#f4f1ee;border-radius:8px;">'
        '<h3 style="font-size:15px;margin-bottom:8px;">桌面端（Windows）</h3>'
        '<div class="meta">无需 .NET，Rust + GPUI 原生窗口，Win7 Aero / Win10 Fluent 双主题</div>'
        f'<a class="nav pc-btn red" href="{desktop_link}" style="display:block;width:220px;margin:10px auto 0;text-align:center;">下载桌面版 v1.0.4</a>'
        '</div>')
    cb_plist = base + '/manifestchatbox.plist?v=0.3.21'
    cb_link = f'itms-services://?action=download-manifest&url={urllib.parse.quote(cb_plist, safe="")}'
    chatbox_block = (
        '<div style="margin-top:16px;padding:14px;background:#eef1ff;border-radius:8px;">'
        '<h3 style="font-size:15px;margin-bottom:8px;">枫灵Ai · 类 DeepSeek 对话应用</h3>'
        '<div class="meta">v0.3.21 · Kilo 免费模型 · 流式输出 / 视觉输入 / 多会话</div>'
        '<div style="font-size:13px;line-height:1.7;margin:8px 0;">'+'枫灵Ai 是一款面向移动端对话场景的 AI 助手客户端，定位为轻量概念验证，整体设计简洁清爽，方便用户在手机上随时进行问答、写作与资料查询。应用支持多款免费模型切换、深度思考、智能搜索与图片输入，对话以流式方式逐字呈现，并可按会话分类保存；登录后可与枫阅共用账号，实现对话记录云端同步。它不作复杂扩展，重点放在基础对话体验上，适合希望随时体验轻量 AI 助手的用户。'+'</div>'
        f'<a class="nav pc-btn red" href="{cb_link}" style="display:block;width:220px;margin:10px auto 0;text-align:center;">一键安装 枫灵Ai</a>'
        '<a class="nav pc-btn gray" href="/ipa/ChatBox-v0.3.21.ipa" style="display:block;width:220px;margin:8px auto 0;text-align:center;">直接下载 枫灵Ai IPA</a>'
        '</div>')
    special_block = (
        '<div style="margin-top:16px;padding:14px;background:#FFF1EE;border-radius:8px;">'
        '<h3 style="font-size:15px;margin-bottom:8px;">洋柿子小说 · 原生版</h3>'
        '<div class="meta">v1.0.69 · 本地阅读 · iPhone / iPad 通用 · armv7 · iOS 6.0 - 9.3.6</div>'
        + (f'<a class="nav pc-btn red" href="/install-special" style="display:block;width:220px;margin:10px auto 0;text-align:center;">前往安装 洋柿子小说</a>'
           if not pc else f'<a class="nav pc-btn red" href="/install-special?pc=1" style="display:block;width:220px;margin:10px auto 0;text-align:center;">前往安装 洋柿子小说</a>')
        + '</div>')
    game_plist = base + '/manifest-game.plist?v=1.0.2'
    game_link = f'itms-services://?action=download-manifest&url={urllib.parse.quote(game_plist, safe="")}'
    game_block = (
        '<div style="margin-top:16px;padding:14px;background:#EAF6F2;border-radius:8px;">'
        '<h3 style="font-size:15px;margin-bottom:8px;">元气地牢 · 原生像素 Roguelike 游戏</h3>'
        '<div class="meta">v1.0.2 · iPhone / iPad 通用 · armv7 · iOS 6.0 - 9.3.6</div>'
        '<div style="font-size:13px;line-height:1.7;margin:8px 0;">元气地牢是一款原生像素风地牢射击游戏：5 名偏科英雄、18 把六档稀有度武器、12 项天赋、5×5 随机关卡、自动瞄准与双拇指操作、清房开门、宠物跟随、商店工匠与 Boss 弹幕，支持本地存档，也可在浏览器中直接游玩 /game。</div>'
        f'<a class="nav pc-btn red" href="{game_link}" style="display:block;width:220px;margin:10px auto 0;text-align:center;">一键安装 元气地牢</a>'
        '<a class="nav pc-btn gray" href="/ipa/SoulDungeon-v1.0.2.ipa" style="display:block;width:220px;margin:8px auto 0;text-align:center;">直接下载 元气地牢 IPA</a>'
        '<a class="nav pc-btn gray" href="/game" style="display:block;width:220px;margin:8px auto 0;text-align:center;">在浏览器试玩</a>'
        '</div>')
    compat_block = (
        '<div style="margin-top:16px;padding:14px;background:#FFF9EE;border-radius:8px;">'
        '<h3 style="font-size:15px;margin-bottom:8px;">提示「此时无法安装」？</h3>'
        '<div class="meta">iOS 6–9 老设备可能不信任外网 HTTPS 新根证书，按下面任一方式处理：</div>'
        '<div style="font-size:13px;line-height:1.8;margin:8px 0;">'
        '1. 点「安装 HTTPS 根证书」并在「设置 → 通用 → 描述文件与设备管理」中信任，再回来一键安装；<br>'
        f'2. 或让 iPhone 与电脑连同一 Wi-Fi，用局域网 HTTP 打开安装（老设备免证书）：{lan_links("/install")}'
        '</div>'
        '<a class="nav pc-btn gray" href="/cert/ISRG-Root-YR.crt" style="display:block;width:220px;margin:8px auto 0;text-align:center;">安装 HTTPS 根证书</a>'
        '</div>')
    body = ('<div class="art">'
            '<h2>枫阅 iOS 安装</h2>'
            '<div class="meta">枫阅 · v0.8.81 · iPhone / iPad 通用 · armv7 · iOS 6.0+ · 竖屏</div>'
            '<div class="meta">兼容：iPhone 4s/5/5s/SE、iPad 2/3/4/mini/Air（32 位 ARMv7，iPad 为兼容布局）</div>'
            f'<a class="nav pc-btn red" href="{install_link}" style="display:block;width:220px;margin:16px auto;text-align:center;">一键安装 IPA（iPhone/iPad）</a>'
            f'<a class="nav pc-btn gray" href="{direct_link}" style="display:block;width:220px;margin:0 auto;text-align:center;">直接下载 IPA 文件</a>'
            + compat_block +
            '<div class="tip" style="margin-top:14px;">'
            '<b>安装步骤：</b>'
            '<ol style="text-align:left;display:inline-block;">'
            '<li>点击「一键安装 IPA」，弹出时点「安装」。</li>'
            '<li>如提示「不受信任的开发者」，进入「设置 → 通用 → 设备管理」信任该证书。</li>'
            '<li>iPhone 4s（iOS 6/9）越狱后，用 AppSync + iFunBox/iTools 也可手动拖入安装。</li>'
            '</ol>'
            '</div>'
            + desktop_block +
            chatbox_block +
            special_block +
            game_block +
            '<div style="margin-top:12px;">'
            f'<a class="nav pc-btn gray" href="/" style="display:block;width:220px;margin:0 auto;text-align:center;">返回首页</a>'
            '</div></div>')
    if pc:
        body = (f'<div class="pc-art">{body}</div>')
        return pc_page('安装 IPA - 枫阅', body, 'app', user)
    return page('安装 IPA - 枫阅', body, tab='app', user=user, pc=pc)


def install_special_page(user='', pc=False, base=''):
    """特供版独立更新渠道安装页：无账号同步、无服务器转发、不留痕迹。"""
    ipa_url = '/ipa/FengyueSpecial-v1.0.69.ipa'
    inst_base = base or OTA_BASE
    plist_url = inst_base + '/manifest-special.plist?url=' + urllib.parse.quote(inst_base + ipa_url, safe='')
    install_link = f'itms-services://?action=download-manifest&url={urllib.parse.quote(plist_url, safe="")}'
    body = ('<div class="art">'
            '<h2>洋柿子小说 v1.0.69</h2>'
            '<div class="meta">v1.0.69 · iPhone / iPad 通用 · armv7 · iOS 6.0 - 9.3.6</div>'
            '<div class="tip" style="margin-top:12px;">'
            'iPhone / iPad 原生版 · 本地阅读'
            '</div>'
            f'<a class="nav pc-btn red" href="{install_link}" style="display:block;width:220px;margin:16px auto;text-align:center;">一键安装 洋柿子小说</a>'
            f'<a class="nav pc-btn gray" href="{ipa_url}" style="display:block;width:220px;margin:0 auto;text-align:center;">直接下载 IPA 文件</a>'
            '<div class="tip" style="margin-top:14px;">'
            '若提示「此时无法安装」：先安装 <a href="/cert/ISRG-Root-YR.crt" style="color:#EF5038;">HTTPS 根证书</a> 并信任；'
            f'或与电脑连同一 Wi-Fi 后改用 {lan_links("/install-special")} 安装。'
            '</div>'
            '<div style="margin-top:12px;">'
            f'<a class="nav pc-btn gray" href="/" style="display:block;width:220px;margin:0 auto;text-align:center;">返回首页</a>'
            '</div></div>')
    if pc:
        return pc_page('安装 洋柿子小说', f'<div class="pc-art">{body}</div>', 'app', user)
    return page('安装 洋柿子小说', body, tab='app', user=user, pc=pc)


def install_qq_page(user='', pc=False, base=''):
    """QQ 第三方 IPA 客户端安装页：基于 OneBot / neronet，应用内账号密码登录。"""
    ipa_url = '/ipa/QQClient-v0.4.6.ipa'
    # iOS itms-services 要求 plist 与 IPA 均为绝对 URL
    plist_url = base + '/manifestqq.plist?url=' + urllib.parse.quote(base + ipa_url, safe='')
    install_link = f'itms-services://?action=download-manifest&url={urllib.parse.quote(plist_url, safe="")}'
    direct_link = '/ipa/QQClient-v0.4.6.ipa'
    body = ('<div class="art">'
            '<h2>QQ 第三方客户端安装</h2>'
            '<div class="meta">Fengyue QQ · v0.4.6 · armv7 · iOS 6.0+</div>'
            f'<a class="nav pc-btn red" href="{install_link}" style="display:block;width:220px;margin:16px auto;text-align:center;">一键安装 QQ IPA（iPhone/iPad）</a>'
            f'<a class="nav pc-btn gray" href="{direct_link}" style="display:block;width:220px;margin:0 auto;text-align:center;">⬇️ 直接下载 IPA 文件</a>'
            '<div class="tip" style="margin-top:14px;">'
            '<b>使用说明：</b>'
            '<ol style="text-align:left;display:inline-block;text-align:left;">'
            '<li>点击「一键安装 QQ IPA」，弹出时点「安装」。</li>'
            '<li>打开应用，填写 neronet 地址（你的电脑公网 IP 或域名，端口 3001，例如 ls.148368.xyz）、OneBot Token、QQ 帐号与密码，点「连接并登录 QQ」。</li>'
            '<li>登录成功后，在「联系人」查看好友与群聊列表，点击进入「消息」页收发消息（支持 CQ 码）。</li>'
            '<li>iPhone 4s（iOS 6/9）越狱后，用 AppSync + iFunBox/iTools 也可手动拖入安装。</li>'
            '</ol>'
            '<div style="margin-top:8px;">'
            f'<a class="nav pc-btn gray" href="/">返回首页</a>'
            '</div></div>')
    if pc:
        body = (f'<h2 class="pc-head">QQ 第三方客户端安装</h2>'
                f'<div class="pc-art">{body}</div>')
        return pc_page('安装 QQ 客户端 - 枫阅', body, 'app', user)
    return page('安装 QQ 客户端 - 枫阅', body, tab='app', user=user, pc=pc)


def manifest_plist(ipa_url, bundle_id='com.yl.com.fengyue.reader', bundle_version='0.8.81', title='枫阅'):
    """itms-services manifest.plist，供 iOS 一键安装读取。"""
    return f'''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>items</key>
	<array>
		<dict>
			<key>assets</key>
			<array>
				<dict>
					<key>kind</key><string>software-package</string>
					<key>url</key><string>{ipa_url}</string>
				</dict>
			</array>
			<key>metadata</key>
			<dict>
				<key>bundle-identifier</key><string>{bundle_id}</string>
				<key>bundle-version</key><string>{bundle_version}</string>
				<key>kind</key><string>software</string>
				<key>title</key><string>{title}</string>
			</dict>
		</dict>
	</array>
</dict>
</plist>'''


def install_remote_page(user='', pc=False, base=''):
    """远程安装 IPA：给出任意 IPA 安装地址即可快捷安装。"""
    body = ('<div class="art">'
            '<h2>远程安装 IPA</h2>'
            '<div class="meta">输入任意 IPA 直链，生成 itms-services 安装入口（iOS 6+）</div>'
            '<div class="readset" style="padding:14px;">'
            '<div class="row"><span>IPA 安装地址</span></div>'
            '<div class="row" style="-webkit-box-orient:vertical;-webkit-box-align:start;">'
            '<input type="text" id="remoteUrl" placeholder="例如 https://你的域名/ipa/Fengyue-v0.8.81.ipa" '
            'style="width:92%;padding:10px;border:1px solid #d8cabc;border-radius:8px;font-size:15px;margin-bottom:10px;">'
            '<a class="nav pc-btn red" href="javascript:installRemote()" style="width:100%;margin-top:6px;">生成一键安装链接</a>'
            '</div></div>'
            '<div id="remoteResult" style="margin-top:12px;padding:12px;background:#f4f1ee;border-radius:8px;display:none;word-break:break-all;"></div>'
            '<div class="tip" style="margin-top:14px;">'
            '<b>使用方法：</b><br>'
            '1. 把任意已上传的 IPA 直链粘贴到上方输入框。<br>'
            '2. 点「生成一键安装链接」，将出现 itms-services 安装地址。<br>'
            '3. 在 iPhone/iPad Safari 点击该地址，即可一键下载安装该 IPA。<br>'
            '<b>内置 IPA 地址：</b><br>'
            f'<a class="nav pc-btn gray" href="https://v4.gh-proxy.org/https://github.com/youringer/fengyue/releases/download/v0.8.81/Fengyue.ipa" style="display:inline-block;margin:6px 6px 0 0;">枫阅 v0.8.81 IPA 直链</a>'
            '</div>'
            '<script>'
            'function installRemote(){'
            'var u=document.getElementById("remoteUrl").value.trim();'
            'if(!u){fyToast("请先输入 IPA 地址");return;}'
            f'var base={json.dumps(base)};'
            'if(u.charAt(0)==="/")u=base+u;'
            'var plist=base+"/manifest.plist?url="+encodeURIComponent(u);'
            'var itms="itms-services://?action=download-manifest&url="+encodeURIComponent(plist);'
            'var box=document.getElementById("remoteResult");'
            'box.style.display="block";'
            'box.innerHTML="<b>一键安装链接：</b><br><a href=\'"+itms+"\' style=\'color:#FA6725;text-decoration:underline;\'>点击安装该 IPA</a>"'
            '+ "<br><div style=\'margin-top:8px;\'><a class=nav style=\'color:#8A6A52;\' href=\'"+plist+"\'>查看 manifest.plist</a></div>";'
            '}'
            '</script></div>')
    if pc:
        body = (f'<h2 class="pc-head">远程安装 IPA</h2><div class="pc-art">{body}</div>')
        return pc_page('远程安装 IPA - 枫阅', body, 'app', user)
    return page('远程安装 IPA - 枫阅', body, tab='app', user=user, pc=pc)


def itms_link(ipa_url, base=''):
    """把 IPA 直链转为 itms-services 一键安装链接（plist 用绝对 URL）。"""
    plist_url = base + '/manifest.plist?url=' + urllib.parse.quote(ipa_url)
    return 'itms-services://?action=download-manifest&url=' + urllib.parse.quote(plist_url, safe='')


def browsers_page(user='', pc=False, base=''):
    """iOS 6 版本浏览器下载（内置 pp浏览器、mercury浏览器 IPA 在线安装）。"""
    pp_ipa = 'http://apt.25pp.com/ppbrowser/ppbrowser.ipa'
    mercury_ipa = 'https://archive.org/download/Mercury_Web_Browser_Pro___The_most_advanced_browser_for_iPad_and_iPhone_5.0.3_ios_3.0/Mercury_Web_Browser_Pro___The_most_advanced_browser_for_iPad_and_iPhone_5.0.3_ios_3.0.ipa'
    pp_install = itms_link(pp_ipa, base)
    mercury_install = itms_link(mercury_ipa, base)
    body = ('<div class="art">'
            '<h2>iOS 6 浏览器</h2>'
            '<div class="meta">适用于 iPhone 4s（iOS 6/9）的经典浏览器 · 支持 itms-services 一键安装</div>'
            '<div class="list">'
            '<div class="bookrow"><a href="%s" style="text-decoration:none;color:#262522;">'
            '<div class="cover" style="background:#FA6725">P</div>'
            '<div class="binfo"><div class="ttl">PP 浏览器</div>'
            '<div class="meta">iOS 4.3+ · armv7 · 12.72MB · 越狱版</div></div></a></div>'
            '<div class="bookrow"><a href="%s" style="text-decoration:none;color:#262522;">'
            '<div class="cover" style="background:#3E6A72">M</div>'
            '<div class="binfo"><div class="ttl">Mercury 浏览器</div>'
            '<div class="meta">iOS 3.0+ · 非64位 · 31.7MB</div></div></a></div>'
            '</div>'
            '<div class="tip" style="margin-top:14px;">'
            '<b>安装方法：</b>在 iPhone/iPad Safari 点击上方浏览器图标，系统会弹出「要安装「XX 浏览器」吗？」，点「安装」即可。<br>'
            '如安装失败，可先用「远程安装 IPA」页粘贴直链，再生成安装链接。<br>'
            f'<a class="nav pc-btn gray" href="{pp_ipa}" style="display:inline-block;margin:6px 6px 0 0;">PP 浏览器 IPA 直链</a>'
            f'<a class="nav pc-btn gray" href="{mercury_ipa}" style="display:inline-block;margin:6px 6px 0 0;">Mercury 浏览器 IPA 直链</a>'
            '</div>'
            '</div>')
    body = body % (pp_install, mercury_install)
    if pc:
        body = (f'<h2 class="pc-head">iOS 6 浏览器</h2><div class="pc-art">{body}</div>')
        return pc_page('iOS6 浏览器 - 枫阅', body, 'app', user)
    return page('iOS6 浏览器 - 枫阅', body, tab='app', user=user, pc=pc)


def get_tts_url(bid, iid, tone='4'):
    """取番茄真人音色音频直链（失败返回空串）。供听书页与流代理共用。"""
    tone_ids = [str(tone)] if tone else ['4']
    tone_ids += ['4', '1', '5', '74', '2', '6']
    seen = set()
    for tid in tone_ids:
        if tid in seen:
            continue
        seen.add(tid)
        try:
            pi = api(f'/api/v1/audio/books/{bid}/chapters/{iid}', tone_id=tid) or {}
            arr = pi if isinstance(pi, list) else (pi.get('data') or [])
            if arr:
                u = arr[0].get('backup_url') or arr[0].get('url') or ''
                if u:
                    return u
        except Exception:
            pass
    return ''


def listen_page(bid, iid, tone='4', user='', pc=False):
    """番茄真人音色听书：走官方音频链路，不用本地合成。"""
    title = '章节'
    d = api('/api/v1/chapters/full', book_id=bid, item_ids=iid) or {}
    info = (d.get('item_infos') or {}).get(str(iid)) or {}
    title = info.get('title') or ''
    if not title:
        _, title = fy_chapter_fallback(iid)
    title = title or '章节'
    # 番茄音色列表
    tones = []
    try:
        t = api(f'/api/v1/books/{bid}/tones') or {}
        tones = [{'id': str(x.get('id')), 'title': x.get('title', '音色')} for x in (t.get('tts_tones') or [])]
    except Exception:
        pass
    if not tones:
        tones = [{'id': '4', 'title': '成熟大叔音'}, {'id': '1', 'title': '甜美少女音'},
                 {'id': '5', 'title': '开朗青年音'}]
    if tone not in [x['id'] for x in tones]:
        tone = tones[0]['id']
    # 拿番茄音频直链：当前音色失败时，依次尝试其它番茄音色，尽量不回退 edge-tts
    audio_url = ''
    tone_ids = [x['id'] for x in tones] or ['4', '1', '5', '74', '2', '6']
    if tone in tone_ids:
        tone_ids.remove(tone)
    try_order = [tone] + tone_ids
    used_tone = tone
    for tid in try_order:
        try:
            pi = api(f'/api/v1/audio/books/{bid}/chapters/{iid}', tone_id=tid) or {}
            arr = pi if isinstance(pi, list) else (pi.get('data') or [])
            if arr:
                u = arr[0].get('backup_url') or arr[0].get('url') or ''
                if u:
                    audio_url = u
                    used_tone = tid
                    break
        except Exception:
            pass
    source = '番茄真人音色'
    if not audio_url:
        # 回退 edge-tts
        content = info.get('content', '')
        key = re.sub(r'[^A-Za-z0-9]', '', bid + iid + 'xiaoxiao')[:60]
        if tts_generate(content, key, 'xiaoxiao'):
            audio_url = '/audio/' + urllib.parse.quote(key + '.mp3')
            source = '合成语音（番茄音色暂不可用）'
    if not audio_url:
        return page('听书 - 枫阅', '<div class="empty">音频加载失败，请稍后重试</div>'
                    f'<a class="nav" href="/read/{bid}/{iid}">返回阅读</a>', user=user, pc=pc)
    links = ''.join(f'<a{" class=sel" if x["id"] == used_tone else ""} href="/listen/{bid}/{iid}?tone={x["id"]}"><span style="display:block;font-size:14px;font-weight:600;">{html.escape(str(x["title"]))}</span><span style="display:block;font-size:11px;color:#8A6A52;margin-top:2px;">{html.escape(str(x.get("desc","")))}</span></a>'
                    for x in tones[:8])
    voices = (f'<div class="readset"><div class="row" style="-webkit-box-orient:vertical;-webkit-box-align:start;">'
              f'<span style="margin-bottom:8px;">番茄真人音色（点选切换）</span>'
              f'<div class="btns">{links}</div></div></div>')
    # 明确标注音源：番茄官方真人朗读 / edge-tts 合成（仅番茄无音频时）
    if source == '番茄真人音色':
        hint = '<div class="tip" style="color:#2E7D32;">✓ 正在使用番茄小说官方真人音色朗读</div>'
        # 走本地流代理，解决 iOS Safari 跨域/证书导致的无法播放
        play_url = f'/tts/stream?bid={urllib.parse.quote(str(bid))}&iid={urllib.parse.quote(str(iid))}&tone={urllib.parse.quote(str(used_tone))}'
    else:
        hint = f'<div class="tip" style="color:#FA6725;">{html.escape(source)}</div>'
        play_url = audio_url  # 本地合成音频直接播放
    if pc:
        body = (f'<h2 class="pc-head">' + ico('music', 18) + ' {html.escape(str(title))}</h2>'
                f'<div class="pc-art">{hint}<audio controls autoplay style="width:100%" src="{html.escape(play_url)}"></audio></div>'
                f'{voices}<a class="pc-btn gray" href="/read/{bid}/{iid}">返回阅读</a>')
        return pc_page('听书 - 枫阅', body, '', user)
    body = (f'<div class="art" style="margin:0 0 10px;"><h2 style="font-size:18px;margin:0 0 6px;">{html.escape(str(title))}</h2>{hint}</div>'
            f'<div class="art" style="margin:0 0 12px;"><audio controls autoplay preload="none" style="width:100%" src="{html.escape(play_url)}">不支持</audio></div>'
            f'{voices}'
            f'<div class="rd-tool show" style="position:static;display:block;border-radius:10px;border:1px solid #EDE9E2;">'
            f'<a href="/read/{bid}/{iid}">‹ 返回阅读</a></div>')
    return page('听书 - 枫阅', body, user=user, immersive=True)


if __name__ == '__main__':
    print('[site_v5] loaded from', __file__, flush=True)
    cleanup.start_daemon()
    # 启动时导入机器人全部群聊（失败不阻塞站点，接口访问时会再同步）
    try:
        threading.Thread(target=fx_bot_groups_sync, daemon=True).start()
    except Exception:
        pass
    ThreadingHTTPServer(('0.0.0.0', PORT), Handler).serve_forever()
