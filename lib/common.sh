#!/usr/bin/env bash
# common.sh — shared helpers for Claw Router (cr).
# Sourced by `cr` and by the test harness. No side effects on source beyond
# defining functions and the CR_HOME/CONFIG path vars.

# --- Paths ---------------------------------------------------------------
# Data dir: prefer the new ~/.claw-router, but keep using a pre-existing
# ~/.claude-router so we never orphan accounts (each account's Keychain login is
# keyed off the absolute path of its config dir — moving it would break logins).
if [[ -z "${CR_HOME:-}" ]]; then
  if [[ -d "${HOME}/.claude-router" && ! -d "${HOME}/.claw-router" ]]; then
    CR_HOME="${HOME}/.claude-router"   # legacy install — leave it in place
  else
    CR_HOME="${HOME}/.claw-router"     # fresh install
  fi
fi
CR_CONFIG="${CR_HOME}/config.json"
CR_ACCOUNTS_DIR="${CR_HOME}/accounts"
CR_LOG="${CR_HOME}/logs/route.log"

# Production Claude Code OAuth client id (public; used for token refresh).
CR_OAUTH_CLIENT_ID="9d1c250a-e61b-44d9-88ed-5944d1962f5e"
CR_TOKEN_URL="https://platform.claude.com/v1/oauth/token"
CR_USAGE_URL="https://api.anthropic.com/api/oauth/usage"
CR_OAUTH_BETA="oauth-2025-04-20"

# Paths shared (symlinked) from the user's ~/.claude into each account dir.
# skills/agents/hooks/workflows/plugins carry the user's full extension environment.
CR_SHARE_PATHS=(settings.json CLAUDE.md commands rules skills agents hooks workflows plugins)

# Source locations for sharing (override in tests via env vars).
CR_CLAUDE_HOME="${CR_CLAUDE_HOME:-$HOME/.claude}"       # dir the share paths come from
CR_CLAUDE_JSON="${CR_CLAUDE_JSON:-$HOME/.claude.json}"  # default account's config file (mcpServers source)

# --- Color palette -------------------------------------------------------
# Enabled only when stderr is a TTY and NO_COLOR is unset (https://no-color.org).
# Every name is always defined (empty when disabled) so callers never break.
if [[ -t 2 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
  C_RESET=$'\033[0m';  C_DIM=$'\033[2m';    C_BOLD=$'\033[1m'
  C_RED=$'\033[31m';   C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
  C_BLUE=$'\033[34m';  C_MAGENTA=$'\033[35m'; C_CYAN=$'\033[36m'
  C_GREY=$'\033[90m'
else
  C_RESET='' C_DIM='' C_BOLD='' C_RED='' C_GREEN='' C_YELLOW='' \
  C_BLUE='' C_MAGENTA='' C_CYAN='' C_GREY=''
fi
# Accent used for the brand mark / arrows.
C_ACCENT="$C_MAGENTA"

# --- Output --------------------------------------------------------------
# All diagnostic output goes to stderr so `cr -p` stdout stays pipeable.
cr_say()  { printf '%s\n' "$*" >&2; }
cr_warn() { printf '%scr%s %s%s\n' "$C_YELLOW" "$C_RESET" "$*" "" >&2; }
cr_die()  { printf '%scr%s %s%s\n' "$C_RED" "$C_RESET" "$*" "" >&2; exit 1; }

cr_have() { command -v "$1" >/dev/null 2>&1; }

cr_require_deps() {
  local missing=()
  local t
  for t in jq; do cr_have "$t" || missing+=("$t"); done
  if ((${#missing[@]})); then
    cr_die "missing required tools: ${missing[*]} (install them and retry)"
  fi
}

# --- Path expansion ------------------------------------------------------
# Expand a leading ~ to $HOME. Returns the path unchanged otherwise.
cr_expand() {
  local p="$1"
  case "$p" in
    "~") printf '%s' "$HOME" ;;
    "~/"*) printf '%s' "${HOME}/${p#\~/}" ;;
    *) printf '%s' "$p" ;;
  esac
}

# --- Config / registry ---------------------------------------------------
cr_default_config='{
  "selection": "round-robin",
  "accounts": [],
  "rotation": { "cursor": 0 },
  "providers": {
    "codex": { "selection": "round-robin", "rotation": { "cursor": 0 } },
    "devin": { "selection": "round-robin", "rotation": { "cursor": 0 } }
  },
  "share": { "settings.json": true, "CLAUDE.md": true, "commands": true, "rules": true }
}'

cr_ensure_home() {
  local rc=0
  mkdir -p "$CR_HOME" "$CR_ACCOUNTS_DIR" "$(dirname "$CR_LOG")"
  [[ ! -f "$CR_CONFIG" ]] || return 0
  # Look again under the lock: another first run may have created it, and added
  # an account, in the meantime.
  cr_config_lock_acquire
  if [[ ! -f "$CR_CONFIG" ]]; then printf '%s\n' "$cr_default_config" | cr_config_write || rc=1; fi
  cr_config_lock_release
  (( rc == 0 )) || cr_die "could not create $CR_CONFIG"
}

# Portable mtime in epoch seconds. GNU first: GNU `stat -f` prints other things
# before it fails, while BSD `stat -c` prints nothing.
cr_mtime() {
  stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null
}

# Is this file a usable registry? An empty file is not.
cr_config_valid() {
  jq -e 'type == "object" and (.accounts | type) == "array"' "$1" >/dev/null 2>&1
}

# Refuse to run on a damaged registry instead of reporting "no accounts".
cr_config_check() {
  [[ ! -e "$CR_CONFIG" ]] || cr_config_valid "$CR_CONFIG" \
    || cr_die "the account list is damaged: $CR_CONFIG
  Repair the JSON, or move the file away and register your accounts again. Logins are stored separately and are not affected."
}

# Read whole config to stdout.
cr_config_read() {
  if [[ -f "$CR_CONFIG" ]]; then cat "$CR_CONFIG"; else printf '%s\n' "$cr_default_config"; fi
}

# Atomically replace the config with stdin. A failed or incomplete write leaves
# the previous file in place and returns nonzero.
cr_config_write() {
  local tmp
  tmp="$(mktemp "${CR_CONFIG}.XXXXXX")" || return 1
  if cat > "$tmp" && cr_config_valid "$tmp" && mv -f "$tmp" "$CR_CONFIG"; then return 0; fi
  rm -f "$tmp"
  return 1
}

# Take a kernel lock on an open file descriptor, waiting up to <seconds>. It
# ends with its owner, so there are no stale locks to clean up. macOS has no
# `flock` command, but its perl can lock the same descriptor. (Not `shlock`: its
# stale-lock cleanup can delete a lock that somebody else just took.)
cr_flock() {  # <fd> <seconds>
  if cr_have flock; then flock -w "$2" "$1"; return; fi
  cr_have perl || cr_die "needs 'flock' or 'perl' to update accounts safely"
  perl -e 'open(my $f, ">>&=", $ARGV[0]) or exit 1; $SIG{ALRM} = sub { exit 1 }; alarm $ARGV[1]; flock($f, 2) or exit 1' "$1" "$2"
}

# Serialize read-modify-write updates of the registry, on descriptor 7.
cr_config_lock_acquire() {
  exec 7>>"${CR_CONFIG}.flock" || cr_die "could not open config lock: ${CR_CONFIG}.flock"
  cr_flock 7 10 || { exec 7>&-; cr_die "timed out waiting for config lock: ${CR_CONFIG}.flock"; }
}

cr_config_lock_release() { exec 7>&-; }

# Apply a jq program (arg 1) to the config and persist the result atomically.
# Extra args are forwarded to jq (e.g. --arg name foo).
cr_config_update() {
  local prog="$1"; shift
  local current updated rc=0
  cr_ensure_home
  cr_config_lock_acquire
  current="$(cr_config_read)"
  if ! updated="$(printf '%s' "$current" | jq "$@" "$prog")"; then
    cr_config_lock_release
    cr_die "config update failed"
  fi
  printf '%s\n' "$updated" | cr_config_write || rc=$?
  cr_config_lock_release
  (( rc == 0 )) || cr_die "could not save $CR_CONFIG (is the disk full?). Your account list is unchanged."
}

# --- Account helpers -----------------------------------------------------
# Echo the absolute config dir for an account name, or empty for the
# account that open sessions use (~/.claude). Exits nonzero if the account is unknown.
cr_account_dir() {
  local name="$1" dir
  dir="$(cr_config_read | jq -r --arg n "$name" '
    .accounts[] | select(.name==$n) | (.configDir // "null")')"
  [[ -z "$dir" ]] && return 1
  if [[ "$dir" == "null" ]]; then printf ''; return 0; fi
  cr_expand "$dir"
}

cr_account_exists() {
  cr_config_read | jq -e --arg n "$1" '.accounts | any(.name==$n)' >/dev/null 2>&1
}

# Account provider. Existing registries predate providers, so a missing value
# is always Claude. Provider names are intentionally a closed set.
cr_account_provider() {
  cr_config_read | jq -r --arg n "$1" '
    .accounts[] | select(.name==$n) | (.provider // "claude")'
}

cr_validate_provider() {
  case "${1:-}" in claude|codex|devin|cursor|gemini|antigravity|grok|opencode) return 0 ;; *) return 1 ;; esac
}

# The provider a plain `cr` uses.
cr_default_provider() { cr_config_read | jq -r '.defaultProvider // "claude"'; }

# Account names become folder names, so keep them to safe characters. Compared
# without case, because macOS folders are.
cr_check_new_name() {
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._@+-]*$ ]] \
    || cr_die "invalid account name '$1' (use letters, digits and . _ - @ +, starting with a letter or digit)"
  [[ "$1" != [Dd][Ee][Ff][Aa][Uu][Ll][Tt] ]] || cr_die "'$1' cannot be an account name. See your accounts with: cr list"
  if cr_config_read | jq -e --arg n "$1" '.accounts | any((.name | ascii_downcase) == ($n | ascii_downcase))' >/dev/null; then
    cr_die "account '$1' already exists"
  fi
}

# Provider-scoped policy / pin / cursor. Claude keeps using the legacy top-level
# fields so existing configs, scripts, and status consumers remain compatible.
cr_provider_selection() {
  local provider="${1:-claude}"
  if [[ "$provider" == "claude" ]]; then
    cr_config_read | jq -r '.selection // "round-robin"'
  else
    cr_config_read | jq -r --arg p "$provider" '.providers[$p].selection // "round-robin"'
  fi
}

cr_provider_pinned() {
  local provider="${1:-claude}"
  if [[ "$provider" == "claude" ]]; then
    cr_config_read | jq -r '.defaultAccount // empty'
  else
    cr_config_read | jq -r --arg p "$provider" '.providers[$p].defaultAccount // empty'
  fi
}

# Echo an account's kind: "subscription" (default), "backend", or "api".
cr_account_kind() {
  cr_config_read | jq -r --arg n "$1" '
    .accounts[] | select(.name==$n) | (.kind // "subscription")'
}

# List enabled *subscription-only* account names — used for usage polling.
# api accounts have no OAuth usage endpoint; backends are explicit-only.
cr_subscription_accounts() {
  local provider="${1:-${CR_PROVIDER:-claude}}"
  cr_config_read | jq -r --arg p "$provider" '.accounts[]
    | select((.provider // "claude") == $p)
    | select(.enabled != false)
    | select((.kind // "subscription") == "subscription")
    | .name'
}

# List accounts in the rotation pool: enabled subscriptions + api accounts with
# .rotate==true. Backends and explicit-only api accounts are never included.
cr_enabled_accounts() {
  cr_config_read | jq -r --arg p "${1:-${CR_PROVIDER:-claude}}" \
    "$CR_JQ"' $cfg.accounts[] | select(cr_in_rotation($p)) | .name'
}

# Keychain service under which cr stores its own backend API keys.
CR_BACKEND_KEYCHAIN_SVC="claw-router-backend"

# Store a secret in the Keychain and confirm it can be read back. Sent over
# stdin so it does not show up in the process list, the way Claude Code does it.
cr_keychain_set() {
  local svc="$1" acct="$2" secret="$3" hex got
  hex="$(printf '%s' "$secret" | od -An -v -tx1 | tr -d ' \n')"
  if (( ${#svc} + ${#acct} + ${#hex} < 3900 )); then
    printf 'add-generic-password -U -s "%s" -a "%s" -X "%s"\n' "$svc" "$acct" "$hex" \
      | security -i >/dev/null 2>&1 || return 1
  else
    # `security -i` cuts lines at 4096 bytes; longer secrets must be an argument.
    security add-generic-password -U -s "$svc" -a "$acct" -w "$secret" >/dev/null 2>&1 || return 1
  fi
  got="$(security find-generic-password -s "$svc" -a "$acct" -w 2>/dev/null)" || return 1
  [[ "$got" == "$secret" || "$got" == "$hex" ]]
}

# Read a backend account's API key from cr's keychain item (macOS) or, as a
# fallback, from a plaintext key cached in the registry. Echoes the key.
cr_backend_key() {
  local name="$1" key
  if cr_have security; then
    key="$(security find-generic-password -s "$CR_BACKEND_KEYCHAIN_SVC" -a "$name" -w 2>/dev/null)" || key=""
    [[ -n "$key" ]] && { printf '%s' "$key"; return 0; }
  fi
  key="$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.apiKey // empty')"
  [[ -n "$key" ]] && { printf '%s' "$key"; return 0; }
  return 1
}

# --- Keychain service name (mirrors Claude Code's own derivation) ---------
# No CLAUDE_CONFIG_DIR  -> "Claude Code-credentials"
# CLAUDE_CONFIG_DIR=dir -> "Claude Code-credentials-<sha256(NFC(dir))[0:8]>"
cr_keychain_service() {
  local dir="$1"  # absolute config dir, or empty for default
  if [[ -z "$dir" ]]; then
    printf 'Claude Code-credentials'
    return 0
  fi
  local nfc="$dir" hash
  # Not python3: on a Mac without developer tools that opens an install window.
  if [[ "$dir" == *[![:ascii:]]* ]]; then
    nfc="$(printf '%s' "$dir" | perl -CS -MUnicode::Normalize -0777 -ne 'print NFC($_)' 2>/dev/null)"
    [[ -n "$nfc" ]] || nfc="$dir"
  fi
  hash="$(printf '%s' "$nfc" | shasum -a 256 | cut -c1-8)"
  printf 'Claude Code-credentials-%s' "$hash"
}

# Echo "email<TAB>plan" of the login in a config dir; nonzero if signed out.
cr_claude_identity() {
  local file="${1:-$HOME}/.claude.json"
  [[ -f "$file" ]] || return 1
  jq -er '.oauthAccount | select((.emailAddress // "") != "")
    | "\(.emailAddress)\t\(.planDisplayName // .organizationType // "")"' "$file" 2>/dev/null
}

# Echo an id for that login (person and organization), to spot the same login
# in two accounts.
cr_claude_login_id() {
  jq -r '.oauthAccount // {} | [.accountUuid, .emailAddress | strings | select(. != "")][0] as $who
    | select($who != null) | "\($who)/\(.organizationUuid // "")"' \
    "${1:-$HOME}/.claude.json" 2>/dev/null || true
}

# Is there a stored credential for this config dir? Keychain on macOS, a file
# elsewhere.
cr_keychain_present() {
  local dir="$1"
  cr_have security || { [[ -s "${dir:-$HOME/.claude}/.credentials.json" ]]; return; }
  security find-generic-password -s "$(cr_keychain_service "$dir")" -a "${USER:-$(id -un)}" >/dev/null 2>&1
}

# Format an ISO-8601 reset time as a compact "2h11m" / "3d04h" delta.
cr_fmt_reset() {
  local iso="$1"
  [[ -z "$iso" || "$iso" == "null" ]] && return 0
  jq -rn --arg t "$iso" '
    def epoch: map(tonumber) as [$y, $m, $d, $h, $i, $s] | (if $m > 2 then 0 else 1 end) as $w | ($y - $w) as $y
      | (365 * $y + ($y / 4 | floor) - ($y / 100 | floor) + ($y / 400 | floor) + ((153 * ($m + 12 * $w - 3) + 2) / 5 | floor) + $d - 719469) * 86400
        + $h * 3600 + $i * 60 + $s;
    def two: tostring | if length < 2 then "0" + . else . end;
    ($t | capture("^(?<d>[0-9-]{10})[T ](?<h>[0-9:]{8})(\\.[0-9]+)?((?<s>[+-])(?<oh>[0-9]{2}):?(?<om>[0-9]{2})|Z)?$")) as $m
    | (($m.d + ":" + $m.h | [scan("[0-9]+")] | epoch)
       - (if $m.s then (($m.oh | tonumber) * 3600 + ($m.om | tonumber) * 60) * (if $m.s == "-" then -1 else 1 end) else 0 end)
       - now | floor) as $s
    | ($s / 86400 | floor) as $d | ($s % 86400 / 3600 | floor) as $h | ($s % 3600 / 60 | floor) as $n
    | if $s <= 0 then "now" elif $d > 0 then "\($d)d\($h | two)h" elif $h > 0 then "\($h)h\($n | two)m" else "\($n)m" end' 2>/dev/null || true
}

# --- Selection -----------------------------------------------------------
# One shared set of jq definitions decides what cached usage means, for
# routing, watch mode and `cr status`. Input is the whole config.
#
# Old data can prove an account is full (until that window resets), but never
# that it is free: once older than the TTL, headroom counts as unknown.
CR_JQ='. as $cfg | (now | floor) as $now | ($now | todate) as $nowIso
| ($cfg.usageTtlSeconds // 900) as $ttl | ($cfg.exhaustedAtPct // 100) as $thr
| def cr_windows: [(.usage.windows // [])[] | select((.used | type) == "number")];
  def cr_rolled_over: ((.resets // null) != null) and ((.resets | tostring)[0:19] <= $nowIso[0:19]);
  def cr_fresh: (.usage.checkedAt // null) == null or ($now - .usage.checkedAt / 1000) <= $ttl;
  def cr_full_windows($t): cr_fresh as $f
    | [cr_windows[] | select(.used >= $t and (cr_rolled_over | not) and ($f or (.resets // null) != null))];
  def cr_full($t):
    if (cr_windows | length) > 0 then (cr_full_windows($t) | length) > 0
    else cr_fresh and .usagePct != null and .usagePct >= $t end;
  def cr_used:
    if cr_fresh | not then null
    elif (cr_windows | length) > 0 then ([cr_windows[] | select(cr_rolled_over | not) | .used] | max)
    else .usagePct end;
  # The plan as it is sold. Codex reports the three Pro prices as prolite/pro/promax.
  def cr_plan: (.plan // "") as $p
    | if $p == "" or $p == "unknown" or $p == "?" then null
      elif .provider == "codex" and ($p | IN("prolite", "pro", "promax")) then {prolite:"Pro 100", pro:"Pro 200", promax:"Pro 500"}[$p]
      else $p | ltrimstr("claude_") | gsub("_"; " ") | (.[:1] | ascii_upcase) + .[1:] end;
  def cr_in_rotation($p): (.provider // "claude") == $p and .enabled != false
    and ((.kind // "subscription") == "subscription" or (.kind == "api" and .rotate == true));
  def cr_available($p): cr_in_rotation($p) and .loginExpired != true and (cr_full($thr) | not);
  # Usage plus 2 points per launch since the last poll, so a burst of launches
  # spreads out. Unknown ranks as half full; a metered API key ranks last.
  # ponytail: fixed guess per launch, tune if bursts still pile up.
  def cr_rank: (cr_used // (if .kind == "api" then 100 else 50 end)) + 2 * ([.launches // 0, 10] | min);
  def cr_pick($p; $policy; $rand):
    ($cfg | if $p == "claude" then .rotation.cursor else .providers[$p].rotation.cursor end // 0) as $cursor
    | [$cfg.accounts[] | select(cr_in_rotation($p))] as $all
    | [$all[] | select(.loginExpired != true)] as $signedIn
    | [$signedIn[] | select(cr_full($thr) | not)] as $free
    | if ($free | length) > 0 then ($free | length) as $n
        | {n: $n, idx: ($cursor % $n)} + (
          if $policy == "round-robin" then {name: $free[$cursor % $n].name}
          elif $policy == "random" then {name: $free[$rand % $n].name}
          elif $policy == "lru" then {name: ($free | sort_by(.lastUsed // 0) | .[0].name)}
          else {name: ($free | sort_by([cr_rank, .lastUsed // 0]) | .[0].name)} end)
      elif ($signedIn | length) > 0 then
        ([$signedIn[] | {name, frees: ([cr_full_windows($thr)[].resets // empty] | max)}]
          | sort_by(.frees // "9") | .[0]) + {state: "full"}
      elif ($all | length) > 0 then {name: ($all | sort_by(.lastUsed // 0) | .[0].name), state: "signed-out"}
      else {name: null} end;'

# Signed-in accounts in the rotation pool that are not at their limit. Unknown
# usage counts as available.
cr_available_accounts() {
  cr_config_read | jq -r --arg p "${1:-${CR_PROVIDER:-claude}}" \
    "$CR_JQ"' $cfg.accounts[] | select(cr_available($p)) | .name'
}

# What the policy would choose now, without recording anything.
cr_peek() {
  cr_config_read | jq -r --arg policy "$1" --arg p "${2:-${CR_PROVIDER:-claude}}" --argjson rand "$RANDOM" \
    "$CR_JQ"' cr_pick($p; $policy; $rand).name // empty'
}
cr_select_lru()         { cr_peek lru "${1:-}"; }
cr_select_random()      { cr_peek random "${1:-}"; }
cr_select_usage_aware() { cr_peek usage-aware "${1:-}"; }
cr_select_round_robin() { cr_select round-robin "${1:-}"; }

# Choose an account and record the choice under one lock, so launches started
# at the same moment see each other. Echoes the account; explains on stderr
# when every account is full or signed out.
cr_select() {
  local policy="$1" provider="${2:-${CR_PROVIDER:-claude}}" out name
  case "$policy" in round-robin|lru|random|usage-aware) ;; *) return 2 ;; esac
  cr_ensure_home
  cr_config_lock_acquire
  out="$(cr_config_read | jq -c --arg policy "$policy" --arg p "$provider" --argjson rand "$RANDOM" "$CR_JQ"'
    cr_pick($p; $policy; $rand) as $r
    | ([$cfg.accounts[].lastUsed // 0] | max // 0) as $last
    | {pick: $r, config: ($cfg
        | (.accounts[] | select(.name == $r.name)) |= (
            .lastUsed = ([$now * 1000, $last + 1] | max) | .launches = (.launches // 0) + 1)
        | if $policy != "round-robin" or $r.n == null then .
          elif $p == "claude" then .rotation.cursor = (($r.idx + 1) % $r.n)
          else .providers[$p].rotation.cursor = (($r.idx + 1) % $r.n) end)}')" || out=""
  name="$(jq -r '.pick.name // empty' <<<"$out")"
  if [[ -n "$name" ]]; then
    jq '.config' <<<"$out" | cr_config_write || cr_warn "could not record this launch in $CR_CONFIG"
  fi
  cr_config_lock_release
  [[ -n "$name" ]] || return 1
  case "$(jq -r '.pick.state // empty' <<<"$out")" in
    full)
      local frees; frees="$(cr_fmt_reset "$(jq -r '.pick.frees // empty' <<<"$out")")"
      cr_warn "every $provider account is at its limit; using '$name'${frees:+, which frees up first (in $frees)}" ;;
    signed-out)
      cr_warn "every $provider account needs a new login; run: cr login $name" ;;
  esac
  printf '%s' "$name"
}

# Record a launch on a named account. A failure must not stop the launch.
cr_mark_used() {
  ( cr_config_update '(.accounts[] | select(.name==$n)) |= (.lastUsed = ($t|tonumber) | .launches = (.launches // 0) + 1)' \
    --arg n "$1" --arg t "$(( $(date +%s) * 1000 ))" ) || true
}

# --- Sharing helpers --------------------------------------------------------

# cr_link_shared_paths <account_dir>
# Idempotent: symlink every CR_SHARE_PATHS entry from CR_CLAUDE_HOME into
# <account_dir>. If a real file/dir occupies the destination it is backed up as
# <name>.bak.<epoch>[.<counter>] before the symlink is created. Only rm a stale
# symlink — never rm a real path. Skips any source that doesn't exist (no dangling
# links). Reports linked/backed-up counts via cr_say.
cr_link_shared_paths() {
  local account_dir="$1"
  local p src dst linked=0 backed=0 ts counter bak

  ts="$(date +%s)"

  for p in "${CR_SHARE_PATHS[@]}"; do
    src="${CR_CLAUDE_HOME}/${p}"

    # Skip entirely if the source doesn't exist — don't create a dangling link.
    if [[ ! -e "$src" ]]; then
      # If a stale symlink already points at this missing source, remove it.
      dst="${account_dir}/${p}"
      if [[ -L "$dst" && "$(readlink "$dst")" == "$src" ]]; then
        rm -f "$dst" || cr_warn "could not remove stale symlink: $dst"
      fi
      continue
    fi

    dst="${account_dir}/${p}"

    # Already correct — skip (idempotent).
    if [[ -L "$dst" && "$(readlink "$dst")" == "$src" ]]; then
      continue
    fi

    # Something exists at dst that is NOT the right symlink.
    if [[ -e "$dst" || -L "$dst" ]]; then
      if [[ -L "$dst" ]]; then
        # Stale symlink pointing somewhere else — safe to remove.
        rm -f "$dst" || { cr_warn "could not remove stale symlink: $dst"; continue; }
      else
        # Real file or directory — back it up, never rm.
        bak="${dst}.bak.${ts}"
        counter=1
        while [[ -e "$bak" ]]; do
          bak="${dst}.bak.${ts}.${counter}"
          counter=$(( counter + 1 ))
        done
        if mv "$dst" "$bak"; then
          cr_say "  backed up: ${p} → $(basename "$bak")"
          backed=$(( backed + 1 ))
        else
          cr_warn "could not back up $dst — skipping $p"
          continue
        fi
      fi
    fi

    if ln -s "$src" "$dst" 2>/dev/null; then
      linked=$(( linked + 1 ))
    else
      cr_warn "could not symlink $p into $(basename "$account_dir")"
    fi
  done

  local backed_note=""; [[ "$backed" -gt 0 ]] && backed_note=", backed up ${backed}"
  cr_say "  shared: linked ${linked} path(s)${backed_note} in $(basename "$account_dir")"
}

# cr_merge_account_mcp <account_name>
# Surgically merges .mcpServers from CR_CLAUDE_JSON into the account's .claude.json,
# with the shared source winning on key conflicts. Identity (oauthAccount) and all
# other keys are untouched. Atomic: writes to a temp file in the same dir, validates
# JSON, then mv -f. Safe to call multiple times (idempotent merge).
cr_merge_account_mcp() {
  local name="$1"
  local dir acct_json src tmp n

  dir="$(cr_account_dir "$name" 2>/dev/null || true)"

  # Skip the null-configDir (default) account — it IS the source.
  if [[ -z "$dir" ]]; then return 0; fi

  # Skip backends — they have no .claude.json of their own.
  local kind; kind="$(cr_account_kind "$name" 2>/dev/null || true)"
  if [[ "$kind" == "backend" ]]; then return 0; fi

  acct_json="${dir}/.claude.json"
  if [[ ! -f "$acct_json" ]]; then return 0; fi

  # Read shared mcpServers from the source config.
  src="$(jq -c '.mcpServers // {}' "$CR_CLAUDE_JSON" 2>/dev/null || echo '{}')"
  if [[ -z "$src" || "$src" == '{}' ]]; then return 0; fi

  n="$(printf '%s' "$src" | jq 'keys|length' 2>/dev/null || echo 0)"

  # Merge: account-only servers preserved, source wins on conflicts.
  tmp="$(mktemp "${acct_json}.XXXXXX")" || { cr_warn "mktemp failed for $name mcp merge"; return 1; }
  if jq --slurpfile shared "$CR_CLAUDE_JSON" '.mcpServers = ((.mcpServers // {}) + $shared[0].mcpServers)' \
       "$acct_json" > "$tmp" 2>/dev/null; then
    if jq empty "$tmp" 2>/dev/null; then
      mv -f "$tmp" "$acct_json" || { cr_warn "could not replace $acct_json after mcp merge"; rm -f "$tmp"; return 1; }
      cr_say "  merged ${n} mcp server(s) into '${name}' (source wins on conflicts; identity preserved)"
    else
      cr_warn "mcp merge produced invalid JSON for '$name' — leaving .claude.json untouched"
      rm -f "$tmp"
    fi
  else
    cr_warn "jq failed merging mcp servers for '$name' — leaving .claude.json untouched"
    rm -f "$tmp"
  fi
}

# cr_relink_account <name>
# Run cr_link_shared_paths + cr_merge_account_mcp for a single account.
# Skips the null-configDir default account and backends with a friendly note.
cr_relink_account() {
  local name="$1"
  local dir kind

  dir="$(cr_account_dir "$name" 2>/dev/null || true)"
  kind="$(cr_account_kind "$name" 2>/dev/null || true)"

  if [[ -z "$dir" ]]; then
    cr_say "  skip '$name': it uses ~/.claude itself"
    return 0
  fi
  if [[ "$kind" == "backend" ]]; then
    cr_say "  skip '$name': backend accounts have no config dir to share into"
    return 0
  fi

  cr_say "relink '$name' (${dir}):"
  cr_link_shared_paths "$dir"
  cr_merge_account_mcp "$name"
}
