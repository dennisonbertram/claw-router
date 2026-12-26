#!/usr/bin/env bash
# Cursor, Gemini, Grok and OpenCode. Requires lib/common.sh and
# providers/devin.sh. These report who is signed in, but no usage limits.
#
# The tool's own login is one account. More accounts are:
#   Grok, OpenCode   another login, in a folder that shares everything else
#   Cursor, Gemini   an API key (they have only one place for a login)
CR_TOOLS="cursor gemini grok opencode"

cr_is_tool() { case "${1:-}" in cursor|gemini|grok|opencode) return 0 ;; *) return 1 ;; esac; }

cr_tool_label() {
  case "$1" in cursor) printf Cursor ;; gemini) printf Gemini ;; grok) printf Grok ;; *) printf OpenCode ;; esac
}

cr_find_tool() {
  local bin="$1" d IFS=:
  [[ "$bin" != cursor ]] || bin=cursor-agent
  # Their installers use these folders, which the background refresh lacks.
  for d in $PATH "$HOME/.local/bin" "$HOME/.grok/bin" "$HOME/.opencode/bin"; do
    if [[ -x "$d/$bin" ]]; then printf '%s' "$d/$bin"; return 0; fi
  done
  return 1
}

# The user's own Grok folder, also inside a session that `cr` started.
cr_grok_base() { printf '%s' "${CR_GROK_BASE:-${GROK_HOME:-$HOME/.grok}}"; }

# Link everything but the login into an account's folder.
cr_tool_share() {  # <tool> <dir>
  local dir="$2" base p
  [[ -n "$dir" ]] || return 0
  if [[ "$1" == opencode ]]; then cr_devin_share "$dir" opencode auth.json; return; fi
  [[ "$1" == grok ]] || return 0
  base="$(cr_grok_base)"
  [[ ! -L "$dir" && ! -L "$dir/auth.json" ]] || return 1
  mkdir -p "$dir" "$base/sessions" && chmod 700 "$dir" || return 1
  for p in "$base"/*; do
    # The leader is a background process that has the main login.
    case "${p##*/}" in auth.json*|leader*|active_sessions*|*.lock) continue ;; esac
    [[ -e "$p" ]] || continue
    [[ -e "$dir/${p##*/}" || -L "$dir/${p##*/}" ]] || ln -s "$p" "$dir/${p##*/}" || return 1
  done
}

# Run a tool as one account; replaces this (sub)shell. Without a folder or key
# it runs exactly as it would without cr.
cr_tool_run() {  # <tool> <dir> <api key> [args…]
  local tool="$1" dir="$2" key="$3" bin base; shift 3
  bin="$(cr_find_tool "$tool")" || cr_die "could not find $(cr_tool_label "$tool") on this computer"
  cr_tool_share "$tool" "$dir" || cr_die "could not prepare $dir"
  case "$tool" in
    cursor) [[ -z "$key" ]] || { unset CURSOR_AUTH_TOKEN; export CURSOR_API_KEY="$key"; } ;;
    gemini)
      if [[ -n "$key" ]]; then
        [[ "$(cr_gemini_auth)" == gemini-api-key ]] \
          || cr_die "Gemini is not set to use an API key. Run gemini, type /auth and choose 'Use Gemini API key' first"
        unset GOOGLE_API_KEY; export GEMINI_API_KEY="$key"
      fi ;;
    grok)
      base="$(cr_grok_base)"
      export CR_GROK_BASE="$base" GROK_HOME="${dir:-$base}"
      [[ -z "$dir" ]] || unset GROK_AUTH GROK_AUTH_PATH XAI_API_KEY GROK_CODE_XAI_API_KEY
      [[ -z "$key" ]] || export XAI_API_KEY="$key" ;;
    opencode)
      [[ -z "$dir" ]] || unset OPENCODE_AUTH_CONTENT
      base="$(cr_devin_base)"; export CR_DEVIN_BASE="$base" XDG_DATA_HOME="${dir:-$base}" ;;
  esac
  exec "$bin" "$@"
}

cr_gemini_auth() { jq -r '.security.auth.selectedType // empty' "$HOME/.gemini/settings.json" 2>/dev/null; }

# 0: holds a login, 3: does not, 1: cannot be read.
cr_tool_login_file() {
  [[ -s "$1" ]] || return 3
  case "$(jq -r 'if type == "object" then length else "bad" end' "$1" 2>/dev/null)" in 0) return 3 ;; ""|bad) return 1 ;; esac
}

# Who is signed in, shaped like the other providers' usage but without limits.
# Returns 3 when nobody is.
cr_fetch_tool_usage_raw() {  # <tool> <dir>
  local bin out file
  case "$1" in
    cursor)
      bin="$(cr_find_tool cursor)" || return 1
      out="$(perl -e 'alarm 20; exec @ARGV' "$bin" about --format json </dev/null 2>/dev/null)" || return 1
      jq -e 'has("userEmail")' <<<"$out" >/dev/null 2>&1 || return 1
      jq -ce 'select(.userEmail != null) | {email: .userEmail, planType: .subscriptionTier}' <<<"$out" || return 3 ;;
    gemini)
      case "$(cr_gemini_auth)" in
        "") return 3 ;;
        gemini-api-key) printf '{"planType":"API key"}' ;;
        oauth-personal) jq -c '{email: .active, planType: "Google login"}' "$HOME/.gemini/google_accounts.json" 2>/dev/null \
          || printf '{"planType":"Google login"}' ;;
        *) printf '{"planType":"Google Cloud"}' ;;
      esac ;;
    grok)
      file="${2:-$(cr_grok_base)}/auth.json"
      cr_tool_login_file "$file" || return
      jq -c '{email: ([.. | objects | .email? | strings][0])}' "$file" ;;
    opencode)
      file="${2:-$(cr_devin_base)}/opencode/auth.json"
      cr_tool_login_file "$file" || return
      # Only the names of the services, never their keys.
      jq -c '{planType: (keys | map((.[:1] | ascii_upcase) + .[1:]) | join(", "))}' "$file" ;;
  esac
}

# Register the login a tool already has, once; `cr remove` stays removed.
cr_tool_adopt() {  # <tool> [name]
  local tool="$1" name
  [[ -z "${CR_NO_ADOPT:-}" ]] || return 0
  cr_config_read | jq -e --arg p "$tool" '.providers[$p].adopted == true' >/dev/null && return 0
  cr_fetch_tool_usage_raw "$tool" "" >/dev/null 2>&1 || return 0
  for name in ${2:+"$2"} "$tool" "$tool-default" "$tool-$(date +%s)"; do
    ! ( cr_check_new_name "$name" ) 2>/dev/null || break
  done
  cr_config_update "$CR_JQ_NAME_FREE"' .providers[$p].adopted = true
    | if any(.accounts[]; .provider == $p and .configDir == null and .kind == "subscription") then . else .accounts += [{
        name:$n, provider:$p, kind:"subscription", configDir:null,
        email:null, plan:"unknown", lastUsed:0, enabled:true, usagePct:null }] end' --arg n "$name" --arg p "$tool"
  CR_POLL_QUIET=1 cr_poll_usage "$name" >/dev/null 2>&1 || true
}

# The tool's own sign-in or sign-out, for one account.
cr_tool_auth() {  # <tool> <dir> <login|logout>
  case "$1" in
    gemini) cr_die "Gemini signs in and out in its own window: run gemini, then type /auth" ;;
    opencode) ( cr_tool_run "$1" "$2" "" auth "$3" ) ;;
    *) ( cr_tool_run "$1" "$2" "" "$3" ) ;;
  esac
}

# A folder that nothing used before: an old one could still hold a login.
cr_tool_new_dir() {
  local dir; dir="$(cr_new_account_dir "$1")"
  [[ ! -e "$dir" && ! -L "$dir" ]] || dir="$dir-$(date +%s)-$$"
  mkdir "$dir" && printf '%s' "$dir"
}

cr_cmd_add_tool() {  # [name]
  local tool="$CR_PROVIDER" name="$1" label dir raw email n rc=0
  label="$(cr_tool_label "$tool")"
  cr_ensure_home
  [[ -z "$name" ]] || cr_check_new_name "$name"
  # The first login is the tool's own, so that it works without cr as well.
  cr_fetch_tool_usage_raw "$tool" "" >/dev/null || rc=$?
  (( rc == 0 || rc == 3 )) || cr_die "could not check who is signed in to $label, so nothing was changed. Try again"
  if (( rc == 3 )); then
    cr_say "Signing in to ${label}…"
    cr_tool_auth "$tool" "" login && cr_fetch_tool_usage_raw "$tool" "" >/dev/null \
      || cr_die "login did not finish, so nothing was added. Try again: cr --provider $tool login"
    n="$(cr_config_read | jq -r --arg p "$tool" '[.accounts[] | select(.provider == $p and .kind == "subscription" and .configDir == null) | .name][0] // empty')"
    if [[ -n "$n" ]]; then CR_POLL_QUIET=1 cr_poll_usage "$n" >/dev/null || true; cr_say "'$n' is signed in again."; return; fi
    cr_config_update '.providers[$p] |= del(.adopted)' --arg p "$tool"
    CR_NO_ADOPT="" cr_tool_adopt "$tool" "$name"
    cr_say "Added your $label login."
    return
  fi
  case "$tool" in cursor|gemini)
    cr_die "$label keeps one login at a time, and it is already signed in. Add another account with an API key: cr --provider $tool add-api <name>" ;;
  esac
  dir="$(cr_tool_new_dir "${name:-login-$(date +%s)-$$}")" || cr_die "could not create a folder for it"
  cr_say "Signing in to another $label account…"
  if ! cr_tool_auth "$tool" "$dir" login || ! raw="$(cr_fetch_tool_usage_raw "$tool" "$dir")"; then
    rm -rf "$dir"          # made above, holds only links and this login
    cr_die "login did not finish, so nothing was added. Try again: cr --provider $tool login"
  fi
  email="$(jq -r '.email // empty' <<<"$raw")"
  if [[ -z "$name" && -n "$email" ]]; then name="$(cr_name_for_login "$email" "$tool" "$(basename "$dir")")"; fi
  for ((n=2; ; n++)); do [[ -z "$name" ]] || break; ( cr_check_new_name "$tool-$n" ) 2>/dev/null && name="$tool-$n"; done
  cr_config_update "$CR_JQ_NAME_FREE"' .accounts += [{
      name:$n, provider:$p, kind:"subscription", configDir:$d, email:$e,
      plan:"unknown", lastUsed:0, enabled:true, usagePct:null }]' \
    --arg n "$name" --arg p "$tool" --arg d "$dir" --arg e "$email"
  CR_POLL_QUIET=1 cr_poll_usage "$name" >/dev/null || true
  cr_say "Added $label account '$name'."
}

# An account that signs in with an API key: explicit-only unless --rotate.
cr_cmd_add_tool_api() {
  local tool="$CR_PROVIDER" name="${1:-}" rotate=false key="" stored=config dir="" var; shift || true
  case "$tool" in cursor) var=CURSOR_API_KEY ;; gemini) var=GEMINI_API_KEY ;; grok) var=XAI_API_KEY ;;
    *) cr_die "OpenCode keeps API keys itself. Add an account with: cr --provider opencode login" ;; esac
  [[ -n "$name" ]] || cr_die "usage: cr --provider $tool add-api <name> [--from-env] [--rotate]"
  cr_ensure_home; cr_check_new_name "$name"
  while (($#)); do
    case "$1" in
      --rotate) rotate=true ;;
      --from-env) key="${!var:-}"; [[ -n "$key" ]] || cr_die "$var is not set" ;;
      *) cr_die "add-api: unknown flag '$1'" ;;
    esac
    shift
  done
  if [[ -z "$key" ]]; then
    printf 'Enter %s API key for "%s" (input hidden): ' "$(cr_tool_label "$tool")" "$name" >&2
    read -rs key || true; printf '\n' >&2
    [[ -n "$key" ]] || cr_die "no key entered"
    cr_check_new_name "$name"                  # may be taken since; its key is stored by name
  fi
  # Grok prefers a login over a key, so the key needs a folder without one.
  if [[ "$tool" == grok ]]; then dir="$(cr_tool_new_dir "$name")" || cr_die "could not create a folder for it"; cr_tool_share grok "$dir" || cr_die "could not prepare $dir"; fi
  if cr_have security; then
    cr_keychain_set "$CR_BACKEND_KEYCHAIN_SVC" "$name" "$key" || cr_die "failed to store key in keychain"
    stored=keychain
  fi
  CR_KEY="$key" cr_config_update "$CR_JQ_NAME_FREE"' .accounts += [{
      name:$n, provider:$p, kind:"api", configDir:(if $d == "" then null else $d end),
      email:null, plan:"API key", lastUsed:0, enabled:true, usagePct:null, rotate:($r == "true"),
      apiKey:(if $s == "config" then env.CR_KEY else null end) }]' \
    --arg n "$name" --arg p "$tool" --arg d "$dir" --arg r "$rotate" --arg s "$stored"
  cr_say "Added $(cr_tool_label "$tool") account '$name'. Use it with: cr @$name"
  [[ "$rotate" == true ]] || cr_say "It is never picked by itself; allow that with: cr rotate $name on"
}
