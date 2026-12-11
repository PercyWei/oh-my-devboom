#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"
# shellcheck source=../lib/packages.sh
source "$REPO_ROOT/lib/packages.sh"
available='git curl batcat fdfind'
have() { [[ " $available " == *" $1 "* ]]; }
for fixture_command in git curl batcat fdfind rg eza zellij nvtop jq; do
    printf '#!/bin/sh\nexit 99\n' > "$TEST_ROOT/bin/$fixture_command"
    chmod +x "$TEST_ROOT/bin/$fixture_command"
done
package_exit=0
apt-get() {
    local fixture_package fixture_command
    if [[ "$package_exit" != 0 ]]; then return "$package_exit"; fi
    printf '%s\n' "apt-get $*" >> "$TEST_ROOT/packages.log"
    if [[ "$1" == install ]]; then
        for fixture_package in "${@:3}"; do
            case "$fixture_package" in
                ripgrep) fixture_command=rg ;;
                fd-find) fixture_command=fdfind ;;
                *) fixture_command=$fixture_package ;;
            esac
            available="$available $fixture_command"
        done
    fi
}
PACKAGE_MANAGER=apt-get
PACKAGES_REFRESHED=0
USER_ID=0
HAS_SUDO=0
INTERACTIVE=0
ensure_packages git curl bat fd
[[ ! -e "$TEST_ROOT/packages.log" ]] || fail 'Present commands invoked a package manager'
available='git curl batcat'
ensure_packages git curl bat rg
ensure_packages eza
ensure_packages zellij nvtop
ensure_packages jq fd
ensure_packages git curl bat rg eza zellij nvtop jq fd
expected=$(printf 'apt-get update\napt-get install -y ripgrep\napt-get install -y eza\napt-get install -y zellij nvtop\napt-get install -y jq fd-find')
assert_equal "$expected" "$(cat "$TEST_ROOT/packages.log")" 'Only missing packages install; apt refreshes once'
USER_ID=4242
status=0
ensure_packages zoxide || status=$?
assert_equal 2 "$status" 'Missing root or sudo access reports a skip'
assert_equal "$expected" "$(cat "$TEST_ROOT/packages.log")" 'Unprivileged execution never invoked the manager'

USER_ID=0
available=fdfind
dnf() {
    printf '%s\n' "dnf $*" >> "$TEST_ROOT/packages.log"
    available='jq fdfind'
}
yum() {
    printf '%s\n' "yum $*" >> "$TEST_ROOT/packages.log"
    available='jq fdfind'
}
for package_manager in dnf yum; do
    PACKAGE_MANAGER=$package_manager
    ensure_packages fd
done
assert_equal "$expected" "$(cat "$TEST_ROOT/packages.log")" 'RPM managers skip an available fdfind command'
for package_manager in dnf yum; do
    available=''
    PACKAGE_MANAGER=$package_manager
    ensure_packages jq fd
done
expected=$(printf '%s\ndnf install -y jq fd-find\nyum install -y jq fd-find' "$expected")
assert_equal "$expected" "$(cat "$TEST_ROOT/packages.log")" 'RPM managers map fd to fd-find and preserve jq'

PACKAGE_MANAGER=apt-get
for package_exit in 100 2; do
    status=0
    ensure_packages zoxide || status=$?
    assert_equal 1 "$status" "Package installer exit $package_exit reports failure"
done
PACKAGES_REFRESHED=0
status=0
ensure_packages zoxide || status=$?
assert_equal 1 "$status" 'Package index refresh failure is not a skip'

# sudo receives the set proxy variables when the installer has an active proxy.
sudo() { printf '%s\n' "$*" >> "$TEST_ROOT/sudo.log"; }
USER_ID=4242
HAS_SUDO=1
http_proxy=http://lower-http HTTP_PROXY=http://upper-http
https_proxy=http://lower-https HTTPS_PROXY=http://upper-https
all_proxy=socks5://lower-all ALL_PROXY=socks5://upper-all
no_proxy=localhost,127.0.0.1 NO_PROXY=localhost,::1
CLASH_PROXY_ACTIVE=1
expected='env http_proxy=http://lower-http HTTP_PROXY=http://upper-http https_proxy=http://lower-https HTTPS_PROXY=http://upper-https all_proxy=socks5://lower-all ALL_PROXY=socks5://upper-all no_proxy=localhost,127.0.0.1 NO_PROXY=localhost,::1 printf fixture'
INTERACTIVE=1
run_privileged printf fixture
assert_equal "$expected" "$(cat "$TEST_ROOT/sudo.log")" 'Interactive sudo passes the eight proxy variables explicitly'
: > "$TEST_ROOT/sudo.log"
INTERACTIVE=0
run_privileged printf fixture
assert_equal "$(printf '%s\n-n %s' '-n true' "$expected")" "$(cat "$TEST_ROOT/sudo.log")" 'Non-interactive sudo keeps its probe and forwards proxy variables without sudo -E'
: > "$TEST_ROOT/sudo.log"
CLASH_PROXY_ACTIVE=0
run_privileged printf fixture
assert_equal "$(printf '%s\n' '-n true' '-n printf fixture')" "$(cat "$TEST_ROOT/sudo.log")" 'Inactive Clash leaves the existing sudo invocation unchanged'
: > "$TEST_ROOT/sudo.log"
unset http_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY no_proxy
NO_PROXY='' PROXY_ACTIVE=1
run_privileged printf fixture
assert_equal "$(printf '%s\n' '-n true' '-n env https_proxy=http://lower-https NO_PROXY= printf fixture')" \
    "$(cat "$TEST_ROOT/sudo.log")" 'Active external proxy forwards only set variables, including an explicit empty value'
PROXY_ACTIVE=0

ROOT_DIR=$REPO_ROOT OS=linux ARCH=x86_64
# shellcheck source=../modules/tools.sh
source "$ROOT_DIR/modules/tools.sh"
(
    USER_ID=0 HAS_SUDO=0 PACKAGE_MANAGER=apt-get PACKAGES_REFRESHED=0
    available=fdfind
    TOOLS=fd
    module_tools
    apt-get() {
        printf '%s\n' "$*" >> "$TEST_ROOT/batch.log"
        case "$*" in
            'update') ;;
            'install -y ripgrep jq') [[ "$batch_failure" == 0 ]] || return 100; available='rg jq' ;;
            'install -y ripgrep') available=rg ;;
            'install -y jq') return 100 ;;
            *) fail "Unexpected batch APT invocation: $*" ;;
        esac
    }
    TOOLS='rg jq'
    batch_failure=0
    module_tools
    assert_equal "$(printf 'update\ninstall -y ripgrep jq')" "$(cat "$TEST_ROOT/batch.log")" 'Tools module installs regular Linux packages in one batch'
    : > "$TEST_ROOT/batch.log"
    available='' PACKAGES_REFRESHED=0 batch_failure=1
    status=0
    module_tools || status=$?
    assert_equal 1 "$status" 'Batch fallback preserves individual package failure'
    assert_equal "$(printf 'update\ninstall -y ripgrep jq\ninstall -y ripgrep\ninstall -y jq')" "$(cat "$TEST_ROOT/batch.log")" 'Batch failure retries both packages without refreshing twice'
    USER_ID=4242 available=''
    status=0
    module_tools || status=$?
    assert_equal 2 "$status" 'Unavailable privilege skips the batch'
    assert_equal 4 "$(wc -l < "$TEST_ROOT/batch.log" | tr -d ' ')" 'Skipped batch never runs the package manager'
)

(
    USER_ID=4242 PACKAGE_MANAGER=brew
    available=brew
    unset HOMEBREW_BREW_GIT_REMOTE HOMEBREW_CORE_GIT_REMOTE HOMEBREW_API_DOMAIN HOMEBREW_ARTIFACT_DOMAIN HOMEBREW_NO_GITHUB_API
    brew() {
        assert_equal 'install ripgrep jq' "$*" 'Brew batches commands with package name translation'
        assert_equal '1|1|1|1|1' "$NONINTERACTIVE|$HOMEBREW_NO_ASK|$HOMEBREW_NO_AUTO_UPDATE|$HOMEBREW_NO_ENV_HINTS|$HOMEBREW_NO_INSTALL_CLEANUP" 'Brew install is non-interactive without auto-update and cleanup'
        if [[ "$MIRROR_PROFILE" == cn ]]; then
            assert_equal https://mirrors.ustc.edu.cn/brew.git "$HOMEBREW_BREW_GIT_REMOTE" 'Brew uses the USTC brew mirror'
            assert_equal https://mirrors.ustc.edu.cn/homebrew-core.git "$HOMEBREW_CORE_GIT_REMOTE" 'Brew uses the USTC core mirror'
            assert_equal https://mirrors.ustc.edu.cn/homebrew-bottles/api "$HOMEBREW_API_DOMAIN" 'Brew uses the USTC API mirror'
            assert_equal https://mirrors.ustc.edu.cn/homebrew-bottles "$HOMEBREW_ARTIFACT_DOMAIN" 'Brew uses the USTC artifact mirror'
            assert_equal 1 "$HOMEBREW_NO_GITHUB_API" 'Brew disables GitHub API for cn'
        else
            [[ -z "${HOMEBREW_API_DOMAIN+x}" && -z "${HOMEBREW_NO_GITHUB_API+x}" ]] || fail 'Direct brew used mirrors'
        fi
        available='brew rg jq'
        printf '%s\n' "$MIRROR_PROFILE" >> "$TEST_ROOT/brew.log"
    }
    TOOLS='rg jq'
    for MIRROR_PROFILE in direct cn; do
        available=brew
        module_tools
    done
    assert_equal "$(printf 'direct\ncn')" "$(cat "$TEST_ROOT/brew.log")" 'Each profile called brew once'
)

(
    unset UV_TOOL_BIN_DIR UV_DEFAULT_INDEX UV_PYTHON_INSTALL_MIRROR UV_CONFIG_FILE
    uv() {
        assert_equal "tool install --python >=3.10 $tool_name" "$*" 'Hub tools use the supported Python range'
        assert_equal "$HOME/.local/bin" "$UV_TOOL_BIN_DIR" 'Hub commands use the user binary directory'
        [[ -z "${UV_CONFIG_FILE+x}" ]] || fail 'uv received an explicit UV_CONFIG_FILE'
        if [[ "$MIRROR_PROFILE" == cn ]]; then
            assert_equal https://mirrors.tuna.tsinghua.edu.cn/pypi/web/simple "$UV_DEFAULT_INDEX" 'uv uses the TUNA index'
            assert_equal https://registry.npmmirror.com/-/binary/python-build-standalone "$UV_PYTHON_INSTALL_MIRROR" 'uv uses the npmmirror Python builds'
        else
            [[ -z "${UV_DEFAULT_INDEX+x}" && -z "${UV_PYTHON_INSTALL_MIRROR+x}" ]] || fail 'Direct uv tool install used mirrors'
        fi
    }
    for MIRROR_PROFILE in direct cn; do
        for tool_name in modelscope-hub huggingface-hub; do
            run_uv_tool_install "$tool_name"
        done
    done
    [[ -z "${UV_CONFIG_FILE+x}" && -z "${UV_DEFAULT_INDEX+x}" && -z "${UV_PYTHON_INSTALL_MIRROR+x}" ]] || fail 'uv mirror settings leaked beyond installation'
)

(
    USER_ID=4242 PACKAGE_MANAGER=apt-get PACKAGES_REFRESHED=1 ALLOW_REMOTE=1
    export PATH="$HOME/.local/bin:$PATH"
    export RELEASE_SMOKE_FAILURE="$TEST_ROOT/release-smoke-failure"
    have() {
        case "$1" in
            gh|eza) [[ -x "$HOME/.local/bin/$1" ]] ;;
            jq) [[ "${release_jq_available:-0}" == 1 ]] ;;
            brew) [[ "$brew_available" == 1 ]] ;;
            sha256sum) return 0 ;;
            *) command -v "$1" >/dev/null 2>&1 ;;
        esac
    }
    run_privileged() { "$@" || return 1; }
    install_fixture_package() {
        printf '%s %s\n' "$1" "$2" >> "$TEST_ROOT/fallback.log"
        if [[ "$1" != "$successful_manager" ]]; then return 1; fi
        cp "$TEST_ROOT/release-fixture" "$HOME/.local/bin/$2"
    }
    apt-get() {
        assert_equal "install -y $release_tool" "$*" 'APT tries the release tool package first'
        install_fixture_package apt-get "$3"
    }
    brew() {
        if [[ "${release_brew_batch:-0}" == 1 ]]; then
            printf '%s\n' "$*" >> "$TEST_ROOT/fallback.log"
            if [[ "$*" != 'install jq' ]]; then return 1; fi
            release_jq_available=1
            return 0
        fi
        assert_equal "install $release_tool" "$*" 'Homebrew tries the release tool formula second'
        install_fixture_package brew "$2"
    }
    download_file() {
        assert_equal "$release_url" "$1" 'Release fallback requests the pinned archive'
        assert_equal 1800 "$3" 'Release download uses the bounded timeout'
        printf 'download\n' >> "$TEST_ROOT/fallback.log"
        cp "$TEST_ROOT/release.tar.gz" "$2"
    }
    sha256sum() {
        cmp -s "$TEST_ROOT/release.tar.gz" "$1" || return 1
        printf '%s  %s\n' "$release_checksum" "$1"
    }
    mkdir -p "$HOME/.local/bin"
    cat > "$TEST_ROOT/release-fixture" <<'RELEASE'
#!/bin/sh
[ "$1" = --version ] && [ ! -e "$RELEASE_SMOKE_FAILURE" ] || exit 1
printf '%s\n' 'release fixture'
RELEASE
    chmod +x "$TEST_ROOT/release-fixture"
    for release_tool in gh eza; do
        case "$release_tool" in
            gh)
                release_tag=$(read_pin GH_VERSION)
                release_asset="gh_${release_tag#v}_linux_amd64"
                member="$release_asset/bin/gh"
                release_url="https://github.com/cli/cli/releases/download/$release_tag/$release_asset.tar.gz"
                pinned_checksum=$(read_pin GH_SHA256_LINUX_X86_64)
                ;;
            eza)
                release_tag=$(read_pin EZA_VERSION)
                member=eza
                release_url="https://github.com/eza-community/eza/releases/download/$release_tag/eza_x86_64-unknown-linux-musl.tar.gz"
                pinned_checksum=$(read_pin EZA_SHA256_LINUX_X86_64)
                ;;
        esac
        mkdir -p "$TEST_ROOT/archive/$(dirname "$member")"
        cp "$TEST_ROOT/release-fixture" "$TEST_ROOT/archive/$member"
        tar -czf "$TEST_ROOT/release.tar.gz" -C "$TEST_ROOT/archive" "./$member"
        brew_available=1
        for successful_manager in apt-get brew release; do
            : > "$TEST_ROOT/fallback.log"
            release_checksum=$pinned_checksum
            "install_${release_tool}_with_fallback"
            expected="apt-get $release_tool"
            if [[ "$successful_manager" != apt-get ]]; then expected+=$'\n'"brew $release_tool"; fi
            if [[ "$successful_manager" == release ]]; then expected+=$'\ndownload'; fi
            assert_equal "$expected" "$(cat "$TEST_ROOT/fallback.log")" "$release_tool tries system, Homebrew and release in order"
            assert_equal 'release fixture' "$("$HOME/.local/bin/$release_tool" --version)" "$release_tool publishes the executable"
            rm "$HOME/.local/bin/$release_tool"
        done

        successful_manager=release
        release_checksum=$(printf '%064d' 0)
        status=0
        "install_${release_tool}_with_fallback" || status=$?
        assert_equal 1 "$status" "An incorrect $release_tool checksum fails"
        [[ ! -e "$HOME/.local/bin/$release_tool" ]] || fail "Invalid $release_tool archive published a binary"
        release_checksum=$pinned_checksum
        : > "$RELEASE_SMOKE_FAILURE"
        status=0
        "install_${release_tool}_with_fallback" || status=$?
        assert_equal 1 "$status" "A verified $release_tool binary that fails --version is rejected"
        [[ ! -e "$HOME/.local/bin/$release_tool" ]] || fail "Failed $release_tool smoke test published a binary"
        rm "$RELEASE_SMOKE_FAILURE"
        : > "$TEST_ROOT/fallback.log"
        ALLOW_REMOTE=0
        status=0
        "install_${release_tool}_with_fallback" || status=$?
        assert_equal 2 "$status" "Unauthorized $release_tool download is skipped"
        assert_equal "$(printf 'apt-get %s\nbrew %s' "$release_tool" "$release_tool")" "$(cat "$TEST_ROOT/fallback.log")" 'Remote denial does not download an archive'
        ALLOW_REMOTE=1
        (
            PACKAGE_MANAGER=brew MIRROR_PROFILE=direct release_checksum=$pinned_checksum release_brew_batch=1
            TOOLS="$release_tool jq"
            : > "$TEST_ROOT/fallback.log"
            module_tools > "$TEST_ROOT/brew-batch.log" 2>&1 || { cat "$TEST_ROOT/brew-batch.log" >&2; fail 'Verified release did not recover a Linux Homebrew batch'; }
            expected=$(printf 'install %s jq\ninstall %s\ninstall jq\ndownload' "$release_tool" "$release_tool")
            assert_equal "$expected" "$(cat "$TEST_ROOT/fallback.log")" 'A failed Linux Homebrew formula goes straight to verified release fallback'
            [[ "$(cat "$TEST_ROOT/brew-batch.log")" != *'[失败]'* && -x "$HOME/.local/bin/$release_tool" ]] || fail 'Successful release fallback recorded a stale package failure'
            rm "$HOME/.local/bin/$release_tool"
        )
    done
)

(
    USER_ID=4242 PACKAGE_MANAGER=none ALLOW_REMOTE=0
    have() { [[ "$1" != brew ]] && command -v "$1" >/dev/null 2>&1; }
    mkdir -p "$XDG_DATA_HOME/clashctl/bin" "$TEST_ROOT/yq-archive"
    cat > "$XDG_DATA_HOME/clashctl/bin/yq" <<'RELEASE'
#!/bin/sh
[ "$1" = --version ] || exit 1
printf '%s\n' 'yq (https://github.com/mikefarah/yq/) version v4.999.1'
RELEASE
    chmod +x "$XDG_DATA_HOME/clashctl/bin/yq"
    install_yq
    cmp -s "$XDG_DATA_HOME/clashctl/bin/yq" "$HOME/.local/bin/yq" || fail 'yq did not reuse the Clash binary'
    rm "$HOME/.local/bin/yq"
    ln -s "$TEST_ROOT/missing-yq" "$HOME/.local/bin/yq"
    status=0
    install_yq || status=$?
    assert_equal 2 "$status" 'yq preserves a dangling destination symlink'
    [[ -L "$HOME/.local/bin/yq" ]] || fail 'yq overwrote a symlink'
    rm "$HOME/.local/bin/yq"
    mv "$XDG_DATA_HOME/clashctl/bin/yq" "$TEST_ROOT/yq-archive/yq"
    ROOT_DIR="$TEST_ROOT/pin-fixture"
    mkdir -p "$ROOT_DIR/config"
    printf '%s\n' MIHOMO_VERSION=v1.999.2 YQ_VERSION=v4.999.1 > "$ROOT_DIR/config/pins.env"
    while read -r pin_platform fixture_member; do
        cp "$TEST_ROOT/yq-archive/yq" "$TEST_ROOT/yq-archive/$fixture_member"
        fixture_archive="$TEST_ROOT/$fixture_member.tar.gz"
        tar -czf "$fixture_archive" -C "$TEST_ROOT/yq-archive" "./$fixture_member"
        if have sha256sum; then
            yq_checksum=$(sha256sum "$fixture_archive")
        else
            yq_checksum=$(shasum -a 256 "$fixture_archive")
        fi
        printf 'YQ_SHA256_%s=%s\n' "$pin_platform" "${yq_checksum%% *}" >> "$ROOT_DIR/config/pins.env"
    done <<'PLATFORMS'
LINUX_X86_64 yq_linux_amd64
LINUX_AARCH64 yq_linux_arm64
MACOS_X86_64 yq_darwin_amd64
MACOS_AARCH64 yq_darwin_arm64
PLATFORMS
    download_file() {
        assert_equal "$yq_url" "$1" 'yq uses current pins and the selected download host'
        cp "$fixture_archive" "$2"
    }
    ALLOW_REMOTE=1
    while read -r OS ARCH MIRROR_PROFILE fixture_member yq_url_prefix; do
        fixture_archive="$TEST_ROOT/$fixture_member.tar.gz"
        yq_url="$yq_url_prefix/$fixture_member.tar.gz"
        install_yq
        cmp -s "$TEST_ROOT/yq-archive/$fixture_member" "$HOME/.local/bin/yq" || fail 'yq did not publish the archive member'
        rm "$HOME/.local/bin/yq"
        if [[ "$OS:$MIRROR_PROFILE" != linux:direct ]]; then
            printf 'damaged archive\n' > "$fixture_archive"
            status=0
            install_yq || status=$?
            assert_equal 1 "$status" 'yq rejects an archive that no longer matches the actual SHA-256 pin'
            [[ -z "$(find "$HOME/.local/bin" -mindepth 1 -print)" ]] || fail 'Failed yq install left a binary or staging files'
        fi
    done <<'PLATFORMS'
linux x86_64 direct yq_linux_amd64 https://github.com/mikefarah/yq/releases/download/v4.999.1
linux x86_64 cn yq_linux_amd64 https://gitee.com/back_door/clashctl/releases/download/mihomo-v1.999.2-yq-v4.999.1
linux aarch64 cn yq_linux_arm64 https://gitee.com/back_door/clashctl/releases/download/mihomo-v1.999.2-yq-v4.999.1
macos x86_64 cn yq_darwin_amd64 https://github.com/mikefarah/yq/releases/download/v4.999.1
macos aarch64 cn yq_darwin_arm64 https://github.com/mikefarah/yq/releases/download/v4.999.1
PLATFORMS
)
