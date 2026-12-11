#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

output=$("$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --help)
[[ "$output" == *--config* && "$output" == *--modules* && "$output" == *--allow-remote* &&
    "$output" == *--mirror-profile* && "$output" == *yq* && "$output" == *zshenv* ]] || fail 'Help documents config, module, remote and new selection options'
[[ "$output" == *--status* && "$output" == *--dry-run* ]] || fail 'Help documents the read-only modes'
for flag in --proxy-mode --proxy-start --proxy-stop --proxy-url --proxy-on-failure; do
    [[ "$output" == *"$flag"* ]] || fail "Missing proxy option in help: $flag"
done
output=$("$BASH_BIN" "$REPO_ROOT/bootstrap.sh" --list-modules)
for module in clash base homebrew antidote powerlevel10k tools dotfiles shell; do
    [[ "$output" == *"$module"* ]] || fail "Missing module in list: $module"
done
[[ "$output" != *starship* ]] || fail 'Removed Starship module is still listed'
# shellcheck source=../bootstrap.sh
source "$REPO_ROOT/bootstrap.sh"
parse_args --non-interactive
assert_equal 0 "$DOTFILES_EXPLICIT" 'Default dotfile selection is implicit'
assert_equal 'base homebrew antidote powerlevel10k tools dotfiles shell' "$MODULES" 'Managed Clash is opt-in'
assert_equal 'none||||continue' "$PROXY_MODE|$PROXY_URL|$PROXY_START_CMD|$PROXY_STOP_CMD|$PROXY_ON_FAILURE" 'Default proxy settings'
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

proxy_config="$TEST_ROOT/proxy.conf"
start_cmd='printf "%s" "${HOME##*/} # literal" "$(touch "$HOME/hook-ran")"'
stop_cmd='printf "%s" "$HOME"'
printf '[modules]\nbase=true\n[proxy]\nmode=custom\nurl=socks5h://localhost:1080\nstart_cmd = %s\nstop_cmd = %s\non_failure=fail\n' \
    "$start_cmd" "$stop_cmd" > "$proxy_config"
parse_args --config "$proxy_config"
assert_equal "custom|socks5h://localhost:1080|$start_cmd|$stop_cmd|fail" \
    "$PROXY_MODE|$PROXY_URL|$PROXY_START_CMD|$PROXY_STOP_CMD|$PROXY_ON_FAILURE" 'Config stores commands literally'
[[ ! -e "$HOME/hook-ran" ]] || fail 'Config evaluated the proxy command'
parse_args --proxy-url http://new --proxy-start 'sudo up' --proxy-stop down --proxy-on-failure continue --config "$proxy_config"
assert_equal 'custom|http://new|sudo up|down|continue' "$PROXY_MODE|$PROXY_URL|$PROXY_START_CMD|$PROXY_STOP_CMD|$PROXY_ON_FAILURE" 'CLI overrides proxy configuration'
modules_may_need_sudo || fail 'Proxy hook sudo was missed'
parse_args --proxy-start up --proxy-url socks5://example --proxy-mode none
assert_equal none "$PROXY_MODE" 'An explicit mode takes precedence over both shorthands'
parse_args --proxy-start up --proxy-url socks5://example
assert_equal custom "$PROXY_MODE" 'A start command takes precedence over a URL'
parse_args --proxy-url https://example
assert_equal env "$PROXY_MODE" 'A URL enables env mode from the default config'
parse_args --modules base --proxy-mode clash
assert_equal 'clash base' "$MODULES" 'Clash mode adds the managed module'
parse_args --modules clash
assert_equal clash "$PROXY_MODE" 'Selecting the Clash module opts in with the default config'
printf '[modules]\nclash=true\nbase=true\n' > "$proxy_config"
parse_args --config "$proxy_config"
assert_equal clash "$PROXY_MODE" 'Older configs select managed Clash'
printf '[proxy]\nmode=none\n' >> "$proxy_config"
parse_args --config "$proxy_config"
assert_equal clash "$PROXY_MODE" 'Enabling just the Clash module in a copied default config suffices'
for mode in none env custom; do
    parse_args --config "$proxy_config" --proxy-mode "$mode" --proxy-start up
    assert_equal "base|$mode" "$MODULES|$PROXY_MODE" 'An explicit proxy mode overrides configured Clash'
    if parse_args --modules base,clash --proxy-mode "$mode" --proxy-start up > "$TEST_ROOT/output" 2>&1; then
        fail "Explicitly conflicting CLI selections were accepted: $mode"
    fi
    [[ "$(cat "$TEST_ROOT/output")" == *'--modules clash conflicts with --proxy-mode'* ]] || fail 'Missing module/CLI conflict diagnostic'
done
for mode in env custom; do
    printf '[modules]\nclash=true\n[proxy]\nmode=%s\nstart_cmd=up\n' "$mode" > "$proxy_config"
    if parse_args --config "$proxy_config" > "$TEST_ROOT/output" 2>&1; then fail "Conflicting config accepted: $mode"; fi
    [[ "$(cat "$TEST_ROOT/output")" == *'clash = true conflicts with [proxy] mode'* ]] || fail 'Missing module/config conflict diagnostic'
done
printf '[modules]\nclash=true\nbase=true\n[proxy]\nmode=clash\n' > "$proxy_config"
parse_args --config "$proxy_config" --proxy-start up
assert_equal 'base|custom' "$MODULES|$PROXY_MODE" 'CLI start overrides an explicit configured mode'
parse_args --config "$TEST_ROOT/empty.conf"
assert_equal 'none||||continue' "$PROXY_MODE|$PROXY_URL|$PROXY_START_CMD|$PROXY_STOP_CMD|$PROXY_ON_FAILURE" 'Reload resets all proxy settings'
for flag in --proxy-mode --proxy-start --proxy-stop --proxy-url --proxy-on-failure; do
    if parse_args "$flag" > /dev/null 2>&1 || parse_args "$flag" '' > /dev/null 2>&1 ||
        parse_args "$flag" --status > /dev/null 2>&1; then fail "Accepted missing value for $flag"; fi
done
if parse_args --proxy-mode other > /dev/null 2>&1 || parse_args --proxy-on-failure abort > /dev/null 2>&1 ||
    parse_args --proxy-mode custom > /dev/null 2>&1; then fail 'Invalid proxy mode, policy or missing start command accepted'; fi
if parse_args --proxy-stop down > "$TEST_ROOT/output" 2>&1; then fail 'Standalone --proxy-stop was accepted'; fi
[[ "$(cat "$TEST_ROOT/output")" == *'--proxy-stop requires'* ]] || fail 'Missing standalone --proxy-stop diagnostic'
for url in http:// ftp://invalid 'http://with space' $'https://with\tspace' $'http://control\033' $'socks5://host\n'; do
    if parse_args --proxy-url "$url" > /dev/null 2>&1; then fail 'Invalid proxy URL accepted'; fi
done

for contents in '[unknown]' '[modules]\nunknown=true' '[tools]\nfzf=true\nfzf=false' \
    '[modules]\nbase=yes' '[options]\nconflict=replace' '[modules]\nbase' '[modules]\nbase="true"' \
    '[options]\ngit_timeout=0' '[options]\ngit_timeout=-1' '[options]\ngit_timeout=1.5' '[options]\ngit_timeout=' \
    '[options]\nmirror_profile=unknown' '[options]\nhomebrew_user_prefix=1' '[options]\nshell_ssh_fallback=yes' \
    '[clash]\nunknown=true' '[clash]\nconfig_file=relative.yaml' '[clash]\nconfig_file=~/clash.yaml' \
    '[proxy]\nunknown=true' '[proxy]\nmode=invalid' '[proxy]\nurl=ftp://host' '[proxy]\nurl=http://a b' \
    '[proxy]\nurl=https://a\033b' '[proxy]\non_failure=stop' '[proxy]\nmode=env\nmode=none' \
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
