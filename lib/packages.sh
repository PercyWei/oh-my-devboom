#!/usr/bin/env bash

run_privileged() {
    local result=0 key sudo_command=(sudo)
    if [[ "$UI_PAGED" == 1 || "$INTERACTIVE" == 0 ]]; then sudo_command+=(-n); fi
    if [[ "${CLASH_PROXY_ACTIVE:-0}" == 1 ]]; then
        sudo_command+=(env)
        for key in http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY no_proxy NO_PROXY; do
            sudo_command+=("$key=${!key}")
        done
    fi
    [[ "${#sudo_command[@]}" -gt 0 ]] || return 1
    if [ "$USER_ID" -eq 0 ]; then
        ui_run_logged "$1" "$@" || result=$?
    elif [ "$HAS_SUDO" -eq 0 ]; then
        log_warn "无法运行 $1：需要 root 或 sudo 权限。"
        return 2
    elif [[ "$INTERACTIVE" == 1 && "$UI_PAGED" == 0 ]]; then
        "${sudo_command[@]}" "$@" || result=$?
    else
        if ! sudo -n true 2>/dev/null; then
            if [[ "$INTERACTIVE" == 0 ]]; then
                log_warn "无法运行 $1：当前非交互模式下 sudo 不可用。"
                return 2
            fi
            ui_suspend
            sudo -v || result=$?
            ui_resume
            if [[ "$result" != 0 ]]; then
                log_warn "无法运行 $1：sudo 授权未完成。"
                return 2
            fi
        fi
        ui_run_logged "$1" "${sudo_command[@]}" "$@" || result=$?
    fi
    if [ "$result" -ne 0 ]; then
        log_error "命令失败（退出码 ${result}）：$*"
        return 1
    fi
    return 0
}

resolve_package_command() {
    local cmd=$1
    if have "$cmd"; then command -v "$cmd"
    elif [ "$cmd" = bat ] && have batcat; then command -v batcat
    elif [ "$cmd" = fd ] && have fdfind; then command -v fdfind
    else return 1
    fi
}

run_brew() {
    if [[ "${MIRROR_PROFILE:-direct}" == cn ]]; then
        NONINTERACTIVE=1 HOMEBREW_NO_ASK=1 HOMEBREW_NO_AUTO_UPDATE=1 \
            HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_INSTALL_CLEANUP=1 \
            HOMEBREW_BREW_GIT_REMOTE=https://mirrors.ustc.edu.cn/brew.git \
            HOMEBREW_CORE_GIT_REMOTE=https://mirrors.ustc.edu.cn/homebrew-core.git \
            HOMEBREW_API_DOMAIN=https://mirrors.ustc.edu.cn/homebrew-bottles/api \
            HOMEBREW_ARTIFACT_DOMAIN=https://mirrors.ustc.edu.cn/homebrew-bottles \
            HOMEBREW_NO_GITHUB_API=1 brew "$@"
    else
        NONINTERACTIVE=1 HOMEBREW_NO_ASK=1 HOMEBREW_NO_AUTO_UPDATE=1 \
            HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew "$@"
    fi
}

package_name() {
    local cmd=$1 manager=$2
    case "$cmd" in
        sha256sum|shuf|od|timeout) printf '%s' coreutils ;;
        ss|ip)
            case "$manager" in
                dnf|yum|zypper) printf '%s' iproute ;;
                *) printf '%s' iproute2 ;;
            esac ;;
        rg) printf '%s' ripgrep ;;
        gh)
            case "$manager" in
                pacman|apk) printf '%s' github-cli ;;
                *) printf '%s' gh ;;
            esac ;;
        fd)
            case "$manager" in
                apt-get|dnf|yum) printf '%s' fd-find ;;
                *) printf '%s' fd ;;
            esac ;;
        *) printf '%s' "$cmd" ;;
    esac
}

ensure_packages() {
    local cmd package executable missing=() commands=() result=0 status=0 index retry_status
    local phase='安装软件包' reason='' action='' state detail
    for cmd in "$@"; do
        if executable=$(resolve_package_command "$cmd"); then
            if [ "${RECORD_PACKAGE_RESULTS:-1}" -eq 1 ]; then
                record_result ready "$cmd" "复用现有命令：$executable"
            fi
            continue
        fi
        missing+=("$(package_name "$cmd" "$PACKAGE_MANAGER")")
        commands+=("$cmd")
        if [[ "${RECORD_PACKAGE_RESULTS:-1}" == 1 ]]; then ui_item_running "$cmd" "$phase"; fi
    done
    [[ "${#missing[@]}" -gt 0 ]] || return 0
    if [ "$PACKAGE_MANAGER" = none ]; then
        result=2
        reason='未找到支持的包管理器。'
        action='请先准备系统包管理器，或手动安装缺少的命令后重试。'
    elif [ "$PACKAGE_MANAGER" = brew ] && [ "$USER_ID" -eq 0 ]; then
        result=2
        reason='Homebrew 不支持以 root 身份安装软件包。'
        action='请使用普通用户运行，或在容器中使用系统包管理器。'
    else
        log_info "使用 $PACKAGE_MANAGER 安装：${missing[*]}"
        case "$PACKAGE_MANAGER" in
            apt-get)
                if [ "$PACKAGES_REFRESHED" -eq 0 ]; then
                    phase='刷新软件包索引'
                    run_privileged apt-get update || result=$?
                    if [ "$result" -eq 0 ]; then PACKAGES_REFRESHED=1; fi
                fi
                if [ "$result" -eq 0 ]; then
                    phase='安装软件包'
                    run_privileged apt-get install -y "${missing[@]}" || result=$?
                fi
                ;;
            dnf|yum) run_privileged "$PACKAGE_MANAGER" install -y "${missing[@]}" || result=$? ;;
            pacman) run_privileged pacman -S --needed --noconfirm "${missing[@]}" || result=$? ;;
            zypper) run_privileged zypper --non-interactive install "${missing[@]}" || result=$? ;;
            apk) run_privileged apk add "${missing[@]}" || result=$? ;;
            brew) ui_run_logged 'brew install' run_brew install "${missing[@]}" || result=1 ;;
        esac
        if [[ "$result" == 1 && "$phase" == '安装软件包' && "${#commands[@]}" -gt 1 ]]; then
            log_warn '批量安装未全部成功，回退逐个安装以定位失败项。'
            for cmd in "${commands[@]}"; do
                retry_status=0
                ensure_packages "$cmd" || retry_status=$?
                if [[ "$retry_status" == 1 || ( "$retry_status" == 2 && "$status" == 0 ) ]]; then
                    status=$retry_status
                fi
            done
            return "$status"
        fi
        if [ "$result" -eq 2 ]; then
            if [ "$HAS_SUDO" -eq 0 ]; then
                reason='当前用户不是 root，且没有 sudo。'
                action='请由具备权限的账户安装所需软件包后重试。'
            elif [[ "$INTERACTIVE" == 1 ]]; then
                reason='sudo 授权未完成。'
                action='请检查 sudo 权限后重试。'
            else
                reason='非交互模式下 sudo 不可用。'
                action='请在终端中去掉 --non-interactive 后重试，以便输入 sudo 密码。'
            fi
        elif [ "$result" -ne 0 ]; then
            reason="$PACKAGE_MANAGER ${phase}失败，未确认该包安装完成。"
            action='请查看上方包管理器错误，处理权限、软件源或网络问题后重试本模块。'
        fi
    fi
    for ((index=0; index<${#missing[@]}; index++)); do
        cmd=${commands[$index]}
        package=${missing[$index]}
        if [[ "$result" == 0 ]] && executable=$(resolve_package_command "$cmd"); then
            if [[ "${RECORD_PACKAGE_RESULTS:-1}" == 1 ]]; then
                record_result installed "$cmd" "$PACKAGE_MANAGER 软件包 ${package}；命令：$executable"
            fi
            continue
        fi
        if [[ "$result" == 2 ]]; then
            state=skipped
            detail="${reason}所需软件包：${package}。"
        else
            state=failed
            if [[ "$result" == 0 ]]; then
                detail="$PACKAGE_MANAGER 返回成功，但 PATH 中未找到软件包 $package 对应的命令。"
                action='检查软件包内容、命令名称和 PATH 后重试本模块。'
            else
                detail="${reason}软件包：${package}。"
            fi
        fi
        if [[ " ${DEFER_PACKAGE_FAILURES:-} " == *" $cmd "* ]]; then
            log_warn "$detail"
            continue
        fi
        if [[ "$state" == failed ]]; then status=1; elif [[ "$status" == 0 ]]; then status=2; fi
        if [[ "${RECORD_PACKAGE_RESULTS:-1}" == 1 ]]; then
            record_result "$state" "$cmd" "$detail" "$action"
        else
            log_warn "$detail"
        fi
    done
    return "$status"
}
