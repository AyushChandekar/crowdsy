$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$backend = Join-Path $root 'backend'
if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) { throw 'Rust/Cargo is required. Install rustup and restart PowerShell.' }
if (-not (Test-Path (Join-Path $backend '.env'))) {
  Copy-Item (Join-Path $backend '.env.example') (Join-Path $backend '.env')
  Write-Host 'Created backend/.env from the example. Supabase/Firebase values are not wired into the current API; do not use this prototype for real operational data.' -ForegroundColor Yellow
}
Push-Location $backend
try { cargo run } finally { Pop-Location }
