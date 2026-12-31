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
_jobs = {}  # (vid, q) -> state dict
_active = 0  # 正在下载/转码的任务数（限制并发，避免选集时多个 ffmpeg 抢 CPU）


def norm_q(q):
    """只支持 720 / 1080 两档。"""
    try:
        q = int(q)
    except (TypeError, ValueError):
        q = 720
    return 1080 if q >= 1080 else 720


def configure(api_fn, token):
    global _API, _TOKEN
    _API = api_fn
    _TOKEN = token


def _vid_ok(vid):
    return bool(re.match(r'^[0-9]+$', vid or ''))


def out_path(vid, q=720):
    return os.path.join(CACHE, '%s.h264.%d.mp4' % (vid, norm_q(q)))


def src_path(vid, q=720):
    return os.path.join(CACHE, '%s.%d.src.mp4' % (vid, norm_q(q)))


def is_ready(vid, q=720):
    if not _vid_ok(vid):
        return False
    p = out_path(vid, q)
    return os.path.isfile(p) and os.path.getsize(p) > 10000


def status(vid, q=720):
    q = norm_q(q)
    if is_ready(vid, q):
        return {'state': 'ready', 'src': '/src/%s.h264.%d.mp4' % (vid, q)}
    st = _jobs.get((vid, q), {})
    return {'state': st.get('state', 'idle'), 'msg': st.get('msg', '')}


def _download(vid, src):
    """先触发官方网关下载+写 key，再拉 /src/{vid}.mp4 的 CENC 解密流。

    注意：mode=stream 的 CDN 直链是 CENC 加密的，ffmpeg 无法直接解码；
    只有网关 /src/{vid}.mp4 会按 Range 用 sidecar key 解密后返回可播放字节。
    """
    url = 'http://127.0.0.1:18921/src/' + vid + '.mp4'
    last_err = None
    for attempt in range(2):
        # 触发网关 download_and_save（非 stream 模式），首次会写缓存与 .key
        try:
            if _API:
                _API('/api/v1/videos/' + vid)
        except Exception as e:
            print('[drama_transcode] resolve %s: %s' % (vid, e), flush=True)
        try:
            req = urllib.request.Request(url, headers={'Authorization': 'Bearer ' + _TOKEN})
            with urllib.request.urlopen(req, timeout=45) as r, open(src, 'wb') as f:
                while True:
                    b = r.read(65536)
                    if not b:
                        break
                    f.write(b)
            if os.path.getsize(src) >= 10000:
                return
            last_err = RuntimeError('片源不可用')
        except Exception as e:
            last_err = e
        time.sleep(1.5)
    raise last_err or RuntimeError('片源不可用')


def _convert(vid, q=720):
    """后台转码单个 vid（带进程锁，避免重复转码）。"""
    q = norm_q(q)
    global _active
    key = (vid, q)
    with _lock:
        if is_ready(vid, q):
            _jobs[key] = {'state': 'ready'}
            _active = max(0, _active - 1)
            return
        if _jobs.get(key, {}).get('state') in ('downloading', 'converting'):
            _active = max(0, _active - 1)
            return
        _jobs[key] = {'state': 'downloading', 'msg': '下载片源中'}

    src, dst = src_path(vid, q), out_path(vid, q)
    tmp = dst + '.part'
    try:
        _download(vid, src)
        if os.path.getsize(src) < 10000:
            raise RuntimeError('片源不可用')
        _jobs[key] = {'state': 'converting', 'msg': '转码中（首次约需十几秒）'}
        # HEVC -> H.264 baseline + AAC；720p 用 level 3.1（4s 兼容），1080p 用 level 4.0
        level = '3.1' if q == 720 else '4.0'
        cmd = [FFMPEG, '-y', '-loglevel', 'error', '-i', src, '-f', 'mp4',
               '-map', '0:v:0', '-map', '0:a:0?',
               '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '26',
               '-profile:v', 'baseline', '-level', level, '-pix_fmt', 'yuv420p',
               '-vf', 'scale=min(%d\\,iw):-2' % q,
               '-c:a', 'aac', '-b:a', '96k', '-ar', '44100', '-ac', '2',
               '-movflags', '+faststart', tmp]
        subprocess.run(cmd, check=True, timeout=300)
        os.replace(tmp, dst)
        _jobs[key] = {'state': 'ready'}
    except Exception as e:
        msg = str(e)[:200]
        if isinstance(e, urllib.error.HTTPError) and e.code == 404:
            msg = '片源不可用'
        _jobs[key] = {'state': 'error', 'msg': msg}
        print('[drama_transcode] %s/%d: %s' % (vid, q, msg), flush=True)
        try:
            if os.path.exists(tmp):
                os.remove(tmp)
        except OSError:
            pass
    finally:
        with _lock:
            _active = max(0, _active - 1)
        try:
            if os.path.exists(src):
                os.remove(src)
        except OSError:
            pass


def ensure(vid, q=720):
    """确保 vid 有指定清晰度的 H.264 缓存；不存在则起后台线程转码，立即返回状态。"""
    q = norm_q(q)
    if not _vid_ok(vid):
        return {'state': 'error', 'msg': '无效视频ID'}
    if is_ready(vid, q):
        return {'state': 'ready', 'src': '/src/%s.h264.%d.mp4' % (vid, q)}
    if not os.path.isfile(FFMPEG):
        return {'state': 'error', 'msg': '转码器未就绪'}
    global _active
    with _lock:
        if _active >= 2:
            return {'state': 'queued', 'msg': '转码排队中'}
        if _jobs.get((vid, q), {}).get('state') in ('downloading', 'converting'):
            return {'state': 'converting', 'msg': '转码中'}
        _active += 1
    t = threading.Thread(target=_convert, args=(vid, q), daemon=True)
    t.start()
    return {'state': 'converting', 'msg': '转码中'}
