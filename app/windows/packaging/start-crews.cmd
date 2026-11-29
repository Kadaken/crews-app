@echo off
setlocal
rem Starts Crews's background helper if it is not answering,
rem waits for it, then opens the window. Same job as the Linux launcher: the
rem window without the helper is an empty white box, so the helper comes first.
set "HEALTH=http://127.0.0.1:8765/health"
set "TASK=CrewsBridge"
set "APP=%LOCALAPPDATA%\crews\crews.exe"
powershell -NoProfile -Command "try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 2 '%HEALTH%' | Out-Null; exit 0 } catch { exit 1 }"
if errorlevel 1 (
  schtasks /run /tn "%TASK%" >nul 2>&1
  for /l %%i in (1,1,20) do (
    powershell -NoProfile -Command "try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 1 '%HEALTH%' | Out-Null; exit 0 } catch { exit 1 }"
    if not errorlevel 1 goto ready
    timeout /t 1 /nobreak >nul
  )
)
:ready
start "" "%APP%" %*
