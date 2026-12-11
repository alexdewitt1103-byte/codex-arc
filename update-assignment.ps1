param(
    [Parameter(Mandatory=$true)]
    [guid]$ID,

    [Parameter(Mandatory=$true)]
    [ValidateSet("registered","in_progress","paused_quota","completed","needs_review","failed")]
    [string]$Status,

    [string]$Progress,

    [string]$RunID
)

$ErrorActionPreference = "Stop"

$Root = "$env:USERPROFILE\Documents\ARC\Recovery\assignments"
$Path = "$Root\$ID.json"

if (-not (Test-Path $Path)) {
    throw "Assignment not found"
}

$Record = Get-Content $Path -Raw | ConvertFrom-Json

if ($Record.status -eq "completed") {
    throw "Completed assignments cannot be reopened"
}

$Record.status = $Status

if ($PSBoundParameters.ContainsKey("Progress")) {
    $Record.progress = $Progress
}

if ($PSBoundParameters.ContainsKey("RunID")) {
    $Record.last_run_id = $RunID
}

$Record | Add-Member -NotePropertyName updated_at `
    -NotePropertyValue (Get-Date).ToString("o") -Force

$Temp = "$Path.$([guid]::NewGuid()).tmp"

$Record | ConvertTo-Json -Depth 10 |
    Set-Content $Temp -Encoding UTF8

[System.IO.File]::Replace(
    $Temp, $Path, "$Path.bak"
)

Write-Host "ASSIGNMENT UPDATED: $ID"
Write-Host "STATUS: $Status"
