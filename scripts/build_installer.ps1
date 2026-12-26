param(
    [switch]$NoDesktopCopy
)

$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
Set-Location $RootDir

$Edition = "OpenSource"
$Version = "v1.04"
$SetupName = "CareyClash_${Edition}_${Version}_Setup.exe"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  Building Apple-Style Single-File EXE Installer          " -ForegroundColor Cyan
Write-Host "  Output: release\$SetupName                              " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

$fwDir = Join-Path $env:SystemRoot "Microsoft.NET\Framework64\v4.0.30319"
if (-not (Test-Path (Join-Path $fwDir "csc.exe"))) {
    $fwDir = Join-Path $env:SystemRoot "Microsoft.NET\Framework\v4.0.30319"
}
$csc = Join-Path $fwDir "csc.exe"
$wpfDir = Join-Path $fwDir "WPF"

# 1. Generate icon & compile latest binaries without disrupting live running service
Write-Host "[1/4] Generating calligraphy C icon & compiling latest binaries ..." -ForegroundColor Yellow
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $RootDir "scripts\generate_icon.ps1")
$iconFile = Join-Path $RootDir "assets\careyclash.ico"

$stageDir = Join-Path $RootDir ("release\stage-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $stageDir -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $stageDir "assets") -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $stageDir "core") -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $stageDir "scripts") -Force | Out-Null

# Compile CareyClashService.exe into stageDir (never touches running service!)
& $csc /nologo /codepage:65001 /optimize+ /target:exe /out:"$stageDir\CareyClashService.exe" `
    /r:System.dll /r:System.Core.dll /r:System.ServiceProcess.dll /r:System.Web.Extensions.dll `
    "src\Shared\Models.cs" "src\Shared\TrafficStore.cs" "src\Shared\ConfigBuilder.cs" "src\Service\CareyClashService.cs"
if ($LASTEXITCODE -ne 0) { Write-Host "[ERROR] Failed to compile CareyClashService.exe" -ForegroundColor Red; exit 1 }

# Compile CareyClash.exe into stageDir
$appArgs = @(
    "/nologo", "/codepage:65001", "/optimize+", "/target:winexe", "/out:$stageDir\CareyClash.exe",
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
if (Test-Path $logoPng) { $appArgs = @("/resource:$logoPng,careyclash_logo.png") + $appArgs }
if (Test-Path $iconFile) { $appArgs = @("/win32icon:$iconFile") + $appArgs }
& $csc @appArgs
if ($LASTEXITCODE -ne 0) { Write-Host "[ERROR] Failed to compile CareyClash.exe" -ForegroundColor Red; exit 1 }

# 2. Gather payload assets (icon, mihomo core, helper scripts)
Write-Host "[2/4] Packaging runtime payload into CareyClashPayload.zip ..." -ForegroundColor Yellow
if (Test-Path $iconFile) { Copy-Item $iconFile (Join-Path $stageDir "assets\careyclash.ico") -Force }
if (Test-Path $logoPng) { Copy-Item $logoPng (Join-Path $stageDir "assets\careyclash_logo.png") -Force }

$coreExe = Join-Path $RootDir "core\mihomo.exe"
if (-not (Test-Path $coreExe)) {
    $fallbackCandidates = @(
        (Join-Path (Split-Path -Parent $RootDir) "CareyClash\core\mihomo.exe"),
        (Join-Path $env:ProgramFiles "CareyClash\core\mihomo.exe")
    )
    foreach ($cand in $fallbackCandidates) {
        if (Test-Path $cand) {
            New-Item -ItemType Directory -Path (Join-Path $RootDir "core") -Force | Out-Null
            Copy-Item $cand $coreExe -Force
            Write-Host "[OK] Reused local mihomo.exe from $cand" -ForegroundColor Green
            break
        }
    }
}
if (-not (Test-Path $coreExe)) {
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $RootDir "scripts\download_core.ps1")
}
if (-not (Test-Path $coreExe)) {
    Write-Host "[ERROR] core\mihomo.exe not found! Refusing to build incomplete installer." -ForegroundColor Red
    exit 1
}
Copy-Item $coreExe (Join-Path $stageDir "core\mihomo.exe") -Force

foreach ($sc in @("install_service.ps1", "optimize_network.ps1", "disable_browser_doh.ps1", "download_core.ps1", "killswitch_fw.ps1", "disable_ipv6.ps1")) {
    $srcSc = Join-Path $RootDir "scripts\$sc"
    if (Test-Path $srcSc) { Copy-Item $srcSc (Join-Path $stageDir "scripts\$sc") -Force }
}

# Bundle geoip.metadb / Country.mmdb if present so fresh installs never stall 8+ seconds downloading geoip on first boot
$stageData = Join-Path $stageDir "data"
foreach ($geoFile in @("geoip.metadb", "Country.mmdb")) {
    $geoCandidates = @(
        (Join-Path $RootDir ("data\" + $geoFile)),
        (Join-Path (Split-Path -Parent $RootDir) ("CareyClash\data\" + $geoFile)),
        (Join-Path $env:ProgramFiles ("CareyClash\data\" + $geoFile))
    )
    foreach ($geoSrc in $geoCandidates) {
        if (Test-Path $geoSrc) {
            if (-not (Test-Path $stageData)) { New-Item -ItemType Directory -Path $stageData -Force | Out-Null }
            Copy-Item $geoSrc (Join-Path $stageData $geoFile) -Force
            Write-Host "[OK] Bundled $geoFile into installer payload (from $geoSrc)." -ForegroundColor Green
            break
        }
    }
}

$zipPath = Join-Path $RootDir "release\CareyClashPayload.zip"
if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory($stageDir, $zipPath, [System.IO.Compression.CompressionLevel]::Optimal, $false)

# 3. Compile single-file Apple-style WPF Setup EXE
Write-Host "[3/4] Compiling single-file Apple-style installer EXE ..." -ForegroundColor Yellow
$outExe = Join-Path $RootDir "release\$SetupName"
$manifestPath = Join-Path $RootDir "src\Installer\app.manifest"
$instArgs = @(
    "/nologo", "/codepage:65001", "/optimize+", "/target:winexe", "/out:$outExe",
    "/win32manifest:$manifestPath",
    "/resource:$zipPath,CareyClashPayload.zip",
    "/r:System.dll", "/r:System.Core.dll", "/r:System.Windows.Forms.dll", "/r:System.Xaml.dll",
    "/r:System.IO.Compression.dll", "/r:System.IO.Compression.FileSystem.dll",
    "/r:$wpfDir\PresentationFramework.dll",
    "/r:$wpfDir\PresentationCore.dll",
    "/r:$wpfDir\WindowsBase.dll",
    "src\Installer\CareyClashInstaller.cs"
)
if (Test-Path $iconFile) { $instArgs = @("/win32icon:$iconFile") + $instArgs }
& $csc @instArgs
if ($LASTEXITCODE -ne 0) { Write-Host "[ERROR] Failed to compile Setup EXE" -ForegroundColor Red; exit 1 }

foreach ($exe in "CareyClash.exe","CareyClashService.exe") {
    Copy-Item -LiteralPath (Join-Path $stageDir $exe) -Destination (Join-Path $RootDir "release") -Force
}
# Cleanup temp staging
if ((Split-Path -Parent (Resolve-Path -LiteralPath $stageDir).Path) -ne (Join-Path $RootDir "release")) { throw "Unexpected staging path" }
Remove-Item -LiteralPath $stageDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item $zipPath -Force -ErrorAction SilentlyContinue

# 4. Copy to Desktop for instant access (unless -NoDesktopCopy is passed)
$sizeMb = [Math]::Round((Get-Item $outExe).Length / 1MB, 2)
Write-Host ""
Write-Host "[4/4] DONE! Single-file Apple-style installer built ($sizeMb MB):" -ForegroundColor Green
Write-Host "  - $outExe" -ForegroundColor Cyan
if (-not $NoDesktopCopy) {
    $desktopOut = Join-Path (Split-Path -Parent $RootDir) $SetupName
    Copy-Item $outExe $desktopOut -Force
    Write-Host "  - $desktopOut" -ForegroundColor Cyan
}
exit 0
