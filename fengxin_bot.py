# -*- coding: utf-8 -*-
"""枫信 <-> E:\\NeroNet OneBot v11 WebSocket 桥接（纯 Python 标准库）。

职责：
- 连接 NeroNet Universal WS 网关，接收私聊/群聊消息事件；
- 私聊或群内「注册枫信 user password」上报 /api/fengxin/bot_event，由 8091 完成注册并让机器人回复「注册成功」+ 使用提示；
- 群 175622735 内其他人发的消息上报 /api/fengxin/bot_event，同步进枫信 App；
- App 发出的消息由 site_v5.py 直接调用 NeroNet HTTP send_group_msg 以「user: xxxxx」发到群，本桥忽略机器人自身消息避免回环。
"""
import base64
import json
import os
import socket
import struct
import threading
import time
import urllib.parse
import urllib.request

WS_HOST = '127.0.0.1'
WS_PORT = 3001
WS_PATH = '/'
TOKEN = 'Hi03VDYw4rXSmfmnQ6mOTEtXewSqR1_sfYZICYzGeSw'
BOT_QQ = '3870092769'
DEFAULT_GROUP = '175622735'
LOCAL_API = 'http://127.0.0.1:8091/api/fengxin/bot_event'
LOG_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'fengxin_bot.log')


def log(*a):
    line = time.strftime('[%Y-%m-%d %H:%M:%S] ') + ' '.join(str(x) for x in a)
    print(line, flush=True)
    try:
        with open(LOG_FILE, 'a', encoding='utf-8') as f:
            f.write(line + '\n')
    except Exception:
        pass


class MiniWS:
    """最小 WebSocket 客户端：无第三方依赖，处理文本帧 / ping / pong / close。"""

    def __init__(self, host, port, path, token):
        self.host, self.port, self.path, self.token = host, port, path, token
        self.sock = None

    def connect(self):
        q = urllib.parse.urlencode({'access_token': self.token})
        target = self.path + ('&' if '?' in self.path else '?') + q
        s = socket.create_connection((self.host, self.port), timeout=10)
        key = base64.b64encode(os.urandom(16)).decode('ascii')
        req = (
            'GET %s HTTP/1.1\r\n'
            'Host: %s:%d\r\n'
            'Upgrade: websocket\r\n'
            'Connection: Upgrade\r\n'
            'Sec-WebSocket-Key: %s\r\n'
            'Sec-WebSocket-Version: 13\r\n'
            'Authorization: Bearer %s\r\n'
            '\r\n'
        ) % (target, self.host, self.port, key, self.token)
        s.sendall(req.encode('ascii'))
        hdr = b''
        while b'\r\n\r\n' not in hdr:
            chunk = s.recv(4096)
            if not chunk:
                raise RuntimeError('握手无响应')
            hdr += chunk
            if len(hdr) > 65536:
                raise RuntimeError('握手头过大')
        status = hdr.split(b'\r\n', 1)[0].decode('ascii', 'replace')
        if '101' not in status:
            raise RuntimeError('握手失败: ' + status)
        self.sock = s
        self.sock.settimeout(None)
        return status

    def _read(self, n):
        buf = b''
        while len(buf) < n:
            chunk = self.sock.recv(n - len(buf))
            if not chunk:
                raise RuntimeError('连接已关闭')
            buf += chunk
        return buf

    def _frame(self, opcode, payload):
        mask = os.urandom(4)
        n = len(payload)
        h = bytes([0x80 | opcode])
        if n < 126:
            h += bytes([0x80 | n])
        elif n < 65536:
            h += bytes([0x80 | 126]) + struct.pack('!H', n)
        else:
            h += bytes([0x80 | 127]) + struct.pack('!Q', n)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        self.sock.sendall(h + mask + masked)

    def send_text(self, text):
        self._frame(1, text.encode('utf-8'))

    def pong(self, payload=b''):
        self._frame(10, payload)

    def recv_text(self):
        parts = []
        while True:
            b1, b2 = self._read(2)
            fin = (b1 & 0x80) != 0
            opcode = b1 & 0x0F
            masked = (b2 & 0x80) != 0
            n = b2 & 0x7F
            if n == 126:
                n = struct.unpack('!H', self._read(2))[0]
            elif n == 127:
                n = struct.unpack('!Q', self._read(8))[0]
            mask = self._read(4) if masked else None
            data = self._read(n)
            if mask:
                data = bytes(b ^ mask[i % 4] for i, b in enumerate(data))
            if opcode == 9:      # ping
                self.pong(data)
                continue
            if opcode == 10:     # pong
                continue
            if opcode == 8:      # close
                raise RuntimeError('服务端关闭连接')
            if opcode == 0 or opcode == 1:
                parts.append(data)
                if fin:
                    return b''.join(parts).decode('utf-8', 'replace')


def text_of(ev):
    msg = ev.get('message')
    if isinstance(msg, list):
        return ''.join(str((seg.get('data') or {}).get('text') or '')
                       for seg in msg if isinstance(seg, dict) and seg.get('type') == 'text').strip()
    return str(msg or ev.get('raw_message') or '').strip()


def image_of(ev):
    msg = ev.get('message')
    if isinstance(msg, list):
        for seg in msg:
            if isinstance(seg, dict) and seg.get('type') == 'image':
                f = str((seg.get('data') or {}).get('file') or '')
                if f.startswith('base64://'):
                    return f[9:]
                return f
    return ''


def forward(payload):
    req = urllib.request.Request(
        LOCAL_API,
        data=json.dumps(payload, ensure_ascii=False).encode('utf-8'),
        headers={'Content-Type': 'application/json; charset=utf-8'},
        method='POST')
    with urllib.request.urlopen(req, timeout=10) as r:
        return json.loads(r.read().decode('utf-8', 'replace'))


def handle_event(ev):
    if ev.get('post_type') != 'message':
        return
    mt = ev.get('message_type')
    if mt not in ('private', 'group'):
        return
    uid = str(ev.get('user_id') or '')
    if uid == BOT_QQ:
        return  # 忽略机器人自身（含 App 发到群里的 "user: xxxxx"）
    gid = str(ev.get('group_id') or '')
    text = text_of(ev)
    if not text and not image_of(ev):
        return
    sender = ev.get('sender') or {}
    name = sender.get('card') or sender.get('nickname') or uid
    payload = {'message_type': mt, 'user_id': uid, 'group_id': gid or DEFAULT_GROUP,
               'group_name': ev.get('group_name') or '',
               'msg_id': str(ev.get('message_id') or ''),
               'self_id': str(ev.get('self_id') or BOT_QQ),
               'sender_name': name, 'text': text, 'raw': ev.get('raw_message') or text,
               'image': image_of(ev)}
    res = forward(payload)
    log('FORWARD', mt, uid, name, text[:60], '->', str(res)[:120])


def _heartbeat():
    """定时写存活时间戳，供 watchdog.py 检测桥接进程是否仍在运行。"""
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'fengxin_bot_alive.txt')
    while True:
        try:
            with open(path, 'w', encoding='utf-8') as f:
                f.write(str(int(time.time())))
        except Exception:
            pass
        time.sleep(20)


def main():
    threading.Thread(target=_heartbeat, daemon=True).start()
    log('枫信 OneBot 桥接启动', WS_HOST, WS_PORT, '已导入全部机器人群聊（默认置顶', DEFAULT_GROUP, '与 930643297）')
    while True:
        ws = MiniWS(WS_HOST, WS_PORT, WS_PATH, TOKEN)
        try:
            st = ws.connect()
            log('WS 已连接:', st)
            while True:
                raw = ws.recv_text()
                if not raw:
                    continue
                try:
                    ev = json.loads(raw)
                except ValueError:
                    continue
                handle_event(ev)
        except Exception as e:
            log('连接中断:', e, '3 秒后重连')
            time.sleep(3)


if __name__ == '__main__':
    main()
