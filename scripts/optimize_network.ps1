param(
    [ValidateSet("check", "apply", "apply-server", "restore")]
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

function Get-PowerCfgAcMinutes([string]$subGroupGuid, [string]$settingGuid, [int]$defaultMin) {
    try {
        $out = & powercfg.exe /q SCHEME_CURRENT $subGroupGuid $settingGuid 2>$null
        foreach ($line in $out) {
            if ($line -match "0x([0-9a-fA-F]+)" -and ($line -match "AC" -or $line -match "交流")) {
                $secs = [Convert]::ToInt32($matches[1], 16)
                return [int][Math]::Round($secs / 60.0)
            }
        }
    } catch {
    }
    return $defaultMin
}

function Get-CurrentPowerTimeouts {
    return [PSCustomObject]@{
        standbyAcMin   = Get-PowerCfgAcMinutes "238c9fa8-0aad-41ed-83f4-97be242c8f20" "29f6c1db-86da-48c5-9fdb-f2b67b1f44da" 30
        hibernateAcMin = Get-PowerCfgAcMinutes "238c9fa8-0aad-41ed-83f4-97be242c8f20" "9d7815a6-7ee4-497e-8888-515a05f02364" 0
        diskAcMin      = Get-PowerCfgAcMinutes "0012ee47-9041-4b5d-9b77-535fba8b1442" "6738e2c4-e8a5-4a42-b16a-e040e769756e" 20
        monitorAcMin   = Get-PowerCfgAcMinutes "7516b95f-f776-4464-8c53-06167f40cc99" "3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e" 15
    }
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

if ($Action -eq "apply" -or $Action -eq "apply-server") {
    $before = Get-PhysicalAdaptersPowerState
    if (-not (Test-Path $BackupFile)) {
        $backupObj = [PSCustomObject]@{
            savedAt = (Get-Date).ToString("o")
            adapters = $before
            powerTimeouts = Get-CurrentPowerTimeouts
            serverModeApplied = ($Action -eq "apply-server")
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

    if ($Action -eq "apply-server") {
        & powercfg.exe /change standby-timeout-ac 0 | Out-Null
        & powercfg.exe /change hibernate-timeout-ac 0 | Out-Null
        & powercfg.exe /change disk-timeout-ac 0 | Out-Null
        & powercfg.exe /change monitor-timeout-ac 10 | Out-Null
        Write-Host "[CareyClash] Applied 7x24 Server Always-On mode (disabled sleep/hibernate/disk-off on AC, monitor 10m, optimized $changed physical adapter(s))." -ForegroundColor Green
        exit 0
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
    if ($backup.powerTimeouts) {
        try {
            & powercfg.exe /change standby-timeout-ac ([int]$backup.powerTimeouts.standbyAcMin) | Out-Null
            & powercfg.exe /change hibernate-timeout-ac ([int]$backup.powerTimeouts.hibernateAcMin) | Out-Null
            & powercfg.exe /change disk-timeout-ac ([int]$backup.powerTimeouts.diskAcMin) | Out-Null
            & powercfg.exe /change monitor-timeout-ac ([int]$backup.powerTimeouts.monitorAcMin) | Out-Null
        } catch {
        }
    }
    Remove-Item -Path $BackupFile -Force -ErrorAction SilentlyContinue
    Write-Host "[CareyClash] Restored $restored physical network adapter(s) and power settings." -ForegroundColor Green
    exit 0
}
