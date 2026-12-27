$ErrorActionPreference = "Stop"

$Repo = "Atishay8192261/DockWatch"
$Asset = "dockwatch-windows-x86_64.zip"
$Url = "https://github.com/$Repo/releases/latest/download/$Asset"
$InstallDir = Join-Path $env:LOCALAPPDATA "Programs\DockWatch"

Write-Host "Installing DockWatch for Windows..." -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null

$ZipPath = Join-Path $env:TEMP "dockwatch-install.zip"
try {
    Invoke-WebRequest -Uri $Url -OutFile $ZipPath
    Expand-Archive -Path $ZipPath -DestinationPath $InstallDir -Force
    Remove-Item $ZipPath -Force
} catch {
    if (Get-Command cargo -ErrorAction SilentlyContinue) {
        Write-Host "Prebuilt asset unavailable; installing via cargo..." -ForegroundColor Yellow
        cargo install --git "https://github.com/$Repo.git" dockwatch-cli
        & dockwatch
        return
    }
    throw "Could not download $Url and cargo is not installed."
}

$UserPath = [Environment]::GetEnvironmentVariable("Path", "User")
if (-not ($UserPath -split ";" | Where-Object { $_ -eq $InstallDir })) {
    [Environment]::SetEnvironmentVariable("Path", "$UserPath;$InstallDir", "User")
    $env:Path = "$env:Path;$InstallDir"
}

$Exe = Join-Path $InstallDir "dockwatch.exe"
Write-Host "Installed: $Exe" -ForegroundColor Green
Write-Host "Launching DockWatch..." -ForegroundColor Cyan
& $Exe
