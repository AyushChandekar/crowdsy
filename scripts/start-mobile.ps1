<#
.SYNOPSIS
  Runs the Crowdsy Flutter app on an Android device/emulator with the local
  backend reachable at localhost:8080 (via adb reverse).

.DESCRIPTION
  1. Verifies `adb` is on PATH (comes with Android SDK / `platform-tools`).
  2. Runs `adb reverse tcp:8080 tcp:8080` so the app's http://localhost:8080
     reaches the backend on this machine (works for both emulator and USB
     device — no 10.0.2.2 special-casing needed).
  3. Starts `flutter run` (Ctrl+C stops the app; the reverse rule persists
     until the device disconnects).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\start-mobile.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$dashboard = Join-Path $root 'dashboard'

if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    Write-Host "flutter not found — install Flutter first." -ForegroundColor Red
    exit 1
}

if (Get-Command adb -ErrorAction SilentlyContinue) {
    $devices = adb devices
    if ($devices -match "`t(device|offline|recovery)`r?$") {
        adb reverse tcp:8080 tcp:8080 | Out-Null
        Write-Host "adb reverse tcp:8080 tcp:8080 established" -ForegroundColor Green
    } else {
        Write-Host "No Android device/emulator connected yet — adb reverse will be retried by flutter run guidance in the README." -ForegroundColor Yellow
    }
} else {
    Write-Host "adb not found — install Android SDK platform-tools, or the app cannot reach localhost:8080." -ForegroundColor Yellow
    Write-Host "  winget install Google.PlatformTools" -ForegroundColor DarkGray
}

Push-Location $dashboard
try {
    Write-Host "Starting Flutter (device/emulator) ..." -ForegroundColor Cyan
    Write-Host "(Backend must be running — scripts\start-backend.ps1)" -ForegroundColor DarkGray
    flutter run
}
finally {
    Pop-Location
}
