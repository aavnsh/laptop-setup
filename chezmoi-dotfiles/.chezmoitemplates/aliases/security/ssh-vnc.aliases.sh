# shellcheck shell=bash
# Copyright (c) 2015-2026 Dotfiles. All rights reserved.
# VNC / Screen Sharing via ssh config aliases
#
# Host inventory lives in the (age-encrypted) ~/.ssh/config. Tag a host as
# VNC-capable with `SetEnv VNC=1` in its Host block; no addresses live here.
[[ -n "${_SSH_VNC_LOADED:-}" ]] && return 0
_SSH_VNC_LOADED=1

# List concrete (non-wildcard) ssh Host aliases tagged with `SetEnv VNC=1`.
vncls() {
  local h
  awk '/^[[:space:]]*Host[[:space:]]/ { for (i = 2; i <= NF; i++) if ($i !~ /[*?!]/) print $i }' \
    "${HOME}/.ssh/config" 2>/dev/null |
    while IFS= read -r h; do
      # Read all of ssh -G's output (no early-exit grep -q): under `pipefail`
      # an early exit SIGPIPEs ssh and fails the pipeline. `command` bypasses
      # the ssh() wrapper, which appends terminal escape sequences.
      if command ssh -G "$h" 2>/dev/null |
        awk 'tolower($1) == "setenv" && $2 == "VNC=1" { f = 1 } END { exit !f }'; then
        printf '%s\n' "$h"
      fi
    done
}

# Open Screen Sharing for an ssh alias; with no argument, pick one via fzf.
vnc() {
  local host="${1:-}" addr
  if [[ -z "$host" ]]; then
    command -v fzf >/dev/null 2>&1 || {
      echo "Usage: vnc <ssh_host>  (see: vncls)" >&2
      return 1
    }
    host="$(vncls | fzf --prompt='vnc> ')"
    [[ -n "$host" ]] || return 0
  fi
  addr="$(command ssh -G "$host" 2>/dev/null | awk '!d && /^hostname / { print $2; d = 1 }')"
  [[ -n "$addr" ]] || {
    echo "vnc: cannot resolve '$host' via ~/.ssh/config" >&2
    return 1
  }
  open "vnc://${addr}?quality=adaptive&numVirtualDisplays=0"
}

if [[ -n "${ZSH_VERSION:-}" ]] && (( ${+functions[compdef]} )); then
  _vnc_complete() { compadd -- "${(@f)$(vncls)}"; }
  compdef _vnc_complete vnc
fi
