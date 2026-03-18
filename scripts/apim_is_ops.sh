#!/usr/bin/env bash
set -euo pipefail

APIM_BASE="${APIM_BASE:-https://localhost:9543}"
IS_BASE="${IS_BASE:-http://localhost:9764}"
ADMIN_USERNAME="${APIM_ADMIN_USER:-admin}"
ADMIN_PASSWORD="${APIM_ADMIN_PASS:-admin}"
INSECURE="false"
TIMEOUT="30"
COMMAND=""
COMMAND_ARGS=()

have_jq() {
  command -v jq >/dev/null 2>&1
}

json_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

basic_auth_header() {
  local username="$1"
  local password="$2"
  local raw encoded
  raw="${username}:${password}"

  if command -v base64 >/dev/null 2>&1; then
    encoded="$(printf '%s' "$raw" | base64 | tr -d '\r\n')"
  elif command -v openssl >/dev/null 2>&1; then
    encoded="$(printf '%s' "$raw" | openssl base64 -A 2>/dev/null || true)"
  else
    encoded="$raw"
  fi

  printf 'Basic %s' "$encoded"
}

print_json() {
  local payload="$1"
  if have_jq; then
    jq . <<<"$payload" 2>/dev/null || printf '%s\n' "$payload"
  else
    printf '%s\n' "$payload"
  fi
}

extract_value() {
  local payload="$1"
  shift

  if have_jq; then
    local expr=""
    local key
    for key in "$@"; do
      if [[ -n "$expr" ]]; then
        expr+=" // "
      fi
      expr+=".${key}"
    done
    jq -r "$expr // empty" <<<"$payload" 2>/dev/null || true
  else
    local key
    for key in "$@"; do
      local out
      out="$(sed -nE "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\"([^\"]+)\".*/\1/p" <<<"$payload" | head -n1)"
      if [[ -n "$out" ]]; then
        printf '%s\n' "$out"
        return 0
      fi
    done
    return 1
  fi
}

extract_key_manager_id_by_name() {
  local payload="$1"
  local name="$2"

  if have_jq; then
    jq -r --arg n "$name" '.list[]? | select(.name==$n or .displayName==$n) | .id // empty' <<<"$payload" | head -n1
  else
    return 1
  fi
}

curl_flags_common() {
  local arr=(--silent --show-error --connect-timeout "$TIMEOUT" --max-time "$TIMEOUT")
  if [[ "$INSECURE" == "true" ]]; then
    arr+=(-k)
  fi
  printf '%s\n' "${arr[@]}"
}

request_with_status() {
  local method="$1"
  local url="$2"
  local auth="$3"
  local content_type="$4"
  local body="$5"

  local outfile
  outfile="$(mktemp)"

  local args=()
  while IFS= read -r flag; do
    args+=("$flag")
  done < <(curl_flags_common)

  args+=(-X "$method" "$url" -u "$auth" -H "Accept: application/json" -o "$outfile" -w "%{http_code}")

  if [[ -n "$content_type" ]]; then
    args+=(-H "Content-Type: $content_type")
  fi

  if [[ -n "$body" ]]; then
    args+=(--data "$body")
  fi

  local status
  status="$(curl "${args[@]}" 2>&1)" || {
    rm -f "$outfile"
    echo "CURL_ERROR::$status"
    return 0
  }

  local payload
  payload="$(cat "$outfile")"
  rm -f "$outfile"

  printf '%s\n%s\n' "$status" "$payload"
}

request_file_upload_with_status() {
  local url="$1"
  local auth="$2"
  local openapi_file="$3"
  local additional_properties="$4"
  local overwrite="$5"

  local outfile
  outfile="$(mktemp)"

  local args=()
  while IFS= read -r flag; do
    args+=("$flag")
  done < <(curl_flags_common)

  args+=(
    -X POST "$url"
    -u "$auth"
    -H "Accept: application/json"
    -F "additionalProperties=${additional_properties}"
    -F "preserveProvider=false"
    -F "rotateRevision=true"
    -F "overwrite=${overwrite}"
    -F "file=@${openapi_file}"
    -o "$outfile"
    -w "%{http_code}"
  )

  local status
  status="$(curl "${args[@]}" 2>&1)" || {
    rm -f "$outfile"
    echo "CURL_ERROR::$status"
    return 0
  }

  local payload
  payload="$(cat "$outfile")"
  rm -f "$outfile"

  printf '%s\n%s\n' "$status" "$payload"
}

is_http_success() {
  local status="$1"
  [[ "$status" =~ ^2[0-9][0-9]$ ]]
}

usage() {
  cat <<'USAGE'
Usage:
  apim_is_ops.sh [global options] <command> [command options]

Global options:
  --apim-base <url>         APIM base URL (default: https://localhost:9543)
  --is-base <url>           IS base URL (default: http://localhost:9764)
  --admin-username <user>   APIM admin username (default: admin)
  --admin-password <pass>   APIM admin password (default: admin)
  --insecure                Disable TLS certificate verification
  --timeout <seconds>       Request timeout (default: 30)

Commands:
  preflight
  register-key-manager
  discover-key-manager
  build-is7-key-manager
  register-is7-key-manager
  register-is-client
  ensure-is-user
  import-api
  publish-api
  create-revision
  deploy-revision
  publish-and-deploy
  create-app
  subscribe
  generate-keys
  issue-token
  invoke

Run '<command> --help' for command arguments.
USAGE
}

usage_register_key_manager() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] register-key-manager --config <path>
USAGE
}

usage_preflight() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] preflight [options]

Options:
  --stack-dir <path>       Optional stack directory to validate for /tmp mount risk
  --ports <csv>            Comma-separated host ports to check (default: 9543,8343,8380,9644,9764)
  --skip-port-check        Skip host port availability checks
  --skip-daemon-check      Skip Docker daemon availability check
USAGE
}

usage_discover_key_manager() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] discover-key-manager [options]

Options:
  --type <type>       Key manager type (default: WSO2-IS-7)
  --name <name>       Optional key manager name hint
  --output <file>     Optional output file path
USAGE
}

usage_build_is7_key_manager() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] build-is7-key-manager --output <file> [options]

Options:
  --discover-file <file>      Optional discovery payload JSON from discover-key-manager
  --name <name>               Key manager name (default: WSO2-IS7)
  --display-name <name>       Display name (default: same as name)
  --description <text>        Description text
  --is-internal-base <url>    APIM-to-IS base URL (default: http://is:9763)
  --is-external-base <url>    Client-facing IS base URL (default: http://localhost:9764)
  --issuer <url>              Optional explicit issuer override
  --well-known-endpoint <url> Optional explicit OIDC well-known endpoint override
  --self-validate-jwt <bool>  JWT self validation flag (default: false)
  --username <user>           IS admin username (default: admin)
  --password <pass>           IS admin password (default: admin)
USAGE
}

usage_register_is7_key_manager() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] register-is7-key-manager [options]

Options:
  --discover-file <file>      Optional discovery payload JSON
  --name <name>               Key manager name (default: WSO2-IS7)
  --display-name <name>       Display name (default: same as name)
  --description <text>        Description text
  --is-internal-base <url>    APIM-to-IS base URL (default: http://is:9763)
  --is-external-base <url>    Client-facing IS base URL (default: http://localhost:9764)
  --issuer <url>              Optional explicit issuer override
  --well-known-endpoint <url> Optional explicit OIDC well-known endpoint override
  --self-validate-jwt <bool>  JWT self validation flag (default: false)
  --username <user>           IS admin username (default: admin)
  --password <pass>           IS admin password (default: admin)
  --save-config <file>        Optional path to write final payload JSON
USAGE
}

usage_import_api() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] import-api --openapi <file> --name <name> --context <ctx> --backend-url <url> [options]

Options:
  --version <v>                  API version (default: 1.0.0)
  --provider <p>                 API provider (default: admin)
  --overwrite                    Overwrite existing API import
  --publish                      Publish after import
  --deploy-revision              Create and deploy revision after publish
  --deployment-environment <n>   Gateway environment name (default: Default)
  --deployment-vhost <vhost>     Vhost for deployment (default: localhost)
  --revision-description <text>  Revision description (default: Initial deployment)
USAGE
}

usage_publish_api() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] publish-api --api-id <id>
USAGE
}

usage_create_revision() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] create-revision --api-id <id> [--description <text>]
USAGE
}

usage_deploy_revision() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] deploy-revision --api-id <id> --revision-id <id> [options]

Options:
  --environment <name>       Gateway environment name (default: Default)
  --vhost <host>             Gateway vhost (default: localhost)
  --display-on-devportal     Set displayOnDevportal=true (default)
  --hide-from-devportal      Set displayOnDevportal=false
USAGE
}

usage_publish_and_deploy() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] publish-and-deploy --api-id <id> [options]

Options:
  --description <text>       Revision description (default: Initial deployment)
  --environment <name>       Gateway environment name (default: Default)
  --vhost <host>             Gateway vhost (default: localhost)
USAGE
}

usage_create_app() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] create-app --name <name> [--description <text>] [--throttling-policy <policy>] [options]

Options:
  --unique-on-conflict    Retry with timestamp suffix when app name already exists
  --reuse-existing        Reuse existing app by name when conflict occurs
USAGE
}

usage_subscribe() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] subscribe --api-id <id> --app-id <id> [--throttling-policy <policy>]
USAGE
}

usage_generate_keys() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] generate-keys --app-id <id> [options]

Options:
  --key-type <type>         Key type (default: PRODUCTION)
  --key-manager <name>      Key manager name (example: WSO2-IS7)
  --validity <seconds>      Token validity (default: 3600)
  --grant-types <csv>       Comma-separated grants (default: client_credentials)
  --use-default-grants      Use default grants: client_credentials,password,refresh_token,authorization_code
  --callback-url <url>      Callback URL (required for auth code/implicit)
USAGE
}

usage_register_is_client() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] register-is-client --name <name> [options]

Options:
  --name <name>                 OAuth client name in IS (required)
  --grant-types <csv>           Grants for client (default: password,refresh_token)
  --redirect-uris <csv>         Redirect URIs (default: https://localhost/callback)
  --token-auth-method <method>  Token endpoint auth method (default: client_secret_basic)
  --client-id <id>              Optional explicit client ID (ext_param_client_id)
  --client-secret <secret>      Optional explicit client secret (ext_param_client_secret)
  --reuse-existing              Reuse existing app by client_name if already present (default)
  --no-reuse-existing           Fail if app already exists
USAGE
}

usage_ensure_is_user() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] ensure-is-user --username <u> --password <p> [options]

Options:
  --username <u>            IS username (required)
  --password <p>            IS password (required)
  --email <mail>            Optional email for new user
  --given-name <name>       Given name (default: username)
  --family-name <name>      Family name (default: User)
  --force-reset-password    Reset password if user already exists
USAGE
}

usage_issue_token() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] issue-token --client-id <id> --client-secret <secret> [--grant-type <type>] [--scope <scope>] [--username <u>] [--password <p>]
USAGE
}

usage_invoke() {
  cat <<'USAGE'
Usage: apim_is_ops.sh [global options] invoke --url <url> --access-token <token> [--method <HTTP>] [--body <payload>] [--content-type <type>]
USAGE
}

parse_global_opts() {
  local positional=()
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --apim-base)
        APIM_BASE="$2"; shift 2 ;;
      --is-base)
        IS_BASE="$2"; shift 2 ;;
      --admin-username)
        ADMIN_USERNAME="$2"; shift 2 ;;
      --admin-password)
        ADMIN_PASSWORD="$2"; shift 2 ;;
      --insecure)
        INSECURE="true"; shift ;;
      --timeout)
        TIMEOUT="$2"; shift 2 ;;
      -h|--help)
        if [[ "${#positional[@]}" -eq 0 ]]; then
          usage
          exit 0
        fi
        positional+=("$1")
        shift
        ;;
      *)
        positional+=("$1")
        shift
        ;;
    esac
  done

  if [[ "${#positional[@]}" -eq 0 ]]; then
    usage
    exit 1
  fi

  COMMAND="${positional[0]}"
  if [[ "${#positional[@]}" -gt 1 ]]; then
    COMMAND_ARGS=("${positional[@]:1}")
  else
    COMMAND_ARGS=()
  fi
}

extract_unrecognized_field() {
  local body="$1"
  local field=""
  field="$(sed -nE 's/.*Unrecognized (field|property)[[:space:]]+\"([^\"]+)\".*/\2/p' <<<"$body" | head -n1 || true)"
  printf '%s\n' "$field"
}

remove_field_from_payload() {
  local payload="$1"
  local field="$2"

  if [[ -z "$field" ]]; then
    printf '%s\n' "$payload"
    return 0
  fi

  if have_jq; then
    jq --arg f "$field" '
      del(.[$f])
      | if (.additionalProperties | type) == "object" then
          .additionalProperties |= del(.[$f])
        elif (.additionalProperties | type) == "array" then
          .additionalProperties |= map(select(.name? != $f))
        else
          .
        end
    ' <<<"$payload" 2>/dev/null || printf '%s\n' "$payload"
    return 0
  fi

  printf '%s\n' "$payload"
}

sanitize_key_manager_payload_from_error() {
  local payload="$1"
  local error_body="$2"

  local field
  field="$(extract_unrecognized_field "$error_body")"
  if [[ -z "$field" ]]; then
    printf '%s\n' "$payload"
    return 0
  fi

  local new_payload
  new_payload="$(remove_field_from_payload "$payload" "$field")"
  if [[ "$new_payload" != "$payload" ]]; then
    echo "[WARN] Removing unrecognized key manager field '$field' and retrying" >&2
  fi
  printf '%s\n' "$new_payload"
}

find_api_id_by_identity() {
  local name="$1"
  local version="$2"
  local context="$3"

  local endpoints=(
    "$APIM_BASE/api/am/publisher/v4/apis?limit=1000"
    "$APIM_BASE/api/am/publisher/v3/apis?limit=1000"
  )

  local endpoint
  for endpoint in "${endpoints[@]}"; do
    local out
    out="$(request_with_status GET "$endpoint" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "" "")"
    local status
    status="$(sed -n '1p' <<<"$out")"
    local body
    body="$(sed -n '2,$p' <<<"$out")"

    if ! is_http_success "$status"; then
      continue
    fi

    if have_jq; then
      local api_id
      api_id="$(jq -r --arg n "$name" --arg v "$version" --arg c "$context" '
        .list[]?
        | select(.name == $n and .version == $v and ((.context // .contextTemplate // "") == $c))
        | (.id // .uuid // empty)
      ' <<<"$body" | head -n1)"
      if [[ -n "$api_id" ]]; then
        printf '%s\n' "$api_id"
        return 0
      fi
    fi
  done

  return 1
}

find_application_id_by_name() {
  local name="$1"
  local endpoints=(
    "$APIM_BASE/api/am/devportal/v4/applications?limit=1000"
    "$APIM_BASE/api/am/devportal/v3/applications?limit=1000"
  )

  local endpoint
  for endpoint in "${endpoints[@]}"; do
    local out
    out="$(request_with_status GET "$endpoint" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "" "")"
    local status
    status="$(sed -n '1p' <<<"$out")"
    local body
    body="$(sed -n '2,$p' <<<"$out")"

    if ! is_http_success "$status"; then
      continue
    fi

    if have_jq; then
      local app_id
      app_id="$(jq -r --arg n "$name" '
        .list[]?
        | select(.name == $n)
        | (.applicationId // .id // empty)
      ' <<<"$body" | head -n1)"
      if [[ -n "$app_id" ]]; then
        printf '%s\n' "$app_id"
        return 0
      fi
    fi
  done

  return 1
}

trim_and_split_csv() {
  local csv="$1"
  awk -v RS=',' '{gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0); if (length($0) > 0) print $0}' <<<"$csv"
}

url_encode() {
  local value="$1"
  if have_jq; then
    jq -rn --arg v "$value" '$v|@uri'
    return 0
  fi

  local out=""
  local i ch hex
  for ((i=0; i<${#value}; i++)); do
    ch="${value:i:1}"
    case "$ch" in
      [a-zA-Z0-9.~_-]) out+="$ch" ;;
      ' ') out+="%20" ;;
      *)
        printf -v hex '%02X' "'$ch"
        out+="%${hex}"
        ;;
    esac
  done
  printf '%s\n' "$out"
}

is_retryable_status() {
  local status="$1"
  case "$status" in
    429|500|502|503|504) return 0 ;;
    *) return 1 ;;
  esac
}

retry_sleep_seconds() {
  local attempt="$1"
  case "$attempt" in
    1) echo "1" ;;
    2) echo "2" ;;
    *) echo "4" ;;
  esac
}

request_with_status_retry() {
  local method="$1"
  local url="$2"
  local auth="$3"
  local content_type="$4"
  local body="$5"
  local max_attempts="${6:-3}"

  local attempt=1
  local out=""
  while [[ "$attempt" -le "$max_attempts" ]]; do
    out="$(request_with_status "$method" "$url" "$auth" "$content_type" "$body")"
    local status
    status="$(sed -n '1p' <<<"$out")"
    if [[ "$status" =~ ^CURL_ERROR:: ]]; then
      if [[ "$attempt" -lt "$max_attempts" ]]; then
        local d
        d="$(retry_sleep_seconds "$attempt")"
        echo "[WARN] Request failed with curl error. Retrying in ${d}s: $url" >&2
        sleep "$d"
        attempt=$((attempt + 1))
        continue
      fi
      printf '%s\n' "$out"
      return 0
    fi

    if is_retryable_status "$status" && [[ "$attempt" -lt "$max_attempts" ]]; then
      local d
      d="$(retry_sleep_seconds "$attempt")"
      echo "[WARN] HTTP $status from $url. Retrying in ${d}s" >&2
      sleep "$d"
      attempt=$((attempt + 1))
      continue
    fi

    printf '%s\n' "$out"
    return 0
  done

  printf '%s\n' "$out"
  return 0
}

request_file_upload_with_status_retry() {
  local url="$1"
  local auth="$2"
  local openapi_file="$3"
  local additional_properties="$4"
  local overwrite="$5"
  local max_attempts="${6:-3}"

  local attempt=1
  local out=""
  while [[ "$attempt" -le "$max_attempts" ]]; do
    out="$(request_file_upload_with_status "$url" "$auth" "$openapi_file" "$additional_properties" "$overwrite")"
    local status
    status="$(sed -n '1p' <<<"$out")"
    if [[ "$status" =~ ^CURL_ERROR:: ]]; then
      if [[ "$attempt" -lt "$max_attempts" ]]; then
        local d
        d="$(retry_sleep_seconds "$attempt")"
        echo "[WARN] Upload failed with curl error. Retrying in ${d}s: $url" >&2
        sleep "$d"
        attempt=$((attempt + 1))
        continue
      fi
      printf '%s\n' "$out"
      return 0
    fi

    if is_retryable_status "$status" && [[ "$attempt" -lt "$max_attempts" ]]; then
      local d
      d="$(retry_sleep_seconds "$attempt")"
      echo "[WARN] HTTP $status from $url. Retrying upload in ${d}s" >&2
      sleep "$d"
      attempt=$((attempt + 1))
      continue
    fi

    printf '%s\n' "$out"
    return 0
  done

  printf '%s\n' "$out"
  return 0
}

wait_for_http_ready() {
  local name="$1"
  local url="$2"
  local timeout_seconds="${3:-180}"
  local interval_seconds="${4:-5}"

  local start
  start="$(date +%s)"
  while true; do
    local flags=()
    while IFS= read -r flag; do
      flags+=("$flag")
    done < <(curl_flags_common)

    local status
    status="$(curl "${flags[@]}" -o /dev/null -w "%{http_code}" "$url" 2>/dev/null || true)"
    if [[ "$status" =~ ^[0-9]{3}$ && "$status" != "000" ]]; then
      echo "[OK] $name ready at $url (HTTP $status)"
      return 0
    fi

    local now
    now="$(date +%s)"
    local elapsed=$((now - start))
    if [[ "$elapsed" -ge "$timeout_seconds" ]]; then
      echo "[WARN] Timed out waiting for $name readiness: $url"
      return 1
    fi
    echo "[WAIT] $name not ready yet ($url). Retrying in ${interval_seconds}s"
    sleep "$interval_seconds"
  done
}

port_in_use() {
  local port="$1"
  if command -v lsof >/dev/null 2>&1; then
    if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
      return 0
    fi
    return 1
  fi

  if command -v netstat >/dev/null 2>&1; then
    if netstat -an 2>/dev/null | grep -E "[\\.:]${port}[[:space:]].*LISTEN" >/dev/null 2>&1; then
      return 0
    fi
    return 1
  fi

  return 1
}

preflight() {
  local stack_dir=""
  local ports_csv="9543,8343,8380,9644,9764"
  local skip_port_check="false"
  local skip_daemon_check="false"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --stack-dir)
        stack_dir="$2"; shift 2 ;;
      --ports)
        ports_csv="$2"; shift 2 ;;
      --skip-port-check)
        skip_port_check="true"; shift ;;
      --skip-daemon-check)
        skip_daemon_check="true"; shift ;;
      -h|--help)
        usage_preflight; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_preflight
        exit 1 ;;
    esac
  done

  local hard_fail="false"
  local soft_fail="false"

  if command -v curl >/dev/null 2>&1; then
    echo "[OK] curl is available"
  else
    echo "[ERROR] curl is required but not installed"
    hard_fail="true"
  fi

  if command -v docker >/dev/null 2>&1; then
    echo "[OK] docker is available"
  else
    echo "[ERROR] docker is required but not installed"
    hard_fail="true"
  fi

  if docker compose version >/dev/null 2>&1; then
    echo "[OK] docker compose is available"
  else
    echo "[ERROR] docker compose is not available"
    hard_fail="true"
  fi

  if have_jq; then
    echo "[OK] jq is available"
  else
    echo "[WARN] jq is not installed. Script will run with limited JSON parsing."
    soft_fail="true"
  fi

  if [[ "$skip_daemon_check" == "false" ]]; then
    if docker info >/dev/null 2>&1; then
      echo "[OK] Docker daemon is reachable"
    else
      echo "[ERROR] Docker daemon is not reachable (is Docker Desktop/Engine running?)"
      hard_fail="true"
    fi
  fi

  if [[ -n "$stack_dir" ]]; then
    if [[ "$stack_dir" == /tmp/* || "$stack_dir" == "/tmp" ]]; then
      echo "[WARN] stack-dir uses /tmp. Docker bind mounts from /tmp are unstable on some hosts."
      soft_fail="true"
    else
      echo "[OK] stack-dir is outside /tmp: $stack_dir"
    fi

    if [[ ! -d "$stack_dir" ]]; then
      if mkdir -p "$stack_dir" >/dev/null 2>&1; then
        echo "[OK] stack-dir is writable (created): $stack_dir"
      else
        echo "[ERROR] stack-dir is not writable: $stack_dir"
        hard_fail="true"
      fi
    elif [[ ! -w "$stack_dir" ]]; then
      echo "[ERROR] stack-dir is not writable: $stack_dir"
      hard_fail="true"
    else
      echo "[OK] stack-dir is writable: $stack_dir"
    fi
  fi

  if [[ "$skip_port_check" == "false" ]]; then
    local p
    while IFS= read -r p; do
      [[ -z "$p" ]] && continue
      if port_in_use "$p"; then
        echo "[WARN] Host port in use: $p"
        soft_fail="true"
      else
        echo "[OK] Host port available: $p"
      fi
    done < <(trim_and_split_csv "$ports_csv")
  fi

  if [[ "$hard_fail" == "true" ]]; then
    echo "[ERROR] Preflight checks failed"
    return 1
  fi
  if [[ "$soft_fail" == "true" ]]; then
    echo "[WARN] Preflight completed with warnings"
    return 0
  fi

  echo "[OK] Preflight checks passed"
  return 0
}

register_key_manager_payload() {
  local payload="$1"
  local fallback_name="$2"

  local km_name
  km_name="$(extract_value "$payload" name displayName || true)"
  if [[ -z "$km_name" ]]; then
    km_name="$fallback_name"
  fi

  local roots=("$APIM_BASE/api/am/admin/v4" "$APIM_BASE/api/am/admin/v3")
  local root
  for root in "${roots[@]}"; do
    local list_out
    list_out="$(request_with_status GET "$root/key-managers" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "" "")"
    local status
    status="$(sed -n '1p' <<<"$list_out")"
    local body
    body="$(sed -n '2,$p' <<<"$list_out")"

    if [[ "$status" =~ ^CURL_ERROR:: ]]; then
      echo "[WARN] ${status#CURL_ERROR::}"
      continue
    fi

    if ! is_http_success "$status"; then
      continue
    fi

    local existing_id=""
    existing_id="$(extract_key_manager_id_by_name "$body" "$km_name" || true)"

    if [[ -n "$existing_id" ]]; then
      local current_payload="$payload"
      local attempt
      for attempt in 1 2; do
        local update_out
        update_out="$(request_with_status_retry PUT "$root/key-managers/$existing_id" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/json" "$current_payload" 3)"
        local u_status
        u_status="$(sed -n '1p' <<<"$update_out")"
        local u_body
        u_body="$(sed -n '2,$p' <<<"$update_out")"
        if is_http_success "$u_status"; then
          echo "[OK] Updated key manager '$km_name' via $root/key-managers/$existing_id"
          [[ -n "$u_body" ]] && print_json "$u_body"
          return 0
        fi
        if [[ "$attempt" -eq 1 ]]; then
          local sanitized
          sanitized="$(sanitize_key_manager_payload_from_error "$current_payload" "$u_body")"
          if [[ "$sanitized" != "$current_payload" ]]; then
            current_payload="$sanitized"
            continue
          fi
        fi
        echo "[WARN] PUT failed on $root (HTTP $u_status): $u_body"
      done
      continue
    fi

    local current_payload="$payload"
    local attempt
    for attempt in 1 2; do
      local create_out
      create_out="$(request_with_status_retry POST "$root/key-managers" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/json" "$current_payload" 3)"
      local c_status
      c_status="$(sed -n '1p' <<<"$create_out")"
      local c_body
      c_body="$(sed -n '2,$p' <<<"$create_out")"
      if is_http_success "$c_status"; then
        echo "[OK] Created key manager '$km_name' via $root/key-managers"
        [[ -n "$c_body" ]] && print_json "$c_body"
        return 0
      fi
      if [[ "$attempt" -eq 1 ]]; then
        local sanitized
        sanitized="$(sanitize_key_manager_payload_from_error "$current_payload" "$c_body")"
        if [[ "$sanitized" != "$current_payload" ]]; then
          current_payload="$sanitized"
          continue
        fi
      fi
      echo "[WARN] POST failed on $root (HTTP $c_status): $c_body"
    done
  done

  echo "[ERROR] Unable to register key manager on v4/v3 admin APIs" >&2
  return 1
}

register_key_manager() {
  local config=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --config)
        config="$2"; shift 2 ;;
      -h|--help)
        usage_register_key_manager; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_register_key_manager
        exit 1 ;;
    esac
  done

  if [[ -z "$config" || ! -f "$config" ]]; then
    echo "[ERROR] --config must point to an existing key-manager JSON file" >&2
    exit 1
  fi

  local payload
  payload="$(cat "$config")"
  register_key_manager_payload "$payload" "WSO2-IS"
}

discover_key_manager_data() {
  local km_type="$1"
  local name_hint="$2"
  local roots=("$APIM_BASE/api/am/admin/v4" "$APIM_BASE/api/am/admin/v3")

  local root
  for root in "${roots[@]}"; do
    local urls=(
      "$root/key-managers/discover?type=$km_type"
      "$root/key-managers/discover?keyManagerType=$km_type"
    )

    local url
    for url in "${urls[@]}"; do
      local out
      out="$(request_with_status GET "$url" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "" "")"
      local status
      status="$(sed -n '1p' <<<"$out")"
      local body
      body="$(sed -n '2,$p' <<<"$out")"
      if is_http_success "$status"; then
        printf '%s\n' "$body"
        return 0
      fi
    done

    local post_payload
    if have_jq; then
      post_payload="$(jq -cn --arg t "$km_type" --arg n "$name_hint" '{type:$t,name:$n}')"
    else
      post_payload="{\"type\":\"$(json_escape "$km_type")\",\"name\":\"$(json_escape "$name_hint")\"}"
    fi

    local post_out
    post_out="$(request_with_status POST "$root/key-managers/discover" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/json" "$post_payload")"
    local p_status
    p_status="$(sed -n '1p' <<<"$post_out")"
    local p_body
    p_body="$(sed -n '2,$p' <<<"$post_out")"
    if is_http_success "$p_status"; then
      printf '%s\n' "$p_body"
      return 0
    fi
  done

  return 1
}

discover_key_manager() {
  local km_type="WSO2-IS-7"
  local name_hint="WSO2-IS7"
  local output=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --type)
        km_type="$2"; shift 2 ;;
      --name)
        name_hint="$2"; shift 2 ;;
      --output)
        output="$2"; shift 2 ;;
      -h|--help)
        usage_discover_key_manager; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_discover_key_manager
        exit 1 ;;
    esac
  done

  local body=""
  if ! body="$(discover_key_manager_data "$km_type" "$name_hint")"; then
    echo "[ERROR] Could not discover key manager schema for type '$km_type' from APIM admin APIs" >&2
    return 1
  fi

  if [[ -n "$output" ]]; then
    printf '%s\n' "$body" > "$output"
    echo "[OK] Wrote discovery payload to $output"
  fi

  print_json "$body"
  return 0
}

build_is7_payload_json() {
  local discover_file="$1"
  local name="$2"
  local display_name="$3"
  local description="$4"
  local internal_base="$5"
  local external_base="$6"
  local issuer_override="$7"
  local well_known_override="$8"
  local self_validate_jwt="$9"
  local username="${10}"
  local password="${11}"
  local auth_header
  auth_header="$(basic_auth_header "$username" "$password")"

  local issuer="$issuer_override"
  local well_known="$well_known_override"
  if [[ -z "$issuer" ]]; then
    issuer="${internal_base}/oauth2/token"
  fi
  if [[ -z "$well_known" ]]; then
    well_known="${internal_base}/oauth2/.well-known/openid-configuration"
  fi

  if have_jq; then
    local base_json="{}"
    if [[ -n "$discover_file" && -f "$discover_file" ]]; then
      base_json="$(cat "$discover_file")"
    fi

    jq -cn \
      --argjson base "$base_json" \
      --arg n "$name" \
      --arg dname "$display_name" \
      --arg desc "$description" \
      --arg ib "$internal_base" \
      --arg eb "$external_base" \
      --arg iss "$issuer" \
      --arg wk "$well_known" \
      --argjson sv "$self_validate_jwt" \
      --arg u "$username" \
      --arg p "$password" \
      --arg auth "$auth_header" '
      def set_prop($k; $v):
        if type == "array" then
          (map(if .name? == $k then .value = $v else . end) as $arr |
          if ($arr | map(.name?) | index($k)) == null then
            $arr + [{"name": $k, "value": $v}]
          else
            $arr
          end)
        elif type == "object" then
          . + {($k): $v}
        else
          {($k): $v}
        end;

      ($base // {}) as $b |
      (($b.additionalProperties // {})
        | if type == "array" then
            map(select(.name? != "keyManagerServiceUrl" and .name? != "enableSSL" and .name? != "displayUserInfoEndpoint"))
          elif type == "object" then
            del(.keyManagerServiceUrl, .enableSSL, .displayUserInfoEndpoint)
          else
            {}
          end
      ) as $ap |
      ($ap
        | set_prop("api_resource_management_endpoint"; ($ib + "/api/server/v1/api-resources"))
        | set_prop("is7_roles_endpoint"; ($ib + "/scim2/v2/Roles"))
        | set_prop("Authentication"; $auth)
        | set_prop("Username"; $u)
        | set_prop("Password"; $p)
        | set_prop("self_validate_jwt"; $sv)
      ) as $new_ap |
      ($b + {
        name: $n,
        displayName: $dname,
        type: "WSO2-IS-7",
        description: $desc,
        enabled: true,
        issuer: $iss,
        tokenEndpoint: ($ib + "/oauth2/token"),
        displayTokenEndpoint: ($eb + "/oauth2/token"),
        revokeEndpoint: ($ib + "/oauth2/revoke"),
        displayRevokeEndpoint: ($eb + "/oauth2/revoke"),
        introspectionEndpoint: ($ib + "/oauth2/introspect"),
        clientRegistrationEndpoint: ($ib + "/api/identity/oauth2/dcr/v1.1/register"),
        userInfoEndpoint: ($ib + "/scim2/Me"),
        wellKnownEndpoint: $wk,
        enableOAuthAppCreation: true,
        enableMapOAuthConsumerApps: true,
        enableTokenGeneration: true,
        enableSelfValidationJWT: $sv,
        availableGrantTypes: ["client_credentials", "password", "refresh_token", "authorization_code"]
      })
      | del(.keyManagerServiceUrl, .enableSSL, .displayUserInfoEndpoint)
      | .additionalProperties = $new_ap
      '
  else
    cat <<JSON
{
  "name": "$name",
  "displayName": "$display_name",
  "type": "WSO2-IS-7",
  "description": "$(json_escape "$description")",
  "enabled": true,
  "issuer": "$issuer",
  "tokenEndpoint": "$internal_base/oauth2/token",
  "displayTokenEndpoint": "$external_base/oauth2/token",
  "revokeEndpoint": "$internal_base/oauth2/revoke",
  "displayRevokeEndpoint": "$external_base/oauth2/revoke",
  "introspectionEndpoint": "$internal_base/oauth2/introspect",
  "clientRegistrationEndpoint": "$internal_base/api/identity/oauth2/dcr/v1.1/register",
  "userInfoEndpoint": "$internal_base/scim2/Me",
  "wellKnownEndpoint": "$well_known",
  "enableOAuthAppCreation": true,
  "enableMapOAuthConsumerApps": true,
  "enableTokenGeneration": true,
  "enableSelfValidationJWT": $self_validate_jwt,
  "additionalProperties": {
    "api_resource_management_endpoint": "$internal_base/api/server/v1/api-resources",
    "is7_roles_endpoint": "$internal_base/scim2/v2/Roles",
    "Authentication": "$(json_escape "$auth_header")",
    "Username": "$username",
    "Password": "$password",
    "self_validate_jwt": $self_validate_jwt
  },
  "availableGrantTypes": [
    "client_credentials",
    "password",
    "refresh_token",
    "authorization_code"
  ]
}
JSON
  fi
}

build_is7_key_manager() {
  local discover_file=""
  local output=""
  local name="WSO2-IS7"
  local display_name=""
  local description="WSO2 IS 7.x external key manager"
  local internal_base="http://is:9763"
  local external_base="http://localhost:9764"
  local issuer=""
  local well_known_endpoint=""
  local self_validate_jwt="false"
  local username="admin"
  local password="admin"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --discover-file)
        discover_file="$2"; shift 2 ;;
      --output)
        output="$2"; shift 2 ;;
      --name)
        name="$2"; shift 2 ;;
      --display-name)
        display_name="$2"; shift 2 ;;
      --description)
        description="$2"; shift 2 ;;
      --is-internal-base)
        internal_base="$2"; shift 2 ;;
      --is-external-base)
        external_base="$2"; shift 2 ;;
      --issuer)
        issuer="$2"; shift 2 ;;
      --well-known-endpoint)
        well_known_endpoint="$2"; shift 2 ;;
      --self-validate-jwt)
        self_validate_jwt="$2"; shift 2 ;;
      --username)
        username="$2"; shift 2 ;;
      --password)
        password="$2"; shift 2 ;;
      -h|--help)
        usage_build_is7_key_manager; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_build_is7_key_manager
        exit 1 ;;
    esac
  done

  if [[ -z "$output" ]]; then
    echo "[ERROR] --output is required" >&2
    usage_build_is7_key_manager
    exit 1
  fi

  if [[ -z "$display_name" ]]; then
    display_name="$name"
  fi
  if [[ "$self_validate_jwt" != "true" && "$self_validate_jwt" != "false" ]]; then
    echo "[ERROR] --self-validate-jwt must be true or false" >&2
    exit 1
  fi

  local payload
  payload="$(build_is7_payload_json "$discover_file" "$name" "$display_name" "$description" "$internal_base" "$external_base" "$issuer" "$well_known_endpoint" "$self_validate_jwt" "$username" "$password")"
  printf '%s\n' "$payload" > "$output"
  echo "[OK] Wrote IS7 key manager payload to $output"
  print_json "$payload"
}

register_is7_key_manager() {
  local discover_file=""
  local save_config=""
  local name="WSO2-IS7"
  local display_name=""
  local description="WSO2 IS 7.x external key manager"
  local internal_base="http://is:9763"
  local external_base="http://localhost:9764"
  local issuer=""
  local well_known_endpoint=""
  local self_validate_jwt="false"
  local username="admin"
  local password="admin"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --discover-file)
        discover_file="$2"; shift 2 ;;
      --save-config)
        save_config="$2"; shift 2 ;;
      --name)
        name="$2"; shift 2 ;;
      --display-name)
        display_name="$2"; shift 2 ;;
      --description)
        description="$2"; shift 2 ;;
      --is-internal-base)
        internal_base="$2"; shift 2 ;;
      --is-external-base)
        external_base="$2"; shift 2 ;;
      --issuer)
        issuer="$2"; shift 2 ;;
      --well-known-endpoint)
        well_known_endpoint="$2"; shift 2 ;;
      --self-validate-jwt)
        self_validate_jwt="$2"; shift 2 ;;
      --username)
        username="$2"; shift 2 ;;
      --password)
        password="$2"; shift 2 ;;
      -h|--help)
        usage_register_is7_key_manager; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_register_is7_key_manager
        exit 1 ;;
    esac
  done

  if [[ -z "$display_name" ]]; then
    display_name="$name"
  fi
  if [[ "$self_validate_jwt" != "true" && "$self_validate_jwt" != "false" ]]; then
    echo "[ERROR] --self-validate-jwt must be true or false" >&2
    exit 1
  fi

  wait_for_http_ready "APIM admin" "$APIM_BASE/api/am/admin/v4/settings" 180 5 || true

  local effective_discover=""
  local cleanup_discover=""
  if [[ -n "$discover_file" ]]; then
    effective_discover="$discover_file"
  else
    cleanup_discover="$(mktemp)"
    if discover_key_manager_data "WSO2-IS-7" "$name" > "$cleanup_discover"; then
      echo "[OK] Retrieved key manager discovery payload from APIM"
    else
      echo "[WARN] Discovery endpoint was not available; continuing with generated payload"
      echo '{}' > "$cleanup_discover"
    fi
    effective_discover="$cleanup_discover"
  fi

  local payload
  payload="$(build_is7_payload_json "$effective_discover" "$name" "$display_name" "$description" "$internal_base" "$external_base" "$issuer" "$well_known_endpoint" "$self_validate_jwt" "$username" "$password")"

  if [[ -n "$save_config" ]]; then
    printf '%s\n' "$payload" > "$save_config"
    echo "[OK] Wrote final registration payload to $save_config"
  fi

  register_key_manager_payload "$payload" "$name"

  if [[ -n "$cleanup_discover" ]]; then
    rm -f "$cleanup_discover"
  fi
}

register_is_client() {
  local name=""
  local grant_types_csv="password,refresh_token"
  local redirect_uris_csv="https://localhost/callback"
  local token_auth_method="client_secret_basic"
  local explicit_client_id=""
  local explicit_client_secret=""
  local reuse_existing="true"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --name)
        name="$2"; shift 2 ;;
      --grant-types)
        grant_types_csv="$2"; shift 2 ;;
      --redirect-uris)
        redirect_uris_csv="$2"; shift 2 ;;
      --token-auth-method)
        token_auth_method="$2"; shift 2 ;;
      --client-id)
        explicit_client_id="$2"; shift 2 ;;
      --client-secret)
        explicit_client_secret="$2"; shift 2 ;;
      --reuse-existing)
        reuse_existing="true"; shift ;;
      --no-reuse-existing)
        reuse_existing="false"; shift ;;
      -h|--help)
        usage_register_is_client; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_register_is_client
        exit 1 ;;
    esac
  done

  if [[ -z "$name" ]]; then
    usage_register_is_client
    exit 1
  fi

  local payload
  if have_jq; then
    payload="$(jq -cn \
      --arg n "$name" \
      --arg grants "$grant_types_csv" \
      --arg redirects "$redirect_uris_csv" \
      --arg tam "$token_auth_method" \
      --arg cid "$explicit_client_id" \
      --arg csec "$explicit_client_secret" '
      ($grants | split(",") | map(gsub("^\\s+|\\s+$";"")) | map(select(length>0))) as $g0 |
      ($redirects | split(",") | map(gsub("^\\s+|\\s+$";"")) | map(select(length>0))) as $r0 |
      (if ($g0|length)>0 then $g0 else ["password","refresh_token"] end) as $g |
      (if ($r0|length)>0 then $r0 else ["https://localhost/callback"] end) as $r |
      ({
        client_name:$n,
        grant_types:$g,
        redirect_uris:$r,
        token_endpoint_auth_method:$tam
      }
      + (if $cid != "" then {ext_param_client_id:$cid} else {} end)
      + (if $csec != "" then {ext_param_client_secret:$csec} else {} end))
    ')"
  else
    local grants_json='["password","refresh_token"]'
    local redirect_json='["https://localhost/callback"]'
    local grants_arr=()
    local redirects_arr=()
    local item
    while IFS= read -r item; do
      [[ -n "$item" ]] && grants_arr+=("$item")
    done < <(trim_and_split_csv "$grant_types_csv")
    if [[ "${#grants_arr[@]}" -gt 0 ]]; then
      grants_json="["
      local i
      for i in "${!grants_arr[@]}"; do
        [[ "$i" -gt 0 ]] && grants_json+=","
        grants_json+="\"$(json_escape "${grants_arr[$i]}")\""
      done
      grants_json+="]"
    fi
    while IFS= read -r item; do
      [[ -n "$item" ]] && redirects_arr+=("$item")
    done < <(trim_and_split_csv "$redirect_uris_csv")
    if [[ "${#redirects_arr[@]}" -gt 0 ]]; then
      redirect_json="["
      local i
      for i in "${!redirects_arr[@]}"; do
        [[ "$i" -gt 0 ]] && redirect_json+=","
        redirect_json+="\"$(json_escape "${redirects_arr[$i]}")\""
      done
      redirect_json+="]"
    fi
    payload="{\"client_name\":\"$(json_escape "$name")\",\"grant_types\":$grants_json,\"redirect_uris\":$redirect_json,\"token_endpoint_auth_method\":\"$(json_escape "$token_auth_method")\""
    if [[ -n "$explicit_client_id" ]]; then
      payload+=",\"ext_param_client_id\":\"$(json_escape "$explicit_client_id")\""
    fi
    if [[ -n "$explicit_client_secret" ]]; then
      payload+=",\"ext_param_client_secret\":\"$(json_escape "$explicit_client_secret")\""
    fi
    payload+="}"
  fi

  local endpoint="$IS_BASE/api/identity/oauth2/dcr/v1.1/register"
  local out
  out="$(request_with_status_retry POST "$endpoint" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/json" "$payload" 3)"
  local status body
  status="$(sed -n '1p' <<<"$out")"
  body="$(sed -n '2,$p' <<<"$out")"

  if is_http_success "$status"; then
    echo "[OK] Registered IS OAuth client via $endpoint"
    [[ -n "$body" ]] && print_json "$body"
    local client_id client_secret
    client_id="$(extract_value "$body" client_id clientId consumerKey || true)"
    client_secret="$(extract_value "$body" client_secret clientSecret consumerSecret || true)"
    [[ -n "$client_id" ]] && echo "IS_CLIENT_ID=$client_id"
    [[ -n "$client_secret" ]] && echo "IS_CLIENT_SECRET=$client_secret"
    return 0
  fi

  if [[ "$status" == "409" && "$reuse_existing" == "true" ]]; then
    local query
    query="$(url_encode "$name")"
    local get_out
    get_out="$(request_with_status_retry GET "$endpoint?client_name=$query" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "" "" 3)"
    local g_status g_body
    g_status="$(sed -n '1p' <<<"$get_out")"
    g_body="$(sed -n '2,$p' <<<"$get_out")"
    if is_http_success "$g_status"; then
      echo "[OK] Reused existing IS OAuth client '$name'"
      [[ -n "$g_body" ]] && print_json "$g_body"
      local client_id client_secret
      client_id="$(extract_value "$g_body" client_id clientId consumerKey || true)"
      client_secret="$(extract_value "$g_body" client_secret clientSecret consumerSecret || true)"
      [[ -n "$client_id" ]] && echo "IS_CLIENT_ID=$client_id"
      [[ -n "$client_secret" ]] && echo "IS_CLIENT_SECRET=$client_secret"
      return 0
    fi
    echo "[WARN] DCR returned 409 and lookup by client_name failed (HTTP $g_status): $g_body"
  fi

  echo "[ERROR] Failed to register IS OAuth client (HTTP $status): $body" >&2
  return 1
}

ensure_is_user() {
  local username=""
  local password=""
  local email=""
  local given_name=""
  local family_name="User"
  local force_reset_password="false"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --username)
        username="$2"; shift 2 ;;
      --password)
        password="$2"; shift 2 ;;
      --email)
        email="$2"; shift 2 ;;
      --given-name)
        given_name="$2"; shift 2 ;;
      --family-name)
        family_name="$2"; shift 2 ;;
      --force-reset-password)
        force_reset_password="true"; shift ;;
      -h|--help)
        usage_ensure_is_user; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_ensure_is_user
        exit 1 ;;
    esac
  done

  if [[ -z "$username" || -z "$password" ]]; then
    usage_ensure_is_user
    exit 1
  fi
  if [[ -z "$given_name" ]]; then
    given_name="$username"
  fi

  local filter
  filter="$(url_encode "userName eq \"$username\"")"
  local list_url="$IS_BASE/scim2/Users?filter=$filter"
  local list_out
  list_out="$(request_with_status_retry GET "$list_url" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "" "" 3)"
  local list_status list_body
  list_status="$(sed -n '1p' <<<"$list_out")"
  list_body="$(sed -n '2,$p' <<<"$list_out")"

  local user_id=""
  if is_http_success "$list_status" && have_jq; then
    user_id="$(jq -r '.Resources[0].id // empty' <<<"$list_body" 2>/dev/null || true)"
  fi

  if [[ -n "$user_id" ]]; then
    echo "[OK] IS user already exists: $username"
    echo "IS_USER_ID=$user_id"
    echo "IS_USER_EXISTS=true"
    if [[ "$force_reset_password" == "true" ]]; then
      local patch_payload
      if have_jq; then
        patch_payload="$(jq -cn --arg p "$password" '{
          schemas:["urn:ietf:params:scim:api:messages:2.0:PatchOp"],
          Operations:[{op:"replace", value:{password:$p}}]
        }')"
      else
        patch_payload="{\"schemas\":[\"urn:ietf:params:scim:api:messages:2.0:PatchOp\"],\"Operations\":[{\"op\":\"replace\",\"value\":{\"password\":\"$(json_escape "$password")\"}}]}"
      fi
      local patch_out
      patch_out="$(request_with_status_retry PATCH "$IS_BASE/scim2/Users/$user_id" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/scim+json" "$patch_payload" 3)"
      local p_status p_body
      p_status="$(sed -n '1p' <<<"$patch_out")"
      p_body="$(sed -n '2,$p' <<<"$patch_out")"
      if is_http_success "$p_status"; then
        echo "[OK] Reset password for IS user '$username'"
        [[ -n "$p_body" ]] && print_json "$p_body"
      else
        echo "[ERROR] Failed to reset password for IS user '$username' (HTTP $p_status): $p_body" >&2
        return 1
      fi
    fi
    return 0
  fi

  local payload
  if have_jq; then
    if [[ -n "$email" ]]; then
      payload="$(jq -cn --arg u "$username" --arg p "$password" --arg g "$given_name" --arg f "$family_name" --arg e "$email" '{
        schemas:["urn:ietf:params:scim:schemas:core:2.0:User"],
        userName:$u,
        password:$p,
        name:{givenName:$g, familyName:$f},
        emails:[{value:$e, primary:true, type:"work"}]
      }')"
    else
      payload="$(jq -cn --arg u "$username" --arg p "$password" --arg g "$given_name" --arg f "$family_name" '{
        schemas:["urn:ietf:params:scim:schemas:core:2.0:User"],
        userName:$u,
        password:$p,
        name:{givenName:$g, familyName:$f}
      }')"
    fi
  else
    payload="{\"schemas\":[\"urn:ietf:params:scim:schemas:core:2.0:User\"],\"userName\":\"$(json_escape "$username")\",\"password\":\"$(json_escape "$password")\",\"name\":{\"givenName\":\"$(json_escape "$given_name")\",\"familyName\":\"$(json_escape "$family_name")\"}"
    if [[ -n "$email" ]]; then
      payload+=",\"emails\":[{\"value\":\"$(json_escape "$email")\",\"primary\":true,\"type\":\"work\"}]"
    fi
    payload+="}"
  fi

  local create_out
  create_out="$(request_with_status_retry POST "$IS_BASE/scim2/Users" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/scim+json" "$payload" 3)"
  local c_status c_body
  c_status="$(sed -n '1p' <<<"$create_out")"
  c_body="$(sed -n '2,$p' <<<"$create_out")"
  if is_http_success "$c_status"; then
    echo "[OK] Created IS user '$username'"
    [[ -n "$c_body" ]] && print_json "$c_body"
    local new_user_id
    new_user_id="$(extract_value "$c_body" id userId || true)"
    [[ -n "$new_user_id" ]] && echo "IS_USER_ID=$new_user_id"
    echo "IS_USER_EXISTS=false"
    return 0
  fi

  if [[ "$c_status" == "409" ]]; then
    echo "[WARN] IS user '$username' already exists (HTTP 409). Continuing."
    echo "IS_USER_EXISTS=true"
    return 0
  fi

  if [[ "$c_status" == "400" ]] && grep -qiE "password|policy|uppercase|lowercase|digit|special|SCIM" <<<"$c_body"; then
    echo "[HINT] IS password policy rejected the provided password. Use a compliant password (for example: Demo12345)." >&2
  fi

  echo "[ERROR] Failed to ensure IS user '$username' (HTTP $c_status): $c_body" >&2
  return 1
}

publish_api_internal() {
  local api_id="$1"

  local endpoints=(
    "$APIM_BASE/api/am/publisher/v4/apis/$api_id/change-lifecycle?action=Publish"
    "$APIM_BASE/api/am/publisher/v4/apis/change-lifecycle?action=Publish&apiId=$api_id"
    "$APIM_BASE/api/am/publisher/v4/apis/$api_id/lifecycle?action=Publish"
    "$APIM_BASE/api/am/publisher/v3/apis/$api_id/change-lifecycle?action=Publish"
    "$APIM_BASE/api/am/publisher/v3/apis/change-lifecycle?action=Publish&apiId=$api_id"
    "$APIM_BASE/api/am/publisher/v3/apis/$api_id/lifecycle?action=Publish"
  )

  local endpoint
  for endpoint in "${endpoints[@]}"; do
    local out
    out="$(request_with_status_retry POST "$endpoint" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/json" "{}" 3)"
    local status
    status="$(sed -n '1p' <<<"$out")"
    local body
    body="$(sed -n '2,$p' <<<"$out")"
    if is_http_success "$status"; then
      echo "[OK] Published API via $endpoint"
      [[ -n "$body" ]] && print_json "$body"
      return 0
    fi
  done

  echo "[ERROR] Failed to publish API '$api_id'" >&2
  return 1
}

create_revision_internal() {
  local api_id="$1"
  local description="$2"

  local payload
  if have_jq; then
    payload="$(jq -cn --arg d "$description" '{description:$d}')"
  else
    payload="{\"description\":\"$(json_escape "$description")\"}"
  fi

  local endpoints=(
    "$APIM_BASE/api/am/publisher/v4/apis/$api_id/revisions"
    "$APIM_BASE/api/am/publisher/v3/apis/$api_id/revisions"
  )

  local endpoint
  for endpoint in "${endpoints[@]}"; do
    local out
    out="$(request_with_status_retry POST "$endpoint" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/json" "$payload" 3)"
    local status
    status="$(sed -n '1p' <<<"$out")"
    local body
    body="$(sed -n '2,$p' <<<"$out")"

    if is_http_success "$status"; then
      local revision_id
      revision_id="$(extract_value "$body" id revisionId || true)"
      if [[ -z "$revision_id" ]]; then
        echo "[ERROR] Revision create succeeded but revision ID was not found in response" >&2
        return 1
      fi
      echo "[OK] Created revision via $endpoint"
      echo "REVISION_ID=$revision_id"
      [[ -n "$body" ]] && print_json "$body"
      printf '%s\n' "$revision_id"
      return 0
    fi
  done

  echo "[ERROR] Failed to create API revision for '$api_id'" >&2
  return 1
}

deploy_revision_internal() {
  local api_id="$1"
  local revision_id="$2"
  local env_name="$3"
  local vhost="$4"
  local display_on_devportal="$5"

  local payload
  if have_jq; then
    payload="$(jq -cn --arg e "$env_name" --arg v "$vhost" --argjson d "$display_on_devportal" '[{name:$e,vhost:$v,displayOnDevportal:$d}]')"
  else
    payload="[{\"name\":\"$(json_escape "$env_name")\",\"vhost\":\"$(json_escape "$vhost")\",\"displayOnDevportal\":$display_on_devportal}]"
  fi

  local endpoints=(
    "$APIM_BASE/api/am/publisher/v4/apis/$api_id/deploy-revision?revisionId=$revision_id"
    "$APIM_BASE/api/am/publisher/v3/apis/$api_id/deploy-revision?revisionId=$revision_id"
  )

  local endpoint
  for endpoint in "${endpoints[@]}"; do
    local out
    out="$(request_with_status_retry POST "$endpoint" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/json" "$payload" 3)"
    local status
    status="$(sed -n '1p' <<<"$out")"
    local body
    body="$(sed -n '2,$p' <<<"$out")"

    if is_http_success "$status"; then
      echo "[OK] Deployed revision via $endpoint"
      [[ -n "$body" ]] && print_json "$body"
      return 0
    fi
  done

  echo "[ERROR] Failed to deploy revision '$revision_id' for API '$api_id'" >&2
  return 1
}

import_api() {
  local openapi=""
  local name=""
  local context=""
  local version="1.0.0"
  local provider="admin"
  local backend_url=""
  local overwrite="false"
  local publish="false"
  local deploy_revision="false"
  local deployment_environment="Default"
  local deployment_vhost="localhost"
  local revision_description="Initial deployment"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --openapi)
        openapi="$2"; shift 2 ;;
      --name)
        name="$2"; shift 2 ;;
      --context)
        context="$2"; shift 2 ;;
      --version)
        version="$2"; shift 2 ;;
      --provider)
        provider="$2"; shift 2 ;;
      --backend-url)
        backend_url="$2"; shift 2 ;;
      --overwrite)
        overwrite="true"; shift ;;
      --publish)
        publish="true"; shift ;;
      --deploy-revision)
        deploy_revision="true"; shift ;;
      --deployment-environment)
        deployment_environment="$2"; shift 2 ;;
      --deployment-vhost)
        deployment_vhost="$2"; shift 2 ;;
      --revision-description)
        revision_description="$2"; shift 2 ;;
      -h|--help)
        usage_import_api; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_import_api
        exit 1 ;;
    esac
  done

  if [[ -z "$openapi" || -z "$name" || -z "$context" || -z "$backend_url" ]]; then
    usage_import_api
    exit 1
  fi
  if [[ ! -f "$openapi" ]]; then
    echo "[ERROR] OpenAPI file not found: $openapi" >&2
    exit 1
  fi

  local additional
  if have_jq; then
    additional="$(jq -cn \
      --arg n "$name" \
      --arg c "$context" \
      --arg v "$version" \
      --arg p "$provider" \
      --arg u "$backend_url" \
      '{
        name:$n,
        context:$c,
        version:$v,
        provider:$p,
        endpointConfig:{
          endpoint_type:"http",
          production_endpoints:{url:$u},
          sandbox_endpoints:{url:$u}
        },
        policies:["Unlimited"]
      }')"
  else
    local esc_name esc_context esc_version esc_provider esc_backend
    esc_name="$(json_escape "$name")"
    esc_context="$(json_escape "$context")"
    esc_version="$(json_escape "$version")"
    esc_provider="$(json_escape "$provider")"
    esc_backend="$(json_escape "$backend_url")"
    additional="{\"name\":\"${esc_name}\",\"context\":\"${esc_context}\",\"version\":\"${esc_version}\",\"provider\":\"${esc_provider}\",\"endpointConfig\":{\"endpoint_type\":\"http\",\"production_endpoints\":{\"url\":\"${esc_backend}\"},\"sandbox_endpoints\":{\"url\":\"${esc_backend}\"}},\"policies\":[\"Unlimited\"]}"
  fi

  local endpoints=("$APIM_BASE/api/am/publisher/v4/apis/import-openapi" "$APIM_BASE/api/am/publisher/v3/apis/import-openapi")
  local endpoint
  local api_id=""

  for endpoint in "${endpoints[@]}"; do
    local out
    out="$(request_file_upload_with_status_retry "$endpoint" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "$openapi" "$additional" "$overwrite" 3)"
    local status
    status="$(sed -n '1p' <<<"$out")"
    local body
    body="$(sed -n '2,$p' <<<"$out")"

    if [[ "$status" =~ ^CURL_ERROR:: ]]; then
      echo "[WARN] ${status#CURL_ERROR::}"
      continue
    fi

    if is_http_success "$status"; then
      echo "[OK] Imported API via $endpoint"
      [[ -n "$body" ]] && print_json "$body"
      api_id="$(extract_value "$body" id apiId uuid || true)"
      if [[ -n "$api_id" ]]; then
        echo "API_ID=$api_id"
      else
        echo "[WARN] API import succeeded but API ID was not detected from response"
      fi

      if [[ "$publish" == "true" && -n "$api_id" ]]; then
        publish_api_internal "$api_id"
      fi

      if [[ "$deploy_revision" == "true" && -n "$api_id" ]]; then
        local revision_output
        revision_output="$(create_revision_internal "$api_id" "$revision_description")"
        local revision_id
        revision_id="$(tail -n1 <<<"$revision_output")"
        deploy_revision_internal "$api_id" "$revision_id" "$deployment_environment" "$deployment_vhost" "true"
      fi

      return 0
    fi

    if [[ "$status" == "409" ]]; then
      echo "[WARN] API import returned 409 (already exists). Attempting to locate existing API by identity."
      local existing_api_id=""
      existing_api_id="$(find_api_id_by_identity "$name" "$version" "$context" || true)"
      if [[ -n "$existing_api_id" ]]; then
        echo "[OK] Reusing existing API: $existing_api_id"
        echo "API_ID=$existing_api_id"
        if [[ "$publish" == "true" ]]; then
          publish_api_internal "$existing_api_id"
        fi
        if [[ "$deploy_revision" == "true" ]]; then
          local revision_output
          revision_output="$(create_revision_internal "$existing_api_id" "$revision_description")"
          local revision_id
          revision_id="$(tail -n1 <<<"$revision_output")"
          deploy_revision_internal "$existing_api_id" "$revision_id" "$deployment_environment" "$deployment_vhost" "true"
        fi
        return 0
      fi
    fi

    echo "[WARN] Import failed on $endpoint (HTTP $status): $body"
  done

  echo "[ERROR] Failed to import API on v4/v3 publisher APIs" >&2
  return 1
}

publish_api() {
  local api_id=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --api-id)
        api_id="$2"; shift 2 ;;
      -h|--help)
        usage_publish_api; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_publish_api
        exit 1 ;;
    esac
  done
  if [[ -z "$api_id" ]]; then
    usage_publish_api
    exit 1
  fi

  publish_api_internal "$api_id"
}

create_revision() {
  local api_id=""
  local description="Initial deployment"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --api-id)
        api_id="$2"; shift 2 ;;
      --description)
        description="$2"; shift 2 ;;
      -h|--help)
        usage_create_revision; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_create_revision
        exit 1 ;;
    esac
  done

  if [[ -z "$api_id" ]]; then
    usage_create_revision
    exit 1
  fi

  local revision_output
  revision_output="$(create_revision_internal "$api_id" "$description")"
  printf '%s\n' "$revision_output"
}

deploy_revision() {
  local api_id=""
  local revision_id=""
  local environment="Default"
  local vhost="localhost"
  local display_on_devportal="true"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --api-id)
        api_id="$2"; shift 2 ;;
      --revision-id)
        revision_id="$2"; shift 2 ;;
      --environment)
        environment="$2"; shift 2 ;;
      --vhost)
        vhost="$2"; shift 2 ;;
      --display-on-devportal)
        display_on_devportal="true"; shift ;;
      --hide-from-devportal)
        display_on_devportal="false"; shift ;;
      -h|--help)
        usage_deploy_revision; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_deploy_revision
        exit 1 ;;
    esac
  done

  if [[ -z "$api_id" || -z "$revision_id" ]]; then
    usage_deploy_revision
    exit 1
  fi

  deploy_revision_internal "$api_id" "$revision_id" "$environment" "$vhost" "$display_on_devportal"
}

publish_and_deploy() {
  local api_id=""
  local description="Initial deployment"
  local environment="Default"
  local vhost="localhost"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --api-id)
        api_id="$2"; shift 2 ;;
      --description)
        description="$2"; shift 2 ;;
      --environment)
        environment="$2"; shift 2 ;;
      --vhost)
        vhost="$2"; shift 2 ;;
      -h|--help)
        usage_publish_and_deploy; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_publish_and_deploy
        exit 1 ;;
    esac
  done

  if [[ -z "$api_id" ]]; then
    usage_publish_and_deploy
    exit 1
  fi

  publish_api_internal "$api_id"
  local revision_output
  revision_output="$(create_revision_internal "$api_id" "$description")"
  printf '%s\n' "$revision_output"
  local revision_id
  revision_id="$(tail -n1 <<<"$revision_output")"
  deploy_revision_internal "$api_id" "$revision_id" "$environment" "$vhost" "true"
}

create_app() {
  local name=""
  local description="Created by apim_is_ops.sh"
  local throttling_policy="Unlimited"
  local unique_on_conflict="false"
  local reuse_existing="false"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --name)
        name="$2"; shift 2 ;;
      --description)
        description="$2"; shift 2 ;;
      --throttling-policy)
        throttling_policy="$2"; shift 2 ;;
      --unique-on-conflict)
        unique_on_conflict="true"; shift ;;
      --reuse-existing)
        reuse_existing="true"; shift ;;
      -h|--help)
        usage_create_app; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_create_app
        exit 1 ;;
    esac
  done

  if [[ -z "$name" ]]; then
    usage_create_app
    exit 1
  fi

  local endpoints=("$APIM_BASE/api/am/devportal/v4/applications" "$APIM_BASE/api/am/devportal/v3/applications")
  local current_name="$name"
  local name_attempts=1
  while [[ "$name_attempts" -le 2 ]]; do
    local conflict_seen="false"
    local payload
    if have_jq; then
      payload="$(jq -cn --arg n "$current_name" --arg d "$description" --arg t "$throttling_policy" '{name:$n,description:$d,throttlingPolicy:$t}')"
    else
      payload="{\"name\":\"$(json_escape "$current_name")\",\"description\":\"$(json_escape "$description")\",\"throttlingPolicy\":\"$(json_escape "$throttling_policy")\"}"
    fi

    local endpoint
    for endpoint in "${endpoints[@]}"; do
      local out
      out="$(request_with_status_retry POST "$endpoint" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/json" "$payload" 3)"
      local status
      status="$(sed -n '1p' <<<"$out")"
      local body
      body="$(sed -n '2,$p' <<<"$out")"

      if is_http_success "$status"; then
        echo "[OK] Created application via $endpoint"
        print_json "$body"
        local app_id
        app_id="$(extract_value "$body" applicationId id || true)"
        if [[ -n "$app_id" ]]; then
          echo "APPLICATION_ID=$app_id"
        fi
        return 0
      fi

      if [[ "$status" == "409" ]]; then
        conflict_seen="true"
        if [[ "$reuse_existing" == "true" ]]; then
          local existing_id=""
          existing_id="$(find_application_id_by_name "$current_name" || true)"
          if [[ -n "$existing_id" ]]; then
            echo "[OK] Reusing existing application '$current_name'"
            echo "APPLICATION_ID=$existing_id"
            return 0
          fi
        fi
      fi

      echo "[WARN] Application create failed on $endpoint (HTTP $status): $body"
    done

    if [[ "$unique_on_conflict" == "true" && "$conflict_seen" == "true" ]]; then
      current_name="${name}-$(date +%s)"
      echo "[WARN] Retrying application creation with unique name: $current_name"
      unique_on_conflict="false"
      name_attempts=$((name_attempts + 1))
      continue
    fi
    break
  done

  echo "[ERROR] Failed to create application" >&2
  return 1
}

subscribe_app() {
  local api_id=""
  local app_id=""
  local throttling_policy="Unlimited"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --api-id)
        api_id="$2"; shift 2 ;;
      --app-id)
        app_id="$2"; shift 2 ;;
      --throttling-policy)
        throttling_policy="$2"; shift 2 ;;
      -h|--help)
        usage_subscribe; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_subscribe
        exit 1 ;;
    esac
  done

  if [[ -z "$api_id" || -z "$app_id" ]]; then
    usage_subscribe
    exit 1
  fi

  local payload
  if have_jq; then
    payload="$(jq -cn --arg a "$api_id" --arg p "$app_id" --arg t "$throttling_policy" '{apiId:$a,applicationId:$p,throttlingPolicy:$t}')"
  else
    payload="{\"apiId\":\"$(json_escape "$api_id")\",\"applicationId\":\"$(json_escape "$app_id")\",\"throttlingPolicy\":\"$(json_escape "$throttling_policy")\"}"
  fi

  local endpoints=("$APIM_BASE/api/am/devportal/v4/subscriptions" "$APIM_BASE/api/am/devportal/v3/subscriptions")
  local endpoint
  for endpoint in "${endpoints[@]}"; do
    local out
    out="$(request_with_status_retry POST "$endpoint" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/json" "$payload" 3)"
    local status
    status="$(sed -n '1p' <<<"$out")"
    local body
    body="$(sed -n '2,$p' <<<"$out")"

    if is_http_success "$status"; then
      echo "[OK] Created subscription via $endpoint"
      print_json "$body"
      return 0
    fi

    if [[ "$status" == "409" ]] && grep -qiE "already exists|already subscribed|duplicate|subscription.*exist" <<<"$body"; then
      echo "[OK] Subscription already exists. Treating as success."
      [[ -n "$body" ]] && print_json "$body"
      return 0
    fi

    echo "[WARN] Subscription failed on $endpoint (HTTP $status): $body"
  done

  echo "[ERROR] Failed to create subscription" >&2
  return 1
}

fetch_application_key_mapping() {
  local app_id="$1"
  local key_type="$2"
  local key_manager="$3"
  local endpoints=(
    "$APIM_BASE/api/am/devportal/v4/applications/$app_id/keys"
    "$APIM_BASE/api/am/devportal/v3/applications/$app_id/keys"
  )

  local endpoint
  for endpoint in "${endpoints[@]}"; do
    local out
    out="$(request_with_status_retry GET "$endpoint" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "" "" 3)"
    local status
    status="$(sed -n '1p' <<<"$out")"
    local body
    body="$(sed -n '2,$p' <<<"$out")"

    if ! is_http_success "$status"; then
      continue
    fi

    if have_jq; then
      local match
      match="$(jq -c --arg kt "$key_type" --arg km "$key_manager" '
        .list // [] |
        map(select((($kt == "") or (.keyType == $kt)) and (($km == "") or (.keyManager == $km)))) |
        .[0] // empty
      ' <<<"$body" 2>/dev/null || true)"
      if [[ -n "$match" && "$match" != "null" ]]; then
        printf '%s\n' "$match"
        return 0
      fi
    else
      if [[ -n "$body" ]]; then
        printf '%s\n' "$body"
        return 0
      fi
    fi
  done

  return 1
}

generate_keys() {
  local app_id=""
  local key_type="PRODUCTION"
  local key_manager=""
  local validity="3600"
  local grant_types_csv="client_credentials"
  local callback_url=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --app-id)
        app_id="$2"; shift 2 ;;
      --key-type)
        key_type="$2"; shift 2 ;;
      --key-manager)
        key_manager="$2"; shift 2 ;;
      --validity)
        validity="$2"; shift 2 ;;
      --grant-types)
        grant_types_csv="$2"; shift 2 ;;
      --use-default-grants)
        grant_types_csv="client_credentials,password,refresh_token,authorization_code"; shift ;;
      --callback-url)
        callback_url="$2"; shift 2 ;;
      -h|--help)
        usage_generate_keys; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_generate_keys
        exit 1 ;;
    esac
  done

  if [[ -z "$app_id" ]]; then
    usage_generate_keys
    exit 1
  fi

  local requires_callback="false"
  if [[ ",$grant_types_csv," == *",authorization_code,"* || ",$grant_types_csv," == *",implicit,"* ]]; then
    requires_callback="true"
  fi
  if [[ "$requires_callback" == "true" && -z "$callback_url" ]]; then
    echo "[ERROR] --callback-url is required when using authorization_code or implicit grant types" >&2
    exit 1
  fi

  local payload
  if have_jq; then
    payload="$(jq -cn --arg k "$key_type" --arg km "$key_manager" --argjson v "$validity" --arg grants "$grant_types_csv" --arg cb "$callback_url" '
      ($grants | split(",") | map(gsub("^\\s+|\\s+$";"")) | map(select(length > 0))) as $raw |
      (if ($raw | length) > 0 then $raw else ["client_credentials"] end) as $gt |
      {
        keyType:$k,
        grantTypesToBeSupported:$gt,
        validityTime:$v
      } + (if $km != "" then {keyManager:$km} else {} end) + (if $cb != "" then {callbackUrl:$cb} else {} end)
    ')"
  else
    payload="{\"keyType\":\"$(json_escape "$key_type")\",\"grantTypesToBeSupported\":["
    local IFS=','
    local first="true"
    local grant=""
    for grant in $grant_types_csv; do
      grant="$(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' <<<"$grant")"
      [[ -z "$grant" ]] && continue
      if [[ "$first" == "false" ]]; then
        payload+=","
      fi
      payload+="\"$(json_escape "$grant")\""
      first="false"
    done
    if [[ "$first" == "true" ]]; then
      payload+="\"client_credentials\""
    fi
    payload+="],\"validityTime\":$validity"
    if [[ -n "$callback_url" ]]; then
      payload+=",\"callbackUrl\":\"$(json_escape "$callback_url")\""
    fi
    if [[ -n "$key_manager" ]]; then
      payload+=",\"keyManager\":\"$(json_escape "$key_manager")\""
    fi
    payload+="}"
  fi

  local endpoints=(
    "$APIM_BASE/api/am/devportal/v4/applications/$app_id/generate-keys"
    "$APIM_BASE/api/am/devportal/v3/applications/$app_id/generate-keys"
    "$APIM_BASE/api/am/devportal/v3/applications/generate-keys?applicationId=$app_id"
  )

  local endpoint
  for endpoint in "${endpoints[@]}"; do
    local out
    out="$(request_with_status_retry POST "$endpoint" "$ADMIN_USERNAME:$ADMIN_PASSWORD" "application/json" "$payload" 3)"
    local status
    status="$(sed -n '1p' <<<"$out")"
    local body
    body="$(sed -n '2,$p' <<<"$out")"

    if is_http_success "$status"; then
      echo "[OK] Generated keys via $endpoint"
      print_json "$body"
      local client_id client_secret
      if have_jq; then
        client_id="$(jq -r '.token.consumerKey // .consumerKey // empty' <<<"$body" 2>/dev/null || true)"
        client_secret="$(jq -r '.token.consumerSecret // .consumerSecret // empty' <<<"$body" 2>/dev/null || true)"
      else
        client_id="$(extract_value "$body" consumerKey || true)"
        client_secret="$(extract_value "$body" consumerSecret || true)"
      fi
      if [[ -z "$client_id" || -z "$client_secret" ]]; then
        local existing
        existing="$(fetch_application_key_mapping "$app_id" "$key_type" "$key_manager" || true)"
        if [[ -n "$existing" ]]; then
          echo "[INFO] Retrieved key mapping from /applications/$app_id/keys"
          print_json "$existing"
          if have_jq; then
            client_id="$(jq -r '.consumerKey // empty' <<<"$existing" 2>/dev/null || true)"
            client_secret="$(jq -r '.consumerSecret // empty' <<<"$existing" 2>/dev/null || true)"
          else
            client_id="$(extract_value "$existing" consumerKey || true)"
            client_secret="$(extract_value "$existing" consumerSecret || true)"
          fi
        fi
      fi
      [[ -n "$client_id" ]] && echo "CLIENT_ID=$client_id"
      [[ -n "$client_secret" ]] && echo "CLIENT_SECRET=$client_secret"
      if [[ -z "$client_id" || -z "$client_secret" ]]; then
        echo "[WARN] Key generation succeeded but consumer credentials are empty. This often means external DCR auth failed." >&2
      fi
      return 0
    fi

    if [[ "$status" == "409" && "$body" == *"Key Mappings already exists"* ]]; then
      echo "[WARN] Key mapping already exists. Attempting to fetch existing mapping."
      local existing
      existing="$(fetch_application_key_mapping "$app_id" "$key_type" "$key_manager" || true)"
      if [[ -n "$existing" ]]; then
        print_json "$existing"
        local client_id client_secret
        if have_jq; then
          client_id="$(jq -r '.consumerKey // empty' <<<"$existing" 2>/dev/null || true)"
          client_secret="$(jq -r '.consumerSecret // empty' <<<"$existing" 2>/dev/null || true)"
        else
          client_id="$(extract_value "$existing" consumerKey || true)"
          client_secret="$(extract_value "$existing" consumerSecret || true)"
        fi
        [[ -n "$client_id" ]] && echo "CLIENT_ID=$client_id"
        [[ -n "$client_secret" ]] && echo "CLIENT_SECRET=$client_secret"
        if [[ -n "$client_id" && -n "$client_secret" ]]; then
          return 0
        fi
        echo "[WARN] Existing key mapping has empty consumer credentials. Verify DCR endpoint/credentials in key manager configuration." >&2
      fi
    fi

    echo "[WARN] Key generation failed on $endpoint (HTTP $status): $body"
  done

  echo "[ERROR] Failed to generate application keys" >&2
  return 1
}

issue_token() {
  local client_id=""
  local client_secret=""
  local grant_type="client_credentials"
  local scope=""
  local username=""
  local password=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --client-id)
        client_id="$2"; shift 2 ;;
      --client-secret)
        client_secret="$2"; shift 2 ;;
      --grant-type)
        grant_type="$2"; shift 2 ;;
      --scope)
        scope="$2"; shift 2 ;;
      --username)
        username="$2"; shift 2 ;;
      --password)
        password="$2"; shift 2 ;;
      -h|--help)
        usage_issue_token; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_issue_token
        exit 1 ;;
    esac
  done

  if [[ -z "$client_id" || -z "$client_secret" ]]; then
    usage_issue_token
    exit 1
  fi

  local outfile
  outfile="$(mktemp)"

  local args=()
  while IFS= read -r flag; do
    args+=("$flag")
  done < <(curl_flags_common)

  args+=(
    -X POST "$IS_BASE/oauth2/token"
    -u "$client_id:$client_secret"
    -H "Accept: application/json"
    -H "Content-Type: application/x-www-form-urlencoded"
    --data-urlencode "grant_type=$grant_type"
    -o "$outfile"
    -w "%{http_code}"
  )

  [[ -n "$scope" ]] && args+=(--data-urlencode "scope=$scope")
  [[ -n "$username" ]] && args+=(--data-urlencode "username=$username")
  [[ -n "$password" ]] && args+=(--data-urlencode "password=$password")

  local status=""
  local body=""
  local attempt=1
  local max_attempts=3
  while [[ "$attempt" -le "$max_attempts" ]]; do
    status="$(curl "${args[@]}")" || {
      local err=$?
      if [[ "$attempt" -lt "$max_attempts" ]]; then
        local d
        d="$(retry_sleep_seconds "$attempt")"
        echo "[WARN] Token request curl error (exit $err). Retrying in ${d}s"
        sleep "$d"
        attempt=$((attempt + 1))
        continue
      fi
      rm -f "$outfile"
      echo "[ERROR] Token request failed (curl exit $err)" >&2
      return 1
    }
    body="$(cat "$outfile")"

    if is_http_success "$status"; then
      rm -f "$outfile"
      break
    fi

    if is_retryable_status "$status" && [[ "$attempt" -lt "$max_attempts" ]]; then
      local d
      d="$(retry_sleep_seconds "$attempt")"
      echo "[WARN] Token request returned HTTP $status. Retrying in ${d}s"
      sleep "$d"
      attempt=$((attempt + 1))
      continue
    fi

    rm -f "$outfile"
    echo "[ERROR] Token request failed (HTTP $status): $body" >&2
    return 1
  done

  print_json "$body"
  local access_token
  access_token="$(extract_value "$body" access_token || true)"
  [[ -n "$access_token" ]] && echo "ACCESS_TOKEN=$access_token"
  return 0
}

invoke_api() {
  local url=""
  local access_token=""
  local method="GET"
  local body=""
  local content_type="application/json"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --url)
        url="$2"; shift 2 ;;
      --access-token)
        access_token="$2"; shift 2 ;;
      --method)
        method="$2"; shift 2 ;;
      --body)
        body="$2"; shift 2 ;;
      --content-type)
        content_type="$2"; shift 2 ;;
      -h|--help)
        usage_invoke; exit 0 ;;
      *)
        echo "[ERROR] Unknown option: $1" >&2
        usage_invoke
        exit 1 ;;
    esac
  done

  if [[ -z "$url" || -z "$access_token" ]]; then
    usage_invoke
    exit 1
  fi

  local outfile
  outfile="$(mktemp)"

  local args=()
  while IFS= read -r flag; do
    args+=("$flag")
  done < <(curl_flags_common)

  args+=(
    -X "$method" "$url"
    -H "Authorization: Bearer $access_token"
    -H "Accept: application/json"
    -o "$outfile"
    -w "%{http_code}"
  )

  if [[ -n "$body" ]]; then
    args+=(-H "Content-Type: $content_type" --data "$body")
  fi

  local status
  status="$(curl "${args[@]}")" || {
    local err=$?
    rm -f "$outfile"
    echo "[ERROR] API invocation failed (curl exit $err)" >&2
    return 1
  }

  local response
  response="$(cat "$outfile")"
  rm -f "$outfile"

  echo "HTTP_STATUS=$status"
  printf '%s\n' "$response"

  if [[ "$status" =~ ^[45][0-9][0-9]$ ]]; then
    return 1
  fi
  return 0
}

main() {
  parse_global_opts "$@"

  run_with_command_args() {
    local fn="$1"
    if [[ "${#COMMAND_ARGS[@]}" -gt 0 ]]; then
      "$fn" "${COMMAND_ARGS[@]}"
    else
      "$fn"
    fi
  }

  case "$COMMAND" in
    preflight)
      run_with_command_args preflight ;;
    register-key-manager)
      run_with_command_args register_key_manager ;;
    discover-key-manager)
      run_with_command_args discover_key_manager ;;
    build-is7-key-manager)
      run_with_command_args build_is7_key_manager ;;
    register-is7-key-manager)
      run_with_command_args register_is7_key_manager ;;
    register-is-client)
      run_with_command_args register_is_client ;;
    ensure-is-user)
      run_with_command_args ensure_is_user ;;
    import-api)
      run_with_command_args import_api ;;
    publish-api)
      run_with_command_args publish_api ;;
    create-revision)
      run_with_command_args create_revision ;;
    deploy-revision)
      run_with_command_args deploy_revision ;;
    publish-and-deploy)
      run_with_command_args publish_and_deploy ;;
    create-app)
      run_with_command_args create_app ;;
    subscribe)
      run_with_command_args subscribe_app ;;
    generate-keys)
      run_with_command_args generate_keys ;;
    issue-token)
      run_with_command_args issue_token ;;
    invoke)
      run_with_command_args invoke_api ;;
    -h|--help)
      usage ;;
    *)
      echo "[ERROR] Unknown command: $COMMAND" >&2
      usage
      exit 1 ;;
  esac
}

main "$@"
