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

# ~/.claude is not an account but the place open sessions take their login from.
# Whoever is signed in there is an ordinary account, listed once: its configDir
# is null, and folders where the same account is signed in too are its spareDirs.
# `/login` in Claude can put somebody else there at any time. Then the account
# that was there goes back to a folder of its own, and stays in the list even
# if that needs a new login.
#   cr_main_sync             follow a change
#   cr_main_sync add [name]  also when no account uses ~/.claude yet
CR_JQ_MAIN='def mine: (.provider // "claude") == "claude" and (.kind // "subscription") == "subscription";
  def same: .loginId == $l or .loginId == "\($e)/\($l | split("/")[1] // "")" or (.loginId == null and ((.email // "") | IN("", $e)));
  ([.accounts[] | select(mine and .configDir == null)][0]) as $m
  | ([.accounts[] | select(mine and .configDir != null and .loginId == $l)][0]) as $t
  | (if $m != null and ($m | same) then $m else null end) as $stay |'
cr_main_sync() {
  local who lid
  [[ ! -f "$CR_SWITCH_FILE" ]] || return 0            # an exchange keeps its own books
  who="$(cr_claude_identity "")" || return 0
  lid="$(cr_claude_login_id "")"; [[ -n "$lid" ]] || return 0
  ! cr_config_read | jq -e --arg l "$lid" --arg e "${who%%$'\t'*}" --arg add "${1:-}" "$CR_JQ_MAIN"'
    if $m == null then $add == "" else $stay != null and ($m.loginId | IN(null, $l)) and $m.name != "default" and $t == null end' >/dev/null || return 0
  # In a subshell: it holds the switch lock, and a failure must not stop cr.
  ( mkdir -p "$CR_HOME/locks"; exec 4>>"$CR_HOME/locks/switch.flock" || exit 0
    cr_flock 4 5 && [[ ! -f "$CR_SWITCH_FILE" ]] || exit 0
    cr_main_follow "$lid" "$who" "${2:-}" ) || true
}

cr_main_follow() {  # <login id> <email TAB plan> [name]
  local lid="$1" email="${2%%$'\t'*}" plan="${2#*$'\t'}" name="${3:-}" creds left gone="" dir="" spare="" made="" d
  # The account that leaves: its name, email and login id.
  left="$(cr_config_read | jq -r --arg l "$lid" --arg e "$email" "$CR_JQ_MAIN"'
    if $m == null then "" elif $stay != null then "stay" else "\($m.name)\t\($m.email // "")\t\($m.loginId // "")" end')"
  if [[ "$left" != stay ]]; then
    # Claude stores the login and the name next to it separately: wait for both.
    creds="$(cr_read_credentials "")" || return 0
    # Older logins do not say whose they are.
    jq -e --arg l "$lid" '.claudeAiOauth | (.accessToken // "") != ""
      and (.accountUuid == null or .organizationUuid == null or "\(.accountUuid)/\(.organizationUuid)" == $l)' <<<"$creds" >/dev/null 2>&1 || return 0
  fi
  [[ -n "$name" ]] || name="$(cr_name_for_login "$email" claude "claude-$(date +%s)")"
  if [[ "$left" == *$'\t'* ]]; then
    gone="${left%%$'\t'*}"; left="${left#*$'\t'}"
    # A folder where it is still signed in, else one nobody signed in to.
    while IFS= read -r d; do
      [[ -d "$d" ]] || continue
      creds="$(cr_claude_login_id "$d")"
      if [[ -n "$creds" && "$creds" == "${left#*$'\t'}" ]] && cr_keychain_present "$d"; then dir="$d"; spare=1; break; fi
      [[ -n "$creds" || -n "$dir" ]] || dir="$d"
    done < <(cr_spare_dirs "$gone")
    [[ "$gone" != default ]] || { gone="${left%%$'\t'*}"; gone="$(cr_name_for_login "${gone:-claude-login}" claude "claude-$(date +%s)-old")"; }
    # One person in two organizations: the same email twice.
    [[ "$(printf '%s' "$gone" | tr 'A-Z' 'a-z')" != "$(printf '%s' "$name" | tr 'A-Z' 'a-z')" ]] \
      || name="$(cr_name_for_login "claude-$name" claude "claude-$(date +%s)")"
    [[ -n "$dir" ]] || { dir="$(cr_tool_new_dir "$gone")" && made=1; } || return 0
  fi
  if ! ( cr_config_update "$CR_JQ_MAIN"'
    def tidy: if .spareDirs == [] then del(.spareDirs) else . end;
    def dirs: [.configDir | strings] + (.spareDirs // []);
    ((($stay // $t // {lastUsed:0, enabled:true, usagePct:null}) | if $stay then . else del(.loginExpired, .pollFailedAt) end)
      + {name: (if $stay and $stay.name != "default" then $stay.name else $t.name // $n end),
         configDir: null, email: $e, plan: $pl, loginId: $l,
         enabled: ((if $t and ($stay == null or $stay.name == "default") then $t.enabled else $stay.enabled end) != false),
         spareDirs: ((($stay // {}) | dirs) + (($t // {}) | dirs))} | tidy) as $new
    | (if $m == null or $stay then null else $m + {name: $o}
        | .configDir = $d | .spareDirs = ((.spareDirs // []) - [$d]) | del(.pollFailedAt)
        | if $s != "" then del(.loginExpired) else .loginExpired = true end | tidy end) as $gone
    | .accounts |= (map(if $m != null and .name == $m.name then ($gone // $new)
          elif $t != null and .name == $t.name then (if $stay then empty else $new end) else . end)
        + (if $stay == null and $t == null then [$new] else [] end))
    | (if .defaultAccount == null then . elif .defaultAccount == $m.name then .defaultAccount = ($gone // $new).name
       elif .defaultAccount == $t.name then .defaultAccount = $new.name else . end)
    | if (.accounts | map(.name) | unique | length) == (.accounts | length) then . else error("name taken") end' \
    --arg l "$lid" --arg e "$email" --arg pl "$plan" --arg n "$name" --arg o "$gone" --arg d "$dir" --arg s "$spare" ) 2>/dev/null; then
    [[ -z "$made" ]] || rmdir "$dir" 2>/dev/null || true
    return 0
  fi
  [[ -n "$dir" && -z "$spare" ]] || return 0
  cr_relink_account "$gone" >/dev/null 2>&1 || true
  cr_warn "your open sessions are now signed in as $email. '$gone' needs its own login: cr login $gone"
}

# Does a running program use this account folder?
cr_dir_in_use() {
  local all
  all="$(ps -axwwE -o command 2>/dev/null || ps axeww -o command 2>/dev/null)" || return 0
  # Not ${all//…}: Bash 3.2 takes minutes for the megabytes a busy Mac has.
  printf '%s\n' "$all" | sed 's/$/ /' | grep -F -- "CLAUDE_CONFIG_DIR=$1 " >/dev/null
}

cr_switch_tokens() {  # read | write <json> | drop
  local acct rc=0
  acct="$(cr_creds_id "$CR_HOME")"
  case "$1" in
    read)  if cr_have security; then security find-generic-password -s "$CR_SWITCH_SVC" -a "$acct" -w 2>/dev/null
           else cat "$CR_SWITCH_TOKENS" 2>/dev/null || return 44; fi ;;
    write) if cr_have security; then cr_keychain_set "$CR_SWITCH_SVC" "$acct" "$2"
           else ( umask 177; printf '%s' "$2" > "$CR_SWITCH_TOKENS" ); fi ;;
    drop)  if cr_have security; then security delete-generic-password -s "$CR_SWITCH_SVC" -a "$acct" >/dev/null 2>&1 || rc=$?; fi
           (( rc == 0 || rc == 44 )) || return 1      # still there: try again next time
           rm -f "$CR_SWITCH_TOKENS" "$CR_SWITCH_FILE" ;;
  esac
}

# Replace only the Claude login in a store; MCP logins next to it stay. Fails
# when the store no longer holds the login we expect there: somebody renewed it
# or signed in, and theirs is the one that works.
cr_put_login() {  # <dir> <new claudeAiOauth> <expected claudeAiOauth>
  local now
  now="$(cr_read_credentials "$1")" || return 1
  now="$(printf '%s\n' "$now" "$2" "$3" | jq -ces 'select(length == 3 and (.[1].refreshToken // "") != ""
    and .[0].claudeAiOauth.refreshToken == .[2].refreshToken) | .[0] + {claudeAiOauth: .[1]}')" || return 1
  cr_write_credentials "$1" "$now"
}

# Set who Claude Code says is signed in, under the lock it uses for this file.
# Somebody other than the two accounts was signed in by the user: leave that.
cr_put_identity() {  # <dir> <oauthAccount json> <the other account's>
  local file="${1:-$HOME}/.claude.json" tmp i rc=1
  [[ ! -L "$file" ]] || file="$(perl -MCwd=realpath -e 'print realpath($ARGV[0]) // exit 1' "$file")" || return 1
  for ((i=0; i<100; i++)); do
    mkdir "$file.lock" 2>/dev/null && break
    # A holder that lives renews its lock every few seconds.
    (( $(date +%s) - $(cr_mtime "$file.lock" || date +%s) < 20 )) || rmdir "$file.lock" 2>/dev/null || true
    sleep 0.1
  done
  (( i < 100 )) || return 1
  tmp="$file.cr.$$"
  if ( umask 177; jq --argjson o "$2" --argjson p "$3" \
    'if .oauthAccount.accountUuid | IN(null, $o.accountUuid, $p.accountUuid) then .oauthAccount = $o else . end' "$file" > "$tmp" ) && [[ -s "$tmp" ]] && mv -f "$tmp" "$file"; then rc=0; fi
  rm -f "$tmp"; rmdir "$file.lock" 2>/dev/null || true
  return "$rc"
}

# Record who is where: <main name> <other name> <dir> <main identity> <other identity>
cr_switch_record() {
  cr_put_identity "" "$4" "$5" && cr_put_identity "$3" "$5" "$4" || return 1
  ( cr_config_update '(.accounts[] | select(.name==$o)).configDir = $d | (.accounts[] | select(.name==$m)).configDir = null' \
    --arg m "$1" --arg o "$2" --arg d "$3" )
}

# Look after an earlier exchange, if there was one. Same results as finish.
cr_switch_settle() {
  local dir rc=0
  [[ -f "$CR_SWITCH_FILE" ]] || return 0
  dir="$(jq -r '.dir // empty' "$CR_SWITCH_FILE")"; [[ -n "$dir" ]] || return 1
  exec 5>>"$(cr_creds_lock_file "")" 6>>"$(cr_creds_lock_file "$dir")" || return 1
  if cr_flock 5 20 && cr_flock 6 20; then cr_switch_finish || rc=$?; else rc=1; fi
  exec 6>&- 5>&-
  (( rc != 0 )) || cr_switch_tokens drop || rc=1
  return "$rc"
}

# Every cr command starts with this. A finished exchange is kept for two
# minutes, while sessions may still save the login they started with; "now"
# ends that early, for commands that change accounts.
cr_switch_tidy() {
  [[ -f "$CR_SWITCH_FILE" ]] || return 0
  if [[ "${1:-}" != now ]] && cr_switch_done; then
    (( $(date +%s) - $(cr_mtime "$CR_SWITCH_FILE" || echo 0) > 120 )) || return 0
  fi
  local rc=0
  ( mkdir -p "$CR_HOME/locks"; exec 4>>"$CR_HOME/locks/switch.flock" || exit 1
    cr_flock 4 10 && cr_switch_settle ) || rc=$?
  (( rc != 1 ))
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
    rc=0; main="$(cr_read_credentials "")" || rc=$?
    (( rc != 0 )) || side="$(cr_read_credentials "$dir")" || rc=$?
    # Signed out since then (3): nothing left to look after, but do not hurry.
    if (( rc == 3 && $(date +%s) - $(cr_mtime "$CR_SWITCH_FILE" || date +%s) > 600 )); then cr_switch_tokens drop; return 2; fi
    (( rc == 0 )) || return 1
    main="$(cr_creds_login <<<"$main")"
    side="$(cr_creds_login <<<"$side")"
    [[ -n "$main" && -n "$side" ]] || return 1        # unreadable is not "someone else"
    case "$main $side" in
      "$lb $la") break ;;
      "$lb $lb") cr_put_login "$dir" "$a" "$b" || return 1 ;;
      "$la $la") cr_put_login "$dir" "$b" "$a" || return 1 ;;   # Claude saved the old login again
      "$la $lb") cr_switch_record "$from" "$to" "$dir" "$(jq -c .whoFrom <<<"$p")" "$(jq -c .whoTo <<<"$p")" || return 1
                 cr_switch_tokens drop; return 2 ;;
      *) cr_warn "someone signed in during a switch; if '$from' or '$to' asks for a login: cr login <account>"
         cr_switch_tokens drop; return 2 ;;
    esac
  done
  [[ "$main $side" == "$lb $la" ]] || return 1
  cr_switch_record "$to" "$from" "$dir" "$(jq -c .whoTo <<<"$p")" "$(jq -c .whoFrom <<<"$p")" || return 1
  jq '.done = true' "$CR_SWITCH_FILE" > "$CR_SWITCH_FILE.new" && mv -f "$CR_SWITCH_FILE.new" "$CR_SWITCH_FILE"
}

# cr switch <account>: run every open session of the main login on it.
# CR_SWITCH_ONLY="<login> <login>" makes it stop unless it is these two.
cr_cmd_switch() {
  local to="${1:-}" from dir a b rc=0 who
  [[ -n "$to" && $# -eq 1 ]] || cr_die "usage: cr switch <account>"
  cr_ensure_home; cr_require_deps
  mkdir -p "$CR_HOME/locks"
  exec 4>>"$CR_HOME/locks/switch.flock" || cr_die "could not open the switch lock"
  cr_flock 4 30 || cr_die "another switch is still running"
  cr_switch_settle || rc=$?
  (( rc != 1 )) || cr_die "an earlier switch is not finished yet; try again in a moment"
  cr_account_exists "$to" || cr_die "unknown account: $to (try: cr list)"
  if [[ "$(cr_account_provider "$to")" == codex && "$(cr_account_kind "$to")" == subscription ]]; then
    # Watched sessions look at this file, and move when they are between turns.
    cr_config_read | jq -e --arg n "$to" "$CR_JQ"'any($cfg.accounts[]; .name == $n and cr_available("codex"))' >/dev/null \
      || cr_die "'$to' cannot be used now: it is paused, signed out or at its limit"
    printf '%s\n' "$to" > "$CR_CODEX_MOVE.new" && mv -f "$CR_CODEX_MOVE.new" "$CR_CODEX_MOVE" || cr_die "could not ask the sessions to move"
    exec 4>&-
    cr_say "Codex sessions that cr watches move to '$to' when they have been idle for a minute or two."
    cr_say "Those are the ones started with cr while automatic switching is on, or with --watch."
    return 0
  fi
  [[ "$(cr_account_provider "$to")" == claude && "$(cr_account_kind "$to")" == subscription ]] \
    || cr_die "only Claude and Codex subscription accounts can be switched"
  from="$(cr_main_account)"
  [[ -n "$from" ]] || cr_die "cr does not know the account your open sessions use. Run: cr add-current"
  if [[ "$from" == "$to" ]]; then cr_say "Open sessions already use '$to'."; exec 4>&-; return 0; fi
  dir="$(cr_account_dir "$to")"
  ! cr_dir_in_use "$dir" || cr_die "'$to' has sessions of its own open, and they would move to '$from'. Close them first"
  CR_POLL_QUIET=1 cr_poll_usage "$to" >/dev/null || cr_die "could not check '$to', so nothing was switched"

  if [[ -n "${CR_SWITCH_ONLY:-}" ]] && cr_config_read | jq -e --arg n "$to" "$CR_JQ"'
    any($cfg.accounts[]; .name == $n and cr_full($cfg.autoSwitch.at // 95))' >/dev/null; then cr_die "'$to' is near its limit too"; fi

  exec 5>>"$(cr_creds_lock_file "")" 6>>"$(cr_creds_lock_file "$dir")" || cr_die "could not open the login locks"
  cr_flock 5 20 && cr_flock 6 20 || cr_die "a login is being renewed; try again in a moment"
  a="$(cr_read_credentials "")" && b="$(cr_read_credentials "$dir")" || cr_die "could not read the stored logins"
  # Tokens and identity must belong together, or the accounts get mixed up.
  local la lb; la="$(cr_creds_login <<<"$a")"; lb="$(cr_creds_login <<<"$b")"
  [[ -n "$la" && "$la" == "$(cr_claude_login_id "")" ]] || cr_die "cannot tell whose login '$from' is. Run: cr login $from"
  [[ -n "$lb" && "$lb" == "$(cr_claude_login_id "$dir")" ]] || cr_die "cannot tell whose login '$to' is. Run: cr login $to"
  [[ "$la" != "$lb" ]] || cr_die "'$from' and '$to' are signed in to the same Claude account, so there is nothing to switch"
  [[ -z "${CR_SWITCH_ONLY:-}" || "$CR_SWITCH_ONLY" == "$la $lb" ]] || cr_die "the accounts changed meanwhile, so nothing was switched"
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
  cr_put_login "" "$(jq -c .claudeAiOauth <<<"$b")" "$(jq -c .claudeAiOauth <<<"$a")" || true         # finish looks at what is really stored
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
  local to from only
  [[ ! -f "$CR_SWITCH_FILE" ]] || return 0             # let the last one settle first
  cr_config_read | jq -e '.autoSwitch.on == true' >/dev/null || return 0
  from="$(cr_main_account)"
  while IFS=$'\t' read -r to only; do
    [[ -n "$to" ]] || continue
    ! cr_dir_in_use "$(cr_account_dir "$to")" || continue
    if ! ( CR_SWITCH_ONLY="$only" cr_cmd_switch "$to" ); then
      [[ ! -f "$CR_SWITCH_FILE" ]] || return 0
      continue
    fi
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
        | sort_by(cr_used // 0) | .[] | "\(.name)\t\($main.loginId) \(.loginId)" end')
}
