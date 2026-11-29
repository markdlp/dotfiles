[CmdletBinding()]
param(
    [string]$WinInstance = "$env:APPDATA\ATLauncher\instances\MyInstance",
    [string]$NixInstance = "Z:\.local\share\PrismLauncher\instances\MyInstance\.minecraft",
    [string]$BackupRoot  = "$env:LOCALAPPDATA\MinecraftSyncBackups"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-LatestMtimeEpoch {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Container)) {
        return [long]0
    }

    $levelDat = Get-ChildItem -LiteralPath $Path -Filter 'level.dat' -File -Recurse -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTimeUtc -Descending |
        Select-Object -First 1

    $newest = if ($levelDat) {
        $levelDat
    } else {
        Get-ChildItem -LiteralPath $Path -File -Recurse -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTimeUtc -Descending |
            Select-Object -First 1
    }

    if (-not $newest) {
        return [long]0
    }

    return [long]([DateTimeOffset]$newest.LastWriteTimeUtc).ToUnixTimeSeconds()
}

$winTs = Get-LatestMtimeEpoch -Path $WinInstance
$nixTs = Get-LatestMtimeEpoch -Path $NixInstance

if ($winTs -gt $nixTs) {
    $src = $WinInstance
    $dst = $NixInstance
    $direction = "Windows (ATLauncher) -> NixOS (Prism)"
}
elseif ($nixTs -gt $winTs) {
    $src = $NixInstance
    $dst = $WinInstance
    $direction = "NixOS (Prism) -> Windows (ATLauncher)"
}
else {
    Write-Output "Instances appear in sync (mtime: $winTs). Nothing to do."
    exit 0
}

New-Item -ItemType Directory -Path $dst, $BackupRoot -Force | Out-Null
$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$backupPath = Join-Path $BackupRoot "instance-backup-$stamp"

Write-Output "Creating backup at $backupPath..."
Copy-Item -LiteralPath $dst -Destination $backupPath -Recurse -Force

Write-Output "Syncing ($direction)..."
# Robocopy exit codes 0..7 indicate success; >=8 indicates failure
robocopy $src $dst /MIR /FFT /R:2 /W:2 `
    /XF session.lock *.tmp instance.json mmc-pack.json options.txt `
    /XD logs crash-reports cache webcache | Out-Null

if ($LASTEXITCODE -ge 8) {
    throw "Robocopy failed with exit code $LASTEXITCODE."
}

Write-Output "Done. Backup saved at $backupPath"