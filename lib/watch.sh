#!/usr/bin/env bash
# watch.sh — supervised launch: keep a Claude or Codex conversation going by
# restarting it on another account before the current one hits its limit.
# Requires common.sh, usage.sh and sessions.sh. Bash 3.2 compatible.
#
# How it knows it is safe to restart: Claude Code hooks, passed with --settings
# for this run only, write a file when a turn ends and remove it when one
# starts. The file names the session, so nothing is guessed from transcripts.
# Another Stop hook can still make Claude go on, so a normal turn also needs
# Claude's own "waiting for you" notification (<file>.idle), which it sends
# after about a minute without work or typing. No files: never interrupt.
#
# Codex needs no hooks: the conversation file it has open says when a turn starts and ends
# (cr_codex_turn below), and the terminal says when somebody last typed.

cr_watch_at()        { cr_config_read | jq -r '.watchAtPct // 90'; }
cr_watch_interval()  { cr_config_read | jq -r '.watchIntervalSeconds // 120'; }
cr_watch_idle_secs() { cr_config_read | jq -r '.watchIdleSeconds // 30'; }

cr_alive() { ps -p "$1" -o pid= >/dev/null 2>&1; }

# Echo the best handoff target: a signed-in subscription other than the current
# one, below at_pct. api accounts are never chosen (pay-per-token). With a third
# argument (newline-separated names) only those accounts are considered.
cr_watch_pick_next() {
  cr_config_read | jq -r --arg cur "$1" --argjson at "$2" --arg only "${3-*}" --arg p "${4:-claude}" "$CR_JQ"'
    ($only | split("\n")) as $names
    | [$cfg.accounts[]
       | select(cr_in_rotation($p) and (.kind // "subscription") == "subscription")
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

# --- Codex --------------------------------------------------------------------

CR_CODEX_MOVE="$CR_HOME/codex.move"        # `cr switch <codex account>` writes its name here

# Seconds since the terminal last got input; large without a terminal.
cr_tty_quiet() {
  local at
  [[ "$1" == /dev/* ]] || { echo 99999; return; }
  at="$(stat -f %a "$1" 2>/dev/null)" && [[ "$at" =~ ^[0-9]+$ ]] || at="$(stat -c %X "$1" 2>/dev/null)" || return 1
  echo $(( $(date +%s) - at ))
}

# Is a command still running that Codex started? Its helpers (MCP servers) start
# with a new conversation, or when an old one is opened; commands start later.
cr_codex_busy() {  # <pid> <seconds since the conversation began>
  ps -axo pid=,ppid=,etime= | awk -v root="$1" -v began="$2" '
    function secs(t,  a, n, d) { d = 0; if (split(t, a, "-") == 2) { d = a[1]; t = a[2] } n = split(t, a, ":")
      return d * 86400 + (n == 3 ? a[1] * 3600 : 0) + a[n-1] * 60 + a[n] }
    { age[$1] = secs($3); up[$1] = $2 }
    END { if (!(root in age)) exit 0
      from = (began + 0 <= age[root] ? began - 4 : age[root] - 10)
      for (p in up) if (up[p] == root && age[p] < from) exit 0
      exit 1 }'
}

# The conversation files that a process has open.
cr_codex_open() {
  { if [[ -d "/proc/$1/fd" ]]; then readlink "/proc/$1/fd/"*
    else PATH="$PATH:/usr/sbin" lsof -w -p "$1" -Fn | sed -n 's/^n//p'; fi; } 2>/dev/null | grep '/rollout-[^/]*\.jsonl$' | sort -u
}

# Write the turn file that cr_watch_idle reads, from the conversation that this
# Codex has open. Unsure means no turn file.
cr_codex_turn() {  # <turn file> <pid>
  local turn="$1" pid f="" c quiet
  rm -f "$turn" "$turn.idle"
  # The npm package starts the real program as its child.
  pid="$(ps -axo pid=,ppid=,comm= | awk -v p="$2" '$2 == p && /[ \/]codex$/ { print $1; exit }')"; pid="${pid:-$2}"
  while IFS= read -r c; do
    head -1 "$c" | jq -e '.payload | .thread_source != "subagent" and (.source | type) == "string"' >/dev/null 2>&1 || continue
    [[ -z "$f" ]] || return 1
    f="$c"
  done < <(cr_codex_open "$pid")
  [[ -f "$f" ]] || return 1
  case "$(tail -n 80 "$f" | jq -r 'select(.type == "event_msg") | .payload.type | select(IN("task_started", "task_complete", "turn_aborted", "error"))' 2>/dev/null | tail -1)" in
    task_complete|turn_aborted|error) ;; *) return 1 ;;
  esac
  quiet="$(cr_tty_quiet "$CR_CX_TTY")" && (( quiet >= 60 )) || return 1
  c="$(head -1 "$f" | jq -r '.timestamp[:19] + "Z" | now - fromdate | floor' 2>/dev/null)" || return 1
  ! cr_codex_busy "$pid" "$c" || return 1
  c="$(basename "$f" .jsonl)"
  jq -n --arg s "${c: -36}" --arg f "$f" '{session_id: $s, transcript_path: $f, background_tasks: []}' > "$turn" || return 1
  touch -r "$f" "$turn" && touch "$turn.idle"
}

# Which arguments a restart of Codex repeats: options are kept, the prompt, its
# images and what picks a conversation are not. <codex --help> [args…]
cr_codex_watch_plan() {
  local help="$1" first="" flag type; shift
  CR_WATCH_ARGS=(); CR_WATCH_SETTINGS=""; CR_WATCH_REASON=""
  [[ "$help" == *--no-daemon* ]] || { CR_WATCH_REASON="this Codex version is too old"; return 1; }
  while (($#)); do
    flag="${1%%=*}"
    case "$1" in
      --) break ;;
      --remote*|--cloud|--env|--worktree|-h|--help|-V|--version) CR_WATCH_REASON="it does not work with $1"; return 1 ;;
      --last|--all|--include-non-interactive|--no-daemon|--image=*) shift; continue ;;
      --*=*) CR_WATCH_ARGS+=("$1"); shift; continue ;;
      -*) ;;
      *)
        if [[ -z "$first" ]]; then
          first="$1"
          if [[ "$1" != resume && "$1" != fork ]] && awk '/^Commands:/ {f=1; next} /^[^ ]/ {f=0} f && /^  [a-z]/ {print $1}' <<<"$help" | grep -qxF -- "$1"; then
            CR_WATCH_REASON="'codex $1' is not a conversation"; return 1
          fi
        fi
        shift; continue ;;
    esac
    type="$(awk -v f="$flag" '/^ +-/ { n = split($0, t, /[ ,]+/); for (i = 1; i <= n; i++) if (t[i] == f) { print ($0 ~ /</) ? 1 : 0; exit } }' <<<"$help")"
    case "$flag" in
      -i|--image) shift; while (($#)) && [[ "$1" != -* && "$1" == *.* ]]; do shift; done; continue ;;
    esac
    CR_WATCH_ARGS+=("$1"); shift
    case "$type" in
      0) ;;
      1) if (($#)); then CR_WATCH_ARGS+=("$1"); shift; fi ;;
      *) CR_WATCH_REASON="cr does not know the option $flag, so it cannot tell your prompt apart"; return 1 ;;
    esac
  done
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
  local other polled next sid i p="${CR_PROVIDER:-claude}" seen="" asked

  while sleep "$interval"; do
    cr_alive "$child" || exit 0
    [[ "$p" != codex ]] || cr_codex_turn "$turn" "$child" || continue
    cr_watch_idle "$turn" "$idle" || continue

    asked=""
    if [[ "$p" == codex ]]; then
      if [[ "$CR_CODEX_MOVE" -nt "$CR_CX_START" ]]; then asked="$(head -1 "$CR_CODEX_MOVE")"; fi
      [[ "$asked" != "$account" ]] || asked=""
      # Asking Codex starts a program, so once for every turn is enough.
      if [[ -z "$asked" && "$seen" == "$(cr_mtime "$turn" || true)" ]] && ! cr_watch_at_limit "$account" "$at"; then continue; fi
    fi

    if [[ -z "$asked" && "$(jq -r '.error // empty' "$turn" 2>/dev/null)" != "rate_limit" ]]; then
      cr_watch_poll "$account" || continue
      seen="$(cr_mtime "$turn" || true)"
      cr_watch_at_limit "$account" "$at" || continue
    fi

    polled=""
    while IFS= read -r other; do
      [[ -z "$other" || "$other" == "$account" ]] && continue
      [[ -z "$asked" || "$other" == "$asked" ]] || continue
      if cr_watch_poll "$other"; then polled="${polled}${other}"$'\n'; fi
    done < <(cr_subscription_accounts "$p")
    next="$(cr_watch_pick_next "$account" "$([[ -n "$asked" ]] && echo 100 || echo "$at")" "$polled" "$p")"
    if [[ -z "$next" ]]; then
      [[ -z "$asked" ]] || : > "$CR_CX_START"      # it cannot take over, so forget that request
      continue
    fi

    # Polling took a moment; check again, then claim the finished turn.
    [[ "$p" != codex ]] || cr_codex_turn "$turn" "$child" || continue
    cr_watch_idle "$turn" "$idle" || continue
    mv "$turn" "$turn.claimed" 2>/dev/null || continue
    sid="$(jq -r '.session_id' "$turn.claimed")"
    # While the old one still runs: when this fails, nothing has happened.
    if [[ "$p" == codex ]] && ! cr_codex_link_file "$(jq -r '.transcript_path' "$turn.claimed")" "$next"; then
      [[ -z "$asked" ]] || : > "$CR_CX_START"
      continue
    fi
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

# cr_watch_run <account> <args…>  Never returns; exits with the tool's exit code.
# Call cr_watch_plan, or for Codex cr_codex_watch_plan, first.
cr_watch_run() {
  local account="$1"; shift
  local at interval idle tmpdir flag turn settings
  at="$(cr_watch_at)"; interval="$(cr_watch_interval)"; idle="$(cr_watch_idle_secs)"
  tmpdir="$(mktemp -d)"
  flag="$tmpdir/handoff"; turn="$tmpdir/turn"; settings="$tmpdir/settings.json"
  local -a args
  if [[ "$CR_PROVIDER" == codex ]]; then
    # Without the shared background server, which would keep the old account.
    args=(--no-daemon)
    CR_CX_START="$tmpdir/start"; CR_CX_TTY="$(tty <&0 2>/dev/null)" || CR_CX_TTY=""
    [[ "$CR_WATCH" != auto ]] || at="$(cr_config_read | jq -r '.autoSwitch.at // 95')"
  else
    cr_watch_settings "$settings" "$turn" "$CR_WATCH_SETTINGS" \
      || { rm -rf "$tmpdir"; cr_die "watch: could not read your --settings value as JSON"; }
    # The first run gets every argument as typed, except --settings, which is
    # merged into ours.
    args=(--settings "$settings")
  fi
  while (($#)); do
    case "$1" in
      --) args+=("$@"); break ;;
      --settings) shift; if (($#)); then shift; fi ;;
      --settings=*|--no-daemon) shift ;;
      *) args+=("$1"); shift ;;
    esac
  done

  local child="" watcher="" rc=0 next sid="" dir linked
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
    if [[ "$CR_PROVIDER" == codex ]]; then
      cr_account_exists "$account" || cr_die "'$account' is not in the list any more. Continue with: cr codex resume ${sid:-}"
      cr_codex_prepare_env "$dir"; : > "$CR_CX_START"
    else cr_claude_env "$dir"; fi

    # Background job so we can supervise it. Inherit cr's own stdin (<&0): the
    # default would be /dev/null, and reopening /dev/tty crashes native Claude
    # (Bun kqueue EINVAL, issue #1).
    cr_build_exec
    # Bash makes a background job ignore Ctrl-C, and so would every command that
    # the tool runs; perl puts that back.
    perl -e '$SIG{INT} = $SIG{QUIT} = "DEFAULT"; exec @ARGV; exit 127' "${CR_EXEC[@]}" "${args[@]}" <&0 &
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
    if [[ "$CR_PROVIDER" == codex ]]; then
      # What Codex may leave on: paste, focus and mouse reports, keyboard modes, its own screen.
      [[ ! -t 1 ]] || printf '\033[?2004l\033[?1004l\033[?1000l\033[?1002l\033[?1003l\033[?1006l\033[<u\033[?1049l\033[<u\033[?25h'
    else cr_link_session "$sid" "$next" || linked=$?; fi
    if (( linked == 1 )); then
      cr_warn "watch: could not share this conversation with '$next'; staying on '$account'"
      next="$account"
    else
      printf '%s↻%s %s%s%s — continuing on %s%s%s (session %s…)\n' \
        "$C_YELLOW" "$C_RESET" "$C_BOLD" "$account" "$C_RESET" \
        "$C_ACCENT$C_BOLD" "$next" "$C_RESET" "${sid:0:8}" >&2
    fi
    if [[ "$CR_PROVIDER" == codex ]]; then
      args=(--no-daemon resume ${CR_WATCH_ARGS[@]+"${CR_WATCH_ARGS[@]}"} "$sid")
    else args=(--settings "$settings" ${CR_WATCH_ARGS[@]+"${CR_WATCH_ARGS[@]}"} --resume "$sid"); fi
    cr_mark_used "$next"
    printf '%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$next" "watch-handoff" >> "$CR_LOG" 2>/dev/null || true
    account="$next"
  done
  exit "$rc"
}
