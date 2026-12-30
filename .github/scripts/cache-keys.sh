#!/usr/bin/env bash
# Emit paths and exact dependency identities for the hosted runner.
set -euo pipefail
source scripts/env.sh
source scripts/lib.sh
require_jbr_line

digest() { printf '%s\0' "$@" | sha256sum | cut -d' ' -f1; }
host="v1-${RUNNER_OS:-Linux}-${RUNNER_ARCH:-$(uname -m)}"
clang=$("$HOST_CLANG" --version)
ndk=$(digest "$NDK_VERSION" "$NDK_URL")
toolchain=$(digest "$ndk" "$clang" "$ANDROID_TARGET" "$ANDROID_API" "$(declare -f write_clang_wrapper)")
echo "ndk_path=$NDK"
echo "ndk_key=ndk-$host-$ndk"
echo "jdk_path=$BOOT_JDK"
echo "jdk_key=boot-$host-$(digest "$BOOT_JDK_VERSION" "$TEMURIN_URL")"
echo "cups_path=$CUPS_SRC"
echo "cups_key=cups-$host-$(digest "$CUPS_VERSION" "$CUPS_URL")"
echo "ft_path=$FREETYPE_PREFIX"
echo "ft_key=freetype-$host-$(digest "$toolchain" "$FREETYPE_VERSION" "$FREETYPE_URL" "$(sha256sum scripts/setup-toolchain.sh)")"
echo "elf_path=$ELFC"
echo "elf_key=elf-cleaner-$host-$(digest "$ELFC_REPO" "$ELFC_PIN" "$(c++ --version)" "$(sha256sum scripts/setup-toolchain.sh)")"
echo "pojav_path=$POJAV_BUILD"
echo "pojav_key=pojav-$host-$(digest "$POJAV_REPO" "$POJAV_PIN")"

# Only compiler objects may fall back to an older snapshot. ccache checks
# individual inputs again, including changed sources and included headers.
prefix="ccache-$host-jbr$JBR_LINE-${RUNTIME_PATCHES:-1}-$toolchain-"
patches=$(series_lines | while read -r patch; do sha256sum "$PATCH_DIR/$patch"; done)
echo "cc_prefix=$prefix"
echo "cc_key=$prefix$(digest "$JBR_PIN" "$patches" "$PRECOMPILED_HEADERS" "$DEBUG_LEVEL" "$(sha256sum scripts/03-configure.sh)")"
