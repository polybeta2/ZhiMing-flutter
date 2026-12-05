param(
    [string]$Tag = "latest"
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$distDir = Join-Path $repoRoot 'dist'
New-Item -ItemType Directory -Force -Path $distDir | Out-Null

Write-Host ">>> Downloading GitHub Release '$Tag' assets into $distDir ..." -ForegroundColor Cyan
Push-Location $repoRoot
try {
    gh release download $Tag --dir $distDir --clobber
    if ($LASTEXITCODE -ne 0) {
        throw "gh release download '$Tag' failed with exit code $LASTEXITCODE"
    }
    Get-ChildItem -Path $distDir -File | Where-Object { $_.Name -ne '.gitkeep' } | Select-Object Name, @{Name='MB';Expression={[math]::Round($_.Length/1MB,2)}}, LastWriteTime
}
finally {
    Pop-Location
}
