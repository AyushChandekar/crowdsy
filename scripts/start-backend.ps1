<#
.SYNOPSIS
  Starts the Crowdsy Rust backend (http://localhost:8080).

.DESCRIPTION
  Runs `cargo run` inside backend\. Press Ctrl+C to stop.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\start-backend.ps1
#>
[CmdletBinding()]
param(
    # Build with optimizations (slower first compile, faster inference).
    [switch]$Release
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$backend = Join-Path $root 'backend'

if (-not (Get-Command cargo -ErrorAction SilentlyContinue)) {
    Write-Host "cargo not found — install Rust from https://rustup.rs first." -ForegroundColor Red
    exit 1
}

if (-not (Test-Path (Join-Path $backend '.env'))) {
    Write-Host "backend\.env is missing — running scripts\setup.ps1 first is recommended." -ForegroundColor Yellow
}

Push-Location $backend
try {
    if ($Release) {
        Write-Host "Starting Crowdsy backend (release) on http://localhost:8080 ..." -ForegroundColor Cyan
        cargo run --release
    } else {
        Write-Host "Starting Crowdsy backend on http://localhost:8080 ..." -ForegroundColor Cyan
        cargo run
    }
}
finally {
    Pop-Location
}
