#!/usr/bin/env bash
# switch.sh — put another Claude account behind the main login (~/.claude), so
# every session that is already open there moves over without a restart: Claude
# Code reads its stored login again about every 30 seconds.
# Requires common.sh and usage.sh. Bash 3.2 compatible.
#
# The two accounts trade places: logins are exchanged, never copied. A login's
# refresh token works once, so a second copy would sign the account out. Both
# logins are kept aside until the next background refresh, so that an exchange
# that was interrupted, or undone by a session saving its old login, is
# completed or taken back without losing either.

CR_SWITCH_SVC="claw-router-switch"
CR_SWITCH_FILE="$CR_HOME/switch.json"        # who and where; holds no secrets
CR_SWITCH_TOKENS="$CR_HOME/switch.tokens"    # only without a Keychain

# The person and organization a stored login belongs to (credentials on stdin).
cr_creds_login() {
  jq -r '.claudeAiOauth | select(.accountUuid and .organizationUuid) | "\(.accountUuid)/\(.organizationUuid)"' 2>/dev/null || true
}

# The account behind ~/.claude.
cr_main_account() {
  cr_config_read | jq -r '[.accounts[] | select((.provider // "claude") == "claude"
    and (.kind // "subscription") == "subscription" and .configDir == null) | .name][0] // empty'
}

# Does a running program use this account folder?
cr_dir_in_use() {
  local all
  all="$(ps -axwwE -o command 2>/dev/null || ps axeww -o command 2>/dev/null)" || return 0
  grep -qF -- "CLAUDE_CONFIG_DIR=$1 " <<<"$all "
}

cr_switch_tokens() {  # read | write <json> | drop
  local acct="${USER:-$(id -un)}"
  case "$1" in
    read)  if cr_have security; then security find-generic-password -s "$CR_SWITCH_SVC" -a "$acct" -w 2>/dev/null
           else cat "$CR_SWITCH_TOKENS" 2>/dev/null || return 44; fi ;;
    write) if cr_have security; then cr_keychain_set "$CR_SWITCH_SVC" "$acct" "$2"
           else ( umask 177; printf '%s' "$2" > "$CR_SWITCH_TOKENS" ); fi ;;
    drop)  if cr_have security; then security delete-generic-password -s "$CR_SWITCH_SVC" -a "$acct" >/dev/null 2>&1 || true; fi
           rm -f "$CR_SWITCH_TOKENS" "$CR_SWITCH_FILE" ;;
  esac
}

# Replace only the Claude login in a store; MCP logins next to it stay.
cr_put_login() {  # <dir> <claudeAiOauth json>
  local now
  now="$(cr_read_credentials "$1")" || return 1
  now="$(printf '%s\n%s\n' "$now" "$2" | jq -cs '.[0] + {claudeAiOauth: .[1]}')" || return 1
  cr_write_credentials "$1" "$now"
}

# Set who Claude Code says is signed in, under the lock it uses for this file.
cr_put_identity() {  # <dir> <oauthAccount json>
  local file="${1:-$HOME}/.claude.json" tmp i rc=1
  [[ ! -L "$file" ]] || file="$(python3 -I -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$file")" || return 1
  for ((i=0; i<100; i++)); do mkdir "$file.lock" 2>/dev/null && break; sleep 0.1; done
  (( i < 100 )) || return 1
  tmp="$file.cr.$$"
  if ( umask 177; jq --argjson o "$2" '.oauthAccount = $o' "$file" > "$tmp" ) && [[ -s "$tmp" ]] && mv -f "$tmp" "$file"; then rc=0; fi
  rm -f "$tmp"; rmdir "$file.lock" 2>/dev/null || true
  return "$rc"
}

# Record who is where: <main name> <other name> <dir> <main identity> <other identity>
cr_switch_record() {
  cr_put_identity "" "$4" && cr_put_identity "$3" "$5" || return 1
  ( cr_config_update '(.accounts[] | select(.name==$o)).configDir = $d | (.accounts[] | select(.name==$m)).configDir = null' \
    --arg m "$1" --arg o "$2" --arg d "$3" )
}

# Look after an earlier exchange, if there was one. Same results as finish.
cr_switch_settle() {
  local dir rc=0
  [[ -f "$CR_SWITCH_FILE" ]] || return 0
  dir="$(jq -r '.dir // empty' "$CR_SWITCH_FILE")"; [[ -n "$dir" ]] || return 1
  exec 5>>"$(cr_creds_lock_file "")" 6>>"$(cr_creds_lock_file "$dir")"
  if cr_flock 5 20 && cr_flock 6 20; then cr_switch_finish || rc=$?; else rc=1; fi
  exec 6>&- 5>&-
  (( rc != 0 )) || cr_switch_tokens drop
  return "$rc"
}

# Bring a started exchange to an end. 0: exchanged, or none was pending.
# 1: could not finish now; the next call goes on. 2: taken back.
# The caller holds the locks, and drops the kept logins after a 0.
cr_switch_finish() {
  local p tok rc=0 from to dir a b la lb i
  [[ -f "$CR_SWITCH_FILE" ]] || return 0
  tok="$(cr_switch_tokens read)" || rc=$?
  if (( rc == 44 )); then cr_switch_tokens drop; return 2; fi      # stopped before anything moved
  (( rc == 0 )) || return 1
  p="$(cat "$CR_SWITCH_FILE")"
  from="$(jq -r .from <<<"$p")"; to="$(jq -r .to <<<"$p")"; dir="$(jq -r .dir <<<"$p")"
  a="$(jq -c .a <<<"$tok")"; b="$(jq -c .b <<<"$tok")"
  la="$(jq -c '{claudeAiOauth:.a}' <<<"$tok" | cr_creds_login)"; lb="$(jq -c '{claudeAiOauth:.b}' <<<"$tok" | cr_creds_login)"
  [[ -n "$dir" && -n "$la" && -n "$lb" ]] || return 1
  for i in 1 2 3 4; do
    local main side
    main="$(cr_read_credentials "")" || return 1; main="$(cr_creds_login <<<"$main")"
    side="$(cr_read_credentials "$dir")" || return 1; side="$(cr_creds_login <<<"$side")"
    case "$main $side" in
      "$lb $la") break ;;
      "$lb $lb") cr_put_login "$dir" "$a" || return 1 ;;
      "$la $la") cr_put_login "$dir" "$b" || return 1 ;;   # Claude saved the old login again
      "$la $lb") cr_switch_record "$from" "$to" "$dir" "$(jq -c .whoFrom <<<"$p")" "$(jq -c .whoTo <<<"$p")" || return 1
                 cr_switch_tokens drop; return 2 ;;
      *) cr_warn "someone signed in during a switch; if '$from' or '$to' asks for a login: cr login <account>"
         cr_switch_tokens drop; return 2 ;;
    esac
  done
  [[ "$main $side" == "$lb $la" ]] || return 1
  cr_switch_record "$to" "$from" "$dir" "$(jq -c .whoTo <<<"$p")" "$(jq -c .whoFrom <<<"$p")"
}

# cr switch <account>: run every open session of the main login on it.
cr_cmd_switch() {
  local to="${1:-}" from dir a b rc=0 who
  [[ -n "$to" && $# -eq 1 ]] || cr_die "usage: cr switch <account>"
  cr_ensure_home; cr_require_deps
  mkdir -p "$CR_HOME/locks"
  exec 4>>"$CR_HOME/locks/switch.flock"
  cr_flock 4 30 || cr_die "another switch is still running"
  cr_switch_settle || rc=$?
  (( rc != 1 )) || cr_die "an earlier switch is not finished yet; try again in a moment"
  cr_account_exists "$to" || cr_die "unknown account: $to (try: cr list)"
  [[ "$(cr_account_provider "$to")" == claude && "$(cr_account_kind "$to")" == subscription ]] \
    || cr_die "only Claude subscription accounts can be switched"
  from="$(cr_main_account)"
  [[ -n "$from" ]] || cr_die "no account uses the main Claude login. Run: cr register-default"
  if [[ "$from" == "$to" ]]; then cr_say "'$to' is already the main login."; exec 4>&-; return 0; fi
  dir="$(cr_account_dir "$to")"
  ! cr_dir_in_use "$dir" || cr_die "'$to' has sessions of its own open, and they would move to '$from'. Close them first"
  CR_POLL_QUIET=1 cr_poll_usage "$to" >/dev/null || cr_die "could not check '$to', so nothing was switched"

  exec 5>>"$(cr_creds_lock_file "")" 6>>"$(cr_creds_lock_file "$dir")"
  cr_flock 5 20 && cr_flock 6 20 || cr_die "a login is being renewed; try again in a moment"
  a="$(cr_read_credentials "")" && b="$(cr_read_credentials "$dir")" || cr_die "could not read the stored logins"
  # Tokens and identity must belong together, or the accounts get mixed up.
  local la lb; la="$(cr_creds_login <<<"$a")"; lb="$(cr_creds_login <<<"$b")"
  [[ -n "$la" && "$la" == "$(cr_claude_login_id "")" ]] || cr_die "cannot tell whose login '$from' is. Run: cr login $from"
  [[ -n "$lb" && "$lb" == "$(cr_claude_login_id "$dir")" ]] || cr_die "cannot tell whose login '$to' is. Run: cr login $to"
  [[ "$la" != "$lb" ]] || cr_die "'$from' and '$to' are signed in to the same Claude account, so there is nothing to switch"
  # Claude Code renews a login in its last 5 minutes. Stay clear of that.
  for who in "$a" "$b"; do
    jq -e '.claudeAiOauth.expiresAt / 1000 > now + 600' <<<"$who" >/dev/null \
      || cr_die "a login is about to be renewed; try again in a few minutes"
  done
  local wf wt
  wf="$(jq -ce '.oauthAccount // error' "$HOME/.claude.json" 2>/dev/null)" && wt="$(jq -ce '.oauthAccount // error' "$dir/.claude.json" 2>/dev/null)" \
    || cr_die "could not read who is signed in"
  jq -n --arg f "$from" --arg t "$to" --arg d "$dir" --argjson wf "$wf" --argjson wt "$wt" \
    '{from:$f, to:$t, dir:$d, whoFrom:$wf, whoTo:$wt}' > "$CR_SWITCH_FILE.new" \
    && cr_switch_tokens write "$(printf '%s\n%s\n' "$a" "$b" | jq -cs '{a:.[0].claudeAiOauth, b:.[1].claudeAiOauth}')" \
    && mv -f "$CR_SWITCH_FILE.new" "$CR_SWITCH_FILE" || { cr_switch_tokens drop; cr_die "could not prepare the switch; nothing changed"; }
  cr_put_login "" "$(jq -c .claudeAiOauth <<<"$b")" || true         # finish looks at what is really stored
  rc=0; cr_switch_finish || rc=$?
  exec 6>&- 5>&- 4>&-
  case "$rc" in
    0) printf '%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$to" "switch" >> "$CR_LOG" 2>/dev/null || true
       cr_say "Open Claude sessions now use '$to' (was '$from'). They pick it up within about 30 seconds." ;;
    2) cr_die "could not store the login; nothing was switched" ;;
    *) cr_die "the switch is not finished yet. Run it again: cr switch $to" ;;
  esac
}

# Called after each background refresh: move the main login to the account with
# the most room once it is at the limit.
cr_autoswitch() {
  local to from
  if [[ -f "$CR_SWITCH_FILE" ]]; then
    ( mkdir -p "$CR_HOME/locks"; exec 4>>"$CR_HOME/locks/switch.flock"; cr_flock 4 5 && cr_switch_settle ) || true
  fi
  cr_config_read | jq -e '.autoSwitch.on == true' >/dev/null || return 0
  from="$(cr_main_account)"
  while IFS= read -r to; do
    [[ -n "$to" ]] || continue
    ! cr_dir_in_use "$(cr_account_dir "$to")" || continue
    ( cr_cmd_switch "$to" ) || continue
    ! cr_have osascript || osascript - "$from" "$to" >/dev/null 2>&1 <<'AS' || true
on run argv
  display notification ((item 1 of argv) & " is near its limit. Open Claude sessions now use " & (item 2 of argv) & ".") with title "Claw Router"
end run
AS
    return 0
  done < <(cr_config_read | jq -r "$CR_JQ"'
    ($cfg.autoSwitch.at // 95) as $at | $cfg.autoSwitch.accounts as $only
    | [$cfg.accounts[] | select((.provider // "claude") == "claude" and (.kind // "subscription") == "subscription")] as $all
    | ([$all[] | select(.configDir == null)][0]) as $main
    | if $main == null or ($main | cr_full($at) | not) then empty else
        [$all[] | select(.configDir != null and cr_in_rotation("claude") and .loginId != null and .loginId != $main.loginId)
          | select($only == null or (.loginId as $l | $only | index($l)))
          | select(.loginExpired != true and .pollFailedAt == null
          and .usage.checkedAt != null and cr_fresh and (cr_full($at) | not))]
        | sort_by(cr_used // 0) | .[].name end')
}
