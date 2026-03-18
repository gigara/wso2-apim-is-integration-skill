# Troubleshooting and Recovery

Use `scripts/diagnose_stack.sh` first, then apply targeted fixes.

## Quick triage

```bash
bash scripts/diagnose_stack.sh --stack-dir /Users/<user>/project/apim-is-stack --insecure
```

## Common failures and direct fixes

| Symptom | Likely cause | Fix |
|---|---|---|
| Docker startup fails with mount errors from `/tmp` | Docker Desktop bind-mount behavior from `/tmp` | Regenerate stack in workspace path (for example `/Users/<user>/project/apim-is-stack`) |
| `port is already allocated` | Host port conflicts from existing containers | Use remapped ports (`9543/8343/8380/9644/9764`) or change via setup script options |
| Repeated browser network errors while using remapped ports | Stack was generated on ports already used by local tools and public URL mappings drifted | Regenerate via `setup_stack.sh` (auto-remap now enabled) or use `quickstart_integration.sh` for setup + auto-fix in one flow |
| Startup error: `TenantManager` missing | Incompatible `deployment.toml` overrides mounted into containers | Remove config mounts; regenerate with default `setup_stack.sh` behavior (no config mounts) |
| Key manager registration payload rejected | Payload schema mismatch for APIM admin API | Use `register-is7-key-manager` (discovery + IS7 payload build) |
| Key manager registration fails right after startup with connect/TLS errors | APIM admin APIs not fully ready yet | Re-run `register-is7-key-manager`; it now waits for APIM admin readiness before registration |
| APIM PKIX / SSL handshake errors to IS | Trust mismatch when APIM calls internal HTTPS endpoint | Use internal IS URL `http://is:9763` for local setup |
| Key manager registration fails with `Unrecognized property 'keyManagerServiceUrl'` | APIM admin API rejects top-level field | Re-run `register-is7-key-manager`; script now retries without top-level `keyManagerServiceUrl` |
| Key generation fails with `keyManagerServiceUrl` null | Wrong KM type/properties for IS 7.x | Register type `WSO2-IS-7` and include IS7 required properties |
| Onboarding/key-generation fails due key manager name mismatch | Using KM type label (`WSO2-IS-7`) as name instead of created name (`WSO2-IS7`) | Use `WSO2-IS7`; onboarding now normalizes alias `WSO2-IS-7` automatically |
| Key generation fails with callback URL error | Requested grants include auth code/implicit with empty callback | Use `--grant-types client_credentials` for service flows, or pass `--callback-url` for interactive grants |
| Key generation returns `409 Key Mappings already exists` | Mapping already created for app+keyType | Re-run `generate-keys`; script fetches existing credentials from `/applications/<id>/keys` |
| Key mapping exists but `consumerKey`/`consumerSecret` are null | External DCR call failed (often 401) | Verify IS DCR endpoint and auth settings in key manager (`clientRegistrationEndpoint`, `Authentication`, `Username`, `Password`) |
| Password grant token request fails with `invalid_grant` | IS user missing or wrong credentials | Run `ensure-is-user` (or rerun `onboard_api.sh` default password mode) and retry with correct `--token-username/--token-password` |
| `ensure-is-user` fails with HTTP `302` during onboarding | SCIM call is using HTTP token endpoint base instead of management HTTPS | Use onboarding defaults (auto management-base derivation), or pass `--is-management-base https://localhost:9644` explicitly |
| Password login onboarding asks for too many manual steps | Ad-hoc wrapper scripts were used instead of built-in automation | Use `scripts/onboard_api.sh --output-env <file>` (defaults to password mode + IS user bootstrap) |
| Need explicit IS OAuth app registration for non-APIM flows | App not registered in IS DCR | Run `apim_is_ops.sh register-is-client --name <app> --grant-types password,refresh_token` |
| APIM `/admin` or IS `/console` redirects to `/fail-whale` with network error | UI runtime origin still points to `https://localhost:9443` while host uses remapped ports (`9543/9644`) | Run `diagnose_stack.sh --auto-fix` to patch APIM IdP/proxy settings, IS discovery base path, console templates, and static assets |
| Fail-whale continues on custom remapped ports (for example `19543/19644`) | Old diagnostic logic used wrong fallback ports or missed proxy insertion | Use latest `diagnose_stack.sh --auto-fix`; it now resolves ports from compose/.env automatically and patches missing IS/APIM proxy blocks |
| Fresh stack in project A shows ports/containers from project B | Compose project/container name collision (`apim-is-stack` reused across folders) | Regenerate stack with latest `setup_stack.sh` (unique compose project + no fixed `container_name`) and stop stale stacks |
| Backend receives `Missing access token` when called through APIM gateway | APIM may not forward original `Authorization` header to backend | Accept `x-jwt-assertion` on backend auth middleware and use `onboard_api.sh --output-env` values (`AUTH_GATEWAY_ASSERTION_HEADER`, `AUTH_JWKS_URL`, `AUTH_ISSUER`) |
| APIM fails to start after manual TOML edits with `apim.oauth_config previously defined` | Duplicate TOML section blocks appended during ad-hoc patching | Restore last known-good backup and avoid manual duplicate block appends; prefer skill scripts and `diagnose_stack.sh --auto-fix` |
| Browser shows `ERR_CERT_AUTHORITY_INVALID` on gateway | Self-signed APIM HTTPS certificate | Use HTTP gateway `http://localhost:8380` for local browser tests or trust APIM cert |
| API import 500 `ClassCastException` | `endpointConfig` sent as string | Use `apim_is_ops.sh import-api` (now sends `endpointConfig` as object) |
| Gateway returns 404 after publish | API revision not deployed | Run `publish-and-deploy` or `create-revision` + `deploy-revision` |

## Auto-fix mode

`diagnose_stack.sh --auto-fix` performs safe local edits in key-manager config:

1. Converts localhost/internal HTTPS endpoints to `http://is:9763` for internal APIM->IS calls.
2. Normalizes `wellKnownEndpoint` to `/oauth2/.well-known/openid-configuration`.
3. Enables OAuth app/key generation flags and sets `enableSelfValidationJWT=false`.
4. Removes `keyManagerServiceUrl` if present.
5. Keeps a backup at `key-manager.json.bak`.
6. Fixes APIM/IS fail-whale forwarded-origin mismatches for remapped ports (`/admin` and `/console`).
7. Auto-detects APIM/IS base URLs from compose/.env when not explicitly provided.
8. Warns when active containers belong to a different stack directory (cross-project collision signal).

## Recovery sequence

1. Restore container health (IS first, then APIM).
2. Re-register key manager using `register-is7-key-manager`.
3. Re-import/re-publish/deploy revision if gateway still returns 404.
4. Recreate keys with correct key manager name.
5. Re-issue token and invoke API.

Fast recovery for local environments:

```bash
bash scripts/quickstart_integration.sh --stack-dir /Users/<user>/project/apim-is-stack --skip-onboard --insecure
```
