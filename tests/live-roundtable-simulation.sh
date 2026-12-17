#!/usr/bin/env bash
set -euo pipefail
if [[ "${CO_EVOLVE_LIVE_ROUNDTABLE:-}" != 1 ]]; then
  echo 'SKIP: set CO_EVOLVE_LIVE_ROUNDTABLE=1 for six live provider calls'
  exit 0
fi
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export CO_EVOLVE_RUNS_DIR="$work"
bash "$root/co-evolve-bouncer.sh" --roundtable claude,gemini,grok,muse,chatgpt \
  "What is 2 + 2? The first speaker answers. On each subsequent turn, including the closing synthesis, add 1 to the previous reply. On every turn output only the resulting integer."
jq -e '.status=="complete" and [.messages[].agent]==["claude","gemini","grok","muse","chatgpt","claude"]
  and [.messages[].reply_to]==[null,1,2,3,4,5]
  and [.messages[].text | gsub("^\\s+|\\s+$";"")]==["4","5","6","7","8","9"]' \
  "$work"/roundtable-*/thread.json >/dev/null || {
    echo 'FAIL: expected six linked replies with values 4 through 9 in roster order' >&2
    exit 1
  }
echo "PASS: six linked replies with the expected arithmetic answers"
