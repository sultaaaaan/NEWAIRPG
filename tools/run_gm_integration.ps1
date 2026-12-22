param(
    [string]$GodotBin = $env:GODOT_BIN,
    [int]$Port = 24710
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($GodotBin)) {
    $GodotBin = "H:\Godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe"
}
if (-not (Test-Path -LiteralPath $GodotBin)) {
    throw "Godot 4.7.2 console executable not found: $GodotBin. Set GODOT_BIN or pass -GodotBin."
}

$projectRoot = Split-Path -Parent $PSScriptRoot
$logDir = Join-Path ([System.IO.Path]::GetTempPath()) "newairpg_gm_integration"
if (Test-Path -LiteralPath $logDir) {
    Remove-Item -LiteralPath $logDir -Recurse -Force
}
New-Item -ItemType Directory -Path $logDir -Force | Out-Null

$runs = @(
    @{ Name = "host"; Mode = "host"; DelayMs = 0 },
    @{ Name = "player2"; Mode = "player2"; DelayMs = 1500 },
    @{ Name = "gm"; Mode = "gm"; DelayMs = 1300 }
)
foreach ($run in $runs) {
    $run.Out = Join-Path $logDir "$($run.Name).out.log"
    $run.Err = Join-Path $logDir "$($run.Name).err.log"
}
$procs = @{}
foreach ($run in $runs) {
    if ($run.DelayMs -gt 0) { Start-Sleep -Milliseconds $run.DelayMs }
    $procs[$run.Name] = Start-Process -FilePath $GodotBin -ArgumentList @(
        "--headless", "--path", $projectRoot, "-s", "res://tests/gm_sync_driver.gd", "--",
        "--mode=$($run.Mode)", "--port=$Port"
    ) -RedirectStandardOutput $run.Out -RedirectStandardError $run.Err -PassThru -NoNewWindow
}
foreach ($run in $runs) {
    $exited = $procs[$run.Name].WaitForExit(140000)
    if (-not $exited) { try { $procs[$run.Name].Kill() } catch { } }
}

$failed = $false
$digests = @{}
$outputs = @{}
foreach ($run in $runs) {
    $name = $run.Name
    $output = if (Test-Path -LiteralPath $run.Out) { Get-Content -LiteralPath $run.Out -Encoding utf8 -Raw } else { "" }
    $outputs[$name] = $output
    if ($output -match "digest=([0-9a-f]{64})") { $digests[$name] = $Matches[1] } else { $digests[$name] = "" }
    $errors = if (Test-Path -LiteralPath $run.Err) { Get-Content -LiteralPath $run.Err -Encoding utf8 | Where-Object { $_ -match "ERROR|SCRIPT" } } else { @() }
    $lines = ($output -split "`r?`n") | Where-Object { $_ -match "^\[gm-sync:" -and $_ -match "GM_SYNC_OK|RESULT|FAIL" }
    $ok = ($output -match "GM_SYNC_OK=true") -and ($output -match "EXIT code=0") -and ($output -match "RESULT ok=true") -and ($errors.Count -eq 0)
    if (-not $ok) { $failed = $true }
    $status = if ($ok) { "OK" } else { "FAIL" }
    Write-Host "[$status] $name`: $($lines -join ' | ')"
    if (-not $ok) {
        Write-Host "----- $name output -----"
        $output
        if ($errors.Count -gt 0) {
            Write-Host "----- $name stderr -----"
            $errors
        }
    }
}

$digestsMatch = ($digests["host"] -ne "") -and ($digests["host"] -eq $digests["player2"]) -and ($digests["host"] -eq $digests["gm"])
if (-not $digestsMatch) {
    $failed = $true
    Write-Host "[FAIL] encounter digest: host=$($digests['host']) player2=$($digests['player2']) gm=$($digests['gm'])"
}

if ($failed) {
    Write-Host "GM INTEGRATION: FAIL (logs: $logDir)"
    exit 1
}
Write-Host "[OK] encounter digest matches on host, player2 and gm: $($digests['host'])"
Write-Host "GM INTEGRATION: OK (host player + player2 + GM client; console UI: possess/WASD/release, spawn/remove, pause, message, arbiter advantage/stunt/check/morale/reaction, roll journal; logs: $logDir)"
exit 0
