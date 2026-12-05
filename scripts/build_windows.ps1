param(
    [switch]$SkipBuild
)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $repoRoot
try {
    if (-not $SkipBuild) {
        Write-Host ">>> Building ZhiMing Windows (Release)..." -ForegroundColor Cyan
        flutter build windows --release
        if ($LASTEXITCODE -ne 0) {
            throw "flutter build windows --release failed with exit code $LASTEXITCODE"
        }
    }

    $releaseDir = Join-Path $repoRoot 'build\windows\x64\runner\Release'
    if (-not (Test-Path $releaseDir)) {
        throw "Windows Release directory not found: $releaseDir"
    }

    $distDir = Join-Path $repoRoot 'dist'
    $distWinDir = Join-Path $distDir 'windows'
    New-Item -ItemType Directory -Force -Path $distDir | Out-Null

    if (Test-Path $distWinDir) {
        Remove-Item -Recurse -Force $distWinDir
    }
    New-Item -ItemType Directory -Force -Path $distWinDir | Out-Null

    Copy-Item -Path (Join-Path $releaseDir '*') -Destination $distWinDir -Recurse -Force

    $zipPath = Join-Path $distDir 'ZhiMing-Windows-x64.zip'
    if (Test-Path $zipPath) {
        Remove-Item -Force $zipPath
    }
    Compress-Archive -Path (Join-Path $distWinDir '*') -DestinationPath $zipPath -Force

    $zipMb = [math]::Round((Get-Item $zipPath).Length / 1MB, 2)
    Write-Host ">>> Windows Release directory: $distWinDir" -ForegroundColor Green
    Write-Host ">>> Windows Release ZIP:       $zipPath ($zipMb MB)" -ForegroundColor Green
}
finally {
    Pop-Location
}
