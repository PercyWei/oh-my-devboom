#!/usr/bin/env bash

check_tool_destination() {
    local label=$1 destination=$2
    if [[ -e "$destination" || -L "$destination" ]]; then
        record_result skipped "$label" "保留现有路径：$destination" '检查现有文件及其执行权限后重试。'
        return 2
    fi
}

publish_tool_binary() {
    local label=$1 binary=$2 destination=$3
    check_tool_destination "$label" "$destination" || return $?
    if ! mv -n -- "$binary" "$destination" || [[ -e "$binary" ]]; then
        check_tool_destination "$label" "$destination" || return $?
        record_result failed "$label" "无法将二进制文件安装到 ${destination}。" '检查安装目录权限及磁盘空间后重试。'
        return 1
    fi
}

install_verified_tar_binary() {
    local label=$1 release=$2 url=$3 sha256=$4 member=$5 dest_name=$6 version_arg=$7
    local destination="$HOME/.local/bin/$dest_name" staging archive binary checksum result=0 error=''
    check_tool_destination "$label" "$destination" || return $?
    approve_remote "$label $release" "$url" || return $?
    RECORD_PACKAGE_RESULTS=0 ensure_packages tar || result=$?
    if [[ "$result" != 0 ]]; then
        if [[ "$result" == 2 ]]; then
            record_result skipped "$label" '缺少解压工具 tar。' '安装 tar 后重试。'
        else
            record_result failed "$label" '无法安装解压工具 tar。' '处理上方包管理器错误后重试。'
        fi
        return "$result"
    fi
    if ! have sha256sum && ! have shasum; then
        record_result skipped "$label" '缺少 SHA-256 校验工具。' '安装 sha256sum 或 shasum 后重试。'
        return 2
    fi
    if ! mkdir -p -- "$HOME/.local/bin" || ! staging=$(mktemp -d "$HOME/.local/bin/.$dest_name.XXXXXX"); then
        record_result failed "$label" "无法在 $HOME/.local/bin 创建临时目录。"
        return 1
    fi
    archive="$staging/archive.tar.gz"
    binary="$staging/extract/$member"
    download_file "$url" "$archive" 1800 || result=$?
    case "$result" in
        0)
            if have sha256sum; then
                checksum=$(sha256sum "$archive") || result=1
            else
                checksum=$(shasum -a 256 "$archive") || result=1
            fi
            if [[ "$result" != 0 || "${checksum%% *}" != "$sha256" ]]; then
                error='发布包 SHA-256 校验失败。'
            elif ! mkdir "$staging/extract" || ! tar -xzf "$archive" -C "$staging/extract" ||
                 [[ ! -f "$binary" || -L "$binary" ]]; then
                error="无法从发布包解压二进制文件：$member"
            elif ! chmod +x "$binary" || ! "$binary" "$version_arg" >/dev/null; then
                error='发布包二进制无法运行。'
            else
                publish_tool_binary "$label" "$binary" "$destination" || result=$?
            fi
            ;;
        2) record_result skipped "$label" '缺少 curl 或 wget，未下载发布包。' '完成 base 模块后重试。' ;;
        *) error="发布包下载失败或超时：$url" ;;
    esac
    rm -rf -- "$staging"
    if [[ -n "$error" ]]; then
        record_result failed "$label" "$error"
        return 1
    fi
    if [[ "$result" == 0 ]]; then
        record_result installed "$label" "$release 已校验并安装到 ${destination}。"
    fi
    return "$result"
}

read_module_pin() {
    awk -v pin="    local $2=" '
        index($0, pin) == 1 { value = substr($0, length(pin) + 1); count++ }
        END { if (count != 1 || value == "") exit 1; print value }
    ' "$ROOT_DIR/$1"
}

tool_command_name() {
    case "$1" in
        modelscope-hub) printf '%s' ms-hub ;;
        huggingface-hub) printf '%s' hf ;;
        *) printf '%s' "$1" ;;
    esac
}

tool_uses_package_batch() {
    case "$1" in
        modelscope-hub|huggingface-hub) return 1 ;;
        nvtop) if [[ "$OS" == macos && "$ARCH" != aarch64 ]]; then return 1; fi ;;
    esac
    if [[ "$PACKAGE_MANAGER" == brew && "$USER_ID" != 0 ]]; then return 0; fi
    case "$OS:$1" in
        linux:fzf|linux:rg|linux:bat|linux:tree|linux:zoxide|linux:nvtop|linux:jq|linux:fd) return 0 ;;
    esac
    return 1
}

clash_yq_reusable() {
    local binary=$1 version
    [[ "$OS" == linux && -f "$binary" && -x "$binary" ]] &&
        version=$("$binary" --version 2>/dev/null) && [[ "$version" == *mikefarah*v4.* ]]
}

yq_darwin_sha256() {
    case "$1:$2" in
        x86_64:v4.54.1) printf '%s' b2cc367e9f5491b3b9b191aa19ba3a3163daf99d84f90bc7bd8918010a66e69a ;;
        aarch64:v4.54.1) printf '%s' 60d0c91aa8bf4030d38e80bb05f84c20be2e955f24d62b2e55d15ad643fa7afa ;;
        *) return 1 ;;
    esac
}

reuse_clash_yq() {
    local clash_yq=$1 destination="$HOME/.local/bin/yq" staging result=0
    check_tool_destination yq "$destination" || return $?
    if ! mkdir -p -- "$HOME/.local/bin" || ! staging=$(mktemp "$HOME/.local/bin/.yq.XXXXXX"); then
        record_result failed yq "无法在 $HOME/.local/bin 创建临时文件。"
        return 1
    fi
    if ! cp -p -- "$clash_yq" "$staging" || ! "$staging" --version >/dev/null; then
        record_result failed yq '复制或运行 clashctl 的 yq 失败。'
        result=1
    else
        publish_tool_binary yq "$staging" "$destination" || result=$?
    fi
    rm -f -- "$staging"
    if [[ "$result" == 0 ]]; then
        record_result installed yq "已复用 clashctl 已校验二进制：$destination"
    fi
    return "$result"
}

install_yq() {
    local clash_yq="$XDG_DATA_HOME/clashctl/bin/yq"
    local mihomo_version yq_version yq_amd64_sha256 yq_arm64_sha256 asset sha256 member url
    if have brew && [[ "$USER_ID" != 0 ]]; then
        PACKAGE_MANAGER=brew ensure_packages yq
        return $?
    fi
    if clash_yq_reusable "$clash_yq"; then
        reuse_clash_yq "$clash_yq"
        return $?
    fi
    if ! mihomo_version=$(read_module_pin modules/clash.sh mihomo_version) ||
       ! yq_version=$(read_module_pin modules/clash.sh yq_version) ||
       ! yq_amd64_sha256=$(read_module_pin modules/clash.sh yq_amd64_sha256) ||
       ! yq_arm64_sha256=$(read_module_pin modules/clash.sh yq_arm64_sha256); then
        record_result failed yq '无法读取 Clash 模块的发布包固定版本和校验值。'
        return 1
    fi
    case "$OS:$ARCH" in
        linux:x86_64) member=yq_linux_amd64; sha256=$yq_amd64_sha256 ;;
        linux:aarch64) member=yq_linux_arm64; sha256=$yq_arm64_sha256 ;;
        macos:x86_64) member=yq_darwin_amd64; sha256=$(yq_darwin_sha256 "$ARCH" "$yq_version") || sha256='' ;;
        macos:aarch64) member=yq_darwin_arm64; sha256=$(yq_darwin_sha256 "$ARCH" "$yq_version") || sha256='' ;;
        *) sha256='' ;;
    esac
    if [[ -z "$sha256" ]]; then
        record_result skipped yq "当前版本没有配置 $OS/$ARCH 的已校验发布包：$yq_version"
        return 2
    fi
    asset="$member.tar.gz"
    if [[ "$OS" == linux && "${MIRROR_PROFILE:-direct}" == cn ]]; then
        url="https://gitee.com/back_door/clashctl/releases/download/mihomo-$mihomo_version-yq-$yq_version/$asset"
    else
        url="https://github.com/mikefarah/yq/releases/download/$yq_version/$asset"
    fi
    install_verified_tar_binary yq "$yq_version" "$url" "$sha256" "$member" yq --version
}

try_tool_package_managers() {
    local tool=$1 result=0 brew_result=0
    RECORD_PACKAGE_RESULTS=0 ensure_packages "$tool" || result=$?
    if have "$tool"; then
        record_result installed "$tool" "$PACKAGE_MANAGER 软件包已安装；命令：$(command -v "$tool")"
        return 0
    fi
    if have brew && [[ "$USER_ID" != 0 && "$PACKAGE_MANAGER" != brew ]]; then
        PACKAGE_MANAGER=brew RECORD_PACKAGE_RESULTS=0 ensure_packages "$tool" || brew_result=$?
        if have "$tool"; then
            record_result installed "$tool" "brew 软件包已安装；命令：$(command -v "$tool")"
            return 0
        fi
        [[ "$brew_result" == 2 ]] || result=1
    fi
    if [[ "$result" == 2 ]]; then return 2; fi
    return 1
}

record_unavailable_tool_release() {
    local tool=$1 result=$2 state=failed
    [[ "$result" != 2 ]] || state=skipped
    record_result "$state" "$tool" "包管理器未能安装，且未配置 $OS/$ARCH 的已校验发布包。"
    return "$result"
}

install_gh_with_fallback() {
    local gh_release=v2.106.1
    local result=${1:-0} target sha256 asset
    if [[ "$result" == 0 ]]; then try_tool_package_managers gh || result=$?; fi
    [[ "$result" != 0 ]] || return 0
    case "$OS:$ARCH" in
        linux:x86_64)
            target=amd64
            sha256=1bbab1a7006c882dcfb729ea48dd592958b0a681b38da26692018f941955266d ;;
        linux:aarch64)
            target=arm64
            sha256=b661012cb007e5bb27ddc95946c1a4280d266f93af0c99cae7623b7480b72024 ;;
        *) record_unavailable_tool_release gh "$result"; return $? ;;
    esac
    asset="gh_${gh_release#v}_linux_$target"
    install_verified_tar_binary gh "$gh_release" "https://github.com/cli/cli/releases/download/$gh_release/$asset.tar.gz" \
        "$sha256" "$asset/bin/gh" gh --version
}

install_eza_with_fallback() {
    local eza_release=v0.23.5
    local result=${1:-0} target sha256
    if [[ "$result" == 0 ]]; then try_tool_package_managers eza || result=$?; fi
    [[ "$result" != 0 ]] || return 0
    case "$OS:$ARCH" in
        linux:x86_64)
            target=x86_64-unknown-linux-musl
            sha256=e06eebab74b73d6b7d51a796a353824b001bea82df077706382e100815d28904 ;;
        linux:aarch64)
            if ! getconf GNU_LIBC_VERSION >/dev/null 2>&1; then
                record_unavailable_tool_release eza "$result"
                return $?
            fi
            target=aarch64-unknown-linux-gnu
            sha256=40b87ae8628aa2ff0f0d2dc24ab52f689631366385c3da630bae745671fd71ec ;;
        *) record_unavailable_tool_release eza "$result"; return $? ;;
    esac
    install_verified_tar_binary eza "$eza_release" "https://github.com/eza-community/eza/releases/download/$eza_release/eza_$target.tar.gz" \
        "$sha256" eza eza --version
}
