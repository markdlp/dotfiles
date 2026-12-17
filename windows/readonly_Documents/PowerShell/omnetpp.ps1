# OMNeT++ NixOS-WSL launcher (`omnetpp` & `opp`) for Windows PowerShell
# Dot-sourced from Microsoft.PowerShell_profile.ps1 (managed by chezmoi).
# Explicitly targets `-d nixos` so it never relies on WSL's default distribution.

$script:OppConfig = @{
    Distro    = if ($env:OPP_WSL_DISTRO) { $env:OPP_WSL_DISTRO } else { 'nixos' }
    Workspace = if ($env:OPP_WORKSPACE)  { $env:OPP_WORKSPACE }  else { '~/Workspaces/omnetpp' }
}

function script:ConvertTo-BashSingleQuoted {
    param([Parameter(Mandatory)][string]$Value)
    return "'" + ($Value -replace "'", "'`"'`"'") + "'"
}

function omnetpp {
    <#
    .SYNOPSIS
        Launches the graphical OMNeT++ Eclipse IDE from NixOS-WSL via WSLg (detached by default).
    .EXAMPLE
        omnetpp
        omnetpp -Wait
    #>
    [CmdletBinding()]
    param(
        [switch]$Wait,
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$IdeArgs
    )

    $distro = $script:OppConfig.Distro
    $quotedArgs = if ($IdeArgs) {
        ($IdeArgs | ForEach-Object { ConvertTo-BashSingleQuoted $_ }) -join ' '
    } else {
        ''
    }

    if ($Wait) {
        wsl.exe -d $distro -- zsh -l -c "exec omnetpp $quotedArgs"
    } else {
        $logPath = '~/.local/state/omnetpp/wslg-ide.log'
        $cmd = "mkdir -p ~/.local/state/omnetpp $($script:OppConfig.Workspace) && nohup omnetpp $quotedArgs >$logPath 2>&1 </dev/null &"
        wsl.exe -d $distro -- zsh -l -c $cmd
        if ($LASTEXITCODE -eq 0) {
            Write-Host "Launched OMNeT++ IDE via WSLg (distro: $distro, log: $logPath)." -ForegroundColor Green
        }
    }
}

function opp {
    <#
    .SYNOPSIS
        NixOS-WSL helper for OMNeT++ workspaces, samples, Remote-WSL editors, and CLI tools.
    .EXAMPLE
        opp                  # Opens interactive Zsh inside ~/Workspaces/omnetpp in nixos
        opp ide              # Launches detached WSLg OMNeT++ Eclipse IDE
        opp samples          # Lists bundled OMNeT++ samples
        opp samples copy tictoc
        opp code             # Opens VS Code attached to nixos ~/Workspaces/omnetpp
        opp run opp_run -v   # Executes any OMNeT++ CLI command inside nixos
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [string]$Command = 'shell',

        [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
        [string[]]$Rest
    )

    $distro = $script:OppConfig.Distro
    $ws = $script:OppConfig.Workspace

    switch ($Command) {
        'ide' {
            omnetpp @Rest
        }
        'shell' {
            $subDir = if ($Rest -and $Rest.Count -gt 0) {
                "$ws/$($Rest[0].TrimStart('/\'))"
            } else {
                $ws
            }
            wsl.exe -d $distro -- zsh -l -c "mkdir -p $subDir && cd $subDir && exec zsh -l"
        }
        'samples' {
            $quoted = if ($Rest) {
                ($Rest | ForEach-Object { ConvertTo-BashSingleQuoted $_ }) -join ' '
            } else {
                'list'
            }
            wsl.exe -d $distro -- zsh -l -c "omnetpp-samples $quoted"
        }
        'code' {
            $resolvedWs = (wsl.exe -d $distro -- zsh -l -c "mkdir -p $ws && cd $ws && pwd").Trim()
            if (-not $resolvedWs) {
                Write-Error "Could not resolve workspace path '$ws' inside WSL distro '$distro'."
                return
            }
            $targetPath = if ($Rest -and $Rest.Count -gt 0) {
                "$resolvedWs/$($Rest[0].TrimStart('/\'))"
            } else {
                $resolvedWs
            }
            code --remote "wsl+$distro" $targetPath
        }
        'run' {
            if (-not $Rest -or $Rest.Count -eq 0) {
                Write-Error "Usage: opp run <command> [args...]"
                return
            }
            $quoted = ($Rest | ForEach-Object { ConvertTo-BashSingleQuoted $_ }) -join ' '
            wsl.exe -d $distro -- zsh -l -c "mkdir -p $ws && cd $ws && $quoted"
        }
        'help' {
            Write-Host @"
OMNeT++ NixOS-WSL Helper (pinned to distro '$distro'):
  omnetpp [-Wait] [args...]      Launch graphical OMNeT++ IDE via WSLg
  opp [shell] [subdir]           Open interactive NixOS Zsh in $ws
  opp ide [args...]              Alias for 'omnetpp'
  opp samples [list|copy <name>] List or copy writable upstream samples into $ws/samples
  opp code [subdir]              Open VS Code Remote-WSL in $ws
  opp run <cmd> [args...]        Run an OMNeT++ CLI tool (opp_run, opp_makemake, opp_scavetool, mpirun)
"@
        }
        default {
            $all = @($Command) + @($Rest)
            $quoted = ($all | ForEach-Object { ConvertTo-BashSingleQuoted $_ }) -join ' '
            wsl.exe -d $distro -- zsh -l -c "mkdir -p $ws && cd $ws && $quoted"
        }
    }
}
