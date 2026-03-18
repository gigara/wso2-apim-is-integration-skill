# Integrate APIM + IS Into a User Project

Use this when the user asks to integrate WSO2 authentication into an existing service.

## Scope and assumptions

- APIM is the public API facade.
- IS is token issuer and external key manager.
- Backend services stay behind APIM gateway.

## Implementation checklist

0. Prefer `scripts/quickstart_integration.sh` for local bootstrap to reduce manual recovery loops.
1. Convert project endpoints to OpenAPI 3.x.
2. Run `scripts/apim_is_ops.sh preflight` in target environment before deployment.
3. Register IS 7.x key manager as `WSO2-IS-7`.
4. Onboard APIs with `scripts/onboard_api.sh` for idempotent import/publish/deploy + app/subscription + keys + token; default mode is username/password auth with IS user bootstrap (use `--skip-ensure-is-user` only for pre-provisioned users). SCIM user bootstrap auto-uses management HTTPS (`--is-management-base` override available).
5. Persist generated IDs and credentials with `onboard_api.sh --output-env <file>` for backend runtime.
6. Only build custom project wrapper scripts when explicitly requested; prefer direct built-in skill scripts.
7. For custom flows, use `scripts/apim_is_ops.sh` subcommands directly.
8. Add CI smoke test for token issuance + gateway invoke.

## API import requirements

Ensure each API has:

- Stable `context` (for example `/orders`)
- Semver `version` (for example `1.0.0`)
- Correct backend URL
- Valid endpoint config object (not string)

## Runtime topology guidance

- APIM container reaches IS via service DNS: `is`.
- Local-safe internal IS endpoint: `http://is:9763`.
- External test endpoint example: `http://localhost:9764`.
- APIM gateway public URL example: `https://localhost:8343`.
- For backend services behind APIM, run backend in APIM-trust mode (or accept APIM forwarded assertion header `x-jwt-assertion`).
- For local frontend development, prefer same-origin proxy routing to APIM gateway to avoid CORS/TLS preflight issues.

## Security hardening before production

1. Replace default admin credentials.
2. Move from H2 to production-grade DBs.
3. Switch internal IS/APIM calls to TLS with proper truststore setup.
4. Use least-privilege scopes and role mappings.
5. Configure gateway throttling and security controls.
6. Pin image digests in deployment manifests.

## CI/CD verification sequence

1. `resolve_versions.sh` or pinned versions.
2. `setup_stack.sh` with explicit ports.
3. Start APIM/IS.
4. `register-is7-key-manager`.
5. `onboard_api.sh` with either:
   - default password mode (recommended for user login): `--token-username <u> --token-password <p>`.
   - `--auth-mode client_credentials` for service-to-service.
6. Store generated credentials using `--output-env`.
7. For advanced control: manual `import-api`, `create-app`, `subscribe`, `generate-keys`, `issue-token`, `invoke`.

If interactive grants are required (`authorization_code`/`implicit`), include `--callback-url` during key generation.

Treat deployment as failed if token issuance fails or gateway invoke is non-success.
