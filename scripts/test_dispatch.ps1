# Smoke test matrix-dispatch with a synthetic Hermes OpenAI payload.
$ErrorActionPreference = "Stop"
$DispatchUrl = if ($env:DISPATCH_URL) { $env:DISPATCH_URL } else { "http://localhost:8090" }
$Key = if ($env:GATEWAY_PROXY_KEY) { $env:GATEWAY_PROXY_KEY } else { "spike-secret" }

$body = @{
  model = "hermes-agent"
  stream = $false
  messages = @(
    @{
      role = "system"
      content = "## Current Session Context`n**Source:** Matrix (DM with tester)`n**User:** tester`nBack to this chat (!TESTroom:localhost)"
    }
    @{
      role = "user"
      content = "привет dispatch"
    }
  )
} | ConvertTo-Json -Depth 6

$utf8Body = [System.Text.Encoding]::UTF8.GetBytes($body)
$resp = Invoke-RestMethod -Uri "$DispatchUrl/v1/chat/completions" -Method Post `
  -Headers @{ Authorization = "Bearer $Key" } `
  -ContentType "application/json; charset=utf-8" -Body $utf8Body

$text = $resp.choices[0].message.content
Write-Host $text
if ($text -notmatch "@tester:localhost") { throw "matrix_user_id not in reply" }
if ($text -notmatch "!TESTroom:localhost") { throw "room_id not in reply" }
if ($text -notmatch "dispatch") { throw "user text not in reply" }
if ($text -match "@tester:localhost\)") { throw "matrix_user_id has trailing paren" }
if ($text -match "Hermes spike stub: OpenAI") { throw "still echoing OpenAI diagnostic" }
Write-Host "OK: dispatch smoke test passed"
