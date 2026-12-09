#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="SideTerm"
CONFIG="release"
RUN_AFTER_BUILD=false

for arg in "$@"; do
    case "$arg" in
        --debug)
            CONFIG="debug"
            ;;
        --release)
            CONFIG="release"
            ;;
        --run)
            RUN_AFTER_BUILD=true
            ;;
        -h|--help)
            echo "Usage: ./build.sh [--release|--debug] [--run]"
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Usage: ./build.sh [--release|--debug] [--run]" >&2
            exit 1
            ;;
    esac
done

echo "==> Building ${APP_NAME} (${CONFIG})..."
cd "$SCRIPT_DIR"
swift build -c "$CONFIG"

BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
EXECUTABLE="${BIN_DIR}/${APP_NAME}"

if [[ ! -f "$EXECUTABLE" ]]; then
    echo "Error: Built executable not found at ${EXECUTABLE}" >&2
    exit 1
fi

BUILD_DIR="${SCRIPT_DIR}/build"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$EXECUTABLE" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"
cp "${SCRIPT_DIR}/Info.plist" "${CONTENTS_DIR}/Info.plist"
printf 'APPL????' > "${CONTENTS_DIR}/PkgInfo"

# Record git commit and source checkout path in the built bundle's Info.plist for in-app updates.
GIT_COMMIT="$(git -C "$SCRIPT_DIR" rev-parse HEAD 2>/dev/null || true)"
GIT_SHORT_COMMIT="$(git -C "$SCRIPT_DIR" rev-parse --short HEAD 2>/dev/null || true)"
if [[ -x /usr/libexec/PlistBuddy ]]; then
    if [[ -n "$GIT_COMMIT" ]]; then
        /usr/libexec/PlistBuddy -c "Add :SideTermCommitSHA string ${GIT_COMMIT}" "${CONTENTS_DIR}/Info.plist" 2>/dev/null \
            || /usr/libexec/PlistBuddy -c "Set :SideTermCommitSHA ${GIT_COMMIT}" "${CONTENTS_DIR}/Info.plist"
    fi
    if [[ -n "$GIT_SHORT_COMMIT" ]]; then
        /usr/libexec/PlistBuddy -c "Add :SideTermCommitShort string ${GIT_SHORT_COMMIT}" "${CONTENTS_DIR}/Info.plist" 2>/dev/null \
            || /usr/libexec/PlistBuddy -c "Set :SideTermCommitShort ${GIT_SHORT_COMMIT}" "${CONTENTS_DIR}/Info.plist"
    fi
    /usr/libexec/PlistBuddy -c "Add :SideTermSourceDir string ${SCRIPT_DIR}" "${CONTENTS_DIR}/Info.plist" 2>/dev/null \
        || /usr/libexec/PlistBuddy -c "Set :SideTermSourceDir ${SCRIPT_DIR}" "${CONTENTS_DIR}/Info.plist"
fi

# Bundle AppIcon.png (used in Settings header) and compile multi-resolution AppIcon.icns for macOS Finder/Spotlight.
ICON_SRC="${SCRIPT_DIR}/Assets/AppIcon.png"
if [[ -f "$ICON_SRC" ]]; then
    cp "$ICON_SRC" "${RESOURCES_DIR}/AppIcon.png"
    if command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
        ICONSET_DIR="${BUILD_DIR}/AppIcon.iconset"
        rm -rf "$ICONSET_DIR"
        mkdir -p "$ICONSET_DIR"
        sips -z 16 16     "$ICON_SRC" --out "${ICONSET_DIR}/icon_16x16.png"      >/dev/null
        sips -z 32 32     "$ICON_SRC" --out "${ICONSET_DIR}/icon_16x16@2x.png"   >/dev/null
        sips -z 32 32     "$ICON_SRC" --out "${ICONSET_DIR}/icon_32x32.png"      >/dev/null
        sips -z 64 64     "$ICON_SRC" --out "${ICONSET_DIR}/icon_32x32@2x.png"   >/dev/null
        sips -z 128 128   "$ICON_SRC" --out "${ICONSET_DIR}/icon_128x128.png"    >/dev/null
        sips -z 256 256   "$ICON_SRC" --out "${ICONSET_DIR}/icon_128x128@2x.png" >/dev/null
        sips -z 256 256   "$ICON_SRC" --out "${ICONSET_DIR}/icon_256x256.png"    >/dev/null
        sips -z 512 512   "$ICON_SRC" --out "${ICONSET_DIR}/icon_256x256@2x.png" >/dev/null
        sips -z 512 512   "$ICON_SRC" --out "${ICONSET_DIR}/icon_512x512.png"    >/dev/null
        cp "$ICON_SRC"                      "${ICONSET_DIR}/icon_512x512@2x.png"
        iconutil -c icns "$ICONSET_DIR" -o "${RESOURCES_DIR}/AppIcon.icns"
        rm -rf "$ICONSET_DIR"
    fi
fi

# Copy SwiftPM resource bundles (e.g. KeyboardShortcuts_KeyboardShortcuts.bundle)
# into both Contents/Resources and the bundle root so Bundle.module resolves reliably.
shopt -s nullglob
for bundle in "${BIN_DIR}"/*.bundle; do
    bundle_name="$(basename "$bundle")"
    cp -R "$bundle" "${RESOURCES_DIR}/${bundle_name}"
done
shopt -u nullglob

# Ad-hoc sign without App Sandbox entitlements so login shells retain full filesystem/Homebrew/SSH access.
if command -v codesign >/dev/null 2>&1; then
    echo "==> Ad-hoc signing ${APP_BUNDLE}..."
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "==> Successfully built ${APP_BUNDLE}"

if [[ "$RUN_AFTER_BUILD" == true ]]; then
    echo "==> Launching ${APP_BUNDLE}..."
    open "$APP_BUNDLE"
fi
