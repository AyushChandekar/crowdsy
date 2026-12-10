<#
.SYNOPSIS
  One-command local development startup for Crowdsy.

.DESCRIPTION
  1. Checks prerequisites (cargo, flutter).
  2. Starts the Rust backend in a new PowerShell window (unless it is
     already answering on http://localhost:8080/health).
  3. Waits until the backend is healthy (first ever build can take minutes).
  4. Starts the Flutter Web dev server in a second window (port 3000).
  5. Opens your browser at http://localhost:3000 once it responds.

  Everything runs locally — nothing is deployed. Close the two spawned
  windows to stop the services.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\start-all.ps1
#>
[CmdletBinding()]
param(
    [int]$BackendPort = 8080,
    [int]$WebPort = 3000,
    # Seconds to wait for the backend's first compile+start.
    [int]$BackendTimeoutSeconds = 600
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$here = $PSScriptRoot

function Test-Port([int]$port) {
    try {
        $r = Invoke-WebRequest -Uri "http://localhost:$port/health" -UseBasicParsing -TimeoutSec 2
        return ($r.StatusCode -eq 200)
    } catch { return $false }
}

Write-Host "Crowdsy — starting local development environment" -ForegroundColor Magenta

# ── Prerequisites ────────────────────────────────────────────────────────────
$missing = @()
if (-not (Get-Command cargo -ErrorAction SilentlyContinue))  { $missing += "cargo (install Rust: https://rustup.rs)" }
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) { $missing += "flutter (install: https://docs.flutter.dev/get-started/install/windows)" }
if ($missing.Count -gt 0) {
    Write-Host "Missing prerequisites:" -ForegroundColor Red
    $missing | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    Write-Host "Then re-run: scripts\setup.ps1" -ForegroundColor Yellow
    exit 1
}

# ── 1. Backend ───────────────────────────────────────────────────────────────
if (Test-Port $BackendPort) {
    Write-Host "[backend] already running on port $BackendPort — reusing it." -ForegroundColor Green
} else {
    Write-Host "[backend] launching in a new window (cargo run, port $BackendPort) ..." -ForegroundColor Cyan
    $backendCmd = "Set-Location '$(Join-Path $root 'backend')'; cargo run"
    Start-Process -FilePath 'powershell' -ArgumentList @('-NoExit', '-Command', $backendCmd)

    Write-Host "[backend] waiting for http://localhost:$BackendPort/health (first build may take a few minutes) ..." -ForegroundColor DarkGray
    $deadline = (Get-Date).AddSeconds($BackendTimeoutSeconds)
    $ready = $false
    while ((Get-Date) -lt $deadline) {
        if (Test-Port $BackendPort) { $ready = $true; break }
        Start-Sleep -Seconds 5
    }
    if ($ready) {
        Write-Host "[backend] UP" -ForegroundColor Green
    } else {
        Write-Host "[backend] not healthy after ${BackendTimeoutSeconds}s — check the backend window for compile errors." -ForegroundColor Yellow
        Write-Host "         Continuing anyway; the Flutter window will retry against it." -ForegroundColor Yellow
    }
}

# ── 2. Flutter Web ───────────────────────────────────────────────────────────
if (Test-Port $WebPort) {
    Write-Host "[flutter] already running on port $WebPort — reusing it." -ForegroundColor Green
} else {
    Write-Host "[flutter] launching in a new window (web-server on port $WebPort) ..." -ForegroundColor Cyan
    $flutterCmd = "Set-Location '$(Join-Path $root 'dashboard')'; flutter run -d web-server --web-port=$WebPort"
    Start-Process -FilePath 'powershell' -ArgumentList @('-NoExit', '-Command', $flutterCmd)

    Write-Host "[flutter] waiting for http://localhost:$WebPort ..." -ForegroundColor DarkGray
    $deadline = (Get-Date).AddSeconds(180)
    $ready = $false
    while ((Get-Date) -lt $deadline) {
        try {
            $r = Invoke-WebRequest -Uri "http://localhost:$WebPort" -UseBasicParsing -TimeoutSec 2
            if ($r.StatusCode -eq 200) { $ready = $true; break }
        } catch { }
        Start-Sleep -Seconds 3
    }
    if ($ready) {
        Write-Host "[flutter] UP" -ForegroundColor Green
    } else {
        Write-Host "[flutter] not responding yet — check the flutter window (first web compile takes a while)." -ForegroundColor Yellow
    }
}

# ── 3. Open the app ──────────────────────────────────────────────────────────
$url = "http://localhost:$WebPort"
Write-Host "`nEverything is starting. Open: $url" -ForegroundColor Green
Write-Host "Backend health: http://localhost:$BackendPort/health" -ForegroundColor DarkGray
Write-Host "Stop: close the two spawned windows (Ctrl+C inside them)." -ForegroundColor DarkGray
try { Start-Process $url } catch { Write-Host "(could not auto-open a browser — open $url manually)" -ForegroundColor Yellow }
