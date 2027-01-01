# -*- coding: utf-8 -*-
"""消息中心 / 反馈 轮询守护：每 8 秒检查 fengyue.db 新用户消息与 feedback.json 新反馈，
只把新条目录入 mc_watch.log（UTF-8），供 agent 轮询读取与处理。"""
import json
import os
import sqlite3
import time

BASE = os.path.dirname(os.path.abspath(__file__))
DB = os.path.join(BASE, 'fengyue.db')
FB = os.path.join(BASE, 'feedback.json')
LOG = os.path.join(BASE, 'mc_watch.log')


def last_seen():
    if not os.path.isfile(LOG):
        return 0, 0
    msg_id, fb_n = 0, 0
    try:
        with open(LOG, encoding='utf-8') as f:
            for line in f:
                if line.startswith('MSG id='):
                    try:
                        msg_id = max(msg_id, int(line.split()[1].split('=')[1]))
                    except Exception:
                        pass
                elif line.startswith('FB #'):
                    try:
                        fb_n = max(fb_n, int(line.split()[1].lstrip('#').rstrip(':')))
                    except Exception:
                        pass
    except OSError:
        pass
    return msg_id, fb_n


def main():
    msg_id, fb_n = last_seen()
    while True:
        try:
            c = sqlite3.connect(DB, timeout=5)
            rows = list(c.execute(
                "SELECT id, time, username, text FROM messages WHERE role='user' AND id>? ORDER BY id", (msg_id,)))
            for r in rows:
                msg_id = max(msg_id, r[0])
                with open(LOG, 'a', encoding='utf-8') as f:
                    f.write('MSG id=%d user=%s time=%s: %s\n' % (r[0], r[2], time.strftime('%Y-%m-%d %H:%M:%S', time.localtime(r[1])), (r[3] or '').replace('\n', ' ')[:2000]))
                # 轮询守护（即助手）已经读到这条用户消息：立即标记已读，消息中心显示「✓已读」
                try:
                    c.execute('UPDATE messages SET is_read=1 WHERE id=? AND role=\'user\'', (r[0],))
                    c.commit()
                except Exception:
                    pass
            c.close()
        except Exception:
            pass
        try:
            if os.path.isfile(FB):
                arr = json.load(open(FB, encoding='utf-8'))
                if isinstance(arr, list) and len(arr) > fb_n:
                    for i, x in enumerate(arr[fb_n:], start=fb_n + 1):
                        with open(LOG, 'a', encoding='utf-8') as f:
                            f.write('FB #%d user=%s time=%s: %s\n' % (i, x.get('user', ''), x.get('time', ''), str(x.get('text', '')).replace('\n', ' ')[:2000]))
                    fb_n = len(arr)
        except Exception:
            pass
        time.sleep(8)


if __name__ == '__main__':
    main()
