#!/usr/bin/env bash
# Requires Clang 18 and ccache 4. No NDK or JDK download.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export WORK="$root/work" CCACHE_DIR="$root/cache" CCACHE_CONFIGPATH="$root/ccache.conf"
touch "$CCACHE_CONFIGPATH"
export JBR_LINE=21 RUNTIME_PATCHES=0
keys() { env "$@" bash .github/scripts/cache-keys.sh | grep -E '(_key|_prefix)='; }
base=$(keys)
check_changes() {
  local expected=$1 actual updated
  shift
  updated=$(keys "$@")
  actual=$(comm -23 <(echo "$base" | sort) <(echo "$updated" | sort) | cut -d= -f1 | paste -sd, -)
  [[ $actual == "$expected" ]] || { echo "$*: expected $expected, got $actual"; exit 1; }
}
check_changes cc_key,cc_prefix,jdk_key JBR_LINE=25
check_changes cc_key,cc_prefix JBR_LINE=21 RUNTIME_PATCHES=1
check_changes cc_key,cc_prefix,ft_key,ndk_key NDK_VERSION=next
check_changes cc_key,cc_prefix,ft_key ANDROID_API=30
check_changes cc_key JBR_PIN=next
check_changes ft_key FREETYPE_VERSION=next
check_changes elf_key ELFC_PIN=next
check_changes pojav_key POJAV_PIN=next
check_changes cups_key CUPS_VERSION=next
echo 'PASS cache isolation'

source scripts/env.sh
source scripts/lib.sh
write_clang_wrapper "$WRAP_CC" cc
write_clang_wrapper "$WRAP_CXX" cxx
cd "$root"
export USE_CCACHE=1
"$WRAP_CC" --version | grep -F '(GCC)'
"$WRAP_CXX" --version | grep -F 'g++'
hits() { ccache --print-stats | awk '/^(direct|preprocessed)_cache_hit/ {n+=$2} END {print n+0}'; }
for lang in c cpp; do
  compiler=$WRAP_CC
  if [[ $lang == cpp ]]; then compiler=$WRAP_CXX; fi
  printf '#include "value.h"\nint f(void) { return VALUE; }\n' > "sample.$lang"
  echo '#define VALUE 1' > value.h
  args=(-c -Wno-unused-command-line-argument -fno-var-tracking-assignments "sample.$lang" -o sample.o)
  before=$(hits)
  "$compiler" "${args[@]}"
  file sample.o | grep -F 'ARM aarch64'
  mv sample.o original.o
  "$compiler" "${args[@]}"
  cmp sample.o original.o
  [[ $(hits) == $((before + 1)) ]]
  echo '#define VALUE 2' > value.h
  "$compiler" "${args[@]}"
  if cmp -s sample.o original.o; then echo "stale $lang object"; exit 1; fi
  USE_CCACHE=0 "$compiler" "${args[@]}"
  [[ $(hits) == $((before + 1)) ]]
  echo "PASS $lang cache hit, header invalidation and opt-out"
done
ccache --show-stats

# Reuse the populated cache, as the next Actions run would.
export GITHUB_STEP_SUMMARY="$root/summary" BUILD_START=$(date +%s)
export JRE_VARIANT=baseline IMAGE_SECONDS=189 VERIFY_RESULT=success
summary="$ANDROIDJBR_HOME/.github/scripts/build-summary.sh"
bash "$summary" >/dev/null
grep -F '33.33% (2 / 6)' "$GITHUB_STEP_SUMMARY"
grep -F '00:03:09' "$GITHUB_STEP_SUMMARY"
ccache --zero-stats
bash "$summary" >/dev/null
grep -F 'N/A (no cacheable calls)' "$GITHUB_STEP_SUMMARY"
"$WRAP_CXX" "${args[@]}"
bash "$summary" >/dev/null
grep -F '100.00% (1 / 1)' "$GITHUB_STEP_SUMMARY"
USE_CCACHE=0 IMAGE_SECONDS='' VERIFY_RESULT=skipped bash "$summary"
grep -F 'Disabled' "$GITHUB_STEP_SUMMARY"
grep -F 'Not run' "$GITHUB_STEP_SUMMARY"
echo 'PASS per-build ccache statistics and job summary'
