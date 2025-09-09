#requires -version 5.1
<#!
Sets up a local, HTTPS reverse proxy for VS Code Web using Caddy + mkcert on Windows,
and installs/starts code-server inside WSL2 (Ubuntu by default).

Result: iPad can visit https://10.42.69.238 to use VS Code Web with a trusted cert.

USAGE (run in elevated PowerShell):
  vscode-web-https-setup\windows\setup-vscode-web-https.ps1 -LanIp 10.42.69.238 -ProjectDir 'C:\\path\\to\\project' -Password 'ChangeMe!'

Parameters:
  -LanIp:      This Windows machine's fixed LAN IP address (for the cert and site label)
  -Port:       Local code-server port inside WSL (default: 3100)
  -ProjectDir: Windows path to open in VS Code Web (default: current directory)
  -Password:   Password for code-server (strongly recommended to customize)
  -WslDistro:  Target WSL distribution name (default: Ubuntu)
  -StartOnLogin: Create a Scheduled Task to auto-start code-server on user logon (default: $true)
!#>

param(
  [string]$LanIp = '10.42.69.238',
  [int]$Port = 3100,
  [string]$ProjectDir = (Get-Location).Path,
  [string]$Password = 'ChangeMe!',
  [string]$WslDistro = 'Ubuntu',
  [bool]$StartOnLogin = $true
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  $p = New-Object Security.Principal.WindowsPrincipal $id
  if (-not $p.IsInRole([Security.Principal.WindowsBuiltinRole]::Administrator)) {
    throw 'Run this script in an elevated PowerShell (Administrator).'
  }
}

function Ensure-Command($name) {
  if (-not (Get-Command $name -ErrorAction SilentlyContinue)) {
    throw "Command not found: $name"
  }
}

function Install-WingetPackage($id) {
  Write-Host "Installing $id via winget..." -ForegroundColor Cyan
  # Use id exact match, silent if possible
  & winget install --id $id -e --silent --accept-source-agreements --accept-package-agreements | Out-Null
}

function Ensure-MkcertAndCaddy {
  if (-not (Get-Command mkcert -ErrorAction SilentlyContinue)) {
    Install-WingetPackage -id 'FiloSottile.mkcert'
  } else { Write-Host 'mkcert already installed' }

  if (-not (Get-Command caddy -ErrorAction SilentlyContinue)) {
    Install-WingetPackage -id 'CaddyServer.Caddy'
  } else { Write-Host 'Caddy already installed' }

  Write-Host 'Initializing mkcert root CA (if not already)...' -ForegroundColor Cyan
  & mkcert -install | Out-Null
}

function New-IpCertificate($ip, $certDir) {
  New-Item -ItemType Directory -Force -Path $certDir | Out-Null
  Push-Location $certDir
  try {
    $certPem = Join-Path $certDir ("$ip.pem")
    $keyPem  = Join-Path $certDir ("$ip-key.pem")
    if (-not (Test-Path $certPem) -or -not (Test-Path $keyPem)) {
      Write-Host "Generating certificate for $ip with mkcert..." -ForegroundColor Cyan
      & mkcert $ip | Out-Null
    } else {
      Write-Host "Certificate already exists: $certPem" -ForegroundColor Yellow
    }
    return @{ Cert=$certPem; Key=$keyPem }
  } finally {
    Pop-Location
  }
}

function Write-Caddyfile($site, $certPem, $keyPem, $upstream, $caddyfilePath) {
  $content = @"
https://$site {
    tls "$certPem" "$keyPem"
    encode gzip zstd
    reverse_proxy $upstream
}

http://$site {
    redir https://$site{uri}
}
"@
  New-Item -ItemType Directory -Force -Path (Split-Path $caddyfilePath) | Out-Null
  Set-Content -Path $caddyfilePath -Value $content -Encoding UTF8
  Write-Host "Wrote Caddyfile to $caddyfilePath" -ForegroundColor Green
}

function Ensure-Firewall443 {
  $name = 'Caddy HTTPS 443'
  $rule = Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue
  if (-not $rule) {
    New-NetFirewallRule -DisplayName $name -Direction Inbound -LocalPort 443 -Protocol TCP -Action Allow | Out-Null
    Write-Host 'Opened Windows Firewall for TCP 443' -ForegroundColor Green
  } else {
    Write-Host 'Firewall rule for TCP 443 already exists' -ForegroundColor Yellow
  }
}

function Detect-DefaultWslDistro {
  # Try to use the explicitly provided $WslDistro; if not available, pick the first listed
  $distros = & wsl.exe -l -q | Where-Object { $_ -and ($_ -ne 'docker-desktop') -and ($_ -ne 'docker-desktop-data') }
  if (-not $distros) { throw 'No WSL distributions found. Install Ubuntu: wsl --install -d Ubuntu' }
  if ($distros -contains $WslDistro) { return $WslDistro }
  return $distros[0]
}

function Ensure-CodeServerInWsl($distro) {
  Write-Host "Installing code-server in WSL ($distro) if missing..." -ForegroundColor Cyan
  $exists = & wsl.exe -d $distro -e sh -lc 'command -v code-server >/dev/null && echo yes || echo no'
  if (-not $exists -or $exists.Trim() -ne 'yes') {
    & wsl.exe -d $distro -e sh -lc "curl -fsSL https://code-server.dev/install.sh | sh" | Out-Null
  } else {
    Write-Host 'code-server already installed in WSL' -ForegroundColor Yellow
  }
}

function Setup-WslRunner($distro, $port, $password, $projectDirWin) {
  $drive = $projectDirWin.Substring(0,1).ToLower()
  $rest  = ($projectDirWin.Substring(2)) -replace '\\','/'
  $projectDirWsl = "/mnt/$drive$rest"

  $runner = @"
#!/usr/bin/env bash
set -euo pipefail
mkdir -p ~/.local/bin ~/.config/code-server
cat > ~/.config/code-server/config.yaml <<'YAML'
bind-addr: 127.0.0.1:$port
auth: password
password: $password
cert: false
YAML

nohup code-server "$projectDirWsl" >/dev/null 2>&1 &
echo "code-server started on 127.0.0.1:$port"
"@

  $bytes = [System.Text.Encoding]::UTF8.GetBytes($runner)
  $b64   = [Convert]::ToBase64String($bytes)
  & wsl.exe -d $distro -e sh -lc "mkdir -p ~/.local/bin; echo $b64 | base64 -d > ~/.local/bin/run-code-server.sh; chmod +x ~/.local/bin/run-code-server.sh" | Out-Null
  Write-Host 'Created ~/.local/bin/run-code-server.sh in WSL' -ForegroundColor Green
}

function Create-LoginScheduledTask($taskName, $command, $arguments) {
  Write-Host "Creating Scheduled Task '$taskName' to start code-server on logon..." -ForegroundColor Cyan
  $exists = schtasks /Query /TN $taskName 2>$null
  if ($LASTEXITCODE -eq 0) {
    schtasks /Delete /TN $taskName /F | Out-Null
  }
  schtasks /Create /RL HIGHEST /SC ONLOGON /TN $taskName /TR "`"$command`" $arguments" /F | Out-Null
  Write-Host 'Scheduled Task created.' -ForegroundColor Green
}

# ---- Main ----
Assert-Admin
Ensure-Command winget
Ensure-MkcertAndCaddy

$caddyRoot = 'C:\\Caddy'
$certDir   = Join-Path $caddyRoot 'certs'
$caddyfile = Join-Path $caddyRoot 'Caddyfile'

$cert = New-IpCertificate -ip $LanIp -certDir $certDir
Write-Caddyfile -site $LanIp -certPem $cert.Cert -keyPem $cert.Key -upstream "127.0.0.1:$Port" -caddyfilePath $caddyfile
Ensure-Firewall443

# Validate Caddyfile now (does not start the service yet)
& caddy validate --config $caddyfile

# WSL + code-server setup
$distro = Detect-DefaultWslDistro
Ensure-CodeServerInWsl -distro $distro
Setup-WslRunner -distro $distro -port $Port -password $Password -projectDirWin $ProjectDir

if ($StartOnLogin) {
  Create-LoginScheduledTask -taskName 'CodeServer WSL 3100' -command 'wsl.exe' -arguments "-d $distro -e sh -lc '~/.local/bin/run-code-server.sh'"
}

Write-Host ''
Write-Host 'Done. Next steps:' -ForegroundColor Cyan
Write-Host "1) Start code-server now: wsl -d $distro -e sh -lc '~/.local/bin/run-code-server.sh'"
Write-Host "2) Start Caddy now:      caddy run --config $caddyfile" 
Write-Host "3) On iPad, visit:       https://$LanIp  (Add to Home Screen)." 
Write-Host '   If the iPad shows untrusted, install the mkcert root CA from this PC.'

