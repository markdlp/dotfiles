# Marimo detached launcher (`mrm`) for Windows + Microsoft Edge PWA
# Dot-sourced from Microsoft.PowerShell_profile.ps1 (managed by chezmoi).

# --- Configuration (edit defaults below or override via $env:MRM_* env vars) ---
$script:MrmConfig = @{
    Host       = if ($env:MRM_HOST)        { $env:MRM_HOST }        else { '127.0.0.1' } # <-- Set your custom local IP here
    Port       = if ($env:MRM_PORT)        { [int]$env:MRM_PORT }   else { 2718 }        # <-- Set your custom port here
    PwaName    = if ($env:MRM_PWA_NAME)    { $env:MRM_PWA_NAME }    else { 'Marimo' }    # Edge PWA shortcut name (Start Menu / Desktop, without .lnk)
    PwaAppId   = if ($env:MRM_PWA_APP_ID)  { $env:MRM_PWA_APP_ID }  else { '' }          # Optional: explicit Edge --app-id (overrides shortcut lookup)
    PwaProfile = if ($env:MRM_PWA_PROFILE) { $env:MRM_PWA_PROFILE } else { 'Default' }   # Optional: Edge profile dir when PwaAppId is set
    StateDir   = Join-Path $env:LOCALAPPDATA 'marimo-mrm'
    TimeoutSec = 60
}

function script:Get-MrmStatePaths {
    param([switch]$EnsureDir)
    $dir = $script:MrmConfig.StateDir
    if ($EnsureDir -and -not (Test-Path $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    return @{
        Dir          = $dir
        StateFile    = Join-Path $dir 'session.json'
        LogFile      = Join-Path $dir 'session.log'
        RunnerScript = Join-Path $dir 'run-marimo.ps1'
        LaunchConfig = Join-Path $dir 'launch-args.json'
    }
}

function script:Get-MrmSessionState {
    $paths = Get-MrmStatePaths
    if (-not (Test-Path $paths.StateFile)) {
        return $null
    }
    try {
        return (Get-Content -Path $paths.StateFile -Raw -ErrorAction Stop | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function script:Save-MrmSessionState {
    param([hashtable]$State)
    $paths = Get-MrmStatePaths -EnsureDir
    $State | ConvertTo-Json -Depth 4 | Set-Content -Path $paths.StateFile -Encoding UTF8
}

function script:Clear-MrmSessionState {
    $paths = Get-MrmStatePaths
    if (Test-Path $paths.StateFile) {
        Remove-Item -Path $paths.StateFile -Force -ErrorAction SilentlyContinue
    }
}

function script:Read-MrmLogShared {
    param([string]$Path)
    if (-not (Test-Path $Path)) {
        return ''
    }
    $stream = $null
    $reader = $null
    try {
        $stream = [System.IO.File]::Open(
            $Path,
            [System.IO.FileMode]::Open,
            [System.IO.FileAccess]::Read,
            [System.IO.FileShare]::ReadWrite
        )
        $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
        return $reader.ReadToEnd()
    } catch {
        return ''
    } finally {
        if ($null -ne $reader) { $reader.Dispose() }
        if ($null -ne $stream) { $stream.Dispose() }
    }
}

function script:Get-MrmTokenFromLog {
    param([string]$LogPath)
    $raw = Read-MrmLogShared -Path $LogPath
    if (-not $raw) {
        return $null
    }
    $clean = $raw -replace '\x1b\[[0-9;?]*[ -/]*[@-~]', ''
    $m = [regex]::Match($clean, '(https?://[^\s]+?\?access_token=([^\s"''\)\]]+))')
    if ($m.Success) {
        return [pscustomobject]@{
            Url   = $m.Groups[1].Value
            Token = $m.Groups[2].Value
        }
    }
    return $null
}

function script:Get-MrmListeningProcess {
    param(
        [string]$HostAddr = $script:MrmConfig.Host,
        [int]$Port = $script:MrmConfig.Port
    )
    $conns = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
    if (-not $conns) {
        return $null
    }

    $matchAddresses = @($HostAddr, '0.0.0.0', '::')
    if ($HostAddr -eq 'localhost') {
        $matchAddresses += @('127.0.0.1', '::1')
    }

    $match = $conns | Where-Object { $matchAddresses -contains $_.LocalAddress } | Select-Object -First 1
    if (-not $match) {
        $match = $conns | Select-Object -First 1
    }

    $proc = Get-Process -Id $match.OwningProcess -ErrorAction SilentlyContinue
    return [pscustomobject]@{
        Pid          = [int]$match.OwningProcess
        ProcessName  = if ($proc) { $proc.ProcessName } else { 'unknown' }
        LocalAddress = $match.LocalAddress
        LocalPort    = $match.LocalPort
    }
}

function script:Find-MrmEdgeExecutable {
    param([switch]$PreferProxy)
    $names = if ($PreferProxy) { @('msedge_proxy.exe', 'msedge.exe') } else { @('msedge.exe', 'msedge_proxy.exe') }
    $roots = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application')
    )
    foreach ($name in $names) {
        foreach ($root in $roots) {
            if ($root) {
                $candidate = Join-Path $root $name
                if (Test-Path $candidate) {
                    return $candidate
                }
            }
        }
    }
    $cmd = Get-Command 'msedge.exe' -ErrorAction SilentlyContinue
    if ($cmd) {
        return $cmd.Source
    }
    return $null
}

function script:Resolve-MrmEdgePwa {
    param(
        [string]$HostAddr = $script:MrmConfig.Host,
        [int]$Port = $script:MrmConfig.Port
    )

    # 1. Explicit --app-id override
    if ($script:MrmConfig.PwaAppId) {
        $edgeExe = Find-MrmEdgeExecutable -PreferProxy
        if ($edgeExe) {
            $profile = $script:MrmConfig.PwaProfile
            $appId = $script:MrmConfig.PwaAppId
            return [pscustomobject]@{
                Mode      = 'AppId'
                FilePath  = $edgeExe
                Arguments = "--profile-directory=`"$profile`" --app-id=$appId"
                Label     = "Edge PWA (app-id=$appId, profile=$profile)"
            }
        }
    }

    # 2. Auto-discover installed Edge PWA shortcut (.lnk) by shortcut name
    $pwaName = $script:MrmConfig.PwaName
    if ($pwaName) {
        $startMenuRoots = @(
            (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'),
            (Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs')
        ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue) } | Select-Object -Unique

        $desktopRoots = @(
            [Environment]::GetFolderPath('Desktop'),
            (Join-Path $env:USERPROFILE 'Desktop'),
            (Join-Path $env:USERPROFILE 'OneDrive\Desktop')
        ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -ErrorAction SilentlyContinue) } | Select-Object -Unique

        $candidates = @()
        foreach ($root in $startMenuRoots) {
            $found = Get-ChildItem -LiteralPath $root -Filter '*.lnk' -Depth 2 -File -ErrorAction SilentlyContinue |
                Where-Object { $_.BaseName -ieq $pwaName -or $_.BaseName -ilike "*$pwaName*" }
            if ($found) {
                $candidates += $found
            }
        }
        foreach ($root in $desktopRoots) {
            $found = Get-ChildItem -LiteralPath $root -Filter '*.lnk' -File -ErrorAction SilentlyContinue |
                Where-Object { $_.BaseName -ieq $pwaName -or $_.BaseName -ilike "*$pwaName*" }
            if ($found) {
                $candidates += $found
            }
        }

        # Prefer exact name matches first
        $ordered = $candidates | Sort-Object -Property @{ Expression = { $_.BaseName -ine $pwaName } }, FullName
        if ($ordered) {
            $shell = New-Object -ComObject WScript.Shell
            foreach ($lnk in $ordered) {
                try {
                    $sc = $shell.CreateShortcut($lnk.FullName)
                    if ($sc.TargetPath -ilike '*msedge*') {
                        return [pscustomobject]@{
                            Mode      = 'Shortcut'
                            FilePath  = $sc.TargetPath
                            Arguments = $sc.Arguments
                            Label     = "Edge PWA shortcut '$($lnk.BaseName)' ($($lnk.FullName))"
                        }
                    }
                } catch {
                    continue
                }
            }
        }
    }

    # 3. Fallback: standalone Edge app-mode window pointing directly to the URL
    $fallbackEdge = Find-MrmEdgeExecutable
    $url = "http://${HostAddr}:${Port}"
    if ($fallbackEdge) {
        return [pscustomobject]@{
            Mode      = 'FallbackApp'
            FilePath  = $fallbackEdge
            Arguments = "--app=`"$url`""
            Label     = "Edge app window ($url) [no '$pwaName' PWA shortcut found]"
        }
    }

    return $null
}

function script:Quote-MrmArg {
    param([string]$Value)
    if ($null -eq $Value -or $Value -eq '') {
        return '""'
    }
    if ($Value -notmatch '[\s"]') {
        return $Value
    }
    $escaped = $Value -replace '(\\*)"', '$1$1\"'
    $escaped = $escaped -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function script:Open-MrmPwa {
    param(
        [string]$HostAddr = $script:MrmConfig.Host,
        [int]$Port = $script:MrmConfig.Port
    )
    $target = Resolve-MrmEdgePwa -HostAddr $HostAddr -Port $Port
    if (-not $target) {
        Write-Warning "Could not locate Microsoft Edge. Open http://${HostAddr}:${Port} manually."
        return
    }
    Write-Host "Opening $($target.Label)..." -ForegroundColor Cyan
    if ($target.Arguments) {
        Start-Process -FilePath $target.FilePath -ArgumentList $target.Arguments | Out-Null
    } else {
        Start-Process -FilePath $target.FilePath | Out-Null
    }
}

function script:Stop-MrmServer {
    param(
        [string]$HostAddr = $script:MrmConfig.Host,
        [int]$Port = $script:MrmConfig.Port
    )

    $listener = Get-MrmListeningProcess -HostAddr $HostAddr -Port $Port
    $state = Get-MrmSessionState

    if (-not $listener -and (-not $state -or -not (Get-Process -Id $state.TabPid -ErrorAction SilentlyContinue))) {
        Clear-MrmSessionState
        Write-Host "No Marimo server is currently running on ${HostAddr}:${Port}." -ForegroundColor Yellow
        return $true
    }

    if ($listener) {
        $isTracked = ($null -ne $state)
        $isKnownName = $listener.ProcessName -imatch '^(python|uv|uvx|marimo)'
        if (-not $isTracked -and -not $isKnownName) {
            Write-Warning "Refusing to stop PID $($listener.Pid) ($($listener.ProcessName)) on port ${Port} because it does not appear to be Marimo."
            return $false
        }
        Write-Host "Stopping Marimo server (PID $($listener.Pid), $($listener.ProcessName))..." -ForegroundColor Yellow
        & taskkill.exe /PID $listener.Pid /T /F 2>&1 | Out-Null
    }

    if ($state -and $state.TabPid) {
        $tabProc = Get-Process -Id $state.TabPid -ErrorAction SilentlyContinue
        if ($tabProc) {
            & taskkill.exe /PID $state.TabPid /T /F 2>&1 | Out-Null
        }
    }

    $deadline = (Get-Date).AddSeconds(5)
    while ((Get-Date) -lt $deadline) {
        if (-not (Get-MrmListeningProcess -HostAddr $HostAddr -Port $Port)) {
            break
        }
        Start-Sleep -Milliseconds 150
    }

    Clear-MrmSessionState
    if (Get-MrmListeningProcess -HostAddr $HostAddr -Port $Port) {
        Write-Warning "Port ${Port} is still in use after stop attempt."
        return $false
    }

    Write-Host "Marimo server stopped." -ForegroundColor Green
    return $true
}

function script:Write-MrmRunnerScript {
    param([string]$RunnerPath)
    $content = @'
param(
    [Parameter(Mandatory = $true)]
    [string]$LaunchConfig
)

$ErrorActionPreference = 'Continue'
$cfg = Get-Content -Path $LaunchConfig -Raw -Encoding UTF8 | ConvertFrom-Json

# Record this tab's PID into session state
if (Test-Path $cfg.StateFile) {
    try {
        $state = Get-Content -Path $cfg.StateFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $state.TabPid = $PID
        $state | ConvertTo-Json -Depth 4 | Set-Content -Path $cfg.StateFile -Encoding UTF8
    } catch { }
}

$env:PYTHONUNBUFFERED = '1'
Set-Location -LiteralPath $cfg.WorkDir

Write-Host "=== Marimo Sandbox Server ===" -ForegroundColor Cyan
Write-Host "Directory : $($cfg.WorkDir)"
Write-Host "Bind      : http://$($cfg.Host):$($cfg.Port)"
Write-Host "Stop      : Ctrl+C here, or run 'mrm stop' from another shell"
Write-Host ""

$marimoArgs = @(
    'marimo', 'edit', '--sandbox', '--headless',
    '--host', $cfg.Host,
    '--port', [string]$cfg.Port
)
if ($cfg.ExtraArgs) {
    $marimoArgs += @($cfg.ExtraArgs)
}

& uvx @marimoArgs 2>&1 | Tee-Object -FilePath $cfg.LogFile
$exitCode = $LASTEXITCODE

if ($exitCode -ne 0) {
    Write-Host ""
    Write-Host "Marimo exited with code $exitCode. Press Enter to close this tab..." -ForegroundColor Red
    Read-Host | Out-Null
}
'@
    Set-Content -Path $RunnerPath -Value $content -Encoding UTF8
}

function mrm {
    param(
        [switch]$Force,
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$Arguments
    )

    $hostAddr = $script:MrmConfig.Host
    $port = $script:MrmConfig.Port
    $paths = Get-MrmStatePaths

    # Handle subcommands when first positional arg matches
    $first = if ($Arguments -and $Arguments.Count -gt 0) { $Arguments[0] } else { '' }
    switch -Regex ($first) {
        '^(help|-h|--help|-\?)$' {
            Write-Host "mrm — Detached Marimo launcher (uvx marimo edit --sandbox + Edge PWA)" -ForegroundColor Cyan
            Write-Host ""
            Write-Host "Usage:"
            Write-Host "  mrm [file.py] [marimo args...]   Start detached in `$PWD, copy token, open Edge PWA"
            Write-Host "  mrm -Force [file.py] [...]       Stop existing server on port $port, then start in `$PWD"
            Write-Host "  mrm status                       Show running server status, PID, and directory"
            Write-Host "  mrm open                         Re-open Edge PWA and re-copy current token to clipboard"
            Write-Host "  mrm logs                         Print current session log"
            Write-Host "  mrm stop                         Stop the running Marimo server"
            Write-Host ""
            Write-Host "Config (edit marimo.ps1 or set `$env:MRM_*):"
            Write-Host "  Host       : $hostAddr  (`$env:MRM_HOST)"
            Write-Host "  Port       : $port      (`$env:MRM_PORT)"
            Write-Host "  PWA Name   : $($script:MrmConfig.PwaName)  (`$env:MRM_PWA_NAME)"
            if ($script:MrmConfig.PwaAppId) {
                Write-Host "  PWA App ID : $($script:MrmConfig.PwaAppId)  (`$env:MRM_PWA_APP_ID / `$env:MRM_PWA_PROFILE)"
            }
            return
        }
        '^status$' {
            $listener = Get-MrmListeningProcess -HostAddr $hostAddr -Port $port
            $state = Get-MrmSessionState
            if (-not $listener) {
                Write-Host "Status : Stopped (nothing listening on ${hostAddr}:${port})" -ForegroundColor Yellow
                return
            }
            $dirLabel = if ($state -and $state.WorkDir) { $state.WorkDir } else { '(started outside mrm)' }
            Write-Host "Status    : Running" -ForegroundColor Green
            Write-Host "URL       : http://${hostAddr}:${port}"
            Write-Host "Directory : $dirLabel"
            Write-Host "Listener  : PID $($listener.Pid) ($($listener.ProcessName))"
            if ($state -and $state.TabPid) {
                Write-Host "Tab PID   : $($state.TabPid)"
            }
            if ($state -and $state.StartedAt) {
                Write-Host "Started   : $($state.StartedAt)"
            }
            $tokenInfo = Get-MrmTokenFromLog -LogPath $paths.LogFile
            if ($tokenInfo) {
                Write-Host "Token     : $($tokenInfo.Token)" -ForegroundColor DarkGray
            }
            return
        }
        '^stop$' {
            Stop-MrmServer -HostAddr $hostAddr -Port $port | Out-Null
            return
        }
        '^open$' {
            $listener = Get-MrmListeningProcess -HostAddr $hostAddr -Port $port
            if (-not $listener) {
                Write-Warning "No Marimo server is listening on ${hostAddr}:${port}. Run 'mrm' to start one."
                return
            }
            $tokenInfo = Get-MrmTokenFromLog -LogPath $paths.LogFile
            if ($tokenInfo) {
                try {
                    Set-Clipboard -Value $tokenInfo.Token
                    Write-Host "Access token copied to clipboard: $($tokenInfo.Token)" -ForegroundColor Green
                } catch {
                    Write-Host "Access token: $($tokenInfo.Token)" -ForegroundColor Green
                }
            }
            Open-MrmPwa -HostAddr $hostAddr -Port $port
            return
        }
        '^logs$' {
            $logText = Read-MrmLogShared -Path $paths.LogFile
            if (-not $logText) {
                Write-Host "No session log found at $($paths.LogFile)." -ForegroundColor Yellow
            } else {
                Write-Host $logText
            }
            return
        }
    }

    # Verify uvx is installed
    if (-not (Get-Command 'uvx' -ErrorAction SilentlyContinue)) {
        Write-Error "uvx was not found on PATH. Install uv via 'winget install astral-sh.uv'."
        return
    }

    $workDir = (Get-Location).ProviderPath
    $extraArgs = if ($Arguments) { @($Arguments) } else { @() }

    # Check for existing listener on the configured port
    $existing = Get-MrmListeningProcess -HostAddr $hostAddr -Port $port
    if ($existing) {
        $prevState = Get-MrmSessionState
        $prevDir = if ($prevState -and $prevState.WorkDir) { $prevState.WorkDir } else { 'unknown directory' }
        if (-not $Force) {
            Write-Warning "Port ${port} is already in use by PID $($existing.Pid) ($($existing.ProcessName))."
            Write-Host "  Serving : $prevDir" -ForegroundColor Yellow
            Write-Host "  Actions : 'mrm open' to focus PWA | 'mrm stop' to shut it down | 'mrm -Force' to restart here" -ForegroundColor DarkGray
            return
        }
        if (-not (Stop-MrmServer -HostAddr $hostAddr -Port $port)) {
            return
        }
    }

    # Prepare clean log, state, and runner script
    $paths = Get-MrmStatePaths -EnsureDir
    if (Test-Path $paths.LogFile) {
        Remove-Item -Path $paths.LogFile -Force -ErrorAction SilentlyContinue
    }
    New-Item -ItemType File -Path $paths.LogFile -Force | Out-Null

    Save-MrmSessionState -State @{
        TabPid    = 0
        WorkDir   = $workDir
        Host      = $hostAddr
        Port      = $port
        StartedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        Args      = $extraArgs
        LogFile   = $paths.LogFile
    }

    Write-MrmRunnerScript -RunnerPath $paths.RunnerScript
    @{
        Host      = $hostAddr
        Port      = $port
        WorkDir   = $workDir
        LogFile   = $paths.LogFile
        StateFile = $paths.StateFile
        ExtraArgs = $extraArgs
    } | ConvertTo-Json -Depth 4 | Set-Content -Path $paths.LaunchConfig -Encoding UTF8

    # Pick PowerShell executable for the detached server tab
    $pwshCmd = Get-Command 'pwsh.exe' -ErrorAction SilentlyContinue
    $shellExe = if ($pwshCmd) { $pwshCmd.Source } else { (Get-Command 'powershell.exe').Source }

    # Spawn a new tab in the current Windows Terminal window (fallback: minimized console)
    $wtCmd = Get-Command 'wt.exe' -ErrorAction SilentlyContinue
    if ($wtCmd) {
        $wtArgString = (@(
            '-w', '0',
            'new-tab',
            '--title', 'marimo',
            '--suppressApplicationTitle',
            '-d', $workDir,
            '--',
            $shellExe, '-NoLogo', '-ExecutionPolicy', 'Bypass', '-File', $paths.RunnerScript, '-LaunchConfig', $paths.LaunchConfig
        ) | ForEach-Object { Quote-MrmArg $_ }) -join ' '
        Start-Process -FilePath $wtCmd.Source -ArgumentList $wtArgString | Out-Null
    } else {
        $fallbackArgString = (@(
            '-NoLogo', '-ExecutionPolicy', 'Bypass', '-File', $paths.RunnerScript, '-LaunchConfig', $paths.LaunchConfig
        ) | ForEach-Object { Quote-MrmArg $_ }) -join ' '
        Start-Process -FilePath $shellExe -WorkingDirectory $workDir -WindowStyle Minimized -ArgumentList $fallbackArgString | Out-Null
    }

    Write-Host "Starting Marimo sandbox in '$workDir' (http://${hostAddr}:${port})..." -ForegroundColor Cyan

    $expectsToken = -not ($extraArgs -contains '--no-token')
    $deadline = (Get-Date).AddSeconds($script:MrmConfig.TimeoutSec)
    $portUpAt = $null
    $tokenInfo = $null

    while ((Get-Date) -lt $deadline) {
        $listener = Get-MrmListeningProcess -HostAddr $hostAddr -Port $port
        if ($listener -and -not $portUpAt) {
            $portUpAt = Get-Date
        }
        $tokenInfo = Get-MrmTokenFromLog -LogPath $paths.LogFile

        if ($listener -and ($tokenInfo -or (-not $expectsToken))) {
            break
        }
        # If port is up for 3s without printing a token (e.g., custom token config), continue anyway
        if ($portUpAt -and ((Get-Date) - $portUpAt).TotalSeconds -ge 3) {
            break
        }
        Start-Sleep -Milliseconds 250
    }

    if (-not (Get-MrmListeningProcess -HostAddr $hostAddr -Port $port)) {
        Write-Warning "Timed out waiting for Marimo to listen on ${hostAddr}:${port}. Check the 'marimo' terminal tab or run 'mrm logs'."
        return
    }

    Write-Host "Marimo is ready!" -ForegroundColor Green
    Write-Host "  Directory : $workDir"
    if ($tokenInfo) {
        $copied = $false
        try {
            Set-Clipboard -Value $tokenInfo.Token
            $copied = $true
        } catch { }
        Write-Host "  URL       : $($tokenInfo.Url)"
        if ($copied) {
            Write-Host "  Token     : $($tokenInfo.Token)  (copied to clipboard)" -ForegroundColor Green
        } else {
            Write-Host "  Token     : $($tokenInfo.Token)" -ForegroundColor Green
        }
    } else {
        Write-Host "  URL       : http://${hostAddr}:${port}"
    }

    Open-MrmPwa -HostAddr $hostAddr -Port $port
}
