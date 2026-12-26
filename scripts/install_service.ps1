param(
    [ValidateSet("install", "uninstall", "status", "restart")]
    [string]$Action = "install"
)

$ErrorActionPreference = "Stop"
$ServiceName = "CareyClashService"
$DisplayName = "CareyClash Core Daemon"
$RootDir = Split-Path -Parent $PSScriptRoot
$ServiceExe = Join-Path $RootDir "CareyClashService.exe"

function Test-Admin {
    $currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if ($Action -eq "status") {
    $svc = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if ($svc) {
        Write-Output "INSTALLED:$($svc.Status)"
    } else {
        Write-Output "NOT_INSTALLED"
    }
    exit 0
}

if (-not (Test-Admin)) {
    Write-Host "[CareyClash] Requesting Administrator privileges..." -ForegroundColor Yellow
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "powershell.exe"
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Action $Action"
    $psi.Verb = "runas"
    $psi.UseShellExecute = $true
    $proc = [System.Diagnostics.Process]::Start($psi)
    $proc.WaitForExit()
    exit $proc.ExitCode
}

if ($Action -eq "install") {
    if (-not (Test-Path $ServiceExe)) {
        Write-Error "Missing $ServiceExe. Run build script first."
        exit 1
    }

    $existing = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if ($existing) {
        if ($existing.Status -ne "Stopped") {
            Stop-Service -Name $ServiceName -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
        }
        & sc.exe delete $ServiceName | Out-Null
        Start-Sleep -Seconds 1
    }

    & sc.exe create $ServiceName binPath= "`"$ServiceExe`"" start= auto depend= Tcpip/NlaSvc DisplayName= "`"$DisplayName`"" | Out-Null
    & sc.exe description $ServiceName "CareyClash Core Daemon: manages Mihomo core, Wintun TUN mode, sovereignty guard, and wake-from-sleep auto-healing." | Out-Null
    & sc.exe failure $ServiceName reset= 86400 actions= restart/1000/restart/2000/restart/5000 | Out-Null

    $dataDir = Join-Path $RootDir "data"
    if (-not (Test-Path $dataDir)) { New-Item -ItemType Directory -Path $dataDir -Force | Out-Null }
    & icacls.exe $dataDir /grant "*S-1-5-32-545:(OI)(CI)M" /T /C /Q | Out-Null

    Start-Service -Name $ServiceName
    Start-Sleep -Seconds 2
    & icacls.exe $dataDir /grant "*S-1-5-32-545:(OI)(CI)M" /T /C /Q | Out-Null
    Write-Host "[CareyClash] Service $ServiceName installed and started." -ForegroundColor Green
    exit 0
}

if ($Action -eq "restart") {
    $existing = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if ($existing) {
        Restart-Service -Name $ServiceName -Force
        Write-Host "[CareyClash] Service $ServiceName restarted." -ForegroundColor Green
    } else {
        Write-Error "Service is not installed."
        exit 1
    }
    exit 0
}

if ($Action -eq "uninstall") {
    $existing = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if ($existing) {
        if ($existing.Status -ne "Stopped") {
            Stop-Service -Name $ServiceName -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
        }
        & sc.exe delete $ServiceName | Out-Null
        Write-Host "[CareyClash] Service $ServiceName uninstalled." -ForegroundColor Green
    } else {
        Write-Host "[CareyClash] Service is not installed." -ForegroundColor Gray
    }
    exit 0
}
