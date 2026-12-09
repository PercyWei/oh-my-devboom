#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"
# shellcheck source=../lib/packages.sh
source "$REPO_ROOT/lib/packages.sh"
# shellcheck source=../modules/shell.sh
source "$REPO_ROOT/modules/shell.sh"
target="$TEST_ROOT/bin/zsh"
account_file="$TEST_ROOT/account-shell"
SHELLS_FILE="$TEST_ROOT/shells"
# Even a command-prefixed invocation must never reach the host's chsh/sudo.
for tool in zsh chsh sudo; do
    printf '#!/bin/sh\nexit 99\n' > "$TEST_ROOT/bin/$tool"
    chmod +x "$TEST_ROOT/bin/$tool"
done
printf '# Registered shells\n/bin/bash\n%s\n' "$target" > "$SHELLS_FILE"
: > "$TEST_ROOT/chsh.log"
: > "$TEST_ROOT/sudo.log"
id() {
    case "$1" in
        -u) printf '%s\n' "$USER_ID" ;;
        -un) printf 'fixture\n' ;;
        *) fail "Unexpected id invocation: $*" ;;
    esac
}
getent() {
    [[ "$OS" == linux ]] || fail 'macOS queried the Linux account database'
    assert_equal "passwd $USER_ID" "$*" 'Linux queries the current UID'
    printf 'fixture:x:%s:123:Fixture:%s:%s\n' "$USER_ID" "$HOME" "$(cat "$account_file")"
}
dscl() {
    assert_equal '. -read /Users/fixture UserShell' "$*" 'macOS reads the current account UserShell'
    printf 'UserShell: %s\n' "$(cat "$account_file")"
}
chsh() {
    assert_equal "-s $target fixture" "$*" 'chsh targets the registered shell and current account'
    printf '%s\n' "$*" >> "$TEST_ROOT/chsh.log"
    case "$chsh_mode" in
        fail) return 7 ;;
        no_change) return 0 ;;
        *) printf '%s\n' "$2" > "$account_file" ;;
    esac
}
sudo() {
    printf '%s\n' "$*" >> "$TEST_ROOT/sudo.log"
    [[ "$1" == -n ]] || fail 'Non-interactive shell changes invoked interactive sudo'
    shift
    if [[ "$*" == true ]]; then return "$sudo_status"; fi
    [[ "$1" == chsh ]] || fail "Unexpected sudo command: $*"
    "$@"
}
OS=linux
USER_ID=0
HAS_SUDO=0
INTERACTIVE=0
chsh_mode=change
sudo_status=0
printf '%s\n' "$target" > "$account_file"
printf '/bin/bash\n' > "$SHELLS_FILE"
module_shell
[[ ! -s "$TEST_ROOT/chsh.log" ]] || fail 'An existing Zsh login shell was changed'
printf '%s\n' "$target" > "$SHELLS_FILE"

for scenario in root interactive sudo; do
    USER_ID=4242 HAS_SUDO=0 INTERACTIVE=0
    case "$scenario" in
        root) USER_ID=0 ;;
        interactive) INTERACTIVE=1 ;;
        sudo) HAS_SUDO=1 ;;
    esac
    printf '/bin/bash\n' > "$account_file"
    : > "$TEST_ROOT/chsh.log"
    : > "$TEST_ROOT/sudo.log"
    module_shell
    assert_equal "$target" "$(cat "$account_file")" "$scenario updates the fixture login shell"
    assert_equal "-s $target fixture" "$(cat "$TEST_ROOT/chsh.log")" "$scenario changes the account exactly once"
    if [[ "$scenario" == sudo ]]; then
        assert_equal "$(printf '%s\n' '-n true' "-n chsh -s $target fixture")" "$(cat "$TEST_ROOT/sudo.log")" 'Non-interactive sudo is probed and invoked with -n'
    else
        [[ ! -s "$TEST_ROOT/sudo.log" ]] || fail "$scenario unnecessarily invoked sudo"
    fi
done
module_shell
assert_equal "-s $target fixture" "$(cat "$TEST_ROOT/chsh.log")" 'Repeated shell setup does not run chsh again'

printf '/bin/bash\n' > "$account_file"
: > "$TEST_ROOT/chsh.log"
sudo_status=1
for HAS_SUDO in 0 1; do
    status=0
    module_shell || status=$?
    assert_equal 2 "$status" 'Missing non-interactive privilege reports a skip'
done
[[ ! -s "$TEST_ROOT/chsh.log" ]] || fail 'Unavailable sudo still invoked chsh'
USER_ID=0
printf '/bin/bash\n' > "$SHELLS_FILE"
status=0
module_shell || status=$?
assert_equal 2 "$status" 'No registered executable Zsh reports a skip'
[[ ! -s "$TEST_ROOT/chsh.log" ]] || fail 'An unregistered shell reached chsh'
printf '%s\n' "$target" > "$SHELLS_FILE"
for chsh_mode in fail no_change; do
    status=0
    module_shell || status=$?
    assert_equal 1 "$status" 'chsh failure or an unchanged account reports failure'
    assert_equal /bin/bash "$(cat "$account_file")" 'Failed shell setup preserves the original fixture shell'
done
OS=macos USER_ID=501 INTERACTIVE=1 HAS_SUDO=0 chsh_mode=change
module_shell
assert_equal "$target" "$(cat "$account_file")" 'macOS reads and confirms the shell through dscl'

ROOT_DIR=$REPO_ROOT CONFLICT_POLICY=skip SHELL_SSH_FALLBACK=1
OS=linux USER_ID=4242 INTERACTIVE=0 HAS_SUDO=0
printf '/bin/bash\n' > "$account_file"
# Quotes and a tab exercise POSIX quoting even when .profile is read by sh.
export XDG_CONFIG_HOME="$HOME/.config fixture'"$'\t'
hook="$XDG_CONFIG_HOME/oh-my-devboom/ssh-login.bash"
for profile in .bash_profile .bash_login .profile; do
    printf '# user %s' "$profile" > "$HOME/$profile"
done
for profile in .bash_profile .bash_login .profile; do
    module_shell
    module_shell
    assert_equal "# user $profile" "$(head -n 1 "$HOME/$profile")" 'SSH fallback preserves the first profile line'
    assert_equal 1 "$(grep -c 'oh-my-devboom SSH login' "$HOME/$profile")" "SSH fallback appends exactly one hook through $profile"
    for other_profile in .bash_login .profile; do
        if [[ "$profile" != "$other_profile" && -e "$HOME/$other_profile" ]]; then
            assert_equal "# user $other_profile" "$(cat "$HOME/$other_profile")" 'SSH fallback keeps lower-priority profiles untouched'
        fi
    done
    if [[ "$profile" != .profile ]]; then rm "$HOME/$profile"; fi
done
cmp -s "$REPO_ROOT/config/shell/ssh-login.bash" "$hook" || fail 'SSH fallback did not deploy the hook script'
SSH_TTY=/dev/pts/test /bin/sh -c 'unset BASH_VERSION; . "$HOME/.profile"' || fail 'SSH fallback hook is incompatible with sh profile parsing'
rm "$HOME/.profile"
module_shell
[[ -f "$HOME/.profile" && ! -e "$HOME/.bash_profile" ]] || fail 'SSH fallback without any profile did not create .profile'
printf 'symlink target\n' > "$TEST_ROOT/personal-profile"
ln -s "$TEST_ROOT/personal-profile" "$HOME/.bash_profile"
status=0
module_shell || status=$?
assert_equal 2 "$status" 'SSH fallback skips the selected symlinked profile'
[[ -L "$HOME/.bash_profile" ]] || fail 'SSH fallback replaced a symlinked profile'
assert_equal 'symlink target' "$(cat "$TEST_ROOT/personal-profile")" 'SSH fallback did not edit a symlink target'
rm "$HOME/.bash_profile"
USER_ID=0
for chsh_mode in fail no_change; do
    module_shell > "$TEST_ROOT/shell-fallback.log" 2>&1
    [[ "$(cat "$TEST_ROOT/shell-fallback.log")" != *'[失败]'* ]] || fail 'Successful SSH fallback recorded a chsh failure'
done

if command -v script >/dev/null 2>&1; then
    export SSH_HOOK="$hook" SSH_TEST_BASH="$BASH_BIN" SSH_TEST_ROOT="$TEST_ROOT"
    export OH_MY_DEVBOOM_ZSH_BIN="$target" BASH_SILENCE_DEPRECATION_WARNING=1
    unset OH_MY_DEVBOOM_SSH_ZSH
    : > "$HOME/.zshrc"
    cat > "$target" <<'ZSH'
#!/bin/sh
printf '%s|%s|%s\n' "$SHELL" "$OH_MY_DEVBOOM_SSH_ZSH" "$*" > "$SSH_TEST_ROOT/exec.log"
ZSH
    cat > "$TEST_ROOT/source-hook" <<'BASH'
shopt -q login_shell && [[ -t 0 ]] || exit 99
source "$SSH_HOOK"
printf 'continued\n' > "$SSH_TEST_ROOT/continued.log"
BASH
    cat > "$TEST_ROOT/launch-bash" <<'SH'
#!/bin/sh
unset SSH_TTY SSH_ORIGINAL_COMMAND
if [ "$SSH_SCENARIO" != non_ssh ]; then export SSH_TTY=/dev/pts/test; fi
case "$SSH_SCENARIO" in
    original_command) export SSH_ORIGINAL_COMMAND='' ;;
    execution_string) exec "$SSH_TEST_BASH" --noprofile --norc -ilc '. "$SSH_TEST_ROOT/source-hook"' ;;
    non_interactive) exec "$SSH_TEST_BASH" --noprofile --norc -l "$SSH_TEST_ROOT/source-hook" ;;
esac
exec "$SSH_TEST_BASH" --noprofile --norc -il "$SSH_TEST_ROOT/source-hook"
SH
    chmod +x "$TEST_ROOT/launch-bash"
    for scenario in non_ssh original_command execution_string non_interactive interactive_ssh; do
        rm -f "$TEST_ROOT/continued.log" "$TEST_ROOT/exec.log"
        (
            cd "$TEST_ROOT"
            export SSH_SCENARIO="$scenario"
            if [[ "$(uname -s)" == Darwin ]]; then
                script -q /dev/null ./launch-bash
            else
                script -q -e -c ./launch-bash /dev/null
            fi
        ) </dev/null > "$TEST_ROOT/pty.log" 2>&1 || { cat "$TEST_ROOT/pty.log" >&2; fail "SSH pseudo-terminal scenario: $scenario"; }
        if [[ "$scenario" == interactive_ssh ]]; then
            assert_equal "$target|1|-l" "$(cat "$TEST_ROOT/exec.log")" 'Interactive SSH execs the selected login Zsh with SHELL exported'
            [[ ! -e "$TEST_ROOT/continued.log" ]] || fail 'Interactive SSH returned to Bash after exec'
        else
            [[ -f "$TEST_ROOT/continued.log" && ! -e "$TEST_ROOT/exec.log" ]] || fail "SSH guard did not preserve Bash: $scenario"
        fi
    done
else
    printf 'SKIP: SSH terminal checks require script\n'
fi
