#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"
# shellcheck source=../lib/system.sh
source "$REPO_ROOT/lib/system.sh"
export OS_RELEASE_FILE="$TEST_ROOT/os-release"
cat > "$OS_RELEASE_FILE" <<'RELEASE'
NAME="Debian GNU/Linux"
ID=debian
ID_LIKE=debian
RELEASE
printf '#!/bin/sh\nexit 99\n' > "$TEST_ROOT/bin/apt-get"
chmod +x "$TEST_ROOT/bin/apt-get"
uname() {
    case "$1" in
        -s) printf 'Linux\n' ;;
        -m) printf 'aarch64\n' ;;
        *) return 1 ;;
    esac
}
id() { printf '4242\n'; }
sudo() { fail 'Detection invoked sudo'; }
unset container
systemd-detect-virt() {
    assert_equal '--container --quiet' "$*" 'Container probe arguments'
    return 0
}
detect_system
assert_equal linux "$OS" 'Linux detection'
assert_equal debian "$DISTRO" 'Distro detection from os-release'
assert_equal aarch64 "$ARCH" 'Linux architecture detection'
assert_equal 4242 "$USER_ID" 'Non-root user detection'
assert_equal apt-get "$PACKAGE_MANAGER" 'Linux package manager detection'
assert_equal 1 "$HAS_SUDO" 'Available sudo is detected without execution'
assert_equal 1 "$IN_CONTAINER" 'Containers without marker files can use systemd detection'

status=0
( PATH="$TEST_ROOT/bin"; find_brew >/dev/null ) || status=$?
assert_equal 2 "$status" 'Test harness isolates host standard Homebrew paths'
mkdir -p "$HOME/.linuxbrew/bin"
printf '#!/bin/sh\nexit 0\n' > "$HOME/.linuxbrew/bin/brew"
chmod +x "$HOME/.linuxbrew/bin/brew"
found_brew=$( PATH="$TEST_ROOT/bin"; find_brew )
assert_equal "$HOME/.linuxbrew/bin/brew" "$found_brew" 'BREW_SEARCH_PATHS discovers personal Homebrew in temporary HOME'
status=0
( PATH="$TEST_ROOT/bin"; BREW_SEARCH_PATHS='' find_brew >/dev/null ) || status=$?
assert_equal 2 "$status" 'Empty BREW_SEARCH_PATHS disables fallback Homebrew probing'
rm -rf "$HOME/.linuxbrew"

printf '#!/bin/sh\nexit 99\n' > "$TEST_ROOT/bin/brew"
chmod +x "$TEST_ROOT/bin/brew"
uname() {
    case "$1" in
        -s) printf 'Darwin\n' ;;
        -m) printf 'arm64\n' ;;
        *) return 1 ;;
    esac
}
id() { printf '0\n'; }
systemd-detect-virt() { fail 'macOS invoked the Linux container probe'; }
detect_system
assert_equal macos "$OS" 'macOS detection'
assert_equal aarch64 "$ARCH" 'Apple Silicon normalization'
assert_equal 0 "$USER_ID" 'Root user detection'
assert_equal brew "$PACKAGE_MANAGER" 'macOS package manager detection'

uname() { printf 'FreeBSD\n'; }
status=0
detect_system || status=$?
assert_equal 1 "$status" 'Unsupported systems are rejected'
