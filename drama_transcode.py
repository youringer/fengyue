# -*- coding: utf-8 -*-
"""短剧 HEVC -> H.264 转码与缓存。

番茄官方短剧流是 H.265/HEVC (hvc1)，iPhone 4s/iOS6 及多数桌面浏览器无法解码，
表现为「只有声音、画面不动」。本模块按需下载原始流并转成 H.264 baseline + AAC，
缓存到 drama_cache/，后续秒开。
"""
import os
import re
import subprocess
import threading
import time
import urllib.request
import urllib.error

BASE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(BASE, 'drama_cache')
os.makedirs(CACHE, exist_ok=True)
FFMPEG = os.environ.get('FFMPEG_EXE') or os.path.join(BASE, 'tmp', 'ffmpeg.exe')

# API + TOKEN 由 site_v5 注入，避免循环引用
_API = None
_TOKEN = ''
_lock = threading.Lock()
_jobs = {}  # vid -> state dict


def configure(api_fn, token):
    global _API, _TOKEN
    _API = api_fn
    _TOKEN = token


def _vid_ok(vid):
    return bool(re.match(r'^[0-9]+$', vid or ''))


def out_path(vid):
    return os.path.join(CACHE, vid + '.h264.mp4')


def src_path(vid):
    return os.path.join(CACHE, vid + '.src.mp4')


def is_ready(vid):
    if not _vid_ok(vid):
        return False
    p = out_path(vid)
    return os.path.isfile(p) and os.path.getsize(p) > 10000


def status(vid):
    if is_ready(vid):
        return {'state': 'ready', 'src': '/src/' + vid + '.mp4'}
    st = _jobs.get(vid, {})
    return {'state': st.get('state', 'idle'), 'msg': st.get('msg', '')}


def _convert(vid):
    """后台转码单个 vid（带进程锁，避免重复转码）。"""
    with _lock:
        if is_ready(vid):
            _jobs[vid] = {'state': 'ready'}
            return
        if _jobs.get(vid, {}).get('state') in ('downloading', 'converting'):
            return
        _jobs[vid] = {'state': 'downloading', 'msg': '下载片源中'}

    src, dst = src_path(vid), out_path(vid)
    tmp = dst + '.part'
    try:
        # 1. 从官方网关下载原始 HEVC 流
        url = 'http://127.0.0.1:18921/src/' + vid + '.mp4'
        req = urllib.request.Request(url, headers={'Authorization': 'Bearer ' + _TOKEN})
        with urllib.request.urlopen(req, timeout=120) as r, open(src, 'wb') as f:
            while True:
                b = r.read(65536)
                if not b:
                    break
                f.write(b)
        if os.path.getsize(src) < 10000:
            raise RuntimeError('片源不可用')
        _jobs[vid] = {'state': 'converting', 'msg': '转码中（首次约需十几秒）'}
        # 2. HEVC -> H.264 baseline level3.0，兼容 iOS6 / iPhone 4s / 普通浏览器
        cmd = [FFMPEG, '-y', '-loglevel', 'error', '-i', src, '-f', 'mp4',
               '-map', '0:v:0', '-map', '0:a:0?',
               '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '26',
               '-profile:v', 'baseline', '-level', '3.0', '-pix_fmt', 'yuv420p',
               '-vf', 'scale=min(720\\,iw):-2',
               '-c:a', 'aac', '-b:a', '96k', '-ar', '44100', '-ac', '2',
               '-movflags', '+faststart', tmp]
        subprocess.run(cmd, check=True, timeout=300)
        os.replace(tmp, dst)
        _jobs[vid] = {'state': 'ready'}
    except Exception as e:
        msg = str(e)[:200]
        if isinstance(e, urllib.error.HTTPError) and e.code == 404:
            msg = '片源不可用'
        _jobs[vid] = {'state': 'error', 'msg': msg}
        print('[drama_transcode] %s: %s' % (vid, msg), flush=True)
        try:
            if os.path.exists(tmp):
                os.remove(tmp)
        except OSError:
            pass
    finally:
        try:
            if os.path.exists(src):
                os.remove(src)
        except OSError:
            pass


def ensure(vid):
    """确保 vid 有 H.264 缓存；不存在则起后台线程转码，立即返回状态。"""
    if not _vid_ok(vid):
        return {'state': 'error', 'msg': '无效视频ID'}
    if is_ready(vid):
        return {'state': 'ready', 'src': '/src/' + vid + '.mp4'}
    if not os.path.isfile(FFMPEG):
        return {'state': 'error', 'msg': '转码器未就绪'}
    t = threading.Thread(target=_convert, args=(vid,), daemon=True)
    t.start()
    return {'state': 'converting', 'msg': '首次播放需转码，请稍候…'}
