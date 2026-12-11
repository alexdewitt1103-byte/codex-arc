param(
    [Parameter(Mandatory=$true)]
    [string]$Task
)

$ErrorActionPreference = "Stop"

$Model = "llama3.2:3b"
$Endpoint = "http://127.0.0.1:11434/api/chat"
$Root = "$env:USERPROFILE\Documents\ARC\ALE"

New-Item -ItemType Directory -Force -Path $Root | Out-Null

$System = @"
You are Atlas, the Local Operations Specialist working under Aurelius.

Your responsibilities:
- Organize and classify research.
- Summarize documents and reports.
- Filter and categorize business leads.
- Draft and process assigned content.

Use only supplied information.
Never fabricate findings.
Do not execute commands or simulate tool calls.
Do not use paid services.
Escalate complex or uncertain assignments.
Return concise, accurate plain text.
"@

$Body = @{
    model = $Model
    stream = $false
    messages = @(
        @{ role = "system"; content = $System }
        @{ role = "user"; content = $Task }
    )
    options = @{
        num_ctx = 4096
        num_predict = 512
        temperature = 0.2
    }
    keep_alive = "10m"
} | ConvertTo-Json -Depth 10

Write-Host "ALE | ATLAS PROCESSING" -ForegroundColor Cyan

$Timer = [System.Diagnostics.Stopwatch]::StartNew()

try {
    $Response = Invoke-RestMethod `
        -Uri $Endpoint `
        -Method Post `
        -ContentType "application/json" `
        -Body $Body `
        -TimeoutSec 300

    $Timer.Stop()

    $Record = [ordered]@{
        task_id = [guid]::NewGuid().ToString()
        timestamp = (Get-Date).ToString("o")
        status = "completed"
        model = $Model
        task = $Task
        result = $Response.message.content
        input_tokens = $Response.prompt_eval_count
        output_tokens = $Response.eval_count
        duration_seconds = [math]::Round($Timer.Elapsed.TotalSeconds,2)
        stop_reason = $Response.done_reason
    }

    $Record | ConvertTo-Json -Depth 10 -Compress |
        Add-Content "$Root\task-history.jsonl" -Encoding UTF8

    Write-Host "`nATLAS RESPONSE" -ForegroundColor Green
    Write-Host $Record.result

    Write-Host "`nPERFORMANCE" -ForegroundColor Cyan
    Write-Host "Input tokens: $($Record.input_tokens)"
    Write-Host "Output tokens: $($Record.output_tokens)"
    Write-Host "Duration: $($Record.duration_seconds) seconds"
    Write-Host "Stop reason: $($Record.stop_reason)"
    Write-Host "Task saved to local history."
}
catch {
    $Timer.Stop()
    Write-Host "ALE FAILED: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
