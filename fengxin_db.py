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
HISTORY_FIRST = 50              # 每个用户/会话首次加载同步的历史消息条数
_WLOCK = threading.RLock()
_CONN = None
_INITED = False


def _conn():
    global _CONN
    if _CONN is None:
        _CONN = sqlite3.connect(DB_PATH, timeout=15, check_same_thread=False)
        _CONN.row_factory = sqlite3.Row
        _CONN.execute('PRAGMA journal_mode=WAL')
        _CONN.execute('PRAGMA synchronous=NORMAL')
    return _CONN


def init():
    global _INITED
    if _INITED:
        return True
    c = _conn()
    with _WLOCK:
        if _INITED:
            return True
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
        CREATE TABLE IF NOT EXISTS fengxin_app_groups (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            group_code TEXT UNIQUE NOT NULL,
            name TEXT NOT NULL,
            owner_user TEXT NOT NULL,
            created_at INTEGER DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS fengxin_app_group_members (
            group_code TEXT NOT NULL,
            user TEXT NOT NULL,
            joined_at INTEGER DEFAULT 0,
            PRIMARY KEY (group_code, user)
        );
        CREATE TABLE IF NOT EXISTS fengxin_app_group_messages (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            group_code TEXT NOT NULL,
            sender_user TEXT NOT NULL,
            text TEXT DEFAULT '',
            image_b64 TEXT DEFAULT '',
            created_at INTEGER DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_fx_agm ON fengxin_app_group_messages(group_code, id);
        CREATE TABLE IF NOT EXISTS fengxin_qq_friends (
            owner_user TEXT NOT NULL,
            peer_qq TEXT NOT NULL,
            peer_name TEXT DEFAULT '',
            created_at INTEGER DEFAULT 0,
            PRIMARY KEY (owner_user, peer_qq)
        );
        CREATE TABLE IF NOT EXISTS fengxin_qq_dm (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            owner_user TEXT NOT NULL,
            peer_qq TEXT NOT NULL,
            sender_user TEXT DEFAULT '',
            sender_qq TEXT DEFAULT '',
            sender_name TEXT DEFAULT '',
            source TEXT DEFAULT 'app',
            text TEXT DEFAULT '',
            image_b64 TEXT DEFAULT '',
            created_at INTEGER DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS idx_fx_dm ON fengxin_qq_dm(owner_user, peer_qq, id);
        CREATE TABLE IF NOT EXISTS fengxin_bot_groups (
            group_id TEXT PRIMARY KEY,
            group_name TEXT DEFAULT '',
            member_count INTEGER DEFAULT 0,
            pinned INTEGER DEFAULT 0,
            last_sync INTEGER DEFAULT 0,
            updated_at INTEGER DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS fengxin_sync_state (
            user TEXT NOT NULL,
            conv_key TEXT NOT NULL,
            last_id INTEGER DEFAULT 0,
            init_synced INTEGER DEFAULT 0,
            updated_at INTEGER DEFAULT 0,
            PRIMARY KEY (user, conv_key)
        );
        ''')
        try:
            c.execute('ALTER TABLE fengxin_group_messages ADD COLUMN image_b64 TEXT DEFAULT ""')
        except sqlite3.OperationalError:
            pass
        try:
            c.execute('ALTER TABLE fengxin_group_messages ADD COLUMN msg_id TEXT DEFAULT ""')
        except sqlite3.OperationalError:
            pass
        try:
            c.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_fx_gmsg_ext ON fengxin_group_messages(group_id, msg_id) WHERE msg_id != ""')
        except sqlite3.OperationalError:
            pass
        c.commit()
        _INITED = True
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


def pull(qq, since=0, limit=0):
    init()
    c = _conn()
    qq = str(qq)
    try:
        since = int(since or 0)
    except ValueError:
        since = 0
    lim = max(1, min(200, int(limit or (HISTORY_FIRST if since <= 0 else 100))))
    if since <= 0:
        # 首次加载：同步最近的 HISTORY_FIRST 条历史消息（而非最早的一批）
        rows = c.execute('''SELECT * FROM (
                            SELECT m.*, u.nick AS from_nick FROM fengxin_messages m
                            LEFT JOIN fengxin_users u ON u.qq=m.from_qq
                            WHERE (m.to_qq=? OR m.from_qq=?) ORDER BY m.id DESC LIMIT ?)
                            ORDER BY id ASC''', (qq, qq, lim)).fetchall()
    else:
        rows = c.execute('''SELECT m.*, u.nick AS from_nick FROM fengxin_messages m
                            LEFT JOIN fengxin_users u ON u.qq=m.from_qq
                            WHERE (m.to_qq=? OR m.from_qq=?) AND m.id>?
                            ORDER BY m.id ASC LIMIT ?''', (qq, qq, since, lim)).fetchall()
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
    # 注册即默认加入两个置顶群（175622735 枫系列软件交流群 + 930643297 iOSIPA软件网 1 群）
    ensure_default_groups()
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
                  text='', raw='', status='done', image_b64='', msg_id=''):
    text = str(text or '').strip()
    if not text:
        return None
    init()
    c = _conn()
    now = int(time.time())
    gid = str(group_id or FX_DEFAULT_GROUP)
    ext = str(msg_id or '')[:64]
    if ext:
        dup = _row(c.execute('SELECT * FROM fengxin_group_messages WHERE group_id=? AND msg_id=?',
                             (gid, ext)).fetchone())
        if dup:
            return dup  # WS 重连重放同一 message_id 时直接幂等返回，避免刷屏重复入库
    sql = ('INSERT INTO fengxin_group_messages '
           '(group_id,sender_user,sender_qq,sender_name,source,text,raw,status,created_at,image_b64,msg_id) '
           'VALUES (?,?,?,?,?,?,?,?,?,?,?)')
    with _WLOCK:
        cur = c.execute(sql, (gid, str(sender_user or ''),
                              str(sender_qq or ''), str(sender_name or '')[:40], source,
                              text[:2000], str(raw or '')[:2000], status, now, str(image_b64 or '')[:400000], ext))
        mid = cur.lastrowid
        c.commit()
    return _row(c.execute('SELECT * FROM fengxin_group_messages WHERE id=?', (mid,)).fetchone())


def group_messages(group_id=FX_DEFAULT_GROUP, since=0, limit=0):
    init()
    try:
        since = int(since or 0)
    except ValueError:
        since = 0
    gid = str(group_id or FX_DEFAULT_GROUP)
    c = _conn()
    if since <= 0:
        lim = max(1, min(200, int(limit or HISTORY_FIRST)))
        rows = c.execute(
            'SELECT * FROM (SELECT * FROM fengxin_group_messages WHERE group_id=? '
            'ORDER BY id DESC LIMIT ?) ORDER BY id ASC', (gid, lim)).fetchall()
    else:
        lim = max(1, min(200, int(limit or 100)))
        rows = c.execute(
            'SELECT * FROM fengxin_group_messages WHERE group_id=? AND id>? ORDER BY id ASC LIMIT ?',
            (gid, since, lim)).fetchall()
    return [dict(r) for r in rows]


# ===== App 内建群（仅 App 注册用户可加入） =====

def app_group_create(name, owner_user):
    name = str(name or '').strip()[:32]
    owner_user = str(owner_user or '').strip()
    if not name or not owner_user or not account_get(owner_user):
        return None
    init()
    c = _conn()
    now = int(time.time())
    with _WLOCK:
        cur = c.execute('INSERT INTO fengxin_app_groups (group_code,name,owner_user,created_at) VALUES (?,?,?,?)',
                        ('tmp_' + str(now) + secrets.token_hex(3), name, owner_user, now))
        gid = cur.lastrowid
        code = str(100000 + gid)
        c.execute('UPDATE fengxin_app_groups SET group_code=? WHERE id=?', (code, gid))
        c.execute('INSERT OR IGNORE INTO fengxin_app_group_members (group_code,user,joined_at) VALUES (?,?,?)',
                  (code, owner_user, now))
        c.commit()
    return _row(c.execute('SELECT * FROM fengxin_app_groups WHERE id=?', (gid,)).fetchone())


def app_group_join(code, user):
    code = str(code or '').strip()
    user = str(user or '').strip()
    if not code or not user or not account_get(user):
        return None
    init()
    c = _conn()
    g = _row(c.execute('SELECT * FROM fengxin_app_groups WHERE group_code=?', (code,)).fetchone())
    if not g:
        return None
    with _WLOCK:
        c.execute('INSERT OR IGNORE INTO fengxin_app_group_members (group_code,user,joined_at) VALUES (?,?,?)',
                  (code, user, int(time.time())))
        c.commit()
    return g


def app_group_member(code, user):
    init()
    return _row(_conn().execute('SELECT * FROM fengxin_app_group_members WHERE group_code=? AND user=?',
                                (str(code), str(user))).fetchone())


def app_group_list(user):
    init()
    rows = _conn().execute("""SELECT g.*,
        (SELECT COUNT(*) FROM fengxin_app_group_members m WHERE m.group_code=g.group_code) AS member_count,
        (SELECT text FROM fengxin_app_group_messages s WHERE s.group_code=g.group_code ORDER BY s.id DESC LIMIT 1) AS last_text,
        (SELECT created_at FROM fengxin_app_group_messages s WHERE s.group_code=g.group_code ORDER BY s.id DESC LIMIT 1) AS last_at
        FROM fengxin_app_groups g
        JOIN fengxin_app_group_members m ON m.group_code=g.group_code AND m.user=?
        ORDER BY g.created_at DESC""", (str(user),)).fetchall()
    return [dict(r) for r in rows]


def app_group_members(code):
    init()
    return [dict(r) for r in _conn().execute(
        'SELECT user, joined_at FROM fengxin_app_group_members WHERE group_code=? ORDER BY joined_at',
        (str(code),)).fetchall()]


def app_group_msg_add(code, sender_user, text='', image_b64=''):
    text = str(text or '').strip()
    image_b64 = str(image_b64 or '').strip()
    if not text and not image_b64:
        return None
    if not app_group_member(code, sender_user):
        return None
    init()
    c = _conn()
    with _WLOCK:
        cur = c.execute("INSERT INTO fengxin_app_group_messages (group_code,sender_user,text,image_b64,created_at) VALUES (?,?,?,?,?)",
                        (str(code), sender_user, text[:2000], image_b64[:400000], int(time.time())))
        mid = cur.lastrowid
        c.commit()
    return _row(c.execute('SELECT * FROM fengxin_app_group_messages WHERE id=?', (mid,)).fetchone())


def app_group_messages(code, since=0, limit=0):
    init()
    try:
        since = int(since or 0)
    except ValueError:
        since = 0
    cd = str(code)
    c = _conn()
    if since <= 0:
        lim = max(1, min(200, int(limit or HISTORY_FIRST)))
        rows = c.execute(
            'SELECT * FROM (SELECT * FROM fengxin_app_group_messages WHERE group_code=? '
            'ORDER BY id DESC LIMIT ?) ORDER BY id ASC', (cd, lim)).fetchall()
    else:
        lim = max(1, min(200, int(limit or 100)))
        rows = c.execute(
            'SELECT * FROM fengxin_app_group_messages WHERE group_code=? AND id>? ORDER BY id ASC LIMIT ?',
            (cd, since, lim)).fetchall()
    return [dict(r) for r in rows]


# ===== QQ 好友（bot 好友）与 App 私聊 =====

def qq_friend_add(owner_user, peer_qq, peer_name=''):
    owner_user = str(owner_user or '').strip()
    peer_qq = str(peer_qq or '').strip()
    if not owner_user or not peer_qq or not account_get(owner_user):
        return None
    init()
    c = _conn()
    with _WLOCK:
        c.execute("INSERT OR REPLACE INTO fengxin_qq_friends (owner_user,peer_qq,peer_name,created_at) VALUES (?,?,?,COALESCE((SELECT created_at FROM fengxin_qq_friends WHERE owner_user=? AND peer_qq=?),?))",
                  (owner_user, peer_qq, str(peer_name or '')[:40], owner_user, peer_qq, int(time.time())))
        c.commit()
    return _row(c.execute('SELECT * FROM fengxin_qq_friends WHERE owner_user=? AND peer_qq=?',
                          (owner_user, peer_qq)).fetchone())


def qq_friend_get(owner_user, peer_qq):
    init()
    return _row(_conn().execute('SELECT * FROM fengxin_qq_friends WHERE owner_user=? AND peer_qq=?',
                                (str(owner_user), str(peer_qq))).fetchone())


def qq_friends(owner_user):
    init()
    return [dict(r) for r in _conn().execute(
        'SELECT * FROM fengxin_qq_friends WHERE owner_user=? ORDER BY created_at DESC',
        (str(owner_user),)).fetchall()]


def qq_dm_add(owner_user, peer_qq, sender_user='', sender_qq='', sender_name='',
              source='app', text='', image_b64=''):
    text = str(text or '').strip()
    image_b64 = str(image_b64 or '').strip()
    if not text and not image_b64:
        return None
    init()
    c = _conn()
    with _WLOCK:
        cur = c.execute("INSERT INTO fengxin_qq_dm (owner_user,peer_qq,sender_user,sender_qq,sender_name,source,text,image_b64,created_at) VALUES (?,?,?,?,?,?,?,?,?)",
            (str(owner_user), str(peer_qq), str(sender_user or ''), str(sender_qq or ''),
             str(sender_name or '')[:40], source, text[:2000], image_b64[:400000], int(time.time())))
        mid = cur.lastrowid
        c.commit()
    return _row(c.execute('SELECT * FROM fengxin_qq_dm WHERE id=?', (mid,)).fetchone())


def qq_dm_messages(owner_user, peer_qq, since=0, limit=0):
    init()
    try:
        since = int(since or 0)
    except ValueError:
        since = 0
    ow, pq = str(owner_user), str(peer_qq)
    c = _conn()
    if since <= 0:
        lim = max(1, min(200, int(limit or HISTORY_FIRST)))
        rows = c.execute(
            'SELECT * FROM (SELECT * FROM fengxin_qq_dm WHERE owner_user=? AND peer_qq=? '
            'ORDER BY id DESC LIMIT ?) ORDER BY id ASC', (ow, pq, lim)).fetchall()
    else:
        lim = max(1, min(200, int(limit or 100)))
        rows = c.execute(
            'SELECT * FROM fengxin_qq_dm WHERE owner_user=? AND peer_qq=? AND id>? ORDER BY id ASC LIMIT ?',
            (ow, pq, since, lim)).fetchall()
    return [dict(r) for r in rows]


def qq_dm_owners_for_peer(peer_qq):
    init()
    return [r['owner_user'] for r in _conn().execute(
        'SELECT DISTINCT owner_user FROM fengxin_qq_friends WHERE peer_qq=?', (str(peer_qq),)).fetchall()]


# ===== 机器人全部群聊导入 + youring 直联 bot 账户 =====

DIRECT_BOT_USER = 'youring'   # 唯一直联机器人账号：发出的消息不带「用户名: 」前缀
IOSIPA_GROUP = '930643297'    # iOSIPA软件网 1 群（默认加入）

def default_group_ids():
    """新注册账号默认加入的群：枫系列软件交流群 + iOSIPA软件网 1 群。"""
    return [FX_DEFAULT_GROUP, IOSIPA_GROUP]


def ensure_default_groups():
    """保证两个默认群（枫系列软件交流群、iOSIPA软件网 1 群）始终存在且置顶。"""
    return bot_group_upsert_many([
        {'group_id': FX_DEFAULT_GROUP, 'group_name': '枫系列软件交流群', 'member_count': 0},
        {'group_id': IOSIPA_GROUP, 'group_name': 'iOSIPA软件网 1 群', 'member_count': 0},
    ])


def is_direct_bot_user(user):
    return str(user or '').strip() == DIRECT_BOT_USER


def bot_group_upsert_many(groups):
    """导入 NeroNet get_group_list 返回的全部群聊。"""
    init()
    c = _conn()
    now = int(time.time())
    defaults = set(default_group_ids())
    with _WLOCK:
        for g in (groups or []):
            gid = str(g.get('group_id') or g.get('id') or '').strip()
            if not gid:
                continue
            name = str(g.get('group_name') or g.get('name') or gid)[:80]
            cnt = int(g.get('member_count') or 0)
            c.execute('''INSERT OR IGNORE INTO fengxin_bot_groups
                (group_id,group_name,member_count,pinned,last_sync,updated_at)
                VALUES (?,?,?,?,?,?)''',
                (gid, name, cnt, 1 if gid in defaults else 0, now, now))
            c.execute('''UPDATE fengxin_bot_groups SET group_name=?, member_count=?,
                pinned=MAX(pinned,?), updated_at=? WHERE group_id=?''',
                (name, cnt, 1 if gid in defaults else 0, now, gid))
        # 确保默认群始终存在（即使机器人尚未加入某群）
        for gid in defaults:
            c.execute('INSERT OR IGNORE INTO fengxin_bot_groups (group_id,group_name,member_count,pinned,last_sync,updated_at) VALUES (?,?,?,?,?,?)',
                      (gid, '枫系列软件交流群' if gid == FX_DEFAULT_GROUP else 'iOSIPA软件网 1 群', 0, 1, 0, now))
        c.commit()
    return len(groups or [])


def bot_groups():
    init()
    rows = _conn().execute('''SELECT g.*,
        (SELECT text FROM fengxin_group_messages m WHERE m.group_id=g.group_id ORDER BY m.id DESC LIMIT 1) AS last_text,
        (SELECT created_at FROM fengxin_group_messages m WHERE m.group_id=g.group_id ORDER BY m.id DESC LIMIT 1) AS last_at
        FROM fengxin_bot_groups g ORDER BY g.pinned DESC, COALESCE(last_at,0) DESC, g.group_name''').fetchall()
    return [dict(r) for r in rows]


def bot_group_get(gid):
    init()
    return _row(_conn().execute('SELECT * FROM fengxin_bot_groups WHERE group_id=?', (str(gid),)).fetchone())


def bot_group_last_sync(gid):
    g = bot_group_get(gid)
    return int((g or {}).get('last_sync') or 0)


def bot_group_mark_sync(gid, ts=0):
    init()
    c = _conn()
    with _WLOCK:
        c.execute('UPDATE fengxin_bot_groups SET last_sync=? WHERE group_id=?',
                  (int(ts or int(time.time())), str(gid)))
        c.commit()
    return True


def ensure_direct_bot_account():
    """注册唯一的直联 bot 账号 youring（已存在则仅绑定 bot QQ，不改密码）。"""
    init()
    ensure_default_groups()
    bqq = str(config_get('bot_qq', '3870092769') or '3870092769')
    acc = account_get(DIRECT_BOT_USER)
    if not acc:
        account_register(DIRECT_BOT_USER, '246810wzh', bqq)
    else:
        c = _conn()
        with _WLOCK:
            c.execute('UPDATE fengxin_accounts SET qq=? WHERE user=?', (bqq, DIRECT_BOT_USER))
            c.commit()
    return account_get(DIRECT_BOT_USER)


# ===== 每用户首次加载历史同步与已读游标 =====

def sync_get(user, conv_key):
    """读取指定用户/会话的历史同步状态（init_synced、last_id）。"""
    init()
    r = _conn().execute('SELECT * FROM fengxin_sync_state WHERE user=? AND conv_key=?',
                        (str(user or ''), str(conv_key))).fetchone()
    return dict(r) if r else {'user': str(user or ''), 'conv_key': str(conv_key),
                              'last_id': 0, 'init_synced': 0, 'updated_at': 0}


def sync_set(user, conv_key, last_id=None, init_synced=None):
    """更新指定用户/会话的首次同步标记与已读游标。"""
    init()
    user, conv_key = str(user or ''), str(conv_key)
    if not user or not conv_key:
        return None
    c = _conn()
    with _WLOCK:
        cur = c.execute('SELECT last_id,init_synced FROM fengxin_sync_state WHERE user=? AND conv_key=?',
                        (user, conv_key)).fetchone()
        old_lid = int(cur['last_id'] or 0) if cur else 0
        old_init = int(cur['init_synced'] or 0) if cur else 0
        lid = old_lid if last_id is None else max(0, int(last_id or 0))
        ini = old_init if init_synced is None else (1 if init_synced else 0)
        c.execute('INSERT OR REPLACE INTO fengxin_sync_state '
                  '(user,conv_key,last_id,init_synced,updated_at) VALUES (?,?,?,?,?)',
                  (user, conv_key, lid, ini, int(time.time())))
        c.commit()
    return sync_get(user, conv_key)


def sync_state(user):
    """读取一个用户的全部会话同步状态。"""
    init()
    return [dict(r) for r in _conn().execute(
        'SELECT * FROM fengxin_sync_state WHERE user=?', (str(user or ''),)).fetchall()]


def bridge_status():
    """QQ 桥接实时同步状态：供网页端展示「别人的消息是否同步回来」。"""
    init()
    c = _conn()
    r = c.execute('SELECT MAX(id) AS mid, MAX(created_at) AS mts, COUNT(*) AS cnt '
                  'FROM fengxin_group_messages').fetchone()
    recent = c.execute('SELECT COUNT(*) AS cnt FROM fengxin_group_messages WHERE created_at>?',
                       (int(time.time()) - 300,)).fetchone()['cnt']
    return {'last_id': int(r['mid'] or 0), 'last_sync': int(r['mts'] or 0),
            'total': int(r['cnt'] or 0), 'recent_5m': int(recent or 0),
            'active_groups': int(c.execute('SELECT COUNT(DISTINCT group_id) FROM fengxin_group_messages '
                                           'WHERE created_at>?', (int(time.time()) - 3600,)).fetchone()[0] or 0)}


# 单连接 + 可重入全局锁：消除多线程并发下 WAL 写锁竞争
def _serialize_public_functions():
    g = globals()
    for k, v in list(g.items()):
        if callable(v) and getattr(v, '__module__', None) == __name__ and not k.startswith('_'):
            def make(f):
                def inner(*args, **kwargs):
                    with _WLOCK:
                        return f(*args, **kwargs)
                inner.__name__ = f.__name__
                inner.__doc__ = f.__doc__
                return inner
            g[k] = make(v)


_serialize_public_functions()

try:
    ensure_direct_bot_account()
except Exception:
    pass
