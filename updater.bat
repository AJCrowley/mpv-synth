@echo off
setlocal
title mpv-synth updater
:: -----------------------------------------------------------------------
:: updater.bat -- installs or updates mpv and its support software (ffmpeg,
:: yt-dlp, Deno, VapourSynth, SVPflow, subliminal) with installer\updater.ps1.
:: mpv-synth's own scripts and settings are not touched; the mpv-synth app
:: updates those.
::
::   /u   unattended: no pause at the end (used by INSTALL.BAT)
::
:: Exit code: 0 = all up to date, 1 = something failed.
:: -----------------------------------------------------------------------
net session >nul 2>&1
if not errorlevel 1 goto :elevated

:: The path and flag travel in environment variables, so odd characters in the
:: folder name can't break the quoting.
echo Requesting administrator privileges...
set "MPVS_SELF=%~f0"
set "MPVS_ARGS=%~1"
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -Command "try { $p = @{ FilePath = $env:MPVS_SELF; Verb = 'RunAs'; Wait = $true }; if ($env:MPVS_ARGS) { $p.ArgumentList = $env:MPVS_ARGS }; Start-Process @p } catch { Write-Host ('Could not start as administrator: ' + $_.Exception.Message) -ForegroundColor Red; exit 1 }" && exit /b 0
echo.
echo The updater needs administrator permission and did not get it.
echo Right-click updater.bat, choose "Run as administrator" and accept the prompt.
echo.
pause
exit /b 1

:elevated
set "PS=powershell"
where pwsh >nul 2>&1
if not errorlevel 1 set "PS=pwsh"
%PS% -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%~dp0installer\updater.ps1"
set "RC=%errorlevel%"

if /i "%~1"=="/u" exit /b %RC%
echo.
if "%RC%"=="0" (
    timeout 5
) else (
    echo The update did not finish. Read the messages above, or the log at:
    echo "%TEMP%\mpv-synth-updater.log"
    echo.
    pause
)
exit /b %RC%
