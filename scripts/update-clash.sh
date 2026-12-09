#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'EOF'
Usage: bash scripts/update-clash.sh COMMAND [versions]

  sync                         Sync upstream master to GitHub and Gitee
  source COMMIT                Sync and pin a reviewed 40-character commit
  packages MIHOMO_VERSION YQ_VERSION
                               Mirror stable releases, then update local pins

Examples:
  bash scripts/update-clash.sh sync
  bash scripts/update-clash.sh source e38d643725594c38c3fb02f355a2c89eba9c296c
  bash scripts/update-clash.sh packages v1.19.33 v4.54.1

Requires gh and gitee login, Git, jq, curl, shasum, tar and gzip.
GITEE_BIN selects the CLI executable; CLASHCTL_REPO_DIR selects the local clone
(default: ../clashctl). Existing assets are verified and reused, never replaced.
The script does not install software, delete releases or commit local changes.
EOF
}

fail() { printf '错误：%s\n' "$*" >&2; exit 1; }
download() {
    curl -q --fail --silent --show-error --location --proto '=https' --tlsv1.2 \
        --connect-timeout 15 --max-time 180 --retry 2 --output "$2" "$1"
}

action=${1:-}
case "$action" in
    -h|--help) usage; exit 0 ;;
    sync) [[ $# == 1 ]] || { usage >&2; exit 1; } ;;
    source)
        [[ $# == 2 && $2 =~ ^[0-9a-f]{40}$ ]] || { usage >&2; exit 1; }
        source_commit=$2
        ;;
    packages)
        [[ $# == 3 && $2 =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && $3 =~ ^v4\.[0-9]+\.[0-9]+$ ]] || { usage >&2; exit 1; }
        mihomo_version=$2 yq_version=$3
        ;;
    *) usage >&2; exit 1 ;;
esac

root_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# shellcheck source=../lib/common.sh
source "$root_dir/lib/common.sh"
pins_file="$root_dir/config/pins.env"
github_repo=PercyWei/clashctl
gitee_repo=back_door/clashctl
mirror_dir=${CLASHCTL_REPO_DIR:-$root_dir/../clashctl}
GITEE_BIN=${GITEE_BIN:-gitee}
for tool in git gh "$GITEE_BIN" jq curl shasum tar gzip; do
    command -v "$tool" >/dev/null 2>&1 || fail "缺少命令：$tool"
done
GITEE_BIN=$(command -v "$GITEE_BIN")
export GITEE_BIN
[[ "$(gh api user --jq .login)" == PercyWei ]] || fail '请使用 gh 登录 PercyWei。'
[[ "$("$GITEE_BIN" api /user --hostname gitee.com | jq -er .login)" == back_door ]] || fail '请使用 gitee 登录 back_door。'
require_clean() {
    local status
    status=$(git -C "$root_dir" status --porcelain -- config/pins.env README.md config/default.conf) ||
        fail '无法检查固定值、README 和默认配置的状态。'
    [[ -z "$status" ]] || fail '请先保存或提交固定值、README 和默认配置的已有变更。'
}
if [[ "$action" != sync ]]; then require_clean; fi

umask 077
work_dir=$(mktemp -d "${TMPDIR:-/tmp}/devboom-clash-update.XXXXXX")
replacements=()
replacement_count=0
cleanup() {
    local index
    rm -rf -- "$work_dir"
    for ((index=0; index<replacement_count; index++)); do rm -f -- "${replacements[index]}"; done
}
trap cleanup EXIT

targets=("$pins_file" "$root_dir/README.md" "$root_dir/config/default.conf")
[[ "${#targets[@]}" -gt 0 ]] || exit 1
if [[ "$action" != sync ]]; then
    mkdir "$work_dir/original" "$work_dir/updated"
    for target in "${targets[@]}"; do
        cp -p "$target" "$work_dir/original/${target##*/}"
    done
    original_pins="$work_dir/original/pins.env"
    old_commit=$(read_pin CLASHCTL_COMMIT "$original_pins") || fail '无法读取 CLASHCTL_COMMIT。'
    [[ "$old_commit" =~ ^[0-9a-f]{40}$ ]] || fail 'CLASHCTL_COMMIT 必须是 40 位十六进制提交。'
fi

require_unchanged() {
    local target
    require_clean
    for target in "${targets[@]}"; do
        cmp -s "$target" "$work_dir/original/${target##*/}" || fail "目标文件在操作期间发生变化：$target"
    done
}

replace_updates() {
    local target replacement index=0
    require_unchanged
    for target in "$@"; do
        replacement=$(mktemp "$target.tmp.XXXXXX")
        replacements[replacement_count]=$replacement
        replacement_count=$((replacement_count + 1))
        cp -p "$work_dir/original/${target##*/}" "$replacement"
        cat "$work_dir/updated/${target##*/}" > "$replacement"
    done
    require_unchanged
    for target in "$@"; do
        mv -- "${replacements[index]}" "$target"
        index=$((index + 1))
    done
}

sync_source() {
    gh repo sync "$github_repo" --source nelvko/clashctl --branch master
    if [[ ! -d "$mirror_dir" ]]; then
        git clone --no-checkout "https://github.com/$github_repo.git" "$mirror_dir"
    fi
    git -C "$mirror_dir" fetch "https://github.com/$github_repo.git" master
    cat > "$work_dir/askpass" <<'EOF'
#!/bin/sh
case "$1" in
    *Username*) printf '%s\n' back_door ;;
    *Password*) exec "$GITEE_BIN" auth token --hostname gitee.com ;;
    *) exit 1 ;;
esac
EOF
    chmod 700 "$work_dir/askpass"
    GIT_ASKPASS="$work_dir/askpass" GIT_TERMINAL_PROMPT=0 LC_ALL=C \
        git -C "$mirror_dir" -c credential.helper= push \
        "https://gitee.com/$gitee_repo.git" FETCH_HEAD:refs/heads/master
}

if [[ "$action" == sync || "$action" == source ]]; then
    sync_source
    if [[ "$action" == sync ]]; then
        printf '源码镜像已同步；本项目固定版本未修改。\n'
        exit 0
    fi
    git -C "$mirror_dir" merge-base --is-ancestor "$source_commit" FETCH_HEAD || fail '指定提交不在上游 master 历史中。'
    download "https://gitee.com/$gitee_repo/repository/archive/$source_commit.tar.gz" "$work_dir/source.tar.gz"
    source_sha256=$(shasum -a 256 "$work_dir/source.tar.gz"); source_sha256=${source_sha256%% *}
    mkdir "$work_dir/source"
    tar -xzf "$work_dir/source.tar.gz" --strip-components=1 -C "$work_dir/source"
    # 固定安装器适配依赖这些入口；行为变化仍需人工审查。
    if ! grep -q '^detect_rc() {$' "$work_dir/source/scripts/lib/common.sh" ||
       ! grep -q '^ZIP_BASE_DIR=' "$work_dir/source/scripts/preflight.sh" ||
       ! grep -q '^_resolve_version() {$' "$work_dir/source/scripts/preflight.sh"; then
        fail '上游安装接口已变化，请先调整适配。'
    fi
    printf 'CLASHCTL_COMMIT=%s\nCLASHCTL_ARCHIVE_SHA256=%s\n' "$source_commit" "$source_sha256" > "$work_dir/pin-updates"
    apply_pin_updates "$original_pins" "$work_dir/pin-updates" "$work_dir/updated/pins.env" ||
        fail '无法更新 clashctl 固定值，请检查 config/pins.env 的格式和键。'
    awk -v old="$old_commit" -v new="$source_commit" '{
        gsub(old, new)
        gsub("`" substr(old, 1, 7) "`", "`" substr(new, 1, 7) "`")
        print
    }' "$work_dir/original/README.md" > "$work_dir/updated/README.md"
    replace_updates "$pins_file" "$root_dir/README.md"
    printf '已固定 clashctl %s；请审阅安装器适配和 git diff，再用新容器复核。变更尚未提交。\n' "$source_commit"
    exit 0
fi

old_mihomo=$(read_pin MIHOMO_VERSION "$original_pins") || fail '无法读取 MIHOMO_VERSION。'
old_yq=$(read_pin YQ_VERSION "$original_pins") || fail '无法读取 YQ_VERSION。'
[[ "$old_mihomo" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && "$old_yq" =~ ^v4\.[0-9]+\.[0-9]+$ ]] ||
    fail 'Mihomo 或 yq 的固定版本格式无效。'

release_metadata() {
    local repo=$1 version=$2 output=$3
    gh api "repos/$repo/releases/tags/$version" > "$output"
    jq -e --arg tag "$version" '.tag_name == $tag and .draft == false and .prerelease == false' "$output" >/dev/null ||
        fail "目标必须是已发布的稳定 Release：$repo $version"
}

release_metadata MetaCubeX/mihomo "$mihomo_version" "$work_dir/mihomo.json"
release_metadata mikefarah/yq "$yq_version" "$work_dir/yq.json"
files=("mihomo-linux-amd64-v1-$mihomo_version.gz" "mihomo-linux-arm64-$mihomo_version.gz"
       yq_linux_amd64.tar.gz yq_linux_arm64.tar.gz)
[[ "${#files[@]}" -gt 0 ]] || exit 1
package_files=("${files[@]}" yq_darwin_amd64.tar.gz yq_darwin_arm64.tar.gz)
package_keys=(MIHOMO_SHA256_LINUX_X86_64 MIHOMO_SHA256_LINUX_AARCH64 YQ_SHA256_LINUX_X86_64
              YQ_SHA256_LINUX_AARCH64 YQ_SHA256_MACOS_X86_64 YQ_SHA256_MACOS_AARCH64)
printf 'MIHOMO_VERSION=%s\nYQ_VERSION=%s\n' "$mihomo_version" "$yq_version" > "$work_dir/pin-updates"
for ((index=0; index<${#package_files[@]}; index++)); do
    file=${package_files[index]}
    case "$file" in mihomo-*) metadata="$work_dir/mihomo.json" ;; *) metadata="$work_dir/yq.json" ;; esac
    url=$(jq -er --arg name "$file" '
        [.assets[] | select(.name == $name)] | select(length == 1) | .[0].browser_download_url |
        select(type == "string" and startswith("https://"))
    ' "$metadata") ||
        fail "官方 Release 缺少下载地址：$file"
    expected=$(jq -er --arg name "$file" '.assets[] | select(.name == $name) | .digest | capture("^sha256:(?<hash>[0-9a-f]{64})$").hash' "$metadata") ||
        fail "官方 Release 缺少有效 SHA-256：$file"
    printf '下载上游安装包：%s\n' "$file"
    download "$url" "$work_dir/$file"
    actual=$(shasum -a 256 "$work_dir/$file"); actual=${actual%% *}
    [[ "$actual" == "$expected" ]] || fail "上游安装包 SHA-256 不符：$file"
    case "$file" in
        mihomo-*) gzip -t "$work_dir/$file" || fail "上游安装包不是有效 gzip：$file" ;;
        *)
            tar -tzf "$work_dir/$file" | awk -v name="${file%.tar.gz}" '
                { sub(/^\.\//, "") }
                $0 == name { found=1 }
                END { exit !found }
            ' || fail "归档缺少安装器要求的文件：${file%.tar.gz}"
            ;;
    esac
    printf '%s=%s\n' "${package_keys[index]}" "$expected" >> "$work_dir/pin-updates"
done
apply_pin_updates "$original_pins" "$work_dir/pin-updates" "$work_dir/updated/pins.env" ||
    fail '无法更新 Mihomo 和 yq 固定值，请检查 config/pins.env 的格式和键。'
for doc in README.md default.conf; do
    sed "s/${old_mihomo//./\\.}/$mihomo_version/g; s/${old_yq//./\\.}/$yq_version/g" \
        "$work_dir/original/$doc" > "$work_dir/updated/$doc"
done
source_file="mihomo-$mihomo_version-source.tar.gz"
download "https://github.com/MetaCubeX/mihomo/archive/refs/tags/$mihomo_version.tar.gz" "$work_dir/$source_file"
tar -tzf "$work_dir/$source_file" >/dev/null || fail 'Mihomo 源码归档无效。'
gh api "repos/MetaCubeX/mihomo/contents/LICENSE?ref=$mihomo_version" -H 'Accept: application/vnd.github.raw+json' > "$work_dir/LICENSE.mihomo"
gh api "repos/mikefarah/yq/contents/LICENSE?ref=$yq_version" -H 'Accept: application/vnd.github.raw+json' > "$work_dir/LICENSE.yq"
files+=("$source_file" LICENSE.mihomo LICENSE.yq)
(cd "$work_dir" && shasum -a 256 "${files[@]}" > SHA256SUMS)
files+=(SHA256SUMS)

tag="mihomo-$mihomo_version-yq-$yq_version"
release_id='' page=1
while :; do
    releases=$("$GITEE_BIN" api "/repos/$gitee_repo/releases?per_page=100&page=$page" --hostname gitee.com)
    release_id=$(printf '%s' "$releases" | jq -r --arg tag "$tag" '.[] | select(.tag_name == $tag) | .id')
    [[ -z "$release_id" && "$(printf '%s' "$releases" | jq length)" == 100 ]] || break
    page=$((page + 1))
done
if [[ -z "$release_id" ]]; then
    notes="Clash 首次安装依赖：Mihomo ${mihomo_version}、yq ${yq_version}，支持 Linux x86_64/aarch64。
安装包与 GitHub Release asset digest 核对；附 SHA256SUMS、许可文件及对应 Mihomo 源码。
上游：https://github.com/MetaCubeX/mihomo/releases/tag/$mihomo_version
https://github.com/mikefarah/yq/releases/tag/$yq_version"
    "$GITEE_BIN" release create --repo "$gitee_repo" --hostname gitee.com --tag "$tag" \
        --target "$old_commit" --name "Clash bootstrap: Mihomo $mihomo_version + yq $yq_version" --body "$notes"
    release_id=$("$GITEE_BIN" release view "$tag" --repo "$gitee_repo" --hostname gitee.com --json=id | jq -er .id)
fi
"$GITEE_BIN" api "/repos/$gitee_repo/releases/$release_id/attach_files?per_page=100" \
    --hostname gitee.com > "$work_dir/attachments.json"
for file in "${files[@]}"; do
    if ! jq -e --arg name "$file" 'any(.[]; .name == $name)' "$work_dir/attachments.json" >/dev/null; then
        printf '上传 Gitee：%s\n' "$file"
        # 凭据只经标准输入传给 curl，不写入参数、日志或临时文件。
        "$GITEE_BIN" auth token --hostname gitee.com | tr -d '\r\n' |
            curl -q --fail --silent --show-error --connect-timeout 15 --max-time 300 \
                --form 'access_token=<-' --form "file=@$work_dir/$file" \
                "https://gitee.com/api/v5/repos/$gitee_repo/releases/$release_id/attach_files" \
                > "$work_dir/upload.json"
        jq -e '.id' "$work_dir/upload.json" >/dev/null
    fi
    download "https://gitee.com/$gitee_repo/releases/download/$tag/$file" "$work_dir/mirror-$file"
    cmp -s "$work_dir/$file" "$work_dir/mirror-$file" || fail "Gitee 附件内容不同，已保留原文件：$file"
done

replace_updates "${targets[@]}"
printf '已发布并核对 %s，固定版本与文档已更新。请审阅 git diff 并用新容器复核；变更尚未提交。\n' "$tag"
