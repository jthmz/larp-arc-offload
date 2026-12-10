@echo off
setlocal
set "PSModulePath="
if "%~1"=="" (
    call "%~dp0Joe Dash.cmd"
    exit /b
)
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Play.ps1" %*
set "ArcExit=%errorlevel%"
if not "%ArcExit%"=="0" pause
exit /b %ArcExit%
