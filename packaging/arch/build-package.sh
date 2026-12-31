#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 NewPipe e.V. <https://newpipe-ev.de>
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds and validates the Arch package inside an Arch Linux environment. Started by
# packaging/arch/build-arch-package.sh as root, either in an Arch Linux container or on an
# Arch Linux host.
#
# makepkg refuses to run as root, so the package is built by the unprivileged "builder" user.
# The installation and smoke tests run as root afterwards; without root the script stops after
# building the package.

set -euo pipefail

: "${NP_DESKTOP_VERSION:?NP_DESKTOP_VERSION is not set}"
: "${NP_DESKTOP_PKGREL:?NP_DESKTOP_PKGREL is not set}"
: "${NP_DESKTOP_APP_IMAGE:?NP_DESKTOP_APP_IMAGE is not set}"

DIR=$(cd "$(dirname "$0")" && pwd)
cd "$DIR"

# Pin the package extension so the release asset name is predictable.
export PKGEXT='.pkg.tar.zst'
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(date +%s)}"

BUILD_VARS=(
    NP_DESKTOP_VERSION="$NP_DESKTOP_VERSION"
    NP_DESKTOP_PKGREL="$NP_DESKTOP_PKGREL"
    NP_DESKTOP_APP_IMAGE="$NP_DESKTOP_APP_IMAGE"
    PKGEXT="$PKGEXT"
    SOURCE_DATE_EPOCH="$SOURCE_DATE_EPOCH"
)

fail() {
    echo "build-package: $*" >&2
    exit 1
}

# Some hosted Docker runners block Landlock and privilege changes used by pacman's downloader
# sandbox. Only disable it for container builds; local Arch host builds keep pacman's defaults.
PACMAN_SANDBOX_ARGS=()
if [ "${NP_DESKTOP_DISABLE_PACMAN_SANDBOX:-0}" = "1" ]; then
    PACMAN_SANDBOX_ARGS+=(--disable-sandbox)
fi

if [ "$(id -u)" -eq 0 ]; then
    echo "build-package: updating pacman and installing the build dependencies"
    pacman -Syu "${PACMAN_SANDBOX_ARGS[@]}" --noconfirm --needed --disable-download-timeout \
        base-devel pacman-contrib namcap desktop-file-utils util-linux shadow

    # Match the caller's UID/GID (passed by build-arch-package.sh) so files written through the
    # bind mount stay owned by the caller on the host.
    if ! id -u builder >/dev/null 2>&1; then
        groupadd -g "${NP_DESKTOP_GID:-1000}" builder 2>/dev/null || true
        useradd -u "${NP_DESKTOP_UID:-1000}" -g "${NP_DESKTOP_GID:-1000}" \
            -m -s /bin/bash builder || useradd -m -s /bin/bash builder
    fi
    chown -R builder "$DIR"

    echo "build-package: checking the local source checksums"
    runuser -u builder -- env "${BUILD_VARS[@]}" \
        bash -c 'cd "$1" && updpkgsums' _ "$DIR"

    echo "build-package: running makepkg"
    runuser -u builder -- env "${BUILD_VARS[@]}" \
        bash -c 'cd "$1" && makepkg --noconfirm --nodeps --force' _ "$DIR"

    PACKAGE=$(runuser -u builder -- env "${BUILD_VARS[@]}" \
        bash -c 'cd "$1" && makepkg --packagelist' _ "$DIR")
else
    echo "build-package: running makepkg"
    updpkgsums
    makepkg --noconfirm --nodeps --force
    PACKAGE=$(makepkg --packagelist)
fi

[ -n "$PACKAGE" ] || fail "makepkg did not report a package name"
[ -f "$PACKAGE" ] || fail "makepkg produced no package at $PACKAGE"

if [ "$(id -u)" -ne 0 ]; then
    echo "build-package: $(basename "$PACKAGE") built; installation validation needs root (run through build-arch-package.sh)"
    exit 0
fi

echo "build-package: linting the PKGBUILD and $(basename "$PACKAGE") with namcap"
# namcap's own exit status is not used as a gate: its error/warning classification in the output
# is. The bundled JRE and libVLC runtime resolve their libraries relative to the app image, so the
# rpath and runpath rules do not apply to a package that ships its own library tree; only the
# rules that matter for an Arch package are run.
env "${BUILD_VARS[@]}" namcap "$DIR/PKGBUILD" > "$DIR/namcap-pkgbuild.txt" || true
cat "$DIR/namcap-pkgbuild.txt"
namcap -r depends,directoryname,elffiles,emptydir,fileownership,hicoloricons,licensepkg,permissions,symlink,urlpkg \
    "$PACKAGE" > "$DIR/namcap-package.txt" || true
cat "$DIR/namcap-package.txt"
if grep -qE '^[^ ]+ E: ' "$DIR/namcap-pkgbuild.txt" "$DIR/namcap-package.txt"; then
    fail "namcap reported errors"
fi

echo "build-package: package metadata"
pacman -Qip "$PACKAGE"
pacman -Qlp "$PACKAGE" > "$DIR/filelist.txt"
head -n 30 "$DIR/filelist.txt"

echo "build-package: installing the package to verify its contents"
pacman -U "${PACMAN_SANDBOX_ARGS[@]}" --noconfirm --disable-download-timeout "$PACKAGE"

desktop-file-validate /usr/share/applications/np-desktop.desktop
test -x /usr/bin/np-desktop || fail "the launcher is missing"
test -x /usr/lib/np-desktop/bin/NP-Desktop || fail "the app image launcher is missing"
test -f /usr/lib/np-desktop/lib/app/desktopApp.jar || fail "the application jar is missing"
test -f /usr/share/applications/np-desktop.desktop || fail "the desktop entry is missing"
test -f /usr/share/icons/hicolor/256x256/apps/np-desktop.png || fail "the icon is missing"
test -f /usr/share/licenses/np-desktop/LICENSE || fail "the license is missing"

echo "build-package: the bundled runtime starts"
/usr/lib/np-desktop/lib/runtime/bin/java -version

echo "build-package: the bundled libVLC runtime plays without a system VLC"
# Run as the unprivileged build user as well: the extracted runtime stays owned by the caller on
# the host, and libVLC never sees the elevated environment.
runuser -u builder -- mkdir -p "$DIR/smoke/data" "$DIR/smoke/home"
runuser -u builder -- env -u VLC_PLUGIN_PATH -u NEWPIPE_VLC_PATH -u LD_LIBRARY_PATH \
    XDG_DATA_HOME="$DIR/smoke/data" HOME="$DIR/smoke/home" \
    /usr/lib/np-desktop/lib/runtime/bin/java \
    -cp "$DIR/smoke/classes:/usr/lib/np-desktop/lib/app/*" \
    VlcBundleSmoke "$DIR/smoke/test.mp4"
test -f "$DIR/smoke/data/NP-Desktop/vlc/libvlc.so" || fail "the bundled runtime was not extracted"
test -d "$DIR/smoke/data/NP-Desktop/vlc/plugins" || fail "the bundled plugins are missing"

echo "build-package: removing the test installation"
pacman -R --noconfirm np-desktop

echo "build-package: $(basename "$PACKAGE") built and verified"
