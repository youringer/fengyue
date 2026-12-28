# -*- coding: utf-8 -*-
p = 'E:/fengyue/site_v5.py'
s = open(p, encoding='utf-8').read()

def rep(old, new, cnt=1):
    global s
    assert s.count(old) == cnt, (old[:100], s.count(old))
    s = s.replace(old, new, cnt)

# 1. 图片段与机器人好友列表工具
rep("def fx_register_prompt(user, ok=True, reason=''):", '''def fx_clean_b64(v):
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


def fx_register_prompt(user, ok=True, reason=''):''')

rep("""            '1) 在枫信 App 内发消息，群里会显示「%s: 内容」；\\n'
            '2) 群里其他人发的消息会自动同步回枫信 App；\\n'
            '3) App 安装页：/install-fengxin' % (user, FX_DEFAULT_GROUP, user))""",
"""            '1) 在枫信 App 内发消息/图片，群里会显示「%s: 内容」；\\n'
            '2) 群里其他人发的消息会自动同步回枫信 App；\\n'
            '3) 发「加好友 QQ号」可添加机器人好友私聊，App 内可建群；\\n'
            '4) App 安装页：/install-fengxin' % (user, FX_DEFAULT_GROUP, user))""")

# 2. GET 新接口
rep("                elif sub == 'group_messages':", '''                elif sub == 'app_groups':
                    self.resp(json.dumps({'code': 0, 'groups': fengxin_db.app_group_list(qs.get('user', [''])[0])},
                                         ensure_ascii=False), ctype)
                elif sub == 'app_group_members':
                    self.resp(json.dumps({'code': 0, 'members': fengxin_db.app_group_members(qs.get('code', [''])[0])},
                                         ensure_ascii=False), ctype)
                elif sub == 'app_group_messages':
                    self.resp(json.dumps({'code': 0, 'messages': fengxin_db.app_group_messages(
                        qs.get('code', [''])[0], qs.get('since', ['0'])[0])}, ensure_ascii=False), ctype)
                elif sub == 'qq_friends':
                    self.resp(json.dumps({'code': 0, 'friends': fengxin_db.qq_friends(qs.get('user', [''])[0])},
                                         ensure_ascii=False), ctype)
                elif sub == 'qq_dm':
                    self.resp(json.dumps({'code': 0, 'messages': fengxin_db.qq_dm_messages(
                        qs.get('user', [''])[0], qs.get('peer_qq', [''])[0], qs.get('since', ['0'])[0])},
                        ensure_ascii=False), ctype)
                elif sub == 'group_messages':''')

# 3. bot_event 扩展：图片 + 加好友 QQ号 + 私聊同步
rep("""                        name = g('sender_name') or uid
                        if msgtype == 'group' and uid and str(uid) == str(fengxin_db.config_get('bot_qq', '3870092769')):""",
"""                        name = g('sender_name') or uid
                        img = fx_clean_b64(g('image'))
                        if msgtype == 'group' and uid and str(uid) == str(fengxin_db.config_get('bot_qq', '3870092769')):""")

rep("""                        if msgtype == 'group' and text:
                            acc = fengxin_db.account_by_qq(uid)
                            m = fengxin_db.group_msg_add(gid,
                                                         sender_user=(acc['user'] if acc else ''),
                                                         sender_qq=uid, sender_name=name,
                                                         source='qq', text=text, raw=g('raw') or text)
                            self.resp(json.dumps({'code': 0, 'message': m}, ensure_ascii=False), ctype)
                            return
                        self.resp(json.dumps({'code': 0, 'ignored': True}, ensure_ascii=False), ctype)
                        return""",
"""                        if text.startswith('加好友'):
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
                                    reply = ('加好友成功：%s(%s) 是机器人好友，已加入你的枫信好友列表。\\n'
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
                            m = fengxin_db.group_msg_add(gid,
                                                         sender_user=(acc['user'] if acc else ''),
                                                         sender_qq=uid, sender_name=name,
                                                         source='qq', text=text or ('[图片]' if img else ''),
                                                         raw=g('raw') or text, image_b64=img)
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
                        return""")

# 4. group_send 支持图片
rep("""                        user = g('user'); pw = g('password'); text = g('text').strip()
                        acc = fengxin_db.account_login(user, pw)
                        if not acc:
                            self.resp(json.dumps({'code': -1, 'msg': '账号或密码错误，请重新登录'}, ensure_ascii=False), ctype)
                            return
                        gid = g('group_id') or FX_DEFAULT_GROUP
                        content = '%s: %s' % (user, text)
                        try:
                            neronet_action('send_group_msg', {'group_id': int(gid), 'message': content})
                            m = fengxin_db.group_msg_add(gid, sender_user=user, source='app',
                                                         text=text, raw=content, status='done')""",
"""                        user = g('user'); pw = g('password'); text = g('text').strip()
                        img = fx_clean_b64(g('image_b64'))
                        acc = fengxin_db.account_login(user, pw)
                        if not acc:
                            self.resp(json.dumps({'code': -1, 'msg': '账号或密码错误，请重新登录'}, ensure_ascii=False), ctype)
                            return
                        gid = g('group_id') or FX_DEFAULT_GROUP
                        content = '%s: %s' % (user, text or ('[图片]' if img else ''))
                        try:
                            neronet_action('send_group_msg', {'group_id': int(gid),
                                                              'message': fx_msg_segments(content, img)})
                            m = fengxin_db.group_msg_add(gid, sender_user=user, source='app',
                                                         text=text, raw=content, status='done', image_b64=img)""")
rep("""                            fengxin_db.group_msg_add(gid, sender_user=user, source='app',
                                                     text=text, raw=content, status='failed')""",
"""                            fengxin_db.group_msg_add(gid, sender_user=user, source='app',
                                                     text=text, raw=content, status='failed', image_b64=img)""")

# 5. 新增 POST 接口：App 建群/入群/群发、QQ 好友私聊
rep("                    elif sub == 'account_register':", '''                    elif sub == 'app_group_create':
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
                        content = '%s: %s' % (user, text or ('[图片]' if img else ''))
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
                    elif sub == 'account_register':''')

open(p, 'w', encoding='utf-8', newline='\n').write(s)
print('patched site_v5')
