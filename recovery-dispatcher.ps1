$ErrorActionPreference = "Stop"
. "$PSScriptRoot\arc-common.ps1"
Initialize-Arc

$Root = "$env:USERPROFILE\Documents\ARC\Recovery"
$Now = [DateTimeOffset]::UtcNow

$State = Get-Content "$Root\state.json" -Raw -Encoding UTF8 |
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
    foreach ($file in Get-ChildItem -LiteralPath "$Root\assignments" -Filter '*.json' -File) {
        $lock = $null
        try {
            $id = [guid]$file.BaseName
            $lock = Enter-ArcLock "assignment-$id"
            $bytes = [IO.File]::ReadAllBytes($file.FullName)
            if (-not (Test-ArcProof $id $file.FullName $bytes)) { continue }
            $r = [Text.Encoding]::UTF8.GetString($bytes) | ConvertFrom-Json
            $issued = [DateTimeOffset]::Parse($r.authorized_at)
            $expires = [DateTimeOffset]::Parse($r.authorization_expires_at)
            if ([guid]$r.assignment_id -eq $id -and $r.status -eq 'paused_quota' -and $r.automatic_recovery -is [bool] -and $r.automatic_recovery -and $null -ne $r.recovery_attempts -and $r.recovery_attempts -eq 0 -and $issued -le [DateTimeOffset]::UtcNow -and $expires -gt [DateTimeOffset]::UtcNow -and ($expires-$issued).TotalMinutes -le 30) { $r }
        } catch { Write-Warning 'Assignment skipped: invalid or unavailable authorization' }
        finally { if ($null -ne $lock) { $lock.Dispose() } }
    }
)
$Candidates = @($Candidates | Sort-Object priority, created_at)

if ($Candidates.Count -eq 0) {
    Write-Host "DISPATCH IDLE: No authorized assignments"
    return
}

if (Test-Path -LiteralPath "$Root\manual-stop.flag") { Write-Host 'DISPATCH HOLD: Manual stop active'; return }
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
