# Unified kubectl port-forward manager for Windows browser access (WSL kind clusters).
# Merges scripts/port-forwards.json + optional scripts/port-forwards.local.json (gitignored).
#
# Usage:
#   .\lab-port-forwards.ps1 status
#   .\lab-port-forwards.ps1 start              # all enabled
#   .\lab-port-forwards.ps1 start grafana prometheus influxdb
#   .\lab-port-forwards.ps1 ensure             # start missing/unhealthy only
#   .\lab-port-forwards.ps1 watch              # ensure loop (Ctrl+C to stop)
#   .\lab-port-forwards.ps1 stop
#   .\lab-port-forwards.ps1 open grafana
#   .\lab-port-forwards.ps1 open influxdb
param(
    [Parameter(Position = 0)]
    [ValidateSet("start", "stop", "restart", "status", "ensure", "watch", "watch-bg", "open")]
    [string]$Action = "status",
    [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
    [string[]]$Ids = @(),
    [int]$WatchInterval = 0,
    [switch]$Quiet
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$BaseConfig = Join-Path $ScriptDir "port-forwards.json"
$LocalConfig = Join-Path $ScriptDir "port-forwards.local.json"
$StateDir = Join-Path $env:LOCALAPPDATA "eda-lab\port-forwards"

function Write-Info([string]$Message) {
    if (-not $Quiet) { Write-Host $Message }
}

function Load-PortForwardConfig {
    if (-not (Test-Path $BaseConfig)) {
        throw "Missing config: $BaseConfig"
    }
    $cfg = Get-Content $BaseConfig -Raw | ConvertFrom-Json
    if (Test-Path $LocalConfig) {
        $local = Get-Content $LocalConfig -Raw | ConvertFrom-Json
        $byId = @{}
        foreach ($f in $cfg.forwards) { $byId[$f.id] = $f }
        foreach ($f in $local.forwards) { $byId[$f.id] = $f }
        $cfg.forwards = @($byId.Values)
    }
    return $cfg
}

function Get-Forward([object]$Cfg, [string]$Id) {
    return $Cfg.forwards | Where-Object { $_.id -eq $Id } | Select-Object -First 1
}

function Get-StatePaths([string]$Id) {
    @{
        Pid  = Join-Path $StateDir "$Id.pid"
        Out  = Join-Path $StateDir "$Id.out.log"
        Err  = Join-Path $StateDir "$Id.err.log"
    }
}

function Get-ForwardProp([object]$Forward, [object]$Cfg, [string]$Name) {
    if ($null -ne $Forward.PSObject.Properties[$Name] -and $null -ne $Forward.$Name) {
        return $Forward.$Name
    }
    return $Cfg.defaults.$Name
}

function Test-PortListening([int]$Port) {
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $iar = $client.BeginConnect("127.0.0.1", $Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne(500)
        if ($ok) { $client.EndConnect($iar) }
        $client.Close()
        return $ok
    } catch {
        return $false
    }
}

function Test-ForwardHealth([object]$Forward, [object]$Cfg) {
    $healthUrl = $Forward.healthUrl
    if ([string]::IsNullOrWhiteSpace($healthUrl)) {
        return Test-PortListening([int]$Forward.localPort)
    }
    $timeout = [int](Get-ForwardProp $Forward $Cfg "healthTimeoutSeconds")
    try {
        $r = Invoke-WebRequest -Uri $healthUrl -UseBasicParsing -TimeoutSec $timeout
        return $r.StatusCode -ge 200 -and $r.StatusCode -lt 500
    } catch {
        return $false
    }
}

function Stop-ForwardProcess([string]$Id) {
    $paths = Get-StatePaths $Id
    if (Test-Path $paths.Pid) {
        $pidText = (Get-Content $paths.Pid -ErrorAction SilentlyContinue | Select-Object -First 1)
        if ($pidText -match '^\d+$') {
            $procId = [int]$pidText
            if (Get-Process -Id $procId -ErrorAction SilentlyContinue) {
                Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
            }
        }
        Remove-Item $paths.Pid -Force -ErrorAction SilentlyContinue
    }
}

function Start-Forward([object]$Forward, [object]$Cfg) {
    $id = [string]$Forward.id
    $paths = Get-StatePaths $id
    New-Item -ItemType Directory -Force -Path $StateDir | Out-Null

    Stop-ForwardProcess $id

    $ctx = [string](Get-ForwardProp $Forward $Cfg "context")
    $bind = [string](Get-ForwardProp $Forward $Cfg "bindAddress")
    $ns = [string]$Forward.namespace
    $resource = [string]$Forward.resource
    $localPort = [int]$Forward.localPort
    $remotePort = [int]$Forward.remotePort

    $args = @(
        "--context", $ctx,
        "-n", $ns,
        "port-forward",
        "--address", $bind,
        $resource,
        "${localPort}:${remotePort}"
    )

    Write-Info "Starting $id ($resource) on ${bind}:${localPort} ..."
    $proc = Start-Process -FilePath "kubectl" `
        -ArgumentList $args `
        -PassThru -WindowStyle Hidden `
        -RedirectStandardOutput $paths.Out `
        -RedirectStandardError $paths.Err
    $proc.Id | Set-Content $paths.Pid

    $timeout = [int](Get-ForwardProp $Forward $Cfg "startTimeoutSeconds")
    for ($i = 0; $i -lt $timeout; $i++) {
        Start-Sleep -Seconds 1
        if (Test-ForwardHealth $Forward $Cfg) { return $true }
        if (-not (Get-Process -Id $proc.Id -ErrorAction SilentlyContinue)) { break }
    }
    Write-Host "ERROR: $id not healthy on port $localPort. Logs: $($paths.Out) / $($paths.Err)" -ForegroundColor Red
    return $false
}

function Select-Forwards([object]$Cfg) {
    $enabled = @($Cfg.forwards | Where-Object { $_.enabled -eq $true })
    if ($Ids.Count -eq 0) { return $enabled }
    $wanted = @{}
    foreach ($id in $Ids) { $wanted[$id] = $true }
    return @($enabled | Where-Object { $wanted.ContainsKey([string]$_.id) })
}

function Invoke-Ensure([object]$Cfg) {
    $restarted = @()
    foreach ($f in (Select-Forwards $Cfg)) {
        $id = [string]$f.id
        if (Test-ForwardHealth $f $Cfg) { continue }
        if (Start-Forward $f $Cfg) { $restarted += $id }
    }
    return $restarted
}

function Show-Status([object]$Cfg) {
    Write-Host ""
    Write-Host "Port-forwards (state: $StateDir)"
    Write-Host ("{0,-16} {1,-8} {2,-8} {3,-10} {4}" -f "ID", "PORT", "HEALTH", "PID", "NAME")
    Write-Host ("-" * 72)
    foreach ($f in $Cfg.forwards) {
        $id = [string]$f.id
        $enabled = if ($f.enabled) { "on" } else { "off" }
        $health = if ($f.enabled -and (Test-ForwardHealth $f $Cfg)) { "ok" } elseif ($f.enabled) { "down" } else { "-" }
        $paths = Get-StatePaths $id
        $pidText = if (Test-Path $paths.Pid) { (Get-Content $paths.Pid | Select-Object -First 1) } else { "-" }
        $line = "{0,-16} {1,-8} {2,-8} {3,-10} {4} [{5}]" -f $id, $f.localPort, $health, $pidText, $f.name, $enabled
        Write-Host $line
        if ($f.openUrl) { Write-Host ("  {0}" -f $f.openUrl) }
        if ($f.note) { Write-Host ("  note: {0}" -f $f.note) }
    }
    if (-not (Test-Path $LocalConfig)) {
        Write-Host ""
        Write-Host "Tip: copy port-forwards.local.json.example -> port-forwards.local.json for MCP, NetBox, etc."
    }
    Write-Host ""
}

$cfg = Load-PortForwardConfig
if ($WatchInterval -le 0) {
    $WatchInterval = [int]$cfg.defaults.watchIntervalSeconds
}

switch ($Action) {
    "status" { Show-Status $cfg }
    "start" {
        $ok = $true
        foreach ($f in (Select-Forwards $cfg)) {
            if (-not (Start-Forward $f $cfg)) { $ok = $false }
        }
        if (-not $Quiet) { Show-Status $cfg }
        if (-not $ok) { exit 1 }
    }
    "stop" {
        $targets = if ($Ids.Count -gt 0) { $Ids } else { @($cfg.forwards | ForEach-Object { $_.id }) }
        foreach ($id in $targets) { Stop-ForwardProcess $id }
        Write-Info "Stopped: $($targets -join ', ')"
    }
    "restart" {
        & $MyInvocation.MyCommand.Path stop @Ids
        & $MyInvocation.MyCommand.Path start @Ids
    }
    "ensure" {
        $restarted = Invoke-Ensure $cfg
        if ($restarted.Count -gt 0) {
            Write-Info "Restarted: $($restarted -join ', ')"
        } elseif (-not $Quiet) {
            Write-Info "All enabled port-forwards healthy."
        }
    }
    "watch" {
        Write-Info "Watching every ${WatchInterval}s (Ctrl+C to stop) ..."
        while ($true) {
            $restarted = Invoke-Ensure $cfg
            if ($restarted.Count -gt 0) {
                Write-Host ("[{0}] restarted: {1}" -f (Get-Date -Format "HH:mm:ss"), ($restarted -join ", "))
            }
            Start-Sleep -Seconds $WatchInterval
        }
    }
    "watch-bg" {
        $watchPid = Join-Path $StateDir "watch.pid"
        if (Test-Path $watchPid) {
            $wpid = Get-Content $watchPid -ErrorAction SilentlyContinue
            if ($wpid -and (Get-Process -Id $wpid -ErrorAction SilentlyContinue)) {
                Write-Info "Watch already running (pid $wpid)"
                exit 0
            }
        }
        New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
        $proc = Start-Process -FilePath "powershell.exe" `
            -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $MyInvocation.MyCommand.Path, "watch") `
            -PassThru -WindowStyle Minimized
        $proc.Id | Set-Content $watchPid
        Write-Info "Background watch started (pid $($proc.Id)). Logs in $StateDir"
        & $MyInvocation.MyCommand.Path ensure -Quiet
    }
    "open" {
        if ($Ids.Count -eq 0) { throw "open requires an id, e.g. open grafana" }
        $f = Get-Forward $cfg $Ids[0]
        if ($null -eq $f) { throw "Unknown forward id: $($Ids[0])" }
        & $MyInvocation.MyCommand.Path ensure -Ids $Ids[0] -Quiet
        if ($f.openUrl) {
            Start-Process $f.openUrl
        } else {
            Start-Process ("http://127.0.0.1:{0}" -f $f.localPort)
        }
    }
}
