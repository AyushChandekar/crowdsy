<#
.SYNOPSIS
  One-time (but safe to re-run) setup for the Crowdsy repo on Windows.

.DESCRIPTION
  Checks the required toolchains, restores dependencies for the Rust backend
  and the Flutter app, creates backend/.env from the template if missing, and
  prints the checklist of values you still need to fill in.

  Nothing here deploys anything, installs system-wide software, or touches
  paid services. Re-running is always safe.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\setup.ps1
#>
[CmdletBinding()]
param(
    # Skip the (slow) first `cargo fetch` of dependencies.
    [switch]$Quick
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function Write-Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "    OK  $msg" -ForegroundColor Green }
function Write-Warn2($msg){ Write-Host "    !!  $msg" -ForegroundColor Yellow }

Write-Host "Crowdsy setup" -ForegroundColor Magenta
Write-Host "Repository: $root"

# ── 1. Toolchain checks ──────────────────────────────────────────────────────
Write-Step "Checking toolchains"

$hasCargo = [bool](Get-Command cargo -ErrorAction SilentlyContinue)
if ($hasCargo) {
    Write-Ok ("cargo " + ((cargo --version) -replace 'cargo ', ''))
} else {
    Write-Warn2 "cargo not found - install Rust: https://rustup.rs  (winget install Rustlang.Rustup)"
}

$hasFlutter = [bool](Get-Command flutter -ErrorAction SilentlyContinue)
if ($hasFlutter) {
    Write-Ok ((flutter --version | Select-Object -First 1))
} else {
    Write-Warn2 "flutter not found - install Flutter: https://docs.flutter.dev/get-started/install/windows"
}

$hasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)
if ($hasGit) { Write-Ok "git" } else { Write-Warn2 "git not found" }

$hasPython = [bool](Get-Command python -ErrorAction SilentlyContinue)
if ($hasPython) {
    Write-Ok ("python " + ((python --version) -replace 'Python ', '') + " (only needed once, for the PET model export)")
} else {
    Write-Warn2 "python not found - only needed to export the PET model once (see README, Model setup)"
}

# ── 2. Backend environment file ──────────────────────────────────────────────
Write-Step "Backend configuration (.env)"

$envExample = Join-Path $root 'backend\.env.example'
$envFile    = Join-Path $root 'backend\.env'

if (-not (Test-Path $envFile)) {
    if (Test-Path $envExample) {
        Copy-Item $envExample $envFile
        Write-Ok "created backend\.env from .env.example"
    } else {
        Write-Warn2 "backend\.env.example missing - cannot create backend\.env"
    }
} else {
    Write-Ok "backend\.env already exists (left untouched)"
}

# Models directory (the exported pet.onnx lives here — git-ignored).
$modelsDir = Join-Path $root 'backend\models'
if (-not (Test-Path $modelsDir)) { New-Item -ItemType Directory -Path $modelsDir | Out-Null }
Write-Ok "backend\models ready"

# ── 3. Dependencies ──────────────────────────────────────────────────────────
if ($hasCargo -and -not $Quick) {
    Write-Step "Fetching Rust dependencies (first run downloads ~200 MB)"
    Push-Location (Join-Path $root 'backend')
    try { cargo fetch; Write-Ok "cargo fetch complete" }
    catch { Write-Warn2 "cargo fetch failed - run it later inside backend\" }
    Pop-Location
} elseif ($Quick) {
    Write-Step "Skipping cargo fetch (-Quick)"
}

if ($hasFlutter) {
    Write-Step "Resolving Flutter packages"
    Push-Location (Join-Path $root 'dashboard')
    try { flutter pub get; Write-Ok "flutter pub get complete" }
    catch { Write-Warn2 "flutter pub get failed - run it later inside dashboard\" }
    Pop-Location
}

# ── 4. Post-setup checklist ──────────────────────────────────────────────────
Write-Step "Fill in backend\.env (never commit it)"
Write-Host @"
    Required for full functionality:
      SUPABASE_DB_URL           Supabase Postgres connection string (with PostGIS)
      SUPABASE_URL              https://<project>.supabase.co
      SUPABASE_SERVICE_ROLE_KEY Supabase service-role key (Storage uploads)
    Optional integrations:
      FIREBASE_SERVICE_ACCOUNT_KEY   path to serviceAccountKey.json (roles + FCM push)
      OPENWEATHER_API_KEY            weather parity with the old Java service
      TWILIO_*                       SOS SMS/WhatsApp alerts
    The PET model (one-time export, see README 'Model setup'):
      backend\models\pet.onnx
"@

Write-Step "Done. Next:"
Write-Host @"
    One command (backend + Flutter Web):   powershell -ExecutionPolicy Bypass -File scripts\start-all.ps1
    Backend only:                          powershell -ExecutionPolicy Bypass -File scripts\start-backend.ps1
    Flutter Web only:                      powershell -ExecutionPolicy Bypass -File scripts\start-flutter-web.ps1
    Mobile (adb reverse + flutter run):    powershell -ExecutionPolicy Bypass -File scripts\start-mobile.ps1
"@ -ForegroundColor Green
