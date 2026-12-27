#!/usr/bin/env bash
# cr — Claw Router 🦞. Route isolated Claude Code or OpenAI Codex accounts.
#
#   cr [claude args...]          route per policy, then exec claude
#   cr --account <name> [...]    force an account
#   cr @<name> [...]             shorthand for --account <name>
#   Router flags come first; everything from the first other argument on belongs
#   to claude/codex and is passed through unchanged.
#
# Management subcommands (NOT passed to claude):
#   cr add <name>      cr login <name>   cr logout <name>   cr remove <name>
#   cr list|accounts   cr use <name>     cr policy <p>      cr usage [name]
#   cr status          cr doctor [name]  cr help
set -euo pipefail

# Resolve our own dir so we can source lib/ regardless of symlink/cwd.
_cr_self="${BASH_SOURCE[0]}"
while [[ -h "$_cr_self" ]]; do
  _cr_dir="$(cd -P "$(dirname "$_cr_self")" >/dev/null 2>&1 && pwd)"
  _cr_self="$(readlink "$_cr_self")"; [[ "$_cr_self" != /* ]] && _cr_self="$_cr_dir/$_cr_self"
done
CR_DIR="$(cd -P "$(dirname "$_cr_self")" >/dev/null 2>&1 && pwd)"
# shellcheck source=lib/common.sh
source "${CR_DIR}/lib/common.sh"
# shellcheck source=lib/usage.sh
source "${CR_DIR}/lib/usage.sh"
# shellcheck source=lib/sessions.sh
source "${CR_DIR}/lib/sessions.sh"
# shellcheck source=lib/watch.sh
source "${CR_DIR}/lib/watch.sh"
# shellcheck source=lib/switch.sh
source "${CR_DIR}/lib/switch.sh"
# shellcheck source=lib/cloud.sh
source "${CR_DIR}/lib/cloud.sh"
# shellcheck source=lib/team.sh
source "${CR_DIR}/lib/team.sh"
# shellcheck source=providers/codex.sh
source "${CR_DIR}/providers/codex.sh"
# shellcheck source=providers/devin.sh
source "${CR_DIR}/providers/devin.sh"
# shellcheck source=providers/tools.sh
source "${CR_DIR}/providers/tools.sh"

# Point claude at one account's config dir and remove everything inherited that
# would replace its login or send that login to another server. A model name is
# dropped only together with a foreign endpoint, where it names that endpoint's
# model.
cr_claude_env() {
  if [[ -n "${ANTHROPIC_BASE_URL:-}" ]]; then
    cr_warn "ignoring ANTHROPIC_BASE_URL (${ANTHROPIC_BASE_URL}) from this shell"
    unset ANTHROPIC_BASE_URL ANTHROPIC_MODEL
  fi
  unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN
  if [[ -n "$1" ]]; then export CLAUDE_CONFIG_DIR="$1"; else unset CLAUDE_CONFIG_DIR; fi
}

# ------------------------------------------------------------------------
# Launch hot path
# ------------------------------------------------------------------------

# Find the real `claude`, skipping any that is `cr` itself under another name.
cr_find_claude() {
  local d IFS=:
  for d in $PATH; do
    if [[ -x "$d/claude" && ! "$d/claude" -ef "$CR_DIR/cr" ]]; then printf '%s' "$d/claude"; return 0; fi
  done
  return 1
}

# Build the exec command for launching Claude Code, honoring sandbox mode.
# Sets the array CR_EXEC to the argv prefix; the caller appends claude args.
# In sandbox mode we run through `cco` (https://github.com/nikvdp/cco), which
# reads CLAUDE_CONFIG_DIR for both config and Keychain naming and forwards args
# after `--` straight to claude — so cr's per-account env carries into the box.
CR_EXEC=()
cr_build_exec() {
  CR_EXEC=()
  if [[ "${CR_PROVIDER:-claude}" == "codex" ]]; then
    local codex; codex="$(cr_find_codex)" || cr_die "could not find 'codex' on PATH"
    CR_EXEC=("$codex")
    return 0
  fi
  if [[ "${CR_SANDBOX:-0}" == 1 ]]; then
    local cco; cco="$(command -v cco 2>/dev/null || true)"
    if [[ -z "$cco" ]]; then
      cr_die "--sandbox needs 'cco' (not found). Install it:
    curl -fsSL https://raw.githubusercontent.com/nikvdp/cco/master/install.sh | bash
  then re-run, or drop --sandbox. See: https://github.com/nikvdp/cco"
    fi
    # `cco -- <claude args>` forces passthrough (cco's own -p is --packages).
    CR_EXEC=("$cco" "--")
  else
    local claude; claude="$(cr_find_claude)" || cr_die "could not find 'claude' on PATH"
    CR_EXEC=("$claude")
  fi
}

cr_launch() {
  local forced="$1"; shift
  cr_ensure_home

  local provider="${CR_PROVIDER:-claude}" policy account=""
  policy="$(cr_provider_selection "$provider")"

  # A conversation stays with the account that has it, as long as that account
  # can be used: `cr -c` / `cr -r <id>` continue where they left off.
  local sid="" owner="" rkind="" at="" how="" n
  if [[ "$provider" == "claude" ]]; then
    rkind="$(cr_args_resume_kind "$@" || true)"
    case "$rkind" in
      "resume "*) sid="${rkind#resume }"; owner="$(cr_account_owning_session "$sid" || true)" ;;
      continue)
        if [[ -z "$forced" ]]; then
          owner="$(cr_latest_session || true)"
          sid="${owner#*$'\t'}"; owner="${owner%%$'\t'*}"
        fi ;;
    esac
  elif [[ "$provider" == "codex" ]]; then
    IFS=$'\t' read -r owner sid at how <<<"$(cr_codex_resume_account "$@" || true)"
  fi

  if [[ -n "$forced" ]]; then
    cr_account_exists "$forced" || cr_die "unknown account: $forced (try: cr list)"
    local actual_provider; actual_provider="$(cr_account_provider "$forced")"
    if [[ "$actual_provider" != "$provider" ]]; then
      cr_die "account '$forced' belongs to provider '$actual_provider', not '$provider'"
    fi
    account="$forced"
  else
    n="$(cr_enabled_accounts "$provider" | grep -c . || true)"
    if [[ "$n" -eq 0 ]]; then
      # No subscriptions to rotate. If a backend exists, name it in the hint.
      local be; be="$(cr_config_read | jq -r '[.accounts[]|select((.kind//"subscription")=="backend")][0].name // empty')"
      [[ -n "$be" ]] && cr_die "no subscription accounts to route. Use a backend explicitly: cr @$be ...  (or add one: cr add <name>)"
      cr_die "no $provider accounts to route. Run: cr --provider $provider login  (paused accounts: cr enable <name>)"
    fi
    # Keep usage fresh enough that "skip full accounts" actually works.
    [[ "$n" -gt 1 ]] && cr_refresh_usage_if_stale "$provider"
    if [[ "$provider" == "codex" ]]; then
      account="$owner"
      # At its limit, the conversation goes on with another subscription. A
      # list to choose from shows that account's own ones.
      if [[ -n "$owner" && "$(cr_account_kind "$owner")" == "subscription" && "$how" != pick ]] \
        && ! cr_available_accounts codex | grep -qxF -- "$owner"; then
        account="$(cr_config_read | jq -r "$CR_JQ"' [$cfg.accounts[] | select(cr_available("codex") and (.kind // "subscription") == "subscription")]
          | sort_by([cr_rank, .lastUsed // 0]) | .[0].name // empty')"
        [[ -n "$account" ]] || account="$owner"
      fi
    elif [[ -n "$owner" ]]; then
      # It may be in another folder of the account.
      account="$(cr_config_read | jq -r --arg o "$owner" '[.accounts[] | select(.name == $o or any(.spareDirs[]?; . == $o)) | .name][0] // empty')"
      cr_available_accounts "$provider" | grep -qxF -- "$account" || account=""
    fi
    if [[ -n "$account" ]]; then policy="has this conversation"
    else account="$(cr_select "$policy" "$provider")" || cr_die "selection failed for policy '$policy'"; fi
  fi
  [[ -n "$forced" || "$policy" == "has this conversation" ]] && cr_mark_used "$account"

  # Continuing somewhere else than where the conversation lives: share it first.
  if [[ "$provider" == "codex" ]]; then
    if [[ -n "$owner" && "$owner" != "$account" && "$(cr_account_kind "$account")" == "subscription" && "$(cr_account_kind "$owner")" == "subscription" ]] \
      && [[ -z "$forced" || "$how" == id ]]; then
      if ! cr_codex_link_session "$sid" "$owner" "$account"; then
        [[ -z "$forced" ]] || cr_die "could not share conversation ${sid:0:8}… of '$owner' with '$account'"
        account="$owner"
      elif [[ -z "$forced" ]]; then cr_say "'$owner' has no room now, so this conversation continues on '$account'."; fi
      # "The latest" means another one there, so name it.
      if [[ "$how" == last && "$account" != "$owner" ]]; then
        local w n=0 plain=0; local -a words; words=()
        for w in "$@"; do
          n=$((n+1)); [[ "$w" != -- ]] || plain=1
          if (( n > at && ! plain )) && [[ "$w" == --last ]]; then continue; fi
          words+=("$w")
          (( n != at )) || words+=("$sid")
        done
        set -- "${words[@]}"
      fi
    fi
  elif [[ -n "$owner" && "$owner" != "$account" && "$(cr_account_kind "$account")" != "backend" ]]; then
    local linked=0; cr_link_session "$sid" "$account" || linked=$?
    # Never go on without it: a bare -c would continue some other conversation.
    (( linked != 1 )) || cr_die "could not share conversation ${sid:0:8}… (in $(cr_session_base "$owner")) with '$account'"
    cr_say "${C_DIM}resume → linked session ${sid:0:8}… into '${account}'${C_RESET}"
    local a print=0; local -a args; args=()
    for a in "$@"; do
      case "$a" in
        -c|--continue) if [[ "$rkind" == "continue" ]]; then args+=(--resume "$sid"); continue; fi ;;
        -p|--print) print=1 ;;
      esac
      args+=("$a")
    done
    # Non-interactive claude refuses a conversation from another account
    # unless told otherwise (2.1.341+).
    if (( print )); then
      local claude; claude="$(cr_find_claude || true)"
      if [[ -n "$claude" ]] && "$claude" --help 2>/dev/null </dev/null | grep -q -- '--allow-account-switch'; then
        args=(--allow-account-switch "${args[@]}")
      fi
    fi
    set -- "${args[@]}"
  fi

  local kind; kind="$(cr_account_kind "$account")"

  if [[ "$provider" == "devin" ]] || cr_is_tool "$provider"; then
    [[ "${CR_WATCH:-0}" != 1 ]] || cr_warn "watch: $provider session handoff is not supported yet — launching normally"
    local ident; ident="$(cr_config_read | jq -r --arg n "$account" "$CR_JQ"' $cfg.accounts[]|select(.name==$n)|[.email, (cr_plan | if . then "(\(.))" else null end)] | map(strings | select(. != "")) | join(" ")')"
    printf '%s◆%s %s%s%s %s%s%s %s%s%s\n' "$C_ACCENT" "$C_RESET" "$C_BOLD" "$account" "$C_RESET" \
      "$C_GREY" "$ident" "$C_RESET" "$C_DIM" "· $([[ -n "$forced" ]] && echo forced || echo "$policy") · $provider" "$C_RESET" >&2
    printf '%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$account" "$provider" >> "$CR_LOG" 2>/dev/null || true
    [[ "$provider" != devin ]] || cr_devin_run "$(cr_account_dir "$account")" "$@"
    local key=""
    [[ "$kind" != api ]] || key="$(cr_backend_key "$account")" || cr_die "no API key for '$account' (cr remove $account, then add it again)"
    cr_tool_run "$provider" "$(cr_account_dir "$account")" "$key" "$@"
  fi

  if [[ "$provider" == "codex" ]]; then
    cr_launch_codex "$account" "$forced" "$policy" "$@"
    return
  fi

  if [[ "$kind" == "backend" ]]; then
    if [[ "${CR_WATCH:-0}" == 1 ]]; then
      cr_warn "watch: backends have no usage data — running without watch"
    fi
    cr_launch_backend "$account" "$forced" "$@"
    return
  fi

  if [[ "$kind" == "api" ]]; then
    if [[ "${CR_WATCH:-0}" == 1 ]]; then
      cr_warn "watch: api-key accounts have no usage windows — running without watch"
    fi
    cr_launch_api "$account" "$forced" "$@"
    return
  fi

  # --- subscription account ------------------------------------------------
  local dir; dir="$(cr_account_dir "$account")" || cr_die "cannot resolve dir for '$account'"

  # Identity for the banner (cached; no network).
  local email plan
  email="$(cr_config_read | jq -r --arg n "$account" '.accounts[]|select(.name==$n)|.email // "?"')"
  plan="$(cr_config_read | jq -r --arg n "$account" "$CR_JQ"' $cfg.accounts[]|select(.name==$n)|cr_plan // "?"')"

  cr_claude_env "$dir"

  printf '%s◆%s %s%s%s %s%s%s %s(%s)%s %s%s%s\n' \
    "$C_ACCENT" "$C_RESET" "$C_BOLD" "$account" "$C_RESET" \
    "$C_GREY" "$email" "$C_RESET" \
    "$C_GREY" "$plan" "$C_RESET" \
    "$C_DIM" "$([[ -n "$forced" ]] && echo "· forced" || echo "· $policy")" "$C_RESET" >&2
  printf '%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$account" "${dir:-~/.claude}" >> "$CR_LOG" 2>/dev/null || true

  # --- watch mode bypasses -------------------------------------------------
  if [[ "${CR_WATCH:-0}" == 1 ]]; then
    # -p/--print is one-shot; no session to watch.
    local _warg
    for _warg in "$@"; do
      if [[ "$_warg" == "-p" || "$_warg" == "--print" ]]; then
        cr_warn "watch: -p/--print is one-shot — running without watch"
        CR_WATCH=0
        break
      fi
    done
  fi
  if [[ "${CR_WATCH:-0}" == 1 ]]; then
    local _nsubs; _nsubs="$(cr_subscription_accounts claude | grep -c . || true)"
    if [[ "$_nsubs" -lt 2 ]]; then
      cr_warn "watch: fewer than two subscription accounts — nothing to hand off to"
      CR_WATCH=0
    fi
  fi
  if [[ "${CR_WATCH:-0}" == 1 ]]; then
    if [[ "${CR_SANDBOX:-0}" == 1 ]]; then
      cr_warn "watch: not available with --sandbox — running without watch"
    elif ! cr_watch_plan "$(cr_claude_options "$(cr_find_claude)")" "$@"; then
      cr_warn "watch: ${CR_WATCH_REASON} — running without watch"
    else
      cr_watch_run "$account" "$@"   # never returns
    fi
  fi

  cr_build_exec
  exec "${CR_EXEC[@]}" "$@"
}

# Launch OpenAI Codex with the selected CODEX_HOME. Codex arguments are passed
# byte-for-byte as argv; notably -s/--sandbox belongs to Codex, not this router.
cr_launch_codex() {
  local account="$1" forced="$2" policy="$3"; shift 3
  local dir email plan
  dir="$(cr_account_dir "$account")" || cr_die "cannot resolve dir for '$account'"
  email="$(cr_config_read | jq -r --arg n "$account" '.accounts[]|select(.name==$n)|.email // "?"')"
  plan="$(cr_config_read | jq -r --arg n "$account" "$CR_JQ"' $cfg.accounts[]|select(.name==$n)|cr_plan // "?"')"

  cr_codex_prepare_env "$dir"
  # Asked for with --watch, or part of switching accounts automatically.
  local watch="${CR_WATCH:-0}" why=""
  if [[ "$watch" != 1 && -t 0 ]] && cr_config_read | jq -e '.autoSwitch.on == true' >/dev/null; then watch=auto; fi
  if [[ "$watch" != 0 ]]; then
    if [[ "$(cr_account_kind "$account")" != subscription ]]; then why="api-key accounts have no usage windows"
    elif [[ "$(cr_subscription_accounts codex | grep -c . || true)" -lt 2 ]]; then why="fewer than two subscription accounts"
    elif ! cr_codex_watch_plan "$("$(cr_find_codex)" --help 2>/dev/null </dev/null)" "$@"; then why="$CR_WATCH_REASON"; fi
    if [[ -n "$why" ]]; then
      [[ "$watch" == auto ]] || cr_warn "watch: $why — running without watch"
      watch=0
    fi
  fi

  printf '%s◆%s %s%s%s %s%s%s %s(%s)%s %s%s%s\n' \
    "$C_ACCENT" "$C_RESET" "$C_BOLD" "$account" "$C_RESET" \
    "$C_GREY" "$email" "$C_RESET" "$C_GREY" "$plan" "$C_RESET" \
    "$C_DIM" "$([[ -n "$forced" ]] && echo "· forced · codex" || echo "· $policy · codex")" "$C_RESET" >&2
  printf '%s\t%s\tcodex:%s\n' "$(date -u +%FT%TZ)" "$account" "${dir:-~/.codex}" >> "$CR_LOG" 2>/dev/null || true

  if [[ "$watch" != 0 ]]; then CR_WATCH="$watch"; cr_watch_run "$account" "$@"; fi      # never returns
  cr_build_exec
  exec "${CR_EXEC[@]}" "$@"
}

# Launch a backend (alternate model endpoint, e.g. DeepSeek). Auth via env
# vars; HOME is left untouched so gh/keychain tools keep working.
cr_launch_backend() {
  local account="$1"; shift
  local forced="$1"; shift

  local baseurl model key
  baseurl="$(cr_config_read | jq -r --arg n "$account" '.accounts[]|select(.name==$n)|.baseUrl // empty')"
  model="$(cr_config_read   | jq -r --arg n "$account" '.accounts[]|select(.name==$n)|.model // empty')"
  [[ -z "$baseurl" ]] && cr_die "backend '$account' has no baseUrl configured"
  key="$(cr_backend_key "$account")" || cr_die "no API key for backend '$account' (set one: cr add-backend ...)"

  # Allow an inline `--model pro|flash|NAME` override before claude args.
  if [[ "${1:-}" == "--model" && -n "${2:-}" ]]; then
    case "$2" in pro) model="${model_pro:-$2}";; flash) model="${model_flash:-$2}";; *) model="$2";; esac
    # resolve aliases stored on the account
    local al; al="$(cr_config_read | jq -r --arg n "$account" --arg a "$2" \
      '.accounts[]|select(.name==$n)|.modelAliases[$a] // empty')"
    [[ -n "$al" ]] && model="$al"
    shift 2
  fi
  [[ "${1:-}" == "--" ]] && shift

  # Backend auth is via these env vars — set, don't scrub. Leave HOME alone.
  export ANTHROPIC_BASE_URL="$baseurl"
  export ANTHROPIC_AUTH_TOKEN="$key"
  export ANTHROPIC_API_KEY="$key"
  [[ -n "$model" ]] && export ANTHROPIC_MODEL="$model"
  # An endpoint that lacks Claude's own model names needs one for every job.
  local small; small="$(cr_config_read | jq -r --arg n "$account" '.accounts[]|select(.name==$n)|.smallModel // empty')"
  if [[ -n "$small" ]]; then
    export ANTHROPIC_DEFAULT_OPUS_MODEL="$model" ANTHROPIC_DEFAULT_SONNET_MODEL="$model" ANTHROPIC_DEFAULT_HAIKU_MODEL="$small"
    export CLAUDE_CODE_DISABLE_UNKNOWN_MODEL_WINDOW_ENFORCEMENT=1
    unset ANTHROPIC_API_KEY                    # Claude Code would ask to approve it
  fi
  unset CLAUDE_CONFIG_DIR

  printf '%s◆%s %s%s%s %s(backend %s)%s %smodel=%s%s %s· explicit%s\n' \
    "$C_YELLOW" "$C_RESET" "$C_BOLD" "$account" "$C_RESET" \
    "$C_GREY" "${baseurl##https://}" "$C_RESET" \
    "$C_GREY" "${model:-default}" "$C_RESET" \
    "$C_DIM" "$C_RESET" >&2
  printf '%s\t%s\tbackend:%s\n' "$(date -u +%FT%TZ)" "$account" "$baseurl" >> "$CR_LOG" 2>/dev/null || true

  cr_build_exec
  if [[ -n "$model" ]]; then exec "${CR_EXEC[@]}" --model "$model" "$@"; else exec "${CR_EXEC[@]}" "$@"; fi
}

# Launch an API-key account (Anthropic API key, own config dir).
# Auth via ANTHROPIC_API_KEY; conflicting OAuth vars are scrubbed.
cr_launch_api() {
  local account="$1"; shift
  local forced="$1"; shift

  local dir key
  dir="$(cr_account_dir "$account")" || cr_die "cannot resolve dir for '$account'"
  key="$(cr_backend_key "$account")" || cr_die "no API key for '$account' (re-run: cr add-api $account)"

  cr_claude_env "$dir"
  export ANTHROPIC_API_KEY="$key"

  local rotate
  rotate="$(cr_config_read | jq -r --arg n "$account" '.accounts[]|select(.name==$n)|.rotate // false')"

  printf '%s◆%s %s%s%s %s(api key)%s %s· %s%s\n' \
    "$C_CYAN" "$C_RESET" "$C_BOLD" "$account" "$C_RESET" \
    "$C_GREY" "$C_RESET" \
    "$C_DIM" "$([[ -n "$forced" || "$rotate" != "true" ]] && echo "explicit" || echo "rotation")" "$C_RESET" >&2
  printf '%s\t%s\tapi:%s\n' "$(date -u +%FT%TZ)" "$account" "$account" >> "$CR_LOG" 2>/dev/null || true

  cr_build_exec
  exec "${CR_EXEC[@]}" "$@"
}

# ------------------------------------------------------------------------
# Management subcommands
# ------------------------------------------------------------------------

# Run `claude auth login|logout` for one account's config dir.
# An account that is an email address is filled in on the login page.
cr_claude_auth() {  # <dir> <login|logout> [email or other name]
  local claude; claude="$(cr_find_claude)" || cr_die "could not find 'claude' on PATH"
  local -a args; args=(auth "$2")
  if [[ "$2" == "login" && "${3:-}" == *@*.* ]] && "$claude" auth login --help 2>/dev/null </dev/null | grep -q -- '--email'; then
    args+=(--email "$3")
  fi
  ( cr_claude_env "$1"; exec "$claude" "${args[@]}" )
}

# Name of another Claude account signed in to the same login, if any.
cr_login_twin() {  # <name> <login id>
  local a
  [[ -n "$2" ]] || return 1
  while IFS= read -r a; do
    [[ "$a" != "$1" ]] || continue
    if [[ "$(cr_claude_login_id "$(cr_account_dir "$a")")" == "$2" ]]; then printf '%s' "$a"; return 0; fi
  done < <(cr_config_read | jq -r '.accounts[] | select((.provider // "claude") == "claude" and (.kind // "subscription") == "subscription") | .name')
  return 1
}

# jq: refuse a name that somebody else took while the browser was open.
CR_JQ_NAME_FREE='if any(.accounts[]; .name == $n) then error("account \($n) already exists") else . end |'

# The folder for a new account: its name, unless a renamed account still lives
# in the folder of that name (compared without case, as macOS does).
cr_new_account_dir() {
  local dir="${CR_ACCOUNTS_DIR}/$1"
  if cr_config_read | jq -e --arg d "$dir" 'any(.accounts[] | .configDir // "", .spareDirs[]?; ascii_downcase == ($d | ascii_downcase))' >/dev/null; then
    dir="${dir}-$(date +%s)-$$"
  fi
  printf '%s' "$dir"
}

# An account name for a login nobody named: its email address, made unique.
cr_name_for_login() {  # <email> <provider> <fallback> [workspace]
  local n
  local where="${4:-personal}"
  where="$(printf '%s' "$where" | LC_ALL=C tr 'A-Z' 'a-z' | LC_ALL=C sed 's/[^a-z0-9]\{1,\}/-/g; s/^-//; s/-$//')"
  # A workspace is always named; a personal plan only when the email is taken.
  [[ "$where" == "personal" ]] && set -- "$1" "$2" "$3" "$1" || set -- "$1" "$2" "$3" "$1-$where"
  for n in "$4" "$1-$where" "$2-$1" "$3"; do
    if ( cr_check_new_name "$n" ) 2>/dev/null; then printf '%s' "$n"; return; fi
  done
}

# cr add [name]. Without a name the account is named after the login, and a
# login that is already registered just renews that account.
cr_cmd_add() {
  local name="${1:-}" dir id="" lid twin tdir creds old
  if [[ "${CR_PROVIDER:-claude}" == "codex" ]]; then
    cr_cmd_add_codex "$name"
    return
  elif [[ "${CR_PROVIDER:-claude}" == "devin" ]]; then
    cr_cmd_add_devin "$name"
    return
  elif cr_is_tool "${CR_PROVIDER:-claude}"; then
    cr_cmd_add_tool "$name"
    return
  fi
  cr_ensure_home
  [[ -z "$name" ]] || cr_check_new_name "$name"
  dir="$(cr_new_account_dir "${name:-login-$(date +%s)-$$}")"
  # Without a name the folder must be new, because it may be deleted below.
  if [[ -n "$name" ]]; then mkdir -p "$dir"; else mkdir "$dir" || cr_die "could not create $dir"; fi

  # Symlink shared bits from ~/.claude BEFORE login so plugins/ pre-exists.
  cr_link_shared_paths "$dir"

  cr_say "Logging in${name:+ for account '$name'} (a browser window will open; choose the account there)…"
  if ! cr_claude_auth "$dir" login "$name"; then
    [[ -n "$name" ]] || rm -rf "$dir"         # made above, holds only links
    cr_die "login did not finish, so nothing was added. Try again: cr add${name:+ $name}"
  fi
  id="$(cr_claude_identity "$dir")" \
    || cr_die "signed in, but could not tell as whom, so nothing was added (folder: $dir). Try again: cr add${name:+ $name}"
  local email="${id%%$'\t'*}" plan="${id#*$'\t'}"
  lid="$(cr_claude_login_id "$dir")"
  twin="$(cr_login_twin "" "$lid" || true)"
  if [[ -z "$name" && -n "$twin" ]]; then
    # Same login as an existing account: hand it the new credentials.
    # Anything else stored there (MCP logins) stays.
    tdir="$(cr_account_dir "$twin")" || cr_die "'$twin' was just removed. Try again: cr login"
    creds="$(cr_read_credentials "$dir")" || cr_die "signed in as $email, but could not read the login back. Try: cr login $twin"
    old="$(cr_read_credentials "$tdir" || true)"
    creds="$(printf '%s\n%s\n' "${old:-null}" "$creds" | jq -cs '(.[0] // {}) + {claudeAiOauth: (.[1].claudeAiOauth // error("no login"))}')" \
      && cr_write_credentials "$tdir" "$creds" \
      || cr_die "signed in as $email, but could not save that for '$twin'. Try: cr login $twin"
    if cr_have security; then
      security delete-generic-password -s "$(cr_keychain_service "$dir")" -a "${USER:-$(id -un)}" >/dev/null 2>&1 || true
    fi
    rm -rf "$dir"
    cr_config_update '(.accounts[] | select(.name==$n)) |= del(.pollFailedAt, .loginExpired)' --arg n "$twin"
    cr_say "$email is already here as '$twin'; its login is renewed."
    cr_say "To add a different account, sign out of claude.ai in the browser first, then run: cr login"
    return
  fi
  [[ -z "$twin" ]] || cr_warn "'$twin' is already signed in as $email; both share one usage limit"
  [[ -n "$name" ]] || name="$(cr_name_for_login "$email" claude "$(basename "$dir")")"

  cr_config_update "$CR_JQ_NAME_FREE"' .accounts += [{
      name:$n, configDir:$d, email:$e, plan:$pl, loginId:$l, lastUsed:0, enabled:true, usagePct:null }]' \
    --arg n "$name" --arg d "$dir" --arg e "$email" --arg pl "$plan" --arg l "$lid"

  # Merge user-scope MCP servers from ~/.claude.json into the account's
  # .claude.json. Must run AFTER the account is registered above, since the
  # merge resolves the account's dir from config.
  cr_merge_account_mcp "$name" 2>/dev/null || true

  cr_say "Added account '$name' ($email)."
  cr_doctor "$name" || true
}

# The same for Devin. A new login never touches the one Devin itself uses.
cr_cmd_add_devin() {
  local name="$1" dir raw email lid twin tdir theirs rc=0
  cr_ensure_home
  [[ -z "$name" ]] || cr_check_new_name "$name"
  dir="$(cr_new_account_dir "${name:-login-$(date +%s)-$$}")"
  # Without a name the folder must be new, because it may be deleted below.
  if [[ -n "$name" ]]; then mkdir -p "$dir"; else mkdir "$dir" || cr_die "could not create $dir"; fi

  cr_say "Logging in to Devin (a browser window will open; choose the account there)…"
  if ! ( cr_devin_run "$dir" auth login ) || ! raw="$(cr_fetch_devin_usage_raw "$dir")"; then
    [[ -n "$name" ]] || rm -rf "$dir"          # made above, holds only links and this login
    cr_die "login did not finish, so nothing was added. Try again: cr --provider devin login"
  fi
  email="$(jq -r '.email // empty' <<<"$raw")"; lid="$(jq -r '.loginId // empty' <<<"$raw")"
  # Logins can change outside cr, so ask every account who it is now.
  cr_config_read | jq -r '.accounts[] | select(.provider == "devin") | .name' | CR_POLL_QUIET=1 cr_poll_many 2>/dev/null
  twin="$(cr_config_read | jq -r --arg l "$lid" '[.accounts[] | select(.provider == "devin" and $l != "" and .loginId == $l) | .name][0] // empty')"
  if [[ -n "$twin" && -z "$name" ]]; then
    # Replace a login only when it is this one, or no longer works.
    tdir="$(cr_account_dir "$twin")" || cr_die "'$twin' was just removed. Try again: cr --provider devin login"
    theirs="$(cr_fetch_devin_usage_raw "$tdir")" || rc=$?
    if (( rc != 3 )) && [[ "$(jq -r '.loginId // empty' <<<"$theirs" 2>/dev/null)" != "$lid" ]]; then
      rm -rf "$dir"
      cr_die "$email looks like '$twin', but that could not be checked, so nothing was changed. Try: cr login $twin"
    fi
    mv -f "$(cr_devin_creds "$dir")" "$(cr_devin_creds "$tdir")" \
      || cr_die "signed in as $email, but could not save that for '$twin'. Try: cr login $twin"
    rm -rf "$dir"
    cr_config_update '(.accounts[] | select(.name==$n)) |= del(.pollFailedAt, .loginExpired)' --arg n "$twin"
    cr_say "$email is already here as '$twin'; its login is renewed."
    cr_say "To add a different account, sign out of app.devin.ai in the browser first, then run: cr --provider devin login"
    return
  fi
  [[ -z "$twin" ]] || cr_warn "'$twin' is already signed in as $email; both share one usage limit"
  [[ -n "$name" ]] || name="$(cr_name_for_login "$email" devin "$(basename "$dir")")"
  cr_config_update "$CR_JQ_NAME_FREE"' .accounts += [{
      name:$n, provider:"devin", kind:"subscription", configDir:$d, email:$e, loginId:$l,
      plan:"unknown", lastUsed:0, enabled:true, usagePct:null }]' \
    --arg n "$name" --arg d "$dir" --arg e "$email" --arg l "$lid"
  CR_POLL_QUIET=1 cr_poll_usage "$name" >/dev/null || true
  cr_say "Added Devin account '$name'${email:+ ($email)}."
}

cr_cmd_add_codex() {
  local name="$1" dir codex unnamed=0 where=""
  cr_ensure_home
  if [[ -z "$name" ]]; then name="login-$(date +%s)-$$"; unnamed=1; fi
  cr_check_new_name "$name"
  dir="$(cr_new_account_dir "$name")"
  if (( unnamed )); then mkdir "$dir" || cr_die "could not create $dir"; fi
  cr_codex_share "$dir" || cr_die "could not copy your Codex settings into $dir"
  cr_codex_ensure_file_store "$dir" || cr_die "could not prepare Codex config in $dir"
  codex="$(cr_find_codex)" || cr_die "could not find 'codex' on PATH"

  cr_say "Logging in to Codex (a browser window may open; choose the account there)…"
  if ! (cr_codex_prepare_env "$dir"; exec "$codex" login); then
    (( ! unnamed )) || rm -rf "$dir"
    cr_die "Codex login failed; account '$name' was not registered"
  fi
  cr_config_update '.accounts += [{
      name:$n, provider:"codex", kind:"subscription", configDir:$d,
      email:null, plan:"unknown", lastUsed:0, enabled:true, usagePct:null }]' \
    --arg n "$name" --arg d "$dir"
  cr_codex_cache_identity "$name" >/dev/null 2>&1 || true
  local email; email="$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.email // empty')"
  if (( unnamed )) && [[ -n "$email" ]]; then
    local twin new tdir other
    while IFS= read -r other; do             # registered before cr knew about workspaces
      [[ -z "$other" ]] || cr_codex_cache_identity "$other" >/dev/null 2>&1 || true
    done < <(cr_config_read | jq -r '.accounts[] | select(.provider == "codex" and .kind != "api" and .loginId == null) | .name')
    where="$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.workspace // empty')"
    # Same email and workspace: the same login.
    twin="$(cr_config_read | jq -r --arg n "$name" '(.accounts[] | select(.name == $n)) as $me | [.accounts[]
      | select(.provider == "codex" and .kind != "api" and .name != $n and .loginId != null and .loginId == $me.loginId) | .name][0] // empty')"
    # Ask the account itself before replacing its login; the cached id may be old.
    if [[ -n "$twin" ]] && cr_codex_cache_identity "$twin" >/dev/null 2>&1; then
      twin="$(cr_config_read | jq -r --arg n "$name" --arg t "$twin" '(.accounts[] | select(.name == $n)) as $me
        | .accounts[] | select(.name == $t and .loginId == $me.loginId) | .name')"
    fi
    if [[ -n "$twin" ]]; then
      tdir="$(cr_account_dir "$twin")" || cr_die "'$twin' was just removed; the new login is registered as '$name'"
      cr_config_update 'del(.accounts[] | select(.name==$n))' --arg n "$name"
      if [[ -n "$tdir" && -f "$dir/auth.json" ]]; then
        mv -f "$dir/auth.json" "$tdir/auth.json" || cr_die "could not save the login for '$twin'. Try: cr login $twin"
        cr_config_update '(.accounts[] | select(.name==$n)) |= del(.pollFailedAt, .loginExpired)' --arg n "$twin"
        cr_say "$email ($where) is already here as '$twin'; its login is renewed."
      else
        cr_say "$email ($where) is already here as '$twin'. To renew that login: cr login $twin"
      fi
      rm -rf "$dir"
      return
    fi
    new="$(cr_name_for_login "$email" codex "$name" "$where")"
    if [[ -n "$new" ]]; then cr_config_update "$CR_JQ_NAME_FREE"' (.accounts[] | select(.name==$old) | .name) = $n' --arg old "$name" --arg n "$new"; name="$new"; fi
  fi
  cr_say "Added Codex account '$name'${email:+ ($email${where:+, $where})}."
  (( ! unnamed )) || cr_say "Another workspace under the same email? Run this again and choose it on the login page."
  cr_doctor "$name" || true
}

# Register a backend account (alternate model endpoint, e.g. DeepSeek).
# Backends are NEVER in rotation — reach them with: cr @<name> / cr --account <name>.
#   cr add-backend <name> [--base-url URL] [--model NAME]
#                         [--alias short=full ...] [--seed-from-deep-claude]
cr_cmd_add_backend() {
  [[ "${CR_PROVIDER:-claude}" == "claude" ]] || cr_die "add-backend is supported only for the Claude provider"
  local name="${1:-}"; shift || true
  [[ -z "$name" ]] && cr_die "usage: cr add-backend <name> [--base-url URL] [--model NAME] [--alias s=full] [--seed-from-deep-claude]"
  cr_ensure_home
  cr_check_new_name "$name"

  local baseurl="https://api.deepseek.com/anthropic" model="deepseek-v4-pro"
  local seed_dc=0 key="" small=""
  local aliases='{"pro":"deepseek-v4-pro","flash":"deepseek-v4-flash"}'
  if [[ "$name" == boundless ]]; then         # the models its Claude Code guide uses
    baseurl="$CR_BOUNDLESS_URL"; model="deepseek/deepseek-v4.1-flash-1017"; small="z-ai/glm-5.3-flash"
    aliases='{"flash":"z-ai/glm-5.3-flash","kimi":"moonshotai/kimi-k3.1-pro"}'
  fi
  while (($#)); do
    case "$1" in
      --base-url) baseurl="${2:?--base-url needs a value}"; shift 2 ;;
      --model)    model="${2:?--model needs a value}"; shift 2 ;;
      --small-model) small="${2:?--small-model needs a value}"; shift 2 ;;
      --alias)    local kv="${2:?--alias needs short=full}"; shift 2
                  aliases="$(printf '%s' "$aliases" | jq --arg k "${kv%%=*}" --arg v "${kv#*=}" '.[$k]=$v')" ;;
      --seed-from-deep-claude) seed_dc=1; shift ;;
      *) cr_die "add-backend: unknown flag '$1'" ;;
    esac
  done

  # Obtain the key: seed from deep-claude's keychain, else prompt.
  if (( seed_dc )); then
    cr_have security || cr_die "--seed-from-deep-claude needs the macOS 'security' tool"
    key="$(security find-generic-password -s deep-claude -a deepseek -w 2>/dev/null)" \
      || cr_die "no deep-claude key found (service 'deep-claude', account 'deepseek')"
    cr_say "Seeded key from deep-claude's keychain item."
  else
    printf 'Enter API key for backend "%s" (input hidden): ' "$name" >&2
    read -rs key; printf '\n' >&2
    [[ -z "$key" ]] && cr_die "no key entered"
  fi

  # Store the key under cr's own keychain item (macOS), else plaintext in config.
  local stored="keychain"
  if cr_have security; then
    cr_keychain_set "$CR_BACKEND_KEYCHAIN_SVC" "$name" "$key" \
      || cr_die "failed to store key in keychain"
  else
    stored="config"
  fi

  # The key goes through the environment: arguments show up in process lists.
  CR_KEY="$key" cr_config_update '.accounts += [{
      name:$n, kind:"backend", configDir:null,
      baseUrl:$b, model:$m, modelAliases:$al, smallModel:(if $s == "" then null else $s end),
      email:null, plan:"backend", lastUsed:0, enabled:true, usagePct:null,
      apiKey: (if $store=="config" then env.CR_KEY else null end) }]' \
    --arg n "$name" --arg b "$baseurl" --arg m "$model" \
    --argjson al "$aliases" --arg store "$stored" --arg s "$small"

  cr_say "Added backend '$name' → $baseurl  (model=$model, key in $stored)."
  cr_say "It is NOT in rotation. Use it explicitly:  cr @$name [--model $(jq -r 'keys | join("|")' <<<"$aliases")] [claude args...]"
  if [[ "$baseurl" == "$CR_BOUNDLESS_URL" ]]; then
    cr_poll_balance "$name" || cr_warn "could not read the balance; check the key at https://inference.boundless.network/settings/api-keys"
  fi
}

# Register an Anthropic API-key account.
# Explicit-only by default (rotate=false) — plain 'cr' will NEVER auto-pick it.
# Use --rotate to opt into rotation, --from-env to read $ANTHROPIC_API_KEY,
# or --key <k> to supply inline (note: ends up in shell history).
#   cr add-api <name> [--rotate] [--from-env] [--key <key>]
cr_cmd_add_api() {
  [[ "${CR_PROVIDER:-claude}" != "devin" ]] || cr_die "add-api is not supported for Devin"
  if cr_is_tool "${CR_PROVIDER:-claude}"; then cr_cmd_add_tool_api "$@"; return; fi
  if [[ "${CR_PROVIDER:-claude}" == "codex" ]]; then
    cr_cmd_add_codex_api "$@"
    return
  fi
  local name="${1:-}"; shift || true
  [[ -z "$name" ]] && cr_die "usage: cr add-api <name> [--rotate] [--from-env] [--key <key>]"
  cr_ensure_home
  cr_check_new_name "$name"

  local rotate=false key="" from_env=0
  while (($#)); do
    case "$1" in
      --rotate)    rotate=true; shift ;;
      --from-env)  from_env=1; shift ;;
      --key)       key="${2:?--key needs a value}"; shift 2 ;;
      *) cr_die "add-api: unknown flag '$1'" ;;
    esac
  done

  # Obtain the key.
  if [[ "$from_env" -eq 1 ]]; then
    [[ -z "${ANTHROPIC_API_KEY:-}" ]] && cr_die "ANTHROPIC_API_KEY is not set"
    key="$ANTHROPIC_API_KEY"
    cr_say "Using key from \$ANTHROPIC_API_KEY."
  elif [[ -z "$key" ]]; then
    printf 'Enter Anthropic API key for "%s" (input hidden): ' "$name" >&2
    read -rs key; printf '\n' >&2
    [[ -z "$key" ]] && cr_die "no key entered"
  fi

  local dir="$(cr_new_account_dir "$name")"
  mkdir -p "$dir"

  # Symlink shared bits from ~/.claude.
  cr_link_shared_paths "$dir"

  # Store key in keychain (macOS) or plaintext fallback.
  local stored="keychain"
  if cr_have security; then
    cr_keychain_set "$CR_BACKEND_KEYCHAIN_SVC" "$name" "$key" \
      || cr_die "failed to store key in keychain"
  else
    stored="config"
  fi

  CR_KEY="$key" cr_config_update '.accounts += [{
      name:$n, kind:"api", configDir:$d,
      email:null, plan:"api-key", lastUsed:0, enabled:true, usagePct:null,
      rotate:($r=="true"),
      apiKey:(if $store=="config" then env.CR_KEY else null end) }]' \
    --arg n "$name" --arg d "$dir" --arg r "$rotate" \
    --arg store "$stored"

  if [[ "$rotate" == "true" ]]; then
    cr_say "Added api-key account '$name' (key in $stored). It IS in rotation — a plain 'cr' may pick it."
    cr_say "Use it explicitly with: cr @$name …  (opt out with: cr rotate $name off)"
  else
    cr_say "Added api-key account '$name' (key in $stored). It is EXPLICIT-ONLY — a plain 'cr' will never pick it."
    cr_say "Use it with: cr @$name …  (opt into rotation: cr rotate $name on)"
  fi
}

# Register a Codex API-key login without storing the key in router config or a
# router-owned keychain. Codex reads it from stdin and persists its own official
# credential record under the isolated CODEX_HOME.
cr_cmd_add_codex_api() {
  local name="${1:-}"; shift || true
  [[ -n "$name" ]] || cr_die "usage: cr --provider codex add-api <name> [--from-env] [--rotate]"
  cr_ensure_home
  cr_check_new_name "$name"
  local from_env=0 rotate=false key="" dir codex
  while (($#)); do
    case "$1" in
      --from-env) from_env=1; shift ;;
      --rotate) rotate=true; shift ;;
      --key) cr_die "Codex add-api does not accept --key (it leaks into shell history); use a hidden prompt or --from-env" ;;
      *) cr_die "add-api: unknown flag '$1'" ;;
    esac
  done
  if (( from_env )); then
    key="${OPENAI_API_KEY:-${CODEX_API_KEY:-}}"
    [[ -n "$key" ]] || cr_die "OPENAI_API_KEY (or CODEX_API_KEY) is not set"
    cr_say "Using Codex API key from the environment (it will not be stored by Claw Router)."
  else
    printf 'Enter OpenAI API key for "%s" (input hidden): ' "$name" >&2
    read -rs key; printf '\n' >&2
    [[ -n "$key" ]] || cr_die "no key entered"
  fi

  dir="$(cr_new_account_dir "$name")"
  cr_codex_share "$dir" || cr_die "could not copy your Codex settings into $dir"
  cr_codex_ensure_file_store "$dir" || cr_die "could not prepare Codex config in $dir"
  codex="$(cr_find_codex)" || cr_die "could not find 'codex' on PATH"
  if ! printf '%s\n' "$key" | (cr_codex_prepare_env "$dir"; exec "$codex" login --with-api-key); then
    key=""
    cr_die "Codex API-key login failed; account '$name' was not registered"
  fi
  key=""
  cr_config_update '.accounts += [{
      name:$n, provider:"codex", kind:"api", configDir:$d,
      email:null, plan:"api-key", lastUsed:0, enabled:true, usagePct:null,
      rotate:($r=="true") }]' \
    --arg n "$name" --arg d "$dir" --arg r "$rotate"
  cr_say "Added Codex API-key account '$name'. The key is managed only by Codex."
  [[ "$rotate" == "true" ]] || cr_say "It is explicit-only; opt in with: cr rotate $name on"
}

# jq: stop using account $n as the pinned account of either provider.
CR_JQ_UNPIN=' | (if .defaultAccount == $n then del(.defaultAccount) else . end)
  | .providers = ((.providers // {}) | with_entries(
      .value |= (if .defaultAccount == $n then del(.defaultAccount) else . end)))'

# Give an account another name. Its folder, login and conversations stay put.
cr_cmd_rename() {
  local old="${1:-}" new="${2:-}"
  [[ -n "$old" && -n "$new" ]] || cr_die "usage: cr rename <name> <new name>"
  cr_account_exists "$old" || cr_die "unknown account: $old (try: cr list)"
  if [[ "$(cr_account_provider "$old")" != "codex" && "$(cr_account_kind "$old")" != "subscription" ]]; then
    cr_die "'$old' has an API key stored under its name; remove it and add it again under the new one"
  fi
  # Changing only capitals is fine; otherwise the name must be free.
  [[ "$(printf '%s' "$old" | tr 'A-Z' 'a-z')" == "$(printf '%s' "$new" | tr 'A-Z' 'a-z')" ]] || cr_check_new_name "$new"
  cr_config_update "$CR_JQ_NAME_FREE"' (.accounts[] | select(.name == $old) | .name) = $n
    | (if .defaultAccount == $old then .defaultAccount = $n else . end)
    | .providers = ((.providers // {}) | map_values(if .defaultAccount == $old then .defaultAccount = $n else . end))' \
    --arg old "$old" --arg n "$new"
  cr_say "'$old' is now '$new'."
}

# Pause or resume an account: a paused one keeps its login and conversations
# but is never chosen automatically. `cr @name` still reaches it.
cr_cmd_enable() {
  local name="${2:-}"; [[ -z "$name" ]] && cr_die "usage: cr $1 <name>"
  cr_account_exists "$name" || cr_die "unknown account: $name"
  if [[ "$1" == "enable" ]]; then
    cr_config_update '(.accounts[] | select(.name==$n) | .enabled) = true' --arg n "$name"
    cr_say "'$name' is back in use."
  else
    cr_config_update '(.accounts[] | select(.name==$n) | .enabled) = false'"$CR_JQ_UNPIN" --arg n "$name"
    cr_say "Paused '$name'. Undo with: cr enable $name"
  fi
}

# Toggle .rotate for a kind=api account.
#   cr rotate <name> on|off   — set
#   cr rotate <name>          — print current state
cr_cmd_rotate() {
  local name="${1:-}" state="${2:-}"
  [[ -z "$name" ]] && cr_die "usage: cr rotate <name> [on|off]"
  cr_ensure_home
  cr_account_exists "$name" || cr_die "unknown account: $name"
  local kind; kind="$(cr_account_kind "$name")"
  if [[ "$kind" == "subscription" ]]; then
    cr_die "'$name' is a subscription account — subscriptions are always in rotation (use 'cr use' to pin or 'cr policy' to change strategy)"
  fi
  if [[ "$kind" == "backend" ]]; then
    cr_die "'$name' is a backend — backends are always explicit-only and cannot join rotation"
  fi
  # kind == "api"
  if [[ -z "$state" ]]; then
    local cur; cur="$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.rotate // false')"
    if [[ "$cur" == "true" ]]; then
      cr_say "$name: rotate=on (in rotation)"
    else
      cr_say "$name: rotate=off (explicit-only)"
    fi
    return 0
  fi
  case "$state" in
    on)
      cr_config_update '(.accounts[] | select(.name==$n) | .rotate) = true' --arg n "$name"
      cr_say "$name: rotation ON — a plain 'cr' may now pick this account." ;;
    off)
      cr_config_update '(.accounts[] | select(.name==$n) | .rotate) = false'"$CR_JQ_UNPIN" --arg n "$name"
      cr_say "$name: rotation OFF — use cr @$name to reach it explicitly." ;;
    *) cr_die "usage: cr rotate <name> on|off" ;;
  esac
}

# Register the account a tool is signed in to already, without moving it.
cr_cmd_register_default() {
  local name="${1:-}"
  cr_ensure_home
  if [[ "${CR_PROVIDER:-claude}" == "devin" ]]; then
    [[ -f "$(cr_devin_creds "")" ]] || cr_die "Devin is not signed in. Run: cr --provider devin login"
    cr_config_update '.providers.devin |= del(.adopted)'
    CR_NO_ADOPT="" cr_devin_adopt
    cr_say "Registered the login of the Devin CLI."
    return
  fi
  if cr_is_tool "${CR_PROVIDER:-claude}"; then
    cr_fetch_tool_usage_raw "$CR_PROVIDER" "" >/dev/null || cr_die "$(cr_tool_label "$CR_PROVIDER") is not signed in. Run: cr --provider $CR_PROVIDER login"
    cr_config_update '.providers[$p] |= del(.adopted)' --arg p "$CR_PROVIDER"
    CR_NO_ADOPT="" cr_tool_adopt "$CR_PROVIDER" "${1:-}"
    cr_say "Registered your $(cr_tool_label "$CR_PROVIDER") login."
    return
  fi
  if [[ "${CR_PROVIDER:-claude}" == "codex" ]]; then
    name="${name:-codex}"; cr_check_new_name "$name"
    # Explicit-only until the login proves to be a subscription.
    cr_config_update '.accounts += [{
        name:$n, provider:"codex", kind:"api", configDir:null,
        email:null, plan:"unknown", lastUsed:0, enabled:true, usagePct:null }]' \
      --arg n "$name"
    # Without this we cannot tell a subscription from a pay-per-token API key.
    if ! cr_codex_cache_identity "$name" 2>/dev/null \
       || [[ -z "$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.authType // empty')" ]]; then
      cr_config_update 'del(.accounts[] | select(.name==$n))' --arg n "$name"
      cr_die "could not read the ~/.codex login. Check it with: codex login status"
    fi
    cr_say "Registered existing ~/.codex login as '$name'."
    [[ "$(cr_account_kind "$name")" == "subscription" ]] \
      || cr_say "It signs in with an API key (pay-per-token), so it is explicit-only: cr @$name. Opt in with: cr rotate $name on"
    return
  fi
  local now; now="$(cr_main_account)"
  [[ -z "$now" ]] || { cr_say "Your open sessions use '$now', which is already here."; return; }
  [[ -z "$name" ]] || cr_check_new_name "$name"
  cr_claude_identity "" >/dev/null || cr_die "Claude Code is not signed in. Run: cr login"
  cr_main_sync add "$name"
  now="$(cr_main_account)"
  [[ -n "$now" ]] || cr_die "could not read the login in ~/.claude, so nothing was added"
  cr_say "Added '$now', the account your open sessions use."
}

# Re-apply shared environment from ~/.claude to one or all accounts.
#   cr relink [--all | <name>]
# With no arg: relinks all accounts with a folder of their own (not ~/.claude or backends).
# With <name>: relinks that one account.
# With --all: same as no arg (explicit).
cr_cmd_relink() {
  cr_ensure_home

  [[ $# -gt 1 ]] && cr_die "usage: cr relink [--all|<name>]"
  local target="${1:-}"

  # Helper: relink all eligible accounts.
  _relink_all() {
    local linked_count=0
    local a kind dir
    while IFS= read -r a; do
      kind="$(cr_account_kind "$a" 2>/dev/null || true)"
      dir="$(cr_account_dir "$a" 2>/dev/null || true)"
      # ~/.claude is the source; backends have no folder.
      if [[ -z "$dir" || "$kind" == "backend" ]]; then continue; fi
      case "$(cr_account_provider "$a")" in
        codex) cr_codex_share "$dir" ;; devin) cr_devin_share "$dir" ;;
        cursor|gemini|antigravity|grok|opencode) cr_tool_share "$(cr_account_provider "$a")" "$dir" ;; *) cr_relink_account "$a" ;;
      esac
      linked_count=$(( linked_count + 1 ))
    done < <(cr_config_read | jq -r '.accounts[].name')
    cr_say ""
    cr_say "Relinked ${linked_count} account(s)."
    cr_say "Shared from ${CR_CLAUDE_HOME}: ${CR_SHARE_PATHS[*]}."
    cr_say "MCP servers merged from ${CR_CLAUDE_JSON} (identity left per-account)."
    cr_say "Backups (if any) saved alongside as <name>.bak.<ts>."
  }

  case "$target" in
    ""|--all)
      _relink_all ;;
    *)
      cr_account_exists "$target" || cr_die "unknown account: $target (try: cr list)"
      local kind; kind="$(cr_account_kind "$target")"
      if [[ "$kind" == "backend" ]]; then
        cr_die "'$target' is a backend — backends have no config dir to share into"
      fi
      local dir; dir="$(cr_account_dir "$target" 2>/dev/null || true)"
      if [[ -z "$dir" ]]; then
        cr_die "'$target' uses the shared folder itself, so there is nothing to relink"
      fi
      if [[ "$(cr_account_provider "$target")" == "devin" ]]; then
        cr_devin_share "$dir" || cr_die "could not share your Devin data into $dir"
        cr_say "Shared everything but the login from $(cr_devin_base)."
        return
      fi
      if cr_is_tool "$(cr_account_provider "$target")"; then
        cr_tool_share "$(cr_account_provider "$target")" "$dir" || cr_die "could not share your data into $dir"
        cr_say "Shared everything but the login."
        return
      fi
      if [[ "$(cr_account_provider "$target")" == "codex" ]]; then
        cr_codex_share "$dir" || cr_die "could not share ~/.codex into $dir"
        cr_say "Shared from ~/.codex: ${CR_CODEX_SHARE_PATHS[*]} (config.toml is copied once)."
        return
      fi
      cr_relink_account "$target"
      cr_say ""
      cr_say "Shared from ${CR_CLAUDE_HOME}: ${CR_SHARE_PATHS[*]}."
      cr_say "MCP servers merged from ${CR_CLAUDE_JSON} (identity left per-account)."
      cr_say "Backups (if any) saved alongside as <name>.bak.<ts>."
      ;;
  esac
}

cr_cmd_login() { cr_cmd_auth login "$@"; }
cr_cmd_logout() { cr_cmd_auth logout "$@"; }

cr_cmd_auth() {
  local action="$1" name="${2:-}"
  if [[ "$action $name" == "login --main" ]]; then       # the login that open sessions use
    cr_ensure_home
    [[ -z "$(cr_main_account)" ]] || cr_die "your open sessions already use '$(cr_main_account)'. Add another account with: cr login"
    cr_say "Logging in to Claude (a browser window will open; choose the account there)…"
    # Signed in there already? Then that login is added, never replaced.
    cr_read_credentials "" 2>/dev/null | jq -e '(.claudeAiOauth.accessToken // "") != ""' >/dev/null 2>&1 \
      || cr_claude_auth "" login || cr_die "login did not finish, so nothing was added. Try again: cr login --main"
    CR_PROVIDER=claude; cr_cmd_register_default; return
  fi
  # Logging in to something new adds it.
  if [[ "$action" == "login" ]] && ! { [[ -n "$name" ]] && cr_account_exists "$name"; }; then
    cr_cmd_add "$name"; return
  fi
  [[ -n "$name" ]] || cr_die "usage: cr $action <name>"
  cr_account_exists "$name" || cr_die "unknown account: $name"
  local provider kind dir id
  provider="$(cr_account_provider "$name")"; kind="$(cr_account_kind "$name")"
  dir="$(cr_account_dir "$name")"
  if [[ "$provider" == "codex" ]]; then
    local codex; codex="$(cr_find_codex)" || cr_die "could not find 'codex' on PATH"
    [[ -z "$dir" || "$action" == "logout" ]] || cr_codex_ensure_file_store "$dir" || cr_die "could not prepare Codex config in $dir"
    ( cr_codex_prepare_env "$dir"; exec "$codex" "$action" ) || cr_die "codex $action failed for '$name'"
    [[ "$action" == "logout" ]] || cr_codex_cache_identity "$name" >/dev/null 2>&1 || true
  elif [[ "$provider" == "devin" ]]; then
    ( cr_devin_run "$dir" auth "$action" ) || cr_die "devin $action failed for '$name'"
    if [[ "$action" == "login" ]]; then
      cr_fetch_devin_usage_raw "$dir" >/dev/null || cr_die "login did not finish for '$name'"
      CR_POLL_QUIET=1 cr_poll_usage "$name" >/dev/null || true
    fi
  elif cr_is_tool "$provider" && [[ "$kind" == "subscription" ]]; then
    cr_tool_auth "$provider" "$dir" "$action" || cr_die "$(cr_tool_label "$provider") $action failed for '$name'"
    [[ "$action" == "logout" ]] || CR_POLL_QUIET=1 cr_poll_usage "$name" >/dev/null || cr_die "login did not finish for '$name'"
  else
    [[ "$kind" == "subscription" ]] \
      || cr_die "'$name' uses an API key, not a login. To change the key: cr remove $name, then add it again"
    cr_claude_auth "$dir" "$action" "$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.email // empty')" || cr_die "claude $action failed for '$name'"
    if [[ "$action" == "login" ]]; then
      id="$(cr_claude_identity "$dir")" || cr_die "login did not finish for '$name'"
      if [[ -z "$dir" ]]; then
        cr_main_sync
        [[ "$(cr_main_account)" == "$name" ]] || { cr_say "Your open sessions now use '$(cr_main_account)'."; return; }
      fi
      cr_config_update '(.accounts[] | select(.name==$n)) |= (.email = $e | .plan = $pl | .loginId = $l)' \
        --arg l "$(cr_claude_login_id "$dir")" --arg n "$name" --arg e "${id%%$'\t'*}" --arg pl "${id#*$'\t'}"
    fi
  fi
  # A signed-out account is skipped by routing until the next login.
  cr_config_update '(.accounts[] | select(.name==$n)) |= (del(.pollFailedAt)
    | if $a == "logout" then .loginExpired = true else del(.loginExpired) end)' --arg n "$name" --arg a "$action"
  cr_say "$action done for '$name'."
}

# Other folders where an account is signed in as well.
cr_spare_dirs() { cr_config_read | jq -r --arg n "$1" '.accounts[] | select(.name==$n) | .spareDirs[]?'; }

# Say what is left of a removed account and how to delete it, never offering a
# delete command for a folder that still holds the only copy of something.
cr_say_leftovers() {
  local name="$1" kind="$2" provider="$3" dir="$4" svc acct n
  if [[ -n "$dir" && -d "$dir" ]]; then
    if [[ "$provider" == "codex" ]]; then
      n="$(cr_codex_rollouts "$dir" | grep -c . || true)"
      if [[ "$n" -gt 0 ]]; then
        cr_say "Its folder still holds $n Codex conversation(s): $dir"
        return
      fi
    elif [[ "$provider" == "claude" ]]; then
      cr_move_sessions_home "$dir"
      [[ "$CR_MOVED" -eq 0 ]] || cr_say "Moved $CR_MOVED conversation item(s) to ${CR_CLAUDE_HOME}/projects."
      if [[ -n "$CR_KEPT" ]]; then
        cr_say "Not moved, because ${CR_CLAUDE_HOME} already has an item with the same name:"
        printf '%s' "$CR_KEPT" | sed 's/^/  /' >&2
        cr_say "Check those before you delete $dir"
        dir=""
      fi
    fi
    [[ -z "$dir" ]] || { cr_say "Its config dir still exists. Delete it with:"; cr_say "  rm -rf '$dir'"; }
  fi
  { [[ "$provider" == "claude" ]] || { cr_is_tool "$provider" && [[ "$kind" == api ]]; }; } && cr_have security || return 0
  if [[ "$kind" == "subscription" ]]; then
    [[ -n "$4" ]] || return 0            # never suggest deleting the main login
    svc="$(cr_keychain_service "$4")"; acct="${USER:-$(id -un)}"
  else svc="$CR_BACKEND_KEYCHAIN_SVC"; acct="$name"; fi
  if security find-generic-password -s "$svc" -a "$acct" >/dev/null 2>&1; then
    cr_say "Its credential is still in your keychain. Delete it with:"
    cr_say "  security delete-generic-password -s '$svc' -a '$acct'"
  fi
}

# Use one of an account's usage limit resets.
cr_cmd_reset() {
  local yes=0 name="" a n key out provider dir login
  for a in "$@"; do case "$a" in --yes|-y) yes=1 ;; *) [[ -z "$name" ]] || cr_die "one account at a time"; name="$a" ;; esac; done
  [[ -n "$name" ]] || cr_die "usage: cr reset <account> [--yes]"
  cr_ensure_home; cr_require_deps
  cr_account_exists "$name" || cr_die "unknown account: $name (try: cr list)"
  [[ "$(cr_account_kind "$name")" == "subscription" ]] || cr_die "'$name' has no usage limits to reset"
  provider="$(cr_account_provider "$name")"
  case "$provider" in
    claude)     # only Claude Code itself knows whether there is one
      if (( ! yes )); then
        [[ -t 0 ]] || cr_die "add --yes to use a reset without being asked"
        printf 'Open Claude Code as %s and use a usage limit reset, if it has one? [y/N] ' "$name" >&2
        read -r a || a=""; case "$a" in y|Y|yes) ;; *) cr_say "Nothing was used."; return 0 ;; esac
      fi
      if [[ "$PWD" == "$HOME" ]]; then        # from the menu; Claude Code never remembers trust for ~
        a="$(cr_account_dir "$name")"; a="$(jq -r '.projects // {} | to_entries[] | select(.value.hasTrustDialogAccepted) | .key' \
          "${a:-$HOME}/.claude.json" 2>/dev/null | while IFS= read -r n; do [[ ! -d "$n" ]] || { printf '%s' "$n"; break; }; done)" || a=""
        [[ -z "$a" ]] || cd "$a" || true
      fi
      CR_PROVIDER=claude; cr_launch "$name" "/limit-reset"; return ;;
    devin|cursor|gemini|antigravity|grok|opencode) cr_die "$provider has no usage limit resets" ;;
  esac
  dir="$(cr_account_dir "$name")" || cr_die "unknown account: $name"
  login="$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.loginId // ""')"
  CR_POLL_QUIET=1 cr_poll_usage "$name" >/dev/null || cr_die "could not check '$name' right now, so nothing was used"
  cr_codex_cache_identity "$name" || cr_die "could not check who '$name' is right now, so nothing was used"
  [[ -z "$login" || "$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.loginId // ""')" == "$login" ]] \
    || cr_die "'$name' is signed in to another account now, so nothing was used. Look at it again: cr usage $name"
  n="$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.usage.resetCredits.available // 0')"
  # A key left over from an attempt without an answer finishes that attempt.
  # It belongs to the login it was made for.
  login="$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.loginId // ""')"
  local pending='.accounts[]|select(.name==$n)|.resetKey|select(.login == $l)|.key'
  key="$(cr_config_read | jq -r --arg n "$name" --arg l "$login" "$pending")"
  [[ -n "$key" || "$n" -gt 0 ]] || cr_die "'$name' has no usage limit resets available"
  if (( ! yes )); then
    [[ -t 0 ]] || cr_die "add --yes to use a reset without being asked"
    printf 'Use 1 of %s usage limit resets on %s? [y/N] ' "$n" "$name" >&2
    read -r a || a=""; case "$a" in y|Y|yes) ;; *) cr_say "Nothing was used."; return 0 ;; esac
  fi
  # Two runs at once end up with the same key, so they use one reset together.
  key="$(uuidgen 2>/dev/null || cat /proc/sys/kernel/random/uuid)" || cr_die "could not make a request id; nothing was used"
  cr_config_update '(.accounts[]|select(.name==$n)) |= (if .resetKey.login == $l then . else .resetKey = {key:$k, login:$l} end)' \
    --arg n "$name" --arg k "$key" --arg l "$login"
  key="$(cr_config_read | jq -r --arg n "$name" --arg l "$login" "$pending")"
  [[ -n "$key" ]] || cr_die "'$name' was changed meanwhile; nothing was used"
  out="$(cr_codex_app_server_request "$dir" account/rateLimitResetCredit/consume \
    "$(jq -nc --arg k "$key" '{idempotencyKey:$k}')" 30 | jq -r '.outcome // empty')" || out=""
  case "$out" in reset|alreadyRedeemed|nothingToReset|noCredit) ;;
    *) cr_die "no answer from Codex, so the reset may or may not have gone through. Run 'cr reset $name' again: it will not use a second one" ;;
  esac
  ( cr_config_update '(.accounts[]|select(.name==$n)) |= (if .resetKey.key == $k then del(.resetKey) else . end)' \
    --arg n "$name" --arg k "$key" ) || true
  CR_POLL_QUIET=1 cr_poll_usage "$name" >/dev/null || true
  case "$out" in
    reset) cr_say "Limits reset for '$name'." ;;
    alreadyRedeemed) cr_say "Your earlier reset for '$name' went through. No other one was used." ;;
    nothingToReset) cr_die "'$name' has no limit to reset right now. Nothing was used" ;;
    noCredit) cr_die "'$name' has no usage limit resets available" ;;
  esac
}
cr_cmd_remove() {
  local name="${1:-}"; [[ -z "$name" ]] && cr_die "usage: cr remove <name>"
  cr_account_exists "$name" || cr_die "unknown account: $name"
  local kind provider dir
  kind="$(cr_account_kind "$name")"; provider="$(cr_account_provider "$name")"
  dir="$(cr_account_dir "$name" 2>/dev/null || true)"
  cr_say_leftovers "$name" "$kind" "$provider" "$dir"
  while IFS= read -r dir; do cr_say_leftovers "$name" "$kind" "$provider" "$dir"; done < <(cr_spare_dirs "$name")
  cr_config_update 'del(.accounts[] | select(.name==$n))'"$CR_JQ_UNPIN" --arg n "$name"
  cr_say "Unregistered '$name'."
}

# Undo the installation. Conversations move to ~/.claude first; folders and
# credentials are left for the user to delete.
cr_cmd_uninstall() {
  if [[ "${1:-}" != "--yes" ]]; then
    cr_say "This will move every account's Claude conversations to ${CR_CLAUDE_HOME}, stop the"
    cr_say "menu-bar refresh, and remove the 'cr' command. Your ~/.claude, ~/.codex and other logins stay."
    cr_say "Go ahead with:  cr uninstall --yes"
    return 0
  fi
  local name d IFS=$'\n'
  for name in $(cr_config_read | jq -r '.accounts[].name'); do
    cr_say ""; cr_say "$name:"
    cr_say_leftovers "$name" "$(cr_account_kind "$name")" "$(cr_account_provider "$name")" "$(cr_account_dir "$name" 2>/dev/null || true)"
    for d in $(cr_spare_dirs "$name"); do cr_say_leftovers "$name" subscription claude "$d"; done
  done
  if [[ -f "${CLAWROUTER_LAUNCH_AGENTS_DIR:-$HOME/Library/LaunchAgents}/com.clawrouter.refresh.plist" ]]; then
    cr_cmd_menubar uninstall || true
  fi
  IFS=:
  for d in $PATH; do
    if [[ -L "$d/cr" && "$d/cr" -ef "$CR_DIR/cr" ]]; then rm -f "$d/cr" && cr_say "Removed $d/cr"; fi
  done
  cr_say ""
  cr_say "Left in place: $CR_HOME (accounts and settings) and $CR_DIR (the program)."
}

cr_cmd_use() {
  local name="${1:-}"; [[ -z "$name" ]] && cr_die "usage: cr use <name>  (or: cr use --clear)"
  local provider="${CR_PROVIDER:-claude}"
  if [[ "$name" == "--clear" || "$name" == "none" ]]; then
    if [[ "$provider" == "claude" ]]; then
      cr_config_update 'del(.defaultAccount)'
    else
      cr_config_update '.providers = (.providers // {}) | .providers[$p] = (.providers[$p] // {}) | del(.providers[$p].defaultAccount)' --arg p "$provider"
    fi
    cr_say "Cleared pinned $provider account. Routing now follows the '$(cr_provider_selection "$provider")' policy."
    return 0
  fi
  cr_account_exists "$name" || cr_die "unknown account: $name"
  [[ "$(cr_account_provider "$name")" == "$provider" ]] || cr_die "account '$name' belongs to provider '$(cr_account_provider "$name")', not '$provider'"
  if [[ "$provider" == "claude" ]]; then
    cr_config_update '.defaultAccount = $n' --arg n "$name"
  else
    cr_config_update '.providers = (.providers // {}) | .providers[$p] = (.providers[$p] // {}) | .providers[$p].defaultAccount = $n' --arg p "$provider" --arg n "$name"
  fi
  cr_say "Pinned $provider account '$name'. (Undo with: cr --provider $provider use --clear)"
}

cr_cmd_unuse() { cr_cmd_use --clear; }

cr_cmd_policy() {
  local p="${1:-}" provider="${CR_PROVIDER:-claude}"
  case "$p" in
    round-robin|lru|random|usage-aware)
      if [[ "$provider" == "claude" ]]; then
        cr_config_update '.selection = $v' --arg v "$p"
      else
        cr_config_update '.providers = (.providers // {}) | .providers[$provider] = (.providers[$provider] // {}) | .providers[$provider].selection = $v' \
          --arg provider "$provider" --arg v "$p"
      fi
      cr_say "$provider selection policy set to '$p'." ;;
    "") cr_say "Current $provider policy: $(cr_provider_selection "$provider")" ;;
    *) cr_die "unknown policy '$p' (round-robin|lru|random|usage-aware)" ;;
  esac
}

# Tune routing knobs:  cr config [provider claude|codex | exhausted-at <pct> | auto-refresh on|off | ttl <sec>]
cr_cmd_config() {
  cr_ensure_home
  local key="${1:-}" val="${2:-}"
  case "$key" in
    "" )
      local c; c="$(cr_config_read)"
      cr_say "routing config:"
      cr_say "  provider      $(cr_default_provider)   (what a plain 'cr' runs)"
      cr_say "  plain         $(printf '%s' "$c" | jq -r '.plain // "chief"')   (what 'cr' alone opens: chief | session)"
      cr_say "  exhausted-at  $(printf '%s' "$c" | jq -r '.exhaustedAtPct // 100')%   (skip accounts at/above this usage)"
      cr_say "  auto-refresh  $(printf '%s' "$c" | jq -r 'if .autoRefreshUsage == false then "off" else "on" end')   (poll usage before routing when stale)"
      cr_say "  ttl           $(printf '%s' "$c" | jq -r '.usageTtlSeconds // 900')s   (how long cached usage stays fresh)"
      cr_say "  auto-switch   $(printf '%s' "$c" | jq -r '. as $c | .autoSwitch // {} | (if .on then "on" else "off" end) + ", at \(.at // 95)%, to " + (if .accounts then [.accounts[] as $l | [$c.accounts[] | select(.loginId == $l) | .name][0] // "a removed login"] | join(", ") else "any account" end)')   (move open Claude and Codex sessions near the limit)"
      cr_say "  watch-at      $(printf '%s' "$c" | jq -r '.watchAtPct // 90')%   (hand off when usage reaches this % in watch mode)"
      cr_say "  watch-interval $(printf '%s' "$c" | jq -r '.watchIntervalSeconds // 120')s  (poll interval in watch mode)"
      cr_say "  watch-idle    $(printf '%s' "$c" | jq -r '.watchIdleSeconds // 30')s   (seconds of session inactivity before handing off)"
      ;;
    provider)
      cr_validate_provider "$val" || cr_die "usage: cr config provider claude|codex|devin|cursor|gemini|antigravity|grok|opencode"
      cr_config_update '.defaultProvider = $v' --arg v "$val"
      cr_say "A plain 'cr' now runs $val." ;;
    plain)
      case "$val" in
        chief)   cr_config_update 'del(.plain)'; cr_say "'cr' alone opens the chief." ;;
        session) cr_config_update '.plain = "session"'; cr_say "'cr' alone opens a normal session. The chief: cr chief" ;;
        *) cr_die "usage: cr config plain chief|session" ;;
      esac ;;
    exhausted-at)
      [[ "$val" =~ ^[0-9]+$ ]] || cr_die "usage: cr config exhausted-at <0-100>"
      cr_config_update '.exhaustedAtPct = ($v|tonumber)' --arg v "$val"
      cr_say "Accounts at/above ${val}% usage will be skipped by rotation." ;;
    auto-refresh)
      case "$val" in
        on|true)  cr_config_update '.autoRefreshUsage = true';  cr_say "Auto-refresh on." ;;
        off|false) cr_config_update '.autoRefreshUsage = false'; cr_say "Auto-refresh off (run 'cr usage' to update manually)." ;;
        *) cr_die "usage: cr config auto-refresh on|off" ;;
      esac ;;
    ttl)
      [[ "$val" =~ ^[0-9]+$ ]] || cr_die "usage: cr config ttl <seconds>"
      cr_config_update '.usageTtlSeconds = ($v|tonumber)' --arg v "$val"
      cr_say "Usage cache TTL set to ${val}s." ;;
    auto-switch)
      case "$val" in
        on)  cr_config_update '.autoSwitch.on = true'
             cr_say "Open Claude sessions, and Codex sessions you start with cr from now on, will move to the account with the most room at $(cr_config_read | jq -r '.autoSwitch.at // 95')% usage."
             [[ -f "${CLAWROUTER_LAUNCH_AGENTS_DIR:-$HOME/Library/LaunchAgents}/com.clawrouter.refresh.plist" ]] \
               || cr_warn "this needs the background refresh. Turn it on: cr menubar install" ;;
        off) cr_config_update '.autoSwitch.on = false'; cr_say "Automatic switching is off." ;;
        *) cr_die "usage: cr config auto-switch on|off" ;;
      esac ;;
    auto-switch-at)
      [[ "$val" =~ ^[0-9]+$ && "$val" -ge 1 && "$val" -le 100 ]] || cr_die "usage: cr config auto-switch-at <1-100>"
      cr_config_update '.autoSwitch.at = ($v|tonumber)' --arg v "$val"
      cr_say "Automatic switching happens at ${val}% usage." ;;
    auto-switch-accounts)
      shift; [[ $# -gt 0 ]] || cr_die "usage: cr config auto-switch-accounts all | <account>…"
      if [[ "$*" == all ]]; then cr_config_update 'del(.autoSwitch.accounts)'; cr_say "Switching between all Claude accounts."; return; fi
      local a        # kept as logins: a name can get another login with /login
      for a in "$@"; do
        cr_account_exists "$a" || cr_die "unknown account: $a (try: cr list)"
        [[ "$(cr_account_provider "$a")" == claude && "$(cr_account_kind "$a")" == subscription ]] || cr_die "'$a' is not a Claude subscription account"
        cr_config_read | jq -e --arg n "$a" '.accounts[]|select(.name==$n)|.loginId' >/dev/null || cr_die "run this first: cr usage $a"
      done
      cr_config_update '.autoSwitch.accounts = [.accounts[] | select(.name | IN($v[])) | .loginId]' --argjson v "$(printf '%s\n' "$@" | jq -Rn '[inputs]')"
      cr_say "Automatic switching only moves to: $*" ;;
    watch-at)
      [[ "$val" =~ ^[0-9]+$ ]] || cr_die "usage: cr config watch-at <0-100>"
      cr_config_update '.watchAtPct = ($v|tonumber)' --arg v "$val"
      cr_say "Watch mode will hand off at ${val}% usage." ;;
    watch-interval)
      [[ "$val" =~ ^[0-9]+$ && "$val" -ge 1 ]] || cr_die "usage: cr config watch-interval <positive integer seconds>"
      cr_config_update '.watchIntervalSeconds = ($v|tonumber)' --arg v "$val"
      cr_say "Watch poll interval set to ${val}s." ;;
    watch-idle)
      [[ "$val" =~ ^[0-9]+$ && "$val" -ge 1 ]] || cr_die "usage: cr config watch-idle <positive integer seconds>"
      cr_config_update '.watchIdleSeconds = ($v|tonumber)' --arg v "$val"
      cr_say "Watch idle threshold set to ${val}s." ;;
    *) cr_die "unknown config key '$key' (provider | plain | exhausted-at | auto-refresh | ttl | auto-switch | auto-switch-at | auto-switch-accounts | watch-at | watch-interval | watch-idle)" ;;
  esac
}

cr_cmd_list() {
  cr_ensure_home
  local rows; rows="$(cr_config_read)"
  if [[ "$(printf '%s' "$rows" | jq '.accounts|length')" -eq 0 ]]; then
    cr_say "No accounts yet. Add one with:  cr login"
    cr_say "Or add the account you already use:  cr add-current"
    return 0
  fi
  local claude_pinned codex_pinned
  claude_pinned="$(printf '%s' "$rows" | jq -r '.defaultAccount // empty')"
  codex_pinned="$(printf '%s' "$rows" | jq -r '.providers.codex.defaultAccount // empty')"
  # Build the table uncolored (so `column -t` aligns on true widths), then tint
  # only whole lines afterwards — header bold, backend rows yellow, pinned row bold.
  local table
  table="$(printf '%s\n' "$rows" | jq -r '. as $c |
    "NAME\tPROVIDER\tKIND\tEMAIL / ENDPOINT\tPLAN / MODEL\tLAST USED\tUSAGE\tON\tROTATES",
    (.accounts[] |
      ( (.kind // "subscription") ) as $k |
      ((.provider // "claude")) as $p |
      [ (if .name == (if $p == "claude" then $c.defaultAccount else $c.providers[$p].defaultAccount end) then "★ "+.name else .name end),
        $p,
        $k,
        (if $k=="backend" then (.baseUrl // "?" | sub("^https?://";""))
         elif $k=="api" then "(api key)"
         else (.email // "?") end),
        (if $k=="backend" then (.model // "?")
         elif $k=="api" then "api-key"
         else (.plan // "?") end),
        (if (.lastUsed // 0) == 0 then "never" else (.lastUsed/1000 | strftime("%Y-%m-%d %H:%M")) end),
        (if .usagePct == null then "-" else "\(.usagePct|floor)%" end),
        (if .enabled == false then "paused" elif .loginExpired == true then "needs login" else "yes" end),
        (if $k=="backend" then "explicit-only"
         elif $k=="api" then (if .rotate == true then "yes" else "explicit-only" end)
         else (if .enabled == false or .loginExpired == true then "no" else "yes" end) end)
      ] | @tsv)' | column -t -s $'\t')"

  printf '\n' >&2
  local first=1 line
  while IFS= read -r line; do
    if ((first)); then
      printf '  %s%s%s\n' "$C_BOLD" "$line" "$C_RESET" >&2; first=0
    elif [[ "$line" == *"backend"* ]]; then
      printf '  %s%s%s\n' "$C_YELLOW" "$line" "$C_RESET" >&2
    elif [[ "$line" == *" api "* ]]; then
      printf '  %s%s%s\n' "$C_CYAN" "$line" "$C_RESET" >&2
    elif [[ "$line" == "★ "* ]]; then
      printf '  %s%s%s\n' "$C_BOLD" "$line" "$C_RESET" >&2
    else
      printf '  %s\n' "$line" >&2
    fi
  done <<< "$table"
  printf '\n  %sclaude%s policy=%s%s%s%s' "$C_DIM" "$C_RESET" "$C_CYAN" "$(cr_provider_selection claude)" "$C_RESET" "$([[ -n "$claude_pinned" ]] && printf ' pinned=%s' "$claude_pinned")" >&2
  printf '    %scodex%s policy=%s%s%s%s\n' "$C_DIM" "$C_RESET" "$C_CYAN" "$(cr_provider_selection codex)" "$C_RESET" "$([[ -n "$codex_pinned" ]] && printf ' pinned=%s' "$codex_pinned")" >&2
  printf '\n' >&2
}

cr_cmd_usage() {
  cr_ensure_home
  cr_require_deps
  local plain=0
  if [[ "${1:-}" == "--plain" ]]; then plain=1; shift; fi
  local name="${1:-}"
  [[ -n "$name" ]] && { cr_account_exists "$name" || cr_die "unknown account: $name"; }

  # api-key accounts have no usage windows — handle before any curl requirement.
  if [[ -n "$name" ]]; then
    local kind; kind="$(cr_account_kind "$name" 2>/dev/null || true)"
    if [[ "$kind" == "api" ]]; then
      cr_say "$name: api-key account — pay-per-token, no usage windows"
      return 0
    fi
  fi

  if [[ "${CR_PROVIDER:-claude}" == "claude" ]]; then
    cr_have curl || cr_die "cr usage needs curl"
  fi

  if [[ "$plain" -eq 1 ]]; then
    if [[ -n "$name" ]]; then
      if ! cr_poll_account "$name" >&2; then
        [[ "${CR_PROVIDER:-claude}" == "codex" ]] && return 0
        return 1
      fi
    else
      local a; while IFS= read -r a; do cr_poll_account "$a" >&2 || true; done < <(cr_subscription_accounts "${CR_PROVIDER:-claude}")
    fi
  else
    if ! cr_render_meters "$name"; then
      [[ "${CR_PROVIDER:-claude}" == "codex" ]] && return 0
      return 1
    fi
  fi
}

# Make a session owned by one account resumable under another (explicit command).
#   cr adopt <session-id> <target-account>
cr_cmd_adopt() {
  local sid="${1:-}" target="${2:-}"
  [[ -z "$sid" || -z "$target" ]] && cr_die "usage: cr adopt <session-id> <target-account>"
  cr_ensure_home
  cr_account_exists "$target" || cr_die "unknown target account: $target"
  [[ "$(cr_account_provider "$target")" == "claude" ]] || cr_die "Codex sessions cannot be adopted across account homes; use native 'codex resume'"
  [[ "$(cr_account_kind "$target")" == "backend" ]] && cr_die "backends don't store sessions; pick a subscription or api account"

  local rc=0
  cr_link_session "$sid" "$target" || rc=$?
  case $rc in
    0) cr_say "Adopted session ${sid:0:8}… → '${target}' (symlinked, shared history)."
       cr_say "Resume it under the target with:  cr @${target} --resume ${sid}" ;;
    2) cr_die "'$target' already owns that session" ;;
    *) cr_die "no account owns session ${sid} (nothing to adopt)" ;;
  esac
}

cr_cmd_status() {
  cr_ensure_home
  local provider="${CR_PROVIDER:-claude}"

  # Parse flags in any order: --refresh / -r, --json, --quiet (any combination).
  local want_json=0 do_refresh=0 want_quiet=0 providers="$provider"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --refresh|-r) do_refresh=1; shift ;;
      --json)       want_json=1; shift ;;
      --quiet)      want_quiet=1; shift ;;
      --all)        providers="claude codex devin $CR_TOOLS"; shift ;;
      *)            cr_die "cr status: unknown flag '$1' (--refresh, --all, --json, --quiet)" ;;
    esac
  done

  # Optional: refresh live usage before drawing (otherwise use cached snapshot).
  # In --json mode we suppress the human "refreshing" line (send nothing to stdout).
  if [[ "$do_refresh" -eq 1 ]]; then
    [[ "$want_json" -eq 0 && "$want_quiet" -eq 0 ]] && cr_say "${C_DIM}refreshing usage…${C_RESET}"
    local pr
    case "$providers" in *devin*) cr_devin_adopt ;; esac
    for pr in $providers; do
      ! cr_is_tool "$pr" || cr_tool_adopt "$pr" || true
      cr_subscription_accounts "$pr" | CR_POLL_QUIET=1 cr_poll_many
      [[ "$pr" != claude ]] || while IFS= read -r pr; do cr_poll_balance "$pr" </dev/null || true; done < <(cr_boundless_accounts)
    done
  fi
  # --quiet: refresh (if asked) and exit silently. The launchd agent uses this
  # so its log file does not grow by a full dashboard every poll interval.
  if [[ "$want_quiet" -eq 1 ]]; then
    [[ "$do_refresh" -eq 0 || "$providers" != *claude* ]] || cr_autoswitch
    return 0
  fi

  if [[ "$want_json" -eq 1 ]]; then
    if [[ "$providers" == "$provider" ]]; then cr_emit_status_json; return 0; fi
    local p; for p in $providers; do CR_PROVIDER="$p"; cr_emit_status_json; done | jq -s .   # --all: a list
    return 0
  fi

  local policy def n
  policy="$(cr_provider_selection "$provider")"
  def="$(cr_provider_pinned "$provider")"
  n="$(cr_enabled_accounts "$provider" | grep -c . || true)"
  printf '\n  %sprovider%s %s%s%s    %spolicy%s %s%s%s    %saccounts%s %s%s%s%s\n' \
    "$C_GREY" "$C_RESET" "$C_BOLD" "$provider" "$C_RESET" \
    "$C_GREY" "$C_RESET" "$C_CYAN" "$policy" "$C_RESET" \
    "$C_GREY" "$C_RESET" "$C_BOLD" "$n" "$C_RESET" \
    "$([[ -n "$def" ]] && printf '    %spinned%s %s%s%s' "$C_GREY" "$C_RESET" "$C_YELLOW" "$def" "$C_RESET")" >&2
  if [[ "$n" -gt 0 ]]; then
    local pick note
    if [[ -n "$def" ]]; then pick="$def"; note="pinned via 'cr use'"
    elif [[ "$policy" == lru ]]; then pick="$(cr_peek lru "$provider")"; note="would pick now"
    elif [[ "$policy" == usage-aware ]]; then pick="$(cr_peek usage-aware "$provider")"; note="most headroom"
    else pick=""; note="next in rotation — run a plain 'cr' to advance"; fi
    if [[ -z "$def" && -z "$(cr_available_accounts "$provider")" ]]; then note="every account is full or signed out"; fi
    if [[ -n "$pick" ]]; then
      printf '  %snext%s   %s◆ %s%s %s(%s)%s\n' \
        "$C_GREY" "$C_RESET" "$C_ACCENT$C_BOLD" "$pick" "$C_RESET" "$C_DIM" "$note" "$C_RESET" >&2
    else
      printf '  %snext%s   %s%s%s\n' "$C_GREY" "$C_RESET" "$C_DIM" "$note" "$C_RESET" >&2
    fi
  fi

  # Per-account usage dashboard (cached; pass --refresh to poll live first).
  printf '\n' >&2
  if ! cr_render_cached_bars; then
    printf '  %sno usage cached yet — run %scr usage%s%s or %scr status --refresh%s\n\n' \
      "$C_DIM" "$C_CYAN" "$C_RESET$C_DIM" "" "$C_CYAN" "$C_RESET" >&2
  fi
}

# What is on this computer: which tools are installed, who is signed in to them,
# and whether cr has that login already. Changes nothing.
#   cr scan [provider]
cr_cmd_scan() {
  local p tmp all="claude codex devin $CR_TOOLS"
  if [[ $# -gt 0 ]]; then
    cr_validate_provider "$1" || cr_die "usage: cr scan [claude|codex|devin|cursor|gemini|antigravity|grok|opencode]"
    cr_scan_one "$1"; return
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/cr-scan.XXXXXX")" || cr_die "could not create a temporary folder"
  for p in $all; do cr_scan_one "$p" > "$tmp/$p" & done
  wait
  for p in $all; do cat "$tmp/$p"; done | jq -s .
  rm -rf "$tmp"
}

cr_scan_one() {  # <provider>
  local p="$1" installed=true signed=null raw='{}' rc=0 id lid=""
  case "$p" in
    claude) cr_find_claude >/dev/null || installed=false
      if id="$(cr_claude_identity "")" && cr_read_credentials "" | jq -e '(.claudeAiOauth.accessToken // "") != ""' >/dev/null 2>&1; then
        lid="$(cr_claude_login_id "")"
        signed=true; raw="$(jq -n --arg i "$id" '$i | split("\t") | {email: .[0], planType: .[1]}')"
      else signed=false; fi ;;
    codex)
      if ! cr_find_codex >/dev/null; then installed=false; signed=false
      elif raw="$(cr_codex_read_account "" | jq -c '.account | {email, planType: (.planType // (if .type == "apiKey" then "API key" else null end)), in: (. != null)}')"; then
        signed="$(jq .in <<<"$raw")"
      else raw='{}'; fi ;;
    *)
      if [[ "$p" == devin ]]; then cr_find_devin >/dev/null || installed=false
        raw="$(cr_fetch_devin_usage_raw "")" || rc=$?
      else cr_find_tool "$p" >/dev/null || installed=false
        raw="$(cr_fetch_tool_usage_raw "$p" "")" || rc=$?; fi
      case "$rc" in 0) signed=true ;; 3) signed=false ;; esac        # else it could not be checked
      [[ "$installed" == true || "$rc" == 0 ]] || signed=false ;;
  esac
  [[ -n "$raw" ]] || raw='{}'
  cr_config_read | jq -c --arg p "$p" --argjson i "$installed" --argjson s "$signed" --argjson raw "$raw" --arg lid "$lid" "$CR_JQ"'
    [.accounts[] | select((.provider // "claude") == $p and .kind != "backend")] as $mine
    | {provider: $p, installed: $i, signedIn: $s, email: ($raw.email // null),
       plan: ({provider: $p, plan: $raw.planType} | cr_plan),
       added: any($mine[]; .configDir == null and (.kind // "subscription") != "backend" and ($p == "codex" or .kind != "api")
         and ($lid == "" or .loginId == null or .loginId == $lid)),
       accounts: ($mine | length)}'
}

# Emit a single JSON object to stdout describing the current routing state.
# Reads ONLY cached config — no network. Called by cr_cmd_status when --json is set.
# Schema version 1: bump when fields change in a breaking way.
cr_emit_status_json() {
  local cfg generated_at provider policy pinned exhausted_pct ttl_s
  cfg="$(cr_config_read)"
  provider="${CR_PROVIDER:-claude}"
  generated_at="$(date -u +%FT%TZ)"
  policy="$(cr_provider_selection "$provider")"
  pinned="$(cr_provider_pinned "$provider")"
  exhausted_pct="$(printf '%s' "$cfg" | jq -r '.exhaustedAtPct // 100')"
  ttl_s="$(printf '%s' "$cfg" | jq -r '.usageTtlSeconds // 900')"

  # Compute next pick WITHOUT advancing the round-robin cursor.
  # cr_select_lru and cr_select_usage_aware are pure reads; safe to call.
  # cr_select_round_robin advances the cursor — must NOT be called here.
  local next_name="" next_note=""
  if [[ -n "$pinned" ]]; then
    next_name="$pinned"
    next_note="pinned via 'cr use'"
  elif [[ "$policy" == lru ]]; then
    next_name="$(cr_select_lru "$provider" 2>/dev/null || true)"
    next_note="would pick now"
  elif [[ "$policy" == usage-aware ]]; then
    next_name="$(cr_select_usage_aware "$provider" 2>/dev/null || true)"
    next_note="most headroom"
  elif [[ "$policy" == random ]]; then
    next_name=""
    next_note="picked randomly at launch"
  else
    next_name=""
    next_note="next in rotation — run a plain 'cr' to advance"
  fi

  # Every judgement about usage comes from the shared definitions in $CR_JQ, so
  # this always agrees with routing.
  printf '%s' "$cfg" | jq -S \
    --arg schema       "1" \
    --arg generatedAt  "$generated_at" \
    --arg provider     "$provider" \
    --arg policy       "$policy" \
    --arg pinned       "$pinned" \
    --argjson exhaustedAtPct "$exhausted_pct" \
    --argjson ttlSeconds     "$ttl_s" \
    --arg nextName     "$next_name" \
    --arg nextNote     "$next_note" \
    "$CR_JQ"'
    {
      schema: ($schema | tonumber),
      generatedAt: $generatedAt,
      provider: $provider,
      policy: $policy,
      pinned: (if $pinned == "" then null else $pinned end),
      exhaustedAtPct: $exhaustedAtPct,
      ttlSeconds: $ttlSeconds,
      autoSwitch: {on: (.autoSwitch.on == true), at: (.autoSwitch.at // 95)},
      next: {
        name: (if $nextName == "" then null else $nextName end),
        note: $nextNote
      },
      accounts: [
        .accounts[] | select((.provider // "claude") == $provider) |
        . as $acct |
        ($acct.kind // "subscription") as $kind |
        (if   $kind == "subscription" then true
         elif $kind == "api" then ($acct.rotate == true)
         else false
         end) as $rotate |
        ($acct | cr_in_rotation($provider) and .loginExpired != true) as $inRotation |
        ($acct.usagePct) as $usagePct |
        ($acct | cr_full($exhaustedAtPct)) as $exhausted |
        (($acct.usage.checkedAt // null) | if . then (. / 1000 | todate) else null end) as $checkedAt |
        ($checkedAt == null or ($acct | cr_fresh | not)) as $stale |
        {
          name: $acct.name,
          provider: ($acct.provider // "claude"),
          kind: $kind,
          email: ($acct.email // null),
          workspace: ($acct.workspace // null),
          plan: ($acct | cr_plan),
          enabled: ($acct.enabled != false),
          loginExpired: ($acct.loginExpired == true),
          rotate: $rotate,
          inRotation: $inRotation,
          usagePct: $usagePct,
          exhausted: $exhausted,
          checkedAt: $checkedAt,
          stale: $stale,
          resetCredits: ($acct.usage.resetCredits // null),
          extraUsd: ($acct.usage.extraUsd // null),
          mainLogin: ($provider == "claude" and $kind == "subscription" and $acct.configDir == null),
          windows: [
            ($acct | cr_windows)[] |
            ( (.used + 0.5 | floor) | if . < 0 then 0 elif . > 100 then 100 else . end ) as $usedInt |
            ( (100 - .used + 0.5 | floor) | if . < 0 then 0 elif . > 100 then 100 else . end ) as $leftInt |
            {
              label: .label,
              usedPct: $usedInt,
              leftPct: $leftInt,
              resetsAt: (.resets // null),
              rolledOver: cr_rolled_over
            }
          ]
        }
      ]
    }
    '
}

cr_doctor() {
  local name="${1:-}"
  local check
  check() {
    local a dir svc kc kind provider
    a="$1"
    kind="$(cr_account_kind "$a")"
    provider="$(cr_account_provider "$a")"
    if [[ "$provider" == "codex" ]]; then
      dir="$(cr_account_dir "$a" 2>/dev/null || true)"
      local codex; codex="$(cr_find_codex 2>/dev/null || true)"
      if [[ -z "$codex" ]]; then
        kc="codex CLI MISSING"
      elif (cr_codex_prepare_env "$dir"; "$codex" login status >/dev/null 2>&1); then
        kc="ok"
      else
        kc="MISSING (run: cr login $a)"
      fi
      cr_say "  $a: provider=codex  kind=$kind  dir=${dir:-~/.codex}  login=$kc"
      return
    fi
    if [[ "$provider" == "devin" ]]; then
      dir="$(cr_account_dir "$a" 2>/dev/null || true)"; local rc=0
      cr_fetch_devin_usage_raw "$dir" >/dev/null || rc=$?
      case "$rc" in 0) kc=ok ;; 3) kc="MISSING (run: cr login $a)" ;; *) kc="could not check" ;; esac
      cr_say "  $a: provider=devin  dir=${dir:-(its own)}  login=$kc"
      return
    fi
    if cr_is_tool "$provider"; then
      dir="$(cr_account_dir "$a" 2>/dev/null || true)"; local rc=0
      if [[ "$kind" == api ]]; then cr_backend_key "$a" >/dev/null 2>&1 || rc=3
      else cr_fetch_tool_usage_raw "$provider" "$dir" >/dev/null || rc=$?; fi
      case "$rc" in 0) kc=ok ;; 3) kc="MISSING (run: cr login $a)" ;; *) kc="could not check" ;; esac
      cr_say "  $a: provider=$provider  kind=$kind  dir=${dir:-(its own)}  login=$kc"
      return
    fi
    if [[ "$kind" == "backend" ]]; then
      if cr_backend_key "$a" >/dev/null 2>&1; then kc="ok"; else kc="MISSING (re-run: cr add-backend)"; fi
      cr_say "  $a: backend  key=$kc  (explicit-only, not in rotation)"
      return
    fi
    if [[ "$kind" == "api" ]]; then
      dir="$(cr_account_dir "$a" 2>/dev/null || true)"
      if cr_backend_key "$a" >/dev/null 2>&1; then kc="ok"; else kc="MISSING (re-run: cr add-api $a)"; fi
      local rot; rot="$(cr_config_read | jq -r --arg n "$a" '.accounts[]|select(.name==$n)|.rotate // false')"
      local rot_note; [[ "$rot" == "true" ]] && rot_note="in rotation" || rot_note="explicit-only"
      cr_say "  $a: api  dir=${dir:-(none)}  key=$kc  ($rot_note)"
      return
    fi
    dir="$(cr_account_dir "$a")"
    if ! cr_keychain_present "$dir"; then kc="MISSING (run: cr login $a)"
    elif cr_config_read | jq -e --arg n "$a" '.accounts[]|select(.name==$n)|.loginExpired == true' >/dev/null; then kc="EXPIRED (run: cr login $a)"
    else kc="ok"; fi
    svc="$(cr_keychain_service "$dir")"
    cr_say "  $a: dir=${dir:-~/.claude (open sessions)}  keychain[$svc]=$kc"
  }
  cr_ensure_home
  if [[ -n "$name" ]]; then
    cr_account_exists "$name" || cr_die "unknown account: $name"
    cr_say "doctor:"; check "$name"
  else
    cr_say "doctor:"
    local a; while IFS= read -r a; do check "$a"; done < <(cr_config_read | jq -r '.accounts[].name')
  fi
}

# Forward to menubar/agent.sh, mapping "refresh" → "kick" as a friendly alias.
# Always macOS-only: if agent.sh is missing, die with a clear message.
cr_cmd_menubar() {
  local agent_sh="${CR_DIR}/menubar/agent.sh"
  if [[ ! -f "$agent_sh" ]]; then
    cr_die "menubar/agent.sh not found — is this a full Claw Router install at ${CR_DIR}?"
  fi

  local action="${1:-status}"; shift || true
  # Map "refresh" → "kick" for user-friendly naming.
  [[ "$action" == "refresh" ]] && action="kick"

  CLAWROUTER_PROVIDER="${CLAWROUTER_PROVIDER:-$CR_PROVIDER}" CLAWROUTER_CR="${CLAWROUTER_CR:-$CR_DIR/cr}" \
    CR_HOME="$CR_HOME" bash "$agent_sh" "$action" "$@"
}

cr_cmd_help() {
  local b="$C_BOLD" d="$C_DIM" r="$C_RESET" a="$C_ACCENT" cy="$C_CYAN" gn="$C_GREEN" gy="$C_GREY"
  # cmd col desc — aligns the description column with padding.
  cmd() { printf '  %s%-30s%s %s%s%s\n' "$cy" "$1" "$r" "$gy" "$2" "$r" >&2; }
  head() { printf '\n%s%s%s\n' "$b" "$1" "$r" >&2; }
  ex()  { printf '  %s%-36s%s %s%s%s\n' "$gn" "$1" "$r" "$d" "$2" "$r" >&2; }

  printf '\n  %s🦞 Claw Router%s %s(cr)%s  %s— route isolated Claude Code and OpenAI Codex accounts%s\n' \
    "$a$b" "$r" "$d" "$r" "$d" "$r" >&2

  head "Launch"
  cmd "cr"                "the chief: one agent that runs your projects through other agents"
  cmd "cr claude [args]"  "a normal Claude session, on an account picked by policy (cr <claude args> too)"
  cmd "cr codex [args]"   "pick a Codex account, then run codex"
  cmd "cr devin [args]"   "pick a Devin account, then run devin"
  cmd "cr <tool> [args]"  "the same for cursor, gemini, antigravity, grok or opencode (long form: --provider <tool>)"
  cmd "cr --account <name> [args]" "force a specific account for this run"
  cmd "cr @<name> [args]"           "shorthand for --account <name> (provider inferred)"
  cmd "cr -- ..."                  "everything after -- is passed to the provider CLI"
  cmd "cr -c  /  cr -r <id>"       "continue a conversation on the account that has it"
  cmd "cr --sandbox [args]"        "Claude-only router sandbox; Codex owns its native --sandbox"
  cmd "cr --watch [args]"          "Claude, Codex: restart on a fresher account near the usage limit"
  cmd "CR_ACCOUNT=<name> cr ..."   "account for this shell or project folder (e.g. in .envrc)"

  head "Projects"
  cmd "cr chief --new"          "open the chief with a new conversation"
  cmd "cr team"                 "what each project agent is doing"
  cmd "cr team open <name>"     "talk to one of them yourself (on this Mac)"
  cmd "cr team stop <name>"     "stop its turn; also: start, tell, report, ask, remove"

  head "Accounts"
  cmd "cr login"                   "sign in in the browser; a new login is added, a known one renewed"
  cmd "cr add <name>"              "the same, under a name you choose"
  cmd "cr codex login"  "the same for Codex"
  cmd "cr devin login"  "the same for Devin (also: cursor, grok, opencode)"
  cmd "cr --provider <tool> add-api <name>" "a cursor, gemini or grok account with an API key"
  cmd "cr add-backend boundless"   "Claude Code on Boundless models; shows the balance left"
  cmd "cr add-backend <name> ..."    "register an alt-model endpoint (e.g. DeepSeek)"
  cmd "cr add-api <name>"          "register an Anthropic API key (explicit-only by default)"
  cmd "cr rotate <name> on|off"    "opt an api-key account in/out of rotation"
  cmd "cr add-current [name]"      "add the account you already use, without a new login"
  cmd "cr relink [--all|<name>]"   "re-share skills/agents/plugins/hooks/MCP from ~/.claude into account(s)"
  cmd "cr login / logout <name>"   "(re)authenticate / sign out an account"
  cmd "cr rename <name> <new>"     "give an account another name"
  cmd "cr reset <name>" "use a usage limit reset (Claude, Codex)"
  cmd "cr switch <name>" "move open Claude or Codex sessions to this account"
  cmd "cr config auto-switch on" "do that by itself near the usage limit"
  cmd "cr disable / enable <name>" "pause an account / use it again"
  cmd "cr remove <name>"           "unregister an account (its conversations move to ~/.claude)"
  cmd "cr uninstall"               "remove cr and keep your conversations"
  cmd "cr list"                    "show all accounts (alias: accounts, ls)"

  head "Routing"
  cmd "cr policy <p>"              "round-robin | lru | random | usage-aware"
  cmd "cr use <name>"              "pin the account a plain 'cr' uses"
  cmd "cr use --clear  (unuse)"    "unpin; return to the rotation policy"
  cmd "cr config [key val]"        "tune provider / exhausted-at / auto-refresh / ttl / watch-at / …"
  cmd "cr status [--refresh|--json]" "dashboard / JSON usage (cached; --refresh polls live, --quiet is silent)"

  head "Sessions"
  cmd "cr adopt <id> <account>"    "manually link a Claude session into <account>"

  head "Inspect"
  cmd "cr usage [name]"            "usage meters per window (--plain = one line)"
  cmd "cr login --main"            "sign in to Claude itself, for the first account"
  cmd "cr scan"                    "JSON: which tools are here, signed in, and already added"
  cmd "cr cloud [--json]"          "sandbox providers of Cloudy Cloud, and what runs there"
  cmd "cr doctor [name]"           "verify dirs + keychain credentials"
  cmd "cr menubar <action>"        "background usage refresher for the menu-bar plugin (macOS launchd)"
  cmd "cr help"                    "this help"

  head "First-time setup"
  ex "cr add-current"               "add the account you already use"
  ex "cr login"                     "sign in to a 2nd subscription"
  ex "cr list"                      "confirm they're registered"
  ex 'cr -p "hello"'                "round-robins across them"

  head "Examples"
  ex 'cr -p "summarize this repo"'  "one-shot, account picked by policy"
  ex "cr --dangerously-skip-permissions" "any claude flag is forwarded as-is"
  ex 'cr @work -p "draft the PR"'     "force the 'work' subscription"
  ex 'cr @deepseek --model flash ...'   "use a backend (DeepSeek), explicit only"
  ex 'cr @work-key -p "…"'             "use an API key, billed per token (never auto-picked)"
  ex 'cr --provider codex -s workspace-write' "forward Codex native sandbox flags verbatim"
  ex "cr policy usage-aware && cr usage" "route to whichever has most headroom"

  printf '\n%s  Plain %scr%s%s runs your default provider. Select Codex with %scr --provider codex%s%s; backends are explicit-only.%s\n' \
    "$d" "$cy" "$r" "$d" "$cy" "$r" "$d" "$r" >&2
  printf '%s  The “which account” banner goes to stderr, so %scr -p%s%s output stays pipeable.%s\n\n' \
    "$d" "$cy" "$r" "$d" "$r" >&2
}

# ------------------------------------------------------------------------
# Dispatch
# ------------------------------------------------------------------------
main() {
  cr_require_deps

  if [[ "${1:-}" == scan ]]; then shift; cr_config_check; cr_cmd_scan "$@"; return; fi     # looks, and touches nothing
  if [[ "${1:-}" == cloud ]]; then shift; cr_cmd_cloud "$@"; return; fi
  case "${1:-}" in help|--help|-h) ;; *) cr_config_check; [[ ! -f "$CR_CONFIG" ]] || cr_main_sync ;; esac

  # Router flags count only before the first other argument, so nothing meant
  # for claude or codex is ever taken. `--` ends them explicitly.
  CR_PROVIDER="$(cr_default_provider 2>/dev/null)" || CR_PROVIDER="claude"
  CR_SANDBOX=0; CR_WATCH=0
  local provider_explicit=0 forced="" name="" launching=0 inferred
  while (($#)); do
    name=""
    case "$1" in
      --provider)
        [[ "${2:-}" != agy ]] || set -- "$1" antigravity "${@:3}"
        cr_validate_provider "${2:-}" || cr_die "--provider needs claude, codex, devin, cursor, gemini, antigravity, grok or opencode (got '${2:-}')"
        CR_PROVIDER="$2"; provider_explicit=1; shift 2 ;;
      claude|codex|devin|cursor|gemini|antigravity|agy|grok|opencode)      # `cr codex`: the same, shorter
        (( ! provider_explicit )) && [[ -z "$forced" ]] || break
        CR_PROVIDER="${1/#agy/antigravity}"; provider_explicit=1; shift ;;
      --account)
        [[ -n "${2:-}" ]] || cr_die "--account needs a name"
        [[ -z "$forced" ]] || cr_die "--account may be specified only once"
        name="$2"; shift 2 ;;
      @?*)
        [[ -z "$forced" ]] || break
        # `cr @README.md ...` mentions a file; an account name wins over it.
        if ! cr_account_exists "${1#@}" && [[ -e "${1#@}" ]]; then break; fi
        name="${1#@}"; shift ;;
      --watch) CR_WATCH=1; launching=1; shift ;;
      --sandbox)
        [[ "$CR_PROVIDER" == "claude" ]] || break      # Codex has its own --sandbox
        if (( ! provider_explicit )) && [[ -z "$forced" && -n "${CR_ACCOUNT:-}" \
          && "$(cr_account_provider "$CR_ACCOUNT")" == "codex" ]]; then break; fi
        CR_SANDBOX=1; launching=1; shift ;;
      --) launching=1
          [[ "$CR_PROVIDER" == devin ]] || shift      # `devin -- <prompt>` needs it
          break ;;
      *) break ;;
    esac
    if [[ -n "$name" ]]; then
      forced="$name"; launching=1
      cr_account_exists "$forced" || cr_die "unknown account: $forced (try: cr list)"
      inferred="$(cr_account_provider "$forced")"
      if (( provider_explicit )) && [[ "$CR_PROVIDER" != "$inferred" ]]; then
        cr_die "account '$forced' belongs to provider '$inferred', not '$CR_PROVIDER'"
      fi
      CR_PROVIDER="$inferred"
    fi
  done
  if [[ "$CR_SANDBOX" == 1 ]]; then
    [[ "$CR_PROVIDER" == "claude" ]] || cr_die "--sandbox before a Codex account is ambiguous; put Codex flags after the account name"
    cr_have cco || cr_die "--sandbox needs 'cco' (not found). Install it or drop --sandbox"
  fi

  [[ "$CR_PROVIDER" != devin ]] || { cr_ensure_home; cr_devin_adopt; }
  # Not for `status`: the menu runs it often, and asking Cursor takes a second.
  if cr_is_tool "$CR_PROVIDER"; then
    cr_ensure_home; case "${1:-}" in status|remove|rm|login|add|add-current|register-default) ;; *) cr_tool_adopt "$CR_PROVIDER" ;; esac
  fi

  local pending=0; [[ ! -f "$CR_SWITCH_FILE" ]] || pending=1
  case "${1:-}" in
    login|logout|remove|rm|rename|uninstall)
      (( launching )) || cr_switch_tidy now || cr_die "an account switch is not finished yet; try again in a moment" ;;
    *) cr_switch_tidy || true ;;
  esac
  (( ! pending )) || cr_main_sync      # it waits for a switch to settle
  if (( launching )); then cr_route "$forced" "$provider_explicit" "$@"; return; fi

  case "${1:-}" in
    add)              shift; cr_cmd_add "$@" ;;
    add-backend)      shift; cr_cmd_add_backend "$@" ;;
    add-api)          shift; cr_cmd_add_api "$@" ;;
    rotate)           shift; cr_cmd_rotate "$@" ;;
    add-current|register-default) shift; cr_cmd_register_default "$@" ;;
    relink)           shift; cr_cmd_relink "$@" ;;
    login)            shift; cr_cmd_login "$@" ;;
    logout)           shift; cr_cmd_logout "$@" ;;
    remove|rm)        shift; cr_cmd_remove "$@" ;;
    enable|disable)   cr_cmd_enable "$@" ;;
    rename)           shift; cr_cmd_rename "$@" ;;
    uninstall)        shift; cr_cmd_uninstall "$@" ;;
    list|accounts|ls) shift; cr_cmd_list ;;
    use)              shift; cr_cmd_use "$@" ;;
    unuse)            shift; cr_cmd_unuse ;;
    policy)           shift; cr_cmd_policy "$@" ;;
    config)           shift; cr_cmd_config "$@" ;;
    usage)            shift; cr_cmd_usage "$@" ;;
    reset)            shift; cr_cmd_reset "$@" ;;
    switch)           shift; cr_cmd_switch "$@" ;;
    adopt)            shift; cr_cmd_adopt "$@" ;;
    status)           shift; cr_cmd_status "$@" ;;
    scan)             shift; cr_cmd_scan "$@" ;;
    cloud)            shift; cr_cmd_cloud "$@" ;;
    team)             shift; cr_cmd_team "$@" ;;
    chief)            shift; [[ $# -eq 0 || "$*" == --new ]] || cr_die "usage: cr chief [--new]"; cr_chief_launch "$#" ;;
    menubar)          shift; cr_cmd_menubar "$@" ;;
    doctor)           shift; cr_doctor "${1:-}" ;;
    help|--help|-h)   cr_cmd_help ;;
    "")               # plain `cr`: with no accounts yet, show help instead of erroring
                      if [[ "$(cr_config_read | jq '.accounts|length')" -eq 0 ]]; then
                        cr_cmd_help; return
                      fi
                      # In a terminal, `cr` is the chief. `cr claude` is a normal session.
                      if (( ! provider_explicit )) && [[ -t 0 && -t 1 && "$CR_PROVIDER" == claude && -n "$(cr_enabled_accounts claude)" ]] \
                        && [[ -z "${CR_ACCOUNT:-}" || "$(cr_account_provider "$CR_ACCOUNT" 2>/dev/null)" == claude ]] \
                        && [[ "$(cr_config_read | jq -r .plain)" != session ]]; then cr_chief_launch 0; return; fi
                      cr_route "" "$provider_explicit" ;;
    *)                cr_route "" "$provider_explicit" "$@" ;;   # claude/codex args
  esac
}

# Launch with the account named on the command line, else $CR_ACCOUNT, else the
# pinned one, else by policy.  cr_route <forced> <provider was explicit> [args…]
cr_route() {
  local forced="$1" explicit="$2" theirs; shift 2
  if [[ -z "$forced" && -n "${CR_ACCOUNT:-}" ]]; then
    cr_account_exists "$CR_ACCOUNT" || cr_die "CR_ACCOUNT names an unknown account: $CR_ACCOUNT (try: cr list)"
    theirs="$(cr_account_provider "$CR_ACCOUNT")"
    # An explicit --provider for the other CLI is not about this account.
    if (( ! explicit )) || [[ "$theirs" == "$CR_PROVIDER" ]]; then
      forced="$CR_ACCOUNT"; CR_PROVIDER="$theirs"
    fi
  fi
  [[ -n "$forced" ]] || forced="$(cr_provider_pinned "$CR_PROVIDER")"
  cr_launch "$forced" "$@"
}

main "$@"
