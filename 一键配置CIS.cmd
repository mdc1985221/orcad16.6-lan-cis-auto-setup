@echo off
setlocal
cd /d "%~dp0"
title OrCAD 16.6 LAN CIS Setup
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0orcad166-lan-cis\scripts\Start-CISSetup.ps1"
pause
