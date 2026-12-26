param(
    [ValidateSet("check", "disable", "restore")]
    [string]$Action = "check"
)

$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
$DataDir = Join-Path $RootDir "data"
if (-not (Test-Path $DataDir)) {
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
}
$BackupFile = Join-Path $DataDir "ipv6_backup.json"

function Test-Admin {
    $currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-PhysicalAdaptersIpv6State {
    $results = @()
    try {
        # Strictly physical adapters only (NEVER touch Tailscale, Wintun, Mihomo TUN, or virtual VPN adapters)
        $adapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne "Disabled" }
        foreach ($ad in $adapters) {
            $binding = Get-NetAdapterBinding -Name $ad.Name -ComponentID "ms_tcpip6" -ErrorAction SilentlyContinue
            $enabled = $false
            if ($binding) {
                $enabled = [bool]$binding.Enabled
            }
            $results += [PSCustomObject]@{
                Name = $ad.Name
                InterfaceDescription = $ad.InterfaceDescription
                Status = [string]$ad.Status
                Ipv6Enabled = $enabled
            }
        }
    } catch {
    }
    return $results
}

if ($Action -eq "check") {
    $adapters = @(Get-PhysicalAdaptersIpv6State)
    $enabledCount = @($adapters | Where-Object { $_.Ipv6Enabled -eq $true }).Count
    $totalCount = $adapters.Count
    $summary = [PSCustomObject]@{
        adapters = $adapters
        totalPhysicalCount = $totalCount
        enabledCount = $enabledCount
        allDisabled = ($totalCount -gt 0 -and $enabledCount -eq 0)
        hasBackup = (Test-Path $BackupFile)
    }
    $summary | ConvertTo-Json -Depth 4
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

if ($Action -eq "disable") {
    $before = @(Get-PhysicalAdaptersIpv6State)
    if (-not (Test-Path $BackupFile)) {
        $backupObj = [PSCustomObject]@{
            savedAt = (Get-Date).ToString("o")
            adapters = $before
        }
        $backupObj | ConvertTo-Json -Depth 4 | Set-Content -Path $BackupFile -Encoding UTF8
    }

    $changed = 0
    foreach ($ad in $before) {
        if ($ad.Ipv6Enabled -eq $true) {
            Disable-NetAdapterBinding -Name $ad.Name -ComponentID "ms_tcpip6" -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
            $changed++
        }
    }
    Write-Host "[CareyClash] Disabled IPv6 (ms_tcpip6) on $changed physical adapter(s). Virtual/Tailscale/TUN interfaces untouched." -ForegroundColor Green
    exit 0
}

if ($Action -eq "restore") {
    $restored = 0
    if (Test-Path $BackupFile) {
        $backup = Get-Content -Path $BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($backup -and $backup.adapters) {
            foreach ($ad in $backup.adapters) {
                if ($ad.Ipv6Enabled -eq $true) {
                    Enable-NetAdapterBinding -Name $ad.Name -ComponentID "ms_tcpip6" -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
                    $restored++
                }
            }
        }
        Remove-Item -Path $BackupFile -Force -ErrorAction SilentlyContinue
    } else {
        $current = @(Get-PhysicalAdaptersIpv6State)
        foreach ($ad in $current) {
            if ($ad.Ipv6Enabled -eq $false) {
                Enable-NetAdapterBinding -Name $ad.Name -ComponentID "ms_tcpip6" -Confirm:$false -ErrorAction SilentlyContinue | Out-Null
                $restored++
            }
        }
    }
    Write-Host "[CareyClash] Restored IPv6 (ms_tcpip6) on $restored physical adapter(s)." -ForegroundColor Green
    exit 0
}
