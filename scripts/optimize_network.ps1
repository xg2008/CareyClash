param(
    [ValidateSet("check", "apply", "restore")]
    [string]$Action = "check",
    [switch]$DisableAcSleep
)

$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
$DataDir = Join-Path $RootDir "data"
if (-not (Test-Path $DataDir)) {
    New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
}
$BackupFile = Join-Path $DataDir "network_power_backup.json"

function Test-Admin {
    $currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-PhysicalAdaptersPowerState {
    $results = @()
    try {
        $adapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne "Disabled" }
        foreach ($ad in $adapters) {
            $pnpId = $ad.PnPDeviceID
            $pm = Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue |
                Where-Object { $_.InstanceName -like "$pnpId*" } | Select-Object -First 1
            $allowTurnOff = $null
            if ($pm) {
                $allowTurnOff = [bool]$pm.Enable
            }
            $results += [PSCustomObject]@{
                Name = $ad.Name
                InterfaceDescription = $ad.InterfaceDescription
                PnPDeviceID = $pnpId
                Status = [string]$ad.Status
                AllowComputerToTurnOff = $allowTurnOff
            }
        }
    } catch {
    }
    return $results
}

if ($Action -eq "check") {
    $adapters = Get-PhysicalAdaptersPowerState
    $needsOpt = ($adapters | Where-Object { $_.AllowComputerToTurnOff -eq $true }).Count
    $hasBackup = Test-Path $BackupFile
    $summary = [PSCustomObject]@{
        adapters = $adapters
        needsOptimizationCount = $needsOpt
        hasBackup = $hasBackup
    }
    $summary | ConvertTo-Json -Depth 4
    exit 0
}

if (-not (Test-Admin)) {
    $extra = ""
    if ($DisableAcSleep) { $extra = " -DisableAcSleep" }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "powershell.exe"
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Action $Action$extra"
    $psi.Verb = "runas"
    $psi.UseShellExecute = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $proc.WaitForExit()
    exit $proc.ExitCode
}

if ($Action -eq "apply") {
    $before = Get-PhysicalAdaptersPowerState
    if (-not (Test-Path $BackupFile)) {
        $backupObj = [PSCustomObject]@{
            savedAt = (Get-Date).ToString("o")
            adapters = $before
        }
        $backupObj | ConvertTo-Json -Depth 4 | Set-Content -Path $BackupFile -Encoding UTF8
    }

    $changed = 0
    foreach ($ad in $before) {
        if ($ad.AllowComputerToTurnOff -eq $true) {
            $pm = Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue |
                Where-Object { $_.InstanceName -like "$($ad.PnPDeviceID)*" } | Select-Object -First 1
            if ($pm) {
                $pm.Enable = $false
                Set-CimInstance -InputObject $pm | Out-Null
                $changed++
            }
        }
    }

    if ($DisableAcSleep) {
        & powercfg.exe /change standby-timeout-ac 0 | Out-Null
    }

    Write-Host "[CareyClash] Optimized $changed physical network adapter(s). Original state backed up." -ForegroundColor Green
    exit 0
}

if ($Action -eq "restore") {
    if (-not (Test-Path $BackupFile)) {
        Write-Host "[CareyClash] No backup file found." -ForegroundColor Yellow
        exit 0
    }
    $backup = Get-Content -Path $BackupFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $restored = 0
    foreach ($ad in $backup.adapters) {
        if ($null -ne $ad.AllowComputerToTurnOff) {
            $pm = Get-CimInstance -Namespace root\wmi -ClassName MSPower_DeviceEnable -ErrorAction SilentlyContinue |
                Where-Object { $_.InstanceName -like "$($ad.PnPDeviceID)*" } | Select-Object -First 1
            if ($pm) {
                $pm.Enable = [bool]$ad.AllowComputerToTurnOff
                Set-CimInstance -InputObject $pm | Out-Null
                $restored++
            }
        }
    }
    Remove-Item -Path $BackupFile -Force -ErrorAction SilentlyContinue
    Write-Host "[CareyClash] Restored $restored physical network adapter(s)." -ForegroundColor Green
    exit 0
}
