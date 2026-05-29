#Requires -Version 5.1
<#
.SYNOPSIS
  Register @tester and @hermes_bot on local Synapse and update .env with tokens.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$EnvFile = Join-Path $RepoRoot ".env"
$SynapsePort = if ($env:SYNAPSE_HOST_PORT) { $env:SYNAPSE_HOST_PORT } else { "8008" }
$HomeserverUrl = if ($env:MATRIX_PUBLIC_URL) { $env:MATRIX_PUBLIC_URL } else { "http://localhost:$SynapsePort" }
$ServerName = "localhost"
$RegSecret = "spike_reg_secret_local_dev_only"

$Users = @(
    @{ Localpart = "tester"; Password = "tester_spike_dev_pass"; IsAdmin = $true }
    @{ Localpart = "hermes_bot"; Password = "hermes_bot_spike_dev_pass"; IsAdmin = $false }
)

function Wait-SynapseReady {
    param([int]$MaxSeconds = 180)
    $deadline = (Get-Date).AddSeconds($MaxSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $r = Invoke-WebRequest -Uri "$HomeserverUrl/_matrix/client/versions" -UseBasicParsing -TimeoutSec 5
            if ($r.StatusCode -eq 200) { return }
        } catch {
            Start-Sleep -Seconds 3
        }
    }
    throw "Synapse not ready at $HomeserverUrl after ${MaxSeconds}s"
}

function Register-User {
    param(
        [string]$Localpart,
        [string]$Password,
        [bool]$IsAdmin
    )

    $nonce = (Invoke-RestMethod -Uri "$HomeserverUrl/_synapse/admin/v1/register" -Method Get).nonce
    $adminFlag = if ($IsAdmin) { "admin" } else { "notadmin" }
    $msg = "$nonce`0$Localpart`0$Password`0$adminFlag"
    $mac = [System.Security.Cryptography.HMACSHA1]::new([Text.Encoding]::UTF8.GetBytes($RegSecret))
    $digest = -join ($mac.ComputeHash([Text.Encoding]::UTF8.GetBytes($msg)) | ForEach-Object { $_.ToString("x2") })

    $body = @{
        nonce     = $nonce
        username  = $Localpart
        password  = $Password
        admin     = $IsAdmin
        mac       = $digest
    } | ConvertTo-Json

    try {
        $result = Invoke-RestMethod -Uri "$HomeserverUrl/_synapse/admin/v1/register" -Method Post -Body $body -ContentType "application/json"
        return $result
    } catch {
        Write-Host "Register skipped for ${Localpart} (user may already exist): $($_.Exception.Message)"
        return $null
    }
}

function Get-AccessToken {
    param(
        [string]$Localpart,
        [string]$Password,
        [string]$DeviceId = ""
    )

    $loginBody = @{
        type       = "m.login.password"
        identifier = @{
            type = "m.id.user"
            user = "@${Localpart}:${ServerName}"
        }
        password   = $Password
        initial_device_display_name = "Hermes Spike ($Localpart)"
    }
    if ($DeviceId) {
        $loginBody["device_id"] = $DeviceId
    }

    $login = Invoke-RestMethod -Uri "$HomeserverUrl/_matrix/client/v3/login" -Method Post -Body ($loginBody | ConvertTo-Json -Depth 5) -ContentType "application/json"
    return $login.access_token
}

function Set-EnvValue {
    param(
        [string]$Content,
        [string]$Key,
        [string]$Value
    )
    $pattern = "(?m)^$([regex]::Escape($Key))=.*$"
    $line = "$Key=$Value"
    if ($Content -match $pattern) {
        return [regex]::Replace($Content, $pattern, $line)
    }
    return ($Content.TrimEnd() + "`n$line`n")
}

Write-Host "==> Waiting for Synapse at $HomeserverUrl"
Wait-SynapseReady

$tokens = @{}
foreach ($u in $Users) {
    Write-Host "Registering @$($u.Localpart):$ServerName ..."
    Register-User -Localpart $u.Localpart -Password $u.Password -IsAdmin $u.IsAdmin | Out-Null
    $deviceId = if ($u.Localpart -eq "hermes_bot") { "HERMES_SPIKE" } else { "" }
    $token = Get-AccessToken -Localpart $u.Localpart -Password $u.Password -DeviceId $deviceId
    $tokens[$u.Localpart] = $token
    Write-Host "  access_token for $($u.Localpart): $($token.Substring(0, [Math]::Min(12, $token.Length)))..."
}

if (-not (Test-Path $EnvFile)) {
    Copy-Item (Join-Path $RepoRoot ".env.example") $EnvFile
}

$envContent = Get-Content -Raw -Encoding UTF8 $EnvFile
$envContent = Set-EnvValue $envContent "MATRIX_HOMESERVER" "http://synapse:8008"
$envContent = Set-EnvValue $envContent "MATRIX_PUBLIC_URL" $HomeserverUrl
$envContent = Set-EnvValue $envContent "MATRIX_USER_ID" "@hermes_bot:$ServerName"
# Prefer password login so Hermes can bind MATRIX_DEVICE_ID cleanly; keep token for API tests.
$envContent = Set-EnvValue $envContent "MATRIX_ACCESS_TOKEN" $tokens["hermes_bot"]
$envContent = Set-EnvValue $envContent "MATRIX_PASSWORD" $Users[1].Password
$envContent = Set-EnvValue $envContent "MATRIX_DEVICE_ID" "HERMES_SPIKE"
$envContent = Set-EnvValue $envContent "MATRIX_ALLOWED_USERS" "@tester:$ServerName"
$envContent = Set-EnvValue $envContent "SPIKE_TESTER_USER" "@tester:$ServerName"
$envContent = Set-EnvValue $envContent "SPIKE_TESTER_PASSWORD" $Users[0].Password
$envContent = Set-EnvValue $envContent "SPIKE_TESTER_ACCESS_TOKEN" $tokens["tester"]
$envContent = Set-EnvValue $envContent "SPIKE_HERMES_BOT_PASSWORD" $Users[1].Password
$envContent = Set-EnvValue $envContent "MATRIX_ENCRYPTION" "true"
$envContent = Set-EnvValue $envContent "MATRIX_REQUIRE_MENTION" "true"

Set-Content -Path $EnvFile -Value $envContent.TrimEnd() -Encoding UTF8
Write-Host "==> Updated $EnvFile for Hermes bot and tester allow-list"
