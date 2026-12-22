#Requires -Version 7.3
# Bare-metal NixOS (`body`) disk mount helper for PowerShell 7.3+ (`pwsh`) & NixOS-WSL.
# Dot-sourced from Microsoft.PowerShell_profile.ps1 (managed by chezmoi), and also
# directly executable via `pwsh -File body-mount.ps1 -Action <action>` for UAC elevation
# and the optional Windows Logon Scheduled Task.
#
# All WSL guest commands execute in Zsh (`zsh -fc` / `zsh -lc`) with positional arguments.

[CmdletBinding()]
param(
    [ValidateSet('status', 'mount', 'unmount', 'open', 'shell', 'path', 'autostart', 'logs', 'help')]
    [string]$Action = 'status',

    [string]$SubAction = '',

    [switch]$ReadWrite,

    [string]$PhysicalDrive = '',

    [switch]$Quiet,

    [switch]$NoElevate,

    [string]$LogFile = ''
)

# Capture script path immediately at script scope so elevated re-invocations and
# Scheduled Task registration always resolve the exact file even when dot-sourced.
$script:BodyScriptPath = $PSCommandPath ?? $MyInvocation.MyCommand.Path

$script:BodyConfig = @{
    Distro         = $env:BODY_WSL_DISTRO     ? $env:BODY_WSL_DISTRO     : 'nixos'
    Uuid           = $env:BODY_ROOT_UUID      ? $env:BODY_ROOT_UUID      : '8a9f121f-7caa-4d18-a0fb-3e06fb3f4a18'
    MountPoint     = $env:BODY_MOUNT_POINT    ? $env:BODY_MOUNT_POINT    : '/mnt/wsl/body'
    PhysicalDrive  = $env:BODY_PHYSICAL_DRIVE ? $env:BODY_PHYSICAL_DRIVE : ''
    DiskSerial     = $env:BODY_DISK_SERIAL    ? $env:BODY_DISK_SERIAL    : ''
    TaskName       = $env:BODY_AUTOSTART_TASK ? $env:BODY_AUTOSTART_TASK : 'MountBodyDiskInWSL'
    StateDir       = Join-Path $env:LOCALAPPDATA 'body-mount'
    StateFile      = Join-Path $env:LOCALAPPDATA 'body-mount' 'state.json'
    LastLogFile    = Join-Path $env:LOCALAPPDATA 'body-mount' 'last-run.log'
    LinuxFsGptGuid = '{0fc63daf-8483-4772-8e79-3d69d8477de4}'
}

$script:BodyActiveLogFile = ''
$script:BodyActiveQuiet   = $false

# --- Logging & Output Helpers ---

function script:Ensure-BodyStateDir {
    if (-not (Test-Path -LiteralPath $script:BodyConfig.StateDir -PathType Container)) {
        New-Item -ItemType Directory -Path $script:BodyConfig.StateDir -Force | Out-Null
    }
}

function script:Write-BodyLog {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('Info', 'Success', 'Warn', 'Error')]
        [string]$Level = 'Info',
        [switch]$Quiet,
        [string]$LogFile = ''
    )

    $effectiveQuiet = [bool]$Quiet -or [bool]$script:BodyActiveQuiet
    $effectiveLog   = $LogFile ? $LogFile : $script:BodyActiveLogFile

    if ($effectiveLog) {
        $parent = Split-Path -Path $effectiveLog -Parent
        if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
        $entry = [PSCustomObject]@{
            Level   = $Level
            Message = $Message
        } | ConvertTo-Json -Compress
        Add-Content -LiteralPath $effectiveLog -Value $entry -Encoding utf8NoBOM -ErrorAction SilentlyContinue
        return
    }

    if ($effectiveQuiet) {
        Ensure-BodyStateDir
        $tag = switch ($Level) {
            'Info'    { 'INFO' }
            'Success' { 'OK' }
            'Warn'    { 'WARN' }
            'Error'   { 'ERROR' }
        }
        $stamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        Add-Content -LiteralPath $script:BodyConfig.LastLogFile -Value "$stamp [$tag] $Message" -Encoding utf8NoBOM -ErrorAction SilentlyContinue
        return
    }

    switch ($Level) {
        'Info'    { Write-Host $Message -ForegroundColor Cyan }
        'Success' { Write-Host $Message -ForegroundColor Green }
        'Warn'    { Write-Warning $Message }
        'Error'   { Write-Host "ERROR: $Message" -ForegroundColor Red }
    }
}

function script:Write-BodyReplayedLog {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return
    }

    $lines = Get-Content -LiteralPath $Path -Encoding utf8NoBOM -ErrorAction SilentlyContinue
    foreach ($line in $lines) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }
        try {
            $entry = $line | ConvertFrom-Json -ErrorAction Stop
            if ($entry.Level -and $null -ne $entry.Message) {
                Write-BodyLog -Level $entry.Level -Message "$($entry.Message)"
                continue
            }
        } catch {
            # Fall through to raw line output if a non-JSON line appears
        }
        Write-Host $line
    }
}

# --- Pure Utility Helpers ---

function script:Resolve-BodyPhysicalDrivePath {
    param([AllowEmptyString()][string]$Drive)

    if ([string]::IsNullOrWhiteSpace($Drive)) {
        return $null
    }

    $trimmed = $Drive.Trim()
    if ($trimmed -match '^(\d+)$') {
        return "\\.\PHYSICALDRIVE$($Matches[1])"
    }
    if ($trimmed -match '^(?i)PhysicalDrive(\d+)$') {
        return "\\.\PHYSICALDRIVE$($Matches[1])"
    }
    if ($trimmed -match '^(?i)\\\\\.\\PhysicalDrive(\d+)$') {
        return "\\.\PHYSICALDRIVE$($Matches[1])"
    }

    throw "Invalid PhysicalDrive value '$Drive'. Expected a disk number (e.g. 1), 'PhysicalDrive1', or '\\.\PHYSICALDRIVE1'."
}

function script:Get-BodyDiskNumberFromPath {
    param([Parameter(Mandatory)][string]$PhysicalDrivePath)

    $normalized = Resolve-BodyPhysicalDrivePath -Drive $PhysicalDrivePath
    if ($normalized -match '(\d+)$') {
        return [int]$Matches[1]
    }
    throw "Could not extract disk number from '$PhysicalDrivePath'."
}

function script:ConvertTo-BodyWslUncPath {
    param(
        [Parameter(Mandatory)][string]$Distro,
        [Parameter(Mandatory)][string]$MountPoint,
        [AllowEmptyString()][string]$SubPath = ''
    )

    $mpParts = ($MountPoint -replace '\\', '/').Trim('/').Split('/') | Where-Object { $_ }
    $base = "\\wsl.localhost\$Distro\" + ($mpParts -join '\')

    if ([string]::IsNullOrWhiteSpace($SubPath)) {
        return $base
    }

    $subNormalized = ($SubPath -replace '\\', '/').Trim('/')
    if (-not $subNormalized) {
        return $base
    }

    $subParts = $subNormalized.Split('/') | Where-Object { $_ }
    if (-not $subParts -or $subParts.Count -eq 0) {
        return $base
    }

    return $base + '\' + ($subParts -join '\')
}

function script:Get-BodyMountModeFromOptions {
    param([AllowEmptyString()][string]$Options)

    if ([string]::IsNullOrWhiteSpace($Options)) {
        return 'unknown'
    }
    if ($Options -match '(^|,)ro(,|$)') {
        return 'ro'
    }
    if ($Options -match '(^|,)rw(,|$)') {
        return 'rw'
    }
    return 'unknown'
}

function script:Test-BodyIsAdmin {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function script:Get-BodyPwshPath {
    $msiPath = Join-Path $env:ProgramFiles 'PowerShell' '7' 'pwsh.exe'
    if (Test-Path -LiteralPath $msiPath -PathType Leaf) {
        return $msiPath
    }

    $cmd = Get-Command 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd -and $cmd.Source) {
        return $cmd.Source
    }

    return [Environment]::ProcessPath ?? 'pwsh.exe'
}

function script:Format-BodyQuotedArg {
    param([Parameter(Mandatory)][string]$Value)

    if ($Value -match '[\s"]') {
        $escaped = $Value -replace '(\\*)"', '$1$1\"'
        $escaped = $escaped -replace '(\\+)$', '$1$1'
        return '"' + $escaped + '"'
    }
    return $Value
}

# --- State Persistence ---

function script:Get-BodyMountStateFile {
    if (-not (Test-Path -LiteralPath $script:BodyConfig.StateFile -PathType Leaf)) {
        return $null
    }
    try {
        $raw = Get-Content -LiteralPath $script:BodyConfig.StateFile -Raw -Encoding utf8NoBOM -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($raw)) {
            return $null
        }
        return ($raw | ConvertFrom-Json -ErrorAction Stop)
    } catch {
        return $null
    }
}

function script:Save-BodyMountStateFile {
    param(
        [Parameter(Mandatory)][string]$PhysicalDrive,
        [int]$DiskNumber = -1,
        [AllowEmptyString()][string]$Model = '',
        [AllowEmptyString()][string]$SerialNumber = '',
        [Parameter(Mandatory)][string]$Mode
    )

    Ensure-BodyStateDir
    $payload = [PSCustomObject]@{
        PhysicalDrive = $PhysicalDrive
        DiskNumber    = $DiskNumber
        Model         = $Model
        SerialNumber  = $SerialNumber
        Uuid          = $script:BodyConfig.Uuid
        MountPoint    = $script:BodyConfig.MountPoint
        Mode          = $Mode
        MountedAtUtc  = (Get-Date).ToUniversalTime().ToString('o')
    }

    $payload | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $script:BodyConfig.StateFile -Encoding utf8NoBOM
}

function script:Clear-BodyMountStateFile {
    if (Test-Path -LiteralPath $script:BodyConfig.StateFile -PathType Leaf) {
        Remove-Item -LiteralPath $script:BodyConfig.StateFile -Force -ErrorAction SilentlyContinue
    }
}

# --- WSL & Zsh Invocation Helpers ---

function script:Invoke-BodyWsl {
    param(
        [Parameter(Mandatory)][string[]]$WslArgs
    )

    if (-not (Get-Command 'wsl.exe' -ErrorAction SilentlyContinue)) {
        return [PSCustomObject]@{
            ExitCode = 127
            Output   = 'wsl.exe was not found on PATH.'
        }
    }

    $savedUtf8 = $env:WSL_UTF8
    $PSNativeCommandArgumentPassing = 'Standard'
    try {
        $env:WSL_UTF8 = '1'
        $out = & wsl.exe @WslArgs 2>&1
        $code = $LASTEXITCODE
        $text = ($null -eq $out) ? '' : (($out | ForEach-Object { "$_" }) -join "`n")
        return [PSCustomObject]@{
            ExitCode = $code
            Output   = $text.Trim()
        }
    } finally {
        if ($null -eq $savedUtf8) {
            Remove-Item 'Env:WSL_UTF8' -ErrorAction SilentlyContinue
        } else {
            $env:WSL_UTF8 = $savedUtf8
        }
    }
}

function script:Invoke-BodyWslZsh {
    param(
        [Parameter(Mandatory)][string]$Script,
        [string[]]$ZshArgs = @()
    )

    $normalized = $Script -replace "`r`n", "`n"
    $wslArgs = [System.Collections.Generic.List[string]]::new()
    $wslArgs.Add('-d')
    $wslArgs.Add($script:BodyConfig.Distro)
    $wslArgs.Add('--cd')
    $wslArgs.Add('/')
    $wslArgs.Add('--exec')
    $wslArgs.Add('/run/current-system/sw/bin/zsh')
    $wslArgs.Add('-fc')
    $wslArgs.Add($normalized)
    $wslArgs.Add('_')
    foreach ($arg in $ZshArgs) {
        $wslArgs.Add($arg)
    }

    return Invoke-BodyWsl -WslArgs $wslArgs.ToArray()
}

function script:Get-BodyWslMountState {
    $probeScript = @'
emulate -L zsh
setopt no_unset pipe_fail
typeset -U path
path=(/run/wrappers/bin /run/current-system/sw/bin $path)

typeset uuid=$1 mp=$2
typeset mount_line='' dev='' by_uuid="/dev/disk/by-uuid/$uuid"

mount_line=$(findmnt -rn --mountpoint "$mp" -o SOURCE,OPTIONS 2>/dev/null || true)
if [[ -n $mount_line ]]; then
  print -r -- "MOUNTED=1"
  print -r -- "MOUNT_LINE=$mount_line"
else
  print -r -- "MOUNTED=0"
  print -r -- "MOUNT_LINE="
fi

if [[ -b $by_uuid ]]; then
  dev=${by_uuid:A}
else
  dev=$(sudo -n blkid -U "$uuid" 2>/dev/null || true)
fi

if [[ -n $dev ]]; then
  print -r -- "ATTACHED=1"
  print -r -- "DEV=$dev"
else
  print -r -- "ATTACHED=0"
  print -r -- "DEV="
fi
'@

    $res = Invoke-BodyWslZsh -Script $probeScript -ZshArgs @($script:BodyConfig.Uuid, $script:BodyConfig.MountPoint)

    if ($res.ExitCode -ne 0 -or ($res.Output -notmatch '(?m)^MOUNTED=[01]$')) {
        return [PSCustomObject]@{
            WslReachable = $false
            IsMounted    = $false
            MountSource  = ''
            MountOptions = ''
            Mode         = 'unknown'
            BlockDevice  = ''
            IsAttached   = $false
            ErrorMessage = $res.Output
        }
    }

    $mountedFlag = $false
    $mountSource = ''
    $mountOpts   = ''
    $isAttached  = $false
    $blockDev    = ''

    foreach ($line in ($res.Output -split "`r?`n")) {
        if ($line -match '^MOUNTED=1$') {
            $mountedFlag = $true
        } elseif ($line -match '^MOUNT_LINE=(.+)$') {
            $ml = $Matches[1].Trim()
            if ($ml -match '^(\S+)\s+(.*)$') {
                $mountSource = $Matches[1]
                $mountOpts   = $Matches[2].Trim()
            } else {
                $mountSource = $ml
            }
        } elseif ($line -match '^ATTACHED=1$') {
            $isAttached = $true
        } elseif ($line -match '^DEV=(.+)$') {
            $blockDev = $Matches[1].Trim()
        }
    }

    # Only consider mounted when both MOUNTED=1 and findmnt returned a non-empty SOURCE.
    $isMounted = $mountedFlag -and (-not [string]::IsNullOrWhiteSpace($mountSource))
    $mode      = $isMounted ? (Get-BodyMountModeFromOptions -Options $mountOpts) : 'unmounted'

    return [PSCustomObject]@{
        WslReachable = $true
        IsMounted    = $isMounted
        MountSource  = $mountSource
        MountOptions = $mountOpts
        Mode         = $mode
        BlockDevice  = $blockDev
        IsAttached   = $isAttached
        ErrorMessage = ''
    }
}

function script:Mount-BodyInWsl {
    param(
        [switch]$ReadWrite
    )

    $uuid = $script:BodyConfig.Uuid
    $mp   = $script:BodyConfig.MountPoint
    $opts = $ReadWrite ? 'rw' : 'ro,noload'

    $mountScript = @'
emulate -L zsh
setopt no_unset pipe_fail
typeset -U path
path=(/run/wrappers/bin /run/current-system/sw/bin $path)

typeset uuid=$1 mp=$2 opts=$3
typeset by_uuid="/dev/disk/by-uuid/$uuid"
typeset dev=''
integer i

for (( i = 0; i < 20; i++ )); do
  if [[ -b $by_uuid ]]; then
    dev=${by_uuid:A}
    break
  fi
  dev=$(sudo -n blkid -U "$uuid" 2>/dev/null || true)
  if [[ -n $dev ]]; then
    break
  fi
  sleep 0.5
done

if [[ -z $dev ]]; then
  print -r -- "ERR_UUID_NOT_FOUND"
  lsblk -f 2>&1 || true
  exit 2
fi

if ! sudo -n mkdir -p -- "$mp"; then
  print -r -- "ERR_MKDIR_FAILED"
  exit 3
fi

if ! sudo -n mount -o "$opts" -- "$dev" "$mp" 2>&1; then
  print -r -- "ERR_MOUNT_FAILED"
  lsblk -f 2>&1 || true
  exit 4
fi

print -r -- "OK_DEV=$dev"
'@

    $res = Invoke-BodyWslZsh -Script $mountScript -ZshArgs @($uuid, $mp, $opts)

    if ($res.ExitCode -eq 0) {
        $dev = ($res.Output -match 'OK_DEV=(\S+)') ? $Matches[1] : ''
        return [PSCustomObject]@{
            Success     = $true
            BlockDevice = $dev
            Message     = "Mounted $dev at $mp ($opts)."
        }
    }

    return [PSCustomObject]@{
        Success     = $false
        BlockDevice = ''
        Message     = "Failed to mount UUID $uuid at $mp ($opts) (exit $($res.ExitCode)):`n$($res.Output)"
    }
}

function script:Unmount-BodyInWsl {
    $umountScript = @'
emulate -L zsh
setopt no_unset pipe_fail
typeset -U path
path=(/run/wrappers/bin /run/current-system/sw/bin $path)

typeset mp=$1
if findmnt -rn --mountpoint "$mp" >/dev/null 2>&1; then
  sync
  if ! sudo -n umount -- "$mp" 2>&1; then
    print -r -- "ERR_UMOUNT_BUSY"
    exit 10
  fi
fi
sudo -n rmdir -- "$mp" 2>/dev/null || true
print -r -- "OK_UNMOUNTED"
'@

    return Invoke-BodyWslZsh -Script $umountScript -ZshArgs @($script:BodyConfig.MountPoint)
}

# --- Windows Disk Detection & Safety Guards ---

function script:Assert-NotSystemDisk {
    param([Parameter(Mandatory)][int]$DiskNumber)

    $disk = Get-Disk -Number $DiskNumber -ErrorAction Stop
    # On dual-boot UEFI machines where body's ESP (systemd-boot) chainloads Windows,
    # Windows marks body's disk as IsSystem=$true and the Windows OS disk (C:) as IsBoot=$true.
    # Blocking IsBoot plus the Windows system drive letter protects Windows without excluding body.
    if ($disk.IsBoot) {
        throw "Refusing to operate on disk $DiskNumber ($($disk.FriendlyName)): it is marked as the Windows boot/OS disk."
    }

    $sysDriveLetter = $env:SystemDrive ? $env:SystemDrive.Substring(0, 1).ToUpperInvariant() : 'C'
    $parts = Get-Partition -DiskNumber $DiskNumber -ErrorAction SilentlyContinue
    if ($parts) {
        foreach ($p in $parts) {
            if ($p.DriveLetter -and $p.DriveLetter.ToString().ToUpperInvariant() -eq $sysDriveLetter) {
                throw "Refusing to operate on disk $DiskNumber ($($disk.FriendlyName)): it hosts the Windows system drive ($sysDriveLetter`:)."
            }
        }
    }

    return $disk
}

function script:Format-BodyDiskSummary {
    param([Parameter(Mandatory)]$Disk)

    $sizeGb = [math]::Round($Disk.Size / 1GB, 1)
    $serial = $Disk.SerialNumber ? $Disk.SerialNumber.Trim() : 'n/a'
    $status = $Disk.OperationalStatus ? "$($Disk.OperationalStatus)" : 'unknown'
    return "\\.\PHYSICALDRIVE$($Disk.Number) | $($Disk.FriendlyName) | Bus=$($Disk.BusType) | ${sizeGb} GiB | Status=$status | Serial=$serial"
}

function script:ConvertTo-BodyDiskInfo {
    param([Parameter(Mandatory)]$Disk)

    return [PSCustomObject]@{
        PhysicalDrive = "\\.\PHYSICALDRIVE$($Disk.Number)"
        DiskNumber    = $Disk.Number
        Model         = "$($Disk.FriendlyName)"
        SerialNumber  = $Disk.SerialNumber ? $Disk.SerialNumber.Trim() : ''
        Size          = $Disk.Size
        BusType       = "$($Disk.BusType)"
    }
}

function script:Find-BodyPhysicalDrive {
    param([AllowEmptyString()][string]$ExplicitDrive = '')

    $driveSpec = $ExplicitDrive ? $ExplicitDrive : $script:BodyConfig.PhysicalDrive
    if ($driveSpec) {
        $normalized = Resolve-BodyPhysicalDrivePath -Drive $driveSpec
        $diskNum    = Get-BodyDiskNumberFromPath -PhysicalDrivePath $normalized
        $disk       = Assert-NotSystemDisk -DiskNumber $diskNum
        return ConvertTo-BodyDiskInfo -Disk $disk
    }

    $allNonBoot = @(Get-Disk -ErrorAction Stop | Where-Object { -not $_.IsBoot })

    if ($script:BodyConfig.DiskSerial) {
        $wantedSerial  = $script:BodyConfig.DiskSerial.Trim()
        $serialMatches = @($allNonBoot | Where-Object { $_.SerialNumber -and $_.SerialNumber.Trim() -eq $wantedSerial })
        if ($serialMatches.Count -eq 1) {
            return ConvertTo-BodyDiskInfo -Disk (Assert-NotSystemDisk -DiskNumber $serialMatches[0].Number)
        }
        if ($serialMatches.Count -eq 0) {
            throw "No non-boot disk matched `$env:BODY_DISK_SERIAL ('$wantedSerial')."
        }
        $list = ($serialMatches | ForEach-Object { "  - $(Format-BodyDiskSummary -Disk $_)" }) -join "`n"
        throw "Multiple disks matched `$env:BODY_DISK_SERIAL ('$wantedSerial'):`n$list"
    }

    $linuxGuid  = $script:BodyConfig.LinuxFsGptGuid.ToLowerInvariant()
    $linuxDisks = [System.Collections.Generic.List[object]]::new()

    foreach ($disk in $allNonBoot) {
        $parts = Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue
        if (-not $parts) { continue }
        $hasLinux = @($parts | Where-Object { $_.GptType -and $_.GptType.ToLowerInvariant() -eq $linuxGuid })
        if ($hasLinux.Count -gt 0) {
            $linuxDisks.Add($disk)
        }
    }

    $candidates = @($linuxDisks.ToArray())
    if ($candidates.Count -gt 1) {
        $internal = @($candidates | Where-Object { "$($_.BusType)" -ne 'USB' })
        if ($internal.Count -ge 1) {
            $candidates = $internal
        }
    }

    if ($candidates.Count -eq 1) {
        return ConvertTo-BodyDiskInfo -Disk (Assert-NotSystemDisk -DiskNumber $candidates[0].Number)
    }

    if ($candidates.Count -eq 0) {
        $offline = @($allNonBoot | Where-Object { $_.IsOffline -or "$($_.OperationalStatus)" -eq 'Offline' })
        if ($offline.Count -eq 1) {
            return ConvertTo-BodyDiskInfo -Disk (Assert-NotSystemDisk -DiskNumber $offline[0].Number)
        }

        $available = if ($allNonBoot.Count -gt 0) {
            ($allNonBoot | ForEach-Object { "  - $(Format-BodyDiskSummary -Disk $_)" }) -join "`n"
        } else {
            '  (none found)'
        }
        throw "Could not auto-detect a non-boot disk with a Linux GPT partition ($linuxGuid). Specify -PhysicalDrive or set `$env:BODY_DISK_SERIAL.`nNon-boot disks:`n$available"
    }

    $candidateList = ($candidates | ForEach-Object { "  - $(Format-BodyDiskSummary -Disk $_)" }) -join "`n"
    throw "Multiple non-boot disks contain Linux GPT partitions. Specify -PhysicalDrive or set `$env:BODY_DISK_SERIAL:`n$candidateList"
}

function script:Get-BodyWindowsBcdHivePath {
    try {
        $hives = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\hivelist' -ErrorAction Stop
        $prop  = $hives.PSObject.Properties | Where-Object { $_.Name -eq '\REGISTRY\MACHINE\BCD00000000' } | Select-Object -First 1
        return ($prop -and $prop.Value) ? "$($prop.Value)".Trim([char]0, ' ', "`t", "`r", "`n") : ''
    } catch {
        return ''
    }
}

function script:Get-BodyDiskLockInfo {
    param([AllowEmptyString()][string]$ExplicitDrive = '')

    try {
        $diskInfo = Find-BodyPhysicalDrive -ExplicitDrive $ExplicitDrive
        $disk     = Get-Disk -Number $diskInfo.DiskNumber -ErrorAction Stop
    } catch {
        return [PSCustomObject]@{
            Checked     = $false
            IsLocked    = $false
            DiskNumber  = -1
            Model       = ''
            BcdHive     = ''
            Reason      = ''
            Remediation = ''
            Error       = $_.Exception.Message
        }
    }

    $bcdHive = Get-BodyWindowsBcdHivePath
    if ($disk.IsSystem) {
        $bcdDetail = $bcdHive ? " (active BCD hive: $bcdHive)" : ''
        return [PSCustomObject]@{
            Checked     = $true
            IsLocked    = $true
            DiskNumber  = $disk.Number
            Model       = $diskInfo.Model
            BcdHive     = $bcdHive
            Reason      = "Disk $($disk.Number) ($($diskInfo.Model)) is marked IsSystem=True because Windows booted from its EFI System Partition$bcdDetail. The Windows kernel holds an uncloseable lock on Disk $($disk.Number) for this session, so 'wsl --mount' will fail with ERROR_DRIVE_LOCKED."
            Remediation = "Boot Windows from the Windows NVMe's own EFI System Partition (via Limine's 'Windows 11' entry or your UEFI boot menu) so Disk $($disk.Number) has IsSystem=False, then retry 'body mount'."
            Error       = ''
        }
    }

    return [PSCustomObject]@{
        Checked     = $true
        IsLocked    = $false
        DiskNumber  = $disk.Number
        Model       = $diskInfo.Model
        BcdHive     = $bcdHive
        Reason      = ''
        Remediation = ''
        Error       = ''
    }
}

# --- UAC Self-Elevation ---

function script:Invoke-BodyElevated {
    param(
        [Parameter(Mandatory)][string]$Action,
        [string]$SubAction = '',
        [switch]$ReadWrite,
        [string]$PhysicalDrive = '',
        [switch]$Quiet,
        [switch]$NoElevate
    )

    if ($script:BodyActiveLogFile -or $NoElevate) {
        Write-BodyLog -Level Error -Message "Administrator privileges are required for '$Action', and elevation is disabled (-NoElevate). Re-run from an elevated PowerShell."
        return 1
    }

    if (-not $script:BodyScriptPath -or -not (Test-Path -LiteralPath $script:BodyScriptPath -PathType Leaf)) {
        Write-BodyLog -Level Error -Message "Cannot locate body-mount.ps1 path for UAC self-elevation."
        return 1
    }

    $pwshExe = Get-BodyPwshPath
    $tempLog = Join-Path ([IO.Path]::GetTempPath()) ("body-mount-$([guid]::NewGuid().ToString('N')).log")

    $argList = [System.Collections.Generic.List[string]]::new()
    $argList.Add('-NoLogo')
    $argList.Add('-NoProfile')
    $argList.Add('-NonInteractive')
    $argList.Add('-ExecutionPolicy')
    $argList.Add('Bypass')
    $argList.Add('-File')
    $argList.Add((Format-BodyQuotedArg -Value $script:BodyScriptPath))
    $argList.Add('-Action')
    $argList.Add($Action)
    if ($SubAction) {
        $argList.Add('-SubAction')
        $argList.Add((Format-BodyQuotedArg -Value $SubAction))
    }
    if ($ReadWrite) {
        $argList.Add('-ReadWrite')
    }
    if ($PhysicalDrive) {
        $argList.Add('-PhysicalDrive')
        $argList.Add((Format-BodyQuotedArg -Value $PhysicalDrive))
    }
    if ($Quiet) {
        $argList.Add('-Quiet')
    }
    $argList.Add('-NoElevate')
    $argList.Add('-LogFile')
    $argList.Add((Format-BodyQuotedArg -Value $tempLog))

    $startParams = @{
        FilePath     = $pwshExe
        Verb         = 'RunAs'
        Wait         = $true
        PassThru     = $true
        WindowStyle  = 'Hidden'
        ArgumentList = ($argList -join ' ')
        ErrorAction  = 'Stop'
    }
    if ($HOME -and (Test-Path -LiteralPath $HOME -PathType Container)) {
        $startParams['WorkingDirectory'] = $HOME
    }

    try {
        $proc = Start-Process @startParams
        $exitCode = $proc.ExitCode ?? 1
    } catch [System.ComponentModel.Win32Exception] {
        Write-BodyLog -Level Warn -Message "UAC elevation was canceled or denied."
        return 1
    } catch {
        Write-BodyLog -Level Error -Message "Failed to launch elevated helper ($pwshExe): $($_.Exception.Message)"
        return 1
    } finally {
        if (-not $Quiet) {
            Write-BodyReplayedLog -Path $tempLog
        }
        if (Test-Path -LiteralPath $tempLog -PathType Leaf) {
            Remove-Item -LiteralPath $tempLog -Force -ErrorAction SilentlyContinue
        }
    }

    return $exitCode
}

# --- Core Action Implementations ---

function script:Update-BodySavedMode {
    param([Parameter(Mandatory)][string]$Mode)

    $prevState = Get-BodyMountStateFile
    if (-not ($prevState -and $prevState.PhysicalDrive)) {
        return
    }
    $dn = ($null -ne $prevState.DiskNumber) ? [int]$prevState.DiskNumber : -1
    $md = $prevState.Model ? "$($prevState.Model)" : ''
    $sn = $prevState.SerialNumber ? "$($prevState.SerialNumber)" : ''
    Save-BodyMountStateFile -PhysicalDrive "$($prevState.PhysicalDrive)" -DiskNumber $dn -Model $md -SerialNumber $sn -Mode $Mode
}

function script:Invoke-BodyMount {
    param(
        [switch]$ReadWrite,
        [string]$PhysicalDrive = '',
        [switch]$Quiet,
        [switch]$NoElevate
    )

    $distro     = $script:BodyConfig.Distro
    $mp         = $script:BodyConfig.MountPoint
    $targetMode = $ReadWrite ? 'rw' : 'ro'
    $uncPath    = ConvertTo-BodyWslUncPath -Distro $distro -MountPoint $mp

    $wslState = Get-BodyWslMountState
    if (-not $wslState.WslReachable) {
        Write-BodyLog -Level Error -Message "Could not reach WSL distro '$distro': $($wslState.ErrorMessage)"
        return 1
    }

    # Case 1: Already mounted at mountpoint
    if ($wslState.IsMounted) {
        if ($wslState.Mode -eq $targetMode) {
            Write-BodyLog -Level Success -Message "body is already mounted ($($wslState.Mode)) at $mp ($uncPath)."
            return 0
        }

        Write-BodyLog -Level Info -Message "Remounting body from '$($wslState.Mode)' to '$targetMode' (unmounting first because ext4 noload cannot remount directly)..."
        $um = Unmount-BodyInWsl
        if ($um.ExitCode -ne 0) {
            Write-BodyLog -Level Error -Message "Cannot switch mount mode because $mp is busy. Close open shells/Explorer windows on $mp (check with 'sudo fuser -m $mp') and retry."
            return 1
        }

        $mnt = Mount-BodyInWsl -ReadWrite:$ReadWrite
        if (-not $mnt.Success) {
            Write-BodyLog -Level Error -Message $mnt.Message
            return 1
        }

        Update-BodySavedMode -Mode $targetMode
        Write-BodyLog -Level Success -Message "body remounted ($targetMode) at $mp`nWindows path: $uncPath"
        return 0
    }

    # Case 2: Block device already attached to WSL, just not mounted
    if ($wslState.IsAttached) {
        Write-BodyLog -Level Info -Message "body partition ($($wslState.BlockDevice)) is already attached to WSL; mounting at $mp ($targetMode)..."
        $mnt = Mount-BodyInWsl -ReadWrite:$ReadWrite
        if (-not $mnt.Success) {
            Write-BodyLog -Level Error -Message $mnt.Message
            return 1
        }

        Update-BodySavedMode -Mode $targetMode
        Write-BodyLog -Level Success -Message "body mounted ($targetMode) at $mp`nWindows path: $uncPath"
        return 0
    }

    # Case 3: Needs Windows `wsl --mount --bare` (Administrator required)
    # Fail fast before UAC elevation if Windows booted off body's ESP (IsSystem=True).
    $lockInfo = Get-BodyDiskLockInfo -ExplicitDrive $PhysicalDrive
    if ($lockInfo.Checked -and $lockInfo.IsLocked) {
        Write-BodyLog -Level Error -Message "$($lockInfo.Reason)`n$($lockInfo.Remediation)"
        return 1
    }

    if (-not (Test-BodyIsAdmin)) {
        if ($NoElevate) {
            Write-BodyLog -Level Error -Message "Administrator privileges are required to attach body's disk via 'wsl --mount --bare'."
            return 1
        }
        return Invoke-BodyElevated -Action 'mount' -ReadWrite:$ReadWrite -PhysicalDrive $PhysicalDrive -Quiet:$Quiet
    }

    try {
        $diskInfo = Find-BodyPhysicalDrive -ExplicitDrive $PhysicalDrive
    } catch {
        Write-BodyLog -Level Error -Message $_.Exception.Message
        return 1
    }

    $drive = $diskInfo.PhysicalDrive
    Write-BodyLog -Level Info -Message "Attaching $drive ($($diskInfo.Model)) bare to WSL2..."

    $attachRes = Invoke-BodyWsl -WslArgs @('--mount', $drive, '--bare')
    if ($attachRes.ExitCode -ne 0) {
        $lockHint = if ($attachRes.Output -match 'ERROR_DRIVE_LOCKED') {
            "`nHint: Another Windows process (e.g. CrystalDiskInfo, Disk Management, or a mounted volume) is holding a handle on $drive. Close disk utilities and retry."
        } else {
            ''
        }
        Write-BodyLog -Level Error -Message "wsl --mount $drive --bare failed (exit $($attachRes.ExitCode)): $($attachRes.Output)$lockHint"
        return 1
    }

    $mnt = Mount-BodyInWsl -ReadWrite:$ReadWrite
    if (-not $mnt.Success) {
        Write-BodyLog -Level Warn -Message "Linux mount failed after bare attach; rolling back 'wsl --unmount $drive'..."
        $rollback = Invoke-BodyWsl -WslArgs @('--unmount', $drive)
        if ($rollback.ExitCode -ne 0) {
            Write-BodyLog -Level Warn -Message "Rollback unmount of $drive returned exit $($rollback.ExitCode): $($rollback.Output)"
        }
        Write-BodyLog -Level Error -Message $mnt.Message
        return 1
    }

    Save-BodyMountStateFile -PhysicalDrive $drive -DiskNumber $diskInfo.DiskNumber -Model $diskInfo.Model -SerialNumber $diskInfo.SerialNumber -Mode $targetMode
    Write-BodyLog -Level Success -Message "Mounted body ($targetMode) from $drive ($($diskInfo.Model)).`nWSL path:     $mp`nWindows path: $uncPath"
    return 0
}

function script:Invoke-BodyUnmount {
    param(
        [string]$PhysicalDrive = '',
        [switch]$Quiet,
        [switch]$NoElevate
    )

    $mp      = $script:BodyConfig.MountPoint
    $uncPath = ConvertTo-BodyWslUncPath -Distro $script:BodyConfig.Distro -MountPoint $mp

    # Release our own PowerShell location if sitting inside the mounted UNC path
    $cwd = (Get-Location).ProviderPath
    if ($cwd -and ($cwd.Equals($uncPath, [StringComparison]::OrdinalIgnoreCase) -or $cwd.StartsWith("$uncPath\", [StringComparison]::OrdinalIgnoreCase))) {
        Write-BodyLog -Level Info -Message "Moving shell location from $cwd to $HOME before unmounting..."
        Set-Location -LiteralPath $HOME
    }

    $wslState = Get-BodyWslMountState

    if ($wslState.WslReachable -and $wslState.IsMounted) {
        Write-BodyLog -Level Info -Message "Syncing and unmounting $mp inside WSL..."
        $um = Unmount-BodyInWsl
        if ($um.ExitCode -ne 0) {
            Write-BodyLog -Level Error -Message "Failed to unmount $mp because it appears busy. Close open shells or Explorer windows using $mp (check with 'sudo fuser -m $mp'). Physical drive was NOT detached."
            return 1
        }
    }

    # Re-check attachment after Linux unmount
    $afterState = Get-BodyWslMountState
    $savedState = Get-BodyMountStateFile

    if (-not $PhysicalDrive -and (-not $afterState.IsAttached) -and ($null -eq $savedState)) {
        Clear-BodyMountStateFile
        Write-BodyLog -Level Success -Message "body is already unmounted and detached."
        return 0
    }

    if (-not (Test-BodyIsAdmin)) {
        if ($NoElevate) {
            Write-BodyLog -Level Error -Message "Administrator privileges are required to detach body's disk via 'wsl --unmount'."
            return 1
        }
        return Invoke-BodyElevated -Action 'unmount' -PhysicalDrive $PhysicalDrive -Quiet:$Quiet
    }

    $targetDrive = $null
    if ($PhysicalDrive) {
        try {
            $targetDrive = Resolve-BodyPhysicalDrivePath -Drive $PhysicalDrive
        } catch {
            Write-BodyLog -Level Error -Message $_.Exception.Message
            return 1
        }
    } elseif ($savedState -and $savedState.PhysicalDrive) {
        $targetDrive = "$($savedState.PhysicalDrive)"
    } elseif ($script:BodyConfig.PhysicalDrive) {
        try {
            $targetDrive = Resolve-BodyPhysicalDrivePath -Drive $script:BodyConfig.PhysicalDrive
        } catch {
            Write-BodyLog -Level Error -Message $_.Exception.Message
            return 1
        }
    } else {
        try {
            $offline = @(Get-Disk -ErrorAction Stop | Where-Object { (-not $_.IsBoot) -and ($_.IsOffline -or "$($_.OperationalStatus)" -eq 'Offline') })
            if ($offline.Count -eq 1) {
                $targetDrive = "\\.\PHYSICALDRIVE$($offline[0].Number)"
            }
        } catch {
            # Ignore detection errors when reporting below
        }
    }

    if (-not $targetDrive) {
        if (-not $afterState.IsAttached) {
            Clear-BodyMountStateFile
            Write-BodyLog -Level Success -Message "body filesystem is unmounted and UUID is no longer attached to WSL."
            return 0
        }
        Write-BodyLog -Level Error -Message "Could not determine which PhysicalDrive to detach. Run: body unmount -PhysicalDrive \\.\PHYSICALDRIVE<N>"
        return 1
    }

    Write-BodyLog -Level Info -Message "Detaching $targetDrive from WSL2..."
    $detachRes = Invoke-BodyWsl -WslArgs @('--unmount', $targetDrive)
    if ($detachRes.ExitCode -ne 0) {
        if (-not $afterState.IsAttached -and ($detachRes.Output -match 'not attached|ERROR_FILE_NOT_FOUND|Wsl/Service/DetachDisk')) {
            Clear-BodyMountStateFile
            Write-BodyLog -Level Warn -Message "Disk $targetDrive was not attached to WSL; cleared stale state."
            return 0
        }
        Write-BodyLog -Level Error -Message "wsl --unmount $targetDrive failed (exit $($detachRes.ExitCode)): $($detachRes.Output)"
        return 1
    }

    Clear-BodyMountStateFile
    Write-BodyLog -Level Success -Message "Cleanly unmounted and detached $targetDrive. Safe to reboot into bare-metal body."
    return 0
}

function script:Get-BodyAutostartTaskInfo {
    $taskName = $script:BodyConfig.TaskName
    try {
        $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        if (-not $task) {
            return [PSCustomObject]@{
                Available  = $true
                Registered = $false
                TaskName   = $taskName
            }
        }
        $info   = Get-ScheduledTaskInfo -TaskName $taskName -ErrorAction SilentlyContinue
        $argStr = ($task.Actions -and $task.Actions.Count -gt 0) ? "$($task.Actions[0].Arguments)" : ''
        $delay  = ($task.Triggers -and $task.Triggers.Count -gt 0 -and $task.Triggers[0].Delay) ? "$($task.Triggers[0].Delay)" : ''
        $mode   = ($argStr -match '-ReadWrite\b') ? 'rw' : 'ro'

        return [PSCustomObject]@{
            Available      = $true
            Registered     = $true
            TaskName       = $taskName
            State          = "$($task.State)"
            Enabled        = ($task.Settings.Enabled -ne $false)
            Mode           = $mode
            Delay          = $delay
            LastRunTime    = $info ? $info.LastRunTime : $null
            LastTaskResult = $info ? $info.LastTaskResult : $null
        }
    } catch {
        return [PSCustomObject]@{
            Available  = $false
            Registered = $false
            TaskName   = $taskName
            Error      = $_.Exception.Message
        }
    }
}

function script:Invoke-BodyStatus {
    $distro  = $script:BodyConfig.Distro
    $mp      = $script:BodyConfig.MountPoint
    $uncPath = ConvertTo-BodyWslUncPath -Distro $distro -MountPoint $mp
    $state   = Get-BodyMountStateFile
    $wsl     = Get-BodyWslMountState
    $task    = Get-BodyAutostartTaskInfo

    Write-Host "body WSL Disk Mount Status" -ForegroundColor Cyan
    Write-Host "  WSL Distro:    $distro"
    Write-Host "  Root UUID:     $($script:BodyConfig.Uuid)"
    Write-Host "  Mount Point:   $mp"
    Write-Host "  Windows Path:  $uncPath"

    if (-not $wsl.WslReachable) {
        Write-Host "  WSL State:     unreachable ($($wsl.ErrorMessage))" -ForegroundColor Yellow
    } elseif ($wsl.IsMounted) {
        $modeColor = ($wsl.Mode -eq 'ro') ? 'Green' : 'Yellow'
        Write-Host "  Mount State:   MOUNTED ($($wsl.Mode)) [$($wsl.MountSource)]" -ForegroundColor $modeColor
        if ($wsl.MountOptions) {
            Write-Host "  Mount Options: $($wsl.MountOptions)"
        }
    } elseif ($wsl.IsAttached) {
        Write-Host "  Mount State:   ATTACHED (not mounted) [$($wsl.BlockDevice)]" -ForegroundColor Yellow
    } else {
        Write-Host "  Mount State:   UNMOUNTED" -ForegroundColor DarkGray
    }

    if ($state -and $state.PhysicalDrive) {
        $modelText = $state.Model ? " ($($state.Model))" : ''
        Write-Host "  Tracked Drive: $($state.PhysicalDrive)$modelText"
        if ($state.MountedAtUtc) {
            Write-Host "  Mounted At:    $($state.MountedAtUtc)"
        }
    } else {
        Write-Host "  Tracked Drive: none" -ForegroundColor DarkGray
    }

    if (-not $wsl.IsMounted -and -not $wsl.IsAttached) {
        $lockInfo = Get-BodyDiskLockInfo
        if ($lockInfo.Checked) {
            if ($lockInfo.IsLocked) {
                $bcdNote = $lockInfo.BcdHive ? "; BCD hive: $($lockInfo.BcdHive)" : ''
                Write-Host "  Disk Lock:     BLOCKED (Disk $($lockInfo.DiskNumber) has IsSystem=True$bcdNote)" -ForegroundColor Yellow
                Write-Host "                 $($lockInfo.Remediation)" -ForegroundColor Yellow
            } else {
                Write-Host "  Disk Lock:     unlocked (Disk $($lockInfo.DiskNumber) - $($lockInfo.Model) ready for wsl --mount)" -ForegroundColor Green
            }
        }
    }

    if (-not $task.Available) {
        Write-Host "  Autostart:     unavailable ($($task.Error))" -ForegroundColor DarkGray
    } elseif ($task.Registered) {
        $statusWord = $task.Enabled ? 'enabled' : 'disabled'
        Write-Host "  Autostart:     $statusWord (task '$($task.TaskName)', mode=$($task.Mode), delay=$($task.Delay), state=$($task.State))"
        if ($task.LastRunTime -and $task.LastRunTime.Year -gt 2000) {
            Write-Host "  Last Run:      $($task.LastRunTime) (result=$($task.LastTaskResult))"
        }
    } else {
        Write-Host "  Autostart:     disabled (task '$($task.TaskName)' not registered)" -ForegroundColor DarkGray
    }

    return 0
}

function script:Resolve-BodyLinuxTargetDir {
    param(
        [AllowEmptyString()][string]$SubPath = ''
    )

    $mp = $script:BodyConfig.MountPoint.TrimEnd('/')
    if ([string]::IsNullOrWhiteSpace($SubPath)) {
        $defaultHome = "$mp/home/mark"
        $chk = Invoke-BodyWslZsh -Script 'emulate -L zsh; [[ -d $1 ]]' -ZshArgs @($defaultHome)
        return ($chk.ExitCode -eq 0) ? $defaultHome : $mp
    }

    $norm = ($SubPath -replace '\\', '/').Trim()
    if ($norm -eq '/' -or $norm -eq '') {
        return $mp
    }

    return "$mp/$($norm.Trim('/'))"
}

function script:Invoke-BodyShell {
    param(
        [string]$SubPath = '',
        [switch]$ReadWrite
    )

    $wsl = Get-BodyWslMountState
    if (-not $wsl.IsMounted) {
        $rc = Invoke-BodyMount -ReadWrite:$ReadWrite
        if ($rc -ne 0) { return $rc }
    }

    $targetDir = Resolve-BodyLinuxTargetDir -SubPath $SubPath
    $PSNativeCommandArgumentPassing = 'Standard'
    & wsl.exe -d $script:BodyConfig.Distro --cd / --exec /run/current-system/sw/bin/zsh -lc 'cd -- "$1" && exec /run/current-system/sw/bin/zsh -l' _ $targetDir
    return $LASTEXITCODE
}

function script:Invoke-BodyOpen {
    param(
        [string]$SubPath = '',
        [switch]$ReadWrite
    )

    $wsl = Get-BodyWslMountState
    if (-not $wsl.IsMounted) {
        $rc = Invoke-BodyMount -ReadWrite:$ReadWrite
        if ($rc -ne 0) { return $rc }
    }

    $effectiveSub = $SubPath
    if ([string]::IsNullOrWhiteSpace($SubPath)) {
        $resolved = Resolve-BodyLinuxTargetDir -SubPath ''
        $mpTrim   = $script:BodyConfig.MountPoint.TrimEnd('/')
        if ($resolved.Length -gt $mpTrim.Length) {
            $effectiveSub = $resolved.Substring($mpTrim.Length).TrimStart('/')
        }
    } elseif ($SubPath.Trim() -eq '/' -or $SubPath.Trim() -eq '\') {
        $effectiveSub = ''
    }

    $uncPath = ConvertTo-BodyWslUncPath -Distro $script:BodyConfig.Distro -MountPoint $script:BodyConfig.MountPoint -SubPath $effectiveSub
    Start-Process -FilePath 'explorer.exe' -ArgumentList $uncPath | Out-Null
    Write-BodyLog -Level Success -Message "Opened $uncPath"
    return 0
}

function script:Invoke-BodyPath {
    param([AllowEmptyString()][string]$SubPath = '')
    $unc = ConvertTo-BodyWslUncPath -Distro $script:BodyConfig.Distro -MountPoint $script:BodyConfig.MountPoint -SubPath $SubPath
    [Console]::Out.WriteLine($unc)
    return 0
}

function script:Invoke-BodyAutostart {
    param(
        [string]$Mode = 'status',
        [switch]$ReadWrite,
        [switch]$Quiet,
        [switch]$NoElevate
    )

    $taskName = $script:BodyConfig.TaskName
    $sub = [string]::IsNullOrWhiteSpace($Mode) ? 'status' : $Mode.Trim().ToLowerInvariant()

    switch ($sub) {
        'status' {
            $info = Get-BodyAutostartTaskInfo
            if (-not $info.Available) {
                Write-BodyLog -Level Warn -Message "Unable to query Scheduled Task '$taskName': $($info.Error)"
                return 1
            }
            if (-not $info.Registered) {
                Write-Host "Autostart is DISABLED (Scheduled Task '$taskName' is not registered)." -ForegroundColor DarkGray
                return 0
            }
            $word  = $info.Enabled ? 'ENABLED' : 'DISABLED'
            $color = $info.Enabled ? 'Green' : 'Yellow'
            Write-Host "Autostart is $word" -ForegroundColor $color
            Write-Host "  Task Name:    $($info.TaskName)"
            Write-Host "  State:        $($info.State)"
            Write-Host "  Mount Mode:   $($info.Mode)"
            Write-Host "  Logon Delay:  $($info.Delay)"
            if ($info.LastRunTime -and $info.LastRunTime.Year -gt 2000) {
                Write-Host "  Last Run:     $($info.LastRunTime) (result=$($info.LastTaskResult))"
            }
            return 0
        }
        'enable' {
            if ($ReadWrite) {
                Write-BodyLog -Level Warn -Message "Enabling autostart in Read-Write mode. Remember to run 'body unmount' before rebooting into bare-metal body."
            }
            if (-not (Test-BodyIsAdmin)) {
                if ($NoElevate) {
                    Write-BodyLog -Level Error -Message "Administrator privileges are required to register Scheduled Task '$taskName'."
                    return 1
                }
                return Invoke-BodyElevated -Action 'autostart' -SubAction 'enable' -ReadWrite:$ReadWrite -Quiet:$Quiet
            }

            if (-not $script:BodyScriptPath -or -not (Test-Path -LiteralPath $script:BodyScriptPath -PathType Leaf)) {
                Write-BodyLog -Level Error -Message "Cannot locate body-mount.ps1 path to register Scheduled Task."
                return 1
            }

            $pwshExe  = Get-BodyPwshPath
            $userName = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
            $rwFlag   = $ReadWrite ? ' -ReadWrite' : ''
            $taskArgs = "-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$($script:BodyScriptPath)`" -Action mount -NoElevate -Quiet$rwFlag"

            try {
                $taskAction        = New-ScheduledTaskAction -Execute $pwshExe -Argument $taskArgs
                $taskTrigger       = New-ScheduledTaskTrigger -AtLogOn -User $userName
                $taskTrigger.Delay = 'PT15S'
                $taskPrincipal     = New-ScheduledTaskPrincipal -UserId $userName -LogonType Interactive -RunLevel Highest
                $taskSettings      = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -ExecutionTimeLimit (New-TimeSpan -Minutes 3) -MultipleInstances IgnoreNew

                Register-ScheduledTask -TaskName $taskName -Action $taskAction -Trigger $taskTrigger -Principal $taskPrincipal -Settings $taskSettings -Description "Attach and mount bare-metal NixOS (body) ext4 root partition inside NixOS-WSL." -Force | Out-Null
            } catch {
                Write-BodyLog -Level Error -Message "Failed to register Scheduled Task '$taskName': $($_.Exception.Message)"
                return 1
            }

            $modeLabel = $ReadWrite ? 'rw' : 'ro'
            Write-BodyLog -Level Success -Message "Registered logon Scheduled Task '$taskName' for '$userName' (mode=$modeLabel, delay=PT15S, pwsh=$pwshExe)."
            return 0
        }
        'disable' {
            if (-not (Test-BodyIsAdmin)) {
                if ($NoElevate) {
                    Write-BodyLog -Level Error -Message "Administrator privileges are required to remove Scheduled Task '$taskName'."
                    return 1
                }
                return Invoke-BodyElevated -Action 'autostart' -SubAction 'disable' -Quiet:$Quiet
            }

            try {
                $existing = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
                if (-not $existing) {
                    Write-BodyLog -Level Success -Message "Autostart task '$taskName' is not registered (already disabled)."
                    return 0
                }
                Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
                Write-BodyLog -Level Success -Message "Removed logon Scheduled Task '$taskName'."
                return 0
            } catch {
                Write-BodyLog -Level Error -Message "Failed to remove Scheduled Task '$taskName': $($_.Exception.Message)"
                return 1
            }
        }
        default {
            Write-BodyLog -Level Error -Message "Unknown autostart subcommand '$Mode'. Use: status, enable, or disable."
            return 1
        }
    }
}

function script:Invoke-BodyLogs {
    $logPath = $script:BodyConfig.LastLogFile
    if (-not (Test-Path -LiteralPath $logPath -PathType Leaf)) {
        Write-Host "No body-mount log file yet ($logPath)." -ForegroundColor DarkGray
        return 0
    }
    $lines = Get-Content -LiteralPath $logPath -Encoding utf8NoBOM -ErrorAction SilentlyContinue
    foreach ($line in $lines) {
        Write-Host $line
    }
    return 0
}

function script:Invoke-BodyHelp {
    $distro = $script:BodyConfig.Distro
    $mp     = $script:BodyConfig.MountPoint
    $unc    = ConvertTo-BodyWslUncPath -Distro $distro -MountPoint $mp

    Write-Host @"
Bare-Metal NixOS (body) Disk Mount Helper (PowerShell 7.3+ / Zsh | distro: '$distro', mount: '$mp')
  body [status]                      Show mount state, tracked drive, UNC path, and autostart status
  body mount [-ReadWrite]            Attach bare & mount read-only (ro,noload) by default, or rw with -ReadWrite
             [-PhysicalDrive <drv>]  Override disk auto-detection (e.g. 1, PhysicalDrive1, \\.\PHYSICALDRIVE1)
  body unmount [-PhysicalDrive <drv>] Sync, unmount inside WSL, and detach physical drive cleanly
  body shell [subdir] [-ReadWrite]   Mount if needed & open interactive NixOS Zsh in home/mark (or subdir, or /)
  body open [subdir] [-ReadWrite]    Mount if needed & open $unc in File Explorer
  body path [subdir]                 Print Windows UNC path ($unc[\subdir])
  body autostart [status|enable|disable] [-ReadWrite]
                                     Manage optional elevated Windows Logon Scheduled Task ('$($script:BodyConfig.TaskName)')
  body logs                          Show last quiet/autostart run log ($($script:BodyConfig.LastLogFile))
  body help                          Show this help message

PowerShell verb aliases: Mount-BodyDisk, Dismount-BodyDisk, Get-BodyDiskStatus
Environment overrides:   BODY_WSL_DISTRO, BODY_ROOT_UUID, BODY_MOUNT_POINT,
                         BODY_PHYSICAL_DRIVE, BODY_DISK_SERIAL, BODY_AUTOSTART_TASK
"@
    return 0
}

function script:Invoke-BodyCommand {
    param(
        [string]$Action = 'status',
        [string]$SubAction = '',
        [switch]$ReadWrite,
        [string]$PhysicalDrive = '',
        [switch]$Quiet,
        [switch]$NoElevate,
        [string]$LogFile = ''
    )

    $prevLog   = $script:BodyActiveLogFile
    $prevQuiet = $script:BodyActiveQuiet
    try {
        $script:BodyActiveLogFile = $LogFile
        $script:BodyActiveQuiet   = [bool]$Quiet

        $act = [string]::IsNullOrWhiteSpace($Action) ? 'status' : $Action.Trim().ToLowerInvariant()
        switch ($act) {
            'status'    { return Invoke-BodyStatus }
            'mount'     { return Invoke-BodyMount -ReadWrite:$ReadWrite -PhysicalDrive $PhysicalDrive -Quiet:$Quiet -NoElevate:$NoElevate }
            'unmount'   { return Invoke-BodyUnmount -PhysicalDrive $PhysicalDrive -Quiet:$Quiet -NoElevate:$NoElevate }
            'shell'     { return Invoke-BodyShell -SubPath $SubAction -ReadWrite:$ReadWrite }
            'open'      { return Invoke-BodyOpen -SubPath $SubAction -ReadWrite:$ReadWrite }
            'path'      { return Invoke-BodyPath -SubPath $SubAction }
            'autostart' { return Invoke-BodyAutostart -Mode $SubAction -ReadWrite:$ReadWrite -Quiet:$Quiet -NoElevate:$NoElevate }
            'logs'      { return Invoke-BodyLogs }
            'help'      { return Invoke-BodyHelp }
            default {
                Write-BodyLog -Level Error -Message "Unknown action '$Action'. Run 'body help' for usage."
                return 1
            }
        }
    } finally {
        $script:BodyActiveLogFile = $prevLog
        $script:BodyActiveQuiet   = $prevQuiet
    }
}

# --- Public Commands ---

function body {
    <#
    .SYNOPSIS
        Mount, inspect, browse, and detach the bare-metal NixOS (body) disk inside NixOS-WSL.
    .EXAMPLE
        body status
        body mount
        body mount -ReadWrite
        body shell
        body open dotfiles
        body path home/mark
        body unmount
        body autostart enable
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Action = 'status',

        [Parameter(Position = 1)]
        [string]$SubAction = '',

        [switch]$ReadWrite,

        [string]$PhysicalDrive = '',

        [switch]$Quiet
    )

    $act = [string]::IsNullOrWhiteSpace($Action) ? 'status' : $Action.Trim().ToLowerInvariant()
    if ($act -eq 'path') {
        return (ConvertTo-BodyWslUncPath -Distro $script:BodyConfig.Distro -MountPoint $script:BodyConfig.MountPoint -SubPath $SubAction)
    }
    if ($act -eq 'shell') {
        $wsl = Get-BodyWslMountState
        if (-not $wsl.IsMounted) {
            $rc = Invoke-BodyMount -ReadWrite:$ReadWrite
            if ($rc -ne 0) {
                $global:LASTEXITCODE = $rc
                return
            }
        }
        $targetDir = Resolve-BodyLinuxTargetDir -SubPath $SubAction
        $PSNativeCommandArgumentPassing = 'Standard'
        & wsl.exe -d $script:BodyConfig.Distro --cd / --exec /run/current-system/sw/bin/zsh -lc 'cd -- "$1" && exec /run/current-system/sw/bin/zsh -l' _ $targetDir
        return
    }

    $exitCode = Invoke-BodyCommand -Action $Action -SubAction $SubAction -ReadWrite:$ReadWrite -PhysicalDrive $PhysicalDrive -Quiet:$Quiet
    $global:LASTEXITCODE = $exitCode
}

function Mount-BodyDisk {
    [CmdletBinding()]
    param(
        [switch]$ReadWrite,
        [string]$PhysicalDrive = '',
        [switch]$Quiet
    )
    body -Action 'mount' -ReadWrite:$ReadWrite -PhysicalDrive $PhysicalDrive -Quiet:$Quiet
}

function Dismount-BodyDisk {
    [CmdletBinding()]
    param(
        [string]$PhysicalDrive = '',
        [switch]$Quiet
    )
    body -Action 'unmount' -PhysicalDrive $PhysicalDrive -Quiet:$Quiet
}

function Get-BodyDiskStatus {
    [CmdletBinding()]
    param()
    body -Action 'status'
}

# Direct-execution entrypoint (used by UAC self-elevation and Task Scheduler)
if ($MyInvocation.InvocationName -ne '.') {
    $exitCode = Invoke-BodyCommand -Action $Action -SubAction $SubAction -ReadWrite:$ReadWrite -PhysicalDrive $PhysicalDrive -Quiet:$Quiet -NoElevate:$NoElevate -LogFile $LogFile
    exit $exitCode
}
