# Desktop Packaging

The release workflows build the Windows MSI and the Linux DEB, portable tarball, Flatpak and Arch
packages (x86_64 and aarch64). This document describes the local equivalents and the inputs they
need.

## Linux: DEB and portable tarball

Requirements: JDK 21, `patchelf` **0.19.3 or newer**, `libvlc5`/`libvlccore9`/`vlc-plugin-base`,
`file`, `ffmpeg`. On Ubuntu 22.04 the packaged `patchelf` is 0.14 and corrupts RELR relocations in
modern libraries; install the 0.19.3 static build instead.

```bash
# 1. Build the portable playback runtime from the system VLC installation.
packaging/linux/build-vlc-runtime.sh build/vlc-runtime

# 2. Build the app image and the DEB with that runtime embedded.
./gradlew :desktopApp:packageReleaseDeb :desktopApp:createReleaseDistributable \
  -PvlcPrefix="$PWD/build/vlc-runtime"

# 3. Package the app image exactly like the release workflow.
tar --sort=name --mtime="@$(git log -1 --format=%ct)" --owner=0 --group=0 \
  --numeric-owner -czf np-desktop-0.26.0-linux-x64.tar.gz \
  -C desktopApp/build/compose/binaries/main-release/app/* .

# 4. Verify that the runtime loads and plays without a system VLC.
packaging/linux/smoke-test-vlc.sh desktopApp/build/compose/binaries/main-release/app/*
```

Without `-PvlcPrefix`, `VLC_HOME`, or the Gradle `vlc-setup` cache, the build removes
`desktopApp/src/main/resources/vlc-runtime.zip` and the app image falls back to a system libVLC.
Release builds must always pass `-PvlcPrefix`.

## Linux: Flatpak

Requirements: `flatpak`. The `org.freedesktop.Platform//26.08` runtime is required to install
and smoke-test the bundle, but not to export it. The app image must already contain the JRE and
libVLC.

```bash
packaging/flatpak/build-flatpak.sh \
  desktopApp/build/compose/binaries/main-release/app/* \
  0.26.0 build/flatpak
```

The script exports the app image plus the desktop file, icon and AppStream metadata, then writes
`build/flatpak/np-desktop-0.26.0-x86_64.flatpak`. It does not need `flatpak-builder` because the
self-contained app image is copied into `/app`.

### Signing

The bundle is unsigned unless `FLATPAK_GPG_KEY_ID` points at a key in `FLATPAK_GPG_HOME`
(default `~/.gnupg`). With a key the script signs the bundle and exports the public key as
`build/flatpak/io.github.tauseef666_ctrl.NP_Desktop.gpg`; installers can then verify it with
`flatpak install --gpg-file=...`. Set `FLATPAK_REPO_URL` to the public URL of a repository you
host to additionally write a signed OSTree repo and a matching `.flatpakrepo` file, which enables
updates through `flatpak update`. The release workflow imports `FLATPAK_GPG_PRIVATE_KEY` when that
secret exists; without it the release still succeeds and publishes the unsigned bundle.

### Smoke test

```bash
flatpak install --user -y build/flatpak/np-desktop-0.26.0-x86_64.flatpak
flatpak run --command=sh io.github.tauseef666_ctrl.NP_Desktop -c \
  'test -x /app/bin/np-desktop && ls /app/lib/app/*.jar'
flatpak uninstall --user -y io.github.tauseef666_ctrl.NP_Desktop
```

The release workflow installs the runtime, imports the bundle, checks the exported desktop and
metainfo files and the bundled jars, and uninstalls it again. A full playback test still needs a
display and audio server.

## Linux: Arch package (x86_64 and aarch64)

Requirements: a jpackage app image for the target architecture, JDK 21 (only for the playback
smoke test, which is compiled on the build host), `ffmpeg`, and Docker. `makepkg`, namcap and the
pacman install test run in `archlinux:latest` on x86_64 and in `menci/archlinuxarm:latest` on
aarch64. Packages are built natively for the build host: the app image, its JRE and the libVLC
runtime are architecture specific, so an x86_64 package is never assembled from an aarch64 image.

```bash
bash packaging/arch/build-arch-package.sh \
  desktopApp/build/compose/binaries/main-release/app/NP-Desktop 0.26.0 build/arch
```

The script copies `packaging/arch/PKGBUILD` and its local sources into `build/arch/pkgbuild`, fills
in the version, compiles the playback smoke test, and runs `makepkg` as the unprivileged `builder`
user. Before the build it refreshes `sha256sums` with `updpkgsums`; afterwards it lints with
namcap (the `rpath` and `runpath` rules are excluded, because the bundled runtime resolves its
libraries relative to itself), checks the package metadata and file list, installs it with
pacman, validates the desktop entry, starts the bundled JRE, plays the test clip with the bundled
libVLC without a system VLC, and removes the test installation again. The result is
`build/arch/np-desktop-<version>-1-<arch>.pkg.tar.zst`.

The package installs:

| Path | Contents |
| --- | --- |
| `/usr/lib/np-desktop` | the complete app image (JRE, libVLC runtime, jars) |
| `/usr/bin/np-desktop` | launcher script |
| `/usr/share/applications/np-desktop.desktop` | desktop entry |
| `/usr/share/icons/hicolor/256x256/apps/np-desktop.png` | application icon |
| `/usr/share/licenses/np-desktop/LICENSE` | license text |

Environment for the script:

| Variable | Effect |
| --- | --- |
| `ARCH_PACKAGE_PKGREL` | package release number (default `1`) |
| `ARCH_BUILD_IMAGE` | override the container image |
| `ARCH_PACKAGE_CONTAINER=0` | run makepkg directly on an Arch Linux host instead of Docker (the host then needs `base-devel`, `pacman-contrib`, `namcap` and `desktop-file-utils`) |

Because pacman owns `/usr/lib/np-desktop`, the in-app updater never replaces the installed files;
upgrades are `pacman -U` of the newer package.

### Phone and touch layout

The app image carries the desktop UI, which on a phone-sized portrait display switches itself to
the touch layout: a bottom navigation bar with a "More" sheet, 48dp/56dp tap targets, an icon
search button in the home toolbar and a window that opens at the size of the screen. The layout
decision lives in `DeviceForm` (`shared/src/commonMain/kotlin/net/newpipe/app/ui/DeviceForm.kt`)
and is forced with `NP_FORM=phone`, `NP_FORM=desktop` or `NP_FORM=tv`.

## Windows: MSI

Requirements: JDK 21 and a VLC installation (`VLC_HOME` or the Gradle `vlc-setup` cache).

```powershell
./gradlew.bat :desktopApp:packageMsi
```

The MSI lands in `desktopApp/build/compose/binaries/main/msi/`. The workflow installs VLC with
Chocolatey, sets `VLC_HOME`, and publishes the MSI plus `checksums-windows-sha256.txt`.

## SBOM and checksums

The release workflows generate CycloneDX SBOMs with Syft and SHA-256 checksums for every
artifact. The Linux checksum file covers the DEB, tarball, Flatpak, Arch package and SBOM; the
aarch64 checksum file (`checksums-linux-aarch64-sha256.txt`) covers the Arch Linux ARM package;
the Windows file covers the MSI and SBOM. Verify with:

```bash
sha256sum -c checksums-linux-sha256.txt
```
