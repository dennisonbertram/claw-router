#!/usr/bin/env bash
# <xbar.title>Claw Router</xbar.title>
# <xbar.version>v1.0.0</xbar.version>
# <xbar.author>Dennison Bertram</xbar.author>
# <xbar.author.github>dennisonbertram</xbar.author.github>
# <xbar.desc>Menu-bar watcher for Claude, Codex and Devin account headroom via Claw Router (cr). Shows binding-constraint usage, per-window bars, and provider-scoped policy/pin actions.</xbar.desc>
# <swiftbar.hideAbout>true</swiftbar.hideAbout>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>
# <swiftbar.hideLastUpdated>true</swiftbar.hideLastUpdated>
# <swiftbar.hideDisablePlugin>true</swiftbar.hideDisablePlugin>
# <swiftbar.hideSwiftBar>true</swiftbar.hideSwiftBar>
# <xbar.dependencies>cr,jq</xbar.dependencies>
# <xbar.var>string(CLAWROUTER_CR=cr): Path/name of the cr binary. Override when cr is not on SwiftBar's PATH.</xbar.var>
# <xbar.var>string(CLAWROUTER_JQ=jq): Path/name of the jq binary.</xbar.var>
# <xbar.var>string(CLAWROUTER_PROVIDER=all): What to show: all, claude, codex, devin, cursor, gemini, antigravity, grok or opencode.</xbar.var>
# <xbar.var>string(CLAWROUTER_NOTIFY=1): Set to 0 or false to silence exhaust notifications.</xbar.var>
#
# The .30s. in the filename sets the refresh interval to 30 seconds.
# Rename to .1m. for a 60-second interval, etc.

# NOT -e: a plugin must never die mid-render and leave an empty menu.
set -uo pipefail

# --- Tool resolution -------------------------------------------------------
# SwiftBar runs with a minimal PATH. Prepend common locations so cr and jq resolve.
PATH="/opt/homebrew/bin:/usr/local/bin:${HOME}/.local/bin:${PATH}"

CR_BIN="${CLAWROUTER_CR:-cr}"
JQ_BIN="${CLAWROUTER_JQ:-jq}"
PROVIDER="${CLAWROUTER_PROVIDER:-all}"
SECTION="${CLAWROUTER_SECTION:-}"   # set when run for one part of the "all" menu
LAUNCHCTL="${CLAWROUTER_LAUNCHCTL:-launchctl}"
LABEL="com.clawrouter.refresh"
AGENT_DOMAIN="gui/$(id -u 2>/dev/null || echo 0)"

# Resolve this plugin's real directory (handles SwiftBar symlinks).
self="${BASH_SOURCE[0]}"
while [ -L "$self" ]; do
  d=$(cd -P "$(dirname "$self")" && pwd)
  self=$(readlink "$self")
  case "$self" in /*) ;; *) self="$d/$self" ;; esac
done
MENUBAR_DIR=$(cd -P "$(dirname "$self")" && pwd)
AGENT_SH="$MENUBAR_DIR/agent.sh"

# Detect whether the background refresh LaunchAgent is loaded.
agent_loaded=0
if command -v "$LAUNCHCTL" >/dev/null 2>&1; then
  "$LAUNCHCTL" print "$AGENT_DOMAIN/$LABEL" >/dev/null 2>&1 && agent_loaded=1 || true
fi

# Check for required tools before doing anything else.
if ! command -v "$CR_BIN" >/dev/null 2>&1 || ! command -v "$JQ_BIN" >/dev/null 2>&1; then
  printf '🦞 ⚠\n'
  echo '---'
  if ! command -v "$CR_BIN" >/dev/null 2>&1; then
    printf 'cr not found on PATH. Set CLAWROUTER_CR to the absolute path (e.g. %s).\n' "$(command -v cr 2>/dev/null || echo /opt/homebrew/bin/cr)"
  fi
  if ! command -v "$JQ_BIN" >/dev/null 2>&1; then
    printf 'jq not found on PATH. Set CLAWROUTER_JQ to the absolute path (e.g. %s).\n' "$(command -v jq 2>/dev/null || echo /opt/homebrew/bin/jq)"
  fi
  printf 'In SwiftBar: right-click the plugin → Plugin Settings to set env vars.\n'
  exit 0
fi

# --- Fetch cached data (fast, no network, no Keychain) ---------------------
case "$PROVIDER" in
  claude|codex|devin|cursor|gemini|antigravity|grok|opencode|all) ;;
  *)
    printf '🦞 ⚠\n---\nUnknown provider: %s (use all, claude, codex, devin, cursor, gemini, antigravity, grok or opencode).\n' "$PROVIDER"
    exit 0 ;;
esac

print_refresh() {
# --- Actions section -------------------------------------------------------
echo '---'
# ACTION-LINE FORMAT: SwiftBar parses ONE "|" and then space-separated key=value
# params. Extra " | " separators between params corrupt the keys ("param1"
# parses as "| param1"), which silently drops BOTH terminal=false and the args —
# the click then opens a Terminal window running the bare command. So: exactly
# one pipe per action line, and quote path values (quotes are parsed + stripped)
# so spaced install dirs survive.
# "Refresh now" delegates to the background agent (no Keychain prompts in the plugin).
# If the agent is not loaded, offer to install it instead.
if [[ "$agent_loaded" -eq 1 ]]; then
  # kick-wait BLOCKS until the forced poll writes a fresh snapshot, so the
  # refresh=true re-render below shows real data. A bare `kickstart` returns
  # instantly and the menu would redraw the pre-kick (stale) cache — which reads
  # as "Refresh did nothing". SwiftBar/xbar shows a running indicator meanwhile.
  printf 'Refresh now | shell="%s" param1=kick-wait terminal=false refresh=true\n' \
    "$AGENT_SH"
else
  printf 'Enable background refresh… | shell="%s" param1=install terminal=true refresh=true\n' "$AGENT_SH"
fi
}

# --- All services in one menu: run this script once for each, then join ----
SERVICES="claude codex devin cursor gemini antigravity grok opencode"
if [[ "$PROVIDER" == "all" ]]; then
  parts="$(mktemp -d)" || { printf '🦞 ⚠\n---\nCould not create a temporary folder.\n'; exit 0; }
  trap 'rm -rf "$parts"' EXIT
  for p in $SERVICES; do
    CLAWROUTER_SECTION=1 CLAWROUTER_PROVIDER="$p" bash "$MENUBAR_DIR/${self##*/}" > "$parts/$p" 2>/dev/null &
  done
  wait
  title=(); text=""; any=0
  for p in $SERVICES; do
    [[ -s "$parts/$p" ]] || continue
    left="$(head -1 "$parts/$p")"; any=1
    # Services without usage limits have no number to put in the bar.
    case "$p $left" in "cursor —"|"gemini —"|"antigravity —"|"grok —"|"opencode —") continue ;; esac
    title+=("$p" "$left"); text="${text:+$text  }$p $left"
  done
  if (( ! any )); then
    printf '🦞 —\n---\nNo accounts yet — open a terminal and run: cr login\n'
    exit 0
  fi
  # Draw the logos only when a number changed.
  cache="${TMPDIR:-/tmp}/clawrouter-title"; image=""
  [[ -n "$text" ]] || text="🦞"
  [[ "$(head -1 "$cache" 2>/dev/null)" != "$text" ]] || image="$(sed -n 2p "$cache")"
  if [[ -z "$image" && ${#title[@]} -gt 0 ]]; then
    image="$(osascript -l JavaScript "$MENUBAR_DIR/title.js" "$MENUBAR_DIR/logos" "${title[@]}" 2>/dev/null)" || image=""
    printf '%s\n%s\n' "$text" "$image" > "$cache" 2>/dev/null || true
  fi
  if [[ -n "$image" ]]; then printf '| templateImage=%s\n' "$image"; else printf '%s\n' "$text"; fi
  # Account lines are "plan<tab>account<tab>rest"; line the columns up.
  for p in $SERVICES; do
    [[ -s "$parts/$p" ]] || continue
    echo '---'
    tail -n +2 "$parts/$p"
  done > "$parts/menu"
  awk -F '\t' 'NR == FNR { if (NF == 3) { if (length($1) > a) a = length($1); if (length($2) > b) b = length($2) }; next }
    NF == 3 { printf "%-" a "s  %-" b "s  %s\n", $1, $2, $3; next } { print }' "$parts/menu" "$parts/menu"
  print_refresh
  printf 'Open Claw Router ↗ | href=https://dennisonbertram.github.io/claw-router/\n'
  exit 0
fi

# Always name the provider: cr's default provider is configurable.
data="$("$CR_BIN" --provider "$PROVIDER" status --json 2>/dev/null)" || data=""

# Validate JSON, and drop windows without numeric percentages so nothing below
# does arithmetic on null.
if [[ -n "$data" ]]; then
  data="$(printf '%s' "$data" | "$JQ_BIN" -ce '
    .accounts = [(.accounts // [])[] | .windows = [(.windows // [])[]
      | select((.usedPct | type) == "number" and (.leftPct | type) == "number")]]
  ' 2>/dev/null)" || data=""
fi
if [[ -n "$SECTION" && "$("$JQ_BIN" '.accounts | length' <<<"${data:-null}" 2>/dev/null || echo 0)" == 0 ]]; then
  exit 0
fi
if [[ -z "$data" ]]; then
  printf '🦞 —\n'
  echo '---'
  printf 'No data yet — open a terminal and run: cr status --refresh\n'
  exit 0
fi

# --- Compute title ---------------------------------------------------------
# An account's headroom is its tightest window. The title shows the pinned
# account's headroom, else the best in-rotation account's (routing avoids full
# ones), else 0 when every in-rotation account is exhausted.
# Rolled-over windows are frozen pre-reset numbers, not current headroom — exclude
# them. `!= true` (not `== false`) so older cached JSON lacking the field still
# counts as live.
title_left="$(printf '%s' "$data" | "$JQ_BIN" -r '
  def headroom: [.windows[] | select(.rolledOver != true) | .leftPct] | min // empty;
  .pinned as $pin
  | [.accounts[] | select(.name == $pin)] as $pinned
  | [.accounts[] | select(.inRotation == true)] as $rot
  | if ($pinned | length) > 0 then $pinned[0] | headroom
    elif ($rot | length) > 0 and ($rot | all(.exhausted == true)) then 0
    else [$rot[] | select(.exhausted != true) | headroom] | max // empty
    end
')" || title_left=""

if [[ -z "$title_left" ]]; then
  title_text="🦞 —"
else
  title_text="🦞 ${title_left}%"
fi
# No color: macOS then draws it like its own icons, readable on any wallpaper.
if [[ -n "$SECTION" ]]; then
  printf '%s\n' "${title_left:-—}${title_left:+%}"
else
  printf '%s\n' "$title_text"
  echo '---'
fi

# --- Helper: unicode bar from leftPct, 10 cells unless told otherwise ------------------------------
make_bar() {
  local left="$1" cells="${2:-10}" filled i bar=""
  # Round to nearest cell.
  filled="$(awk -v l="$left" -v c="$cells" 'BEGIN{ f=int(l/100*c+0.5); if(f<0)f=0; if(f>c)f=c; print f }')" || filled=0
  for ((i=0; i<filled; i++)); do bar="${bar}█"; done
  for ((i=filled; i<cells; i++)); do bar="${bar}░"; done
  printf '%s' "$bar"
}

# Every row needs an explicit hex color, or macOS draws it grey. SwiftBar says
# whether the menu is dark. A click redraws the menu.
if [[ "${OS_APPEARANCE:-Dark}" == "Light" ]]; then
  TEXT='#000000'; GOOD='#1a7f37'; LOW='#9a6700'; BAD='#cf222e'
  NAME='#b45309'; [[ "$PROVIDER" != codex ]] || NAME='#0550ae'
  case "$PROVIDER" in devin) NAME='#0f766e' ;; cursor) NAME='#57606a' ;; gemini) NAME='#6639ba' ;; antigravity) NAME='#0b57d0' ;; grok) NAME='#a0306a' ;; opencode) NAME='#5c6b00' ;; esac
else
  TEXT='#cfe3ff'; GOOD='#4ade80'; LOW='#fbbf24'; BAD='#ff7b72'
  NAME='#ffb070'; [[ "$PROVIDER" != codex ]] || NAME='#7cc4ff'
  case "$PROVIDER" in devin) NAME='#5eead4' ;; cursor) NAME='#d0d7de' ;; gemini) NAME='#c4a7ff' ;; antigravity) NAME='#a8c7fa' ;; grok) NAME='#ff9ecb' ;; opencode) NAME='#d4e157' ;; esac
fi
ROW="font=Menlo size=14 refresh=true color=$TEXT"
# Same row, colored by how much is left.
left_row() {
  local c="$BAD"
  if [[ "$1" -ge 50 ]]; then c="$GOOD"; elif [[ "$1" -ge 20 ]]; then c="$LOW"; fi
  printf '%s' "${ROW% color=*} color=$c"
}

# --- Helper: compact "resets in" delta from ISO-8601 timestamp -------------
fmt_reset() {
  local iso="$1"
  [[ -z "$iso" || "$iso" == "null" ]] && return 0
  command -v python3 >/dev/null 2>&1 || return 0
  python3 -I - "$iso" <<'PY' 2>/dev/null || true
import sys, datetime
iso = sys.argv[1].replace("Z", "+00:00")
try:
    t = datetime.datetime.fromisoformat(iso)
except Exception:
    sys.exit(0)
now = datetime.datetime.now(datetime.timezone.utc)
s = int((t - now).total_seconds())
if s <= 0:
    print("now"); sys.exit(0)
d, r = divmod(s, 86400); h, r = divmod(r, 3600); m, _ = divmod(r, 60)
print(f"{d}d{h:02d}h" if d else (f"{h}h{m:02d}m" if h else f"{m}m"))
PY
}

# --- Helper: compact "ago" delta for a PAST ISO-8601 timestamp --------------
# Empty output when the timestamp is in the future, unparseable, or python3 is
# missing — callers degrade to text without a time.
fmt_ago() {
  local iso="$1"
  [[ -z "$iso" || "$iso" == "null" ]] && return 0
  command -v python3 >/dev/null 2>&1 || return 0
  python3 -I - "$iso" <<'PY' 2>/dev/null || true
import sys, datetime
iso = sys.argv[1].replace("Z", "+00:00")
try:
    t = datetime.datetime.fromisoformat(iso)
except Exception:
    sys.exit(0)
now = datetime.datetime.now(datetime.timezone.utc)
s = int((now - t).total_seconds())
if s < 0:
    sys.exit(0)
d, r = divmod(s, 86400); h, r = divmod(r, 3600); m, _ = divmod(r, 60)
print(f"{d}d{h:02d}h" if d else (f"{h}h{m:02d}m" if h else f"{m}m"))
PY
}

# --- Header: policy + next pick -------------------------------------------
policy="$(printf '%s' "$data" | "$JQ_BIN" -r '.policy')" || policy="round-robin"
pinned="$(printf '%s' "$data" | "$JQ_BIN" -r '.pinned // ""')" || pinned=""
next_name="$(printf '%s' "$data" | "$JQ_BIN" -r '.next.name // ""')" || next_name=""
next_note="$(printf '%s' "$data" | "$JQ_BIN" -r '.next.note // ""')" || next_note=""
selected_provider="$(printf '%s' "$data" | "$JQ_BIN" -r --arg p "$PROVIDER" '.provider // $p')" || selected_provider="$PROVIDER"

header_line="Provider: ${selected_provider}  Policy: ${policy}"
[[ -n "$pinned" ]] && header_line="${header_line}  · pinned: ${pinned}"

if [[ -n "$next_name" ]]; then
  header_line="${header_line}  Next: ${next_name}"
  [[ -n "$next_note" ]] && header_line="${header_line} (${next_note})"
else
  header_line="${header_line}  Next: ${next_note:-round-robin (run cr)}"
fi

auto_on="$(printf '%s' "$data" | "$JQ_BIN" -r '.autoSwitch.on == true')" || auto_on=false
auto_at="$(printf '%s' "$data" | "$JQ_BIN" -r '.autoSwitch.at // 95')" || auto_at=95

CR_ACTION_BIN="$(command -v "$CR_BIN" 2>/dev/null || printf '%s' "$CR_BIN")"
print_actions() {
if [[ "$PROVIDER" == claude ]]; then
  if [[ "$auto_on" == true ]]; then flip=off; else flip=on; fi
  printf 'Switch open sessions at %s%% | checked=%s shell="%s" param1=config param2=auto-switch param3=%s terminal=false refresh=true\n' \
    "$auto_at" "$auto_on" "$CR_ACTION_BIN" "$flip"
fi
# Action clicks exec under SwiftBar's own minimal GUI PATH — this plugin's
# PATH fix-up above doesn't apply to them — so a bare "cr" won't resolve there.
# Hand actions the absolute path instead.
printf '%s\n' 'Policy'
for p in round-robin lru random usage-aware; do
  printf -- '--%s | shell="%s" param1=--provider param2="%s" param3=policy param4=%s terminal=false refresh=true\n' \
    "$p" "$CR_ACTION_BIN" "$selected_provider" "$p"
done
printf '%s\n' 'Pin account'
# The status contract owns provider-specific eligibility through inRotation.
pin_names="$(printf '%s' "$data" | "$JQ_BIN" -r '.accounts[] | select(.inRotation == true) | .name')" || pin_names=""
while IFS= read -r pname; do
  [[ -z "$pname" ]] && continue
  printf -- '--%s | shell="%s" param1=--provider param2="%s" param3=use param4="%s" terminal=false refresh=true\n' \
    "$pname" "$CR_ACTION_BIN" "$selected_provider" "$pname"
done <<< "$pin_names"
printf -- '--Clear pin | shell="%s" param1=--provider param2="%s" param3=use param4=--clear terminal=false refresh=true\n' \
  "$CR_ACTION_BIN" "$selected_provider"
}

if [[ -n "$SECTION" ]]; then
  case "$PROVIDER" in claude) service=Claude ;; codex) service=Codex ;; devin) service=Devin ;;
    cursor) service=Cursor ;; gemini) service=Gemini ;; antigravity) service=Antigravity ;; grok) service=Grok ;; *) service=OpenCode ;; esac
  # Colored by an ANSI code: SwiftBar drops the logo of a row with color= once
  # the mouse has been over it.
  case "$PROVIDER ${OS_APPEARANCE:-Dark}" in
    "claude Light") ansi=130 ;; "codex Light") ansi=25 ;; "devin Light") ansi=30 ;;
    "cursor Light") ansi=240 ;; "gemini Light") ansi=61 ;; "antigravity Light") ansi=26 ;; "grok Light") ansi=126 ;; "opencode Light") ansi=58 ;;
    cursor*) ansi=252 ;; gemini*) ansi=147 ;; antigravity*) ansi=153 ;; grok*) ansi=211 ;; opencode*) ansi=185 ;;
    claude*) ansi=215 ;; codex*) ansi=117 ;; *) ansi=79 ;;
  esac
  printf '\033[38;5;%sm%s | %s ansi=true templateImage=%s\n' "$ansi" "$service" "font=Menlo-Bold size=15 refresh=true" \
    "$(base64 < "$MENUBAR_DIR/logos/$PROVIDER.svg" | tr -d '\n')"
  # Its policy and pin live in the heading's submenu.
  printf -- '--%s\n' "${header_line#*  }"
  print_actions | sed 's/^/--/'
else
  printf '%s | '"$ROW"'\n' "$header_line"
  echo '---'
fi

# --- Stale-data hint (shown only when agent is not loaded) -----------------
stale_inrotation="$(printf '%s' "$data" | "$JQ_BIN" -r '[.accounts[] | select(.inRotation==true and .stale==true and ((.windows // []) | length) > 0)] | length')" || stale_inrotation=0
if [[ -z "$SECTION" && "${stale_inrotation:-0}" -gt 0 && "$agent_loaded" -eq 0 ]]; then
  printf '%s\n' '⚠ Usage is stale — turn on "Enable background refresh" below | '"$ROW"
fi

# --- Per-account rows: in-rotation first, then non-rotating ---------------
# Read all accounts as JSON lines; sort inRotation=true first.
acct_json_list="$(printf '%s' "$data" | "$JQ_BIN" -c '[.accounts[] | {name,provider:(.provider // "claude"),kind,email,plan,inRotation,usagePct,exhausted,stale,windows,enabled,loginExpired,resetCredits,extraUsd,mainLogin}] | sort_by(.inRotation | not)')" || acct_json_list="[]"

# Track whether we have printed the separator between rotating and non-rotating.
prev_in_rotation=-1  # -1 = not started

acct_count="$(printf '%s' "$acct_json_list" | "$JQ_BIN" 'length')" || acct_count=0

# In the joint menu an account is one aligned line; its details are a submenu.
if [[ -n "$SECTION" ]]; then
  detail="$(mktemp)" || exit 0
  trap 'rm -f "$detail"' EXIT
  # Show the email, plus what the name adds after it (a workspace). Accounts
  # that would look the same keep their own names.
  shown="$(printf '%s' "$acct_json_list" | "$JQ_BIN" -c 'map(.name as $n | (.email // "") as $e
    | ($n | ascii_downcase | index($e | ascii_downcase)) as $i
    | {n: $n, s: (if $e == "" then $n elif $i then $e + ($n[($i + ($e | length)):] | sub("^-"; " ")) else $e end)})
    | . as $all | map(.s as $s | if ([$all[] | select(.s == $s)] | length) > 1 then .n else $s end)')" || shown="[]"
fi

for ((i=0; i<acct_count; i++)); do
  acct="$(printf '%s' "$acct_json_list" | "$JQ_BIN" -c ".[$i]")" || continue
  aname="$(printf '%s' "$acct" | "$JQ_BIN" -r '.name')" || aname="?"
  aemail="$(printf '%s' "$acct" | "$JQ_BIN" -r '.email // ""')" || aemail=""
  aplan="$(printf '%s' "$acct" | "$JQ_BIN" -r '.plan // ""')" || aplan=""
  ain="$(printf '%s' "$acct" | "$JQ_BIN" -r '.inRotation')" || ain="false"
  aexhausted="$(printf '%s' "$acct" | "$JQ_BIN" -r '.exhausted')" || aexhausted="false"
  astale="$(printf '%s' "$acct" | "$JQ_BIN" -r '.stale')" || astale="false"
  aexpired="$(printf '%s' "$acct" | "$JQ_BIN" -r '.loginExpired == true')" || aexpired="false"
  apaused="$(printf '%s' "$acct" | "$JQ_BIN" -r '.enabled == false')" || apaused="false"
  awindows="$(printf '%s' "$acct" | "$JQ_BIN" -c '.windows')" || awindows="[]"
  awin_count="$(printf '%s' "$awindows" | "$JQ_BIN" 'length')" || awin_count=0

  # Thin separator between in-rotation and non-rotating groups.
  if [[ -z "$SECTION" && "$prev_in_rotation" -eq 1 && "$ain" == "false" ]]; then
    echo '---'
  fi
  prev_in_rotation="$([ "$ain" == "true" ] && echo 1 || echo 0)"

  # Build account name line.
  name_label="◆ ${aplan:+${aplan}  }${aname}"
  row="${ROW% color=*} color=$NAME"
  # Not when the name already is, or starts with, the email.
  shopt -s nocasematch
  [[ -n "$aemail" && "$aname" != *"$aemail"* ]] && name_label="${name_label}  ${aemail}"
  shopt -u nocasematch
  if [[ "$aexhausted" == "true" ]]; then name_label="${name_label}  · exhausted"; row="$(left_row 0)"; fi
  # One state suffix. Stale but not exhausted: the numbers below are frozen
  # (couldn't refresh), not a live reading. Say so instead of implying live.
  if [[ "$aexpired" == "true" ]]; then
    name_label="${name_label}  · needs login"; row="$(left_row 0)"
  elif [[ "$apaused" == "true" ]]; then
    name_label="${name_label}  · paused"
  else
    if [[ "$aexhausted" != "true" && "$astale" == "true" && "$awin_count" -gt 0 ]]; then
      name_label="${name_label}  · stale"; row="$(left_row 20)"
    fi
    if [[ "$ain" == "false" ]]; then
      name_label="${name_label}  · explicit-only"
    fi
  fi

  name_row="$row"; summary=""; session=""; tightest=""; acredits=""
  if [[ -n "$SECTION" ]]; then exec 3>&1 >"$detail"; fi
  printf '%s | %s\n' "$name_label" "$row"

  # Per-window sub-lines.
  aextra="$(printf '%s' "$acct" | "$JQ_BIN" -r '.extraUsd | numbers')" || aextra=""
  nobar=""
  if [[ "$awin_count" -eq 0 && -n "$aextra" ]]; then
    nobar=1; summary="$(printf '  $%.2f left' "$aextra")"
    printf '%s | %s\n' "$summary" "$ROW"
  elif [[ "$awin_count" -eq 0 ]]; then
    case "$PROVIDER" in cursor|gemini|antigravity|grok|opencode) nobar=1; summary="  no usage limits reported"; [[ "$aexpired" != true ]] || summary=" " ;; esac
    printf '%s | %s\n' "${summary:-  no usage data}" "$ROW"
  else
    for ((w=0; w<awin_count; w++)); do
      win="$(printf '%s' "$awindows" | "$JQ_BIN" -c ".[$w]")" || continue
      wlabel="$(printf '%s' "$win" | "$JQ_BIN" -r '.label')" || wlabel="?"
      wleft="$(printf '%s' "$win" | "$JQ_BIN" -r '.leftPct')" || wleft=0
      wresets="$(printf '%s' "$win" | "$JQ_BIN" -r '.resetsAt // ""')" || wresets=""
      wrolled="$(printf '%s' "$win" | "$JQ_BIN" -r '.rolledOver // false')" || wrolled="false"

      wbar="$(make_bar "$wleft")"

      # Compact label, kept UNIQUE so the three 7d windows don't all read "7d".
      # Pre-padded to a fixed display width (4 cols) here, since · is multibyte
      # and would confuse printf %-Ns padding.
      case "$wlabel" in
        "5h session") short_label="5h  " ;;
        "7d total")   short_label="7d  " ;;
        "7d Opus")    short_label="7dO " ;;
        "7d Sonnet")  short_label="7dS " ;;
        "7d Haiku")   short_label="7dH " ;;
        *)            short_label="$(printf '%-4s' "$(printf '%s' "$wlabel" | awk '{print $1}')")" ;;
      esac

      # The cached numbers predate the window reset; drawing them as a live red
      # 0% bar would contradict exhausted=false. Say so — with WHEN it rolled
      # over, so the line isn't vague — and move on.
      if [[ "$wrolled" == "true" ]]; then
        summary="${summary}  ${short_label%% *} was reset"
        rolled_ago="$(fmt_ago "$wresets")"
        if [[ -n "$rolled_ago" ]]; then
          printf '  %s rolled over %s ago — awaiting refresh | '"$ROW"'\n' "$short_label" "$rolled_ago"
        else
          printf '  %s rolled over — awaiting refresh | '"$ROW"'\n' "$short_label"
        fi
        continue
      fi

      # Reset countdown.
      reset_str=""
      if [[ -n "$wresets" && "$wresets" != "null" ]]; then
        rdelta="$(fmt_reset "$wresets")"
        [[ -n "$rdelta" ]] && reset_str=" · ${rdelta}"
      fi

      part="$(printf '%-3s %3s%% %-6s' "${short_label%% *}" "$wleft" "${reset_str# · }")"
      # The short session limit goes last, so that the weekly ones line up.
      if [[ "$wlabel" == 5h* ]]; then session="  $part"; else summary="${summary}  $part"; fi
      [[ -n "$tightest" && "$tightest" -le "$wleft" ]] || tightest="$wleft"
      printf '  %s %s %s%%%s | '"$(left_row "$wleft")"'\n' \
        "$short_label" "$wbar" "$wleft" "$reset_str"
    done
    acredits="$(printf '%s' "$acct" | "$JQ_BIN" -r '.resetCredits.available | numbers')" || acredits=""
    if [[ -n "$acredits" ]]; then
      row="$ROW"; [[ "$acredits" == 0* ]] || row="$(left_row 100)"
      printf '  resets available: %s | %s\n' "$acredits" "$row"
      [[ "$acredits" == 0* ]] || printf '  Use a reset… | %s shell="%s" param1=reset param2="%s" terminal=false\n' \
        "$row" "$AGENT_SH" "$aname"
    fi
    [[ -z "$aextra" ]] || printf '  extra usage left: $%.2f | %s\n' "$aextra" "$ROW"
  fi
  amain="$(printf '%s' "$acct" | "$JQ_BIN" -r '.mainLogin == true')" || amain=false
  if [[ "$amain" == true ]]; then
    printf '  Open sessions use this account | %s\n' "$ROW"
  elif [[ "$PROVIDER" == claude && "$aexpired" != true && "$(printf '%s' "$acct" | "$JQ_BIN" -r '.kind')" == subscription ]]; then
    printf '  Use for all open sessions | %s shell="%s" param1=switch param2="%s" terminal=false\n' "$ROW" "$AGENT_SH" "$aname"
  fi
  # Claude Code only shows its resets itself, so open it there.
  if [[ "$PROVIDER" == claude && "$(printf '%s' "$acct" | "$JQ_BIN" -r '.kind')" == subscription ]]; then
    printf '  Use a reset… (opens Claude) | %s shell="%s" param1=reset param2="%s" terminal=true\n' \
      "$ROW" "${CR_ACTION_BIN:-$(command -v "$CR_BIN")}" "$aname"
  fi
  if [[ -n "$SECTION" ]]; then
    exec 1>&3 3>&-
    [[ -z "$tightest" || "$name_row" != "${ROW% color=*} color=$NAME" ]] || name_row="$(left_row "$tightest")"
    note=""; credits=""
    case "$acredits" in ""|0*) ;; 1) credits="  1 reset" ;; *) credits="  $acredits resets" ;; esac
    if [[ "$aexpired" == "true" ]]; then note="  needs login"
    elif [[ "$apaused" == "true" ]]; then note="  paused"
    elif [[ "$astale" == "true" && ( "$awin_count" -gt 0 || -n "$aextra" ) ]]; then note="  stale"; fi
    [[ "$amain" != true ]] || note="$note  ◀ open sessions"
    summary="$summary$session"
    sname="$(printf '%s' "$shown" | "$JQ_BIN" -r --arg n "$aname" ".[$i] // \$n")" || sname="$aname"
    printf '%s\t%s\t%s%s%s%s | %s\n' "$aplan" "$sname" "$([[ -n "$nobar" ]] && printf '     ' || make_bar "${tightest:-0}" 5)" \
      "${summary:-  no usage data}" "$credits" "$note" "${name_row/size=14/size=13}"
    sed 's/^/--/' "$detail"
  fi
done

if [[ -z "$SECTION" ]]; then
  print_refresh
  print_actions
  printf 'Open Claw Router ↗ | href=https://dennisonbertram.github.io/claw-router/\n'
fi

# --- Notifications (throttled, opt-out) ------------------------------------
# Gate on CLAWROUTER_NOTIFY (default ON; set to 0 or false to disable).
notify_enabled="${CLAWROUTER_NOTIFY:-1}"
if [[ "$notify_enabled" != "0" && "$notify_enabled" != "false" ]]; then
  state_file="${TMPDIR:-/tmp}/clawrouter-menubar.exhausted.$PROVIDER"

  # Compute current set of exhausted in-rotation account names (sorted).
  new_exhausted="$(printf '%s' "$data" | "$JQ_BIN" -r '[.accounts[] | select(.inRotation == true and .exhausted == true) | .name] | sort | .[]')" || new_exhausted=""

  # Load previously known exhausted set.
  old_exhausted=""
  if [[ -f "$state_file" ]]; then
    old_exhausted="$(cat "$state_file" 2>/dev/null || true)"
  fi

  # For any name NEWLY exhausted, fire a notification.
  if command -v osascript >/dev/null 2>&1; then
    while IFS= read -r exname; do
      [[ -z "$exname" ]] && continue
      if ! grep -qx "$exname" <<< "$old_exhausted" 2>/dev/null; then
        # Get usagePct for the message.
        epct="$(printf '%s' "$data" | "$JQ_BIN" -r --arg n "$exname" '.accounts[] | select(.name == $n) | .usagePct // "?"')" || epct="?"
        osascript - "$exname" "$epct" >/dev/null 2>&1 <<'AS' || true
on run argv
  display notification ((item 1 of argv) & " is at " & (item 2 of argv) & "% — switch accounts") with title "Claw Router"
end run
AS
      fi
    done <<< "$new_exhausted"
  fi

  # Overwrite state file with the new exhausted set.
  printf '%s\n' "$new_exhausted" > "$state_file" 2>/dev/null || true
fi

exit 0
