#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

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
    run_inspect_fixture "$mode" --modules base --proxy-start 'sudo up' --proxy-stop 'sudo down' \
        --proxy-url http://example --proxy-on-failure fail
    expect_report_line '配置' 'proxy=custom'
    expect_report_line 'mode = custom' 'on_failure = fail'
    expect_report_line 'url = ' http://example
    expect_report_line 'start_cmd = ' 'sudo up'
    expect_report_line 'stop_cmd = ' 'sudo down'
    [[ ! -e "$INSPECT_MUTATIONS" ]] || fail "$mode ran a proxy command or connectivity probe"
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
# shellcheck source=../lib/common.sh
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
run_inspect_fixture --dry-run --modules dotfiles,base,clash --dotfiles git --config "$inspection_config" --proxy-on-failure fail
expect_report_line '[将阻止]' config_file
expect_report_line '[将跳过]' 'Clash 未就绪时后续模块不会执行'
if grep -Fq '[将安装]' "$report"; then fail 'Blocked Clash allowed downstream installation'; fi
run_inspect_fixture --dry-run --modules dotfiles,base,clash --dotfiles git --config "$inspection_config"
expect_report_line '[将跳过]' '后续模块将按无代理继续安装'
expect_report_line '[将安装]' vim
unset http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY
run_inspect_fixture --dry-run --modules base --proxy-mode env --proxy-on-failure fail
expect_report_line '[将阻止]' '缺少代理 URL'
expect_report_line '[将跳过]' '外部代理未就绪时后续模块不会执行'
run_inspect_fixture --dry-run --modules base --proxy-mode env
expect_report_line '[将跳过]' '后续模块将按无代理继续安装'
expect_report_line '[将安装]' vim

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

workflow="$REPO_ROOT/.github/workflows/check.yml"
grep -Fq "git ls-files -z '*.sh' 'config/shell/ssh-login.bash' | xargs -0 -n 1 /bin/bash -n" \
    "$workflow" || fail 'Bash syntax CI omits the SSH login hook'
grep -Fq "done < <(git ls-files -z '*.sh' 'config/shell/ssh-login.bash')" \
    "$workflow" || fail 'ShellCheck CI omits the SSH login hook'
grep -Fq 'if shellcheck --severity=warning "$file"; then' \
    "$workflow" || fail 'CI does not run ShellCheck at warning severity for each file'
grep -Fq 'fail-fast: false' "$workflow" || fail 'CI cancels remaining matrix jobs on failure'

status=0
output=$("$BASH_BIN" "$REPO_ROOT/tests/run.sh" bogus_case 2>&1) || status=$?
assert_equal 1 "$status" 'Dispatcher rejects an unknown test case'
assert_equal 'FAIL: Unknown test case: bogus_case' "$output" 'Dispatcher reports the unknown test case'
