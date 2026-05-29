#Requires -Version 5.1
<#
.SYNOPSIS
  Automated spike tests for Synapse + stub (+ Hermes when configured). Writes docs/spike-run-report.md.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = "Continue"

$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$ReportPath = Join-Path $RepoRoot "docs\spike-run-report.md"
$ResultsTemplate = Join-Path $RepoRoot "docs\results-template.md"
$EnvFile = Join-Path $RepoRoot ".env"

$StubUrl = if ($env:STUB_URL) { $env:STUB_URL } else { "http://localhost:8080" }
$SynapsePort = if ($env:SYNAPSE_HOST_PORT) { $env:SYNAPSE_HOST_PORT } else { "8008" }
$SynapseUrl = if ($env:MATRIX_PUBLIC_URL) { $env:MATRIX_PUBLIC_URL } else { "http://localhost:$SynapsePort" }
$ElementUrl = if ($env:ELEMENT_URL) { $env:ELEMENT_URL } else { "http://localhost:8081" }
$ProxyKey = if ($env:GATEWAY_PROXY_KEY) { $env:GATEWAY_PROXY_KEY } else { "spike-secret" }

$Results = [System.Collections.Generic.List[object]]::new()
$StartedAt = Get-Date

function Add-Result {
    param(
        [string]$Name,
        [bool]$Ok,
        [string]$Detail = ""
    )
    $script:Results.Add([pscustomobject]@{
            Name   = $Name
            Status = if ($Ok) { "PASS" } else { "FAIL" }
            Detail = $Detail
        })
    $color = if ($Ok) { "Green" } else { "Red" }
    Write-Host ("[{0}] {1}" -f $(if ($Ok) { "PASS" } else { "FAIL" }), $Name) -ForegroundColor $color
    if ($Detail) { Write-Host "      $Detail" }
}

function Load-DotEnv {
    if (-not (Test-Path $EnvFile)) { return }
    Get-Content $EnvFile | ForEach-Object {
        if ($_ -match '^\s*([^#][^=]+)=(.*)$') {
            $k = $matches[1].Trim()
            $v = $matches[2].Trim()
            if (-not [string]::IsNullOrEmpty($k)) { Set-Item -Path "Env:$k" -Value $v }
        }
    }
}

function Wait-HttpOk {
    param(
        [string]$Url,
        [int]$MaxSeconds = 120
    )
    $deadline = (Get-Date).AddSeconds($MaxSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 5
            if ($r.StatusCode -ge 200 -and $r.StatusCode -lt 300) { return $true }
        } catch { Start-Sleep -Seconds 2 }
    }
    return $false
}

Load-DotEnv
if ($env:GATEWAY_PROXY_KEY) { $ProxyKey = $env:GATEWAY_PROXY_KEY }

Write-Host "==> Spike automated tests"
Write-Host "    Stub:    $StubUrl"
Write-Host "    Synapse: $SynapseUrl"
Write-Host "    Element: $ElementUrl"

# --- Infrastructure ---
Add-Result "stub /health" (Wait-HttpOk "$StubUrl/health") $(if (-not $?) { "timeout" })
Add-Result "synapse /_matrix/client/versions" (Wait-HttpOk "$SynapseUrl/_matrix/client/versions")
Add-Result "synapse /health" (Wait-HttpOk "$SynapseUrl/health")
try {
    $el = Invoke-WebRequest -Uri $ElementUrl -UseBasicParsing -TimeoutSec 10
    Add-Result "element-web HTTP" ($el.StatusCode -eq 200) "status=$($el.StatusCode)"
} catch {
    Add-Result "element-web HTTP" $false $_.Exception.Message
}

# --- Stub API ---
try {
    $health = Invoke-RestMethod -Uri "$StubUrl/health" -TimeoutSec 10
    Add-Result "stub health JSON" ($health.status -eq "ok") ($health | ConvertTo-Json -Compress)
} catch {
    Add-Result "stub health JSON" $false $_.Exception.Message
}

try {
    $body = @{
        model    = "spike-test"
        stream   = $false
        messages = @(@{ role = "user"; content = "Spike automated proxy test" })
    } | ConvertTo-Json -Depth 5
    $headers = @{
        Authorization      = "Bearer $ProxyKey"
        "Content-Type"     = "application/json"
        "X-Hermes-Session-Id" = "spike-auto-session"
    }
    $chat = Invoke-RestMethod -Uri "$StubUrl/v1/chat/completions" -Method Post -Body $body -Headers $headers -TimeoutSec 30
    $content = $chat.choices[0].message.content
    Add-Result "stub POST /v1/chat/completions" ($null -ne $content) ($content.Substring(0, [Math]::Min(120, $content.Length)))
} catch {
    Add-Result "stub POST /v1/chat/completions" $false $_.Exception.Message
}

try {
    $envelope = @{
        platform        = "matrix"
        matrix_user_id  = "@tester:localhost"
        room_id         = "!spike:localhost"
        event_id        = '$spike_event'
        thread_id       = $null
        session_id      = "matrix:@tester:localhost:!spike:localhost"
        message_type    = "text"
        text            = "Spike envelope automation"
        media           = @()
        metadata        = @{ encrypted = $false; is_direct = $true; is_thread = $false }
    } | ConvertTo-Json -Depth 6
    $envResp = Invoke-RestMethod -Uri "$StubUrl/matrix/events" -Method Post -Body $envelope -ContentType "application/json" -Headers @{ Authorization = "Bearer $ProxyKey" } -TimeoutSec 30
    Add-Result "stub POST /matrix/events" ($envResp.type -eq "text") ($envResp.text.Substring(0, [Math]::Min(100, $envResp.text.Length)))
} catch {
    Add-Result "stub POST /matrix/events" $false $_.Exception.Message
}

try {
    $events = Invoke-RestMethod -Uri "$StubUrl/debug/events?limit=5" -TimeoutSec 10
    Add-Result "stub debug/events log" ($events.events.Count -ge 1) "count=$($events.events.Count)"
} catch {
    Add-Result "stub debug/events log" $false $_.Exception.Message
}

# --- Matrix auth ---
$testerToken = $env:SPIKE_TESTER_ACCESS_TOKEN
$botToken = $env:MATRIX_ACCESS_TOKEN
if ([string]::IsNullOrWhiteSpace($testerToken) -and (Test-Path $EnvFile)) { Load-DotEnv; $testerToken = $env:SPIKE_TESTER_ACCESS_TOKEN; $botToken = $env:MATRIX_ACCESS_TOKEN }

if ($testerToken) {
    try {
        $whoami = Invoke-RestMethod -Uri "$SynapseUrl/_matrix/client/v3/account/whoami" -Headers @{ Authorization = "Bearer $testerToken" } -TimeoutSec 15
        Add-Result "matrix tester whoami" ($whoami.user_id -match "tester") $whoami.user_id
    } catch {
        Add-Result "matrix tester whoami" $false $_.Exception.Message
    }
} else {
    Add-Result "matrix tester whoami" $false "SPIKE_TESTER_ACCESS_TOKEN not set (run matrix_register_users.ps1)"
}

if ($botToken) {
    try {
        $whoamiBot = Invoke-RestMethod -Uri "$SynapseUrl/_matrix/client/v3/account/whoami" -Headers @{ Authorization = "Bearer $botToken" } -TimeoutSec 15
        Add-Result "matrix hermes_bot whoami" ($whoamiBot.user_id -match "hermes_bot") $whoamiBot.user_id
    } catch {
        Add-Result "matrix hermes_bot whoami" $false $_.Exception.Message
    }
} else {
    Add-Result "matrix hermes_bot whoami" $false "MATRIX_ACCESS_TOKEN not set"
}

# --- Hermes container ---
try {
    $hermesLogs = docker logs hermes-matrix-gateway-spike --tail 60 2>&1 | Out-String
    $hermesFailed = $hermesLogs -match "failed to connect|No messaging platforms enabled|Matrix: failed"
    $hermesStarted = $hermesLogs -match "Hermes Gateway Starting"
    $snippet = ($hermesLogs -split "`n" | Select-Object -Last 4) -join " | "
    Add-Result "hermes container running" ((-not $hermesFailed) -and $hermesStarted) $snippet
} catch {
    Add-Result "hermes container running" $false $_.Exception.Message
}

# --- Docker status ---
$composePs = ""
try {
    Push-Location $RepoRoot
    $composePs = docker compose --profile full ps 2>&1 | Out-String
    Add-Result "docker compose ps" ($composePs -match "synapse-spike") $composePs
} catch {
    Add-Result "docker compose ps" $false $_.Exception.Message
} finally {
    Pop-Location
}

$passCount = @($Results | Where-Object { $_.Status -eq "PASS" }).Count
$failCount = @($Results | Where-Object { $_.Status -eq "FAIL" }).Count
$endedAt = Get-Date

$report = @"
# Spike run report (automated)

| Field | Value |
|---|---|
| Started | $($StartedAt.ToString("yyyy-MM-dd HH:mm:ss")) |
| Finished | $($endedAt.ToString("yyyy-MM-dd HH:mm:ss")) |
| Duration | $([int]($endedAt - $StartedAt).TotalSeconds)s |
| PASS | $passCount |
| FAIL | $failCount |
| Stub URL | $StubUrl |
| Synapse URL | $SynapseUrl |
| Element URL | $ElementUrl |

## Test results

| Test | Status | Detail |
|---|---|---|
$(
    ($Results | ForEach-Object {
        "| $($_.Name) | $($_.Status) | $($_.Detail -replace '\|','/') |"
    }) -join "`n"
)

## Docker compose (profile full)

``````text
$composePs
``````

## Hermes / stub notes

- Matrix E2EE and DM scenarios require manual checks in Element ($ElementUrl).
- Fill scenario tables in ``docs/results-template.md`` after manual Matrix tests.
- Stub event log: ``$StubUrl/debug/events?limit=20``

## Next steps

1. Open Element, log in as ``@tester:localhost`` (password in ``.env`` → ``SPIKE_TESTER_PASSWORD``).
2. Start DM with ``@hermes_bot:localhost``, send a mention message.
3. Verify stub received OpenAI-compatible payload and bot replied.
4. Copy findings into ``docs/results-template.md``.

"@

Set-Content -Path $ReportPath -Value $report.TrimEnd() -Encoding UTF8

# Update results-template.md environment rows by line number (section 1 table)
if (Test-Path $ResultsTemplate) {
    $tplLines = @(Get-Content -Path $ResultsTemplate -Encoding UTF8)
    $date = $endedAt.ToString("yyyy-MM-dd")
    $os = [Environment]::OSVersion.VersionString
    if ($tplLines.Count -ge 12) {
        $parts = $tplLines[6] -split '\|', 0, 'SimpleMatch'
        if ($parts.Count -ge 3) { $tplLines[6] = "|$($parts[1])| $date |" }
        $tplLines[7] = "| Matrix homeserver | $SynapseUrl (server_name localhost) |"
        $parts = $tplLines[8] -split '\|', 0, 'SimpleMatch'
        if ($parts.Count -ge 3) { $tplLines[8] = "|$($parts[1])| Element $ElementUrl |" }
        $tplLines[10] = "| Docker host OS | $os |"
        $tplLines[11] = "| E2EE | $($env:MATRIX_ENCRYPTION) |"
    }
    [System.IO.File]::WriteAllLines($ResultsTemplate, $tplLines, [System.Text.UTF8Encoding]::new($false))
}

Write-Host ""
Write-Host "==> Report written: $ReportPath"
Write-Host "    PASS=$passCount FAIL=$failCount"
if ($failCount -gt 0) { exit 1 }
exit 0
