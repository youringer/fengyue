# -*- coding: utf-8 -*-
"""枫阅 + 4s 全服务守护：每 15 秒检查后端和两个网页，挂了自动拉起。"""
import os
import sys
import time
import subprocess
import urllib.request

BASE = os.path.dirname(os.path.abspath(__file__))
PY = sys.executable  # 用当前系统 Python（已装 edge-tts）
EXE = os.path.join(BASE, 'lite-api', 'target', 'release', 'fqapi-server.exe')
BACKEND_ARGS = [EXE, '--token', 'fengyue2026', '--data-dir', os.path.join(BASE, 'data'),
                '--listen', '127.0.0.1:18921']
WEB_FY = [PY, os.path.join(BASE, 'site_v5.py')]
WEB_4S = [PY, r'E:\djwp_data\apps\ipa\site.py']


def alive(url):
    try:
        with urllib.request.urlopen(url, timeout=4) as r:
            r.read(1)
            return True
    except Exception:
        return False


def ensure(args, cwd, url):
    if not alive(url):
        try:
            subprocess.Popen(args, cwd=cwd,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                             creationflags=subprocess.CREATE_NO_WINDOW)
        except Exception:
            pass


if __name__ == '__main__':
    while True:
        ensure(BACKEND_ARGS, BASE, 'http://127.0.0.1:18921/healthz')
        ensure(WEB_FY, BASE, 'http://127.0.0.1:8091/healthz')
        ensure(WEB_4S, r'E:\djwp_data\apps\ipa', 'http://127.0.0.1:8090/')
        time.sleep(15)
