---
name: wso2-apim-is-integration
description: End-to-end setup, integration, and troubleshooting for WSO2 API Manager (APIM) with WSO2 Identity Server (IS), including Docker image/version selection, safe local Docker stack generation (port remap and mount-risk avoidance), APIM↔IS key manager discovery and IS7 registration, API import/publish/revision deployment, application subscription, OAuth token issuance, and gateway validation. Use when users ask to integrate WSO2 authentication into a project, stand up APIM+IS quickly, automate APIM onboarding tasks, or fix APIM/IS integration failures.
---

# WSO2 APIM IS Integration

## Overview

Use this skill to deliver a working APIM+IS authentication stack from zero to validated API calls. Run scripts in `scripts/` and load only the specific reference files needed for the task.

Default behavior for project work:

- Use built-in skill scripts directly.
- Do not create ad-hoc per-project wrapper scripts unless the user explicitly asks for custom wrappers.
- Default authentication model is username/password flow via backend login endpoints (avoid manual token copy/paste demos unless explicitly requested).

Required tools: `bash`, `curl`, `docker`, `docker compose`. `jq` is strongly recommended.

## Core Workflow

1. Fast path: run `scripts/quickstart_integration.sh` for setup + start + auto-fix + key manager + onboarding in one command.
2. Manual path: resolve versions with `scripts/resolve_versions.sh`.
3. Generate a stack with `scripts/setup_stack.sh` using non-conflicting host ports.
4. Start containers and verify APIM + IS reachability.
5. Register IS7 key manager using `scripts/apim_is_ops.sh register-is7-key-manager`.
6. Run one-command onboarding using `scripts/onboard_api.sh` (preferred path).
7. For advanced/custom behavior, use `scripts/apim_is_ops.sh` subcommands directly.
8. Onboarding defaults to username/password login mode and auto-bootstraps an IS user unless `--skip-ensure-is-user` is set.
9. Run `scripts/diagnose_stack.sh` for triage and auto-fix.

## Fast Path (Recommended)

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

This command applies diagnostics auto-fix before key-manager registration and onboarding to reduce APIM/IS browser network-error loops.

## Step 1: Resolve Versions

```bash
bash scripts/resolve_versions.sh --json
```

Pin versions after validation. If network is unavailable, the script falls back to APIM `4.6.0` and IS `7.2.0`.

## Step 2: Generate Stack Files

Prefer a workspace path, not `/tmp`.

```bash
bash scripts/setup_stack.sh \
  --output-dir /Users/<user>/project/apim-is-stack \
  --apim-version 4.6.0 \
  --is-version 7.2.0 \
  --apim-host localhost \
  --is-host localhost
```

Defaults are hardened for local shared machines:

- APIM UI/API `9543`
- APIM gateway HTTPS `8343`
- APIM gateway HTTP `8380`
- IS HTTPS `9644`
- IS HTTP `9764`

If default ports are occupied and not explicitly overridden, setup now auto-remaps to free high ports (for example `9543` -> `19543`).
Generated compose files now use a unique project name per stack path and avoid fixed `container_name` values to prevent cross-project collisions.

By default, deployment.toml files are generated but not mounted to avoid startup regressions from incompatible overrides.

`setup_stack.sh` now prints a post-generation access summary with APIM/IS URLs and the default admin credentials.

## Step 3: Start and Verify

```bash
cd /Users/<user>/project/apim-is-stack
docker compose --env-file .env up -d
```

Basic checks:

- APIM Admin: `https://localhost:9543/admin`
- APIM Publisher: `https://localhost:9543/publisher`
- APIM DevPortal: `https://localhost:9543/devportal`
- IS Console: `https://localhost:9644/console`
- IS token endpoint: `http://localhost:9764/oauth2/token`

If APIM `/admin` or IS `/console` redirects to `/fail-whale` after port remapping, run:

```bash
bash scripts/diagnose_stack.sh --stack-dir /Users/<user>/project/apim-is-stack --auto-fix --insecure
```

## Step 4: Register IS7 Key Manager

Preferred command (discovery + payload build + register):

```bash
bash /Users/chamupathi/.codex/skills/wso2-apim-is-integration/scripts/apim_is_ops.sh \
  register-is7-key-manager \
  --apim-base https://localhost:9543 \
  --is-internal-base http://is:9763 \
  --is-external-base http://localhost:9764 \
  --insecure
```

What the script now handles automatically:

- Waits for APIM admin API readiness before discovery/registration attempts.
- Uses IS7 DCR endpoint `.../api/identity/oauth2/dcr/v1.1/register` by default.
- Encodes `Authentication` additional property as proper Basic auth.
- Retries key manager registration without top-level `keyManagerServiceUrl` when APIM rejects it.

If needed, generate payload first:

```bash
bash scripts/apim_is_ops.sh build-is7-key-manager \
  --output /Users/<user>/project/apim-is-stack/config/key-manager-is7.json \
  --is-internal-base http://is:9763 \
  --is-external-base http://localhost:9764
```

Then register it with `register-key-manager`.

## Step 5: One-command Onboarding (Recommended, Default Password Login)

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

Defaults now used when `--auth-mode` is omitted:

- `--auth-mode password`
- `--grant-types password,refresh_token`
- `--token-grant-type password`
- `--ensure-is-user` (auto, unless `--skip-ensure-is-user`)
- demo credentials: `demo.user / Demo12345`
- SCIM/user bootstrap uses management HTTPS automatically (`http://localhost:9764` token base -> `https://localhost:9644` management base)

Use `--is-management-base <url>` when management endpoint differs from the auto-derived value.

Client credentials flow (optional service-to-service path):

```bash
bash scripts/onboard_api.sh \
  --apim-base https://localhost:9543 \
  --is-base http://localhost:9764 \
  --openapi /Users/<user>/project/openapi.yaml \
  --name echo-api \
  --context /echo \
  --version 1.0.0 \
  --backend-url https://httpbin.org \
  --auth-mode client_credentials \
  --key-manager WSO2-IS7 \
  --grant-types client_credentials \
  --invoke-url https://localhost:8343/echo/1.0.0/anything \
  --output-env /Users/<user>/project/backend/.env.apim \
  --insecure
```

Optional: explicit IS OAuth app registration via DCR:

```bash
bash scripts/apim_is_ops.sh register-is-client \
  --is-base http://localhost:9764 \
  --name todo-login-client \
  --grant-types password,refresh_token \
  --reuse-existing
```

## Step 6: Advanced Import, Publish, and Deploy Revision

Import API with valid object `endpointConfig`:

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
  --overwrite \
  --insecure
```

If API is already imported, deploy revision explicitly:

```bash
bash scripts/apim_is_ops.sh publish-and-deploy \
  --apim-base https://localhost:9543 \
  --api-id <API_ID> \
  --environment Default \
  --vhost localhost \
  --insecure
```

## Step 7: Advanced App, Subscription, Keys, Token, Invoke

```bash
bash scripts/apim_is_ops.sh create-app --apim-base https://localhost:9543 --name demo-app --insecure
bash scripts/apim_is_ops.sh subscribe --apim-base https://localhost:9543 --api-id <API_ID> --app-id <APPLICATION_ID> --insecure
bash scripts/apim_is_ops.sh generate-keys \
  --apim-base https://localhost:9543 \
  --app-id <APPLICATION_ID> \
  --key-manager WSO2-IS7 \
  --grant-types client_credentials \
  --insecure

bash scripts/apim_is_ops.sh issue-token --is-base http://localhost:9764 --client-id <CLIENT_ID> --client-secret <CLIENT_SECRET>
bash scripts/apim_is_ops.sh invoke --url https://localhost:8343/echo/1.0.0/anything --access-token <ACCESS_TOKEN> --insecure
```

If `generate-keys` returns `409 Key Mappings already exists`, the script now fetches `/applications/<id>/keys` and prints existing `CLIENT_ID`/`CLIENT_SECRET` when available.

`onboard_api.sh --output-env` now writes backend-ready auth hints (`AUTH_JWKS_URL`, extracted `AUTH_ISSUER` when available, and `AUTH_GATEWAY_ASSERTION_HEADER=x-jwt-assertion`) to reduce manual JWT config drift.

If browser/API requests fail on `ERR_CERT_AUTHORITY_INVALID`, use HTTP gateway `http://localhost:8380` for local testing, or trust APIM certs.

## Step 8: Diagnose and Fix

```bash
bash scripts/diagnose_stack.sh --stack-dir /Users/<user>/project/apim-is-stack --insecure
bash scripts/diagnose_stack.sh --stack-dir /Users/<user>/project/apim-is-stack --auto-fix --insecure
```

The diagnostic script now checks the common field failures:

- `/tmp` bind-mount risk
- host port collisions
- risky deployment.toml mounts
- incorrect key manager type
- internal endpoint/TLS mismatch
- known APIM/IS runtime signature errors
- cross-project compose ownership mismatches that cause wrong-port dashboard access

## Project Integration Rules

1. Convert project endpoints to OpenAPI and import via `import-api`.
2. Register IS 7.x key manager as `WSO2-IS-7`.
3. Always deploy a revision after publish before gateway validation.
4. Generate app keys against the intended key manager (`--key-manager`).
5. Validate full auth path in CI: token issue + gateway invoke.

## Reference Files

- `references/version-compatibility.md`: compatibility and source links.
- `references/integration-runbook.md`: full execution sequence.
- `references/project-integration.md`: existing project integration model.
- `references/troubleshooting.md`: failure signatures and fixes.
- `references/field-learnings.md`: concrete issues captured from real implementation.
