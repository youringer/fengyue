#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""漫画章节图片抓取 / 解密 helper（由 site_v5.py 调用，运行在带 cryptography 的 Python 3.13）。

用法: python comic_fetch.py <iid> <bid>
环境变量: FENGYUE_API_TOKEN  后端 Bearer token（缺省读 E:/fengyue/token.txt）

流程: 调本机 lite-api /api/v1/chapters/<iid>/novel 拿到已解密的章节 content（JSON 字符串，
含 picInfos[] 与 encrypt_key）→ 并发下载每张 picUrl → AES-256-GCM 解密
（wire = 12 字节 iv + 密文 + 16 字节 tag）→ 按 md5 命名写入 comic_cache → stdout 输出 JSON。
"""
import glob
import hashlib
import json
import os
import ssl
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor

BASE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(BASE, 'comic_cache')
API = 'http://127.0.0.1:18921'
UA = ('Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0 Safari/537.36')

try:
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
except Exception as e:  # pragma: no cover
    print(json.dumps({'ok': False, 'error': 'cryptography missing: %s' % e}))
    sys.exit(0)

_SSL = ssl._create_unverified_context()


def _token():
    t = os.environ.get('FENGYUE_API_TOKEN', '')
    if not t:
        p = os.path.join(BASE, 'token.txt')
        if os.path.exists(p):
            t = open(p, encoding='utf-8').read().strip()
    return t or 'fengyue2026'


def _get_json(url, timeout=20):
    req = urllib.request.Request(url, headers={'Authorization': 'Bearer ' + _token()})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


def _ext(data):
    if data[:3] == b'\xff\xd8\xff':
        return 'jpg'
    if data[:8] == b'\x89PNG\r\n\x1a\n':
        return 'png'
    if data[:4] == b'GIF8':
        return 'gif'
    if data[:4] == b'RIFF' and data[8:12] == b'WEBP':
        return 'webp'
    return 'jpg'


def _find_cached(key):
    if not key:
        return None
    for ext in ('jpg', 'png', 'gif', 'webp'):
        name = 'img_%s.%s' % (key, ext)
        if os.path.exists(os.path.join(CACHE, name)):
            return name
    return None


def _fetch_one(pic, key_bytes):
    url = pic.get('picUrl') or ''
    if not url:
        return None
    md5 = str(pic.get('md5') or '').strip().lower()
    if not (len(md5) == 32 and all(c in '0123456789abcdef' for c in md5)):
        md5 = hashlib.sha256(url.encode('utf-8')).hexdigest()
    hit = _find_cached(md5)
    if hit:
        return hit
    last_err = None
    for _ in range(2):
        try:
            req = urllib.request.Request(url, headers={'User-Agent': UA})
            with urllib.request.urlopen(req, timeout=20, context=_SSL) as r:
                enc = r.read()
            if len(enc) < 28:
                raise ValueError('ciphertext too short')
            data = AESGCM(key_bytes).decrypt(enc[:12], enc[12:], None)
            name = 'img_%s.%s' % (md5, _ext(data))
            tmp = os.path.join(CACHE, name + '.%d.part' % os.getpid())
            with open(tmp, 'wb') as f:
                f.write(data)
            os.replace(tmp, os.path.join(CACHE, name))
            return name
        except Exception as e:
            last_err = e
    return None


def main():
    if len(sys.argv) < 2:
        print(json.dumps({'ok': False, 'error': 'usage: comic_fetch.py <iid> [bid]'}))
        return
    iid = sys.argv[1]
    bid = sys.argv[2] if len(sys.argv) > 2 else ''
    os.makedirs(CACHE, exist_ok=True)
    try:
        d = _get_json(API + '/api/v1/chapters/%s/novel' % iid)
        data = (d.get('data') or {}) if isinstance(d, dict) else {}
        if not isinstance(data, dict):
            data = {}
        content = data.get('content') or ''
        if isinstance(content, dict):
            payload = content
        else:
            s = str(content).strip()
            a, b = s.find('{'), s.rfind('}')
            payload = json.loads(s[a:b + 1]) if a >= 0 and b > a else {}
        key_hex = str(payload.get('encrypt_key') or '')
        pics = payload.get('picInfos') or payload.get('pic_infos') or []
        if not isinstance(pics, list) or not pics or len(key_hex) != 64:
            print(json.dumps({'ok': False, 'error': 'no picInfos/encrypt_key'}))
            return
        key = bytes.fromhex(key_hex)
        with ThreadPoolExecutor(max_workers=6) as ex:
            names = list(ex.map(lambda p: _fetch_one(p, key), pics))
        out = [n for n in names if n]
        if not out:
            print(json.dumps({'ok': False, 'error': 'all images failed'}))
            return
        print(json.dumps({'ok': True, 'images': out, 'total': len(pics)}))
    except Exception as e:
        print(json.dumps({'ok': False, 'error': str(e)}))


if __name__ == '__main__':
    main()
