@echo OFF
:: -----------------------------------------------------------------------
:: updater.bat -- launcher for updater.ps1
:: If not running as administrator, re-launches itself elevated so that
:: installs directly into Program Files work without the user needing to
:: manually right-click "Run as administrator".
::
:: BOOTSTRAP: before running, checks whether a NEWER updater.ps1 exists in
:: the latest mpv-synth GitHub release and, if so, installs it into
:: installer\ first. This guarantees the migration code that executes is
:: always the newest published version, so an update completes in ONE
:: run instead of requiring two (upgrade the updater, then migrate).
:: -----------------------------------------------------------------------
set unattended=no
if "%1"=="/u" set unattended=yes
pushd "%~dp0"
set "MPVS_ROOT=%~dp0"

:: -----------------------------------------------------------------------
:: Admin check -- net session is a reliable proxy for elevation status
:: -----------------------------------------------------------------------
net session >nul 2>&1
if %errorlevel% neq 0 goto :elevate
goto :bootstrap

:elevate
echo Requesting administrator privileges...
:: Re-launch this exact batch file elevated, then exit the unelevated copy.
:: The path and the /u flag travel in environment variables so odd characters in
:: the folder name can't break the quoting, and a refused UAC prompt is reported.
set "MPVS_SELF=%~f0"
set "MPVS_ARGS=%1"
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -Command "try { $p = @{ FilePath = $env:MPVS_SELF; Verb = 'RunAs'; WorkingDirectory = (Split-Path -Parent $env:MPVS_SELF); Wait = $true }; if ($env:MPVS_ARGS) { $p.ArgumentList = $env:MPVS_ARGS }; Start-Process @p } catch { Write-Host ('Could not start as administrator: ' + $_.Exception.Message) -ForegroundColor Red; exit 1 }"
if errorlevel 1 (
    echo.
    echo The updater needs administrator permission and did not get it.
    echo Right-click updater.bat, choose "Run as administrator" and accept the prompt.
    echo.
    pause
)
exit /b

:bootstrap

:: -----------------------------------------------------------------------
:: BOOTSTRAP -- verify installer\updater.ps1 is the newest published one.
::  - installed version comes from the registry (1.0.0 when absent)
::  - the local script's own pinned UpdaterVersion counts too (0.0.0 when
::    absent or unparsable, so a clobbered or ancient script is refreshed)
::  - the latest release replaces the local script only when the release is
::    newer than BOTH, so a current updater is never downgraded mid-test
:: -----------------------------------------------------------------------
set "BOOTSTRAP_OK=yes"
powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -Command "$ProgressPreference='SilentlyContinue'; $ErrorActionPreference='Stop'; [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12; $root = $env:MPVS_ROOT; $root = $root.TrimEnd('\\'); $installed = [version]'1.0.0'; try { $installed = [version](Get-ItemPropertyValue 'HKLM:\SOFTWARE\mpv-synth' -Name 'LastUpdateVersion' -ErrorAction Stop) } catch {}; $local = [version]'0.0.0'; try { $m = Select-String -Path ($root + '\installer\updater.ps1') -Pattern 'UpdaterVersion = \[version\]\"+([0-9.]+)\"+' | Select-Object -First 1; $local = [version]$m.Matches[0].Groups[1].Value } catch {}; $resp = Invoke-WebRequest -Uri 'https://github.com/AJCrowley/mpv-synth/releases/latest' -Method Head -UseBasicParsing -UserAgent 'mpv-win-updater'; $latest = [version](($resp.BaseResponse.ResponseUri.AbsoluteUri -split '/')[-1].TrimStart('v')); if ($latest -le $installed -or $latest -le $local) { exit 0 }; Write-Host ('Bootstrap: release ' + $latest + ' is newer than this updater - fetching it...') -ForegroundColor Cyan; $zip = Join-Path $env:TEMP 'mpv-synth-bootstrap.zip'; $tmp = Join-Path $env:TEMP 'mpv-synth-bootstrap'; Invoke-WebRequest -Uri 'https://github.com/AJCrowley/mpv-synth/releases/latest/download/mpv-synth.zip' -OutFile $zip -UserAgent 'mpv-win-updater'; if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }; Expand-Archive -LiteralPath $zip -DestinationPath $tmp -Force; $newps = Get-ChildItem $tmp -Recurse -Filter 'updater.ps1' | Select-Object -First 1; if (-not $newps) { throw 'updater.ps1 not found inside the release archive' }; if ((Get-Item $newps.FullName).Length -lt 50000) { throw 'release updater.ps1 looks too small - refusing the bootstrap' }; Copy-Item $newps.FullName (Join-Path $root 'installer\updater.ps1') -Force; $newbat = Get-ChildItem $tmp -Recurse -Filter 'updater.bat' | Select-Object -First 1; if ($newbat) { Copy-Item $newbat.FullName (Join-Path $root 'updater.bat') -Force }; Remove-Item $zip -Force; Remove-Item $tmp -Recurse -Force; Write-Host 'Bootstrap: updater refreshed from the latest release.' -ForegroundColor Green"
if %errorlevel% neq 0 (
    echo Bootstrap: could not check or fetch the latest updater - continuing with the local copy.
)

:: -----------------------------------------------------------------------
:: Locate updater.ps1 (prefer installer\ subfolder, fall back to root)
:: -----------------------------------------------------------------------
if exist "%~dp0installer\updater.ps1" (
    set updater_script="%~dp0installer\updater.ps1"
) else (
    set updater_script="%~dp0updater.ps1"
)

set "unattended_flag="
if [%unattended%] == [yes] set "unattended_flag= -Unattended"
:: -----------------------------------------------------------------------
:: Run the script -- prefer pwsh (PS 7+), fall back to Windows PowerShell 5
:: -----------------------------------------------------------------------
where pwsh >nul 2>nul
if %errorlevel% equ 0 (
    pwsh -NoProfile -NoLogo -ExecutionPolicy Bypass -File %updater_script%%unattended_flag%
) else (
    powershell -NoProfile -NoLogo -ExecutionPolicy Bypass -File %updater_script%%unattended_flag%
)
set "UPDATER_RC=%errorlevel%"

:: -----------------------------------------------------------------------
:: Clean up root-level copy of updater.ps1 if the canonical one is in
:: installer\ (prevents a stale root copy from being run by mistake)
:: -----------------------------------------------------------------------
set unattended=no
if "%1"=="/u" set unattended=yes
if exist "%~dp0installer\updater.ps1" if exist "%~dp0updater.ps1" (
    del "%~dp0updater.ps1"
)
if [%unattended%] == [yes] exit /b %UPDATER_RC%
if not "%UPDATER_RC%"=="0" (
    echo.
    echo The update did not finish. Read the messages above, or the log at:
    echo %TEMP%\mpv-synth-updater.log
    echo.
    pause
    exit /b %UPDATER_RC%
)
timeout 5