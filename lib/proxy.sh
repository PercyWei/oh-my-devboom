#!/usr/bin/env bash

has_proxy_env() {
    local key
    for key in $PROXY_ENDPOINT_KEYS; do
        if [[ -n "${!key:-}" ]]; then return 0; fi
    done
    return 1
}

detect_inherited_proxy() {
    if [[ "$PROXY_MODE" == none ]] && has_proxy_env; then
        PROXY_ACTIVE=1 PROXY_SOURCE=inherited PROXY_INHERITED=1 PROXY_USED_IN_RUN=1
    fi
}

save_proxy_env() {
    local key state
    PROXY_ORIG_SET=() PROXY_ORIG_VAL=()
    for key in $PROXY_ENV_KEYS; do
        state=${!key+x}
        if [[ -n "$state" && "$(declare -p "$key")" == 'declare -x '* ]]; then state=exported; fi
        PROXY_ORIG_SET+=("$state")
        PROXY_ORIG_VAL+=("${!key-}")
    done
}

restore_proxy_env() {
    [[ "$PROXY_ENV_OWNED" == 1 ]] || return 0
    local key i=0
    for key in $PROXY_ENV_KEYS; do
        case "${PROXY_ORIG_SET[$i]}" in
            exported) export "$key=${PROXY_ORIG_VAL[$i]}" ;;
            x) export -n "$key=${PROXY_ORIG_VAL[$i]}" ;;
            '') unset "$key" ;;
        esac
        i=$((i + 1))
    done
    PROXY_ENV_OWNED=0
}

rollback_external_proxy() {
    local CURRENT_MODULE=proxy status=0 UI_LAST_ERROR_TAIL=$UI_LAST_ERROR_TAIL
    if [[ -n "$PROXY_ENV_FILE" ]]; then
        rm -f -- "$PROXY_ENV_FILE"
        PROXY_ENV_FILE=''
    fi
    if [[ "$PROXY_CUSTOM_STARTED" == 1 ]]; then
        PROXY_CUSTOM_STARTED=0
        if [[ -z "$PROXY_STOP_CMD" ]]; then
            PROXY_STOP_OMITTED=1
        elif ui_run_logged '关闭外部代理' bash -c "$PROXY_STOP_CMD"; then
            record_result configured '外部代理' '已执行关闭命令。'
        else
            status=1 PROXY_STOP_FAILED=1
            record_result failed '外部代理' '外部代理关闭命令执行失败。' '请检查 stop_cmd 的输出并确认代理已关闭。'
        fi
    fi
    restore_proxy_env
    GITHUB_PROXY=$PROXY_SAVED_GITHUB_PROXY
    PROXY_ACTIVE=0 PROXY_SOURCE=none
    return "$status"
}

setup_external_proxy() {
    local CURRENT_MODULE=proxy key value result=0 note='' state=ready
    ui_item_running '外部代理'
    save_proxy_env
    PROXY_SAVED_GITHUB_PROXY=$GITHUB_PROXY
    if [[ "$PROXY_MODE" == custom ]]; then
        if ! PROXY_ENV_FILE=$(mktemp "${TMPDIR:-/tmp}/oh-my-devboom-proxy.XXXXXX") ||
            ! chmod 600 "$PROXY_ENV_FILE"; then
            rollback_external_proxy
            record_result failed '外部代理' '无法创建权限为 0600 的临时代理环境文件。'
            return 1
        fi
        PROXY_CUSTOM_STARTED=1
        ui_run_logged '启动外部代理' bash -c '
            set +e +u
            eval "$1"
            status=$?
            [ "$status" -eq 0 ] || exit "$status"
            for key in http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY no_proxy NO_PROXY; do
                printf "%s\0" "${!key:-}"
            done > "$2"
        ' oh-my-devboom "$PROXY_START_CMD" "$PROXY_ENV_FILE" || result=$?
        if [[ "$result" != 0 ]]; then
            rollback_external_proxy || :
            record_result failed '外部代理' "外部代理启动命令执行失败（退出码 ${result}）。"
            return 1
        fi
        for key in $PROXY_ENV_KEYS; do
            IFS= read -r -d '' value || break
            if [[ -n "$value" ]]; then
                PROXY_ENV_OWNED=1
                export "$key=$value"
            fi
        done < "$PROXY_ENV_FILE"
        rm -f -- "$PROXY_ENV_FILE"
        PROXY_ENV_FILE=''
        state=configured
        if [[ -z "$PROXY_STOP_CMD" ]]; then note='；未配置关闭命令，安装后保持开启'; fi
    elif [[ -z "$PROXY_URL" ]] && ! has_proxy_env; then
        record_result failed '外部代理' 'env 模式缺少代理 URL，也未检测到代理环境变量。' '请设置 --proxy-url 或导出 https_proxy 后重试。'
        return 1
    fi
    if [[ "$PROXY_ENV_OWNED" == 0 && -n "$PROXY_URL" ]]; then
        PROXY_ENV_OWNED=1
        for key in $PROXY_ENDPOINT_KEYS; do export "$key=$PROXY_URL"; done
    fi
    if have curl; then
        if ! ui_run_logged '校验外部代理连通性' curl --silent --show-error --head --fail --location \
            --connect-timeout 10 --max-time 20 https://github.com/ >/dev/null; then
            rollback_external_proxy || :
            record_result failed '外部代理' '外部代理连通性检查失败（无法访问 https://github.com/）。' '检查代理地址、服务和网络连接后重试。'
            return 1
        fi
    else
        log_warn '当前未安装 curl，暂跳过外部代理连通性校验。'
    fi
    PROXY_SOURCE=$PROXY_MODE PROXY_ACTIVE=1 PROXY_USED_IN_RUN=1 GITHUB_PROXY=''
    record_result "$state" '外部代理' "$PROXY_MODE 代理已就绪，本轮停用 GitHub 加速前缀${note}。"
}

cleanup_proxy() {
    local status=$PROXY_STOP_FAILED
    if [[ -n "${CLASH_CLEANUP_HOME:-}" ]]; then cleanup_clash || status=1; fi
    if [[ "$PROXY_CUSTOM_STARTED" == 1 || "$PROXY_ENV_OWNED" == 1 || -n "$PROXY_ENV_FILE" ||
        "$PROXY_SOURCE" == env || "$PROXY_SOURCE" == custom ]]; then
        rollback_external_proxy || status=1
    fi
    PROXY_ACTIVE=0
    return "$status"
}

collect_network_dependent_targets() {
    local module tool label os=${OS:-} manager=${PACKAGE_MANAGER:-}
    for module in $MODULES; do
        case "$module" in
            antidote|powerlevel10k) ;;
            homebrew) [[ "$os:$MIRROR_PROFILE:$HOMEBREW_USER_PREFIX" != linux:cn:1 ]] || continue ;;
            *) continue ;;
        esac
        printf '%s\n' "$module"
    done
    [[ " $MODULES " == *' tools '* ]] || return 0
    for tool in $TOOLS; do
        label=$tool
        case "$tool" in
            uv|zellij|yq)
                [[ "$manager:$MIRROR_PROFILE" != brew:cn ]] || continue
                [[ "$tool:$manager" != zellij:pacman ]] || continue
                if [[ "$tool:$os" == yq:linux && ( "$MIRROR_PROFILE" == cn || " $MODULES " == *' clash '* ) ]]; then continue; fi
                ;;
            gh|eza) [[ "$os" == linux ]] || continue; label="${tool}（备用发布包）" ;;
            modelscope-hub|huggingface-hub) [[ "$MIRROR_PROFILE" == direct ]] || continue ;;
            *) continue ;;
        esac
        printf '%s\n' "$label"
    done
}

warn_without_proxy() {
    local targets
    [[ "${PROXY_MODE:-none}" == none && "$PROXY_ACTIVE" == 0 ]] || return 0
    if has_proxy_env; then return 0; fi
    targets=$(collect_network_dependent_targets)
    [[ -n "$targets" ]] || return 0
    log_warn "未启用代理，以下组件可能需要访问海外站点：${targets//$'\n'/、}。"
    log_warn 'github_proxy 仅覆盖安装入口的 GitHub 下载和 Git 请求；astral.sh 等其他站点仍需直接访问。'
    log_warn '下载失败时仍会继续本地配置和系统包安装。可使用 --proxy-mode custom、--proxy-mode env 或 Linux 的 --proxy-mode clash。'
}

print_proxy_config() {
    printf '\n安装代理（mode = %s，on_failure = %s）\n' "$PROXY_MODE" "$PROXY_ON_FAILURE"
    if [[ "$PROXY_INHERITED" == 1 ]] || { [[ "$PROXY_MODE" == env && -z "$PROXY_URL" ]] && has_proxy_env; }; then
        printf '  本轮沿用已继承的代理环境变量。\n'
    fi
    if [[ -n "$PROXY_URL" || "$PROXY_MODE" == env || "$PROXY_MODE" == custom ]]; then
        printf '  url = %s\n' "$PROXY_URL"
    fi
    if [[ -n "$PROXY_START_CMD" ]]; then printf '  start_cmd = %s\n' "$PROXY_START_CMD"; fi
    if [[ -n "$PROXY_STOP_CMD" ]]; then
        printf '  stop_cmd = %s\n' "$PROXY_STOP_CMD"
    elif [[ "$PROXY_MODE" == custom ]]; then
        printf '  stop_cmd 未配置，安装后保持开启。\n'
    fi
}
