#!/usr/bin/env bash
# Devin provider adapter. Requires lib/common.sh. Devin keeps its login in
# <data home>/devin/credentials.toml, so every extra account is a data home of
# its own in which everything but the login links back to the user's.

cr_find_devin() {
  local d IFS=:
  for d in $PATH; do
    if [[ -x "$d/devin" ]]; then printf '%s' "$d/devin"; return 0; fi
  done
  return 1
}

# The user's own data home, also inside a session that `cr` started.
cr_devin_base() { printf '%s' "${CR_DEVIN_BASE:-${XDG_DATA_HOME:-$HOME/.local/share}}"; }
cr_devin_creds() { printf '%s/devin/credentials.toml' "${1:-$(cr_devin_base)}"; }

cr_devin_prepare_env() {
  local base; base="$(cr_devin_base)"
  unset WINDSURF_API_KEY          # would override the chosen login
  export CR_DEVIN_BASE="$base" XDG_DATA_HOME="${1:-$base}"
}

# Link conversations, memory and MCP logins, and other programs' data, into an
# account's data home. Run at every launch, so new items show up too.
# OpenCode keeps its login the same way, under its own folder and file name.
cr_devin_share() {  # <dir> [folder] [login file]
  local dir="$1" app="${2:-devin}" login="${3:-credentials.toml}" base p; base="$(cr_devin_base)"
  [[ -n "$dir" ]] || return 0
  # Through a link, a login here would land in someone else's folder.
  [[ ! -L "$dir" && ! -L "$dir/$app" && ! -L "$dir/$app/$login" ]] || return 1
  mkdir -p "$dir/$app" "$base/$app" && chmod 700 "$dir" "$dir/$app" || return 1
  [[ "$app" != devin ]] || mkdir -p "$base/devin/cli" || return 1
  for p in "$base"/* "$base/$app"/*; do
    [[ -e "$p" ]] || continue
    case "$p" in "$base/$app"|"$base/$app/$login"*) continue ;; esac
    [[ -e "$dir/${p#"$base"/}" || -L "$dir/${p#"$base"/}" ]] || ln -s "$p" "$dir/${p#"$base"/}" || return 1
  done
}

# Run Devin as one account. An extra account must not use the background
# process that Devin shares between commands: that one has the main login.
cr_devin_run() {  # <dir> [args…]; replaces this (sub)shell
  local dir="$1" devin; shift
  devin="$(cr_find_devin)" || cr_die "could not find 'devin' on PATH"
  cr_devin_share "$dir" || cr_die "could not prepare $dir"
  cr_devin_prepare_env "$dir"
  if [[ -n "$dir" ]]; then exec "$devin" --process-model in-process "$@"; fi
  exec "$devin" "$@"
}

# Plan and quota of a login, shaped like the other providers' usage. Returns 3
# when it needs a new login. The token goes only to the server Devin named.
cr_fetch_devin_usage_raw() {
  local creds key url out
  creds="$(cr_devin_creds "$1")"
  [[ -f "$creds" ]] || return 3
  cr_have curl || return 2
  key="$(sed -nE 's/^windsurf_api_key *= *"(.*)"/\1/p' "$creds")"
  url="$(sed -nE 's/^api_server_url *= *"(.*)"/\1/p' "$creds")"
  [[ -n "$key" ]] || return 3
  [[ "$url" == https://* ]] || return 1
  out="$(printf '%s' "$key" \
    | jq -Rc '{metadata: {apiKey: ., ideName: "claw-router", ideVersion: "1.0.0", extensionName: "claw-router", extensionVersion: "1.0.0", locale: "en"}}' \
    | curl -sS --max-time 10 -w '\n%{http_code}' -X POST --data-binary @- \
        -H 'Content-Type: application/json' -H 'Connect-Protocol-Version: 1' \
        "$url/exa.seat_management_pb.SeatManagementService/GetUserStatus" 2>/dev/null)" || return 1
  case "${out##*$'\n'}" in 200) ;; 401|403) return 3 ;; *) return 1 ;; esac
  # Zero is left out of the reply, so a missing percentage means none left.
  printf '%s' "${out%$'\n'*}" | jq -ce '
    def window($label; $left; $reset): if $reset == null then null else
      {label: $label, utilization: (100 - ($left // 0)), resets_at: ($reset | tonumber | todate)} end;
    .userStatus as $u | $u.planStatus | select(.planInfo != null)
    | {five_hour: (if .planInfo.hideDailyQuota == true then null
                   else window("24h total"; .dailyQuotaRemainingPercent; .dailyQuotaResetAtUnix) end),
       seven_day: window("7d total"; .weeklyQuotaRemainingPercent; .weeklyQuotaResetAtUnix),
       planType: .planInfo.planName,
       email: $u.email, loginId: (if $u.userId then "\($u.userId)/\($u.teamId // "")" else null end),
       extraUsd: (.overageBalanceMicros | if . then tonumber / 1000000 else null end)}' 2>/dev/null
}

# Register the login the Devin CLI already has, once; `cr remove` stays removed.
cr_devin_adopt() {
  local name
  [[ -z "${CR_NO_ADOPT:-}" ]] || return 0      # the Mac app adds only what is chosen
  cr_config_read | jq -e '.providers.devin.adopted == true' >/dev/null && return 0
  [[ -f "$(cr_devin_creds "")" ]] || return 0
  for name in devin devin-default "devin-$(date +%s)"; do
    ! ( cr_check_new_name "$name" ) 2>/dev/null || break
  done
  cr_config_update "$CR_JQ_NAME_FREE"' .providers.devin.adopted = true
    | if any(.accounts[]; .provider == "devin" and .configDir == null) then . else .accounts += [{
        name:$n, provider:"devin", kind:"subscription", configDir:null,
        email:null, plan:"unknown", lastUsed:0, enabled:true, usagePct:null }] end' --arg n "$name"
  CR_POLL_QUIET=1 cr_poll_usage "$name" >/dev/null 2>&1 || true
}
