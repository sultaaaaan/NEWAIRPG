param(
    [string]$GodotBin = $env:GODOT_BIN,
    [int]$Port = 24640,
    [double]$HoldSeconds = 2.0
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($GodotBin)) {
    $GodotBin = "H:\Godot\Godot_v4.7.2-stable_win64.exe\Godot_v4.7.2-stable_win64_console.exe"
}
if (-not (Test-Path -LiteralPath $GodotBin)) {
    throw "Godot 4.7.2 console executable not found: $GodotBin. Set GODOT_BIN or pass -GodotBin."
}

$projectRoot = Split-Path -Parent $PSScriptRoot
$logDir = Join-Path ([System.IO.Path]::GetTempPath()) "newairpg_net_integration"
if (Test-Path -LiteralPath $logDir) {
    Remove-Item -LiteralPath $logDir -Recurse -Force
}
New-Item -ItemType Directory -Path $logDir -Force | Out-Null

function Start-Driver {
    param([string]$LogName, [string[]]$DriverArgs)
    $outPath = Join-Path $logDir "$LogName.out.log"
    $errPath = Join-Path $logDir "$LogName.err.log"
    $arguments = @("--headless", "--path", $projectRoot, "res://tests/net_driver.tscn", "--") + $DriverArgs
    return Start-Process -FilePath $GodotBin -ArgumentList $arguments -RedirectStandardOutput $outPath -RedirectStandardError $errPath -PassThru -NoNewWindow
}

$runs = @()
$hostProc = Start-Driver -LogName "host" -DriverArgs @(
    "--mode=host", "--role=gm", "--name=Master", "--port=$Port",
    "--expect-players=4", "--hold=$HoldSeconds", "--timeout=25"
)
$runs += [pscustomobject]@{ Name = "host"; Kind = "host"; Proc = $hostProc }

Start-Sleep -Milliseconds 1400

$players = @("Anya", "Boris", "Vasya", "Dasha")
foreach ($playerName in $players) {
    $proc = Start-Driver -LogName "player_$playerName" -DriverArgs @(
        "--mode=client", "--role=player", "--name=$playerName", "--port=$Port",
        "--auto-ready=1", "--expect-players=4", "--delay=0.6", "--timeout=25"
    )
    $runs += [pscustomobject]@{ Name = "player_$playerName"; Kind = "player"; Proc = $proc }
    Start-Sleep -Milliseconds 150
}

Start-Sleep -Milliseconds 300
$extraProc = Start-Driver -LogName "extra_player" -DriverArgs @(
    "--mode=client", "--role=player", "--name=Extra", "--port=$Port",
    "--auto-ready=0", "--delay=0.8", "--expect-reject=1", "--timeout=25"
)
$runs += [pscustomobject]@{ Name = "extra_player"; Kind = "rejected"; Proc = $extraProc }

$failed = $false
foreach ($run in $runs) {
    if (-not $run.Proc.WaitForExit(30000)) {
        $failed = $true
        Write-Host "TIMEOUT: $($run.Name) did not exit within 30s"
        try { $run.Proc.Kill() } catch { }
    }
}

foreach ($run in $runs) {
    $outPath = Join-Path $logDir "$($run.Name).out.log"
    $errPath = Join-Path $logDir "$($run.Name).err.log"
    $output = if (Test-Path -LiteralPath $outPath) { Get-Content -LiteralPath $outPath -Encoding utf8 -Raw } else { "" }
    $errors = if (Test-Path -LiteralPath $errPath) { Get-Content -LiteralPath $errPath -Encoding utf8 | Where-Object { $_ -match "ERROR|SCRIPT" } } else { @() }
    $driverLines = ($output -split "`r?`n") | Where-Object { $_ -match "^\[driver:" }

    $hasExitZero = $output -match "EXIT code=0"
    $hasStarted = $output -match "SESSION_STARTED"
    $hasTimeout = $output -match "TIMEOUT"
    $ok = $hasExitZero -and -not $hasTimeout -and ($errors.Count -eq 0)
    if ($run.Kind -eq "rejected") {
        $ok = $ok -and ($output -match "was_error=true")
    } else {
        $ok = $ok -and $hasStarted
    }
    if ($run.Name -eq "host") {
        $ok = $ok -and ($output -match "players_ok=true")
    }
    if (-not $ok) {
        $failed = $true
    }
    $status = if ($ok) { "OK" } else { "FAIL" }
    $roleSummary = ($driverLines | Where-Object { $_ -match "SESSION_STARTED|SESSION_ENDED|EXIT code" }) -join " | "
    Write-Host "[$status] $($run.Name): $roleSummary"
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
    Write-Host "NET INTEGRATION: FAIL (logs: $logDir)"
    exit 1
}
Write-Host "NET INTEGRATION: OK (host GM + 4 players + rejected 5th player; logs: $logDir)"
exit 0
