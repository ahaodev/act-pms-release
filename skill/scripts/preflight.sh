#!/bin/bash
# Validate one PMS release without uploading anything.
# Exit 0 = safe to publish, 1 = at least one hard error.
set -e
set -o pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

FILE_PATH=""
VERSION=""
PROJECT_NAME=""
PACKAGE_NAME=""
NOTES_FILE=""
ARTIFACT_NAME=""
OS_NAME="android"
ARCH_NAME="universal"
URL_OVERRIDE=""
NOTES_OUT=""
SHOW_PREVIEW=1

usage() {
    cat >&2 <<'EOF'
Usage: preflight.sh --file <artifact> --version <version>
                    --project <project> --package <package>
                    [--notes <changelog.md>] [--artifact-name <name>]
                    [--os <os>] [--arch <arch>] [--url <release-url>]
                    [--notes-out <file>] [--no-preview]

Environment: ACCESS_TOKEN (required), RELEASE_URL (required unless --url).
Reads CHANGELOG.md in the current directory when --notes is omitted.
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --file) [ "$#" -ge 2 ] || { pms_fail "Option --file needs a value"; exit 1; }; FILE_PATH="$2"; shift 2 ;;
        --version) [ "$#" -ge 2 ] || { pms_fail "Option --version needs a value"; exit 1; }; VERSION="$2"; shift 2 ;;
        --project) [ "$#" -ge 2 ] || { pms_fail "Option --project needs a value"; exit 1; }; PROJECT_NAME="$2"; shift 2 ;;
        --package) [ "$#" -ge 2 ] || { pms_fail "Option --package needs a value"; exit 1; }; PACKAGE_NAME="$2"; shift 2 ;;
        --notes) [ "$#" -ge 2 ] || { pms_fail "Option --notes needs a value"; exit 1; }; NOTES_FILE="$2"; shift 2 ;;
        --artifact-name) [ "$#" -ge 2 ] || { pms_fail "Option --artifact-name needs a value"; exit 1; }; ARTIFACT_NAME="$2"; shift 2 ;;
        --os) [ "$#" -ge 2 ] || { pms_fail "Option --os needs a value"; exit 1; }; OS_NAME="$2"; shift 2 ;;
        --arch) [ "$#" -ge 2 ] || { pms_fail "Option --arch needs a value"; exit 1; }; ARCH_NAME="$2"; shift 2 ;;
        --url) [ "$#" -ge 2 ] || { pms_fail "Option --url needs a value"; exit 1; }; URL_OVERRIDE="$2"; shift 2 ;;
        --notes-out) [ "$#" -ge 2 ] || { pms_fail "Option --notes-out needs a value"; exit 1; }; NOTES_OUT="$2"; shift 2 ;;
        --no-preview) SHOW_PREVIEW=0; shift ;;
        -h | --help) usage; exit 0 ;;
        *) pms_fail "Unknown option: $1"; usage; exit 1 ;;
    esac
done

if [ -z "$FILE_PATH" ] || [ -z "$VERSION" ] || [ -z "$PROJECT_NAME" ] || [ -z "$PACKAGE_NAME" ]; then
    pms_fail "Missing required option"
    usage
    exit 1
fi

TOKEN="${ACCESS_TOKEN:-}"
RELEASE_URL_RESOLVED="${URL_OVERRIDE:-${RELEASE_URL:-}}"
[ -n "$ARTIFACT_NAME" ] || ARTIFACT_NAME=$(basename -- "$FILE_PATH")

TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/pms-preflight.XXXXXX")
trap 'rm -rf -- "$TMP_DIR"' EXIT

ERRORS=0
WARNINGS=0
fail_check() { pms_fail "$*"; ERRORS=$((ERRORS + 1)); }
warn_check() { pms_warn "$*"; WARNINGS=$((WARNINGS + 1)); }

# ---------------------------------------------------------------- environment
TC_DIR=""
if ! TC_DIR=$(pms_find_toolchain); then
    TC_DIR=""
fi

BASH_VERSION_TEXT="${BASH_VERSION:-unknown}"
GIT_VERSION="missing"
CURL_VERSION="missing"
if command -v git >/dev/null 2>&1; then
    GIT_VERSION=$(git --version 2>/dev/null | sed 's/^git version //')
fi
if command -v curl >/dev/null 2>&1; then
    CURL_VERSION=$(curl --version 2>/dev/null | head -1 | awk '{print $2}')
fi
JSON_BACKEND=""
if command -v jq >/dev/null 2>&1; then
    JSON_BACKEND="jq $(jq --version 2>/dev/null | sed 's/^jq-//')"
elif command -v python3 >/dev/null 2>&1; then
    JSON_BACKEND="python3 $(python3 -c 'import platform; print(platform.python_version())' 2>/dev/null)"
fi

# ---------------------------------------------------------------------- inputs
ARTIFACT_BYTES=0
ARTIFACT_HUMAN="0 B"
ARTIFACT_STATE="missing"
if [ -e "$FILE_PATH" ]; then
    if [ ! -f "$FILE_PATH" ]; then
        ARTIFACT_STATE="not a regular file"
    elif [ ! -r "$FILE_PATH" ]; then
        ARTIFACT_STATE="unreadable"
    else
        ARTIFACT_BYTES=$(pms_file_bytes "$FILE_PATH")
        ARTIFACT_HUMAN=$(pms_human_bytes "$ARTIFACT_BYTES")
        ARTIFACT_STATE="ok"
    fi
fi

# ----------------------------------------------------------------------- notes
RESOLVED_NOTES=""
NOTES_KIND="unresolved"
NOTES_BYTES=0
NOTES_LINES=0
NOTES_ERROR=""
if [ -n "$NOTES_FILE" ]; then
    if [ -f "$NOTES_FILE" ] && [ -r "$NOTES_FILE" ]; then
        RESOLVED_NOTES="$NOTES_FILE"
        NOTES_KIND="supplied $NOTES_FILE"
    else
        NOTES_ERROR="Changelog file is not readable: $NOTES_FILE"
    fi
else
    if [ -n "$NOTES_OUT" ]; then
        RESOLVED_NOTES="$NOTES_OUT"
    else
        RESOLVED_NOTES="$TMP_DIR/notes.md"
    fi
    mkdir -p -- "$(dirname -- "$RESOLVED_NOTES")"
    NOTES_LOG="$TMP_DIR/resolve.log"
    if [ -n "$TC_DIR" ] && bash "$TC_DIR/resolve-changelog.sh" "$VERSION" "$RESOLVED_NOTES" 2>"$NOTES_LOG"; then
        NOTES_REASON=$(tr '\n' ' ' < "$NOTES_LOG" | sed 's/  */ /g; s/ *$//')
        NOTES_KIND="$NOTES_REASON"
        case "$NOTES_REASON" in
            *"minimal changelog"*) NOTES_KIND="minimal template (not a git repository)" ;;
            Using\ CHANGELOG.md\ section*) NOTES_KIND="${NOTES_REASON#Using }" ;;
            *"collecting Git commits"*)
                case "$NOTES_REASON" in
                    *"No CHANGELOG.md section"*) NOTES_KIND="Git commits (no matching CHANGELOG.md section)" ;;
                    *) NOTES_KIND="Git commits (no CHANGELOG.md)" ;;
                esac
                ;;
        esac
    else
        NOTES_ERROR=$(cat "$NOTES_LOG" 2>/dev/null || true)
        [ -n "$NOTES_ERROR" ] || NOTES_ERROR="Could not resolve release notes for $VERSION"
        RESOLVED_NOTES=""
    fi
fi
if [ -n "$RESOLVED_NOTES" ] && [ -f "$RESOLVED_NOTES" ]; then
    NOTES_BYTES=$(pms_file_bytes "$RESOLVED_NOTES")
    NOTES_LINES=$(pms_line_count "$RESOLVED_NOTES")
fi

# ------------------------------------------------------------------------- git
IS_REPO=0
GIT_LINE="not a git repository"
SHALLOW=0
DIRTY=0
TAG_PRESENT=0
if git rev-parse --git-dir >/dev/null 2>&1; then
    IS_REPO=1
    BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || printf 'detached')
    COMMIT=$(git rev-parse --short HEAD 2>/dev/null || printf '?')
    if git rev-parse --verify --quiet "refs/tags/$VERSION^{commit}" >/dev/null 2>&1; then
        TAG_PRESENT=1
    fi
    if [ -n "$(git status --porcelain 2>/dev/null | head -5)" ]; then
        DIRTY=1
    fi
    if [ "$(git rev-parse --is-shallow-repository 2>/dev/null)" = true ]; then
        SHALLOW=1
    fi
    if [ "$TAG_PRESENT" = 1 ]; then TAG_TEXT="tag $VERSION present"; else TAG_TEXT="tag $VERSION absent"; fi
    if [ "$DIRTY" = 1 ]; then DIRTY_TEXT="uncommitted changes"; else DIRTY_TEXT="clean"; fi
    GIT_LINE="$BRANCH @ $COMMIT, $TAG_TEXT, $DIRTY_TEXT"
fi

# ---------------------------------------------------------------------- header
printf '\nPMS release preflight\n\n'
if [ "$ARTIFACT_STATE" = ok ]; then
    printf '  artifact    %s (%s)\n' "$FILE_PATH" "$ARTIFACT_HUMAN"
else
    printf '  artifact    %s (%s)\n' "$FILE_PATH" "$ARTIFACT_STATE"
fi
printf '  version     %s\n' "$VERSION"
printf '  target      %s / %s  (%s/%s, artifact name %s)\n' \
    "$PROJECT_NAME" "$PACKAGE_NAME" "$OS_NAME" "$ARCH_NAME" "$ARTIFACT_NAME"
if [ -n "$RELEASE_URL_RESOLVED" ]; then
    printf '  endpoint    %s\n' "$RELEASE_URL_RESOLVED"
else
    printf '  endpoint    (unset)\n'
fi
if [ -n "$RESOLVED_NOTES" ] && [ -f "$RESOLVED_NOTES" ]; then
    printf '  notes       %s (%s, %s lines)\n' "$NOTES_KIND" "$(pms_human_bytes "$NOTES_BYTES")" "$NOTES_LINES"
else
    printf '  notes       unresolved\n'
fi
printf '  git         %s\n' "$GIT_LINE"
printf '\n'

# ---------------------------------------------------------------------- checks
if [ -z "$TC_DIR" ]; then
    fail_check "release scripts not found (need pms-releaser.sh, resolve-changelog.sh, pms-publish.sh); set PMS_RELEASER_HOME"
else
    pms_ok "toolchain: $TC_DIR"
fi

if [ "${BASH_VERSINFO[0]:-0}" -lt 3 ]; then
    warn_check "bash $BASH_VERSION_TEXT is older than 3.2; the scripts rely on 3.2 behavior"
fi
if ! command -v curl >/dev/null 2>&1; then
    fail_check "curl is required to upload the artifact"
elif ! curl --help all 2>/dev/null | grep -q -- '--fail-with-body'; then
    warn_check "curl $CURL_VERSION may not support --fail-with-body (needs 7.76+); upgrade curl"
else
    pms_ok "environment: bash $BASH_VERSION_TEXT · curl $CURL_VERSION · git $GIT_VERSION · json: ${JSON_BACKEND:-none}"
fi
if [ -z "$JSON_BACKEND" ]; then
    fail_check "jq or python3 is required to validate the release response"
fi

case "$ARTIFACT_STATE" in
    ok)
        pms_ok "artifact: $FILE_PATH ($ARTIFACT_HUMAN)"
        if [ "$ARTIFACT_BYTES" -eq 0 ]; then fail_check "artifact is empty: $FILE_PATH"; fi
        if [ "$ARTIFACT_BYTES" -gt 536870912 ]; then warn_check "artifact is larger than 512 MB; confirm the PMS upload limit"; fi
        ;;
    missing) fail_check "artifact not found: $FILE_PATH" ;;
    *) fail_check "artifact $ARTIFACT_STATE: $FILE_PATH" ;;
esac

case "$VERSION" in
    *[[:space:]]*) warn_check "version contains whitespace: '$VERSION'; tags normally have none" ;;
esac
case "$VERSION" in
    refs/tags/*) fail_check "version must be the tag name (for example v1.2.3), not a full ref: $VERSION" ;;
esac
case "$PROJECT_NAME$PACKAGE_NAME" in
    *[[:space:]]*) warn_check "project or package name contains whitespace; confirm this matches PMS" ;;
esac

if [ -z "$TOKEN" ]; then
    fail_check "ACCESS_TOKEN is not set"
elif printf '%s' "$TOKEN" | grep -q '[[:space:]]'; then
    warn_check "ACCESS_TOKEN contains whitespace; check for a stray newline or quotes"
else
    pms_ok "credentials: ACCESS_TOKEN is set (value hidden)"
fi

if [ -z "$RELEASE_URL_RESOLVED" ]; then
    fail_check "RELEASE_URL is not set (or pass --url)"
else
    case "$RELEASE_URL_RESOLVED" in
        https://*) pms_ok "endpoint: https URL" ;;
        http://127.0.0.1* | http://localhost*) pms_ok "endpoint: local http URL (test sink)" ;;
        http://*) warn_check "endpoint uses plain http; the access token would travel unencrypted" ;;
        *) fail_check "RELEASE_URL must start with http:// or https:// : $RELEASE_URL_RESOLVED" ;;
    esac
    case "$RELEASE_URL_RESOLVED" in
        *'#'*) warn_check "endpoint contains '#', which usually marks a single-page app route, not the API" ;;
    esac
    URL_PATH=""
    case "$RELEASE_URL_RESOLVED" in
        *://*/*) URL_PATH="${RELEASE_URL_RESOLVED#*://*/}" ;;
    esac
    if [ -z "$URL_PATH" ]; then
        warn_check "endpoint has no path; the API usually lives at something like https://host/access/release, and a bare host often answers with HTML"
    fi
fi

if [ -n "$NOTES_ERROR" ]; then
    fail_check "notes: $NOTES_ERROR"
elif [ -z "$RESOLVED_NOTES" ] || [ ! -f "$RESOLVED_NOTES" ]; then
    fail_check "notes: no changelog was produced"
elif [ "$NOTES_BYTES" -eq 0 ]; then
    warn_check "notes are empty; the release would carry no changelog text"
else
    pms_ok "notes: $NOTES_BYTES bytes from $NOTES_KIND"
fi

if [ -n "${GITHUB_REF_NAME:-}" ] && [ "$GITHUB_REF_NAME" != "$VERSION" ]; then
    warn_check "GITHUB_REF_NAME=$GITHUB_REF_NAME differs from --version $VERSION; in CI the version should be the tag name"
fi

if [ "$IS_REPO" = 1 ] && [ -z "$NOTES_FILE" ]; then
    if [ "$SHALLOW" = 1 ]; then
        warn_check "shallow clone: note collection will fetch full history from origin (fails offline); use fetch-depth: 0 in CI"
    fi
    if [ "$DIRTY" = 1 ]; then
        warn_check "working tree has uncommitted changes; the artifact may not match the tagged commit"
    fi
    if [ "$TAG_PRESENT" = 0 ]; then
        case "$VERSION" in
            refs/tags/*) ;;
            *) pms_info "tag $VERSION is not in this clone; notes come from $NOTES_KIND" ;;
        esac
    fi
fi

# --------------------------------------------------------------------- preview
if [ "$SHOW_PREVIEW" = 1 ] && [ -n "$RESOLVED_NOTES" ] && [ -f "$RESOLVED_NOTES" ] && [ "$NOTES_BYTES" -gt 0 ]; then
    printf '\nNotes preview (%s):\n' "$NOTES_KIND"
    sed -n '1,12p' "$RESOLVED_NOTES" | sed 's/^/  /'
    if [ "$NOTES_LINES" -gt 12 ]; then
        printf '  ... (%d more lines)\n' "$((NOTES_LINES - 12))"
    fi
fi

printf '\n'
if [ "$ERRORS" -gt 0 ]; then
    printf 'Result: %d error(s), %d warning(s). Fix the errors before publishing.\n' "$ERRORS" "$WARNINGS"
    exit 1
fi
printf 'Result: ready to publish (%d warning(s)).\n' "$WARNINGS"
