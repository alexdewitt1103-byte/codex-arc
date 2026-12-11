$ErrorActionPreference = "Stop"

$Root = "$env:USERPROFILE\Documents\ARC\Recovery"
$Now = [DateTimeOffset]::UtcNow

$State = Get-Content "$Root\state.json" -Raw |
    ConvertFrom-Json

$Age = ($Now -
    [DateTimeOffset]::Parse($State.checked_at)).TotalSeconds

if ($Age -gt 120 -or $Age -lt 0) {
    Write-Host "DISPATCH HOLD: Stale controller state"
    return
}

if (Test-Path "$Root\manual-stop.flag") {
    Write-Host "DISPATCH HOLD: Manual stop active"
    return
}

if ($State.cloud_eligible -ne $true) {
    Write-Host "DISPATCH HOLD: $($State.status)"
    return
}

$ProviderAge = ($Now -
    [DateTimeOffset]::Parse(
        $State.provider_observed_at
    )).TotalMinutes

if ($ProviderAge -gt 15 -or $ProviderAge -lt 0) {
    Write-Host "DISPATCH HOLD: Stale provider reading"
    return
}

$Candidates = @(
    Get-ChildItem "$Root\assignments" -Filter "*.json" |
    ForEach-Object {
        Get-Content $_.FullName -Raw |
            ConvertFrom-Json
    } |
    Where-Object {
        $_.status -eq "paused_quota" -and
        $_.automatic_recovery -eq $true -and
        $_.recovery_attempts -eq 0 -and
        $_.authorized_at
    } |
    Sort-Object priority, created_at
)

if ($Candidates.Count -eq 0) {
    Write-Host "DISPATCH IDLE: No authorized assignments"
    return
}

$Selected = $Candidates[0]

Write-Host "ARC RECOVERY DISPATCHER v1.0"
Write-Host "MODE: DRY RUN"
Write-Host "Eligible assignments: $($Candidates.Count)"
Write-Host "Selected: $($Selected.assignment_id)"
Write-Host "Agent: $($Selected.agent_id)"
Write-Host "Priority: $($Selected.priority)"
Write-Host "Objective: $($Selected.objective)"
Write-Host "Checkpoint: $($Selected.progress)"
Write-Host "DISPATCH PLAN READY"
Write-Host "No cloud request submitted."
