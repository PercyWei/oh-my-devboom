#!/usr/bin/env bash
set -eu

# shellcheck source=helpers.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/helpers.sh"
init_test_env

# shellcheck source=../lib/common.sh
source "$REPO_ROOT/lib/common.sh"
# shellcheck source=../lib/config.sh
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
