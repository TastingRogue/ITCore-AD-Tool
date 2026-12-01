@echo off
powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0ITCore.ps1" -Demo
if errorlevel 1 pause
