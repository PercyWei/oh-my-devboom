#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"
# shellcheck source=../lib/config.sh
source "$REPO_ROOT/lib/config.sh"
printf 'managed config\n' > "$TEST_ROOT/source"
printf 'personal config\n' > "$HOME/existing"
CONFLICT_POLICY=backup
deploy_config "$TEST_ROOT/source" "$HOME/existing"
cp "$HOME/existing" "$TEST_ROOT/first-copy"
deploy_config "$TEST_ROOT/source" "$HOME/existing"
cmp -s "$TEST_ROOT/first-copy" "$HOME/existing" || fail 'Repeated deployment changed contents'
shopt -s nullglob
backups=("$HOME/existing.backup."*)
assert_equal 1 "${#backups[@]}" 'Repeated deployment creates no new backup'

mkdir -p "$XDG_DATA_HOME/oh-my-devboom/powerlevel10k/config" "$XDG_DATA_HOME/oh-my-devboom/gitstatus"
printf '# theme fixture\n' > "$XDG_DATA_HOME/oh-my-devboom/powerlevel10k/powerlevel10k.zsh-theme"
printf '# lean fixture\n' > "$XDG_DATA_HOME/oh-my-devboom/powerlevel10k/config/p10k-lean.zsh"
for platform in linux-x86_64 linux-aarch64 darwin-x86_64 darwin-arm64; do
    printf '#!/bin/sh\nexit 99\n' > "$XDG_DATA_HOME/oh-my-devboom/gitstatus/gitstatusd-$platform"
    chmod +x "$XDG_DATA_HOME/oh-my-devboom/gitstatus/gitstatusd-$platform"
done
"$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules dotfiles --non-interactive > "$TEST_ROOT/first-run.log" 2>&1 || { cat "$TEST_ROOT/first-run.log" >&2; fail 'First dotfiles run failed'; }
"$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules dotfiles --non-interactive > "$TEST_ROOT/second-run.log" 2>&1 || { cat "$TEST_ROOT/second-run.log" >&2; fail 'Second dotfiles run failed'; }
[[ -f "$HOME/.zshrc" && ! -L "$HOME/.zshrc" ]] || fail 'Dotfiles module did not copy .zshrc'
assert_equal 1 "$(grep -c 'skip_global_compinit=1' "$HOME/.zshenv")" 'Dotfiles prepends one zshenv line across repeated runs'
[[ -f "$HOME/.gitconfig" && ! -L "$HOME/.gitconfig" ]] || fail 'Dotfiles module did not copy .gitconfig'
[[ -f "$HOME/.p10k.zsh" && ! -L "$HOME/.p10k.zsh" ]] || fail 'Dotfiles module did not copy .p10k.zsh'
cmp -s "$REPO_ROOT/config/powerlevel10k/p10k.zsh" "$HOME/.p10k.zsh" || fail 'Powerlevel10k preset differs from source'
[[ -z "$(find "$HOME" -name '*.backup.*' ! -path "$HOME/existing.backup.*" -print)" ]] || fail 'Repeated CLI deployment made unexpected backups'

export ZDOTDIR="$HOME/custom-zsh"
mkdir -p "$ZDOTDIR"
printf 'personal_setting=enabled\n' > "$ZDOTDIR/.zshenv"
printf 'personal prompt\n' > "$ZDOTDIR/.p10k.zsh"
"$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules dotfiles --non-interactive > "$TEST_ROOT/skip-run.log" 2>&1 || { cat "$TEST_ROOT/skip-run.log" >&2; fail 'Dotfiles skip run failed'; }
[[ -f "$ZDOTDIR/.zshrc" && ! -L "$ZDOTDIR/.zshrc" ]] || fail 'Dotfiles module did not respect ZDOTDIR for .zshrc'
[[ "$(head -n 1 "$ZDOTDIR/.zshenv")" == *skip_global_compinit=1* ]] || fail 'Dotfiles did not prepend to the existing ZDOTDIR .zshenv'
assert_equal 'personal_setting=enabled' "$(tail -n 1 "$ZDOTDIR/.zshenv")" 'Dotfiles keeps user zshenv content'
[[ ! -L "$ZDOTDIR/.p10k.zsh" ]] || fail 'Default skip policy replaced a personal Powerlevel10k preset'
assert_equal 'personal prompt' "$(cat "$ZDOTDIR/.p10k.zsh")" 'Skipped Powerlevel10k preset is preserved'
"$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules dotfiles --non-interactive --conflict backup > "$TEST_ROOT/backup-run.log" 2>&1 || { cat "$TEST_ROOT/backup-run.log" >&2; fail 'Dotfiles backup run failed'; }
"$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules dotfiles --non-interactive --conflict backup > "$TEST_ROOT/repeated-backup-run.log" 2>&1 || { cat "$TEST_ROOT/repeated-backup-run.log" >&2; fail 'Repeated dotfiles backup run failed'; }
[[ -f "$ZDOTDIR/.p10k.zsh" && ! -L "$ZDOTDIR/.p10k.zsh" ]] || fail 'Dotfiles module did not respect ZDOTDIR for .p10k.zsh'
assert_equal 'personal prompt' "$(cat "$ZDOTDIR/.p10k.zsh")" 'Backup policy preserves the user-maintained Powerlevel10k preset'
backups=("$ZDOTDIR/.p10k.zsh.backup."*)
assert_equal 0 "${#backups[@]}" 'User-maintained Powerlevel10k preset needs no backup'

ROOT_DIR=$REPO_ROOT OS=linux ARCH=x86_64 USER_ID=4242 DOTFILES='homebrew uv bat' DOTFILES_EXPLICIT=0
# shellcheck source=../modules/dotfiles.sh
source "$REPO_ROOT/modules/dotfiles.sh"
available='brew uv bat'
have() { [[ " $available " == *" $1 "* ]]; }
MIRROR_PROFILE=direct
module_dotfiles
[[ -f "$XDG_CONFIG_HOME/oh-my-devboom/zsh/bat.zsh" ]] || fail 'Dotfiles deploys the MANPAGER fragment for native bat'
[[ ! -e "$XDG_CONFIG_HOME/homebrew/brew.env" && ! -e "$XDG_CONFIG_HOME/uv/uv.toml" ]] || fail 'Direct profile deployed mirror configuration'
MIRROR_PROFILE=cn
available=''
module_dotfiles
[[ ! -e "$XDG_CONFIG_HOME/homebrew/brew.env" && ! -e "$XDG_CONFIG_HOME/uv/uv.toml" ]] || fail 'Mirror config deployed without matching tools'
available='brew uv'
USER_ID=0
module_dotfiles
[[ ! -e "$XDG_CONFIG_HOME/homebrew/brew.env" ]] || fail 'Root received a Homebrew mirror config'
cmp -s "$REPO_ROOT/config/uv/uv.cn.toml" "$XDG_CONFIG_HOME/uv/uv.toml" || fail 'cn profile did not copy uv.toml'
USER_ID=4242
module_dotfiles
module_dotfiles
cmp -s "$REPO_ROOT/config/homebrew/brew.cn.env" "$XDG_CONFIG_HOME/homebrew/brew.env" || fail 'cn profile did not copy brew.env'
MIRROR_PROFILE=direct
module_dotfiles
cmp -s "$REPO_ROOT/config/uv/uv.cn.toml" "$XDG_CONFIG_HOME/uv/uv.toml" || fail 'Switching profiles changed existing uv config'
cmp -s "$REPO_ROOT/config/homebrew/brew.cn.env" "$XDG_CONFIG_HOME/homebrew/brew.env" || fail 'Switching profiles changed existing Homebrew config'

fzf_fragment="$XDG_CONFIG_HOME/oh-my-devboom/zsh/fzf.zsh"
ln -s "$TEST_ROOT/source" "$fzf_fragment"
for run in first repeat; do
    status=0
    DOTFILES=fzf DOTFILES_EXPLICIT=1 module_dotfiles || status=$?
    if [[ "$run" == first ]]; then
        assert_equal 0 "$status" 'Explicit unready fzf migrates a valid existing symlink'
    else
        assert_equal 2 "$status" 'After migration explicit fzf still reports its missing prerequisite'
    fi
    [[ ! -L "$fzf_fragment" ]] && cmp -s "$TEST_ROOT/source" "$fzf_fragment" || fail 'Unready fzf migration lost user contents'
done
