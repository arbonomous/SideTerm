#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="SideTerm"
SOURCE_APP="${SCRIPT_DIR}/build/${APP_NAME}.app"
DEST_APP="/Applications/${APP_NAME}.app"

echo "==> Stopping any running ${APP_NAME}..."
pkill "${APP_NAME}" 2>/dev/null || true

echo "==> Building release bundle..."
"${SCRIPT_DIR}/build.sh" --release

echo "==> Installing to ${DEST_APP}..."
rm -rf "$DEST_APP"
cp -R "$SOURCE_APP" "$DEST_APP"

echo "==> Launching ${DEST_APP}..."
open "$DEST_APP"

echo "==> Installed! You can also enable 'Start SideTerm at Login' in Settings (⌘,)."
