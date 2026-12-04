@echo off
chcp 65001 >nul
setlocal
where node >nul 2>nul
if errorlevel 1 (
  echo [ERROR] Node.js not found in PATH.
  echo Install Node.js LTS, or edit this bat to point to node.exe
  pause
  exit /b 1
)
node "%~dp0tagstat.js" %*
endlocal
