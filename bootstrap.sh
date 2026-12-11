#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
source "$ROOT_DIR/lib/common.sh"
source "$ROOT_DIR/lib/system.sh"
source "$ROOT_DIR/lib/packages.sh"
source "$ROOT_DIR/lib/config.sh"
source "$ROOT_DIR/lib/install_config.sh"
source "$ROOT_DIR/lib/tool_releases.sh"
# shellcheck source=/dev/null
source "$ROOT_DIR/lib/proxy.sh"
# Checked independently to keep ShellCheck from reanalyzing reports in each caller.
# shellcheck source=/dev/null
source "$ROOT_DIR/lib/inspect.sh"
# shellcheck source=/dev/null
source "$ROOT_DIR/lib/ui.sh"
# shellcheck source=/dev/null
source "$ROOT_DIR/lib/plan_editor.sh"

usage() {
    cat <<'EOF'
Usage: ./bootstrap.sh [options]

Set up a personal development environment on Linux or macOS (Bash 3.2+).

  --config FILE     Installation settings (default: config/default.conf)
  --modules LIST    Override modules: clash,base,homebrew,antidote,powerlevel10k,tools,dotfiles,shell
                    Comma-separated names, all, or none.
  --tools LIST      Override tools: uv,fzf,rg,bat,eza,tree,zoxide,zellij,nvtop,jq,yq,fd,gh,
                    modelscope-hub,huggingface-hub (automatically include uv).
                    Comma-separated names, or all. Requires the tools module.
  --dotfiles LIST   Select configuration components: zshrc,zshenv,git,homebrew,uv,clash,eza,
                    bat,fd,zellij,huggingface-hub,fzf,zoxide,antidote,powerlevel10k.
                    Comma-separated names, or all (default). Requires dotfiles.
  --status          Inspect the selected modules and current environment (read-only)
  --dry-run         Preview actions for the selected configuration and live host (read-only)
  -v, --verbose     Stream command output and installation progress
  --plain           Use line-oriented installation progress
  --log-file FILE   Write the installation log to FILE
  --non-interactive Run without prompts; required for installs with non-terminal stdin
  --skip-remote     Skip steps that require upstream download authorization
  --allow-remote    Authorize direct upstream downloads and execution:
                    clashctl and its Mihomo/yq components;
                    Homebrew/uv installers and personal Linuxbrew;
                    Antidote, use-omz and Oh My Zsh Git;
                    Zsh completions, suggestions and highlighting;
                    Powerlevel10k theme and gitstatusd; Zellij and yq release
                    binaries; gh and eza release fallbacks on Linux.
                    Package-manager installs and local config copies are unaffected.
  --conflict POLICY Override config conflicts: skip or backup before copying
  --mirror-profile PROFILE  Override mirror profile: direct or cn
  --proxy-mode MODE Select none (default), env, custom or Linux-managed clash
  --clash-config FILE  Set the absolute path to the local Clash YAML
  --proxy-url URL   Set the proxy URL (http, https, socks5 or socks5h)
  --proxy-start CMD Start an existing proxy with Bash (implies custom)
  --proxy-stop CMD  Stop the custom proxy on exit (optional)
  --proxy-on-failure POLICY  Continue without the proxy (default: continue), or fail
  --list-modules    Describe modules and exit
  -h, --help        Show this help and exit

Examples:
  ./bootstrap.sh
  ./bootstrap.sh --config config/local.conf
  ./bootstrap.sh --non-interactive --modules dotfiles
  ./bootstrap.sh --config config/local.conf --non-interactive --allow-remote --modules all --tools all
  ./bootstrap.sh --non-interactive --modules dotfiles --conflict backup
  ./bootstrap.sh --non-interactive --modules dotfiles --dotfiles homebrew,huggingface-hub --conflict backup

Command-line options override the selected config regardless of argument order.
In the full-screen plan, use the arrow keys to move, Space to toggle a
selection, and Enter to confirm or open the selected action. During
installation, type e and press Enter to edit the remaining stages.
Status and dry-run work with non-terminal stdin without --non-interactive.
EOF
}

list_modules() {
    cat <<'EOF'
clash      Enable Clash from a local YAML file; stop it when done (Linux only)
base       Install git, curl, wget, vim, unzip and zsh
homebrew   Install Homebrew when its host requirements are met
antidote   Install Antidote and initialize the Zsh plugin list
powerlevel10k Install the Powerlevel10k Zsh prompt
tools      Install selected optional developer tools
dotfiles   Copy base configuration and settings for available components
shell      Set the current account's login shell to Zsh
EOF
}

parse_args() {
    local modules_override='' tools_override='' dotfiles_override='' conflict_override='' remote_override=''
    local mirror_override='' inspect_action='' dotfiles_explicit=0 clash_config_override=''
    local proxy_url_override='' proxy_start_override='' proxy_stop_override='' legacy_clash=0
    CLI_PROXY_MODE='' CLI_PROXY_ON_FAILURE=''
    CONFIG_FILE="$ROOT_DIR/config/default.conf"
    INTERACTIVE=1
    ACTION=install
    UI_VERBOSE=0 UI_PLAIN=0 UI_LOG_FILE_EXPLICIT='' REMOTE_AUTH_DECIDED=0
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --config|--modules|--tools|--dotfiles|--conflict|--mirror-profile|--log-file|\
            --proxy-mode|--proxy-url|--proxy-start|--proxy-stop|--proxy-on-failure|--clash-config)
                if [ "$#" -lt 2 ] || [ -z "$2" ] || [[ $2 == --* ]]; then
                    log_error "$1 requires a value"; return 1
                fi
                case "$1" in
                    --config) CONFIG_FILE=$2 ;;
                    --log-file) UI_LOG_FILE_EXPLICIT=$2 ;;
                    --proxy-mode) CLI_PROXY_MODE=$2 ;;
                    --clash-config)
                        if [[ "$2" != /* ]]; then log_error '--clash-config requires an absolute path'; return 1; fi
                        clash_config_override=$2
                        ;;
                    --proxy-url) proxy_url_override=$2 ;;
                    --proxy-start) proxy_start_override=$2 ;;
                    --proxy-stop) proxy_stop_override=$2 ;;
                    --proxy-on-failure) CLI_PROXY_ON_FAILURE=$2 ;;
                    --modules|--tools|--dotfiles)
                        local item values=$2 choices
                        if [[ "$1" == --modules && "$values" == none ]]; then
                            modules_override=none
                            shift 2
                            continue
                        fi
                        case "$1" in
                            --modules) choices=$AVAILABLE_MODULES ;;
                            --tools) choices=$AVAILABLE_TOOLS ;;
                            --dotfiles) choices=$AVAILABLE_DOTFILES ;;
                        esac
                        [[ "$values" != all ]] || values=${choices// /,}
                        case "$values" in
                            ,*|*,|*,,*|*[!a-z0-9_,-]*) log_error "Invalid list: $values"; return 1 ;;
                        esac
                        local selected=''
                        for item in ${values//,/ }; do
                            case " $choices " in
                                *" $item "*) ;;
                                *) log_error "Unknown selection for $1: $item"; return 1 ;;
                            esac
                            case " $selected " in *" $item "*) ;; *) selected="${selected:+$selected }$item" ;; esac
                        done
                        case "$1" in
                            --modules) modules_override=$selected ;;
                            --tools) tools_override=$selected ;;
                            --dotfiles)
                                dotfiles_override=$selected
                                if [[ "$2" == all ]]; then dotfiles_explicit=0; else dotfiles_explicit=1; fi
                                ;;
                        esac
                        ;;
                    --conflict)
                        case "$2" in skip|backup) conflict_override=$2 ;; *) log_error "Unknown conflict policy: $2"; return 1 ;; esac
                        ;;
                    --mirror-profile)
                        case "$2" in direct|cn) mirror_override=$2 ;; *) log_error "--mirror-profile must be direct or cn: $2"; return 1 ;; esac
                        ;;
                esac
                shift 2
                ;;
            --non-interactive) INTERACTIVE=0; shift ;;
            --allow-remote) remote_override=1; shift ;;
            --skip-remote) remote_override=0; shift ;;
            -v|--verbose) UI_VERBOSE=1; shift ;;
            --plain) UI_PLAIN=1; shift ;;
            --status|--dry-run)
                if [[ -n "$inspect_action" && "$inspect_action" != "${1#--}" ]]; then
                    log_error '--status and --dry-run cannot be combined'
                    return 1
                fi
                inspect_action=${1#--}
                shift
                ;;
            --list-modules) ACTION=list; shift ;;
            -h|--help) ACTION=help; shift ;;
            *) log_error "Unknown argument: $1 (see --help)"; return 1 ;;
        esac
    done
    [[ "$ACTION" == install ]] || return 0
    ACTION=${inspect_action:-install}
    load_install_config "$CONFIG_FILE" || return 1
    if [[ " $MODULES " == *' clash '* ]]; then
        case "$PROXY_MODE" in
            none|'') legacy_clash=1 ;;
            env|custom)
                log_error "$CONFIG_FILE: [modules] clash = true conflicts with [proxy] mode = $PROXY_MODE"
                return 1
                ;;
        esac
    fi
    if [[ "$modules_override" == none ]]; then MODULES=''
    elif [[ -n "$modules_override" ]]; then MODULES=$modules_override; fi
    [[ -z "$tools_override" ]] || TOOLS=$tools_override
    if [[ -n "$dotfiles_override" ]]; then
        case " $MODULES " in
            *' dotfiles '*) DOTFILES=$dotfiles_override; DOTFILES_EXPLICIT=$dotfiles_explicit ;;
            *) log_error '--dotfiles requires the dotfiles module'; return 1 ;;
        esac
    fi
    [[ -z "$conflict_override" ]] || CONFLICT_POLICY=$conflict_override
    [[ -z "$mirror_override" ]] || MIRROR_PROFILE=$mirror_override
    [[ -z "$clash_config_override" ]] || CLASH_CONFIG_FILE=$clash_config_override
    if [[ -n "$remote_override" ]]; then
        ALLOW_REMOTE=$remote_override
        REMOTE_AUTH_DECIDED=1
    fi
    normalize_hub_tools
    if [[ -n "$proxy_url_override" ]]; then set_proxy_setting url "$proxy_url_override" --proxy-url || return 1; fi
    if [[ -n "$CLI_PROXY_ON_FAILURE" ]]; then
        set_proxy_setting on_failure "$CLI_PROXY_ON_FAILURE" --proxy-on-failure || return 1
    fi
    [[ -z "$proxy_start_override" ]] || PROXY_START_CMD=$proxy_start_override
    [[ -z "$proxy_stop_override" ]] || PROXY_STOP_CMD=$proxy_stop_override
    if [[ -n "$CLI_PROXY_MODE" ]]; then
        set_proxy_setting mode "$CLI_PROXY_MODE" --proxy-mode || return 1
        if [[ "$PROXY_MODE" != clash && " $modules_override " == *' clash '* ]]; then
            log_error "--modules clash conflicts with --proxy-mode $PROXY_MODE"
            return 1
        fi
    elif [[ "$legacy_clash" == 1 ]]; then
        PROXY_MODE=clash
    elif [[ -n "$proxy_start_override" ]]; then
        PROXY_MODE=custom
    elif [[ -n "$proxy_url_override" && "${PROXY_MODE:-none}" == none ]]; then
        PROXY_MODE='env'
    elif [[ "${PROXY_MODE:-none}" == none && " $MODULES " == *' clash '* ]]; then
        PROXY_MODE=clash
    else
        PROXY_MODE=${PROXY_MODE:-none}
    fi
    if [[ "$PROXY_MODE" == clash ]]; then
        [[ " $MODULES " == *' clash '* ]] || MODULES="clash${MODULES:+ $MODULES}"
    elif [[ " $MODULES " == *' clash '* ]]; then
        MODULES=" $MODULES "
        MODULES=${MODULES/ clash / }
        MODULES=${MODULES# }
        MODULES=${MODULES% }
    fi
    if [[ "$PROXY_MODE" == custom && "$PROXY_START_CMD" != *[![:space:]]* ]]; then
        log_error 'Custom proxy mode requires [proxy] start_cmd or --proxy-start'
        return 1
    fi
    if [[ -n "$proxy_stop_override" && -z "$PROXY_START_CMD" && "$PROXY_MODE" != custom ]]; then
        log_error '--proxy-stop requires a custom proxy start_cmd or --proxy-start'
        return 1
    fi
    return 0
}

modules_may_install_homebrew() {
    [[ " $MODULES " == *' homebrew '* && "$USER_ID" != 0 &&
        ( "$OS" == macos || "$IN_CONTAINER" == 0 ) ]] && ! find_brew >/dev/null
}

modules_may_need_remote() {
    local tool MODULES=${1-$MODULES}
    case " $MODULES " in
        *' antidote '*|*' powerlevel10k '*) return 0 ;;
    esac
    if [[ "$OS" == linux && " $MODULES " == *' clash '* ]] || modules_may_install_homebrew; then return 0; fi
    [[ " $MODULES " == *' tools '* ]] || return 1
    for tool in $TOOLS; do
        have "$tool" && continue
        case "$OS:$tool" in
            linux:gh|linux:eza) return 0 ;;
            *:zellij) [[ "$PACKAGE_MANAGER" != pacman ]] || continue ;;
            *:uv|*:yq) ;;
            *) continue ;;
        esac
        if [[ "$USER_ID" == 0 ]] || ! have brew; then return 0; fi
    done
    return 1
}

modules_may_need_sudo() {
    if [[ "$PROXY_MODE" == custom && " $PROXY_START_CMD $PROXY_STOP_CMD " == *sudo* ]]; then return 0; fi
    if [[ "$OS" == linux && "$PACKAGE_MANAGER" != none && "$PACKAGE_MANAGER" != brew ]]; then
        case " $MODULES " in
            *' clash '*|*' base '*|*' antidote '*|*' powerlevel10k '*) return 0 ;;
            *' tools '*) if [[ -n "$TOOLS" ]]; then return 0; fi ;;
        esac
    fi
    [[ "$OS" == macos || "$HOMEBREW_USER_PREFIX" == 0 ]] && modules_may_install_homebrew
}

print_install_plan() {
    local module
    printf '配置    %s\n' "$CONFIG_FILE"
    printf '\n'
    print_styled '1' '安装清单'
    printf '（已有组件按模块规则复用或补齐配置）\n'
    for module in $1; do
        case " $MODULES " in *" $module "*) ;; *) continue ;; esac
        case "$module" in
            clash) printf '  clash: clashctl、Mihomo、yq（Linux；配置：%s）\n' "${CLASH_CONFIG_FILE:-未填写 [clash] config_file}" ;;
            base) printf '  base: git、curl、wget、vim、unzip、zsh\n' ;;
            homebrew)
                printf '  homebrew: Homebrew（不满足安装条件时跳过）\n'
                if [[ "$HOMEBREW_USER_PREFIX" == 1 ]]; then
                    printf '    Linux 非 root 宿主机使用个人目录：%s/.linuxbrew\n' "$HOME"
                fi
                ;;
            antidote) printf '  antidote: Antidote 与插件清单（按清单准备插件）\n' ;;
            powerlevel10k) printf '  powerlevel10k: Powerlevel10k、gitstatusd\n' ;;
            tools) printf '  tools: %s\n' "${TOOLS:-未选择工具}" ;;
            dotfiles) printf '  dotfiles: %s（按组件就绪情况部署）\n' "$DOTFILES" ;;
            shell)
                printf '  shell: 将当前执行账户的默认登录 Shell 设为 Zsh（chsh）\n'
                if [[ "$SHELL_SSH_FALLBACK" == 1 ]]; then
                    printf '    chsh 无法完成时，为符合条件的交互式 SSH Bash 登录配置 Zsh 切换。\n'
                fi
                ;;
        esac
    done
    case " $MODULES " in *' tools '*) ;; *) log_info '可选开发工具：未启用 tools 模块。' ;; esac
    if [[ " $MODULES " == *' tools '* ]]; then
        case " $TOOLS " in
            *' modelscope-hub '*|*' huggingface-hub '*)
                log_info 'Hub 工具使用 uv 隔离安装；复用 Python >=3.10，缺失时由 uv 下载。'
                ;;
        esac
    fi
    printf '\n配置冲突策略：%s' "$CONFLICT_POLICY"
    case "$CONFLICT_POLICY" in
        skip) printf '（保留已有文件）\n' ;;
        backup) printf '（备份后部署）\n' ;;
    esac
    case "$MIRROR_PROFILE" in
        cn) log_info '镜像配置：国内镜像（USTC / TUNA / npmmirror）' ;;
        direct) log_info '镜像配置：直连上游' ;;
    esac
    if [[ -n "$GITHUB_PROXY" ]]; then
        log_info "GitHub 加速前缀：$GITHUB_PROXY"
    else
        log_info 'GitHub 下载：使用当前网络，未设置加速前缀。'
    fi
    log_info "Git 下载超时：${GIT_TIMEOUT} 秒"
    log_info '上游下载授权范围：clashctl 及其 Mihomo/yq 组件；Homebrew/uv 安装脚本；Antidote、use-omz、Oh My Zsh Git 及补全、自动建议、语法高亮插件；Powerlevel10k 主题、gitstatusd、Zellij 和 yq 发布包、Linux 的 gh/eza 备用发布包。'
    if [[ "$HOMEBREW_USER_PREFIX" == 1 && " $MODULES " == *' homebrew '* ]]; then
        log_info '个人 Linuxbrew 的仓库克隆也需要上游下载授权。'
    fi
    if [[ "$ALLOW_REMOTE" == 1 ]]; then
        log_info '上述内容：已授权直接下载并执行或加载。'
    elif [[ "$REMOTE_AUTH_DECIDED" == 1 ]]; then
        log_info '上述内容：本次跳过需要授权的上游下载。'
    elif [[ "$INTERACTIVE" == 1 ]]; then
        log_info '上述内容：未预先授权；可在确认计划时统一授权或跳过上游下载。'
    else
        log_info '上述内容：未授权，将跳过对应的直接下载安装步骤。'
    fi
    log_info '包管理器安装、本地配置部署不受此授权限制；已安装的组件仍可复用。'
    print_proxy_config
    if [[ "$PROXY_MODE" == clash ]]; then
        log_info 'Linux 上先启用 Clash，成功后取消 GitHub 加速前缀，安装结束时关闭内核。macOS 跳过 Clash。'
    fi
    if [[ "$PROXY_MODE" != none ]]; then
        if [[ "$PROXY_ON_FAILURE" == fail ]]; then
            log_info '代理未就绪时停止后续安装。'
        else
            log_info '代理未就绪时按无代理继续后续安装。'
        fi
    fi
    print_dependency_advisories
}

# The editor works on the effective configuration in this shell. The caller
# retains the last confirmed selection while reviewing a mid-install edit.
confirm_install_plan() {
    local order=$1 runtime=$2 answer module selected line notice='' draft_remote=$ALLOW_REMOTE
    local action focus=apply shown_proxy=$PROXY_MODE apply cancel i UI_MENU_CURSOR=0 actions=()
    if [[ "$UI_PAGED" == 0 ]]; then
        if [[ "$ALLOW_REMOTE" == 0 && "$REMOTE_AUTH_DECIDED" == 0 ]] && modules_may_need_remote; then
            printf '继续安装并授权上游下载？[y/s/N]（s 跳过上游下载） '
            IFS= read -r answer || return 1
            case "$answer" in
                y|Y|yes|YES) ALLOW_REMOTE=1 ;;
                s|S|skip|SKIP) ;;
                *) return 1 ;;
            esac
        else
            printf '按以上配置继续安装？[y/N] '
            IFS= read -r answer || return 1
            case "$answer" in y|Y|yes|YES) ;; *) return 1 ;; esac
        fi
        REMOTE_AUTH_DECIDED=1
        return 0
    fi

    if [[ "$runtime" == 1 ]]; then
        apply='应用后续计划' cancel='放弃修改，继续原计划'
        edit_install_plan "$order" "$runtime" || return 1
    else
        apply='开始安装' cancel='取消安装'
    fi
    while :; do
        if [[ "$runtime" == 0 && "$PROXY_MODE" != "$shown_proxy" ]]; then
            PROXY_ACTIVE=0 PROXY_SOURCE=none PROXY_INHERITED=0 PROXY_USED_IN_RUN=0
            detect_inherited_proxy
            shown_proxy=$PROXY_MODE
        fi
        selected=''
        for module in $order; do
            if [[ " $MODULES " == *" $module "* ]]; then selected="${selected:+$selected }$module"; fi
        done
        if [[ "$runtime" == 1 ]]; then UI_MENU_TITLE='确认后续安装计划'
        else UI_MENU_TITLE="确认安装计划 · $DISTRO / $ARCH · $PACKAGE_MANAGER"; fi
        actions=(apply)
        UI_MENU_LINES=("$apply")
        if modules_may_need_remote "$selected"; then
            actions+=(remote)
            if [[ "$draft_remote" == 1 ]]; then
                UI_MENU_LINES+=('[x] 授权上游下载')
            else
                UI_MENU_LINES+=('[ ] 授权上游下载（本次跳过需要授权的步骤）')
            fi
        fi
        actions+=(edit details cancel)
        UI_MENU_LINES+=('调整安装选项…')
        if [[ "$PROXY_MODE" == custom ]]; then UI_MENU_LINES+=('查看完整计划与代理命令…')
        else UI_MENU_LINES+=('查看完整计划…'); fi
        UI_MENU_LINES+=("$cancel")
        for module in $order; do
            actions+=("$module")
            plan_add_module_row "$module" "$runtime"
        done
        # Toggling a module can add or remove the authorization row above it.
        for ((i=0; i<${#actions[@]}; i++)); do
            if [[ "${actions[i]}" == "$focus" ]]; then UI_MENU_CURSOR=$i; break; fi
        done
        UI_MENU_HINT=${notice:-'空格 勾选 · 回车 确认计划或执行所选操作'}
        ui_menu_read || return 1
        action=${actions[UI_MENU_CURSOR]}
        focus=$action notice=''
        case "$UI_MENU_KEY:$action" in
            enter:edit)
                edit_install_plan "$order" "$runtime" || return 1
                focus=apply
                ;;
            enter:details)
                UI_MENU_TITLE='安装计划详情'
                UI_MENU_LINES=("环境  $OS / $DISTRO / $ARCH · uid=$USER_ID · $PACKAGE_MANAGER · 容器=$IN_CONTAINER"
                               "模块  ${selected:-未选择}")
                while IFS= read -r line; do UI_MENU_LINES+=("$line"); done \
                    < <(UI_PAGED=0 ALLOW_REMOTE=$draft_remote REMOTE_AUTH_DECIDED=1 print_install_plan "$order" 2>&1)
                ui_menu_details || return 1
                ;;
            enter:cancel) return 1 ;;
            enter:*) ALLOW_REMOTE=$draft_remote REMOTE_AUTH_DECIDED=1; return 0 ;;
            space:remote) draft_remote=$((1 - draft_remote)) ;;
            space:apply|space:edit|space:details|space:cancel) ;;
            space:*) plan_toggle_module "$action" "$runtime" || return 1 ;;
        esac
    done
}

print_install_summary() {
    local elapsed=$1 index item state completed=0 partial=0 skipped=0 failures=0
    local retry_modules='' zsh_config_ready=0 git_config_ready=0 retry_proxy=0 network_labels=''
    local module executed_modules='' not_run='' issues=0 backups=0 shown_actions action error_tail line
    local shell_changed=0 clash_note='' clash_last_state=''
    for ((index=0; index<MODULE_COUNT; index++)); do
        executed_modules="${executed_modules:+$executed_modules }${MODULE_IDS[$index]}"
        case "${MODULE_STATES[$index]}" in
            complete) completed=$((completed + 1)) ;;
            partial) partial=$((partial + 1)) ;;
            skipped) skipped=$((skipped + 1)) ;;
            failed) failures=$((failures + 1)) ;;
        esac
    done
    for module in $MODULES; do
        case " $executed_modules " in *" $module "*) continue ;; esac
        not_run="${not_run:+${not_run}、}$(module_label "$module")"
    done
    for ((item=0; item<RESULT_COUNT; item++)); do
        if [[ "$PROXY_USED_IN_RUN" == 0 && "${RESULT_NETWORK_HINTS[$item]}" == 1 ]]; then
            network_labels="${network_labels:+${network_labels}、}${RESULT_LABELS[$item]}"
        fi
        if [[ "${RESULT_MODULES[$item]}" == clash ]]; then
            clash_last_state=${RESULT_STATES[$item]}
            clash_note=${RESULT_DETAILS[$item]}
        fi
        case "${RESULT_STATES[$item]}" in
            skipped|failed) issues=$((issues + 1)) ;;
            backup) backups=$((backups + 1)) ;;
            ready|configured)
                [[ "${RESULT_LABELS[$item]}" != "${ZDOTDIR:-$HOME}/.zshrc" ]] || zsh_config_ready=1
                [[ "${RESULT_LABELS[$item]}" != "$HOME/.gitconfig" ]] || git_config_ready=1
                if [[ "${RESULT_STATES[$item]}" == configured && "${RESULT_MODULES[$item]}" == shell &&
                    "${RESULT_LABELS[$item]}" == '登录 Shell' ]]; then
                    shell_changed=1
                fi
                ;;
        esac
    done
    printf '\n\n'
    print_styled '1;36' '========================================================'
    printf '\n'
    print_styled '1;36' "  安装结果 · 总耗时 ${elapsed}s"
    printf '\n'
    print_styled '1;36' '========================================================'
    printf '\n完成 %s · 部分完成 %s · 跳过 %s · 失败 %s\n\n' "$completed" "$partial" "$skipped" "$failures"
    for ((index=0; index<MODULE_COUNT; index++)); do
        state=${MODULE_STATES[$index]}
        printf '  '
        print_status "$state"
        printf ' %s · %ss\n' "$(module_label "${MODULE_IDS[$index]}")" "${MODULE_TIMES[$index]}"
        if [[ "$state" == partial || "$state" == failed ]]; then
            module=${MODULE_IDS[$index]}
            if [[ "$module" == proxy || "$module" == clash ]]; then retry_proxy=1; fi
            [[ "$module" == proxy ]] || retry_modules="${retry_modules:+$retry_modules,}$module"
        fi
    done
    if [[ -n "$not_run" ]]; then
        printf '\n'
        print_styled '33' "未执行：$not_run"
        printf '\n'
    fi
    if [[ "$issues" != 0 ]]; then
        printf '\n'
        print_styled '1' '需关注'
        printf '\n'
        for ((index=0; index<MODULE_COUNT; index++)); do
            shown_actions=$'\n'
            for ((item=0; item<RESULT_COUNT; item++)); do
                [[ "${RESULT_MODULES[$item]}" == "${MODULE_IDS[$index]}" ]] || continue
                case "${RESULT_STATES[$item]}" in skipped|failed) ;; *) continue ;; esac
                printf '  '
                print_status "${RESULT_STATES[$item]}"
                printf ' %s / %s：%s\n' "$(module_label "${MODULE_IDS[$index]}")" "${RESULT_LABELS[$item]}" "${RESULT_DETAILS[$item]}"
                error_tail=${RESULT_ERROR_TAILS[$item]:-}
                if [[ -n "$error_tail" ]]; then
                    while IFS= read -r line; do
                        printf '    %s\n' "$line"
                    done <<< "$error_tail"
                fi
                action=${RESULT_ACTIONS[$item]}
                if [[ -n "$action" ]]; then
                    case "$shown_actions" in
                        *$'\n'"$action"$'\n'*) ;;
                        *) printf '    建议：%s\n' "$action"; shown_actions="$shown_actions$action"$'\n' ;;
                    esac
                fi
            done
        done
    fi
    if [[ "$backups" != 0 ]]; then
        printf '\n'
        print_styled '1' '配置备份'
        printf '\n'
        for ((item=0; item<RESULT_COUNT; item++)); do
            [[ "${RESULT_STATES[$item]}" == backup ]] || continue
            printf '  %s：%s\n' "${RESULT_LABELS[$item]}" "${RESULT_DETAILS[$item]}"
        done
    fi
    if [[ "$clash_last_state" == configured ]]; then
        printf '\nClash：%s\n' "$clash_note"
    fi
    if [[ "$PROXY_STOP_OMITTED" == 1 ]]; then
        printf '\n外部代理：已运行 start_cmd，未配置 stop_cmd，已启动的代理保持开启。\n'
    fi
    if [[ -n "$network_labels" ]]; then
        printf '\n本轮未使用代理，以下组件下载失败：%s。\n' "$network_labels"
        if [[ "${PROXY_MODE:-none}" == clash && "$OS" == linux ]]; then
            printf '  请检查 Clash 下载源和本地 YAML，再使用下方包含 clash 模块的命令重试。\n'
        else
            printf '%s\n' "  可在重试命令中指定 --proxy-mode custom --proxy-start '启动命令' --proxy-stop '关闭命令'。"
        fi
    fi
    if [[ "$shell_changed" == 1 ]]; then
        printf '\n默认登录 Shell 已更新，重新登录后生效。\n'
    fi
    if [[ "$zsh_config_ready" == 1 ]] && have zsh; then
        printf '\n下一步：运行 exec zsh 使用当前配置。\n'
    fi
    if [[ "$git_config_ready" == 1 ]] && have git; then
        local git_name='' git_email=''
        git_name=$(git config --global --includes --get user.name 2>/dev/null) || :
        git_email=$(git config --global --includes --get user.email 2>/dev/null) || :
        if [[ -z "$git_name" || -z "$git_email" ]]; then
            printf '\nGit 身份尚未配置完整，可写入个人配置：\n'
            [[ -n "$git_name" ]] || printf '  git config --file %q user.name "Your Name"\n' "$HOME/.gitconfig.local"
            [[ -n "$git_email" ]] || printf '  git config --file %q user.email "you@example.com"\n' "$HOME/.gitconfig.local"
        fi
    fi
    if [[ -n "$retry_modules" || "$retry_proxy" == 1 ]]; then
        # Bash 3.2 needs the C locale for round-trippable %q output of UTF-8 paths.
        local LC_ALL=C
        if [[ "$retry_proxy" == 1 && ( -n "$not_run" || -z "$retry_modules" ) ]]; then
            retry_modules=${MODULES// /,}
            retry_modules=${retry_modules:-none}
        elif [[ "$OS" == linux && "${PROXY_MODE:-none}" == clash && ",$retry_modules," != *,clash,* ]]; then
            retry_modules="clash${retry_modules:+,$retry_modules}"
        fi
        local config_path=$CONFIG_FILE
        [[ "$config_path" == /* ]] || config_path="$PWD/$config_path"
        printf '\n处理上述问题后，可按本次选项重试相关模块：\n  bash %q --config %q' "$ROOT_DIR/bootstrap.sh" "$config_path"
        [[ -z "$retry_modules" ]] || printf ' --modules %q' "$retry_modules"
        case ",$retry_modules," in
            *,tools,*) [[ -z "$TOOLS" ]] || printf ' --tools %q' "${TOOLS// /,}" ;;
        esac
        case ",$retry_modules," in
            *,dotfiles,*) [[ "$DOTFILES_EXPLICIT" == 0 ]] || printf ' --dotfiles %q' "${DOTFILES// /,}" ;;
        esac
        printf ' --conflict %q --mirror-profile %q' "$CONFLICT_POLICY" "$MIRROR_PROFILE"
        if [[ "${PROXY_MODE:-none}" != none || -n "${CLI_PROXY_MODE:-}${PROXY_URL:-}${PROXY_START_CMD:-}" ]]; then
            printf ' --proxy-mode %q' "$PROXY_MODE"
        fi
        if [[ "${PROXY_MODE:-none}" == clash && -n "${CLASH_CONFIG_FILE:-}" ]]; then
            printf ' --clash-config %q' "$CLASH_CONFIG_FILE"
        fi
        [[ -z "${PROXY_URL:-}" ]] || printf ' --proxy-url %q' "$PROXY_URL"
        [[ -z "${PROXY_START_CMD:-}" ]] || printf ' --proxy-start %q' "$PROXY_START_CMD"
        if [[ -n "${PROXY_STOP_CMD:-}" && -n "${PROXY_START_CMD:-}" ]]; then printf ' --proxy-stop %q' "$PROXY_STOP_CMD"; fi
        if [[ "${PROXY_ON_FAILURE:-continue}" != continue || -n "${CLI_PROXY_ON_FAILURE:-}" ]]; then
            printf ' --proxy-on-failure %q' "$PROXY_ON_FAILURE"
        fi
        if [[ "$ALLOW_REMOTE" == 1 ]]; then printf ' --allow-remote'
        elif [[ "$REMOTE_AUTH_DECIDED" == 1 ]]; then printf ' --skip-remote'; fi
        [[ "$INTERACTIVE" != 0 ]] || printf ' --non-interactive'
        printf '\n'
    fi
    if [[ -n "$UI_LOG_FILE" && -e "$UI_LOG_FILE" ]]; then
        printf '\n完整日志：%s\n' "$UI_LOG_FILE"
    fi
    printf '\n'
    if [[ "${2:-$failures}" != 0 ]]; then
        print_styled '31' '安装存在错误（退出码 1）。'
    elif [[ "$failures" != 0 ]]; then
        print_styled '33' '代理未就绪，已按 continue 策略执行后续模块（退出码 0）。'
    elif [[ "$partial" != 0 || "$skipped" != 0 ]]; then
        print_styled '33' '本次无安装错误；请查看未完成项（退出码 0）。'
    else
        print_styled '32' '安装完成（退出码 0）。'
    fi
    printf '\n'
}

main() {
    parse_args "$@" || return 1
    case "$ACTION" in help) usage; return 0 ;; list) list_modules; return 0 ;; esac
    if [[ "$ACTION" == install ]] && [ "$INTERACTIVE" -eq 1 ] && [ ! -t 0 ]; then
        log_error 'Non-interactive input requires --non-interactive. See --help.'
        return 1
    fi
    XDG_CONFIG_HOME=${XDG_CONFIG_HOME:-$HOME/.config}
    XDG_CACHE_HOME=${XDG_CACHE_HOME:-$HOME/.cache}
    XDG_DATA_HOME=${XDG_DATA_HOME:-$HOME/.local/share}
    export XDG_CONFIG_HOME XDG_CACHE_HOME XDG_DATA_HOME
    case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) export PATH="$HOME/.local/bin:$PATH" ;; esac
    detect_system "$ACTION" || return 1
    PROXY_SOURCE=none PROXY_ACTIVE=0 PROXY_INHERITED=0 PROXY_USED_IN_RUN=0 PROXY_STOP_OMITTED=0 PROXY_STOP_FAILED=0
    if [[ "$PROXY_MODE" == none ]]; then detect_inherited_proxy; fi
    local module result failed=0 total=0 started module_started first item successful pending errors state elapsed
    local stop_after_proxy=0
    local execution_order='clash base homebrew antidote powerlevel10k tools dotfiles shell'
    if [ "$OS" = macos ]; then execution_order='clash homebrew base antidote powerlevel10k tools dotfiles shell'; fi
    case "$ACTION" in
        status) run_status_report "$execution_order"; return $? ;;
        dry-run) run_dry_run_report "$execution_order"; return $? ;;
    esac
    local initial_proxy_mode=$PROXY_MODE remaining_order
    local UI_EDIT_AVAILABLE=0 UI_EDIT_REQUESTED=0
    if [[ "$INTERACTIVE" == 1 ]]; then ui_prepare; fi
    if [[ "$UI_PAGED" == 0 ]]; then
        printf '\n'
        print_styled '1;36' 'oh-my-devboom'
        printf '\n开发环境初始化\n\n环境    %s / %s / %s · uid=%s · 包管理器=%s · 容器=%s\n' \
            "$OS" "$DISTRO" "$ARCH" "$USER_ID" "$PACKAGE_MANAGER" "$IN_CONTAINER"
        print_install_plan "$execution_order"
        printf '\n'
        if [[ -z "$MODULES" && "$PROXY_MODE" == none ]]; then
            log_info '未选择安装模块，无需执行。'
            return 0
        fi
    fi
    if [[ "$INTERACTIVE" == 1 ]]; then
        if ! confirm_install_plan "$execution_order" 0; then
            ui_finish
            log_info '已取消安装。'
            return 0
        fi
        if [[ -z "$MODULES" && "$PROXY_MODE" == none ]]; then
            ui_finish
            log_info '未选择安装模块，无需执行。'
            return 0
        fi
        if [[ "$PROXY_MODE" != "$initial_proxy_mode" ]]; then CLI_PROXY_MODE=$PROXY_MODE; fi
        if [[ "$USER_ID" != 0 && "$HAS_SUDO" == 1 ]] && modules_may_need_sudo; then
            ui_suspend
            sudo -v || UI_PAGED=0 log_warn '未能预先验证 sudo，继续安装。'
        fi
    fi
    reset_results
    ui_init "$execution_order"
    MODULE_COUNT=0
    MODULE_IDS=() MODULE_STATES=() MODULE_TIMES=()
    for module in $MODULES; do total=$((total + 1)); done
    if [[ "$PROXY_MODE" == env || "$PROXY_MODE" == custom ]]; then
        execution_order="proxy $execution_order"
        total=$((total + 1))
    fi
    started=$SECONDS
    for module in $execution_order; do
        if [[ "$module" != proxy ]]; then
            case " $MODULES " in *" $module "*) ;; *) continue ;; esac
            # shellcheck source=/dev/null
            source "$ROOT_DIR/modules/$module.sh"
        fi
        remaining_order=${execution_order#*"$module"}
        remaining_order=${remaining_order# }
        # External proxy setup precedes the fixed module order and owns the network for this run.
        if [[ "$module" == proxy ]]; then remaining_order=${remaining_order#clash }; fi
        if [[ "$UI_PAGED" == 1 && "$INTERACTIVE" == 1 && -n "$remaining_order" ]]; then
            UI_EDIT_AVAILABLE=1
        else
            UI_EDIT_AVAILABLE=0
        fi
        CURRENT_MODULE=$module
        first=$RESULT_COUNT
        module_started=$SECONDS
        if [[ "$UI_PAGED" == 1 ]]; then
            ui_page_begin "$module"
        else
            {
                printf '\n'
                print_styled '1;34' "[$((MODULE_COUNT + 1))/$total] $(module_label "$module") ($module)"
                printf ' · 开始\n'
            } >&2
        fi
        result=0
        if [[ "$module" == proxy ]]; then
            setup_external_proxy || result=$?
        else
            "module_$module" || result=$?
        fi
        elapsed=$((SECONDS - module_started))
        successful=0 pending=0 errors=0
        for ((item=first; item<RESULT_COUNT; item++)); do
            case "${RESULT_STATES[$item]}" in
                installed|ready|configured) successful=$((successful + 1)) ;;
                skipped) pending=$((pending + 1)) ;;
                failed) errors=$((errors + 1)) ;;
            esac
        done
        if [[ "$result" != 0 && "$result" != 2 ]]; then
            state=failed
            if [[ "$errors" == 0 ]]; then
                record_result failed "$(module_label "$module")" "执行失败，退出码 ${result}。" '检查上方命令错误，处理后重试该模块。'
            fi
        elif [[ "$result" == 2 || "$pending" != 0 ]]; then
            if [[ "$successful" == 0 ]]; then state=skipped; else state=partial; fi
        else
            state=complete
        fi
        if [[ "$state" != complete && ( "$module" == proxy || ( "$module" == clash && "$OS" == linux ) ) ]]; then
            if [[ "$PROXY_ON_FAILURE" == fail ]]; then
                state=failed failed=1 stop_after_proxy=1
            else
                if [[ "$module" == clash ]]; then
                    log_warn 'Clash 未就绪，本轮按无代理继续后续模块安装。'
                else
                    log_warn '外部代理未就绪，本轮按无代理继续后续模块安装。'
                fi
                PROXY_ACTIVE=0
            fi
        elif [[ "$state" == failed ]]; then
            failed=1
        fi
        MODULE_IDS[$MODULE_COUNT]=$module
        MODULE_STATES[$MODULE_COUNT]=$state
        MODULE_TIMES[$MODULE_COUNT]=$elapsed
        if [[ "$UI_PAGED" == 1 ]]; then
            ui_page_end "${MODULE_STATES[$MODULE_COUNT]}" "$elapsed"
        else
            {
                print_status "$state"
                printf ' %s · %ss\n' "$(module_label "$module")" "$elapsed"
            } >&2
        fi
        MODULE_COUNT=$((MODULE_COUNT + 1))
        if [[ "$stop_after_proxy" == 1 ]]; then break; fi
        if [[ "$UI_EDIT_REQUESTED" == 1 ]]; then
            UI_EDIT_AVAILABLE=0 UI_EDIT_REQUESTED=0
            local saved_modules=$MODULES saved_tools=$TOOLS saved_dotfiles=$DOTFILES saved_explicit=$DOTFILES_EXPLICIT
            if confirm_install_plan "$remaining_order" 1; then
                ui_set_remaining_pages "$remaining_order"
                ui_write_log plan "已确认后续计划 · modules=$MODULES tools=$TOOLS dotfiles=$DOTFILES allow_remote=$ALLOW_REMOTE"
            else
                MODULES=$saved_modules TOOLS=$saved_tools DOTFILES=$saved_dotfiles DOTFILES_EXPLICIT=$saved_explicit
            fi
        fi
    done
    ui_finish
    if [[ "$stop_after_proxy" == 1 ]]; then
        log_error '代理尚未就绪，on_failure=fail，后续模块未执行。'
    fi
    if ! cleanup_proxy; then
        failed=1
        for ((item=0; item<MODULE_COUNT; item++)); do
            case "${MODULE_IDS[$item]}" in proxy|clash) MODULE_STATES[$item]=failed ;; esac
        done
    fi
    CURRENT_MODULE=''
    print_install_summary "$((SECONDS - started))" "$failed" >&2
    return "$failed"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    CLASH_CLEANUP_HOME=''
    trap 'status=$?; trap - EXIT; trap "" HUP INT TERM
        ui_cleanup
        if ! cleanup_proxy; then
            [[ "$status" != 0 ]] || status=1
        fi
        exit "$status"' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    main "$@"
fi
