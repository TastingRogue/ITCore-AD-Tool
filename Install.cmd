@echo off
rem Double-click to install ITCore for the current user. Add -Silent for an unattended install.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-ITCore.ps1" %*
if errorlevel 1 pause
