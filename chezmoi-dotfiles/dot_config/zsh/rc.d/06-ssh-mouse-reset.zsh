echo "--> Loading d.c.z.r.06-ssh-mouse-reset"
# Some remote TUIs (e.g. tmux/vim over SSH) leave mouse reporting escape
# sequences enabled after the session ends, breaking mouse selection in the
# local terminal. Reset the relevant modes once ssh exits.
ssh() {
  command ssh "$@"
  printf '\e[?1000l\e[?1002l\e[?1003l\e[?1006l'
}
