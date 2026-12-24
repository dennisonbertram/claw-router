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

# Claude accounts that store conversations (everything except backends).
cr_session_accounts() {
  cr_config_read | jq -r '.accounts[]
    | select((.provider // "claude") == "claude")
    | select((.kind // "subscription") != "backend") | .name'
}

# The directory an account keeps its conversations under.
cr_session_base() {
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

# Portable mtime in epoch seconds.
cr_mtime() {
  stat -f %m "$1" 2>/dev/null || stat -c %Y "$1" 2>/dev/null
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
  # Never replace a real transcript at the target; only a stale symlink.
  [[ -f "$tgt_file" && ! -L "$tgt_file" ]] && return 0

  mkdir -p "$tgt_dir" && ln -sfn "$src_file" "$tgt_file" || return 1
  local src_sub="${src_file%.jsonl}" tgt_sub="${tgt_dir}/${sid}"
  if [[ -d "$src_sub" && ! -L "$src_sub" && ( -L "$tgt_sub" || ! -e "$tgt_sub" ) ]]; then
    ln -sfn "$src_sub" "$tgt_sub"
  fi
  return 0
}

# Move an account's own conversations (and per-project memory) into ~/.claude,
# leave links behind, and re-point links other accounts hold. Nothing is ever
# overwritten: an item that already exists in ~/.claude stays where it is.
# Sets CR_MOVED (count) and CR_KEPT (paths, one per line).
cr_move_sessions_home() {
  local dir="$1" e proj item dst name link
  CR_MOVED=0; CR_KEPT=""
  [[ -n "$dir" && -d "$dir/projects" ]] || return 0
  for e in "$dir"/projects/*/*; do
    [[ -e "$e" && ! -L "$e" ]] || continue
    proj="$(basename "$(dirname "$e")")"; item="$(basename "$e")"
    dst="${CR_CLAUDE_HOME}/projects/${proj}/${item}"
    if [[ -L "$dst" && "$dst" -ef "$e" ]]; then
      rm -f "$dst"                       # our own link back to this very item
    elif [[ -e "$dst" || -L "$dst" ]]; then
      CR_KEPT="${CR_KEPT}${e}"$'\n'; continue
    fi
    if ! { mkdir -p "$(dirname "$dst")" && mv "$e" "$dst"; }; then
      CR_KEPT="${CR_KEPT}${e}"$'\n'; continue
    fi
    ln -s "$dst" "$e" || true
    CR_MOVED=$(( CR_MOVED + 1 ))
    while IFS= read -r name; do
      link="$(cr_session_base "$name")/projects/${proj}/${item}"
      if [[ -L "$link" && "$(readlink "$link")" == "$e" ]]; then ln -sfn "$dst" "$link"; fi
    done < <(cr_session_accounts)
  done
}

# --- Codex ----------------------------------------------------------------
# Codex ties a conversation to the account that created it, so it is never
# linked elsewhere: a resume goes to the account that has it.

cr_codex_rollouts() {  # <codex home>
  local d
  for d in "$1/sessions" "$1/archived_sessions"; do
    [[ -d "$d" ]] && find "$d" -type f -name 'rollout-*.jsonl' 2>/dev/null
  done
  return 0
}

# Echo the Codex account that should run these arguments, when they resume or
# fork a conversation. Nonzero when they do not, or no account has it.
cr_codex_resume_account() {
  local a first="" resuming=0 sid="" uuid='^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$'
  for a in "$@"; do
    [[ "$a" == "--" ]] && break
    case "$a" in
      resume|fork) [[ -z "$first" || "$first" == exec || "$first" == e ]] && resuming=1 ;;
    esac
    [[ -z "$first" && "$a" != -* ]] && first="$a"
    (( resuming )) && [[ "$a" =~ $uuid ]] && { sid="$a"; break; }
  done
  (( resuming )) || return 1

  local name home f line stamp best="" best_name="" cwd
  cwd="$(pwd -P)"
  while IFS= read -r name; do
    [[ -z "$name" ]] && continue
    home="$(cr_account_dir "$name" 2>/dev/null || true)"; home="${home:-$HOME/.codex}"
    if [[ -n "$sid" ]]; then
      f="$(cr_codex_rollouts "$home" | grep -F -- "-${sid}.jsonl" | head -1 || true)"
      [[ -n "$f" ]] && { printf '%s' "$name"; return 0; }
      continue
    fi
    # ponytail: newest by start time among the last 200; resumed-later sessions
    # are not re-sorted. Ask Codex's thread list if that ever matters.
    while IFS= read -r f; do
      IFS= read -r line < "$f" || true
      [[ "$line" == *"\"cwd\":\"${cwd}\""* ]] || continue
      stamp="$(basename "$f")"
      [[ "$stamp" > "$best" ]] && { best="$stamp"; best_name="$name"; }
      break
    done < <(cr_codex_rollouts "$home" | awk -F/ '{print $NF "\t" $0}' | sort -r | awk -F'\t' 'NR<=200{print $2}')
  done < <(if [[ -n "$sid" ]]; then cr_config_read | jq -r '.accounts[] | select(.provider == "codex") | .name'
           else cr_enabled_accounts codex; fi)   # "the latest" never means an explicit-only account
  [[ -n "$best_name" ]] || return 1
  printf '%s' "$best_name"
}
