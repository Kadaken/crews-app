# install-windows.ps1 - build and install Crews on Windows.
# Usage:  powershell -ExecutionPolicy Bypass -File .\install-windows.ps1
#
# The Windows counterpart of install-native.sh. It does the same four things:
# build the app, install the bridge beside it, keep the bridge running, and put
# the app somewhere the user can start it.
#
# Where the two systems differ:
#   - Linux keeps the bridge alive with its service manager. Windows has no
#     per-user equivalent, so a logon task takes that role: it starts the bridge
#     when the user signs in and restarts it if it stops.
#   - The launcher is a shortcut rather than a shell script, so it needs a real
#     program to point at. That is a small starter script which makes sure the
#     bridge is up before opening the window, exactly as the Linux launcher does.

$ErrorActionPreference = "Stop"

$Root       = Split-Path -Parent $MyInvocation.MyCommand.Path
$AppSource  = Join-Path $Root "app"
$BundleDir  = Join-Path $AppSource "build\windows\x64\runner\Release"
$AppData    = Join-Path $env:LOCALAPPDATA "crews"
$BridgeDir  = Join-Path $AppData "bridge"
$ToolDir    = Join-Path $BridgeDir "tools"
$ServerPath = Join-Path $BridgeDir "crews_server.py"
$StarterPath= Join-Path $AppData "start-crews.cmd"
$TaskName   = "CrewsBridge"
$HealthUrl  = "http://127.0.0.1:8765/health"

function Say([string]$text)  { Write-Host $text }
function Bold([string]$text) { Write-Host $text -ForegroundColor Cyan }
function Fail([string]$text) { Write-Host $text -ForegroundColor Red; exit 1 }

function Find-Program([string]$name) {
    $found = Get-Command $name -ErrorAction SilentlyContinue
    if ($found) { return $found.Source }
    return $null
}

# ---------------------------------------------------------------- requirements
$Python = Find-Program "python.exe"
if (-not $Python) { $Python = Find-Program "python" }
if (-not $Python) {
    Fail "MISSING: Python. Install it from python.org or with: choco install python3"
}
# Windows ships a stand-in named python.exe that only opens the store page. It
# answers to the name but not to --version, so ask before trusting it.
$probe = & $Python --version 2>&1
if ($LASTEXITCODE -ne 0 -or "$probe" -notmatch "Python 3") {
    Fail "MISSING: a real Python 3. '$Python' is the Microsoft Store placeholder."
}
Say "Python: $Python ($probe)"

$Flutter = Find-Program "flutter.bat"
if (-not $Flutter) { $Flutter = Find-Program "flutter" }
if (-not $Flutter) { Fail "MISSING: Flutter. Install it and put it on PATH." }
Say "Flutter: $Flutter"

# The terminal inside the workbench needs this; without it the app still runs
# but every terminal reports that it cannot start.
Bold "Checking the terminal support package..."
& $Python -c "import winpty" 2>$null
if ($LASTEXITCODE -ne 0) {
    Say "  installing pywinpty..."
    & $Python -m pip install --quiet pywinpty
    & $Python -c "import winpty" 2>$null
    if ($LASTEXITCODE -ne 0) { Fail "Could not install pywinpty." }
}
Say "  pywinpty present"

# ---------------------------------------------------------------------- build
Bold "Building Crews..."
Push-Location $AppSource
try {
    & $Flutter config --enable-windows-desktop | Out-Null
    & $Flutter build windows --release
    if ($LASTEXITCODE -ne 0) { Fail "The build failed." }
} finally {
    Pop-Location
}

$Exe = Join-Path $BundleDir "crews_app.exe"
if (-not (Test-Path $Exe)) {
    $candidate = Get-ChildItem $BundleDir -Filter *.exe -ErrorAction SilentlyContinue |
                 Select-Object -First 1
    if (-not $candidate) { Fail "No built program found in $BundleDir" }
    $Exe = $candidate.FullName
}
Say "Built: $Exe"

# -------------------------------------------------------------------- install
Bold "Installing..."
New-Item -ItemType Directory -Force -Path $AppData, $BridgeDir, $ToolDir | Out-Null

# The running program holds its own file open, so replacing it fails while the
# app is open. Everything else still lands, and the user is told to reopen.
$restartNeeded = $false
Get-ChildItem $BundleDir -Recurse | ForEach-Object {
    $target = Join-Path $AppData $_.FullName.Substring($BundleDir.Length).TrimStart('\')
    try {
        if ($_.PSIsContainer) {
            New-Item -ItemType Directory -Force -Path $target | Out-Null
        } else {
            Copy-Item $_.FullName $target -Force -ErrorAction Stop
        }
    } catch {
        $restartNeeded = $true
    }
}
Say "App installed -> $AppData"

foreach ($pair in @(
    @{ From = (Join-Path $Root "crews_server.py");            To = $ServerPath },
    @{ From = (Join-Path $Root "commands.py");                  To = (Join-Path $BridgeDir "commands.py") },
    @{ From = (Join-Path $Root "ed25519_verify.py");           To = (Join-Path $BridgeDir "ed25519_verify.py") },
    @{ From = (Join-Path $Root "tools\crews_batch_server.py");   To = (Join-Path $ToolDir "crews_batch_server.py") },
    @{ From = (Join-Path $Root "tools\qwen_mcp_bridge.mjs");    To = (Join-Path $ToolDir "qwen_mcp_bridge.mjs") }
)) {
    if (Test-Path $pair.From) { Copy-Item $pair.From $pair.To -Force }
}
Say "Bridge installed -> $BridgeDir"

# Only this account may read the folder: it holds API keys and conversations.
# Windows expresses that as an access list, not as permission bits.
& icacls $AppData /inheritance:r /grant:r "$($env:USERNAME):(OI)(CI)F" 2>&1 | Out-Null

# ------------------------------------------------------- keep the bridge alive
Bold "Registering the bridge to start at sign-in..."
$InstalledApp = Join-Path $AppData (Split-Path $Exe -Leaf)

$action  = New-ScheduledTaskAction -Execute $Python -Argument "`"$ServerPath`"" -WorkingDirectory $BridgeDir
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -Hidden
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Settings $settings -Force | Out-Null
Say "Sign-in task registered: $TaskName"

# ------------------------------------------------------------------- launcher
# Starts the bridge if it is not answering, waits for it, then opens the window.
@"
@echo off
setlocal
set HEALTH=$HealthUrl
powershell -NoProfile -Command "try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 '%HEALTH%' | Out-Null; exit 0 } catch { exit 1 }"
if errorlevel 1 (
  schtasks /run /tn "$TaskName" >nul 2>&1
  for /l %%i in (1,1,20) do (
    powershell -NoProfile -Command "try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 1 '%HEALTH%' | Out-Null; exit 0 } catch { exit 1 }"
    if not errorlevel 1 goto ready
    timeout /t 1 /nobreak >nul
  )
)
:ready
start "" "$InstalledApp" %*
"@ | Set-Content -Path $StarterPath -Encoding ASCII
Say "Launcher installed -> $StarterPath"

# --------------------------------------------------------------- start menu
$StartMenu = Join-Path $env:APPDATA "Microsoft\Windows\Start Menu\Programs"
$Shortcut  = Join-Path $StartMenu "Crews.lnk"
$shell = New-Object -ComObject WScript.Shell
$link = $shell.CreateShortcut($Shortcut)
$link.TargetPath       = $StarterPath
$link.WorkingDirectory = $AppData
$link.Description      = "Native desktop workbench for Claude Code, Codex, Gemini CLI, and Ollama"
$link.WindowStyle      = 7   # start minimised: the starter is a console script
if (Test-Path $InstalledApp) { $link.IconLocation = $InstalledApp }
$link.Save()
Say "Start menu entry installed -> $Shortcut"

# ------------------------------------------------------------------- start now
Bold "Starting the bridge..."
Start-ScheduledTask -TaskName $TaskName
$up = $false
foreach ($i in 1..25) {
    try {
        Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 $HealthUrl | Out-Null
        $up = $true
        break
    } catch { Start-Sleep -Milliseconds 400 }
}

Write-Host ""
if ($up) {
    Write-Host "Installed Crews." -ForegroundColor Green
    Write-Host "  Start menu:  Crews"
    Write-Host "  Backend:     scheduled task $TaskName (running)"
} else {
    Write-Host "Installed, but the bridge did not answer." -ForegroundColor Yellow
    Write-Host "  Try by hand:  $Python `"$ServerPath`""
}
if ($restartNeeded) {
    Write-Host ""
    Write-Host "CLOSE AND REOPEN CREWS." -ForegroundColor Cyan
    Write-Host "  It was open, so its program file could not be replaced."
}
