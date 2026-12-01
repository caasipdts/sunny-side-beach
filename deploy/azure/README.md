# Azure Container Apps deployment

The Azure Odoo app validates sync requests against the `sunnyside.sync.device`
record in its `sunnyside_cloud` database. `SYNC_DEVICE_TOKEN` is only the raw
secret used to create that record; the API compares its SHA-256 hash with the
record's `token_hash`.

## Fixing or provisioning the sync device

`setup-secrets.ps1` writes the token to `secrets/sync_device_token` and
`SYNC_DEVICE_TOKEN` in the ignored `.env`. The worker reads the file; the ACA
template mounts the same value at `/run/secrets/sync_device_token`. Deploy with:

```powershell
.\deploy\azure\deploy-aca.ps1
```

The deployment script checks that the worker token file matches the `.env`
token and that the worker's device ID matches the deployment ID. It sets
`SUNNYSIDE_SYNC_DEVICE_ID` and `SUNNYSIDE_SYNC_DEVICE_TOKEN_FILE` in the ACA
container, waits for the latest revision to become ready, and runs
`register_sync_device.py` through `az containerapp exec`. That upserts and
activates the device record in the Azure-backed `sunnyside_cloud` database
using the token mounted in the running ACA container. The operation is
idempotent: rerunning the deploy script re-registers the configured token and
device ID. The deploy script requires the registration success marker before it
reports success or restarts the worker. If the local Docker worker is running on the deployment machine,
the script restarts it after registration succeeds; otherwise it prints a
reminder to restart it on its Docker host.

The worker's `cloud.device_id` must match `SYNC_DEVICE_ID`. The default is
`reception-laptop`. If you change it, update both `deploy/azure/.env` and
`deploy/azure/secrets/worker.ini`, then rerun the ACA deploy script and restart
the worker:

```powershell
docker compose -f deploy/azure/docker-compose.worker.yml restart sunnyside-sync-worker
docker compose -f deploy/azure/docker-compose.worker.yml logs -f sunnyside-sync-worker
```

The sample registration command in `deploy/cloud/README.md` registers against
the Docker Compose cloud database. That is a different database from Azure
PostgreSQL; registering there does not register the Azure ACA device.

## Existing deployment notes

- Do not rerun `setup-secrets.ps1` just to repair sync. It generates new
  PostgreSQL and Odoo master passwords. Keep the current secret values and run
  `deploy-aca.ps1` to apply the current token and register it in Azure.
- `deploy-aca.ps1` needs an authenticated Azure CLI session with permission to
  update `odoo-web` and execute a command in its Odoo container.
- The rendered Container App YAML includes secret values while Azure CLI
  consumes it. The script now writes that transient file under the OS temp
  directory and removes it after deployment. It also removes the legacy
  repository-local rendered file if one remains.
- Do not print, commit, or send `deploy/azure/.env` or files under
  `deploy/azure/secrets/`. Never paste the raw sync token into logs or support
  messages.
