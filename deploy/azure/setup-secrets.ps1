$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$secrets = Join-Path $root 'secrets'
$envFile = Join-Path $root '.env'

function New-RandomSecret {
    $bytes = New-Object byte[] 48
    $generator = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $generator.GetBytes($bytes)
    }
    finally {
        $generator.Dispose()
    }
    return [Convert]::ToBase64String($bytes)
}

# Create secrets directory if missing
if (-not (Test-Path $secrets)) {
    New-Item -ItemType Directory -Path $secrets | Out-Null
}

# Reuse existing sync_device_token from deploy/cloud/secrets if present so local worker stays paired,
# otherwise generate a fresh cryptographically random 48-byte Base64 token.
$cloudTokenPath = Join-Path (Split-Path -Parent $root) 'cloud\secrets\sync_device_token'
$azureTokenPath = Join-Path $secrets 'sync_device_token'

if (Test-Path $azureTokenPath) {
    $deviceToken = (Get-Content $azureTokenPath -Raw).Trim()
} elseif (Test-Path $cloudTokenPath) {
    $deviceToken = (Get-Content $cloudTokenPath -Raw).Trim()
    Set-Content -Path $azureTokenPath -Value $deviceToken -NoNewline -Encoding ascii
    Write-Output "Copied existing sync_device_token from deploy/cloud/secrets so reception-laptop stays paired."
} else {
    $deviceToken = New-RandomSecret
    Set-Content -Path $azureTokenPath -Value $deviceToken -NoNewline -Encoding ascii
}

$postgresPassword = New-RandomSecret
$masterPassword   = New-RandomSecret

Set-Content -Path (Join-Path $secrets 'postgres_password') -Value $postgresPassword -NoNewline -Encoding ascii

# Helper to set or update a KEY=VALUE line in deploy/azure/.env without wiping existing ACR/PG vars
function Set-EnvVar {
    param([string]$Path, [string]$Key, [string]$Value)
    $lines = if (Test-Path $Path) { @(Get-Content $Path) } else { @() }
    $updated = $false
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^\s*$([regex]::Escape($Key))\s*=") {
            $lines[$i] = "$Key=$Value"
            $updated = $true
        }
    }
    if (-not $updated) {
        $lines += "$Key=$Value"
    }
    Set-Content -Path $Path -Value $lines -Encoding ascii
}

# The device identity is non-secret and must be shared by the ACA cloud app,
# the worker config, and the sunnyside.sync.device database record.
$syncDeviceId = 'reception-laptop'
if (Test-Path $envFile) {
    $configuredDeviceId = Get-Content $envFile | Where-Object { $_ -match '^\s*SYNC_DEVICE_ID\s*=' } | Select-Object -Last 1
    if ($configuredDeviceId -match '^\s*SYNC_DEVICE_ID\s*=\s*(.+?)\s*$') {
        $syncDeviceId = $Matches[1].Trim().Trim('"').Trim("'")
    }
}
if (-not $syncDeviceId) {
    $syncDeviceId = 'reception-laptop'
}
Set-EnvVar -Path $envFile -Key 'SYNC_DEVICE_ID' -Value $syncDeviceId

# Populate/update secret keys in deploy/azure/.env
Set-EnvVar -Path $envFile -Key 'PG_PASSWORD'       -Value $postgresPassword
Set-EnvVar -Path $envFile -Key 'ODOO_ADMIN_PASSWD' -Value $masterPassword
Set-EnvVar -Path $envFile -Key 'SYNC_DEVICE_TOKEN' -Value $deviceToken

# Ensure placeholders exist for Azure resources if .env was newly created
$existingContent = if (Test-Path $envFile) { Get-Content $envFile -Raw } else { '' }
foreach ($placeholder in @(
    'ACR_NAME=',
    'ACR_LOGIN_SERVER=',
    'ACR_USERNAME=',
    'ACR_PASSWORD=',
    'PG_SERVER_NAME='
)) {
    $k = $placeholder.TrimEnd('=')
    if ($existingContent -notmatch "(?m)^\s*$k\s*=") {
        Add-Content -Path $envFile -Value $placeholder -Encoding ascii
    }
}

Write-Output 'Azure secrets generated and written to deploy/azure/.env and deploy/azure/secrets/.'
Write-Output 'Verify ACR_* and PG_SERVER_NAME in deploy/azure/.env before running deploy-aca.ps1.'
