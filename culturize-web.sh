#!/usr/bin/env bash
# culturize-web.sh: point a CultURIze PURI to another URL, or enable/disable it.
# Only what the culturize-web dashboard cannot do. Searching, exporting, logs and deleting:
# use the dashboard.
#
# Assumes a standard culturize-web install (https://github.com/viaacode/culturize-web):
# GET /api/info, GET /api/record?search=<text>, PUT /api/record (resource_url always required),
# header Culturize-Key, PURIs stored without scheme ("<host>/<path>") and served at https://<host>/<path>.
# Works with bash 3.2 (macOS) and later. Needs curl and jq.

set -euo pipefail

BASE="${CULTURIZE_BASE:-}"
YES=0

err() { printf 'ERROR: %s\n' "$*" >&2; }
have_tty() { { : </dev/tty; } 2>/dev/null; }
ask() { local a; read -r -p "$1: " a </dev/tty; printf '%s' "$a"; }

confirm() {
  [[ "$YES" == 1 ]] && return 0
  have_tty || { err "no terminal to confirm; add --yes"; return 1; }
  [[ "$(ask "$1 (y/N)")" == [yY] ]]
}

# api METHOD PATH [JSON] -> sets CODE and BODY
api() {
  local out nl=$'\n'
  local args=(-sS -X "$1" -H "Culturize-Key: $KEY" -w "$nl%{http_code}")
  [[ -n "${3:-}" ]] && args+=(-H "Content-Type: application/json" --data-binary "$3")
  if ! out="$(curl "${args[@]}" "$BASE$2" 2>&1)"; then CODE=000; BODY="$out"; return 0; fi
  CODE="${out##*"$nl"}"
  BODY="${out%"$nl"*}"
}

fail() {
  case "$CODE" in
    000) err "no connection (network or VPN?): $BODY" ;;
    401) err "wrong key (401)" ;;
    429) err "too many requests (429), wait a minute" ;;
    *) err "API answered $CODE: $BODY" ;;
  esac
  return 1
}

load_key() {
  local f="$HOME/.config/culturize/$HOST.key"
  KEY="${CULTURIZE_KEY:-}"
  [[ -z "$KEY" && -r "$f" ]] && KEY="$(tr -d '\r\n' <"$f")"
  if [[ -z "$KEY" ]]; then
    have_tty || { err "no key: set CULTURIZE_KEY or create $f"; exit 2; }
    read -r -s -p "Culturize-Key for $HOST (hidden): " KEY </dev/tty; echo >&2
  fi
  api GET /api/info
  [[ "$CODE" == 200 ]] || { fail || exit 2; }
  if [[ ! -r "$f" ]] && have_tty && confirm "Save the key in $f"; then
    mkdir -p "${f%/*}" && chmod 700 "${f%/*}"
    (umask 077; printf '%s\n' "$KEY" >"$f")
  fi
}

# Accepts https://<host>/<path>, <host>/<path> or <path>; prints <host>/<path>.
puri() {
  local p="${1#http*://}"
  p="${p%/}"
  [[ -n "$p" ]] || { err "empty PURI"; return 1; }
  [[ "$p" == "$HOST/"* ]] && { printf '%s' "$p"; return 0; }
  [[ "${p%%/*}" == *.* && "$p" == */* ]] && { err "PURI of ${p%%/*}, but this is $HOST"; return 1; }
  printf '%s/%s' "$HOST" "$p"
}

# record PURI -> sets REC (JSON, empty if none)
record() {
  api GET "/api/record?search=$(jq -rn --arg s "$1" '$s|@uri')"
  [[ "$CODE" == 200 ]] || fail || return 1
  REC="$(jq -c --arg p "$1" '[.results[] | select(.persistent_url == $p)][0] // empty' <<<"$BODY")"
}

# where PURI -> "302 <url>" or "404 "
where() { curl -sS -o /dev/null -w '%{http_code} %{redirect_url}' "https://$1" || echo "000 "; }

show() {
  local p r
  p="$(puri "$1")" && record "$p" || return 1
  if [[ -z "$REC" ]]; then echo "No record for $p"; return 1; fi
  jq -r '"PURI:     \(.persistent_url)\nTarget:   \(.resource_url)\nEnabled:  \(.enabled)"' <<<"$REC"
  r="$(where "$p")"
  if [[ "${r%% *}" == 302 ]]; then echo "Now goes: ${r#* }"; else echo "Now goes: nowhere (${r%% *})"; fi
}

# change PURI TARGET ENABLED; empty TARGET/ENABLED = keep current
change() {
  local p old on target enabled r
  p="$(puri "$1")" || return 1
  show "$p" || return 1
  old="$(jq -r .resource_url <<<"$REC")"
  on="$(jq -r .enabled <<<"$REC")"
  target="${2:-$old}"
  enabled="${3:-$on}"
  [[ "$target" =~ ^https?://[^/]+\.[^/]+ ]] || { err "target must be a full https:// URL"; return 1; }
  if [[ "$target" == "$old" && "$enabled" == "$on" ]]; then echo "Nothing to change."; return 0; fi
  echo
  [[ "$target" != "$old" ]] && printf 'Target:   %s\n      ->  %s\n' "$old" "$target"
  [[ "$enabled" != "$on" ]] && printf 'Enabled:  %s -> %s\n' "$on" "$enabled"
  confirm "Proceed" || { echo "Cancelled, nothing changed."; return 1; }
  api PUT /api/record "$(jq -nc --arg p "$p" --arg r "$target" --argjson e "$enabled" \
    '{persistent_url:$p, resource_url:$r, enabled:$e}')"
  [[ "$CODE" == 200 ]] || fail || return 1
  echo "Saved. To undo: target $old, enabled $on."
  r="$(where "$p")"
  if [[ "$enabled" == true && "$r" == "302 $target" ]] || [[ "$enabled" == false && "${r%% *}" == 404 ]]; then
    echo "OK: https://$p now answers ${r%% *} ${r#* }"
  else
    err "saved, but https://$p answers '$r'"; return 1
  fi
}

menu() {
  local c
  while :; do
    printf '\nCultURIze (%s)\n1) Show a PURI\n2) Point a PURI to another URL\n3) Enable a PURI\n4) Disable a PURI\n0) Quit\n' "$HOST"
    c="$(ask Choose)" || exit 0
    case "$c" in
      1) show "$(ask PURI)" || true ;;
      2) c="$(ask PURI)"; change "$c" "$(ask "New target URL (https://...)")" "" || true ;;
      3) change "$(ask PURI)" "" true || true ;;
      4) change "$(ask PURI)" "" false || true ;;
      0|q) exit 0 ;;
    esac
  done
}

usage() {
  cat <<'EOF'
Usage: culturize-web.sh --base URL [--yes] [ACTION]
  no ACTION                      interactive menu
  --show PURI
  --update-target PURI URL
  --enable PURI | --disable PURI
--base is the instance, e.g. https://id.example.org (or set CULTURIZE_BASE).
Key: $CULTURIZE_KEY, else ~/.config/culturize/<host>.key, else asked (hidden).
EOF
}

ACT=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --base) BASE="${2%/}"; shift 2 ;;
    --yes) YES=1; shift ;;
    --show|--enable|--disable) ACT=("$1" "${2:-}"); shift 2 || { usage >&2; exit 2; } ;;
    --update-target) ACT=("$1" "${2:-}" "${3:-}"); shift 3 || { usage >&2; exit 2; } ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

for t in curl jq; do command -v "$t" >/dev/null || { err "$t missing (Mac: brew install $t)"; exit 1; }; done
[[ -n "$BASE" ]] || { err "no instance: use --base URL or set CULTURIZE_BASE"; usage >&2; exit 2; }
[[ "$BASE" == http* ]] || BASE="https://$BASE"
HOST="${BASE#*://}"
HOST="${HOST%%/*}"
load_key

case "${ACT[0]:-}" in
  "") menu ;;
  --show) show "${ACT[1]}" ;;
  --update-target) [[ -n "${ACT[2]}" ]] || { usage >&2; exit 2; }; change "${ACT[1]}" "${ACT[2]}" "" ;;
  --enable) change "${ACT[1]}" "" true ;;
  --disable) change "${ACT[1]}" "" false ;;
esac
