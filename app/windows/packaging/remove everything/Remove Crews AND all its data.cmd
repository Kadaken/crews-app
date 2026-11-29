@echo off
setlocal
title Remove Crews AND all its data
set "APPDIR=%LOCALAPPDATA%\crews"
set "TASK=CrewsBridge"
set "REGKEY=HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\Crews"
echo.
echo  This deletes EVERYTHING Crews put on this computer:
echo    - the app and its background helper
echo    - both shortcuts and the sign-in task
echo    - your API keys, settings and every conversation
echo.
echo  Your project files are never touched. Read
echo  "WARNING - WHAT THIS DELETES.txt" for the details.
echo.
choice /c YN /m " Delete all of it"
if errorlevel 2 exit /b 0

rem Stop the background helper first: it runs out of the folder being
rem deleted, and a running process holds its files open.
schtasks /end /tn "%TASK%" >nul 2>&1
schtasks /delete /f /tn "%TASK%" >nul 2>&1
powershell -NoProfile -Command "Remove-Item ([Environment]::GetFolderPath('Desktop')+'\Crews.lnk') -ErrorAction SilentlyContinue"
powershell -NoProfile -Command "Remove-Item ([Environment]::GetFolderPath('Programs')+'\Crews.lnk') -ErrorAction SilentlyContinue"
reg delete "%REGKEY%" /f 2>nul
rmdir /s /q "%USERPROFILE%\.config\crews" 2>nul
rmdir /s /q "%USERPROFILE%\.config\crews" 2>nul

rem The app folder may be where this script runs from, so a helper
rem finishes that one a moment later.
start "" /min cmd /c "timeout /t 2 >nul & rmdir /s /q "%APPDIR%""
echo.
echo  Done. Crews has left no trace on this computer.
timeout /t 3 >nul
exit /b 0
