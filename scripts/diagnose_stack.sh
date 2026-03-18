#!/usr/bin/env bash
set -euo pipefail

STACK_DIR=""
APIM_BASE_DEFAULT="https://localhost:9543"
IS_BASE_DEFAULT="http://localhost:9764"
APIM_BASE="$APIM_BASE_DEFAULT"
IS_BASE="$IS_BASE_DEFAULT"
APIM_BASE_EXPLICIT="false"
IS_BASE_EXPLICIT="false"
INSECURE="false"
TIMEOUT="10"
AUTO_FIX="false"
LOGS_TAIL="300"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STACK_RUNNING="false"

usage() {
  cat <<'USAGE'
Usage: diagnose_stack.sh --stack-dir <dir> [options]

Options:
  --stack-dir <dir>     Directory containing docker-compose.yml
  --apim-base <url>     APIM base URL (default: https://localhost:9543)
  --is-base <url>       IS base URL (default: http://localhost:9764)
  --insecure            Disable TLS certificate verification
  --timeout <seconds>   HTTP timeout in seconds (default: 10)
  --auto-fix            Apply safe file-level fixes
  --logs-tail <n>       docker compose logs tail length (default: 300)
  -h, --help            Show help
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --stack-dir)
      STACK_DIR="$2"; shift 2 ;;
    --apim-base)
      APIM_BASE="$2"; APIM_BASE_EXPLICIT="true"; shift 2 ;;
    --is-base)
      IS_BASE="$2"; IS_BASE_EXPLICIT="true"; shift 2 ;;
    --insecure)
      INSECURE="true"; shift ;;
    --timeout)
      TIMEOUT="$2"; shift 2 ;;
    --auto-fix)
      AUTO_FIX="true"; shift ;;
    --logs-tail)
      LOGS_TAIL="$2"; shift 2 ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "[ERROR] Unknown argument: $1" >&2
      usage
      exit 1 ;;
  esac
done

if [[ -z "$STACK_DIR" ]]; then
  echo "[ERROR] --stack-dir is required" >&2
  usage
  exit 1
fi

if [[ ! -d "$STACK_DIR" ]]; then
  echo "[ERROR] stack directory does not exist: $STACK_DIR" >&2
  exit 1
fi

STACK_DIR="$(cd "$STACK_DIR" && pwd)"
COMPOSE_FILE="$STACK_DIR/docker-compose.yml"
KEY_MANAGER_FILE="$STACK_DIR/config/key-manager.json"

if [[ ! -f "$COMPOSE_FILE" ]]; then
  echo "[ERROR] docker-compose.yml not found in $STACK_DIR" >&2
  exit 1
fi

if [[ "$STACK_DIR" == /tmp/* || "$STACK_DIR" == /private/tmp/* ]]; then
  echo "[WARN] Stack directory is under /tmp. Docker Desktop bind-mounts may fail from /tmp on some systems."
  echo "[WARN] Prefer a workspace directory (for example /Users/<user>/.../apim-is-stack)."
fi

curl_flags=(--silent --show-error --connect-timeout "$TIMEOUT" --max-time "$TIMEOUT")
if [[ "$INSECURE" == "true" ]]; then
  curl_flags+=(-k)
fi

http_check() {
  local url="$1"
  local body_file
  local err_file
  body_file="$(mktemp)"
  err_file="$(mktemp)"

  local code
  code="$(curl "${curl_flags[@]}" -o "$body_file" -w "%{http_code}" "$url" 2>"$err_file" || true)"
  local body
  body="$(head -c 200 "$body_file" 2>/dev/null || true)"
  local err
  err="$(cat "$err_file" 2>/dev/null || true)"
  rm -f "$body_file" "$err_file"

  if [[ "$code" =~ ^[0-9]{3}$ ]] && [[ "$code" -ge 200 && "$code" -lt 500 ]]; then
    echo "[OK] $url -> HTTP $code ${body//$'\n'/ }"
  else
    if [[ -n "$err" ]]; then
      echo "[WARN] $url -> $err"
    else
      echo "[WARN] $url -> HTTP ${code:-N/A}"
    fi
  fi
}

url_origin() {
  printf '%s' "$1" | sed -E 's#^(https?://[^/]+).*$#\1#'
}

url_host() {
  local origin
  origin="$(url_origin "$1")"
  origin="${origin#*://}"
  printf '%s' "${origin%%:*}"
}

url_port() {
  local origin
  origin="$(url_origin "$1")"
  origin="${origin#*://}"
  local hp="${origin%%/*}"
  if [[ "$hp" == *:* ]]; then
    printf '%s' "${hp##*:}"
  else
    printf '%s' ""
  fi
}

read_env_value() {
  local key="$1"
  local env_file="$STACK_DIR/.env"
  [[ -f "$env_file" ]] || return 1
  local value
  value="$(grep -E "^${key}=" "$env_file" | tail -n1 | cut -d= -f2- || true)"
  [[ -n "$value" ]] || return 1
  value="${value%\"}"
  value="${value#\"}"
  printf '%s' "$value"
}

compose_host_port() {
  local service_name="$1"
  local container_port="$2"
  awk -v svc="$service_name" -v cport="$container_port" '
    $0 ~ "^[[:space:]]{2}" svc ":[[:space:]]*$" { in_svc=1; next }
    in_svc && $0 ~ "^[[:space:]]{2}[A-Za-z0-9_.-]+:[[:space:]]*$" { in_svc=0 }
    in_svc && $0 ~ /"[0-9]+:[0-9]+"/ {
      line=$0
      sub(/^[^"]*"/, "", line)
      sub(/".*$/, "", line)
      split(line, parts, ":")
      if (parts[2] == cport) {
        print parts[1]
        exit
      }
    }
  ' "$COMPOSE_FILE"
}

auto_detect_access_bases() {
  local apim_host apim_ui_port is_host is_http_port

  if [[ "$APIM_BASE_EXPLICIT" != "true" ]]; then
    apim_host="$(read_env_value APIM_HOST || true)"
    if [[ -z "$apim_host" ]]; then
      apim_host="$(url_host "$APIM_BASE_DEFAULT")"
    fi
    if [[ -z "$apim_host" ]]; then
      apim_host="localhost"
    fi

    apim_ui_port="$(compose_host_port apim 9443 || true)"
    if [[ -z "$apim_ui_port" ]]; then
      apim_ui_port="$(read_env_value APIM_UI_PORT || true)"
    fi
    if [[ -z "$apim_ui_port" ]]; then
      apim_ui_port="$(url_port "$APIM_BASE_DEFAULT")"
    fi
    if [[ -z "$apim_ui_port" ]]; then
      apim_ui_port="9543"
    fi
    APIM_BASE="https://${apim_host}:${apim_ui_port}"
  fi

  if [[ "$IS_BASE_EXPLICIT" != "true" ]]; then
    is_host="$(read_env_value IS_HOST || true)"
    if [[ -z "$is_host" ]]; then
      is_host="$(url_host "$IS_BASE_DEFAULT")"
    fi
    if [[ -z "$is_host" ]]; then
      is_host="localhost"
    fi

    is_http_port="$(compose_host_port is 9763 || true)"
    if [[ -z "$is_http_port" ]]; then
      is_http_port="$(read_env_value IS_HTTP_PORT || true)"
    fi
    if [[ -z "$is_http_port" ]]; then
      is_http_port="$(url_port "$IS_BASE_DEFAULT")"
    fi
    if [[ -z "$is_http_port" ]]; then
      is_http_port="9764"
    fi
    IS_BASE="http://${is_host}:${is_http_port}"
  fi
}

check_forwarded_ui_origin_mismatch() {
  local apim_expected
  apim_expected="$(url_origin "$APIM_BASE")"

  local is_host
  is_host="$(url_host "$IS_BASE")"
  local is_https_port
  is_https_port="$(compose_host_port is 9443 || true)"
  if [[ -z "$is_https_port" ]]; then
    is_https_port="$(url_port "$IS_BASE")"
  fi
  if [[ -z "$is_https_port" ]]; then
    is_https_port="9644"
  fi
  local is_expected="https://$is_host:$is_https_port"

  local apim_settings_url="${APIM_BASE%/}/admin/services/settings/settings.js"
  local is_startup_url="https://$is_host:$is_https_port/console/startup-config.js"
  local is_well_known_url="https://$is_host:$is_https_port/oauth2/token/.well-known/openid-configuration"

  local apim_settings
  apim_settings="$(curl "${curl_flags[@]}" "$apim_settings_url" 2>/dev/null || true)"
  if [[ -n "$apim_settings" ]]; then
    if printf '%s' "$apim_settings" | grep -q "https://localhost:9443"; then
      echo "[WARN] APIM admin UI config still points to https://localhost:9443 (can cause /fail-whale)."
    fi
    if ! printf '%s' "$apim_settings" | grep -q "$apim_expected"; then
      echo "[WARN] APIM admin UI config origin mismatch. Expected $apim_expected in settings.js."
    fi
  fi

  local is_startup
  is_startup="$(curl "${curl_flags[@]}" "$is_startup_url" 2>/dev/null || true)"
  if [[ -n "$is_startup" ]]; then
    if printf '%s' "$is_startup" | grep -q "https://localhost:9443"; then
      echo "[WARN] IS console startup config still points to https://localhost:9443 (can cause /fail-whale)."
    fi
    if ! printf '%s' "$is_startup" | grep -q "$is_expected"; then
      echo "[WARN] IS console startup config origin mismatch. Expected $is_expected in startup-config.js."
    fi
  fi

  local is_well_known
  is_well_known="$(curl "${curl_flags[@]}" "$is_well_known_url" 2>/dev/null || true)"
  if [[ -n "$is_well_known" ]] && printf '%s' "$is_well_known" | grep -q "https://localhost:9443"; then
    echo "[WARN] IS OIDC discovery still advertises https://localhost:9443."
  fi
}

apply_forwarded_ui_origin_fix() {
  if [[ "$AUTO_FIX" != "true" ]]; then
    return 0
  fi
  if ! command -v docker >/dev/null 2>&1; then
    return 0
  fi

  local apim_host
  local apim_port
  apim_host="$(url_host "$APIM_BASE")"
  apim_port="$(compose_host_port apim 9443 || true)"
  if [[ -z "$apim_port" ]]; then
    apim_port="$(url_port "$APIM_BASE")"
  fi
  if [[ -z "$apim_port" ]]; then
    apim_port="9543"
  fi

  local is_host
  local is_https_port
  is_host="$(url_host "$IS_BASE")"
  is_https_port="$(compose_host_port is 9443 || true)"
  if [[ -z "$is_https_port" ]]; then
    is_https_port="$(url_port "$IS_BASE")"
  fi
  if [[ -z "$is_https_port" ]]; then
    is_https_port="9644"
  fi

  if docker compose -f "$COMPOSE_FILE" ps apim >/dev/null 2>&1; then
    if docker compose -f "$COMPOSE_FILE" exec -T \
      -e FIX_APIM_HOST="$apim_host" \
      -e FIX_APIM_PORT="$apim_port" \
      apim sh -c '
      set -e
      AM_HOME="$(ls -d /home/wso2carbon/wso2am-* 2>/dev/null | head -n1)"
      CONF="$AM_HOME/repository/conf/deployment.toml"
      [ -f "$CONF" ] || exit 1
      cp "$CONF" "$CONF.bak.codex-ui-fix.$(date +%s)"
      if grep -q "^\[apim.idp\]" "$CONF"; then
        sed -i "s#^server_url[[:space:]]*=.*#server_url = \"https://${FIX_APIM_HOST}:${FIX_APIM_PORT}\"#g" "$CONF"
        sed -i "s#^authorize_endpoint[[:space:]]*=.*#authorize_endpoint = \"https://${FIX_APIM_HOST}:${FIX_APIM_PORT}/oauth2/authorize\"#g" "$CONF"
        sed -i "s#^oidc_logout_endpoint[[:space:]]*=.*#oidc_logout_endpoint = \"https://${FIX_APIM_HOST}:${FIX_APIM_PORT}/oidc/logout\"#g" "$CONF"
        sed -i "s#^oidc_check_session_endpoint[[:space:]]*=.*#oidc_check_session_endpoint = \"https://${FIX_APIM_HOST}:${FIX_APIM_PORT}/oidc/checksession\"#g" "$CONF"
      else
        cat >> "$CONF" <<EOF

[apim.idp]
server_url = "https://${FIX_APIM_HOST}:${FIX_APIM_PORT}"
authorize_endpoint = "https://${FIX_APIM_HOST}:${FIX_APIM_PORT}/oauth2/authorize"
oidc_logout_endpoint = "https://${FIX_APIM_HOST}:${FIX_APIM_PORT}/oidc/logout"
oidc_check_session_endpoint = "https://${FIX_APIM_HOST}:${FIX_APIM_PORT}/oidc/checksession"
EOF
      fi
      if grep -q "^\[transport.https.properties\]" "$CONF"; then
        sed -i "s#^[[:space:]]*proxyPort[[:space:]]*=.*#proxyPort = ${FIX_APIM_PORT}#g" "$CONF"
        sed -i "s#^[[:space:]]*proxyHost[[:space:]]*=.*#proxyHost = \"${FIX_APIM_HOST}\"#g" "$CONF"
      else
        cat >> "$CONF" <<EOF

[transport.https.properties]
proxyPort = ${FIX_APIM_PORT}
proxyHost = "${FIX_APIM_HOST}"
EOF
      fi
    ' >/dev/null 2>&1; then
      docker compose -f "$COMPOSE_FILE" restart apim >/dev/null 2>&1 || true
      echo "[OK] Applied APIM forwarded-origin fix and restarted apim"
    fi
  fi

  if docker compose -f "$COMPOSE_FILE" ps is >/dev/null 2>&1; then
    if docker compose -f "$COMPOSE_FILE" exec -T \
      -e FIX_IS_ORIGIN="https://${is_host}:${is_https_port}" \
      -e FIX_IS_HOST="$is_host" \
      -e FIX_IS_PORT="$is_https_port" \
      is sh -c '
      set -e
      IS_HOME="$(ls -d /home/wso2carbon/wso2is-* 2>/dev/null | head -n1)"
      [ -n "$IS_HOME" ] || exit 1
      CONF="$IS_HOME/repository/conf/deployment.toml"
      STARTUP_CFG="$IS_HOME/repository/deployment/server/webapps/console/startup-config.js"
      INDEX_JSP="$IS_HOME/repository/deployment/server/webapps/console/index.jsp"
      HOME_JSP="$IS_HOME/repository/deployment/server/webapps/console/home.jsp"
      STATIC_DIR="$IS_HOME/repository/deployment/server/webapps/console"

      if [ -f "$CONF" ]; then
        cp "$CONF" "$CONF.bak.codex-ui-fix.$(date +%s)"
        if grep -q "^[[:space:]]*base_path[[:space:]]*=" "$CONF"; then
          sed -i "s#^[[:space:]]*base_path[[:space:]]*=.*#base_path = \"${FIX_IS_ORIGIN}\"#g" "$CONF"
        else
          awk -v origin="$FIX_IS_ORIGIN" '"'"'
            { print }
            $0 ~ /^\[server\]$/ && !done {
              print "base_path = \"" origin "\""
              done=1
            }
          '"'"' "$CONF" > "$CONF.tmp.codex" && mv "$CONF.tmp.codex" "$CONF"
        fi
        if grep -q "^\[transport\.https\.properties\]" "$CONF"; then
          if grep -q "^[[:space:]]*proxyPort[[:space:]]*=" "$CONF"; then
            sed -i "s#^[[:space:]]*proxyPort[[:space:]]*=.*#proxyPort = ${FIX_IS_PORT}#g" "$CONF"
          else
            awk -v p="$FIX_IS_PORT" '"'"'
              { print }
              $0 ~ /^\[transport\.https\.properties\]$/ && !done {
                print "proxyPort = " p
                done=1
              }
            '"'"' "$CONF" > "$CONF.tmp.codex" && mv "$CONF.tmp.codex" "$CONF"
          fi
          if grep -q "^[[:space:]]*proxyHost[[:space:]]*=" "$CONF"; then
            sed -i "s#^[[:space:]]*proxyHost[[:space:]]*=.*#proxyHost = \"${FIX_IS_HOST}\"#g" "$CONF"
          else
            awk -v h="$FIX_IS_HOST" '"'"'
              { print }
              $0 ~ /^\[transport\.https\.properties\]$/ && !done {
                print "proxyHost = \"" h "\""
                done=1
              }
            '"'"' "$CONF" > "$CONF.tmp.codex" && mv "$CONF.tmp.codex" "$CONF"
          fi
        else
          cat >> "$CONF" <<EOF

[transport.https.properties]
proxyPort = ${FIX_IS_PORT}
proxyHost = "${FIX_IS_HOST}"
EOF
        fi
      fi

      if [ -f "$STARTUP_CFG" ]; then
        cp "$STARTUP_CFG" "$STARTUP_CFG.bak.codex-ui-fix.$(date +%s)"
        sed -i "s#https://localhost:9443#${FIX_IS_ORIGIN}#g" "$STARTUP_CFG"
        sed -i "s#https://127.0.0.1:9443#${FIX_IS_ORIGIN}#g" "$STARTUP_CFG"
      fi

      if [ -f "$INDEX_JSP" ]; then
        cp "$INDEX_JSP" "$INDEX_JSP.bak.codex-ui-fix.$(date +%s)"
        sed -i -E "s#var[[:space:]]+serverOrigin[[:space:]]*=.*#var serverOrigin = window.location.origin;#g" "$INDEX_JSP"
      fi
      if [ -f "$HOME_JSP" ]; then
        cp "$HOME_JSP" "$HOME_JSP.bak.codex-ui-fix.$(date +%s)"
        sed -i -E "s#var[[:space:]]+serverOriginGlobal[[:space:]]*=.*#var serverOriginGlobal = window.location.origin;#g" "$HOME_JSP"
      fi

      if [ -d "$STATIC_DIR" ]; then
        find "$STATIC_DIR" -type f -name "*.js" -exec sed -i "s#https://localhost:9443#${FIX_IS_ORIGIN}#g" {} \;
      fi
    ' >/dev/null 2>&1; then
      docker compose -f "$COMPOSE_FILE" restart is >/dev/null 2>&1 || true
      sleep 5
      docker compose -f "$COMPOSE_FILE" exec -T \
        -e FIX_IS_ORIGIN="https://${is_host}:${is_https_port}" \
        is sh -c '
        set -e
        IS_HOME="$(ls -d /home/wso2carbon/wso2is-* 2>/dev/null | head -n1)"
        [ -n "$IS_HOME" ] || exit 1
        STARTUP_CFG="$IS_HOME/repository/deployment/server/webapps/console/startup-config.js"
        INDEX_JSP="$IS_HOME/repository/deployment/server/webapps/console/index.jsp"
        HOME_JSP="$IS_HOME/repository/deployment/server/webapps/console/home.jsp"
        STATIC_DIR="$IS_HOME/repository/deployment/server/webapps/console"

        if [ -f "$STARTUP_CFG" ]; then
          sed -i "s#https://localhost:9443#${FIX_IS_ORIGIN}#g" "$STARTUP_CFG"
          sed -i "s#https://localhost:9644#${FIX_IS_ORIGIN}#g" "$STARTUP_CFG"
          sed -i "s#https://127.0.0.1:9443#${FIX_IS_ORIGIN}#g" "$STARTUP_CFG"
        fi
        if [ -f "$INDEX_JSP" ]; then
          sed -i -E "s#var[[:space:]]+serverOrigin[[:space:]]*=.*#var serverOrigin = window.location.origin;#g" "$INDEX_JSP"
        fi
        if [ -f "$HOME_JSP" ]; then
          sed -i -E "s#var[[:space:]]+serverOriginGlobal[[:space:]]*=.*#var serverOriginGlobal = window.location.origin;#g" "$HOME_JSP"
        fi
        if [ -d "$STATIC_DIR" ]; then
          find "$STATIC_DIR" -type f -name "*.js" -exec sed -i "s#https://localhost:9443#${FIX_IS_ORIGIN}#g" {} \;
          find "$STATIC_DIR" -type f -name "*.js" -exec sed -i "s#https://localhost:9644#${FIX_IS_ORIGIN}#g" {} \;
        fi
      ' >/dev/null 2>&1 || true
      echo "[OK] Applied IS forwarded-origin/discovery/console fixes and restarted is"
    fi
  fi
}

check_port_listeners() {
  if [[ "$STACK_RUNNING" == "true" ]]; then
    echo "[INFO] Skipping port-conflict probe because stack services are already running."
    return 0
  fi

  local ports
  ports="$(grep -E '^[[:space:]]*-[[:space:]]*"[0-9]+:[0-9]+"' "$COMPOSE_FILE" | sed -E 's/.*"([0-9]+):[0-9]+".*/\1/' | sort -u || true)"

  if [[ -z "$ports" ]]; then
    return 0
  fi

  local found_conflict="false"
  while read -r port; do
    [[ -z "$port" ]] && continue

    if command -v lsof >/dev/null 2>&1; then
      if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/tmp/apim_is_port.$$ 2>/dev/null; then
        found_conflict="true"
        echo "[WARN] Host port $port already in use:"
        cat /tmp/apim_is_port.$$ | sed 's/^/  /'
      fi
      rm -f /tmp/apim_is_port.$$
    fi
  done <<<"$ports"

  if [[ "$found_conflict" == "false" ]]; then
    echo "[OK] No host port conflicts detected for compose mappings"
  fi
}

check_compose_mount_risk() {
  local risky="false"
  if grep -q 'config/apim/deployment.toml' "$COMPOSE_FILE"; then
    risky="true"
  fi
  if grep -q 'config/is/deployment.toml' "$COMPOSE_FILE"; then
    risky="true"
  fi

  if [[ "$risky" == "true" ]]; then
    echo "[WARN] Custom deployment.toml mounts detected."
    echo "[WARN] For APIM 4.6 + IS 7.2, invalid overrides can cause startup errors (TenantManager missing)."
  else
    echo "[OK] deployment.toml files are not mounted (safer default for quick bootstrap)"
  fi
}

check_key_manager_file() {
  if [[ ! -f "$KEY_MANAGER_FILE" ]]; then
    echo "[WARN] key-manager.json not found at $KEY_MANAGER_FILE"
    return 0
  fi

  local km_type
  km_type="$(grep -E '"type"[[:space:]]*:' "$KEY_MANAGER_FILE" | head -n1 | sed -E 's/.*"type"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/' || true)"
  if [[ "$km_type" == "WSO2-IS" ]]; then
    echo "[WARN] key-manager.json uses type=WSO2-IS. For IS 7.x, type=WSO2-IS-7 is recommended."
  elif [[ "$km_type" == "WSO2-IS-7" ]]; then
    echo "[OK] key-manager.json uses IS7 key manager type"
  fi
  if grep -q '"keyManagerServiceUrl"' "$KEY_MANAGER_FILE"; then
    echo "[WARN] key-manager.json contains keyManagerServiceUrl."
    echo "[WARN] Some APIM 4.6 schemas reject this field during registration."
  fi

  if grep -Eq '"(tokenEndpoint|introspectionEndpoint|clientRegistrationEndpoint|revokeEndpoint|userInfoEndpoint|issuer|wellKnownEndpoint)"[[:space:]]*:[[:space:]]*"https://localhost:' "$KEY_MANAGER_FILE"; then
    echo "[WARN] key-manager internal endpoints use localhost; APIM container should call IS by service DNS (is:9763 or is:9443)."
  fi

  if grep -Eq '"(tokenEndpoint|introspectionEndpoint|clientRegistrationEndpoint|revokeEndpoint|userInfoEndpoint|issuer|wellKnownEndpoint)"[[:space:]]*:[[:space:]]*"https://is:9443' "$KEY_MANAGER_FILE"; then
    echo "[WARN] key-manager internal endpoints use HTTPS to is:9443."
    echo "[WARN] If you see PKIX trust errors, switch local internal endpoints to http://is:9763."
  fi
  if grep -Eq '"wellKnownEndpoint"[[:space:]]*:[[:space:]]*".*/oauth2/token/\.well-known/openid-configuration"' "$KEY_MANAGER_FILE"; then
    echo "[WARN] wellKnownEndpoint uses /oauth2/token/.well-known/openid-configuration."
    echo "[WARN] Prefer /oauth2/.well-known/openid-configuration."
  fi
  if grep -Eq '"enableOAuthAppCreation"[[:space:]]*:[[:space:]]*false' "$KEY_MANAGER_FILE"; then
    echo "[WARN] enableOAuthAppCreation=false can break key generation."
  fi
  if grep -Eq '"enableTokenGeneration"[[:space:]]*:[[:space:]]*false' "$KEY_MANAGER_FILE"; then
    echo "[WARN] enableTokenGeneration=false can break token/key generation."
  fi
  if grep -Eq '"enableSelfValidationJWT"[[:space:]]*:[[:space:]]*true' "$KEY_MANAGER_FILE"; then
    echo "[WARN] enableSelfValidationJWT=true may cause issuer validation mismatch in local IS setups."
  fi
  if grep -Eq '"self_validate_jwt"[[:space:]]*:[[:space:]]*true' "$KEY_MANAGER_FILE"; then
    echo "[WARN] additionalProperties.self_validate_jwt=true may cause local token validation mismatches."
  fi

  if [[ "$AUTO_FIX" == "true" ]]; then
    cp "$KEY_MANAGER_FILE" "$KEY_MANAGER_FILE.bak"

    if command -v jq >/dev/null 2>&1; then
      jq '
        def patch_internal($s; $r):
          .
          | if (.tokenEndpoint // "") | startswith($s) then .tokenEndpoint |= sub($s; $r) else . end
          | if (.introspectionEndpoint // "") | startswith($s) then .introspectionEndpoint |= sub($s; $r) else . end
          | if (.clientRegistrationEndpoint // "") | startswith($s) then .clientRegistrationEndpoint |= sub($s; $r) else . end
          | if (.revokeEndpoint // "") | startswith($s) then .revokeEndpoint |= sub($s; $r) else . end
          | if (.userInfoEndpoint // "") | startswith($s) then .userInfoEndpoint |= sub($s; $r) else . end
          | if (.issuer // "") | startswith($s) then .issuer |= sub($s; $r) else . end
          | if (.wellKnownEndpoint // "") | startswith($s) then .wellKnownEndpoint |= sub($s; $r) else . end;

        patch_internal("https://localhost:9644"; "http://is:9763")
        | patch_internal("https://localhost:9444"; "http://is:9763")
        | patch_internal("https://is:9443"; "http://is:9763")
        | .wellKnownEndpoint |= sub("/oauth2/token/\\.well-known/openid-configuration$"; "/oauth2/.well-known/openid-configuration")
        | .enableOAuthAppCreation = true
        | .enableMapOAuthConsumerApps = true
        | .enableTokenGeneration = true
        | .enableSelfValidationJWT = false
        | del(.keyManagerServiceUrl)
        | if (.additionalProperties | type) == "object" then
            .additionalProperties |= (. + {self_validate_jwt:false} | del(.keyManagerServiceUrl))
          elif (.additionalProperties | type) == "array" then
            .additionalProperties |= (map(select(.name? != "keyManagerServiceUrl")) + [{"name":"self_validate_jwt","value":false}])
          else
            .
          end
      ' "$KEY_MANAGER_FILE.bak" > "$KEY_MANAGER_FILE"
    else
      sed -E \
        -e '/"tokenEndpoint"/s#https://localhost:9644#http://is:9763#g' \
        -e '/"introspectionEndpoint"/s#https://localhost:9644#http://is:9763#g' \
        -e '/"clientRegistrationEndpoint"/s#https://localhost:9644#http://is:9763#g' \
        -e '/"revokeEndpoint"/s#https://localhost:9644#http://is:9763#g' \
        -e '/"userInfoEndpoint"/s#https://localhost:9644#http://is:9763#g' \
        -e '/"issuer"/s#https://localhost:9644#http://is:9763#g' \
        -e '/"wellKnownEndpoint"/s#https://localhost:9644#http://is:9763#g' \
        -e '/"tokenEndpoint"/s#https://localhost:9444#http://is:9763#g' \
        -e '/"introspectionEndpoint"/s#https://localhost:9444#http://is:9763#g' \
        -e '/"clientRegistrationEndpoint"/s#https://localhost:9444#http://is:9763#g' \
        -e '/"revokeEndpoint"/s#https://localhost:9444#http://is:9763#g' \
        -e '/"userInfoEndpoint"/s#https://localhost:9444#http://is:9763#g' \
        -e '/"issuer"/s#https://localhost:9444#http://is:9763#g' \
        -e '/"wellKnownEndpoint"/s#https://localhost:9444#http://is:9763#g' \
        -e '/"tokenEndpoint"/s#https://is:9443#http://is:9763#g' \
        -e '/"introspectionEndpoint"/s#https://is:9443#http://is:9763#g' \
        -e '/"clientRegistrationEndpoint"/s#https://is:9443#http://is:9763#g' \
        -e '/"revokeEndpoint"/s#https://is:9443#http://is:9763#g' \
        -e '/"userInfoEndpoint"/s#https://is:9443#http://is:9763#g' \
        -e '/"issuer"/s#https://is:9443#http://is:9763#g' \
        -e '/"wellKnownEndpoint"/s#https://is:9443#http://is:9763#g' \
        -e '/"wellKnownEndpoint"/s#/oauth2/token/\\.well-known/openid-configuration#/oauth2/.well-known/openid-configuration#g' \
        -e '/"keyManagerServiceUrl"/d' \
        "$KEY_MANAGER_FILE.bak" > "$KEY_MANAGER_FILE"
    fi

    echo "[OK] Auto-fix applied to key-manager.json (backup: key-manager.json.bak)"
  fi
}

check_stack_ownership_mismatch() {
  if ! command -v docker >/dev/null 2>&1; then
    return 0
  fi

  local mismatch="false"
  local svc
  for svc in apim is; do
    local cid
    cid="$(docker compose -f "$COMPOSE_FILE" ps -q "$svc" 2>/dev/null | head -n1 || true)"
    [[ -n "$cid" ]] || continue

    local owner_dir
    owner_dir="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}' "$cid" 2>/dev/null || true)"
    if [[ -n "$owner_dir" && "$owner_dir" != "$STACK_DIR" ]]; then
      mismatch="true"
      echo "[WARN] Service '$svc' is running from a different stack dir: $owner_dir"
    fi
  done

  if [[ "$mismatch" == "true" ]]; then
    echo "[WARN] Cross-project compose collisions can cause wrong ports and browser /fail-whale loops."
    echo "[WARN] Use unique compose projects (latest setup_stack.sh does this) and stop stale stacks before retrying."
  fi
}

auto_detect_access_bases
echo "[INFO] APIM base: $APIM_BASE"
echo "[INFO] IS base: $IS_BASE"

if command -v docker >/dev/null 2>&1; then
  if docker compose -f "$COMPOSE_FILE" ps >/tmp/apim_is_ps.$$ 2>&1; then
    echo "[OK] docker compose ps succeeded"
    cat /tmp/apim_is_ps.$$
    if grep -qE '^apim[[:space:]]' /tmp/apim_is_ps.$$ && grep -qE '^is[[:space:]]' /tmp/apim_is_ps.$$; then
      STACK_RUNNING="true"
    fi
  else
    echo "[WARN] docker compose ps failed; Docker may be unavailable"
    cat /tmp/apim_is_ps.$$
  fi
  rm -f /tmp/apim_is_ps.$$
else
  echo "[WARN] docker command not found in PATH"
fi

check_stack_ownership_mismatch
check_port_listeners
check_compose_mount_risk
http_check "$APIM_BASE/publisher"
http_check "$APIM_BASE/admin"
http_check "$IS_BASE/oauth2/token"
IS_CHECK_HOST="$(url_host "$IS_BASE")"
IS_CHECK_HTTPS_PORT="$(compose_host_port is 9443 || true)"
if [[ -z "$IS_CHECK_HTTPS_PORT" ]]; then
  IS_CHECK_HTTPS_PORT="$(url_port "$IS_BASE")"
fi
if [[ -z "$IS_CHECK_HTTPS_PORT" ]]; then
  IS_CHECK_HTTPS_PORT="9644"
fi
http_check "https://$IS_CHECK_HOST:$IS_CHECK_HTTPS_PORT/console"
http_check "https://$IS_CHECK_HOST:$IS_CHECK_HTTPS_PORT/oauth2/token/.well-known/openid-configuration"
check_forwarded_ui_origin_mismatch

if command -v docker >/dev/null 2>&1; then
  if docker compose -f "$COMPOSE_FILE" logs --tail="$LOGS_TAIL" >/tmp/apim_is_logs.$$ 2>&1; then
    declare -a patterns
    patterns=(
      "TenantManager|Custom deployment.toml likely incompatible; remove config mounts and restart."
      "SSLHandshakeException|Switch internal IS endpoint to http://is:9763 or import cert into APIM truststore."
      "UnknownHostException|Use Docker service DNS (is) in internal key manager endpoints."
      "invalid_client|Regenerate app keys and verify the selected key manager name."
      "Unrecognized property \"keyManagerServiceUrl\"|Remove keyManagerServiceUrl from registration payload and retry."
      "Key Manager doesn't support generating OAuth applications|Set enableOAuthAppCreation/enableMapOAuthConsumerApps/enableTokenGeneration to true."
      "callback URL|required|Use generate-keys with --grant-types client_credentials for service-to-service flows."
      "Invalid Credentials|Check issuer/wellKnown and disable self_validate_jwt for local IS integration."
      "ClassCastException|API import additionalProperties.endpointConfig must be a JSON object, not a string."
      "404|If API is PUBLISHED but gateway returns 404, create and deploy a revision."
    )

    local_found="false"
    for entry in "${patterns[@]}"; do
      token="${entry%%|*}"
      fix="${entry#*|}"
      if grep -q "$token" /tmp/apim_is_logs.$$; then
        if [[ "$local_found" == "false" ]]; then
          echo "[WARN] Known log signatures detected:"
          local_found="true"
        fi
        echo "  - $token: $fix"
      fi
    done

    if [[ "$local_found" == "false" ]]; then
      echo "[OK] No known error signatures in recent logs"
    fi
  else
    echo "[WARN] Could not read docker compose logs"
    cat /tmp/apim_is_logs.$$ || true
  fi
  rm -f /tmp/apim_is_logs.$$
fi

check_key_manager_file
apply_forwarded_ui_origin_fix

echo
echo "Recommended next commands:"
echo "  cd $STACK_DIR"
echo "  docker compose down && docker compose --env-file .env up -d"
echo "  bash $SCRIPT_DIR/apim_is_ops.sh register-is7-key-manager --apim-base ${APIM_BASE%/} --insecure"
echo "  # after API import + publish:"
echo "  bash $SCRIPT_DIR/apim_is_ops.sh publish-and-deploy --apim-base ${APIM_BASE%/} --api-id <API_ID> --insecure"
