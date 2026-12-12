$ErrorActionPreference = "Stop"
. "$PSScriptRoot\arc-common.ps1"
Initialize-Arc

$Root = "$env:USERPROFILE\Documents\ARC"
$Recovery = "$Root\Recovery"

$UsageFile = "$env:APPDATA\ai.skynet.harness\workspaces\.usage\subscriptions.json"

New-Item -ItemType Directory -Force -Path $Recovery | Out-Null

$StateFile = "$Recovery\state.json"
$LogFile = "$Recovery\events.jsonl"

function Write-RecoveryEvent {
    param($Message, $Status)

    $Event = @{
        timestamp = (Get-Date).ToString("o")
        status = $Status
        message = $Message
    }

    $Event | ConvertTo-Json -Compress |
        Add-Content $LogFile -Encoding UTF8
}

$ControllerLock = Enter-ArcLock "controller"
try {
$PreviousStatus = ""

Write-RecoveryEvent "Recovery controller started" "STARTUP"

while ($true) {

    $Now = [DateTimeOffset]::UtcNow
    $Status = "HOLD_UNKNOWN"
    $Reason = "Usage information unavailable"
    $Windows = @()
    $SeenAt = $null

    try {
        $Data = Get-Content $UsageFile -Raw -Encoding UTF8 |
            ConvertFrom-Json

        $Account = $Data.providers.codex.primary

        if ($null -eq $Account) {
            throw "Codex account not found"
        }

        if (-not $Account.seenAt) {
            throw "Missing observation timestamp"
        }

        $SeenAt = [DateTimeOffset]::FromUnixTimeMilliseconds(
            [long]$Account.seenAt
        )

        $Windows = @(
            foreach ($Window in $Account.windows) {

                if ($null -eq $Window.usedPct -or
                    -not $Window.resetsAt) {
                    throw "Incomplete usage window"
                }

                if ($Window.usedPct -is [string] -or $Window.usedPct -is [bool] -or $Window.usedPct -is [array]) { throw "Invalid usage percentage" }
                $used = [double]$Window.usedPct
                if ([double]::IsNaN($used) -or [double]::IsInfinity($used) -or $used -lt 0 -or $used -gt 100) { throw "Invalid usage percentage" }
                $Reset = [DateTimeOffset]::FromUnixTimeMilliseconds(
                    [long]$Window.resetsAt
                )

                [pscustomobject]@{
                    id = $Window.id
                    label = $Window.label
                    used_percent = [double]$Window.usedPct
                    remaining_percent = [math]::Max(
                        0, 100 - [double]$Window.usedPct
                    )
                    resets_at = $Reset.ToLocalTime().ToString("o")
                    reset_reached = ($Now -ge $Reset)
                    exhausted = ([double]$Window.usedPct -ge 100)
                }
            }
        )

        $FiveHour = @($Windows | Where-Object {
            $_.id -eq "primary"
        })

        $Weekly = @($Windows | Where-Object {
            $_.id -eq "secondary"
        })

        if ($FiveHour.Count -ne 1 -or $Weekly.Count -ne 1) {
            throw "Missing required subscription windows"
        }

        $Exhausted = @($Windows | Where-Object {
            $_.exhausted -and -not $_.reset_reached
        })

        $Expired = @($Windows | Where-Object {
            $_.reset_reached
        })

        if ($Exhausted.Count -gt 0) {
            $Status = "HOLD_QUOTA"
            $Reason = "Subscription allowance exhausted"
        }
        elseif ($Expired.Count -gt 0) {
            $Status = "AWAIT_VERIFICATION"
            $Reason = "Reset reached; fresh provider reading required"
        }
        elseif (($Now - $SeenAt).TotalMinutes -gt 15) {
            $Status = "HOLD_STALE"
            $Reason = "Provider reading older than 15 minutes"
        }
        elseif ($SeenAt -gt $Now.AddMinutes(1)) {
            $Status = "HOLD_UNKNOWN"
            $Reason = "Invalid observation timestamp"
        }
        else {
            if (@($Windows | Where-Object {
    $_.used_percent -ge 90
}).Count -gt 0) {
    $Status = "HOLD_RESERVE"
    $Reason = "Preserving final 10 percent of subscription"
}
else {
    $Status = "AVAILABLE"
}
            if ($Status -eq "AVAILABLE") { $Reason = "Both allowances reported available" }
        }
    }
    catch {
        $Status = "HOLD_UNKNOWN"
        $Reason = $_.Exception.Message
    }

    if (Test-Path "$Recovery\manual-stop.flag") {
        $Status = "HOLD_MANUAL"
        $Reason = "Commander stop flag active"
    }

    $State = [ordered]@{
        version = "2.1"
        checked_at = $Now.ToString("o")
        status = $Status
        reason = $Reason
        cloud_eligible = ($Status -eq "AVAILABLE")
        local_processing_allowed = ($Status -ne "HOLD_MANUAL")
        provider = "codex"
        provider_observed_at = if ($SeenAt) {
            $SeenAt.ToString("o")
        } else { $null }
        windows = $Windows
        automatic_resume_enabled = $false
    }

    try {
        Write-ArcJson $State $StateFile

        if ($Status -ne $PreviousStatus) {
            Write-RecoveryEvent $Reason $Status

            Write-Host "$Status | $Reason"

            $PreviousStatus = $Status
        }
    }
    catch {
        Write-Warning $_.Exception.Message
    }

    Start-Sleep -Seconds 60
}
} finally { $ControllerLock.Dispose() }
