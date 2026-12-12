$ErrorActionPreference = 'Stop'
# Isolated test. Every job is malformed or oversized; no model calls are needed.
$oldProfile = $env:USERPROFILE
$oldLocal = $env:LOCALAPPDATA
$test = Join-Path ([IO.Path]::GetTempPath()) ('ARC-ReviewQueue-' + [guid]::NewGuid())
$worker = $null
try {
    $env:USERPROFILE = $test
    $env:LOCALAPPDATA = Join-Path $test 'local'
    . "$PSScriptRoot\arc-common.ps1"
    Initialize-Arc
    $state = @{checked_at=[DateTimeOffset]::UtcNow.ToString('o');status='HOLD_QUOTA';local_processing_allowed=$true;cloud_eligible=$false;automatic_resume_enabled=$false}
    Write-ArcJson $state "$script:ArcRecovery\state.json"
    $startup = [guid]::NewGuid().ToString() + '.json'
    $pending = [guid]::NewGuid().ToString() + '.json'
    $large = [guid]::NewGuid().ToString()
    $bad = '{"broken":'
    [IO.File]::WriteAllText((Join-Path "$script:ArcAle\processing" $startup), $bad)
    [IO.File]::WriteAllText((Join-Path "$script:ArcAle\pending" $pending), $bad)
    Write-ArcJson @{task_id=$large;status='pending';task=('X'*9001)} "$script:ArcAle\pending\$large.json"
    $worker = Start-Process -FilePath "$PSHOME\powershell.exe" -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$PSScriptRoot\queue-worker.ps1`"" -PassThru -WindowStyle Hidden -RedirectStandardOutput "$test\worker.log" -RedirectStandardError "$test\errors.log"
    $q1 = Join-Path "$script:ArcAle\quarantine" $startup
    $q2 = Join-Path "$script:ArcAle\quarantine" $pending
    $failed = "$script:ArcAle\failed\$large.json"
    for ($i=0; $i -lt 60; $i++) {
        if ($worker.HasExited) { throw 'Worker exited unexpectedly' }
        if ((Test-Path -LiteralPath $q1) -and (Test-Path -LiteralPath $q2) -and (Test-Path -LiteralPath $failed)) { break }
        Start-Sleep -Milliseconds 500
    }
    if (!(Test-Path -LiteralPath $q1) -or [IO.File]::ReadAllText($q1) -cne $bad) { throw 'Startup malformed job not preserved' }
    Write-Host 'PASS: startup malformed job quarantined unchanged'
    if (!(Test-Path -LiteralPath $q2) -or [IO.File]::ReadAllText($q2) -cne $bad) { throw 'Pending malformed job not preserved' }
    Write-Host 'PASS: pending malformed job quarantined unchanged'
    if ((Test-Path -LiteralPath "$script:ArcAle\processing\$startup") -or (Test-Path -LiteralPath "$script:ArcAle\processing\$pending")) { throw 'Malformed job remains in processing' }
    if (!(Test-Path -LiteralPath $failed)) { throw 'Unrelated oversized job not processed' }
    $record = Get-Content -LiteralPath $failed -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($record.error -ne 'TASK_TOO_LARGE') { throw 'Expected safe error category missing' }
    Write-Host 'PASS: unrelated job processed with safe error category'
    if ($worker.HasExited) { throw 'Worker terminated' }
    Write-Host 'PASS: worker remains operational'
} finally {
    if ($worker -and !$worker.HasExited) { Stop-Process -Id $worker.Id -Force; $worker.WaitForExit() }
    $env:USERPROFILE = $oldProfile
    $env:LOCALAPPDATA = $oldLocal
    Write-Host "Test evidence: $test"
}
