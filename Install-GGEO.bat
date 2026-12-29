@echo off
REM GGeo Client - one-click installer launcher (Windows).
REM Self-elevates, then runs the PowerShell monitor in this folder.
setlocal

net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Requesting Administrator permission...
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)

REM Elevated shells start in C:\Windows\System32 - return to our folder first.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-GGEO.ps1" %*
if errorlevel 1 (
  echo.
  echo Installer failed. Scroll up for the exact error, or run this from an
  echo elevated PowerShell window to keep it visible:
  echo   powershell -NoProfile -ExecutionPolicy Bypass -File Install-GGEO.ps1 -DryRun
  pause
)
exit /b %errorlevel%
