param(
    [ValidateSet("enable", "disable", "status", "mcp-enable", "mcp-disable")]
    [string]$Action = "status"
)

$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
$DataDir = Join-Path $RootDir "data"
if (-not (Test-Path $DataDir)) {
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
}
$BackupFile = Join-Path $DataDir "fw_killswitch_backup.json"
$MarkerFile = Join-Path $DataDir "killswitch.active"
$RuleGroup = "CareyClash Zero-Leak Kill-Switch"

function Test-Admin {
    $currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if ($Action -eq "status") {
    $hasMarker = Test-Path $MarkerFile
    $hasRules = $false
    try {
        $rules = Get-NetFirewallRule -Group $RuleGroup -ErrorAction SilentlyContinue
        if ($rules -and @($rules).Count -gt 0) {
            $hasRules = $true
        }
    } catch {
    }
    if ($hasMarker -and $hasRules) {
        Write-Output "ACTIVE"
    } else {
        Write-Output "INACTIVE"
    }
    exit 0
}

if (-not (Test-Admin)) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "powershell.exe"
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Action $Action"
    $psi.Verb = "runas"
    $psi.UseShellExecute = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $proc.WaitForExit()
    exit $proc.ExitCode
}

if ($Action -in "mcp-enable","mcp-disable") {
    $name = "CareyClash-MCP-29093"
    Get-NetFirewallRule -Name $name -ErrorAction SilentlyContinue | Remove-NetFirewallRule
    if ($Action -eq "mcp-enable") {
        New-NetFirewallRule -Name $name -DisplayName $name -Direction Inbound -Action Allow -Protocol TCP -LocalPort 29093 -RemoteAddress @("100.64.0.0/10","127.0.0.1") -Profile Any | Out-Null
    }
    exit 0
}

if ($Action -eq "enable") {
    # 1. Backup current DefaultOutboundAction for Domain, Private, Public profiles before modifying
    if (-not (Test-Path $BackupFile)) {
        $profilesBackup = @()
        foreach ($pName in @("Domain", "Private", "Public")) {
            $prof = Get-NetFirewallProfile -Name $pName -ErrorAction SilentlyContinue
            $outAct = "Allow"
            if ($prof -and $prof.DefaultOutboundAction) {
                $outAct = [string]$prof.DefaultOutboundAction
            }
            $profilesBackup += [PSCustomObject]@{
                Name = $pName
                DefaultOutboundAction = $outAct
            }
        }
        $backupObj = [PSCustomObject]@{
            savedAt = (Get-Date).ToString("o")
            profiles = $profilesBackup
        }
        $backupObj | ConvertTo-Json -Depth 4 | Set-Content -Path $BackupFile -Encoding UTF8
    }

    # 2. Remove stale rules in CareyClash Kill-Switch group
    Get-NetFirewallRule -Group $RuleGroup -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue

    # 3. Allow outbound for CareyClash core (mihomo.exe) and background daemon (CareyClashService.exe)
    $mihomoExe = Join-Path $RootDir "core\mihomo.exe"
    $serviceExe = Join-Path $RootDir "CareyClashService.exe"
    New-NetFirewallRule -DisplayName "CareyClash KS - Allow Mihomo Core" -Group $RuleGroup -Direction Outbound -Action Allow -Program $mihomoExe -Profile Any | Out-Null
    New-NetFirewallRule -DisplayName "CareyClash KS - Allow CareyClash Service" -Group $RuleGroup -Direction Outbound -Action Allow -Program $serviceExe -Profile Any | Out-Null

    # 4. Allow LAN & Tailscale CGNAT subnets
    $lanAndTailscale = @(
        "127.0.0.0/8",
        "10.0.0.0/8",
        "172.16.0.0/12",
        "192.168.0.0/16",
        "169.254.0.0/16",
        "100.64.0.0/10",
        "fd7a:115c:a1e0::/48",
        "198.18.0.0/15"
    )
    New-NetFirewallRule -DisplayName "CareyClash KS - Allow LAN & Tailscale Subnets" -Group $RuleGroup -Direction Outbound -Action Allow -RemoteAddress $lanAndTailscale -Profile Any | Out-Null

    New-NetFirewallRule -DisplayName "CareyClash KS - Allow CareyClashTUN Outbound" -Group $RuleGroup -Direction Outbound -Action Allow -InterfaceAlias "CareyClashTUN" -Profile Any | Out-Null

    # 5. Allow DHCP (UDP 67-68)
    New-NetFirewallRule -DisplayName "CareyClash KS - Allow DHCP" -Group $RuleGroup -Direction Outbound -Action Allow -Protocol UDP -RemotePort @("67", "68") -Profile Any | Out-Null

    # 6. Allow Tailscale executables if installed
    $tailscaleCandidates = @(
        (Join-Path $env:ProgramFiles "Tailscale\tailscaled.exe"),
        (Join-Path $env:ProgramFiles "Tailscale\tailscale-ipn.exe"),
        (Join-Path ${env:ProgramFiles(x86)} "Tailscale\tailscaled.exe"),
        (Join-Path ${env:ProgramFiles(x86)} "Tailscale\tailscale-ipn.exe")
    )
    $addedTs = @()
    foreach ($tsPath in $tailscaleCandidates) {
        if ($tsPath -and (Test-Path $tsPath) -and ($addedTs -notcontains $tsPath)) {
            $leaf = Split-Path -Leaf $tsPath
            New-NetFirewallRule -DisplayName "CareyClash KS - Allow $leaf" -Group $RuleGroup -Direction Outbound -Action Allow -Program $tsPath -Profile Any | Out-Null
            $addedTs += $tsPath
        }
    }

    # 6b. Allow Tailscale WireGuard UDP 41641 outbound & narrow Tailscale Emergency TCP 29092 inbound
    New-NetFirewallRule -DisplayName "CareyClash KS - Allow Tailscale WireGuard UDP 41641" -Group $RuleGroup -Direction Outbound -Action Allow -Protocol UDP -RemotePort 41641 -Profile Any | Out-Null
    New-NetFirewallRule -DisplayName "CareyClash KS - Allow Tailscale WireGuard Local UDP 41641" -Group $RuleGroup -Direction Outbound -Action Allow -Protocol UDP -LocalPort 41641 -Profile Any | Out-Null
    New-NetFirewallRule -DisplayName "CareyClash KS - Allow Tailscale Emergency TCP 29092" -Group $RuleGroup -Direction Inbound -Action Allow -Protocol TCP -LocalPort 29092 -RemoteAddress "100.64.0.0/10" -Profile Any | Out-Null

    # 7. Explicitly block public IPv6 outbound (2000::/3) to prevent IPv6 bypass leaks
    New-NetFirewallRule -DisplayName "CareyClash KS - Block Public IPv6" -Group $RuleGroup -Direction Outbound -Action Block -RemoteAddress "2000::/3" -Profile Any | Out-Null

    # 8. Flip default outbound action to Block (Allow rules above remain effective; Block rules take precedence)
    Set-NetFirewallProfile -Profile Domain,Private,Public -DefaultOutboundAction Block

    # 9. Write active marker
    Set-Content -Path $MarkerFile -Value ("ACTIVE " + (Get-Date).ToString("o")) -Encoding UTF8
    Write-Host "[CareyClash] Zero-Leak Kill-Switch ENABLED (Mihomo, LAN, DHCP, Tailscale allowed; default outbound & public IPv6 blocked)." -ForegroundColor Green
    exit 0
}

if ($Action -eq "disable") {
    # 1. Remove Kill-Switch rule group
    Get-NetFirewallRule -Group $RuleGroup -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue

    # 2. Restore original DefaultOutboundAction from backup (default Allow)
    $restoredAny = $false
    if (Test-Path $BackupFile) {
        try {
            $backup = Get-Content -Path $BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($backup -and $backup.profiles) {
                foreach ($p in $backup.profiles) {
                    $act = $p.DefaultOutboundAction
                    if (-not $act -or $act -eq "Block") { $act = "Allow" }
                    Set-NetFirewallProfile -Name $p.Name -DefaultOutboundAction $act
                    $restoredAny = $true
                }
            }
        } catch {
        }
        Remove-Item -Path $BackupFile -Force -ErrorAction SilentlyContinue
    }
    if (-not $restoredAny) {
        Set-NetFirewallProfile -Profile Domain,Private,Public -DefaultOutboundAction Allow
    }

    # 3. Remove active marker
    Remove-Item -Path $MarkerFile -Force -ErrorAction SilentlyContinue
    Write-Host "[CareyClash] Zero-Leak Kill-Switch DISABLED and original firewall outbound policies restored." -ForegroundColor Green
    exit 0
}
