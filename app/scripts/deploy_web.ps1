# Deploy web build (dist) to VPS static dir and restart caddy.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
Get-Content $PSScriptRoot\..\..\.env.local | ForEach-Object {
  if ($_ -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)\s*$') { [Environment]::SetEnvironmentVariable($matches[1], $matches[2].Trim(), 'Process') }
}
$pass = $env:SSH_ROOT_PASSWORD
if (-not $pass) { throw 'SSH_ROOT_PASSWORD is empty' }
$sec = ConvertTo-SecureString $pass -AsPlainText -Force
$cred = New-Object System.Management.Automation.PSCredential('root', $sec)

# 1) pack dist into one tar.gz (next to script, in app/)
$tarPath = Join-Path $PSScriptRoot '..\dist.tar.gz'
if (Test-Path $tarPath) { Remove-Item $tarPath -Force }
tar -czf $tarPath -C (Join-Path $PSScriptRoot '..\dist') .
if (-not (Test-Path $tarPath)) { throw 'tar failed' }
Write-Host ("tar size: " + (Get-Item $tarPath).Length)

# 2) upload single file
Set-SCPItem -ComputerName '188.120.235.129' -Credential $cred -AcceptKey -Force -Path $tarPath -Destination '/opt/uchet/data/'

# 3) apply on server
$session = New-SSHSession -ComputerName '188.120.235.129' -Credential $cred -AcceptKey -Force
function Ssh([string]$cmd) {
  $r = Invoke-SSHCommand -SSHSession $session -Command $cmd -TimeOut 120
  return $r.Output
}
Ssh 'set -e; ts=$(date +%Y%m%d%H%M); mkdir -p /opt/uchet/backups; rm -rf /opt/uchet/backups/app-$ts; if [ -d /opt/uchet/data/app ]; then mv /opt/uchet/data/app /opt/uchet/backups/app-$ts; fi; mkdir -p /opt/uchet/data/app-new /opt/uchet/data/app; tar -xzf /opt/uchet/data/dist.tar.gz -C /opt/uchet/data/app-new; cp -a /opt/uchet/data/app-new/. /opt/uchet/data/app/; rm -rf /opt/uchet/data/app-new /opt/uchet/data/dist.tar.gz; echo APPLIED-$(ls /opt/uchet/data/app | wc -l)-files'

# 4) recreate caddy (bind-mount picks new inode)
Ssh 'cd /opt/uchet && docker compose up -d --force-recreate caddy 2>&1 | tail -2'

# 5) verify from inside the server
Ssh 'sleep 2; curl -s http://127.0.0.1/app/ | grep -o "<title>[^<]*</title>"; curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1/app/'
Get-SSHSession | Remove-SSHSession | Out-Null
Write-Host 'DEPLOY FINISHED'
