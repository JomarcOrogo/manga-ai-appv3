@echo off
cd /d "%~dp0"

start "" "%~dp0backend\manga_ai_backend.exe"
timeout /t 3 /nobreak >nul

start "" "%~dp0frontend\manga_ai_frontend.exe"