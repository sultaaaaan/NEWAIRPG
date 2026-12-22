param(
    [string]$GodotBin = $env:GODOT_BIN,
    [int]$Port = 24690
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($GodotBin)) {
    $GodotBin = "H:\Godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe"
}
if (-not (Test-Path -LiteralPath $GodotBin)) {
    throw "Godot 4.7.2 console executable not found: $GodotBin. Set GODOT_BIN or pass -GodotBin."
}

$projectRoot = Split-Path -Parent $PSScriptRoot
$logDir = Join-Path ([System.IO.Path]::GetTempPath()) "newairpg_movement_integration"
if (Test-Path -LiteralPath $logDir) {
    Remove-Item -LiteralPath $logDir -Recurse -Force
}
New-Item -ItemType Directory -Path $logDir -Force | Out-Null

$hostOut = Join-Path $logDir "host.out.log"
$hostErr = Join-Path $logDir "host.err.log"
$clientOut = Join-Path $logDir "client.out.log"
$clientErr = Join-Path $logDir "client.err.log"

$hostProc = Start-Process -FilePath $GodotBin -ArgumentList @(
    "--headless", "--path", $projectRoot, "-s", "res://tests/ui_movement_driver.gd", "--",
    "--mode=host", "--port=$Port"
) -RedirectStandardOutput $hostOut -RedirectStandardError $hostErr -PassThru -NoNewWindow

Start-Sleep -Milliseconds 1600

$clientProc = Start-Process -FilePath $GodotBin -ArgumentList @(
    "--headless", "--path", $projectRoot, "-s", "res://tests/ui_movement_driver.gd", "--",
    "--mode=client", "--port=$Port"
) -RedirectStandardOutput $clientOut -RedirectStandardError $clientErr -PassThru -NoNewWindow

$hostExited = $hostProc.WaitForExit(35000)
$clientExited = $clientProc.WaitForExit(35000)
if (-not $hostExited) { try { $hostProc.Kill() } catch { } }
if (-not $clientExited) { try { $clientProc.Kill() } catch { } }

$failed = $false
foreach ($run in @(
    @{ Name = "host"; Out = $hostOut; Err = $hostErr },
    @{ Name = "client"; Out = $clientOut; Err = $clientErr }
)) {
    $output = if (Test-Path -LiteralPath $run.Out) { Get-Content -LiteralPath $run.Out -Encoding utf8 -Raw } else { "" }
    $errors = if (Test-Path -LiteralPath $run.Err) { Get-Content -LiteralPath $run.Err -Encoding utf8 | Where-Object { $_ -match "ERROR|SCRIPT" } } else { @() }
    $lines = ($output -split "`r?`n") | Where-Object { $_ -match "^\[move-sync:" }
    $ok = ($output -match "SYNC_OK=true") -and ($output -match "EXIT code=0") -and ($errors.Count -eq 0)
    if (-not $ok) {
        $failed = $true
    }
    $status = if ($ok) { "OK" } else { "FAIL" }
    Write-Host "[$status] $($run.Name): $($lines -join ' | ')"
    if (-not $ok) {
        Write-Host "----- $($run.Name) output -----"
        $output
        if ($errors.Count -gt 0) {
            Write-Host "----- $($run.Name) stderr -----"
            $errors
        }
    }
}

if ($failed) {
    Write-Host "MOVEMENT INTEGRATION: FAIL (logs: $logDir)"
    exit 1
}
Write-Host "MOVEMENT INTEGRATION: OK (UI host + UI client, real ENet, prediction + snapshots; logs: $logDir)"
exit 0
