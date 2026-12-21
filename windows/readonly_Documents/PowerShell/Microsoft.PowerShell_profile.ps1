# Initialize Oh My Posh with local catppuccin_mocha theme (matching Linux/Nix systems)
if ($env:POSH_THEMES_PATH -and (Test-Path "$env:POSH_THEMES_PATH\catppuccin_mocha.omp.json")) {
    oh-my-posh init pwsh --config "$env:POSH_THEMES_PATH\catppuccin_mocha.omp.json" | Invoke-Expression
} else {
    oh-my-posh init pwsh | Invoke-Expression
}

# --- Productive Aliases ---
Set-Alias -Name cat -Value bat -Option AllScope -ErrorAction SilentlyContinue
Set-Alias -Name nano -Value micro -Option AllScope -ErrorAction SilentlyContinue
function ll { Get-ChildItem -Force @args }

# --- Detached Marimo Sandbox Launcher (`mrm`) ---
$marimoLauncher = Join-Path $PSScriptRoot "marimo.ps1"
if (Test-Path $marimoLauncher) {
    . $marimoLauncher
}

# --- OMNeT++ NixOS-WSL Launcher (`omnetpp` & `opp`) ---
$omnetppLauncher = Join-Path $PSScriptRoot "omnetpp.ps1"
if (Test-Path $omnetppLauncher) {
    . $omnetppLauncher
}

# --- Bare-Metal NixOS (`body`) Disk Mount Helper (`body`) ---
$bodyMountLauncher = Join-Path $PSScriptRoot "body-mount.ps1"
if (Test-Path $bodyMountLauncher) {
    . $bodyMountLauncher
}
