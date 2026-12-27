#!/usr/bin/env bash
# sessions.sh — find, share and move conversations between accounts.
# Requires common.sh. Bash 3.2 compatible.

# Detect a resume/continue invocation. Echoes the kind on stdout:
# "resume <session-id>" | "resume" | "continue". Nonzero when it is neither.
cr_args_resume_kind() {
  while (($#)); do
    case "$1" in
      --) return 1 ;;
      --continue|-c) printf 'continue'; return 0 ;;
      --resume|-r)
        # The session id, if present, is the next argument.
        if [[ -n "${2:-}" && "$2" != -* ]]; then printf 'resume %s' "$2"
        else printf 'resume'; fi
        return 0 ;;
      --resume=*) printf 'resume %s' "${1#--resume=}"; return 0 ;;
    esac
    shift
  done
  return 1
}

# Claude accounts that store conversations (everything except backends). When
# ~/.claude is not registered it is listed by its path (never a valid account
# name), because conversations of removed accounts live there. So are the other
# folders of an account that open sessions use.
cr_session_accounts() {
  cr_config_read | jq -r '[.accounts[]
    | select((.provider // "claude") == "claude")
    | select((.kind // "subscription") != "backend")]
    | .[].name, .[].spareDirs[]?, (if any(.[]; .configDir == null) then empty else "~/.claude" end)'
}

# The directory an account keeps its conversations under.
cr_session_base() {
  case "$1" in /*) printf '%s' "$1"; return ;; esac
  local dir; dir="$(cr_account_dir "$1" 2>/dev/null || true)"
  printf '%s' "${dir:-$CR_CLAUDE_HOME}"
}

# Echo the account that OWNS a session, i.e. holds the real transcript. A
# symlinked copy is not ownership, so we never chase our own links.
cr_account_owning_session() {
  local sid="$1" name base f
  [[ -z "$sid" || "$sid" == */* ]] && return 1
  while IFS= read -r name; do
    [[ -z "$name" ]] && continue
    base="$(cr_session_base "$name")"
    for f in "${base}"/projects/*/"${sid}".jsonl; do
      if [[ -f "$f" && ! -L "$f" ]]; then printf '%s' "$name"; return 0; fi
    done
  done < <(cr_session_accounts)
  return 1
}

# The current directory the way Claude names it under projects/.
cr_munged_cwd() {
  pwd -P | LC_ALL=C sed 's/[^A-Za-z0-9]/-/g'
}

# Echo "account<TAB>session-id" of the newest conversation in this folder.
cr_latest_session() {
  local munged name base f newest="" owner=""
  munged="$(cr_munged_cwd)"
  while IFS= read -r name; do
    [[ -z "$name" ]] && continue
    base="$(cr_session_base "$name")"
    for f in "${base}/projects/${munged}"/*.jsonl; do
      [[ -f "$f" && ! -L "$f" ]] || continue
      if [[ -z "$newest" || "$f" -nt "$newest" ]]; then newest="$f"; owner="$name"; fi
    done
  done < <(cr_session_accounts)
  [[ -n "$newest" ]] || return 1
  printf '%s\t%s' "$owner" "$(basename "$newest" .jsonl)"
}

# Symlink a session (transcript + subagents dir) from its owner into another
# account, so the target can resume it. Returns 1 if nobody owns the session,
# 2 if the target already does.
cr_link_session() {
  local sid="$1" target="$2" owner
  owner="$(cr_account_owning_session "$sid" || true)"
  [[ -z "$owner" ]] && return 1
  [[ "$owner" == "$target" ]] && return 2

  local src_base src_file="" f
  src_base="$(cr_session_base "$owner")"
  for f in "${src_base}"/projects/*/"${sid}".jsonl; do
    [[ -f "$f" && ! -L "$f" ]] && { src_file="$f"; break; }
  done
  [[ -n "$src_file" ]] || return 1

  local tgt_dir tgt_file
  tgt_dir="$(cr_session_base "$target")/projects/$(basename "$(dirname "$src_file")")"
  tgt_file="${tgt_dir}/${sid}.jsonl"
  # Never replace a real transcript at the target; only a stale symlink. Under
  # the lock, because a removal may be moving the transcript there right now.
  mkdir -p "$tgt_dir" 2>/dev/null || return 1
  cr_config_lock_acquire
  if [[ -f "$tgt_file" && ! -L "$tgt_file" ]]; then cr_config_lock_release; return 0; fi
  if [[ ! -f "$src_file" ]] || ! ln -sfn "$src_file" "$tgt_file"; then cr_config_lock_release; return 1; fi
  local src_sub="${src_file%.jsonl}" tgt_sub="${tgt_dir}/${sid}"
  if [[ -d "$src_sub" && ! -L "$src_sub" && ( -L "$tgt_sub" || ! -e "$tgt_sub" ) ]]; then
    ln -sfn "$src_sub" "$tgt_sub"
  fi
  cr_config_lock_release
  return 0
}

# Move an account's own conversations (and per-project memory) into ~/.claude,
# leave links behind, and re-point links other accounts hold. Nothing is ever
# overwritten: an item that already exists in ~/.claude stays where it is.
# Sets CR_MOVED (count) and CR_KEPT (paths, one per line). Each check-and-move
# holds the config lock, so two removals cannot claim the same destination.
cr_move_sessions_home() {
  local dir="$1" e proj item dst name link
  CR_MOVED=0; CR_KEPT=""
  [[ -n "$dir" && -d "$dir/projects" ]] || return 0
  for e in "$dir"/projects/*/*; do
    [[ -e "$e" && ! -L "$e" ]] || continue
    proj="$(basename "$(dirname "$e")")"; item="$(basename "$e")"
    dst="${CR_CLAUDE_HOME}/projects/${proj}/${item}"
    cr_config_lock_acquire
    if [[ -L "$dst" && "$dst" -ef "$e" ]]; then
      rm -f "$dst"                       # our own link back to this very item
    elif [[ -e "$dst" || -L "$dst" ]]; then
      cr_config_lock_release
      CR_KEPT="${CR_KEPT}${e}"$'\n'; continue
    fi
    if ! { mkdir -p "$(dirname "$dst")" && mv "$e" "$dst"; }; then
      cr_config_lock_release
      CR_KEPT="${CR_KEPT}${e}"$'\n'; continue
    fi
    cr_config_lock_release
    ln -s "$dst" "$e" || true
    CR_MOVED=$(( CR_MOVED + 1 ))
    while IFS= read -r name; do
      link="$(cr_session_base "$name")/projects/${proj}/${item}"
      if [[ -L "$link" && "$(readlink "$link")" == "$e" ]]; then ln -sfn "$dst" "$link"; fi
    done < <(cr_session_accounts)
  done
}

# --- Codex ----------------------------------------------------------------
# A conversation is one file in the folder of the account that started it. It
# stays there; another account that continues it gets a link to that file.

cr_codex_rollouts() {  # <codex home>
  local d
  for d in "$1/sessions" "$1/archived_sessions"; do
    [[ -d "$d" ]] && find "$d" -type f -name 'rollout-*.jsonl' 2>/dev/null
  done
  return 0
}

# "mtime path" of every rollout, latest first.
cr_codex_by_use() {
  local -a fmt; fmt=(-f '%m %N')
  stat -c %Y / >/dev/null 2>&1 && fmt=(-c '%Y %n')
  find "$1" -type f -name 'rollout-*.jsonl' -exec stat "${fmt[@]}" {} + 2>/dev/null | sort -rn
}

# Which conversation these Codex arguments resume or fork, as "account, session
# id, place of the command in the arguments, how": by id, the last one, or picked
# from a list (then it is the latest). Tabs between. Nonzero when they do not, or
# no account has it.
cr_codex_resume_account() {
  local a prev="" first="" resuming=0 n=0 how=pick sid="" cwd uuid='^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'
  cwd="$(pwd -P)"
  for a in "$@"; do
    n=$((n+1))
    [[ "$a" == "--" ]] && break
    # Skip the value of an option written before the command, e.g. `-p work resume`.
    case "$prev" in
      -C|--cd) cwd="$(cd "$a" 2>/dev/null && pwd -P || printf '%s' "$a")"; prev=""; continue ;;
      -c|--config|--enable|--disable|--remote|--remote-auth-token-env|--env|-i|--image|-m|--model|--local-provider|\
      -p|--profile|-s|--sandbox|--add-dir|-a|--ask-for-approval|--web-search|--approvals-reviewer|--service-tier|\
      --reasoning-summary|--verbosity|--effort|--thread-source|--cyber-access-program|--output-schema|--color|\
      -o|--output-last-message) prev=""; continue ;;
    esac
    prev="$a"
    case "$a" in
      resume|fork) (( ! resuming )) && [[ -z "$first" || "$first" == exec || "$first" == e ]] && resuming=$n ;;
      --cd=*|-C?*) a="${a#--cd=}"; a="${a#-C}"; cwd="$(cd "$a" 2>/dev/null && pwd -P || printf '%s' "$a")"; continue ;;
      --last) (( ! resuming )) || how=last ;;
    esac
    [[ -z "$first" && "$a" != -* ]] && first="$a"
    (( resuming )) && [[ "$a" =~ $uuid ]] && { sid="$a"; how=id; break; }
  done
  (( resuming )) || return 1

  local name home f line stamp best=0 best_name="" best_sid=""
  while IFS= read -r name; do
    [[ -z "$name" ]] && continue
    home="$(cr_account_dir "$name" 2>/dev/null || true)"; home="${home:-$HOME/.codex}"
    if [[ -n "$sid" ]]; then
      f="$(cr_codex_rollouts "$home" | grep -F -- "-${sid}.jsonl" | head -1 || true)"
      [[ -n "$f" ]] && { printf '%s\t%s\t%s\t%s' "$name" "$sid" "$resuming" "$how"; return 0; }
      continue
    fi
    # Most recently used first, archived ones left out, as Codex does.
    while IFS=' ' read -r stamp f; do
      [[ -f "$f" ]] || continue
      IFS= read -r line < "$f" || true
      [[ "$line" == *"\"cwd\":\"${cwd}\""* && "$line" != *'"thread_source":"subagent"'* && "$line" != *'"source":{"subagent"'* ]] || continue
      if (( stamp > best )); then best="$stamp"; best_name="$name"; best_sid="$(basename "$f" .jsonl)"; fi
      break
    done < <([[ -d "$home/sessions" ]] && cr_codex_by_use "$home/sessions")
  done < <(if [[ -n "$sid" ]]; then cr_config_read | jq -r '.accounts[] | select(.provider == "codex") | .name'
           else cr_enabled_accounts codex; fi)   # "the latest" never means an explicit-only account
  [[ -n "$best_name" ]] || return 1
  printf '%s\t%s\t%s\t%s' "$best_name" "${best_sid: -36}" "$resuming" "$how"
}

# Let another account continue a conversation, through a link at the same place
# in its own folder. Nothing that is already there is replaced.
cr_codex_link_file() {  # <conversation file> <account>
  local to t
  [[ -f "$1" && "$1" == */sessions/* ]] && cr_account_exists "$2" || return 1
  to="$(cr_account_dir "$2")" || return 1
  t="${to:-$HOME/.codex}/sessions/${1##*/sessions/}"
  [[ ! "$t" -ef "$1" ]] || return 0
  [[ ! -e "$t" ]] || return 1
  mkdir -p "$(dirname "$t")" && ln -sfn "$1" "$t"
}

cr_codex_link_session() {  # <session id> <owner> <account>
  local from f
  from="$(cr_account_dir "$2")" || return 1
  f="$(cr_codex_rollouts "${from:-$HOME/.codex}" | grep -F -- "-$1.jsonl" | head -1 || true)"
  # It can be a link itself. An archived one is not shared.
  [[ -n "$f" ]] && f="$(cd -P "$(dirname "$f")" && readlink "${f##*/}" || printf '%s' "$f")" && cr_codex_link_file "$f" "$3"
}
