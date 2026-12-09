#!/usr/bin/env bash
# Only fixtures in a temporary HOME are changed; no installer is executed.
set -eu

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BASH_BIN=${BASH:-bash}

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

assert_equal() {
    [[ "$1" == "$2" ]] || fail "$3 (expected: $1; actual: $2)"
}

if [[ $# -eq 0 ]]; then
    failures=0
    for test_case in detection arguments config idempotency packages homebrew remote fzf shell shell_login clash pins inspect; do
        if "$BASH_BIN" "$0" "$test_case"; then
            printf 'PASS: %s\n' "$test_case"
        else
            failures=$((failures + 1))
        fi
    done
    [[ $failures -eq 0 ]] || exit 1
    printf 'All test groups passed.\n'
    exit 0
fi

TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/oh-my-devboom-tests.XXXXXX")
trap 'rm -rf "$TEST_ROOT"' EXIT
export HOME="$TEST_ROOT/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_DATA_HOME="$HOME/.local/share"
export XDG_CACHE_HOME="$HOME/.cache"
unset ZDOTDIR
mkdir -p "$HOME" "$TEST_ROOT/bin"
export PATH="$TEST_ROOT/bin:$PATH"

case "$1" in
    detection)
        source "$REPO_ROOT/lib/common.sh"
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
        ;;
    arguments)
        output=$("$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --help)
        [[ "$output" == *--config* && "$output" == *--modules* && "$output" == *--allow-remote* &&
            "$output" == *--mirror-profile* && "$output" == *yq* && "$output" == *zshenv* ]] || fail 'Help documents config, module, remote and new selection options'
        [[ "$output" == *--status* && "$output" == *--dry-run* ]] || fail 'Help documents the read-only modes'
        output=$("$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --list-modules)
        for module in clash base homebrew antidote powerlevel10k tools dotfiles shell; do
            [[ "$output" == *"$module"* ]] || fail "Missing module in list: $module"
        done
        [[ "$output" != *starship* ]] || fail 'Removed Starship module is still listed'
        source "$REPO_ROOT/bootstrap.sh"
        parse_args --non-interactive
        assert_equal 0 "$DOTFILES_EXPLICIT" 'Default dotfile selection is implicit'
        assert_equal 'clash base homebrew antidote powerlevel10k tools dotfiles shell' "$MODULES" 'Default config enables Clash first and login shell setup last'
        assert_equal 'uv fzf rg bat eza tree zoxide nvtop jq fd gh zellij yq modelscope-hub huggingface-hub' "$TOOLS" 'Default tools include yq and install uv before its dependent tools'
        assert_equal 'zshrc zshenv git homebrew uv clash eza bat fd zellij huggingface-hub fzf zoxide antidote powerlevel10k' "$AVAILABLE_DOTFILES" 'Available dotfiles include zshenv and uv'
        assert_equal 'direct|0|0' "$MIRROR_PROFILE|$HOMEBREW_USER_PREFIX|$SHELL_SSH_FALLBACK" 'New options default to direct downloads and opt-in behavior'
        assert_equal 'https://ghfast.top/' "$GITHUB_PROXY" 'Default config selects the GitHub download prefix'
        assert_equal 600 "$GIT_TIMEOUT" 'Default Git download timeout is ten minutes'
        assert_equal '' "$CLASH_CONFIG_FILE" 'Default config requires a user-provided Clash YAML path'
        parse_args --modules powerlevel10k --non-interactive
        assert_equal powerlevel10k "$MODULES" 'Powerlevel10k module is accepted'
        parse_args --modules shell --non-interactive
        assert_equal shell "$MODULES" 'Login shell setup can be selected independently'
        parse_args --modules tools --tools zellij,nvtop,jq,fd,gh,modelscope-hub,huggingface-hub --non-interactive
        assert_equal 'uv zellij nvtop jq fd gh modelscope-hub huggingface-hub' "$TOOLS" 'Selected Hub tools include uv first'
        parse_args --modules all --tools all --non-interactive
        assert_equal "$AVAILABLE_MODULES" "$MODULES" 'all selects every module'
        assert_equal "$AVAILABLE_TOOLS" "$TOOLS" 'all selects every optional tool'
        parse_args --status --modules dotfiles --dotfiles fzf,uv
        assert_equal 'status|fzf uv|1' "$ACTION|$DOTFILES|$DOTFILES_EXPLICIT" 'Status applies named dotfile overrides'
        parse_args --dry-run --modules dotfiles --dotfiles fzf --dotfiles all
        assert_equal "dry-run|$AVAILABLE_DOTFILES|0" "$ACTION|$DOTFILES|$DOTFILES_EXPLICIT" 'The final all override resets explicit selection'
        parse_args --modules dotfiles
        assert_equal 0 "$DOTFILES_EXPLICIT" 'Omitting dotfiles resets explicit selection'

        config_file="$TEST_ROOT/custom config.conf"
        # Comments, whitespace and a final line without a newline are supported.
        printf '# Selected tools\n\n[modules]\nbase = false\ntools = true\n[tools]\njq = true # JSON\nfd = false\n[options]\nallow_remote = false\nconflict = backup' > "$config_file"
        parse_args --config "$config_file" --non-interactive
        assert_equal tools "$MODULES" 'Custom config replaces the default module selection'
        assert_equal jq "$TOOLS" 'Only enabled tools from the custom config are selected'
        assert_equal 0 "$ALLOW_REMOTE" 'Config can leave remote code unauthorized'
        assert_equal backup "$CONFLICT_POLICY" 'The final config line is read without a newline'
        assert_equal '' "$GITHUB_PROXY" 'A custom config without github_proxy uses direct downloads'
        output=$(print_install_plan "$AVAILABLE_MODULES")
        [[ "$output" == *"$config_file"* && "$output" == *'  tools: jq'* && "$output" == *直连上游* ]] || fail 'Plan omits config source, selected tools or direct profile'
        parse_args --modules dotfiles --tools fd --allow-remote --conflict skip --config "$config_file" --non-interactive
        assert_equal 'dotfiles|fd|1|skip' "$MODULES|$TOOLS|$ALLOW_REMOTE|$CONFLICT_POLICY" 'CLI overrides config when placed before --config'
        parse_args --config "$config_file" --modules dotfiles --tools fd --allow-remote --conflict skip --non-interactive
        assert_equal 'dotfiles|fd|1|skip' "$MODULES|$TOOLS|$ALLOW_REMOTE|$CONFLICT_POLICY" 'CLI overrides config when placed after --config'

        printf '[options]\nallow_remote=true\nconflict=backup\ngithub_proxy=https://proxy.example:8443/prefix/\ngit_timeout=900\nmirror_profile=cn\nhomebrew_user_prefix=true\nshell_ssh_fallback=true\n[clash]\nconfig_file = %s/my proxy.yaml\n' "$TEST_ROOT" > "$TEST_ROOT/options.conf"
        parse_args --config "$TEST_ROOT/options.conf" --non-interactive
        assert_equal '||1|backup' "$MODULES|$TOOLS|$ALLOW_REMOTE|$CONFLICT_POLICY" 'Omitted module and tool selections stay empty'
        assert_equal 'https://proxy.example:8443/prefix/' "$GITHUB_PROXY" 'A custom HTTPS prefix may include a port and path'
        assert_equal 900 "$GIT_TIMEOUT" 'Config can change the Git download timeout'
        assert_equal "$TEST_ROOT/my proxy.yaml" "$CLASH_CONFIG_FILE" 'Clash accepts an absolute YAML path containing spaces'
        assert_equal 'cn|1|1' "$MIRROR_PROFILE|$HOMEBREW_USER_PREFIX|$SHELL_SSH_FALLBACK" 'Config enables mirrors, personal Homebrew and SSH login fallback'
        parse_args --config "$TEST_ROOT/options.conf" --modules homebrew,shell --non-interactive
        output=$(print_install_plan "$AVAILABLE_MODULES")
        [[ "$output" == *'国内镜像（USTC / TUNA / npmmirror）'* && "$output" == *"$HOME/.linuxbrew"* &&
            "$output" == *'交互式 SSH Bash'* && "$output" == *'Linux 的 gh/eza'* ]] || fail 'Plan omits mirror or opted-in Homebrew and SSH behavior'
        parse_args --mirror-profile direct --config "$TEST_ROOT/options.conf" --non-interactive
        assert_equal 'direct|1|1' "$MIRROR_PROFILE|$HOMEBREW_USER_PREFIX|$SHELL_SSH_FALLBACK" 'CLI mirror profile overrides config without changing booleans'
        : > "$TEST_ROOT/empty.conf"
        parse_args --config "$TEST_ROOT/empty.conf" --non-interactive
        assert_equal '||0|skip' "$MODULES|$TOOLS|$ALLOW_REMOTE|$CONFLICT_POLICY" 'Loading another config resets selections and safe options'
        assert_equal '' "$GITHUB_PROXY" 'Loading another config resets the GitHub prefix'
        assert_equal 600 "$GIT_TIMEOUT" 'Loading another config resets the Git download timeout'
        assert_equal '' "$CLASH_CONFIG_FILE" 'Loading another config resets the Clash YAML path'
        assert_equal 'direct|0|0' "$MIRROR_PROFILE|$HOMEBREW_USER_PREFIX|$SHELL_SSH_FALLBACK" 'Loading another config resets mirror and opt-in settings'
        printf '[options]\ngithub_proxy=\n[clash]\nconfig_file=\n' > "$TEST_ROOT/direct.conf"
        parse_args --config "$TEST_ROOT/direct.conf" --non-interactive
        assert_equal '' "$GITHUB_PROXY" 'An explicit empty prefix selects direct downloads'
        assert_equal '' "$CLASH_CONFIG_FILE" 'An explicit empty Clash YAML path is accepted by the parser'
        parse_args --config "$TEST_ROOT/direct.conf" --mirror-profile cn --non-interactive
        assert_equal cn "$MIRROR_PROFILE" 'CLI selects the cn profile'
        output=$("$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --config "$TEST_ROOT/empty.conf" --non-interactive)
        [[ "$output" == *'未选择安装模块'* ]] || fail 'An empty config should complete without installation'

        for contents in '[unknown]' '[modules]\nunknown=true' '[tools]\nfzf=true\nfzf=false' \
            '[modules]\nbase=yes' '[options]\nconflict=replace' '[modules]\nbase' '[modules]\nbase="true"' \
            '[options]\ngit_timeout=0' '[options]\ngit_timeout=-1' '[options]\ngit_timeout=1.5' '[options]\ngit_timeout=' \
            '[options]\nmirror_profile=unknown' '[options]\nhomebrew_user_prefix=1' '[options]\nshell_ssh_fallback=yes' \
            '[clash]\nunknown=true' '[clash]\nconfig_file=relative.yaml' '[clash]\nconfig_file=~/clash.yaml' \
            '[clash]\nconfig_file=/a.yaml\nconfig_file=/b.yaml'; do
            printf '%b\n' "$contents" > "$TEST_ROOT/invalid.conf"
            if parse_args --config "$TEST_ROOT/invalid.conf" --non-interactive > "$TEST_ROOT/output" 2>&1; then
                fail "Invalid config was accepted: $contents"
            fi
            [[ "$(cat "$TEST_ROOT/output")" == *"$TEST_ROOT/invalid.conf:"* ]] || fail 'Config diagnostics omit the file and line'
        done
        for prefix in 'http://proxy.example/' 'https://proxy.example' 'https:///' \
            'https://user@proxy.example/' 'https://proxy.example/?token=x/' 'https://proxy.example/a b/'; do
            printf '[options]\ngithub_proxy=%s\n' "$prefix" > "$TEST_ROOT/invalid.conf"
            if parse_args --config "$TEST_ROOT/invalid.conf" --non-interactive > "$TEST_ROOT/output" 2>&1; then
                fail "Invalid GitHub prefix was accepted: $prefix"
            fi
        done
        printf '[modules]\nbase=$%s\n' "(touch \"$TEST_ROOT/config-executed\")" > "$TEST_ROOT/invalid.conf"
        if "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --config "$TEST_ROOT/invalid.conf" --modules dotfiles --non-interactive > "$TEST_ROOT/output" 2>&1; then
            fail 'Executable config content was accepted'
        fi
        [[ ! -e "$TEST_ROOT/config-executed" ]] || fail 'Config content was executed'
        if "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --config "$TEST_ROOT/missing.conf" --non-interactive > "$TEST_ROOT/output" 2>&1; then
            fail 'Missing config was accepted'
        fi
        "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --config "$TEST_ROOT/missing.conf" --help > "$TEST_ROOT/output"
        "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --config "$TEST_ROOT/missing.conf" --list-modules > "$TEST_ROOT/output"
        "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --status --config "$TEST_ROOT/missing.conf" --help > "$TEST_ROOT/output"
        "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --list-modules --dry-run --config "$TEST_ROOT/missing.conf" > "$TEST_ROOT/output"
        if "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --status --dry-run </dev/null > "$TEST_ROOT/output" 2>&1; then
            fail 'Read-only modes were accepted together'
        fi
        [[ "$(cat "$TEST_ROOT/output")" == *'--status and --dry-run cannot be combined'* ]] || fail 'Read-only mode conflict diagnostic is missing'
        for mode in --status --dry-run; do
            output=$("$BASH_BIN" "$REPO_ROOT/bootstrap.sh" "$mode" --modules dotfiles --dotfiles zshrc </dev/null)
            [[ "$output" == *'.zshrc'* && "$output" != *'[y/N]'* ]] || fail "$mode did not report against non-TTY input"
        done
        if "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules dotfiles --non-interactive --unknown > "$TEST_ROOT/output" 2>&1; then
            fail 'Unknown option was accepted'
        fi
        if "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules unknown --non-interactive > "$TEST_ROOT/output" 2>&1; then
            fail 'Unknown module was accepted'
        fi
        if "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules starship --non-interactive > "$TEST_ROOT/output" 2>&1; then
            fail 'Removed Starship module was accepted'
        fi
        if "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules dotfiles --tools unknown --non-interactive > "$TEST_ROOT/output" 2>&1; then
            fail 'Unknown tool was accepted'
        fi
        if "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules dotfiles --conflict replace --non-interactive > "$TEST_ROOT/output" 2>&1; then
            fail 'Unknown conflict policy was accepted'
        fi
        if "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules > "$TEST_ROOT/output" 2>&1; then
            fail 'Missing option value was accepted'
        fi
        if "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --config > "$TEST_ROOT/output" 2>&1; then
            fail 'Missing config path was accepted'
        fi
        if parse_args --mirror-profile > "$TEST_ROOT/output" 2>&1 ||
            parse_args --mirror-profile unknown > "$TEST_ROOT/output" 2>&1; then
            fail 'Missing or invalid mirror profile was accepted'
        fi
        if "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --modules dotfiles < /dev/null > "$TEST_ROOT/output" 2>&1; then
            fail 'Non-interactive execution without --non-interactive was accepted'
        fi
        [[ ! -e "$HOME/.zshrc" && ! -e "$HOME/.gitconfig" ]] || fail 'Argument checks changed HOME'

        printf '[modules]\ndotfiles=true\nshell=false\n[tools]\njq=true\n' > "$config_file"
        parse_args --config "$config_file" --non-interactive
        assert_equal dotfiles "$MODULES" 'shell=false disables login shell changes'
        output=$("$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --config "$config_file" --non-interactive)
        [[ -f "$HOME/.zshrc" && ! -L "$HOME/.zshrc" && -f "$HOME/.gitconfig" && ! -L "$HOME/.gitconfig" ]] || fail 'Custom config did not copy selected dotfiles'
        [[ "$output" == *'  dotfiles:'* && "$output" == *'未启用 tools 模块'* && "$output" != *'  tools:'* ]] || fail 'Plan presents disabled optional tools as installation targets'
        ;;
    config)
        source "$REPO_ROOT/lib/common.sh"
        source "$REPO_ROOT/lib/config.sh"
        printf 'managed config\n' > "$TEST_ROOT/source"
        CONFLICT_POLICY=skip
        deploy_config "$TEST_ROOT/source" "$HOME/new/config"
        [[ -f "$HOME/new/config" && ! -L "$HOME/new/config" ]] || fail 'Fresh config is not a regular file'
        cmp -s "$TEST_ROOT/source" "$HOME/new/config" || fail 'Copied config differs from source'

        printf 'personal config\n' > "$HOME/existing"
        status=0
        deploy_config "$TEST_ROOT/source" "$HOME/existing" || status=$?
        assert_equal 2 "$status" 'Skip reports a conflict'
        [[ ! -L "$HOME/existing" ]] || fail 'Skip replaced a user file'
        assert_equal 'personal config' "$(cat "$HOME/existing")" 'Skip preserves contents'

        CONFLICT_POLICY=backup
        deploy_config "$TEST_ROOT/source" "$HOME/existing"
        shopt -s nullglob
        backups=("$HOME/existing.backup."*)
        assert_equal 1 "${#backups[@]}" 'One backup was created'
        assert_equal 'personal config' "$(cat "${backups[0]}")" 'Backup preserves contents'
        [[ -f "$HOME/existing" && ! -L "$HOME/existing" ]] || fail 'Backup did not deploy a regular file'

        mkdir -p "$HOME/directory"
        printf 'keep directory\n' > "$HOME/directory/file"
        deploy_config "$TEST_ROOT/source" "$HOME/directory"
        backups=("$HOME/directory.backup."*)
        assert_equal 1 "${#backups[@]}" 'Directory conflict was backed up'
        assert_equal 'keep directory' "$(cat "${backups[0]}/file")" 'Directory contents were preserved'

        ln -s "$TEST_ROOT/missing" "$HOME/dangling"
        CONFLICT_POLICY=skip
        status=0
        deploy_config "$TEST_ROOT/source" "$HOME/dangling" || status=$?
        assert_equal 2 "$status" 'Dangling symlink is treated as a conflict'
        assert_equal "$TEST_ROOT/missing" "$(readlink "$HOME/dangling")" 'Dangling symlink was preserved'

        startup="$HOME/startup/profile"
        ensure_startup_line "$startup" 'created=1' last startup
        printf 'created=1\n' > "$TEST_ROOT/expected"
        cmp -s "$TEST_ROOT/expected" "$startup" || fail 'Startup creation writes one terminated line'
        ensure_startup_line "$startup" 'first=1' first startup
        ensure_startup_line "$startup" 'last=1' last startup
        ensure_startup_line "$startup" 'last=1' last startup
        ensure_startup_line "$startup" 'created=0' first startup '(^|[[:space:];])created='
        printf 'first=1\ncreated=1\nlast=1\n' > "$TEST_ROOT/expected"
        cmp -s "$TEST_ROOT/expected" "$startup" || fail 'Startup insertion preserves order and duplicate detection'
        printf 'existing=1' > "$startup"
        ensure_startup_line "$startup" 'last=1' last startup
        printf 'existing=1\nlast=1\n' > "$TEST_ROOT/expected"
        cmp -s "$TEST_ROOT/expected" "$startup" || fail 'Appending separates an unterminated startup line'
        ln -s "$startup" "$HOME/startup/symlink"
        mkdir "$HOME/startup/directory"
        for destination in "$HOME/startup/symlink" "$HOME/dangling" "$HOME/startup/directory"; do
            status=0
            ensure_startup_line "$destination" 'do_not_add=1' first startup || status=$?
            assert_equal 2 "$status" 'Startup edits skip symlinks and non-regular destinations'
        done
        [[ -L "$HOME/startup/symlink" && -L "$HOME/dangling" && -d "$HOME/startup/directory" ]] || fail 'Startup conflict changed the destination type'
        cmp -s "$TEST_ROOT/expected" "$startup" || fail 'Startup edit followed a symlink'
        ;;
    idempotency)
        source "$REPO_ROOT/lib/common.sh"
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
        ;;
    packages)
        source "$REPO_ROOT/lib/common.sh"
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

        # sudo receives only the proxy variables owned by the Clash module.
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

        ROOT_DIR=$REPO_ROOT OS=linux ARCH=x86_64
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
        ;;
    homebrew)
        source "$REPO_ROOT/lib/common.sh"
        source "$REPO_ROOT/lib/packages.sh"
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
        ;;
    remote)
        source "$REPO_ROOT/lib/common.sh"
        GITHUB_PROXY=''
        GIT_TIMEOUT=37
        # Record and shorten the network timer; retain the one-second cleanup delay.
        sleep() {
            if [[ "$1" != 1 ]]; then
                printf '%s\n' "$1" > "$NETWORK_TEST_DIR/timer-seconds"
                command sleep "$NETWORK_TIMER_SECONDS" &
                printf '%s\n' "$!" > "$NETWORK_TEST_DIR/timer.pid"
                wait "$!"
            else
                command sleep "$@"
            fi
        }
        cat > "$TEST_ROOT/git-download-fixture.sh" <<'FIXTURE'
printf '%s\n' "$$" > "$NETWORK_TEST_DIR/command.pid"
printf '%s\n' "$PPID" > "$NETWORK_TEST_DIR/helper.pid"
printf '%s %s %s\n' "$GIT_TERMINAL_PROMPT" "$GIT_HTTP_LOW_SPEED_LIMIT" "$GIT_HTTP_LOW_SPEED_TIME" > "$NETWORK_TEST_DIR/env"
[[ "$NETWORK_SCENARIO" != timeout ]] || trap '' TERM
[[ "$NETWORK_SCENARIO" != timeout_success ]] || trap 'exit 0' TERM
sleep 30 &
printf '%s\n' "$!" > "$NETWORK_TEST_DIR/child.pid"
case "$NETWORK_SCENARIO" in
    success) sleep 0.1; exit 0 ;;
    failure) sleep 0.1; exit 7 ;;
    *) wait ;;
esac
FIXTURE
        for NETWORK_SCENARIO in success failure timeout timeout_success cancel; do
            export NETWORK_SCENARIO NETWORK_TEST_DIR="$TEST_ROOT/$NETWORK_SCENARIO" NETWORK_TIMER_SECONDS=30
            mkdir -p "$NETWORK_TEST_DIR"
            case "$NETWORK_SCENARIO" in timeout*) NETWORK_TIMER_SECONDS=0.2 ;; esac
            status=0
            if [[ "$NETWORK_SCENARIO" == cancel ]]; then
                run_git_download "$BASH_BIN" "$TEST_ROOT/git-download-fixture.sh" > "$NETWORK_TEST_DIR/output" 2>&1 &
                helper_pid=$!
                for attempt in 1 2 3 4 5 6 7 8 9 10; do
                    [[ ! -f "$NETWORK_TEST_DIR/child.pid" ]] || break
                    command sleep 0.05
                done
                kill -TERM "$(cat "$NETWORK_TEST_DIR/helper.pid")"
                wait "$helper_pid" || status=$?
            else
                run_git_download "$BASH_BIN" "$TEST_ROOT/git-download-fixture.sh" > "$NETWORK_TEST_DIR/output" 2>&1 || status=$?
            fi
            expected=1
            [[ "$NETWORK_SCENARIO" != success ]] || expected=0
            assert_equal "$expected" "$status" "Git download $NETWORK_SCENARIO status"
            assert_equal "$GIT_TIMEOUT" "$(cat "$NETWORK_TEST_DIR/timer-seconds")" 'Git helper uses the configured timer duration'
            case "$NETWORK_SCENARIO" in
                timeout*) [[ "$(cat "$NETWORK_TEST_DIR/output")" == *"Git download timed out after $GIT_TIMEOUT seconds"* ]] || fail 'Git timeout message omits the configured duration' ;;
            esac
            assert_equal '0 1 30' "$(cat "$NETWORK_TEST_DIR/env")" 'Git timeout settings reach child commands'
            for pid_file in "$NETWORK_TEST_DIR/"*.pid; do
                child_pid=$(cat "$pid_file")
                if kill -0 "$child_pid" 2>/dev/null; then
                    fail "Git download $NETWORK_SCENARIO left a process: $child_pid"
                fi
            done
        done
        unset -f sleep
        if command -v script >/dev/null 2>&1 && command -v zsh >/dev/null 2>&1; then
            cat > "$TEST_ROOT/git-tty.sh" <<'FIXTURE'
source "$1/lib/common.sh"
GIT_TIMEOUT=2
GITHUB_PROXY=''
[[ -t 0 ]] || exit 1
parent_trap=$(trap -p TTOU)
status=0
# Antidote uses read -d with heredoc input; Zsh touches the controlling terminal.
run_git_download zsh -f -c 'read -rd "" value <<< "fixture text" || :; kill -s TTOU $$; print -r -- "$value"' \
    > "$2/tty-result" 2> "$2/tty-errors" || status=$?
[[ "$(trap -p TTOU)" == "$parent_trap" ]] || status=1
printf '%s\n' "$status" > "$2/tty-status"
FIXTURE
            tty_platform=$(uname -s)
            case "$tty_platform" in
                Darwin)
                    script -q "$TEST_ROOT/tty-session.log" "$BASH_BIN" "$TEST_ROOT/git-tty.sh" "$REPO_ROOT" "$TEST_ROOT" < /dev/null > /dev/null 2>&1 || :
                    ;;
                Linux)
                    printf -v tty_command '%q ' "$BASH_BIN" "$TEST_ROOT/git-tty.sh" "$REPO_ROOT" "$TEST_ROOT"
                    SHELL="$BASH_BIN" script -q -c "$tty_command" "$TEST_ROOT/tty-session.log" < /dev/null > /dev/null 2>&1 || :
                    ;;
                *) printf 'SKIP: real TTY check supports macOS and Linux script\n' ;;
            esac
            case "$tty_platform" in
                Darwin|Linux)
                    assert_equal 0 "$(cat "$TEST_ROOT/tty-status")" 'Background Zsh must not stop on terminal access'
                    assert_equal 'fixture text' "$(cat "$TEST_ROOT/tty-result")" 'Child Zsh reads heredoc input and inherits ignored SIGTTOU'
                    ;;
            esac
        else
            printf 'SKIP: real TTY check requires script and zsh\n'
        fi
        export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=devboom.fixture GIT_CONFIG_VALUE_0=preserved
        GITHUB_PROXY=https://proxy.example/
        cat > "$TEST_ROOT/git-rewrite-fixture.sh" <<'FIXTURE'
printf '%s\n' "$GIT_CONFIG_COUNT" > "$1/git-config-count"
git config --get devboom.fixture > "$1/git-config-existing"
git ls-remote --get-url https://github.com/example/repo.git > "$1/git-url"
FIXTURE
        run_git_download "$BASH_BIN" "$TEST_ROOT/git-rewrite-fixture.sh" "$TEST_ROOT"
        assert_equal 2 "$(cat "$TEST_ROOT/git-config-count")" 'Git prefix appends one runtime config entry'
        assert_equal preserved "$(cat "$TEST_ROOT/git-config-existing")" 'Child Git retains the existing runtime config'
        assert_equal 'https://proxy.example/https://github.com/example/repo.git' "$(cat "$TEST_ROOT/git-url")" 'Nested Git commands inherit the URL rewrite without network access'
        assert_equal '1|devboom.fixture|preserved' "$GIT_CONFIG_COUNT|$GIT_CONFIG_KEY_0|$GIT_CONFIG_VALUE_0" 'Git helper preserves the parent runtime config'
        [[ -z "${GIT_CONFIG_KEY_1-}" && -z "${GIT_CONFIG_VALUE_1-}" && ! -e "$HOME/.gitconfig" ]] || fail 'Git prefix leaked to the parent or a config file'
        GIT_CONFIG_KEY_0=url.https://other.example/https://github.com/.insteadOf
        GIT_CONFIG_VALUE_0=https://github.com/
        status=0
        run_git_download touch "$TEST_ROOT/conflicting-rewrite-executed" > "$TEST_ROOT/git-conflict.log" 2>&1 || status=$?
        assert_equal 1 "$status" 'A competing Git rewrite is reported as a failure'
        [[ ! -e "$TEST_ROOT/conflicting-rewrite-executed" ]] || fail 'Git helper executed a command with the wrong download prefix'
        GIT_CONFIG_KEY_0=devboom.fixture
        GIT_CONFIG_VALUE_0=preserved
        GITHUB_PROXY=''
        run_git_download git ls-remote --get-url https://github.com/example/repo.git > "$TEST_ROOT/git-url"
        assert_equal 'https://github.com/example/repo.git' "$(cat "$TEST_ROOT/git-url")" 'An empty prefix keeps Git downloads direct'
        unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0
        have() { [[ "$1" == curl ]]; }
        curl() { printf '%s\n' "$*" > "$TEST_ROOT/downloader.args"; return 28; }
        status=0
        download_file https://example.invalid/installer.sh "$TEST_ROOT/installer" || status=$?
        assert_equal 1 "$status" 'Curl timeout is reported as a failure'
        args=$(cat "$TEST_ROOT/downloader.args")
        [[ " $args " == *' --connect-timeout 15 '* && " $args " == *' --max-time 300 '* &&
            " $args " == *' --speed-limit 1 '* && " $args " == *' --speed-time 60 '* &&
            " $args " == *' --retry 2 '* && " $args " == *' --retry-max-time 300 '* ]] || fail 'Curl download limits are missing'
        curl() { printf '%s\n' "$*" > "$TEST_ROOT/downloader.args"; }
        download_file https://example.invalid/release.tar.gz "$TEST_ROOT/release" 1800
        args=$(cat "$TEST_ROOT/downloader.args")
        [[ " $args " == *' --max-time 1800 '* && " $args " == *' --retry-max-time 300 '* &&
            " $args " == *' --speed-limit 1 '* && " $args " == *' --speed-time 60 '* ]] || fail 'Release downloads must allow slow progress while bounding stalls and retries'
        have() { [[ "$1" == wget ]]; }
        wget() { printf '%s\n' "$*" > "$TEST_ROOT/downloader.args"; return 4; }
        status=0
        download_file https://example.invalid/installer.sh "$TEST_ROOT/installer" || status=$?
        assert_equal 1 "$status" 'Wget network failure is reported as a failure'
        args=$(cat "$TEST_ROOT/downloader.args")
        [[ " $args " == *' -T 30 '* && " $args " == *' -t 3 '* ]] || fail 'Wget download limits are missing'
        wget() { printf '%s\n' "$*" > "$TEST_ROOT/downloader.args"; }
        for downloader in curl wget; do
            have() { [[ "$1" == "$downloader" ]]; }
            GITHUB_PROXY=https://proxy.example/
            for url in https://github.com/example/repo/releases/archive.tar.gz \
                https://raw.githubusercontent.com/example/repo/main/install.sh \
                https://astral.sh/uv/install.sh https://github.com.example.invalid/file \
                https://proxy.example/https://github.com/example/repo/archive.tar.gz; do
                case "$url" in
                    https://github.com/*|https://raw.githubusercontent.com/*) expected="$GITHUB_PROXY$url" ;;
                    *) expected=$url ;;
                esac
                output=$(download_file "$url" "$TEST_ROOT/download")
                args=$(cat "$TEST_ROOT/downloader.args")
                [[ "$args" == *" $expected" ]] || fail "$downloader routed the wrong URL: $url"
                if [[ "$expected" != "$url" ]]; then
                    [[ "$output" == *"$url"* && "$output" == *"$expected"* ]] || fail 'Download log omits the official or actual URL'
                fi
            done
            GITHUB_PROXY=''
            download_file https://github.com/example/repo/archive.tar.gz "$TEST_ROOT/download"
            args=$(cat "$TEST_ROOT/downloader.args")
            [[ "$args" == *' https://github.com/example/repo/archive.tar.gz' ]] || fail "$downloader ignored the direct-download setting"
        done
        have() { [[ "$1" == curl ]]; }
        curl() { printf '%s\n' "$*" >> "$TEST_ROOT/failed-download.args"; return 28; }
        GITHUB_PROXY=https://proxy.example/
        status=0
        download_file https://github.com/example/repo/archive.tar.gz "$TEST_ROOT/download" || status=$?
        assert_equal 1 "$status" 'A proxy download failure remains a failure'
        args=$(cat "$TEST_ROOT/failed-download.args")
        [[ "$args" != *$'\n'* && "$args" == *' https://proxy.example/https://github.com/example/repo/archive.tar.gz' ]] || fail 'A failed proxy request retried outside the configured prefix'
        GITHUB_PROXY=''
        download_file() { touch "$TEST_ROOT/download-called"; fail 'Unauthorized installer download'; }
        INTERACTIVE=0
        ALLOW_REMOTE=0
        status=0
        run_remote_installer example https://example.invalid/installer.sh || status=$?
        assert_equal 2 "$status" 'Unauthorized non-interactive installer is skipped'
        [[ ! -e "$TEST_ROOT/download-called" && ! -e "$XDG_CACHE_HOME" ]] || fail 'Skipped installer created files'
        ;;
    fzf)
        source "$REPO_ROOT/lib/common.sh"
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
        ;;
    shell)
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
        ;;
    shell_login)
        source "$REPO_ROOT/lib/common.sh"
        source "$REPO_ROOT/lib/packages.sh"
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
        ;;
    clash)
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
    record_result ready Clash 'fixture proxy ready'
}
MODULE
        cat > "$ROOT_DIR/modules/base.sh" <<'MODULE'
module_base() {
    printf 'base\n' >> "$TEST_ROOT/modules.log"
    if [[ "$OS" == linux ]]; then
        assert_equal 1 "$CLASH_PROXY_ACTIVE" 'Later modules see the active Clash state'
        assert_equal http://fixture-proxy "$("$BASH_BIN" -c 'printf "%s" "$http_proxy"')" 'Child commands inherit the activated proxy'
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
        for scenario in success failed denied downstream_failed macos; do
            fixture_os=linux clash_status=0 tools_status=0
            case "$scenario" in
                failed) clash_status=1 ;;
                denied) clash_status=2 ;;
                downstream_failed) tools_status=1 ;;
                macos) fixture_os=macos ;;
            esac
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
                    else
                        assert_equal 0 "$status" 'Ready Linux Clash or skipped macOS Clash permits later modules'
                    fi
                    ;;
            esac
        done

        ROOT_DIR=$REPO_ROOT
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
        ;;
    inspect)
        export XDG_CONFIG_HOME="$TEST_ROOT/config" XDG_DATA_HOME="$TEST_ROOT/data" XDG_CACHE_HOME="$TEST_ROOT/cache"
        export INSPECT_MUTATIONS="$TEST_ROOT/mutations" INSPECT_OS=Darwin INSPECT_UID=4242
        export OS_RELEASE_FILE="$TEST_ROOT/os-release" SHELLS_FILE="$TEST_ROOT/shells"
        printf 'ID=debian\n' > "$OS_RELEASE_FILE"
        printf '/bin/bash\n' > "$SHELLS_FILE"
        unset container

        for tool in awk cat chmod cmp cp date dirname find grep head ln mkdir mktemp mv readlink rm sed sort stat tail tr wc; do
            tool_path=$(command -v "$tool") || fail "Missing fixture dependency: $tool"
            ln -s "$tool_path" "$TEST_ROOT/bin/$tool"
        done
        cat > "$TEST_ROOT/bin/uname" <<'SH'
#!/bin/sh
case "$1" in
    -s) printf '%s\n' "$INSPECT_OS" ;;
    -m) printf 'x86_64\n' ;;
    *) exit 1 ;;
esac
SH
        cat > "$TEST_ROOT/bin/id" <<'SH'
#!/bin/sh
case "$1" in
    -u) printf '%s\n' "$INSPECT_UID" ;;
    -un) printf 'fixture\n' ;;
    *) exit 1 ;;
esac
SH
        cat > "$TEST_ROOT/bin/getent" <<'SH'
#!/bin/sh
printf 'fixture:x:%s:0::%s:/bin/bash\n' "$INSPECT_UID" "$HOME"
SH
        printf '#!/bin/sh\nprintf "UserShell: /bin/bash\\n"\n' > "$TEST_ROOT/bin/dscl"
        printf '#!/bin/sh\nexit 1\n' > "$TEST_ROOT/bin/systemd-detect-virt"
        printf '#!/bin/sh\nexit 0\n' > "$TEST_ROOT/bin/zsh"
        cat > "$TEST_ROOT/bin/git" <<'SH'
#!/bin/sh
if [ "$#" -ge 4 ] && [ "$1" = -C ] && [ "$3" = rev-parse ]; then
    exec cat "$2/.fixture-head"
fi
printf 'git %s\n' "$*" >> "$INSPECT_MUTATIONS"
exit 99
SH
        cat > "$TEST_ROOT/blocked-command" <<'SH'
#!/bin/sh
printf '%s %s\n' "${0##*/}" "$*" >> "$INSPECT_MUTATIONS"
exit 99
SH
        chmod +x "$TEST_ROOT/blocked-command" "$TEST_ROOT/bin/uname" "$TEST_ROOT/bin/id" \
            "$TEST_ROOT/bin/getent" "$TEST_ROOT/bin/dscl" "$TEST_ROOT/bin/systemd-detect-virt" \
            "$TEST_ROOT/bin/zsh" "$TEST_ROOT/bin/git"
        for tool in sudo apt-get dnf yum pacman zypper apk brew curl wget chsh clashctl; do
            ln -s "$TEST_ROOT/blocked-command" "$TEST_ROOT/bin/$tool"
        done
        export PATH="$TEST_ROOT/bin"
        report="$TEST_ROOT/inspect.log"

        run_inspect_fixture() {
            "$BASH_BIN" "$REPO_ROOT/bootstrap.sh" "$@" </dev/null > "$report" 2>&1 || {
                cat "$report" >&2
                fail "Bootstrap fixture failed: $*"
            }
        }

        expect_report_line() {
            local tag=$1 marker=$2 line
            while IFS= read -r line; do
                if [[ "$line" == *"$tag"*"$marker"* ]]; then return 0; fi
            done < "$report"
            cat "$report" >&2
            fail "Expected $tag followed by $marker"
        }

        for mode in --status --dry-run; do
            run_inspect_fixture "$mode" --modules all --tools all --allow-remote --mirror-profile cn
            [[ ! -e "$INSPECT_MUTATIONS" ]] || { cat "$INSPECT_MUTATIONS" >&2; fail "$mode executed a blocked command"; }
            [[ -z "$(find "$HOME" -mindepth 1 -print)" && ! -e "$XDG_CONFIG_HOME" &&
                ! -e "$XDG_DATA_HOME" && ! -e "$XDG_CACHE_HOME" ]] || fail "$mode created state"
            if grep -Fq '[y/N]' "$report"; then fail "$mode prompted for input"; fi
        done

        data_dir="$XDG_DATA_HOME/oh-my-devboom"
        mkdir -p "$data_dir/antidote/functions" "$data_dir/powerlevel10k/config" "$data_dir/gitstatus"
        : > "$data_dir/antidote/antidote.zsh"
        : > "$data_dir/antidote/functions/antidote-load"
        : > "$data_dir/powerlevel10k/powerlevel10k.zsh-theme"
        : > "$data_dir/powerlevel10k/config/p10k-lean.zsh"
        : > "$data_dir/gitstatus/gitstatusd-darwin-x86_64"
        printf '1111111111111111111111111111111111111111\n' > "$data_dir/antidote/.fixture-head"
        cp "$data_dir/antidote/.fixture-head" "$data_dir/powerlevel10k/.fixture-head"
        printf 'personal rc\n' > "$HOME/.zshrc"
        printf 'personal env\n' > "$HOME/.zshenv"
        cp "$REPO_ROOT/config/git/gitconfig" "$HOME/.gitconfig"
        printf '#!/bin/sh\nexit 0\n' > "$TEST_ROOT/bin/uv"
        chmod +x "$TEST_ROOT/bin/uv"
        inspection_config="$TEST_ROOT/custom inspect.conf"
        printf '[modules]\nbase=true\n[tools]\ntree=true\n[options]\nmirror_profile=direct\n' > "$inspection_config"
        run_inspect_fixture --status --modules clash,antidote,powerlevel10k,tools,dotfiles \
            --tools nvtop,jq,uv --dotfiles zshrc,zshenv,git,uv --mirror-profile cn --config "$inspection_config"
        expect_report_line '配置' "$inspection_config"
        expect_report_line 'mirror_profile' cn
        expect_report_line '[不适用]' Clash
        expect_report_line '[不适用]' nvtop
        expect_report_line '[未安装]' jq
        expect_report_line '[未安装]' uv.toml
        expect_report_line '[已就绪]' .gitconfig
        expect_report_line '[有差异]' .zshrc
        expect_report_line '[有差异]' .zshenv
        expect_report_line '[有差异]' "$data_dir/antidote"
        expect_report_line '[有差异]' "$data_dir/powerlevel10k"
        expect_report_line '[有差异]' gitstatusd-darwin-x86_64
        expect_report_line '总计' '不适用'
        if grep -Eq '\[(未安装|已就绪|不适用|有差异)\][[:space:]]+tree([[:space:]：:]|$)' "$report"; then
            fail 'Status ignored the CLI tool override'
        fi
        run_inspect_fixture --status --config "$inspection_config"
        expect_report_line '[已就绪]' "$TEST_ROOT/bin/git"
        expect_report_line '[未安装]' vim
        source "$REPO_ROOT/lib/common.sh"
        read_pin ANTIDOTE_COMMIT "$REPO_ROOT/config/pins.env" > "$data_dir/antidote/.fixture-head"
        read_pin POWERLEVEL10K_COMMIT "$REPO_ROOT/config/pins.env" > "$data_dir/powerlevel10k/.fixture-head"
        run_inspect_fixture --status --modules antidote,powerlevel10k
        expect_report_line '[已就绪]' "$data_dir/antidote"
        expect_report_line '[已就绪]' "$data_dir/powerlevel10k"

        run_inspect_fixture --dry-run --modules dotfiles --dotfiles zshrc --conflict skip
        expect_report_line '[将跳过]' .zshrc
        run_inspect_fixture --dry-run --modules dotfiles --dotfiles zshrc --conflict backup
        expect_report_line '[将备份并部署]' .zshrc
        mv "$HOME/.zshrc" "$TEST_ROOT/personal-zsh"
        rm "$HOME/.zshenv"
        mkdir -p "$XDG_CONFIG_HOME/uv"
        for destination in "$HOME/.zshrc" "$HOME/.zshenv" "$XDG_CONFIG_HOME/uv/uv.toml"; do
            ln -s "$TEST_ROOT/personal-zsh" "$destination"
        done
        run_inspect_fixture --dry-run --modules dotfiles --dotfiles zshrc,zshenv,uv --mirror-profile cn --conflict backup
        expect_report_line '[将迁移软链]' .zshrc
        expect_report_line '[将跳过]' .zshenv
        expect_report_line '[将跳过]' uv.toml
        [[ -L "$HOME/.zshrc" && -L "$HOME/.zshenv" && -L "$XDG_CONFIG_HOME/uv/uv.toml" ]] ||
            fail 'Dry run changed a configuration symlink'
        assert_equal 'personal rc' "$(cat "$TEST_ROOT/personal-zsh")" 'Dry run preserved the symlink target'

        INSPECT_OS=Linux
        printf 'ID=debian\nprintf executed > "$HOME/os-release-executed"\n' > "$OS_RELEASE_FILE"
        run_inspect_fixture --status --modules base
        [[ ! -e "$HOME/os-release-executed" ]] || fail 'Status executed operating system release data'
        printf 'ID=debian\n' > "$OS_RELEASE_FILE"
        run_inspect_fixture --dry-run --modules dotfiles,base,clash --dotfiles git --config "$inspection_config"
        expect_report_line '[将阻止]' config_file
        expect_report_line '[将跳过]' 'Clash 未就绪时后续模块不会执行'
        if grep -Fq '[将安装]' "$report"; then fail 'Blocked Clash allowed downstream installation'; fi

        rm "$TEST_ROOT/bin/uv" "$TEST_ROOT/bin/brew"
        run_inspect_fixture --dry-run --modules tools --tools uv --non-interactive
        expect_report_line '[将跳过]' uv
        run_inspect_fixture --dry-run --modules tools --tools uv
        expect_report_line '[需确认]' uv
        run_inspect_fixture --dry-run --modules tools --tools uv --allow-remote --non-interactive
        expect_report_line '[将安装]' uv
        rm "$XDG_CONFIG_HOME/uv/uv.toml"
        run_inspect_fixture --dry-run --modules tools,dotfiles --tools huggingface-hub --dotfiles uv,huggingface-hub \
            --allow-remote --non-interactive --mirror-profile cn
        expect_report_line '[将安装]' 'TUNA PyPI 和 npmmirror Python'
        expect_report_line '[将部署]' uv.toml
        expect_report_line '[将部署]' huggingface-hub.zsh

        mkdir -p "$XDG_DATA_HOME/clashctl/bin"
        printf '#!/bin/sh\nprintf "mikefarah yq v4.0.0\\n"\n' > "$XDG_DATA_HOME/clashctl/bin/yq"
        chmod +x "$XDG_DATA_HOME/clashctl/bin/yq"
        run_inspect_fixture --dry-run --modules tools --tools yq --non-interactive
        expect_report_line '[复用]' '无需下载'
        run_inspect_fixture --status --modules tools --tools yq
        expect_report_line '[未安装]' '可复用 Clash'
        rm -r "$XDG_DATA_HOME/clashctl"

        for tool in tar sha256sum; do
            printf '#!/bin/sh\nexit 99\n' > "$TEST_ROOT/bin/$tool"
            chmod +x "$TEST_ROOT/bin/$tool"
        done
        run_inspect_fixture --dry-run --modules tools --tools gh,eza --non-interactive
        expect_report_line '[将安装]' 'apt-get 软件包 gh'
        expect_report_line '[将安装]' 'apt-get 软件包 eza'
        expect_report_line '[将跳过]' 'gh 备用发布包'
        expect_report_line '[将跳过]' 'eza 备用发布包'
        run_inspect_fixture --dry-run --modules base --non-interactive
        expect_report_line '[将安装]' '（非交互模式需免密 sudo）'
        rm "$TEST_ROOT/bin/sudo"
        run_inspect_fixture --dry-run --modules base --non-interactive
        expect_report_line '[将跳过]' '当前用户不是 root，且没有 sudo'
        ln -s "$TEST_ROOT/blocked-command" "$TEST_ROOT/bin/sudo"

        run_inspect_fixture --dry-run --modules tools,dotfiles --tools fzf --dotfiles fzf --non-interactive
        expect_report_line '[将安装]' fzf
        expect_report_line '[将部署]' fzf.zsh
        run_inspect_fixture --dry-run --modules tools --tools fzf
        expect_report_line '[警告]' dotfiles
        run_inspect_fixture --dry-run --modules antidote,powerlevel10k
        expect_report_line '[警告]' dotfiles
        run_inspect_fixture --dry-run --modules dotfiles --dotfiles fzf
        expect_report_line '[警告]' init.zsh

        # shellcheck source=/dev/null
        source "$REPO_ROOT/bootstrap.sh"
        (
            find_usable_zsh() { return 1; }
            parse_args --modules shell
            print_install_plan "$AVAILABLE_MODULES"
        ) > "$report" 2>&1
        expect_report_line '[警告]' Zsh

        rm "$TEST_ROOT/bin/chsh"
        printf '[modules]\nshell=true\n[options]\nshell_ssh_fallback=true\n' > "$inspection_config"
        printf '%s\n' "$TEST_ROOT/bin/zsh" >> "$SHELLS_FILE"
        : > "$HOME/.bash_login"
        : > "$HOME/.profile"
        run_inspect_fixture --dry-run --config "$inspection_config"
        expect_report_line '[将部署]' ssh-login.bash
        expect_report_line '[将部署]' "$HOME/.bash_login"
        [[ ! -s "$HOME/.bash_login" && ! -e "$XDG_CONFIG_HOME/oh-my-devboom/ssh-login.bash" ]] ||
            fail 'Dry run wrote the SSH login fallback'
        ln -s "$HOME/.profile" "$HOME/.bash_profile"
        run_inspect_fixture --dry-run --config "$inspection_config"
        expect_report_line '[将跳过]' "$HOME/.bash_profile"

        for tool in make gcc getconf; do
            printf '#!/bin/sh\nexit 0\n' > "$TEST_ROOT/bin/$tool"
            chmod +x "$TEST_ROOT/bin/$tool"
        done
        printf '[modules]\nhomebrew=true\n[options]\nhomebrew_user_prefix=true\nallow_remote=true\n' > "$inspection_config"
        (
            # This fixture represents a Linux host even when the test itself runs in a container.
            detect_system() {
                OS=linux DISTRO=debian ARCH=x86_64 USER_ID=4242 HAS_SUDO=1 IN_CONTAINER=0 PACKAGE_MANAGER=apt-get
            }
            main --dry-run --config "$inspection_config"
        ) </dev/null > "$report" 2>&1
        expect_report_line '[将安装]' "$HOME/.linuxbrew"
        [[ ! -e "$HOME/.linuxbrew" && ! -e "$INSPECT_MUTATIONS" ]] || fail 'Dry run changed state or executed a blocked command'

        # The following are real dotfiles-only deployments, with a harmless brew shellenv.
        printf '#!/bin/sh\nexit 0\n' > "$TEST_ROOT/bin/brew"
        chmod +x "$TEST_ROOT/bin/brew"
        rm "$HOME/.zshrc" "$HOME/.zshenv"
        cp "$data_dir/gitstatus/gitstatusd-darwin-x86_64" "$data_dir/gitstatus/gitstatusd-linux-x86_64"
        chmod +x "$data_dir/gitstatus/gitstatusd-linux-x86_64"
        printf 'personal plugins\n' > "$HOME/.zsh_plugins.txt"
        printf 'personal prompt\n' > "$HOME/.p10k.zsh"
        for selection in default all; do
            if [[ "$selection" == default ]]; then
                run_inspect_fixture --modules dotfiles --non-interactive
            else
                run_inspect_fixture --modules dotfiles --dotfiles all --non-interactive
            fi
            expect_report_line '[完成]' 配置部署
            if grep -Fq '[跳过]' "$report"; then fail 'All dotfiles reported implicit unavailable tools'; fi
        done

        run_inspect_fixture --modules dotfiles --dotfiles uv --non-interactive
        expect_report_line '[跳过]' '未找到 uv 命令'
        expect_report_line '[跳过]' 配置部署
        printf '#!/bin/sh\nexit 0\n' > "$TEST_ROOT/bin/uv"
        chmod +x "$TEST_ROOT/bin/uv"
        run_inspect_fixture --modules dotfiles --dotfiles uv --non-interactive
        expect_report_line '[跳过]' '当前 mirror_profile 为 direct'
        expect_report_line '[跳过]' 配置部署

        printf '#!/bin/sh\nexit 0\n' > "$TEST_ROOT/bin/fzf"
        chmod +x "$TEST_ROOT/bin/fzf"
        run_inspect_fixture --modules dotfiles --dotfiles fzf --non-interactive
        expect_report_line '[跳过]' '未找到 fzf Zsh 集成脚本'
        expect_report_line '[跳过]' 配置部署
        run_inspect_fixture --modules dotfiles --dotfiles fd --non-interactive
        expect_report_line '[跳过]' '未找到 fd 或 fdfind 命令'
        expect_report_line '[跳过]' 配置部署
        printf '#!/bin/sh\nexit 0\n' > "$TEST_ROOT/bin/fd"
        chmod +x "$TEST_ROOT/bin/fd"
        run_inspect_fixture --modules dotfiles --dotfiles fd --non-interactive
        expect_report_line '[已就绪]' '系统已直接提供 fd 命令'
        expect_report_line '[完成]' 配置部署

        run_inspect_fixture --modules dotfiles --dotfiles homebrew --non-interactive
        expect_report_line '[完成]' 配置部署
        [[ ! -e "$XDG_CONFIG_HOME/homebrew/brew.env" ]] || fail 'Direct Homebrew created mirror configuration'
        run_inspect_fixture --modules dotfiles --dotfiles antidote,powerlevel10k --non-interactive
        expect_report_line '[完成]' 配置部署
        assert_equal 'personal plugins' "$(cat "$HOME/.zsh_plugins.txt")" 'Explicit Antidote preserved the plugin list'
        assert_equal 'personal prompt' "$(cat "$HOME/.p10k.zsh")" 'Explicit Powerlevel10k preserved the personal preset'

        grep -Fq "git ls-files -z '*.sh' 'config/shell/ssh-login.bash' | xargs -0 -n 1 /bin/bash -n" \
            "$REPO_ROOT/.github/workflows/check.yml" || fail 'Bash syntax CI omits the SSH login hook'
        grep -Fq "git ls-files -z '*.sh' 'config/shell/ssh-login.bash' | xargs -0 shellcheck --severity=warning" \
            "$REPO_ROOT/.github/workflows/check.yml" || fail 'ShellCheck CI omits the SSH login hook'
        ;;
    pins)
        ROOT_DIR=$REPO_ROOT
        source "$REPO_ROOT/lib/common.sh"
        pins="$REPO_ROOT/config/pins.env"
        awk -F= '
            /^#/ || /^$/ { next }
            !/^[A-Z0-9_]+=[A-Za-z0-9._-]+$/ || seen[$1]++ { exit 1 }
            { count++ }
            END { if (count != 29) exit 1 }
        ' "$pins" || fail 'pins.env must contain 29 unique KEY=VALUE assignments'
        while read -r key; do
            value=$(read_pin "$key") || fail "Missing or invalid pin: $key"
            case "$key" in
                *_VERSION) [[ "$value" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Invalid version: $key" ;;
                *_COMMIT) [[ "$value" =~ ^[0-9a-f]{40}$ ]] || fail "Invalid commit: $key" ;;
                *_SHA256*) [[ "$value" =~ ^[0-9a-f]{64}$ ]] || fail "Invalid digest: $key" ;;
            esac
        done <<'PINS'
ANTIDOTE_VERSION
ANTIDOTE_COMMIT
POWERLEVEL10K_COMMIT
GITSTATUS_VERSION
GITSTATUS_SHA256_LINUX_X86_64
GITSTATUS_SHA256_LINUX_AARCH64
GITSTATUS_SHA256_MACOS_X86_64
GITSTATUS_SHA256_MACOS_AARCH64
ZELLIJ_VERSION
ZELLIJ_SHA256_LINUX_X86_64
ZELLIJ_SHA256_LINUX_AARCH64
ZELLIJ_SHA256_MACOS_X86_64
ZELLIJ_SHA256_MACOS_AARCH64
GH_VERSION
GH_SHA256_LINUX_X86_64
GH_SHA256_LINUX_AARCH64
EZA_VERSION
EZA_SHA256_LINUX_X86_64
EZA_SHA256_LINUX_AARCH64
CLASHCTL_COMMIT
CLASHCTL_ARCHIVE_SHA256
MIHOMO_VERSION
MIHOMO_SHA256_LINUX_X86_64
MIHOMO_SHA256_LINUX_AARCH64
YQ_VERSION
YQ_SHA256_LINUX_X86_64
YQ_SHA256_LINUX_AARCH64
YQ_SHA256_MACOS_X86_64
YQ_SHA256_MACOS_AARCH64
PINS
        fixture="$TEST_ROOT/invalid.env"
        if read_pin SAMPLE "$fixture"; then fail 'read_pin accepted a missing file'; fi
        for assignment in 'OTHER=v1.2.3' $'SAMPLE=v1.2.3\nSAMPLE=v1.2.3' 'SAMPLE=' \
            'SAMPLE=v1.2.3 ' ' SAMPLE=v1.2.3' 'SAMPLE=v1.2.3;exit' "SAMPLE=\$(touch \"$TEST_ROOT/executed\")"; do
            printf '%s\n' "$assignment" > "$fixture"
            if read_pin SAMPLE "$fixture"; then fail "read_pin accepted invalid data: $assignment"; fi
        done
        [[ ! -e "$TEST_ROOT/executed" ]] || fail 'read_pin executed command substitution'
        printf 'SAMPLE=v2.0.0\n' > "$TEST_ROOT/update.env"
        printf 'SAMPLE=v1.2.3\000garbage\n' > "$fixture"
        if read_pin SAMPLE "$fixture"; then fail 'read_pin accepted a NUL byte'; fi
        if apply_pin_updates "$fixture" "$TEST_ROOT/update.env" "$TEST_ROOT/replacement.env"; then
            fail 'apply_pin_updates accepted a NUL byte'
        fi
        for assignment in 'OTHER=v1.2.3' $'SAMPLE=v1.2.3\nSAMPLE=v1.2.3' $'SAMPLE=v1.2.3\nOTHER=bad value'; do
            printf '%s\n' "$assignment" > "$fixture"
            if apply_pin_updates "$fixture" "$TEST_ROOT/update.env" "$TEST_ROOT/replacement.env"; then
                fail "apply_pin_updates accepted invalid data: $assignment"
            fi
        done
        if grep -En '^    local (version|theme_commit|gitstatus_version|antidote_version|antidote_commit|commit|archive_sha256|mihomo_version|yq_version|gh_release|eza_release)=' \
            "$REPO_ROOT"/modules/*.sh "$REPO_ROOT/lib/tool_releases.sh"; then
            fail 'Hardcoded pins remain in the installer'
        fi

        export PIN_FIXTURE="$TEST_ROOT/upstream" PIN_REPO="$TEST_ROOT/repo"
        PIN_REAL_GIT=$(command -v git)
        export PIN_REAL_GIT
        mkdir -p "$PIN_REPO/config/zsh" "$PIN_REPO/lib" "$PIN_REPO/scripts"
        PIN_REPO=$(cd "$PIN_REPO" && pwd)
        cp "$pins" "$PIN_REPO/config/pins.env"
        cp "$REPO_ROOT/config/zsh/zsh_plugins.txt" "$PIN_REPO/config/zsh/"
        cp "$REPO_ROOT/lib/common.sh" "$REPO_ROOT/lib/output.sh" "$PIN_REPO/lib/"
        update_script="$PIN_REPO/scripts/update-pins.sh"
        cp "$REPO_ROOT/scripts/update-pins.sh" "$update_script"
        "$PIN_REAL_GIT" init -q "$PIN_REPO"
        "$PIN_REAL_GIT" -C "$PIN_REPO" add .
        "$PIN_REAL_GIT" -C "$PIN_REPO" -c user.name=Fixture -c user.email=fixture@example.invalid \
            -c commit.gpgsign=false commit -qm fixture
        cat > "$TEST_ROOT/bin/git" <<'GIT'
#!/bin/sh
set -eu
if [ "$1" = -C ] && [ "$2" = "$PIN_REPO" ] && [ "$3" = status ]; then
    exec "$PIN_REAL_GIT" "$@"
fi
while [ "$1" = -c ]; do shift 2; done
if [ "$1" = ls-remote ] && [ "$2" = --exit-code ]; then
    case "$3" in
        https://github.com/*.git)
            printf '%s\t%s\n' ffffffffffffffffffffffffffffffffffffffff "$4"
            exit 0
            ;;
    esac
fi
printf 'Unexpected git arguments: %s\n' "$*" >&2
exit 99
GIT
        cat > "$TEST_ROOT/bin/curl" <<'CURL'
#!/bin/sh
set -eu
while [ "$1" != --output ]; do shift; done
case "$3" in https://*) ;; *) exit 99 ;; esac
printf '%s\n' "$3" >> "$PIN_FIXTURE/curl.log"
fixture="$PIN_FIXTURE/${3#https://}"
if [ "$2" = - ]; then cat "$fixture"; else cp "$fixture" "$2"; fi
CURL
        chmod +x "$TEST_ROOT/bin/git" "$TEST_ROOT/bin/curl"
        release_fixture() {
            local repo=$1 endpoint=$2 tag=$3 assets=${4:-} dir="$PIN_FIXTURE/api.github.com/repos/$1/releases"
            mkdir -p "$dir/$(dirname "$endpoint")"
            printf '{"tag_name":"%s","draft":false,"prerelease":false,"assets":[%s]}\n' \
                "$tag" "$assets" > "$dir/$endpoint"
        }
        release_fixture zellij-org/zellij latest "$(read_pin ZELLIJ_VERSION)"
        for repo in romkatv/gitstatus mattmc3/antidote cli/cli eza-community/eza MetaCubeX/mihomo mikefarah/yq; do
            release_fixture "$repo" latest v99.99.99
        done
        fixture_pins="$PIN_REPO/config/pins.env"
        printf '\n# existing local edit\n' >> "$fixture_pins"
        cp "$fixture_pins" "$TEST_ROOT/dirty-pins"
        output=$("$BASH_BIN" "$update_script" check all) || fail "check all failed on a dirty tree: $output"
        expected_rows=$(LC_ALL=C sort <<'REPOSITORIES'
zellij-org/zellij 相同
romkatv/powerlevel10k 不同
romkatv/gitstatus 不同
mattmc3/antidote 不同
cli/cli 不同
eza-community/eza 不同
nelvko/clashctl 不同
MetaCubeX/mihomo 不同
mikefarah/yq 不同
getantidote/use-omz 不同
ohmyzsh/ohmyzsh 不同
zsh-users/zsh-completions 不同
zsh-users/zsh-autosuggestions 不同
zsh-users/zsh-syntax-highlighting 不同
REPOSITORIES
)
        actual_rows=$(printf '%s\n' "$output" | awk '$1 ~ /^[[:alnum:]_.-]+\/[[:alnum:]_.-]+$/ { print $1, $NF }' | LC_ALL=C sort)
        assert_equal "$expected_rows" "$actual_rows" 'check all reports all 14 upstream statuses'
        cmp -s "$TEST_ROOT/dirty-pins" "$fixture_pins" || fail 'check all modified dirty pins'
        assert_equal ' M config/pins.env' "$("$PIN_REAL_GIT" -C "$PIN_REPO" status --porcelain)" 'check all did not change other repository files'
        : > "$PIN_FIXTURE/curl.log"
        if "$BASH_BIN" "$update_script" update gh v2.999.0 > "$TEST_ROOT/dirty-update.log" 2>&1; then
            fail 'update accepted a dirty pins.env'
        fi
        [[ ! -s "$PIN_FIXTURE/curl.log" ]] || fail 'update fetched releases before checking the target file'
        cp "$pins" "$fixture_pins"

        updates="$TEST_ROOT/expected-updates"
        archive_fixture() {
            local repo=$1 tag=$2 asset=$3 member=$4 key=$5 release_dir archive digest
            local url="https://github.com/$repo/releases/download/$tag"
            release_dir="$PIN_FIXTURE/${url#https://}"
            archive="$release_dir/$asset"
            mkdir -p "$release_dir" "$TEST_ROOT/archive/$(dirname "$member")"
            printf '%s\n' "$asset" > "$TEST_ROOT/archive/$member"
            tar -czf "$archive" -C "$TEST_ROOT/archive" "./$member"
            digest=$(shasum -a 256 "$archive")
            digest=${digest%% *}
            printf '%s=%s\n' "$key" "$digest" >> "$updates"
            if [[ "$key" == GH_SHA256_LINUX_AARCH64 ]]; then
                printf '%s  %s\n' "$digest" "$asset" > "$release_dir/gh_2.999.0_checksums.txt"
                printf '{"name":"%s","browser_download_url":"%s/%s"},' "$asset" "$url" "$asset"
                printf '{"name":"gh_2.999.0_checksums.txt","browser_download_url":"%s/gh_2.999.0_checksums.txt"}' "$url"
            else
                printf '{"name":"%s","browser_download_url":"%s/%s","digest":"sha256:%s"}' "$asset" "$url" "$asset" "$digest"
            fi
        }
        printf '%s\n' GH_VERSION=v2.999.0 EZA_VERSION=v0.999.0 > "$updates"
        gh_amd64=$(archive_fixture cli/cli v2.999.0 gh_2.999.0_linux_amd64.tar.gz gh_2.999.0_linux_amd64/bin/gh GH_SHA256_LINUX_X86_64)
        gh_arm64=$(archive_fixture cli/cli v2.999.0 gh_2.999.0_linux_arm64.tar.gz gh_2.999.0_linux_arm64/bin/gh GH_SHA256_LINUX_AARCH64)
        eza_amd64=$(archive_fixture eza-community/eza v0.999.0 eza_x86_64-unknown-linux-musl.tar.gz eza EZA_SHA256_LINUX_X86_64)
        eza_arm64=$(archive_fixture eza-community/eza v0.999.0 eza_aarch64-unknown-linux-gnu.tar.gz eza EZA_SHA256_LINUX_AARCH64)
        release_fixture cli/cli tags/v2.999.0 v2.999.0 "$gh_amd64,$gh_arm64"
        release_fixture eza-community/eza tags/v0.999.0 v0.999.0 "$eza_amd64,$eza_arm64"

        eza_archive="$PIN_FIXTURE/github.com/eza-community/eza/releases/download/v0.999.0/eza_x86_64-unknown-linux-musl.tar.gz"
        cp "$eza_archive" "$TEST_ROOT/official-eza"
        tar -czf "$eza_archive" -C "$TEST_ROOT/archive" ./gh_2.999.0_linux_amd64/bin/gh
        if output=$("$BASH_BIN" "$update_script" update eza v0.999.0 <<< y 2>&1); then
            fail 'Update accepted an archive with the wrong SHA-256'
        fi
        [[ "$output" == *'SHA-256 不符'* && "$output" != *'[y/N]'* ]] || fail "Digest failure reached confirmation: $output"
        good_digest=$(read_pin EZA_SHA256_LINUX_X86_64 "$updates")
        wrong_member_digest=$(shasum -a 256 "$eza_archive")
        release_fixture eza-community/eza tags/v0.999.0 v0.999.0 "${eza_amd64/$good_digest/${wrong_member_digest%% *}},$eza_arm64"
        if output=$("$BASH_BIN" "$update_script" update eza v0.999.0 <<< y 2>&1); then
            fail 'Update accepted a verified archive missing the eza binary'
        fi
        [[ "$output" == *'归档缺少'* && "$output" != *'[y/N]'* ]] || fail "Missing archive member reached confirmation: $output"
        cmp -s "$pins" "$fixture_pins" || fail 'Failed verification modified pins.env'
        mv "$TEST_ROOT/official-eza" "$eza_archive"
        release_fixture eza-community/eza tags/v0.999.0 v0.999.0 "$eza_amd64,$eza_arm64"

        status=0
        output=$("$BASH_BIN" "$update_script" update gh v2.999.0 eza v0.999.0 <<< n 2>&1) || status=$?
        assert_equal 1 "$status" 'Declining an update exits without applying it'
        [[ "$output" == *'更新计划'*'[y/N]'*'已取消'* ]] || fail "Update did not reach confirmation and cancel: $output"
        cmp -s "$pins" "$fixture_pins" || fail 'Declining the update modified pins.env'
        assert_equal '' "$("$PIN_REAL_GIT" -C "$PIN_REPO" status --porcelain)" 'Declining left a clean fixture repository'

        exec 3< "$fixture_pins"
        output=$("$BASH_BIN" "$update_script" update gh v2.999.0 eza v0.999.0 <<< y 2>&1) || fail "Combined update failed: $output"
        [[ "$output" == *'更新计划'*cli/cli*v2.999.0*eza-community/eza*v0.999.0*'[y/N]'*'已更新 config/pins.env'* ]] ||
            fail "Combined update did not report both verified updates: $output"
        cat <&3 > "$TEST_ROOT/original-inode"
        exec 3<&-
        cmp -s "$pins" "$TEST_ROOT/original-inode" || fail 'Update modified the original inode instead of replacing it'
        awk -F= 'NR == FNR { replacement[$1]=$0; next } { print ($1 in replacement) ? replacement[$1] : $0 }' \
            "$updates" "$pins" > "$TEST_ROOT/expected-pins"
        cmp -s "$TEST_ROOT/expected-pins" "$fixture_pins" || fail 'Combined update did not apply exactly the six gh and eza pins'
        assert_equal ' M config/pins.env' "$("$PIN_REAL_GIT" -C "$PIN_REPO" status --porcelain)" 'Only pins.env changed'

        output=$("$BASH_BIN" "$REPO_ROOT/scripts/update-clash.sh" --help)
        [[ "$output" == *'source COMMIT'*'packages MIHOMO_VERSION YQ_VERSION'* ]] || fail 'update-clash --help is incomplete'
        grep -Fq 'config/pins.env' "$REPO_ROOT/scripts/update-clash.sh" || fail 'update-clash does not target pins.env'
        if grep -Fq 'modules/clash.sh' "$REPO_ROOT/scripts/update-clash.sh"; then
            fail 'update-clash still targets modules/clash.sh'
        fi
        ;;
    *) fail "Unknown test case: $1" ;;
esac
