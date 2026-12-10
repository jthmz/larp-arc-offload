@echo off
setlocal
set "PSModulePath="
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0Uninstall.ps1" %*
set "ArcExit=%errorlevel%"
if not "%ArcExit%"=="0" pause
exit /b %ArcExit%
