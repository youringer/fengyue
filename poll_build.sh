#!/bin/bash
# 轮询 GitHub Actions IPA 构建，完成后自动下载
TOKEN=$(cat /e/fengyue/AGENT_GITHUB_TOKEN.txt)
API="https://v4.gh-proxy.org/https://api.github.com/repos/youringer/fengyue"
TARGET_SHA="0635421"
LOG=/e/fengyue/build_poll.log
echo "$(date) 开始轮询构建 SHA=$TARGET_SHA" > "$LOG"
for i in $(seq 1 60); do
  RUNS=$(curl -s -m 30 -H "Authorization: Bearer $TOKEN" "$API/actions/runs?per_page=10")
  # 找 build-ipa 工作流 + 目标 SHA 的 run
  INFO=$(echo "$RUNS" | python -c "
import sys,json
try: d=json.load(sys.stdin)
except: print('ERR|'); sys.exit()
for r in d['workflow_runs']:
    if r['head_sha'].startswith('$TARGET_SHA') and 'IPA' in r.get('name','').upper():
        print(r['id']+'|'+r['status']+'|'+str(r['conclusion'])+'|'+r['name'])
        break
" 2>/dev/null)
  echo "$(date) [$i/60] $INFO" >> "$LOG"
  ID=$(echo "$INFO" | cut -d'|' -f1)
  STATUS=$(echo "$INFO" | cut -d'|' -f2)
  CONC=$(echo "$INFO" | cut -d'|' -f3)
  if [ "$STATUS" = "completed" ]; then
    echo "$(date) 构建完成 conclusion=$CONC" >> "$LOG"
    if [ "$CONC" = "success" ]; then
      GITHUB_TOKEN="$TOKEN" python /e/fengyue/download_ipa.py >> "$LOG" 2>&1
      echo "$(date) IPA 下载流程结束" >> "$LOG"
    fi
    break
  fi
  sleep 30
done
echo "$(date) 轮询结束" >> "$LOG"
