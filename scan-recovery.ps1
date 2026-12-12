$ErrorActionPreference = "Stop"
. "$PSScriptRoot\arc-common.ps1"
Initialize-Arc

$Root = "$env:USERPROFILE\Documents\ARC\Recovery"

$State = Get-Content "$Root\state.json" -Raw -Encoding UTF8 |
    ConvertFrom-Json

$Age = ([DateTimeOffset]::UtcNow -
    [DateTimeOffset]::Parse($State.checked_at)).TotalSeconds

if ($Age -gt 120 -or $Age -lt 0) {
    Write-Host "RECOVERY HOLD: Controller state is stale"
    return
}

if (Test-Path "$Root\manual-stop.flag") {
    Write-Host "RECOVERY HOLD: Manual stop active"
    return
}

if ($State.cloud_eligible -ne $true) {
    Write-Host "RECOVERY HOLD: $($State.status)"
    return
}

$Assignments = @(
    Get-ChildItem "$Root\assignments" -Filter "*.json" |
    ForEach-Object {
        Get-Content $_.FullName -Raw -Encoding UTF8 |
            ConvertFrom-Json
    }
)

$Pending = @(
    $Assignments |
    Where-Object {
        $_.status -eq "paused_quota"
    } |
    Sort-Object priority, created_at
)

Write-Host "ARC RECOVERY SCAN"
Write-Host "Subscription status: $($State.status)"
Write-Host "Paused assignments: $($Pending.Count)"

$Pending | Select-Object assignment_id,
    priority, objective, progress,
    recovery_attempts, automatic_recovery |
    Format-List

Write-Host "SCAN COMPLETE - NO ASSIGNMENTS EXECUTED"
