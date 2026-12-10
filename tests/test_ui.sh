#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

unset CI
export TERM=xterm LC_ALL=C.UTF-8 OH_MY_DEVBOOM_UI_TEST_TTY=1
export UI_TEST_LINES=24 UI_TEST_COLUMNS=120 UI_PASS_DWELL=0 UI_FAIL_DWELL=0
bootstrap="$REPO_ROOT/bootstrap.sh"
alt_enter=$'\033[?1049h\033[?25l'
alt_leave=$'\033[?25h\033[?1049l'

output=$("$BASH_BIN" "$bootstrap" --help)
[[ "$output" == *--verbose* && "$output" == *-v,* && "$output" == *--plain* && "$output" == *--log-file* ]] ||
    fail 'Help omits a progress or log option'
for mode in --status --dry-run; do
    output=$("$BASH_BIN" "$bootstrap" "$mode" --modules dotfiles --log-file "$XDG_CACHE_HOME/inspect.log" 2>&1)
    [[ "$output" != *"$alt_enter"* && ! -e "$XDG_CACHE_HOME" ]] || fail "$mode created UI state"
done
for flag in -v --verbose --plain; do
    output=$("$BASH_BIN" "$bootstrap" "$flag" --modules dotfiles --dotfiles git --non-interactive 2>&1)
    [[ "$output" == *'[1/1] 配置部署 (dotfiles) · 开始'* && "$output" == *'[完成] 配置部署 · '* &&
        "$output" != *"$alt_enter"* && ! -e "$XDG_CACHE_HOME" ]] || fail "$flag changed plain progress or created a cache"
done
for value in '' --plain; do
    if "$BASH_BIN" "$bootstrap" --log-file "$value" > "$TEST_ROOT/report" 2>&1; then
        fail 'Invalid --log-file value was accepted'
    fi
    [[ "$(cat "$TEST_ROOT/report")" == *'--log-file requires a value'* ]] || fail 'Missing --log-file diagnostic'
done
if "$BASH_BIN" "$bootstrap" --log-file > "$TEST_ROOT/report" 2>&1; then
    fail 'Missing --log-file value was accepted'
fi
cli_log="$TEST_ROOT/local logs/session.log"
output=$("$BASH_BIN" "$bootstrap" --plain --log-file "$cli_log" --modules dotfiles --dotfiles git --non-interactive 2>&1)
[[ -f "$cli_log" && "$output" == *"完整日志：$cli_log"* && ! -e "$XDG_CACHE_HOME" ]] || fail 'Explicit CLI log was not reported'

# shellcheck source=../bootstrap.sh
source "$bootstrap"
OS=linux DISTRO=fixture ARCH=x86_64 PACKAGE_MANAGER=apt-get MIRROR_PROFILE=direct
MODULES='base homebrew tools dotfiles shell'
TOOLS='uv fzf rg zellij nvtop gh yq eza'
execution_order='clash base homebrew antidote powerlevel10k tools dotfiles shell'

for scenario in non_tty ci dumb plain verbose short narrow forced; do
    (
        expected_mode=plain expected_paged=0
        case "$scenario" in
            non_tty) OH_MY_DEVBOOM_UI_TEST_TTY=0 ;;
            ci) CI=1 ;;
            dumb) TERM=dumb ;;
            plain) UI_PLAIN=1 ;;
            verbose) UI_VERBOSE=1; expected_mode=verbose ;;
            short) UI_TEST_LINES=15 ;;
            narrow) UI_TEST_COLUMNS=59 ;;
            forced) expected_mode=paged; expected_paged=1; UI_TEST_LINES=16; UI_TEST_COLUMNS=60 ;;
        esac
        ui_init "$execution_order"
        assert_equal "$expected_mode|$expected_paged" "$UI_MODE|$UI_PAGED" "UI selection for $scenario"
        if [[ "$expected_paged" == 0 ]]; then
            [[ -z "$UI_LOG_FILE" && ! -e "$XDG_CACHE_HOME" ]] || fail "$scenario created a log"
        else
            [[ "$UI_LOG_FILE" == "$XDG_CACHE_HOME/oh-my-devboom/logs/install-"*.log && -f "$UI_LOG_FILE" ]] ||
                fail 'Paged mode did not open its default log'
        fi
        ui_finish
    ) 2> "$TEST_ROOT/selection" || { cat "$TEST_ROOT/selection" >&2; fail "Mode selection failed for $scenario"; }
    if [[ "$scenario" == forced ]]; then
        output=$(cat "$TEST_ROOT/selection")
        [[ "$output" == *"$alt_enter"*"$alt_leave"* ]] || fail 'Paged screen did not enter and leave the alternate buffer'
    fi
done

output=$("$BASH_BIN" "$bootstrap" --modules dotfiles --dotfiles git --non-interactive \
    --log-file "$TEST_ROOT/paged-cli.log" 2>&1)
[[ "$output" == *"$alt_enter"*'配置部署 (dotfiles)'*"$alt_leave"*'安装结果'* &&
    "$output" != *'[1/1] 配置部署 (dotfiles) · 开始'* ]] || fail 'Paged install did not use the wizard and restore the screen before the summary'

plain_frame() {
    LC_ALL=C sed -E $'s/\033\\[[0-?]*[ -/]*[@-~]//g' "$1" | tr -d '\r'
}

UI_LOG_FILE_EXPLICIT="$TEST_ROOT/paged.log"
ui_init "$execution_order" 2> "$TEST_ROOT/screen"
assert_equal 5 "$UI_PAGE_TOTAL" 'Only enabled modules become pages'
ui_page_begin base 2>> "$TEST_ROOT/screen"
CURRENT_MODULE=base
record_result failed git '基础工具故障详情' 2>> "$TEST_ROOT/screen"
ui_page_end failed 0 2>> "$TEST_ROOT/screen"
ui_page_begin homebrew 2>> "$TEST_ROOT/screen"
CURRENT_MODULE=homebrew
record_result skipped Homebrew '跳过本次安装' 2>> "$TEST_ROOT/screen"
ui_page_end skipped 0 2>> "$TEST_ROOT/screen"
ui_page_begin tools 2>> "$TEST_ROOT/screen"
CURRENT_MODULE=tools
record_result ready uv '可用' 2>> "$TEST_ROOT/screen"
ui_page_end complete 0 2>> "$TEST_ROOT/screen"
ui_page_begin dotfiles 2> "$TEST_ROOT/frame"
output=$(plain_frame "$TEST_ROOT/frame")
[[ "$output" == *'✗ 基础工具'*'! Homebrew'*'✓ 开发工具'*'● 配置部署'*'○ 默认 Shell'* ]] || fail 'Stepper omits a page state or displays pages out of order'
[[ "$output" == *'✗ 此前有 1 个阶段出现失败项（共 1 项，结束后查看详情）'* &&
    "$output" != *基础工具故障详情* && "$output" == *'失败 1'*'跳过 1'* ]] || fail 'Later page lost the accumulated counts or exposed previous item details'

(
    UI_TEST_LINES=16 UI_TEST_COLUMNS=60
    MODULES=tools
    ui_init "$execution_order"
    ui_page_begin tools
    ui_item_running NVTOP '检测版本'
    assert_equal 9 "${#UI_ITEM_LABELS[@]}" 'ASCII case-insensitive lookup reuses the existing item'
    for index in 1 2 3 4 5 6; do
        ui_log_line INFO "viewport-line-$index"
    done
    ui_log_line INFO $'old-segment\r\033[31mviewport-line-7'"$(printf '中%.s' {1..70})"$'\033[0m'
    ui_render_frame 2> "$TEST_ROOT/viewport"
    ui_finish
) 2>> "$TEST_ROOT/screen"
output=$(plain_frame "$TEST_ROOT/viewport")
[[ "$output" == *'… 还有 '* && ( "$output" == *nvtop* || "$output" == *NVTOP* ) && "$output" != *'○ uv'* ]] ||
    fail 'Short terminal did not show the active checklist window'
[[ "$output" != *viewport-line-1* && "$output" != *viewport-line-2* && "$output" != *old-segment* ]] ||
    fail 'Live output retained old lines or carriage-return segments'
for index in 3 4 5 6 7; do
    [[ "$output" == *"viewport-line-$index"* ]] || fail "Viewport lost recent line $index"
done
[[ "$(cat "$TEST_ROOT/viewport")" != *$'\033[31mviewport-line-7'* ]] || fail 'Raw ANSI leaked from command output'
[[ "$(plain_frame "$TEST_ROOT/viewport" | awk 'END { print NR }')" -le 16 ]] || fail 'Frame exceeds the terminal height'
truncated=${output#*viewport-line-7}
truncated=${truncated%%$'\n'*}
truncated=${truncated%…}
[[ -n "$truncated" && -z "${truncated//中/}" && $((15 + 2 * ${#truncated})) -le 60 ]] ||
    fail 'Long CJK output exceeded the terminal width or split a character'

(
    unset UI_FAIL_DWELL UI_PASS_DWELL
    sleep() { printf '%s\n' "$1" >> "$TEST_ROOT/dwell"; }
    ui_init "$execution_order"
    ui_page_begin base
    ui_page_end failed 0
    ui_page_begin homebrew
    ui_page_end complete 0
    ui_finish
) 2>> "$TEST_ROOT/screen"
assert_equal $'1\n0.3' "$(cat "$TEST_ROOT/dwell")" 'Failed and completed pages use their default dwell times'

(
    UI_PLAIN=1 UI_LOG_FILE_EXPLICIT="$TEST_ROOT/plain-command.log"
    ui_init "$execution_order"
    status=0
    ui_run_logged 'Plain command' "$BASH_BIN" -c 'printf "stdout-line\n"; printf "stderr-line\n" >&2; exit 7' \
        > "$TEST_ROOT/plain-stdout" 2> "$TEST_ROOT/plain-stderr" || status=$?
    assert_equal 7 "$status" 'Plain logged command returns its exact status'
    assert_equal stdout-line "$(cat "$TEST_ROOT/plain-stdout")" 'Plain stdout is preserved'
    assert_equal stderr-line "$(cat "$TEST_ROOT/plain-stderr")" 'Plain stderr is preserved'
    logged=$(cat "$UI_LOG_FILE")
    [[ "$logged" == *'Plain command'* && "$logged" == *stdout-line* && "$logged" == *stderr-line* ]] ||
        fail 'Plain explicit log missed the command or a stream'
)

ui_item_running '配置部署' 2>> "$TEST_ROOT/screen"
status=0
ui_run_logged 'Paged command' "$BASH_BIN" -c '
    for line in 1 2 3 4 5 6 7 8; do printf "failure-line-%s\n\n" "$line"; done
    printf "discarded\r\033[31mfailure-line-9\033[0m\n" >&2
    exit 17
' > "$TEST_ROOT/paged-stdout" 2>> "$TEST_ROOT/screen" || status=$?
assert_equal 17 "$status" 'Paged logged command returns its exact status'
[[ ! -s "$TEST_ROOT/paged-stdout" && -z "$UI_ACTIVE_PID" && -z "$UI_ACTIVE_STEP_LOG" ]] || fail 'Paged command leaked stdout, process or temp log state'
[[ "$(cat "$UI_LOG_FILE")" == *'Paged command'*'failure-line-1'*'failure-line-9'* ]] || fail 'Session log omitted paged command output'
[[ "$UI_LAST_ERROR_TAIL" == *failure-line-2*failure-line-9* && "$UI_LAST_ERROR_TAIL" != *failure-line-1* &&
    "$UI_LAST_ERROR_TAIL" != *discarded* && "$UI_LAST_ERROR_TAIL" != *$'\033'* ]] || fail 'Paged error tail missed lines or retained raw terminal data'
CURRENT_MODULE=dotfiles
record_result failed '配置部署' '执行失败' 2>> "$TEST_ROOT/screen"
assert_equal failure-line-9 "${RESULT_ERROR_TAILS[$((RESULT_COUNT - 1))]##*$'\n'}" 'Failure stores its command error tail'

ui_run_download "$TEST_ROOT/download.bin" '下载 fixture' "$BASH_BIN" -c 'printf "download bytes" > "$1"; sleep 0.6' \
    fixture "$TEST_ROOT/download.bin" 2> "$TEST_ROOT/download-frames"
[[ "$(plain_frame "$TEST_ROOT/download-frames")" == *'已下载 14 B'* ]] || fail 'Download progress never showed the downloaded byte size'

ui_suspend 2> "$TEST_ROOT/suspend"
assert_equal 0 "$UI_IN_ALT_SCREEN" 'Suspend restores the primary screen'
assert_equal "$alt_leave" "$(cat "$TEST_ROOT/suspend")" 'Suspend restores the cursor and leaves the alternate buffer'
ui_resume 2> "$TEST_ROOT/resume"
assert_equal 1 "$UI_IN_ALT_SCREEN" 'Resume restores the alternate screen'
[[ "$(cat "$TEST_ROOT/resume")" == "$alt_enter"* && "$(plain_frame "$TEST_ROOT/resume")" == *配置部署* ]] || fail 'Resume did not redraw the current page'

command sleep 30 &
UI_ACTIVE_PID=$!
active_pid=$UI_ACTIVE_PID
UI_ACTIVE_STEP_LOG="$TEST_ROOT/active-step.log"
: > "$UI_ACTIVE_STEP_LOG"
ui_cleanup 2> "$TEST_ROOT/cleanup"
ui_cleanup 2>> "$TEST_ROOT/cleanup"
[[ ! -e "$TEST_ROOT/active-step.log" && -z "$UI_ACTIVE_PID" ]] || fail 'Cleanup left active step state'
if kill -0 "$active_pid" 2>/dev/null; then fail 'Cleanup left an active child'; fi
assert_equal "$alt_leave" "$(cat "$TEST_ROOT/cleanup")" 'Repeated cleanup restores the screen exactly once'
ui_finish

MODULE_COUNT=1 MODULE_IDS=(dotfiles) MODULE_STATES=(failed) MODULE_TIMES=(0)
CONFIG_FILE="$REPO_ROOT/config/default.conf" CONFLICT_POLICY=skip DOTFILES_EXPLICIT=0
ALLOW_REMOTE=0 INTERACTIVE=0
output=$(print_install_summary 0)
[[ "$output" == *需关注*$'\n    failure-line-2\n'* && "$output" == *"完整日志：$UI_LOG_FILE"* ]] || fail 'Install summary omitted the indented error tail or log location'

if command -v script >/dev/null 2>&1; then
    fixture_root="$TEST_ROOT/confirmation"
    mkdir -p "$fixture_root/modules"
    printf '[modules]\nantidote=true\n' > "$fixture_root/default.conf"
    cat > "$fixture_root/modules/antidote.sh" <<'FIXTURE'
module_antidote() {
    printf '%s/%s\n' "$ALLOW_REMOTE" "$REMOTE_AUTH_DECIDED" > "$ROOT_DIR/decision"
    approve_remote 'fixture remote step' https://example.invalid/fixture || return $?
    printf 'authorized\n' > "$ROOT_DIR/remote-step"
    record_result ready Antidote 'fixture ready'
}
FIXTURE
    cat > "$TEST_ROOT/confirmation.sh" <<'FIXTURE'
source "$1/bootstrap.sh"
ROOT_DIR=$2
detect_system() {
    OS=linux DISTRO=fixture ARCH=x86_64 USER_ID=0 HAS_SUDO=0 IN_CONTAINER=0 PACKAGE_MANAGER=apt-get
}
status=0
main --config "$ROOT_DIR/default.conf" --plain || status=$?
printf '%s\n' "$status" > "$ROOT_DIR/status"
FIXTURE
    for answer in y s n; do
        rm -f "$fixture_root/decision" "$fixture_root/remote-step" "$fixture_root/status"
        # Keep the input open until the PTY child has read the reply and exited main.
        (
            printf '%s\n' "$answer"
            for ((attempt=0; attempt<100; attempt++)); do
                [[ ! -e "$fixture_root/status" ]] || break
                command sleep 0.05
            done
        ) | {
            case "$(uname -s)" in
                Darwin) script -q /dev/null "$BASH_BIN" "$TEST_ROOT/confirmation.sh" "$REPO_ROOT" "$fixture_root" ;;
                Linux)
                    printf -v tty_command '%q ' "$BASH_BIN" "$TEST_ROOT/confirmation.sh" "$REPO_ROOT" "$fixture_root"
                    SHELL="$BASH_BIN" script -q -c "$tty_command" /dev/null
                    ;;
            esac
        } > "$TEST_ROOT/confirmation-output" 2>&1
        output=$(cat "$TEST_ROOT/confirmation-output")
        [[ "$output" == *'[y/s/N]'* && "$output" != *'[y/s/N]'*'[y/s/N]'* && "$output" != *'[y/N]'* ]] ||
            fail "Answer $answer did not use exactly one upfront prompt: $output"
        assert_equal 0 "$(cat "$fixture_root/status")" "Exit status for answer $answer"
        case "$answer" in
            y) assert_equal '1/1' "$(cat "$fixture_root/decision")" 'Yes authorizes remote steps'
                [[ -f "$fixture_root/remote-step" ]] || fail 'Yes did not execute the remote fixture' ;;
            s) assert_equal '0/1' "$(cat "$fixture_root/decision")" 'Skip resolves authorization upfront'
                [[ ! -e "$fixture_root/remote-step" && "$output" == *'[跳过]'* ]] || fail 'Skip executed the remote fixture' ;;
            n) [[ ! -e "$fixture_root/decision" && "$output" == *'已取消安装。'* ]] || fail 'Cancel executed a module' ;;
        esac
    done
else
    printf 'SKIP: upfront confirmation requires script for a real TTY\n'
fi
