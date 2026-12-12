$script:ArcRoot = Join-Path $env:USERPROFILE 'Documents\ARC'
$script:ArcRecovery = Join-Path $script:ArcRoot 'Recovery'
$script:ArcAle = Join-Path $script:ArcRoot 'ALE'
$script:ArcPrivate = Join-Path $env:LOCALAPPDATA 'Codex\ARC-Private-v22'
function Initialize-Arc {
    foreach ($dir in @($script:ArcRecovery, "$script:ArcRecovery\assignments", $script:ArcAle, "$script:ArcAle\pending", "$script:ArcAle\processing", "$script:ArcAle\completed", "$script:ArcAle\failed", "$script:ArcAle\quarantine")) {
        [void][IO.Directory]::CreateDirectory($dir)
    }
    [void][IO.Directory]::CreateDirectory($script:ArcPrivate)
    # Do not use a redirected/reparse-point private authority directory.
    $p = Get-Item -LiteralPath $script:ArcPrivate -Force
    while ($null -ne $p) {
        if ($p.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Private ARC path contains a reparse point' }
        $p = $p.Parent
    }
}
function Enter-ArcLock([string]$Name) {
    # Never delete lock files: the open handle, not file existence, is the lock.
    $path = Join-Path $script:ArcPrivate "$Name.lock"
    for ($i=0; $i -lt 40; $i++) {
        try { return [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'None') }
        catch [IO.IOException] { Start-Sleep -Milliseconds 100 }
    }
    throw "ARC lock unavailable: $Name"
}
function Write-ArcJson($Value, [string]$Path, [string]$Serialized = "") {
    if ($Serialized -eq "") { $Serialized = $Value | ConvertTo-Json -Depth 20 }
    $temp = "$Path.$([guid]::NewGuid()).tmp"
    try {
        [IO.File]::WriteAllText($temp, $Serialized, [Text.UTF8Encoding]::new($false))
        if ([IO.File]::Exists($Path)) { [IO.File]::Replace($temp,$Path,"$Path.bak") }
        else { [IO.File]::Move($temp,$Path) }
    } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}
function Assert-LocalAllowed {
    if (Test-Path -LiteralPath "$script:ArcRecovery\manual-stop.flag") { throw 'ARC local hold: manual stop' }
    $s = Get-Content -LiteralPath "$script:ArcRecovery\state.json" -Raw -Encoding UTF8 | ConvertFrom-Json
    $age = ([DateTimeOffset]::UtcNow - [DateTimeOffset]::Parse($s.checked_at)).TotalSeconds
    if ($age -lt 0 -or $age -gt 120 -or $s.local_processing_allowed -isnot [bool] -or -not $s.local_processing_allowed -or $s.status -eq 'HOLD_MANUAL') { throw 'ARC local hold: invalid, stale or denied state' }
}
function Assert-ArcResponse($Response) {
    if ($Response.done -isnot [bool] -or -not $Response.done -or $Response.done_reason -ne 'stop' -or $Response.message.content -isnot [string] -or [string]::IsNullOrWhiteSpace($Response.message.content)) { throw 'Incomplete or empty model response' }
}
function New-ArcLocalHttpClient {
    Add-Type -AssemblyName System.Net.Http
    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.AllowAutoRedirect = $false
    $handler.UseProxy = $false
    $client = New-Object System.Net.Http.HttpClient -ArgumentList $handler
    $client.Timeout = [TimeSpan]::FromSeconds(300)
    return $client
}
function Invoke-ArcLocal([string]$Body) {
    Assert-LocalAllowed
    $client = New-ArcLocalHttpClient
    $cancel = New-Object System.Threading.CancellationTokenSource
    $content = New-Object System.Net.Http.StringContent -ArgumentList $Body, ([Text.Encoding]::UTF8), 'application/json'
    $response = $null
    try {
        $cancel.CancelAfter(300000)
        Assert-LocalAllowed
        $request = $client.PostAsync('http://127.0.0.1:11434/api/chat', $content, $cancel.Token)
        while (-not $request.IsCompleted) { Assert-LocalAllowed; Start-Sleep -Milliseconds 200 }
        Assert-LocalAllowed
        $response = $request.GetAwaiter().GetResult()
        [void]$response.EnsureSuccessStatusCode()
        $result = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult() | ConvertFrom-Json
        Assert-LocalAllowed
        Assert-ArcResponse $result
        return $result
    } finally {
        $cancel.Cancel()
        if ($null -ne $response) { $response.Dispose() }
        $content.Dispose(); $client.Dispose(); $cancel.Dispose()
    }
}
function Get-ArcQueueErrorCategory([string]$Stage, [System.Exception]$Exception) {
    if ($Stage -eq 'parse') { return 'INVALID_JOB_JSON' }
    if ($Stage -eq 'validate') { return 'INVALID_JOB_DATA' }
    if ($Stage -eq 'size') { return 'TASK_TOO_LARGE' }
    if ($Stage -eq 'save') { return 'JOB_SAVE_FAILED' }
    if ($Stage -eq 'move') { return 'JOB_MOVE_FAILED' }
    for ($e = $Exception; $null -ne $e; $e = $e.InnerException) {
        if ($e.Message -eq 'ARC local hold: manual stop') { return 'MANUAL_STOP' }
        if ($e.Message -eq 'ARC local hold: invalid, stale or denied state') { return 'LOCAL_STATE_DENIED' }
        if ($e.Message -eq 'Incomplete or empty model response' -or $e.Message -eq 'Incomplete or empty model response.') { return 'INCOMPLETE_RESPONSE' }
        if ($e -is [System.OperationCanceledException] -or $e -is [System.TimeoutException]) { return 'MODEL_TIMEOUT_OR_CANCELLED' }
        if ($e.GetType().FullName -eq 'System.Net.Http.HttpRequestException' -or $e -is [System.Net.WebException]) { return 'MODEL_REQUEST_FAILED' }
    }
    return 'JOB_FAILED_REVIEW_REQUIRED'
}
function Get-ArcProofPath([guid]$ID) { Join-Path $script:ArcPrivate "$ID.proof" }
function Remove-ArcProof([guid]$ID) {
    $p = Get-ArcProofPath $ID
    if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) }
}
function New-ArcProof([guid]$ID, [string]$Serialized) {
    Add-Type -AssemblyName System.Security
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $hash = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Serialized))).Replace('-','') } finally { $sha.Dispose() }
    $digest = [Text.Encoding]::UTF8.GetBytes("ARC-v22:${ID}:$hash")
    $proof = [Security.Cryptography.ProtectedData]::Protect($digest, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
    $target = Get-ArcProofPath $ID
    $temp = "$target.$([guid]::NewGuid()).tmp"
    try { [IO.File]::WriteAllBytes($temp,$proof); [IO.File]::Move($temp,$target) }
    finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}
function Test-ArcProof([guid]$ID, [string]$Path, [byte[]]$RecordBytes) {
    try {
        Add-Type -AssemblyName System.Security
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $hash = [BitConverter]::ToString($sha.ComputeHash($RecordBytes)).Replace('-','') } finally { $sha.Dispose() }
        $expected = "ARC-v22:${ID}:$hash"
        $actual = [Text.Encoding]::UTF8.GetString([Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes((Get-ArcProofPath $ID)), $null, [Security.Cryptography.DataProtectionScope]::CurrentUser))
        return ($actual -ceq $expected)
    } catch { return $false }
}
