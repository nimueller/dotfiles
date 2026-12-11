# Additions to starship's prompt (config/starship/starship.toml), after
# `starship init zsh` in .zshrc

# Transient prompt: once a command is entered, the two-line prompt above it
# shrinks to the prompt character, so the scrollback shows one line per
# command. The full prompt comes back at the next precmd. Only where starship
# runs (not on the Linux console, see Home Manager's starship module).
if ((${+functions[prompt_starship_precmd]})); then
    typeset -g _dotfiles_full_prompt=$PROMPT
    typeset -g _dotfiles_full_rprompt=$RPROMPT

    function _dotfiles_transient_prompt() {
        PROMPT='%(?.%F{76}.%F{196})❯%f '
        RPROMPT=''
        zle .reset-prompt
    }

    function _dotfiles_restore_prompt() {
        PROMPT=$_dotfiles_full_prompt
        RPROMPT=$_dotfiles_full_rprompt
    }

    autoload -Uz add-zle-hook-widget
    add-zle-hook-widget zle-line-finish _dotfiles_transient_prompt
    precmd_functions=(_dotfiles_restore_prompt $precmd_functions)
fi

# An icon before the directory, chosen at each cd and shown by starship's
# env_var module, so it costs no extra process per prompt. The XDG user
# directories (Documents, Pictures, ... in the session's language) and what's
# below them get their own icon; otherwise a house for ~, an open folder below
# it, a gear for /etc, a folder elsewhere.
typeset -gA _dotfiles_xdg_icons=(
    DESKTOP $''
    DOWNLOAD $''
    TEMPLATES $''
    PUBLICSHARE $''
    DOCUMENTS $''
    MUSIC $''
    PICTURES $''
    VIDEOS $''
    PROJECTS $''
)
typeset -g _dotfiles_home_icon=$''
typeset -g _dotfiles_home_folder_icon=$''
typeset -g _dotfiles_etc_icon=$''
typeset -g _dotfiles_folder_icon=$''

# Directory -> icon, for the directories that have their own
typeset -gA _dotfiles_special_dirs=(
    "$HOME/Nextcloud" $''
)

function _dotfiles_read_user_dirs() {
    local file="${XDG_CONFIG_HOME:-$HOME/.config}/user-dirs.dirs"
    local line name directory
    if [[ ! -r "$file" ]]; then
        return
    fi
    while IFS= read -r line; do
        # Lines look like XDG_DOCUMENTS_DIR="$HOME/Documents"
        if [[ "$line" != XDG_*_DIR=* ]]; then
            continue
        fi
        name=${${line%%_DIR=*}#XDG_}
        directory=${${line#*=}//\"/}
        directory=${directory/\$HOME/$HOME}
        if ((${+_dotfiles_xdg_icons[$name]})); then
            _dotfiles_special_dirs[$directory]=${_dotfiles_xdg_icons[$name]}
        fi
    done <"$file"
}

# The icon of the nearest special directory at or above $PWD in $REPLY, or
# an empty $REPLY
function _dotfiles_special_dir_icon() {
    local directory=$PWD
    REPLY=""
    while [[ "$directory" == "$HOME"/?* ]]; do
        if ((${+_dotfiles_special_dirs[$directory]})); then
            REPLY=${_dotfiles_special_dirs[$directory]}
            return
        fi
        directory=${directory:h}
    done
}

function _dotfiles_update_dir_icon() {
    _dotfiles_special_dir_icon
    if [[ -n "$REPLY" ]]; then
        export STARSHIP_DIR_ICON=$REPLY
    elif [[ "$PWD" == "$HOME" ]]; then
        export STARSHIP_DIR_ICON=$_dotfiles_home_icon
    elif [[ "$PWD" == "$HOME"/* ]]; then
        export STARSHIP_DIR_ICON=$_dotfiles_home_folder_icon
    elif [[ "$PWD" == /etc || "$PWD" == /etc/* ]]; then
        export STARSHIP_DIR_ICON=$_dotfiles_etc_icon
    else
        export STARSHIP_DIR_ICON=$_dotfiles_folder_icon
    fi
}

_dotfiles_read_user_dirs
autoload -Uz add-zsh-hook
add-zsh-hook chpwd _dotfiles_update_dir_icon
_dotfiles_update_dir_icon
