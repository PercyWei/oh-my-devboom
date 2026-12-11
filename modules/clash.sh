#!/usr/bin/env bash

# Use the verified archive metadata selected by module_clash.
install_clashctl() {
    local staging=$1 checksum component package_file package_sha256 archive_file
    download_file "$source_url" "$staging/source.tar.gz" || return 1
    checksum=$(sha256sum "$staging/source.tar.gz") || return 1
    if [[ "${checksum%% *}" != "$archive_sha256" ]]; then
        log_error 'clashctl 源码 SHA256 校验失败，未运行安装器。'
        return 1
    fi
    mkdir -m 700 "$staging/archives" || return 1
    for component in mihomo yq; do
        case "$component" in
            mihomo) package_file=$mihomo_file; package_sha256=$mihomo_sha256; archive_file=$mihomo_file ;;
            yq) package_file=$yq_file; package_sha256=$yq_sha256; archive_file="yq-$yq_version-$ARCH.tar.gz" ;;
        esac
        log_info "下载 $component 安装包：$packages_url/$package_file"
        download_file "$packages_url/$package_file" "$staging/archives/$archive_file" || return 1
        checksum=$(sha256sum "$staging/archives/$archive_file") || return 1
        if [[ "${checksum%% *}" != "$package_sha256" ]]; then
            log_error "$component 安装包 SHA256 校验失败，未运行安装器。"
            return 1
        fi
    done
    mkdir "$staging/source" &&
        ui_run_logged '解压 clashctl' tar -xzf "$staging/source.tar.gz" --strip-components=1 -C "$staging/source" || return 1
    # 本仓库管理 rc，控制接口仅本地，并关闭自动面板下载。
    awk '
        /^detect_rc\(\) \{$/ {
            print
            print "    # oh-my-devboom manages Shell configuration."
            print "    SHELL_RC_BASH= SHELL_RC_ZSH= SHELL_RC_FISH="
            print "    return 0"
            next
        }
        { print }
    ' "$staging/source/scripts/lib/common.sh" > "$staging/common.sh" &&
        mv "$staging/common.sh" "$staging/source/scripts/lib/common.sh" || return 1
    # 仅本次安装使用已校验归档，跳过 yq 的 GitHub 最新版本查询。
    awk -v yq_version="$yq_version" '
        /^ZIP_BASE_DIR=/ {
            print "ZIP_BASE_DIR=\"${CLASHCTL_BOOTSTRAP_ARCHIVES:-${CLASHCTL_SRC}/archives}\""
            next
        }
        /^_resolve_version\(\) \{$/ {
            print
            print "    if [ \"$1\" = VERSION_YQ ] && [ -n \"${CLASHCTL_BOOTSTRAP_ARCHIVES:-}\" ]; then"
            print "        VERSION_YQ=" yq_version
            print "        VERSION_YQ_SOURCE=\"Gitee 镜像\""
            print "        return 0"
            print "    fi"
            next
        }
        { print }
    ' "$staging/source/scripts/preflight.sh" > "$staging/preflight.sh" &&
        mv "$staging/preflight.sh" "$staging/source/scripts/preflight.sh" || return 1
    sed -i 's/^external-controller:.*/external-controller: "127.0.0.1:9090"/; s/^external-ui-url:.*/external-ui-url: ""/; s/^external-ui:.*/external-ui: ""/' \
        "$staging/source/resources/mixin.yaml.example" || return 1
    CI=1 CLASHCTL_DOWNLOAD_TIMEOUT=300 CLASHCTL_BOOTSTRAP_ARCHIVES="$staging/archives" \
        ui_run_logged '安装 Clash' bash "$staging/source/install.sh" --local \
        --home "$clash_dir" --kernel mihomo --service "$service" --gh-proxy "${GITHUB_PROXY:-}" || return 1
}

module_clash() {
    local clash_dir="$XDG_DATA_HOME/clashctl"
    local cache="$XDG_CACHE_HOME/oh-my-devboom" staging service=auto
    local commit archive_sha256 mihomo_version yq_version source_url packages_url
    local mihomo_amd64_sha256 mihomo_arm64_sha256 yq_amd64_sha256 yq_arm64_sha256
    local mihomo_file yq_file mihomo_sha256 yq_sha256
    local complete=0 result=0 RECORD_PACKAGE_RESULTS=0
    local env_file name value proxy_values=() dependencies=(curl tar gzip unzip sha256sum shuf od timeout)
    local proxy_names=(http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY no_proxy NO_PROXY)
    CLASH_PROXY_ACTIVE=0
    ui_item_running Clash

    if [[ "$OS" != linux ]]; then
        record_result skipped Clash 'clashctl 仅支持 Linux，当前平台保留已有网络设置。'
        return 2
    fi
    if [[ "${BASH_VERSINFO[0]}" -lt 4 ]]; then
        record_result failed Clash 'clashctl 需要 Bash 4 或更高版本。' '升级 Bash 后重试 clash 模块。'
        return 1
    fi
    if [[ "${CLASH_CONFIG_FILE:-}" != /* || ! -f "$CLASH_CONFIG_FILE" || ! -r "$CLASH_CONFIG_FILE" ]]; then
        record_result failed Clash '[clash] config_file 必须指向可读的本地 Clash/Mihomo YAML 文件，且使用绝对路径。'
        return 1
    fi
    if [[ "$clash_dir" != /* || "$clash_dir" == *[^a-zA-Z0-9_./-]* ]]; then
        record_result failed Clash "clashctl 安装路径不支持空格或特殊字符：$clash_dir" \
            '请将 XDG_DATA_HOME 设为只含英文字母、数字、/、_、.、- 的绝对路径。'
        return 1
    fi
    if [[ -L "$clash_dir" || ( -e "$clash_dir" && ! -f "$clash_dir/.clashctl-install" ) ]]; then
        record_result failed Clash "保留无法确认归属的安装路径：$clash_dir" '检查并自行备份或移走冲突目录后重试。'
        return 1
    fi
    if [[ -L "$clash_dir/.clashctl-format" ||
          ( -e "$clash_dir/.clashctl-format" && "$(cat "$clash_dir/.clashctl-format")" != 1 ) ]]; then
        record_result failed Clash "现有 clashctl 数据格式与已审查版本不符，已保留：$clash_dir" \
            '请自行处理现有安装，不会自动迁移或加载该版本。'
        return 1
    fi
    if [[ -f "$clash_dir/.env" && -f "$clash_dir/.clashctl-format" &&
          ! -e "$clash_dir/.clashctl-incomplete" && ! -e "$clash_dir/.clashctl-uninitialized" &&
          -f "$clash_dir/scripts/cmd/clashctl.sh" && -x "$clash_dir/bin/mihomo" ]]; then
        if [[ -x "$clash_dir/bin/yq" ]] || { have yq && [[ "$(yq --version)" == *mikefarah*v4.* ]]; }; then
            complete=1
        fi
    fi
    if [[ "$complete" == 0 ]]; then
        if ! commit=$(read_pin CLASHCTL_COMMIT) || ! archive_sha256=$(read_pin CLASHCTL_ARCHIVE_SHA256) ||
           ! mihomo_version=$(read_pin MIHOMO_VERSION) || ! yq_version=$(read_pin YQ_VERSION) ||
           ! mihomo_amd64_sha256=$(read_pin MIHOMO_SHA256_LINUX_X86_64) ||
           ! mihomo_arm64_sha256=$(read_pin MIHOMO_SHA256_LINUX_AARCH64) ||
           ! yq_amd64_sha256=$(read_pin YQ_SHA256_LINUX_X86_64) ||
           ! yq_arm64_sha256=$(read_pin YQ_SHA256_LINUX_AARCH64); then
            record_result failed Clash '无法从 config/pins.env 读取固定提交、版本或校验值。'
            return 1
        fi
        source_url="https://gitee.com/back_door/clashctl/repository/archive/$commit.tar.gz"
        packages_url="https://gitee.com/back_door/clashctl/releases/download/mihomo-$mihomo_version-yq-$yq_version"
        case "$ARCH" in
            x86_64)
                mihomo_file="mihomo-linux-amd64-v1-$mihomo_version.gz"
                mihomo_sha256=$mihomo_amd64_sha256
                yq_file=yq_linux_amd64.tar.gz
                yq_sha256=$yq_amd64_sha256
                ;;
            aarch64)
                mihomo_file="mihomo-linux-arm64-$mihomo_version.gz"
                mihomo_sha256=$mihomo_arm64_sha256
                yq_file=yq_linux_arm64.tar.gz
                yq_sha256=$yq_arm64_sha256
                ;;
            *) record_result failed Clash "Gitee 安装包不支持当前架构：$ARCH"; return 1 ;;
        esac
        approve_remote "clashctl、Mihomo $mihomo_version 和 yq $yq_version" \
            "${source_url}；$packages_url/${mihomo_file}；$packages_url/$yq_file" Clash || return 1
    fi

    # 代理建立前只准备它自身所需的系统命令；Alpine 的 BusyBox 不能替代 GNU 工具。
    if [[ "$PACKAGE_MANAGER" == apk ]] && ! apk info -e coreutils tar >/dev/null 2>&1; then
        run_privileged apk add coreutils tar || {
            record_result failed Clash '无法准备 clashctl 所需的 GNU coreutils 和 tar。'
            return 1
        }
    fi
    have ss || have netstat || dependencies+=(ss)
    have ip || have hostname || dependencies+=(ip)
    if [[ "${#dependencies[@]}" -gt 0 ]] && ! ensure_packages "${dependencies[@]}"; then
        record_result failed Clash '代理前置依赖尚未准备完成。' '先解决上方系统软件包或权限错误，再重试。'
        return 1
    fi
    clash_dir=$(readlink -m -- "$clash_dir") || return 1
    mkdir -p "$cache" "$(dirname "$clash_dir")" || {
        record_result failed Clash '无法创建 clashctl 安装或缓存目录。'
        return 1
    }
    # 安装器和配置导入都可能启动内核；即使中途失败，入口也负责关闭。
    CLASH_CLEANUP_HOME=$clash_dir
    if [[ "$complete" == 0 ]]; then
        staging=$(mktemp -d "$cache/clashctl.XXXXXX") || return 1
        [[ "$IN_CONTAINER" != 1 ]] || service='nohup'
        CLASH_INSTALL_STAGING=$staging
        install_clashctl "$staging" || result=$?
        rm -rf -- "$staging"
        CLASH_INSTALL_STAGING=''
        if [[ "$result" != 0 ]]; then
            record_result failed Clash "clashctl 安装未完成：$clash_dir" '检查上方下载、权限或服务错误后重试，已安装的数据会保留。'
            return 1
        fi
        record_result installed Clash "clashctl ${commit:0:7}、Mihomo 和 yq 已准备；$clash_dir"
    else
        record_result ready Clash "复用现有 clashctl：$clash_dir"
    fi

    env_file=$(mktemp "$cache/clash-env.XXXXXX") || return 1
    chmod 600 "$env_file" || { rm -f -- "$env_file"; return 1; }
    ui_run_logged '启动 Clash' bash "$ROOT_DIR/lib/clashctl.sh" "$clash_dir" "$CLASH_CONFIG_FILE" "$env_file" || result=$?
    if [[ "$result" == 0 ]]; then
        while IFS= read -r -d '' value; do proxy_values+=("$value"); done < "$env_file"
    fi
    rm -f -- "$env_file"
    if [[ "$result" != 0 || "${#proxy_values[@]}" != "${#proxy_names[@]}" ]]; then
        record_result failed Clash '代理配置、服务启动或联网检查失败，后续模块尚未启用代理。' \
            '检查上方错误与本地 YAML；修复后重新运行安装入口。'
        return 1
    fi
    for name in "${!proxy_names[@]}"; do
        export "${proxy_names[$name]}=${proxy_values[$name]}"
    done
    CLASH_PROXY_ACTIVE=1 PROXY_ACTIVE=1 PROXY_USED_IN_RUN=1 PROXY_SOURCE=clash
    GITHUB_PROXY=''
    record_result configured Clash '代理已就绪；后续 GitHub 下载不再添加加速前缀，安装结束后自动关闭内核。'
}

cleanup_clash() {
    local clash_dir=$CLASH_CLEANUP_HOME result=0 CURRENT_MODULE=clash
    if [[ -n "${CLASH_INSTALL_STAGING:-}" ]]; then
        rm -rf -- "$CLASH_INSTALL_STAGING"
        CLASH_INSTALL_STAGING=''
    fi
    if [[ -f "$clash_dir/.env" && -f "$clash_dir/scripts/cmd/clashctl.sh" ]]; then
        ui_run_logged '停止 Clash' bash "$ROOT_DIR/lib/clashctl.sh" --stop "$clash_dir" || result=$?
        if [[ "$result" == 0 ]]; then
            record_result configured Clash '代理内核已停止，程序及配置保留。'
        else
            record_result failed Clash "无法确认代理内核已停止：$clash_dir" \
                '加载该目录的 clashctl 后，运行 clashctl off --stop 检查并关闭。'
        fi
    fi
    CLASH_CLEANUP_HOME=''
    PROXY_ACTIVE=0
    if [[ "${CLASH_PROXY_ACTIVE:-0}" == 1 ]]; then
        unset http_proxy HTTP_PROXY https_proxy HTTPS_PROXY all_proxy ALL_PROXY no_proxy NO_PROXY
        CLASH_PROXY_ACTIVE=0
    fi
    return "$result"
}
