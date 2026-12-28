#!/usr/bin/env bash
# One regression block per user story. No real Claude/Codex, Keychain or network.
# Run: bash test/stories.sh
set -uo pipefail

R="$(cd -P "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd -P "$(mktemp -d)" && pwd)"; trap 'rm -rf "$T"' EXIT
unset XDG_DATA_HOME CR_DEVIN_BASE GROK_HOME CR_GROK_BASE CURSOR_API_KEY GEMINI_API_KEY XAI_API_KEY
export HOME="$T/home" CR_HOME="$T/cr" B="$T/bin" S="$T/state"
mkdir -p "$HOME/.claude" "$B" "$S/kc"
unset CR_ACCOUNT CLAUDE_CONFIG_DIR CODEX_HOME ANTHROPIC_BASE_URL ANTHROPIC_MODEL CR_NO_AUTO_REFRESH
: > "$T/pass"; : > "$T/fail"
ok()  { printf '  ok   %s\n' "$1"; printf x >> "$T/pass"; }
bad() { printf '  FAIL %s\n       %s\n' "$1" "${2:-}"; printf x >> "$T/fail"; }
eq()  { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1" "expected [$3] got [$2]"; fi; }
has() { if [[ "$2" == *"$3"* ]]; then ok "$1"; else bad "$1" "no [$3] in [$2]"; fi; }
no()  { if [[ "$2" != *"$3"* ]]; then ok "$1"; else bad "$1" "unexpected [$3] in [$2]"; fi; }

cat > "$B/claude" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--help" ]]; then cat <<'H'
Options:
  --add-dir <directories...>            More directories
  --allow-account-switch                When resuming
  -c, --continue                        Continue
  --model <model>                       Model, see also
                                        --dangerously-skip-permissions <x>
  --dangerously-skip-permissions        Bypass
  -r, --resume [value]                  Resume
H
exit 0; fi
if [[ "$*" == "auth login --help" ]]; then echo "  --email <email>"; exit 0; fi
{ printf 'dir=%s base=%s model=%s key=%s' "${CLAUDE_CONFIG_DIR-default}" "${ANTHROPIC_BASE_URL-}" "${ANTHROPIC_MODEL-}" "${ANTHROPIC_API_KEY-}"
  for a in "$@"; do printf ' <%s>' "$a"; done; echo; } >> "$S/calls"
if [[ "${1:-} ${2:-}" == "auth login" ]]; then
  [[ -n "${LOGIN_FAILS:-}" ]] && exit 1
  printf '{"oauthAccount":{"emailAddress":"%s","organizationType":"claude_max"}}' "${LOGIN_AS:-new@x}" > "${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json"
  [[ -n "${CLAUDE_CONFIG_DIR:-}" ]] && printf '{"claudeAiOauth":{"accessToken":"good-%s"}}' "${LOGIN_AS:-new@x}" \
    > "$S/kc/Claude Code-credentials-$(printf '%s' "$CLAUDE_CONFIG_DIR" | shasum -a 256 | cut -c1-8)"
fi
[[ -n "${CLAUDE_SCRIPT:-}" ]] && . "$CLAUDE_SCRIPT"
exit 0
EOF
cat > "$B/codex" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "app-server" ]]; then
  while IFS= read -r line; do
    case "$line" in
      *'"initialize"'*) echo '{"id":0,"result":{}}' ;;
      *account/read*) echo '{"id":1,"result":{"account":{"type":"'"${CODEX_AUTH:-chatgpt}"'","email":"c@x","planType":"plus","workspaceName":'"${WS:-null}"'},"workspaceRouting":{"chatgptAccountId":"id-'"${WS:-p}"'"}}}' | sed 's/id-"\([^"]*\)""/id-\1"/' ;;
      *ResetCredit/consume*) echo "$line" >> "$S/consume"; [[ -z "${OUTCOME:-}" ]] || echo '{"id":1,"result":{"outcome":"'"$OUTCOME"'"}}' ;;
      *rateLimits*) echo '{"id":1,"result":{"rateLimits":{"primary":{"usedPercent":29,"windowDurationMins":10080,"resetsAt":4000000000},"secondary":null},"rateLimitResetCredits":'"${CREDITS:-null}"'}}' ;;
    esac
  done; exit 0
fi
{ printf 'home=%s' "${CODEX_HOME-default}"; for a in "$@"; do printf ' <%s>' "$a"; done; echo; } >> "$S/calls"
EOF
# Keychain: one file per service. `security -i` takes hex, like the real one.
cat > "$B/security" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$S/argv"
if [[ "$1" == "-i" ]]; then
  [[ -e "$S/kc-readonly" ]] && exit 1
  IFS= read -r line; svc="$(sed 's/.*-s "\([^"]*\)".*/\1/' <<<"$line")"
  echo "$svc" >> "$S/writes"
  sed 's/.*-X "\([0-9a-f]*\)".*/\1/' <<<"$line" | xxd -r -p > "$S/kc/$svc"; exit 0
fi
del=""; [[ "$1" != delete-generic-password ]] || del=1
svc=""; w=0; while (($#)); do [[ "$1" == -s ]] && svc="$2"; [[ "$1" == -w ]] && w=1; shift; done
[[ -f "$S/kc/$svc" ]] || exit 44
[[ -z "$del" ]] || { rm "$S/kc/$svc"; exit 0; }
(( w )) && cat "$S/kc/$svc"; exit 0
EOF
# Usage API: `good-*` tokens work and report $S/usage; others get a 401.
# Refresh API: a token works once; $S/refresh=down simulates an outage.
cat > "$B/curl" <<'EOF'
#!/usr/bin/env bash
echo "$*" >> "$S/argv"; in="$(cat)"
if [[ "$*" == *oauth/token* ]]; then
  echo refresh >> "$S/polls"; sleep 0.2
  [[ "$(cat "$S/refresh" 2>/dev/null)" == down ]] && exit 7
  rt="$(jq -r .refresh_token <<<"$in")"
  [[ -n "${RACE:-}" ]] && printf '{"claudeAiOauth":{"accessToken":"good-t","refreshToken":"theirs"}}' > "$RACE"
  [[ -n "${BREAK_KC:-}" ]] && touch "$S/kc-readonly"
  if mkdir "$S/used-$rt" 2>/dev/null && [[ "$rt" != dead* ]]; then
    n="$RANDOM$RANDOM"; printf '{"access_token":"good-%s","refresh_token":"rt-%s","expires_in":3600}\n200' "$n" "$n"
  else printf '{"error":"invalid_grant"}\n400'; fi
  exit 0
fi
echo usage >> "$S/polls"
[[ "$(cat "$S/refresh" 2>/dev/null)" == down ]] && exit 7
if [[ "$in" == *"Bearer limited"* ]]; then printf '{}\n429'; exit 0; fi
if [[ "$in" == *"Bearer good"* ]]; then cat "$S/usage"; printf '\n200'; else printf '{}\n401'; fi
EOF
chmod +x "$B"/*
# Leave out folders with a real `cr`: the uninstall test must not find it.
clean=""; IFS=:; for d in $PATH; do [[ -e "$d/cr" ]] || clean="$clean:$d"; done; unset IFS
export PATH="$B$clean"

cr() { bash "$R/cr" "$@"; }
now=$(( $(date +%s) * 1000 )); old=$(( now - 3600000 ))
# seed [jq edit]: accounts a and b, both signed in, plus fresh call logs.
seed() {
  rm -rf "$CR_HOME" "$HOME/.claude/projects" "$S"/used-* "$S/kc-readonly" "$S/refresh"; mkdir -p "$CR_HOME/accounts/a" "$CR_HOME/accounts/b"
  : > "$S/calls"; : > "$S/polls"; : > "$S/argv"; : > "$S/writes"; rm -f "$S/kc"/*
  echo '{"five_hour":{"utilization":10,"resets_at":null}}' > "$S/usage"
  jq -n --arg h "$CR_HOME" --argjson now "$now" --argjson old "$old" "
    def acct(\$n): {name:\$n, configDir:(\$h+\"/accounts/\"+\$n), email:(\$n+\"@x\"), plan:\"p\", lastUsed:0, enabled:true, usagePct:null};
    {selection:\"round-robin\", rotation:{cursor:0}, autoRefreshUsage:false, accounts:[acct(\"a\"),acct(\"b\")]} | ${1:-.}" > "$CR_HOME/config.json"
}
cfg() { jq -r "$1" "$CR_HOME/config.json"; }
used() { sed -n "${1:-1}p" "$S/calls" | sed 's/ base=.*//; s/.*\///; s/^home=//'; }  # account of call n
kcname() { printf 'Claude Code-credentials-%s' "$(printf '%s' "$CR_HOME/accounts/$1" | shasum -a 256 | cut -c1-8)"; }
creds() { printf '{"claudeAiOauth":{"accessToken":"%s","refreshToken":"%s"}}' "$2" "$3" > "$S/kc/$(kcname "$1")"; }
win() { printf '{checkedAt:%s,windows:[{label:"7d total",used:%s,resets:%s}]}' "$1" "$2" "$3"; }
FUTURE='"2999-01-01T00:00:00Z"'

echo "== 016: a subscription login only goes to Anthropic =="
seed
ANTHROPIC_BASE_URL=https://other.example ANTHROPIC_MODEL=other-model ANTHROPIC_API_KEY=k cr -p hi 2>"$T/err"
has "backend settings are dropped" "$(cat "$S/calls")" "base= model= key= <-p>"
has "and it says so" "$(cat "$T/err")" "ignoring ANTHROPIC_BASE_URL"
seed; ANTHROPIC_MODEL=opus cr -p hi 2>/dev/null
has "a model the user chose is kept" "$(cat "$S/calls")" "model=opus"

echo "== 017: login and logout act on the named account =="
seed '.accounts += [{name:"ds",kind:"backend",configDir:null,baseUrl:"https://x",apiKey:"k",enabled:true},{name:"main",configDir:null,email:"old@x",enabled:true}]'
cr logout ds 2>"$T/err"; eq "logout on a backend is refused" "$?" 1
eq "claude is not called for it" "$(cat "$S/calls")" ""
LOGIN_AS=old@x CLAUDE_CONFIG_DIR=/elsewhere cr login main 2>/dev/null
has "default account ignores an inherited config dir" "$(cat "$S/calls")" "dir=default"
eq "login refreshes the stored email" "$(cfg '.accounts[]|select(.name=="main")|"\(.email) \(.plan)"')" "old@x claude_max"
cr logout a 2>/dev/null; cr -p hi 2>/dev/null; cr -p hi 2>/dev/null
no "a signed-out account leaves rotation" "$(tail -2 "$S/calls")" "accounts/a"

echo "== 001: a failed login is not registered and can be retried =="
seed
LOGIN_FAILS=1 cr add c 2>/dev/null; eq "failed add exits nonzero" "$?" 1
eq "nothing registered" "$(cfg '.accounts|length')" 2
echo '{"oauthAccount":{"emailAddress":"a@x"}}' > "$CR_HOME/accounts/a/.claude.json"
LOGIN_AS=a@x cr add c 2>"$T/err"; eq "retry works" "$(cfg '.accounts[2].email')" a@x
has "duplicate login is pointed out" "$(cat "$T/err")" "'a' is already signed in as a@x"

echo "== logging in is enough to add an account =="
seed; LOGIN_AS=me@example.com cr login 2>/dev/null
eq "cr login adds it under its email" "$(cfg '.accounts[2]|"\(.name) \(.email)"')" "me@example.com me@example.com"
cr @me@example.com -p x 2>/dev/null; has "and it launches" "$(tail -1 "$S/calls")" "/accounts/login-"
before="$(ls "$CR_HOME/accounts" | wc -l)"
k="$S/kc/$(kcname "$(cfg '.accounts[2].configDir|split("/")[-1]')")"; echo '{"mcpOAuth":{"m":1},"claudeAiOauth":{"accessToken":"old"}}' > "$k"
LOGIN_AS=me@example.com cr login 2>"$T/err"
eq "the same login again adds nothing" "$(cfg '.accounts|length')/$(ls "$CR_HOME/accounts" | wc -l)" "3/$before"
has "it renews the account" "$(cat "$T/err")" "already here as 'me@example.com'"
eq "with the new login, keeping its MCP logins" "$(jq -c '[.mcpOAuth.m,.claudeAiOauth.accessToken]' "$k")" '[1,"good-me@example.com"]'
LOGIN_FAILS=1 cr login 2>/dev/null; eq "a cancelled login leaves nothing" "$?/$(ls "$CR_HOME/accounts" | wc -l)" "1/$before"
LOGIN_AS=w@example.com cr login w@example.com 2>/dev/null
has "a new name is added, with the email filled in" "$(tail -1 "$S/calls")" "<auth> <login> <--email> <w@example.com>"
eq "under that name" "$(cfg '.accounts[3].name')" w@example.com
cr --provider codex login 2>/dev/null; eq "Codex too" "$(cfg '.accounts[4]|"\(.name) \(.provider) \(.kind)"')" "c@x codex subscription"
cr --provider codex login 2>/dev/null; eq "Codex again adds nothing" "$(cfg '.accounts|length')" 5
WS='"Acme Inc."' cr --provider codex login 2>/dev/null
eq "another workspace, same email and plan, is another account" "$(cfg '.accounts[5]|"\(.name) \(.workspace)"')" "c@x-acme-inc Acme Inc."
WS='"Acme Inc."' cr --provider codex login 2>/dev/null; eq "and is recognised the next time" "$(cfg '.accounts|length')" 6
has "status shows which is which" "$(cr --provider codex status 2>&1)" "c@x · Acme Inc."
cr --provider codex use c@x-acme-inc 2>/dev/null; cr rename c@x-acme-inc acme 2>/dev/null
eq "rename keeps the pin" "$(cfg '"\(.accounts[5].name) \(.providers.codex.defaultAccount)"')" "acme acme"
LOGIN_AS=old@x cr add one 2>/dev/null; cr rename one two 2>/dev/null; LOGIN_AS=other@x cr add one 2>/dev/null
eq "reusing a renamed account's old name leaves its login alone" "$(cfg '[.accounts[]|select(.name=="one" or .name=="two")|.configDir]|unique|length')/$(jq -r .oauthAccount.emailAddress "$CR_HOME/accounts/one/.claude.json")" 2/old@x
cr rename acme c@x 2>/dev/null; eq "rename never takes a used name" "$?/$(cfg '.accounts[5].name')" 1/acme
seed; creds a good-1 r; creds b good-1 r
for n in a b; do echo '{"oauthAccount":{"emailAddress":"new@x","accountUuid":"u"}}' > "$CR_HOME/accounts/$n/.claude.json"; done
cr status --refresh 2>"$T/err"; eq "a login changed outside cr updates the label" "$(cfg '.accounts[0].email')" new@x
has "two accounts on one login are pointed out" "$(cat "$T/err")" "same login as b"

echo "== 023: account names are safe =="
seed
for n in ../../x -x 'a b' 'a"b'; do cr add "$n" 2>/dev/null && bad "rejects name [$n]" || ok "rejects name [$n]"; done
[[ ! -e "$T/x" ]] && ok "no folder outside the store" || bad "no folder outside the store"
cr add A 2>"$T/err"; has "A clashes with a (same folder on macOS)" "$(cat "$T/err")" "already exists"
cr add me@example.com 2>/dev/null; eq "email names work" "$(cfg '.accounts[2].name')" me@example.com

echo "== 019: the account list survives a failed write =="
seed; before="$(cat "$CR_HOME/config.json")"
( source "$R/lib/common.sh"; printf '' | cr_config_write ) 2>/dev/null; eq "an empty write fails" "$?" 1
( source "$R/lib/common.sh"; cat() { if (($#)); then command cat "$@"; else head -c 20; return 1; fi; }; cr_config_update '.x = 1' ) 2>"$T/err"; eq "a cut-off write fails" "$?" 1
eq "file unchanged" "$(cat "$CR_HOME/config.json")" "$before"
has "and it is reported" "$(cat "$T/err")" "could not save"
: > "$CR_HOME/config.json"; cr list 2>"$T/err"; eq "a damaged file is an error" "$?" 1
has "not 'no accounts'" "$(cat "$T/err")" "damaged"

echo "== 020: refreshing usage never loses a login =="
seed; creds a expired rt-1
cr usage a --plain >/dev/null 2>&1; cr usage a >/dev/null 2>&1
has "renewed token is stored" "$(cat "$S/kc/$(kcname a)")" '"accessToken":"good-'
no "tokens stay out of process arguments" "$(cat "$S/argv")" "rt-"
no "bearer stays out of process arguments" "$(cat "$S/argv")" "good-"
seed; creds a expired rt-2; touch "$S/kc-readonly"
cr usage a 2>"$T/err" >/dev/null
no "no renewal while the Keychain is read-only" "$(cat "$S/polls")" "refresh"
has "it warns" "$(cat "$T/err")" "cannot save credentials"
seed; creds a expired rt-4; export RACE="$S/kc/$(kcname a)"
cr usage a >/dev/null 2>&1; unset RACE
has "a login made during the renewal is kept" "$(cat "$S/kc/$(kcname a)")" '"refreshToken":"theirs"'
seed; printf '{"claudeAiOauth":{"accessToken":"limited","refreshToken":"rt-7","expiresAt":1000}}' > "$S/kc/$(kcname a)"
cr usage a >/dev/null 2>&1; eq "an expired token is renewed even if the API says 429" "$(cfg '.accounts[0].usagePct')" 10
seed; creds a expired rt-6; cr usage a >/dev/null 2>&1
eq "the write test never touches the login" "$(grep -c "$(kcname a)" "$S/writes")" 1
seed; creds a expired rt-5; BREAK_KC=1 cr usage a >/dev/null 2>&1
eq "a renewal that cannot be saved is reported as signed out" "$(cfg '.accounts[0].loginExpired')" true
seed; creds a good-1 r; echo '{"five_hour":null}' > "$S/usage"; cr usage a >/dev/null 2>&1
eq "an answer without numbers is not a reading" "$(cfg '.accounts[0]|[.usagePct, (.pollFailedAt != null)]|tostring')" "[null,true]"
seed; creds a expired rt-3
for i in 1 2 3 4 5; do cr usage a >/dev/null 2>&1 & done; wait
eq "five polls at once renew once" "$(grep -c refresh "$S/polls")" 1
eq "account still signed in" "$(cfg '.accounts[0].loginExpired // false')" false

echo "== 013: accounts that need a login are reported and skipped =="
seed 'del(.autoRefreshUsage)'; creds a expired dead-1; creds b good-1 rt-b
cr -p 1 2>"$T/err"; cr -p 2 2>/dev/null
has "says which account" "$(cat "$T/err")" "'a' needs a new login: cr login a"
eq "routes to the other" "$(used 1)$(used 2)" bb
eq "no second poll within the TTL" "$(grep -c . "$S/polls")" 3
has "doctor says so" "$(cr doctor a 2>&1)" "EXPIRED"
has "status says so" "$(cr status 2>&1)" "needs login"
eq "status --json says so" "$(cr status --json | jq -c '.accounts[0]|[.loginExpired,.inRotation]')" "[true,false]"
cr login a 2>/dev/null; eq "login brings it back" "$(cfg '.accounts[0].loginExpired // false')" false
seed 'del(.autoRefreshUsage)'; creds a expired rt-9; creds b good-1 rt-b; echo down > "$S/refresh"
cr -p 1 2>/dev/null
eq "a network error is not a lost login" "$(cfg '[.accounts[].loginExpired // false]|any')" false

echo "== 022: auto-refresh off works; failures back off =="
seed; creds a good-1 r; creds b good-2 r
cr -p 1 2>/dev/null; eq "off means no polling" "$(cat "$S/polls")" ""
has "config shows off" "$(cr config 2>&1)" "auto-refresh  off"
cr config auto-refresh on 2>/dev/null; cr -p 1 2>"$T/err"
eq "on polls each account once" "$(grep -c . "$S/polls")" 2
has "with a progress line" "$(cat "$T/err")" "checking usage"

echo "== 004: never sent to a full account while another has room =="
seed ".selection=\"usage-aware\" | .accounts[0].usage=$(win "$now" 100 "$FUTURE")"
cr -p 1 2>/dev/null; eq "unknown beats full" "$(used)" b
seed ".accounts[0].usage=$(win "$old" 100 "$FUTURE")"
cr -p 1 2>/dev/null; cr -p 1 2>/dev/null; eq "old data still proves full until the reset" "$(used 1)$(used 2)" bb
eq "status agrees" "$(cr status --json | jq -c '[.accounts[].exhausted]')" "[true,false]"
seed ".selection=\"usage-aware\" | .accounts[0].usage=$(win "$old" 1 "$FUTURE") | .accounts[1].usage=$(win "$now" 30 "$FUTURE")"
eq "old data does not prove room" "$(cr status --json | jq -r .next.name)" b
seed ".accounts[0].usage=$(win "$now" 100 '"2998-01-01T00:00:00Z"') | .accounts[1].usage=$(win "$now" 100 '"2997-01-01T00:00:00Z"')"
cr -p 1 2>"$T/err"; eq "all full: the one that frees up first" "$(used)" b
has "all full: says so" "$(cat "$T/err")" "at its limit"

echo "== 021: launches at the same moment spread out =="
for p in round-robin lru usage-aware; do
  seed ".selection=\"$p\""
  for i in 1 2 3 4 5 6 7 8; do cr -p x 2>/dev/null & done; wait
  eq "$p: 8 launches split 4/4" "$(grep -c accounts/a "$S/calls")/$(grep -c accounts/b "$S/calls")" 4/4
done

echo "== 015: arguments reach claude unchanged =="
seed
cr -p "@README.md hi" 2>/dev/null; has "prompt starting with @" "$(tail -1 "$S/calls")" "<-p> <@README.md hi>"
cr -w tree --sandbox --watch -s x 2>/dev/null; has "flags after the first argument" "$(tail -1 "$S/calls")" "<-w> <tree> <--sandbox> <--watch> <-s> <x>"
cr mcp add -s user x -- npx --account 2>/dev/null; has "mcp add" "$(tail -1 "$S/calls")" "<mcp> <add> <-s> <user> <x> <--> <npx> <--account>"
cr -- list --watch 2>/dev/null; has "after --" "$(tail -1 "$S/calls")" "key= <list> <--watch>"
( cd "$T" && touch NOTES.md && cr @NOTES.md explain 2>/dev/null ); has "a file mention is a prompt" "$(tail -1 "$S/calls")" "<@NOTES.md> <explain>"
cr @typo hi 2>/dev/null; eq "an unknown account is an error" "$?" 1
cr @b -p x 2>/dev/null; has "@name still works" "$(tail -1 "$S/calls")" "accounts/b base"

echo "== 006: -c and -r continue the conversation =="
P="projects/$(cd "$T" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')"; SID=11111111-2222-3333-4444-555555555555
conv() { mkdir -p "$CR_HOME/accounts/$1/$P"; echo '{"t":1}' > "$CR_HOME/accounts/$1/$P/$2.jsonl"; }
seed; conv b $SID
( cd "$T"; cr -c; cr -c; cr -r $SID; cr --resume=$SID ) 2>/dev/null
eq "always the account that has it" "$(used 1)$(used 2)$(used 3)$(used 4)" bbbb
seed ".accounts[1].usage=$(win "$now" 100 "$FUTURE")"; conv b $SID
( cd "$T"; cr -c -p more ) 2>/dev/null
has "owner full: moved and resumed by id" "$(cat "$S/calls")" "accounts/a base= model= key= <--allow-account-switch> <--resume> <$SID> <-p> <more>"
[[ -L "$CR_HOME/accounts/a/$P/$SID.jsonl" ]] && ok "conversation is shared" || bad "conversation is shared"
: > "$S/calls"; rm "$CR_HOME/accounts/a/$P/$SID.jsonl"; echo '{"t":0}' > "$CR_HOME/accounts/a/$P/older.jsonl"; touch -t 202001010000 "$CR_HOME/accounts/a/$P/older.jsonl"; chmod 500 "$CR_HOME/accounts/a/$P"
( cd "$T"; cr -c -p more ) 2>/dev/null; eq "cannot be shared: stops" "$?" 1
eq "cannot be shared: no other conversation is continued" "$(cat "$S/calls")" ""
chmod 700 "$CR_HOME/accounts/a/$P"
cr adopt nosuch a 2>"$T/err"; has "adopt explains a failure" "$(cat "$T/err")" "nothing to adopt"

echo "== 014: removing an account keeps conversations =="
seed; conv b $SID; mkdir -p "$CR_HOME/accounts/b/$P/$SID" "$CR_HOME/accounts/b/$P/memory"; echo m > "$CR_HOME/accounts/b/$P/memory/x"
cr adopt $SID a 2>/dev/null
out="$(cr remove b 2>&1)"; has "prints the delete command" "$out" "rm -rf '$CR_HOME/accounts/b'"
rm -rf "$CR_HOME/accounts/b"      # what the printed command does
rm "$CR_HOME/accounts/a/$P/$SID.jsonl"; ( cd "$T"; cr -c ) 2>/dev/null
has "cr -c still finds it, with ~/.claude not registered" "$(tail -1 "$S/calls")" "<--resume> <$SID>"
eq "transcript is in ~/.claude" "$(cat "$HOME/.claude/$P/$SID.jsonl")" '{"t":1}'
eq "memory too" "$(cat "$HOME/.claude/$P/memory/x")" m
eq "the other account's link still works" "$(cat "$CR_HOME/accounts/a/$P/$SID.jsonl")" '{"t":1}'
seed; conv b $SID; mkdir -p "$HOME/.claude/$P"; echo other > "$HOME/.claude/$P/$SID.jsonl"
out="$(cr remove b 2>&1)"; no "a clash: no delete command" "$out" "rm -rf"
has "a clash: names the file" "$out" "$SID.jsonl"
eq "a clash: nothing overwritten" "$(cat "$HOME/.claude/$P/$SID.jsonl")" other

echo "== 018: API-key billing only when opted in =="
seed '.accounts=[]'; mkdir -p "$HOME/.codex"
CODEX_AUTH=apiKey cr --provider codex register-default cx 2>/dev/null
eq "API-key Codex login is explicit-only" "$(cfg '.accounts[0]|"\(.kind) \(.rotate)"')" "api false"
cr --provider codex exec hi 2>/dev/null; eq "and never picked" "$?" 1
cr rotate cx on 2>/dev/null; cr --provider codex use cx 2>/dev/null; cr rotate cx off 2>/dev/null
eq "rotate off also unpins" "$(cfg '.providers.codex.defaultAccount // "none"')" none
seed '.accounts=[]'; cr --provider codex register-default cx 2>/dev/null
eq "ChatGPT login is a subscription" "$(cfg '.accounts[0].kind')" subscription

echo "== 024: pause an account =="
seed '.defaultAccount="a"'; cr disable a 2>/dev/null; cr -p 1 2>/dev/null; cr -p 1 2>/dev/null
eq "paused account is unpinned and skipped" "$(used 1)$(used 2)" bb
cr @a -p 1 2>/dev/null; eq "still reachable by name" "$(used 3)" a
cr enable a 2>/dev/null; eq "enable" "$(cfg '.accounts[0].enabled')" true

echo "== 025 / 026: account per folder, default provider =="
seed '.accounts += [{name:"cx",provider:"codex",configDir:null,enabled:true}]'
CR_ACCOUNT=b cr -p 1 2>/dev/null; CR_ACCOUNT=b cr @a -p 1 2>/dev/null; eq "CR_ACCOUNT, and @name wins" "$(used 1)$(used 2)" ba
CR_ACCOUNT=cx cr exec hi 2>/dev/null; has "CR_ACCOUNT picks the provider" "$(tail -1 "$S/calls")" "home=default <exec> <hi>"
CR_ACCOUNT=cx cr --sandbox read-only exec hi 2>/dev/null; has "and --sandbox is then Codex's" "$(tail -1 "$S/calls")" "<--sandbox> <read-only> <exec>"
CR_ACCOUNT=nope cr -p 1 2>/dev/null; eq "unknown CR_ACCOUNT is an error" "$?" 1
cr config provider codex 2>/dev/null; cr exec hey 2>/dev/null; has "codex by default" "$(tail -1 "$S/calls")" "home=default <exec> <hey>"
cr --provider claude -p 1 2>/dev/null; has "claude on request" "$(tail -1 "$S/calls")" "<-p> <1>"

echo "== Codex: own settings, resume on the right account, usage =="
seed '.accounts += [{name:"c1",provider:"codex",configDir:($h+"/accounts/c1"),enabled:true},{name:"c2",provider:"codex",configDir:($h+"/accounts/c2"),enabled:true}]'
roll() { mkdir -p "$CR_HOME/accounts/$1/sessions/2026/12/24"; printf '{"payload":{"cwd":"%s"}}\n' "$3" > "$CR_HOME/accounts/$1/sessions/2026/12/24/rollout-2026-12-24T$2-$4.jsonl"; }
roll c1 10-00-00 /else 22222222-2222-3333-4444-555555555555; roll c2 09-00-00 "$T" $SID; roll c1 08-00-00 "$T" 33333333-2222-3333-4444-555555555555
touch -t 202001010000 "$CR_HOME/accounts/c1/sessions/2026/12/24/"*T08-00-00*
( cd "$T"; cr --provider codex resume --last; cr --provider codex exec resume 22222222-2222-3333-4444-555555555555 go; cr --provider codex resume --last ) 2>/dev/null
eq "resume --last / resume <id>" "$(sed 's/.*accounts\///; s/ .*//' "$S/calls" | tr '\n' ' ')" "c2 c1 c2 "
: > "$S/calls"; touch -t 203001010000 "$CR_HOME/accounts/c1/sessions/2026/12/24/"*T08-00-00*
( cd "$T"; cr --provider codex resume --last; cr --provider codex --profile work resume $SID ) 2>/dev/null
eq "last used wins; options may come before resume" "$(sed 's/.*accounts\///; s/ .*//' "$S/calls" | tr '\n' ' ')" "c1 c2 "
mkdir -p "$HOME/.codex/skills"; echo rules > "$HOME/.codex/AGENTS.md"; printf 'model = "m"\n[x]\ny = 1\n' > "$HOME/.codex/config.toml"
cr --provider codex add c3 2>/dev/null
eq "a new account has your instructions" "$(cat "$CR_HOME/accounts/c3/AGENTS.md")" rules
eq "and settings, with its own credential store" "$(head -2 "$CR_HOME/accounts/c3/config.toml" | tr '\n' ' ')" 'cli_auth_credentials_store = "file" model = "m" '
has "weekly-only plan is labelled as 7d" "$(cr --provider codex usage --plain c3 2>&1)" "c3: 29% used (most-constrained)   7d total 29%"

CREDITS='{"availableCount":2,"credits":[{"id":"x","status":"available","expiresAt":4000000000},{"id":"y","status":"redeemed","expiresAt":1}]}' cr --provider codex status --refresh 2>"$T/err"
has "early resets are shown, with their expiry" "$(cat "$T/err")" "usage limit resets available: 2   next one expires in "
eq "and in status --json" "$(cr --provider codex status --json | jq -c '.accounts[0].resetCredits')" '{"available":2,"expiresAt":"2096-10-02T07:06:40Z"}'
CREDITS='{"availableCount":0,"credits":[]}' cr --provider codex usage c3 2>"$T/err"; has "none left is shown as 0" "$(cat "$T/err")" "usage limit resets available: 0"
cr reset c3 --yes 2>/dev/null; eq "no reset, nothing is sent" "$? $(ls "$S/consume" 2>/dev/null)" "1 "
export CREDITS='{"availableCount":1,"credits":[]}'; keys() { jq -r .params.idempotencyKey "$S/consume" | uniq | grep -c .; }
cr reset c3 </dev/null 2>/dev/null; eq "a reset is not used unasked" "$? $(ls "$S/consume" 2>/dev/null)" "1 "
OUTCOME=reset cr reset c3 --yes 2>"$T/err"; eq "a reset is used" "$? $(keys)" "0 1"; has "and said" "$(cat "$T/err")" "Limits reset for 'c3'"
rm "$S/consume"; sed 's/ 30 |/ 1 |/' "$R/cr" > "$R/cr.quick"; chmod +x "$R/cr.quick"
"$R/cr.quick" reset c3 --yes 2>/dev/null; eq "no answer is an error" "$?" 1; rm "$R/cr.quick"
CREDITS=null OUTCOME=alreadyRedeemed cr reset c3 --yes 2>/dev/null; eq "trying again repeats the same attempt" "$? $(wc -l < "$S/consume" | tr -d ' ') $(keys)" "0 2 1"
OUTCOME=reset cr reset c3 --yes 2>/dev/null; eq "the next reset is a new one" "$(keys)" 2
rm "$S/consume"; for i in 1 2; do OUTCOME=reset cr reset c3 --yes 2>/dev/null & done; wait
eq "every request carries a key" "$(jq -r '.params.idempotencyKey|length' "$S/consume" | sort -u)" 36
rm "$S/consume"; jq '(.accounts[]|select(.name=="c3")).resetKey = {key:"other-login", login:"someone"}' "$CR_HOME/config.json" > "$T/c" && cp "$T/c" "$CR_HOME/config.json"
OUTCOME=reset cr reset c3 --yes 2>/dev/null; eq "another login's attempt is not repeated" "$(grep -c other-login "$S/consume")" 0
cr reset c2 c3 --yes 2>/dev/null; eq "two accounts are refused" "$? $(wc -l < "$S/consume" | tr -d ' ')" "1 1"; unset CREDITS

cr reset a </dev/null 2>/dev/null; eq "Claude: not without asking either" "$?" 1
: > "$S/calls"; cr config provider codex 2>/dev/null; cr reset a --yes 2>/dev/null; cr config provider claude 2>/dev/null; has "Claude: opens its own reset screen" "$(cat "$S/calls")" "</limit-reset>"

echo "== Devin accounts =="
D="$T/dv"; H="$HOME/.local/share/devin"; mkdir -p "$D" "$H/cli"; : > "$H/cli/conversation"
dcreds() { printf 'windsurf_api_key = "%s"\napi_server_url = "https://devin.test"\n' "$1"; }
# The reply depends on the login's key; "who" is what the browser would choose.
cat > "$D/curl" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$D/args"; key="$(jq -r .metadata.apiKey)"
[[ -f "$D/$key" ]] || { printf '{}\n401'; exit; }
printf '{"userStatus":{"email":"%s@x","userId":"%s","planStatus":{"planInfo":{"planName":"Max","hideDailyQuota":true},%s"overageBalanceMicros":"2500000","weeklyQuotaResetAtUnix":"4000000000"}}}\n200' "${key%2}" "${key%2}" "$(cat "$D/$key")"
EOF
cat > "$D/devin" <<'EOF'
#!/bin/bash
f="$XDG_DATA_HOME/devin/credentials.toml"
[[ "$1" != --process-model ]] || { iso=1; shift 2; }
case "$1 $2" in
  "auth login") [[ -n "$(cat "$D/who")" ]] || exit 1
    printf 'windsurf_api_key = "%s"\napi_server_url = "https://devin.test"\n' "$(cat "$D/who")" > "$f" ;;
  "auth logout") rm -f "$f" ;;
  *) echo "$(sed -n 's/^windsurf_api_key = "\(.*\)"/\1/p' "$f") ${iso:-shared} ${WINDSURF_API_KEY:-} $*" >> "$D/runs" ;;
esac
EOF
chmod +x "$D/curl" "$D/devin"; export D
dev() { PATH="$D:$PATH" cr --provider devin "$@"; }
dj() { dev status --json 2>/dev/null | jq -r "$1"; }
left() { printf '"weeklyQuotaRemainingPercent":%s,' "$2" > "$D/$1"; }
seed '.accounts=[]'; dcreds main > "$H/credentials.toml"; left main 61; left other 90; cp "$D/other" "$D/other2"
dev status --refresh 2>/dev/null
eq "the CLI's own login is there by itself" "$(dj '.accounts[]|"\(.name) \(.email) \(.plan) \(.windows[0].leftPct) \(.extraUsd)"')" "devin main@x Max 61 2.5"
eq "the key is never a program argument" "$(grep -c main "$D/args")" 0
echo other > "$D/who"; dev login 2>/dev/null
eq "login adds an account" "$(dj '[.accounts[].name]|join(" ")')" "devin other@x"
eq "and leaves Devin's own login alone" "$(grep -c '"main"' "$H/credentials.toml")" 1
O="$CR_HOME/accounts"; O="$(echo "$O"/login-*)"
[[ -e "$O/devin/cli/conversation" ]]; eq "conversations are shared" "$?" 0
( export WINDSURF_API_KEY=bad; dev -p hi; dev -p hi; dev @devin -p x ) 2>/dev/null
eq "launches rotate, each with its own login" "$(sort "$D/runs" | tr '\n' '|')" "main shared  -p hi|main shared  -p x|other 1  -p hi|"
: > "$D/runs"; dev -- fix it 2>/dev/null; eq "devin -- <prompt> keeps its --" "$(grep -c -- '-- fix it$' "$D/runs")" 1
echo other2 > "$D/who"; dev login 2>/dev/null
eq "the same login again renews it" "$(dj '.accounts|length') $(grep -c other2 "$O/devin/credentials.toml")" "2 1"
: > "$D/who"; dev login 2>/dev/null; eq "a cancelled login adds nothing" "$? $(dj '.accounts|length') $(ls "$CR_HOME/accounts" | grep -c login-)" "1 2 1"
: > "$D/main"; dev status --refresh 2>/dev/null; : > "$D/runs"; dev -p a 2>/dev/null; dev -p b 2>/dev/null
eq "a missing percentage means full, and full is skipped" "$(cut -d' ' -f1 "$D/runs" | tr '\n' ' ')" "other2 other2 "
rm "$D/other2"; dev status --refresh 2>/dev/null; eq "a rejected login is marked" "$(dj '.accounts[1].loginExpired')" true
dev remove devin 2>/dev/null; eq "a removed account stays removed" "$(dj '[.accounts[].name]|join(" ")')" "other@x"
eq "and its login is kept" "$(grep -c '"main"' "$H/credentials.toml")" 1
mkdir "$CR_HOME/accounts/trap"; ln -s "$H" "$CR_HOME/accounts/trap/devin"; echo other > "$D/who"; dev login trap 2>/dev/null
eq "a login never goes through a link" "$? $(grep -c '"main"' "$H/credentials.toml")" "1 1"
left main 61; left other 90; dev register-default 2>/dev/null; dcreds other > "$H/credentials.toml"; echo main > "$D/who"; dev login 2>/dev/null
eq "a login switched outside cr is not overwritten" "$(grep -c '"other"' "$H/credentials.toml") $(dj '.accounts|length')" "1 3"
rm -rf "$H"

echo "== Cursor, Gemini, Grok and OpenCode =="
O="$T/tools"; mkdir -p "$O"; export O
# Each records its login place, its key and its arguments. "who" signs in.
cat > "$O/tool" <<'EOF'
#!/bin/bash
[[ "${AGENT_CLI_CREDENTIAL_STORE:-}" != file ]] || own=1
me="${0##*/}"; case "$me" in
  cursor-agent) f="$HOME/.cursor/auth.json"; k="${CURSOR_API_KEY:-}${CURSOR_AUTH_TOKEN:+token:$CURSOR_AUTH_TOKEN}" ;;
  agy) f="$HOME/agy"; k=; [[ "$1" != usage ]] || { cat "$O/agy.json"; exit; }
       [[ "$1 ${2:-}" != "login --status" ]] || { [[ -f "$f" ]] && echo "Signed in as g@x (Google OAuth)." || { echo "Error: not signed in; run 'agy login'"; exit 1; }; exit; } ;; gemini) f=-; k="${GEMINI_API_KEY:-}" ;;
  grok) f="${GROK_HOME:-$HOME/.grok}/auth.json"; k="${XAI_API_KEY:-}" ;; opencode) f="${XDG_DATA_HOME:-$HOME/.local/share}/opencode/auth.json"; k="" ;; esac
[[ "$1" != auth ]] || shift
case "$1" in
  about) [[ -f "$f" ]] && jq -c '{userEmail:(.email // "cur@x"),subscriptionTier:"pro"}' "$f" || echo '{"userEmail":null,"subscriptionTier":null}' ;;
  login) [[ -s "$O/who" ]] || exit 1; mkdir -p "${f%/*}"; cat "$O/who" > "$f" ;;
  logout) rm -f "$f" ;;
  *) echo "$me $(cat "$f" 2>/dev/null) key=$k $*" >> "$O/runs" ;;
esac
EOF
chmod +x "$O/tool"; for t in cursor-agent gemini agy grok opencode; do ln -s tool "$O/$t"; done
tl() { local p="$1"; shift; PATH="$O:$PATH" cr --provider "$p" "$@"; }
tj() { tl "$1" status --json 2>/dev/null | jq -r "$2"; }
seed '.accounts=[]'; : > "$O/runs"; mkdir -p "$HOME/.gemini" "$HOME/.grok/sessions"; : > "$HOME/.grok/leader.sock"; : > "$HOME/.grok/sessions/one"
PATH="$O:$PATH" cr status --refresh --all --quiet 2>/dev/null
eq "nothing is listed while signed out" "$(jq '.accounts|length' "$CR_HOME/config.json")" 0
echo '{"s":{"key":"g1","email":"one@x"}}' > "$O/who"; tl grok login 2>/dev/null
eq "the first Grok login is Grok's own" "$(tj grok '.accounts[]|"\(.name) \(.email) \(.inRotation) \(.windows|length)"') $(grep -c g1 "$HOME/.grok/auth.json")" "grok one@x true 0 1"
echo '{"s":{"key":"g2","email":"two@x"}}' > "$O/who"; tl grok login 2>/dev/null
eq "the next one is added beside it" "$(tj grok '[.accounts[].name]|join(" ")') $(grep -c g1 "$HOME/.grok/auth.json")" "grok two@x 1"
G2="$(jq -r '.accounts[]|select(.name=="two@x")|.configDir' "$CR_HOME/config.json")"
eq "it shares conversations, not the background process" "$(ls "$G2" | tr '\n' ' ')$(ls "$G2/sessions")" "auth.json sessions one"
( export XAI_API_KEY=mine; tl grok -p hi; tl grok -p hi ) 2>/dev/null
eq "launches rotate, each with its own login" "$(grep -v models "$O/runs" | sed 's/.*"key":"\(g.\)".*key=/\1 /' | sort | tr '\n' '|')" "g1 mine -p hi|g2  -p hi|"
: > "$O/who"; tl grok login 2>/dev/null; eq "a cancelled login adds nothing" "$? $(tj grok '.accounts|length') $(ls "$CR_HOME/accounts" | grep -c login-)" "1 2 1"
: > "$O/runs"; printf 'k3\n' | tl grok add-api metered 2>/dev/null; tl grok @metered x 2>/dev/null; tl grok y 2>/dev/null; tl grok y 2>/dev/null
eq "a Grok key is used without a login, and only by name" "$(grep -c 'key=k3' "$O/runs") $(head -1 "$O/runs")" "1 grok  key=k3 x"
no "the key is not in the account list" "$(cat "$CR_HOME/config.json")" k3
tl grok remove metered 2>/dev/null; echo '{"s":{"key":"old"}}' > "$CR_HOME/accounts/metered/auth.json"; printf 'k4\n' | tl grok add-api metered 2>/dev/null; : > "$O/runs"; tl grok @metered x 2>/dev/null
eq "a login left in an old folder is not used, or touched" "$(cat "$O/runs") $(grep -c old "$CR_HOME/accounts/metered/auth.json")" "grok  key=k4 x 1"
cp "$HOME/.grok/auth.json" "$T/g"; echo '{"s":' > "$HOME/.grok/auth.json"; echo '{"s":{"key":"g9"}}' > "$O/who"; tl grok login 2>/dev/null
eq "an unreadable login is not replaced" "$? $(cat "$HOME/.grok/auth.json")" '1 {"s":'; mv "$T/g" "$HOME/.grok/auth.json"
echo '{"openrouter":{"key":"secret1"},"google":{"key":"secret2"}}' > "$O/who"; tl opencode login 2>/dev/null; tl opencode login 2>/dev/null
eq "OpenCode names its services" "$(tj opencode '.accounts[]|"\(.name): \(.plan)"' | tr '\n' '|')" "opencode: Google, Openrouter|opencode-2: Google, Openrouter|"
no "but never their keys" "$(cat "$CR_HOME/config.json")" secret
echo '{"accessToken":"t1","email":"cur@x"}' > "$O/who"; tl cursor login 2>/dev/null; eq "Cursor's login and plan" "$(tj cursor '.accounts[]|"\(.name) \(.email) \(.plan)"')" "cursor cur@x Pro"
has "the same Cursor login twice is explained" "$(tl cursor login 2>&1)" "cur@x is in the list already"
echo '{"accessToken":"t2","email":"cur2@x"}' > "$O/who"; tl cursor login 2>/dev/null
eq "a second Cursor login is added, and the first stays" "$(tj cursor '[.accounts[].email]|join(" ")') $(jq -r .accessToken "$HOME/.cursor/auth.json")" "cur@x cur2@x t1"
: > "$O/runs"; tl cursor @cur2@x hi 2>/dev/null; has "and starts with its own login" "$(cat "$O/runs")" "key=token:t2 hi"
tl cursor remove cur2@x 2>/dev/null
: > "$O/runs"; printf 'ck\n' | tl cursor add-api second 2>/dev/null; PATH="$O:$PATH" cr @second fix 2>/dev/null; eq "a Cursor key" "$(sed 's/.*key=/key=/' "$O/runs")" "key=ck fix"
rm "$HOME/.cursor/auth.json"; tl cursor status --refresh 2>/dev/null; eq "signed out is marked" "$(tj cursor '.accounts[0].loginExpired')" true
echo '{"security":{"auth":{"selectedType":"gemini-api-key"}}}' > "$HOME/.gemini/settings.json"; PATH="$O:$PATH" cr status --refresh --all --quiet 2>/dev/null
eq "Gemini is picked up by itself" "$(tj gemini '.accounts[]|"\(.name) \(.plan)"')" "gemini API key"
tl gemini remove gemini 2>/dev/null; PATH="$O:$PATH" cr status --refresh --all --quiet 2>/dev/null; eq "and stays removed" "$(tj gemini '.accounts|length')" 0
echo '{"security":{"auth":{"selectedType":"oauth-personal"}}}' > "$HOME/.gemini/settings.json"; : > "$O/runs"
printf 'gk\n' | tl gemini add-api gk 2>/dev/null; has "a Gemini key that would be ignored is refused" "$(tl gemini @gk x 2>&1)" "type /auth"; eq "and nothing runs" "$(wc -c < "$O/runs" | tr -d ' ')" 0


# What is left, as each service tells it.
cp "$B/curl" "$T/curl.tools"; cat > "$B/curl" <<'EOF'
#!/bin/bash
in="$(cat)"; echo "$*" >> "$O/calls"
case "$*" in
  *cursor.sh*) [[ -e "$O/down" ]] && exit 7
    printf '{"billingCycleEnd":"4102444800000","planUsage":{"totalPercentUsed":33.4}}\n200' ;;
  *grok.com*) [[ "$in" == *old* ]] && { printf '{}\n401'; exit; }
    printf '{"config":{"currentPeriod":{"type":"USAGE_PERIOD_TYPE_WEEKLY","end":"2099-12-31T20:46:30.29+00:00"}%s}}\n200' "$(cat "$O/grokused" 2>/dev/null)" ;;
  *) exit 7 ;;
esac
EOF
chmod +x "$B/curl"; tw() { tj "$1" '.accounts[0].windows|map("\(.label) \(.leftPct)")|join(", ")'; }
echo '{"accessToken":"t1","email":"cur@x"}' > "$HOME/.cursor/auth.json"; tl cursor status --refresh 2>/dev/null
eq "Cursor's plan" "$(tw cursor)" "30d total 67"
touch "$O/down"; tl cursor status --refresh 2>/dev/null; eq "a failed reading keeps the last one" "$(tw cursor) $(tj cursor '.accounts[0].loginExpired')" "30d total 67 false"
echo '{"s":{"key":"g1","email":"one@x"}}' > "$HOME/.grok/auth.json"; tl grok usage 2>/dev/null
eq "nothing used is left out by Grok" "$(tw grok)" "7d total 100"
echo ',"creditUsagePercent":100.0' > "$O/grokused"; tl grok usage one@x 2>/dev/null || tl grok usage grok 2>/dev/null
eq "a full Grok account is full" "$(tj grok '.accounts[0].exhausted')" true
echo '{"s":{"key":"old","email":"one@x"}}' > "$HOME/.grok/auth.json"; tl grok usage grok 2>/dev/null
eq "a refused token alone does not sign Grok out" "$(tj grok '.accounts[0]|"\(.loginExpired) \(.exhausted)"')" "false true"
no "tokens are not in the arguments" "$(cat "$O/calls")" g1
cat > "$O/agy.json" <<'EOF'
{"command":{"data":{"groups":[{"buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":0}]},
 {"buckets":[{"id":"gemini-weekly","window":"weekly","remaining_fraction":0.957,"reset_time":"2099-01-01T00:00:00Z"},{"id":"gemini-5h","window":"5h","remaining_fraction":1}]}]}}}
EOF
echo x > "$O/who"; tl agy login 2>/dev/null; eq "Antigravity, by its short name" "$(tj antigravity '.accounts[0]|"\(.name) \(.email)"') $(tw antigravity)" "antigravity g@x 5h session 100, 7d total 96"
has "a second Antigravity login is explained" "$(tl agy login 2>&1)" "keeps one login"
mv "$T/curl.tools" "$B/curl"; rm -rf "$HOME/.gemini" "$HOME/.grok" "$HOME/.cursor" "$HOME/.local/share/opencode" "$HOME/agy"

echo "== Codex: a conversation goes on with another account =="
X="$T/cx"; export X XF; mkdir -p "$X/bin" "$X/two" "$HOME/.codex/sessions/2026/01/02"; XID=01a2b59e-8c3b-7313-882c-214a8e85735b; XF="sessions/2026/01/02/rollout-2026-01-02T03-04-05-$XID.jsonl"
cat > "$X/bin/codex" <<'EOF'
#!/bin/bash
case "$1" in --help) printf 'Commands:\n  exec  Run\n  resume  Resume\nOptions:\n  -m, --model <MODEL>\n      --search\n      --no-daemon\n'; exit ;; app-server) exit 1 ;; esac
echo "${CODEX_HOME:-main} $*" >> "$X/runs"; [[ ! -e "$X/stay" ]] || { /bin/bash -c 'kill -INT $$; echo ignored' >> "$X/int"; exec sleep 60 9>>"$HOME/.codex/$XF"; }
EOF
chmod +x "$X/bin/codex"; cx() { ( cd "$X" && PATH="$X/bin:$PATH" cr codex "$@" ); }
xrec() { { jq -nc --arg c "$(cd "$X" && pwd -P)" '{timestamp:(now|todate),type:"session_meta",payload:{cwd:$c,source:"cli",thread_source:"user"}}'; echo '{"type":"event_msg","payload":{"type":"'"$1"'"}}'; } > "$HOME/.codex/$XF"; }
xrec task_complete
xseed() { seed ".accounts=[{name:\"one\",provider:\"codex\",kind:\"subscription\",configDir:null,enabled:true,lastUsed:0,usagePct:$1},{name:\"two\",provider:\"codex\",kind:\"subscription\",configDir:\"$X/two\",enabled:true,lastUsed:0,usagePct:$2}] | .autoRefreshUsage=false"; : > "$X/runs"; }
xseed 10 10; cx resume --last 2>/dev/null; eq "it stays while there is room" "$(cat "$X/runs")" "main resume --last"
xseed 100 10; cx resume -m x --last "go on" 2>/dev/null; eq "at the limit it goes on elsewhere" "$(cat "$X/runs")" "$X/two resume $XID -m x go on"
eq "through a link to the same file" "$([[ "$X/two/$XF" -ef "$HOME/.codex/$XF" ]] && echo same)" same
rm "$X/two/$XF"; mkdir -p "$X/a" "$X/b"
sed "1s|\"cwd\":\"[^\"]*\"|\"cwd\":\"$(cd "$X/b" && pwd -P)\"|" "$HOME/.codex/$XF" > "$HOME/.codex/${XF/01a2b59e/11a2b59e}"
xseed 100 10; cx --profile resume --cd="$X/b" resume --last 2>/dev/null; eq "of the folder you name, whatever an option says" "$(cat "$X/runs")" "$X/two --profile resume --cd=$X/b resume 11${XID#01}"
rm "$HOME/.codex/${XF/01a2b59e/11a2b59e}"
xseed 100 100; cx resume "$XID" 2>/dev/null; eq "nobody has room: it stays" "$(cat "$X/runs")" "main resume $XID"
xseed 10 10; cx @two resume "$XID" 2>/dev/null; eq "or on the account you name" "$(cat "$X/runs")" "$X/two resume $XID"
rm "$X/two/$XF"; echo mine > "$X/two/$XF"; has "a file that is there is never replaced" "$(cx @two resume "$XID" 2>&1) $(cat "$X/two/$XF")" "mine"; rm "$X/two/$XF"
xseed 97 10; touch "$X/stay"; cr config watch-interval 1 2>/dev/null; cr config watch-idle 1 2>/dev/null; xrec task_started
( cd "$X"; export CR_NO_USAGE_POLL=1; PATH="$X/bin:$PATH" exec bash "$R/cr" codex --watch @one -m big "first" ) >/dev/null 2>&1 </dev/null & XP=$!
n=0; while [[ ! -s "$X/runs" && $n -lt 50 ]]; do sleep 0.2; n=$((n+1)); done; sleep 1; xrec task_started; sleep 4
eq "a working session is left alone" "$(cat "$X/runs")" "main --no-daemon -m big first"
xrec task_complete; n=0; while [[ $(grep -c . "$X/runs") -lt 2 && $n -lt 75 ]]; do sleep 0.2; n=$((n+1)); done
eq "Ctrl-C works for what the tool runs" "$(cat "$X/int")" ""
eq "between turns it moves, without the first prompt" "$(tail -1 "$X/runs")" "$X/two --no-daemon resume -m big $XID"
eq "the picked account takes over a manual move" "$(sleep 1.1; cr switch one 2>/dev/null; n=0; while [[ $(grep -c . "$X/runs") -lt 3 && $n -lt 75 ]]; do sleep 0.2; n=$((n+1)); done; tail -1 "$X/runs")" "main --no-daemon resume -m big $XID"
kill "$XP" 2>/dev/null; wait "$XP" 2>/dev/null
rm -rf "$HOME/.codex"

echo "== Boundless =="
seed; cp "$B/curl" "$T/curl.real"; cat > "$B/curl" <<'EOF'
#!/bin/bash
echo "$*" >> "$S/argv"; [[ "$(cat)" == *"Bearer bkey"* && "$*" == *api.inference.boundless.network/v1/credits* ]] && printf '{"balance":18.512340007}\n200' || printf '{}\n401'
EOF
printf 'bkey\n' | cr add-backend boundless 2>/dev/null
eq "its balance is shown" "$(cr status --json 2>/dev/null | jq -r '.accounts[]|select(.kind=="backend")|"\(.name) \(.extraUsd|floor) \(.inRotation)"')" "boundless 18 false"
has "also on request" "$(cr usage boundless 2>&1)" '$18.51 left'
no "the key is never a program argument" "$(cat "$S/argv")" bkey
: > "$S/calls"; cr @boundless hi 2>/dev/null; eq "Claude Code gets its address and model, and no API key to approve" "$(cat "$S/calls")" "dir=default base=https://api.inference.boundless.network model=deepseek/deepseek-v4.1-flash-1017 key= <--model> <deepseek/deepseek-v4.1-flash-1017> <hi>"
: > "$S/calls"; cr @boundless --model kimi hi 2>/dev/null; has "short model names" "$(cat "$S/calls")" "model=moonshotai/kimi-k3.1-pro "
mv "$T/curl.real" "$B/curl"

echo "== the plan is shown as it is sold =="
seed '.accounts=[["x","codex","prolite"],["y","codex","pro"],["z","codex","promax"],["f","codex","free"],["c","claude","Ultra"],["m","claude","claude_max"],["n","claude",null]] | .accounts|=map({name:.[0],provider:.[1],plan:.[2],configDir:($h+"/accounts/"+.[0]),enabled:true}) | .providers={}'
eq "plan names" "$(for p in codex claude; do cr --provider $p status --json 2>/dev/null | jq -r '.accounts[].plan'; done | tr '\n' ',')" "Pro 100,Pro 200,Pro 500,Free,Ultra,Max,null,"

echo "== menu bar data: both providers, null windows =="
seed '.accounts += [{name:"cx",provider:"codex",configDir:null,enabled:true}]'; creds a good-1 r; creds b good-1 r
echo '{"five_hour":{"utilization":10,"resets_at":null},"seven_day_opus":{"utilization":null,"resets_at":null}}' > "$S/usage"
out="$(cr status --refresh --all --quiet 2>&1)"; eq "quiet refresh prints nothing" "$out" ""
eq "every account polled" "$(cfg '[.accounts[].usagePct]|map(tostring)|join(",")')" "10,10,29"
eq "an empty window does not break status --json" "$(cr status --json | jq -c '.accounts[0].windows|length')" 1

echo "== smaller fixes =="
seed; ln -s "$R/cr" "$T/claude-link"; mkdir -p "$T/shim"; ln -s "$R/cr" "$T/shim/claude"
PATH="$T/shim:$PATH" cr -p x 2>/dev/null; has "cr installed as 'claude' does not call itself" "$(cat "$S/calls")" "<-p> <x>"
cr add-api k --key SECRET123 2>/dev/null; no "API key not in process arguments" "$(cat "$S/argv")" SECRET123
cr @k -p x 2>/dev/null; has "API key still reaches claude" "$(tail -1 "$S/calls")" "key=SECRET123"
seed; echo '{"mcpServers":{"s":{"url":"new"}}}' > "$HOME/.claude.json"; echo '{"mcpServers":{"s":{"url":"old","headers":{"A":"secret"}}}}' > "$CR_HOME/accounts/a/.claude.json"
cr relink a 2>/dev/null; eq "relink replaces a server as a whole" "$(jq -c .mcpServers.s "$CR_HOME/accounts/a/.claude.json")" '{"url":"new"}'

echo "== 027: uninstall keeps conversations =="
seed; conv b $SID; mkdir -p "$T/inst"; ln -sf "$R/cr" "$T/inst/cr"
PATH="$T/inst:$PATH" cr uninstall 2>/dev/null; [[ -L "$T/inst/cr" ]] && ok "only explains without --yes" || bad "only explains without --yes"
PATH="$T/inst:$PATH" cr uninstall --yes 2>/dev/null
[[ ! -e "$T/inst/cr" && -f "$R/cr" ]] && ok "command removed, program kept" || bad "command removed, program kept"
eq "conversation is in ~/.claude" "$(cat "$HOME/.claude/$P/$SID.jsonl")" '{"t":1}'

echo "== 007: watch mode hands over exactly this conversation, between turns =="
# A stand-in session: finishes a turn (runs the Stop hook the way Claude does),
# reports that it is waiting, optionally starts another, then waits. A resumed
# run ends at once.
cat > "$T/session.sh" <<'EOF'
for a in "$@"; do [[ "$a" == "--resume" ]] && exit 0; done
[[ -n "${TURN:-}" ]] || exec sleep "${STAY:-4}"
while (($#)); do [[ "$1" == --settings ]] && set_file="$2"; shift; done
t="$CLAUDE_CONFIG_DIR/$P/$WSID.jsonl"; mkdir -p "$(dirname "$t")"; echo '{"mine":1}' > "$t"
hook() { sh -c "$(jq -r ".hooks.$1[-1].hooks[0].command" "$set_file")"; }
jq -n --arg s "$WSID" --arg t "$t" --argjson bg "${BG:-[]}" --argjson cron "${CRON:-[]}" --arg e "$TURN" '{session_id:$s, transcript_path:$t}
  + if $e == "Stop" then {background_tasks:$bg, session_crons:$cron} else {error:"rate_limit"} end' | hook "$TURN"
[[ "$TURN" == Stop && -z "${NOT_IDLE:-}" ]] && hook Notification </dev/null
[[ -n "${NEXT_TURN:-}" ]] && hook UserPromptSubmit </dev/null
exec sleep "${STAY:-20}"
EOF
export P WSID=99999999-2222-3333-4444-555555555555 CLAUDE_SCRIPT="$T/session.sh"
W=".watchIntervalSeconds=1 | .watchIdleSeconds=0 | .accounts[0].usage=$(win "$now" 95 "$FUTURE") | .accounts[1].usage=$(win "$now" 5 "$FUTURE")"
# Each case gets its own data folder and call log, so they can run side by side.
watch_case() { ( cd "$T"; export S="$T/w-$1" CR_HOME="$T/wcr-$1"; mkdir -p "$S/kc"; seed "$W${2:+ | $2}"; conv b $SID; shift 2
  cr --watch --account a "$@" 2>"$S/err" ) & }
export CR_NO_USAGE_POLL=1
TURN=Stop watch_case go "" --model opus --dangerously-skip-permissions "delete the logs"
STAY=4 watch_case none "" "delete the logs"
TURN=Stop NEXT_TURN=1 STAY=4 watch_case busy "" hi
TURN=Stop BG='[{"id":"1"}]' STAY=4 watch_case bg "" hi
TURN=Stop CRON='[{"id":"1"}]' STAY=4 watch_case cron "" hi
TURN=Stop NOT_IDLE=1 STAY=4 watch_case cont "" hi
TURN=Stop STAY=4 watch_case nologin '.accounts[1].loginExpired=true' hi
TURN=StopFailure watch_case fail "" -- hi
STAY=0 watch_case unknown "" --brand-new-flag "delete the logs"
( unset CR_NO_USAGE_POLL; TURN=Stop STAY=4 watch_case nopoll "" hi; wait )
wait
calls() { sed 's/ base=.*key=//; s/dir=.*accounts\///; s/<--settings> <[^>]*> //' "$T/w-$1/calls"; }
eq "resumes its own session, keeps options, drops the prompt" "$(calls go)" "a <--model> <opus> <--dangerously-skip-permissions> <delete the logs>
b <--model> <opus> <--dangerously-skip-permissions> <--resume> <$WSID>"
eq "conversation is shared" "$(cat "$T/wcr-go/accounts/b/$P/$WSID.jsonl")" '{"mine":1}'
has "after a failed turn too" "$(calls fail)" "b <--resume> <$WSID>"
for c in none:"no finished turn" busy:"a new turn started" bg:"background work running" cron:"a wakeup is scheduled" cont:"another Stop hook keeps Claude working" nologin:"other account signed out" nopoll:"no fresh usage reading"; do
  eq "never interrupts: ${c#*:}" "$(calls "${c%%:*}" | wc -l | tr -d ' ')" 1
done
has "unclear arguments: runs without watch" "$(cat "$T/w-unknown/err")" "cannot tell your prompt apart"

echo "== a renewal the login server turns away is done by Claude Code =="
seed; echo down > "$S/refresh"; echo '{"claudeAiOauth":{"accessToken":"stale","refreshToken":"rt-a","expiresAt":1}}' > "$S/kc/$(kcname a)"
printf 'jq ".claudeAiOauth.accessToken=\\"good-new\\"" "$KC" > "$KC.n" && mv "$KC.n" "$KC"; rm -f "$S/refresh"\n' > "$T/renews"
KC="$S/kc/$(kcname a)" CLAUDE_SCRIPT="$T/renews" cr usage a >/dev/null 2>&1
eq "usage is read with the new login" "$(cfg '.accounts[0].usagePct')" 10
has "without sending a prompt" "$(cat "$S/calls")" "<-p> </usage>"

echo "== switch: open sessions move to another account =="
printf '#!/bin/sh\necho "x CLAUDE_CONFIG_DIR=$BUSY "\n' > "$B/ps"; chmod +x "$B/ps"
MAIN="Claude Code-credentials"
blob() { printf '{"claudeAiOauth":{"accessToken":"good-%s","refreshToken":"rt-%s","expiresAt":%s,"accountUuid":"%s","organizationUuid":"o"},"mcpOAuth":{"in":"%s"}}' "$1" "$1" "${2:-4000000000000}" "$1" "${3:-}"; }
who() { printf '{"numStartups":7,"oauthAccount":{"accountUuid":"%s","emailAddress":"%s@x","organizationUuid":"o"}}' "$1" "$1"; }
sw() {  # sw [jq edit]: a is the main login at 97%, b has room
  seed ".accounts[0].configDir=null | .accounts[0].loginId=\"a/o\" | .accounts[1].loginId=\"b/o\" | .autoSwitch={on:true}
    | .accounts[0].usage=$(win "$now" 97 "$FUTURE") | .accounts[1].usage=$(win "$now" 5 "$FUTURE") | ${1:-.}"
  blob a "" main > "$S/kc/$MAIN"; blob b "" side > "$S/kc/$(kcname b)"
  who a > "$HOME/.claude.json"; rm -rf "$HOME/.claude.json.lock"; who b > "$CR_HOME/accounts/b/.claude.json"
}
at() { jq -r '.claudeAiOauth.refreshToken + " " + .mcpOAuth.in' "$S/kc/$1"; }
state() { echo "$(at "$MAIN") / $(at "$(kcname b)") / $(jq -r '.oauthAccount.accountUuid + (.numStartups|tostring)' "$HOME/.claude.json") / $(cfg '[.accounts[]|select(.configDir==null).name]|join(",")')"; }
aged() { touch -t 202001010000 "$CR_HOME/switch.json"; }
left() { ls "$S/kc" "$CR_HOME" | grep -c switch; }
BEFORE="rt-a main / rt-b side / a7 / a"; AFTER="rt-b main / rt-a side / b7 / b"
sw; cr switch b 2>"$T/err"; eq "switch works" "$?" 0
eq "logins trade places, MCP logins stay" "$(state)" "$AFTER"
eq "the other folder says who it is" "$(jq -r .oauthAccount.accountUuid "$CR_HOME/accounts/b/.claude.json")" a
blob a "" main > "$S/kc/$MAIN"; aged; cr status --refresh --quiet 2>/dev/null
eq "a session saved its old login again: taken back, none lost" "$(state) $(left)" "$BEFORE 0"
sw; cr switch b 2>/dev/null; aged; cr status --refresh --quiet 2>/dev/null
eq "nothing is left over after the next refresh" "$(state) $(left)" "$AFTER 0"
eq "no login on a command line" "$(grep -c 'rt-[ab]' "$S/argv")" 0
cr switch a 2>/dev/null; eq "and back" "$(state)" "$BEFORE"
sw; BUSY="$CR_HOME/accounts/b" cr switch b 2>"$T/err"; eq "refused while it has its own sessions" "$? $(state)" "1 $BEFORE"
sw; who z > "$CR_HOME/accounts/b/.claude.json"; cr switch b 2>/dev/null; eq "refused when the stored login is another one" "$? $(state)" "1 $BEFORE"
sw; blob a "$(( now + 60000 ))" main > "$S/kc/$MAIN"; cr switch b 2>/dev/null; eq "refused just before a renewal" "$? $(state)" "1 $BEFORE"
sw; touch "$S/kc-readonly"; cr switch b 2>/dev/null; eq "a locked Keychain changes nothing" "$? $(state)" "1 $BEFORE"
sw; blob a "" side > "$S/kc/$(kcname b)"; who a > "$CR_HOME/accounts/b/.claude.json"; cr switch b 2>"$T/err"
has "refused for the same login twice" "$? $(cat "$T/err")" "nothing to switch"
# Interrupted: both logins kept aside, and any of the steps done.
pend() { jq -n --arg d "$CR_HOME/accounts/b" --argjson a "$(who a)" --argjson b "$(who b)" '{from:"a",to:"b",dir:$d,whoFrom:$a.oauthAccount,whoTo:$b.oauthAccount}' > "$CR_HOME/switch.json"
  jq -n --argjson a "$(blob a)" --argjson b "$(blob b)" '{a:$a.claudeAiOauth,b:$b.claudeAiOauth}' > "$S/kc/claw-router-switch"; }
fin() { cr switch "$1" >/dev/null 2>&1; state; }
sw; pend; blob b "" main > "$S/kc/$MAIN"; eq "stopped after the first login: completed" "$(fin b)" "$AFTER"
sw; pend; blob b "" main > "$S/kc/$MAIN"; blob a "" side > "$S/kc/$(kcname b)"; eq "stopped after both logins: completed" "$(fin b)" "$AFTER"
sw; pend; blob a "" side > "$S/kc/$(kcname b)"; eq "old login saved again: b is not lost" "$(fin a)" "$BEFORE"
sw; pend; eq "stopped before anything moved: dropped" "$(fin a) $(left)" "$BEFORE 0"
sw; pend; blob b "" main > "$S/kc/$MAIN"; blob c "" side > "$S/kc/$(kcname b)"; cr switch a 2>/dev/null
eq "someone signed in meanwhile: theirs stays" "$(at "$(kcname b)")" "rt-c side"
sw; pend; blob b 1 main > "$S/kc/$MAIN"; blob b 1 side > "$S/kc/$(kcname b)"; cr usage b >/dev/null 2>&1
eq "a half-done exchange is finished before a login is renewed" "$(at "$(kcname b)")" "rt-a side"
sw; mkdir "$HOME/.claude.json.lock"; touch -t 202001010000 "$HOME/.claude.json.lock"; eq "a dead lock does not block it" "$(fin b)" "$AFTER"
sw; cr switch b 2>/dev/null; aged; rm "$S/kc/$(kcname b)"; cr list >/dev/null 2>&1; eq "signing out afterwards does not block later switches" "$(left)" 0
sw; cr switch b 2>/dev/null; cr rename b w 2>/dev/null; eq "a rename settles it first" "$(cfg '[.accounts[]|select(.configDir==null).name]|join(",")') $(left)" "w 0"
# Automatic, after the background refresh (the usage API says 5% unless told).
auto() { cr status --refresh --quiet >/dev/null 2>"$T/err"; state; }
# The API gives everyone the same number, so only the failed poll keeps a's 97%.
hot() { jq '.claudeAiOauth.accessToken="limited"' "$S/kc/$MAIN" > "$T/x"; mv "$T/x" "$S/kc/$MAIN"; }
sw; hot; eq "automatic: at the limit" "$(auto)" "$AFTER"
sw '.autoSwitch.on=false'; hot; eq "automatic: off" "$(auto)" "$BEFORE"
sw; eq "automatic: below the limit" "$(auto)" "$BEFORE"
sw '.autoSwitch.accounts=["c/o"]'; hot; eq "automatic: only the listed accounts" "$(auto)" "$BEFORE"
sw; hot; echo '{"five_hour":{"utilization":96,"resets_at":null}}' > "$S/usage"; eq "automatic: nobody has room" "$(auto)" "$BEFORE"
sw; hot; eq "automatic: b is busy" "$(BUSY="$CR_HOME/accounts/b"; export BUSY; auto)" "$BEFORE"
sw; cr config auto-switch-accounts b 2>/dev/null; cr rename b c 2>/dev/null; hot; auto >/dev/null; eq "automatic: the list survives a rename" "$(at "$MAIN")" "rt-b main"

echo "== there is no default account: each account is listed once =="
accts() { cfg '[.accounts[]|"\(.name)@\(.configDir // "main"|split("/")[-1])\(if .loginExpired then "!" else "" end)"]|join(" ")'; }
signin() { blob "$1" "" main > "$S/kc/$MAIN"; who "$1" > "$HOME/.claude.json"; }
sw '.accounts[0].name="default" | .defaultAccount="default"'; cr list >/dev/null 2>&1
eq "default gets its email as a name, also where it is pinned" "$(accts) $(cfg .defaultAccount)" "a@x@main b@b a@x"
sw '.accounts[0].name="default" | .accounts += [.accounts[1] + {name:"mine",loginId:"a/o",configDir:(.accounts[1].configDir + "2")}]'
mkdir -p "$CR_HOME/accounts/b2/projects/-p"; echo '{}' > "$CR_HOME/accounts/b2/projects/-p/s1.jsonl"
who a > "$CR_HOME/accounts/b2/.claude.json"; blob a "" spare > "$S/kc/$(kcname b2)"
cr list >/dev/null 2>&1; eq "the same account twice becomes one" "$(accts)" "mine@main b@b"
cr -r s1 -p x 2>/dev/null; [[ -L "$HOME/.claude/projects/-p/s1.jsonl" ]] && ok "conversations in its other folder are still found" || bad "conversations in its other folder are still found"
signin c; cr list >/dev/null 2>&1
eq "/login to a new account: the earlier one goes back to its own login" "$(accts)" "mine@b2 b@b c@x@main"
signin b; cr list 2>"$T/err" >/dev/null
eq "/login to a known one: marked there, and the last one is not lost" "$(accts)" "mine@b2 b@main c@x@c@x!"
has "it says what to do" "$(cat "$T/err")" "cr login c@x"
before="$(accts)"; cr list >/dev/null 2>&1; eq "and it stays that way" "$(accts)" "$before"
signin a; cr switch b 2>/dev/null; eq "switching works afterwards" "$(accts) $(at "$MAIN")" "mine@b b@main c@x@c@x! rt-b main"
sw; rm -r "$CR_HOME/accounts/a"; for i in c a c; do signin "$i"; cr list >/dev/null 2>&1; done
eq "back and forth: an empty folder is not a login, and is used again" "$(accts)" "a@a! b@b c@x@main"
sw; signin c; cr list >/dev/null 2>&1; signin b; cr list >/dev/null 2>&1; who z > "$CR_HOME/accounts/b/.claude.json"; signin c; cr list >/dev/null 2>&1
has "a spare folder with somebody else's login is not used" "$(cfg '.accounts[]|select(.name=="b")|"\(.configDir|split("/")[-1]) \(.loginExpired)"')" "b-"
sw '.accounts[0] += {name:"default",enabled:false} | .accounts += [.accounts[1] + {name:"mine",loginId:"a/o",configDir:(.accounts[1].configDir + "2")}]'
mkdir -p "$CR_HOME/accounts/b2/projects/-p"; echo '{}' > "$CR_HOME/accounts/b2/projects/-p/s1.jsonl"; creds b good-1 r
cr list >/dev/null 2>&1; eq "the named account's pause setting counts" "$(cfg '.accounts[0].enabled')" true
for i in 1 2 3; do cr -r s1 -p x 2>/dev/null; done; eq "a conversation in a spare folder stays with its account" "$(grep -c 'dir=default' "$S/calls")" 3
sw '.accounts[0].name="default"'; sed 's/"organizationUuid":"o"/"organizationUuid":"o2"/' "$HOME/.claude.json" > "$T/x"; mv "$T/x" "$HOME/.claude.json"
sed 's/"organizationUuid":"o"/"organizationUuid":"o2"/' "$S/kc/$MAIN" > "$T/x"; mv "$T/x" "$S/kc/$MAIN"; cr list >/dev/null 2>&1
eq "one email in two organizations is two accounts" "$(accts)" "a@x@a@x! b@b claude-a@x@main"
sw '.accounts[0].loginId="a@x/o"'; cr usage a >/dev/null 2>&1; eq "an old login id is brought up to date" "$(cfg '.accounts[0]|"\(.loginId) \(.usagePct)"')" "a/o 10"
sw; cr switch b 2>/dev/null; signin c; cr logout b 2>/dev/null; has "logout after a switch and a /login signs out the right one" "$(grep 'auth> <logout>' "$S/calls")" "/accounts/b"
sw; printf '{"mcpOAuth":{}}' > "$S/kc/$MAIN"; who c > "$HOME/.claude.json"; cr list >/dev/null 2>&1; eq "no login stored yet: wait" "$(accts)" "a@main b@b"
sw; ( CR_DIR="$R"; for f in common usage switch; do . "$R/lib/$f.sh"; done; cr_fetch_account_usage_raw() { signin c; cr list >/dev/null 2>&1; cat "$S/usage"; }; CR_POLL_QUIET=1 cr_poll_usage a ) >/dev/null 2>&1
eq "a poll that ends after a /login changes nobody" "$(cfg '[.accounts[]|.loginId]|join(" ")')" "a/o b/o c/o"
cr add default 2>/dev/null; eq "default is not an account name" "$?" 1
sw; who c > "$HOME/.claude.json"; cr list >/dev/null 2>&1; eq "a login that is only half stored is left alone" "$(accts)" "a@main b@b"
sw; rm "$HOME/.claude.json"; cr list >/dev/null 2>&1; eq "signed out: nothing changes" "$(accts)" "a@main b@b"
sw; cr remove a 2>/dev/null; cr list >/dev/null 2>&1; eq "a removed account stays removed" "$(accts)" "b@b"
cr add-current 2>/dev/null; eq "until it is added again" "$(accts)" "b@b a@x@main"
cr add-current other 2>/dev/null; eq "only once" "$(accts)" "b@b a@x@main"
rm "$B/ps"

echo "== scan: what is on this Mac, before anything is added =="
rm -rf "$CR_HOME"; mkdir -p "$HOME/.claude"; who n > "$HOME/.claude.json"; blob n "" main > "$S/kc/$MAIN"
scan="$(PATH="$O:$PATH" cr scan)"; at_() { jq -r --arg p "$1" ".[]|select(.provider==\$p)|$2" <<<"$scan"; }
eq "one answer for every tool" "$(jq length <<<"$scan")" 8
eq "Claude is signed in and not added" "$(at_ claude '"\(.installed) \(.signedIn) \(.added) \(.email)"')" "true true false $(jq -r .oauthAccount.emailAddress "$HOME/.claude.json")"
eq "Codex too" "$(at_ codex '"\(.signedIn) \(.added) \(.email)"')" "true false c@x"
[[ ! -e "$CR_HOME" ]] && ok "looking leaves nothing behind" || bad "looking leaves nothing behind"
printf '{"mcpOAuth":{"in":"x"}}' > "$S/kc/$MAIN"; eq "a login of something else is not one" "$(cr scan claude | jq .signedIn)" false
rm "$S/kc/$MAIN"; eq "a name without a stored login is not signed in" "$(cr scan claude | jq .signedIn)" false
blob n "" main > "$S/kc/$MAIN"; cr login --main 2>/dev/null; eq "a login that is there is added, not replaced" "$(cfg '.accounts[0].configDir') $(jq -r .claudeAiOauth.accessToken "$S/kc/$MAIN")" "null good-n"
cr login --main 2>/dev/null; eq "and only once" "$? $(cfg '.accounts|length')" "1 1"; eq "added afterwards" "$(cr scan claude | jq -c '[.added,.accounts]')" "[true,1]"
who z > "$HOME/.claude.json"; blob z "" main > "$S/kc/$MAIN"; eq "another login there is not the added one" "$(cr scan claude | jq .added)" false
who n > "$HOME/.claude.json"; blob n "" main > "$S/kc/$MAIN"
n="$(cfg '.accounts|length')"; CR_NO_ADOPT=1 PATH="$O:$PATH" cr status --refresh --all --quiet 2>/dev/null; eq "the app adds only what is chosen" "$(cfg '.accounts|length')" "$n"
cr scan nonsense >/dev/null 2>&1; eq "an unknown tool is refused" "$?" 1
eq "status of every tool in one list" "$(cr status --json --all | jq -c '[length,.[0].provider,(.[0].accounts|length)]')" '[8,"claude",1]'
echo "== cloud sandboxes =="
C="$T/cloud"; mkdir -p "$C"; CLOUDPATH="$C:$PATH"
eq "without Cloudy Cloud there is nothing" "$(PATH=/usr/bin:/bin:"$(dirname "$(command -v jq)")" /bin/bash "$R/cr" cloud --json | jq -c .installed)" false
cat > "$C/cloudycloud" <<'STUB'
#!/bin/sh
case "$1" in providers) echo '{"providers":[{"name":"instabox","problems":[]},{"name":"e2b","problems":[{"problem":"no key","nextStep":"x"}]}]}' ;;
  ls) [ -z "$CLOUD_DOWN" ] || exit 1; echo '[{"id":"a","name":"mine","provider":"instabox","state":"running","startedAt":1767225600123,"deleteAt":null},{"id":"d","name":"theirs","provider":"boat","state":"idle","status":"running","startedAt":null}]'; [ -z "$CLOUD_PART" ] || echo "e2b: HTTP 500" >&2 ;; esac
STUB
cat > "$C/instabox" <<'STUB'
#!/bin/sh
echo "is outdated" >&2; echo '[{"id":"a","name":"mine","state":"running"},{"id":"b","name":"zed","state":"suspended"},{"id":"c","name":"other","state":"running"}]'
STUB
chmod +x "$C"/*
eq "every sandbox once, running first" "$(PATH="$CLOUDPATH" cr cloud --json | jq -c '[.sandboxes[]|[.name,.running]]')" '[["theirs",true],["mine",true],["other",true],["zed",false]]'
eq "times are written one way" "$(PATH="$CLOUDPATH" cr cloud --json | jq -r '.sandboxes[]|select(.id=="a")|.startedAt')" "2026-01-01T00:00:00Z"
eq "a provider without an answer is said" "$(CLOUD_PART=1 PATH="$CLOUDPATH" cr cloud --json | jq '.errors|length')" 1
eq "a provider's problem is named" "$(PATH="$CLOUDPATH" cr cloud --json | jq -c '[.providers[].problems]')" '[[],["no key"]]'
eq "a failed list is said, not shown as empty" "$(CLOUD_DOWN=1 PATH="$CLOUDPATH" cr cloud --json | jq -r '.errors[]')" "Could not read the sandboxes of Cloudy Cloud."
PATH="$CLOUDPATH" cr cloud 2>/dev/null | grep -q "Not running: 1 suspended" && ok "and in words" || bad "and in words"

echo "== the chief and its projects =="
OLD_HOME="$CR_HOME"; export CR_HOME="$T/chief"; mkdir -p "$CR_HOME"
echo '{"version":2,"autoRefreshUsage":false,"accounts":[{"name":"me","configDir":null,"enabled":true},{"name":"other","configDir":"'"$T"'/other","enabled":true}]}' > "$CR_HOME/config.json"; mkdir -p "$T/other"
for svc in "Claude Code-credentials" "Claude Code-credentials-$(printf '%s' "$T/other" | shasum -a 256 | cut -c1-8)"; do echo '{"claudeAiOauth":{"accessToken":"good"}}' > "$S/kc/$svc"; done
cp "$B/curl" "$T/curl.before"; cat > "$B/curl" <<'STUB'
#!/bin/sh
cat >/dev/null; printf '%s\n200' '{"five_hour":{"utilization":5}}'
STUB
W="$T/work"; mkdir -p "$W"; printf '#!/bin/sh\nexit 0\n' > "$B/osascript"; chmod +x "$B/osascript"
settle() { local i; for i in $(seq 1 150); do [[ "$(jq -r .state "$CR_HOME/team/$1/project.json")" == working ]] || return 0; sleep 0.2; done; echo "still working"; }
# Answers like `claude -p`, and keeps the conversation file like it.
cat > "$S/agent.sh" <<'SCRIPT'
in="$(cat)"; echo "$in" >> "$S/said"
sid=""; while (($#)); do case "$1" in -r|--resume|--session-id) sid="$2" ;; esac; shift; done
if [[ -n "$sid" ]]; then d="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/w"; mkdir -p "$d"; [[ -e "$d/$sid.jsonl" ]] || echo '{}' > "$d/$sid.jsonl"; fi
case "$in" in
  *'drop it'*) r='DONE: dropped' ;;
  *'with lists'*) r=$'QUESTION: listed\n\nCHECKED:\n- the tests\n- Assumed: the page,\n  DONE on a phone\n**Not checked:** none\n\nBye' ;;
  *accents*) r="DONE: $(printf 'x%.0s' $(seq 1 3993))é and more" ;;
  *slow*) sleep 60 ;;
  *decide*) r='QUESTION: red or blue?' ;;
  *limit*) if [[ ! -e "$S/limited" ]]; then touch "$S/limited"; echo '{"type":"result","is_error":true,"api_error_status":429,"result":"limit reached"}'; exit 1; fi; r='DONE: after the limit' ;;
  *) r='DONE: **made** it' ;;
esac
jq -nc --arg r "$r" '{type:"result",is_error:false,result:$r}'
SCRIPT
export CLAUDE_SCRIPT="$S/agent.sh"
: > "$S/calls"; : > "$S/said"
cr team start one --dir "$W" 'build it' >/dev/null 2>&1; settle one
eq "a project runs in the background and reports" "$(cr team list --json | jq -c '.[0]|[.name,.place,.state,.headline,.unread]')" '["one","mac","done","made it",true]'
has "in auto mode" "$(cat "$S/calls")" "<--permission-mode> <auto>"
has "the news has the report" "$(cr team news)" "DONE: **made** it"
eq "and is told once" "$(cr team news)" "Nothing new."
cr team tell one 'please decide' >/dev/null; settle one
has "a follow-up continues the same conversation" "$(cat "$S/calls")" "<-r> <$(jq -r .sid "$CR_HOME/team/one/project.json")>"
eq "a question is one" "$(cr team list --json | jq -r '.[0].state')" question
cr team news >/dev/null; cr team tell one 'please decide' >/dev/null; settle one; cr team tell one 'and more' >/dev/null; settle one
eq "a second report does not hide the first" "$(cr team news | grep -cE '^(QUESTION|DONE):')" 2
cr team tell one 'please decide' >/dev/null; settle one
cr team news >/dev/null; eq "a question stays in the list in full, with its age" "$(cr team list | grep -cE 'answer, 0 min ago|[|] QUESTION: red or blue[?]')" 2
eq "one line for the chief" "$(cr team list --line)" "1 project: 1 needs you"
cr team tell one 'hit the limit' >/dev/null; settle one
has "at a limit it goes on, with the message" "$(cr team report one) $(grep -A2 "stopped at a limit" "$S/said")" "hit the limit"
cr team tell one 'slow work' >/dev/null; cr team tell one 'then this' >/dev/null
for _ in $(seq 1 50); do grep -q 'slow work' "$S/said" && break; sleep 0.1; done
cr team tell one --now 'drop it' >/dev/null; settle one
eq "an interrupted agent gets every message, in order" "$(sed -n "$(grep -n "was cut off" "$S/said" | tail -1 | cut -d: -f1),\$p" "$S/said" | grep -oE "slow work|then this|drop it" | tr "\n" ,):$(cr team list --json | jq -r '.[0].state')" "slow work,then this,drop it,:done"
cr team tell one 'slow again' >/dev/null; for _ in $(seq 1 50); do grep -q 'slow again' "$S/said" && break; sleep 0.1; done
P_="$(cat "$CR_HOME/team/one/pid")"; cr team stop one >/dev/null; eq "stop stops, with all it started" "$(cr team list --json | jq -r '.[0].state') $(ps -axo pgid=,stat= | awk -v g="$P_" '$1 == g && $2 !~ /Z/' | wc -l | tr -d ' ')" "stopped 0"
jq '.state="working"' "$CR_HOME/team/one/project.json" > "$T/p" && cp "$T/p" "$CR_HOME/team/one/project.json"; echo 999999 > "$CR_HOME/team/one/pid"
eq "a lost agent is noticed" "$(cr team list --json | jq -r '.[0].state')" interrupted
cr team tell one 'with lists' >/dev/null; settle one
eq "a report says apart what was checked" "$(cr team report one --json | jq -c '[.checked,.notChecked,.assumed]') $(cr team list --json | jq -r '.[0]|.state+" "+.headline')" '[["the tests","Assumed: the page, DONE on a phone"],[],null] question listed'
has "and is whole without --json" "$(cr team report one)" "- the tests"
eq "an old report has its text, and no lists" "$(cr team tell one 'and more' >/dev/null; settle one; cr team report one --json | jq -c 'del(.turn)')" '{"text":"DONE: **made** it\n","checked":null,"notChecked":null,"assumed":null}'
cr team tell one 'accents' >/dev/null; settle one; eq "a long report cut inside a letter still ends the turn" "$(cr team list --json | jq -r '.[0].state')" "done"
cr team start ../x --dir "$W" hi >/dev/null 2>&1 && bad "names stay names" || ok "names stay names"
cr team start two --dir "$T/none" hi >/dev/null 2>&1 && bad "an unknown folder is refused" || ok "an unknown folder is refused"
# The cloud: a stub with a real repository, and a real clone as its machine.
O_="$T/github.com/a/b.git"; git init -q --bare "$O_"; git -C "$W" init -q; git -C "$W" remote add origin "$O_"
export GIT_AUTHOR_NAME=x GIT_AUTHOR_EMAIL=x@x GIT_COMMITTER_NAME=x GIT_COMMITTER_EMAIL=x@x O_
git -C "$W" commit -q --allow-empty -m x; git -C "$W" push -q origin HEAD:main 2>/dev/null
cat > "$C/cloudycloud" <<'STUB'
#!/bin/bash
echo "$*" >> "$S/cloud"; M="$S/machine"; id="$(cat "$M/id" 2>/dev/null)"
case "$1" in
  machines) [ "$3" = "$id" ] || { echo "Agent $3 is not running (its machine is gone)." >&2; exit 1; }; rm -rf "$M"; exit 0 ;;
  shell) [ -e "$S/lost" ] && { echo "is not running (state: suspended)" >&2; exit 1; }
    [ "$2" = "$id" ] || { echo "Agent $2 is not running (its machine is gone)." >&2; exit 1; }; shift 3; HOME="$M" exec "$@" ;;
  mcp-server) while read -r l; do n="$(jq -r '.id // empty' <<<"$l")"; [ -n "$n" ] || continue
      jq -nc --argjson n "$n" --arg a "$id" '{jsonrpc:"2.0",id:$n,result:{structuredContent:{agents:(if $a == "" then [] else [{agent_id:$a,status:"idle"}] end)}}}'; done; exit 0 ;;
  run) [ "$2" != --help ] || { [ -e "$S/old" ] || echo "[--files-in DIR]"; exit 0; } ;; *) exit 0 ;; esac
[ ! -e "$S/unsure" ] || { echo '{"error":true,"recoverable":true,"message":"could not confirm"}'; exit 1; }
prompt="${*: -1}"; while [ "$1" != -- ]; do [ "$1" != --base ] || base="$2"; [ "$1" != --files-in ] || in="$2"; shift; done
id="m$RANDOM$RANDOM"; mkdir -p "$M" "$HOME/.config/cloudy-cloud/runs"; echo "$id" > "$M/id"; echo "{\"agent_id\":\"$id\"}" > "$HOME/.config/cloudy-cloud/runs/r$id.json"; echo "Run ID: r$id" >&2
if [ -e "$S/refuse" ]; then printf '%s\n' '{"error":true,"recoverable":true,"agent_id":"'$id'","push_status":"no-change","result":"x\n{\"api_error_status\":403,\"result\":\"no access\"}\nTotal: 0 tool uses, 0 in"}'; exit 1; fi
git clone -q "$O_" "$M/repo" 2>/dev/null; cd "$M/repo"; git checkout -q -b "cloudy-cloud/$id" "$(git rev-parse -q --verify "origin/$base" || echo "$base")"; echo "$id" >> made
case "$prompt" in *"leave it"*) touch "$S/left"; sleep 60 ;; esac
case "$prompt" in *"are in ~/files-in"*) cat "$in/docs/new.txt" >> "$S/given" 2>/dev/null ;; esac
if [ -e "$S/gives" ]; then v="$(cat "$S/gives")"; u="$M/repo/for-user/docs"; mkdir -p "$u"; echo "${v:-v1}" > "$u/new.txt"; echo theirs > "$u/old.txt"; echo "$v" > "$u/"$'two\nlines.txt'; ln -s "$S/secret" "$u/link"; git add made; git commit -qm work
  printf '%s\n' '{"error":true,"preserve_worker":true,"workspace_dirty":true,"turn_status":"failed","agent_id":"'$id'","result":"DONE: a sheet"}'; exit 1; fi
if [ -e "$S/dirty" ]; then printf '%s\n' '{"error":true,"preserve_worker":true,"workspace_dirty":true,"turn_status":"failed","agent_id":"'$id'","push_status":"no-change","result":"DONE: not committed\n\nNo new commits. Uncommitted changes left.\nWhat happened: The turn of agent x failed."}'; exit 1; fi
git add -A; git commit -qm work; git push -q origin HEAD 2>/dev/null; rm -rf "$M"
printf '%s\n' '{"error":false,"agent_id":"'$id'","push_status":"pushed","result":"DONE: in the cloud\n\nPushed to origin x\nTotal: 2 tool uses"}'
STUB
ct() { PATH="$CLOUDPATH" cr team "$@"; }; pj() { cr team list --json | jq -c --arg n "$1" ".[]|select(.name==\$n)|$2"; }
made() { git -C "$O_" show "$(jq -r .branch "$CR_HOME/team/$1/project.json"):made" 2>/dev/null | wc -l | tr -d ' '; }
ct start cloudy --dir "$W" 'build it' >/dev/null 2>&1; settle cloudy
eq "a repository on GitHub goes to the cloud" "$(pj cloudy '[.place,.state,.headline]') $(made cloudy)" '["cloud","done","in the cloud"] 1'
ct tell cloudy 'more' >/dev/null; settle cloudy
eq "the next turn starts from its branch" "$(made cloudy)" 2
has "and knows what was said" "$(cat "$S/cloud")" "DONE: in the cloud"
touch "$S/dirty"; ct tell cloudy 'again' >/dev/null; settle cloudy; rm "$S/dirty"
eq "work that was not committed is saved" "$(pj cloudy '[.state,.headline]') $(made cloudy) $(ls "$S/machine" 2>/dev/null)" '["done","not committed"] 3 '
ct tell cloudy 'leave it' >/dev/null; for _ in $(seq 1 100); do [[ ! -e "$S/left" ]] || break; sleep 0.1; done
ct stop cloudy >/dev/null; eq "also when it is stopped" "$(pj cloudy .state) $(made cloudy) $(ls "$S/machine" 2>/dev/null)" '"stopped" 4 '
rm "$S/left"; ct tell cloudy 'leave it' >/dev/null; for _ in $(seq 1 100); do [[ ! -e "$S/left" ]] || break; sleep 0.1; done
touch "$S/lost"; ct stop cloudy >/dev/null 2>&1 && bad "a machine with work that cannot be saved is kept" || ok "a machine with work that cannot be saved is kept"
[[ -e "$S/machine/repo/made" ]] && ok "and still there" || bad "and still there"
ct remove cloudy >/dev/null 2>&1 && bad "and its project stays" || ok "and its project stays"
ct tell cloudy 'go on' >/dev/null; settle cloudy
eq "no new turn starts without that work" "$(pj cloudy .state) $(cr team report cloudy | grep -c 'not started.*is kept')" '"failed" 1'
rm "$S/lost"; git -C "$S/machine/repo" worktree add -q "$S/machine/other" >/dev/null 2>&1
ct stop cloudy >/dev/null 2>&1 && bad "nor with a second worktree" || ok "nor with a second worktree"
git -C "$S/machine/repo" worktree remove --force "$S/machine/other"; git -C "$S/machine/repo" branch -q -D other
ct stop cloudy >/dev/null; eq "a second stop saves it" "$(made cloudy) $(ls "$S/machine" 2>/dev/null)" "5 "
touch "$S/refuse"; ct start refused --dir "$W" 'build it' >/dev/null 2>&1; settle refused; rm "$S/refuse"
eq "without the cloud it runs on the Mac" "$(pj refused '[.place,.state]') $(ls "$S/machine" 2>/dev/null)" '["mac","done"] '
has "and says why" "$(cr team report refused)" "no access"
cat > "$C/agent-drive" <<'STUB'
#!/bin/bash
[ "$1" = put ] || exit 1; f="$S/drive$3"; [ ! -e "$f" ] || { [ "$4" = --if-version ] && [ "$5" = "$(md5 -q "$f")" ]; } || { echo "exists" >&2; exit 1; }; mkdir -p "$(dirname "$f")"; cp "$2" "$f"; echo "{\"versionId\":\"$(md5 -q "$f")\"}"
STUB
chmod +x "$C/agent-drive"; mkdir -p "$S/drive/docs"; echo mine > "$S/drive/docs/old.txt"; echo secret > "$S/secret"
touch "$S/gives"; ct start giver --dir "$W" 'make a sheet' >/dev/null 2>&1; settle giver
eq "files of a cloud agent reach the drive" "$(cat "$S/drive/docs/new.txt") $(cr team report giver | grep -c 'Saved in Agent Drive (cr has confirmed it): /docs/new.txt')" "v1 1"
eq "and never replace one of the user, nor follow a link" "$(cat "$S/drive/docs/old.txt") $(cr team report giver | grep -c 'on this Mac: .*/docs/old.txt') $(ls "$S/drive/docs" | grep -c link)" "mine 1 0"
eq "nor become part of its branch" "$(git -C "$O_" ls-tree -r --name-only "$(jq -r .branch "$CR_HOME/team/giver/project.json")" | tr '\n' ' ')$(ls "$S/machine" 2>/dev/null)" "made "
eq "whatever their name is" "$(ls "$S/drive/docs" | grep -c lines.txt)" 1
echo v2 > "$S/gives"; ct tell giver 'again' >/dev/null; settle giver; eq "but the project can change its own" "$(cat "$S/drive/docs/new.txt")" v2
echo edited > "$S/drive/docs/new.txt"; echo v3 > "$S/gives"; ct tell giver 'again' >/dev/null; settle giver; eq "until the user edits it" "$(cat "$S/drive/docs/new.txt")" edited
eq "each new machine gets the files of the turns before, the newest of each" "$(tr '\n' ' ' < "$S/given")" "v1 v2 "
rm "$S/gives"
mkdir -p "$CR_HOME/team/giver/files/x/one/turns"; echo 'https://wrong.example' > "$CR_HOME/team/giver/files/x/one/turns/9.report"
eq "a file is no report, and one not saved no result" "$(cr team list --json | jq -c '.[].results' | grep -c 'wrong.example\|giver/files')" 0
eq "the results of all turns stay in the list, once" "$(pj giver '[.results[]|select(endswith("/docs/new.txt"))]')" '["Agent Drive: /docs/new.txt"]'
jq '.once=true|.since-=90000|.read=.done' "$CR_HOME/team/giver/project.json" > "$T/p" && cp "$T/p" "$CR_HOME/team/giver/project.json"
eq "an old one-off is only named, until asked for" "$(cr team list | grep -c '^giver  ') $(cr team list | grep -c 'Finished earlier: .*giver') $(cr team list --all | grep -c '^giver  ')" "0 1 1"
touch "$S/old"; ct tell giver 'again' >/dev/null; settle giver; rm "$S/old"
has "a Cloudy Cloud that cannot give them is named" "$(cr team report giver)" "npm install -g cloudycloud@latest"
touch "$S/refuse"; ct start mover --cloud --dir "$W" $'Booking page\n\nThe goal: build it' >/dev/null 2>&1
eq "a list shows the title of the message" "$(jq -r .headline "$CR_HOME/team/mover/project.json" | grep -c 'The goal')" 0
settle mover; eq "asked for by name, the cloud is not replaced" "$(pj mover '[.place,.state]')" '["cloud","failed"]'
has "a sign-in problem names the account and the way out" "$(cr team report mover)" "cloudycloud setup"
has "and the chief is told how to go on" "$(cr team news)" "cr team tell mover --mac"
rm "$S/refuse"; cr team tell mover --mac 'go on here' >/dev/null; settle mover
eq "a cloud project can move to the Mac" "$(pj mover '[.place,.state,.turn]')" '["mac","done",2]'
has "and its new agent knows the task" "$(sed -n '/^This project has had earlier turns/,$p' "$S/said")" "The goal: build it"
cr team tell mover 'slow third step' >/dev/null; for _ in $(seq 1 50); do grep -q 'slow third' "$S/said" && break; sleep 0.1; done
eq "a list shows what it works on now" "$(pj mover .headline)" '"slow third step"'; cr team stop mover >/dev/null
cr team tell mover one two >/dev/null 2>&1 && bad "a message is one text" || ok "a message is one text"
touch "$S/unsure"; ct start unsure --dir "$W" 'build it' >/dev/null 2>&1; settle unsure; rm "$S/unsure"
eq "an unclear start is not done twice" "$(pj unsure '[.place,.state]')" '["cloud","failed"]'
mkdir -p "$W/apps/web"; ct start sub --dir "$W/apps/web" 'build it' >/dev/null 2>&1; settle sub
has "a subfolder stays one" "$(cat "$S/cloud")" "--workspace apps/web"
unset CLAUDE_SCRIPT
gate() { jq -nc --arg t "$1" --arg c "$2" '{tool_name:$t,tool_input:{command:$c}}' | /bin/bash "$R/chief/gate.sh" | jq -r .hookSpecificOutput.permissionDecision; }
eq "the chief may use cr team" "$(gate Bash "cr team tell a 'it costs \$5; ok'")$(gate Bash 'cr team')$(gate Bash $'cr team start a --dir ~/x \'two\nlines\'')" allowallowallow
n=""; for c in 'ls' 'cr team list; ls' 'cr team list | cat' 'cr team tell a "$(ls)"' 'cr team tell a "`ls`"' 'cr team list > x' $'cr team list\nls' 'cr team list & ls' 'cr team _run a' 'cr team open a' 'cr login' 'X=1 cr team list' 'cr team tell a b\;ls'; do n="$n$(gate Bash "$c") "; done
eq "and nothing else" "$(tr ' ' '\n' <<<"$n" | sort | uniq -c | tr -s ' ')" "$(printf ' 1 \n 13 deny')"
eq "no other tool" "$(gate Read x)" deny
eq "a plain cr is a session, cr chief the chief" "$(: > "$S/calls"; cr </dev/null >/dev/null 2>&1; grep -c settings "$S/calls"; CR_ACCOUNT=me cr chief </dev/null >/dev/null 2>&1; grep -c 'chief/settings.json' "$S/calls")" "$(printf '0\n1')"
(cd "$W" && CMUX_WORKSPACE_ID=w1 CMUX_SURFACE_ID=s1 CMUX_BUNDLE_ID=x TMUX='' cr chief </dev/null >/dev/null 2>&1); has "the chief knows the folder it was opened in" "$(cat "$S/calls")" "in the folder $(cd "$W" && pwd)"
bash -c 'sleep 60; :' "$CR_HOME/chief/settings.json" & P_=$!; echo "$P_" > "$CR_HOME/chief/pid"
printf '#!/bin/bash\necho "$*" >> "$S/cmux"\n' > "$B/cmux"; printf '#!/bin/bash\n' > "$B/open"; chmod +x "$B/cmux" "$B/open"
has "a second cr chief shows the open one" "$(cr chief 2>&1 </dev/null) $(cat "$S/cmux")" "in front now. select-workspace --workspace w1"
rm "$CR_HOME/chief/where"; has "without a terminal it says how to go on" "$(cr chief 2>&1 </dev/null)" "Type cr chief in a terminal"
P="projects/$(cd "$CR_HOME/chief" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')"; mkdir -p "$T/other/$P"; echo '{"t":1}' > "$T/other/$P/$SID.jsonl"
has "one it cannot show is closed there and goes on here" "$(: > "$S/calls"; CR_ACCOUNT=me script -q /dev/null /bin/bash "$R/cr" chief 2>&1 </dev/null)" "the conversation goes on here"
has "with the same conversation, whatever the account" "$(cat "$S/calls")" "<-r> <$SID>"
eq "and is not running any more" "$(ps -p "$P_" -o command= | grep -c settings.json)" 0
wait "$P_" 2>/dev/null; rm -f "$CR_HOME/chief/pid" "$B/cmux" "$B/open"
export CR_HOME="$OLD_HOME"; cp "$T/curl.before" "$B/curl"

printf '#!/bin/sh\ntouch "$S/python-ran"\nexit 1\n' > "$B/python3"; chmod +x "$B/python3"
( . "$R/lib/common.sh"; [[ "$(cr_keychain_service "$(printf '/a/e\314\201')")" == "$(cr_keychain_service "$(printf '/a/\303\251')")" ]] ) && ok "accents are written one way" || bad "accents are written one way"
eq "time left" "$( . "$R/lib/common.sh"; cr_fmt_reset "$(jq -rn 'now + 97230 | todate')"; cr_fmt_reset "$(jq -rn 'now + 3930 + 7200 | todate | sub("Z";".12+02:00")')" )" "1d03h
1h05m"
cr switch nobody >/dev/null 2>&1; [[ ! -e "$S/python-ran" ]] && ok "works without python" || bad "works without python"
rm "$B/python3"

echo
P_=$(wc -c < "$T/pass" | tr -d ' '); F_=$(wc -c < "$T/fail" | tr -d ' ')
echo "== $P_ passed, $F_ failed =="
[[ "$F_" -eq 0 ]]
