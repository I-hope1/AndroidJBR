#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

duration() { printf '%02d:%02d:%02d' "$(($1 / 3600))" "$(($1 / 60 % 60))" "$(($1 % 60))"; }

elapsed=$(( $(date +%s) - BUILD_START ))
images="Not run"
if [[ -n ${IMAGE_SECONDS:-} ]]; then images=$(duration "$IMAGE_SECONDS"); fi
cache="Disabled"
if [[ $USE_CCACHE == 1 ]]; then
  ccache --show-stats
  cache=$(ccache --print-stats | awk '
    $1 == "direct_cache_hit" || $1 == "preprocessed_cache_hit" { hits += $2 }
    $1 == "cache_miss" { misses = $2 }
    END {
      total = hits + misses
      if (total) printf "%.2f%% (%d / %d)", 100 * hits / total, hits, total
      else print "N/A (no cacheable calls)"
    }')
fi

cat >> "$GITHUB_STEP_SUMMARY" <<REPORT
### JBR $JBR_LINE · $JRE_VARIANT

| Build metric | Result |
| --- | --- |
| Artifact verification | $VERIFY_RESULT |
| Build elapsed (HH:MM:SS) | $(duration "$elapsed") |
| Image build (HH:MM:SS) | $images |
| ccache hit rate (hits / cacheable calls) | $cache |

Timing starts at dependency fetch and stops after verification or early failure.
REPORT
