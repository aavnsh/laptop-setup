echo "--> Loading d.c.z.r.07-work-accounts"
# shellcheck shell=bash
# Work accounts for Claude Code / Codex CLI — separate config dirs so
# credentials stay isolated from the personal accounts while shared
# config (CLAUDE.md/AGENTS.md/skills/settings) is symlinked from
# ~/.claude-work and ~/.codex-work (see dot_claude-work, dot_codex-work).
alias claude-work='CLAUDE_CONFIG_DIR="$HOME/.claude-work" command claude'
alias codex-work='CODEX_HOME="$HOME/.codex-work" codex'
