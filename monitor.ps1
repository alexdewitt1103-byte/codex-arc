$ErrorActionPreference = "Stop"
$path = "$env:APPDATA\ai.skynet.harness\workspaces\.usage\subscriptions.json"

while ($true) {
    Clear-Host

    Write-Host "====================================" -ForegroundColor Cyan
    Write-Host " AURELIUS RESOURCE CONTROLLER v1.1" -ForegroundColor Cyan
    Write-Host "====================================" -ForegroundColor Cyan
    Write-Host "Local time: $(Get-Date)"

    try {
        $data = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json

        foreach ($provider in $data.providers.PSObject.Properties) {
            foreach ($account in $provider.Value.PSObject.Properties) {

                Write-Host "`nProvider: $($provider.Name)"
                Write-Host "Account: $($account.Name)"

                if ($account.Value.seenAt) {
                    $seen = [DateTimeOffset]::FromUnixTimeMilliseconds(
                        [long]$account.Value.seenAt
                    ).LocalDateTime

                    Write-Host "Last provider reading: $seen"
                }

                foreach ($window in $account.Value.windows) {
                    Write-Host "`nWindow: $($window.label)"

                    if ($null -ne $window.usedPct) {
                        $used = [double]$window.usedPct
                        $remaining = [math]::Max(0, 100 - $used)

                        $color = "Green"

                        if ($used -ge 80) {
                            $color = "Yellow"
                        }

                        if ($used -ge 95) {
                            $color = "Red"
                        }

                        Write-Host "Used: $used%" -ForegroundColor $color
                        Write-Host "Remaining: $remaining%" -ForegroundColor $color
                    }
                    else {
                        Write-Host "Usage: Unknown" -ForegroundColor Yellow
                    }

                    if ($window.resetsAt) {
                        $reset = [DateTimeOffset]::FromUnixTimeMilliseconds(
                            [long]$window.resetsAt
                        ).LocalDateTime

                        Write-Host "Reset: $reset"

                        if ((Get-Date) -ge $reset) {
                            Write-Host "RESET PASSED - READING STALE" -ForegroundColor Yellow
                        }
                        else {
                            $left = $reset - (Get-Date)
                            Write-Host "Time until reset: $($left.ToString('dd\.hh\:mm\:ss'))"
                        }
                    }
                    else {
                        Write-Host "Reset time: Unknown"
                    }
                }
            }
        }
    }
    catch {
        Write-Host "Unable to read usage data." -ForegroundColor Red
        Write-Host $_.Exception.Message
    }

    Write-Host "`nMonitoring mode: READ ONLY"
    Write-Host "Cloud requests: 0"
    Write-Host "Refresh interval: 60 seconds"
    Write-Host "Press Ctrl+C to stop."

    Start-Sleep -Seconds 60
}
