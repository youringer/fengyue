#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""枫阅消息中心 CLI：WorkBuddy / 编译 agent 通过它收发消息。

用法：
  python msg.py send <user> <role> <text>   发消息（role: assistant/build/user）
  python msg.py list <user>                 列出全部消息
  python msg.py unread [<user>]             列出未读消息（WorkBuddy 轮询用）
  python msg.py read <msg_id>               标记单条已读
  python msg.py readall <user>              全部标记已读
  python msg.py poll                        轮询所有用户未读并标记已读（输出JSON）
"""
import sys
import json
import time
import fydb


def fmt(m):
    t = time.strftime('%m-%d %H:%M', time.localtime(m['time']))
    return '#%d %s [%s] %s' % (m['id'], t, m['role'], m['text'])


if len(sys.argv) < 2:
    print(__doc__)
    sys.exit(0)

cmd = sys.argv[1]

if cmd == 'poll':
    # 轮询所有用户的未读用户消息，标记已读并输出（供 WorkBuddy 定时检查）
    users = set(fydb.load_users().keys()) | {'guest'}
    out = []
    for u in users:
        for m in fydb.unread_messages(u):
            if m['role'] != 'user':
                continue  # 只关心用户发的反馈
            out.append({'user': u, **m})
            fydb.mark_read(m['id'])
    print(json.dumps(out, ensure_ascii=False))
    sys.exit(0)

if len(sys.argv) < 3:
    print('用法见: python msg.py')
    sys.exit(0)

user = sys.argv[2]

if cmd == 'send':
    if len(sys.argv) < 5:
        print('用法: msg.py send <user> <role> <text>')
        sys.exit(1)
    role = sys.argv[3]
    text = sys.argv[4]
    mid = fydb.add_message(user, role, text)
    print('已发送 #%d [%s] -> %s' % (mid, role, user))
elif cmd == 'list':
    for m in fydb.get_messages(user, 0, 100):
        print(fmt(m))
elif cmd == 'unread':
    for m in fydb.unread_messages(user):
        print(fmt(m))
elif cmd == 'read':
    try:
        mid = int(user)
    except ValueError:
        print('用法: msg.py read <msg_id>')
        sys.exit(1)
    fydb.mark_read(mid)
    print('已标记 #%d 已读' % mid)
elif cmd == 'readall':
    last = 0
    for m in fydb.get_messages(user, 0, 1000):
        last = m['id']
    if last:
        fydb.mark_read_upto(user, last)
    print('已把 %s 的消息全部标记已读' % user)
else:
    print('未知命令:', cmd)
