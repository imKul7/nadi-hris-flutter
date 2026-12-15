@echo off
cd /d "%~dp0"
where node >nul 2>nul
if errorlevel 1 (
  echo Pasang Node.js 24 LTS lalu buka kembali MULAI.bat.
  pause
  exit /b 1
)
node scripts\demo-laptop.mjs
if errorlevel 1 pause
