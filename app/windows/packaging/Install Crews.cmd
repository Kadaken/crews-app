@echo off
setlocal
title Install Crews
rem Same folder install-windows.ps1 uses, so the two install paths land
rem identically: the app at the root, the bridge in bridge\ beside it.
set "DEST=%LOCALAPPDATA%\crews"
for /f "usebackq delims=" %%D in (`powershell -NoProfile -Command "[Environment]::GetFolderPath('Desktop')"`) do set "DESKTOP_LNK=%%D\Crews.lnk"
for /f "usebackq delims=" %%P in (`powershell -NoProfile -Command "[Environment]::GetFolderPath('Programs')"`) do set "START_LNK=%%P\Crews.lnk"

rem Running this from INSIDE the zip window lands in a temp folder with no
rem app/ next to it - the #1 way an install "does nothing" (CodeOp, 2026-08-12).
if not exist "%~dp0app\crews.exe" (
  echo.
  echo  Can't find the app files next to this installer.
  echo.
  echo  Most likely the zip was not extracted yet:
  echo    1. Close this window.
  echo    2. Right-click the downloaded zip and pick "Extract All".
  echo    3. Open the EXTRACTED folder and run "Install Crews.cmd" there.
  echo.
  pause
  exit /b 1
)

rem Python before any copying: without it the bridge cannot run and the app
rem opens an empty white window, so fail here while nothing has changed yet.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-bridge.ps1" -CheckOnly
if errorlevel 1 (
  echo.
  echo  Nothing was installed. Fix the above, then run this again.
  echo.
  pause
  exit /b 1
)

set "INSTALL_LOG=%TEMP%\crews-install.log"

echo.
echo  Installing Crews to %DEST%
echo  With antivirus checking each file this can take a minute or two.
echo  The file names below mean it is working.
echo.

rem /R:2 /W:2 IS LOAD-BEARING. robocopy defaults to ONE MILLION retries
rem thirty seconds apart, so a single locked file - antivirus holding a
rem freshly unzipped DLL, or the app still running - parks the install
rem for the rest of the week. Two quick retries, then fail out loud.
rem /XD keeps the mirror from deleting the bridge folder that lives
rem inside the same destination; the bridge is mirrored on its own next.
robocopy "%~dp0app" "%DEST%" /MIR /XD "%DEST%\bridge" /R:2 /W:2 /NDL /NP /NJH /LOG:"%INSTALL_LOG%" /TEE
set "RC=%ERRORLEVEL%"
if %RC% GEQ 8 (
  echo.
  echo  Copying the files failed. Windows reported code %RC%.
  echo  The details are in: %INSTALL_LOG%
  echo.
  echo  The usual causes:
  echo    - Crews is already running. Close it and run this again.
  echo    - Antivirus blocked the copy.
  echo    - There is not enough room on the drive.
  echo.
  pause
  exit /b 1
)
robocopy "%~dp0bridge" "%DEST%\bridge" /MIR /R:2 /W:2 /NDL /NP /NJH /LOG+:"%INSTALL_LOG%" /TEE
if %ERRORLEVEL% GEQ 8 (
  echo.
  echo  Copying the background helper failed. The details are in:
  echo  %INSTALL_LOG%
  echo.
  pause
  exit /b 1
)

rem Belt and braces: robocopy can report success and still leave the one
rem file that matters missing if the source was incomplete.
if not exist "%DEST%\crews.exe" (
  echo.
  echo  The copy finished but crews.exe is not in %DEST%.
  echo  The details are in: %INSTALL_LOG%
  echo.
  pause
  exit /b 1
)
echo.
echo  Files copied.

copy /y "%~dp0start-crews.cmd" "%DEST%\" >nul
copy /y "%~dp0Uninstall Crews.cmd" "%DEST%\" >nul
if not exist "%DEST%\Uninstall Crews.cmd" (
  echo  Note: the uninstaller could not be copied into the install folder.
  echo  Removing Crews later means deleting %DEST% by hand.
)

rem The helper: check the terminal support package, lock the folder to this
rem account (it holds keys and conversations), register the sign-in task,
rem and start the bridge now. The app is copied either way; a failure here
rem is said out loud, not hidden.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-bridge.ps1"
if errorlevel 1 (
  echo.
  echo  The app is installed but its background helper is not running.
  echo  The window will open empty until it is. Fix the above, then run
  echo  this installer again.
  echo.
)

rem Shortcuts point at the starter, which makes sure the helper is up
rem before opening the window (minimised: the starter is a console script).
powershell -NoProfile -Command "$s=(New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Programs')+'\Crews.lnk');$s.TargetPath='%DEST%\start-crews.cmd';$s.WorkingDirectory='%DEST%';$s.Description='Native desktop workbench for Claude Code, Codex, Gemini CLI, and Ollama';$s.WindowStyle=7;$s.IconLocation='%DEST%\crews.exe';$s.Save()"
powershell -NoProfile -Command "$s=(New-Object -ComObject WScript.Shell).CreateShortcut([Environment]::GetFolderPath('Desktop')+'\Crews.lnk');$s.TargetPath='%DEST%\start-crews.cmd';$s.WorkingDirectory='%DEST%';$s.Description='Native desktop workbench for Claude Code, Codex, Gemini CLI, and Ollama';$s.WindowStyle=7;$s.IconLocation='%DEST%\crews.exe';$s.Save()"

if not exist "%DESKTOP_LNK%" echo  Note: the Desktop shortcut could not be created.
if not exist "%START_LNK%" echo  Note: the Start Menu shortcut could not be created.

rem Register with Windows so it shows in Settings ^> Apps and can be removed
rem from there. HKCU (the current user's hive), not HKLM: a per-user install
rem never needs an administrator prompt. The app already works by this point,
rem so a failure here must not abort the install - one visible line instead.
set "REGKEY=HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\Crews"
set "REGFAIL=0"
reg add "%REGKEY%" /v DisplayName /t REG_SZ /d "Crews" /f >nul 2>nul || set "REGFAIL=1"
reg add "%REGKEY%" /v DisplayVersion /t REG_SZ /d "@CREWS_VERSION@" /f >nul 2>nul || set "REGFAIL=1"
reg add "%REGKEY%" /v Publisher /t REG_SZ /d "Kadaken" /f >nul 2>nul || set "REGFAIL=1"
reg add "%REGKEY%" /v InstallLocation /t REG_SZ /d "%DEST%" /f >nul 2>nul || set "REGFAIL=1"
reg add "%REGKEY%" /v DisplayIcon /t REG_SZ /d "%DEST%\crews.exe" /f >nul 2>nul || set "REGFAIL=1"
reg add "%REGKEY%" /v UninstallString /t REG_SZ /d "\"%DEST%\Uninstall Crews.cmd\"" /f >nul 2>nul || set "REGFAIL=1"
reg add "%REGKEY%" /v NoModify /t REG_DWORD /d 1 /f >nul 2>nul || set "REGFAIL=1"
reg add "%REGKEY%" /v NoRepair /t REG_DWORD /d 1 /f >nul 2>nul || set "REGFAIL=1"
if "%REGFAIL%"=="1" (
  echo  Installed and ready, but it could not be added to Windows Settings ^> Apps.
)

echo  Done. Crews is in your Start Menu and on your Desktop.
echo.
choice /c YN /m " Open Crews now"
if errorlevel 2 exit /b 0
start "" "%DEST%\start-crews.cmd"
