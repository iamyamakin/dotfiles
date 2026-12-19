if [[ -r "$HOMEBREW_PREFIX/share/zsh-autosuggestions/zsh-autosuggestions.zsh" ]]; then
    source "$HOMEBREW_PREFIX/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
    bindkey '^[l' autosuggest-accept
    bindkey '^[h' autosuggest-clear
fi

bindkey '^[k' history-beginning-search-backward
bindkey '^j' history-beginning-search-forward
bindkey '^R' history-incremental-search-backward
