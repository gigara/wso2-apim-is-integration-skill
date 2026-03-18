#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPS_SCRIPT="$SCRIPT_DIR/apim_is_ops.sh"

APIM_BASE="${APIM_BASE:-https://localhost:9543}"
IS_BASE="${IS_BASE:-http://localhost:9764}"
IS_MANAGEMENT_BASE="${IS_MANAGEMENT_BASE:-}"
ADMIN_USERNAME="${APIM_ADMIN_USER:-admin}"
ADMIN_PASSWORD="${APIM_ADMIN_PASS:-admin}"
INSECURE="false"
TIMEOUT="30"

OPENAPI_FILE=""
API_NAME=""
API_CONTEXT=""
API_VERSION="1.0.0"
API_PROVIDER="admin"
BACKEND_URL=""
OVERWRITE_API="false"
PUBLISH_API="true"
DEPLOY_REVISION="true"
DEPLOYMENT_ENVIRONMENT="Default"
DEPLOYMENT_VHOST="localhost"
REVISION_DESCRIPTION="Initial deployment"

APP_NAME=""
APP_DESCRIPTION=""
APP_THROTTLING_POLICY="Unlimited"
SUBSCRIPTION_THROTTLING_POLICY="Unlimited"

KEY_MANAGER_NAME="WSO2-IS7"
KEY_TYPE="PRODUCTION"
GRANT_TYPES="password,refresh_token"
GRANT_TYPES_SET="false"
CALLBACK_URL=""
VALIDITY_SECONDS="3600"

SKIP_TOKEN="false"
TOKEN_GRANT_TYPE="password"
TOKEN_GRANT_TYPE_SET="false"
TOKEN_SCOPE=""
TOKEN_USERNAME="${APIM_TOKEN_USERNAME:-demo.user}"
TOKEN_PASSWORD="${APIM_TOKEN_PASSWORD:-Demo12345}"
AUTH_MODE="password"

ENSURE_IS_USER="true"
ENSURE_IS_USER_SET="false"
IS_USER_USERNAME=""
IS_USER_PASSWORD=""
IS_USER_GIVEN_NAME="${APIM_IS_USER_GIVEN_NAME:-Demo}"
IS_USER_FAMILY_NAME="${APIM_IS_USER_FAMILY_NAME:-User}"
IS_USER_EMAIL="${APIM_IS_USER_EMAIL:-demo.user@example.com}"
IS_USER_FORCE_RESET_PASSWORD="false"

OUTPUT_ENV_FILE=""

INVOKE_URL=""
INVOKE_METHOD="GET"
INVOKE_BODY=""
INVOKE_CONTENT_TYPE="application/json"

WAIT_TIMEOUT_SECONDS="300"
WAIT_INTERVAL_SECONDS="5"
SKIP_WAIT="false"

usage() {
  cat <<'USAGE'
Usage:
  onboard_api.sh [global options] --openapi <file> --name <name> --context <ctx> --backend-url <url> [options]

Global options:
  --apim-base <url>                APIM base URL (default: https://localhost:9543)
  --is-base <url>                  IS token base URL (default: http://localhost:9764)
  --is-management-base <url>       IS management base for SCIM/user ops (default: auto-derive from --is-base)
  --admin-username <user>          APIM admin username (default: admin)
  --admin-password <pass>          APIM admin password (default: admin)
  --insecure                       Disable TLS certificate verification
  --timeout <seconds>              Request timeout (default: 30)
  --wait-timeout <seconds>         Service readiness timeout (default: 300)
  --wait-interval <seconds>        Readiness retry interval (default: 5)
  --skip-wait                      Skip APIM/IS readiness wait

API import/publish options:
  --openapi <file>                 OpenAPI file path (required)
  --name <name>                    API name (required)
  --context <ctx>                  API context (required, example: /echo)
  --version <v>                    API version (default: 1.0.0)
  --provider <p>                   API provider (default: admin)
  --backend-url <url>              Backend endpoint URL (required)
  --overwrite-api                  Pass --overwrite on import
  --skip-publish                   Skip publish after import
  --skip-deploy                    Skip revision create/deploy
  --deployment-environment <name>  Gateway deployment environment (default: Default)
  --deployment-vhost <host>        Gateway vhost (default: localhost)
  --revision-description <text>    Revision description

Application/subscription options:
  --app-name <name>                App name (default: <api-name>-app)
  --app-description <text>         App description
  --app-throttling-policy <name>   App policy (default: Unlimited)
  --subscription-throttling-policy <name>
                                   Subscription policy (default: Unlimited)

Key generation options:
  --auth-mode <mode>              Auth mode: password|client_credentials (default: password)
  --key-manager <name>             Key manager name (default: WSO2-IS7)
  --key-type <type>                Key type (default: PRODUCTION)
  --grant-types <csv>              Grants (default for password mode: password,refresh_token)
  --callback-url <url>             Callback URL (required for auth-code/implicit flows)
  --validity <seconds>             Key validity (default: 3600)

IS user bootstrap options:
  --ensure-is-user                 Ensure IS user exists before password grant login
  --skip-ensure-is-user            Skip IS user bootstrap (default is enabled for password mode)
  --is-user-username <user>        IS username to ensure (default: --token-username)
  --is-user-password <pass>        IS password to ensure (default: --token-password)
  --is-user-given-name <name>      Optional given name for new user
  --is-user-family-name <name>     Optional family name for new user
  --is-user-email <email>          Optional email for new user
  --is-user-force-reset-password   Reset password if user already exists

Token/invoke options:
  --skip-token                     Stop after key generation
  --token-grant-type <type>        Token grant (default for password mode: password)
  --token-scope <scope>            Optional token scope
  --token-username <user>          For password grant (default: demo.user)
  --token-password <pass>          For password grant (default: Demo12345)
  --invoke-url <url>               Optional gateway URL to invoke
  --invoke-method <HTTP>           Invoke method (default: GET)
  --invoke-body <payload>          Invoke request payload
  --invoke-content-type <type>     Invoke content type (default: application/json)
  --output-env <file>              Write generated IDs/credentials to env-style file
USAGE
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --apim-base)
        APIM_BASE="$2"; shift 2 ;;
      --is-base)
        IS_BASE="$2"; shift 2 ;;
      --is-management-base)
        IS_MANAGEMENT_BASE="$2"; shift 2 ;;
      --admin-username)
        ADMIN_USERNAME="$2"; shift 2 ;;
      --admin-password)
        ADMIN_PASSWORD="$2"; shift 2 ;;
      --insecure)
        INSECURE="true"; shift ;;
      --timeout)
        TIMEOUT="$2"; shift 2 ;;
      --wait-timeout)
        WAIT_TIMEOUT_SECONDS="$2"; shift 2 ;;
      --wait-interval)
        WAIT_INTERVAL_SECONDS="$2"; shift 2 ;;
      --skip-wait)
        SKIP_WAIT="true"; shift ;;
      --openapi)
        OPENAPI_FILE="$2"; shift 2 ;;
      --name)
        API_NAME="$2"; shift 2 ;;
      --context)
        API_CONTEXT="$2"; shift 2 ;;
      --version)
        API_VERSION="$2"; shift 2 ;;
      --provider)
        API_PROVIDER="$2"; shift 2 ;;
      --backend-url)
        BACKEND_URL="$2"; shift 2 ;;
      --overwrite-api)
        OVERWRITE_API="true"; shift ;;
      --skip-publish)
        PUBLISH_API="false"; shift ;;
      --skip-deploy)
        DEPLOY_REVISION="false"; shift ;;
      --deployment-environment)
        DEPLOYMENT_ENVIRONMENT="$2"; shift 2 ;;
      --deployment-vhost)
        DEPLOYMENT_VHOST="$2"; shift 2 ;;
      --revision-description)
        REVISION_DESCRIPTION="$2"; shift 2 ;;
      --app-name)
        APP_NAME="$2"; shift 2 ;;
      --app-description)
        APP_DESCRIPTION="$2"; shift 2 ;;
      --app-throttling-policy)
        APP_THROTTLING_POLICY="$2"; shift 2 ;;
      --subscription-throttling-policy)
        SUBSCRIPTION_THROTTLING_POLICY="$2"; shift 2 ;;
      --key-manager)
        KEY_MANAGER_NAME="$2"; shift 2 ;;
      --key-type)
        KEY_TYPE="$2"; shift 2 ;;
      --auth-mode)
        AUTH_MODE="$2"; shift 2 ;;
      --grant-types)
        GRANT_TYPES="$2"; GRANT_TYPES_SET="true"; shift 2 ;;
      --callback-url)
        CALLBACK_URL="$2"; shift 2 ;;
      --validity)
        VALIDITY_SECONDS="$2"; shift 2 ;;
      --ensure-is-user)
        ENSURE_IS_USER="true"; ENSURE_IS_USER_SET="true"; shift ;;
      --skip-ensure-is-user)
        ENSURE_IS_USER="false"; ENSURE_IS_USER_SET="true"; shift ;;
      --is-user-username)
        IS_USER_USERNAME="$2"; shift 2 ;;
      --is-user-password)
        IS_USER_PASSWORD="$2"; shift 2 ;;
      --is-user-given-name)
        IS_USER_GIVEN_NAME="$2"; shift 2 ;;
      --is-user-family-name)
        IS_USER_FAMILY_NAME="$2"; shift 2 ;;
      --is-user-email)
        IS_USER_EMAIL="$2"; shift 2 ;;
      --is-user-force-reset-password)
        IS_USER_FORCE_RESET_PASSWORD="true"; shift ;;
      --skip-token)
        SKIP_TOKEN="true"; shift ;;
      --token-grant-type)
        TOKEN_GRANT_TYPE="$2"; TOKEN_GRANT_TYPE_SET="true"; shift 2 ;;
      --token-scope)
        TOKEN_SCOPE="$2"; shift 2 ;;
      --token-username)
        TOKEN_USERNAME="$2"; shift 2 ;;
      --token-password)
        TOKEN_PASSWORD="$2"; shift 2 ;;
      --invoke-url)
        INVOKE_URL="$2"; shift 2 ;;
      --invoke-method)
        INVOKE_METHOD="$2"; shift 2 ;;
      --invoke-body)
        INVOKE_BODY="$2"; shift 2 ;;
      --invoke-content-type)
        INVOKE_CONTENT_TYPE="$2"; shift 2 ;;
      --output-env)
        OUTPUT_ENV_FILE="$2"; shift 2 ;;
      -h|--help)
        usage
        exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage
        exit 1 ;;
    esac
  done

  if [[ -z "$OPENAPI_FILE" || -z "$API_NAME" || -z "$API_CONTEXT" || -z "$BACKEND_URL" ]]; then
    echo "[ERROR] Missing required arguments" >&2
    usage
    exit 1
  fi

  if [[ ! -f "$OPENAPI_FILE" ]]; then
    echo "[ERROR] OpenAPI file not found: $OPENAPI_FILE" >&2
    exit 1
  fi

  if [[ -z "$APP_NAME" ]]; then
    APP_NAME="${API_NAME}-app"
  fi
  if [[ -z "$APP_DESCRIPTION" ]]; then
    APP_DESCRIPTION="Application for ${API_NAME}"
  fi

  if [[ "$AUTH_MODE" != "client_credentials" && "$AUTH_MODE" != "password" ]]; then
    echo "[ERROR] --auth-mode must be password or client_credentials" >&2
    exit 1
  fi

  if [[ "$KEY_MANAGER_NAME" == "WSO2-IS-7" ]]; then
    echo "[WARN] Normalizing key manager alias WSO2-IS-7 -> WSO2-IS7"
    KEY_MANAGER_NAME="WSO2-IS7"
  fi

  if [[ "$AUTH_MODE" == "client_credentials" ]]; then
    if [[ "$GRANT_TYPES_SET" == "false" ]]; then
      GRANT_TYPES="client_credentials"
    fi
    if [[ "$TOKEN_GRANT_TYPE_SET" == "false" ]]; then
      TOKEN_GRANT_TYPE="client_credentials"
    fi
  else
    if [[ "$GRANT_TYPES_SET" == "false" ]]; then
      GRANT_TYPES="password,refresh_token"
    fi
    if [[ "$TOKEN_GRANT_TYPE_SET" == "false" ]]; then
      TOKEN_GRANT_TYPE="password"
    fi
    if [[ "$ENSURE_IS_USER_SET" == "false" ]]; then
      ENSURE_IS_USER="true"
    fi
    if [[ -z "$TOKEN_USERNAME" || -z "$TOKEN_PASSWORD" ]]; then
      echo "[ERROR] --token-username and --token-password are required when --auth-mode password" >&2
      exit 1
    fi
  fi

  if [[ "$ENSURE_IS_USER" == "true" ]]; then
    if [[ -z "$IS_USER_USERNAME" ]]; then
      IS_USER_USERNAME="$TOKEN_USERNAME"
    fi
    if [[ -z "$IS_USER_PASSWORD" ]]; then
      IS_USER_PASSWORD="$TOKEN_PASSWORD"
    fi
    if [[ -z "$IS_USER_USERNAME" || -z "$IS_USER_PASSWORD" ]]; then
      echo "[ERROR] --ensure-is-user requires username/password via --is-user-* or --token-* options" >&2
      exit 1
    fi
  fi
}

ops_global_args() {
  local is_base="${1:-$IS_BASE}"
  local args=(
    --apim-base "$APIM_BASE"
    --is-base "$is_base"
    --admin-username "$ADMIN_USERNAME"
    --admin-password "$ADMIN_PASSWORD"
    --timeout "$TIMEOUT"
  )
  if [[ "$INSECURE" == "true" ]]; then
    args+=(--insecure)
  fi
  printf '%s\n' "${args[@]}"
}

run_ops() {
  run_ops_with_is_base "$IS_BASE" "$@"
}

run_ops_with_is_base() {
  local is_base="$1"
  shift
  local cmd=("$@")
  local global=()
  while IFS= read -r a; do
    global+=("$a")
  done < <(ops_global_args "$is_base")

  local out
  set +e
  out="$("$OPS_SCRIPT" "${global[@]}" "${cmd[@]}" 2>&1)"
  local status=$?
  set -e

  printf '%s\n' "$out"
  return "$status"
}

derive_is_management_base() {
  if [[ -n "$IS_MANAGEMENT_BASE" ]]; then
    printf '%s\n' "${IS_MANAGEMENT_BASE%/}"
    return 0
  fi

  local origin scheme host port
  origin="$(printf '%s' "${IS_BASE%/}" | sed -E 's#^(https?://[^/]+).*$#\1#')"
  scheme="$(printf '%s' "$origin" | sed -E 's#^([a-zA-Z][a-zA-Z0-9+.-]*)://.*$#\1#')"
  host="$(printf '%s' "${origin#*://}" | cut -d: -f1)"
  port="$(printf '%s' "${origin#*://}" | cut -s -d: -f2)"

  if [[ "$scheme" == "https" ]]; then
    printf '%s\n' "$origin"
    return 0
  fi

  if [[ -z "$port" ]]; then
    port="9443"
  elif [[ "$port" == "9764" ]]; then
    port="9644"
  elif [[ "$port" == "9763" ]]; then
    port="9443"
  fi

  printf 'https://%s:%s\n' "$host" "$port"
}

extract_named_value() {
  local text="$1"
  local name="$2"
  sed -n "s/^${name}=//p" <<<"$text" | tail -n1
}

write_output_env() {
  local file="$1"
  local api_id="$2"
  local app_id="$3"
  local client_id="$4"
  local client_secret="$5"
  local access_token="$6"
  local token_issuer="$7"

  local dir
  dir="$(dirname "$file")"
  mkdir -p "$dir"

  {
    local is_root="${IS_BASE%/}"
    local is_mgmt_root
    is_mgmt_root="$(derive_is_management_base)"
    printf 'APIM_BASE=%s\n' "$APIM_BASE"
    printf 'IS_BASE=%s\n' "$IS_BASE"
    printf 'IS_MANAGEMENT_BASE=%s\n' "$is_mgmt_root"
    printf 'APIM_API_ID=%s\n' "$api_id"
    printf 'APIM_APPLICATION_ID=%s\n' "$app_id"
    printf 'APIM_CLIENT_ID=%s\n' "$client_id"
    printf 'APIM_CLIENT_SECRET=%s\n' "$client_secret"
    printf 'APIM_KEY_MANAGER=%s\n' "$KEY_MANAGER_NAME"
    printf 'APIM_TOKEN_GRANT_TYPE=%s\n' "$TOKEN_GRANT_TYPE"
    printf 'APIM_TOKEN_SCOPE=%s\n' "$TOKEN_SCOPE"
    printf 'APIM_TOKEN_USERNAME=%s\n' "$TOKEN_USERNAME"
    printf 'APIM_TOKEN_PASSWORD=%s\n' "$TOKEN_PASSWORD"
    printf 'APIM_GATEWAY_URL=%s\n' "$INVOKE_URL"
    printf 'APIM_AUTH_MODE=%s\n' "$AUTH_MODE"
    printf 'APIM_IS_USER_USERNAME=%s\n' "$IS_USER_USERNAME"
    printf 'APIM_IS_USER_EMAIL=%s\n' "$IS_USER_EMAIL"
    printf 'AUTH_JWKS_URL=%s/oauth2/jwks\n' "$is_root"
    printf 'AUTH_TOKEN_ENDPOINT=%s/oauth2/token\n' "$is_root"
    if [[ -n "$token_issuer" ]]; then
      printf 'AUTH_ISSUER=%s\n' "$token_issuer"
    fi
    printf 'AUTH_GATEWAY_ASSERTION_HEADER=%s\n' "x-jwt-assertion"
    if [[ -n "$access_token" ]]; then
      printf 'APIM_ACCESS_TOKEN=%s\n' "$access_token"
    fi
    if [[ "$AUTH_MODE" == "password" ]]; then
      printf 'APP_LOGIN_USERNAME=%s\n' "$TOKEN_USERNAME"
      printf 'APP_LOGIN_PASSWORD=%s\n' "$TOKEN_PASSWORD"
    fi
  } > "$file"

  chmod 600 "$file" 2>/dev/null || true
  echo "[OK] Wrote env output to $file"
}

extract_jwt_issuer() {
  local token="$1"
  [[ -z "$token" ]] && return 0

  local payload
  payload="$(awk -F'.' '{print $2}' <<<"$token")"
  [[ -z "$payload" ]] && return 0

  payload="${payload//-/+}"
  payload="${payload//_/\/}"
  local remainder=$(( ${#payload} % 4 ))
  if [[ "$remainder" -eq 2 ]]; then
    payload="${payload}=="
  elif [[ "$remainder" -eq 3 ]]; then
    payload="${payload}="
  elif [[ "$remainder" -eq 1 ]]; then
    return 0
  fi

  if ! command -v openssl >/dev/null 2>&1; then
    return 0
  fi

  local decoded
  decoded="$(printf '%s' "$payload" | openssl base64 -d -A 2>/dev/null || true)"
  [[ -z "$decoded" ]] && return 0

  if command -v jq >/dev/null 2>&1; then
    jq -r '.iss // empty' <<<"$decoded" 2>/dev/null || true
  else
    sed -nE 's/.*"iss"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' <<<"$decoded" | head -n1
  fi
}

http_reachable() {
  local url="$1"
  local status
  if [[ "$INSECURE" == "true" ]]; then
    status="$(curl -k --silent --show-error --connect-timeout "$TIMEOUT" --max-time "$TIMEOUT" -o /dev/null -w "%{http_code}" "$url" 2>/dev/null || true)"
  else
    status="$(curl --silent --show-error --connect-timeout "$TIMEOUT" --max-time "$TIMEOUT" -o /dev/null -w "%{http_code}" "$url" 2>/dev/null || true)"
  fi

  [[ -n "$status" && "$status" != "000" ]]
}

wait_for_service() {
  local name="$1"
  local url="$2"

  local start
  start="$(date +%s)"
  while true; do
    if http_reachable "$url"; then
      echo "[OK] $name is reachable: $url"
      return 0
    fi

    local now
    now="$(date +%s)"
    local elapsed=$((now - start))
    if [[ "$elapsed" -ge "$WAIT_TIMEOUT_SECONDS" ]]; then
      echo "[ERROR] Timed out waiting for $name readiness: $url"
      return 1
    fi
    echo "[WAIT] $name not ready yet. Retrying in ${WAIT_INTERVAL_SECONDS}s"
    sleep "$WAIT_INTERVAL_SECONDS"
  done
}

main() {
  parse_args "$@"

  if [[ ! -x "$OPS_SCRIPT" ]]; then
    echo "[ERROR] Missing helper script: $OPS_SCRIPT" >&2
    exit 1
  fi

  if [[ "$SKIP_WAIT" == "false" ]]; then
    echo "[STEP] Waiting for APIM and IS readiness"
    wait_for_service "APIM" "$APIM_BASE/publisher"
    wait_for_service "IS" "$IS_BASE/oauth2/token"
  fi

  if [[ "$ENSURE_IS_USER" == "true" ]]; then
    echo "[STEP] Ensuring IS user for password-based login"
    local is_user_base
    is_user_base="$(derive_is_management_base)"
    echo "[INFO] IS user bootstrap endpoint base: $is_user_base"
    local user_cmd=(ensure-is-user --username "$IS_USER_USERNAME" --password "$IS_USER_PASSWORD")
    [[ -n "$IS_USER_GIVEN_NAME" ]] && user_cmd+=(--given-name "$IS_USER_GIVEN_NAME")
    [[ -n "$IS_USER_FAMILY_NAME" ]] && user_cmd+=(--family-name "$IS_USER_FAMILY_NAME")
    [[ -n "$IS_USER_EMAIL" ]] && user_cmd+=(--email "$IS_USER_EMAIL")
    [[ "$IS_USER_FORCE_RESET_PASSWORD" == "true" ]] && user_cmd+=(--force-reset-password)
    local user_output
    user_output="$(run_ops_with_is_base "$is_user_base" "${user_cmd[@]}")" || {
      printf '%s\n' "$user_output"
      echo "[ERROR] Failed to ensure IS user" >&2
      exit 1
    }
    printf '%s\n' "$user_output"
  fi

  echo "[STEP] Importing API"
  local import_cmd=(import-api --openapi "$OPENAPI_FILE" --name "$API_NAME" --context "$API_CONTEXT" --version "$API_VERSION" --provider "$API_PROVIDER" --backend-url "$BACKEND_URL" --deployment-environment "$DEPLOYMENT_ENVIRONMENT" --deployment-vhost "$DEPLOYMENT_VHOST" --revision-description "$REVISION_DESCRIPTION")
  [[ "$OVERWRITE_API" == "true" ]] && import_cmd+=(--overwrite)
  [[ "$PUBLISH_API" == "true" ]] && import_cmd+=(--publish)
  [[ "$DEPLOY_REVISION" == "true" ]] && import_cmd+=(--deploy-revision)
  local import_output
  import_output="$(run_ops "${import_cmd[@]}")" || {
    printf '%s\n' "$import_output"
    echo "[ERROR] API import failed" >&2
    exit 1
  }
  printf '%s\n' "$import_output"

  local api_id
  api_id="$(extract_named_value "$import_output" "API_ID")"
  if [[ -z "$api_id" ]]; then
    echo "[ERROR] API_ID was not found in import output" >&2
    exit 1
  fi

  echo "[STEP] Creating or reusing application"
  local app_output
  app_output="$(run_ops create-app --name "$APP_NAME" --description "$APP_DESCRIPTION" --throttling-policy "$APP_THROTTLING_POLICY" --reuse-existing --unique-on-conflict)" || {
    printf '%s\n' "$app_output"
    echo "[ERROR] Application create/reuse failed" >&2
    exit 1
  }
  printf '%s\n' "$app_output"

  local app_id
  app_id="$(extract_named_value "$app_output" "APPLICATION_ID")"
  if [[ -z "$app_id" ]]; then
    echo "[ERROR] APPLICATION_ID was not found in create-app output" >&2
    exit 1
  fi

  echo "[STEP] Subscribing app to API"
  local sub_output
  set +e
  sub_output="$(run_ops subscribe --api-id "$api_id" --app-id "$app_id" --throttling-policy "$SUBSCRIPTION_THROTTLING_POLICY")"
  local sub_status=$?
  set -e
  printf '%s\n' "$sub_output"
  if [[ "$sub_status" -ne 0 ]]; then
    if grep -qiE "HTTP 409|already exists|duplicate|subscription.+exist" <<<"$sub_output"; then
      echo "[WARN] Subscription already exists. Continuing."
    else
      echo "[ERROR] Subscription failed" >&2
      exit 1
    fi
  fi

  echo "[STEP] Generating keys"
  local key_output
  local key_cmd=(generate-keys --app-id "$app_id" --key-type "$KEY_TYPE" --grant-types "$GRANT_TYPES" --validity "$VALIDITY_SECONDS")
  [[ -n "$KEY_MANAGER_NAME" ]] && key_cmd+=(--key-manager "$KEY_MANAGER_NAME")
  [[ -n "$CALLBACK_URL" ]] && key_cmd+=(--callback-url "$CALLBACK_URL")
  key_output="$(run_ops "${key_cmd[@]}")" || {
    printf '%s\n' "$key_output"
    echo "[ERROR] Key generation failed" >&2
    exit 1
  }
  printf '%s\n' "$key_output"

  local client_id client_secret
  client_id="$(extract_named_value "$key_output" "CLIENT_ID")"
  client_secret="$(extract_named_value "$key_output" "CLIENT_SECRET")"
  if [[ -z "$client_id" || -z "$client_secret" ]]; then
    echo "[ERROR] CLIENT_ID/CLIENT_SECRET missing from key generation output" >&2
    exit 1
  fi

  local access_token=""
  local token_issuer=""
  if [[ "$SKIP_TOKEN" == "false" ]]; then
    echo "[STEP] Issuing OAuth token from IS"
    local token_cmd=(issue-token --client-id "$client_id" --client-secret "$client_secret" --grant-type "$TOKEN_GRANT_TYPE")
    [[ -n "$TOKEN_SCOPE" ]] && token_cmd+=(--scope "$TOKEN_SCOPE")
    [[ -n "$TOKEN_USERNAME" ]] && token_cmd+=(--username "$TOKEN_USERNAME")
    [[ -n "$TOKEN_PASSWORD" ]] && token_cmd+=(--password "$TOKEN_PASSWORD")

    local token_output
    token_output="$(run_ops "${token_cmd[@]}")" || {
      printf '%s\n' "$token_output"
      echo "[ERROR] Token request failed" >&2
      exit 1
    }
    printf '%s\n' "$token_output"

    access_token="$(extract_named_value "$token_output" "ACCESS_TOKEN")"
    if [[ -z "$access_token" ]]; then
      echo "[ERROR] ACCESS_TOKEN missing from token response" >&2
      exit 1
    fi
    token_issuer="$(extract_jwt_issuer "$access_token" || true)"
    if [[ -n "$token_issuer" ]]; then
      echo "TOKEN_ISSUER=$token_issuer"
    fi
  fi

  if [[ -n "$INVOKE_URL" ]]; then
    if [[ -z "$access_token" ]]; then
      echo "[WARN] --invoke-url was provided, but token step was skipped. Invocation is skipped."
    else
      echo "[STEP] Invoking API through APIM gateway"
      local invoke_cmd=(invoke --url "$INVOKE_URL" --access-token "$access_token" --method "$INVOKE_METHOD" --content-type "$INVOKE_CONTENT_TYPE")
      [[ -n "$INVOKE_BODY" ]] && invoke_cmd+=(--body "$INVOKE_BODY")
      local invoke_output
      invoke_output="$(run_ops "${invoke_cmd[@]}")" || {
        printf '%s\n' "$invoke_output"
        echo "[ERROR] Gateway invoke failed" >&2
        exit 1
      }
      printf '%s\n' "$invoke_output"
    fi
  fi

  echo
  echo "[RESULT] Onboarding completed"
  echo "API_ID=$api_id"
  echo "APPLICATION_ID=$app_id"
  echo "CLIENT_ID=$client_id"
  echo "CLIENT_SECRET=$client_secret"
  [[ -n "$access_token" ]] && echo "ACCESS_TOKEN=$access_token"
  [[ -n "$token_issuer" ]] && echo "TOKEN_ISSUER=$token_issuer"
  if [[ "$AUTH_MODE" == "password" ]]; then
    echo "LOGIN_USERNAME=$TOKEN_USERNAME"
    echo "LOGIN_PASSWORD=$TOKEN_PASSWORD"
  fi

  if [[ -n "$OUTPUT_ENV_FILE" ]]; then
    write_output_env "$OUTPUT_ENV_FILE" "$api_id" "$app_id" "$client_id" "$client_secret" "$access_token" "$token_issuer"
  fi
}

main "$@"
