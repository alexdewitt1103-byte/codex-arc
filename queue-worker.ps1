function Save-QueueJob {
    param($Job, [string]$Path)
    Write-ArcJson $Job $Path
}

$ErrorActionPreference = "Stop"
. "$PSScriptRoot\arc-common.ps1"
Initialize-Arc

$Root = "$env:USERPROFILE\Documents\ARC\ALE"
$Model = "llama3.2:3b"
$Endpoint = "http://127.0.0.1:11434/api/chat"

$System = @"
You are Atlas, Local Operations Specialist under Aurelius.

Organize research, summarize information, classify leads,
and draft assigned content.

Use supplied information only.
Never fabricate findings or simulate tool calls.
Never execute commands or use paid services.
Return accurate, concise plain text.
Escalate uncertain assignments.
"@

Write-Host "ALE QUEUE PROCESSOR ONLINE" -ForegroundColor Green

$workerLock = Enter-ArcLock 'queue-worker'
try {
    # Singleton ownership: no other upgraded worker can own these jobs.
    # Never automatically repeat interrupted inference.
    foreach ($abandoned in Get-ChildItem -LiteralPath "$Root\processing" -Filter '*.json' -File) {
        try {
            $job = Get-Content -LiteralPath $abandoned.FullName -Raw | ConvertFrom-Json
            if ($job.status -eq 'completed' -or $job.status -eq 'failed') {
                Move-Item -LiteralPath $abandoned.FullName -Destination "$Root\$($job.status)\$($abandoned.Name)" -ErrorAction Stop
            } else {
                Move-Item -LiteralPath $abandoned.FullName -Destination "$Root\quarantine\$($abandoned.Name)" -ErrorAction Stop
            }
        } catch { Write-Warning "Abandoned job requires manual reconciliation: $($abandoned.Name)" }
    }
while ($true) {
    try { Assert-LocalAllowed } catch { Start-Sleep -Seconds 5; continue }

    $Files = Get-ChildItem "$Root\pending" -Filter "*.json" |
        Sort-Object CreationTime

    foreach ($File in $Files) {

        try { Assert-LocalAllowed } catch { break }
        $Active = "$Root\processing\$($File.Name)"
        $Job = $null

        try {
            Move-Item $File.FullName $Active
        }
        catch {
            continue
        }

        try {
            $Job = Get-Content $Active -Raw | ConvertFrom-Json

            $Job.status = "processing"
            $Job | Add-Member NoteProperty worker_pid $PID -Force
            $Job | Add-Member NoteProperty claimed_at ([DateTimeOffset]::UtcNow.ToString("o")) -Force

            Save-QueueJob -Job $Job -Path $Active

            Write-Host "PROCESSING: $($Job.task_id)" -ForegroundColor Cyan

            if ($Job.task.Length -gt 8000) {
                throw "Task too large. Split into smaller assignments."
            }

            $Body = @{
                model = $Model
                stream = $false
                messages = @(
                    @{ role = "system"; content = $System }
                    @{ role = "user"; content = $Job.task }
                )
                options = @{
                    num_ctx = 4096
                    num_predict = 512
                    temperature = 0.2
                }
                keep_alive = "10m"
            } | ConvertTo-Json -Depth 10

            $Timer = [Diagnostics.Stopwatch]::StartNew()

            $Response = Invoke-ArcLocal $Body

            $Timer.Stop()

            if ($Response.done_reason -ne "stop" -or
                [string]::IsNullOrWhiteSpace($Response.message.content)) {
                throw "Incomplete or empty model response."
            }

            $Job.status = "completed"

            $Job | Add-Member NoteProperty result $Response.message.content -Force
            $Job | Add-Member NoteProperty completed_at (Get-Date).ToString("o") -Force
            $Job | Add-Member NoteProperty input_tokens $Response.prompt_eval_count -Force
            $Job | Add-Member NoteProperty output_tokens $Response.eval_count -Force
            $Job | Add-Member NoteProperty duration_seconds ([math]::Round($Timer.Elapsed.TotalSeconds,2)) -Force

            Save-QueueJob -Job $Job -Path $Active

            Move-Item $Active "$Root\completed\$($File.Name)"

            Write-Host "COMPLETED: $($Job.task_id)" -ForegroundColor Green
            Write-Host $Job.result

        }
        catch {
            $Reason = $_.Exception.Message
            # A completed job whose final move failed must not be rewritten as failed.
            $saved = $false
            if ($null -ne $Job -and $Job.status -ne 'completed') {
                try {
                    $Job.status = 'failed'
                    $Job | Add-Member NoteProperty error 'Job interrupted or failed; manual review required' -Force
                    Save-QueueJob -Job $Job -Path $Active
                    $saved = $true
                } catch { Write-Warning "Failure status not saved: $($File.Name)" }
            }
            if ($saved) {
                try { Move-Item -LiteralPath $Active -Destination "$Root\failed\$($File.Name)" -ErrorAction Stop }
                catch { Write-Warning "Failure move deferred: $($File.Name)" }
            }
            else { Write-Warning "Job retained for manual reconciliation: $($File.Name)" }

            Write-Host "FAILED: $($File.Name)" -ForegroundColor Red
        }
    }

    Start-Sleep -Seconds 5
}
} finally { $workerLock.Dispose() }
