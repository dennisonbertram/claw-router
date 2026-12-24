#!/usr/bin/env bash
# watch.sh — supervised launch: keep a Claude conversation going by restarting
# it on another account before the current one hits its limit.
# Requires common.sh, usage.sh and sessions.sh. Bash 3.2 compatible.
#
# How it knows it is safe to restart: Claude Code hooks, passed with --settings
# for this run only, write a file when a turn ends and remove it when one
# starts. The file names the session, so nothing is guessed from transcripts.
# Another Stop hook can still make Claude go on, so a normal turn also needs
# Claude's own "waiting for you" notification (<file>.idle), which it sends
# after about a minute without work or typing. No files: never interrupt.

cr_watch_at()        { cr_config_read | jq -r '.watchAtPct // 90'; }
cr_watch_interval()  { cr_config_read | jq -r '.watchIntervalSeconds // 120'; }
cr_watch_idle_secs() { cr_config_read | jq -r '.watchIdleSeconds // 30'; }

cr_alive() { ps -p "$1" -o pid= >/dev/null 2>&1; }

# Echo the best handoff target: a signed-in subscription other than the current
# one, below at_pct. api accounts are never chosen (pay-per-token). With a third
# argument (newline-separated names) only those accounts are considered.
cr_watch_pick_next() {
  cr_config_read | jq -r --arg cur "$1" --argjson at "$2" --arg only "${3-*}" "$CR_JQ"'
    ($only | split("\n")) as $names
    | [$cfg.accounts[]
       | select(cr_in_rotation("claude") and cr_here and (.kind // "subscription") == "subscription")
       | select(.name != $cur and .loginExpired != true and (cr_full($at) | not))
       | select($only == "*" or (.name as $n | $names | index($n)))]
    | sort_by(cr_used // 100.5) | .[0].name // empty'
}

# Is this account at the handoff threshold, per cached usage?
cr_watch_at_limit() {
  cr_config_read | jq -e --arg n "$1" --argjson at "$2" "$CR_JQ"'
    any($cfg.accounts[]; .name == $n and cr_full($at))' >/dev/null
}

# Is the conversation between turns? <turn file> <idle seconds>
# Needs a finished turn, nothing running or scheduled, and idle_secs of quiet.
# A turn stopped by the usage limit reports no such lists and cannot go on.
cr_watch_idle() {
  local turn="$1" idle="$2" mt transcript
  [[ -s "$turn" ]] || return 1
  jq -e '(.session_id // "") != "" and (.error == "rate_limit"
    or (.background_tasks == [] and (.session_crons // []) == []))' "$turn" >/dev/null 2>&1 || return 1
  [[ -e "$turn.idle" ]] || jq -e '.error == "rate_limit"' "$turn" >/dev/null 2>&1 || return 1
  mt="$(cr_mtime "$turn")" || return 1
  (( $(date +%s) - mt >= idle )) || return 1
  transcript="$(jq -r '.transcript_path // empty' "$turn")"
  [[ -f "$transcript" ]] || return 1
  mt="$(cr_mtime "$transcript")" || return 1
  (( $(date +%s) - mt >= idle ))
}

# --- Arguments --------------------------------------------------------------

# List claude's options as "<flag> <type>": 0 = no value, 1 = one, o = optional,
# m = several. Read from --help so it matches the installed version.
cr_claude_options() {
  "$1" --help 2>/dev/null </dev/null | awk '
    /^  -/ {   # deeper lines are wrapped descriptions
      sub(/^ +/, ""); sub(/  .*/, "")
      type = "0"
      if ($0 ~ /\.\.\.>/) type = "m"; else if ($0 ~ /</) type = "1"; else if ($0 ~ /\[/) type = "o"
      n = split($0, t, /[ ,]+/)
      for (i = 1; i <= n; i++) if (t[i] ~ /^-/) print t[i], type
    }'
}

# Work out which arguments a restart repeats. Options are kept; the first
# prompt and anything that picks a session are not, so a restart can never ask
# the same thing twice. Sets CR_WATCH_ARGS and CR_WATCH_SETTINGS. When that
# cannot be decided safely, returns 1 with the reason in CR_WATCH_REASON.
cr_watch_plan() {
  local options="$1" flag; shift
  CR_WATCH_ARGS=(); CR_WATCH_SETTINGS=""; CR_WATCH_REASON=""
  while (($#)); do
    case "$1" in
      --) break ;;
      --continue|-c|--fork-session|--resume=*|--session-id=*|--from-pr=*) shift; continue ;;
      --resume|-r|--session-id|--from-pr)
        shift; if (($#)) && [[ "$1" != -* ]]; then shift; fi; continue ;;
      --worktree*|-w|--tmux*|--bg|--background|--cloud*|--desktop|--teleport*|--bare|--safe-mode)
        CR_WATCH_REASON="it does not work with $1"; return 1 ;;
      --settings) CR_WATCH_SETTINGS="${2:-}"; shift; if (($#)); then shift; fi; continue ;;
      --settings=*) CR_WATCH_SETTINGS="${1#--settings=}"; shift; continue ;;
      --*=*) CR_WATCH_ARGS+=("$1"); shift; continue ;;
      -*) flag="$1"; CR_WATCH_ARGS+=("$1"); shift ;;
      *) shift; continue ;;                   # the prompt
    esac
    # The next word is either this option's value or the prompt.
    (($#)) && [[ "$1" != -* ]] || continue
    case "$(awk -v f="$flag" '$1 == f {print $2; exit}' <<<"$options")" in
      0) ;;
      1|o) CR_WATCH_ARGS+=("$1"); shift ;;
      m) while (($#)) && [[ "$1" != -* ]]; do CR_WATCH_ARGS+=("$1"); shift; done ;;
      *) CR_WATCH_REASON="cr does not know the option $flag, so it cannot tell your prompt apart"; return 1 ;;
    esac
  done
}

# Write the per-run settings file: the user's own --settings plus our hooks.
cr_watch_settings() {
  local out="$1" turn="$2" user="$3" base='{}'
  if [[ -n "$user" ]]; then
    if [[ -f "$user" ]]; then base="$(cat "$user")"; else base="$user"; fi
  fi
  printf '%s' "$base" | jq -e \
    --arg start "rm -f '$turn' '$turn.idle'" --arg idle "touch '$turn.idle'" \
    --arg stop "rm -f '$turn.idle'; cat > '$turn.new' && mv -f '$turn.new' '$turn'" '
    def hook($event; $cmd): .hooks[$event] = ((.hooks[$event] // []) + [{hooks: [{type: "command", command: $cmd}]}]);
    hook("SessionStart"; $start) | hook("UserPromptSubmit"; $start) | hook("PreToolUse"; $start)
    | hook("Stop"; $stop) | hook("StopFailure"; $stop)
    | hook("Notification"; $idle) | .hooks.Notification[-1].matcher = "idle_prompt"' > "$out" 2>/dev/null
}

# --- Background watcher -------------------------------------------------------

# Poll one account. CR_NO_USAGE_POLL (tests) trusts the cached numbers.
cr_watch_poll() {
  [[ -n "${CR_NO_USAGE_POLL:-}" ]] || cr_poll_usage "$1" >/dev/null 2>&1
}

# cr_watch_watcher <account> <child pid> <flag file> <at> <interval> <idle> <turn file>
# Hands off only when all of these hold: a fresh reading (or Claude itself)
# says this account is at the limit, a freshly polled account has room, and the
# conversation is between turns. Then writes "next<TAB>session" to the flag
# file and stops claude.
cr_watch_watcher() {
  local account="$1" child="$2" flag="$3" at="$4" interval="$5" idle="$6" turn="$7"
  local other polled next sid i

  while sleep "$interval"; do
    cr_alive "$child" || exit 0
    cr_watch_idle "$turn" "$idle" || continue

    if [[ "$(jq -r '.error // empty' "$turn" 2>/dev/null)" != "rate_limit" ]]; then
      cr_watch_poll "$account" || continue
      cr_watch_at_limit "$account" "$at" || continue
    fi

    polled=""
    while IFS= read -r other; do
      [[ -z "$other" || "$other" == "$account" ]] && continue
      if cr_watch_poll "$other"; then polled="${polled}${other}"$'\n'; fi
    done < <(cr_subscription_accounts claude)
    next="$(cr_watch_pick_next "$account" "$at" "$polled")"
    [[ -n "$next" ]] || continue

    # Polling took a moment; check again, then claim the finished turn.
    cr_watch_idle "$turn" "$idle" || continue
    mv "$turn" "$turn.claimed" 2>/dev/null || continue
    sid="$(jq -r '.session_id' "$turn.claimed")"
    cr_alive "$child" || exit 0
    printf '%s\t%s\n' "$next" "$sid" > "$flag"
    kill -TERM "$child" 2>/dev/null || true
    for i in $(seq 1 100); do
      cr_alive "$child" || exit 0
      sleep 0.1
    done
    kill -KILL "$child" 2>/dev/null || true
    exit 0
  done
}

# --- Supervisor ---------------------------------------------------------------

# cr_watch_run <account> <args…>  Never returns; exits with claude's exit code.
# Call cr_watch_plan first.
cr_watch_run() {
  local account="$1"; shift
  local at interval idle tmpdir flag turn settings
  at="$(cr_watch_at)"; interval="$(cr_watch_interval)"; idle="$(cr_watch_idle_secs)"
  tmpdir="$(mktemp -d)"
  flag="$tmpdir/handoff"; turn="$tmpdir/turn"; settings="$tmpdir/settings.json"
  cr_watch_settings "$settings" "$turn" "$CR_WATCH_SETTINGS" \
    || { rm -rf "$tmpdir"; cr_die "watch: could not read your --settings value as JSON"; }

  # The first run gets every argument as typed, except --settings, which is
  # merged into ours.
  local -a args
  args=(--settings "$settings")
  while (($#)); do
    case "$1" in
      --) args+=("$@"); break ;;
      --settings) shift; if (($#)); then shift; fi ;;
      --settings=*) shift ;;
      *) args+=("$1"); shift ;;
    esac
  done

  local child="" watcher="" rc=0 next sid dir linked
  trap '[[ -z "$watcher" ]] || kill "$watcher" 2>/dev/null || true
        [[ -z "$child" ]] || kill "$child" 2>/dev/null || true
        rm -rf "$tmpdir"' EXIT
  # A no-op command, not "": an ignored signal would be inherited by claude and
  # break Ctrl-C there.
  trap ' ' INT
  trap '[[ -z "$child" ]] || kill -TERM "$child" 2>/dev/null || true' TERM

  while :; do
    rm -f "$flag" "$turn" "$turn.idle" "$turn.claimed"
    dir="$(cr_account_dir "$account" || true)"
    cr_claude_env "$dir"

    # Background job so we can supervise it. Inherit cr's own stdin (<&0): the
    # default would be /dev/null, and reopening /dev/tty crashes native Claude
    # (Bun kqueue EINVAL, issue #1).
    cr_build_exec
    "${CR_EXEC[@]}" "${args[@]}" <&0 &
    child=$!
    cr_watch_watcher "$account" "$child" "$flag" "$at" "$interval" "$idle" "$turn" &
    watcher=$!

    rc=0
    wait "$child" 2>/dev/null || rc=$?
    # A signal ends `wait` early; keep waiting while claude is still there.
    while cr_alive "$child"; do
      rc=0
      wait "$child" 2>/dev/null || rc=$?
    done
    child=""
    kill "$watcher" 2>/dev/null || true
    wait "$watcher" 2>/dev/null || true
    watcher=""

    [[ -s "$flag" ]] || break
    IFS=$'\t' read -r next sid < "$flag" || true

    [[ -t 0 ]] && { stty sane <&0 2>/dev/null || true; }
    linked=0
    cr_link_session "$sid" "$next" || linked=$?
    if (( linked == 1 )); then
      cr_warn "watch: could not share this conversation with '$next'; staying on '$account'"
      next="$account"
    else
      printf '%s↻%s %s%s%s is near its limit — continuing on %s%s%s (session %s…)\n' \
        "$C_YELLOW" "$C_RESET" "$C_BOLD" "$account" "$C_RESET" \
        "$C_ACCENT$C_BOLD" "$next" "$C_RESET" "${sid:0:8}" >&2
    fi
    args=(--settings "$settings" ${CR_WATCH_ARGS[@]+"${CR_WATCH_ARGS[@]}"} --resume "$sid")
    cr_mark_used "$next"
    printf '%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$next" "watch-handoff" >> "$CR_LOG" 2>/dev/null || true
    account="$next"
  done
  exit "$rc"
}
