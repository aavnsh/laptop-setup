# shellcheck shell=bash
# Copyright (c) 2015-2026 Dotfiles. All rights reserved.
# aliasall [pattern] — list every alias/function defined in the generated
# eager (90) and lazy (91) layers, without sourcing them. `alias` only shows
# what has already been loaded; this works from the first prompt.
[[ -n "${_ALIASALL_LOADED:-}" ]] && return 0
_ALIASALL_LOADED=1

aliasall() {
  local dir="${HOME}/.config/shell" pat="${1:-}" label file
  for label in eager:90-ux-aliases.sh lazy:91-ux-aliases-lazy.sh; do
    file="${dir}/${label#*:}"
    [ -r "$file" ] || continue
    awk -v pat="$pat" -v src="${label%%:*}" '
      {
        line = $0
        sub(/^[ \t]+/, "", line)
        if (match(line, /^alias [^=[:space:]]+=/)) {
          name = substr(line, 7, RLENGTH - 7); kind = "alias"; line = substr(line, 7)
        } else if (match(line, /^[A-Za-z_][A-Za-z0-9_-]*\(\)/)) {
          name = substr(line, 1, RLENGTH - 2); kind = "func"
        } else next
        if (pat == "" || name ~ pat) printf "%-5s %-5s %s\n", src, kind, line
      }
    ' "$file"
  done
}
