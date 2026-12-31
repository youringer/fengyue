# -*- coding: utf-8 -*-
"""服务器缓存定期清理（不触碰 downloads/ 下的 IPA/安装包交付物）。

清理范围：
- drama_cache/: 临时源 .src.mp4 / .part 立即删；H.264 缓存超 24h 或总量 > 500MB 按旧删
- audio/: TTS 音频超 24h 或总量 > 200MB 按旧删
- tmp/: 临时下载 .zip/.whl/.mp4/.js 超 1h 删（保留 ffmpeg.exe）
"""
import os
import time
import threading

BASE = os.path.dirname(os.path.abspath(__file__))
DRAMA_DIR = os.path.join(BASE, 'drama_cache')
AUDIO_DIR = os.path.join(BASE, 'audio')
TMP_DIR = os.path.join(BASE, 'tmp')
LOG = os.path.join(BASE, 'cleanup.log')

DRAMA_TTL = 72 * 3600
DRAMA_MAX = 800 * 1024 * 1024
AUDIO_TTL = 12 * 3600
AUDIO_MAX = 100 * 1024 * 1024
TMP_TTL = 3600
INTERVAL = 3600


def _log(msg):
    line = '[%s] %s' % (time.strftime('%Y-%m-%d %H:%M:%S'), msg)
    try:
        with open(LOG, 'a', encoding='utf-8') as f:
            f.write(line + '\n')
    except OSError:
        pass
    print(line, flush=True)


def _rm(path):
    try:
        os.remove(path)
        return True
    except OSError:
        return False


def _sweep(directory, exts, ttl, max_bytes, keep_names=()):
    if not os.path.isdir(directory):
        return 0
    now = time.time()
    files = []
    for name in os.listdir(directory):
        p = os.path.join(directory, name)
        if not os.path.isfile(p) or name in keep_names:
            continue
        try:
            st = os.stat(p)
        except OSError:
            continue
        files.append((st.st_mtime, st.st_size, p, name))
    removed = 0
    # 1) 过期删除
    remain = []
    for mtime, size, p, name in files:
        if now - mtime > ttl or not any(name.lower().endswith(e) for e in exts):
            if _rm(p):
                removed += 1
        else:
            remain.append((mtime, size, p, name))
    # 2) 总量超限，按最旧删
    total = sum(x[1] for x in remain)
    if total > max_bytes:
        remain.sort(key=lambda x: x[0])
        for mtime, size, p, name in remain:
            if total <= max_bytes:
                break
            if _rm(p):
                removed += 1
                total -= size
    return removed


def clean_once():
    total = 0
    # 临时源文件和半成品立刻清
    if os.path.isdir(DRAMA_DIR):
        for name in os.listdir(DRAMA_DIR):
            if name.endswith('.src.mp4') or name.endswith('.part'):
                if _rm(os.path.join(DRAMA_DIR, name)):
                    total += 1
    # 实际缓存名为 {vid}.h264.{720|1080}.mp4，必须匹配带清晰度后缀的文件，否则每次清理都会误删
    total += _sweep(DRAMA_DIR, ('.h264.mp4', '.h264.720.mp4', '.h264.1080.mp4'), DRAMA_TTL, DRAMA_MAX)
    total += _sweep(AUDIO_DIR, ('.mp3', '.m4a', '.wav'), AUDIO_TTL, AUDIO_MAX)
    total += _sweep(TMP_DIR, ('.zip', '.whl', '.mp4', '.js', '.html'), TMP_TTL,
                    50 * 1024 * 1024, keep_names=('ffmpeg.exe',))
    if total:
        _log('清理了 %d 个缓存文件' % total)
    return total


def start_daemon():
    def loop():
        while True:
            try:
                clean_once()
            except Exception as e:
                _log('清理异常: %s' % e)
            time.sleep(INTERVAL)
    t = threading.Thread(target=loop, daemon=True)
    t.start()
    return t
