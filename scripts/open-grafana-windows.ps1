# Grafana MAC mobility — uses unified lab-port-forwards manager.
param(
    [int]$Port = 3000
)

$ErrorActionPreference = "Stop"
$Manager = Join-Path $PSScriptRoot "lab-port-forwards.ps1"

if (-not (Test-Path $Manager)) {
    throw "Missing $Manager"
}

# Optional: override port in local config; ensure grafana forward is up.
& $Manager ensure -Ids grafana
& $Manager open grafana

Write-Host ""
Write-Host "MAC variable: WSL ./scripts/run-on-wsl.sh spoof-status  (paste NCP MAC into Grafana)."
Write-Host "All forwards:  .\scripts\lab-port-forwards.ps1 status"
Write-Host "Auto-repair:   .\scripts\lab-port-forwards.ps1 watch-bg"
Write-Host ""
