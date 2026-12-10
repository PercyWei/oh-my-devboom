#!/usr/bin/env bash

read_login_shell() {
    local entry
    case "$OS" in
        linux)
            if have getent; then
                entry=$(getent passwd "$USER_ID") || return 1
            else
                entry=$(awk -F: -v uid="$USER_ID" '$3 == uid { print; exit }' /etc/passwd) || return 1
            fi
            [[ -n "$entry" ]] || return 1
            printf '%s\n' "${entry##*:}"
            ;;
        macos)
            entry=$(dscl . -read "/Users/$1" UserShell) || return 1
            printf '%s\n' "$entry" | awk '$1 == "UserShell:" { print $2; found=1; exit } END { exit !found }'
            ;;
    esac
}

find_usable_zsh() {
    local candidate personal_zsh="$HOME/.linuxbrew/bin/zsh"
    for candidate in "$(command -v zsh 2>/dev/null || true)" "$personal_zsh" \
        /home/linuxbrew/.linuxbrew/bin/zsh /opt/homebrew/bin/zsh /usr/local/bin/zsh /usr/bin/zsh /bin/zsh; do
        [[ "$candidate" == /* && -f "$candidate" && -x "$candidate" ]] || continue
        if [[ "$candidate" == "$personal_zsh" ]] &&
           [[ ! -O "$HOME/.linuxbrew" || -L "$HOME/.linuxbrew" || ! -O "$candidate" ]]; then
            continue
        fi
        printf '%s\n' "$candidate"
        return 0
    done
    return 1
}

find_registered_zsh() {
    local shells_file=$1 candidate
    [[ -r "$shells_file" ]] || return 1
    while IFS= read -r candidate || [[ -n "$candidate" ]]; do
        candidate=${candidate%%#*}
        candidate=${candidate#"${candidate%%[![:space:]]*}"}
        candidate=${candidate%"${candidate##*[![:space:]]}"}
        if [[ "$candidate" == /* && "$candidate" == */zsh && -f "$candidate" && -x "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done < "$shells_file"
    return 1
}

ssh_login_profile() {
    local profile
    for profile in "$HOME/.bash_profile" "$HOME/.bash_login" "$HOME/.profile"; do
        [[ ! -e "$profile" && ! -L "$profile" ]] || break
    done
    printf '%s\n' "$profile"
}

ssh_login_hook_line() {
    local hook_script=$1 quote_escape="'\\''" quoted_hook
    # The profile may be read by POSIX sh as well as Bash.
    quoted_hook="'${hook_script//\'/$quote_escape}'"
    printf 'if [ -n "${BASH_VERSION:-}" ] && [ -n "${SSH_TTY:-}" ] && [ -r %s ]; then . %s; fi # oh-my-devboom SSH login\n' "$quoted_hook" "$quoted_hook"
}

configure_ssh_login_fallback() {
    local hook_script="$XDG_CONFIG_HOME/oh-my-devboom/ssh-login.bash"
    local profile hook_line
    if ! find_usable_zsh >/dev/null; then
        record_result skipped 'SSH 登录兜底' '未找到可执行的 Zsh。' '请安装 Zsh 后重试 shell 模块。'
        return 2
    fi
    if ! declare -F deploy_config >/dev/null; then
        # shellcheck source=../lib/config.sh
        source "$ROOT_DIR/lib/config.sh" || return 1
    fi
    check_regular_config_target "$hook_script" 'SSH 登录兜底' || return $?
    deploy_config "$ROOT_DIR/config/shell/ssh-login.bash" "$hook_script" || return $?
    profile=$(ssh_login_profile)
    hook_line=$(ssh_login_hook_line "$hook_script")
    ensure_startup_line "$profile" "$hook_line" last 'SSH 登录兜底'
}

shell_change_unavailable() {
    local state=$1 detail=$2 action=${3:-}
    if [[ "${SHELL_SSH_FALLBACK:-0}" == 1 ]]; then
        log_warn "$detail 将尝试配置 SSH 登录兜底。"
        configure_ssh_login_fallback
        return $?
    fi
    if [[ "$state" == skipped ]]; then
        record_result skipped '登录 Shell' "$detail" "$action 或在配置中启用 shell_ssh_fallback = true 使用 SSH 登录兜底。"
        return 2
    fi
    record_result failed '登录 Shell' "$detail" "$action"
    return 1
}

module_shell() {
    local account current_shell target result=0
    local shells_file=${SHELLS_FILE:-/etc/shells}
    ui_item_running '登录 Shell'
    account=$(id -un) || {
        record_result failed '登录 Shell' '无法识别当前执行账户。'
        return 1
    }
    current_shell=$(read_login_shell "$account") || {
        record_result failed '登录 Shell' "无法读取账户 ${account} 的登录 Shell。" '检查系统账户信息后重试 shell 模块。'
        return 1
    }
    if [[ "$current_shell" == */zsh && -f "$current_shell" && -x "$current_shell" ]]; then
        record_result ready '登录 Shell' "${account} 已使用 ${current_shell}。"
        return 0
    fi
    if [[ ! -r "$shells_file" ]]; then
        shell_change_unavailable skipped "无法读取已登记的 Shell 列表：$shells_file" '请由管理员检查系统 Shell 登记文件。'
        return $?
    fi
    if ! target=$(find_registered_zsh "$shells_file"); then
        shell_change_unavailable skipped "未在 ${shells_file} 中找到已登记且可执行的 Zsh。" '先安装并登记 Zsh，再重试 shell 模块。'
        return $?
    fi
    if ! have chsh; then
        shell_change_unavailable skipped '未找到 chsh 命令。' '请由管理员安装 chsh，或使用系统提供的账户管理工具。'
        return $?
    fi
    if [[ "$INTERACTIVE" == 1 ]]; then
        ui_suspend
        chsh -s "$target" "$account" || result=1
        ui_resume
    elif [[ "$USER_ID" == 0 ]]; then
        ui_run_logged '登录 Shell' chsh -s "$target" "$account" </dev/null || result=1
    else
        run_privileged chsh -s "$target" "$account" </dev/null || result=$?
    fi
    if [[ "$result" == 2 ]]; then
        shell_change_unavailable skipped '非交互模式下没有可用的免密 sudo 权限。' '去掉 --non-interactive 后重试 shell 模块，或由管理员修改登录 Shell。'
        return $?
    elif [[ "$result" != 0 ]]; then
        shell_change_unavailable failed "chsh 未能将账户 ${account} 的登录 Shell 设置为 ${target}。" '检查上方 chsh 错误及账户权限后重试 shell 模块。'
        return $?
    fi
    current_shell=$(read_login_shell "$account") || {
        record_result failed '登录 Shell' "chsh 执行后无法读取账户 ${account} 的登录 Shell，未确认修改结果。"
        return 1
    }
    if [[ "$current_shell" != "$target" ]]; then
        shell_change_unavailable failed "chsh 执行后账户 ${account} 的登录 Shell 仍为 ${current_shell:-空}，未确认修改成功。"
        return $?
    fi
    record_result configured '登录 Shell' "${account} 的登录 Shell 已设为 ${target}，重新登录后生效。"
}
