# Starts the Voxel server on Windows.
#
# 1. Copy .env.local.example to .env.local (same folder) and fill in your keys.
#    .env.local is ignored by git, so keys never get committed.
# 2. From this folder run:  powershell -ExecutionPolicy Bypass -File .\run_demo.ps1

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

$envFile = Join-Path $PSScriptRoot ".env.local"
if (-not (Test-Path $envFile)) {
    Write-Error "Missing .env.local. Copy .env.local.example to .env.local and add your keys."
}

Get-Content $envFile | ForEach-Object {
    $line = $_.Trim()
    if ($line -eq "" -or $line.StartsWith("#")) { return }
    $parts = $line.Split("=", 2)
    if ($parts.Count -eq 2) {
        [Environment]::SetEnvironmentVariable($parts[0].Trim(), $parts[1].Trim(), "Process")
    }
}

dart pub get
dart run bin/server.dart
