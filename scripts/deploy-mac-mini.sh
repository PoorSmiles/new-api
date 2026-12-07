#!/usr/bin/env bash
# 把当前提交发布到公司 Mac mini（Docker Compose）。用法：scripts/deploy-mac-mini.sh [主机名，默认 company-mac-mini]
set -euo pipefail

host="${1:-company-mac-mini}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
remote=/Users/rice/new-api

if [ -n "$(git status --porcelain)" ]; then
  echo "工作区有未提交改动，请先提交" >&2
  exit 1
fi

version="$(git describe --tags --always)"
echo "==> 版本 $version"

echo "==> 上传源码"
ssh -n "$host" "mkdir -p $remote && rm -rf $remote/src && mkdir $remote/src"
# shellcheck disable=SC2029 # remote 在本机展开是有意的
git archive HEAD | ssh "$host" "tar -x -C $remote/src"
ssh -n "$host" "printf '%s' '$version' > $remote/src/VERSION"
scp -q scripts/mac-mini/compose.yaml scripts/mac-mini/update.sh "$host:$remote/"

echo "==> 构建并更新"
ssh -n "$host" "/bin/bash $remote/update.sh $version"
