<#
.SYNOPSIS
    Start the Acceliance Graph-RAG stack with WSL containers (wslc).

.DESCRIPTION
    wslc (shipped with WSL 3.0.1+) has no Compose support, so this script runs the
    services of docker-compose.yaml one container at a time: same images, same
    variables from .env, same ./data bind mounts, one private network
    (graphrag-net, with the Compose service names as network aliases) and one
    published port (graphrag-web).

    Order: qdrant + neo4j, wait until healthy, graphrag-api, wait until healthy,
    graphrag-web, wait until http://<host>:<port>/ answers.

    Previous graphrag-* containers are removed and recreated (./data is kept).
    Stop the stack with .\wslc-down.ps1.

.PARAMETER Port
    Host port for the web edge. Default: GRAPHRAG_HTTP_PORT from .env, else 8080.

.PARAMETER Pull
    Pull the images again before starting (refreshes moving tags such as :latest).

.EXAMPLE
    .\wslc-up.ps1
.EXAMPLE
    .\wslc-up.ps1 -Port 8090 -Pull
#>
[CmdletBinding()]
param(
    [int]$Port = 0,
    [switch]$Pull
)

# Not "Stop": wslc writes progress to stderr, which Windows PowerShell 5.1 would
# turn into a terminating error. Failures are checked with $LASTEXITCODE.
$ErrorActionPreference = 'Continue'
Set-Location $PSScriptRoot

$Network = 'graphrag-net'
$All     = 'graphrag-web', 'graphrag-api', 'graphrag-neo4j', 'graphrag-qdrant'

function Step($m) { Write-Host ""; Write-Host "==> $m" -ForegroundColor Cyan }
function Info($m) { Write-Host "    $m" }
function Fail($m) { Write-Host "ERROR: $m" -ForegroundColor Red; exit 1 }

# Run wslc with the given arguments; exit 1 with a red message on failure.
function Invoke-Wslc([string]$what, [string[]]$wslcArgs) {
    & wslc @wslcArgs
    if ($LASTEXITCODE -ne 0) { Fail "$what failed (wslc exit code $LASTEXITCODE)." }
}

function Test-Container([string]$name) {
    wslc container inspect $name *> $null
    return ($LASTEXITCODE -eq 0)
}

# Health status of a container: healthy | unhealthy | starting | exited | ...
function Get-Health([string]$name) {
    $json = (wslc container inspect $name 2>$null) -join "`n"
    if ($LASTEXITCODE -ne 0 -or -not $json) { return 'missing' }
    try { $obj = $json | ConvertFrom-Json } catch { return 'unknown' }
    if ($obj -is [array]) { $obj = $obj[0] }
    $state = $obj.State
    if ($state.Health -and $state.Health.Status) { return [string]$state.Health.Status }
    if ($state.Status) { return [string]$state.Status }
    return 'unknown'
}

function Wait-Healthy([string[]]$names, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $deadline) {
        $states = @{}
        foreach ($n in $names) { $states[$n] = Get-Health $n }
        $bad = $states.Keys | Where-Object { $states[$_] -in 'unhealthy', 'exited', 'dead', 'missing' }
        if ($bad) { Fail "$($bad -join ', ') is $($states[$bad[0]]). Inspect with:  wslc container logs $($bad[0])" }
        if (-not ($states.Values | Where-Object { $_ -ne 'healthy' })) {
            Info "$($names -join ', '): healthy"
            return
        }
        Start-Sleep -Seconds 5
    }
    Fail "$($names -join ', ') not healthy after $seconds s. Inspect with:  wslc container logs <name>"
}

# Turn an ordered map into  -e NAME=value  arguments (empty values are skipped,
# as Compose would pass an empty string that the images treat as unset).
function EnvArgs($map) {
    $out = @()
    foreach ($k in $map.Keys) { if ($map[$k] -ne '') { $out += '-e'; $out += "$k=$($map[$k])" } }
    $out
}

# ---------------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------------
Step "Checking wslc"
if (-not (Get-Command wslc -ErrorAction SilentlyContinue)) {
    Fail "wslc not found on PATH. It ships with WSL 3.0.1 or later: run 'wsl --update' then 'wsl --shutdown'."
}
$ver = (wslc version 2>$null) -join ' '
if ($LASTEXITCODE -ne 0) { Fail "wslc is installed but does not answer ('wslc version' failed). Try 'wsl --shutdown' and run again." }
Info $ver

if (-not (Test-Path .env)) { Fail ".env not found in $PSScriptRoot. Copy .env.example to .env and set NEO4J_PASSWORD and QDRANT_API_KEY." }

$envMap = @{}
Get-Content .env | ForEach-Object {
    if ($_ -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
        $v = $Matches[2].Trim()
        if ($v -match '^"(.*)"$' -or $v -match "^'(.*)'$") { $v = $Matches[1] }
        $envMap[$Matches[1]] = $v
    }
}
# Value from .env, else the docker-compose.yaml default.
function V([string]$name, [string]$default = '') {
    if ($envMap.ContainsKey($name) -and $envMap[$name] -ne '') { $envMap[$name] } else { $default }
}

if (-not (V NEO4J_PASSWORD)) { Fail "NEO4J_PASSWORD is empty in .env." }
if (-not (V QDRANT_API_KEY)) { Fail "QDRANT_API_KEY is empty in .env." }
if ((V NEO4J_PASSWORD) -match '[\$`"\\ ]') { Fail 'NEO4J_PASSWORD must not contain spaces, $ ` " or \ .' }
if (-not (V GRAPHRAG_API_IMAGE) -or -not (V GRAPHRAG_WEB_IMAGE)) { Fail "GRAPHRAG_API_IMAGE / GRAPHRAG_WEB_IMAGE are not set in .env." }
if ((V AUTH_MODE 'standalone') -ne 'standalone') {
    Fail "AUTH_MODE=$(V AUTH_MODE) needs the oauth2-proxy sidecar (docker compose). Set AUTH_MODE=standalone to run with wslc."
}

$QdrantImage = "qdrant/qdrant:$(V QDRANT_TAG 'v1.15.5')"
$Neo4jImage  = "neo4j:$(V NEO4J_TAG '5.26.30-community')"
$ApiImage    = V GRAPHRAG_API_IMAGE
$WebImage    = V GRAPHRAG_WEB_IMAGE
$Bind        = V GRAPHRAG_HTTP_BIND '0.0.0.0'
if ($Port -le 0) { $Port = [int](V GRAPHRAG_HTTP_PORT '8080') }

# The web port must be free, unless our own graphrag-web holds it (it is recreated below).
$ownWeb = (Get-Health 'graphrag-web') -notin 'missing', 'exited', 'created', 'unknown'
if (-not $ownWeb) {
    $listener = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($listener) {
        $proc = (Get-Process -Id $listener.OwningProcess -ErrorAction SilentlyContinue).ProcessName
        Fail "port $Port is already in use (process: $proc, PID $($listener.OwningProcess)). If Docker Desktop runs a Graph-RAG stack, stop it first, or start on another port:  .\wslc-up.ps1 -Port 8090"
    }
}
if ((V AUTH_COOKIE_SECURE 'true') -eq 'true') {
    Info "AUTH_COOKIE_SECURE=true: sign-in needs HTTPS in front (reverse-proxy\). Set it to false in .env for a plain-HTTP pilot."
}

# ---------------------------------------------------------------------------
# Data folders, network, previous containers
# ---------------------------------------------------------------------------
Step "Preparing ./data and the $Network network"
foreach ($d in 'data\api', 'data\qdrant', 'data\neo4j\data', 'data\neo4j\logs', 'data\neo4j\import') {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Force $d | Out-Null }
}
$Data = (Resolve-Path data).Path
Info "data: $Data"

wslc network inspect $Network *> $null
if ($LASTEXITCODE -ne 0) { Invoke-Wslc "Creating network $Network" @('network', 'create', $Network) }
else { Info "network $Network already exists" }

foreach ($c in $All) {
    if (Test-Container $c) {
        Info "removing previous container $c (data is kept)"
        wslc container remove --force $c *> $null
        if ($LASTEXITCODE -ne 0) { Fail "could not remove the previous container $c." }
    }
}

$pullPolicy = if ($Pull) { 'always' } else { 'missing' }
$common = @('run', '--detach', '--pull', $pullPolicy, '--network', $Network)

# ---------------------------------------------------------------------------
# 1+2. Qdrant and Neo4j (no published port)
# ---------------------------------------------------------------------------
Step "Starting graphrag-qdrant ($QdrantImage)"
Invoke-Wslc "Starting graphrag-qdrant" ($common + @('--name', 'graphrag-qdrant', '--network-alias', 'qdrant') + (EnvArgs ([ordered]@{
    QDRANT__SERVICE__API_KEY   = V QDRANT_API_KEY
    QDRANT__TELEMETRY_DISABLED = 'true'
})) + @(
    '-v', "$Data\qdrant:/qdrant/storage",
    '--health-cmd', "bash -c ':> /dev/tcp/127.0.0.1/6333' || exit 1",
    '--health-interval', '15s', '--health-timeout', '5s', '--health-retries', '5', '--health-start-period', '20s',
    $QdrantImage))

Step "Starting graphrag-neo4j ($Neo4jImage)"
Invoke-Wslc "Starting graphrag-neo4j" ($common + @('--name', 'graphrag-neo4j', '--network-alias', 'neo4j') + (EnvArgs ([ordered]@{
    NEO4J_AUTH                                     = "neo4j/$(V NEO4J_PASSWORD)"
    NEO4J_server_memory_heap_initial__size         = V NEO4J_HEAP_INITIAL '1G'
    NEO4J_server_memory_heap_max__size             = V NEO4J_HEAP_MAX '2G'
    NEO4J_server_memory_pagecache_size             = V NEO4J_PAGECACHE '1G'
    NEO4J_server_config_strict__validation_enabled = 'false'
    NEO4J_dbms_usage__report_enabled               = 'false'
})) + @(
    '-v', "$Data\neo4j\data:/data",
    '-v', "$Data\neo4j\logs:/logs",
    '-v', "$Data\neo4j\import:/var/lib/neo4j/import",
    '--health-cmd', 'wget -q --spider http://localhost:7474',
    '--health-interval', '15s', '--health-timeout', '10s', '--health-retries', '10', '--health-start-period', '60s',
    $Neo4jImage))

Step "Waiting for Qdrant and Neo4j to be healthy (up to 4 min)"
Wait-Healthy @('graphrag-qdrant', 'graphrag-neo4j') 240

# ---------------------------------------------------------------------------
# 3. graphrag-api (internal only)
# ---------------------------------------------------------------------------
Step "Starting graphrag-api ($ApiImage)"
Invoke-Wslc "Starting graphrag-api" ($common + @('--name', 'graphrag-api', '--network-alias', 'graphrag-api') + (EnvArgs ([ordered]@{
    NEO4J_URI                       = 'bolt://neo4j:7687'
    NEO4J_USER                      = 'neo4j'
    NEO4J_PASSWORD                  = V NEO4J_PASSWORD
    QDRANT_URL                      = 'http://qdrant:6333'
    QDRANT_API_KEY                  = V QDRANT_API_KEY
    QDRANT_ON_DISK_VECTORS          = V QDRANT_ON_DISK_VECTORS 'false'
    GRAPHRAG_ALLOW_UNSECURED_QDRANT = V GRAPHRAG_ALLOW_UNSECURED_QDRANT 'false'
    GRAPHRAG_DATA_DIR               = '/data'
    GRAPHRAG_MAX_UPLOAD_MB          = V GRAPHRAG_MAX_UPLOAD_MB '50'
    GRAPHRAG_MAX_PAGES              = V GRAPHRAG_MAX_PAGES '500'
    GRAPHRAG_OCR_LANGS              = V GRAPHRAG_OCR_LANGS 'fra+eng'
    GRAPHRAG_RETENTION_DAYS         = V GRAPHRAG_RETENTION_DAYS '0'
    AGENT_MAX_ITERS                 = V AGENT_MAX_ITERS '10'
    AGENT_MAX_TOKENS                = V AGENT_MAX_TOKENS '4096'
    AUTH_COOKIE_SECURE              = V AUTH_COOKIE_SECURE 'true'
    AUTH_SESSION_TTL_SECONDS        = V AUTH_SESSION_TTL_SECONDS '43200'
    MCP_ENABLED                     = V MCP_ENABLED
    MCP_ALLOWED_HOSTS               = V MCP_ALLOWED_HOSTS
    MCP_ALLOWED_ORIGINS             = V MCP_ALLOWED_ORIGINS
    A2A_ENABLED                     = V A2A_ENABLED
    A2A_PUBLIC_URL                  = V A2A_PUBLIC_URL
    AUTH_MODE                       = 'standalone'
    MCP_OAUTH_ISSUER                = V MCP_OAUTH_ISSUER
    MCP_OAUTH_AUDIENCE              = V MCP_OAUTH_AUDIENCE
    MCP_OAUTH_RESOURCE              = V MCP_OAUTH_RESOURCE
    MCP_OAUTH_SCOPES                = V MCP_OAUTH_SCOPES
    MCP_OAUTH_JWKS_URL              = V MCP_OAUTH_JWKS_URL
    MCP_OAUTH_EMAIL_CLAIMS          = V MCP_OAUTH_EMAIL_CLAIMS
    MCP_OAUTH_AUTHORIZATION_SERVERS = V MCP_OAUTH_AUTHORIZATION_SERVERS
    A2A_OAUTH_RESOURCE              = V A2A_OAUTH_RESOURCE
    PUBLIC_API_OAUTH_RESOURCE       = V PUBLIC_API_OAUTH_RESOURCE
    GRAPHRAG_ALLOW_PURGE            = V GRAPHRAG_ALLOW_PURGE 'false'
    TZ                              = V TZ 'Europe/Paris'
})) + @(
    '-v', "$Data\api:/data",
    # No double quotes inside: Windows PowerShell 5.1 does not escape them for native commands.
    '--health-cmd', "python -c 'import sys, urllib.request as r; r.urlopen(sys.argv[1])' http://localhost:8000/health",
    '--health-interval', '30s', '--health-timeout', '10s', '--health-retries', '5', '--health-start-period', '40s',
    $ApiImage))

Step "Waiting for graphrag-api to be healthy (up to 4 min)"
Wait-Healthy @('graphrag-api') 240

# ---------------------------------------------------------------------------
# 4. graphrag-web (the only published port)
# ---------------------------------------------------------------------------
Step "Starting graphrag-web ($WebImage) on ${Bind}:${Port}"
Invoke-Wslc "Starting graphrag-web" ($common + @('--name', 'graphrag-web', '--network-alias', 'graphrag-web',
    '-p', "${Bind}:${Port}:80") + (EnvArgs ([ordered]@{
    GRAPHRAG_API_UPSTREAM = 'http://graphrag-api:8000'
    AUTH_MODE             = 'standalone'
})) + @(
    '--health-cmd', 'curl -fsS -o /dev/null http://localhost:80/',
    '--health-interval', '30s', '--health-timeout', '5s', '--health-retries', '3', '--health-start-period', '20s',
    $WebImage))

$probeHost = if ($Bind -eq '0.0.0.0') { 'localhost' } else { $Bind }
$url = "http://${probeHost}:${Port}"
Step "Waiting for $url to answer (up to 2 min)"
$up = $false
for ($i = 0; $i -lt 24; $i++) {
    try { Invoke-WebRequest -Uri "$url/" -UseBasicParsing -TimeoutSec 5 | Out-Null; $up = $true; break }
    catch { Start-Sleep -Seconds 5 }
}

Write-Host ""
wslc container list --all
if (-not $up) { Fail "graphrag-web does not answer on $url. Inspect with:  wslc container logs graphrag-web  /  wslc container logs graphrag-api" }

Step "Graph-RAG is up:  $url"
Info "Started: graphrag-qdrant, graphrag-neo4j, graphrag-api, graphrag-web (network $Network)."
Info "Stop with:  .\wslc-down.ps1"
exit 0
