# Field Learnings From Real Implementation

This file captures issues observed in live APIM+IS setup and how the skill now addresses them.

## Observed issues

1. Docker bind-mount failures from `/tmp`.
2. Port collisions on default WSO2 ports.
3. Startup failure due to incompatible mounted `deployment.toml` overrides (`TenantManager` missing).
4. Key manager payload validation errors for APIM 4.6.
5. TLS trust failures for APIM -> IS internal HTTPS.
6. Runtime NPE during key generation (`keyManagerServiceUrl` null).
7. API import 500 (`endpointConfig` type mismatch).
8. 404 at gateway after publish because revision not deployed.
9. `discover-key-manager` could crash with unbound `COMMAND_ARGS`.
10. Key generation failed without callback URL when default grants included `authorization_code`.
11. Key generation could return `409 Key Mappings already exists` without surfacing stored credentials.
12. IS7 DCR auth failures produced mappings with null consumer credentials.
13. Browser requests failed with `ERR_CERT_AUTHORITY_INVALID` on self-signed APIM HTTPS cert.
14. Project integrations drifted into custom wrapper scripts instead of using built-in skill automation.
15. Username/password login flows failed when IS user bootstrap was missing.
16. Teams needed reusable env output after onboarding to wire backend auth automatically.
17. APIM `/admin` and IS `/console` could show `/fail-whale` when UI origin stayed at `https://localhost:9443` behind remapped ports.
18. User-login project integrations drifted to manual token copy/paste when client credentials was the default onboarding mode.
19. Key manager registration could be attempted before APIM admin APIs were ready after startup.
20. Password-mode onboarding could fail user bootstrap with HTTP 302 when SCIM used token HTTP base (`9764`) instead of management HTTPS (`9644`).
21. Integration time stayed high when setup/start/diagnose/register/onboard were run manually as separate steps.
22. Fail-whale persisted on non-default remapped ports (`19543/19644`) when diagnostic auto-fix incorrectly fell back to default `9644` and skipped missing proxy settings insertion.
23. Different projects using the same stack folder name (`apim-is-stack`) could collide at compose project/container scope, so diagnostics and browser URLs targeted the wrong running stack.

## Skill improvements mapped to each issue

- Setup script now warns against `/tmp` usage.
- Setup defaults to remapped host ports (`9543/8343/8380/9644/9764`).
- Setup defaults to no config mounts; generated config files are optional.
- Ops script supports IS7 discovery + payload build + registration (`register-is7-key-manager`).
- Setup/ops defaults use local-safe internal IS endpoint `http://is:9763`.
- IS7 payload builder now uses stable DCR/userInfo endpoints and base64 Basic auth in `Authentication`.
- Key manager registration auto-retries without top-level `keyManagerServiceUrl` when APIM rejects it.
- Import command sends `endpointConfig` as JSON object.
- New commands cover revision lifecycle: `create-revision`, `deploy-revision`, `publish-and-deploy`.
- `discover-key-manager` no longer crashes on empty command arg list.
- `generate-keys` now supports explicit `--grant-types`/`--callback-url` and defaults to `client_credentials`.
- `generate-keys` now resolves existing key mappings on 409 and prints recovered credentials.
- Runbook now includes local HTTP gateway usage for browser trust issues.
- New command `ensure-is-user` bootstraps IS users via SCIM and can reset passwords when needed.
- New command `register-is-client` supports explicit IS OAuth app registration via DCR when required.
- `onboard_api.sh` now supports `--auth-mode password`, `--ensure-is-user`, and `--output-env` for end-to-end project integration without custom wrapper scripts.
- `diagnose_stack.sh --auto-fix` now patches APIM forwarded-origin settings and IS console startup config for remapped ports.
- `onboard_api.sh` now defaults to password login mode with auto IS user bootstrap and emits backend-ready auth variables (`AUTH_JWKS_URL`, extracted `AUTH_ISSUER`, assertion header hint).
- `register-is7-key-manager` now waits for APIM admin API readiness before discovery/registration attempts.
- `onboard_api.sh` now supports `--is-management-base` and auto-derives management HTTPS for SCIM user bootstrap.
- `setup_stack.sh` now auto-remaps occupied default ports to free high ports when ports are not explicitly set.
- New `quickstart_integration.sh` provides one-command setup + start + auto-fix + key manager + onboarding.
- `diagnose_stack.sh` now correctly resolves compose-mapped ports, inserts missing IS proxy settings, and reapplies console startup patch after restart.
- `setup_stack.sh` now generates unique compose project names per absolute stack path and no longer pins fixed `container_name` values.
- `diagnose_stack.sh` now auto-detects APIM/IS bases from compose/.env and warns when running containers belong to a different stack directory.

## Operational policy for future runs

1. Use workspace stack paths, not `/tmp`.
2. Keep default remapped ports unless a dedicated host is available.
3. Treat API as runtime-ready only after revision deployment succeeds.
4. Use IS7 key manager flow by default for IS 7.x.
