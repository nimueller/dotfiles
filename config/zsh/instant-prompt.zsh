# Powerlevel10k's instant prompt: shows the prompt from its cache right away,
# while the rest of .zshrc loads behind it. It has to come first; anything
# above it that prints or reads input would run before the prompt is drawn.
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
    source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi
