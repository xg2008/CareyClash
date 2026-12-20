param(
    [ValidateSet("disable", "restore")]
    [string]$Action = "disable"
)

$ErrorActionPreference = "SilentlyContinue"

function Set-ChromiumDohPolicy([string]$regPath, [string]$action) {
    if ($action -eq "disable") {
        if (-not (Test-Path $regPath)) { New-Item -Path $regPath -Force | Out-Null }
        Set-ItemProperty -Path $regPath -Name "DnsOverHttpsMode" -Value "off" -Type String -Force
    } else {
        if (Test-Path $regPath) {
            Remove-ItemProperty -Path $regPath -Name "DnsOverHttpsMode" -ErrorAction SilentlyContinue
        }
    }
}

$chromiumPolicies = @(
    "HKLM:\SOFTWARE\Policies\Google\Chrome",
    "HKLM:\SOFTWARE\Policies\Microsoft\Edge",
    "HKLM:\SOFTWARE\Policies\BraveSoftware\Brave",
    "HKLM:\SOFTWARE\Policies\Vivaldi",
    "HKLM:\SOFTWARE\Policies\Opera Software"
)

foreach ($p in $chromiumPolicies) {
    Set-ChromiumDohPolicy $p $Action
}

# Firefox enterprise policy for DNSOverHTTPS
$ffPath = "HKLM:\SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS"
if ($Action -eq "disable") {
    if (-not (Test-Path $ffPath)) { New-Item -Path $ffPath -Force | Out-Null }
    Set-ItemProperty -Path $ffPath -Name "Enabled" -Value 0 -Type DWord -Force
    Set-ItemProperty -Path $ffPath -Name "Locked" -Value 1 -Type DWord -Force
} else {
    if (Test-Path $ffPath) {
        Remove-Item -Path $ffPath -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($Action -eq "disable") {
    Write-Host "[OK] Disabled Secure DNS (DoH) via official browser policies (Chrome/Edge/Brave/Firefox). Restart open browsers once to apply." -ForegroundColor Green
} else {
    Write-Host "[OK] Restored default browser Secure DNS (DoH) policies." -ForegroundColor Green
}
exit 0
