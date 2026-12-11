#!/usr/bin/env bash

UI_MODE=plain
UI_PAGED=0 UI_VERBOSE=0 UI_PLAIN=0
UI_LOG_FILE='' UI_LOG_FILE_EXPLICIT='' UI_LAST_ERROR_TAIL=''
REMOTE_AUTH_DECIDED=0
PROXY_ACTIVE=0 PROXY_SOURCE=none PROXY_INHERITED=0 PROXY_ENV_OWNED=0
PROXY_CUSTOM_STARTED=0 PROXY_STOP_OMITTED=0 PROXY_STOP_FAILED=0 PROXY_USED_IN_RUN=0
PROXY_SAVED_GITHUB_PROXY='' PROXY_ENV_FILE=''
PROXY_ORIG_SET=() PROXY_ORIG_VAL=()
PROXY_ENDPOINT_KEYS='http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY'
PROXY_ENV_KEYS="$PROXY_ENDPOINT_KEYS no_proxy NO_PROXY"

ui_item_running() { :; }
ui_run_logged() { shift; "$@"; }
ui_run_download() { shift 2; "$@"; }
ui_suspend() { :; }
ui_resume() { :; }
ui_log_line() { :; }

# Check the descriptor actually used by each caller, including >&2 redirects.
print_styled() {
    local color=$1 text=$2
    if [[ -t 1 && "${TERM:-dumb}" != dumb && -z "${NO_COLOR+x}" ]]; then
        printf '\033[%sm%s\033[0m' "$color" "$text"
    else
        printf '%s' "$text"
    fi
}

module_label() {
    case "$1" in
        proxy) printf '外部代理' ;;
        clash) printf 'Clash 代理' ;;
        base) printf '基础工具' ;;
        homebrew) printf 'Homebrew' ;;
        antidote) printf 'Antidote' ;;
        powerlevel10k) printf 'Powerlevel10k' ;;
        tools) printf '开发工具' ;;
        dotfiles) printf '配置部署' ;;
        shell) printf '默认 Shell' ;;
    esac
}

print_status() {
    case "$1" in
        installed) print_styled '32' '[已安装]' ;;
        ready) print_styled '36' '[已就绪]' ;;
        configured) print_styled '32' '[已部署]' ;;
        backup) print_styled '36' '[已备份]' ;;
        complete) print_styled '32' '[完成]' ;;
        partial) print_styled '33' '[部分完成]' ;;
        skipped) print_styled '33' '[跳过]' ;;
        failed) print_styled '31' '[失败]' ;;
        missing) print_styled '33' '[未安装]' ;;
        drift) print_styled '33' '[有差异]' ;;
        unavailable) print_styled '33' '[不适用]' ;;
        plan_reuse) print_styled '36' '[复用]' ;;
        plan_install) print_styled '32' '[将安装]' ;;
        plan_deploy) print_styled '32' '[将部署]' ;;
        plan_backup) print_styled '36' '[将备份并部署]' ;;
        plan_migrate) print_styled '36' '[将迁移软链]' ;;
        plan_skip) print_styled '33' '[将跳过]' ;;
        plan_prompt) print_styled '33' '[需确认]' ;;
        plan_blocked) print_styled '31' '[将阻止]' ;;
    esac
}

reset_results() {
    RESULT_COUNT=0
    RESULT_MODULES=() RESULT_STATES=() RESULT_LABELS=() RESULT_DETAILS=() RESULT_ACTIONS=()
    RESULT_ERROR_TAILS=() UI_LAST_ERROR_TAIL=''
    RESULT_NETWORK_HINTS=() UI_LAST_NETWORK_FAILURE=0
    CURRENT_MODULE=''
}

# These records describe actual operations in this run; stdout may carry data.
record_result() {
    local detail=$3 action=${4:-} hint='本次未启用代理，可配置 --proxy-mode env 或 custom 后重试。'
    RESULT_MODULES[$RESULT_COUNT]=$CURRENT_MODULE
    RESULT_STATES[$RESULT_COUNT]=$1
    RESULT_LABELS[$RESULT_COUNT]=$2
    RESULT_DETAILS[$RESULT_COUNT]=$3
    RESULT_NETWORK_HINTS[$RESULT_COUNT]=0
    if [[ "$1" == failed ]]; then
        RESULT_ERROR_TAILS[$RESULT_COUNT]=$UI_LAST_ERROR_TAIL
        RESULT_NETWORK_HINTS[$RESULT_COUNT]=$UI_LAST_NETWORK_FAILURE
        if [[ "$UI_LAST_NETWORK_FAILURE" == 1 && "$PROXY_ACTIVE" == 0 ]]; then
            [[ "$action" == *--proxy-mode* ]] || action="${action:+$action }$hint"
            detail="$detail $hint"
        fi
    fi
    RESULT_ACTIONS[$RESULT_COUNT]=$action
    UI_LAST_NETWORK_FAILURE=0
    RESULT_COUNT=$((RESULT_COUNT + 1))
    if [[ "$UI_PAGED" == 1 ]]; then
        ui_on_record_result "$1" "$2" "$detail"
        return
    fi
    if [[ -n "$UI_LOG_FILE" ]]; then ui_log_line "$1" "$2：$detail"; fi
    {
        printf '  '
        print_status "$1"
        printf ' %s：%s\n' "$2" "$detail"
    } >&2
}

reset_results
