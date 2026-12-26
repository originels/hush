@echo off
rem Builds Hush for Windows from this code, the way .github/workflows/windows.yml does: a double-click is enough.
rem It installs nothing. When a tool is missing, it says which one and how to get it.
setlocal EnableExtensions DisableDelayedExpansion
title Hush - builder
cd /d "%~dp0"
set "PYTHONUTF8=1"
set "MISSING="
set "PY="
set "OUT=apps\windows\target\release\bundle\nsis"
set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
rem Rust just installed is not in the PATH of the windows opened before it
set "PATH=%PATH%;%USERPROFILE%\.cargo\bin"

if not exist "apps\windows\prepare.py" (
  echo This file needs the rest of the code of Hush beside it.
  echo Get it all: https://github.com/originels/hush, then Code, then Download ZIP, and extract it.
  goto failed
)

echo.
echo [1/3] Looking for the tools
rem run, not only looked for: Windows has a "python" that only opens its store
py -3 -c "" >nul 2>&1 && set "PY=py -3"
if not defined PY python -c "" >nul 2>&1 && set "PY=python"
if not defined PY call :missing "Python 3" "winget install -e --id Python.Python.3.13"
cargo --version >nul 2>&1 || call :missing "Rust" "winget install -e --id Rustlang.Rustup"
call npx --version >nul 2>&1 || call :missing "Node.js" "winget install -e --id OpenJS.NodeJS.LTS"
set "VC="
if exist "%VSWHERE%" for /f "usebackq delims=" %%i in (`"%VSWHERE%" -latest -products * -requiresAny -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 Microsoft.VisualStudio.Component.VC.Tools.ARM64 -property installationPath`) do set "VC=%%i"
if not defined VC call :missing "C++ tools of Visual Studio" "winget install -e --id Microsoft.VisualStudio.2022.BuildTools --override ""--wait --passive --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended"""
if defined MISSING (
  echo.
  echo Install what is missing with the lines above, in a terminal, then start this file again.
  goto failed
)
echo       all there

echo.
echo [2/3] Logos, types, translations and IP addresses
%PY% apps\windows\prepare.py || goto failed
%PY% scripts\ip.py || goto failed

echo.
echo [3/3] Building Hush: 10 to 30 minutes the first time, and it needs the Internet
if exist "%OUT%\*.exe" del /q "%OUT%\*.exe"
pushd apps\windows\app
call npx --yes @tauri-apps/cli@2 build -- --locked
set "CODE=%ERRORLEVEL%"
popd
if not "%CODE%"=="0" goto failed
set "SETUP="
for %%f in ("%OUT%\*.exe") do set "SETUP=%%~ff"
if not defined SETUP goto failed

echo.
echo Done. The installer of Hush is here:
echo   "%SETUP%"
if not defined CI (
  explorer /select,"%SETUP%"
  pause
)
exit /b 0

:missing
set "MISSING=1"
set "HOW=%~2"
echo.
echo   Missing: %~1
setlocal EnableDelayedExpansion
echo     !HOW:""="!
endlocal
exit /b 0

:failed
echo.
echo Hush was not built.
if not defined CI pause
exit /b 1
