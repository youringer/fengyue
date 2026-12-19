#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""枫阅消息中心 CLI：WorkBuddy / 编译 agent 通过它收发消息。

用法：
  python msg.py send youring assistant "已修复，请刷新测试"
  python msg.py send youring build "IPA 已构建完成"
  python msg.py list youring
"""
import sys
import os
import fydb

if len(sys.argv) < 3:
    print(__doc__)
    sys.exit(0)

cmd = sys.argv[1]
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
    msgs = fydb.get_messages(user, 0, 100)
    for m in msgs:
        import time
        t = time.strftime('%m-%d %H:%M', time.localtime(m['time']))
        print('#%d %s [%s] %s' % (m['id'], t, m['role'], m['text']))
else:
    print('未知命令:', cmd)
