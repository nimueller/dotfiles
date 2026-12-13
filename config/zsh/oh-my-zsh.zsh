# oh-my-zsh's libraries and plugins without its loader (oh-my-zsh.sh). $ZSH,
# the package's directory, is set above this file (headless/default.nix).
#
# The loader cost about a third of the shell's start: it checks for updates,
# runs compaudit on every completion directory, reads the completion cache
# twice to compare oh-my-zsh's metadata in it, and runs `git rev-parse` to get
# its own revision, as the store copy has no .git. What stays is what it
# loads, in the same order: compinit, the libraries, the plugins.

ZSH_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/oh-my-zsh"
ZSH_COMPDUMP="$ZSH_CACHE_DIR/zcompdump-$ZSH_VERSION"
# Used by the libraries for the window title
SHORT_HOST="${HOST/.*/}"

plugins=(
    colored-man-pages
    docker
    fzf
    git
    sudo
    colorize
)

# Completions: oh-my-zsh's own, the plugins' and the ones the docker plugin
# generates into the cache
if [[ ! -d "$ZSH_CACHE_DIR/completions" ]]; then
    mkdir -p "$ZSH_CACHE_DIR/completions"
fi
fpath=(
    "$ZSH_CACHE_DIR/completions"
    "$ZSH/functions"
    "$ZSH/completions"
    "$ZSH"/plugins/${^plugins}(N/)
    $fpath
)

# compinit -C uses the cache without looking for new completion files, which
# is the slow part. It rebuilds the cache only when the completion files may
# have changed since: a different directory behind a path (Home Manager's
# profile after a switch, the store paths), a new file in a directory
# (pacman), or a different set of files in the completion cache. The docker
# plugin rewrites its _docker there in the background at every start, which
# changes the folder's time each time: compared by time, every shell rebuilt
# the cache (about 1.2 s).
function _dotfiles_compinit() {
    local completion_cache="$ZSH_CACHE_DIR/completions"
    local state_file="$ZSH_COMPDUMP.state"
    local -a cache_files=("$completion_cache"/*(N:t))
    local state="${(j.:.)fpath:A} ${(j. .)cache_files}"
    local cached_state=""
    local is_current=1
    local directory

    if [[ ! -r "$ZSH_COMPDUMP" ]]; then
        is_current=0
    fi
    if [[ -r "$state_file" ]]; then
        IFS= read -r cached_state <"$state_file"
    fi
    if [[ "$cached_state" != "$state" ]]; then
        is_current=0
    fi
    for directory in ${fpath:#$completion_cache}; do
        if [[ "$directory" -nt "$ZSH_COMPDUMP" ]]; then
            is_current=0
        fi
    done

    autoload -Uz compinit
    if ((is_current == 1)); then
        compinit -C -d "$ZSH_COMPDUMP"
        return
    fi
    command rm -f "$ZSH_COMPDUMP" "$ZSH_COMPDUMP.zwc"
    # -i: leave out completion files that others can write to, as
    # oh-my-zsh did, instead of asking
    compinit -i -d "$ZSH_COMPDUMP"
    zcompile "$ZSH_COMPDUMP"
    print -r -- "$state" >|"$state_file"
}
_dotfiles_compinit
unfunction _dotfiles_compinit

for library in "$ZSH"/lib/*.zsh; do
    source "$library"
done
for plugin in $plugins; do
    source "$ZSH/plugins/$plugin/$plugin.plugin.zsh"
done
unset library plugin

# kitty's shell integration reports the directory itself (OSC 7) at every
# prompt; the library's hook did the same with two subshells, about 40 ms
# per prompt
if [[ -n "$KITTY_WINDOW_ID" ]]; then
    add-zsh-hook -d precmd omz_termsupport_cwd
fi

# Completion lists in the colours of ls, as oh-my-zsh's loader sets them
if [[ -n "$LS_COLORS" ]]; then
    zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
fi
