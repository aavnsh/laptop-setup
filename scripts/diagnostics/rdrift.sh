#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Sebastien Rousseau
# =============================================================================
# rdrift.sh — Reverse drift: deployed files edited by hand.
#
# `chezmoi status` prints "XY path". X compares what chezmoi last wrote with
# the file on disk; Y compares the file on disk with the target chezmoi would
# write. So:
#
#   X set, Y set    edited here AND `chezmoi apply` would change it: the apply
#                   silently DISCARDS the local edit. This is the dangerous
#                   case (e.g. `zed ~/.ssh/config` instead of `chezmoi edit`).
#   X set, Y blank  edited here, but already equal to the target. Harmless.
#
# Usage: rdrift.sh [--diff] [target ...]
#   --diff   also show `chezmoi diff` for each at-risk file (an encrypted file
#            is shown decrypted; mind your terminal scrollback)
#
# Exit: 0 nothing at risk; 1 at least one edit would be overwritten;
#       2 chezmoi missing or `chezmoi status` failed.
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/dot/ui.sh
# shellcheck disable=SC1091
source "$SCRIPT_DIR/../../lib/dot/ui.sh"
ui_init

SHOW_DIFF=0
targets=()
for arg in "$@"; do
  case "$arg" in
    --diff) SHOW_DIFF=1 ;;
    -h | --help)
      sed -n '2,/^# ====.*$/{/^# Usage/,/^# Exit/p}' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) targets+=("$arg") ;;
  esac
done

if ! command -v chezmoi >/dev/null 2>&1; then
  ui_err "rdrift" "chezmoi not found"
  exit 2
fi

status_out=""
if ! status_out="$(chezmoi status ${targets[@]+"${targets[@]}"} 2>&1)"; then
  ui_err "rdrift" "chezmoi status failed: ${status_out%%$'\n'*}"
  exit 2
fi

at_risk=()
edited_ok=()
while IFS= read -r line; do
  [[ ${#line} -ge 4 ]] || continue
  x="${line:0:1}"
  y="${line:1:1}"
  path="${line:3}"
  [[ "$x" == " " ]] && continue
  if [[ "$y" != " " ]]; then
    at_risk+=("$path")
  else
    edited_ok+=("$path")
  fi
done <<<"$status_out"

if [[ ${#edited_ok[@]} -gt 0 ]]; then
  ui_info "Edited here, already matches source" "${#edited_ok[@]} file(s)"
  for p in "${edited_ok[@]}"; do printf '    ~/%s\n' "$p"; done
fi

if [[ ${#at_risk[@]} -eq 0 ]]; then
  ui_ok "Reverse drift" "no local edits at risk"
  exit 0
fi

ui_err "Reverse drift" "${#at_risk[@]} local edit(s) would be OVERWRITTEN by chezmoi apply"
for p in "${at_risk[@]}"; do printf '    ~/%s\n' "$p"; done
printf '\n'
printf '  Keep the edit     chezmoi re-add ~/<path>      (templates: edit the source instead)\n'
printf '  Review the change chezmoi diff ~/<path>\n'
printf '  Discard the edit  chezmoi apply --force ~/<path>\n'

if [[ "$SHOW_DIFF" == "1" ]]; then
  for p in "${at_risk[@]}"; do
    printf '\n--- ~/%s ---\n' "$p"
    chezmoi diff "$HOME/$p" || true
  done
fi
exit 1
