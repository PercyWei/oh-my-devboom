#!/usr/bin/env bash

deploy_config() {
    local source_file=$1 destination=$2 copy_source=$1 staging backup stamp suffix=0 migrating=0
    if [ ! -f "$source_file" ]; then
        record_result failed "$destination" "配置源文件不存在或不是普通文件：$source_file" '请检查仓库文件是否完整后重试。'
        return 1
    fi
    if [ -L "$destination" ] && [ -f "$destination" ]; then
        # 先保留链接当前指向的内容，本次不替换为仓库预设。
        copy_source=$destination
        migrating=1
    elif [ -f "$destination" ] && cmp -s "$source_file" "$destination"; then
        record_result ready "$destination" '内容与仓库配置相同，无需重复部署。'
        return 0
    elif { [ -e "$destination" ] || [ -L "$destination" ]; } && [ "$CONFLICT_POLICY" = skip ]; then
        record_result skipped "$destination" '目标已存在，本次保留原配置。' \
            '如需备份后部署，请使用摘要中的重试命令，并将 --conflict 改为 backup。'
        return 2
    fi
    if ! mkdir -p "$(dirname "$destination")"; then
        record_result failed "$destination" '无法创建配置目标目录。' '请检查目标目录权限和上方文件操作错误后重试。'
        return 1
    fi
    staging=$(mktemp "$destination.tmp.XXXXXX") || {
        record_result failed "$destination" '无法创建临时配置文件。' '请检查目标目录权限后重试。'
        return 1
    }
    if ! cp -pL "$copy_source" "$staging"; then
        rm -f "$staging"
        record_result failed "$destination" "无法复制配置：${copy_source}；原目标保持不变。" '请检查文件权限和可用磁盘空间后重试。'
        return 1
    fi
    if [ "$migrating" = 0 ] && { [ -e "$destination" ] || [ -L "$destination" ]; }; then
        stamp=$(date +%Y%m%d-%H%M%S)
        backup=$destination.backup.$stamp
        while [ -e "$backup" ] || [ -L "$backup" ]; do
            suffix=$((suffix + 1)); backup=$destination.backup.$stamp.$suffix
        done
        if ! mv "$destination" "$backup"; then
            rm -f "$staging"
            record_result failed "$destination" "无法将已有配置备份到 ${backup}。" '请检查目标目录权限和上方文件操作错误后重试。'
            return 1
        fi
        record_result backup "$destination" "原配置已备份到 ${backup}。"
    fi
    if ! mv -f "$staging" "$destination"; then
        rm -f "$staging"
        record_result failed "$destination" '无法部署配置文件。' '请检查目标路径与目录权限后重试；如已有备份，可从摘要中的备份路径恢复。'
        return 1
    fi
    if [ "$migrating" = 1 ]; then
        record_result configured "$destination" '已将软链接转换为普通文件，保留原链接指向的内容。'
    else
        record_result configured "$destination" "已复制配置：$source_file"
    fi
}

check_regular_config_target() {
    local destination=$1 label=$2
    if [[ -L "$destination" || ( -e "$destination" && ! -f "$destination" ) ]]; then
        record_result skipped "$label" "保留软链接或非普通文件：$destination"
        return 2
    fi
}

ensure_startup_line() {
    local destination=$1 line=$2 position=$3 label=$4 match_regex=${5:-}
    local staging existing=0 separator='' last_line_count detail result=0
    check_regular_config_target "$destination" "$label" || return $?
    if [[ -f "$destination" ]]; then
        if [[ ! -r "$destination" || ! -w "$destination" ]]; then
            record_result skipped "$label" "保留无法读写的文件：$destination"
            return 2
        fi
        if grep -Fqx -- "$line" "$destination" ||
           { [[ -n "$match_regex" ]] && grep -Eq -- "$match_regex" "$destination"; }; then
            record_result ready "$label" "配置行已存在：$destination"
            return 0
        fi
        existing=1
    elif ! mkdir -p "$(dirname "$destination")"; then
        record_result failed "$label" "无法创建启动文件的目标目录：$destination"
        return 1
    fi
    staging=$(mktemp "$destination.tmp.XXXXXX") || {
        record_result failed "$label" "无法创建临时启动文件：$destination"
        return 1
    }
    if [[ "$existing" == 0 ]]; then
        detail="已创建并写入：$destination"
        printf '%s\n' "$line" > "$staging" || result=1
    else
        detail="已更新：$destination"
        if ! cp -p "$destination" "$staging"; then
            result=1
        elif [[ "$position" == first ]]; then
            { printf '%s\n' "$line" && cat "$destination"; } > "$staging" || result=1
        else
            if [[ -s "$destination" ]]; then
                last_line_count=$(tail -c 1 "$destination" | wc -l) || result=1
                if [[ "$last_line_count" -eq 0 ]]; then separator=$'\n'; fi
            fi
            if [[ "$result" == 0 ]]; then
                { cat "$destination" && printf '%s%s\n' "$separator" "$line"; } > "$staging" || result=1
            fi
        fi
    fi
    if [[ "$result" == 0 ]]; then
        check_regular_config_target "$destination" "$label" || result=$?
        if [[ "$result" == 0 && "$existing" == 0 && -e "$destination" ]]; then
            record_result skipped "$label" "保留新建的文件：$destination"
            result=2
        fi
        if [[ "$result" == 0 ]]; then mv -f "$staging" "$destination" || result=1; fi
    fi
    if [[ "$result" == 0 ]]; then
        record_result configured "$label" "$detail"
    else
        rm -f "$staging"
        if [[ "$result" == 1 ]]; then
            record_result failed "$label" "无法更新启动文件：$destination"
        fi
    fi
    return "$result"
}
