# 从手机拉 SIMRingtone.log 到本机(Windows PowerShell / pwsh)
#
#   前置: 手机上装了 OpenSSH(Dopamine 环境默认 Sileo 搜 "OpenSSH" 装), 默认 root 密码 alpine
#   用法: .\pull-log.ps1 -DeviceHost 192.168.1.23
#         .\pull-log.ps1 -DeviceHost 192.168.1.23 -User root -OutDir .\logs

param(
    [Parameter(Mandatory = $true)][string]$DeviceHost,
    [string]$User   = "root",
    [string]$OutDir = ".",
    [string]$Remote = "/var/mobile/Library/Logs/SIMRingtone.log"
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $OutDir)) { New-Item -ItemType Directory -Path $OutDir | Out-Null }

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$dest  = Join-Path $OutDir "SIMRingtone-$stamp.log"

Write-Host "拉取 $User@${DeviceHost}:$Remote  ->  $dest"
scp "${User}@${DeviceHost}:${Remote}" "$dest"

$f = Get-Item $dest
Write-Host ("OK  {0}  {1:N0} bytes" -f $f.FullName, $f.Length)
Write-Host "--- 头部 ---"
Get-Content $dest -TotalCount 25
Write-Host "--- 尾部 ---"
Get-Content $dest -Tail 25
