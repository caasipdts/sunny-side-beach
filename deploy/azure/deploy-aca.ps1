$ErrorActionPreference = 'Stop'

$EnvFile = Join-Path $PSScriptRoot '.env'
$TemplateFile = Join-Path $PSScriptRoot 'containerapp.odoo.template.yaml'
$LegacyOutputFile = Join-Path $PSScriptRoot '.containerapp.odoo.rendered.yaml'
$ResourceGroup = 'rg-jordan'
$ContainerApp = 'odoo-web'
$TempYaml = Join-Path ([System.IO.Path]::GetTempPath()) (
    'sunnyside-aca-{0}.yaml' -f [guid]::NewGuid().ToString('N')
)

if (-not (Test-Path -LiteralPath $EnvFile)) {
    throw "Missing $EnvFile"
}
if (-not (Test-Path -LiteralPath $TemplateFile)) {
    throw "Missing $TemplateFile"
}

$Vars = @{}
Get-Content -LiteralPath $EnvFile | ForEach-Object {
    $line = $_.Trim()
    if ($line -and -not $line.StartsWith('#') -and $line.Contains('=')) {
        $parts = $line.Split('=', 2)
        $Vars[$parts[0].Trim()] = $parts[1].Trim().Trim('"').Trim("'")
    }
}

# Keep existing deployments on the device ID used by the worker config unless
# the operator explicitly chose another ID in deploy/azure/.env.
if (-not $Vars.ContainsKey('SYNC_DEVICE_ID') -or -not $Vars['SYNC_DEVICE_ID']) {
    $Vars['SYNC_DEVICE_ID'] = 'reception-laptop'
}
if ($Vars['SYNC_DEVICE_ID'] -notmatch '^[A-Za-z0-9._-]{1,80}$') {
    throw 'SYNC_DEVICE_ID must contain only letters, numbers, dots, underscores, or hyphens.'
}

$WorkerConfigFile = Join-Path $PSScriptRoot 'secrets/worker.ini'
$WorkerTokenFile = Join-Path $PSScriptRoot 'secrets/sync_device_token'
if (-not $Vars['SYNC_DEVICE_TOKEN'] -or -not (Test-Path -LiteralPath $WorkerConfigFile) -or -not (Test-Path -LiteralPath $WorkerTokenFile)) {
    throw 'Azure sync setup is incomplete. Check the ignored .env and deploy/azure/secrets files.'
}
$workerToken = (Get-Content -LiteralPath $WorkerTokenFile -Raw).Trim()
if ($workerToken.Length -lt 32 -or -not [string]::Equals(
    $Vars['SYNC_DEVICE_TOKEN'], $workerToken, [System.StringComparison]::Ordinal
)) {
    throw 'SYNC_DEVICE_TOKEN in deploy/azure/.env must match deploy/azure/secrets/sync_device_token.'
}

$workerSection = ''
$workerCloudConfig = @{}
foreach ($line in Get-Content -LiteralPath $WorkerConfigFile) {
    $trimmed = $line.Trim()
    if ($trimmed -match '^\[(.+)\]$') {
        $workerSection = $Matches[1].ToLowerInvariant()
    } elseif ($workerSection -eq 'cloud' -and $trimmed -match '^([^=]+?)\s*=\s*(.*)$') {
        $workerCloudConfig[$Matches[1].Trim().ToLowerInvariant()] = $Matches[2].Trim()
    }
}
if (-not [string]::Equals(
    $workerCloudConfig['device_id'], $Vars['SYNC_DEVICE_ID'], [System.StringComparison]::Ordinal
)) {
    throw 'The worker cloud.device_id in deploy/azure/secrets/worker.ini must match SYNC_DEVICE_ID in deploy/azure/.env.'
}
if ($workerCloudConfig['token_file'] -ne '/run/secrets/sync_device_token') {
    throw 'The worker cloud.token_file must be /run/secrets/sync_device_token for the Azure worker Compose mount.'
}

$subscriptionId = (& az account show --query 'id' -o tsv).Trim()
if ($LASTEXITCODE -ne 0 -or -not $subscriptionId) {
    throw 'Azure CLI is not logged in. Run az login and select the deployment subscription.'
}
$Vars['SUBSCRIPTION_ID'] = $subscriptionId

# Do not leave the rendered manifest, which contains secret values, in the repo.
try {
    $acrName = $Vars['ACR_LOGIN_SERVER'] -replace '\.azurecr\.io$', ''
    if (-not $acrName -or $acrName -eq $Vars['ACR_LOGIN_SERVER']) {
        throw 'ACR_LOGIN_SERVER must be the registry host ending in .azurecr.io.'
    }
    $imageTag = 'deploy-{0}-{1}' -f [DateTime]::UtcNow.ToString('yyyyMMddHHmmss'), ([guid]::NewGuid().ToString('N').Substring(0, 8))
    $repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    Write-Host "Building Odoo image '$acrName.azurecr.io/sunnyside-odoo:$imageTag' in Azure Container Registry..."
    & az acr build `
        --registry $acrName `
        --image "sunnyside-odoo:$imageTag" `
        --file 'deploy/azure/Dockerfile.odoo' `
        $repoRoot
    if ($LASTEXITCODE -ne 0) {
        throw 'Odoo image build failed in Azure Container Registry.'
    }
    $Vars['IMAGE_TAG'] = $imageTag

    $content = Get-Content -LiteralPath $TemplateFile -Raw
    foreach ($entry in $Vars.GetEnumerator()) {
        $content = $content.Replace('${' + $entry.Key + '}', $entry.Value)
    }
    if ($content -match '\$\{[A-Z0-9_]+\}') {
        throw 'The Azure template still contains unresolved variables. Check deploy/azure/.env.'
    }
    Set-Content -LiteralPath $TempYaml -Value $content -NoNewline

    $null = & az containerapp show `
        --name $ContainerApp `
        --resource-group $ResourceGroup `
        --query 'name' -o tsv 2>$null
    $exists = $LASTEXITCODE -eq 0

    if ($exists) {
        Write-Host "Updating Azure Container App '$ContainerApp'..."
        & az containerapp update `
            --name $ContainerApp `
            --resource-group $ResourceGroup `
            --yaml $TempYaml
    } else {
        Write-Host "Creating Azure Container App '$ContainerApp'..."
        & az containerapp create `
            --name $ContainerApp `
            --resource-group $ResourceGroup `
            --yaml $TempYaml
    }
    if ($LASTEXITCODE -ne 0) {
        throw 'Azure Container App deployment failed.'
    }

    $latestRevision = ''
    $readyRevision = ''
    for ($attempt = 1; $attempt -le 36; $attempt++) {
        $latestRevision = (& az containerapp show `
            --name $ContainerApp `
            --resource-group $ResourceGroup `
            --query 'properties.latestRevisionName' -o tsv 2>$null).Trim()
        $readyRevision = (& az containerapp show `
            --name $ContainerApp `
            --resource-group $ResourceGroup `
            --query 'properties.latestReadyRevisionName' -o tsv 2>$null).Trim()
        if ($LASTEXITCODE -eq 0 -and $latestRevision -and $latestRevision -eq $readyRevision) {
            Write-Host "Revision '$latestRevision' is ready."
            break
        }
        $reportedLatest = if ($latestRevision) { $latestRevision } else { '<pending>' }
        $reportedReady = if ($readyRevision) { $readyRevision } else { '<none>' }
        Write-Host "Waiting for Azure revision readiness ($attempt/36): latest=$reportedLatest, ready=$reportedReady. Checking again in 10 seconds."
        Start-Sleep -Seconds 10
    }
    if (-not $latestRevision -or $latestRevision -ne $readyRevision) {
        throw 'The Azure Odoo revision did not become ready within six minutes; sync device was not registered.'
    }

    # The ACA template mounts this exact token file and exports these values.
    # This idempotent Odoo shell script creates/updates the device row in the
    # Azure-backed sunnyside_cloud database with SHA-256(token).
    $registrationCommand = 'odoo shell --config=/run/secrets/odoo.conf --database=sunnyside_cloud --no-http --shell-interface=python --shell-file=/mnt/extra-addons/sunnyside_sync/scripts/register_sync_device.py'
    Write-Host 'Revision is ready. Registering the sync device in Odoo (this step runs through Azure Container Apps exec)...'
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        # az containerapp exec writes its normal interactive-session notice to
        # stderr. Capture it without letting PowerShell terminate before we can
        # verify the Odoo shell's registration success marker.
        $ErrorActionPreference = 'Continue'
        $registrationOutput = & az containerapp exec `
            --name $ContainerApp `
            --resource-group $ResourceGroup `
            --container odoo `
            --command $registrationCommand 2>&1
        $registrationExitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    $registrationText = ($registrationOutput | Out-String)
    $registrationMarker = "Registered synchronization device: $($Vars['SYNC_DEVICE_ID'])"
    if ($registrationExitCode -ne 0 -or -not $registrationText.Contains($registrationMarker)) {
        throw 'Azure deployment succeeded, but sync-device registration failed. Rerun this script after resolving ACA exec access.'
    }
    Write-Host 'Sync device registration completed.'

    $WorkerComposeFile = Join-Path $PSScriptRoot 'docker-compose.worker.yml'
    if (Get-Command docker -ErrorAction SilentlyContinue) {
        $runningWorker = & docker compose -f $WorkerComposeFile ps --status running -q sunnyside-sync-worker 2>$null
        if ($LASTEXITCODE -eq 0 -and $runningWorker) {
            & docker compose -f $WorkerComposeFile restart sunnyside-sync-worker
            if ($LASTEXITCODE -ne 0) {
                throw 'The Azure device was registered, but the local worker restart failed.'
            }
            Write-Output 'Restarted the running local sync worker.'
        } else {
            Write-Warning 'Sync device is registered. Start or restart the local worker on its Docker host.'
        }
    } else {
        Write-Warning 'Sync device is registered. Docker is unavailable here; restart the local worker on its Docker host.'
    }

    Write-Output "Azure Odoo deployed and sync device '$($Vars['SYNC_DEVICE_ID'])' registered in sunnyside_cloud."
}
finally {
    if (Test-Path -LiteralPath $TempYaml) {
        Remove-Item -LiteralPath $TempYaml -Force
    }
    if (Test-Path -LiteralPath $LegacyOutputFile) {
        Remove-Item -LiteralPath $LegacyOutputFile -Force
    }
}
