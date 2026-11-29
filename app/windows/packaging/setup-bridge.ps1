# setup-bridge.ps1 - the bridge half of the packaged Windows install.
#
# "Install Crews.cmd" calls this twice: once with -CheckOnly before
# any file is copied (so a machine without Python fails while nothing has
# changed), and once for real after the copy. The real pass mirrors what
# install-windows.ps1 proved on the Windows test machine (2026-08-19 handoff):
# terminal support package, owner-only folder access, a sign-in task that
# keeps the bridge running, then start it and wait for /health.
#
# It lives in PowerShell rather than the .cmd because Register-ScheduledTask
# works for the signed-in user without elevation; schtasks /sc onlogon does not.

param([switch]$CheckOnly)

$ErrorActionPreference = "Stop"

$AppData    = Join-Path $env:LOCALAPPDATA "crews"
$BridgeDir  = Join-Path $AppData "bridge"
$ServerPath = Join-Path $BridgeDir "crews_server.py"
$TaskName   = "CrewsBridge"
$HealthUrl  = "http://127.0.0.1:8765/health"

function Fail([string]$text) { Write-Host $text -ForegroundColor Red; exit 1 }

# ------------------------------------------------------------------ find python
# python.exe first, then python, then the py launcher (python.org installs the
# launcher even when "add to PATH" was left unticked, so `py` is the fallback
# that saves the most installs). The Store stand-in answers to the name but
# not to --version, so every candidate is probed before being trusted.
$Python = $null
foreach ($candidate in @("python.exe", "python")) {
    $found = Get-Command $candidate -ErrorAction SilentlyContinue
    if (-not $found) { continue }
    $probe = & $found.Source --version 2>&1
    if ($LASTEXITCODE -eq 0 -and "$probe" -match "Python 3") {
        $Python = $found.Source
        break
    }
}
if (-not $Python) {
    $py = Get-Command "py" -ErrorAction SilentlyContinue
    if ($py) {
        $probe = & $py.Source -3 --version 2>&1
        if ($LASTEXITCODE -eq 0 -and "$probe" -match "Python 3") {
            # Resolve py to the real interpreter so the scheduled task and
            # pip target one concrete python, not the launcher's guess of
            # the day.
            $resolved = & $py.Source -3 -c "import sys; print(sys.executable)" 2>$null
            if ($LASTEXITCODE -eq 0 -and $resolved) { $Python = "$resolved".Trim() }
        }
    }
}
if (-not $Python) {
    Write-Host ""
    Write-Host "  MISSING: Python 3." -ForegroundColor Red
    Write-Host "  Install it from python.org and tick 'Add python.exe to PATH'."
    Write-Host "  (The 'python' Windows ships with is only a Store shortcut.)"
    exit 1
}
Write-Host "  Python: $Python"

if ($CheckOnly) { exit 0 }

# -------------------------------------------------------------- terminal support
# The terminal inside the workbench needs pywinpty; without it the app still
# runs but every terminal reports that it cannot start.
& $Python -c "import winpty" 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Host "  installing pywinpty..."
    & $Python -m pip install --quiet pywinpty
    & $Python -c "import winpty" 2>$null
    if ($LASTEXITCODE -ne 0) { Fail "  Could not install pywinpty." }
}
Write-Host "  terminal support: present"

if (-not (Test-Path $ServerPath)) {
    Fail "  The bridge is not at $ServerPath - run the installer, not this script."
}

# Only this account may read the folder: it holds API keys and conversations.
# Windows expresses that as an access list, not as permission bits.
& icacls $AppData /inheritance:r /grant:r "$($env:USERNAME):(OI)(CI)F" 2>&1 | Out-Null

# ------------------------------------------------------- keep the bridge alive
# Linux keeps the bridge up with a user service; Windows has no per-user
# equivalent, so a sign-in task takes that role and restarts it if it stops.
$action  = New-ScheduledTaskAction -Execute $Python -Argument "`"$ServerPath`"" -WorkingDirectory $BridgeDir
$trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit (New-TimeSpan -Seconds 0) -Hidden
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Settings $settings -Force | Out-Null
Write-Host "  sign-in task registered: $TaskName"

# ------------------------------------------------------------------- start now
Start-ScheduledTask -TaskName $TaskName
$up = $false
foreach ($i in 1..25) {
    try {
        Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 $HealthUrl | Out-Null
        $up = $true
        break
    } catch { Start-Sleep -Milliseconds 400 }
}
if (-not $up) {
    Write-Host "  The bridge did not answer at $HealthUrl." -ForegroundColor Yellow
    Write-Host "  Try by hand:  `"$Python`" `"$ServerPath`""
    exit 1
}
Write-Host "  bridge running"
exit 0
