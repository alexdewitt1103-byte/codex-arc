param(
    [Parameter(Mandatory=$true)]
    [guid]$ID
)

$ErrorActionPreference = "Stop"

$Root = "$env:USERPROFILE\Documents\ARC\Recovery"
$Path = "$Root\assignments\$ID.json"

if (-not (Test-Path $Path)) {
    throw "Assignment not found"
}

$Record = Get-Content $Path -Raw |
    ConvertFrom-Json

if ($Record.status -ne "paused_quota") {
    throw "Assignment is not paused"
}

if ($Record.recovery_attempts -ge 1) {
    throw "Recovery attempt limit reached"
}

$Record.automatic_recovery = $true

$Record | Add-Member `
    -NotePropertyName authorized_at `
    -NotePropertyValue (Get-Date).ToString("o") `
    -Force

$Temp = "$Path.$([guid]::NewGuid()).tmp"

$Record | ConvertTo-Json -Depth 10 |
    Set-Content $Temp -Encoding UTF8

[System.IO.File]::Replace(
    $Temp, $Path, "$Path.bak"
)

Write-Host "RECOVERY AUTHORIZED: $ID"
Write-Host "No assignment executed."
