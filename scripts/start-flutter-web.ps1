<#
.SYNOPSIS
  Runs the Crowdsy Flutter app on the web (dev server on port 3000).

.DESCRIPTION
  Uses the `web-server` device so it works without a local Chrome install.
  The app talks to the Rust backend at http://localhost:8080 (see README).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\start-flutter-web.ps1
#>
[CmdletBinding()]
param(
    [int]$Port = 3000
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dashboard = Join-Path $root 'dashboard'

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Write-Host "flutter not found — install Flutter first: https://docs.flutter.dev/get-started/install/windows" -ForegroundColor Red
    exit 1
}

Push-Location $dashboard
try {
    Write-Host "Starting Flutter Web on http://localhost:$Port ..." -ForegroundColor Cyan
    Write-Host "(Backend must be running — scripts\start-backend.ps1)" -ForegroundColor DarkGray
    flutter run -d web-server --web-port=$Port
}
finally {
    Pop-Location
}
