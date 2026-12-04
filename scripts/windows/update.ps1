# Runs on Windows: stop service, back up DB, swap exe, health check, roll back on failure. (ASCII only: PowerShell 5 reads BOM-less files as ANSI.)
param([Parameter(Mandatory = $true)][string]$Version)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$base = 'C:\new-api'
$exe = "$base\new-api.exe"
$prev = "$base\new-api.prev.exe"
$staged = "$base\staging\new-api.exe"
$svc = 'new-api'

function Stop-Svc {
    if ((Get-Service $svc).Status -ne 'Stopped') { Stop-Service $svc -Force }
}

function Wait-Healthy {
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Seconds 2
        try {
            $r = Invoke-RestMethod -Uri 'http://127.0.0.1:3000/api/status' -TimeoutSec 3
            if ($r.success -and $r.data.version -eq $Version) { return $true }
        } catch {}
    }
    return $false
}

Write-Host '[1/5] stop service'
Stop-Svc

Write-Host '[2/5] back up database'
$db = "$base\data\one-api.db"
if (Test-Path $db) {
    $dir = "$base\backups\" + (Get-Date -Format 'yyyyMMdd-HHmmss')
    New-Item -ItemType Directory -Path $dir | Out-Null
    foreach ($f in $db, "$db-wal", "$db-shm") {
        if (Test-Path $f) { Copy-Item $f $dir }
    }
    Get-ChildItem "$base\backups" -Directory | Sort-Object Name -Descending | Select-Object -Skip 10 | Remove-Item -Recurse -Force
    Write-Host "      backed up to $dir"
} else {
    Write-Host '      no database, skipped'
}

Write-Host '[3/5] replace new-api.exe'
if (Test-Path $exe) { Move-Item $exe $prev -Force }
Move-Item $staged $exe -Force

Write-Host '[4/5] start and check version'
Start-Service $svc
if (Wait-Healthy) {
    Write-Host "[5/5] updated, version $Version"
    exit 0
}

Write-Host '[5/5] health check timed out, rolling back'
Stop-Svc
if (Test-Path $prev) {
    Move-Item $prev $exe -Force
    Start-Service $svc
    Write-Error "update failed, rolled back to previous version"
} else {
    Write-Error "update failed, no previous version (first deploy), service stopped"
}
exit 1
