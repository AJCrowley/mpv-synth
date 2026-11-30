@echo off
setlocal
title mpv-synth installer
echo Running full mpv-synth installation...

:: -----------------------------------------------------------------------
:: Admin check -- net session is a reliable proxy for elevation status.
:: The path is handed to PowerShell through an environment variable, so
:: spaces, apostrophes, ampersands or brackets in the folder name can't
:: break the quoting, and a refused or failed UAC prompt is reported
:: instead of the window just closing.
:: -----------------------------------------------------------------------
net session >nul 2>&1
if %errorlevel% neq 0 goto :elevate
goto :elevated

:elevate
echo Requesting administrator privileges...
set "MPVS_SELF=%~f0"
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath $env:MPVS_SELF -Verb RunAs -WorkingDirectory (Split-Path -Parent $env:MPVS_SELF) -Wait } catch { Write-Host ('Could not start as administrator: ' + $_.Exception.Message) -ForegroundColor Red; exit 1 }"
if errorlevel 1 goto :noadmin
exit /b

:noadmin
echo.
echo The installer needs administrator permission and did not get it.
echo Right-click INSTALL.BAT, choose "Run as administrator" and accept the prompt.
echo.
pause
exit /b 1

:elevated
cd /d "%~dp0"
if not exist "%~dp0updater.bat" goto :missing
if not exist "%~dp0installer\mpv-install.bat" goto :missing

:: Run updater (downloads mpv, VapourSynth, SVPflow, ffmpeg, yt-dlp)
call "%~dp0updater.bat" /u /i

:: Without mpv there is nothing to install. Say so, and keep this file so the
:: install can simply be run again.
if not exist "%~dp0mpv.exe" goto :nompv

:: Install (sets PATH, ACLs, etc.)
call "%~dp0installer\mpv-install.bat" /u /i

:: Pause until everything done for safe self-deletion
echo.
echo mpv-synth install complete
pause
:: Self-delete (only reached after a successful install)
(goto) 2>nul & del "%~f0"

:missing
echo.
echo Some of the install files are missing next to INSTALL.BAT (updater.bat or the
echo installer folder). Extract the whole zip first, then run INSTALL.BAT from the
echo extracted folder; running it from inside the zip does not work.
echo.
pause
exit /b 1

:nompv
echo.
echo mpv could not be downloaded, so the install did not finish.
echo Scroll up for the reason. Common causes: no internet connection, a firewall or
echo antivirus blocking PowerShell, or GitHub being temporarily unreachable.
echo A log of the attempt was saved to: %TEMP%\mpv-synth-updater.log
echo INSTALL.BAT has been kept, so you can run it again.
echo.
pause
exit /b 1
