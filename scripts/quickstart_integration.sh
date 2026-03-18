#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SETUP_SCRIPT="$SCRIPT_DIR/setup_stack.sh"
DIAG_SCRIPT="$SCRIPT_DIR/diagnose_stack.sh"
OPS_SCRIPT="$SCRIPT_DIR/apim_is_ops.sh"
ONBOARD_SCRIPT="$SCRIPT_DIR/onboard_api.sh"

STACK_DIR=""
OPENAPI_FILE=""
API_NAME=""
API_CONTEXT=""
BACKEND_URL=""

APIM_VERSION="4.6.0"
IS_VERSION="7.2.0"
APIM_HOST="localhost"
IS_HOST="localhost"
ADMIN_USERNAME="admin"
ADMIN_PASSWORD="admin"
KEY_MANAGER_NAME="WSO2-IS7"
OUTPUT_ENV_FILE=""

SKIP_SETUP="false"
SKIP_ONBOARD="false"
FORCE_SETUP="false"
RESET_DATA="false"
INSECURE="false"

usage() {
  cat <<'USAGE'
Usage:
  quickstart_integration.sh --stack-dir <dir> [integration options] [flags]

Required options:
  --stack-dir <dir>                 Stack directory

Integration options (required unless --skip-onboard):
  --openapi <file>                  OpenAPI file path
  --name <name>                     API name
  --context <ctx>                   API context
  --backend-url <url>               Backend URL
  --output-env <file>               Optional env output target

Setup options:
  --apim-version <v>                APIM version (default: 4.6.0)
  --is-version <v>                  IS version (default: 7.2.0)
  --apim-host <host>                APIM host (default: localhost)
  --is-host <host>                  IS host (default: localhost)
  --admin-username <user>           Admin username (default: admin)
  --admin-password <pass>           Admin password (default: admin)
  --force-setup                     Regenerate stack files with --force
  --skip-setup                      Skip setup_stack.sh generation
  --reset-data                      Run docker compose down -v before up

Flow options:
  --skip-onboard                    Stop after key manager registration
  --key-manager <name>              Key manager name (default: WSO2-IS7)
  --insecure                        Pass --insecure to script calls
  -h, --help                        Show help
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stack-dir)
      STACK_DIR="$2"; shift 2 ;;
    --openapi)
      OPENAPI_FILE="$2"; shift 2 ;;
    --name)
      API_NAME="$2"; shift 2 ;;
    --context)
      API_CONTEXT="$2"; shift 2 ;;
    --backend-url)
      BACKEND_URL="$2"; shift 2 ;;
    --output-env)
      OUTPUT_ENV_FILE="$2"; shift 2 ;;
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
    --force-setup)
      FORCE_SETUP="true"; shift ;;
    --skip-setup)
      SKIP_SETUP="true"; shift ;;
    --reset-data)
      RESET_DATA="true"; shift ;;
    --skip-onboard)
      SKIP_ONBOARD="true"; shift ;;
    --key-manager)
      KEY_MANAGER_NAME="$2"; shift 2 ;;
    --insecure)
      INSECURE="true"; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "[ERROR] Unknown option: $1" >&2
      usage
      exit 1 ;;
  esac
done

if [[ -z "$STACK_DIR" ]]; then
  echo "[ERROR] --stack-dir is required" >&2
  usage
  exit 1
fi

if [[ "$SKIP_ONBOARD" != "true" ]]; then
  if [[ -z "$OPENAPI_FILE" || -z "$API_NAME" || -z "$API_CONTEXT" || -z "$BACKEND_URL" ]]; then
    echo "[ERROR] --openapi, --name, --context, --backend-url are required unless --skip-onboard" >&2
    usage
    exit 1
  fi
fi

STACK_DIR="$(mkdir -p "$STACK_DIR" && cd "$STACK_DIR" && pwd)"

insecure_args=()
if [[ "$INSECURE" == "true" ]]; then
  insecure_args+=(--insecure)
fi

if [[ "$SKIP_SETUP" != "true" ]]; then
  echo "[STEP] Generating stack files"
  setup_cmd=(
    bash "$SETUP_SCRIPT"
    --output-dir "$STACK_DIR"
    --apim-version "$APIM_VERSION"
    --is-version "$IS_VERSION"
    --apim-host "$APIM_HOST"
    --is-host "$IS_HOST"
    --admin-username "$ADMIN_USERNAME"
    --admin-password "$ADMIN_PASSWORD"
  )
  [[ "$FORCE_SETUP" == "true" ]] && setup_cmd+=(--force)
  "${setup_cmd[@]}"
fi

if [[ ! -f "$STACK_DIR/.env" ]]; then
  echo "[ERROR] Missing $STACK_DIR/.env. Run setup first or remove --skip-setup." >&2
  exit 1
fi

set -a
source "$STACK_DIR/.env"
set +a

APIM_BASE="https://${APIM_HOST}:${APIM_UI_PORT}"
IS_TOKEN_BASE="http://${IS_HOST}:${IS_HTTP_PORT}"
IS_MGMT_BASE="https://${IS_HOST}:${IS_HTTPS_PORT}"

echo "[STEP] Starting Docker stack"
if [[ "$RESET_DATA" == "true" ]]; then
  echo "[INFO] Resetting docker compose data volumes"
  (cd "$STACK_DIR" && docker compose -f docker-compose.yml down -v || true)
fi
(cd "$STACK_DIR" && docker compose --env-file .env -f docker-compose.yml up -d)

echo "[STEP] Applying diagnostics auto-fix for APIM/IS browser network errors"
bash "$DIAG_SCRIPT" \
  --stack-dir "$STACK_DIR" \
  --apim-base "$APIM_BASE" \
  --is-base "$IS_MGMT_BASE" \
  --auto-fix \
  "${insecure_args[@]}"

echo "[STEP] Registering IS7 key manager"
bash "$OPS_SCRIPT" \
  register-is7-key-manager \
  --apim-base "$APIM_BASE" \
  --is-internal-base "http://is:9763" \
  --is-external-base "$IS_TOKEN_BASE" \
  --name "$KEY_MANAGER_NAME" \
  "${insecure_args[@]}"

if [[ "$SKIP_ONBOARD" != "true" ]]; then
  echo "[STEP] Onboarding API (default password auth flow)"
  onboard_cmd=(
    bash "$ONBOARD_SCRIPT"
    --apim-base "$APIM_BASE"
    --is-base "$IS_TOKEN_BASE"
    --is-management-base "$IS_MGMT_BASE"
    --openapi "$OPENAPI_FILE"
    --name "$API_NAME"
    --context "$API_CONTEXT"
    --backend-url "$BACKEND_URL"
    --key-manager "$KEY_MANAGER_NAME"
  )
  if [[ -n "$OUTPUT_ENV_FILE" ]]; then
    onboard_cmd+=(--output-env "$OUTPUT_ENV_FILE")
  fi
  onboard_cmd+=("${insecure_args[@]}")
  "${onboard_cmd[@]}"
fi

echo
echo "[DONE] Quickstart completed"
echo "APIM Admin: https://${APIM_HOST}:${APIM_UI_PORT}/admin"
echo "APIM Publisher: https://${APIM_HOST}:${APIM_UI_PORT}/publisher"
echo "IS Console: https://${IS_HOST}:${IS_HTTPS_PORT}/console"
echo "IS Token Endpoint: http://${IS_HOST}:${IS_HTTP_PORT}/oauth2/token"
echo "Default Login: demo.user / Demo12345"
