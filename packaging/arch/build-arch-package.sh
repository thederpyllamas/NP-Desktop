#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 NewPipe e.V. <https://newpipe-ev.de>
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds the Arch Linux package of NP Desktop from a jpackage app image.
#
# Usage:
#   packaging/arch/build-arch-package.sh <app-image> <version> [output-directory]
#
# The package is built for the architecture of the build host (x86_64 or aarch64): the app
# image carries a JRE and the libVLC runtime for that architecture, so a package must never be
# assembled from another architecture's image.
#
# Environment:
#   ARCH_PACKAGE_PKGREL     package release number (default: 1)
#   ARCH_BUILD_IMAGE        container image (default: archlinux:latest, or
#                           menci/archlinuxarm:latest on aarch64)
#   ARCH_PACKAGE_CONTAINER  set to 0 to run makepkg directly on an Arch Linux host instead of
#                           in a container; the host then needs base-devel, pacman-contrib, namcap
#                           and desktop-file-utils
#
# The build runs makepkg, lints with namcap, installs the package with pacman, runs the bundled
# libVLC smoke test against the installed payload and removes the package again. The smoke test
# is compiled on the build host, which has the JDK and the app image, so the Arch environment
# only needs the bundled JRE to run it.

set -euo pipefail

APP_IMAGE=${1:?usage: build-arch-package.sh <app-image> <version> [output-directory]}
VERSION=${2:?usage: build-arch-package.sh <app-image> <version> [output-directory]}
OUT=${3:-build/arch}

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
ARCH=$(uname -m)
PKGREL=${ARCH_PACKAGE_PKGREL:-1}

fail() {
    echo "build-arch-package: $*" >&2
    exit 1
}

case "$ARCH" in
    x86_64)
        IMAGE=${ARCH_BUILD_IMAGE:-archlinux:latest}
        ;;
    aarch64)
        # The official archlinux image is amd64 only. Arch Linux ARM is the aarch64
        # counterpart, and the distribution the ARM phone builds actually run on.
        IMAGE=${ARCH_BUILD_IMAGE:-menci/archlinuxarm:latest}
        ;;
    *)
        fail "unsupported architecture: $ARCH (only x86_64 and aarch64 packages exist)"
        ;;
esac

[ -d "$APP_IMAGE" ] || fail "app image not found: $APP_IMAGE"
[ -x "$APP_IMAGE/bin/NP-Desktop" ] || fail "app image has no bin/NP-Desktop: $APP_IMAGE"
command -v javac >/dev/null 2>&1 || fail "javac is required to compile the playback smoke test"
command -v ffmpeg >/dev/null 2>&1 || fail "ffmpeg is required to generate the playback test clip"

APP_IMAGE=$(cd "$APP_IMAGE" && pwd)
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
WORK="$OUT/pkgbuild"

# The build scratch is disposable but only remove its dedicated child, never the user's output
# directory (which can also contain the package from a previous run).
rm -rf "$WORK"
mkdir -p "$WORK/smoke/classes"
cp "$HERE/PKGBUILD" "$HERE/np-desktop" "$HERE/np-desktop.desktop" "$WORK/"
cp "$HERE/build-package.sh" "$WORK/build-package.sh"
cp "$ROOT/desktopApp/src/main/resources/app-icon.png" "$WORK/np-desktop.png"
cp "$ROOT/LICENSE" "$WORK/LICENSE"
chmod +x "$WORK/np-desktop" "$WORK/build-package.sh"

echo "build-arch-package: compiling the playback smoke test"
javac -cp "$APP_IMAGE/lib/app/*" -d "$WORK/smoke/classes" \
    "$ROOT/packaging/linux/smoke/VlcBundleSmoke.java"

ffmpeg -y -loglevel error \
    -f lavfi -i testsrc=duration=4:size=320x240:rate=30 \
    -f lavfi -i sine=frequency=440:duration=4 \
    -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -shortest \
    "$WORK/smoke/test.mp4"

export NP_DESKTOP_VERSION="$VERSION"
export NP_DESKTOP_PKGREL="$PKGREL"
export NP_DESKTOP_APP_IMAGE="$APP_IMAGE"
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(date +%s)}"
# The scratch directory is a bind mount. Creating the build user with the caller's UID and GID
# keeps every file the container writes owned by the caller, so the finished package can be
# collected and the scratch directory removed without root on the host.
export NP_DESKTOP_UID="$(id -u)"
export NP_DESKTOP_GID="$(id -g)"

echo "build-arch-package: packaging $VERSION-$PKGREL for $ARCH in $WORK"

if [ "${ARCH_PACKAGE_CONTAINER:-1}" = "1" ]; then
    command -v docker >/dev/null 2>&1 ||
        fail "docker is required; set ARCH_PACKAGE_CONTAINER=0 on an Arch Linux host"
    # The runner architecture and Arch container architecture must match because the app image
    # contains native JRE and libVLC binaries. GitHub's hosted ARM runner runs the aarch64 image
    # natively, while an Arch Linux host can opt out of Docker explicitly with ARCH_PACKAGE_CONTAINER=0.
    if ! docker run --rm \
        -v "$WORK:/pkg" \
        -v "$APP_IMAGE:/app-image:ro" \
        -e NP_DESKTOP_VERSION \
        -e NP_DESKTOP_PKGREL \
        -e NP_DESKTOP_APP_IMAGE=/app-image \
        -e NP_DESKTOP_UID \
        -e NP_DESKTOP_GID \
        -e NP_DESKTOP_DISABLE_PACMAN_SANDBOX=1 \
        -e SOURCE_DATE_EPOCH \
        -w /pkg \
        "$IMAGE" bash /pkg/build-package.sh; then
        fail "package build in $IMAGE failed; use an Arch Linux host with ARCH_PACKAGE_CONTAINER=0 to build directly"
    fi
else
    command -v makepkg >/dev/null 2>&1 || fail "makepkg not found on this host"
    ( cd "$WORK" && bash ./build-package.sh )
fi

PACKAGE=$(find "$WORK" -maxdepth 1 -name "np-desktop-${VERSION}-${PKGREL}-${ARCH}.pkg.tar.zst" \
    -print -quit)
[ -n "$PACKAGE" ] || fail "makepkg produced no package in $WORK"

mv -f "$PACKAGE" "$OUT/"
echo "build-arch-package: $(du -h "$OUT/$(basename "$PACKAGE")" | cut -f1) package at $OUT/$(basename "$PACKAGE")"
echo "$OUT/$(basename "$PACKAGE")"
