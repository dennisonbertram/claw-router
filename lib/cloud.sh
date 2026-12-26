# shellcheck shell=bash
# cloud.sh — sandboxes in the cloud: the providers Cloudy Cloud uses, and what
# runs there. Reads only; keys stay with the tools that own them.

# None of them may hold up the others: no answer in 20 seconds is no answer.
cr_cloud_ask() { perl -e 'alarm 20; exec @ARGV or exit 127' "$@" </dev/null; }

# {installed, providers: [{name, problems}], sandboxes: [{id, name, provider,
#  state, running, startedAt}], errors: [text]}; running ones first.
cr_cloud_json() {
  local tmp f rc=0
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/cr-cloud.XXXXXX")" || cr_die "could not create a temporary folder"
  if ! command -v cloudycloud >/dev/null 2>&1; then
    rm -rf "$tmp"; echo '{"installed":false,"providers":[],"sandboxes":[],"errors":[]}'; return
  fi
  cr_cloud_ask cloudycloud providers --json > "$tmp/providers" 2>/dev/null
  cr_cloud_ask cloudycloud ls --json > "$tmp/ours" 2> "$tmp/said" &
  # Cloudy Cloud lists only what it started; Instabox itself knows the others.
  if command -v instabox >/dev/null 2>&1 && ! jq -e 'any(.providers[]; .name == "instabox") | not' "$tmp/providers" >/dev/null 2>&1; then
    cr_cloud_ask instabox ls --json > "$tmp/instabox" 2>/dev/null &
  else echo '[]' > "$tmp/instabox"; fi
  wait
  for f in providers ours instabox; do jq -e . "$tmp/$f" >/dev/null 2>&1 || echo null > "$tmp/$f"; done
  # A provider without an answer is named only in what it says beside the list.
  jq -n --rawfile said "$tmp/said" --slurpfile p "$tmp/providers" --slurpfile o "$tmp/ours" --slurpfile i "$tmp/instabox" '
    ($p[0].providers // []) as $providers
    | def time: if type == "number" then . / 1000 | floor | todate elif type == "string" then sub("[.][0-9]+"; "") else null end;
      [($o[0] // [])[] | {id, name, provider, state: (if .status == "running" or .status == "starting" then .status else .state end),
        startedAt: (.startedAt | time)}] as $ours
    | [($i[0] // [])[] | select(.id as $id | any($ours[]; .id == $id) | not)
        | {id, name: (.name // .id), provider: "instabox", state, startedAt: ((.runStartedAt // .createdAt) | time)}] as $others
    | {installed: true,
       providers: [$providers[] | {name, problems: [.problems[]?.problem]}],
       sandboxes: ($ours + $others | map(.state |= (. // "unknown") | .running = (.state | IN("running","creating","starting","resuming")))
         | sort_by((.running | not), .provider, .name)),
       errors: [if $p[0] == null then "Could not read the providers." else empty end,
                if $o[0] == null then "Could not read the sandboxes of Cloudy Cloud." elif ($said | test("[^[:space:]]")) then "Not every provider answered, so sandboxes may be missing." else empty end,
                if $i[0] == null then "Could not read the other sandboxes on Instabox." else empty end]}' || rc=$?
  rm -rf "$tmp"
  return "$rc"
}

cr_cmd_cloud() {
  local c; c="$(cr_cloud_json)" || cr_die "could not read the cloud sandboxes"
  case "${1:-}" in
    --json) printf '%s\n' "$c"; return ;;
    "") ;;
    *) cr_die "usage: cr cloud [--json]" ;;
  esac
  jq -e .installed <<<"$c" >/dev/null || cr_die "Cloudy Cloud is not installed. Get it at https://cloudycloud.tech"
  jq -r '"Providers",
    (.providers[] | "  \(.name)\(if .problems == [] then "" else "  needs attention: " + (.problems | join("; ")) end)"),
    "Running sandboxes",
    (if any(.sandboxes[]; .running) then .sandboxes[] | select(.running) | "  \(.name)  \(.provider)  \(.state)" else "  none" end),
    ([.sandboxes[] | select(.running | not)] | group_by(.state) | if . == [] then empty else "Not running: " + (map("\(length) \(.[0].state)") | join(", ")) end),
    .errors[]' <<<"$c"
}
