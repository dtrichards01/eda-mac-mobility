# InfluxDB UI — uses the unified lab-port-forwards manager.
param(
    [int]$Port = 8086
)

$ErrorActionPreference = "Stop"
$Manager = Join-Path $PSScriptRoot "lab-port-forwards.ps1"

if (-not (Test-Path $Manager)) {
    throw "Missing $Manager"
}

& $Manager ensure -Ids influxdb
& $Manager open influxdb

Write-Host ""
Write-Host "URL:           http://127.0.0.1:$Port"
Write-Host "Organization:  eda"
Write-Host "User:          admin"
Write-Host "Password:      eda-lab-influx"
Write-Host "Bucket:        mac-mobility"
Write-Host "Measurement:   namespace_clienttables_networks"
Write-Host "Fields:        normalized_node, normalized_interface"
Write-Host "All forwards:  .\scripts\lab-port-forwards.ps1 status"
Write-Host "Auto-repair:   .\scripts\lab-port-forwards.ps1 watch-bg"
Write-Host ""
