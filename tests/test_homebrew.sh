#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"
# shellcheck source=../lib/packages.sh
source "$REPO_ROOT/lib/packages.sh"
# shellcheck source=../modules/homebrew.sh
source "$REPO_ROOT/modules/homebrew.sh"
OS=linux ARCH=x86_64 USER_ID=4242 IN_CONTAINER=0 HOMEBREW_USER_PREFIX=1
PACKAGE_MANAGER=none HAS_SUDO=0 INTERACTIVE=0 ALLOW_REMOTE=0 MIRROR_PROFILE=direct
brew_prefix="$HOME/.linuxbrew"
unset HOMEBREW_ARTIFACT_DOMAIN
sudo() { fail 'Personal Homebrew invoked sudo'; }
make() { fail 'Homebrew prerequisite check invoked make'; }
gcc() { fail 'Homebrew prerequisite check invoked gcc'; }
getconf() {
    assert_equal GNU_LIBC_VERSION "$*" 'Personal Homebrew requires glibc'
    printf 'glibc 2.37\n'
}
activate_brew() {
    [[ -x "$brew_prefix/bin/brew" ]] || return 2
    PATH="$brew_prefix/bin:$PATH"
}
run_git_download() {
    assert_equal "git clone --depth $clone_depth $expected_brew_remote $brew_prefix" "$*" 'Personal Homebrew selects the expected authorized source and clone depth'
    [[ "$(find "$brew_prefix" -maxdepth 0 -perm 0700 -print)" == "$brew_prefix" ]] || fail 'Personal Homebrew prefix was not created privately before cloning'
    printf '%s\n' "$*" >> "$TEST_ROOT/clone.log"
    mkdir "$brew_prefix/bin"
    if [[ "$clone_status" != 0 ]]; then return "$clone_status"; fi
    printf '#!/bin/sh\nexit 0\n' > "$brew_prefix/bin/brew"
    chmod +x "$brew_prefix/bin/brew"
}
git() {
    printf '%s\n' "$*" >> "$TEST_ROOT/git.log"
    assert_equal "-C $brew_prefix" "$1 $2" 'Portable Ruby probe stays in the personal checkout'
    shift 2
    case "$*" in
        "show HEAD:$expected_ruby_metadata")
            [[ "$ruby_scenario" != missing ]] || return 128
            printf 'ruby_SHA=%s\n' "$head_checksum"
            ;;
        "log -4 --first-parent --format=%H HEAD^ -- $expected_ruby_metadata") printf 'older\noldest\n' ;;
        "show older:$expected_ruby_metadata") printf 'ruby_SHA=%s\n' "$old_checksum" ;;
        "show oldest:$expected_ruby_metadata") printf 'ruby_SHA=%s\n' "$head_checksum" ;;
        'checkout --quiet --detach older') ;;
        *) fail "Unexpected Homebrew metadata invocation: $*" ;;
    esac
}
curl() {
    assert_equal '-fsIL --connect-timeout 8 --max-time 15 --retry 2' "${*:1:7}" 'Mirror blob probes use bounded HEAD requests'
    assert_equal "$artifact_domain/v2/homebrew/core/portable-ruby/blobs/sha256:" "${8%:*}:" 'Portable Ruby probes the configured artifact mirror'
    printf '%s\n' "${8##*:}" >> "$TEST_ROOT/curl.log"
    [[ "$ruby_scenario" == older && "${8##*:}" == "$old_checksum" ]]
}

status=0
module_homebrew || status=$?
assert_equal 2 "$status" 'Personal Homebrew clone needs explicit remote authorization'
[[ ! -e "$brew_prefix" && ! -e "$TEST_ROOT/clone.log" ]] || fail 'Unauthorized Homebrew created a checkout'
ALLOW_REMOTE=1
mkdir "$brew_prefix"
printf 'existing checkout\n' > "$brew_prefix/keep"
status=0
module_homebrew || status=$?
assert_equal 2 "$status" 'Personal Homebrew preserves an existing prefix'
assert_equal 'existing checkout' "$(cat "$brew_prefix/keep")" 'Existing Homebrew prefix was preserved'
[[ ! -e "$TEST_ROOT/clone.log" ]] || fail 'Existing Homebrew prefix was cloned over'
mv "$brew_prefix" "$TEST_ROOT/existing-prefix"
ln -s "$TEST_ROOT/missing-prefix" "$brew_prefix"
status=0
module_homebrew || status=$?
assert_equal 2 "$status" 'Personal Homebrew preserves a dangling prefix symlink'
[[ -L "$brew_prefix" ]] || fail 'Homebrew changed a prefix symlink'
rm "$brew_prefix"

clone_status=1 clone_depth=1 expected_brew_remote=https://github.com/Homebrew/brew.git
status=0
module_homebrew || status=$?
assert_equal 1 "$status" 'Personal Homebrew reports a failed clone'
[[ ! -e "$brew_prefix" ]] || fail 'Failed clone left a partial Homebrew prefix'
clone_status=0
(
    module_homebrew
    assert_equal brew "$PACKAGE_MANAGER" 'Personal Homebrew is selected when no package manager was found'
    assert_equal "$brew_prefix/bin/brew" "$(command -v brew)" 'Personal Homebrew activates during the current run'
    [[ ! -e "$TEST_ROOT/git.log" ]] || fail 'Direct Homebrew searched the mirror for Portable Ruby'
)
rm -rf "$brew_prefix"

MIRROR_PROFILE=cn clone_depth=128 expected_brew_remote=https://mirrors.ustc.edu.cn/brew.git
expected_ruby_metadata=Library/Homebrew/vendor/portable-ruby-x86_64-linux
head_checksum=$(printf '%064d' 1) old_checksum=$(printf '%064d' 2)
artifact_domain=https://mirrors.ustc.edu.cn/homebrew-bottles
ruby_scenario=unavailable
status=0
module_homebrew || status=$?
assert_equal 1 "$status" 'Unavailable mirror blobs fail personal Homebrew setup'
[[ ! -e "$brew_prefix" ]] || fail 'Unavailable Portable Ruby left a partial Homebrew prefix'
: > "$TEST_ROOT/curl.log"
ruby_scenario=older
(
    module_homebrew
    assert_equal "$brew_prefix/bin/brew" "$(command -v brew)" 'Mirrored Homebrew is activated after selecting a usable revision'
)
assert_equal "$(printf '%s\n' "$head_checksum" "$old_checksum")" "$(cat "$TEST_ROOT/curl.log")" 'Portable Ruby probe checks HEAD and accepts the first mirrored ancestor'
[[ "$(tail -n 1 "$TEST_ROOT/git.log")" == *'checkout --quiet --detach older' ]] || fail 'Homebrew did not activate the mirrored ancestor'
rm -rf "$brew_prefix"
ARCH=aarch64 expected_ruby_metadata=Library/Homebrew/vendor/portable-ruby-arm64-linux ruby_scenario=missing
: > "$TEST_ROOT/curl.log"
module_homebrew
[[ ! -s "$TEST_ROOT/curl.log" ]] || fail 'Absent Portable Ruby metadata caused an unnecessary network probe'

(
    run_remote_installer() {
        assert_equal 'Homebrew https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh' "$*" 'Standard Homebrew keeps its authorized installer'
        if [[ "$INTERACTIVE" == 0 ]]; then
            assert_equal 1 "$NONINTERACTIVE" 'Non-interactive Homebrew installer suppresses prompts'
        else
            [[ -z "${NONINTERACTIVE+x}" ]] || fail 'Interactive Homebrew installer suppressed prompts'
        fi
        if [[ "$MIRROR_PROFILE" == cn ]]; then
            assert_equal https://mirrors.ustc.edu.cn/brew.git "$HOMEBREW_BREW_GIT_REMOTE" 'Installer uses the USTC brew mirror'
            assert_equal https://mirrors.ustc.edu.cn/homebrew-core.git "$HOMEBREW_CORE_GIT_REMOTE" 'Installer uses the USTC core mirror'
            assert_equal https://mirrors.ustc.edu.cn/homebrew-bottles/api "$HOMEBREW_API_DOMAIN" 'Installer uses the USTC API mirror'
            assert_equal "$artifact_domain" "$HOMEBREW_ARTIFACT_DOMAIN" 'Installer uses the USTC artifact mirror'
            assert_equal 1 "$HOMEBREW_NO_GITHUB_API" 'Mirrored installer disables GitHub API'
        else
            [[ -z "${HOMEBREW_API_DOMAIN+x}" ]] || fail 'Direct installer used mirror variables'
        fi
    }
    unset NONINTERACTIVE HOMEBREW_API_DOMAIN
    for MIRROR_PROFILE in direct cn; do
        for INTERACTIVE in 0 1; do
            run_homebrew_installer
        done
    done
)
