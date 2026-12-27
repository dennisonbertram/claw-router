#!/usr/bin/env bash
# usage.sh — best-effort usage polling for an account, via Claude's own OAuth
# endpoints. Never fatal: any failure returns nonzero and the caller degrades.
# Requires common.sh to be sourced first.

# Read the credential JSON blob for a config dir.
# macOS: from Keychain. Linux/Windows: from <dir>/.credentials.json (or ~/.claude).
# Echoes the JSON on stdout, or returns nonzero.
cr_read_credentials() {
  local dir="$1" svc blob file
  if cr_have security; then
    svc="$(cr_keychain_service "$dir")"
    blob="$(security find-generic-password -s "$svc" -a "${USER:-$(id -un)}" -w 2>/dev/null)" || {
      # 44 = no such item, i.e. signed out. Anything else (locked, denied) is not.
      [[ $? -eq 44 ]] && return 3
      return 1
    }
    [[ -n "$blob" ]] && { printf '%s' "$blob"; return 0; }
  fi
  if [[ -n "$dir" ]]; then file="${dir}/.credentials.json"; else file="${HOME}/.claude/.credentials.json"; fi
  [[ -f "$file" ]] && { cat "$file"; return 0; }
  return 1
}

# Exchange a refresh token for a fresh token set. Echoes the raw OAuth token
# response JSON ({access_token, refresh_token?, expires_in?, ...}). Returns 3
# when the server rejected the refresh token (a new login is needed) and 1 for
# anything that may succeed later. Secrets go over stdin, not in arguments.
cr_refresh_token() {
  local out code body
  cr_have curl || return 2
  out="$(printf '%s' "$1" | jq -Rs --arg cid "$CR_OAUTH_CLIENT_ID" \
          '{grant_type:"refresh_token", refresh_token:., client_id:$cid}' \
    | curl -sS --max-time 10 -w '\n%{http_code}' -X POST "$CR_TOKEN_URL" \
        -H 'Content-Type: application/json' --data-binary @- 2>/dev/null)" || return 1
  code="${out##*$'\n'}"; body="${out%$'\n'*}"
  if [[ "$code" == 401 || ( "$code" == 400 && "$body" == *invalid_grant* ) ]]; then return 3; fi
  [[ "$code" == 200 ]] && jq -e '.access_token' <<<"$body" >/dev/null 2>&1 || return 1
  printf '%s' "$body"
}

# Persist an updated credentials JSON blob for a config dir, mirroring exactly
# where cr_read_credentials reads from: macOS Keychain when `security` exists,
# else <dir>/.credentials.json (the non-macOS store — Linux/Windows). On macOS
# a failed Keychain write returns nonzero rather than falling back to the file:
# cr_read_credentials never consults the file while `security` exists, so a
# file write there would be dead data silently masking loss of a rotated
# refresh token.
cr_write_credentials() {
  local dir="$1" blob="$2" file tmp
  [[ -z "$blob" || "$blob" == "null" ]] && return 1
  if cr_have security; then
    cr_keychain_set "$(cr_keychain_service "$dir")" "${USER:-$(id -un)}" "$blob"
    return
  fi
  if [[ -n "$dir" ]]; then file="${dir}/.credentials.json"; else file="${HOME}/.claude/.credentials.json"; fi
  [[ -e "$file" || -d "$(dirname "$file")" ]] || return 1
  # Write next to the file and swap it in, so a full disk cannot truncate it.
  tmp="${file}.cr.$$"
  if ( umask 177; printf '%s' "$blob" > "$tmp" ) 2>/dev/null && mv -f "$tmp" "$file"; then return 0; fi
  rm -f "$tmp"
  return 1
}

# Merge a fresh OAuth token response into the stored credentials blob and write
# it back. Anthropic ROTATES refresh tokens, so persisting both the new access
# token and any rotated refresh token is mandatory — otherwise the next poll
# re-uses the now-invalid stored tokens and auto-refresh breaks permanently
# (leaving usage frozen at the last snapshot). Best-effort; nonzero on failure.
cr_persist_refreshed_creds() {
  local dir="$1" creds="$2" resp="$3" merged now_ms
  now_ms="$(( $(date +%s) * 1000 ))"
  merged="$(printf '%s\n%s\n' "$creds" "$resp" | jq -cs --argjson now "$now_ms" '
    .[1] as $resp | .[0]
    | .claudeAiOauth.accessToken = $resp.access_token
    | (if ($resp.refresh_token // null) != null then .claudeAiOauth.refreshToken = $resp.refresh_token else . end)
    | (if ($resp.expires_in   // null) != null then .claudeAiOauth.expiresAt   = ($now + ($resp.expires_in * 1000)) else . end)
  ' 2>/dev/null)" || return 1
  cr_write_credentials "$dir" "$merged"
}

# Can credentials be saved right now? Tried on an item of our own, so a login
# made at this moment is never overwritten by the test. One item per account:
# accounts are polled at the same time, and writes to one item collide.
cr_creds_id() { printf '%s' "${1:-default}" | shasum -a 256 | cut -c1-16; }
cr_credentials_writable() {
  if cr_have security; then cr_keychain_set "claw-router-write-check" "$(cr_creds_id "$1")" "ok"
  else [[ -w "${1:-$HOME/.claude}" ]]; fi
}

cr_creds_lock_file() { printf '%s/locks/%s.flock' "$CR_HOME" "$(cr_creds_id "$1")"; }

# An exchange of two logins (switch.sh) that is not finished yet?
CR_SWITCH_FILE="$CR_HOME/switch.json"        # who and where; holds no secrets
cr_switch_done() { [[ ! -f "$CR_SWITCH_FILE" ]] || jq -e '.done == true' "$CR_SWITCH_FILE" >/dev/null 2>&1; }

# Have Claude Code renew a login itself: its /usage command does that without
# sending a prompt. For when the login server turns our own request away.
cr_renew_with_claude() {  # <dir>
  local claude; claude="$(cr_find_claude)" || return 1
  ( cd "$CR_HOME" || exit 1
    cr_claude_env "$1" 2>/dev/null
    perl -e 'alarm 40; exec @ARGV' "$claude" -p "/usage" --no-session-persistence --strict-mcp-config --setting-sources "" ) </dev/null >/dev/null 2>&1
}

# Replace a rejected access token. Echoes the new token. Return codes as
# cr_refresh_token.
cr_renew_access_token() {
  local dir="$1" rejected="$2" lock creds access refresh resp now rc=0
  # One renewal per account at a time: a refresh token works once, so a second
  # renewal with the same token would sign the account out.
  mkdir -p "$CR_HOME/locks"
  lock="$(cr_creds_lock_file "$dir")"
  exec 8>>"$lock" || return 1
  cr_flock 8 20 || { exec 8>&-; return 1; }
  # Between two accounts trading places a login can be stored twice; renewing
  # one copy would break the other.
  [[ ! -f "$CR_SWITCH_FILE" ]] || { exec 8>&-; return 1; }
  creds="$(cr_read_credentials "$dir")" || rc=$?
  if (( rc == 0 )); then
    access="$(jq -r '.claudeAiOauth.accessToken // empty' <<<"$creds")"
    refresh="$(jq -r '.claudeAiOauth.refreshToken // empty' <<<"$creds")"
    if [[ -n "$access" && "$access" != "$rejected" ]]; then
      :                                   # someone else renewed it meanwhile
    elif [[ -z "$refresh" ]]; then rc=3
    elif ! cr_credentials_writable "$dir"; then
      # Renewing uses up the stored token. If the store cannot be written now,
      # the replacement would be lost, so do not start.
      cr_warn "cannot save credentials for '${dir:-~/.claude}'; not renewing its login"
      rc=1
    else
      resp="$(cr_refresh_token "$refresh")" || rc=$?
      if (( rc == 1 )) && cr_renew_with_claude "$dir"; then
        access="$(cr_read_credentials "$dir" | jq -r '.claudeAiOauth.accessToken // empty')" || access=""
        [[ -z "$access" || "$access" == "$rejected" ]] || rc=0
      elif (( rc == 0 )); then
        access="$(jq -r '.access_token' <<<"$resp")"
        now="$(cr_read_credentials "$dir" || true)"
        if [[ -n "$now" && "$(jq -r '.claudeAiOauth.refreshToken // empty' <<<"$now")" != "$refresh" ]]; then
          # Someone logged in or renewed while we did: keep theirs.
          access="$(jq -r '.claudeAiOauth.accessToken // empty' <<<"$now")"
        elif ! cr_persist_refreshed_creds "$dir" "$creds" "$resp" \
          && ! cr_persist_refreshed_creds "$dir" "$creds" "$resp"; then
          cr_warn "could not save the renewed login for '${dir:-~/.claude}'"
          rc=3                                # the stored token is used up
        fi
      fi
    fi
  fi
  exec 8>&-
  (( rc == 0 )) || return "$rc"
  printf '%s' "$access"
}

cr_usage_call() {
  printf 'header = "Authorization: Bearer %s"\n' "$1" \
    | curl -sS --max-time 10 -w '\n%{http_code}' -K - "$CR_USAGE_URL" \
        -H "anthropic-beta: $CR_OAUTH_BETA" -H 'Content-Type: application/json' 2>/dev/null
}

# Fetch raw usage JSON for an account dir, renewing the token once when it has
# expired (the API may answer 429 instead of 401 for those) or is rejected.
# Returns 3 when the account needs a new login.
cr_fetch_usage_raw() {
  local dir="$1" creds access out renewed=0
  cr_have curl || return 2
  cr_switch_done || return 1             # not clear yet whose login is where
  creds="$(cr_read_credentials "$dir")" || return $?
  access="$(jq -r '.claudeAiOauth.accessToken // empty' <<<"$creds")"
  [[ -z "$access" ]] && return 3
  if jq -e '(.claudeAiOauth.expiresAt // infinite) / 1000 < now' <<<"$creds" >/dev/null; then
    access="$(cr_renew_access_token "$dir" "$access")" || return $?
    renewed=1
  fi
  out="$(cr_usage_call "$access")" || return 1
  if (( ! renewed )) && [[ "${out##*$'\n'}" == "401" ]]; then
    access="$(cr_renew_access_token "$dir" "$access")" || return $?
    out="$(cr_usage_call "$access")" || return 1
  fi
  [[ "${out##*$'\n'}" == "200" ]] || return 1
  printf '%s' "${out%$'\n'*}"
}

# Compute a single "percent used" number (0-100) from the usage JSON, taking
# the most-constrained bucket. Returns empty if it can't parse.
cr_usage_pct() {
  printf '%s' "$1" | jq -r '
    [ .five_hour, .seven_day, .seven_day_opus, .seven_day_sonnet ]
    | map(select(. != null))
    | map( if type=="object" then (.utilization // .used_pct // .percent // empty) else . end )
    | map(select(type=="number"))
    | if length>0 then (max) else empty end
  ' 2>/dev/null
}

# Fetch Codex ChatGPT limits through the official app-server account surface and
# normalize primary/secondary windows into the existing Claude-shaped internal
# representation. API-key and older/unavailable servers return nonzero.
cr_fetch_codex_usage_raw() {
  local dir="$1" result snapshot
  result="$(cr_codex_read_rate_limits "$dir")" || return 1
  snapshot="$(printf '%s' "$result" | jq -c '
    .rateLimitResetCredits as $c
    | (if (.rateLimitsByLimitId.codex // null) != null then .rateLimitsByLimitId.codex
       else .rateLimits end)
    | if . == null or $c == null then . else . + {resetCredits: {
        available: $c.availableCount,
        expiresAt: ([$c.credits[]? | select(.status == "available") | .expiresAt | numbers] | min | if . then todate else null end)}} end' 2>/dev/null)" || return 1
  [[ -n "$snapshot" && "$snapshot" != "null" ]] || return 1
  printf '%s' "$snapshot" | jq -e '
    def window_label($w; $fallback):
      if ($w.windowDurationMins // null) == 300 then "5h session"
      elif ($w.windowDurationMins // null) == 10080 then "7d total"
      elif ($w.windowDurationMins // 1) % 1440 == 0 then "\($w.windowDurationMins / 1440)d total"
      elif ($w.windowDurationMins // null) != null then "\($w.windowDurationMins)m window"
      else $fallback end;
    def window($w; $fallback):
      if $w == null then null else {
        utilization: $w.usedPercent,
        resets_at: (if $w.resetsAt == null then null else ($w.resetsAt | todate) end),
        label: window_label($w; $fallback)
      } end;
    {five_hour: window(.primary; "primary"), seven_day: window(.secondary; "secondary"), resetCredits, planType}
    | select((.five_hour != null) or (.seven_day != null))' 2>/dev/null
}

cr_fetch_account_usage_raw() {
  local name="$1" dir provider kind
  dir="$(cr_account_dir "$name")" || return 1
  provider="$(cr_account_provider "$name")"
  kind="$(cr_account_kind "$name")"
  [[ "$kind" == "subscription" ]] || return 1
  if [[ "$provider" == "codex" ]]; then
    cr_fetch_codex_usage_raw "$dir" && return 0
    local codex; codex="$(cr_find_codex)" || return 1
    ( cr_codex_prepare_env "$dir"; "$codex" login status >/dev/null 2>&1 ) || return 3
    return 1
  elif [[ "$provider" == "devin" ]]; then
    cr_fetch_devin_usage_raw "$dir"
  elif cr_is_tool "$provider"; then
    cr_fetch_tool_usage_raw "$provider" "$dir"
  else
    cr_fetch_usage_raw "$dir"
  fi
}

# Poll one account and store the result: usage on success, otherwise the time
# of the failure (so launches do not retry every time) and whether the account
# needs a new login. Echoes the raw usage. This is the only polling path.
# CR_POLL_QUIET=1 hides "unavailable" messages, never login problems.
cr_poll_usage() {
  local name="$1" raw pct rc=0 place
  # If the account moves to another folder meanwhile, the answer is not its own.
  place="$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.configDir // ""')"
  raw="$(cr_fetch_account_usage_raw "$name")" || rc=$?
  if (( rc == 0 )); then
    pct="$(cr_usage_pct "$raw")"
    # An answer without numbers is no reading, except from tools without limits.
    [[ -n "$pct" ]] || cr_is_tool "$(cr_account_provider "$name")" || rc=1
    # Signed in, but the limits could not be read now: keep the last known ones.
    if jq -e '.limitsUnread' <<<"$raw" >/dev/null 2>&1 && cr_config_read | jq -e --arg n "$name" --argjson raw "$raw" \
      'any(.accounts[]; .name == $n and .email == $raw.email and (.usage.windows // []) != [])' >/dev/null; then
      ( cr_config_update '(.accounts[] | select(.name==$n and (.configDir // "") == $place)) |= (.pollFailedAt = ($t|tonumber) | .loginExpired = false)' \
        --arg n "$name" --arg place "$place" --arg t "$(( $(date +%s) * 1000 ))" ) || return 1
      printf '%s' "$raw"; return 0
    fi
  fi
  if (( rc != 0 )); then
    ( cr_config_update '(.accounts[] | select(.name==$n and (.configDir // "") == $place)) |= (.pollFailedAt = ($t|tonumber)
        | if $rc == "3" then .loginExpired = true else . end)' \
      --arg n "$name" --arg place "$place" --arg t "$(( $(date +%s) * 1000 ))" --arg rc "$rc" ) || true
    if (( rc == 3 )); then cr_warn "'$name' needs a new login: cr login $name"
    elif [[ -z "${CR_POLL_QUIET:-}" ]]; then cr_warn "usage unavailable for '$name' right now"; fi
    return "$rc"
  fi
  ( cr_cache_usage "$name" "$pct" "$raw" "$place" ) || return 1
  printf '%s' "$raw"
}

# Boundless is the one backend that tells what is left of its prepaid credit.
CR_BOUNDLESS_URL="https://api.inference.boundless.network"
cr_boundless_accounts() {
  cr_config_read | jq -r --arg u "$CR_BOUNDLESS_URL" '.accounts[] | select(.kind == "backend" and .baseUrl == $u and .enabled != false) | .name'
}
cr_poll_balance() {  # <backend>
  local name="$1" key out usd
  cr_boundless_accounts | grep -qxF -- "$name" && cr_have curl || return 1
  key="$(cr_backend_key "$name")" && [[ "$key" =~ ^[A-Za-z0-9._-]+$ ]] || return 1
  # The key goes over stdin: arguments show up in process lists.
  out="$(printf 'header = "Authorization: Bearer %s"\n' "$key" \
    | curl -sS --max-time 10 -K - -w '\n%{http_code}' "$CR_BOUNDLESS_URL/v1/credits" 2>/dev/null)" || return 1
  [[ "${out##*$'\n'}" == 200 ]] || return 1
  usd="$(jq -r '.balance | numbers' <<<"${out%$'\n'*}" 2>/dev/null)"; [[ -n "$usd" ]] || return 1
  ( cr_config_update '(.accounts[] | select(.name==$n)).usage = {checkedAt: (now * 1000 | floor), windows: [], extraUsd: $u}' \
    --arg n "$name" --argjson u "$usd" )
}

# Poll accounts (names on stdin) at the same time.
cr_poll_many() {
  local a
  while IFS= read -r a; do
    [[ -n "$a" ]] && { cr_poll_usage "$a" </dev/null >/dev/null || true; } &
  done
  wait
}

# --- Pretty meters -------------------------------------------------------

# Codex can grant early resets of the current limit. Prints how many are left,
# from {available, expiresAt} JSON; nothing when the provider reports none.
cr_resets_text() {
  local n exp
  n="$(jq -r '.available // empty' <<<"$1" 2>/dev/null)"; [[ -n "$n" ]] || return 0
  exp="$(cr_fmt_reset "$(jq -r '.expiresAt // empty' <<<"$1")")"
  printf '%s' "$n"
  [[ "$n" != 0 ]] || return 0
  [[ -z "$exp" ]] || printf '   next one expires in %s' "$exp"
  printf '   (use one: cr reset <account>)'
}

# Build a [████░░░░] bar for a "percent left" value (0-100) at a given width.
cr_bar() {
  local left="$1" width="${2:-22}" filled i out=""
  filled="$(awk -v l="$left" -v w="$width" 'BEGIN{f=int(l/100*w+0.5); if(f<0)f=0; if(f>w)f=w; print f}')"
  for ((i=0; i<filled; i++));      do out+="█"; done
  for ((i=filled; i<width; i++));  do out+="░"; done
  printf '%s' "$out"
}

# ANSI color code by how much is left (green / yellow / red). Empty if no TTY.
cr_bar_color() {
  [[ -t 2 ]] || { printf ''; return; }
  awk -v l="$1" 'BEGIN{ if (l>=50) print "32"; else if (l>=20) print "33"; else print "31" }'
}

# Usage windows of a raw response as [{label,used,resets}]. Windows without a
# number are left out.
CR_JQ_WINDOWS='. as $r
  | [ {k:"five_hour",lab:(.five_hour.label? // "5h session")}, {k:"seven_day",lab:(.seven_day.label? // "7d total")},
      {k:"seven_day_opus",lab:"7d Opus"}, {k:"seven_day_sonnet",lab:"7d Sonnet"} ]
  | map(. as $e | $r[$e.k] as $w
      | (if ($w | type) == "object" then $w.utilization else $w end) as $u
      | select(($u | type) == "number")
      | {label:$e.lab, used:$u, resets:(if ($w | type) == "object" then $w.resets_at else null end)})'

# Render the usage meters for one account (to stderr) and cache its usage.
cr_render_account_meters() {
  local name="$1" raw email
  raw="$(cr_poll_usage "$name")" || return $?
  email="$(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.email // ""')"

  printf '\n  \033[1m%s\033[0m  %s\n' "$name" "$email" >&2

  local lab util reset left bar color rh
  while IFS=$'\t' read -r lab util reset; do
    [[ -z "$lab" ]] && continue
    left="$(awk -v u="$util" 'BEGIN{printf "%.0f", 100-u}')"
    bar="$(cr_bar "$left" 22)"
    rh="$(cr_fmt_reset "$reset")"
    color="$(cr_bar_color "$left")"
    if [[ -n "$color" ]]; then
      printf '    %-11s \033[%sm%s\033[0m %3s%% left%s\n' \
        "$lab" "$color" "$bar" "$left" "${rh:+   resets in $rh}" >&2
    else
      printf '    %-11s %s %3s%% left%s\n' \
        "$lab" "$bar" "$left" "${rh:+   resets in $rh}" >&2
    fi
  done < <(printf '%s' "$raw" | jq -r "$CR_JQ_WINDOWS"' | .[] | "\(.label)\t\(.used)\t\(.resets // "")"')
  local resets; resets="$(cr_resets_text "$(jq -c '.resetCredits' <<<"$raw")")"
  [[ -z "$resets" ]] || printf '    usage limit resets available: %s\n' "$resets" >&2
}

# Render meters for one account or all enabled subscription accounts.
# api accounts are skipped in all-accounts mode (pay-per-token, no usage windows).
# If a specific api account is named explicitly, print a short note and return 0.
cr_render_meters() {
  local name="${1:-}"
  local rc=0
  cr_say "usage left per window  (█ = available)"
  if [[ -n "$name" ]]; then
    local kind; kind="$(cr_account_kind "$name" 2>/dev/null || true)"
    if [[ "$kind" == "api" ]]; then
      cr_say "$name: api-key account — pay-per-token, no usage windows"
      printf '\n' >&2
      return 0
    fi
    if [[ "$kind" == "backend" ]]; then
      cr_poll_balance "$name" || cr_die "'$name' has no balance to show right now"
      cr_say "$name: $(cr_config_read | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.usage.extraUsd * 100 | round / 100 | "$\(.) left"')"
      return 0
    fi
    cr_render_account_meters "$name" || rc=$?
  else
    local a any=0
    while IFS= read -r a; do
      cr_render_account_meters "$a" && any=1 || true
    done < <(cr_subscription_accounts "${CR_PROVIDER:-claude}")
    [[ "$any" -eq 0 ]] && cr_warn "no usage data available"
  fi
  printf '\n' >&2
  return "$rc"
}

# Cache usagePct + a compact per-window snapshot + a timestamp into the registry,
# so `cr status` can draw bars instantly without hitting the network.
# Stored shape:  .usagePct (number)  .usage = { checkedAt, windows: [{label,used,resets}] }
cr_cache_usage() {
  local name="$1" pct="$2" raw="$3" now_ms win_json dir id="" lid=""
  now_ms="$(( $(date +%s) * 1000 ))"
  win_json="$(printf '%s' "$raw" | jq -c "$CR_JQ_WINDOWS" 2>/dev/null)"
  [[ -z "$win_json" || "$win_json" == "null" ]] && win_json='[]'
  # The login behind an account can change outside cr (`/login` in Claude).
  if [[ "$(cr_account_provider "$name")" == "claude" ]]; then
    dir="$(cr_account_dir "$name" || true)"
    id="$(cr_claude_identity "$dir" || true)"; lid="$(cr_claude_login_id "$dir")"
  elif [[ "$(cr_account_provider "$name")" == "devin" ]] || cr_is_tool "$(cr_account_provider "$name")"; then
    id="$(jq -r '"\(.email // "")\t\(.planType // "")"' <<<"$raw")"; lid="$(jq -r '.loginId // empty' <<<"$raw")"
  elif cr_config_read | jq -e --arg n "$name" '.accounts[] | select(.name==$n) | .loginId == null or .configDir == null' >/dev/null; then
    cr_codex_cache_identity "$name" || true    # from before workspaces, or ~/.codex, where anybody can sign in
  fi
  # Somebody else signed in to ~/.claude: cr_main_sync sorts that out first.
  cr_config_update '
    (.accounts[] | select(.name==$n and ($place == "-" or (.configDir // "") == $place)) | select((.provider // "claude") != "claude" or .configDir != null
      or .loginId == null or $lid == "" or .loginId == $lid)) |= (del(.loginExpired, .pollFailedAt)
      | .usagePct = (if $p == "" then null else ($p|tonumber) end) | .launches = 0 | .usage = ({checkedAt:($t|tonumber), windows:$w} + (if $r == null then {} else {resetCredits:$r} end) + (if $x == null then {} else {extraUsd:$x} end))
      | if $id == "" then . else ($id | split("\t")) as $i | .email = $i[0] | .plan = $i[1] | .loginId = $lid end
      | if $plan == "" then . else .plan = $plan end)' \
    --arg plan "$(jq -r '.planType // empty' <<<"$raw" 2>/dev/null)" \
    --arg id "$id" --arg lid "$lid" --arg place "${4--}" \
    --arg n "$name" --arg p "$pct" --arg t "$now_ms" --argjson w "$win_json" \
    --argjson x "$(jq -c '.extraUsd // null' <<<"$raw" 2>/dev/null || echo null)" \
    --argjson r "$(jq -c '.resetCredits // null' <<<"$raw" 2>/dev/null || echo null)" >/dev/null
}

# Render cached usage bars for every enabled account to stderr — no network.
# Reads the .usage snapshot saved by the last `cr usage` / `--refresh`.
cr_render_cached_bars() {
  local rows; rows="$(cr_config_read)"
  local any=0 name email pct checked twin credits
  local now_s now_iso ttl_s
  now_s="$(date +%s)"; now_iso="$(date -u +%FT%TZ)"
  ttl_s="$(printf '%s' "$rows" | jq -r '.usageTtlSeconds // 900')"
  while IFS= read -r name; do
    [[ -z "$name" ]] && continue
    email="$(printf '%s' "$rows" | jq -r --arg n "$name" "$CR_JQ"' $cfg.accounts[]|select(.name==$n)
      | [.email, .workspace, cr_plan] | map(values | select(. != "")) | join(" · ")')"
    pct="$(printf '%s' "$rows"   | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.usagePct // empty')"
    checked="$(printf '%s' "$rows" | jq -r --arg n "$name" '.accounts[]|select(.name==$n)|.usage.checkedAt // empty')"

    printf '  %s◆ %s%s  %s%s%s' "$C_ACCENT$C_BOLD" "$name" "$C_RESET" "$C_GREY" "$email" "$C_RESET" >&2
    if printf '%s' "$rows" | jq -e --arg n "$name" '.accounts[]|select(.name==$n)|.loginExpired == true' >/dev/null; then
      printf '  %s· needs login: cr login %s%s' "$C_RED" "$name" "$C_RESET" >&2
    fi
    twin="$(jq -r --arg n "$name" '(.accounts[]|select(.name==$n)|.loginId // "") as $l
      | [.accounts[] | select($l != "" and .loginId == $l and .name != $n) | .name][0] // empty' <<<"$rows")"
    [[ -z "$twin" ]] || printf '  %s· same login as %s%s' "$C_YELLOW" "$twin" "$C_RESET" >&2
    if [[ -n "$checked" ]]; then
      printf '  %s%s%s' "$C_DIM" "($(cr_age_human "$checked") ago)" "$C_RESET" >&2
      # Same staleness rule as status --json: older than the TTL is not live.
      if (( now_s - checked / 1000 > ttl_s )); then
        printf '  %s· stale%s' "$C_YELLOW" "$C_RESET" >&2
      fi
      printf '\n' >&2
    else
      printf '\n' >&2
    fi

    local wins; wins="$(printf '%s' "$rows" | jq -c --arg n "$name" \
      '.accounts[]|select(.name==$n)|.usage.windows // []')"
    if [[ "$wins" == "[]" || -z "$wins" ]]; then
      if cr_is_tool "${CR_PROVIDER:-claude}"; then
        [[ -z "$checked" ]] || printf '    %sno usage limits reported%s\n' "$C_DIM" "$C_RESET" >&2; any=1
      else
        printf '    %sno usage data — run %scr usage%s%s\n' "$C_DIM" "$C_CYAN" "$C_RESET$C_DIM" "$C_RESET" >&2
      fi
    else
      any=1
      local lab used resets rolled left bar color rh suffix
      while IFS=$'\t' read -r lab used resets rolled; do
        [[ -z "$lab" ]] && continue
        if [[ "$rolled" == "true" ]]; then
          printf '    %-11s %srolled over — awaiting refresh%s\n' "$lab" "$C_DIM" "$C_RESET" >&2
          continue
        fi
        left="$(awk -v u="$used" 'BEGIN{printf "%.0f", 100-u}')"
        bar="$(cr_bar "$left" 20)"; color="$(cr_bar_color "$left")"; rh="$(cr_fmt_reset "$resets")"
        suffix=""
        [[ -n "$rh" ]] && suffix="   ${C_GREY}resets in ${rh}${C_RESET}"
        if [[ -n "$color" ]]; then
          printf '    %-11s \033[%sm%s\033[0m %3s%% left%s\n' "$lab" "$color" "$bar" "$left" "$suffix" >&2
        else
          printf '    %-11s %s %3s%% left%s\n' "$lab" "$bar" "$left" "$suffix" >&2
        fi
      done < <(printf '%s' "$wins" | jq -r --arg nowIso "$now_iso" '
        .[] | "\(.label)\t\(.used)\t\(.resets // "")\t\(((.resets // null) != null) and ((.resets | tostring)[0:19] <= ($nowIso[0:19])))"')
    fi
    credits="$(cr_resets_text "$(jq -c --arg n "$name" '.accounts[]|select(.name==$n)|.usage.resetCredits' <<<"$rows")")"
    [[ -z "$credits" ]] || printf '    usage limit resets available: %s\n' "$credits" >&2
    printf '\n' >&2
  done < <(cr_subscription_accounts "${CR_PROVIDER:-claude}")
  return $(( any ? 0 : 1 ))
}

# Humanize a ms-epoch timestamp as "3m" / "2h" / "5d" elapsed.
cr_age_human() {
  local then_ms="$1" now_s then_s d
  now_s="$(date +%s)"; then_s=$(( then_ms / 1000 )); d=$(( now_s - then_s ))
  (( d < 0 )) && d=0
  if   (( d < 90 ));    then printf '%ds' "$d"
  elif (( d < 5400 ));  then printf '%dm' $(( (d+30)/60 ))
  elif (( d < 172800 ));then printf '%dh' $(( (d+1800)/3600 ))
  else printf '%dd' $(( (d+43200)/86400 )); fi
}

# Refresh cached usage before routing, for accounts whose last attempt is older
# than the TTL (.usageTtlSeconds, default 900). Best-effort: skipped when turned
# off with .autoRefreshUsage=false, and a failure never stops a launch.
cr_refresh_usage_if_stale() {
  [[ -n "${CR_NO_AUTO_REFRESH:-}" ]] && return 0   # test/escape hatch
  local provider="${1:-${CR_PROVIDER:-claude}}" stale
  [[ "$provider" != "claude" ]] || cr_have curl || return 0
  stale="$(cr_config_read | jq -r --arg p "$provider" "$CR_JQ"'
    if $cfg.autoRefreshUsage == false then empty else
      $cfg.accounts[]
      | select(cr_in_rotation($p) and (.kind // "subscription") == "subscription")
      | select($now - ([.usage.checkedAt // 0, .pollFailedAt // 0] | max) / 1000 > $ttl)
      | .name end')"
  [[ -z "$stale" ]] && return 0
  cr_say "${C_DIM}checking usage…${C_RESET}"
  CR_POLL_QUIET=1 cr_poll_many <<<"$stale"
}

# Poll one account and print a one-line summary.
cr_poll_account() {
  local name="$1" raw
  raw="$(cr_poll_usage "$name")" || return $?
  if jq -e '.limitsUnread' <<<"$raw" >/dev/null 2>&1; then echo "$name: signed in; its limits could not be read just now"; return 0; fi
  printf '%s' "$raw" | jq -r --arg n "$name" ". as \$raw | $CR_JQ_WINDOWS"'
    | if length == 0 then "\($n): usage returned but unparseable"
      else "\($n): \(map(.used) | max)% used (most-constrained)   " + (map(
        "\(.label) \(.used)%" + (if .resets then " →resets \(.resets[0:16])" else "" end)) | join("   "))
        + ($raw.resetCredits.available | if . == null then "" else "   usage limit resets available \(.)" end) end'
}
