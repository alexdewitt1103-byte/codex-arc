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
    $record = Get-Content $path -Raw | ConvertFrom-Json; $record.status='completed'; Write-ArcJson $record $path
    Assert-True (-not (Test-ArcProof $id $path ([IO.File]::ReadAllBytes($path)))) 'modified record denied'
    $denied=$false; try { & "$PSScriptRoot\authorize-recovery.ps1" -ID $id } catch { $denied=$true }; Assert-True $denied 'completed record cannot be authorized'
    $l = Enter-ArcLock 'test'; try { $denied=$false; try { $second=Enter-ArcLock 'test'; $second.Dispose() } catch { $denied=$true }; Assert-True $denied 'exclusive lock rejects second writer' } finally { $l.Dispose() }
    Write-Host 'Smoke tests passed. Full concurrency, queue and cancellation integration tests remain required.'
} finally { $env:USERPROFILE=$oldProfile; $env:LOCALAPPDATA=$oldLocal; if (Test-Path -LiteralPath $test) { Remove-Item -LiteralPath $test -Recurse -Force } }
