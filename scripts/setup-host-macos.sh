#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CLI="$REPO_ROOT/host/bin/pocketcrew-host.mjs"

if ! command -v node >/dev/null 2>&1; then
  echo "未检测到 Node.js (>= 20)。请先安装：brew install node" >&2
  exit 1
fi

echo "==> 初始化 PocketCrew macOS 后台伴侣..."
node "$CLI" init "$@"

echo "==> 安装并启动 macOS LaunchAgent 后台服务..."
node "$CLI" install-service

echo "==> 运行环境自检..."
node "$CLI" doctor

echo ""
echo "==> 生成手机一键配对二维码（打开 iPhone PocketCrew 扫码即可）:"
node "$CLI" pair
