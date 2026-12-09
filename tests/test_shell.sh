#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

if ! command -v zsh >/dev/null 2>&1; then
    printf 'SKIP: shell integration checks require zsh\n'
    exit 0
fi
zsh_path=$(command -v zsh)
unset skip_global_compinit
"$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules dotfiles --dotfiles zshenv --non-interactive > "$TEST_ROOT/zshenv.log" 2>&1
cat > "$TEST_ROOT/check-zshenv.zsh" <<'ZSH'
if [[ "$1" == interactive ]]; then
    [[ ${skip_global_compinit:-} == 1 ]]
else
    [[ -z ${skip_global_compinit+x} ]]
fi
ZSH
"$zsh_path" -di "$TEST_ROOT/check-zshenv.zsh" interactive || fail '.zshenv does not suppress global compinit in interactive Zsh'
"$zsh_path" -d "$TEST_ROOT/check-zshenv.zsh" noninteractive || fail '.zshenv suppresses global compinit in non-interactive Zsh'
mkdir "$TEST_ROOT/pager-bin"
cat > "$TEST_ROOT/check-pager.zsh" <<'ZSH'
unset MANPAGER
source "$1"
[[ $MANPAGER == "$2" ]] || exit 1
if [[ "$3" == batcat ]]; then [[ ${aliases[bat]} == batcat ]] || exit 1; fi
export MANPAGER=personal-pager
source "$1"
[[ $MANPAGER == personal-pager ]]
ZSH
for pager in bat batcat; do
    for command_name in "$pager" col; do
        printf '#!/bin/sh\nexit 99\n' > "$TEST_ROOT/pager-bin/$command_name"
        chmod +x "$TEST_ROOT/pager-bin/$command_name"
    done
    PATH="$TEST_ROOT/pager-bin" "$zsh_path" -df "$TEST_ROOT/check-pager.zsh" \
        "$REPO_ROOT/config/zsh/modules/bat.zsh" "sh -c 'col -bx | $pager -l man -p'" "$pager" || fail "MANPAGER behavior for $pager"
    rm "$TEST_ROOT/pager-bin/$pager" "$TEST_ROOT/pager-bin/col"
done
mkdir -p "$TEST_ROOT/fzf" "$XDG_CACHE_HOME/oh-my-devboom" "$XDG_CONFIG_HOME/oh-my-devboom/zsh" \
    "$XDG_DATA_HOME/oh-my-devboom/antidote"
cat > "$XDG_DATA_HOME/oh-my-devboom/antidote/antidote.zsh" <<'ZSH'
antidote() {
    [[ $1 == load ]] || return 1
    if [[ -r "$XDG_CACHE_HOME/oh-my-devboom/plugins.zsh" ]]; then
        source "$XDG_CACHE_HOME/oh-my-devboom/plugins.zsh"
    fi
}
ZSH
for fragment in fzf zoxide antidote; do
    cp "$REPO_ROOT/config/zsh/modules/$fragment.zsh" "$XDG_CONFIG_HOME/oh-my-devboom/zsh/"
done
# Executables satisfy command detection; startup must not execute fzf.
for tool in fzf zoxide; do
    printf '#!/bin/sh\nexit 99\n' > "$TEST_ROOT/bin/$tool"
    chmod +x "$TEST_ROOT/bin/$tool"
done
cat > "$TEST_ROOT/fzf/completion.zsh" <<'ZSH'
fzf-completion() { :; }
zle -N fzf-completion
bindkey '^I' fzf-completion
ZSH
cat > "$TEST_ROOT/fzf/key-bindings.zsh" <<'ZSH'
(( ++fzf_init_calls ))
fzf-history-widget() { :; }
fzf-file-widget() { :; }
fzf-cd-widget() { :; }
zle -N fzf-history-widget
zle -N fzf-file-widget
zle -N fzf-cd-widget
bindkey '^R' fzf-history-widget
bindkey '^T' fzf-file-widget
bindkey '^[c' fzf-cd-widget
ZSH
cat > "$TEST_ROOT/check.zsh" <<'ZSH'
set -e
fixture=$1
scenario=$2
# Reproduce Ubuntu's system-level compinit before the user configuration is loaded.
autoload -Uz compinit
compinit -i -d "$fixture/system-zcompdump"
typeset -gi fzf_init_calls=0 zoxide_init_calls=0
fzf() {
    print -u2 -- "Unexpected fzf startup invocation: $*"
    return 1
}
zoxide() {
    print -r -- '(( ++zoxide_init_calls )); z() { :; }; zi() { :; }'
}
source "$fixture/zshrc"
[[ $+functions[z] == 1 && $+functions[zi] == 1 && $zoxide_init_calls == 1 ]]
if [[ $scenario != missing_scripts ]]; then
    [[ $fzf_init_calls == 1 ]]
    [[ $(bindkey '^R') == *fzf-history-widget ]]
    [[ $(bindkey '^T') == *fzf-file-widget ]]
    [[ $(bindkey '^[c') == *fzf-cd-widget ]]
    [[ $(bindkey '^I') == *fzf-completion ]]
else
    [[ $fzf_init_calls == 0 ]]
fi
[[ $+functions[_devboom_init_completion] == 1 ]]
ZSH
cp "$REPO_ROOT/config/zsh/zshrc" "$TEST_ROOT/zshrc"
fzf_dir="$XDG_DATA_HOME/oh-my-devboom/fzf"
for scenario in modern old missing_scripts version_mismatch bundle; do
    rm -rf "$fzf_dir"
    case "$scenario" in
        modern|old|version_mismatch|bundle)
            mkdir -p "$fzf_dir"
            cat "$TEST_ROOT/fzf/completion.zsh" "$TEST_ROOT/fzf/key-bindings.zsh" > "$fzf_dir/init.zsh"
            printf '0.44.1 (debian)\n' > "$fzf_dir/fzf-version"
            if [[ "$scenario" == version_mismatch ]]; then
                # Version checks belong to installation, not Shell startup.
                printf '0.43.0 (debian)\n' > "$fzf_dir/fzf-version"
            fi
            ;;
    esac
    if [[ "$scenario" == bundle ]]; then
        cat > "$XDG_CACHE_HOME/oh-my-devboom/plugins.zsh" <<'ZSH'
_devboom_init_completion
# Later plugins must see the widgets already initialized.
[[ $+functions[z] == 1 && $fzf_init_calls == 1 ]] || exit 1
ZSH
    fi
    zsh -dfi "$TEST_ROOT/check.zsh" "$TEST_ROOT" "$scenario" > "$TEST_ROOT/shell.log" 2>&1 || {
        cat "$TEST_ROOT/shell.log" >&2
        fail "Shell integration: $scenario"
    }
    if [[ "$scenario" == missing_scripts ]]; then
        [[ $(cat "$TEST_ROOT/shell.log") == *'bootstrap.sh --non-interactive --modules tools --tools fzf'* ]] || fail 'Missing fzf integration is silent'
    else
        [[ ! -s "$TEST_ROOT/shell.log" ]] || { cat "$TEST_ROOT/shell.log" >&2; fail 'Unexpected shell startup output'; }
    fi
done
