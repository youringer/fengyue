给协作 Agent 的 GitHub 访问凭据

Token 文件: E:/fengyue/AGENT_GITHUB_TOKEN.txt (完整 token，单行)
仓库: https://github.com/youringer/fengyue
用户名: youringer

用法（在 E:/fengyue 目录下）:
  TOKEN=$(cat AGENT_GITHUB_TOKEN.txt)
  git remote set-url origin "https://youringer:${TOKEN}@github.com/youringer/fengyue.git"
  git push origin main

或通过 gh-proxy:
  git remote set-url origin "https://youringer:${TOKEN}@v4.gh-proxy.org/https://github.com/youringer/fengyue.git"

注意:
- 该 token 已加入 .gitignore，不会提交到仓库
- 当前编译任务见 ios/ALL_APPS/README.md（枫阅+QQ 统一编译包）
- 待修: 枫阅 IPA 闪退（需真机 crash log 定位）
