@echo off
title CareyClash v1.01 - Build Apple-Style EXE Installer
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\build_installer.ps1"
echo.
pause
