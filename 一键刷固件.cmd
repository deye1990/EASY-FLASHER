@echo off
chcp 65001 >nul
title 一键刷固件
powershell -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0flash.ps1"
if errorlevel 1 pause
