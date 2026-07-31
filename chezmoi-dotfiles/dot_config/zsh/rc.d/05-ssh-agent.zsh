echo "--> Loading d.c.z.r.05-ssh"
# YubiKey FIDO2/U2F security key helper
if [[ -x /usr/lib/ssh/ssh-sk-helper ]]; then
  export SSH_SK_HELPER=/usr/lib/ssh/ssh-sk-helper
fi

# Prefer the Bitwarden desktop app's SSH agent when it is installed. The
# socket is created by Bitwarden after enabling "SSH agent" in its settings.
bitwarden_ssh_sock=""
if [[ "$OSTYPE" == darwin* ]]; then
  if [[ -S "$HOME/.bitwarden-ssh-agent.sock" ]]; then
    # Bitwarden direct-download/DMG build when its socket is already running.
    bitwarden_ssh_sock="$HOME/.bitwarden-ssh-agent.sock"
  elif [[ -S "$HOME/Library/Containers/com.bitwarden.desktop/Data/.bitwarden-ssh-agent.sock" ]]; then
    # Bitwarden App Store build.
    bitwarden_ssh_sock="$HOME/Library/Containers/com.bitwarden.desktop/Data/.bitwarden-ssh-agent.sock"
  elif [[ -d "$HOME/Library/Containers/com.bitwarden.desktop" ]]; then
    # App Store build before the socket has been created.
    bitwarden_ssh_sock="$HOME/Library/Containers/com.bitwarden.desktop/Data/.bitwarden-ssh-agent.sock"
  elif [[ -d "/Applications/Bitwarden.app" ]]; then
    # Bitwarden direct-download/DMG build.
    bitwarden_ssh_sock="$HOME/.bitwarden-ssh-agent.sock"
  fi
elif [[ "$OSTYPE" == linux* ]]; then
  if [[ -d "$HOME/.var/app/com.bitwarden.desktop" ]]; then
    # Bitwarden Flatpak build.
    bitwarden_ssh_sock="$HOME/.var/app/com.bitwarden.desktop/data/.bitwarden-ssh-agent.sock"
  elif [[ -d "$HOME/snap/bitwarden" ]]; then
    # Bitwarden Snap build.
    bitwarden_ssh_sock="$HOME/snap/bitwarden/current/.bitwarden-ssh-agent.sock"
  elif command -v bitwarden >/dev/null 2>&1; then
    # Native Linux build.
    bitwarden_ssh_sock="$HOME/.bitwarden-ssh-agent.sock"
  fi
fi

if [[ -n "$bitwarden_ssh_sock" ]]; then
  export SSH_AUTH_SOCK="$bitwarden_ssh_sock"
fi

# SSH agent: auto-start OpenSSH only when Bitwarden is not installed.
if [[ -o interactive ]] && [[ -z "$SSH_AUTH_SOCK" ]]; then
  eval "$(ssh-agent -s)" >/dev/null 2>&1

  # Add default key with timeout guard (2s max) to prevent startup hangs
  if [[ -f ~/.ssh/id_ed25519 ]]; then
    if [[ "$OSTYPE" == darwin* ]]; then
      timeout 2 ssh-add --apple-use-keychain ~/.ssh/id_ed25519 2>/dev/null || true
    else
      timeout 2 ssh-add ~/.ssh/id_ed25519 2>/dev/null || true
    fi
  fi
fi
