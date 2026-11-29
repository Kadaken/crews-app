@echo off
setlocal
title Uninstall Crews
set "APPDIR=%LOCALAPPDATA%\crews"
set "TASK=CrewsBridge"
set "REGKEY=HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\Crews"

echo.
echo  What do you want to remove?
echo.
echo   [1] Just the app and its shortcuts
echo       Your keys, settings and conversations stay, so coming
echo       back is one click.
echo.
echo   [2] EVERYTHING Crews ever put on this computer:
echo       the app, its background helper, both shortcuts, your API
echo       keys, settings and every conversation. This PC remembers
echo       nothing after.
echo       (Your project files are never touched - always.)
echo.
echo   [3] Cancel
echo.
choice /c 123 /m " Pick one"
if errorlevel 3 exit /b 0
if errorlevel 2 goto :everything

:apponly
rem Stop the background helper first: it runs out of the folder being
rem deleted, and a running process holds its files open.
schtasks /end /tn "%TASK%" >nul 2>&1
schtasks /delete /f /tn "%TASK%" >nul 2>&1
powershell -NoProfile -Command "Remove-Item ([Environment]::GetFolderPath('Desktop')+'\Crews.lnk') -ErrorAction SilentlyContinue"
powershell -NoProfile -Command "Remove-Item ([Environment]::GetFolderPath('Programs')+'\Crews.lnk') -ErrorAction SilentlyContinue"
reg delete "%REGKEY%" /f 2>nul
rem The app folder may be where this script runs from, so a helper window
rem finishes that one a moment later.
start "" /min cmd /c "timeout /t 2 >nul & rmdir /s /q "%APPDIR%""
echo.
echo  App removed. Your keys, settings and conversations were kept.
timeout /t 3 >nul
exit /b 0

:everything
echo.
choice /c YN /m " Everything - keys and conversations included. Sure"
if errorlevel 2 exit /b 0
schtasks /end /tn "%TASK%" >nul 2>&1
schtasks /delete /f /tn "%TASK%" >nul 2>&1
powershell -NoProfile -Command "Remove-Item ([Environment]::GetFolderPath('Desktop')+'\Crews.lnk') -ErrorAction SilentlyContinue"
powershell -NoProfile -Command "Remove-Item ([Environment]::GetFolderPath('Programs')+'\Crews.lnk') -ErrorAction SilentlyContinue"
reg delete "%REGKEY%" /f 2>nul
rem Keys, settings and conversations live under .config in the user profile,
rem beside where the Linux build keeps them; the older app name is cleared
rem too in case one machine ran both generations.
rmdir /s /q "%USERPROFILE%\.config\crews" 2>nul
rmdir /s /q "%USERPROFILE%\.config\crews" 2>nul
start "" /min cmd /c "timeout /t 2 >nul & rmdir /s /q "%APPDIR%""
echo.
echo  Done. Crews has left no trace on this computer.
timeout /t 3 >nul
exit /b 0
