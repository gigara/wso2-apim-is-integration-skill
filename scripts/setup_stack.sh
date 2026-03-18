#!/usr/bin/env bash
set -euo pipefail

DEFAULT_APIM_VERSION="4.6.0"
DEFAULT_IS_VERSION="7.2.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

OUTPUT_DIR=""
APIM_VERSION="$DEFAULT_APIM_VERSION"
IS_VERSION="$DEFAULT_IS_VERSION"
APIM_HOST="localhost"
IS_HOST="localhost"
ADMIN_USERNAME="admin"
ADMIN_PASSWORD="admin"

# Host port defaults avoid collisions on shared machines.
APIM_UI_PORT="9543"
APIM_GW_HTTPS_PORT="8343"
APIM_GW_HTTP_PORT="8380"
IS_HTTPS_PORT="9644"
IS_HTTP_PORT="9764"
APIM_UI_PORT_SET="false"
APIM_GW_HTTPS_PORT_SET="false"
APIM_GW_HTTP_PORT_SET="false"
IS_HTTPS_PORT_SET="false"
IS_HTTP_PORT_SET="false"
AUTO_PORT_REMAP="true"

MOUNT_CONFIG="false"
ENABLE_LISTENER="false"
LISTENER_JAR=""
FORCE="false"

KM_TYPE="WSO2-IS-7"
KM_NAME="WSO2-IS7"
KM_INTERNAL_SCHEME="http"
KM_ISSUER=""
KM_WELL_KNOWN=""
KM_SELF_VALIDATE_JWT="false"

usage() {
  cat <<'USAGE'
Usage: setup_stack.sh --output-dir <dir> [options]

Options:
  --output-dir <dir>                  Output stack directory (required)
  --apim-version <version>            APIM version (default: 4.6.0)
  --is-version <version>              IS version (default: 7.2.0)
  --apim-host <host>                  External APIM host (default: localhost)
  --is-host <host>                    External IS host (default: localhost)
  --admin-username <user>             Super admin username (default: admin)
  --admin-password <pass>             Super admin password (default: admin)

  --apim-ui-port <port>               APIM UI/Admin host port (default: 9543)
  --apim-gw-https-port <port>         APIM Gateway HTTPS host port (default: 8343)
  --apim-gw-http-port <port>          APIM Gateway HTTP host port (default: 8380)
  --is-https-port <port>              IS HTTPS host port (default: 9644)
  --is-http-port <port>               IS HTTP host port (default: 9764)
  --no-auto-port-remap                Do not auto-remap default ports when occupied

  --mount-config                      Mount generated deployment.toml files (off by default)
  --enable-user-profile-listener      Add listener block for IS user profile sync
  --listener-jar <path>               Optional listener JAR to mount in IS dropins

  --km-type <type>                    Key manager type in template (default: WSO2-IS-7)
  --km-name <name>                    Key manager name in template (default: WSO2-IS7)
  --km-internal-scheme <http|https>   Internal APIM->IS scheme (default: http)
  --km-issuer <url>                   Optional explicit issuer override
  --km-well-known <url>               Optional explicit OIDC well-known override
  --km-self-validate-jwt <bool>       Self-validate JWT flag (default: false)

  --force                             Overwrite existing files
  -h, --help                          Show help
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output-dir)
      OUTPUT_DIR="$2"; shift 2 ;;
    --apim-version)
      APIM_VERSION="$2"; shift 2 ;;
    --is-version)
      IS_VERSION="$2"; shift 2 ;;
    --apim-host)
      APIM_HOST="$2"; shift 2 ;;
    --is-host)
      IS_HOST="$2"; shift 2 ;;
    --admin-username)
      ADMIN_USERNAME="$2"; shift 2 ;;
    --admin-password)
      ADMIN_PASSWORD="$2"; shift 2 ;;

    --apim-ui-port)
      APIM_UI_PORT="$2"; APIM_UI_PORT_SET="true"; shift 2 ;;
    --apim-gw-https-port)
      APIM_GW_HTTPS_PORT="$2"; APIM_GW_HTTPS_PORT_SET="true"; shift 2 ;;
    --apim-gw-http-port)
      APIM_GW_HTTP_PORT="$2"; APIM_GW_HTTP_PORT_SET="true"; shift 2 ;;
    --is-https-port)
      IS_HTTPS_PORT="$2"; IS_HTTPS_PORT_SET="true"; shift 2 ;;
    --is-http-port)
      IS_HTTP_PORT="$2"; IS_HTTP_PORT_SET="true"; shift 2 ;;
    --no-auto-port-remap)
      AUTO_PORT_REMAP="false"; shift ;;

    --mount-config)
      MOUNT_CONFIG="true"; shift ;;
    --enable-user-profile-listener)
      ENABLE_LISTENER="true"; shift ;;
    --listener-jar)
      LISTENER_JAR="$2"; shift 2 ;;

    --km-type)
      KM_TYPE="$2"; shift 2 ;;
    --km-name)
      KM_NAME="$2"; shift 2 ;;
    --km-internal-scheme)
      KM_INTERNAL_SCHEME="$2"; shift 2 ;;
    --km-issuer)
      KM_ISSUER="$2"; shift 2 ;;
    --km-well-known)
      KM_WELL_KNOWN="$2"; shift 2 ;;
    --km-self-validate-jwt)
      KM_SELF_VALIDATE_JWT="$2"; shift 2 ;;

    --force)
      FORCE="true"; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "[ERROR] Unknown argument: $1" >&2
      usage
      exit 1 ;;
  esac
done

if [[ -z "$OUTPUT_DIR" ]]; then
  echo "[ERROR] --output-dir is required" >&2
  usage
  exit 1
fi

if [[ "$KM_INTERNAL_SCHEME" != "http" && "$KM_INTERNAL_SCHEME" != "https" ]]; then
  echo "[ERROR] --km-internal-scheme must be http or https" >&2
  exit 1
fi
if [[ "$KM_SELF_VALIDATE_JWT" != "true" && "$KM_SELF_VALIDATE_JWT" != "false" ]]; then
  echo "[ERROR] --km-self-validate-jwt must be true or false" >&2
  exit 1
fi

if [[ "$ENABLE_LISTENER" == "true" && -n "$LISTENER_JAR" && ! -f "$LISTENER_JAR" ]]; then
  echo "[ERROR] Listener JAR not found: $LISTENER_JAR" >&2
  exit 1
fi

if [[ "$ENABLE_LISTENER" == "true" && "$MOUNT_CONFIG" == "false" ]]; then
  echo "[WARN] Enabling --mount-config because --enable-user-profile-listener requires deployment.toml mount"
  MOUNT_CONFIG="true"
fi

mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"

if [[ "$OUTPUT_DIR" == /tmp/* || "$OUTPUT_DIR" == /private/tmp/* ]]; then
  echo "[WARN] Output directory is under /tmp. Docker Desktop bind mounts can fail from /tmp on some setups."
  echo "[WARN] Prefer a workspace path like /Users/<user>/.../apim-is-stack"
fi

port_in_use() {
  local port="$1"
  if command -v lsof >/dev/null 2>&1; then
    lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1
  else
    return 1
  fi
}

next_free_port_with_offset() {
  local base="$1"
  local candidate=$((base + 10000))
  while port_in_use "$candidate"; do
    candidate=$((candidate + 1))
  done
  printf '%s\n' "$candidate"
}

auto_remap_default_port() {
  local name="$1"
  local current="$2"
  local is_explicit="$3"

  if [[ "$is_explicit" == "true" ]]; then
    if port_in_use "$current"; then
      echo "[WARN] $name is explicitly set to occupied host port $current" >&2
    fi
    printf '%s\n' "$current"
    return 0
  fi

  if [[ "$AUTO_PORT_REMAP" == "true" ]] && port_in_use "$current"; then
    local remapped
    remapped="$(next_free_port_with_offset "$current")"
    echo "[WARN] Auto-remapped $name from occupied port $current to $remapped" >&2
    printf '%s\n' "$remapped"
    return 0
  fi

  printf '%s\n' "$current"
}

APIM_UI_PORT="$(auto_remap_default_port "APIM_UI_PORT" "$APIM_UI_PORT" "$APIM_UI_PORT_SET")"
APIM_GW_HTTPS_PORT="$(auto_remap_default_port "APIM_GW_HTTPS_PORT" "$APIM_GW_HTTPS_PORT" "$APIM_GW_HTTPS_PORT_SET")"
APIM_GW_HTTP_PORT="$(auto_remap_default_port "APIM_GW_HTTP_PORT" "$APIM_GW_HTTP_PORT" "$APIM_GW_HTTP_PORT_SET")"
IS_HTTPS_PORT="$(auto_remap_default_port "IS_HTTPS_PORT" "$IS_HTTPS_PORT" "$IS_HTTPS_PORT_SET")"
IS_HTTP_PORT="$(auto_remap_default_port "IS_HTTP_PORT" "$IS_HTTP_PORT" "$IS_HTTP_PORT_SET")"

COMPOSE_PROJECT_NAME="apimis_$(printf '%s' "$OUTPUT_DIR" | cksum | awk '{print $1}')"

mkdir -p "$OUTPUT_DIR/config/apim" "$OUTPUT_DIR/config/is" "$OUTPUT_DIR/sample-api"

write_file() {
  local file="$1"
  if [[ -f "$file" && "$FORCE" != "true" ]]; then
    echo "[ERROR] $file exists; use --force to overwrite" >&2
    exit 1
  fi
  cat > "$file"
}

IS_EXTRA_VOLUME=""
LISTENER_BLOCK=""
LISTENER_JAR_BASENAME=""

if [[ "$ENABLE_LISTENER" == "true" ]]; then
  LISTENER_BLOCK='[event.default_listener.user_operation_event_listener]
enable = false

[event_listener.user_operation_event_listener]
id = "apim.user.operation.event.listener"
type = "org.wso2.carbon.user.core.listener.UserOperationEventListener"
name = "org.wso2.carbon.apimgt.user.profile.listener.UserProfileMgtEventListener"
order = 90
enable = true

[resource_access_control]
context = "(.*)/scim2/Me"
secure = true
http_method = "GET"
permissions = ["/permission/admin/login"]
'

  if [[ -n "$LISTENER_JAR" ]]; then
    LISTENER_JAR_BASENAME="$(basename "$LISTENER_JAR")"
    cp "$LISTENER_JAR" "$OUTPUT_DIR/config/is/$LISTENER_JAR_BASENAME"
    IS_EXTRA_VOLUME="      - ./config/is/${LISTENER_JAR_BASENAME}:/home/wso2carbon/wso2is-\${IS_VERSION}/repository/components/dropins/${LISTENER_JAR_BASENAME}:ro"
  else
    echo "[WARN] --enable-user-profile-listener set without --listener-jar; startup may fail if class is missing"
  fi
fi

compose_is_mount=""
compose_apim_mount=""
if [[ "$MOUNT_CONFIG" == "true" ]]; then
  compose_is_mount="      - ./config/is/deployment.toml:/home/wso2carbon/wso2is-\${IS_VERSION}/repository/conf/deployment.toml"
  compose_apim_mount="      - ./config/apim/deployment.toml:/home/wso2carbon/wso2am-\${APIM_VERSION}/repository/conf/deployment.toml"
fi

{
  cat <<EOF_COMPOSE
name: $COMPOSE_PROJECT_NAME

services:
  is:
    image: wso2/wso2is:\${IS_VERSION}
    hostname: is
    ports:
      - "${IS_HTTPS_PORT}:9443"
      - "${IS_HTTP_PORT}:9763"
EOF_COMPOSE
  if [[ "$MOUNT_CONFIG" == "true" ]]; then
    cat <<EOF_COMPOSE
    volumes:
$compose_is_mount
EOF_COMPOSE
    if [[ -n "$IS_EXTRA_VOLUME" ]]; then
      echo "$IS_EXTRA_VOLUME"
    fi
  elif [[ -n "$IS_EXTRA_VOLUME" ]]; then
    cat <<EOF_COMPOSE
    volumes:
$IS_EXTRA_VOLUME
EOF_COMPOSE
  fi

  cat <<EOF_COMPOSE
    restart: unless-stopped

  apim:
    image: wso2/wso2am:\${APIM_VERSION}
    hostname: apim
    depends_on:
      - is
    ports:
      - "${APIM_UI_PORT}:9443"
      - "${APIM_GW_HTTPS_PORT}:8243"
      - "${APIM_GW_HTTP_PORT}:8280"
EOF_COMPOSE
  if [[ "$MOUNT_CONFIG" == "true" ]]; then
    cat <<EOF_COMPOSE
    volumes:
$compose_apim_mount
EOF_COMPOSE
  fi
  cat <<'EOF_COMPOSE_END'
    restart: unless-stopped
EOF_COMPOSE_END
} | write_file "$OUTPUT_DIR/docker-compose.yml"

cat <<EOF_APIM | write_file "$OUTPUT_DIR/config/apim/deployment.toml"
[server]
hostname = "apim"
node_ip = "127.0.0.1"
base_path = "https://\$ref{server.hostname}:\${carbon.management.port}"
offset = 0

[transport.https.properties]
proxyPort = $APIM_UI_PORT
proxyHost = "$APIM_HOST"

[super_admin]
username = "$ADMIN_USERNAME"
password = "$ADMIN_PASSWORD"
create_admin_account = true

[database.apim_db]
type = "h2"
url = "jdbc:h2:./repository/database/WSO2AM_DB;AUTO_SERVER=TRUE"
username = "wso2carbon"
password = "wso2carbon"

[database.shared_db]
type = "h2"
url = "jdbc:h2:./repository/database/WSO2SHARED_DB;AUTO_SERVER=TRUE"
username = "wso2carbon"
password = "wso2carbon"

[apim.devportal]
url = "https://$APIM_HOST:${APIM_UI_PORT}/devportal"

[apim.publisher]
url = "https://$APIM_HOST:${APIM_UI_PORT}/publisher"

[apim.idp]
server_url = "https://$APIM_HOST:${APIM_UI_PORT}"
authorize_endpoint = "https://$APIM_HOST:${APIM_UI_PORT}/oauth2/authorize"
oidc_logout_endpoint = "https://$APIM_HOST:${APIM_UI_PORT}/oidc/logout"
oidc_check_session_endpoint = "https://$APIM_HOST:${APIM_UI_PORT}/oidc/checksession"

[apim.key_manager]
service_url = "https://\$ref{server.hostname}:\${carbon.management.port}/services/"
username = "$ADMIN_USERNAME"
password = "$ADMIN_PASSWORD"

[apim.throttling]
enable_data_publishing = false
EOF_APIM

cat <<EOF_IS | write_file "$OUTPUT_DIR/config/is/deployment.toml"
[server]
hostname = "is"
node_ip = "127.0.0.1"

[transport.https.properties]
proxyPort = $IS_HTTPS_PORT
proxyHost = "$IS_HOST"

[super_admin]
username = "$ADMIN_USERNAME"
password = "$ADMIN_PASSWORD"
create_admin_account = true

[database.identity_db]
type = "h2"
url = "jdbc:h2:./repository/database/WSO2IDENTITY_DB;AUTO_SERVER=TRUE"
username = "wso2carbon"
password = "wso2carbon"

[database.shared_db]
type = "h2"
url = "jdbc:h2:./repository/database/WSO2SHARED_DB;AUTO_SERVER=TRUE"
username = "wso2carbon"
password = "wso2carbon"

$LISTENER_BLOCK
[oauth.oidc]
id_token.add_tenant_domain = true
EOF_IS

cat <<EOF_ENV | write_file "$OUTPUT_DIR/.env"
COMPOSE_PROJECT_NAME=$COMPOSE_PROJECT_NAME
APIM_VERSION=$APIM_VERSION
IS_VERSION=$IS_VERSION
APIM_HOST=$APIM_HOST
IS_HOST=$IS_HOST
APIM_UI_PORT=$APIM_UI_PORT
APIM_GW_HTTPS_PORT=$APIM_GW_HTTPS_PORT
APIM_GW_HTTP_PORT=$APIM_GW_HTTP_PORT
IS_HTTPS_PORT=$IS_HTTPS_PORT
IS_HTTP_PORT=$IS_HTTP_PORT
APIM_ADMIN_USER=$ADMIN_USERNAME
APIM_ADMIN_PASS=$ADMIN_PASSWORD
MOUNT_CONFIG=$MOUNT_CONFIG
EOF_ENV

cat <<'EOF_OAS' | write_file "$OUTPUT_DIR/sample-api/openapi.yaml"
openapi: 3.0.3
info:
  title: Echo API
  version: 1.0.0
servers:
  - url: https://httpbin.org
paths:
  /anything:
    get:
      summary: Echo request metadata
      responses:
        '200':
          description: Successful response
          content:
            application/json:
              schema:
                type: object
EOF_OAS

if [[ "$KM_INTERNAL_SCHEME" == "http" ]]; then
  INTERNAL_BASE="http://is:9763"
  EXTERNAL_BASE="http://$IS_HOST:$IS_HTTP_PORT"
else
  INTERNAL_BASE="https://is:9443"
  EXTERNAL_BASE="https://$IS_HOST:$IS_HTTPS_PORT"
fi
ISSUER="$KM_ISSUER"
if [[ -z "$ISSUER" ]]; then
  ISSUER="$INTERNAL_BASE/oauth2/token"
fi
WELL_KNOWN="$KM_WELL_KNOWN"
if [[ -z "$WELL_KNOWN" ]]; then
  WELL_KNOWN="$INTERNAL_BASE/oauth2/.well-known/openid-configuration"
fi

cat <<EOF_KM | write_file "$OUTPUT_DIR/config/key-manager-is7.json"
{
  "name": "$KM_NAME",
  "displayName": "$KM_NAME",
  "type": "$KM_TYPE",
  "description": "WSO2 IS 7.x external key manager",
  "enabled": true,
  "issuer": "$ISSUER",
  "tokenEndpoint": "$INTERNAL_BASE/oauth2/token",
  "displayTokenEndpoint": "$EXTERNAL_BASE/oauth2/token",
  "revokeEndpoint": "$INTERNAL_BASE/oauth2/revoke",
  "displayRevokeEndpoint": "$EXTERNAL_BASE/oauth2/revoke",
  "introspectionEndpoint": "$INTERNAL_BASE/oauth2/introspect",
  "clientRegistrationEndpoint": "$INTERNAL_BASE/api/identity/oauth2/dcr/v1.1/register",
  "userInfoEndpoint": "$INTERNAL_BASE/scim2/Me",
  "wellKnownEndpoint": "$WELL_KNOWN",
  "enableOAuthAppCreation": true,
  "enableMapOAuthConsumerApps": true,
  "enableTokenGeneration": true,
  "enableSelfValidationJWT": $KM_SELF_VALIDATE_JWT,
  "additionalProperties": {
    "api_resource_management_endpoint": "$INTERNAL_BASE/api/server/v1/api-resources",
    "is7_roles_endpoint": "$INTERNAL_BASE/scim2/v2/Roles",
    "Authentication": "Basic $ADMIN_USERNAME:$ADMIN_PASSWORD",
    "Username": "$ADMIN_USERNAME",
    "Password": "$ADMIN_PASSWORD",
    "self_validate_jwt": $KM_SELF_VALIDATE_JWT
  },
  "availableGrantTypes": [
    "client_credentials",
    "password",
    "refresh_token",
    "authorization_code"
  ]
}
EOF_KM

cp "$OUTPUT_DIR/config/key-manager-is7.json" "$OUTPUT_DIR/config/key-manager.json"

cat <<EOF_KMENV | write_file "$OUTPUT_DIR/config/key-manager-values.env"
KM_NAME=$KM_NAME
KM_TYPE=$KM_TYPE
IS_INTERNAL_BASE=$INTERNAL_BASE
IS_EXTERNAL_BASE=$EXTERNAL_BASE
IS_ISSUER=$ISSUER
IS_WELL_KNOWN=$WELL_KNOWN
SELF_VALIDATE_JWT=$KM_SELF_VALIDATE_JWT
KM_USERNAME=$ADMIN_USERNAME
KM_PASSWORD=$ADMIN_PASSWORD
EOF_KMENV

echo "[OK] Generated stack in: $(cd "$OUTPUT_DIR" && pwd)"
echo "[OK] Files:"
echo "  - $OUTPUT_DIR/docker-compose.yml"
echo "  - $OUTPUT_DIR/config/apim/deployment.toml"
echo "  - $OUTPUT_DIR/config/is/deployment.toml"
echo "  - $OUTPUT_DIR/config/key-manager-is7.json"
echo "  - $OUTPUT_DIR/sample-api/openapi.yaml"
echo "[OK] Compose project name: $COMPOSE_PROJECT_NAME"
if [[ -n "$LISTENER_JAR_BASENAME" ]]; then
  echo "  - $OUTPUT_DIR/config/is/$LISTENER_JAR_BASENAME"
fi

APIM_ADMIN_URL="https://$APIM_HOST:${APIM_UI_PORT}/admin"
APIM_PUBLISHER_URL="https://$APIM_HOST:${APIM_UI_PORT}/publisher"
APIM_DEVPORTAL_URL="https://$APIM_HOST:${APIM_UI_PORT}/devportal"
APIM_GATEWAY_HTTPS_URL="https://$APIM_HOST:${APIM_GW_HTTPS_PORT}"
APIM_GATEWAY_HTTP_URL="http://$APIM_HOST:${APIM_GW_HTTP_PORT}"
IS_CONSOLE_URL="https://$IS_HOST:${IS_HTTPS_PORT}/console"
IS_OAUTH_TOKEN_URL="http://$IS_HOST:${IS_HTTP_PORT}/oauth2/token"

echo
echo "Access URLs:"
echo "  - APIM Admin: $APIM_ADMIN_URL"
echo "  - APIM Publisher: $APIM_PUBLISHER_URL"
echo "  - APIM DevPortal: $APIM_DEVPORTAL_URL"
echo "  - APIM Gateway HTTPS: $APIM_GATEWAY_HTTPS_URL"
echo "  - APIM Gateway HTTP: $APIM_GATEWAY_HTTP_URL"
echo "  - IS Console: $IS_CONSOLE_URL"
echo "  - IS OAuth2 Token: $IS_OAUTH_TOKEN_URL"
echo
echo "Default credentials:"
echo "  - Username: $ADMIN_USERNAME"
echo "  - Password: $ADMIN_PASSWORD"

echo
echo "Next commands:"
echo "  cd $OUTPUT_DIR"
echo "  docker compose --env-file .env up -d"
echo "  bash $SCRIPT_DIR/apim_is_ops.sh register-is7-key-manager --apim-base https://$APIM_HOST:$APIM_UI_PORT --is-internal-base $INTERNAL_BASE --is-external-base $EXTERNAL_BASE --insecure"
echo "  # if /admin or /console opens fail-whale due forwarded-port mismatch:"
echo "  bash $SCRIPT_DIR/diagnose_stack.sh --stack-dir $OUTPUT_DIR --apim-base https://$APIM_HOST:$APIM_UI_PORT --is-base http://$IS_HOST:$IS_HTTP_PORT --auto-fix --insecure"
echo "  # or use static payload file:"
echo "  bash $SCRIPT_DIR/apim_is_ops.sh register-key-manager --apim-base https://$APIM_HOST:$APIM_UI_PORT --config $OUTPUT_DIR/config/key-manager-is7.json --insecure"
