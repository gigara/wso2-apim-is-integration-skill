#!/usr/bin/env bash
set -euo pipefail

DEFAULT_APIM="4.6.0"
DEFAULT_IS="7.2.0"
APIM_REPO="wso2/wso2am"
IS_REPO="wso2/wso2is"
TIMEOUT="10"
JSON_OUT="false"

usage() {
  cat <<'USAGE'
Usage: resolve_versions.sh [options]

Options:
  --apim-repo <repo>    Docker Hub repo for APIM (default: wso2/wso2am)
  --is-repo <repo>      Docker Hub repo for IS (default: wso2/wso2is)
  --timeout <seconds>   HTTP timeout in seconds (default: 10)
  --json                Emit JSON output
  -h, --help            Show help
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --apim-repo)
      APIM_REPO="$2"; shift 2 ;;
    --is-repo)
      IS_REPO="$2"; shift 2 ;;
    --timeout)
      TIMEOUT="$2"; shift 2 ;;
    --json)
      JSON_OUT="true"; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "[ERROR] Unknown argument: $1" >&2
      usage
      exit 1 ;;
  esac
done

emit_fallback() {
  local reason="$1"
  if [[ "$JSON_OUT" == "true" ]]; then
    cat <<JSON
{
  "apim_version": "$DEFAULT_APIM",
  "is_version": "$DEFAULT_IS",
  "source": "fallback",
  "reason": "$reason"
}
JSON
  else
    echo "APIM=$DEFAULT_APIM"
    echo "IS=$DEFAULT_IS"
    echo "SOURCE=fallback"
    echo "REASON=$reason"
  fi
}

require_tooling() {
  if ! command -v curl >/dev/null 2>&1; then
    emit_fallback "curl_not_installed"
    exit 0
  fi
  if ! command -v jq >/dev/null 2>&1; then
    emit_fallback "jq_not_installed"
    exit 0
  fi
}

fetch_tags() {
  local repo="$1"
  local url="https://hub.docker.com/v2/repositories/${repo}/tags?page_size=100"
  local out=""

  while [[ -n "$url" && "$url" != "null" ]]; do
    local response
    if ! response="$(curl -fsSL --max-time "$TIMEOUT" "$url")"; then
      return 1
    fi

    out+=$'\n'
    out+="$(jq -r '.results[].name // empty' <<<"$response")"
    url="$(jq -r '.next // empty' <<<"$response")"
  done

  printf '%s\n' "$out" | sed '/^$/d'
}

is_semver() {
  [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+([._-].*)?$ ]]
}

normalize_semver() {
  local v="$1"
  v="${v%%-*}"
  v="${v%%_*}"
  printf '%s' "$v"
}

unique_semvers_sorted_desc() {
  awk '{print}' |
    while read -r tag; do
      [[ -z "$tag" ]] && continue
      if is_semver "$tag"; then
        normalize_semver "$tag"
      fi
    done |
    sort -u -V -r
}

is_mm_supported_for_apim() {
  local apim_mm="$1"
  local is_mm="$2"

  case "$apim_mm" in
    4.6)
      [[ "$is_mm" == "7.2" || "$is_mm" == "7.1" || "$is_mm" == "7.0" || "$is_mm" == "6.1" ]] ;;
    4.5)
      [[ "$is_mm" == "7.1" || "$is_mm" == "7.0" || "$is_mm" == "6.1" ]] ;;
    4.4)
      [[ "$is_mm" == "7.0" || "$is_mm" == "6.1" ]] ;;
    *)
      return 1 ;;
  esac
}

choose_compatible() {
  local apim_versions="$1"
  local is_versions="$2"
  local apim
  local is

  while read -r apim; do
    [[ -z "$apim" ]] && continue
    local apim_mm
    apim_mm="$(cut -d. -f1-2 <<<"$apim")"

    while read -r is; do
      [[ -z "$is" ]] && continue
      local is_mm
      is_mm="$(cut -d. -f1-2 <<<"$is")"
      if is_mm_supported_for_apim "$apim_mm" "$is_mm"; then
        printf '%s %s\n' "$apim" "$is"
        return 0
      fi
    done <<<"$is_versions"
  done <<<"$apim_versions"

  return 1
}

require_tooling

if ! APIM_TAGS="$(fetch_tags "$APIM_REPO")"; then
  emit_fallback "network_or_docker_hub_unavailable"
  exit 0
fi

if ! IS_TAGS="$(fetch_tags "$IS_REPO")"; then
  emit_fallback "network_or_docker_hub_unavailable"
  exit 0
fi

APIM_VERSIONS="$(printf '%s\n' "$APIM_TAGS" | unique_semvers_sorted_desc)"
IS_VERSIONS="$(printf '%s\n' "$IS_TAGS" | unique_semvers_sorted_desc)"

if ! PICK="$(choose_compatible "$APIM_VERSIONS" "$IS_VERSIONS")"; then
  emit_fallback "no_compatible_tags_from_matrix"
  exit 0
fi

APIM_VERSION="$(awk '{print $1}' <<<"$PICK")"
IS_VERSION="$(awk '{print $2}' <<<"$PICK")"

if [[ "$JSON_OUT" == "true" ]]; then
  cat <<JSON
{
  "apim_version": "$APIM_VERSION",
  "is_version": "$IS_VERSION",
  "source": "docker_hub_tags+compatibility_matrix",
  "apim_repo": "$APIM_REPO",
  "is_repo": "$IS_REPO"
}
JSON
else
  echo "APIM=$APIM_VERSION"
  echo "IS=$IS_VERSION"
  echo "SOURCE=docker_hub_tags+compatibility_matrix"
fi
