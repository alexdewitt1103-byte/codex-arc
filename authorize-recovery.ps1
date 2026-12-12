param(
    [Parameter(Mandatory=$true)]
    [guid]$ID
)

$ErrorActionPreference = "Stop"
. "$PSScriptRoot\arc-common.ps1"
Initialize-Arc

$Root = "$env:USERPROFILE\Documents\ARC\Recovery"
$Path = "$Root\assignments\$ID.json"

$lock = Enter-ArcLock "assignment-$ID"
try {
    if (Test-Path -LiteralPath "$Root\manual-stop.flag") { throw 'Manual stop active' }
    $Record = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([guid]$Record.assignment_id -ne $ID -or $Record.status -ne 'paused_quota' -or $null -eq $Record.recovery_attempts -or $Record.recovery_attempts -ne 0) { throw 'Assignment not eligible' }
    Remove-ArcProof $ID
    $Record.automatic_recovery = $true
    $Record | Add-Member NoteProperty authorized_at ([DateTimeOffset]::UtcNow.ToString('o')) -Force
    $Record | Add-Member NoteProperty authorization_expires_at ([DateTimeOffset]::UtcNow.AddMinutes(30).ToString('o')) -Force
    $serialized = $Record | ConvertTo-Json -Depth 20
    Write-ArcJson $Record $Path $serialized
    New-ArcProof $ID $serialized
    Write-Host "RECOVERY AUTHORIZED: $ID (dry-run only)"
} finally { $lock.Dispose() }
