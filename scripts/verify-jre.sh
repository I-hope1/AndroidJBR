#!/usr/bin/env bash
# Check a packaged Android JRE without running target binaries on the host.
set -euo pipefail
_script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source "$_script_dir/env.sh"
source "$_script_dir/lib.sh"
require_jbr_line
export LC_ALL=C
cd "$OUT"
shopt -s nullglob
archives=(jre*-jbr-android-arm64-*.tar.xz)
(( ${#archives[@]} == 1 )) || die "expected exactly one JRE archive in $OUT"
archive=${archives[0]}
[[ $archive == jre"$JBR_LINE"-jbr-android-arm64-*.tar.xz ]] || die "wrong JBR archive: $archive"
# Check the archive itself even if the manifest also lists other release files.
checksum=$(sha256sum -- "$archive")
grep -Fxq -- "$checksum" SHA256SUMS.txt || die "checksum mismatch: $archive"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
tar -xJf "$archive" -C "$stage"
grep -Eq "^JAVA_VERSION=\"$JBR_LINE([.+-][^\"]*)?\"$" "$stage/release" || die "expected Java $JBR_LINE"
grep -Fxq 'OS_ARCH="aarch64"' "$stage/release" || die "expected OS_ARCH=aarch64"
[[ -x "$stage/bin/java" ]] || die "bin/java is not executable"
for path in bin/java lib/server/libjvm.so lib/libjava.so lib/libjli.so lib/libinstrument.so lib/libfreetype.so; do
  [[ -s "$stage/$path" ]] || die "missing or empty: $path"
  file -Lb "$stage/$path" | grep -q '^ELF 64-bit LSB .*ARM aarch64' || die "expected aarch64 ELF: $path"
done
info "verified $archive (Java $JBR_LINE, aarch64)"
