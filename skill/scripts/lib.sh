#!/bin/bash
# Shared helpers for the pms-release skill. Bash 3.2 compatible.

PMS_LIB_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

pms_skill_dir() {
    dirname -- "$PMS_LIB_DIR"
}

pms_ok() { printf '✅ %s\n' "$*"; }
pms_warn() { printf '⚠️  %s\n' "$*"; }
pms_fail() { printf '❌ %s\n' "$*"; }
pms_info() { printf 'ℹ️  %s\n' "$*"; }

# All three scripts are needed for a release: the wrapper resolves notes with
# resolve-changelog.sh and uploads with pms-publish.sh.
pms_is_toolchain() {
    [ -f "$1/pms-releaser.sh" ] && [ -f "$1/resolve-changelog.sh" ] && [ -f "$1/pms-publish.sh" ]
}

# Find the repository's release scripts: explicit override, the caller's
# repository, then the checkout this skill lives in.
pms_find_toolchain() {
    local candidate dir
    if [ -n "${PMS_RELEASER_HOME:-}" ]; then
        for candidate in "$PMS_RELEASER_HOME/scripts" "$PMS_RELEASER_HOME"; do
            if pms_is_toolchain "$candidate"; then
                printf '%s\n' "$candidate"
                return 0
            fi
        done
    fi
    dir=$(pwd -P) || return 1
    while :; do
        if pms_is_toolchain "$dir/scripts"; then
            printf '%s\n' "$dir/scripts"
            return 0
        fi
        [ "$dir" = / ] && break
        dir=$(dirname -- "$dir") || return 1
    done
    candidate="$(pms_skill_dir)/../scripts"
    if pms_is_toolchain "$candidate"; then
        (cd -- "$candidate" && pwd -P)
        return 0
    fi
    return 1
}

pms_file_bytes() {
    if [ -r "$1" ]; then
        wc -c < "$1" 2>/dev/null | tr -d ' '
    else
        printf '0'
    fi
}

pms_human_bytes() {
    awk -v b="${1:-0}" 'BEGIN {
        if (b >= 1073741824) printf "%.1f GB", b / 1073741824;
        else if (b >= 1048576) printf "%.1f MB", b / 1048576;
        else if (b >= 1024) printf "%.1f KB", b / 1024;
        else printf "%d B", b;
    }'
}

pms_line_count() {
    awk 'END { print NR }' "$1" 2>/dev/null || printf '0'
}
