#!/bin/bash
# Compatibility entrypoint: publish an artifact and an existing Markdown changelog.
set -e
set -o pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
exec bash "$SCRIPT_DIR/pms-publish.sh" "$@"
