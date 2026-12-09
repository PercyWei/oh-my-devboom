#!/usr/bin/env bash

DOTFILE_PAIRS=(zshrc zshenv git plugin-list powerlevel10k-preset homebrew homebrew-env uv clash
    eza bat fd zellij huggingface-hub fzf zoxide antidote powerlevel10k-instant powerlevel10k)
DOTFILE_ZSHENV_LINE='if [[ -o interactive ]]; then skip_global_compinit=1; fi # oh-my-devboom: completion is initialized in .zshrc'
DOTFILE_ZSHENV_MATCH='(^|[[:space:];])skip_global_compinit='

gitstatusd_path() {
    local daemon_os=$OS daemon_arch=$ARCH
    if [[ "$OS" == macos ]]; then
        daemon_os=darwin
        [[ "$ARCH" != aarch64 ]] || daemon_arch=arm64
    fi
    printf '%s/oh-my-devboom/gitstatus/gitstatusd-%s-%s\n' "$XDG_DATA_HOME" "$daemon_os" "$daemon_arch"
}

dotfile_has_command() {
    if have "$1"; then return 0; fi
    [[ " $planned_commands " == *" $1 "* ]] || return 1
    future=1
}

# Both installation and inspection use this selection, target and readiness check.
describe_dotfile() {
    local pair=$1 config_dir="$XDG_CONFIG_HOME/oh-my-devboom/zsh"
    local data_dir="$XDG_DATA_HOME/oh-my-devboom" mirror_profile=${MIRROR_PROFILE:-direct}
    local zsh_dir=${ZDOTDIR:-$HOME}
    case "$pair" in
        plugin-list) component=antidote ;;
        powerlevel10k-preset|powerlevel10k-instant) component=powerlevel10k ;;
        homebrew-env) component=homebrew ;;
        *) component=$pair ;;
    esac
    [[ " $DOTFILES " == *" $component "* ]] || return 1

    source="$ROOT_DIR/config/zsh/modules/$pair.zsh"
    destination="$config_dir/$pair.zsh"
    ready=0 preserved='' reason='' hint='' future=0
    case "$pair" in
        zshrc)
            source="$ROOT_DIR/config/zsh/zshrc"; destination="$zsh_dir/.zshrc"; ready=1 ;;
        zshenv)
            destination="$zsh_dir/.zshenv"; ready=1 ;;
        git)
            source="$ROOT_DIR/config/git/gitconfig"; destination="$HOME/.gitconfig"; ready=1 ;;
        plugin-list|antidote)
            if [[ -r "$data_dir/antidote/antidote.zsh" &&
                  -r "$data_dir/antidote/functions/antidote-load" ]]; then
                ready=1
            else
                reason="Antidote 尚未安装到 $data_dir/antidote。"
                hint='先完成 antidote 模块后重试。'
            fi
            if [[ "$pair" == plugin-list ]]; then
                source="$ROOT_DIR/config/zsh/zsh_plugins.txt"; destination="$zsh_dir/.zsh_plugins.txt"
            fi
            ;;
        powerlevel10k-preset|powerlevel10k-instant|powerlevel10k)
            if [[ -r "$data_dir/powerlevel10k/powerlevel10k.zsh-theme" &&
                  -r "$data_dir/powerlevel10k/config/p10k-lean.zsh" &&
                  -x "$(gitstatusd_path)" ]]; then
                ready=1
            else
                reason="Powerlevel10k 或当前平台 gitstatusd 尚未就绪：$data_dir"
                hint='先完成 powerlevel10k 模块后重试。'
            fi
            if [[ "$pair" == powerlevel10k-preset ]]; then
                source="$ROOT_DIR/config/powerlevel10k/p10k.zsh"; destination="$zsh_dir/.p10k.zsh"
            fi
            ;;
        homebrew|homebrew-env)
            if [[ "$USER_ID" == 0 ]]; then
                reason='当前以 root 身份运行，不启用 Homebrew 配置。'
                hint='使用系统包管理器，或以普通用户重试。'
            elif ! dotfile_has_command brew; then
                reason='未找到可用的 brew 命令。'
                hint='先完成 homebrew 模块后重试。'
            else
                ready=1
            fi
            if [[ "$pair" == homebrew-env ]]; then
                source="$ROOT_DIR/config/homebrew/brew.cn.env"
                destination="$XDG_CONFIG_HOME/homebrew/brew.env"
                [[ "$mirror_profile" == cn ]] || ready=0
            fi
            ;;
        uv)
            source="$ROOT_DIR/config/uv/uv.cn.toml"
            destination="$XDG_CONFIG_HOME/uv/uv.toml"
            if ! dotfile_has_command uv; then
                reason='未找到 uv 命令，无法部署 uv 镜像配置。'
                hint='先通过 tools 模块安装 uv 后重试。'
            elif [[ "$mirror_profile" != cn ]]; then
                reason='当前 mirror_profile 为 direct，仅在 cn 模式下部署 uv 国内镜像配置。'
                hint='添加 --mirror-profile cn 或在配置中设置 mirror_profile = cn 后重试。'
            else
                ready=1
            fi
            ;;
        clash)
            if [[ -r "$XDG_DATA_HOME/clashctl/scripts/cmd/clashctl.sh" &&
                  -r "$XDG_DATA_HOME/clashctl/.clashctl-format" &&
                  "$(cat "$XDG_DATA_HOME/clashctl/.clashctl-format")" == 1 ]]; then
                ready=1
            else
                reason="未找到已就绪的 clashctl（format=1）：$XDG_DATA_HOME/clashctl"
                hint='在 Linux 上完成 clash 模块后重试。'
            fi
            ;;
        eza|zoxide|zellij)
            if dotfile_has_command "$pair"; then
                ready=1
            else
                reason="未找到 ${pair} 命令。"
                hint="先通过 tools 模块安装 ${pair} 后重试。"
            fi
            ;;
        huggingface-hub)
            if dotfile_has_command hf; then
                ready=1
            else
                reason='未找到 hf 命令。'
                hint='先通过 tools 模块安装 huggingface-hub 后重试。'
            fi
            ;;
        bat)
            if dotfile_has_command bat || have batcat; then
                ready=1
            else
                reason='未找到 bat 或 batcat 命令。'
                hint='先通过 tools 模块安装 bat 后重试。'
            fi
            ;;
        fd)
            if dotfile_has_command fd; then
                preserved='系统已直接提供 fd 命令，无需部署 fdfind 别名片段。'
                if [[ "$future" == 1 ]]; then
                    preserved='tools 模块将安装 fd，无需部署 fdfind 别名片段。'
                fi
            elif dotfile_has_command fdfind; then
                ready=1
            else
                reason='未找到 fd 或 fdfind 命令。'
                hint='先通过 tools 模块安装 fd 后重试。'
            fi
            ;;
        fzf)
            if ! dotfile_has_command fzf; then
                reason='未找到 fzf 命令。'
                hint='先通过 tools 模块安装 fzf 后重试。'
            elif [[ "$fzf_init_unready" == 0 && -r "$data_dir/fzf/init.zsh" ]]; then
                ready=1
            elif [[ " $planned_commands " == *' fzf '* ]]; then
                ready=1; future=1
            else
                reason="未找到 fzf Zsh 集成脚本：$data_dir/fzf/init.zsh"
                hint='先运行 tools 模块的 fzf 准备集成脚本后重试。'
            fi
            ;;
    esac
    if [[ "$ready" == 0 && " $planned_modules " == *" $component "* ]]; then
        ready=1; future=1
    fi
    case "$pair" in
        plugin-list|powerlevel10k-preset)
            if [[ -e "$destination" || -L "$destination" ]]; then
                ready=0
                preserved='保留用户维护的文件。'
            fi
            reason=''
            ;;
        powerlevel10k-instant|homebrew-env) reason='' ;;
    esac
    return 0
}

module_dotfiles() {
    local pair component source destination ready preserved reason hint future
    local planned_commands='' planned_modules='' fzf_init_unready=0 result status=0
    [[ "${#DOTFILE_PAIRS[@]}" -gt 0 ]] || return 0
    for pair in "${DOTFILE_PAIRS[@]}"; do
        describe_dotfile "$pair" || continue
        if [[ "${DOTFILES_EXPLICIT:-0}" == 1 && "$ready" == 0 ]]; then
            if [[ "$pair" == fd && -n "$preserved" ]]; then
                record_result ready fd "$preserved"
            elif [[ -n "$reason" &&
                ( "$pair" == uv || ! -L "$destination" || ! -f "$destination" ) ]]; then
                record_result skipped "$component" "$reason" "$hint"
                [[ "$status" != 0 ]] || status=2
                continue
            fi
        fi
        result=0
        case "$pair" in
            zshenv)
                ensure_startup_line "$destination" "$DOTFILE_ZSHENV_LINE" first "$destination" "$DOTFILE_ZSHENV_MATCH" || result=$?
                ;;
            homebrew-env|uv)
                if [[ "$ready" == 1 ]]; then
                    { check_regular_config_target "$destination" "$destination" && deploy_config "$source" "$destination"; } || result=$?
                fi
                ;;
            *)
                # 未就绪组件不新增配置；已有文件软链接仍按原内容迁移。
                if [[ "$ready" == 1 || ( -L "$destination" && -f "$destination" ) ]]; then
                    deploy_config "$source" "$destination" || result=$?
                    if [[ "$pair" == plugin-list && "$result" == 0 ]]; then touch "$destination" || result=1; fi
                fi
                ;;
        esac
        if [[ "$result" == 1 ]]; then
            status=1
        elif [[ "$result" == 2 && "$status" == 0 ]]; then
            status=2
        fi
    done
    return "$status"
}
