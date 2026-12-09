$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dashboard = Join-Path $root 'dashboard'
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'Flutter is required. Install Flutter and add flutter/bin to PATH.' }
Push-Location $dashboard
try { flutter pub get; if ($LASTEXITCODE -ne 0) { throw 'flutter pub get failed' }; flutter run -d chrome --web-port=5000 } finally { Pop-Location }
