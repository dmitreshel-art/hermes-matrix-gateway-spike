#Requires -Version 5.1
<#
.SYNOPSIS
  Prepare Synapse signing key and patch secrets in homeserver.yaml for local spike.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$SynapseDir = Join-Path $RepoRoot "infra\synapse"
$SigningKeyPath = Join-Path $SynapseDir "localhost.signing.key"
$HomeserverYaml = Join-Path $SynapseDir "homeserver.yaml"

function New-RandomSecret {
    param([int]$Length = 48)
    $bytes = New-Object byte[] $Length
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    return [Convert]::ToBase64String($bytes).TrimEnd('=').Replace('+', '0').Replace('/', '1').Substring(0, [Math]::Min($Length, 43))
}

Write-Host "==> Synapse spike init ($SynapseDir)"

if (-not (Test-Path $SigningKeyPath)) {
    Write-Host "Generating signing key via matrixdotorg/synapse (temp dir, does not overwrite homeserver.yaml) ..."
    $TempDir = Join-Path $env:TEMP ("synapse-spike-init-" + [guid]::NewGuid().ToString("n"))
    New-Item -ItemType Directory -Path $TempDir -Force | Out-Null
    try {
        $genExit = 0
        docker run --rm `
            -v "${TempDir}:/data" `
            -e SYNAPSE_SERVER_NAME=localhost `
            -e SYNAPSE_REPORT_STATS=no `
            matrixdotorg/synapse:latest generate 2>&1 | ForEach-Object { Write-Host $_ }
        if ($LASTEXITCODE -ne 0) { throw "synapse generate failed with exit code $LASTEXITCODE" }

        $generatedKey = Get-ChildItem -Path $TempDir -Filter "*.signing.key" | Select-Object -First 1
        if (-not $generatedKey) {
            throw "Signing key was not created in temp dir $TempDir"
        }
        Copy-Item -Force $generatedKey.FullName $SigningKeyPath
        Write-Host "Signing key ready: $SigningKeyPath"
    } finally {
        Remove-Item -Recurse -Force $TempDir -ErrorAction SilentlyContinue
    }
} else {
    Write-Host "Signing key already exists: $SigningKeyPath"
}

$content = Get-Content -Raw -Encoding UTF8 $HomeserverYaml
$patched = $false

if ($content -match 'REPLACE_ME_MACAROON') {
    $macaroon = New-RandomSecret -Length 48
    $content = $content -replace 'REPLACE_ME_MACAROON', $macaroon
    $patched = $true
    Write-Host "Patched macaroon_secret_key"
}

if ($content -match 'REPLACE_ME_FORM') {
    $form = New-RandomSecret -Length 48
    $content = $content -replace 'REPLACE_ME_FORM', $form
    $patched = $true
    Write-Host "Patched form_secret"
}

if ($patched) {
    Set-Content -Path $HomeserverYaml -Value $content -Encoding UTF8 -NoNewline
    Write-Host "Updated $HomeserverYaml"
} else {
    Write-Host "Secrets already patched in homeserver.yaml"
}

function Test-TcpPortFree {
    param([int]$Port)
    $conn = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
    return -not $conn
}

$SynapseHostPort = if ($env:SYNAPSE_HOST_PORT) { [int]$env:SYNAPSE_HOST_PORT } elseif (Test-TcpPortFree -Port 8008) { 8008 } else { 18008 }
$PublicBase = "http://localhost:$SynapseHostPort"
Write-Host "Using Synapse host port $SynapseHostPort (public_baseurl $PublicBase)"

$elementConfig = Join-Path $RepoRoot "infra\element\config.json"
if (Test-Path $elementConfig) {
    $ec = Get-Content -Raw -Encoding UTF8 $elementConfig
    $ec = $ec -replace '"base_url":\s*"http://localhost:\d+"', "`"base_url`": `"$PublicBase`""
    Set-Content -Path $elementConfig -Value $ec -Encoding UTF8 -NoNewline
}

$hs = Get-Content -Raw -Encoding UTF8 $HomeserverYaml
$hs = $hs -replace 'public_baseurl:\s*http://localhost:\d+/', "public_baseurl: $PublicBase/"
Set-Content -Path $HomeserverYaml -Value $hs -Encoding UTF8 -NoNewline

$envExample = Join-Path $RepoRoot ".env.example"
if (Test-Path $envExample) {
    $ee = Get-Content -Raw -Encoding UTF8 $envExample
    $ee = $ee -replace '(?m)^SYNAPSE_HOST_PORT=.*', "SYNAPSE_HOST_PORT=$SynapseHostPort"
    $ee = $ee -replace '(?m)^MATRIX_PUBLIC_URL=.*', "MATRIX_PUBLIC_URL=$PublicBase"
    Set-Content -Path $envExample -Value $ee.TrimEnd() -Encoding UTF8
}

$envPath = Join-Path $RepoRoot ".env"
if (-not (Test-Path $envPath)) {
    Copy-Item $envExample $envPath
}
$envContent = Get-Content -Raw -Encoding UTF8 $envPath
$envContent = $envContent -replace '(?m)^SYNAPSE_HOST_PORT=.*', "SYNAPSE_HOST_PORT=$SynapseHostPort"
$envContent = $envContent -replace '(?m)^MATRIX_PUBLIC_URL=.*', "MATRIX_PUBLIC_URL=$PublicBase"
if ($envContent -notmatch '(?m)^SYNAPSE_HOST_PORT=') { $envContent += "`nSYNAPSE_HOST_PORT=$SynapseHostPort`n" }
if ($envContent -notmatch '(?m)^MATRIX_PUBLIC_URL=') { $envContent += "MATRIX_PUBLIC_URL=$PublicBase`n" }
Set-Content -Path $envPath -Value $envContent.TrimEnd() -Encoding UTF8

Write-Host "==> Synapse init complete. Start stack: docker compose --profile full up -d --build"
