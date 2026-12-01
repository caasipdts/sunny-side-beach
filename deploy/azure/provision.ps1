# Variables — customize names (must be globally unique for ACR, Storage, and Postgres)
$RG            = "rg-jordan"
$LOCATION      = "centralus"
$PREFIX        = "sunnyside"
$ACR_NAME      = "${PREFIX}acr$(Get-Random -Maximum 9999)"
$STORAGE_NAME  = "${PREFIX}st$(Get-Random -Maximum 9999)"
$PG_SERVER     = "${PREFIX}-pg-$(Get-Random -Maximum 9999)"
$PG_ADMIN      = "odooadmin"
$PG_PASSWORD   = "ChangeMe_StrongPassword123!"
$ENV_NAME      = "${PREFIX}-env"

# 1. Create Storage Account + File Share (for Odoo filestore) + Blob Container (for backups)
az storage account create `
  --name $STORAGE_NAME `
  --resource-group $RG `
  --location $LOCATION `
  --sku Standard_LRS `
  --kind StorageV2

$STORAGE_KEY = (az storage account keys list --resource-group $RG --account-name $STORAGE_NAME --query "[0].value" -o tsv)

az storage share create --name "odoo-filestore" --account-name $STORAGE_NAME --account-key $STORAGE_KEY --quota 10
az storage container create --name "backups" --account-name $STORAGE_NAME --account-key $STORAGE_KEY

# 2. Create PostgreSQL Flexible Server (Burstable B1ms) + 'odoo' database
az postgres flexible-server create `
  --resource-group $RG `
  --name $PG_SERVER `
  --location $LOCATION `
  --admin-user $PG_ADMIN `
  --admin-password $PG_PASSWORD `
  --sku-name Standard_B1ms `
  --tier Burstable `
  --storage-size 32 `
  --version 16 `
  --public-access 0.0.0.0

az postgres flexible-server db create --resource-group $RG --server-name $PG_SERVER --database-name "odoo"

# 3. Create Azure Container Registry (Basic) & build/push images directly in Azure
az acr create --resource-group $RG --name $ACR_NAME --sku Basic --admin-enabled true

# Optional: Build directly in ACR without pushing large layers from your local machine
# az acr build --registry $ACR_NAME --image odoo-app:latest -f Dockerfile .
# az acr build --registry $ACR_NAME --image sunnyside-worker:latest -f custom-addons/sunnyside_sync/Dockerfile.worker .

# 4. Create Container Apps Environment & link Azure Files share
az containerapp env create `
  --name $ENV_NAME `
  --resource-group $RG `
  --location $LOCATION

az containerapp env storage set `
  --name $ENV_NAME `
  --resource-group $RG `
  --storage-name "odoofilestore" `
  --azure-file-account-name $STORAGE_NAME `
  --azure-file-account-key $STORAGE_KEY `
  --azure-file-share-name "odoo-filestore" `
  --access-mode ReadWrite

# 5. Deploy Odoo Web Container App (after pushing images to ACR)
$ACR_LOGIN = "$ACR_NAME.azurecr.io"
$ACR_PASS  = (az acr credential show --name $ACR_NAME --query "passwords[0].value" -o tsv)
$PG_HOST   = "$PG_SERVER.postgres.database.azure.com"

az containerapp create `
  --name "odoo-web" `
  --resource-group $RG `
  --environment $ENV_NAME `
  --image "$ACR_LOGIN/odoo-app:latest" `
  --registry-server $ACR_LOGIN `
  --registry-username $ACR_NAME `
  --registry-password $ACR_PASS `
  --target-port 8069 `
  --ingress external `
  --min-replicas 1 `
  --max-replicas 1 `
  --cpu 0.5 `
  --memory 1.0Gi `
  --secrets "pg-password=$PG_PASSWORD" `
  --env-vars "HOST=$PG_HOST" "PORT=5432" "USER=$PG_ADMIN" "PASSWORD=secretref:pg-password" "PGSSLMODE=require"