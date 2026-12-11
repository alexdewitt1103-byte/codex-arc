param(
    [Parameter(Mandatory=$true)]
    [string]$Objective,

    [ValidateRange(1,5)]
    [int]$Priority = 3,

    [string]$Agent = "agent",

    [string]$Progress = ""
)

$ErrorActionPreference = "Stop"
. "$PSScriptRoot\arc-common.ps1"
Initialize-Arc
$Root = "$env:USERPROFILE\Documents\ARC\Recovery\assignments"
$ID = [guid]::NewGuid().ToString()

$Record = [ordered]@{
    assignment_id = $ID
    objective = $Objective
    priority = $Priority
    agent_id = $Agent
    progress = $Progress
    status = "registered"
    created_at = (Get-Date).ToString("o")
    recovery_attempts = 0
    automatic_recovery = $false
    last_run_id = ""
}

Write-ArcJson $Record "$Root\$ID.json"

Write-Host "ASSIGNMENT REGISTERED: $ID"
