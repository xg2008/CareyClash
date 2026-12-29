param(
    [ValidateSet("install", "uninstall", "status", "restart")]
    [string]$Action = "install", [switch]$PreserveCore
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
    if ($PreserveCore) { $psi.Arguments += " -PreserveCore" }
    $proc = [System.Diagnostics.Process]::Start($psi)
    $proc.WaitForExit()
    exit $proc.ExitCode
}

if ($Action -eq "install") {
    if (-not (Test-Path $ServiceExe)) {
        Write-Error "Missing $ServiceExe. Run build script first."
        exit 1
    }

    $user = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $key = Join-Path $RootDir "desktop-key"
    if (!(Test-Path $key)) {
        $random = New-Object byte[] 32
        $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
        $rng.GetBytes($random)
        $rng.Dispose()
        [IO.File]::WriteAllText($key, [BitConverter]::ToString($random).Replace("-","").ToLowerInvariant())
        & icacls.exe $key /inheritance:r /grant:r "*S-1-5-18:F" "*S-1-5-32-544:F" "*$($user):R" | Out-Null
        if ($LASTEXITCODE) { throw "Cannot protect desktop key" }
    }
    $existing = Get-Service -Name $ServiceName -ErrorAction SilentlyContinue
    if ($existing) {
        $old = (Get-CimInstance Win32_Service -Filter "Name='CareyClashService'").PathName.Trim('"')
        if ($old -ne $ServiceExe) { throw "Use Setup to upgrade the registered installation" }
        if ($existing.Status -ne "Stopped") {
            if ($PreserveCore) {
                $headers = @{Authorization="Bearer "+[IO.File]::ReadAllText($key).Trim()}
                $handoff = Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:29091/prepare_upgrade" -Headers $headers -TimeoutSec 5
                if (!$handoff.ok) { throw "Handoff unavailable" }
            }
            Stop-Service -Name $ServiceName
        }
    } else {
        & sc.exe create $ServiceName binPath= "\`"$ServiceExe\`"" start= auto depend= Tcpip/NlaSvc DisplayName= "\`"$DisplayName\`"" | Out-Null
        if ($LASTEXITCODE) { throw "Cannot register service" }
    }
    & sc.exe description $ServiceName "CareyClash Core Daemon: manages Mihomo core, Wintun TUN mode, sovereignty guard, and wake-from-sleep auto-healing." | Out-Null
    & sc.exe failure $ServiceName reset= 86400 actions= restart/1000/restart/2000/restart/5000 | Out-Null

    $dataDir = Join-Path $RootDir "data"
    if (-not (Test-Path $dataDir)) { New-Item -ItemType Directory -Path $dataDir -Force | Out-Null }
    & icacls.exe $dataDir /inheritance:r /grant:r "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F" "*$($user):(OI)(CI)M" /Q | Out-Null
    if ($LASTEXITCODE) { throw "Data access control failed" }
    & icacls.exe $dataDir /remove:g "*S-1-5-32-545" /T /C /Q | Out-Null
    if ($LASTEXITCODE) { throw "Cannot remove legacy grants" }

    Start-Service -Name $ServiceName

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
