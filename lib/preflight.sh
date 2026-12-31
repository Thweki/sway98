#!/usr/bin/env bash
# Read-only rollback inspection. Never source a module, run a recorded command,
# or use logging helpers here. The active manifests are the only inputs.
set -euo pipefail

_sway98_preflight_readable() {
    local file="$1" parent
    if [[ -e "$file" || -L "$file" ]]; then
        [[ -f "$file" && ! -L "$file" && -r "$file" ]]
        return
    fi
    parent="${file%/*}"
    while [[ -n "$parent" && ! -e "$parent" && ! -L "$parent" ]]; do
        [[ "$parent" == */* ]] || return 1
        parent="${parent%/*}"
    done
    [[ -z "$parent" || ( -d "$parent" && -x "$parent" ) ]]
}

# Retain the original action/owner/backup, and the final installed hash. A
# module-only rollback can affect another module that subsequently wrote the
# same file, or skip a selected module's change if it was not the first owner.
_sway98_preflight_rows() {
    local file="$1" only="$2"
    [[ -e "$file" ]] || return 0
    LC_ALL=C SWAY98_FILTER="$only" awk -F '\t' '
        BEGIN { OFS = FS; filter = ENVIRON["SWAY98_FILTER"] }
        function hash_ok(s) {
            return (s == "" || (length(s) == 64 && s !~ /[^0-9a-f]/))
        }
        function safe_path(p) {
            return (p ~ /^\/./ && !index(p, "\\") && p !~ /\/\.\.?($|\/)|\/\/|\/$|[[:cntrl:]]/)
        }
        {
            if (NF != 6 || $1 == "" || $1 ~ /[[:cntrl:]]/ ||
                ($2 != "create" && $2 != "modify") || !safe_path($3) ||
                !hash_ok($4) || !hash_ok($5) || ($6 != "" && !safe_path($6)) ||
                ($2 == "create" && ($5 != "" || $6 != ""))) {
                bad = 1; next
            }
            p = $3
            if (!(p in owner)) {
                order[++n] = p; owner[p] = $1; action[p] = $2
                original[p] = $5; backup[p] = $6
                # Empty installed hashes in the first modify row cannot be
                # decoded by older rollback readers that collapse adjacent tabs.
                incomplete[p] = ($2 == "modify" && $4 == "")
            }
            latest[p] = $4
            if ($1 != owner[p]) shared[p] = 1
            if (!length(filter) || $1 == filter) selected[p] = 1
        }
        END {
            if (bad) exit 1
            for (i = n; i >= 1; i--) {
                p = order[i]
                if (!(p in selected)) continue
                scope = "single"
                if (length(filter) && shared[p])
                    scope = (owner[p] == filter ? "shared" : "skipped")
                print owner[p], action[p], p, (latest[p] == "" ? "-" : latest[p]),
                    (original[p] == "" ? "-" : original[p]), (backup[p] == "" ? "-" : backup[p]),
                    scope, incomplete[p] + 0
            }
        }
    ' <"$file"
}

_sway98_preflight_count() {
    local file="$1" only="$2"
    if [[ ! -e "$file" ]]; then printf '0\n'; return; fi
    LC_ALL=C SWAY98_FILTER="$only" awk -F '\t' '
        BEGIN { filter = ENVIRON["SWAY98_FILTER"] }
        NF < 2 || !length($1) || !length($2) { bad = 1; next }
        !length(filter) || $1 == filter { count++ }
        END { if (bad) exit 1; print count + 0 }
    ' <"$file"
}

_sway98_preflight_linked_parent() {
    local parent="${1%/*}"
    while [[ -n "$parent" ]]; do
        [[ ! -L "$parent" ]] || return 0
        parent="${parent%/*}"
    done
    return 1
}

# Bound argv size and process count. The manifest parser rejects newlines,
# control bytes and backslashes, so GNU sha256sum writes literal names. Index
# by the full path: a missing line must never shift the following results.
_sway98_preflight_hash_batch() {
    local line output
    # If one read fails, retain the other digests. Paths without a digest
    # are explicitly reported as unreadable when we compare the records.
    output="$(sha256sum -- "$@" 2>/dev/null)" || :
    while IFS= read -r line; do
        [[ "${line:64:3}" == '  /' && "${line:0:64}" =~ ^[0-9a-f]{64}$ ]] || continue
        preflight_digests["${line:66}"]="${line:0:64}"
    done <<<"$output"
}

_sway98_preflight_hash_files() {
    local action path new old backup incomplete
    local -a batch=()
    while IFS=$'\t' read -r _ action path new old backup _ incomplete; do
        [[ -n "$path" ]] || continue
        if [[ "$new" != - && ! -L "$path" && -f "$path" ]] && ! _sway98_preflight_linked_parent "$path"; then
            batch+=("$path")
        fi
        if [[ "$action" == modify && "$old" != - && "$incomplete" == 0 &&
              "$backup" == "$SWAY98_STATE"/backups/* && ! -L "$backup" && -f "$backup" ]] &&
           ! _sway98_preflight_linked_parent "$backup"; then
            batch+=("$backup")
        fi
        if (("${#batch[@]}" >= 96)); then
            _sway98_preflight_hash_batch "${batch[@]}"
            batch=()
        fi
    done
    if (("${#batch[@]}")); then _sway98_preflight_hash_batch "${batch[@]}"; fi
}

_sway98_preflight_content() {
    local path="$2" expected="$3" status_out
    if _sway98_preflight_linked_parent "$path"; then
        status_out=LINKED-PARENT
    elif [[ -L "$path" ]]; then
        if [[ "$expected" == - ]]; then status_out=LINK; else status_out=TYPE; fi
    elif [[ ! -e "$path" ]]; then
        status_out=MISSING
    elif [[ "$expected" == - || ! -f "$path" ]]; then
        status_out=TYPE
    elif [[ -z "${preflight_digests[$path]:-}" ]]; then
        status_out=UNREADABLE
    elif [[ "${preflight_digests[$path]}" != "$expected" ]]; then
        status_out=CHANGED
    else
        status_out=OK
    fi
    printf -v "$1" '%s' "$status_out"
}

sway98_preflight() {
    local only="${1:-}" files commands dirs manifest rows command_count dir_count
    local owner action path new old backup scope incomplete current original intent problem
    # A single dynamically scoped cache shared only by the inspection helpers.
    local -A preflight_digests=()
    local remove=0 restore=0 flagged=0 links=0
    files="$(manifest_files)"
    commands="$(manifest_commands)"
    dirs="$(manifest_dirs)"
    if [[ -L "$SWAY98_STATE/manifest" ]]; then
        printf '%s\n' 'Refusing a symlinked manifest directory.' >&2
        return 1
    fi
    for manifest in "$files" "$commands" "$dirs"; do
        if ! _sway98_preflight_readable "$manifest"; then
            printf 'Unreadable or unsafe manifest: %q\n' "$manifest" >&2
            return 1
        fi
    done
    if ! rows="$(_sway98_preflight_rows "$files" "$only")" ||
       ! command_count="$(_sway98_preflight_count "$commands" "$only")" ||
       ! dir_count="$(_sway98_preflight_count "$dirs" "$only")"; then
        printf '%s\n' 'Invalid or unreadable manifest. Rollback inspection stopped.' >&2
        return 1
    fi

    _sway98_preflight_hash_files <<<"$rows"
    printf '%s\n' 'ACTION  INSTALLED  ORIGINAL  SCOPE  FIRST-OWNER  PATH'
    while IFS=$'\t' read -r owner action path new old backup scope incomplete; do
        [[ -n "$owner" ]] || continue
        problem=0
        _sway98_preflight_content current "$path" "$new"
        case "$current" in
            LINK) links=$((links + 1)) ;;
            OK) ;;
            *) problem=1 ;;
        esac
        original=-
        if [[ "$action" == modify ]]; then
            intent=RESTORE
            if [[ "$backup" == - ]]; then
                original=MISSING
            elif [[ "$backup" != "$SWAY98_STATE"/backups/* ]]; then
                original=OUTSIDE
            elif [[ "$old" == - || "$incomplete" == 1 ]]; then
                original=UNVERIFIED
            else
                _sway98_preflight_content original "$backup" "$old"
            fi
            [[ "$original" == OK ]] || problem=1
        else
            intent=REMOVE
        fi
        if [[ "$scope" == skipped ]]; then
            intent=SKIP
        elif [[ "$intent" == RESTORE ]]; then
            restore=$((restore + 1))
        else
            remove=$((remove + 1))
        fi
        [[ "$scope" == single ]] || problem=1
        if ((problem)); then
            flagged=$((flagged + 1))
            printf '%s  %s  %s  %s  %q  %q\n' "$intent" "$current" "$original" "$scope" "$owner" "$path"
        fi
    done <<<"$rows"
    printf 'Plan: %d removal(s), %d restoration(s), %d command(s), %d directory record(s).\n' \
        "$remove" "$restore" "$command_count" "$dir_count"
    printf 'Review: %d flagged path(s), %d installed symlink target(s) unverified.\n' "$flagged" "$links"
    printf '%s\n' 'Read only. Commands and directories are counted only. No settings or permissions tested.'
    ((flagged == 0))
}
