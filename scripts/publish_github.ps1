$ErrorActionPreference = "Stop"
$RootDir = Split-Path -Parent $PSScriptRoot
Set-Location $RootDir

$RepoName = "xg2008/CareyClash"
$VersionTag = "v1.02"
$GitHost = "github.com"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host "  CareyClash Public $VersionTag -> GitHub ($RepoName)     " -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Host "[ERROR] git is not installed or not in PATH." -ForegroundColor Red
    exit 1
}

# Safety check: verify Models.cs has no hardcoded URLs and scan with local private rules if present
$modelsFile = Join-Path $RootDir "src\Shared\Models.cs"
if (Test-Path $modelsFile) {
    $mc = [System.IO.File]::ReadAllText($modelsFile, [System.Text.Encoding]::UTF8)
    if ($mc -match 'DefaultBuiltInSubUrl\s*=\s*"http' -or $mc -match 'DefaultGoogleSubUrl\s*=\s*"http') {
        Write-Host "[ERROR] Refusing to publish! Non-empty built-in subscription URL found in Models.cs" -ForegroundColor Red
        exit 1
    }
}

$localRulesPath = Join-Path (Split-Path -Parent $RootDir) "CareyClash\scripts\sync_public_rules.json"
if (Test-Path $localRulesPath) {
    $rulesObj = ([System.IO.File]::ReadAllText($localRulesPath, [System.Text.Encoding]::UTF8)) | ConvertFrom-Json
    foreach ($f in (Get-ChildItem -Path $RootDir -Include "*.cs","*.ps1","*.md" -Recurse)) {
        $c = [System.IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
        foreach ($kw in $rulesObj.forbidden) {
            if ($c.Contains([string]$kw)) {
                Write-Host "[ERROR] Refusing to publish! Private credential found in $($f.FullName)" -ForegroundColor Red
                exit 1
            }
        }
    }
}

if (-not (Test-Path (Join-Path $RootDir ".git"))) {
    git init
    git branch -M main
}

# Ensure Git author identity exists locally so commit never fails on fresh Windows machines
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"
$gitUser = (git config user.name 2>$null)
$gitEmail = (git config user.email 2>$null)
if ([string]::IsNullOrWhiteSpace($gitUser)) {
    git config user.name "xg2008"
    Write-Host "[INFO] Set local git user.name = xg2008" -ForegroundColor Yellow
}
if ([string]::IsNullOrWhiteSpace($gitEmail)) {
    git config user.email "xg2008@users.noreply.github.com"
    Write-Host "[INFO] Set local git user.email = xg2008@users.noreply.github.com" -ForegroundColor Yellow
}

git add -A
$status = git status --porcelain
if (-not [string]::IsNullOrWhiteSpace($status)) {
    git commit -m "Release CareyClash Open-Source $VersionTag"
    if ($LASTEXITCODE -ne 0) {
        Write-Host "[ERROR] git commit failed." -ForegroundColor Red
        exit 1
    }
} else {
    Write-Host "[INFO] Working tree clean, continuing tag & push..." -ForegroundColor Yellow
}

$hasOrigin = $false
$originUrl = (git remote get-url origin 2>$null)
if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($originUrl)) { $hasOrigin = $true }

$remoteUri = "https://" + $GitHost + "/" + $RepoName + ".git"
if (-not $hasOrigin) {
    if (Get-Command gh -ErrorAction SilentlyContinue) {
        Write-Host "[1/3] Ensuring public GitHub repo $RepoName via gh CLI ..." -ForegroundColor Yellow
        cmd /c "gh repo view $RepoName >nul 2>&1"
        if ($LASTEXITCODE -ne 0) {
            Write-Host "[INFO] Repo $RepoName does not exist yet, creating public repo ..." -ForegroundColor Yellow
            gh repo create $RepoName --public --description "CareyClash - Windows dual-channel proxy client powered by Mihomo" --source=. --remote=origin
            if ($LASTEXITCODE -ne 0) {
                Write-Host "[ERROR] Failed to create repo $RepoName via gh CLI." -ForegroundColor Red
                exit 1
            }
        } else {
            git remote add origin $remoteUri
        }
    } else {
        git remote add origin $remoteUri
    }
}

Write-Host "[2/3] Pushing main branch and tag $VersionTag ..." -ForegroundColor Yellow
git push -u origin main
if ($LASTEXITCODE -ne 0) {
    Write-Host "[ERROR] git push origin main failed." -ForegroundColor Red
    exit 1
}
git tag -f $VersionTag
git push -f origin $VersionTag
if ($LASTEXITCODE -ne 0) {
    Write-Host "[ERROR] git push tag $VersionTag failed." -ForegroundColor Red
    exit 1
}

# Upload built EXE installer to GitHub Release if present and gh CLI is available
$exePath = Join-Path $RootDir "release\CareyClash_OpenSource_v1.02_Setup.exe"
if ((Test-Path $exePath) -and (Get-Command gh -ErrorAction SilentlyContinue)) {
    Write-Host "[3/3] Publishing GitHub Release $VersionTag with installer EXE ..." -ForegroundColor Yellow
    cmd /c "gh release view $VersionTag --repo $RepoName >nul 2>&1"
    if ($LASTEXITCODE -eq 0) {
        gh release upload $VersionTag $exePath --repo $RepoName --clobber
    } else {
        gh release create $VersionTag $exePath --repo $RepoName --title "CareyClash $VersionTag (Open-Source)" --notes "Windows dual-channel proxy client powered by Mihomo (MetaCubeX). Single-file Apple-style installer with bundled Mihomo core."
    }
}
$ErrorActionPreference = $prevEap

Write-Host ""
Write-Host "[OK] CareyClash Public $VersionTag uploaded to https://github.com/$RepoName" -ForegroundColor Green
exit 0
