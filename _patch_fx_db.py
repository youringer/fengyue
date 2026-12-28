# -*- coding: utf-8 -*-
p = 'E:/fengyue/fengxin_db.py'
s = open(p, encoding='utf-8').read()

old = """        CREATE INDEX IF NOT EXISTS idx_fx_gmsg ON fengxin_group_messages(group_id, id);
        ''')
        c.commit()"""
new = """        CREATE INDEX IF NOT EXISTS idx_fx_gmsg ON fengxin_group_messages(group_id, id);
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
        ''')
        try:
            c.execute('ALTER TABLE fengxin_group_messages ADD COLUMN image_b64 TEXT DEFAULT ""')
        except sqlite3.OperationalError:
            pass
        c.commit()"""
assert s.count(old) == 1
s = s.replace(old, new, 1)

old = """def group_msg_add(group_id, sender_user='', sender_qq='', sender_name='', source='qq',
                  text='', raw='', status='done'):"""
new = """def group_msg_add(group_id, sender_user='', sender_qq='', sender_name='', source='qq',
                  text='', raw='', status='done', image_b64=''):"""
assert s.count(old) == 1
s = s.replace(old, new, 1)

old = """    sql = ('INSERT INTO fengxin_group_messages '
           '(group_id,sender_user,sender_qq,sender_name,source,text,raw,status,created_at) '
           'VALUES (?,?,?,?,?,?,?,?,?)')
    with _WLOCK:
        cur = c.execute(sql, (str(group_id or FX_DEFAULT_GROUP), str(sender_user or ''),
                              str(sender_qq or ''), str(sender_name or '')[:40], source,
                              text[:2000], str(raw or '')[:2000], status, now))"""
new = """    sql = ('INSERT INTO fengxin_group_messages '
           '(group_id,sender_user,sender_qq,sender_name,source,text,raw,status,created_at,image_b64) '
           'VALUES (?,?,?,?,?,?,?,?,?,?)')
    with _WLOCK:
        cur = c.execute(sql, (str(group_id or FX_DEFAULT_GROUP), str(sender_user or ''),
                              str(sender_qq or ''), str(sender_name or '')[:40], source,
                              text[:2000], str(raw or '')[:2000], status, now, str(image_b64 or '')[:400000]))"""
assert s.count(old) == 1
s = s.replace(old, new, 1)

s += '''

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
        cur = c.execute('INSERT INTO fengxin_app_groups (name,owner_user,created_at) VALUES (?,?,?)',
                        (name, owner_user, now))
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


def app_group_messages(code, since=0, limit=100):
    init()
    try:
        since = int(since or 0)
    except ValueError:
        since = 0
    return [dict(r) for r in _conn().execute(
        'SELECT * FROM fengxin_app_group_messages WHERE group_code=? AND id>? ORDER BY id ASC LIMIT ?',
        (str(code), since, max(1, min(200, int(limit or 100))))).fetchall()]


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


def qq_dm_messages(owner_user, peer_qq, since=0, limit=100):
    init()
    try:
        since = int(since or 0)
    except ValueError:
        since = 0
    return [dict(r) for r in _conn().execute(
        'SELECT * FROM fengxin_qq_dm WHERE owner_user=? AND peer_qq=? AND id>? ORDER BY id ASC LIMIT ?',
        (str(owner_user), str(peer_qq), since, max(1, min(200, int(limit or 100))))).fetchall()]


def qq_dm_owners_for_peer(peer_qq):
    init()
    return [r['owner_user'] for r in _conn().execute(
        'SELECT DISTINCT owner_user FROM fengxin_qq_friends WHERE peer_qq=?', (str(peer_qq),)).fetchall()]
'''
open(p, 'w', encoding='utf-8', newline='\n').write(s)
print('patched fengxin_db')
