# WSO2 APIM + IS Version Compatibility

Last verified: March 4, 2026.

## Recommended defaults

- APIM: `4.6.0`
- IS: `7.2.0`
- Docker images: `wso2/wso2am:<tag>` and `wso2/wso2is:<tag>`

Use `scripts/resolve_versions.sh` to resolve tags dynamically from Docker Hub and then apply compatibility filters.

## Compatibility notes

WSO2 publishes multiple compatibility views (release/distribution compatibility and integration-specific compatibility). Treat this as the rule:

1. Prefer combinations that appear in APIM release compatibility docs.
2. If using APIM external key manager with IS, run smoke tests (token issue, introspection, API invoke) before adopting in production.
3. Pin exact patch versions once validated.

## Practical matrix for this skill

| APIM line | IS line | Guidance |
|---|---|---|
| 4.6.x | 7.2.x | Default latest combination for new deployments |
| 4.6.x | 7.1.x | Fallback for conservative upgrades |
| 4.6.x | 7.0.x | Conservative option when strict external KM parity is required |
| 4.6.x | 6.1.x | Legacy compatibility path |
| 4.5.x | 7.1.x or 7.0.x | Upgrade stepping-stone from older APIM stacks |

## Source links

- APIM release compatibility: <https://apim.docs.wso2.com/en/latest/install-and-setup/setup/distributed-deployment/product-compatibility/>
- APIM docs: add IS as key manager (7.x): <https://apim.docs.wso2.com/en/latest/design/api-security/api-authentication/secure-apis-using-oauth2/configure-is-as-a-key-manager/configure-wso2is-7.x-as-a-key-manager/>
- APIM docs: password grant flow: <https://apim.docs.wso2.com/en/latest/api-security/oauth2/grant-types/password-grant/>
- APIM docs: IS external IdP configuration (Publisher/DevPortal): <https://apim.docs.wso2.com/en/latest/install-and-setup/setup/sso/configuring-identity-server-as-an-external-idp/>
- IS docs: dynamic client registration API: <https://is.docs.wso2.com/en/latest/apis/dcr/>
- IS docs: SCIM2 APIs: <https://is.docs.wso2.com/en/latest/apis/scim2/>
- APIM product REST APIs index: <https://apim.docs.wso2.com/en/latest/reference/product-apis/>
- Docker Hub `wso2/wso2am`: <https://hub.docker.com/r/wso2/wso2am/tags>
- Docker Hub `wso2/wso2is`: <https://hub.docker.com/r/wso2/wso2is/tags>
