#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$EnvFile = Join-Path $RepoRoot ".env"
$OutFile = Join-Path $RepoRoot "docs\.integration-test-output.json"

function Load-DotEnv {
    param([string]$Path)
    Get-Content $Path | ForEach-Object {
        if ($_ -match '^\s*([^#][^=]+)=(.*)$') {
            Set-Item -Path "Env:$($matches[1].Trim())" -Value $matches[2].Trim()
        }
    }
}

Load-DotEnv $EnvFile

$Base = $env:MATRIX_PUBLIC_URL
if (-not $Base) { $Base = "http://localhost:18008" }
$Stub = "http://localhost:8080"
$TesterUser = $env:SPIKE_TESTER_USER
$TesterToken = $env:SPIKE_TESTER_ACCESS_TOKEN
$BotUser = $env:MATRIX_USER_ID
$RequireMention = ($env:MATRIX_REQUIRE_MENTION -eq "true")

$Headers = @{ Authorization = "Bearer $TesterToken" }

function Invoke-Matrix {
    param([string]$Method, [string]$Path, [object]$Body = $null)
    $uri = "$Base/_matrix/client/v3$Path"
    $params = @{ Method = $Method; Headers = $Headers; ContentType = "application/json" }
    if ($null -ne $Body) { $params.Body = ($Body | ConvertTo-Json -Depth 10 -Compress) }
    return Invoke-RestMethod @params -Uri $uri
}

function Find-DmRoom {
    param([string]$BotId)
    try {
        $direct = Invoke-Matrix -Method GET -Path "/user/$([uri]::EscapeDataString($TesterUser))/account_data/m.direct"
        if ($direct.PSObject.Properties[$BotId]) {
            $rooms = $direct.PSObject.Properties[$BotId].Value
            if ($rooms -is [array] -and $rooms.Count -gt 0) { return $rooms[0] }
            if ($rooms) { return $rooms }
        }
    } catch { }
    return $null
}

function New-UnencryptedDm {
    param([string]$BotId)
    $body = @{
        preset  = "trusted_private_chat"
        is_direct = $true
        invite  = @($BotId)
    }
    $room = Invoke-Matrix -Method POST -Path "/createRoom" -Body $body
    return $room.room_id
}

function Send-Text {
    param([string]$RoomId, [string]$Text, [switch]$WithMention)
    $txn = [guid]::NewGuid().ToString()
    $content = @{
        msgtype = "m.text"
        body    = $Text
    }
    if ($WithMention) {
        $content["m.mentions"] = @{ user_ids = @($BotUser) }
        if ($Text -notmatch '@') {
            $content.body = "@$($BotUser.TrimStart('@')) $Text"
        }
    }
    return Invoke-Matrix -Method PUT -Path "/rooms/$([uri]::EscapeDataString($RoomId))/send/m.room.message/$txn" -Body $content
}

function Get-BotMessages {
    param([string]$RoomId, [long]$SinceTs = 0)
    $sync = Invoke-Matrix -Method GET -Path "/rooms/$([uri]::EscapeDataString($RoomId))/messages?dir=b&limit=20"
    $botMsgs = @()
    foreach ($ev in $sync.chunk) {
        if ($ev.type -eq "m.room.message" -and $ev.sender -eq $BotUser) {
            if ($SinceTs -eq 0 -or $ev.origin_server_ts -gt $SinceTs) {
                $botMsgs += $ev
            }
        }
    }
    return $botMsgs
}

$results = @{
    started_at       = (Get-Date).ToString("o")
    require_mention  = $RequireMention
    base_url         = $Base
    tests            = @{}
}

# Clear stub log
try {
    Invoke-RestMethod -Uri "$Stub/debug/clear" -Method POST | Out-Null
    $results.tests.stub_clear = "ok"
} catch {
    $results.tests.stub_clear = $_.Exception.Message
}

$beforeEvents = (Invoke-RestMethod -Uri "$Stub/debug/events?limit=1").events.Count
$sendTsMs = [long]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())

# --- DM test ---
$dmRoom = Find-DmRoom -BotId $BotUser
if (-not $dmRoom) {
    $dmRoom = New-UnencryptedDm -BotId $BotUser
    $results.tests.dm_room = "created:$dmRoom"
} else {
    $results.tests.dm_room = "existing:$dmRoom"
}

$dmText = if ($RequireMention) {
    "Spike integration DM @hermes_bot:localhost ping $(Get-Date -Format 'HH:mm:ss')"
} else {
    "Spike integration DM ping $(Get-Date -Format 'HH:mm:ss')"
}

$dmEvent = Send-Text -RoomId $dmRoom -Text $dmText -WithMention:($RequireMention)
$results.tests.dm_send_event_id = $dmEvent.event_id
$results.tests.dm_message = $dmText

Start-Sleep -Seconds 30

$afterEvents = Invoke-RestMethod -Uri "$Stub/debug/events?limit=20"
$openaiEvents = @($afterEvents.events | Where-Object { $_.kind -eq "openai_chat_completions" })
$results.tests.dm_stub_openai_count = $openaiEvents.Count
$results.tests.dm_stub_latest = if ($openaiEvents.Count -gt 0) { $openaiEvents[-1] } else { $null }

$botDmReplies = @(Get-BotMessages -RoomId $dmRoom -SinceTs $sendTsMs)
$results.tests.dm_bot_reply_count = $botDmReplies.Count
$results.tests.dm_bot_replies = @($botDmReplies | ForEach-Object { @{ event_id = $_.event_id; body = $_.content.body } })

# --- Group room test ---
$groupName = "Hermes Spike Group $(Get-Date -Format 'HHmmss')"
$groupRoom = Invoke-Matrix -Method POST -Path "/createRoom" -Body @{
    name       = $groupName
    preset     = "public_chat"
    visibility = "public"
    invite     = @($BotUser)
}
$results.tests.group_room = $groupRoom.room_id

Start-Sleep -Seconds 3
$groupText = "Spike group test @hermes_bot:localhost mention $(Get-Date -Format 'HH:mm:ss')"
$groupSendTsMs = [long]([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
$groupEvent = Send-Text -RoomId $groupRoom.room_id -Text $groupText -WithMention:$true
$results.tests.group_send_event_id = $groupEvent.event_id

Start-Sleep -Seconds 30

$afterEvents2 = Invoke-RestMethod -Uri "$Stub/debug/events?limit=30"
$openaiAll = @($afterEvents2.events | Where-Object { $_.kind -eq "openai_chat_completions" })
$results.tests.group_stub_openai_count = $openaiAll.Count
$results.tests.all_openai_events = $openaiAll

$botGroupReplies = @(Get-BotMessages -RoomId $groupRoom.room_id -SinceTs $groupSendTsMs)
$results.tests.group_bot_reply_count = $botGroupReplies.Count
$results.tests.group_bot_replies = @($botGroupReplies | ForEach-Object { @{ event_id = $_.event_id; body = $_.content.body } })

$results.finished_at = (Get-Date).ToString("o")
$results | ConvertTo-Json -Depth 12 | Set-Content -Path $OutFile -Encoding UTF8
Write-Host "Integration test output: $OutFile"
Write-Host "DM room=$dmRoom stub_openai=$($openaiEvents.Count) bot_replies=$($botDmReplies.Count)"
Write-Host "Group room=$($groupRoom.room_id) stub_openai_total=$($openaiAll.Count) bot_replies=$($botGroupReplies.Count)"
