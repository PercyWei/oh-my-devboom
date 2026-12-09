#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

ROOT_DIR=$REPO_ROOT
# shellcheck source=../lib/common.sh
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
fixture_tree=$("$PIN_REAL_GIT" -C "$PIN_REPO" write-tree)
fixture_head=$("$PIN_REAL_GIT" -C "$PIN_REPO" -c user.name=Fixture -c user.email=fixture@example.invalid \
    -c commit.gpgsign=false commit-tree "$fixture_tree" -m fixture)
"$PIN_REAL_GIT" -C "$PIN_REPO" update-ref HEAD "$fixture_head"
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
