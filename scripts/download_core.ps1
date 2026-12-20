param(
    [string]$CoreDir = "",
    [string]$CustomZipUrl = ""
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

if ([string]::IsNullOrWhiteSpace($CoreDir)) {
    $CoreDir = Join-Path (Split-Path -Parent $PSScriptRoot) "core"
}

if (-not (Test-Path $CoreDir)) {
    New-Item -ItemType Directory -Path $CoreDir -Force | Out-Null
}

$TargetExe = Join-Path $CoreDir "mihomo.exe"
if (Test-Path $TargetExe) {
    Write-Host "[CareyClash] Mihomo core already exists: $TargetExe" -ForegroundColor Green
    exit 0
}

Write-Host "[CareyClash] Fetching latest MetaCubeX/mihomo Windows amd64 release..." -ForegroundColor Cyan

$downloadUrl = $CustomZipUrl
$versionTag = "latest"

if ([string]::IsNullOrWhiteSpace($downloadUrl)) {
    try {
        $headers = @{ "User-Agent" = "CareyClash-Installer" }
        $release = Invoke-RestMethod -Uri "https://api.github.com/repos/MetaCubeX/mihomo/releases/latest" -Headers $headers -TimeoutSec 20
        $versionTag = $release.tag_name
        $asset = $release.assets | Where-Object {
            $_.name -match "^mihomo-windows-amd64-compatible-v.*\.zip$"
        } | Select-Object -First 1
        if (-not $asset) {
            $asset = $release.assets | Where-Object {
                $_.name -match "^mihomo-windows-amd64-v.*\.zip$" -and $_.name -notmatch "go120"
            } | Select-Object -First 1
        }
        if ($asset) {
            $downloadUrl = $asset.browser_download_url
        }
    } catch {
        Write-Host "[CareyClash] Cannot reach GitHub API: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

if ([string]::IsNullOrWhiteSpace($downloadUrl)) {
    Write-Host "[CareyClash] Auto-download failed (GitHub may be unreachable without a proxy)." -ForegroundColor Red
    Write-Host "Please manually download mihomo-windows-amd64.zip, extract and rename the exe to mihomo.exe, and place it in:" -ForegroundColor Yellow
    Write-Host "  $CoreDir" -ForegroundColor White
    exit 1
}

$zipPath = Join-Path $env:TEMP "careyclash_mihomo.zip"
$extractDir = Join-Path $env:TEMP "careyclash_mihomo_extract"

try {
    Write-Host "[CareyClash] Downloading $versionTag ..." -ForegroundColor Gray
    Invoke-WebRequest -Uri $downloadUrl -OutFile $zipPath -TimeoutSec 60 -UseBasicParsing
} catch {
    Write-Host "[CareyClash] Download failed: $($_.Exception.Message)" -ForegroundColor Red
    Write-Host "Please manually place mihomo.exe into: $CoreDir" -ForegroundColor Yellow
    exit 1
}

if (Test-Path $extractDir) {
    Remove-Item -Path $extractDir -Recurse -Force
}
Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force

$exeFile = Get-ChildItem -Path $extractDir -Filter "*.exe" -Recurse | Select-Object -First 1
if (-not $exeFile) {
    Write-Host "[CareyClash] No .exe found inside downloaded zip." -ForegroundColor Red
    exit 1
}

Copy-Item -Path $exeFile.FullName -Destination $TargetExe -Force
Remove-Item -Path $zipPath -Force -ErrorAction SilentlyContinue
Remove-Item -Path $extractDir -Recurse -Force -ErrorAction SilentlyContinue

Write-Host "[CareyClash] Mihomo core ($versionTag) installed: $TargetExe" -ForegroundColor Green
exit 0
