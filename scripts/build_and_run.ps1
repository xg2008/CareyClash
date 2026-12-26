$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
Set-Location $RootDir

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  CareyClash OpenSource v1.04 Build & Launch (Zero-Leak Dual-Channel) " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host ""

Get-Process -Name "CareyClash" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 300

$fwDir = Join-Path $env:SystemRoot "Microsoft.NET\Framework64\v4.0.30319"
if (-not (Test-Path (Join-Path $fwDir "csc.exe"))) {
    $fwDir = Join-Path $env:SystemRoot "Microsoft.NET\Framework\v4.0.30319"
}
$csc = Join-Path $fwDir "csc.exe"
$wpfDir = Join-Path $fwDir "WPF"

if (-not (Test-Path $csc)) {
    Write-Host "[ERROR] .NET Framework 4.x compiler (csc.exe) not found." -ForegroundColor Red
    exit 1
}

New-Item -ItemType Directory -Path (Join-Path $RootDir "data") -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $RootDir "core") -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $RootDir "assets") -Force | Out-Null

Write-Host "[0/3] Generating CareyClash calligraphy C icon ..." -ForegroundColor Yellow
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $RootDir "scripts\generate_icon.ps1")
$iconFile = Join-Path $RootDir "assets\careyclash.ico"
$iconArg = ""
if (Test-Path $iconFile) {
    $iconArg = "/win32icon:$iconFile"
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$svcWasRunning = $false
$svcRunning = $false
$svc = Get-Service -Name "CareyClashService" -ErrorAction SilentlyContinue
if ($svc -and $svc.Status -eq "Running") {
    $svcRunning = $true
    if ($isAdmin) {
        Write-Host "[1/3] Stopping CareyClashService to update v1.04 binary ..." -ForegroundColor Yellow
        Stop-Service -Name "CareyClashService" -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 800
        $svc = Get-Service -Name "CareyClashService" -ErrorAction SilentlyContinue
        if (-not $svc -or $svc.Status -ne "Running") {
            $svcRunning = $false
            $svcWasRunning = $true
        }
    }
}

if (-not $svcRunning) {
    Write-Host "[1/3] Compiling CareyClashService.exe ..." -ForegroundColor Yellow
    & $csc /nologo /codepage:65001 /optimize+ /target:exe /out:"CareyClashService.exe" `
        /r:System.dll /r:System.Core.dll /r:System.ServiceProcess.dll /r:System.Web.Extensions.dll `
        "src\Shared\Models.cs" "src\Shared\TrafficStore.cs" "src\Shared\ConfigBuilder.cs" "src\Service\CareyClashService.cs"

    if ($LASTEXITCODE -ne 0) {
        Write-Host "[ERROR] Failed to compile CareyClashService.exe" -ForegroundColor Red
        exit 1
    }
    Write-Host "[OK] CareyClashService.exe compiled." -ForegroundColor Green
    if ($svcWasRunning) {
        Write-Host "[1/3] Restarting CareyClashService ..." -ForegroundColor Yellow
        Start-Service -Name "CareyClashService" -ErrorAction SilentlyContinue
        Write-Host "[OK] CareyClashService restarted with v1.04 binary." -ForegroundColor Green
    }
} else {
    Write-Host "[WARN] CareyClashService is running; right-click bat -> Run as Administrator to update service binary." -ForegroundColor Yellow
}

Write-Host "[2/3] Compiling CareyClash.exe (WPF v1.04 Dual-Channel UI) ..." -ForegroundColor Yellow
$appArgs = @(
    "/nologo", "/codepage:65001", "/optimize+", "/target:winexe", "/out:CareyClash.exe",
    "/r:System.dll", "/r:System.Core.dll", "/r:System.Drawing.dll", "/r:System.Windows.Forms.dll", "/r:System.Web.Extensions.dll",
    "/r:System.Xaml.dll",
    "/r:$wpfDir\PresentationFramework.dll",
    "/r:$wpfDir\PresentationCore.dll",
    "/r:$wpfDir\WindowsBase.dll",
    "src\Shared\Models.cs", "src\Shared\I18n.cs", "src\Shared\TrafficStore.cs", "src\Shared\ConfigBuilder.cs",
    "src\App\DeskGlass.cs", "src\App\GlassBlur.cs", "src\App\PanelWindow.cs",
    "src\App\CoreClient.cs", "src\App\FeatureWindows.cs", "src\App\Program.cs", "src\App\MainWindow.cs"
)
$appArgs += @("/r:System.Runtime.WindowsRuntime.dll", "/r:System.Runtime.InteropServices.WindowsRuntime.dll",
    "/r:System.Numerics.dll", "/r:System.Numerics.Vectors.dll", "/r:System.Runtime.dll")
foreach ($namespace in @("UI", "Foundation", "Graphics", "System")) {
    $appArgs += "/r:$env:SystemRoot\System32\WinMetadata\Windows.$namespace.winmd"
}
$logoPng = Join-Path $RootDir "assets\careyclash_logo.png"
if (Test-Path $logoPng) {
    $appArgs = @("/resource:$logoPng,careyclash_logo.png") + $appArgs
}
if (-not [string]::IsNullOrWhiteSpace($iconArg)) {
    $appArgs = @($iconArg) + $appArgs
}
& $csc @appArgs

if ($LASTEXITCODE -ne 0) {
    Write-Host "[ERROR] Failed to compile CareyClash.exe" -ForegroundColor Red
    exit 1
}
Write-Host "[OK] CareyClash.exe v1.04 compiled." -ForegroundColor Green

$coreExe = Join-Path $RootDir "core\mihomo.exe"
if (-not (Test-Path $coreExe)) {
    Write-Host "[3/3] Downloading Mihomo (Clash Meta) core ..." -ForegroundColor Yellow
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $RootDir "scripts\download_core.ps1")
} else {
    Write-Host "[3/3] Mihomo core is ready." -ForegroundColor Green
}

Write-Host ""
Write-Host "[LAUNCH] Starting CareyClash.exe ..." -ForegroundColor Cyan
Start-Process -FilePath (Join-Path $RootDir "CareyClash.exe") -WorkingDirectory $RootDir
exit 0
