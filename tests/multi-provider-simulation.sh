#!/usr/bin/env bash
# Exercise both runners without provider access. No real keys or network calls.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export CO_EVOLVE_ENV_FILE="$work/keys" CO_EVOLVE_RUNS_DIR="$work/runs" TRACE="$work/trace"
unset GEMINI_API_KEY XAI_API_KEY MODEL_API_KEY OPENAI_API_KEY GROK_MODEL GEMINI_MODEL MUSE_MODEL CHATGPT_MODEL
unset COMPOSER_MODEL REVIEWER_MODEL REVIEWER_EFFORT COMPOSER_EFFORT RELAY_TEST
export PATH="$work:$PATH"
run() { bash "$root/co-evolve-bouncer.sh" "$@"; }
cat > "$work/curl" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
[[ $1 == -q && "$*" != *fixture-key* && "$*" == *"--header @-"* ]]
while [[ $1 != --data-binary ]]; do shift; done
file=${2#@}
model=$(jq -r '.model' "$file")
case "$3" in
  https://generativelanguage.googleapis.com/v1beta/openai/chat/completions) seat=gemini; [[ $model == gemini-* ]] ;;
  https://api.grok.com/v1/chat/completions) seat=grok; [[ $model == grok-* ]] ;;
  https://api.meta.ai/v1/chat/completions) seat=muse; [[ $model == muse-* ]] ;;
  https://api.openai.com/v1/chat/completions) seat=chatgpt; [[ $model == gpt-* ]] ;;
  *) exit 7 ;;
esac
[[ "$(cat)" == "Authorization: Bearer fixture-key-$seat" ]]
prompt=$(jq -er '.messages[0] | select(.role == "user") | .content' "$file")
if [[ -n "${RELAY_TEST:-}" ]]; then
  answer=$(printf '%s\n' "$prompt" | relay-answer)
  jq -n --arg text "$answer" '{choices:[{finish_reason:"stop",message:{content:$text}}]}'
  exit
fi
if [[ -s "$TRACE" ]]; then
  [[ "$prompt" == *"proof-$(tail -1 "$TRACE")"* ]]
fi
echo "$seat" >> "$TRACE"
case "${FAULT:-}" in
  truncated) echo '{"choices":[{"message":{"content":"partial"},"finish_reason":"length"}]}'; exit ;;
  malformed) echo '{'; exit ;;
  quota) echo '{"error":{"message":"sensitive error"}}'; exit 22 ;;
  blank) echo '{"choices":[{"message":{"content":" "},"finish_reason":"stop"}]}'; exit ;;
esac
jq -n --arg text "This is a complete response from the test agent with a unique handoff token proof-$seat." \
  '{choices:[{finish_reason:"stop",message:{content:$text}}]}'
STUB
cat > "$work/claude" <<'STUB'
#!/usr/bin/env bash
set -eu
prompt=$(cat)
if [[ -n "${RELAY_TEST:-}" ]]; then
  printf '%s\n' "$prompt" | relay-answer
  exit
fi
if [[ -s "$TRACE" ]]; then [[ "$prompt" == *"proof-$(tail -1 "$TRACE")"* ]]; fi
echo claude >> "$TRACE"
echo 'Here is the revised project plan with a unique handoff token from the reviewer proof-claude.'
STUB
chmod +x "$work/curl" "$work/claude"
cat > "$CO_EVOLVE_ENV_FILE" <<'KEYS'
GEMINI_API_KEY=fixture-key-gemini
XAI_API_KEY=fixture-key-grok
MODEL_API_KEY=fixture-key-muse
KEYS
echo 'A test document with some notes for our review and more detail about the overall project.' >"$work/doc.md"
if run --roundtable gemini,chatgpt topic >"$work/log"; then exit 1; fi
[[ ! -e "$TRACE" && ! -d "$CO_EVOLVE_RUNS_DIR" ]]
grep -q OPENAI_API_KEY "$work/log"
echo 'PASS missing credential before first request'
export OPENAI_API_KEY=fixture-key-chatgpt
run --roundtable claude,gemini,grok,muse,chatgpt 'A & B "test"' > "$work/log"
jq -e '.status=="complete" and [.messages[].agent]==["claude","gemini","grok","muse","chatgpt","claude"]
  and [.messages[].reply_to]==[null,1,2,3,4,5]' "$work"/runs/roundtable-*/thread.json >/dev/null
echo 'PASS five-agent roundtable and closing reply'
for pair in claude,gemini gemini,grok grok,muse muse,chatgpt chatgpt,claude; do
  : > "$TRACE"
  run --vanilla --no-report --chain --bounce-only --agents "$pair" "$work/doc.md" > "$work/log"
  [[ "$(paste -sd, "$TRACE")" == "$pair,${pair%,*}" ]]
  echo "PASS $pair return trip"
done
for fault in truncated malformed quota blank; do
  : > "$TRACE"
  export FAULT="$fault" CO_EVOLVE_RUNS_DIR="$work/$fault"
  if run --roundtable gemini,muse topic > "$work/log"; then exit 1; fi
  jq -e '.status=="aborted" and .messages==[]' "$work/$fault"/roundtable-*/thread.json >/dev/null
  : > "$TRACE"
  if run --vanilla --no-report --bounce-only --agents muse,grok "$work/doc.md" > "$work/log"; then exit 1; fi
  jq -e '.status=="aborted" and .convergence_status==null' "$work/$fault"/co-evolve-*/state.json >/dev/null
  echo "PASS $fault response rejected by both runners"
done
if grep -RE 'fixture-key|sensitive error' "$work/runs" "$work/quota" "$work/log"; then exit 1; fi
echo 'PASS credentials and error bodies absent from artifacts'

# Exercise the opt-in script itself with local fixtures. Read the previous
# message from each request, without a shared turn counter or side channel.
cat > "$work/relay-answer" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
sed '1d' | jq -er '
  select(.topic | startswith("What is 2 + 2?")) |
  if (.messages | length) == 0 then 2 + 2
  else (.messages[-1].text | tonumber) + 1 end'
STUB
chmod +x "$work/relay-answer"
simulate_relay() {
  RELAY_TEST=1 CO_EVOLVE_LIVE_ROUNDTABLE=1 bash "$root/tests/live-roundtable-simulation.sh"
}
simulate_relay > "$work/log"
echo 'PASS simulated arithmetic relay from 4 through 9'
printf '#!/usr/bin/env bash\ncat >/dev/null\necho 4\n' > "$work/relay-answer"
if simulate_relay > "$work/log" 2>&1; then exit 1; fi
grep -q 'expected six linked replies' "$work/log"
echo 'PASS six identical nonempty replies rejected'
