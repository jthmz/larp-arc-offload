@echo off
setlocal
set "PSModulePath="
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-Setup.ps1" %*
set "setup_rc=%ERRORLEVEL%"
pause
exit /b %setup_rc%
