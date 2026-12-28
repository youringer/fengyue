# -*- coding: utf-8 -*-
"""枫信 SQLite 数据层。

表：
- fengxin_users     注册用户（QQ 号、昵称、token、机器人/群配置）
- fengxin_contacts  联系人（原生已注册 / 机器人转达待加）
- fengxin_messages  消息（mode=native|relay，status=sent|relayed|read）
- fengxin_commands  QQ 机器人待执行指令队列（register / add_friend / relay）
- fengxin_config    全局配置（默认机器人 QQ、群号、欢迎语）
"""
import os
import json
import time
import sqlite3
import threading
import secrets
import hashlib

BASE = os.path.dirname(os.path.abspath(__file__))
DB_PATH = os.path.join(BASE, 'fengxin.db')
FX_DEFAULT_GROUP = '175622735'  # 默认群：枫系列软件交流群
_WLOCK = threading.Lock()
_LOCAL = threading.local()


def _conn():
    c = getattr(_LOCAL, 'conn', None)
    if c is None:
        c = sqlite3.connect(DB_PATH, timeout=10, check_same_thread=False)
        c.row_factory = sqlite3.Row
        c.execute('PRAGMA journal_mode=WAL')
        c.execute('PRAGMA synchronous=NORMAL')
        _LOCAL.conn = c
    return c


def init():
    c = _conn()
    with _WLOCK:
        c.executescript('''
        CREATE TABLE IF NOT EXISTS fengxin_users (
            qq TEXT PRIMARY KEY,
            nick TEXT DEFAULT '',
            token TEXT DEFAULT '',
            bot_qq TEXT DEFAULT '',
            group_qq TEXT DEFAULT '',
            registered_at INTEGER DEFAULT 0,
            last_seen INTEGER DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS fengxin_contacts (
            owner_qq TEXT NOT NULL,
            peer_qq TEXT NOT NULL,
            peer_nick TEXT DEFAULT '',
            source TEXT DEFAULT 'bot',
            status TEXT DEFAULT 'pending',
            created_at INTEGER DEFAULT 0,
            PRIMARY KEY (owner_qq, peer_qq)
        );
        CREATE TABLE IF NOT EXISTS fengxin_messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            from_qq TEXT NOT NULL,
            to_qq TEXT NOT NULL,
            text TEXT NOT NULL,
            mode TEXT DEFAULT 'native',
            status TEXT DEFAULT 'sent',
            created_at INTEGER DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_fx_msg_from ON fengxin_messages(from_qq, id);
        CREATE INDEX IF NOT EXISTS idx_fx_msg_to ON fengxin_messages(to_qq, id);
        CREATE TABLE IF NOT EXISTS fengxin_commands (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            qq TEXT DEFAULT '',
            cmd TEXT NOT NULL,
            payload TEXT DEFAULT '{}',
            status TEXT DEFAULT 'pending',
            created_at INTEGER DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS fengxin_config (
            k TEXT PRIMARY KEY,
            v TEXT DEFAULT ''
        );
        CREATE TABLE IF NOT EXISTS fengxin_accounts (
            user TEXT PRIMARY KEY,
            pass_hash TEXT NOT NULL,
            salt TEXT NOT NULL,
            qq TEXT DEFAULT '',
            created_at INTEGER DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS fengxin_group_messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            group_id TEXT NOT NULL,
            sender_user TEXT DEFAULT '',
            sender_qq TEXT DEFAULT '',
            sender_name TEXT DEFAULT '',
            source TEXT DEFAULT 'qq',
            text TEXT NOT NULL,
            raw TEXT DEFAULT '',
            status TEXT DEFAULT 'done',
            created_at INTEGER DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_fx_gmsg ON fengxin_group_messages(group_id, id);
        ''')
        c.commit()
    return True


def _row(r):
    return dict(r) if r is not None else None


def config_get(k, default=''):
    init()
    r = _conn().execute('SELECT v FROM fengxin_config WHERE k=?', (k,)).fetchone()
    return r['v'] if r else default


def config_set(k, v):
    init()
    c = _conn()
    with _WLOCK:
        c.execute('INSERT OR REPLACE INTO fengxin_config (k,v) VALUES (?,?)', (k, str(v)))
        c.commit()
    return True


def get_user(qq):
    init()
    return _row(_conn().execute('SELECT * FROM fengxin_users WHERE qq=?', (str(qq),)).fetchone())


def register(qq, nick='', bot_qq='', group_qq=''):
    qq = str(qq or '').strip()
    if not qq:
        return None
    init()
    c = _conn()
    now = int(time.time())
    u = get_user(qq)
    token = u['token'] if (u and u['token']) else secrets.token_hex(12)
    bot = str(bot_qq or config_get('bot_qq')).strip()
    grp = str(group_qq or config_get('group_qq')).strip()
    with _WLOCK:
        c.execute('''INSERT OR REPLACE INTO fengxin_users
            (qq, nick, token, bot_qq, group_qq, registered_at, last_seen)
            VALUES (?,?,?,?,?,?,?)''',
            (qq, str(nick or '').strip()[:40], token, bot, grp,
             u['registered_at'] if u else now, now))
        c.commit()
    return get_user(qq)


def status(qq):
    init()
    u = get_user(qq)
    cmds = [dict(r) for r in _conn().execute(
        'SELECT id, cmd, payload, status, created_at FROM fengxin_commands WHERE qq=? AND status="pending" ORDER BY id DESC LIMIT 20',
        (str(qq),)).fetchall()]
    return {'registered': bool(u), 'user': u, 'pending_commands': cmds,
            'bot_qq': config_get('bot_qq'), 'group_qq': config_get('group_qq')}


def friend_req(owner_qq, peer_qq, peer_nick=''):
    owner_qq = str(owner_qq or '').strip()
    peer_qq = str(peer_qq or '').strip()
    if not owner_qq or not peer_qq:
        return None
    init()
    c = _conn()
    now = int(time.time())
    peer = get_user(peer_qq)
    native = bool(peer)
    st = 'added' if native else 'pending'
    owner_nick = ((get_user(owner_qq) or {}).get('nick') or owner_qq)
    with _WLOCK:
        c.execute('''INSERT OR REPLACE INTO fengxin_contacts
            (owner_qq, peer_qq, peer_nick, source, status, created_at)
            VALUES (?,?,?,?,?,?)''',
            (owner_qq, peer_qq, str(peer_nick or (peer['nick'] if peer else '')).strip()[:40],
             'bot', st, now))
        if native:
            # 双方都已注册：互相写入联系人，直接原生聊天
            c.execute('''INSERT OR REPLACE INTO fengxin_contacts
                (owner_qq, peer_qq, peer_nick, source, status, created_at)
                VALUES (?,?,?,?,?,?)''',
                (peer_qq, owner_qq,
                 owner_nick,
                 'bot', 'added', now))
        c.execute('INSERT INTO fengxin_commands (qq, cmd, payload, status, created_at) VALUES (?,?,?,?,?)',
                  (owner_qq, 'add_friend',
                   json.dumps({'owner_qq': owner_qq, 'peer_qq': peer_qq,
                               'peer_nick': peer_nick, 'native': native}, ensure_ascii=False),
                   'pending' if not native else 'done', now))
        c.commit()
    return {'peer_qq': peer_qq, 'peer_registered': native,
            'mode': 'native' if native else 'relay', 'status': st}


def contacts(qq):
    init()
    c = _conn()
    qq = str(qq)
    rows = c.execute('''SELECT ct.peer_qq, ct.peer_nick, ct.status, ct.created_at,
                               u.nick AS reg_nick,
                               (SELECT text FROM fengxin_messages m
                                 WHERE (m.from_qq=ct.owner_qq AND m.to_qq=ct.peer_qq)
                                    OR (m.from_qq=ct.peer_qq AND m.to_qq=ct.owner_qq)
                                 ORDER BY m.id DESC LIMIT 1) AS last_text,
                               (SELECT created_at FROM fengxin_messages m
                                 WHERE (m.from_qq=ct.owner_qq AND m.to_qq=ct.peer_qq)
                                    OR (m.from_qq=ct.peer_qq AND m.to_qq=ct.owner_qq)
                                 ORDER BY m.id DESC LIMIT 1) AS last_at
                        FROM fengxin_contacts ct
                        LEFT JOIN fengxin_users u ON u.qq=ct.peer_qq
                        WHERE ct.owner_qq=? ORDER BY ct.created_at DESC''', (qq,)).fetchall()
    out = []
    for r in rows:
        d = dict(r)
        d['registered'] = bool(d.get('reg_nick') is not None or get_user(d['peer_qq']))
        d['mode'] = 'native' if d['registered'] else 'relay'
        d['nick'] = d.get('reg_nick') or d.get('peer_nick') or d['peer_qq']
        out.append(d)
    return out


def send(from_qq, to_qq, text):
    from_qq = str(from_qq or '').strip()
    to_qq = str(to_qq or '').strip()
    text = str(text or '').strip()
    if not from_qq or not to_qq or not text:
        return None
    init()
    c = _conn()
    now = int(time.time())
    peer = get_user(to_qq)
    mode = 'native' if peer else 'relay'
    st = 'sent' if mode == 'native' else 'relayed'
    with _WLOCK:
        cur = c.execute('''INSERT INTO fengxin_messages (from_qq,to_qq,text,mode,status,created_at)
                           VALUES (?,?,?,?,?,?)''', (from_qq, to_qq, text[:2000], mode, st, now))
        mid = cur.lastrowid
        if mode == 'relay':
            c.execute('INSERT INTO fengxin_commands (qq, cmd, payload, status, created_at) VALUES (?,?,?,?,?)',
                      (from_qq, 'relay',
                       json.dumps({'msg_id': mid, 'from_qq': from_qq, 'to_qq': to_qq,
                                   'text': text[:2000]}, ensure_ascii=False),
                       'pending', now))
        # 自动建立发起方联系人（若通过 QQ 直接发起）
        c.execute('INSERT OR IGNORE INTO fengxin_contacts (owner_qq,peer_qq,peer_nick,source,status,created_at) VALUES (?,?,?,?,?,?)',
                  (from_qq, to_qq, (peer or {}).get('nick') or to_qq, 'chat',
                   'added' if mode == 'native' else 'pending', now))
        c.commit()
    d = _row(c.execute('SELECT * FROM fengxin_messages WHERE id=?', (mid,)).fetchone())
    d['username'] = (get_user(from_qq) or {}).get('nick') or from_qq
    return d


def pull(qq, since=0):
    init()
    c = _conn()
    qq = str(qq)
    try:
        since = int(since or 0)
    except ValueError:
        since = 0
    rows = c.execute('''SELECT m.*, u.nick AS from_nick FROM fengxin_messages m
                        LEFT JOIN fengxin_users u ON u.qq=m.from_qq
                        WHERE (m.to_qq=? OR m.from_qq=?) AND m.id>?
                        ORDER BY m.id ASC LIMIT 100''', (qq, qq, since)).fetchall()
    out = []
    for r in rows:
        d = dict(r)
        d['from_nick'] = d.get('from_nick') or d['from_qq']
        out.append(d)
    with _WLOCK:
        c.execute('UPDATE fengxin_messages SET status="read" WHERE to_qq=? AND id>?', (qq, since))
        c.commit()
    return out


def inbound(bot_qq, from_qq, to_qq, text):
    """QQ 机器人把对方在 QQ 里的回复送回应用。"""
    from_qq = str(from_qq or '').strip()
    to_qq = str(to_qq or '').strip()
    text = str(text or '').strip()
    if not from_qq or not to_qq or not text:
        return None
    init()
    c = _conn()
    now = int(time.time())
    with _WLOCK:
        cur = c.execute('''INSERT INTO fengxin_messages (from_qq,to_qq,text,mode,status,created_at)
                           VALUES (?,?,?,?,?,?)''', (from_qq, to_qq, text[:2000], 'relay', 'relayed', now))
        mid = cur.lastrowid
        c.execute('INSERT OR IGNORE INTO fengxin_contacts (owner_qq,peer_qq,peer_nick,source,status,created_at) VALUES (?,?,?,?,?,?)',
                  (to_qq, from_qq, from_qq, 'bot', 'added', now))
        c.commit()
    return _row(c.execute('SELECT * FROM fengxin_messages WHERE id=?', (mid,)).fetchone())


def bot_queue(bot_qq='', limit=50):
    """QQ 机器人轮询待办：注册验证 / 代为加好友 / 转达消息。"""
    init()
    rows = _conn().execute(
        'SELECT * FROM fengxin_commands WHERE status="pending" ORDER BY id ASC LIMIT ?',
        (max(1, min(200, int(limit or 50))),)).fetchall()
    out = []
    for r in rows:
        d = dict(r)
        try:
            d['payload'] = json.loads(d.get('payload') or '{}')
        except ValueError:
            d['payload'] = {}
        out.append(d)
    return out


def bot_ack(cmd_id, res='done'):
    init()
    c = _conn()
    with _WLOCK:
        c.execute('UPDATE fengxin_commands SET status=? WHERE id=?', (str(res or 'done'), int(cmd_id)))
        c.commit()
    return True


# ===== 账号密码注册 + 默认群聊 =====

def _pw_hash(pw, salt):
    return hashlib.sha256((salt + ':' + str(pw)).encode('utf-8')).hexdigest()


def account_get(user):
    init()
    return _row(_conn().execute('SELECT * FROM fengxin_accounts WHERE user=?', (str(user),)).fetchone())


def account_by_qq(qq):
    init()
    return _row(_conn().execute('SELECT * FROM fengxin_accounts WHERE qq=? ORDER BY created_at DESC LIMIT 1',
                                (str(qq),)).fetchone())


def account_register(user, password, qq=''):
    """用户给 bot 发「注册枫信 user password」时调用；同一账号重复注册返回已存在。"""
    user = str(user or '').strip()[:32]
    password = str(password or '').strip()[:64]
    if not user or not password:
        return None, '请提供用户名和密码'
    if any(ch in user for ch in ' \t\r\n:'):
        return None, '用户名不能包含空格或冒号'
    init()
    c = _conn()
    ex = account_get(user)
    if ex:
        if ex['pass_hash'] != _pw_hash(password, ex['salt']):
            return None, '该用户名已被注册，请换一个'
        if qq:
            with _WLOCK:
                c.execute('UPDATE fengxin_accounts SET qq=? WHERE user=?', (str(qq), user))
                c.commit()
        return account_get(user), 'ok'
    salt = secrets.token_hex(8)
    now = int(time.time())
    with _WLOCK:
        c.execute('INSERT INTO fengxin_accounts (user,pass_hash,salt,qq,created_at) VALUES (?,?,?,?,?)',
                  (user, _pw_hash(password, salt), salt, str(qq or ''), now))
        c.commit()
    return account_get(user), 'ok'


def account_login(user, password):
    a = account_get(user)
    if not a or a['pass_hash'] != _pw_hash(password, a['salt']):
        return None
    return {k: a[k] for k in ('user', 'qq', 'created_at')}


def group_msg_add(group_id, sender_user='', sender_qq='', sender_name='', source='qq',
                  text='', raw='', status='done'):
    text = str(text or '').strip()
    if not text:
        return None
    init()
    c = _conn()
    now = int(time.time())
    sql = ('INSERT INTO fengxin_group_messages '
           '(group_id,sender_user,sender_qq,sender_name,source,text,raw,status,created_at) '
           'VALUES (?,?,?,?,?,?,?,?,?)')
    with _WLOCK:
        cur = c.execute(sql, (str(group_id or FX_DEFAULT_GROUP), str(sender_user or ''),
                              str(sender_qq or ''), str(sender_name or '')[:40], source,
                              text[:2000], str(raw or '')[:2000], status, now))
        mid = cur.lastrowid
        c.commit()
    return _row(c.execute('SELECT * FROM fengxin_group_messages WHERE id=?', (mid,)).fetchone())


def group_messages(group_id=FX_DEFAULT_GROUP, since=0, limit=100):
    init()
    try:
        since = int(since or 0)
    except ValueError:
        since = 0
    rows = _conn().execute(
        'SELECT * FROM fengxin_group_messages WHERE group_id=? AND id>? ORDER BY id ASC LIMIT ?',
        (str(group_id or FX_DEFAULT_GROUP), since, max(1, min(200, int(limit or 100))))).fetchall()
    return [dict(r) for r in rows]
