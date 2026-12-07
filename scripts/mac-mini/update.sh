#!/bin/bash
# 在 Mac mini 上构建并切换 new-api。用法：update.sh <版本号>（由 scripts/deploy-mac-mini.sh 远程调用）
set -euo pipefail

export PATH="/usr/local/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
version="${1:?用法: update.sh <版本号>}"
cd /Users/rice/new-api

if [ ! -f .env ]; then
  (
    umask 077
    {
      echo "POSTGRES_PASSWORD=$(openssl rand -hex 16)"
      echo "REDIS_PASSWORD=$(openssl rand -hex 16)"
      echo "SESSION_SECRET=$(openssl rand -hex 32)"
    } > .env
  )
fi
chmod 600 .env
mkdir -p data logs backups

echo "==> 构建镜像 new-api:$version"
docker build -t "new-api:$version" src

if [ -n "$(docker ps -q --filter name='^postgres$')" ]; then
  echo "==> 备份数据库"
  backup="backups/$(date +%Y%m%d%H%M%S).sql.gz"
  docker exec postgres pg_dump -U root new-api | gzip > "$backup" || { rm -f "$backup"; exit 1; }
  (ls -1t backups/*.sql.gz || true) | tail -n +11 | while read -r old; do rm -f "$old"; done
fi

prev="$(docker inspect -f '{{.Config.Image}}' new-api 2>/dev/null || true)"
prev="${prev#new-api:}"

echo "==> 切换到 $version"
export NEW_API_VERSION="$version"
docker compose up -d

for _ in $(seq 1 30); do
  status="$(curl -fsS -m 3 http://127.0.0.1:3340/api/status 2>/dev/null || true)"
  if echo "$status" | grep -qF '"success":true' && echo "$status" | grep -qF "\"version\":\"$version\""; then
    echo "==> 完成，当前版本 $version"
    docker images new-api --format '{{.Repository}}:{{.Tag}}' | tail -n +4 | while read -r image; do docker rmi "$image" || true; done
    exit 0
  fi
  sleep 2
done

echo "==> 60 秒内未就绪" >&2
if [ -n "$prev" ]; then
  echo "==> 回滚到 $prev（数据库备份不随回滚恢复）" >&2
  NEW_API_VERSION="$prev" docker compose up -d
fi
exit 1
