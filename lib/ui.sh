#!/usr/bin/env bash

UI_IN_ALT_SCREEN=0
UI_MENU_TTY_STATE=''
UI_ACTIVE_PID='' UI_ACTIVE_STEP_LOG=''
UI_CURRENT_PAGE=-1

ui_read_dimensions() {
    local lines=${UI_TEST_LINES:-} cols=${UI_TEST_COLUMNS:-} size='' tty_lines='' tty_cols=''
    if [[ ! "$lines" =~ ^[1-9][0-9]*$ || ! "$cols" =~ ^[1-9][0-9]*$ ]]; then
        size=$(stty size <&2 2>/dev/null) || size=''
        IFS=' ' read -r tty_lines tty_cols <<< "$size"
        [[ "$lines" =~ ^[1-9][0-9]*$ ]] || lines=$tty_lines
        [[ "$cols" =~ ^[1-9][0-9]*$ ]] || cols=$tty_cols
        if [[ ! "$lines" =~ ^[1-9][0-9]*$ || ! "$cols" =~ ^[1-9][0-9]*$ ]]; then
            size=$( { stty size </dev/tty; } 2>/dev/null) || size=''
            IFS=' ' read -r tty_lines tty_cols <<< "$size"
        fi
    fi
    [[ "$lines" =~ ^[1-9][0-9]*$ ]] || lines=$tty_lines
    [[ "$cols" =~ ^[1-9][0-9]*$ ]] || cols=$tty_cols
    [[ "$lines" =~ ^[1-9][0-9]*$ ]] || lines=$(tput lines 2>/dev/null) || lines=''
    [[ "$cols" =~ ^[1-9][0-9]*$ ]] || cols=$(tput cols 2>/dev/null) || cols=''
    [[ "$lines" =~ ^[1-9][0-9]*$ ]] || lines=${LINES:-24}
    [[ "$cols" =~ ^[1-9][0-9]*$ ]] || cols=${COLUMNS:-80}
    [[ "$lines" =~ ^[1-9][0-9]*$ ]] || lines=24
    [[ "$cols" =~ ^[1-9][0-9]*$ ]] || cols=80
    UI_LINES=$lines UI_COLS=$cols
}

ui_prepare() {
    ui_read_dimensions
    case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
        *UTF-8*|*utf8*)
            UI_OK=✓ UI_FAIL=✗ UI_WARN='!' UI_RUNNING=● UI_PENDING=○ UI_ARROW=' → '
            UI_HORIZONTAL=─ UI_VERTICAL=│ UI_FILLED=█ UI_EMPTY=░
            UI_SPINNER=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
            ;;
        *)
            UI_OK='[OK]' UI_FAIL='[X]' UI_WARN='[!]' UI_RUNNING='[*]' UI_PENDING='[ ]' UI_ARROW=' > '
            UI_HORIZONTAL=- UI_VERTICAL='|' UI_FILLED='#' UI_EMPTY=.
            UI_SPINNER=('|' / - '\')
            ;;
    esac
    if [[ -z "${UI_SLEEP_TICK:-}" ]]; then
        if command sleep 0.05 2>/dev/null; then UI_SLEEP_TICK=0.2; else UI_SLEEP_TICK=1; fi
    fi
    UI_PAGED=0 UI_MODE=plain
    if [[ "$UI_VERBOSE" == 1 ]]; then
        UI_MODE=verbose
    elif [[ "$UI_PLAIN" == 0 && -z "${CI:-}" && "${TERM:-dumb}" != dumb &&
        ( -t 2 || "${OH_MY_DEVBOOM_UI_TEST_TTY:-0}" == 1 ) && "$UI_LINES" -ge 16 && "$UI_COLS" -ge 60 ]]; then
        UI_PAGED=1 UI_MODE=paged
    fi
}

ui_init() {
    local log_warn_path
    ui_prepare
    if [[ "$UI_PAGED" == 0 && "$UI_IN_ALT_SCREEN" == 1 ]]; then
        ui_leave_screen
        trap - WINCH
    fi
    UI_LOG_FILE=''
    if [[ "$UI_PAGED" == 1 || -n "$UI_LOG_FILE_EXPLICIT" ]]; then
        UI_LOG_FILE=${UI_LOG_FILE_EXPLICIT:-"$XDG_CACHE_HOME/oh-my-devboom/logs/install-$(date +%Y%m%d-%H%M%S).log"}
        [[ "$UI_LOG_FILE" == /* ]] || UI_LOG_FILE="$PWD/$UI_LOG_FILE"
        if ! (umask 077; mkdir -p -- "$(dirname -- "$UI_LOG_FILE")" && : >> "$UI_LOG_FILE") 2>/dev/null; then
            log_warn_path=$UI_LOG_FILE
            UI_LOG_FILE=''
            if [[ "$UI_PAGED" == 1 ]]; then ui_finish; fi
            printf '  [警告] 无法写入安装日志：%s\n' "$log_warn_path" >&2
        fi
    fi
    ui_setup_pages "$1"
    if [[ "$UI_PAGED" == 1 ]]; then
        ui_enter_screen
    fi
}

ui_enter_screen() {
    if [[ "$UI_IN_ALT_SCREEN" == 0 ]]; then
        trap 'ui_read_dimensions; ui_render_frame' WINCH
        printf '\033[?1049h\033[?25l' >&2 || :
        UI_IN_ALT_SCREEN=1
    fi
}

ui_restore_menu_input() {
    if [[ -n "$UI_MENU_TTY_STATE" ]]; then
        stty "$UI_MENU_TTY_STATE" || :
        UI_MENU_TTY_STATE=''
    fi
}

ui_leave_screen() {
    ui_restore_menu_input
    if [[ "$UI_IN_ALT_SCREEN" == 1 ]]; then
        printf '\033[?25h\033[?1049l' >&2 || :
        UI_IN_ALT_SCREEN=0
    fi
}

ui_poll_edit_request() {
    local answer
    [[ "${UI_EDIT_AVAILABLE:-0}" == 1 && "$UI_IN_ALT_SCREEN" == 1 && -t 0 ]] || return 1
    [[ "${UI_EDIT_REQUESTED:-0}" == 0 ]] || return 0
    if IFS= read -r -t 1 answer && [[ "$answer" == [eE] ]]; then UI_EDIT_REQUESTED=1; fi
    return 0
}

ui_suspend() {
    # Consume a queued edit before handing stdin to a foreground prompt.
    ui_poll_edit_request || :
    ui_leave_screen
}

ui_resume() {
    if [[ "$UI_PAGED" == 1 ]]; then
        ui_enter_screen
        ui_render_frame
    fi
}

ui_finish() {
    ui_leave_screen
    if [[ "$UI_PAGED" == 1 ]]; then
        trap - WINCH
        UI_PAGED=0 UI_MODE=plain
    fi
}

ui_cleanup() {
    local pid=$UI_ACTIVE_PID step_log=$UI_ACTIVE_STEP_LOG tick=${UI_SLEEP_TICK:-1} attempts=10
    UI_ACTIVE_PID='' UI_ACTIVE_STEP_LOG=''
    {
        if [[ -n "$pid" ]] && kill -0 "$pid"; then
            kill -TERM -- "-$pid" || kill -TERM "$pid" || :
            [[ "$tick" != 1 ]] || attempts=2
            while (( attempts > 0 )) && kill -0 "$pid"; do
                command sleep "$tick" || :
                attempts=$((attempts - 1))
            done
            if kill -0 "$pid"; then kill -KILL -- "-$pid" || kill -KILL "$pid" || :; fi
        fi
        if [[ -n "$pid" ]]; then wait "$pid" || :; fi
        if [[ -n "$step_log" ]]; then rm -f -- "$step_log" || :; fi
    } 2>/dev/null
    ui_finish
}

ui_setup_pages() {
    local order=$1 UI_RENDERING=1
    UI_PAGE_IDS=() UI_PAGE_STATES=()
    UI_VIEWPORT_LINES=()
    UI_CURRENT_PAGE=-1 UI_COMPLETED_PAGES=0
    UI_PRIOR_FAILED_MODULES=0 UI_PRIOR_FAILED_ITEMS=0
    UI_PRIOR_WARN_MODULES=0 UI_PRIOR_SKIPPED_ITEMS=0
    UI_STARTED=$SECONDS
    if [[ "${PROXY_MODE:-none}" == env || "${PROXY_MODE:-none}" == custom ]]; then
        order="proxy $order"
    fi
    ui_set_remaining_pages "$order"
}

ui_set_remaining_pages() {
    local module UI_RENDERING=1
    UI_PAGE_IDS=("${UI_PAGE_IDS[@]:0:UI_COMPLETED_PAGES}")
    UI_PAGE_STATES=("${UI_PAGE_STATES[@]:0:UI_COMPLETED_PAGES}")
    for module in $1; do
        if [[ "$module" == proxy || " $MODULES " == *" $module "* ]]; then
            UI_PAGE_IDS+=("$module")
            UI_PAGE_STATES+=(pending)
        fi
    done
    UI_PAGE_TOTAL=${#UI_PAGE_IDS[@]}
}

ui_seed_item() {
    UI_ITEM_LABELS+=("$1")
    UI_ITEM_STATES+=(pending)
    UI_ITEM_DETAILS+=('')
}

ui_page_begin() {
    local tool next_page=$((UI_CURRENT_PAGE + 1)) UI_RENDERING=1
    UI_PAGE_STATES[$next_page]=running
    UI_ITEM_LABELS=() UI_ITEM_STATES=() UI_ITEM_DETAILS=()
    UI_VIEWPORT_LINES=() UI_ACTIVE_ITEM_LABEL=''
    UI_ACTIVE_ITEM_INDEX=0 UI_PAGE_FAILED_ITEMS=0 UI_PAGE_SKIPPED_ITEMS=0
    UI_STEP_LABEL='' UI_LAST_ERROR_TAIL=''
    case "$1" in
        proxy) ui_seed_item '外部代理' ;;
        clash) ui_seed_item Clash ;;
        base) for tool in git curl wget vim unzip zsh; do ui_seed_item "$tool"; done ;;
        homebrew) ui_seed_item Homebrew ;;
        antidote) ui_seed_item Antidote; ui_seed_item 'Zsh 插件清单'; ui_seed_item 'Zsh 插件' ;;
        powerlevel10k) ui_seed_item Powerlevel10k; ui_seed_item gitstatusd ;;
        tools)
            for tool in $TOOLS; do ui_seed_item "$tool"; done
            if [[ " $TOOLS " == *' fzf '* ]]; then ui_seed_item 'fzf Zsh 集成'; fi
            ;;
        shell) ui_seed_item '登录 Shell' ;;
    esac
    UI_CURRENT_PAGE=$next_page UI_RENDERING=0
    ui_render_frame
}

ui_upsert_item() {
    local LC_ALL=C i restore_case=0
    if ! shopt -q nocasematch; then shopt -s nocasematch; restore_case=1; fi
    for ((i=0; i<${#UI_ITEM_LABELS[@]}; i++)); do
        [[ "${UI_ITEM_LABELS[$i]}" != "$2" ]] || break
    done
    if [[ "$restore_case" == 1 ]]; then shopt -u nocasematch; fi
    UI_ITEM_LABELS[$i]=$2 UI_ITEM_STATES[$i]=$1 UI_ITEM_DETAILS[$i]=${3:-}
    UI_ACTIVE_ITEM_INDEX=$i UI_ACTIVE_ITEM_LABEL=$2
}

ui_item_running() {
    if [[ "$UI_PAGED" == 1 && "$UI_CURRENT_PAGE" -ge 0 ]]; then
        UI_LAST_ERROR_TAIL=''
        ui_upsert_item running "$@"
        ui_render_frame
    fi
}

ui_on_record_result() {
    ui_write_log "$1" "$2：$3"
    [[ "$UI_CURRENT_PAGE" -ge 0 ]] || return 0
    ui_upsert_item "$@"
    case "$1" in
        failed) UI_PAGE_FAILED_ITEMS=$((UI_PAGE_FAILED_ITEMS + 1)) ;;
        skipped) UI_PAGE_SKIPPED_ITEMS=$((UI_PAGE_SKIPPED_ITEMS + 1)) ;;
    esac
    ui_render_frame
}

ui_page_end() {
    local state=$1 elapsed=$2 dwell
    UI_PAGE_ELAPSED=$elapsed
    UI_PAGE_STATES[$UI_CURRENT_PAGE]=$state
    UI_COMPLETED_PAGES=$((UI_COMPLETED_PAGES + 1))
    UI_PRIOR_FAILED_ITEMS=$((UI_PRIOR_FAILED_ITEMS + UI_PAGE_FAILED_ITEMS))
    UI_PRIOR_SKIPPED_ITEMS=$((UI_PRIOR_SKIPPED_ITEMS + UI_PAGE_SKIPPED_ITEMS))
    if [[ "$state" == failed || "$UI_PAGE_FAILED_ITEMS" -gt 0 ]]; then
        UI_PRIOR_FAILED_MODULES=$((UI_PRIOR_FAILED_MODULES + 1))
        dwell=${UI_FAIL_DWELL:-1}
    else
        dwell=${UI_PASS_DWELL:-0.3}
    fi
    if [[ "$state" == skipped || "$state" == partial ]]; then
        UI_PRIOR_WARN_MODULES=$((UI_PRIOR_WARN_MODULES + 1))
    fi
    ui_render_frame
    if ui_poll_edit_request; then return 0; fi
    if [[ ! "$dwell" =~ ^0+([.]0+)?$ ]]; then
        if [[ "$UI_SLEEP_TICK" == 1 && "$dwell" == *.* ]]; then dwell=1; fi
        sleep "$dwell" || :
    fi
}

ui_write_log() {
    if [[ -n "$UI_LOG_FILE" ]]; then
        { printf '[%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" "$2" >> "$UI_LOG_FILE"; } 2>/dev/null || :
    fi
}

ui_sanitize() {
    local LC_ALL=C line=$1 csi=$'\033''\[[0-?]*[ -/]*[@-~]'
    line=${line%$'\r'}
    line=${line##*$'\r'}
    while [[ "$line" =~ $csi ]]; do
        line=${line/"${BASH_REMATCH[0]}"/}
    done
    line=${line//$'\t'/ }
    UI_SANITIZED=${line//[[:cntrl:]]/}
}

ui_viewport_push() {
    ui_sanitize "$1"
    if [[ "${#UI_VIEWPORT_LINES[@]}" -ge 5 ]]; then
        UI_VIEWPORT_LINES=("${UI_VIEWPORT_LINES[@]:1}")
    fi
    UI_VIEWPORT_LINES+=("$UI_SANITIZED")
}

ui_log_line() {
    local line
    ui_write_log "$1" "$2"
    if [[ "$UI_CURRENT_PAGE" -lt 0 ]]; then
        case "$1" in
            warn) printf '  [警告] %s\n' "$2" >&2 ;;
            error) printf '  [错误] %s\n' "$2" >&2 ;;
        esac
    fi
    if [[ "$UI_PAGED" == 1 && "$UI_CURRENT_PAGE" -ge 0 ]]; then
        while IFS= read -r line; do ui_viewport_push "[$1] $line"; done <<< "$2"
        ui_render_frame
    fi
}

# Decode UTF-8 by byte so Chinese labels are also safe in the C locale.
# The renderer's SGR sequences occupy no columns.
ui_fit_width() {
    local LC_ALL=C value=$1 limit=$2 i=0 count=0 byte code length offset next cell
    local sgr=^$'\033''\[[0-9;]*m' sequence
    UI_FITTED=''
    if [[ "$value" != *[![:print:]]* ]]; then
        UI_FITTED=${value:0:limit}
        UI_FIT_BYTES=${#UI_FITTED}
        return
    fi
    while (( i < ${#value} )); do
        byte=${value:i:1}
        case "$byte" in
            [[:print:]]) length=1; cell=1 ;;
            $'\033')
                if [[ "${value:i}" =~ $sgr ]]; then
                    sequence=${BASH_REMATCH[0]}
                    UI_FITTED+=$sequence
                    i=$((i + ${#sequence}))
                else
                    i=$((i + 1))
                fi
                continue
                ;;
            [[:cntrl:]]) i=$((i + 1)); continue ;;
            *)
                printf -v code '%d' "'$byte"
                code=$((code & 255))
                if (( code >= 194 && code < 224 )); then
                    length=2; code=$((code & 31))
                elif (( code >= 224 && code < 240 )); then
                    length=3; code=$((code & 15))
                elif (( code >= 240 && code < 245 )); then
                    length=4; code=$((code & 7))
                else
                    i=$((i + 1)); continue
                fi
                for ((offset=1; offset<length && i+offset<${#value}; offset++)); do
                    byte=${value:i+offset:1}
                    printf -v next '%d' "'$byte"
                    next=$((next & 255))
                    (( next >= 128 && next < 192 )) || break
                    code=$((code * 64 + (next & 63)))
                done
                if (( offset != length || (length == 3 && code < 0x800) ||
                    (length == 4 && code < 0x10000) || (code >= 0xd800 && code <= 0xdfff) ||
                    code > 0x10ffff || code < 0xa0 )); then
                    i=$((i + 1)); continue
                fi
                cell=1
                if (( (code >= 0x0300 && code <= 0x036f) || (code >= 0x200b && code <= 0x200f) ||
                    (code >= 0xfe00 && code <= 0xfe0f) )); then
                    cell=0
                elif (( (code >= 0x1100 && code <= 0x115f) || code == 0x2329 || code == 0x232a ||
                    (code >= 0x2e80 && code <= 0xa4cf && code != 0x303f) ||
                    (code >= 0xac00 && code <= 0xd7a3) || (code >= 0xf900 && code <= 0xfaff) ||
                    (code >= 0xfe10 && code <= 0xfe6f) || (code >= 0xff01 && code <= 0xff60) ||
                    (code >= 0xffe0 && code <= 0xffe6) || (code >= 0x1f000 && code <= 0x1faff) ||
                    (code >= 0x20000 && code <= 0x3fffd) )); then
                    cell=2
                fi
                ;;
        esac
        (( count + cell <= limit )) || break
        UI_FITTED+=${value:i:length}
        i=$((i + length))
        count=$((count + cell))
    done
    UI_FIT_BYTES=$i
}

ui_mark() {
    UI_MARK_COLOR=0
    case "$1" in
        failed) UI_MARK=$UI_FAIL UI_MARK_COLOR=31 ;;
        skipped|partial) UI_MARK=$UI_WARN UI_MARK_COLOR=33 ;;
        running) UI_MARK=$UI_RUNNING UI_MARK_COLOR=36 ;;
        pending) UI_MARK=$UI_PENDING UI_MARK_COLOR=2 ;;
        *) UI_MARK=$UI_OK UI_MARK_COLOR=32 ;;
    esac
}

ui_frame_line() {
    (( rows > 0 )) || return 0
    ui_fit_width "$1" "$width"
    frame+="${UI_FITTED}"$'\033[0m\033[K\r\n'
    rows=$((rows - 1))
}

ui_menu_wrap() {
    local LC_ALL=C rest UI_FIT_BYTES
    ui_sanitize "$1"
    rest=$UI_SANITIZED
    while :; do
        ui_fit_width "$rest" "$width"
        wrapped+=("$UI_FITTED")
        (( UI_FIT_BYTES > 0 && UI_FIT_BYTES < ${#rest} )) || break
        rest=${rest:UI_FIT_BYTES}
    done
}

ui_render_menu() {
    local frame=$'\033[H' rows=$UI_LINES width=$((UI_COLS - 1)) wrapped=()
    local UI_FITTED UI_SANITIZED i content hint_start start=0 line nav divider=''
    local hint=${UI_MENU_NOTICE:-${UI_MENU_HINT:-}}
    (( width > 0 )) || width=1
    if [[ "$UI_MENU_VIEW" == list ]]; then
        content=${#UI_MENU_LINES[@]}
    else
        for ((i=0; i<${#UI_MENU_LINES[@]}; i++)); do
            ui_menu_wrap "${UI_MENU_LINES[i]}"
        done
        content=${#wrapped[@]}
    fi
    hint_start=${#wrapped[@]}
    [[ -z "$hint" ]] || ui_menu_wrap "$hint"
    # Three header rows and a footer. Text input needs room for the echoed Return.
    UI_MENU_HEIGHT=$((rows - 4 - (${#wrapped[@]} - hint_start)))
    if [[ "$UI_MENU_VIEW" == text ]]; then UI_MENU_HEIGHT=$((UI_MENU_HEIGHT - 1)); fi
    if (( UI_MENU_HEIGHT < 1 || width < 8 )); then
        UI_MENU_HEIGHT=0
        ui_frame_line '请放大终端以查看完整菜单'
        printf '%s\033[J' "${frame%$'\r\n'}" >&2 || :
        return
    fi
    if [[ "$UI_MENU_VIEW" == list ]]; then
        UI_MENU_LAST=$((content - 1))
    else
        UI_MENU_LAST=$((content - UI_MENU_HEIGHT))
    fi
    (( UI_MENU_LAST >= 0 )) || UI_MENU_LAST=0
    (( UI_MENU_CURSOR <= UI_MENU_LAST )) || UI_MENU_CURSOR=$UI_MENU_LAST
    if [[ "$UI_MENU_VIEW" == list ]]; then
        start=$((UI_MENU_CURSOR / UI_MENU_HEIGHT * UI_MENU_HEIGHT))
        nav="↑↓ 移动  ·  ←→ 翻页    $((UI_MENU_CURSOR + 1))/$content"
    else
        start=$UI_MENU_CURSOR
        nav='↑↓ 滚动  ·  ←→ 翻页  ·  回车返回'
        if (( content > UI_MENU_HEIGHT )); then
            nav+="    $((start + 1))–$((start + UI_MENU_HEIGHT))/$content"
        fi
    fi
    ui_frame_line 'oh-my-devboom · 开发环境初始化'
    ui_sanitize "$UI_MENU_TITLE"
    ui_frame_line $'\033[1;36m'"$UI_SANITIZED"
    for ((i=0; i<width; i++)); do divider+=$UI_HORIZONTAL; done
    ui_frame_line "$divider"
    for ((i=start; i<start+UI_MENU_HEIGHT; i++)); do
        line=''
        if (( i < content )); then
            if [[ "$UI_MENU_VIEW" == list ]]; then
                ui_sanitize "${UI_MENU_LINES[i]}"
                if (( i == UI_MENU_CURSOR )); then line=$'\033[7m> '"$UI_SANITIZED"
                else line="  $UI_SANITIZED"; fi
            else
                line=${wrapped[i]}
            fi
        fi
        ui_frame_line "$line"
    done
    for ((i=hint_start; i<${#wrapped[@]}; i++)); do ui_frame_line "${wrapped[i]}"; done
    if [[ "$UI_MENU_VIEW" == text ]]; then
        printf '%s\033[J输入 › \033[?25h' "$frame" >&2 || :
    else
        ui_frame_line "$nav"
        printf '%s\033[J' "${frame%$'\r\n'}" >&2 || :
    fi
}

ui_read_menu_key() {
    local LC_ALL=C byte sequence status
    UI_MENU_KEY=''
    status=0
    IFS= read -r -n 1 byte || status=$?
    (( status <= 128 )) || return 0
    (( status == 0 )) || return 1
    case "$byte" in
        ''|$'\r') UI_MENU_KEY=enter ;;
        ' ') UI_MENU_KEY=space ;;
        $'\004') return 1 ;;
        $'\033')
            # CSI and SS3 cursor keys. Limit the wait for a lone or incomplete Escape.
            IFS= read -r -n 1 -t 1 byte || return 0
            [[ "$byte" != $'\004' ]] || return 1
            [[ "$byte" == '[' || "$byte" == O ]] || return 0
            sequence=''
            while IFS= read -r -n 1 -t 1 byte; do
                [[ "$byte" != $'\004' ]] || return 1
                sequence+=$byte
                [[ "$byte" != [@-~] ]] || break
                [[ -n "$byte" && ${#sequence} -lt 32 ]] || return 0
            done
            case "$sequence" in
                A) UI_MENU_KEY=up ;; B) UI_MENU_KEY=down ;;
                C|6~) UI_MENU_KEY=next ;; D|5~) UI_MENU_KEY=previous ;;
                H|1~|7~) UI_MENU_KEY=home ;; F|4~|8~) UI_MENU_KEY=end ;;
            esac
            ;;
        [![:cntrl:]]) UI_MENU_KEY=unmapped ;;
    esac
    return 0
}

ui_menu_read() {
    local UI_MENU_VIEW=${1:-list} UI_MENU_HEIGHT=0 UI_MENU_LAST=0 UI_MENU_NOTICE='' status=0
    ui_enter_screen
    UI_MENU_TTY_STATE=$(stty -g) || return 1
    # Keep ISIG enabled for Ctrl-C. Restore cooked input before foreground prompts.
    if ! stty -icanon -echo min 1 time 0; then ui_restore_menu_input; return 1; fi
    while :; do
        ui_render_frame
        if ! ui_read_menu_key; then status=1; break; fi
        (( UI_MENU_HEIGHT > 0 )) || continue
        if [[ "$UI_MENU_VIEW" == list && "$UI_MENU_KEY" == unmapped ]]; then
            UI_MENU_NOTICE='请用方向键和空格操作，回车返回选择。'
            continue
        fi
        if [[ -n "$UI_MENU_NOTICE" && -n "$UI_MENU_KEY" ]]; then
            UI_MENU_NOTICE=''
            [[ "$UI_MENU_KEY" != enter ]] || continue
        fi
        case "$UI_MENU_KEY" in
            up) UI_MENU_CURSOR=$((UI_MENU_CURSOR - 1)) ;;
            down) UI_MENU_CURSOR=$((UI_MENU_CURSOR + 1)) ;;
            previous) UI_MENU_CURSOR=$((UI_MENU_CURSOR - UI_MENU_HEIGHT)) ;;
            next) UI_MENU_CURSOR=$((UI_MENU_CURSOR + UI_MENU_HEIGHT)) ;;
            home) UI_MENU_CURSOR=0 ;;
            end) UI_MENU_CURSOR=$UI_MENU_LAST ;;
            enter) break ;;
            space) if [[ "$UI_MENU_VIEW" == list ]]; then break; fi ;;
        esac
        (( UI_MENU_CURSOR >= 0 )) || UI_MENU_CURSOR=0
        (( UI_MENU_CURSOR <= UI_MENU_LAST )) || UI_MENU_CURSOR=$UI_MENU_LAST
    done
    ui_restore_menu_input
    return "$status"
}

ui_menu_details() {
    local UI_MENU_CURSOR=0 UI_MENU_HINT=''
    ui_menu_read details
}

ui_menu_text() {
    local UI_MENU_VIEW=text UI_MENU_CURSOR=0 UI_MENU_HEIGHT=0 UI_MENU_LAST=0 status
    ui_enter_screen
    ui_render_frame
    while :; do
        status=0
        IFS= read -r UI_MENU_ANSWER || status=$?
        (( status > 128 )) || break
    done
    printf '\033[?25l' >&2 || :
    return "$status"
}

ui_render_frame() {
    [[ "$UI_IN_ALT_SCREEN" == 1 && "${UI_RENDERING:-0}" == 0 ]] || return 0
    local UI_RENDERING=1 UI_FITTED UI_MARK UI_MARK_COLOR UI_SANITIZED
    if [[ -n "${UI_MENU_VIEW:-}" ]]; then ui_render_menu; return; fi
    [[ "$UI_CURRENT_PAGE" -ge 0 ]] || return 0
    local frame=$'\033[H' rows=$UI_LINES width=$((UI_COLS - 1)) height=$((UI_LINES - 13)) output_height=5
    local esc=$'\033' reset=$'\033[0m' dim=$'\033[2m' red=$'\033[31m' yellow=$'\033[33m'
    local module=${UI_PAGE_IDS[$UI_CURRENT_PAGE]} page_state=${UI_PAGE_STATES[$UI_CURRENT_PAGE]}
    local elapsed=$((SECONDS - UI_STARTED)) item_total=${#UI_ITEM_LABELS[@]} item_done=0
    local i label state detail start=0 shown count=0 percent progress='' divider='' line caption
    local stepper='' styled='' compact='' separator='' mark margin=0
    local failed=$UI_PRIOR_FAILED_ITEMS skipped=$UI_PRIOR_SKIPPED_ITEMS

    (( height >= 3 )) || height=3
    # A resize can shrink a terminal that qualified when the wizard started.
    if (( rows < 16 )); then
        height=$((rows >= 11 ? 3 : rows > 8 ? rows - 8 : 0))
        output_height=$((rows > 8 + height ? rows - 8 - height : 0))
    fi
    (( width > 0 )) || width=1
    printf -v line 'oh-my-devboom · 开发环境初始化    已用时 %02d:%02d' "$((elapsed / 60))" "$((elapsed % 60))"
    ui_frame_line "$line"
    for ((i=0; i<UI_PAGE_TOTAL; i++)); do
        label=$(module_label "${UI_PAGE_IDS[$i]}")
        ui_mark "${UI_PAGE_STATES[$i]}"
        mark="${esc}[${UI_MARK_COLOR}m$UI_MARK$reset"
        stepper+="${separator}[$UI_MARK $label]"
        styled+="${separator}[$mark $label]"
        compact+="$separator$mark"
        separator=$UI_ARROW
    done
    ui_fit_width "$stepper" "$width"
    if [[ "$UI_FITTED" != "$stepper" ]]; then styled=$compact; fi
    ui_frame_line "$styled"
    if [[ "$UI_PRIOR_FAILED_MODULES" -gt 0 || "$UI_PRIOR_FAILED_ITEMS" -gt 0 ]]; then
        line="$red$UI_FAIL 此前有 ${UI_PRIOR_FAILED_MODULES} 个阶段出现失败项（共 ${UI_PRIOR_FAILED_ITEMS} 项，结束后查看详情）"
    elif [[ "$UI_PRIOR_WARN_MODULES" -gt 0 ]]; then
        line="$yellow$UI_WARN 此前有 ${UI_PRIOR_WARN_MODULES} 个阶段包含跳过或部分完成项"
    else
        line="${dim}环境 ${OS:-}/${DISTRO:-}/${ARCH:-} · ${PACKAGE_MANAGER:-} · mirror=${MIRROR_PROFILE:-}"
    fi
    ui_frame_line "$line"
    for ((i=0; i<width; i++)); do divider+=$UI_HORIZONTAL; done
    ui_frame_line "$divider"

    for ((i=0; i<item_total; i++)); do
        case "${UI_ITEM_STATES[$i]}" in pending|running) ;; *) item_done=$((item_done + 1)) ;; esac
    done
    label=$(module_label "$module")
    line="  $label ($module) · 第 $((UI_CURRENT_PAGE + 1))/$UI_PAGE_TOTAL 页 · 进度 $item_done/$item_total"
    if [[ "$page_state" != running ]]; then line+=" · ${UI_PAGE_ELAPSED}s"; fi
    ui_frame_line "$line"
    shown=$item_total
    if (( height == 0 )); then
        shown=0
    elif (( shown > height )); then
        shown=$((height > 1 ? height - 1 : 1))
        start=$((UI_ACTIVE_ITEM_INDEX - shown / 2))
        (( start >= 0 )) || start=0
        (( start + shown <= item_total )) || start=$((item_total - shown))
    fi
    for ((i=start; i<start+shown; i++)); do
        state=${UI_ITEM_STATES[$i]}
        ui_mark "$state"
        ui_sanitize "${UI_ITEM_LABELS[$i]}"
        line="  ${esc}[${UI_MARK_COLOR}m$UI_MARK$reset $UI_SANITIZED"
        ui_sanitize "${UI_ITEM_DETAILS[$i]}"
        if [[ -n "$UI_SANITIZED" ]]; then line+=" · $UI_SANITIZED"; fi
        ui_frame_line "$line"
    done
    count=$shown
    if (( shown < height && item_total > shown )); then
        ui_frame_line "  ${dim}… 还有 $((item_total - shown)) 项"
        count=$((count + 1))
    elif (( shown == 0 && height > 0 )); then
        ui_frame_line "  ${dim}暂无条目"
        count=1
    fi
    for ((i=count; i<height; i++)); do ui_frame_line ''; done

    caption=${UI_ACTIVE_ITEM_LABEL:-${UI_STEP_LABEL:-等待}}
    ui_sanitize "$caption"
    line="当前输出（${UI_SANITIZED}）"
    if [[ -n "$UI_ACTIVE_PID" ]]; then
        elapsed=$((SECONDS - UI_STEP_STARTED))
        printf -v detail '  %s %02d:%02d' "${UI_SPINNER[$UI_SPINNER_INDEX]}" "$((elapsed / 60))" "$((elapsed % 60))"
        line+=$detail
    fi
    ui_frame_line "$line"
    (( width <= 5 )) || margin=$((width - 5))
    for ((i=0; i<output_height; i++)); do
        ui_fit_width "${UI_VIEWPORT_LINES[$i]:-}" "$margin"
        ui_frame_line "  $UI_VERTICAL $UI_FITTED"
    done

    if [[ "$page_state" == running ]]; then
        failed=$((failed + UI_PAGE_FAILED_ITEMS))
        skipped=$((skipped + UI_PAGE_SKIPPED_ITEMS))
    fi
    percent=$((100 * UI_COMPLETED_PAGES / UI_PAGE_TOTAL))
    for ((i=0; i<8; i++)); do
        if (( i < 8 * UI_COMPLETED_PAGES / UI_PAGE_TOTAL )); then progress+=$UI_FILLED; else progress+=$UI_EMPTY; fi
    done
    line="失败 $failed"
    if (( failed > 0 )); then line="$red$line$reset"; fi
    ui_frame_line "总进度 [$progress] $percent% ($UI_COMPLETED_PAGES/$UI_PAGE_TOTAL 阶段) · $line · 跳过 $skipped"
    ui_sanitize "$UI_LOG_FILE"
    line="日志 $UI_SANITIZED"
    if [[ "${UI_EDIT_REQUESTED:-0}" == 1 ]]; then
        line="已请求调整，等待当前阶段结束 · $line"
    elif [[ "${UI_EDIT_AVAILABLE:-0}" == 1 && -t 0 ]]; then
        line=$'\033[1;36m'"e + 回车：本阶段结束后调整计划$reset · $dim$line"
    fi
    ui_frame_line "$dim$line"
    printf '%s\033[J' "${frame%$'\r\n'}" >&2 || :
}

ui_step_viewport() {
    local dest=$1 line size=''
    UI_VIEWPORT_LINES=()
    if [[ "${#viewport_before[@]}" -gt 0 ]]; then UI_VIEWPORT_LINES=("${viewport_before[@]}"); fi
    while IFS= read -r line || [[ -n "$line" ]]; do
        ui_viewport_push "$line"
    done < <(tail -n 5 -- "$UI_ACTIVE_STEP_LOG")
    if [[ -n "$dest" && -f "$dest" ]]; then
        if [[ "${OS:-}" == macos ]]; then
            size=$(stat -f%z -- "$dest" 2>/dev/null) || size=''
        else
            size=$(stat -c%s -- "$dest" 2>/dev/null) || size=''
        fi
        if [[ ! "$size" =~ ^[0-9]+$ ]]; then
            size=$(wc -c < "$dest" 2>/dev/null) || size=''
            size=${size//[[:space:]]/}
        fi
        if [[ "$size" =~ ^[0-9]+$ ]]; then ui_viewport_push "已下载 $size B"; fi
    fi
}

ui_save_error_tail() {
    local line count=0 i error_lines=()
    while IFS= read -r line || [[ -n "$line" ]]; do
        ui_sanitize "$line"
        [[ "$UI_SANITIZED" == *[![:space:]]* ]] || continue
        error_lines[$((count % 8))]=$UI_SANITIZED
        count=$((count + 1))
    done < "$UI_ACTIVE_STEP_LOG"
    i=$((count > 8 ? count - 8 : 0))
    for ((; i<count; i++)); do
        UI_LAST_ERROR_TAIL+="${UI_LAST_ERROR_TAIL:+$'\n'}${error_lines[$((i % 8))]}"
    done
}

ui_run_command() {
    local dest=$1 label=$2 status=0 command_text viewport_before=() monitor=0
    shift 2
    UI_LAST_ERROR_TAIL=''
    if [[ "$UI_PAGED" == 0 && -z "$UI_LOG_FILE" ]]; then
        "$@"
        return $?
    fi
    printf -v command_text '%q ' "$@"
    ui_write_log command "$label · ${command_text% }"
    if [[ "$UI_PAGED" == 0 ]]; then
        # Separate tees keep stdout usable as data and wait for both streams.
        {
            if (
                if "$@" 2>&3 | tee -a -- "$UI_LOG_FILE"; then
                    exit "${PIPESTATUS[0]}"
                else
                    exit "${PIPESTATUS[0]}"
                fi
            ) 3>&1 1>&4 | tee -a -- "$UI_LOG_FILE" >&2; then
                return "${PIPESTATUS[0]}"
            else
                return "${PIPESTATUS[0]}"
            fi
        } 4>&1
    fi

    if ! UI_ACTIVE_STEP_LOG=$(mktemp "${TMPDIR:-/tmp}/oh-my-devboom-step.XXXXXX" 2>/dev/null); then
        ui_log_line warn '无法创建临时日志，命令输出将在普通屏幕显示。'
        ui_suspend
        "$@" || status=$?
        ui_resume
        return "$status"
    fi
    if [[ "${#UI_VIEWPORT_LINES[@]}" -gt 0 ]]; then viewport_before=("${UI_VIEWPORT_LINES[@]}"); fi
    UI_STEP_LABEL=$label UI_STEP_STARTED=$SECONDS UI_SPINNER_INDEX=0
    # Give the command a process group so cleanup can signal its children too.
    [[ $- != *m* ]] || monitor=1
    set -m
    (
        UI_PAGED=0 UI_LOG_FILE=''
        "$@"
    ) </dev/null > "$UI_ACTIVE_STEP_LOG" 2>&1 &
    UI_ACTIVE_PID=$!
    [[ "$monitor" == 1 ]] || set +m
    while kill -0 "$UI_ACTIVE_PID" 2>/dev/null; do
        ui_step_viewport "$dest"
        ui_render_frame
        sleep "$UI_SLEEP_TICK"
        UI_SPINNER_INDEX=$(((UI_SPINNER_INDEX + 1) % ${#UI_SPINNER[@]}))
    done
    wait "$UI_ACTIVE_PID" 2>/dev/null || status=$?
    UI_ACTIVE_PID=''
    ui_step_viewport "$dest"
    { { cat -- "$UI_ACTIVE_STEP_LOG"; printf '\n'; } >> "$UI_LOG_FILE"; } 2>/dev/null || :
    if [[ "$status" != 0 ]]; then ui_save_error_tail; fi
    rm -f -- "$UI_ACTIVE_STEP_LOG"
    UI_ACTIVE_STEP_LOG=''
    ui_render_frame
    return "$status"
}

ui_run_logged() { ui_run_command '' "$@"; }
ui_run_download() { ui_run_command "$@"; }
