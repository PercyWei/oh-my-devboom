#!/usr/bin/env bash
# Only fixtures in a temporary HOME are changed; no installer is executed.

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BASH_BIN=${BASH:-bash}

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

assert_equal() {
    [[ "$1" == "$2" ]] || fail "$3 (expected: $1; actual: $2)"
}

init_test_env() {
    TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/oh-my-devboom-tests.XXXXXX")
    trap 'rm -rf "$TEST_ROOT"' EXIT
    export HOME="$TEST_ROOT/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    export XDG_DATA_HOME="$HOME/.local/share"
    export XDG_CACHE_HOME="$HOME/.cache"
    export BREW_SEARCH_PATHS="$HOME/.linuxbrew/bin/brew"
    unset ZDOTDIR
    mkdir -p "$HOME" "$TEST_ROOT/bin"
    export PATH="$TEST_ROOT/bin:$PATH"
}
