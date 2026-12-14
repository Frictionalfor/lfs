# Inator Omarchy-style interactive Bash defaults & prompt
export EDITOR="nvim"
export VISUAL="nvim"
export TERMINAL="foot"
export BROWSER="firefox"

case "$-" in
  *i*) ;;
  *) return 0 2>/dev/null || exit 0 ;;
esac

alias ls='ls --color=auto'
alias ll='ls -lh --color=auto'
alias la='ls -lha --color=auto'
alias ..='cd ..'
alias ...='cd ../..'
alias n='nvim'
alias inv-up='inv update && inv upgrade'
alias inator-theme='lfs-theme'
alias inator-menu='lfs-settings'

__inator_git_branch() {
    command -v git >/dev/null 2>&1 || return 0
    local b
    b="$(git symbolic-ref --short HEAD 2>/dev/null || git rev-parse --short HEAD 2>/dev/null)" || return 0
    [ -n "$b" ] && printf ' (%s)' "$b"
}

PS1='\[\e[38;5;39m\]\u@inator\[\e[0m\] \[\e[38;5;141m\]\w\[\e[38;5;214m\]$(__inator_git_branch)\[\e[0m\] \[\e[38;5;39m\]>\[\e[0m\] '
