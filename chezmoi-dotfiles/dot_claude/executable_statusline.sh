#!/usr/bin/env bash
# Claude Code status line:
#   branch* │ model effort │ ctx % │ 5h % ↻ countdown @ time │ 7d % (>50) │ $cost dur │ session
# Reads session JSON on stdin. Missing fields are skipped, never fatal.
set -euo pipefail

input=$(cat)
jqr() { jq -r "$1 // empty" <<<"$input" 2>/dev/null || true; }

dim=$'\e[2m'; rst=$'\e[0m'
color_pct() { # green <50, yellow <80, red otherwise
  local p=${1%.*} c=$'\e[32m'
  ((p >= 80)) && c=$'\e[31m' || { ((p >= 50)) && c=$'\e[33m'; }
  printf '%s%s%%%s' "$c" "$1" "$rst"
}
clock() { # epoch -> "8:05 pm"
  local t; t=$(date -r "$1" +"%I:%M %p" | tr '[:upper:]' '[:lower:]')
  printf '%s' "${t#0}"
}
countdown() { # epoch -> "2h05m" / "45m" / "3d4h"
  local s=$(($1 - $(date +%s))) d h m
  ((s < 0)) && s=0
  d=$((s / 86400)); h=$((s % 86400 / 3600)); m=$((s % 3600 / 60))
  if ((d > 0)); then printf '%dd%dh' "$d" "$h"
  elif ((h > 0)); then printf '%dh%02dm' "$h" "$m"
  else printf '%dm' "$m"; fi
}
pct() { printf '%.0f' "$1"; }

parts=()

# git branch + dirty marker
cwd=$(jqr '.workspace.current_dir // .cwd')
if [[ -n $cwd ]] && branch=$(git -C "$cwd" symbolic-ref --short HEAD 2>/dev/null \
  || git -C "$cwd" rev-parse --short HEAD 2>/dev/null); then
  dirty=""
  [[ -n $(git -C "$cwd" status --porcelain --untracked-files=normal 2>/dev/null | head -1) ]] && dirty=$'\e[33m*\e[0m'
  ((${#branch} > 24)) && branch="${branch:0:23}…"
  parts+=(" ${branch}${dirty}")
fi

# model + effort
model=$(jqr '.model.display_name')
if [[ -n $model ]]; then
  effort=$(jqr '.effort.level // .effort // .model.effort // .reasoning_effort')
  effort=$(tr '[:upper:]' '[:lower:]' <<<"$effort")
  case $effort in
    low) effort=Low ;; medium | med) effort=Med ;; high) effort=High ;;
    xhigh) effort=XHigh ;; max) effort=Max ;; *) ;;
  esac
  parts+=("${model}${effort:+ $effort}")
fi

# context window
ctx=$(jqr '.context_window.used_percentage')
[[ -n $ctx ]] && parts+=("ctx $(color_pct "$(pct "$ctx")")")

# prompt cache: warm + hit ratio. Also treat as cold if expires_at has passed
# (the script only re-runs on events, so a stored warm=true can go stale).
warm=$(jq -r '.prompt_cache.warm | select(. != null)' <<<"$input" 2>/dev/null || true)
if [[ -n $warm ]]; then
  exp=$(jqr '.prompt_cache.expires_at')
  [[ -n $exp && $(date +%s) -ge ${exp%.*} ]] && warm=false
  if [[ $warm == true ]]; then
    hr=$(jqr '.prompt_cache.hit_ratio')
    seg="cache"
    if [[ -n $hr ]]; then
      p=$(pct "$(awk -v r="$hr" 'BEGIN{printf "%.0f", r*100}')")
      # inverted scale: high hit ratio is good
      c=$'\e[32m'; ((p < 80)) && c=$'\e[33m'; ((p < 50)) && c=$'\e[31m'
      seg+=" ${c}${p}%${rst}"
    fi
    parts+=("$seg")
  else
    parts+=("cache "$'\e[31m'"cold${rst}")
  fi
fi

# 5h rate limit: % ↻ countdown @ clock
rl=$(jqr '.rate_limits.five_hour.used_percentage')
if [[ -n $rl ]]; then
  seg="5h $(color_pct "$(pct "$rl")")"
  reset=$(jqr '.rate_limits.five_hour.resets_at')
  [[ -n $reset ]] && seg+=" ${dim}↻ $(countdown "${reset%.*}") @ $(clock "${reset%.*}")${rst}"
  parts+=("$seg")
fi

# weekly limit, only when above 50%
wk=$(jqr '.rate_limits.seven_day.used_percentage')
if [[ -n $wk ]] && (($(pct "$wk") > 50)); then
  seg="7d $(color_pct "$(pct "$wk")")"
  wreset=$(jqr '.rate_limits.seven_day.resets_at')
  [[ -n $wreset ]] && seg+=" ${dim}↻ $(countdown "${wreset%.*}")${rst}"
  parts+=("$seg")
fi

# cost + duration
cost=$(jqr '.cost.total_cost_usd')
dur_ms=$(jqr '.cost.total_duration_ms')
if [[ -n $cost || -n $dur_ms ]]; then
  seg=""
  [[ -n $cost ]] && seg+=$(printf '$%.2f' "$cost")
  if [[ -n $dur_ms ]]; then
    s=$((${dur_ms%.*} / 1000))
    if ((s >= 3600)); then d=$(printf '%dh%02dm' $((s / 3600)) $((s % 3600 / 60)))
    else d=$(printf '%dm' $((s / 60))); fi
    seg+="${seg:+ }${d}"
  fi
  parts+=("$seg")
fi

# session id (short)
sid=$(jqr '.session_id')
[[ -n $sid ]] && parts+=("${dim}${sid:0:8}${rst}")

sep=" ${dim}│${rst} "
out=""
for p in ${parts[@]+"${parts[@]}"}; do out+="${out:+$sep}$p"; done
printf '%s\n' "$out"
