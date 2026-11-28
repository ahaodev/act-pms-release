#!/bin/bash
# One PMS release: preflight, resolve notes, upload exactly once.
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
MODE="publish"
YES=0

usage() {
    cat >&2 <<'EOF'
Usage: release.sh --file <artifact> --version <version>
                  --project <project> --package <package>
                  [--notes <changelog.md>] [--artifact-name <name>]
                  [--os <os>] [--arch <arch>] [--url <release-url>]
                  [--check | --dry-run] [--yes]

  --check     run the preflight and stop; nothing is uploaded
  --dry-run   preflight plus the exact upload command, token redacted
  --yes       skip the interactive confirmation when run in a terminal

Environment: ACCESS_TOKEN (required), RELEASE_URL (required unless --url).
Without --notes the notes come from CHANGELOG.md, then Git commits.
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
        --check) MODE="check"; shift ;;
        --dry-run) MODE="dry-run"; shift ;;
        --yes) YES=1; shift ;;
        -h | --help) usage; exit 0 ;;
        *) pms_fail "Unknown option: $1"; usage; exit 1 ;;
    esac
done

if [ -z "$FILE_PATH" ] || [ -z "$VERSION" ] || [ -z "$PROJECT_NAME" ] || [ -z "$PACKAGE_NAME" ]; then
    pms_fail "Missing required option"
    usage
    exit 1
fi

[ -n "$ARTIFACT_NAME" ] || ARTIFACT_NAME=$(basename -- "$FILE_PATH")
RELEASE_URL_RESOLVED="${URL_OVERRIDE:-${RELEASE_URL:-}}"

TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/pms-release.XXXXXX")
trap 'rm -rf -- "$TMP_DIR"' EXIT

if [ -n "$NOTES_FILE" ]; then
    PUBLISH_NOTES="$NOTES_FILE"
    PREFLIGHT_NOTES_ARGS=(--notes "$NOTES_FILE")
else
    PUBLISH_NOTES="$TMP_DIR/notes.md"
    PREFLIGHT_NOTES_ARGS=(--notes-out "$PUBLISH_NOTES")
fi

# Preflight exits 1 on hard errors and prints the notes preview.
PRE_ARGS=(--file "$FILE_PATH" --version "$VERSION" --project "$PROJECT_NAME"
    --package "$PACKAGE_NAME" --artifact-name "$ARTIFACT_NAME"
    --os "$OS_NAME" --arch "$ARCH_NAME")
if [ -n "$URL_OVERRIDE" ]; then
    PRE_ARGS+=(--url "$URL_OVERRIDE")
fi
bash "$SCRIPT_DIR/preflight.sh" "${PRE_ARGS[@]}" "${PREFLIGHT_NOTES_ARGS[@]}" || exit 1

if [ "$MODE" = "check" ]; then
    printf '\nCheck only: nothing was uploaded.\n'
    exit 0
fi

TC_DIR=$(pms_find_toolchain) || {
    pms_fail "Release scripts vanished between preflight and upload; set PMS_RELEASER_HOME."
    exit 1
}

if [ "$MODE" = "dry-run" ]; then
    printf '\nDry run: no request will be sent.\n'
    printf 'ACCESS_TOKEN=%s RELEASE_URL=%s \\\n' "<set, hidden>" "'$RELEASE_URL_RESOLVED'"
    printf '  bash %q %q %q %q %q %q %q %q %q\n' \
        "$TC_DIR/pms-releaser.sh" "$FILE_PATH" "$VERSION" "$PROJECT_NAME" \
        "$PACKAGE_NAME" "$ARTIFACT_NAME" "$OS_NAME" "$ARCH_NAME" "$PUBLISH_NOTES"
    printf '\nNotes file: %s\n' "$PUBLISH_NOTES"
    exit 0
fi

# One non-idempotent POST: confirm once when a human is driving. Agents and CI
# run without a terminal and pass --yes.
if [ "$YES" != 1 ] && [ -t 0 ]; then
    printf '\nPublish %s (%s) to %s / %s at %s? [y/N] ' \
        "$VERSION" "$FILE_PATH" "$PROJECT_NAME" "$PACKAGE_NAME" "$RELEASE_URL_RESOLVED"
    read -r REPLY || REPLY=""
    case "$REPLY" in
        y | Y | yes | YES) ;;
        *) printf 'Aborted; nothing was uploaded.\n'; exit 1 ;;
    esac
fi

printf '\nPublishing...\n'
STATUS=0
# The eighth argument supplies resolved notes, so the wrapper skips its own
# collection and uploads exactly what preflight showed.
bash "$TC_DIR/pms-releaser.sh" "$FILE_PATH" "$VERSION" "$PROJECT_NAME" \
    "$PACKAGE_NAME" "$ARTIFACT_NAME" "$OS_NAME" "$ARCH_NAME" "$PUBLISH_NOTES" || STATUS=$?
if [ "$STATUS" -eq 0 ]; then
    printf '\n✅ Done: %s released as %s/%s (%s/%s).\n' \
        "$VERSION" "$PROJECT_NAME" "$PACKAGE_NAME" "$OS_NAME" "$ARCH_NAME"
    printf '   Verify the release in PMS; the server response above is the only source of truth.\n'
    exit 0
fi

printf '\n❌ Upload failed (exit %d).\n' "$STATUS"
printf '   This POST is not idempotent: do NOT rerun until you confirm in PMS that no release was created.\n'
printf '   HTML in the response -> RELEASE_URL is the web UI, not the API endpoint.\n'
printf '   401/403 -> ACCESS_TOKEN is missing, wrong, or expired.\n'
printf '   5xx / HTTP 000 -> server or network problem; check PMS before resending.\n'
exit 1
