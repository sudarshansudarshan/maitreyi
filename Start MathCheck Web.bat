@echo off
setlocal
rem Double-click to start MathCheck web on Windows, then it opens in your browser.
cd /d "%~dp0" || exit /b 1
if not exist ".runtime\node\node.exe" (
  echo Project-local Node.js is missing. See the Setup section in README.md.
  pause
  exit /b 1
)
if not defined PORT set "PORT=4747"
start "" powershell -NoProfile -WindowStyle Hidden -Command "Start-Sleep -Seconds 2; Start-Process ('http://localhost:' + $env:PORT)"
".runtime\node\node.exe" server.js
pause
