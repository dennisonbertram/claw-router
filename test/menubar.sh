#!/usr/bin/env bash
# Self-contained menu-bar tests. No real launchd, Keychain or cr.
# Run: bash test/menubar.sh
set -uo pipefail
unset XDG_DATA_HOME CR_DEVIN_BASE GROK_HOME CR_GROK_BASE

CR_REPO="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SBX="$(mktemp -d)"
trap 'rm -rf "$SBX"' EXIT
pass=0; fail=0
ok()   { printf '  ok   %s\n' "$1"; pass=$((pass+1)); }
bad()  { printf '  FAIL %s\n' "$1"; printf '       %s\n' "${2:-}"; fail=$((fail+1)); }
eq()   { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1" "expected [$3] got [$2]"; fi; }
has()  { if grep -qF -- "$3" <<<"$2"; then ok "$1"; else bad "$1" "missing [$3] in: $2"; fi; }
hasnt() { if grep -qF -- "$3" <<<"$2"; then bad "$1" "unexpected [$3] in: $2"; else ok "$1"; fi; }

export HOME="$SBX/home" TMPDIR="$SBX"
unset CR_HOME
export CLAWROUTER_PROVIDER=claude
mkdir -p "$HOME" "$SBX/bin"
for stub in launchctl osascript; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$SBX/bin/$stub"
done
printf '#!/usr/bin/env bash\necho "$*" >> "%s"\ncat "%s"\n' "$SBX/cr.log" "$SBX/status.json" > "$SBX/bin/cr"
chmod +x "$SBX/bin/"*
export PATH="$SBX/bin:$PATH" CLAWROUTER_CR="$SBX/bin/cr" CLAWROUTER_LAUNCHCTL="$SBX/bin/launchctl"

# acct NAME WINDOWS_JSON [extra fields] — later duplicate keys win in jq.
acct() { printf '{"name":"%s","inRotation":true,"exhausted":false,"stale":false,"enabled":true,"windows":%s%s}' "$1" "$2" "${3:+,$3}"; }
win()  { printf '{"label":"%s","usedPct":%s,"leftPct":%s,"resetsAt":null}' "$1" "$((100-$2))" "$2"; }
# render PINNED_JSON ACCOUNT... — sets $out, $title, $rc
render() {
  local pinned="$1"; shift
  local IFS=,
  printf '{"policy":"round-robin","pinned":%s,"next":{},"accounts":[%s]}' "$pinned" "$*" > "$SBX/status.json"
  out="$(bash "$CR_REPO/menubar/clawrouter.30s.sh" 2>"$SBX/err")"; rc=$?
  title="${out%%$'\n'*}"; title="${title%% |*}"
}
row() { grep -E "^◆ (.*  )?$1 " <<<"$out"; }

echo "== title is the best available account =="
full="$(acct full "[$(win 5h 0)]" '"exhausted":true')"
low="$(acct low "[$(win 5h 90),$(win 7d 10)]")"
good="$(acct good "[$(win 5h 70),$(win 7d 60)]")"
render null "$full" "$low" "$good";  eq "best account's tightest window" "$title" "🦞 60%"
render '"low"' "$full" "$low" "$good"; eq "pinned account's headroom" "$title" "🦞 10%"
render null "$full";                  eq "all exhausted shows 0" "$title" "🦞 0%"
render null "$(acct none '[]')";      eq "no usable data" "$title" "🦞 —"
render null "$(acct none '[]')" "$low"; eq "account without windows is skipped" "$title" "🦞 10%"

echo "== provider is always explicit =="
for provider in claude codex; do
  : > "$SBX/cr.log"
  CLAWROUTER_PROVIDER="$provider" render null "$good"
  eq  "$provider: status fetch" "$(cat "$SBX/cr.log")" "--provider $provider status --json"
  has "$provider: policy action" "$out" "param1=--provider param2=\"$provider\" param3=policy param4=lru "
  has "$provider: pin action" "$out" "param1=--provider param2=\"$provider\" param3=use param4=\"good\" "
  has "$provider: clear-pin action" "$out" "param1=--provider param2=\"$provider\" param3=use param4=--clear "
done

echo "== all services in one menu =="
CLAWROUTER_PROVIDER=all render null "$good"
has "logos fall back to text" "$title" "claude 60%  codex 60%  devin 60%"
CLAWROUTER_PROVIDER=all render null "$(acct cur '[]' '"plan":"Pro"')"
has "Cursor without limits says so" "$(CLAWROUTER_PROVIDER=cursor CLAWROUTER_SECTION=1 bash "$CR_REPO/menubar/clawrouter.30s.sh")" "no usage limits reported"
hasnt "and stays out of the bar" "$title" "cursor"; has "but is in the menu" "$out" "OpenCode | "
CLAWROUTER_PROVIDER=all render null "$(acct boundless '[]' '"kind":"backend","inRotation":false,"extraUsd":18.5123')"
has "a balance is shown" "$out" '  $18.51 left'
CLAWROUTER_PROVIDER=all render null "$(acct boundless '[]' '"kind":"backend","inRotation":false,"stale":true,"extraUsd":18.5123')"
has "an old balance says so" "$out" '  $18.51 left  stale'
CLAWROUTER_PROVIDER=all render null "$good"
has "Claude section" "$out" "Claude | "; has "Devin section" "$out" "Devin | "
has "a reset can be used" "$(CLAWROUTER_PROVIDER=codex; export CLAWROUTER_PROVIDER; render null "$(jq -c '.resetCredits = {available:1}' <<<"$good")"; printf %s "$out")" 'param1=reset param2="good" terminal=false'
has "an account is one line, weekly limit first" "$out" "  good  ███░░  7d   60%"
has "the session limit follows" "$out" "  5h   70%"
has "its details are a submenu" "$out" "--  5h   ███████░░░ 70%"
sw="$(CLAWROUTER_PROVIDER=all; export CLAWROUTER_PROVIDER; render null "$(jq -c '.kind="subscription" | .mainLogin=true' <<<"$good")" "$(jq -c '.kind="subscription" | .name="other"' <<<"$good")"; printf %s "$out")"
has "marks the account open sessions use" "$sw" "◀ open sessions"
has "open sessions can move" "$sw" 'param1=switch param2="other" terminal=false'
has "automatic switching can be turned on" "$sw" 'checked=false shell="'"$CLAWROUTER_CR"'" param1=config param2=auto-switch param3=on '
has "policy sits under its service" "$out" '----lru | shell='
eq  "one refresh action" "$(grep -c '^Refresh now\|^Enable background' <<<"$out")" 1
named() { jq -c --arg n "$1" --arg e "$2" '.name = $n | .email = $e' <<<"$good"; }
CLAWROUTER_PROVIDER=all render null "$(named work a@x)" "$(named a@x-tally a@x)" "$(named one b@x)" "$(named two b@x)"
eq "accounts go by email, or by name when that is ambiguous" \
  "$(sed -n 's/^  \([^ ].*[^ ]\)  *███░░ .*/\1/p' <<<"$out" | head -4 | tr '\n' '|')" "a@x|a@x tally|one|two|"
printf '{"accounts":[]}' > "$SBX/status.json"
has "no accounts at all" "$(CLAWROUTER_PROVIDER=all bash "$CR_REPO/menubar/clawrouter.30s.sh")" "No accounts yet"

echo "== labels =="
render null "$good" \
  "$(acct dead "[$(win 5h 80)]" '"inRotation":false,"loginExpired":true,"stale":true')" \
  "$(acct off "[$(win 5h 80)]" '"inRotation":false,"enabled":false')"
has   "expired login says needs login" "$(row dead)" "· needs login"
has   "Claude names are orange" "$(row off)" "color=#ffb070"
has   "needs login is red"             "$(row dead)" "color=#ff7b72"
has   "plenty left is green"           "$(grep -F "80%" <<<"$out")" "color=#4ade80"
hasnt "expired login not stale"        "$(row dead)" "· stale"
hasnt "expired login not explicit-only" "$(row dead)" "explicit-only"
has   "disabled says paused"           "$(row off)"  "· paused"
render null "$good" "$(acct cx "[$(win 7d 80)]" '"inRotation":true,"plan":"Pro 500","resetCredits":{"available":0}')"
has   "the plan comes first" "$(row cx)" "◆ Pro 500  cx "
has   "Codex resets are shown, also when 0" "$out" "resets available: 0"
render null "$good" "$(acct off "[$(win 5h 80)]" '"inRotation":false,"enabled":false')"
hasnt "disabled not explicit-only"     "$(row off)"  "explicit-only"

echo "== null / missing percentages =="
nulls='[{"label":"bad","usedPct":null,"leftPct":null},{"label":"gone"},{"label":"5h","usedPct":67,"leftPct":33}]'
render null "$(acct partial "$nulls")"
eq    "exit 0" "$rc" "0"
eq    "title ignores null window" "$title" "🦞 33%"
hasnt "null window not rendered" "$out" "null"
eq    "nothing on stderr" "$(cat "$SBX/err")" ""
printf 'garbage' > "$SBX/status.json"
out="$(bash "$CR_REPO/menubar/clawrouter.30s.sh" 2>/dev/null)"; rc=$?
eq  "garbage: exit 0" "$rc" "0"
has "garbage: no-data title" "$out" "🦞 —"

echo "== python does not import from the current directory =="
mkdir -p "$SBX/evil"
printf 'open(%s, "w").close()\n' "'$SBX/pwned'" > "$SBX/evil/datetime.py"
printf '{"accounts":[%s]}' "$(acct a '[{"label":"5h","usedPct":1,"leftPct":99,"resetsAt":"2099-01-01T00:00:00Z"},{"label":"7d","usedPct":1,"leftPct":99,"resetsAt":"2000-01-01T00:00:00Z","rolledOver":true}]')" > "$SBX/status.json"
out="$(cd "$SBX/evil" && bash "$CR_REPO/menubar/clawrouter.30s.sh" 2>/dev/null)"
if [[ -e "$SBX/pwned" ]]; then bad "planted datetime.py was imported"; else ok "planted datetime.py ignored"; fi
has "reset countdown still works" "$out" "99% · "
has "rolled-over age still works" "$out" " ago "

echo "== agent plist =="
for provider in claude codex; do
  data="$SBX/data <&> $provider"
  CR_HOME="$data" CLAWROUTER_PROVIDER="$provider" CLAWROUTER_LAUNCH_AGENTS_DIR="$SBX/agents" \
    bash "$CR_REPO/menubar/agent.sh" install 120 2>/dev/null
  eq "$provider: install exits 0" "$?" "0"
  plist="$(cat "$SBX/agents/com.clawrouter.refresh.plist")"
  args="$(sed -n '/<array>/,/<\/array>/s/.*<string>\(.*\)<\/string>.*/\1/p' <<<"$plist" | tail -n +2 | tr '\n' ' ')"
  eq "$provider: refreshes all providers" "$args" "status --refresh --all --quiet "
  eq "$provider: CR_HOME passed, XML-escaped" \
    "$(grep -A1 '<key>CR_HOME</key>' <<<"$plist" | tail -1)" \
    "    <string>$SBX/data &lt;&amp;&gt; $provider</string>"
done
CLAWROUTER_LAUNCH_AGENTS_DIR="$SBX/agents" bash "$CR_REPO/menubar/agent.sh" install 120 2>/dev/null
has "default CR_HOME is passed too" "$(cat "$SBX/agents/com.clawrouter.refresh.plist")" "<string>$HOME/.claw-router</string>"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[[ "$fail" -eq 0 ]]
