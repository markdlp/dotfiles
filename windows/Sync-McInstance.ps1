[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$ATLauncherRoot = "$env:APPDATA\ATLauncher",
    [string]$PrismRoot = "\\wsl.localhost\nixos\home\mark\.local\share\PrismLauncher",
    [string]$InstanceName = "",
    [string]$WinInstance = "",
    [string]$NixInstance = "",
    [string]$BackupRoot = "$env:LOCALAPPDATA\MinecraftSyncBackups",
    [switch]$DryRun,
    [int]$ToleranceSeconds = 2,
    [int]$KeepBackups = 5
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:IsDryRun = [bool]$DryRun -or [bool]$WhatIfPreference
$script:BackupCreated = $false

function Get-EpochSeconds {
    param([datetime]$UtcTime)
    return [long]([DateTimeOffset]$UtcTime).ToUnixTimeSeconds()
}

function Get-FileMtimeEpoch {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return [long]0
    }
    return Get-EpochSeconds (Get-Item -LiteralPath $Path).LastWriteTimeUtc
}

function Get-PrismGameDir {
    param([string]$InstanceDir)
    $dotMc = Join-Path $InstanceDir ".minecraft"
    if (Test-Path -LiteralPath $dotMc -PathType Container) {
        return $dotMc
    }
    $plainMc = Join-Path $InstanceDir "minecraft"
    if (Test-Path -LiteralPath $plainMc -PathType Container) {
        return $plainMc
    }
    return $null
}

function Get-InstanceMtimeEpoch {
    param([string]$GameDir)
    if (-not (Test-Path -LiteralPath $GameDir -PathType Container)) {
        return [long]0
    }

    $savesDir = Join-Path $GameDir "saves"
    if (Test-Path -LiteralPath $savesDir -PathType Container) {
        $newestLevel = @(Get-ChildItem -LiteralPath $savesDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            $lvl = Join-Path $_.FullName "level.dat"
            if (Test-Path -LiteralPath $lvl -PathType Leaf) {
                Get-Item -LiteralPath $lvl -ErrorAction SilentlyContinue
            }
        } | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1)

        if ($newestLevel.Count -gt 0 -and $newestLevel[0]) {
            return Get-EpochSeconds $newestLevel[0].LastWriteTimeUtc
        }
    }

    $maxTs = [long]0
    foreach ($sub in @("saves", "mods", "config", "resourcepacks", "shaderpacks")) {
        $subPath = Join-Path $GameDir $sub
        if (Test-Path -LiteralPath $subPath -PathType Container) {
            $newest = @(Get-ChildItem -LiteralPath $subPath -File -Recurse -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTimeUtc -Descending |
                Select-Object -First 1)
            if ($newest.Count -gt 0 -and $newest[0]) {
                $ts = Get-EpochSeconds $newest[0].LastWriteTimeUtc
                if ($ts -gt $maxTs) { $maxTs = $ts }
            }
        }
    }

    foreach ($file in @("options.txt", "servers.dat")) {
        $ts = Get-FileMtimeEpoch -Path (Join-Path $GameDir $file)
        if ($ts -gt $maxTs) { $maxTs = $ts }
    }

    if ($maxTs -eq 0) {
        $fallback = @(Get-ChildItem -LiteralPath $GameDir -File -Recurse -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTimeUtc -Descending |
            Select-Object -First 1)
        if ($fallback.Count -gt 0 -and $fallback[0]) {
            $maxTs = Get-EpochSeconds $fallback[0].LastWriteTimeUtc
        }
    }

    return $maxTs
}

function Get-WorldMtimeEpoch {
    param([string]$WorldDir)
    if (-not (Test-Path -LiteralPath $WorldDir -PathType Container)) {
        return [long]0
    }

    $levelDat = Join-Path $WorldDir "level.dat"
    if (Test-Path -LiteralPath $levelDat -PathType Leaf) {
        return Get-FileMtimeEpoch -Path $levelDat
    }

    $newest = @(Get-ChildItem -LiteralPath $WorldDir -File -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne "session.lock" -and $_.Extension -ne ".tmp" } |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1)
    if ($newest.Count -gt 0 -and $newest[0]) {
        return Get-EpochSeconds $newest[0].LastWriteTimeUtc
    }

    return [long]0
}

function Get-TreeMaxMtimeEpoch {
    param([string[]]$Paths)
    $maxTs = [long]0

    foreach ($root in $Paths) {
        if (-not (Test-Path -LiteralPath $root -PathType Container)) {
            continue
        }

        $rootTs = Get-EpochSeconds (Get-Item -LiteralPath $root).LastWriteTimeUtc
        if ($rootTs -gt $maxTs) { $maxTs = $rootTs }

        $items = @(Get-ChildItem -LiteralPath $root -Recurse -ErrorAction SilentlyContinue)
        foreach ($item in $items) {
            if ($item.FullName -match '(\\|/)cache(\\|/|$)') { continue }
            if (-not $item.PSIsContainer -and $item.Extension -eq ".tmp") { continue }
            $ts = Get-EpochSeconds $item.LastWriteTimeUtc
            if ($ts -gt $maxTs) { $maxTs = $ts }
        }
    }

    return $maxTs
}

function Get-ATLauncherInstances {
    param([string]$Root)
    $instancesDir = Join-Path $Root "instances"
    $map = @{}
    if (-not (Test-Path -LiteralPath $instancesDir -PathType Container)) {
        return $map
    }

    foreach ($dir in @(Get-ChildItem -LiteralPath $instancesDir -Directory -ErrorAction SilentlyContinue)) {
        if ($dir.Name.StartsWith(".") -or $dir.Name -eq "_MMC_TEMP") { continue }
        $hasMarker = (Test-Path -LiteralPath (Join-Path $dir.FullName "instance.json")) -or
                     (Test-Path -LiteralPath (Join-Path $dir.FullName "saves")) -or
                     (Test-Path -LiteralPath (Join-Path $dir.FullName "mods")) -or
                     (Test-Path -LiteralPath (Join-Path $dir.FullName "config"))
        if ($hasMarker) {
            $map[$dir.Name] = $dir.FullName
        }
    }
    return $map
}

function Get-PrismInstances {
    param([string]$Root)
    $instancesDir = Join-Path $Root "instances"
    $map = @{}
    if (-not (Test-Path -LiteralPath $instancesDir -PathType Container)) {
        return $map
    }

    foreach ($dir in @(Get-ChildItem -LiteralPath $instancesDir -Directory -ErrorAction SilentlyContinue)) {
        if ($dir.Name.StartsWith(".") -or $dir.Name -eq "_MMC_TEMP") { continue }
        $gdir = Get-PrismGameDir -InstanceDir $dir.FullName
        if ($gdir) {
            $map[$dir.Name] = $gdir
        }
    }
    return $map
}

function Invoke-Robocopy {
    param(
        [string]$Source,
        [string]$Destination,
        [string[]]$ExtraArgs
    )

    $robocopyArgs = @($Source, $Destination) + $ExtraArgs + @("/FFT", "/R:2", "/W:2")
    if ($script:IsDryRun) {
        $robocopyArgs += "/L"
    }

    $output = & robocopy @robocopyArgs 2>&1
    $code = $LASTEXITCODE
    if ($code -ge 8) {
        $output | ForEach-Object { Write-Warning $_ }
        throw "Robocopy failed with exit code $code ($Source -> $Destination)."
    }

    if ($script:IsDryRun -or $VerbosePreference -eq 'Continue') {
        $output | Where-Object { $_ -and $_ -match '\S' } | ForEach-Object { Write-Output "    $_" }
    }
}

function Backup-Target {
    param(
        [string]$Side,
        [string]$RelativePath,
        [string]$SourcePath,
        [string]$RunBackupDir
    )

    if (-not (Test-Path -LiteralPath $SourcePath)) {
        return
    }

    if ($script:IsDryRun) {
        Write-Output "  [dry-run] Would back up ($Side): $RelativePath -> $(Join-Path $RunBackupDir "$Side\$RelativePath")"
        return
    }

    $dest = Join-Path (Join-Path $RunBackupDir $Side) $RelativePath
    $destParent = Split-Path -Path $dest -Parent
    New-Item -ItemType Directory -Path $destParent -Force | Out-Null
    Copy-Item -LiteralPath $SourcePath -Destination $dest -Recurse -Force
    $script:BackupCreated = $true
}

function Prune-Backups {
    param(
        [string]$Root,
        [int]$Keep
    )

    if (-not (Test-Path -LiteralPath $Root -PathType Container)) {
        return
    }

    $dirs = @(Get-ChildItem -LiteralPath $Root -Directory -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTimeUtc -Descending)
    if ($dirs.Count -gt $Keep) {
        foreach ($old in $dirs[$Keep..($dirs.Count - 1)]) {
            Write-Output "Pruning old backup: $($old.FullName)"
            Remove-Item -LiteralPath $old.FullName -Recurse -Force
        }
    }
}

# Resolve instance paths
$winLabel = ""
$nixLabel = ""

if ($WinInstance -and $NixInstance) {
    $winLabel = Split-Path -Path $WinInstance -Leaf
    $nixLabel = Split-Path -Path (Split-Path -Path $NixInstance -Parent) -Leaf
}
else {
    $atInstancesDir = Join-Path $ATLauncherRoot "instances"
    if (-not (Test-Path -LiteralPath $atInstancesDir -PathType Container)) {
        throw "ATLauncher instances directory not found at: $atInstancesDir"
    }

    $prismInstancesDir = Join-Path $PrismRoot "instances"
    if (-not (Test-Path -LiteralPath $prismInstancesDir -PathType Container)) {
        throw "PrismLauncher instances directory not found at: $prismInstancesDir (ensure WSL distro 'nixos' is running or pass -PrismRoot)"
    }

    $winMap = Get-ATLauncherInstances -Root $ATLauncherRoot
    $nixMap = Get-PrismInstances -Root $PrismRoot

    if ($winMap.Count -eq 0) {
        throw "No ATLauncher instances found in $atInstancesDir"
    }
    if ($nixMap.Count -eq 0) {
        throw "No PrismLauncher instances found in $prismInstancesDir"
    }

    if ($InstanceName) {
        if (-not $winMap.ContainsKey($InstanceName)) {
            throw "Instance '$InstanceName' not found in ATLauncher ($atInstancesDir)."
        }
        if (-not $nixMap.ContainsKey($InstanceName)) {
            throw "Instance '$InstanceName' not found in PrismLauncher ($prismInstancesDir)."
        }
        $winLabel = $InstanceName
        $nixLabel = $InstanceName
    }
    else {
        $winBestName = ""
        $winBestTs = [long]-1
        foreach ($name in $winMap.Keys) {
            $ts = Get-InstanceMtimeEpoch -GameDir $winMap[$name]
            if ($ts -gt $winBestTs) {
                $winBestTs = $ts
                $winBestName = $name
            }
        }

        $nixBestName = ""
        $nixBestTs = [long]-1
        foreach ($name in $nixMap.Keys) {
            $ts = Get-InstanceMtimeEpoch -GameDir $nixMap[$name]
            if ($ts -gt $nixBestTs) {
                $nixBestTs = $ts
                $nixBestName = $name
            }
        }

        if ($winBestTs -ge $nixBestTs) {
            $winLabel = $winBestName
            $nixLabel = if ($nixMap.ContainsKey($winBestName)) { $winBestName } else { $nixBestName }
        }
        else {
            $nixLabel = $nixBestName
            $winLabel = if ($winMap.ContainsKey($nixBestName)) { $nixBestName } else { $winBestName }
        }
    }

    $WinInstance = $winMap[$winLabel]
    $NixInstance = $nixMap[$nixLabel]
}

if (-not (Test-Path -LiteralPath $WinInstance -PathType Container)) {
    throw "Windows instance path does not exist: $WinInstance"
}
if (-not (Test-Path -LiteralPath $NixInstance -PathType Container)) {
    throw "NixOS instance path does not exist: $NixInstance"
}

$nixWritable = $true
if (-not $script:IsDryRun) {
    $probe = Join-Path $NixInstance ".sync-write-test-$PID"
    try {
        [IO.File]::WriteAllText($probe, "")
        Remove-Item -LiteralPath $probe -Force
    }
    catch {
        $nixWritable = $false
    }
}

Write-Output "Mapped instances:"
Write-Output "  Windows (ATLauncher): [$winLabel] $WinInstance"
Write-Output "  NixOS   (Prism)     : [$nixLabel] $NixInstance"
if (-not $nixWritable) {
    Write-Warning "NixOS PrismLauncher path is read-only; running in host-only pull mode (PrismLauncher -> ATLauncher only)."
}
if ($script:IsDryRun) {
    Write-Output "Mode: DRY RUN (no files or backups will be modified)"
}

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$safeName = ($winLabel -replace '[^a-zA-Z0-9._-]', '_')
$runBackupDir = Join-Path $BackupRoot "$safeName-$stamp"

# 1. saves\ : per-world newest-wins
Write-Output ""
Write-Output "==> [1/3] Syncing saves\ (per-world newest-wins, ${ToleranceSeconds}s tolerance)..."
$worldNames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
$winSaves = Join-Path $WinInstance "saves"
$nixSaves = Join-Path $NixInstance "saves"

if (Test-Path -LiteralPath $winSaves -PathType Container) {
    foreach ($d in @(Get-ChildItem -LiteralPath $winSaves -Directory -ErrorAction SilentlyContinue)) {
        [void]$worldNames.Add($d.Name)
    }
}
if (Test-Path -LiteralPath $nixSaves -PathType Container) {
    foreach ($d in @(Get-ChildItem -LiteralPath $nixSaves -Directory -ErrorAction SilentlyContinue)) {
        [void]$worldNames.Add($d.Name)
    }
}

if ($worldNames.Count -eq 0) {
    Write-Output "  No worlds found in either saves\ directory."
}
else {
    foreach ($w in ($worldNames | Sort-Object)) {
        $wWin = Join-Path $winSaves $w
        $wNix = Join-Path $nixSaves $w
        $hasWin = Test-Path -LiteralPath $wWin -PathType Container
        $hasNix = Test-Path -LiteralPath $wNix -PathType Container
        $tsWin = Get-WorldMtimeEpoch -WorldDir $wWin
        $tsNix = Get-WorldMtimeEpoch -WorldDir $wNix

        if ($hasWin -and -not $hasNix) {
            if ($nixWritable) {
                Write-Output "  World '$w': copying Windows -> NixOS (new on NixOS)"
                if (-not $script:IsDryRun) { New-Item -ItemType Directory -Path $wNix -Force | Out-Null }
                Invoke-Robocopy -Source $wWin -Destination $wNix -ExtraArgs @("/E", "/XF", "session.lock", "*.tmp")
            }
            else {
                Write-Output "  World '$w': skipping Windows -> NixOS (NixOS path read-only)"
            }
        }
        elseif ($hasNix -and -not $hasWin) {
            Write-Output "  World '$w': copying NixOS -> Windows (new on Windows)"
            if (-not $script:IsDryRun) { New-Item -ItemType Directory -Path $wWin -Force | Out-Null }
            Invoke-Robocopy -Source $wNix -Destination $wWin -ExtraArgs @("/E", "/XF", "session.lock", "*.tmp")
        }
        elseif (($tsWin - $tsNix) -gt $ToleranceSeconds) {
            if ($nixWritable) {
                Write-Output "  World '$w': Windows -> NixOS (win=$tsWin > nix=$tsNix)"
                Backup-Target -Side "nix" -RelativePath "saves\$w" -SourcePath $wNix -RunBackupDir $runBackupDir
                Invoke-Robocopy -Source $wWin -Destination $wNix -ExtraArgs @("/MIR", "/XF", "session.lock", "*.tmp")
            }
            else {
                Write-Output "  World '$w': skipping Windows -> NixOS (NixOS path read-only)"
            }
        }
        elseif (($tsNix - $tsWin) -gt $ToleranceSeconds) {
            Write-Output "  World '$w': NixOS -> Windows (nix=$tsNix > win=$tsWin)"
            Backup-Target -Side "win" -RelativePath "saves\$w" -SourcePath $wWin -RunBackupDir $runBackupDir
            Invoke-Robocopy -Source $wNix -Destination $wWin -ExtraArgs @("/MIR", "/XF", "session.lock", "*.tmp")
        }
        else {
            Write-Output "  World '$w': in sync (win=$tsWin, nix=$tsNix)"
        }
    }
}

# 2. mods\ + config\ : evaluated together as one unit, newest side mirrors with delete
Write-Output ""
Write-Output "==> [2/3] Syncing mods\ + config\ as one unit (newest-wins mirror)..."
$mcWin = Get-TreeMaxMtimeEpoch -Paths @((Join-Path $WinInstance "mods"), (Join-Path $WinInstance "config"))
$mcNix = Get-TreeMaxMtimeEpoch -Paths @((Join-Path $NixInstance "mods"), (Join-Path $NixInstance "config"))

function Sync-ModsAndConfig {
    param(
        [string]$SrcRoot,
        [string]$DstRoot,
        [string]$DstSide
    )

    foreach ($sub in @("mods", "config")) {
        $srcSub = Join-Path $SrcRoot $sub
        $dstSub = Join-Path $DstRoot $sub
        if (Test-Path -LiteralPath $srcSub -PathType Container) {
            Backup-Target -Side $DstSide -RelativePath $sub -SourcePath $dstSub -RunBackupDir $runBackupDir
            if (-not $script:IsDryRun) { New-Item -ItemType Directory -Path $dstSub -Force | Out-Null }
            Invoke-Robocopy -Source $srcSub -Destination $dstSub -ExtraArgs @("/MIR", "/XF", "*.tmp", "/XD", "cache")
        }
        elseif (Test-Path -LiteralPath $dstSub -PathType Container) {
            Backup-Target -Side $DstSide -RelativePath $sub -SourcePath $dstSub -RunBackupDir $runBackupDir
            if ($script:IsDryRun) {
                Write-Output "  [dry-run] Would remove $dstSub (absent on source)"
            }
            else {
                Remove-Item -LiteralPath $dstSub -Recurse -Force
            }
        }
    }
}

if ($mcWin -eq 0 -and $mcNix -eq 0) {
    Write-Output "  Neither side has mods\ or config\."
}
elseif (($mcWin - $mcNix) -gt $ToleranceSeconds) {
    if ($nixWritable) {
        Write-Output "  mods\ + config\: Windows -> NixOS (win=$mcWin > nix=$mcNix)"
        Sync-ModsAndConfig -SrcRoot $WinInstance -DstRoot $NixInstance -DstSide "nix"
    }
    else {
        Write-Output "  mods\ + config\: skipping Windows -> NixOS (NixOS path read-only)"
    }
}
elseif (($mcNix - $mcWin) -gt $ToleranceSeconds) {
    Write-Output "  mods\ + config\: NixOS -> Windows (nix=$mcNix > win=$mcWin)"
    Sync-ModsAndConfig -SrcRoot $NixInstance -DstRoot $WinInstance -DstSide "win"
}
else {
    Write-Output "  mods\ + config\: in sync (win=$mcWin, nix=$mcNix)"
}

# 3. resourcepacks\, shaderpacks\ (additive newest-wins) & options.txt, servers.dat (newest-wins)
Write-Output ""
Write-Output "==> [3/3] Syncing resourcepacks\, shaderpacks\, options.txt, servers.dat..."

function Backup-OverwrittenFiles {
    param(
        [string]$SrcDir,
        [string]$DstDir,
        [string]$DstSide,
        [string]$SubName
    )

    if (-not (Test-Path -LiteralPath $SrcDir -PathType Container) -or -not (Test-Path -LiteralPath $DstDir -PathType Container)) {
        return
    }

    foreach ($srcFile in @(Get-ChildItem -LiteralPath $SrcDir -File -Recurse -ErrorAction SilentlyContinue)) {
        if ($srcFile.Extension -eq ".tmp") { continue }
        $rel = $srcFile.FullName.Substring($SrcDir.Length).TrimStart('\', '/')
        $dstFile = Join-Path $DstDir $rel
        if (Test-Path -LiteralPath $dstFile -PathType Leaf) {
            $srcTs = Get-EpochSeconds $srcFile.LastWriteTimeUtc
            $dstTs = Get-FileMtimeEpoch -Path $dstFile
            if (($srcTs - $dstTs) -gt $ToleranceSeconds) {
                Backup-Target -Side $DstSide -RelativePath (Join-Path $SubName $rel) -SourcePath $dstFile -RunBackupDir $runBackupDir
            }
        }
    }
}

foreach ($sub in @("resourcepacks", "shaderpacks")) {
    $winSub = Join-Path $WinInstance $sub
    $nixSub = Join-Path $NixInstance $sub

    if (Test-Path -LiteralPath $nixSub -PathType Container) {
        Write-Output "  $sub\: merging NixOS -> Windows (newest wins, no deletes)"
        Backup-OverwrittenFiles -SrcDir $nixSub -DstDir $winSub -DstSide "win" -SubName $sub
        if (-not $script:IsDryRun) { New-Item -ItemType Directory -Path $winSub -Force | Out-Null }
        Invoke-Robocopy -Source $nixSub -Destination $winSub -ExtraArgs @("/E", "/XO", "/XF", "*.tmp")
    }

    if ($nixWritable -and (Test-Path -LiteralPath $winSub -PathType Container)) {
        Write-Output "  $sub\: merging Windows -> NixOS (newest wins, no deletes)"
        Backup-OverwrittenFiles -SrcDir $winSub -DstDir $nixSub -DstSide "nix" -SubName $sub
        if (-not $script:IsDryRun) { New-Item -ItemType Directory -Path $nixSub -Force | Out-Null }
        Invoke-Robocopy -Source $winSub -Destination $nixSub -ExtraArgs @("/E", "/XO", "/XF", "*.tmp")
    }
}

foreach ($file in @("options.txt", "servers.dat")) {
    $fWin = Join-Path $WinInstance $file
    $fNix = Join-Path $NixInstance $file
    $tsWin = Get-FileMtimeEpoch -Path $fWin
    $tsNix = Get-FileMtimeEpoch -Path $fNix

    if ($tsWin -gt 0 -and $tsNix -eq 0) {
        if ($nixWritable) {
            Write-Output "  ${file}: copying Windows -> NixOS"
            Invoke-Robocopy -Source $WinInstance -Destination $NixInstance -ExtraArgs @($file)
        }
        else {
            Write-Output "  ${file}: skipping Windows -> NixOS (NixOS path read-only)"
        }
    }
    elseif ($tsNix -gt 0 -and $tsWin -eq 0) {
        Write-Output "  ${file}: copying NixOS -> Windows"
        Invoke-Robocopy -Source $NixInstance -Destination $WinInstance -ExtraArgs @($file)
    }
    elseif (($tsWin - $tsNix) -gt $ToleranceSeconds) {
        if ($nixWritable) {
            Write-Output "  ${file}: Windows -> NixOS (win=$tsWin > nix=$tsNix)"
            Backup-Target -Side "nix" -RelativePath $file -SourcePath $fNix -RunBackupDir $runBackupDir
            Invoke-Robocopy -Source $WinInstance -Destination $NixInstance -ExtraArgs @($file)
        }
        else {
            Write-Output "  ${file}: skipping Windows -> NixOS (NixOS path read-only)"
        }
    }
    elseif (($tsNix - $tsWin) -gt $ToleranceSeconds) {
        Write-Output "  ${file}: NixOS -> Windows (nix=$tsNix > win=$tsWin)"
        Backup-Target -Side "win" -RelativePath $file -SourcePath $fWin -RunBackupDir $runBackupDir
        Invoke-Robocopy -Source $NixInstance -Destination $WinInstance -ExtraArgs @($file)
    }
    elseif ($tsWin -gt 0 -or $tsNix -gt 0) {
        Write-Output "  ${file}: in sync (win=$tsWin, nix=$tsNix)"
    }
}

if (-not $script:IsDryRun) {
    Prune-Backups -Root $BackupRoot -Keep $KeepBackups
    Write-Output ""
    if ($script:BackupCreated) {
        Write-Output "Done. Backup saved at $runBackupDir (keeping last $KeepBackups backups)."
    }
    else {
        Write-Output "Done. No existing files were overwritten, so no backup was needed."
    }
}
else {
    Write-Output ""
    Write-Output "Dry run complete. No files were modified."
}
