# Starts the Voxel server on Windows.
#
# It also starts the scoring server behind the app's CHECK FACTS button:
#   .\run_demo.ps1                      made-up scores, labelled as dummy
#   .\run_demo.ps1 -Scores governance   real scores from watsonx.governance
#
# 1. Copy .env.local.example to .env.local (same folder) and fill in your keys.
#    .env.local is ignored by git, so keys never get committed.
# 2. From this folder run:  powershell -ExecutionPolicy Bypass -File .\run_demo.ps1

param([ValidateSet("dummy", "governance")][string]$Scores = "dummy")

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

$scorer = $null
$python = Join-Path $PSScriptRoot "..\governance\.venv\Scripts\python.exe"
if (Test-Path $python) {
    $script = Join-Path $PSScriptRoot "..\governance\score_server.py"
    $log = Join-Path $PSScriptRoot "..\governance\score_server.log"
    $scorer = Start-Process $python -ArgumentList "`"$script`"", $Scores -NoNewWindow -PassThru `
        -RedirectStandardError $log -RedirectStandardOutput "$log.out.log"
    Start-Sleep -Seconds 3
    if ($scorer.HasExited) {
        Write-Warning "Fact check did not start: $(Get-Content $log -Tail 1)"
    } else {
        Write-Host "Fact check: $Scores scores, page at http://localhost:8090"
    }
} else {
    Write-Host "Fact check is off. See governance\README.md to set it up."
}

try {
    dart pub get
    dart run bin/server.dart
} finally {
    if ($scorer -and -not $scorer.HasExited) { Stop-Process -Id $scorer.Id }
}
