#!/usr/bin/env bash
# AndroidJBR — download the external inputs (no build happens here).
#
#   ./scripts/fetch-deps.sh            # download everything missing
#   ./scripts/fetch-deps.sh --sources  # skip the big NDK/boot-JDK archives
#
# Everything lands under $WORK (work/ by default) and is reused on re-runs.
set -euo pipefail

_script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=env.sh
source "$_script_dir/env.sh"
# shellcheck source=lib.sh
source "$_script_dir/lib.sh"

sources_only=0
require_jbr_line
[ "${1:-}" = "--sources" ] && sources_only=1

mkdir -p "$WORK" "$OUT"

if [ "$sources_only" -eq 0 ]; then
  # --- Android NDK (only the sysroot + clang resource dir are used) --------
  if [ ! -d "$NDK_PREBUILT/sysroot" ]; then
    need_cmd curl; need_cmd unzip
    fetch "$NDK_URL" "$WORK/android-ndk-r${NDK_VERSION}-linux.zip"
    info "unpacking NDK r${NDK_VERSION}"
    unzip -q "$WORK/android-ndk-r${NDK_VERSION}-linux.zip" -d "$WORK/.ndk-unpack"
    mv "$WORK/.ndk-unpack/android-ndk-r${NDK_VERSION}" "$NDK"
    rmdir "$WORK/.ndk-unpack"
  else
    info "NDK already present: $NDK"
  fi

  # --- boot JDK (Temurin, host architecture) ------------------------------
  if [ ! -x "$BOOT_JDK/bin/jlink" ]; then
    [ -n "$TEMURIN_URL" ] || die "unsupported host architecture for Temurin download; set BOOT_JDK=<path> to an existing JDK 21"
    need_cmd curl; need_cmd tar
    fetch "$TEMURIN_URL" "$WORK/OpenJDK21U-jdk_linux.tar.gz"
    info "unpacking boot JDK ${BOOT_JDK_VERSION}"
    tar -xzf "$WORK/OpenJDK21U-jdk_linux.tar.gz" -C "$WORK"
    # the tarball expands to jdk-21.0.13+9, matching $BOOT_JDK
    [ -x "$BOOT_JDK/bin/jlink" ] || die "boot JDK did not unpack to $BOOT_JDK"
  else
    info "boot JDK already present: $BOOT_JDK"
  fi
fi

# --- freetype (cross-compiled by setup-toolchain.sh) -----------------------
if [ ! -d "$FREETYPE_SRC" ]; then
  need_cmd curl; need_cmd tar
  fetch "$FREETYPE_URL" "$WORK/freetype-${FREETYPE_VERSION}.tar.gz"
  tar -xzf "$WORK/freetype-${FREETYPE_VERSION}.tar.gz" -C "$WORK"
fi

# --- CUPS headers (configure --with-cups-include) --------------------------
# Only the source headers are used; nothing is built or linked from CUPS.
if [ ! -d "$CUPS_SRC" ]; then
  need_cmd curl; need_cmd tar
  fetch "$CUPS_URL" "$WORK/cups-${CUPS_VERSION}.tar.gz"
  tar -xzf "$WORK/cups-${CUPS_VERSION}.tar.gz" -C "$WORK"
fi

# --- PojavLauncher build repo: jre_override (fonts, fontconfig, dummy awt) -
need_cmd git
if [[ ! -d "$POJAV_BUILD/.git" ]]; then
  git clone --quiet --depth 1 --branch "$POJAV_BRANCH" "$POJAV_REPO" "$POJAV_BUILD"
  if [[ $(git -C "$POJAV_BUILD" rev-parse HEAD) != "$POJAV_PIN" ]]; then
    git -C "$POJAV_BUILD" fetch --quiet --depth 1 origin "$POJAV_PIN"
    git -C "$POJAV_BUILD" checkout --quiet --detach "$POJAV_PIN"
  fi
fi
[[ $(git -C "$POJAV_BUILD" rev-parse HEAD) == "$POJAV_PIN" ]] ||
  die "Pojav checkout does not match $POJAV_PIN; check POJAV_BUILD or POJAV_PIN"
[ -d "$POJAV_BUILD/jre_override/lib" ] || die "jre_override missing under $POJAV_BUILD"

# --- bionic sysroot extras: fontconfig / X11 headers -----------------------
# The NDK sysroot does not ship fontconfig or X11 headers.  java.desktop's
# configure/build needs fontconfig even in headless builds (libfontmanager),
# and the JBR21 X11 checks need the X11 header tree.  Copy only those header
# subtrees out of the host distro into $SYSROOT_EXTRA/include so host glibc
# headers never leak into the bionic build; 03-configure.sh points
# --with-fontconfig-include / --x-includes at it.
# Copy them INTO the sysroot (not just an -I dir): the build system only adds
# -I$FONTCONFIG_INCLUDE to some java.desktop libraries, while others
# (libawt/fontconfigmanager.c) rely on the sysroot's implicit /usr/include
# search path.  This mirrors the layout the JBR 21 device build was verified
# with.
# Refresh on every run: a cached sysroot may contain a partial X11 tree from an
# earlier (incomplete) package set.  Host headers win when present; a sysroot
# that already has them (e.g. a manually augmented local NDK) is left alone.
missing=()
mkdir -p "$ANDROID_SYSROOT/usr/include"
for d in fontconfig X11; do
  if [ -d "/usr/include/$d" ]; then
    rm -rf "$ANDROID_SYSROOT/usr/include/$d"
    cp -a "/usr/include/$d" "$ANDROID_SYSROOT/usr/include/"
  elif [ ! -d "$ANDROID_SYSROOT/usr/include/$d" ]; then
    missing+=("$d")
  fi
done
if [ "${#missing[@]}" -gt 0 ]; then
  die "missing host header trees: ${missing[*]}
  install them first, e.g. on Debian/Ubuntu:
    sudo apt-get install libfontconfig1-dev libx11-dev libxext-dev \
                         libxrender-dev libxrandr-dev libxi-dev libxtst-dev \
                         libxt-dev"
fi
info "fontconfig/X11 headers synced into the NDK sysroot"

# --- termux-elf-cleaner (built by setup-toolchain.sh) ---------------------
if [[ ! -x "$ELFC" && ! -d "$WORK/termux-elf-cleaner/.git" ]]; then
  need_cmd git
  info "cloning termux-elf-cleaner"
  git clone --quiet "$ELFC_REPO" "$WORK/termux-elf-cleaner"
  git -C "$WORK/termux-elf-cleaner" checkout --quiet "$ELFC_PIN"
fi

info "all external inputs are in place under $WORK"
