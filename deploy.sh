#!/usr/bin/env bash
# 枫阅一键部署 + 验证 + 推送
# 用法: bash deploy.sh [--push]
#   默认只做“语法检查 → 重启 → 本地+外网验证”
#   加 --push 才会推送到 GitHub（直连，不用代理）
set -u
cd "$(dirname "$0")" || exit 1
PY="C:/Users/admin/AppData/Local/Programs/Python/Python313/python.exe"
DOMAIN="https://novel.148368.xyz"

echo "===== [1/4] 语法检查 ====="
"$PY" -m py_compile site_v5.py || { echo "语法错误，中止"; exit 1; }
echo "OK"

echo "===== [2/4] 重启 8091（watchdog 自动拉起最新代码）====="
PIDS=$(netstat -ano | grep ':8091' | grep LISTENING | awk '{print $NF}' | sort -u)
if [ -n "$PIDS" ]; then
  for p in $PIDS; do taskkill //PID "$p" //F >/dev/null 2>&1 && echo "已杀 $p"; done
else
  echo "8091 未运行"
fi
echo "等待 watchdog 拉起（约17秒）..."
sleep 17
netstat -ano | grep ':8091' | grep LISTENING || echo "警告: 8091 未起来，检查 watchdog.py"

echo "===== [3/4] 本地 + 外网验证 ====="
check() {  # $1=url  $2=描述  $3=关键字
  local html
  html=$(curl -sL -m 20 "$1" 2>/dev/null)
  local n
  n=$(printf '%s' "$html" | grep -c "$3")
  if [ "$n" -gt 0 ]; then echo "  [OK] $2 (命中 $n)"; else echo "  [!!] $2 未命中 '$3'"; fi
}
echo "-- 本地 8091 --"
check "http://127.0.0.1:8091/"          "首页"        "枫阅"
check "http://127.0.0.1:8091/settings"  "设置页省电"  "省电模式"
check "http://127.0.0.1:8091/install"   "一键安装"    "itms-services"
check "http://127.0.0.1:8091/installremote" "远程安装" "installRemote"
check "http://127.0.0.1:8091/browsers"  "iOS6浏览器"  "Mercury"
echo "-- 外网 $DOMAIN --"
check "$DOMAIN/?nc=$RANDOM"             "首页导航"    "pc-nav"
check "$DOMAIN/install?nc=$RANDOM"      "一键安装"    "itms-services"
check "$DOMAIN/settings?nc=$RANDOM"     "省电模式"    "省电模式"
check "$DOMAIN/browsers?nc=$RANDOM"     "iOS6浏览器"  "Mercury"

echo "===== [4/4] 提交 + 推送 ====="
git add site_v5.py site.py watchdog.py 启动枫阅.vbs 守护.vbs deploy.sh 2>/dev/null
if git diff --cached --quiet; then
  echo "无待提交改动"
else
  git commit -m "deploy: $(date '+%Y-%m-%d %H:%M') 枫阅网页更新" && echo "已提交"
fi
if [ "${1:-}" = "--push" ]; then
  echo "推送到 GitHub（直连 github.com，不用 gh-proxy 加速域名）..."
  echo "提示: 凭据在 Windows 凭据管理器 git:https://github.com，有效；"
  echo "      若报 502/Empty reply，是环境变量 HTTPS_PROXY=$HTTPS_PROXY 的本地代理挂了，"
  echo "      属网络问题，等代理恢复重试即可，不要误判为没权限/没仓库。"
  for i in 1 2 3; do
    git push fread main && { echo "推送成功"; break; }
    echo "推送失败，重试 $i/3（检查代理软件是否在运行）"; sleep 3
  done
else
  echo "（未加 --push，跳过推送）"
fi
echo "===== 完成 ====="
