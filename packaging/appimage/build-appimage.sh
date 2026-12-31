#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 NewPipe e.V. <https://newpipe-ev.de>
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Wraps a native aarch64 jpackage app image as an AppImage.
#
# Usage:
#   packaging/appimage/build-appimage.sh <app-image> <version> <output-directory> \
#       <appimagetool> <type2-runtime>

set -euo pipefail

APP_IMAGE=${1:?usage: build-appimage.sh <app-image> <version> <output-directory> <appimagetool> <type2-runtime>}
VERSION=${2:?usage: build-appimage.sh <app-image> <version> <output-directory> <appimagetool> <type2-runtime>}
OUT=${3:?usage: build-appimage.sh <app-image> <version> <output-directory> <appimagetool> <type2-runtime>}
APPIMAGETOOL=${4:?usage: build-appimage.sh <app-image> <version> <output-directory> <appimagetool> <type2-runtime>}
RUNTIME=${5:?usage: build-appimage.sh <app-image> <version> <output-directory> <appimagetool> <type2-runtime>}

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
ARCH=$(uname -m)
APPDIR="$OUT/NP-Desktop.AppDir"
OUTPUT="$OUT/np-desktop-$VERSION-$ARCH.AppImage"

fail() {
    echo "build-appimage: $*" >&2
    exit 1
}

[ "$ARCH" = aarch64 ] || fail "AppImage is built natively for aarch64 (found $ARCH)"
[ -d "$APP_IMAGE" ] || fail "app image not found: $APP_IMAGE"
[ -x "$APP_IMAGE/bin/NP-Desktop" ] || fail "app image has no bin/NP-Desktop"
[ -f "$APP_IMAGE/lib/app/desktopApp.jar" ] || fail "app image has no desktopApp.jar"
[ -x "$APPIMAGETOOL" ] || fail "appimagetool is not executable: $APPIMAGETOOL"
[ -x "$RUNTIME" ] || fail "AppImage type 2 runtime is not executable: $RUNTIME"

mkdir -p "$OUT"
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/lib/np-desktop" \
    "$APPDIR/usr/share/icons/hicolor/256x256/apps" \
    "$APPDIR/usr/share/licenses/np-desktop"
cp -a "$APP_IMAGE/." "$APPDIR/usr/lib/np-desktop/"
cp "$ROOT/LICENSE" "$APPDIR/usr/share/licenses/np-desktop/LICENSE"
cp "$ROOT/desktopApp/src/main/resources/app-icon.png" \
    "$APPDIR/np-desktop.png"
cp "$ROOT/desktopApp/src/main/resources/app-icon.png" \
    "$APPDIR/usr/share/icons/hicolor/256x256/apps/np-desktop.png"
cp "$HERE/np-desktop.desktop" "$APPDIR/np-desktop.desktop"
cp "$HERE/AppRun" "$APPDIR/AppRun"
chmod 755 "$APPDIR/AppRun"

if command -v desktop-file-validate >/dev/null 2>&1; then
    desktop-file-validate "$APPDIR/np-desktop.desktop"
fi

SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-$(date +%s)} \
    APPIMAGE_EXTRACT_AND_RUN=1 \
    APPIMAGETOOL_RUNTIME_FILE="$RUNTIME" \
    ARCH=aarch64 VERSION="$VERSION" \
    "$APPIMAGETOOL" --no-appstream "$APPDIR" "$OUTPUT"

[ -s "$OUTPUT" ] || fail "appimagetool did not create $OUTPUT"
chmod 755 "$OUTPUT"
echo "build-appimage: $(du -h "$OUTPUT" | cut -f1) AppImage at $OUTPUT"
echo "$OUTPUT"
