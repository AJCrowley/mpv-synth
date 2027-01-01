@echo off
setlocal
title mpv-synth installer
:: -----------------------------------------------------------------------
:: Installs everything mpv-synth needs into this folder, registers the player
:: with Windows, and then deletes itself. Use updater.bat after that.
:: -----------------------------------------------------------------------
net session >nul 2>&1
if not errorlevel 1 goto :elevated

:: The path travels in an environment variable, so spaces, apostrophes,
:: ampersands or brackets in the folder name can't break the quoting. The exit is
:: on the same line because this file may be gone by the time that command returns.
echo Requesting administrator privileges...
set "MPVS_SELF=%~f0"
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -Command "try { Start-Process -FilePath $env:MPVS_SELF -Verb RunAs -Wait } catch { Write-Host ('Could not start as administrator: ' + $_.Exception.Message) -ForegroundColor Red; exit 1 }" && exit /b 0
echo.
echo The installer needs administrator permission and did not get it.
echo Right-click INSTALL.BAT, choose "Run as administrator" and accept the prompt.
echo.
pause
exit /b 1

:elevated
cd /d "%~dp0"
for %%F in (updater.bat installer\updater.ps1 installer\mpv-install.bat installer\mpv-icon.ico portable_config\mpv.conf) do if not exist "%~dp0%%F" goto :missing

:: Download mpv and its support software
echo Running full mpv-synth installation...
call "%~dp0updater.bat" /u
set "RC=%errorlevel%"

:: Without mpv there is nothing to register.
if not exist "%~dp0mpv.exe" goto :nompv

:: Register file types, AutoPlay and the Start Menu entry
call "%~dp0installer\mpv-install.bat" /u
if errorlevel 1 set "RC=1"

echo.
if not "%RC%"=="0" goto :incomplete
echo mpv-synth install complete
pause
:: Self-delete (only reached after a successful install)
(goto) 2>nul & del "%~f0"

:incomplete
echo mpv is installed, but some parts could not be. Scroll up for the reason, or read
echo the log: "%TEMP%\mpv-synth-updater.log"
echo INSTALL.BAT has been kept, so you can run it again to add what is missing.
echo.
pause
exit /b 1

:missing
echo.
echo Some of the install files are missing next to INSTALL.BAT. Extract the whole zip
echo first, then run INSTALL.BAT from the extracted folder; running it from inside the
echo zip does not work.
echo.
pause
exit /b 1

:nompv
echo.
echo mpv could not be downloaded, so the install did not finish.
echo Scroll up for the reason. Common causes: no internet connection, a firewall or
echo antivirus blocking PowerShell, or GitHub being temporarily unreachable.
echo A log of the attempt was saved to: "%TEMP%\mpv-synth-updater.log"
echo INSTALL.BAT has been kept, so you can run it again.
echo.
pause
exit /b 1
