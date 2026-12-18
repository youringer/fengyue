#!/usr/bin/env python3
"""从 GitHub Actions 下载构建完成的 IPA artifact。"""
import os
import sys
import json
import urllib.request
import urllib.error

REPO = 'youringer/fengyue'
TOKEN = os.environ.get('GITHUB_TOKEN', '')
if not TOKEN:
    # 从 git 凭据管理器读取
    import subprocess
    try:
        result = subprocess.run(
            ['git', 'credential', 'fill'],
            input='protocol=https\nhost=github.com\n\n',
            capture_output=True, text=True, cwd='E:/fengyue'
        )
        for line in result.stdout.splitlines():
            if line.startswith('password='):
                TOKEN = line.split('=', 1)[1]
                break
    except Exception as e:
        print(f'无法读取 token: {e}')
        sys.exit(1)

BASE = f'https://gh-proxy.org/https://api.github.com/repos/{REPO}'


def api_get(path):
    url = BASE + path
    req = urllib.request.Request(url, headers={'Authorization': f'token {TOKEN}'})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        print(f'API 请求失败 {path}: {e.code} {e.read().decode("utf-8", "replace")[:200]}')
        return None


def main():
    # 1. 查询最新的构建运行
    runs = api_get('/actions/runs?per_page=10')
    if not runs:
        print('无法获取构建运行列表')
        return

    for run in runs.get('workflow_runs', []):
        run_id = run['id']
        status = run['status']
        conclusion = run['conclusion']
        wf = run.get('workflow_name', '未知')
        created = run['created_at']
        print(f'Run #{run_id}: {wf} status={status} conclusion={conclusion} created={created}')

        # 只处理已完成且成功的
        if status != 'completed' or conclusion != 'success':
            continue

        # 2. 获取该运行的 artifacts
        artifacts = api_get(f'/actions/runs/{run_id}/artifacts')
        if not artifacts:
            continue

        for art in artifacts.get('artifacts', []):
            name = art['name']
            size = art['size_in_bytes']
            print(f'  Artifact: {name} ({size} bytes)')

            if 'IPA' in name or 'ipa' in name.lower():
                # 3. 下载 artifact
                download_url = art['archive_download_url']
                print(f'  正在下载 {name}...')
                req = urllib.request.Request(download_url, headers={'Authorization': f'token {TOKEN}'})
                out_path = os.path.join('E:/fengyue/ipa_downloads', f'{name}.zip')
                try:
                    with urllib.request.urlopen(req, timeout=60) as r:
                        data = r.read()
                    with open(out_path, 'wb') as f:
                        f.write(data)
                    print(f'  已保存: {out_path} ({len(data)} bytes)')
                except Exception as e:
                    print(f'  下载失败: {e}')

    print('完成。')


if __name__ == '__main__':
    main()
