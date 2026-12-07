# Check that WSL 3.x or later is installed (wsl --version prints UTF-16, localized labels)
$prevEnc = [Console]::OutputEncoding; [Console]::OutputEncoding = [Text.Encoding]::Unicode
$wslOut = (wsl --version 2>$null) -join "`n"; [Console]::OutputEncoding = $prevEnc
if (-not ($wslOut -match '(\d+)\.(\d+)\.(\d+)') -or [int]$Matches[1] -lt 3) { Write-Host "WSL version 3 is required for WSL Docker (found: $(if ($Matches) { $Matches[0] } else { 'none' })). Run 'wsl --update' and launch again." -ForegroundColor Red; exit 1 }
Write-Host "WSL $($Matches[0]) detected."

# Install Git for Windows with winget (skipped if already installed)
winget list --id Git.Git -e --accept-source-agreements *> $null
if ($LASTEXITCODE -eq 0) { Write-Host "Git for Windows already installed." }
else {
    winget install --id Git.Git -e --source winget --silent --accept-package-agreements --accept-source-agreements
    if ($LASTEXITCODE -ne 0) { Write-Host "Git for Windows installation failed (winget exit code $LASTEXITCODE)." -ForegroundColor Red; exit 1 }
    # Reload PATH so git is usable in this session right after install
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

# Clone the Graph-Rag-Enterprise-Architecture repo next to Graph-Rag-Deploy, or pull it if already cloned
$repoUrl = 'https://github.com/acceliance/Graph-Rag-Enterprise-Architecture'
$repoDir = Join-Path (Split-Path $PSScriptRoot -Parent) 'Graph-Rag-Enterprise-Architecture'
# core.longpaths: the Modelio model files exceed the 260-character Windows path limit
if (Test-Path (Join-Path $repoDir '.git')) { git -C $repoDir config core.longpaths true; git -C $repoDir pull --ff-only }
else { git clone -c core.longpaths=true $repoUrl $repoDir }
if ($LASTEXITCODE -ne 0) { Write-Host "Could not clone or pull $repoUrl (git exit code $LASTEXITCODE)." -ForegroundColor Red; exit 1 }

# Enter the repo folder (cd Graph-Rag-Enterprise-Architecture), by full path so it works from any starting folder
cd $repoDir

# Create .env from .env.example with generated secrets, as scripts\up.ps1 does
# (never overwrite an existing .env, it holds the database secrets)
function New-Secret {
    $chars = [char[]]((48..57) + (65..90) + (97..122))
    $bytes = New-Object byte[] 32
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
}
if (Test-Path .env) { Write-Host ".env already exists, left unchanged." }
else {
    $content = Get-Content .env.example -Raw -Encoding UTF8   # UTF8: PowerShell 5.1 would read it as ANSI and garble the comments
    $content = $content -replace '(?m)^NEO4J_PASSWORD=.*$', ("NEO4J_PASSWORD=" + (New-Secret))
    $content = $content -replace '(?m)^QDRANT_API_KEY=.*$', ("QDRANT_API_KEY=" + (New-Secret))
    [IO.File]::WriteAllText((Join-Path $repoDir '.env'), $content, (New-Object Text.UTF8Encoding($false)))
    Write-Host ".env created from .env.example with generated secrets. Keep it: it holds the database secrets."
}

# Start the application with wslc
if (-not (Test-Path .\wslc-up.ps1)) { Write-Host "wslc-up.ps1 not found in $repoDir." -ForegroundColor Red; exit 1 }
& .\wslc-up.ps1
if ($LASTEXITCODE -ne 0) { Write-Host "wslc-up.ps1 failed (exit code $LASTEXITCODE)." -ForegroundColor Red; exit 1 }

# Tell the user where to open the application (port from GRAPHRAG_HTTP_PORT in .env, 8080 by default)
$port = (Select-String -Path .env -Pattern '^\s*GRAPHRAG_HTTP_PORT\s*=\s*(\d+)' | Select-Object -First 1).Matches.Groups[1].Value
if (-not $port) { $port = '8080' }
Write-Host "Application started. Open your browser on http://localhost:$port" -ForegroundColor Green
