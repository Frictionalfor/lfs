# Inator Omarchy-style clean interactive Bash prompt
case "$-" in
  *i*) ;;
  *) return 0 2>/dev/null || exit 0 ;;
esac

__inator_git_branch() {
    command -v git >/dev/null 2>&1 || return 0
    local b
    b="$(git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null)" || return 0
    [ -n "$b" ] && printf ' (%s)' "$b"
}

PS1='\[\e[38;5;39m\]\u@inator\[\e[0m\] \[\e[38;5;141m\]\w\[\e[38;5;214m\]$(__inator_git_branch)\[\e[0m\] \[\e[38;5;39m\]>\[\e[0m\] '
