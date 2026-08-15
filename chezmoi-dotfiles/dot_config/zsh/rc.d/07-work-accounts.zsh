echo "--> Loading d.c.z.r.07-work-accounts"
# shellcheck shell=bash
# Work accounts for Claude Code / Codex CLI — separate config dirs so
# credentials stay isolated from the personal accounts.
#
# Claude Code's credential storage is keyed off CLAUDE_CONFIG_DIR itself:
#   - default dir (~/.claude): stored in the macOS Keychain, managed
#     entirely by the `claude` binary itself (read, refresh, write) —
#     nothing for us to do.
#   - any custom CLAUDE_CONFIG_DIR (~/.claude-work): the Keychain is not
#     consulted at all — `claude` reads/refreshes/writes a plain
#     .credentials.json file directly in that dir, again entirely on its
#     own. (Verified: with CLAUDE_CONFIG_DIR set, deleting that file makes
#     it report "Not logged in" even with a valid token sitting in the
#     Keychain — the two storage paths never cross.)
# So both aliases are plain — no swapping, no wrapper functions needed.
alias claude-work='CLAUDE_CONFIG_DIR="$HOME/.claude-work" command claude'
alias codex-work='CODEX_HOME="$HOME/.codex-work" codex'

# Manually re-pull the work credentials file from macmini (e.g. after
# logging in there, or if the local copy expired) — the only place SSH
# is used; everyday claude-work usage never touches the network for auth.
claude-work-refresh-token() {
  local remote_host="macmini"
  local remote_creds='$HOME/.claude/.credentials.json'
  local local_creds="$HOME/.claude-work/.credentials.json"

  local fetched
  fetched="$(ssh -o ConnectTimeout=5 "$remote_host" "cat $remote_creds" 2>/dev/null)"
  if [[ -z "$fetched" ]]; then
    echo "claude-work-refresh-token: could not fetch credentials from ${remote_host}" >&2
    return 1
  fi

  (
    umask 077
    print -r -- "$fetched" > "$local_creds"
  )
  chmod 600 "$local_creds"
  echo "claude-work-refresh-token: refreshed ${local_creds} from ${remote_host}"
}

# `bw unlock` always requires the master password (there's no passkey/SSO
# shortcut for it — login and unlock are separate gates in the CLI). This
# just avoids re-typing it for every `dot secrets` call: unlock once per
# terminal session and export BW_SESSION so subsequent bw/dot-secrets
# calls in that shell reuse it. Session is memory-only (not cached to
# disk) — it dies with the shell.
bw-unlock() {
  if [[ -n "${BW_SESSION:-}" ]] && bw unlock --check --session "$BW_SESSION" >/dev/null 2>&1; then
    echo "bw-unlock: already unlocked"
    return 0
  fi
  local session
  session="$(bw unlock --raw)" || return 1
  export BW_SESSION="$session"
  echo "bw-unlock: BW_SESSION exported for this shell"
}

# The github MCP server config in ~/.claude.json expects GITHUB_MCP_TOKEN
# in the environment (Authorization: Bearer ${GITHUB_MCP_TOKEN}). Token is
# stored in Bitwarden (`dot secrets set/get GITHUB_MCP_TOKEN`, see
# scripts/lib/secrets_provider.sh) rather than exported on every shell
# startup, so this stays a deliberate, on-demand call — run `bw-unlock`
# once per terminal session (or let this prompt for the master password
# inline) before launching claude with the github MCP server.
github-mcp-token-load() {
  if [[ -n "${GITHUB_MCP_TOKEN:-}" ]]; then
    echo "github-mcp-token-load: GITHUB_MCP_TOKEN already set"
    return 0
  fi
  local token
  token="$(DOTFILES_SECRETS_PROVIDER=bitwarden dot secrets get GITHUB_MCP_TOKEN --raw)" || return 1
  export GITHUB_MCP_TOKEN="$token"
  echo "github-mcp-token-load: GITHUB_MCP_TOKEN exported"
}
