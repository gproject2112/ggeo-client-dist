@echo off
cls
cd /d "%~dp0"
setlocal

REM A stale PYTHONHOME/PYTHONPATH from an older Python breaks every
REM interpreter in this tree ("platform independent libraries <prefix>").
REM GGeo's runtime is self-contained, so ignore them for the whole chain.
set "PYTHONHOME="
set "PYTHONPATH="

REM Interpreter resolution: prefer an explicitly supported Python (3.11-3.13)
REM over whatever `python` happens to resolve to (Store alias / newer major).
set "PY="
if exist "C:\Program Files\Python313\python.exe" set "PY="C:\Program Files\Python313\python.exe""
if not defined PY if exist "C:\Program Files\Python312\python.exe" set "PY="C:\Program Files\Python312\python.exe""
if not defined PY if exist "C:\Program Files\Python311\python.exe" set "PY="C:\Program Files\Python311\python.exe""
if not defined PY (
  py -3.13 -c "import sys" >nul 2>&1 && set "PY=py -3.13"
)
if not defined PY (
  py -3.12 -c "import sys" >nul 2>&1 && set "PY=py -3.12"
)
if not defined PY (
  py -3.11 -c "import sys" >nul 2>&1 && set "PY=py -3.11"
)
if not defined PY (
  for /f "delims=" %%V in ('python -c "import sys;print(f'{sys.version_info.major}.{sys.version_info.minor}')" 2^>nul') do (
    if "%%V"=="3.13" set "PY=python"
    if "%%V"=="3.12" set "PY=python"
    if "%%V"=="3.11" set "PY=python"
  )
)

if not defined PY (
  echo GGeo requires Python 3.11, 3.12, or 3.13.
  echo Run Install-GGEO.bat, or install Python from python.org.
  pause
  exit /b 1
)

call %PY% _internal\scripts\menu.py
exit /b %errorlevel%
