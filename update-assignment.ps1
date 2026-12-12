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
. "$PSScriptRoot\arc-common.ps1"
Initialize-Arc

$Root = "$env:USERPROFILE\Documents\ARC\Recovery\assignments"
$Path = "$Root\$ID.json"

$lock = Enter-ArcLock "assignment-$ID"
try {
if (-not (Test-Path $Path)) {
    throw "Assignment not found"
}

$Record = Get-Content $Path -Raw -Encoding UTF8 | ConvertFrom-Json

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

Remove-ArcProof $ID
$Record.automatic_recovery = $false
$Record | Add-Member NoteProperty authorized_at $null -Force
$Record | Add-Member NoteProperty authorization_expires_at $null -Force
Write-ArcJson $Record $Path

Write-Host "ASSIGNMENT UPDATED: $ID"
Write-Host "STATUS: $Status"
} finally { $lock.Dispose() }
