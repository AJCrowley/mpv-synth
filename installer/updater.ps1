# Installs mpv and the software mpv-synth depends on, or updates whatever is out of date.
# Run through INSTALL.BAT (first install) or updater.bat (later updates).
#
# It never touches mpv-synth's own scripts and settings: those come with the download this file is
# part of, and are updated by the mpv-synth app (https://mpvsynth.app).
#
# Exit code: 0 = everything is in place, 1 = something failed (named at the end and in the log).

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'   # the progress bar makes downloads far slower
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# The window may close before it can be read, so keep a log of the last run.
try { Start-Transcript -Path (Join-Path $env:TEMP 'mpv-synth-updater.log') -Force | Out-Null } catch { }

$Root      = Split-Path -Parent $PSScriptRoot      # this file lives in <root>\installer
$ConfigDir = Join-Path $Root 'portable_config'
$VSDir     = Join-Path $ConfigDir 'VapourSynth'    # portable Python, VapourSynth, subliminal
$Python    = Join-Path $VSDir 'python.exe'
$Mpv       = Join-Path $Root 'mpv.exe'
$Work      = Join-Path $env:TEMP 'mpv-synth-install'
$UserAgent = 'mpv-win-updater'

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

function Write-Info([string]$Text) { Write-Host $Text -ForegroundColor Green }
function Write-Note([string]$Text) { Write-Host $Text -ForegroundColor Yellow }

# Servers occasionally answer 503 under load; two retries turn most of those into a success.
function Invoke-Download {
    param([string]$Uri, [string]$OutFile)

    for ($attempt = 1; ; $attempt++) {
        try {
            $request = @{ Uri = $Uri; UseBasicParsing = $true; UserAgent = $UserAgent }
            if ($OutFile) { Invoke-WebRequest @request -OutFile $OutFile; return }

            $content = (Invoke-WebRequest @request).Content
            # Bytes or text, depending on the server's content type and the PowerShell version.
            if ($content -is [byte[]]) { $content = [Text.Encoding]::UTF8.GetString($content) }
            return ([string]$content).Trim()
        }
        catch {
            if ($attempt -ge 3) { throw "$Uri : $($_.Exception.Message)" }
            Write-Note "Request failed: $($_.Exception.Message) - retrying in 5s..."
            Start-Sleep -Seconds 5
        }
    }
}

# Runs a program and throws if it reports failure.
function Invoke-Program {
    param([string]$What, [string]$Exe, [string[]]$Arguments)

    & $Exe @Arguments | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$What failed (exit code $LASTEXITCODE)" }
}

# The newest release of a repository: its tag, and its files as name -> download link. Reads the
# ordinary web pages, because the GitHub API allows only 60 requests an hour per IP address.
function Get-LatestRelease([string]$Repo) {
    $head  = Invoke-WebRequest -Uri "https://github.com/$Repo/releases/latest" -Method Head -UseBasicParsing -UserAgent $UserAgent
    $final = $head.BaseResponse.ResponseUri                                            # Windows PowerShell
    if (-not $final) { $final = $head.BaseResponse.RequestMessage.RequestUri }         # PowerShell 7
    if ($final.AbsoluteUri -notmatch '/releases/tag/([^/?#]+)$') { throw "No release of $Repo was found." }
    $tag = $Matches[1]

    $files = [ordered]@{}
    $page  = Invoke-Download "https://github.com/$Repo/releases/expanded_assets/$tag"
    foreach ($m in [regex]::Matches($page, 'href="(/[^"]+/releases/download/[^"/]+/([^"]+))"')) {
        $files[[Uri]::UnescapeDataString($m.Groups[2].Value)] = 'https://github.com' + $m.Groups[1].Value
    }
    return [pscustomobject]@{ Tag = [Uri]::UnescapeDataString($tag); Files = $files }
}

# An installed 7-Zip, or else its small standalone version (which reads .7z files only).
function Get-7Zip {
    $cmd = Get-Command 7z.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    $installed = Join-Path $env:ProgramFiles '7-Zip\7z.exe'
    if (Test-Path -LiteralPath $installed) { return $installed }

    $standalone = Join-Path $Work '7zr.exe'
    if (-not (Test-Path -LiteralPath $standalone)) { Invoke-Download 'https://www.7-zip.org/a/7zr.exe' $standalone }
    return $standalone
}

# ---------------------------------------------------------------------------
# Preparation
# ---------------------------------------------------------------------------

# Program Files is read-only for normal users, but the player runs as one and has to save its
# settings and watch history. Done before the (large) Python runtime is added, so it stays quick.
function Grant-ConfigAccess {
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $has  = (Get-Acl -LiteralPath $ConfigDir).Access | Where-Object {
        $_.IdentityReference.Value -eq $user -and $_.AccessControlType -eq 'Allow' -and $_.FileSystemRights.HasFlag([Security.AccessControl.FileSystemRights]::Modify)
    }
    if ($has) { return }
    Invoke-Program 'Giving you write access to portable_config' 'icacls.exe' @($ConfigDir, '/grant', "${user}:(OI)(CI)F", '/T', '/Q')
}

# A running player keeps its files locked. Only the copy being updated is closed.
function Stop-Mpv {
    $running = @(Get-Process -Name mpv -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $Mpv })
    if ($running.Count -eq 0) { return }
    Write-Note 'Closing mpv...'
    $running | Stop-Process -Force
    $running | Wait-Process -Timeout 10 -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------------------
# mpv and its helper programs
# ---------------------------------------------------------------------------

# The x86_64-v3 build is faster but only starts on processors with AVX2. settings.xml records the
# choice; an x86_64 in there is always respected.
function Get-MpvArch {
    $file = Join-Path $Root 'settings.xml'
    $doc  = [xml]'<settings><arch/></settings>'
    if (Test-Path -LiteralPath $file) {
        $saved = [xml](Get-Content -LiteralPath $file -Raw)
        if ($saved.SelectSingleNode('/settings/arch')) { $doc = $saved }
    }
    $node = $doc.SelectSingleNode('/settings/arch')
    if ($node.InnerText -eq 'x86_64') { return 'x86_64' }

    $kernel = Add-Type -PassThru -Namespace MpvSynth -Name Cpu -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool IsProcessorFeaturePresent(uint feature);'
    $arch   = if ($kernel::IsProcessorFeaturePresent(40)) { 'x86_64-v3' } else { 'x86_64' }   # 40 = AVX2
    if ($node.InnerText -ne $arch) {
        $node.InnerText = $arch
        $doc.Save($file)
    }
    return $arch
}

function Install-Mpv {
    $arch    = Get-MpvArch
    $release = Get-LatestRelease 'shinchiro/mpv-winbuild-cmake'
    $name    = $release.Files.Keys | Where-Object { $_ -match "^mpv-$arch-\d{8}-git-([0-9a-f]+)\.7z$" } | Select-Object -First 1
    if (-not $name) { throw "The latest release has no $arch build." }
    $remote = [regex]::Match($name, '-git-([0-9a-f]+)').Groups[1].Value

    if (Test-Path -LiteralPath $Mpv) {
        # The same commit can be written with more or fewer digits.
        $local = [regex]::Match((& $Mpv --version | Out-String), '-g([0-9a-f]{7,})').Groups[1].Value
        if ($local -and ($remote.StartsWith($local) -or $local.StartsWith($remote))) {
            Write-Info "mpv is up to date ($name)."
            return
        }
    }

    Write-Info "Downloading $name..."
    $archive = Join-Path $Work $name
    Invoke-Download $release.Files[$name] $archive
    Invoke-Program 'Extracting mpv' (Get-7Zip) @('x', '-y', '-bso0', "-o$Root", $archive, '-xr!*.bat', '-xr!*.ps1', '-xr!doc', '-xr!installer')
}

function Install-FFmpeg {
    $ffmpeg  = Join-Path $Root 'ffmpeg.exe'
    $ffprobe = Join-Path $Root 'ffprobe.exe'
    $url     = 'https://www.gyan.dev/ffmpeg/builds/ffmpeg-git-essentials.7z'
    $latest  = Invoke-Download "$url.ver"
    $commit  = [regex]::Match($latest, 'git-([0-9a-z]+)').Groups[1].Value

    if ($commit -and (Test-Path -LiteralPath $ffmpeg) -and (Test-Path -LiteralPath $ffprobe) -and
        ((& $ffmpeg -version | Select-Object -First 1) -like "*$commit*")) {
        Write-Info "ffmpeg is up to date ($latest)."
        return
    }

    Write-Info "Downloading ffmpeg $latest..."
    $archive = Join-Path $Work 'ffmpeg.7z'
    Invoke-Download $url $archive
    Invoke-Program 'Extracting ffmpeg' (Get-7Zip) @('e', '-y', '-bso0', "-o$Root", $archive, 'ffmpeg.exe', 'ffprobe.exe', '-r')
    foreach ($exe in @($ffmpeg, $ffprobe)) {
        if (-not (Test-Path -LiteralPath $exe)) { throw "$(Split-Path $exe -Leaf) was not in the downloaded archive." }
    }
}

# The nightly builds: video sites change too often for the stable ones to keep up.
function Install-YtDlp {
    $exe = Join-Path $Root 'yt-dlp.exe'
    if (Test-Path -LiteralPath $exe) {
        Invoke-Program 'Updating yt-dlp' $exe @('--update-to', 'nightly')
        return
    }
    Write-Info 'Downloading yt-dlp...'
    Invoke-Download 'https://github.com/yt-dlp/yt-dlp-nightly-builds/releases/latest/download/yt-dlp.exe' $exe
}

# yt-dlp needs it for YouTube.
function Install-Deno {
    $exe    = Join-Path $Root 'deno.exe'
    $latest = Invoke-Download 'https://dl.deno.land/release-latest.txt'
    if ((Test-Path -LiteralPath $exe) -and ((& $exe --version | Select-Object -First 1) -match "^deno $([regex]::Escape($latest.TrimStart('v')))\b")) {
        Write-Info "Deno is up to date ($latest)."
        return
    }
    Write-Info "Downloading Deno $latest..."
    $archive = Join-Path $Work 'deno.zip'
    Invoke-Download "https://dl.deno.land/release/$latest/deno-x86_64-pc-windows-msvc.zip" $archive
    Expand-Archive -LiteralPath $archive -DestinationPath $Root -Force
}

# ---------------------------------------------------------------------------
# VapourSynth, in its own portable Python
# ---------------------------------------------------------------------------

# VapourSynth is built on the Visual C++ runtime: 14.50 or newer, which a clean Windows lacks.
function Test-VCRuntime {
    $dll = Join-Path $env:SystemRoot 'System32\msvcp140.dll'
    if (-not (Test-Path -LiteralPath $dll)) { return $false }
    $v = (Get-Item -LiteralPath $dll).VersionInfo
    return [version]"$($v.FileMajorPart).$($v.FileMinorPart)" -ge [version]'14.50'
}

function Install-VCRuntime {
    if (Test-VCRuntime) {
        Write-Info 'The Visual C++ runtime is up to date.'
        return
    }
    Write-Info 'Installing the Microsoft Visual C++ runtime...'
    $setup = Join-Path $Work 'vc_redist.x64.exe'
    Invoke-Download 'https://aka.ms/vc14/vc_redist.x64.exe' $setup
    $p = Start-Process -FilePath $setup -ArgumentList '/install', '/quiet', '/norestart' -Wait -PassThru
    if ($p.ExitCode -eq 3010) { Write-Note 'Restart Windows to finish installing the Visual C++ runtime.' }
    elseif (-not (Test-VCRuntime)) { throw "The setup ended with code $($p.ExitCode)." }
}

# Newest 3.14.x: the packages are built for a specific 3.x, so that part is fixed.
function Get-PythonVersion {
    $index = Invoke-Download 'https://www.python.org/ftp/python/'
    $patches = [regex]::Matches($index, 'href="3\.14\.(\d+)/"') | ForEach-Object { [int]$_.Groups[1].Value } | Sort-Object -Descending
    foreach ($patch in $patches) {
        try {
            # The folder can exist before its files do.
            $null = Invoke-WebRequest -Uri "https://www.python.org/ftp/python/3.14.$patch/python-3.14.$patch-embed-amd64.zip" -Method Head -UseBasicParsing -UserAgent $UserAgent
            return "3.14.$patch"
        }
        catch { }
    }
    throw 'No portable Python 3.14 was found on python.org.'
}

function Test-VapourSynth {
    return (Test-Path -LiteralPath $Python) -and (Test-Path -LiteralPath (Join-Path $VSDir 'Lib\site-packages\vapoursynth\vsscript.dll'))
}

# VapourSynth's own recipe for a portable install: the embeddable Python, pip, then the wheel. It is
# built in a temporary folder first, so a failed download leaves an existing install as it was.
function Install-VapourSynth {
    $tagFile = Join-Path $VSDir 'vapoursynth_runtime.txt'
    $tag     = (Get-LatestRelease 'vapoursynth/vapoursynth').Tag
    if ($tag -notmatch '^R\d+$') { throw "Unexpected VapourSynth version '$tag'." }

    if ((Test-VapourSynth) -and (Test-Path -LiteralPath $tagFile) -and ((Get-Content -LiteralPath $tagFile -Raw).Trim() -eq $tag)) {
        Write-Info "VapourSynth is up to date ($tag)."
        return
    }

    $pyVersion = Get-PythonVersion
    Write-Info "Downloading Python $pyVersion and VapourSynth $tag..."
    $pyZip = Join-Path $Work 'python.zip'
    $vsZip = Join-Path $Work 'vapoursynth.zip'
    $pip   = Join-Path $Work 'get-pip.py'
    $pyNew = Join-Path $Work 'python'
    $vsNew = Join-Path $Work 'vapoursynth'
    Invoke-Download "https://www.python.org/ftp/python/$pyVersion/python-$pyVersion-embed-amd64.zip" $pyZip
    Invoke-Download "https://github.com/vapoursynth/vapoursynth/releases/download/$tag/VapourSynth64-Portable-$tag.zip" $vsZip
    Invoke-Download 'https://bootstrap.pypa.io/get-pip.py' $pip
    Expand-Archive -LiteralPath $pyZip -DestinationPath $pyNew -Force
    Expand-Archive -LiteralPath $vsZip -DestinationPath $vsNew -Force

    # The embeddable Python looks for packages only where its ._pth file says.
    Add-Content -LiteralPath (Join-Path $pyNew 'python314._pth') -Encoding ASCII -Value "`r`nLib\site-packages"
    $wheel = Get-ChildItem -LiteralPath $vsNew -Recurse -Filter 'vapoursynth-*.whl' | Select-Object -First 1
    if (-not $wheel) { throw 'The VapourSynth download has an unexpected layout (no wheel).' }

    $newPython = Join-Path $pyNew 'python.exe'
    Invoke-Program 'Installing pip' $newPython @($pip, '--no-cache-dir', '--no-warn-script-location')
    Invoke-Program 'Installing VapourSynth' $newPython @('-m', 'pip', 'install', '--no-cache-dir', '--no-warn-script-location', $wheel.FullName, 'open-svpflow')

    # Everything is ready: replace the old runtime, keeping the script, its state and the SVPflow DLLs.
    $null = New-Item -ItemType Directory -Path $VSDir -Force
    Get-ChildItem -LiteralPath $VSDir -Force |
        Where-Object { $_.Name -notlike 'vapoursynth*.vpy' -and $_.Name -notlike 'vapoursynth_*' -and $_.Name -notlike 'svpflow*' } |
        Remove-Item -Recurse -Force
    Get-ChildItem -LiteralPath $pyNew -File | Copy-Item -Destination $VSDir -Force
    Copy-Item -LiteralPath (Join-Path $pyNew 'Lib') -Destination $VSDir -Recurse -Force
    Get-ChildItem -LiteralPath $vsNew -File | Copy-Item -Destination $VSDir -Force
    Set-Content -LiteralPath $tagFile -Value $tag -Encoding ASCII
}

# Adds folders to the machine's PATH through the registry, which keeps %VARIABLES% in it intact.
function Add-ToMachinePath([string[]]$Folders) {
    $key = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Control\Session Manager\Environment', $true)
    try {
        $current = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        $present = $current -split ';' | ForEach-Object { $_.Trim().TrimEnd('\') }
        $missing = @($Folders | Where-Object { $present -notcontains $_ })
        if ($missing.Count -eq 0) { return }
        $key.SetValue('Path', ((@($current.TrimEnd(';')) + $missing) -join ';'), $key.GetValueKind('Path'))
    }
    finally { $key.Close() }
}

# How mpv finds VapourSynth. Both scopes get the same value, so an old one can't win over it.
# Setting the variables also tells running programs that the environment changed, PATH included.
function Register-VapourSynth {
    if (-not (Test-VapourSynth)) { throw 'VapourSynth is not installed.' }
    $package = Join-Path $VSDir 'Lib\site-packages\vapoursynth'
    $script  = Join-Path $package 'vsscript.dll'
    Add-ToMachinePath @($VSDir, $package)
    foreach ($scope in 'Machine', 'User') {
        foreach ($name in 'VSSCRIPT_PATH', 'VSSCRIPT_DLL') {
            if ([Environment]::GetEnvironmentVariable($name, $scope) -ne $script) {
                [Environment]::SetEnvironmentVariable($name, $script, $scope)
            }
        }
    }
}

# The frame interpolation plugin.
function Install-SVPflow {
    $repo    = 'Z1xus/open-svpflow'
    $names   = 'svpflow1_vs.dll', 'svpflow2_vs.dll'
    $tagFile = Join-Path $VSDir 'svpflow_version.txt'
    $tag     = (Get-LatestRelease $repo).Tag
    $missing = @($names | Where-Object { -not (Test-Path -LiteralPath (Join-Path $VSDir $_)) })

    if ($missing.Count -eq 0 -and (Test-Path -LiteralPath $tagFile) -and ((Get-Content -LiteralPath $tagFile -Raw).Trim() -eq $tag)) {
        Write-Info "SVPflow is up to date ($tag)."
        return
    }

    Write-Info "Downloading SVPflow $tag..."
    $archive = Join-Path $Work 'svpflow.zip'
    $folder  = Join-Path $Work 'svpflow'
    Invoke-Download "https://github.com/$repo/releases/download/$([Uri]::EscapeDataString($tag))/x86_64-pc-windows-msvc.zip" $archive
    Expand-Archive -LiteralPath $archive -DestinationPath $folder -Force
    $null = New-Item -ItemType Directory -Path $VSDir -Force
    foreach ($name in $names) {
        $dll = Get-ChildItem -LiteralPath $folder -Recurse -Filter $name | Select-Object -First 1
        if (-not $dll) { throw "$name was not in the downloaded archive." }
        Copy-Item -LiteralPath $dll.FullName -Destination $VSDir -Force
    }
    Set-Content -LiteralPath $tagFile -Value $tag -Encoding ASCII
}

# Subtitle downloads. Goes into the portable Python, so it needs no Python of the user's own.
function Install-Subliminal {
    if (-not (Test-Path -LiteralPath $Python)) { throw 'It needs the portable Python that comes with VapourSynth, which is not installed.' }
    # One of its dependencies comes as source only, and building that in pip's usual isolated
    # environment doesn't work in an embeddable Python. No cache: files an elevated pip leaves
    # there can't be read by later runs without administrator rights.
    $install = @('-m', 'pip', 'install', '--no-cache-dir', '--no-warn-script-location', '--upgrade')
    Invoke-Program 'Installing the Python build tools' $Python ($install + @('setuptools', 'wheel'))
    Invoke-Program 'Installing subliminal' $Python ($install + @('--no-build-isolation', 'subliminal'))

    # The player runs this file. pip doesn't put a missing one back when the package is up to date.
    $launcher = Join-Path $VSDir 'Scripts\subliminal.exe'
    if (-not (Test-Path -LiteralPath $launcher)) {
        Invoke-Program 'Repairing subliminal' $Python ($install + @('--force-reinstall', '--no-deps', 'subliminal'))
        if (-not (Test-Path -LiteralPath $launcher)) { throw 'subliminal.exe was not created.' }
    }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

# In this order: SVPflow and subliminal go into the folder that VapourSynth sets up.
$steps = @(
    @{ Name = 'Write access to portable_config'; Run = { Grant-ConfigAccess } }
    @{ Name = 'mpv';                             Run = { Install-Mpv } }
    @{ Name = 'ffmpeg';                          Run = { Install-FFmpeg } }
    @{ Name = 'yt-dlp';                          Run = { Install-YtDlp } }
    @{ Name = 'Deno';                            Run = { Install-Deno } }
    @{ Name = 'Visual C++ runtime';              Run = { Install-VCRuntime } }
    @{ Name = 'VapourSynth';                     Run = { Install-VapourSynth } }
    @{ Name = 'VapourSynth registration';        Run = { Register-VapourSynth } }
    @{ Name = 'SVPflow';                         Run = { Install-SVPflow } }
    @{ Name = 'subliminal';                      Run = { Install-Subliminal } }
)

$failed = @()
try {
    if (-not [Environment]::Is64BitOperatingSystem) { throw 'mpv-synth needs a 64-bit version of Windows.' }
    if (-not (Test-Path -LiteralPath $ConfigDir)) { throw "The portable_config folder is missing from $Root. Extract the whole download first." }
    if (Test-Path -LiteralPath $Work) { Remove-Item -LiteralPath $Work -Recurse -Force }
    $null = New-Item -ItemType Directory -Path $Work
    Stop-Mpv

    foreach ($step in $steps) {
        Write-Host ''
        Write-Host "== $($step.Name)" -ForegroundColor Cyan
        # One failure (a site that is down, say) doesn't stop the others.
        try { & $step.Run }
        catch {
            Write-Host "$($step.Name) failed: $($_.Exception.Message)" -ForegroundColor Red
            $failed += $step.Name
        }
    }
}
catch {
    Write-Host "Could not continue: $($_.Exception.Message)" -ForegroundColor Red
    $failed += 'setup'
}
finally {
    Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
if ($failed.Count -gt 0) {
    Write-Host "Not installed or updated: $($failed -join ', ')" -ForegroundColor Red
}
else {
    Write-Info 'mpv and its support software are installed and up to date.'
}
try { Stop-Transcript | Out-Null } catch { }
exit ([int]($failed.Count -gt 0))
