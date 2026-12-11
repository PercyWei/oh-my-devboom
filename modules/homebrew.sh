#!/usr/bin/env bash

run_homebrew_installer() {
    if [[ "$UI_PAGED" == 1 ]]; then
        local UI_INTERACTIVE_INSTALLER=0
        if [[ -w "${1:-}" ]] || sudo -n true 2>/dev/null; then
            local -x NONINTERACTIVE=1
        else
            UI_INTERACTIVE_INSTALLER=1
        fi
    elif [[ "$INTERACTIVE" == 0 ]]; then
        local -x NONINTERACTIVE=1
    fi
    if [[ "${MIRROR_PROFILE:-direct}" == cn ]]; then
        HOMEBREW_BREW_GIT_REMOTE=https://mirrors.ustc.edu.cn/brew.git \
            HOMEBREW_CORE_GIT_REMOTE=https://mirrors.ustc.edu.cn/homebrew-core.git \
            HOMEBREW_API_DOMAIN=https://mirrors.ustc.edu.cn/homebrew-bottles/api \
            HOMEBREW_ARTIFACT_DOMAIN=https://mirrors.ustc.edu.cn/homebrew-bottles \
            HOMEBREW_NO_GITHUB_API=1 run_remote_installer Homebrew \
            https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh
    else
        run_remote_installer Homebrew https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh
    fi
}

mirrored_portable_ruby_available() {
    local checksum
    local domain=${HOMEBREW_ARTIFACT_DOMAIN:-https://mirrors.ustc.edu.cn/homebrew-bottles}
    checksum=$(awk -F= '$1 == "ruby_SHA" { print $2; exit }' <<< "$1")
    [[ "$checksum" =~ ^[[:xdigit:]]{64}$ ]] &&
        ui_run_logged '检查 Homebrew Portable Ruby 镜像' curl -fsIL --connect-timeout 8 --max-time 15 --retry 2 \
            "$domain/v2/homebrew/core/portable-ruby/blobs/sha256:$checksum" >/dev/null
}

select_mirrored_linuxbrew_revision() {
    local prefix=$1 ruby_metadata metadata revision
    case "$ARCH" in
        x86_64) ruby_metadata=Library/Homebrew/vendor/portable-ruby-x86_64-linux ;;
        aarch64) ruby_metadata=Library/Homebrew/vendor/portable-ruby-arm64-linux ;;
        *) return 1 ;;
    esac
    metadata=$(git -C "$prefix" show "HEAD:$ruby_metadata" 2>/dev/null) || return 0
    if mirrored_portable_ruby_available "$metadata"; then return 0; fi
    while IFS= read -r revision; do
        metadata=$(git -C "$prefix" show "$revision:$ruby_metadata" 2>/dev/null) || continue
        if mirrored_portable_ruby_available "$metadata"; then
            ui_run_logged '切换 Homebrew 提交' git -C "$prefix" checkout --quiet --detach "$revision" || return 1
            log_info "USTC 镜像已提供所需的 portable Ruby，使用 Homebrew 提交 ${revision}。"
            return 0
        fi
    done < <(git -C "$prefix" log -4 --first-parent --format='%H' HEAD^ -- "$ruby_metadata" 2>/dev/null)
    log_error 'USTC 镜像缺少当前 Homebrew 及近期提交所需的 portable Ruby。'
    return 1
}

install_personal_linuxbrew() {
    local prefix=$1 brew_remote=https://github.com/Homebrew/brew.git depth=1
    if [[ -e "$prefix" || -L "$prefix" ]]; then
        record_result skipped Homebrew "保留已有路径：$prefix" '检查已有目录，或处理冲突后重试。'
        return 2
    fi
    if [[ "${MIRROR_PROFILE:-direct}" == cn ]]; then
        brew_remote=https://mirrors.ustc.edu.cn/brew.git
        depth=128
    fi
    approve_remote "Homebrew（个人目录 ${prefix}）" "$brew_remote" Homebrew || return $?
    mkdir -m 0700 -- "$prefix" || {
        record_result failed Homebrew "无法创建个人目录：$prefix"
        return 1
    }
    if ! GIT_DOWNLOAD_LABEL='克隆 Homebrew' run_git_download git clone --depth "$depth" "$brew_remote" "$prefix"; then
        rm -rf -- "$prefix"
        record_result failed Homebrew "无法克隆 Homebrew 到个人目录：$prefix" '检查 Git 错误和网络后重试。'
        return 1
    fi
    if [[ "${MIRROR_PROFILE:-direct}" == cn ]] && ! select_mirrored_linuxbrew_revision "$prefix"; then
        rm -rf -- "$prefix"
        record_result failed Homebrew '无法为个人目录安装选定兼容的 Homebrew 提交。' '镜像同步后重试，或切换为直连。'
        return 1
    fi
}

module_homebrew() {
    local prefix parent result=0 variant='' user_prefix_advice=''
    ui_item_running Homebrew
    if [[ "$USER_ID" == 0 ]]; then
        record_result skipped Homebrew '当前以 root 身份运行。' '使用系统包管理器；如需 Homebrew，请在受支持的宿主机上以普通用户运行。'
        return 2
    fi
    activate_brew || result=$?
    if [[ "$result" == 0 ]]; then
        if [[ "$OS" == macos || "$PACKAGE_MANAGER" == none ]]; then PACKAGE_MANAGER=brew; fi
        record_result ready Homebrew "已复用 $(command -v brew)，PATH 已在本次执行中生效。"
        return 0
    fi
    if [[ "$result" == 1 ]]; then
        record_result failed Homebrew '已有 brew 的 shellenv 执行失败，无法加载环境。' '检查 brew shellenv 的错误输出并修复现有 Homebrew。'
        return 1
    fi
    if [[ "$OS" == linux && "$IN_CONTAINER" == 1 ]]; then
        record_result skipped Homebrew '当前为 Linux 容器。' '使用容器的系统包管理器或用户目录中的工具。'
        return 2
    fi
    case "$ARCH" in
        x86_64|aarch64) ;;
        *) record_result skipped Homebrew "安装模块不支持当前架构：${ARCH}。"; return 2 ;;
    esac
    if ! have git || ! have curl; then
        record_result skipped Homebrew '缺少安装依赖 git 或 curl。' '先完成 base 模块，或手动安装 git 和 curl。'
        return 2
    fi
    if [[ "$OS" == macos ]]; then
        if ! xcode-select -p >/dev/null 2>&1; then
            record_result skipped Homebrew '未找到 Xcode Command Line Tools。' '运行 xcode-select --install，完成后重试 Homebrew 模块。'
            return 2
        fi
        if [[ "$ARCH" == aarch64 ]]; then
            prefix=/opt/homebrew
        else
            prefix=/usr/local
        fi
    else
        if ! getconf GNU_LIBC_VERSION >/dev/null 2>&1; then
            record_result skipped Homebrew '未检测到所需的 glibc 环境。' 'musl/Alpine 等环境请使用系统包管理器。'
            return 2
        fi
        if ! have make || { ! have gcc && ! have clang; }; then
            record_result skipped Homebrew '缺少 make 或 C 编译器（gcc / clang）。' '先通过发行版包管理器安装开发工具。'
            return 2
        fi
        prefix=/home/linuxbrew/.linuxbrew
    fi
    if [[ "$OS" == linux && "${HOMEBREW_USER_PREFIX:-0}" == 1 ]]; then
        prefix="$HOME/.linuxbrew"
        install_personal_linuxbrew "$prefix" || return $?
        variant='（个人目录，部分包可能需要源码编译）'
    else
        parent="$prefix"
        while [[ ! -e "$parent" && "$parent" != / ]]; do
            parent="${parent%/*}"
            [[ -n "$parent" ]] || parent=/
        done
        if [[ "$OS" == linux ]]; then
            user_prefix_advice='或在配置中启用 homebrew_user_prefix = true 安装到个人目录 ~/.linuxbrew。'
        fi
        if [[ ! -w "$parent" && "$HAS_SUDO" == 0 ]]; then
            record_result skipped Homebrew "无法写入 ${prefix}，且未找到 sudo。" "使用有安装权限的普通用户重试。$user_prefix_advice"
            return 2
        fi
        if [[ ! -w "$parent" && "$INTERACTIVE" == 0 ]] && ! sudo -n true 2>/dev/null; then
            record_result skipped Homebrew "$prefix 需要提权，但非交互 sudo 不可用。" "去掉 --non-interactive，以便输入 sudo 密码。$user_prefix_advice"
            return 2
        fi
        run_homebrew_installer "$parent" || return $?
    fi
    activate_brew || {
        record_result failed Homebrew '安装已退出，但 brew 环境仍无法加载。' "检查上方安装输出及安装目录 ${prefix}。"
        return 1
    }
    if [[ "$OS" == macos || "$PACKAGE_MANAGER" == none ]]; then PACKAGE_MANAGER=brew; fi
    record_result installed Homebrew "$(command -v brew)${variant}；PATH 已在本次执行中生效，后续 Zsh 会话由 dotfiles 配置。"
}
