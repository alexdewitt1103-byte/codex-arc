
function Save-QueueJob {
    param($Job, [string]$Path)

    $Temp = "$Path.$([guid]::NewGuid()).tmp"

    try {
        $Job | ConvertTo-Json -Depth 10 |
            Set-Content $Temp -Encoding UTF8

        for ($Attempt = 1; $Attempt -le 10; $Attempt++) {
            try {
                [System.IO.File]::Replace($Temp, $Path, "$Path.bak")
                return
            }
            catch {
                if ($Attempt -eq 10) { throw }
                Start-Sleep -Milliseconds 500
            }
        }
    }
    finally {
        if (Test-Path $Temp) {
            Remove-Item $Temp -ErrorAction SilentlyContinue
        }
    }
}

$ErrorActionPreference = "Stop"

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

while ($true) {

    $Files = Get-ChildItem "$Root\pending" -Filter "*.json" |
        Sort-Object CreationTime

    foreach ($File in $Files) {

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

            $Response = Invoke-RestMethod `
                -Uri $Endpoint `
                -Method Post `
                -ContentType "application/json" `
                -Body $Body `
                -TimeoutSec 300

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

            if ($null -ne $Job) {
                $Job.status = "failed"
                $Job | Add-Member NoteProperty error $Reason -Force

                Save-QueueJob -Job $Job -Path $Active
            }

            if (Test-Path $Active) {
                Move-Item $Active "$Root\failed\$($File.Name)"
            }

            Write-Host "FAILED: $Reason" -ForegroundColor Red
        }
    }

    Start-Sleep -Seconds 5
}


