# shellcheck shell=bash
# oh-my-devboom：在 chsh 不可用时，为交互式 SSH Bash 登录会话自动切换到 Zsh。
if [[ $- == *i* && -t 0 && -n "${SSH_TTY:-}" &&
      -z "${BASH_EXECUTION_STRING+x}" && -z "${SSH_ORIGINAL_COMMAND+x}" &&
      -z "${OH_MY_DEVBOOM_SSH_ZSH:-}" ]] &&
   shopt -q login_shell; then
    _devboom_zsh=''
    for _devboom_candidate in "${OH_MY_DEVBOOM_ZSH_BIN:-}" "$(command -v zsh 2>/dev/null || true)" \
        "$HOME/.linuxbrew/bin/zsh" /home/linuxbrew/.linuxbrew/bin/zsh /opt/homebrew/bin/zsh /usr/local/bin/zsh /usr/bin/zsh /bin/zsh; do
        [[ -n "$_devboom_candidate" && "$_devboom_candidate" == /* && -f "$_devboom_candidate" && -x "$_devboom_candidate" ]] || continue
        if [[ "$_devboom_candidate" == "$HOME/.linuxbrew/bin/zsh" ]] &&
           { [[ ! -O "$HOME/.linuxbrew" || -L "$HOME/.linuxbrew" || ! -O "$_devboom_candidate" ]]; }; then
            continue
        fi
        _devboom_zsh=$_devboom_candidate
        break
    done
    if [[ -n "$_devboom_zsh" && -r "${ZDOTDIR:-$HOME}/.zshrc" ]]; then
        SHELL="$_devboom_zsh" OH_MY_DEVBOOM_SSH_ZSH=1 exec "$_devboom_zsh" -l
    fi
    unset _devboom_zsh _devboom_candidate
fi
