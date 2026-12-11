param(
    [Parameter(Mandatory=$true)]
    [string]$Task,

    [string]$RequestedBy = "Commander"
)

$ErrorActionPreference = "Stop"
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

$Temp = "$Root\$ID.tmp"

$Record | ConvertTo-Json -Depth 5 |
    Set-Content $Temp -Encoding UTF8

Move-Item $Temp "$Root\pending\$ID.json"

Write-Host "TASK QUEUED: $ID" -ForegroundColor Green
