#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"
GITHUB_PROXY=''
GIT_TIMEOUT=37
# Record and shorten the network timer; retain the one-second cleanup delay.
sleep() {
    if [[ "$1" != 1 ]]; then
        printf '%s\n' "$1" > "$NETWORK_TEST_DIR/timer-seconds"
        command sleep "$NETWORK_TIMER_SECONDS" &
        printf '%s\n' "$!" > "$NETWORK_TEST_DIR/timer.pid"
        wait "$!"
    else
        command sleep "$@"
    fi
}
cat > "$TEST_ROOT/git-download-fixture.sh" <<'FIXTURE'
printf '%s\n' "$$" > "$NETWORK_TEST_DIR/command.pid"
printf '%s\n' "$PPID" > "$NETWORK_TEST_DIR/helper.pid"
printf '%s %s %s\n' "$GIT_TERMINAL_PROMPT" "$GIT_HTTP_LOW_SPEED_LIMIT" "$GIT_HTTP_LOW_SPEED_TIME" > "$NETWORK_TEST_DIR/env"
[[ "$NETWORK_SCENARIO" != timeout ]] || trap '' TERM
[[ "$NETWORK_SCENARIO" != timeout_success ]] || trap 'exit 0' TERM
sleep 30 &
printf '%s\n' "$!" > "$NETWORK_TEST_DIR/child.pid"
case "$NETWORK_SCENARIO" in
    success) sleep 0.1; exit 0 ;;
    failure) sleep 0.1; exit 7 ;;
    *) wait ;;
esac
FIXTURE
for NETWORK_SCENARIO in success failure timeout timeout_success cancel; do
    export NETWORK_SCENARIO NETWORK_TEST_DIR="$TEST_ROOT/$NETWORK_SCENARIO" NETWORK_TIMER_SECONDS=30
    mkdir -p "$NETWORK_TEST_DIR"
    case "$NETWORK_SCENARIO" in timeout*) NETWORK_TIMER_SECONDS=0.2 ;; esac
    status=0
    if [[ "$NETWORK_SCENARIO" == cancel ]]; then
        run_git_download "$BASH_BIN" "$TEST_ROOT/git-download-fixture.sh" > "$NETWORK_TEST_DIR/output" 2>&1 &
        helper_pid=$!
        for attempt in 1 2 3 4 5 6 7 8 9 10; do
            [[ ! -f "$NETWORK_TEST_DIR/child.pid" ]] || break
            command sleep 0.05
        done
        kill -TERM "$(cat "$NETWORK_TEST_DIR/helper.pid")"
        wait "$helper_pid" || status=$?
    else
        run_git_download "$BASH_BIN" "$TEST_ROOT/git-download-fixture.sh" > "$NETWORK_TEST_DIR/output" 2>&1 || status=$?
    fi
    expected=1
    [[ "$NETWORK_SCENARIO" != success ]] || expected=0
    assert_equal "$expected" "$status" "Git download $NETWORK_SCENARIO status"
    assert_equal "$GIT_TIMEOUT" "$(cat "$NETWORK_TEST_DIR/timer-seconds")" 'Git helper uses the configured timer duration'
    case "$NETWORK_SCENARIO" in
        timeout*) [[ "$(cat "$NETWORK_TEST_DIR/output")" == *"Git download timed out after $GIT_TIMEOUT seconds"* ]] || fail 'Git timeout message omits the configured duration' ;;
    esac
    assert_equal '0 1 30' "$(cat "$NETWORK_TEST_DIR/env")" 'Git timeout settings reach child commands'
    for pid_file in "$NETWORK_TEST_DIR/"*.pid; do
        child_pid=$(cat "$pid_file")
        if kill -0 "$child_pid" 2>/dev/null; then
            fail "Git download $NETWORK_SCENARIO left a process: $child_pid"
        fi
    done
done
unset -f sleep
if command -v script >/dev/null 2>&1 && command -v zsh >/dev/null 2>&1; then
    cat > "$TEST_ROOT/git-tty.sh" <<'FIXTURE'
source "$1/lib/common.sh"
GIT_TIMEOUT=2
GITHUB_PROXY=''
[[ -t 0 ]] || exit 1
parent_trap=$(trap -p TTOU)
status=0
# Antidote uses read -d with heredoc input; Zsh touches the controlling terminal.
run_git_download zsh -f -c 'read -rd "" value <<< "fixture text" || :; kill -s TTOU $$; print -r -- "$value"' \
    > "$2/tty-result" 2> "$2/tty-errors" || status=$?
[[ "$(trap -p TTOU)" == "$parent_trap" ]] || status=1
printf '%s\n' "$status" > "$2/tty-status"
FIXTURE
    tty_platform=$(uname -s)
    case "$tty_platform" in
        Darwin)
            script -q "$TEST_ROOT/tty-session.log" "$BASH_BIN" "$TEST_ROOT/git-tty.sh" "$REPO_ROOT" "$TEST_ROOT" < /dev/null > /dev/null 2>&1 || :
            ;;
        Linux)
            printf -v tty_command '%q ' "$BASH_BIN" "$TEST_ROOT/git-tty.sh" "$REPO_ROOT" "$TEST_ROOT"
            SHELL="$BASH_BIN" script -q -c "$tty_command" "$TEST_ROOT/tty-session.log" < /dev/null > /dev/null 2>&1 || :
            ;;
        *) printf 'SKIP: real TTY check supports macOS and Linux script\n' ;;
    esac
    case "$tty_platform" in
        Darwin|Linux)
            assert_equal 0 "$(cat "$TEST_ROOT/tty-status")" 'Background Zsh must not stop on terminal access'
            assert_equal 'fixture text' "$(cat "$TEST_ROOT/tty-result")" 'Child Zsh reads heredoc input and inherits ignored SIGTTOU'
            ;;
    esac
else
    printf 'SKIP: real TTY check requires script and zsh\n'
fi
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=devboom.fixture GIT_CONFIG_VALUE_0=preserved
GITHUB_PROXY=https://proxy.example/
cat > "$TEST_ROOT/git-rewrite-fixture.sh" <<'FIXTURE'
printf '%s\n' "$GIT_CONFIG_COUNT" > "$1/git-config-count"
git config --get devboom.fixture > "$1/git-config-existing"
git ls-remote --get-url https://github.com/example/repo.git > "$1/git-url"
FIXTURE
run_git_download "$BASH_BIN" "$TEST_ROOT/git-rewrite-fixture.sh" "$TEST_ROOT"
assert_equal 2 "$(cat "$TEST_ROOT/git-config-count")" 'Git prefix appends one runtime config entry'
assert_equal preserved "$(cat "$TEST_ROOT/git-config-existing")" 'Child Git retains the existing runtime config'
assert_equal 'https://proxy.example/https://github.com/example/repo.git' "$(cat "$TEST_ROOT/git-url")" 'Nested Git commands inherit the URL rewrite without network access'
assert_equal '1|devboom.fixture|preserved' "$GIT_CONFIG_COUNT|$GIT_CONFIG_KEY_0|$GIT_CONFIG_VALUE_0" 'Git helper preserves the parent runtime config'
[[ -z "${GIT_CONFIG_KEY_1-}" && -z "${GIT_CONFIG_VALUE_1-}" && ! -e "$HOME/.gitconfig" ]] || fail 'Git prefix leaked to the parent or a config file'
GIT_CONFIG_KEY_0=url.https://other.example/https://github.com/.insteadOf
GIT_CONFIG_VALUE_0=https://github.com/
status=0
run_git_download touch "$TEST_ROOT/conflicting-rewrite-executed" > "$TEST_ROOT/git-conflict.log" 2>&1 || status=$?
assert_equal 1 "$status" 'A competing Git rewrite is reported as a failure'
[[ ! -e "$TEST_ROOT/conflicting-rewrite-executed" ]] || fail 'Git helper executed a command with the wrong download prefix'
GIT_CONFIG_KEY_0=devboom.fixture
GIT_CONFIG_VALUE_0=preserved
GITHUB_PROXY=''
run_git_download git ls-remote --get-url https://github.com/example/repo.git > "$TEST_ROOT/git-url"
assert_equal 'https://github.com/example/repo.git' "$(cat "$TEST_ROOT/git-url")" 'An empty prefix keeps Git downloads direct'
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
have() { [[ "$1" == curl ]]; }
curl() { printf '%s\n' "$*" > "$TEST_ROOT/downloader.args"; return 28; }
status=0
download_file https://example.invalid/installer.sh "$TEST_ROOT/installer" || status=$?
assert_equal 1 "$status" 'Curl timeout is reported as a failure'
args=$(cat "$TEST_ROOT/downloader.args")
[[ " $args " == *' --connect-timeout 15 '* && " $args " == *' --max-time 300 '* &&
    " $args " == *' --speed-limit 1 '* && " $args " == *' --speed-time 60 '* &&
    " $args " == *' --retry 2 '* && " $args " == *' --retry-max-time 300 '* ]] || fail 'Curl download limits are missing'
curl() { printf '%s\n' "$*" > "$TEST_ROOT/downloader.args"; }
download_file https://example.invalid/release.tar.gz "$TEST_ROOT/release" 1800
args=$(cat "$TEST_ROOT/downloader.args")
[[ " $args " == *' --max-time 1800 '* && " $args " == *' --retry-max-time 300 '* &&
    " $args " == *' --speed-limit 1 '* && " $args " == *' --speed-time 60 '* ]] || fail 'Release downloads must allow slow progress while bounding stalls and retries'
have() { [[ "$1" == wget ]]; }
wget() { printf '%s\n' "$*" > "$TEST_ROOT/downloader.args"; return 4; }
status=0
download_file https://example.invalid/installer.sh "$TEST_ROOT/installer" || status=$?
assert_equal 1 "$status" 'Wget network failure is reported as a failure'
args=$(cat "$TEST_ROOT/downloader.args")
[[ " $args " == *' -T 30 '* && " $args " == *' -t 3 '* ]] || fail 'Wget download limits are missing'
wget() { printf '%s\n' "$*" > "$TEST_ROOT/downloader.args"; }
for downloader in curl wget; do
    have() { [[ "$1" == "$downloader" ]]; }
    GITHUB_PROXY=https://proxy.example/
    for url in https://github.com/example/repo/releases/archive.tar.gz \
        https://raw.githubusercontent.com/example/repo/main/install.sh \
        https://astral.sh/uv/install.sh https://github.com.example.invalid/file \
        https://proxy.example/https://github.com/example/repo/archive.tar.gz; do
        case "$url" in
            https://github.com/*|https://raw.githubusercontent.com/*) expected="$GITHUB_PROXY$url" ;;
            *) expected=$url ;;
        esac
        output=$(download_file "$url" "$TEST_ROOT/download")
        args=$(cat "$TEST_ROOT/downloader.args")
        [[ "$args" == *" $expected" ]] || fail "$downloader routed the wrong URL: $url"
        if [[ "$expected" != "$url" ]]; then
            [[ "$output" == *"$url"* && "$output" == *"$expected"* ]] || fail 'Download log omits the official or actual URL'
        fi
    done
    GITHUB_PROXY=''
    download_file https://github.com/example/repo/archive.tar.gz "$TEST_ROOT/download"
    args=$(cat "$TEST_ROOT/downloader.args")
    [[ "$args" == *' https://github.com/example/repo/archive.tar.gz' ]] || fail "$downloader ignored the direct-download setting"
done
have() { [[ "$1" == curl ]]; }
curl() { printf '%s\n' "$*" >> "$TEST_ROOT/failed-download.args"; return 28; }
GITHUB_PROXY=https://proxy.example/
status=0
download_file https://github.com/example/repo/archive.tar.gz "$TEST_ROOT/download" || status=$?
assert_equal 1 "$status" 'A proxy download failure remains a failure'
args=$(cat "$TEST_ROOT/failed-download.args")
[[ "$args" != *$'\n'* && "$args" == *' https://proxy.example/https://github.com/example/repo/archive.tar.gz' ]] || fail 'A failed proxy request retried outside the configured prefix'
GITHUB_PROXY=''
download_file() { touch "$TEST_ROOT/download-called"; fail 'Unauthorized installer download'; }
INTERACTIVE=0
ALLOW_REMOTE=0
status=0
run_remote_installer example https://example.invalid/installer.sh || status=$?
assert_equal 2 "$status" 'Unauthorized non-interactive installer is skipped'
[[ ! -e "$TEST_ROOT/download-called" && ! -e "$XDG_CACHE_HOME" ]] || fail 'Skipped installer created files'
