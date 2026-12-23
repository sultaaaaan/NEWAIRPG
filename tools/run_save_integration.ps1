param(
    [string]$GodotBin = $env:GODOT_BIN,
    [int]$Port = 24750
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($GodotBin)) {
    $GodotBin = "H:\Godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe"
}
if (-not (Test-Path -LiteralPath $GodotBin)) {
    throw "Godot 4.7.2 console executable not found: $GodotBin. Set GODOT_BIN or pass -GodotBin."
}

$projectRoot = Split-Path -Parent $PSScriptRoot
$logDir = Join-Path ([System.IO.Path]::GetTempPath()) "newairpg_save_integration"
if (Test-Path -LiteralPath $logDir) {
    Remove-Item -LiteralPath $logDir -Recurse -Force
}
New-Item -ItemType Directory -Path $logDir -Force | Out-Null

$hostOut = Join-Path $logDir "host.out.log"
$hostErr = Join-Path $logDir "host.err.log"
$clientOut = Join-Path $logDir "client.out.log"
$clientErr = Join-Path $logDir "client.err.log"

$hostProc = Start-Process -FilePath $GodotBin -ArgumentList @(
    "--headless", "--path", $projectRoot, "-s", "res://tests/save_sync_driver.gd", "--",
    "--mode=host", "--port=$Port"
) -RedirectStandardOutput $hostOut -RedirectStandardError $hostErr -PassThru -NoNewWindow

Start-Sleep -Milliseconds 1600

$clientProc = Start-Process -FilePath $GodotBin -ArgumentList @(
    "--headless", "--path", $projectRoot, "-s", "res://tests/save_sync_driver.gd", "--",
    "--mode=client", "--port=$Port"
) -RedirectStandardOutput $clientOut -RedirectStandardError $clientErr -PassThru -NoNewWindow

$hostExited = $hostProc.WaitForExit(150000)
$clientExited = $clientProc.WaitForExit(150000)
if (-not $hostExited) { try { $hostProc.Kill() } catch { } }
if (-not $clientExited) { try { $clientProc.Kill() } catch { } }

$outputs = @{}
$digests = @{}
foreach ($run in @(
    @{ Name = "host"; Out = $hostOut; Err = $hostErr },
    @{ Name = "client"; Out = $clientOut; Err = $clientErr }
)) {
    $output = if (Test-Path -LiteralPath $run.Out) { Get-Content -LiteralPath $run.Out -Encoding utf8 -Raw } else { "" }
    $outputs[$run.Name] = $output
    if ($output -match "digest=([0-9a-f]{64})") {
        $digests[$run.Name] = $Matches[1]
    } else {
        $digests[$run.Name] = ""
    }
}

$digestsMatch = ($digests["host"] -ne "") -and ($digests["host"] -eq $digests["client"])
$failed = -not $digestsMatch
if (-not $digestsMatch) {
    Write-Host "[FAIL] saved combat digest: host=$($digests['host']) client=$($digests['client'])"
}

foreach ($run in @(
    @{ Name = "host"; Out = $hostOut; Err = $hostErr },
    @{ Name = "client"; Out = $clientOut; Err = $clientErr }
)) {
    $output = $outputs[$run.Name]
    $errors = if (Test-Path -LiteralPath $run.Err) { Get-Content -LiteralPath $run.Err -Encoding utf8 | Where-Object { $_ -match "ERROR|SCRIPT" } } else { @() }
    $lines = ($output -split "`r?`n") | Where-Object { $_ -match "^\[save-sync:" -and $_ -match "SAVE_SYNC_OK|RESULT|FAIL|WARN" }
    $ok = ($output -match "SAVE_SYNC_OK=true") -and ($output -match "EXIT code=0") -and ($output -match "RESULT ok=true") -and ($errors.Count -eq 0)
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
    Write-Host "SAVE INTEGRATION: FAIL (logs: $logDir)"
    exit 1
}
Write-Host "[OK] saved combat digest matches on host and client: $($digests['host'])"
Write-Host "SAVE INTEGRATION: OK (UI host + UI client, real ENet: save out/combat, mutate combat, load combat, load out mid-combat, client resumes real-time movement, identical digest; logs: $logDir)"
exit 0
