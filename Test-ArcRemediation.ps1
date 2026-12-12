$ErrorActionPreference = 'Stop'
# Use a disposable root, never the installed ARC files or live model.
$oldProfile = $env:USERPROFILE; $oldLocal = $env:LOCALAPPDATA
$test = Join-Path ([IO.Path]::GetTempPath()) ('arc-test-' + [guid]::NewGuid())
function Assert-True($Condition, [string]$Name) { if (-not $Condition) { throw "FAIL: $Name" }; Write-Host "PASS: $Name" }
try {
    $env:USERPROFILE = $test; $env:LOCALAPPDATA = Join-Path $test 'local'
    . "$PSScriptRoot\arc-common.ps1"
    Initialize-Arc
    Assert-True (Test-Path "$script:ArcAle\pending") 'fresh initialization'
    $state = @{ checked_at = [DateTimeOffset]::UtcNow.ToString('o'); local_processing_allowed = $true; status = 'HOLD_QUOTA' }
    Write-ArcJson $state "$script:ArcRecovery\state.json"
    Assert-LocalAllowed
    New-Item -ItemType File "$script:ArcRecovery\manual-stop.flag" | Out-Null
    $denied = $false; try { Assert-LocalAllowed } catch { $denied = $true }
    Assert-True $denied 'manual stop denies inference'
    Remove-Item "$script:ArcRecovery\manual-stop.flag"
    $state.checked_at = [DateTimeOffset]::UtcNow.AddMinutes(-5).ToString('o'); Write-ArcJson $state "$script:ArcRecovery\state.json"
    $denied = $false; try { Assert-LocalAllowed } catch { $denied = $true }; Assert-True $denied 'stale state denied'
    $denied = $false; try { Assert-ArcResponse @{done=$true;done_reason='length';message=@{content='partial'}} } catch { $denied = $true }; Assert-True $denied 'partial response denied'
    $denied = $false; try { Assert-ArcResponse @{done=$true;done_reason='stop';message=@{content=' '}} } catch { $denied = $true }; Assert-True $denied 'blank response denied'
    Assert-ArcResponse @{done=$true;done_reason='stop';message=@{content='ok'}}
    $id = [guid]::NewGuid(); $path = "$script:ArcRecovery\assignments\$id.json"
    $record = @{assignment_id=$id.ToString();status='paused_quota';recovery_attempts=0;automatic_recovery=$true;authorized_at=[DateTimeOffset]::UtcNow.ToString('o')}
    Write-ArcJson $record $path
    Assert-True (-not (Test-ArcProof $id $path ([IO.File]::ReadAllBytes($path)))) 'forged authorization denied'
    & "$PSScriptRoot\authorize-recovery.ps1" -ID $id
    Assert-True (Test-ArcProof $id $path ([IO.File]::ReadAllBytes($path))) 'authorized record proof valid'
    $record = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json; $record.status='completed'; Write-ArcJson $record $path
    Assert-True (-not (Test-ArcProof $id $path ([IO.File]::ReadAllBytes($path)))) 'modified record denied'
    $denied=$false; try { & "$PSScriptRoot\authorize-recovery.ps1" -ID $id } catch { $denied=$true }; Assert-True $denied 'completed record cannot be authorized'
    $l = Enter-ArcLock 'test'; try { $denied=$false; try { $second=Enter-ArcLock 'test'; $second.Dispose() } catch { $denied=$true }; Assert-True $denied 'exclusive lock rejects second writer' } finally { $l.Dispose() }
    $client = New-ArcLocalHttpClient
    try { Assert-True ($client.Timeout.TotalSeconds -eq 300) 'HTTP client timeout is 300 seconds' } finally { $client.Dispose() }
    $unicode = 'caf' + [char]0x00E9 + ' ' + [char]0x4E2D + [char]0x6587
    $uid = [guid]::NewGuid(); $upath = "$script:ArcRecovery\assignments\$uid.json"
    $urecord = @{assignment_id=$uid.ToString(); objective=$unicode; status='paused_quota'; recovery_attempts=0; automatic_recovery=$false; progress=$unicode}
    Write-ArcJson $urecord $upath
    & "$PSScriptRoot\authorize-recovery.ps1" -ID $uid
    $ur = Get-Content -LiteralPath $upath -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($ur.objective -ceq $unicode) 'Unicode survives authorization'
    Assert-True (Test-ArcProof $uid $upath ([IO.File]::ReadAllBytes($upath))) 'Unicode authorization proof valid'
    & "$PSScriptRoot\update-assignment.ps1" -ID $uid -Status needs_review
    $ur = Get-Content -LiteralPath $upath -Raw -Encoding UTF8 | ConvertFrom-Json
    Assert-True ($ur.objective -ceq $unicode -and $ur.progress -ceq $unicode) 'Unicode survives assignment update'
    Assert-True ((Get-ArcQueueErrorCategory 'size' ([Exception]::new('test'))) -eq 'TASK_TOO_LARGE') 'Safe oversized task category'
    Assert-True ((Get-ArcQueueErrorCategory 'inference' ([TimeoutException]::new('test'))) -eq 'MODEL_TIMEOUT_OR_CANCELLED') 'Safe timeout category'
    Assert-True ((Get-ArcQueueErrorCategory 'inference' ([Exception]::new('ARC local hold: manual stop'))) -eq 'MANUAL_STOP') 'Safe manual stop category'
    Write-Host 'Smoke tests passed. Full concurrency, queue and cancellation integration tests remain required.'
} finally { $env:USERPROFILE=$oldProfile; $env:LOCALAPPDATA=$oldLocal; if (Test-Path -LiteralPath $test) { Remove-Item -LiteralPath $test -Recurse -Force } }
