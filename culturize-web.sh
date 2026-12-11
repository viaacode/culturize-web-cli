#!/usr/bin/env bash
# culturize-web.sh: point CultURIze PURIs to another URL, or enable/disable them,
# one at a time or from a CSV list.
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

# api METHOD PATH [JSON] -> sets CODE and BODY; waits and retries when the API says 429
api() {
  local out nl=$'\n' try
  local args=(-sS -X "$1" -H "Culturize-Key: $KEY" -w "$nl%{http_code}")
  [[ -n "${3:-}" ]] && args+=(-H "Content-Type: application/json" --data-binary "$3")
  for try in 1 2 3; do
    if ! out="$(curl "${args[@]}" "$BASE$2" 2>&1)"; then CODE=000; BODY="${out%%"$nl"*}"; return 0; fi
    CODE="${out##*"$nl"}"
    BODY="${out%"$nl"*}"
    [[ "$CODE" == 429 ]] || return 0
    sleep 10
  done
}

fail() {
  case "$CODE" in
    000) err "no connection (network, VPN or certificate): $BODY" ;;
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
  echo "To undo: target $old, enabled $on."
  put_check "$p" "$target" "$enabled"
}

# put_check PURI TARGET ENABLED -> save, then check what the PURI itself answers
put_check() {
  local r
  api PUT /api/record "$(jq -nc --arg p "$1" --arg r "$2" --argjson e "$3" \
    '{persistent_url:$p, resource_url:$r, enabled:$e}')"
  [[ "$CODE" == 200 ]] || fail || return 1
  r="$(where "$1")"
  if [[ "$3" == true && "$r" == "302 $2" ]] || [[ "$3" == false && "${r%% *}" == 404 ]]; then
    echo "OK: https://$1 now answers ${r%% *} ${r#* }"
  else
    err "saved, but https://$1 answers '$r'"; return 1
  fi
}

trim() { local s="$1"; s="${s#"${s%%[![:space:]\"]*}"}"; s="${s%"${s##*[![:space:]\"]}"}"; printf '%s' "$s"; }

yesno() {
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
    yes|y|ja|j|true|on|1) echo true ;;
    no|n|nee|false|off|0) echo false ;;
    "") echo "" ;;
    *) return 1 ;;
  esac
}

# template FILE -> write an example CSV to fill in
template() {
  [[ -e "$1" ]] && { err "$1 already exists, choose another name"; return 1; }
  cat >"$1" <<EOF
puri,new_target,enabled
# One line per PURI. Lines starting with # are ignored. Delete the examples below.
# puri:       the PURI, e.g. $HOST/1234 (with or without https://)
# new_target: the new URL (https://...), or empty to keep the current one
# enabled:    yes, no, or empty to keep the current value
# Examples:
# $HOST/1234,https://www.example.org/new-page,
# $HOST/5678,,yes
# $HOST/9012,,no
EOF
  echo "Template written: $1"
}

# batch FILE -> check the whole list, show the plan, ask once, apply, write an undo file
batch() {
  local f="$1" n=0 bad=0 sep="" line p t e rest seen=" " rows=() plan=() row old on nt ne undo ok=0 failed=0
  [[ -r "$f" ]] || { err "cannot read $f"; return 1; }
  echo "Checking $f (nothing is changed yet)..."
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    line="${line%$'\r'}"
    [[ -z "$(trim "${line//[,;]/}")" || "$(trim "$line")" == \#* ]] && continue
    if [[ -z "$sep" ]]; then
      sep=,
      [[ "$line" != *,* && "$line" == *\;* ]] && sep=';'
    fi
    p="$(trim "${line%%"$sep"*}")"
    [[ "$(printf '%s' "$p" | tr '[:upper:]' '[:lower:]')" == puri ]] && continue
    rest="${line#*"$sep"}"
    if [[ "$rest" == "$line" ]]; then t=""; e=""
    elif [[ "$rest" == *"$sep"* ]]; then t="$(trim "${rest%"$sep"*}")"; e="$(trim "${rest##*"$sep"}")"
    else t="$(trim "$rest")"; e=""; fi
    p="$(puri "$p" 2>&1)" || { err "line $n: ${p#ERROR: }"; bad=1; continue; }
    if [[ -n "$t" && ! "$t" =~ ^https?://[^/]+\.[^/]+ ]]; then err "line $n: new_target is not a full https:// URL: $t"; bad=1; continue; fi
    e="$(yesno "$e")" || { err "line $n: enabled must be yes, no or empty"; bad=1; continue; }
    [[ -n "$t$e" ]] || { err "line $n: nothing to do (new_target and enabled are both empty)"; bad=1; continue; }
    [[ "$seen" == *" $p "* ]] && { err "line $n: $p appears twice in the file"; bad=1; continue; }
    seen="$seen$p "
    rows+=("$n"$'\037'"$p"$'\037'"$t"$'\037'"$e")
  done <"$f"
  [[ "$bad" == 0 ]] || { echo "Fix the lines above and try again. Nothing was changed."; return 1; }
  [[ ${#rows[@]} -gt 0 ]] || { echo "No PURIs in $f. Nothing was changed."; return 0; }

  echo "Looking up ${#rows[@]} PURI(s)..."
  for row in "${rows[@]}"; do
    IFS=$'\037' read -r n p t e <<<"$row"
    record "$p" || return 1
    [[ -n "$REC" ]] || { err "line $n: no record for $p"; bad=1; continue; }
    old="$(jq -r .resource_url <<<"$REC")"
    on="$(jq -r .enabled <<<"$REC")"
    nt="${t:-$old}"
    ne="${e:-$on}"
    if [[ "$nt" == "$old" && "$ne" == "$on" ]]; then echo "  line $n: $p is already as asked, skipped"; continue; fi
    echo "  line $n: $p"
    [[ "$nt" != "$old" ]] && echo "      target:  $old -> $nt"
    [[ "$ne" != "$on" ]] && echo "      enabled: $on -> $ne"
    plan+=("$p"$'\037'"$nt"$'\037'"$ne"$'\037'"$old"$'\037'"$on")
  done
  [[ "$bad" == 0 ]] || { echo "Fix the lines above and try again. Nothing was changed."; return 1; }
  [[ ${#plan[@]} -gt 0 ]] || { echo "Nothing to change."; return 0; }

  echo
  confirm "Apply these ${#plan[@]} change(s)" || { echo "Cancelled, nothing changed."; return 1; }
  undo="${f%.*}-undo-$(date +%Y%m%d-%H%M%S).csv"
  echo "puri,new_target,enabled" >"$undo"
  for row in "${plan[@]}"; do
    IFS=$'\037' read -r p nt ne old on <<<"$row"
    printf '%s,%s,%s\n' "$p" "$old" "$([[ "$on" == true ]] && echo yes || echo no)" >>"$undo"
    if put_check "$p" "$nt" "$ne"; then ok=$((ok + 1)); else failed=$((failed + 1)); fi
  done
  echo
  echo "Done: $ok OK, $failed failed."
  echo "To undo everything: run the script again with this file: $undo"
  [[ "$failed" == 0 ]]
}

menu() {
  local c
  while :; do
    printf '\nCultURIze (%s)\n1) Show a PURI\n2) Point a PURI to another URL\n3) Enable a PURI\n4) Disable a PURI\n5) Process a list of PURIs (CSV file)\n6) Create an empty CSV list to fill in\n0) Quit\n' "$HOST"
    c="$(ask Choose)" || exit 0
    case "$c" in
      1) show "$(ask PURI)" || true ;;
      2) c="$(ask PURI)"; change "$c" "$(ask "New target URL (https://...)")" "" || true ;;
      3) change "$(ask PURI)" "" true || true ;;
      4) change "$(ask PURI)" "" false || true ;;
      5) batch "$(ask "CSV file (drag it into this window)")" || true ;;
      6) template "$(ask "File name" )" || true ;;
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
  --file LIST.csv                apply a list (columns: puri,new_target,enabled)
  --template LIST.csv            write an empty list with examples
--base is the instance, e.g. https://id.example.org (or set CULTURIZE_BASE).
Key: $CULTURIZE_KEY, else ~/.config/culturize/<host>.key, else asked (hidden).
EOF
}

ACT=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --base) BASE="${2%/}"; shift 2 ;;
    --yes) YES=1; shift ;;
    --show|--enable|--disable|--file|--template) ACT=("$1" "${2:-}"); shift 2 || { usage >&2; exit 2; } ;;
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
  --file) batch "${ACT[1]}" ;;
  --template) template "${ACT[1]}" ;;
esac
