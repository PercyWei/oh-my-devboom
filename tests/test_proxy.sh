#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env
unset http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY no_proxy NO_PROXY
export TMPDIR="$TEST_ROOT/tmp" PROXY_TRACE="$TEST_ROOT/trace" PROXY_DOWNSTREAM="$TEST_ROOT/downstream"
export PROXY_FIXTURES="$TEST_ROOT" TERM=dumb
fixture="$TEST_ROOT/repo"
mkdir -p "$fixture/modules" "$TMPDIR"
cp "$REPO_ROOT/bootstrap.sh" "$fixture/"
ln -s "$REPO_ROOT/lib" "$fixture/lib"
ln -s "$REPO_ROOT/config" "$fixture/config"
printf '#!/bin/sh\nexit 1\n' > "$TEST_ROOT/bin/brew"
cat > "$TEST_ROOT/bin/sudo" <<'SH'
#!/bin/sh
printf '%s\n' "$*" >> "$PROXY_FIXTURES/sudo"
SH
cat > "$TEST_ROOT/bin/curl" <<'SH'
#!/bin/sh
case " $* " in
    *' --head '*)
        printf 'probe\n' >> "$PROXY_TRACE"
        printf '%s\n' "$@" > "$PROXY_FIXTURES/probe.args"
        printf '%s' "${https_proxy-unset}" > "$PROXY_FIXTURES/probe.env"
        [ ! -f "$PROXY_FIXTURES/probe-fails" ]
        ;;
    *) exit 28 ;;
esac
SH
chmod +x "$TEST_ROOT/bin/curl" "$TEST_ROOT/bin/sudo" "$TEST_ROOT/bin/brew"
cat > "$fixture/modules/tools.sh" <<'MODULE'
module_tools() {
    printf 'tools\n' >> "$PROXY_TRACE"
    printf '%s\n' "$PROXY_SOURCE|$PROXY_ACTIVE|$PROXY_USED_IN_RUN|$GITHUB_PROXY" \
        "${http_proxy-unset}|${HTTP_PROXY-unset}|${https_proxy-unset}|${HTTPS_PROXY-unset}|${all_proxy-unset}|${ALL_PROXY-unset}|${no_proxy-unset}|${NO_PROXY-unset}" > "$PROXY_DOWNSTREAM"
    if [[ -f "$PROXY_FIXTURES/interrupt" ]]; then kill -TERM "$$"; fi
    USER_ID=4242 HAS_SUDO=1 run_privileged printf fixture || return 1
    if [[ -f "$PROXY_FIXTURES/download-fails" ]]; then
        download_file https://astral.sh/uv/install.sh "$PROXY_FIXTURES/uv" || record_result failed uv '安装器下载失败。'
        run_git_download /bin/bash -c 'exit 7' || record_result failed 'Git fixture' 'Git 下载失败。'
        record_result failed local '权限错误。'
        return 1
    fi
    record_result ready tools 'fixture'
}
MODULE
cat > "$fixture/modules/dotfiles.sh" <<'MODULE'
module_dotfiles() {
    printf 'dotfiles\n' >> "$PROXY_TRACE"
    record_result ready dotfiles 'fixture'
}
MODULE

run_fixture() {
    local expected=$1 status=0
    shift
    : > "$PROXY_TRACE"
    : > "$TEST_ROOT/sudo"
    rm -f "$PROXY_DOWNSTREAM"
    "$BASH_BIN" "$fixture/bootstrap.sh" --non-interactive --modules tools --tools uv "$@" \
        > "$TEST_ROOT/report" 2>&1 || status=$?
    output=$(cat "$TEST_ROOT/report")
    if [[ "$status" != "$expected" ]]; then
        cat "$TEST_ROOT/report" >&2
        fail "Expected exit $expected, got $status for $*"
    fi
}

prefix=https://ghfast.top/
empty_env='unset|unset|unset|unset|unset|unset|unset|unset'
: > "$TEST_ROOT/download-fails"
run_fixture 1 --modules tools,dotfiles --dotfiles git --log-file "$TEST_ROOT/download.log"
assert_equal $'tools\ndotfiles' "$(cat "$PROXY_TRACE")" 'Local deployment continues after download errors'
assert_equal "none|0|0|$prefix"$'\n'"$empty_env" "$(cat "$PROXY_DOWNSTREAM")" 'Default install leaves the proxy environment alone'
[[ "$output" == *'未启用代理，以下组件可能需要访问海外站点：uv'* && "$output" == *github_proxy*astral.sh* &&
    "$output" == *'继续本地配置和系统包安装'* ]] || fail 'Missing pre-install dependency warning'
[[ "$output" == *'[失败] uv：安装器下载失败。 本次未启用代理'* && "$output" == *'[失败] Git fixture：Git 下载失败。 本次未启用代理'* &&
    "$output" != *'权限错误。 本次未启用代理'* ]] || fail 'Download guidance was lost across logging or attached to a local failure'
[[ "$output" == *'本轮未使用代理，以下组件下载失败：uv、Git fixture。'* && "$output" == *"--proxy-mode custom --proxy-start "* &&
    "$output" == *'--modules tools --tools uv'* && "$output" != *'--modules clash'* ]] || fail 'No-proxy retry summary does not match the failed components'
rm "$TEST_ROOT/download-fails"

export https_proxy=http://inherited
run_fixture 0
assert_equal tools "$(cat "$PROXY_TRACE")" 'Inherited proxy skips setup and probe'
assert_equal "inherited|1|1|$prefix"$'\nunset|unset|http://inherited|unset|unset|unset|unset|unset' \
    "$(cat "$PROXY_DOWNSTREAM")" 'Inherited proxy is active without rewriting its environment'
assert_equal $'-n true\n-n env https_proxy=http://inherited printf fixture' "$(cat "$TEST_ROOT/sudo")" 'Inherited proxy reaches sudo'
[[ "$output" == *'继承的代理环境变量'* && "$output" != *'可能需要访问海外站点'* ]] || fail 'Inherited proxy produced a no-proxy warning'
run_fixture 0 --proxy-mode env
assert_equal $'probe\ntools' "$(cat "$PROXY_TRACE")" 'Explicit env mode verifies an inherited endpoint'
unset https_proxy
run_fixture 0 --proxy-mode env
[[ "$output" == *'未检测到代理环境变量'* && "$(cat "$PROXY_TRACE")" == tools ]] || fail 'Empty env mode must degrade before probing'

url=http://127.0.0.1:7812
export http_proxy=http://original HTTP_PROXY='' no_proxy=localhost
original_env='http://original||unset|unset|unset|unset|localhost|unset'
for policy in fail continue; do
    run_fixture 0 --proxy-url "$url" --proxy-on-failure "$policy"
    assert_equal $'probe\ntools' "$(cat "$PROXY_TRACE")" 'A working env proxy runs before modules'
    assert_equal "env|1|1|"$'\n'"$url|$url|$url|$url|$url|$url|localhost|unset" "$(cat "$PROXY_DOWNSTREAM")" 'URL sets six endpoints and retains bypass settings'
    assert_equal "$url" "$(cat "$TEST_ROOT/probe.env")" 'Probe uses the selected proxy'
    assert_equal "$(printf '%s\n' --silent --show-error --head --fail --location --connect-timeout 10 --max-time 20 https://github.com/)" \
        "$(cat "$TEST_ROOT/probe.args")" 'External proxy probe is bounded'
    [[ "$output" == *'[1/2] 外部代理 (proxy)'*'[2/2] 开发工具 (tools)'* ]] || fail 'Plain progress omits the proxy stage'
    : > "$TEST_ROOT/probe-fails"
    if [[ "$policy" == fail ]]; then
        run_fixture 1 --proxy-url "$url" --proxy-on-failure fail
        assert_equal probe "$(cat "$PROXY_TRACE")" 'Strict probe failure blocks downstream modules'
        [[ "$output" == *'未执行：开发工具'* && "$output" == *'--modules tools'*'--proxy-mode env'*'--proxy-on-failure fail'* &&
            "$output" != *'--modules proxy'* ]] || fail 'Strict external proxy retry lost the module list or policy'
    else
        run_fixture 0 --proxy-url "$url"
        assert_equal $'probe\ntools' "$(cat "$PROXY_TRACE")" 'Default policy continues after probe failure'
        assert_equal "none|0|0|$prefix"$'\n'"$original_env" "$(cat "$PROXY_DOWNSTREAM")" 'Degraded modules inherit the exact original environment and GitHub prefix'
        [[ "$output" == *'外部代理未就绪，本轮按无代理继续'* ]] || fail 'Missing degradation message'
    fi
    rm "$TEST_ROOT/probe-fails"
done
unset http_proxy HTTP_PROXY no_proxy

start='printf "start\n" >> "$PROXY_TRACE"'
stop='printf "stop\n" >> "$PROXY_TRACE"'
with_env="$start"'; export https_proxy="socks5h://captured" no_proxy="localhost,::1"'
run_fixture 0 --proxy-start "$with_env" --proxy-url "$url" --proxy-stop "$stop"
assert_equal $'start\nprobe\ntools\nstop' "$(cat "$PROXY_TRACE")" 'Custom start, probe, modules and stop run in order and once'
assert_equal $'custom|1|1|\nunset|unset|socks5h://captured|unset|unset|unset|localhost,::1|unset' \
    "$(cat "$PROXY_DOWNSTREAM")" 'Nonempty captured values take precedence over the fallback URL'
[[ "$output" == *"start_cmd = $with_env"*"stop_cmd = $stop"* ]] || fail 'Install plan omits the literal commands'
run_fixture 0 --proxy-start "$start" --proxy-url "$url"
assert_equal $'start\nprobe\ntools' "$(cat "$PROXY_TRACE")" 'Omitted stop leaves the custom proxy running'
assert_equal "custom|1|1|"$'\n'"$url|$url|$url|$url|$url|$url|unset|unset" "$(cat "$PROXY_DOWNSTREAM")" 'Custom with empty capture exports the URL'
[[ "$output" == *'安装结果'*'未配置 stop_cmd，已启动的代理保持开启'* ]] || fail 'Summary omits the manual stop reminder'
run_fixture 0 --proxy-start "$start; exit 23" --proxy-stop "$stop"
assert_equal $'start\nstop\ntools' "$(cat "$PROXY_TRACE")" 'A failed start still runs its stop command before continuing'
[[ "$output" == *'启动命令执行失败（退出码 23）'* ]] || fail 'Lost start exit status'
: > "$TEST_ROOT/probe-fails"
run_fixture 0 --proxy-start "$with_env" --proxy-stop "$stop"
assert_equal $'start\nprobe\nstop\ntools' "$(cat "$PROXY_TRACE")" 'Failed custom probe stops before the next module'
assert_equal "none|0|0|$prefix"$'\n'"$empty_env" "$(cat "$PROXY_DOWNSTREAM")" 'Failed custom probe removes exported variables'
rm "$TEST_ROOT/probe-fails"
: > "$TEST_ROOT/interrupt"
run_fixture 143 --proxy-start "$with_env" --proxy-stop "$stop"
assert_equal $'start\nprobe\ntools\nstop' "$(cat "$PROXY_TRACE")" 'EXIT trap stops the custom proxy and preserves signal status'
rm "$TEST_ROOT/interrupt"
run_fixture 1 --proxy-start "$start" --proxy-stop "$stop; exit 9"
[[ "$output" == *'关闭命令执行失败'*'安装存在错误（退出码 1）'* ]] || fail 'Stop failure was lost'
run_fixture 1 --proxy-start "$start; exit 23" --proxy-stop "$stop; exit 9"
assert_equal $'start\nstop\ntools' "$(cat "$PROXY_TRACE")" 'A failed rollback still runs later modules and reports the cleanup error'
run_fixture 143 --proxy-start "$start;"' kill -TERM "$PPID"' --proxy-stop "$stop"
assert_equal $'start\nstop' "$(cat "$PROXY_TRACE")" 'EXIT trap cleans up an interrupted start before probing'

: > "$TEST_ROOT/download-fails"
(
    unset CI
    export TERM=xterm OH_MY_DEVBOOM_UI_TEST_TTY=1 UI_TEST_LINES=24 UI_TEST_COLUMNS=120 UI_FAIL_DWELL=0 UI_PASS_DWELL=0
    run_fixture 1 --proxy-start "$with_env" --proxy-stop "$stop" --proxy-url "$url" --proxy-on-failure fail
    [[ "$output" == *'第 1/2 页'*'外部代理'*'第 2/2 页'* && "$output" != *'本轮未使用代理'* ]] || fail 'Paged proxy progress or active-proxy summary is incorrect'
    printf -v expected_options ' --proxy-mode custom --proxy-url %q --proxy-start %q --proxy-stop %q --proxy-on-failure fail' "$url" "$with_env" "$stop"
    [[ "$output" == *'--modules tools'*"$expected_options"* ]] || fail 'Retry did not shell-quote the original proxy options'
)
rm "$TEST_ROOT/download-fails"
for mode in --status --dry-run; do
    run_fixture 0 "$mode" --modules tools --tools jq --proxy-start "$with_env" --proxy-stop "$stop"
    [[ ! -s "$PROXY_TRACE" && "$output" == *'proxy=custom'*"start_cmd = $with_env"*"stop_cmd = $stop"* ]] || fail "$mode executed a hook/probe or omitted its configuration"
done
[[ -z "$(find "$TMPDIR" -name 'oh-my-devboom-proxy.*' -print)" ]] || fail 'Proxy handoff file survived cleanup'

# Inspect the calling shell as well as the environment observed by downstream processes.
# shellcheck source=/dev/null
source "$REPO_ROOT/bootstrap.sh"
parse_args --proxy-url "$url"
export HTTPS_PROXY='' NO_PROXY=$'line one\nline two'
http_proxy='shell only'
setup_external_proxy
cleanup_proxy
assert_equal 'shell only' "$http_proxy" 'Restores the value of a shell-local variable'
[[ "$(declare -p http_proxy)" != 'declare -x '* && -n "${HTTPS_PROXY+x}" && -z "$HTTPS_PROXY" &&
    "$NO_PROXY" == $'line one\nline two' && -z "${https_proxy+x}${HTTP_PROXY+x}${all_proxy+x}${ALL_PROXY+x}${no_proxy+x}" &&
    "$GITHUB_PROXY" == "$prefix" && "$PROXY_ENV_OWNED" == 0 ]] || fail 'Normal cleanup lost an original value, export attribute or set/unset state'
unset http_proxy HTTPS_PROXY NO_PROXY
parse_args --proxy-mode none
export https_proxy=http://inherited
detect_inherited_proxy
cleanup_proxy
assert_equal http://inherited "$https_proxy" 'Cleanup preserves inherited environment'
(
    parse_args --proxy-url "$url"
    have() { [[ "$1" != curl ]] && command -v "$1" >/dev/null; }
    setup_external_proxy > "$TEST_ROOT/no-curl" 2>&1
    assert_equal 1 "$PROXY_ACTIVE" 'Missing curl skips only the probe'
    [[ "$(cat "$TEST_ROOT/no-curl")" == *'跳过外部代理连通性校验'* ]] || fail 'Missing curl was not reported'
    cleanup_proxy
)

MODULES='antidote powerlevel10k homebrew tools' OS=linux PACKAGE_MANAGER=apt-get
TOOLS='uv zellij yq gh eza modelscope-hub huggingface-hub'
targets=$(collect_network_dependent_targets)
for name in $MODULES $TOOLS; do
    [[ "$name" == tools || "$targets" == *"$name"* ]] || fail "Missing overseas dependency: $name"
done
MIRROR_PROFILE=cn HOMEBREW_USER_PREFIX=1 PACKAGE_MANAGER=pacman
targets=$(collect_network_dependent_targets)
[[ "$targets" == *uv* && "$targets" == *gh* && "$targets" == *eza* && "$targets" != *homebrew* &&
    "$targets" != *yq* && "$targets" != *zellij* && "$targets" != *-hub* ]] || fail 'Mirror and system package routes were mislabeled'
MODULES='clash tools' MIRROR_PROFILE=direct TOOLS=yq
assert_equal '' "$(collect_network_dependent_targets)" 'Linux Clash supplies yq'
MODULES=tools OS=macos TOOLS='gh eza jq'
assert_equal '' "$(collect_network_dependent_targets)" 'Linux release fallbacks do not apply on macOS'
