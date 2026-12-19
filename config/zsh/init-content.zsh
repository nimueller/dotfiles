autoload -Uz add-zsh-hook

export EDITOR=nvim

# zsh-autosuggestions wraps every widget at the first prompt, about 0.8 ms
# each. The vi widgets are only used in vi mode, which isn't on; of those
# bound in the emacs keymap, only vi-join (Ctrl+X Ctrl+J) changes the line,
# whose suggestion then updates at the next key instead.
ZSH_AUTOSUGGEST_IGNORE_WIDGETS+=('vi-*')

# Ctrl+F: cd into a directory below this one, picked with fzf. fd leaves out
# .git and what .gitignore lists, like Alt+C (fzf.zsh).
function fzd() {
    local selection
    selection=$(fd --type directory --hidden --exclude .git | fzf +m --preview "lsd -lah --color=always {}")

    if [ -n "$selection" ]; then
        cd "$selection" || return 1
        zle reset-prompt
    fi
}

# kitty notifies when a long command finishes (notify_on_cmd_finish)
alias install="yay -Slq | fzf --multi --preview 'yay -Si {1}' | xargs -ro yay -S"
alias uninstall="yay -Qq | fzf --multi --preview 'yay -Qi {1}' | xargs -ro yay -Rns"
alias cat='bat'
alias ls='lsd'
alias la='lsd -lah'
alias fzf='fzf --reverse'
alias upgrade="yay -Syu ; reboot-check"
# Into the trash (~/.local/share/Trash, the file manager's too) instead of
# gone for good: trash-list shows it, trash-restore brings it back
alias del='trash-put'

# The ssh kitten only works in a shell of a local kitty window. TERM alone
# isn't enough: ssh carries xterm-kitty to the remote host, where these
# dotfiles would alias ssh to a kitten that refuses to run, so a second hop
# from there failed. KITTY_WINDOW_ID marks a kitty window, and SSH_CONNECTION
# a shell on the far side of ssh, which uses plain ssh for further hops.
if command -v kitten >/dev/null 2>&1 && [ -n "$KITTY_WINDOW_ID" ] && [ -z "$SSH_CONNECTION" ]; then
    alias ssh="kitten ssh"
fi

zle -N fzd
bindkey '^F' fzd

# fzf-tab: Tab shows the completions in fzf. Its own menu instead of zsh's
# (oh-my-zsh sets `menu select` with this pattern, which a plain
# ':completion:*' wouldn't override), groups named in brackets so the
# previews below can tell them apart, < and > switch between groups.
zstyle ':completion:*:*:*:*:*' menu no
zstyle ':completion:*:descriptions' format '[%d]'
zstyle ':completion:*' list-colors ${(s.:.)LS_COLORS}
zstyle ':completion:*:git-checkout:*' sort false
zstyle ':fzf-tab:*' switch-group '<' '>'

# Previews: a directory's content, a changed file's diff, a process's command
zstyle ':fzf-tab:complete:(cd|j|ls|lsd):*' fzf-preview 'lsd -1 --color=always $realpath'
zstyle ':fzf-tab:complete:git-(add|diff|restore):*' fzf-preview \
    'git diff $word | delta --width=$FZF_PREVIEW_COLUMNS'
zstyle ':completion:*:*:*:*:processes' command 'ps -u $USER -o pid,user,comm -w -w'
zstyle ':fzf-tab:complete:(kill|ps):argument-rest' fzf-preview \
    '[[ $group == "[process ID]" ]] && ps --pid=$word -o cmd --no-headers -w -w'
zstyle ':fzf-tab:complete:(kill|ps):argument-rest' fzf-flags --preview-window=down:3:wrap

autoload -Uz edit-command-line
zle -N edit-command-line
bindkey '^X^E' edit-command-line

# Undo and Redo
bindkey '^_' undo
bindkey '^X^_' redo

# List a directory when changing into it, unless its entries would fill the
# screen: then only their number. Only for a person at the prompt: scripts and
# tools that start zsh with this config cd without wanting a listing.
CHPWD_LIST_LIMIT=60
chpwd() {
    if [[ ! -o interactive ]]; then
        return 0
    fi
    # The (N) qualifier needs zsh's own glob options; a caller may have
    # changed them (e.g. no_bare_glob_qual), which made every cd fail with
    # "no matches found: *(N)"
    emulate -L zsh
    local -a entries
    entries=(*(N))
    if ((${#entries} > CHPWD_LIST_LIMIT)); then
        print "${#entries} entries, too many to list"
        return 0
    fi
    ls
}
