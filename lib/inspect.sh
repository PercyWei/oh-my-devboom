#!/usr/bin/env bash

print_dependency_advisories() {
    local item missing='' needs_dotfiles=0
    if [[ " $MODULES " != *' dotfiles '* ]]; then
        if [[ " $MODULES " == *' tools '* ]]; then
            for item in fzf eza bat fd zoxide zellij huggingface-hub; do
                if [[ " $TOOLS " == *" $item "* ]]; then needs_dotfiles=1; break; fi
            done
            if [[ "$MIRROR_PROFILE" == cn && " $TOOLS " == *' uv '* ]]; then needs_dotfiles=1; fi
            if [[ "$needs_dotfiles" == 1 ]]; then
                log_warn 'tools 所选工具包含 Shell 或镜像配置，请启用 dotfiles 部署对应配置。'
            fi
        fi
        case " $MODULES " in
            *' antidote '*|*' powerlevel10k '*) log_warn '请启用 dotfiles，使 Zsh 加载 Antidote 插件或 Powerlevel10k 主题。' ;;
        esac
    fi
    if [[ " $MODULES " != *' base '* ]]; then
        case " $MODULES " in
            *' antidote '*|*' powerlevel10k '*)
                for item in zsh git; do have "$item" || missing="${missing:+${missing}、}$item"; done
                if [[ -n "$missing" ]]; then log_warn "antidote / powerlevel10k 缺少 ${missing}，可通过 base 准备。"; fi
                ;;
        esac
        if [[ " $MODULES " == *' homebrew '* ]] && ! have brew; then
            missing=''
            for item in git curl; do have "$item" || missing="${missing:+${missing}、}$item"; done
            if [[ -n "$missing" ]]; then log_warn "homebrew 缺少 ${missing}，可通过 base 准备。"; fi
        fi
        if [[ " $MODULES " == *' shell '* ]]; then
            load_shell_helpers
            if ! find_usable_zsh >/dev/null; then log_warn 'shell 未找到可执行的 Zsh，请启用 base 准备 zsh。'; fi
        fi
    fi
    if [[ " $MODULES " == *' dotfiles '* && " $MODULES " != *' tools '* && " $DOTFILES " == *' fzf '* &&
          ! -r "${XDG_DATA_HOME:-$HOME/.local/share}/oh-my-devboom/fzf/init.zsh" ]] &&
        { [[ "$DOTFILES_EXPLICIT" == 1 ]] || have fzf; }; then
        log_warn 'fzf 的 dotfiles 配置需要 tools 模块准备 fzf/init.zsh。'
    fi
    warn_without_proxy
}

inspect_host_header() {
    printf '环境    %s / %s / %s · uid=%s · 包管理器=%s · 容器=%s\n' \
        "$OS" "$DISTRO" "$ARCH" "$USER_ID" "$PACKAGE_MANAGER" "$IN_CONTAINER"
    printf '配置    %s · mirror_profile=%s · conflict=%s · proxy=%s\n' "$CONFIG_FILE" "$MIRROR_PROFILE" "$CONFLICT_POLICY" "${PROXY_MODE:-none}"
}

inspect_proxy() {
    [[ "$PROXY_MODE" == env || "$PROXY_MODE" == custom ]] || return 0
    local detail='安装时若有 curl 将校验连通性。' missing='env 模式缺少代理 URL 和代理环境变量。'
    print_proxy_config
    if [[ "$PROXY_MODE" == env && -z "$PROXY_URL" ]] && ! has_proxy_env; then
        if [[ "$ACTION" == status ]]; then
            inspect_line missing '外部代理配置' "$missing"
        elif [[ "$PROXY_ON_FAILURE" == fail ]]; then
            inspect_line plan_blocked '外部代理' "$missing"
            PLAN_BLOCKED=1
        else
            inspect_line plan_skip '外部代理' "$missing 后续模块将按无代理继续安装。"
        fi
        return 0
    fi
    if [[ "$ACTION" == status ]]; then
        inspect_line ready '外部代理配置' "$detail"
    else
        if [[ "$PROXY_ON_FAILURE" == fail ]]; then
            detail+='代理失败将停止后续模块。'
        else
            detail+='代理失败将按无代理继续后续模块。'
        fi
        inspect_line plan_deploy '外部代理' "$detail"
    fi
}

inspect_line() {
    local counter="inspect_count_$1"
    printf -v "$counter" '%d' "$(( ${!counter} + 1 ))"
    printf '  '
    print_status "$1"
    printf ' %s：%s\n' "$2" "$3"
}

load_dotfiles_helpers() {
    if ! declare -F gitstatusd_path >/dev/null; then
        # shellcheck source=../modules/dotfiles.sh
        source "$ROOT_DIR/modules/dotfiles.sh"
    fi
}

load_shell_helpers() {
    if ! declare -F find_usable_zsh >/dev/null; then
        # shellcheck source=../modules/shell.sh
        source "$ROOT_DIR/modules/shell.sh"
    fi
}

plan_have() {
    have "$1" || [[ " $PLANNED_COMMANDS " == *" $1 "* ]]
}

plan_brew_usable() {
    [[ "$USER_ID" != 0 ]] && { have brew || [[ "$PLAN_HOMEBREW" == 1 ]]; }
}

plan_sudo_note() {
    if [[ "$USER_ID" != 0 && "$HAS_SUDO" == 1 && "$INTERACTIVE" == 0 ]]; then
        printf '%s' '（非交互模式需免密 sudo）'
    fi
}

inspect_remote() {
    PLAN_REMOTE=1
    if [[ "$ALLOW_REMOTE" == 1 ]]; then
        inspect_line plan_install "$1" "$2"
    elif [[ "$INTERACTIVE" == 1 && "$REMOTE_AUTH_DECIDED" == 0 ]]; then
        inspect_line plan_prompt "$1" "确认上游下载后：$2"
    else
        PLAN_REMOTE=0
        inspect_line plan_skip "$1" "未授权直接上游下载：$2"
    fi
}

plan_package_blocker() {
    if [[ "$1" == none ]]; then
        printf '%s' '未找到支持的包管理器。'
    elif [[ "$1" == brew && "$USER_ID" == 0 ]]; then
        printf '%s' 'Homebrew 不支持以 root 身份安装软件包。'
    elif [[ "$1" != brew && "$USER_ID" != 0 && "$HAS_SUDO" == 0 ]]; then
        printf '%s' '当前用户不是 root，且没有 sudo。'
    fi
}

inspect_packages() {
    local manager=$1 label=$2 blocker command_name packages='' note=''
    shift 2
    blocker=$(plan_package_blocker "$manager")
    for command_name in "$@"; do
        packages="${packages:+$packages }$(package_name "$command_name" "$manager")"
    done
    if [[ -n "$blocker" ]]; then
        inspect_line plan_skip "$label" "${blocker}所需软件包：$packages"
    else
        if [[ "$manager" != brew ]]; then note=$(plan_sudo_note); fi
        inspect_line plan_install "$label" "通过 $manager 安装 $packages$note"
        PLANNED_COMMANDS="${PLANNED_COMMANDS:+$PLANNED_COMMANDS }$*"
    fi
}

inspect_base() {
    local cmd path
    local missing_commands=()
    for cmd in git curl wget vim unzip zsh; do
        if path=$(command -v "$cmd"); then
            if [[ "$ACTION" == status ]]; then inspect_line ready "$cmd" "$path"
            else inspect_line plan_reuse "$cmd" "$path"; fi
        elif [[ "$ACTION" == status ]]; then
            inspect_line missing "$cmd" '未在 PATH 找到命令。'
        elif plan_have "$cmd"; then
            inspect_line plan_reuse "$cmd" 'Clash 准备前置依赖时将提供此命令。'
        else
            missing_commands+=("$cmd")
        fi
    done
    if [[ "${#missing_commands[@]}" -gt 0 ]]; then
        inspect_packages "$PACKAGE_MANAGER" 'base 软件包' "${missing_commands[@]}"
    fi
}

pinned_checkout_state() {
    local directory=$1 pin=$2 first=$3 second=$4
    if [[ ! -e "$directory" && ! -L "$directory" ]]; then
        printf '%s' missing
    elif [[ ! -f "$directory/$first" || ! -f "$directory/$second" ]]; then
        printf '%s' drift
    elif have git; then
        if [[ "$(GIT_OPTIONAL_LOCKS=0 GIT_NO_LAZY_FETCH=1 git -C "$directory" rev-parse HEAD 2>/dev/null)" == "$pin" ]]; then
            printf '%s' ready
        else
            printf '%s' drift
        fi
    elif [[ "$ACTION" == dry-run ]] && plan_have git; then
        printf '%s' pending
    else
        printf '%s' drift
    fi
}

inspect_plugin_prerequisites() {
    local cmd
    local missing_commands=()
    for cmd in zsh git; do plan_have "$cmd" || missing_commands+=("$cmd"); done
    if [[ "${#missing_commands[@]}" -gt 0 ]]; then
        inspect_packages "$PACKAGE_MANAGER" "$1 依赖" "${missing_commands[@]}"
    fi
    plan_have zsh && plan_have git
}

inspect_antidote() {
    local data_dir="$XDG_DATA_HOME/oh-my-devboom/antidote" plugins="${ZDOTDIR:-$HOME}/.zsh_plugins.txt"
    local cache="$XDG_CACHE_HOME/oh-my-devboom/plugins.zsh" pin version checkout_state list_state cache_state cache_detail=''
    if [[ "$ACTION" == dry-run ]] && ! inspect_plugin_prerequisites Antidote; then return 0; fi
    pin=$(read_pin ANTIDOTE_COMMIT) || return 1
    version=$(read_pin ANTIDOTE_VERSION) || return 1
    checkout_state=$(pinned_checkout_state "$data_dir" "$pin" antidote.zsh functions/antidote-load)
    list_state=drift
    if [[ ! -L "$plugins" && -f "$plugins" && -r "$plugins" ]]; then
        list_state=ready
    elif [[ ! -e "$plugins" && ! -L "$plugins" ]]; then
        list_state=missing
    fi
    if [[ ! -e "$cache" && ! -L "$cache" ]]; then
        cache_state=missing; cache_detail='尚未生成插件缓存。'
    elif [[ -f "$cache" && -r "$cache" && -f "$plugins" && -r "$plugins" && "$cache" -nt "$plugins" ]]; then
        cache_state=ready; cache_detail='插件缓存比清单更新。'
    else
        cache_state=drift; cache_detail='缓存已过期、不可读或缺少可用的插件清单。'
    fi
    if [[ "$ACTION" == status ]]; then
        inspect_line "$checkout_state" Antidote "${data_dir}（预期 $version / ${pin:0:7}）"
        inspect_line "$list_state" "$plugins" 'Zsh 插件清单'
        inspect_line "$cache_state" "$cache" "$cache_detail"
        return 0
    fi
    if [[ "$checkout_state" == drift ]]; then
        inspect_line plan_skip Antidote "目录不完整或与固定提交 ${pin:0:7} 不符，保留 ${data_dir}。"
        return 0
    fi
    if [[ "$checkout_state" == ready ]]; then
        inspect_line plan_reuse Antidote "$version / ${pin:0:7}；$data_dir"
    elif [[ "$checkout_state" == pending ]]; then
        inspect_line plan_reuse Antidote "待 Git 确认提交为 ${pin:0:7} 后复用 $data_dir"
    fi
    if [[ "$list_state" == missing || ( -L "$plugins" && -f "$plugins" ) ]]; then
        inspect_config_copy "$ROOT_DIR/config/zsh/zsh_plugins.txt" "$plugins" || return 0
        PLAN_ANTIDOTE_LIST=1
    elif [[ ! -f "$plugins" || ! -r "$plugins" ]]; then
        inspect_line plan_blocked "$plugins" '保留现有不可读或非普通文件，停止此模块。'
        return 0
    else
        inspect_line plan_reuse "$plugins" '保留现有插件清单。'
    fi
    if [[ "$checkout_state" != missing && "$cache_state" == ready && "$PLAN_ANTIDOTE_LIST" == 0 ]]; then
        inspect_line plan_reuse "$cache" "$cache_detail"
        return 0
    fi
    if [[ "$checkout_state" == missing ]]; then
        inspect_remote Antidote "获取 $version / ${pin:0:7} 至 ${data_dir}，并按 $plugins 生成 ${cache}。"
        PLAN_ANTIDOTE=$PLAN_REMOTE
    else
        inspect_remote 'Zsh 插件' "按 $plugins 生成 ${cache}。"
    fi
}

inspect_powerlevel10k() {
    local theme_dir="$XDG_DATA_HOME/oh-my-devboom/powerlevel10k" daemon pin version checkout_state daemon_state
    local zsh_version='' zsh_major zsh_minor
    if [[ "$ACTION" == dry-run ]] && ! inspect_plugin_prerequisites Powerlevel10k; then return 0; fi
    load_dotfiles_helpers
    daemon=$(gitstatusd_path)
    pin=$(read_pin POWERLEVEL10K_COMMIT) || return 1
    version=$(read_pin GITSTATUS_VERSION) || return 1
    checkout_state=$(pinned_checkout_state "$theme_dir" "$pin" powerlevel10k.zsh-theme config/p10k-lean.zsh)
    if [[ "$ARCH" != x86_64 && "$ARCH" != aarch64 ]]; then daemon_state=unavailable
    elif [[ -f "$daemon" && -x "$daemon" ]]; then daemon_state=ready
    elif [[ -e "$daemon" || -L "$daemon" ]]; then daemon_state=drift
    else daemon_state=missing; fi
    if [[ "$ACTION" == status ]]; then
        inspect_line "$checkout_state" Powerlevel10k "${theme_dir}（预期提交 ${pin:0:7}）"
        inspect_line "$daemon_state" gitstatusd "${daemon}（固定发布版本 ${version}）"
        return 0
    fi
    if have zsh; then
        zsh_version=$(zsh --version 2>/dev/null) || :
        if [[ "$zsh_version" =~ ^zsh[[:space:]]+([0-9]+)\.([0-9]+) ]]; then
            zsh_major=${BASH_REMATCH[1]} zsh_minor=${BASH_REMATCH[2]}
            if [[ "$zsh_major" -lt 5 || ( "$zsh_major" -eq 5 && "$zsh_minor" -lt 1 ) ]]; then
                inspect_line plan_skip Powerlevel10k '当前 Zsh 不满足 5.1 或更新版本的要求。'
                return 0
            fi
        fi
    fi
    case "$checkout_state" in
        drift) inspect_line plan_skip Powerlevel10k "目录不完整或与固定提交 ${pin:0:7} 不符，保留 ${theme_dir}。"; return 0 ;;
        ready) inspect_line plan_reuse Powerlevel10k "固定提交 ${pin:0:7}；$theme_dir" ;;
        pending) inspect_line plan_reuse Powerlevel10k "待 Git 确认提交为 ${pin:0:7} 后复用 $theme_dir" ;;
    esac
    case "$daemon_state" in
        unavailable) inspect_line plan_skip gitstatusd "未配置当前平台的发布包：$OS/$ARCH"; return 0 ;;
        drift) inspect_line plan_skip gitstatusd "保留现有不可执行文件：$daemon"; return 0 ;;
        ready)
            inspect_line plan_reuse gitstatusd "$daemon"
            if [[ "$checkout_state" != missing ]]; then return 0; fi
            ;;
        missing)
            if ! inspect_archive_requirements gitstatusd; then return 0; fi
            ;;
    esac
    if [[ "$checkout_state" == missing && "$daemon_state" == missing ]]; then
        inspect_remote Powerlevel10k "获取固定提交 ${pin:0:7} 至 ${theme_dir}，并安装 gitstatusd $version 至 ${daemon}。"
    elif [[ "$checkout_state" == missing ]]; then
        inspect_remote Powerlevel10k "获取固定提交 ${pin:0:7} 至 ${theme_dir}。"
    else
        inspect_remote gitstatusd "安装 $version 至 ${daemon}。"
    fi
    PLAN_POWERLEVEL10K=$PLAN_REMOTE
}

inspect_archive_requirements() {
    local label=$1 blocker
    blocker=$(plan_package_blocker "$PACKAGE_MANAGER")
    if ! have tar && [[ -n "$blocker" ]]; then
        inspect_line plan_skip "$label" "${blocker}无法准备解压工具 tar。"
    elif ! have sha256sum && ! have shasum; then
        inspect_line plan_skip "$label" '缺少 SHA-256 校验工具。'
    elif ! plan_have curl && ! plan_have wget; then
        inspect_line plan_skip "$label" '缺少 curl 或 wget。'
    else
        return 0
    fi
    return 2
}

inspect_fzf() {
    local directory="$XDG_DATA_HOME/oh-my-devboom/fzf" init version='' state detail
    init="$directory/init.zsh"
    if have fzf; then version=$(fzf --version 2>/dev/null) || version=''; fi
    if [[ -L "$directory" || ( -e "$directory" && ! -f "$directory/fzf-version" ) ]]; then
        state=drift; detail="保留无法确认归属的目录：$directory"
        if [[ "$ACTION" == dry-run ]]; then state=plan_skip; fi
    elif [[ -n "$version" && -f "$init" && -r "$init" && -r "$directory/fzf-version" &&
        "$(cat "$directory/fzf-version")" == "$version" ]]; then
        state=ready; detail="${init}（与 fzf $version 匹配）"
        if [[ "$ACTION" == dry-run ]]; then state=plan_reuse; fi
    elif [[ "$ACTION" == status ]]; then
        if [[ ! -e "$init" && ! -L "$init" ]]; then
            state=missing; detail="未找到初始化脚本：$init"
        else
            state=drift; detail="初始化脚本不可读或与当前 fzf 版本不匹配：$init"
        fi
    elif ! plan_have fzf || { have fzf && [[ -z "$version" ]]; }; then
        state=plan_skip; detail="需要可读取版本的 fzf 才能生成 $init"
    elif ! have fzf; then
        state=plan_deploy; detail="安装 fzf 后生成 $init 和 fzf-version。"
        if [[ "$PACKAGE_MANAGER" == apt-get ]]; then detail+='较旧的版本从匹配的 APT 包提取脚本。'; fi
        PLAN_TOOLS="${PLAN_TOOLS:+$PLAN_TOOLS }fzf"
    elif fzf --zsh >/dev/null 2>&1; then
        state=plan_deploy; detail="通过 fzf --zsh 生成 $init 并写入 fzf-version。"
        PLAN_TOOLS="${PLAN_TOOLS:+$PLAN_TOOLS }fzf"
    elif have apt-get && have dpkg-query && have dpkg-deb &&
        [[ "$(dpkg-query -S "$(command -v fzf)" 2>/dev/null)" == "fzf: $(command -v fzf)" ]]; then
        state=plan_deploy; detail="从本机或 APT 上匹配版本的 fzf 包提取脚本，生成 $init 和 fzf-version。"
        PLAN_TOOLS="${PLAN_TOOLS:+$PLAN_TOOLS }fzf"
    else
        state=plan_skip; detail='当前 fzf 不支持 --zsh，且无法从 APT 提取匹配脚本。已有过期脚本会被清除。'
        PLAN_FZF_UNREADY=1
    fi
    inspect_line "$state" 'fzf Zsh 集成' "$detail"
}

inspect_tool_archive() {
    local tool=$1 version=$2 source=$3 destination="$HOME/.local/bin/$1"
    PLAN_REMOTE=0
    if [[ -e "$destination" || -L "$destination" ]]; then
        inspect_line plan_skip "$tool" "保留现有路径：$destination"
    elif inspect_archive_requirements "$tool"; then
        inspect_remote "$tool" "从 $source 获取并校验 ${version}，部署至 ${destination}。"
    fi
}

inspect_tool_fallback() {
    local tool=$1 already_batched=$2 blocker chain='' note='' release_detail='' release_version version_key=GH_VERSION
    blocker=$(plan_package_blocker "$PACKAGE_MANAGER")
    if [[ -z "$blocker" ]]; then
        if [[ "$PACKAGE_MANAGER" != brew ]]; then note=$(plan_sudo_note); fi
        chain="$PACKAGE_MANAGER 软件包 $(package_name "$tool" "$PACKAGE_MANAGER")$note"
    fi
    if [[ "$PACKAGE_MANAGER" != brew ]] && plan_brew_usable; then
        chain="${chain:+$chain → }brew formula $tool"
    fi
    if [[ -n "$chain" && "$already_batched" == 0 ]]; then
        inspect_line plan_install "$tool" "依次尝试 ${chain}。"
        PLANNED_COMMANDS="${PLANNED_COMMANDS:+$PLANNED_COMMANDS }$tool"
    fi
    if [[ "$OS" == linux && ( "$ARCH" == x86_64 || "$ARCH" == aarch64 ) ]] &&
        { [[ "$tool:$ARCH" != eza:aarch64 ]] || getconf GNU_LIBC_VERSION >/dev/null 2>&1; }; then
        [[ "$tool" != eza ]] || version_key=EZA_VERSION
        release_version=$(read_pin "$version_key") || return 1
        if [[ -n "$chain" ]]; then release_detail='包管理器均未完成时，'; fi
        release_detail="${release_detail}获取并校验 GitHub 发布包 ${release_version}，部署至 $HOME/.local/bin/${tool}。"
        if [[ -e "$HOME/.local/bin/$tool" || -L "$HOME/.local/bin/$tool" ]]; then
            inspect_line plan_skip "$tool 备用发布包" "保留现有路径：$HOME/.local/bin/$tool"
        elif inspect_archive_requirements "$tool 备用发布包"; then
            inspect_remote "$tool 备用发布包" "$release_detail"
            if [[ "$PLAN_REMOTE" == 1 && -z "$chain" ]]; then PLANNED_COMMANDS="${PLANNED_COMMANDS:+$PLANNED_COMMANDS }$tool"; fi
        fi
    elif [[ -z "$chain" ]]; then
        inspect_line plan_skip "$tool" "${blocker}未配置 $OS/$ARCH 的已校验发布包。"
    fi
}

inspect_tool_install() {
    local tool=$1 yq_path=$2 version mirror='' destination source sha256_key=''
    case "$tool" in
        uv)
            if plan_brew_usable; then
                inspect_packages brew uv uv
            elif plan_have curl || plan_have wget; then
                inspect_remote uv "通过 https://astral.sh/uv/install.sh 安装至 $HOME/.local/bin。"
                if [[ "$PLAN_REMOTE" == 1 ]]; then PLANNED_COMMANDS="${PLANNED_COMMANDS:+$PLANNED_COMMANDS }uv"; fi
            else
                inspect_line plan_skip uv '缺少 curl 或 wget，无法下载安装器。'
            fi
            ;;
        modelscope-hub|huggingface-hub)
            if plan_have uv; then
                if [[ "$MIRROR_PROFILE" == cn ]]; then mirror='，使用 TUNA PyPI 和 npmmirror Python 镜像'; fi
                inspect_line plan_install "$tool" "通过 uv tool install 使用 Python >=3.10 隔离安装${mirror}。"
                PLANNED_COMMANDS="${PLANNED_COMMANDS:+$PLANNED_COMMANDS }$tool"
            else
                inspect_line plan_skip "$tool" '缺少 uv。'
            fi
            ;;
        zellij)
            if plan_brew_usable; then
                inspect_packages brew Zellij zellij
            elif [[ "$PACKAGE_MANAGER" == pacman ]]; then
                inspect_packages pacman Zellij zellij
            elif [[ "$ARCH" == x86_64 || "$ARCH" == aarch64 ]]; then
                version=$(read_pin ZELLIJ_VERSION) || return 1
                inspect_tool_archive zellij "$version" GitHub
                if [[ "$PLAN_REMOTE" == 1 ]]; then PLANNED_COMMANDS="${PLANNED_COMMANDS:+$PLANNED_COMMANDS }zellij"; fi
            else
                inspect_line plan_skip Zellij "未配置当前平台的发布包：$OS/$ARCH"
            fi
            ;;
        yq)
            destination="$HOME/.local/bin/yq"
            if plan_brew_usable; then
                inspect_packages brew yq yq
            elif [[ -n "$yq_path" || "$PLAN_CLASH_YQ" == 1 ]]; then
                if [[ -e "$destination" || -L "$destination" ]]; then
                    inspect_line plan_skip yq "保留现有路径：$destination"
                else
                    inspect_line plan_reuse yq "从 ${yq_path:-$XDG_DATA_HOME/clashctl/bin/yq（Clash 就绪后）} 复制到 ${destination}，无需下载。"
                fi
            elif [[ "$ARCH" == x86_64 || "$ARCH" == aarch64 ]]; then
                version=$(read_pin YQ_VERSION) || return 1
                case "$OS:$ARCH" in
                    macos:x86_64) sha256_key=YQ_SHA256_MACOS_X86_64 ;;
                    macos:aarch64) sha256_key=YQ_SHA256_MACOS_AARCH64 ;;
                esac
                if [[ -n "$sha256_key" ]] && ! read_pin "$sha256_key" >/dev/null; then
                    inspect_line plan_skip yq "当前版本没有配置 $OS/$ARCH 的已校验发布包：$version"
                else
                    source=GitHub
                    if [[ "$OS" == linux && "$MIRROR_PROFILE" == cn ]]; then source=Gitee; fi
                    inspect_tool_archive yq "$version" "$source"
                fi
            else
                inspect_line plan_skip yq "未配置当前平台的已校验发布包：$OS/$ARCH"
            fi
            ;;
        gh|eza) inspect_tool_fallback "$tool" 0 ;;
        nvtop)
            if [[ "$OS" == macos && "$ARCH" != aarch64 ]]; then
                inspect_line plan_skip nvtop 'macOS 后端仅支持 Apple GPU。'
            else
                inspect_packages "$PACKAGE_MANAGER" "$tool" "$tool"
            fi
            ;;
        *) inspect_packages "$PACKAGE_MANAGER" "$tool" "$tool" ;;
    esac
}

inspect_tools() {
    local tool cmd path yq_path='' detail
    local selected=() batch=() dedicated=()
    IFS=' ' read -r -a selected < <(printf '%s\n' "$TOOLS")
    [[ "${#selected[@]}" -gt 0 ]] || { log_info '未选择工具。'; return 0; }
    if [[ " $TOOLS " == *' yq '* ]] && clash_yq_reusable "$XDG_DATA_HOME/clashctl/bin/yq"; then
        yq_path="$XDG_DATA_HOME/clashctl/bin/yq"
    fi
    for tool in "${selected[@]}"; do
        cmd=$(tool_command_name "$tool")
        if [[ "$ACTION:$tool:$OS" == status:nvtop:macos && "$ARCH" != aarch64 ]]; then
            inspect_line unavailable nvtop 'macOS 后端仅支持 Apple GPU。'
        elif path=$(resolve_package_command "$cmd"); then
            if [[ "$ACTION" == status ]]; then
                detail=$path
                if [[ "$tool" == yq && -n "$yq_path" ]]; then detail="${detail}；Clash 也提供 $yq_path"; fi
                inspect_line ready "$tool" "$detail"
            else
                inspect_line plan_reuse "$tool" "$path"
            fi
        elif [[ "$ACTION" == status ]]; then
            detail="未找到 $cmd 命令。"
            if [[ "$tool" == yq && -n "$yq_path" ]]; then detail="$detail 可复用 Clash 的 ${yq_path}。"; fi
            inspect_line missing "$tool" "$detail"
        elif tool_uses_package_batch "$tool"; then
            batch+=("$tool")
        else
            dedicated+=("$tool")
        fi
    done
    if [[ "${#batch[@]}" -gt 0 ]]; then
        inspect_packages "$PACKAGE_MANAGER" "tools 批量安装（${batch[*]}）" "${batch[@]}"
        if [[ "$OS" == linux && "$PACKAGE_MANAGER" == brew ]]; then
            for tool in "${batch[@]}"; do
                case "$tool" in gh|eza) inspect_tool_fallback "$tool" 1 || return 1 ;; esac
            done
        fi
    fi
    if [[ "${#dedicated[@]}" -gt 0 ]]; then
        for tool in "${dedicated[@]}"; do inspect_tool_install "$tool" "$yq_path" || return 1; done
    fi
    if [[ " $TOOLS " == *' fzf '* ]]; then inspect_fzf; fi
    if [[ "$ACTION" == dry-run ]]; then
        for tool in uv eza bat fd zoxide zellij huggingface-hub; do
            if [[ " $PLANNED_COMMANDS " == *" $tool "* ]]; then PLAN_TOOLS="${PLAN_TOOLS:+$PLAN_TOOLS }$tool"; fi
        done
    fi
}

inspect_selected_modules() {
    local module blocker='外部代理'
    if [[ "$PROXY_MODE" == clash ]]; then blocker='Clash '; fi
    local order=()
    IFS=' ' read -r -a order < <(printf '%s\n' "$1")
    [[ "${#order[@]}" -gt 0 ]] || return 0
    for module in "${order[@]}"; do
        [[ " $MODULES " == *" $module "* ]] || continue
        if [[ "$ACTION" == dry-run && "$PLAN_BLOCKED" == 1 ]]; then
            inspect_line plan_skip "$module" "${blocker}未就绪时后续模块不会执行。"
            continue
        fi
        printf '\n'
        print_styled '1' "$(module_label "$module") ($module)"
        printf '\n'
        "inspect_$module" || return $?
        if [[ "$ACTION" == dry-run && "$module" == homebrew && "$PLAN_HOMEBREW" == 1 &&
            ( "$OS" == macos || "$PACKAGE_MANAGER" == none ) ]]; then
            PACKAGE_MANAGER=brew
        fi
    done
}

run_status_report() {
    local inspect_count_ready=0 inspect_count_missing=0 inspect_count_drift=0 inspect_count_unavailable=0
    inspect_host_header
    inspect_proxy
    if [[ -z "$MODULES" && "$PROXY_MODE" == none ]]; then log_info '未选择安装模块，无需检查。'; return 0; fi
    inspect_selected_modules "$1" || return $?
    printf '\n总计：已就绪 %s · 未安装 %s · 有差异 %s · 不适用 %s\n' \
        "$inspect_count_ready" "$inspect_count_missing" "$inspect_count_drift" "$inspect_count_unavailable"
}

run_dry_run_report() {
    local inspect_count_plan_reuse=0 inspect_count_plan_install=0 inspect_count_plan_deploy=0 inspect_count_plan_backup=0
    local inspect_count_plan_migrate=0 inspect_count_plan_skip=0 inspect_count_plan_prompt=0 inspect_count_plan_blocked=0
    local PLAN_BLOCKED=0 PLAN_CLASH=0 PLAN_CLASH_YQ=0 PLAN_HOMEBREW=0 PLAN_ANTIDOTE=0 PLAN_ANTIDOTE_LIST=0
    local PLAN_POWERLEVEL10K=0 PLAN_FZF_UNREADY=0 PLAN_REMOTE=0 PLAN_TOOLS='' PLANNED_COMMANDS=''
    local PACKAGE_MANAGER=$PACKAGE_MANAGER
    inspect_host_header
    inspect_proxy
    if [[ -z "$MODULES" && "$PROXY_MODE" == none ]]; then
        log_info '未选择安装模块，无需执行。'
    else
        print_dependency_advisories
        inspect_selected_modules "$1" || return $?
        printf '\n总计：复用 %s · 安装 %s · 部署 %s · 备份并部署 %s · 迁移软链 %s · 跳过 %s · 需确认 %s · 阻止 %s\n' \
            "$inspect_count_plan_reuse" "$inspect_count_plan_install" "$inspect_count_plan_deploy" "$inspect_count_plan_backup" \
            "$inspect_count_plan_migrate" "$inspect_count_plan_skip" "$inspect_count_plan_prompt" "$inspect_count_plan_blocked"
    fi
    printf '演练模式未对系统或文件做出任何修改。\n'
}

inspect_clash() {
    local clash_dir="$XDG_DATA_HOME/clashctl" config_reason='' install_reason='' state=missing
    local detail='' missing_deps='' cmd note='' mihomo_version yq_version commit
    if [[ "$OS" != linux ]]; then
        if [[ "$ACTION" == status ]]; then
            inspect_line unavailable Clash 'clashctl 仅支持 Linux。'
        else
            inspect_line plan_skip Clash 'clashctl 仅支持 Linux。'
        fi
        return 0
    fi

    if [[ "$CLASH_CONFIG_FILE" != /* || ! -f "$CLASH_CONFIG_FILE" || ! -r "$CLASH_CONFIG_FILE" ]]; then
        config_reason="[clash] config_file 必须是可读本地 YAML 文件的绝对路径（当前：${CLASH_CONFIG_FILE:-未填写}）。"
    elif [[ ! -s "$CLASH_CONFIG_FILE" ]]; then
        config_reason="[clash] config_file 为空：$CLASH_CONFIG_FILE"
    fi
    if [[ "$clash_dir" != /* || "$clash_dir" == *[^a-zA-Z0-9_./-]* ]]; then
        install_reason="clashctl 安装路径须为不含空格或特殊字符的绝对路径：$clash_dir"
    elif [[ -L "$clash_dir" || ( -e "$clash_dir" && ! -f "$clash_dir/.clashctl-install" ) ]]; then
        install_reason="保留无法确认归属的安装路径：$clash_dir"
    elif [[ -L "$clash_dir/.clashctl-format" ||
          ( -e "$clash_dir/.clashctl-format" &&
            ( ! -f "$clash_dir/.clashctl-format" || ! -r "$clash_dir/.clashctl-format" ||
              "$(cat "$clash_dir/.clashctl-format")" != 1 ) ) ]]; then
        install_reason="clashctl 数据格式与 format=1 不符：$clash_dir"
    elif [[ -f "$clash_dir/.env" && -f "$clash_dir/.clashctl-format" &&
            ! -e "$clash_dir/.clashctl-incomplete" && ! -e "$clash_dir/.clashctl-uninitialized" &&
            -f "$clash_dir/scripts/cmd/clashctl.sh" && -x "$clash_dir/bin/mihomo" ]] &&
         { [[ -x "$clash_dir/bin/yq" ]] || { have yq && [[ "$(yq --version 2>/dev/null)" == *mikefarah*v4.* ]]; }; }; then
        state=ready
        detail="clashctl、Mihomo 和 yq 已就绪（format=1）：$clash_dir"
    elif [[ -e "$clash_dir" ]]; then
        state=drift
        detail="clashctl 安装不完整：$clash_dir"
    else
        detail="未找到 clashctl：$clash_dir"
    fi
    if [[ "$ACTION" == status ]]; then
        if [[ "${BASH_VERSINFO[0]}" -lt 4 ]]; then
            inspect_line unavailable 'Clash / Bash' "需要 Bash 4 或更高版本，当前为 ${BASH_VERSION}。"
        else
            inspect_line ready 'Clash / Bash' "$BASH_VERSION"
        fi
        if [[ -n "$config_reason" ]]; then
            if [[ -z "$CLASH_CONFIG_FILE" || ( ! -e "$CLASH_CONFIG_FILE" && ! -L "$CLASH_CONFIG_FILE" ) ]]; then
                inspect_line missing 'Clash / config_file' "$config_reason"
            else
                inspect_line drift 'Clash / config_file' "$config_reason"
            fi
        else
            inspect_line ready 'Clash / config_file' "$CLASH_CONFIG_FILE"
        fi
        if [[ -n "$install_reason" ]]; then
            inspect_line drift Clash "$install_reason"
        else
            inspect_line "$state" Clash "$detail"
        fi
        return 0
    fi

    if [[ -n "$config_reason" ]]; then
        detail=$config_reason
    elif [[ "${BASH_VERSINFO[0]}" -lt 4 ]]; then
        detail="clashctl 需要 Bash 4 或更高版本，当前为 ${BASH_VERSION}。"
    elif [[ -n "$install_reason" ]]; then
        detail=$install_reason
    elif [[ "$state" != ready && "$ARCH" != x86_64 && "$ARCH" != aarch64 ]]; then
        detail="Gitee 安装包不支持当前架构：$ARCH"
    elif [[ "$state" != ready && "$ALLOW_REMOTE" == 0 && ( "$INTERACTIVE" == 0 || "$REMOTE_AUTH_DECIDED" == 1 ) ]]; then
        detail='clashctl 尚未就绪，本次未授权直接上游下载。'
    else
        for cmd in curl tar gzip unzip sha256sum shuf od timeout; do
            have "$cmd" || missing_deps="${missing_deps:+$missing_deps }$cmd"
        done
        have ss || have netstat || missing_deps="${missing_deps:+$missing_deps }ss"
        have ip || have hostname || missing_deps="${missing_deps:+$missing_deps }ip"
        if [[ -n "$missing_deps" ]]; then note=$(plan_package_blocker "$PACKAGE_MANAGER"); fi
        if [[ -n "$note" ]]; then
            detail="${note}无法准备 Clash 的前置依赖：$missing_deps"
        else
            if [[ -n "$missing_deps" ]]; then
                note="先通过 $PACKAGE_MANAGER 准备 $missing_deps"
                if [[ "$PACKAGE_MANAGER" != brew ]]; then note+=$(plan_sudo_note); fi
                note="${note}。"
                PLANNED_COMMANDS="${PLANNED_COMMANDS:+$PLANNED_COMMANDS }$missing_deps"
            fi
            if [[ "$state" == ready ]]; then
                inspect_line plan_reuse Clash "${note}复用 ${clash_dir}，导入 $CLASH_CONFIG_FILE 并启动代理，安装结束后停止。"
            else
                commit=$(read_pin CLASHCTL_COMMIT) || return 1
                mihomo_version=$(read_pin MIHOMO_VERSION) || return 1
                yq_version=$(read_pin YQ_VERSION) || return 1
                inspect_remote Clash "${note}从 Gitee 安装 clashctl ${commit:0:7}、Mihomo $mihomo_version 和 yq $yq_version 至 ${clash_dir}，导入 $CLASH_CONFIG_FILE 并启动代理。"
                PLAN_CLASH_YQ=$PLAN_REMOTE
            fi
            PLAN_CLASH=1
            if [[ "$PROXY_ON_FAILURE" == continue ]]; then log_info 'Clash 未就绪时，后续模块将按无代理继续安装。'; fi
            return 0
        fi
    fi
    if [[ "$PROXY_ON_FAILURE" == fail ]]; then
        inspect_line plan_blocked Clash "$detail"
        PLAN_BLOCKED=1
    else
        inspect_line plan_skip Clash "$detail 后续模块将按无代理继续安装。"
    fi
}

inspect_homebrew() {
    local state=unavailable prefix brew_bin='' variant='' conflict='' reason='' parent note=''
    case "$OS:$ARCH" in
        macos:aarch64) prefix=/opt/homebrew ;;
        macos:*) prefix=/usr/local ;;
        *)
            prefix=/home/linuxbrew/.linuxbrew
            if [[ "$HOMEBREW_USER_PREFIX" == 1 ]]; then
                prefix="$HOME/.linuxbrew"
                variant='（个人目录）'
            fi
            ;;
    esac
    if [[ "$USER_ID" == 0 ]]; then
        reason='当前以 root 身份运行。'
    elif brew_bin=$(find_brew); then
        state=ready
    elif [[ "$OS" == linux && "$IN_CONTAINER" == 1 ]]; then
        reason='当前为 Linux 容器。'
    elif [[ "$ARCH" != x86_64 && "$ARCH" != aarch64 ]]; then
        reason="安装模块不支持当前架构：$ARCH"
    else
        state=missing
        if [[ -e "$prefix" || -L "$prefix" ]]; then
            if [[ -n "$variant" || ! -d "$prefix" ]]; then
                conflict="；目标路径已存在且有冲突：$prefix"
            fi
        fi
    fi
    if [[ "$ACTION" == status ]]; then
        case "$state" in
            ready) inspect_line ready Homebrew "$brew_bin" ;;
            unavailable) inspect_line unavailable Homebrew "$reason" ;;
            missing) inspect_line missing Homebrew "目标前缀：$prefix$variant$conflict" ;;
        esac
        return 0
    fi
    case "$state" in
        ready)
            inspect_line plan_reuse Homebrew "$brew_bin"
            PLAN_HOMEBREW=1
            return 0
            ;;
        unavailable)
            inspect_line plan_skip Homebrew "$reason"
            return 0
            ;;
    esac
    if ! plan_have git || ! plan_have curl; then
        reason='缺少安装依赖 git 或 curl。'
    elif [[ "$OS" == macos ]] && ! xcode-select -p >/dev/null 2>&1; then
        reason='未找到 Xcode Command Line Tools。'
    elif [[ "$OS" == linux ]] && ! getconf GNU_LIBC_VERSION >/dev/null 2>&1; then
        reason='未检测到所需的 glibc 环境。'
    elif [[ "$OS" == linux ]] && { ! have make || { ! have gcc && ! have clang; }; }; then
        reason='缺少 make 或 C 编译器（gcc / clang）。'
    elif [[ -n "$conflict" ]]; then
        reason='目标路径冲突，保留已有路径。'
    elif [[ -z "$variant" ]]; then
        parent=$prefix
        while [[ ! -e "$parent" && "$parent" != / ]]; do
            parent="${parent%/*}"
            parent=${parent:-/}
        done
        if [[ ! -w "$parent" ]]; then
            if [[ "$HAS_SUDO" == 0 ]]; then
                reason='当前用户不是 root，且没有 sudo。'
            else
                note=$(plan_sudo_note)
            fi
        fi
    fi
    if [[ -n "$reason" ]]; then
        inspect_line plan_skip Homebrew "$reason 目标前缀：$prefix$variant"
    else
        if [[ "$MIRROR_PROFILE" == cn ]]; then variant="${variant}（USTC 镜像）"; fi
        inspect_remote Homebrew "安装至 $prefix$variant$note"
        PLAN_HOMEBREW=$PLAN_REMOTE
    fi
}

inspect_ssh_login() {
    local hook_script="$XDG_CONFIG_HOME/oh-my-devboom/ssh-login.bash" profile hook_line
    if [[ "$ACTION" == dry-run && " $PLANNED_COMMANDS " != *' zsh '* ]] && ! find_usable_zsh >/dev/null; then
        inspect_line plan_skip 'SSH 登录兜底' '未找到可执行的 Zsh。'
        return 0
    fi
    inspect_config_copy "$ROOT_DIR/config/shell/ssh-login.bash" "$hook_script" 1 || return 0
    profile=$(ssh_login_profile)
    hook_line=$(ssh_login_hook_line "$hook_script")
    inspect_startup_file "$profile" "$profile" "$hook_line" '在文件末尾添加 SSH 登录兜底配置行。' || return 0
}

inspect_shell() {
    load_shell_helpers
    local account='' current_shell='' target='' reason='' detail='' note='' known=0
    local shells_file=${SHELLS_FILE:-/etc/shells}
    if account=$(id -un 2>/dev/null) && current_shell=$(read_login_shell "$account" 2>/dev/null); then known=1; fi
    if [[ "$current_shell" == */zsh && -f "$current_shell" && -x "$current_shell" ]]; then
        if [[ "$ACTION" == status ]]; then
            inspect_line ready '登录 Shell' "$account 已使用 ${current_shell}。"
        else
            inspect_line plan_reuse '登录 Shell' "$account 已使用 ${current_shell}。"
        fi
        if [[ "$ACTION" == status && "$SHELL_SSH_FALLBACK" == 1 ]]; then inspect_ssh_login; fi
        return 0
    fi

    target=$(find_registered_zsh "$shells_file") || :
    detail="当前：${current_shell:-无法读取}；已登记的可执行 Zsh：${target:-未找到}（${shells_file}）。"
    if [[ "$ACTION" == status ]]; then
        inspect_line missing '登录 Shell' "$detail"
        if [[ "$SHELL_SSH_FALLBACK" == 1 ]]; then inspect_ssh_login; fi
        return 0
    fi
    if [[ "$known" == 0 ]]; then
        inspect_line plan_skip '登录 Shell' '无法读取当前账户或登录 Shell。'
        return 0
    fi
    if [[ ! -r "$shells_file" ]]; then
        reason="无法读取已登记的 Shell 列表：$shells_file"
    elif [[ -z "$target" && ( "$OS" != linux || " $PLANNED_COMMANDS " != *' zsh '* ) ]]; then
        reason="未在 $shells_file 中找到已登记且可执行的 Zsh。"
    elif ! have chsh; then
        reason='未找到 chsh 命令。'
    elif [[ "$USER_ID" != 0 && "$INTERACTIVE" == 0 && "$HAS_SUDO" == 0 ]]; then
        reason='当前用户不是 root，且没有 sudo。'
    else
        note=$(plan_sudo_note)
        if [[ -n "$target" ]]; then
            inspect_line plan_deploy '登录 Shell' "使用 chsh 将 $account 的登录 Shell 从 ${current_shell:-空} 设为 $target${note}。"
        else
            inspect_line plan_deploy '登录 Shell' "若前序模块安装的 Zsh 在 $shells_file 登记，使用 chsh 将 $account 的登录 Shell 设为该路径${note}。"
        fi
        return 0
    fi
    inspect_line plan_skip '登录 Shell' "$reason"
    if [[ "$SHELL_SSH_FALLBACK" == 1 ]]; then inspect_ssh_login; fi
}

inspect_config_copy() {
    local source_file=$1 destination=$2 regular_only=${3:-0} suffix=${4:-}
    if [[ "$ACTION" == status ]]; then
        if [[ ! -e "$destination" && ! -L "$destination" ]]; then
            inspect_line missing "$destination" '尚未部署。'
        elif [[ ! -L "$destination" && -f "$destination" && -r "$destination" ]] &&
            cmp -s "$source_file" "$destination"; then
            inspect_line ready "$destination" '内容与仓库配置相同。'
        else
            inspect_line drift "$destination" '配置内容有差异，或目标为软链接、非普通文件或不可读。'
        fi
    elif [[ ! -f "$source_file" || ! -r "$source_file" ]]; then
        inspect_line plan_blocked "$destination" "配置源文件不存在或不可读：$source_file"
        return 2
    elif [[ "$regular_only" == 1 && ( -L "$destination" || ( -e "$destination" && ! -f "$destination" ) ) ]]; then
        inspect_line plan_skip "$destination" '保留软链接或非普通文件。'
        return 2
    elif [[ -L "$destination" && -f "$destination" ]]; then
        inspect_line plan_migrate "$destination" '转换为普通文件并保留链接指向的内容。'
    elif [[ -f "$destination" ]] && cmp -s "$source_file" "$destination"; then
        inspect_line plan_reuse "$destination" '内容与仓库配置相同。'
    elif [[ -e "$destination" || -L "$destination" ]]; then
        if [[ "$CONFLICT_POLICY" == backup ]]; then
            inspect_line plan_backup "$destination" "备份现有目标后复制 $source_file$suffix"
        else
            inspect_line plan_skip "$destination" 'conflict=skip，保留已有目标。'
            return 2
        fi
    else
        inspect_line plan_deploy "$destination" "复制 $source_file$suffix"
    fi
}

inspect_startup_file() {
    local destination=$1 label=$2 line=$3 action_detail=$4 regex=${5:-}
    local state detail
    if [[ -L "$destination" || ( -e "$destination" && ! -f "$destination" ) ]]; then
        state=drift; detail='目标是软链接或非普通文件。'
    elif [[ ! -f "$destination" ]]; then
        state=missing; detail='文件尚未创建。'
    elif [[ ! -r "$destination" || ( "$ACTION" == dry-run && ! -w "$destination" ) ]]; then
        state=drift; detail='无法读取或修改目标。'
    elif grep -Fqx -- "$line" "$destination" ||
        { [[ -n "$regex" ]] && grep -Eq -- "$regex" "$destination"; }; then
        state=ready; detail='启动配置行已存在。'
    else
        state=drift; detail='缺少启动配置行。'
        if [[ "$ACTION" == dry-run ]]; then
            inspect_line plan_deploy "$label" "$action_detail"
            return 0
        fi
    fi
    if [[ "$ACTION" == dry-run ]]; then
        case "$state" in
            ready) state=plan_reuse ;;
            missing) state=plan_deploy; detail=$action_detail ;;
            drift) state=plan_skip ;;
        esac
    fi
    inspect_line "$state" "$label" "$detail"
}

inspect_dotfiles() {
    local pair component source destination ready preserved reason hint future
    local planned_commands='' planned_modules='' fzf_init_unready=0 tool state regular_only suffix
    load_dotfiles_helpers
    if [[ "$ACTION" == dry-run ]]; then
        fzf_init_unready=$PLAN_FZF_UNREADY
        [[ "$PLAN_HOMEBREW" != 1 ]] || planned_commands=brew
        [[ "$PLAN_ANTIDOTE" != 1 ]] || planned_modules="$planned_modules antidote"
        [[ "$PLAN_POWERLEVEL10K" != 1 ]] || planned_modules="$planned_modules powerlevel10k"
        [[ "$PLAN_CLASH" != 1 ]] || planned_modules="$planned_modules clash"
        # The preview tracks selected tool names; fragments check the resulting commands.
        local tools=()
        IFS=' ' read -r -a tools < <(printf '%s\n' "$PLAN_TOOLS")
        if [[ "${#tools[@]}" -gt 0 ]]; then
            for tool in "${tools[@]}"; do
                case "$tool" in
                    huggingface-hub) tool=hf ;;
                    fd) [[ "$PACKAGE_MANAGER" != apt-get ]] || tool=fdfind ;;
                esac
                planned_commands="$planned_commands $tool"
            done
        fi
    fi
    [[ "${#DOTFILE_PAIRS[@]}" -gt 0 ]] || return 0
    for pair in "${DOTFILE_PAIRS[@]}"; do
        describe_dotfile "$pair" || continue
        regular_only=0 suffix=''
        case "$pair" in
            zshenv)
                inspect_startup_file "$destination" "$destination" "$DOTFILE_ZSHENV_LINE" \
                    '写入 skip_global_compinit 设置到启动文件开头。' "$DOTFILE_ZSHENV_MATCH"
                continue
                ;;
            homebrew-env|uv) regular_only=1 ;;
            plugin-list)
                if [[ "$ACTION" == dry-run && "$PLAN_ANTIDOTE_LIST" == 1 ]]; then
                    inspect_line plan_reuse "$destination" 'antidote 模块将准备插件清单。'
                    continue
                fi
                ;;
        esac
        if [[ "$future" == 1 ]]; then
            case "$component" in
                homebrew|antidote|powerlevel10k|clash) suffix="（$component 模块完成后）" ;;
                *) suffix='（tools 模块完成后）' ;;
            esac
        fi
        if [[ "$ready" == 1 || ( "$regular_only" == 0 && -L "$destination" && -f "$destination" ) ]]; then
            inspect_config_copy "$source" "$destination" "$regular_only" "$suffix" || :
        elif [[ -n "$preserved" ]]; then
            if [[ "$pair" == fd ]]; then
                destination=fd
                if [[ "$ACTION" == status ]]; then state=ready; else state=plan_reuse; fi
            elif [[ "$ACTION" == status ]]; then
                if [[ -f "$destination" && -r "$destination" ]]; then state=ready; else state=drift; fi
            elif [[ -f "$destination" && -r "$destination" ]]; then
                state=plan_reuse
            else
                state=plan_skip
            fi
            inspect_line "$state" "$destination" "$preserved"
        elif [[ -n "$reason" ]]; then
            if [[ "$ACTION" == status ]]; then
                inspect_line unavailable "$destination" "$reason"
            elif [[ "$DOTFILES_EXPLICIT" == 1 ]]; then
                inspect_line plan_skip "$destination" "$reason"
            fi
        fi
    done
}
