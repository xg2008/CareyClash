@echo off
title CareyClash Open-Source v1.01 - Upload to GitHub
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\publish_github.ps1"
echo.
pause
