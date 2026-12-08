@echo off
setlocal
cd /d "%~dp0"
title Heart Attack - remake
set "POWERSHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%POWERSHELL%" set "POWERSHELL=powershell.exe"
"%POWERSHELL%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\serve.ps1" -Open
if errorlevel 1 pause
endlocal
