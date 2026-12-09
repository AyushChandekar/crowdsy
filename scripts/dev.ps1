param([switch]$SkipBackend, [switch]$SkipFlutter)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$backendDir = Join-Path $root 'backend'
$dashboardDir = Join-Path $root 'dashboard'

if (-not $SkipBackend -and -not (Get-Command cargo -ErrorAction SilentlyContinue)) { throw 'Rust/Cargo is required.' }
if (-not $SkipFlutter -and -not (Get-Command flutter -ErrorAction SilentlyContinue)) { throw 'Flutter is required.' }
if (-not $SkipBackend -and -not (Test-Path (Join-Path $backendDir '.env'))) {
  Copy-Item (Join-Path $backendDir '.env.example') (Join-Path $backendDir '.env')
  Write-Host 'Created backend/.env; note that Firebase/Supabase integration is not yet implemented in this backend.' -ForegroundColor Yellow
}

$windowsPowerShell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
$children = @()
try {
  if (-not $SkipBackend) {
    $backendCommand = "Set-Location -LiteralPath '$backendDir'; cargo run"
    $children += Start-Process -FilePath $windowsPowerShell -ArgumentList @('-NoExit','-ExecutionPolicy','Bypass','-Command',$backendCommand) -PassThru
    Write-Host 'Started Rust backend in a separate PowerShell window (http://localhost:8080).' -ForegroundColor Green
    $ready = $false
    for ($i = 0; $i -lt 90; $i++) {
      try { Invoke-RestMethod -Uri 'http://localhost:8080/health' -TimeoutSec 2 | Out-Null; $ready = $true; break } catch { Start-Sleep -Seconds 1 }
    }
    if (-not $ready) { Write-Warning 'Backend did not become healthy within 90 seconds. Check its PowerShell window; Flutter will still be started.' }
  }
  if (-not $SkipFlutter) {
    $flutterCommand = "Set-Location -LiteralPath '$dashboardDir'; flutter pub get; if (`$LASTEXITCODE -eq 0) { flutter run -d chrome --web-port=5000 }"
    $children += Start-Process -FilePath $windowsPowerShell -ArgumentList @('-NoExit','-ExecutionPolicy','Bypass','-Command',$flutterCommand) -PassThru
    Write-Host 'Started Flutter Web in a separate PowerShell window (http://localhost:5000).' -ForegroundColor Green
  }
  Write-Host 'Close the child PowerShell windows to stop the local processes.'
} catch {
  foreach ($child in $children) { if (-not $child.HasExited) { Stop-Process -Id $child.Id -Force -ErrorAction SilentlyContinue } }
  throw
}
