#!/usr/bin/env bash
# Runner for a models line that sends the explainer to the agy CLI (Google Antigravity) instead of pi:
#   <tag> <agy model, from `agy models`> <this file>
# explain.sh calls "<runner> pi -p --model M --tools T --no-context-files <system args> --session J" with the request on stdin.
# A pi-like room for agy: its own HOME (only the login linked in), so none of the user's GEMINI.md, skills, MCP
# servers, plugins or hooks load; a PreToolUse gate (this file with --gate) allows only the tools in --tools;
# rules + docs open each new agy conversation (agy has no system prompt flag); J keeps the conversation id plus
# pi-shaped user/assistant lines, so stats.sh and status.sh read agy runs like pi runs.
set -uo pipefail
if [ "${1:-}" = --gate ]; then   # PreToolUse hook: pi's tool names -> agy's (update_steps only draws a checklist)
  jq -c --arg ok "${AGY_TOOLS:-read,write}" '(($ok | split(",") | map({read: "read_file", write: "write_file", edit: "edit_file"}[.]))
    + ["update_steps"]) as $a | if (.toolCall.name | IN($a[])) then {decision: "allow"}
    else {decision: "deny", reason: "explainer: only \($ok) here"} end'; exit; fi
shift   # the "pi" explain.sh puts after the runner
sys= model= J= tools=read,write
while [ $# -gt 0 ]; do case $1 in
  --model) model=$2; shift ;;
  --session) J=$2; shift ;;
  --tools) tools=$2; shift ;;
  --system-prompt|--append-system-prompt) sys+="$2"$'\n'; shift ;;
esac; shift; done
A=${TMPDIR:-/tmp}/agy-home G=$HOME/.gemini/antigravity-cli
mkdir -p "$A/.gemini/antigravity-cli" "$A/.gemini/config"
ln -sf "$G/antigravity-oauth-token" "$G/installation_id" "$A/.gemini/antigravity-cli/"
printf '{"toolPermission":"always-proceed","autoExecutionPolicy":"always-proceed","allowNonWorkspaceAccess":true,"showFeedbackSurvey":false,"notifications":false}\n' >"$A/.gemini/antigravity-cli/settings.json"
printf '{"explainer-gate":{"PreToolUse":[{"matcher":"*","hooks":[{"type":"command","command":"%s --gate"}]}]}}\n' "$(readlink -f "$0")" >"$A/.gemini/config/hooks.json"
msg=$(cat)
conv=$(jq -r 'select(.type=="agy") | .conversation_id' "$J" 2>/dev/null | tail -1)
export AGY_TOOLS=$tools
# The prompt goes in on stdin as one stream-json message: as an argument, a long first run (rules + a whole
# session segment) broke Linux's 128 KiB limit on one argument ("Argument list too long"). The result event holds
# the fields the json output had.
say() { jq -Rsc '{event: "user", message: {content: .}}'; }   # stdin, never an argument
if [ -n "$conv" ]; then raw=$(printf '%s' "$msg" | say | HOME=$A agy --model "$model" --input-format stream-json --output-format stream-json --conversation "$conv" -p '' 2>&1)
else raw=$(printf '<rules>\n%s</rules>\n\n%s' "$sys" "$msg" | say | HOME=$A agy --model "$model" --input-format stream-json --output-format stream-json -p '' 2>&1); fi
out=$(jq -Rc 'fromjson? | select(.event == "result") | .result' <<<"$raw" | tail -1); [ -n "$out" ] || out=$raw
jq -e '.status == "SUCCESS"' <<<"$out" >/dev/null 2>&1 || { tail -3 <<<"$out"; exit 1; }   # explain.sh logs the last line
now() { date -u +%FT%T.000Z; }
{ [ -n "$conv" ] || jq -nc --arg c "$(jq -r .conversation_id <<<"$out")" '{type: "agy", conversation_id: $c}'
  printf '%s' "$msg" | jq -Rsc --arg ts "$(now)" '{type: "message", timestamp: $ts, message: {role: "user", content: [{type: "text", text: .}]}}'
  jq -c --arg ts "$(now)" '{type: "message", timestamp: $ts, message: {role: "assistant", stopReason: "stop",
    usage: {input: (.usage.input_tokens - .usage.cache_read_tokens), cacheRead: .usage.cache_read_tokens, output: .usage.output_tokens},
    content: [{type: "text", text: .response}]}}' <<<"$out"; } >>"$J"
jq -r '.response | rtrimstr("\n")' <<<"$out"
