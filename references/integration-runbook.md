# Integration Runbook (Docker + Automation)

Use this runbook for full APIM + IS setup, API onboarding, and OAuth validation.

Prerequisites: `bash`, `curl`, `docker`, `docker compose`; `jq` recommended.

## 0. Fast path (recommended)

```bash
bash scripts/quickstart_integration.sh \
  --stack-dir /Users/<user>/project/apim-is-stack \
  --openapi /Users/<user>/project/openapi.yaml \
  --name todo-api \
  --context /todo \
  --backend-url http://host.docker.internal:4001 \
  --output-env /Users/<user>/project/backend/.env.apim \
  --insecure
```

This single command performs setup, start, diagnostics auto-fix, IS7 key-manager registration, and default password-mode onboarding.

## 1. Resolve versions

```bash
bash scripts/resolve_versions.sh --json
```

## 2. Generate stack in a workspace path

Do not default to `/tmp` for Docker bind mounts.

```bash
bash scripts/setup_stack.sh \
  --output-dir /Users/<user>/project/apim-is-stack \
  --apim-version 4.6.0 \
  --is-version 7.2.0 \
  --apim-host localhost \
  --is-host localhost
```

Default host ports from script:

- APIM UI/API: `9543`
- APIM Gateway HTTPS: `8343`
- APIM Gateway HTTP: `8380`
- IS HTTPS: `9644`
- IS HTTP: `9764`

If defaults are occupied and you did not explicitly set ports, setup auto-remaps to free high ports (for example `9543` -> `19543`).
The generated compose now uses a unique project name (derived from stack path) and no fixed `container_name` values, so multiple projects can run without cross-collision.

The setup script prints final access URLs and default admin credentials after generation.

## 3. Start APIM and IS

```bash
cd /Users/<user>/project/apim-is-stack
docker compose --env-file .env up -d
```

If APIM `/admin` or IS `/console` lands on `/fail-whale`, run:

```bash
bash scripts/diagnose_stack.sh \
  --stack-dir /Users/<user>/project/apim-is-stack \
  --auto-fix \
  --insecure
```

`diagnose_stack.sh` now auto-detects APIM/IS base URLs from compose/.env when `--apim-base` / `--is-base` are omitted and warns if containers belong to another stack directory.

## 4. Register IS7 key manager in APIM

Recommended path (uses discovery when available):

```bash
bash /Users/chamupathi/.codex/skills/wso2-apim-is-integration/scripts/apim_is_ops.sh \
  register-is7-key-manager \
  --apim-base https://localhost:9543 \
  --is-internal-base http://is:9763 \
  --is-external-base http://localhost:9764 \
  --insecure
```

## 5. One-command onboarding (recommended, default password login)

```bash
bash scripts/onboard_api.sh \
  --apim-base https://localhost:9543 \
  --is-base http://localhost:9764 \
  --openapi /Users/<user>/project/openapi.yaml \
  --name todo-api \
  --context /todo \
  --version 1.0.0 \
  --backend-url http://host.docker.internal:4001 \
  --key-manager WSO2-IS7 \
  --output-env /Users/<user>/project/backend/.env.apim \
  --insecure
```

Default onboarding behavior when `--auth-mode` is omitted:

- `password` auth mode
- grant types `password,refresh_token`
- token grant `password`
- automatic IS user bootstrap (unless `--skip-ensure-is-user`)
- SCIM/user bootstrap auto-derives management HTTPS (`http://localhost:9764` -> `https://localhost:9644`)

The generated `--output-env` file now includes backend auth hints:

- `AUTH_JWKS_URL`
- `AUTH_ISSUER` (extracted from issued token when available)
- `AUTH_GATEWAY_ASSERTION_HEADER=x-jwt-assertion`

Optional client credentials flow:

```bash
bash scripts/onboard_api.sh \
  --apim-base https://localhost:9543 \
  --is-base http://localhost:9764 \
  --openapi /Users/<user>/project/openapi.yaml \
  --name echo-api \
  --context /echo \
  --version 1.0.0 \
  --backend-url https://httpbin.org \
  --key-manager WSO2-IS7 \
  --auth-mode client_credentials \
  --grant-types client_credentials \
  --invoke-url https://localhost:8343/echo/1.0.0/anything \
  --output-env /Users/<user>/project/backend/.env.apim \
  --insecure
```

Optional IS OAuth app registration (DCR):

```bash
bash scripts/apim_is_ops.sh register-is-client \
  --is-base http://localhost:9764 \
  --name todo-login-client \
  --grant-types password,refresh_token \
  --reuse-existing
```

## 6. Advanced manual flow (optional)

```bash
bash scripts/apim_is_ops.sh import-api \
  --apim-base https://localhost:9543 \
  --openapi /Users/<user>/project/apim-is-stack/sample-api/openapi.yaml \
  --name echo-api \
  --context /echo \
  --version 1.0.0 \
  --backend-url https://httpbin.org \
  --publish \
  --deploy-revision \
  --deployment-environment Default \
  --deployment-vhost localhost \
  --overwrite \
  --insecure
```

Copy `API_ID` if printed for later calls.

### 6.1 Create app, subscribe, generate keys

```bash
bash scripts/apim_is_ops.sh create-app \
  --apim-base https://localhost:9543 \
  --name demo-app \
  --insecure
```

Copy `APPLICATION_ID`, then:

```bash
bash scripts/apim_is_ops.sh subscribe \
  --apim-base https://localhost:9543 \
  --api-id <API_ID> \
  --app-id <APPLICATION_ID> \
  --insecure

bash scripts/apim_is_ops.sh generate-keys \
  --apim-base https://localhost:9543 \
  --app-id <APPLICATION_ID> \
  --key-manager WSO2-IS7 \
  --grant-types client_credentials \
  --insecure
```

Copy `CLIENT_ID` and `CLIENT_SECRET`.

Notes:

- If key generation reports `Key Mappings already exists`, rerun `generate-keys`; it now prints existing mapping credentials from `/applications/<id>/keys`.
- If mapping exists but credentials are empty, check IS DCR auth (`clientRegistrationEndpoint`, `Authentication`, `Username`, `Password`).

### 6.2 Issue token from IS and invoke APIM gateway

```bash
bash scripts/apim_is_ops.sh issue-token \
  --is-base http://localhost:9764 \
  --client-id <CLIENT_ID> \
  --client-secret <CLIENT_SECRET>
```

Copy `ACCESS_TOKEN`, then:

```bash
bash scripts/apim_is_ops.sh invoke \
  --url https://localhost:8343/echo/1.0.0/anything \
  --access-token <ACCESS_TOKEN> \
  --insecure
```

For browser-based local testing, use APIM HTTP gateway `http://localhost:8380` to avoid self-signed cert trust issues.

## 7. Diagnose and auto-fix

```bash
bash scripts/diagnose_stack.sh \
  --stack-dir /Users/<user>/project/apim-is-stack \
  --apim-base https://localhost:9543 \
  --is-base http://localhost:9764 \
  --insecure
```

Apply safe file-level fixes:

```bash
bash scripts/diagnose_stack.sh \
  --stack-dir /Users/<user>/project/apim-is-stack \
  --auto-fix \
  --insecure
```
