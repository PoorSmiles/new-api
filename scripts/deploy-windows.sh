#!/usr/bin/env bash
# 本机构建 new-api 并发布到 Windows（C:\new-api，WinSW 服务）。用法：scripts/deploy-windows.sh [主机名，默认 win-remote]
set -euo pipefail

host="${1:-win-remote}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
mkdir -p build

winsw_url='https://github.com/winsw/winsw/releases/download/v2.12.0/WinSW-x64.exe'
remote='C:/new-api'

# 在 Windows 上执行 stdin 中的 PowerShell 脚本（EncodedCommand，避免 cmd 引号问题）
run_ps() {
  local enc
  enc=$( (echo "\$ErrorActionPreference='Stop';\$ProgressPreference='SilentlyContinue'"; cat) | iconv -f UTF-8 -t UTF-16LE | base64 | tr -d '\n')
  ssh -n "$host" "powershell -NoProfile -NonInteractive -EncodedCommand $enc" 2> >(grep -v -e '^#< CLIXML' -e '^<Objs' >&2)
}

version="$(git describe --tags --always --dirty)"
echo "==> 版本 $version"

echo "==> 构建前端"
(cd web && bun install --frozen-lockfile && DISABLE_ESLINT_PLUGIN='true' VITE_REACT_APP_VERSION="$version" bun run build)

echo "==> 交叉编译 Windows 版"
GOWORK=off go mod download
pgo="$(GOWORK=off go list -m -f '{{.Dir}}' github.com/MoeForge/moejs)/default.pgo"
CGO_ENABLED=0 GOWORK=off GOEXPERIMENT=greenteagc GOOS=windows GOARCH=amd64 \
  go build -pgo="$pgo" -ldflags "-s -w -X 'github.com/QuantumNous/new-api/common.Version=$version'" -o build/new-api.exe .

echo "==> 准备 Windows 目录"
installed=$(run_ps <<'PS'
foreach ($d in 'data','logs','backups','staging') { New-Item -ItemType Directory -Force -Path "C:\new-api\$d" | Out-Null }
if (Get-Service new-api -ErrorAction SilentlyContinue) { 'yes' } else { 'no' }
PS
)
installed="${installed//[$'\r\n ']/}"

if [ "$installed" != yes ]; then
  echo "==> 首次安装服务"
  [ -f build/WinSW-x64.exe ] || curl -fL --retry 3 -o build/WinSW-x64.exe "$winsw_url"
  scp -q build/WinSW-x64.exe "$host:$remote/new-api-service.exe"
  scp -q scripts/windows/new-api-service.xml "$host:$remote/staging/new-api-service.xml"
  run_ps <<'PS'
$b = 'C:\new-api'
$bytes = New-Object byte[] 32
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$secret = ($bytes | ForEach-Object { $_.ToString('x2') }) -join ''
(Get-Content "$b\staging\new-api-service.xml" -Raw).Replace('__SESSION_SECRET__', $secret) | Set-Content "$b\new-api-service.xml" -Encoding UTF8
Remove-Item "$b\staging\new-api-service.xml"
& "$b\new-api-service.exe" install
if ($LASTEXITCODE -ne 0) { throw 'WinSW install 失败' }
PS
fi

echo "==> 上传并更新"
scp -q build/new-api.exe "$host:$remote/staging/new-api.exe"
scp -q scripts/windows/update.ps1 "$host:$remote/staging/update.ps1"
ssh -n "$host" "powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -File C:\\new-api\\staging\\update.ps1 -Version $version"

echo "==> 完成，当前版本 $version"
