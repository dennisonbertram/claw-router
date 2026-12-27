#!/bin/bash
# PreToolUse hook of the chief: it may run one plain `cr team …` command and
# ask questions, nothing else. A word is bare, '…', or "…" without $ ` \ !.
in="$(cat)"
if [[ "$(jq -r .tool_name <<<"$in")" == AskUserQuestion ]]; then exit 0; fi
if [[ "$(jq -r .tool_name <<<"$in")" == Bash ]] && CMD="$(jq -r '.tool_input.command // empty' <<<"$in")" perl -e '
  my $w = qr/(?:[A-Za-z0-9_.\/:=@~+,%-]+|\x27[^\x27]*\x27|"[^"\$`\\!]*")+/;
  my $v = qr/(?:list|start|tell|news|report|ask|wait|stop|remove|sessions|folders)/;
  exit($ENV{CMD} =~ /\A\s*cr team(?:[ \t]+$v(?:[ \t]+$w)*)?\s*\z/ ? 0 : 1)'; then
  d=allow; r="a cr team command"
else
  d=deny; r="You are the chief: you can only run one plain 'cr team' command at a time (no pipes, no \$, no backslashes; put text in single quotes). Give other work to a project agent."
fi
jq -nc --arg d "$d" --arg r "$r" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}'
