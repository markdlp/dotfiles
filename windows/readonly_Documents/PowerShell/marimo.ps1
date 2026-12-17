# Thin Windows PowerShell shim for `mrm` -> NixOS-WSL (`dev-python`).
# Python, uv, and Marimo live exclusively in NixOS-WSL; this shim simply forwards
# $PWD and arguments into `wsl -d nixos -- mrm`.

# --- Defaults (edit below or override dynamically via $env:MRM_* in your shell) ---
$script:MrmConfig = @{
    Distro     = 'nixos'
    Host       = '127.0.0.1' # <-- Set custom local IP if needed
    Port       = '2718'      # <-- Set custom port if needed
    PwaName    = 'Marimo'
    PwaAppId   = ''
    PwaProfile = 'Default'
}

function mrm {
    param(
        [switch]$Force,
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$Arguments
    )

    if (-not (Get-Command 'wsl.exe' -ErrorAction SilentlyContinue)) {
        Write-Error "wsl.exe was not found on PATH."
        return
    }

    $distro = if ($env:MRM_WSL_DISTRO) { $env:MRM_WSL_DISTRO } else { $script:MrmConfig.Distro }
    $workDir = (Get-Location).ProviderPath
    $forwarded = New-Object System.Collections.Generic.List[string]
    if ($Force) {
        $forwarded.Add('--force')
    }

    if ($Arguments) {
        foreach ($arg in $Arguments) {
            if ($arg -match '^([A-Za-z]):[\\/](.*)$') {
                $drive = $Matches[1].ToLowerInvariant()
                $rest = $Matches[2] -replace '\\', '/'
                $forwarded.Add("/mnt/$drive/$rest")
            } else {
                $forwarded.Add($arg)
            }
        }
    }

    # Forward MRM_* settings into WSL via WSLENV (session $env:MRM_* takes precedence over defaults)
    $savedEnv = @{
        MRM_HOST        = $env:MRM_HOST
        MRM_PORT        = $env:MRM_PORT
        MRM_PWA_NAME    = $env:MRM_PWA_NAME
        MRM_PWA_APP_ID  = $env:MRM_PWA_APP_ID
        MRM_PWA_PROFILE = $env:MRM_PWA_PROFILE
        WSLENV          = $env:WSLENV
    }

    try {
        if (-not $env:MRM_HOST)        { $env:MRM_HOST        = $script:MrmConfig.Host }
        if (-not $env:MRM_PORT)        { $env:MRM_PORT        = $script:MrmConfig.Port }
        if (-not $env:MRM_PWA_NAME)    { $env:MRM_PWA_NAME    = $script:MrmConfig.PwaName }
        if (-not $env:MRM_PWA_APP_ID)  { $env:MRM_PWA_APP_ID  = $script:MrmConfig.PwaAppId }
        if (-not $env:MRM_PWA_PROFILE) { $env:MRM_PWA_PROFILE = $script:MrmConfig.PwaProfile }

        $exportKeys = 'MRM_HOST/u:MRM_PORT/u:MRM_PWA_NAME/u:MRM_PWA_APP_ID/u:MRM_PWA_PROFILE/u'
        $env:WSLENV = if ($env:WSLENV) { "$($env:WSLENV):$exportKeys" } else { $exportKeys }

        & wsl.exe -d $distro --cd $workDir -- mrm @forwarded
    } finally {
        foreach ($k in $savedEnv.Keys) {
            if ($null -eq $savedEnv[$k]) {
                Remove-Item "Env:$k" -ErrorAction SilentlyContinue
            } else {
                Set-Item "Env:$k" -Value $savedEnv[$k]
            }
        }
    }
}
