# -*- coding: utf-8 -*-
"""枫阅 SQLite 数据层。

把原先散落的 users.json / sessions.json / shelf.json / feedback.json 统一收进
一个 SQLite 库 fengyue.db，降低小文件频繁读写的开销（iPhone4s 服务端更省内存/IO）。

设计：
- 首次启动自动从旧 JSON 迁移数据（JSON 文件保留作备份，不删除）。
- 之后所有读写走 SQLite；线程安全（每线程独立连接 + 全局写锁）。
- 新增 messages 表：聊天式反馈消息（用户 <-> 枫阅/编译 agent）。
- 新增 progress 表：阅读进度细化到段落（book/chapter/para）。
"""
import os
import json
import time
import sqlite3
import threading

BASE = os.path.dirname(os.path.abspath(__file__))
DB_PATH = os.path.join(BASE, 'fengyue.db')

# 旧 JSON 文件（迁移来源 + 双写备份）
USERS_FILE = os.path.join(BASE, 'users.json')
SESSIONS_FILE = os.path.join(BASE, 'sessions.json')
SHELF_FILE = os.path.join(BASE, 'shelf.json')
FEEDBACK_FILE = os.path.join(BASE, 'feedback.json')

_WLOCK = threading.Lock()
_LOCAL = threading.local()


def _conn():
    """每线程一个连接（sqlite3 连接非线程安全）。"""
    c = getattr(_LOCAL, 'conn', None)
    if c is None:
        c = sqlite3.connect(DB_PATH, timeout=10, check_same_thread=False)
        c.row_factory = sqlite3.Row
        c.execute('PRAGMA journal_mode=WAL')   # 读写并发更友好
        c.execute('PRAGMA synchronous=NORMAL') # 降低 IO 开销
        _LOCAL.conn = c
    return c


def _init():
    c = _conn()
    with _WLOCK:
        c.executescript('''
        CREATE TABLE IF NOT EXISTS users (
            username TEXT PRIMARY KEY,
            salt TEXT NOT NULL,
            hash TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS sessions (
            token TEXT PRIMARY KEY,
            username TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS shelf (
            username TEXT NOT NULL,
            bid TEXT NOT NULL,
            name TEXT,
            cover TEXT,
            finish INTEGER DEFAULT 0,
            PRIMARY KEY (username, bid)
        );
        CREATE TABLE IF NOT EXISTS feedback (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            time TEXT,
            username TEXT,
            ua TEXT,
            text TEXT
        );
        CREATE TABLE IF NOT EXISTS chat_sessions (
            username TEXT PRIMARY KEY,
            data TEXT NOT NULL,
            ts INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            time INTEGER,
            username TEXT NOT NULL,
            role TEXT NOT NULL,      -- user / assistant / build
            text TEXT NOT NULL,
            is_read INTEGER DEFAULT 0,
            images TEXT DEFAULT ''   -- 图片路径 JSON 数组，如 ["/msgimg/m1.jpg"]
        );
        CREATE INDEX IF NOT EXISTS idx_msg_user ON messages(username, id);
        CREATE TABLE IF NOT EXISTS progress (
            username TEXT NOT NULL,
            bid TEXT NOT NULL,
            iid TEXT NOT NULL,
            para INTEGER DEFAULT 0,
            title TEXT,
            ts INTEGER,
            PRIMARY KEY (username, bid, iid)
        );
        CREATE TABLE IF NOT EXISTS para_comments (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            bid TEXT NOT NULL,
            iid TEXT NOT NULL,
            para INTEGER NOT NULL,
            username TEXT,
            text TEXT NOT NULL,
            images TEXT DEFAULT '[]',
            ts INTEGER
        );
        CREATE INDEX IF NOT EXISTS idx_parac ON para_comments(bid, iid, para);
        ''')
        # 兼容旧库：messages 表缺 is_read 列时补上
        cols = [r[1] for r in c.execute('PRAGMA table_info(messages)').fetchall()]
        if 'is_read' not in cols:
            c.execute('ALTER TABLE messages ADD COLUMN is_read INTEGER DEFAULT 0')
        if 'images' not in cols:
            c.execute('ALTER TABLE messages ADD COLUMN images TEXT DEFAULT \'\'')
        # 兼容旧库：段评表缺 images 列时补上
        pcols = [r[1] for r in c.execute('PRAGMA table_info(para_comments)').fetchall()]
        if 'images' not in pcols:
            c.execute('ALTER TABLE para_comments ADD COLUMN images TEXT DEFAULT \'[]\'')
        c.commit()
    _migrate()


def _read_json(path, default):
    try:
        with open(path, encoding='utf-8') as f:
            return json.load(f)
    except Exception:
        return default


def _migrate():
    """首次启动从旧 JSON 迁移（幂等：已有数据则不重复导入）。"""
    c = _conn()
    with _WLOCK:
        # users
        if c.execute('SELECT COUNT(*) FROM users').fetchone()[0] == 0:
            for u, rec in _read_json(USERS_FILE, {}).items():
                c.execute('INSERT OR IGNORE INTO users(username,salt,hash) VALUES(?,?,?)',
                          (u, rec.get('salt', ''), rec.get('hash', '')))
        # sessions
        if c.execute('SELECT COUNT(*) FROM sessions').fetchone()[0] == 0:
            for tok, u in _read_json(SESSIONS_FILE, {}).items():
                c.execute('INSERT OR IGNORE INTO sessions(token,username) VALUES(?,?)', (tok, u))
        # shelf
        if c.execute('SELECT COUNT(*) FROM shelf').fetchone()[0] == 0:
            for u, items in _read_json(SHELF_FILE, {}).items():
                for b in items if isinstance(items, list) else []:
                    c.execute('INSERT OR IGNORE INTO shelf(username,bid,name,cover,finish) VALUES(?,?,?,?,?)',
                              (u, str(b.get('id', '')), b.get('name', ''), b.get('cover', ''),
                               int(b.get('finish', 0) or 0)))
        # feedback
        if c.execute('SELECT COUNT(*) FROM feedback').fetchone()[0] == 0:
            for fb in _read_json(FEEDBACK_FILE, []):
                c.execute('INSERT INTO feedback(time,username,ua,text) VALUES(?,?,?,?)',
                          (fb.get('time', ''), fb.get('user', ''), fb.get('ua', ''), fb.get('text', '')))
        c.commit()


# ---------- users ----------
def load_users():
    c = _conn()
    return {r['username']: {'salt': r['salt'], 'hash': r['hash']}
            for r in c.execute('SELECT username,salt,hash FROM users')}


def save_users(u):
    c = _conn()
    with _WLOCK:
        for name, rec in u.items():
            c.execute('INSERT OR REPLACE INTO users(username,salt,hash) VALUES(?,?,?)',
                      (name, rec.get('salt', ''), rec.get('hash', '')))
        c.commit()


# ---------- sessions ----------
def load_sessions():
    c = _conn()
    return {r['token']: r['username'] for r in c.execute('SELECT token,username FROM sessions')}


def save_session(token, username):
    c = _conn()
    with _WLOCK:
        c.execute('INSERT OR REPLACE INTO sessions(token,username) VALUES(?,?)', (token, username))
        c.commit()


def drop_session(token):
    c = _conn()
    with _WLOCK:
        c.execute('DELETE FROM sessions WHERE token=?', (token,))
        c.commit()


# ---------- shelf ----------
def load_shelf(user):
    c = _conn()
    rows = c.execute('SELECT bid,name,cover,finish FROM shelf WHERE username=? ORDER BY rowid', (user,))
    return [{'id': r['bid'], 'name': r['name'] or '', 'cover': r['cover'] or '',
             'finish': r['finish'] or 0} for r in rows]


def save_shelf(user, items):
    c = _conn()
    with _WLOCK:
        c.execute('DELETE FROM shelf WHERE username=?', (user,))
        for b in items or []:
            c.execute('INSERT INTO shelf(username,bid,name,cover,finish) VALUES(?,?,?,?,?)',
                      (user, str(b.get('id', '')), b.get('name', ''), b.get('cover', ''),
                       int(b.get('finish', 0) or 0)))
        c.commit()


# ---------- feedback ----------
def append_feedback(text, user='', ua=''):
    c = _conn()
    with _WLOCK:
        cur = c.execute('INSERT INTO feedback(time,username,ua,text) VALUES(?,?,?,?)',
                        (time.strftime('%Y-%m-%d %H:%M:%S'), user, ua, text))
        c.commit()
        return cur.lastrowid


# ---------- messages（聊天式反馈） ----------
def add_message(user, role, text, images=None):
    c = _conn()
    try:
        imgs = json.dumps(images or [], ensure_ascii=False)
    except Exception:
        imgs = '[]'
    with _WLOCK:
        cur = c.execute('INSERT INTO messages(time,username,role,text,images) VALUES(?,?,?,?,?)',
                        (int(time.time()), user, role, text or '', imgs))
        mid = cur.lastrowid
        # 助手/编译回复即代表已读过该用户此前的消息：自动把之前的用户消息标为已读
        if role != 'user':
            c.execute("UPDATE messages SET is_read=1 WHERE username=? AND role='user' AND is_read=0 AND id<?",
                      (user, mid))
        c.commit()
        return mid


def _msg_images(raw):
    try:
        arr = json.loads(raw or '[]')
        return arr if isinstance(arr, list) else []
    except Exception:
        return []


def get_messages(user, after=0, limit=80):
    c = _conn()
    rows = c.execute('SELECT id,time,role,text,is_read,images FROM messages '
                     'WHERE username=? AND id>? ORDER BY id ASC LIMIT ?',
                     (user, after, limit)).fetchall()
    return [{'id': r['id'], 'time': r['time'], 'role': r['role'], 'text': r['text'],
             'read': r['is_read'] or 0, 'images': _msg_images(r['images'])} for r in rows]


def mark_read(msg_id):
    """标记单条消息为已读。"""
    c = _conn()
    with _WLOCK:
        c.execute('UPDATE messages SET is_read=1 WHERE id=?', (msg_id,))
        c.commit()


def mark_read_upto(user, msg_id):
    """把该用户 id<=msg_id 的消息全部标记已读。"""
    c = _conn()
    with _WLOCK:
        c.execute('UPDATE messages SET is_read=1 WHERE username=? AND id<=?', (user, msg_id))
        c.commit()


def mark_user_side_read(user, upto):
    """用户打开消息中心/App 拉到消息后，把该用户 <= upto 的助手/编译消息标为已读（用户已读）。"""
    if not user or not upto:
        return 0
    c = _conn()
    with _WLOCK:
        cur = c.execute("UPDATE messages SET is_read=1 WHERE username=? AND role!='user' AND is_read=0 AND id<=?",
                        (user, int(upto)))
        c.commit()
        return cur.rowcount


def unread_messages(user):
    """返回该用户所有未读消息（供 WorkBuddy 轮询）。"""
    c = _conn()
    rows = c.execute('SELECT id,time,role,text FROM messages '
                     'WHERE username=? AND is_read=0 ORDER BY id ASC', (user,)).fetchall()
    return [{'id': r['id'], 'time': r['time'], 'role': r['role'], 'text': r['text']} for r in rows]


# ---------- progress（段落级） ----------
def save_progress(user, bid, iid, para, title, ts=None):
    c = _conn()
    with _WLOCK:
        c.execute('INSERT OR REPLACE INTO progress(username,bid,iid,para,title,ts) VALUES(?,?,?,?,?,?)',
                  (user, bid, iid, int(para or 0), title or '', int(ts or time.time())))
        c.commit()


def get_progress(user, bid):
    c = _conn()
    r = c.execute('SELECT iid,para,title,ts FROM progress WHERE username=? AND bid=?',
                  (user, bid)).fetchone()
    return dict(r) if r else None


def get_latest_progress(user):
    """每本书取最新一条阅读进度（按 ts），供三端同步。"""
    c = _conn()
    rows = c.execute(
        'SELECT bid,iid,para,title,ts FROM progress WHERE username=? '
        'ORDER BY ts ASC', (user,)).fetchall()
    out = {}
    for r in rows:
        out[r['bid']] = {'iid': r['iid'], 'para': r['para'], 'title': r['title'], 'ts': r['ts']}
    return out


def merge_progress(user, items):
    """合并上传阅读进度，按 ts 取新。items: [{bid,iid,para,title,ts}]"""
    if not isinstance(items, list):
        return 0
    n = 0
    for it in items:
        if not isinstance(it, dict):
            continue
        bid = str(it.get('bid') or '').strip()
        iid = str(it.get('iid') or '').strip()
        if not bid or not iid:
            continue
        ts = int(it.get('ts') or time.time())
        old = get_progress(user, bid)
        if old and int(old.get('ts') or 0) > ts:
            continue
        save_progress(user, bid, iid, int(it.get('para') or 0), it.get('title') or '', ts)
        n += 1
    return n


# ---------- 段评 ----------
def add_para_comment(bid, iid, para, username, text, images=None):
    c = _conn()
    im = json.dumps(images or [], ensure_ascii=False)
    with _WLOCK:
        cur = c.execute('INSERT INTO para_comments(bid,iid,para,username,text,images,ts) VALUES(?,?,?,?,?,?,?)',
                        (bid, iid, int(para), username, text, im, int(time.time())))
        c.commit()
        return cur.lastrowid


def get_para_comments(bid, iid, para, limit=20):
    c = _conn()
    rows = c.execute('SELECT id,username,text,images,ts FROM para_comments '
                     'WHERE bid=? AND iid=? AND para=? ORDER BY id DESC LIMIT ?',
                     (bid, iid, int(para), limit)).fetchall()
    out = []
    for r in rows:
        try:
            imgs = json.loads(r['images'] or '[]')
            if not isinstance(imgs, list):
                imgs = []
        except Exception:
            imgs = []
        out.append({'id': r['id'], 'user': r['username'] or '读者', 'text': r['text'],
                    'images': imgs, 'ts': r['ts']})
    return out


def get_chapter_comment_counts(bid, iid):
    """本章各段段评数量，用于正文段落右侧气泡。"""
    c = _conn()
    rows = c.execute('SELECT para, COUNT(*) AS n FROM para_comments '
                     'WHERE bid=? AND iid=? GROUP BY para', (bid, iid)).fetchall()
    return {int(r['para']): int(r['n']) for r in rows}


def get_chat_sessions(user):
    """读取枫灵Ai 云端对话会话（与洋柿子小说共用同一账号）。"""
    c = _conn()
    r = c.execute('SELECT data FROM chat_sessions WHERE username=?', (user,)).fetchone()
    return r['data'] if r else None


def save_chat_sessions(user, data):
    """保存枫灵Ai 云端对话会话。"""
    c = _conn()
    with _WLOCK:
        c.execute('INSERT OR REPLACE INTO chat_sessions(username,data,ts) VALUES(?,?,?)',
                  (user, data, int(time.time())))
        c.commit()


# 初始化
_init()
