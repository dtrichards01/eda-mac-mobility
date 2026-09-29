# MAC attachment history viewer — starts server in WSL (kubectl + Python live there).
param(
    [string]$Mac = "",
    [string]$Ip = "",
    [int]$Port = 8765
)

$ErrorActionPreference = "Stop"
$Repo = "C:\Users\darrenri\Projects\eda-mac-mobility"
$WslRepo = "/mnt/c/Users/darrenri/Projects/eda-mac-mobility"

function Test-ServerReady {
    try {
        $r = Invoke-WebRequest -Uri "http://127.0.0.1:$Port/api/health" -UseBasicParsing -TimeoutSec 2
        return $r.StatusCode -eq 200
    } catch { return $false }
}

$macArg = $Mac.Replace("'", "'\''")
$ipArg = $Ip.Replace("'", "'\''")
$wslCmd = @"
export EDA_MAC_MOBILITY_ROOT='$WslRepo'
export MAC_HISTORY_PORT='$Port'
export KUBECTL_CONTEXT='kind-eda-demo-wsl2'
export FABRIC_NS='clab-3-tier-leaf-spine-dcgw'
sed 's/\r$//' '$WslRepo/scripts/open-mac-history.sh' | bash -s '$macArg' '$ipArg'
"@

if (-not (Test-ServerReady)) {
    Write-Host "Starting MAC history viewer in WSL on port $Port ..."
    wsl -d Containerlab bash -lc $wslCmd
    $ready = $false
    foreach ($i in 1..20) {
        Start-Sleep -Seconds 1
        if (Test-ServerReady) { $ready = $true; break }
    }
    if (-not $ready) {
        Write-Host "ERROR: server not ready on http://127.0.0.1:$Port/api/health"
        Write-Host "Check WSL log: wsl -d Containerlab cat /tmp/eda-mac-mobility-history.log"
        exit 1
    }
} else {
    Write-Host "MAC history viewer already running on port $Port"
}

$Url = "http://127.0.0.1:$Port/"
$qs = @()
if ($Mac) { $qs += "mac=$Mac" }
if ($Ip) { $qs += "ip=$Ip" }
if ($qs.Count -gt 0) { $Url += "?" + ($qs -join "&") }

Write-Host ""
Write-Host "=== MAC attachment history ==="
Write-Host "URL: $Url"
Write-Host ""
Start-Process $Url
