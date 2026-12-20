@echo off
chcp 65001 >nul
title Исправление сети - сервер
:: Самоповышение до администратора
net session >nul 2>&1
if %errorlevel% neq 0 (
    powershell -Command "Start-Process '%~f0' -Verb RunAs"
    exit /b
)
cd /d "%~dp0"
start "" http://localhost:5000
python app.py
pause
