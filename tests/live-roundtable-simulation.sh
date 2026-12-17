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
  "Name a fruit. After the first turn, also repeat the preceding fruit. Keep each reply under twenty words."
jq -e '.status=="complete" and [.messages[].agent]==["claude","gemini","grok","muse","chatgpt","claude"]
  and all(.messages[]; .text|test("\\S"))' "$work"/roundtable-*/thread.json >/dev/null
echo "PASS: six live replies in the expected order"
