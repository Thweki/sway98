#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
tree="$scratch/fixture"
home="$tree/home"
state="$tree/state/sway98"
manifest="$state/manifest"
files="$manifest/files.tsv"
original="$state/backups/20260605-123000/home/old config"
installed="$home/old config"
mkdir -p -- "$home"

sway98_test_fail() { printf 'FAIL: %s\n' "$*" >&2; cat "$scratch/report" >&2; exit 1; }
sway98_snapshot() {
    find "$tree" -printf '%y %m %T@ %p %l\n' | sort
    find "$tree" -type f -exec sha256sum -- {} + | sort
}
sway98_run_preflight() {
    local expected="$1" status=0
    shift
    sway98_snapshot >"$scratch/before"
    env -i PATH="$scratch/bin:$PATH" HOME="$home" XDG_STATE_HOME="$tree/state" \
        SWAY98_LOG="$tree/unwanted.log" SWAY98_NO_GSETTINGS=1 \
        "$repo_root/uninstall.sh" "$@" >"$scratch/report" 2>&1 || status=$?
    sway98_snapshot >"$scratch/after"
    diff -u "$scratch/before" "$scratch/after" || sway98_test_fail 'inspection changed the fixture'
    [[ "$expected" == "$status" ]] || sway98_test_fail "exit $status (expected $expected)"
}
sway98_expect() { grep -Fq -- "$1" "$scratch/report" || sway98_test_fail "missing $1"; }
sway98_digest() { sha256sum <"$1" | cut -d' ' -f1; }

sway98_run_preflight 0 --preflight
sway98_expect 'Plan: 0 removal(s)'
mkdir -p -- "$manifest" "$(dirname -- "$original")"
printf 'gtk\tprintf secret-data >"%s"\n' "$home/command-ran" >"$manifest/commands.tsv"
printf 'gtk\t%s\n' "$home/dir" >"$manifest/dirs.tsv"
printf 'original\n' >"$original"
printf 'v2\n' >"$installed"
printf 'created\n' >"$home/created"
ln -s -- missing "$home/link"
old_hash="$(sway98_digest "$original")"
new_hash="$(sway98_digest "$installed")"
created_hash="$(sway98_digest "$home/created")"
{
    printf 'gtk\tmodify\t%s\t%s\t%s\t%s\n' "$installed" "$created_hash" "$old_hash" "$original"
    printf 'gtk\tmodify\t%s\t%s\t%s\t%s\n' "$installed" "$new_hash" "$old_hash" "$original"
    printf 'icons\tcreate\t%s\t%s\t\t\n' "$home/created" "$created_hash"
    printf 'icons\tcreate\t%s\t\t\t\n' "$home/link"
} >"$files"
sway98_run_preflight 0 --preflight --yes
sway98_expect '2 removal(s), 1 restoration(s), 1 command(s), 1 directory record(s)'
sway98_expect '0 flagged path(s), 1 installed symlink target(s) unverified'
if grep -Fq secret-data "$scratch/report"; then sway98_test_fail 'leaked command text'; fi
sway98_run_preflight 0 --only gtk --preflight
sway98_expect '0 removal(s), 1 restoration(s), 1 command(s)'

printf 'user edit\n' >>"$installed"
printf 'damaged\n' >>"$original"
rm -- "$home/created"
sway98_run_preflight 1 --preflight
sway98_expect 'RESTORE  CHANGED  CHANGED'
sway98_expect 'REMOVE  MISSING'
sway98_expect '2 flagged path(s)'
sway98_run_preflight 1 --preflight --only gtk
sway98_expect '1 flagged path(s)'
rm -- "$original"
sway98_run_preflight 1 --preflight --only gtk
sway98_expect 'RESTORE  CHANGED  MISSING'
ln -s -- "$installed" "$original"
sway98_run_preflight 1 --preflight --only gtk
sway98_expect 'RESTORE  CHANGED  TYPE'
rm -- "$original"
mkfifo -- "$original"
sway98_run_preflight 1 --preflight --only gtk
sway98_expect 'RESTORE  CHANGED  TYPE'

# A later owner cannot supersede the original, even with a different backup.
printf 'qt\tmodify\t%s\t%s\t%s\t%s\n' "$installed" "$new_hash" "$new_hash" "$installed" >>"$files"
sway98_run_preflight 1 --preflight --only qt
sway98_expect 'SKIP  CHANGED  TYPE  skipped  gtk'
sway98_run_preflight 1 --only gtk --preflight
sway98_expect 'RESTORE  CHANGED  TYPE  shared  gtk'
printf 'icons\tmodify\t%s\t\t\t%s\n' "$home/link" "$original" >"$files"
sway98_run_preflight 1 --preflight
sway98_expect 'RESTORE  LINK  UNVERIFIED'
printf 'icons\tmodify\t%s\t%s\t%s\t%s\n' "$installed" "$new_hash" "$old_hash" "$home/outside" >"$files"
sway98_run_preflight 1 --preflight
sway98_expect 'RESTORE  CHANGED  OUTSIDE'
ln -s -- "$home" "$tree/alias"
printf 'icons\tcreate\t%s\t%s\t\t\n' "$tree/alias/old config" "$new_hash" >"$files"
sway98_run_preflight 1 --preflight
sway98_expect 'REMOVE  LINKED-PARENT'

printf 'gtk\tcreate\t%s\tbad-digest\t\t\n' "$home/file" >"$files"
sway98_run_preflight 1 --preflight
sway98_expect 'Invalid or unreadable manifest'
rm -- "$files"
ln -s -- "$manifest/commands.tsv" "$files"
sway98_run_preflight 1 --preflight
sway98_expect 'Unreadable or unsafe manifest'
rm -- "$files"
sway98_run_preflight 0 --preflight
sway98_expect '1 command(s), 1 directory record(s)'
sway98_run_preflight 1 --list --preflight
sway98_run_preflight 1 --only --preflight
# A failing member must not shift its neighbours in a batch, and no extra
# hash processes should be needed for ordinary files.
mkdir -p -- "$scratch/bin"
hash_program="$(command -v sha256sum)"
{
    printf '#!/usr/bin/env bash\nset -euo pipefail\n'
    printf 'printf x >> %q\n' "$scratch/calls"
    printf 'program=%q\n' "$hash_program"
    cat <<'EOF'
if [[ "$1" == -- ]]; then shift; fi
paths=()
failed=0
for file in "$@"; do
    if [[ "$file" == */file-55 ]]; then failed=1; else paths+=("$file"); fi
done
"$program" -- "${paths[@]}"
exit "$failed"
EOF
} >"$scratch/bin/sha256sum"
chmod +x -- "$scratch/bin/sha256sum"
for ((i=0; i<201; i++)); do
    printf 'created\n' >"$home/file-$i"
    printf 'icons\tcreate\t%s\t%s\t\t\n' "$home/file-$i" "$created_hash" >>"$files"
done
printf 'user edit\n' >"$home/file-56"
sway98_run_preflight 1 --preflight
sway98_expect 'REMOVE  UNREADABLE  -  single  icons'
sway98_expect 'REMOVE  CHANGED  -  single  icons'
sway98_expect '2 flagged path(s)'
[[ "$(cat "$scratch/calls")" == xxx ]] || sway98_test_fail 'expected three hash batches'
grep -q 'UNREADABLE .*file-55$' "$scratch/report" || sway98_test_fail 'wrong unreadable file'
grep -q 'CHANGED .*file-56$' "$scratch/report" || sway98_test_fail 'wrong changed file'
printf '%s\n' 'rollback preflight: read-only snapshots and risk cases passed'
