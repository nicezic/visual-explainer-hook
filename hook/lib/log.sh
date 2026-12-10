# Log layer: hook JSON + transcript → logs/<session_id>.md, append-only.

turn_read() {   # turn_read <hook json>: set reply, cwd, transcript, L, prompt
  reply=$(jq -r '.last_assistant_message // ""' "$1")   # not from the transcript: it can lag one turn
  cwd=$(jq -r '.cwd // ""' "$1")
  transcript=$(jq -r '.transcript_path // ""' "$1")
  local sid; sid=$(jq -r '.session_id // ""' "$1"); sid=${sid//[^A-Za-z0-9_-]/_}
  L="$D/logs/${sid:-nosession}.md"; mkdir -p "$D/logs"
  # The last real prompt plus messages queued mid-turn. Compact summaries are user messages too: skip them.
  # Filter in a stream before slurping: transcripts reach ~100 MB.
  prompt=$(jq -c 'select((.type=="user" and (.isMeta|not) and (.isCompactSummary|not) and (.message.content | type=="string" or any(.[]?; .type=="text"))) or (.type=="attachment" and .attachment.type=="queued_command"))' "$transcript" | jq -rs '[.[] |
      if .type=="user" and (.isMeta|not) and (.isCompactSummary|not) then .message.content
        | (if type=="string" then . else ([.[]? | select(.type=="text") | .text] | join("\n")) end)
        | select(length>0) | {p: .}
      elif .type=="attachment" and .attachment.type=="queued_command" then {q: (.attachment.prompt | tostring)}
      else empty end]
    | (map(has("p")) | rindex(true)) as $i
    | if $i == null then "" else [.[$i:][] | .p // "(added mid-turn) \(.q)"] | join("\n\n") end')
}

turn_worth() {   # a stray Enter or a slash command is no turn; the model decides the rest (SKIP)
  [ ${#prompt} -ge 5 ] || return 1
  case "$prompt" in "<command-"*|/*) return 1 ;; esac
}

# shortcut: regex masking catches common key shapes only.
mask() { sed -E 's/sk-[A-Za-z0-9_-]{16,}/sk-***/g; s/(ghp|gho|ghs|github_pat)_[A-Za-z0-9_]{20,}/gh_***/g;
  s/xox[abposr]-[A-Za-z0-9-]{10,}/xox-***/g; s/AKIA[0-9A-Z]{16}/AKIA***/g; s/AIza[0-9A-Za-z_-]{30,}/AIza***/g;
  s/[A-Za-z0-9+\/]{40,}={0,2}/[redacted]/g'; }

append() { locked "$D/.lock" sh -c 'cat >>"$1"; wc -l <"$1" | tr -d " "' sh "$L"; }   # prints the new last line number

log_turn() {   # set id, end (this entry's last line) and first (the segment start: session start or latest compact)
  id="turn-$(date +%Y%m%d-%H%M%S)-$$"
  local cs; cs=$(jq -c 'select(.isCompactSummary == true and .uuid) | {u: .uuid, t: (.message.content
    | if type == "string" then . else ([.[]? | select(.type == "text") | .text] | join("\n")) end)}' "$transcript" | tail -1)
  if [ -n "$cs" ] && ! grep -qxF "## compact $(jq -r .u <<<"$cs")" "$L" 2>/dev/null; then
    printf '\n## compact %s\n%s\n' "$(jq -r .u <<<"$cs")" "$(jq -r .t <<<"$cs" | mask)" | append >/dev/null; fi
  end=$(printf '\n## %s · %s\n### user\n%s\n### claude\n%s\n' "$id" "$cwd" "$(mask <<<"$prompt")" "$(mask <<<"$reply")" | append)
  local c; c=$(grep -nE '^## compact [0-9a-f-]{36}$' "$L" | tail -1)
  first=${c%%:*}; first=${first:-1}
}
