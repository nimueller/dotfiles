# Settings for fzf's key bindings, sourced right after this file: Ctrl+T
# inserts files, Alt+C changes into a directory below this one. fd leaves out
# .git and what .gitignore lists (node_modules, .direnv, build output), but
# shows other hidden files.
export FZF_CTRL_T_COMMAND='fd --type file --hidden --exclude .git'
export FZF_CTRL_T_OPTS="--preview 'bat --color=always --style=numbers --line-range=:200 {}'"
export FZF_ALT_C_COMMAND='fd --type directory --hidden --exclude .git'
export FZF_ALT_C_OPTS="--preview 'lsd -1 --color=always {}'"
# Empty: no binding, Ctrl+R stays atuin's
export FZF_CTRL_R_COMMAND=''
