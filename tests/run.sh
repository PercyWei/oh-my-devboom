#!/usr/bin/env bash
set -eu

TESTS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=helpers.sh
source "$TESTS_DIR/helpers.sh"

DEFAULT_GROUPS=(detection arguments config idempotency packages homebrew remote fzf shell shell_login clash proxy pins inspect ui)

run_all=0
if [[ $# -eq 0 ]]; then
    run_all=1
    [[ "${#DEFAULT_GROUPS[@]}" -gt 0 ]]
    set -- "${DEFAULT_GROUPS[@]}"
    for file in "$TESTS_DIR"/test_*.sh; do
        [[ -f "$file" ]] || continue
        for group; do
            if [[ "${file##*/}" == "test_${group}.sh" ]]; then
                continue 2
            fi
        done
        fail "Unregistered test file: $file"
    done
fi

for group; do
    case "$group" in
        ''|*[!a-z0-9_]*) fail "Unknown test case: $group" ;;
    esac
    [[ -f "$TESTS_DIR/test_${group}.sh" ]] || fail "Unknown test case: $group"
done

failures=0
started=$SECONDS
for group; do
    start=$SECONDS
    if "$BASH_BIN" "$TESTS_DIR/test_${group}.sh"; then
        printf 'PASS: %s (%ss)\n' "$group" "$((SECONDS - start))"
    else
        printf 'FAIL: %s (%ss)\n' "$group" "$((SECONDS - start))" >&2
        failures=$((failures + 1))
    fi
done
[[ "$failures" -eq 0 ]] || exit 1

if [[ "$run_all" -eq 1 ]]; then
    printf 'All %s test groups passed (%ss).\n' "$#" "$((SECONDS - started))"
fi
