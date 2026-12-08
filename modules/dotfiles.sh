#!/usr/bin/env bash

module_dotfiles() {
    local pair component source destination ready result status=0
    local config_dir="$XDG_CONFIG_HOME/oh-my-devboom/zsh"
    local data_dir="$XDG_DATA_HOME/oh-my-devboom"
    local daemon_os=$OS daemon_arch=$ARCH
    if [[ "$OS" == macos ]]; then
        daemon_os=darwin
        [[ "$ARCH" != aarch64 ]] || daemon_arch=arm64
    fi
    for pair in zshrc zshenv git plugin-list powerlevel10k-preset homebrew homebrew-env uv clash eza bat fd zellij huggingface-hub fzf zoxide antidote powerlevel10k-instant powerlevel10k; do
        case "$pair" in
            plugin-list) component=antidote ;;
            powerlevel10k-preset|powerlevel10k-instant) component=powerlevel10k ;;
            homebrew-env) component=homebrew ;;
            *) component=$pair ;;
        esac
        case " $DOTFILES " in *" $component "*) ;; *) continue ;; esac
        source="$ROOT_DIR/config/zsh/modules/$pair.zsh"
        destination="$config_dir/$pair.zsh"
        ready=0
        case "$pair" in
            zshrc)
                source="$ROOT_DIR/config/zsh/zshrc"; destination="${ZDOTDIR:-$HOME}/.zshrc"; ready=1 ;;
            zshenv)
                destination="${ZDOTDIR:-$HOME}/.zshenv"; ready=1 ;;
            git)
                source="$ROOT_DIR/config/git/gitconfig"; destination="$HOME/.gitconfig"; ready=1 ;;
            plugin-list|antidote)
                if [[ -r "$data_dir/antidote/antidote.zsh" &&
                      -r "$data_dir/antidote/functions/antidote-load" ]]; then ready=1; fi
                if [[ "$pair" == plugin-list ]]; then
                    source="$ROOT_DIR/config/zsh/zsh_plugins.txt"
                    destination="${ZDOTDIR:-$HOME}/.zsh_plugins.txt"
                    # 清单交由用户维护，backup 也不替换已有内容。
                    [[ ! -e "$destination" && ! -L "$destination" ]] || ready=0
                fi
                ;;
            powerlevel10k-preset|powerlevel10k-instant|powerlevel10k)
                if [[ "$pair" == powerlevel10k-preset ]]; then
                    source="$ROOT_DIR/config/powerlevel10k/p10k.zsh"; destination="${ZDOTDIR:-$HOME}/.p10k.zsh"
                fi
                if [[ -r "$data_dir/powerlevel10k/powerlevel10k.zsh-theme" &&
                      -r "$data_dir/powerlevel10k/config/p10k-lean.zsh" &&
                      -x "$data_dir/gitstatus/gitstatusd-$daemon_os-$daemon_arch" ]]; then ready=1; fi
                if [[ "$pair" == powerlevel10k-preset ]]; then
                    # 个人覆盖文件只初始化一次，backup 也保留已有内容。
                    [[ ! -e "$destination" && ! -L "$destination" ]] || ready=0
                fi
                ;;
            homebrew)
                if [[ "$USER_ID" != 0 ]] && have brew; then ready=1; fi ;;
            homebrew-env)
                source="$ROOT_DIR/config/homebrew/brew.cn.env"
                destination="$XDG_CONFIG_HOME/homebrew/brew.env"
                if [[ "${MIRROR_PROFILE:-direct}" == cn && "$USER_ID" != 0 ]] && have brew; then ready=1; fi
                ;;
            uv)
                source="$ROOT_DIR/config/uv/uv.cn.toml"
                destination="$XDG_CONFIG_HOME/uv/uv.toml"
                if [[ "${MIRROR_PROFILE:-direct}" == cn ]] && have uv; then ready=1; fi
                ;;
            clash)
                if [[ -r "$XDG_DATA_HOME/clashctl/scripts/cmd/clashctl.sh" &&
                      -r "$XDG_DATA_HOME/clashctl/.clashctl-format" &&
                      "$(cat "$XDG_DATA_HOME/clashctl/.clashctl-format")" == 1 ]]; then ready=1; fi
                ;;
            eza|zoxide|zellij) if have "$pair"; then ready=1; fi ;;
            huggingface-hub) if have hf; then ready=1; fi ;;
            bat) if have bat || have batcat; then ready=1; fi ;;
            fd) if ! have fd && have fdfind; then ready=1; fi ;;
            fzf) if have fzf && [[ -r "$data_dir/fzf/init.zsh" ]]; then ready=1; fi ;;
        esac
        result=0
        case "$pair" in
            zshenv)
                ensure_startup_line "$destination" \
                    'if [[ -o interactive ]]; then skip_global_compinit=1; fi # oh-my-devboom: completion is initialized in .zshrc' \
                    first "$destination" '(^|[[:space:];])skip_global_compinit=' || result=$?
                ;;
            homebrew-env|uv)
                [[ "$ready" == 1 ]] || continue
                { check_regular_config_target "$destination" "$destination" && deploy_config "$source" "$destination"; } || result=$?
                ;;
            *)
                # 未就绪组件不新增配置；已有文件软链接仍按原内容迁移。
                if [[ "$ready" == 0 ]] && ! { [[ -L "$destination" ]] && [[ -f "$destination" ]]; }; then continue; fi
                deploy_config "$source" "$destination" || result=$?
                ;;
        esac
        if [[ "$pair" == plugin-list && "$result" == 0 ]]; then touch "$destination" || result=1; fi
        if [[ "$result" == 1 ]]; then
            status=1
        elif [[ "$result" == 2 && "$status" == 0 ]]; then
            status=2
        fi
    done
    return "$status"
}
