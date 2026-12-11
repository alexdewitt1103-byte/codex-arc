param(
    [Parameter(Mandatory=$true)]
    [string]$Task,

    [string]$RequestedBy = "Commander"
)

$ErrorActionPreference = "Stop"
. "$PSScriptRoot\arc-common.ps1"
Initialize-Arc
$Root = "$env:USERPROFILE\Documents\ARC\ALE"
$ID = [guid]::NewGuid().ToString()

$Record = [ordered]@{
    task_id = $ID
    requested_by = $RequestedBy
    assigned_to = "Atlas"
    created_at = (Get-Date).ToString("o")
    status = "pending"
    task = $Task
}

Write-ArcJson $Record "$Root\pending\$ID.json"

Write-Host "TASK QUEUED: $ID" -ForegroundColor Green
