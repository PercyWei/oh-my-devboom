#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

output=$("$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --help)
[[ "$output" == *--config* && "$output" == *--modules* && "$output" == *--allow-remote* &&
    "$output" == *--mirror-profile* && "$output" == *yq* && "$output" == *zshenv* ]] || fail 'Help documents config, module, remote and new selection options'
[[ "$output" == *--status* && "$output" == *--dry-run* ]] || fail 'Help documents the read-only modes'
output=$("$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --list-modules)
for module in clash base homebrew antidote powerlevel10k tools dotfiles shell; do
    [[ "$output" == *"$module"* ]] || fail "Missing module in list: $module"
done
[[ "$output" != *starship* ]] || fail 'Removed Starship module is still listed'
# shellcheck source=../bootstrap.sh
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
