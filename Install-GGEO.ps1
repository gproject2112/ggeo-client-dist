# GGeo Client - one-click installer monitor (Windows).
# Step machine from docs/INSTALLER-DESIGN.md: Detect -> Act -> Verify per
# step, idempotent, resumable. All downloads come from official vendor URLs
# and are Authenticode-verified. Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File Install-GGEO.ps1
#   ... -DryRun        (print what would happen; change nothing)
#   ... -NoLaunch      (skip opening GGeo.bat at the end; CI use)
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$NoLaunch
)

# PowerShell 5.1 defaults to TLS 1.0 on older images - every vendor here
# requires TLS 1.2+, and downloads would abort otherwise.
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$ErrorActionPreference = "Stop"
$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$LogFile = Join-Path $ScriptDir "ggeo-install.log"
try {
    Start-Transcript -Path $LogFile -Append | Out-Null
} catch {
    # Read-only/synced folders must not kill the installer before it starts.
    Write-Warning "Log file unavailable at $LogFile ($($_.Exception.Message)); continuing without it."
}

trap {
    Write-Host ""
    Write-Host "  FATAL: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "  Location: $($_.InvocationInfo.PositionMessage)" -ForegroundColor DarkGray
    try { Stop-Transcript | Out-Null } catch { }
    if (-not $env:CI) { Read-Host "Press Enter to exit" }
    exit 1
}

$Global:Failures = @()

function Write-Banner {
    Write-Host ""
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host "  GGeo Client - Installer"
    Write-Host "  All prerequisites are installed automatically from official sources."
    Write-Host "  Log: $LogFile"
    Write-Host "============================================================" -ForegroundColor Cyan
}

function Write-Step([int]$No, [string]$Name, [string]$State, [string]$Note = "") {
    $mark = switch ($State) {
        "skip" { "[OK]" }
        "run"  { "[..]" }
        "fail" { "[X]" }
        default { "[ ]" }
    }
    $color = switch ($State) {
        "skip" { "Green" }
        "run"  { "Yellow" }
        "fail" { "Red" }
        default { "Gray" }
    }
    Write-Host ("  [{0}/5] {1,-38} {2} {3}" -f $No, $Name, $mark, $Note) -ForegroundColor $color
}

function Write-StepFailure([int]$No, [string]$Name, [string]$Why) {
    Write-Step $No $Name "fail" $Why
    $Global:Failures += "[$No] $Name -- $Why"
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Update-PathEnv {
    $machine = [Environment]::GetEnvironmentVariable("PATH", "Machine")
    $user = [Environment]::GetEnvironmentVariable("PATH", "User")
    $env:PATH = "$machine;$user"
}

function Test-Authenticode([string]$Path) {
    $sig = Get-AuthenticodeSignature -FilePath $Path
    if ($sig.Status -ne "Valid") {
        throw "Signature check failed for $(Split-Path $Path -Leaf) (status: $($sig.Status)). The download may be truncated or intercepted."
    }
}

function Invoke-Download([string]$Url, [string]$OutFile) {
    Write-Host "      downloading: $Url" -ForegroundColor DarkGray
    Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing
    Test-Authenticode $OutFile
}

function Resolve-PythonInstaller {
    # First-party: list python.org/ftp/python/, take 3.13.N dirs descending,
    # probe for an installer binary. Walks past source-only patches.
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "amd64" }
    $index = (Invoke-WebRequest "https://www.python.org/ftp/python/" -UseBasicParsing).Content
    $dirs = [regex]::Matches($index, 'href="(3\.13\.(\d+))/"') |
        ForEach-Object { [pscustomobject]@{ V = $_.Groups[1].Value; N = [int]$_.Groups[2].Value } } |
        Sort-Object -Property N -Descending | Select-Object -First 12
    foreach ($d in $dirs) {
        $file = "python-$($d.V)-$arch.exe"
        $url = "https://www.python.org/ftp/python/$($d.V)/$file"
        try {
            $r = Invoke-WebRequest -Uri $url -Method Head -UseBasicParsing -ErrorAction Stop
            if ($r.StatusCode -eq 200) { return @{ Url = $url; File = $file; Version = $d.V } }
        } catch { }
    }
    $v = "3.13.17"   # pin fallback (verified present 2026-12-28)
    return @{ Url = "https://www.python.org/ftp/python/$v/python-$v-$arch.exe"; File = "python-$v-$arch.exe"; Version = $v }
}

function Resolve-GitInstaller {
    $archSuffix = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "64-bit" }
    try {
        $rel = Invoke-RestMethod "https://api.github.com/repos/git-for-windows/git/releases/latest" -UseBasicParsing
        $asset = $rel.assets | Where-Object { $_.name -like "Git-*-$archSuffix.exe" } | Select-Object -First 1
        if ($asset) { return @{ Url = $asset.browser_download_url; File = $asset.name } }
    } catch { }
    $v = "2.56.1.2"
    $file = "Git-$v-$archSuffix.exe"
    return @{ Url = "https://github.com/git-for-windows/git/releases/download/v$v.windows.2/$file"; File = $file }
}

function Resolve-iTunesUrl {
    # apple.com/itunes/download/win64 always redirects to the current official exe.
    $req = [System.Net.HttpWebRequest]::Create("https://www.apple.com/itunes/download/win64")
    $req.AllowAutoRedirect = $false
    $req.Method = "GET"
    $resp = $req.GetResponse()
    try {
        $loc = $resp.Headers["Location"]
        if (-not $loc -or $loc -notmatch "^https://secure-appldnld\.apple\.com/.+/iTunes64Setup\.exe$") {
            throw "Apple redirect changed shape: $loc"
        }
        return $loc
    } finally { $resp.Close() }
}

function Get-Python313Exe {
    # Any supported 3.13 interpreter, wherever it lives (py launcher first -
    # it sees registered installs like hostedtoolcache on CI images too).
    $pyLauncher = "C:\Windows\py.exe"
    if (Test-Path $pyLauncher) {
        try {
            $exe = (& $pyLauncher -3.13 -c "import sys; print(sys.executable)" 2>$null)
            if ($exe -and (Test-Path $exe.Trim())) { return $exe.Trim() }
        } catch { }
    }
    $candidates = @(
        "C:\Program Files\Python313\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python313\python.exe"
    )
    $candidates += Get-ChildItem "C:\hostedtoolcache\windows\Python\3.13.*\x64\python.exe" -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1 -ExpandProperty FullName
    foreach ($p in $candidates) { if ($p -and (Test-Path $p)) { return $p } }
    return $null
}

function Wait-PythonInstall([System.Diagnostics.Process]$Proc, [int]$TimeoutSec = 240) {
    # The python.org bootstrapper may return before the payload finishes;
    # poll for the interpreter with an exit-code log, never assume timing.
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    do {
        if ($Proc.HasExited -and $Proc.ExitCode -notin @(0, 3010)) {
            throw "Python installer exited with code $($Proc.ExitCode)."
        }
        $exe = Get-Python313Exe
        if ($exe) { return $exe }
        Start-Sleep -Seconds 3
    } while ((Get-Date) -lt $deadline)
    return $null
}

function Get-GitExe {
    $p = "C:\Program Files\Git\cmd\git.exe"
    if (Test-Path $p) { return $p }
    $cmd = Get-Command git.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Test-Amds {
    if ([Environment]::OSVersion.Platform -eq "Win32NT") {
        $svc = Get-Service -Name "Apple Mobile Device Service" -ErrorAction SilentlyContinue
        if ($svc) { return $true }
    }
    return (Test-Path "C:\Program Files\Common Files\Apple\Mobile Device Support\AppleMobileDeviceService.exe")
}

function Expand-ITunesPackage([string]$Exe, [string]$DestDir) {
    # Returns the AppleMobileDeviceSupport64.msi path, or $null.
    $sevenZip = "C:\Program Files\7-Zip\7z.exe"
    if (Test-Path $sevenZip) {
        & $sevenZip x -y "-o$DestDir" $Exe "AppleMobileDeviceSupport64.msi" | Out-Null
    } else {
        # Wrapper self-extract (supported by iTunes64Setup wrappers).
        & $Exe "/extract:$DestDir" | Out-Null
    }
    $msi = Join-Path $DestDir "AppleMobileDeviceSupport64.msi"
    if (Test-Path $msi) { return $msi }
    return $null
}

# ---------------------------------------------------------------------------

Write-Banner
if ($DryRun) { Write-Host "  DRY-RUN MODE: no changes will be made." -ForegroundColor Magenta }

# -- Step 0: pre-checks -------------------------------------------------------
Write-Step 0 "Pre-checks (admin, OS, architecture)" "run"
$build = [Environment]::OSVersion.Version.Build
if (-not $DryRun) {
    if (-not (Test-Admin)) {
        Write-Host "  This installer requires Administrator. Run Install-GGEO.bat"
        Write-Host "  (it elevates itself), or start PowerShell as Administrator." -ForegroundColor Red
        Stop-Transcript | Out-Null
        exit 1
    }
    if ($build -lt 22000) {
        Write-Host "  Windows 11 (build 22000 or newer) is required. Detected build $build." -ForegroundColor Red
        Stop-Transcript | Out-Null
        exit 1
    }
    if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") {
        Write-Host "  Windows ARM64 is not supported: Apple drivers are only" -ForegroundColor Red
        Write-Host "  available via the Microsoft Store ('Apple Devices') on ARM64." -ForegroundColor Red
        Stop-Transcript | Out-Null
        exit 1
    }
    if ($env:PROCESSOR_ARCHITECTURE -ne "AMD64") {
        Write-Host "  A 64-bit (x64) Windows installation is required." -ForegroundColor Red
        Stop-Transcript | Out-Null
        exit 1
    }
}
Write-Step 0 "Pre-checks (admin, OS, architecture)" "skip" "Windows 11 x64"

# -- Step 1: Visual C++ Redistributable ---------------------------------------
$stepNo = 1; $stepName = "Microsoft Visual C++ Redistributable"
$winDir = [Environment]::GetFolderPath("Windows")
if (-not $winDir) { $winDir = "C:\Windows" }
$vcr = "$winDir\System32\vcruntime140.dll"
if (Test-Path $vcr) {
    Write-Step $stepNo $stepName "skip" "present"
} else {
    Write-Step $stepNo $stepName "run" "downloading from aka.ms ..."
    if ($DryRun) {
        Write-Host "  (dry-run) would download https://aka.ms/vs/17/release/vc_redist.x64.exe and run /install /quiet /norestart"
    } else {
        try {
            $url = "https://aka.ms/vs/17/release/vc_redist.x64.exe"
            $out = Join-Path $env:TEMP "vc_redist.x64.exe"
            Invoke-Download $url $out
            $p = Start-Process -FilePath $out -ArgumentList "/install", "/quiet", "/norestart" -Wait -PassThru
            if ($p.ExitCode -notin @(0, 3010)) { throw "vc_redist exited with code $($p.ExitCode)" }
            Update-PathEnv
            if (Test-Path $vcr) {
                Write-Step $stepNo $stepName "skip" "installed"
            } else {
                throw "vcruntime140.dll still missing after install"
            }
        } catch {
            Write-StepFailure $stepNo $stepName "$($_.Exception.Message) - run this installer again"
        }
    }
}

# -- Step 2: Python 3.13 ------------------------------------------------------
$stepNo = 2; $stepName = "Python 3.13"
$py = Get-Python313Exe
if ($py) {
    Write-Step $stepNo $stepName "skip" (& $py --version)
} else {
    Write-Step $stepNo $stepName "run" "resolving official source python.org ..."
    $info = Resolve-PythonInstaller
    Write-Host "      selected: $($info.Version) ($($info.File))"
    if ($DryRun) {
        Write-Host "  (dry-run) would download $($info.Url) and run /quiet InstallAllUsers=1 PrependPath=1 Include_launcher=1 Include_test=0"
    } else {
        try {
            $out = Join-Path $env:TEMP $info.File
            Invoke-Download $info.Url $out
            $instLog = Join-Path $env:TEMP "python-install.log"
            if (Test-Path $instLog) { Remove-Item $instLog -Force }
            $proc = Start-Process -FilePath $out -ArgumentList "/quiet", "InstallAllUsers=1", "PrependPath=1", "Include_launcher=1", "Include_test=0", "/log", "`"$instLog`"" -PassThru
            $py = Wait-PythonInstall $proc
            if (-not $py) {
                if (Test-Path $instLog) {
                    Write-Host "      python installer log (tail):" -ForegroundColor DarkYellow
                    Get-Content $instLog -Tail 12 | ForEach-Object { Write-Host "        $_" -ForegroundColor DarkGray }
                }
                try { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } catch { }
                throw "python.exe not found 240s after install started (see installer log above)"
            }
            $v = & $py -E --version 2>&1
            if ($v -notmatch "^Python 3\.13\.") { throw "unexpected interpreter version: $v" }
            & $py -E -c "import ssl, ctypes" 2>&1 | Out-Null
            if ($LASTEXITCODE -ne 0) { throw "ssl/ctypes sanity check failed (C runtime issue?)" }
            if ($env:PYTHONHOME -or $env:PYTHONPATH) {
                Write-Host "      note: PYTHONHOME/PYTHONPATH is set and points elsewhere;" -ForegroundColor DarkYellow
                Write-Host "            GGeo ignores them for its own runtime." -ForegroundColor DarkYellow
            }
            Write-Step $stepNo $stepName "skip" $v
        } catch {
            Write-StepFailure $stepNo $stepName "$($_.Exception.Message) - run this installer again"
        }
    }
}

# -- Step 3: Git for Windows ---------------------------------------------------
$stepNo = 3; $stepName = "Git for Windows"
$git = Get-GitExe
if ($git) {
    Write-Step $stepNo $stepName "skip" (& $git --version)
} else {
    Write-Step $stepNo $stepName "run" "resolving official git-for-windows release ..."
    $info = Resolve-GitInstaller
    Write-Host "      selected: $($info.File)"
    if ($DryRun) {
        Write-Host "  (dry-run) would download $($info.Url) and run /VERYSILENT /NORESTART"
    } else {
        try {
            $out = Join-Path $env:TEMP $info.File
            Invoke-Download $info.Url $out
            $p = Start-Process -FilePath $out -ArgumentList "/VERYSILENT", "/NORESTART", "/NOCANCEL", "/SP-" -Wait -PassThru
            if ($p.ExitCode -ne 0) { throw "Git installer exited with code $($p.ExitCode)" }
            Update-PathEnv
            $git = Get-GitExe
            if (-not $git) { throw "git.exe not found after install" }
            Write-Step $stepNo $stepName "skip" (& $git --version)
        } catch {
            Write-StepFailure $stepNo $stepName "$($_.Exception.Message) - run this installer again"
        }
    }
}

# -- Step 4: Apple driver (AMDS) ----------------------------------------------
$stepNo = 4; $stepName = "Apple driver (Apple Mobile Device Service)"
if (Test-Amds) {
    Write-Step $stepNo $stepName "skip" "service present"
} else {
    Write-Step $stepNo $stepName "run" "downloading the official Apple installer ..."
    if ($DryRun) {
        Write-Host "  (dry-run) would resolve apple.com/itunes/download/win64, extract, then msiexec AppleMobileDeviceSupport64.msi"
    } else {
        try {
            $url = Resolve-iTunesUrl
            $out = Join-Path $env:TEMP "iTunes64Setup.exe"
            Invoke-Download $url $out
            $extractDir = Join-Path $env:TEMP "ggeo-itunes-extract"
            if (Test-Path $extractDir) { Remove-Item $extractDir -Recurse -Force }
            New-Item -ItemType Directory -Path $extractDir | Out-Null
            $msi = Expand-ITunesPackage $out $extractDir
            $installed = $false
            if ($msi) {
                Write-Host "      installing AppleMobileDeviceSupport64.msi ..."
                $p = Start-Process -FilePath "msiexec.exe" -ArgumentList "/i", "`"$msi`"", "/qn", "/norestart" -Wait -PassThru
                if ($p.ExitCode -eq 0 -or $p.ExitCode -eq 3010) {
                    if ($p.ExitCode -eq 3010) {
                        Write-Host "      (driver requests a restart; continuing - restart recommended later)" -ForegroundColor DarkYellow
                    }
                    $installed = Test-Amds
                } else {
                    Write-Host "      msiexec exited with code $($p.ExitCode)" -ForegroundColor DarkYellow
                }
            }
            if (-not $installed) {
                Write-Host "      MSI path did not complete; opening Apple's official wizard (follow Next -> Install)..." -ForegroundColor Yellow
                Start-Process -FilePath $out -Wait
                $installed = Test-Amds
            }
            if ($installed) {
                Write-Step $stepNo $stepName "skip" "service present"
                Write-Host "      IMPORTANT: unplug and replug the iPhone USB cable" -ForegroundColor Yellow
                Write-Host "      (the driver binds when the device reconnects)." -ForegroundColor Yellow
            } else {
                Write-StepFailure $stepNo $stepName "service did not appear - run again, or install 'Apple Devices' from the Microsoft Store"
            }
        } catch {
            Write-StepFailure $stepNo $stepName "$($_.Exception.Message) - run this installer again"
        }
    }
}

# -- Step 5: GGeo Client -------------------------------------------------------
$stepNo = 5; $stepName = "GGeo Client (clone + open menu)"
$homeDir = $env:USERPROFILE
if (-not $homeDir) { $homeDir = $env:HOME }
$dest = Join-Path $homeDir "ggeo-client"
if (Test-Path (Join-Path $dest ".git")) {
    Write-Step $stepNo $stepName "run" "present; pulling ..."
    if ($DryRun) {
        Write-Host "  (dry-run) would run git -C $dest pull --ff-only"
    } else {
        $remoteUrl = & $git -C $dest remote get-url origin 2>$null
        if ($remoteUrl -notmatch "ggeo-client-dist") {
            Write-StepFailure $stepNo $stepName "$dest already contains a different repo ($remoteUrl); expected ggeo-client-dist there"
        } else {
            & $git -C $dest pull --ff-only
            if ($LASTEXITCODE -ne 0) { Write-StepFailure $stepNo $stepName "git pull failed - check the connection" }
        }
    }
} else {
    Write-Step $stepNo $stepName "run" "cloning to $dest ..."
    if ($DryRun) {
        Write-Host "  (dry-run) would run git clone https://github.com/gproject2112/ggeo-client-dist $dest"
    } else {
        & $git clone "https://github.com/gproject2112/ggeo-client-dist" $dest
        if ($LASTEXITCODE -ne 0) { Write-StepFailure $stepNo $stepName "git clone failed - check the connection" }
    }
}
if (-not $DryRun -and -not $Global:Failures.Count -and (Test-Path (Join-Path $dest "GGeo.bat"))) {
    Write-Step $stepNo $stepName "skip" "ready"
}

# -- Summary ------------------------------------------------------------------
Write-Host ""
if ($Global:Failures.Count -and -not $DryRun) {
    Write-Host "  Some steps FAILED:" -ForegroundColor Red
    $Global:Failures | ForEach-Object { Write-Host "   - $_" -ForegroundColor Red }
    Write-Host "  Fix the cause, then RUN THIS INSTALLER AGAIN -" -ForegroundColor Red
    Write-Host "  completed steps are skipped automatically." -ForegroundColor Red
    Stop-Transcript | Out-Null
    if (-not $env:CI) { Read-Host "Press Enter to exit" }
    exit 1
}

Write-Host "  All prerequisites are ready." -ForegroundColor Green
if (-not $DryRun -and -not $NoLaunch) {
    Write-Host "  Opening GGeo Client for first-time setup..." -ForegroundColor Green
    Start-Process (Join-Path $dest "GGeo.bat")
} elseif ($DryRun) {
    Write-Host "  (dry-run) without -DryRun, the steps above run for real."
}
Stop-Transcript | Out-Null
if (-not $NoLaunch -and -not $env:CI) { Read-Host "Press Enter to exit" }
exit 0
