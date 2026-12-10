#!/usr/bin/env bash

UI_MODE=plain
UI_PAGED=0 UI_VERBOSE=0 UI_PLAIN=0
UI_LOG_FILE='' UI_LOG_FILE_EXPLICIT='' UI_LAST_ERROR_TAIL=''
REMOTE_AUTH_DECIDED=0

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
    CURRENT_MODULE=''
}

# These records describe actual operations in this run; stdout may carry data.
record_result() {
    RESULT_MODULES[$RESULT_COUNT]=$CURRENT_MODULE
    RESULT_STATES[$RESULT_COUNT]=$1
    RESULT_LABELS[$RESULT_COUNT]=$2
    RESULT_DETAILS[$RESULT_COUNT]=$3
    RESULT_ACTIONS[$RESULT_COUNT]=${4:-}
    if [[ "$1" == failed ]]; then RESULT_ERROR_TAILS[$RESULT_COUNT]=$UI_LAST_ERROR_TAIL; fi
    RESULT_COUNT=$((RESULT_COUNT + 1))
    if [[ "$UI_PAGED" == 1 ]]; then
        ui_on_record_result "$1" "$2" "$3"
        return
    fi
    if [[ -n "$UI_LOG_FILE" ]]; then ui_log_line "$1" "$2：$3"; fi
    {
        printf '  '
        print_status "$1"
        printf ' %s：%s\n' "$2" "$3"
    } >&2
}

reset_results
