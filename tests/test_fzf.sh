#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"
# shellcheck source=../lib/packages.sh
source "$REPO_ROOT/lib/packages.sh"
ROOT_DIR=$REPO_ROOT
# Reproduce a container whose installed package has had doc files removed.
sed "s|local scripts=/usr/share/doc/fzf/examples|local scripts=\"$TEST_ROOT/missing-docs\"|" \
    "$REPO_ROOT/modules/tools.sh" > "$TEST_ROOT/tools.sh"
# shellcheck source=../modules/tools.sh
source "$TEST_ROOT/tools.sh"
mkdir -p "$TEST_ROOT/package-scripts"
printf '# completion fixture\n' > "$TEST_ROOT/package-scripts/completion.zsh"
printf '# key bindings fixture\n' > "$TEST_ROOT/package-scripts/key-bindings.zsh"
fzf_mode=old
apt_status=0
package_owner=fzf
fzf() {
    case "$1" in
        --zsh)
            [[ "$fzf_mode" == modern ]] || return 2
            printf '# modern integration fixture\n'
            ;;
        --version) printf '0.44.1 (debian)\n' ;;
        *) fail "Unexpected fzf invocation: $*" ;;
    esac
}
dpkg-query() {
    case "$1" in
        -S) printf '%s: %s\n' "$package_owner" "$2" ;;
        -W) printf '0.44.1-1\n' ;;
        *) fail "Unexpected dpkg-query invocation: $*" ;;
    esac
}
apt-get() {
    assert_equal '-o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 download fzf=0.44.1-1' "$*" 'Download uses the exact installed package version'
    printf '%s\n' "$*" >> "$TEST_ROOT/apt.log"
    touch fzf_0.44.1-1_amd64.deb
    return "$apt_status"
}
dpkg-deb() {
    [[ "$1" == -x && -f "$2" ]] || fail 'The downloaded package must be extracted, not installed'
    mkdir -p "$3/usr/share/doc/fzf/examples"
    cp "$TEST_ROOT/package-scripts/"* "$3/usr/share/doc/fzf/examples/"
}
TOOLS=fzf
target="$XDG_DATA_HOME/oh-my-devboom/fzf"
module_tools
assert_equal '0.44.1 (debian)' "$(cat "$target/fzf-version")" 'Runtime records the actual fzf version'
[[ $(cat "$target/init.zsh") == *'# completion fixture'*'# key bindings fixture'* ]] || fail 'Matching package scripts were not combined in load order'
downloaded=$(cat "$TEST_ROOT/apt.log")
module_tools
assert_equal "$downloaded" "$(cat "$TEST_ROOT/apt.log")" 'Repeated preparation must not download again'
mv "$target" "$TEST_ROOT/prepared-fzf"
fzf_mode=modern
module_tools
assert_equal '# modern integration fixture' "$(cat "$target/init.zsh")" 'Modern fzf integration is prepared at installation'
assert_equal "$downloaded" "$(cat "$TEST_ROOT/apt.log")" 'Modern fzf must not download scripts'
mv "$target" "$TEST_ROOT/prepared-modern-fzf"

fzf_mode=old
mkdir -p "$target"
printf 'personal file\n' > "$target/keep"
status=0
prepare_fzf_shell_integration || status=$?
assert_equal 2 "$status" 'Unknown runtime directory is skipped'
assert_equal 'personal file' "$(cat "$target/keep")" 'Unknown directory contents are preserved'
assert_equal "$downloaded" "$(cat "$TEST_ROOT/apt.log")" 'Conflicts must not trigger downloads'
rm -rf "$target"
package_owner=custom-fzf
status=0
prepare_fzf_shell_integration || status=$?
assert_equal 2 "$status" 'A custom binary must not use another package integration'
assert_equal "$downloaded" "$(cat "$TEST_ROOT/apt.log")" 'A custom binary must not trigger package downloads'
package_owner=fzf
apt_status=100
status=0
prepare_fzf_shell_integration || status=$?
assert_equal 1 "$status" 'APT download failure is reported as a failure'
[[ ! -e "$target" ]] || fail 'Failed download published runtime scripts'
[[ -z "$(find "$XDG_DATA_HOME/oh-my-devboom" -mindepth 1 -print)" ]] || fail 'Temporary package files were not cleaned up'
apt_status=0
mv() { return 1; }
status=0
prepare_fzf_shell_integration || status=$?
assert_equal 1 "$status" 'Publishing failure is reported as a failure'
[[ ! -e "$target" ]] || fail 'Failed publication left an incomplete runtime directory'
[[ -z "$(find "$XDG_DATA_HOME/oh-my-devboom" -mindepth 1 -print)" ]] || fail 'Failed publication left temporary files'
unset -f mv
prepare_fzf_shell_integration
assert_equal '0.44.1 (debian)' "$(cat "$target/fzf-version")" 'Preparation can be retried after a failed publication'
