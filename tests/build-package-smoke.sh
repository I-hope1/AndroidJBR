#!/usr/bin/env bash
# Offline boundary test for the actual build/package drivers. No NDK downloads,
# cross compilation or Android device required. Use: bash tests/build-package-smoke.sh
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export LC_ALL=C

fixture() {
  local d=$1
  mkdir -p "$d/bin" "$d/work" "$d/jbr/build/images/jdk/lib/server" \
    "$d/jbr/build/images/jdk/jmods" "$d/jbr/build/images/jdk/bin" \
    "$d/ft/lib" "$d/pojav/jre_override/lib" "$d/boot/bin" "$d/home" "$d/out"
  touch "$d/jbr/build/spec.gmk" "$d/jbr/build/images/jdk/jmods/java.base.jmod"
  printf 'JAVA_VERSION="21.0.11"\nOS_ARCH="aarch64"\n' > "$d/jbr/build/images/jdk/release"
  printf '\177ELFfixture\nAllowEnhancedClassRedefinition\n' > "$d/jbr/build/images/jdk/lib/server/libjvm.so"
  # Exercise the marker check with a large strings stream under pipefail.
  awk 'BEGIN { for (i = 0; i < 30000; i++) print "fixture-string-" i }' >> "$d/jbr/build/images/jdk/lib/server/libjvm.so"
  printf '\177ELFjava\n' > "$d/jbr/build/images/jdk/bin/java"
  chmod +x "$d/jbr/build/images/jdk/bin/java"
  printf '\177ELFfreetype\n' > "$d/ft/lib/libfreetype.so"
  printf 'overlay\n' > "$d/pojav/jre_override/lib/override.txt"
  cat > "$d/bin/make" <<'MOCK'
#!/usr/bin/env bash
set -eu
[[ ${ANDROID_BUILD:-} == 1 && ! -v CFLAGS && ! -v CXXFLAGS && ! -v LDFLAGS ]]
[[ $* == 'JOBS=3 images' || $* == 'JOBS=3 clean images' ]]
printf '%s\n' "$*" > "$FIXTURE/make-args"
MOCK
  cat > "$d/bin/file" <<'MOCK'
#!/usr/bin/env bash
if grep -aq wrong-arch "${!#}"; then
  echo 'ELF 64-bit LSB shared object, x86-64'
else
  echo 'ELF 64-bit LSB shared object, ARM aarch64'
fi
MOCK
  cat > "$d/bin/readelf" <<'MOCK'
#!/usr/bin/env bash
printf 'Android\n'
MOCK
  cat > "$d/bin/strip" <<'MOCK'
#!/usr/bin/env bash
[[ $1 == --strip-unneeded ]]
shift
for f; do [[ -f $f ]] || exit 1; done
MOCK
  cat > "$d/boot/bin/jlink" <<'MOCK'
#!/usr/bin/env bash
set -eu
while (($#)); do
  case $1 in
    --module-path) modules=$2; shift ;;
    --output) output=$2; shift ;;
    --release-info=*) release=${1#*=} ;;
    --add-modules) [[ $2 == java.base,* ]]; shift ;;
  esac
  shift
done
[[ -f $modules/java.base.jmod && -f $release ]]
printf '%s\n' "$modules" > "$FIXTURE/jlink-source"
mkdir -p "$output/lib/server" "$output/bin"
cp "${modules%/jmods}/lib/server/libjvm.so" "$output/lib/server/"
cp "${modules%/jmods}/bin/java" "$output/bin/"
cp "$release" "$output/release"
for lib in java jli instrument; do
  printf 'mock library\n' > "$output/lib/lib$lib.so"
done
printf '\177ELFaux\n' > "$output/lib/aux with spaces.so"
printf 'xxELF-not-at-start\n' > "$output/lib/not-elf.txt"
printf '\177E\000LF\n' > "$output/lib/nul-not-elf.txt"
MOCK
  cat > "$d/bin/elf-cleaner" <<'MOCK'
#!/usr/bin/env bash
set -eu
[[ $1 == --api-level && $2 == 21 ]]
shift 2
for f; do
  [[ -f $f && $f == "$FIXTURE/out/stage-jre/"* ]] || exit 1
  printf '%s\n' "${f#"$FIXTURE/out/stage-jre/"}" >> "$FIXTURE/cleaned-files"
done
MOCK
  chmod +x "$d/bin/"* "$d/boot/bin/jlink"
}

run_driver() {
  local d=$1 script=$2
  shift 2
  # Only synthetic values, even when the old driver accidentally prints env.
  env -i PATH="$d/bin:/usr/bin:/bin" HOME="$d/home" LC_ALL=C \
    FIXTURE="$d" WORK="$d/work" OUT="$d/out" JBR_SRC="$d/jbr" BUILD_DIR="$d/jbr/build" \
    FREETYPE_PREFIX="$d/ft" POJAV_BUILD="$d/pojav" BOOT_JDK="$d/boot" \
    ELFC="$d/bin/elf-cleaner" HOST_STRIP="$d/bin/strip" JOBS=3 \
    CFLAGS=synthetic-c CXXFLAGS=synthetic-cxx LDFLAGS=synthetic-ld \
    JBR_LINE="${test_line:-21}" JRE_VARIANT="${test_variant:-baseline}" "$repo/scripts/$script" "$@"
}

build_case() {
  local d="$root/build"
  fixture "$d"
  run_driver "$d" 04-build.sh >/dev/null 2>&1 || return 1
  [[ $(cat "$d/make-args") == 'JOBS=3 images' ]] || return 1
  ! grep -q 'synthetic-' "$d/work/build-jbr21.log" || return 1
  run_driver "$d" 04-build.sh --clean >/dev/null 2>&1 || return 1
  [[ $(cat "$d/make-args") == 'JOBS=3 clean images' ]]
}

package_case() {
  local d="$root/package with spaces"
  fixture "$d"
  local image="$d/jbr/build/images/jdk"
  local before after
  before=$(cd "$image" && find . -type f -print0 | sort -z | xargs -0 sha256sum)
  run_driver "$d" 05-package-jre.sh > "$d/package.log" 2>&1 || { tail -20 "$d/package.log" >&2; return 1; }
  after=$(cd "$image" && find . -type f -print0 | sort -z | xargs -0 sha256sum)
  [[ "$before" == "$after" ]] || return 1
  [[ $(cat "$d/jlink-source") == "$image/jmods" && ! -e "$d/out/stage-jdk" ]] || return 1
  [[ $(sort "$d/cleaned-files") == $'bin/java\nlib/aux with spaces.so\nlib/libfreetype.so\nlib/server/libjvm.so' ]] || return 1
  ( cd "$d/out" && sha256sum -c SHA256SUMS.txt ) || return 1
  run_driver "$d" verify-jre.sh || return 1
  mkdir "$d/extract"
  tar -xJf "$d/out/"*.tar.xz -C "$d/extract" || return 1
  cmp "$image/release" "$d/extract/release" || return 1
  cmp "$d/ft/lib/libfreetype.so" "$d/extract/lib/libfreetype.so" || return 1
  cmp "$d/pojav/jre_override/lib/override.txt" "$d/extract/lib/override.txt" || return 1
  cmp "$image/lib/server/libjvm.so" "$d/extract/lib/server/libjvm.so"
}

verify_case() {
  local d="$root/verify" test_line=25 test_variant=runtime
  fixture "$d"
  local release="$d/jbr/build/images/jdk/release"
  # Valid checksum and filename, but fixture still targets Java 21.
  run_driver "$d" 05-package-jre.sh > "$d/package.log" 2>&1 || return 1
  if run_driver "$d" verify-jre.sh 2>/dev/null; then return 1; fi
  sed -i 's/21.0.11/25.0.5/' "$release"
  run_driver "$d" 05-package-jre.sh > "$d/package.log" 2>&1 || return 1
  run_driver "$d" verify-jre.sh || return 1
  local archives=("$d/out"/jre25-*-runtime.tar.xz)
  [[ -f ${archives[0]} ]] || return 1
  cp "${archives[0]}" "$d/original.tar.xz" || return 1
  mkdir "$d/unpacked"
  tar -xJf "${archives[0]}" -C "$d/unpacked" || return 1
  echo invalid > "$d/out/SHA256SUMS.txt"
  if run_driver "$d" verify-jre.sh 2>/dev/null; then return 1; fi
  local fault
  for fault in arch permission library elf; do
    case $fault in
      arch) sed -i 's/aarch64/x86_64/' "$d/unpacked/release" ;;
      permission) chmod -x "$d/unpacked/bin/java" ;;
      library) rm "$d/unpacked/lib/libinstrument.so" ;;
      elf) echo wrong-arch > "$d/unpacked/lib/server/libjvm.so" ;;
    esac
    (cd "$d/out" && tar -cJf "${archives[0]}" -C "$d/unpacked" . &&
      sha256sum jre*.tar.xz > SHA256SUMS.txt) || return 1
    if run_driver "$d" verify-jre.sh 2>/dev/null; then
      echo "verifier accepted $fault failure"
      return 1
    fi
    tar -xJf "$d/original.tar.xz" -C "$d/unpacked" || return 1
  done
}

cleaner_failure_case() {
  local d="$root/cleaner-failure"
  fixture "$d"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$d/bin/elf-cleaner"
  if run_driver "$d" 05-package-jre.sh > "$d/package.log" 2>&1; then
    return 1
  fi
  [[ ! -e "$d/out/SHA256SUMS.txt" ]]
}

failed=0
for test in build_case package_case verify_case cleaner_failure_case; do
  if "$test"; then printf 'PASS %s\n' "$test"; else printf 'FAIL %s\n' "$test"; failed=$((failed + 1)); fi
done
((failed == 0))
