#!/usr/bin/env bash
set -u

# Allowed hits:
# - CHANGES-FORK.md: intentional old ids in the rename map
# - docs/x18-spike-15.8.txt and docs/x18-spike-verdict.md: preserved spike copies
# - LICENSE, THIRD_PARTY_NOTICES.txt, CLA.md, TRADEMARKS.md: upstream legal text, byte-identical to upstream
# - github.com/kksimp/Mac.apk: upstream URLs
# - "based on Mac.apk": attribution
# - this script: the scan pattern itself

usage() {
  printf 'usage: %s [root]\n' "${0##*/}" >&2
  exit 2
}

if (($# > 1)); then
  usage
fi

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
scan_root="${1:-$repo_root}"
if [[ ! -d "$scan_root" ]]; then
  printf 'rename gate: not a directory: %s\n' "$scan_root" >&2
  exit 2
fi

if ! cd "$scan_root"; then
  printf 'rename gate: cannot enter root: %s\n' "$scan_root" >&2
  exit 2
fi

matches="$(rg -n --hidden --glob '!.git' 'org\.macapk|"Mac\.apk"|Mac\.apk/|Mac\.apk\.app|Mac\.apk Location' . </dev/null)"
rg_status=$?
if ((rg_status > 1)); then
  exit 2
fi

if ((rg_status == 0)); then
  offenders="$(printf '%s\n' "$matches" | awk '
    /^\.\/CHANGES-FORK\.md:/ { next }
    /^\.\/docs\/x18-spike-15\.8\.txt:/ { next }
    /^\.\/docs\/x18-spike-verdict\.md:/ { next }
    /^\.\/(LICENSE|THIRD_PARTY_NOTICES\.txt|CLA\.md|TRADEMARKS\.md):/ { next }
    /^\.\/scripts\/rename_gate\.sh:/ { next }
    {
      # Strip only the allowed substrings (upstream URLs, attribution), then
      # re-test the rest of the line: an allowed token never hides another hit.
      body = $0
      sub(/^[^:]*:[0-9]+:/, "", body)
      gsub(/github\.com\/kksimp\/Mac\.apk[^[:space:]()<>"`\]]*/, "", body)
      lb = tolower(body)
      while ((i = index(lb, "based on mac.apk")) > 0) {
        body = substr(body, 1, i - 1) substr(body, i + 16)
        lb = tolower(body)
      }
      if (body ~ /org\.macapk|"Mac\.apk"|Mac\.apk\/|Mac\.apk\.app|Mac\.apk Location/) print
    }
  ')"
  if [[ -n "$offenders" ]]; then
    printf '%s\n' "$offenders"
    exit 1
  fi
fi

printf 'rename gate: clean\n'
