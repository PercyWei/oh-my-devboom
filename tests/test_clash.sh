#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

# shellcheck source=../bootstrap.sh
source "$REPO_ROOT/bootstrap.sh"
# main sources only these fixture modules; no real installer is reachable.
ROOT_DIR="$TEST_ROOT/repo"
mkdir -p "$ROOT_DIR/modules"
: > "$TEST_ROOT/install.conf"
detect_system() {
    OS=$fixture_os DISTRO=fixture ARCH=x86_64 USER_ID=4242
    PACKAGE_MANAGER=none IN_CONTAINER=1 HAS_SUDO=0
}
cat > "$ROOT_DIR/modules/clash.sh" <<'MODULE'
module_clash() {
    printf 'clash\n' >> "$TEST_ROOT/modules.log"
    if [[ "$OS" == macos ]]; then
        record_result skipped Clash 'Linux only'
        return 2
    fi
    case "$clash_status" in
        1) record_result failed Clash 'fixture failure'; return 1 ;;
        2) record_result skipped Clash 'fixture denied'; return 2 ;;
    esac
    export http_proxy=http://fixture-proxy CLASH_PROXY_ACTIVE=1
    PROXY_ACTIVE=1 PROXY_USED_IN_RUN=1
    record_result ready Clash 'fixture proxy ready'
}
MODULE
cat > "$ROOT_DIR/modules/base.sh" <<'MODULE'
module_base() {
    printf 'base\n' >> "$TEST_ROOT/modules.log"
    if [[ "$OS" == linux && "$clash_status" == 0 ]]; then
        assert_equal 1 "$CLASH_PROXY_ACTIVE" 'Later modules see the active Clash state'
        assert_equal http://fixture-proxy "$("$BASH_BIN" -c 'printf "%s" "$http_proxy"')" 'Child commands inherit the activated proxy'
    elif [[ "$OS" == linux ]]; then
        assert_equal 0 "$PROXY_ACTIVE" 'Downstream modules run without the failed proxy'
    fi
    record_result ready base 'fixture base ready'
}
module_tools() {
    printf 'tools\n' >> "$TEST_ROOT/modules.log"
    [[ "$tools_status" == 0 ]] || return "$tools_status"
    record_result ready tools 'fixture tools ready'
}
MODULE
cp "$ROOT_DIR/modules/base.sh" "$ROOT_DIR/modules/tools.sh"
for scenario in success failed denied continue_failed continue_denied downstream_failed macos; do
    fixture_os=linux clash_status=0 tools_status=0
    : > "$TEST_ROOT/install.conf"
    case "$scenario" in
        failed|continue_failed) clash_status=1 ;;
        denied|continue_denied) clash_status=2 ;;
        downstream_failed) tools_status=1 ;;
        macos) fixture_os=macos ;;
    esac
    case "$scenario" in failed|denied) printf '[proxy]\non_failure=fail\n' > "$TEST_ROOT/install.conf" ;; esac
    : > "$TEST_ROOT/modules.log"
    status=0
    output=$(main --config "$TEST_ROOT/install.conf" --modules tools,base,clash --tools jq --mirror-profile cn --non-interactive 2>&1) || status=$?
    case "$scenario" in
        failed|denied)
            assert_equal 1 "$status" 'An unavailable Linux Clash prerequisite fails the run'
            assert_equal clash "$(cat "$TEST_ROOT/modules.log")" 'Clash failure prevents every later module from running'
            expected=$(printf '%q' tools,base,clash)
            [[ "$output" == *"--modules $expected"* ]] || fail 'Clash failure retry omits the original module selection'
            [[ "$output" == *' --mirror-profile cn'* ]] || fail 'Clash failure retry omits the selected mirror profile'
            ;;
        *)
            assert_equal "$(printf 'clash\nbase\ntools')" "$(cat "$TEST_ROOT/modules.log")" 'Clash runs first regardless of CLI selection order'
            if [[ "$scenario" == downstream_failed ]]; then
                assert_equal 1 "$status" 'A later module failure still reports failure'
                expected=$(printf '%q' clash,tools)
                [[ "$output" == *"--modules $expected"* ]] || fail 'Later failure retry omits Clash activation'
            elif [[ "$scenario" == continue_* ]]; then
                assert_equal 0 "$status" 'Default policy tolerates unavailable Clash'
                [[ "$output" == *'Clash 未就绪，本轮按无代理继续后续模块安装。'* ]] || fail 'Missing Clash degradation notice'
            else
                assert_equal 0 "$status" 'Ready Linux Clash or skipped macOS Clash permits later modules'
            fi
            ;;
    esac
done

ROOT_DIR=$REPO_ROOT
# shellcheck source=../modules/clash.sh
source "$ROOT_DIR/modules/clash.sh"
OS=macos
status=0
module_clash > "$TEST_ROOT/module.log" 2>&1 || status=$?
assert_equal 2 "$status" 'The real Clash module skips macOS before making changes'
if [[ "${BASH_VERSINFO[0]}" -lt 4 ]]; then
    OS=linux status=0
    module_clash > "$TEST_ROOT/module.log" 2>&1 || status=$?
    assert_equal 1 "$status" 'The real Clash module rejects old Bash on Linux'
    [[ "$(cat "$TEST_ROOT/module.log")" == *'Bash 4'* ]] || fail 'Old Bash failure does not explain its requirement'
fi

# Exercise the real worker against a local upstream fixture, including CRLF normalization.
clash_dir="$TEST_ROOT/clashctl"
mkdir -p "$clash_dir/scripts/cmd" "$clash_dir/data"
: > "$clash_dir/data/meta"
cat > "$clash_dir/scripts/cmd/clashctl.sh" <<'UPSTREAM'
BIN_YQ=fixture_yq
CLASH_DATA_DIR="$CLASHCTL_HOME/data"
CLASH_PROFILES_META="$CLASH_DATA_DIR/meta"
CLASH_CONFIG_BASE="$CLASH_DATA_DIR/profile.yaml"
CLASH_CONFIG_MIXIN="$CLASH_DATA_DIR/mixin.yaml"
CLASH_CONFIG_RUNTIME="$CLASH_DATA_DIR/runtime.yaml"
fixture_yq() {
    case "$1" in
        '.use // ""') cat "$CLASH_PROFILES_META" ;;
        *'.path') [[ ! -f "$CLASH_CONFIG_BASE" ]] || printf '%s\n' "$CLASH_CONFIG_BASE" ;;
        *'.url') [[ ! -f "$CLASH_CONFIG_BASE" ]] || printf 'file://%s/devboom-source.yaml\n' "$CLASH_DATA_DIR" ;;
        -e) return 0 ;;
        '.mode // "rule"') printf 'rule\n' ;;
        *) return 99 ;;
    esac
}
_normalize_sub_config() {
    tr -d '\r' < "$1" > "$1.normalized" && mv "$1.normalized" "$1"
}
clashctl() {
    printf '%s\n' "$*" >> "$CLASHCTL_HOME/operations.log"
    case "$1 ${2:-}" in
        'sub add'|'sub update')
            cp "$CLASH_DATA_DIR/devboom-source.yaml" "$CLASH_CONFIG_BASE"
            printf 'devboom\n' > "$CLASH_PROFILES_META"
            ;;
        'sub use') printf 'devboom\n' > "$CLASH_PROFILES_META" ;;
        'on ')
            export http_proxy=http://127.0.0.1:7890 HTTP_PROXY=http://127.0.0.1:7890
            export https_proxy=http://127.0.0.1:7890 HTTPS_PROXY=http://127.0.0.1:7890
            export all_proxy=socks5://127.0.0.1:7891 ALL_PROXY=socks5://127.0.0.1:7891
            export no_proxy=localhost,127.0.0.1 NO_PROXY=localhost,127.0.0.1
            ;;
        *) return 99 ;;
    esac
}
curl() {
    printf '%s\n' "$@" > "$CLASHCTL_HOME/curl.args"
    [[ ! -e "$CLASHCTL_HOME/curl-failure" ]]
}
UPSTREAM
printf 'mode: rule\r\n' > "$TEST_ROOT/local proxy.yaml"
: > "$TEST_ROOT/proxy.env"
for attempt in 1 2; do
    "$BASH_BIN" "$ROOT_DIR/lib/clashctl.sh" "$clash_dir" "$TEST_ROOT/local proxy.yaml" "$TEST_ROOT/proxy.env"
done
assert_equal "$(printf 'sub add --raw --name devboom --use file://%s/data/devboom-source.yaml\non\non' "$clash_dir")" "$(cat "$clash_dir/operations.log")" 'Repeated normalized YAML does not import or update the profile again'
assert_equal "$(printf 'mode: rule\r')" "$(cat "$TEST_ROOT/local proxy.yaml")" 'Normalization preserves the original user YAML'
values=()
while IFS= read -r -d '' value; do values+=("$value"); done < "$TEST_ROOT/proxy.env"
assert_equal 8 "${#values[@]}" 'Successful worker writes exactly eight NUL-delimited proxy values'
assert_equal 'http://127.0.0.1:7890|http://127.0.0.1:7890|http://127.0.0.1:7890|http://127.0.0.1:7890|socks5://127.0.0.1:7891|socks5://127.0.0.1:7891|localhost,127.0.0.1|localhost,127.0.0.1' "$(IFS='|'; printf '%s' "${values[*]}")" 'Worker proxy values keep the documented field order'
expected=$(printf '%s\n' --silent --show-error --proxy http://127.0.0.1:7890 --noproxy '' --head --fail --location --connect-timeout 10 --max-time 30 https://github.com/)
assert_equal "$expected" "$(cat "$clash_dir/curl.args")" 'Connectivity probe explicitly uses the proxy and bounded download time'
: > "$clash_dir/curl-failure"
: > "$TEST_ROOT/proxy.env"
status=0
"$BASH_BIN" "$ROOT_DIR/lib/clashctl.sh" "$clash_dir" "$TEST_ROOT/local proxy.yaml" "$TEST_ROOT/proxy.env" || status=$?
assert_equal 1 "$status" 'Failed connectivity prevents a successful worker result'
[[ ! -s "$TEST_ROOT/proxy.env" ]] || fail 'Failed connectivity still handed proxy values to the parent'
