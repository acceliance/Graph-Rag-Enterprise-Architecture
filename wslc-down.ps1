<#
.SYNOPSIS
    Stop the Acceliance Graph-RAG stack started with .\wslc-up.ps1 (WSL containers).

.DESCRIPTION
    Stops graphrag-web, graphrag-api, graphrag-neo4j and graphrag-qdrant, in that
    order (web edge first, databases last). The containers are kept (stopped);
    nothing under ./data is touched and no volume is removed. The next
    .\wslc-up.ps1 recreates the containers on the same data.

.EXAMPLE
    .\wslc-down.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Continue'
Set-Location $PSScriptRoot

# Stop order: web edge first, databases last.
$Containers = 'graphrag-web', 'graphrag-api', 'graphrag-neo4j', 'graphrag-qdrant'

function Step($m) { Write-Host ""; Write-Host "==> $m" -ForegroundColor Cyan }
function Info($m) { Write-Host "    $m" }
function Fail($m) { Write-Host "ERROR: $m" -ForegroundColor Red; exit 1 }

function Get-State([string]$name) {
    $json = (wslc container inspect $name 2>$null) -join "`n"
    if ($LASTEXITCODE -ne 0 -or -not $json) { return 'missing' }
    try { $obj = $json | ConvertFrom-Json } catch { return 'unknown' }
    if ($obj -is [array]) { $obj = $obj[0] }
    if ($obj.State.Status) { return [string]$obj.State.Status }
    return 'unknown'
}

Step "Checking wslc"
if (-not (Get-Command wslc -ErrorAction SilentlyContinue)) {
    Fail "wslc not found on PATH. It ships with WSL 3.0.1 or later: run 'wsl --update' then 'wsl --shutdown'."
}
wslc version *> $null
if ($LASTEXITCODE -ne 0) { Fail "wslc is installed but does not answer ('wslc version' failed). Try 'wsl --shutdown' and run again." }

Step "Stopping the Graph-RAG containers (./data is kept)"
$stopped = @(); $failed = @()
foreach ($c in $Containers) {
    $state = Get-State $c
    if ($state -eq 'missing') { Info "$c : not found, skipped"; continue }
    if ($state -ne 'running')  { Info "$c : already $state"; continue }
    # 60 s grace period: Neo4j needs more than the default to flush and shut down cleanly.
    wslc container stop --time 60 $c *> $null
    if ($LASTEXITCODE -eq 0) { Info "$c : stopped"; $stopped += $c }
    else { Write-Host "    $c : stop FAILED" -ForegroundColor Red; $failed += $c }
}

Write-Host ""
wslc container list --all

if ($failed) { Fail "could not stop: $($failed -join ', '). Retry, or force with:  wslc container kill <name>" }
if ($stopped) { Step "Stopped: $($stopped -join ', '). Data in .\data is untouched; start again with .\wslc-up.ps1" }
else { Step "Nothing was running." }
exit 0
