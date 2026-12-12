@echo off
rem Installs the FFmpeg context menu for the current user (no admin rights).
rem Options: -Language en or de, -SkipFFmpegDownload, -UpdateFFmpeg
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\Install.ps1" %*
set "RC=%ERRORLEVEL%"
echo.
pause
exit /b %RC%
